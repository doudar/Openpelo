import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import 'sunshine_api.dart';
import 'sunshine_install.dart';

/// A read-only check of Sunshine's default application list. The caller must
/// separately identify the running host and check the tablet's pairing.
class SunshineLocalApps {
  SunshineLocalApps({Map<String, String>? environment})
    : _directory = configDirectory(
        Platform.operatingSystem,
        environment ?? Platform.environment,
      );

  final String? _directory;

  static String? configDirectory(String os, Map<String, String> env) {
    if (os == 'windows') {
      final root = env['ProgramW6432'] ?? env['ProgramFiles'];
      if (root == null || !RegExp(r'^[A-Za-z]:[\\/]').hasMatch(root)) {
        return null;
      }
      return p.windows.join(root, 'Sunshine', 'config');
    }
    if (os != 'linux' && os != 'macos') return null;
    final root = os == 'linux'
        ? [
            env['CONFIGURATION_DIRECTORY'],
            env['XDG_CONFIG_HOME'],
          ].whereType<String>().where((path) => path.isNotEmpty).firstOrNull
        : null;
    final path = root ?? p.posix.join(env['HOME'] ?? '', '.config');
    if (!path.startsWith('/') || path.startsWith('//')) return null;
    return p.posix.join(path, 'sunshine');
  }

  Future<Map<String, int>> matchingGames(Map<String, String> commands) async {
    final directory = _directory;
    if (directory == null || commands.isEmpty) return const {};
    try {
      // Do not descend through directory links or junctions to other filesystems.
      final parts = p.split(directory);
      var path = parts.first;
      for (final part in parts.skip(1)) {
        path = p.join(path, part);
        if (await FileSystemEntity.type(path, followLinks: false) !=
            FileSystemEntityType.directory) {
          return const {};
        }
      }
      // Never follow a custom file_apps path, even if it looks local. A
      // different Sunshine instance may own a stale default apps.json.
      final config = await _read(directory, 'sunshine.conf');
      for (final line in const LineSplitter().convert(config)) {
        final setting = line.split('#').first.trim();
        final split = setting.indexOf('=');
        if (split < 0) continue;
        final key = setting.substring(0, split).trim();
        final value = setting.substring(split + 1).trim();
        if ((key == 'file_apps' && value != 'apps.json') ||
            (key == 'port' && value != '47989')) {
          return const {};
        }
      }
      final data = jsonDecode(await _read(directory, 'apps.json'));
      if (data is! Map || data['apps'] is! List) return const {};
      final entries = data['apps'] as List;
      if (entries.any(
        (app) => app is! Map<String, dynamic> || app['name'] is! String,
      )) {
        return const {};
      }
      final apps = entries.cast<Map<String, dynamic>>();
      final matches = <String, int>{};
      for (final game in SunshineInstall.games) {
        final command = commands[game];
        if (command == null || command.trim().isEmpty) continue;
        final name = '$game (OpenPelo)';
        try {
          final index = SunshineApi.managedIndex(apps, name);
          if (index != -1 && apps[index]['detached'].single == command) {
            matches[game] = SunshineApi.appId(name);
          }
        } on SunshineException {
          // A conflicting entry needs the normal configuration flow.
        }
      }
      return matches;
    } on IOException {
      return const {};
    } on FormatException {
      return const {};
    }
  }

  static Future<String> _read(String directory, String name) async {
    final file = File(p.join(directory, name));
    if (await FileSystemEntity.type(file.path, followLinks: false) !=
        FileSystemEntityType.file) {
      throw const FileSystemException('Unavailable Sunshine file');
    }
    final stat = await file.stat();
    if (stat.size > 1024 * 1024) {
      throw const FileSystemException('Oversized Sunshine file');
    }
    final contents = await file.readAsString();
    // lastModified() drops milliseconds on Linux, so compare two stat() calls.
    if ((await file.stat()).modified != stat.modified) {
      throw const FileSystemException('Sunshine file changed during discovery');
    }
    return contents;
  }
}
