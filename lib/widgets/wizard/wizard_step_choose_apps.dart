import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../models/app_model.dart';
import '../../models/installed_app_model.dart';
import '../../providers/app_provider.dart';
import '../../services/app_categories.dart';
import '../../theme/app_theme.dart';
import '../app_fit_labels.dart';
import 'wizard_device_notice.dart';

/// Holds reload-safe Step 3 selection and cached catalog state for a single
/// device identity (`device.identityKey ?? device.serial`).
class WizardDeviceSelectionState {
  final String deviceScopeKey;
  Map<String, AppModel> cachedAvailableApps = {};
  Map<String, InstalledAppModel> cachedInstalledApps = {};
  Set<String> cachedNonSystemPackages = {};
  Map<String, String> cachedCatalogUnavailable = {};
  bool cachedHasInstalledAppInfo = false;

  bool launcherCheckDone = false;
  bool launcherCheckInFlight = false;
  bool isOriginalBike = false;
  bool hasExistingCustomLauncher = false;
  List<Map<String, String>> detectedLaunchers = [];

  bool initialPreselectionApplied = false;
  bool userModifiedSelections = false;

  /// Non-Launcher categories keyed by `app.catalogKey` -> `app.name`
  /// so shared-package siblings (e.g. QZ or Stremio builds) are mutually exclusive.
  final Map<String, String> selectedAppNameByCatalogKey = {};

  /// Single-select `Launchers` choice (`null` = None / Keep current launcher).
  String? selectedLauncherAppName;

  /// Categories whose "Show all [Category] apps" list is expanded.
  final Set<String> expandedCategories = {};

  WizardDeviceSelectionState(this.deviceScopeKey);

  List<AppModel> orderedSelectedApps() {
    final result = <AppModel>[];
    for (final spec in wizardCategorySpecs) {
      if (spec.isSingleSelect) {
        final name = selectedLauncherAppName;
        if (name != null) {
          final app = cachedAvailableApps[name];
          if (app != null) result.add(app);
        }
      } else {
        final (:recommended, :additional) = wizardCategoryApps(
          cachedAvailableApps.values,
          spec.category,
        );
        for (final app in [...recommended, ...additional]) {
          if (selectedAppNameByCatalogKey[app.catalogKey] == app.name) {
            result.add(app);
          }
        }
      }
    }
    return result;
  }
}

class WizardStepChooseApps extends StatefulWidget {
  final WizardDeviceSelectionState selectionState;
  final Map<String, AppModel> configuredSources;
  final VoidCallback onBack;
  final void Function(List<AppModel> selectedApps) onInstallOrSkip;

  const WizardStepChooseApps({
    super.key,
    required this.selectionState,
    required this.configuredSources,
    required this.onBack,
    required this.onInstallOrSkip,
  });

  @override
  State<WizardStepChooseApps> createState() => _WizardStepChooseAppsState();
}

