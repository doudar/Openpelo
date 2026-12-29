import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/app_model.dart';
import '../models/device_model.dart';
import '../providers/app_provider.dart';
import '../services/app_categories.dart';
import '../theme/app_theme.dart';
import '../widgets/wizard/wizard_step_choose_apps.dart';
import '../widgets/wizard/wizard_step_connect_peloton.dart';
import '../widgets/wizard/wizard_step_install_finish.dart';
import '../widgets/wizard/wizard_step_usb_debugging.dart';
import '../widgets/wizard/wizard_welcome_view.dart';

class GuidedSetupWizardScreen extends StatefulWidget {
  final bool isFirstLaunchFlow;
  final bool? isAndroidOverride;

  const GuidedSetupWizardScreen({
    super.key,
    this.isFirstLaunchFlow = false,
    this.isAndroidOverride,
  });

  @override
  State<GuidedSetupWizardScreen> createState() =>
      _GuidedSetupWizardScreenState();
}

class _GuidedSetupWizardScreenState extends State<GuidedSetupWizardScreen> {
  late bool _showingWelcome;
  int _currentStep = 1; // 1..4
  Map<String, AppModel> _configuredSources = const {};
  final Map<String, WizardDeviceSelectionState> _selectionStateByDevice = {};
  WizardInstallSession? _installSession;

  @override
  void initState() {
    super.initState();
    _showingWelcome = widget.isFirstLaunchFlow;
    final provider = context.read<AppProvider>();
    if (!widget.isFirstLaunchFlow && provider.selectedDevice != null) {
      // Smart re-entry from HomeScreen: jump straight to Step 3 when connected.
      _currentStep = 3;
    }
    unawaited(_loadConfiguredSources(provider));
  }

  Future<void> _loadConfiguredSources(AppProvider provider) async {
    try {
      final loaded = await provider.loadConfiguredCatalogSources();
      if (mounted) {
        setState(() => _configuredSources = loaded);
      }
    } catch (_) {}
  }

  String _deviceScopeKey(DeviceModel? device) =>
      device == null ? '__none__' : (device.identityKey ?? device.serial);

  WizardDeviceSelectionState _selectionStateFor(DeviceModel? device) {
    final key = _deviceScopeKey(device);
    return _selectionStateByDevice.putIfAbsent(
      key,
      () => WizardDeviceSelectionState(key),
    );
  }

  Future<void> _handleExitRequest() async {
    final provider = context.read<AppProvider>();
    final session = _installSession;
    if (_currentStep == 4 && session != null && session.isBatchRunning) {
      final shouldStop =
          await showDialog<bool>(
            context: context,
            builder: (ctx) => AlertDialog(
              title: const Text('Installation in Progress'),
              content: const Text(
                'Stop remaining installs after the current app finishes and return to OpenPelo?',
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(ctx).pop(false),
                  child: const Text('Keep Installing'),
                ),
                FilledButton(
                  onPressed: () => Navigator.of(ctx).pop(true),
                  child: const Text('Stop & Exit'),
                ),
              ],
            ),
          ) ??
          false;
      if (!shouldStop || !mounted) return;
      session.activeCancelToken?.cancel();
    }

