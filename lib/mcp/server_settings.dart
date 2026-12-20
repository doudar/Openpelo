import 'package:shared_preferences/shared_preferences.dart';

/// A missing mode means off. The earlier token-protected startup flag did
/// not grant access to every local app, so it must not start this listener.
enum McpAccess {
  readOnly,
  control;

  static const _key = 'mcp_local_access_mode';

  static Future<McpAccess?> load() async {
    final prefs = await SharedPreferences.getInstance();
    final mode = prefs.get(_key);
    return values.where((access) => access.name == mode).firstOrNull;
  }

  Future<void> save() async {
    final prefs = await SharedPreferences.getInstance();
    if (!await prefs.setString(_key, name)) {
      throw StateError('Could not save MCP access mode');
    }
  }

  static Future<void> clear() async {
    final prefs = await SharedPreferences.getInstance();
    if (!await prefs.remove(_key)) {
      throw StateError('Could not disable MCP startup');
    }
  }
}
