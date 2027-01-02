import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../models/app_model.dart';
import '../theme/app_theme.dart';
import '../providers/app_provider.dart';
import 'app_fit_labels.dart';

class AppListWidget extends StatefulWidget {
  final Future<bool> Function(String) onConfirmReinstall;
  const AppListWidget({super.key, required this.onConfirmReinstall});

  @override
  State<AppListWidget> createState() => _AppListWidgetState();
}

class _AppListWidgetState extends State<AppListWidget> {
  final ScrollController _scrollController = ScrollController();

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  Widget _filter<T extends Object>(
    String label,
    T value,
    Map<T, String> items,
    ValueChanged<T> onChanged,
  ) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final shape = UnderlineInputBorder(
      borderRadius: BorderRadius.circular(10),
      borderSide: BorderSide.none,
    );
    return DropdownButtonFormField<T>(
      key: ValueKey(value),
      initialValue: value,
      isExpanded: true,
      style: theme.textTheme.labelLarge?.copyWith(color: colors.onSurface),
      icon: const Icon(Icons.keyboard_arrow_down_rounded, size: 20),
      borderRadius: BorderRadius.circular(12),
      dropdownColor: colors.surfaceContainerLowest,
      decoration: InputDecoration(
        labelText: label,
        isDense: true,
        filled: true,
        fillColor: colors.surfaceContainer,
        enabledBorder: shape,
        focusedBorder: shape.copyWith(
          borderSide: BorderSide(color: colors.primary, width: 2),
        ),
        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      ),
      items: [
        for (final item in items.entries)
          DropdownMenuItem(
            value: item.key,
            child: Text(item.value, overflow: TextOverflow.ellipsis),
          ),
      ],
      onChanged: (next) {
        if (next == null) return;
        onChanged(next);
        if (_scrollController.hasClients) _scrollController.jumpTo(0);
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Consumer<AppProvider>(
      builder: (context, provider, child) {
        if (provider.availableApps.isEmpty) {
          final message = provider.catalogDevice == null
              ? 'Select a device to check compatible applications.'
              : provider.isCheckingCatalog
              ? 'Checking APK metadata for this device…'
              : provider.catalogStatus ??
                    'No compatible applications are currently available for this device.';
          return Center(
            child: SingleChildScrollView(
              primary: false,
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (provider.isCheckingCatalog)
                      const Padding(
                        padding: EdgeInsets.only(bottom: 12),
                        child: SizedBox(
                          width: 22,
                          height: 22,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        ),
                      )
                    else
                      Icon(
                        provider.catalogDevice == null
                            ? Icons.devices_other_outlined
                            : Icons.find_in_page_outlined,
                        color: colorScheme.onSurfaceVariant,
                      ),
                    const SizedBox(height: 8),
                    Text(
                      message,
                      textAlign: TextAlign.center,
                      style: TextStyle(color: colorScheme.onSurfaceVariant),
                    ),
                    if (provider.catalogDevice != null &&
                        !provider.isCheckingCatalog) ...[
                      const SizedBox(height: 10),
                      TextButton.icon(
                        onPressed: provider.refreshCatalog,
                        icon: const Icon(Icons.refresh, size: 18),
                        label: const Text('Refresh catalog'),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          );
        }

        final apps = provider.visibleApps;
        final basics = provider.missingBasicApps;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 10),
              child: Wrap(
                alignment: WrapAlignment.spaceBetween,
                spacing: 8,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  SizedBox(
                    width: 336,
                    child: Row(
                      children: [
                        Expanded(
                          flex: 4,
                          child: _filter(
                            'Category',
                            provider.selectedAppCategory,
                            {
                              for (final category in provider.appCategories)
                                category: category,
                            },
                            provider.setAppCategory,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          flex: 3,
                          child: _filter(
                            'Status',
                            provider.appStatusFilter,
                            const {
                              AppStatusFilter.all: 'All',
                              AppStatusFilter.installed: 'Installed',
                              AppStatusFilter.uninstalled: 'Uninstalled',
                            },
                            provider.setAppStatusFilter,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (!provider.hasInstalledAppInfo &&
                      !provider.isCheckingCatalog)
                    TextButton.icon(
                      onPressed: provider.isBusy
                          ? null
                          : provider.refreshInstalledApps,
                      icon: const Icon(Icons.refresh, size: 18),
                      label: const Text('App status unavailable. Retry'),
                    )
                  else if (provider.selectedAppCategory == 'Recommended' &&
                      provider.appStatusFilter != AppStatusFilter.installed &&
                      basics.isNotEmpty)
                    Tooltip(
                      message:
                          'Installs ${basics.map((a) => a.name).join(', ')}',
                      child: TextButton.icon(
                        onPressed: provider.canQueueCatalogActions
                            ? () => provider.installBasicApps(
                                widget.onConfirmReinstall,
                              )
                            : null,
                        icon: const Icon(Icons.download_outlined, size: 18),
                        label: Text('Install the basics (${basics.length})'),
                      ),
                    )
                  else if (provider.selectedAppCategory == 'Recommended' &&
                      provider.appStatusFilter != AppStatusFilter.installed &&
                      provider.hasBasicApps)
                    const Padding(
                      padding: EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 8,
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.check_circle,
                            size: 18,
                            color: AppColors.success,
                          ),
                          SizedBox(width: 8),
                          Flexible(child: Text('You have the basics')),
                        ],
                      ),
                    ),
                ],
              ),
            ),
            Divider(height: 1, color: colorScheme.surfaceContainerHighest),
            Expanded(
              child: apps.isEmpty
                  ? SingleChildScrollView(
                      primary: false,
                      padding: const EdgeInsets.all(16),
                      child: provider.isCheckingCatalog
                          ? const Text('Checking installed apps…')
                          : provider.appStatusFilter != AppStatusFilter.all &&
                                !provider.hasInstalledAppInfo
                          ? const Text(
                              'Choose All to browse without installed app status.',
                            )
                          : const Text(
                              'No apps match these filters. Try another category or status.',
                            ),
                    )
                  : Scrollbar(
                      thumbVisibility: true,
                      controller: _scrollController,
                      child: ListView.separated(
                        controller: _scrollController,
                        padding: EdgeInsets.zero,
                        itemCount: apps.length,
                        separatorBuilder: (context, index) => Divider(
                          height: 1,
                          indent: 16,
                          endIndent: 16,
                          color: colorScheme.surfaceContainerHighest,
                        ),
                        itemBuilder: (context, index) {
                          final app = apps[index];
                          return _CatalogRow(
                            key: ValueKey(app.name),
                            app: app,
                            provider: provider,
                            onConfirmReinstall: widget.onConfirmReinstall,
                          );
                        },
                      ),
                    ),
            ),
          ],
        );
      },
    );
  }
}

class _CatalogRow extends StatelessWidget {
  const _CatalogRow({
    super.key,
    required this.app,
    required this.provider,
    required this.onConfirmReinstall,
  });

  final AppModel app;
  final AppProvider provider;
  final Future<bool> Function(String) onConfirmReinstall;

  Future<void> _uninstall(BuildContext context) async {
    final target = provider.catalogDevice;
    // On this device Android presents its own confirmation when the job runs.
    if (!provider.usingLocalDevice) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text('Uninstall ${app.name}?'),
          scrollable: true,
          content: Text(
            'This removes ${app.catalogKey} and its local data from ${target?.displayName}.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Uninstall'),
            ),
          ],
        ),
      );
      if (confirmed != true || provider.catalogDevice != target) return;
    }
    await provider.queueCatalogAction(
      app,
      uninstall: true,
      onConfirmReinstall: onConfirmReinstall,
    );
  }

  String? _version(String? name, int? code) {
    if (name != null && name.trim().isNotEmpty) return name;
    return code == null ? null : 'build $code';
  }

  Widget _appIcon(ColorScheme colors) {
    final icon = switch (app.recommendationId) {
      'grupetto' => Icons.monitor_heart_outlined,
      'afferfree' => Icons.sensors_rounded,
      'moonlight' => Icons.cast_rounded,
      _ => switch (app.category) {
        'Fitness' => Icons.directions_bike_rounded,
        'Launchers' => Icons.grid_view_rounded,
        'Media & streaming' => Icons.play_circle_outline_rounded,
        'App stores' => Icons.storefront_outlined,
        'Files' => Icons.folder_outlined,
        'Browsers' => Icons.language_rounded,
        'Accessibility' => Icons.accessibility_new_rounded,
        _ => Icons.apps_rounded,
      },
    };
    final fitness = app.category == 'Fitness';
    return Tooltip(
      message: app.category,
      child: Container(
        width: 36,
        height: 36,
        decoration: BoxDecoration(
          color: fitness
              ? colors.primary.withValues(alpha: 0.08)
              : colors.surfaceContainer,
          borderRadius: BorderRadius.circular(11),
        ),
        child: Icon(
          icon,
          size: 20,
          color: fitness ? colors.primary : colors.secondary,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final metadata = app.metadata;
    final installed = provider.installedAppFor(app);
    final action = app.installAction(installed);
    final available = _version(metadata?.versionName, metadata?.versionCode);
    final current = _version(installed?.versionName, installed?.versionCode);
    final canQueue = provider.canQueueCatalogApp(app);
    final pending = provider.isCatalogAppPending(app);
    final label = switch (action) {
      CatalogInstallAction.install => 'Install',
      CatalogInstallAction.update => 'Update',
      CatalogInstallAction.reinstall => 'Reinstall',
      CatalogInstallAction.newerInstalled => 'Newer installed',
    };
    final buttonText = Text(
      pending
          ? provider.isCatalogAppActive(app)
                ? 'Working…'
                : 'Queued'
          : label,
    );
    final VoidCallback? install =
        canQueue && action != CatalogInstallAction.newerInstalled
        ? () => provider.queueCatalogAction(
            app,
            uninstall: false,
            onConfirmReinstall: onConfirmReinstall,
          )
        : null;
    final actions = Wrap(
      spacing: 8,
      runSpacing: 4,
      alignment: WrapAlignment.end,
      children: [
        if (provider.canUninstallCatalogApp(app))
          ElevatedButton(
            onPressed: canQueue ? () => _uninstall(context) : null,
            style: ElevatedButton.styleFrom(
              backgroundColor: Colors.transparent,
              foregroundColor: colors.onSurfaceVariant,
              disabledBackgroundColor: Colors.transparent,
              overlayColor: colors.error,
              elevation: 0,
              padding: const EdgeInsets.symmetric(horizontal: 10),
            ),
            child: const Text('Uninstall'),
          ),
        if (action == CatalogInstallAction.update)
          ElevatedButton(
            onPressed: install,
            style: ElevatedButton.styleFrom(minimumSize: const Size(96, 42)),
            child: buttonText,
          )
        else
          OutlinedButton(
            onPressed: install,
            style: OutlinedButton.styleFrom(
              minimumSize: const Size(96, 42),
              backgroundColor: installed == null
                  ? colors.primary.withValues(alpha: 0.08)
                  : colors.surfaceContainer,
              foregroundColor: installed == null
                  ? colors.primary
                  : colors.secondary,
              side: BorderSide.none,
            ),
            child: buttonText,
          ),
      ],
    );
    final detailStyle = theme.textTheme.bodySmall?.copyWith(
      color: colors.onSurfaceVariant,
      height: 1.35,
      letterSpacing: 0.1,
    );
    final showBuilds =
        current == available &&
        installed?.versionCode != null &&
        metadata?.versionCode != null &&
        installed?.versionCode != metadata?.versionCode;
    final versions = [
      if (installed != null)
        current == null
            ? 'Installed'
            : 'Installed $current${showBuilds ? ' (${installed.versionCode})' : ''}',
      if (available != null)
        'Available $available${showBuilds ? ' (${metadata?.versionCode})' : ''}',
    ];
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
          final width = constraints.maxWidth / scale;
          final compact = width < 560;
          final separateVersions = width >= 900;
          final description = Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                app.name,
                style: theme.textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
              if (app.description.isNotEmpty)
                Text(app.description, style: detailStyle),
              AppFitLabels(app: app),
              const SizedBox(height: 3),
              Wrap(
                spacing: 12,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  if (metadata != null)
                    Text(
                      'API ${metadata.minSdk}+ · ${metadata.nativeAbis.isEmpty ? 'Any CPU' : metadata.nativeAbis.join(', ')}',
                      style: detailStyle,
                    ),
                  if (!separateVersions && versions.isNotEmpty)
                    Text(
                      versions.join(' · '),
                      style: theme.textTheme.labelMedium?.copyWith(
                        color: colors.secondary,
                      ),
                    ),
                ],
              ),
            ],
          );
          final details = width < 360
              ? description
              : Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _appIcon(colors),
                    const SizedBox(width: 12),
                    Expanded(child: description),
                  ],
                );
          if (compact) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [details, const SizedBox(height: 6), actions],
            );
          }
          return Row(
            children: [
              Expanded(child: details),
              if (separateVersions) ...[
                const SizedBox(width: 12),
                SizedBox(
                  width: 175 * scale,
                  child: Text(
                    versions.join('\n'),
                    style: theme.textTheme.labelMedium,
                  ),
                ),
              ],
              const SizedBox(width: 12),
              SizedBox(
                width:
                    (separateVersions || installed != null ? 220 : 116) * scale,
                child: actions,
              ),
            ],
          );
        },
      ),
    );
  }
}
