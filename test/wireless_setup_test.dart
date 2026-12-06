import 'package:flutter_test/flutter_test.dart';
import 'package:openpelo/models/device_model.dart';
import 'package:openpelo/providers/app_provider.dart';
import 'package:openpelo/services/adb_service.dart';

class _SetupAdb extends AdbService {
  _SetupAdb() : super(onLog: (_, _) {});

  final operations = <String>[];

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
  Future<List<DeviceModel>> getConnectedDevices() async => [];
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

  test(
    'USB handoff reads the IP before restarting the target daemon',
    () async {
      expect(await provider.enableWirelessViaUsb('usb-1'), '192.0.2.1');
      expect(adb.operations, [
        'address usb-1',
        'tcpip usb-1',
        'connect 192.0.2.1:5555',
      ]);
    },
  );
}
