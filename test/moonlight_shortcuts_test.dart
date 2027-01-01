import 'package:flutter_test/flutter_test.dart';
import 'package:openpelo/services/moonlight_shortcuts.dart';
import 'package:openpelo/services/sunshine_api.dart';
import 'package:openpelo/services/sunshine_local_apps.dart';

const _host = 'fe12abcd-2222-3333-4444-555555555555';
const _other = 'fe12abcd-2222-3333-4444-555555555556';
const _streams = 'com.doudar.openpelo.streams';
const _commands = {'ROUVY': 'rouvy.exe', 'Zwift': 'zwift.exe'};
const _games = {'ROUVY': 540493292, 'Zwift': 1355699539};

// Fake rejects any other API calls, including changes to apps and pairing.
class _Api extends Fake implements SunshineApi {
  int reads = 0;
  int closes = 0;
  bool offline = false;

  @override
  String get hostName => 'Home PC';

  @override
  Future<String> hostUuid({bool requireIdle = true}) async {
    expect(requireIdle, isFalse);
    reads++;
    if (offline) throw const SunshineException('Offline');
    return _host;
  }

  @override
  void close() => closes++;
}

class _LocalApps extends Fake implements SunshineLocalApps {
  Map<String, int> games = _games;
  int reads = 0;
  bool unreadable = false;

  @override
  Future<Map<String, int>> matchingGames(Map<String, String> commands) async {
    reads++;
    expect(commands, _commands);
    if (unreadable) throw const FormatException('Malformed config');
    return games;
  }
}

String _shortcut(
  String id, {
  String flags = '0x2',
  String owner = 'com.limelight',
}) => 'ShortcutInfo {id=$id, flags=$flags, packageName=$owner}';

