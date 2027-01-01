import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' show setEquals;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../models/device_model.dart';
import '../providers/app_provider.dart';
import '../services/moonlight_shortcuts.dart';
import '../services/sunshine_api.dart';
import '../services/sunshine_install.dart';
import 'draggable_dialog.dart';
import 'screen_mirror_dialog.dart';

enum _Step { games, sunshine, peloton, done, checking, installed }

class CyclingStreamsDialog extends StatefulWidget {
  const CyclingStreamsDialog({super.key, this.installer, this.createApi});

  final SunshineInstall? installer;
  final SunshineApi Function({
    required String username,
    required String password,
  })?
  createApi;

  @override
  State<CyclingStreamsDialog> createState() => _CyclingStreamsDialogState();
}

class _CyclingStreamsDialogState extends State<CyclingStreamsDialog> {
  late final _install = widget.installer ?? SunshineInstall();
  final _selected = <String>{};
  final _paths = {
    for (final game in SunshineInstall.games) game: TextEditingController(),
  };
  final _username = TextEditingController();
  final _password = TextEditingController();
  final _pin = TextEditingController();
  final _scroll = ScrollController();
  _Step _step = _Step.checking;
  String? _progress;
  String? _error;
  String? _notice;
  bool get _busy => _progress != null;

  SunshineApi? _api;
  String? _savedHost;
  MoonlightShortcuts _shortcuts = const MoonlightShortcuts();
  bool _includePinned = false;
  Map<String, int> get _launcherGames => {
    for (final game in _ids.entries)
      if (_includePinned || !_shortcuts.pinnedIds.contains(game.value))
        game.key: game.value,
  };
  bool get _removingIcons =>
      _launcherGames.isEmpty && _shortcuts.launcherGames.isNotEmpty;
  List<String> get _pinned => [
    for (final game in _ids.entries)
      if (_shortcuts.pinnedIds.contains(game.value)) game.key,
  ];
  String _uuid = '';
  Map<String, int> _ids = {};
  String? _addresses;
  DeviceModel? _target;
  DeviceModel? _editingDevice;
  bool _confirmed = false;

  @override
  void initState() {
    super.initState();
    _scan(checkIcons: true);
  }

