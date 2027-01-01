import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:url_launcher/url_launcher.dart';

/// Local desktop installation and game discovery. Game paths are never run
/// by OpenPelo. They become detached launch commands in Sunshine.
class SunshineInstall {
  SunshineInstall({
    String? operatingSystem,
    Map<String, String>? environment,
    Future<ProcessResult> Function(String, List<String>)? run,
    Future<bool> Function(String)? exists,
  }) : _os = operatingSystem ?? Platform.operatingSystem,
       _env = environment ?? Platform.environment,
       _run = run ?? Process.run,
       _exists = exists ?? _existsOnDisk;

  static const games = ['ROUVY', 'Zwift', 'MyWhoosh'];
  static const downloadUrls = {
    'ROUVY': 'https://account.rouvy.com/get-started',
    'Zwift': 'https://www.zwift.com/download',
    'MyWhoosh': 'https://mywhoosh.com/getting-started-mywhoosh-cycling-app/',
  };
  static const installGuide =
      'https://docs.lizardbyte.dev/projects/sunshine/latest/md_docs_2getting__started.html';

  final String _os;
  final Map<String, String> _env;
  final Future<ProcessResult> Function(String, List<String>) _run;
  final Future<bool> Function(String) _exists;

  bool get supported => const ['windows', 'macos', 'linux'].contains(_os);

  /// Show local addresses only on request, for Moonlight's manual add dialog.
  Future<List<String>> localAddresses() async {
    final interfaces = await NetworkInterface.list(
      type: InternetAddressType.IPv4,
    );
    return {
      for (final network in interfaces)
        for (final ip in network.addresses)
          if (!ip.isLoopback && !ip.isLinkLocal) ip.address,
    }.toList();
  }

  String get installLabel => switch (_os) {
    'windows' => 'Install with WinGet',
    'macos' => 'Install with Homebrew',
    _ => 'Open install guide',
  };

  String get installHint => switch (_os) {
    'windows' =>
      'WinGet opens the Sunshine installer. Review the Windows prompts.',
    'macos' => 'Homebrew installs and starts Sunshine for this login session.',
    'linux' => 'Install the native Sunshine package for your distribution.',
    _ => 'Open OpenPelo on the computer that will run the games.',
  };

  String gameHint(String name) => switch (_os) {
    'windows' when name == 'MyWhoosh' =>
      'Install MyWhoosh or MyWhoosh HD from Microsoft Store, then scan again.',
    'windows' when name == 'Zwift' => 'Choose ZwiftLauncher.exe.',
    'windows' => 'Choose Rouvy.exe.',
    'macos' => 'Install $name in Applications or choose its .app bundle.',
    'linux' => 'No native Linux download. Choose a working local executable.',
    _ => 'Choose the game on your computer.',
  };

  Future<String> install() async {
    switch (_os) {
      case 'windows':
        final local = _env['LOCALAPPDATA'];
        if (local == null) throw StateError('Could not locate WinGet.');
        await _installStep(
          p.windows.join(local, r'Microsoft\WindowsApps\winget.exe'),
          const [
            'install',
            '--id',
            'LizardByte.Sunshine',
            '--exact',
            '--source',
            'winget',
            '--no-upgrade',
            // Show the installer UI but avoid console prompts in OpenPelo.
            '--interactive',
            '--disable-interactivity',
          ],
        );
        return 'Start Sunshine if needed, then open its web interface.';
      case 'macos':
        final brew = await _exists('/opt/homebrew/bin/brew')
            ? '/opt/homebrew/bin/brew'
            : '/usr/local/bin/brew';
        await _installStep(brew, const ['tap', 'LizardByte/homebrew']);
        await _installStep(brew, const [
          'install',
          'lizardbyte/homebrew/sunshine',
        ]);
        // Run as the current user without registering a new login item.
        try {
          await _installStep(brew, const ['services', 'run', 'sunshine']);
        } on StateError {
          return 'Installed. Run sunshine in Terminal and allow screen recording.';
        }
        return 'Allow screen recording when prompted, then open the Sunshine web interface.';
      case 'linux':
        if (!await launchUrl(
          Uri.parse(installGuide),
          mode: LaunchMode.externalApplication,
        )) {
          throw StateError('Could not open the Sunshine installation guide.');
        }
        return 'Install and start Sunshine, then return here.';
      default:
        throw UnsupportedError(installHint);
    }
  }

  Future<void> _installStep(String executable, List<String> args) async {
    final tool = _os == 'windows' ? 'WinGet' : 'Homebrew';
    try {
      final result = await _run(executable, args);
      if (result.exitCode != 0) {
        throw StateError(
          '$tool exited with code ${result.exitCode}. If Sunshine is already '
          'installed, start it. Otherwise use the installation guide.',
        );
      }
    } on ProcessException {
      throw StateError('Could not start $tool. Use the installation guide.');
    }
  }

