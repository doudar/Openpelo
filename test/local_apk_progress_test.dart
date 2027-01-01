import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openpelo/models/apk_metadata.dart';
import 'package:openpelo/models/device_model.dart';
import 'package:openpelo/providers/app_provider.dart';
import 'package:openpelo/screens/home_screen.dart';
import 'package:openpelo/services/adb_service.dart';
import 'package:openpelo/services/apk_probe_service.dart';
import 'package:openpelo/services/catalog_service.dart';
import 'package:openpelo/services/install_refusal.dart';
import 'package:openpelo/theme/app_theme.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

ProcessResult _ok([String out = '']) => ProcessResult(1, 0, out, '');
ProcessResult _fail(String error) => ProcessResult(1, 1, '', error);

class _Adb extends AdbService {
  _Adb() : super(onLog: (_, _) {}) {
    onLog = (message, tag) => logs.add('$tag: $message');
  }

  final logs = <String>[];
  final commands = <List<String>>[];
  final installs = <ProcessResult>[];
  Future<ProcessResult> Function() push = () async => _ok();
  ProcessResult Function() stat = () => _ok('25\r\n');
  ProcessResult streamed = _ok('Success');
  bool failCleanup = false;
  ProcessResult Function() list = _ok;

  /// The first argument after the serial, or the shell command it runs.
  List<String> get steps => [
    for (final args in commands) args[2] == 'shell' ? args[3] : args[2],
  ];

  @override
  bool get isMobile => false;

  @override
  Future<ProcessResult> runAdbCommand(
    List<String> args, {
    bool allowFailure = false,
    Duration? timeout,
    bool logOutput = true,
  }) async {
    if (args.contains('stat')) return stat();
    if (args.contains('ls')) return list();
    if (args.last == installRefusalLogCommand) return _ok();
    commands.add(args);
    switch (args[2]) {
      case 'push':
        return push();
      case 'install':
        return streamed;
      case 'uninstall':
        return _ok('Success');
    }
    if (args[3] == 'rm' && failCleanup) throw TimeoutException('rm');
    if (args[3] == 'pm' && args[4] == 'install') {
      return installs.isEmpty ? _ok('Success\r\n') : installs.removeAt(0);
    }
    return _ok();
  }
}

class _Probe extends ApkProbeService {
  @override
  Future<ApkMetadata> inspectFile(
    File file, {
    bool allowSplits = false,
  }) async => ApkMetadata(
    packageId: 'org.example.app',
    versionCode: 1,
    minSdk: 21,
    nativeAbis: const [],
  );
}

class _Provider extends AppProvider {
  _Provider(this.apk, _Adb adb)
    : super(
        adbService: adb,
        catalogService: CatalogService(probeService: _Probe()),
      );

  final String apk;

  @override
  Future<String?> pickLocalApk() async => apk;
}

