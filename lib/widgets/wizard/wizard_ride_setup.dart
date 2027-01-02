import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../models/device_model.dart';
import '../../providers/app_provider.dart';
import '../../services/ride_setup.dart';
import '../../theme/app_theme.dart';
import '../mcp_server_dialog.dart';

enum RideSetupStage { checking, tryIt, unsure, notShowing, ready }

/// Setup progress for one tablet. It lives in the install session, so leaving
/// and reopening the last step neither repeats nor loses it.
class RideSetupController extends ChangeNotifier {
  final bool Function(DeviceModel? device) belongsTo;
  RideSetupController({required this.belongsTo});

  RideSetupStage stage = RideSetupStage.checking;
  final Map<RideCheck, RideCheckState> results = {};
  bool started = false;
  bool working = false;
  bool unreachable = false;
  bool fixTried = false;
  bool couldNotOpen = false;
  bool opening = false;

  /// Kept for when the cable is unplugged and no tablet is selected.
  int? apiLevel;

  /// Whether the tablet said the numbers are up, or null if it couldn't.
  bool? overlayRunning;

  /// Still off after OpenPelo tried to turn them on.
  final Set<RideCheck> refused = {};

  Set<RideCheck> get toFix => {
    for (final entry in results.entries)
      if (entry.value == RideCheckState.needsFix) entry.key,
  };
  bool get appMissing =>
      results[RideCheck.installed] == RideCheckState.needsFix;

  void _update(void Function() change) {
    change();
    notifyListeners();
  }

  // Another quick job, such as reading the Home screen, can hold the tablet.
  Future<DeviceModel?> _waitForTablet(AppProvider provider) async {
    for (var i = 0; i < 60 && provider.isBusy; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 250));
    }
    final device = provider.selectedDevice;
    if (!belongsTo(device)) return null;
    apiLevel = device?.apiLevel ?? apiLevel;
    return provider.isBusy ? null : device;
  }

  /// Checks the tablet. With [fix], turns on what is off and checks again.
  Future<void> run(AppProvider provider, {required bool fix}) async {
    if (working) return;
    _update(() {
      stage = RideSetupStage.checking;
      started = true;
      working = true;
      unreachable = false;
      fixTried = fix;
      results.clear();
    });
    Map<RideCheck, RideCheckState>? found;
    try {
      final device = await _waitForTablet(provider);
      if (device != null) {
        found = await provider.checkRideSetup(
          device,
          fix: fix ? RideCheck.values.toSet() : const {},
          onResult: (item, state) => _update(() => results[item] = state),
        );
        // Choose Apps would otherwise still list it as installed.
        if (appMissing) await provider.refreshInstalledApps();
      }
    } finally {
      _update(() {
        working = false;
        unreachable = found == null;
        // Anything read so far may have come from another tablet.
        if (found == null) results.clear();
        if (found != null) {
          final off = toFix;
          if (fix) refused.addAll(off);
          refused.retainAll(off);
        }
      });
    }
  }

  Future<void> openOnTablet(AppProvider provider) async {
    if (working) return;
    _update(() => working = opening = true);
    var opened = false;
    bool? running;
    try {
      final device = await _waitForTablet(provider);
      if (device != null) {
        opened = await provider.openGrupetto(device);
        running = await provider.isGrupettoOverlayRunning(device);
      }
    } finally {
      _update(() {
        working = opening = false;
        couldNotOpen = !opened;
        overlayRunning = running;
        stage = RideSetupStage.tryIt;
      });
    }
  }

  /// The rider sees no numbers: look for the reason before giving advice.
  Future<void> findProblem(AppProvider provider) async {
    if (working) return;
    await run(provider, fix: false);
    // Offering a fix that already failed would only go in circles.
    if (unreachable || appMissing || toFix.difference(refused).isNotEmpty) {
      return;
    }
    _update(() => working = true);
    bool? running;
    try {
      final device = await _waitForTablet(provider);
      if (device != null) {
        running = await provider.isGrupettoOverlayRunning(device);
      }
    } finally {
      _update(() {
        working = false;
        overlayRunning = running;
        stage = RideSetupStage.notShowing;
      });
    }
  }

  /// Grupetto's settings page shows live numbers too, so a "Yes" can come from
  /// there. Check that they will also show over other apps.
  Future<void> confirmNumbers(AppProvider provider) async {
    if (working) return;
    _update(() => working = true);
    bool? running;
    try {
      final device = await _waitForTablet(provider);
      if (device != null) {
        running = await provider.isGrupettoOverlayRunning(device);
      }
    } finally {
      _update(() {
        working = false;
        overlayRunning = running;
        stage = switch (running) {
          true => RideSetupStage.ready,
          false => RideSetupStage.notShowing,
          null => RideSetupStage.unsure,
        };
      });
    }
  }

  /// The tablet can't answer, so the rider looked for themselves.
  void riderConfirmed() {
    if (working) return;
    _update(() => stage = RideSetupStage.ready);
  }

  /// Another check would fail too, so go straight to what the rider can do.
  void riderSeesNothing() {
    if (working) return;
    _update(() => stage = RideSetupStage.notShowing);
  }
}

