import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openpelo/models/device_model.dart';
import 'package:openpelo/providers/app_provider.dart';
import 'package:openpelo/services/sunshine_api.dart';
import 'package:openpelo/services/sunshine_install.dart';
import 'package:openpelo/theme/app_theme.dart';
import 'package:openpelo/widgets/cycling_streams_dialog.dart';
import 'package:openpelo/widgets/screen_mirror_dialog.dart';
import 'package:provider/provider.dart';

final _peloton = DeviceModel(
  serial: 'bike',
  name: 'Peloton',
  status: 'device',
  transport: 'usb',
);

class _Tablet extends AppProvider {
  DeviceModel? prepared;
  bool opens = true;
  Map<String, int>? icons;
  String? host;
  DeviceModel? mirrored;

  @override
  Never createScreenStream({required int maxSize, required int bitRate}) {
    // Exercise the real viewer and its compatibility mode without ADB.
    throw StateError('No video decoder in widget tests');
  }

  @override
  Future<Uint8List?> getScreenShotBytes() async {
    mirrored = selectedDevice;
    return null;
  }

  @override
  Future<bool> prepareMoonlight(DeviceModel target) async {
    prepared = target;
    return opens;
  }

  @override
  Future<void> installStreamIcons(
    DeviceModel target,
    String uuid,
    Map<String, int> games,
  ) async {
    expect(target, prepared);
    icons = games;
    host = uuid;
  }

  void switchDevice(DeviceModel? target) {
    selectedDevice = target;
    notifyListeners();
  }
}

class _Installer extends SunshineInstall {
  _Installer()
    : super(
        operatingSystem: 'windows',
        exists: (path) async => path.endsWith('Launcher.exe'),
      );

  bool installed = false;
  bool found = true;

  @override
  Future<Map<String, String>> detectGames() async => {
    if (found) 'Zwift': r'C:\Zwift\ZwiftLauncher.exe',
  };

  @override
  Future<String> install() async {
    installed = true;
    return 'Sunshine installed';
  }

  @override
  Future<List<String>> localAddresses() async => ['192.0.2.25'];
}

class _Host implements SunshineApi {
  @override
  String get hostName => 'RIDE-PC';
  bool closed = false;
  String? sentPin;
  Map<String, String>? saved;

  @override
  Future<String> hostUuid() async => '11111111-2222-3333-4444-555555555555';

  @override
  Future<Map<String, int>> configureApps(Map<String, String> commands) async {
    saved = commands;
    return {'Zwift (OpenPelo)': 1355699539};
  }

  @override
  Future<void> pair(String pin) async => sentPin = pin;

  @override
  void close() => closed = true;
}

