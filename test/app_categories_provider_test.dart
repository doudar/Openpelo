import 'package:flutter_test/flutter_test.dart';
import 'package:openpelo/models/apk_metadata.dart';
import 'package:openpelo/models/app_model.dart';
import 'package:openpelo/models/device_model.dart';
import 'package:openpelo/providers/app_provider.dart';
import 'package:openpelo/services/catalog_service.dart';
import 'package:openpelo/services/config_service.dart';

class BatchProvider extends AppProvider {
  List<AppModel> installedBatch = [];
  @override
  Future<void> queueCatalogAction(
    AppModel app, {
    required bool uninstall,
    required Future<bool> Function(String) onConfirmReinstall,
  }) async {
    expect(uninstall, isFalse);
    installedBatch.add(app);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'bundled catalog has categories and the requested recommended families',
    () async {
      final apps = await ConfigService().loadApps();
      final provider = BatchProvider();
      addTearDown(provider.dispose);
      provider.availableApps = apps;
      expect(apps.values.every((app) => app.category != 'Other'), isTrue);
      expect(provider.recommendedApps.map((app) => app.name), [
        'Bike Studio',
        'SmartSpin2k',
        'Grupetto',
        'AfferFree',
        'Google Text-to-Speech',
        'OpenPelo',
        'Aurora Store',
        'Firefox',
        'MaterialFiles',
        'Moonlight Streaming',
      ]);
      provider.setAppCategory('App stores');
      expect(provider.visibleApps.map((app) => app.name), contains('OpenPelo'));
      expect(
        provider.visibleApps.every((app) => app.category == 'App stores'),
        isTrue,
      );
      await provider.installRecommendedApps((_) async => false);
      expect(
        provider.installedBatch.map((app) => app.name),
        provider.recommendedApps.map((app) => app.name),
      );
      expect(
        provider.installedBatch.any((app) => app.name == 'FDroid'),
        isFalse,
      );
    },
  );

  test('only one pinned Moonlight build is offered for each tablet', () async {
    final apps = await ConfigService().loadApps();
    final catalog = CatalogSnapshot({
      for (final app in apps.values.where(
        (app) => app.recommendationId == 'moonlight',
      ))
        app.name: app.withProbe(
          ApkMetadata(
            minSdk: app.url.contains('v12.1/') ? 16 : 21,
            nativeAbis: [],
          ),
          app.url,
        ),
    }, const {});
    for (final (api, version) in [(19, '12.1'), (24, '12.2')]) {
      final tablet = DeviceModel(
        serial: 'bike',
        status: 'device',
        transport: 'usb',
        apiLevel: api,
      );
      final moonlight = catalog.forDevice(tablet).values.single;
      expect(moonlight.url, contains('/v$version/'));
      expect(moonlight.androidPackage, 'com.limelight');
      expect(moonlight.sha256, isNotNull);
    }
  });

  test(
    'only compatible Bike Studio builds enter the recommended launcher batch',
    () async {
      final apps = await ConfigService().loadApps();
      const minimumSdk = {
        'Lawnchair Launcher Gen 1': 21,
        'Lawnchair Launcher': 26,
        'Bike Studio': 24,
      };
      final catalog = CatalogSnapshot(
        {
          for (final entry in minimumSdk.entries)
            entry.key: apps[entry.key]!.withProbe(
              ApkMetadata(minSdk: entry.value, nativeAbis: []),
              apps[entry.key]!.url,
            ),
        },
        const {'Grupetto': 'Unavailable'},
      );
      final provider = BatchProvider();
      addTearDown(provider.dispose);
      DeviceModel device(int api) => DeviceModel(
        serial: 'demo',
        status: 'device',
        transport: 'usb',
        apiLevel: api,
        supportedAbis: ['arm64-v8a'],
      );
      provider.availableApps = catalog.forDevice(device(21));
      expect(provider.availableApps.keys, ['Lawnchair Launcher Gen 1']);
      expect(provider.recommendedApps, isEmpty);
      await provider.installRecommendedApps((_) async => false);
      expect(provider.installedBatch, isEmpty);
      provider.availableApps = catalog.forDevice(device(24));
      expect(provider.recommendedApps.single.name, 'Bike Studio');
      await provider.installRecommendedApps((_) async => false);
      expect(provider.installedBatch.single.name, 'Bike Studio');
      provider.setAppCategory('Launchers');
      provider.availableApps = catalog.forDevice(device(30));
      expect(
        provider.visibleApps.map((app) => app.name),
        unorderedEquals(minimumSdk.keys),
      );
      expect(provider.recommendedApps.single.name, 'Bike Studio');
      provider.availableApps = {};
      expect(provider.selectedAppCategory, 'Recommended');
      expect(provider.recommendedApps, isEmpty);
    },
  );
}
