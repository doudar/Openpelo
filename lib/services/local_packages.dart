import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../models/device_model.dart';
import '../models/installed_app_model.dart';

class LocalPackages {
  static const _channel = MethodChannel('com.doudar.openpelo/packages');

  Future<DeviceModel> device() async {
    final info = (await _channel.invokeMapMethod<String, dynamic>('device'))!;
    return DeviceModel(
      serial: 'local',
      status: 'device',
      transport: 'local',
      name: info['model'] as String,
      manufacturer: info['manufacturer'] as String,
      apiLevel: info['sdk'] as int,
      androidVersion: info['android'] as String,
      supportedAbis: (info['abis'] as List).cast<String>(),
    );
  }

  Future<List<InstalledAppModel>> catalogInstalledApps(
    Iterable<String> packageIds,
  ) async {
    final ids = packageIds.toSet().toList();
    if (ids.isEmpty) return const [];
    final apps = await _channel.invokeListMethod<Map>(
      'catalogInstalledApps',
      ids,
    );
    if (apps == null) throw StateError('Missing Android package list.');
    return [
      for (final app in apps)
        InstalledAppModel(
          packageName: app['packageName'] as String,
          label: app['packageName'] as String,
          isSystemApp: app['isSystemApp'] as bool,
          versionCode: app['versionCode'] as int?,
          versionName: app['versionName'] as String?,
        ),
    ];
  }

  Future<bool> uninstall(String packageName) async =>
      await _channel.invokeMethod<bool>('uninstall', packageName) ?? false;

  Future<Directory> stagingDirectory() async {
    final cache = await getTemporaryDirectory();
    final root = Directory(p.join(cache.path, 'package-installs'));
    await root.create(recursive: true);
    return root.createTemp('apk-');
  }

  Future<void> checkUpdateSigner(File file) async {
    final compatible = await _channel.invokeMethod<bool>(
      'checkUpdateSigner',
      file.path,
    );
    if (compatible == false) {
      throw PlatformException(
        code: 'signing_conflict',
        message:
            'This update uses a different signing key. Android requires a fresh install. '
            'Uninstalling OpenPelo clears its local data.',
      );
    }
    if (compatible == null) {
      throw PlatformException(
        code: 'install',
        message: 'Android could not check the update signing key.',
      );
    }
  }

  Future<bool> installStaged(File file) async =>
      await _channel.invokeMethod<bool>('install', file.path) ?? false;

  /// Install the base APK (first) and its splits in one Android session.
  /// The caller owns the staging directory until Android returns a result.
  Future<bool> installSplits(List<File> files) async {
    if (files.length < 2) {
      throw ArgumentError('A base APK and at least one split are required.');
    }
    final paths = files.map((file) => file.path).toList(growable: false);
    return await _channel.invokeMethod<bool>('installSplits', paths) ?? false;
  }

  // Keep the original when the APK belongs to the picker or update cache.
  Future<bool> installCopy(File file) async {
    final directory = await stagingDirectory();
    try {
      final copy = await file.copy(p.join(directory.path, 'package.apk'));
      return await installStaged(copy);
    } finally {
      await directory.delete(recursive: true);
    }
  }
}
