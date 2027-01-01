import 'dart:io';

import 'package:flutter/material.dart';

typedef WirelessDetails = ({
  String ip,
  String pairingPort,
  String code,
  String connectionPort,
});

class WirelessConnectionDialog extends StatefulWidget {
  const WirelessConnectionDialog({
    super.key,
    required this.manual,
    this.ip = '',
    this.pairingPort = '',
    this.connectionPort = '',
    this.deviceName,
  });

  final bool manual;
  final String ip;
  final String pairingPort;
  final String connectionPort;
  final String? deviceName;

  @override
  State<WirelessConnectionDialog> createState() =>
      _WirelessConnectionDialogState();
}

class _WirelessConnectionDialogState extends State<WirelessConnectionDialog> {
  final _form = GlobalKey<FormState>();
  late String _ip = widget.ip.trim();
  late String _pairingPort = widget.pairingPort.trim();
  late String _connectionPort = widget.connectionPort.trim();
  String _code = '';
  bool _submitted = false;

  bool get _pairing =>
      !widget.manual || _pairingPort.isNotEmpty || _code.isNotEmpty;

  bool get _pairOnly => widget.manual && _pairing && _connectionPort.isEmpty;

  String? _validateAddress(String? value) {
    final host = value?.trim() ?? '';
    if (InternetAddress.tryParse(host)?.type == InternetAddressType.IPv4) {
      return null;
    }
    // Manual ADB connections also accept hostnames such as tablet.local.
    final label = RegExp(r'^[a-zA-Z0-9](?:[a-zA-Z0-9-]*[a-zA-Z0-9])?$');
    if (host.contains(RegExp('[a-zA-Z]')) &&
        host.split('.').every(label.hasMatch)) {
      return null;
    }
    return 'Enter the tablet’s IP address or hostname.';
  }

  String? _validatePort(String port, {required bool optional}) {
    if (optional && port.isEmpty) return null;
    final number = RegExp(r'^[0-9]{1,5}$').hasMatch(port) ? int.parse(port) : 0;
    if (number < 1 || number > 65535) {
      return 'Enter a port from 1 to 65535.';
    }
    return null;
  }

  void _submit() {
    final invalid = _form.currentState!.validateGranularly();
    if (invalid.isNotEmpty) {
      setState(() => _submitted = true);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) Scrollable.ensureVisible(invalid.first.context);
      });
      return;
    }
    Navigator.pop<WirelessDetails>(context, (
      ip: _ip,
      pairingPort: _pairingPort,
      code: _code,
      connectionPort: _connectionPort,
    ));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final name = widget.deviceName?.trim() ?? '';
    final hintStyle = theme.textTheme.bodyMedium?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );

    Widget portHint(IconData icon, String text) => Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 18, color: theme.colorScheme.onSurfaceVariant),
          const SizedBox(width: 8),
          Expanded(child: Text(text, style: hintStyle)),
        ],
      ),
    );

    return AlertDialog(
      scrollable: true,
      insetPadding: const EdgeInsets.all(16),
      title: Text(widget.manual ? 'Manual connection' : 'Pair device'),
      content: SizedBox(
        width: widget.manual ? 440 : 360,
        child: Form(
          key: _form,
          autovalidateMode: _submitted
              ? AutovalidateMode.onUserInteraction
              : AutovalidateMode.disabled,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (widget.manual) ...[
                const Text(
                  'Leave Pairing Port and Pairing Code blank to reconnect.',
                ),
                const SizedBox(height: 16),
                TextFormField(
                  initialValue: widget.ip,
                  decoration: const InputDecoration(
                    labelText: 'IP Address',
                    helperText: 'Use the tablet’s address before the colon.',
                    helperMaxLines: 3,
                    errorMaxLines: 3,
                  ),
                  autofocus: _ip.isEmpty,
                  keyboardType: TextInputType.url,
                  textInputAction: TextInputAction.next,
                  autocorrect: false,
                  onChanged: (value) => _ip = value.trim(),
                  validator: _validateAddress,
                ),
                const SizedBox(height: 18),
                Text('New pairing', style: theme.textTheme.titleSmall),
                const SizedBox(height: 4),
                Text(
                  'Open Wireless debugging → Pair device with pairing code. '
                  'The number after the colon is the pairing port. '
                  'Use the six-digit code from the same pop-up.',
                  style: hintStyle,
                ),
                const SizedBox(height: 12),
                TextFormField(
                  initialValue: widget.pairingPort,
                  decoration: const InputDecoration(
                    labelText: 'Pairing Port',
                    errorMaxLines: 2,
                  ),
                  keyboardType: TextInputType.number,
                  textInputAction: TextInputAction.next,
                  onChanged: (value) =>
                      setState(() => _pairingPort = value.trim()),
                  validator: (_) =>
                      _validatePort(_pairingPort, optional: !_pairing),
                ),
              ] else ...[
                if (name.isNotEmpty && name != _ip)
                  Text(name, style: theme.textTheme.titleMedium),
                Text(
                  _ip,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 12),
                const Text('Enter the six-digit code shown on the tablet.'),
              ],
              const SizedBox(height: 14),
              TextFormField(
                decoration: const InputDecoration(
                  labelText: 'Pairing Code',
                  errorMaxLines: 2,
                ),
                autofocus: !widget.manual,
                autocorrect: false,
                enableSuggestions: false,
                style: widget.manual
                    ? null
                    : theme.textTheme.titleLarge?.copyWith(letterSpacing: 4),
                keyboardType: TextInputType.number,
                textInputAction: widget.manual
                    ? TextInputAction.next
                    : TextInputAction.done,
                onFieldSubmitted: widget.manual ? null : (_) => _submit(),
                onChanged: (value) => setState(() => _code = value.trim()),
                validator: (_) =>
                    !_pairing || RegExp(r'^[0-9]{6}$').hasMatch(_code)
                    ? null
                    : 'Enter the six-digit pairing code.',
              ),
              if (widget.manual) ...[
                const Divider(height: 32),
                TextFormField(
                  initialValue: widget.connectionPort,
                  decoration: const InputDecoration(
                    labelText: 'Connection Port',
                    errorMaxLines: 2,
                  ),
                  keyboardType: TextInputType.number,
                  textInputAction: TextInputAction.done,
                  onFieldSubmitted: (_) => _submit(),
                  onChanged: (value) =>
                      setState(() => _connectionPort = value.trim()),
                  validator: (_) => !_pairing && _connectionPort.isEmpty
                      ? 'Enter the connection port to reconnect.'
                      : _validatePort(_connectionPort, optional: _pairing),
                ),
                portHint(
                  Icons.wifi,
                  'On the main Wireless debugging screen, use the number '
                  'after the colon in “IP address & port”.',
                ),
                portHint(
                  Icons.usb,
                  'Use 5555 after setup with “Pair using USB”.',
                ),
                portHint(
                  Icons.schedule,
                  'Leave Connection Port blank only to pair now and connect later.',
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _submit,
          child: Text(_pairOnly ? 'Pair only' : 'Connect'),
        ),
      ],
    );
  }
}
