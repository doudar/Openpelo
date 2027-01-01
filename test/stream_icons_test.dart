import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:openpelo/models/apk_metadata.dart';
import 'package:openpelo/models/app_model.dart';
import 'package:openpelo/models/device_model.dart';
import 'package:openpelo/models/installed_app_model.dart';
import 'package:openpelo/providers/app_provider.dart';
import 'package:openpelo/services/adb_service.dart';
import 'package:openpelo/services/apk_probe_service.dart';
import 'package:openpelo/services/catalog_service.dart';
import 'package:openpelo/services/local_packages.dart';
import 'package:openpelo/services/moonlight_shortcuts.dart';

const _uuid = '11111111-2222-3333-4444-555555555555';
const _games = {'ROUVY': 540493292, 'Zwift': 1355699539, 'MyWhoosh': 501519789};
const _package = 'com.doudar.openpelo.streams';
const _apk = '/data/app/~~I3+abc==/$_package-Xy4_vA==/base.apk';
const _pathQuery = '-s bike shell pm path --user 0 $_package';
const _hashQuery = '-s bike shell sha256sum $_apk';
const _launcherQuery =
    '-s bike shell cmd package query-activities --brief --user 0 '
    '-a android.intent.action.MAIN -c android.intent.category.LAUNCHER -p $_package';
const _install = 'install bike stream-icons.apk';
const _configure =
    '-s bike shell am broadcast --include-stopped-packages --user 0 '
    '-n $_package/.Configure --es UUID $_uuid '
    '--ei ROUVY 540493292 --ei Zwift 1355699539 --ei MyWhoosh 501519789';
final _bike = DeviceModel(
  serial: 'bike',
  status: 'device',
  transport: 'usb',
  apiLevel: 29,
);
final _moonlight = AppModel(
  name: 'Moonlight Streaming',
  description: '',
  recommendationId: 'moonlight',
  url: 'https://example.org/moonlight.apk',
  assetName: 'moonlight.apk',
  packageId: 'com.limelight',
  metadata: ApkMetadata(
    packageId: 'com.limelight',
    versionCode: 315,
    minSdk: 21,
    nativeAbis: [],
  ),
);

class _Staging extends LocalPackages {
  @override
  Future<Directory> stagingDirectory() => Directory.systemTemp.createTemp();
}

class _Probe extends ApkProbeService {
  @override
  Future<ApkMetadata> inspectFile(File file, {bool allowSplits = false}) async {
    // Stub only the network download. Inspect the actual bundled launcher APK.
    if (file.uri.pathSegments.last == _moonlight.assetName) {
      return _moonlight.metadata!;
    }
    return super.inspectFile(file, allowSplits: allowSplits);
  }
}

class _Adb extends AdbService {
  _Adb() : super(onLog: (_, _) {});

  final actions = <String>[];
  final installed = <InstalledAppModel>[];
  String packagePath = '';
  String digest = MoonlightShortcuts.helperSha256;
  int shortcutExitCode = 0;
  int launcherExitCode = 0;
  String activities = '  $_package/.ROUVY\n';
  void Function()? onHash;
  String reply = 'Broadcast completed: result=1, data="OPENPELO_CONFIGURED"';
  String installResult = 'Success';
  String uninstallResult = 'Success\r\n';
  void Function()? onInstall;
  File? staged;

  @override
  Future<List<InstalledAppModel>> catalogInstalledApps(String serial) async {
    actions.add('scan $serial');
    return installed;
  }

  @override
  Future<String> installApk(String serial, String apkPath) async {
    final file = staged = File(apkPath);
    actions.add('install $serial ${file.uri.pathSegments.last}');
    onInstall?.call();
    return installResult;
  }

  @override
  Future<String> uninstallPackageUser0(
    String serial,
    String packageName,
  ) async {
    actions.add('uninstall --user 0 $serial $packageName');
    return uninstallResult;
  }

  @override
  Future<bool> launchPackage(String serial, String packageName) async {
    actions.add('launch $serial $packageName');
    return true;
  }

