import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:openpelo/services/sunshine_install.dart';

void main() {
  const windows = {
    'ProgramFiles': r'C:\Program Files',
    'ProgramFiles(x86)': r'C:\Program Files (x86)',
    'LOCALAPPDATA': r'C:\Users\Rider\AppData\Local',
    'SystemRoot': r'C:\Windows',
  };
  const rouvy = r'C:\Program Files\VirtualTraining\Rouvy\Rouvy.exe';
  const zwift = r'C:\Program Files (x86)\Zwift\ZwiftLauncher.exe';
  const storeId =
      'MyWhooshTechnologyService.644173E064ED2_eps1123pz0kt0!MYWHOOSH';
  const hdId = 'MyWhooshTechnologyService.MyWhoosh_eps1123pz0kt0!MYWHOOSH';
  const store = 'shell:AppsFolder\\$storeId';

  test(
    'WinGet targets Sunshine only and lets the rider review setup',
    () async {
      final service = SunshineInstall(
        operatingSystem: 'windows',
        environment: windows,
        run: (program, args) async {
          expect(
            program,
            r'C:\Users\Rider\AppData\Local\Microsoft\WindowsApps\winget.exe',
          );
          expect(args, [
            'install',
            '--id',
            'LizardByte.Sunshine',
            '--exact',
            '--source',
            'winget',
            '--no-upgrade',
            '--interactive',
            '--disable-interactivity',
          ]);
          return ProcessResult(1, 0, '', '');
        },
      );
      expect(await service.install(), contains('Sunshine'));
    },
  );

  test(
    'installer failure and missing package manager offer manual help',
    () async {
      for (final missing in [false, true]) {
        final service = SunshineInstall(
          operatingSystem: 'windows',
          environment: windows,
          run: (program, args) async {
            if (missing) throw ProcessException(program, args);
            return ProcessResult(1, 1, '', 'user cancelled');
          },
        );
        await expectLater(
          service.install(),
          throwsA(
            isA<StateError>().having(
              (e) => e.message,
              'help',
              contains('installation guide'),
            ),
          ),
        );
      }
    },
  );

  test('macOS installs Sunshine from its own tap without sudo', () async {
    final steps = <List<String>>[];
    final service = SunshineInstall(
      operatingSystem: 'macos',
      exists: (path) async => path == '/opt/homebrew/bin/brew',
      run: (program, args) async {
        steps.add([program, ...args]);
        return ProcessResult(1, 0, '', '');
      },
    );
    await service.install();
    expect(steps, [
      ['/opt/homebrew/bin/brew', 'tap', 'LizardByte/homebrew'],
      ['/opt/homebrew/bin/brew', 'install', 'lizardbyte/homebrew/sunshine'],
      ['/opt/homebrew/bin/brew', 'services', 'run', 'sunshine'],
    ]);
  });

  test(
    'finds Windows launchers and a Store app without running them',
    () async {
      final service = SunshineInstall(
        operatingSystem: 'windows',
        environment: windows,
        exists: (path) async => [rouvy, zwift].contains(path),
        run: (program, args) async {
          expect(program, endsWith(r'\powershell.exe'));
          expect(args.last, contains('Get-StartApps'));
          return ProcessResult(1, 0, '$hdId\r\n$storeId\r\n', '');
        },
      );
      expect(await service.detectGames(), {
        'ROUVY': rouvy,
        'Zwift': zwift,
        'MyWhoosh': store,
      });
      expect(await service.launchCommand(rouvy), '"$rouvy"');
      expect(await service.launchCommand(zwift), '"$zwift"');
      expect(
        await service.launchCommand(store),
        '"C:\\Windows\\explorer.exe" "$store"',
      );
      await expectLater(
        service.launchCommand(r'C:\Missing.exe'),
        throwsFormatException,
      );
    },
  );

  test(
    'finds per-user installs and skips the MyWhoosh prerequisite installer',
    () async {
      const perUser =
          r'C:\Users\Rider\AppData\Local\Programs\Zwift\ZwiftLauncher.exe';
      final setup = hdId.replaceFirst('!MYWHOOSH', '!UEPREREQSETUP');
      final service = SunshineInstall(
        operatingSystem: 'windows',
        environment: windows,
        exists: (path) async => path == perUser,
        run: (program, args) async =>
            ProcessResult(1, 0, '$setup\n$hdId'.toLowerCase(), ''),
      );
      expect(await service.detectGames(), {
        'Zwift': perUser,
        'MyWhoosh': 'shell:AppsFolder\\$hdId',
      });
      await expectLater(
        service.launchCommand('shell:AppsFolder\\$setup'),
        throwsFormatException,
      );
    },
  );

  test(
    'blocked PowerShell still allows desktop games and custom paths',
    () async {
      const custom = r'D:\Other Games\ZwiftLauncher.EXE';
      final service = SunshineInstall(
        operatingSystem: 'windows',
        environment: windows,
        exists: (path) async => [rouvy, custom].contains(path),
        run: (program, args) async => throw ProcessException(program, args),
      );
      expect(await service.detectGames(), {'ROUVY': rouvy});
      expect(await service.launchCommand(custom), '"$custom"');
    },
  );

  test(
    'rejects command lines, environment expansion and remote paths',
    () async {
      final service = SunshineInstall(
        operatingSystem: 'windows',
        exists: (_) async => true,
      );
      for (final target in [
        'Zwift.exe',
        r'\\server\game.exe',
        r'C:\Zwift.exe" && "C:\other.exe',
        r'C:\$(HOSTNAME)\game.exe',
        r'C:\%TEMP%\game.exe',
        r'C:\Zwift.bat',
        'C:\\Zwift\nother.exe',
        '$store" /other',
        r'shell:AppsFolder\AnotherApp_0123456789abc!App',
      ]) {
        await expectLater(
          service.launchCommand(target),
          throwsFormatException,
          reason: target,
        );
      }
    },
  );

  test(
    'macOS discovers bundles in Applications and opens the full path',
    () async {
      const bundle = '/Users/Local Rider/Applications/Zwift.app';
      final service = SunshineInstall(
        operatingSystem: 'macos',
        environment: const {'HOME': '/Users/Local Rider'},
        exists: (path) async => path == bundle,
      );
      expect(await service.detectGames(), {'Zwift': bundle});
      expect(await service.launchCommand(bundle), '/usr/bin/open "$bundle"');
      await expectLater(
        service.launchCommand('/tmp/file.exe'),
        throwsFormatException,
      );
    },
  );

  test(
    'Linux accepts a local executable, mobile cannot install a host',
    () async {
      final linux = SunshineInstall(
        operatingSystem: 'linux',
        exists: (_) async => true,
      );
      expect(await linux.detectGames(), isEmpty);
      expect(
        await linux.launchCommand('/opt/My Games/ride'),
        '"/opt/My Games/ride"',
      );
      await expectLater(
        linux.launchCommand(r'/home/$(user)/ride'),
        throwsFormatException,
      );
      final mobile = SunshineInstall(operatingSystem: 'android');
      expect(mobile.supported, isFalse);
      await expectLater(mobile.install(), throwsUnsupportedError);
    },
  );
}
