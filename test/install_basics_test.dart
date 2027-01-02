import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:openpelo/models/app_model.dart';
import 'package:openpelo/models/device_model.dart';
import 'package:openpelo/models/installed_app_model.dart';
import 'package:openpelo/providers/app_provider.dart';
import 'package:openpelo/services/adb_service.dart';
import 'package:openpelo/services/config_service.dart';
import 'package:openpelo/theme/app_theme.dart';
import 'package:openpelo/widgets/app_list_widget.dart';

const _stockHome = 'com.onepeloton.Launcher';

class _Adb extends AdbService {
  _Adb() : super(onLog: (_, _) {});
  bool originalBike = false;
  Set<String> launchers = {_stockHome};
  void Function()? onLaunchers;
  List<String> packages = [];

  @override
  Future<bool> isOriginalPelotonBike(DeviceModel device) async => originalBike;

  @override
  Future<Set<String>> homeScreenPackages(String serial) async {
    onLaunchers?.call();
    return launchers;
  }

  @override
  Future<List<InstalledAppModel>> catalogInstalledApps(String serial) async => [
    for (final package in packages)
      InstalledAppModel(
        packageName: package,
        label: package,
        isSystemApp: false,
      ),
  ];
}

class _QuietAdb extends AdbService {
  _QuietAdb() : super(onLog: (_, _) {});
  final logged = <bool>[];
  int exitCode = 0;

  @override
  bool get isMobile => false;

  @override
  Future<ProcessResult> runAdbCommand(
    List<String> args, {
    bool allowFailure = false,
    Duration? timeout,
    bool logOutput = true,
  }) async {
    logged.add(logOutput);
    return ProcessResult(
      1,
      exitCode,
      'com.onepeloton.Launcher/.MainActivity\ncom.example.home/.Home\n',
      '',
    );
  }
}

class _Provider extends AppProvider {
  _Provider(_Adb adb) : super(adbService: adb);
  final queued = <String>[];

  @override
  Future<void> queueCatalogAction(
    AppModel app, {
    required bool uninstall,
    required Future<bool> Function(String) onConfirmReinstall,
  }) async {
    expect(uninstall, isFalse);
    queued.add(app.name);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late _Adb adb;
  late _Provider provider;
  setUp(() {
    adb = _Adb();
    provider = _Provider(adb);
    addTearDown(provider.dispose);
  });

  Future<List<String>> basics({String manufacturer = 'Peloton'}) async {
    final device = DeviceModel(
      serial: 'tablet',
      status: 'device',
      transport: 'usb',
      manufacturer: manufacturer,
      hardwareSerial: 'HW',
      apiLevel: 29,
    );
    provider.devices = [device];
    provider.selectedDevice = device;
    provider.availableApps = await ConfigService().loadApps();
    await provider.refreshInstalledApps();
    await pumpEventQueue();
    return [for (final app in provider.missingBasicApps) app.name];
  }

  test('a Bike+ gets only the basics', () async {
    expect(await basics(), ['Bike Studio', 'Grupetto']);
    await provider.installBasicApps((_) async => false);
    expect(provider.queued, ['Bike Studio', 'Grupetto']);
  });

  test('the original Bike also gets what Guided Setup adds', () async {
    adb.originalBike = true;
    expect(await basics(), [
      'Bike Studio',
      'SmartSpin2k',
      'Grupetto',
      'OpenPelo',
      'MaterialFiles',
    ]);
  });

  test('installed apps are skipped', () async {
    adb.packages = ['com.spop.poverlay'];
    expect(await basics(), ['Bike Studio']);
    adb.packages = ['com.spop.poverlay', 'io.github.jimbasilio.bikestudio'];
    expect(await basics(), isEmpty);
  });

  test('a home screen the rider chose is kept', () async {
    adb.packages = ['com.example.home'];
    adb.launchers = {_stockHome, 'com.example.home'};
    expect(await basics(), ['Grupetto']);
    // Removing it makes room for one again.
    adb.packages = [];
    adb.launchers = {_stockHome};
    expect(await basics(), ['Bike Studio', 'Grupetto']);
  });

  test('a failed home screen check leaves the launcher out', () async {
    adb.launchers = {};
    expect(await basics(), ['Grupetto']);
    // The next check can still find it.
    adb.launchers = {_stockHome};
    expect(await basics(), ['Bike Studio', 'Grupetto']);
  });

  test('an answer about another tablet is dropped', () async {
    adb.onLaunchers = () => provider.selectedDevice = DeviceModel(
      serial: 'other',
      status: 'device',
      transport: 'usb',
      manufacturer: 'Peloton',
      hardwareSerial: 'OTHER',
      apiLevel: 29,
    );
    expect(await basics(), isEmpty);
  });

  test('overlapping refreshes still offer the basics', () async {
    // A second refresh starts while the first is still asking the tablet.
    var overlapped = false;
    adb.onLaunchers = () {
      if (overlapped) return;
      overlapped = true;
      adb.packages = ['com.spop.poverlay'];
      unawaited(provider.refreshInstalledApps());
    };
    expect(await basics(), ['Bike Studio']);
    expect(overlapped, isTrue);
  });

  test('the home screen check stays out of the log', () async {
    final quiet = _QuietAdb();
    expect(await quiet.homeScreenPackages('tablet'), {
      'com.onepeloton.Launcher',
      'com.example.home',
    });
    expect(quiet.logged, [false]);
    quiet.exitCode = 1;
    expect(await quiet.homeScreenPackages('tablet'), isEmpty);
  });

  test('a phone is offered nothing', () async {
    expect(await basics(manufacturer: 'Google'), isEmpty);
  });

  testWidgets('one tap installs the basics', (tester) async {
    await tester.runAsync(basics);
    await tester.pumpWidget(
      ChangeNotifierProvider<AppProvider>.value(
        value: provider,
        child: MaterialApp(
          theme: AppTheme.light,
          home: Scaffold(
            body: SizedBox(
              width: 360,
              child: AppListWidget(onConfirmReinstall: (_) async => false),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Install the basics (2)'));
    await tester.pumpAndSettle();
    expect(provider.queued, ['Bike Studio', 'Grupetto']);
    provider.setAppCategory('Fitness');
    await tester.pumpAndSettle();
    expect(find.textContaining('Install the basics'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
