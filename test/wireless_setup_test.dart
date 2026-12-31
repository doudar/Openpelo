import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:openpelo/models/device_model.dart';
import 'package:openpelo/models/device_resources.dart';
import 'package:openpelo/providers/app_provider.dart';
import 'package:openpelo/services/adb_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _SetupAdb extends AdbService {
  _SetupAdb() : super(onLog: (_, _) {});

  final operations = <String>[];
  List<DeviceModel> detected = [];
  Object? wirelessError;

  @override
  Future<void> pairDevice(String ip, String port, String code) async {
    operations.add('pair $ip:$port');
    if (wirelessError case final error?) throw error;
  }

  @override
  Future<String?> getDeviceIp(String serial) async {
    operations.add('address $serial');
    return '192.0.2.1';
  }

  @override
  Future<void> connectTcpIp(String serial) async {
    operations.add('tcpip $serial');
  }

  @override
  Future<void> connectWifi(String ip, {String port = '5555'}) async {
    operations.add('connect $ip:$port');
    if (wirelessError case final error?) throw error;
  }

  @override
  Future<List<DeviceModel>> getConnectedDevices() async => detected;

  @override
  Future<bool> isExpectedDevice(String serial, String identityKey) async =>
      detected.any((d) => d.serial == serial && d.identityKey == identityKey);

  @override
  Future<DeviceResources> getDeviceResources(String serial) async =>
      const DeviceResources();
}

