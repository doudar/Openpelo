import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:archive/archive.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:path/path.dart' as p;
// Mobile dependencies
import 'package:flutter_adb/flutter_adb.dart';
import 'package:multicast_dns/multicast_dns.dart';
import 'package:network_info_plus/network_info_plus.dart';
import '../models/device_model.dart';
import '../models/device_resources.dart';
import '../models/device_file_model.dart';
import '../models/installed_app_model.dart';
import 'device_file_parser.dart';
import 'device_resources_parser.dart';
import 'install_refusal.dart';
import 'package_versions.dart';

class AdbService {
  static const bundledPlatformToolsRevision = '37.0.1';

  String? _adbPath;
  Function(String message, String tag) onLog;

  // Mobile Adb Client state
  String? _connectedIp;
  int _connectedPort = 5555;

  // Device properties are small and stable for the lifetime of an ADB
  // connection. Keeping them here avoids issuing several getprop commands on
  // every five-second device heartbeat. Entries are removed when a device
  // disappears from adb's device list, so a later reconnect gets fresh data.
  final Map<String, Map<String, String>> _devicePropertiesCache = {};

  AdbService({required this.onLog, String? executablePath})
    : _adbPath = executablePath;

  bool get isMobile => Platform.isAndroid || Platform.isIOS;

  static const _android = MethodChannel('com.doudar.openpelo/adb');
  bool get _usesDartClient => isMobile && !Platform.isAndroid;
  bool get supportsSplitInstalls => !_usesDartClient;

  Future<void> connectUsb() => _android.invokeMethod<void>('connectUsb');

  Future<void> init() async {
    if (Platform.isAndroid) return;
    if (_usesDartClient) {
      onLog("Mobile Mode: Using native Dart ADB client.", 'info');
      // No binary extraction needed for mobile
      return;
    }

    try {
      final dir = await getApplicationSupportDirectory();
      final adbDir = Directory(p.join(dir.path, 'platform-tools'));
      String adbExecutableName = Platform.isWindows ? 'adb.exe' : 'adb';
      _adbPath = p.join(adbDir.path, adbExecutableName);
      final installedRevision = await _platformToolsRevision(adbDir);

      if (!await File(_adbPath!).exists() ||
          installedRevision != bundledPlatformToolsRevision) {
        onLog(
          installedRevision == null
              ? "Setting up ADB..."
              : "Updating ADB from $installedRevision to "
                    "$bundledPlatformToolsRevision...",
          'info',
        );
        if (await File(_adbPath!).exists()) {
          // A persistent ADB server can keep adb.exe locked on Windows.
          await Process.run(_adbPath!, ['kill-server']);
        }
        // Need to extract
        String zipAsset = '';
        if (Platform.isWindows) {
          zipAsset = 'ADB/platform-tools-latest-windows.zip';
        } else if (Platform.isMacOS) {
          zipAsset = 'ADB/platform-tools-latest-darwin.zip';
        } else if (Platform.isLinux) {
          zipAsset = 'ADB/platform-tools-latest-linux.zip';
        }

        if (zipAsset.isNotEmpty) {
          final byteData = await rootBundle.load(zipAsset);
          final bytes = byteData.buffer.asUint8List();
          final archive = ZipDecoder().decodeBytes(bytes);

          for (final file in archive) {
            final filename = file.name;
            if (file.isFile) {
              final data = file.content as List<int>;
              final outputPath = p.normalize(p.join(dir.path, filename));
              if (!p.isWithin(dir.path, outputPath)) {
                throw FormatException(
                  'Unsafe path in bundled platform-tools archive: $filename',
                );
              }
              final outFile = File(outputPath);
              await outFile.parent.create(recursive: true);
              await outFile.writeAsBytes(data);

              if (!Platform.isWindows && filename.endsWith('adb')) {
                await _prepareAdbExecutable(outFile.path);
              }
            }
          }
          final extractedRevision = await _platformToolsRevision(adbDir);
          if (!await File(_adbPath!).exists() ||
              extractedRevision != bundledPlatformToolsRevision) {
            throw StateError(
              'Bundled platform-tools extraction did not produce the expected '
              'ADB $bundledPlatformToolsRevision installation.',
            );
          }
          onLog("ADB extraction complete.", 'info');
        }
      }

      // Ensure executable permissions are set on Mac/Linux even if file already existed
      if (!Platform.isWindows && _adbPath != null) {
        await _prepareAdbExecutable(_adbPath!);
      }
    } catch (e) {
      onLog("Error initializing ADB: $e", 'error');
    }
  }

  Future<String?> _platformToolsRevision(Directory adbDir) async {
    final sourceProperties = File(p.join(adbDir.path, 'source.properties'));
    if (!await sourceProperties.exists()) return null;

    final contents = await sourceProperties.readAsString();
    return parsePlatformToolsRevision(contents);
  }

  Future<void> _prepareAdbExecutable(String path) async {
    await Process.run('/bin/chmod', ['+x', path]);

    if (Platform.isMacOS) {
      await Process.run('/usr/bin/xattr', ['-d', 'com.apple.quarantine', path]);
    }
  }

  Future<ProcessResult> runAdbCommand(
    List<String> args, {
    bool allowFailure = false,
    Duration? timeout,
    bool logOutput = true,
  }) async {
    if (Platform.isAndroid) {
      final reply = await _android.invokeMapMethod<String, dynamic>('command', {
        'args': args,
        'timeoutMs': timeout?.inMilliseconds,
      });
      if (reply == null) throw StateError('Missing Android ADB response');
      final result = ProcessResult(
        0,
        reply['exitCode'] as int,
        reply['stdout'] as String,
        reply['stderr'] as String,
      );
      if (result.exitCode != 0 && !allowFailure) {
        throw AdbCommandException(_argsForLog(args), result);
      }
      return result;
    }
    if (_usesDartClient) {
      // Mobile stub for unsupported methods called via raw runAdb
      return ProcessResult(
        0,
        1,
        "",
        "Command not supported on mobile via runAdbCommand encapsulation.",
      );
    }

    if (_adbPath == null) await init();
    if (_adbPath == null) throw Exception("ADB not found");

    if (logOutput) {
      onLog("\$ adb ${_argsForLog(args).join(' ')}", 'command');
    }
    try {
      final result = _installProcesses.containsKey(args)
          ? await _runInstallProcess(args)
          : timeout == null
          ? await Process.run(_adbPath!, args)
          : await _runTimedCommand(args, timeout);
      if (logOutput && result.stdout.toString().isNotEmpty) {
        // Filter out empty lines
        final lines = result.stdout.toString().trim();
        if (lines.isNotEmpty) onLog(lines, 'stdout');
      }
      if (logOutput && result.stderr.toString().isNotEmpty) {
        onLog(result.stderr.toString().trim(), 'stderr');
      }
      if (result.exitCode != 0 && !allowFailure) {
        throw AdbCommandException(_argsForLog(args), result);
      }
      return result;
    } catch (e) {
      onLog("Command failed: $e", 'error');
      rethrow;
    }
  }

  /// Whether [serial] still answers ADB. Used while device polling is paused.
  Future<bool> isDeviceReachable(String serial) async {
    if (_usesDartClient) {
      final connected = await getConnectedDevices();
      return connected.any((device) => device.serial == serial);
    }
    try {
      final result = await runAdbCommand(
        ['-s', serial, 'shell', 'echo', 'ok'],
        allowFailure: true,
        timeout: const Duration(seconds: 15),
        logOutput: false,
      );
      return result.exitCode == 0;
    } catch (_) {
      return false;
    }
  }

  /// Starts a long-lived desktop ADB client using the same bundled executable
  /// as [runAdbCommand]. The caller owns the returned process and its output.
  Future<Process> startAdbProcess(List<String> args) async {
    if (isMobile) {
      throw UnsupportedError('Streaming ADB processes require desktop ADB.');
    }
    if (_adbPath == null) await init();
    if (_adbPath == null) throw StateError('ADB not found');
    onLog("\$ adb ${_argsForLog(args).join(' ')}", 'command');
    return Process.start(_adbPath!, args);
  }

  // Running installs by their argument list, so a refused one can be stopped.
  final _installProcesses = Map<List<String>, Process?>.identity();

  /// How often to check the device log while an install is running.
  Duration installCheckInterval = const Duration(seconds: 2);
  Duration slowInstallNotice = const Duration(minutes: 2);

  Future<ProcessResult> _runInstallProcess(List<String> args) async {
    final process = await Process.start(_adbPath!, args);
    _installProcesses[args] = process;
    const decoder = Utf8Decoder(allowMalformed: true);
    final (code, stdout, stderr) = await (
      process.exitCode,
      process.stdout.transform(decoder).join(),
      process.stderr.transform(decoder).join(),
    ).wait;
    return ProcessResult(process.pid, code, stdout, stderr);
  }

  /// The refusals in the device log, or null if it can't be read.
  Future<Set<String>?> _readInstallRefusals(String serial) async {
    try {
      final log = await runAdbCommand(
        ['-s', serial, 'shell', installRefusalLogCommand],
        allowFailure: true,
        timeout: const Duration(seconds: 30),
        logOutput: false,
      );
      return log.exitCode == 0 ? installRefusals(log.stdout.toString()) : null;
    } catch (_) {
      // The log is only a hint. Keep waiting for the install itself.
      return null;
    }
  }

