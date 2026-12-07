import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';

import '../services/usb_diagnostics.dart';

class UsbHelpDialog extends StatefulWidget {
  const UsbHelpDialog({super.key, required this.inspect});

  final Future<UsbDiagnostics> Function() inspect;

  @override
  State<UsbHelpDialog> createState() => _UsbHelpDialogState();
}

class _UsbHelpDialogState extends State<UsbHelpDialog> {
  UsbDiagnostics? _result;
  Timer? _poll;
  bool _checking = false;

  @override
  void initState() {
    super.initState();
    unawaited(_check());
    _poll = Timer.periodic(const Duration(seconds: 5), (_) => _check());
  }

  @override
  void dispose() {
    _poll?.cancel();
    super.dispose();
  }

  Future<void> _check() async {
    if (_checking) return;
    setState(() => _checking = true);
    try {
      final result = await widget.inspect();
      if (mounted) setState(() => _result = result);
    } catch (_) {
      if (mounted) {
        setState(
          () => _result = UsbDiagnostics(
            UsbDetection.unavailable,
            UsbAdbState.unavailable,
            isWindows: Platform.isWindows,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _checking = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final result = _result;
    final adb = result?.adb;
    final usb = result?.usb;
    final adbReady =
        adb == UsbAdbState.connected ||
        adb == UsbAdbState.unauthorized ||
        adb == UsbAdbState.offline;
    final steps = [
      _Step(
        '1',
        'USB detected',
        switch (usb) {
          UsbDetection.confirmed => 'Computer sees the target over USB.',
          UsbDetection.unconfirmed => 'Target USB device not confirmed.',
          UsbDetection.unavailable => 'USB hardware detection unavailable.',
          null => 'Checking for the tablet…',
        },
        good: usb == UsbDetection.confirmed,
        attention: result != null && usb != UsbDetection.confirmed,
      ),
      _Step(
        '2',
        'ADB available',
        switch (adb) {
          UsbAdbState.connected ||
          UsbAdbState.unauthorized ||
          UsbAdbState.offline => 'ADB sees the target over USB.',
          UsbAdbState.unconfirmed =>
            'USB ADB device found; target not confirmed.',
          UsbAdbState.unavailable => 'Could not check ADB.',
          UsbAdbState.missing => 'ADB does not list the target over USB.',
          null => 'Waiting for a USB check.',
        },
        good: adbReady,
        attention: result != null && usb == UsbDetection.confirmed && !adbReady,
      ),
      _Step(
        '3',
        'Connected',
        switch (adb) {
          UsbAdbState.connected => 'USB debugging approved and ready.',
          UsbAdbState.unauthorized => 'Approve on the tablet.',
          UsbAdbState.offline => 'ADB sees the tablet, but it is offline.',
          _ => 'Waiting for a USB ADB connection.',
        },
        good: adb == UsbAdbState.connected,
        attention:
            adb == UsbAdbState.unauthorized || adb == UsbAdbState.offline,
      ),
    ];
    final next = switch (adb) {
      UsbAdbState.connected => 'The tablet is ready over USB.',
      UsbAdbState.unauthorized =>
        'Unlock the tablet and accept its Allow USB debugging prompt.',
      UsbAdbState.offline =>
        'Unlock the tablet, reconnect the data cable, then check again.',
      UsbAdbState.unavailable =>
        'ADB could not run. Check ADB activity on the home screen for errors, then try again.',
      _ when usb == UsbDetection.confirmed =>
        'Check USB debugging in Developer Options. If it is missing, note the tablet model and OS build and export ADB activity from the home screen.',
      _ when result?.isWindows == true =>
        'Use a known-good USB data cable. In Windows Device Manager, check what appears or disappears as you plug and unplug the tablet. If USB debugging is missing, report the tablet model and OS build with the ADB activity log.',
      _ when result != null =>
        'Check your computer’s USB device list while plugging and unplugging the tablet. If USB debugging is missing, report the tablet model and OS build with the ADB activity log.',
      _ => 'Keep the tablet connected while OpenPelo checks.',
    };
    final wide =
        MediaQuery.sizeOf(context).width >= 700 &&
        MediaQuery.textScalerOf(context).scale(16) <= 20;
    return AlertDialog(
      title: const Text('USB Help'),
      scrollable: true,
      content: SizedBox(
        width: 660,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (result?.targetName case final name?)
              Text('Checking USB for $name.')
            else
              const Text('Each step turns green when confirmed.'),
            const SizedBox(height: 12),
            if (wide)
              IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (var i = 0; i < steps.length; i++) ...[
                      if (i > 0)
                        const SizedBox(
                          width: 25,
                          child: Icon(Icons.arrow_forward, size: 17),
                        ),
                      Expanded(child: steps[i]),
                    ],
                  ],
                ),
              )
            else
              Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (var i = 0; i < steps.length; i++) ...[
                    if (i > 0) const Icon(Icons.arrow_downward, size: 18),
                    steps[i],
                  ],
                ],
              ),
            const SizedBox(height: 16),
            Text('Next step', style: Theme.of(context).textTheme.titleSmall),
            const SizedBox(height: 4),
            Text(next),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Close'),
        ),
        OutlinedButton(
          onPressed: _checking ? null : _check,
          child: Text(_checking ? 'Checking…' : 'Check again'),
        ),
      ],
    );
  }
}

class _Step extends StatelessWidget {
  const _Step(
    this.number,
    this.title,
    this.detail, {
    required this.good,
    required this.attention,
  });

  final String number;
  final String title;
  final String detail;
  final bool good;
  final bool attention;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    final tone = good
        ? (dark ? const Color(0xff91e7ad) : const Color(0xff176735))
        : attention
        ? (dark ? const Color(0xffffd587) : const Color(0xff815400))
        : theme.colorScheme.onSurfaceVariant;
    final status = good
        ? 'Confirmed'
        : attention
        ? 'Check this step'
        : 'Waiting';
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: tone.withValues(alpha: good || attention ? 0.12 : 0.06),
        border: Border.all(color: tone.withValues(alpha: 0.45)),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text('$number  $title', style: theme.textTheme.titleSmall),
          const SizedBox(height: 6),
          Text(
            status,
            style: theme.textTheme.labelMedium?.copyWith(color: tone),
          ),
          const SizedBox(height: 6),
          Text(detail),
        ],
      ),
    );
  }
}
