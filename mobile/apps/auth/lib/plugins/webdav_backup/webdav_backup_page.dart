import 'package:ente_auth/plugins/webdav_backup/export_sink.dart';
import 'package:ente_auth/plugins/webdav_backup/restore_service.dart';
import 'package:ente_auth/plugins/webdav_backup/strings.dart';
import 'package:ente_auth/plugins/webdav_backup/webdav_backup.dart';
import 'package:ente_auth/plugins/webdav_backup/webdav_client.dart';
import 'package:ente_auth/plugins/webdav_backup/webdav_config.dart';
import 'package:ente_auth/ui/components/dialog_widget.dart';
import 'package:ente_auth/ui/settings/components/auth_settings_navigation.dart';
import 'package:ente_auth/ui/settings/components/auth_settings_page_scaffold.dart';
import 'package:ente_auth/ui/settings/data/export_widget.dart';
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
  bool _probing = false;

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
      showToast(context, s.connectedWritable);
    } catch (e) {
      if (!mounted) {
        return;
      }
      await showErrorDialog(
        context,
        s.connectionFailed,
        s.describeError(e),
        showContactSupport: false,
      );
    } finally {
      if (mounted) {
        setState(() => _testing = false);
      }
    }
  }

  /// Reuses the whole upstream export flow (format sheet, password, then the
  /// biometric prompt) and only takes over after the face check: the queued
  /// sink receives the exact bytes upstream would have shared.
  ///
  /// The read-write probe runs *before* the queue, so a wrong address or a
  /// read-only account fails here — no format sheet, no password, no face
  /// check, nothing half-done.
  Future<void> _beginBackup() async {
    final MauthS s = MauthS.of(context);
    if (!_config.isConfigured) {
      showToast(context, s.notConfigured);
      return;
    }
    if (_backingUp) {
      return;
    }
    setState(() {
      _backingUp = true;
      _probing = true;
    });
    try {
      await WebDavBackupService.instance.testConnection();
    } catch (e) {
      if (mounted) {
        setState(() {
          _backingUp = false;
          _probing = false;
        });
        await showErrorDialog(
          context,
          s.connectionFailed,
          s.describeError(e),
          showContactSupport: false,
        );
      }
      return;
    }
    if (!mounted) {
      return;
    }
    setState(() => _probing = false);
    MauthExportSink.queue(const WebDavExportSink());
    try {
      await handleExportClick(context);
    } finally {
      // A cancelled format sheet or a failed face check must not leave the
      // request queued for the next, unrelated export.
      MauthExportSink.clear();
      if (mounted) {
        setState(() => _backingUp = false);
      }
      await _reload();
    }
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
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: Spacing.md),
        child: ButtonComponent(
          label: _probing ? s.checkingConnection : s.backup,
          isDisabled: _backingUp,
          shouldShowSuccessState: false,
          onTap: _beginBackup,
        ),
      ),
      if (_lastBackup.isNotEmpty) ...<Widget>[
        const SizedBox(height: Spacing.sm),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: Spacing.md),
          child: Text(
            '${s.lastBackup} · $_lastBackup',
            style: TextStyles.mini.copyWith(
              color: context.componentColors.textLight,
            ),
          ),
        ),
      ],
      const SizedBox(height: Spacing.xl),
      MenuGroupComponent(
        items: <Widget>[
          SettingsItem(
            title: s.backupFiles,
            subtitle: _lastBackup.isEmpty ? null : _lastBackup,
            subtitleMaxLines: 2,
            onTap: () => pushAuthSettingsPage(
              context,
              const WebDavFilesPage(),
            ),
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
  static const int pageSize = 20;

  List<WebDavEntry> _entries = const <WebDavEntry>[];
  Object? _error;
  bool _loading = true;
  int _visible = pageSize;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final List<WebDavEntry> entries =
          await WebDavBackupService.instance.list();
      if (!mounted) {
        return;
      }
      setState(() {
        _entries = entries;
        _visible = pageSize;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) {
        return;
      }
      setState(() {
        _error = e;
        _loading = false;
      });
    }
  }

  String _meta(MauthS s, WebDavEntry entry) {
    final String size = entry.size == null ? '—' : s.fileSize(entry.size!);
    return '$size · ${s.formatTime(entry.modified)}';
  }

  Future<void> _openActions(WebDavEntry entry) async {
    final MauthS s = MauthS.of(context);
    final ButtonResult? result = await showDialogWidget(
      context: context,
      title: entry.name,
      body: _meta(s, entry),
      alwaysShowCloseButton: true,
      buttons: <ButtonWidget>[
        ButtonWidget(
          buttonType: ButtonType.primary,
          labelText: s.restore,
          isInAlert: true,
          buttonSize: ButtonSize.large,
          buttonAction: ButtonAction.first,
        ),
        ButtonWidget(
          buttonType: ButtonType.critical,
          labelText: s.delete,
          isInAlert: true,
          buttonSize: ButtonSize.large,
          buttonAction: ButtonAction.second,
        ),
      ],
    );
    if (!mounted || result?.action == null) {
      return;
    }
    if (result!.action == ButtonAction.first) {
      final ButtonResult? confirm = await showChoiceDialog(
        context,
        title: s.restoreTitle,
        body: s.restoreConfirm(entry.name),
        firstButtonLabel: s.ok,
        secondButtonLabel: s.cancel,
      );
      if (confirm?.action != ButtonAction.first || !mounted) {
        return;
      }
      await restoreBackup(context, entry);
      await _load();
      return;
    }
    if (result.action == ButtonAction.second) {
      await _confirmDelete(entry);
    }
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
    if (result?.action != ButtonAction.first || !mounted) {
      return;
    }
    try {
      await WebDavBackupService.instance.delete(entry.name);
      if (!mounted) {
        return;
      }
      showToast(context, s.deleted);
      await _load();
    } catch (e) {
      if (!mounted) {
        return;
      }
      await showErrorDialog(
        context,
        s.backupFailed,
        s.describeError(e),
        showContactSupport: false,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final MauthS s = MauthS.of(context);
    return AuthSettingsPageScaffold(
      title: s.backupFiles,
      children: <Widget>[..._body(context, s)],
    );
  }

  List<Widget> _body(BuildContext context, MauthS s) {
    if (_loading) {
      return const <Widget>[
        Padding(
          padding: EdgeInsets.all(Spacing.xxl),
          child: Center(child: CircularProgressIndicator()),
        ),
      ];
    }
    if (_error != null) {
      return <Widget>[
        Padding(
          padding: const EdgeInsets.all(Spacing.md),
          child: Text(s.describeError(_error!)),
        ),
        MenuGroupComponent(
          items: <Widget>[
            SettingsItem(title: s.testConnection, onTap: _load),
          ],
        ),
      ];
    }
    if (_entries.isEmpty) {
      return <Widget>[
        Padding(
          padding: const EdgeInsets.all(Spacing.md),
          child: Text(s.noFiles),
        ),
      ];
    }
    final int remaining = _entries.length - _visible;
    return <Widget>[
      MenuGroupComponent(
        showDividers: true,
        dividerPadding: const EdgeInsets.only(left: Spacing.lg),
        items: <Widget>[
          for (final WebDavEntry entry in _entries.take(_visible))
            SettingsItem(
              title: entry.name,
              subtitle: _meta(s, entry),
              showChevron: false,
              onTap: () => _openActions(entry),
            ),
        ],
      ),
      if (remaining > 0) ...<Widget>[
        const SizedBox(height: Spacing.sm),
        MenuGroupComponent(
          items: <Widget>[
            SettingsItem(
              title: s.loadMore(remaining),
              showChevron: false,
              onTap: () => setState(() => _visible += pageSize),
            ),
          ],
        ),
      ],
    ];
  }
}