  /// Runs an install command, but gives up if the device log shows that its
  /// firmware refused the APK. Such devices never answer ADB, which would
  /// otherwise wait forever.
  Future<ProcessResult> _runInstall(String serial, List<String> args) async {
    if (isMobile) return runAdbCommand(args, allowFailure: true);

    // Refusals of earlier installs. If this read fails, the first one that
    // works is used, so an old refusal can never stop this install.
    var earlier = await _readInstallRefusals(serial);
    final clock = Stopwatch()..start();
    final refused = Completer<ProcessResult>();
    var checking = false;
    var seen = false;
    var noticed = false;
    Future<void> check() async {
      if (!noticed && clock.elapsed >= slowInstallNotice) {
        noticed = true;
        onLog('Still waiting for the device to finish installing.', 'info');
      }
      if (checking || refused.isCompleted) return;
      checking = true;
      final refusals = await _readInstallRefusals(serial);
      checking = false;
      if (refusals == null) return;
      final known = earlier ??= refusals;
      if (refusals.difference(known).isEmpty) return;
      // Wait one more check in case ADB is about to report the reason.
      if (seen && !refused.isCompleted) {
        refused.complete(ProcessResult(0, 1, '', installRefusedMessage));
      }
      seen = true;
    }

    _installProcesses[args] = null;
    final timer = Timer.periodic(
      installCheckInterval,
      (_) => unawaited(check()),
    );
    try {
      final result = await Future.any([
        runAdbCommand(args, allowFailure: true),
        refused.future,
      ]);
      // Stop only this client command, never the shared ADB server.
      if (refused.isCompleted) _installProcesses[args]?.kill();
      return result;
    } finally {
      timer.cancel();
      _installProcesses.remove(args);
    }
  }

  Future<ProcessResult> _runTimedCommand(
    List<String> args,
    Duration timeout,
  ) async {
    final process = await Process.start(_adbPath!, args);
    try {
      final output = await Future.wait<Object>([
        process.exitCode,
        process.stdout.transform(utf8.decoder).join(),
        process.stderr.transform(utf8.decoder).join(),
      ]).timeout(timeout);
      return ProcessResult(process.pid, output[0] as int, output[1], output[2]);
    } on TimeoutException {
      // Kill this client command only, never the shared ADB server.
      process.kill();
      rethrow;
    }
  }

  List<String> _argsForLog(List<String> args) {
    if (args.isNotEmpty && args.first == 'pair' && args.length >= 3) {
      return [...args.take(args.length - 1), '<redacted>'];
    }
    return args;
  }

  /// ADB transports, including Wi-Fi endpoints awaiting authorization or
  /// offline. Only rows with status 'device' can be used for commands.
  Future<List<DeviceModel>> getConnectedDevices() async {
    if (_usesDartClient) {
      if (_connectedIp != null) {
        // Ping to verify
        try {
          final out = await Adb.sendSingleCommand(
            'getprop ro.product.model',
            ip: _connectedIp!,
            port: _connectedPort,
          );
          if (out.isNotEmpty) {
            final serial = "$_connectedIp:$_connectedPort";
            final properties = await _getDeviceProperties(serial);
            final abis = _supportedAbis(properties);
            final abi = abis.isEmpty
                ? _value(properties, 'ro.product.cpu.abi')
                : abis.first;
            final manufacturer = _value(properties, 'ro.product.manufacturer');
            final hardwareSerial = _value(properties, 'ro.serialno');
            return [
              DeviceModel(
                serial: serial,
                status: "device",
                transport: 'wifi',
                ip: _connectedIp,
                port: _connectedPort.toString(),
                name: _deviceName(properties) ?? serial,
                abi: abi,
                supportedAbis: abis,
                apiLevel: _apiLevel(properties),
                androidVersion: _value(properties, 'ro.build.version.release'),
                cpuDescription: _value(properties, 'ro.hardware'),
                hardwareSerial: hardwareSerial,
                manufacturer: manufacturer,
              ),
            ];
          }
          // An empty successful probe is not a connected device response.
          _connectedIp = null;
          _devicePropertiesCache.clear();
        } catch (e) {
          // Lost connection
          _connectedIp = null;
          _devicePropertiesCache.clear();
        }
      }
      return [];
    }

    try {
      final result = await runAdbCommand(['devices']);
      final output = result.stdout.toString();
      final lines = output
          .split('\n')
          .where((l) => l.trim().isNotEmpty)
          .toList();

      List<DeviceModel> devices = [];
      final connectedSerials = <String>{};
      // Skip first line "List of devices attached"
      for (var i = 1; i < lines.length; i++) {
        final line = lines[i].trim();
        if (line.isEmpty) continue;

        final entry = parseAdbDeviceEntry(line);
        if (entry == null) continue;
        final serial = entry.$1;
        final status = entry.$2;

        String transport = serial.contains('._adb-tls-connect._tcp')
            ? 'wifi'
            : 'usb';
        String? ip;
        String? port;

        if (serial.contains(':')) {
          transport = 'wifi';
          final hostParts = serial.split(':');
          ip = hostParts[0];
          port = hostParts.length > 1 ? hostParts[1] : null;
        }

        if (status != 'device') {
          if (transport == 'wifi') {
            devices.add(
              DeviceModel(
                serial: serial,
                status: status,
                transport: transport,
                ip: ip,
                port: port,
              ),
            );
          }
          continue;
        }
        connectedSerials.add(serial);

        // Read all stable device capabilities in one shell command. A failed
        // metadata read does not hide an otherwise connected device or invent
        // compatibility information; nullable fields remain unknown.
        final properties = await _getDeviceProperties(
          serial,
          // Wi-Fi serials can remain stable while an endpoint is reassigned;
          // refresh their identity with the same single getprop call.
          refresh: transport == 'wifi',
        );
        final abis = _supportedAbis(properties);
        final abi = abis.isEmpty
            ? _value(properties, 'ro.product.cpu.abi')
            : abis.first;
        final manufacturer = _value(properties, 'ro.product.manufacturer');
        final hardwareSerial = _value(properties, 'ro.serialno');

        devices.add(
          DeviceModel(
            serial: serial,
            status: status,
            transport: transport,
            ip: ip,
            port: port,
            name: _deviceName(properties) ?? serial,
            abi: abi,
            supportedAbis: abis,
            apiLevel: _apiLevel(properties),
            androidVersion: _value(properties, 'ro.build.version.release'),
            cpuDescription: _value(properties, 'ro.hardware'),
            hardwareSerial: hardwareSerial,
            manufacturer: manufacturer,
          ),
        );
      }
      _devicePropertiesCache.removeWhere(
        (serial, _) => !connectedSerials.contains(serial),
      );
      return devices;
    } catch (e) {
      return [];
    }
  }

  Future<Map<String, String>?> _getDeviceProperties(
    String serial, {
    bool refresh = false,
  }) async {
    final cached = _devicePropertiesCache[serial];
    if (!refresh && cached != null) return cached;

    Map<String, String>? properties;
    try {
      if (_usesDartClient) {
        if (_connectedIp == null) return null;
        final output = await Adb.sendSingleCommand(
          'getprop',
          ip: _connectedIp!,
          port: _connectedPort,
        );
        properties = parseDeviceProperties(output);
      } else {
        final result = await runAdbCommand(
          ['-s', serial, 'shell', 'getprop'],
          allowFailure: true,
          timeout: const Duration(seconds: 5),
          logOutput: false,
        );
        if (result.exitCode == 0) {
          properties = parseDeviceProperties(result.stdout.toString());
        }
      }
    } catch (_) {
      // Keep the connected device visible with unknown capabilities.
      return null;
    }

    if (properties == null || properties.isEmpty) return null;
    _devicePropertiesCache[serial] = properties;
    return properties;
  }

  String? _value(Map<String, String>? properties, String key) {
    final value = properties?[key]?.trim();
    return value == null || value.isEmpty || value == 'unknown' ? null : value;
  }

  String? _deviceName(Map<String, String>? properties) {
    final manufacturer = _value(properties, 'ro.product.manufacturer');
    final model = _value(properties, 'ro.product.model');
    final name = [manufacturer, model].whereType<String>().join(' ').trim();
    return name.isEmpty ? null : name;
  }

  int? _apiLevel(Map<String, String>? properties) =>
      int.tryParse(_value(properties, 'ro.build.version.sdk') ?? '');

  List<String> _supportedAbis(Map<String, String>? properties) {
    final values = <String>[];
    void add(String? value) {
      if (value == null) return;
      for (final abi in value.split(',')) {
        final normalized = abi.trim();
        if (normalized.isNotEmpty && !values.contains(normalized)) {
          values.add(normalized);
        }
      }
    }

    add(_value(properties, 'ro.product.cpu.abilist'));
    // Android 4.x/5.x devices may only expose abi and abi2.
    if (values.isEmpty) {
      add(_value(properties, 'ro.product.cpu.abi'));
      add(_value(properties, 'ro.product.cpu.abi2'));
    }
    return values;
  }

  Future<String?> getDeviceAbi(String serial) async {
    if (_usesDartClient) {
      if (_connectedIp == null) return null;
      return await Adb.sendSingleCommand(
        'getprop ro.product.cpu.abi',
        ip: _connectedIp!,
        port: _connectedPort,
      );
    }
    try {
      final result = await runAdbCommand([
        '-s',
        serial,
        'shell',
        'getprop',
        'ro.product.cpu.abi',
      ]);
      return result.stdout.toString().trim();
    } catch (e) {
      return null;
    }
  }

  /// Reads current RAM and /data usage plus the highest CPU hardware clock.
  /// Individual values remain unknown when Android does not expose them.
  Future<DeviceResources> getDeviceResources(String serial) async {
    try {
      String output;
      if (_usesDartClient) {
        if (_connectedIp == null || serial != '$_connectedIp:$_connectedPort') {
          return const DeviceResources();
        }
        output = await Adb.sendSingleCommand(
          deviceResourcesProbeCommand,
          ip: _connectedIp!,
          port: _connectedPort,
        ).timeout(const Duration(seconds: 8));
      } else {
        final result = await runAdbCommand(
          ['-s', serial, 'shell', deviceResourcesProbeCommand],
          allowFailure: true,
          timeout: const Duration(seconds: 8),
          logOutput: false,
        );
        output = result.stdout.toString();
      }
      return parseDeviceResources(output);
    } catch (_) {
      // Resource reporting must never make a connected device disappear.
      return const DeviceResources();
    }
  }

  Future<String?> getDeviceName(String serial) async {
    if (_usesDartClient) {
      if (_connectedIp == null) return serial;
      final manufacturer = await Adb.sendSingleCommand(
        'getprop ro.product.manufacturer',
        ip: _connectedIp!,
        port: _connectedPort,
      );
      final model = await Adb.sendSingleCommand(
        'getprop ro.product.model',
        ip: _connectedIp!,
        port: _connectedPort,
      );
      return "$manufacturer $model".trim();
    }

    try {
      // manufacturer
      final manResult = await runAdbCommand([
        '-s',
        serial,
        'shell',
        'getprop',
        'ro.product.manufacturer',
      ]);
      final manufacturer = manResult.stdout.toString().trim();

      // model
      final modelResult = await runAdbCommand([
        '-s',
        serial,
        'shell',
        'getprop',
        'ro.product.model',
      ]);
      final model = modelResult.stdout.toString().trim();

      return "$manufacturer $model".trim();
    } catch (e) {
      return serial;
    }
  }

