import 'dart:convert';

import 'adb_service.dart';
import 'sunshine_api.dart';
import 'sunshine_install.dart';
import 'sunshine_local_apps.dart';

/// A saved Moonlight host is a hint. Only the rider can confirm that the
/// tablet's pairing certificate is still accepted by the running server.
class SavedStreams {
  const SavedStreams(this.uuid, this.hostName, this.games, this.shortcuts);

  final String uuid;
  final String? hostName;

  /// Individually verified games. New or changed games may still need setup.
  final Map<String, int> games;
  final MoonlightShortcuts shortcuts;

  static Future<SavedStreams?> find(
    Map<String, String> commands,
    Future<MoonlightShortcuts> Function(String uuid) readShortcuts, {
    SunshineApi? api,
    SunshineLocalApps? localApps,
  }) async {
    final host = api ?? SunshineApi(username: '', password: '');
    try {
      if (commands.isEmpty) return null;
      // Discovery never changes Sunshine or interrupts an existing stream.
      final uuid = await host
          .hostUuid(requireIdle: false)
          .timeout(const Duration(seconds: 2));
      final matches = await (localApps ?? SunshineLocalApps()).matchingGames(
        commands,
      );
      final games = {for (final game in commands.keys) game: ?matches[game]};
      if (games.isEmpty) return null;
      final shortcuts = await readShortcuts(uuid);
      if (!shortcuts.hasHost) return null;
      return SavedStreams(uuid, host.hostName, games, shortcuts);
    } on Exception {
      // Closed server, unreadable config or unsupported Android build.
      return null;
    } finally {
      host.close();
    }
  }
}

class MoonlightShortcuts {
  const MoonlightShortcuts({
    this.hasHost = false,
    this.pinnedIds = const {},
    this.launcherGames = const {},
  });

  final bool hasHost;
  final Set<int> pinnedIds;
  final Set<String> launcherGames;

  static const package = 'com.doudar.openpelo.streams';
  static const helperSha256 =
      '323d7e21db67c4f27cbb33e7b4d1ca7e9d2702852bc2f08c1d198b490a6db23a';

  factory MoonlightShortcuts.parse(
    String uuid,
    String dump,
    String activities,
  ) {
    final pinned = <int>{};
    var host = false;
    // Moonlight's ShortcutHelper identifies a PC by UUID and an individual
    // game by UUID immediately followed by the decimal Sunshine app ID.
    final header = RegExp(r'^id=([^,\s]+),\s*flags=0x([a-fA-F0-9]+)(?=[\s,}])');
    final owner = RegExp(r'(?:^|[\s,])packageName=com\.limelight(?=[\s,}]|$)');
    for (final record in dump.split('ShortcutInfo {').skip(1)) {
      final match = header.firstMatch(record);
      if (match == null || !owner.hasMatch(record.split('}').first)) continue;
      final id = match[1]!.toLowerCase();
      if (!id.startsWith(uuid.toLowerCase())) continue;
      final flags = int.tryParse(match[2]!, radix: 16);
      // Android ShortcutInfo flags: dynamic, pinned, disabled and shadow.
      if (flags == null || flags & (0x40 | 0x1000) != 0) continue;
      final suffix = id.substring(uuid.length);
      if (suffix.isEmpty) {
        if (flags & 3 != 0) host = true;
      } else if (flags & 2 != 0) {
        final appId = int.tryParse(suffix);
        if (appId != null &&
            appId > 0 &&
            appId <= 0x7fffffff &&
            suffix == appId.toString()) {
          pinned.add(appId);
        }
      }
    }
    return MoonlightShortcuts(
      hasHost: host,
      pinnedIds: pinned,
      launcherGames: _parseLauncherGames(activities),
    );
  }

  static Set<String> _parseLauncherGames(String activities) {
    final components = const LineSplitter()
        .convert(activities)
        .map((line) => line.trim())
        .toSet();
    return {
      for (final game in SunshineInstall.games)
        if (components.contains('$package/.$game') ||
            components.contains('$package/$package.$game'))
          game,
    };
  }

  static Future<String> _query(
    AdbService adb,
    String serial,
    List<String> args,
  ) async {
    try {
      final result = await adb.runAdbCommand(
        ['-s', serial, 'shell', ...args],
        timeout: const Duration(seconds: 4),
        allowFailure: true,
        logOutput: false,
      );
      return result.exitCode == 0 ? result.stdout.toString() : '';
    } on Exception {
      return '';
    }
  }

  static Future<MoonlightShortcuts> read(
    AdbService adb,
    String serial,
    String uuid,
  ) async {
    final dump = await _query(adb, serial, [
      'dumpsys',
      'shortcut',
      '--user',
      '0',
      '-p',
      'com.limelight',
    ]);
    final activities = await _launcherActivities(adb, serial);
    return MoonlightShortcuts.parse(uuid, dump, activities);
  }

  /// Enabled launcher aliases identify games, but do not identify their host.
  static Future<Set<String>> readLauncherGames(
    AdbService adb,
    String serial,
  ) async => _parseLauncherGames(await _launcherActivities(adb, serial));

  static Future<String> _launcherActivities(AdbService adb, String serial) =>
      _query(adb, serial, [
        'cmd',
        'package',
        'query-activities',
        '--brief',
        '--user',
        '0',
        '-a',
        'android.intent.action.MAIN',
        '-c',
        'android.intent.category.LAUNCHER',
        '-p',
        package,
      ]);

  static Future<bool> hasCurrentHelper(AdbService adb, String serial) async {
    final result = await _query(adb, serial, [
      'pm',
      'path',
      '--user',
      '0',
      package,
    ]);
    // Never forward arbitrary package-manager output to the Android shell.
    final path = RegExp(
      r'^package:(/data/app/[a-zA-Z0-9_~.=/+-]+/base\.apk)$',
    ).firstMatch(result.trim())?.group(1);
    if (path == null || path.contains('..')) return false;
    final digest = await _query(adb, serial, ['sha256sum', path]);
    return digest.trim().split(RegExp(r'\s+')).first == helperSha256;
  }
}