class _WizardStepChooseAppsState extends State<WizardStepChooseApps> {
  WizardDeviceSelectionState get _state => widget.selectionState;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _syncWithProvider();
    });
  }

  @override
  void didUpdateWidget(covariant WizardStepChooseApps oldWidget) {
    super.didUpdateWidget(oldWidget);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _syncWithProvider();
    });
  }

  Set<String> _catalogLauncherPackages(Iterable<AppModel> available) {
    return {
      ...defaultCatalogLauncherPackages,
      for (final app in widget.configuredSources.values)
        if (app.category == 'Launchers' && app.androidPackage != null)
          app.androidPackage!,
      for (final app in available)
        if (app.category == 'Launchers' && app.androidPackage != null)
          app.androidPackage!,
    };
  }

  bool _computeHasCustomLauncher(
    WizardDeviceSelectionState state,
    Set<String> catalogLauncherPkgs,
  ) {
    // 1. Check actual HOME activities returned by getInstalledLaunchers().
    for (final launcher in state.detectedLaunchers) {
      final pkg = launcher['package'] ?? '';
      if (isCustomThirdPartyLauncher(
        pkg,
        catalogLauncherPackages: catalogLauncherPkgs,
        nonSystemPackages: state.cachedNonSystemPackages,
      )) {
        return true;
      }
    }
    // 2. Fallback: check installed packages strictly against known launcher packages
    // (never pass nonSystemPackages here, since nonSystemPackages includes non-launchers like Grupetto).
    for (final pkg in {
      ...state.cachedInstalledApps.keys,
      ...state.cachedNonSystemPackages,
    }) {
      if (isCustomThirdPartyLauncher(
        pkg,
        catalogLauncherPackages: catalogLauncherPkgs,
      )) {
        return true;
      }
    }
    return false;
  }

  Future<void> _ensureLauncherCheck(AppProvider provider) async {
    final state = _state;
    if (state.launcherCheckDone || state.launcherCheckInFlight) return;
    if (provider.selectedDevice == null) return;
    if (provider.isCheckingCatalog || provider.isBusy) return;

    state.launcherCheckInFlight = true;
    try {
      final isOriginalBike = await provider.isOriginalPelotonBike();
      if (!mounted || !identical(state, _state)) return;
      state.isOriginalBike = isOriginalBike;
      final launchers = await provider.getInstalledLaunchers();
      if (!mounted || !identical(state, _state)) return;
      state.detectedLaunchers = launchers;
      state.launcherCheckDone = true;
      _reconcileSnapshotAndPreselect(provider);
      setState(() {});
    } catch (_) {
      if (!mounted || !identical(state, _state)) return;
      state.launcherCheckDone = true;
      _reconcileSnapshotAndPreselect(provider);
      setState(() {});
    } finally {
      state.launcherCheckInFlight = false;
    }
  }

  void _syncWithProvider() {
    if (!mounted) return;
    final provider = context.read<AppProvider>();
    _reconcileSnapshotAndPreselect(provider);
    if (!_state.launcherCheckDone &&
        !_state.launcherCheckInFlight &&
        provider.availableApps.isNotEmpty &&
        !provider.isCheckingCatalog &&
        !provider.isBusy) {
      unawaited(_ensureLauncherCheck(provider));
    }
  }

  void _reconcileSnapshotAndPreselect(AppProvider provider) {
    final state = _state;

    if (provider.catalogUnavailable.isNotEmpty || !provider.isCheckingCatalog) {
      if (provider.availableApps.isNotEmpty ||
          state.cachedAvailableApps.isEmpty) {
        state.cachedCatalogUnavailable = Map.of(provider.catalogUnavailable);
      }
    }

    if (provider.availableApps.isNotEmpty) {
      state.cachedAvailableApps = Map.of(provider.availableApps);
      state.cachedHasInstalledAppInfo = provider.hasInstalledAppInfo;

      if (provider.hasInstalledAppInfo) {
        state.cachedInstalledApps = {
          for (final app in provider.availableApps.values)
            if (provider.installedAppFor(app) != null)
              app.catalogKey: provider.installedAppFor(app)!,
        };
        state.cachedNonSystemPackages = Set.of(provider.nonSystemPackages);
      }

      final launcherPkgs = _catalogLauncherPackages(
        state.cachedAvailableApps.values,
      );
      state.hasExistingCustomLauncher = _computeHasCustomLauncher(
        state,
        launcherPkgs,
      );

      // Re-match any existing user selections cleanly after a reload.
      final keysToRemove = <String>[];
      state.selectedAppNameByCatalogKey.forEach((catalogKey, appName) {
        final app = state.cachedAvailableApps[appName];
        if (app == null) {
          keysToRemove.add(catalogKey);
          return;
        }
        if (state.cachedHasInstalledAppInfo) {
          final action = app.installAction(
            state.cachedInstalledApps[app.catalogKey],
          );
          if (action == CatalogInstallAction.reinstall ||
              action == CatalogInstallAction.newerInstalled) {
            keysToRemove.add(catalogKey);
          }
        }
      });
      for (final key in keysToRemove) {
        state.selectedAppNameByCatalogKey.remove(key);
      }

      final launcherName = state.selectedLauncherAppName;
      if (launcherName != null) {
        final launcherApp = state.cachedAvailableApps[launcherName];
        if (launcherApp == null) {
          state.selectedLauncherAppName = null;
        } else if (state.cachedHasInstalledAppInfo) {
          final action = launcherApp.installAction(
            state.cachedInstalledApps[launcherApp.catalogKey],
          );
          if (action == CatalogInstallAction.reinstall ||
              action == CatalogInstallAction.newerInstalled) {
            state.selectedLauncherAppName = null;
          }
        }
      }

      // Strict initial pre-selection gate: runs at most once per device, and
      // ONLY when availableApps is non-empty, hasInstalledAppInfo is true, and
      // the launcher check has completed.
      if (!state.initialPreselectionApplied &&
          provider.hasInstalledAppInfo &&
          state.launcherCheckDone) {
        state.initialPreselectionApplied = true;
        if (!state.userModifiedSelections &&
            provider.catalogDevice?.isPeloton == true) {
          final starterIds = wizardStarterAppIds(
            isOriginalBike: state.isOriginalBike,
          );
          for (final spec in wizardCategorySpecs) {
            final (:recommended, additional: _) = wizardCategoryApps(
              state.cachedAvailableApps.values,
              spec.category,
            );
            if (spec.isSingleSelect) {
              // Every tablet has a Home app, so an empty list means the check
              // failed and a custom launcher could have been missed.
              if (!state.hasExistingCustomLauncher &&
                  state.detectedLaunchers.isNotEmpty &&
                  recommended.isNotEmpty) {
                final launcher = recommended.first;
                final installed =
                    state.cachedInstalledApps[launcher.catalogKey];
                if (launcher.installAction(installed) ==
                    CatalogInstallAction.install) {
                  state.selectedLauncherAppName = launcher.name;
                } else {
                  state.selectedLauncherAppName = null;
                }
              } else {
                state.selectedLauncherAppName = null;
              }
            } else {
              for (final app in recommended) {
                if (!starterIds.contains(app.recommendationId)) continue;
                final installed = state.cachedInstalledApps[app.catalogKey];
                if (app.installAction(installed) ==
                    CatalogInstallAction.install) {
                  state.selectedAppNameByCatalogKey[app.catalogKey] = app.name;
                }
              }
            }
          }
        }
      }
    }
  }

  List<(String appName, String reason)> _unavailableRecommendedForCategory(
    WizardCategorySpec spec,
    Map<String, AppModel> available,
    Map<String, String> unavailable,
  ) {
    final notices = <(String, String)>[];
    for (final recId in spec.recommendationIds) {
      final hasCompatibleVariant = available.values.any(
        (app) => app.recommendationId == recId,
      );
      if (hasCompatibleVariant) continue;
      for (final source in widget.configuredSources.values) {
        if (source.recommendationId == recId &&
            unavailable.containsKey(source.name)) {
          notices.add((source.name, unavailable[source.name]!));
          break;
        }
      }
    }
    return notices;
  }

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<AppProvider>();
    _reconcileSnapshotAndPreselect(provider);
    if (!_state.launcherCheckDone &&
        !_state.launcherCheckInFlight &&
        provider.availableApps.isNotEmpty &&
        !provider.isCheckingCatalog &&
        !provider.isBusy) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_ensureLauncherCheck(provider));
      });
    }

    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final target = provider.catalogDevice;

    if (target == null) {
      return _buildRecoveryView(
        context,
        icon: Icons.usb_off,
        title: 'Tablet Disconnected',
        message:
            'Connect and authorize your Peloton tablet to review compatible apps.',
        primaryLabel: 'Back to Connect Peloton',
        onPrimary: widget.onBack,
      );
    }

    if (target.apiLevel == null) {
      return _buildRecoveryView(
        context,
        icon: Icons.perm_device_information,
        title: 'Could Not Read Android Version',
        message:
            'OpenPelo could not read the Android API level from ${target.displayName}. Unlock the tablet and click Reconnect / Refresh.',
        primaryLabel: 'Reconnect / Refresh',
        onPrimary: provider.isBusy ? null : () => provider.refresh(),
        secondaryLabel: 'Back',
        onSecondary: widget.onBack,
      );
    }

    final hasCachedApps = _state.cachedAvailableApps.isNotEmpty;
    final isInitialLoading =
        (!hasCachedApps && provider.isCheckingCatalog) ||
        // Wait for the first installed-app check, or an early click would
        // cancel the recommended pre-selection.
        (hasCachedApps &&
            provider.isCheckingCatalog &&
            !provider.hasInstalledAppInfo &&
            !_state.initialPreselectionApplied &&
            !_state.userModifiedSelections) ||
        (hasCachedApps &&
            provider.hasInstalledAppInfo &&
            !_state.launcherCheckDone &&
            !_state.initialPreselectionApplied);

    if (isInitialLoading) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const CircularProgressIndicator(),
              const SizedBox(height: 16),
              Text(
                'Checking compatible apps and installed packages…',
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 6),
              Text(
                'Verifying APK architectures against ${target.displayName} (Android API ${target.apiLevel}).',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
                textAlign: TextAlign.center,
              ),
            ],
          ),
        ),
      );
    }

    if (!hasCachedApps) {
      return _buildRecoveryView(
        context,
        icon: Icons.cloud_off,
        title: 'Compatible Catalog Unavailable',
        message:
            provider.catalogStatus ??
            'No compatible applications could be verified right now. Check your internet connection and retry.',
        primaryLabel: 'Retry',
        onPrimary: provider.isBusy ? null : () => provider.refreshCatalog(),
        secondaryLabel: 'Skip to Quick Setup',
        onSecondary: () => widget.onInstallOrSkip(const []),
      );
    }

    final appsMap = _state.cachedAvailableApps;
    final isReloadingInBackground = provider.isCheckingCatalog && hasCachedApps;
    final catalogRefreshFailed =
        provider.availableApps.isEmpty && !provider.isCheckingCatalog;
    final effectiveHasInstalledInfo =
        isReloadingInBackground || catalogRefreshFailed
        ? _state.cachedHasInstalledAppInfo
        : provider.hasInstalledAppInfo;
    final selectedApps = _state.orderedSelectedApps();
    final disableInstallButton = provider.isBusy || provider.isCheckingCatalog;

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
                    if (!target.isPeloton) ...[
                      WizardDeviceNotice(device: target),
                      const SizedBox(height: 16),
                    ],
                    Wrap(
                      spacing: 12,
                      runSpacing: 8,
                      alignment: WrapAlignment.spaceBetween,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Step 3: Choose Your Apps',
                              style: theme.textTheme.titleLarge?.copyWith(
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              target.isPeloton
                                  ? selectedApps.any(
                                          (app) => wizardStarterAppIds(
                                            isOriginalBike:
                                                _state.isOriginalBike,
                                          ).contains(app.recommendationId),
                                        )
                                        ? 'The basics are selected. Your Peloton has limited space, so add only what you will use. Unchecking never uninstalls existing apps.'
                                        : 'Your Peloton has limited space, so add only what you will use. Unchecking never uninstalls existing apps.'
                                  : 'Nothing is pre-selected for ${target.name ?? target.serial}. Unchecking never uninstalls existing apps.',
                              style: theme.textTheme.bodyMedium?.copyWith(
                                color: colorScheme.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                        if (isReloadingInBackground)
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              ),
                              const SizedBox(width: 8),
                              Text(
                                'Refreshing…',
                                style: theme.textTheme.labelMedium?.copyWith(
                                  color: colorScheme.onSurfaceVariant,
                                ),
                              ),
                            ],
                          ),
                      ],
                    ),
                    const SizedBox(height: 14),

                    if ((catalogRefreshFailed || !effectiveHasInstalledInfo) &&
                        !provider.isCheckingCatalog) ...[
                      Container(
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: colorScheme.tertiaryContainer.withValues(
                            alpha: 0.75,
                          ),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                            color: AppColors.warning.withValues(alpha: 0.55),
                          ),
                        ),
                        child: Wrap(
                          spacing: 12,
                          runSpacing: 8,
                          alignment: WrapAlignment.spaceBetween,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Icon(
                                  Icons.warning_amber_rounded,
                                  color: AppColors.warning,
                                ),
                                const SizedBox(width: 10),
                                Flexible(
                                  child: ConstrainedBox(
                                    constraints: const BoxConstraints(
                                      maxWidth: 620,
                                    ),
                                    child: Text(
                                      catalogRefreshFailed
                                          ? 'Could not refresh the app catalog. Check your internet connection and retry.'
                                          : "Could not read installed apps from tablet. Automatic pre-selection was skipped so existing apps aren't reinstalled.",
                                      style: theme.textTheme.bodyMedium
                                          ?.copyWith(
                                            color:
                                                colorScheme.onTertiaryContainer,
                                            fontWeight: FontWeight.w600,
                                          ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            OutlinedButton.icon(
                              onPressed: provider.isBusy
                                  ? null
                                  : catalogRefreshFailed
                                  ? provider.refreshCatalog
                                  : () async {
                                      await provider.refreshInstalledApps();
                                      if (mounted) {
                                        await _ensureLauncherCheck(provider);
                                        setState(() {});
                                      }
                                    },
                              icon: const Icon(Icons.refresh, size: 18),
                              label: Text(
                                catalogRefreshFailed
                                    ? 'Retry Catalog Check'
                                    : 'Retry Installed App Check',
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 14),
                    ],

                    for (final spec in wizardCategorySpecs) ...[
                      _buildCategoryCard(
                        context,
                        provider: provider,
                        spec: spec,
                        appsMap: appsMap,
                        hasInstalledInfo: effectiveHasInstalledInfo,
                      ),
                      const SizedBox(height: 14),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),

        // Sticky Summary Bar
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
          decoration: BoxDecoration(
            color: colorScheme.surfaceContainerLowest,
            border: Border(top: BorderSide(color: colorScheme.outlineVariant)),
          ),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 960),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (selectedApps.isNotEmpty) ...[
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        children: [
                          for (final app in selectedApps) ...[
                            Padding(
                              padding: const EdgeInsets.only(right: 6),
                              child: Chip(
                                visualDensity: VisualDensity.compact,
                                label: Text(
                                  app.name,
                                  style: const TextStyle(fontSize: 12),
                                ),
                                onDeleted: () {
                                  setState(() {
                                    _state.userModifiedSelections = true;
                                    if (app.category == 'Launchers') {
                                      _state.selectedLauncherAppName = null;
                                    } else {
                                      _state.selectedAppNameByCatalogKey.remove(
                                        app.catalogKey,
                                      );
                                    }
                                  });
                                },
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                    const SizedBox(height: 8),
                  ],
                  Wrap(
                    spacing: 12,
                    runSpacing: 10,
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          OutlinedButton.icon(
                            onPressed: widget.onBack,
                            icon: const Icon(Icons.arrow_back, size: 18),
                            label: const Text('Back'),
                          ),
                          const SizedBox(width: 14),
                          Flexible(
                            child: Text(
                              selectedApps.isEmpty
                                  ? '0 apps selected'
                                  : '${selectedApps.length} app${selectedApps.length == 1 ? '' : 's'} selected',
                              style: theme.textTheme.titleSmall?.copyWith(
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        ],
                      ),
                      if (selectedApps.isEmpty)
                        FilledButton.icon(
                          onPressed: provider.isBusy
                              ? null
                              : () => widget.onInstallOrSkip(const []),
                          icon: const Icon(Icons.arrow_forward, size: 18),
                          label: const Text('Skip to Quick Setup'),
                        )
                      else
                        FilledButton.icon(
                          onPressed: disableInstallButton
                              ? null
                              : () => widget.onInstallOrSkip(selectedApps),
                          icon: const Icon(Icons.download, size: 18),
                          label: Text(
                            'Install Selected Apps (${selectedApps.length})',
                          ),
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

  Widget _buildCategoryCard(
    BuildContext context, {
    required AppProvider provider,
    required WizardCategorySpec spec,
    required Map<String, AppModel> appsMap,
    required bool hasInstalledInfo,
  }) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final (:recommended, :additional) = wizardCategoryApps(
      appsMap.values,
      spec.category,
    );
    final unavailableNotices = _unavailableRecommendedForCategory(
      spec,
      appsMap,
      _state.cachedCatalogUnavailable,
    );

    if (recommended.isEmpty &&
        additional.isEmpty &&
        unavailableNotices.isEmpty) {
      return const SizedBox.shrink();
    }

    final isExpanded = _state.expandedCategories.contains(spec.category);
    bool isSelected(AppModel app) => spec.isSingleSelect
        ? _state.selectedLauncherAppName == app.name
        : _state.selectedAppNameByCatalogKey[app.catalogKey] == app.name;

    final visibleAdditional = isExpanded
        ? additional
        : additional.where(isSelected).toList();
    final hiddenAdditionalCount = additional.length - visibleAdditional.length;
    final totalCategoryCount = recommended.length + additional.length;

    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              spec.title,
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              spec.description,
              style: theme.textTheme.bodySmall?.copyWith(
                color: colorScheme.onSurfaceVariant,
              ),
            ),
            for (final (appName, reason) in unavailableNotices) ...[
              const SizedBox(height: 10),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 8,
                ),
                decoration: BoxDecoration(
                  color: colorScheme.errorContainer.withValues(alpha: 0.55),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(
                    color: colorScheme.error.withValues(alpha: 0.35),
                  ),
                ),
                child: Wrap(
                  spacing: 10,
                  runSpacing: 6,
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.info_outline,
                          size: 16,
                          color: colorScheme.error,
                        ),
                        const SizedBox(width: 8),
                        Flexible(
                          child: Text(
                            '$appName is temporarily unavailable ($reason)',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: colorScheme.onErrorContainer,
                            ),
                          ),
                        ),
                      ],
                    ),
                    TextButton(
                      onPressed: provider.isBusy || provider.isCheckingCatalog
                          ? null
                          : provider.refreshCatalog,
                      child: const Text('Refresh'),
                    ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 10),
            if (spec.isSingleSelect) ...[
              _LauncherNoneOptionTile(
                selected: _state.selectedLauncherAppName == null,
                hasExistingCustomLauncher: _state.hasExistingCustomLauncher,
                launcherCheckFailed:
                    _state.launcherCheckDone &&
                    _state.detectedLaunchers.isEmpty,
                onTap: () {
                  setState(() {
                    _state.userModifiedSelections = true;
                    _state.selectedLauncherAppName = null;
                  });
                },
              ),
              const Divider(height: 1),
            ],
            for (final app in [...recommended, ...visibleAdditional]) ...[
              _WizardAppSelectionRow(
                key: ValueKey('wizard_app_${app.name}'),
                app: app,
                isSingleSelect: spec.isSingleSelect,
                isRecommended:
                    app.recommendationId != null &&
                    recommendedAppIds.contains(app.recommendationId),
                installed: hasInstalledInfo
                    ? _state.cachedInstalledApps[app.catalogKey]
                    : null,
                selected: isSelected(app),
                onToggle: (checked) {
                  setState(() {
                    _state.userModifiedSelections = true;
                    if (spec.isSingleSelect) {
                      _state.selectedLauncherAppName = checked
                          ? app.name
                          : null;
                    } else {
                      if (checked) {
                        _state.selectedAppNameByCatalogKey[app.catalogKey] =
                            app.name;
                      } else if (_state.selectedAppNameByCatalogKey[app
                              .catalogKey] ==
                          app.name) {
                        _state.selectedAppNameByCatalogKey.remove(
                          app.catalogKey,
                        );
                      }
                    }
                  });
                },
              ),
              const Divider(height: 1),
            ],
            if (additional.isNotEmpty) ...[
              const SizedBox(height: 6),
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  onPressed: () {
                    setState(() {
                      if (isExpanded) {
                        _state.expandedCategories.remove(spec.category);
                      } else {
                        _state.expandedCategories.add(spec.category);
                      }
                    });
                  },
                  icon: Icon(
                    isExpanded ? Icons.expand_less : Icons.expand_more,
                    size: 18,
                  ),
                  label: Text(
                    isExpanded
                        ? 'Show fewer ${spec.category} apps'
                        : 'Show all ${spec.category} apps ($totalCategoryCount${hiddenAdditionalCount > 0 ? ' · +$hiddenAdditionalCount more' : ''})',
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildRecoveryView(
    BuildContext context, {
    required IconData icon,
    required String title,
    required String message,
    required String primaryLabel,
    required VoidCallback? onPrimary,
    String? secondaryLabel,
    VoidCallback? onSecondary,
  }) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 520),
          child: Card(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(icon, size: 42, color: colorScheme.primary),
                  const SizedBox(height: 12),
                  Text(
                    title,
                    style: theme.textTheme.titleLarge?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 8),
                  Text(
                    message,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: colorScheme.onSurfaceVariant,
                    ),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 18),
                  Wrap(
                    spacing: 12,
                    runSpacing: 8,
                    alignment: WrapAlignment.center,
                    children: [
                      if (secondaryLabel != null && onSecondary != null)
                        OutlinedButton(
                          onPressed: onSecondary,
                          child: Text(secondaryLabel),
                        ),
                      FilledButton(
                        onPressed: onPrimary,
                        child: Text(primaryLabel),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _LauncherNoneOptionTile extends StatelessWidget {
  final bool selected;
  final bool hasExistingCustomLauncher;
  final bool launcherCheckFailed;
  final VoidCallback onTap;

  const _LauncherNoneOptionTile({
    required this.selected,
    required this.hasExistingCustomLauncher,
    required this.launcherCheckFailed,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Semantics(
      inMutuallyExclusiveGroup: true,
      selected: selected,
      button: true,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(8),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
          child: Row(
            children: [
              Icon(
                selected
                    ? Icons.radio_button_checked
                    : Icons.radio_button_unchecked,
                color: selected
                    ? colorScheme.primary
                    : colorScheme.onSurfaceVariant,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'None / Keep current launcher',
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    Text(
                      hasExistingCustomLauncher
                          ? 'A custom third-party launcher is already installed on your tablet.'
                          : launcherCheckFailed
                          ? 'OpenPelo could not check your current launcher, so none is pre-selected.'
                          : 'Do not install a new home screen launcher right now.',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _WizardAppSelectionRow extends StatelessWidget {
  final AppModel app;
  final bool isSingleSelect;
  final bool isRecommended;
  final InstalledAppModel? installed;
  final bool selected;
  final ValueChanged<bool> onToggle;

  const _WizardAppSelectionRow({
    super.key,
    required this.app,
    required this.isSingleSelect,
    required this.isRecommended,
    required this.installed,
    required this.selected,
    required this.onToggle,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final action = app.installAction(installed);
    final isAlreadyUpToDate =
        action == CatalogInstallAction.reinstall ||
        action == CatalogInstallAction.newerInstalled;
    final isUpdate = action == CatalogInstallAction.update;

    Widget leadingControl;
    if (isAlreadyUpToDate) {
      leadingControl = const Padding(
        padding: EdgeInsets.symmetric(horizontal: 10),
        child: Icon(Icons.check_circle, color: AppColors.success, size: 22),
      );
    } else if (isSingleSelect) {
      leadingControl = Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10),
        child: Icon(
          selected ? Icons.radio_button_checked : Icons.radio_button_unchecked,
          color: selected ? colorScheme.primary : colorScheme.onSurfaceVariant,
        ),
      );
    } else {
      leadingControl = Checkbox(
        value: selected,
        onChanged: (val) => onToggle(val ?? false),
      );
    }

    return Semantics(
      inMutuallyExclusiveGroup: isSingleSelect,
      selected: selected,
      enabled: !isAlreadyUpToDate,
      child: InkWell(
        onTap: isAlreadyUpToDate
            ? null
            : () => onToggle(isSingleSelect ? true : !selected),
        borderRadius: BorderRadius.circular(8),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 10),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              leadingControl,
              const SizedBox(width: 4),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      spacing: 8,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          app.name,
                          style: theme.textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.w700,
                            color: isAlreadyUpToDate
                                ? colorScheme.onSurfaceVariant
                                : colorScheme.onSurface,
                          ),
                        ),
                        if (isAlreadyUpToDate)
                          const _StatusBadge(
                            label: 'Installed',
                            color: AppColors.success,
                          )
                        else if (isUpdate)
                          const _StatusBadge(
                            label: 'Update available',
                            color: AppColors.warning,
                          )
                        else if (isRecommended)
                          _StatusBadge(
                            label: 'Recommended',
                            color: colorScheme.primary,
                          ),
                      ],
                    ),
                    if (app.description.isNotEmpty) ...[
                      const SizedBox(height: 3),
                      Text(
                        app.description,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colorScheme.onSurfaceVariant,
                          height: 1.3,
                        ),
                      ),
                    ],
                    AppFitLabels(app: app),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _StatusBadge extends StatelessWidget {
  final String label;
  final Color color;

  const _StatusBadge({required this.label, required this.color});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: color.withValues(alpha: 0.35)),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w700,
          color: color,
        ),
      ),
    );
  }
}
