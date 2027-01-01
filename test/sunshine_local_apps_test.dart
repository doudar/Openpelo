import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:openpelo/services/sunshine_local_apps.dart';
import 'package:path/path.dart' as p;

const _commands = {'Zwift': '"Zwift.exe"', 'ROUVY': '"Rouvy.exe"'};
const _zwift = {
  'name': 'Zwift (OpenPelo)',
  'openpelo': 1,
  'detached': ['"Zwift.exe"'],
};
const _rouvy = {
  'name': 'ROUVY (OpenPelo)',
  'openpelo': 1,
  'detached': ['"Rouvy.exe"'],
};

void main() {
  test('uses the Sunshine desktop config directory for each platform', () {
    final path = SunshineLocalApps.configDirectory;
    expect(
      path('windows', {'ProgramFiles': r'C:\Program Files'}),
      r'C:\Program Files\Sunshine\config',
    );
    expect(
      path('macos', {'HOME': '/Users/rider', 'XDG_CONFIG_HOME': '/other'}),
      '/Users/rider/.config/sunshine',
    );
    expect(
      path('linux', {'HOME': '/home/rider'}),
      '/home/rider/.config/sunshine',
    );
    expect(path('linux', {'XDG_CONFIG_HOME': '/cfg'}), '/cfg/sunshine');
    expect(
      path('linux', {
        'XDG_CONFIG_HOME': '/cfg',
        'CONFIGURATION_DIRECTORY': '/custom',
      }),
      '/custom/sunshine',
    );
    expect(path('linux', {'HOME': 'relative'}), isNull);
    expect(path('windows', {'ProgramFiles': r'\\server\share'}), isNull);
    expect(path('linux', {'XDG_CONFIG_HOME': '//server/share'}), isNull);
    expect(path('android', {'HOME': '/data'}), isNull);
  });

  group('read-only Sunshine discovery', () {
    late File config;
    late File apps;
    late SunshineLocalApps local;

    Future<void> writeApps(List<Object> entries) async {
      await apps.writeAsString(jsonEncode({'apps': entries}));
    }

    setUp(() async {
      final tmp = await Directory.systemTemp.createTemp('sunshine-');
      addTearDown(() => tmp.delete(recursive: true));
      final root = await tmp.resolveSymbolicLinks();
      final env = {'ProgramFiles': root, 'HOME': root};
      final dir = SunshineLocalApps.configDirectory(
        Platform.operatingSystem,
        env,
      )!;
      await Directory(dir).create(recursive: true);
      config = await File(p.join(dir, 'sunshine.conf')).create();
      apps = File(p.join(dir, 'apps.json'));
      local = SunshineLocalApps(environment: env);
    });

    test(
      'returns only requested, managed games with unchanged commands',
      () async {
        await config.writeAsString(
          '# file_apps = old.json\nfile_apps = apps.json # default\nport = 47989',
        );
        await writeApps([
          {'name': 'Desktop'},
          _zwift,
          _rouvy,
        ]);
        final before = await apps.readAsString();
        expect(await local.matchingGames(_commands), {
          'Zwift': 1355699539,
          'ROUVY': 540493292,
        });
        expect(await local.matchingGames({'Zwift': '"Zwift.exe"'}), {
          'Zwift': 1355699539,
        });
        expect(
          await local.matchingGames({..._commands, 'Zwift': '"New.exe"'}),
          {'ROUVY': 540493292},
        );
        expect(await apps.readAsString(), before);
      },
    );

    test('recognizes string-valued legacy settings from disk', () async {
      await writeApps([
        {..._zwift, 'openpelo': '1', 'elevated': 'false'},
        {..._rouvy, 'openpelo': '1', 'elevated': 'true'},
      ]);
      expect(await local.matchingGames(_commands), {'Zwift': 1355699539});
    });

    test('ambiguous or edited entries cannot suppress setup', () async {
      for (final entries in [
        [_zwift, _zwift],
        [
          {..._zwift, 'openpelo': 0},
        ],
        [
          {..._zwift, 'image-path': 'custom.png'},
        ],
        [
          {..._zwift, 'elevated': true},
        ],
        [
          {
            ..._zwift,
            'detached': ['"Zwift.exe"', 'other'],
          },
        ],
      ]) {
        await writeApps([...entries, _rouvy]);
        expect(await local.matchingGames(_commands), {'ROUVY': 540493292});
      }
    });

    test(
      'ignores stale defaults when the app list or port is customized',
      () async {
        await writeApps([_zwift]);
        for (final line in [
          'file_apps = alternate.json',
          r'file_apps = \\host\apps.json',
          'port = 48000',
        ]) {
          await config.writeAsString(line);
          expect(await local.matchingGames(_commands), isEmpty);
        }
        await config.delete();
        expect(await local.matchingGames(_commands), isEmpty);
      },
    );

    test('missing, malformed or incomplete files fall back to setup', () async {
      expect(await local.matchingGames(_commands), isEmpty);
      for (final text in [
        '{',
        'null',
        '{"apps":{}}',
        '{"apps":[false]}',
        '{"apps":[{}]}',
      ]) {
        await apps.writeAsString(text);
        expect(await local.matchingGames(_commands), isEmpty);
      }
    });
  });
}