  /// Install a base APK and its splits together, without allowing downgrades.
  Future<String> installSplitApks(String serial, List<String> apkPaths) async {
    if (apkPaths.length < 2 ||
        apkPaths.any(
          (path) => path.startsWith('-') || !path.endsWith('.apk'),
        ) ||
        apkPaths.map(p.basename).toSet().length != apkPaths.length) {
      throw ArgumentError('Expected a base APK and uniquely named split APKs.');
    }
    if (!supportsSplitInstalls) {
      return 'Split APK installation requires a desktop or Android host.';
    }
    final result = await _runInstall(serial, [
      '-s',
      serial,
      'install-multiple',
      '-r',
      ...apkPaths,
    ]);
    return _installResult(result);
  }

  // A path or error message containing "Success" is not an install receipt.
  String _installResult(ProcessResult result) {
    final output = [result.stdout, result.stderr]
        .map((stream) => stream.toString().trim())
        .where((stream) => stream.isNotEmpty)
        .join('\n');
    if (result.exitCode == 0 &&
        const LineSplitter()
            .convert(output)
            .any((line) => line.trim() == 'Success')) {
      return 'Success';
    }
    if (output.isEmpty || output == 'Success') {
      return 'APK installation failed (exit code ${result.exitCode}).';
    }
    return output;
  }

  // Older package managers reject some flags, so drop them one at a time.
  static const _installAttempts = [
    ['-r', '-d', '-g', '-t'],
    ['-r', '-g', '-t'],
    ['-r', '-t'],
    ['-r'],
  ];

  Future<String> installApk(String serial, String apkPath) async {
    if (_usesDartClient) {
      if (_connectedIp == null) return "Error: Not connected";
      try {
        onLog("Uploading and installing APK...", 'info');
        // Use the new installApk method from the fork
        bool success = await Adb.installApk(
          apkPath,
          ip: _connectedIp!,
          port: _connectedPort,
        );
        if (success) {
          return "Success";
        } else {
          return "Error: Installation returned false";
        }
      } catch (e) {
        return "Error installing APK: $e";
      }
    }

    var nonStreaming = false;
    var attempt = 0;
    while (true) {
      final flags = _installAttempts[attempt];
      final result = await _runInstall(serial, [
        '-s',
        serial,
        'install',
        if (nonStreaming) '--no-streaming',
        ...flags,
        apkPath,
      ]);
      final output = _installResult(result);

      if (nonStreaming) {
        onLog(
          'Non-streamed install finished with exit code ${result.exitCode}.',
          result.exitCode == 0 ? 'info' : 'error',
        );
      } else if (result.exitCode != 0 &&
          _isUnexplainedStreamedInstallFailure(output, apkPath)) {
        onLog(
          'Streamed install failed without an error reason. Retrying with --no-streaming.',
          'info',
        );
        nonStreaming = true;
        continue;
      }

      if (output == 'Success') return output;

      final unsupportedOption = _unsupportedInstallOption(output);
      if (unsupportedOption == null ||
          !flags.contains(unsupportedOption) ||
          attempt + 1 == _installAttempts.length) {
        return output;
      }

      onLog(
        "Device package manager does not support install option $unsupportedOption; retrying with older-device flags.",
        'info',
      );
      attempt++;
    }
  }

  static const _remoteApkDir = '/data/local/tmp';
  static final _remoteApkName = RegExp(r'^\.openpelo-install-(\d+)\.apk$');

  /// Installs like [installApk], but copies the APK to the device first so the
  /// transfer can be measured. `adb install` reports nothing until it exits.
  ///
  /// [onBytes] receives the size of the copy so far, and [onCopied] whether the
  /// copy completed. Neither is called on mobile hosts, which can't measure it.
  Future<String> installApkWithProgress(
    String serial,
    String apkPath, {
    required void Function(int bytes) onBytes,
    required void Function(bool success) onCopied,
    Duration sampleInterval = const Duration(milliseconds: 500),
  }) async {
    if (isMobile) return installApk(serial, apkPath);

    await _removeStaleApks(serial);
    final stamp = DateTime.now().microsecondsSinceEpoch;
    final remotePath = '$_remoteApkDir/.openpelo-install-$stamp.apk';
    String? output;
    try {
      onBytes(0);
      final copied = await _pushWithProgress(
        serial,
        apkPath,
        remotePath,
        onBytes,
        sampleInterval,
      );
      onCopied(copied);
      if (copied) output = await _installRemoteApk(serial, remotePath);
    } finally {
      await _removeRemoteApk(serial, remotePath);
    }

    // Streaming needs no temporary copy, so it can work when space is short.
    if (output == null ||
        output.contains('INSTALL_FAILED_INSUFFICIENT_STORAGE')) {
      onLog(
        'Could not install from a temporary copy. Retrying with adb install.',
        'info',
      );
      return installApk(serial, apkPath);
    }
    return output;
  }

  Future<bool> _pushWithProgress(
    String serial,
    String localPath,
    String remotePath,
    void Function(int bytes) onBytes,
    Duration sampleInterval,
  ) async {
    var copying = true;
    Future<void> sample() async {
      while (true) {
        await Future<void>.delayed(sampleInterval);
        if (!copying) return;
        try {
          final stat = await runAdbCommand(
            ['-s', serial, 'shell', 'stat', '-c', '%s', remotePath],
            allowFailure: true,
            timeout: const Duration(seconds: 30),
            logOutput: false,
          );
          final bytes = int.tryParse(stat.stdout.toString().trim());
          if (copying && bytes != null) onBytes(bytes);
        } catch (_) {
          // A missed sample only delays the progress display.
        }
      }
    }

    unawaited(sample());
    try {
      final result = await runAdbCommand([
        '-s',
        serial,
        'push',
        localPath,
        remotePath,
      ], allowFailure: true);
      return result.exitCode == 0;
    } finally {
      copying = false;
    }
  }

  Future<String> _installRemoteApk(String serial, String remotePath) async {
    for (var attempt = 0; ; attempt++) {
      final flags = _installAttempts[attempt];
      final output = _installResult(
        await _runInstall(serial, [
          '-s',
          serial,
          'shell',
          'pm',
          'install',
          ...flags,
          remotePath,
        ]),
      );
      final unsupportedOption = _unsupportedInstallOption(output);
      if (output == 'Success' ||
          unsupportedOption == null ||
          !flags.contains(unsupportedOption) ||
          attempt + 1 == _installAttempts.length) {
        return output;
      }
      onLog(
        'Device package manager does not support install option '
            '$unsupportedOption; retrying with older-device flags.',
        'info',
      );
    }
  }

  /// Removes copies left behind when OpenPelo or the connection stopped during
  /// an install. Recent ones may belong to another OpenPelo, so they are kept.
  Future<void> _removeStaleApks(String serial) async {
    try {
      final list = await runAdbCommand(
        ['-s', serial, 'shell', 'ls', '-a', _remoteApkDir],
        allowFailure: true,
        timeout: const Duration(seconds: 15),
        logOutput: false,
      );
      final cutoff = DateTime.now()
          .subtract(const Duration(hours: 1))
          .microsecondsSinceEpoch;
      for (final name in list.stdout.toString().split(RegExp(r'\s+'))) {
        final stamp = _remoteApkName.firstMatch(name)?.group(1);
        final created = stamp == null ? null : int.tryParse(stamp);
        if (created != null && created < cutoff) {
          await _removeRemoteApk(serial, '$_remoteApkDir/$name');
        }
      }
    } catch (_) {
      // Leftover copies only waste space. Continue with the install.
    }
  }

  Future<void> _removeRemoteApk(String serial, String remotePath) async {
    try {
      final result = await runAdbCommand(
        ['-s', serial, 'shell', 'rm', '-f', remotePath],
        allowFailure: true,
        timeout: const Duration(seconds: 15),
        logOutput: false,
      );
      if (result.exitCode == 0) return;
    } catch (_) {
      // Report cleanup below without hiding the install result.
    }
    onLog('Could not remove the temporary APK at $remotePath.', 'error');
  }

  bool _isUnexplainedStreamedInstallFailure(String output, String apkPath) {
    final lines = const LineSplitter()
        .convert(output)
        .map((line) => line.trim())
        .where((line) => line.isNotEmpty)
        .toList();
    return lines.length == 2 &&
        lines.contains('Performing Streamed Install') &&
        lines.contains('adb: failed to install $apkPath:');
  }

  String? _unsupportedInstallOption(String output) {
    final match = RegExp(r'Unknown option:\s+(-{1,2}\S+)').firstMatch(output);
    return match?.group(1);
  }

  Future<String> uninstallPackage(String serial, String packageName) async {
    if (_usesDartClient) {
      if (_connectedIp == null) return "Error: Not connected";
      final out = await Adb.sendSingleCommand(
        'pm uninstall $packageName',
        ip: _connectedIp!,
        port: _connectedPort,
      );
      return out.isEmpty
          ? "Success"
          : out; // adb shell pm uninstall returns 'Success' or 'Failure' usually
    }

    final result = await runAdbCommand([
      '-s',
      serial,
      'uninstall',
      packageName,
    ], allowFailure: true);
    return result.stdout.toString() + result.stderr.toString();
  }

  Future<String> uninstallPackageUser0(
    String serial,
    String packageName,
  ) async {
    if (_usesDartClient) {
      if (_connectedIp == null) return "Error: Not connected";
      final out = await Adb.sendSingleCommand(
        'pm uninstall --user 0 $packageName',
        ip: _connectedIp!,
        port: _connectedPort,
      );
      return out;
    }

    final result = await runAdbCommand([
      '-s',
      serial,
      'shell',
      'pm',
      'uninstall',
      '--user',
      '0',
      packageName,
    ], allowFailure: true);
    return result.stdout.toString() + result.stderr.toString();
  }

