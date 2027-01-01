import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openpelo/models/device_model.dart';
import 'package:openpelo/models/device_resources.dart';
import 'package:openpelo/providers/app_provider.dart';
import 'package:openpelo/screens/wireless_connect_screen.dart';
import 'package:openpelo/services/adb_service.dart';
import 'package:openpelo/theme/app_theme.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _ip = '192.0.2.1';

Map<String, String> _service(String type, String port, {String ip = _ip}) => {
  'name': 'adb-Bike',
  'ip': ip,
  'type': '_adb$type._tcp',
  'port': port,
};

class _WirelessAdb extends AdbService {
  _WirelessAdb() : super(onLog: (_, _) {});

  final operations = <String>[];
  Future<void>? nextDiscovery;
  List<String> scannedIps = [];
  List<Map<String, String>> services = [];
  List<Map<String, String>>? afterPairing;
  List<DeviceModel> connected = [];
  bool timeout = false;
  bool failConnect = false;
  String? hardwareSerial;
  String status = 'device';

  @override
  Future<List<Map<String, String>>> getMdnsServices() async {
    final pending = nextDiscovery;
    nextDiscovery = null;
    if (pending != null) await pending;
    return [...services];
  }

  @override
  Future<List<String>> scanNetworkForPort(int port) async {
    operations.add('scan $port');
    return scannedIps;
  }

  @override
  Future<void> pairDevice(String ip, String port, String code) async {
    operations.add('pair $ip:$port $code');
    if (timeout) {
      const fault =
          "error: protocol fault (couldn't read status message): No error";
      throw AdbCommandException([
        'pair',
        '$ip:$port',
        '<redacted>',
      ], ProcessResult(1, 1, '', fault));
    }
    services = afterPairing ?? services;
  }

  @override
  Future<void> connectWifi(String ip, {String port = '5555'}) async {
    operations.add('connect $ip:$port');
    if (failConnect) {
      throw AdbCommandException([
        'connect',
        '$ip:$port',
      ], ProcessResult(1, 0, 'failed to connect to $ip:$port', ''));
    }
    connected = [
      ...connected.where((device) => device.serial != '$ip:$port'),
      DeviceModel(
        serial: '$ip:$port',
        ip: ip,
        port: port,
        name: 'Peloton Bike',
        manufacturer: hardwareSerial == null ? null : 'Peloton',
        hardwareSerial: hardwareSerial,
        transport: 'wifi',
        status: status,
      ),
    ];
  }

  @override
  Future<bool> isExpectedDevice(String serial, String identityKey) async =>
      connected.any((d) => d.serial == serial && d.identityKey == identityKey);

  @override
  Future<void> connectLegacyWifi(String ip) => connectWifi(ip);

  @override
  Future<List<DeviceModel>> getConnectedDevices() async => connected;

  @override
  Future<DeviceResources> getDeviceResources(String serial) async =>
      const DeviceResources();
}

