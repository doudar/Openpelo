import 'dart:async';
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

DeviceModel _device(String serial) => DeviceModel(
  serial: serial,
  status: 'device',
  transport: 'usb',
  apiLevel: 30,
);

AppModel _app(String name, String id) => AppModel(
  name: name,
  description: '',
  url: 'https://example.org/$name.apk',
  packageId: id,
  metadata: ApkMetadata(
    minSdk: 21,
    nativeAbis: [],
    packageId: id,
    versionCode: 2,
  ),
);

final _player = _app('Player', 'org.example.player');
final _variant = _app('Alternate', _player.packageId!);
final _reader = _app('Reader', 'org.example.reader');

InstalledAppModel _installed(AppModel app, int code) => InstalledAppModel(
  packageName: app.packageId!,
  label: app.name,
  isSystemApp: false,
  versionCode: code,
  versionName: '$code.0',
);

class _Adb extends AdbService {
  _Adb() : super(onLog: (_, _) {});

  final actions = <String>[];
  final installed = [_installed(_reader, 1)];
  Future<List<InstalledAppModel>>? pendingScan;
  String? installError;

  @override
  Future<List<InstalledAppModel>> catalogInstalledApps(String serial) async =>
      pendingScan ?? List.of(installed);

  @override
  Future<String> installApk(String serial, String apkPath) async {
    actions.add('install $serial');
    if (installError != null) return installError!;
    installed.add(_installed(_player, 2));
    return 'Success';
  }

  @override
  Future<String> uninstallPackage(String serial, String packageName) async {
    actions.add('uninstall $serial $packageName');
    installed.removeWhere((app) => app.packageName == packageName);
    return 'Success\r\n';
  }
}

class _Staging extends LocalPackages {
  @override
  Future<Directory> stagingDirectory() => Directory.systemTemp.createTemp();
}

class _Probe extends ApkProbeService {
  @override
  Future<ApkMetadata> inspectFile(
    File file, {
    bool allowSplits = false,
  }) async => _player.metadata!;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late AppProvider provider;
  late _Adb adb;
  late Completer<void> downloading;
  late Completer<bool> download;

  setUp(() async {
    adb = _Adb();
    downloading = Completer();
    download = Completer();
    provider = AppProvider(
      adbService: adb,
      localPackages: _Staging(),
      catalogService: CatalogService(probeService: _Probe()),
      downloadFile: (url, file, {onBytes}) async {
        if (!downloading.isCompleted) downloading.complete();
        if (!await download.future) return false;
        await file.writeAsBytes([0x50, 0x4b, 0x03, 0x04]);
        return true;
      },
    )..selectedDevice = _device('bike');
    addTearDown(provider.dispose);
    provider.availableApps = {
      for (final app in [_player, _variant, _reader]) app.name: app,
    };
    await provider.refreshInstalledApps();
  });

  Future<void> queue(AppModel app, {bool uninstall = false}) =>
      provider.queueCatalogAction(
        app,
        uninstall: uninstall,
        onConfirmReinstall: (_) async => false,
      );

  test(
    'runs clicks in order and locks all variants of a pending package',
    () async {
      final install = queue(_player);
      await downloading.future;
      expect(provider.isBusy, isTrue);
      expect(provider.isCatalogAppPending(_player), isTrue);
      expect(provider.canQueueCatalogApp(_player), isFalse);
      expect(provider.canQueueCatalogApp(_variant), isFalse);
      expect(provider.canQueueCatalogApp(_reader), isTrue);
      final remove = queue(_reader, uninstall: true);
      final duplicate = queue(_variant);
      expect(provider.isCatalogAppPending(_reader), isTrue);
      expect(provider.canQueueCatalogApp(_reader), isFalse);
      expect(adb.actions, isEmpty);

      download.complete(true);
      await Future.wait([install, remove, duplicate]);
      expect(adb.actions, [
        'install bike',
        'uninstall bike ${_reader.packageId}',
      ]);
      expect(provider.installedAppFor(_player)?.versionCode, 2);
      expect(provider.installedAppFor(_variant)?.versionName, '2.0');
      expect(provider.installedAppFor(_reader), isNull);
      expect(provider.isBusy, isFalse);
      expect(provider.canQueueCatalogApp(_player), isTrue);
      expect(provider.canQueueCatalogApp(_reader), isTrue);
    },
  );

