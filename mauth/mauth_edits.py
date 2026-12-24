#!/usr/bin/env python3
"""MAuth patch kit.

Re-applies every MAuth change on top of a fresh upstream checkout, without
git and without a fragile unified diff.

    python3 mauth/mauth_edits.py --verify   # report every rule, exit 1 on drift
    python3 mauth/mauth_edits.py --apply    # apply what is missing (idempotent)
    python3 mauth/mauth_edits.py --diff     # show what --apply would change

Anchors are short code fragments that are unlikely to move when upstream
reformats a file. If an anchor disappears, `--verify` names the rule and the
build fails before a broken APK is produced.
"""

from __future__ import annotations

import argparse
import difflib
import os
import re
import sys
from dataclasses import dataclass, field

AUTH = "mobile/apps/auth"

# ---------------------------------------------------------------- rule shapes


@dataclass
class Replace:
    rule_id: str
    path: str
    old: str
    new: str
    count: int = 1
    note: str = ""


@dataclass
class Regex:
    rule_id: str
    path: str
    pattern: str
    replacement: str
    note: str = ""
    flags: int = field(default=re.DOTALL)


@dataclass
class Import:
    rule_id: str
    path: str
    line: str
    note: str = ""


@dataclass
class Drop:
    """Assert a snippet is *gone*. Unlike `Replace(new="")`, `--verify` can tell
    "already deleted" apart from "upstream brought it back"."""

    rule_id: str
    path: str
    pattern: str
    note: str = ""
    flags: int = field(default=re.DOTALL)


