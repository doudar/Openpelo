import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:openpelo/models/device_model.dart';
import 'package:openpelo/providers/app_provider.dart';
import 'package:openpelo/services/adb_service.dart';
import 'package:openpelo/services/usb_diagnostics.dart';
import 'package:openpelo/theme/app_theme.dart';
import 'package:openpelo/widgets/wizard/wizard_step_connect_peloton.dart';

class _RecordingAdb extends AdbService {
  _RecordingAdb() : super(onLog: (_, _) {});

  final commands = <List<String>>[];
  String devicesOutput = 'List of devices attached\n';
  int usbConnectCalls = 0;

  @override
  Future<ProcessResult> runAdbCommand(
    List<String> args, {
    Duration? timeout,
    bool allowFailure = false,
    bool logOutput = true,
  }) async {
    commands.add(args);
    if (args.length >= 2 && args[0] == 'devices' && args[1] == '-l') {
      return ProcessResult(1, 0, devicesOutput, '');
    }
    if (args.contains('-d')) {
      throw StateError('adb -d must never be called on Android Host Mode');
    }
    return ProcessResult(1, 0, '', '');
  }

  @override
  Future<void> connectUsb() async {
    usbConnectCalls++;
  }

  @override
  Future<List<DeviceModel>> getConnectedDevices() async => [
    DeviceModel(
      serial: 'OTG_BIKE',
      status: 'device',
      transport: 'usb',
      name: 'Peloton Bike+',
      manufacturer: 'Peloton',
      apiLevel: 30,
      supportedAbis: const ['arm64-v8a'],
    ),
  ];
}

class _Step2DesktopProvider extends AppProvider {
  _Step2DesktopProvider(this.diagnostics);

  UsbDiagnostics diagnostics;
  int inspectCalls = 0;

  @override
  Future<UsbDiagnostics> inspectWizardUsbConnection() async {
    inspectCalls++;
    return diagnostics;
  }
}

class _PendingCheckProvider extends AppProvider {
  _PendingCheckProvider() : super(adbService: _RecordingAdb());

  final checks = <Completer<UsbDiagnostics>>[];

  @override
  Future<UsbDiagnostics> inspectWizardUsbConnection() {
    checks.add(Completer());
    return checks.last.future;
  }
}

