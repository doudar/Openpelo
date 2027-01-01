import 'dart:convert';

import '../models/device_model.dart';
import 'adb_service.dart';

enum PelotonPackageState { enabled, disabled, removed }

/// The Home screen and built-in Peloton packages of one tablet, as Android
/// user 0 sees them. Contains no device identifiers.
class PelotonState {
  PelotonState({
    required this.readAt,
    required this.home,
    required Map<String, PelotonPackageState> packages,
  }) : packages = Map.unmodifiable(packages);

  final DateTime readAt;

  /// Null when Android has no single default, such as when it asks each time.
  final String? home;
  final Map<String, PelotonPackageState> packages;

  String encode() => jsonEncode({
    'readAt': readAt.toUtc().toIso8601String(),
    'home': home,
    'packages': {
      for (final item in packages.entries) item.key: item.value.name,
    },
  });

  /// Returns null for anything unreadable, so a damaged snapshot is treated as
  /// missing instead of driving changes on a tablet.
  static PelotonState? decode(String? text) {
    if (text == null) return null;
    try {
      final json = jsonDecode(text) as Map<String, dynamic>;
      return PelotonState(
        readAt: DateTime.parse(json['readAt'] as String),
        home: json['home'] as String?,
        packages: {
          for (final item in (json['packages'] as Map<String, dynamic>).entries)
            item.key: PelotonPackageState.values.byName(item.value as String),
        },
      );
    } catch (_) {
      return null;
    }
  }
}

enum PelotonRestoreAction { enable, reinstall, savedHome, pelotonHome }

class PelotonRestoreItem {
  const PelotonRestoreItem(
    this.action,
    this.target, {
    required this.changedSinceSnapshot,
  });

  final PelotonRestoreAction action;

  /// A package, a Home component, or empty for [PelotonRestoreAction.pelotonHome].
  final String target;

  /// False when the snapshot doesn't show a different original state. Some
  /// tablets may ship with packages off, so these need a deliberate choice.
  final bool changedSinceSnapshot;

  String get label => switch (action) {
    PelotonRestoreAction.enable => 'Turn on $target',
    PelotonRestoreAction.reinstall => 'Put back $target',
    PelotonRestoreAction.savedHome => 'Set Home screen to $target',
    PelotonRestoreAction.pelotonHome => 'Set Home screen to Peloton',
  };
}

class PelotonRestorePlan {
  const PelotonRestorePlan(this.snapshot, this.items);
  final PelotonState snapshot;
  final List<PelotonRestoreItem> items;
}

bool isPelotonPackage(String package) =>
    package.toLowerCase().contains('peloton');

/// Android prints `pkg/.Home` and `pkg/pkg.Home` for the same activity.
String _component(String value) {
  final parts = value.split('/');
  return parts.length == 2 && parts[1].startsWith('.')
      ? '${parts[0]}/${parts[0]}${parts[1]}'
      : value;
}

List<PelotonRestoreItem> planPelotonRestore(
  PelotonState snapshot,
  PelotonState current,
) {
  final items = <PelotonRestoreItem>[];
  for (final package in current.packages.keys.toList()..sort()) {
    final state = current.packages[package]!;
    if (state == PelotonPackageState.enabled) continue;
    items.add(
      PelotonRestoreItem(
        state == PelotonPackageState.disabled
            ? PelotonRestoreAction.enable
            : PelotonRestoreAction.reinstall,
        package,
        changedSinceSnapshot:
            snapshot.packages[package] == PelotonPackageState.enabled,
      ),
    );
  }
  final saved = snapshot.home;
  final home = current.home;
  if (saved != null &&
      (home == null || _component(saved) != _component(home))) {
    items.add(
      PelotonRestoreItem(
        PelotonRestoreAction.savedHome,
        saved,
        changedSinceSnapshot: true,
      ),
    );
  } else if (home == null || !isPelotonPackage(home.split('/').first)) {
    // The snapshot may have been taken after another app replaced Home.
    items.add(
      const PelotonRestoreItem(
        PelotonRestoreAction.pelotonHome,
        '',
        changedSinceSnapshot: false,
      ),
    );
  }
  return items;
}

class PelotonRestoreService {
  const PelotonRestoreService(this.adb);
  final AdbService adb;

  static final _packageLine = RegExp(r'^package:([A-Za-z][\w.]*)$');
  static final _componentLine = RegExp(r'^[\w.]+/[\w.$]+$');