  static Future<bool> _existsOnDisk(String path) async {
    if (Platform.isMacOS && path.toLowerCase().endsWith('.app')) {
      return File(p.join(path, 'Contents', 'Info.plist')).exists();
    }
    final stat = await FileStat.stat(path);
    return stat.type == FileSystemEntityType.file &&
        (!Platform.isLinux || stat.mode & 0x49 != 0);
  }

  Future<Map<String, String>> detectGames() async {
    final candidates = <String, List<String>>{};
    if (_os == 'windows') {
      final roots = {
        _env['ProgramFiles'],
        _env['ProgramFiles(x86)'],
        _env['ProgramW6432'],
        _env['LOCALAPPDATA'],
        if (_env['LOCALAPPDATA'] case final local?)
          p.windows.join(local, 'Programs'),
      }.whereType<String>();
      candidates['ROUVY'] = [
        for (final root in roots) ...[
          p.windows.join(root, r'VirtualTraining\Rouvy\Rouvy.exe'),
          p.windows.join(root, r'Rouvy\Rouvy.exe'),
        ],
      ];
      candidates['Zwift'] = [
        for (final root in roots)
          p.windows.join(root, r'Zwift\ZwiftLauncher.exe'),
      ];
      candidates['MyWhoosh'] = [
        for (final root in roots)
          p.windows.join(root, r'MyWhoosh\MyWhoosh.exe'),
      ];
    } else if (_os == 'macos') {
      for (final game in games) {
        candidates[game] = [
          '/Applications/$game.app',
          if (_env['HOME'] case final home?) '$home/Applications/$game.app',
        ];
      }
    }
    final found = <String, String>{};
    for (final entry in candidates.entries) {
      for (final path in entry.value) {
        if (await _exists(path)) {
          found[entry.key] = path;
          break;
        }
      }
    }
    if (_os == 'windows') {
      final store = await _myWhooshStoreApp();
      if (store != null) found['MyWhoosh'] = store;
    }
    return found;
  }

  static const _appsFolder = 'shell:AppsFolder\\';
  // Microsoft Store products 9NDH0F2VHZX2 and 9NVDCPH3XDZ2 also expose a
  // prerequisite installer. Only activate the game, preferring standard to HD.
  static const _myWhooshIds = [
    'MyWhooshTechnologyService.644173E064ED2_eps1123pz0kt0!MYWHOOSH',
    'MyWhooshTechnologyService.MyWhoosh_eps1123pz0kt0!MYWHOOSH',
  ];
  String get _windows => _env['SystemRoot'] ?? r'C:\Windows';

  // Store apps are activated by their stable AppUserModelID, not a path
  // inside the versioned, protected WindowsApps installation directory.
  Future<String?> _myWhooshStoreApp() async {
    try {
      final result = await _run(
        p.windows.join(
          _windows,
          r'System32\WindowsPowerShell\v1.0\powershell.exe',
        ),
        const [
          '-NoProfile',
          '-NonInteractive',
          '-Command',
          "Get-StartApps -Name '*Whoosh*' | Select-Object -ExpandProperty AppID",
        ],
      ).timeout(const Duration(seconds: 10));
      if (result.exitCode == 0) {
        final installed = const LineSplitter().convert(
          (result.stdout as String).toLowerCase(),
        );
        for (final id in _myWhooshIds) {
          if (installed.contains(id.toLowerCase())) return '$_appsFolder$id';
        }
      }
    } on ProcessException {
      // A blocked PowerShell session should not prevent manual setup.
    } on TimeoutException {
      // Keep all the other detected games.
    }
    return null;
  }

  Future<String> launchCommand(String path) async {
    if (!supported) throw UnsupportedError(installHint);
    if (_os == 'windows' &&
        path.startsWith(_appsFolder) &&
        _myWhooshIds.contains(path.substring(_appsFolder.length))) {
      final explorer = p.windows.join(_windows, 'explorer.exe');
      return '"$explorer" "$path"';
    }

    // Sunshine expands $(...) before parsing the quoted command. Accept a
    // single local path only, never inline arguments or shell expressions.
    final valid = switch (_os) {
      'windows' => RegExp(
        r'^[a-z]:[\\/][^:]+\.exe$',
        caseSensitive: false,
      ).hasMatch(path),
      'macos' => path.startsWith('/') && path.toLowerCase().endsWith('.app'),
      _ => path.startsWith('/'),
    };
    if (!valid ||
        RegExp(r'[\x00-\x1f"$%&|<>;^`]').hasMatch(path) ||
        (_os != 'windows' && path.contains(r'\'))) {
      throw const FormatException(
        'Choose a local application without extra commands or arguments.',
      );
    }
    if (!await _exists(path)) {
      throw const FormatException(
        'Application not found. Choose an installed game.',
      );
    }
    return _os == 'macos' ? '/usr/bin/open "$path"' : '"$path"';
  }
}