void main() {
  late _SetupAdb adb;
  late AppProvider provider;
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    adb = _SetupAdb();
    provider = AppProvider(adbService: adb);
  });
  tearDown(() => provider.dispose());

  test('pair before the target shows its connection port', () async {
    var paired = false;
    final message = await provider.connectWireless(
      '192.0.2.1',
      '33000',
      '012345',
      '',
      onPaired: () => paired = true,
    );
    expect(paired, isTrue);
    expect(message, contains('Paired'));
    expect(adb.operations, ['pair 192.0.2.1:33000']);
  });

  test(
    'pairing protocol fault shows Wi-Fi recovery and logs ADB details',
    () async {
      const fault =
          "error: protocol fault (couldn't read status message): No error";
      adb.wirelessError = AdbCommandException([
        'pair',
        '192.0.2.1:33000',
        '<redacted>',
      ], ProcessResult(1, 1, '', fault));
      final message = await provider.connectWireless(
        '192.0.2.1',
        '33000',
        '012345',
        '44000',
      );
      expect(message, startsWith('Wireless connection failed'));
      expect(message, contains('Turn Wi-Fi off and back on'));
      expect(message, contains('Peloton'));
      expect(message, contains('new code'));
      expect(message, isNot(contains('012345')));
      expect(adb.operations, ['pair 192.0.2.1:33000']);
      final log = provider.logs.map((entry) => entry.message).join('\n');
      expect(log, contains(fault));
      expect(log, isNot(contains('012345')));
      expect(provider.isBusy, isFalse);
    },
  );

  test('connection timeouts suggest restarting Wi-Fi', () async {
    for (final error in [
      TimeoutException('no reply'),
      for (final output in ['Connection timed out', 'cannot connect (10060)'])
        AdbCommandException([
          'connect',
          '192.0.2.1:44000',
        ], ProcessResult(1, 0, output, '')),
    ]) {
      adb.wirelessError = error;
      final message = await provider.connectWireless(
        '192.0.2.1',
        '',
        '',
        '44000',
      );
      expect(message, contains('Turn Wi-Fi off and back on'));
    }
  });

  test('explicit pairing errors retain the original explanation', () async {
    adb.wirelessError = AdbCommandException([
      'pair',
      '192.0.2.1:33000',
      '<redacted>',
    ], ProcessResult(1, 1, '', 'Incorrect pairing code'));
    final message = await provider.connectWireless(
      '192.0.2.1',
      '33000',
      '012345',
      '',
    );
    expect(message, contains('Incorrect pairing code'));
    expect(message, isNot(contains('Turn Wi-Fi')));
  });

  test('partial pairing fields and invalid ports do not start ADB', () async {
    for (final fields in [
      ('33000', '', '5555'),
      ('', '012345', '5555'),
      ('33000', '12345', '5555'),
      ('', '', '65536'),
    ]) {
      final result = await provider.connectWireless(
        '192.0.2.1',
        fields.$1,
        fields.$2,
        fields.$3,
      );
      expect(result, contains('failed'));
    }
    expect(adb.operations, isEmpty);
  });

  final usb = DeviceModel(
    serial: 'usb-1',
    transport: 'usb',
    status: 'device',
    manufacturer: 'Peloton',
    hardwareSerial: 'tablet-1',
  );
  DeviceModel wifi(
    String hardwareSerial, {
    String ip = '192.0.2.1',
    String port = '5555',
    String status = 'device',
  }) => DeviceModel(
    serial: '$ip:$port',
    transport: 'wifi',
    ip: ip,
    port: port,
    status: status,
    manufacturer: 'Peloton',
    hardwareSerial: hardwareSerial,
  );

  const endpoint = '192.0.2.1:5555';
  Future<String> connect(WidgetTester tester) async {
    final result = provider.connectWireless('192.0.2.1', '', '', '5555');
    await tester.pump();
    await tester.pump(const Duration(seconds: 4));
    return result;
  }

  void expectUnauthorized(String message) {
    expect(message, startsWith('Wireless connection failed'));
    expect(message, contains(endpoint));
    expect(message.toLowerCase(), contains('unauthorized'));
    expect(message, contains('Allow USB debugging'));
    expect(message, contains('Developer options'));
  }

  testWidgets('an unauthorized target is unavailable until approved', (
    tester,
  ) async {
    final blocked = wifi('tablet-1', status: 'unauthorized');
    adb.detected = [blocked];
    expectUnauthorized(await connect(tester));
    expect(provider.devices, isEmpty);
    expect(provider.selectedDevice, isNull);
    expect(provider.unavailableWirelessDevices, [blocked]);

    final approved = wifi('tablet-1');
    adb.detected = [approved];
    expect(await connect(tester), 'Connected to $endpoint.');
    expect(provider.devices, [approved]);
    expect(provider.selectedDevice, approved);
    expect(provider.unavailableWirelessDevices, isEmpty);
  });

  testWidgets('ADB authentication failure explains how to approve the PC', (
    tester,
  ) async {
    adb.wirelessError = AdbCommandException([
      'connect',
      endpoint,
    ], ProcessResult(1, 0, 'failed to authenticate to $endpoint', ''));
    expectUnauthorized(await connect(tester));
    expect(provider.devices, isEmpty);
    expect(provider.selectedDevice, isNull);
  });

  for (final state in ['offline', 'missing']) {
    testWidgets('other online endpoints cannot confirm the $state target', (
      tester,
    ) async {
      final otherPort = wifi('tablet-1', port: '44000');
      final otherIp = wifi('tablet-2', ip: '192.0.2.2');
      final unavailable = [
        if (state == 'offline') wifi('tablet-1', status: 'offline'),
      ];
      adb.detected = [...unavailable, otherPort, otherIp];
      final result = await connect(tester);
      expect(result, startsWith('Wireless connection failed'));
      expect(result, contains(endpoint));
      expect(provider.devices, unorderedEquals([otherPort, otherIp]));
      expect(provider.selectedDevice, anyOf(otherPort, otherIp));
      expect(provider.unavailableWirelessDevices, unavailable);
    });
  }

  testWidgets('USB handoff reads the IP before restarting the target daemon', (
    tester,
  ) async {
    provider.devices = [usb];
    adb.detected = [usb, wifi('tablet-1')];
    final setup = provider.enableWirelessViaUsb('usb-1');
    await tester.pump();
    await tester.pump(const Duration(seconds: 4));
    expect(await setup, '192.0.2.1');
    expect(adb.operations, [
      'address usb-1',
      'tcpip usb-1',
      'connect 192.0.2.1:5555',
    ]);
  });

  for (final (reason, detected) in [
    ('no devices', <DeviceModel>[]),
    ('only USB', [usb]),
    ('another tablet at the same address', [wifi('tablet-2')]),
  ]) {
    testWidgets('USB handoff keeps the cable connected with $reason', (
      tester,
    ) async {
      provider.devices = [usb, wifi('tablet-1')];
      adb.detected = detected;
      final setup = provider.enableWirelessViaUsb('usb-1');
      await tester.pump();
      await tester.pump(const Duration(seconds: 4));
      expect(await setup, isNull);
      expect(
        provider.logs.any((log) => log.message.contains('unplug')),
        isFalse,
      );
    });
  }
}
