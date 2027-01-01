import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:openpelo/services/sunshine_api.dart';

const _uuid = 'bee311c0-c09d-4e06-bf6b-261d616da193';
const _requestId = '0123456789abcdef0123456789abcdef';
const _rouvy = 'ROUVY (OpenPelo)';
const _zwift = 'Zwift (OpenPelo)';
const _myWhoosh = 'MyWhoosh (OpenPelo)';

SunshineApi _api(http.Response Function(http.Request request) handler) {
  final requests = <http.Request>[];
  final api = SunshineApi(
    username: 'rider',
    password: 'private:password',
    client: MockClient((request) async {
      requests.add(request);
      return handler(request);
    }),
  );
  addTearDown(api.close);
  // The API translates client exceptions, including failed expectations.
  // Verify the requests outside the mock so negative tests cannot hide them.
  addTearDown(() {
    for (final request in requests) {
      expect(request.followRedirects, isFalse);
      expect(request.url.host, '127.0.0.1');
      if (request.url.path == '/serverinfo') {
        expect(request.method, 'GET');
        expect(request.url.port, 47989);
        expect(request.headers.containsKey('authorization'), isFalse);
      } else {
        expect(request.url.scheme, 'https');
        expect(request.url.port, 47990);
        expect(
          request.headers['authorization'],
          'Basic ${base64Encode(utf8.encode('rider:private:password'))}',
        );
      }
      if (request.method == 'POST') {
        expect(request.headers['content-type'], 'application/json');
        expect(request.headers.containsKey('origin'), isFalse);
        expect(request.headers.containsKey('referer'), isFalse);
      }
    }
  });
  return api;
}

http.Response _json(Object data) =>
    http.Response.bytes(utf8.encode(jsonEncode(data)), 200);

