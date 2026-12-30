import 'device_model.dart';

/// One Wi-Fi target, combining its advertisements and active ADB connection.
class WirelessDevice {
  WirelessDevice._(this.ip, this.name);

  final String ip;
  final String name;
  final _pairing = <String>{};
  final _tls = <String>{};
  final _legacy = <String>{};
  DeviceModel? _connected;

  DeviceModel? get connected => _connected;

  static final _serviceSuffix = RegExp(
    r'(?:\._adb(?:-tls-(?:pairing|connect))?\._tcp(?:\.local)?|\.local)\.?$',
    caseSensitive: false,
  );
  static final _adbPrefix = RegExp(r'^adb-', caseSensitive: false);
  static final _endpoint = RegExp(r'^([\d.]+):\d+$');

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

  // The same tablet can advertise both Wireless debugging and port 5555.
  // Never resolve conflicting records by relying on advertisement order.
  String? get connectionPort => (_tls.isNotEmpty ? _tls : _legacy).singleOrNull;

  static List<WirelessDevice> fromServices(
    List<Map<String, String>> services, {
    List<DeviceModel> connected = const [],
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
        _ => device._legacy, // Includes results of an explicit port scan.
      };
      ports.add(port.toString());
    }

    for (final model in connected) {
      if (model.transport != 'wifi' || model.status != 'device') continue;
      // Desktop ADB can list a TLS instance alongside its IP:port transport.
      // An ambiguous instance must never mark a different address connected.
      final endpoint = _endpoint.firstMatch(model.serial)?.group(1);
      final explicit = endpoint ?? model.ip?.trim() ?? '';
      final instance = _instance(model.serial).toLowerCase();
      final ip = explicit.isNotEmpty
          ? explicit
          : addresses[instance]?.singleOrNull ?? '';
      final device = devices.putIfAbsent(
        ip.isNotEmpty ? ip : model.serial,
        () => WirelessDevice._(ip, endpoint == null ? model.serial : ''),
      );
      if (device.connected == null || endpoint != null) {
        device._connected = model;
      }
    }
    final available = devices.values.where((d) => d.connected == null);
    return [
      ...available.where((d) => d.offersPairing),
      ...available.where((d) => !d.offersPairing),
      ...devices.values.where((d) => d.connected != null),
    ];
  }
}
