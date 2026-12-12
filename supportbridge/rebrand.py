#!/usr/bin/env python3
"""Turn a clean RustDesk checkout into the SupportBridge client.

Usage:
    python3 rebrand.py --src path/to/rustdesk --key <SERVER_PUBLIC_KEY>
    (or set RS_PUB_KEY in the environment instead of --key)

What it changes (details in client/README.md):
  * server + key built in       libs/hbb_common/src/config.rs
  * app name                    libs/hbb_common/src/config.rs, Windows resources, Android
  * server settings locked      libs/hbb_common/src/config.rs (built-in hide-* options)
  * account login hidden        libs/hbb_common/src/config.rs (disable-account)
  * API fallback off rustdesk   src/common.rs
  * Android application ID      flutter/android/app/build.gradle
  * upstream name and links      "Powered by", About/privacy links, titles,
                                Android notifications, public-server hint
  * MSI installer               printer off unless ticked; banner via overlay
  * Android phone setup page    first-run permission wizard (overlay Dart file)
  * icons + splash              copied from client/branding/overlay/

Every edit must match exactly once. If upstream RustDesk changed a line, the
script stops and names the file instead of producing a half-branded build.
Run it on a fresh checkout (with submodules); it is not meant to be run twice.
Only the Python standard library is needed, so it runs the same on Linux,
macOS and the Windows CI runners.
"""
import argparse
import base64
import os
import re
import shutil
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
OVERLAY = os.path.join(HERE, "branding", "overlay")

MARKER = ".supportbridge-rebranded"

# RustDesk release this script was written and tested against.
TESTED_RUSTDESK_VERSION = "1.5.5"

DEFAULTS = {
    "host": "bridge.techslideits.com",
    "app_name": "SupportBridge",
    "android_id": "com.techslideits.bridge",
    "company": "TechSlide IT Solutions",
    "description": "SupportBridge Remote Support",
    "splash_color": "#14213D",
}

WEBSITE = "https://techslideits.com"
DOWNLOAD_PAGE = "https://get.techslideits.com"
PRIVACY_PAGE = DOWNLOAD_PAGE + "/privacy.html"
LICENSES_PAGE = DOWNLOAD_PAGE + "/licenses.html"
COMPANY_LEGAL = "TechSlide IT Solutions"


class RebrandError(Exception):
    pass


def read(src, rel):
    with open(os.path.join(src, rel), encoding="utf-8") as f:
        return f.read()


def write(src, rel, text):
    with open(os.path.join(src, rel), "w", encoding="utf-8", newline="") as f:
        f.write(text)


def sub_once(src, rel, pattern, repl, literal=True):
    """Replace exactly one occurrence of pattern in file rel."""
    text = read(src, rel)
    if literal:
        n = text.count(pattern)
        new = text.replace(pattern, repl)
    else:
        new, n = re.subn(pattern, lambda _m: repl, text)
    if n != 1:
        raise RebrandError(
            f"{rel}: expected exactly 1 match for {pattern!r}, found {n}. "
            "Upstream RustDesk may have changed this line (or the checkout is already rebranded)."
        )
    write(src, rel, new)
    print(f"  patched {rel}")


def sub_all(src, rel, old, new, expected):
    text = read(src, rel)
    n = text.count(old)
    if n != expected:
        raise RebrandError(f"{rel}: expected {expected} occurrences of {old!r}, found {n}.")
    write(src, rel, text.replace(old, new))
    print(f"  patched {rel} ({n}x)")


def validate_key(key):
    try:
        raw = base64.b64decode(key, validate=True)
    except Exception:
        raw = b""
    if len(raw) != 32:
        raise RebrandError(
            "The server public key must be the 44-character base64 string from the hbbs log line "
            "'Key: ...' (or id_ed25519.pub). Never pass the private key (id_ed25519)."
        )


def rust_str(s):
    return s.replace("\\", "\\\\").replace('"', '\\"')


