import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../models/device_model.dart';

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

  Future<Directory> stagingDirectory() async {
    final cache = await getTemporaryDirectory();
    final root = Directory(p.join(cache.path, 'package-installs'));
    await root.create(recursive: true);
    return root.createTemp('apk-');
  }

  Future<bool> installStaged(File file) async =>
      await _channel.invokeMethod<bool>('install', file.path) ?? false;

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
