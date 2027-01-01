import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart' show getCrc32;
import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';

class SunshineException implements Exception {
  const SunshineException(this.message, {this.statusCode});
  final String message;
  final int? statusCode;

  @override
  String toString() => message;
}

/// A single setup session. Credentials are only used for the local Web UI.
class SunshineApi {
  SunshineApi({
    required String username,
    required String password,
    http.Client? client,
  }) : _authorization =
           'Basic ${base64Encode(utf8.encode('$username:$password'))}',
       _client =
           client ??
           IOClient(
             HttpClient()
               ..findProxy = ((_) => 'DIRECT')
               ..badCertificateCallback = (_, host, port) =>
                   host == '127.0.0.1' && port == 47990,
           );

  final http.Client _client;
  final String _authorization;
  String? _hostName;
  String? get hostName => _hostName;

  void close() => _client.close();

  // This is the same public ID Moonlight stores after discovering a PC.
  // The GameStream endpoint uses HTTP, so never send Web UI credentials here.
  Future<String> hostUuid({bool requireIdle = true}) async {
    final xml = await _request('/serverinfo');
    final id = RegExp(
      r'<uniqueid>([0-9a-fA-F]{8}(?:-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12})</uniqueid>',
    ).firstMatch(xml)?.group(1);
    if (id == null || !xml.contains('status_code="200"')) {
      throw const SunshineException(
        'Sunshine did not return a valid computer ID.',
      );
    }
    _hostName = RegExp(r'<hostname>([^<]+)</hostname>')
        .firstMatch(xml)
        ?.group(1)
        ?.replaceAll('&quot;', '"')
        .replaceAll('&apos;', "'")
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .replaceAll('&amp;', '&');
    if (requireIdle && xml.contains('<state>SUNSHINE_SERVER_BUSY</state>')) {
      throw const SunshineException(
        'Quit the active Moonlight session before setting up streaming.',
      );
    }
    return id;
  }

  /// Accepts validated launch commands. Sunshine starts these detached so
  /// the stream survives a game launcher handing off to another process.
  Future<Map<String, int>> configureApps(Map<String, String> commands) async {
    final ids = <String, int>{};
    for (final entry in commands.entries) {
      if (entry.key.trim().isEmpty ||
          entry.key.contains(r'$') ||
          entry.value.trim().isEmpty) {
        throw const SunshineException('Choose a valid app and launch command.');
      }
      ids[entry.key] = appId(entry.key);
    }
    var apps = await _apps();
    // Check the entire selection for conflicts before making any changes.
    for (final name in commands.keys) {
      managedIndex(apps, name);
    }
    for (final entry in commands.entries) {
      final name = entry.key;
      final index = managedIndex(apps, name);
      if (index != -1 && apps[index]['detached'].single == entry.value) {
        continue;
      }
      final result = await _json(
        '/api/apps',
        data: {
          // Older hosts require this key even when there are no commands.
          'prep-cmd': const [],
          if (index != -1) ...apps[index],
          'index': index,
          'name': name,
          'openpelo': 1,
          'detached': [entry.value],
        },
      );
      if (!_succeeded(result['status'])) {
        throw SunshineException('Sunshine could not save $name.');
      }
      // Sunshine sorts by name on each save, invalidating the old indices.
      apps = await _apps();
      final saved = managedIndex(apps, name);
      if (saved == -1 || apps[saved]['detached'].single != entry.value) {
        throw SunshineException(
          'Sunshine did not retain the launch command for $name.',
        );
      }
    }
    return ids;
  }

  // Legacy Sunshine serializes scalar values as strings in both the API
  // and apps.json. Accept only the exact representations it writes.
  static bool _succeeded(Object? status) => status == true || status == 'true';

  Future<List<Map<String, dynamic>>> _apps() async {
    final apps = (await _json('/api/apps'))['apps'];
    if (apps is! List ||
        apps.any(
          (app) => app is! Map<String, dynamic> || app['name'] is! String,
        )) {
      throw const SunshineException(
        'Sunshine returned an invalid application list.',
      );
    }
    return apps.cast<Map<String, dynamic>>();
  }

  // Sunshine src/process.cpp, calculate_app_id. Covers and duplicate IDs
  // change this calculation, so never guess an ID for such an entry.
  static int appId(String name) =>
      getCrc32(utf8.encode(name)).toSigned(32).abs();