def rebrand(src, key, host, app_name, android_id, company, description, splash_color):
    if " " in app_name:
        raise RebrandError("app name must not contain spaces (RustDesk runs `sc stop <name>` unquoted on Windows)")
    validate_key(key)
    if not os.path.isfile(os.path.join(src, "libs/hbb_common/src/config.rs")):
        raise RebrandError(f"{src} is not a RustDesk checkout with submodules (git submodule update --init)")
    marker = os.path.join(src, MARKER)
    if os.path.exists(marker):
        raise RebrandError(f"{src} is already rebranded ({MARKER} exists). Start from a fresh checkout.")

    m = re.search(r'^version\s*=\s*"([^"]+)"', read(src, "Cargo.toml"), re.M)
    version = m.group(1) if m else "?"
    if version != TESTED_RUSTDESK_VERSION:
        print(f"WARNING: RustDesk {version} found; this script was tested on {TESTED_RUSTDESK_VERSION}.")

    print("Server, key, app name, locked settings:")
    cfg = "libs/hbb_common/src/config.rs"
    sub_once(src, cfg, r'pub const RENDEZVOUS_SERVERS: &\[&str\] = &\[[^\]]*\];',
             f'pub const RENDEZVOUS_SERVERS: &[&str] = &["{rust_str(host)}"];', literal=False)
    sub_once(src, cfg, r'pub const RS_PUB_KEY: &str = "[^"]*";',
             f'pub const RS_PUB_KEY: &str = "{rust_str(key)}";', literal=False)
    sub_once(src, cfg, 'pub static ref APP_NAME: RwLock<String> = RwLock::new("RustDesk".to_owned());',
             f'pub static ref APP_NAME: RwLock<String> = RwLock::new("{rust_str(app_name)}".to_owned());')
    # Built-in options are read by both the desktop and mobile settings pages;
    # these hide the ID/Relay server and network sections so clients cannot
    # repoint the app at another server.
    sub_once(src, cfg,
             "pub static ref BUILTIN_SETTINGS: RwLock<HashMap<String, String>> = Default::default();",
             "pub static ref BUILTIN_SETTINGS: RwLock<HashMap<String, String>> = RwLock::new(HashMap::from([\n"
             '        ("hide-server-settings".to_owned(), "Y".to_owned()),\n'
             '        ("hide-network-settings".to_owned(), "Y".to_owned()),\n'
             '        ("hide-proxy-settings".to_owned(), "Y".to_owned()),\n'
             '        ("hide-websocket-settings".to_owned(), "Y".to_owned()),\n'
             '        ("hide-powered-by-me".to_owned(), "Y".to_owned()),\n'
             "    ]));")

    # Accounts need RustDesk Server Pro's web API, which our open-source server
    # does not have, so Login could never work. "disable-account" hides the
    # Login button, the Account settings tab and the address-book/group tabs.
    sub_once(src, cfg,
             "pub static ref HARD_SETTINGS: RwLock<HashMap<String, String>> = Default::default();",
             "pub static ref HARD_SETTINGS: RwLock<HashMap<String, String>> = RwLock::new(HashMap::from([\n"
             '        ("disable-account".to_owned(), "Y".to_owned()),\n'
             "    ]));")

    # Without a custom server option RustDesk falls back to admin.rustdesk.com
    # for account/address-book calls. Point that at our host instead so the
    # client never talks to RustDesk's servers (nothing listens on 21114 in
    # the OSS server, so those features just stay unavailable).
    sub_once(src, "src/common.rs", '    "https://admin.rustdesk.com".to_owned()\n}',
             f'    "http://{rust_str(host)}:21114".to_owned()\n}}')

    print("Windows file properties:")
    sub_once(src, "Cargo.toml", 'ProductName = "RustDesk"', f'ProductName = "{app_name}"')
    sub_once(src, "Cargo.toml", 'FileDescription = "RustDesk Remote Desktop"', f'FileDescription = "{description}"')
    rc = "flutter/windows/runner/Runner.rc"
    sub_once(src, rc, 'VALUE "CompanyName", "Purslane Tech Pte. Ltd." "\\0"', f'VALUE "CompanyName", "{company}" "\\0"')
    sub_once(src, rc, 'VALUE "FileDescription", "RustDesk Remote Desktop" "\\0"', f'VALUE "FileDescription", "{description}" "\\0"')
    sub_once(src, rc, 'VALUE "ProductName", "RustDesk" "\\0"', f'VALUE "ProductName", "{app_name}" "\\0"')
    sub_once(src, "flutter/windows/runner/main.cpp", 'std::wstring app_name = L"RustDesk";',
             f'std::wstring app_name = L"{app_name}";')

    print("Android:")
    # Only the installable application ID changes. The Kotlin namespace
    # (com.carriez.flutter_hbb) stays: the Rust JNI bindings use the ffi.FFI
    # class and nothing user-visible shows the namespace.
    sub_once(src, "flutter/android/app/build.gradle", 'applicationId "com.carriez.flutter_hbb"',
             f'applicationId "{android_id}"')
    man = "flutter/android/app/src/main/AndroidManifest.xml"
    sub_once(src, man, 'android:label="RustDesk"', f'android:label="{app_name}"')
    sub_once(src, man, 'android:label="RustDesk Input"', f'android:label="{app_name} Input"')
    sub_all(src, "flutter/android/app/src/main/res/values/strings.xml", "RustDesk", app_name, 3)
    sub_once(src, "flutter/android/app/src/main/res/values/ic_launcher_background.xml",
             '<color name="ic_launcher_background">#ffffff</color>',
             f'<color name="ic_launcher_background">{splash_color}</color>')
    splash = (
        '<?xml version="1.0" encoding="utf-8"?>\n'
        "<!-- SupportBridge splash: brand background with the launcher glyph centred. -->\n"
        '<layer-list xmlns:android="http://schemas.android.com/apk/res/android">\n'
        "    <item android:drawable=\"@color/ic_launcher_background\" />\n"
        "    <item>\n"
        "        <bitmap android:gravity=\"center\" android:src=\"@mipmap/ic_launcher_foreground\" />\n"
        "    </item>\n"
        "</layer-list>\n"
    )
    for rel in ("flutter/android/app/src/main/res/drawable/launch_background.xml",
                "flutter/android/app/src/main/res/drawable-v21/launch_background.xml"):
        if not os.path.isfile(os.path.join(src, rel)):
            raise RebrandError(f"{rel} not found")
        write(src, rel, splash)
        print(f"  wrote {rel}")

    remove_upstream_branding(src, app_name)

    print("Icons and overlay files:")
    n = 0
    for root, _dirs, files in os.walk(OVERLAY):
        for name in files:
            full = os.path.join(root, name)
            rel = os.path.relpath(full, OVERLAY)
            dest = os.path.join(src, rel)
            os.makedirs(os.path.dirname(dest), exist_ok=True)
            shutil.copyfile(full, dest)
            n += 1
    if n == 0:
        raise RebrandError(f"no icon files in {OVERLAY}; run branding/generate-icons.sh")
    print(f"  copied {n} overlay files")
    with open(os.path.join(src, MARKER), "w", encoding="utf-8") as f:
        f.write(f"{app_name} {host} {android_id} rustdesk-{version}\n")
    print(f"\nDone: {app_name} -> {host} ({android_id}), RustDesk {version}.")


