import '../models/app_model.dart';
import 'release_asset_selector.dart';

typedef ReleaseReader = Future<Map<String, dynamic>> Function(Uri uri);

/// Share one release lookup between variants during a single refresh.
class CatalogResolver {
  CatalogResolver(this._read);
  final ReleaseReader _read;
  final _responses = <Uri, Future<Map<String, dynamic>>>{};

  Future<Map<String, dynamic>> _lookup(Uri uri) =>
      _responses.putIfAbsent(uri, () => _read(uri));

  Future<CatalogDownload> resolve(AppModel app) async {
    var uri = Uri.parse(app.url);
    if (uri.scheme != 'https') {
      throw const FormatException('APK source must use HTTPS.');
    }
    if (uri.host == 'archive.mozilla.org' &&
        // Focus has no version feed of its own. Every stable release from 126
        // to 162.0.2 exists for both. If one is ever missing, the catalog
        // lists Focus as unavailable until the next release.
        (uri.path.startsWith('/pub/fenix/releases/') ||
            uri.path.startsWith('/pub/focus/releases/')) &&
        app.url.contains('{version}')) {
      final versions = await _lookup(
        Uri.https('product-details.mozilla.org', '/1.0/mobile_versions.json'),
      );
      final version = versions['version'];
      if (version is! String || !RegExp(r'^\d+(?:\.\d+)+$').hasMatch(version)) {
        throw const FormatException('Missing stable Firefox version.');
      }
      return CatalogDownload(app.url.replaceAll('{version}', version));
    }
    if (uri.host == 'github.com' &&
        uri.pathSegments.length >= 4 &&
        uri.pathSegments[2] == 'releases' &&
        uri.pathSegments[3] == 'latest') {
      uri = Uri.https(
        'api.github.com',
        '/repos/${uri.pathSegments.take(2).join('/')}/releases/latest',
      );
    }
    if (uri.host != 'api.github.com') return CatalogDownload(app.url);

    final release = await _lookup(uri);
    final assets = (release['assets'] as List).cast<Map<String, dynamic>>();
    final name = selectApkAssetName(
      assets.map((asset) => asset['name'] as String),
      exactName: app.assetName,
      globPattern: app.assetPattern,
    );
    final selected = assets.singleWhere((asset) => asset['name'] == name);
    final url = selected['browser_download_url'] as String;
    if (!url.startsWith('https://')) {
      throw const FormatException('APK download must use HTTPS.');
    }
    final digest = selected['digest'];
    String? sha256;
    if (digest != null && app.sha256 == null) {
      if (digest is! String ||
          !RegExp(r'^sha256:[0-9a-fA-F]{64}$').hasMatch(digest)) {
        throw const FormatException('Invalid GitHub asset checksum.');
      }
      sha256 = digest.substring(7).toLowerCase();
    }
    return CatalogDownload(url, sha256: sha256);
  }
}
