import 'dart:async';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:openpelo/models/apk_metadata.dart';
import 'package:openpelo/models/app_model.dart';
import 'package:openpelo/models/device_model.dart';
import 'package:openpelo/models/installed_app_model.dart';
import 'package:openpelo/providers/app_provider.dart';
import 'package:openpelo/services/adb_service.dart';
import 'package:openpelo/services/apk_probe_service.dart';
import 'package:openpelo/services/app_categories.dart';
import 'package:openpelo/services/catalog_service.dart';
import 'package:openpelo/services/local_packages.dart';
import 'package:openpelo/theme/app_theme.dart';
import 'package:openpelo/widgets/wizard/wizard_step_install_finish.dart';

const _validZipHeader = <int>[0x50, 0x4b, 0x03, 0x04, 0x00, 0x00];
final _validZipSha256 = sha256.convert(_validZipHeader).toString();
const _bikeStudio = {
  'package': bikeStudioPackage,
  'component': '$bikeStudioPackage/.MainActivity',
  // Some tablets only return the package name as the app label.
  'label': bikeStudioPackage,
};

class _LockedDirectory extends Fake implements Directory {
  _LockedDirectory(this.path);

  @override
  final String path;

  @override
  Future<FileSystemEntity> delete({bool recursive = false}) async =>
      throw const FileSystemException('File is in use');
}

class _LockedStaging extends LocalPackages {
  @override
  Future<Directory> stagingDirectory() async {
    final directory = await Directory.systemTemp.createTemp();
    addTearDown(() => directory.delete(recursive: true));
    return _LockedDirectory(directory.path);
  }
}

class _TempStaging extends LocalPackages {
  @override
  Future<Directory> stagingDirectory() => Directory.systemTemp.createTemp();
}

class _Step4Probe extends ApkProbeService {
  final Map<String, ApkMetadata> byFilename = {};

  @override
  Future<ApkMetadata> inspectFile(File file, {bool allowSplits = false}) async {
    final name = file.uri.pathSegments.last;
    if (byFilename.containsKey(name)) return byFilename[name]!;
    return ApkMetadata(
      minSdk: 24,
      nativeAbis: const [],
      packageId: name.replaceAll('.apk', ''),
      versionCode: 10,
    );
  }
}

class _Step4Adb extends AdbService {
  _Step4Adb() : super(onLog: (_, _) {});

  final installed = <String>{};
  final failPackages = <String>{};
  final conflictPackages = <String>{};
  bool reachable = true;
  bool readHome = true;

  @override
  Future<bool> isDeviceReachable(String serial) async => reachable;

  // The Restore Peloton snapshot reads the tablet before Home changes.
  @override
  Future<ProcessResult> runAdbCommand(
    List<String> args, {
    bool allowFailure = false,
    Duration? timeout,
    bool logOutput = true,
  }) async => ProcessResult(1, 1, '', '');
  String defaultLauncher = 'com.onepeloton.Launcher/.MainActivity';
  List<Map<String, String>> launchers = [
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
  ];

  @override
  bool get supportsSplitInstalls => true;

  @override
  Future<List<InstalledAppModel>> catalogInstalledApps(String serial) async => [
    const InstalledAppModel(
      packageName: 'android',
      label: 'Android',
      isSystemApp: true,
    ),
    for (final pkg in installed)
      InstalledAppModel(packageName: pkg, label: pkg, isSystemApp: false),
  ];

  @override
  Future<String> installApk(String serial, String apkPath) async {
    final base = apkPath
        .split(Platform.pathSeparator)
        .last
        .replaceAll('.apk', '');
    if (!reachable) return "adb: device '$serial' not found";
    if (conflictPackages.contains(base)) {
      return 'Failure [INSTALL_FAILED_UPDATE_INCOMPATIBLE: '
          'Package $base signatures do not match]';
    }
    if (failPackages.contains(base)) {
      return 'Failure [INSTALL_FAILED_INSUFFICIENT_STORAGE]';
    }
    installed.add(base);
    return 'Success';
  }

  @override
  Future<String> uninstallPackage(String serial, String packageName) async {
    installed.remove(packageName);
    return 'Success';
  }

  @override
  Future<String> installSplitApks(String serial, List<String> apkPaths) async {
    installed.add('com.example.splitapp');
    return 'Success';
  }

  @override
  Future<List<Map<String, String>>> getInstalledLaunchers(
    String serial,
  ) async => launchers;

  @override
  Future<String?> getDefaultLauncherComponent(String serial) async =>
      readHome ? defaultLauncher : null;

