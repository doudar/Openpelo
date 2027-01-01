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

const _uuid = '11111111-2222-3333-4444-555555555555';
const _games = {'ROUVY': 540493292, 'Zwift': 1355699539, 'MyWhoosh': 501519789};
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
  String reply = 'Broadcast completed: result=1, data="OPENPELO_CONFIGURED"';
  String installResult = 'Success';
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

  test(
    'checks and installs the bundled APK and sends typed IDs to the selected bike',
    () async {
      await provider.installStreamIcons(_bike, _uuid, _games);
      expect(adb.actions, [
        'install bike stream-icons.apk',
        '-s bike shell am broadcast --include-stopped-packages --user 0 '
            '-n com.doudar.openpelo.streams/.Configure --es UUID $_uuid '
            '--ei ROUVY 540493292 --ei Zwift 1355699539 --ei MyWhoosh 501519789',
      ]);
      expect(adb.staged!.existsSync(), isFalse);
      expect(provider.isBusy, isFalse);
    },
  );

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
    expect(adb.actions, isEmpty);
    expect(provider.isBusy, isFalse);
  });

  test('switching targets after installation prevents configuration', () async {
    adb.onInstall = () => provider.selectedDevice = null;
    await expectLater(
      provider.installStreamIcons(_bike, _uuid, _games),
      throwsStateError,
    );
    expect(adb.actions, ['install bike stream-icons.apk']);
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
