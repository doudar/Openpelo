import 'dart:convert';
import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'dart:async';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:file_picker/file_picker.dart';
import 'package:path/path.dart' as p;
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';
import '../mcp/local_server.dart';
import '../services/ride_setup.dart';
import '../services/device_report.dart';
import '../services/adb_service.dart';
import '../services/peloton_restore.dart';
import '../services/usb_diagnostics.dart';
import '../services/wireless_connection_manager.dart';
import '../services/config_service.dart';
import '../services/catalog_service.dart';
import '../services/catalog_app_names.dart';
import '../services/apk_probe_transport.dart';
import '../services/app_categories.dart' as categories;
import '../services/scrcpy_service.dart';
import '../services/moonlight_shortcuts.dart';
import '../services/sunshine_install.dart';
import '../services/device_file_parser.dart';
import '../services/desktop_update.dart';
import '../services/download_progress.dart';
import '../services/local_packages.dart';
import '../services/catalog_download.dart';
import '../models/app_model.dart';
import '../models/apk_metadata.dart';
import '../models/device_file_model.dart';
import '../models/device_model.dart';
import '../models/device_resources.dart';
import '../models/installed_app_model.dart';
import '../models/wizard_install_types.dart';
import 'package:intl/intl.dart';

export '../models/wizard_install_types.dart';

typedef FileDownload =
    Future<bool> Function(Uri url, File file, {void Function(int)? onBytes});

typedef FileDownloadWithProgress =
    Future<bool> Function(
      Uri url,
      File file, {
      void Function(int receivedBytes, int? totalBytes)? onProgress,
    });

/// The local APK install in progress. A null value is indeterminate.
typedef LocalApkInstall = ({String label, double? value});

enum AppStatusFilter { all, installed, uninstalled }

class LogEntry {
  final String timestamp;
  final String _message;
  final String tag;
  final DownloadProgress? progress;
  LogEntry(this.timestamp, this._message, this.tag, {this.progress});

  String get message =>
      progress == null ? _message : '$_message ${progress!.value}';
}

class AppProvider with ChangeNotifier {
  static const MethodChannel _nativeFilePickerChannel = MethodChannel(
    'openpelo/native_file_picker',
  );

  static const hasSeenGuidedWizardPrefKey = 'has_seen_guided_wizard';

  final mcp = LocalMcpServer();
  final AdbService _adbService;
  final ConfigService _configService;
  final CatalogService _catalogService;
  final LocalPackages _localPackages;
  final FileDownload? _downloadOverride;
  final FileDownloadWithProgress? _downloadWithProgressOverride;
  bool isStartupReady = false;
  Future<void> _adbSetup = Future.value();
  bool hasSeenGuidedWizard = false;
  bool launchWizardOpen = false;
  DeviceModel? localDevice;
  bool _usingLocalDevice = false;
  bool get usingLocalDevice => _usingLocalDevice;
  DeviceModel? get catalogDevice =>
      usingLocalDevice ? localDevice : selectedDevice;
  int _catalogGeneration = 0;
  Timer? _catalogTimer;
  bool isCheckingCatalog = false;
  String? catalogStatus;
  Map<String, String> catalogUnavailable = {};
  int _inventoryGeneration = 0;
  DeviceModel? _inventoryTarget;
  Map<String, InstalledAppModel>? _installedApps;
  Set<String>? _nonSystemPackages;
  bool get hasInstalledAppInfo =>
      _inventoryTarget == catalogDevice && _installedApps != null;
  Set<String> get nonSystemPackages =>
      hasInstalledAppInfo ? (_nonSystemPackages ?? const {}) : const {};

  // Separate from the provider so progress repaints only its own widget.
  final localApkInstall = ValueNotifier<LocalApkInstall?>(null);

  final _pendingCatalogApps = <String>{};
  Future<void> _catalogTail = Future.value();
  String? _activeCatalogKey;
  static final Uri _openpeloLatestReleaseApiUri = Uri.https(
    'api.github.com',
    '/repos/doudar/openpelo/releases/latest',
  );
  static final Uri _openpeloReleasesPageUri = Uri.parse(
    'https://github.com/doudar/openpelo/releases/',
  );
  static const Map<String, String> _githubApiHeaders = {
    'User-Agent': 'Openpelo/1.0',
    'Accept': 'application/vnd.github+json',
  };

  List<LogEntry> logs = [];
  bool isExportingAdbActivity = false;
  List<DeviceModel> devices = [];
  // These endpoints can be shown for troubleshooting, never selected.
  List<DeviceModel> _unavailableWirelessDevices = const [];
  List<DeviceModel> get unavailableWirelessDevices =>
      _unavailableWirelessDevices;
  // Pairing can finish before ADB has a transport or a service to display.
  // Keep only the address for this session, never the PIN or a stale port.
  final _pairedWirelessAddresses = <String>{};
  Set<String> get pairedWirelessAddresses =>
      Set.unmodifiable(_pairedWirelessAddresses);
  Set<String> get rememberedWirelessAddresses =>
      _wirelessConnections.rememberedAddresses;
  String? verifiedWirelessAddressFor(DeviceModel device) =>
      _wirelessConnections.verifiedAddressFor(device);
  Map<String, AppModel> availableApps = {};
  Map<String, String> _catalogAppNames = {};
  String _selectedAppCategory = 'Recommended';
  AppStatusFilter _appStatusFilter = AppStatusFilter.all;
  AppStatusFilter get appStatusFilter => _appStatusFilter;

  List<String> get appCategories => [
    'Recommended',
    'All apps',
    ...({for (final app in availableApps.values) app.category}.toList()
      ..sort()),
  ];

  String get selectedAppCategory => appCategories.contains(_selectedAppCategory)
      ? _selectedAppCategory
      : 'Recommended';

  List<AppModel> get recommendedApps =>
      categories.recommendedApps(availableApps.values);

  DeviceModel? _basicsTarget;
  bool _basicsOriginalBike = false;
  Set<String> _basicsHomePackages = const {};

  /// Whether both checks worked and match the installed apps shown now.
  bool _basicsConfirmed = false;

  bool get _basicsChecked =>
      catalogDevice?.isPeloton == true &&
      hasInstalledAppInfo &&
      _basicsTarget == catalogDevice;

  bool get _hasCustomLauncher => categories.hasCustomLauncher(
    homePackages: _basicsHomePackages,
    installedPackages: _installedApps!.keys.toSet(),
    catalogLauncherPackages: {
      ...categories.defaultCatalogLauncherPackages,
      for (final app in availableApps.values)
        if (app.category == 'Launchers') ?app.androidPackage,
    },
    nonSystemPackages: nonSystemPackages,
  );

  /// Whether this Peloton is known to have everything in the basics. An empty
  /// [missingBasicApps] isn't enough: a check may have failed, an app may be
  /// unavailable, or an install may still be running.
  bool get hasBasicApps {
    if (!_basicsChecked || !_basicsConfirmed) return false;
    final byId = {for (final app in recommendedApps) app.recommendationId: app};
    return categories
        .wizardStarterAppIds(isOriginalBike: _basicsOriginalBike)
        .every((id) {
          final app = byId[id];
          if (app != null && isCatalogAppPending(app)) return false;
          if (id == categories.bikeStudioRecommendationId &&
              _hasCustomLauncher) {
            return true;
          }
          return app != null && installedAppFor(app) != null;
        });
  }

  /// What Guided Setup would pick that this Peloton doesn't have yet.
  List<AppModel> get missingBasicApps {
    if (!_basicsChecked) return const [];
    final ids = categories.wizardStarterAppIds(
      isOriginalBike: _basicsOriginalBike,
    );
    // Every tablet has a Home app, so an empty list means the check failed and
    // a launcher the rider chose could have been missed.
    final keepLauncher = _basicsHomePackages.isEmpty || _hasCustomLauncher;
    return [
      for (final app in recommendedApps)
        if (ids.contains(app.recommendationId) &&
            !(keepLauncher && app.category == 'Launchers') &&
            installedAppFor(app) == null &&
            !isCatalogAppPending(app))
          app,
    ];
  }

  Future<void> installBasicApps(
    Future<bool> Function(String appName) onConfirmReinstall,
  ) async {
    await Future.wait([
      for (final app in missingBasicApps)
        queueCatalogAction(
          app,
          uninstall: false,
          onConfirmReinstall: onConfirmReinstall,
        ),
    ]);
  }

  /// Learns which bike this is and its home screens. Read again with the
  /// installed apps, because adding or removing one can change the answer.
  Future<void> _checkBasics(DeviceModel target, int generation) async {
    if (!target.isPeloton) return;
    final originalBike = await _adbService.isOriginalPelotonBike(target);
    final homePackages = target.transport == 'local'
        ? const <String>{}
        : await _adbService.homeScreenPackages(target.serial);
    if (_disposed ||
        generation != _inventoryGeneration ||
        catalogDevice != target) {
      return;
    }
    _basicsTarget = target;
    _basicsOriginalBike = originalBike ?? false;
    _basicsHomePackages = homePackages;
    _basicsConfirmed = originalBike != null && homePackages.isNotEmpty;
    notifyListeners();
  }

  List<AppModel> get visibleApps {
    final category = selectedAppCategory;
    final apps = category == 'Recommended'
        ? recommendedApps
        : availableApps.values.where(
            (app) => category == 'All apps' || app.category == category,
          );
    if (appStatusFilter == AppStatusFilter.all) return apps.toList();
    if (!hasInstalledAppInfo) return [];
    return apps.where((app) {
      if (app.androidPackage == null) return false;
      return (installedAppFor(app) != null) ==
          (appStatusFilter == AppStatusFilter.installed);
    }).toList();
  }

  void setAppStatusFilter(AppStatusFilter filter) {
    _appStatusFilter = filter;
    notifyListeners();
  }

  InstalledAppModel? installedAppFor(AppModel app) =>
      hasInstalledAppInfo ? _installedApps![app.catalogKey] : null;

  void setAppCategory(String category) {
    if (!appCategories.contains(category)) return;
    _selectedAppCategory = category;
    notifyListeners();
  }

  DeviceModel? selectedDevice;
  DeviceModel? _explicitUsbHelpTarget;
  DeviceModel? _lastVerifiedUsbHelpPeloton;
  DeviceResources selectedDeviceResources = const DeviceResources();
  bool isRefreshingDeviceResources = false;
  String? _resourcesDeviceKey;
  DateTime? _resourcesCheckedAt;
  int _resourcesGeneration = 0;
  String statusMessage = "Checking device connection...";
  bool _operationBusy = false;
  bool _maintainingWireless = false;
  bool get _otherOperationBusy =>
      _operationBusy ||
      _maintainingWireless ||
      (isPreparingUpdate && updatePackage == DesktopPackage.android);
  bool get isBusy => _pendingCatalogApps.isNotEmpty || _otherOperationBusy;
  late final WirelessConnectionManager _wirelessConnections;
  String? _selectedDeviceIdentity;
  bool _disposed = false;
  Timer? _heartbeatTimer;
  bool _isCheckingDevices = false;
  Process? _recordingProcess;
  bool isRecording = false;
  bool _screenStreamActive = false;
  String? _saveLocation;
  bool _askEachDownload = false;
  bool isCheckingForUpdate = false;
  String? currentAppVersion;
  String? latestAppVersion;
  Uri latestReleasePageUrl = _openpeloReleasesPageUri;
  String? updateCheckError;
  DesktopUpdate? _desktopUpdate;
  DesktopPackage? get updatePackage => _desktopUpdate?.package;
  File? _downloadedUpdate;
  bool get updateReady => _downloadedUpdate != null;
  bool updateRequiresReinstall = false;
  bool isPreparingUpdate = false;
  int? updatePercent;
  String? updateMessage;

  AppProvider({
    AdbService? adbService,
    ConfigService? configService,
    CatalogService? catalogService,
    LocalPackages? localPackages,
    FileDownload? downloadFile,
    FileDownloadWithProgress? downloadFileWithProgress,
  }) : _adbService = adbService ?? AdbService(onLog: (m, t) {}),
       _configService = configService ?? ConfigService(),
       _localPackages = localPackages ?? LocalPackages(),
       _downloadOverride = downloadFile,
       _downloadWithProgressOverride = downloadFileWithProgress,
       _catalogService = catalogService ?? CatalogService() {
    _wirelessConnections = WirelessConnectionManager(
      adb: _adbService,
      save: (data) async {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString('wireless_adb_addresses', data);
      },
      onBusy: (value) {
        _maintainingWireless = value;
        if (!_disposed) notifyListeners();
      },
    );
  }

  Future<DeviceReport> readDeviceReport(DeviceModel device) =>
      DeviceReportService(_adbService).read(device);

  final _snapshotReads = <String, Future<PelotonState?>>{};
  final _snapshotAttempts = <String>{};

  // Stored under a hash so the preferences hold no readable serial number.
  String? _snapshotKey(DeviceModel device) {
    final identity = device.identityKey;
    return !device.isPeloton || identity == null || device.transport == 'local'
        ? null
        : 'peloton_snapshot_${sha256.convert(utf8.encode(identity))}';
  }

  /// Saves the original Peloton setup once per tablet. An existing snapshot is
  /// never replaced here, so later changes can't become the "original".
  Future<PelotonState?> _ensurePelotonSnapshot(DeviceModel device) {
    final key = _snapshotKey(device);
    if (key == null) return Future.value();
    _snapshotAttempts.add(key);
    return _snapshotReads[key] ??= () async {
      try {
        final prefs = await SharedPreferences.getInstance();
        final saved = PelotonState.decode(prefs.getString(key));
        if (saved != null) return saved;
        final state = await PelotonRestoreService(_adbService).read(device);
        if (state == null || !await prefs.setString(key, state.encode())) {
          return null;
        }
        _onLog('Saved a snapshot of the original Peloton setup.', 'info');
        return state;
      } catch (_) {
        return null;
      } finally {
        _snapshotReads.remove(key);
      }
    }();
  }

  /// Quiet first-connection snapshot. Tried once per tablet and session, so a
  /// tablet that can't be read isn't queried again by every heartbeat.
  void _snapshotOnConnect() {
    final device = selectedDevice;
    if (device == null || isBusy || _disposed) return;
    final key = _snapshotKey(device);
    if (key == null || _snapshotAttempts.contains(key)) return;
    unawaited(_ensurePelotonSnapshot(device));
  }

  Future<void> _snapshotBeforeChange(DeviceModel device) async {
    if (_snapshotKey(device) == null) return;
    if (await _ensurePelotonSnapshot(device) == null) {
      _onLog('Could not save the original Peloton setup first.', 'error');
    }
  }

