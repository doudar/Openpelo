part of 'openpelo_tools.dart';

extension _DeviceTools on OpenPeloTools {
  void _device() {
    _tool(
      'device_report',
      'Read hardware, storage, launcher, Peloton service states and third-party versions and installers.',
      (a, check) async {
        final report = await app.readDeviceReport(app.selectedDevice!);
        return {
          'details': report.details,
          'services': report.services,
          'apps': report.apps,
        };
      },
    );
    _tool(
      'preview_report',
      'Show a fresh device report in OpenPelo for review and optional text export.',
      (a, check) async {
        previewReport(app.selectedDevice!);
        return true;
      },
      write: true,
    );
    _tool(
      'developer_settings',
      'Enable stay-awake while charging or Wireless debugging (API 30+).',
      (a, check) async {
        final wireless = a['setting'] == 'wireless_debugging';
        _require(
          !wireless || (app.selectedDevice!.apiLevel ?? 0) >= 30,
          'Use enable_wifi_via_usb on older tablets.',
        );
        final steps = await app.enableDeveloperSettings(
          serial: a['serial'],
          wirelessDebugging: wireless,
          stayAwake: !wireless,
        );
        _require(
          steps.isNotEmpty && steps.values.every((ok) => ok),
          'Developer setting failed.',
        );
        return {'steps': steps};
      },
      fields: {
        'setting': JsonSchema.string(
          enumValues: ['wireless_debugging', 'stay_awake'],
        ),
      },
      confirm: 'Enable this Android developer setting?',
    );
    _tool(
      'builtin_netflix',
      'Enable built-in Netflix support or restore plugin and Netflix defaults.',
      (a, check) async {
        final steps = await app.setBuiltinNetflixEnabled(a['enabled']);
        if (steps.isEmpty || steps.containsValue(false)) {
          throw _ToolError('Netflix update incomplete. ${jsonEncode(steps)}');
        }
        return {'steps': steps};
      },
      fields: {'enabled': _flag},
      confirm:
          'Apply Netflix changes? Enabling disables the Peloton plugin. Restoring resets defaults and can replace custom settings.',
      destructive: true,
    );

    _tool(
      'get_rotation',
      'Read display rotation (0–3 quarter turns) and auto-rotate.',
      (a, check) async {
        final rotation = await app.getRotation();
        check();
        return {'rotation': rotation, 'auto': await app.getAutoRotation()};
      },
    );
    _tool(
      'set_rotation',
      'Set rotation in quarter turns (0–3) or enable auto-rotate.',
      (a, check) async {
        if (a['mode'] == 'auto') return app.setAutoRotation(true);
        return app.setRotation(int.parse(a['mode']));
      },
      fields: {
        'mode': JsonSchema.string(enumValues: ['auto', '0', '1', '2', '3']),
      },
      write: true,
    );

    _tool(
      'screenshot',
      'Return a live tablet screenshot as a PNG image.',
      (a, check) async {
        final image = await app.getScreenShotBytes();
        _require(image != null && image.isNotEmpty, 'Screenshot unavailable.');
        return CallToolResult.fromContent([
          ImageContent(data: base64Encode(image!), mimeType: 'image/png'),
        ]);
      },
      confirm:
          'Share the tablet screen with the MCP client? Sensitive content may be visible.',
    );
    _tool(
      'save_screenshot',
      'Save the tablet screenshot in the configured desktop folder.',
      (a, check) async => app.takeScreenshot(),
      confirm: 'Save a tablet screenshot on this computer?',
    );
    _tool(
      'mirror_screen',
      'Open the live screen viewer and controls in OpenPelo.',
      (a, check) async {
        openMirror();
        return true;
      },
      confirm: 'Open the live screen viewer on this desktop?',
    );
    _tool(
      'record_screen',
      'Start or stop a tablet recording. Stopping saves the video locally.',
      (a, check) async {
        final start = a['action'] == 'start';
        _require(
          start
              ? !app.isRecording
              : app.isRecording && app.recordingSerial == a['serial'],
          'Recording state or tablet changed.',
        );
        return app.toggleRecording();
      },
      fields: {
        'action': JsonSchema.string(enumValues: ['start', 'stop']),
      },
      confirm:
          'Change screen recording? Video is saved on this computer when stopped.',
    );

    final pixel = JsonSchema.integer(
      minimum: 0,
      maximum: 32767,
      description: 'Native display pixels.',
    );
    _tool(
      'tap',
      'Tap native screen coordinates.',
      (a, check) async => app.tapScreen(a['x'], a['y']),
      fields: {'x': pixel, 'y': pixel},
      write: true,
    );
    _tool(
      'swipe',
      'Swipe between two screen coordinates.',
      (a, check) async => app.swipeScreen(
        a['x1'],
        a['y1'],
        a['x2'],
        a['y2'],
        durationMs: a['durationMs'] ?? 350,
      ),
      fields: {
        'x1': pixel,
        'y1': pixel,
        'x2': pixel,
        'y2': pixel,
        'durationMs': JsonSchema.integer(minimum: 1, maximum: 5000),
      },
      optional: {'durationMs'},
      write: true,
    );
    _tool(
      'navigation',
      'Press an Android navigation button.',
      (a, check) async => switch (a['key']) {
        'back' => app.pressBack(),
        'home' => app.pressHome(),
        'recents' => app.pressRecents(),
        _ => throw const _ToolError('Unknown button.'),
      },
      fields: {
        'key': JsonSchema.string(enumValues: ['back', 'home', 'recents']),
      },
      write: true,
    );
    _tool(
      'recent_activity',
      'Read recent desktop ADB activity. May contain private information for multiple devices.',
      (a, check) async {
        final count = (a['limit'] ?? 25) as int;
        return {
          'entries': [
            for (final row in app.logs.reversed.take(count).toList().reversed)
              {'time': row.timestamp, 'tag': row.tag, 'message': row.message},
          ],
        };
      },
      targeted: false,
      fields: {'limit': JsonSchema.integer(minimum: 1, maximum: 100)},
      optional: {'limit'},
      confirm:
          'Share recent raw ADB activity across devices with the client? It may include addresses, serials and file names.',
    );
    _tool(
      'export_activity',
      'Open the desktop save dialog for the current ADB log.',
      (a, check) async => await app.exportAdbActivity() != null,
      targeted: false,
      confirm: 'Save raw ADB activity for all devices to a local file?',
    );
  }
}
