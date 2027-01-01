import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openpelo/models/device_model.dart';
import 'package:openpelo/providers/app_provider.dart';
import 'package:openpelo/services/android_mirror_shortcut.dart';
import 'package:openpelo/theme/app_theme.dart';
import 'package:openpelo/widgets/android_mirror_dialog.dart';
import 'package:openpelo/widgets/screen_mirror_dialog.dart';
import 'package:provider/provider.dart';

const _shortcut = MethodChannel('com.doudar.openpelo/mirrorShortcut');

DeviceModel _phone(String name, int address, {String status = 'device'}) =>
    DeviceModel(
      name: name,
      serial: '192.0.2.$address:1234',
      ip: '192.0.2.$address',
      status: status,
      transport: 'wifi',
    );

class _MirrorProvider extends AppProvider {
  bool local = true;
  @override
  bool isBusy = false;

  void connecting(bool value) {
    isBusy = value;
    notifyListeners();
  }

  final switches = <({bool local, bool remember})>[];
  DeviceModel? attemptedTarget;
  String? retried;
  bool verified = false;
  @override
  Set<String> rememberedWirelessAddresses = {};

  @override
  Future<String> retryRememberedWireless(String ip) async {
    retried = ip;
    if (verified) devices = [_phone('My phone', 1)];
    notifyListeners();
    return '';
  }

  @override
  String? verifiedWirelessAddressFor(DeviceModel device) =>
      verified ? device.ip : null;

  @override
  bool get usingLocalDevice => local;

  @override
  void setLocalTarget(bool local, {bool remember = true}) {
    switches.add((local: local, remember: remember));
    this.local = local;
    notifyListeners();
  }

  @override
  void selectDevice(DeviceModel device) {
    attemptedTarget = device;
    // Simulate a device change before the viewer can mount.
    selectedDevice = devices.first;
    notifyListeners();
  }

  @override
  Future<void> refresh() async {}

  @override
  Future<List<Map<String, String>>> discoverWirelessServices() async => [];
}

Future<void> _open(WidgetTester tester, _MirrorProvider app) async {
  addTearDown(app.dispose);
  await tester.pumpWidget(
    ChangeNotifierProvider<AppProvider>.value(
      value: app,
      child: MaterialApp(
        theme: AppTheme.light,
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showAndroidMirrorDialog(context),
              child: const Text('Mirror Android'),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('Mirror Android'));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets(
    'a saved address needs an explicit retry and device verification',
    (tester) async {
      final app = _MirrorProvider()
        ..rememberedWirelessAddresses = {'192.0.2.1'};
      await _open(tester, app);
      expect(app.retried, isNull);
      final reconnect = find.text('Reconnect to 192.0.2.1');
      await tester.tap(reconnect);
      await tester.pumpAndSettle();
      expect(app.retried, '192.0.2.1');
      expect(find.textContaining('Couldn’t verify'), findsOneWidget);
      expect(app.attemptedTarget, isNull);
      app.verified = true;
      await tester.tap(reconnect);
      await tester.pumpAndSettle();
      expect(find.textContaining('Couldn’t verify'), findsNothing);
      expect(reconnect, findsNothing);
      expect(find.text('My phone'), findsOneWidget);
      expect(find.byType(ScreenMirrorDialog), findsNothing);
    },
  );

  testWidgets('New Wi-Fi temporarily enables connections from This device', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 680);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final app = _MirrorProvider();
    await _open(tester, app);
    expect(app.switches, isEmpty);
    expect(
      find.textContaining('Pair device with pairing code'),
      findsOneWidget,
    );
    await tester.ensureVisible(find.text('New Wi-Fi'));
    await tester.tap(find.text('New Wi-Fi'));
    await tester.pumpAndSettle();
    expect(find.text('Wireless Connection'), findsOneWidget);
    expect(app.switches, [(local: false, remember: false)]);
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
    expect(app.attemptedTarget, isNull);
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();
    expect(app.switches.last, (local: true, remember: false));
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'preserves the local install target when leaving Wi-Fi during a connection',
    (tester) async {
      final app = _MirrorProvider();
      await _open(tester, app);
      await tester.ensureVisible(find.text('New Wi-Fi'));
      await tester.tap(find.text('New Wi-Fi'));
      await tester.pumpAndSettle();
      app.connecting(true);
      await tester.binding.handlePopRoute();
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pump();
      expect(find.text('Close'), findsOneWidget);
      expect(
        tester
            .widget<TextButton>(find.widgetWithText(TextButton, 'Close'))
            .onPressed,
        isNull,
      );
      await tester.binding.handlePopRoute();
      await tester.pump();
      expect(find.text('Close'), findsOneWidget);
      app.connecting(false);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();
      expect(app.usingLocalDevice, isTrue);
    },
  );

  testWidgets('only a tapped online device can be mirrored', (tester) async {
    final first = _phone('Other device', 1);
    final chosen = _phone('My phone', 2);
    final app = _MirrorProvider()
      ..devices = [first, chosen, _phone('Disconnected', 3, status: 'offline')]
      ..selectedDevice = first;
    await _open(tester, app);
    expect(find.text('My phone'), findsNothing);
    await tester.tap(find.text('Check saved devices'));
    await tester.pumpAndSettle();
    expect(app.attemptedTarget, isNull);
    expect(find.text('Disconnected'), findsNothing);
    await tester.tap(find.text('My phone'));
    await tester.pumpAndSettle();
    expect(app.attemptedTarget, same(chosen));
    expect(find.text('Connection changed'), findsOneWidget);
    expect(find.byType(ScreenMirrorDialog), findsNothing);
  });

  testWidgets('Add shortcut does not include device data or connect', (
    tester,
  ) async {
    final app = _MirrorProvider()..devices = [_phone('My phone', 1)];
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(_shortcut, (call) async {
      expect(call.method, 'pin');
      expect(call.arguments, isNull);
      return 'pinned';
    });
    addTearDown(() => messenger.setMockMethodCallHandler(_shortcut, null));
    await _open(tester, app);
    await tester.tap(find.text('Add shortcut'));
    await tester.pumpAndSettle();
    expect(find.textContaining('already on your home screen'), findsOneWidget);
    expect(app.switches, isEmpty);
    expect(app.attemptedTarget, isNull);
  });

  testWidgets('cold and warm launch requests open the chooser only once', (
    tester,
  ) async {
    final messenger = tester.binding.defaultBinaryMessenger;
    var pending = true;
    var opens = 0;
    messenger.setMockMethodCallHandler(_shortcut, (call) async {
      expect(call.method, 'consumeLaunch');
      final launch = pending;
      pending = false;
      return launch;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(_shortcut, null));
    AndroidMirrorShortcut.listen(() => opens++);
    addTearDown(AndroidMirrorShortcut.stopListening);
    await tester.pump();
    expect(opens, 1);
    pending = true;
    for (var i = 0; i < 2; i++) {
      await messenger.handlePlatformMessage(
        _shortcut.name,
        _shortcut.codec.encodeMethodCall(const MethodCall('launch')),
        null,
      );
    }
    expect(opens, 2);
  });
}
