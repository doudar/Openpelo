import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:openpelo/models/app_model.dart';
import 'package:openpelo/services/app_categories.dart';
import 'package:openpelo/services/release_asset_selector.dart';

void main() {
  final catalog =
      (jsonDecode(File('apps_config.json').readAsStringSync())
              as Map<String, dynamic>)['apps']
          as Map<String, dynamic>;

  test('bundled catalog has usable HTTPS APK source definitions', () {
    for (final entry in catalog.entries) {
      final app = AppModel.fromJson(entry.key, entry.value);
      final uri = Uri.parse(app.url);
      expect(uri.scheme, 'https', reason: app.name);
      expect(uri.host, isNotEmpty, reason: app.name);
      expect(app.description, isNotEmpty, reason: app.name);
      expect(app.category, isNot('Other'), reason: app.name);
      expect(app.assetName, endsWith('.apk'), reason: app.name);
      if (app.sha256 != null) {
        expect(app.sha256, matches(r'^[a-f0-9]{64}$'), reason: app.name);
      }
      app.validateSplitSources();
    }
  });

  test('riding and streaming apps say what they need and where they work', () {
    AppModel app(String name) => AppModel.fromJson(name, catalog[name]);
    for (final entry in catalog.entries) {
      final item = AppModel.fromJson(entry.key, entry.value);
      if (item.category == 'Fitness' && item.name != 'QZ Standard Nightly') {
        expect(item.worksOn, isNotEmpty, reason: item.name);
      }
      // Without "needs", the app would claim that no computer is needed.
      if (item.needsLabel == 'No computer needed') {
        expect(
          item.description,
          isNot(matches(RegExp(r'\b(computer|PC|server|tuner)\b'))),
          reason: '${item.name} needs a "needs" label',
        );
      }
    }
    for (final name in [
      'Moonlight Streaming',
      'Moonlight Streaming (legacy)',
      'Steam Link',
    ]) {
      expect(app(name).needsLabel, 'Needs a computer too', reason: name);
    }
    expect(app('Jellyfin').needsLabel, 'Needs a Jellyfin server');
    expect(app('Grupetto').needsLabel, 'No computer needed');
    expect(
      app('Grupetto').worksOnLabel,
      'Works on Bike+, original Bike and Tread',
    );
    expect(
      app('Bike Studio').worksOnLabel,
      'Works on Bike+ and original Bike with the Gen 2 screen',
    );
    expect(
      app('AfferFree').worksOnLabel,
      'Works on Bike+. Not confirmed on original Bike or Tread',
    );
    expect(app('Bike Studio').needsLabel, isNull);
    expect(app('Firefox').needsLabel, isNull);
    expect(app('Firefox').worksOnLabel, isNull);
  });

  test('catalog recommendation_id values match recommendedAppIds 1-to-1', () {
    final catalogRecommendationIds = {
      for (final entry in catalog.entries)
        ?AppModel.fromJson(entry.key, entry.value).recommendationId,
    };
    expect(catalogRecommendationIds, recommendedAppIds.toSet());
    final bikeStudio = AppModel.fromJson('Bike Studio', catalog['Bike Studio']);
    expect(bikeStudio.category, 'Launchers');
    expect(bikeStudio.recommendationId, 'bike-studio');
    for (final name in ['Lawnchair Launcher', 'Lawnchair Launcher Gen 1']) {
      final app = AppModel.fromJson(name, catalog[name]);
      expect(app.category, 'Launchers');
      expect(app.recommendationId, isNull, reason: name);
    }
    final openRide = AppModel.fromJson('OpenRide', catalog['OpenRide']);
    expect(openRide.category, 'Fitness');
    expect(openRide.recommendationId, isNull);
  });

  test('streaming apps use pinned mobile releases with both ARM builds', () {
    const packages = {
      'Netflix': 'com.netflix.mediaclient',
      'Paramount+': 'com.cbs.app',
      'NBC': 'com.nbcuni.nbc',
      'PBS': 'com.pbs.video',
      'Hulu': 'com.hulu.plus',
    };
    for (final entry in packages.entries) {
      final app = AppModel.fromJson(entry.key, catalog[entry.key]);
      expect(app.category, 'Media & streaming');
      expect(app.packageId, entry.value);
      expect(app.sha256, isNotNull);
      if (entry.key == 'Hulu') {
        expect(app.splits, isEmpty);
      } else {
        expect(
          app.splits.keys,
          containsAll([
            'config.arm64_v8a',
            'config.armeabi_v7a',
            'config.mdpi',
          ]),
        );
      }
    }
  });

  test('AfferFree selects the service APK and rejects USB diagnostics', () {
    final app = AppModel.fromJson('AfferFree', catalog['AfferFree']);
    expect(app.category, 'Fitness');
    expect(app.packageId, 'org.afferfree');
    const service = 'AfferFree-0.4.0-test-key.apk';
    const diagnostics = 'AfferFree-0.4.0-usb-debug.apk';
    String select(List<String> names) => selectApkAssetName(
      names,
      exactName: app.assetName,
      globPattern: app.assetPattern,
    );

    expect(select([diagnostics, service]), service);
    expect(() => select([diagnostics]), throwsStateError);
  });

  test('NewPipe selects the standard APK when the release version changes', () {
    final app = AppModel.fromJson('NewPipe', catalog['NewPipe']);
    final alternate = 'NewPipe_v0.30.10_apksigner31.apk';
    String select(List<String> names) => selectApkAssetName(
      names,
      exactName: app.assetName,
      globPattern: app.assetPattern,
    );

    expect(select([alternate, 'NewPipe_v0.30.10.apk']), 'NewPipe_v0.30.10.apk');
    expect(() => select([alternate]), throwsStateError);
  });

  test(
    'Jellyfin selects only the mobile Libre release APK after an update',
    () {
      final app = AppModel.fromJson('Jellyfin', catalog['Jellyfin']);
      expect(
        selectApkAssetName(
          [
            'jellyfin-android-v2.8.0-libre-debug.apk',
            'jellyfin-android-v2.8.0-libre-release.aab',
            'jellyfin-android-v2.8.0-libre-release.apk',
            'jellyfin-android-v2.8.0-proprietary-debug.apk',
            'jellyfin-android-v2.8.0-proprietary-release.apk',
            'jellyfin-androidtv-v0.20.0-release.apk',
          ],
          exactName: app.assetName,
          globPattern: app.assetPattern,
        ),
        'jellyfin-android-v2.8.0-libre-release.apk',
      );
    },
  );
}
