import 'package:ente_components/ente_components.dart';
// `HugeIcons` is not re-exported by ente_components.dart.
import 'package:ente_components/hugeicons.dart';
import 'package:material_ui/material_ui.dart';
import 'package:package_info_plus/package_info_plus.dart';

/// Read-only version row that replaces the About entry in settings.
///
/// `PackageInfo.fromPlatform()` is async, so a `FutureBuilder` keeps the whole
/// thing in one widget instead of threading a `Future` through the settings
/// page builder. No onTap, no network, no update check.
///
/// The icon is the one the About row used, so the row still looks like the
/// entry it replaced — only the behaviour changed.
class MauthVersionItem extends StatelessWidget {
  const MauthVersionItem({super.key});

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<PackageInfo>(
      future: PackageInfo.fromPlatform(),
      builder: (
        BuildContext context,
        AsyncSnapshot<PackageInfo> snapshot,
      ) {
        final PackageInfo? info = snapshot.data;
        final String title = info == null
            ? 'MAuth'
            : 'MAuth ${info.version} (${info.buildNumber})';
        return SettingsItem(
          title: title,
          icon: HugeIcons.strokeRoundedInformationCircle,
          showChevron: false,
          semanticsIdentifier: 'auth_settings_version',
        );
      },
    );
  }
}
