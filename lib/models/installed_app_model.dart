class InstalledAppModel {
  final String packageName;
  final String label;
  final bool isSystemApp;
  final int? versionCode;
  final String? versionName;

  /// Path of the base APK on the device, when Android reports it.
  final String? sourcePath;

  const InstalledAppModel({
    required this.packageName,
    required this.label,
    required this.isSystemApp,
    this.versionCode,
    this.versionName,
    this.sourcePath,
  });

  InstalledAppModel withLabel(String label) => InstalledAppModel(
    packageName: packageName,
    label: label,
    isSystemApp: isSystemApp,
    versionCode: versionCode,
    versionName: versionName,
    sourcePath: sourcePath,
  );

  static int byLabel(InstalledAppModel a, InstalledAppModel b) {
    final result = a.label.toLowerCase().compareTo(b.label.toLowerCase());
    return result != 0 ? result : a.packageName.compareTo(b.packageName);
  }
}