def remove_upstream_branding(src, app_name):
    """Visible RustDesk names and links that translate() does not already swap."""
    print("Upstream name and links:")
    # The built-in server is our own, so never treat it as RustDesk's public one:
    # this hides "For faster connection, please set up your own server" and lifts
    # the public-server limits on FPS and quality.
    sub_once(src, "src/common.rs",
             'pub fn using_public_server() -> bool {\n'
             '    crate::get_custom_rendezvous_server(get_option("custom-rendezvous-server")).is_empty()\n}',
             'pub fn using_public_server() -> bool {\n'
             '    // SupportBridge: the built-in rendezvous server is TechSlide\'s own.\n'
             '    false\n}')
    lib = "flutter/lib/"
    sub_once(src, lib + "common.dart", "launchUrl(Uri.parse('https://rustdesk.com'));",
             f"launchUrl(Uri.parse('{WEBSITE}'));")
    sub_once(src, lib + "desktop/pages/connection_page.dart", 'const url = "https://rustdesk.com/pricing";',
             f'const url = "{WEBSITE}";')
    sub_once(src, lib + "desktop/pages/desktop_home_page.dart", "Uri.parse('https://rustdesk.com/download')",
             f"Uri.parse('{DOWNLOAD_PAGE}')")
    sub_once(src, lib + "mobile/pages/connection_page.dart", "'https://rustdesk.com/download'",
             f"'{DOWNLOAD_PAGE}'")
    sub_all(src, lib + "desktop/pages/install_page.dart", "https://rustdesk.com/privacy.html", PRIVACY_PAGE, 2)
    sub_once(src, lib + "desktop/pages/desktop_setting_page.dart", "'https://rustdesk.com/privacy.html'",
             f"'{PRIVACY_PAGE}'")
    sub_once(src, lib + "desktop/pages/desktop_setting_page.dart", "launchUrlString('https://rustdesk.com');",
             f"launchUrlString('{WEBSITE}');")
    settings = lib + "mobile/pages/settings_page.dart"
    sub_once(src, settings, "'https://rustdesk.com/privacy.html'", f"'{PRIVACY_PAGE}'")
    sub_all(src, settings, "'https://rustdesk.com/'", f"'{WEBSITE}'", 2)
    sub_all(src, settings, "Text('rustdesk.com'", "Text('" + WEBSITE.split("//")[1] + "'", 2)
    sub_once(src, lib + "desktop/widgets/tabbar_widget.dart", '"RustDesk",', f'"{app_name}",')

    # About box: TechSlide copyright only. The AGPL still requires the
    # original copyright and licence to be reachable from the UI, so an
    # "Open-source licenses" link (a "prominent item", AGPL section 0) opens
    # get.techslideits.com/licenses.html, which carries them.
    about = lib + "desktop/pages/desktop_setting_page.dart"
    sub_once(src, about,
             "'Copyright © ${DateTime.now().toString().substring(0, 4)} Purslane Tech Pte. Ltd.\\n$license',",
             "'Copyright © ${DateTime.now().toString().substring(0, 4)} " + COMPANY_LEGAL + ".\\n$license',")
    sub_once(src, about, "translate('Slogan_tip'),", "'Remote support from " + COMPANY_LEGAL + "',")
    sub_once(src, about, "decoration: const BoxDecoration(color: Color(0xFF2c8cff)),",
             "decoration: const BoxDecoration(color: Color(0xFF14213D)),")
    sub_once(src, about,
             "                    translate('Website'),\n"
             "                    style: linkStyle,\n"
             "                  ).marginSymmetric(vertical: 4.0)),\n",
             "                    translate('Website'),\n"
             "                    style: linkStyle,\n"
             "                  ).marginSymmetric(vertical: 4.0)),\n"
             "              InkWell(\n"
             "                  onTap: () {\n"
             "                    launchUrlString('" + LICENSES_PAGE + "');\n"
             "                  },\n"
             "                  child: Text(\n"
             "                    'Open-source licenses',\n"
             "                    style: linkStyle,\n"
             "                  ).marginSymmetric(vertical: 4.0)),\n")
    sub_once(src, settings,
             "                  )),\n            )),\n      ]),\n      actions: [],\n",
             "                  )),\n            )),\n"
             "        Text('Copyright © ${DateTime.now().year} " + COMPANY_LEGAL + "',\n"
             "            style: const TextStyle(fontSize: 12)),\n"
             "        InkWell(\n"
             "            onTap: () => launchUrlString('" + LICENSES_PAGE + "'),\n"
             "            child: const Text('Open-source licenses',\n"
             "                style: TextStyle(\n"
             "                    fontSize: 12, decoration: TextDecoration.underline))),\n"
             "      ]),\n      actions: [],\n")
    left = []
    for root, _dirs, files in os.walk(os.path.join(src, lib)):
        for name in files:
            if name.endswith(".dart"):
                for i, line in enumerate(read(src, os.path.relpath(os.path.join(root, name), src)).splitlines(), 1):
                    if line.lstrip().startswith("//"):
                        continue
                    if re.search(r"https://rustdesk\.com(?!/docs/)|'rustdesk\.com'", line):
                        left.append(f"{os.path.relpath(os.path.join(root, name), src)}:{i}")
    if left:
        raise RebrandError("rustdesk.com links left in the app: " + ", ".join(left))

    kt = "flutter/android/app/src/main/kotlin/com/carriez/flutter_hbb/"
    sub_once(src, kt + "BootReceiver.kt", '"RustDesk is Open"', f'"{app_name} is open"')
    sub_once(src, kt + "MainService.kt", 'const val DEFAULT_NOTIFY_TITLE = "RustDesk"',
             f'const val DEFAULT_NOTIFY_TITLE = "{app_name}"')
    sub_once(src, kt + "MainService.kt", 'val channelName = "RustDesk Service"',
             f'val channelName = "{app_name} Service"')
    sub_once(src, kt + "MainService.kt", 'description = "RustDesk Service Channel"',
             f'description = "{app_name} Service Channel"')

    sub_once(src, "src/platform/windows.rs", 'let caption = "RustDesk Output"', f'let caption = "{app_name} Output"')
    sub_once(src, "src/whiteboard/windows.rs", '.with_title("RustDesk whiteboard")',
             f'.with_title("{app_name} whiteboard")')
    sub_once(src, "src/auth_2fa.rs", 'const ISSUER: &str = "RustDesk";', f'const ISSUER: &str = "{rust_str(app_name)}";')

    # Desktop viewer: a phone session opens in a phone-shaped window (the
    # toolbar's "Adjust Window" applied once on the first frame) instead of a
    # wide window with a narrow phone picture in the middle. Zoom still works.
    rp = lib + "desktop/pages/remote_page.dart"
    sub_once(src, rp,
             "      _ffi.canvasModel.activateLocalCursor();\n",
             "      _ffi.canvasModel.activateLocalCursor();\n"
             "      if (_ffi.ffiModel.pi.platform == kPeerPlatformAndroid) {\n"
             "        _sbFitPhoneWindow();\n"
             "      }\n")
    sub_once(src, rp, "  void _initStates(String id) {\n",
             "  // SupportBridge: size the window to the phone's portrait shape.\n"
             "  Future<void> _sbFitPhoneWindow() async {\n"
             "    await Future.delayed(const Duration(milliseconds: 800));\n"
             "    if (!mounted || RemoteCountState.find().value != 1) return;\n"
             "    final wc = WindowController.fromWindowId(stateGlobal.windowId);\n"
             "    try {\n"
             "      if (await wc.isMaximized()) {\n"
             "        await wc.unmaximize();\n"
             "        stateGlobal.setMaximized(false);\n"
             "        await Future.delayed(const Duration(milliseconds: 300));\n"
             "      }\n"
             "    } catch (_) {}\n"
             "    if (!mounted) return;\n"
             "    await ScreenAdjustor(id: widget.id, ffi: _ffi, cbExitFullscreen: () {})\n"
             "        .doAdjustWindow();\n"
             "  }\n\n"
             "  void _initStates(String id) {\n")

    # Phone setup page (overlay file flutter/lib/mobile/pages/sb_setup_page.dart):
    # open it on first start and offer it on the "Share screen" tab. The app
    # also opens on that tab, since customers mostly use the phone to share.
    home = "flutter/lib/mobile/pages/home_page.dart"
    sub_once(src, home, "import 'connection_page.dart';\n",
             "import 'connection_page.dart';\nimport 'sb_setup_page.dart';\n")
    sub_once(src, home,
             "  void initState() {\n    super.initState();\n    initPages();\n  }\n",
             "  void initState() {\n    super.initState();\n    initPages();\n"
             "    // SupportBridge: start on \"Share screen\" and run phone setup once.\n"
             "    if (isAndroid && !bind.isOutgoingOnly() && _chatPageTabIndex >= 0) {\n"
             "      _selectedIndex = _chatPageTabIndex + 1;\n"
             "    }\n"
             "    WidgetsBinding.instance.addPostFrameCallback((_) {\n"
             "      if (mounted) sbMaybeShowSetup(context);\n"
             "    });\n  }\n")
    server = "flutter/lib/mobile/pages/server_page.dart"
    sub_once(src, server, "import 'home_page.dart';\n",
             "import 'home_page.dart';\nimport 'sb_setup_page.dart';\n")
    sub_once(src, server,
             "                        const ConnectionManager(),\n"
             "                        const PermissionChecker(),\n",
             "                        const ConnectionManager(),\n"
             "                        const SbSetupCard(),\n"
             "                        const PermissionChecker(),\n")

    print("MSI installer:")
    # Printer: only when the box is ticked (or INSTALLPRINTER=1 on the command
    # line); a choice saved by an earlier install no longer pre-ticks it.
    wxs = "res/msi/Package/Fragments/ShortcutProperties.wxs"
    sub_once(src, wxs,
             r'\t\t<SetProperty Action="SetPrinterValueEnabled" Id="PRINTER" Value="1" After="SetPrinterInstallDefault"[^\n]*\n',
             '\t\t<SetProperty Action="SetPrinterValueEnabled" Id="PRINTER" Value="1" After="SetPrinterInstallDefault" '
             'Sequence="first" Condition="SavedPrinterCmdLineValue AND (INSTALLPRINTER = 1 OR INSTALLPRINTER = &quot;Y&quot; '
             'OR INSTALLPRINTER = &quot;y&quot;)" />\n', literal=False)


def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("--src", required=True, help="path to a RustDesk checkout (with submodules)")
    p.add_argument("--key", default=os.environ.get("RS_PUB_KEY", ""), help="server public key (or env RS_PUB_KEY)")
    p.add_argument("--host", default=os.environ.get("RENDEZVOUS_SERVER", DEFAULTS["host"]))
    p.add_argument("--app-name", default=DEFAULTS["app_name"])
    p.add_argument("--android-id", default=DEFAULTS["android_id"])
    p.add_argument("--company", default=DEFAULTS["company"])
    p.add_argument("--description", default=DEFAULTS["description"])
    p.add_argument("--splash-color", default=DEFAULTS["splash_color"])
    a = p.parse_args()
    try:
        rebrand(os.path.abspath(a.src), a.key.strip(), a.host, a.app_name, a.android_id,
                a.company, a.description, a.splash_color)
    except RebrandError as e:
        print(f"ERROR: {e}", file=sys.stderr)
        sys.exit(1)


if __name__ == "__main__":
    main()
