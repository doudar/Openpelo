import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../providers/app_provider.dart';
import '../services/android_mirror_shortcut.dart';
import '../services/sunshine_install.dart';
import '../widgets/android_mirror_dialog.dart';
import '../widgets/local_install_progress.dart';
import '../widgets/log_panel.dart';
import '../widgets/mcp_server_dialog.dart';
import '../widgets/app_list_widget.dart';
import '../widgets/file_manager_dialog.dart';
import '../widgets/guide_dialog.dart';
import '../widgets/usb_help_dialog.dart';
import '../widgets/installed_app_manager_dialog.dart';
import '../widgets/peloton_restore_dialog.dart';
import '../widgets/peloton_uninstaller_dialog.dart';
import '../widgets/screen_mirror_dialog.dart';
import '../widgets/device_capabilities_tile.dart';
import '../widgets/coffee_link.dart';
import '../widgets/cycling_streams_dialog.dart';
import '../theme/app_theme.dart';
import 'wireless_connect_screen.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key, this.streamInstaller});

  final SunshineInstall? streamInstaller;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  static final _desktop = !Platform.isAndroid && !Platform.isIOS;

  void _showAndroidMirror() {
    if (!mounted || ModalRoute.of(context)?.isCurrent != true) return;
    unawaited(showAndroidMirrorDialog(context));
  }

  void _showGameStreams() {
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => CyclingStreamsDialog(installer: widget.streamInstaller),
    );
  }

  Widget _streamButton() => FilledButton.icon(
    onPressed: Platform.isAndroid ? _showAndroidMirror : _showGameStreams,
    icon: const Icon(Icons.cast_rounded, size: 19),
    label: Text(Platform.isAndroid ? 'Mirror Android' : 'Set up Game Streams'),
    style: FilledButton.styleFrom(
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
      textStyle: Theme.of(
        context,
      ).textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w600),
    ),
  );

  @override
  void initState() {
    super.initState();
    if (_desktop) {
      unawaited(restoreMcpServer(context, context.read<AppProvider>()));
    } else if (Platform.isAndroid) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) AndroidMirrorShortcut.listen(_showAndroidMirror);
      });
    }
  }

  @override
  void dispose() {
    if (Platform.isAndroid) AndroidMirrorShortcut.stopListening();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final provider = Provider.of<AppProvider>(context);
    final colorScheme = Theme.of(context).colorScheme;
    final width = MediaQuery.sizeOf(context).width;
    final textScale = MediaQuery.textScalerOf(context).scale(14) / 14;
    final compact = width < 600;
    final showStreams = _desktop || Platform.isAndroid;
    final toolbarStreams =
        showStreams && width >= 770 * textScale.clamp(1, 1.6);

    return Scaffold(
      appBar: AppBar(
        toolbarHeight: compact ? 56 : 68,
        titleSpacing: compact ? 12 : 22,
        title: LayoutBuilder(
          builder: (context, constraints) => Row(
            children: [
              Image.asset(
                'images/Icon.png',
                height: compact ? 30 : 36,
                width: compact ? 30 : 36,
                fit: BoxFit.contain,
                excludeFromSemantics: true,
              ),
              const SizedBox(width: 10),
              const Flexible(
                child: Text('OpenPelo', overflow: TextOverflow.ellipsis),
              ),
              if (!compact &&
                  constraints.maxWidth >= 250 * textScale &&
                  provider.currentAppVersion != null) ...[
                const SizedBox(width: 10),
                Text(
                  'v${provider.currentAppVersion}',
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ],
          ),
        ),
        actions: [
          if (_desktop)
            ListenableBuilder(
              listenable: provider.mcp,
              builder: (context, _) =>
                  provider.mcp.running || provider.mcp.error != null
                  ? IconButton(
                      tooltip: provider.mcp.error != null
                          ? 'MCP server needs attention'
                          : provider.mcp.control
                          ? 'MCP running · Control'
                          : 'MCP running · Read only',
                      onPressed: () => showMcpSettings(context, provider),
                      icon: Icon(
                        provider.mcp.error == null
                            ? Icons.hub
                            : Icons.warning_amber,
                      ),
                    )
                  : const SizedBox.shrink(),
            ),
          const CoffeeLink(),
          IconButton(
            icon: const Icon(Icons.refresh_rounded, size: 21),
            onPressed: provider.isBusy ? null : () => provider.refresh(),
            tooltip: provider.usingLocalDevice
                ? 'Refresh catalog'
                : 'Refresh Devices',
          ),
          if (!compact)
            const VerticalDivider(width: 24, indent: 23, endIndent: 23),
          PopupMenuButton<String>(
            tooltip: 'Open tools menu',
            position: PopupMenuPosition.under,
            onSelected: (value) async {
              if (value == 'device_report') {
                final device = provider.selectedDevice;
                if (device != null) showDeviceReport(context, provider, device);
              } else if (value == 'mcp') {
                showMcpSettings(context, provider);
              } else if (value == 'cycling_streams') {
                _showGameStreams();
              } else if (value == 'uninstall') {
                if (provider.selectedDevice == null) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text("No device selected")),
                  );
                } else {
                  showDialog(
                    context: context,
                    builder: (_) => const PelotonUninstallerDialog(),
                  );
                }
              } else if (value == 'restore_peloton') {
                final device = provider.selectedDevice;
                if (device != null) {
                  showDialog(
                    context: context,
                    barrierDismissible: false,
                    builder: (_) => PelotonRestoreDialog(
                      provider: provider,
                      device: device,
                    ),
                  );
                }
              } else if (value == 'installed_apps') {
                if (provider.selectedDevice == null) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text("No device selected")),
                  );
                } else {
                  showDialog(
                    context: context,
                    builder: (_) => const InstalledAppManagerDialog(),
                  );
                }
              } else if (value == 'file_manager') {
                final deviceSerial = provider.selectedDevice?.serial;
                if (deviceSerial == null) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text("No device selected")),
                  );
                } else {
                  showDialog(
                    context: context,
                    builder: (_) =>
                        FileManagerDialog(deviceSerial: deviceSerial),
                  );
                }
              } else if (value == 'dev_options') {
                if (provider.selectedDevice == null) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text("No device selected")),
                  );
                } else {
                  _showDeveloperOptionsDialog(context, provider);
                }
              } else if (value == 'default_launcher') {
                if (provider.selectedDevice == null) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text("No device selected")),
                  );
                } else {
                  _showDefaultLauncherDialog(context, provider);
                }
              } else if (value == 'rotate_screen') {
                if (provider.selectedDevice == null) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text("No device selected")),
                  );
                } else {
                  _showRotateScreenDialog(context, provider);
                }
              } else if (value == 'builtin_netflix') {
                if (provider.selectedDevice == null) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text("No device selected")),
                  );
                } else {
                  _showBuiltinNetflixDialog(context, provider);
                }
              } else if (value == 'check_updates') {
                await provider.checkForUpdates();
                if (context.mounted &&
                    provider.updateCheckError == null &&
                    !provider.isUpdateAvailable) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('OpenPelo is up to date.')),
                  );
                }
              }
            },
            itemBuilder: (context) => [
              if (!provider.usingLocalDevice) ...[
                PopupMenuItem(
                  value: 'device_report',
                  enabled: provider.selectedDevice != null && !provider.isBusy,
                  child: const Text('Device report'),
                ),
                if (_desktop)
                  const PopupMenuItem(value: 'mcp', child: Text('MCP server')),
                if (_desktop)
                  const PopupMenuItem(
                    value: 'cycling_streams',
                    child: Text('Cycling streams'),
                  ),
                const PopupMenuItem(
                  value: 'installed_apps',
                  child: Text('Installed App Manager'),
                ),
                const PopupMenuItem(
                  value: 'file_manager',
                  child: Text('File Manager'),
                ),
                const PopupMenuItem(
                  value: 'uninstall',
                  child: Text('Uninstall Peloton Apps'),
                ),
                PopupMenuItem(
                  value: 'restore_peloton',
                  enabled:
                      provider.selectedDevice?.isPeloton == true &&
                      !provider.isBusy,
                  child: const Text('Restore Peloton'),
                ),
                const PopupMenuItem(
                  value: 'dev_options',
                  child: Text('Enable Developer Settings'),
                ),
                const PopupMenuItem(
                  value: 'default_launcher',
                  child: Text('Set Default Launcher'),
                ),
                const PopupMenuItem(
                  value: 'rotate_screen',
                  child: Text('Rotate Screen'),
                ),
                const PopupMenuItem(
                  value: 'builtin_netflix',
                  child: Text('Enable/Disable Built-in Netflix'),
                ),
              ],
              PopupMenuItem(
                value: 'check_updates',
                enabled:
                    !provider.isCheckingForUpdate &&
                    !provider.isPreparingUpdate,
                child: const Text('Check For Updates'),
              ),
            ],
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.tune_rounded, size: 20),
                  if (!compact) ...[
                    const SizedBox(width: 7),
                    Text(
                      'Tools',
                      style: Theme.of(context).textTheme.titleSmall,
                    ),
                    const SizedBox(width: 6),
                    const Icon(Icons.expand_more_rounded, size: 18),
                  ],
                ],
              ),
            ),
          ),
          if (toolbarStreams) ...[const SizedBox(width: 12), _streamButton()],
          SizedBox(width: compact ? 8 : 20),
        ],
      ),
      body: LayoutBuilder(
        builder: (context, constraints) {
          final isDesktop = constraints.maxWidth >= 900;
          final content = Padding(
            padding: EdgeInsets.all(isDesktop ? 20 : 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _UpdateNotice(provider: provider),
                if (provider.isCheckingForUpdate)
                  const LinearProgressIndicator(minHeight: 2),
                if (provider.isUpdateAvailable ||
                    provider.updateCheckError != null ||
                    provider.isCheckingForUpdate)
                  const SizedBox(height: 10),
                if (showStreams && !toolbarStreams) ...[
                  _streamButton(),
                  const SizedBox(height: 12),
                ],
                if (isDesktop)
                  Expanded(
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        SizedBox(
                          width: 320,
                          child: SingleChildScrollView(
                            primary: false,
                            child: _DeviceRail(provider: provider),
                          ),
                        ),
                        const SizedBox(width: 18),
                        Expanded(
                          child: _CatalogAndLog(
                            provider: provider,
                            listHeight: 400,
                            fitHeight: true,
                          ),
                        ),
                      ],
                    ),
                  )
                else ...[
                  _DeviceRail(provider: provider),
                  const SizedBox(height: 16),
                  _CatalogAndLog(provider: provider, listHeight: 300),
                ],
              ],
            ),
          );
          return isDesktop ? content : SingleChildScrollView(child: content);
        },
      ),
    );
  }
}

