# SupportBridge — Client rebranding (Phase 2)

This folder turns the RustDesk client into **SupportBridge**, a TechSlide-branded app
for Windows and Android. Our server and key are built in, and the server settings
are locked.

| | Value |
|---|---|
| Upstream | [rustdesk/rustdesk](https://github.com/rustdesk/rustdesk) tag **1.5.5** (tested) |
| App name | `SupportBridge` |
| Android application ID | `com.techslideits.bridge` |
| ID + relay server | `bridge.techslideits.com` (ports 21116/21117) |
| Server key | `RS_PUB_KEY`. Supplied at build time, never committed here |
| Icon | Concept "BC": navy `#14213D`, amber `#FCA311` |

```
client/
├── rebrand.py                  # applies every edit to a fresh RustDesk checkout
└── branding/
    ├── icon.svg                # master icon (edit this to change the logo)
    ├── icon-round.svg          # Android round launcher variant
    ├── icon-foreground.svg     # Android adaptive-icon foreground (safe zone)
    ├── icon-mono.svg           # Android notification silhouette
    ├── generate-icons.sh       # SVG → every PNG/ICO size RustDesk needs
    ├── render.cjs              # (helper for generate-icons.sh)
    └── overlay/                # generated icons, laid out like the RustDesk tree
```

---

## 1. Approach: fork for building, script for branding

The branding lives **here, as a script**. It is not kept as hand-made commits in a
RustDesk fork, for two reasons:

1. **The server/key file is in a submodule.** `RENDEZVOUS_SERVERS` and `RS_PUB_KEY`
   live in `libs/hbb_common/src/config.rs`, which is part of the
   `rustdesk/hbb_common` submodule. A commit in a fork of `rustdesk/rustdesk` can't
   carry that change unless you fork and maintain `hbb_common` as well.
2. **Upgrades are easy.** To move to a new RustDesk release, check out the new tag
   and run `rebrand.py` again. Each edit must match exactly once, so if upstream
   moves a line, the script stops and names the file. You won't silently ship a
   half-branded build.

The **fork** is still needed. RustDesk's own GitHub Actions workflow
(`.github/workflows/flutter-build.yml`) is by far the most reliable way to build the
Windows and Android apps. Phase 3 adds a step to that workflow in our fork that runs
`rebrand.py` right after checkout.

### Create the fork (one-time, in the GitHub UI)

1. Open <https://github.com/rustdesk/rustdesk> → **Fork**.
2. Owner: **TechSlideITS**. Name: `rustdesk` (or `supportbridge-client`). Untick
   "Copy the main branch only" so the release tags come across.
3. In the fork: **Settings → Secrets and variables → Actions → New repository
   secret** → `RS_PUB_KEY` = the public key from the hbbs log (`Key: …`).
   The public key isn't really secret, since it ends up inside every app, but this
   keeps it out of the repo history.

> **Licence: please read.** RustDesk is **AGPL-3.0**. Giving SupportBridge builds
> to clients is distribution. You must offer those users the corresponding source
> code: the RustDesk version plus our changes, which means this `client/` folder.
> The simplest way to comply is to make the fork **public** and link to it
> (and to this folder) from the download page in Phase 3. A public fork also gets
> free GitHub Actions minutes. Keep the existing copyright notices; `rebrand.py`
> leaves `LegalCopyright` untouched on purpose.

---

## 2. What gets changed, file by file

All paths are relative to the RustDesk checkout. "Script" means `rebrand.py` does
it.

### Server, key and locked settings

| File | Change |
|---|---|
| `libs/hbb_common/src/config.rs` | `RENDEZVOUS_SERVERS` → `["bridge.techslideits.com"]` |
| `libs/hbb_common/src/config.rs` | `RS_PUB_KEY` → our server's public key |
| `libs/hbb_common/src/config.rs` | `APP_NAME` → `"SupportBridge"` |
| `libs/hbb_common/src/config.rs` | `BUILTIN_SETTINGS` defaults to `hide-server-settings`, `hide-network-settings`, `hide-proxy-settings`, `hide-websocket-settings` = `Y` |
| `src/common.rs` | API fallback `https://admin.rustdesk.com` → `http://bridge.techslideits.com:21114` |

How this works at run time:
- With no server configured by the user, the client uses `RENDEZVOUS_SERVERS[0]` as
  its ID server and `RS_PUB_KEY` as its key. The relay address comes from hbbs
  itself, from the `-r bridge.techslideits.com:21117` set in Phase 1. So a fresh
  install connects with **zero setup**.
- The `hide-*` built-in options are read by both the desktop
  (`flutter/lib/desktop/pages/desktop_setting_page.dart`) and mobile
  (`flutter/lib/mobile/pages/settings_page.dart`) settings pages. They hide the
  ID/Relay server, proxy and network sections, so a client can't point the app at
  another server.
- The API change means the app never contacts RustDesk's account servers. Our OSS
  server has no API on 21114, so account and address-book features simply stay
  unavailable. We don't need them for attended support.

### App name and in-app text

| File | Change |
|---|---|
| `libs/hbb_common/src/config.rs` | `APP_NAME` (above). This drives the window titles, Windows service name, install folder and config folder. RustDesk's translation layer (`src/lang.rs`) also replaces "RustDesk" with the app name in **every UI string, in every language**, so no `src/lang/*.rs` edits are needed. |
| `flutter/windows/runner/main.cpp` | Fallback window name `L"RustDesk"` → `L"SupportBridge"` |

Setting `APP_NAME` to anything other than `RustDesk` also makes RustDesk treat the
build as a custom client (`is_custom_client()` in `src/common.rs`). That **turns off
the update check**, so clients are never prompted to download official RustDesk.

**Why there's no space in the name:** on Windows, RustDesk passes the app name
unquoted to commands such as `sc stop <name>` and `taskkill /IM <name>.exe`
(`src/platform/windows.rs`). A space would break install, uninstall and the service.

### Windows file properties

| File | Change |
|---|---|
| `Cargo.toml` `[package.metadata.winres]` | `ProductName` → `SupportBridge`, `FileDescription` → `SupportBridge Remote Support` |
| `flutter/windows/runner/Runner.rc` | `CompanyName` → `TechSlide IT Solutions`, `FileDescription`, `ProductName` |

These appear in the exe's Properties → Details, in UAC prompts, and in Task Manager.

### Android

| File | Change |
|---|---|
| `flutter/android/app/build.gradle` | `applicationId "com.carriez.flutter_hbb"` → `"com.techslideits.bridge"` |
| `flutter/android/app/src/main/AndroidManifest.xml` | `android:label` → `SupportBridge` (app) and `SupportBridge Input` (accessibility service) |
| `flutter/android/app/src/main/res/values/strings.xml` | `app_name` plus the two permission descriptions |
| `flutter/android/app/src/main/res/values/ic_launcher_background.xml` | Adaptive-icon background `#ffffff` → `#14213D` |
| `flutter/android/app/src/main/res/drawable{,-v21}/launch_background.xml` | Splash: navy background with the logo centred |

**Only the application ID changes.** The Gradle `namespace` and the Kotlin package
(`com.carriez.flutter_hbb`) stay as they are. Users never see them, and RustDesk's
JNI bridge is built not to depend on them: all natives live in the `ffi.FFI` class,
and upstream CI enforces this with its "Check JNI natives are in ffi.FFI" step.
Renaming the Kotlin package would mean touching dozens of files for no benefit.

**The application ID can never change once clients have installed the app.** A new
ID installs as a separate app.

### Icons and splash (copied from `branding/overlay/`)

| Path in RustDesk | Used for |
|---|---|
| `res/icon.ico`, `flutter/windows/runner/resources/app_icon.ico` | Windows exe, installer and shortcut icon (16 to 256 px) |
| `res/tray-icon.ico` | Windows system-tray icon |
| `flutter/assets/icon.ico`, `icon.png`, `icon.svg` | Icon inside the app UI and the installed-app shortcut |
| `res/icon.png`, `res/32x32.png` … `res/128x128@2x.png`, `res/mac-icon.png` | Shared/desktop icon sources |
| `flutter/android/app/src/main/res/mipmap-*/ic_launcher.png` | Android launcher (square) |
| `…/mipmap-*/ic_launcher_round.png` | Android launcher (round) |
| `…/mipmap-*/ic_launcher_foreground.png` | Android adaptive and themed icon, and the splash logo |
| `…/mipmap-*/ic_stat_logo.png` | Android status-bar notification (white silhouette) |

To change the logo, edit the SVGs in `branding/`, run
`branding/generate-icons.sh` (needs Node with Playwright, plus Python with Pillow),
and commit the regenerated `overlay/`.

### Deliberately **not** changed

- The crate, binary and DLL names (`rustdesk.exe`, `librustdesk.dll`,
  `liblibrustdesk.so`). The Windows runner loads `librustdesk.dll` by name, and the
  build scripts expect these names. The **installer** already installs the app as
  `SupportBridge.exe` under `Program Files\SupportBridge`, because it uses
  `APP_NAME`. The portable download is renamed in Phase 3.
- Copyright and licence notices, and the RustDesk credit in the About screen (AGPL).

---

## 3. Running the rebrand

```bash
git clone --branch 1.5.5 --recurse-submodules https://github.com/TechSlideITS/rustdesk.git
```

```bash
RS_PUB_KEY='<the Key: value from the hbbs log>' python3 SupportBridge/client/rebrand.py --src rustdesk
```

Expected output ends with:

```
Done: SupportBridge -> bridge.techslideits.com (com.techslideits.bridge), RustDesk 1.5.5.
```

Options (all optional): `--host`, `--app-name`, `--android-id`, `--company`,
`--description`, `--splash-color`. The defaults are the values above.

Safety checks built into the script:
- It rejects anything that isn't a 32-byte base64 public key, including the private
  `id_ed25519`.
- It refuses to run twice on the same checkout. It writes a
  `.supportbridge-rebranded` marker file.
- It stops if any upstream line it edits has changed.

## 4. Upgrading to a newer RustDesk

1. Sync the fork with upstream (GitHub: **Sync fork**), which also brings in the new
   tags.
2. Check out the new tag on a fresh clone and run `rebrand.py`.
3. If it stops with `expected exactly 1 match … found 0`, open the named file in
   the new release, find the moved line, update the pattern in `rebrand.py`, and
   bump `TESTED_RUSTDESK_VERSION`.

---

## 5. Build toolchain

These versions come from RustDesk 1.5.5's own
`.github/workflows/flutter-build.yml`, which is what produces the official releases.
Use exactly these. RustDesk pins old versions on purpose: newer Rust versions change
the ABI the app depends on, and the Flutter engine is patched for 3.24.5.

### Windows x64 installer / portable exe

| Tool | Version |
|---|---|
| OS | Windows 10/11 x64 (CI uses `windows-2022`) |
| Visual Studio 2022 Build Tools | "Desktop development with C++" (MSVC v143 and a Windows 10/11 SDK) |
| Rust | **1.75** (`x86_64-pc-windows-msvc`) |
| Flutter | **3.24.5** stable. CI also swaps in RustDesk's patched `windows-x64-release` engine for this version |
| LLVM / Clang | **15.0.6** (needed by bindgen) |
| vcpkg | commit `9e593bb18ea69cc5095e012465dcd675a822ed0d`, triplet `x64-windows-static`, packages from `vcpkg.json` |
| flutter_rust_bridge | **1.80.1** (codegen; CI generates the bridge on Linux with Flutter 3.22.3) |
| Python 3, Git | for `build.py`, plus WiX/MSBuild for the MSI |

### Android APK (arm64-v8a, armeabi-v7a, x86_64)

| Tool | Version |
|---|---|
| OS | Linux (CI uses Ubuntu 22.04/24.04). Building Android from Windows isn't supported by RustDesk's scripts |
| Rust | **1.75**, plus targets `aarch64-linux-android`, `armv7-linux-androideabi`, `x86_64-linux-android` |
| cargo-ndk | **3.1.2** |
| Android NDK | **r28c** |
| Flutter | **3.24.5** stable |
| JDK | **17** |
| Android SDK | platform and build-tools as set in `flutter/android/app/build.gradle` |
| vcpkg | same commit; Android deps built by `flutter/build_android_deps.sh` |
| flutter_rust_bridge | **1.80.1** |

**Recommendation:** don't set this up by hand. Building in the fork's GitHub Actions
(Phase 3) uses RustDesk's exact, tested environment. A local Windows build environment
takes most of a day to set up and is easy to get subtly wrong. The Android APK must
also be **signed with one key that never changes**, or clients can't install
updates. Phase 3 covers creating and storing that key.

---

## What was verified

Run in a sandbox against a fresh `rustdesk/rustdesk` 1.5.5 checkout with
submodules:
- `rebrand.py` applied every edit; the diff touches exactly the files listed above.
- Re-running is refused, a bad or private key is refused, and a missing upstream
  line stops the script with the file name.
- The new `BUILTIN_SETTINGS` initialiser compiles with rustc. A full `cargo check`
  wasn't possible because a RustDesk dependency is hosted on a site the sandbox
  can't reach.
- All 32 icon files were generated (Windows ICOs at 16 to 256 px, all Android
  densities) and checked visually.

**Not yet verified:** a full Windows or Android build, and running the branded app.
That happens in Phase 3 when we build in the fork's CI.
