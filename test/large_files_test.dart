import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openpelo/models/device_model.dart';
import 'package:openpelo/providers/app_provider.dart';
import 'package:openpelo/services/adb_service.dart';
import 'package:openpelo/services/device_file_parser.dart';
import 'package:openpelo/widgets/file_manager_dialog.dart';
import 'package:provider/provider.dart';

const _output =
    '36868482 2026-11-24 15:42:10.000000000 -0500 /sdcard/test.mp4\r\n'
    '135044962 2026-11-24 16:02:01.123456789 -0500 /sdcard/Movies/my ride.mp4\r\n'
    '19015638 2025-08-04 09:14:54.979999988 -0400 /sdcard/Android/data/com.example/files/voice.lat\r\n'
    'find: /sdcard/Android/data/x: Permission denied\n';

class _Adb extends AdbService {
  _Adb() : super(onLog: (_, _) {});
  ProcessResult find = ProcessResult(
    1,
    1,
    _output,
    'find: /sdcard/Android/data/x: Permission denied',
  );
  final commands = <String>[];

  @override
  Future<ProcessResult> runAdbCommand(
    List<String> args, {
    bool allowFailure = false,
    Duration? timeout,
    bool logOutput = true,
  }) async {
    final command = args.skip(3).join(' ');
    commands.add(command);
    if (command.startsWith('find ')) return find;
    if (command.startsWith('ls ')) {
      return ProcessResult(
        1,
        0,
        'total 4\n-rw-rw---- 1 root sdcard_rw 5 2026-11-24 15:42 note.txt\n',
        '',
      );
    }
    return ProcessResult(1, 0, '', '');
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late _Adb adb;
  late AppProvider provider;

  setUp(() {
    adb = _Adb();
    provider = AppProvider(adbService: adb)
      ..selectedDevice = DeviceModel(
        serial: 'bike',
        status: 'device',
        transport: 'usb',
      );
    addTearDown(provider.dispose);
  });

  test('parses paths with spaces, largest first, and skips errors', () {
    final files = parseLargeFiles(_output);
    expect(files.map((f) => f.path), [
      '/sdcard/Movies/my ride.mp4',
      '/sdcard/test.mp4',
      '/sdcard/Android/data/com.example/files/voice.lat',
    ]);
    expect(files.first.name, 'my ride.mp4');
    expect(files.first.sizeBytes, 135044962);
    expect(files.first.modified, '2026-11-24 16:02');
  });

  test('accepts unreadable app folders but reports real failures', () async {
    expect(await provider.findLargeFiles('bike'), hasLength(3));
    expect(
      adb.commands.single,
      "find /sdcard/ -type f -size +10485759c -exec stat -c '%s %y %n' '{}' +",
    );
    adb.find = ProcessResult(1, 1, '', 'find: /sdcard/x: Permission denied');
    expect(await provider.findLargeFiles('bike'), isEmpty);
    for (final error in ['error: device offline', '']) {
      adb.find = ProcessResult(1, 1, '', error);
      await expectLater(provider.findLargeFiles('bike'), throwsException);
    }
  });

  testWidgets('lists large files with folders and returns to the folder', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1400, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ChangeNotifierProvider<AppProvider>.value(
        value: provider,
        child: const MaterialApp(
          home: Scaffold(body: FileManagerDialog(deviceSerial: 'bike')),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('note.txt'), findsOneWidget);
    await tester.tap(find.byTooltip('Find large files'));
    await tester.pumpAndSettle();
    expect(find.text('my ride.mp4'), findsOneWidget);
    expect(find.text('/sdcard/Movies'), findsOneWidget);
    expect(find.textContaining('3 files over 10 MB'), findsOneWidget);
    expect(
      tester.getTopLeft(find.text('my ride.mp4')).dy,
      lessThan(tester.getTopLeft(find.text('test.mp4')).dy),
    );

    // Files that belong to an app get a stronger warning.
    await tester.tap(find.byTooltip('Delete').last);
    await tester.pumpAndSettle();
    expect(find.textContaining('belongs to an installed app'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    // Deleting a file searches again instead of leaving the results.
    await tester.tap(find.byTooltip('Delete').first);
    await tester.pumpAndSettle();
    expect(find.textContaining('belongs to an installed app'), findsNothing);
    await tester.tap(find.widgetWithText(TextButton, 'Delete'));
    await tester.pumpAndSettle();
    expect(adb.commands.where((c) => c.startsWith('find ')), hasLength(2));
    expect(
      adb.commands.any((c) => c.contains("'/sdcard/Movies/my ride.mp4'")),
      isTrue,
    );

    await tester.tap(find.byTooltip('Back to folder'));
    await tester.pumpAndSettle();
    expect(find.text('note.txt'), findsOneWidget);
    expect(find.text('my ride.mp4'), findsNothing);
  });
}