RULES = [
    # ---------------------------------------------------------------- bootstrap
    Import(
        "import-mauth",
        f"{AUTH}/lib/main.dart",
        "import 'package:ente_auth/plugins/mauth_plugin.dart';",
    ),
    Replace(
        "bootstrap-step",
        f"{AUTH}/lib/main.dart",
        "  () => Network.instance.init(Configuration.instance),\n",
        "  () => Network.instance.init(Configuration.instance),\n"
        "  () => mauthBootstrap(),\n",
        note="after Network.init so the egress guard has dio instances",
    ),
    Replace(
        "sentry-off",
        f"{AUTH}/lib/main.dart",
        "      sentryDsn: sentryDSN,",
        "      sentryDsn: kMauthLocalOnly ? null : sentryDSN,",
    ),
    # ------------------------------------------------------------------- router
    Import(
        "import-mauth-app",
        f"{AUTH}/lib/app/view/app.dart",
        "import 'package:ente_auth/plugins/mauth_plugin.dart';",
    ),
    Replace(
        "route-home",
        f"{AUTH}/lib/app/view/app.dart",
        "        if (config.hasConfiguredAccount()) {\n"
        "          return const HomePage();\n"
        "        }\n",
        "        if (config.hasConfiguredAccount()) {\n"
        "          return const HomePage();\n"
        "        }\n"
        "        // MAuth: local-only builds always start in offline mode.\n"
        "        if (kMauthLocalOnly &&\n"
        "            config.hasOptedForOfflineMode() &&\n"
        "            config.getOfflineSecretKey() != null) {\n"
        "          return const HomePage();\n"
        "        }\n",
    ),
    # ----------------------------------------------------------- settings page
    Import(
        "import-mauth-settings",
        f"{AUTH}/lib/ui/settings_page.dart",
        "import 'package:ente_auth/plugins/mauth_plugin.dart';",
    ),
    Replace(
        "settings-account-item",
        f"{AUTH}/lib/ui/settings_page.dart",
        "    if (userDetails != null) {",
        "    if (userDetails != null && !kMauthLocalOnly) {",
        count=2,
    ),
    Replace(
        "settings-signin-banner",
        f"{AUTH}/lib/ui/settings_page.dart",
        "    } else {\n      contents.add(\n        BannerComponent(",
        "    } else if (!kMauthLocalOnly) {\n      contents.add(\n"
        "        BannerComponent(",
    ),
    Replace(
        "settings-engagement",
        f"{AUTH}/lib/ui/settings_page.dart",
        "      AppEngagementSection(reviewUrl: ReviewService.url),",
        "      if (!kMauthLocalOnly)\n"
        "        AppEngagementSection(reviewUrl: ReviewService.url),",
    ),
    Replace(
        "settings-more-from-ente",
        f"{AUTH}/lib/ui/settings_page.dart",
        "      const MoreFromEnteFooter(currentApp: ComponentApp.auth),",
        "      if (!kMauthLocalOnly)\n"
        "        const MoreFromEnteFooter(currentApp: ComponentApp.auth),",
    ),
    Replace(
        "settings-developer",
        f"{AUTH}/lib/ui/settings_page.dart",
        "      const DeveloperSettingsWidget(),",
        "      if (!kMauthLocalOnly) const DeveloperSettingsWidget(),",
    ),
    Replace(
        "settings-support",
        f"{AUTH}/lib/ui/settings_page.dart",
        "      SettingsItem(\n        title: l10n.support,",
        "      if (!kMauthLocalOnly)\n        SettingsItem(\n          title: l10n.support,",
    ),
    # r5: About is replaced by a read-only version row (update check is gone).
    Import(
        "import-mauth-version",
        f"{AUTH}/lib/ui/settings_page.dart",
        "import 'package:ente_auth/plugins/mauth_version_item.dart';",
    ),
    Replace(
        "settings-about-version",
        f"{AUTH}/lib/ui/settings_page.dart",
        "      SettingsItem(\n"
        "        title: l10n.about,\n"
        "        icon: HugeIcons.strokeRoundedInformationCircle,\n"
        "        semanticsIdentifier: 'auth_settings_about',\n"
        "        onTap: () => pushAuthSettingsPage(context, const AboutSettingsPage()),\n"
        "      ),",
        "      const MauthVersionItem(),",
    ),
    # --------------------------------------------------------- settings search
    Import(
        "import-mauth-search",
        f"{AUTH}/lib/ui/settings/search/settings_search_registry.dart",
        "import 'package:ente_auth/plugins/mauth_plugin.dart';",
    ),
    Replace(
        "search-account",
        f"{AUTH}/lib/ui/settings/search/settings_search_registry.dart",
        "      if (hasLoggedIn)\n        for (final title in [\n          l10n.account,",
        "      if (hasLoggedIn && !kMauthLocalOnly)\n"
        "        for (final title in [\n          l10n.account,",
    ),
    Replace(
        "search-signin",
        f"{AUTH}/lib/ui/settings/search/settings_search_registry.dart",
        "      else\n        SettingsSearchItem(\n          title: l10n.signInToBackup,",
        "      else if (!kMauthLocalOnly)\n        SettingsSearchItem(\n"
        "          title: l10n.signInToBackup,",
    ),
    Replace(
        "search-merchandise",
        f"{AUTH}/lib/ui/settings/search/settings_search_registry.dart",
        "      SettingsSearchItem(\n        title: l10n.merchandise,",
        "      if (!kMauthLocalOnly)\n        SettingsSearchItem(\n"
        "        title: l10n.merchandise,",
    ),
    Replace(
        "search-rateus",
        f"{AUTH}/lib/ui/settings/search/settings_search_registry.dart",
        "      SettingsSearchItem(\n        title: l10n.rateUs,",
        "      if (!kMauthLocalOnly)\n        SettingsSearchItem(\n"
        "        title: l10n.rateUs,",
    ),
    Replace(
        "search-support",
        f"{AUTH}/lib/ui/settings/search/settings_search_registry.dart",
        "      for (final title in [\n        l10n.support,",
        "      if (!kMauthLocalOnly)\n        for (final title in [\n"
        "        l10n.support,",
    ),
    # ------------------------------------------------------------ data settings
    Import(
        "import-mauth-data",
        f"{AUTH}/lib/ui/settings/data/data_settings_page.dart",
        "import 'package:ente_auth/plugins/webdav_backup/strings.dart';",
    ),
    Import(
        "import-mauth-data-page",
        f"{AUTH}/lib/ui/settings/data/data_settings_page.dart",
        "import 'package:ente_auth/plugins/webdav_backup/webdav_backup_page.dart';",
    ),
    Replace(
        "data-webdav-entry",
        f"{AUTH}/lib/ui/settings/data/data_settings_page.dart",
        "        ],\n      ],\n    );\n  }\n\n"
        "  Future<void> _openImportCodes(BuildContext context) async {",
        "        ],\n"
        "        const SizedBox(height: Spacing.sm),\n"
        "        SettingsItem(\n"
        "          title: MauthS.of(context).title,\n"
        "          icon: HugeIcons.strokeRoundedCloudUpload,\n"
        "          onTap: () =>\n"
        "              pushAuthSettingsPage(context, const WebDavBackupPage()),\n"
        "        ),\n"
        "      ],\n    );\n  }\n\n"
        "  Future<void> _openImportCodes(BuildContext context) async {",
    ),
    # ------------------------------------------------------- webdav backup flow
    # r5: the backup button reuses the upstream export flow and only takes over
    # after the biometric prompt, so nothing is duplicated.
    Import(
        "import-mauth-export-sink",
        f"{AUTH}/lib/ui/settings/data/export_widget.dart",
        "import 'package:ente_auth/plugins/webdav_backup/export_sink.dart';",
    ),
    Replace(
        "export-sink-hook",
        f"{AUTH}/lib/ui/settings/data/export_widget.dart",
        "  if (!hasAuthenticated) {\n    return;\n  }\n"
        "  if (!context.mounted) return;\n"
        "  Future.delayed(const Duration(milliseconds: 1200), () async {",
        "  if (!hasAuthenticated) {\n    return;\n  }\n"
        "  if (!context.mounted) return;\n"
        "  final MauthExportSink? mauthSink = MauthExportSink.consume();\n"
        "  if (mauthSink != null) {\n"
        "    await mauthSink.deliver(\n"
        "      context,\n      exportFileName,\n      extension,\n      fileContent,\n"
        "    );\n"
        "    return;\n"
        "  }\n"
        "  Future.delayed(const Duration(milliseconds: 1200), () async {",
    ),
    # Restore reuses the upstream decrypt flow (password retry + success sheet),
    # which is private upstream.
    Regex(
        "decrypt-public",
        f"{AUTH}/lib/ui/settings/data/import/encrypted_ente_import.dart",
        r"_decryptExportData",
        "decryptExportData",
    ),
    # ------------------------------------------------------------ update check
    Import(
        "import-mauth-update",
        f"{AUTH}/lib/services/update_service.dart",
        "import 'package:ente_auth/plugins/mauth_plugin.dart';",
    ),
    Replace(
        "update-off",
        f"{AUTH}/lib/services/update_service.dart",
        "  Future<bool> shouldUpdate() async {\n    _latestVersion = null;",
        "  Future<bool> shouldUpdate() async {\n"
        "    if (kMauthLocalOnly) {\n      return false;\n    }\n"
        "    _latestVersion = null;",
    ),
    # -------------------------------------------------------------- remote icons
    Import(
        "import-mauth-icons",
        f"{AUTH}/lib/services/remote_icon_service.dart",
        "import 'package:ente_auth/plugins/mauth_plugin.dart';",
    ),
    Replace(
        "icons-cache-off",
        f"{AUTH}/lib/services/remote_icon_service.dart",
        "  Future<void> open() async {\n    if (_cache != null) return;",
        "  Future<void> open() async {\n    if (_cache != null) return;\n"
        "    if (kMauthLocalOnly) return;",
    ),
    Import(
        "import-mauth-prefs",
        f"{AUTH}/lib/services/preference_service.dart",
        "import 'package:ente_auth/plugins/mauth_plugin.dart';",
    ),
    Replace(
        "icons-pref-off",
        f"{AUTH}/lib/services/preference_service.dart",
        "  bool shouldFetchRemoteIcons() {\n"
        "    return _prefs.getBool(kShouldFetchRemoteIconsKey) ?? false;",
        "  bool shouldFetchRemoteIcons() {\n"
        "    if (kMauthLocalOnly) {\n      return false;\n    }\n"
        "    return _prefs.getBool(kShouldFetchRemoteIconsKey) ?? false;",
    ),
    # -------------------------------------------------------- general settings
    Import(
        "import-mauth-general",
        f"{AUTH}/lib/ui/settings/general_settings_page.dart",
        "import 'package:ente_auth/plugins/mauth_plugin.dart';",
    ),
    Replace(
        "general-icons-toggle",
        f"{AUTH}/lib/ui/settings/general_settings_page.dart",
        "            _toggleItem(\n"
        "              title: pendingTranslation('Use website icons'),",
        "            if (!kMauthLocalOnly)\n"
        "              _toggleItem(\n"
        "                title: pendingTranslation('Use website icons'),",
    ),
    # --------------------------------------------------------------- share link
    Import(
        "import-mauth-share",
        f"{AUTH}/lib/ui/share/code_share.dart",
        "import 'package:ente_auth/plugins/mauth_plugin.dart';",
    ),
    Import(
        "import-mauth-share-strings",
        f"{AUTH}/lib/ui/share/code_share.dart",
        "import 'package:ente_auth/plugins/webdav_backup/strings.dart';",
    ),
    Import(
        "import-mauth-share-toast",
        f"{AUTH}/lib/ui/share/code_share.dart",
        "import 'package:ente_auth/utils/toast_util.dart';",
    ),
    Replace(
        "share-link-off",
        f"{AUTH}/lib/ui/share/code_share.dart",
        "void showShareDialog(BuildContext context, Code code) {\n"
        "  if (!code.type.canShareCodes) {\n    return;\n  }",
        "void showShareDialog(BuildContext context, Code code) {\n"
        "  if (!code.type.canShareCodes) {\n    return;\n  }\n"
        "  if (kMauthLocalOnly) {\n"
        "    showToast(context, MauthS.of(context).shareUnsupported);\n"
        "    return;\n  }",
    ),
    # ---------------------------------------------------------------- html export
    Regex(
        "html-csp",
        f"{AUTH}/lib/ui/settings/data/html_export.dart",
        r"img-src data: https://email-assets\.ente\.com;",
        "img-src data:;",
    ),
    Regex(
        "html-footer-images",
        f"{AUTH}/lib/ui/settings/data/html_export.dart",
        r'<a href="https://[^"]*"[^>]*>\s*<img src="https://email-assets\.ente\.com/[^"]*"[^>]*/>\s*</a>',
        "",
    ),
    Regex(
        "html-footer-address",
        f"{AUTH}/lib/ui/settings/data/html_export.dart",
        r"Ente Technologies, Inc\.\s*\n\s*<br /> [^\n]*",
        "MAuth",
    ),
    # -------------------------------------------------- install identity (native)
    # These three used to be hand edits outside the rule set: an upstream touch
    # made `mauth-sync.yml` abort with "conflict outside MAuth-owned files".
    Replace(
        "gradle-app-id",
        f"{AUTH}/android/app/build.gradle",
        '        applicationId "io.ente.auth"\n',
        '        applicationId "cn.mabey.mauth"\n',
    ),
    Drop(
        "gradle-flavor-suffix",
        f"{AUTH}/android/app/build.gradle",
        r'\n[ \t]*applicationIdSuffix "\.independent"',
        note="otherwise the independent flavor becomes cn.mabey.mauth.independent",
    ),
    Drop(
        "gradle-abi-filters",
        f"{AUTH}/android/app/build.gradle",
        r"\n[ \t]*ndk \{[^}]*abiFilters[^}]*\}",
        note="hand-written abiFilters overrides --split-per-abi (r1 regression)",
    ),
    Replace(
        "manifest-label",
        f"{AUTH}/android/app/src/main/AndroidManifest.xml",
        'android:label="Ente Auth"',
        'android:label="MAuth"',
        count=2,
        note="two occurrences: activity label + application label",
    ),
    # ------------------------------------------------ API client identity (dart)
    Replace(
        "network-normalize",
        "mobile/packages/network/lib/network.dart",
        "    if (Platform.isWindows || Platform.isLinux) {\n"
        "      if (packageName == 'ente_auth' || packageName == 'Ente Auth') {\n"
        "        packageName = 'io.ente.auth';\n"
        "      }\n"
        "    }\n"
        "\n",
        "    if (Platform.isWindows || Platform.isLinux) {\n"
        "      if (packageName == 'ente_auth' || packageName == 'Ente Auth') {\n"
        "        packageName = 'io.ente.auth';\n"
        "      }\n"
        "    }\n"
        "\n"
        "    // MAuth fork: the install identity is cn.mabey.*, but the API client\n"
        "    // identity has to stay io.ente.* (production guard below + server-side\n"
        "    // package checks). Normalise here instead of widening the guard.\n"
        "    if (Platform.isAndroid && packageName.startsWith('cn.mabey.')) {\n"
        "      packageName = configuration.appIdentity.clientPackageName;\n"
        "    }\n",
        note="r2 crash fix: keep this before the io.ente.* production assertion",
    ),
    # ------------------------------------------------------- external links off
    Import(
        "platform-util-import",
        f"{AUTH}/lib/utils/platform_util.dart",
        "import 'package:ente_auth/plugins/mauth_plugin.dart';",
    ),
    Replace(
        "platform-util-noop",
        f"{AUTH}/lib/utils/platform_util.dart",
        "  static Future<void> openUrlInBrowser(String url) async {\n"
        "    await launchUrlString(\n",
        "  static Future<void> openUrlInBrowser(String url) async {\n"
        "    // MAuth: local-only builds never leave the app.\n"
        "    if (kMauthLocalOnly) {\n"
        "      return;\n"
        "    }\n"
        "    await launchUrlString(\n",
        note="one choke point kills every remaining FAQ / review / GitHub / store link",
    ),
]


