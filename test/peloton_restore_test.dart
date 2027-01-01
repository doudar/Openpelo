import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openpelo/models/device_model.dart';
import 'package:openpelo/providers/app_provider.dart';
import 'package:openpelo/services/adb_service.dart';
import 'package:openpelo/services/peloton_restore.dart';
import 'package:openpelo/widgets/peloton_restore_dialog.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _main = 'com.peloton.activity';
const _affernet = 'com.onepeloton.affernetservice';
const _optional = 'com.onepeloton.optional';
const _pelotonHome = '$_main/.Home';
const _otherHome = 'com.example.launcher/.MainActivity';

/// A simulated tablet that answers ADB from its own state.
class _Tablet extends AdbService {
  _Tablet() : super(onLog: (_, _) {});

  final states = <String, PelotonPackageState>{
    _main: PelotonPackageState.enabled,
    _affernet: PelotonPackageState.enabled,
    _optional: PelotonPackageState.disabled,
    'com.android.settings': PelotonPackageState.enabled,
  };
  String home = _pelotonHome;
  bool failDisabledList = false;
  ProcessResult? homeReply;
  List<String> installed = [];
  bool refuseChanges = false;
  void Function()? onChange;
  final changes = <String>[];

  void replacePeloton() {
    states[_main] = PelotonPackageState.disabled;
    states[_affernet] = PelotonPackageState.disabled;
    home = _otherHome;
  }

  @override
  Future<ProcessResult> runAdbCommand(
    List<String> args, {
    bool allowFailure = false,
    Duration? timeout,
    bool logOutput = true,
  }) async {
    ProcessResult reply(String text, [int code = 0]) =>
        ProcessResult(1, code, text, '');
    final command = args.skip(3).join(' ');
    String list(bool Function(PelotonPackageState) test) => [
      for (final item in states.entries)
        if (test(item.value)) 'package:${item.key}\r\n',
    ].join();
    switch (command) {
      case 'pm list packages -s -u --user 0':
        return reply(list((_) => true));
      case 'pm list packages -s --user 0':
        return reply(list((s) => s != PelotonPackageState.removed));
      case 'pm list packages -s -d --user 0':
        return failDisabledList
            ? reply('Error', 1)
            : reply(list((s) => s == PelotonPackageState.disabled));
    }
    if (command.startsWith('cmd package resolve-activity')) {
      if (homeReply != null) return homeReply!;
      return reply('priority=0 isDefault=true\n$home\n');
    }
    if (command.startsWith('cmd package set-home-activity')) {
      changes.add(command);
      if (!refuseChanges) home = args.last;
      return reply('Success');
    }
    if (command.startsWith('pm enable') ||
        command.startsWith('pm install-existing')) {
      changes.add(command);
      if (!refuseChanges) states[args.last] = PelotonPackageState.enabled;
      onChange?.call();
      return reply('ok');
    }
    return reply('');
  }

  @override
  Future<List<String>> listPackages(String serial) async => installed;

  @override
  Future<String> uninstallPackage(String serial, String packageName) async {
    changes.add('uninstall $packageName');
    states[packageName] = PelotonPackageState.removed;
    return 'Success';
  }

  /// Android hides Home activities that belong to a disabled package.
  @override
  Future<List<Map<String, String>>> getInstalledLaunchers(
    String serial,
  ) async => [
    {'component': _otherHome},
    if (states[_main] == PelotonPackageState.enabled)
      {'component': '$_main/$_main.Home'},
  ];
}

