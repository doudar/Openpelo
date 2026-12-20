import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openpelo/models/device_model.dart';
import 'package:openpelo/models/device_resources.dart';
import 'package:openpelo/services/adb_service.dart';
import 'package:openpelo/services/device_report.dart';
import 'package:openpelo/widgets/device_report_dialog.dart';

class _ReportAdb extends AdbService {
  _ReportAdb() : super(onLog: (_, _) => fail('Unexpected raw activity'));
  String? installed = '''package:com.onepeloton.systempluginui installer=null
package:com.spop.poverlay  installer=com.android.shell
package:com.netflix.mediaclient.other installer=null''';
  String disabled = 'package:com.onepeloton.systempluginui';
  String overlay = '''ACTIVITY MANAGER SERVICES (dumpsys activity services)
* ServiceRecord{123 u0 com.spop.poverlay/.overlay.OverlayService}
  isForeground=true''';
  @override
  Future<DeviceResources> getDeviceResources(String serial) async =>
      const DeviceResources(ramTotalBytes: 4 << 30);
  @override
  Future<String?> getDefaultLauncherComponent(String serial) async =>
      'example/.Home';

  @override
  Future<ProcessResult> runAdbCommand(
    List<String> args, {
    bool allowFailure = false,
    Duration? timeout,
    bool logOutput = true,
  }) async {
    expect(args.take(3), ['-s', 'tablet-123', 'shell']);
    expect(logOutput, isFalse);
    final output = switch (args.last) {
      'pm list packages -i --user 0' => installed,
      'pm list packages -d --user 0' => disabled,
      'pm list packages -3 -i --user 0' =>
        'package:com.spop.poverlay installer=com.android.shell\npackage:org.example.app installer=null',
      'dumpsys activity services com.spop.poverlay' => overlay,
      final c when c.startsWith('dumpsys package packages | grep ') =>
        '''Package [com.spop.poverlay] (abc):
       versionCode=71 minSdk=21
       versionName=0.0.71
       id=secret
      Package [org.example.app] (def):
       versionCode=22 minSdk=22
       versionName=12:34:56:78:ab:cd
      Package [com.onepeloton.systempluginui] (456):
       versionName=1.3.5
      Package [com.onepeloton.systempluginui] (654):
       versionName=1.0.0''',
      _ => throw UnsupportedError(args.last),
    };
    return ProcessResult(
      0,
      output == null ? 1 : 0,
      output ?? 'permission denied',
      '',
    );
  }
}

void main() {
  final device = DeviceModel(
    serial: 'tablet-123',
    status: 'device',
    transport: 'usb',
    apiLevel: 29,
    name: 'tablet-123 10.1.1.1',
    hardwareSerial: 'SECRET-ID',
    cpuDescription: 'CPU SECRET-ID',
  );
  test(
    'report separates disabled, missing, installer and overlay, omitting private values',
    () async {
      final data = await DeviceReportService(_ReportAdb()).read(device);
      expect(data.services['Netflix'], 'Missing');
      expect(
        data.services['System Plugin UI'],
        'Disabled · 1.3.5 · installer Unknown',
      );
      expect(data.services['Grupetto overlay'], 'Running in foreground');
      expect(data.apps, [
        'com.spop.poverlay / 0.0.71 / com.android.shell',
        'org.example.app / code 22 / Unknown',
      ]);
      expect(data.text, contains('4.0 GiB'));
      for (final value in [
        'tablet-123',
        '10.1.1.1',
        'SECRET-ID',
        '12:34:56',
        'secret',
        'installer=null',
      ]) {
        expect(data.text, isNot(contains(value)));
      }
    },
  );
  test(
    'unrelated foreground services and failed commands do not count as running or missing',
    () async {
      final adb = _ReportAdb()
        ..overlay = '''ACTIVITY MANAGER SERVICES
ServiceRecord{123 u0 com.spop.poverlay/.other.Service}
 isForeground=true
ServiceRecord{123 u1 com.spop.poverlay/.overlay.OverlayService}
 isForeground=true''';
      final service = DeviceReportService(adb);
      expect(
        (await service.read(device)).services['Grupetto overlay'],
        'Not running',
      );
      adb.overlay = 'Permission Denial';
      expect(
        (await service.read(device)).services['Grupetto overlay'],
        'Unavailable',
      );
      adb.disabled = 'Error: permission denied';
      expect((await service.read(device)).services['Grupetto'], 'Unavailable');
      adb.installed = null;
      expect((await service.read(device)).services.values.toSet(), {
        'Unavailable',
      });
    },
  );

  for (final width in [390.0, 1100.0]) {
    testWidgets('report preview before export at $width', (tester) async {
      tester.view.physicalSize = Size(width, 780);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final data = await DeviceReportService(_ReportAdb()).read(device);
      await tester.pumpWidget(
        MaterialApp(home: DeviceReportDialog(report: Future.value(data))),
      );
      expect(
        tester
            .widget<FilledButton>(
              find.widgetWithText(FilledButton, 'Export text'),
            )
            .onPressed,
        isNull,
      );
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(find.text('Running in foreground'), 180);
      expect(find.text('Running in foreground'), findsOneWidget);
      expect(
        tester
            .widget<FilledButton>(
              find.widgetWithText(FilledButton, 'Export text'),
            )
            .onPressed,
        isNotNull,
      );
      expect(tester.takeException(), isNull);
    });
  }
}
