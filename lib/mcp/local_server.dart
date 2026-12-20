import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:mcp_dart/mcp_dart.dart';

/// One session per explicit start. All transports share the same operation
/// lock, including stateless requests from different clients.
class LocalMcpServer extends ChangeNotifier {
  StreamableMcpServer? _server;
  String? _token;
  bool _disposed = false;
  bool _transition = false;
  bool _control = false;
  String? _operation;

  bool get running => _token != null;
  bool get transitioning => _transition;
  bool get control => running && _control;
  String? get operation => _operation;
  String? get token => _token;
  Uri? get endpoint =>
      running ? Uri.http('127.0.0.1:${_server!.boundPort}', '/mcp') : null;

  void _changed() {
    if (!_disposed) notifyListeners();
  }

  Future<void> start({
    required bool allowControl,
    required McpServer Function(bool Function() active) createServer,
    int port = 4768,
  }) async {
    if (_disposed || running || _transition) {
      throw StateError('Server unavailable');
    }
    _transition = true;
    _changed();
    try {
      final random = Random.secure();
      final token = base64Url
          .encode(List.generate(32, (_) => random.nextInt(256)))
          .replaceAll('=', '');
      bool active() => !_disposed && _token == token;
      final server = StreamableMcpServer(
        host: '127.0.0.1',
        port: port,
        allowedHosts: const {'127.0.0.1'},
        allowedOrigins: const {},
        enableJsonResponse: true,
        authenticator: (request) =>
            active() &&
            request.headers['origin'] == null &&
            request.headers.value(HttpHeaders.hostHeader) ==
                endpoint?.authority &&
            request.headers.value(HttpHeaders.authorizationHeader) ==
                'Bearer $token',
        serverFactory: (_) => createServer(active),
      );
      await server.start();
      if (_disposed) {
        await server.stop();
        return;
      }
      _server = server;
      _control = allowControl;
      _token = token;
    } finally {
      _transition = false;
      _changed();
    }
  }

  bool begin(String name) {
    if (!running || _operation != null) return false;
    _operation = name;
    _changed();
    return true;
  }

  void finish() {
    _operation = null;
    _changed();
  }

  Future<void> stop() async {
    final server = _server;
    if (server == null) return;
    _server = null;
    _token = null;
    _transition = true;
    _changed();
    try {
      await server.stop();
    } finally {
      _transition = false;
      _changed();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    unawaited(stop());
    super.dispose();
  }
}
