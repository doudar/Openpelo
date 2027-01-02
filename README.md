# OpenPelo

<img src="./images/Icon.png" alt="OpenPelo icon" width="150"/>

OpenPelo lets you install apps, manage files, and control your Android device
from a Windows, Mac, or Linux computer. It is designed primarily for Android-based
fitness equipment such as Peloton, Echelon, and NordicTrack, but it can work
with other Android tablets, phones, and TVs.

![OpenPelo home screen with a selected device, app catalog, ADB messages, and media controls](./images/screenshots/overview.png)

*Screenshots use sample devices, apps, and files.*

[Install](#install-a-release) · [Connect a device](#connect-a-device) ·
[Feature walkthrough](#feature-walkthrough) · [Troubleshooting](#troubleshooting) ·
[For contributors](#for-contributors)

## Features

| Feature | What you can do |
| --- | --- |
| Device connections | Connect over USB or WiFi, switch between devices, and reconnect automatically. |
| App installation | Choose from a catalog tailored to your device or install an APK (Android app file) from your computer. |
| Installed App Manager | Find, open, stop, reset, or uninstall apps, and save a list of what's installed. |
| File Manager | Browse device storage, transfer files, and organize files and folders. |
| [Remote screen and media](#show-an-android-phone-or-tablet-on-the-peloton) | View and control an Android device live from a computer or Peloton, save PNG screenshots, and record video-only MP4 files. |
| [Cycling streams](#stream-cycling-apps-to-your-peloton) | Run ROUVY, Zwift or MyWhoosh on your computer and launch each stream from its own Peloton icon. |
| Device tools | Choose a default launcher, rotate the screen, apply developer settings, and access Peloton-specific tools. |
| Ready to use | Includes the connection tools you need, with no separate ADB installation. |

## Install a release

Download the version for your device from the
[GitHub Releases](../../releases) page:

- Windows: `OpenPelo_Setup_Windows.exe`
- macOS: `OpenPelo-macOS.dmg`
- Linux: `OpenPelo-Linux.tar.gz`
- Android: `OpenPelo-Android.apk`

OpenPelo sets up its connection tools automatically the first time you open it.
Linux releases use the distribution's `libmpv` and `libepoxy` libraries.
On Ubuntu 24.04, install `libmpv2` and `libepoxy0` before launching OpenPelo.
Package names vary by distribution.

## Connect a device

### On the Peloton tablet

OpenPelo itself requires Android 7 (API 24) or later. For the first install,
connect the tablet to OpenPelo on your computer, choose **App stores**,
and click **Install** next to **OpenPelo**. You can also download
`OpenPelo-Android.apk` from [GitHub Releases](../../releases) and choose **Install local APK**.
Open OpenPelo from the tablet's app launcher and select **This device**.

Tap **Install**, **Update**, or **Reinstall** next to an app to queue it.
On Android 8 and later, Android may ask you to enable **Allow from this
source** for OpenPelo. Return to the app and confirm each installation.
On Android 7, use the tablet's **Unknown sources** setting if required.
Use **Refresh compatibility catalog** to check the configured sources again.
Android checks the signing key before applying an update. The catalog shows
the version available from its configured source, which may be a pinned build.

For OpenPelo itself, choose **Tools → Check For Updates**, then **Download
update** and **Install update** when a newer signed Android release is
available. The tablet handles installation locally after the initial setup.
If the update uses a different signing key, OpenPelo shows **View release**
instead. Android requires a fresh install in that case. Uninstalling OpenPelo
clears its local data, so save anything you need and make sure you have a
way to reinstall from another device first. OpenPelo never uninstalls itself.

### From an Android phone or tablet

Install the release APK or a development build from `flutter build apk --debug`.
Choose **Connected device** to manage another device from the host phone.

- **USB** — Enable USB debugging on the target. Connect a data cable with the
  phone acting as the USB host (use an OTG adapter if needed). Tap **Connect
  USB** in OpenPelo, grant the phone access to the USB device, and accept
  **Allow USB debugging** on the target.
- **Wi-Fi** — Join the same trusted network on both devices. On the Android
  11+ target, open **Wireless debugging → Pair device with pairing code**.
  On the phone, open **New Wi-Fi**, tap the target’s blue **Ready to pair**
  tile, enter the six-digit code and tap **Connect**. OpenPelo remembers
  its pairing key across app restarts.
- **USB to Wi-Fi** — For a target without a pairing-code option, connect USB
  first, then choose **New Wi-Fi → Pair using USB**. Keep the cable
  connected until OpenPelo confirms the Wi-Fi connection.

### USB

1. In Android Settings, find **Build number** under **About tablet** or
   **Device Preferences → About** and tap it seven times.
2. Open **Developer options** (sometimes under **System → Advanced**) and
   enable **USB debugging**.
3. Use a data cable that matches the tablet's port. Some Bike+ tablets use
   USB-C and some older Bikes use Micro-USB. A charge-only cable won't work.
4. Accept the device's **Allow USB debugging** prompt.
5. Launch OpenPelo and check **Connected device**. Click **Refresh Devices**
   if needed. If several devices are connected, choose your tablet under
   **Target device**. Follow connection progress in **ADB activity**.

Choose **Guided Setup** in the top bar, or under **Connected device** in a
narrow window, for the step-by-step visual setup wizard. Menu locations
depend on the model and firmware. If debugging is missing or no prompt appears,
open **USB Help** on a computer and note the tablet model and OS build before
troubleshooting. A firmware reset is not a routine connection step.

### WiFi

![Wireless Connection showing a green connected device and blue devices available to pair or connect](./images/screenshots/wireless-connection.png)

On **Android 10 or earlier** and on tablets without pairing codes, start
with [WiFi through USB](#set-up-wifi-through-usb). On newer devices with
a pairing code, follow these steps.

1. Connect the tablet and the device running OpenPelo to the same trusted
   network. Open **New Wi-Fi** in OpenPelo. It scans automatically and keeps
   the device list up to date.
2. On the tablet, open **Developer options → Wireless debugging**, turn it
   on and choose **Pair device with pairing code**. Leave the dialog open.
3. Choose the tablet’s blue **Ready to pair** tile in OpenPelo. Check that
   the IP address matches the tablet, enter the six-digit **Pairing Code**
   and select **Connect**. OpenPelo finds the ports automatically.
4. Select the green **Connected** tile to use that device on the home screen,
   or choose **Done** to return.

If the tile says **Paired**, leave **Wireless debugging** on. OpenPelo keeps
looking for the tablet while this screen is open. You can tap the tile to
retry without entering the code again.

For a previously paired device, select its blue **Available** tile to reconnect.
If the tile says **Unauthorized**, tap it for help. Unlock the device and approve
**Allow USB debugging?** only if you recognize the computer. This prompt can appear over
Wi-Fi. If it doesn't appear, check **Developer options → USB debugging** or
pair again through **Wireless debugging**. The tile turns green after ADB
confirms the connection.

If the tablet is missing, choose **Scan again**. **Setup guide** walks you
through the tablet settings.

If your network blocks discovery, choose **Enter manually**. On the tablet’s
main **Wireless debugging** screen, look for **IP address & port**. The IP
address comes before the colon and the **Connection Port** comes after it.
Use **5555** for the connection port if you set up Wi-Fi with **Pair using USB**.

For a new pairing, open **Pair device with pairing code**. The number after
the colon in that pop-up is the **Pairing Port**. Enter the six-digit
**Pairing Code** from the same pop-up. To pair now and connect later, leave
**Connection Port** blank and select **Pair only**. To reconnect, enter just
the IP address and connection port and leave both pairing fields blank.

### Set up WiFi through USB

With USB debugging authorized and both devices on the same trusted WiFi
network, open **New Wi-Fi → Pair using USB**. You don't need a pairing code.
Choose your device if prompted. Once **Wireless ADB Enabled** appears, you
can unplug the cable and continue over WiFi. If the tablet restarts, you
may have to repeat USB setup. See the [Android ADB instructions](https://developer.android.com/tools/adb#wireless)
and this [Bike+ setup example](https://github.com/jimbasilio/peloton-bike-plus-guide).

### Automatic WiFi connection

OpenPelo remembers the last verified connection address and port on desktop.
When you reopen the app, it looks for a new port at that address. If the
tablet stops advertising, OpenPelo can retry the saved port and check the
tablet’s identity. In **New Wi-Fi**, tap **Saved** to retry immediately.

If your tablet changes networks, open **New Wi-Fi** and select its
**Available** tile. To reconnect manually after USB setup, choose **Enter
manually**, use the current IP and port **5555**, and leave both pairing
fields blank.

## Feature walkthrough

### 1. Choose the device and follow activity

Check **Connected device** before starting an operation. OpenPelo selects
a single tablet automatically. With multiple devices, use **Target device**
to choose the USB or Wi-Fi connection you want. Peloton devices appear first.

**ADB activity** shows progress and details if something goes wrong. Scroll
back to read earlier messages and use the down arrow to toggle auto-scroll.
**Refresh Devices** checks the connection again and refreshes the compatible
app list.

Click **Export** beside **ADB activity** to save the currently retained activity
to a UTF-8 text file, including timestamps and message types. Choose the file
location in the save dialog. The activity buffer holds the most recent 300
entries. On desktop, the catalog and activity panels resize with the window;
the device sidebar scrolls independently when needed.

The device tile also reports total and available RAM, the highest hardware CPU
clock Android exposes, and total/used/available space on the `/data` filesystem
where apps and user data live. RAM is the memory available to the operating
system; `/data` capacity excludes other system partitions. Clock is a reported
maximum, not a live frequency. Missing readings show **Not reported**. Details
refresh about every 30 seconds while idle, or immediately using the tile's
refresh button, without rechecking the app catalog.

### 2. Install apps

1. Connect and select a device to populate **Compatible applications**. The
   device tile shows its Android version, API level, CPU information, RAM,
   maximum CPU clock, and storage usage.
2. Choose a **Category** and filter by **Status**. To see every installed app
   in the compatible catalog, choose **All apps** and **Installed**.
3. Click **Install** next to an app. You can queue other apps while it runs.
   Each app's buttons stay disabled until its turn finishes. **ADB activity**
   shows a progress bar and transfer speed per download. When a server omits
   the file size, the line shows bytes received until the download finishes.
4. To install an APK you already have, click **Install local APK** and choose
   the `.apk` file on your computer.

For installed apps, **Update** installs the catalog build. If OpenPelo can
compare versions, it shows **Reinstall** for the same build and disables the
install button when the device has a newer build. **Uninstall** asks for
confirmation before removing the app and its local data. System apps and
OpenPelo itself in **This device** mode have no uninstall button.

**Recommended** opens by default and includes Bike Studio, SmartSpin2k, Grupetto,
AfferFree, Google Text-to-Speech, OpenPelo, Aurora Store, Firefox,
Material Files, and Moonlight when compatible and available.
On a Peloton, **Install the basics** installs what **Guided Setup** would select
and skips apps you already have. Once nothing is missing, **You have the basics**
takes its place. In **This device** mode it leaves the launcher to you and doesn't
say when you have the basics. Peloton tablets have limited memory and storage, so add only
the others you will use. OpenPelo recommends the preferred
compatible build of each app or an available legacy build.
Other categories are Fitness, Launchers, App stores,
Browsers, Files, Media & streaming, and Accessibility.

**Guided Setup** preselects **Bike Studio** on compatible tablets with only
the stock launcher. If you already have a custom launcher, the wizard selects
**None / Keep current launcher**. It also preselects **Grupetto** if it isn't
installed. On the original Bike it adds **SmartSpin2k**, **OpenPelo** and
**MaterialFiles**. Other recommended apps are yours to add, because Peloton
tablets have limited memory and storage. To choose Lawnchair instead, expand
**Show all Launchers apps**. To open Bike Studio when you press Home,
choose **Set Bike Studio as Default Home Screen** in the final step.

[AfferFree](https://github.com/doudar/AfferFree) shares live
metrics from a Peloton Bike, Bike+ or Tread with compatible Android apps.
Open it once after installation so it can start on boot. Releases now use a
permanent signing key. If you installed an older build with a temporary key,
you'll need to uninstall it once first, which removes its local data.

Google Text-to-Speech uses Google-signed APKs from the Open GApps archive, pinned
to a 2022 ARM64 build (Android 6.0+) and a legacy v3.16.6 ARM build (Android 4.4+).
After installation, select Google in Android's text-to-speech settings and
download your preferred voice. These archived builds are not the latest Google
Play release.

The bundled catalog includes fitness utilities such as SmartSpin2k and Grupetto,
launchers such as Bike Studio and Lawnchair, app stores, browsers, file
managers, and streaming clients. Entries are not assigned to CPU categories.
OpenPelo reads
each APK's minimum Android API and native-library architectures, and lists only
verified files compatible with the selected device. APKs without native libraries
are architecture independent. A 32-bit APK is offered on a 64-bit device only
when Android reports support for its 32-bit ABI. Selecting another device updates
the list.

**Media & streaming** includes Netflix, Paramount+, NBC, PBS and Hulu. These
are [specific mobile releases](docs/streaming-sources.md) from Aptoide. OpenPelo
checks each download against its saved SHA-256 hash and installs any required
APK files together. Sign-in and playback can depend on your subscription,
region and device certification. Hulu playback works on a Bike+. Playback of
the others on Peloton is untested.

**HBO Max** and **Disney+** aren't in the catalog. OpenPelo's download source has
no HBO Max release for Peloton's Android version and doesn't carry Disney+.
Install them from **Aurora Store** instead. HBO Max 22.2.1.2 and Disney+ 26.23.1
both played on a Bike+. HBO Max video is black in **Remote Control** because the
app blocks screen capture, but it shows normally on the tablet.

**Netflix** installs over ADB automatically apply the same fixes as **Tools →
Enable/Disable Built-in Netflix** when OpenPelo finds the Peloton plugin on the
tablet. OpenPelo exempts Netflix from battery optimization, allows background
activity and foreground services, and disables the plugin. Other Peloton
overlays may disappear. Use **Restore Defaults** in the same tool to undo
these changes. If Netflix is already installed, you can run the tool directly.
Android’s **This device** installer lacks ADB permissions, so use the tool
from a connected computer or Android device in that case.

**Firefox** follows Mozilla's stable Android release for ARM64 and ARM32. The
catalog shows the first compatible build. Archived Firefox ESR 68.11 is a
fallback for older devices and no longer receives security fixes.
**HDHomeRun** needs a compatible network tuner. **SmartTube Stable** uses a
TV interface. You may need to tap once to focus a tile and again to open it.

Catalog checks use bounded HTTP byte ranges to read ZIP metadata and the manifest,
without downloading the full APK collection. Results are cached locally for 24
hours; an hourly check while OpenPelo is running refreshes expired entries and
retries failed sources. The catalog's refresh button checks immediately. Latest
release links are resolved again when their cached result expires. Missing files,
hosts that cannot serve bounded ranges, and unsupported APK formats are excluded
and explained in **ADB activity**. This is a compatibility check, not a guarantee
that a vendor's installation policy will permit the app.

OpenPelo checks the configured package ID against the manifest before listing
an app and again before installing it. It verifies the downloaded file against
a configured SHA-256 checksum or the selected GitHub release asset's digest
when available. Local APKs also go through compatibility checks.
The original signing identity is preserved; no APK is repackaged or re-signed.

If Android reports a **Signature Mismatch**, choose **Cancel** to keep your
data and check the original download source. Two different builds can share
one package ID and cannot be installed side by side for the same user.
**Uninstall & Reinstall** removes the existing app and its local data even
if installation fails. A copy of the APK does not contain that data.

### 3. Manage installed apps

![Installed App Manager showing search, system-app filter, export, and per-app actions](./images/screenshots/installed-app-manager.png)

Open **Tools → Installed App Manager** to inspect apps on the selected device.

- **Search apps** finds apps by name or Android package name. Enable **System
  apps** to include built-in apps, and use **Refresh** to reload the list.
  Apps from the OpenPelo catalog show their catalog name. Other names come from
  the Android package name.
- **Size** shows the space each app takes on the tablet. It leaves out the app's
  saved data, which Android doesn't share. Turn on **Largest first** to find
  what to remove. Apps that are part of the system image have no size.
- **Launch** starts an app and opens the remote screen view. **Force stop**
  stops the app; **App settings** opens its Android settings and the remote
  screen view so you can interact with them.
- **Clear data** erases the app's saved settings and local data after
  confirmation. **Uninstall** removes an app you installed; this action is
  disabled for built-in apps.
- **Export visible list** saves the apps shown in the list to a text file in
  your save folder.

### 4. Browse and transfer device files

![File Manager showing device folders, sortable columns, file actions, and download destination controls](./images/screenshots/file-manager.png)

Open **Tools → File Manager** to browse your device's shared storage, with
shortcuts to **sdcard**, **Download**, **DCIM**, and **Movies**.

1. Click a folder to open it, use **Up one level**, or enter a folder location in
   **Device path** and press Enter.
2. Click the **Name**, **Size**, or **Modified** column header to sort. Click
   the same header again to reverse the order.
3. Use **Upload here** to send local content to the current device folder:
   **Upload files** sends selected files, and **Upload folder** sends a whole
   folder, recreating its nested subfolders on the device. Existing device
   files are never overwritten. Use **New folder** to create a folder there.
4. Use a row's **Download** action to copy a file or folder to your computer.
   **More actions → Download to...** selects a destination for just that
   download. **Rename** and **Delete** operate on the device; deletion requires
   confirmation.

**Find large files** lists everything over 10 MB in shared storage, largest
first, with the folder each file is in. Use it when the tablet is low on space.
Screen recordings and old installers are common finds. Download anything you
want to keep before deleting it. Files under `Android` belong to installed apps,
so OpenPelo warns you before deleting one.

The bottom of the dialog shows the download destination. **Change** updates the
save folder, while **Ask each time** prompts for a destination for each download.
The transfer area displays progress and results, and a completed download can
be located with **Open containing folder**.

### 5. View, control, and capture the device screen

The home screen's **Media** section groups the save folder and capture
controls. On Android and supported desktop platforms, **Remote Control** opens
a live H.264 screen viewer using the bundled scrcpy server. OpenPelo does
not capture system audio or microphone audio.

| Control | Walkthrough |
| --- | --- |
| **Save folder** | Use **Change Location** to choose the computer folder used for media, file downloads, and app-list exports. **Open Folder** opens it in your file browser. |
| **Screenshot** | Save a PNG picture of the device display to the save folder. The filename includes the date and time. |
| **Remote Control** | Open the live remote-screen viewer. It defaults to 1280 pixels at 30 fps. Use Tutorial mode for 1920 pixels at 30 fps when the device and connection can sustain it. |
| **Record MP4 / Stop** (inside Remote Control) | Save the live H.264 stream as a video-only MP4 file in the save folder. Keep the device connected until recording stops. |
| **Export MP4** (Android) | After stopping the recording, choose where to save a copy of the last video before closing Remote Control. |
| **Record** (on the home screen) | Use the original Android screen-recording method without opening the viewer. Stop this recording before opening the live viewer. |

OpenPelo falls back to a screenshot-based preview when live viewing is not
available, including unsupported platforms or devices that reject the server.

For tutorials, open **Remote Control**, choose **Tutorial**, then **Record MP4**. The preset
caps the longest edge at 1920 pixels and the frame rate at 30 fps; actual output
depends on the device. Click, drag, scroll, and type inside the viewer to control
the Peloton, or use its Back, Home, and Recents buttons. Recordings contain the
device screen, without OpenPelo's controls. Add narration in your video editor.
Rotation or an encoder-format change ends the current recording and saves its
valid portion; start another recording after the screen settles. Closing the
viewer or the application's window finalizes the recording. A forced termination
or power loss can leave an unfinished `.partial` file.

#### Show an Android phone or tablet on the Peloton

[Install OpenPelo on the Peloton](#on-the-peloton-tablet) to stream directly
from an Android 11+ phone or tablet. You don't need a computer during the ride.

1. Connect both devices to the same trusted Wi-Fi network. On the **phone or
   tablet**, open **Developer options**, turn on [Wireless debugging](https://developer.android.com/tools/adb#connect-to-a-device-over-wi-fi)
   and tap **Pair device with pairing code**. Leave the code visible.
2. On the **Peloton**, open OpenPelo and tap **Mirror Android → New Wi-Fi**.
   Check that the IP address on the **Ready to pair** tile matches your phone.
   Tap the tile, enter the six-digit code and tap **Connect**.
3. When the tile turns green, tap **Done**. In **Mirror Android**, tap the
   device you want to control.

Tap and swipe on the live H.264 video to control your phone or tablet from
the Peloton. Tap the upper-right corner to show the controls and close
the viewer. Audio stays on the phone or tablet. If live video is unavailable,
OpenPelo falls back to a slower screenshot preview. Apps that block screen
capture may appear black.

**Wireless debugging grants broad access to your device.** Turn it off on
the phone or tablet after each ride.

For your next ride, turn **Wireless debugging** back on. Open **Mirror Android**,
tap **Reconnect** for the saved address or **Check saved devices** if shown,
then select your device. If its address has changed, use **New Wi-Fi**.

On Pelotons running Android 8+ with a launcher that supports [pinned shortcuts](https://developer.android.com/develop/ui/compose/system/shortcuts/creating-shortcuts),
tap **Add shortcut** in **Mirror Android** and confirm the request. The icon
opens the device chooser so you can pick which screen to mirror.

### 6. Configure the launcher and device tools

![OpenPelo Tools menu listing app and file managers, launcher, rotation, developer settings, Netflix, and updates](./images/screenshots/tools.png)

Open **Tools** in the upper-right corner for these additional controls:

- **Set Default Launcher:** install a launcher (home screen app) first, then
  open this tool to see available launchers. Click **Set Default** beside
  a launcher to make it your device's home screen.
- **Rotate Screen:** use **Rotate** to cycle the orientation in 90-degree steps,
  or enable **Auto-rotate** to follow how the device is held. Some apps have
  their own rotation settings.
- **Enable Developer Settings:** choose **Wireless Debugging** and/or **Stay
  Awake While Charging**, then click **Apply**. OpenPelo reports results for
  the requested settings. Connect your device before using this tool.
- **Enable/Disable Built-in Netflix** checks for Netflix and the Peloton
  plugin before applying changes. The plugin can show metrics over Netflix
  or close it after inactivity on some tablets. Disabling it can affect other
  Peloton overlays. **Restore Defaults** re-enables the plugin and resets the
  Netflix exceptions. A firmware update may also re-enable the plugin.
- **Uninstall Peloton Apps:** choose which Peloton apps to remove. This is an
  advanced option; removing built-in apps can affect normal Peloton features.
  Packages for bike data, input, sensors and location are not listed.
- **Restore Peloton:** turn built-in Peloton apps back on and return to the
  original Home screen. See [Restore Peloton](#restore-peloton).
- **Check For Updates** checks for a newer desktop release. Select **Download
  update** on the home screen. OpenPelo verifies the package, then lets you
  choose when to finish the update. On Windows, select **Open installer** and
  follow Setup. On macOS, select **Open disk image**, quit OpenPelo, and drag
  the app into Applications to replace it. On Linux, select **Open archive**,
  quit OpenPelo, and extract the full bundle into your OpenPelo folder before
  relaunching. **View release** opens the GitHub release when a verified
  package is unavailable for your platform.

### Restore Peloton

OpenPelo saves a snapshot the first time it connects to each Peloton: the
Home screen and which built-in Peloton packages are on, off or removed. It is
kept on your computer and is not replaced automatically.

Open **Tools → Restore Peloton** to compare the tablet with its snapshot.
Changes are selected for you. Packages that were already off are listed
separately and left unselected, since a tablet may have come that way. If you
changed the tablet before its first snapshot, choose those items yourself.
Click **Restore selected**, then restart the tablet.

Before you uninstall an app that replaced the Home screen or turned off
Peloton apps, use **Restore Peloton** first. Restoring does not remove other
apps, or bring back Peloton app data or updates. Packages missing from the
firmware can't be put back. Use **Replace snapshot** only when Peloton works
normally, such as after a firmware update.

### Stream cycling apps to your Peloton

Choose **Set up Game Streams** on the OpenPelo home screen on the computer
that will run the games. You can also use **Tools → Cycling streams**.
You can set up the apps and Sunshine before connecting the Peloton.
Connect the tablet to OpenPelo over USB or Wi-Fi for the pairing step.
Both devices need to be on the same local network for streaming, even when
you use USB for setup. Use a tablet launcher that shows sideloaded apps,
such as Lawnchair.

If you’ve already set up streams, connect the Peloton before opening
**Set up Game Streams**. OpenPelo lists the existing app drawer icons and
any matching Moonlight pins it can verify. Select **Done** to keep them
unchanged or **Edit games** to add games or repair links. OpenPelo can
still see app drawer icons when Sunshine is offline.

![Cycling streams setup showing download links, a detected Zwift launcher and the icons that will appear on the tablet](./images/screenshots/cycling-streams.png)

1. Follow the download links for [ROUVY](https://account.rouvy.com/get-started),
   [Zwift](https://www.zwift.com/download) or
   [MyWhoosh](https://mywhoosh.com/getting-started-mywhoosh-cycling-app/).
   Install each app on the **computer**, sign in, let updates finish and
   close the app. Use **Scan again** or **Browse** and check the apps you
   want. On Windows, choose `ZwiftLauncher.exe` for Zwift or scan after
   installing MyWhoosh from Microsoft Store.

   If the connected Peloton remembers this computer in Moonlight and all
   selected games match the entries in Sunshine’s default app list, OpenPelo
   goes straight to **Check Moonlight**. Confirm that the games still open
   in Moonlight. If the pairing has expired or a game is missing, choose
   **Set up Sunshine** to repair it. A new game or a changed launch path
   also requires the Sunshine step.

2. In **Set up Sunshine**, install [Sunshine](https://docs.lizardbyte.dev/projects/sunshine/latest/md_docs_2getting__started.html)
   with WinGet on Windows or Homebrew on macOS. On Linux, follow the linked
   distribution instructions and choose a working local executable for each
   game. On macOS, allow screen recording and restart Sunshine after logging
   out. You can also use an existing Sunshine installation on its default ports.

   Select **Open Sunshine** to create a login on the local web page.
   Sunshine uses a self-signed certificate at `https://localhost:47990`.
   Enter your Sunshine login in OpenPelo and choose **Configure Sunshine**.
   OpenPelo adds or updates entries with the suffix **(OpenPelo)**.
   It keeps the login in memory only during setup.

   ![Sunshine setup on Windows with installation, login and app configuration](./images/screenshots/sunshine.png)

3. In **Pair your Peloton**, select **Set up Moonlight**. OpenPelo installs
   Moonlight if needed and opens it on the selected tablet. Choose **Open Remote**
   to control the Peloton from your computer, or use the tablet directly.
   Select the computer in Moonlight. If it is missing, choose **Show IP
   addresses** in OpenPelo and use **+** in Moonlight.
   Only pair devices you trust. A paired client can see and control the desktop.

   Enter Moonlight's four-digit PIN below the remote view or in the setup
   window and choose **Send PIN**. Skip this if already paired. When Moonlight
   shows your selected games, close the remote viewer, check the confirmation
   box and choose **Create icons**.

OpenPelo checks for existing icons before writing to the Peloton. **Update
icons** changes the existing OpenPelo Streams icons in place. If Android
reports a pinned Moonlight shortcut for the same computer and game, OpenPelo
uses it by default. If all selected games are pinned, **Remove drawer icons**
removes the verified OpenPelo Streams helper and its old icons from the
tablet. Your Moonlight pins and pairing stay in place. Select **Also show
pinned games in the app drawer** to keep app drawer icons for those games.

Tap a game icon in the tablet's app drawer to launch that stream. You can
drag the icons onto your home screen. Keep the computer awake with Sunshine
running. You can disconnect ADB and close OpenPelo. Pair your trainer or
sensor with the game on the computer separately. To switch games, close the
current game and quit its session in Moonlight.

Run setup again to change the computer or replace the set of stream icons.
Leave the Sunshine names and cover art unchanged because they determine
which app Moonlight opens. To remove the icons, uninstall **OpenPelo Streams**
(`com.doudar.openpelo.streams`) from the tablet. You can remove the
**(OpenPelo)** entries and unpair the client in Sunshine separately.

### Device report

Open **Tools → Device report** to check storage, the Home launcher, installed
versions, installer names, Peloton's plugin and the Grupetto overlay service.
**Unavailable** means Android did not provide a usable answer. **Missing**
means the package was absent from the list for Android user 0. An installer
can be **Unknown** even when the app works.

![Device report preview with a sample tablet and app list](./images/screenshots/device-report.png)

Review the app list before choosing **Export text**. The report omits serial
numbers, network addresses, Bluetooth identifiers and raw ADB logs. Exporting
the separate ADB activity log can reveal those details.

### Connect an MCP client

On desktop, choose **Tools → MCP server → Start server**. In your AI Agent,
select **Streamable HTTP**, enter `http://127.0.0.1:4768/mcp` and leave
authentication off. Try asking for free storage and the Grupetto overlay
status on the selected tablet.

**Any app on this computer can connect while the server is running.**
Access defaults to read-only. Turn on **Allow control** only if you trust
local apps to view and control the tablet screen without asking each time.
OpenPelo remembers your access mode and starts the server when you reopen
the app. Choose **Stop server** to turn off automatic startup. See
[MCP setup and tool reference](docs/mcp.md) for upgrade instructions,
permissions and examples.

## Troubleshooting

| Symptom | What to check |
| --- | --- |
| No device or empty catalog | Enable USB debugging, use a data-capable cable, accept the device's authorization prompt, click **Refresh Devices**, and check **Connected device**. |
| Wi-Fi times out or ADB reports a protocol fault | Turn **Wi-Fi** off and back on in the Peloton’s network settings. Reopen **Wireless debugging** and, if pairing, get a fresh code. Choose **Scan again** in OpenPelo. |
| Wireless pairing fails | Keep the pairing dialog open, match the tablet’s IP address to the **Ready to pair** tile and enter the current six-digit code. |
| Scan finds nothing | Check that both devices are on the same network and **Wireless debugging** is on. Choose **Scan again** or **Enter manually**. |
| Wi-Fi connection fails on macOS | Allow OpenPelo under **System Settings → Privacy & Security → Local Network**, then retry. The permission covers device discovery, wireless connections, and remote viewing. |
| A remembered WiFi device stops reconnecting | Check the network and tablet IP. After a reboot, try **New Wi-Fi → Pair using USB** again or turn Wireless debugging back on if available. |
| An APK will not install | Check **ADB activity** for the reason. Make sure the app supports your device and Android version. If you see **Signature Mismatch**, read the reinstall prompt before continuing. |
| OpenPelo says the device blocked an APK because of its signing key | The tablet's firmware refused the app. See [Blocked installs on Android 7](#blocked-installs-on-android-7). |
| Grupetto finds HeartCast but shows no heart rate | Try connecting in Grupetto’s **Sensors** menu and enabling **Reconnect by name**. If you previously paired HeartCast in Android, an old pairing may interfere. See this [Bike+ troubleshooting example](https://github.com/jimbasilio/peloton-bike-plus-guide/blob/main/AGENT_PLAYBOOK.md#3-fixing-heartcast-iphone--apple-watch-ble-hr-not-connecting-to-grupetto) before changing pairings. |
| A file or setting cannot be accessed | Some system folders and settings are protected by Android. Check **ADB activity** for details. |
| Video is black in Remote Control or a recording, but menus show | Look at the tablet's own screen. Some streaming apps block screen capture while playing normally on the tablet. OpenPelo can't show or record that video. |
| Capture controls are missing from view | Scroll the home page to **Downloads & Media**, or enlarge the window. |

### Blocked installs on Android 7

Some Peloton tablets running Android 7 refuse apps whose signing key isn't
allowed. The device log shows `keys mismatch. install denied`. Trying the same
APK again or using another install method doesn't help, and other apps are
likely to be blocked too. OpenPelo can detect this refusal on Windows, macOS
and Linux, but can't bypass it. See
[issue #55](https://github.com/doudar/Openpelo/issues/55) for details.

Two riders [reported installing some apps](https://github.com/doudar/Openpelo/issues/22)
after a factory reset. We haven't confirmed this, and later Peloton updates may
have changed it.

> **Warning:** A factory reset erases the tablet, including apps you added.
> If installs are still blocked afterwards, you may not be able to put those
> apps back.

1. Factory reset the tablet.
2. Connect it over USB and approve the computer.
3. Connect to WiFi and install the first Peloton update.
4. Finish the setup wizard.
5. Install your apps with OpenPelo before the next Peloton update.

## For contributors

See [CONTRIBUTING.md](./CONTRIBUTING.md) for building from source, updating the
app catalog, and regenerating screenshots.

## Disclaimer

OpenPelo is independent and is not affiliated with, authorized by, endorsed
by, or otherwise connected to Peloton Interactive, Inc. Product and company
names are trademarks of their respective owners. Use this software at your own
risk.

## License

OpenPelo is available under the [MIT License](./LICENSE).
Third-party attribution and the pinned bundled-server checksum are in
[THIRD_PARTY_NOTICES.md](./THIRD_PARTY_NOTICES.md).
