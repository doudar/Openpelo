import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openpelo/providers/app_provider.dart';
import 'package:openpelo/services/download_progress.dart';
import 'package:openpelo/widgets/log_panel.dart';
import 'package:provider/provider.dart';

class _Curl implements Process {
  final done = Completer<int>();

  @override
  Future<int> get exitCode => done.future;

  @override
  Stream<List<int>> get stdout => Stream.value(
    ascii.encode(
      'HTTP/1.1 302 Found\r\nContent-Length: 0\r\n\r\n'
      'HTTP/2 200\r\ncontent-length: 10\r\n\r\n',
    ),
  );

  @override
  Stream<List<int>> get stderr => const Stream.empty();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  test('unknown sizes show bytes and failures never claim completion', () {
    final progress = DownloadProgress();
    progress.receive(5000, -1);
    expect(progress.value, contains('5.0 kB '));
    expect(progress.value, isNot(contains('%')));
    progress.finish(false);
    expect(progress.value, endsWith('failed'));
    expect(progress.value, isNot(contains('100%')));
  });

  test(
    'curl reports the final response size before the process exits',
    () async {
      final temp = await Directory.systemTemp.createTemp('curl-progress-');
      addTearDown(() => temp.delete(recursive: true));
      final file = await File('${temp.path}/apk').writeAsBytes([1, 2]);
      final curl = _Curl();
      final sample = Completer<(int, int?)>();
      final transfer = monitorCurlDownload(curl, file, (bytes, total) {
        if (!sample.isCompleted) sample.complete((bytes, total));
      });
      try {
        expect(await sample.future.timeout(const Duration(seconds: 5)), (
          2,
          10,
        ));
      } finally {
        curl.done.complete(0);
        expect(await transfer, (0, ''));
      }
    },
  );

  testWidgets('progress updates one compact log row despite later activity', (
    tester,
  ) async {
    final provider = AppProvider();
    addTearDown(provider.dispose);
    final progress = DownloadProgress();
    final entry = LogEntry(
      '[10:00:00]',
      'Some App',
      'download',
      progress: progress,
    );
    provider.logs = [
      entry,
      LogEntry('[10:00:01]', 'Queued another app', 'info'),
    ];
    await tester.pumpWidget(
      ChangeNotifierProvider<AppProvider>.value(
        value: provider,
        child: const MaterialApp(
          home: Scaffold(
            body: SizedBox(width: 300, height: 170, child: LogPanel()),
          ),
        ),
      ),
    );
    progress.receive(2000, 10000);
    await tester.pump();
    final partial = find.textContaining('20%', findRichText: true);
    expect(partial, findsOneWidget);
    expect(entry.message, contains('Some App [████                ]'));
    expect(entry.message, endsWith('B/s'));
    expect(tester.getRect(partial).right, lessThanOrEqualTo(300));
    progress.receive(10000);
    progress.finish(true);
    await tester.pump();
    expect(find.textContaining('100%', findRichText: true), findsOneWidget);
    expect(partial, findsNothing);
    expect(provider.logs.last.message, 'Queued another app');
    expect(provider.logs, hasLength(2));
    expect(tester.takeException(), isNull);
  });
}