  Future<List<String>> listPackages(String serial) async {
    if (_usesDartClient) {
      if (_connectedIp == null) return [];
      try {
        final output = await Adb.sendSingleCommand(
          'pm list packages',
          ip: _connectedIp!,
          port: _connectedPort,
        );
        final List<String> packages = [];
        for (var line in output.split('\n')) {
          line = line.trim();
          // output from shell might not have newlines cleanly or might be raw
          if (line.startsWith('package:')) {
            packages.add(line.substring(8).trim());
          } else if (line.contains('package:')) {
            // regex?
            final match = RegExp(r'package:([^\s]+)').firstMatch(line);
            if (match != null) packages.add(match.group(1)!);
          }
        }
        return packages;
      } catch (e) {
        onLog("Mobile List Packages Error: $e", 'error');
        return [];
      }
    }

    try {
      final result = await runAdbCommand([
        '-s',
        serial,
        'shell',
        'pm',
        'list',
        'packages',
      ]);
      final output = result.stdout.toString();
      final List<String> packages = [];
      for (var line in output.split('\n')) {
        line = line.trim();
        if (line.startsWith('package:')) {
          packages.add(line.substring(8).trim());
        }
      }
      return packages;
    } catch (e) {
      onLog('Failed to list packages: $e', 'error');
      return [];
    }
  }

  Future<void> connectTcpIp(String serial) async {
    if (_usesDartClient) return; // Cannot switch mode from mobile client
    await runAdbCommand([
      '-s',
      serial,
      'tcpip',
      '5555',
    ], timeout: const Duration(seconds: 8));
  }

  Future<(String, String)?> getDeviceIdentity(String serial) async {
    try {
      final result = await runAdbCommand(
        [
          '-s',
          serial,
          'shell',
          'getprop ro.product.manufacturer; getprop ro.serialno',
        ],
        allowFailure: true,
        logOutput: false, // Exported logs would carry the serial number.
        timeout: const Duration(seconds: 5),
      );
      final lines = result.stdout.toString().trim().split(RegExp(r'\r?\n'));
      if (result.exitCode != 0 || lines.length != 2) return null;
      final manufacturer = lines[0].trim();
      final hardwareSerial = lines[1].trim();
      if (manufacturer.isEmpty ||
          hardwareSerial.isEmpty ||
          hardwareSerial.toLowerCase() == 'unknown') {
        return null;
      }
      return (manufacturer, hardwareSerial);
    } catch (_) {
      return null;
    }
  }

  /// Verify identity before changing a device or using a remembered address.
  Future<bool> isExpectedDevice(String serial, String identityKey) async {
    final identity = await getDeviceIdentity(serial);
    return identity != null &&
        jsonEncode([identity.$1, identity.$2]) == identityKey;
  }

  Future<void> connectLegacyWifi(String ip) async {
    final result = await runAdbCommand([
      'connect',
      '$ip:5555',
    ], timeout: const Duration(seconds: 5));
    final output = '${result.stdout}\n${result.stderr}'.toLowerCase();
    if (!output.contains('connected to $ip:5555')) {
      throw AdbCommandException(['connect', '$ip:5555'], result);
    }
  }

  Future<void> disconnectEndpoint(String endpoint) async {
    await runAdbCommand(
      ['disconnect', endpoint],
      allowFailure: true,
      timeout: const Duration(seconds: 5),
    );
  }

  /// Enable wireless debugging quick settings tile on the device.
  Future<bool> enableWirelessDebugging(String serial) async {
    if (_usesDartClient) return false;
    try {
      // Get current QS tiles
      final result = await runAdbCommand([
        '-s',
        serial,
        'shell',
        'settings',
        'get',
        'secure',
        'sysui_qs_tiles',
      ]);
      final currentTiles = result.stdout.toString().trim();

      if (currentTiles.contains('wireless_debugging')) {
        onLog("Wireless debugging tile already present.", 'info');
      } else {
        final newTiles = currentTiles.isEmpty || currentTiles == 'null'
            ? 'wireless_debugging'
            : '$currentTiles,wireless_debugging';
        await runAdbCommand([
          '-s',
          serial,
          'shell',
          'settings',
          'put',
          'secure',
          'sysui_qs_tiles',
          newTiles,
        ]);
        onLog("Added wireless_debugging to quick settings tiles.", 'info');
      }

      // Also enable the wireless debugging setting itself
      await runAdbCommand([
        '-s',
        serial,
        'shell',
        'settings',
        'put',
        'global',
        'adb_wifi_enabled',
        '1',
      ]);
      onLog("Enabled wireless ADB (adb_wifi_enabled=1).", 'info');

      return true;
    } catch (e) {
      onLog("Failed to enable wireless debugging: $e", 'error');
      return false;
    }
  }

  /// Enable stay awake while charging.
  Future<bool> enableStayAwake(String serial) async {
    if (_usesDartClient) return false;
    try {
      await runAdbCommand([
        '-s',
        serial,
        'shell',
        'settings',
        'put',
        'global',
        'stay_on_while_plugged_in',
        '3',
      ]);
      onLog("Enabled stay awake while charging.", 'info');
      return true;
    } catch (e) {
      onLog("Failed to enable stay awake: $e", 'error');
      return false;
    }
  }

  /// Set the device display rotation.
  /// 0 = natural (portrait), 1 = 90° (landscape), 2 = 180°, 3 = 270° (landscape flipped)
  Future<bool> setRotation(String serial, int rotation) async {
    if (_usesDartClient) return false;
    try {
      // Disable auto-rotation so the fixed rotation takes effect
      await runAdbCommand([
        '-s',
        serial,
        'shell',
        'settings',
        'put',
        'system',
        'accelerometer_rotation',
        '0',
      ]);
      // Set rotation value (0-3)
      await runAdbCommand([
        '-s',
        serial,
        'shell',
        'settings',
        'put',
        'system',
        'user_rotation',
        '$rotation',
      ]);
      onLog("Set display rotation to $rotation.", 'info');
      return true;
    } catch (e) {
      onLog("Failed to set rotation: $e", 'error');
      return false;
    }
  }

  /// Get the current display rotation value (0-3).
  Future<int> getRotation(String serial) async {
    if (_usesDartClient) return 0;
    try {
      final result = await runAdbCommand([
        '-s',
        serial,
        'shell',
        'settings',
        'get',
        'system',
        'user_rotation',
      ]);
      return int.tryParse(result.stdout.toString().trim()) ?? 0;
    } catch (_) {
      return 0;
    }
  }

  /// Get whether auto-rotation (accelerometer) is enabled.
  Future<bool> getAutoRotation(String serial) async {
    if (_usesDartClient) return false;
    try {
      final result = await runAdbCommand([
        '-s',
        serial,
        'shell',
        'settings',
        'get',
        'system',
        'accelerometer_rotation',
      ]);
      return result.stdout.toString().trim() == '1';
    } catch (_) {
      return false;
    }
  }

  /// Enable or disable auto-rotation (accelerometer).
  Future<bool> setAutoRotation(String serial, bool enabled) async {
    if (_usesDartClient) return false;
    try {
      await runAdbCommand([
        '-s',
        serial,
        'shell',
        'settings',
        'put',
        'system',
        'accelerometer_rotation',
        enabled ? '1' : '0',
      ]);
      onLog("Auto-rotation ${enabled ? 'enabled' : 'disabled'}.", 'info');
      return true;
    } catch (e) {
      onLog("Failed to set auto-rotation: $e", 'error');
      return false;
    }
  }

  /// Only pm knows which packages are installed for the owner. A package
  /// dump can also contain uninstalled apps or apps belonging to other users.
  Future<List<InstalledAppModel>> catalogInstalledApps(String serial) async {
    Future<String> read(String command) async {
      const timeout = Duration(seconds: 10);
      if (_usesDartClient) {
        if (_connectedIp == null || serial != '$_connectedIp:$_connectedPort') {
          throw StateError('Device disconnected');
        }
        return Adb.sendSingleCommand(
          command,
          ip: _connectedIp!,
          port: _connectedPort,
        ).timeout(timeout);
      }
      final result = await runAdbCommand(
        ['-s', serial, 'shell', command],
        allowFailure: true,
        logOutput: false,
        timeout: timeout,
      );
      if (result.exitCode != 0) {
        throw StateError('Android could not list installed packages.');
      }
      return result.stdout.toString();
    }

    // Use Android's system flag. An updated built-in app can also live
    // under /data/app, so its APK path is insufficient for uninstall actions.
    const marker = '__OPENPELO_SYSTEM_APPS__';
    final listing = await read(
      'pm list packages -3 --user 0 && echo $marker && pm list packages -s --user 0',
    );
    final installed = <String, bool>{};
    final entry = RegExp(r'^package:([\w.]+)$');
    var system = false;
    for (final raw in const LineSplitter().convert(listing)) {
      final line = raw.trim();
      if (line.isEmpty) continue;
      if (line == marker) {
        system = true;
        continue;
      }
      final name = entry.firstMatch(line)?[1];
      if (name == null) throw const FormatException('Invalid package list.');
      installed[name] = system;
    }
    if (!installed.containsValue(true)) {
      throw const FormatException('Missing Android system package list.');
    }
    Map<String, PackageVersion> versions = const {};
    try {
      versions = parsePackageVersions(await read(packageVersionsCommand));
    } catch (_) {
      // Some Android builds restrict dumpsys. Keep the installed state.
    }
    return [
      for (final package in installed.entries)
        InstalledAppModel(
          packageName: package.key,
          label: _labelFromPackageName(package.key),
          isSystemApp: package.value,
          versionCode: versions[package.key]?.code,
          versionName: versions[package.key]?.name,
        ),
    ];
  }

  Future<List<InstalledAppModel>> listInstalledApps(
    String serial, {
    bool includeSystemApps = false,
  }) async {
    try {
      final apps = await _listInstalledAppSummaries(
        serial,
        includeSystemApps: includeSystemApps,
      );
      apps.sort(InstalledAppModel.byLabel);
      return apps;
    } catch (e) {
      onLog("Failed to list installed apps: $e", 'error');
      return [];
    }
  }