void main() {
  late _WirelessAdb adb;
  final pairing = _service('-tls-pairing', '33000');
  final tls = _service('-tls-connect', '44000');
  final legacy = _service('', '5555');

  Future<void> open(
    WidgetTester tester,
    List<Map<String, String>> services,
  ) async {
    adb = _WirelessAdb()..services = services;
    await tester.pumpWidget(
      ChangeNotifierProvider(
        create: (_) => AppProvider(adbService: adb),
        child: MaterialApp(
          theme: AppTheme.light,
          home: const WirelessConnectScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, String text) async {
    await tester.tap(find.text(text));
    await tester.pumpAndSettle();
  }

  Future<void> pair(WidgetTester tester) async {
    await tap(tester, 'Ready to pair');
    await tester.enterText(find.byType(TextField), '012345');
    await tap(tester, 'Connect');
  }

  Future<Completer<void>> queueScanDuringDiscovery(WidgetTester tester) async {
    await open(tester, []);
    final discovery = Completer<void>();
    adb.nextDiscovery = discovery.future;
    await tester.pump(const Duration(seconds: 5));
    expect(adb.nextDiscovery, isNull);

    await tester.tap(find.text('Scan again'));
    await tester.pump();
    expect(find.text('Scanning…'), findsOneWidget);
    expect(adb.operations, isEmpty);
    return discovery;
  }

  testWidgets('one code field pairs and connects using TLS over legacy', (
    tester,
  ) async {
    await open(tester, [pairing, tls, legacy]);
    expect(find.text(_ip), findsOneWidget);
    expect(find.text('Enter manually'), findsOneWidget);
    await tap(tester, _ip);
    expect(find.byType(TextField), findsOneWidget);
    expect(find.text('Pairing Code'), findsOneWidget);
    expect(find.textContaining('33000'), findsNothing);
    expect(find.textContaining('44000'), findsNothing);
    await tester.enterText(find.byType(TextField), '12345');
    await tap(tester, 'Connect');
    expect(find.text('Enter the six-digit pairing code.'), findsOneWidget);
    expect(adb.operations, isEmpty);
    await tester.enterText(find.byType(TextField), '012345');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(adb.operations, ['pair $_ip:33000 012345', 'connect $_ip:44000']);
    expect(find.text('Connected'), findsOneWidget);
    expect(find.text('Peloton Bike'), findsOneWidget);
    expect(find.text('Ready to pair'), findsNothing);
  });

  testWidgets('an available device reconnects without a code', (tester) async {
    await open(tester, [legacy]);
    await tap(tester, 'Available');
    expect(find.byType(TextField), findsNothing);
    expect(adb.operations, ['connect $_ip:5555']);
    expect(find.text('Connected'), findsOneWidget);
  });

  testWidgets(
    'a saved tablet stays visible and reconnects without mDNS or a PIN',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      await open(tester, [tls]);
      adb.hardwareSerial = 'tablet-1';
      await tap(tester, 'Available');
      expect(find.text('Connected'), findsOneWidget);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('wireless_adb_addresses'), contains('44000'));

      adb.services = [];
      adb.connected = [];
      await tap(tester, 'Scan again');
      expect(find.text('Connected'), findsNothing);
      expect(find.text('Saved'), findsOneWidget);
      expect(find.text(_ip), findsOneWidget);
      final provider = tester
          .element(find.byType(WirelessConnectScreen))
          .read<AppProvider>();
      expect(provider.selectedDevice, isNull);

      adb.operations.clear();
      await tap(tester, 'Saved');
      expect(adb.operations, ['connect $_ip:44000']);
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.text('Saved'), findsNothing);
      expect(find.text('Connected'), findsOneWidget);
      expect(find.text(_ip), findsOneWidget);
    },
  );

  testWidgets('approval help follows only the tapped unauthorized device', (
    tester,
  ) async {
    await open(tester, [tls]);
    const blocked = ['192.0.2.2', '192.0.2.3'];
    adb.connected = [
      for (final ip in blocked)
        DeviceModel(
          serial: '$ip:5555',
          transport: 'wifi',
          status: 'unauthorized',
        ),
    ];
    await tap(tester, 'Scan again');
    expect(find.text('Unauthorized'), findsNWidgets(2));
    expect(find.textContaining('Allow USB debugging'), findsNothing);

    adb.status = 'unauthorized';
    for (final ip in blocked) {
      await tester.ensureVisible(find.text(ip));
      await tap(tester, ip);
      expect(find.text('Unauthorized'), findsNWidgets(2));
      expect(find.text('Approval needed on $ip'), findsOneWidget);
      expect(find.textContaining('Allow USB debugging'), findsOneWidget);
    }

    adb.failConnect = true;
    await tester.ensureVisible(find.text('Available'));
    await tap(tester, 'Available');
    expect(find.textContaining('Wireless connection failed'), findsOneWidget);
    expect(find.text('Unauthorized'), findsNWidgets(2));
    expect(find.textContaining('Allow USB debugging'), findsNothing);
  });

  testWidgets('a failed TLS connection explains how to pair and retry', (
    tester,
  ) async {
    await open(tester, [tls]);
    adb.failConnect = true;
    await tap(tester, 'Available');
    final failure = find.textContaining('Wireless connection failed');
    final message = tester.widget<Text>(failure).data!;
    expect(message, contains('Pair device with pairing code'));
    expect(message, contains('six-digit'));
    expect(message, contains('Scan again'));
    expect(message, contains('Ready to pair'));

    adb.failConnect = false;
    adb.services = [pairing, tls];
    await tap(tester, 'Scan again');
    expect(failure, findsNothing);
    await pair(tester);
    expect(find.text('Connected'), findsOneWidget);
    expect(adb.operations, [
      'connect $_ip:44000',
      'pair $_ip:33000 012345',
      'connect $_ip:44000',
    ]);
  });

  testWidgets(
    'Wi-Fi shows the approval prompt until ADB authorizes the device',
    (tester) async {
      await open(tester, [legacy]);
      adb.status = 'unauthorized';
      await tap(tester, 'Available');
      expect(find.text('Unauthorized'), findsOneWidget);
      expect(find.text('Approval needed on $_ip'), findsOneWidget);
      expect(find.textContaining('Allow USB debugging'), findsOneWidget);
      expect(find.textContaining('Developer options'), findsOneWidget);
      expect(find.textContaining('Connected to $_ip'), findsNothing);
      expect(find.text('Connected'), findsNothing);
      expect(find.text('Enter manually'), findsOneWidget);

      // The advertisement is unchanged. Only ADB knows the approval changed.
      adb.connected = [
        DeviceModel(
          serial: '$_ip:5555',
          ip: _ip,
          port: '5555',
          name: 'Peloton Bike',
          transport: 'wifi',
          status: 'device',
        ),
      ];
      await tap(tester, 'Scan again');
      expect(find.text('Unauthorized'), findsNothing);
      expect(find.textContaining('Allow USB debugging'), findsNothing);
      expect(find.text('Connected'), findsOneWidget);
      expect(adb.operations, ['connect $_ip:5555']);

      adb.connected = [
        DeviceModel(
          serial: '$_ip:5555',
          ip: _ip,
          port: '5555',
          transport: 'wifi',
          status: 'offline',
        ),
      ];
      await tap(tester, 'Scan again');
      expect(find.text('Connected'), findsNothing);
      expect(find.textContaining('Connected to $_ip'), findsNothing);
      expect(find.text('Offline'), findsOneWidget);
    },
  );

  testWidgets('after pairing, discovers the connection port for the same IP', (
    tester,
  ) async {
    await open(tester, [pairing]);
    adb.afterPairing = [
      _service('-tls-connect', '40000', ip: '192.0.2.2'),
      tls,
    ];
    await pair(tester);
    expect(adb.operations, ['pair $_ip:33000 012345', 'connect $_ip:44000']);
    expect(find.text('Connected'), findsOneWidget);
  });

  for (final (scenario, replacementPort) in [
    ('reuses the same IP’s TLS port when discovery goes quiet', null),
    ('prefers a new TLS port over the previous port', '44001'),
  ]) {
    testWidgets('after PIN pairing, OpenPelo $scenario', (tester) async {
      await open(tester, [tls]);
      adb.failConnect = true;
      await tap(tester, 'Available');
      adb.failConnect = false;
      adb.services = [pairing];
      adb.afterPairing = [
        if (replacementPort != null) _service('-tls-connect', replacementPort),
      ];
      await tap(tester, 'Scan again');
      await pair(tester);
      expect(adb.operations, [
        'connect $_ip:44000',
        'pair $_ip:33000 012345',
        'connect $_ip:${replacementPort ?? '44000'}',
      ]);
      expect(find.text(_ip), findsOneWidget);
      expect(find.text('Connected'), findsOneWidget);
    });
  }

  testWidgets('tapping a paired device retries discovery without a dialog', (
    tester,
  ) async {
    await open(tester, [pairing]);
    adb.afterPairing = [_service('-tls-connect', '40000', ip: '192.0.2.2')];
    await pair(tester);

    void expectPaired() {
      expect(find.text(_ip), findsOneWidget);
      expect(find.text('Paired'), findsOneWidget);
      expect(find.text('Ready to pair'), findsNothing);
      expect(adb.operations, ['pair $_ip:33000 012345']);
    }

    expectPaired();
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    expectPaired();
    await tap(tester, 'Scan again');
    expectPaired();

    await tap(tester, 'Paired');
    expectPaired();
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.byType(TextField), findsNothing);

    adb.services = [tls];
    await tap(tester, 'Paired');
    expect(adb.operations, ['pair $_ip:33000 012345', 'connect $_ip:44000']);
    expect(find.text(_ip), findsOneWidget);
    expect(find.text('Paired'), findsNothing);
    expect(find.text('Connected'), findsOneWidget);
  });

  for (final latePort in [false, true]) {
    testWidgets(
      'a new port recovers a failed post-PIN connection (late port: $latePort)',
      (tester) async {
        await open(tester, [pairing, if (!latePort) tls]);
        adb.failConnect = true;
        await pair(tester);
        if (latePort) {
          expect(find.text('Paired'), findsOneWidget);
          adb.services = [tls];
          await tester.pump(const Duration(seconds: 5));
          await tester.pumpAndSettle();
        }
        expect(find.text('Ready to pair'), findsNothing);
        expect(find.textContaining('Pairing succeeded'), findsOneWidget);
        await tester.pump(const Duration(seconds: 5));
        await tester.pumpAndSettle();
        expect(adb.operations, [
          'pair $_ip:33000 012345',
          'connect $_ip:44000',
        ]);

        adb.failConnect = false;
        adb.services = [_service('-tls-connect', '45000')];
        await tester.pump(const Duration(seconds: 5));
        await tester.pumpAndSettle();
        expect(adb.operations, [
          'pair $_ip:33000 012345',
          'connect $_ip:44000',
          'connect $_ip:45000',
        ]);
        expect(find.text('Connected'), findsOneWidget);
        expect(find.textContaining('Wireless connection failed'), findsNothing);
      },
    );
  }

  testWidgets('a reopened pairing dialog can reuse a previous pairing port', (
    tester,
  ) async {
    await open(tester, [pairing]);
    await pair(tester);
    expect(find.text('Ready to pair'), findsNothing);
    adb.services = [];
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    adb.services = [pairing];
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    expect(find.text('Ready to pair'), findsOneWidget);
  });

  testWidgets('ambiguous new ports invalidate a previously seen TLS port', (
    tester,
  ) async {
    await open(tester, [pairing, tls]);
    adb.afterPairing = [
      _service('-tls-connect', '44001'),
      _service('-tls-connect', '44002'),
    ];
    await pair(tester);
    expect(adb.operations, ['pair $_ip:33000 012345']);
    expect(find.text('Connected'), findsNothing);
  });

  testWidgets(
    'a later connection advertisement completes pairing automatically',
    (tester) async {
      await open(tester, [pairing]);
      adb.afterPairing = [];
      await pair(tester);
      expect(find.text('Paired'), findsOneWidget);

      adb.services = [tls];
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      expect(find.text('Paired'), findsNothing);
      expect(adb.operations, ['pair $_ip:33000 012345', 'connect $_ip:44000']);
      expect(find.text('Connected'), findsOneWidget);
      expect(find.text(_ip), findsOneWidget);
    },
  );

  testWidgets('a timeout prompts Wi-Fi recovery and a scan uses fresh ports', (
    tester,
  ) async {
    await open(tester, [pairing, tls]);
    adb.timeout = true;
    await pair(tester);
    final hint = find.textContaining('Turn Wi-Fi off and back on');
    expect(hint, findsOneWidget);
    adb.services = [];
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    expect(find.text('Paired'), findsNothing);
    expect(find.text(_ip), findsNothing);
    adb.timeout = false;
    adb.services = [
      _service('-tls-pairing', '33001'),
      _service('-tls-connect', '44001'),
    ];
    await tap(tester, 'Scan again');
    expect(hint, findsNothing);
    await pair(tester);
    expect(adb.operations, [
      'pair $_ip:33000 012345',
      'pair $_ip:33001 012345',
      'connect $_ip:44001',
    ]);
  });

  testWidgets('Scan again waits for periodic discovery before scanning', (
    tester,
  ) async {
    final discovery = await queueScanDuringDiscovery(tester);
    adb.scannedIps = [_ip];
    discovery.complete();
    await tester.pumpAndSettle();
    expect(adb.operations, ['scan 5555']);
    expect(find.text('Scan again'), findsOneWidget);
    expect(find.text(_ip), findsOneWidget);
    expect(find.text('Available'), findsOneWidget);
  });

  testWidgets('leaving the screen cancels a queued scan', (tester) async {
    final discovery = await queueScanDuringDiscovery(tester);
    await tester.pumpWidget(const SizedBox.shrink());
    discovery.complete();
    await tester.pumpAndSettle();
    expect(adb.operations, isEmpty);
  });

  testWidgets('empty discovery still allows a manual connection', (
    tester,
  ) async {
    await open(tester, []);
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    expect(adb.operations, isEmpty);
    await tap(tester, 'Scan again');
    expect(adb.operations, ['scan 5555']);
    await tap(tester, 'Enter manually');
    expect(find.byType(TextField), findsNWidgets(4));
    await tester.enterText(find.widgetWithText(TextField, 'IP Address'), _ip);
    await tester.enterText(
      find.widgetWithText(TextField, 'Connection Port'),
      '5555',
    );
    await tap(tester, 'Connect');
    expect(adb.operations, ['scan 5555', 'connect $_ip:5555']);
    expect(find.text('Connected'), findsOneWidget);
  });

  testWidgets('manual setup explains both ports and supports pairing only', (
    tester,
  ) async {
    await open(tester, []);
    await tap(tester, 'Enter manually');
    final dialog = find.byType(AlertDialog);
    for (final hint in [
      'Leave Pairing Port and Pairing Code blank',
      'Pair device with pairing code',
      'number after the colon is the pairing port',
      'main Wireless debugging screen',
      'Use 5555',
      'Pair using USB',
      'pair now and connect later',
    ]) {
      expect(
        find.descendant(of: dialog, matching: find.textContaining(hint)),
        findsOneWidget,
      );
    }

    await tester.enterText(find.widgetWithText(TextField, 'IP Address'), _ip);
    await tap(tester, 'Connect');
    expect(
      find.text('Enter the connection port to reconnect.'),
      findsOneWidget,
    );
    expect(adb.operations, isEmpty);

    await tester.enterText(
      find.widgetWithText(TextField, 'Pairing Port'),
      '33000',
    );
    await tester.enterText(
      find.widgetWithText(TextField, 'Pairing Code'),
      '012345',
    );
    await tester.pumpAndSettle();
    expect(find.text('Pair only'), findsOneWidget);
    final port = find.widgetWithText(TextField, 'Connection Port');
    await tester.enterText(port, '44000');
    await tester.pumpAndSettle();
    expect(find.text('Connect'), findsOneWidget);
    await tester.enterText(port, '');
    await tester.pumpAndSettle();
    await tap(tester, 'Pair only');
    expect(adb.operations, ['pair $_ip:33000 012345']);
    expect(find.text('Paired'), findsOneWidget);
    expect(
      find.textContaining('main Wireless debugging screen'),
      findsOneWidget,
    );
  });
}
