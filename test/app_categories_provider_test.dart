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
        'SmartSpin2k',
        'Grupetto',
        'AfferFree',
        'MaterialFiles',
        'Lawnchair Launcher',
        'Aurora Store',
        'Moonlight Streaming',
        'Google Text-to-Speech',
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
    'device filtering selects compatible Lawnchair and drops unavailable apps',
    () async {
      final apps = await ConfigService().loadApps();
      final catalog = CatalogSnapshot(
        {
          for (final name in ['Lawnchair Launcher', 'Lawnchair Launcher Gen 1'])
            name: apps[name]!.withProbe(
              ApkMetadata(
                minSdk: name.endsWith('Gen 1') ? 21 : 26,
                nativeAbis: [],
              ),
              apps[name]!.url,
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
      provider.availableApps = catalog.forDevice(device(24));
      expect(provider.recommendedApps.single.name, 'Lawnchair Launcher Gen 1');
      await provider.installRecommendedApps((_) async => false);
      expect(provider.installedBatch.single.name, 'Lawnchair Launcher Gen 1');
      provider.setAppCategory('Launchers');
      provider.availableApps = catalog.forDevice(device(30));
      expect(provider.recommendedApps.single.name, 'Lawnchair Launcher');
      provider.availableApps = {};
      expect(provider.selectedAppCategory, 'Recommended');
      expect(provider.recommendedApps, isEmpty);
    },
  );
}
