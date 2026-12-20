import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../models/device_model.dart';
import '../providers/app_provider.dart';
import '../theme/app_theme.dart';

class WirelessConnectScreen extends StatefulWidget {
  const WirelessConnectScreen({super.key});

  @override
  State<WirelessConnectScreen> createState() => _WirelessConnectScreenState();
}

class _WirelessConnectScreenState extends State<WirelessConnectScreen> {
  List<Map<String, String>> steps = [];
  bool _showForm = false;
  String? _connectionResult;

  final TextEditingController _ipController = TextEditingController();
  final TextEditingController _pairPortController = TextEditingController();
  final TextEditingController _codeController = TextEditingController();
  final TextEditingController _connectPortController = TextEditingController();

  @override
  void initState() {
    super.initState();
    _loadSteps();
  }

  void _loadSteps() async {
    final provider = Provider.of<AppProvider>(context, listen: false);
    final loaded = await provider.loadGuide('wireless_adb_steps.json');
    if (!mounted) return;
    setState(() {
      steps = loaded;
    });
  }

  @override
  void dispose() {
    _ipController.dispose();
    _pairPortController.dispose();
    _codeController.dispose();
    _connectPortController.dispose();
    super.dispose();
  }

  void _startScan() async {
    final provider = Provider.of<AppProvider>(context, listen: false);
    final results = await provider.scanForWirelessDevices();
    if (results.isNotEmpty && mounted) {
      _showDeviceSelectionDialog(results);
    }
  }

