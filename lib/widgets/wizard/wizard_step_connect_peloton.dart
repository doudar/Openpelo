import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../models/device_model.dart';
import '../../providers/app_provider.dart';
import '../../screens/wireless_connect_screen.dart';
import '../../services/usb_diagnostics.dart';
import '../../theme/app_theme.dart';
import 'wizard_device_notice.dart';
import 'wizard_media_card.dart';

class WizardStepConnectPeloton extends StatefulWidget {
  final VoidCallback onBack;
  final VoidCallback onNext;
  final bool? isAndroidOverride;

  const WizardStepConnectPeloton({
    super.key,
    required this.onBack,
    required this.onNext,
    this.isAndroidOverride,
  });

  @override
  State<WizardStepConnectPeloton> createState() =>
      _WizardStepConnectPelotonState();
}

class _WizardStepConnectPelotonState extends State<WizardStepConnectPeloton> {
  UsbDiagnostics? _diagnostics;
  Timer? _pollTimer;
  bool _checking = false;
  String? _lastObservedSerial;

  bool get _isAndroid => widget.isAndroidOverride ?? Platform.isAndroid;

  @override
  void initState() {
    super.initState();
    if (!_isAndroid) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        unawaited(_runDiagnostics());
      });
      _pollTimer = Timer.periodic(const Duration(seconds: 4), (_) {
        if (mounted) unawaited(_runDiagnostics());
      });
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final provider = Provider.of<AppProvider>(context);
    final currentSerial = provider.selectedDevice?.serial;
    if (currentSerial != _lastObservedSerial) {
      _lastObservedSerial = currentSerial;
      _diagnostics = null;
      if (!_isAndroid && provider.selectedDevice?.transport != 'wifi') {
        unawaited(_runDiagnostics());
      }
    }
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    super.dispose();
  }

  Future<void> _runDiagnostics() async {
    if (_isAndroid || _checking || !mounted) return;
    final provider = context.read<AppProvider>();
    if (provider.selectedDevice?.transport == 'wifi') return;
    final serial = provider.selectedDevice?.serial;
    bool current() => mounted && provider.selectedDevice?.serial == serial;
    setState(() => _checking = true);
    try {
      final result = await provider.inspectWizardUsbConnection();
      if (current()) setState(() => _diagnostics = result);
    } catch (_) {
      if (current()) {
        setState(
          () => _diagnostics = UsbDiagnostics(
            UsbDetection.unavailable,
            UsbAdbState.unavailable,
            isWindows: Platform.isWindows,
          ),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _checking = false);
        // The selection changed during the check, so its result was dropped.
        if (!current()) unawaited(_runDiagnostics());
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<AppProvider>();
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final selectedDevice = provider.selectedDevice;
    final canAdvance = selectedDevice != null;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 960),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      'Step 2: Plug In & Authorize Connection',
                      style: theme.textTheme.titleLarge?.copyWith(
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'Connect a data-capable USB cable to your Peloton tablet (or pair via Wi-Fi ADB) and tap Allow on the tablet.',
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: colorScheme.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 16),

                    if (selectedDevice != null &&
                        !selectedDevice.isPeloton) ...[
                      WizardDeviceNotice(device: selectedDevice),
                      const SizedBox(height: 16),
                    ],

                    // Live Connection Checklist Card (placed high so status feedback is always visible)
                    _buildLiveChecklistCard(context, provider, selectedDevice),
                    const SizedBox(height: 16),

                    // Port comparison & Data cable diagram + Authorize prompt
                    LayoutBuilder(
                      builder: (context, constraints) {
                        final wide = constraints.maxWidth >= 780;
                        final portsCard = Card(
                          margin: EdgeInsets.zero,
                          child: Padding(
                            padding: const EdgeInsets.all(16),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  '1. Plug Into the Correct Data Port',
                                  style: theme.textTheme.titleMedium?.copyWith(
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                const SizedBox(height: 6),
                                Text(
                                  'Peloton Bike uses Micro-USB. Peloton Bike+ uses the USB-C data port on the back of the touchscreen (keep power plugged into the separate power port).',
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: colorScheme.onSurfaceVariant,
                                  ),
                                ),
                                const SizedBox(height: 10),
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 12,
                                    vertical: 8,
                                  ),
                                  decoration: BoxDecoration(
                                    color: colorScheme.tertiaryContainer
                                        .withValues(alpha: 0.65),
                                    borderRadius: BorderRadius.circular(8),
                                    border: Border.all(
                                      color: AppColors.warning.withValues(
                                        alpha: 0.5,
                                      ),
                                    ),
                                  ),
                                  child: Row(
                                    children: [
                                      const Icon(
                                        Icons.cable,
                                        size: 18,
                                        color: AppColors.warning,
                                      ),
                                      const SizedBox(width: 8),
                                      Expanded(
                                        child: Text(
                                          'Use a data-transfer USB cable — charge-only cables carry power without data and fail silently.',
                                          style: theme.textTheme.bodySmall
                                              ?.copyWith(
                                                fontWeight: FontWeight.w700,
                                                color: colorScheme
                                                    .onTertiaryContainer,
                                              ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                const SizedBox(height: 12),
                                const WizardMediaCard(
                                  assetPath:
                                      'assets/wizard/peloton_ports_comparison.webp',
                                  altText:
                                      'Peloton Bike Micro-USB vs Peloton Bike+ back-of-screen USB-C data port and data cable diagram',
                                  maxHeight: 250,
                                ),
                              ],
                            ),
                          ),
                        );

                        final authCard = Card(
                          margin: EdgeInsets.zero,
                          child: Padding(
                            padding: const EdgeInsets.all(16),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  '2. Approve on the Peloton Screen',
                                  style: theme.textTheme.titleMedium?.copyWith(
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                const SizedBox(height: 6),
                                Text(
                                  'When "Allow USB debugging?" pops up on your tablet, check "Always allow from this computer" and tap Allow.',
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: colorScheme.onSurfaceVariant,
                                  ),
                                ),
                                const SizedBox(height: 12),
                                const WizardMediaCard(
                                  assetPath:
                                      'assets/wizard/step2_authorize_prompt.webp',
                                  altText:
                                      'Android Allow USB debugging authorization dialog with Always allow checked',
                                  maxHeight: 250,
                                ),
                              ],
                            ),
                          ),
                        );

                        if (!wide) {
                          return Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              portsCard,
                              const SizedBox(height: 14),
                              authCard,
                            ],
                          );
                        }

                        return Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(flex: 6, child: portsCard),
                            const SizedBox(width: 16),
                            Expanded(flex: 5, child: authCard),
                          ],
                        );
                      },
                    ),
                    const SizedBox(height: 16),

                    // Escape hatches & Collapsible Troubleshooting
                    _buildTroubleshootingSection(context, provider),
                  ],
                ),
              ),
            ),
          ),
        ),

        // Bottom Sticky Bar
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
          decoration: BoxDecoration(
            color: colorScheme.surfaceContainerLowest,
            border: Border(top: BorderSide(color: colorScheme.outlineVariant)),
          ),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 960),
              child: Wrap(
                spacing: 12,
                runSpacing: 10,
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  OutlinedButton.icon(
                    onPressed: widget.onBack,
                    icon: const Icon(Icons.arrow_back, size: 18),
                    label: const Text('Back'),
                  ),
                  Wrap(
                    spacing: 12,
                    runSpacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    alignment: WrapAlignment.end,
                    children: [
                      if (!canAdvance)
                        Text(
                          'Connect and authorize tablet to continue',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colorScheme.onSurfaceVariant,
                          ),
                        ),
                      FilledButton.icon(
                        onPressed: canAdvance ? widget.onNext : null,
                        icon: const Icon(Icons.arrow_forward, size: 18),
                        label: const Text('Continue to Choose Apps'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildLiveChecklistCard(
    BuildContext context,
    AppProvider provider,
    DeviceModel? selectedDevice,
  ) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Wrap(
              spacing: 12,
              runSpacing: 8,
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      selectedDevice != null ? Icons.check_circle : Icons.usb,
                      color: selectedDevice != null
                          ? AppColors.success
                          : colorScheme.primary,
                      size: 20,
                    ),
                    const SizedBox(width: 8),
                    Text(
                      'Live Connection Status',
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    OutlinedButton.icon(
                      onPressed: () => Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (_) => const WirelessConnectScreen(),
                        ),
                      ),
                      icon: const Icon(Icons.wifi_outlined, size: 18),
                      label: const Text('Connect via Wi-Fi ADB instead'),
                    ),
                    if (!_isAndroid && selectedDevice?.transport != 'wifi')
                      OutlinedButton.icon(
                        onPressed: _checking || provider.isBusy
                            ? null
                            : () {
                                unawaited(provider.refresh());
                                unawaited(_runDiagnostics());
                              },
                        icon: const Icon(Icons.refresh, size: 18),
                        label: Text(_checking ? 'Checking…' : 'Check Again'),
                      ),
                  ],
                ),
              ],
            ),
            // A different tablet is not selected automatically after a swap.
            if (provider.devices.length > 1 ||
                (provider.devices.isNotEmpty && selectedDevice == null)) ...[
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                key: ValueKey(selectedDevice?.serial),
                initialValue: selectedDevice?.serial,
                isExpanded: true,
                decoration: InputDecoration(
                  labelText: provider.devices.length > 1
                      ? 'Target device (multiple Android devices detected)'
                      : 'Select the tablet to set up',
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 8,
                  ),
                ),
                items: provider.devices
                    .map(
                      (device) => DropdownMenuItem(
                        value: device.serial,
                        child: Text(
                          device.displayName,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    )
                    .toList(),
                onChanged: provider.isBusy
                    ? null
                    : (serial) {
                        if (serial == null) return;
                        provider.selectDevice(
                          provider.devices.firstWhere(
                            (d) => d.serial == serial,
                          ),
                        );
                      },
              ),
            ],
            const SizedBox(height: 14),
            if (selectedDevice?.transport == 'wifi')
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: AppColors.success.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: AppColors.success.withValues(alpha: 0.45),
                  ),
                ),
                child: Row(
                  children: [
                    const Icon(Icons.wifi, color: AppColors.success, size: 24),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Connected via Wi-Fi ADB (${selectedDevice!.displayName})',
                            style: theme.textTheme.titleSmall?.copyWith(
                              color: AppColors.success,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            'Wireless ADB connection is authorized and ready. You can continue directly to Choose Apps.',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              )
            else if (_isAndroid)
              _buildAndroidHostChecklist(context, provider, selectedDevice)
            else
              _buildDesktopUsbChecklist(context, selectedDevice),
          ],
        ),
      ),
    );
  }

  Widget _buildAndroidHostChecklist(
    BuildContext context,
    AppProvider provider,
    DeviceModel? selectedDevice,
  ) {
    final connected = selectedDevice != null;
    final hasError = provider.statusMessage.contains('❌');

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _ChecklistStageTile(
          number: '1',
          title: 'Connect OTG data cable',
          detail: connected
              ? 'USB OTG cable connected.'
              : 'Plug a USB data cable from your Android phone (using an OTG adapter if needed) into the tablet data port.',
          good: connected,
          attention: !connected,
        ),
        const SizedBox(height: 8),
        _ChecklistStageTile(
          number: '2',
          title: 'Grant USB access on phone',
          detail: connected
              ? 'USB host permission granted.'
              : hasError
              ? provider.statusMessage.replaceFirst('❌ ', '')
              : 'Tap Connect USB below and approve the USB permission prompt on your phone.',
          good: connected,
          attention: !connected,
          trailing: connected
              ? null
              : FilledButton.icon(
                  onPressed: provider.isBusy ? null : provider.connectUsb,
                  icon: provider.isBusy
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        )
                      : const Icon(Icons.usb, size: 18),
                  label: Text(provider.isBusy ? 'Connecting…' : 'Connect USB'),
                ),
        ),
        const SizedBox(height: 8),
        _ChecklistStageTile(
          number: '3',
          title: 'Authorized & connected',
          detail: connected
              ? 'Connected to ${selectedDevice.displayName}.'
              : 'Accept the "Allow USB debugging?" prompt on the Peloton screen.',
          good: connected,
          attention: false,
        ),
      ],
    );
  }

  Widget _buildDesktopUsbChecklist(
    BuildContext context,
    DeviceModel? selectedDevice,
  ) {
    final result = _diagnostics;
    final usb = result?.usb;
    final adb = result?.adb;
    final usbConfirmed =
        selectedDevice != null || usb == UsbDetection.confirmed;
    final adbAvailable =
        selectedDevice != null ||
        adb == UsbAdbState.connected ||
        adb == UsbAdbState.unauthorized ||
        adb == UsbAdbState.offline;
    final connected = selectedDevice != null || adb == UsbAdbState.connected;

    final steps = [
      _ChecklistStageTile(
        number: '1',
        title: 'USB device detected',
        detail: usbConfirmed
            ? 'Computer sees the tablet over USB.'
            : result == null
            ? 'Checking USB connection…'
            : usb == UsbDetection.unavailable && adb == UsbAdbState.unavailable
            ? 'Could not check the USB connection. Trying again.'
            : 'Waiting for tablet over USB. Check port and data-transfer cable.',
        good: usbConfirmed,
        attention:
            result != null &&
            !usbConfirmed &&
            !(usb == UsbDetection.unavailable &&
                adb == UsbAdbState.unavailable),
      ),
      _ChecklistStageTile(
        number: '2',
        title: 'ADB available',
        detail: adbAvailable
            ? 'ADB sees the tablet over USB.'
            : adb == UsbAdbState.unconfirmed
            ? 'USB ADB device detected; confirm target tablet.'
            : adb == null
            ? 'Checking ADB…'
            : adb == UsbAdbState.unavailable
            ? 'Could not check ADB. Trying again. If this continues, export the ADB activity below.'
            : 'ADB does not list the tablet yet. Ensure USB debugging is ON.',
        good: adbAvailable,
        attention: usbConfirmed && !adbAvailable,
      ),
      _ChecklistStageTile(
        number: '3',
        title: 'Authorized & connected',
        detail: connected
            ? 'Connected${selectedDevice != null ? ' to ${selectedDevice.displayName}' : ' and ready'}.'
            : adb == UsbAdbState.unauthorized
            ? 'Approve on the tablet — Unlock the screen and tap Allow on "Allow USB debugging?".'
            : adb == UsbAdbState.offline
            ? 'Tablet is offline — Unlock the tablet and reconnect the data cable.'
            : 'Waiting for USB debugging authorization.',
        good: connected,
        attention:
            !connected &&
            (adb == UsbAdbState.unauthorized || adb == UsbAdbState.offline),
      ),
    ];

    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth >= 740) {
          return IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (var i = 0; i < steps.length; i++) ...[
                  if (i > 0) const SizedBox(width: 10),
                  Expanded(child: steps[i]),
                ],
              ],
            ),
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (var i = 0; i < steps.length; i++) ...[
              if (i > 0) const SizedBox(height: 8),
              steps[i],
            ],
          ],
        );
      },
    );
  }

  Widget _buildTroubleshootingSection(
    BuildContext context,
    AppProvider provider,
  ) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Card(
      margin: EdgeInsets.zero,
      child: ExpansionTile(
        leading: Icon(Icons.help_outline, color: colorScheme.primary),
        title: Text(
          'Having trouble connecting?',
          style: theme.textTheme.titleSmall?.copyWith(
            fontWeight: FontWeight.w700,
          ),
        ),
        subtitle: Text(
          'Cable checks, port guidance, and ADB diagnostic export',
          style: theme.textTheme.bodySmall?.copyWith(
            color: colorScheme.onSurfaceVariant,
          ),
        ),
        childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        expandedCrossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Divider(),
          const SizedBox(height: 6),
          const Text(
            '• Try another USB cable: Many cables bundled with accessories are charge-only and lack data pins. Use a phone sync or USB data cable.',
          ),
          const SizedBox(height: 6),
          const Text(
            '• Check Peloton Bike+ ports: Plug into the USB-C data port on the back of the touchscreen, not the power port.',
          ),
          const SizedBox(height: 6),
          const Text(
            '• Toggle USB debugging off and back on: In Device Settings → Developer options, turn USB debugging OFF, wait 2 seconds, and turn it ON again while plugged in.',
          ),
          const SizedBox(height: 6),
          const Text(
            '• Try a direct USB port: Connect directly to your computer rather than through an unpowered USB hub.',
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 10,
            runSpacing: 8,
            children: [
              OutlinedButton.icon(
                onPressed:
                    provider.logs.isEmpty || provider.isExportingAdbActivity
                    ? null
                    : () async {
                        final saved = await provider.exportAdbActivity();
                        if (!context.mounted || saved == null) return;
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text('ADB activity saved to $saved'),
                          ),
                        );
                      },
                icon: const Icon(Icons.save_alt, size: 18),
                label: Text(
                  provider.isExportingAdbActivity
                      ? 'Exporting…'
                      : 'Export ADB activity',
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _ChecklistStageTile extends StatelessWidget {
  final String number;
  final String title;
  final String detail;
  final bool good;
  final bool attention;
  final Widget? trailing;

  const _ChecklistStageTile({
    required this.number,
    required this.title,
    required this.detail,
    required this.good,
    required this.attention,
    this.trailing,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tone = good
        ? AppColors.success
        : attention
        ? AppColors.warning
        : theme.colorScheme.onSurfaceVariant;

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: tone.withValues(alpha: good || attention ? 0.11 : 0.05),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: tone.withValues(alpha: 0.45)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Icon(
                good
                    ? Icons.check_circle
                    : attention
                    ? Icons.error_outline
                    : Icons.radio_button_unchecked,
                size: 18,
                color: tone,
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  '$number. $title',
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            good
                ? 'Confirmed'
                : attention
                ? 'Action needed'
                : 'Waiting',
            style: theme.textTheme.labelMedium?.copyWith(
              color: tone,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 4),
          Text(detail, style: theme.textTheme.bodySmall),
          if (trailing != null) ...[const SizedBox(height: 10), trailing!],
        ],
      ),
    );
  }
}
