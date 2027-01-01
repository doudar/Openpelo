/// Shown when device firmware blocks an APK without telling ADB.
const installRefusedMessage =
    "This device blocked the APK because its signing key isn't allowed. "
    "Trying the same APK again won't help. See Troubleshooting in the README.";

/// Prints the device's package manager log.
const installRefusalLogCommand =
    "logcat -d -v threadtime PackageManager:V '*:S'";

final _refusal = RegExp(
  r'^\d\d-\d\d \d\d:\d\d:\d\d\.\d{3}\s.*\sPackageManager\s*: '
  r'keys mismatch\. install denied$',
);

/// The refusals in [output] of [installRefusalLogCommand]. Each line has its
/// own timestamp, so comparing two reads shows which refusals are new.
Set<String> installRefusals(String output) => {
  for (final line in output.split('\n'))
    if (_refusal.hasMatch(line.trim())) line.trim(),
};