  Future<List<InstalledAppModel>> _listInstalledAppSummaries(
    String serial, {
    required bool includeSystemApps,
  }) async {
    final command = includeSystemApps
        ? 'pm list packages -f'
        : 'pm list packages -f -3';
    final output = await _runPackageListCommand(
      serial,
      command,
      includeSystemApps: includeSystemApps,
    );
    return _parseInstalledAppList(output, includeSystemApps: includeSystemApps);
  }

  Future<String> _runPackageListCommand(
    String serial,
    String mobileCommand, {
    required bool includeSystemApps,
  }) async {
    if (_usesDartClient) {
      if (_connectedIp == null) return '';
      return await Adb.sendSingleCommand(
        mobileCommand,
        ip: _connectedIp!,
        port: _connectedPort,
      );
    }

    final shellArgs = includeSystemApps
        ? ['pm', 'list', 'packages', '-f']
        : ['pm', 'list', 'packages', '-f', '-3'];
    final result = await runAdbCommand(['-s', serial, 'shell', ...shellArgs]);
    return '${result.stdout}${result.stderr}';
  }

  List<InstalledAppModel> _parseInstalledAppList(
    String output, {
    required bool includeSystemApps,
  }) {
    final apps = <InstalledAppModel>[];
    final seenPackages = <String>{};

    for (var line in output.split('\n')) {
      line = line.trim();
      if (line.isEmpty) continue;

      final pathMatch = RegExp(r'^package:(.+)=([^\s]+)$').firstMatch(line);
      final plainMatch = RegExp(r'^package:([^\s]+)$').firstMatch(line);
      final packageName = pathMatch?.group(2) ?? plainMatch?.group(1);
      if (packageName == null || !seenPackages.add(packageName)) continue;

      final sourcePath = pathMatch?.group(1) ?? '';
      final isSystemApp = includeSystemApps && !_isUserAppPath(sourcePath);
      apps.add(
        InstalledAppModel(
          packageName: packageName,
          label: _labelFromPackageName(packageName),
          isSystemApp: isSystemApp,
          sourcePath: pathMatch?.group(1),
        ),
      );
    }

    return apps;
  }

  /// Installed size in bytes by package, for apps stored in `/data/app`.
  ///
  /// This is the space the app itself takes: its APKs, native libraries and
  /// compiled code. Android doesn't let the shell read an app's private data.
  /// Apps in the system image are left out, since removing them frees nothing.
  Future<Map<String, int>> getInstalledAppSizes(
    String serial,
    List<InstalledAppModel> apps,
  ) async {
    const suffix = '/base.apk';
    final packages = {
      for (final app in apps)
        if (app.sourcePath case final path?
            when path.startsWith('/data/app/') && path.endsWith(suffix))
          path.substring(0, path.length - suffix.length): app.packageName,
    };
    final sizes = <String, int>{};
    final folders = packages.keys.toList();
    // Short batches stay well below the command-line limit on Windows.
    for (var start = 0; start < folders.length; start += 40) {
      final command =
          'du -sk ${folders.skip(start).take(40).map(quoteShellArg).join(' ')}';
      final String output;
      if (_usesDartClient) {
        if (_connectedIp == null) return {};
        output = await Adb.sendSingleCommand(
          command,
          ip: _connectedIp!,
          port: _connectedPort,
        );
      } else {
        // du still reports the other folders when it can't read one of them.
        final result = await runAdbCommand(
          ['-s', serial, 'shell', command],
          timeout: const Duration(seconds: 20),
          allowFailure: true,
          logOutput: false,
        );
        output = '${result.stdout}';
      }
      for (final line in const LineSplitter().convert(output)) {
        final match = RegExp(r'^(\d+)\s+(/.+?)\s*$').firstMatch(line);
        final package = packages[match?.group(2)];
        if (package != null) sizes[package] = int.parse(match![1]!) * 1024;
      }
    }
    return sizes;
  }

  bool _isUserAppPath(String sourcePath) {
    final lower = sourcePath.toLowerCase();
    return lower.startsWith('/data/app/') ||
        lower.startsWith('/data/app-private/') ||
        lower.startsWith('/mnt/expand/');
  }

  String _labelFromPackageName(String packageName) {
    final parts = packageName.split('.');
    var raw = parts.isNotEmpty ? parts.last : packageName;
    if (raw.isEmpty && parts.length > 1) {
      raw = parts[parts.length - 2];
    }

    final words = raw
        .split(RegExp(r'[_\s-]+'))
        .where((word) => word.isNotEmpty)
        .map((word) {
          if (word.length == 1) return word.toUpperCase();
          return '${word[0].toUpperCase()}${word.substring(1)}';
        })
        .toList();

    if (words.isEmpty) {
      return packageName;
    }
    return words.join(' ');
  }

  Future<String> _runShellCommandText(String serial, String command) async {
    if (_usesDartClient) {
      if (_connectedIp == null) return '';
      return await Adb.sendSingleCommand(
        command,
        ip: _connectedIp!,
        port: _connectedPort,
      );
    }

    final result = await runAdbCommand(['-s', serial, 'shell', command]);
    return '${result.stdout}${result.stderr}';
  }

  Future<String> _runShellCommandQuiet(String serial, String command) async {
    if (_usesDartClient) {
      if (_connectedIp == null) return '';
      return await Adb.sendSingleCommand(
        command,
        ip: _connectedIp!,
        port: _connectedPort,
      );
    }

    final result = await runAdbCommand(['-s', serial, 'shell', command]);
    return '${result.stdout}${result.stderr}';
  }

  Future<bool> launchPackage(String serial, String packageName) async {
    try {
      final output = await _runShellCommandText(
        serial,
        'monkey -p $packageName -c android.intent.category.LAUNCHER 1',
      );
      final ok =
          !output.toLowerCase().contains('no activities found') &&
          !output.toLowerCase().contains('error');
      onLog(
        ok ? "Launched $packageName" : "Could not launch $packageName",
        ok ? 'info' : 'error',
      );
      return ok;
    } catch (e) {
      onLog("Failed to launch $packageName: $e", 'error');
      return false;
    }
  }

  Future<bool> forceStopPackage(String serial, String packageName) async {
    try {
      await _runShellCommandText(serial, 'am force-stop $packageName');
      onLog("Force stopped $packageName", 'info');
      return true;
    } catch (e) {
      onLog("Failed to force stop $packageName: $e", 'error');
      return false;
    }
  }

  Future<bool> clearPackageData(String serial, String packageName) async {
    try {
      final output = await _runShellCommandText(
        serial,
        'pm clear $packageName',
      );
      final ok =
          output.toLowerCase().contains('success') || output.trim().isEmpty;
      onLog(
        ok
            ? "Cleared data for $packageName"
            : "Could not clear data for $packageName: $output",
        ok ? 'info' : 'error',
      );
      return ok;
    } catch (e) {
      onLog("Failed to clear data for $packageName: $e", 'error');
      return false;
    }
  }

  Future<bool> tapScreen(String serial, int x, int y) async {
    try {
      await _runShellCommandQuiet(serial, 'input tap $x $y');
      return true;
    } catch (e) {
      onLog("Failed to tap screen: $e", 'error');
      return false;
    }
  }

  Future<bool> swipeScreen(
    String serial,
    int startX,
    int startY,
    int endX,
    int endY, {
    int durationMs = 350,
  }) async {
    try {
      await _runShellCommandQuiet(
        serial,
        'input swipe $startX $startY $endX $endY $durationMs',
      );
      return true;
    } catch (e) {
      onLog("Failed to swipe screen: $e", 'error');
      return false;
    }
  }

  Future<bool> pressKey(String serial, int keyCode) async {
    try {
      await _runShellCommandQuiet(serial, 'input keyevent $keyCode');
      return true;
    } catch (e) {
      onLog("Failed to send keyevent $keyCode: $e", 'error');
      return false;
    }
  }

  Future<bool> _runShellStep(
    String serial,
    String label,
    List<String> shellArgs, {
    String? expectedPackage,
    String? skipIfMissing,
  }) async {
    try {
      final result = await runAdbCommand([
        '-s',
        serial,
        'shell',
        ...shellArgs,
      ], allowFailure: true);
      final ok = result.exitCode == 0;
      if (ok &&
          expectedPackage != null &&
          !const LineSplitter()
              .convert(result.stdout.toString())
              .any((line) => line.trim() == 'package:$expectedPackage')) {
        onLog(
          skipIfMissing ??
              '$label: Could not confirm $expectedPackage for user 0.',
          skipIfMissing != null ? 'info' : 'error',
        );
        return false;
      }
      onLog("$label: ${ok ? 'OK' : 'Failed'}", ok ? 'info' : 'error');
      return ok;
    } catch (e) {
      onLog("$label failed: $e", 'error');
      return false;
    }
  }

  static const netflixPackage = 'com.netflix.mediaclient';
  static const _pelotonPlugin = 'com.onepeloton.systempluginui';

  Future<bool> _checkNetflixPackage(
    String serial,
    String label,
    String package, {
    bool? enabled,
  }) => _runShellStep(
    serial,
    label,
    [
      'pm',
      'list',
      'packages',
      if (enabled != null) enabled ? '-e' : '-d',
      '--user',
      '0',
      package,
    ],
    expectedPackage: package,
    skipIfMissing: package == _pelotonPlugin && enabled == null
        ? 'Peloton plugin not installed for user 0. Skipping Netflix fixes.'
        : null,
  );