    await _exitWizard(provider);
  }

  Future<void> _exitWizard(AppProvider provider) async {
    if (widget.isFirstLaunchFlow || provider.launchWizardOpen) {
      await provider.closeLaunchWizard();
    } else if (mounted && Navigator.of(context).canPop()) {
      Navigator.of(context).pop();
    }
  }

  void _startInstallOrQuickSetup(
    AppProvider provider,
    List<AppModel> selectedApps,
  ) {
    final device = provider.catalogDevice;
    final state = _selectionStateFor(device);
    final preExistingPackages = <String>{
      ...state.cachedInstalledApps.keys,
      ...state.cachedNonSystemPackages,
    };
    final catalogLauncherPkgs = <String>{
      ...defaultCatalogLauncherPackages,
      for (final app in _configuredSources.values)
        if (app.category == 'Launchers' && app.androidPackage != null)
          app.androidPackage!,
      for (final app in state.cachedAvailableApps.values)
        if (app.category == 'Launchers' && app.androidPackage != null)
          app.androidPackage!,
    };
    // Stock launchers must not count as apps the user installed.
    final customLauncherPackages = {
      for (final launcher in state.detectedLaunchers)
        if (isCustomThirdPartyLauncher(
          launcher['package'] ?? '',
          catalogLauncherPackages: catalogLauncherPkgs,
          nonSystemPackages: state.cachedNonSystemPackages,
        ))
          launcher['package']!,
    };

    setState(() {
      _installSession = WizardInstallSession(
        deviceScopeKey: state.deviceScopeKey,
        queuedApps: selectedApps,
        preExistingInstalledPackages: {
          ...preExistingPackages,
          ...customLauncherPackages,
        },
        catalogLauncherPackages: catalogLauncherPkgs,
        initialLaunchers: state.detectedLaunchers,
      );
      _currentStep = 4;
    });
  }

  bool _canTapStep(int step, AppProvider provider) {
    if (_installSession?.isBatchRunning == true) {
      return step == 4;
    }
    if (step == 1 || step == 2) return true;
    if (step == 3) return provider.selectedDevice != null;
    if (step == 4) {
      // Results and retries belong to the tablet they were started on.
      final session = _installSession;
      final device = provider.catalogDevice;
      return session != null &&
          (device == null || session.deviceScopeKey == _deviceScopeKey(device));
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<AppProvider>();
    final colorScheme = Theme.of(context).colorScheme;

    return PopScope(
      canPop:
          !widget.isFirstLaunchFlow &&
          !(_installSession?.isBatchRunning ?? false),
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) {
          unawaited(_handleExitRequest());
        }
      },
      child: Scaffold(
        appBar: AppBar(
          automaticallyImplyLeading: false,
          title: const Text('Guided Peloton Setup'),
          actions: [
            if (!_showingWelcome)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
                child: OutlinedButton.icon(
                  onPressed: _handleExitRequest,
                  style: OutlinedButton.styleFrom(
                    foregroundColor: colorScheme.onPrimary,
                    side: BorderSide(
                      color: colorScheme.onPrimary.withValues(alpha: 0.45),
                    ),
                  ),
                  icon: const Icon(Icons.home_outlined, size: 18),
                  label: const Text('Exit to Main Screen'),
                ),
              ),
          ],
        ),
        body: _showingWelcome
            ? WizardWelcomeView(
                onStartGuidedSetup: () {
                  unawaited(provider.markGuidedWizardSeen());
                  setState(() {
                    _showingWelcome = false;
                    _currentStep = 1;
                  });
                },
                onManageMyself: () {
                  unawaited(provider.closeLaunchWizard());
                },
              )
            : Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _WizardTopStepper(
                    currentStep: _currentStep,
                    canTapStep: (step) => _canTapStep(step, provider),
                    onStepTapped: (step) {
                      if (_canTapStep(step, provider)) {
                        setState(() => _currentStep = step);
                      }
                    },
                  ),
                  Expanded(child: _buildCurrentStepBody(provider)),
                ],
              ),
      ),
    );
  }

  Widget _buildCurrentStepBody(AppProvider provider) {
    switch (_currentStep) {
      case 1:
        return WizardStepUsbDebugging(
          onNext: () => setState(() => _currentStep = 2),
          onSkipToChooseApps: () {
            if (provider.selectedDevice != null) {
              setState(() => _currentStep = 3);
            }
          },
        );
      case 2:
        return WizardStepConnectPeloton(
          isAndroidOverride: widget.isAndroidOverride,
          onBack: () => setState(() => _currentStep = 1),
          onNext: () {
            if (provider.selectedDevice != null) {
              setState(() => _currentStep = 3);
            }
          },
        );
      case 3:
        final state = _selectionStateFor(provider.catalogDevice);
        return WizardStepChooseApps(
          key: ValueKey('choose_apps_${state.deviceScopeKey}'),
          selectionState: state,
          configuredSources: _configuredSources,
          onBack: () => setState(() => _currentStep = 2),
          onInstallOrSkip: (apps) => _startInstallOrQuickSetup(provider, apps),
        );
      case 4:
        final session = _installSession;
        if (session == null) {
          return WizardStepUsbDebugging(
            onNext: () => setState(() => _currentStep = 2),
            onSkipToChooseApps: () => setState(() => _currentStep = 3),
          );
        }
        return WizardStepInstallFinish(
          key: ValueKey(session),
          session: session,
          onBackToChooseApps: () => setState(() => _currentStep = 3),
          onDone: () => unawaited(_exitWizard(provider)),
          onSessionChanged: () {
            if (mounted) setState(() {});
          },
        );
      default:
        return const SizedBox.shrink();
    }
  }
}

class _WizardTopStepper extends StatelessWidget {
  final int currentStep;
  final bool Function(int step) canTapStep;
  final ValueChanged<int> onStepTapped;

  const _WizardTopStepper({
    required this.currentStep,
    required this.canTapStep,
    required this.onStepTapped,
  });

  static const _steps = <(int, String)>[
    (1, 'Enable USB Debugging'),
    (2, 'Connect Peloton'),
    (3, 'Choose Your Apps'),
    (4, 'Install & Quick Setup'),
  ];

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainerLowest,
        border: Border(bottom: BorderSide(color: colorScheme.outlineVariant)),
      ),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 960),
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                for (var i = 0; i < _steps.length; i++) ...[
                  if (i > 0)
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 6),
                      child: Icon(
                        Icons.chevron_right,
                        size: 18,
                        color: colorScheme.outline,
                      ),
                    ),
                  _buildStepChip(context, theme, colorScheme, _steps[i]),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildStepChip(
    BuildContext context,
    ThemeData theme,
    ColorScheme colorScheme,
    (int, String) stepInfo,
  ) {
    final (stepNum, title) = stepInfo;
    final isActive = currentStep == stepNum;
    final isCompleted = currentStep > stepNum;
    final enabled = canTapStep(stepNum);

    final bgColor = isActive
        ? colorScheme.primary
        : isCompleted
        ? AppColors.success.withValues(alpha: 0.14)
        : colorScheme.surfaceContainerLow;
    final fgColor = isActive
        ? colorScheme.onPrimary
        : isCompleted
        ? AppColors.success
        : enabled
        ? colorScheme.onSurface
        : colorScheme.onSurfaceVariant.withValues(alpha: 0.55);

    return Material(
      color: bgColor,
      borderRadius: BorderRadius.circular(20),
      child: InkWell(
        onTap: enabled ? () => onStepTapped(stepNum) : null,
        borderRadius: BorderRadius.circular(20),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (isCompleted)
                Icon(Icons.check_circle, size: 16, color: fgColor)
              else
                Container(
                  width: 20,
                  height: 20,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: isActive
                        ? colorScheme.onPrimary.withValues(alpha: 0.22)
                        : fgColor.withValues(alpha: 0.14),
                  ),
                  child: Text(
                    '$stepNum',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w800,
                      color: fgColor,
                    ),
                  ),
                ),
              const SizedBox(width: 8),
              Text(
                title,
                style: theme.textTheme.labelLarge?.copyWith(
                  color: fgColor,
                  fontWeight: isActive || isCompleted
                      ? FontWeight.w700
                      : FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
