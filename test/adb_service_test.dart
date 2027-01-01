import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:openpelo/services/adb_service.dart';
import 'package:openpelo/services/install_refusal.dart';

void main() {
  group('built-in Netflix', () {
    const netflix = 'com.netflix.mediaclient';
    const plugin = 'com.onepeloton.systempluginui';
    ProcessResult packages(String stdout) => ProcessResult(1, 0, stdout, '');

    for (final (reason, listings) in [
      ('missing Netflix', ['']),
      ('similar package', ['package:$netflix.test']),
      ('missing Peloton plugin', ['package:$netflix', '']),
    ]) {
      test('does not change any settings with $reason', () async {
        final adb = InstallAdb(listings.map(packages).toList());
        final results = await adb.enableBuiltinNetflix('usb123');
        expect(results.values.last, isFalse);
        expect(adb.commands, hasLength(listings.length));
        for (final args in adb.commands) {
          expect(args.take(6), [
            '-s',
            'usb123',
            'shell',
            'pm',
            'list',
            'packages',
          ]);
          expect(args.join(' '), contains('--user 0'));
        }
      });
    }

    for (final reported in [plugin, '$plugin.extra']) {
      test(
        'checks the exact disabled package when ADB reports $reported',
        () async {
          final adb = InstallAdb([
            packages('package:$netflix\r\n'),
            packages('package:$plugin\r\n'),
            for (var i = 0; i < 4; i++) packages(''),
            packages('package:$reported'),
          ]);
          final results = await adb.enableBuiltinNetflix('usb123');
          expect(results.values.take(6), everyElement(isTrue));
          expect(results.values.last, reported == plugin);
          expect(adb.commands.last, contains('-d'));
        },
      );
    }

    test(
      'restore still re-enables the plugin if Netflix was removed',
      () async {
        final adb = InstallAdb([
          packages(''),
          for (var i = 0; i < 3; i++)
            ProcessResult(1, 1, '', 'Unknown package'),
          packages('package:$plugin\r\n'),
        ]);
        final results = await adb.disableBuiltinNetflix('usb123');
        expect(
          adb.commands.first.join(' '),
          endsWith('pm enable --user 0 $plugin'),
        );
        expect(adb.commands.last, contains('-e'));
        expect(results.values, [true, false, false, false, true]);
      },
    );
  });

  group('split APK install', () {
    const paths = [
      '/cache/Streaming app/base.apk',
      '/cache/Streaming app/config.arm64_v8a.apk',
      '/cache/Streaming app/config.en.apk',
    ];

    test('sends one install session without downgrade flags', () async {
      final adb = InstallAdb([ProcessResult(1, 0, 'Success\r\n', '')]);
      expect(await adb.installSplitApks('usb123', paths), 'Success');
      expect(adb.commands, [
        ['-s', 'usb123', 'install-multiple', '-r', ...paths],
      ]);
    });

    test(
      'preserves install errors without retrying individual files',
      () async {
        const failure = 'Failure [INSTALL_FAILED_VERSION_DOWNGRADE]';
        final adb = InstallAdb([ProcessResult(1, 1, '', failure)]);
        expect(await adb.installSplitApks('usb123', paths), failure);
        expect(adb.commands, hasLength(1));
      },
    );

    test(
      'rejects missing splits, duplicate names and flags before ADB',
      () async {
        final adb = InstallAdb([]);
        for (final invalid in [
          [paths.first],
          [paths.first, '/other/base.apk'],
          [paths.first, '-d', paths.last],
        ]) {
          await expectLater(
            adb.installSplitApks('usb123', invalid),
            throwsArgumentError,
          );
        }
        expect(adb.commands, isEmpty);
      },
    );
  });

  group('desktop APK install', () {
    const apk = '/cache/Moonlight release.apk';
    const banner = 'Performing Streamed Install\r\n';
    const failure = 'adb: failed to install $apk:';
    const flags = ['-r', '-d', '-g', '-t'];
    final blankFailure = ProcessResult(1, 1, banner, '$failure \r\n');

    test(
      'requires a successful exit and a complete ADB success line',
      () async {
        final adb = InstallAdb([
          ProcessResult(1, 0, '${banner}Success\r\n', ''),
          ProcessResult(1, 1, 'Success', ''),
          ProcessResult(1, 0, '', 'adb: failed to install /Success/app.apk'),
        ]);
        expect(await adb.installApk('usb123', apk), 'Success');
        expect(await adb.installApk('usb123', apk), isNot('Success'));
        expect(await adb.installApk('usb123', apk), isNot('Success'));
      },
    );

    test('retries a blank streamed failure and logs the outcome', () async {
      final adb = InstallAdb([
        blankFailure,
        ProcessResult(1, 0, 'Success', ''),
      ]);
      expect(await adb.installApk('usb123', apk), 'Success');
      expect(adb.commands, [
        ['-s', 'usb123', 'install', ...flags, apk],
        ['-s', 'usb123', 'install', '--no-streaming', ...flags, apk],
      ]);
      expect(adb.logs, [
        contains('Retrying with --no-streaming'),
        contains('exit code 0'),
      ]);
    });

    test('returns the fallback error and stops retrying', () async {
      const reason = 'Failure [INSTALL_FAILED_UPDATE_INCOMPATIBLE]';
      final adb = InstallAdb([blankFailure, ProcessResult(1, 1, '', reason)]);
      expect(await adb.installApk('usb123', apk), reason);
      expect(adb.commands, hasLength(2));
      expect(
        adb.logs.last,
        contains('error: Non-streamed install finished with exit code 1'),
      );
    });

    test(
      'preserves explicit errors, including reasons on the next line',
      () async {
        for (final reason in [
          '$failure Failure [INSTALL_FAILED_OLDER_SDK]',
          '$failure\r\nerror: device offline',
        ]) {
          final adb = InstallAdb([ProcessResult(1, 1, banner, reason)]);
          expect(await adb.installApk('usb123', apk), endsWith(reason));
          expect(adb.commands, hasLength(1));
          expect(adb.logs, isEmpty);
        }
      },
    );

    test('keeps non-streamed mode when retrying older-device flags', () async {
      final adb = InstallAdb([
        blankFailure,
        ProcessResult(1, 1, '', 'Unknown option: -d'),
        ProcessResult(1, 0, 'Success', ''),
      ]);
      expect(await adb.installApk('usb123', apk), 'Success');
      expect(adb.commands.last, [
        '-s',
        'usb123',
        'install',
        '--no-streaming',
        '-r',
        '-g',
        '-t',
        apk,
      ]);
    });
  });

  test(
    'abilist overrides stale legacy ABI properties and USB metadata is cached',
    () async {
      final adb = CapabilityAdb('''
[ro.build.version.sdk]: [24]
[ro.build.version.release]: [7.0]
[ro.product.cpu.abilist]: [arm64-v8a]
[ro.product.cpu.abi]: [arm64-v8a]
[ro.product.cpu.abi2]: [armeabi-v7a]
''');
      final device = (await adb.getConnectedDevices()).single;
      expect(device.supportedAbis, ['arm64-v8a']);
      expect(device.apiLevel, 24);
      expect(device.androidVersion, '7.0');
      await adb.getConnectedDevices();
      expect(adb.propertyReads, 1);
      adb.connected = false;
      await adb.getConnectedDevices();
      adb.connected = true;
      await adb.getConnectedDevices();
      expect(adb.propertyReads, 2);
    },
  );
  test(
    'legacy ABI fallback works and failed property read retains device',
    () async {
      final adb = CapabilityAdb('''
[ro.product.cpu.abi]: [armeabi-v7a]
[ro.product.cpu.abi2]: [armeabi]
''');
      expect((await adb.getConnectedDevices()).single.supportedAbis, [
        'armeabi-v7a',
        'armeabi',
      ]);
      final failed = CapabilityAdb('');
      final device = (await failed.getConnectedDevices()).single;
      expect(device.apiLevel, isNull);
      expect(device.supportedAbis, isEmpty);
    },
  );
  test(
    'unavailable Wi-Fi rows retain their status without shell commands',
    () async {
      final adb = InstallAdb([
        ProcessResult(
          1,
          0,
          'List of devices attached\r\n'
              '192.0.2.1:5555\tunauthorized\r\n'
              '192.0.2.2:34567\toffline\r\n'
              'usb123\tunauthorized\r\n',
          '',
        ),
      ]);
      final devices = await adb.getConnectedDevices();
      expect(devices.map((d) => (d.ip, d.port, d.status)), [
        ('192.0.2.1', '5555', 'unauthorized'),
        ('192.0.2.2', '34567', 'offline'),
      ]);
      expect(adb.commands, [
        ['devices'],
      ]);
    },
  );
  test(
    'parses mDNS names containing spaces and ignores device-list headers',
    () {
      expect(parseAdbDeviceEntry('adb-123 (2)._adb-tls-connect._tcp\tdevice'), (
        'adb-123 (2)._adb-tls-connect._tcp',
        'device',
      ));
      expect(parseAdbDeviceEntry('192.168.1.172:5555\tdevice'), (
        '192.168.1.172:5555',
        'device',
      ));
      expect(parseAdbDeviceEntry('usb123\tunauthorized'), (
        'usb123',
        'unauthorized',
      ));
      expect(parseAdbDeviceEntry('List of devices attached'), isNull);
    },
  );
  group('desktop mDNS discovery', () {
    test('keeps spaced names and all service types for a tablet', () async {
      const output =
          'List of discovered mdns services\r\n'
          'adb-Bike (2)\t_adb-tls-pairing._tcp\t192.0.2.1:36237\r\n'
          'adb-Bike (2)   _adb-tls-connect._tcp.   192.0.2.1:36329\r\n'
          'adb-Bike\t_adb._tcp.local\t192.0.2.1:5555\r\n';
      final adb = InstallAdb([ProcessResult(1, 0, output, '')]);
      expect(await adb.getMdnsServices(), [
        {
          'name': 'adb-Bike (2)',
          'type': '_adb-tls-pairing._tcp',
          'ip': '192.0.2.1',
          'port': '36237',
        },
        {
          'name': 'adb-Bike (2)',
          'type': '_adb-tls-connect._tcp.',
          'ip': '192.0.2.1',
          'port': '36329',
        },
        {
          'name': 'adb-Bike',
          'type': '_adb._tcp.local',
          'ip': '192.0.2.1',
          'port': '5555',
        },
      ]);
      expect(adb.commands.single, ['mdns', 'services']);
    });

    test('ignores malformed services and invalid IPv4 endpoints', () {
      const output = '''
_adb._tcp 192.0.2.1:5555
speaker _other._tcp 192.0.2.1:5555
adb-test _adb._tcp [fe80::1]:5555
adb-test _adb._tcp 192.0.2.256:5555
adb-test _adb._tcp 192.0.2:5555
adb-test _adb._tcp 192.0.2.1
adb-test _adb._tcp 192.0.2.1:0
adb-test _adb._tcp 192.0.2.1:65536
adb-test _adb._tcp 192.0.2.1:abc
adb-test _adb._tcp 192.0.2.1:5555:5555
adb-test _adb._tcp 192.0.2.1:65535
''';
      expect(parseAdbMdnsServices(output).single['port'], '65535');
    });
  });

  group('parsePlatformToolsRevision', () {
    test('reads the package revision', () {
      const properties = '''
Pkg.Desc = Android SDK Platform-Tools
Pkg.Revision = 37.0.1
''';

      expect(parsePlatformToolsRevision(properties), '37.0.1');
    });

    test('returns null when the revision is absent', () {
      expect(
        parsePlatformToolsRevision('Pkg.Desc = Android SDK Platform-Tools'),
        isNull,
      );
    });
  });

  group('parseDeviceProperties', () {
    test('parses capabilities from one getprop response', () {
      const output = '''
[ro.build.version.sdk]: [24]
[ro.build.version.release]: [7.0]
[ro.product.cpu.abi]: [arm64-v8a]
[ro.product.cpu.abi2]: [armeabi-v7a]
[ro.product.cpu.abilist]: [arm64-v8a,armeabi-v7a,armeabi]
[ro.product.model]: [Ruby]
''';

      final properties = parseDeviceProperties(output);
      expect(properties['ro.build.version.sdk'], '24');
      expect(
        properties['ro.product.cpu.abilist'],
        'arm64-v8a,armeabi-v7a,armeabi',
      );
      expect(properties['ro.product.model'], 'Ruby');
    });

    test('ignores malformed and unrelated lines', () {
      final properties = parseDeviceProperties(
        '[ro.product.model]: [Ruby]\nnot a property\n',
      );
      expect(properties, {'ro.product.model': 'Ruby'});
    });
  });
}

