import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

/// A single mutable activity line. Only its log row repaints as bytes arrive.
class DownloadProgress extends ValueNotifier<String> {
  DownloadProgress({int? totalBytes}) : _total = totalBytes, super('') {
    _render();
  }

  final _clock = Stopwatch()..start();
  int? _total;
  int _bytes = 0;
  int _lastBytes = 0;
  int _lastMicros = 0;

  void receive(int bytes, [int? total]) {
    _bytes = bytes;
    final hasNewTotal = total != null && total > 0 && _total != total;
    if (hasNewTotal) _total = total;
    if (hasNewTotal ||
        _lastBytes == 0 && bytes > 0 ||
        _clock.elapsedMicroseconds - _lastMicros >= 250000) {
      _render();
    }
  }

  void finish(bool success) {
    _clock.stop();
    _render(success: success);
  }

  void _render({bool? success}) {
    final elapsed = _clock.elapsedMicroseconds;
    // Show the recent rate in flight and the transfer average on completion.
    final duration = success == null ? elapsed - _lastMicros : elapsed;
    final delta = success == null ? _bytes - _lastBytes : _bytes;
    final speed = duration > 0
        ? delta * Duration.microsecondsPerSecond ~/ duration
        : 0;
    _lastMicros = elapsed;
    _lastBytes = _bytes;

    final total = _total;
    final percent = success == true
        ? 100
        : total != null && total > 0
        ? (_bytes * 100 ~/ total).clamp(0, 99)
        : null;
    final bar = ('█' * ((percent ?? 0) ~/ 5)).padRight(20);
    final amount = percent == null
        ? _size(_bytes)
        : '${percent.toString().padLeft(3)}%';
    value =
        '[$bar] $amount ${_size(speed)}/s${success == false ? ' failed' : ''}';
  }

  static String _size(int bytes) {
    if (bytes < 1000) return '$bytes B';
    final (divisor, unit) = bytes < 1000000 ? (1000, 'kB') : (1000000, 'MB');
    final size = bytes / divisor;
    return '${size.toStringAsFixed(size < 10 ? 1 : 0)} $unit';
  }
}

/// curl writes the body straight to disk and sends response headers to stdout
/// (--dump-header -). Ignore redirect sizes and never log response headers.
Future<(int, String)> monitorCurlDownload(
  Process process,
  File file,
  void Function(int, int?) receive,
) async {
  int? total;
  final headers = process.stdout
      .transform(latin1.decoder)
      .transform(const LineSplitter())
      .forEach((line) {
        if (line.startsWith('HTTP/')) {
          total = null;
        } else if (line.toLowerCase().startsWith('content-length:')) {
          total = int.tryParse(line.substring('content-length:'.length).trim());
        }
      });
  final errors = process.stderr
      .transform(const Utf8Decoder(allowMalformed: true))
      .join();
  final sampler = Timer.periodic(const Duration(milliseconds: 250), (
    timer,
  ) async {
    final stat = await file.stat();
    if (timer.isActive && stat.type == FileSystemEntityType.file) {
      receive(stat.size, total);
    }
  });
  try {
    final (code, error, _) = await (process.exitCode, errors, headers).wait;
    return (code, error);
  } finally {
    sampler.cancel();
  }
}
