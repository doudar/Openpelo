import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:openpelo/services/adb_service.dart';
import 'package:openpelo/services/install_refusal.dart';

// Captured from a Peloton running Android 7.
const _log = '''
--------- beginning of main
12-28 21:27:40.842   576   618 D PackageManager: verifying signatures
12-28 21:27:40.843   576   618 D PackageManager: keys mismatch. install denied
12-28 21:27:40.843   576   618 E PackageManager: Install not allowed
''';

/// Answers log checks itself and runs everything else as a real process.
class _Adb extends AdbService {
  _Adb(String executable)
    : super(onLog: (_, _) {}, executablePath: executable) {
    onLog = (message, tag) => logs.add('$tag: $message');
    installCheckInterval = const Duration(milliseconds: 100);
  }

  final logs = <String>[];
  String Function() deviceLog = () => '2026-12-28 21:27:41\n$_log';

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
      return ProcessResult(1, 0, deviceLog(), '');
    }
    return super.runAdbCommand(
      args,
      allowFailure: allowFailure,
      timeout: timeout,
      logOutput: logOutput,
    );
  }
}

void main() {
  group('hasInstallRefusal', () {
    const elapsed = Duration(seconds: 10);

    test('finds a refusal from this install, with either line ending', () {
      const output = '2026-12-28 21:27:45\n$_log';
      expect(hasInstallRefusal(output, elapsed), isTrue);
      expect(
        hasInstallRefusal(output.replaceAll('\n', '\r\n'), elapsed),
        isTrue,
      );
    });

    test('ignores older refusals and unreadable output', () {
      expect(hasInstallRefusal('2026-12-28 21:28:00\n$_log', elapsed), isFalse);
      expect(hasInstallRefusal(_log, elapsed), isFalse);
      expect(hasInstallRefusal('', elapsed), isFalse);
    });

    test('ignores the same words from another tag', () {
      final other = _log.replaceAll(' PackageManager:', ' SomeApp:');
      expect(
        hasInstallRefusal('2026-12-28 21:27:45\n$other', elapsed),
        isFalse,
      );
    });

    test('handles an install spanning New Year', () {
      final log = _log.replaceAll('12-28 21:27:40', '12-31 23:59:58');
      expect(hasInstallRefusal('2027-01-01 00:00:02\n$log', elapsed), isTrue);
    });
  });

  // These tests use a shell script as ADB.
  if (Platform.isWindows) return;

  group('stalled installs', () {
    late Directory temp;
    late File installPid;
    late _Adb adb;

    setUp(() async {
      temp = await Directory.systemTemp.createTemp('fake-adb-');
      installPid = File('${temp.path}/pid');
      // Hang on installs like the device did; other commands succeed.
      final script = File('${temp.path}/adb');
      await script.writeAsString('''
#!/bin/sh
case "\$*" in
  *install*-r*) echo \$\$ > "${installPid.path}"; exec sleep 20 ;;
esac
echo "\$*" >> "${temp.path}/commands"
''');
      await Process.run('chmod', ['+x', script.path]);
      adb = _Adb(script.path);
      // A device can only refuse an install that has started.
      adb.deviceLog = () {
        final started = installPid.existsSync() && installPid.lengthSync() > 0;
        return '2026-12-28 21:27:41\n${started ? _log : ''}';
      };
    });
    tearDown(() => temp.delete(recursive: true));

    Future<void> expectStopped() async {
      final pid = (await installPid.readAsString()).trim();
      for (var i = 0; i < 50; i++) {
        if ((await Process.run('kill', ['-0', pid])).exitCode != 0) return;
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      fail('The refused install is still running.');
    }

    final installs = <String, Future<String> Function()>{
      'adb install': () => adb.installApk('bike', '/a.apk'),
      'split install': () =>
          adb.installSplitApks('bike', ['/base.apk', '/arm.apk']),
      'copied install': () => adb.installApkWithProgress(
        'bike',
        '/a.apk',
        onBytes: (_) {},
        onCopied: (_) {},
      ),
    };
    for (final MapEntry(key: name, value: install) in installs.entries) {
      test('$name stops and explains a refusal', () async {
        expect(
          await install().timeout(const Duration(seconds: 10)),
          installRefusedMessage,
        );
        await expectStopped();
        if (name == 'copied install') {
          final commands = await File('${temp.path}/commands').readAsString();
          expect(commands, contains('shell rm -f /data/local/tmp/'));
        }
      });
    }

    test('a slow install without a refusal keeps running', () async {
      adb.deviceLog = () => '2026-12-28 21:27:41\n';
      adb.slowInstallNotice = const Duration(milliseconds: 200);
      var finished = false;
      final install = adb
          .installApk('bike', '/a.apk')
          .whenComplete(() => finished = true);
      await Future<void>.delayed(const Duration(seconds: 1));
      expect(finished, isFalse);
      expect(
        adb.logs.where((line) => line.contains('Still waiting')),
        hasLength(1),
      );
      Process.killPid(int.parse((await installPid.readAsString()).trim()));
      expect(await install, isNot(installRefusedMessage));
    });
  });
}