class _UpdateNotice extends StatelessWidget {
  final AppProvider provider;

  const _UpdateNotice({required this.provider});

  String get _status {
    if (provider.isPreparingUpdate) {
      final percent = provider.updatePercent;
      if (provider.updateReady || percent == 100) return 'Verifying package…';
      return percent == null ? 'Downloading…' : 'Downloading… $percent%';
    }
    final message = provider.updateMessage;
    if (message != null) return message;
    if (provider.updateReady) return 'Download verified. Ready to open.';
    return 'Current version: ${provider.currentAppVersion}';
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    if (provider.isUpdateAvailable && provider.updateCheckError == null) {
      final package = provider.updateRequiresReinstall
          ? null
          : provider.updatePackage;
      final busy =
          provider.isCheckingForUpdate ||
          provider.isPreparingUpdate ||
          (Platform.isAndroid && provider.isBusy);
      final action = package == null
          ? provider.openReleasesPage
          : provider.prepareOrOpenUpdate;
      var label = 'View release';
      if (package != null) {
        label = provider.updateReady ? package.openLabel : 'Download update';
      }
      return Card(
        color: colorScheme.tertiaryContainer,
        child: ListTile(
          dense: true,
          leading: Icon(
            Icons.system_update,
            color: colorScheme.onTertiaryContainer,
          ),
          title: Text(
            'Update available: ${provider.latestAppVersion}',
            style: const TextStyle(fontWeight: FontWeight.w600),
          ),
          subtitle: Text(_status),
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (package != null)
                IconButton(
                  tooltip: 'View release notes',
                  icon: const Icon(Icons.open_in_new, size: 18),
                  onPressed: provider.openReleasesPage,
                ),
              TextButton(onPressed: busy ? null : action, child: Text(label)),
            ],
          ),
        ),
      );
    }
    if (provider.updateCheckError != null) {
      return Card(
        color: colorScheme.errorContainer,
        child: ListTile(
          dense: true,
          leading: Icon(
            Icons.warning_amber_rounded,
            color: colorScheme.onErrorContainer,
          ),
          title: const Text('Could not check for updates'),
          subtitle: Text(provider.updateCheckError!),
          trailing: TextButton(
            onPressed: provider.isCheckingForUpdate
                ? null
                : provider.checkForUpdates,
            child: const Text('Retry'),
          ),
        ),
      );
    }
    return const SizedBox.shrink();
  }
}

