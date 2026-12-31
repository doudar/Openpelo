import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/device_model.dart';
import '../models/wireless_device.dart';
import '../providers/app_provider.dart';
import '../theme/app_theme.dart';
import '../widgets/guide_dialog.dart';
import '../widgets/wireless_connection_dialog.dart';

class WirelessConnectScreen extends StatefulWidget {
  const WirelessConnectScreen({super.key});

  @override
  State<WirelessConnectScreen> createState() => _WirelessConnectScreenState();
}

class _WirelessConnectScreenState extends State<WirelessConnectScreen> {
  List<Map<String, String>> _services = [];
  List<Map<String, String>> _legacy = [];
  late final Timer _refresh;
  Future<void>? _pendingScan;
  bool _initialScan = true;
  bool _explicitScanRequested = false;
  String? _connecting;
  String? _message;

  bool get _scanning => _initialScan || _explicitScanRequested;

  @override
  void initState() {
    super.initState();
    _scan();
    _refresh = Timer.periodic(const Duration(seconds: 5), (_) {
      if (ModalRoute.of(context)?.isCurrent == true &&
          !context.read<AppProvider>().isBusy &&
          _connecting == null) {
        _scan();
      }
    });
  }

  @override
  void dispose() {
    _refresh.cancel();
    super.dispose();
  }

  // Background refreshes use advertisements only. An explicit scan can
  // additionally find USB-enabled devices that don't advertise port 5555.
  Future<void> _scan({bool explicit = false}) {
    if (explicit) {
      setState(() {
        _explicitScanRequested = true;
        _message = null;
      });
    }
    return _pendingScan ??= _runScans().whenComplete(() {
      _pendingScan = null;
      if (!mounted) return;
      setState(() {
        _initialScan = false;
        _explicitScanRequested = false;
      });
    });
  }

  Future<void> _runScans() async {
    if (!_explicitScanRequested) await _readServices();
    // A tap during background discovery requests one full scan after it.
    if (mounted && _explicitScanRequested) {
      await _readServices(explicit: true);
    }
  }

  Future<void> _readServices({bool explicit = false}) async {
    final provider = context.read<AppProvider>();
    try {
      final services = explicit
          ? await provider.scanForWirelessDevices()
          : await provider.discoverWirelessServices();
      if (!mounted) return;
      _services = services.where((s) => s.containsKey('type')).toList();
      if (explicit) {
        _legacy = services.where((s) => !s.containsKey('type')).toList();
      }
    } catch (_) {
      if (mounted && (explicit || !_explicitScanRequested)) {
        _message =
            'Couldn’t scan this network. Try again or enter the details manually.';
      }
    }
  }

