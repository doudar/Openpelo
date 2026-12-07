import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:openpelo/models/device_model.dart';
import 'package:openpelo/models/device_resources.dart';
import 'package:openpelo/providers/app_provider.dart';
import 'package:openpelo/services/adb_service.dart';
import 'package:openpelo/services/usb_diagnostics.dart';
import 'package:shared_preferences/shared_preferences.dart';

class DeviceListAdb extends AdbService {
  List<DeviceModel> devices = [];
  String adbListing = 'List of devices attached\n';

  @override
  Future<ProcessResult> runAdbCommand(
    List<String> args, {
    bool allowFailure = false,
    Duration? timeout,
    bool logOutput = true,
  }) async {
    if (args.join(' ') == 'devices -l') {
      return ProcessResult(0, 0, adbListing, '');
    }
    throw StateError('Unexpected ADB command: $args');
  }

  DeviceListAdb() : super(onLog: (_, _) {});
  @override
  Future<DeviceResources> getDeviceResources(String serial) async =>
      const DeviceResources();
  @override
  Future<List<DeviceModel>> getConnectedDevices() async => devices;
  @override
  Future<bool> isExpectedDevice(String serial, String identityKey) async =>
      devices.any((d) => d.serial == serial && d.identityKey == identityKey);
}

DeviceModel device(String manufacturer, String id, String endpoint) =>
    DeviceModel(
      serial: endpoint,
      status: 'device',
      transport: 'wifi',
      ip: endpoint.split(':').first,
      port: endpoint.split(':').last,
      name: '$manufacturer tablet',
      manufacturer: manufacturer,
      hardwareSerial: id,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'Peloton sorts first without replacing a manually selected other device',
    () async {
      SharedPreferences.setMockInitialValues({});
      final adb = DeviceListAdb();
      final provider = AppProvider(adbService: adb);
      addTearDown(provider.dispose);
      final kindle = device('Amazon', 'kindle', '192.168.1.10:5555');
      final bike = device(
        'Peloton Interactive LLC',
        'bike',
        '192.168.1.20:5555',
      );
      adb.devices = [kindle];
      await provider.refresh();
      provider.selectDevice(kindle);
      adb.devices = [kindle, bike];
      await provider.refresh();
      expect(provider.devices, [bike, kindle]);
      expect(provider.selectedDevice, kindle);
    },
  );

  test(
    'reassigned endpoint cannot silently change the selected device',
    () async {
      SharedPreferences.setMockInitialValues({});
      final adb = DeviceListAdb();
      final provider = AppProvider(adbService: adb);
      addTearDown(provider.dispose);
      final bike = device(
        'Peloton Interactive LLC',
        'bike',
        '192.168.1.20:5555',
      );
      adb.devices = [bike];
      await provider.refresh();
      expect(provider.selectedDevice, bike);
      final other = device('Amazon', 'kindle', bike.serial);
      adb.devices = [other];
      await provider.refresh();
      expect(provider.selectedDevice, isNull);
      expect(provider.devices, [other]);
      final recovered = device(
        'Peloton Interactive LLC',
        'bike',
        '192.168.1.30:5555',
      );
      adb.devices = [other, recovered];
      await provider.refresh();
      expect(provider.selectedDevice, recovered);
    },
  );
  test(
    'USB Help keeps the Peloton identity while USB is unauthorized or offline',
    () async {
      SharedPreferences.setMockInitialValues({});
      final adb = DeviceListAdb();
      final provider = AppProvider(adbService: adb);
      addTearDown(provider.dispose);
      final bike = DeviceModel(
        serial: 'bike',
        status: 'device',
        transport: 'usb',
        name: 'Peloton tablet',
        manufacturer: 'Peloton Interactive LLC',
      );
      adb.devices = [bike];
      await provider.refresh();
      expect(provider.selectedDevice, bike);

      adb.devices = [];
      await provider.refresh();
      expect(provider.selectedDevice, isNull);
      adb.adbListing =
          'List of devices attached\n'
          'bike unauthorized usb:1-2 transport_id:3\n'
          'phone device usb:1-3 transport_id:4\n';
      final awaitingApproval = await provider.inspectUsbConnection();
      expect(awaitingApproval.targetName, bike.name);
      expect(awaitingApproval.usb, UsbDetection.confirmed);
      expect(awaitingApproval.adb, UsbAdbState.unauthorized);

      // The home screen may automatically pick another Android device while
      // the Peloton is not in its list of authorized devices.
      final phone = device('Android', 'phone', '192.168.1.10:5555');
      adb.devices = [phone];
      await provider.refresh();
      expect(provider.selectedDevice, phone);
      adb.adbListing =
          'List of devices attached\n'
          'bike offline usb:1-2 transport_id:3\n';
      final offline = await provider.inspectUsbConnection();
      expect(offline.targetName, bike.name);
      expect(offline.usb, UsbDetection.confirmed);
      expect(offline.adb, UsbAdbState.offline);

      // A remembered identity, Wi-Fi endpoint or unrelated phone does not
      // independently keep any physical USB check green.
      adb.adbListing =
          'List of devices attached\n'
          '192.168.1.20:5555 device transport_id:3\n'
          'phone device usb:1-3 transport_id:4\n';
      final unrelated = await provider.inspectUsbConnection();
      expect(unrelated.targetName, bike.name);
      expect(unrelated.usb, isNot(UsbDetection.confirmed));
      expect(unrelated.adb, UsbAdbState.unconfirmed);
    },
  );

  test(
    'USB Help honors an explicit target over the remembered Peloton',
    () async {
      SharedPreferences.setMockInitialValues({});
      final adb = DeviceListAdb();
      final provider = AppProvider(adbService: adb);
      addTearDown(provider.dispose);
      final bike = device(
        'Peloton Interactive LLC',
        'bike',
        '192.168.1.20:5555',
      );
      final phone = device('Android', 'phone', '192.168.1.10:5555');
      adb.devices = [bike, phone];
      await provider.refresh();
      expect(provider.selectedDevice, bike);
      provider.selectDevice(phone);
      adb.devices = [];
      await provider.refresh();
      adb.adbListing =
          'List of devices attached\n'
          'bike device usb:1-2 transport_id:3\n'
          'phone unauthorized usb:1-3 transport_id:4\n';
      final diagnostic = await provider.inspectUsbConnection();
      expect(diagnostic.targetName, phone.name);
      expect(diagnostic.adb, UsbAdbState.unauthorized);
    },
  );
}
