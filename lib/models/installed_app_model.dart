class InstalledAppModel {
  final String packageName;
  final String label;
  final bool isSystemApp;
  final int? versionCode;
  final String? versionName;

  const InstalledAppModel({
    required this.packageName,
    required this.label,
    required this.isSystemApp,
    this.versionCode,
    this.versionName,
  });
}