void main() {
  late _Adb adb;
  setUp(() => adb = _Adb());

  group('installApkWithProgress', () {
    late List<int> bytes;
    late List<bool> copies;
    setUp(() {
      bytes = [];
      copies = [];
    });

    Future<String> install() => adb.installApkWithProgress(
      'bike',
      '/apks/My app.apk',
      onBytes: bytes.add,
      onCopied: copies.add,
      sampleInterval: const Duration(milliseconds: 1),
    );

    test('measures the copy, installs it and removes it', () async {
      final sampled = Completer<ProcessResult>();
      var samples = 0;
      adb.push = () => sampled.future;
      adb.stat = () {
        samples++;
        // The file does not exist yet, then a check fails, then it grows.
        if (samples == 1) return _fail('No such file or directory');
        if (samples == 2) throw TimeoutException('stat');
        if (samples == 5) sampled.complete(_ok());
        return _ok('${samples * 10}\r\n');
      };
      expect(await install(), 'Success');
      expect(bytes.take(3), [0, 30, 40]);
      expect(copies, [true]);
      expect(adb.steps, ['push', 'pm', 'rm']);

      final remote = adb.commands.first.last;
      expect(remote, startsWith('/data/local/tmp/.openpelo-install-'));
      expect(adb.commands[0][3], '/apks/My app.apk');
      expect(adb.commands[1].skip(3), [
        'pm',
        'install',
        '-r',
        '-d',
        '-g',
        '-t',
        remote,
      ]);
      expect(adb.commands[2].skip(3), ['rm', '-f', remote]);

      final before = samples;
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(samples, before, reason: 'sampling must stop with the copy');
    });

    test('retries older-device flags without copying again', () async {
      adb.installs.addAll([
        _fail('Error: Unknown option: -d'),
        _fail('Error: Unknown option: -g'),
      ]);
      expect(await install(), 'Success');
      expect(adb.steps, ['push', 'pm', 'pm', 'pm', 'rm']);
      expect(adb.commands[3].skip(5).take(2), ['-r', '-t']);
    });

    test('returns install errors and still removes the copy', () async {
      const reason = 'Failure [INSTALL_FAILED_UPDATE_INCOMPATIBLE]';
      adb.installs.add(_fail(reason));
      expect(await install(), reason);
      expect(adb.steps, ['push', 'pm', 'rm']);
    });

    test('falls back to adb install when the copy fails', () async {
      adb.push = () async => _fail('No space left on device');
      expect(await install(), 'Success');
      expect(copies, [false]);
      expect(adb.steps, ['push', 'rm', 'install']);
    });

    test('frees the copy before retrying when storage is short', () async {
      adb.installs.add(_fail('Failure [INSTALL_FAILED_INSUFFICIENT_STORAGE]'));
      expect(await install(), 'Success');
      expect(adb.steps, ['push', 'pm', 'rm', 'install']);
    });

    test('removes the copy when ADB throws', () async {
      adb.push = () => throw const ProcessException('adb', []);
      await expectLater(install(), throwsA(isA<ProcessException>()));
      expect(adb.steps, ['push', 'rm']);
    });

    test('removes only old leftover copies before sending', () async {
      String copy(Duration age) {
        final stamp = DateTime.now().subtract(age).microsecondsSinceEpoch;
        return '.openpelo-install-$stamp.apk';
      }

      final old = copy(const Duration(hours: 2));
      final recent = copy(const Duration(minutes: 5));
      adb.list = () => _ok('.\r\n..\r\n$old\r\n$recent\r\nother.apk\r\n');
      expect(await install(), 'Success');
      expect(adb.steps, ['rm', 'push', 'pm', 'rm']);
      expect(adb.commands.first.last, '/data/local/tmp/$old');
    });

    test('installs when leftover copies cannot be listed', () async {
      adb.list = () => throw TimeoutException('ls');
      expect(await install(), 'Success');
      expect(adb.steps, ['push', 'pm', 'rm']);
    });

    test('a failed cleanup is logged but keeps the install result', () async {
      adb.failCleanup = true;
      expect(await install(), 'Success');
      expect(adb.logs.single, contains('Could not remove the temporary APK'));
    });
  });

  group('local APK provider', () {
    late _Provider provider;
    late List<LocalApkInstall?> states;

    setUp(() async {
      final temp = await Directory.systemTemp.createTemp('local-apk-');
      addTearDown(() => temp.delete(recursive: true));
      final apk = await File(
        '${temp.path}/app.apk',
      ).writeAsBytes(List.filled(100, 0));
      provider = _Provider(apk.path, adb);
      provider.selectedDevice = DeviceModel(
        serial: 'bike',
        status: 'device',
        transport: 'usb',
        apiLevel: 30,
        supportedAbis: ['arm64-v8a'],
      );
      states = [];
      provider.localApkInstall.addListener(
        () => states.add(provider.localApkInstall.value),
      );
    });

    Iterable<LogEntry> transfers() =>
        provider.logs.where((entry) => entry.progress != null);

    test('moves from sending to installing, then clears', () async {
      addTearDown(provider.dispose);
      adb.push = () async {
        // Allow one real sample while the copy is running.
        await Future<void>.delayed(const Duration(milliseconds: 800));
        return _ok();
      };
      expect(await provider.installLocalApk((_) async => false), isTrue);
      expect(states.map((state) => state?.value), [
        null,
        null,
        .25,
        null,
        null,
      ]);
      expect(states[2]!.label, startsWith('Sending app.apk to '));
      expect(states[3]!.label, 'Installing app.apk…');
      expect(states.last, isNull);
      expect(transfers().single.message, contains('100%'));
      expect(provider.isBusy, isFalse);
    });

    test('shows no percentage when the size is unavailable', () async {
      addTearDown(provider.dispose);
      adb.stat = () => _fail('stat: not found');
      adb.push = () async {
        await Future<void>.delayed(const Duration(milliseconds: 800));
        expect(transfers().single.message, isNot(contains('%')));
        return _ok();
      };
      expect(await provider.installLocalApk((_) async => false), isTrue);
      expect(states.map((state) => state?.value), everyElement(isNull));
      expect(
        states.map((state) => state?.label),
        contains(startsWith('Sending app.apk to ')),
      );
      expect(transfers().single.message, contains('100%'));
    });

    test('a failed copy is marked failed in the log', () async {
      addTearDown(provider.dispose);
      adb.push = () async => _fail('error: closed');
      adb.streamed = _fail('error: device offline');
      expect(await provider.installLocalApk((_) async => false), isFalse);
      expect(transfers().single.message, endsWith('failed'));
      expect(provider.localApkInstall.value, isNull);
    });

    test('shows progress again after a confirmed reinstall', () async {
      addTearDown(provider.dispose);
      adb.installs.add(
        _fail(
          'Failure [INSTALL_FAILED_UPDATE_INCOMPATIBLE: '
          'Package org.example.app signatures do not match]',
        ),
      );
      expect(await provider.installLocalApk((_) async => true), isTrue);
      expect(adb.steps.where((step) => step == 'push'), hasLength(2));
      expect(adb.steps, contains('uninstall'));
      expect(transfers(), hasLength(2));
    });

    test('closing the app during a copy does not throw', () async {
      adb.push = () async {
        provider.dispose();
        return _ok();
      };
      await provider.installLocalApk((_) async => false);
    });
  });

  for (final size in [const Size(390, 844), const Size(1100, 770)]) {
    testWidgets('home screen shows the bar at $size', (tester) async {
      SharedPreferences.setMockInitialValues({});
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final provider = AppProvider();
      addTearDown(provider.dispose);
      await tester.pumpWidget(
        ChangeNotifierProvider<AppProvider>.value(
          value: provider,
          child: MaterialApp(theme: AppTheme.light, home: const HomeScreen()),
        ),
      );
      await tester.pump();
      final bar = find.byType(LinearProgressIndicator, skipOffstage: false);
      expect(bar, findsNothing);

      final label = 'Sending ${'long-name-' * 20}.apk…';
      provider.localApkInstall.value = (label: label, value: .625);
      await tester.pump();
      expect(tester.widget<LinearProgressIndicator>(bar).value, .625);
      expect(find.text('62%', skipOffstage: false), findsOneWidget);

      provider.localApkInstall.value = (label: 'Installing…', value: null);
      await tester.pump();
      expect(tester.widget<LinearProgressIndicator>(bar).value, isNull);
      expect(find.textContaining('%', skipOffstage: false), findsNothing);

      provider.localApkInstall.value = null;
      await tester.pump();
      expect(bar, findsNothing);
      expect(tester.takeException(), isNull);
    });
  }
}