  @override
  void dispose() {
    _api?.close();
    for (final controller in [..._paths.values, _username, _password, _pin]) {
      controller.dispose();
    }
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _run(String progress, Future<void> Function() action) async {
    if (_busy) return;
    setState(() {
      _progress = progress;
      _error = _notice = null;
    });
    try {
      await action();
    } catch (error) {
      _error = switch (error) {
        StateError e => e.message,
        FormatException e => e.message,
        SunshineException e => e.message,
        _ =>
          'Could not complete this step. Check the connection and try again.',
      };
    } finally {
      if (mounted) setState(() => _progress = null);
    }
  }

  void _go(_Step step) {
    if (_scroll.hasClients) _scroll.jumpTo(0);
    setState(() {
      _step = step;
      _notice = _error = null;
      _target = null;
      _confirmed = false;
      _addresses = null;
      if (step != _Step.done) {
        _savedHost = null;
        _shortcuts = const MoonlightShortcuts();
        _includePinned = false;
      }
      _pin.clear();
      if (step != _Step.peloton) {
        _api?.close();
        _api = null;
      }
    });
  }

  void _scan({bool checkIcons = false}) => _run(
    'Checking installed apps and stream icons…',
    () async {
      if (checkIcons) _go(_Step.checking);
      try {
        final detected = await _install.detectGames();
        if (!mounted) return;
        for (final entry in detected.entries) {
          if (_paths[entry.key]!.text.isEmpty) {
            _paths[entry.key]!.text = entry.value;
            _selected.add(entry.key);
          }
        }
        if (!checkIcons) return;
        final app = context.read<AppProvider>();
        final device = app.selectedDevice;
        if (device == null || app.usingLocalDevice) return;

        // Native Moonlight pins are only meaningful for a known host and game.
        // The helper's launcher aliases are visible even with Sunshine offline.
        final commands = await _commands(skipInvalid: true);
        if (!mounted || app.selectedDevice != device) return;
        final saved = commands.isEmpty
            ? null
            : await app.savedStreams(device, commands);
        if (!mounted || app.selectedDevice != device) return;
        final shortcuts =
            saved?.shortcuts ??
            MoonlightShortcuts(
              launcherGames: await app.installedStreamIcons(device),
            );
        if (!mounted || app.selectedDevice != device || app.usingLocalDevice) {
          return;
        }
        _ids = saved?.games ?? {};
        _shortcuts = shortcuts;
        if (shortcuts.launcherGames.isEmpty && _pinned.isEmpty) return;
        _target = device;
        _savedHost = saved?.hostName;
        _step = _Step.installed;
      } finally {
        if (_step == _Step.checking) _step = _Step.games;
      }
    },
  );

  void _editGames() {
    _editingDevice = _target;
    _selected
      ..clear()
      ..addAll(_shortcuts.launcherGames)
      ..addAll(_pinned);
    _go(_Step.games);
  }

  Future<void> _choose(String name) async {
    final extension = Platform.isWindows
        ? 'exe'
        : Platform.isMacOS
        ? 'app'
        : null;
    final file = await FilePicker.pickFile(
      dialogTitle: 'Choose $name',
      type: extension == null ? FileType.any : FileType.custom,
      allowedExtensions: extension == null ? null : [extension],
    );
    if (mounted && file?.path != null) {
      _paths[name]!.text = file!.path!;
      _selected.add(name);
    }
  }

  Future<Map<String, String>> _commands({bool skipInvalid = false}) async {
    final commands = <String, String>{};
    for (final game in _selected) {
      try {
        commands[game] = await _install.launchCommand(
          _paths[game]!.text.trim(),
        );
      } on FormatException catch (e) {
        if (skipInvalid) continue;
        throw FormatException('$game — ${e.message}');
      }
    }
    return commands;
  }

  Future<void> _checkSetup(AppProvider app) async {
    final commands = await _commands();
    if (!mounted) return;
    final device = app.selectedDevice;
    final saved = device == null
        ? null
        : await app.savedStreams(device, commands);
    if (!mounted) return;
    if (saved == null ||
        device != app.selectedDevice ||
        !commands.keys.every(saved.games.containsKey)) {
      _go(_Step.sunshine);
      return;
    }
    _go(_Step.peloton);
    _savedHost = saved.hostName ?? 'this computer';
    _target = device;
    _uuid = saved.uuid;
    _ids = saved.games;
    _shortcuts = saved.shortcuts;
  }

  Future<void> _configure() async {
    final commands = await _commands();
    if (!mounted) return;
    final create = widget.createApi ?? SunshineApi.new;
    final api = create(
      username: _username.text.trim(),
      password: _password.text,
    );
    try {
      _uuid = await api.hostUuid();
      if (!mounted) return;
      final ids = await api.configureApps({
        for (final entry in commands.entries)
          '${entry.key} (OpenPelo)': entry.value,
      });
      if (!mounted) return;
      _ids = {for (final game in _selected) game: ids['$game (OpenPelo)']!};
      _password.clear();
      _api = api;
      _go(_Step.peloton);
    } finally {
      if (_api != api) api.close();
    }
  }

  void _openMoonlight(AppProvider app, DeviceModel device) {
    _run('Preparing Moonlight on the tablet…', () async {
      if (_savedHost == null) _target = null;
      _confirmed = false;
      _includePinned = false;
      _pin.clear();
      final opened = await app.prepareMoonlight(device);
      if (!mounted || app.selectedDevice != device) return;
      final shortcuts = await app.streamShortcuts(device, _uuid);
      if (mounted && app.selectedDevice == device) {
        _shortcuts = shortcuts;
        _target = device;
        if (!opened) {
          _notice =
              'Moonlight is installed. Open it from the tablet’s app drawer to continue.';
        }
      }
    });
  }

  Future<void> _pair() async {
    if (!mounted ||
        _target == null ||
        _target != context.read<AppProvider>().selectedDevice ||
        _pin.text.length != 4) {
      return;
    }
    await _run('Sending the PIN to Sunshine…', () async {
      final pin = _pin.text;
      _pin.clear();
      await _api!.pair(pin);
      _notice = 'PIN sent. Check that Moonlight lists the selected games.';
    });
  }

  List<Widget> _pinFields(VoidCallback send) => [
    SizedBox(
      width: 172,
      child: TextField(
        controller: _pin,
        enabled: !_busy,
        keyboardType: TextInputType.number,
        inputFormatters: [
          FilteringTextInputFormatter.digitsOnly,
          LengthLimitingTextInputFormatter(4),
        ],
        decoration: const InputDecoration(labelText: 'Moonlight PIN'),
        onSubmitted: (_) => send(),
      ),
    ),
    ValueListenableBuilder(
      valueListenable: _pin,
      builder: (_, value, _) => OutlinedButton(
        onPressed: !_busy && value.text.length == 4 ? send : null,
        child: const Text('Send PIN'),
      ),
    ),
  ];

  void _openRemote(DeviceModel device, String host) {
    if (_busy || context.read<AppProvider>().selectedDevice != device) return;
    showDialog<void>(
      context: context,
      builder: (_) => ScreenMirrorDialog(
        footer: _api != null && _target == device ? _remotePairing(host) : null,
      ),
    );
  }

  Widget _remotePairing(String host) => StatefulBuilder(
    builder: (context, refresh) {
      // The viewer is a separate route. Keep its feedback in sync with the
      // wizard even if the viewer is closed while Sunshine is responding.
      Future<void> send() async {
        final pending = _pair();
        refresh(() {});
        await pending;
        if (context.mounted) refresh(() {});
      }

      return Padding(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
        child: Wrap(
          spacing: 12,
          runSpacing: 8,
          alignment: WrapAlignment.center,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(
              _progress ??
                  _error ??
                  _notice ??
                  'Select $host in Moonlight. Enter the PIN if prompted.',
              style: _error == null
                  ? null
                  : TextStyle(color: Theme.of(context).colorScheme.error),
            ),
            ..._pinFields(send),
          ],
        ),
      );
    },
  );

