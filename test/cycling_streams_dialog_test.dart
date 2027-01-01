import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openpelo/models/device_model.dart';
import 'package:openpelo/providers/app_provider.dart';
import 'package:openpelo/services/moonlight_shortcuts.dart';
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
  DeviceModel? removedFrom;
  String? host;
  DeviceModel? mirrored;
  MoonlightShortcuts shortcuts = const MoonlightShortcuts();
  final expectedCommands = {'Zwift': r'"C:\Zwift\ZwiftLauncher.exe"'};
  Completer<Set<String>>? pendingIcons;
  @override
  Future<Set<String>> installedStreamIcons(DeviceModel target) async =>
      pendingIcons?.future ?? shortcuts.launcherGames;

  @override
  Future<SavedStreams?> savedStreams(
    DeviceModel target,
    Map<String, String> commands,
  ) async {
    if (!shortcuts.hasHost) return null;
    expect(commands, expectedCommands);
    return SavedStreams(await _Host().hostUuid(), 'RIDE-PC', {
      'Zwift': 1355699539,
    }, shortcuts);
  }

  @override
  Future<MoonlightShortcuts> streamShortcuts(
    DeviceModel target,
    String uuid,
  ) async {
    expect(target, selectedDevice);
    expect(uuid, await _Host().hostUuid());
    return shortcuts;
  }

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
    expect(target, selectedDevice);
    icons = games;
    host = uuid;
  }

  @override
  Future<void> removeStreamIcons(DeviceModel target) async {
    removedFrom = target;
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
  String? rouvy;

  @override
  Future<Map<String, String>> detectGames() async => {
    'ROUVY': ?rouvy,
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
  Future<String> hostUuid({bool requireIdle = true}) async =>
      '11111111-2222-3333-4444-555555555555';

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

  testWidgets(
    'opening setup lists all installed icons even if the PC games are missing',
    (tester) async {
      installer.found = false;
      app.shortcuts = const MoonlightShortcuts(
        launcherGames: {'ROUVY', 'Zwift', 'MyWhoosh'},
      );
      await show(tester);
      expect(find.text('Stream icons already installed'), findsOneWidget);
      expect(find.text('Choose your cycling apps'), findsNothing);
      expect(find.text('Continue'), findsNothing);
      expect(find.text('Done'), findsOneWidget);
      for (final name in SunshineInstall.games) {
        expect(find.text(name), findsOneWidget);
      }
      expect(find.textContaining('couldn’t verify'), findsOneWidget);
      expect(app.prepared, isNull);
      expect(app.icons, isNull);
      expect(api.saved, isNull);
      expect(installer.installed, isFalse);
    },
  );

  testWidgets(
    'Edit games keeps the existing selection instead of adding detected games',
    (tester) async {
      app.shortcuts = const MoonlightShortcuts(launcherGames: {'ROUVY'});
      await show(tester);
      expect(find.text('ROUVY'), findsOneWidget);
      expect(find.text('Zwift'), findsNothing);
      await tap(tester, 'Edit games');
      expect(find.text('Choose your cycling apps'), findsOneWidget);
      expect(
        tester
            .widgetList<Checkbox>(find.byType(Checkbox))
            .map((box) => box.value),
        [true, false, false],
      );
      expect(app.icons, isNull);
    },
  );

  for (final validPath in [true, false]) {
    testWidgets(
      'Zwift stays visible and adding ROUVY requires setup (valid path: $validPath)',
      (tester) async {
        installer.rouvy = validPath
            ? r'C:\ROUVY\Launcher.exe'
            : r'C:\ROUVY\Missing.exe';
        if (validPath) {
          app.expectedCommands['ROUVY'] = r'"C:\ROUVY\Launcher.exe"';
        }
        app.shortcuts = const MoonlightShortcuts(
          hasHost: true,
          pinnedIds: {1355699539},
        );
        await show(tester);
        expect(find.text('Pinned in Moonlight'), findsOneWidget);
        expect(find.text('Zwift'), findsOneWidget);
        expect(find.text('ROUVY'), findsNothing);
        await tap(tester, 'Edit games');
        await tester.tap(find.byType(Checkbox).first);
        await tester.pumpAndSettle();
        await tap(tester, 'Continue');
        expect(find.text('Check Moonlight'), findsNothing);
        if (validPath) {
          expect(find.text('Configure Sunshine'), findsOneWidget);
        } else {
          expect(find.textContaining('Application not found'), findsOneWidget);
        }
        expect(app.icons, isNull);
        expect(api.saved, isNull);
      },
    );
  }

  testWidgets(
    'a device change during the initial scan cannot show another tablet’s icons',
    (tester) async {
      app.pendingIcons = Completer<Set<String>>();
      await tester.pumpWidget(
        ChangeNotifierProvider<AppProvider>.value(
          value: app,
          child: MaterialApp(home: CyclingStreamsDialog(installer: installer)),
        ),
      );
      await tester.pump();
      expect(find.text('Choose your cycling apps'), findsNothing);
      app.switchDevice(null);
      app.pendingIcons!.complete({'Zwift'});
      await tester.pumpAndSettle();
      expect(find.text('Stream icons already installed'), findsNothing);
      expect(find.text('Choose your cycling apps'), findsOneWidget);
      expect(app.icons, isNull);
    },
  );

  testWidgets(
    'disconnecting hides an existing icon summary and offers another scan',
    (tester) async {
      app.shortcuts = const MoonlightShortcuts(launcherGames: {'Zwift'});
      await show(tester);
      app.switchDevice(null);
      await tester.pumpAndSettle();
      expect(find.text('Open Remote'), findsNothing);
      expect(find.text('Edit games'), findsNothing);
      await tap(tester, 'Check again');
      expect(find.text('Choose your cycling apps'), findsOneWidget);
      expect(app.icons, isNull);
    },
  );

  testWidgets(
    'Scan again checks icons on a tablet connected after opening setup',
    (tester) async {
      app.selectedDevice = null;
      app.shortcuts = const MoonlightShortcuts(launcherGames: {'Zwift'});
      await show(tester);
      expect(find.textContaining('Already installed icons?'), findsOneWidget);
      app.switchDevice(_peloton);
      await tester.pumpAndSettle();
      await tap(tester, 'Scan again');
      expect(find.text('Stream icons already installed'), findsOneWidget);
      await tap(tester, 'Edit games');
      await tap(tester, 'Scan again');
      expect(find.text('Choose your cycling apps'), findsOneWidget);
      expect(app.icons, isNull);
    },
  );

  testWidgets('reuses a saved PC and updates the fixed app drawer icons', (
    tester,
  ) async {
    app.shortcuts = const MoonlightShortcuts(
      hasHost: true,
      launcherGames: {'Zwift'},
    );
    await show(tester);
    expect(find.text('Stream icons already installed'), findsOneWidget);
    expect(find.textContaining('RIDE-PC'), findsOneWidget);
    expect(find.text('Update icons'), findsNothing);
    expect(app.icons, isNull);
    await tap(tester, 'Edit games');
    await tap(tester, 'Continue');
    expect(find.text('Check Moonlight'), findsOneWidget);
    expect(find.textContaining('RIDE-PC'), findsOneWidget);
    expect(find.text('Configure Sunshine'), findsNothing);
    expect(find.text('Send PIN'), findsNothing);
    expect(find.textContaining('updated in place'), findsOneWidget);
    expect(app.prepared, isNull);
    await tap(tester, 'Open Remote');
    expect(find.byType(ScreenMirrorDialog), findsOneWidget);
    expect(find.text('Send PIN'), findsNothing);
    await tester.tap(find.byTooltip('Close viewer'));
    await tester.pumpAndSettle();
    await tap(tester, 'I can see the selected games in Moonlight');
    await tap(tester, 'Update icons');
    expect(app.icons, {'Zwift': 1355699539});
    expect(api.saved, isNull);
    expect(installer.installed, isFalse);
  });

  testWidgets(
    'a saved computer can be repaired or rechecked on a different tablet',
    (tester) async {
      app.shortcuts = const MoonlightShortcuts(hasHost: true);
      await show(tester);
      await tap(tester, 'Continue');
      await tap(tester, 'I can see the selected games in Moonlight');
      app.switchDevice(null);
      await tester.pumpAndSettle();
      expect(find.text('Open Remote'), findsNothing);
      expect(find.textContaining('selected Peloton changed'), findsOneWidget);
      await tap(tester, 'Back');
      expect(find.text('Choose your cycling apps'), findsOneWidget);
      app.switchDevice(_peloton);
      await tap(tester, 'Continue');
      await tap(tester, 'Set up Sunshine');
      expect(find.text('Configure Sunshine'), findsOneWidget);
      expect(app.icons, isNull);
    },
  );

  for (final alsoAdd in [false, true]) {
    testWidgets('pinned games require opt-in for app drawer icons ($alsoAdd)', (
      tester,
    ) async {
      app.shortcuts = const MoonlightShortcuts(
        hasHost: true,
        pinnedIds: {1355699539},
      );
      await show(tester);
      expect(find.text('Pinned in Moonlight'), findsOneWidget);
      await tap(tester, 'Edit games');
      await tap(tester, 'Continue');
      if (alsoAdd) {
        await tap(tester, 'Also show pinned games in the app drawer');
      }
      await tap(tester, 'I can see the selected games in Moonlight');
      await tap(tester, alsoAdd ? 'Create icons' : 'Use existing shortcuts');
      expect(app.icons, alsoAdd ? {'Zwift': 1355699539} : null);
      expect(app.removedFrom, isNull);
      expect(
        find.text(alsoAdd ? 'Stream icons installed' : 'Streams ready'),
        findsOneWidget,
      );
    });
  }

  testWidgets('using only a Zwift pin removes the old ROUVY helper icon', (
    tester,
  ) async {
    app.shortcuts = const MoonlightShortcuts(
      hasHost: true,
      pinnedIds: {1355699539},
      launcherGames: {'ROUVY'},
    );
    await show(tester);
    expect(app.removedFrom, isNull);
    await tap(tester, 'Edit games');
    await tester.tap(find.byType(Checkbox).first);
    await tester.pumpAndSettle();
    await tap(tester, 'Continue');
    expect(find.textContaining('app drawer icons for ROUVY'), findsOneWidget);
    await tap(tester, 'I can see the selected games in Moonlight');
    expect(app.removedFrom, isNull);
    await tap(tester, 'Remove drawer icons');
    expect(app.removedFrom, _peloton);
    expect(app.icons, isNull);
    expect(find.text('Streams ready'), findsOneWidget);
  });

  testWidgets('a late pin cannot silently turn an update into removal', (
    tester,
  ) async {
    app.shortcuts = const MoonlightShortcuts(
      hasHost: true,
      launcherGames: {'Zwift'},
    );
    await show(tester);
    await tap(tester, 'Edit games');
    await tap(tester, 'Continue');
    await tap(tester, 'I can see the selected games in Moonlight');
    app.shortcuts = const MoonlightShortcuts(
      hasHost: true,
      pinnedIds: {1355699539},
      launcherGames: {'Zwift'},
    );
    await tap(tester, 'Update icons');
    expect(find.textContaining('Review the icons'), findsOneWidget);
    expect(app.removedFrom, isNull);
    expect(app.icons, isNull);
    expect(
      tester
          .widget<FilledButton>(
            find.widgetWithText(FilledButton, 'Remove drawer icons'),
          )
          .onPressed,
      isNull,
    );
    await tap(tester, 'Also show pinned games in the app drawer');
    await tap(tester, 'I can see the selected games in Moonlight');
    await tap(tester, 'Update icons');
    expect(app.icons, {'Zwift': 1355699539});
    expect(app.removedFrom, isNull);
  });

  testWidgets('checks again for pins added in Remote before writing', (
    tester,
  ) async {
    await show(tester);
    await configure(tester);
    await tap(tester, 'Set up Moonlight');
    app.shortcuts = const MoonlightShortcuts(pinnedIds: {1355699539});
    await tap(tester, 'I can see the selected games in Moonlight');
    await tap(tester, 'Create icons');
    expect(app.icons, isNull);
    expect(find.text('Streams ready'), findsOneWidget);
  });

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