void main() {
  test(
    'reads the same host ID and name Moonlight sees without sending credentials',
    () async {
      final api = _api(
        (_) => http.Response(
          '<root status_code="200"><hostname>Bike &amp; PC</hostname>'
          '<uniqueid>$_uuid</uniqueid></root>',
          200,
        ),
      );
      expect(await api.hostUuid(), _uuid);
      expect(api.hostName, 'Bike & PC');
    },
  );

  test('rejects missing, malformed and busy computer IDs', () async {
    for (final xml in [
      '<root status_code="200"></root>',
      '<root status_code="200"><uniqueid>not a UUID</uniqueid></root>',
      '<root status_code="400"><uniqueid>$_uuid</uniqueid></root>',
      '<root status_code="200"><uniqueid>$_uuid</uniqueid>'
          '<state>SUNSHINE_SERVER_BUSY</state></root>',
    ]) {
      final api = _api((_) => http.Response(xml, 200));
      await expectLater(api.hostUuid(), throwsA(isA<SunshineException>()));
    }
  });

  test('read-only discovery can identify the host during a ride', () async {
    final api = _api(
      (_) => http.Response(
        '<root status_code="200"><uniqueid>$_uuid</uniqueid>'
        '<state>SUNSHINE_SERVER_BUSY</state></root>',
        200,
      ),
    );
    expect(await api.hostUuid(requireIdle: false), _uuid);
    await expectLater(api.hostUuid(), throwsA(isA<SunshineException>()));
  });

  test(
    'creates detached apps, handles resorting, updates only managed commands and is idempotent',
    () async {
      const desktop = {'name': 'Desktop', 'image-path': 'desktop.png'};
      const custom = {'name': 'Zwift', 'cmd': 'my-launcher'};
      const prep = [
        {'do': 'prepare', 'undo': 'restore'},
      ];
      final apps = <Map<String, dynamic>>[
        desktop,
        custom,
        {
          'name': _zwift,
          'openpelo': 1,
          'detached': ['old-path'],
          'prep-cmd': prep,
          'exit-timeout': 30,
        },
      ];
      final writes = <int>[];
      final api = _api((request) {
        expect(request.url.path, '/api/apps');
        if (request.method == 'GET') return _json({'apps': apps});
        final app =
            jsonDecode(utf8.decode(request.bodyBytes)) as Map<String, dynamic>;
        final index = app.remove('index') as int;
        writes.add(index);
        expect(app['openpelo'], 1);
        expect(app['detached'], hasLength(1));
        expect(app['cmd'], isNull);
        expect(app['image-path'], isNull);
        if (index == -1) {
          apps.add(app);
        } else {
          expect(apps[index]['name'], app['name']);
          apps[index] = app;
        }
        apps.sort((a, b) => (a['name'] as String).compareTo(b['name']));
        return _json({'status': true});
      });
      const commands = {
        _rouvy: r'"C:\Program Files\Rouvy\Rouvy.exe"',
        _myWhoosh: 'explorer.exe shell:AppsFolder\\MyWhoosh!App',
        _zwift: r'"C:\Vélo\Zwift.exe"',
      };
      const ids = {_rouvy: 540493292, _myWhoosh: 501519789, _zwift: 1355699539};
      expect(await api.configureApps(commands), ids);
      expect(await api.configureApps(commands), ids);
      expect(writes, [-1, -1, 4]);
      expect(apps, containsAll([desktop, custom]));
      for (final name in [_rouvy, _myWhoosh]) {
        expect(apps.singleWhere((app) => app['name'] == name)['prep-cmd'], []);
      }
      expect(apps.last['prep-cmd'], prep);
      expect(apps.last['exit-timeout'], 30);
      expect(apps.last['detached'], [commands[_zwift]]);
    },
  );

  test('updates legacy apps and recognizes string-valued saves', () async {
    final app = <String, dynamic>{
      'name': _zwift,
      'openpelo': '1',
      'elevated': 'false',
      'detached': ['old'],
    };
    final writes = <Map<String, dynamic>>[];
    final api = _api((request) {
      if (request.method == 'GET') {
        return _json({
          'apps': [app],
        });
      }
      final payload = jsonDecode(request.body) as Map<String, dynamic>;
      writes.add(payload);
      app['detached'] = payload['detached'];
      return _json({'status': 'true'});
    });
    for (var i = 0; i < 2; i++) {
      expect(await api.configureApps({_zwift: 'new'}), {_zwift: 1355699539});
    }
    expect(writes.single['index'], 0);
    expect(writes.single['prep-cmd'], []);
    expect(writes.single['detached'], ['new']);
  });

  test(
    'a custom, ambiguous or unsupported existing app prevents any writes',
    () async {
      const managed = {
        'name': _zwift,
        'openpelo': 1,
        'detached': ['old'],
      };
      for (final apps in [
        [
          {'name': _zwift, 'cmd': 'user-command'},
        ],
        [managed, managed],
        [
          {...managed, 'image-path': 'cover.png'},
        ],
        [
          {
            ...managed,
            'detached': ['first', 'second'],
          },
        ],
        [
          {...managed, 'elevated': true},
        ],
        for (final elevated in ['true', 'False', '0', 0])
          [
            {...managed, 'elevated': elevated},
          ],
        for (final owner in ['01', 'true', true, 1.0])
          [
            {...managed, 'openpelo': owner},
          ],
        [
          {'cmd': 'broken'},
        ],
      ]) {
        final methods = <String>[];
        final api = _api((request) {
          methods.add(request.method);
          return _json({'apps': apps});
        });
        await expectLater(
          api.configureApps({_rouvy: 'first', _zwift: 'second'}),
          throwsA(isA<SunshineException>()),
        );
        expect(methods, ['GET']);
      }
    },
  );

  test(
    'verifies the saved configuration even if Sunshine reports success',
    () async {
      final api = _api(
        (request) => request.method == 'GET'
            ? _json({'apps': []})
            : _json({'status': true}),
      );
      await expectLater(
        api.configureApps({_rouvy: 'first'}),
        throwsA(isA<SunshineException>()),
      );
    },
  );

  test('sends a leading-zero PIN for the only pending request', () async {
    var posts = 0;
    final api = _api((request) {
      expect(request.url.path, '/api/pin');
      if (request.method == 'GET') {
        return _json({
          'pairings': [
            {'id': _requestId, 'name': 'android'},
          ],
        });
      }
      posts++;
      expect(jsonDecode(request.body), {
        'pin': '0123',
        'name': 'Peloton',
        'pairing_id': _requestId,
      });
      return _json({'status': true});
    });
    await api.pair('0123');
    expect(posts, 1);
  });

  test('supports legacy hosts without the pending requests endpoint', () async {
    final api = _api((request) {
      if (request.method == 'GET') return http.Response('', 404);
      expect(jsonDecode(request.body), {'pin': '1234', 'name': 'Peloton'});
      return _json({'status': 'true'});
    });
    await api.pair('1234');
  });

  test(
    'rejects missing, malformed or ambiguous requests without sending a PIN',
    () async {
      for (final pending in [
        {},
        {'pairings': []},
        {
          'pairings': [
            {'id': 'unknown'},
          ],
        },
        {
          'pairings': [
            {'id': _requestId},
            {'id': _requestId},
          ],
        },
      ]) {
        final methods = <String>[];
        final api = _api((request) {
          methods.add(request.method);
          return _json(pending);
        });
        await expectLater(api.pair('1234'), throwsA(isA<SunshineException>()));
        expect(methods, ['GET']);
      }
    },
  );

  test('only accepts exact successful status values', () async {
    for (final status in ['false', 'TRUE', '1', 1, null]) {
      final api = _api((request) {
        if (request.method == 'GET') return http.Response('', 404);
        return _json({'status': status});
      });
      await expectLater(api.pair('1234'), throwsA(isA<SunshineException>()));
    }
  });

  test(
    'validates PIN input locally and surfaces rejection by Sunshine',
    () async {
      var calls = 0;
      final api = _api((request) {
        calls++;
        if (request.method == 'GET') return http.Response('', 404);
        return _json({'status': false});
      });
      for (final pin in ['123', '12345', '12a4']) {
        await expectLater(api.pair(pin), throwsA(isA<SunshineException>()));
      }
      expect(calls, 0);
      await expectLater(api.pair('4567'), throwsA(isA<SunshineException>()));
      expect(calls, 2);
    },
  );

  test(
    'redirects, auth errors, malformed responses and network errors are redacted',
    () async {
      for (final status in [302, 401, 403, 500, 200, -1]) {
        final api = _api((request) {
          if (status < 0) throw http.ClientException('private:password');
          return http.Response('private:password', status);
        });
        await expectLater(
          api.configureApps({_zwift: 'game'}),
          throwsA(
            isA<SunshineException>().having(
              (error) => error.toString(),
              'message',
              isNot(contains('private')),
            ),
          ),
        );
      }
    },
  );
}