void main() {
  group('SavedStreams.find', () {
    late _Api api;
    late _LocalApps local;
    late List<String> queries;
    late MoonlightShortcuts shortcuts;

    setUp(() {
      api = _Api();
      local = _LocalApps();
      queries = [];
      shortcuts = const MoonlightShortcuts(
        hasHost: true,
        pinnedIds: {540493292},
        launcherGames: {'Zwift'},
      );
    });

    Future<SavedStreams?> find({
      Map<String, String> commands = _commands,
      bool disconnected = false,
    }) => SavedStreams.find(
      commands,
      (uuid) async {
        queries.add(uuid);
        if (disconnected) throw Exception('Disconnected');
        return shortcuts;
      },
      api: api,
      localApps: local,
    );

    tearDown(() => expect(api.closes, 1));

    test(
      'reuses a complete local configuration and this saved host without writing',
      () async {
        final result = await find();
        expect(api.reads, 1);
        expect(local.reads, 1);
        expect(queries, [_host]);
        expect(result!.uuid, _host);
        expect(result.hostName, 'Home PC');
        expect(result.games, _games);
        expect(result.shortcuts, same(shortcuts));
      },
    );

    test('an empty game selection needs no lookups', () async {
      expect(await find(commands: {}), isNull);
      expect(api.reads, 0);
      expect(local.reads, 0);
      expect(queries, isEmpty);
    });

    test('a new game does not hide a matching game’s pin', () async {
      local.games = {'ROUVY': 540493292, 'MyWhoosh': 501519789};
      final saved = await find();
      expect(saved!.games, {'ROUVY': 540493292});
      expect(saved.shortcuts.pinnedIds, {540493292});
      expect(queries, [_host]);
    });

    test('no matching games means no tablet query', () async {
      local.games = {'MyWhoosh': 501519789};
      expect(await find(), isNull);
      expect(local.reads, 1);
      expect(queries, isEmpty);
    });

    test(
      'existing game shortcuts cannot substitute for a saved host',
      () async {
        shortcuts = MoonlightShortcuts(
          pinnedIds: _games.values.toSet(),
          launcherGames: _games.keys.toSet(),
        );
        expect(await find(), isNull);
        expect(queries, [_host]);
      },
    );

    test(
      'an unavailable Sunshine host falls back before file or tablet queries',
      () async {
        api.offline = true;
        expect(await find(), isNull);
        expect(api.reads, 1);
        expect(local.reads, 0);
        expect(queries, isEmpty);
      },
    );

    test('a malformed local config falls back before tablet queries', () async {
      local.unreadable = true;
      expect(await find(), isNull);
      expect(local.reads, 1);
      expect(queries, isEmpty);
    });

    test(
      'a disconnected tablet falls back to setup and closes the client',
      () async {
        expect(await find(disconnected: true), isNull);
        expect(queries, [_host]);
      },
    );
  });

  test(
    'matches a dynamic host and pinned games across Android dump formats',
    () {
      final result = MoonlightShortcuts.parse(_host, '''
      ShortcutInfo {id=$_host, flags=0x85 [DynIc-rStr]
          packageName=com.limelight
          shortLabel=Home PC
      }
      ${_shortcut('${_host}540493292')}
      ShortcutInfo {id=${_host}1355699539, flags=0x87 [DynPinIc-rStr], packageName=com.limelight, rank=0}
      ${_shortcut('${_host}540493292')}
      ${_shortcut('${_host}501519789', flags: '0x85')}
    ''', '');
      expect(result.hasHost, isTrue);
      expect(result.pinnedIds, {540493292, 1355699539});
    },
  );

  test(
    'selects the requested computer and keeps game pins separate from hosts',
    () {
      final dump = [
        _shortcut(_other.toUpperCase()),
        _shortcut('${_other}1355699539'),
        _shortcut('${_host}1'),
        _shortcut('${_host}2147483647'),
      ].join('\n');
      final current = MoonlightShortcuts.parse(_host, dump, '');
      expect(current.hasHost, isFalse);
      expect(current.pinnedIds, {1, 2147483647});
      final other = MoonlightShortcuts.parse(_other, dump, '');
      expect(other.hasHost, isTrue);
      expect(other.pinnedIds, {1355699539});
    },
  );

  test('ignores disabled, shadow and inactive shortcuts', () {
    final dump = [
      for (final flags in ['0x43', '0x1003', '0x84']) ...[
        _shortcut(_host, flags: flags),
        _shortcut('${_host}42', flags: flags),
      ],
    ].join('\n');
    final result = MoonlightShortcuts.parse(_host, dump, '');
    expect(result.hasHost, isFalse);
    expect(result.pinnedIds, isEmpty);
  });

  test('requires a valid flag and Moonlight owner in the same record', () {
    final dump = [
      _shortcut(_host, owner: 'com.limelight.beta'),
      _shortcut('${_host}42', owner: 'other.com.limelight'),
      'ShortcutInfo {id=$_host, flags=0x1}',
      'ShortcutInfo {id=${_host}9, packageName=com.limelight}',
      'ShortcutInfo {flags=0x3, packageName=com.limelight}',
      _shortcut(_host, flags: 'invalid'),
      _shortcut('${_host}5', flags: '0x2xyz'),
    ].join('\n');
    final result = MoonlightShortcuts.parse(_host, dump, '');
    expect(result.hasHost, isFalse);
    expect(result.pinnedIds, isEmpty);
  });

  test(
    'requires the UUID immediately followed by a canonical positive app ID',
    () {
      final dump = [
        for (final suffix in ['0', '01', '+1', '-1', ':1', '2147483648', '42b'])
          _shortcut('$_host$suffix'),
        _shortcut('prefix$_host'),
        _shortcut('prefix${_host}123'),
      ].join('\n');
      final result = MoonlightShortcuts.parse(_host, dump, '');
      expect(result.hasHost, isFalse);
      expect(result.pinnedIds, isEmpty);
    },
  );

  test(
    'recognizes only the OpenPelo launcher aliases in brief query output',
    () {
      final result = MoonlightShortcuts.parse(_host, '', '''
3 activities found:
  Activity #0:
    priority=0 preferredOrder=0 match=0x108000
    $_streams/.ROUVY
  Activity #1:
    $_streams/$_streams.Zwift
  Activity #2:
    $_streams/.ROUVY
    $_streams/.Stream
    $_streams/.Unknown
    $_streams/.MyWhooshExtra
    $_streams/com.example.MyWhoosh
    com.example/.MyWhoosh
    other.$_streams/.MyWhoosh
''');
      expect(result.launcherGames, {'ROUVY', 'Zwift'});
      expect(result.hasHost, isFalse);
      expect(result.pinnedIds, isEmpty);
      expect(
        MoonlightShortcuts.parse(
          _host,
          '',
          '  $_streams/.MyWhoosh\r\n',
        ).launcherGames,
        {'MyWhoosh'},
      );
    },
  );

  test(
    'unavailable device queries provide no evidence of existing shortcuts',
    () {
      final result = MoonlightShortcuts.parse(
        _host,
        'Permission Denial: cannot dump shortcut service',
        'Unknown command: query-activities',
      );
      expect(result.hasHost, isFalse);
      expect(result.pinnedIds, isEmpty);
      expect(result.launcherGames, isEmpty);
    },
  );
}