class InstallAdb extends AdbService {
  final List<ProcessResult> results;
  final commands = <List<String>>[];
  final logs = <String>[];

  InstallAdb(this.results) : super(onLog: (_, _) {}) {
    onLog = (message, tag) => logs.add('$tag: $message');
  }

  @override
  bool get isMobile => false;

  @override
  Future<ProcessResult> runAdbCommand(
    List<String> args, {
    bool allowFailure = false,
    Duration? timeout,
    bool logOutput = true,
  }) async {
    if (args.last == installRefusalLogCommand) {
      return ProcessResult(1, 0, '', '');
    }
    commands.add(args);
    return results.removeAt(0);
  }
}

class CapabilityAdb extends AdbService {
  final String properties;
  int propertyReads = 0;
  bool connected = true;
  CapabilityAdb(this.properties) : super(onLog: (_, _) {});
  @override
  bool get isMobile => false;
  @override
  Future<ProcessResult> runAdbCommand(
    List<String> args, {
    bool allowFailure = false,
    Duration? timeout,
    bool logOutput = true,
  }) async {
    if (args.first == 'devices') {
      return ProcessResult(
        1,
        0,
        'List of devices attached\n${connected ? 'usb123\tdevice\n' : ''}',
        '',
      );
    }
    propertyReads++;
    return ProcessResult(1, 0, properties, '');
  }
}
