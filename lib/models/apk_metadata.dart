/// Compatibility information read from an APK rather than inferred from its name.
class ApkMetadata {
  final int minSdk;
  final List<String> nativeAbis;
  final String? packageId;
  final String? versionName;
  final int? versionCode;
  final String? splitName;
  final List<String> splitTypes;
  final List<String> requiredSplitTypes;

  ApkMetadata({
    required this.minSdk,
    required List<String> nativeAbis,
    this.packageId,
    this.versionName,
    this.versionCode,
    this.splitName,
    this.splitTypes = const [],
    this.requiredSplitTypes = const [],
  }) : nativeAbis = List.unmodifiable(nativeAbis);

  static String abiSplitName(String abi) =>
      'config.${abi.replaceAll('-', '_')}';

  /// Combine a base and its exact configuration splits for device filtering.
  /// Run the same checks during catalog refresh and immediately before install.
  static ApkMetadata combine(
    String packageId,
    Iterable<String> splitNames,
    List<ApkMetadata> parts, {
    bool allowAbiAlternatives = false,
  }) {
    if (parts.length != splitNames.length + 1 || splitNames.isEmpty) {
      throw const FormatException('Incomplete split APK set');
    }
    final base = parts.first;
    if (base.splitName != null ||
        base.versionCode == null ||
        base.requiredSplitTypes.isEmpty) {
      throw const FormatException(
        'Expected a versioned base APK requiring configuration splits',
      );
    }
    final names = [null, ...splitNames];
    final supplied = <String>{};
    var minSdk = base.minSdk;
    final abis = <String>{};
    for (final (index, part) in parts.indexed) {
      if (part.packageId != packageId ||
          part.versionCode != base.versionCode ||
          part.splitName != names[index]) {
        throw const FormatException(
          'APK package, version or split name mismatch',
        );
      }
      for (final type in part.splitTypes) {
        if (!supplied.add(type) &&
            !(allowAbiAlternatives && type == 'base__abi')) {
          throw FormatException('Duplicate APK split type: $type');
        }
      }
      if (part.minSdk > minSdk) minSdk = part.minSdk;
      if (part.splitTypes.contains('base__abi')) {
        if (part.nativeAbis.length != 1 ||
            part.splitName != abiSplitName(part.nativeAbis.single) ||
            !abis.add(part.nativeAbis.single)) {
          throw const FormatException('Invalid APK architecture split');
        }
      } else if (part.nativeAbis.isNotEmpty) {
        throw const FormatException(
          'Unexpected native libraries outside ABI split',
        );
      }
    }
    if (parts.any((part) => !supplied.containsAll(part.requiredSplitTypes))) {
      throw const FormatException(
        'Missing or incompatible APK configuration splits',
      );
    }
    return ApkMetadata(
      minSdk: minSdk,
      nativeAbis: abis.toList(),
      packageId: packageId,
      versionName: base.versionName,
      versionCode: base.versionCode,
    );
  }

  /// An APK with no native libraries can run on any supported CPU architecture.
  bool supportsDevice(int api, List<String> abis) {
    if (api < minSdk) return false;
    return nativeAbis.isEmpty || nativeAbis.any(abis.contains);
  }

  Map<String, dynamic> toJson() => {
    'minSdk': minSdk,
    'nativeAbis': nativeAbis,
    if (packageId != null) 'packageId': packageId,
    if (versionName != null) 'versionName': versionName,
    if (versionCode != null) 'versionCode': versionCode,
    if (splitName != null) 'splitName': splitName,
    if (splitTypes.isNotEmpty) 'splitTypes': splitTypes,
    if (requiredSplitTypes.isNotEmpty) 'requiredSplitTypes': requiredSplitTypes,
  };

  factory ApkMetadata.fromJson(Map<String, dynamic> json) => ApkMetadata(
    minSdk: json['minSdk'] as int,
    nativeAbis: (json['nativeAbis'] as List).cast<String>(),
    packageId: json['packageId'] as String?,
    versionName: json['versionName'] as String?,
    versionCode: json['versionCode'] as int?,
    splitName: json['splitName'] as String?,
    splitTypes: (json['splitTypes'] as List? ?? []).cast<String>(),
    requiredSplitTypes: (json['requiredSplitTypes'] as List? ?? [])
        .cast<String>(),
  );
}
