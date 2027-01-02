# Guided Peloton Setup Wizard — Requirements Specification

## 1. Overview & Goals

OpenPelo helps users install third-party Android applications onto spin bike tablets—primarily Peloton Bike and Peloton Bike+. Today, first-time users land directly on an ADB-centric dashboard and rely on external blog posts, videos, or a text-only `Setup guide` popup to prepare their bike and decide what to install.

The **Guided Setup Wizard** provides a friendly, visual, low-step onboarding flow that:
1. Gives first-time users the choice between a hand-held guided setup and jumping straight into the main OpenPelo screen.
2. Remains accessible at any time from the main screen for returning users.
3. Walks Peloton owners through enabling USB Debugging and connecting their tablet with live connection feedback, clear illustrations, screenshots, and short screen recordings.
4. Lets users review and customize recommended apps **category by category** on a single streamlined screen, driven from the same shared catalog metadata as the main screen's `Recommended` filter.
5. Installs selected apps with approachable progress feedback, then offers one-click ADB quick-setup actions (setting the default launcher, enabling Wi-Fi ADB) and tailored next-step instructions on the bike.

### Reference Guides
- **Blog Post:** https://smartspin2k.com/blog/peloton-zwift-erg-openpelo-grupetto
- **Video Walkthrough:** https://www.youtube.com/watch?v=Fc8EaQflems

---

## 2. Platform Scope, Entry & Re-Entry

### Platform Behavior
- **Desktop (Windows, macOS, Linux) & Android Host Mode (`Connected device`):** Full wizard enabled, including first-launch prompt and persistent re-entry buttons.
- **Android Local Mode (`This device` — running directly on the Peloton tablet):** Skip first-launch wizard auto-prompt (`provider.usingLocalDevice == true`), since OpenPelo has already been sideloaded onto the bike and local Android lacks host ADB privileges.

### First-Launch Experience
- Tracked in `SharedPreferences` (e.g., `has_seen_guided_wizard`).
- On first launch (when not in `This device` mode), OpenPelo opens a **full-screen Wizard view** starting at a clean **Welcome Choice** screen:
  - **Primary CTA:** `Start Guided Peloton Setup`
  - **Secondary CTA:** `Manage Bike Myself` (dismisses the wizard, records preference, and enters `HomeScreen`)
- Subsequent launches open directly to `HomeScreen`.

### Returning to the Wizard Anytime
- **Home Screen Entry Points:**
  1. Replace the existing text-only `Setup guide` button in `_DeviceRail` (`lib/screens/home_screen.dart`) with **`Guided Setup`**, opening the full-screen wizard. Show it only when the top bar is too narrow to spell out `Guided Setup`.
  2. Add a **`Guided Setup`** action button in the `HomeScreen` `AppBar` (alongside `Tools`) so it remains one click away regardless of scroll position.
- **Smart Re-Entry Routing:**
  - Opening the wizard manually from `HomeScreen` skips the first-launch Welcome Choice splash.
  - If an authorized device is **already connected** (`provider.selectedDevice != null`), open directly to **Step 3: Choose Your Apps** (or display a one-click jump banner) while keeping Steps 1 and 2 clickable in the top stepper header so the user can review Developer Mode / USB instructions whenever needed.
  - If **no device is connected**, open at **Step 1: Enable USB Debugging**.
  - An **`Exit to Main Screen`** button is always visible in the wizard top bar.

---

## 3. End-to-End Wizard Flow (Step Minimized)

Excluding the one-time Welcome Choice splash, the wizard consists of **4 core steps** shown in a top progress stepper:

```
[1. Enable USB Debugging] ──▶ [2. Connect Peloton] ──▶ [3. Choose Your Apps] ──▶ [4. Install & Quick Setup]
```

### Step 1: Enable USB Debugging on Your Peloton
Visual hand-holding for unlocking Developer Options from the Peloton interface:
1. **Open Android Device Settings:** From the Peloton screen, tap the top-right **Settings / three-dots (`⋮`)** menu and choose **Device Settings**.
2. **Unlock Developer Options:** Open **About tablet** (or **Device Preferences → About**) and tap **Build number** 7 times until *"You are now a developer"* appears.
3. **Turn On USB Debugging:** Go back to **Device Settings → Developer options** (or **System → Developer options**) and toggle **USB debugging** ON.

