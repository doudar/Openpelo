import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openpelo/services/adb_service.dart';
import 'package:openpelo/services/scrcpy_service.dart';

class _AndroidAdb extends AdbService {
  _AndroidAdb() : super(onLog: (_, _) {});

  @override
  bool get isMobile => true;

  final commands = <List<String>>[];

  @override
  Future<ProcessResult> runAdbCommand(
    List<String> args, {
    bool allowFailure = false,
    Duration? timeout,
    bool logOutput = true,
  }) async {
    commands.add(args);
    if (args[2] == 'push') {
      expect(await File(args[3]).length(), greaterThan(0));
    }
    return ProcessResult(0, 0, '', '');
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const bridge = MethodChannel('test/android-mirror');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const timeout = Duration(seconds: 3);
  const tokenLength = 32;
  const injectHi = [1, 0, 0, 0, 2, 0x68, 0x69];
  late _AndroidAdb adb;
  late ScrcpyService service;
  late List<MethodCall> calls;
  late List<List<int>> inputs;
  late List<String> events;
  late Completer<void> gotText;
  int? reject;

  setUp(() async {
    adb = _AndroidAdb();
    service = ScrcpyService(
      adbService: adb,
      serial: 'bike',
      androidBridge: bridge,
      maxSize: 1440,
      maxFps: 45,
      videoBitRate: 5000000,
    );
    calls = [];
    inputs = [];
    events = [];
    gotText = Completer<void>();
    reject = null;
    final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final clients = <Socket>[];
    addTearDown(() async {
      await service.close();
      messenger.setMockMethodCallHandler(bridge, null);
      await server.close();
      for (final socket in clients) {
        socket.destroy();
      }
    });
    messenger.setMockMethodCallHandler(bridge, (call) async {
      calls.add(call);
      if (call.method == 'startMirror') return server.port;
      return null;
    });
    server.listen((socket) {
      final index = clients.length;
      clients.add(socket);
      events.add('connect $index');
      final input = <int>[];
      inputs.add(input);
      socket.listen((chunk) {
        final awaitingToken = input.length < tokenLength;
        input.addAll(chunk);
        if (awaitingToken && input.length >= tokenLength) {
          events.add('ack $index');
          if (index == reject) {
            socket.add([0]);
          } else if (index == 0) {
            // The ACK can share a read with the scrcpy header and first frame.
            socket.add([
              1, // Accepted.
              0, // scrcpy dummy byte.
              ...utf8.encode('Bike'),
              ...List.filled(60, 0),
              ...ascii.encode('h264'),
              ...[0, 0, 5, 0, 0, 0, 2, 208], // 1280 x 720.
              ...[0x40, 0, 0, 0, 0, 0, 0, 7], // Keyframe at 7 us.
              ...[0, 0, 0, 4], // Frame size.
              ...[0, 0, 1, 0x65],
            ]);
          } else {
            socket.add([1]);
          }
        }
        if (index == 1 &&
            input.length >= tokenLength + 1 + injectHi.length &&
            !gotText.isCompleted) {
          gotText.complete();
        }
      });
    });
  });

  void expectCleanup() {
    expect(service.isClosed, isTrue);
    expect(calls.map((call) => call.method), ['startMirror', 'stopMirror']);
    final scid = calls.first.arguments['scid'] as String;
    expect(scid, matches(r'^[0-9a-f]{8}$'));
    expect(calls.last.arguments, {'serial': 'bike', 'scid': scid});
    final remote = '/data/local/tmp/openpelo-scrcpy-$scid.jar';
    final staged = adb.commands.first[3];
    expect(File(staged).existsSync(), isFalse);
    expect(adb.commands, [
      ['-s', 'bike', 'push', staged, remote],
      ['-s', 'bike', 'shell', 'rm', '-f', remote],
    ]);
  }

  test(
    'authenticates video before control and preserves data after ACK',
    () async {
      final frame = service.packets.first;
      await service.start();
      expect(events, ['connect 0', 'ack 0', 'connect 1', 'ack 1']);
      final args = calls.single.arguments;
      final token = args['token'] as String;
      expect(token, matches(r'^[0-9a-f]{32}$'));
      expect(args, {
        'serial': 'bike',
        'scid': args['scid'],
        'token': token,
        'maxSize': 1440,
        'maxFps': 45,
        'bitRate': 5000000,
      });
      expect(service.deviceName, 'Bike');
      expect((service.width, service.height), (1280, 720));
      final packet = await frame.timeout(timeout);
      expect(packet.isKeyFrame, isTrue);
      expect(packet.timestampUs, 7);
      expect(packet.bytes, [0, 0, 1, 0x65]);
      await service.resetVideo();
      await service.injectText('hi');
      await gotText.future.timeout(timeout);
      expect(inputs, [
        ascii.encode(token),
        [...ascii.encode(token), 17, ...injectHi],
      ]);
      await service.close();
      await service.close();
      expectCleanup();
    },
  );

  for (final (index, channel) in ['video', 'control'].indexed) {
    test(
      'rejected $channel ACK stops the Android session without retry',
      () async {
        reject = index;
        await expectLater(service.start(), throwsFormatException);
        expect(events, [
          'connect 0',
          'ack 0',
          if (index == 1) ...['connect 1', 'ack 1'],
        ]);
        expectCleanup();
      },
    );
  }
}