/// The last setup page for riders: OpenPelo sets Grupetto up, the rider tries
/// it, and then it says they can ride.
class WizardRideSetup extends StatelessWidget {
  final RideSetupController controller;
  final VoidCallback onBackToChooseApps;

  /// True once the tablet's Home button opens a screen that lists Grupetto.
  final bool grupettoOnHomeScreen;

  /// True when a home screen app is installed and can be chosen on this page.
  final bool canSetHomeScreen;

  const WizardRideSetup({
    super.key,
    required this.controller,
    required this.onBackToChooseApps,
    required this.grupettoOnHomeScreen,
    required this.canSetHomeScreen,
  });

  static const _labels = {
    RideCheck.installed: 'Grupetto is on your bike',
    RideCheck.overlay: 'Your ride numbers can show on the screen',
    RideCheck.sharing: 'Your bike is allowed to share its numbers',
    RideCheck.keepRunning: 'It will keep running for the whole ride',
  };
  static const _problems = {
    RideCheck.overlay:
        'Your ride numbers aren’t allowed to show on the screen.',
    RideCheck.sharing:
        'Your bike isn’t allowed to share its numbers with other apps.',
    RideCheck.keepRunning: 'Android may stop it in the middle of a ride.',
  };

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: controller,
    builder: (context, _) {
      final provider = context.watch<AppProvider>();
      return switch (controller.stage) {
        RideSetupStage.checking => _checking(context, provider),
        RideSetupStage.tryIt => _tryIt(context, provider),
        RideSetupStage.unsure => _unsure(context, provider),
        RideSetupStage.notShowing => _notShowing(context, provider),
        RideSetupStage.ready => _ready(context, provider),
      };
    },
  );

  Widget _checking(BuildContext context, AppProvider provider) {
    final c = controller;
    final problems = c.toFix;
    String heading, body;
    Widget? action;
    var warn = false;
    if (c.working || !c.started) {
      heading = c.opening
          ? 'Opening Grupetto on the bike'
          : 'Setting up your ride numbers';
      body = 'You don’t need to touch anything.';
    } else if (c.unreachable) {
      warn = true;
      heading = 'OpenPelo can’t reach your bike';
      body =
          'Turn the bike’s screen on and check the cable or Wi-Fi. Then try again.';
      action = _primary(
        'Try again',
        () => unawaited(c.run(provider, fix: c.fixTried)),
      );
    } else if (c.appMissing) {
      warn = true;
      heading = 'Grupetto isn’t on your bike';
      body = 'Go back and choose it again. OpenPelo will install it for you.';
      action = _primary('Choose apps', onBackToChooseApps);
    } else if (problems.isNotEmpty) {
      warn = true;
      heading = problems.length == 1
          ? 'One thing needs fixing'
          : '${problems.length} things need fixing';
      body = [
        for (final item in problems) _problems[item]!,
        c.fixTried
            ? 'OpenPelo couldn’t turn this on. Continue, and Grupetto will ask for it on the bike.'
            : 'OpenPelo can turn this on for you.',
      ].join(' ');
      action = Wrap(
        spacing: 12,
        runSpacing: 10,
        children: [
          _primary(
            c.fixTried ? 'Try again' : 'Fix it for me',
            () => unawaited(c.run(provider, fix: true)),
          ),
          if (c.fixTried)
            _secondary(
              'Continue on the bike',
              () => unawaited(c.openOnTablet(provider)),
            ),
        ],
      );
    } else {
      final unsure = c.results.containsValue(RideCheckState.unknown);
      heading = unsure ? 'Almost done' : 'Your bike is set up';
      body = unsure
          ? 'OpenPelo couldn’t check everything. If Grupetto asks for something on the bike, say yes.'
          : 'One quick check on the bike is left.';
      action = _primary('Continue', () => unawaited(c.openOnTablet(provider)));
    }

    return _RideCard(
      heading: heading,
      body: body,
      border: warn ? AppColors.warning : null,
      children: [
        if (!c.unreachable || c.results.isNotEmpty) ...[
          _checkList(context),
          const SizedBox(height: 16),
        ],
        ?action,
        if (c.fixTried && !c.unreachable) ...[
          const SizedBox(height: 12),
          _note(
            context,
            'Android needs Location allowed for Bluetooth to work, so OpenPelo allows it for Grupetto.',
          ),
        ],
      ],
    );
  }

  Widget _checkList(BuildContext context) {
    final current = controller.working
        ? RideCheck.values
              .where((item) => !controller.results.containsKey(item))
              .firstOrNull
        : null;
    return Column(
      children: [
        for (final item in RideCheck.values)
          if (controller.working || controller.results.containsKey(item))
            _CheckRow(
              label: _labels[item]!,
              state: controller.results[item],
              active: item == current,
            ),
      ],
    );
  }

  Widget _tryIt(BuildContext context, AppProvider provider) {
    final c = controller;
    return LayoutBuilder(
      builder: (context, constraints) {
        final steps = Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final (i, step) in [
              if (c.couldNotOpen) _openGrupettoStep(provider.selectedDevice),
              if (c.refused.contains(RideCheck.overlay))
                'On the bike, tap **Grant Permission** and turn on the switch for Grupetto. Then go back.',
              // Grupetto swaps this button once its numbers are on.
              c.overlayRunning == true
                  ? 'On the bike, tap **Ride (hide settings)**.'
                  : 'On the bike, tap **Show metrics**, then **Ride (hide settings)**.',
              'If the bike asks about USB, tap **OK**.',
              'Pedal for a few seconds.',
            ].indexed)
              _NumberedStep(number: i + 1, text: step),
          ],
        );
        return _RideCard(
          heading: 'Now hop on the bike',
          body: c.couldNotOpen
              ? 'Grupetto shows your ride numbers.'
              : 'We opened Grupetto on the bike’s screen. It shows your ride numbers.',
          children: [
            if (constraints.maxWidth >= 720)
              Row(
                children: [
                  Expanded(child: steps),
                  const SizedBox(width: 24),
                  const SizedBox(width: 320, child: _BikeScreen()),
                ],
              )
            else
              steps,
            const SizedBox(height: 20),
            _title(context, 'Do you see numbers that change as you pedal?'),
            const SizedBox(height: 12),
            if (c.working)
              const _Working('Checking the bike…')
            else
              Wrap(
                spacing: 12,
                runSpacing: 10,
                children: [
                  _primary(
                    'Yes, I see them',
                    () => unawaited(c.confirmNumbers(provider)),
                  ),
                  _secondary(
                    'No, help me fix it',
                    () => unawaited(c.findProblem(provider)),
                  ),
                ],
              ),
          ],
        );
      },
    );
  }

  Widget _unsure(BuildContext context, AppProvider provider) {
    final c = controller;
    return _RideCard(
      border: AppColors.warning,
      heading: 'OpenPelo couldn’t check your bike',
      body:
          'Turn the bike’s screen on and check the cable or Wi-Fi. Then check again.',
      children: [
        if (c.working)
          const _Working('Checking the bike…')
        else ...[
          _primary('Check again', () => unawaited(c.confirmNumbers(provider))),
          const SizedBox(height: 24),
          _title(context, 'Or look for yourself'),
          const SizedBox(height: 10),
          for (final (i, step) in const [
            'On the bike, if you see **Show metrics**, tap it.',
            'Tap **Ride (hide settings)**. The settings page goes away.',
            'Your ride numbers should still be on the screen.',
          ].indexed)
            _NumberedStep(number: i + 1, text: step),
          const SizedBox(height: 8),
          Wrap(
            spacing: 12,
            runSpacing: 10,
            children: [
              _secondary('My numbers are there', c.riderConfirmed),
              _secondary('They’re not there', c.riderSeesNothing),
            ],
          ),
        ],
      ],
    );
  }

  Widget _notShowing(BuildContext context, AppProvider provider) {
    final c = controller;
    final running = c.overlayRunning;
    final device = provider.selectedDevice;
    return _RideCard(
      border: AppColors.warning,
      heading: switch (running) {
        false => 'Your ride numbers aren’t on yet',
        true => 'Grupetto is on, but it isn’t getting numbers',
        null => 'Let’s try that again',
      },
      body: switch (running) {
        false =>
          'Grupetto is open, but its numbers won’t show over other apps yet. Open it again and tap Show metrics.',
        true =>
          'This usually clears up when Grupetto starts fresh. Here’s how:',
        null => 'Starting Grupetto fresh usually helps. Here’s how:',
      },
      children: [
        if (running != false)
          for (final (i, step) in const [
            'On the bike, open Grupetto and tap **Quit Grupetto**.',
            'Come back here and choose **Open Grupetto again**.',
            'If the bike asks about USB, tap **OK**.',
          ].indexed)
            _NumberedStep(number: i + 1, text: step),
        const SizedBox(height: 8),
        if (c.working)
          const _Working('Opening Grupetto…')
        else
          _primary(
            'Open Grupetto again',
            () => unawaited(c.openOnTablet(provider)),
          ),
        const SizedBox(height: 8),
        TextButton(
          onPressed: device == null || !c.belongsTo(device)
              ? null
              : () => showDeviceReport(context, provider, device),
          child: const Text('Still stuck? Make a report to send for help'),
        ),
      ],
    );
  }

  // Android's app page has had an Open button only since version 10.
  bool _needsHomeScreen(DeviceModel? device) =>
      !grupettoOnHomeScreen &&
      (device?.apiLevel ?? controller.apiLevel ?? 29) < 29;

  String _openGrupettoStep(DeviceModel? device) => grupettoOnHomeScreen
      ? 'On the bike, press Home and open **Grupetto**.'
      : _needsHomeScreen(device)
      ? 'On the bike, open **Grupetto** from your new home screen.'
      : 'On the bike, go to Settings, then Apps, then **Grupetto**, and tap **Open**.';

  Widget _ready(BuildContext context, AppProvider provider) {
    final device = provider.selectedDevice;
    final onCable = device?.transport == 'usb' && controller.belongsTo(device);
    return _RideCard(
      background: AppColors.success,
      icon: Icons.check_circle,
      heading: 'You’re ready to ride',
      body: onCable ? 'You can unplug the cable when you’re done here.' : null,
      children: [
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(10),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _title(context, 'To start your next ride'),
              const SizedBox(height: 10),
              for (final (i, step) in [
                _openGrupettoStep(device),
                'Tap **Show metrics**, then **Ride (hide settings)**, and pedal.',
              ].indexed)
                _NumberedStep(number: i + 1, text: step),
              if (_needsHomeScreen(device)) ...[
                _note(
                  context,
                  canSetHomeScreen
                      ? 'One more thing: set your home screen below, so you can find Grupetto.'
                      : 'One more thing: your bike needs a home screen app, such as Bike Studio, so you can find Grupetto.',
                ),
                if (!canSetHomeScreen) ...[
                  const SizedBox(height: 12),
                  _secondary('Add a home screen', onBackToChooseApps),
                ],
              ],
            ],
          ),
        ),
      ],
    );
  }

  static const _buttonText = TextStyle(
    fontSize: 17,
    fontWeight: FontWeight.w600,
  );

  static Widget _primary(String label, VoidCallback onPressed) => FilledButton(
    style: FilledButton.styleFrom(
      minimumSize: const Size(0, 52),
      padding: const EdgeInsets.symmetric(horizontal: 28),
    ),
    onPressed: onPressed,
    child: Text(label, style: _buttonText),
  );

  static Widget _secondary(String label, VoidCallback onPressed) =>
      OutlinedButton(
        style: OutlinedButton.styleFrom(
          minimumSize: const Size(0, 52),
          padding: const EdgeInsets.symmetric(horizontal: 28),
        ),
        onPressed: onPressed,
        child: Text(label, style: _buttonText),
      );

  static Widget _title(BuildContext context, String text) => Text(
    text,
    style: Theme.of(context).textTheme.titleLarge?.copyWith(
      color: AppColors.ink,
      fontWeight: FontWeight.w700,
    ),
  );

  static Widget _note(BuildContext context, String text) => Text(
    text,
    style: Theme.of(context).textTheme.bodyMedium?.copyWith(
      color: Theme.of(context).colorScheme.onSurfaceVariant,
    ),
  );
}

