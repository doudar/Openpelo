import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:openpelo/models/apk_metadata.dart';
import 'package:openpelo/models/app_model.dart';
import 'package:openpelo/models/device_model.dart';
import 'package:openpelo/models/installed_app_model.dart';
import 'package:openpelo/providers/app_provider.dart';
import 'package:openpelo/screens/guided_setup_wizard_screen.dart';
import 'package:openpelo/services/adb_service.dart';
import 'package:openpelo/services/app_categories.dart';
import 'package:openpelo/services/config_service.dart';
import 'package:openpelo/services/usb_diagnostics.dart';
import 'package:openpelo/theme/app_theme.dart';
import 'package:openpelo/widgets/wizard/wizard_step_install_finish.dart';

class _ChooseAppsAdb extends AdbService {
  _ChooseAppsAdb() : super(onLog: (_, _) {});

  bool failInstalledQuery = false;
  String platform = 'titan';

  @override
  Future<ProcessResult> runAdbCommand(
    List<String> args, {
    bool allowFailure = false,
    Duration? timeout,
    bool logOutput = true,
  }) async => args.last == 'settings get global peloton_platform'
      ? ProcessResult(1, 0, '$platform\n', '')
      : ProcessResult(1, 1, '', '');

  List<InstalledAppModel> installedPackages = [
    const InstalledAppModel(
      packageName: 'android',
      label: 'Android System',
      isSystemApp: true,
    ),
  ];
  List<Map<String, String>> launchers = [
    {
      'package': 'com.onepeloton.Launcher',
      'component': 'com.onepeloton.Launcher/.MainActivity',
      'label': 'Peloton',
    },
  ];

  @override
  Future<List<InstalledAppModel>> catalogInstalledApps(String serial) async {
    if (failInstalledQuery) {
      throw StateError('ADB package scan failed');
    }
    return installedPackages;
  }

  @override
  Future<List<Map<String, String>>> getInstalledLaunchers(String serial) async {
    return launchers;
  }
}

class _TestConfigService extends ConfigService {
  _TestConfigService(this.sources);
  final Map<String, AppModel> sources;

  @override
  Future<Map<String, AppModel>> loadApps() async => sources;
}

AppModel _makeApp(
  String name, {
  required String category,
  required String packageId,
  String? recommendationId,
  int priority = 0,
  int versionCode = 10,
  String? needs,
}) => AppModel(
  name: name,
  needs: needs,
  description: '$name description',
  url: 'https://example.org/$name.apk',
  category: category,
  packageId: packageId,
  recommendationId: recommendationId,
  recommendationPriority: priority,
  metadata: ApkMetadata(
    minSdk: 24,
    nativeAbis: const [],
    packageId: packageId,
    versionCode: versionCode,
    versionName: '1.$versionCode',
  ),
);

Map<String, AppModel> _sampleCatalog() => {
  'Lawnchair Launcher': _makeApp(
    'Lawnchair Launcher',
    category: 'Launchers',
    packageId: 'app.lawnchair',
  ),
  'Bike Studio': _makeApp(
    'Bike Studio',
    category: 'Launchers',
    packageId: 'io.github.jimbasilio.bikestudio',
    recommendationId: 'bike-studio',
  ),
  'SmartSpin2k': _makeApp(
    'SmartSpin2k',
    category: 'Fitness',
    packageId: 'com.smartspin2k.app',
    needs: 'a SmartSpin2k',
    recommendationId: 'smartspin2k',
  ),
  'Grupetto': _makeApp(
    'Grupetto',
    category: 'Fitness',
    packageId: 'com.spop.poverlay',
    recommendationId: 'grupetto',
  ),
  'QZ Peloton Bike Nightly': _makeApp(
    'QZ Peloton Bike Nightly',
    category: 'Fitness',
    packageId: 'org.cagnulen.qdomyoszwift',
  ),
  'QZ Peloton Bike+ Nightly': _makeApp(
    'QZ Peloton Bike+ Nightly',
    category: 'Fitness',
    packageId: 'org.cagnulen.qdomyoszwift',
  ),
  'Firefox': _makeApp(
    'Firefox',
    category: 'Browsers',
    packageId: 'org.mozilla.firefox',
    recommendationId: 'firefox',
    priority: 2,
  ),
};

