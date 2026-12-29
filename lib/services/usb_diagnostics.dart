import 'dart:convert';
import 'dart:io';

import '../models/device_model.dart';
import 'adb_service.dart';

enum UsbDetection { confirmed, unconfirmed, unavailable }

enum UsbAdbState {
  missing,
  unconfirmed,
  unauthorized,
  offline,
  connected,
  unavailable,
}

class UsbDiagnostics {
  const UsbDiagnostics(
    this.usb,
    this.adb, {
    required this.isWindows,
    this.targetName,
  });

  final UsbDetection usb;
  final UsbAdbState adb;
  final bool isWindows;
  final String? targetName;
}

typedef UsbAdbEntry = ({String serial, String state, bool hasUsbPath});
typedef WindowsUsbDevice = ({String? serial, bool isPeloton});

/// A TCP/mDNS device or emulator must never satisfy a USB diagnostic.
bool _isPhysicalSerial(String serial) =>
    RegExp(r'^[A-Za-z0-9._-]+$').hasMatch(serial) &&
    !serial.startsWith('emulator-') &&
    !serial.contains('._adb-');

List<UsbAdbEntry> parseUsbAdbEntries(String output) {
  return [
    for (final line in const LineSplitter().convert(output))
      if (parseAdbDeviceEntry(line) case (final serial, final state))
        if (_isPhysicalSerial(serial))
          (
            serial: serial,
            state: state,
            hasUsbPath: RegExp(r'\susb:\S+').hasMatch(line),
          ),
  ];
}

List<WindowsUsbDevice> parseWindowsUsbDevices(String output) {
  final decoded = jsonDecode(output);
  if (decoded is! List) throw const FormatException('Expected a USB list');
  // Match only the USB parent device, not composite interface children.
  final usbId = RegExp(
    r'^USB\\VID_[0-9A-F]{4}&PID_[0-9A-F]{4}\\([^\\]+)$',
    caseSensitive: false,
  );
  return [
    for (final device in decoded.whereType<Map<String, dynamic>>())
      if (usbId.firstMatch(device['InstanceId'] as String? ?? '')
          case final match?)
        (
          serial: _isPhysicalSerial(match.group(1)!) ? match.group(1) : null,
          isPeloton: [device['FriendlyName'], device['Manufacturer']]
              .whereType<String>()
              .any(RegExp(r'^Peloton(?:\s|$)', caseSensitive: false).hasMatch),
        ),
  ];
}

UsbDiagnostics evaluateUsbDiagnostics({
  required bool isWindows,
  required DeviceModel? target,
  required List<UsbAdbEntry>? adbEntries,
  required List<WindowsUsbDevice>? windowsDevices,
  String? usbOnlySerial,
  bool unverifiedUsbTransport = false,
  bool matchSinglePhysicalUsb = false,
}) {
  String? normalizedSerial(String? serial) =>
      serial == null || serial.isEmpty || serial.toLowerCase() == 'unknown'
      ? null
      : serial.toLowerCase();
  final identities = {
    normalizedSerial(target?.hardwareSerial),
    if (target?.transport == 'usb') normalizedSerial(target?.serial),
  }..remove(null);
  // Without a selected target, only an explicitly named and unique Peloton USB
  // device can establish identity unless matchSinglePhysicalUsb is enabled.
  final hostMatches = windowsDevices?.where((device) {
    return target == null
        ? device.isPeloton
        : identities.contains(normalizedSerial(device.serial));
  }).toList();
  final hostDevice = hostMatches?.length == 1 ? hostMatches!.single : null;
  final hostSerial = normalizedSerial(hostDevice?.serial);
  var matches = adbEntries?.where((entry) {
    final serial = normalizedSerial(entry.serial);
    final hostMatch = hostSerial != null && serial == hostSerial;
    final physical =
        entry.hasUsbPath || entry.serial == usbOnlySerial || hostMatch;
    return physical && (identities.contains(serial) || hostMatch);
  }).toList();
  if ((matches == null || matches.isEmpty) &&
      matchSinglePhysicalUsb &&
      target == null &&
      hostDevice == null &&
      (windowsDevices == null || !windowsDevices.any((d) => d.isPeloton))) {
    bool isPhysicalEntry(UsbAdbEntry entry) {
      if (entry.hasUsbPath || entry.serial == usbOnlySerial) return true;
      final serial = normalizedSerial(entry.serial);
      return serial != null &&
          (windowsDevices?.any(
                (device) => normalizedSerial(device.serial) == serial,
              ) ??
              false);
    }

    final physicalEntries = adbEntries?.where(isPhysicalEntry).toList();
    if (physicalEntries?.length == 1) {
      matches = physicalEntries;
    }
  }
  final match = matches?.length == 1 ? matches!.single : null;
  final usb = hostDevice != null || match != null
      ? UsbDetection.confirmed
      : windowsDevices != null
      ? UsbDetection.unconfirmed
      : UsbDetection.unavailable;
  final adb = switch (match?.state) {
    'device' => UsbAdbState.connected,
    'unauthorized' => UsbAdbState.unauthorized,
    'offline' => UsbAdbState.offline,
    _ when adbEntries == null => UsbAdbState.unavailable,
    _
        when unverifiedUsbTransport ||
            adbEntries.any(
              (entry) => entry.hasUsbPath || entry.serial == usbOnlySerial,
            ) =>
      UsbAdbState.unconfirmed,
    _ => UsbAdbState.missing,
  };
  return UsbDiagnostics(
    usb,
    adb,
    isWindows: isWindows,
    targetName: target?.name,
  );
}