**Step 1 UX Details:**
- Displays short auto-looping screen-recording clips / annotated screenshots alongside concise numbered steps.
- Includes a subtle link to open the full YouTube tutorial video (`https://www.youtube.com/watch?v=Fc8EaQflems`) in the system browser.
- If OpenPelo detects an already-authorized Peloton in the background while on Step 1, surfaces a green *"Peloton detected — Skip to Choose Apps"* callout.

---

### Step 2: Plug In & Authorize Connection
Guides physical cabling and tablet authorization with real-time hardware/ADB feedback:
1. **Physical Port & Data Cable Callout:**
   - Custom vector-to-WebP illustration comparing:
     - **Peloton Bike:** Micro-USB data port on the tablet.
     - **Peloton Bike+:** USB-C data port on the back of the touchscreen (explicitly distinguished from the USB-C power port).
   - Prominent warning: **Use a data-transfer USB cable**—charge-only cables provide power without data and fail silently.
2. **Authorize on Tablet:**
   - Visual screenshot of Android's **"Allow USB debugging?"** prompt (*check "Always allow from this computer" → tap Allow*).
3. **Embedded Live Connection Checklist:**
   - Reuses `UsbDiagnosticsService` (`lib/services/usb_diagnostics.dart`) + `AppProvider` device polling to turn three indicators green automatically:
     1. `USB device detected`
     2. `ADB available`
     3. `Authorized & connected`
   - If multiple Android devices are connected, auto-selects the Peloton (`device.isPeloton`) with a compact target-device dropdown override; non-Peloton Android fitness tablets remain selectable and unblocked.
4. **Escape Hatches & Troubleshooting:**
   - **"Connect via Wi-Fi ADB instead"** link opening `WirelessConnectScreen` for users pairing wirelessly without USB.
   - Collapsible **"Having trouble connecting?"** drawer exposing the full diagnostic guidance from `UsbHelpDialog` and the `Export ADB activity` button.
5. **Gating:**
   - Active device connection is required to advance to Step 3 so `CatalogService` can probe APK manifests against the connected tablet's exact `apiLevel` and `installAbis` (e.g., 32-bit Gen 1 vs 64-bit ARM64) and query already-installed packages. Catalog probing begins immediately upon connection.

---

### Step 3: Choose Your Apps (Single Stacked Category Builder)
Presents all 7 categories in **setup-priority order** on a single scrollable screen with a sticky summary bar—avoiding 7 separate wizard pages while keeping choices clearly organized by purpose.

#### Single Shared Source of Truth for Recommendations
Both the main screen's `Recommended` filter (`lib/services/app_categories.dart`) and the wizard read dynamically from `apps_config.json` `recommendation_id` / `recommendation_priority` metadata so only one recommendation list is maintained.

`apps_config.json` and `recommendedAppIds` will be updated to this unified list:

| Priority Order | Catalog Category (`apps_config.json`) | Recommended App(s) (`recommendation_id`) | Plain-English Wizard Framing & "Show all" Behavior |
| :--- | :--- | :--- | :--- |
| **1** | `Launchers` | **Bike Studio** (`bike-studio`) | Landscape home screen for Peloton bikes. *"Show all Launchers apps" reveals compatible Lawnchair builds, Kvaesitso and KISS.* |
| **2** | `Fitness` | **SmartSpin2k** (`smartspin2k`), **Grupetto** (`grupetto`), **AfferFree** (`afferfree`) | SmartSpin2k companion config/ERG app, Grupetto BLE FTMS metrics/overlay, and AfferFree metrics service. *"Show all Fitness apps" reveals OpenRide, Gregario, and QZ builds.* |
| **3** | `Accessibility` | **Google Text-to-Speech** (`google-tts` — auto-picks ARM64 vs Legacy ARM) | Recommended optional speech engine enabling spoken voice coaching in the SmartSpin2k companion app. |
| **4** | `App stores` | **OpenPelo** (`openpelo` — *new ID*), **Aurora Store** (`aurora-store`) | On-device app stores to update or install apps directly from the tablet later. *"Show all App stores" reveals F-Droid and Obtainium.* |
| **5** | `Browsers` | **Firefox** (`firefox` — *new ID*, auto-picks ARM64 / ARM32 / ESR) | Full web browser for the tablet. *"Show all Browsers" reveals Firefox Focus, Fulguris, and EinkBro.* |
| **6** | `Files` | **MaterialFiles** (`material-files`) | Clean open-source Android file manager. *"Show all Files apps" reveals Simple File Manager and Amaze.* |
| **7** | `Media & streaming` | **Moonlight Streaming** (`moonlight`) | Stream Zwift/desktop from a PC/Mac via Sunshine; *"Show all Media & streaming apps" reveals Netflix, Plex, Jellyfin, SmartTube, LibreTube, NewPipe, Steam Link, Hulu, Paramount+, PBS, NBC, etc.* |