DeviceModel _bike([String serial = 'BIKE1']) => DeviceModel(
  serial: serial,
  status: 'device',
  transport: 'usb',
  name: 'Peloton Bike+',
  manufacturer: 'Peloton',
  hardwareSerial: 'HW_BIKE_1',
  apiLevel: 30,
  supportedAbis: const ['arm64-v8a'],
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets(
    'failed installed-app query pre-selects zero apps, displays warning banner, and recovers on retry',
    (tester) async {
      tester.view.physicalSize = const Size(1100, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final adb = _ChooseAppsAdb()..failInstalledQuery = true;
      final catalog = _sampleCatalog();
      final provider = AppProvider(
        adbService: adb,
        configService: _TestConfigService(catalog),
      );
      addTearDown(provider.dispose);

      final bike = _bike();
      provider.devices = [bike];
      provider.selectedDevice = bike;
      provider.availableApps = Map.of(catalog)..remove('Bike Studio');
      provider.catalogUnavailable = {'Bike Studio': 'HTTP 503 unavailable'};
      await provider.refreshInstalledApps();
      expect(provider.hasInstalledAppInfo, isFalse);

      await tester.pumpWidget(
        ChangeNotifierProvider<AppProvider>.value(
          value: provider,
          child: MaterialApp(
            theme: AppTheme.light,
            home: const GuidedSetupWizardScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Zero apps pre-selected + explicit warning banner + Skip to Quick Setup CTA
      expect(
        find.textContaining('Could not read installed apps from tablet'),
        findsOneWidget,
      );
      expect(find.text('0 apps selected'), findsOneWidget);
      expect(find.textContaining('The basics are selected'), findsNothing);
      expect(find.text('Skip to Quick Setup'), findsOneWidget);
      expect(find.text('Needs a SmartSpin2k'), findsOneWidget);

      // The unavailable launcher recommendation is still explained inline.
      await tester.ensureVisible(
        find.textContaining('Bike Studio is temporarily unavailable'),
      );
      await tester.pumpAndSettle();
      expect(
        find.textContaining('Bike Studio is temporarily unavailable'),
        findsOneWidget,
      );

      // Scroll back up and click Retry Installed App Check
      await tester.ensureVisible(find.text('Retry Installed App Check'));
      await tester.pumpAndSettle();
      adb.failInstalledQuery = false;
      adb.installedPackages = [
        const InstalledAppModel(
          packageName: 'android',
          label: 'Android System',
          isSystemApp: true,
        ),
        const InstalledAppModel(
          packageName: 'org.mozilla.firefox',
          label: 'Firefox',
          isSystemApp: false,
          versionCode: 10,
          versionName: '1.10',
        ),
      ];
      await tester.tap(find.text('Retry Installed App Check'));
      await tester.pumpAndSettle();

      // Only Grupetto is picked. Don't substitute Lawnchair for Bike Studio.
      expect(find.widgetWithText(Chip, 'Lawnchair Launcher'), findsNothing);
      expect(find.text('1 app selected'), findsOneWidget);
      expect(find.text('Install Selected Apps (1)'), findsOneWidget);
      expect(find.text('Installed'), findsOneWidget);
    },
  );

  testWidgets(
    'existing custom launcher defaults Launchers to None / Keep current launcher',
    (tester) async {
      tester.view.physicalSize = const Size(1100, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final adb = _ChooseAppsAdb()
        ..launchers = [
          {
            'package': 'com.onepeloton.Launcher',
            'component': 'com.onepeloton.Launcher/.MainActivity',
            'label': 'Peloton',
          },
          {
            'package': 'app.lawnchair',
            'component': 'app.lawnchair/.LawnchairLauncher',
            'label': 'Lawnchair',
          },
        ]
        ..installedPackages = [
          const InstalledAppModel(
            packageName: 'android',
            label: 'Android System',
            isSystemApp: true,
          ),
          const InstalledAppModel(
            packageName: 'app.lawnchair',
            label: 'Lawnchair',
            isSystemApp: false,
            versionCode: 10,
          ),
        ];
      final catalog = _sampleCatalog();
      final provider = AppProvider(
        adbService: adb,
        configService: _TestConfigService(catalog),
      );
      addTearDown(provider.dispose);

      final bike = _bike();
      provider.devices = [bike];
      provider.selectedDevice = bike;
      provider.availableApps = Map.of(catalog);
      await provider.refreshInstalledApps();

      await tester.pumpWidget(
        ChangeNotifierProvider<AppProvider>.value(
          value: provider,
          child: MaterialApp(
            theme: AppTheme.light,
            home: const GuidedSetupWizardScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // An existing Lawnchair installation should not trigger a launcher switch.
      expect(find.widgetWithText(Chip, 'Bike Studio'), findsNothing);
      expect(find.text('1 app selected'), findsOneWidget);
      expect(
        find.text(
          'A custom third-party launcher is already installed on your tablet.',
        ),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'preserves user choices across mid-selection catalog reloads and enforces single-select Launchers + shared-package mutual exclusion',
    (tester) async {
      tester.view.physicalSize = const Size(1100, 950);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final adb = _ChooseAppsAdb();
      final catalog = _sampleCatalog();
      final provider = AppProvider(
        adbService: adb,
        configService: _TestConfigService(catalog),
      );
      addTearDown(provider.dispose);

      final bike = _bike();
      provider.devices = [bike];
      provider.selectedDevice = bike;
      provider.availableApps = Map.of(catalog);
      await provider.refreshInstalledApps();

      await tester.pumpWidget(
        ChangeNotifierProvider<AppProvider>.value(
          value: provider,
          child: MaterialApp(
            theme: AppTheme.light,
            home: const GuidedSetupWizardScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Stock Peloton Home starts with only the basics selected.
      expect(find.widgetWithText(Chip, 'Grupetto'), findsOneWidget);
      expect(find.widgetWithText(Chip, 'SmartSpin2k'), findsNothing);
      expect(find.widgetWithText(Chip, 'Firefox'), findsNothing);
      expect(find.text('2 apps selected'), findsOneWidget);
      expect(find.widgetWithText(Chip, 'Bike Studio'), findsOneWidget);
      expect(find.text('Lawnchair Launcher'), findsNothing);

      // Selecting Lawnchair replaces Bike Studio.
      await tester.tap(find.textContaining('Show all Launchers apps'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Lawnchair Launcher'));
      await tester.pumpAndSettle();
      expect(find.widgetWithText(Chip, 'Bike Studio'), findsNothing);
      expect(find.widgetWithText(Chip, 'Lawnchair Launcher'), findsOneWidget);
      expect(find.text('2 apps selected'), findsOneWidget);

      // Expand Fitness and pick QZ Peloton Bike Nightly -> count becomes 5
      await tester.ensureVisible(find.textContaining('Show all Fitness apps'));
      await tester.pumpAndSettle();
      await tester.tap(find.textContaining('Show all Fitness apps'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('QZ Peloton Bike Nightly'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('QZ Peloton Bike Nightly'));
      await tester.pumpAndSettle();
      expect(find.text('3 apps selected'), findsOneWidget);

      // Pick QZ Peloton Bike+ Nightly (shares org.cagnulen.qdomyoszwift) -> replaces QZ Peloton Bike Nightly, count stays 5!
      await tester.ensureVisible(find.text('QZ Peloton Bike+ Nightly'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('QZ Peloton Bike+ Nightly'));
      await tester.pumpAndSettle();
      expect(find.text('3 apps selected'), findsOneWidget);
      expect(
        find.widgetWithText(Chip, 'QZ Peloton Bike Nightly'),
        findsNothing,
      );
      expect(
        find.widgetWithText(Chip, 'QZ Peloton Bike+ Nightly'),
        findsOneWidget,
      );

      // Simulate mid-selection catalog reload (availableApps briefly emptied while isCheckingCatalog=true)
      provider.isCheckingCatalog = true;
      provider.availableApps = {};
      provider.notifyListeners();
      await tester.pump();

      // Cached snapshot & user selections remain intact while "Refreshing…" displays
      expect(find.text('Refreshing…'), findsOneWidget);
      expect(find.text('3 apps selected'), findsOneWidget);
      expect(find.widgetWithText(Chip, 'Lawnchair Launcher'), findsOneWidget);
      expect(
        find.widgetWithText(Chip, 'QZ Peloton Bike+ Nightly'),
        findsOneWidget,
      );

      // Finish reload (even if device transport switched from USB to Wi-Fi with same identityKey!)
      final wifiBike = DeviceModel(
        serial: '192.168.1.42:5555',
        status: 'device',
        transport: 'wifi',
        ip: '192.168.1.42',
        port: '5555',
        name: 'Peloton Bike+',
        manufacturer: 'Peloton',
        hardwareSerial: 'HW_BIKE_1',
        apiLevel: 30,
        supportedAbis: const ['arm64-v8a'],
      );
      provider.devices = [wifiBike];
      provider.selectedDevice = wifiBike;
      provider.isCheckingCatalog = false;
      provider.availableApps = Map.of(catalog);
      await provider.refreshInstalledApps();
      provider.notifyListeners();
      await tester.pumpAndSettle();

      expect(find.text('Refreshing…'), findsNothing);
      expect(find.text('3 apps selected'), findsOneWidget);
      expect(find.widgetWithText(Chip, 'Lawnchair Launcher'), findsOneWidget);
      expect(
        find.widgetWithText(Chip, 'QZ Peloton Bike+ Nightly'),
        findsOneWidget,
      );
    },
  );

  Future<AppProvider> openStep3(
    WidgetTester tester,
    _ChooseAppsAdb adb, {
    Size size = const Size(1100, 950),
    bool readInstalledApps = true,
    bool checkingCatalog = false,
    DeviceModel? device,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final catalog = _sampleCatalog();
    final provider = _CatalogRetryProvider(
      adbService: adb,
      configService: _TestConfigService(catalog),
    );
    addTearDown(provider.dispose);
    final bike = device ?? _bike();
    provider.devices = [bike];
    provider.selectedDevice = bike;
    provider.availableApps = catalog;
    provider.isCheckingCatalog = checkingCatalog;
    if (readInstalledApps) await provider.refreshInstalledApps();
    await tester.pumpWidget(
      ChangeNotifierProvider<AppProvider>.value(
        value: provider,
        child: MaterialApp(
          theme: AppTheme.light,
          home: const GuidedSetupWizardScreen(),
        ),
      ),
    );
    await tester.pump();
    return provider;
  }

  test('the original Bike gets the longer starter list', () {
    expect(wizardStarterAppIds(isOriginalBike: false), {
      'bike-studio',
      'grupetto',
    });
    expect(wizardStarterAppIds(isOriginalBike: true), {
      'bike-studio',
      'grupetto',
      'smartspin2k',
      'openpelo',
      'material-files',
    });
  });

  for (final (platform, model, original) in const [
    ('v1', 'PLTN-RB1VO-2', true),
    ('null', 'PLTN-RB1VQ', true),
    ('unknown', 'RB1V1', true),
    ('v1', 'G700', true),
    ('unknown', 'G700', false),
    ('titan', 'PLTN-TTR01', false),
    ('prism', 'PLTN-TTR01', false),
    ('null', 'PLTN-TTR01', false),
    ('null', 'G700', false),
  ]) {
    testWidgets('$model on $platform is ${original ? '' : 'not '}a Bike', (
      tester,
    ) async {
      await openStep3(
        tester,
        _ChooseAppsAdb()..platform = platform,
        device: DeviceModel(
          serial: 'BIKE1',
          status: 'device',
          transport: 'usb',
          name: 'Peloton Interactive LLC $model',
          manufacturer: 'Peloton Interactive LLC',
          hardwareSerial: 'HW_BIKE_1',
          apiLevel: 30,
          supportedAbis: const ['arm64-v8a'],
        ),
      );
      await tester.pumpAndSettle();
      expect(find.widgetWithText(Chip, 'Grupetto'), findsOneWidget);
      expect(
        find.widgetWithText(Chip, 'SmartSpin2k'),
        original ? findsOneWidget : findsNothing,
      );
      expect(find.widgetWithText(Chip, 'Firefox'), findsNothing);
    });
  }

  testWidgets(
    'waits for the first installed-app check before showing choices',
    (tester) async {
      final provider = await openStep3(
        tester,
        _ChooseAppsAdb(),
        readInstalledApps: false,
        checkingCatalog: true,
      );
      expect(find.textContaining('Checking compatible apps'), findsOneWidget);
      expect(find.byType(Checkbox), findsNothing);

      await provider.refreshInstalledApps();
      provider.isCheckingCatalog = false;
      provider.notifyListeners();
      await tester.pumpAndSettle();
      expect(find.text('2 apps selected'), findsOneWidget);
    },
  );

  testWidgets('a failed catalog refresh offers a catalog retry', (
    tester,
  ) async {
    final provider = await openStep3(tester, _ChooseAppsAdb());
    await tester.pumpAndSettle();
    provider.availableApps = {};
    provider.notifyListeners();
    await tester.pumpAndSettle();

    expect(
      find.textContaining('Could not refresh the app catalog'),
      findsOneWidget,
    );
    expect(find.textContaining('Could not read installed apps'), findsNothing);
    await tester.tap(find.text('Retry Catalog Check'));
    expect((provider as _CatalogRetryProvider).catalogRetries, 1);
  });

  testWidgets('installed-app warning fits a narrow phone', (tester) async {
    await openStep3(
      tester,
      _ChooseAppsAdb()..failInstalledQuery = true,
      size: const Size(360, 800),
    );
    await tester.pumpAndSettle();
    final warning = find.textContaining('Could not read installed apps');
    expect(warning, findsOneWidget);
    expect(tester.getRect(warning).right, lessThanOrEqualTo(360));
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'Step 4 ignores stock launchers and stays locked for another tablet',
    (tester) async {
      final adb = _ChooseAppsAdb()
        ..launchers = [
          {
            'package': 'com.sec.android.app.launcher',
            'component': 'com.sec.android.app.launcher/.Home',
            'label': 'Stock Home',
          },
        ]
        ..installedPackages = [
          for (final app in _sampleCatalog().values)
            if (app.category != 'Launchers')
              InstalledAppModel(
                packageName: app.packageId!,
                label: app.name,
                isSystemApp: false,
                versionCode: 10,
              ),
        ];
      final provider = await openStep3(tester, adb);
      await tester.pumpAndSettle();
      await tester.tap(find.text('None / Keep current launcher'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Skip to Quick Setup'));
      await tester.pumpAndSettle();
      expect(find.byType(WizardStepInstallFinish), findsOneWidget);
      await tester.ensureVisible(find.text('More setup options'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('More setup options'));
      await tester.pumpAndSettle();
      expect(find.text('Wireless Connection (Optional)'), findsOneWidget);
      expect(find.text('Set Default Home Screen'), findsNothing);

      Future<void> tapStep(String title) async {
        await tester.ensureVisible(find.text(title));
        await tester.pump();
        await tester.tap(find.text(title));
        await tester.pump();
      }

      // The same tablet can return to its own session.
      await tapStep('Connect Peloton');
      await tapStep('Install & Quick Setup');
      expect(find.byType(WizardStepInstallFinish), findsOneWidget);

      await tapStep('Connect Peloton');
      final other = DeviceModel(
        serial: 'BIKE2',
        status: 'device',
        transport: 'usb',
        name: 'Peloton Bike',
        manufacturer: 'Peloton',
        hardwareSerial: 'HW_BIKE_2',
        apiLevel: 30,
      );
      provider.devices = [other];
      provider.selectedDevice = other;
      provider.notifyListeners();
      await tester.pump();
      await tapStep('Install & Quick Setup');
      expect(find.byType(WizardStepInstallFinish), findsNothing);
    },
  );

  testWidgets('a failed launcher check does not pick a launcher', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1100, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final catalog = _sampleCatalog();
    final provider = AppProvider(
      adbService: _ChooseAppsAdb()..launchers = [],
      configService: _TestConfigService(catalog),
    );
    addTearDown(provider.dispose);
    final bike = _bike();
    provider.devices = [bike];
    provider.selectedDevice = bike;
    provider.availableApps = Map.of(catalog);
    await provider.refreshInstalledApps();
    await tester.pumpWidget(
      ChangeNotifierProvider<AppProvider>.value(
        value: provider,
        child: MaterialApp(
          theme: AppTheme.light,
          home: const GuidedSetupWizardScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('1 app selected'), findsOneWidget);
    expect(find.widgetWithText(Chip, 'Bike Studio'), findsNothing);
    expect(
      find.textContaining('could not check your current launcher'),
      findsOneWidget,
    );
  });

  testWidgets('a phone is not treated as the Peloton', (tester) async {
    tester.view.physicalSize = const Size(1100, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final catalog = _sampleCatalog();
    final provider = AppProvider(
      adbService: _ChooseAppsAdb(),
      configService: _TestConfigService(catalog),
    );
    addTearDown(provider.dispose);
    final phone = DeviceModel(
      serial: 'PHONE',
      status: 'device',
      transport: 'usb',
      name: 'Samsung Galaxy',
      manufacturer: 'Samsung',
      hardwareSerial: 'HW_PHONE',
      apiLevel: 34,
      supportedAbis: const ['arm64-v8a'],
    );
    provider.devices = [phone];
    provider.selectedDevice = phone;
    provider.availableApps = Map.of(catalog);
    await provider.refreshInstalledApps();
    await tester.pumpWidget(
      ChangeNotifierProvider<AppProvider>.value(
        value: provider,
        child: MaterialApp(
          theme: AppTheme.light,
          home: const GuidedSetupWizardScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Setup starts at Step 1, without the Peloton shortcut.
    expect(
      find.text('Step 1: Enable USB Debugging on Your Peloton'),
      findsOneWidget,
    );
    expect(find.textContaining('Peloton detected'), findsNothing);
    expect(find.textContaining('not identified as a Peloton'), findsOneWidget);

    // Other fitness tablets can still be set up, one chosen app at a time.
    await tester.tap(find.text('Choose Your Apps'));
    await tester.pumpAndSettle();
    expect(find.text('Step 3: Choose Your Apps'), findsOneWidget);
    expect(find.textContaining('not identified as a Peloton'), findsOneWidget);
    expect(find.text('0 apps selected'), findsOneWidget);
    expect(find.widgetWithText(Chip, 'Bike Studio'), findsNothing);
  });
}

class _CatalogRetryProvider extends AppProvider {
  _CatalogRetryProvider({super.adbService, super.configService});

  int catalogRetries = 0;

  @override
  Future<void> refreshCatalog() async => catalogRetries++;

  @override
  Future<UsbDiagnostics> inspectWizardUsbConnection() async =>
      const UsbDiagnostics(
        UsbDetection.confirmed,
        UsbAdbState.connected,
        isWindows: false,
      );
}