class _DeviceRail extends StatelessWidget {
  final AppProvider provider;

  const _DeviceRail({required this.provider});

  @override
  Widget build(BuildContext context) {
    final device = provider.selectedDevice;
    final colors = Theme.of(context).colorScheme;
    final hasError = provider.statusMessage.contains('❌');
    final message = provider.statusMessage.replaceFirst('❌ ', '');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (provider.localDevice != null) ...[
          SegmentedButton<bool>(
            segments: const [
              ButtonSegment(value: true, label: Text('This device')),
              ButtonSegment(value: false, label: Text('Connected device')),
            ],
            selected: {provider.usingLocalDevice},
            onSelectionChanged: provider.isBusy
                ? null
                : (values) => provider.setLocalTarget(values.single),
          ),
          const SizedBox(height: 12),
        ],
        if (provider.usingLocalDevice)
          ListTile(
            leading: const Icon(Icons.tablet_android),
            title: Text(provider.localDevice!.name ?? 'This device'),
            subtitle: Text(
              'Android ${provider.localDevice!.androidVersion} · API ${provider.localDevice!.apiLevel}',
            ),
          )
        else ...[
          Card(
            margin: EdgeInsets.zero,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: _SectionHeader(
                          icon: Icons.devices_rounded,
                          label: device == null
                              ? 'Connect a device'
                              : 'Connected device',
                        ),
                      ),
                      if (!Platform.isAndroid && !Platform.isIOS)
                        TextButton(
                          onPressed: () => showDialog<void>(
                            context: context,
                            builder: (_) => UsbHelpDialog(
                              inspect: provider.inspectUsbConnection,
                            ),
                          ),
                          child: const Text('USB Help'),
                        ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  if (hasError || device == null)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: Text(
                        provider.devices.isEmpty && !hasError
                            ? 'Connect your tablet using a USB data cable or Wi-Fi. Enable USB debugging on the tablet first.'
                            : message,
                        style: TextStyle(
                          color: hasError && device != null
                              ? colors.error
                              : colors.onSurfaceVariant,
                        ),
                      ),
                    ),
                  if (provider.devices.length > 1 ||
                      (device == null && provider.devices.isNotEmpty))
                    Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: DropdownButtonFormField<String>(
                        key: ValueKey(device?.serial),
                        initialValue: device?.serial,
                        isExpanded: true,
                        decoration: const InputDecoration(
                          labelText: 'Target device',
                          contentPadding: EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 8,
                          ),
                        ),
                        items: [
                          for (final target in provider.devices)
                            DropdownMenuItem(
                              value: target.serial,
                              child: Tooltip(
                                message: target.displayName,
                                child: Text(
                                  target.displayName,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ),
                        ],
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
                    ),
                  if (device != null) ...[
                    DeviceCapabilitiesTile(
                      device: device,
                      resources: provider.selectedDeviceResources,
                      refreshing: provider.isRefreshingDeviceResources,
                      onRefresh:
                          provider.isBusy ||
                              provider.isRefreshingDeviceResources
                          ? null
                          : () => provider.refreshDeviceResources(force: true),
                    ),
                    const SizedBox(height: 14),
                  ],
                  _ConnectionActions(provider: provider),
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),
          _MediaPanel(provider: provider),
        ],
      ],
    );
  }
}

