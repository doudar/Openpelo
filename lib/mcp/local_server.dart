import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:mcp_dart/mcp_dart.dart';

import 'server_settings.dart';

typedef McpServerFactory = McpServer Function(bool Function() active);

/// All transports share one operation lock, including stateless requests.
class LocalMcpServer extends ChangeNotifier {
  StreamableMcpServer? _server;
  String? _token;
  bool _disposed = false;
  bool _enabled = false;
  String? _error;

  bool _transition = false;
  bool _control = false;
  String? _operation;

  bool get enabled => _enabled;
  String? get error => _error;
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

  Future<void> restore({
    required McpServerFactory createServer,
    int port = 4768,
  }) => _open(createServer, port);

  Future<void> start({
    required bool allowControl,
    required McpServerFactory createServer,
    int port = 4768,
  }) => _open(createServer, port, allowControl: allowControl);

  Future<void> _open(
    McpServerFactory createServer,
    int port, {
    bool? allowControl,
  }) async {
    if (_disposed || running || _transition) return;
    _transition = true;
    _error = null;
    _changed();
    try {
      final restoring = allowControl == null;
      if (restoring) {
        _enabled = await McpServerSettings.isEnabled();
        if (!_enabled || _disposed) return;
      }
      final settings = restoring
          ? await McpServerSettings.load()
          : McpServerSettings.create(allowControl);
      if (_disposed) return;
      final token = settings.token;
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
      try {
        // Accept requests only after a successful bind and durable save.
        if (_disposed) return;
        if (!restoring) await settings.save();
        if (_disposed) return;
        _server = server;
        _enabled = true;
        _control = settings.allowControl;
        _token = token;
      } finally {
        if (_server != server) await server.stop();
      }
    } on SocketException {
      _error =
          'Could not listen on 127.0.0.1:$port. Check whether another instance is running.';
    } catch (_) {
      _error =
          'Could not access the saved MCP settings. Unlock your desktop keyring and try again.';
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

  /// An explicit stop revokes access. Closing OpenPelo only drops the listener.
  Future<void> stop() async {
    if (_disposed || _transition || !_enabled) return;
    _transition = true;
    _error = null;
    final closing = _close();
    _changed();
    try {
      await McpServerSettings.clear();
      _enabled = false;
    } catch (_) {
      _error =
          'Server stopped. Could not clear the saved settings. Unlock your desktop keyring and try Stop server again.';
    } finally {
      await closing;
      _transition = false;
      _changed();
    }
  }

  Future<void> _close() async {
    final server = _server;
    _server = null;
    _token = null;
    await server?.stop();
  }

  @override
  void dispose() {
    _disposed = true;
    unawaited(_close());
    super.dispose();
  }
}
