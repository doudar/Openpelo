import 'package:flutter/material.dart';

import '../models/device_model.dart';
import '../models/device_resources.dart';

/// A concise, read-only summary of the currently selected Android device.
class DeviceCapabilitiesTile extends StatelessWidget {
  final DeviceModel device;
  final DeviceResources resources;
  final bool refreshing;
  final VoidCallback? onRefresh;

  const DeviceCapabilitiesTile({
    super.key,
    required this.device,
    this.resources = const DeviceResources(),
    this.refreshing = false,
    this.onRefresh,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final abis = device.supportedAbis;
    final cpu =
        device.cpuDescription ??
        (abis.isNotEmpty ? abis.join(', ') : device.abi ?? 'Not reported');
    final totalRam = resources.ramTotalBytes;
    final freeRam = resources.ramAvailableBytes;
    final storage = resources.storageTotalBytes;
    final used = resources.storageUsedBytes;
    final available = resources.storageAvailableBytes;
    final wireless = device.transport == 'wifi';
    final endpoint = device.ip == null
        ? ''
        : ' · ${device.ip}${device.port == null ? '' : ':${device.port}'}';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SelectableText(
                    device.name ?? device.serial,
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                      letterSpacing: -0.2,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Row(
                    children: [
                      Container(
                        width: 9,
                        height: 9,
                        decoration: const BoxDecoration(
                          color: Color(0xFF0E9F78),
                          shape: BoxShape.circle,
                        ),
                      ),
                      const SizedBox(width: 7),
                      Expanded(
                        child: Text(
                          wireless ? 'Wi-Fi$endpoint' : 'USB',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colors.onSurfaceVariant,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            if (refreshing)
              const Padding(
                padding: EdgeInsets.all(11),
                child: SizedBox.square(
                  dimension: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
              )
            else
              IconButton(
                onPressed: onRefresh,
                tooltip: 'Refresh device details',
                icon: const Icon(Icons.refresh_rounded, size: 19),
              ),
          ],
        ),
        const Divider(height: 26),
        _Detail(
          label: 'Android',
          value: [
            device.androidVersion ?? 'Not reported',
            if (device.apiLevel != null) 'API ${device.apiLevel}',
          ].join(' · '),
        ),
        const SizedBox(height: 7),
        _Detail(label: 'CPU', value: cpu),
        if (device.cpuDescription != null && abis.isNotEmpty) ...[
          const SizedBox(height: 7),
          _Detail(label: 'ABIs', value: abis.join(', ')),
        ],
        const SizedBox(height: 7),
        _Detail(
          label: 'Max clock',
          value: resources.cpuMaxKhz == null
              ? _missing
              : '${(resources.cpuMaxKhz! / 1000000).toStringAsFixed(2)} GHz',
        ),
        const Divider(height: 26),
        _Usage(
          label: 'RAM',
          summary: totalRam == null ? _missing : '${_bytes(totalRam)} total',
          detail: freeRam == null ? null : '${_bytes(freeRam)} available',
          fraction: totalRam == null || totalRam <= 0 || freeRam == null
              ? null
              : 1 - freeRam / totalRam,
          color: const Color(0xFF5866D9),
        ),
        const SizedBox(height: 14),
        Tooltip(
          message: 'Storage used by apps and user data on /data.',
          child: _Usage(
            label: 'Storage',
            summary: storage == null ? _missing : '${_bytes(storage)} total',
            detail: storage == null
                ? null
                : '${used == null ? 'Unknown' : _bytes(used)} used  ·  '
                      '${available == null ? 'Unknown' : _bytes(available)} available',
            fraction: storage == null || storage <= 0 || used == null
                ? null
                : used / storage,
            color: const Color(0xFF0C998D),
          ),
        ),
      ],
    );
  }

  String get _missing => refreshing ? 'Reading…' : 'Not reported';

  String _bytes(int bytes) {
    if (bytes >= 1024 * 1024 * 1024) {
      return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(1)} GiB';
    }
    return '${(bytes / (1024 * 1024)).toStringAsFixed(0)} MiB';
  }
}

class _Detail extends StatelessWidget {
  const _Detail({required this.label, required this.value});
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Flexible(
          flex: 2,
          fit: FlexFit.tight,
          child: Text(
            label,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
              fontSize: 13,
            ),
          ),
        ),
        const SizedBox(width: 6),
        Expanded(
          flex: 5,
          child: Text(
            value,
            textAlign: TextAlign.end,
            style: theme.textTheme.bodyMedium?.copyWith(
              fontWeight: FontWeight.w600,
              fontSize: 13,
            ),
          ),
        ),
      ],
    );
  }
}

class _Usage extends StatelessWidget {
  const _Usage({
    required this.label,
    required this.summary,
    required this.detail,
    required this.fraction,
    required this.color,
  });

  final String label;
  final String summary;
  final String? detail;
  final double? fraction;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _Detail(label: label, value: summary),
        if (fraction != null) ...[
          const SizedBox(height: 6),
          LinearProgressIndicator(
            value: fraction!.clamp(0, 1),
            semanticsLabel: '$label used',
            borderRadius: BorderRadius.circular(4),
            minHeight: 6,
            color: color,
            backgroundColor: theme.colorScheme.surfaceContainerHigh,
          ),
        ],
        if (detail != null) ...[
          const SizedBox(height: 4),
          Text(
            detail!,
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ],
    );
  }
}