  void _showDeviceSelectionDialog(List<Map<String, String>> devices) {
    final colorScheme = Theme.of(context).colorScheme;
    // Group devices by IP so we can merge pairing + connect ports
    final Map<String, Map<String, String>> grouped = {};
    for (final d in devices) {
      final ip = d['ip'] ?? '';
      if (ip.isEmpty) continue;

      grouped.putIfAbsent(ip, () => {'ip': ip, 'name': d['name'] ?? 'Unknown'});

      final type = (d['type'] ?? '').toLowerCase();
      if (type.contains('pairing')) {
        grouped[ip]!['pairPort'] = d['port'] ?? '';
        // Prefer the name from the pairing entry (usually the most descriptive)
        grouped[ip]!['name'] = d['name'] ?? grouped[ip]!['name'] ?? 'Unknown';
      } else {
        // Connect port (_adb-tls-connect, _adb, or generic scan result)
        grouped[ip]!['connectPort'] = d['port'] ?? '';
        // Keep the name if we don't have one yet
        if (grouped[ip]!['name'] == 'Unknown') {
          grouped[ip]!['name'] = d['name'] ?? 'Unknown';
        }
      }
    }

    // Build display list
    final groupedDevices = grouped.values.toList();

    showDialog(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: const Text("Select Discovered Device"),
        children: groupedDevices.map((d) {
          final ip = d['ip'] ?? '';
          final name = d['name'] ?? 'Unknown';
          final pairPort = d['pairPort'];
          final connectPort = d['connectPort'];

          return SimpleDialogOption(
            onPressed: () {
              _ipController.text = ip;
              _codeController.clear();
              _pairPortController.text = pairPort ?? '';
              _connectPortController.text = connectPort ?? '';
              Navigator.pop(ctx);
            },
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 8.0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    name,
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    ip,
                    style: TextStyle(color: colorScheme.onSurfaceVariant),
                  ),
                  if (pairPort != null)
                    Text(
                      'Pair port: $pairPort',
                      style: TextStyle(
                        fontSize: 13,
                        color: colorScheme.onSurfaceVariant,
                      ),
                    ),
                  if (connectPort != null)
                    Text(
                      'Connect port: $connectPort',
                      style: TextStyle(
                        fontSize: 13,
                        color: colorScheme.onSurfaceVariant,
                      ),
                    ),
                ],
              ),
            ),
          );
        }).toList(),
      ),
    );
  }

  void _connect() async {
    final provider = Provider.of<AppProvider>(context, listen: false);
    setState(() => _connectionResult = null);
    final message = await provider.connectWireless(
      _ipController.text.trim(),
      _pairPortController.text.trim(),
      _codeController.text.trim(),
      _connectPortController.text.trim(),
      onPaired: () {
        if (!mounted) return;
        _pairPortController.clear();
        _codeController.clear();
      },
    );
    if (mounted) setState(() => _connectionResult = message);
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

  @override
  Widget build(BuildContext context) {
    if (steps.isEmpty) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }

    return Scaffold(
      appBar: AppBar(
        title: const Text("Wireless Connection"),
        leading: _showForm
            ? IconButton(
                icon: const Icon(Icons.arrow_back),
                onPressed: () => setState(() => _showForm = false),
              )
            : null, // Default back button
      ),
      body: _showForm ? _buildConnectionForm() : _buildGuideView(),
    );
  }

  Widget _buildGuideView() {
    final colorScheme = Theme.of(context).colorScheme;
    return Column(
      children: [
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Connect without a pairing code',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                const SizedBox(height: 8),
                const Text(
                  'On Android 10 or earlier, or if Wireless debugging is missing, start with USB. Join the same trusted Wi-Fi network on both devices and approve USB debugging on the tablet.',
                ),
                const SizedBox(height: 12),
                OutlinedButton.icon(
                  onPressed: context.watch<AppProvider>().isBusy
                      ? null
                      : _showPairViaUsbDialog,
                  icon: const Icon(Icons.usb),
                  label: const Text('Pair using USB'),
                ),
                const SizedBox(height: 20),
                Text(
                  'Pair with a code on Android 11 or later',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                const SizedBox(height: 20),
                ...steps.asMap().entries.map((entry) {
                  final index = entry.key;
                  final step = entry.value;
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 16.0),
                    child: ListTile(
                      leading: CircleAvatar(
                        backgroundColor: colorScheme.primaryContainer,
                        foregroundColor: colorScheme.onPrimaryContainer,
                        child: Text("${index + 1}"),
                      ),
                      title: Text(
                        step['title'] ?? '',
                        style: const TextStyle(fontWeight: FontWeight.bold),
                      ),
                      subtitle: Text(step['description'] ?? ''),
                    ),
                  );
                }),
              ],
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.all(16.0),
          child: SizedBox(
            width: double.infinity,
            child: ElevatedButton(
              onPressed: () => setState(() => _showForm = true),
              style: ElevatedButton.styleFrom(
                padding: const EdgeInsets.all(16),
                backgroundColor: colorScheme.primary,
                foregroundColor: colorScheme.onPrimary,
              ),
              child: const Text(
                "I'm Ready - Connect Device",
                style: TextStyle(fontSize: 16),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildConnectionForm() {
    final colorScheme = Theme.of(context).colorScheme;
    return SingleChildScrollView(
      padding: const EdgeInsets.all(24.0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            "Enter Connection Details",
            style: Theme.of(context).textTheme.headlineSmall,
          ),
          const SizedBox(height: 10),
          const Text(
            "For a new pairing, use Wireless debugging on the tablet. To reconnect after USB setup, enter the tablet’s IP address and connection port 5555. Leave both pairing fields blank.",
          ),
          const SizedBox(height: 20),

          Consumer<AppProvider>(
            builder: (context, provider, _) => Row(
              children: [
                Expanded(
                  child: ElevatedButton.icon(
                    onPressed: provider.isBusy ? null : _startScan,
                    icon: const Icon(Icons.search),
                    label: const Text("Scan for Devices"),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: colorScheme.secondaryContainer,
                      foregroundColor: colorScheme.onSecondaryContainer,
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: ElevatedButton.icon(
                    onPressed: provider.isBusy ? null : _showPairViaUsbDialog,
                    icon: const Icon(Icons.usb),
                    label: const Text("Pair using USB"),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: colorScheme.tertiaryContainer,
                      foregroundColor: colorScheme.onTertiaryContainer,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 15),

          TextField(
            controller: _ipController,
            decoration: const InputDecoration(
              labelText: "IP Address",
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _pairPortController,
            decoration: const InputDecoration(
              labelText: "Pairing Port (from pairing dialog)",
              border: OutlineInputBorder(),
              helperText: "Required only for initial pairing",
            ),
            keyboardType: TextInputType.number,
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _codeController,
            decoration: const InputDecoration(
              labelText: "Pairing Code",
              border: OutlineInputBorder(),
              helperText: "6-digit code from pairing dialog",
            ),
            keyboardType: TextInputType.number,
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _connectPortController,
            decoration: const InputDecoration(
              labelText: "Connection Port (from main wireless settings)",
              border: OutlineInputBorder(),
              helperText:
                  "Leave blank to pair first, then enter the connection port.",
            ),
            keyboardType: TextInputType.number,
          ),

          const SizedBox(height: 30),
          Consumer<AppProvider>(
            builder: (context, provider, child) {
              return ElevatedButton.icon(
                onPressed: provider.isBusy ? null : _connect,
                icon: provider.isBusy
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.wifi),
                label: const Text("Connect"),
                style: ElevatedButton.styleFrom(
                  padding: const EdgeInsets.all(16),
                  backgroundColor: AppColors.success,
                  foregroundColor: Colors.white,
                ),
              );
            },
          ),

          const SizedBox(height: 20),
          const Divider(),
          const Text("Status", style: TextStyle(fontWeight: FontWeight.bold)),
          if (_connectionResult != null) Text(_connectionResult!),
          const SizedBox(height: 10),
          Consumer<AppProvider>(
            builder: (context, provider, _) {
              final hasConnected = provider.devices.isNotEmpty;

              // Group devices by name to combine USB + WiFi entries for the same physical device
              final Map<String, List<String>> grouped = {};
              for (final device in provider.devices) {
                final name = device.name ?? device.serial;
                grouped.putIfAbsent(name, () => []);
                if (device.transport == 'wifi' && device.ip != null) {
                  grouped[name]!.add(
                    'WiFi (${device.ip}${device.port != null ? ':${device.port}' : ''})',
                  );
                } else {
                  grouped[name]!.add('USB');
                }
              }
              final uniqueCount = grouped.length;

              return Column(
                children: [
                  if (!hasConnected && _connectionResult == null)
                    Text(
                      provider.statusMessage,
                      textAlign: TextAlign.center,
                      style: TextStyle(color: colorScheme.onSurface),
                    ),
                  if (hasConnected) ...[
                    Text(
                      '$uniqueCount device${uniqueCount != 1 ? 's' : ''} connected:',
                      style: TextStyle(
                        fontSize: 13,
                        color: colorScheme.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 8),
                    ...grouped.entries.map(
                      (entry) => Padding(
                        padding: const EdgeInsets.symmetric(vertical: 2.0),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            const Icon(
                              Icons.check_circle,
                              color: AppColors.success,
                              size: 18,
                            ),
                            const SizedBox(width: 6),
                            Flexible(
                              child: Text(
                                '${entry.key} • ${entry.value.join(', ')}',
                                style: const TextStyle(
                                  color: AppColors.success,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.only(top: 16.0),
                      child: Row(
                        children: [
                          Expanded(
                            child: OutlinedButton.icon(
                              onPressed: () {
                                // Clear form for another connection
                                _ipController.clear();
                                _pairPortController.clear();
                                _codeController.clear();
                                _connectPortController.clear();
                              },
                              icon: const Icon(Icons.add),
                              label: const Text("Connect Another"),
                              style: OutlinedButton.styleFrom(
                                padding: const EdgeInsets.all(14),
                              ),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: ElevatedButton.icon(
                              onPressed: () => Navigator.pop(context),
                              icon: const Icon(Icons.check),
                              label: const Text("Done"),
                              style: ElevatedButton.styleFrom(
                                backgroundColor: AppColors.success,
                                foregroundColor: Colors.white,
                                padding: const EdgeInsets.all(14),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ],
              );
            },
          ),
        ],
      ),
    );
  }
}
