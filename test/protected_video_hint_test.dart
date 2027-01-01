import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openpelo/models/device_model.dart';
import 'package:openpelo/providers/app_provider.dart';
import 'package:openpelo/widgets/screenshot_mirror_dialog.dart';
import 'package:provider/provider.dart';

class _Provider extends AppProvider {
  @override
  Future<Uint8List?> getScreenShotBytes() async => null;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('screen view explains black streaming video', (tester) async {
    final provider = _Provider()
      ..selectedDevice = DeviceModel(
        serial: 'bike',
        status: 'device',
        transport: 'usb',
      );
    addTearDown(provider.dispose);
    await tester.pumpWidget(
      ChangeNotifierProvider<AppProvider>.value(
        value: provider,
        child: const MaterialApp(
          home: Scaffold(body: ScreenshotMirrorDialog()),
        ),
      ),
    );
    await tester.pump();
    expect(find.textContaining('block screen capture'), findsOneWidget);
    expect(tester.takeException(), isNull);
    // Closing the view cancels its refresh timer.
    await tester.pumpWidget(const SizedBox());
  });
}
