import '../models/app_model.dart';

const bikeStudioPackage = 'io.github.jimbasilio.bikestudio';
const bikeStudioRecommendationId = 'bike-studio';

/// Unified setup-priority order shared by the main screen's `Recommended`
/// filter and Guided Setup Wizard Step 3.
const recommendedAppIds = <String>[
  bikeStudioRecommendationId,
  'smartspin2k',
  'grupetto',
  'afferfree',
  'google-tts',
  'openpelo',
  'aurora-store',
  'firefox',
  'material-files',
  'moonlight',
];

/// What Guided Setup picks for a first-time rider. Peloton tablets are short on
/// memory and storage, so every other recommendation is left for them to add.
/// A SmartSpin2k gives the original Bike the automatic resistance that a Bike+
/// already has.
Set<String> wizardStarterAppIds({required bool isOriginalBike}) => {
  bikeStudioRecommendationId,
  'grupetto',
  if (isOriginalBike) ...{'smartspin2k', 'openpelo', 'material-files'},
};

class WizardCategorySpec {
  final String category;
  final String title;
  final String description;
  final bool isSingleSelect;
  final List<String> recommendationIds;

  const WizardCategorySpec({
    required this.category,
    required this.title,
    required this.description,
    this.isSingleSelect = false,
    required this.recommendationIds,
  });
}

const wizardCategorySpecs = <WizardCategorySpec>[
  WizardCategorySpec(
    category: 'Launchers',
    title: '1. Home Screen Launcher',
    description:
        'Choose one home screen for your bike or keep your current launcher. You can set it as the default after installation.',
    isSingleSelect: true,
    recommendationIds: [bikeStudioRecommendationId],
  ),
  WizardCategorySpec(
    category: 'Fitness',
    title: '2. Fitness & Bike Metrics',
    description:
        'SmartSpin2k companion config/ERG app, Grupetto BLE FTMS metrics/overlay, and AfferFree metrics service.',
    recommendationIds: ['smartspin2k', 'grupetto', 'afferfree'],
  ),
  WizardCategorySpec(
    category: 'Accessibility',
    title: '3. Voice Coaching (Accessibility)',
    description:
        'Recommended optional speech engine enabling spoken voice coaching in the SmartSpin2k companion app.',
    recommendationIds: ['google-tts'],
  ),
  WizardCategorySpec(
    category: 'App stores',
    title: '4. On-Device App Stores',
    description:
        'Update or install apps directly from your tablet later without connecting a computer.',
    recommendationIds: ['openpelo', 'aurora-store'],
  ),
  WizardCategorySpec(
    category: 'Browsers',
    title: '5. Web Browsers',
    description: 'Full web browser for your tablet.',
    recommendationIds: ['firefox'],
  ),
  WizardCategorySpec(
    category: 'Files',
    title: '6. File Managers',
    description: 'Clean open-source Android file manager.',
    recommendationIds: ['material-files'],
  ),
  WizardCategorySpec(
    category: 'Media & streaming',
    title: '7. Media & Desktop Streaming',
    description:
        'Stream Zwift or your desktop from a PC/Mac via Sunshine, or watch video and streaming apps.',
    recommendationIds: ['moonlight'],
  ),
];

/// Returns one available app per recommended family in display order.
/// For a family with multiple compatible variants, prefer its highest priority.
List<AppModel> recommendedApps(Iterable<AppModel> compatibleApps) {
  final bestById = <String, AppModel>{};
  for (final app in compatibleApps) {
    final id = app.recommendationId;
    if (id == null || !recommendedAppIds.contains(id)) continue;
    final current = bestById[id];
    if (current == null ||
        app.recommendationPriority > current.recommendationPriority) {
      bestById[id] = app;
    }
  }
  return [
    for (final id in recommendedAppIds)
      if (bestById.containsKey(id)) bestById[id]!,
  ];
}

/// Splits compatible apps for [category] into winning recommended apps (in
/// [recommendedAppIds] priority order) and non-recommended additional apps,
/// hiding lower-priority fallback variants of an already-compatible
/// [AppModel.recommendationId].
({List<AppModel> recommended, List<AppModel> additional}) wizardCategoryApps(
  Iterable<AppModel> compatibleApps,
  String category,
) {
  final categoryApps = [
    for (final app in compatibleApps)
      if (app.category == category) app,
  ];
  final winners = recommendedApps(categoryApps);
  final additional = [
    for (final app in categoryApps)
      if (app.recommendationId == null ||
          !recommendedAppIds.contains(app.recommendationId))
        app,
  ];
  return (recommended: winners, additional: additional);
}

const defaultCatalogLauncherPackages = <String>{
  bikeStudioPackage,
  'app.lawnchair',
  'ch.deletescape.lawnchair.plah',
  'ch.deletescape.lawnchair.ci',
  'de.mm20.launcher2.release',
  'de.mm20.launcher2',
  'fr.neamar.kiss',
};

/// Classifies whether [packageName] is a custom third-party launcher rather
/// than stock Peloton Home or an Android/Google system fallback activity.
bool isCustomThirdPartyLauncher(
  String packageName, {
  Set<String> catalogLauncherPackages = defaultCatalogLauncherPackages,
  Set<String>? nonSystemPackages,
}) {
  final pkg = packageName.trim();
  if (pkg.isEmpty) return false;
  final lower = pkg.toLowerCase();
  if (lower == 'com.onepeloton' || lower.startsWith('com.onepeloton.')) {
    return false;
  }
  if (lower == 'android' ||
      lower.startsWith('com.android.') ||
      lower.startsWith('com.google.android.setupwizard')) {
    return false;
  }
  if (catalogLauncherPackages.any((c) => c.toLowerCase() == lower) ||
      lower.startsWith('app.lawnchair') ||
      lower.startsWith('ch.deletescape.lawnchair') ||
      lower.startsWith('de.mm20.launcher2') ||
      lower.startsWith('fr.neamar.kiss')) {
    return true;
  }
  if (nonSystemPackages != null &&
      nonSystemPackages.any((p) => p.toLowerCase() == lower)) {
    return true;
  }
  return false;
}

/// Whether the rider already chose a home screen app of their own.
/// [homePackages] have the Home activities the tablet reports.
bool hasCustomLauncher({
  required Set<String> homePackages,
  required Set<String> installedPackages,
  required Set<String> catalogLauncherPackages,
  required Set<String> nonSystemPackages,
}) =>
    homePackages.any(
      (package) => isCustomThirdPartyLauncher(
        package,
        catalogLauncherPackages: catalogLauncherPackages,
        nonSystemPackages: nonSystemPackages,
      ),
    ) ||
    // Only known launchers count here: these also include other apps.
    {...installedPackages, ...nonSystemPackages}.any(
      (package) => isCustomThirdPartyLauncher(
        package,
        catalogLauncherPackages: catalogLauncherPackages,
      ),
    );
