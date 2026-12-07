import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openpelo/services/desktop_update.dart';

void main() {
  final bytes = [1, 2, 3];
  final digest = 'sha256:${sha256.convert(bytes)}';
  Map<String, Object> asset(DesktopPackage package) => {
    'name': package.filename,
    'browser_download_url':
        'https://github.com/doudar/Openpelo/releases/download/v1.0.85/${package.filename}',
    'size': bytes.length,
    'digest': digest,
  };
  final release = {
    'tag_name': 'v1.0.85',
    'assets': DesktopPackage.values.map(asset).toList(),
  };

  test(
    'selects the official Android and desktop assets from the same release',
    () {
      for (final package in DesktopPackage.values) {
        expect(DesktopUpdate.fromRelease(release, package)!.package, package);
      }
      expect(DesktopUpdate.fromRelease(release, null), isNull);
    },
  );

  test('rejects incomplete metadata, wrong releases and foreign URLs', () {
    final windows = asset(DesktopPackage.windows);
    final url = windows['browser_download_url'] as String;
    for (final change in [
      {'digest': null},
      {'size': 0},
      {'name': 'other.exe'},
      {'browser_download_url': url.replaceFirst('https:', 'http:')},
      {'browser_download_url': url.replaceFirst('github.com', 'example.org')},
      {'browser_download_url': url.replaceFirst('/doudar/', '/another/')},
      {'browser_download_url': url.replaceFirst('v1.0.85', 'v1.0.80')},
    ]) {
      expect(
        DesktopUpdate.fromRelease({
          ...release,
          'assets': [
            {...windows, ...change},
          ],
        }, DesktopPackage.windows),
        isNull,
        reason: change.toString(),
      );
    }
  });

  final update = DesktopUpdate.fromRelease(release, DesktopPackage.windows)!;
  test('accepts verified bytes and detects subsequent changes', () async {
    final file = await update.download((url, file) async {
      expect(url, update.url);
      await file.writeAsBytes(bytes);
      return true;
    });
    addTearDown(() => file.parent.delete(recursive: true));
    expect(await update.matches(file), isTrue);
    await file.writeAsBytes([3, 2, 1]);
    expect(await update.matches(file), isFalse);
  });

  test('removes incomplete and corrupt downloads', () async {
    for (final (success, content) in [
      (false, [1]),
      (true, [1]),
      (true, [3, 2, 1]),
    ]) {
      late Directory temporaryDirectory;
      await expectLater(
        update.download((_, file) async {
          temporaryDirectory = file.parent;
          await file.writeAsBytes(content);
          return success;
        }),
        throwsA(success ? isA<FormatException>() : isA<FileSystemException>()),
      );
      expect(await temporaryDirectory.exists(), isFalse);
    }
  });
}
