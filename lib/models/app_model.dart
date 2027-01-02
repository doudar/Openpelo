import 'apk_metadata.dart';
import 'installed_app_model.dart';

enum CatalogInstallAction { install, update, reinstall, newerInstalled }

/// A release URL and its matching checksum must travel together.
class CatalogDownload {
  final String url;
  final String? sha256;

  const CatalogDownload(this.url, {this.sha256});

  Map<String, dynamic> toJson() => {'url': url, 'sha256': sha256};
}

class AppModel {
  final String name;
  final String description;
  final String url;
  final String? assetName;
  final String? assetPattern;
  final String? packageId;
  final String? sha256;

  /// Configuration APKs keyed by the split name in their Android manifest.
  final Map<String, CatalogDownload> splits;
  final String category;

  /// What else the rider must have, such as "a computer too".
  final String? needs;

  /// Equipment the app's maker or a tester says it works on.
  final List<String> worksOn;

  /// Equipment the app is meant for, but nobody has confirmed yet.
  final List<String> unconfirmedOn;
  final String? variantGroup;
  final String? recommendationId;
  final int recommendationPriority;
  final ApkMetadata? metadata;
  final String? resolvedDownloadUrl;

  String? get androidPackage => packageId ?? metadata?.packageId;

  /// Riding and streaming apps are the ones people expect to run on the tablet
  /// and then find they need a computer for, so only those say it either way.
  String? get needsLabel {
    if (needs != null) return 'Needs $needs';
    return category == 'Fitness' || category == 'Media & streaming'
        ? 'No computer needed'
        : null;
  }

  String? get worksOnLabel {
    final parts = [
      if (worksOn.isNotEmpty) 'Works on ${_joined(worksOn, 'and')}',
      if (unconfirmedOn.isNotEmpty)
        'Not confirmed on ${_joined(unconfirmedOn, 'or')}',
    ];
    return parts.isEmpty ? null : parts.join('. ');
  }

  static String _joined(List<String> items, String word) => items.length < 2
      ? items.join()
      : '${items.sublist(0, items.length - 1).join(', ')} $word ${items.last}';

  /// Variants of the same Android package share one installation and queue slot.
  String get catalogKey => androidPackage ?? name;

  CatalogInstallAction installAction(InstalledAppModel? installed) {
    if (installed == null) return CatalogInstallAction.install;
    final current = installed.versionCode;
    final available = metadata?.versionCode;
    // Android orders releases by version code. Display names can be reused.
    if (current != null && available != null) {
      if (current > available) return CatalogInstallAction.newerInstalled;
      if (current == available) return CatalogInstallAction.reinstall;
    } else if (installed.versionName?.isNotEmpty == true &&
        installed.versionName == metadata?.versionName) {
      return CatalogInstallAction.reinstall;
    }
    return CatalogInstallAction.update;
  }

  AppModel({
    required this.name,
    required this.description,
    required this.url,
    this.assetName,
    this.assetPattern,
    this.packageId,
    this.sha256,
    this.splits = const {},
    this.category = 'Other',
    this.needs,
    this.worksOn = const [],
    this.unconfirmedOn = const [],
    this.variantGroup,
    this.recommendationId,
    this.recommendationPriority = 0,
    this.metadata,
    this.resolvedDownloadUrl,
  });

  /// Only pre-verified, pinned configuration sets can use multi-APK installs.
  void validateSplitSources() {
    if (splits.isEmpty) return;
    if (packageId == null ||
        packageId!.isEmpty ||
        splits.keys.any(
          (name) => !RegExp(r'^config\.[a-zA-Z0-9_]+$').hasMatch(name),
        )) {
      throw const FormatException(
        'Invalid package or configuration split name',
      );
    }
    for (final part in [
      CatalogDownload(url, sha256: sha256),
      ...splits.values,
    ]) {
      final uri = Uri.parse(part.url);
      if (uri.scheme != 'https' ||
          uri.host.isEmpty ||
          !RegExp(r'^[0-9a-f]{64}$').hasMatch(part.sha256 ?? '')) {
        throw const FormatException(
          'Every APK in a split install needs HTTPS and a SHA-256 pin',
        );
      }
    }
  }

  /// Android reports supported ABIs in preference order. Install just the
  /// first matching native split, along with all the shared resources.
  Map<String, CatalogDownload> splitsForDevice(List<String> supportedAbis) {
    if (splits.isEmpty) return const {};
    validateSplitSources();
    final abis = metadata?.nativeAbis;
    if (abis == null) throw StateError('Split APKs have not been probed');
    final selected = Map.of(splits);
    if (abis.isNotEmpty) {
      final preferred = supportedAbis.firstWhere(abis.contains);
      for (final abi in abis) {
        if (abi != preferred) selected.remove(ApkMetadata.abiSplitName(abi));
      }
    }
    return selected;
  }

  String? packageMismatch(ApkMetadata metadata) {
    if (packageId == null || packageId == metadata.packageId) return null;
    final actual = metadata.packageId ?? 'no package ID';
    return 'Expected $packageId but the APK reports $actual.';
  }

  AppModel withProbe(
    ApkMetadata metadata,
    String downloadUrl, {
    String? releaseSha256,
  }) => AppModel(
    name: name,
    description: description,
    url: url,
    assetName: assetName,
    assetPattern: assetPattern,
    packageId: packageId ?? metadata.packageId,
    sha256: sha256 ?? releaseSha256,
    splits: splits,
    category: category,
    needs: needs,
    worksOn: worksOn,
    unconfirmedOn: unconfirmedOn,
    variantGroup: variantGroup,
    recommendationId: recommendationId,
    recommendationPriority: recommendationPriority,
    metadata: metadata,
    resolvedDownloadUrl: downloadUrl,
  );

  factory AppModel.fromJson(String name, Map<String, dynamic> json) {
    return AppModel(
      name: name,
      description: json['description'] ?? '',
      url: json['url'] ?? '',
      assetName: json['asset_name'] ?? json['package_name'],
      assetPattern: json['asset_pattern'],
      packageId: json['package_id'] ?? json['package'],
      sha256: json['sha256'],
      splits: Map.unmodifiable(
        (json['splits'] as Map<String, dynamic>? ?? {}).map(
          (name, part) => MapEntry(
            name,
            CatalogDownload(part['url'], sha256: part['sha256']),
          ),
        ),
      ),
      category: json['category'] as String? ?? 'Other',
      needs: json['needs'] as String?,
      worksOn: List.unmodifiable(json['works_on'] as List? ?? const []),
      unconfirmedOn: List.unmodifiable(
        json['unconfirmed_on'] as List? ?? const [],
      ),
      variantGroup: json['variant_group'] as String?,
      recommendationId: json['recommendation_id'] as String?,
      recommendationPriority: json['recommendation_priority'] as int? ?? 0,
    );
  }
}
