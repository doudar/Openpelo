import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../models/app_model.dart';
import '../../models/device_model.dart';
import '../../providers/app_provider.dart';
import '../../services/app_categories.dart';
import '../../services/ride_setup.dart';
import '../../theme/app_theme.dart';
import '../log_panel.dart';
import '../reinstall_confirm_dialog.dart';
import 'wizard_ride_setup.dart';

/// Immutable/session-scoped state for Guided Setup Step 4 so background catalog
/// reloads (such as enabling Wi-Fi ADB over USB) never hide or reset the
/// installation summary or post-install quick-setup cards.
class WizardInstallSession {
  final String deviceScopeKey;
  final List<AppModel> queuedApps;
  final Map<String, WizardAppProgress> progressByAppName;
  final Set<String> knownInstalledPackages;
  final Set<String> catalogLauncherPackages;
  List<Map<String, String>> cachedLaunchers;
  String? defaultLauncherComponent;
  bool hasBatchStarted = false;
  bool isBatchRunning = false;
  WizardCancelToken? activeCancelToken;
  late final rideSetup = RideSetupController(belongsTo: belongsTo);

  WizardInstallSession({
    required this.deviceScopeKey,
    required List<AppModel> queuedApps,
    required Set<String> preExistingInstalledPackages,
    required this.catalogLauncherPackages,
    List<Map<String, String>> initialLaunchers = const [],
  }) : queuedApps = List.unmodifiable(queuedApps),
       progressByAppName = {
         for (final app in queuedApps)
           app.name: const WizardAppProgress(stage: WizardAppStage.waiting),
       },
       knownInstalledPackages = {...preExistingInstalledPackages},
       cachedLaunchers = List.of(initialLaunchers);

  /// Results, retries and setup actions belong to the tablet they started on.
  bool belongsTo(DeviceModel? device) =>
      device != null && deviceScopeKey == (device.identityKey ?? device.serial);

  List<AppModel> get failedOrCanceledApps => [
    for (final app in queuedApps)
      if (progressByAppName[app.name]?.stage == WizardAppStage.failed ||
          progressByAppName[app.name]?.stage == WizardAppStage.canceled)
        app,
  ];

  bool get installedGrupetto => queuedApps.any(
    (app) =>
        app.androidPackage == grupettoPackage &&
        progressByAppName[app.name]?.stage == WizardAppStage.installed,
  );

  int get installedCount => queuedApps
      .where(
        (app) => progressByAppName[app.name]?.stage == WizardAppStage.installed,
      )
      .length;
}

class WizardStepInstallFinish extends StatefulWidget {
  static final Uri setupBlogUri = Uri.parse(
    'https://smartspin2k.com/blog/peloton-zwift-erg-openpelo-grupetto',
  );
  static final Uri tutorialVideoUri = Uri.parse(
    'https://www.youtube.com/watch?v=Fc8EaQflems',
  );

  final WizardInstallSession session;
  final VoidCallback onBackToChooseApps;
  final VoidCallback onDone;
  final VoidCallback onSessionChanged;

  const WizardStepInstallFinish({
    super.key,
    required this.session,
    required this.onBackToChooseApps,
    required this.onDone,
    required this.onSessionChanged,
  });

  @override
  State<WizardStepInstallFinish> createState() =>
      _WizardStepInstallFinishState();
}

class _WizardStepInstallFinishState extends State<WizardStepInstallFinish> {
  bool _showTechnicalLogs = false;
  bool _settingLauncher = false;
  bool _launchersRead = false;
  String? _launcherFeedback;
  bool _launcherFeedbackIsError = false;
  bool _enablingWifi = false;
  String? _wifiFeedback;
  bool _wifiFeedbackIsError = false;