  Future<Set<String>?> _list(String serial, String flags) async {
    final result = await adb.runAdbCommand(
      ['-s', serial, 'shell', 'pm list packages $flags --user 0'],
      timeout: const Duration(seconds: 15),
      allowFailure: true,
      logOutput: false,
    );
    if (result.exitCode != 0) return null;
    final packages = <String>{};
    for (final line in const LineSplitter().convert('${result.stdout}')) {
      if (line.trim().isEmpty) continue;
      final match = _packageLine.firstMatch(line.trim());
      if (match == null) return null;
      packages.add(match[1]!);
    }
    return packages;
  }

  /// A failed query is not the same as having no default Home, so this doesn't
  /// use [AdbService.getDefaultLauncherComponent], which returns null for both.
  Future<({bool ok, String? component})> _home(String serial) async {
    final result = await adb.runAdbCommand(
      [
        '-s',
        serial,
        'shell',
        'cmd package resolve-activity --brief '
            '-a android.intent.action.MAIN -c android.intent.category.HOME',
      ],
      timeout: const Duration(seconds: 15),
      allowFailure: true,
      logOutput: false,
    );
    const failed = (ok: false, component: null);
    if (result.exitCode != 0) return failed;
    final output = '${result.stdout}';
    for (final line in const LineSplitter().convert(output)) {
      final component = line.trim();
      if (!_componentLine.hasMatch(component)) continue;
      // Android's own chooser means that no Home app is set.
      return (
        ok: true,
        component: component.startsWith('android/') ? null : component,
      );
    }
    return output.contains('No activity found')
        ? (ok: true, component: null)
        : failed;
  }

  /// Read only. Returns null unless every query succeeded. A partial reading
  /// would look like removed packages or a Home screen that was never set.
  Future<PelotonState?> read(DeviceModel device) async {
    final serial = device.serial;
    try {
      final known = await _list(serial, '-s -u');
      final installed = await _list(serial, '-s');
      final disabled = await _list(serial, '-s -d');
      if (known == null ||
          installed == null ||
          disabled == null ||
          installed.isEmpty ||
          !known.containsAll(installed)) {
        return null;
      }
      final home = await _home(serial);
      if (!home.ok) return null;
      return PelotonState(
        readAt: DateTime.now(),
        home: home.component,
        packages: {
          for (final package in known.where(isPelotonPackage))
            package: !installed.contains(package)
                ? PelotonPackageState.removed
                : disabled.contains(package)
                ? PelotonPackageState.disabled
                : PelotonPackageState.enabled,
        },
      );
    } catch (_) {
      return null;
    }
  }

  /// Packages come first: a Home app can't be chosen while it is turned off.
  /// Results come from a fresh reading, not from Android's command replies.
  Future<Map<String, bool>> restore(
    DeviceModel device,
    List<PelotonRestoreItem> items, {
    required bool Function() isTargetCurrent,
  }) async {
    final serial = device.serial;
    bool isHome(PelotonRestoreItem item) =>
        item.action == PelotonRestoreAction.savedHome ||
        item.action == PelotonRestoreAction.pelotonHome;

    for (final item in items.where((item) => !isHome(item))) {
      if (!isTargetCurrent()) break;
      await adb.runAdbCommand([
        '-s',
        serial,
        'shell',
        'pm',
        item.action == PelotonRestoreAction.enable
            ? 'enable'
            : 'install-existing',
        '--user',
        '0',
        item.target,
      ], allowFailure: true);
    }

    String? requestedHome;
    for (final item in items.where(isHome)) {
      if (!isTargetCurrent()) break;
      final homes = [
        for (final launcher in await adb.getInstalledLaunchers(serial))
          launcher['component']!,
      ];
      final matches = item.action == PelotonRestoreAction.savedHome
          ? homes.where((home) => _component(home) == _component(item.target))
          : homes.where((home) => isPelotonPackage(home.split('/').first));
      // Never guess between several Home activities.
      if (matches.length != 1 || !isTargetCurrent()) continue;
      requestedHome = matches.single;
      await adb.setDefaultLauncher(serial, requestedHome);
    }

    final after = isTargetCurrent() ? await read(device) : null;
    return {
      for (final item in items)
        item.label: isHome(item)
            ? requestedHome != null &&
                  after?.home != null &&
                  _component(after!.home!) == _component(requestedHome)
            : after?.packages[item.target] == PelotonPackageState.enabled,
    };
  }
}
