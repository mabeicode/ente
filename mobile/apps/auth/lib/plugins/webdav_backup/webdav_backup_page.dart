import 'package:ente_auth/core/configuration.dart';
import 'package:ente_auth/plugins/webdav_backup/backup_payload.dart';
import 'package:ente_auth/plugins/webdav_backup/strings.dart';
import 'package:ente_auth/plugins/webdav_backup/webdav_backup.dart';
import 'package:ente_auth/plugins/webdav_backup/webdav_client.dart';
import 'package:ente_auth/plugins/webdav_backup/webdav_config.dart';
import 'package:ente_auth/ui/settings/components/auth_settings_navigation.dart';
import 'package:ente_auth/ui/settings/components/auth_settings_page_scaffold.dart';
import 'package:ente_auth/utils/dialog_util.dart';
import 'package:ente_auth/utils/toast_util.dart';
import 'package:ente_components/ente_components.dart';
import 'package:ente_ui/components/buttons/button_widget.dart';
import 'package:ente_ui/components/buttons/models/button_result.dart';
import 'package:ente_ui/components/buttons/models/button_type.dart';
import 'package:material_ui/material_ui.dart';

class WebDavBackupPage extends StatefulWidget {
  const WebDavBackupPage({super.key});

  @override
  State<WebDavBackupPage> createState() => _WebDavBackupPageState();
}

class _WebDavBackupPageState extends State<WebDavBackupPage> {
  WebDavConfig _config = const WebDavConfig(
    url: '',
    username: '',
    password: '',
    directory: WebDavStore.defaultDirectory,
  );
  String _lastBackup = '';
  bool _loaded = false;
  bool _testing = false;
  bool _backingUp = false;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  Future<void> _reload() async {
    final WebDavConfig config = await WebDavStore.instance.load();
    final String last = await WebDavStore.instance.lastBackup() ?? '';
    if (!mounted) {
      return;
    }
    setState(() {
      _config = config;
      _lastBackup = last;
      _loaded = true;
    });
  }

  Future<void> _edit({
    required String title,
    required String initialValue,
    required bool isPassword,
    required Future<void> Function(String) onSave,
  }) async {
    final MauthS s = MauthS.of(context);
    await showTextInputDialog(
      context,
      title: title,
      submitButtonLabel: s.save,
      hintText: title,
      initialValue: initialValue,
      isPasswordInput: isPassword,
      alwaysShowSuccessState: false,
      onSubmit: (String value) async {
        await onSave(value.trim());
      },
    );
    if (!mounted) {
      return;
    }
    await _reload();
  }

  Future<void> _test() async {
    final MauthS s = MauthS.of(context);
    if (!_config.isConfigured) {
      showToast(context, s.notConfigured);
      return;
    }
    setState(() => _testing = true);
    try {
      await WebDavBackupService.instance.testConnection();
      if (!mounted) {
        return;
      }
      showToast(context, s.connected);
    } catch (e) {
      if (!mounted) {
        return;
      }
      await showErrorDialog(context, s.connectionFailed, _describe(e));
    } finally {
      if (mounted) {
        setState(() => _testing = false);
      }
    }
  }

  Future<void> _backup(BackupFormat format) async {
    final MauthS s = MauthS.of(context);
    if (!_config.isConfigured) {
      showToast(context, s.notConfigured);
      return;
    }
    String? password;
    if (format == BackupFormat.encrypted) {
      password = await _passwordForBackup();
      if (password == null) {
        return;
      }
    }
    if (!mounted) {
      return;
    }
    setState(() => _backingUp = true);
    try {
      final BackupPayload payload = await buildBackupPayload(
        format: format,
        context: context,
        password: password,
      );
      final String name = await WebDavBackupService.instance.upload(payload);
      if (!mounted) {
        return;
      }
      showToast(context, s.backupDone(name));
      await _reload();
    } catch (e) {
      if (!mounted) {
        return;
      }
      final String message =
          e is EmptyCodesException ? s.emptyCodes : _describe(e);
      await showErrorDialog(context, s.backupFailed, message);
    } finally {
      if (mounted) {
        setState(() => _backingUp = false);
      }
    }
  }

  Future<String?> _passwordForBackup() async {
    final MauthS s = MauthS.of(context);
    final String? existing = await Configuration.instance.getBackupPassword();
    if (existing != null && existing.isNotEmpty) {
      return existing;
    }
    if (!mounted) {
      return null;
    }
    String? result;
    await showTextInputDialog(
      context,
      title: s.encryptTitle,
      body: s.encryptBody,
      submitButtonLabel: s.ok,
      hintText: s.password,
      isPasswordInput: true,
      alwaysShowSuccessState: false,
      onSubmit: (String value) async {
        if (value.length < 4) {
          if (mounted) {
            showToast(context, s.passwordTooShort);
          }
          return;
        }
        result = value;
        await Configuration.instance.setBackupPassword(value);
      },
    );
    return result;
  }

  String _describe(Object error) {
    final MauthS s = MauthS.of(context);
    if (error is WebDavException) {
      final int? statusCode = error.statusCode;
      if (statusCode != null) {
        return s.httpError(statusCode);
      }
      return error.message;
    }
    return error.toString();
  }

  @override
  Widget build(BuildContext context) {
    final MauthS s = MauthS.of(context);
    return AuthSettingsPageScaffold(
      title: s.title,
      children: _loaded
          ? _children(context, s)
          : const <Widget>[
              Padding(
                padding: EdgeInsets.all(Spacing.xxl),
                child: Center(child: CircularProgressIndicator()),
              ),
            ],
    );
  }

