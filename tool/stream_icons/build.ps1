# Rebuild the standalone launcher without Gradle, Flutter, or third-party libraries.
param(
    [Parameter(Mandatory)] [string] $Keystore,
    [string] $Sdk = $env:ANDROID_HOME
)
$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $true
if (!$env:STREAMS_STORE_PASSWORD) { throw 'Set STREAMS_STORE_PASSWORD first.' }
$keystorePath = (Resolve-Path -LiteralPath $Keystore).Path
$tools = Join-Path $Sdk 'build-tools/36.0.0'
$android = Join-Path $Sdk 'platforms/android-36/android.jar'
$root = (Resolve-Path "$PSScriptRoot/../..").Path
$build = New-Item -ItemType Directory -Force "$root/build/stream-icons"
$icons = New-Item -ItemType Directory -Force "$build/res/drawable-xxxhdpi"
$asset = "$root/assets/stream-icons.apk"
Push-Location $build
try {
    java "$PSScriptRoot/Icons.java" $icons
    & "$tools/aapt2" compile --dir res -o res.zip
    & "$tools/aapt2" link -I $android --manifest "$PSScriptRoot/AndroidManifest.xml" -o base.apk res.zip
    javac --release 8 -cp $android -d . "$PSScriptRoot/Configure.java" "$PSScriptRoot/Stream.java"
    $classes = Get-Item com/doudar/openpelo/streams/Configure.class, com/doudar/openpelo/streams/Stream.class
    java -cp "$tools/lib/d8.jar" com.android.tools.r8.D8 --lib $android --min-api 16 --output . $classes.FullName
    jar uf base.apk classes.dex
    & "$tools/zipalign" -f 4 base.apk aligned.apk
    java -jar "$tools/lib/apksigner.jar" sign --ks $keystorePath --ks-pass env:STREAMS_STORE_PASSWORD --v4-signing-enabled false --out signed.apk aligned.apk
    java -jar "$tools/lib/apksigner.jar" verify --verbose signed.apk
    Copy-Item -LiteralPath signed.apk -Destination $asset
    Copy-Item -Path "$icons/*.png" -Destination "$root/assets/stream-icons"
    Get-FileHash -LiteralPath $asset
} finally {
    Pop-Location
}
