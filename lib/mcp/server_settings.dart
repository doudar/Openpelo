import 'dart:convert';
import 'dart:math';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Only the startup flag goes into ordinary preferences. Keeping the access
/// mode with its token prevents a preference edit from granting control.
class McpServerSettings {
  static const _enabledKey = 'mcp_server_enabled';
  static const _credentialKey = 'com.doudar.openpelo.mcp.v1';
  static const _storage = FlutterSecureStorage(
    // OpenPelo is also distributed outside the Mac App Store and runs
    // unsigned in development. Use the user's login keychain.
    mOptions: MacOsOptions(
      accountName: 'com.doudar.openpelo.mcp',
      usesDataProtectionKeychain: false,
    ),
  );

  final String token;
  final bool allowControl;
  const McpServerSettings._(this.token, this.allowControl);

  factory McpServerSettings.create(bool allowControl) {
    final random = Random.secure();
    final token = base64Url
        .encode(List.generate(32, (_) => random.nextInt(256)))
        .replaceAll('=', '');
    return McpServerSettings._(token, allowControl);
  }

  // Don't unlock a desktop keyring on startup for users who never enabled MCP.
  static Future<bool> isEnabled() async =>
      (await SharedPreferences.getInstance()).getBool(_enabledKey) == true;

  static Future<McpServerSettings> load() async {
    final value = await _storage.read(key: _credentialKey);
    if (value == null) throw const FormatException('MCP credential missing');
    if (jsonDecode(value) case {
      'token': final String token,
      'allowControl': final bool control,
    } when RegExp(r'^[A-Za-z0-9_-]{43}$').hasMatch(token)) {
      return McpServerSettings._(token, control);
    }
    throw const FormatException('MCP credential missing or invalid');
  }

  Future<void> save() async {
    final prefs = await SharedPreferences.getInstance();
    await _storage.write(
      key: _credentialKey,
      value: jsonEncode({'token': token, 'allowControl': allowControl}),
    );
    try {
      final stored = await load();
      if (stored.token != token ||
          stored.allowControl != allowControl ||
          !await prefs.setBool(_enabledKey, true)) {
        throw StateError('Could not persist MCP settings');
      }
    } catch (_) {
      await clear();
      rethrow;
    }
  }

  static Future<void> clear() async {
    // Disable startup even if the keyring has since been locked.
    final prefs = await SharedPreferences.getInstance();
    if (!await prefs.remove(_enabledKey)) {
      throw StateError('Could not disable MCP startup');
    }
    await _storage.delete(key: _credentialKey);
  }
}