  List<Widget> _children(BuildContext context, MauthS s) {
    return <Widget>[
      MenuGroupComponent(
        showDividers: true,
        dividerPadding: const EdgeInsets.only(left: Spacing.lg),
        items: <Widget>[
          SettingsItem(
            title: s.serverUrl,
            subtitle: _config.url.isEmpty ? s.notSet : _config.url,
            subtitleMaxLines: 2,
            onTap: () => _edit(
              title: s.serverUrl,
              initialValue: _config.url,
              isPassword: false,
              onSave: WebDavStore.instance.setUrl,
            ),
          ),
          SettingsItem(
            title: s.username,
            subtitle: _config.username.isEmpty ? s.notSet : _config.username,
            onTap: () => _edit(
              title: s.username,
              initialValue: _config.username,
              isPassword: false,
              onSave: WebDavStore.instance.setUsername,
            ),
          ),
          SettingsItem(
            title: s.password,
            subtitle: _config.password.isEmpty ? s.notSet : '••••••••',
            onTap: () => _edit(
              title: s.password,
              initialValue: '',
              isPassword: true,
              onSave: WebDavStore.instance.setPassword,
            ),
          ),
          SettingsItem(
            title: s.directory,
            subtitle: _config.directory,
            onTap: () => _edit(
              title: s.directory,
              initialValue: _config.directory,
              isPassword: false,
              onSave: WebDavStore.instance.setDirectory,
            ),
          ),
        ],
      ),
      const SizedBox(height: Spacing.sm),
      MenuGroupComponent(
        items: <Widget>[
          SettingsItem(
            title: s.testConnection,
            showChevron: false,
            showOnlyLoadingState: true,
            onTap: _testing ? null : _test,
          ),
        ],
      ),
      const SizedBox(height: Spacing.xl),
      MenuGroupComponent(
        showDividers: true,
        dividerPadding: const EdgeInsets.only(left: Spacing.lg),
        items: <Widget>[
          SettingsItem(
            title: s.encrypted,
            subtitle: _lastBackup.isEmpty ? s.encryptedNote : _lastBackup,
            subtitleMaxLines: 2,
            showChevron: false,
            showOnlyLoadingState: true,
            onTap: _backingUp ? null : () => _backup(BackupFormat.encrypted),
          ),
          SettingsItem(
            title: s.plainText,
            showChevron: false,
            showOnlyLoadingState: true,
            onTap: _backingUp ? null : () => _backup(BackupFormat.plainText),
          ),
          SettingsItem(
            title: s.plainHtml,
            showChevron: false,
            showOnlyLoadingState: true,
            onTap: _backingUp ? null : () => _backup(BackupFormat.html),
          ),
        ],
      ),
      const SizedBox(height: Spacing.sm),
      MenuGroupComponent(
        items: <Widget>[
          SettingsItem(
            title: s.manageFiles,
            onTap: () =>
                pushAuthSettingsPage(context, const WebDavFilesPage()),
          ),
        ],
      ),
      const SizedBox(height: Spacing.xl),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: Spacing.md),
        child: Text(
          s.localOnlyNote,
          style: TextStyles.mini.copyWith(
            color: context.componentColors.textLight,
          ),
        ),
      ),
    ];
  }
}

class WebDavFilesPage extends StatefulWidget {
  const WebDavFilesPage({super.key});

  @override
  State<WebDavFilesPage> createState() => _WebDavFilesPageState();
}

class _WebDavFilesPageState extends State<WebDavFilesPage> {
  late Future<List<WebDavEntry>> _future;

  @override
  void initState() {
    super.initState();
    _future = WebDavBackupService.instance.list();
  }

  Future<void> _confirmDelete(WebDavEntry entry) async {
    final MauthS s = MauthS.of(context);
    final ButtonResult? result = await showChoiceDialog(
      context,
      title: s.delete,
      body: s.deleteConfirm(entry.name),
      firstButtonLabel: s.delete,
      secondButtonLabel: s.cancel,
      isCritical: true,
    );
    if (result?.action != ButtonAction.first) {
      return;
    }
    try {
      await WebDavBackupService.instance.delete(entry.name);
      if (!mounted) {
        return;
      }
      showToast(context, s.deleted);
      setState(() {
        _future = WebDavBackupService.instance.list();
      });
    } catch (e) {
      if (!mounted) {
        return;
      }
      await showErrorDialog(context, s.backupFailed, e.toString());
    }
  }

  @override
  Widget build(BuildContext context) {
    final MauthS s = MauthS.of(context);
    return AuthSettingsPageScaffold(
      title: s.manageFiles,
      children: <Widget>[
        FutureBuilder<List<WebDavEntry>>(
          future: _future,
          builder: (
            BuildContext context,
            AsyncSnapshot<List<WebDavEntry>> snapshot,
          ) {
            if (snapshot.connectionState == ConnectionState.waiting) {
              return const Padding(
                padding: EdgeInsets.all(Spacing.xxl),
                child: Center(child: CircularProgressIndicator()),
              );
            }
            if (snapshot.hasError) {
              return Padding(
                padding: const EdgeInsets.all(Spacing.md),
                child: Text(snapshot.error.toString()),
              );
            }
            final List<WebDavEntry> entries =
                snapshot.data ?? const <WebDavEntry>[];
            if (entries.isEmpty) {
              return Padding(
                padding: const EdgeInsets.all(Spacing.md),
                child: Text(s.noFiles),
              );
            }
            return MenuGroupComponent(
              showDividers: true,
              dividerPadding: const EdgeInsets.only(left: Spacing.lg),
              items: <Widget>[
                for (final WebDavEntry entry in entries)
                  SettingsItem(
                    title: entry.name,
                    showChevron: false,
                    onTap: () => _confirmDelete(entry),
                  ),
              ],
            );
          },
        ),
      ],
    );
  }
}