void main() {
  late _Installer installer;
  late _Tablet app;
  late _Host api;
  setUp(() {
    installer = _Installer();
    app = _Tablet()..selectedDevice = _peloton;
    api = _Host();
    addTearDown(app.dispose);
    const channel = MethodChannel('window_manager');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async => null);
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
  });

  Future<void> show(WidgetTester tester) async {
    await tester.pumpWidget(
      ChangeNotifierProvider<AppProvider>.value(
        value: app,
        child: MaterialApp(
          theme: AppTheme.light,
          home: CyclingStreamsDialog(
            installer: installer,
            createApi: ({required username, required password}) {
              expect(username, 'rider');
              expect(password, 'test password');
              return api;
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, String label) async {
    final button = find.text(label);
    await tester.ensureVisible(button);
    await tester.pumpAndSettle();
    await tester.tap(button);
    await tester.pumpAndSettle();
  }

  Future<void> configure(WidgetTester tester) async {
    await tap(tester, 'Continue');
    expect(installer.installed, isFalse);
    await tap(tester, 'Install with WinGet');
    expect(installer.installed, isTrue);
    await tester.enterText(find.byType(TextField).first, 'rider');
    await tester.enterText(find.byType(TextField).last, 'test password');
    await tester.pumpAndSettle();
    await tap(tester, 'Configure Sunshine');
    expect(api.saved, {'Zwift (OpenPelo)': r'"C:\Zwift\ZwiftLauncher.exe"'});
  }

  testWidgets('offers official downloads, validates paths and rescans', (
    tester,
  ) async {
    installer.found = false;
    await show(tester);
    for (final game in SunshineInstall.games) {
      expect(find.text('Get $game'), findsOneWidget);
    }
    expect(
      tester
          .widget<FilledButton>(find.widgetWithText(FilledButton, 'Continue'))
          .onPressed,
      isNull,
    );
    await tester.enterText(find.byType(TextField).at(1), 'bad path');
    await tester.pumpAndSettle();
    await tap(tester, 'Continue');
    expect(find.textContaining('Choose a local application'), findsOneWidget);
    await tester.enterText(find.byType(TextField).at(1), '');
    installer.found = true;
    await tap(tester, 'Scan again');
    expect(find.text(r'C:\Zwift\ZwiftLauncher.exe'), findsOneWidget);
    expect(api.saved, isNull);
  });

  testWidgets('installs only the confirmed streams for the paired tablet', (
    tester,
  ) async {
    await show(tester);
    await configure(tester);
    expect(find.textContaining('RIDE-PC'), findsOneWidget);
    await tap(tester, 'Set up Moonlight');
    expect(app.prepared, _peloton);
    await tap(tester, 'Computer missing? Show IP addresses');
    expect(find.textContaining('192.0.2.25'), findsOneWidget);
    await tester.enterText(find.byType(TextField), '0123');
    await tester.pumpAndSettle();
    await tap(tester, 'Send PIN');
    expect(api.sentPin, '0123');
    expect(find.text('0123'), findsNothing);
    expect(
      tester
          .widget<FilledButton>(
            find.widgetWithText(FilledButton, 'Create icons'),
          )
          .onPressed,
      isNull,
    );
    await tap(tester, 'I can see the selected games in Moonlight');
    await tap(tester, 'Create icons');
    expect(app.icons, {'Zwift': 1355699539});
    expect(app.host, await api.hostUuid());
    expect(api.closed, isTrue);
    expect(find.text('Stream icons installed'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a paired rider can open Moonlight manually and skip the PIN', (
    tester,
  ) async {
    app.opens = false;
    await show(tester);
    await configure(tester);
    await tap(tester, 'Set up Moonlight');
    expect(find.textContaining('Open it from the tablet'), findsOneWidget);
    await tap(tester, 'I can see the selected games in Moonlight');
    await tap(tester, 'Create icons');
    expect(api.sentPin, isNull);
    expect(app.icons, {'Zwift': 1355699539});
  });

  testWidgets(
    'pair in Remote and return to create icons without restarting Moonlight',
    (tester) async {
      await show(tester);
      await configure(tester);
      await tap(tester, 'Set up Moonlight');
      await tap(tester, 'Open Remote');
      final viewer = find.byType(ScreenMirrorDialog);
      expect(viewer, findsOneWidget);
      expect(app.mirrored, _peloton);
      final input = find.descendant(
        of: viewer,
        matching: find.byType(TextField),
      );
      final send = find.descendant(of: viewer, matching: find.text('Send PIN'));
      await tester.enterText(input, '04');
      await tester.pumpAndSettle();
      await tester.tap(send);
      expect(api.sentPin, isNull);
      await tester.enterText(input, '0417');
      await tester.pumpAndSettle();
      await tester.tap(send);
      await tester.pumpAndSettle();
      expect(api.sentPin, '0417');
      expect(
        find.descendant(of: viewer, matching: find.textContaining('PIN sent')),
        findsOneWidget,
      );
      await tester.tap(find.byTooltip('Close viewer'));
      await tester.pumpAndSettle();
      expect(viewer, findsNothing);
      expect(api.closed, isFalse);
      expect(find.text('0417'), findsNothing);
      await tap(tester, 'I can see the selected games in Moonlight');
      await tap(tester, 'Create icons');
      expect(app.icons, {'Zwift': 1355699539});
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'disconnecting during Remote returns to the wizard without pairing',
    (tester) async {
      await show(tester);
      await configure(tester);
      await tap(tester, 'Set up Moonlight');
      await tap(tester, 'Open Remote');
      app.switchDevice(null);
      await tester.pumpAndSettle();
      expect(find.byType(ScreenMirrorDialog), findsNothing);
      expect(find.text('Pair your Peloton'), findsOneWidget);
      expect(find.text('Open Remote'), findsNothing);
      expect(api.sentPin, isNull);
      expect(app.icons, isNull);
    },
  );

  testWidgets('a different device cannot inherit the confirmation', (
    tester,
  ) async {
    await show(tester);
    await configure(tester);
    await tap(tester, 'Set up Moonlight');
    await tap(tester, 'I can see the selected games in Moonlight');
    app.switchDevice(
      DeviceModel(
        serial: 'other',
        name: 'Other tablet',
        status: 'device',
        transport: 'usb',
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Set up Moonlight'), findsOneWidget);
    expect(
      tester
          .widget<FilledButton>(
            find.widgetWithText(FilledButton, 'Create icons'),
          )
          .onPressed,
      isNull,
    );
    expect(api.sentPin, isNull);
    expect(app.icons, isNull);
    await tap(tester, 'Back');
    expect(api.closed, isTrue);
    expect(find.text('test password'), findsNothing);
  });
}
