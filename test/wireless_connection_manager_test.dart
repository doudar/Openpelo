import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:openpelo/models/device_model.dart';
import 'package:openpelo/services/adb_service.dart';
import 'package:openpelo/services/wireless_connection_manager.dart';

const ip = '192.168.1.172';
const endpoint = '$ip:5555';
const hardwareId = 'PELOTON123';
const identityKey = '["Peloton Interactive LLC","PELOTON123"]';
const otherKey = '["Amazon","KINDLE123"]';
const tlsSerial = 'adb-PELOTON123-test (2)._adb-tls-connect._tcp';

Map<String, String> tlsTarget(String port) => {'ip': ip, 'port': port};

DeviceModel peloton({String? port}) => DeviceModel(
  serial: port == null ? tlsSerial : '$ip:$port',
  status: 'device',
  transport: 'wifi',
  ip: port == null ? null : ip,
  port: port,
  name: 'Peloton Interactive LLC PLTN-RB1VO-2',
  hardwareSerial: hardwareId,
  manufacturer: 'Peloton Interactive LLC',
);

Map<String, String> service(
  String port, {
  String type = '_adb-tls-connect._tcp',
  String address = ip,
}) => {'ip': address, 'port': port, 'type': type};

final kindle = DeviceModel(
  serial: 'KINDLE123',
  status: 'device',
  transport: 'usb',
  name: 'Amazon KFRAPWI',
  manufacturer: 'Amazon',
  hardwareSerial: 'KINDLE123',
);

class FakeAdb extends AdbService {
  final List<String> calls = [];
  bool mobile = false;
  String expectedIdentity = identityKey;
  bool listenerEnabled = false;
  bool reachable = true;
  bool wrongEndpoint = false;
  bool wrongSource = false;
  bool identityTimeout = false;
  List<Map<String, String>> services = [];
  String address = ip;
  Completer<void>? connectionGate;

  FakeAdb() : super(onLog: (_, _) {});

  @override
  bool get isMobile => mobile;

  @override
  Future<bool> isExpectedDevice(String serial, String id) async {
    calls.add('verify $serial $id');
    if (serial.contains(':') && identityTimeout) {
      throw TimeoutException('identity');
    }
    return id == expectedIdentity &&
        !(serial.contains(':') ? wrongEndpoint : wrongSource);
  }

  @override
  Future<String?> getDeviceIp(String serial) async {
    calls.add('ip $serial');
    return address;
  }

  @override
  Future<void> connectLegacyWifi(String address) async {
    calls.add('connect $address:5555');
    if (connectionGate != null) await connectionGate!.future;
    if (!listenerEnabled || !reachable) throw StateError('Connection refused');
  }

  @override
  Future<List<Map<String, String>>> getMdnsServices() async {
    calls.add('discover');
    return services;
  }

  @override
  Future<void> connectWifi(String ip, {String port = '5555'}) async {
    calls.add('connect $ip:$port');
  }

  @override
  Future<void> connectTcpIp(String serial) async {
    calls.add('tcpip $serial');
    listenerEnabled = true;
  }

  @override
  Future<void> disconnectEndpoint(String serial) async {
    calls.add('disconnect $serial');
  }
}