  test('a failed download releases its row and advances the queue', () async {
    final install = queue(_player);
    await downloading.future;
    final remove = queue(_reader, uninstall: true);
    download.complete(false);
    await Future.wait([install, remove]);
    expect(adb.actions, ['uninstall bike ${_reader.packageId}']);
    expect(provider.installedAppFor(_player), isNull);
    expect(provider.canQueueCatalogApp(_player), isTrue);
  });

  test('rechecks waiting apps and skips a newly detected downgrade', () async {
    final install = queue(_player);
    await downloading.future;
    final update = queue(_reader);
    adb.installed[0] = _installed(_reader, 3);
    download.complete(true);
    await Future.wait([install, update]);
    expect(adb.actions, ['install bike']);
    expect(provider.logs.last.message, contains('Skipped Reader'));
    expect(provider.isBusy, isFalse);
  });

  test('system apps do not offer or run an uninstall', () async {
    adb.installed[0] = InstalledAppModel(
      packageName: _reader.packageId!,
      label: _reader.name,
      isSystemApp: true,
    );
    await provider.refreshInstalledApps();
    expect(provider.canUninstallCatalogApp(_reader), isFalse);
    await queue(_reader, uninstall: true);
    expect(adb.actions, isEmpty);
  });

  test('declining a signing conflict keeps the old install', () async {
    adb.installed.add(_installed(_player, 1));
    await provider.refreshInstalledApps();
    adb.installError = 'Failure [INSTALL_FAILED_UPDATE_INCOMPATIBLE]';
    final install = queue(_player);
    await downloading.future;
    download.complete(true);
    await install;
    expect(adb.actions, ['install bike']);
    expect(provider.installedAppFor(_player)?.versionCode, 1);
    expect(provider.canQueueCatalogApp(_player), isTrue);
  });

  test('a target change cancels both active and waiting actions', () async {
    final install = queue(_player);
    await downloading.future;
    final remove = queue(_reader, uninstall: true);
    provider.selectedDevice = _device('other');
    download.complete(true);
    await Future.wait([install, remove]);
    expect(adb.actions, isEmpty);
    expect(provider.isBusy, isFalse);
    expect(provider.isCatalogAppPending(_player), isFalse);
    expect(provider.isCatalogAppPending(_reader), isFalse);
  });

  test('a failed scan never classifies unknown apps as uninstalled', () async {
    provider.setAppCategory('All apps');
    provider.setAppStatusFilter(AppStatusFilter.installed);
    expect(provider.visibleApps, [_reader]);
    provider.setAppStatusFilter(AppStatusFilter.uninstalled);
    expect(provider.visibleApps, [_player, _variant]);
    adb.pendingScan = Future.error(StateError('Disconnected'));
    await provider.refreshInstalledApps();
    expect(provider.hasInstalledAppInfo, isFalse);
    expect(provider.visibleApps, isEmpty);
    await queue(_reader, uninstall: true);
    expect(adb.actions, isEmpty);
  });

  test(
    'a late scan cannot overwrite installed versions on a new target',
    () async {
      final old = Completer<List<InstalledAppModel>>();
      adb.pendingScan = old.future;
      final scan = provider.refreshInstalledApps();
      provider.selectedDevice = _device('other');
      adb.pendingScan = null;
      adb.installed.clear();
      await provider.refreshInstalledApps();
      old.complete([_installed(_reader, 1)]);
      await scan;
      expect(provider.hasInstalledAppInfo, isTrue);
      expect(provider.installedAppFor(_reader), isNull);
    },
  );
}
