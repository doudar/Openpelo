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
  final bool _androidHost;
  final _addresses = <String, ({String ip, String? port})>{};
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
    bool? androidHost,
  }) : now = now ?? DateTime.now,
       _androidHost = androidHost ?? Platform.isAndroid;

  void restore(String? data) {
    if (data == null) return;
    try {
      final decoded = jsonDecode(data);
      if (decoded is! Map<String, dynamic>) return;
      for (final entry in decoded.entries) {
        if (!_validIdentity(entry.key)) continue;
        final value = entry.value;
        if (value is String && _validIp(value)) {
          _addresses[entry.key] = (ip: value, port: null);
        } else if (value case {'ip': String ip, 'port': final port}) {
          if (_validIp(ip) && _validTlsPort('$port')) {
            _addresses[entry.key] = (ip: ip, port: '$port');
          }
        }
      }
    } on FormatException {
      // A damaged preference must not prevent normal USB or Wi-Fi connections.
    }
  }

  static bool _validTlsPort(String port) {
    final number = int.tryParse(port);
    return number != null &&
        number >= 1 &&
        number <= 65535 &&
        number != 5555 &&
        number.toString() == port;
  }

  /// Only the last verified connection port is reusable. Legacy entries
  /// retain the original IP-only preference format.
  Future<void> _remember(String id, String ip, String? port) async {
    final target = (ip: ip, port: port);
    if (_addresses[id] == target) return;
    final updated = {..._addresses, id: target};
    await save(
      jsonEncode({
        for (final entry in updated.entries)
          entry.key: entry.value.port == null
              ? entry.value.ip
              : {'ip': entry.value.ip, 'port': entry.value.port},
      }),
    );
    _addresses[id] = target;
  }

  Set<String> get rememberedAddresses {
    final unique = <String>{};
    final ambiguous = <String>{};
    for (final target in _addresses.values) {
      if (!unique.add(target.ip)) ambiguous.add(target.ip);
    }
    return unique..removeAll(ambiguous);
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
    return _addresses[id]?.ip;
  }

  /// Runs at most one setup/reconnect per heartbeat. The caller skips this
  /// during installs, recordings and other device operations.
  Future<bool> maintain(List<DeviceModel> devices) => _run(devices);

  /// Retry only the identity previously verified at this address.
  Future<bool> retryAddress(String ip, List<DeviceModel> devices) =>
      _run(devices, retryIp: ip);

  /// Record an explicit, successful connection immediately, even during
  /// reconnect backoff. Never open a transport from this path.
  Future<bool> rememberConnected(DeviceModel device) =>
      _run([device], onlineOnly: true);

  Future<bool> _run(
    List<DeviceModel> devices, {
    String? retryIp,
    bool onlineOnly = false,
  }) async {
    if (!_active || _running) return false;
    final automatic = retryIp == null && !onlineOnly;
    // Android's native ADB client supports explicit connections. Never open
    // transports from a mobile heartbeat or use the iOS client for retries.
    if (adb.isMobile && (automatic || !_androidHost)) return false;
    final unique = rememberedAddresses;
    if (retryIp != null && !unique.contains(retryIp)) return false;
    _running = true;
    try {
      final candidates = <String, DeviceModel>{};
      for (final device in devices) {
        final id = device.identityKey;
        if (id == null ||
            !_validIdentity(id) ||
            device.transport != 'wifi' ||
            device.status != 'device') {
          continue;
        }
        // An explicit endpoint carries the connection port its alias lacks.
        final previous = candidates[id];
        if (previous == null ||
            device.port == '5555' ||
            (previous.port == null && device.port != null)) {
          candidates[id] = device;
        }
      }
      // A named mDNS transport has no IP in the ADB device list. Resolve it
      // once per connection, even if the same name returns on a new network.
      if (automatic) {
        _verifiedSerials.removeWhere(
          (id, serial) => candidates[id]?.serial != serial,
        );
      }
      final ids = {...candidates.keys, if (!onlineOnly) ..._addresses.keys};
      for (final id in ids) {
        if (!_active) break;
        final device = candidates[id];
        final target = _addresses[id];
        if (retryIp != null && target?.ip != retryIp) continue;
        if (device == null && !unique.contains(target?.ip)) continue;
        if (automatic &&
            (_verifiedSerials.containsKey(id) ||
                (device?.port == '5555' &&
                    target?.ip == device?.ip &&
                    target?.port == null))) {
          _failures.remove(id);
          _retryAt.remove(id);
          continue;
        }
        final retry = _retryAt[id];
        if (automatic && retry != null && now().isBefore(retry)) continue;
        onBusy(true);
        try {
          // A failed manual retry must not inherit an earlier verification
          // of the same endpoint. Mobile has no automatic cache refresh.
          if (adb.isMobile) _verifiedSerials.remove(id);
          return await _maintainDevice(id, device, devices, retryIp);
        } catch (error) {
          if (adb.isMobile) {
            if (_active) {
              adb.onLog(
                onlineOnly
                    ? 'Could not save the Wi-Fi connection. ($error)'
                    : 'Could not reconnect to the saved device. ($error)',
                'info',
              );
            }
            return false;
          }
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
    String? retryIp,
  ) async {
    final previous = _addresses[id];
    String? ip = previous?.ip;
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
    if (retryIp != null && retryIp != ip) return false;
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
    // Keep a working TLS session. Enabling port 5555 with adb tcpip would
    // restart adbd and close the very connection we just verified.
    String? port = device?.port ?? (previous?.ip == ip ? previous?.port : null);
    final String endpoint;
    if (device == null) {
      port = await _reconnect(ip, port);
      if (port == null) return false;
      endpoint = '$ip:$port';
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
    } else {
      endpoint = device.serial;
    }
    if (!_active) return false;
    await _remember(id, ip, port != null && _validTlsPort(port) ? port : null);
    if (!_active) return false;
    _verifiedSerials[id] = endpoint;
    _failures.remove(id);
    _retryAt.remove(id);
    adb.onLog(
      adb.isMobile
          ? 'Verified Wi-Fi connection at $endpoint.'
          : 'Connected at $endpoint. Automatic reconnection is ready.',
      'info',
    );
    return true;
  }

  Future<String?> _reconnect(String ip, String? savedPort) async {
    if (savedPort == null) {
      try {
        await adb.connectLegacyWifi(ip);
        return '5555';
      } catch (_) {
        if (!_active) return null;
      }
    }
    // Android can rotate its TLS port. Prefer fresh discovery and only
    // fall back to the verified port if this address has gone quiet.
    final services = await adb.getMdnsServices();
    if (!_active) return null;
    final match = WirelessDevice.fromServices(
      services,
    ).where((d) => d.ip == ip).firstOrNull;
    final port = match == null ? savedPort : match.tlsPort;
    if (port == null || !_validTlsPort(port) || port == match?.pairingPort) {
      throw StateError('No unique Wireless debugging connection port at $ip');
    }
    await adb.connectWifi(ip, port: port);
    return port;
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