void main() {
  late FakeAdb adb;
  late WirelessConnectionManager manager;
  late List<String> saved;
  late List<bool> busy;
  late DateTime clock;

  setUp(() {
    adb = FakeAdb();
    saved = [];
    busy = [];
    clock = DateTime(2026, 9, 15);
    manager = WirelessConnectionManager(
      adb: adb,
      save: (data) async {
        saved.add(data);
      },
      onBusy: busy.add,
      now: () => clock,
    );
  });

  group('mobile hosts', () {
    final logs = <String>[];

    WirelessConnectionManager mobileManager({bool android = true}) =>
        WirelessConnectionManager(
          androidHost: android,
          adb: adb,
          save: (data) async => saved.add(data),
          onBusy: busy.add,
        );

    setUp(() {
      logs.clear();
      adb.mobile = true;
      adb.onLog = (message, tag) => logs.add(message);
    });

    test(
      'Android remembers and retries only on explicit user actions',
      () async {
        final original = mobileManager();
        final device = peloton(port: '39001');
        expect(await original.maintain([device]), isFalse);
        expect(adb.calls, isEmpty);
        expect(await original.rememberConnected(device), isTrue);
        expect(adb.calls, ['verify $ip:39001 $identityKey']);
        expect(jsonDecode(saved.single), {identityKey: tlsTarget('39001')});
        original.dispose();

        final restored = mobileManager()..restore(saved.single);
        adb.calls.clear();
        adb.services = [service('45002')];
        expect(await restored.maintain([]), isFalse);
        expect(await restored.retryAddress('192.168.1.20', []), isFalse);
        expect(adb.calls, isEmpty);
        expect(await restored.retryAddress(ip, []), isTrue);
        expect(adb.calls, [
          'discover',
          'connect $ip:45002',
          'verify $ip:45002 $identityKey',
        ]);
        expect(jsonDecode(saved.last), {identityKey: tlsTarget('45002')});
        expect(restored.verifiedAddressFor(peloton(port: '45002')), ip);
        expect(logs.join().toLowerCase(), isNot(contains('automatic')));
        expect(busy, [true, false, true, false]);
      },
    );

    test(
      'Android never saves a connection with a mismatched identity',
      () async {
        final mobile = mobileManager();
        adb.wrongEndpoint = true;
        expect(await mobile.rememberConnected(peloton(port: '39001')), isFalse);
        expect(adb.calls, ['verify $ip:39001 $identityKey']);
        expect(saved, isEmpty);
        expect(logs.single, contains('Could not save'));
      },
    );

    test(
      'Android rejects a reassigned address and invalidates stale verification',
      () async {
        final mobile = mobileManager();
        final device = peloton(port: '39001');
        expect(await mobile.rememberConnected(device), isTrue);
        expect(mobile.verifiedAddressFor(device), ip);
        adb.calls.clear();
        adb.wrongEndpoint = true;
        expect(await mobile.retryAddress(ip, []), isFalse);
        expect(mobile.verifiedAddressFor(device), isNull);
        expect(await mobile.maintain([]), isFalse);
        expect(adb.calls, [
          'discover',
          'connect $ip:39001',
          'verify $ip:39001 $identityKey',
          'disconnect $ip:39001',
        ]);
        expect(saved, hasLength(1));
        expect(logs.last, contains('Could not reconnect'));
        expect(logs.join().toLowerCase(), isNot(contains('automatic')));
      },
    );

    test(
      'iOS continues to skip automatic and explicit saved connections',
      () async {
        final mobile = mobileManager(android: false)
          ..restore(jsonEncode({identityKey: tlsTarget('39001')}));
        expect(await mobile.maintain([]), isFalse);
        expect(await mobile.rememberConnected(peloton(port: '39001')), isFalse);
        expect(await mobile.retryAddress(ip, []), isFalse);
        expect(adb.calls, isEmpty);
        expect(busy, isEmpty);
        expect(saved, isEmpty);
        expect(logs, isEmpty);
      },
    );
  });

  test(
    'remembers a live TLS session without restarting it or probing every heartbeat',
    () async {
      expect(await manager.maintain([kindle, peloton()]), isTrue);
      expect(await manager.maintain([kindle, peloton()]), isFalse);
      expect(adb.calls, ['verify $tlsSerial $identityKey', 'ip $tlsSerial']);
      expect(jsonDecode(saved.single), {identityKey: ip});
      expect(busy, [true, false]);
    },
  );

  test('resolves only the verified identity and serial while online', () async {
    manager.restore(jsonEncode({identityKey: ip}));
    expect(manager.verifiedAddressFor(peloton()), isNull);
    expect(await manager.maintain([peloton()]), isTrue);
    expect(manager.verifiedAddressFor(peloton()), ip);
    expect(manager.verifiedAddressFor(peloton(port: '39001')), isNull);
    final other = DeviceModel(
      serial: tlsSerial,
      status: 'device',
      transport: 'wifi',
      manufacturer: 'Peloton Interactive LLC',
      hardwareSerial: 'another tablet',
    );
    expect(manager.verifiedAddressFor(other), isNull);
    expect(await manager.maintain([]), isFalse);
    expect(manager.verifiedAddressFor(peloton()), isNull);
  });

  test('reconnects after app restart with no TLS transport', () async {
    manager.restore(jsonEncode({identityKey: ip}));
    adb.listenerEnabled = true;
    expect(await manager.maintain([kindle]), isTrue);
    expect(adb.calls, ['connect $endpoint', 'verify $endpoint $identityKey']);
    expect(saved, isEmpty);
  });

  test(
    'rediscovers a changed TLS port only when the device drops out',
    () async {
      manager.restore(jsonEncode({identityKey: ip}));
      for (final port in ['39001', '45002']) {
        adb.services = [
          service('32000', type: '_adb-tls-pairing._tcp'),
          service('39876', address: '192.168.1.20'),
          service(port),
          service(port),
        ];
        expect(await manager.maintain([kindle]), isTrue);
        expect(await manager.maintain([kindle, peloton(port: port)]), isFalse);
        expect(adb.calls, [
          if (port == '39001') 'connect $endpoint',
          'discover',
          'connect $ip:$port',
          'verify $ip:$port $identityKey',
        ]);
        expect(jsonDecode(saved.last), {identityKey: tlsTarget(port)});
        adb.calls.clear();
      }
      expect(saved.length, 2);
    },
  );

  test(
    'a verified TLS port survives named aliases and a quiet restart',
    () async {
      const port = '39001';
      manager.restore(jsonEncode({otherKey: '192.168.1.20'}));
      final direct = peloton(port: port);
      expect(await manager.maintain([peloton(), direct]), isTrue);
      expect(adb.calls, ['verify $ip:$port $identityKey']);
      expect(jsonDecode(saved.single), {
        identityKey: tlsTarget(port),
        otherKey: '192.168.1.20',
      });
      expect(await manager.maintain([peloton()]), isTrue);
      expect(saved, hasLength(1));
      final restored = WirelessConnectionManager(
        adb: adb,
        save: (data) async => saved.add(data),
        onBusy: busy.add,
      )..restore(saved.single);
      adb.calls.clear();
      expect(restored.rememberedAddresses, {ip, '192.168.1.20'});
      expect(await restored.retryAddress(ip, [kindle]), isTrue);
      expect(adb.calls, [
        'discover',
        'connect $ip:$port',
        'verify $ip:$port $identityKey',
      ]);
      expect(saved, hasLength(1));
    },
  );

  test('retry targets one saved IP and bypasses only its backoff', () async {
    manager.restore(jsonEncode({otherKey: '192.168.1.20', identityKey: ip}));
    expect(await manager.maintain([]), isFalse);
    expect(await manager.maintain([]), isFalse);
    adb.calls.clear();
    adb.listenerEnabled = true;
    expect(await manager.retryAddress('192.168.1.10', []), isFalse);
    expect(await manager.retryAddress(ip, []), isTrue);
    expect(await manager.maintain([peloton(port: '5555')]), isFalse);
    expect(adb.calls, ['connect $endpoint', 'verify $endpoint $identityKey']);
  });

  test(
    'explicit connection remembers the new endpoint during backoff',
    () async {
      manager.restore(jsonEncode({identityKey: '192.168.1.20'}));
      expect(await manager.maintain([]), isFalse);
      adb.calls.clear();
      final direct = peloton(port: '39001');
      expect(await manager.rememberConnected(direct), isTrue);
      expect(await manager.maintain([direct]), isFalse);
      expect(adb.calls, ['verify $ip:39001 $identityKey']);
      expect(jsonDecode(saved.single), {identityKey: tlsTarget('39001')});
      expect(manager.rememberedAddresses, {ip});
    },
  );

  test('retry leaves another live device at the saved IP untouched', () async {
    manager.restore(jsonEncode({otherKey: tlsTarget('39001')}));
    expect(await manager.retryAddress(ip, [peloton(port: '39001')]), isFalse);
    expect(adb.calls, isEmpty);
    expect(saved, isEmpty);
  });

  test(
    'saved TLS reconnect verifies identity before trusting a silent IP',
    () async {
      manager.restore(jsonEncode({identityKey: tlsTarget('39001')}));
      adb.wrongEndpoint = true;
      expect(await manager.maintain([]), isFalse);
      expect(adb.calls, [
        'discover',
        'connect $ip:39001',
        'verify $ip:39001 $identityKey',
        'disconnect $ip:39001',
      ]);
      expect(saved, isEmpty);
    },
  );

  test('two identities at a remembered IP prevent guessing a target', () async {
    manager.restore(
      jsonEncode({identityKey: tlsTarget('39001'), otherKey: ip}),
    );
    expect(manager.rememberedAddresses, isEmpty);
    expect(await manager.retryAddress(ip, []), isFalse);
    expect(await manager.maintain([]), isFalse);
    expect(adb.calls, isEmpty);
  });

  test('ignores malformed TLS preferences', () async {
    for (final port in ['0', '65536', '5555', 'unknown', '39001;']) {
      manager.restore(jsonEncode({identityKey: tlsTarget(port)}));
    }
    expect(manager.rememberedAddresses, isEmpty);
    expect(await manager.maintain([]), isFalse);
    expect(adb.calls, isEmpty);
  });

  for (final (reason, services) in [
    ('pairing only', [service('32000', type: '_adb-tls-pairing._tcp')]),
    ('other IP', [service('39876', address: '192.168.1.20')]),
    ('ambiguous ports', [service('39001'), service('45002')]),
    ('non-TLS service', [service('39001', type: '_adb._tcp')]),
  ]) {
    test('does not guess a TLS endpoint for $reason', () async {
      manager.restore(jsonEncode({identityKey: ip}));
      adb.services = services;
      expect(await manager.maintain([]), isFalse);
      expect(adb.calls, ['connect $endpoint', 'discover']);
    });
  }

  test(
    'disconnects a discovered TLS endpoint with the wrong identity',
    () async {
      manager.restore(jsonEncode({identityKey: ip}));
      adb.services = [service('39001')];
      adb.wrongEndpoint = true;
      expect(await manager.maintain([]), isFalse);
      expect(adb.calls, [
        'connect $endpoint',
        'discover',
        'connect $ip:39001',
        'verify $ip:39001 $identityKey',
        'disconnect $ip:39001',
      ]);
      expect(saved, isEmpty);
    },
  );

  test(
    'learns an already connected legacy endpoint without restarting ADB',
    () async {
      expect(await manager.maintain([peloton(port: '5555'), kindle]), isTrue);
      adb.calls.clear();
      expect(
        await manager.maintain([peloton(), peloton(port: '5555'), kindle]),
        isFalse,
      );
      expect(adb.calls, isEmpty);
    },
  );

  test(
    'does not configure USB-only or unidentified wireless devices',
    () async {
      expect(
        await manager.maintain([
          kindle,
          DeviceModel(
            serial: 'other:5555',
            status: 'device',
            transport: 'wifi',
            name: 'Amazon Kindle',
          ),
          DeviceModel(
            serial: tlsSerial,
            status: 'device',
            transport: 'wifi',
            name: 'Peloton tablet',
          ),
        ]),
        isFalse,
      );
      expect(adb.calls, isEmpty);
    },
  );

  test(
    'automatically sets up and remembers a non-Peloton wireless device',
    () async {
      final tablet = DeviceModel(
        serial: 'adb-TABLET123._adb-tls-connect._tcp',
        status: 'device',
        transport: 'wifi',
        name: 'Samsung tablet',
        manufacturer: 'Samsung',
        hardwareSerial: 'TABLET123',
      );
      adb.expectedIdentity = tablet.identityKey!;
      expect(await manager.maintain([kindle, tablet]), isTrue);
      expect(adb.calls, [
        'verify ${tablet.serial} ${tablet.identityKey}',
        'ip ${tablet.serial}',
      ]);
      expect(jsonDecode(saved.single), {tablet.identityKey: ip});
      final restored = WirelessConnectionManager(
        adb: adb,
        save: (_) async {},
        onBusy: (_) {},
      )..restore(saved.single);
      adb.calls.clear();
      adb.listenerEnabled = true;
      expect(await restored.maintain([kindle]), isTrue);
      expect(adb.calls, [
        'connect $endpoint',
        'verify $endpoint ${tablet.identityKey}',
      ]);
    },
  );

  test('rejects source identity mismatch before saving', () async {
    adb.wrongSource = true;
    expect(await manager.maintain([peloton()]), isFalse);
    expect(adb.calls, ['verify $tlsSerial $identityKey']);
    expect(saved, isEmpty);
  });

  test(
    'disconnects a reassigned IP and never configures its new occupant',
    () async {
      manager.restore(jsonEncode({identityKey: ip}));
      adb.listenerEnabled = true;
      adb.wrongEndpoint = true;
      expect(await manager.maintain([]), isFalse);
      expect(adb.calls, [
        'connect $endpoint',
        'verify $endpoint $identityKey',
        'disconnect $endpoint',
      ]);
    },
  );

  test(
    'disconnects a newly connected endpoint if identity verification times out',
    () async {
      manager.restore(jsonEncode({identityKey: ip}));
      adb.listenerEnabled = true;
      adb.identityTimeout = true;
      expect(await manager.maintain([]), isFalse);
      expect(adb.calls.last, 'disconnect $endpoint');
    },
  );

  test(
    'leaves an existing unrelated connection at the old IP untouched',
    () async {
      manager.restore(jsonEncode({identityKey: ip}));
      expect(
        await manager.maintain([
          DeviceModel(
            serial: endpoint,
            status: 'device',
            transport: 'wifi',
            name: 'Amazon Kindle',
          ),
        ]),
        isFalse,
      );
      expect(adb.calls, isEmpty);
    },
  );

  test('updates remembered IP from a verified TLS connection', () async {
    manager.restore(jsonEncode({identityKey: '192.168.1.10'}));
    adb.listenerEnabled = true;
    expect(await manager.maintain([peloton()]), isTrue);
    expect(jsonDecode(saved.single), {identityKey: ip});
    expect(adb.calls, isNot(contains('connect 192.168.1.10:5555')));
  });

  test('backs off failures and resets after recovery', () async {
    manager.restore(jsonEncode({identityKey: ip}));
    expect(await manager.maintain([]), isFalse);
    clock = clock.add(const Duration(seconds: 5));
    await manager.maintain([]);
    expect(adb.calls, ['connect $endpoint', 'discover']);
    clock = clock.add(const Duration(seconds: 5));
    await manager.maintain([]);
    expect(adb.calls, [
      'connect $endpoint',
      'discover',
      'connect $endpoint',
      'discover',
    ]);
    clock = clock.add(const Duration(seconds: 19));
    await manager.maintain([]);
    expect(adb.calls.length, 4);
    clock = clock.add(const Duration(seconds: 1));
    adb.listenerEnabled = true;
    expect(await manager.maintain([]), isTrue);
    expect(await manager.maintain([]), isTrue);
  });

  test('does not overlap attempts or start discovery after disposal', () async {
    manager.restore(jsonEncode({identityKey: ip}));
    adb.connectionGate = Completer<void>();
    final pending = manager.maintain([]);
    expect(await manager.maintain([]), isFalse);
    manager.dispose();
    adb.connectionGate!.complete();
    expect(await pending, isFalse);
    expect(adb.calls, ['connect $endpoint']);
    expect(busy, [true, false]);
  });

  test('ignores damaged preferences and stops after disposal', () async {
    manager.restore('{broken');
    manager.restore(jsonEncode({'bad': 'not-an-ip', '': ip}));
    expect(await manager.maintain([]), isFalse);
    manager.dispose();
    expect(await manager.maintain([peloton()]), isFalse);
    expect(adb.calls, isEmpty);
  });

  test(
    'prefers legacy Peloton while preserving Kindle and USB connections',
    () {
      final usb = DeviceModel(
        serial: hardwareId,
        status: 'device',
        transport: 'usb',
        name: 'Peloton tablet',
        hardwareSerial: hardwareId,
        manufacturer: 'Peloton Interactive LLC',
      );
      final legacy = peloton(port: '5555');
      expect(prioritizeDeviceConnections([kindle, peloton(), legacy, usb]), [
        legacy,
        usb,
        kindle,
      ]);
    },
  );

  test('sorts Pelotons first and deduplicates other manufacturers too', () {
    final otherTls = DeviceModel(
      serial: 'adb-other._adb-tls-connect._tcp',
      status: 'device',
      transport: 'wifi',
      manufacturer: 'Samsung',
      hardwareSerial: 'other',
    );
    final otherLegacy = DeviceModel(
      serial: '192.168.1.20:5555',
      status: 'device',
      transport: 'wifi',
      port: '5555',
      manufacturer: 'Samsung',
      hardwareSerial: 'other',
    );
    final bike = peloton();
    expect(prioritizeDeviceConnections([kindle, otherTls, bike, otherLegacy]), [
      bike,
      kindle,
      otherLegacy,
    ]);
  });

  test('one explicit TLS address replaces its named alias in either order', () {
    final direct = peloton(port: '44000');
    for (final devices in [
      [peloton(), direct],
      [direct, peloton()],
    ]) {
      expect(prioritizeDeviceConnections(devices), [direct]);
    }
  });
}
