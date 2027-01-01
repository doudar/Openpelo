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
  final _recentTls = <String, ({String port, String name, DateTime seen})>{};
  final _usedPairingPorts = <String, String>{};
  late final Timer _refresh;
  Future<void>? _pendingScan;
  bool _initialScan = true;
  bool _explicitScanRequested = false;
  String? _connecting;
  String? _message;
  String? _approvalIp;
  ({String ip, String? triedPort})? _waitingFor;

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
        _approvalIp = null;
      });
    }
    return _pendingScan ??= _runScans().whenComplete(() {
      _pendingScan = null;
      if (!mounted) return;
      setState(() {
        _initialScan = false;
        _explicitScanRequested = false;
      });
      _resumePairing();
    });
  }

  // If Android took longer to publish its service, finish the user's
  // connection on a later refresh without asking them to tap again.
  void _resumePairing() {
    final waiting = _waitingFor;
    if (waiting == null ||
        _connecting != null ||
        ModalRoute.of(context)?.isCurrent != true) {
      return;
    }
    final provider = context.read<AppProvider>();
    if (provider.isBusy) return;
    final match = _tiles(provider).where((d) => d.ip == waiting.ip).firstOrNull;
    if (match?.connected != null) {
      _waitingFor = null;
      _message = null;
    } else if (match?.tlsPort case final port?) {
      if (port == _usedPairingPorts[waiting.ip] || port == waiting.triedPort) {
        return;
      }
      _waitingFor = null;
      unawaited(_reconnect(waiting.ip, port));
    }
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
      _rememberServices();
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

  // Some tablets stop advertising their connection port while showing the
  // PIN. Keep a recent, unambiguous TLS endpoint just for that handoff.
  void _rememberServices() {
    final now = DateTime.now();
    _recentTls.removeWhere(
      (_, entry) => now.difference(entry.seen) > const Duration(minutes: 2),
    );
    for (final d in WirelessDevice.fromServices(_services)) {
      if (d.tlsPort case final port?) {
        _recentTls[d.ip] = (port: port, name: d.title, seen: now);
      } else if (d.hasConnectionService || _recentTls[d.ip]?.name != d.title) {
        _recentTls.remove(d.ip);
      }
    }
    // The pop-up can linger in mDNS briefly after its PIN has been used.
    final lingering = <String>{};
    _services.removeWhere((s) {
      final ip = s['ip'];
      if (ip == null ||
          !_usedPairingPorts.containsKey(ip) ||
          _usedPairingPorts[ip] != s['port'] ||
          s['type']?.split('.').first != '_adb-tls-pairing') {
        return false;
      }
      lingering.add(ip);
      return true;
    });
    _usedPairingPorts.removeWhere((ip, _) => !lingering.contains(ip));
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
    if (_approvalIp != null) setState(() => _approvalIp = null);
    if (device?.connected case final connected?) {
      provider.selectDevice(connected);
      Navigator.pop(context);
      return;
    }

    if (device != null &&
        !device.offersPairing &&
        (device.pairedOnly ||
            device.rememberedOnly ||
            device.connectionPort != null)) {
      await _reconnect(device.ip, device.connectionPort);
      return;
    }
    final manual = device?.pairingPort == null;
    final details = await showDialog<WirelessDetails>(
      context: context,
      builder: (_) => WirelessConnectionDialog(
        manual: manual,
        ip: device?.ip ?? '',
        deviceName: device?.title,
        pairingPort: device?.pairingPort ?? '',
        connectionPort: device?.connectionPort ?? '',
      ),
    );
    if (!mounted || details == null) return;
    await _connect(details, manual: manual);
  }

  Future<void> _reconnect(String ip, String? port) => _connect((
    ip: ip,
    pairingPort: '',
    code: '',
    connectionPort: port ?? '',
  ), manual: false);

  Future<String> _connectPaired(AppProvider provider, String ip) async {
    final pairingPort = _usedPairingPorts[ip];
    // Wait for a scan that may have started before the PIN was accepted.
    await _pendingScan;
    String? port;
    for (final delay in [0, 500, 1000]) {
      if (delay > 0) await Future<void>.delayed(Duration(milliseconds: delay));
      if (!mounted) return '';
      await _scan();
      if (!mounted) return '';
      final match = _tiles(provider).where((d) => d.ip == ip).firstOrNull;
      if (match?.connected != null) return 'Connected to $ip.';
      if (match != null && match.hasConnectionService) {
        port = match.connectionPort;
        if (port != null) break;
      }
    }
    port ??= _recentTls.remove(ip)?.port;
    if (port != null && port != pairingPort && !provider.isBusy) {
      return _tryPairedPort(provider, ip, port);
    }
    _waitingFor = (ip: ip, triedPort: null);
    return 'Paired with $ip. Leave Wireless debugging on. '
        'OpenPelo will connect when the tablet appears.';
  }

  Future<String> _tryPairedPort(
    AppProvider provider,
    String ip,
    String port,
  ) async {
    final result = await provider.connectWireless(ip, '', '', port);
    if (provider.pairedWirelessAddresses.contains(ip) &&
        result.startsWith('Wireless connection failed') &&
        !result.endsWith(AppProvider.wirelessApprovalHelp)) {
      _waitingFor = (ip: ip, triedPort: port);
    }
    return result;
  }

  Future<void> _connect(WirelessDetails details, {required bool manual}) async {
    final provider = context.read<AppProvider>();
    final ip = details.ip;
    setState(() {
      _connecting = ip;
      _message = null;
      _waitingFor = null;
    });
    try {
      String message;
      if (!manual && details.code.isEmpty) {
        if (details.connectionPort.isNotEmpty) {
          message = await _tryPairedPort(provider, ip, details.connectionPort);
        } else if (provider.rememberedWirelessAddresses.contains(ip)) {
          message = await provider.retryRememberedWireless(ip);
        } else {
          message = await _connectPaired(provider, ip);
        }
      } else {
        var paired = false;
        message = await provider.connectWireless(
          ip,
          details.pairingPort,
          details.code,
          // After PIN entry rediscover the port, which may have changed.
          manual ? details.connectionPort : '',
          onPaired: () {
            paired = true;
            _usedPairingPorts[ip] = details.pairingPort;
          },
        );
        if (!mounted) return;
        if (paired && !manual) {
          message = await _connectPaired(provider, ip);
        } else if (paired && details.connectionPort.isEmpty) {
          message =
              'Paired with $ip. Tap its tile to connect automatically. '
              'If you use Enter manually, use the port from the main Wireless debugging screen. '
              'Leave both pairing fields blank.';
        }
      }
      if (!mounted) return;
      // Only the attempted device can prompt for approval. Watch its live
      // status so the notice disappears when the user approves on the tablet.
      final showingApproval =
          message.endsWith(AppProvider.wirelessApprovalHelp) &&
          _tiles(provider).any((d) => d.ip == ip && d.unauthorized);
      _approvalIp = showingApproval ? ip : null;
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
        pairedAddresses: provider.pairedWirelessAddresses,
        rememberedAddresses: provider.rememberedWirelessAddresses,
        verifiedAddressFor: provider.verifiedWirelessAddressFor,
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
    final approval = devices
        .where((device) => device.ip == _approvalIp && device.unauthorized)
        .firstOrNull;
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
                if (_connecting != null || _message != null)
                  _ConnectionStatus(connecting: _connecting, message: _message)
                else if (approval != null)
                  _ApprovalNotice(address: approval.ip)
                else
                  const Padding(
                    padding: EdgeInsets.only(bottom: 20),
                    child: Text(
                      'On the tablet, open Wireless debugging → Pair device with pairing code. '
                      'Keep the PIN visible and tap the matching “Ready to pair” tile.',
                    ),
                  ),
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
                              waiting:
                                  device != null &&
                                  device.ip == _waitingFor?.ip,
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
  const _DeviceTile({
    required this.device,
    required this.waiting,
    required this.onTap,
  });

  final WirelessDevice? device;
  final bool waiting;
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
      WirelessDevice(pairedOnly: true) => ('Paired', Icons.link),
      WirelessDevice(rememberedOnly: true) => ('Saved', Icons.history),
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
                device?.pairedOnly == true || device?.rememberedOnly == true
                    ? (waiting ? 'Looking for tablet…' : 'Tap to reconnect')
                    : device?.title ?? 'Enter manually',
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
  const _ApprovalNotice({required this.address});

  final String address;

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
                    'Approval needed on $address',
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