  WizardInstallSession get _session => widget.session;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (_session.queuedApps.isNotEmpty && !_session.hasBatchStarted) {
        unawaited(_runBatch(_session.queuedApps));
      } else if (!_session.isBatchRunning) {
        unawaited(_beginQuickSetup());
      }
    });
  }

  Future<void> _runBatch(List<AppModel> appsToRun) async {
    if (!mounted || appsToRun.isEmpty || _session.isBatchRunning) return;
    final provider = context.read<AppProvider>();
    final device = provider.selectedDevice;
    // Without a tablet, the batch reports each app as disconnected.
    if (device != null && !_session.belongsTo(device)) return;
    final token = WizardCancelToken();
    // The current app keeps installing after Stop & Exit, so its signature
    // prompt needs a context that outlives this step.
    final dialogContext = Navigator.of(context, rootNavigator: true).context;

    setState(() {
      _session.hasBatchStarted = true;
      _session.isBatchRunning = true;
      _session.activeCancelToken = token;
      for (final app in appsToRun) {
        _session.progressByAppName[app.name] = const WizardAppProgress(
          stage: WizardAppStage.waiting,
        );
      }
    });
    widget.onSessionChanged();

    try {
      await provider.runWizardInstallBatch(
        appsToRun,
        cancelToken: token,
        onConfirmReinstall: (appName) =>
            showReinstallConfirmDialog(dialogContext, appName),
        onProgress: (app, progress) {
          if (progress.stage == WizardAppStage.installed) {
            final pkg = progress.installedPackageId ?? app.androidPackage;
            if (pkg != null && pkg.isNotEmpty) {
              _session.knownInstalledPackages.add(pkg);
            }
          }
          if (mounted) {
            setState(() {
              _session.progressByAppName[app.name] = progress;
            });
          } else {
            _session.progressByAppName[app.name] = progress;
          }
        },
      );
    } finally {
      _forgetRemovedApps(provider, appsToRun);
      _session.isBatchRunning = false;
      _session.activeCancelToken = null;
      if (mounted) {
        setState(() {});
        widget.onSessionChanged();
        await _refreshLauncherState();
        _launchersRead = true;
        // A retried app can bring Grupetto back after an earlier check.
        _startRideSetup(
          again: appsToRun.any((app) => app.androidPackage == grupettoPackage),
        );
      }
    }
  }

  Future<void> _beginQuickSetup() async {
    await _refreshLauncherState();
    _launchersRead = true;
    _startRideSetup();
  }

  bool _showsRideSetup(AppProvider provider) =>
      !_session.isBatchRunning &&
      _session.knownInstalledPackages.contains(grupettoPackage) &&
      (_session.rideSetup.started ||
          _session.belongsTo(provider.selectedDevice));

  void _startRideSetup({bool again = false}) {
    if (!mounted) return;
    final provider = context.read<AppProvider>();
    final ride = _session.rideSetup;
    if (!_showsRideSetup(provider) || (ride.started && !again)) return;
    // Installing Grupetto here includes setting it up. On a tablet that
    // already had it, look first and let the rider choose the fix.
    unawaited(ride.run(provider, fix: _session.installedGrupetto));
  }

  Future<void> _refreshLauncherState() async {
    if (!mounted) return;
    final provider = context.read<AppProvider>();
    if (!_session.belongsTo(provider.selectedDevice) || provider.isBusy) return;
    try {
      final launchers = await provider.getInstalledLaunchers();
      final currentDefault = await provider.getDefaultLauncherComponent();
      if (!mounted || !_session.belongsTo(provider.selectedDevice)) return;
      setState(() {
        if (launchers.isNotEmpty) {
          _session.cachedLaunchers = launchers;
          for (final l in launchers) {
            final pkg = l['package'];
            if (pkg != null &&
                isCustomThirdPartyLauncher(
                  pkg,
                  catalogLauncherPackages: _session.catalogLauncherPackages,
                  nonSystemPackages: _session.knownInstalledPackages,
                )) {
              _session.knownInstalledPackages.add(pkg);
            }
          }
        }
        if (currentDefault != null) {
          _session.defaultLauncherComponent = currentDefault;
        }
      });
    } catch (_) {}
  }

  List<Map<String, String>> _customLaunchers() {
    final custom = <Map<String, String>>[];
    for (final launcher in _session.cachedLaunchers) {
      final pkg = launcher['package'] ?? '';
      if (isCustomThirdPartyLauncher(
        pkg,
        catalogLauncherPackages: _session.catalogLauncherPackages,
        nonSystemPackages: _session.knownInstalledPackages,
      )) {
        custom.add(launcher);
      }
    }
    // Honor an explicit install first, then offer Bike Studio ahead of other
    // launchers already present, regardless of the order returned by ADB.
    final installedInSessionPkgs = {
      for (final app in _session.queuedApps)
        if (app.category == 'Launchers' &&
            _session.progressByAppName[app.name]?.stage ==
                WizardAppStage.installed &&
            app.androidPackage != null)
          app.androidPackage!,
    };
    int priority(Map<String, String> launcher) {
      final pkg = launcher['package'];
      if (installedInSessionPkgs.contains(pkg)) return 0;
      return pkg == bikeStudioPackage ? 1 : 2;
    }

    custom.sort((a, b) => priority(a).compareTo(priority(b)));
    return custom;
  }

  /// Peloton's own Home does not list added apps. A launcher does.
  bool _usesCustomHomeScreen() {
    final home = _session.defaultLauncherComponent;
    return home != null &&
        _customLaunchers().any((launcher) => launcher['component'] == home);
  }

  String _launcherLabel(Map<String, String> launcher) {
    final package = launcher['package'];
    // Some tablets return the package name instead of the app label.
    if (package == bikeStudioPackage) return 'Bike Studio';
    final label = launcher['label'];
    if (label != null && label != package) return label;
    final known = [
      ..._session.queuedApps,
      ...context.read<AppProvider>().availableApps.values,
    ].where((app) => app.androidPackage == package).firstOrNull;
    if (known != null) return known.name;
    // A package name means nothing to a rider, but tells several apart.
    return package == null || _customLaunchers().length == 1
        ? 'Your home screen app'
        : package;
  }

  bool _hasQueuedOrKnownCustomLauncher() {
    if (_customLaunchers().isNotEmpty) return true;
    for (final pkg in _session.knownInstalledPackages) {
      if (isCustomThirdPartyLauncher(
        pkg,
        catalogLauncherPackages: _session.catalogLauncherPackages,
      )) {
        return true;
      }
    }
    for (final app in _session.queuedApps) {
      if (app.category == 'Launchers' &&
          _session.progressByAppName[app.name]?.stage ==
              WizardAppStage.installed) {
        return true;
      }
    }
    return false;
  }

  Future<void> _setDefaultLauncher(Map<String, String> launcher) async {
    final component = launcher['component'] ?? '';
    final label = _launcherLabel(launcher);
    if (component.isEmpty) return;

    final provider = context.read<AppProvider>();
    setState(() {
      _settingLauncher = true;
      _launcherFeedback = null;
      _launcherFeedbackIsError = false;
    });
    try {
      final ok = await provider.setDefaultLauncher(component);
      final after = await provider.getDefaultLauncherComponent();
      if (!mounted) return;
      final verified = ok && after == component;
      setState(() {
        if (verified) {
          _session.defaultLauncherComponent = component;
          _launcherFeedback = '$label is now set as your Default Home Screen.';
          _launcherFeedbackIsError = false;
        } else {
          _launcherFeedback =
              'Could not verify $label as default home screen. Try Tools → Set Default Launcher.';
          _launcherFeedbackIsError = true;
        }
      });
    } finally {
      if (mounted) setState(() => _settingLauncher = false);
    }
  }

  /// A reinstall removes the old app first. If installing then fails, the app
  /// is gone, so the finish cards must not mention it.
  void _forgetRemovedApps(AppProvider provider, List<AppModel> apps) {
    if (!_session.belongsTo(provider.selectedDevice) ||
        !provider.hasInstalledAppInfo) {
      return;
    }
    // The app list only covers packages in the current catalog.
    final checked = {
      for (final app in provider.availableApps.values) app.androidPackage,
    };
    for (final app in apps) {
      final package = app.androidPackage;
      if (package != null &&
          checked.contains(package) &&
          provider.installedAppFor(app) == null) {
        _session.knownInstalledPackages.remove(package);
      }
    }
  }

  Future<void> _enableWirelessOverUsb() async {
    final provider = context.read<AppProvider>();
    final device = provider.selectedDevice;
    if (device == null ||
        device.transport != 'usb' ||
        !_session.belongsTo(device)) {
      return;
    }

    setState(() {
      _enablingWifi = true;
      _wifiFeedback = null;
      _wifiFeedbackIsError = false;
    });
    try {
      if ((device.apiLevel ?? 0) >= 30) {
        await provider.enableDeveloperSettings(
          serial: device.serial,
          wirelessDebugging: true,
        );
      }
      final ip = await provider.enableWirelessViaUsb(device.serial);
      if (!mounted) return;
      setState(() {
        if (ip != null) {
          _wifiFeedback =
              'Wireless ADB enabled at $ip:5555! You can now unplug the USB cable.';
          _wifiFeedbackIsError = false;
        } else {
          _wifiFeedback =
              'Could not confirm Wi-Fi ADB. Keep USB plugged in and verify both your computer and Peloton are on the same Wi-Fi network.';
          _wifiFeedbackIsError = true;
        }
      });
    } finally {
      if (mounted) setState(() => _enablingWifi = false);
    }
  }

  String _formatMegabytes(int bytes) {
    final mb = bytes / (1024 * 1024);
    return '${mb.toStringAsFixed(1)} MB';
  }

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<AppProvider>();
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final hasQueue = _session.queuedApps.isNotEmpty;
    final failedApps = _session.failedOrCanceledApps;
    final canRetry =
        !_session.isBatchRunning &&
        _session.belongsTo(provider.selectedDevice) &&
        !provider.isBusy;

    final showRide = _showsRideSetup(provider);
    if (showRide && _launchersRead && !_session.rideSetup.started) {
      // The tablet was away when setup would have started, and is back now.
      _launchersRead = false;
      WidgetsBinding.instance.addPostFrameCallback((_) => _beginQuickSetup());
    }
    final hasHomeScreenApp = _hasQueuedOrKnownCustomLauncher();
    Widget queueCard() => _buildInstallQueueCard(
      context,
      provider: provider,
      failedApps: failedApps,
      canRetry: canRetry,
    );
    List<Widget> quickSetup() => [
      if (hasHomeScreenApp && !showRide) ...[
        _buildDefaultLauncherCard(context, provider),
        const SizedBox(height: 14),
      ],
      _buildWirelessSetupCard(context, provider),
      const SizedBox(height: 14),
      _buildTailoredNextStepsCard(context),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 960),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (!showRide) ...[
                      Text(
                        'Step 4: Install & Quick Setup',
                        style: theme.textTheme.titleLarge?.copyWith(
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        hasQueue
                            ? (_session.isBatchRunning
                                  ? 'Downloading and installing your selected apps on your Peloton…'
                                  : 'Installation finished (${_session.installedCount} of ${_session.queuedApps.length} installed). Complete quick setup below.')
                            : 'No new app installs were queued. Use the quick-setup actions and on-bike guide below.',
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: colorScheme.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(height: 16),
                    ],

                    // Phase 4A: Guided Batch Installation Queue
                    if (hasQueue && (!showRide || failedApps.isNotEmpty)) ...[
                      queueCard(),
                      const SizedBox(height: 16),
                    ],

                    // Phase 4B: Post-Install Quick-Setup & Next Steps
                    if (showRide) ...[
                      WizardRideSetup(
                        controller: _session.rideSetup,
                        onBackToChooseApps: widget.onBackToChooseApps,
                        grupettoOnHomeScreen: _usesCustomHomeScreen(),
                        canSetHomeScreen: hasHomeScreenApp,
                      ),
                      const SizedBox(height: 14),
                      if (hasHomeScreenApp) ...[
                        ListenableBuilder(
                          listenable: _session.rideSetup,
                          builder: (context, _) => _buildDefaultLauncherCard(
                            context,
                            provider,
                            quiet:
                                _session.rideSetup.stage !=
                                RideSetupStage.ready,
                          ),
                        ),
                        const SizedBox(height: 14),
                      ],
                      Card(
                        margin: EdgeInsets.zero,
                        clipBehavior: Clip.antiAlias,
                        child: ExpansionTile(
                          title: const Text('More setup options'),
                          subtitle: const Text(
                            'Wi-Fi and tips for your other apps',
                          ),
                          shape: const Border(),
                          childrenPadding: const EdgeInsets.fromLTRB(
                            12,
                            0,
                            12,
                            12,
                          ),
                          children: [
                            if (hasQueue && failedApps.isEmpty) ...[
                              queueCard(),
                              const SizedBox(height: 14),
                            ],
                            ...quickSetup(),
                          ],
                        ),
                      ),
                    ] else if (!_session.isBatchRunning)
                      ...quickSetup(),
                  ],
                ),
              ),
            ),
          ),
        ),

        // Sticky Bottom Bar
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
                    onPressed: _session.isBatchRunning
                        ? null
                        : widget.onBackToChooseApps,
                    icon: const Icon(Icons.arrow_back, size: 18),
                    label: const Text('Back to Choose Apps'),
                  ),
                  if (_session.isBatchRunning)
                    OutlinedButton.icon(
                      onPressed: _session.activeCancelToken?.isCanceled == true
                          ? null
                          : () {
                              setState(() {
                                _session.activeCancelToken?.cancel();
                              });
                            },
                      icon: const Icon(Icons.stop_circle_outlined, size: 18),
                      label: Text(
                        _session.activeCancelToken?.isCanceled == true
                            ? 'Stopping after current app…'
                            : 'Stop Remaining Installs',
                      ),
                    )
                  else
                    // Until the rider is ready, the next step is in the card.
                    ListenableBuilder(
                      listenable: _session.rideSetup,
                      builder: (context, _) =>
                          showRide &&
                              _session.rideSetup.stage != RideSetupStage.ready
                          ? OutlinedButton(
                              onPressed: widget.onDone,
                              child: const Text('Finish later'),
                            )
                          : FilledButton.icon(
                              onPressed: widget.onDone,
                              icon: const Icon(Icons.check, size: 18),
                              label: const Text('Done — Go to OpenPelo'),
                            ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildInstallQueueCard(
    BuildContext context, {
    required AppProvider provider,
    required List<AppModel> failedApps,
    required bool canRetry,
  }) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final otherTablet =
        provider.selectedDevice != null &&
        !_session.belongsTo(provider.selectedDevice);
    final blocked =
        !_session.isBatchRunning &&
        (otherTablet ||
            (provider.selectedDevice == null && failedApps.isNotEmpty));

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
                    if (_session.isBatchRunning)
                      const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2.2),
                      )
                    else
                      Icon(
                        failedApps.isEmpty
                            ? Icons.check_circle
                            : Icons.info_outline,
                        color: failedApps.isEmpty
                            ? AppColors.success
                            : AppColors.warning,
                      ),
                    const SizedBox(width: 10),
                    Flexible(
                      child: Text(
                        _session.isBatchRunning
                            ? 'Installing Selected Apps (${_session.installedCount} / ${_session.queuedApps.length})'
                            : 'App Installation Summary (${_session.installedCount} / ${_session.queuedApps.length} installed)',
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ],
                ),
                if (!_session.isBatchRunning && failedApps.length > 1)
                  FilledButton.icon(
                    onPressed: canRetry ? () => _runBatch(failedApps) : null,
                    icon: const Icon(Icons.refresh, size: 18),
                    label: Text('Retry Failed (${failedApps.length})'),
                  ),
              ],
            ),
            if (blocked) ...[
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: colorScheme.errorContainer.withValues(alpha: 0.65),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(
                    color: colorScheme.error.withValues(alpha: 0.4),
                  ),
                ),
                child: Row(
                  children: [
                    Icon(Icons.usb_off, color: colorScheme.error, size: 20),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        otherTablet
                            ? 'A different tablet is selected. Select the one this setup started on, or go back to choose apps for this tablet.'
                            : 'Tablet disconnected. Reconnect your Peloton over USB or Wi-Fi — Retry will unlock automatically once detected.',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colorScheme.onErrorContainer,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 12),
            for (var i = 0; i < _session.queuedApps.length; i++) ...[
              if (i > 0) const Divider(height: 1),
              _buildQueueItemRow(
                context,
                app: _session.queuedApps[i],
                progress:
                    _session.progressByAppName[_session.queuedApps[i].name] ??
                    const WizardAppProgress(stage: WizardAppStage.waiting),
                canRetry: canRetry,
              ),
            ],
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: () {
                  setState(() => _showTechnicalLogs = !_showTechnicalLogs);
                },
                icon: Icon(
                  _showTechnicalLogs ? Icons.expand_less : Icons.terminal,
                  size: 18,
                ),
                label: Text(
                  _showTechnicalLogs
                      ? 'Hide technical details'
                      : 'Show technical details',
                ),
              ),
            ),
            if (_showTechnicalLogs) ...[
              const SizedBox(height: 8),
              const SizedBox(height: 180, child: LogPanel()),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildQueueItemRow(
    BuildContext context, {
    required AppModel app,
    required WizardAppProgress progress,
    required bool canRetry,
  }) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    final (
      IconData icon,
      Color color,
      String statusLabel,
      bool spinning,
    ) = switch (progress.stage) {
      WizardAppStage.waiting => (
        Icons.schedule,
        colorScheme.onSurfaceVariant,
        'Waiting',
        false,
      ),
      WizardAppStage.downloading => (
        Icons.downloading,
        colorScheme.primary,
        progress.downloadPercent != null
            ? 'Downloading (${progress.downloadPercent}%)…'
            : progress.receivedBytes > 0
            ? 'Downloading (${_formatMegabytes(progress.receivedBytes)})…'
            : 'Downloading…',
        true,
      ),
      WizardAppStage.installing => (
        Icons.install_mobile,
        colorScheme.primary,
        'Installing on Peloton…',
        true,
      ),
      WizardAppStage.installed => (
        Icons.check_circle,
        AppColors.success,
        progress.message ?? 'Installed',
        false,
      ),
      WizardAppStage.canceled => (
        Icons.pause_circle_outline,
        colorScheme.onSurfaceVariant,
        progress.message ?? 'Stopped',
        false,
      ),
      WizardAppStage.failed => (
        Icons.error_outline,
        colorScheme.error,
        progress.message ?? 'Failed',
        false,
      ),
    };

    final showRetry =
        progress.stage == WizardAppStage.failed ||
        progress.stage == WizardAppStage.canceled;

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          if (spinning)
            const SizedBox(
              width: 20,
              height: 20,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          else
            Icon(icon, color: color, size: 20),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  app.name,
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  statusLabel,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: color,
                    fontWeight: progress.stage == WizardAppStage.installed
                        ? FontWeight.w600
                        : FontWeight.normal,
                  ),
                ),
                if (progress.stage == WizardAppStage.downloading &&
                    progress.downloadPercent != null) ...[
                  const SizedBox(height: 4),
                  LinearProgressIndicator(
                    value: progress.downloadPercent! / 100.0,
                    minHeight: 4,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ],
              ],
            ),
          ),
          if (showRetry) ...[
            const SizedBox(width: 12),
            OutlinedButton.icon(
              onPressed: canRetry ? () => _runBatch([app]) : null,
              icon: const Icon(Icons.refresh, size: 16),
              label: const Text('Retry'),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildDefaultLauncherCard(
    BuildContext context,
    AppProvider provider, {
    bool quiet = false,
  }) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final customLaunchers = _customLaunchers();
    final primaryLauncher = customLaunchers.firstOrNull;
    final primaryComponent = primaryLauncher?['component'] ?? '';
    final isAlreadyDefault =
        primaryLauncher != null &&
        primaryComponent.isNotEmpty &&
        _session.defaultLauncherComponent == primaryComponent;

    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  isAlreadyDefault ? Icons.check_circle : Icons.home_outlined,
                  color: isAlreadyDefault
                      ? AppColors.success
                      : colorScheme.primary,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Set Default Home Screen',
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              'Choose what opens when you press Home. You can restore Peloton Home anytime from Tools → Set Default Launcher.',
              style: theme.textTheme.bodySmall?.copyWith(
                color: colorScheme.onSurfaceVariant,
                height: 1.35,
              ),
            ),
            const SizedBox(height: 12),
            if (isAlreadyDefault)
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 10,
                ),
                decoration: BoxDecoration(
                  color: AppColors.success.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(
                    color: AppColors.success.withValues(alpha: 0.4),
                  ),
                ),
                child: Row(
                  children: [
                    const Icon(
                      Icons.check_circle,
                      color: AppColors.success,
                      size: 18,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        '${_launcherLabel(primaryLauncher)} is set as your Default Home Screen.',
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: AppColors.success,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ],
                ),
              )
            else if (primaryLauncher != null)
              Wrap(
                spacing: 10,
                runSpacing: 8,
                children: [
                  for (final (launcher, launcherLabel) in customLaunchers.map(
                    (launcher) => (launcher, _launcherLabel(launcher)),
                  ))
                    FilledButton.icon(
                      // Only the next step should stand out until the rider
                      // is ready.
                      style: quiet
                          ? FilledButton.styleFrom(
                              backgroundColor: colorScheme.secondaryContainer,
                              foregroundColor: colorScheme.onSecondaryContainer,
                            )
                          : null,
                      onPressed:
                          _settingLauncher ||
                              !_session.belongsTo(provider.selectedDevice) ||
                              provider.isBusy
                          ? null
                          : () => _setDefaultLauncher(launcher),
                      icon: _settingLauncher
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Colors.white,
                              ),
                            )
                          : const Icon(Icons.home, size: 18),
                      label: Text(
                        launcherLabel == 'Your home screen app'
                            ? 'Set your home screen app as Default'
                            : 'Set $launcherLabel as Default Home Screen',
                      ),
                    ),
                ],
              )
            else
              OutlinedButton.icon(
                onPressed:
                    !_session.belongsTo(provider.selectedDevice) ||
                        provider.isBusy
                    ? null
                    : _refreshLauncherState,
                icon: const Icon(Icons.refresh, size: 18),
                label: const Text('Detect Installed Home Screen Launchers'),
              ),
            if (_launcherFeedback != null) ...[
              const SizedBox(height: 8),
              Text(
                _launcherFeedback!,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: _launcherFeedbackIsError
                      ? colorScheme.error
                      : AppColors.success,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildWirelessSetupCard(BuildContext context, AppProvider provider) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final device = provider.selectedDevice;
    final isWifi = device?.transport == 'wifi';
    final isUsb = device?.transport == 'usb';

    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  isWifi ? Icons.check_circle : Icons.wifi_outlined,
                  color: isWifi ? AppColors.success : colorScheme.primary,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Wireless Connection (Optional)',
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            if (isWifi) ...[
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: AppColors.success.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(
                    color: AppColors.success.withValues(alpha: 0.4),
                  ),
                ),
                child: Row(
                  children: [
                    const Icon(Icons.wifi, color: AppColors.success, size: 20),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        'Already Connected via Wi-Fi ADB (${device!.ip ?? device.serial})',
                        style: theme.textTheme.titleSmall?.copyWith(
                          color: AppColors.success,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 8),
              Text(
                'You can manage your Peloton without a USB cable. Note: USB-to-Wi-Fi setup may need to be repeated after a tablet reboot.',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
            ] else if (isUsb) ...[
              Text(
                'Switch your current USB session to wireless ADB so you can unplug the USB data cable. Keep the USB cable connected until confirmed. Note: USB-to-Wi-Fi setup may need to be repeated after a tablet reboot.',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                  height: 1.35,
                ),
              ),
              const SizedBox(height: 12),
              OutlinedButton.icon(
                onPressed:
                    _enablingWifi ||
                        provider.isBusy ||
                        !_session.belongsTo(provider.selectedDevice)
                    ? null
                    : _enableWirelessOverUsb,
                icon: _enablingWifi
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.wifi, size: 18),
                label: Text(
                  _enablingWifi
                      ? 'Enabling Wi-Fi ADB…'
                      : 'Enable Wi-Fi ADB over USB',
                ),
              ),
            ] else ...[
              Text(
                'Reconnect your tablet if you would like to enable Wi-Fi ADB. Note: USB-to-Wi-Fi setup may need to be repeated after a tablet reboot.',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
            ],
            if (_wifiFeedback != null) ...[
              const SizedBox(height: 8),
              Text(
                _wifiFeedback!,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: _wifiFeedbackIsError
                      ? colorScheme.error
                      : AppColors.success,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildTailoredNextStepsCard(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final pkgs = _session.knownInstalledPackages
        .map((e) => e.toLowerCase())
        .toSet();
    final installedRecIds = {
      for (final app in _session.queuedApps)
        if (_session.progressByAppName[app.name]?.stage ==
                WizardAppStage.installed &&
            app.recommendationId != null)
          app.recommendationId!,
    };

    final hasBikeStudio =
        installedRecIds.contains(bikeStudioRecommendationId) ||
        pkgs.contains(bikeStudioPackage);
    final hasLawnchair = pkgs.any(
      (p) =>
          p.startsWith('app.lawnchair') ||
          p.startsWith('ch.deletescape.lawnchair'),
    );
    final hasGrupetto =
        installedRecIds.contains('grupetto') ||
        pkgs.contains('com.spop.poverlay');
    final hasSs2k =
        installedRecIds.contains('smartspin2k') ||
        pkgs.contains('com.smartspin2k.app');
    final hasGoogleTts =
        installedRecIds.contains('google-tts') ||
        pkgs.contains('com.google.android.tts');
    final hasAfferFree =
        installedRecIds.contains('afferfree') || pkgs.contains('org.afferfree');

    final items = <(String title, String body)>[
      if (hasBikeStudio)
        (
          'Bike Studio',
          'Open Bike Studio and tap Bike Status to check your setup. Tap Updates to check for new app versions.',
        ),
      if (hasLawnchair)
        (
          'Lawnchair Landscape Rotation',
          'Open Lawnchair Settings → Behavior and enable screen rotation so your home screen displays in landscape.',
        ),
      if (hasGrupetto && !hasSs2k)
        (
          'Grupetto',
          'Open Grupetto from your home screen, or from Device Settings → Apps → Grupetto. Tap Show metrics to see your ride numbers.',
        ),
      if (hasSs2k && !hasGrupetto)
        (
          'SmartSpin2k',
          'To use your Peloton’s power and cadence, go back to Choose Apps and add Grupetto. It sends them to SmartSpin2k.',
        ),
      if (hasSs2k && hasGrupetto)
        (
          'Grupetto & SmartSpin2k Pairing',
          'Open Grupetto (Device Settings → Apps → Grupetto or from your new launcher) and enable Bluetooth FTMS (BLE TX); in the SmartSpin2k Companion app go to Settings → Bluetooth → Saved Power Meter to scan and save Grupetto FTMS, then pair SmartSpin2k in Zwift.',
        ),
      if (hasGoogleTts)
        (
          'Google Text-to-Speech Voice',
          'Open Android Settings → Accessibility / Text-to-speech output, select Google Text-to-speech Engine, and download a voice for SmartSpin2k voice coaching.',
        ),
      if (hasAfferFree)
        (
          'AfferFree First-Run Startup',
          'Open AfferFree once on the tablet so it registers automatic startup on boot.',
        ),
    ];

    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.directions_bike, color: colorScheme.primary),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Next Steps on Your Peloton',
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            if (items.isEmpty)
              Text(
                'Your tablet is ready! You can launch or manage apps anytime from your tablet home screen or OpenPelo Tools → Installed App Manager.',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
              )
            else
              for (final (title, body) in items) ...[
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Padding(
                        padding: EdgeInsets.only(top: 2),
                        child: Icon(
                          Icons.check_circle_outline,
                          size: 18,
                          color: AppColors.primary,
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text.rich(
                          TextSpan(
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: colorScheme.onSurface,
                              height: 1.35,
                            ),
                            children: [
                              TextSpan(
                                text: '$title: ',
                                style: const TextStyle(
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              TextSpan(text: body),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            const Divider(height: 20),
            Wrap(
              spacing: 12,
              runSpacing: 8,
              children: [
                OutlinedButton.icon(
                  onPressed: () => launchUrl(
                    WizardStepInstallFinish.setupBlogUri,
                    mode: LaunchMode.externalApplication,
                  ),
                  icon: const Icon(Icons.article_outlined, size: 18),
                  label: const Text('Full Setup Blog Guide'),
                ),
                OutlinedButton.icon(
                  onPressed: () => launchUrl(
                    WizardStepInstallFinish.tutorialVideoUri,
                    mode: LaunchMode.externalApplication,
                  ),
                  icon: const Icon(Icons.ondemand_video, size: 18),
                  label: const Text('Video Tutorial'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