#### Selection Mechanics & Safety Rules
- **Pre-selection (Basics only):** Peloton tablets are short on memory and storage, so only **Grupetto** and **Bike Studio** start pre-selected, when compatible and **not yet installed**. The original Bike (an RB1V tablet, or `peloton_platform` is `v1`) also gets **SmartSpin2k**, **OpenPelo** and **MaterialFiles**. The other recommended apps are badged `Recommended` and left for the user to add.
- **"Show all [Category] apps (N)" Expander:** Each category card initially shows only its recommended app(s) (plus any non-recommended app the user checks) with an inline toggle to expand the full compatible catalog for that category.
- **Single-select launchers** — Preselect **Bike Studio** when compatible and available. Start with *"None / Keep current launcher"* when a custom launcher is already installed or Bike Studio is unavailable. Choosing **Lawnchair** or another alternative replaces the current selection.
- **Additive-Only for Installed Apps:**
  - Apps already installed and up to date display an **`Installed`** badge and are excluded from the install queue.
  - Unchecking an app **never** uninstalls an existing app from the tablet.
  - Installed apps with a newer catalog build display an **`Update available`** badge with an optional checkbox (unchecked by default unless selected by the user).
- **Sticky Summary Bar:** Displays selected app count, quick summary chips, and the primary button **`Install Selected Apps (N)`** (or **`Skip to Quick Setup`** if 0 apps are selected, e.g., for returning users who already installed their apps).

---

### Step 4: Install & Quick-Setup (Finish)

#### Phase 4A: Guided Batch Installation
- Runs selected installs sequentially through `AppProvider`'s verified download/checksum/split-APK pipeline (preserving automatic behaviors like Netflix's built-in Peloton overlay/background fix).
- Shows a friendly **per-app progress list**:
  - `Waiting` → `Downloading (X%)` → `Installing on Peloton…` → `Installed` (or `Failed` with an inline `Retry` button).
  - Reuses OpenPelo's existing signature-mismatch confirmation dialog (`INSTALL_FAILED_UPDATE_INCOMPATIBLE`) if a package signing conflict occurs, continuing remaining queued apps without aborting the batch.
  - Raw ADB log output stays collapsed behind an optional *"Show technical details"* expander.

#### Phase 4B: Post-Install Device Quick-Setup & Next Steps
Once installation completes (or immediately if 0 installs were queued), presents three concise finish cards:

1. **Set Default Home Screen (One-Click ADB Action):**
   - Show the launcher just installed first. Otherwise, offer Bike Studio first when it is among the installed launchers detected by `provider.getInstalledLaunchers()`.
   - Change the default only when the user clicks **`Set [Launcher] as Default Home Screen`**. Call `provider.setDefaultLauncher(component)`, verify the result and explain how to restore Peloton Home from `Tools → Set Default Launcher`.

2. **Enable Wireless Connection (Optional One-Click Action):**
   - Offers **`Enable Wi-Fi ADB over USB`** (using `enableDeveloperSettings` / `Pair using USB` via `WirelessConnectionManager`) so the user can unplug their USB data cable and reconnect wirelessly in future OpenPelo sessions.