class _ConnectionActions extends StatelessWidget {
  const _ConnectionActions({required this.provider});
  final AppProvider provider;

  @override
  Widget build(BuildContext context) => _ActionGrid(
    children: [
      OutlinedButton.icon(
        onPressed: () async {
          final steps = await provider.loadGuide('usb_debug_steps.json');
          if (!context.mounted) return;
          showDialog(
            context: context,
            builder: (_) =>
                GuideDialog(title: 'Developer Mode Guide', steps: steps),
          );
        },
        icon: const Icon(Icons.help_outline_rounded, size: 17),
        label: const Text('Setup guide'),
      ),
      Tooltip(
        message: 'Connect a device over Wi-Fi',
        child: OutlinedButton.icon(
          onPressed: () => Navigator.of(context).push(
            MaterialPageRoute(builder: (_) => const WirelessConnectScreen()),
          ),
          icon: const Icon(Icons.wifi_rounded, size: 17),
          label: const Text('New Wi-Fi'),
        ),
      ),
      if (Platform.isAndroid)
        OutlinedButton.icon(
          onPressed: provider.isBusy ? null : provider.connectUsb,
          icon: const Icon(Icons.usb, size: 18),
          label: const Text('Connect USB'),
        ),
    ],
  );
}

class _MediaPanel extends StatelessWidget {
  const _MediaPanel({required this.provider});
  final AppProvider provider;

