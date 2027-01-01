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
}