# ------------------------------------------------------------------- helpers


def read(path: str) -> str:
    with open(path, "r", encoding="utf-8", newline="") as handle:
        return handle.read()


def write(path: str, content: str) -> None:
    with open(path, "w", encoding="utf-8", newline="") as handle:
        handle.write(content)


IMPORT_RE = re.compile(r"^import '([^']+)';$")


def import_anchor_index(lines: list[str]) -> int:
    """Insert after the last ente_auth import so the block stays sorted."""
    best = -1
    for index, line in enumerate(lines):
        if line.startswith("import ") and "ente_auth/" in line:
            best = index
        if line.startswith("import ") and line.endswith("'ente_auth.dart';"):
            best = index
    if best == -1:
        for index, line in enumerate(lines):
            if line.startswith("import "):
                best = index
    return best


def insert_import(lines: list[str], line: str) -> bool:
    """Insert a package import in alphabetical order (directives_ordering)."""
    match = IMPORT_RE.match(line)
    if match is None:
        return False
    new_path = match.group(1)
    package_imports: list[tuple[int, str]] = []
    for index, candidate in enumerate(lines):
        other = IMPORT_RE.match(candidate)
        if other and other.group(1).startswith("package:"):
            package_imports.append((index, other.group(1)))
    if not package_imports:
        index = import_anchor_index(lines)
        if index == -1:
            return False
        lines.insert(index + 1, line)
        return True
    for index, path in package_imports:
        if path > new_path:
            lines.insert(index, line)
            return True
    lines.insert(package_imports[-1][0] + 1, line)
    return True