  @override
  Widget build(BuildContext context) {
    final canUseDevice = provider.selectedDevice != null && !provider.isBusy;
    final colors = Theme.of(context).colorScheme;
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const _SectionHeader(
              icon: Icons.perm_media_outlined,
              label: 'Media',
            ),
            const SizedBox(height: 12),
            FilledButton.icon(
              onPressed: canUseDevice
                  ? () => showDialog(
                      context: context,
                      builder: (_) => const ScreenMirrorDialog(),
                    )
                  : null,
              style: FilledButton.styleFrom(
                backgroundColor: colors.secondaryContainer,
                foregroundColor: colors.onSecondaryContainer,
              ),
              icon: const Icon(Icons.desktop_windows_outlined, size: 18),
              label: const Text('Remote Control'),
            ),
            const SizedBox(height: 6),
            _ActionGrid(
              children: [
                OutlinedButton.icon(
                  onPressed: canUseDevice ? provider.takeScreenshot : null,
                  icon: const Icon(Icons.camera_alt_outlined, size: 17),
                  label: const Text('Screenshot'),
                ),
                OutlinedButton.icon(
                  onPressed: canUseDevice ? provider.toggleRecording : null,
                  icon: Icon(
                    provider.isRecording ? Icons.stop : Icons.videocam_outlined,
                    size: 18,
                  ),
                  label: Text(provider.isRecording ? 'Stop' : 'Record'),
                  style: provider.isRecording
                      ? OutlinedButton.styleFrom(
                          backgroundColor: colors.errorContainer,
                          foregroundColor: colors.onErrorContainer,
                        )
                      : null,
                ),
              ],
            ),
            const SizedBox(height: 6),
            Row(
              children: [
                IconButton(
                  icon: const Icon(Icons.folder_open_rounded, size: 19),
                  onPressed: provider.openSaveLocation,
                  tooltip: 'Open save folder',
                ),
                Expanded(
                  child: Tooltip(
                    message: provider.saveLocation,
                    child: Text(
                      provider.saveLocation,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.edit_outlined, size: 18),
                  onPressed: provider.chooseSaveLocation,
                  tooltip: 'Change save folder',
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// Share the width evenly, stacking controls for larger type and small screens.
class _ActionGrid extends StatelessWidget {
  const _ActionGrid({required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final twoAcross =
          constraints.maxWidth >= MediaQuery.textScalerOf(context).scale(260);
      return Wrap(
        spacing: 8,
        runSpacing: 6,
        children: [
          for (final (index, child) in children.indexed)
            SizedBox(
              width:
                  twoAcross && !(index.isEven && index == children.length - 1)
                  ? (constraints.maxWidth - 8) / 2
                  : constraints.maxWidth,
              child: child,
            ),
        ],
      );
    },
  );
}

class _CatalogAndLog extends StatelessWidget {
  final AppProvider provider;
  final double listHeight;
  final bool fitHeight;

  const _CatalogAndLog({
    required this.provider,
    required this.listHeight,
    this.fitHeight = false,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final canInstall = provider.catalogDevice != null && !provider.isBusy;
    final actions = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Flexible(
          child: OutlinedButton.icon(
            onPressed: canInstall
                ? () => provider.installLocalApk(
                    (appName) => _showReinstallDialog(context, appName),
                  )
                : null,
            icon: const Icon(Icons.folder_open_outlined, size: 18),
            label: const Text('Install local APK'),
          ),
        ),
        const SizedBox(width: 4),
        IconButton(
          icon: provider.isCheckingCatalog
              ? const SizedBox.square(
                  dimension: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.refresh_rounded, size: 21),
          onPressed: !canInstall || provider.isCheckingCatalog
              ? null
              : provider.refreshCatalog,
          tooltip: 'Refresh compatibility catalog',
        ),
      ],
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        // Keep controls accessible in short windows and at larger text scales.
        final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
        final fitted = fitHeight && constraints.maxHeight >= 430 * scale;
        final stacked = constraints.maxWidth < 540 * scale;
        const title = _SectionHeader(
          icon: Icons.apps_rounded,
          label: 'Compatible applications',
        );
        final list = AppListWidget(
          onConfirmReinstall: (appName) =>
              _showReinstallDialog(context, appName),
        );
        final catalog = Card(
          margin: EdgeInsets.zero,
          clipBehavior: Clip.antiAlias,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 12, 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (stacked) ...[
                      title,
                      const SizedBox(height: 8),
                      actions,
                    ] else
                      Row(
                        children: [
                          const Expanded(child: title),
                          actions,
                        ],
                      ),
                    if (provider.catalogStatus != null &&
                        provider.availableApps.isNotEmpty)
                      Text(
                        provider.catalogStatus!,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ValueListenableBuilder(
                      valueListenable: provider.localApkInstall,
                      builder: (context, install, child) => install == null
                          ? const SizedBox.shrink()
                          : Padding(
                              padding: const EdgeInsets.only(top: 8, bottom: 4),
                              child: LocalInstallProgress(install: install),
                            ),
                    ),
                  ],
                ),
              ),
              if (fitted)
                Expanded(child: list)
              else
                SizedBox(height: listHeight, child: list),
            ],
          ),
        );
        final content = Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (fitted) Expanded(flex: 7, child: catalog) else catalog,
            const SizedBox(height: 16),
            if (fitted)
              const Expanded(flex: 3, child: LogPanel())
            else
              SizedBox(height: 190 * scale, child: const LogPanel()),
          ],
        );
        return fitHeight && !fitted
            ? SingleChildScrollView(primary: false, child: content)
            : content;
      },
    );
  }
}