class _RideCard extends StatelessWidget {
  final String heading;
  final String? body;
  final Color? border;
  final Color? background;
  final IconData? icon;
  final List<Widget> children;

  const _RideCard({
    required this.heading,
    required this.children,
    this.body,
    this.border,
    this.background,
    this.icon,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final onDark = background != null;
    return Card(
      margin: EdgeInsets.zero,
      color: background,
      shape: border == null
          ? null
          : RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
              side: BorderSide(color: border!, width: 2),
            ),
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                if (icon != null) ...[
                  Icon(icon, size: 40, color: Colors.white),
                  const SizedBox(width: 14),
                ],
                Expanded(
                  child: Semantics(
                    header: true,
                    liveRegion: true,
                    child: Text(
                      heading,
                      style: theme.textTheme.headlineSmall?.copyWith(
                        color: onDark ? Colors.white : AppColors.ink,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                ),
              ],
            ),
            if (body != null) ...[
              const SizedBox(height: 6),
              Text(
                body!,
                style: theme.textTheme.bodyLarge?.copyWith(
                  color: onDark
                      ? Colors.white
                      : theme.colorScheme.onSurfaceVariant,
                  height: 1.4,
                ),
              ),
            ],
            const SizedBox(height: 18),
            ...children,
          ],
        ),
      ),
    );
  }
}