def apply_rule(root: str, rule, dry_run: bool) -> tuple[bool, str]:
    """Returns (changed, status) where status is 'applied' | 'skipped' | 'drift'."""
    path = os.path.join(root, rule.path)
    if not os.path.exists(path):
        return False, "drift:missing file"
    content = read(path)

    if isinstance(rule, Import):
        if rule.line in content:
            return False, "skipped"
        lines = content.split("\n")
        if not insert_import(lines, rule.line):
            return False, "drift:no import block"
        if not dry_run:
            write(path, "\n".join(lines))
        return True, "applied"

    if isinstance(rule, Regex):
        new_content, changes = re.subn(
            rule.pattern, rule.replacement, content, flags=rule.flags
        )
        if changes == 0:
            if not re.search(rule.pattern, content, flags=rule.flags):
                return False, "skipped"
            return False, "drift:pattern"
        if not dry_run:
            write(path, new_content)
        return True, "applied"

    if isinstance(rule, Drop):
        new_content, changes = re.subn(rule.pattern, "", content, flags=rule.flags)
        if changes == 0:
            return False, "skipped"
        if not dry_run:
            write(path, new_content)
        return True, "applied"

    assert isinstance(rule, Replace)
    if rule.new in content:
        return False, "skipped"
    occurrences = content.count(rule.old)
    if occurrences == 0:
        return False, "drift:anchor missing"
    if rule.count == 1 and occurrences > 1:
        return False, f"drift:anchor ambiguous ({occurrences})"
    new_content = content.replace(rule.old, rule.new, rule.count)
    if not dry_run:
        write(path, new_content)
    return True, "applied"


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--root", default=".")
    parser.add_argument("--apply", action="store_true")
    parser.add_argument("--verify", action="store_true")
    parser.add_argument("--diff", action="store_true")
    args = parser.parse_args()

    root = os.path.abspath(args.root)
    if not os.path.isdir(os.path.join(root, AUTH)):
        print(f"not a repo root: {root}")
        return 2

    if not (args.apply or args.verify or args.diff):
        parser.print_help()
        return 2

    drift: list[str] = []
    changed = 0
    for rule in RULES:
        before = None
        path = os.path.join(root, rule.path)
        if args.diff and os.path.exists(path):
            before = read(path)
        did_change, status = apply_rule(root, rule, dry_run=not args.apply)
        if did_change:
            changed += 1
        if args.verify and did_change:
            status = (
                "drift:still present (run --apply)"
                if isinstance(rule, Drop)
                else "drift:missing (run --apply)"
            )
        if status.startswith("drift"):
            drift.append(f"{rule.rule_id}: {status} ({rule.path})")
        if args.apply or args.verify:
            flag = "ok" if status == "skipped" else status
            print(f"[{flag:9}] {rule.rule_id:24} {rule.path}")
        if args.diff and before is not None and did_change:
            after = read(path)
            sys.stdout.writelines(
                difflib.unified_diff(
                    before.splitlines(keepends=True),
                    after.splitlines(keepends=True),
                    fromfile=f"a/{rule.path}",
                    tofile=f"b/{rule.path}",
                )
            )

    if args.apply:
        print(f"\n{changed} rule(s) applied")
    if args.verify and drift:
        print("\nDRIFT DETECTED:")
        for line in drift:
            print(f"  - {line}")
        return 1
    if args.verify:
        print(f"\nall {len(RULES)} rules satisfied")
    return 0


if __name__ == "__main__":
    sys.exit(main())