class _SectionHeader extends StatelessWidget {
  final IconData icon;
  final String label;

  const _SectionHeader({required this.icon, required this.label});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      children: [
        Icon(icon, size: 20, color: theme.colorScheme.primary),
        const SizedBox(width: 9),
        Expanded(
          child: Text(
            label,
            style: theme.textTheme.titleMedium?.copyWith(
              color: theme.colorScheme.onSurface,
              fontWeight: FontWeight.w700,
              letterSpacing: -0.25,
            ),
          ),
        ),
      ],
    );
  }
}

Future<bool> _showReinstallDialog(BuildContext context, String appName) async {
  if (!context.mounted) return false;
  final colorScheme = Theme.of(context).colorScheme;
  return await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Signature Mismatch'),
          scrollable: true,
          content: Text(
            'An installed app shares the package ID of $appName but has a different signature. '
            'It may be a different app or fork.\n\n'
            'Choose Cancel to keep your data and look for an update from the original source. '
            'Uninstall & Reinstall deletes the installed app and its local data, even if the new installation fails.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('Cancel'),
            ),
            TextButton(
              onPressed: () => Navigator.of(context).pop(true),
              style: TextButton.styleFrom(foregroundColor: colorScheme.error),
              child: const Text('Uninstall & Reinstall'),
            ),
          ],
        ),
      ) ??
      false;
}

void _showRotateScreenDialog(BuildContext context, AppProvider provider) async {
  const labels = [
    '0° (Natural)',
    '90° (Landscape)',
    '180° (Inverted)',
    '270° (Landscape Flipped)',
  ];
  const icons = [
    Icons.stay_current_portrait,
    Icons.stay_current_landscape,
    Icons.stay_current_portrait,
    Icons.stay_current_landscape,
  ];

  int currentRotation = await provider.getRotation();
  bool autoRotate = await provider.getAutoRotation();

  if (!context.mounted) return;
  final colorScheme = Theme.of(context).colorScheme;

  showDialog(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setDialogState) => AlertDialog(
        title: const Text("Rotate Screen"),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              icons[currentRotation],
              size: 64,
              color: autoRotate ? colorScheme.outline : colorScheme.primary,
            ),
            const SizedBox(height: 12),
            Text(
              labels[currentRotation],
              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 16),
            ElevatedButton.icon(
              icon: const Icon(Icons.rotate_right),
              label: const Text("Rotate"),
              onPressed: autoRotate
                  ? null
                  : () async {
                      final next = (currentRotation + 1) % 4;
                      final success = await provider.setRotation(next);
                      if (success) {
                        setDialogState(() {
                          currentRotation = next;
                          autoRotate = false;
                        });
                      }
                    },
            ),
            const SizedBox(height: 16),
            const Divider(),
            SwitchListTile(
              title: const Text("Auto-rotate"),
              subtitle: const Text("Use accelerometer to rotate"),
              value: autoRotate,
              onChanged: (value) async {
                final success = await provider.setAutoRotation(value);
                if (success) {
                  setDialogState(() {
                    autoRotate = value;
                  });
                }
              },
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text("Done"),
          ),
        ],
      ),
    ),
  );
}