  static int managedIndex(List<Map<String, dynamic>> apps, String name) {
    final id = appId(name);
    if (id < 1 || id > 0x7fffffff) {
      throw SunshineException('Unsupported Sunshine application ID for $name.');
    }
    var index = -1;
    for (final (i, app) in apps.indexed) {
      final other = app['name'] as String;
      if (appId(other) != id) continue;
      final detached = app['detached'];
      final owner = app['openpelo'];
      final managed = owner == '1' || (owner is int && owner == 1);
      final elevated = app['elevated'] ?? false;
      if (other != name ||
          index != -1 ||
          !managed ||
          (app['image-path'] ?? '') != '' ||
          (app['cmd'] ?? '') != '' ||
          (elevated != false && elevated != 'false') ||
          detached is! List ||
          detached.length != 1 ||
          detached.single is! String) {
        throw SunshineException(
          'A custom or duplicate Sunshine app conflicts with $name. '
          'Rename the conflicting entry in Sunshine and try again.',
        );
      }
      index = i;
    }
    return index;
  }

  Future<void> pair(String pin) async {
    if (!RegExp(r'^[0-9]{4}$').hasMatch(pin)) {
      throw const SunshineException(
        'Enter the four-digit PIN shown by Moonlight.',
      );
    }
    final id = await _pairingId();
    final result = await _json(
      '/api/pin',
      data: {'pairing_id': ?id, 'pin': pin, 'name': 'Peloton'},
    );
    if (!_succeeded(result['status'])) {
      throw const SunshineException(
        'Pairing failed. Request a new PIN in Moonlight.',
      );
    }
  }

  Future<String?> _pairingId() async {
    try {
      final pending = (await _json('/api/pin'))['pairings'];
      if (pending is List && pending.isEmpty) {
        throw const SunshineException(
          'Select this computer in Moonlight to request a new PIN.',
        );
      }
      if (pending is List && pending.length > 1) {
        throw const SunshineException(
          'Multiple pairing requests. Select the Peloton on Sunshine’s PIN page.',
        );
      }
      if (pending case [
        {'id': String value},
      ] when RegExp(r'^[a-fA-F0-9]{32}$').hasMatch(value)) {
        return value;
      }
      throw const SunshineException(
        'Invalid pairing request. Restart pairing in Moonlight.',
      );
    } on SunshineException catch (error) {
      // Older Sunshine versions only implement POST /api/pin.
      if (error.statusCode == 404) return null;
      rethrow;
    }
  }

  Future<Map<String, dynamic>> _json(
    String path, {
    Map<String, dynamic>? data,
  }) async {
    final body = await _request(path, data: data);
    try {
      final value = jsonDecode(body);
      if (value is Map<String, dynamic>) return value;
    } on FormatException {
      // The server can echo sensitive data. Never include its response in errors.
    }
    throw const SunshineException('Sunshine returned an unexpected response.');
  }

  Future<String> _request(String path, {Map<String, dynamic>? data}) async {
    final publicInfo = path == '/serverinfo';
    final url = publicInfo
        ? Uri.http('127.0.0.1:47989', path)
        : Uri.https('127.0.0.1:47990', path);
    final request = http.Request(data == null ? 'GET' : 'POST', url)
      ..followRedirects = false;
    // Sunshine docs/api.md permits native clients using Basic auth on every
    // request. Only browser requests with Origin/Referer may need a CSRF token.
    if (!publicInfo) request.headers['authorization'] = _authorization;
    if (data != null) {
      request.headers['content-type'] = 'application/json';
      request.bodyBytes = utf8.encode(jsonEncode(data));
    }
    try {
      final response = await _client
          .send(request)
          .then(http.Response.fromStream)
          .timeout(Duration(seconds: path == '/api/pin' ? 30 : 10));
      final status = response.statusCode;
      if (status == 401 || status == 403) {
        throw const SunshineException(
          'Check your Sunshine username and password.',
        );
      }
      if (status >= 300 && status < 400) {
        throw const SunshineException(
          'Finish creating your account in the Sunshine Web UI.',
        );
      }
      if (status != 200) {
        throw SunshineException(
          'Sunshine returned HTTP $status. Check the Sunshine Web UI.',
          statusCode: status,
        );
      }
      return utf8.decode(response.bodyBytes);
    } on SunshineException {
      rethrow;
    } on Exception {
      throw SunshineException(
        'Cannot reach Sunshine on this computer. Check that it is running on port ${url.port}.',
      );
    }
  }
}