void main() {
  test(
    'unauthorized single physical USB device on macOS/Linux reports confirmed USB + unauthorized ADB',
    () {
      final entries = parseUsbAdbEntries('''
List of devices attached
PLTN12345 unauthorized usb:1-2 transport_id:4
''');
      final result = evaluateUsbDiagnostics(
        isWindows: false,
        target: null,
        adbEntries: entries,
        windowsDevices: null,
        matchSinglePhysicalUsb: true,
      );
      expect(result.usb, UsbDetection.confirmed);
      expect(result.adb, UsbAdbState.unauthorized);

      // Default UsbHelpDialog behavior (matchSinglePhysicalUsb: false) stays unchanged.
      final strict = evaluateUsbDiagnostics(
        isWindows: false,
        target: null,
        adbEntries: entries,
        windowsDevices: null,
      );
      expect(strict.usb, UsbDetection.unavailable);
      expect(strict.adb, UsbAdbState.unconfirmed);
    },
  );

  test(
    'auto-selected non-Peloton USB tablet turns all 3 wizard USB diagnostics stages green',
    () {
      final genericTablet = DeviceModel(
        serial: 'GENERIC_FITNESS_TAB',
        status: 'device',
        transport: 'usb',
        name: 'NordicTrack Tablet',
        manufacturer: 'iFIT',
        hardwareSerial: 'GENERIC_FITNESS_TAB',
        apiLevel: 29,
      );
      expect(genericTablet.isPeloton, isFalse);

      final entries = parseUsbAdbEntries('''
List of devices attached
GENERIC_FITNESS_TAB device usb:1-4 transport_id:8
''');
      final result = evaluateUsbDiagnostics(
        isWindows: false,
        target: genericTablet,
        adbEntries: entries,
        windowsDevices: null,
        matchSinglePhysicalUsb: true,
      );
      expect(result.usb, UsbDetection.confirmed);
      expect(result.adb, UsbAdbState.connected);
    },
  );

  testWidgets(
    'Desktop Step 2 shows Approve on the tablet for unauthorized USB and unlocks when connected',
    (tester) async {
      tester.view.physicalSize = const Size(1100, 820);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final provider = _Step2DesktopProvider(
        const UsbDiagnostics(
          UsbDetection.confirmed,
          UsbAdbState.unauthorized,
          isWindows: false,
        ),
      );
      addTearDown(provider.dispose);

      var advanced = false;
      await tester.pumpWidget(
        ChangeNotifierProvider<AppProvider>.value(
          value: provider,
          child: MaterialApp(
            theme: AppTheme.light,
            home: Scaffold(
              body: WizardStepConnectPeloton(
                isAndroidOverride: false,
                onBack: () {},
                onNext: () => advanced = true,
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      expect(provider.inspectCalls, greaterThanOrEqualTo(1));
      expect(find.textContaining('Approve on the tablet'), findsOneWidget);
      expect(find.text('Confirmed'), findsNWidgets(2));
      expect(
        tester
            .widget<FilledButton>(
              find.widgetWithText(FilledButton, 'Continue to Choose Apps'),
            )
            .onPressed,
        isNull,
      );

      // Now simulate user tapping Allow on the non-Peloton tablet
      final nonPeloton = DeviceModel(
        serial: 'GENERIC_FITNESS_TAB',
        status: 'device',
        transport: 'usb',
        name: 'Generic Fitness Tablet',
        manufacturer: 'Generic',
        apiLevel: 30,
      );
      provider.diagnostics = const UsbDiagnostics(
        UsbDetection.confirmed,
        UsbAdbState.connected,
        isWindows: false,
      );
      provider.devices = [nonPeloton];
      provider.selectedDevice = nonPeloton;
      provider.notifyListeners();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      expect(find.text('Confirmed'), findsNWidgets(3));
      final continueBtn = find.widgetWithText(
        FilledButton,
        'Continue to Choose Apps',
      );
      expect(tester.widget<FilledButton>(continueBtn).onPressed, isNotNull);
      await tester.tap(continueBtn);
      await tester.pump();
      expect(advanced, isTrue);
    },
  );

  testWidgets(
    'Android Host Mode Step 2 renders OTG Connect USB checklist without calling adb -d',
    (tester) async {
      tester.view.physicalSize = const Size(1100, 820);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final adb = _RecordingAdb();
      final provider = AppProvider(adbService: adb);
      addTearDown(provider.dispose);

      await tester.pumpWidget(
        ChangeNotifierProvider<AppProvider>.value(
          value: provider,
          child: MaterialApp(
            theme: AppTheme.light,
            home: Scaffold(
              body: WizardStepConnectPeloton(
                isAndroidOverride: true,
                onBack: () {},
                onNext: () {},
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.text('1. Connect OTG data cable'), findsOneWidget);
      expect(find.text('2. Grant USB access on phone'), findsOneWidget);
      expect(find.text('Connect USB'), findsOneWidget);
      expect(adb.commands.any((cmd) => cmd.contains('-d')), isFalse);

      await tester.tap(find.text('Connect USB'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      expect(adb.usbConnectCalls, 1);
      expect(adb.commands.any((cmd) => cmd.contains('-d')), isFalse);
      expect(provider.selectedDevice?.serial, 'OTG_BIKE');
      expect(find.text('Confirmed'), findsNWidgets(3));
    },
  );

  testWidgets('a single unselected replacement tablet can be chosen', (
    tester,
  ) async {
    final provider = _Step2DesktopProvider(
      const UsbDiagnostics(
        UsbDetection.confirmed,
        UsbAdbState.connected,
        isWindows: false,
      ),
    );
    addTearDown(provider.dispose);
    provider.devices = [
      DeviceModel(
        serial: 'BIKE_B',
        status: 'device',
        transport: 'usb',
        name: 'Peloton B',
        manufacturer: 'Peloton',
      ),
    ];
    await tester.pumpWidget(
      ChangeNotifierProvider<AppProvider>.value(
        value: provider,
        child: MaterialApp(
          theme: AppTheme.light,
          home: Scaffold(
            body: WizardStepConnectPeloton(
              isAndroidOverride: false,
              onBack: () {},
              onNext: () {},
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    final dropdown = find.byType(DropdownButtonFormField<String>);
    expect(dropdown, findsOneWidget);
    await tester.tap(dropdown);
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('Peloton B').last);
    await tester.pumpAndSettle();
    expect(provider.selectedDevice?.serial, 'BIKE_B');
  });

  Future<void> showStep2(WidgetTester tester, AppProvider provider) =>
      tester.pumpWidget(
        ChangeNotifierProvider<AppProvider>.value(
          value: provider,
          child: MaterialApp(
            theme: AppTheme.light,
            home: Scaffold(
              body: WizardStepConnectPeloton(
                isAndroidOverride: false,
                onBack: () {},
                onNext: () {},
              ),
            ),
          ),
        ),
      );

  testWidgets('a failed ADB check is not blamed on the tablet', (tester) async {
    final provider = _Step2DesktopProvider(
      const UsbDiagnostics(
        UsbDetection.unavailable,
        UsbAdbState.unavailable,
        isWindows: false,
      ),
    );
    addTearDown(provider.dispose);
    await showStep2(tester, provider);
    await tester.pump();
    expect(find.textContaining('Could not check ADB'), findsOneWidget);
    expect(find.textContaining('Ensure USB debugging is ON'), findsNothing);
    expect(find.textContaining('Could not check the USB'), findsOneWidget);
    expect(find.textContaining('Waiting for tablet over USB'), findsNothing);
  });

  testWidgets('a check from before an unplug is dropped', (tester) async {
    final provider = _PendingCheckProvider();
    addTearDown(provider.dispose);
    final bike = DeviceModel(
      serial: 'BIKE',
      status: 'device',
      transport: 'usb',
      name: 'Peloton',
      manufacturer: 'Peloton',
    );
    provider.devices = [bike];
    provider.selectedDevice = bike;
    await showStep2(tester, provider);
    await tester.pump();
    provider.devices = [];
    provider.selectedDevice = null;
    provider.notifyListeners();
    await tester.pump();
    provider.checks.first.complete(
      const UsbDiagnostics(
        UsbDetection.confirmed,
        UsbAdbState.connected,
        isWindows: false,
      ),
    );
    await tester.pump();
    await tester.pump();
    expect(find.text('Connected and ready.'), findsNothing);
    expect(provider.checks, hasLength(2));
  });
}
