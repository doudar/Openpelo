import 'package:flutter_test/flutter_test.dart';
import 'package:openpelo/models/device_model.dart';
import 'package:openpelo/models/device_resources.dart';
import 'package:openpelo/providers/app_provider.dart';
import 'package:openpelo/services/adb_service.dart';

class _SetupAdb extends AdbService {
  _SetupAdb() : super(onLog: (_, _) {});

  final operations = <String>[];
  List<DeviceModel> detected = [];

  @override
  Future<void> pairDevice(String ip, String port, String code) async {
    operations.add('pair $ip:$port');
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
  }

  @override
  Future<List<DeviceModel>> getConnectedDevices() async => detected;

  @override
  Future<DeviceResources> getDeviceResources(String serial) async =>
      const DeviceResources();
}

void main() {
  late _SetupAdb adb;
  late AppProvider provider;
  setUp(() {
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
  DeviceModel wifi(String hardwareSerial) => DeviceModel(
    serial: '192.0.2.1:5555',
    transport: 'wifi',
    ip: '192.0.2.1',
    port: '5555',
    status: 'device',
    manufacturer: 'Peloton',
    hardwareSerial: hardwareSerial,
  );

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
