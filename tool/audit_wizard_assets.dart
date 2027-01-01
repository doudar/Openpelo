import 'dart:convert';
import 'dart:io';

const _requiredFiles = <String>[
  'welcome_hero.webp',
  'peloton_ports_comparison.webp',
  'step1_device_settings.webp',
  'step1_build_number.webp',
  'step1_usb_debugging.webp',
  'step2_authorize_prompt.webp',
];

const _maxTotalBytes = 8 * 1024 * 1024; // 8 MB total budget
const _maxSingleAssetBytes = 800 * 1024; // 800 KB per capture/diagram

bool _hasWebpHeader(List<int> bytes) {
  if (bytes.length < 12) return false;
  final riff = ascii.decode(bytes.sublist(0, 4), allowInvalid: true);
  final webp = ascii.decode(bytes.sublist(8, 12), allowInvalid: true);
  return riff == 'RIFF' && webp == 'WEBP';
}

void main(List<String> args) {
  final enforceVerifiedCaptures = args.contains('--release');
  final dir = Directory('assets/wizard');
  if (!dir.existsSync()) {
    stderr.writeln('ERROR: assets/wizard directory does not exist.');
    exitCode = 1;
    return;
  }

  final manifestFile = File('assets/wizard/manifest.json');
  if (!manifestFile.existsSync()) {
    stderr.writeln('ERROR: assets/wizard/manifest.json is missing.');
    exitCode = 1;
    return;
  }

  final manifest =
      jsonDecode(manifestFile.readAsStringSync()) as Map<String, dynamic>;
  final entries = {
    for (final item in (manifest['assets'] as List<dynamic>? ?? const []))
      (item as Map<String, dynamic>)['file'] as String: item,
  };

  var totalBytes = 0;
  var hasErrors = false;
  final placeholders = <String>[];

  for (final name in _requiredFiles) {
    final file = File('assets/wizard/$name');
    if (!file.existsSync()) {
      stderr.writeln('ERROR: Missing required wizard asset: $name');
      hasErrors = true;
      continue;
    }
    final bytes = file.readAsBytesSync();
    if (!_hasWebpHeader(bytes)) {
      stderr.writeln('ERROR: Invalid WebP header in assets/wizard/$name');
      hasErrors = true;
    }
    if (bytes.length > _maxSingleAssetBytes) {
      stderr.writeln(
        'ERROR: $name is ${(bytes.length / 1024).toStringAsFixed(1)} KB '
        '(exceeds ${(_maxSingleAssetBytes / 1024).toStringAsFixed(0)} KB per-asset limit).',
      );
      hasErrors = true;
    }
    totalBytes += bytes.length;

    final meta = entries[name];
    if (meta == null) {
      stderr.writeln('ERROR: $name is not listed in manifest.json.');
      hasErrors = true;
    } else {
      final source = meta['source'] as String? ?? 'unknown';
      stdout.writeln(
        '  ✓ $name (${(bytes.length / 1024).toStringAsFixed(1)} KB) — source: $source',
      );
      if (source == 'placeholder') {
        placeholders.add(name);
      }
    }
  }

  stdout.writeln(
    '\nTotal assets/wizard/ WebP size: ${(totalBytes / 1024).toStringAsFixed(1)} KB '
    '/ ${(_maxTotalBytes / (1024 * 1024)).toStringAsFixed(1)} MB budget.',
  );

  if (totalBytes > _maxTotalBytes) {
    stderr.writeln('ERROR: Total wizard assets exceed 8 MB budget.');
    hasErrors = true;
  }

  if (placeholders.isNotEmpty) {
    stdout.writeln(
      '\nRELEASE GATE NOTICE: ${placeholders.length} tablet UI capture(s) currently use '
      'development placeholders (${placeholders.join(', ')}).\n'
      'Import real Peloton captures via tool/wizard_assets/import_peloton_captures.py '
      'before tagging a release.',
    );
    if (enforceVerifiedCaptures) {
      stderr.writeln(
        'ERROR: --release specified while placeholder captures remain.',
      );
      hasErrors = true;
    }
  }

  if (hasErrors) {
    exitCode = 1;
  }
}
