part of 'openpelo_tools.dart';

extension _DeviceTools on OpenPeloTools {
  Future<PelotonRestorePlan> _restorePlan(void Function() check) async {
    _require(app.selectedDevice!.isPeloton, 'Select a Peloton tablet.');
    final plan = await app.readPelotonRestorePlan(app.selectedDevice!);
    check();
    _require(plan != null, 'Could not read the tablet or its snapshot.');
    return plan!;
  }

  String _restoreId(PelotonRestoreItem item) =>
      '${item.action.name}:${item.target}';

  void _device() {
    _tool(
      'peloton_changes',
      'Compare built-in Peloton packages and the Home screen with the snapshot OpenPelo saved for this tablet. Saves a snapshot on this computer if none exists.',
      (a, check) async {
        final plan = await _restorePlan(check);
        return {
          'snapshot': plan.snapshot.readAt.toUtc().toIso8601String(),
          'items': [
            for (final item in plan.items)
              {
                'id': _restoreId(item),
                'action': item.label,
                // False means the snapshot already had it this way, which can
                // be normal. Leave those alone unless Peloton isn't working.
                'changedSinceSnapshot': item.changedSinceSnapshot,
              },
          ],
        };
      },
    );
    _tool(
      'restore_peloton',
      'Restore selected item IDs from peloton_changes. Prefer items with changedSinceSnapshot true.',
      (a, check) async {
        final ids = (a['items'] as List).cast<String>();
        // Read again after approval, so an old list can't change the tablet.
        final plan = await _restorePlan(check);
        final items = [
          for (final item in plan.items)
            if (ids.contains(_restoreId(item))) item,
        ];
        _require(
          items.length == ids.length,
          'The tablet changed. Run peloton_changes again.',
        );
        final results = await app.restorePeloton(app.selectedDevice!, items);
        if (results.length != items.length || results.containsValue(false)) {
          throw _ToolError('Restore incomplete. ${jsonEncode(results)}');
        }
        return {'restored': results.keys.toList()};
      },
      fields: {
        'items': JsonSchema.array(
          items: JsonSchema.string(minLength: 1, maxLength: 600),
          minItems: 1,
          maxItems: 64,
          uniqueItems: true,
        ),
      },
      confirm:
          'Restore these Peloton packages or the Home screen? Current settings for them are replaced.',
      destructive: true,
    );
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
      'Return a live screenshot of the selected tablet to the client as a PNG.',
      (a, check) async {
        final image = await app.getScreenShotBytes();
        _require(image != null && image.isNotEmpty, 'Screenshot unavailable.');
        return CallToolResult.fromContent([
          ImageContent(data: base64Encode(image!), mimeType: 'image/png'),
        ]);
      },
      write: true,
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
      write: true,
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
