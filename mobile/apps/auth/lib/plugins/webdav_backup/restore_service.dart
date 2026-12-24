import 'dart:convert';
import 'dart:typed_data';

import 'package:ente_auth/plugins/webdav_backup/strings.dart';
import 'package:ente_auth/plugins/webdav_backup/webdav_backup.dart';
import 'package:ente_auth/plugins/webdav_backup/webdav_client.dart';
import 'package:ente_auth/src/rust/api/import_api.dart' as rust;
import 'package:ente_auth/ui/settings/data/import/encrypted_ente_import.dart';
import 'package:ente_auth/ui/settings/data/import/import_flow.dart';
import 'package:ente_auth/ui/settings/data/import/import_instruction_sheet.dart';
import 'package:ente_auth/ui/settings/data/import/import_success.dart';
import 'package:ente_auth/ui/settings/data/import/plain_text_import_parser.dart';
import 'package:ente_auth/ui/settings/data/import/rust_import.dart';
import 'package:ente_auth/utils/dialog_util.dart';
import 'package:ente_components/ente_components.dart';
import 'package:ente_lock_screen/local_authentication_service.dart';
import 'package:material_ui/material_ui.dart';

enum BackupKind { encrypted, plainText, html, unknown }

/// Suffixes are useless here: Android rewrites every exported file to `.txt`
/// (upstream saves with `MimeType.text`), so `…encrypted-….json.txt` and
/// `…plaintext-….txt` arrive with the same extension. Decide from content.
BackupKind sniffBackupKind(Uint8List bytes) {
  String text;
  try {
    text = utf8.decode(bytes, allowMalformed: true);
  } catch (_) {
    return BackupKind.unknown;
  }
  final String head = text.trimLeft();
  if (head.startsWith('<') && head.toLowerCase().contains('<html')) {
    return BackupKind.html;
  }
  if (head.startsWith('{')) {
    try {
      final Object? decoded = jsonDecode(text);
      if (decoded is Map &&
          decoded['encryptedData'] is String &&
          decoded['kdfParams'] != null) {
        return BackupKind.encrypted;
      }
    } catch (_) {
      // Not JSON after all; the plain-text probe below still gets a chance.
    }
  }
  if (text.contains('otpauth://')) {
    return BackupKind.plainText;
  }
  return BackupKind.unknown;
}

/// Downloads [entry] and feeds it through the app's own import machinery, so
/// merging, duplicate skipping and the success sheet stay identical.
///
/// Order matters: download → sniff → (reject early if unusable) → face scan →
/// instruction sheet → import. Sniffing needs the bytes, and there is nothing
/// worse than a face scan followed by "this file is not supported", so every
/// rejection happens before the user is asked for anything.
Future<void> restoreBackup(BuildContext context, WebDavEntry entry) async {
  final MauthS s = MauthS.of(context);
  final String time = s.formatTime(entry.modified);

  final progressDialog = createProgressDialog(context, s.downloading);
  Uint8List bytes;
  try {
    await progressDialog.show();
    bytes = await WebDavBackupService.instance.download(entry.name);
    await progressDialog.hide();
  } catch (e) {
    await progressDialog.hide();
    if (!context.mounted) {
      return;
    }
    await showErrorDialog(
      context,
      s.downloadFailed,
      s.describeError(e),
      showContactSupport: false,
    );
    return;
  }
  if (!context.mounted) {
    return;
  }

  // Dry run: nothing below writes anything, so an unusable file is rejected
  // before the face scan and before the "recover to <time>" sheet.
  final BackupKind kind = sniffBackupKind(bytes);
  switch (kind) {
    case BackupKind.encrypted:
      try {
        runRustImport(() => rust.validateEnteBackup(input: bytes));
      } catch (_) {
        if (!context.mounted) {
          return;
        }
        await showErrorDialog(
          context,
          s.restoreFailed,
          s.unsupportedFile,
          showContactSupport: false,
        );
        return;
      }
      break;
    case BackupKind.plainText:
      // Parsed once more after confirmation; a backup file is a few KB.
      final parsed = parsePlainTextImport(
        utf8.decode(bytes, allowMalformed: true),
      );
      if (parsed.isEmpty) {
        await showErrorDialog(
          context,
          s.restoreFailed,
          s.unsupportedFile,
          showContactSupport: false,
        );
        return;
      }
      break;
    case BackupKind.html:
      await showErrorDialog(
        context,
        s.restoreFailed,
        s.htmlNotRestorable,
        showContactSupport: false,
      );
      return;
    case BackupKind.unknown:
      await showErrorDialog(
        context,
        s.restoreFailed,
        s.unsupportedFile,
        showContactSupport: false,
      );
      return;
  }

  final bool authenticated =
      await LocalAuthenticationService.instance.requestLocalAuthentication(
    context,
    s.restoreAuthReason,
  );
  if (!authenticated || !context.mounted) {
    return;
  }

  final ImportInstructionResult? confirmed = await showImportInstructionSheet(
    context: context,
    title: s.restoreTitle,
    cancelLabel: s.cancel,
    semanticsIdentifier: 'mauth_restore_instruction',
    content: _RestoreInstruction(s: s, time: time),
    actions: <ImportInstructionAction>[
      ImportInstructionAction(
        label: s.ok,
        result: ImportInstructionResult.primary,
      ),
    ],
  );
  if (confirmed != ImportInstructionResult.primary || !context.mounted) {
    return;
  }

  switch (kind) {
    case BackupKind.encrypted:
      // Upstream helper: asks for the password, retries on a wrong one and
      // shows the import-success sheet itself.
      await decryptExportData(context, bytes);
      break;
    case BackupKind.plainText:
      final codes = parsePlainTextImport(
        utf8.decode(bytes, allowMalformed: true),
      );
      final int count = await saveImportedCodes(codes);
      if (!context.mounted) {
        return;
      }
      await importSuccessDialog(context, count);
      break;
    case BackupKind.html:
    case BackupKind.unknown:
      // Already rejected by the dry run above.
      break;
  }
}

class _RestoreInstruction extends StatelessWidget {
  const _RestoreInstruction({required this.s, required this.time});

  final MauthS s;
  final String time;

  @override
  Widget build(BuildContext context) {
    final colors = context.componentColors;
    final TextStyle body = TextStyles.body.copyWith(color: colors.textBase);
    final TextStyle muted = TextStyles.body.copyWith(color: colors.textLight);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(s.restoreInstruction(time), style: body),
        const SizedBox(height: Spacing.lg),
        Text(s.restoreRulesTitle, style: body),
        const SizedBox(height: Spacing.sm),
        _rule(muted, s.restoreRuleMerge),
        _rule(muted, s.restoreRuleDuplicate),
        _rule(muted, s.restoreRuleSameName),
      ],
    );
  }

  Widget _rule(TextStyle style, String text) {
    return Padding(
      padding: const EdgeInsets.only(bottom: Spacing.sm),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text('· ', style: style),
          Expanded(child: Text(text, style: style)),
        ],
      ),
    );
  }
}
