import 'dart:io';

import 'device_model.dart';

/// One Wi-Fi target, combining its advertisements and active ADB connection.
class WirelessDevice {
  WirelessDevice._(
    this.ip,
    this.name, {
    this.pairedOnly = false,
    this.rememberedOnly = false,
  });

  final String ip;
  final String name;
  final bool pairedOnly;
  final bool rememberedOnly;
  final _pairing = <String>{};
  final _tls = <String>{};
  final _legacy = <String>{};
  final _scanned = <String>{};
  final _unavailable = <String, String>{};
  DeviceModel? _connected;

  DeviceModel? get connected => _connected;

  // A working transport wins over stale ADB rows on other ports.
  String? get _problem {
    if (connected != null || _unavailable.isEmpty) return null;
    return _unavailable[connectionPort] ??
        (_unavailable.containsValue('unauthorized')
            ? 'unauthorized'
            : 'offline');
  }

  bool get unauthorized => _problem == 'unauthorized';
  bool get offline => _problem == 'offline';

  static final _serviceSuffix = RegExp(
    r'(?:\._adb(?:-tls-(?:pairing|connect))?\._tcp(?:\.local)?|\.local)\.?$',
    caseSensitive: false,
  );
  static final _adbPrefix = RegExp(r'^adb-', caseSensitive: false);
  static final _endpoint = RegExp(r'^([\d.]+):(\d+)$');

  static String _instance(String name) =>
      name.trim().replaceFirst(_serviceSuffix, '');

  String get title {
    final model = connected?.name?.trim() ?? '';
    if (model.isNotEmpty && model != connected?.serial) return model;
    final label = _instance(name).replaceFirst(_adbPrefix, '');
    return label.isNotEmpty ? label : 'Android device';
  }

  bool get offersPairing => _pairing.isNotEmpty;
  String? get pairingPort => _pairing.singleOrNull;
  String? get tlsPort => _tls.singleOrNull;
  bool get hasConnectionService => _tls.isNotEmpty || _legacy.isNotEmpty;

  // The same tablet can advertise both Wireless debugging and port 5555.
  // Never resolve conflicting records by relying on advertisement order.
  String? get connectionPort {
    if (_tls.isNotEmpty) return _tls.singleOrNull;
    if (_legacy.isNotEmpty) return _legacy.singleOrNull;
    // Only retry a previous endpoint when there are no advertisements.
    // A new pairing dialog may precede a new TLS connection port.
    if (offersPairing || connected != null) return null;
    if (_scanned.isNotEmpty) return _scanned.singleOrNull;
    return _unavailable.keys.singleOrNull;
  }

  static List<WirelessDevice> fromServices(
    List<Map<String, String>> services, {
    List<DeviceModel> connected = const [],
    Set<String> pairedAddresses = const {},
    Set<String> rememberedAddresses = const {},
    String? Function(DeviceModel)? verifiedAddressFor,
  }) {
    final devices = <String, WirelessDevice>{};
    final addresses = <String, Set<String>>{};
    for (final service in services) {
      final ip = service['ip']?.trim() ?? '';
      final port = int.tryParse(service['port'] ?? '');
      if (ip.isEmpty || port == null || port < 1 || port > 65535) continue;
      final type = (service['type'] ?? '').toLowerCase().split('.').first;
      if (!const {
        '_adb-tls-pairing',
        '_adb-tls-connect',
        '_adb',
        '',
      }.contains(type)) {
        continue;
      }
      final name = service['name'] ?? '';
      final instance = _instance(name).toLowerCase();
      if (instance.isNotEmpty) {
        addresses.putIfAbsent(instance, () => <String>{}).add(ip);
      }
      final device = devices.putIfAbsent(ip, () => WirelessDevice._(ip, name));
      final ports = switch (type) {
        '_adb-tls-pairing' => device._pairing,
        '_adb-tls-connect' => device._tls,
        '_adb' => device._legacy,
        _ => device._scanned, // Cached results of an explicit port scan.
      };
      ports.add(port.toString());
    }

    for (final model in connected) {
      final serial = model.serial.trim();
      if (model.transport != 'wifi' ||
          serial.isEmpty ||
          serial.toLowerCase() == 'unknown' ||
          !const {'device', 'offline', 'unauthorized'}.contains(model.status)) {
        continue;
      }
      // Desktop ADB can list a TLS instance alongside its IP:port transport.
      // An ambiguous instance must never mark a different address connected.
      final endpoint = _endpoint.firstMatch(serial);
      final explicit =
          endpoint?.group(1) ??
          model.ip?.trim() ??
          verifiedAddressFor?.call(model) ??
          '';
      final instance = _instance(serial).toLowerCase();
      final ip = explicit.isNotEmpty
          ? explicit
          : addresses[instance]?.singleOrNull ?? '';
      if (model.status != 'device') {
        final port = int.tryParse(
          endpoint?.group(2) ??
              model.port ??
              devices[ip]?._tls.singleOrNull ??
              '',
        );
        if (InternetAddress.tryParse(ip)?.type != InternetAddressType.IPv4 ||
            port == null ||
            port < 1 ||
            port > 65535) {
          continue;
        }
        final device = devices.putIfAbsent(ip, () => WirelessDevice._(ip, ''));
        device._unavailable[port.toString()] = model.status;
        continue;
      }
      final device = devices.putIfAbsent(
        ip.isNotEmpty ? ip : serial,
        () => WirelessDevice._(ip, endpoint == null ? serial : ''),
      );
      if (device.connected == null || endpoint != null) {
        device._connected = model;
      }
    }
    // A known pairing is a way to retry discovery, never proof of a live
    // connection. Any current service or ADB status takes precedence.
    for (final ip in pairedAddresses) {
      devices.putIfAbsent(ip, () => WirelessDevice._(ip, '', pairedOnly: true));
    }
    for (final ip in rememberedAddresses) {
      devices.putIfAbsent(
        ip,
        () => WirelessDevice._(ip, '', rememberedOnly: true),
      );
    }
    final available = devices.values.where((d) => d.connected == null);
    return [
      ...available.where((d) => d.offersPairing),
      ...available.where((d) => !d.offersPairing),
      ...devices.values.where((d) => d.connected != null),
    ];
  }
}
