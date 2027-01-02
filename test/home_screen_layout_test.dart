import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:openpelo/models/device_model.dart';
import 'package:openpelo/models/device_resources.dart';
import 'package:openpelo/models/app_model.dart';
import 'package:openpelo/providers/app_provider.dart';
import 'package:openpelo/screens/home_screen.dart';
import 'package:openpelo/services/desktop_update.dart';
import 'package:openpelo/services/sunshine_install.dart';
import 'package:openpelo/services/usb_diagnostics.dart';
import 'package:openpelo/theme/app_theme.dart';
import 'package:openpelo/widgets/log_panel.dart';
import 'package:openpelo/widgets/app_list_widget.dart';

class _UpdateProvider extends AppProvider {
  @override
  DesktopPackage get updatePackage => DesktopPackage.windows;
}

class _WirelessProvider extends AppProvider {
  @override
  Future<List<Map<String, String>>> discoverWirelessServices() async => const [
    {
      'name': 'adb-BikePlus-7F3A',
      'ip': '192.0.2.11',
      'port': '37123',
      'type': '_adb-tls-pairing._tcp',
    },
    {
      'name': 'adb-BikePlus-7F3A',
      'ip': '192.0.2.11',
      'port': '39123',
      'type': '_adb-tls-connect._tcp',
    },
  ];
}

class _UsbHelpProvider extends AppProvider {
  var checks = 0;
  UsbAdbState adb = UsbAdbState.unauthorized;

