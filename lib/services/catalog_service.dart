import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/app_model.dart';
import '../models/device_model.dart';
import 'apk_probe_service.dart';

class CatalogSnapshot {
  final Map<String, AppModel> verifiedApps;
  final Map<String, String> unavailable;
  const CatalogSnapshot(this.verifiedApps, this.unavailable);

  Map<String, AppModel> forDevice(DeviceModel device) {
    final api = device.apiLevel;
    if (api == null) return {};
    final abis = device.installAbis;
    final compatible = [
      for (final entry in verifiedApps.entries)
        if (entry.value.metadata!.supportsDevice(api, abis)) entry,
    ];
    // Only explicitly grouped variants are exclusive. QZ builds, for
    // example, share a package but serve different pieces of equipment.
    // Within a variantGroup, pick the highest recommendationPriority,
    // breaking ties by catalog insertion order.
    final groupWinners = <String, String>{};
    final groupPriority = <String, int>{};
    for (final entry in compatible) {
      final group = entry.value.variantGroup;
      if (group == null) continue;
      final currentPriority = groupPriority[group];
      if (currentPriority == null ||
          entry.value.recommendationPriority > currentPriority) {
        groupPriority[group] = entry.value.recommendationPriority;
        groupWinners[group] = entry.key;
      }
    }
    return {
      for (final entry in compatible)
        if (entry.value.variantGroup == null ||
            groupWinners[entry.value.variantGroup] == entry.key)
          entry.key: entry.value,
    };
  }
}

/// Revalidates once per day, with a one-hour retry for unavailable sources.
/// Only ZIP metadata and the manifest are transferred by the probe service.
class CatalogService {
  static const _cacheKey = 'apk_catalog_probe_v3';
  static const refreshInterval = Duration(hours: 24);
  static const retryInterval = Duration(hours: 1);
  final ApkProbeService probeService;
  final DateTime Function() _now;
  final Map<String, _CachedProbe> _cache = {};
  Future<void>? _restore;
  Future<CatalogSnapshot>? _inFlight;

  CatalogService({ApkProbeService? probeService, DateTime Function()? now})
    : probeService = probeService ?? ApkProbeService(),
      _now = now ?? DateTime.now;

  String _cacheKeyFor(AppModel app) => jsonEncode([
    app.url,
    app.assetName,
    app.assetPattern,
    app.sha256,
    if (app.splits.isNotEmpty) ...[app.packageId, app.splits],
  ]);

  Future<CatalogSnapshot> refresh(
    Iterable<AppModel> sources, {
    required Future<CatalogDownload> Function(AppModel) resolveUrl,
    bool force = false,
  }) async {
    final pending = _inFlight;
    if (pending != null) {
      final result = await pending;
      if (!force) return result;
    }
    final work = _refresh(sources.toList(), resolveUrl, force);
    _inFlight = work;
    try {
      return await work;
    } finally {
      if (identical(_inFlight, work)) _inFlight = null;
    }
  }

  Future<void> _restoreCache() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final text = prefs.getString(_cacheKey);
      if (text == null) return;
      final data = jsonDecode(text) as Map<String, dynamic>;
      for (final entry in data.entries) {
        try {
          _cache[entry.key] = _CachedProbe.fromJson(
            entry.value as Map<String, dynamic>,
          );
        } catch (_) {
          // A corrupt entry must not prevent checking other sources.
        }
      }
    } catch (_) {
      // Cache is optional. Probe normally if storage is unavailable.
    }
  }

  Future<CatalogSnapshot> _refresh(
    List<AppModel> sources,
    Future<CatalogDownload> Function(AppModel) resolveUrl,
    bool force,
  ) async {
    await (_restore ??= _restoreCache());
    final verified = <String, AppModel>{};
    final unavailable = <String, String>{};
    var next = 0;
    Future<void> worker() async {
      while (next < sources.length) {
        final app = sources[next++];
        final key = _cacheKeyFor(app);
        var cached = _cache[key];
        final age = cached == null ? null : _now().difference(cached.checkedAt);
        final ttl = cached?.result == null ? retryInterval : refreshInterval;
        if (force || age == null || age.isNegative || age >= ttl) {
          try {
            final download = await resolveUrl(app);
            final uri = Uri.parse(download.url);
            if (uri.scheme != 'https') {
              throw const FormatException('APK source must use HTTPS.');
            }
            final result = await probeService.probeCatalog(
              app,
              uri,
              previous:
                  cached?.downloadUrl == download.url &&
                      cached?.releaseSha256 == download.sha256
                  ? cached?.result
                  : null,
            );
            cached = _CachedProbe(
              _now(),
              download.url,
              result,
              null,
              releaseSha256: download.sha256,
            );
          } catch (error) {
            // Never keep an unavailable/stale APK marked installable.
            cached = _CachedProbe(_now(), null, null, error.toString());
          }
          _cache[key] = cached;
        }
        final result = cached!.result;
        if (result != null && cached.downloadUrl != null) {
          // The same cached APK can be used by entries with different IDs.
          final mismatch = app.packageMismatch(result.metadata);
          if (mismatch != null) {
            unavailable[app.name] = mismatch;
            continue;
          }
          verified[app.name] = app.withProbe(
            result.metadata,
            cached.downloadUrl!,
            releaseSha256: cached.releaseSha256,
          );
        } else {
          unavailable[app.name] = cached.error ?? 'Could not verify this APK.';
        }
      }
    }

    await Future.wait(
      List.generate(sources.length.clamp(0, 3), (_) => worker()),
    );
    final activeKeys = sources.map(_cacheKeyFor).toSet();
    _cache.removeWhere((key, _) => !activeKeys.contains(key));
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        _cacheKey,
        jsonEncode(_cache.map((key, value) => MapEntry(key, value.toJson()))),
      );
    } catch (_) {
      // Continue with the in-memory cache.
    }
    return CatalogSnapshot({
      for (final app in sources)
        if (verified.containsKey(app.name)) app.name: verified[app.name]!,
    }, unavailable);
  }
}

class _CachedProbe {
  final DateTime checkedAt;
  final String? downloadUrl;
  final ApkProbeResult? result;
  final String? error;
  final String? releaseSha256;
  const _CachedProbe(
    this.checkedAt,
    this.downloadUrl,
    this.result,
    this.error, {
    this.releaseSha256,
  });

  Map<String, dynamic> toJson() => {
    'checkedAt': checkedAt.toUtc().toIso8601String(),
    'downloadUrl': downloadUrl,
    'releaseSha256': releaseSha256,
    'result': result?.toJson(),
    'error': error,
  };

  factory _CachedProbe.fromJson(Map<String, dynamic> json) => _CachedProbe(
    DateTime.parse(json['checkedAt'] as String),
    json['downloadUrl'] as String?,
    json['result'] == null
        ? null
        : ApkProbeResult.fromJson(json['result'] as Map<String, dynamic>),
    json['error'] as String?,
    releaseSha256: json['releaseSha256'] as String?,
  );
}
