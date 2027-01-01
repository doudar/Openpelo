import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openpelo/widgets/screen_mirror_dialog.dart';

const _channel = MethodChannel('com.doudar.openpelo/recordings');
const _path =
    '/data/user/0/com.doudar.openpelo/app_flutter/OpenPelo/peloton_tutorial_1.mp4';

Future<void> _pump(WidgetTester tester, String? path) => tester.pumpWidget(
  MaterialApp(
    home: Scaffold(body: AndroidRecordingExportButton(path: path)),
  ),
);

void main() {
  testWidgets('exports the last MP4 by path and prevents overlapping saves', (
    tester,
  ) async {
    final calls = <MethodCall>[];
    final saved = Completer<bool>();
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(_channel, (
      call,
    ) {
      calls.add(call);
      return saved.future;
    });

    await _pump(tester, null);
    await tester.tap(find.text('Export MP4'));
    expect(calls, isEmpty);
    await _pump(tester, _path);
    await tester.tap(find.text('Export MP4'));
    await tester.pump();
    await tester.tap(find.text('Exporting…'));
    expect(calls.single.method, 'export');
    expect(calls.single.arguments, _path);
    saved.complete(true);
    await tester.pumpAndSettle();
    expect(find.text('Export again'), findsOneWidget);
    await _pump(tester, '/other/peloton_tutorial_2.mp4');
    expect(find.text('Export MP4'), findsOneWidget);
  });

  testWidgets('a failed export can be retried and cancelling is quiet', (
    tester,
  ) async {
    var attempts = 0;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(_channel, (
      call,
    ) async {
      if (++attempts == 1) {
        throw PlatformException(code: 'export', message: 'Try another folder.');
      }
      return false;
    });

    await _pump(tester, _path);
    await tester.tap(find.text('Export MP4'));
    await tester.pumpAndSettle();
    expect(find.text('Try another folder.'), findsOneWidget);
    await tester.tap(find.text('Export MP4'));
    await tester.pumpAndSettle();
    expect(attempts, 2);
    expect(find.text('Try another folder.'), findsNothing);
    expect(find.text('Export MP4'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