class UsbDiagnosticsService {
  const UsbDiagnosticsService(this._adb);

  final AdbService _adb;

  Future<UsbDiagnostics> inspect(
    DeviceModel? target, {
    bool matchSinglePhysicalUsb = false,
  }) async {
    final hostCheck = _readWindowsUsbDevices();
    List<UsbAdbEntry>? entries;
    String? usbSerial;
    var unverifiedUsbTransport = false;
    try {
      final result = await _adb.runAdbCommand(
        ['devices', '-l'],
        timeout: const Duration(seconds: 4),
        logOutput: false,
      );
      if (result.stdout.toString().contains('List of devices attached')) {
        entries = parseUsbAdbEntries(result.stdout.toString());
      }
      // Windows ADB may omit the usb: path. The -d selector restricts this
      // independent check to USB; it cannot fall back to Wi-Fi or emulators.
      if (entries != null && entries.any((entry) => !entry.hasUsbPath)) {
        final transport = await _adb.runAdbCommand(
          ['-d', 'get-serialno'],
          timeout: const Duration(seconds: 3),
          allowFailure: true,
          logOutput: false,
        );
        if (transport.exitCode == 0) {
          usbSerial = transport.stdout.toString().trim();
        } else {
          final message = transport.stderr.toString().toLowerCase();
          unverifiedUsbTransport =
              message.contains('unauthorized') ||
              message.contains('offline') ||
              message.contains('more than one device');
        }
      }
    } catch (_) {
      // A timeout is not evidence of a missing cable or a disabled toggle.
    }
    return evaluateUsbDiagnostics(
      isWindows: Platform.isWindows,
      target: target,
      adbEntries: entries,
      windowsDevices: await hostCheck,
      usbOnlySerial: usbSerial,
      unverifiedUsbTransport: unverifiedUsbTransport,
      matchSinglePhysicalUsb: matchSinglePhysicalUsb,
    );
  }

  Future<List<WindowsUsbDevice>?> _readWindowsUsbDevices() async {
    if (!Platform.isWindows) return null;
    final systemRoot = Platform.environment['SystemRoot'];
    if (systemRoot == null || systemRoot.isEmpty) return null;
    const script = r'''
$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [System.Text.UTF8Encoding]::new($false)
$devices = Get-PnpDevice -PresentOnly |
  Where-Object { $_.InstanceId -match '^USB\\VID_[0-9a-f]{4}&PID_[0-9a-f]{4}\\' } |
  Select-Object InstanceId, FriendlyName, Manufacturer
ConvertTo-Json -InputObject @($devices) -Compress
''';
    Process? process;
    try {
      process = await Process.start(
        '$systemRoot\\System32\\WindowsPowerShell\\v1.0\\powershell.exe',
        ['-NoLogo', '-NoProfile', '-NonInteractive', '-Command', script],
      );
      final values = await Future.wait<Object>([
        process.exitCode,
        process.stdout.transform(utf8.decoder).join(),
        process.stderr.drain<String>(''),
      ]).timeout(const Duration(seconds: 4));
      return values[0] == 0
          ? parseWindowsUsbDevices(values[1] as String)
          : null;
    } catch (_) {
      process?.kill();
      return null;
    }
  }
}
