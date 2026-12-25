#!/usr/bin/env python3
"""Gate for the MAuth "local-only" promise.

`mauth_edits.py --verify` proves the edits are *present*. This script proves the
edits still *behave*: an upstream refactor can keep every string this repo
inserted while reopening an egress path (e.g. moving the URL open into another
helper). Each assertion below names the one place that has to hold.

Run after `mauth_edits.py --verify`, from the repo root:

    python3 mauth/check_local_only.py [--root .] [--quiet-urls]

Exit 1 on any failed assertion. The URL inventory is report-only: dead literals
are acceptable, unreachable URLs are not, and this list is how we keep track.
"""

from __future__ import annotations

import argparse
import os
import re
import sys

AUTH = "mobile/apps/auth"
NETWORK = "mobile/packages/network/lib/network.dart"
GRADLE = f"{AUTH}/android/app/build.gradle"
MANIFEST = f"{AUTH}/android/app/src/main/AndroidManifest.xml"
PLUGIN = f"{AUTH}/lib/plugins/mauth_plugin.dart"
PLATFORM_UTIL = f"{AUTH}/lib/utils/platform_util.dart"
WEBDAV_DIR = f"{AUTH}/lib/plugins/webdav_backup"
RESTORE_SERVICE = f"{WEBDAV_DIR}/restore_service.dart"

URL_RE = re.compile(r"https?://[^\s'\"\)<>,;]+")

# (id, description, file, pattern that must be present)
MUST_HAVE: list[tuple[str, str, str, str]] = [
    (
        "link-choke-point",
        "openUrlInBrowser returns early in local-only builds",
        PLATFORM_UTIL,
        r"openUrlInBrowser\(String url\) async \{\s*(?://[^\n]*\n\s*)*"
        r"if \(kMauthLocalOnly\) \{\s*return;",
    ),
    (
        "bootstrap-called",
        "main() installs the plugin bootstrap",
        f"{AUTH}/lib/main.dart",
        r"mauthBootstrap\(\)",
    ),
    (
        "guard-defined",
        "egress guard exists and hooks the shared dio instances",
        PLUGIN,
        r"getDio[\s\S]*enteDio[\s\S]*class MauthEgressGuard",
    ),
    (
        "update-check-off",
        "update check is short-circuited",
        f"{AUTH}/lib/services/update_service.dart",
        r"kMauthLocalOnly",
    ),
    (
        "store-link-off",
        "merchandise link is skipped",
        f"{AUTH}/lib/ui/settings/search/settings_search_registry.dart",
        r"kMauthLocalOnly",
    ),
    (
        "remote-icons-off",
        "remote icon fetch is skipped",
        f"{AUTH}/lib/services/remote_icon_service.dart",
        r"kMauthLocalOnly",
    ),
    (
        "version-source-off",
        "remote version source prefs are skipped",
        f"{AUTH}/lib/services/preference_service.dart",
        r"kMauthLocalOnly",
    ),
    (
        "install-id",
        "applicationId is the MAuth one",
        GRADLE,
        r'applicationId "cn\.mabey\.mauth"',
    ),
    (
        "display-name",
        "manifest label is MAuth",
        MANIFEST,
        r'android:label="MAuth"',
    ),
    (
        "cleartext-allowed",
        "WebDAV over http:// still allowed",
        MANIFEST,
        r'android:usesCleartextTraffic="true"',
    ),
    (
        "internet-permission",
        "INTERNET permission present",
        MANIFEST,
        r'android\.permission\.INTERNET',
    ),
    # --- r5: backup / restore / version ------------------------------------
    (
        "backup-reuses-export",
        "backup button hands the export to a sink instead of re-exporting",
        f"{AUTH}/lib/ui/settings/data/export_widget.dart",
        r"MauthExportSink\.consume\(\)",
    ),
    (
        "sink-before-share",
        "the sink is consumed before the share sheet is reached",
        f"{AUTH}/lib/ui/settings/data/export_widget.dart",
        r"MauthExportSink\.consume\(\)[\s\S]*auth_share\.shareDialog",
    ),
    (
        "restore-sniffs-content",
        "restore decides the format from content, not the file name",
        RESTORE_SERVICE,
        r"BackupKind sniffBackupKind\(Uint8List bytes\)[\s\S]*otpauth://",
    ),
    (
        "restore-needs-biometric",
        "restoring a backup requires the device credential",
        RESTORE_SERVICE,
        r"requestLocalAuthentication",
    ),
    (
        "restore-reuses-import",
        "restore reuses the upstream decrypt flow and success sheet",
        RESTORE_SERVICE,
        r"decryptExportData[\s\S]*importSuccessDialog",
    ),
    (
        "version-row-readonly",
        "settings shows a version row, not the About page",
        f"{AUTH}/lib/ui/settings_page.dart",
        r"const MauthVersionItem\(\)",
    ),
    (
        "version-item-no-network",
        "the version row keeps the About icon but stays a label: no tap, no chevron",
        f"{AUTH}/lib/plugins/mauth_version_item.dart",
        r"showChevron:\s*false",
    ),
]

