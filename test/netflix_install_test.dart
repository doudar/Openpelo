import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openpelo/models/apk_metadata.dart';
import 'package:openpelo/models/app_model.dart';
import 'package:openpelo/models/device_model.dart';
import 'package:openpelo/providers/app_provider.dart';
import 'package:openpelo/services/adb_service.dart';
import 'package:openpelo/services/apk_probe_service.dart';
import 'package:openpelo/services/catalog_service.dart';
import 'package:openpelo/services/install_refusal.dart';
import 'package:openpelo/services/local_packages.dart';

const _netflix = 'com.netflix.mediaclient';
const _plugin = 'com.onepeloton.systempluginui';
const _checks = [
  '-s bike shell pm list packages --user 0 $_netflix',
  '-s bike shell pm list packages --user 0 $_plugin',
];

class _Adb extends AdbService {
  _Adb() : super(onLog: (_, _) {}) {
    onLog = (message, tag) => logs.add('$tag: $message');
  }

  final logs = <String>[];
  final commands = <String>[];
  String pluginListing = 'package:$_plugin';
  String? installError;
  bool failAppOps = false;
  void Function()? onPluginCheck;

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
    commands.add(args.join(' '));
    if (args[2] == 'install-multiple') {
      if (installError != null) return ProcessResult(1, 1, '', installError);
      return ProcessResult(1, 0, 'Success\r\n', '');
    }
    if (args[2] == 'uninstall') {
      installError = null;
      return ProcessResult(1, 0, 'Success', '');
    }
    if (args.contains('packages')) {
      if (args.last == _plugin) onPluginCheck?.call();
      final listing = args.last == _plugin
          ? pluginListing
          : 'package:$_netflix';
      return ProcessResult(1, 0, listing, '');
    }
    if (failAppOps && args.contains('appops')) {
      return ProcessResult(1, 1, '', 'Permission denied');
    }
    return ProcessResult(1, 0, '', '');
  }
}

class _Staging extends LocalPackages {
  @override
  Future<bool> installSplits(List<File> files) async => true;

  @override
  Future<Directory> stagingDirectory() =>
      Directory.systemTemp.createTemp('openpelo-test-');
}

class _Probe extends ApkProbeService {
  final manifests = <String, ApkMetadata>{};

  @override
  Future<ApkMetadata> inspectFile(
    File file, {
    bool allowSplits = false,
  }) async => manifests[file.path]!;
}

void main() {
  late _Adb adb;
  late AppProvider provider;

  setUp(() => adb = _Adb());

  Future<int> install({
    String package = _netflix,
    bool reinstall = false,
    bool local = false,
  }) async {
    const bytes = [0x50, 0x4b, 0x03, 0x04];
    final hash = sha256.convert(bytes).toString();
    final probe = _Probe();
    final app = AppModel(
      name: 'Netflix',
      description: '',
      url: 'https://example.org/base.apk',
      packageId: package,
      sha256: hash,
      metadata: ApkMetadata(minSdk: 28, nativeAbis: ['arm64-v8a']),
      splits: {
        'config.arm64_v8a': CatalogDownload(
          'https://example.org/arm.apk',
          sha256: hash,
        ),
      },
    );
    provider = AppProvider(
      adbService: adb,
      localPackages: _Staging(),
      catalogService: CatalogService(probeService: probe),
      downloadFile: (uri, file, {onBytes}) async {
        final arm = uri.path == '/arm.apk';
        probe.manifests[file.path] = ApkMetadata(
          packageId: package,
          versionCode: 1,
          minSdk: 28,
          nativeAbis: [if (arm) 'arm64-v8a'],
          splitName: arm ? 'config.arm64_v8a' : null,
          splitTypes: [if (arm) 'base__abi'],
          requiredSplitTypes: [if (!arm) 'base__abi'],
        );
        await file.writeAsBytes(bytes);
        return true;
      },
    );
    addTearDown(provider.dispose);
    provider.selectedDevice = DeviceModel(
      serial: 'bike',
      status: 'device',
      transport: local ? 'local' : 'usb',
      apiLevel: 30,
      supportedAbis: ['arm64-v8a'],
    );
    return provider.installCatalogApps([app], (_) async => reinstall);
  }

  test(
    'applies Netflix fixes to the install target after split install',
    () async {
      expect(await install(), 1);
      final transfers = provider.logs.where((entry) => entry.tag == 'download');
      expect(transfers.map((entry) => entry.message), [
        allOf(startsWith('Netflix (1/2) '), contains('100%')),
        allOf(startsWith('Netflix (2/2) '), contains('100%')),
      ]);
      expect(adb.commands.first, startsWith('-s bike install-multiple -r '));
      expect(adb.commands.skip(1), [
        ..._checks,
        '-s bike shell dumpsys deviceidle whitelist +$_netflix',
        '-s bike shell cmd appops set $_netflix RUN_IN_BACKGROUND allow',
        '-s bike shell cmd appops set $_netflix START_FOREGROUND allow',
        '-s bike shell pm disable-user --user 0 $_plugin',
        '-s bike shell pm list packages -d --user 0 $_plugin',
      ]);
    },
  );

  test('ignores a different package with the Netflix display name', () async {
    expect(await install(package: '$_netflix.test'), 1);
    expect(adb.commands, hasLength(1));
  });

  for (final listing in ['', 'package:$_plugin.extra']) {
    test('leaves settings alone for plugin listing "$listing"', () async {
      adb.pluginListing = listing;
      expect(await install(), 1);
      expect(adb.commands.skip(1), _checks);
      expect(adb.logs, isNot(contains(startsWith('error:'))));
      expect(adb.logs.last, contains('Skipping Netflix fixes'));
    });
  }

  test('a failed install mentioning Success never triggers fixes', () async {
    adb.installError = r'adb: failed to install C:\Success\base.apk: Failure';
    expect(await install(), 0);
    expect(adb.commands, hasLength(1));
  });

  test('failed settings changes do not undo a successful install', () async {
    adb.failAppOps = true;
    expect(await install(), 1);
    expect(adb.commands, contains(contains('appops')));
    expect(adb.logs.last, startsWith('error: Netflix fixes incomplete'));
  });

  test('only applies fixes once after a successful retry', () async {
    adb.installError = 'Failure [INSTALL_FAILED_UPDATE_INCOMPATIBLE]';
    expect(await install(reinstall: true), 1);
    expect(adb.commands.take(5), [
      startsWith('-s bike install-multiple '),
      '-s bike uninstall $_netflix',
      startsWith('-s bike install-multiple '),
      ..._checks,
    ]);
    expect(
      adb.commands.where((cmd) => cmd.contains('disable-user')),
      hasLength(1),
    );
  });

  test('never runs ADB for an Android on-device install', () async {
    expect(await install(local: true), 1);
    expect(adb.commands, isEmpty);
    expect(provider.logs.last.message, contains('Netflix fixes require ADB'));
  });

  test(
    'losing the target during the plugin check skips settings changes',
    () async {
      adb.onPluginCheck = () => provider.selectedDevice = null;
      expect(await install(), 1);
      expect(adb.commands.skip(1), _checks);
    },
  );
}
