import 'dart:convert';

import '../models/device_model.dart';
import 'adb_service.dart';

/// The export and preview use the same immutable snapshot. No raw ADB text
/// or device handle is retained in the snapshot.
class DeviceReport {
  final Map<String, String> details;
  final Map<String, String> services;
  final List<String>? apps;

  DeviceReport(
    Map<String, String> details,
    Map<String, String> services,
    List<String>? apps,
  ) : details = Map.unmodifiable(details),
      services = Map.unmodifiable(services),
      apps = apps == null ? null : List.unmodifiable(apps);

  String get text => [
    'OpenPelo device report',
    for (final row in details.entries) '${row.key}: ${row.value}',
    '',
    'Peloton services (Android user 0)',
    for (final row in services.entries) '${row.key}: ${row.value}',
    '',
    'Third-party apps · package / version / installer',
    if (apps == null)
      'Unavailable'
    else if (apps!.isEmpty)
      'None'
    else
      ...apps!,
    '',
  ].join('\n');
}

class DeviceReportService {
  final AdbService adb;
  const DeviceReportService(this.adb);

  static const _plugin = 'com.onepeloton.systempluginui';
  static const _grupetto = 'com.spop.poverlay';
  static const _netflix = 'com.netflix.mediaclient';
  static const _unknown = 'Unknown';
  static const _unavailable = 'Unavailable';
  static final _package = RegExp(
    r'^package:([A-Za-z][\w.]*)(?:\s+installer=(\S+))?$',
  );
  static final _version = RegExp(r'^versionName=([A-Za-z0-9_.+~-]{1,80})$');
  static final _header = RegExp(r'^Package \[([\w.]+)\]');

  Future<DeviceReport> read(DeviceModel device) async {
    final serial = device.serial;
    Future<String?> read(String command) async {
      try {
        final result = await adb.runAdbCommand(
          ['-s', serial, 'shell', command],
          timeout: const Duration(seconds: 10),
          allowFailure: true,
          logOutput: false,
        );
        if (result.exitCode != 0 ||
            result.stderr.toString().trim().isNotEmpty) {
          return null;
        }
        return result.stdout.toString();
      } catch (_) {
        return null;
      }
    }

    String safe(String? value) {
      if (value == null ||
          value.isEmpty ||
          value.contains(
            RegExp(
              r'[\r\n:]|\b(?:\d{1,3}\.){3}\d{1,3}\b|(?:[\da-fA-F]{2}-){5}[\da-fA-F]{2}',
            ),
          )) {
        return _unknown;
      }
      for (final id in [
        serial,
        device.hardwareSerial,
        device.ip,
      ].whereType<String>()) {
        if (id.isNotEmpty &&
            (value == id || (id.length >= 5 && value.contains(id)))) {
          return _unknown;
        }
      }
      return value;
    }

    final resources = await adb.getDeviceResources(serial);
    final launcher = await adb.getDefaultLauncherComponent(serial);
    final all = _packages(await read('pm list packages -i --user 0'));
    final disabled = _packages(await read('pm list packages -d --user 0'));
    final thirdParty = _packages(await read('pm list packages -3 -i --user 0'));
    // Filter on-device so this stays one bounded operation even on a tablet
    // with hundreds of packages. Never log a package dump.
    final output = await read(
      r"dumpsys package packages | grep -E '^[ ]*(Package \[|versionName=|versionCode=)'",
    );
    final versions = _versions(output ?? '');
    String state(String package) {
      if (all == null || all.isEmpty) return _unavailable;
      if (!all.containsKey(package)) return 'Missing';
      if (disabled == null) return _unavailable;
      return disabled.containsKey(package) ? 'Disabled' : 'Enabled';
    }

    String version(String package) => safe(versions[package]);
    String info(String package) {
      final status = state(package);
      if (status == 'Missing' || status == _unavailable) return status;
      return '$status · ${version(package)} · installer ${safe(all?[package])}';
    }

    final grupetto = state(_grupetto);
    final overlay = grupetto == 'Enabled'
        ? _overlay(await read('dumpsys activity services $_grupetto'))
        : grupetto == 'Missing'
        ? 'App missing'
        : grupetto == 'Disabled'
        ? 'App disabled'
        : _unavailable;

    String gib(int? bytes) => bytes == null
        ? _unknown
        : '${(bytes / (1 << 30)).toStringAsFixed(1)} GiB';
    return DeviceReport(
      {
        'Model': safe(device.name),
        'Android':
            '${safe(device.androidVersion)} · API ${device.apiLevel ?? _unknown}',
        'CPU': safe(device.cpuDescription),
        'ABIs': safe(
          device.supportedAbis.isEmpty
              ? device.abi
              : device.supportedAbis.join(', '),
        ),
        'RAM':
            '${gib(resources.ramTotalBytes)} total · ${gib(resources.ramAvailableBytes)} available',
        'Storage (/data)':
            '${gib(resources.storageTotalBytes)} total · ${gib(resources.storageAvailableBytes)} available',
        'Home launcher': safe(launcher),
      },
      {
        'System Plugin UI': info(_plugin),
        'Netflix': info(_netflix),
        'Grupetto': info(_grupetto),
        'Grupetto overlay': overlay,
      },
      thirdParty == null
          ? null
          : [
              for (final package in thirdParty.keys.toList()..sort())
                '${safe(package)} / ${version(package)} / ${safe(thirdParty[package])}',
            ],
    );
  }

  static Map<String, String?>? _packages(String? listing) {
    if (listing == null) return null;
    final result = <String, String?>{};
    for (final line in const LineSplitter().convert(listing)) {
      if (line.trim().isEmpty) continue;
      final match = _package.firstMatch(line.trim());
      if (match == null) return null;
      final installer = match[2];
      result[match[1]!] =
          installer != null &&
              RegExp(r'^[a-zA-Z]\w*(?:\.\w+)+$').hasMatch(installer)
          ? installer
          : null;
    }
    return result;
  }

  static Map<String, String> _versions(String output) {
    final versions = <String, String>{};
    String? package;
    for (final raw in const LineSplitter().convert(output)) {
      final line = raw.trim();
      if (line.startsWith('Package [')) {
        package = _header.firstMatch(line)?[1];
        if (versions.containsKey(package)) {
          package = null; // Hidden system copy.
        }
      } else if (package != null) {
        final name = _version.firstMatch(line)?[1];
        final code = RegExp(r'^versionCode=(\d+)').firstMatch(line)?[1];
        if (name != null && name != 'null') {
          versions[package] = name;
          package = null;
        } else if (code != null) {
          versions[package] = 'code $code';
        }
      }
    }
    return versions;
  }

  static String _overlay(String? dump) {
    if (dump == null ||
        !dump.contains('ACTIVITY MANAGER SERVICES') ||
        dump.contains('Permission Denial')) {
      return _unavailable;
    }
    bool overlay = false;
    bool found = false;
    for (final line in const LineSplitter().convert(dump)) {
      if (line.contains('ServiceRecord{')) {
        overlay = RegExp(
          r'\bu0 com\.spop\.poverlay/(?:com\.spop\.poverlay)?\.overlay\.OverlayService[}\s]',
        ).hasMatch(line);
        found |= overlay;
      } else if (overlay && line.contains('isForeground=true')) {
        return 'Running in foreground';
      }
    }
    return found ? 'Present, foreground unconfirmed' : 'Not running';
  }
}