void _showBuiltinNetflixDialog(BuildContext context, AppProvider provider) {
  final colorScheme = Theme.of(context).colorScheme;
  final target = provider.selectedDevice!;
  final deviceName = target.name ?? target.serial;

  Future<void> runNetflixTool(bool enabled) async {
    Navigator.pop(context);
    if (provider.selectedDevice != target || provider.isBusy) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Device changed or busy. Check the target and try again.',
          ),
        ),
      );
      return;
    }

    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (_) => AlertDialog(
        content: Row(
          children: [
            const CircularProgressIndicator(),
            const SizedBox(width: 16),
            Expanded(
              child: Text(
                enabled
                    ? "Enabling built-in Netflix..."
                    : "Restoring Netflix defaults...",
              ),
            ),
          ],
        ),
      ),
    );

    final results = await provider.setBuiltinNetflixEnabled(enabled);

    if (context.mounted) Navigator.pop(context);
    if (!context.mounted) return;

    final allOk = results.isNotEmpty && results.values.every((v) => v);
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        icon: Icon(
          allOk ? Icons.check_circle : Icons.warning_amber,
          color: allOk ? AppColors.success : AppColors.warning,
          size: 48,
        ),
        title: Text(allOk ? "Netflix Updated" : "Netflix Update Incomplete"),
        scrollable: true,
        content: SizedBox(
          width: double.maxFinite,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: results.isEmpty
                ? [
                    const Text(
                      "No commands were run. Make sure a supported device is connected.",
                    ),
                  ]
                : results.entries
                      .map(
                        (entry) => Row(
                          children: [
                            Icon(
                              entry.value ? Icons.check : Icons.close,
                              color: entry.value
                                  ? AppColors.success
                                  : colorScheme.error,
                              size: 18,
                            ),
                            const SizedBox(width: 8),
                            Expanded(child: Text(entry.key)),
                          ],
                        ),
                      )
                      .toList(),
          ),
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

  showDialog(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text("Built-in Netflix"),
      scrollable: true,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text("Target device: $deviceName"),
          const SizedBox(height: 12),
          const Text(
            "On some tablets, Peloton shows a metrics bar over Netflix or closes it after inactivity. "
            "Enable Netflix checks for the built-in app and Peloton plugin, "
            "allows Netflix background activity and disables com.onepeloton.systempluginui.",
          ),
          const SizedBox(height: 12),
          const Text(
            "Other Peloton overlays may disappear. Restore Defaults re-enables the plugin and resets the Netflix exceptions.",
            style: TextStyle(fontWeight: FontWeight.w600),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx),
          child: const Text("Cancel"),
        ),
        TextButton(
          onPressed: () => runNetflixTool(false),
          child: const Text("Restore Defaults"),
        ),
        ElevatedButton(
          onPressed: () => runNetflixTool(true),
          child: const Text("Enable Netflix"),
        ),
      ],
    ),
  );
}

void _showDefaultLauncherDialog(
  BuildContext context,
  AppProvider provider,
) async {
  final colorScheme = Theme.of(context).colorScheme;
  // Show loading dialog
  showDialog(
    context: context,
    barrierDismissible: false,
    builder: (_) => const AlertDialog(
      content: Row(
        children: [
          CircularProgressIndicator(),
          SizedBox(width: 16),
          Text("Detecting installed launchers..."),
        ],
      ),
    ),
  );

  final launchers = await provider.getInstalledLaunchers();
  final currentDefaultComponent = await provider.getDefaultLauncherComponent();

  if (context.mounted) Navigator.pop(context); // Close loading
  if (!context.mounted) return;

  if (launchers.isEmpty) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text("No Launchers Found"),
        content: const Text(
          "Could not detect any launcher apps on the device.\n\n"
          "Install a launcher (like Nova or Kvaesitso) from the app list first.",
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

  showDialog(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text("Set Default Launcher"),
      content: SizedBox(
        width: double.maxFinite,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              "Select a launcher and OpenPelo will set it as the default HOME app using ADB.",
              style: TextStyle(fontSize: 13),
            ),
            if (currentDefaultComponent != null) ...[
              const SizedBox(height: 8),
              Text(
                "Current default: $currentDefaultComponent",
                style: TextStyle(
                  fontSize: 12,
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
            ],
            const SizedBox(height: 12),
            ...launchers.map((launcher) {
              final pkg = launcher['package'] ?? '';
              final label = launcher['label'] ?? pkg;
              final component = launcher['component'] ?? '';
              final isCurrentDefault =
                  currentDefaultComponent != null &&
                  component == currentDefaultComponent;

              return ListTile(
                tileColor: isCurrentDefault
                    ? AppColors.success.withValues(alpha: 0.12)
                    : null,
                leading: Icon(
                  isCurrentDefault ? Icons.check_circle : Icons.home_outlined,
                  color: isCurrentDefault ? AppColors.success : null,
                ),
                title: Text(
                  isCurrentDefault ? "$label (Current Default)" : label,
                  style: TextStyle(
                    fontWeight: isCurrentDefault
                        ? FontWeight.w600
                        : FontWeight.normal,
                  ),
                ),
                subtitle: Text(
                  pkg,
                  style: TextStyle(
                    fontSize: 12,
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
                trailing: ElevatedButton(
                  onPressed: () async {
                    Navigator.pop(ctx);
                    if (component.isEmpty) {
                      if (context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: const Text(
                              "Could not determine launcher activity component.",
                            ),
                            backgroundColor: colorScheme.error,
                          ),
                        );
                      }
                      return;
                    }

                    final beforeComponent = await provider
                        .getDefaultLauncherComponent();
                    final success = await provider.setDefaultLauncher(
                      component,
                    );
                    final afterComponent = await provider
                        .getDefaultLauncherComponent();
                    final verified = success && afterComponent == component;

                    String feedback;
                    if (verified) {
                      feedback =
                          "Default launcher updated.\nBefore: ${beforeComponent ?? 'Unknown'}\nAfter: ${afterComponent ?? 'Unknown'}";
                    } else if (success) {
                      feedback =
                          "Launcher command sent, but verification did not match.\nBefore: ${beforeComponent ?? 'Unknown'}\nAfter: ${afterComponent ?? 'Unknown'}\nExpected: $component";
                    } else {
                      feedback =
                          "Failed to set $label as default launcher.\nBefore: ${beforeComponent ?? 'Unknown'}\nAfter: ${afterComponent ?? 'Unknown'}";
                    }

                    if (context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text(feedback),
                          backgroundColor: verified
                              ? AppColors.success
                              : colorScheme.error,
                          duration: const Duration(seconds: 7),
                        ),
                      );
                    }
                  },
                  child: const Text("Set Default"),
                ),
              );
            }),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx),
          child: const Text("Close"),
        ),
      ],
    ),
  );
}

