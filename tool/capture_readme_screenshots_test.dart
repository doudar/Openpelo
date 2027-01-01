// Render the production widgets with sample data; never initialize ADB.
// Run manually: flutter test tool/capture_readme_screenshots_test.dart
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openpelo/screens/home_screen.dart';
import 'package:openpelo/theme/app_theme.dart';
import 'package:openpelo/models/device_file_model.dart';
import 'package:openpelo/models/device_model.dart';
import 'package:openpelo/models/device_resources.dart';
import 'package:openpelo/models/apk_metadata.dart';
import 'package:openpelo/models/app_model.dart';
import 'package:openpelo/models/installed_app_model.dart';
import 'package:openpelo/providers/app_provider.dart';
import 'package:openpelo/services/config_service.dart';
import 'package:openpelo/services/device_report.dart';
import 'package:openpelo/services/moonlight_shortcuts.dart';
import 'package:openpelo/services/sunshine_install.dart';
import 'package:openpelo/widgets/cycling_streams_dialog.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _ScreenshotProvider extends AppProvider {
  @override
  Future<Set<String>> installedStreamIcons(DeviceModel target) async =>
      const {};

  @override
  Future<SavedStreams?> savedStreams(
    DeviceModel target,
    Map<String, String> commands,
  ) async => null;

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
    {
      'name': 'adb-LivingRoomTV',
      'ip': '192.0.2.12',
      'port': '5555',
      'type': '_adb._tcp',
    },
  ];

  @override
  Future<DeviceReport> readDeviceReport(DeviceModel device) async =>
      DeviceReport(
        {
          'Model': device.name!,
          'Android': '7.0 · API 24',
          'CPU': '8 cores · 2.2 GHz',
          'ABIs': device.supportedAbis.join(', '),
          'RAM': '4.0 GiB total · 1.5 GiB available',
          'Storage (/data)': '24.0 GiB total · 16.0 GiB available',
          'Home launcher': 'com.example.launcher/.Home',
        },
        {
          'System Plugin UI': 'Enabled · 1.2 · installer Unknown',
          'Netflix': 'Missing',
          'Grupetto': 'Enabled · 0.0.71 · installer com.android.shell',
          'Grupetto overlay': 'Running in foreground',
        },
        [
          'com.example.launcher / 1.1 / Unknown',
          'com.spop.poverlay / 0.0.71 / com.android.shell',
          'org.smarttube.stable / 32.99 / Unknown',
        ],
      );
  _ScreenshotProvider() {
    final device = DeviceModel(
      serial: 'documentation-device',
      status: 'device',
      transport: 'wifi',
      ip: '192.0.2.10',
      port: '5555',
      name: 'Peloton PLTN-RB1VO-2',
      abi: 'arm64-v8a',
      supportedAbis: ['arm64-v8a', 'armeabi-v7a'],
      apiLevel: 24,
      androidVersion: '7.0',
    );
    devices = [device];
    selectedDevice = device;
    selectedDeviceResources = const DeviceResources(
      ramTotalBytes: 4 * 1024 * 1024 * 1024,
      ramAvailableBytes: 1536 * 1024 * 1024,
      cpuMaxKhz: 2200000,
      storageTotalBytes: 24 * 1024 * 1024 * 1024,
      storageUsedBytes: 8 * 1024 * 1024 * 1024,
      storageAvailableBytes: 16 * 1024 * 1024 * 1024,
    );
    statusMessage = 'Connected to ${device.displayName}';
    currentAppVersion = RegExp(
      r'^version: (.+)$',
      multiLine: true,
    ).firstMatch(File('pubspec.yaml').readAsStringSync())!.group(1)!.trim();
    logs = [
      LogEntry('[10:30:00]', 'Device connected via WiFi.', 'status'),
      LogEntry('[10:30:01]', 'Device architecture: arm64-v8a', 'info'),
      LogEntry('[10:30:01]', 'Compatible application catalog loaded.', 'info'),
    ];
  }

  @override
  String get saveLocation => r'C:\OpenPelo\Downloads';

  @override
  bool get hasInstalledAppInfo => true;

  @override
  InstalledAppModel? installedAppFor(AppModel app) => app.name == 'Grupetto'
      ? const InstalledAppModel(
          packageName: 'com.spop.poverlay',
          label: 'Grupetto',
          isSystemApp: false,
          versionName: '0.0.71',
          versionCode: 71,
        )
      : null;

  @override
  Future<Map<String, int>> installedAppSizes(
    List<InstalledAppModel> apps,
  ) async => {
    'com.aurora.store': 21 << 20,
    'org.mozilla.focus': 253 << 20,
    'app.lawnchair': 18 << 20,
    'me.zhanghai.android.files': 17 << 20,
  };

  @override
  Future<List<InstalledAppModel>> listInstalledApps({
    bool includeSystemApps = false,
  }) async => const [
    InstalledAppModel(
      packageName: 'com.aurora.store',
      label: 'Aurora Store',
      isSystemApp: false,
    ),
    InstalledAppModel(
      packageName: 'org.mozilla.focus',
      label: 'Firefox Focus',
      isSystemApp: false,
    ),
    InstalledAppModel(
      packageName: 'app.lawnchair',
      label: 'Lawnchair',
      isSystemApp: false,
    ),
    InstalledAppModel(
      packageName: 'me.zhanghai.android.files',
      label: 'Material Files',
      isSystemApp: false,
    ),
  ];

  @override
  Future<List<DeviceFileEntry>> listDeviceFiles(
    String deviceSerial,
    String path,
  ) async => [
    for (final name in ['DCIM', 'Download', 'Movies', 'Music', 'Pictures'])
      DeviceFileEntry(
        name: name,
        path: '$path/$name',
        isDirectory: true,
        modified: '2026-09-15 10:30:00',
      ),
    DeviceFileEntry(
      name: 'workout-notes.txt',
      path: '$path/workout-notes.txt',
      isDirectory: false,
      sizeBytes: 2048,
      modified: '2026-09-15 10:30:00',
    ),
  ];
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('capture README screens with sample device data', (tester) async {
    // Flutter tests otherwise use the unreadable Ahem test font. Override this
    // path with OPENPELO_SCREENSHOT_FONT on non-Windows hosts.
    final fontPath =
        Platform.environment['OPENPELO_SCREENSHOT_FONT'] ??
        r'C:\Windows\Fonts\segoeui.ttf';
    final font = ByteData.sublistView(File(fontPath).readAsBytesSync());
    final emojiFile = File(r'C:\Windows\Fonts\seguiemj.ttf');
    if (emojiFile.existsSync()) {
      await (FontLoader('ScreenshotEmoji')..addFont(
            Future.value(ByteData.sublistView(emojiFile.readAsBytesSync())),
          ))
          .load();
    }
    final consoleFont = File(r'C:\Windows\Fonts\consola.ttf');
    for (final family in [
      'Ahem',
      'Roboto',
      'Segoe UI',
      'Consolas',
      'monospace',
    ]) {
      final data = family == 'Consolas' && consoleFont.existsSync()
          ? ByteData.sublistView(consoleFont.readAsBytesSync())
          : font;
      final loader = FontLoader(family)..addFont(Future.value(data));
      if (emojiFile.existsSync()) {
        loader.addFont(
          Future.value(ByteData.sublistView(emojiFile.readAsBytesSync())),
        );
      }
      await loader.load();
    }
    await (FontLoader(
      'MaterialIcons',
    )..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'))).load();
    debugDisableShadows = false;
    addTearDown(() => debugDisableShadows = true);

    // Restored desktop window, allowing for the native title bar.
    tester.view.physicalSize = const Size(1100, 770);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    // This screenshot test lives outside test/. Never restore a real MCP server.
    // ignore: invalid_use_of_visible_for_testing_member
    SharedPreferences.setMockInitialValues({});
    final provider = _ScreenshotProvider();
    final sources = await ConfigService().loadApps();
    // Sample versions keep the install and update actions deterministic.
    provider.availableApps = {
      for (final (name, version, code) in [
        ('Bike Studio', '0.11.3', 17),
        ('Grupetto', '0.0.72', 72),
        ('Moonlight Streaming', '12.2', 315),
      ])
        name: sources[name]!.withProbe(
          ApkMetadata(
            minSdk: name == 'Grupetto' ? 21 : 24,
            nativeAbis: [],
            versionName: version,
            versionCode: code,
          ),
          sources[name]!.url,
        ),
    };
    provider.catalogStatus =
        '3 compatible applications shown for this sample device';
    final boundaryKey = GlobalKey();
    final theme = AppTheme.light;
    await tester.pumpWidget(
      ChangeNotifierProvider<AppProvider>.value(
        value: provider,
        child: RepaintBoundary(
          key: boundaryKey,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            // A fontless app-bar style otherwise falls back to the test font.
            theme: theme.copyWith(
              textTheme: theme.textTheme.apply(
                fontFamilyFallback: const ['ScreenshotEmoji'],
              ),
              appBarTheme: theme.appBarTheme.copyWith(
                titleTextStyle: theme.appBarTheme.titleTextStyle!.copyWith(
                  fontFamily: 'Segoe UI',
                ),
              ),
            ),
            // Never inspect the local computer for installed games.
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
      ),
    );
    await tester.pumpAndSettle();

    // Asset decoding runs outside the test clock. Wait for both header images.
    for (final image in const [
      AssetImage('images/Icon.png'),
      AssetImage('assets/branding/buy_me_a_coffee.png'),
    ]) {
      await tester.runAsync(
        () => precacheImage(image, tester.element(find.byType(HomeScreen))),
      );
    }
    await tester.pumpAndSettle();

    Future<void> capture(String name) async {
      expect(tester.takeException(), isNull);
      final boundary =
          boundaryKey.currentContext!.findRenderObject()
              as RenderRepaintBoundary;
      await tester.runAsync(() async {
        final image = await boundary.toImage(pixelRatio: 1.5);
        final png = await image.toByteData(format: ui.ImageByteFormat.png);
        final file = File('images/screenshots/$name.png');
        await file.parent.create(recursive: true);
        await file.writeAsBytes(png!.buffer.asUint8List());
        image.dispose();
      });
    }

    await capture('overview');
    await tester.tap(find.text('New Wi-Fi'));
    await tester.pumpAndSettle();
    expect(find.text('Ready to pair'), findsOneWidget);
    expect(find.text('Available'), findsOneWidget);
    await capture('wireless-connection');
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();

    Future<void> openTool(String label) async {
      await tester.tap(find.byTooltip('Open tools menu'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
    }

    await openTool('Device report');
    await capture('device-report');
    await tester.tap(find.byTooltip('Close'));
    await tester.pumpAndSettle();
    await openTool('MCP server');
    await capture('mcp-server');
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();
    await openTool('Installed App Manager');
    await capture('installed-app-manager');
    await tester.tap(find.byTooltip('Close'));
    await tester.pumpAndSettle();
    await openTool('File Manager');
    await capture('file-manager');
    await tester.tap(find.byTooltip('Close'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Set up Game Streams'));
    await tester.pumpAndSettle();
    for (final game in SunshineInstall.games) {
      await tester.runAsync(
        () => precacheImage(
          AssetImage('assets/stream-icons/${game.toLowerCase()}.png'),
          tester.element(find.byType(CyclingStreamsDialog)),
        ),
      );
    }
    await tester.pumpAndSettle();
    await capture('cycling-streams');
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    expect(find.text('Set up Sunshine'), findsOneWidget);
    await capture('sunshine');
    await tester.tap(find.byTooltip('Close'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Open tools menu'));
    await tester.pumpAndSettle();
    await capture('tools');

    await tester.pumpWidget(const SizedBox.shrink());
    provider.dispose();
    debugDisableShadows = true;
  });
}
