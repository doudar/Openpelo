import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openpelo/services/adb_service.dart';
import 'package:openpelo/services/local_packages.dart';

class _InventoryAdb extends AdbService {
  _InventoryAdb(this.listing, {this.versions})
    : super(onLog: (_, _) => fail('Raw package data reached the log'));

  final String listing;
  final String? versions;
  final commands = <String>[];

  @override
  Future<ProcessResult> runAdbCommand(
    List<String> args, {
    bool allowFailure = false,
    Duration? timeout,
    bool logOutput = true,
  }) async {
    expect(args.take(3), ['-s', 'bike', 'shell']);
    expect(logOutput, isFalse);
    expect(timeout, isNotNull);
    commands.add(args.last);
    final output = args.last.startsWith('pm ') ? listing : versions;
    return ProcessResult(1, output == null ? 1 : 0, output ?? '', '');
  }
}

void main() {
  test('ADB joins owner packages with versions in two quiet calls', () async {
    final adb = _InventoryAdb(
      'package:org.example.app\r\n'
      '__OPENPELO_SYSTEM_APPS__\r\n'
      'package:com.example.tv\r\n'
      'package:org.example.other\r\n',
      versions: '''
  Package [org.example.app] (aaa):
    versionCode=4294967300 minSdk=24 targetSdk=31
    versionName=2.1 Beta 3
  Package [com.example.tv] (bbb):
    versionName=1.3
    versionCode=31
  Package [com.example.tv] (ccc):
    versionName=1.0
    versionCode=10
  Package [org.example.removed] (ddd):
    versionCode=500
  Package [org.example.other] (eee):
    versionCode=9
    versionName=null''',
    );
    final apps = await adb.catalogInstalledApps('bike');
    expect(adb.commands, [
      'pm list packages -3 --user 0 && echo __OPENPELO_SYSTEM_APPS__ && pm list packages -s --user 0',
      startsWith('dumpsys package packages | grep '),
    ]);
    expect(apps.map((app) => app.packageName), [
      'org.example.app',
      'com.example.tv',
      'org.example.other',
    ]);
    expect(apps.first.isSystemApp, isFalse);
    expect(apps[1].isSystemApp, isTrue);
    expect(apps.map((app) => app.versionCode), [4294967300, 31, 9]);
    expect(apps.map((app) => app.versionName), ['2.1 Beta 3', '1.3', null]);
  });

  test('ADB keeps the installed set when dumpsys is restricted', () async {
    final adb = _InventoryAdb('__OPENPELO_SYSTEM_APPS__\npackage:android');
    final app = (await adb.catalogInstalledApps('bike')).single;
    expect(app.packageName, 'android');
    expect(app.isSystemApp, isTrue);
    expect(app.versionCode, isNull);
    expect(app.versionName, isNull);
  });

  test('ADB inventory failures do not look like no installed apps', () async {
    for (final listing in [
      '',
      'Error: permission denied',
      'package:',
      'package:org.example.app',
      'package:org.example.app\n__OPENPELO_SYSTEM_APPS__\n',
      'package:android\nError: connection interrupted',
    ]) {
      final adb = _InventoryAdb(listing);
      await expectLater(
        adb.catalogInstalledApps('bike'),
        throwsFormatException,
      );
      expect(adb.commands, hasLength(1));
    }
  });

  final messenger =
      TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
  const channel = MethodChannel('com.doudar.openpelo/packages');
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test(
    'Android only inspects distinct catalog IDs and reads long codes',
    () async {
      messenger.setMockMethodCallHandler(channel, (call) async {
        expect(call.method, 'catalogInstalledApps');
        expect(call.arguments, ['com.example.tv', 'com.example.absent']);
        return [
          {
            'packageName': 'com.example.tv',
            'versionCode': 4294967301,
            'versionName': '1.2.3',
            'isSystemApp': true,
          },
        ];
      });
      final apps = await LocalPackages().catalogInstalledApps([
        'com.example.tv',
        'com.example.absent',
        'com.example.tv',
      ]);
      final app = apps.single;
      expect(app.packageName, 'com.example.tv');
      expect(app.versionCode, 4294967301);
      expect(app.versionName, '1.2.3');
      expect(app.isSystemApp, isTrue);
    },
  );

  test('local uninstall reflects the Android confirmation result', () async {
    for (final accepted in [false, true]) {
      messenger.setMockMethodCallHandler(channel, (call) async {
        expect(call.method, 'uninstall');
        expect(call.arguments, 'org.example.app');
        return accepted;
      });
      expect(await LocalPackages().uninstall('org.example.app'), accepted);
    }
  });
}