  @override
  Future<ProcessResult> runAdbCommand(
    List<String> args, {
    bool allowFailure = false,
    Duration? timeout,
    bool logOutput = true,
  }) async {
    actions.add(args.join(' '));
    if (args[3] == 'dumpsys') {
      expect(logOutput, isFalse);
      return ProcessResult(0, shortcutExitCode, '''
ShortcutInfo {id=$_uuid, flags=0x1, packageName=com.limelight}
ShortcutInfo {id=${_uuid}1355699539, flags=0x2, packageName=com.limelight}
''', '');
    }
    if (args[3] == 'cmd') {
      expect(logOutput, isFalse);
      return ProcessResult(0, launcherExitCode, activities, '');
    }
    if (args[3] == 'pm') {
      return ProcessResult(0, 0, packagePath, '');
    }
    if (args[3] == 'sha256sum') {
      onHash?.call();
      return ProcessResult(0, 0, '$digest  $_apk\r\n', '');
    }
    return ProcessResult(0, 0, reply, '');
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late _Adb adb;
  late AppProvider provider;

  setUp(() {
    adb = _Adb();
    provider = AppProvider(
      adbService: adb,
      localPackages: _Staging(),
      catalogService: CatalogService(probeService: _Probe()),
      downloadFile: (url, file, {onBytes}) async {
        expect(url.toString(), _moonlight.url);
        await file.writeAsBytes([0x50, 0x4b, 0x03, 0x04]);
        return true;
      },
    )..selectedDevice = _bike;
    addTearDown(provider.dispose);
  });

  void existingMoonlight(int? version) => adb.installed.add(
    InstalledAppModel(
      packageName: 'com.limelight',
      label: 'Moonlight',
      isSystemApp: false,
      versionCode: version,
    ),
  );

  for (final version in [314, 315, null]) {
    test(
      'launches installed Moonlight ($version) without replacing it',
      () async {
        existingMoonlight(version);
        await provider.prepareMoonlight(_bike);
        expect(adb.actions, ['scan bike', 'launch bike com.limelight']);
        expect(provider.isBusy, isFalse);
      },
    );
  }

  test('missing Moonlight needs a verified download for this device', () async {
    await expectLater(provider.prepareMoonlight(_bike), throwsStateError);
    expect(adb.actions, ['scan bike']);
    expect(provider.isBusy, isFalse);
  });

  test(
    'installs missing Moonlight from the verified catalog before opening it',
    () async {
      provider.availableApps = {_moonlight.name: _moonlight};
      await provider.prepareMoonlight(_bike);
      expect(adb.actions, [
        'scan bike',
        'install bike moonlight.apk',
        'scan bike',
        'launch bike com.limelight',
      ]);
      expect(adb.staged!.existsSync(), isFalse);
    },
  );

  test(
    'an incompatible Moonlight update never uninstalls a paired client',
    () async {
      existingMoonlight(313);
      provider.availableApps = {_moonlight.name: _moonlight};
      adb.installResult = 'Failure [INSTALL_FAILED_UPDATE_INCOMPATIBLE]';
      await expectLater(provider.prepareMoonlight(_bike), throwsStateError);
      expect(adb.actions, ['scan bike', 'install bike moonlight.apk']);
      expect(provider.isBusy, isFalse);
    },
  );

  test('switching targets during the scan cancels Moonlight launch', () async {
    existingMoonlight(315);
    final launch = provider.prepareMoonlight(_bike);
    provider.selectedDevice = null;
    await expectLater(launch, throwsStateError);
    expect(adb.actions, ['scan bike']);
    expect(provider.isBusy, isFalse);
  });

  for (final success in [true, false]) {
    test(
      'queries launcher aliases independently of a shortcut dump (success $success)',
      () async {
        adb.shortcutExitCode = success ? 0 : 1;
        final result = await provider.streamShortcuts(_bike, _uuid);
        expect(result.hasHost, success);
        expect(result.pinnedIds, success ? {1355699539} : <int>{});
        expect(result.launcherGames, {'ROUVY'});
        expect(adb.actions, [
          '-s bike shell dumpsys shortcut --user 0 -p com.limelight',
          _launcherQuery,
        ]);
      },
    );
  }

  group('installedStreamIcons', () {
    test(
      'reads only enabled helper aliases without a Moonlight host',
      () async {
        adb.activities =
            '''
  $_package/.ROUVY
  $_package/$_package.Zwift
  $_package/.Zwift
  $_package/.Unknown
  another.package/.MyWhoosh
''';
        final icons = provider.installedStreamIcons(_bike);
        expect(provider.isBusy, isFalse);
        expect(await icons, {'ROUVY', 'Zwift'});
        expect(adb.actions, [_launcherQuery]);
      },
    );

    test('can read during another operation without blocking it', () async {
      existingMoonlight(315);
      final launch = provider.prepareMoonlight(_bike);
      expect(provider.isBusy, isTrue);
      final icons = provider.installedStreamIcons(_bike);
      expect(provider.isBusy, isTrue);
      expect(await icons, {'ROUVY'});
      await launch;
      expect(adb.actions, [
        'scan bike',
        _launcherQuery,
        'launch bike com.limelight',
      ]);
    });

    test('ignores partial output from a failed query', () async {
      adb.launcherExitCode = 1;
      expect(await provider.installedStreamIcons(_bike), isEmpty);
      expect(adb.actions, [_launcherQuery]);
    });

    test('skips local, offline and unselected devices', () async {
      for (final device in [
        DeviceModel(serial: 'local', status: 'device', transport: 'local'),
        DeviceModel(serial: 'bike', status: 'offline', transport: 'usb'),
      ]) {
        provider.selectedDevice = device;
        expect(await provider.installedStreamIcons(device), isEmpty);
      }
      expect(await provider.installedStreamIcons(_bike), isEmpty);
      expect(adb.actions, isEmpty);
    });

    test('discards results after the selection changes', () async {
      final icons = provider.installedStreamIcons(_bike);
      provider.selectedDevice = null;
      expect(await icons, isEmpty);
      expect(adb.actions, [_launcherQuery]);
    });

    test(
      'discards pending results and skips new reads after disposal',
      () async {
        final app = AppProvider(adbService: adb)..selectedDevice = _bike;
        final icons = app.installedStreamIcons(_bike);
        app.dispose();
        expect(await icons, isEmpty);
        expect(await app.installedStreamIcons(_bike), isEmpty);
        expect(adb.actions, [_launcherQuery]);
      },
    );
  });

  test(
    'checks and installs the bundled APK and sends typed IDs to the selected bike',
    () async {
      await provider.installStreamIcons(_bike, _uuid, _games);
      expect(adb.actions, [_pathQuery, _install, _configure]);
      expect(adb.staged!.existsSync(), isFalse);
      expect(provider.isBusy, isFalse);
    },
  );

  test(
    'a verified helper rebinds the same launcher aliases without installing',
    () async {
      adb.packagePath = 'package:$_apk\r\n';
      await provider.installStreamIcons(_bike, _uuid, _games);
      expect(adb.actions, [_pathQuery, _hashQuery, _configure]);
      expect(adb.staged, isNull);
      expect(provider.isBusy, isFalse);
    },
  );

  test(
    'a different APK digest requires the bundled helper before setup',
    () async {
      adb.packagePath = 'package:$_apk';
      adb.digest = '0' * 64;
      await provider.installStreamIcons(_bike, _uuid, _games);
      expect(adb.actions, [_pathQuery, _hashQuery, _install, _configure]);
      expect(adb.staged!.existsSync(), isFalse);
      expect(provider.isBusy, isFalse);
    },
  );

  for (final (reason, path) in [
    ('traversal', 'package:/data/app/../$_package/base.apk'),
    ('unexpected directory', 'package:/sdcard/$_package/base.apk'),
    ('extra shell input', 'package:$_apk; echo invalid'),
    ('multiple results', 'package:$_apk\npackage:$_apk'),
  ]) {
    test('invalid package paths never reach the shell ($reason)', () async {
      adb.packagePath = path;
      await provider.installStreamIcons(_bike, _uuid, _games);
      expect(adb.actions, [_pathQuery, _install, _configure]);
      expect(provider.isBusy, isFalse);
    });
  }

  for (final matches in [true, false]) {
    test(
      'changing target during hash check cancels setup (matching APK $matches)',
      () async {
        adb.packagePath = 'package:$_apk';
        if (!matches) adb.digest = '0' * 64;
        adb.onHash = () => provider.selectedDevice = null;
        await expectLater(
          provider.installStreamIcons(_bike, _uuid, _games),
          throwsStateError,
        );
        expect(adb.actions, [_pathQuery, _hashQuery]);
        expect(adb.staged, isNull);
        expect(provider.isBusy, isFalse);
      },
    );
  }

  group('removeStreamIcons', () {
    const remove = 'uninstall --user 0 bike $_package';
    setUp(() => adb.packagePath = 'package:$_apk');

    test('removes only the verified helper for the launcher user', () async {
      await provider.removeStreamIcons(_bike);
      expect(adb.actions, [_pathQuery, _hashQuery, remove]);
      expect(provider.isBusy, isFalse);
    });

    test('never removes or replaces an unverified helper', () async {
      adb.digest = '0' * 64;
      await expectLater(provider.removeStreamIcons(_bike), throwsStateError);
      expect(adb.actions, [_pathQuery, _hashQuery]);
      expect(provider.isBusy, isFalse);
    });

    test('changing the target during verification cancels removal', () async {
      adb.onHash = () => provider.selectedDevice = null;
      await expectLater(provider.removeStreamIcons(_bike), throwsStateError);
      expect(adb.actions, [_pathQuery, _hashQuery]);
      expect(provider.isBusy, isFalse);
    });

    test('requires an explicit success from the package manager', () async {
      adb.uninstallResult = 'Failure [DELETE_FAILED_INTERNAL_ERROR]';
      await expectLater(provider.removeStreamIcons(_bike), throwsStateError);
      expect(adb.actions, [_pathQuery, _hashQuery, remove]);
      expect(provider.isBusy, isFalse);
    });
  });

  test('invalid hosts, app names and IDs never reach ADB', () async {
    for (final (uuid, games) in [
      ('$_uuid --es other value', _games),
      (_uuid, <String, int>{}),
      (_uuid, {'Zwift --ei other': 1}),
      (_uuid, {'ROUVY': 0}),
      (_uuid, {'MyWhoosh': 0x80000000}),
    ]) {
      await expectLater(
        provider.installStreamIcons(_bike, uuid, games),
        throwsFormatException,
      );
    }
    expect(adb.actions, isEmpty);
    expect(provider.isBusy, isFalse);
  });

  test('the launcher APK must support the selected Android version', () async {
    final oldBike = DeviceModel(
      serial: 'old-bike',
      status: 'device',
      transport: 'usb',
      apiLevel: 15,
    );
    provider.selectedDevice = oldBike;
    await expectLater(
      provider.installStreamIcons(oldBike, _uuid, _games),
      throwsStateError,
    );
    expect(adb.actions, ['-s old-bike shell pm path --user 0 $_package']);
    expect(provider.isBusy, isFalse);
  });

  test('switching targets after installation prevents configuration', () async {
    adb.onInstall = () => provider.selectedDevice = null;
    await expectLater(
      provider.installStreamIcons(_bike, _uuid, _games),
      throwsStateError,
    );
    expect(adb.actions, [_pathQuery, _install]);
    expect(adb.staged!.existsSync(), isFalse);
    expect(provider.isBusy, isFalse);
  });

  test(
    'requires confirmation from the icon receiver before reporting success',
    () async {
      adb.reply = 'Broadcast completed: result=0';
      await expectLater(
        provider.installStreamIcons(_bike, _uuid, {'Zwift': 1355699539}),
        throwsStateError,
      );
      expect(adb.actions.last, endsWith('UUID $_uuid --ei Zwift 1355699539'));
      expect(adb.staged!.existsSync(), isFalse);
      expect(provider.isBusy, isFalse);
    },
  );
}
