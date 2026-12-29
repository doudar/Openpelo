enum CatalogInstallResultStatus {
  installed,
  failed,
  skippedNewerInstalled,
  targetChanged,
  canceled,
}

class CatalogInstallOutcome {
  final CatalogInstallResultStatus status;
  final String? message;
  final String? installedPackageId;

  const CatalogInstallOutcome(
    this.status, {
    this.message,
    this.installedPackageId,
  });

  bool get isInstalled => status == CatalogInstallResultStatus.installed;
}

class WizardCancelToken {
  bool _isCanceled = false;
  bool get isCanceled => _isCanceled;

  void cancel() {
    _isCanceled = true;
  }
}

enum WizardAppStage {
  waiting,
  downloading,
  installing,
  installed,
  failed,
  canceled,
}

class WizardAppProgress {
  final WizardAppStage stage;
  final int? downloadPercent;
  final int receivedBytes;
  final String? message;
  final String? installedPackageId;

  const WizardAppProgress({
    required this.stage,
    this.downloadPercent,
    this.receivedBytes = 0,
    this.message,
    this.installedPackageId,
  });
}