DeviceModel _device({String manufacturer = 'Peloton', String id = 'A1'}) =>
    DeviceModel(
      serial: 'bike',
      status: 'device',
      transport: 'usb',
      name: '$manufacturer tablet',
      manufacturer: manufacturer,
      hardwareSerial: id,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late _Tablet tablet;
  late AppProvider provider;
  final device = _device();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    tablet = _Tablet();
    provider = AppProvider(adbService: tablet)..selectedDevice = device;
    addTearDown(provider.dispose);
  });

  Future<List<PelotonRestoreItem>> changed() async =>
      (await provider.readPelotonRestorePlan(
        device,
      ))!.items.where((item) => item.changedSinceSnapshot).toList();

  test('reads states without treating other system apps as Peloton', () async {
    tablet.states[_affernet] = PelotonPackageState.removed;
    final state = (await PelotonRestoreService(tablet).read(device))!;
    expect(state.home, _pelotonHome);
    expect(state.packages, {
      _main: PelotonPackageState.enabled,
      _affernet: PelotonPackageState.removed,
      _optional: PelotonPackageState.disabled,
    });
    final copy = PelotonState.decode(state.encode())!;
    expect(copy.packages, state.packages);
    expect(copy.home, state.home);
    expect(PelotonState.decode('{"packages":1}'), isNull);
  });

  test('a partial reading never becomes a snapshot', () async {
    tablet.failDisabledList = true;
    expect(await provider.readPelotonRestorePlan(device), isNull);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getKeys(), isEmpty);
  });

  for (final (reason, reply) in [
    ('fails', ProcessResult(1, 1, '', 'error: closed')),
    ('returns nothing', ProcessResult(1, 0, '', '')),
  ]) {
    test('retries the snapshot when the Home query $reason', () async {
      tablet.homeReply = reply;
      expect(await provider.readPelotonRestorePlan(device), isNull);
      expect((await SharedPreferences.getInstance()).getKeys(), isEmpty);
      tablet.homeReply = null;
      final plan = (await provider.readPelotonRestorePlan(device))!;
      expect(plan.snapshot.home, _pelotonHome);
    });
  }

  for (final output in [
    'priority=0\nandroid/com.android.internal.app.ResolverActivity\n',
    'No activity found\n',
  ]) {
    test('accepts a tablet with no default Home: ${output.trim()}', () async {
      tablet.homeReply = ProcessResult(1, 0, output, '');
      final state = (await PelotonRestoreService(tablet).read(device))!;
      expect(state.home, isNull);
      expect(state.packages, isNotEmpty);
    });
  }

  test('restores packages before Home and confirms the result', () async {
    await provider.readPelotonRestorePlan(device);
    tablet.replacePeloton();
    final items = await changed();
    expect(items.map((item) => item.target), [_affernet, _main, _pelotonHome]);
    final results = await provider.restorePeloton(device, items);
    expect(results.values, everyElement(isTrue));
    expect(tablet.changes, [
      'pm enable --user 0 $_affernet',
      'pm enable --user 0 $_main',
      'cmd package set-home-activity $_main/$_main.Home',
    ]);
    // It was off in the snapshot, so it stays off unless chosen.
    expect(tablet.states[_optional], PelotonPackageState.disabled);
    expect(await changed(), isEmpty);
  });

  test('does not offer core packages for removal', () async {
    tablet.installed = [
      _main,
      _affernet,
      'com.onepeloton.location',
      'com.onepeloton.inputservice',
      'com.peloton.service.SensorData',
      'com.android.settings',
    ];
    expect(await provider.scanPelotonPackages(), [_main]);
  });

  test('puts back a built-in package removed in OpenPelo', () async {
    await provider.uninstallPelotonPackages([_main]);
    final item = (await changed()).single;
    expect(item.action, PelotonRestoreAction.reinstall);
    expect(
      (await provider.restorePeloton(device, [item])).values,
      everyElement(isTrue),
    );
    expect(tablet.changes, [
      'uninstall $_main',
      'pm install-existing --user 0 $_main',
    ]);
  });

  test('a late snapshot offers Peloton Home without selecting it', () async {
    tablet.replacePeloton();
    final plan = (await provider.readPelotonRestorePlan(device))!;
    expect(plan.items.any((item) => item.changedSinceSnapshot), isFalse);
    expect(plan.items.last.action, PelotonRestoreAction.pelotonHome);
    await provider.restorePeloton(device, plan.items);
    expect(tablet.home, '$_main/$_main.Home');
  });

  test('snapshot survives later changes until replaced', () async {
    await provider.setDefaultLauncher(_otherHome);
    final second = AppProvider(adbService: tablet)..selectedDevice = device;
    addTearDown(second.dispose);
    final plan = (await second.readPelotonRestorePlan(device))!;
    expect(plan.snapshot.home, _pelotonHome);
    expect(await second.replacePelotonSnapshot(device), isTrue);
    expect(
      (await second.readPelotonRestorePlan(device))!.snapshot.home,
      _otherHome,
    );
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getKeys().single, isNot(contains('A1')));
  });

  test('keeps tablets apart and skips other brands', () async {
    await provider.readPelotonRestorePlan(device);
    final other = _device(id: 'B2');
    tablet.replacePeloton();
    provider.selectedDevice = other;
    final plan = (await provider.readPelotonRestorePlan(other))!;
    expect(plan.snapshot.home, _otherHome);
    final tv = _device(manufacturer: 'Sony');
    provider.selectedDevice = tv;
    expect(await provider.readPelotonRestorePlan(tv), isNull);
  });

  test('reports failure when Android accepts but does not apply', () async {
    await provider.readPelotonRestorePlan(device);
    tablet.replacePeloton();
    tablet.refuseChanges = true;
    final results = await provider.restorePeloton(device, await changed());
    expect(results, hasLength(3));
    expect(results.values, everyElement(isFalse));
  });

  test('stops when the selected tablet changes', () async {
    await provider.readPelotonRestorePlan(device);
    tablet.replacePeloton();
    final items = await changed();
    tablet.onChange = () => provider.selectedDevice = _device(id: 'B2');
    final results = await provider.restorePeloton(device, items);
    expect(tablet.changes, hasLength(1));
    expect(results.values, everyElement(isFalse));
  });

  testWidgets('selects only changed items and shows results', (tester) async {
    await tester.runAsync(() => provider.readPelotonRestorePlan(device));
    tablet.replacePeloton();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PelotonRestoreDialog(provider: provider, device: device),
        ),
      ),
    );
    await tester.pumpAndSettle();
    bool? checked(String label) => tester
        .widget<CheckboxListTile>(find.widgetWithText(CheckboxListTile, label))
        .value;
    expect(checked('Turn on $_main'), isTrue);
    expect(checked('Turn on $_optional'), isFalse);
    await tester.tap(find.text('Restore selected'));
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.check), findsNWidgets(3));
    expect(find.textContaining('Restart the tablet'), findsOneWidget);
    expect(tablet.states[_optional], PelotonPackageState.disabled);
  });
}