3. **Tailored "Next Steps on Your Peloton" Checklist:**
   - Dynamically renders concise on-bike follow-ups **only** for apps installed during the session or present on the bike:
     - In **Bike Studio**, tap **Bike Status** to check setup and **Updates** to check for new app versions.
     - In **Lawnchair**, open `Settings → Behavior` and enable screen rotation so the home screen displays in landscape.
     - **Grupetto & SmartSpin2k:** Open Grupetto (`Device Settings → Apps → Grupetto` or from your new launcher) and enable **Bluetooth FTMS (BLE TX)**; in the SmartSpin2k Companion app go to `Settings → Bluetooth → Saved Power Meter` to scan and save `Grupetto FTMS`, then pair SmartSpin2k in Zwift.
     - **Google Text-to-Speech:** Open Android `Settings → Accessibility / Text-to-speech output`, select **Google Text-to-speech Engine**, and download a voice for SmartSpin2k voice coaching.
     - **AfferFree:** Open AfferFree once on the tablet so it registers automatic startup on boot.
   - Direct external links to:
     - **Full Setup Blog Guide:** `https://smartspin2k.com/blog/peloton-zwift-erg-openpelo-grupetto`
     - **Video Tutorial:** `https://www.youtube.com/watch?v=Fc8EaQflems`
   - Primary completion button: **`Done — Go to OpenPelo`** (returns to `HomeScreen`).

---

## 4. Visual & Media Asset Strategy

- **Offline Bundling & Size Budget:**
  - All wizard visual assets are bundled locally under `assets/wizard/` so Steps 1–2 work reliably offline and render instantaneously.
  - Total bundled wizard asset budget: **< 8 MB**.
- **Cross-Platform Asset Formats (Windows Flutter Safe):**
  - **No runtime SVG rendering:** Because SVG packages on Windows Flutter have rendering fragility, all vector diagrams and hardware illustrations will be authored cleanly as SVG sources (kept in `docs/` or `tool/` for maintainability) and exported to high-DPI **static `.webp`** assets rendered via Flutter's native `Image.asset`.
  - **Screenshots & Screen Recordings:**
    - Static tablet screenshots packaged as compressed **`.webp`**.
    - Short UI walkthrough clips (e.g., opening `Device Settings`, tapping `Build number` 7 times, toggling `USB debugging`) packaged as short, muted, auto-looping **animated `.webp`** (rendered natively by Flutter's `Image.asset` across Windows, macOS, Linux, and Android without native video surface initialization glitches), with optional `media_kit` MP4 fallback only if needed.
- **Asset Sourcing:**
  - **Real Peloton Captures:** Sourced directly from the connected Peloton tablet via OpenPelo's Remote Control / screen capture tools and/or approved clips from maintainer Anthony's tutorial video (`https://www.youtube.com/watch?v=Fc8EaQflems`).
  - **Custom Hardware Diagrams:** Custom vector-to-WebP illustrations for:
    1. Welcome onboarding hero graphic.
    2. Peloton Bike (Micro-USB) vs Peloton Bike+ (back-of-screen USB-C data port vs power port) + data-transfer cable check.

---

## 5. Acceptance Criteria Checklist

- [ ] First launch on Desktop / Android Host mode displays the full-screen Welcome Choice (`Start Guided Peloton Setup` vs `Manage Bike Myself`); Android `This device` mode skips auto-launch.
- [ ] Subsequent launches open directly to `HomeScreen`, with `Guided Setup` accessible anytime from the `AppBar`, or from `_DeviceRail` when the top bar shows only its icon (replacing the old text-only `Setup guide` popup).
- [ ] Re-opening `Guided Setup` when a device is already connected jumps directly to Step 3 (`Choose Your Apps`) while allowing navigation back to Steps 1–2 via the top stepper.
- [ ] Steps 1 & 2 display bundled WebP diagrams, Peloton screenshots, and looping UI clips, plus live 3-stage `UsbDiagnosticsService` connection checks, Wi-Fi ADB fallback, and a troubleshooting drawer.
- [ ] `apps_config.json` and `lib/services/app_categories.dart` share one recommendation list (`bike-studio`, `smartspin2k`, `grupetto`, `afferfree`, `google-tts`, `openpelo`, `aurora-store`, `firefox`, `material-files`, `moonlight`). Both Lawnchair builds remain optional under *"Show all Launchers apps"* when compatible.
- [ ] Step 3 displays all 7 categories in setup-priority order on one screen, pre-selects only the missing basics for that Peloton, enforces single-select in `Launchers`, badges already-installed apps without ever uninstalling on uncheck, and provides a sticky install summary bar.
- [ ] Step 4 shows clean per-app download/install progress and concludes with one-click `Set Default Launcher`, one-click `Enable Wi-Fi ADB`, and a dynamically filtered *"Next Steps on Your Peloton"* checklist with blog and video links.
