/// Shown when device firmware blocks an APK without telling ADB.
const installRefusedMessage =
    "This device blocked the APK because its signing key isn't allowed.";

/// Prints the device clock, then its package manager log.
const installRefusalLogCommand =
    "date '+%Y-%m-%d %H:%M:%S'; "
    "logcat -d -v threadtime PackageManager:V '*:S'";

final _refusal = RegExp(
  r'^(\d\d-\d\d \d\d:\d\d:\d\d\.\d{3})\s.*\sPackageManager\s*: '
  r'keys mismatch\. install denied\s*$',
);

/// Whether [output] of [installRefusalLogCommand] has a refusal from the last
/// [elapsed]. Uses the device clock because it can differ from the host's.
bool hasInstallRefusal(String output, Duration elapsed) {
  final lines = output.split('\n');
  final now = DateTime.tryParse(lines.first.trim());
  if (now == null) return false;
  final started = now.subtract(elapsed);
  return lines.skip(1).any((line) {
    final stamp = _refusal.firstMatch(line)?.group(1);
    if (stamp == null) return false;
    // Log lines have no year, so an install can span New Year.
    return {started.year, now.year}.any((year) {
      final time = DateTime.parse('$year-$stamp');
      return !time.isBefore(started) &&
          time.isBefore(now.add(const Duration(minutes: 1)));
    });
  });
}
