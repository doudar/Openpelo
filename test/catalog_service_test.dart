import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:openpelo/models/app_model.dart';
import 'package:openpelo/models/apk_metadata.dart';
import 'package:openpelo/models/device_model.dart';
import 'package:openpelo/services/apk_probe_service.dart';
import 'package:openpelo/services/catalog_service.dart';
import 'package:openpelo/services/catalog_download.dart';

class FakeProbe extends ApkProbeService {
  int calls = 0;
  String? packageId;
  bool unavailable = false;
  ApkProbeResult? previousResult;
  @override
  Future<ApkProbeResult> probe(
    Uri uri, {
    ApkProbeResult? previous,
    bool allowSplits = false,
  }) async {
    calls++;
    previousResult = previous;
    if (unavailable) throw const ApkProbeException('HTTP 404');
    return ApkProbeResult(
      metadata: ApkMetadata(minSdk: 21, nativeAbis: [], packageId: packageId),
      contentLength: 100000,
      resolvedUrl: uri.toString(),
      etag: '"v1"',
    );
  }
}

DeviceModel target(int? api, List<String> abis) => DeviceModel(
  serial: 'test',
  status: 'device',
  transport: 'usb',
  apiLevel: api,
  supportedAbis: abis,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));
  final source = AppModel(
    name: 'Example',
    description: '',
    url: 'https://example.com/app.apk',
  );

  test(
    'GitHub digest belongs to the selected asset and survives a restart',
    () async {
      final hash = 'ab' * 32;
      final app = AppModel(
        name: 'example',
        description: '',
        url: 'https://github.com/team/app/releases/latest',
        assetName: 'app.apk',
      );
      final resolver = CatalogResolver((uri) async {
        expect(
          uri.toString(),
          'https://api.github.com/repos/team/app/releases/latest',
        );
        return {
          'assets': [
            {'name': 'other.apk', 'digest': 'invalid'},
            {
              'name': 'app.apk',
              'browser_download_url': 'https://example.com/matched.apk',
              'digest': 'sha256:${hash.toUpperCase()}',
            },
          ],
        };
      });
      final probe = FakeProbe();
      addTearDown(probe.close);
      final initial = await CatalogService(
        probeService: probe,
      ).refresh([app], resolveUrl: resolver.resolve);
      expect(initial.verifiedApps['example']!.sha256, hash);
      final service = CatalogService(probeService: probe);
      final cache = await service.refresh([
        app,
      ], resolveUrl: (_) async => fail('Cache miss'));
      final entry = cache.verifiedApps['example']!;
      expect(entry.sha256, hash);
      expect(entry.resolvedDownloadUrl, 'https://example.com/matched.apk');
      await service.refresh(
        [app],
        force: true,
        resolveUrl: (_) async =>
            CatalogDownload(entry.resolvedDownloadUrl!, sha256: 'cc' * 32),
      );
      expect(probe.previousResult, isNull);
    },
  );

  test(
    'missing digest is optional, malformed fails, configured checksum wins',
    () async {
      AppModel github([String? pin]) => AppModel(
        name: 'test',
        description: '',
        assetName: 'app.apk',
        url: 'https://api.github.com/repos/user/app/releases/latest',
        sha256: pin,
      );
      CatalogResolver release(String? digest) => CatalogResolver(
        (_) async => {
          'assets': [
            {
              'name': 'app.apk',
              'browser_download_url': 'https://example.com/app.apk',
              'digest': digest,
            },
          ],
        },
      );
      expect((await release(null).resolve(github())).sha256, isNull);
      await expectLater(
        release('sha256:abc').resolve(github()),
        throwsFormatException,
      );
      final pinned = github('11' * 32);
      final download = await release('sha256:${'ab' * 32}').resolve(pinned);
      final app = pinned.withProbe(
        ApkMetadata(minSdk: 21, nativeAbis: []),
        download.url,
        releaseSha256: download.sha256,
      );
      expect(app.sha256, '11' * 32);
    },
  );

  test(
    'Firefox variants share the stable feed and prefer first compatible in catalog order',
    () async {
      var requests = 0;
      final resolver = CatalogResolver((uri) async {
        expect(uri.host, 'product-details.mozilla.org');
        requests++;
        return {'version': '162.0.1'};
      });
      AppModel variant(String name) => AppModel(
        name: name,
        description: '',
        variantGroup: 'firefox',
        url:
            'https://archive.mozilla.org/pub/fenix/releases/{version}/$name-{version}.apk',
      );
      final entries = <String, AppModel>{};
      for (final (name, sdk, abi) in [
        ('arm64', 26, 'arm64-v8a'),
        ('arm', 26, 'armeabi-v7a'),
        ('legacy', 16, 'armeabi-v7a'),
      ]) {
        final app = variant(name);
        final result = await resolver.resolve(app);
        expect(result.url, endsWith('/162.0.1/$name-162.0.1.apk'));
        entries[name] = app.withProbe(
          ApkMetadata(minSdk: sdk, nativeAbis: [abi]),
          result.url,
        );
      }
      expect(requests, 1);
      final snapshot = CatalogSnapshot(entries, {});
      expect(
        snapshot.forDevice(target(29, ['arm64-v8a', 'armeabi-v7a'])).keys,
        ['arm64'],
      );
      expect(snapshot.forDevice(target(29, ['armeabi-v7a'])).keys, ['arm']);
      expect(snapshot.forDevice(target(23, ['armeabi-v7a'])).keys, ['legacy']);
      await expectLater(
        CatalogResolver(
          (_) async => {'version': '../bad'},
        ).resolve(variant('arm')),
        throwsFormatException,
      );
    },
  );

  test('Focus follows the stable Firefox version', () async {
    var requests = 0;
    final resolver = CatalogResolver((uri) async {
      expect(uri.host, 'product-details.mozilla.org');
      requests++;
      return {'version': '162.0.2'};
    });
    AppModel app(String url) => AppModel(name: 'a', description: '', url: url);
    for (final product in ['focus', 'fenix']) {
      final result = await resolver.resolve(
        app(
          'https://archive.mozilla.org/pub/$product/releases/{version}/$product-{version}.apk',
        ),
      );
      expect(
        result.url,
        'https://archive.mozilla.org/pub/$product/releases/162.0.2/$product-162.0.2.apk',
      );
    }
    expect(requests, 1);
  });

  test('filters actual ABI and API including universal and 32-bit support', () {
    AppModel app(String name, int minSdk, List<String> abis) => AppModel(
      name: name,
      description: '',
      url: source.url,
    ).withProbe(ApkMetadata(minSdk: minSdk, nativeAbis: abis), source.url);
    final snapshot = CatalogSnapshot({
      'universal': app('universal', 21, []),
      'modern': app('modern', 26, []),
      'arm32': app('arm32', 21, ['armeabi-v7a']),
      'x86': app('x86', 21, ['x86']),
    }, {});
    expect(snapshot.forDevice(target(24, ['arm64-v8a', 'armeabi-v7a'])).keys, [
      'universal',
      'arm32',
    ]);
    expect(snapshot.forDevice(target(26, ['arm64-v8a'])).keys, [
      'universal',
      'modern',
    ]);
    expect(snapshot.forDevice(target(24, [])).keys, ['universal']);
    expect(snapshot.forDevice(target(null, ['arm64-v8a'])), isEmpty);
  });

  test(
    'variantGroup prefers highest recommendationPriority regardless of JSON order',
    () {
      AppModel variant(String name, int priority) => AppModel(
        name: name,
        description: '',
        url: source.url,
        variantGroup: 'firefox',
        recommendationId: 'firefox',
        recommendationPriority: priority,
      ).withProbe(ApkMetadata(minSdk: 21, nativeAbis: []), source.url);

      final snapshot = CatalogSnapshot({
        'Firefox ESR': variant('Firefox ESR', 0),
        'Firefox ARM32': variant('Firefox ARM32', 1),
        'Firefox': variant('Firefox', 2),
      }, {});

      expect(
        snapshot.forDevice(target(30, ['arm64-v8a', 'armeabi-v7a'])).keys,
        ['Firefox'],
      );
    },
  );

  test(
    'persists probes and avoids network checks until daily expiry',
    () async {
      var now = DateTime.utc(2026, 9, 17);
      final probe = FakeProbe();
      addTearDown(probe.close);
      var resolutions = 0;
      Future<CatalogDownload> resolve(AppModel app) async {
        resolutions++;
        return CatalogDownload(app.url);
      }

      final service = CatalogService(probeService: probe, now: () => now);
      final first = await service.refresh([source], resolveUrl: resolve);
      expect(first.verifiedApps.keys, ['Example']);
      expect(probe.calls, 1);
      final restored = CatalogService(probeService: probe, now: () => now);
      await restored.refresh([source], resolveUrl: resolve);
      expect(probe.calls, 1);
      expect(resolutions, 1);
      now = now.add(const Duration(hours: 25));
      await restored.refresh([source], resolveUrl: resolve);
      expect(probe.calls, 2);
      expect(probe.previousResult, isNotNull);
    },
  );

  test(
    'removes missing APKs and retries failures without a full download',
    () async {
      var now = DateTime.utc(2026, 9, 17);
      final probe = FakeProbe();
      addTearDown(probe.close);
      final service = CatalogService(probeService: probe, now: () => now);
      Future<CatalogDownload> resolve(AppModel app) async =>
          CatalogDownload(app.url);
      await service.refresh([source], resolveUrl: resolve);
      probe.unavailable = true;
      final missing = await service.refresh(
        [source],
        resolveUrl: resolve,
        force: true,
      );
      expect(missing.verifiedApps, isEmpty);
      expect(missing.unavailable['Example'], contains('404'));
      await service.refresh([source], resolveUrl: resolve);
      expect(probe.calls, 2);
      now = now.add(const Duration(hours: 2));
      probe.unavailable = false;
      expect(
        (await service.refresh([source], resolveUrl: resolve)).verifiedApps,
        isNotEmpty,
      );
      expect(probe.calls, 3);
    },
  );

  test('changed source configuration invalidates cached metadata', () async {
    final probe = FakeProbe();
    addTearDown(probe.close);
    final service = CatalogService(probeService: probe);
    Future<CatalogDownload> resolve(AppModel app) async =>
        CatalogDownload(app.url);
    await service.refresh([source], resolveUrl: resolve);
    final replacement = AppModel(
      name: source.name,
      description: '',
      url: 'https://example.com/replacement.apk',
    );
    await service.refresh([replacement], resolveUrl: resolve);
    expect(probe.calls, 2);
    expect(probe.previousResult, isNull);
  });

  test('configured package must match both fresh and cached APKs', () async {
    final probe = FakeProbe()..packageId = 'dev.example.beta';
    addTearDown(probe.close);
    Future<CatalogDownload> resolve(AppModel app) async =>
        CatalogDownload(app.url);
    final pinned = AppModel(
      name: source.name,
      description: '',
      url: source.url,
      packageId: 'dev.example.real',
    );
    for (var i = 0; i < 2; i++) {
      final catalog = CatalogService(probeService: probe);
      final result = await catalog.refresh([pinned], resolveUrl: resolve);
      expect(result.verifiedApps, isEmpty);
      expect(result.unavailable[pinned.name], contains('dev.example.real'));
    }
    expect(probe.calls, 1);
    final catalog = CatalogService(probeService: probe);
    final unpinned = await catalog.refresh([source], resolveUrl: resolve);
    expect(unpinned.verifiedApps[source.name]!.packageId, 'dev.example.beta');
    probe.packageId = null;
    final missing = await catalog.refresh(
      [pinned],
      resolveUrl: resolve,
      force: true,
    );
    expect(missing.verifiedApps, isEmpty);
    probe.packageId = pinned.packageId;
    final valid = await catalog.refresh(
      [pinned],
      resolveUrl: resolve,
      force: true,
    );
    expect(valid.verifiedApps[pinned.name]!.packageId, pinned.packageId);
  });
}
