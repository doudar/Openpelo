import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:openpelo/models/app_model.dart';
import 'package:openpelo/models/device_model.dart';
import 'package:openpelo/providers/app_provider.dart';
import 'package:openpelo/services/adb_service.dart';
import 'package:openpelo/services/ride_setup.dart';
import 'package:openpelo/theme/app_theme.dart';
import 'package:openpelo/widgets/wizard/wizard_ride_setup.dart';
import 'package:openpelo/widgets/wizard/wizard_step_install_finish.dart';

/// A tablet that remembers what it was told to allow.
class _Tablet extends AdbService {
  _Tablet() : super(onLog: (_, _) {});

  bool reachable = true;
  bool hasGrupetto = true;
  bool overlayAllowed = false;
  bool refuseOverlay = false;
  bool batteryAnswers = true;
  bool overlayRunning = false;
  bool launches = true;
  List<Map<String, String>> launchers = const [];
  final granted = <String>{};
  final batteryExempt = <String>{'com.android.shell'};
  final commands = <String>[];
  String hardware = 'HW_BIKE';
  void Function(String command)? onCommand;

  @override
  Future<ProcessResult> runAdbCommand(
    List<String> args, {
    bool allowFailure = false,
    Duration? timeout,
    bool logOutput = true,
  }) async {
    if (!reachable) return ProcessResult(1, 1, '', 'device offline');
    final command = args.skip(3).join(' ');
    commands.add(command);
    onCommand?.call(command);
    final parts = command.split(' ');
    String out = '';
    if (command.startsWith('getprop')) {
      out = 'Peloton\n$hardware\n';
    } else if (command.startsWith('pm list packages')) {
      out = hasGrupetto ? 'package:$grupettoPackage\n' : '';
    } else if (command.startsWith('appops get')) {
      out = overlayAllowed
          ? 'SYSTEM_ALERT_WINDOW: allow\n'
          : 'No operations.\n';
    } else if (command.startsWith('appops set')) {
      if (!refuseOverlay) overlayAllowed = true;
    } else if (command.startsWith('pm grant')) {
      granted.add(parts.last);
    } else if (command.startsWith('dumpsys package')) {
      out = _packageDump({
        for (final name in const [
          'ACCESS_FINE_LOCATION',
          'BLUETOOTH_ADVERTISE',
          'BLUETOOTH_CONNECT',
          'BLUETOOTH_SCAN',
        ])
          'android.permission.$name': granted.contains(
            'android.permission.$name',
          ),
      });
    } else if (command.startsWith('dumpsys deviceidle whitelist +')) {
      batteryExempt.add(parts.last.substring(1));
    } else if (command == 'dumpsys deviceidle whitelist') {
      out = batteryAnswers
          ? batteryExempt.map((p) => 'user,$p,10123\n').join()
          : '';
    } else if (command.startsWith('dumpsys activity services')) {
      out = 'ACTIVITY MANAGER SERVICES (dumpsys activity services)\n';
      if (overlayRunning) {
        out +=
            '  * ServiceRecord{1a2b u0 $grupettoPackage/.overlay.OverlayService}\n'
            '    isForeground=true foregroundId=1\n';
      }
    } else if (command.startsWith('monkey')) {
      out = launches ? 'Events injected: 1\n' : 'No activities found to run\n';
    }
    return ProcessResult(1, 0, out, '');
  }

  @override
  Future<List<Map<String, String>>> getInstalledLaunchers(
    String serial,
  ) async => launchers;

  @override
  Future<String?> getDefaultLauncherComponent(String serial) async => null;
}

String _packageDump(Map<String, bool> permissions, {int user = 0}) =>
    '''
Packages:
  Package [$grupettoPackage] (abc):
    install permissions:
      android.permission.INTERNET: granted=true
    User $user: ceDataInode=1 installed=true
      runtime permissions:
${permissions.entries.map((e) => '        ${e.key}: granted=${e.value}, flags=[ USER_SET ]').join('\n')}
''';

