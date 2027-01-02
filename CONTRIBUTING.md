# Contributing to OpenPelo

This guide covers building OpenPelo, updating its app catalog, and refreshing
the documentation screenshots. For installation and everyday use, see the
[README](./README.md).

## Build from source

### Requirements

- Flutter 3.44.4 or newer
- Dart 3.10 or newer
- Platform prerequisites from Flutter's desktop setup guide
- Inno Setup 6 when creating the Windows installer

```powershell
flutter pub get
flutter analyze
flutter test
flutter run -d windows
```

Use `-d macos` or `-d linux` on those platforms. Release bundles are created
with:

```powershell
flutter build windows --release
flutter build macos --release
flutter build linux --release
```

See [DISTRIBUTION.md](./DISTRIBUTION.md) for packaging details.

### Refresh the README screenshots

The [screenshot script](./tool/capture_readme_screenshots_test.dart) renders the
production screens and dialogs with sample data. It does not initialize ADB or
connect to a device. From the repository root, run:

```powershell
flutter test tool/capture_readme_screenshots_test.dart
```

It writes PNGs to [`images/screenshots`](./images/screenshots). The script
uses Windows Segoe UI by default; on another platform, set
`OPENPELO_SCREENSHOT_FONT` to the absolute path of a local TrueType font.
Review the generated images before committing them with UI changes.

## Cycling stream icons