  Future<Map<String, bool>> enableBuiltinNetflix(
    String serial, {
    bool Function()? isTargetCurrent,
  }) async {
    if (_usesDartClient) {
      onLog('Netflix fixes require a desktop or Android ADB host.', 'info');
      return {};
    }

    final results = <String, bool>{};
    for (final (label, package) in [
      ('Find Netflix package', netflixPackage),
      ('Find Peloton plugin', _pelotonPlugin),
    ]) {
      final present = await _checkNetflixPackage(serial, label, package);
      results[label] = present;
      if (!present) return results;
    }
    if (isTargetCurrent != null && !isTargetCurrent()) {
      onLog('Device changed. Skipping Netflix fixes.', 'info');
      results['Confirm install target'] = false;
      return results;
    }
    onLog('Applying Netflix fixes and disabling the Peloton plugin...', 'info');
    results['Whitelist Netflix from Doze'] = await _runShellStep(
      serial,
      'Whitelisting Netflix from Doze',
      ['dumpsys', 'deviceidle', 'whitelist', '+$netflixPackage'],
    );
    results['Allow Netflix background runs'] = await _runShellStep(
      serial,
      'Allowing Netflix background runs',
      ['cmd', 'appops', 'set', netflixPackage, 'RUN_IN_BACKGROUND', 'allow'],
    );
    results['Allow Netflix foreground service'] = await _runShellStep(
      serial,
      'Allowing Netflix foreground service',
      ['cmd', 'appops', 'set', netflixPackage, 'START_FOREGROUND', 'allow'],
    );
    results['Disable Peloton OEM cleanup plugin'] = await _runShellStep(
      serial,
      'Disabling Peloton OEM cleanup plugin',
      ['pm', 'disable-user', '--user', '0', _pelotonPlugin],
    );
    results['Verify OEM plugin disabled'] = await _checkNetflixPackage(
      serial,
      'Verifying OEM plugin is disabled',
      _pelotonPlugin,
      enabled: false,
    );
    if (results.containsValue(false)) {
      onLog(
        'Netflix fixes incomplete. Retry in Tools → Enable/Disable Built-in Netflix.',
        'error',
      );
    } else {
      onLog('Netflix fixes applied. Peloton plugin disabled.', 'info');
    }
    return results;
  }

  Future<Map<String, bool>> disableBuiltinNetflix(String serial) async {
    if (_usesDartClient) return {};

    final results = <String, bool>{};
    results['Re-enable Peloton OEM cleanup plugin'] = await _runShellStep(
      serial,
      'Re-enabling Peloton OEM cleanup plugin',
      ['pm', 'enable', '--user', '0', _pelotonPlugin],
    );
    results['Remove Netflix Doze whitelist'] = await _runShellStep(
      serial,
      'Removing Netflix Doze whitelist',
      ['dumpsys', 'deviceidle', 'whitelist', '-$netflixPackage'],
    );
    results['Restore Netflix background appop'] = await _runShellStep(
      serial,
      'Restoring Netflix background appop',
      ['cmd', 'appops', 'set', netflixPackage, 'RUN_IN_BACKGROUND', 'default'],
    );
    results['Restore Netflix foreground service appop'] = await _runShellStep(
      serial,
      'Restoring Netflix foreground service appop',
      ['cmd', 'appops', 'set', netflixPackage, 'START_FOREGROUND', 'default'],
    );
    results['Verify OEM plugin package'] = await _checkNetflixPackage(
      serial,
      'Verifying OEM plugin is enabled',
      _pelotonPlugin,
      enabled: true,
    );

    return results;
  }

  /// Whether this is the original Peloton Bike. Only that bike uses the RB1V
  /// tablets. Newer tablets are shared with other machines, so Peloton's own
  /// platform setting decides. Null means the tablet couldn't say.
  Future<bool?> isOriginalPelotonBike(DeviceModel device) async {
    if (RegExp(r'\bRB1V', caseSensitive: false).hasMatch(device.name ?? '')) {
      return true;
    }
    // OpenPelo running on the tablet has no ADB to ask with.
    if (device.transport == 'local') return null;
    try {
      // No timeout: on Android, one would close the whole connection.
      final result = await runAdbCommand(
        ['-s', device.serial, 'shell', 'settings get global peloton_platform'],
        allowFailure: true,
        logOutput: false,
      );
      if (result.exitCode != 0) return null;
      final platform = result.stdout.toString().trim().toLowerCase();
      if (const {'', 'null', 'unknown'}.contains(platform)) return null;
      return platform == 'v1';
    } catch (_) {
      return null;
    }
  }

  /// Packages that can open when the rider presses Home, or none if the tablet
  /// can't say. This runs without being asked, so it stays out of the log.
  Future<Set<String>> homeScreenPackages(String serial) async {
    if (_usesDartClient) return const {};
    try {
      final result = await runAdbCommand(
        [
          '-s',
          serial,
          'shell',
          'pm query-activities --components '
              '-a android.intent.action.MAIN -c android.intent.category.HOME',
        ],
        allowFailure: true,
        logOutput: false,
      );
      if (result.exitCode != 0) return const {};
      return {
        for (final line in result.stdout.toString().split('\n'))
          if (_extractComponentFromLine(line.trim()) case final component?)
            component.split('/').first,
      };
    } catch (_) {
      return const {};
    }
  }

  /// Get installed launcher (home) apps on the device.
  /// Returns a list of maps with 'package', 'component', and 'label' keys.
  Future<List<Map<String, String>>> getInstalledLaunchers(String serial) async {
    if (_usesDartClient) return [];
    try {
      final result = await runAdbCommand([
        '-s',
        serial,
        'shell',
        'pm',
        'query-activities',
        '--components',
        '-a',
        'android.intent.action.MAIN',
        '-c',
        'android.intent.category.HOME',
      ]);
      final output = result.stdout.toString().trim();
      final launchers = <Map<String, String>>[];
      final seenComponents = <String>{};

      for (var line in output.split('\n')) {
        line = line.trim();
        if (line.isEmpty) continue;
        final component = _extractComponentFromLine(line);
        if (component == null || !seenComponents.add(component)) continue;
        final pkg = component.split('/')[0];
        if (pkg.isNotEmpty) {
          final label = await _getAppLabel(serial, pkg);
          launchers.add({
            'package': pkg,
            'component': component,
            'label': label ?? pkg,
          });
        }
      }

      // Fallback if query-activities returned nothing
      if (launchers.isEmpty) {
        final result2 = await runAdbCommand([
          '-s',
          serial,
          'shell',
          'cmd',
          'package',
          'resolve-activity',
          '--components',
          '-a',
          'android.intent.action.MAIN',
          '-c',
          'android.intent.category.HOME',
        ]);
        final output2 = result2.stdout.toString().trim();
        for (var line in output2.split('\n')) {
          line = line.trim();
          if (line.isEmpty) continue;
          final component = _extractComponentFromLine(line);
          if (component == null || !seenComponents.add(component)) continue;
          final pkg = component.split('/')[0];
          if (pkg.isNotEmpty) {
            final label = await _getAppLabel(serial, pkg);
            launchers.add({
              'package': pkg,
              'component': component,
              'label': label ?? pkg,
            });
          }
        }
      }

      return launchers;
    } catch (e) {
      onLog("Failed to list launchers: $e", 'error');
      return [];
    }
  }

  /// Set the default HOME activity to the given launcher component.
  Future<bool> setDefaultLauncher(String serial, String component) async {
    if (_usesDartClient) return false;
    try {
      final result = await runAdbCommand([
        '-s',
        serial,
        'shell',
        'cmd',
        'package',
        'set-home-activity',
        component,
      ]);
      if (result.exitCode == 0) {
        onLog("Default launcher set to $component", 'info');
        return true;
      }
      onLog("Failed to set default launcher: ${result.stderr}", 'error');
      return false;
    } catch (e) {
      onLog("Failed to set default launcher: $e", 'error');
      return false;
    }
  }

  /// Get the currently resolved default HOME activity component.
  /// Returns values like `com.example.launcher/.MainActivity`.
  Future<String?> getDefaultLauncherComponent(String serial) async {
    if (_usesDartClient) return null;
    try {
      final result = await runAdbCommand([
        '-s',
        serial,
        'shell',
        'cmd',
        'package',
        'resolve-activity',
        '--brief',
        '-a',
        'android.intent.action.MAIN',
        '-c',
        'android.intent.category.HOME',
      ]);
      if (result.exitCode != 0) return null;

      final output = result.stdout.toString().trim();
      for (var line in output.split('\n')) {
        line = line.trim();
        if (line.isEmpty) continue;
        final component = _extractComponentFromLine(line);
        if (component != null) return component;
      }
      return null;
    } catch (e) {
      onLog("Failed to get current default launcher: $e", 'error');
      return null;
    }
  }

  /// Open the app info / settings page for a specific package on the device.
  Future<bool> openAppSettings(String serial, String packageName) async {
    if (_usesDartClient) return false;
    try {
      await runAdbCommand([
        '-s',
        serial,
        'shell',
        'am',
        'start',
        '-a',
        'android.settings.APPLICATION_DETAILS_SETTINGS',
        '-d',
        'package:$packageName',
      ]);
      onLog("Opened app settings for $packageName on device", 'info');
      return true;
    } catch (e) {
      onLog("Failed to open app settings: $e", 'error');
      return false;
    }
  }

  /// Get a friendly app label for a package.
  Future<String?> _getAppLabel(String serial, String pkg) async {
    try {
      final result = await runAdbCommand([
        '-s',
        serial,
        'shell',
        'dumpsys',
        'package',
        pkg,
      ]);
      final output = result.stdout.toString();
      final match = RegExp(
        r'targetSdk=.*?\n\s+.*?label[=:]([^\n]+)',
        caseSensitive: false,
      ).firstMatch(output);
      if (match != null) {
        final label = match.group(1)?.trim();
        if (label != null && label.isNotEmpty && !label.startsWith('0x')) {
          return label;
        }
      }
    } catch (_) {}
    return null;
  }

  String? _extractComponentFromLine(String line) {
    final match = RegExp(r'([A-Za-z0-9_.$]+/[A-Za-z0-9_.$]+)').firstMatch(line);
    return match?.group(1);
  }

  /// Get the WiFi IP address of a connected device via its shell.
  Future<String?> getDeviceIp(String serial) async {
    if (_usesDartClient) return null;
    try {
      final result = await runAdbCommand([
        '-s',
        serial,
        'shell',
        'ip',
        'route',
      ], timeout: const Duration(seconds: 5));
      final output = result.stdout.toString();
      // Look for "src <IP>" in the output of `ip route`
      final match = RegExp(r'src\s+(\d+\.\d+\.\d+\.\d+)').firstMatch(output);
      if (match != null) return match.group(1);

      // Fallback: try `ip addr show wlan0`
      final result2 = await runAdbCommand([
        '-s',
        serial,
        'shell',
        'ip',
        'addr',
        'show',
        'wlan0',
      ], timeout: const Duration(seconds: 5));
      final output2 = result2.stdout.toString();
      final match2 = RegExp(r'inet\s+(\d+\.\d+\.\d+\.\d+)').firstMatch(output2);
      if (match2 != null) return match2.group(1);
    } catch (e) {
      onLog("Failed to get device IP: $e", 'error');
    }
    return null;
  }