class _CheckRow extends StatelessWidget {
  final String label;
  final RideCheckState? state;
  final bool active;

  const _CheckRow({
    required this.label,
    required this.state,
    required this.active,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final quiet = theme.colorScheme.onSurfaceVariant;
    // The theme's amber is too light for small text on white.
    const amberText = Color(0xFF8A5300);
    final (icon, color, note) = switch (state) {
      RideCheckState.good => (Icons.check_circle, AppColors.success, 'Done'),
      RideCheckState.needsFix => (
        Icons.error_outline,
        amberText,
        'Needs fixing',
      ),
      RideCheckState.unknown => (Icons.help_outline, quiet, 'Couldn’t check'),
      null => (
        Icons.radio_button_unchecked,
        quiet,
        active ? 'Working on it' : '',
      ),
    };
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 9),
      child: Row(
        children: [
          SizedBox.square(
            dimension: 26,
            child: active
                ? const Padding(
                    padding: EdgeInsets.all(3),
                    child: CircularProgressIndicator(strokeWidth: 2.5),
                  )
                : Icon(icon, color: color, size: 26),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Text(
              label,
              style: theme.textTheme.titleMedium?.copyWith(
                color: AppColors.ink,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
          const SizedBox(width: 12),
          Text(
            note,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: color,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}

/// A large numbered instruction. Text between `**` is shown in bold.
class _NumberedStep extends StatelessWidget {
  final int number;
  final String text;
  const _NumberedStep({required this.number, required this.text});

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 14),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        CircleAvatar(
          radius: 15,
          backgroundColor: AppColors.ink,
          foregroundColor: Colors.white,
          child: Text(
            '$number',
            style: const TextStyle(fontWeight: FontWeight.w700),
          ),
        ),
        const SizedBox(width: 14),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.only(top: 3),
            child: Text.rich(
              TextSpan(
                children: [
                  for (final (i, part) in text.split('**').indexed)
                    TextSpan(
                      text: part,
                      style: i.isOdd
                          ? const TextStyle(fontWeight: FontWeight.w700)
                          : null,
                    ),
                ],
              ),
              style: Theme.of(context).textTheme.titleMedium?.copyWith(
                color: AppColors.ink,
                fontWeight: FontWeight.w400,
                height: 1.35,
              ),
            ),
          ),
        ),
      ],
    ),
  );
}

class _Working extends StatelessWidget {
  final String text;
  const _Working(this.text);