  @override
  Future<UsbDiagnostics> inspectUsbConnection() async {
    checks++;
    return UsbDiagnostics(UsbDetection.confirmed, adb, isWindows: true);
  }
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  for (final width in [390.0, 1100.0]) {
    testWidgets('game setup is available without a tablet at width $width', (
      tester,
    ) async {
      tester.view.physicalSize = Size(width, 780);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final app = AppProvider();
      addTearDown(app.dispose);
      await tester.pumpWidget(
        ChangeNotifierProvider<AppProvider>.value(
          value: app,
          child: MaterialApp(
            theme: AppTheme.light,
            home: HomeScreen(
              streamInstaller: SunshineInstall(
                operatingSystem: 'windows',
                environment: const {'ProgramFiles': r'C:\Program Files'},
                exists: (path) async => path.endsWith('ZwiftLauncher.exe'),
                run: (_, _) async => ProcessResult(1, 0, '', ''),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final action = find.text('Set up Game Streams');
      expect(find.image(const AssetImage('images/Icon.png')), findsOneWidget);
      expect(action.hitTestable(), findsOneWidget);
      await tester.tap(action);
      await tester.pumpAndSettle();
      expect(find.text('Choose your cycling apps'), findsOneWidget);
      expect(find.text('Sunshine'), findsOneWidget);
      await tester.tap(find.text('Continue'));
      await tester.pumpAndSettle();
      expect(find.text('Set up Sunshine'), findsOneWidget);
      expect(find.text('Install with WinGet'), findsOneWidget);
      await tester.tap(find.byTooltip('Close'));
      await tester.pumpAndSettle();
      expect(action.hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
  testWidgets('MCP settings explain local access and default to read only', (
    tester,
  ) async {
    final app = AppProvider();
    addTearDown(app.dispose);
    await tester.pumpWidget(
      ChangeNotifierProvider<AppProvider>.value(
        value: app,
        child: const MaterialApp(home: HomeScreen()),
      ),
    );
    await tester.pumpAndSettle();
    expect(app.mcp.running, isFalse);
    await tester.tap(find.byTooltip('Open tools menu'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('MCP server'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Claude and ChatGPT'), findsOneWidget);
    expect(find.textContaining('your Peloton'), findsOneWidget);
    expect(find.textContaining('Any app on this computer'), findsOneWidget);
    expect(
      tester.widget<SwitchListTile>(find.byType(SwitchListTile)).value,
      isFalse,
    );
    expect(find.text('Start server'), findsOneWidget);
  });

  for (final (width, api) in [(390.0, 29), (1100.0, 30)]) {
    testWidgets('USB setup and Wi-Fi options at width $width for API $api', (
      tester,
    ) async {
      tester.view.physicalSize = Size(width, 780);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final provider = _WirelessProvider();
      addTearDown(provider.dispose);
      // Avoid reusing an asset future from the previous test's fake clock.
      for (final guide in ['usb_debug_steps.json', 'wireless_adb_steps.json']) {
        rootBundle.evict(guide);
        expect(await provider.loadGuide(guide), isNotEmpty);
      }
      await tester.pumpWidget(
        ChangeNotifierProvider<AppProvider>.value(
          value: provider,
          child: MaterialApp(theme: AppTheme.light, home: const HomeScreen()),
        ),
      );
      expect(
        find.byTooltip('Open Guided Peloton Setup').hitTestable(),
        findsOneWidget,
      );
      // Only one button spells it out, whatever the width.
      expect(find.text('Guided Setup'), findsOneWidget);
      await tester.tap(find.text('Guided Setup'));
      await tester.pumpAndSettle();
      expect(
        find.text('Step 1: Enable USB Debugging on Your Peloton'),
        findsOneWidget,
      );
      await tester.tap(find.text('Exit to Main Screen'));
      await tester.pumpAndSettle();
      expect(find.byTooltip('Connect a device over Wi-Fi'), findsOneWidget);
      await tester.tap(find.text('New Wi-Fi'));
      await tester.pumpAndSettle();
      expect(find.text('Ready to pair'), findsOneWidget);
      await tester.ensureVisible(find.text('Pair using USB'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Pair using USB'));
      await tester.pumpAndSettle();
      expect(find.text('No USB Device Found'), findsOneWidget);
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Enter manually'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Enter manually'));
      await tester.pumpAndSettle();
      expect(find.byType(TextField), findsNWidgets(4));
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(find.byType(TextField), findsNothing);
      await tester.pageBack();
      await tester.pumpAndSettle();

      provider.selectedDevice = DeviceModel(
        serial: 'tablet',
        status: 'device',
        transport: 'usb',
        apiLevel: api,
      );
      await tester.tap(find.byTooltip('Open tools menu'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Enable Developer Settings'));
      await tester.pumpAndSettle();
      final tile = tester.widget<CheckboxListTile>(
        find.widgetWithText(CheckboxListTile, 'Wireless Debugging'),
      );
      expect(tile.value, api >= 30);
      expect(tile.onChanged != null, api >= 30);
      expect(tester.takeException(), isNull);
    });
  }

  for (final width in [1100.0, 390.0]) {
    testWidgets('USB Help opens from the home screen at width $width', (
      tester,
    ) async {
      tester.view.physicalSize = Size(width, 850);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final provider = _UsbHelpProvider();
      addTearDown(provider.dispose);
      await tester.pumpWidget(
        ChangeNotifierProvider<AppProvider>.value(
          value: provider,
          child: const MaterialApp(home: HomeScreen()),
        ),
      );
      final help = find.text('USB Help');
      expect(help.hitTestable(), findsOneWidget);
      await tester.tap(help);
      await tester.pumpAndSettle();
      expect(find.text('Approve on the tablet.'), findsOneWidget);
      expect(find.text('Confirmed'), findsNWidgets(2));
      expect(provider.checks, 1);

      provider.adb = UsbAdbState.connected;
      await tester.tap(find.text('Check again'));
      await tester.pumpAndSettle();
      expect(find.text('Confirmed'), findsNWidgets(3));
      expect(provider.checks, 2);
      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  }

  for (final scenario in [
    (const Size(1920, 1040), 1.0, false),
    (const Size(1536, 816), 1.25, true),
    (const Size(1280, 900), 1.0, false),
    (const Size(1100, 770), 1.0, false),
    (const Size(1000, 660), 1.0, true),
    (const Size(1000, 660), 1.5, true),
    (const Size(390, 844), 1.0, false),
  ]) {
    final (size, textScale, updateNotice) = scenario;
    testWidgets('device details and controls fit $scenario', (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final provider = updateNotice ? _UpdateProvider() : AppProvider();
      addTearDown(provider.dispose);
      final device = DeviceModel(
        serial: 'demo',
        status: 'device',
        transport: 'usb',
        name: 'Peloton Ruby',
        apiLevel: 24,
        androidVersion: '7.0',
        abi: 'arm64-v8a',
        supportedAbis: ['arm64-v8a', 'armeabi-v7a'],
      );
      provider.devices = [device];
      provider.selectedDevice = device;
      if (size.width != 1280) {
        provider.availableApps = {
          'Grupetto': AppModel(
            name: 'Grupetto',
            description: 'Bike metrics overlay',
            url: 'https://example.org/grupetto.apk',
            category: 'Fitness',
            recommendationId: 'grupetto',
          ),
        };
      }
      provider.selectedDeviceResources = const DeviceResources(
        ramTotalBytes: 4 * 1024 * 1024 * 1024,
        ramAvailableBytes: 1536 * 1024 * 1024,
        cpuMaxKhz: 2200000,
        storageTotalBytes: 24 * 1024 * 1024 * 1024,
        storageUsedBytes: 8 * 1024 * 1024 * 1024,
        storageAvailableBytes: 16 * 1024 * 1024 * 1024,
      );
      provider.statusMessage = 'Connected to Peloton Ruby';
      provider.catalogStatus =
          '22 compatible · 1 incompatible · 2 unavailable or unverified. Checked daily.';
      provider.logs = [LogEntry('[12:00:00]', 'Device connected', 'status')];
      if (updateNotice) {
        provider.currentAppVersion = '1.0.76';
        provider.latestAppVersion = '1.0.77';
      }
      await tester.pumpWidget(
        ChangeNotifierProvider<AppProvider>.value(
          value: provider,
          child: MaterialApp(
            theme: AppTheme.light,
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: TextScaler.linear(textScale)),
              child: child!,
            ),
            home: const HomeScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      if (updateNotice) {
        expect(find.text('Download update').hitTestable(), findsOneWidget);
        expect(
          find.byTooltip('View release notes').hitTestable(),
          findsOneWidget,
        );
      }
      expect(
        find.byTooltip('Buy me a coffee (opens browser)').hitTestable(),
        findsOneWidget,
      );
      expect(find.textContaining('7.0'), findsWidgets);
      expect(find.textContaining('24'), findsWidgets);
      expect(find.textContaining('arm64-v8a'), findsWidgets);
      expect(find.text('2.20 GHz'), findsOneWidget);
      expect(find.textContaining('4.0 GiB total'), findsWidgets);
      expect(find.textContaining('16.0 GiB available'), findsOneWidget);
      expect(find.text('Remote Control'), findsOneWidget);
      expect(find.text('Set up Game Streams').hitTestable(), findsOneWidget);
      expect(find.textContaining('Install selected'), findsNothing);
      expect(find.text('Install local APK'), findsOneWidget);
      if (size.width >= 900 && textScale == 1) {
        final logBounds = tester.getRect(find.byType(LogPanel));
        expect(logBounds.bottom, lessThanOrEqualTo(size.height));
        expect(logBounds.height, greaterThan(80));
        expect(
          tester.getSize(find.byType(AppListWidget)).height,
          greaterThan(100),
        );
        expect(find.text('Export').hitTestable(), findsOneWidget);
      } else {
        // Narrow windows and large text retain scrolling access to the log.
        await tester.ensureVisible(find.text('Export'));
        await tester.pumpAndSettle();
        expect(find.text('Export').hitTestable(), findsOneWidget);
      }
      expect(tester.takeException(), isNull);
    });
  }
}
