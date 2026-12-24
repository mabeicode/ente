import 'dart:convert';

import 'package:ente_auth/plugins/webdav_backup/backup_payload.dart';
import 'package:ente_auth/plugins/webdav_backup/strings.dart';
import 'package:ente_auth/plugins/webdav_backup/webdav_backup.dart';
import 'package:ente_auth/plugins/webdav_backup/webdav_config.dart';
import 'package:ente_auth/utils/dialog_util.dart';
import 'package:ente_auth/utils/toast_util.dart';
// ButtonAction lives in button_widget.dart, not in models/button_result.dart.
import 'package:ente_ui/components/buttons/button_widget.dart';
import 'package:ente_ui/components/buttons/models/button_result.dart';
import 'package:material_ui/material_ui.dart';

/// A one-shot request to divert the next export away from the share sheet.
///
/// The backup button queues a sink and then calls the upstream
/// `handleExportClick`. Right after the biometric prompt passes, the export
/// code calls [consume] once: if a sink came back it is used instead of the
/// stock share sheet, otherwise the stock flow continues untouched.
abstract class MauthExportSink {
  Future<void> deliver(
    BuildContext context,
    String fileName,
    String extension,
    String fileContent,
  );

  static MauthExportSink? _pending;

  static void queue(MauthExportSink sink) {
    _pending = sink;
  }

  /// Takes the queued sink, if any. Clears it so a second export cannot reuse
  /// a stale request.
  static MauthExportSink? consume() {
    final MauthExportSink? sink = _pending;
    _pending = null;
    return sink;
  }

  /// Must run in a `finally` block: a cancelled export must not leave the
  /// request queued for the next, unrelated export from settings.
  static void clear() {
    _pending = null;
  }
}

class WebDavExportSink implements MauthExportSink {
  const WebDavExportSink();

  @override
  Future<void> deliver(
    BuildContext context,
    String fileName,
    String extension,
    String fileContent,
  ) async {
    final MauthS s = MauthS.of(context);
    if (fileContent.trim().isEmpty) {
      await showErrorDialog(
        context,
        s.backupFailed,
        s.emptyCodes,
        showContactSupport: false,
      );
      return;
    }

    final WebDavConfig config = await WebDavStore.instance.load();
    if (!config.isConfigured) {
      if (!context.mounted) {
        return;
      }
      await showErrorDialog(
        context,
        s.backupFailed,
        s.notConfigured,
        showContactSupport: false,
      );
      return;
    }

    final String name = '$fileName.$extension';
    final String size = s.fileSize(utf8.encode(fileContent).length);

    // The biometric prompt is still animating out when we get here.
    await Future<void>.delayed(const Duration(milliseconds: 400));
    if (!context.mounted) {
      return;
    }
    final ButtonResult? confirm = await showChoiceDialog(
      context,
      title: s.uploadTitle,
      body: s.uploadBody(name, size),
      firstButtonLabel: s.ok,
      secondButtonLabel: s.cancel,
    );
    if (confirm?.action != ButtonAction.first || !context.mounted) {
      return;
    }

    try {
      await WebDavBackupService.instance.upload(
        BackupPayload(
          fileName: name,
          content: fileContent,
          mimeType: BackupPayload.mimeForExtension(extension),
        ),
      );
      if (!context.mounted) {
        return;
      }
      showToast(context, s.backupDone(name));
    } catch (e) {
      if (!context.mounted) {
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
}
