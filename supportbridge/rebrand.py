#!/usr/bin/env python3
"""Turn a clean RustDesk checkout into the SupportBridge client.

Usage:
    python3 rebrand.py --src path/to/rustdesk --key <SERVER_PUBLIC_KEY>
    (or set RS_PUB_KEY in the environment instead of --key)

What it changes (details in client/README.md):
  * server + key built in       libs/hbb_common/src/config.rs
  * app name                    libs/hbb_common/src/config.rs, Windows resources, Android
  * server settings locked      libs/hbb_common/src/config.rs (built-in hide-* options)
  * API fallback off rustdesk   src/common.rs
  * Android application ID      flutter/android/app/build.gradle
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

    print("Icons:")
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
    print(f"  copied {n} icon files")
    with open(os.path.join(src, MARKER), "w", encoding="utf-8") as f:
        f.write(f"{app_name} {host} {android_id} rustdesk-{version}\n")
    print(f"\nDone: {app_name} -> {host} ({android_id}), RustDesk {version}.")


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
