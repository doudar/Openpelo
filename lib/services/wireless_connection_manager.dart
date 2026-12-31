import 'dart:convert';
import 'dart:io';

import '../models/device_model.dart';
import '../models/wireless_device.dart';
import 'adb_service.dart';

/// Remembers verified devices, never arbitrary addresses found on the network.
class WirelessConnectionManager {
  final AdbService adb;
  final Future<void> Function(String) save;
  final void Function(bool) onBusy;
  final DateTime Function() now;
  final Map<String, String> _addresses = {};
  final Map<String, String> _verifiedSerials = {};
  final Map<String, DateTime> _retryAt = {};
  final Map<String, int> _failures = {};
  bool _running = false;
  bool _disposed = false;

  WirelessConnectionManager({
    required this.adb,
    required this.save,
    required this.onBusy,
    DateTime Function()? now,
  }) : now = now ?? DateTime.now;

  void restore(String? data) {
    if (data == null) return;
    try {
      final decoded = jsonDecode(data);
      if (decoded is! Map<String, dynamic>) return;
      for (final entry in decoded.entries) {
        if (_validIdentity(entry.key) &&
            entry.value is String &&
            _validIp(entry.value as String)) {
          _addresses[entry.key] = entry.value as String;
        }
      }
    } on FormatException {
      // A damaged preference must not prevent normal USB or Wi-Fi connections.
    }
  }

  static bool _validIdentity(String value) {
    try {
      final parts = jsonDecode(value);
      return parts is List &&
          parts.length == 2 &&
          parts.every((part) => part is String && part.trim().isNotEmpty) &&
          parts[1].toString().toLowerCase() != 'unknown';
    } on FormatException {
      return false;
    }
  }

  static bool _validIp(String value) {
    final address = InternetAddress.tryParse(value);
    return address != null &&
        address.type == InternetAddressType.IPv4 &&
        !address.isLoopback &&
        value != '0.0.0.0' &&
        value != '255.255.255.255';
  }

  bool get _active => !_disposed;

  /// An address saved for a previous session is not enough to identify
  /// a live mDNS transport. Both its hardware identity and serial must match.
  String? verifiedAddressFor(DeviceModel device) {
    final id = device.identityKey;
    if (device.transport != 'wifi' ||
        device.status != 'device' ||
        id == null ||
        _verifiedSerials[id] != device.serial) {
      return null;
    }
    return _addresses[id];
  }

  /// Runs at most one setup/reconnect per heartbeat. The caller skips this
  /// during installs, recordings and other device operations.
  Future<bool> maintain(List<DeviceModel> devices) async {
    if (!_active || _running || adb.isMobile) return false;
    _running = true;
    try {
      final candidates = <String, DeviceModel>{};
      for (final device in devices) {
        final id = device.identityKey;
        if (id == null || !_validIdentity(id) || device.transport != 'wifi') {
          continue;
        }
        // Prefer the legacy endpoint if both TLS and legacy are advertised.
        if (!candidates.containsKey(id) || device.port == '5555') {
          candidates[id] = device;
        }
      }
      // A named mDNS transport has no IP in the ADB device list. Resolve it
      // once per connection, even if the same name returns on a new network.
      _verifiedSerials.removeWhere(
        (id, serial) => candidates[id]?.serial != serial,
      );
      final ids = {...candidates.keys, ..._addresses.keys};
      for (final id in ids) {
        if (!_active) break;
        final device = candidates[id];
        if (_verifiedSerials.containsKey(id) ||
            (device?.port == '5555' && _addresses[id] == device?.ip)) {
          _failures.remove(id);
          _retryAt.remove(id);
          continue;
        }
        final retry = _retryAt[id];
        if (retry != null && now().isBefore(retry)) continue;
        onBusy(true);
        try {
          return await _maintainDevice(id, device, devices);
        } catch (error) {
          final failures = (_failures[id] ?? 0) + 1;
          _failures[id] = failures;
          // 10, 20, 40, 80, 160, then 300 seconds; no overlapping retries.
          final seconds = failures >= 6 ? 300 : 5 * (1 << failures);
          _retryAt[id] = now().add(Duration(seconds: seconds));
          if (_active && failures == 1) {
            adb.onLog(
              'WiFi connection unavailable; retrying automatically. '
                  'After a reboot, try Pair using USB again or turn Wireless debugging back on if available. '
                  '($error)',
              'info',
            );
          }
        } finally {
          onBusy(false);
        }
        return false;
      }
      return false;
    } finally {
      _running = false;
    }
  }