  Future<PelotonRestorePlan?> readPelotonRestorePlan(DeviceModel device) async {
    if (selectedDevice != device || isBusy) return null;
    _setBusy(true);
    try {
      final snapshot = await _ensurePelotonSnapshot(device);
      if (snapshot == null) return null;
      final current = await PelotonRestoreService(_adbService).read(device);
      if (current == null || selectedDevice != device) return null;
      return PelotonRestorePlan(
        snapshot,
        planPelotonRestore(snapshot, current),
      );
    } finally {
      _setBusy(false);
    }
  }

  Future<Map<String, bool>> restorePeloton(
    DeviceModel device,
    List<PelotonRestoreItem> items,
  ) async {
    if (selectedDevice != device || isBusy) return {};
    _setBusy(true);
    try {
      return await PelotonRestoreService(_adbService).restore(
        device,
        items,
        isTargetCurrent: () => !_disposed && selectedDevice == device,
      );
    } catch (e) {
      _onLog('Restoring Peloton failed: $e', 'error');
      return {};
    } finally {
      _setBusy(false);
    }
  }

  Future<bool> replacePelotonSnapshot(DeviceModel device) async {
    final key = _snapshotKey(device);
    if (selectedDevice != device || key == null || isBusy) return false;
    _setBusy(true);
    try {
      final state = await PelotonRestoreService(_adbService).read(device);
      if (state == null) return false;
      final prefs = await SharedPreferences.getInstance();
      return await prefs.setString(key, state.encode());
    } catch (_) {
      return false;
    } finally {
      _setBusy(false);
    }
  }

  Future<List<Map<String, String>>> discoverWirelessServices() =>
      _adbService.getMdnsServices();

  Future<UsbDiagnostics> inspectUsbConnection() {
    // A previously authorized Peloton can drop out of the selected-device
    // list while USB ADB is offline or waiting for approval. Its identity is
    // only a target for fresh checks, not evidence of a current connection.
    final selected = selectedDevice;
    final target =
        _explicitUsbHelpTarget ??
        (selected?.isPeloton == true ? selected : _lastVerifiedUsbHelpPeloton);
    return UsbDiagnosticsService(_adbService).inspect(target);
  }

  Future<UsbDiagnostics> inspectWizardUsbConnection() async {
    // Never run adb while the bundled platform-tools are being replaced.
    await _adbSetup;
    return UsbDiagnosticsService(
      _adbService,
    ).inspect(selectedDevice, matchSinglePhysicalUsb: true);
  }

  Future<Map<String, AppModel>> loadConfiguredCatalogSources() =>
      _configService.loadApps();