  @override
  Future<bool> setDefaultLauncher(String serial, String component) async {
    defaultLauncher = component;
    return true;
  }
}

DeviceModel _usbBike() => DeviceModel(
  serial: 'USB_BIKE',
  status: 'device',
  transport: 'usb',
  name: 'Peloton Bike+',
  manufacturer: 'Peloton',
  hardwareSerial: 'HW_BIKE',
  apiLevel: 30,
  supportedAbis: const ['arm64-v8a'],
);

DeviceModel _otherTablet() => DeviceModel(
  serial: 'USB_OTHER',
  status: 'device',
  transport: 'usb',
  name: 'Other tablet',
  hardwareSerial: 'HW_OTHER',
  apiLevel: 30,
  supportedAbis: const ['arm64-v8a'],
);

AppModel _testApp(
  String name,
  String pkg, {
  String category = 'Fitness',
  String? recommendationId,
  String? resolvedUrl,
}) => AppModel(
  name: name,
  description: '',
  url: resolvedUrl ?? 'https://example.org/$pkg.apk',
  assetName: '$pkg.apk',
  packageId: pkg,
  category: category,
  recommendationId: recommendationId,
  resolvedDownloadUrl: resolvedUrl,
  metadata: ApkMetadata(
    minSdk: 24,
    nativeAbis: const [],
    packageId: pkg,
    versionCode: 10,
  ),
);

