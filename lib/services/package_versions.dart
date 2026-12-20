import 'dart:convert';

// Filter on the device so version lookups need one bounded ADB command, even
// on older builds without pm list packages --show-versioncode.
const packageVersionsCommand =
    r"dumpsys package packages | grep -E '^[ ]*(Package \[|versionName=|versionCode=)'";

typedef PackageVersion = ({String? name, int? code});

Map<String, PackageVersion> parsePackageVersions(String output) {
  final header = RegExp(r'^Package \[([\w.]+)\]');
  final code = RegExp(r'^versionCode=(\d+)\b');
  final versions = <String, PackageVersion>{};
  String? package;
  for (final raw in const LineSplitter().convert(output)) {
    final line = raw.trim();
    if (line.startsWith('Package [')) {
      package = header.firstMatch(line)?[1];
      // Updated system apps can have a second, hidden factory copy.
      if (versions.containsKey(package)) package = null;
    } else if (package != null) {
      final prior = versions[package];
      if (line.startsWith('versionName=')) {
        final name = line.substring('versionName='.length).trim();
        if (name.isNotEmpty && name != 'null') {
          versions[package] = (name: name, code: prior?.code);
        }
      } else if (code.firstMatch(line)?[1] case final String value) {
        versions[package] = (name: prior?.name, code: int.tryParse(value));
      }
    }
  }
  return versions;
}
