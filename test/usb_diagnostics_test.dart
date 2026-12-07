import 'package:flutter_test/flutter_test.dart';
import 'package:openpelo/models/device_model.dart';
import 'package:openpelo/services/usb_diagnostics.dart';

void main() {
  final target = DeviceModel(
    serial: '192.168.1.1:5555',
    transport: 'wifi',
    status: 'device',
    hardwareSerial: 'MYTABLET',
  );

  test('parses status with USB metadata but ignores network and emulators', () {
    final entries = parseUsbAdbEntries('''
List of devices attached
MYTABLET unauthorized usb:1-2 transport_id:3
192.168.1.1:5555 device transport_id:4
adb-serial (2)._adb-tls-connect._tcp device transport_id:5
emulator-5554 device transport_id:6
''');
    expect(entries, [
      (serial: 'MYTABLET', state: 'unauthorized', hasUsbPath: true),
    ]);
  });

  test('Windows parser takes parent USB devices, not interface children', () {
    final devices = parseWindowsUsbDevices(r'''
[
  {"InstanceId":"USB\\VID_1234&PID_5678\\MyTablet","FriendlyName":"Peloton Bike"},
  {"InstanceId":"USB\\VID_1234&PID_5678&MI_01\\7&1","Manufacturer":"Peloton"},
  {"InstanceId":"USB\\VID_ABCD&PID_9876\\5&123&0&1","FriendlyName":"Android"},
  {"InstanceId":"HID\\VID_1234&PID_5678\\Other","FriendlyName":"Peloton"}
]
''');
    expect(devices, [
      (serial: 'MyTablet', isPeloton: true),
      (serial: null, isPeloton: false),
    ]);
  });

  test('verified Windows USB detection does not imply ADB available', () {
    final state = evaluateUsbDiagnostics(
      isWindows: true,
      target: null,
      adbEntries: [],
      windowsDevices: [(serial: 'MYTABLET', isPeloton: true)],
    );
    expect(state.usb, UsbDetection.confirmed);
    expect(state.adb, UsbAdbState.missing);
  });

  for (final (adbStatus, expected) in [
    ('unauthorized', UsbAdbState.unauthorized),
    ('offline', UsbAdbState.offline),
    ('device', UsbAdbState.connected),
  ]) {
    test('uses confirmed Windows USB identity when ADB says $adbStatus', () {
      final state = evaluateUsbDiagnostics(
        isWindows: true,
        target: target,
        adbEntries: [(serial: 'MYTABLET', state: adbStatus, hasUsbPath: false)],
        windowsDevices: [(serial: 'mytablet', isPeloton: false)],
      );
      expect(state.usb, UsbDetection.confirmed);
      expect(state.adb, expected);
    });
  }

  test(
    'does not infer tablet identity from another device or duplicate names',
    () {
      final state = evaluateUsbDiagnostics(
        isWindows: true,
        target: null,
        adbEntries: [(serial: 'OTHER', state: 'device', hasUsbPath: true)],
        windowsDevices: [
          (serial: 'OTHER', isPeloton: false),
          (serial: 'TABLETA', isPeloton: true),
          (serial: 'TABLETB', isPeloton: true),
        ],
      );
      expect(state.usb, UsbDetection.unconfirmed);
      expect(state.adb, UsbAdbState.unconfirmed);
    },
  );

  test('selected Wi-Fi tablet is not assumed to be on USB', () {
    final state = evaluateUsbDiagnostics(
      isWindows: false,
      target: target,
      adbEntries: parseUsbAdbEntries('192.168.1.1:5555 device transport_id:1'),
      windowsDevices: null,
    );
    expect(state.usb, UsbDetection.unavailable);
    expect(state.adb, UsbAdbState.missing);
  });

  test('USB-only ADB fallback still requires the target identity', () {
    final args = [(serial: 'MYTABLET', state: 'device', hasUsbPath: false)];
    UsbDiagnostics evaluate(String? serial) => evaluateUsbDiagnostics(
      isWindows: true,
      target: target,
      adbEntries: args,
      windowsDevices: null,
      usbOnlySerial: serial,
    );
    expect(evaluate(null).usb, UsbDetection.unavailable);
    expect(evaluate('OTHER').adb, UsbAdbState.missing);
    expect(evaluate('MYTABLET').adb, UsbAdbState.connected);
  });
}
