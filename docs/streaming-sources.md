# Streaming app sources

OpenPelo uses the US phone and tablet releases below. The links in the first
column identify the apps on Google Play. The downloads come from Aptoide's
public APK mirror. [The catalog](../apps_config.json) pins each file by URL
and SHA-256. A catalog refresh checks those versions and does not upgrade
them to newer builds.

| App | Version | Minimum Android API | Publisher signing keys |
| --- | --- | ---: | --- |
| [Netflix](https://play.google.com/store/apps/details?id=com.netflix.mediaclient) | 9.96.1 build 16 74920 | 28 | [Netflix](https://www.netflix.com/.well-known/assetlinks.json) |
| [Paramount+](https://play.google.com/store/apps/details?id=com.cbs.app) | 16.8.0 | 24 | [Paramount+](https://www.paramountplus.com/.well-known/assetlinks.json) |
| [NBC](https://play.google.com/store/apps/details?id=com.nbcuni.nbc) | 9.30.1 | 24 | [NBC](https://www.nbc.com/.well-known/assetlinks.json) |
| [PBS](https://play.google.com/store/apps/details?id=com.pbs.video) | 5.23.1 | 23 | [PBS](https://www.pbs.org/.well-known/assetlinks.json) |
| [Hulu](https://play.google.com/store/apps/details?id=com.hulu.plus) | 6.36.0+19534463-google | 25 | [Hulu](https://www.hulu.com/.well-known/assetlinks.json) |

All five releases support ARM64 and 32-bit ARM. Hulu uses a single APK that
also supports x86 and x86-64. The others use a base APK, one native library
split selected for the tablet, and an mdpi resource split. Netflix and PBS
also include English resources. Android installs each app's files together.

## Verification on December 19, 2026

All 19 files passed Android SDK
[`apksigner verify --verbose --print-certs`](https://developer.android.com/tools/apksigner).
We compared the certificate fingerprints with the publisher records above and
checked signing key rotations with `apksigner lineage`. We also matched the
package, version code and split names across the files. Some newer builds
include configuration files that require API 32 even when the base supports
API 29. The versions above keep support for older tablets.

**PBS** has a [mirror signature warning](https://ws75.aptoide.com/api/7/app/get/app_id=75725782/aab=1).
The mirror reports a failed signature comparison. The reason is unknown.
Android verified all five files, including the signing history. Both the
original and rotated signing certificates match PBS's published fingerprints.

All five apps installed on a disposable Android 16 emulator with ARM64
support. Android's package manager reported the expected package IDs, version
codes and configuration splits. AfferFree 0.3.0 installed on the same emulator.
The checks did not launch the apps or use a physical Peloton.

**Hulu** was tested separately on a Bike+ on December 31, 2026, using the same
version and build from Aurora Store. Sign-in and video playback worked. Hulu
read its location from Android without Google Play services. On that tablet,
`com.onepeloton.location` supplies network location, so Hulu may report a
location error if that package has been removed. **Tools → Restore Peloton**
may put it back. Live TV and ESPN were not tested.

For an update, verify all files again before changing the pins. Run
`dart run tool/audit_catalog.dart` to check availability and manifest data.
OpenPelo checks hashes after downloading the selected files. Sign-in, regional
availability, device certification and protected playback require separate
testing. [Netflix describes its device requirements](https://help.netflix.com/en/node/57688).