  Future<void> _showGuide() async {
    final steps = await context.read<AppProvider>().loadGuide(
      'wireless_adb_steps.json',
    );
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (_) => GuideDialog(title: 'Wi-Fi setup', steps: steps),
    );
  }

  Future<void> _choose([WirelessDevice? device]) async {
    final provider = context.read<AppProvider>();
    if (device?.connected case final connected?) {
      provider.selectDevice(connected);
      Navigator.pop(context);
      return;
    }

    final manual =
        device == null ||
        (device.offersPairing
            ? device.pairingPort == null
            : device.connectionPort == null);
    final WirelessDetails? details;
    if (manual || device.offersPairing) {
      details = await showDialog<WirelessDetails>(
        context: context,
        builder: (_) => WirelessConnectionDialog(
          manual: manual,
          ip: device?.ip ?? '',
          deviceName: device?.title,
          pairingPort: device?.pairingPort ?? '',
          connectionPort: device?.connectionPort ?? '',
        ),
      );
    } else {
      details = (
        ip: device.ip,
        pairingPort: '',
        code: '',
        connectionPort: device.connectionPort!,
      );
    }
    if (!mounted || details == null) return;
    await _connect(details, manual: manual);
  }

  Future<void> _connect(WirelessDetails details, {required bool manual}) async {
    final provider = context.read<AppProvider>();
    final ip = details.ip;
    setState(() {
      _connecting = ip;
      _message = null;
    });
    try {
      var paired = false;
      var message = await provider.connectWireless(
        ip,
        details.pairingPort,
        details.code,
        details.connectionPort,
        onPaired: () => paired = true,
      );
      if (!mounted) return;
      if (paired && manual && details.connectionPort.isEmpty) {
        message =
            'Paired with $ip. To connect, choose Enter manually and use '
            'the IP address and port from the main Wireless debugging screen. '
            'Leave both pairing fields blank.';
      } else if (paired && details.connectionPort.isEmpty) {
        // Some tablets only publish the Wireless debugging port after pairing.
        await _pendingScan;
        if (!mounted) return;
        await _scan();
        if (!mounted) return;
        final match = WirelessDevice.fromServices(
          _services,
          connected: provider.devices,
        ).where((device) => device.ip == ip).firstOrNull;
        if (match?.connected != null) {
          message = 'Connected to $ip.';
        } else if (match?.connectionPort case final port?) {
          message = await provider.connectWireless(ip, '', '', port);
        } else {
          message =
              'Paired with $ip. Scan again to connect, or use Enter manually with the connection port from Wireless debugging.';
        }
      }
      if (!mounted) return;
      // The live tiles and approval notice replace one-off results as ADB
      // changes state, including when the user approves on the other device.
      final showingApproval =
          message.endsWith(AppProvider.wirelessApprovalHelp) &&
          _tiles(provider).any((d) => d.ip == ip && d.unauthorized);
      _message = message.startsWith('Connected to ') || showingApproval
          ? null
          : message;
    } finally {
      if (mounted) setState(() => _connecting = null);
    }
  }

  void _showPairViaUsbDialog() {
    final provider = Provider.of<AppProvider>(context, listen: false);

    // Find USB-connected devices
    final usbDevices = provider.devices
        .where((d) => d.transport == 'usb')
        .toList();

    if (usbDevices.isEmpty) {
      showDialog(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text("No USB Device Found"),
          scrollable: true,
          content: const Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text("To use this feature:"),
              SizedBox(height: 12),
              Text(
                "1. In Android Settings, look under About tablet or Device Preferences and tap Build number seven times.",
              ),
              SizedBox(height: 8),
              Text(
                "2. Turn on USB debugging in Developer options, sometimes under System.",
              ),
              SizedBox(height: 8),
              Text(
                "3. Connect the target with a USB data cable. On an Android host, tap Connect USB on the home screen and grant access.",
              ),
              SizedBox(height: 8),
              Text(
                "4. Accept the \"Allow USB debugging\" prompt on the Peloton",
              ),
              SizedBox(height: 8),
              Text(
                "5. Tap Refresh Devices on the home screen, then try again.",
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text("OK"),
            ),
          ],
        ),
      );
      return;
    }

    // If multiple USB devices, let user pick; otherwise use the only one
    if (usbDevices.length == 1) {
      _performUsbWirelessSetup(usbDevices.first);
    } else {
      showDialog(
        context: context,
        builder: (ctx) => SimpleDialog(
          title: const Text("Select USB Device"),
          children: usbDevices
              .map(
                (d) => SimpleDialogOption(
                  onPressed: () {
                    Navigator.pop(ctx);
                    _performUsbWirelessSetup(d);
                  },
                  child: Text(d.displayName),
                ),
              )
              .toList(),
        ),
      );
    }
  }

  void _performUsbWirelessSetup(DeviceModel device) async {
    final provider = Provider.of<AppProvider>(context, listen: false);

    // Show a progress dialog
    if (!mounted) return;
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        title: const Text("Enabling Wireless ADB"),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const CircularProgressIndicator(),
            const SizedBox(height: 16),
            Text(
              "Setting up wireless ADB on ${device.name ?? device.serial}...\n\n"
              "Please keep the USB cable connected until this completes.",
            ),
          ],
        ),
      ),
    );

    final ip = await provider.enableWirelessViaUsb(device.serial);

    if (!mounted) return;
    Navigator.pop(context); // Close progress dialog

    if (ip != null) {
      showDialog(
        context: context,
        builder: (ctx) => AlertDialog(
          icon: const Icon(
            Icons.check_circle,
            color: AppColors.success,
            size: 48,
          ),
          title: const Text("Wireless ADB Enabled"),
          content: Text(
            "Successfully connected wirelessly to $ip:5555.\n\n"
            "You can now unplug the USB cable. After a tablet restart, you may need to use Pair using USB again.",
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text("OK"),
            ),
          ],
        ),
      );
    } else {
      final colorScheme = Theme.of(context).colorScheme;
      showDialog(
        context: context,
        builder: (ctx) => AlertDialog(
          icon: Icon(Icons.error_outline, color: colorScheme.error, size: 48),
          title: const Text("Setup Failed"),
          content: const Text(
            "Keep the cable connected and check that both devices are on the same Wi-Fi network. "
            "The ADB activity log on the home screen shows the connection error.",
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text("OK"),
            ),
          ],
        ),
      );
    }
  }

  List<WirelessDevice> _tiles(AppProvider provider) =>
      WirelessDevice.fromServices(
        [..._services, ..._legacy],
        connected: [
          ...provider.devices,
          ...provider.unavailableWirelessDevices,
        ],
      );

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<AppProvider>();
    final busy =
        provider.isBusy || _connecting != null || _explicitScanRequested;
    final devices = _tiles(provider);
    final unauthorized = devices
        .where((device) => device.unauthorized)
        .map((device) => device.ip)
        .toList();
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: const Text('Wireless Connection'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            style: TextButton.styleFrom(
              foregroundColor: theme.colorScheme.onPrimary,
            ),
            child: const Text('Done'),
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 980),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Wrap(
                  spacing: 16,
                  runSpacing: 8,
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text('Wi-Fi devices', style: theme.textTheme.headlineSmall),
                    OutlinedButton.icon(
                      onPressed: busy || _scanning
                          ? null
                          : () => _scan(explicit: true),
                      icon: _scanning
                          ? const SizedBox.square(
                              dimension: 16,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.refresh, size: 18),
                      label: Text(_scanning ? 'Scanning…' : 'Scan again'),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                const Text(
                  'On the tablet, open Wireless debugging → Pair device with pairing code. '
                  'Choose the matching IP address below and enter the six-digit code.',
                ),
                const SizedBox(height: 20),
                if (_connecting != null || _message != null)
                  _ConnectionStatus(connecting: _connecting, message: _message),
                if (_connecting == null && unauthorized.isNotEmpty)
                  _ApprovalNotice(addresses: unauthorized),
                if (devices.isEmpty && !_scanning)
                  const Padding(
                    padding: EdgeInsets.only(bottom: 16),
                    child: Text(
                      'No devices found yet. Check that both devices are on the same Wi-Fi network.',
                    ),
                  ),
                LayoutBuilder(
                  builder: (context, constraints) {
                    final width = constraints.maxWidth;
                    final columns = width >= 900 ? 3 : (width >= 590 ? 2 : 1);
                    final tileWidth = (width - 12 * (columns - 1)) / columns;
                    return Wrap(
                      spacing: 12,
                      runSpacing: 12,
                      children: [
                        for (final device in [...devices, null])
                          SizedBox(
                            width: tileWidth,
                            child: _DeviceTile(
                              device: device,
                              onTap: busy ? null : () => _choose(device),
                            ),
                          ),
                      ],
                    );
                  },
                ),
                const Divider(height: 40),
                Wrap(
                  spacing: 12,
                  runSpacing: 8,
                  children: [
                    OutlinedButton.icon(
                      onPressed: busy ? null : _showPairViaUsbDialog,
                      icon: const Icon(Icons.usb, size: 18),
                      label: const Text('Pair using USB'),
                    ),
                    TextButton.icon(
                      onPressed: _showGuide,
                      icon: const Icon(Icons.help_outline, size: 18),
                      label: const Text('Setup guide'),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  'For Android 10 or earlier, or if Wireless debugging is missing, start with USB.',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _DeviceTile extends StatelessWidget {
  const _DeviceTile({required this.device, required this.onTap});

  final WirelessDevice? device;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final manual = device == null;
    final connected = device?.connected != null;
    final (background, border, ink) = manual
        ? (Colors.white, theme.colorScheme.outline, theme.colorScheme.secondary)
        : connected
        ? (
            const Color(0xffe2f5ec),
            const Color(0xff8bc9ab),
            const Color(0xff11643f),
          )
        : (
            const Color(0xffe5f1ff),
            const Color(0xff94bff2),
            const Color(0xff15589b),
          );
    final (status, icon) = switch (device) {
      null => ('Manual setup', Icons.add),
      WirelessDevice(connected: != null) => (
        'Connected',
        Icons.check_circle_outline,
      ),
      WirelessDevice(offersPairing: true) => (
        'Ready to pair',
        Icons.pin_outlined,
      ),
      WirelessDevice(unauthorized: true) => (
        'Unauthorized',
        Icons.lock_outline,
      ),
      WirelessDevice(offline: true) => ('Offline', Icons.wifi_off),
      _ => ('Available', Icons.wifi),
    };
    return Material(
      color: background,
      shape: RoundedRectangleBorder(
        side: BorderSide(color: border),
        borderRadius: BorderRadius.circular(12),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(icon, size: 20, color: ink),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      status,
                      style: theme.textTheme.labelLarge?.copyWith(
                        color: ink,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  Icon(Icons.chevron_right, color: ink, size: 20),
                ],
              ),
              const SizedBox(height: 16),
              Text(
                device?.title ?? 'Enter manually',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                manual
                    ? 'Use an IP address and ports'
                    : device!.ip.isEmpty
                    ? 'Wi-Fi'
                    : device!.ip,
                style: theme.textTheme.bodyMedium?.copyWith(color: ink),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ApprovalNotice extends StatelessWidget {
  const _ApprovalNotice({required this.addresses});

  final List<String> addresses;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Semantics(
      liveRegion: true,
      child: Container(
        margin: const EdgeInsets.only(bottom: 16),
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: theme.colorScheme.tertiaryContainer,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(
              Icons.lock_outline,
              color: theme.colorScheme.onTertiaryContainer,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Approval needed on ${addresses.join(', ')}',
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 4),
                  const Text(AppProvider.wirelessApprovalHelp),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ConnectionStatus extends StatelessWidget {
  const _ConnectionStatus({required this.connecting, required this.message});

  final String? connecting;
  final String? message;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final failed = message?.startsWith('Wireless connection failed') == true;
    return Semantics(
      liveRegion: true,
      child: Container(
        margin: const EdgeInsets.only(bottom: 16),
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: failed ? colors.errorContainer : colors.secondaryContainer,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Row(
          children: [
            if (connecting != null)
              const SizedBox.square(
                dimension: 18,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            else
              Icon(
                failed ? Icons.error_outline : Icons.info_outline,
                color: failed ? colors.error : colors.secondary,
              ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                connecting == null ? message! : 'Connecting to $connecting…',
              ),
            ),
          ],
        ),
      ),
    );
  }
}
