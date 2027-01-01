import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/device_model.dart';
import '../providers/app_provider.dart';
import '../screens/wireless_connect_screen.dart';
import '../services/android_mirror_shortcut.dart';
import 'screen_mirror_dialog.dart';

Future<void> showAndroidMirrorDialog(BuildContext context) async {
  final app = context.read<AppProvider>();
  var restoreLocal = false;

  // Simply opening a launcher shortcut must not enable remote connections.
  // Temporarily enable them only after the user chooses a connection action.
  void enableConnections() {
    if (app.usingLocalDevice) {
      restoreLocal = true;
      app.setLocalTarget(false, remember: false);
    }
  }

  try {
    await showDialog<void>(
      context: context,
      builder: (_) => _AndroidMirrorDialog(
        enableConnections: enableConnections,
        restoringLocal: () => restoreLocal,
      ),
    );
  } finally {
    if (restoreLocal && context.mounted) {
      app.setLocalTarget(true, remember: false);
    }
  }
}

class _AndroidMirrorDialog extends StatefulWidget {
  const _AndroidMirrorDialog({
    required this.enableConnections,
    required this.restoringLocal,
  });

  final VoidCallback enableConnections;
  final bool Function() restoringLocal;

  @override
  State<_AndroidMirrorDialog> createState() => _AndroidMirrorDialogState();
}

class _AndroidMirrorDialogState extends State<_AndroidMirrorDialog> {
  bool _checking = false;
  String? _connectionError;
  bool _pinning = false;
  String? _pinMessage;

  Future<void> _pin() async {
    setState(() => _pinning = true);
    final message = await AndroidMirrorShortcut.pin();
    if (mounted) {
      setState(() {
        _pinMessage = message;
        _pinning = false;
      });
    }
  }

  Future<void> _checkSaved([String? address]) async {
    final app = context.read<AppProvider>();
    if (app.isBusy || _checking) return;
    setState(() {
      _checking = true;
      _connectionError = null;
    });
    widget.enableConnections();
    try {
      if (address == null) {
        await app.refresh();
      } else {
        await app.retryRememberedWireless(address);
        if (!app.devices.any(
          (d) => app.verifiedWirelessAddressFor(d) == address,
        )) {
          _connectionError =
              'Couldn’t verify the device at $address. Turn on Wireless debugging or use New Wi-Fi to find it again.';
        }
      }
    } finally {
      if (mounted) setState(() => _checking = false);
    }
  }

  void _connect() {
    if (context.read<AppProvider>().isBusy) return;
    setState(() => _connectionError = null);
    widget.enableConnections();
    Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => const WirelessConnectScreen()),
    );
  }

  void _mirror(DeviceModel target) {
    final app = context.read<AppProvider>();
    if (app.isBusy || app.usingLocalDevice || !app.devices.contains(target)) {
      return;
    }
    if (app.selectedDevice != target) app.selectDevice(target);
    showDialog<void>(
      context: context,
      builder: (context) {
        // Discovery may have changed the selection since the tap. The viewer
        // snapshots the selection on mount and tracks changes from there.
        if (!app.usingLocalDevice &&
            app.selectedDevice == target &&
            app.devices.contains(target)) {
          return const ScreenMirrorDialog();
        }
        return AlertDialog(
          title: const Text('Connection changed'),
          content: const Text('Choose your Android device again.'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Back'),
            ),
          ],
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppProvider>();
    final theme = Theme.of(context);
    final disabled = app.isBusy || _checking;
    // A Wi-Fi attempt can outlive the connection page. setLocalTarget cannot
    // restore the Peloton as the install target while an operation is busy.
    final canClose = !_checking && !(widget.restoringLocal() && app.isBusy);
    final connected = app.devices.where(
      (device) =>
          !app.usingLocalDevice &&
          !_checking &&
          device.status == 'device' &&
          device.transport != 'local' &&
          (device.identityKey == null ||
              device.identityKey != app.localDevice?.identityKey),
    );
    final saved = app.rememberedWirelessAddresses.where(
      (ip) => !app.devices.any((device) => device.ip == ip),
    );
    return PopScope(
      canPop: canClose,
      child: AlertDialog(
        scrollable: true,
        title: const Text('Mirror Android'),
        content: SizedBox(
          width: 490,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'View and control a phone or tablet from this display. Audio stays on the source device.',
              ),
              const SizedBox(height: 16),
              if (connected.isNotEmpty) ...[
                Text(
                  'Choose a device to mirror',
                  style: theme.textTheme.titleMedium,
                ),
                const SizedBox(height: 8),
              ],
              for (final device in connected)
                Card(
                  key: ValueKey(device),
                  margin: const EdgeInsets.only(bottom: 12),
                  child: ListTile(
                    title: Text(device.name ?? 'Android device'),
                    subtitle: Text(device.serial),
                    trailing: const Icon(Icons.cast_rounded),
                    onTap: disabled ? null : () => _mirror(device),
                  ),
                ),
              if (!canClose)
                const LinearProgressIndicator()
              else if (app.usingLocalDevice && app.devices.isNotEmpty)
                FilledButton.icon(
                  onPressed: disabled ? null : _checkSaved,
                  icon: const Icon(Icons.refresh_rounded),
                  label: const Text('Check saved devices'),
                )
              else if (!app.usingLocalDevice &&
                  connected.isEmpty &&
                  saved.isEmpty)
                const Text('No device connected. Tap New Wi-Fi to connect.'),
              for (final address in saved)
                OutlinedButton.icon(
                  onPressed: disabled ? null : () => _checkSaved(address),
                  icon: const Icon(Icons.wifi_rounded),
                  label: Text('Reconnect to $address'),
                ),
              if (_connectionError case final message?)
                Text(message, style: TextStyle(color: theme.colorScheme.error)),
              const SizedBox(height: 12),
              Text('Connect over Wi-Fi', style: theme.textTheme.titleMedium),
              const SizedBox(height: 6),
              const Text(
                '1. Join the same trusted Wi-Fi on both devices.\n\n'
                '2. On your Android 11+ phone or tablet, open Developer options → Wireless debugging. For a new connection, tap Pair device with pairing code.\n\n'
                '3. Tap New Wi-Fi here. Choose your device and enter the code if prompted. Tap Done when connected.',
              ),
              const SizedBox(height: 12),
              Text(
                'Pairing grants debugging access. Turn off Wireless debugging after your ride. Some apps block screen capture.',
                style: theme.textTheme.bodySmall,
              ),
              const SizedBox(height: 12),
              FilledButton.icon(
                onPressed: disabled ? null : _connect,
                icon: const Icon(Icons.wifi_rounded),
                label: const Text('New Wi-Fi'),
              ),
            ],
          ),
        ),
        actions: [
          if (_pinMessage != null)
            Semantics(liveRegion: true, child: Text(_pinMessage!)),
          TextButton.icon(
            onPressed: _pinning ? null : _pin,
            icon: const Icon(Icons.add_to_home_screen_rounded),
            label: const Text('Add shortcut'),
          ),
          TextButton(
            onPressed: canClose ? () => Navigator.pop(context) : null,
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }
}