DeviceModel _bike({int apiLevel = 29, String transport = 'usb'}) => DeviceModel(
  serial: 'BIKE',
  status: 'device',
  transport: transport,
  name: 'Peloton Bike+',
  manufacturer: 'Peloton',
  hardwareSerial: 'HW_BIKE',
  apiLevel: apiLevel,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('reading the tablet', () {
    const good = RideCheckState.good;
    const needsFix = RideCheckState.needsFix;
    const unknown = RideCheckState.unknown;

    test('installed', () {
      const parse = RideSetupService.parseInstalled;
      expect(parse('package:$grupettoPackage\n'), good);
      expect(parse('package:$grupettoPackage.beta\n'), needsFix);
      expect(parse(''), needsFix);
      expect(parse('Error: no service'), unknown);
      expect(parse(null), unknown);
    });

    test('overlay', () {
      const parse = RideSetupService.parseOverlay;
      expect(parse('SYSTEM_ALERT_WINDOW: allow; time=+1m ago'), good);
      expect(parse('SYSTEM_ALERT_WINDOW: ignore'), needsFix);
      expect(parse('No operations.'), needsFix);
      expect(
        parse(
          'Uid mode: SYSTEM_ALERT_WINDOW: ignore\nSYSTEM_ALERT_WINDOW: allow',
        ),
        needsFix,
      );
      expect(
        parse(
          'Uid mode: SYSTEM_ALERT_WINDOW: default\nSYSTEM_ALERT_WINDOW: allow',
        ),
        good,
      );
      expect(parse('Error: No UID for $grupettoPackage'), unknown);
      expect(parse(''), unknown);
      expect(parse(null), unknown);
    });

    test('permissions count only for the tablet owner', () {
      const location = 'android.permission.ACCESS_FINE_LOCATION';
      RideCheckState parse(String? text) =>
          RideSetupService.parsePermissions(text, const [location]);
      expect(parse(_packageDump({location: true})), good);
      expect(parse(_packageDump({location: false})), needsFix);
      expect(parse(_packageDump({})), needsFix);
      expect(parse(_packageDump({location: true}, user: 10)), unknown);
      expect(parse('Unable to find package'), unknown);
      expect(parse(null), unknown);
    });

    test('battery list', () {
      const parse = RideSetupService.parseBatteryList;
      expect(
        parse('system,com.android.shell,2000\nuser,$grupettoPackage,10123'),
        good,
      );
      expect(parse('system,com.android.shell,2000'), needsFix);
      expect(parse(''), unknown);
      expect(parse(null), unknown);
    });

    test('Android 12 also needs the Bluetooth permissions', () {
      expect(RideSetupService.sharingPermissions(_bike()), [
        'android.permission.ACCESS_FINE_LOCATION',
      ]);
      expect(
        RideSetupService.sharingPermissions(_bike(apiLevel: 31)),
        hasLength(4),
      );
    });
  });

  group('checkRideSetup', () {
    late _Tablet tablet;
    late AppProvider provider;
    late DeviceModel bike;
    setUp(() {
      tablet = _Tablet();
      provider = AppProvider(adbService: tablet);
      addTearDown(provider.dispose);
      bike = _bike();
      provider.devices = [bike];
      provider.selectedDevice = bike;
    });

    bool changedAnything() => tablet.commands.any(
      (c) =>
          c.startsWith('appops set') ||
          c.startsWith('pm grant') ||
          c.contains('whitelist +'),
    );

    test('only looks unless asked to fix', () async {
      final found = await provider.checkRideSetup(bike);
      expect(found![RideCheck.overlay], RideCheckState.needsFix);
      expect(found[RideCheck.sharing], RideCheckState.needsFix);
      expect(found[RideCheck.keepRunning], RideCheckState.needsFix);
      expect(changedAnything(), isFalse);
    });

    test('turns on what is off and reads it back', () async {
      final found = await provider.checkRideSetup(
        bike,
        fix: RideCheck.values.toSet(),
      );
      expect(found!.values.toSet(), {RideCheckState.good});
      expect(provider.isBusy, isFalse);
    });

    test('a refused change is not reported as done', () async {
      tablet.refuseOverlay = true;
      final found = await provider.checkRideSetup(
        bike,
        fix: RideCheck.values.toSet(),
      );
      expect(found![RideCheck.overlay], RideCheckState.needsFix);
      expect(found[RideCheck.sharing], RideCheckState.good);
    });

    test('a different tablet at the same address is left alone', () async {
      final other = DeviceModel(
        serial: 'BIKE',
        status: 'device',
        transport: 'wifi',
        manufacturer: 'Peloton',
        hardwareSerial: 'HW_OTHER',
        apiLevel: 29,
      );
      provider.devices = [other];
      provider.selectedDevice = other;
      expect(
        await provider.checkRideSetup(other, fix: RideCheck.values.toSet()),
        isNull,
      );
      expect(changedAnything(), isFalse);
    });

    test('an address handed over partway changes nothing', () async {
      tablet.onCommand = (command) {
        if (command.startsWith('appops get')) tablet.hardware = 'HW_OTHER';
      };
      expect(
        await provider.checkRideSetup(bike, fix: RideCheck.values.toSet()),
        isNull,
      );
      expect(changedAnything(), isFalse);
    });

    test('results from a replaced tablet are not reported', () async {
      tablet.onCommand = (command) {
        if (command.startsWith('appops get')) tablet.hardware = 'HW_OTHER';
      };
      expect(await provider.checkRideSetup(bike), isNull);
    });

    test('another tablet cannot confirm the numbers', () async {
      tablet.overlayRunning = true;
      expect(await provider.isGrupettoOverlayRunning(bike), isTrue);
      tablet.hardware = 'HW_OTHER';
      expect(await provider.isGrupettoOverlayRunning(bike), isNull);
    });

    test('choosing another tablet partway stops the changes', () async {
      tablet.onCommand = (command) {
        if (command.startsWith('appops get')) {
          provider.selectedDevice = _bike(transport: 'wifi');
        }
      };
      expect(
        await provider.checkRideSetup(bike, fix: RideCheck.values.toSet()),
        isNull,
      );
      expect(changedAnything(), isFalse);
    });

    test(
      'Android 12 Bluetooth permissions are granted and read back',
      () async {
        final tablet12 = _bike(apiLevel: 31);
        provider.devices = [tablet12];
        provider.selectedDevice = tablet12;
        final found = await provider.checkRideSetup(
          tablet12,
          fix: RideCheck.values.toSet(),
        );
        expect(found![RideCheck.sharing], RideCheckState.good);
        expect(tablet.granted, hasLength(4));
      },
    );

    test('stops at a missing app', () async {
      tablet.hasGrupetto = false;
      final found = await provider.checkRideSetup(
        bike,
        fix: RideCheck.values.toSet(),
      );
      expect(found, {RideCheck.installed: RideCheckState.needsFix});
      expect(changedAnything(), isFalse);
    });
  });

  group('last setup page', () {
    late _Tablet tablet;
    late AppProvider provider;

    Future<WizardInstallSession> show(
      WidgetTester tester, {
      required bool installedNow,
      Size size = const Size(1100, 1000),
      String transport = 'usb',
      int apiLevel = 29,
      bool connected = true,
      Set<String> otherPackages = const {},
    }) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      provider = AppProvider(adbService: tablet);
      addTearDown(provider.dispose);
      final bike = _bike(transport: transport, apiLevel: apiLevel);
      if (connected) {
        provider.devices = [bike];
        provider.selectedDevice = bike;
      }
      final app = AppModel(
        name: 'Grupetto',
        description: '',
        url: 'https://example.org/grupetto.apk',
        packageId: grupettoPackage,
      );
      final session =
          WizardInstallSession(
              deviceScopeKey: bike.identityKey!,
              queuedApps: [if (installedNow) app],
              preExistingInstalledPackages: {grupettoPackage, ...otherPackages},
              catalogLauncherPackages: const {'app.lawnchair'},
            )
            ..hasBatchStarted = true
            ..progressByAppName[app.name] = const WizardAppProgress(
              stage: WizardAppStage.installed,
            );
      await tester.pumpWidget(
        ChangeNotifierProvider<AppProvider>.value(
          value: provider,
          child: MaterialApp(
            theme: AppTheme.light,
            home: Scaffold(
              body: WizardStepInstallFinish(
                session: session,
                onBackToChooseApps: () {},
                onDone: () {},
                onSessionChanged: () {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      return session;
    }

    Future<void> tap(WidgetTester tester, String label) async {
      await tester.ensureVisible(find.text(label));
      await tester.pumpAndSettle();
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
    }

    setUp(() => tablet = _Tablet());

    testWidgets('a new install goes from setup to ready', (tester) async {
      await show(tester, installedNow: true);
      expect(find.text('Your bike is set up'), findsOneWidget);
      expect(find.text('Done'), findsNWidgets(4));
      expect(tablet.overlayAllowed, isTrue);
      expect(find.textContaining('Location'), findsOneWidget);
      expect(find.text('Finish later'), findsOneWidget);

      await tap(tester, 'Continue');
      expect(find.text('Now hop on the bike'), findsOneWidget);
      expect(
        tablet.commands,
        contains(startsWith('monkey -p $grupettoPackage')),
      );

      tablet.overlayRunning = true;
      await tap(tester, 'Yes, I see them');
      expect(find.text('You’re ready to ride'), findsOneWidget);
      expect(find.textContaining('unplug the cable'), findsOneWidget);
      expect(find.text('Finish later'), findsNothing);
      expect(find.text('Done — Go to OpenPelo'), findsOneWidget);
    });

    testWidgets('Grupetto that was already there waits for Fix', (
      tester,
    ) async {
      tablet
        ..granted.add('android.permission.ACCESS_FINE_LOCATION')
        ..batteryExempt.add(grupettoPackage);
      await show(tester, installedNow: false);
      expect(find.text('One thing needs fixing'), findsOneWidget);
      expect(tablet.overlayAllowed, isFalse);

      await tap(tester, 'Fix it for me');
      expect(tablet.overlayAllowed, isTrue);
      expect(find.text('Your bike is set up'), findsOneWidget);
    });

    testWidgets('a fix the tablet refuses is not called done', (tester) async {
      tablet.refuseOverlay = true;
      await show(tester, installedNow: true);
      expect(find.text('Your bike is set up'), findsNothing);
      expect(find.textContaining('couldn’t turn this on'), findsOneWidget);
      await tap(tester, 'Continue on the bike');
      expect(find.text('Now hop on the bike'), findsOneWidget);
      expect(find.textContaining('Grant Permission'), findsOneWidget);

      // The same failed fix is not offered again.
      await tap(tester, 'No, help me fix it');
      expect(find.text('Fix it for me'), findsNothing);
      expect(find.text('Your ride numbers aren’t on yet'), findsOneWidget);
      expect(find.textContaining('Make a report'), findsOneWidget);
    });

    testWidgets('no answer is shown as unchecked, not as done', (tester) async {
      tablet.batteryAnswers = false;
      await show(tester, installedNow: true);
      expect(find.text('Almost done'), findsOneWidget);
      expect(find.text('Couldn’t check'), findsOneWidget);
    });

    testWidgets('an unplugged tablet can be tried again', (tester) async {
      tablet.reachable = false;
      await show(tester, installedNow: true);
      expect(find.text('OpenPelo can’t reach your bike'), findsOneWidget);
      tablet.reachable = true;
      await tap(tester, 'Try again');
      expect(find.text('Your bike is set up'), findsOneWidget);
    });

    testWidgets('No looks for the reason first', (tester) async {
      final session = await show(tester, installedNow: true);
      await tap(tester, 'Continue');
      await tap(tester, 'No, help me fix it');
      expect(find.text('Your ride numbers aren’t on yet'), findsOneWidget);

      await tap(tester, 'Open Grupetto again');
      tablet.overlayRunning = true;
      await tap(tester, 'No, help me fix it');
      expect(
        find.text('Grupetto is on, but it isn’t getting numbers'),
        findsOneWidget,
      );

      session.rideSetup.stage = RideSetupStage.tryIt;
      tablet.overlayAllowed = false;
      await session.rideSetup.findProblem(provider);
      await tester.pumpAndSettle();
      expect(find.text('One thing needs fixing'), findsOneWidget);
    });

    testWidgets('a failed launch tells the rider how to open it', (
      tester,
    ) async {
      tablet.launches = false;
      await show(tester, installedNow: true);
      await tap(tester, 'Continue');
      expect(find.textContaining('We opened Grupetto'), findsNothing);
      expect(find.textContaining('go to Settings'), findsOneWidget);
    });

    testWidgets('Yes is checked before saying ready', (tester) async {
      final session = await show(tester, installedNow: true);
      await tap(tester, 'Continue');
      await session.rideSetup.confirmNumbers(provider);
      await tester.pumpAndSettle();
      expect(find.text('You’re ready to ride'), findsNothing);
      expect(find.text('Your ride numbers aren’t on yet'), findsOneWidget);
    });

    testWidgets('no answer is not called ready', (tester) async {
      await show(tester, installedNow: true, size: const Size(360, 740));
      await tap(tester, 'Continue');
      tablet.reachable = false;
      await tap(tester, 'Yes, I see them');
      expect(find.text('You’re ready to ride'), findsNothing);
      expect(find.text('OpenPelo couldn’t check your bike'), findsOneWidget);
      await tap(tester, 'Check again');
      expect(find.text('You’re ready to ride'), findsNothing);
      tablet
        ..reachable = true
        ..overlayRunning = true;
      await tap(tester, 'Check again');
      expect(find.text('You’re ready to ride'), findsOneWidget);
    });

    testWidgets('a rider can confirm when the bike cannot', (tester) async {
      await show(tester, installedNow: true);
      await tap(tester, 'Continue');
      tablet.reachable = false;
      await tap(tester, 'Yes, I see them');
      // The settings page shows numbers too, so they must outlast it.
      expect(find.textContaining('Show metrics'), findsOneWidget);
      expect(find.textContaining('settings page goes away'), findsOneWidget);
      await tap(tester, 'My numbers are there');
      expect(find.text('You’re ready to ride'), findsOneWidget);
    });

    testWidgets('a rider without numbers gets help while offline', (
      tester,
    ) async {
      await show(tester, installedNow: true);
      await tap(tester, 'Continue');
      tablet.reachable = false;
      await tap(tester, 'Yes, I see them');
      await tap(tester, 'They’re not there');
      expect(find.text('Let’s try that again'), findsOneWidget);
      expect(find.text('Open Grupetto again'), findsOneWidget);
    });

    testWidgets('results from another tablet are not left on the page', (
      tester,
    ) async {
      tablet.onCommand = (command) {
        if (command.startsWith('appops get')) tablet.hardware = 'HW_OTHER';
      };
      await show(tester, installedNow: true);
      expect(find.text('OpenPelo can’t reach your bike'), findsOneWidget);
      expect(find.text('Grupetto is on your bike'), findsNothing);
    });

    testWidgets('unplugging does not change the instructions', (tester) async {
      await show(tester, installedNow: true);
      await tap(tester, 'Continue');
      tablet.overlayRunning = true;
      await tap(tester, 'Yes, I see them');
      provider.devices = [];
      provider.selectedDevice = null;
      provider.notifyListeners();
      await tester.pumpAndSettle();
      expect(find.textContaining('go to Settings'), findsOneWidget);
      expect(find.text('Add a home screen'), findsNothing);
    });

    testWidgets('setup starts when the tablet comes back', (tester) async {
      await show(tester, installedNow: true, connected: false);
      expect(tablet.overlayAllowed, isFalse);
      final bike = _bike();
      provider.devices = [bike];
      provider.selectedDevice = bike;
      provider.notifyListeners();
      await tester.pumpAndSettle();
      expect(find.text('Your bike is set up'), findsOneWidget);
    });

    testWidgets('numbers that are already on are left on', (tester) async {
      tablet.overlayRunning = true;
      await show(tester, installedNow: true);
      await tap(tester, 'Continue');
      expect(find.textContaining('Show metrics'), findsNothing);
      expect(find.textContaining('Ride (hide settings)'), findsOneWidget);
    });

    testWidgets('older Android gets a home screen instead of Settings', (
      tester,
    ) async {
      await show(tester, installedNow: true, apiLevel: 24);
      await tap(tester, 'Continue');
      tablet.overlayRunning = true;
      await tap(tester, 'Yes, I see them');
      expect(find.textContaining('go to Settings'), findsNothing);
      expect(find.text('Add a home screen'), findsOneWidget);
    });

    testWidgets('an installed home screen is offered on the page', (
      tester,
    ) async {
      await show(
        tester,
        installedNow: true,
        apiLevel: 24,
        otherPackages: {'app.lawnchair'},
      );
      await tap(tester, 'Continue');
      tablet.overlayRunning = true;
      await tap(tester, 'Yes, I see them');
      expect(find.text('Add a home screen'), findsNothing);
      expect(find.text('Set Default Home Screen'), findsOneWidget);
    });

    testWidgets('an unknown home screen app is not shown as a package', (
      tester,
    ) async {
      const package = 'com.example.home';
      tablet.launchers = const [
        {'package': package, 'component': '$package/.Home', 'label': package},
      ];
      await show(tester, installedNow: true, otherPackages: {package});
      expect(find.textContaining(package), findsNothing);
      expect(find.text('Set your home screen app as Default'), findsOneWidget);
    });

    testWidgets('a refused fix fits a phone', (tester) async {
      tablet.refuseOverlay = true;
      await show(tester, installedNow: true, size: const Size(360, 740));
      await tap(tester, 'Continue on the bike');
      await tap(tester, 'No, help me fix it');
      expect(tester.takeException(), isNull);
    });

    testWidgets('fits a phone', (tester) async {
      await show(tester, installedNow: true, size: const Size(360, 740));
      await tap(tester, 'Continue');
      tablet.overlayRunning = true;
      await tap(tester, 'Yes, I see them');
      expect(tester.takeException(), isNull);
    });

    testWidgets('Wi-Fi riders are not told to unplug', (tester) async {
      await show(tester, installedNow: true, transport: 'wifi');
      await tap(tester, 'Continue');
      tablet.overlayRunning = true;
      await tap(tester, 'Yes, I see them');
      expect(find.textContaining('unplug'), findsNothing);
    });
  });
}
