import 'package:path/path.dart' as p;
import '../models/device_file_model.dart';

final _posix = p.posix;

/// Quotes [value] for safe use inside an Android shell command string.
String quoteShellArg(String value) => "'${value.replaceAll("'", r"'\''")}'";

String joinRemotePath(String dir, String name) =>
    _posix.normalize(_posix.join(dir, name));

String parentRemotePath(String path) {
  final normalized = _posix.normalize(path);
  if (normalized == '/' || normalized.isEmpty) return '/';
  return _posix.dirname(normalized);
}

/// Maps [localPath], which lives inside the local folder [localRoot], to the
/// matching device path under [remoteRoot], so a folder upload keeps its
/// layout. [context] defaults to the host platform's path rules.
String remotePathForLocalEntry(
  String localRoot,
  String localPath,
  String remoteRoot, {
  p.Context? context,
}) {
  final local = context ?? p.context;
  final segments = local.split(local.relative(localPath, from: localRoot));
  if (segments.any((s) => s == '..' || local.isAbsolute(s))) {
    throw FormatException('$localPath is not inside $localRoot');
  }
  return joinRemotePath(remoteRoot, _posix.joinAll(segments));
}

/// Builds a local destination for a remote entry without allowing the remote
/// name to introduce host path separators or escape [root].
String safeLocalEntryPath(String root, String name) {
  if (name.isEmpty ||
      name == '.' ||
      name == '..' ||
      name.contains('/') ||
      name.contains(r'\')) {
    throw FormatException('Unsupported device filename: $name');
  }

  final normalizedRoot = p.normalize(p.absolute(root));
  final candidate = p.normalize(p.join(normalizedRoot, name));
  if (!p.isWithin(normalizedRoot, candidate)) {
    throw FormatException('Device filename escapes the save location: $name');
  }
  return candidate;
}

final _lsLine = RegExp(
  r'^([\-dlcbps])[rwxsStT\-]{9}[+.@]?\s+(.*?)\s*(\d{4}-\d{2}-\d{2})\s+(\d{2}:\d{2}(?::\d{2})?)\s(.*)$',
);

/// Parses `ls -la` output from Android's toybox or legacy toolbox shells.
///
/// Toybox:  `drwxrwx--x 2 root sdcard_rw 4096 2024-01-01 12:00 Name`
/// Toolbox: `drwxrwx--x root sdcard_rw 2024-01-01 12:00 Name`
List<DeviceFileEntry> parseLsOutput(String output, String parentPath) {
  final entries = <DeviceFileEntry>[];

  for (final rawLine in output.split('\n')) {
    final line = rawLine.trimRight();
    if (line.isEmpty || line.startsWith('total ')) continue;

    final match = _lsLine.firstMatch(line);
    if (match == null) continue;

    final typeChar = match.group(1)!;
    final middle = match.group(2)!.trim();
    final date = match.group(3)!;
    final time = match.group(4)!;
    var name = match.group(5)!;

    final isSymlink = typeChar == 'l';
    if (isSymlink) {
      final arrow = name.indexOf(' -> ');
      if (arrow >= 0) name = name.substring(0, arrow);
    }
    if (name.isEmpty || name == '.' || name == '..') continue;

    int? size;
    final middleTokens = middle.split(RegExp(r'\s+'));
    if (middleTokens.length >= 3) {
      size = int.tryParse(middleTokens.last);
    }

    entries.add(
      DeviceFileEntry(
        name: name,
        path: joinRemotePath(parentPath, name),
        isDirectory: typeChar == 'd',
        isSymlink: isSymlink,
        sizeBytes: typeChar == '-' ? size : null,
        modified: '$date $time',
      ),
    );
  }

  sortDeviceFiles(entries);
  return entries;
}

/// Whether [path] is in the part of shared storage that apps manage themselves.
bool isAppStorage(String path) =>
    path == '/sdcard/Android' || path.startsWith('/sdcard/Android/');

/// Parses `size date time zone /path` lines from `stat -c '%s %y %n'`, largest
/// first. Lines that don't match, such as errors, are skipped.
List<DeviceFileEntry> parseLargeFiles(String output) {
  final pattern = RegExp(
    r'^(\d+) (\d{4}-\d\d-\d\d \d\d:\d\d)\S* [+-]\d{4} (/.+)$',
  );
  final files = <DeviceFileEntry>[];
  for (final line in output.split(RegExp(r'\r?\n'))) {
    final match = pattern.firstMatch(line);
    if (match == null) continue;
    final path = _posix.normalize(match[3]!);
    files.add(
      DeviceFileEntry(
        name: _posix.basename(path),
        path: path,
        isDirectory: false,
        sizeBytes: int.parse(match[1]!),
        modified: match[2],
      ),
    );
  }
  sortDeviceFiles(files, sort: DeviceFileSort.size, ascending: false);
  return files;
}

/// Column a device listing can be ordered by.
enum DeviceFileSort { name, modified, size }

/// Sorts [entries] in place. Directories always stay grouped above files; the
/// [sort] column and [ascending] direction apply within each group. Entries
/// missing a size or timestamp fall back to case-insensitive name order.
void sortDeviceFiles(
  List<DeviceFileEntry> entries, {
  DeviceFileSort sort = DeviceFileSort.name,
  bool ascending = true,
}) {
  int byName(DeviceFileEntry a, DeviceFileEntry b) =>
      a.name.toLowerCase().compareTo(b.name.toLowerCase());

  entries.sort((a, b) {
    if (a.isDirectory != b.isDirectory) return a.isDirectory ? -1 : 1;

    var result = 0;
    switch (sort) {
      case DeviceFileSort.name:
        result = byName(a, b);
      case DeviceFileSort.modified:
        // Timestamps are 'YYYY-MM-DD HH:MM[:SS]', so string order is time
        // order. Unknown timestamps sort last when ascending.
        final am = a.modified;
        final bm = b.modified;
        if (am == null || bm == null) {
          result = am == bm ? 0 : (am == null ? 1 : -1);
        } else {
          result = am.compareTo(bm);
        }
      case DeviceFileSort.size:
        result = (a.sizeBytes ?? -1).compareTo(b.sizeBytes ?? -1);
    }

    if (result == 0) return byName(a, b);
    return ascending ? result : -result;
  });
}