  Future<void> connectWifi(String ip, {String port = '5555'}) async {
    if (_usesDartClient) {
      // For mobile 'connect', checking connectivity is basically trying a command
      // Treat every explicit connect request as a new session, including a
      // reconnect to the same endpoint.
      _devicePropertiesCache.clear();
      _connectedIp = ip;
      _connectedPort = int.tryParse(port) ?? 5555;
      try {
        await Adb.sendSingleCommand(
          'echo init',
          ip: _connectedIp!,
          port: _connectedPort,
        );
        onLog("Mobile ADB Client set to $_connectedIp:$_connectedPort", 'info');
      } catch (e) {
        _connectedIp = null;
        rethrow;
      }
      return;
    }

    final result = await runAdbCommand([
      'connect',
      '$ip:$port',
    ], timeout: const Duration(seconds: 10));
    final output = '${result.stdout}\n${result.stderr}'.toLowerCase();
    if (!output
        .split('\n')
        .any(
          (line) =>
              line.trim() == 'connected to ${ip.toLowerCase()}:$port' ||
              line.trim() == 'already connected to ${ip.toLowerCase()}:$port',
        )) {
      throw AdbCommandException(['connect', '$ip:$port'], result);
    }
  }

  Future<void> pairDevice(String ip, String port, String code) async {
    if (_usesDartClient) {
      throw UnsupportedError(
        'Pairing is not supported by the mobile ADB client.',
      );
    }
    final result = await runAdbCommand(['pair', '$ip:$port', code]);
    final output = '${result.stdout}\n${result.stderr}'.toLowerCase();
    if (!output.contains('successfully paired')) {
      throw AdbCommandException(['pair', '$ip:$port', '<redacted>'], result);
    }
  }

  Future<List<Map<String, String>>> getMdnsServices() async {
    if (isMobile) {
      // Use multicast_dns package
      final List<Map<String, String>> services = [];
      final client = MDnsClient();
      try {
        if (Platform.isAndroid) {
          await _android.invokeMethod<void>('multicast', true);
        }
        await client.start();

        Future<void> lookup(String type) async {
          await for (final PtrResourceRecord ptr
              in client.lookup<PtrResourceRecord>(
                ResourceRecordQuery.serverPointer(type),
              )) {
            await for (final SrvResourceRecord srv
                in client.lookup<SrvResourceRecord>(
                  ResourceRecordQuery.service(ptr.domainName),
                )) {
              await for (final IPAddressResourceRecord ip
                  in client.lookup<IPAddressResourceRecord>(
                    ResourceRecordQuery.addressIPv4(srv.target),
                  )) {
                services.add({
                  'name': ptr.domainName,
                  'ip': ip.address.address,
                  'port': srv.port.toString(),
                  'type': type,
                });
              }
            }
          }
        }

        await Future.wait([
          lookup('_adb-tls-pairing._tcp.local'),
          lookup('_adb-tls-connect._tcp.local'),
          lookup('_adb._tcp.local'),
        ]);
      } catch (e) {
        onLog("Mobile mDNS Error: $e", 'error');
      } finally {
        client.stop();
        if (Platform.isAndroid) {
          await _android.invokeMethod<void>('multicast', false);
        }
      }
      return services;
    }

    try {
      final result = await runAdbCommand(
        ['mdns', 'services'],
        timeout: const Duration(seconds: 5),
        logOutput: false,
      );
      return parseAdbMdnsServices(result.stdout.toString());
    } catch (e) {
      onLog("MDNS scan failed: $e", 'error');
      return [];
    }
  }

  Future<List<String>> scanNetworkForPort(int port) async {
    try {
      final info = NetworkInfo();
      String? ip = await info.getWifiIP();

      // Fallback for some environments (simulators etc)
      if (ip == null) {
        final interfaces = await NetworkInterface.list(
          type: InternetAddressType.IPv4,
          includeLinkLocal: false,
        );
        for (var interface in interfaces) {
          for (var addr in interface.addresses) {
            if (!addr.isLoopback) {
              ip = addr.address;
              break;
            }
          }
          if (ip != null) break;
        }
      }

      if (ip == null) {
        onLog("Could not determine local IP for scanning.", 'error');
        return [];
      }

      onLog("Scanning subnet of $ip for port $port ...", 'info');
      final String subnet = ip.substring(0, ip.lastIndexOf('.'));
      final List<Future<String?>> futures = [];

      // Scan 1-255
      for (int i = 1; i < 255; i++) {
        final String testIp = '$subnet.$i';
        // Skip our own IP if you want, but sometimes helpful to see
        futures.add(_checkPort(testIp, port));
      }

      final results = await Future.wait(futures);
      final found = results.whereType<String>().toList();
      onLog("Scan Complete. Found ${found.length} devices.", 'info');
      return found;
    } catch (e) {
      onLog("Network scan failed: $e", 'error');
      return [];
    }
  }

  Future<String?> _checkPort(String ip, int port) async {
    try {
      final socket = await Socket.connect(
        ip,
        port,
        timeout: const Duration(milliseconds: 300),
      );
      socket.destroy();
      return ip;
    } catch (e) {
      return null;
    }
  }

  Future<void> takeScreenshot(String serial, String localPath) async {
    final remotePath = '/sdcard/screenshot.png';

    if (_usesDartClient) {
      if (_connectedIp == null) return;
      try {
        await Adb.sendSingleCommand(
          'screencap -p $remotePath',
          ip: _connectedIp!,
          port: _connectedPort,
        );
        onLog("Downloading screenshot...", 'info');
        bool success = await Adb.downloadFile(
          remotePath,
          localPath,
          ip: _connectedIp!,
          port: _connectedPort,
        );
        if (success) {
          await Adb.sendSingleCommand(
            'rm $remotePath',
            ip: _connectedIp!,
            port: _connectedPort,
          );
          onLog("Screenshot saved to $localPath", 'info');
        } else {
          onLog("Failed to download screenshot.", 'error');
        }
      } catch (e) {
        onLog("Screenshot exception: $e", 'error');
      }
      return;
    }

    await runAdbCommand(['-s', serial, 'shell', 'screencap', '-p', remotePath]);
    await runAdbCommand(['-s', serial, 'pull', remotePath, localPath]);
    await runAdbCommand(['-s', serial, 'shell', 'rm', remotePath]);
  }

  Future<Uint8List?> getScreenShotBytes(String serial) async {
    if (Platform.isAndroid) {
      return _android.invokeMethod<Uint8List>('screenshot', serial);
    }
    if (_usesDartClient) {
      if (_connectedIp == null) return null;
      try {
        final tempDir = await getTemporaryDirectory();
        final start = DateTime.now().millisecondsSinceEpoch;
        final localPath = p.join(tempDir.path, 'temp_screen_$start.png');
        final remotePath = '/sdcard/temp_screen_$start.png';

        // 1. Cap
        await Adb.sendSingleCommand(
          'screencap -p $remotePath',
          ip: _connectedIp!,
          port: _connectedPort,
        );
        // 2. Pull
        bool success = await Adb.downloadFile(
          remotePath,
          localPath,
          ip: _connectedIp!,
          port: _connectedPort,
        );
        // 3. Del (Fire and forget to speed up UI?)
        // No, we should clean up. But maybe async without await?
        Adb.sendSingleCommand(
          'rm $remotePath',
          ip: _connectedIp!,
          port: _connectedPort,
        );

        if (success) {
          final file = File(localPath);
          final bytes = await file.readAsBytes();
          await file.delete(); // Clean local
          return bytes;
        }
      } catch (e) {
        onLog("Mobile Stream error: $e", 'error');
      }
      return null;
    }

    try {
      // Use exec-out which dumps binary to stdout
      if (_adbPath == null) await init();
      final result = await Process.run(_adbPath!, [
        '-s',
        serial,
        'exec-out',
        'screencap',
        '-p',
      ], stdoutEncoding: null);
      if (result.exitCode == 0) {
        return result.stdout as Uint8List;
      }
      return null;
    } catch (e) {
      onLog("Stream failed: $e", 'error');
      return null;
    }
  }

  Future<Process> startRecording(String serial) async {
    if (isMobile) {
      throw Exception("Recording not supported on mobile (client mode).");
    }

    if (_adbPath == null) await init();
    // Spawns a process that we have to kill later
    onLog("Starting screen recording...", 'info');
    return Process.start(_adbPath!, [
      '-s',
      serial,
      'shell',
      'screenrecord',
      '/sdcard/screenrecord.mp4',
    ]);
  }

  Future<void> pullRecording(String serial, String localPath) async {
    final remotePath = '/sdcard/screenrecord.mp4';

    if (_usesDartClient) {
      if (_connectedIp == null) return;
      try {
        onLog("Downloading recording...", 'info');
        bool success = await Adb.downloadFile(
          remotePath,
          localPath,
          ip: _connectedIp!,
          port: _connectedPort,
        );
        if (success) {
          await Adb.sendSingleCommand(
            'rm $remotePath',
            ip: _connectedIp!,
            port: _connectedPort,
          );
          onLog("Recording saved to $localPath", 'info');
        } else {
          onLog("Failed to download recording.", 'error');
        }
      } catch (e) {
        onLog("Pull recording exception: $e", 'error');
      }
      return;
    }

    await runAdbCommand(['-s', serial, 'pull', remotePath, localPath]);
    await runAdbCommand(['-s', serial, 'shell', 'rm', remotePath]);
  }

  // ---------------------------------------------------------------------------
  // File manager
  // ---------------------------------------------------------------------------

