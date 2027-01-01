import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openpelo/models/device_model.dart';
import 'package:openpelo/providers/app_provider.dart';
import 'package:openpelo/services/adb_service.dart';
import 'package:openpelo/widgets/installed_app_manager_dialog.dart';
import 'package:provider/provider.dart';

class _Adb extends AdbService {
  _Adb() : super(onLog: (_, _) {});
  final sizeCommands = <String>[];
  bool failSizes = false;
  String packages = '''
package:/data/app/com.example.small-Ab_1==/base.apk=com.example.small
package:/data/app/~~x1==/org.example.large-Zz-2==/base.apk=org.example.large
package:/data/app/com.example.hidden-3==/base.apk=com.example.hidden
package:/system/app/Clock/Clock.apk=com.android.clock''';

  @override
  Future<ProcessResult> runAdbCommand(
    List<String> args, {
    bool allowFailure = false,
    Duration? timeout,
    bool logOutput = true,
  }) async {
    final command = args.skip(3).join(' ');
    if (command.startsWith('pm list packages')) {
      return ProcessResult(1, 0, packages, '');
    }
    if (command.startsWith('du ')) {
      sizeCommands.add(command);
      if (failSizes) throw Exception('offline');
      return ProcessResult(
        1,
        1,
        '2048\t/data/app/com.example.small-Ab_1==\r\n'
            '258816\t/data/app/~~x1==/org.example.large-Zz-2==\r\n'
            'noise\n12\t/data/app/unknown\n',
        'du: hidden: Permission denied',
      );
    }
    throw UnsupportedError(command);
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

  test('reads removable app folders and keeps a partial result', () async {
    final apps = await provider.listInstalledApps(includeSystemApps: true);
    expect(await provider.installedAppSizes(apps), {
      'com.example.small': 2048 * 1024,
      'org.example.large': 258816 * 1024,
    });
    expect(
      adb.sizeCommands.single,
      "du -sk '/data/app/com.example.hidden-3==' "
      "'/data/app/~~x1==/org.example.large-Zz-2==' "
      "'/data/app/com.example.small-Ab_1=='",
    );
  });

  test('splits long lists and survives a failed reading', () async {
    adb.packages = [
      for (var i = 0; i < 85; i++)
        'package:/data/app/com.example.a$i-1==/base.apk=com.example.a$i',
    ].join('\n');
    final apps = await provider.listInstalledApps();
    await provider.installedAppSizes(apps);
    expect(adb.sizeCommands, hasLength(3));
    adb.failSizes = true;
    expect(await provider.installedAppSizes(apps), isEmpty);
  });

  testWidgets('shows sizes and sorts the largest first on request', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1400, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ChangeNotifierProvider<AppProvider>.value(
        value: provider,
        child: const MaterialApp(
          home: Scaffold(body: InstalledAppManagerDialog()),
        ),
      ),
    );
    await tester.pumpAndSettle();
    double y(String text) => tester.getTopLeft(find.text(text)).dy;
    const large = '253 MB · org.example.large';
    const small = '2.0 MB · com.example.small';
    expect(find.text('com.example.hidden'), findsOneWidget);
    expect(find.textContaining('255 MB without app data'), findsOneWidget);
    expect(y('com.example.hidden'), lessThan(y(small)));
    await tester.tap(find.text('Largest first'));
    await tester.pumpAndSettle();
    expect(y(large), lessThan(y(small)));
    expect(y(small), lessThan(y('com.example.hidden')));
  });
}