  Future<bool> _maintainDevice(
    String id,
    DeviceModel? device,
    List<DeviceModel> devices,
  ) async {
    String? ip = _addresses[id];
    if (device != null) {
      if (!await adb.isExpectedDevice(device.serial, id)) {
        throw StateError('Device identity could not be verified');
      }
      if (!_active) return false;
      ip = device.ip ?? await adb.getDeviceIp(device.serial);
    }
    if (ip == null || !_validIp(ip)) {
      throw StateError('No usable device WiFi address');
    }
    if (!_active) return false;
    // Do not interfere with another device already using a remembered IP.
    if (devices.any(
      (d) =>
          d.transport == 'wifi' &&
          (d.ip == ip || d.serial.startsWith('$ip:')) &&
          d.identityKey != id,
    )) {
      throw StateError('The saved address belongs to another device');
    }
    if (_addresses[id] != ip && device != null) {
      _addresses[id] = ip;
      await save(jsonEncode(_addresses));
    }
    if (!_active) return false;

    // Keep a working TLS session. Enabling port 5555 with adb tcpip would
    // restart adbd and close the very connection we just verified.
    var endpoint = device?.serial ?? '$ip:5555';
    if (device == null) {
      try {
        await adb.connectLegacyWifi(ip);
      } catch (_) {
        if (!_active) return false;
        // Wireless debugging can choose a new port after a restart. Use
        // only a unique TLS connection advertisement at the remembered IP.
        final services = await adb.getMdnsServices();
        if (!_active) return false;
        final port = WirelessDevice.fromServices(
          services,
        ).where((d) => d.ip == ip).firstOrNull?.tlsPort;
        if (port == null || port == '5555') rethrow;
        endpoint = '$ip:$port';
        await adb.connectWifi(ip, port: port);
      }
      // A DHCP address may now belong to a different authorized Android device.
      try {
        if (!await adb.isExpectedDevice(endpoint, id)) {
          throw StateError(
            'The saved address did not identify the expected device',
          );
        }
      } catch (_) {
        if (!devices.any((d) => d.serial == endpoint)) {
          await adb.disconnectEndpoint(endpoint);
        }
        rethrow;
      }
    }
    if (!_active) return false;
    _verifiedSerials[id] = endpoint;
    _failures.remove(id);
    _retryAt.remove(id);
    adb.onLog(
      'Connected at $endpoint. Automatic reconnection is ready.',
      'info',
    );
    return true;
  }

  void dispose() {
    _disposed = true;
  }
}

/// Prefer port 5555, then an explicit Wi-Fi address over its mDNS alias.
/// Put Pelotons first and preserve relative order within each group.
List<DeviceModel> prioritizeDeviceConnections(List<DeviceModel> devices) {
  final legacyIds = <String>{};
  final addresses = <String, Set<String>>{};
  for (final d in devices) {
    final id = d.identityKey;
    if (d.transport != 'wifi' || id == null) continue;
    if (d.port == '5555') legacyIds.add(id);
    if (d.ip case final ip?) {
      addresses.putIfAbsent(id, () => <String>{}).add(ip);
    }
  }
  final unique = devices.where((d) {
    final id = d.identityKey;
    if (d.transport != 'wifi' || id == null) return true;
    if (legacyIds.contains(id)) return d.port == '5555';
    return d.ip != null || addresses[id]?.length != 1;
  }).toList();
  return [
    ...unique.where((d) => d.isPeloton),
    ...unique.where((d) => !d.isPeloton),
  ];
}