  Future<List<DeviceFileEntry>> listDirectory(
    String serial,
    String path,
  ) async {
    // Trailing slash makes ls follow symlinked directories such as /sdcard.
    final target = path.endsWith('/') ? path : '$path/';
    final output = await _runShellCommandText(
      serial,
      'ls -la ${quoteShellArg(target)}',
    );
    final lower = output.toLowerCase();
    if (lower.contains('permission denied') ||
        lower.contains('no such file') ||
        lower.contains('not a directory')) {
      throw Exception(output.trim().split('\n').first);
    }
    return parseLsOutput(output, path);
  }

  /// Files in shared storage of at least [minBytes], largest first.
  Future<List<DeviceFileEntry>> findLargeFiles(
    String serial, {
    required int minBytes,
  }) async {
    // The trailing slash follows the /sdcard link. find can't open some app
    // folders, so its exit code isn't a failure when it still lists files.
    // find passes each path to stat directly, without another shell.
    final command =
        'find /sdcard/ -type f -size +${minBytes - 1}c '
        "-exec stat -c '%s %y %n' '{}' +";
    if (_usesDartClient) {
      if (_connectedIp == null) throw Exception('Not connected.');
      return parseLargeFiles(
        await Adb.sendSingleCommand(
          command,
          ip: _connectedIp!,
          port: _connectedPort,
        ),
      );
    }
    final result = await runAdbCommand(
      ['-s', serial, 'shell', command],
      timeout: const Duration(seconds: 60),
      allowFailure: true,
      logOutput: false,
    );
    final files = parseLargeFiles('${result.stdout}');
    final error = '${result.stderr}'.trim();
    final onlyDenied = const LineSplitter()
        .convert(error)
        .every((line) => line.toLowerCase().contains('permission denied'));
    if (files.isEmpty && result.exitCode != 0 && !(onlyDenied && error != '')) {
      throw Exception(
        error.isEmpty
            ? 'The device stopped responding.'
            : error.split('\n').first,
      );
    }
    return files;
  }

  Future<void> pushFile(
    String serial,
    String localPath,
    String remoteDir,
  ) async {
    if (_usesDartClient) {
      throw Exception("Uploading files is not supported on the mobile client.");
    }
    final remotePath = joinRemotePath(remoteDir, p.basename(localPath));
    if (await _remoteEntryExists(serial, remotePath)) {
      throw Exception('A file named ${p.basename(localPath)} already exists.');
    }

    final temporaryPath = await _unusedRemoteTransferPath(serial, remoteDir);
    try {
      await runAdbCommand(['-s', serial, 'push', localPath, temporaryPath]);
      final renameResult = await _renameEntryNoClobber(
        serial,
        temporaryPath,
        remotePath,
      );
      if (renameResult == _RenameEntryResult.destinationExists) {
        throw Exception(
          'A file named ${p.basename(localPath)} already exists.',
        );
      }
      if (renameResult == _RenameEntryResult.failed) {
        throw Exception('Could not finish uploading ${p.basename(localPath)}.');
      }
    } catch (_) {
      await _runSilentShellCommand(
        serial,
        'rm -rf ${quoteShellArg(temporaryPath)}',
      );
      rethrow;
    }
  }

  Future<void> pullEntry(
    String serial,
    String remotePath,
    String localPath,
  ) async {
    final temporaryPath = await _unusedLocalTransferPath(localPath);
    try {
      if (_usesDartClient) {
        if (_connectedIp == null) throw Exception("No device connected.");
        final success = await Adb.downloadFile(
          remotePath,
          temporaryPath,
          ip: _connectedIp!,
          port: _connectedPort,
        );
        if (!success) throw Exception("Failed to download $remotePath");
      } else {
        await runAdbCommand(['-s', serial, 'pull', remotePath, temporaryPath]);
      }
      await _moveLocalEntry(temporaryPath, localPath);
    } catch (_) {
      await _deleteLocalEntry(temporaryPath);
      rethrow;
    }
  }

  Future<bool> makeDirectory(String serial, String path) =>
      _runSilentShellCommand(serial, 'mkdir -p ${quoteShellArg(path)}');

  Future<bool> renameEntry(String serial, String from, String to) async {
    final result = await _renameEntryNoClobber(serial, from, to);
    if (result == _RenameEntryResult.destinationExists) {
      onLog('Destination already exists: $to', 'error');
    }
    return result == _RenameEntryResult.renamed;
  }

  Future<_RenameEntryResult> _renameEntryNoClobber(
    String serial,
    String from,
    String to,
  ) async {
    const destinationExistsMarker = '__OPENPELO_DESTINATION_EXISTS__';
    final quotedTo = quoteShellArg(to);
    try {
      final output = await _runShellCommandText(
        serial,
        'if [ -e $quotedTo ] || [ -L $quotedTo ]; then '
        'printf $destinationExistsMarker; '
        'else mv ${quoteShellArg(from)} $quotedTo; fi',
      );
      final text = output.trim();
      if (text == destinationExistsMarker) {
        return _RenameEntryResult.destinationExists;
      }
      if (text.isEmpty) return _RenameEntryResult.renamed;
      onLog(text, 'error');
      return _RenameEntryResult.failed;
    } catch (e) {
      onLog('Shell command failed: $e', 'error');
      return _RenameEntryResult.failed;
    }
  }

  Future<bool> deleteEntry(String serial, String path) =>
      _runSilentShellCommand(serial, 'rm -rf ${quoteShellArg(path)}');

  /// Runs a shell command that prints nothing on success and returns whether
  /// it stayed silent.
  Future<bool> _runSilentShellCommand(String serial, String command) async {
    try {
      final output = await _runShellCommandText(serial, command);
      final ok = output.trim().isEmpty;
      if (!ok) onLog(output.trim(), 'error');
      return ok;
    } catch (e) {
      onLog("Shell command failed: $e", 'error');
      return false;
    }
  }

  Future<bool> _remoteEntryExists(String serial, String path) async {
    final quotedPath = quoteShellArg(path);
    final output = await _runShellCommandText(
      serial,
      'if [ -e $quotedPath ] || [ -L $quotedPath ]; then printf 1; '
      'else printf 0; fi',
    );
    return output.trim() == '1';
  }

  Future<String> _unusedRemoteTransferPath(
    String serial,
    String remoteDir,
  ) async {
    final stamp = DateTime.now().microsecondsSinceEpoch;
    for (var suffix = 0; ; suffix++) {
      final name = '.openpelo-upload-$stamp${suffix == 0 ? '' : '-$suffix'}';
      final candidate = joinRemotePath(remoteDir, name);
      if (!await _remoteEntryExists(serial, candidate)) return candidate;
    }
  }

  Future<String> _unusedLocalTransferPath(String localPath) async {
    final directory = p.dirname(localPath);
    final stamp = DateTime.now().microsecondsSinceEpoch;
    for (var suffix = 0; ; suffix++) {
      final name = '.openpelo-download-$stamp${suffix == 0 ? '' : '-$suffix'}';
      final candidate = p.join(directory, name);
      if (!await File(candidate).exists() &&
          !await Directory(candidate).exists()) {
        return candidate;
      }
    }
  }

  Future<void> _moveLocalEntry(String from, String to) async {
    if (await File(from).exists()) {
      await File(from).rename(to);
      return;
    }
    if (await Directory(from).exists()) {
      await Directory(from).rename(to);
      return;
    }
    throw Exception('Downloaded entry was not created.');
  }

  Future<void> _deleteLocalEntry(String path) async {
    if (await File(path).exists()) {
      await File(path).delete();
    } else if (await Directory(path).exists()) {
      await Directory(path).delete(recursive: true);
    }
  }
}

enum _RenameEntryResult { renamed, destinationExists, failed }

/// Match the trailing service type and IPv4 endpoint so an instance name
/// containing spaces (including a collision suffix like " (2)") stays intact.
List<Map<String, String>> parseAdbMdnsServices(String output) {
  final services = <Map<String, String>>[];
  final row = RegExp(
    r'^(.+?)\s+(_adb(?:-tls-(?:pairing|connect))?\._tcp(?:\.local)?\.?)'
    r'\s+([\d.]+):([1-9]\d{0,4})$',
    caseSensitive: false,
  );
  for (final line in const LineSplitter().convert(output)) {
    final match = row.firstMatch(line.trim());
    if (match == null) continue;
    final ip = match.group(3)!;
    final port = match.group(4)!;
    if (InternetAddress.tryParse(ip)?.rawAddress.join('.') != ip ||
        int.parse(port) > 65535) {
      continue;
    }
    services.add({
      'name': match.group(1)!,
      'ip': ip,
      'port': port,
      'type': match.group(2)!,
    });
  }
  return services;
}

/// mDNS instance names can contain spaces, for example a collision suffix (2).
(String, String)? parseAdbDeviceEntry(String line) {
  final match = RegExp(
    r'^(.+?)\s+(device|offline|unauthorized)(?:\s|$)',
  ).firstMatch(line.trim());
  return match == null ? null : (match.group(1)!, match.group(2)!);
}

String? parsePlatformToolsRevision(String sourceProperties) {
  for (final line in const LineSplitter().convert(sourceProperties)) {
    final match = RegExp(r'^Pkg\.Revision\s*=\s*(\S+)\s*$').firstMatch(line);
    if (match != null) return match.group(1);
  }
  return null;
}

/// Parses Android's standard `getprop` output without requiring one command
/// per property. Unknown or malformed lines are ignored so this remains
/// compatible with vendor-customized property output.
Map<String, String> parseDeviceProperties(String output) {
  final properties = <String, String>{};
  final pattern = RegExp(r'^\[([^\]]+)\]:\s*\[([^\]]*)\]\s*$');
  for (final line in const LineSplitter().convert(output)) {
    final match = pattern.firstMatch(line.trim());
    if (match != null) properties[match.group(1)!] = match.group(2)!;
  }
  return properties;
}

class AdbCommandException implements Exception {
  final List<String> args;
  final ProcessResult result;

  AdbCommandException(this.args, this.result);

  @override
  String toString() {
    final details = '${result.stderr}${result.stdout}'.trim();
    return 'ADB command failed (exit ${result.exitCode}): '
        'adb ${args.join(' ')}${details.isEmpty ? '' : '\n$details'}';
  }
}
