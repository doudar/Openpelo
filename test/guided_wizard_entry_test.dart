import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:openpelo/models/app_model.dart';
import 'package:openpelo/models/device_model.dart';
import 'package:openpelo/providers/app_provider.dart';
import 'package:openpelo/screens/app_entry_gate.dart';
import 'package:openpelo/screens/home_screen.dart';
import 'package:openpelo/services/adb_service.dart';
import 'package:openpelo/services/config_service.dart';
import 'package:openpelo/theme/app_theme.dart';

class _NoOpAdb extends AdbService {
  _NoOpAdb({this.initGate}) : super(onLog: (_, _) {});

  final Completer<void>? initGate;

  @override
  Future<void> init() async {
    if (initGate != null) await initGate!.future;
  }

  @override
  Future<List<DeviceModel>> getConnectedDevices() async => const [];
}

class _EmptyConfig extends ConfigService {
  @override
  Future<Map<String, AppModel>> loadApps() async => const {};
}

class _StubProvider extends AppProvider {
  _StubProvider({super.adbService}) : super(configService: _EmptyConfig());

  @override
  Future<void> checkForUpdates() async {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const prefsChannel = MethodChannel('plugins.flutter.io/shared_preferences');

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(prefsChannel, null);
  });

  testWidgets(
    'AppEntryGate opens Welcome Choice without waiting for ADB setup and restores MCP',
    (tester) async {
      tester.view.physicalSize = const Size(1100, 820);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      SharedPreferences.setMockInitialValues({});
      final initGate = Completer<void>();
      final provider = _StubProvider(adbService: _NoOpAdb(initGate: initGate))
        ..init();

      var mcpRestored = 0;
      await tester.pumpWidget(
        ChangeNotifierProvider<AppProvider>.value(
          value: provider,
          child: MaterialApp(
            theme: AppTheme.light,
            home: AppEntryGate(
              isDesktopOverride: true,
              onRestoreMcp: (context, app) async {
                mcpRestored++;
              },
            ),
          ),
        ),
      );

      expect(mcpRestored, 1);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      // ADB setup is still running, but the app is already usable.
      expect(initGate.isCompleted, isFalse);
      expect(provider.isStartupReady, isTrue);
      expect(provider.launchWizardOpen, isTrue);
      expect(find.text('Welcome to OpenPelo'), findsOneWidget);
      expect(find.text('Start Guided Peloton Setup'), findsOneWidget);
      expect(find.text('Manage Bike Myself'), findsOneWidget);
      initGate.complete();
      await tester.pump();

      // Clicking Start Guided Peloton Setup immediately persists has_seen_guided_wizard = true
      // while keeping launchWizardOpen = true so the wizard stays open!
      await tester.tap(find.text('Start Guided Peloton Setup'));
      await tester.pumpAndSettle();

      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool(AppProvider.hasSeenGuidedWizardPrefKey), isTrue);
      expect(provider.launchWizardOpen, isTrue);
      expect(
        find.text('Step 1: Enable USB Debugging on Your Peloton'),
        findsOneWidget,
      );

      // Exiting returns cleanly to HomeScreen
      await tester.tap(find.text('Exit to Main Screen'));
      await tester.pumpAndSettle();
      expect(provider.launchWizardOpen, isFalse);
      expect(find.byType(HomeScreen), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
      provider.dispose();
    },
  );

  testWidgets(
    'SharedPreferences failure falls back safely to HomeScreen without hanging',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final failingAdb = _FailingInitAdb();
      final provider = _StubProvider(adbService: failingAdb)..init();

      await tester.pumpWidget(
        ChangeNotifierProvider<AppProvider>.value(
          value: provider,
          child: MaterialApp(
            theme: AppTheme.light,
            home: AppEntryGate(
              isDesktopOverride: true,
              onRestoreMcp: (_, _) async {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(provider.isStartupReady, isTrue);
      expect(provider.launchWizardOpen, isFalse);
      expect(find.byType(HomeScreen), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
      provider.dispose();
    },
  );

  testWidgets(
    'Android This device mode skips launch wizard and hides Guided Setup buttons',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final provider = _StubProvider(adbService: _NoOpAdb())
        ..isStartupReady = true
        ..localDevice = DeviceModel(
          serial: 'local',
          status: 'device',
          transport: 'local',
          name: 'Peloton Bike+',
          manufacturer: 'Peloton',
          apiLevel: 30,
        );
      provider.setLocalTarget(true, remember: false);
      addTearDown(provider.dispose);

      await tester.pumpWidget(
        ChangeNotifierProvider<AppProvider>.value(
          value: provider,
          child: MaterialApp(
            theme: AppTheme.light,
            home: AppEntryGate(
              isDesktopOverride: false,
              onRestoreMcp: (_, _) async {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(provider.usingLocalDevice, isTrue);
      expect(provider.launchWizardOpen, isFalse);
      expect(find.byType(HomeScreen), findsOneWidget);
      expect(find.text('Guided Setup'), findsNothing);
      expect(find.byTooltip('Open Guided Peloton Setup'), findsNothing);
    },
  );

  testWidgets(
    'Manual re-entry from HomeScreen skips Welcome Choice and routes to Step 1 when disconnected or Step 3 when connected',
    (tester) async {
      tester.view.physicalSize = const Size(1100, 820);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      SharedPreferences.setMockInitialValues({
        AppProvider.hasSeenGuidedWizardPrefKey: true,
      });
      final provider = _StubProvider(adbService: _NoOpAdb())
        ..isStartupReady = true;
      addTearDown(provider.dispose);

      await tester.pumpWidget(
        ChangeNotifierProvider<AppProvider>.value(
          value: provider,
          child: MaterialApp(
            theme: AppTheme.light,
            home: AppEntryGate(
              isDesktopOverride: true,
              onRestoreMcp: (_, _) async {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 1. Disconnected -> opens Step 1 directly (skipping Welcome Choice)
      await tester.tap(find.byTooltip('Open Guided Peloton Setup'));
      await tester.pumpAndSettle();
      expect(find.text('Start Guided Peloton Setup'), findsNothing);
      expect(
        find.text('Step 1: Enable USB Debugging on Your Peloton'),
        findsOneWidget,
      );
      // The exit label must stand out from the app bar.
      final exit = tester.element(find.text('Exit to Main Screen'));
      expect(
        DefaultTextStyle.of(exit).style.color,
        isNot(Theme.of(exit).appBarTheme.backgroundColor),
      );
      await tester.tap(find.text('Exit to Main Screen'));
      await tester.pumpAndSettle();

      // 2. Connected -> smart re-entry jumps directly to Step 3 while Steps 1 & 2 remain clickable
      final bike = DeviceModel(
        serial: 'BIKE_SERIAL',
        status: 'device',
        transport: 'usb',
        name: 'Peloton Bike+',
        manufacturer: 'Peloton',
        apiLevel: 30,
        supportedAbis: const ['arm64-v8a'],
      );
      provider.devices = [bike];
      provider.selectedDevice = bike;
      provider.availableApps = {
        'Grupetto': AppModel(
          name: 'Grupetto',
          description: 'BLE metrics',
          url: 'https://example.org/grupetto.apk',
          category: 'Fitness',
          packageId: 'com.spop.poverlay',
          recommendationId: 'grupetto',
        ),
      };
      provider.notifyListeners();
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('Open Guided Peloton Setup'));
      await tester.pumpAndSettle();
      expect(find.text('Step 3: Choose Your Apps'), findsOneWidget);

      // Step 1 in top stepper remains clickable for review
      await tester.tap(find.text('Enable USB Debugging'));
      await tester.pumpAndSettle();
      expect(
        find.text('Peloton detected — Skip to Choose Apps'),
        findsOneWidget,
      );
    },
  );
}

class _FailingInitAdb extends AdbService {
  _FailingInitAdb() : super(onLog: (_, _) {});

  @override
  Future<void> init() async {
    throw StateError('Simulated startup failure');
  }
}
