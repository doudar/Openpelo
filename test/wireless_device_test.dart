import 'package:flutter_test/flutter_test.dart';
import 'package:openpelo/models/device_model.dart';
import 'package:openpelo/models/wireless_device.dart';

const _ip = '192.0.2.1';
const _tlsSerial = 'adb-Bike (2)._adb-tls-connect._tcp';

Map<String, String> _service({
  String ip = _ip,
  String name = 'adb-Bike (2)',
  String type = '_adb-tls-connect._tcp',
  String port = '36329',
}) => {'ip': ip, 'name': name, 'type': type, 'port': port};

void main() {
  final pairing = _service(
    type: '_adb-tls-pairing._tcp.local',
    name: 'adb-Bike (2)._adb-tls-pairing._tcp.local.',
    port: '36237',
  );
  final tls = _service();
  final legacy = _service(type: '_adb._tcp.', name: 'adb-Bike', port: '5555');
  final mdns = DeviceModel(
    serial: _tlsSerial,
    status: 'device',
    transport: 'wifi',
    name: 'Peloton Bike',
  );
  final direct = DeviceModel(
    serial: '$_ip:5555',
    status: 'device',
    transport: 'wifi',
    ip: _ip,
    port: '5555',
    name: 'Peloton Bike',
  );
  final unauthorized = DeviceModel(
    serial: '$_ip:5555',
    status: 'unauthorized',
    transport: 'wifi',
  );
  final offline = DeviceModel(
    serial: '$_ip:36329',
    status: 'offline',
    transport: 'wifi',
  );

  test('merges repeats and prefers the TLS port regardless of order', () {
    for (final records in [
      [pairing, tls, legacy, pairing],
      [legacy, tls, tls, pairing],
    ]) {
      final tile = WirelessDevice.fromServices(records).single;
      expect(tile.ip, _ip);
      expect(tile.connected, isNull);
      expect(tile.offersPairing, isTrue);
      expect(tile.pairingPort, '36237');
      expect(tile.connectionPort, '36329');
    }
    expect(WirelessDevice.fromServices([pairing]).single.title, 'Bike (2)');
  });

  test('conflicting ports require a choice instead of a guess', () {
    final tile = WirelessDevice.fromServices([
      pairing,
      _service(type: '_adb-tls-pairing._tcp', port: '33333'),
      tls,
      _service(port: '44444'),
      legacy,
    ]).single;
    expect(tile.offersPairing, isTrue);
    expect(tile.pairingPort, isNull);
    expect(tile.connectionPort, isNull);
  });

  test('merges by exact instance even when legacy was advertised first', () {
    final tile = WirelessDevice.fromServices(
      [legacy, pairing, tls],
      connected: [mdns],
    ).single;
    expect(tile.connected, same(mdns));
    expect(tile.title, 'Peloton Bike');
    expect(tile.ip, _ip);
    expect(tile.connectionPort, '36329');
  });

  test('a verified named transport replaces a paired tile without mDNS', () {
    final tile = WirelessDevice.fromServices(
      [],
      connected: [mdns],
      pairedAddresses: {_ip},
      verifiedAddressFor: (device) => device == mdns ? _ip : null,
    ).single;
    expect(tile.ip, _ip);
    expect(tile.connected, same(mdns));
    expect(tile.pairedOnly, isFalse);
  });

  test('restored addresses are only a fallback when no live row exists', () {
    final saved = WirelessDevice.fromServices(
      [],
      rememberedAddresses: {_ip},
    ).single;
    expect(saved.rememberedOnly, isTrue);
    expect(saved.connected, isNull);
    expect(saved.connectionPort, isNull);
    for (final row in [direct, unauthorized, offline]) {
      final tile = WirelessDevice.fromServices(
        [],
        connected: [row],
        rememberedAddresses: {_ip},
      ).single;
      expect(tile.rememberedOnly, isFalse);
      expect(tile.ip, _ip);
    }
    final tile = WirelessDevice.fromServices(
      [pairing],
      rememberedAddresses: {_ip},
    ).single;
    expect(tile.offersPairing, isTrue);
    expect(tile.rememberedOnly, isFalse);
  });

  test('prefers the explicit address over the duplicate mDNS transport', () {
    for (final active in [
      [mdns, direct],
      [direct, mdns],
    ]) {
      final tile = WirelessDevice.fromServices([
        pairing,
        tls,
      ], connected: active).single;
      expect(tile.connected, same(direct));
      expect(tile.pairingPort, '36237');
    }
  });

  test('leaves partial and ambiguous instance matches available', () {
    for (final records in [
      [legacy],
      [tls, _service(ip: '192.0.2.2')],
    ]) {
      final tiles = WirelessDevice.fromServices(records, connected: [mdns]);
      expect(
        tiles.where((d) => d.connected == null),
        hasLength(records.length),
      );
      expect(tiles.last.connected, same(mdns));
      expect(tiles.last.ip, isEmpty);
    }
  });

  test(
    'sorts pairing first and omits USB and unresolvable offline transports',
    () {
      final tiles = WirelessDevice.fromServices(
        [
          pairing,
          _service(ip: '192.0.2.2', name: 'adb-TV'),
          _service(
            ip: '192.0.2.3',
            name: 'adb-Tablet',
            type: '_adb-tls-pairing._tcp',
          ),
        ],
        connected: [
          direct,
          DeviceModel(serial: 'usb', status: 'device', transport: 'usb'),
          DeviceModel(serial: 'offline', status: 'offline', transport: 'wifi'),
        ],
      );
      expect(tiles.map((d) => d.title), ['Tablet', 'TV', 'Peloton Bike']);
      expect(tiles.map((d) => d.connected), [null, null, direct]);
    },
  );

  test('retains connections even without advertisements or model names', () {
    final tiles = WirelessDevice.fromServices(
      [],
      connected: [
        direct,
        DeviceModel(serial: _tlsSerial, status: 'device', transport: 'wifi'),
      ],
    );
    expect(tiles.map((d) => d.ip), [_ip, '']);
    expect(tiles.map((d) => d.title), ['Peloton Bike', 'Bike (2)']);
  });

  test(
    'shows unavailable Wi-Fi endpoints for retry without selecting them',
    () {
      for (final row in [unauthorized, offline]) {
        final tile = WirelessDevice.fromServices([], connected: [row]).single;
        expect(tile.ip, _ip);
        expect(tile.connected, isNull);
        expect(tile.unauthorized, row.status == 'unauthorized');
        expect(tile.offline, row.status == 'offline');
        expect(tile.connectionPort, row.serial.split(':').last);
      }
    },
  );

  test('a working transport wins over unavailable ports in either order', () {
    for (final active in [
      [mdns, unauthorized, offline],
      [offline, unauthorized, mdns],
    ]) {
      final tile = WirelessDevice.fromServices([tls], connected: active).single;
      expect(tile.connected, same(mdns));
      expect(tile.unauthorized, isFalse);
      expect(tile.offline, isFalse);
    }
  });

  test('prefers the advertised port and its status over stale ADB rows', () {
    final active = [offline, unauthorized];
    final tile = WirelessDevice.fromServices([
      legacy,
      tls,
      pairing,
    ], connected: active).single;
    expect(tile.connected, isNull);
    expect(tile.connectionPort, '36329');
    expect(tile.pairingPort, '36237');
    expect(tile.offline, isTrue);
    expect(tile.unauthorized, isFalse);
    expect(
      WirelessDevice.fromServices([], connected: active).single.connectionPort,
      isNull,
    );
  });

  test('never reuses an old endpoint as a new pairing connection port', () {
    for (final services in [
      [pairing],
      [
        pairing,
        {'ip': _ip, 'port': '5555'},
      ],
    ]) {
      final tile = WirelessDevice.fromServices(
        services,
        connected: [unauthorized],
      ).single;
      expect(tile.unauthorized, isTrue);
      expect(tile.pairingPort, '36237');
      expect(tile.connectionPort, isNull);
    }
  });

  test('ignores invalid and non-Wi-Fi ADB rows', () {
    final tiles = WirelessDevice.fromServices(
      [],
      connected: [
        for (final (serial, status, transport) in [
          ('', 'device', 'wifi'),
          ('unknown', 'device', 'wifi'),
          ('$_ip:5555', 'unknown', 'wifi'),
          ('$_ip:5555', 'offline', 'usb'),
          ('$_ip:65536', 'offline', 'wifi'),
          ('192.0.2.300:5555', 'unauthorized', 'wifi'),
          (_tlsSerial, 'unauthorized', 'wifi'),
        ])
          DeviceModel(serial: serial, status: status, transport: transport),
      ],
    );
    expect(tiles, isEmpty);
  });
}