  void _createIcons(AppProvider app) {
    _run('Checking shortcuts…', () async {
      final device = _target!;
      // The rider can pin a new shortcut while checking the games in Remote.
      final current = await app.streamShortcuts(device, _uuid);
      if (!mounted || device != app.selectedDevice) return;
      final previous = _launcherGames;
      final existing = _shortcuts.launcherGames;
      _shortcuts = current;
      final games = _launcherGames;
      if (games.keys.any((game) => !previous.containsKey(game)) ||
          !setEquals(existing, current.launcherGames) ||
          (_removingIcons && previous.isNotEmpty)) {
        // Never turn a create/update action into an unreviewed removal.
        _confirmed = false;
        _notice =
            'Moonlight shortcuts changed. Review the icons and try again.';
        return;
      }
      if (games.isNotEmpty) {
        await app.installStreamIcons(device, _uuid, games);
      } else if (_removingIcons) {
        await app.removeStreamIcons(device);
      }
      if (mounted) _go(_Step.done);
    });
  }

  Widget _link(String label, String url) => TextButton.icon(
    onPressed: _busy
        ? null
        : () => _run('Opening browser…', () async {
            if (!await launchUrl(
              Uri.parse(url),
              mode: LaunchMode.externalApplication,
            )) {
              throw StateError('Open this page in your browser — $url');
            }
          }),
    icon: const Icon(Icons.open_in_new, size: 16),
    label: Text(label),
  );

  Widget _icon(String name, double size) => Image.asset(
    'assets/stream-icons/${name.toLowerCase()}.png',
    width: size,
    height: size,
    excludeFromSemantics: true,
  );

