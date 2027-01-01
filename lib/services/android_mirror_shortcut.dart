import 'dart:async';

import 'package:flutter/services.dart';

/// The launcher can ask to open the chooser. It cannot supply a device or
/// initiate a connection, even via a forged intent to the exported activity.
abstract final class AndroidMirrorShortcut {
  static const _channel = MethodChannel('com.doudar.openpelo/mirrorShortcut');

  static void listen(void Function() openChooser) {
    Future<void> consumeLaunch() async {
      if (await _channel.invokeMethod<bool>('consumeLaunch') == true) {
        openChooser();
      }
    }

    _channel.setMethodCallHandler((call) async {
      if (call.method == 'launch') await consumeLaunch();
    });
    // A cold launch can arrive before the Flutter method handler is installed.
    unawaited(consumeLaunch());
  }

  static void stopListening() => _channel.setMethodCallHandler(null);

  static Future<String> pin() async {
    try {
      return switch (await _channel.invokeMethod<String>('pin')) {
        'requested' => 'Confirm the shortcut on your home screen.',
        'pinned' => 'Mirror Android is already on your home screen.',
        'unsupported' =>
          'This launcher can’t add shortcuts. Open Mirror Android in OpenPelo instead.',
        _ => 'Couldn’t add the shortcut. Try again.',
      };
    } on PlatformException {
      return 'Couldn’t add the shortcut. Try again.';
    }
  }
}
