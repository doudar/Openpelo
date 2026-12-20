import 'dart:ffi';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

enum DesktopPackage {
  android(
    'OpenPelo-Android.apk',
    'Install update',
    'Confirm the OpenPelo update in the Android installer.',
  ),
  windows(
    'OpenPelo_Setup_Windows.exe',
    'Open installer',
    'Follow the setup prompts to update OpenPelo.',
  ),
  macos(
    'OpenPelo-macOS.dmg',
    'Open disk image',
    'Quit OpenPelo, then drag the new app into Applications and choose Replace.',
  ),
  linux(
    'OpenPelo-Linux.tar.gz',
    'Open archive',
    'Quit OpenPelo, extract the full bundle into your OpenPelo folder, then relaunch it.',
  );

  const DesktopPackage(this.filename, this.openLabel, this.instructions);
  final String filename;
  final String openLabel;
  final String instructions;

  static DesktopPackage? get current {
    if (Platform.isAndroid) return android;
    if (Platform.isWindows) return windows;
    if (Platform.isMacOS) return macos;
    if (Platform.isLinux && Abi.current() == Abi.linuxX64) return linux;
    return null;
  }
}

class DesktopUpdate {
  const DesktopUpdate._(this.package, this.url, this.size, this.checksum);

  final DesktopPackage package;
  final Uri url;
  final int size;
  final String checksum;

  static DesktopUpdate? fromRelease(
    Map<String, dynamic> release,
    DesktopPackage? package,
  ) {
    final assets = release['assets'];
    final tag = release['tag_name'];
    if (package == null ||
        assets is! List ||
        tag is! String ||
        !RegExp(r'^v?\d+\.\d+\.\d+$').hasMatch(tag)) {
      return null;
    }

    for (final asset in assets.whereType<Map>()) {
      if (asset['name'] != package.filename) continue;
      final size = asset['size'];
      final digest = asset['digest'];
      final rawUrl = asset['browser_download_url'];
      if (size is! int ||
          size <= 0 ||
          digest is! String ||
          rawUrl is! String ||
          !RegExp(r'^sha256:[0-9a-f]{64}$').hasMatch(digest)) {
        continue;
      }

      final url = Uri.tryParse(rawUrl);
      if (url == null ||
          url.scheme != 'https' ||
          url.authority != 'github.com' ||
          url.hasQuery ||
          url.hasFragment) {
        continue;
      }
      final segments = url.pathSegments;
      if (segments.length != 6 ||
          segments[0].toLowerCase() != 'doudar' ||
          segments[1].toLowerCase() != 'openpelo' ||
          segments[2] != 'releases' ||
          segments[3] != 'download' ||
          segments[4] != tag ||
          segments[5] != package.filename) {
        continue;
      }
      return DesktopUpdate._(package, url, size, digest.substring(7));
    }
    return null;
  }

  Future<bool> matches(File file) async =>
      await file.exists() &&
      await file.length() == size &&
      (await sha256.bind(file.openRead()).first).toString() == checksum;

  Future<File> download(
    Future<bool> Function(Uri, File) downloadFile, {
    Future<Directory> Function()? createDirectory,
    Future<void> Function(File)? validatePackage,
  }) async {
    final directory =
        await (createDirectory?.call() ??
            Directory.systemTemp.createTemp('openpelo-update-'));
    final file = File(p.join(directory.path, package.filename));
    try {
      if (!await downloadFile(url, file)) {
        throw const FileSystemException('Could not download the update.');
      }
      if (!await matches(file)) {
        throw const FormatException('The download failed its integrity check.');
      }
      await validatePackage?.call(file);
      return file;
    } catch (_) {
      await directory.delete(recursive: true);
      rethrow;
    }
  }
}
