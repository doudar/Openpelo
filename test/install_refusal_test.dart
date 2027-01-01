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
  String Function() deviceLog = () => _log;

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
  group('installRefusals', () {
    test('finds refusals with either line ending', () {
      final refusals = installRefusals(_log);
      expect(refusals, hasLength(1));
      expect(installRefusals(_log.replaceAll('\n', '\r\n')), refusals);
    });

    test('tells apart refusals in the same second', () {
      final later = _log.replaceAll('40.843', '40.950');
      expect(
        installRefusals('$_log$later').difference(installRefusals(_log)),
        hasLength(1),
      );
    });

    test('ignores other output and the same words from another tag', () {
      expect(installRefusals(''), isEmpty);
      expect(
        installRefusals(_log.replaceAll(' PackageManager:', ' SomeApp:')),
        isEmpty,
      );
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
        return started ? _log : '';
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
      adb.deviceLog = () => '';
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

    test('an earlier refusal does not stop a new install', () async {
      adb.deviceLog = () => _log;
      var finished = false;
      final install = adb
          .installApk('bike', '/a.apk')
          .whenComplete(() => finished = true);
      await Future<void>.delayed(const Duration(seconds: 1));
      expect(finished, isFalse);
      Process.killPid(int.parse((await installPid.readAsString()).trim()));
      expect(await install, isNot(installRefusedMessage));
    });

    test('a new refusal is found after an earlier one', () async {
      final newer = _log.replaceAll('40.843', '40.950');
      adb.deviceLog = () {
        final started = installPid.existsSync() && installPid.lengthSync() > 0;
        return started ? '$_log$newer' : _log;
      };
      expect(
        await adb
            .installApk('bike', '/a.apk')
            .timeout(const Duration(seconds: 10)),
        installRefusedMessage,
      );
      await expectStopped();
    });
  });
}