Future<void> openMoreOptions(WidgetTester tester) async {
  await tester.ensureVisible(find.text('More setup options'));
  await tester.pumpAndSettle();
  await tester.tap(find.text('More setup options'));
  await tester.pumpAndSettle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets(
    'app #1 failure isolates exception and shows Retry while apps #2 and #3 install cleanly',
    (tester) async {
      tester.view.physicalSize = const Size(1100, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      var failFirstDownload = true;
      final adb = _Step4Adb();
      adb.launchers
        ..removeWhere((launcher) => launcher['package'] == 'app.lawnchair')
        ..add(_bikeStudio);
      final probe = _Step4Probe();
      final provider = AppProvider(
        adbService: adb,
        localPackages: _TempStaging(),
        catalogService: CatalogService(probeService: probe),
        downloadFileWithProgress: (url, file, {onProgress}) async {
          if (url.path.contains('org.afferfree') && failFirstDownload) {
            throw const SocketException('Simulated network drop on app 1');
          }
          onProgress?.call(500, 1000);
          await file.writeAsBytes(_validZipHeader);
          onProgress?.call(1000, 1000);
          return true;
        },
      );
      addTearDown(provider.dispose);

      final bike = _usbBike();
      provider.devices = [bike];
      provider.selectedDevice = bike;

      final app1 = _testApp(
        'AfferFree',
        'org.afferfree',
        recommendationId: 'afferfree',
        resolvedUrl: 'https://example.org/org.afferfree.apk',
      );
      final app2 = _testApp(
        'Grupetto',
        'com.spop.poverlay',
        recommendationId: 'grupetto',
        resolvedUrl: 'https://example.org/com.spop.poverlay.apk',
      );
      final app3 = _testApp(
        'Bike Studio',
        bikeStudioPackage,
        category: 'Launchers',
        recommendationId: 'bike-studio',
        resolvedUrl: 'https://example.org/$bikeStudioPackage.apk',
      );

      final session = WizardInstallSession(
        deviceScopeKey: bike.identityKey!,
        queuedApps: [app1, app2, app3],
        preExistingInstalledPackages: const {},
        catalogLauncherPackages: defaultCatalogLauncherPackages,
      );

      await tester.pumpWidget(
        ChangeNotifierProvider<AppProvider>.value(
          value: provider,
          child: MaterialApp(
            theme: AppTheme.light,
            home: Scaffold(
              body: WizardStepInstallFinish(
                session: session,
                onBackToChooseApps: () {},
                onDone: () {},
                onSessionChanged: () {},
              ),
            ),
          ),
        ),
      );
      Future<void> pumpUntilBatchCompletes() async {
        await tester.pump();
        for (var i = 0; i < 100 && session.isBatchRunning; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 10)),
          );
          await tester.pump();
        }
        await tester.pumpAndSettle();
      }

      await pumpUntilBatchCompletes();

      // App 1 failed with isolated exception, while Apps 2 & 3 succeeded!
      expect(session.installedCount, 2);
      expect(
        session.progressByAppName['AfferFree']?.stage,
        WizardAppStage.failed,
      );
      expect(
        find.textContaining('Simulated network drop on app 1'),
        findsOneWidget,
      );
      expect(find.text('Installed'), findsNWidgets(2));
      expect(find.text('Retry'), findsOneWidget);

      // Retry app 1 and verify it succeeds
      failFirstDownload = false;
      await tester.tap(find.text('Retry'));
      await pumpUntilBatchCompletes();

      expect(session.installedCount, 3);
      // This tablet answers nothing, so the page must not say it is ready.
      expect(find.text('OpenPelo can’t reach your bike'), findsOneWidget);
      await openMoreOptions(tester);
      expect(find.text('Installed'), findsNWidgets(3));
      expect(find.text('Retry'), findsNothing);
      expect(find.textContaining('tap Bike Status'), findsOneWidget);
      // Grupetto alone gets no SmartSpin2k steps.
      expect(find.textContaining('Tap Show metrics'), findsOneWidget);
      expect(find.textContaining('SmartSpin2k'), findsNothing);
      expect(find.textContaining('Lawnchair Landscape Rotation'), findsNothing);
      expect(adb.defaultLauncher, 'com.onepeloton.Launcher/.MainActivity');
      final setHome = find.text('Set Bike Studio as Default Home Screen');
      await tester.ensureVisible(setHome);
      await tester.pumpAndSettle();
      await tester.tap(setHome);
      await tester.pumpAndSettle();
      expect(adb.defaultLauncher, _bikeStudio['component']);
      expect(
        find.text('Bike Studio is set as your Default Home Screen.'),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'quick setup offers Bike Studio first unless another launcher was just installed',
    (tester) async {
      final adb = _Step4Adb()..launchers.add(_bikeStudio);
      final bike = _usbBike();
      final provider = AppProvider(adbService: adb)
        ..devices = [bike]
        ..selectedDevice = bike;
      addTearDown(provider.dispose);

      final lawnchair = _testApp(
        'Lawnchair Launcher',
        'app.lawnchair',
        category: 'Launchers',
      );
      for (final choseLawnchair in [false, true]) {
        final session = WizardInstallSession(
          deviceScopeKey: bike.identityKey!,
          queuedApps: [if (choseLawnchair) lawnchair],
          preExistingInstalledPackages: const {bikeStudioPackage},
          catalogLauncherPackages: defaultCatalogLauncherPackages,
          initialLaunchers: adb.launchers,
        );
        if (choseLawnchair) {
          session.hasBatchStarted = true;
          session.progressByAppName[lawnchair.name] = const WizardAppProgress(
            stage: WizardAppStage.installed,
          );
        }
        await tester.pumpWidget(
          ChangeNotifierProvider<AppProvider>.value(
            value: provider,
            child: MaterialApp(
              home: Scaffold(
                body: WizardStepInstallFinish(
                  key: ValueKey(session),
                  session: session,
                  onBackToChooseApps: () {},
                  onDone: () {},
                  onSessionChanged: () {},
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final options = tester.widgetList<Text>(
          find.textContaining(' as Default Home Screen'),
        );
        final first = choseLawnchair ? 'Lawnchair' : 'Bike Studio';
        expect(options.first.data, 'Set $first as Default Home Screen');
        expect(adb.defaultLauncher, 'com.onepeloton.Launcher/.MainActivity');
      }
    },
  );

  test(
    'split-APK download reports byte-accurate aggregate percentage and graceful MB fallback',
    () async {
      final adb = _Step4Adb();
      final probe = _Step4Probe()
        ..byFilename['split-base.apk'] = ApkMetadata(
          minSdk: 24,
          nativeAbis: const [],
          packageId: 'com.example.splitapp',
          versionCode: 5,
        )
        ..byFilename['split-1.apk'] = ApkMetadata(
          minSdk: 24,
          nativeAbis: const ['arm64-v8a'],
          packageId: 'com.example.splitapp',
          splitName: 'config.arm64_v8a',
          versionCode: 5,
        );

      var omitTotalBytes = false;
      final provider = AppProvider(
        adbService: adb,
        localPackages: _TempStaging(),
        catalogService: CatalogService(probeService: probe),
        downloadFileWithProgress: (url, file, {onProgress}) async {
          if (omitTotalBytes) {
            onProgress?.call(
              1572864,
              null,
            ); // 1.5 MB with unknown Content-Length
          } else {
            onProgress?.call(500, 1000);
            onProgress?.call(1000, 1000);
          }
          await file.writeAsBytes(_validZipHeader);
          return true;
        },
      );
      addTearDown(provider.dispose);

      final bike = _usbBike();
      provider.devices = [bike];
      provider.selectedDevice = bike;

      final splitApp = AppModel(
        name: 'SplitStreaming',
        description: '',
        url: 'https://example.org/base.apk',
        assetName: 'split-base.apk',
        packageId: 'com.example.splitapp',
        sha256: _validZipSha256,
        resolvedDownloadUrl: 'https://example.org/base.apk',
        splits: {
          'config.arm64_v8a': CatalogDownload(
            'https://example.org/arm64.apk',
            sha256: _validZipSha256,
          ),
        },
        metadata: ApkMetadata(
          minSdk: 24,
          nativeAbis: const ['arm64-v8a'],
          packageId: 'com.example.splitapp',
          versionCode: 5,
        ),
      );

      final seenPercents = <int?>[];
      await provider.runWizardInstallBatch(
        [splitApp],
        onConfirmReinstall: (_) async => false,
        onProgress: (_, progress) {
          if (progress.stage == WizardAppStage.downloading &&
              progress.downloadPercent != null) {
            seenPercents.add(progress.downloadPercent);
          }
        },
      );

      // 2 parts: part 0 (50% -> 25%, 100% -> 50%), part 1 (50% -> 75%, 100% -> 100%)
      expect(seenPercents, [25, 50, 75, 100]);

      // Unknown Content-Length emits null downloadPercent + receivedBytes > 0
      omitTotalBytes = true;
      final unknownEvents = <WizardAppProgress>[];
      await provider.runWizardInstallBatch(
        [splitApp],
        onConfirmReinstall: (_) async => false,
        onProgress: (_, progress) {
          if (progress.stage == WizardAppStage.downloading &&
              progress.receivedBytes > 0) {
            unknownEvents.add(progress);
          }
        },
      );
      expect(unknownEvents, isNotEmpty);
      expect(unknownEvents.every((e) => e.downloadPercent == null), isTrue);
      expect(unknownEvents.first.receivedBytes, 1572864);
    },
  );

  testWidgets(
    'disconnect mid-batch pauses remaining items with reconnect prompt and completes after reconnect + Retry',
    (tester) async {
      tester.view.physicalSize = const Size(1100, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final adb = _Step4Adb();
      final probe = _Step4Probe();
      var dropDuringFirst = true;
      late AppProvider provider;
      provider = AppProvider(
        adbService: adb,
        localPackages: _TempStaging(),
        catalogService: CatalogService(probeService: probe),
        downloadFileWithProgress: (url, file, {onProgress}) async {
          if (dropDuringFirst && url.path.contains('app1')) {
            // Simulate USB unplug mid-download
            provider.devices = [];
            provider.selectedDevice = null;
            provider.notifyListeners();
            return false;
          }
          await file.writeAsBytes(_validZipHeader);
          return true;
        },
      );
      addTearDown(provider.dispose);

      final bike = _usbBike();
      provider.devices = [bike];
      provider.selectedDevice = bike;

      final app1 = _testApp(
        'App One',
        'com.example.app1',
        resolvedUrl: 'https://example.org/app1.apk',
      );
      final app2 = _testApp(
        'App Two',
        'com.example.app2',
        resolvedUrl: 'https://example.org/app2.apk',
      );

      final session = WizardInstallSession(
        deviceScopeKey: bike.identityKey!,
        queuedApps: [app1, app2],
        preExistingInstalledPackages: const {},
        catalogLauncherPackages: const {},
      );

      await tester.pumpWidget(
        ChangeNotifierProvider<AppProvider>.value(
          value: provider,
          child: MaterialApp(
            theme: AppTheme.light,
            home: Scaffold(
              body: WizardStepInstallFinish(
                session: session,
                onBackToChooseApps: () {},
                onDone: () {},
                onSessionChanged: () {},
              ),
            ),
          ),
        ),
      );
      Future<void> pumpUntilBatchCompletes() async {
        await tester.pump();
        for (var i = 0; i < 100 && session.isBatchRunning; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 10)),
          );
          await tester.pump();
        }
        await tester.pumpAndSettle();
      }

      await pumpUntilBatchCompletes();

      // App 1 reports disconnected, App 2 paused, reconnect banner displayed, Retry disabled while disconnected
      expect(
        find.textContaining('Tablet disconnected. Reconnect your Peloton'),
        findsOneWidget,
      );
      expect(find.text('Paused — tablet disconnected.'), findsOneWidget);
      final retryAllBtn = find.widgetWithText(FilledButton, 'Retry Failed (2)');
      expect(retryAllBtn, findsOneWidget);
      expect(tester.widget<FilledButton>(retryAllBtn).onPressed, isNull);

      // Reconnect tablet -> Retry unlocks and installs both apps
      dropDuringFirst = false;
      provider.devices = [bike];
      provider.selectedDevice = bike;
      provider.notifyListeners();
      await tester.pumpAndSettle();

      expect(tester.widget<FilledButton>(retryAllBtn).onPressed, isNotNull);
      await tester.tap(retryAllBtn);
      await pumpUntilBatchCompletes();

      expect(session.installedCount, 2);
      expect(find.text('Installed'), findsNWidgets(2));
    },
  );

  test('unplugging mid-batch pauses without downloading later apps', () async {
    final adb = _Step4Adb();
    final downloads = <String>[];
    final provider = AppProvider(
      adbService: adb,
      localPackages: _TempStaging(),
      catalogService: CatalogService(probeService: _Step4Probe()),
      downloadFileWithProgress: (url, file, {onProgress}) async {
        downloads.add(url.path);
        await file.writeAsBytes(_validZipHeader);
        // Polling is paused, so the provider still has the tablet selected.
        adb.reachable = false;
        return true;
      },
    );
    addTearDown(provider.dispose);
    final bike = _usbBike();
    provider.devices = [bike];
    provider.selectedDevice = bike;

    final messages = <String, String?>{};
    final outcomes = await provider.runWizardInstallBatch(
      [
        for (final id in ['app1', 'app2', 'app3'])
          _testApp(id, id, resolvedUrl: 'https://example.org/$id.apk'),
      ],
      onConfirmReinstall: (_) async => false,
      onProgress: (app, progress) => messages[app.name] = progress.message,
    );

    expect(downloads, ['/app1.apk']);
    expect(
      outcomes.values.map((outcome) => outcome.status),
      everyElement(CatalogInstallResultStatus.targetChanged),
    );
    expect(messages['app1'], 'Tablet disconnected during installation.');
    expect(messages['app3'], 'Paused — tablet disconnected.');
  });

  test(
    'a locked temporary folder does not turn an install into a failure',
    () async {
      final provider = AppProvider(
        adbService: _Step4Adb(),
        localPackages: _LockedStaging(),
        catalogService: CatalogService(probeService: _Step4Probe()),
        downloadFileWithProgress: (url, file, {onProgress}) async {
          await file.writeAsBytes(_validZipHeader);
          return true;
        },
      );
      addTearDown(provider.dispose);
      final bike = _usbBike();
      provider.devices = [bike];
      provider.selectedDevice = bike;

      final outcomes = await provider.runWizardInstallBatch(
        [_testApp('app1', 'app1', resolvedUrl: 'https://example.org/app1.apk')],
        onConfirmReinstall: (_) async => false,
        onProgress: (_, _) {},
      );
      expect(outcomes['app1']!.isInstalled, isTrue);
    },
  );

  testWidgets('an app lost in a failed reinstall gets no finish tip', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1100, 1400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    const package = 'org.afferfree';
    final app = _testApp(
      'AfferFree',
      package,
      resolvedUrl: 'https://example.org/$package.apk',
    );
    final provider = AppProvider(
      adbService: _Step4Adb()
        ..installed.add(package)
        ..conflictPackages.add(package),
      localPackages: _TempStaging(),
      catalogService: CatalogService(probeService: _Step4Probe()),
      downloadFileWithProgress: (url, file, {onProgress}) async {
        await file.writeAsBytes(_validZipHeader);
        return true;
      },
    );
    addTearDown(provider.dispose);
    final bike = _usbBike();
    provider.devices = [bike];
    provider.selectedDevice = bike;
    provider.availableApps = {app.name: app};
    await provider.refreshInstalledApps();
    final session = WizardInstallSession(
      deviceScopeKey: bike.identityKey!,
      queuedApps: [app],
      preExistingInstalledPackages: const {package},
      catalogLauncherPackages: const {},
    );
    await tester.pumpWidget(
      ChangeNotifierProvider<AppProvider>.value(
        value: provider,
        child: MaterialApp(
          theme: AppTheme.light,
          home: Scaffold(
            body: WizardStepInstallFinish(
              session: session,
              onBackToChooseApps: () {},
              onDone: () {},
              onSessionChanged: () {},
            ),
          ),
        ),
      ),
    );
    final confirm = find.descendant(
      of: find.byType(AlertDialog),
      matching: find.byType(TextButton),
    );
    for (var i = 0; i < 100 && confirm.evaluate().isEmpty; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump();
    }
    // The progress spinner keeps running behind the dialog.
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(confirm.last);
    for (var i = 0; i < 100 && session.isBatchRunning; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump();
    }
    await tester.pumpAndSettle();
    expect(session.progressByAppName[app.name]!.stage, WizardAppStage.failed);
    expect(session.knownInstalledPackages, isNot(contains(package)));
    expect(find.textContaining('AfferFree First-Run Startup'), findsNothing);
  });

  testWidgets('SmartSpin2k without Grupetto says to add Grupetto', (
    tester,
  ) async {
    final provider = AppProvider(adbService: _Step4Adb());
    addTearDown(provider.dispose);
    final bike = _usbBike();
    provider.devices = [bike];
    provider.selectedDevice = bike;
    await tester.pumpWidget(
      ChangeNotifierProvider<AppProvider>.value(
        value: provider,
        child: MaterialApp(
          theme: AppTheme.light,
          home: Scaffold(
            body: WizardStepInstallFinish(
              session: WizardInstallSession(
                deviceScopeKey: bike.identityKey!,
                queuedApps: const [],
                preExistingInstalledPackages: const {'com.smartspin2k.app'},
                catalogLauncherPackages: const {},
              ),
              onBackToChooseApps: () {},
              onDone: () {},
              onSessionChanged: () {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('add Grupetto'), findsOneWidget);
    expect(find.textContaining('BLE TX'), findsNothing);
  });

  testWidgets('signature prompt still appears after leaving Step 4', (
    tester,
  ) async {
    // Narrow enough to also catch overflow in the install summary header.
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final gate = Completer<void>();
    final provider = AppProvider(
      adbService: _Step4Adb()..conflictPackages.add('app1'),
      localPackages: _TempStaging(),
      catalogService: CatalogService(probeService: _Step4Probe()),
      downloadFileWithProgress: (url, file, {onProgress}) async {
        await gate.future;
        await file.writeAsBytes(_validZipHeader);
        return true;
      },
    );
    addTearDown(provider.dispose);
    final bike = _usbBike();
    provider.devices = [bike];
    provider.selectedDevice = bike;
    final session = WizardInstallSession(
      deviceScopeKey: bike.identityKey!,
      queuedApps: [
        _testApp('app1', 'app1', resolvedUrl: 'https://example.org/app1.apk'),
      ],
      preExistingInstalledPackages: const {},
      catalogLauncherPackages: const {},
    );
    final showStep = ValueNotifier(true);
    addTearDown(showStep.dispose);
    await tester.pumpWidget(
      ChangeNotifierProvider<AppProvider>.value(
        value: provider,
        child: MaterialApp(
          theme: AppTheme.light,
          home: Scaffold(
            body: ValueListenableBuilder(
              valueListenable: showStep,
              builder: (_, visible, _) => visible
                  ? WizardStepInstallFinish(
                      session: session,
                      onBackToChooseApps: () {},
                      onDone: () {},
                      onSessionChanged: () {},
                    )
                  : const SizedBox.shrink(),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(session.isBatchRunning, isTrue);
    showStep.value = false;
    await tester.pump();
    gate.complete();

    final prompt = find.text('Signature Mismatch');
    for (var i = 0; i < 100 && prompt.evaluate().isEmpty; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump();
    }
    expect(prompt, findsOneWidget);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel'));
    for (var i = 0; i < 100 && session.isBatchRunning; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump();
    }
    expect(session.isBatchRunning, isFalse);
    expect(
      session.progressByAppName['app1']!.message,
      contains('existing app kept'),
    );
  });

  testWidgets(
    'mid-finish catalog reload (Wi-Fi ADB transition) keeps Set Default Home Screen, Wi-Fi card, and Next Steps intact',
    (tester) async {
      tester.view.physicalSize = const Size(1100, 950);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final adb = _Step4Adb();
      final provider = _WifiTransitionProvider(adbService: adb);
      addTearDown(provider.dispose);

      final usbBike = _usbBike();
      provider.devices = [usbBike];
      provider.selectedDevice = usbBike;

      final session = WizardInstallSession(
        deviceScopeKey: usbBike.identityKey!,
        queuedApps: const [],
        preExistingInstalledPackages: const {
          'app.lawnchair',
          'com.spop.poverlay',
          'com.smartspin2k.app',
          'com.google.android.tts',
          'org.afferfree',
        },
        catalogLauncherPackages: const {'app.lawnchair'},
        initialLaunchers: adb.launchers,
      );

      await tester.pumpWidget(
        ChangeNotifierProvider<AppProvider>.value(
          value: provider,
          child: MaterialApp(
            theme: AppTheme.light,
            home: Scaffold(
              body: WizardStepInstallFinish(
                session: session,
                onBackToChooseApps: () {},
                onDone: () {},
                onSessionChanged: () {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await openMoreOptions(tester);
      // Verify all 3 Phase 4B cards are rendered
      expect(find.text('Set Lawnchair as Default Home Screen'), findsOneWidget);
      expect(find.text('Enable Wi-Fi ADB over USB'), findsOneWidget);
      expect(find.text('Next Steps on Your Peloton'), findsOneWidget);
      expect(
        find.textContaining('Lawnchair Landscape Rotation'),
        findsOneWidget,
      );
      expect(
        find.textContaining('Grupetto & SmartSpin2k Pairing'),
        findsOneWidget,
      );
      expect(
        find.textContaining('Google Text-to-Speech Voice'),
        findsOneWidget,
      );
      expect(
        find.textContaining('AfferFree First-Run Startup'),
        findsOneWidget,
      );

      // Click Enable Wi-Fi ADB over USB -> simulates switching selectedDevice to Wi-Fi
      // AND emptying provider.availableApps as _loadApps() starts!
      await tester.ensureVisible(find.text('Enable Wi-Fi ADB over USB'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Enable Wi-Fi ADB over USB'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      expect(provider.availableApps, isEmpty);
      expect(provider.isCheckingCatalog, isTrue);

      // All 3 finish cards stay visible and intact even while availableApps is empty!
      expect(find.text('Set Lawnchair as Default Home Screen'), findsOneWidget);
      expect(
        find.text('Already Connected via Wi-Fi ADB (192.168.1.88)'),
        findsOneWidget,
      );
      expect(find.text('Next Steps on Your Peloton'), findsOneWidget);

      // Finish catalog reload and test one-click Set Default Home Screen
      provider.isCheckingCatalog = false;
      provider.notifyListeners();
      await tester.pumpAndSettle();

      await tester.ensureVisible(
        find.text('Set Lawnchair as Default Home Screen'),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Set Lawnchair as Default Home Screen'));
      await tester.pumpAndSettle();
      expect(
        find.text('Lawnchair is set as your Default Home Screen.'),
        findsOneWidget,
      );
    },
  );

  test('Stop lets a started split-APK app finish and skips the rest', () async {
    final adb = _Step4Adb();
    final probe = _Step4Probe()
      ..byFilename['split-base.apk'] = ApkMetadata(
        minSdk: 24,
        nativeAbis: const [],
        packageId: 'com.example.splitapp',
        versionCode: 5,
        requiredSplitTypes: const ['base__abi'],
      )
      ..byFilename['split-1.apk'] = ApkMetadata(
        minSdk: 24,
        nativeAbis: const ['arm64-v8a'],
        packageId: 'com.example.splitapp',
        splitName: 'config.arm64_v8a',
        versionCode: 5,
        splitTypes: const ['base__abi'],
      );
    final token = WizardCancelToken();
    final urls = <String>[];
    final provider = AppProvider(
      adbService: adb,
      localPackages: _TempStaging(),
      catalogService: CatalogService(probeService: probe),
      downloadFileWithProgress: (url, file, {onProgress}) async {
        urls.add(url.path);
        token.cancel();
        await file.writeAsBytes(_validZipHeader);
        return true;
      },
    );
    addTearDown(provider.dispose);
    final bike = _usbBike();
    provider.devices = [bike];
    provider.selectedDevice = bike;
    final splitApp = AppModel(
      name: 'SplitStreaming',
      description: '',
      url: 'https://example.org/base.apk',
      assetName: 'split-base.apk',
      packageId: 'com.example.splitapp',
      sha256: _validZipSha256,
      resolvedDownloadUrl: 'https://example.org/base.apk',
      splits: {
        'config.arm64_v8a': CatalogDownload(
          'https://example.org/arm64.apk',
          sha256: _validZipSha256,
        ),
      },
      metadata: ApkMetadata(
        minSdk: 24,
        nativeAbis: const ['arm64-v8a'],
        packageId: 'com.example.splitapp',
        versionCode: 5,
      ),
    );

    final outcomes = await provider.runWizardInstallBatch(
      [
        splitApp,
        _testApp(
          'Next app',
          'org.example.next',
          resolvedUrl: 'https://example.org/next.apk',
        ),
      ],
      cancelToken: token,
      onConfirmReinstall: (_) async => false,
      onProgress: (_, _) {},
    );

    expect(urls, ['/base.apk', '/arm64.apk']);
    expect(outcomes['SplitStreaming']!.isInstalled, isTrue);
    expect(outcomes['Next app']!.status, CatalogInstallResultStatus.canceled);
  });

  test('a queued batch stays on the tablet it was started for', () async {
    final downloads = <String>[];
    final provider = AppProvider(
      adbService: _Step4Adb(),
      localPackages: _TempStaging(),
      catalogService: CatalogService(probeService: _Step4Probe()),
      downloadFileWithProgress: (url, file, {onProgress}) async {
        downloads.add(url.path);
        await file.writeAsBytes(_validZipHeader);
        return true;
      },
    );
    addTearDown(provider.dispose);
    final bike = _usbBike();
    final other = _otherTablet();
    provider.devices = [bike, other];
    provider.selectedDevice = bike;
    final batch = provider.runWizardInstallBatch(
      [
        _testApp(
          'Grupetto',
          'com.spop.poverlay',
          resolvedUrl: 'https://example.org/com.spop.poverlay.apk',
        ),
      ],
      onConfirmReinstall: (_) async => false,
      onProgress: (_, _) {},
    );
    provider.selectedDevice = other;

    final outcomes = await batch;
    expect(downloads, isEmpty);
    expect(
      outcomes['Grupetto']!.status,
      CatalogInstallResultStatus.targetChanged,
    );
  });

  testWidgets('Retry and Home screen stay with the tablet that was set up', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1100, 1400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final adb = _Step4Adb();
    final provider = AppProvider(adbService: adb);
    addTearDown(provider.dispose);
    final bike = _usbBike();
    final other = _otherTablet();
    provider.devices = [bike, other];
    provider.selectedDevice = other;
    final app = _testApp('Grupetto', 'com.spop.poverlay');
    final session =
        WizardInstallSession(
            deviceScopeKey: bike.identityKey!,
            queuedApps: [app],
            preExistingInstalledPackages: const {'app.lawnchair'},
            catalogLauncherPackages: defaultCatalogLauncherPackages,
            initialLaunchers: const [
              {
                'package': 'app.lawnchair',
                'component': 'app.lawnchair/.LawnchairLauncher',
                'label': 'Lawnchair',
              },
            ],
          )
          ..hasBatchStarted = true
          ..progressByAppName[app.name] = const WizardAppProgress(
            stage: WizardAppStage.failed,
            message: 'Download failed.',
          );

    Future<void> show() async {
      await tester.pumpWidget(
        ChangeNotifierProvider<AppProvider>.value(
          value: provider,
          child: MaterialApp(
            theme: AppTheme.light,
            home: Scaffold(
              body: WizardStepInstallFinish(
                key: UniqueKey(),
                session: session,
                onBackToChooseApps: () {},
                onDone: () {},
                onSessionChanged: () {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    bool enabled(String label) => tester
        .widget<ButtonStyleButton>(
          find.ancestor(
            of: find.text(label),
            matching: find.bySubtype<ButtonStyleButton>(),
          ),
        )
        .enabled;
    const home = 'Set Lawnchair as Default Home Screen';
    const wifi = 'Enable Wi-Fi ADB over USB';

    await show();
    expect(find.textContaining('A different tablet is selected'), findsOne);
    expect(enabled('Retry'), isFalse);
    expect(enabled(home), isFalse);
    expect(enabled(wifi), isFalse);

    provider.selectedDevice = bike;
    await show();
    expect(find.textContaining('A different tablet is selected'), findsNothing);
    expect(enabled('Retry'), isTrue);
    expect(enabled(home), isTrue);
    expect(enabled(wifi), isTrue);

    // Without a readback, the change is not reported as done.
    adb.readHome = false;
    await tester.tap(find.text(home));
    await tester.pumpAndSettle();
    expect(find.textContaining('Could not verify Lawnchair'), findsOneWidget);
    expect(
      session.defaultLauncherComponent,
      isNot(startsWith('app.lawnchair')),
    );
  });
}

class _WifiTransitionProvider extends AppProvider {
  _WifiTransitionProvider({super.adbService});

  @override
  Future<Map<String, bool>> enableDeveloperSettings({
    required String serial,
    bool wirelessDebugging = false,
    bool stayAwake = false,
  }) async => {'Wireless Debugging': true};

  @override
  Future<String?> enableWirelessViaUsb(String serial) async {
    final wifiBike = DeviceModel(
      serial: '192.168.1.88:5555',
      status: 'device',
      transport: 'wifi',
      ip: '192.168.1.88',
      port: '5555',
      name: 'Peloton Bike+',
      manufacturer: 'Peloton',
      hardwareSerial: 'HW_BIKE',
      apiLevel: 30,
      supportedAbis: const ['arm64-v8a'],
    );
    devices = [wifiBike];
    selectedDevice = wifiBike;
    // Simulate _loadApps() emptying availableApps during catalog re-verification
    availableApps = {};
    isCheckingCatalog = true;
    notifyListeners();
    return '192.168.1.88';
  }
}