The desktop app bundles [a small Android launcher](./tool/stream_icons)
as `assets/stream-icons.apk`. It requires no Android permissions. A receiver
protected by `android.permission.DUMP` accepts the computer UUID and numeric
game IDs from the ADB shell. Enabled aliases launch Moonlight's
[`ShortcutTrampoline`](https://github.com/moonlight-stream/moonlight-android/blob/v12.2/app/src/main/java/com/limelight/ShortcutTrampoline.java)
with string extras. Keep the game names and **(OpenPelo)** suffix consistent
between Dart and Java. The IDs follow
[Sunshine's app ID calculation](https://github.com/SunshineStream/Sunshine/blob/v2026.914.233613/src/process.cpp#L582-L608)
for unique names with default artwork.

Normal Flutter builds use the bundled APK. To regenerate it and the matching
PNG previews, use PowerShell 7.4+, a JDK 21 on PATH, Android SDK platform 36
and build-tools 36.0.0. Set `ANDROID_HOME` and `STREAMS_STORE_PASSWORD` in
your environment and supply a single-key keystore with matching key and
store passwords. Keep signing material out of version control.

```powershell
./tool/stream_icons/build.ps1 -Keystore /path/to/streams.jks
```

Update `MoonlightShortcuts.helperSha256` in `lib/services/moonlight_shortcuts.dart`
with the lowercase hash printed by the build. Run `flutter test test/stream_icons_test.dart
test/cycling_streams_dialog_test.dart` to check the bundled asset and setup flow.

The initial bundled helper has a one-time signing key. Reconfiguring the same
APK works in place. When changing signers, remove only the previous helper
from the tablet before installing the new build, then recreate the icons.
Retain the same signing key for subsequent releases. Test all three icons and
a subset on an Android launcher. Verify a paired host starts the requested
game and that quitting a stream allows another game to start.

## Application catalog

Applications are defined in `apps_config.json`:

```json
{
  "apps": {
    "Example App": {
      "url": "https://github.com/example/app/releases/latest",
      "asset_name": "example-arm64.apk",
      "asset_pattern": "example-*-arm64.apk",
      "package_id": "com.example.app",
      "sha256": "optional-lowercase-sha256",
      "description": "Description shown in OpenPelo"
    }
  }
}
```

- `url` must use HTTPS. GitHub latest-release URLs and API URLs are resolved
  to release assets automatically.
- `asset_name` is the preferred APK filename.
- `asset_pattern` is an optional glob used when release filenames contain a
  changing version. Use `{version}` to match a numeric version such as
  `0.29.3` when a release also contains suffixed APK variants. Ambiguous
  matches are rejected.
- `package_id` is the expected Android application ID. When supplied, it
  must match the APK manifest in both the catalog probe and the downloaded
  file. Forks can share an ID, so also check the publisher and release channel.
- `sha256` pins an immutable APK and takes precedence over the digest of a
  GitHub release asset. The resolver caches the selected asset URL and digest
  together. A malformed published digest fails the lookup when no pin exists.
- `needs` finishes the label "Needs ...", such as `a computer too` for an app
  that streams from one. Leave it out when the app runs on the tablet alone.
  Fitness and streaming apps without it say "No computer needed".
- `works_on` lists the equipment an app works on, such as `["Bike+", "original
  Bike"]`. Put equipment it is meant for, but nobody has confirmed, in
  `unconfirmed_on`. Go by the app maker's own notes or a real test.
- `variant_group` keeps only the first compatible, verified entry in each
  group, in catalog order. Use it for interchangeable builds such as Firefox
  ARM64, ARM32 and ESR. A shared package ID alone does not group apps.
- Firefox Android archive URLs under `/pub/fenix/releases/` and Focus URLs
  under `/pub/focus/releases/` can use `{version}` for the stable version from
  Mozilla's mobile release feed.
- Minimum Android API, native ABIs, package ID, and version are read from the
  resolved APK. Static `abi` fields are not used. A successful probe establishes
  metadata compatibility, not working playback or hardware compatibility.
- For [split packages](docs/streaming-sources.md), keep the base APK in
  `url` and key each entry in `splits` by its manifest name, such as
  `config.arm64_v8a`. Give every file its own HTTPS `url` and `sha256`.
  Verify the signing certificates and package version of the entire set before
  updating. OpenPelo chooses one compatible native split and includes all shared
  resources. Only catalog entries support split installs.

Audit sources without connecting a device or installing APKs:

```powershell
dart run tool/audit_catalog.dart
```

The command uses the production release asset selector and bounded APK probe,
prints one JSON record per app, and exits nonzero if any source is unverified.
An optional argument selects another catalog JSON file. GitHub metadata is
cached within the run; on Windows it uses curl and the Windows certificate store.
An unverified result is not necessarily a broken URL: inspect redirects and
HTTP status to distinguish unavailable assets, access restrictions, timeouts,
and servers without byte-range support. Do not bypass authentication or bot
challenges. See the [2026-10-26 audit](docs/catalog-source-audit-2026-10-26.md)
for the current source choices and limitations.

## Automated builds

GitHub Actions formats, analyzes, and tests the project before building
Windows, macOS, Linux, and Android artifacts. Pull requests receive validation builds;
the macOS app is ad-hoc signed to exercise packaging without release secrets.
Trusted pushes to `main` use Developer ID signing and notarize the macOS DMG,
bump the patch version, tag it, and publish a GitHub release.

The Windows installer version is injected from `version.json` by the workflow.
Android CI uses the runner's debug key until the release keystore is configured.
See the [mobile signing guide](./DISTRIBUTION.md#mobile-signing) for the GitHub
secrets and local signing configuration.

### macOS permissions and release verification

`macos/Runner/Info.plist` declares local-network use and the ADB Bonjour service
types. On macOS 15 and newer, users may need to allow OpenPelo in **Privacy &
Security → Local Network**. The viewer receives the Peloton's video over ADB;
it does not capture the Mac desktop or require Mac Screen Recording permission.

The Mac build resolves the native CocoaPods dependencies and retains the
resulting `Podfile.lock` as the `macOS-resolved-dependencies` CI artifact. Update
the checked-in lockfile from a successful Mac build when dependencies change.
Do not synthesize its checksums on another platform.

`tool/sign_macos.py` checks the built app's network declarations, viewer
frameworks, scrcpy server and license, then signs native code from the inside
out. It applies `Release.entitlements` to the outer app and verifies the finished
signature and embedded entitlements. Run it after the release build:

```sh
python3 tool/sign_macos.py build/macos/Build/Products/Release/openpelo.app \
  --identity 'Developer ID Application: YOUR SIGNING IDENTITY'
```

Use `--identity -` for an ad-hoc local build. Such a build is not a notarized
distribution build. Portable signing-plan tests run with
`python3 -m unittest discover -s tool/tests -p 'test_*.py'`.

Before releasing viewer changes, test the signed/notarized application from
Finder on a Mac with a Peloton attached. A terminal launch can have different
local-network permission behavior. Confirm catalog refresh, USB and Wi-Fi ADB,
the local-network prompt and recovery after denying permission, embedded video
and controls, and recording to the selected folder. Close the viewer while
recording and verify the saved MP4 plays. Cover Intel and Apple Silicon when
available. CI signature checks do not establish these hardware results.

## Download validation

For [MCP tools](docs/mcp.md), reuse the app provider and register typed inputs
in `lib/mcp`. Keep destructive operations behind desktop confirmation and
recheck the target after asynchronous lookups. Add local MCP client tests in
`test/mcp_server_test.dart`. They use loopback and a simulated tablet.

Review catalog changes carefully. Downloads must use HTTPS and are checked for
APK/ZIP structure. Immutable downloads can also be pinned with SHA-256.
Android performs its normal package-signing checks during installation.