# (id, description, file, pattern that must be absent)
MUST_NOT_HAVE: list[tuple[str, str, str, str]] = [
    (
        "no-flavor-suffix",
        "independent flavor adds no applicationIdSuffix",
        GRADLE,
        r'applicationIdSuffix\s+"\.independent"',
    ),
    (
        "no-abi-filters",
        "hand-written abiFilters must stay out (breaks --split-per-abi)",
        GRADLE,
        r"abiFilters",
    ),
    (
        "webdav-owns-its-dio",
        "WebDAV client must not borrow the guarded dio",
        WEBDAV_DIR,
        r"Network\.instance",
    ),
    (
        "webdav-no-share",
        "the WebDAV flow must not fall back to the Android share sheet",
        WEBDAV_DIR,
        r"auth_share\.|FileSaverUtil|SharePlus",
    ),
    (
        "restore-no-suffix",
        "restore must not branch on the file suffix (Android rewrites it to .txt)",
        RESTORE_SERVICE,
        r"endsWith\(\s*'\.(json|txt|html)'",
    ),
    (
        "no-about-page-entry",
        "the About page is no longer reachable from settings",
        f"{AUTH}/lib/ui/settings_page.dart",
        r"AboutSettingsPage\(\)",
    ),
    (
        "webdav-entry-has-no-subtitle",
        "the WebDAV settings row carries no marketing subtitle",
        f"{AUTH}/lib/ui/settings/data/data_settings_page.dart",
        r"MauthS\.of\(context\)\.subtitle",
    ),
]


def read(path: str) -> str:
    with open(path, "r", encoding="utf-8", newline="") as handle:
        return handle.read()


def iter_sources(root: str) -> list[str]:
    targets = [os.path.join(root, AUTH, "lib"), os.path.join(root, NETWORK)]
    found: list[str] = []
    for target in targets:
        if os.path.isfile(target):
            found.append(target)
            continue
        for base, _dirs, files in os.walk(target):
            for name in files:
                if name.endswith(".dart"):
                    found.append(os.path.join(base, name))
    return found


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--root", default=".")
    parser.add_argument("--quiet-urls", action="store_true")
    args = parser.parse_args()

    root = os.path.abspath(args.root)
    failures: list[str] = []
    checked = 0

    for rule_id, description, rel, pattern in MUST_HAVE:
        checked += 1
        path = os.path.join(root, rel)
        if not os.path.exists(path):
            failures.append(f"{rule_id}: missing file {rel}")
            continue
        if not re.search(pattern, read(path), flags=re.DOTALL):
            failures.append(f"{rule_id}: {description} ({rel})")

    for rule_id, description, rel, pattern in MUST_NOT_HAVE:
        checked += 1
        path = os.path.join(root, rel)
        if os.path.isdir(path):
            hits = [
                name
                for name in os.listdir(path)
                if name.endswith(".dart") and re.search(pattern, read(os.path.join(path, name)))
            ]
            if hits:
                failures.append(f"{rule_id}: {description} ({', '.join(hits)})")
            continue
        if not os.path.exists(path):
            failures.append(f"{rule_id}: missing file {rel}")
            continue
        if re.search(pattern, read(path)):
            failures.append(f"{rule_id}: {description} ({rel})")

    print(f"local-only gate: {checked} assertion(s)")
    if failures:
        print("\nFAILED:")
        for line in failures:
            print(f"  - {line}")
        return 1
    print("all assertions hold")

    if not args.quiet_urls:
        inventory: list[str] = []
        for file in iter_sources(root):
            try:
                content = read(file)
            except OSError:
                continue
            for number, line in enumerate(content.splitlines(), start=1):
                for match in URL_RE.finditer(line):
                    inventory.append(
                        f"{os.path.relpath(file, root)}:{number}  {match.group(0)}"
                    )
        print(f"\nURL literals still in the tree (report only, {len(inventory)}):")
        for line in inventory:
            print(f"  {line}")

    return 0


if __name__ == "__main__":
    sys.exit(main())
