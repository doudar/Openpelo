// Run from the repository root: dart run tool/audit_catalog.dart [config.json]
// Read-only network audit; never starts ADB or installs an APK.
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import 'package:openpelo/models/app_model.dart';
import 'package:openpelo/services/apk_probe_service.dart';
import 'package:openpelo/services/catalog_download.dart';

Future<void> main(List<String> args) async {
  final config =
      jsonDecode(
            await File(
              args.isEmpty ? 'apps_config.json' : args.single,
            ).readAsString(),
          )
          as Map<String, dynamic>;
  final resolver = CatalogResolver(readRelease);
  final probe = ApkProbeService();
  try {
    for (final entry in (config['apps'] as Map<String, dynamic>).entries) {
      final app = AppModel.fromJson(entry.key, entry.value);
      final record = <String, dynamic>{'app': app.name, 'source': app.url};
      try {
        final download = await resolver.resolve(app);
        final uri = Uri.parse(download.url);
        record['expectedSha256'] = app.sha256 ?? download.sha256;
        record['download'] = uri.toString();
        if (app.splits.isNotEmpty) record['splits'] = app.splits;
        final result = await probe.probeCatalog(app, uri);
        record['metadata'] = result.metadata.toJson();
        record['bytes'] = result.contentLength;
        final mismatch = app.packageMismatch(result.metadata);
        if (mismatch != null) throw FormatException(mismatch);
        record['status'] = 'verified';
      } catch (error) {
        record['status'] = 'unverified';
        record['error'] = error.toString();
        exitCode = 1;
      }
      stdout.writeln(jsonEncode(record));
    }
  } finally {
    probe.close();
  }
}

Future<Map<String, dynamic>> readRelease(Uri uri) async {
  String body;
  if (Platform.isWindows) {
    // Use the Windows certificate store, as the app's TLS fallback does.
    final result = await Process.run('curl.exe', [
      '--fail',
      '--silent',
      '--show-error',
      '--location',
      '--proto',
      '=https',
      '--proto-redir',
      '=https',
      '--max-time',
      '30',
      '--max-filesize',
      '8388608',
      '-H',
      'User-Agent: OpenPelo/1.0',
      '-H',
      'Accept: application/json',
      uri.toString(),
    ]);
    if (result.exitCode != 0) {
      throw HttpException('Release lookup failed: ${result.stderr}', uri: uri);
    }
    body = result.stdout as String;
  } else {
    final response = await http
        .get(
          uri,
          headers: {'User-Agent': 'OpenPelo/1.0', 'Accept': 'application/json'},
        )
        .timeout(const Duration(seconds: 30));
    if (response.statusCode != 200) {
      throw HttpException(
        'Release lookup HTTP ${response.statusCode}',
        uri: uri,
      );
    }
    body = response.body;
  }
  return jsonDecode(body) as Map<String, dynamic>;
}