void _showDeveloperOptionsDialog(BuildContext context, AppProvider provider) {
  final colorScheme = Theme.of(context).colorScheme;
  final serial = provider.selectedDevice!.serial;
  final deviceName = provider.selectedDevice!.name ?? serial;

  // Track checkbox state in the dialog
  final api = provider.selectedDevice!.apiLevel;
  final supportsPairing = api == null || api >= 30;
  bool wirelessDebugging = supportsPairing;
  bool stayAwake = false;

  showDialog(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setDialogState) => AlertDialog(
        title: const Text("Enable Developer Settings"),
        scrollable: true,
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              "Select settings to enable on $deviceName:",
              style: const TextStyle(fontWeight: FontWeight.w500),
            ),
            const SizedBox(height: 16),
            CheckboxListTile(
              value: wirelessDebugging,
              onChanged: supportsPairing
                  ? (v) => setDialogState(() => wirelessDebugging = v ?? false)
                  : null,
              title: const Text("Wireless Debugging"),
              subtitle: Text(
                supportsPairing
                    ? 'Adds the quick settings tile and requests wireless debugging on Android 11 or later.'
                    : 'For Android 10 or earlier, use New Wi-Fi → Pair using USB.',
              ),
              controlAffinity: ListTileControlAffinity.leading,
              dense: true,
            ),
            CheckboxListTile(
              value: stayAwake,
              onChanged: (v) => setDialogState(() => stayAwake = v ?? false),
              title: const Text("Stay Awake While Charging"),
              subtitle: const Text(
                "Prevents screen from sleeping when plugged in",
              ),
              controlAffinity: ListTileControlAffinity.leading,
              dense: true,
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text("Cancel"),
          ),
          ElevatedButton(
            onPressed: (!wirelessDebugging && !stayAwake)
                ? null
                : () async {
                    Navigator.pop(ctx);

                    // Show progress
                    showDialog(
                      context: context,
                      barrierDismissible: false,
                      builder: (_) => const AlertDialog(
                        content: Row(
                          children: [
                            CircularProgressIndicator(),
                            SizedBox(width: 16),
                            Text("Applying settings..."),
                          ],
                        ),
                      ),
                    );

                    final results = await provider.enableDeveloperSettings(
                      serial: serial,
                      wirelessDebugging: wirelessDebugging,
                      stayAwake: stayAwake,
                    );

                    if (context.mounted) {
                      Navigator.pop(context); // Close progress
                    }

                    if (context.mounted) {
                      final allOk = results.values.every((v) => v);
                      showDialog(
                        context: context,
                        builder: (ctx2) => AlertDialog(
                          icon: Icon(
                            allOk ? Icons.check_circle : Icons.warning_amber,
                            color: allOk
                                ? AppColors.success
                                : AppColors.warning,
                            size: 48,
                          ),
                          title: Text(
                            allOk ? "Settings Applied" : "Partial Success",
                          ),
                          content: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: results.entries
                                .map(
                                  (e) => Row(
                                    children: [
                                      Icon(
                                        e.value ? Icons.check : Icons.close,
                                        color: e.value
                                            ? AppColors.success
                                            : colorScheme.error,
                                        size: 18,
                                      ),
                                      const SizedBox(width: 8),
                                      Expanded(child: Text(e.key)),
                                    ],
                                  ),
                                )
                                .toList(),
                          ),
                          actions: [
                            TextButton(
                              onPressed: () => Navigator.pop(ctx2),
                              child: const Text("OK"),
                            ),
                          ],
                        ),
                      );
                    }
                  },
            child: const Text("Apply"),
          ),
        ],
      ),
    ),
  );
}