  @override
  Widget build(BuildContext context) => Row(
    children: [
      const SizedBox.square(
        dimension: 22,
        child: CircularProgressIndicator(strokeWidth: 2.5),
      ),
      const SizedBox(width: 12),
      Flexible(child: Text(text, style: const TextStyle(fontSize: 17))),
    ],
  );
}

/// What the rider should see on the tablet.
class _BikeScreen extends StatelessWidget {
  const _BikeScreen();

  @override
  Widget build(BuildContext context) => Semantics(
    label: 'The bike’s screen with power, cadence and resistance on it',
    image: true,
    excludeSemantics: true,
    child: AspectRatio(
      aspectRatio: 16 / 9,
      child: Container(
        padding: const EdgeInsets.only(bottom: 14),
        alignment: Alignment.bottomCenter,
        decoration: BoxDecoration(
          color: AppColors.secondary,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: AppColors.ink, width: 10),
        ),
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
            decoration: BoxDecoration(
              color: AppColors.ink,
              borderRadius: BorderRadius.circular(8),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              spacing: 22,
              children: [
                for (final (value, name) in const [
                  ('96', 'Power'),
                  ('78', 'Cadence'),
                  ('35', 'Resistance'),
                ])
                  Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        value,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 24,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      Text(
                        name,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 12,
                        ),
                      ),
                    ],
                  ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}