  Future<void> markGuidedWizardSeen() async {
    hasSeenGuidedWizard = true;
    if (!_disposed) notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(hasSeenGuidedWizardPrefKey, true);
    } catch (error) {
      _onLog('Could not save guided setup preference: $error', 'error');
    }
  }

  Future<void> closeLaunchWizard() async {
    hasSeenGuidedWizard = true;
    launchWizardOpen = false;
    if (!_disposed) notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(hasSeenGuidedWizardPrefKey, true);
    } catch (error) {
      _onLog('Could not save guided setup preference: $error', 'error');
    }
  }

  void init() {
    _adbService.onLog = _onLog;
    _initConnections().then((_) {
      if (_disposed) return;
      _startHeartbeat();
      _checkDevices();
    });
    _loadSaveLocation();
    checkForUpdates();
  }

  Future<void> _initConnections() async {
    try {
      SharedPreferences? prefs;
      try {
        prefs = await SharedPreferences.getInstance();
      } catch (error) {
        _onLog('Could not load preferences: $error', 'error');
      }
      if (Platform.isAndroid) {
        try {
          localDevice = await _localPackages.device();
          if (_disposed) return;
          setLocalTarget(
            prefs?.getBool('install_on_this_device') ?? localDevice!.isPeloton,
            remember: false,
          );
        } catch (error) {
          _onLog('Could not read this Android device: $error', 'error');
        }
      }
      hasSeenGuidedWizard = prefs?.getBool(hasSeenGuidedWizardPrefKey) ?? false;
      if (!_usingLocalDevice && !hasSeenGuidedWizard && prefs != null) {
        launchWizardOpen = true;
      }
      _wirelessConnections.restore(prefs?.getString('wireless_adb_addresses'));
      // ADB setup can be slow or stall, so it must not hold back the UI.
      _adbSetup = _adbService.init();
      isStartupReady = true;
      if (!_disposed) notifyListeners();
      await _adbSetup;
    } catch (error) {
      _onLog('Startup initialization error: $error', 'error');
      launchWizardOpen = false;
    } finally {
      isStartupReady = true;
      if (!_disposed) notifyListeners();
    }
  }

  void setLocalTarget(bool local, {bool remember = true}) {
    if (isBusy || localDevice == null || _disposed) return;
    _usingLocalDevice = local;
    statusMessage = local
        ? 'Installing on this device · ${localDevice!.name}'
        : selectedDevice == null
        ? 'Select a connected device.'
        : 'Connected to ${selectedDevice!.displayName}';
    if (remember) {
      unawaited(
        SharedPreferences.getInstance().then(
          (prefs) => prefs.setBool('install_on_this_device', local),
        ),
      );
    }
    unawaited(_loadApps());
    notifyListeners();
  }

  static const int _maxLogLines = 300;

  void _onLog(String message, String tag, {DownloadProgress? progress}) {
    if (_disposed) return;
    final time = DateFormat('HH:mm:ss').format(DateTime.now());
    logs.add(LogEntry('[$time]', message, tag, progress: progress));
    if (logs.length > _maxLogLines) {
      logs = logs.sublist(logs.length - _maxLogLines);
    }
    notifyListeners();
  }

  /// Saves the activity currently shown in the log to a UTF-8 text file.
  /// Returns the chosen file location, or null when cancelled or unsuccessful.
  Future<String?> exportAdbActivity() async {
    if (_disposed || isExportingAdbActivity || logs.isEmpty) return null;

    // Capture the contents before opening a dialog, while ADB can keep logging.
    final snapshot = List<LogEntry>.of(logs);
    final lines = snapshot
        .map((entry) => '${entry.timestamp} [${entry.tag}] ${entry.message}')
        .join('\n');
    final contents = '$lines\n';
    final fileName =
        'openpelo_adb_activity_${DateFormat('yyyyMMdd_HHmmss').format(DateTime.now())}.txt';
    isExportingAdbActivity = true;
    notifyListeners();

    try {
      final location = await saveAdbActivityFile(
        fileName,
        Uint8List.fromList(utf8.encode(contents)),
      );
      if (location == null) return null;
      final path = location.scheme == 'file'
          ? location.toFilePath()
          : location.toString();
      _onLog('ADB activity exported to $path', 'info');
      return path;
    } catch (error) {
      _onLog('Failed to export ADB activity: $error', 'error');
      return null;
    } finally {
      isExportingAdbActivity = false;
      if (!_disposed) notifyListeners();
    }
  }

  @protected
  Future<Uri?> saveAdbActivityFile(String fileName, Uint8List bytes) =>
      FilePicker.saveFile(
        dialogTitle: 'Export ADB activity',
        fileName: fileName,
        bytes: bytes,
        mimeType: 'text/plain',
        type: FileType.custom,
        allowedExtensions: ['txt'],
      );

  void _setBusy(bool value) {
    _operationBusy = value;
    if (!_disposed) notifyListeners();
  }

  bool get isUpdateAvailable {
    final current = currentAppVersion;
    final latest = latestAppVersion;
    if (current == null || latest == null) return false;
    return _compareVersions(latest, current) > 0;
  }

  Future<void> openReleasesPage() async {
    if (!await launchUrl(
      latestReleasePageUrl,
      mode: LaunchMode.externalApplication,
    )) {
      _onLog("Could not open releases page: $latestReleasePageUrl", 'error');
    }
  }

  Future<void> checkForUpdates() async {
    if (_disposed || isCheckingForUpdate || isPreparingUpdate) return;

    isCheckingForUpdate = true;
    updateCheckError = null;
    notifyListeners();

    try {
      currentAppVersion ??= await _getCurrentAppVersion();

      final response = await _httpGetWithWindowsTlsFallback(
        _openpeloLatestReleaseApiUri,
        headers: _githubApiHeaders,
      );

      if (response.statusCode != HttpStatus.ok) {
        updateCheckError =
            'Failed to check updates (HTTP ${response.statusCode}).';
        return;
      }

      final Map<String, dynamic> release =
          jsonDecode(response.body) as Map<String, dynamic>;
      final tag = (release['tag_name'] ?? '').toString().trim();
      final name = (release['name'] ?? '').toString().trim();
      final htmlUrl = (release['html_url'] ?? '').toString().trim();

      final resolvedLatest = tag.isNotEmpty
          ? tag
          : (name.isNotEmpty ? name : '');

      if (resolvedLatest.isEmpty) {
        updateCheckError = 'Could not determine latest release version.';
        return;
      }

      latestAppVersion = _normalizeVersion(resolvedLatest);
      setAvailableUpdate(
        DesktopUpdate.fromRelease(release, DesktopPackage.current),
      );
      if (htmlUrl.isNotEmpty) {
        latestReleasePageUrl = Uri.parse(htmlUrl);
      }
    } catch (e) {
      updateCheckError = 'Update check failed: $e';
      _onLog(updateCheckError!, 'error');
    } finally {
      isCheckingForUpdate = false;
      if (!_disposed) notifyListeners();
    }
  }

  @protected
  void setAvailableUpdate(DesktopUpdate? update) {
    if (update?.url != _desktopUpdate?.url ||
        update?.checksum != _desktopUpdate?.checksum) {
      _downloadedUpdate = null;
      updateRequiresReinstall = false;
      updateMessage = null;
    }
    _desktopUpdate = update;
  }

  Future<void> _validateAndroidUpdate(File file) async {
    final metadata = await _catalogService.probeService.inspectFile(file);
    if (metadata.packageId != 'com.doudar.openpelo' ||
        metadata.versionName != latestAppVersion) {
      throw const FormatException(
        'APK does not match the expected OpenPelo release.',
      );
    }
    await _localPackages.checkUpdateSigner(file);
  }

  Future<void> prepareOrOpenUpdate() async {
    final update = _desktopUpdate;
    if (_disposed ||
        update == null ||
        updateRequiresReinstall ||
        (update.package == DesktopPackage.android && isBusy) ||
        !isUpdateAvailable ||
        isCheckingForUpdate ||
        isPreparingUpdate ||
        updateCheckError != null) {
      return;
    }
    isPreparingUpdate = true;
    updatePercent = null;
    updateMessage = null;
    notifyListeners();
    try {
      final file = _downloadedUpdate;
      if (file == null) {
        _downloadedUpdate = await update.download(
          (url, file) => _downloadFile(
            url,
            file,
            label: update.package.filename,
            totalBytes: update.size,
            onBytes: (count) {
              final percent = (100 * count ~/ update.size).clamp(0, 100);
              if (!_disposed && updatePercent != percent) {
                updatePercent = percent;
                notifyListeners();
              }
            },
          ),
          createDirectory: update.package == DesktopPackage.android
              ? _localPackages.stagingDirectory
              : null,
          validatePackage: update.package == DesktopPackage.android
              ? _validateAndroidUpdate
              : null,
        );
      } else if (!await update.matches(file)) {
        _downloadedUpdate = null;
        updateMessage = 'The downloaded package changed. Download it again.';
      } else if (!_disposed) {
        if (update.package == DesktopPackage.android) {
          final installed = await _localPackages.installStaged(file);
          updateMessage = installed
              ? 'OpenPelo update installed.'
              : 'Update canceled.';
        } else if (await launchUrl(
          file.uri,
          mode: LaunchMode.externalApplication,
        )) {
          updateMessage = update.package.instructions;
        } else {
          updateMessage =
              'Could not open the update. You can open it at ${file.path}.';
        }
      }
    } on PlatformException catch (e) {
      updateRequiresReinstall = e.code == 'signing_conflict';
      updateMessage = e.message ?? 'Could not prepare the OpenPelo update.';
      _onLog([updateMessage!, ?e.details].join(' '), 'error');
    } catch (e) {
      updateMessage = 'Update failed: $e';
      _onLog(updateMessage!, 'error');
    } finally {
      isPreparingUpdate = false;
      if (!_disposed) notifyListeners();
    }
  }

  Future<String> _getCurrentAppVersion() async {
    final packageInfo = await PackageInfo.fromPlatform();
    return _normalizeVersion(packageInfo.version);
  }

  String _normalizeVersion(String rawVersion) {
    var value = rawVersion.trim();
    if (value.startsWith('v') || value.startsWith('V')) {
      value = value.substring(1);
    }

    final match = RegExp(r'\d+(?:\.\d+){0,3}').firstMatch(value);
    return match?.group(0) ?? value;
  }

  int _compareVersions(String a, String b) {
    final aParts = _normalizeVersion(a)
        .split('.')
        .where((p) => p.isNotEmpty)
        .map((p) => int.tryParse(p) ?? 0)
        .toList();
    final bParts = _normalizeVersion(b)
        .split('.')
        .where((p) => p.isNotEmpty)
        .map((p) => int.tryParse(p) ?? 0)
        .toList();

    final length = aParts.length > bParts.length
        ? aParts.length
        : bParts.length;
    for (var index = 0; index < length; index++) {
      final aPart = index < aParts.length ? aParts[index] : 0;
      final bPart = index < bParts.length ? bParts[index] : 0;

      if (aPart > bPart) return 1;
      if (aPart < bPart) return -1;
    }

    return 0;
  }

  static const _kSaveLocation = 'save_location';
  static const _kAskEachDownload = 'ask_save_location_each_time';

  /// Restores the save location chosen on a previous run, falling back to the
  /// default folder when nothing is stored or the stored folder is gone.
  void _loadSaveLocation() async {
    SharedPreferences? prefs;
    try {
      prefs = await SharedPreferences.getInstance();
    } catch (_) {
      // Fall back to default save folder if preferences cannot be read.
    }
    _askEachDownload = prefs?.getBool(_kAskEachDownload) ?? false;

    final stored = prefs?.getString(_kSaveLocation);
    if (stored != null && stored.isNotEmpty) {
      if (await Directory(stored).exists()) {
        _saveLocation = stored;
        if (!_disposed) notifyListeners();
        return;
      }
      // Keep the preference: the folder may live on a drive or share that is
      // simply not mounted right now, and should come back on a later launch.
      _onLog(
        "Save folder $stored is unavailable; using the default for now.",
        'error',
      );
    }

    try {
      _saveLocation = await _defaultSaveLocation();
      if (!_disposed) notifyListeners();
    } catch (_) {}
  }

  Future<String> _defaultSaveLocation() async {
    final docDir = await getApplicationDocumentsDirectory();
    final path = p.join(docDir.path, "OpenPelo");
    final dir = Directory(path);
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return path;
  }

  String get saveLocation => _saveLocation ?? "";

  /// When true, every file-manager download asks for a destination instead of
  /// using [saveLocation].
  bool get askEachDownload => _askEachDownload;

  Future<void> setAskEachDownload(bool value) async {
    if (_askEachDownload == value) return;
    _askEachDownload = value;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kAskEachDownload, value);
  }

  void _startHeartbeat() {
    _heartbeatTimer?.cancel();
    _heartbeatTimer = Timer.periodic(const Duration(seconds: 5), (timer) {
      if (!isBusy) {
        _checkDevices(silent: true);
      }
    });
    _catalogTimer?.cancel();
    _catalogTimer = Timer.periodic(const Duration(hours: 1), (_) {
      if (!isBusy && !isCheckingCatalog && catalogDevice != null) {
        _loadApps();
      }
    });
  }

  // Return this scan's results before Wi-Fi deduplication. A skipped scan
  // cannot confirm a new connection from the previous device list.
  Future<List<DeviceModel>> _checkDevices({
    bool silent = false,
    String? retryAddress,
  }) async {
    if (_isCheckingDevices || _disposed || usingLocalDevice) return const [];
    _isCheckingDevices = true;
    try {
      var detected = await _adbService.getConnectedDevices();
      if (_disposed || usingLocalDevice) return const [];
      var ready = detected.where((d) => d.status == 'device').toList();
      var refresh = false;
      if (retryAddress != null) {
        await _wirelessConnections.retryAddress(retryAddress, ready);
        // An unsuccessful retry may still have produced an approval prompt.
        refresh = true;
      } else if (!isBusy && !isRecording && !_screenStreamActive) {
        refresh = await _wirelessConnections.maintain(ready);
      }
      if (refresh && !_disposed && !usingLocalDevice) {
        detected = await _adbService.getConnectedDevices();
        ready = detected.where((d) => d.status == 'device').toList();
      }
      if (_disposed || usingLocalDevice) return const [];
      final unavailable = detected
          .where((d) => d.transport == 'wifi' && d.status != 'device')
          .toList(growable: false);
      final unavailableChanged = !listEquals(
        unavailable,
        _unavailableWirelessDevices,
      );
      if (unavailableChanged) {
        _unavailableWirelessDevices = List.unmodifiable(unavailable);
      }
      final newDevices = prioritizeDeviceConnections(ready);
      final devicesChanged = !listEquals(newDevices, devices);
      if (devicesChanged) {
        devices = newDevices;

        if (devices.isEmpty) {
          statusMessage =
              "❌ No device detected. Please connect your device and enable USB debugging.";
          selectedDevice = null;
          availableApps = {};
          _catalogGeneration++;
          _clearInstalledApps();
          isCheckingCatalog = false;
          catalogStatus = null;
        } else {
          // Select first if none selected or previous selection gone
          if (selectedDevice == null ||
              !devices.any(
                (d) =>
                    d.serial == selectedDevice!.serial &&
                    (_selectedDeviceIdentity == null ||
                        d.identityKey == _selectedDeviceIdentity),
              )) {
            final sameDevice = devices.where(
              (d) =>
                  d.identityKey == _selectedDeviceIdentity &&
                  _selectedDeviceIdentity != null,
            );
            if (_selectedDeviceIdentity != null) {
              selectedDevice = sameDevice.isEmpty ? null : sameDevice.first;
            } else {
              selectedDevice = devices.firstWhere(
                (d) => d.isPeloton,
                orElse: () => devices.first,
              );
            }
          } else {
            // Update selected device info
            selectedDevice = devices.firstWhere(
              (d) => d.serial == selectedDevice!.serial,
            );
          }

          final selected = selectedDevice;
          if (selected != null &&
              selected.isPeloton &&
              selected.status == 'device') {
            _lastVerifiedUsbHelpPeloton = selected;
          }
          _selectedDeviceIdentity =
              selected?.identityKey ?? _selectedDeviceIdentity;
          statusMessage = selectedDevice == null
              ? "Waiting for the selected device. You can select another device."
              : "✅ Connected to ${selectedDevice!.displayName}";
          if (selectedDevice == null) availableApps = {};
          if (!silent) _onLog(statusMessage, 'status');
          _loadApps();
        }
      }
      if (devicesChanged || unavailableChanged) notifyListeners();
      unawaited(refreshDeviceResources());
      _snapshotOnConnect();
      return detected;
    } finally {
      _isCheckingDevices = false;
    }
  }

  Future<void> _loadApps({bool force = false}) async {
    final generation = ++_catalogGeneration;
    final target = catalogDevice;
    _clearInstalledApps();
    availableApps = {};
    catalogUnavailable = {};
    if (target == null || target.apiLevel == null) {
      isCheckingCatalog = false;
      catalogStatus = target == null
          ? null
          : 'Android API level unavailable. Reconnect to check compatibility.';
      if (!_disposed) notifyListeners();
      return;
    }
    isCheckingCatalog = true;
    catalogStatus = 'Checking APK availability and compatibility…';
    notifyListeners();
    try {
      final sources = await _configService.loadApps();
      _catalogAppNames = catalogAppNames(sources.values);
      final catalog = await _catalogService.refresh(
        target.transport == 'local' || _adbService.supportsSplitInstalls
            ? sources.values
            : sources.values.where((app) => app.splits.isEmpty),
        resolveUrl: CatalogResolver(_readRelease).resolve,
        force: force,
      );
      if (_disposed ||
          generation != _catalogGeneration ||
          catalogDevice != target) {
        return;
      }
      availableApps = catalog.forDevice(target);
      // Checked entries can report a package that the catalog doesn't list.
      _catalogAppNames = catalogAppNames(
        {...sources, ...catalog.verifiedApps}.values,
      );
      catalogUnavailable = catalog.unavailable;
      final hidden = catalog.verifiedApps.length - availableApps.length;
      catalogStatus =
          '${availableApps.length} compatible · $hidden incompatible or alternate builds'
          ' · ${catalog.unavailable.length} unavailable or unverified. Checked daily.';
      for (final entry in catalog.unavailable.entries) {
        _onLog('Catalog: ${entry.key}: ${entry.value}', 'info');
      }
      await refreshInstalledApps();
    } catch (error) {
      if (!_disposed && generation == _catalogGeneration) {
        catalogStatus = 'Could not check the catalog. Use Refresh to retry.';
        _onLog('Catalog check failed: $error', 'error');
      }
    } finally {
      if (!_disposed && generation == _catalogGeneration) {
        isCheckingCatalog = false;
        notifyListeners();
      }
    }
  }

  Future<void> refreshCatalog() async {
    if (_pendingCatalogApps.isEmpty) await _loadApps(force: true);
  }

  void _clearInstalledApps() {
    _inventoryGeneration++;
    _inventoryTarget = null;
    _installedApps = null;
    _nonSystemPackages = null;
  }

  /// Query once per catalog load or package change, never on the ADB heartbeat.
  Future<void> refreshInstalledApps() async {
    final target = catalogDevice;
    if (_disposed || target == null) return;
    final packages = {
      for (final app in availableApps.values) ?app.androidPackage,
    };
    if (packages.isEmpty) return;
    final generation = ++_inventoryGeneration;
    bool current() =>
        !_disposed &&
        generation == _inventoryGeneration &&
        catalogDevice == target;
    try {
      final installed = target.transport == 'local'
          ? await _localPackages.catalogInstalledApps(packages)
          : await _adbService.catalogInstalledApps(target.serial);
      if (!current()) return;
      _basicsConfirmed = false;
      _inventoryTarget = target;
      _installedApps = {
        for (final app in installed)
          if (packages.contains(app.packageName)) app.packageName: app,
      };
      _nonSystemPackages = {
        for (final app in installed)
          if (!app.isSystemApp) app.packageName,
      };
      notifyListeners();
      unawaited(_checkBasics(target, generation));
    } catch (error) {
      if (!current()) return;
      _clearInstalledApps();
      _onLog('Could not check installed apps: $error', 'error');
    }
  }

  /// Volatile resource readings are separate from device/catalog identity so
  /// changing free RAM or disk space cannot reset the APK list or filters.
  Future<void> refreshDeviceResources({bool force = false}) async {
    if (_disposed) return;
    final target = selectedDevice;
    final key = target == null
        ? null
        : jsonEncode([target.serial, target.identityKey]);
    if (_resourcesDeviceKey != key) {
      _resourcesGeneration++;
      _resourcesDeviceKey = key;
      _resourcesCheckedAt = null;
      selectedDeviceResources = const DeviceResources();
      isRefreshingDeviceResources = false;
      notifyListeners();
    }
    if (target == null || isBusy || isRefreshingDeviceResources) return;
    final age = _resourcesCheckedAt == null
        ? null
        : DateTime.now().difference(_resourcesCheckedAt!);
    if (!force &&
        age != null &&
        !age.isNegative &&
        age < const Duration(seconds: 30)) {
      return;
    }
    final generation = ++_resourcesGeneration;
    _resourcesCheckedAt = DateTime.now();
    isRefreshingDeviceResources = true;
    notifyListeners();
    try {
      final resources = await _adbService.getDeviceResources(target.serial);
      if (!_disposed &&
          generation == _resourcesGeneration &&
          selectedDevice?.serial == target.serial &&
          selectedDevice?.identityKey == target.identityKey) {
        selectedDeviceResources = resources;
      }
    } catch (_) {
      if (!_disposed && generation == _resourcesGeneration) {
        selectedDeviceResources = const DeviceResources();
      }
    } finally {
      if (!_disposed && generation == _resourcesGeneration) {
        isRefreshingDeviceResources = false;
        notifyListeners();
      }
    }
  }

  void selectDevice(DeviceModel device) {
    if (isBusy) return;
    _explicitUsbHelpTarget = device;
    selectedDevice = device;
    _selectedDeviceIdentity = device.identityKey;
    statusMessage = "✅ Connected to ${device.displayName}";
    _loadApps();
    unawaited(refreshDeviceResources());
    notifyListeners();
  }

  Future<void> refresh() async {
    if (usingLocalDevice) return refreshCatalog();
    final generation = _catalogGeneration;
    await _checkDevices();
    if (generation == _catalogGeneration) await refreshInstalledApps();
  }

  Future<void> connectUsb() async {
    _setBusy(true);
    try {
      await _adbService.connectUsb();
      await _checkDevices();
    } catch (error) {
      statusMessage = '❌ ${error is PlatformException ? error.message : error}';
      _onLog(statusMessage, 'error');
    } finally {
      _setBusy(false);
    }
  }

  Future<Map<String, dynamic>> _readRelease(Uri uri) async {
    final response = await _httpGetWithWindowsTlsFallback(
      uri,
      headers: uri.host == 'api.github.com'
          ? _githubApiHeaders
          : const {'Accept': 'application/json'},
    );
    if (response.statusCode != 200) {
      throw StateError('Release lookup failed (HTTP ${response.statusCode}).');
    }
    return jsonDecode(response.body) as Map<String, dynamic>;
  }

  Map<String, String> _buildDownloadHeaders(Uri uri) {
    final headers = <String, String>{
      // Some hosts block requests without a UA; keep this stable for all downloads.
      'User-Agent':
          'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/122.0.0.0 Safari/537.36',
      'Accept': '*/*',
      'Accept-Language': 'en-US,en;q=0.9',
    };

    if (uri.host.contains('teslacoilapps.com')) {
      headers['Referer'] = 'https://teslacoilapps.com/';
    }

    return headers;
  }

  Future<bool> _downloadFile(
    Uri uri,
    File file, {
    required String label,
    int? totalBytes,
    void Function(int)? onBytes,
    void Function(int receivedBytes, int? totalBytes)? onProgress,
  }) async {
    final progress = DownloadProgress(totalBytes: totalBytes);
    _onLog(label, 'download', progress: progress);
    void receive(int count, [int? total]) {
      final effectiveTotal = (total != null && total > 0)
          ? total
          : (totalBytes != null && totalBytes > 0 ? totalBytes : null);
      progress.receive(count, effectiveTotal);
      onBytes?.call(count);
      onProgress?.call(count, effectiveTotal);
    }

    var success = false;
    try {
      final progressOverride = _downloadWithProgressOverride;
      final override = _downloadOverride;
      if (progressOverride != null) {
        success = await progressOverride(uri, file, onProgress: receive);
      } else if (override != null) {
        success = await override(uri, file, onBytes: (count) => receive(count));
      } else {
        success = await _downloadToFile(uri, file, receive);
      }
      return success;
    } finally {
      progress.finish(success);
    }
  }

  Future<bool> _downloadToFile(
    Uri uri,
    File file,
    void Function(int, int?) receive,
  ) async {
    if (uri.scheme.toLowerCase() != 'https') {
      _onLog('Refusing non-HTTPS download: $uri', 'error');
      return false;
    }
    final headers = _buildDownloadHeaders(uri);
    if (preferWindowsCurl(uri)) {
      return _downloadToFileWithWindowsCurl(
        uri,
        file,
        receive,
        headers: headers,
      );
    }
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 30);
    client.userAgent = headers['User-Agent'];
    try {
      final request = await client.getUrl(uri);
      headers.forEach(request.headers.add);
      request.followRedirects = true;
      final response = await request.close().timeout(
        const Duration(seconds: 30),
      );

      if (response.redirects.any(
        (redirect) => redirect.location.scheme.toLowerCase() == 'http',
      )) {
        _onLog('Refusing download redirected to HTTP: $uri', 'error');
        return false;
      }

      if (response.statusCode != HttpStatus.ok) {
        _onLog("Failed to download (Status: ${response.statusCode})", 'error');
        return false;
      }

      if (!await file.parent.exists()) {
        await file.parent.create(recursive: true);
      }

      final total =
          response.compressionState ==
              HttpClientResponseCompressionState.decompressed
          ? null
          : response.contentLength;
      final sink = file.openWrite();
      var count = 0;
      try {
        await sink.addStream(
          response.timeout(const Duration(seconds: 60)).map((chunk) {
            count += chunk.length;
            receive(count, total);
            return chunk;
          }),
        );
      } finally {
        await sink.close();
      }
      return true;
    } catch (e) {
      if (Platform.isWindows && _isWindowsTlsHandshakeError(e)) {
        _onLog(
          "TLS handshake failed. Retrying download with Windows curl...",
          'info',
        );
        return _downloadToFileWithWindowsCurl(
          uri,
          file,
          receive,
          headers: headers,
        );
      }
      _onLog("Download error: $e", 'error');
      return false;
    } finally {
      client.close(force: true);
    }
  }

  Future<String?> _validateDownloadedApkWithReason(
    File file,
    String? expectedSha256,
  ) async {
    try {
      final randomAccessFile = await file.open();
      final signature = await randomAccessFile.read(4);
      await randomAccessFile.close();
      final isZip =
          signature.length == 4 &&
          signature[0] == 0x50 &&
          signature[1] == 0x4b &&
          signature[2] == 0x03 &&
          signature[3] == 0x04;
      if (!isZip) {
        const reason = 'Downloaded file is not a valid APK/ZIP archive.';
        _onLog(reason, 'error');
        return reason;
      }

      if (expectedSha256 != null && expectedSha256.trim().isNotEmpty) {
        final actual = (await sha256.bind(file.openRead()).first).toString();
        if (actual.toLowerCase() != expectedSha256.trim().toLowerCase()) {
          const reason = 'Downloaded APK failed SHA-256 verification.';
          _onLog(reason, 'error');
          return reason;
        }
      }
      return null;
    } catch (e) {
      final reason = 'Could not validate downloaded APK: $e';
      _onLog(reason, 'error');
      return reason;
    }
  }

  bool _isWindowsTlsHandshakeError(Object error) {
    if (error is HandshakeException) {
      return true;
    }

    final text = error.toString().toLowerCase();
    return text.contains('handshakeexception') ||
        text.contains('ssl') ||
        text.contains('tls') ||
        text.contains('certificate_verify_failed') ||
        text.contains('unable to get local issuer certificate');
  }

  Future<http.Response> _httpGetWithWindowsTlsFallback(
    Uri uri, {
    required Map<String, String> headers,
  }) async {
    try {
      return await http
          .get(uri, headers: headers)
          .timeout(const Duration(seconds: 20));
    } catch (e) {
      if (Platform.isWindows && _isWindowsTlsHandshakeError(e)) {
        _onLog(
          "TLS handshake failed. Retrying request with Windows curl...",
          'info',
        );
        final body = await _httpGetBodyWithWindowsCurl(uri, headers: headers);
        if (body != null) {
          return http.Response(body, HttpStatus.ok);
        }
      }
      rethrow;
    }
  }

  List<String> _buildWindowsCurlArgs(
    Uri uri, {
    required Map<String, String> headers,
    String? outputPath,
  }) {
    final args = <String>[
      '--location',
      '--silent',
      '--show-error',
      '--fail',
      '--max-redirs',
      '5',
      '--max-time',
      outputPath == null ? '30' : '600',
      '--proto',
      '=https',
      '--proto-redir',
      '=https',
    ];

    headers.forEach((key, value) {
      args.addAll(['-H', '$key: $value']);
    });

    if (outputPath != null) {
      args.addAll(['--dump-header', '-', '-o', outputPath]);
    }

    args.add(uri.toString());
    return args;
  }

  Future<String?> _httpGetBodyWithWindowsCurl(
    Uri uri, {
    required Map<String, String> headers,
  }) async {
    if (!Platform.isWindows) return null;

    try {
      final args = _buildWindowsCurlArgs(uri, headers: headers);

      final result = await Process.run('curl.exe', args);
      if (result.exitCode == 0) {
        return result.stdout.toString();
      }

      _onLog(
        "Windows curl request failed (${result.exitCode}): ${result.stderr}",
        'error',
      );
      return null;
    } catch (e) {
      _onLog("Windows curl request error: $e", 'error');
      return null;
    }
  }

  Future<bool> _downloadToFileWithWindowsCurl(
    Uri uri,
    File file,
    void Function(int, int?) receive, {
    required Map<String, String> headers,
  }) async {
    try {
      if (!await file.parent.exists()) {
        await file.parent.create(recursive: true);
      }

      final args = _buildWindowsCurlArgs(
        uri,
        headers: headers,
        outputPath: file.path,
      );

      final process = await Process.start('curl.exe', args);
      final (code, error) = await monitorCurlDownload(process, file, receive);
      if (code == 0 && await file.exists()) {
        final length = await file.length();
        receive(length, length);
        return true;
      }

      _onLog("Windows curl download failed ($code): $error", 'error');
      return false;
    } catch (e) {
      _onLog("Windows curl download error: $e", 'error');
      return false;
    }
  }

  String? _extractConflictingPackageFromInstallOutput(
    String output,
    String? packageHint,
  ) {
    final match = RegExp(
      r'Package\s+([a-zA-Z0-9_\.]+)\s+signatures',
    ).firstMatch(output);
    return match?.group(1) ?? packageHint;
  }

  Future<(String, bool)> _resolveInstallConflictWithDetail({
    required String output,
    required String appName,
    required String? packageHint,
    required Future<bool> Function(String appName) onConfirmReinstall,
    required Future<String> Function() retryInstall,
    required String deviceSerial,
  }) async {
    if (!output.contains('INSTALL_FAILED_UPDATE_INCOMPATIBLE')) {
      return (output, false);
    }

    final conflictingPkg = _extractConflictingPackageFromInstallOutput(
      output,
      packageHint,
    );
    if (conflictingPkg == null ||
        (packageHint != null && packageHint != conflictingPkg) ||
        selectedDevice?.serial != deviceSerial) {
      return (output, false);
    }

    final shouldUninstall = await onConfirmReinstall(
      '$appName ($conflictingPkg)',
    );
    if (selectedDevice?.serial != deviceSerial) {
      return (output, false);
    }
    if (!shouldUninstall) {
      return (output, true);
    }

    _onLog("Uninstalling old version of $appName...", 'info');
    final uninstall = await _adbService.uninstallPackage(
      deviceSerial,
      conflictingPkg,
    );
    if (!uninstall.contains('Success')) {
      return ('$output\nUninstall failed: $uninstall', false);
    }
    _onLog("Retrying install of $appName...", 'info');
    return (await retryInstall(), false);
  }

  Future<String> _resolveInstallConflictIfNeeded({
    required String output,
    required String appName,
    required String? packageHint,
    required Future<bool> Function(String appName) onConfirmReinstall,
    required Future<String> Function() retryInstall,
    required String deviceSerial,
  }) async {
    final (resolvedOutput, _) = await _resolveInstallConflictWithDetail(
      output: output,
      appName: appName,
      packageHint: packageHint,
      onConfirmReinstall: onConfirmReinstall,
      retryInstall: retryInstall,
      deviceSerial: deviceSerial,
    );
    return resolvedOutput;
  }

  bool get canQueueCatalogActions =>
      !_disposed &&
      catalogDevice != null &&
      !_otherOperationBusy &&
      !isCheckingCatalog;

  bool isCatalogAppPending(AppModel app) =>
      _pendingCatalogApps.contains(app.catalogKey);

  bool isCatalogAppActive(AppModel app) => _activeCatalogKey == app.catalogKey;

  bool canQueueCatalogApp(AppModel app) =>
      canQueueCatalogActions &&
      availableApps[app.name] == app &&
      !isCatalogAppPending(app);

  bool canUninstallCatalogApp(AppModel app) =>
      installedAppFor(app)?.isSystemApp == false &&
      !(catalogDevice?.transport == 'local' &&
          app.catalogKey == 'com.doudar.openpelo');

  /// Reserve the package synchronously, then serialize work on the captured
  /// target. Other catalog rows stay actionable while device switching waits.
  Future<void> queueCatalogAction(
    AppModel app, {
    required bool uninstall,
    required Future<bool> Function(String) onConfirmReinstall,
  }) {
    final target = catalogDevice;
    bool allowed() => uninstall
        ? canUninstallCatalogApp(app)
        : app.installAction(installedAppFor(app)) !=
              CatalogInstallAction.newerInstalled;
    if (target == null || !canQueueCatalogApp(app) || !allowed()) {
      return Future.value();
    }
    final key = app.catalogKey;
    _pendingCatalogApps.add(key);
    final work = _catalogTail.then((_) async {
      try {
        if (_disposed ||
            catalogDevice != target ||
            availableApps[app.name] != app) {
          _onLog('Skipped ${app.name}: device or catalog changed.', 'info');
          return;
        }
        // A preceding job may have refreshed the package list while waiting.
        if (!allowed()) {
          _onLog('Skipped ${app.name}: installed app status changed.', 'info');
          return;
        }
        _activeCatalogKey = key;
        notifyListeners();
        if (uninstall) {
          await _uninstallPackage(target, key);
        } else {
          await _installCatalogApps(target, [app], onConfirmReinstall);
        }
      } catch (error) {
        _onLog('${app.name}: $error', 'error');
      } finally {
        if (_activeCatalogKey == key && catalogDevice == target) {
          await refreshInstalledApps();
        }
        _activeCatalogKey = null;
        _pendingCatalogApps.remove(key);
        if (!_disposed) notifyListeners();
      }
    });
    _catalogTail = work;
    _onLog(
      'Queued ${uninstall ? 'uninstall' : 'install'}: ${app.name}',
      'info',
    );
    return work;
  }

  /// Direct batches (MCP) remain exclusive and report the installed count.
  Future<int> installCatalogApps(
    List<AppModel> apps,
    Future<bool> Function(String appName) onConfirmReinstall,
  ) async {
    final target = catalogDevice;
    if (_disposed || target == null || isBusy || apps.isEmpty) return 0;
    _setBusy(true);
    try {
      return await _installCatalogApps(
        target,
        List.of(apps),
        onConfirmReinstall,
      );
    } finally {
      if (catalogDevice == target) await refreshInstalledApps();
      _setBusy(false);
    }
  }

  bool _isSameInstallTarget(DeviceModel expected, DeviceModel? current) {
    if (current == null) return false;
    if (current == expected) return true;
    return current.serial == expected.serial &&
        expected.identityKey != null &&
        current.identityKey == expected.identityKey;
  }

  Future<bool> _isInstallTargetReachable(DeviceModel? target) async =>
      target != null &&
      (target.transport == 'local' ||
          await _adbService.isDeviceReachable(target.serial));

  String _describeInstallError(Object error) {
    return error is PlatformException
        ? [error.message ?? error.code, ?error.details].join(' ')
        : error.toString();
  }

  Future<CatalogInstallOutcome> _installSingleCatalogApp(
    DeviceModel target,
    AppModel app, {
    required Future<bool> Function(String appName) onConfirmReinstall,
    WizardCancelToken? cancelToken,
    void Function(WizardAppProgress progress)? onProgress,
  }) async {
    if (_disposed || (cancelToken?.isCanceled ?? false)) {
      return const CatalogInstallOutcome(
        CatalogInstallResultStatus.canceled,
        message: 'Installation canceled.',
      );
    }
    if (!_isSameInstallTarget(target, catalogDevice)) {
      return CatalogInstallOutcome(
        CatalogInstallResultStatus.targetChanged,
        message: catalogDevice == null
            ? 'Tablet disconnected during installation.'
            : 'Selected device changed during installation.',
      );
    }

    try {
      onProgress?.call(
        const WizardAppProgress(
          stage: WizardAppStage.downloading,
          receivedBytes: 0,
        ),
      );
      final download = app.resolvedDownloadUrl == null
          ? await CatalogResolver(_readRelease).resolve(app)
          : CatalogDownload(app.resolvedDownloadUrl!, sha256: app.sha256);
      final splits = app.splitsForDevice(target.installAbis);
      final local = target.transport == 'local';
      final tempDir = await _localPackages.stagingDirectory();
      try {
        final files = <File>[];
        final sources = [download, ...splits.values];
        var completedPartBytes = 0;
        for (final (index, source) in sources.indexed) {
          // Stop takes effect between apps, so a started app gets all its parts.
          if (_disposed) {
            return const CatalogInstallOutcome(
              CatalogInstallResultStatus.canceled,
              message: 'Installation canceled.',
            );
          }
          if (!_isSameInstallTarget(target, catalogDevice)) {
            return CatalogInstallOutcome(
              CatalogInstallResultStatus.targetChanged,
              message: catalogDevice == null
                  ? 'Tablet disconnected during installation.'
                  : 'Selected device changed during installation.',
            );
          }
          final filename = index == 0
              ? p.basename(app.assetName ?? 'base.apk')
              : 'split-$index.apk';
          final file = File(p.join(tempDir.path, filename));
          final hash = index == 0 ? app.sha256 ?? source.sha256 : source.sha256;
          final label = splits.isEmpty
              ? app.name
              : '${app.name} (${index + 1}/${sources.length})';
          final downloaded = await _downloadFile(
            Uri.parse(source.url),
            file,
            label: label,
            onProgress: (received, total) {
              final aggregate = completedPartBytes + received;
              final percent = (total != null && total > 0)
                  ? (((index + (received / total).clamp(0.0, 1.0)) /
                                sources.length) *
                            100)
                        .round()
                        .clamp(0, 100)
                  : null;
              onProgress?.call(
                WizardAppProgress(
                  stage: WizardAppStage.downloading,
                  downloadPercent: percent,
                  receivedBytes: aggregate,
                ),
              );
            },
          );
          if (!downloaded) {
            if (!_isSameInstallTarget(target, catalogDevice)) {
              return CatalogInstallOutcome(
                CatalogInstallResultStatus.targetChanged,
                message: catalogDevice == null
                    ? 'Tablet disconnected during installation.'
                    : 'Selected device changed during installation.',
              );
            }
            return CatalogInstallOutcome(
              CatalogInstallResultStatus.failed,
              message: 'Download failed for $label.',
            );
          }
          final validationError = await _validateDownloadedApkWithReason(
            file,
            hash,
          );
          if (validationError != null) {
            return CatalogInstallOutcome(
              CatalogInstallResultStatus.failed,
              message: validationError,
            );
          }
          completedPartBytes += await file.length();
          files.add(file);
        }

        final (
          metadata,
          checkError,
          targetChanged,
        ) = await _checkApkForDeviceWithReason(
          files,
          target,
          expectedPackage: app.androidPackage,
          splitNames: splits.keys,
        );
        if (targetChanged) {
          return CatalogInstallOutcome(
            CatalogInstallResultStatus.targetChanged,
            message: catalogDevice == null
                ? 'Tablet disconnected during installation.'
                : 'Selected device changed during installation.',
          );
        }
        if (metadata == null) {
          return CatalogInstallOutcome(
            CatalogInstallResultStatus.failed,
            message: checkError ?? 'APK is not compatible with this device.',
          );
        }

        final installedCode = installedAppFor(app)?.versionCode;
        final downloadedCode = metadata.versionCode;
        if (installedCode != null &&
            downloadedCode != null &&
            downloadedCode < installedCode) {
          const skipMsg = 'A newer build is already installed.';
          _onLog('Skipped ${app.name}: a newer build is installed.', 'info');
          return CatalogInstallOutcome(
            CatalogInstallResultStatus.skippedNewerInstalled,
            message: skipMsg,
            installedPackageId: metadata.packageId ?? app.androidPackage,
          );
        }

        onProgress?.call(
          WizardAppProgress(
            stage: WizardAppStage.installing,
            downloadPercent: 100,
            receivedBytes: completedPartBytes,
          ),
        );
        _onLog("Installing ${app.name}...", 'info');
        if (local) {
          final installed = files.length == 1
              ? await _localPackages.installStaged(files.single)
              : await _localPackages.installSplits(files);
          if (!installed) {
            _onLog('Installation canceled. Stopped at ${app.name}.', 'info');
            return const CatalogInstallOutcome(
              CatalogInstallResultStatus.canceled,
              message: 'Installation canceled on device.',
            );
          }
        } else {
          Future<String> install() => files.length == 1
              ? _adbService.installApk(target.serial, files.single.path)
              : _adbService.installSplitApks(
                  target.serial,
                  files.map((file) => file.path).toList(),
                );

          final (
            output,
            conflictDeclined,
          ) = await _resolveInstallConflictWithDetail(
            output: await install(),
            appName: app.name,
            packageHint: app.androidPackage,
            deviceSerial: target.serial,
            onConfirmReinstall: onConfirmReinstall,
            retryInstall: install,
          );

          if (output != 'Success') {
            if (!_isSameInstallTarget(target, catalogDevice)) {
              return CatalogInstallOutcome(
                CatalogInstallResultStatus.targetChanged,
                message: catalogDevice == null
                    ? 'Tablet disconnected during installation.'
                    : 'Selected device changed during installation.',
              );
            }
            _onLog("Error installing ${app.name}: $output", 'error');
            final cleanOut = output.trim();
            return CatalogInstallOutcome(
              CatalogInstallResultStatus.failed,
              message: conflictDeclined
                  ? 'Signature mismatch — existing app kept.'
                  : 'ADB install failed: ${cleanOut.isEmpty ? 'Unknown error' : cleanOut}',
            );
          }
        }

        _onLog("Successfully installed ${app.name}", 'info');
        await _applyNetflixFixesIfNeeded(metadata, target);
        return CatalogInstallOutcome(
          CatalogInstallResultStatus.installed,
          installedPackageId: metadata.packageId ?? app.androidPackage,
        );
      } finally {
        try {
          await tempDir.delete(recursive: true);
        } catch (error) {
          // A locked temporary file must not change the install result.
          _onLog('Could not remove temporary files: $error', 'info');
        }
      }
    } catch (e) {
      _logInstallFailure(e);
      if (!_isSameInstallTarget(target, catalogDevice)) {
        return CatalogInstallOutcome(
          CatalogInstallResultStatus.targetChanged,
          message: catalogDevice == null
              ? 'Tablet disconnected during installation.'
              : 'Selected device changed during installation.',
        );
      }
      return CatalogInstallOutcome(
        CatalogInstallResultStatus.failed,
        message: _describeInstallError(e),
      );
    }
  }

  /// Runs a sequential batch install for Guided Setup Step 4, serialized onto
  /// `_catalogTail` and holding `_operationBusy` so background wireless
  /// maintenance or device refreshes do not interrupt active downloads/installs.
  Future<Map<String, CatalogInstallOutcome>> runWizardInstallBatch(
    List<AppModel> apps, {
    required Future<bool> Function(String appName) onConfirmReinstall,
    required void Function(AppModel app, WizardAppProgress progress) onProgress,
    WizardCancelToken? cancelToken,
  }) {
    final snapshotApps = List<AppModel>.of(apps);
    final completer = Completer<Map<String, CatalogInstallOutcome>>();
    // Earlier work can hold the queue, and the selection can change meanwhile.
    final initialTarget = catalogDevice;
    final work = _catalogTail.then((_) async {
      final outcomes = <String, CatalogInstallOutcome>{};
      if (_disposed || snapshotApps.isEmpty) {
        completer.complete(outcomes);
        return;
      }
      if (initialTarget == null) {
        const msg = 'Tablet disconnected before installation started.';
        for (final app in snapshotApps) {
          outcomes[app.name] = const CatalogInstallOutcome(
            CatalogInstallResultStatus.targetChanged,
            message: msg,
          );
          onProgress(
            app,
            const WizardAppProgress(stage: WizardAppStage.failed, message: msg),
          );
        }
        completer.complete(outcomes);
        return;
      }
      var activeTarget = initialTarget;

      _setBusy(true);
      try {
        var pausedForDisconnect = false;
        var pausedMessage = 'Paused — tablet disconnected.';
        for (final app in snapshotApps) {
          if (_disposed || (cancelToken?.isCanceled ?? false)) {
            const msg = 'Stopped — canceled by user.';
            outcomes[app.name] = const CatalogInstallOutcome(
              CatalogInstallResultStatus.canceled,
              message: msg,
            );
            onProgress(
              app,
              const WizardAppProgress(
                stage: WizardAppStage.canceled,
                message: msg,
              ),
            );
            continue;
          }
          if (pausedForDisconnect) {
            outcomes[app.name] = CatalogInstallOutcome(
              CatalogInstallResultStatus.targetChanged,
              message: pausedMessage,
            );
            onProgress(
              app,
              WizardAppProgress(
                stage: WizardAppStage.failed,
                message: pausedMessage,
              ),
            );
            continue;
          }
          // The heartbeat is paused while busy, so an unplugged tablet stays
          // selected. Ask ADB directly before downloading each app.
          final current = await _isInstallTargetReachable(catalogDevice)
              ? catalogDevice
              : null;
          if (current == null || !_isSameInstallTarget(activeTarget, current)) {
            pausedForDisconnect = true;
            final activeMessage = current == null
                ? 'Tablet disconnected during installation.'
                : 'Selected device changed during installation.';
            pausedMessage = current == null
                ? 'Paused — tablet disconnected.'
                : 'Paused — selected device changed.';
            outcomes[app.name] = CatalogInstallOutcome(
              CatalogInstallResultStatus.targetChanged,
              message: activeMessage,
            );
            onProgress(
              app,
              WizardAppProgress(
                stage: WizardAppStage.failed,
                message: activeMessage,
              ),
            );
            continue;
          }
          activeTarget = current;
          _activeCatalogKey = app.catalogKey;
          if (!_disposed) notifyListeners();

          final latestApp = availableApps[app.name] ?? app;
          var outcome = await _installSingleCatalogApp(
            activeTarget,
            latestApp,
            onConfirmReinstall: onConfirmReinstall,
            cancelToken: cancelToken,
            onProgress: (progress) => onProgress(app, progress),
          );
          if (outcome.status == CatalogInstallResultStatus.failed &&
              !await _isInstallTargetReachable(activeTarget)) {
            outcome = const CatalogInstallOutcome(
              CatalogInstallResultStatus.targetChanged,
              message: 'Tablet disconnected during installation.',
            );
          }
          outcomes[app.name] = outcome;
          switch (outcome.status) {
            case CatalogInstallResultStatus.installed:
            case CatalogInstallResultStatus.skippedNewerInstalled:
              onProgress(
                app,
                WizardAppProgress(
                  stage: WizardAppStage.installed,
                  downloadPercent: 100,
                  message: outcome.message,
                  installedPackageId:
                      outcome.installedPackageId ?? latestApp.androidPackage,
                ),
              );
            case CatalogInstallResultStatus.canceled:
              onProgress(
                app,
                WizardAppProgress(
                  stage: WizardAppStage.canceled,
                  message: outcome.message ?? 'Installation canceled.',
                ),
              );
            case CatalogInstallResultStatus.targetChanged:
              pausedForDisconnect = true;
              // Still selected means the tablet stopped answering ADB.
              final isDrop =
                  catalogDevice == null ||
                  _isSameInstallTarget(activeTarget, catalogDevice);
              pausedMessage = isDrop
                  ? 'Paused — tablet disconnected.'
                  : 'Paused — selected device changed.';
              onProgress(
                app,
                WizardAppProgress(
                  stage: WizardAppStage.failed,
                  message:
                      outcome.message ??
                      (isDrop
                          ? 'Tablet disconnected during installation.'
                          : 'Selected device changed during installation.'),
                ),
              );
            case CatalogInstallResultStatus.failed:
              onProgress(
                app,
                WizardAppProgress(
                  stage: WizardAppStage.failed,
                  message: outcome.message ?? 'Installation failed.',
                ),
              );
          }
        }
      } finally {
        _activeCatalogKey = null;
        if (catalogDevice != null &&
            _isSameInstallTarget(activeTarget, catalogDevice)) {
          await refreshInstalledApps();
        }
        _setBusy(false);
        completer.complete(outcomes);
      }
    });
    _catalogTail = work.catchError((_) {});
    return completer.future;
  }

  Future<int> _installCatalogApps(
    DeviceModel target,
    List<AppModel> appsToInstall,
    Future<bool> Function(String appName) onConfirmReinstall,
  ) async {
    var installedCount = 0;
    for (final app in appsToInstall) {
      if (_disposed || !_isSameInstallTarget(target, catalogDevice)) break;
      final outcome = await _installSingleCatalogApp(
        target,
        app,
        onConfirmReinstall: onConfirmReinstall,
      );
      if (outcome.isInstalled) {
        installedCount++;
      } else if (outcome.status == CatalogInstallResultStatus.targetChanged ||
          outcome.status == CatalogInstallResultStatus.canceled) {
        break;
      }
    }
    return installedCount;
  }

  bool _isCurrentStreamTarget(DeviceModel target) =>
      !_disposed &&
      !usingLocalDevice &&
      target == selectedDevice &&
      target.transport != 'local';

  void _checkStreamTarget(DeviceModel target) {
    if (!_isCurrentStreamTarget(target)) {
      throw StateError('Reconnect and select the same Peloton to continue.');
    }
  }

  Future<Set<String>> installedStreamIcons(DeviceModel target) async {
    if (!_isCurrentStreamTarget(target) || target.status != 'device') {
      return const {};
    }
    final games = await MoonlightShortcuts.readLauncherGames(
      _adbService,
      target.serial,
    );
    return _isCurrentStreamTarget(target) ? games : const {};
  }

  Future<SavedStreams?> savedStreams(
    DeviceModel target,
    Map<String, String> commands,
  ) async {
    if (isBusy ||
        usingLocalDevice ||
        target != selectedDevice ||
        target.transport == 'local') {
      return null;
    }
    final saved = await SavedStreams.find(
      commands,
      (uuid) => streamShortcuts(target, uuid),
    );
    if (_disposed || usingLocalDevice || target != selectedDevice) return null;
    return saved;
  }

  Future<MoonlightShortcuts> streamShortcuts(DeviceModel target, String uuid) {
    _checkStreamTarget(target);
    return MoonlightShortcuts.read(_adbService, target.serial, uuid);
  }

  /// Ensures Moonlight is installed. A false return means it must be opened
  /// by hand because Android rejected the launcher command.
  Future<bool> prepareMoonlight(DeviceModel target) async {
    _checkStreamTarget(target);
    if (isBusy) throw StateError('Wait for the current device operation.');
    _setBusy(true);
    try {
      const package = 'com.limelight';
      final apps = await _adbService.catalogInstalledApps(target.serial);
      _checkStreamTarget(target);
      final installed = apps.where((a) => a.packageName == package).firstOrNull;
      // Both 12.1 (314) and 12.2 accept the UUID and numeric app ID.
      // Keep existing pairing data, including on an unrecognized build.
      if (installed == null || (installed.versionCode ?? 314) < 314) {
        final app = availableApps.values
            .where(
              (a) =>
                  a.androidPackage == package &&
                  a.recommendationId == 'moonlight',
            )
            .firstOrNull;
        if (app == null) {
          throw StateError(
            isCheckingCatalog
                ? 'Checking the app catalog. Try again when it finishes.'
                : 'No verified Moonlight download for this tablet. Refresh the catalog and check compatibility.',
          );
        }
        if (await _installCatalogApps(target, [app], (_) async => false) != 1) {
          throw StateError(
            'Could not install Moonlight. Check ADB activity for details.',
          );
        }
        if (catalogDevice == target) await refreshInstalledApps();
      }
      _checkStreamTarget(target);
      return await _adbService.launchPackage(target.serial, package);
    } finally {
      _setBusy(false);
    }
  }

  Future<void> installStreamIcons(
    DeviceModel target,
    String uuid,
    Map<String, int> games,
  ) async {
    _checkStreamTarget(target);
    if (isBusy) throw StateError('Wait for the current device operation.');
    if (!RegExp(
          r'^[0-9A-Fa-f]{8}(?:-[0-9A-Fa-f]{4}){3}-[0-9A-Fa-f]{12}$',
        ).hasMatch(uuid) ||
        games.isEmpty ||
        games.entries.any(
          (e) =>
              !SunshineInstall.games.contains(e.key) ||
              e.value < 1 ||
              e.value > 0x7fffffff,
        )) {
      throw const FormatException('Invalid computer or stream ID.');
    }
    const package = MoonlightShortcuts.package;
    // Only allow fixed game names, a validated UUID and positive integers in
    // the shell command. No paths, Web UI credentials or PINs go to Android.
    final command = [
      '-s',
      target.serial,
      'shell',
      'am',
      'broadcast',
      '--include-stopped-packages',
      '--user',
      '0',
      '-n',
      '$package/.Configure',
      '--es',
      'UUID',
      uuid,
      for (final e in games.entries) ...['--ei', e.key, e.value.toString()],
    ];
    _setBusy(true);
    try {
      if (!await MoonlightShortcuts.hasCurrentHelper(
        _adbService,
        target.serial,
      )) {
        _checkStreamTarget(target);
        await _installStreamHelper(target);
      }
      // Enabled aliases do not reveal their previous host. Rebinding the fixed
      // components also repairs stale links without creating duplicate icons.
      _checkStreamTarget(target);
      final reply = await _adbService.runAdbCommand(
        command,
        timeout: const Duration(seconds: 15),
        logOutput: false,
      );
      if (!reply.stdout.toString().contains('OPENPELO_CONFIGURED')) {
        throw StateError(
          'The tablet did not confirm the stream icons. Try again.',
        );
      }
      _onLog(
        'Configured Moonlight icons for ${games.keys.join(', ')}.',
        'info',
      );
    } finally {
      _setBusy(false);
    }
  }

  /// All selected games already have Moonlight pins. Clearing app data alone
  /// leaves Android's enabled launcher aliases behind, so remove only our
  /// verified icon helper for the same user that owns those aliases.
  Future<void> removeStreamIcons(DeviceModel target) async {
    _checkStreamTarget(target);
    if (isBusy) throw StateError('Wait for the current device operation.');
    _setBusy(true);
    try {
      if (!await MoonlightShortcuts.hasCurrentHelper(
        _adbService,
        target.serial,
      )) {
        throw StateError(
          'Could not verify OpenPelo Streams. Remove its icons manually on the tablet.',
        );
      }
      _checkStreamTarget(target);
      final result = await _adbService.uninstallPackageUser0(
        target.serial,
        MoonlightShortcuts.package,
      );
      if (result.trim() != 'Success') {
        throw StateError('Could not remove the old stream icons. Try again.');
      }
      _onLog('Removed the OpenPelo Streams app drawer icons.', 'info');
    } finally {
      _setBusy(false);
    }
  }

  Future<void> _installStreamHelper(DeviceModel target) async {
    final temp = await _localPackages.stagingDirectory();
    try {
      final data = await rootBundle.load('assets/stream-icons.apk');
      final bytes = Uint8List.sublistView(data);
      if (sha256.convert(bytes).toString() != MoonlightShortcuts.helperSha256) {
        throw StateError(
          'OpenPelo Streams failed verification. Reinstall OpenPelo on this computer.',
        );
      }
      final file = await File(
        p.join(temp.path, 'stream-icons.apk'),
      ).writeAsBytes(bytes);
      if (await _checkApkForDevice(
            [file],
            target,
            expectedPackage: MoonlightShortcuts.package,
          ) ==
          null) {
        throw StateError('Cannot verify OpenPelo Streams for this tablet.');
      }
      _checkStreamTarget(target);
      final result = await _adbService.installApk(target.serial, file.path);
      if (result.contains('INSTALL_FAILED_UPDATE_INCOMPATIBLE')) {
        throw StateError(
          'OpenPelo Streams has a different signature. Remove only OpenPelo Streams from the tablet, then try again.',
        );
      }
      if (result != 'Success') {
        throw StateError(
          'Could not install OpenPelo Streams. Check ADB activity for details.',
        );
      }
    } finally {
      await temp.delete(recursive: true);
    }
  }

  Future<bool> installLocalApk(
    Future<bool> Function(String appName) onConfirmReinstall,
  ) async {
    final target = catalogDevice;
    if (target == null || isBusy) return false;

    String? path;
    try {
      path = await pickLocalApk();
    } on PlatformException catch (e) {
      _onLog("Could not open APK picker: ${e.message ?? e.code}", 'error');
      return false;
    } catch (e) {
      _onLog("Could not open APK picker: $e", 'error');
      return false;
    }

    if (path == null) {
      _onLog("Local APK install canceled.", 'info');
      return false;
    }

    if (p.extension(path).toLowerCase() != '.apk') {
      _onLog("Selected file is not an APK: ${p.basename(path)}", 'error');
      return false;
    }

    final apkPath = path;
    if (catalogDevice != target || isBusy) return false;
    _setBusy(true);
    try {
      final filename = p.basename(apkPath);
      final metadata = await _checkApkForDevice([File(apkPath)], target);
      if (metadata == null) return false;
      _onLog("Installing local APK: $filename", 'info');
      _setLocalApkInstall((label: 'Installing $filename…', value: null));
      if (target.transport == 'local') {
        final installed = await _localPackages.installCopy(File(apkPath));
        _onLog(
          installed
              ? 'Successfully installed $filename'
              : 'Installation canceled.',
          'info',
        );
        if (installed) await _applyNetflixFixesIfNeeded(metadata, target);
        return installed;
      }
      String output = await _installApkWithProgress(target, apkPath);

      output = await _resolveInstallConflictIfNeeded(
        output: output,
        appName: filename,
        packageHint: null,
        deviceSerial: target.serial,
        onConfirmReinstall: onConfirmReinstall,
        retryInstall: () => _installApkWithProgress(target, apkPath),
      );

      if (output == 'Success') {
        _onLog("Successfully installed local APK", 'info');
        await _applyNetflixFixesIfNeeded(metadata, target);
        return true;
      } else {
        _onLog("Failed install: $output", 'error');
      }
    } catch (e) {
      _logInstallFailure(e);
    } finally {
      _setLocalApkInstall(null);
      if (catalogDevice == target) await refreshInstalledApps();
      _setBusy(false);
    }
    return false;
  }

  void _setLocalApkInstall(LocalApkInstall? install) {
    if (!_disposed) localApkInstall.value = install;
  }

  /// Shows the copy in the activity log and in [localApkInstall], which turns
  /// indeterminate while Android installs the copied APK.
  Future<String> _installApkWithProgress(
    DeviceModel target,
    String apkPath,
  ) async {
    final filename = p.basename(apkPath);
    final total = await File(apkPath).length();
    DownloadProgress? transfer;
    try {
      return await _adbService.installApkWithProgress(
        target.serial,
        apkPath,
        onBytes: (bytes) {
          var progress = transfer;
          if (progress == null) {
            progress = transfer = DownloadProgress();
            _onLog('Sending $filename', 'upload', progress: progress);
          }
          // Some devices can't report the size, so a percentage waits for it.
          final measured = bytes > 0 && total > 0;
          progress.receive(bytes, measured ? total : null);
          _setLocalApkInstall((
            label: 'Sending $filename to ${target.displayName}…',
            value: measured ? (bytes / total).clamp(0.0, 1.0) : null,
          ));
        },
        onCopied: (success) {
          if (success) transfer?.receive(total);
          transfer?.finish(success);
          transfer = null;
          _setLocalApkInstall((label: 'Installing $filename…', value: null));
        },
      );
    } finally {
      transfer?.finish(false);
    }
  }

  void _logInstallFailure(Object error) {
    final reason = error is PlatformException
        ? [error.message ?? error.code, ?error.details].join(' ')
        : error.toString();
    _onLog('Installation failed: $reason', 'error');
  }

  Future<void> _applyNetflixFixesIfNeeded(
    ApkMetadata metadata,
    DeviceModel target,
  ) async {
    bool isCurrent() => !_disposed && catalogDevice == target;
    if (metadata.packageId != AdbService.netflixPackage || !isCurrent()) return;
    if (target.transport == 'local') {
      _onLog(
        'Netflix fixes require ADB. If this tablet has the Peloton plugin, '
            'connect from another device and use Tools → Enable/Disable Built-in Netflix.',
        'info',
      );
      return;
    }
    // Keep the install target and the batch busy state through the plugin check.
    try {
      await _snapshotBeforeChange(target);
      await _adbService.enableBuiltinNetflix(
        target.serial,
        isTargetCurrent: isCurrent,
      );
    } catch (e) {
      _onLog('Netflix installed, but the Netflix fixes failed: $e', 'error');
    }
  }

  Future<(ApkMetadata?, String?, bool)> _checkApkForDeviceWithReason(
    List<File> files,
    DeviceModel target, {
    String? expectedPackage,
    Iterable<String> splitNames = const [],
  }) async {
    if (!_isSameInstallTarget(target, catalogDevice)) {
      const reason = 'Selected device changed. Installation canceled.';
      _onLog(reason, 'error');
      return (null, reason, true);
    }
    final api = target.apiLevel;
    if (api == null) {
      const reason =
          'Cannot check Android compatibility: device API level is unknown. Reconnect the device.';
      _onLog(reason, 'error');
      return (null, reason, false);
    }
    try {
      final probe = _catalogService.probeService;
      final metadata = splitNames.isEmpty
          ? await probe.inspectFile(files.single)
          : ApkMetadata.combine(expectedPackage!, splitNames, [
              for (final file in files)
                await probe.inspectFile(file, allowSplits: true),
            ]);
      if (expectedPackage != null && metadata.packageId != expectedPackage) {
        final reason = 'Downloaded APK does not match $expectedPackage.';
        _onLog(reason, 'error');
        return (null, reason, false);
      }
      final abis = target.installAbis;
      if (metadata.minSdk > api) {
        final reason =
            'APK requires Android API ${metadata.minSdk}; selected device has API $api.';
        _onLog(reason, 'error');
        return (null, reason, false);
      }
      if (!metadata.supportsDevice(api, abis)) {
        final reason =
            'APK CPU architectures (${metadata.nativeAbis.join(', ')}) do not match the device (${abis.isEmpty ? 'unknown' : abis.join(', ')}).';
        _onLog(reason, 'error');
        return (null, reason, false);
      }
      if (_disposed || !_isSameInstallTarget(target, catalogDevice)) {
        return (null, 'Selected device changed. Installation canceled.', true);
      }
      return (metadata, null, false);
    } catch (error) {
      final reason = 'Could not verify APK compatibility: $error';
      _onLog(reason, 'error');
      return (null, reason, false);
    }
  }

  Future<ApkMetadata?> _checkApkForDevice(
    List<File> files,
    DeviceModel target, {
    String? expectedPackage,
    Iterable<String> splitNames = const [],
  }) async {
    final (metadata, _, _) = await _checkApkForDeviceWithReason(
      files,
      target,
      expectedPackage: expectedPackage,
      splitNames: splitNames,
    );
    return metadata;
  }

  @protected
  Future<String?> pickLocalApk() =>
      Platform.isMacOS ? _pickMacOSApk() : _pickApkWithFilePicker();

  Future<String?> _pickMacOSApk() async {
    try {
      return await _nativeFilePickerChannel.invokeMethod<String>('pickApk');
    } on MissingPluginException {
      return _pickApkWithFilePicker();
    }
  }

  Future<String?> _pickApkWithFilePicker() async {
    final result = await FilePicker.pickFile(
      type: FileType.custom,
      allowedExtensions: ['apk'],
      dialogTitle: 'Select APK to install',
    );
    return result?.path;
  }

  String? recordingSerial;

  Future<bool> toggleRecording() async {
    final serial = recordingSerial ?? selectedDevice?.serial;
    if (serial == null) return false;

    if (isRecording) {
      // Stop recording
      if (_recordingProcess != null) {
        _recordingProcess!.kill(
          ProcessSignal.sigint,
        ); // Send SIGINT to stop gracefully if possible?
        // Screenrecord on android usually stops on SIGINT (CTRL+C).
        // Process.kill uses SIGTERM by default.
        // Let's try sending literal arbitrary signal or just kill.
        _onLog("Stopping recording...", 'info');
        // Wait a bit?
        await Future.delayed(Duration(seconds: 1));
      }
      recordingSerial = null;
      isRecording = false;
      notifyListeners();

      // Pull
      _setBusy(true);
      try {
        final date = DateFormat('yyyyMMdd_HHmmss').format(DateTime.now());
        final filename = "recording_$date.mp4";
        final savePath = p.join(saveLocation, filename);
        await _adbService.pullRecording(serial, savePath);
        _onLog("Recording saved to $savePath", 'info');
        return true;
      } catch (e) {
        _onLog("Failed to save recording: $e", 'error');
      } finally {
        _setBusy(false);
      }
    } else {
      try {
        _recordingProcess = await _adbService.startRecording(serial);
        recordingSerial = serial;
        isRecording = true;
        _onLog("Recording started...", 'info');
        notifyListeners();
        return true;
      } catch (e) {
        _onLog("Failed to start recording: $e", 'error');
      }
    }
    return false;
  }

  Future<bool> takeScreenshot() async {
    if (selectedDevice == null) return false;
    try {
      final date = DateFormat('yyyyMMdd_HHmmss').format(DateTime.now());
      final filename = "screenshot_$date.png";
      final savePath = p.join(saveLocation, filename);
      await _adbService.takeScreenshot(selectedDevice!.serial, savePath);
      _onLog("Screenshot saved to $savePath", 'info');
      return true;
    } catch (e) {
      _onLog("Screenshot failed: $e", 'error');
      return false;
    }
  }

  Future<Uint8List?> getScreenShotBytes() async {
    if (selectedDevice == null) return null;
    return await _adbService.getScreenShotBytes(selectedDevice!.serial);
  }

  ScrcpyService createScreenStream({
    required int maxSize,
    required int bitRate,
  }) {
    final target = selectedDevice;
    if (_disposed || target == null) throw StateError('No device selected.');
    if (isRecording) {
      throw StateError(
        'Stop the basic recording before opening fast streaming.',
      );
    }
    return ScrcpyService(
      adbService: _adbService,
      serial: target.serial,
      maxSize: maxSize,
      maxFps: 30,
      videoBitRate: bitRate,
    );
  }

  void setScreenStreamActive(bool active) {
    _screenStreamActive = active;
  }

  void logScreenActivity(String message, [String tag = 'info']) =>
      _onLog(message, tag);

  Future<String> nextScreenRecordingPath() async {
    final directory = saveLocation.isEmpty
        ? await _defaultSaveLocation()
        : saveLocation;
    await Directory(directory).create(recursive: true);
    final date = DateFormat('yyyyMMdd_HHmmss_SSS').format(DateTime.now());
    return _uniqueLocalPath(p.join(directory, 'peloton_tutorial_$date.mp4'));
  }

  Future<bool> tapScreen(int x, int y) async {
    if (selectedDevice == null) return false;
    return await _adbService.tapScreen(selectedDevice!.serial, x, y);
  }

  Future<bool> swipeScreen(
    int startX,
    int startY,
    int endX,
    int endY, {
    int durationMs = 350,
  }) async {
    if (selectedDevice == null) return false;
    return await _adbService.swipeScreen(
      selectedDevice!.serial,
      startX,
      startY,
      endX,
      endY,
      durationMs: durationMs,
    );
  }

  Future<bool> pressBack() async {
    if (selectedDevice == null) return false;
    return await _adbService.pressKey(selectedDevice!.serial, 4);
  }

  Future<bool> pressHome() async {
    if (selectedDevice == null) return false;
    return await _adbService.pressKey(selectedDevice!.serial, 3);
  }

  Future<bool> pressRecents() async {
    if (selectedDevice == null) return false;
    return await _adbService.pressKey(selectedDevice!.serial, 187);
  }

  /// Prompts for a folder, seeded with the current save location. Returns null
  /// when the user cancels. Does not change the saved default.
  Future<String?> pickDownloadDirectory() async {
    final selected = await FilePicker.getDirectoryPath(
      initialDirectory: saveLocation.isEmpty ? null : saveLocation,
    );
    if (selected == null) return null;
    final dir = Directory(selected);
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return selected;
  }

  Future<void> chooseSaveLocation() async {
    final selected = await pickDownloadDirectory();
    if (selected == null) return;
    _saveLocation = selected;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kSaveLocation, selected);
  }

  Future<List<Map<String, String>>> loadGuide(String filename) async {
    try {
      final jsonString = await rootBundle.loadString(filename);
      final json = jsonDecode(jsonString);
      final List<dynamic> steps = json['steps'];
      return steps
          .map(
            (s) => {
              'title': s['title'].toString(),
              'description': s['description'].toString(),
            },
          )
          .toList();
    } catch (e) {
      _onLog("Error loading guide $filename: $e", 'error');
      return [];
    }
  }

  static bool _isWirelessTimeout(Object error) {
    if (error is TimeoutException) return true;
    if (error is! AdbCommandException ||
        !const {'pair', 'connect'}.contains(error.args.firstOrNull)) {
      return false;
    }
    final output = '${error.result.stderr}\n${error.result.stdout}'
        .toLowerCase();
    // Windows ADB can report only this protocol fault when the pairing
    // socket times out. The server log contains the underlying Winsock error.
    return output.contains(
          "protocol fault (couldn't read status message): no error",
        ) ||
        output.contains('(10060)') ||
        output.contains('timed out') ||
        output.contains('connection timeout');
  }

  static const wirelessApprovalHelp =
      'Unlock the device. If you recognize this computer, accept “Allow USB debugging?” '
      'even over Wi-Fi. No prompt? Check USB debugging in Developer options, '
      'then tap the tile to retry. If Developer options is hidden, open Setup guide '
      'on the home screen.';

  Future<String> retryRememberedWireless(String ip) async {
    if (isBusy ||
        usingLocalDevice ||
        !rememberedWirelessAddresses.contains(ip)) {
      return 'Wireless connection failed for $ip. Scan again and retry.';
    }
    _setBusy(true);
    try {
      final detected = await _checkDevices(silent: true, retryAddress: ip);
      if (detected.any((d) => verifiedWirelessAddressFor(d) == ip)) {
        return 'Connected to $ip.';
      }
      if (detected.any(
        (d) =>
            d.transport == 'wifi' && d.ip == ip && d.status == 'unauthorized',
      )) {
        return 'Wireless connection failed: $ip is unauthorized. $wirelessApprovalHelp';
      }
      return 'Wireless connection failed for $ip. Wake the tablet, check that '
          'both devices are on the same Wi-Fi and turn on Wireless debugging. '
          'Then tap the tile to retry.';
    } finally {
      _setBusy(false);
    }
  }

  Future<String> connectWireless(
    String ip,
    String port,
    String code,
    String connectionPort, {
    void Function()? onPaired,
  }) async {
    _setBusy(true);
    try {
      bool validPort(String value) {
        final port = int.tryParse(value);
        return port != null && port >= 1 && port <= 65535;
      }

      if (ip.isEmpty) {
        throw const FormatException('Enter the target IP address.');
      }
      if (port.isNotEmpty || code.isNotEmpty) {
        if (!validPort(port) || !RegExp(r'^[0-9]{6}$').hasMatch(code)) {
          throw const FormatException(
            'Enter the pairing port and six-digit code together.',
          );
        }
      }
      if ((connectionPort.isNotEmpty || code.isEmpty) &&
          !validPort(connectionPort)) {
        throw const FormatException(
          'Enter the connection port from Wireless debugging, or 5555 for USB-enabled Wi-Fi.',
        );
      }
      if (code.isNotEmpty && port.isNotEmpty) {
        _onLog("Pairing with $ip:$port...", 'info');
        await _adbService.pairDevice(ip, port, code);
        _pairedWirelessAddresses.add(ip);
        _onLog("Pairing succeeded.", 'info');
        onPaired?.call();
        if (connectionPort.isEmpty) {
          return 'Paired. Enter the connection port from the main Wireless debugging screen.';
        }
      }

      final endpoint = '$ip:$connectionPort';
      _onLog("Connecting to $endpoint...", 'info');
      var authenticationFailed = false;
      try {
        await _adbService.connectWifi(ip, port: connectionPort);
      } on AdbCommandException catch (error) {
        final output = '${error.result.stdout}\n${error.result.stderr}'
            .toLowerCase();
        // Wireless debugging can advertise a connection port before pairing.
        // ADB may return only this line, even with exit code zero.
        if (connectionPort != '5555' &&
            output.trim() == 'failed to connect to ${endpoint.toLowerCase()}') {
          _onLog('Wireless connection failed: $error', 'error');
          if (_pairedWirelessAddresses.contains(ip)) {
            return 'Wireless connection failed for $ip. Pairing succeeded. '
                'Keep Wireless debugging on, then tap the device to retry.';
          }
          return 'Wireless connection failed for $ip. To pair, open Wireless debugging → '
              'Pair device with pairing code on the tablet. Leave the six-digit PIN visible. '
              'Tap the matching “Ready to pair” tile and enter the PIN. '
              'If the tile is missing, tap “Scan again”.';
        }
        if (!output.contains('failed to authenticate') &&
            !output.contains('unauthorized')) {
          rethrow;
        }
        authenticationFailed = true;
      }

      // "Already connected" can mean an open socket awaiting approval.
      // Check this exact endpoint before the UI merges duplicate transports.
      await Future.delayed(const Duration(seconds: 2));
      final detected = await _checkDevices();
      final target = detected
          .where((d) => d.transport == 'wifi' && d.serial == endpoint)
          .firstOrNull;
      if (target != null && target.status == 'device') {
        // Save the verified connection port now, even if the app closes
        // before the next background device check.
        await _wirelessConnections.rememberConnected(target);
        return 'Connected to $endpoint.';
      }

      final reason = switch (target?.status ??
          (authenticationFailed ? 'unauthorized' : null)) {
        'unauthorized' => '$endpoint is unauthorized. $wirelessApprovalHelp',
        'offline' =>
          '$endpoint is offline. Wake the device, check Wi-Fi and try again.',
        _ =>
          'ADB could not confirm $endpoint. Check the device and scan again.',
      };
      final failure = 'Wireless connection failed: $reason';
      _onLog(failure, 'error');
      return failure;
    } catch (e) {
      _onLog("Wireless connection failed: $e", 'error');
      if (_isWirelessTimeout(e)) {
        return 'Wireless connection failed: Turn Wi-Fi off and back on in '
            'your Peloton’s settings. If pairing, reopen the pairing dialog '
            'for a new code. Then scan again.';
      }
      return 'Wireless connection failed: $e';
    } finally {
      _setBusy(false);
    }
  }

  /// Enable wireless ADB and verify the USB target on the new transport.
  Future<String?> enableWirelessViaUsb(String serial) async {
    final usb = devices
        .where((d) => d.transport == 'usb' && d.serial == serial)
        .firstOrNull;
    if (usb == null || isBusy || usingLocalDevice) return null;
    _setBusy(true);
    try {
      _onLog("Querying device IP address...", 'info');
      final ip = await _adbService.getDeviceIp(serial);
      if (ip == null || ip.isEmpty) {
        _onLog(
          "Could not determine device IP. Make sure the device is connected to WiFi.",
          'error',
        );
        return null;
      }

      // Restarting adbd can immediately invalidate the USB session.
      _onLog("Switching $serial to TCP/IP mode on port 5555...", 'info');
      await _adbService.connectTcpIp(serial);
      await Future.delayed(const Duration(seconds: 2));

      _onLog("Device IP: $ip. Connecting wirelessly...", 'info');
      await _adbService.connectWifi(ip, port: '5555');

      await Future.delayed(const Duration(seconds: 2));
      final detected = await _checkDevices();
      final confirmed = detected.any(
        (d) =>
            d.status == 'device' &&
            d.transport == 'wifi' &&
            d.serial == '$ip:5555' &&
            (usb.identityKey == null || d.identityKey == usb.identityKey),
      );
      if (!confirmed) {
        _onLog(
          'Could not confirm the USB device at $ip:5555. Keep the cable connected and try again.',
          'error',
        );
        return null;
      }
      _onLog(
        "Wireless connection established. You can now unplug the USB cable.",
        'status',
      );
      return ip;
    } catch (e) {
      _onLog("Failed to enable wireless ADB via USB: $e", 'error');
      return null;
    } finally {
      _setBusy(false);
    }
  }

  /// Run developer option toggles on the selected device.
  /// Returns a map of option name → success/failure.
  Future<Map<String, bool>> enableDeveloperSettings({
    required String serial,
    bool wirelessDebugging = false,
    bool stayAwake = false,
  }) async {
    _setBusy(true);
    final results = <String, bool>{};
    try {
      if (wirelessDebugging) {
        results['Wireless Debugging'] = await _adbService
            .enableWirelessDebugging(serial);
      }
      if (stayAwake) {
        results['Stay Awake While Charging'] = await _adbService
            .enableStayAwake(serial);
      }
    } catch (e) {
      _onLog("Error enabling developer settings: $e", 'error');
    } finally {
      _setBusy(false);
    }
    return results;
  }

  Future<bool> isOriginalPelotonBike() async {
    final device = selectedDevice;
    if (device == null || !device.isPeloton) return false;
    _setBusy(true);
    try {
      return await _adbService.isOriginalPelotonBike(device) ?? false;
    } finally {
      _setBusy(false);
    }
  }

  /// Get installed launchers on the selected device.
  Future<List<Map<String, String>>> getInstalledLaunchers() async {
    if (selectedDevice == null) return [];
    _setBusy(true);
    try {
      return await _adbService.getInstalledLaunchers(selectedDevice!.serial);
    } catch (e) {
      _onLog("Error getting launchers: $e", 'error');
      return [];
    } finally {
      _setBusy(false);
    }
  }

  /// Open the app info settings page for a specific package on the device.
  Future<bool> openAppSettings(String packageName) async {
    if (selectedDevice == null) return false;
    try {
      return await _adbService.openAppSettings(
        selectedDevice!.serial,
        packageName,
      );
    } catch (e) {
      _onLog("Error opening app settings: $e", 'error');
      return false;
    }
  }

  /// Set the default HOME launcher activity on the selected device.
  Future<bool> setDefaultLauncher(String component) async {
    final target = selectedDevice;
    if (target == null) return false;
    _setBusy(true);
    try {
      await _snapshotBeforeChange(target);
      if (selectedDevice != target) return false;
      return await _adbService.setDefaultLauncher(target.serial, component);
    } catch (e) {
      _onLog("Error setting default launcher: $e", 'error');
      return false;
    } finally {
      _setBusy(false);
    }
  }

  /// Get currently resolved default HOME launcher component.
  Future<String?> getDefaultLauncherComponent() async {
    if (selectedDevice == null) return null;
    try {
      return await _adbService.getDefaultLauncherComponent(
        selectedDevice!.serial,
      );
    } catch (e) {
      _onLog("Error getting default launcher: $e", 'error');
      return null;
    }
  }

  /// Set the device display rotation (0-3).
  Future<bool> setRotation(int rotation) async {
    if (selectedDevice == null) return false;
    try {
      return await _adbService.setRotation(selectedDevice!.serial, rotation);
    } catch (e) {
      _onLog("Error setting rotation: $e", 'error');
      return false;
    }
  }

  /// Get the current device display rotation (0-3).
  Future<int> getRotation() async {
    if (selectedDevice == null) return 0;
    try {
      return await _adbService.getRotation(selectedDevice!.serial);
    } catch (_) {
      return 0;
    }
  }

  /// Get whether auto-rotation is enabled on the device.
  Future<bool> getAutoRotation() async {
    if (selectedDevice == null) return false;
    try {
      return await _adbService.getAutoRotation(selectedDevice!.serial);
    } catch (_) {
      return false;
    }
  }

  /// Enable or disable auto-rotation on the device.
  Future<bool> setAutoRotation(bool enabled) async {
    if (selectedDevice == null) return false;
    try {
      return await _adbService.setAutoRotation(selectedDevice!.serial, enabled);
    } catch (e) {
      _onLog("Error setting auto-rotation: $e", 'error');
      return false;
    }
  }

  Future<List<InstalledAppModel>> listInstalledApps({
    bool includeSystemApps = false,
  }) async {
    if (selectedDevice == null) return [];
    _setBusy(true);
    try {
      _onLog(
        includeSystemApps
            ? "Scanning all installed apps..."
            : "Scanning user-installed apps...",
        'info',
      );
      final apps = await _adbService.listInstalledApps(
        selectedDevice!.serial,
        includeSystemApps: includeSystemApps,
      );
      return withCatalogNames(apps, _catalogAppNames);
    } catch (e) {
      _onLog("Error listing installed apps: $e", 'error');
      return [];
    } finally {
      _setBusy(false);
    }
  }

  /// Sizes for [apps] by package name. Empty when the device can't report them.
  Future<Map<String, int>> installedAppSizes(
    List<InstalledAppModel> apps,
  ) async {
    final device = selectedDevice;
    if (device == null || apps.isEmpty) return {};
    try {
      final sizes = await _adbService.getInstalledAppSizes(device.serial, apps);
      return selectedDevice?.serial == device.serial ? sizes : {};
    } catch (e) {
      _onLog("Error reading app sizes: $e", 'error');
      return {};
    }
  }

  /// Checks what Grupetto needs on [target], turning on anything in [fix]
  /// that is off and then reading it back. Null means the tablet changed or
  /// could not be reached, so nothing can be said about it.
  Future<Map<RideCheck, RideCheckState>?> checkRideSetup(
    DeviceModel target, {
    Set<RideCheck> fix = const {},
    void Function(RideCheck item, RideCheckState state)? onResult,
  }) async {
    if (selectedDevice != target || isBusy) return null;
    _setBusy(true);
    try {
      if (!await _isRideTarget(target)) return null;
      final service = RideSetupService(_adbService);
      final results = <RideCheck, RideCheckState>{};
      for (final item in RideCheck.values) {
        var state = await service.check(target, item);
        if (_disposed || selectedDevice != target) return null;
        if (state == RideCheckState.needsFix && fix.contains(item)) {
          if (!await _isRideTarget(target)) return null;
          await service.allow(target, item);
          state = await service.check(target, item);
          if (_disposed || selectedDevice != target) return null;
        }
        results[item] = state;
        onResult?.call(item, state);
        // Without the app there are no permissions to look at.
        if (item == RideCheck.installed && state == RideCheckState.needsFix) {
          break;
        }
      }
      // The tablet may have been unplugged or replaced partway.
      if (!await _isRideTarget(target)) return null;
      for (final entry in results.entries) {
        _onLog(
          'Grupetto setup, ${entry.key.name}: ${entry.value.name}',
          entry.value == RideCheckState.good ? 'info' : 'error',
        );
      }
      return results;
    } catch (e) {
      _onLog("Could not check Grupetto: $e", 'error');
      return null;
    } finally {
      _setBusy(false);
    }
  }

  // A Wi-Fi address can be handed to another tablet between checks.
  Future<bool> _isRideTarget(DeviceModel target) async {
    final identity = target.identityKey;
    final same = identity == null
        ? await _adbService.isDeviceReachable(target.serial)
        : await _adbService.isExpectedDevice(target.serial, identity);
    return same && !_disposed && selectedDevice == target;
  }

  /// Wakes [target] and opens Grupetto on it.
  Future<bool> openGrupetto(DeviceModel target) async {
    if (selectedDevice != target || isBusy) return false;
    _setBusy(true);
    try {
      if (!await _isRideTarget(target)) return false;
      const wakeUp = 224;
      await _adbService.pressKey(target.serial, wakeUp);
      return await _adbService.launchPackage(target.serial, grupettoPackage);
    } finally {
      _setBusy(false);
    }
  }

  /// Whether Grupetto's numbers are on screen, or null if unknown.
  Future<bool?> isGrupettoOverlayRunning(DeviceModel target) async {
    if (selectedDevice != target || !await _isRideTarget(target)) return null;
    return await RideSetupService(_adbService).isOverlayRunning(target);
  }

  Future<bool> launchInstalledApp(String packageName) async {
    if (selectedDevice == null) return false;
    return await _adbService.launchPackage(selectedDevice!.serial, packageName);
  }

  Future<bool> forceStopInstalledApp(String packageName) async {
    if (selectedDevice == null) return false;
    return await _adbService.forceStopPackage(
      selectedDevice!.serial,
      packageName,
    );
  }

  Future<bool> clearInstalledAppData(String packageName) async {
    if (selectedDevice == null) return false;
    _setBusy(true);
    try {
      return await _adbService.clearPackageData(
        selectedDevice!.serial,
        packageName,
      );
    } finally {
      _setBusy(false);
    }
  }

  Future<bool> uninstallInstalledApp(String packageName) async {
    final target = selectedDevice;
    if (target == null || isBusy) return false;
    _setBusy(true);
    try {
      return await _uninstallPackage(target, packageName);
    } finally {
      if (catalogDevice == target) await refreshInstalledApps();
      _setBusy(false);
    }
  }

  Future<bool> _uninstallPackage(DeviceModel target, String packageName) async {
    if (target.transport == 'local') {
      final ok = await _localPackages.uninstall(packageName);
      _onLog(
        ok ? "Uninstalled $packageName" : "Uninstall canceled for $packageName",
        ok ? 'info' : 'error',
      );
      return ok;
    }
    final output = await _adbService.uninstallPackage(
      target.serial,
      packageName,
    );
    final ok = output.contains('Success');
    _onLog(
      ok
          ? "Uninstalled $packageName"
          : "Failed to uninstall $packageName: $output",
      ok ? 'info' : 'error',
    );
    return ok;
  }

  Future<String?> exportInstalledApps(List<InstalledAppModel> apps) async {
    if (apps.isEmpty) return null;
    final date = DateFormat('yyyyMMdd_HHmmss').format(DateTime.now());
    final path = p.join(saveLocation, 'installed_apps_$date.txt');
    final file = File(path);
    final lines = apps
        .map((app) {
          final type = app.isSystemApp ? 'system' : 'user';
          return '${app.label}\t${app.packageName}\t$type';
        })
        .join('\n');
    await file.writeAsString('Label\tPackage\tType\n$lines\n');
    _onLog("Installed app list exported to $path", 'info');
    return path;
  }

  Future<Map<String, bool>> setBuiltinNetflixEnabled(bool enabled) async {
    final target = selectedDevice;
    if (target == null) return {};
    _setBusy(true);
    try {
      await _snapshotBeforeChange(target);
      if (selectedDevice != target) return {};
      _onLog(
        enabled
            ? "Applying built-in Netflix support..."
            : "Restoring built-in Netflix defaults...",
        'info',
      );
      return enabled
          ? await _adbService.enableBuiltinNetflix(target.serial)
          : await _adbService.disableBuiltinNetflix(target.serial);
    } catch (e) {
      _onLog("Error updating built-in Netflix support: $e", 'error');
      return {};
    } finally {
      _setBusy(false);
    }
  }

  Future<List<Map<String, String>>> scanForWirelessDevices({int? port}) async {
    _setBusy(true);
    List<Map<String, String>> devices = [];
    try {
      _onLog("Scanning for wireless devices (mDNS)...", 'info');
      devices = await _adbService.getMdnsServices();

      // If mDNS scan fails to find devices or if a port is explicitly requested (scan specific mode)
      // We scan the local subnet.
      // Note: mDNS usually finds the pairing service (port ~30000-45000) or connect service (5555).
      // If empty, let's try to scan port 5555 on the subnet.

      if (devices.isEmpty || port != null) {
        int targetPort = port ?? 5555;
        _onLog("Scanning subnet for port $targetPort...", 'info');
        List<String> foundIps = await _adbService.scanNetworkForPort(
          targetPort,
        );
        for (var ip in foundIps) {
          devices.add({
            'name': 'Scanned Device ($ip)',
            'ip': ip,
            'port': targetPort.toString(),
          });
        }
      } else {
        _onLog("Found ${devices.length} devices.", 'info');
      }
      // Approval changes the ADB state without changing mDNS records.
      await _checkDevices(silent: true);
      return devices;
    } catch (e) {
      _onLog("Scan error: $e", 'error');
      return devices;
    } finally {
      _setBusy(false);
    }
  }

  Future<List<String>> scanPelotonPackages() async {
    if (selectedDevice == null) return [];
    _setBusy(true);
    try {
      _onLog("Scanning for Peloton packages...", 'info');
      final allPackages = await _adbService.listPackages(
        selectedDevice!.serial,
      );

      // Filter logic from python script:
      // 'peloton' in name AND not 'affernet' AND not 'input' AND not 'sensor'
      // com.onepeloton.location is the tablet's network location source. Apps
      // such as Hulu can't find the tablet without it.
      final pelotonPackages = allPackages.where((pkg) {
        final lower = pkg.toLowerCase();
        return lower.contains('peloton') &&
            !lower.contains('affernet') &&
            !lower.contains('input') &&
            !lower.contains('location') &&
            !lower.contains('sensor');
      }).toList();

      pelotonPackages.sort();
      return pelotonPackages;
    } catch (e) {
      _onLog("Scan failed: $e", 'error');
      return [];
    } finally {
      _setBusy(false);
    }
  }

  Future<Map<String, int>> uninstallPelotonPackages(
    List<String> packages,
  ) async {
    final target = selectedDevice;
    if (target == null) return {'success': 0, 'fail': 0};

    _setBusy(true);

    int success = 0;
    int fail = 0;

    try {
      await _snapshotBeforeChange(target);
      for (final pkg in packages) {
        if (selectedDevice != target) break;
        _onLog("Uninstalling $pkg...", 'info');
        String output = await _adbService.uninstallPackage(target.serial, pkg);

        if (output.contains('Success')) {
          success++;
          _onLog("Successfully uninstalled $pkg", 'status');
        } else {
          _onLog(
            "Standard uninstall failed, trying user 0 override...",
            'info',
          );
          if (selectedDevice != target) break;
          output = await _adbService.uninstallPackageUser0(target.serial, pkg);
          if (output.contains('Success')) {
            success++;
            _onLog("Successfully uninstalled $pkg (user 0)", 'status');
          } else {
            fail++;
            _onLog("Failed to uninstall $pkg: $output", 'error');
          }
        }
      }
    } catch (e) {
      _onLog("Batch uninstall error: $e", 'error');
    } finally {
      _setBusy(false);
    }

    return {'success': success, 'fail': fail};
  }

  // ---------------------------------------------------------------------------
  // File manager
  // ---------------------------------------------------------------------------

  Future<List<DeviceFileEntry>> listDeviceFiles(
    String deviceSerial,
    String path,
  ) async {
    return await _adbService.listDirectory(deviceSerial, path);
  }

  static const largeFileBytes = 10 * 1024 * 1024;

  Future<List<DeviceFileEntry>> findLargeFiles(String deviceSerial) =>
      _adbService.findLargeFiles(deviceSerial, minBytes: largeFileBytes);

  /// Lets the user pick local files and pushes them into [remoteDir].
  /// Returns the number of files uploaded successfully, or null if the picker
  /// was cancelled.
  Future<int?> uploadFilesToDevice(
    String deviceSerial,
    String remoteDir, {
    void Function(int done, int total, String name)? onProgress,
  }) async {
    final picked = await FilePicker.pickFiles(
      dialogTitle: 'Select files to upload',
    );
    final paths = picked.map((f) => f.path).whereType<String>().toList();
    if (paths.isEmpty) return null;

    _setBusy(true);
    var success = 0;
    try {
      for (var i = 0; i < paths.length; i++) {
        final name = p.basename(paths[i]);
        onProgress?.call(i, paths.length, name);
        try {
          await _adbService.pushFile(deviceSerial, paths[i], remoteDir);
          _onLog("Uploaded $name to $remoteDir", 'info');
          success++;
        } catch (e) {
          _onLog("Failed to upload $name: $e", 'error');
        }
      }
    } finally {
      _setBusy(false);
    }
    return success;
  }

  /// Lets the user pick a local folder and recreates it, including nested
  /// subfolders, inside [remoteDir]. Existing device folders are merged into;
  /// existing device files are never overwritten. Returns null if the picker
  /// was cancelled.
  Future<FolderUploadResult?> uploadFolderToDevice(
    String deviceSerial,
    String remoteDir, {
    void Function(int done, int total, String name)? onProgress,
  }) async {
    final picked = await FilePicker.getDirectoryPath(
      dialogTitle: 'Select a folder to upload',
    );
    if (picked == null) return null;

    final localRoot = p.normalize(p.absolute(picked));
    final name = p.basename(localRoot);
    if (name.isEmpty || p.rootPrefix(localRoot) == localRoot) {
      _onLog(
        "Cannot upload $picked: pick a folder, not a drive root.",
        'error',
      );
      return FolderUploadResult(name: picked, uploaded: 0, total: 0, ok: false);
    }
    final remoteRoot = joinRemotePath(remoteDir, name);

    _setBusy(true);
    try {
      final directories = <String>[];
      final files = <String>[];
      try {
        await for (final entity in Directory(localRoot).list(recursive: true)) {
          if (entity is Directory) {
            directories.add(entity.path);
          } else if (entity is File) {
            files.add(entity.path);
          } else {
            _onLog("Skipped unreadable link ${entity.path}", 'error');
          }
        }
      } catch (e) {
        _onLog("Could not read $localRoot: $e", 'error');
        return FolderUploadResult(name: name, uploaded: 0, total: 0, ok: false);
      }
      directories.sort();
      files.sort();

      // Create every folder up front so empty ones are kept too.
      if (!await _adbService.makeDirectory(deviceSerial, remoteRoot)) {
        _onLog("Failed to create folder $remoteRoot", 'error');
        return FolderUploadResult(
          name: name,
          uploaded: 0,
          total: files.length,
          ok: false,
        );
      }
      var failedFolders = 0;
      for (final directory in directories) {
        final remote = remotePathForLocalEntry(
          localRoot,
          directory,
          remoteRoot,
        );
        if (!await _adbService.makeDirectory(deviceSerial, remote)) {
          failedFolders++;
          _onLog("Failed to create folder $remote", 'error');
        }
      }

      var success = 0;
      for (var i = 0; i < files.length; i++) {
        final relative = p.relative(files[i], from: localRoot);
        onProgress?.call(i, files.length, relative);
        try {
          final remoteParent = remotePathForLocalEntry(
            localRoot,
            p.dirname(files[i]),
            remoteRoot,
          );
          await _adbService.pushFile(deviceSerial, files[i], remoteParent);
          success++;
        } catch (e) {
          _onLog("Failed to upload $relative: $e", 'error');
        }
      }
      _onLog(
        "Uploaded $success of ${files.length} files from $name to $remoteRoot"
        "${failedFolders > 0 ? ' ($failedFolders folder${failedFolders == 1 ? '' : 's'} not created)' : ''}",
        success == files.length && failedFolders == 0 ? 'info' : 'error',
      );
      return FolderUploadResult(
        name: name,
        uploaded: success,
        total: files.length,
        failedFolders: failedFolders,
        ok: true,
      );
    } finally {
      _setBusy(false);
    }
  }

  /// Pulls [entry] into [destination], or the save location when omitted.
  /// Returns the local path on success.
  Future<String?> downloadDeviceEntry(
    String deviceSerial,
    DeviceFileEntry entry, {
    String? destination,
  }) async {
    final root = destination ?? saveLocation;
    if (root.isEmpty) return null;
    _setBusy(true);
    try {
      final localPath = _uniqueLocalPath(safeLocalEntryPath(root, entry.name));
      await _adbService.pullEntry(deviceSerial, entry.path, localPath);
      _onLog("Downloaded ${entry.name} to $localPath", 'info');
      return localPath;
    } catch (e) {
      _onLog("Failed to download ${entry.name}: $e", 'error');
      return null;
    } finally {
      _setBusy(false);
    }
  }

  String _uniqueLocalPath(String path) {
    if (!File(path).existsSync() && !Directory(path).existsSync()) return path;
    final dir = p.dirname(path);
    final base = p.basenameWithoutExtension(path);
    final ext = p.extension(path);
    for (var i = 1; ; i++) {
      final candidate = p.join(dir, '${base}_$i$ext');
      if (!File(candidate).existsSync() && !Directory(candidate).existsSync()) {
        return candidate;
      }
    }
  }

  Future<bool> createDeviceFolder(
    String deviceSerial,
    String parentDir,
    String name,
  ) async {
    final path = joinRemotePath(parentDir, name);
    final ok = await _adbService.makeDirectory(deviceSerial, path);
    _onLog(
      ok ? "Created folder $path" : "Failed to create folder $path",
      ok ? 'info' : 'error',
    );
    return ok;
  }

  Future<bool> renameDeviceEntry(
    String deviceSerial,
    DeviceFileEntry entry,
    String newName,
  ) async {
    final target = joinRemotePath(parentRemotePath(entry.path), newName);
    final ok = await _adbService.renameEntry(deviceSerial, entry.path, target);
    _onLog(
      ok
          ? "Renamed ${entry.name} to $newName"
          : "Failed to rename ${entry.name}",
      ok ? 'info' : 'error',
    );
    return ok;
  }

  Future<bool> deleteDeviceEntry(
    String deviceSerial,
    DeviceFileEntry entry,
  ) async {
    _setBusy(true);
    try {
      final ok = await _adbService.deleteEntry(deviceSerial, entry.path);
      _onLog(
        ok ? "Deleted ${entry.path}" : "Failed to delete ${entry.path}",
        ok ? 'info' : 'error',
      );
      return ok;
    } finally {
      _setBusy(false);
    }
  }

  /// Reveals [path] in the host file browser, defaulting to the save location.
  Future<void> openSaveLocation({String? path}) async {
    final target = path ?? _saveLocation;
    if (target == null || target.isEmpty) return;
    if (!Platform.isWindows && !Platform.isMacOS && !Platform.isLinux) {
      _onLog('Opening a save folder requires desktop OpenPelo.', 'error');
      return;
    }
    final opener = Platform.isWindows
        ? 'explorer'
        : Platform.isMacOS
        ? 'open'
        : 'xdg-open';
    try {
      await Process.run(opener, [target]);
    } on ProcessException catch (error) {
      _onLog('Could not open the save folder: $error', 'error');
    }
  }

  @override
  void dispose() {
    _disposed = true;
    localApkInstall.dispose();
    mcp.dispose();
    _wirelessConnections.dispose();
    _heartbeatTimer?.cancel();
    _recordingProcess?.kill();
    _catalogTimer?.cancel();
    _catalogGeneration++;
    _resourcesGeneration++;
    _catalogService.probeService.close();
    super.dispose();
  }
}

/// Outcome of [AppProvider.uploadFolderToDevice].
class FolderUploadResult {
  const FolderUploadResult({
    required this.name,
    required this.uploaded,
    required this.total,
    required this.ok,
    this.failedFolders = 0,
  });

  /// Name of the uploaded folder.
  final String name;

  /// Files pushed successfully, out of [total] found in the folder.
  final int uploaded;
  final int total;

  /// Subfolders that could not be created on the device.
  final int failedFolders;

  /// False when the folder could not be read or created on the device.
  final bool ok;
}
