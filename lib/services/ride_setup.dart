import 'dart:convert';

import '../models/device_model.dart';
import 'adb_service.dart';
import 'device_report.dart';

const grupettoPackage = 'com.spop.poverlay';

/// What Grupetto needs before its numbers show up and reach other apps.
enum RideCheck { installed, overlay, sharing, keepRunning }

/// [unknown] means the tablet gave no usable answer. It is never treated as
/// "off" and never shown as "on".
enum RideCheckState { good, needsFix, unknown }

/// Reads, grants and re-reads the Android permissions Grupetto asks for, so a
/// first-time rider does not have to answer each prompt on the tablet.
class RideSetupService {
  final AdbService adb;
  const RideSetupService(this.adb);

  static const _timeout = Duration(seconds: 15);

  Future<String?> _shell(DeviceModel device, String command) async {
    try {
      final result = await adb.runAdbCommand(
        ['-s', device.serial, 'shell', command],
        timeout: _timeout,
        allowFailure: true,
        logOutput: false,
      );
      return result.exitCode == 0 ? result.stdout.toString() : null;
    } catch (_) {
      return null;
    }
  }

  // Android grants all of these at install time before version 6.
  static bool _grantedAtInstall(DeviceModel device) =>
      (device.apiLevel ?? 23) < 23;

  /// Android ties Bluetooth scanning to Location, and adds separate Bluetooth
  /// permissions from version 12.
  static List<String> sharingPermissions(DeviceModel device) => [
    'android.permission.ACCESS_FINE_LOCATION',
    if ((device.apiLevel ?? 0) >= 31) ...[
      'android.permission.BLUETOOTH_ADVERTISE',
      'android.permission.BLUETOOTH_CONNECT',
      'android.permission.BLUETOOTH_SCAN',
    ],
  ];

  Future<RideCheckState> check(DeviceModel device, RideCheck item) async {
    if (item != RideCheck.installed && _grantedAtInstall(device)) {
      return RideCheckState.good;
    }
    return switch (item) {
      RideCheck.installed => parseInstalled(
        await _shell(device, 'pm list packages --user 0 $grupettoPackage'),
      ),
      RideCheck.overlay => parseOverlay(
        await _shell(device, 'appops get $grupettoPackage SYSTEM_ALERT_WINDOW'),
      ),
      RideCheck.sharing => parsePermissions(
        await _shell(device, 'dumpsys package $grupettoPackage'),
        sharingPermissions(device),
      ),
      RideCheck.keepRunning => parseBatteryList(
        await _shell(device, 'dumpsys deviceidle whitelist'),
      ),
    };
  }

  /// Turns [item] on. Callers must [check] again: some tablets accept these
  /// commands without applying them.
  Future<void> allow(DeviceModel device, RideCheck item) async {
    final commands = switch (item) {
      RideCheck.installed => const <String>[],
      RideCheck.overlay => const [
        'appops set $grupettoPackage SYSTEM_ALERT_WINDOW allow',
      ],
      RideCheck.sharing => [
        for (final permission in sharingPermissions(device))
          'pm grant $grupettoPackage $permission',
      ],
      RideCheck.keepRunning => const [
        'dumpsys deviceidle whitelist +$grupettoPackage',
      ],
    };
    for (final command in commands) {
      await _shell(device, command);
    }
  }

  /// Whether Grupetto's numbers are on screen, or null if the tablet can't say.
  Future<bool?> isOverlayRunning(DeviceModel device) async =>
      switch (DeviceReportService.grupettoOverlayState(
        await _shell(device, 'dumpsys activity services $grupettoPackage'),
      )) {
        'Running in foreground' => true,
        'Not running' => false,
        _ => null,
      };

  static RideCheckState parseInstalled(String? output) {
    if (output == null) return RideCheckState.unknown;
    final lines = const LineSplitter()
        .convert(output)
        .map((line) => line.trim())
        .where((line) => line.isNotEmpty);
    if (lines.contains('package:$grupettoPackage')) return RideCheckState.good;
    // Anything other than a package list is an error message, not an answer.
    return lines.every((line) => line.startsWith('package:'))
        ? RideCheckState.needsFix
        : RideCheckState.unknown;
  }

  static RideCheckState parseOverlay(String? output) {
    if (output == null || output.trim().isEmpty) return RideCheckState.unknown;
    if (RegExp(
      r'^\s*(?:error|exception|security)',
      caseSensitive: false,
      multiLine: true,
    ).hasMatch(output)) {
      return RideCheckState.unknown;
    }
    String? uidMode, packageMode;
    for (final line in const LineSplitter().convert(output)) {
      final mode = RegExp(r'SYSTEM_ALERT_WINDOW: (\w+)').firstMatch(line)?[1];
      if (mode == null) continue;
      if (line.trimLeft().startsWith('Uid mode:')) {
        uidMode = mode;
      } else {
        packageMode = mode;
      }
    }
    // Android lets a mode set for the whole app win over the package's own.
    final mode = uidMode == null || uidMode == 'default'
        ? packageMode
        : uidMode;
    return mode == 'allow' ? RideCheckState.good : RideCheckState.needsFix;
  }

  static RideCheckState parsePermissions(
    String? output,
    List<String> permissions,
  ) {
    if (output == null || !output.contains('Package [$grupettoPackage]')) {
      return RideCheckState.unknown;
    }
    final granted = <String, bool>{};
    var inOwner = false;
    var sawOwner = false;
    for (final line in const LineSplitter().convert(output)) {
      final user = RegExp(r'^\s*User (\d+):').firstMatch(line)?[1];
      if (user != null) {
        inOwner = user == '0';
        sawOwner |= inOwner;
      }
      if (!inOwner) continue;
      final entry = RegExp(
        r'^\s*(android\.permission\.\w+): granted=(true|false)',
      ).firstMatch(line);
      if (entry != null) granted[entry[1]!] = entry[2] == 'true';
    }
    if (!sawOwner) return RideCheckState.unknown;
    // Older versions leave out a permission that was never answered.
    return permissions.every((permission) => granted[permission] == true)
        ? RideCheckState.good
        : RideCheckState.needsFix;
  }

  static RideCheckState parseBatteryList(String? output) {
    if (output == null) return RideCheckState.unknown;
    final packages = {
      for (final line in const LineSplitter().convert(output))
        if (RegExp(r'^\s*[\w-]+,([\w.]+),\d+\s*$').firstMatch(line)
            case final entry?)
          entry[1]!,
    };
    if (packages.contains(grupettoPackage)) return RideCheckState.good;
    // Every tablet exempts some system apps, so an empty list is no answer.
    return packages.isEmpty ? RideCheckState.unknown : RideCheckState.needsFix;
  }
}