  Widget _game(String name) {
    final path = _paths[name]!;
    final checked = _selected.contains(name);
    return Card(
      elevation: 0,
      color: Theme.of(context).colorScheme.surfaceContainerLowest,
      margin: const EdgeInsets.only(top: 10),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(8, 4, 12, 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Checkbox(
                      semanticLabel: 'Stream $name',
                      value: checked,
                      onChanged: _busy
                          ? null
                          : (value) => setState(() {
                              if (value == true) {
                                _selected.add(name);
                              } else {
                                _selected.remove(name);
                              }
                            }),
                    ),
                    _icon(name, 26),
                    const SizedBox(width: 8),
                    Text(name, style: Theme.of(context).textTheme.titleMedium),
                  ],
                ),
                _link('Get $name', SunshineInstall.downloadUrls[name]!),
              ],
            ),
            Padding(
              padding: const EdgeInsets.only(left: 6),
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: path,
                      enabled: !_busy,
                      decoration: InputDecoration(
                        isDense: true,
                        hintText: '$name application path',
                      ),
                      onChanged: (value) => setState(() {
                        if (value.trim().isNotEmpty) {
                          _selected.add(name);
                        } else {
                          _selected.remove(name);
                        }
                      }),
                    ),
                  ),
                  const SizedBox(width: 8),
                  OutlinedButton(
                    onPressed: _busy
                        ? null
                        : () => _run('Choosing $name…', () => _choose(name)),
                    child: const Text('Browse'),
                  ),
                ],
              ),
            ),
            if (path.text.isEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(8, 6, 4, 0),
                child: Text(
                  _install.gameHint(name),
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
          ],
        ),
      ),
    );
  }

  List<Widget> _installed(AppProvider app) {
    final device = _target;
    if (device == null || device != app.selectedDevice) {
      return [
        const Text(
          'The selected Peloton changed. Check the current tablet for stream icons.',
        ),
        Align(
          alignment: Alignment.centerLeft,
          child: OutlinedButton(
            onPressed: _busy ? null : () => _scan(checkIcons: true),
            child: const Text('Check again'),
          ),
        ),
      ];
    }
    final theme = Theme.of(context);
    final launcher = _shortcuts.launcherGames;
    final pinned = _pinned;
    return [
      Text(device.displayName, style: theme.textTheme.bodyMedium),
      const SizedBox(height: 12),
      for (final game in SunshineInstall.games)
        if (launcher.contains(game) || pinned.contains(game))
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: _icon(game, 38),
            title: Text(game),
            subtitle: Text(
              launcher.contains(game)
                  ? 'In the app drawer'
                  : 'Pinned in Moonlight',
            ),
            trailing: Icon(
              Icons.check_circle_outline,
              color: theme.colorScheme.primary,
            ),
          ),
      const Divider(height: 26),
      if (_savedHost != null)
        Text(
          'Moonlight remembers $_savedHost. Keep Sunshine running while you ride.',
        )
      else
        const Text(
          'OpenPelo can see the icons on this tablet. It couldn’t verify the connection to this computer.',
        ),
      const SizedBox(height: 8),
      const Text(
        'Tap an icon on the Peloton to start a ride. Choose Edit games to add games or repair links to this computer.',
      ),
      const SizedBox(height: 12),
      Align(
        alignment: Alignment.centerLeft,
        child: OutlinedButton.icon(
          onPressed: _busy || app.isBusy
              ? null
              : () => _openRemote(device, _savedHost ?? 'this computer'),
          icon: const Icon(Icons.desktop_windows_outlined, size: 18),
          label: const Text('Open Remote'),
        ),
      ),
    ];
  }

  List<Widget> _games(AppProvider app) => [
    if (app.selectedDevice == null) ...[
      const Text(
        'Already installed icons? Connect your Peloton and choose Scan again to check them.',
      ),
      const SizedBox(height: 10),
    ],
    const Text(
      'Use the download links to install your apps on this computer. Open each one, sign in, let it update, then close it. Scan again or browse to select the apps you want to stream.',
    ),
    for (final name in SunshineInstall.games) _game(name),
  ];

  List<Widget> _sunshine() => [
    Text(
      'Sunshine shares this computer’s screen and controls with paired devices. ${_install.installHint}',
    ),
    const SizedBox(height: 12),
    Wrap(
      spacing: 8,
      children: [
        OutlinedButton.icon(
          icon: const Icon(Icons.download, size: 18),
          label: Text(_install.installLabel),
          onPressed: _busy
              ? null
              : () => _run('Starting Sunshine setup…', () async {
                  _notice = await _install.install();
                }),
        ),
        if (!Platform.isLinux)
          _link('Installation guide', SunshineInstall.installGuide),
      ],
    ),
    const Divider(height: 28),
    const Text(
      'Open Sunshine to create a local login, or use your existing one below. Sunshine uses a self-signed certificate, so your browser may warn you at https://localhost:47990.',
    ),
    Align(
      alignment: Alignment.centerLeft,
      child: _link('Open Sunshine', 'https://localhost:47990/'),
    ),
    const SizedBox(height: 8),
    TextField(
      controller: _username,
      enabled: !_busy,
      decoration: const InputDecoration(labelText: 'Sunshine username'),
      onChanged: (_) => setState(() {}),
    ),
    const SizedBox(height: 14),
    TextField(
      controller: _password,
      enabled: !_busy,
      obscureText: true,
      autocorrect: false,
      enableSuggestions: false,
      decoration: const InputDecoration(labelText: 'Sunshine password'),
      onChanged: (_) => setState(() {}),
    ),
    const SizedBox(height: 12),
    Text(
      'OpenPelo will add or update its Sunshine entries for ${_selected.join(', ')}. Your login stays on this computer and is discarded when setup closes.',
    ),
  ];

  List<Widget> _peloton(AppProvider app) {
    final device = app.selectedDevice;
    final host = _savedHost ?? _api?.hostName ?? 'this computer';
    final saved = _savedHost != null;
    final colors = Theme.of(context).colorScheme;
    if (saved && device != _target) {
      return [
        const Text(
          'The selected Peloton changed. Go back to check the new device.',
        ),
      ];
    }
    return [
      Text(
        saved
            ? 'Moonlight remembers $host and Sunshine already has your selected games. Check that you can open the game list on the Peloton.'
            : 'Sunshine is ready on $host. Keep the computer and Peloton on the same local network.',
      ),
      const SizedBox(height: 16),
      if (device == null)
        const Text(
          'Connect your Peloton over USB or Wi-Fi and allow USB debugging. You can reopen this setup after connecting.',
        )
      else ...[
        Text(
          device.displayName,
          style: Theme.of(context).textTheme.titleMedium,
        ),
        const SizedBox(height: 6),
        if (!saved)
          const Text(
            'OpenPelo will install Moonlight if needed and open it on this tablet.',
          ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 10,
          runSpacing: 8,
          children: [
            OutlinedButton.icon(
              onPressed: _busy || app.isBusy
                  ? null
                  : () => _openMoonlight(app, device),
              icon: const Icon(Icons.tablet_android, size: 18),
              label: Text(
                saved
                    ? 'Open Moonlight'
                    : _target == device
                    ? 'Reopen Moonlight'
                    : 'Set up Moonlight',
              ),
            ),
            FilledButton.icon(
              style: _target == device
                  ? null
                  : FilledButton.styleFrom(
                      backgroundColor: colors.secondaryContainer,
                      foregroundColor: colors.onSecondaryContainer,
                    ),
              onPressed: _busy || app.isBusy
                  ? null
                  : () => _openRemote(device, host),
              icon: const Icon(Icons.desktop_windows_outlined, size: 18),
              label: const Text('Open Remote'),
            ),
          ],
        ),
        if (_target == device) ...[
          const Divider(height: 26),
          if (saved) ...[
            const Text(
              'If Moonlight asks for a PIN or a game is missing, run setup again.',
            ),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                onPressed: _busy ? null : () => _go(_Step.sunshine),
                child: const Text('Set up Sunshine'),
              ),
            ),
          ] else ...[
            Text(
              'Use Open Remote or tap the Peloton screen to select $host in Moonlight. If prompted, enter the four-digit PIN here or in the remote viewer.',
            ),
            if (_addresses == null)
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton(
                  onPressed: _busy
                      ? null
                      : () => _run('Checking local addresses…', () async {
                          final ips = await _install.localAddresses();
                          _addresses = ips.isEmpty
                              ? 'No local IPv4 address found. Check the computer’s network connection.'
                              : 'Tap + in Moonlight and enter the address on your Peloton’s network. Try ${ips.join(' or ')}.';
                        }),
                  child: const Text('Computer missing? Show IP addresses'),
                ),
              )
            else
              SelectableText(_addresses!),
            const SizedBox(height: 12),
            Wrap(
              spacing: 12,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                ..._pinFields(_pair),
                _link('Sunshine PIN page', 'https://localhost:47990/pin'),
              ],
            ),
            const SizedBox(height: 10),
          ],
          if (_pinned.isNotEmpty) ...[
            Text(
              'Already pinned in Moonlight for this computer: ${_pinned.join(', ')}.',
            ),
            CheckboxListTile(
              controlAffinity: ListTileControlAffinity.leading,
              contentPadding: EdgeInsets.zero,
              title: const Text('Also show pinned games in the app drawer'),
              value: _includePinned,
              onChanged: _busy
                  ? null
                  : (v) => setState(() => _includePinned = v == true),
            ),
          ],
          if (_launcherGames.isNotEmpty) ...[
            if (_shortcuts.launcherGames.isNotEmpty)
              Text(
                'Existing OpenPelo icons: ${_shortcuts.launcherGames.join(', ')}. Selected icons will be updated in place.',
              ),
            Text(
              'OpenPelo Streams will show only ${_launcherGames.keys.join(', ')} in the app drawer. Use a launcher that shows sideloaded apps, such as Lawnchair.',
            ),
          ] else if (_removingIcons)
            Text(
              'OpenPelo will remove the OpenPelo Streams helper and its app drawer icons for ${_shortcuts.launcherGames.join(', ')}. Your Moonlight pins and pairing will stay in place.',
            ),
          CheckboxListTile(
            controlAffinity: ListTileControlAffinity.leading,
            contentPadding: EdgeInsets.zero,
            title: const Text('I can see the selected games in Moonlight'),
            onChanged: _busy
                ? null
                : (v) => setState(() => _confirmed = v == true),
            value: _confirmed,
          ),
        ],
      ],
    ];
  }

  List<Widget> _done() => [
    Wrap(
      alignment: WrapAlignment.center,
      spacing: 24,
      children: [
        for (final game in _ids.keys)
          Column(
            children: [_icon(game, 52), const SizedBox(height: 4), Text(game)],
          ),
      ],
    ),
    const SizedBox(height: 18),
    if (!_includePinned && _pinned.isNotEmpty)
      Text('Use your existing Moonlight shortcuts for ${_pinned.join(', ')}.'),
    if (_launcherGames.isNotEmpty)
      Text(
        'Tap ${_launcherGames.keys.join(', ')} in the Peloton’s app drawer to start streaming.',
      ),
    const SizedBox(height: 16),
    const Text(
      'Keep the computer awake with Sunshine running. You can disconnect ADB and close OpenPelo.',
    ),
    const SizedBox(height: 16),
    const Text(
      'To switch games, close the cycling app and quit the current session in Moonlight. Disconnecting alone can leave the game running.',
    ),
  ];

  Widget _stepLabel(_Step step, String label) {
    final theme = Theme.of(context);
    final active = _step == step;
    final completed = step.index < _step.index;
    final foreground = active
        ? theme.colorScheme.primary
        : theme.colorScheme.onSurfaceVariant;
    return Semantics(
      selected: active,
      label:
          'Step ${step.index + 1} of 3, $label${completed ? ', complete' : ''}',
      excludeSemantics: true,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          CircleAvatar(
            radius: 11,
            backgroundColor: active
                ? foreground
                : theme.colorScheme.surfaceContainerHighest,
            foregroundColor: active ? theme.colorScheme.onPrimary : foreground,
            child: completed
                ? const Icon(Icons.check_rounded, size: 16)
                : Text(
                    '${step.index + 1}',
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: active ? theme.colorScheme.onPrimary : foreground,
                    ),
                  ),
          ),
          const SizedBox(width: 6),
          Text(
            label,
            style: theme.textTheme.labelLarge?.copyWith(color: foreground),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppProvider>();
    final theme = Theme.of(context);
    final checking = _step == _Step.checking;
    final (title, action, enabled, next) = switch (_step) {
      _Step.checking => ('Checking your streams…', 'Done', false, () {}),
      _Step.installed => (
        _target == app.selectedDevice
            ? 'Stream icons already installed'
            : 'Check your Peloton',
        'Done',
        true,
        () => Navigator.pop(context),
      ),
      _Step.games => (
        'Choose your cycling apps',
        'Continue',
        _selected.isNotEmpty,
        () => _run(
          'Checking apps and saved connections…',
          () => _checkSetup(app),
        ),
      ),
      _Step.sunshine => (
        'Set up Sunshine',
        'Configure Sunshine',
        _username.text.trim().isNotEmpty && _password.text.isNotEmpty,
        () => _run('Saving Sunshine apps…', _configure),
      ),
      _Step.peloton => (
        _savedHost == null ? 'Pair your Peloton' : 'Check Moonlight',
        _removingIcons
            ? 'Remove drawer icons'
            : _launcherGames.isEmpty
            ? 'Use existing shortcuts'
            : _shortcuts.launcherGames.isNotEmpty
            ? 'Update icons'
            : 'Create icons',
        _confirmed &&
            _target != null &&
            _target == app.selectedDevice &&
            !app.isBusy,
        () => _createIcons(app),
      ),
      _Step.done => (
        _launcherGames.isEmpty ? 'Streams ready' : 'Stream icons installed',
        'Done',
        true,
        () => Navigator.pop(context),
      ),
    };
    return PopScope(
      canPop: checking || !_busy,
      child: DraggableDialog(
        width: 640,
        height: switch (_step) {
          _Step.checking => 176,
          _Step.done => 495,
          _Step.installed => 605,
          _ => 695,
        },
        leading: Icon(Icons.cast, color: theme.colorScheme.primary),
        title: Text('Cycling streams', style: theme.textTheme.titleLarge),
        actions: [
          IconButton(
            tooltip: 'Close',
            icon: const Icon(Icons.close),
            onPressed: _busy && !checking ? null : () => Navigator.pop(context),
          ),
        ],
        footer: checking
            ? null
            : Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Divider(height: 1),
                  if (_error ?? _notice ?? _progress case final message?)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 10, 20, 0),
                      child: Text(
                        message,
                        style: TextStyle(
                          color: _error == null
                              ? null
                              : theme.colorScheme.error,
                        ),
                      ),
                    ),
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 20,
                      vertical: 12,
                    ),
                    child: Wrap(
                      alignment: WrapAlignment.end,
                      spacing: 8,
                      children: [
                        if (_step == _Step.installed &&
                            _target == app.selectedDevice)
                          TextButton(
                            onPressed: _busy ? null : _editGames,
                            child: const Text('Edit games'),
                          ),
                        if (_step == _Step.games)
                          TextButton.icon(
                            icon: const Icon(Icons.refresh, size: 18),
                            label: const Text('Scan again'),
                            onPressed: _busy
                                ? null
                                : () => _scan(
                                    checkIcons:
                                        app.selectedDevice != _editingDevice,
                                  ),
                          ),
                        if (_step == _Step.sunshine || _step == _Step.peloton)
                          TextButton(
                            onPressed: _busy
                                ? null
                                : () => _go(
                                    _savedHost != null
                                        ? _Step.games
                                        : _Step.values[_step.index - 1],
                                  ),
                            child: const Text('Back'),
                          ),
                        FilledButton(
                          onPressed: enabled && !_busy ? next : null,
                          child: Text(action),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
        child: Column(
          children: [
            if (_busy)
              const LinearProgressIndicator(minHeight: 2)
            else
              const SizedBox(height: 2),
            Expanded(
              child: SingleChildScrollView(
                controller: _scroll,
                padding: const EdgeInsets.all(20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (_step.index < _Step.done.index) ...[
                      Wrap(
                        spacing: 24,
                        runSpacing: 8,
                        children: [
                          _stepLabel(_Step.games, 'Apps'),
                          _stepLabel(_Step.sunshine, 'Sunshine'),
                          _stepLabel(_Step.peloton, 'Peloton'),
                        ],
                      ),
                      const SizedBox(height: 14),
                    ],
                    Text(title, style: theme.textTheme.titleLarge),
                    const SizedBox(height: 10),
                    ...switch (_step) {
                      _Step.checking => const <Widget>[],
                      _Step.installed => _installed(app),
                      _Step.games => _games(app),
                      _Step.sunshine => _sunshine(),
                      _Step.peloton => _peloton(app),
                      _Step.done => _done(),
                    },
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
