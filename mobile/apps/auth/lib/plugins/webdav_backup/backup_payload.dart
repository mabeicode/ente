import 'dart:convert';

import 'package:ente_auth/models/export/ente.dart';
import 'package:ente_auth/store/code_store.dart';
import 'package:ente_auth/ui/settings/data/html_export.dart';
import 'package:ente_crypto_api/ente_crypto_api.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

enum BackupFormat { encrypted, plainText, html }

class BackupPayload {
  const BackupPayload({
    required this.fileName,
    required this.content,
    required this.mimeType,
  });

  final String fileName;
  final String content;
  final String mimeType;
}

class EmptyCodesException implements Exception {
  const EmptyCodesException();
}

/// Builds the same three payloads the built-in export produces, so a file
/// uploaded here can be restored through the app's own import screen.
Future<BackupPayload> buildBackupPayload({
  required BackupFormat format,
  BuildContext? context,
  String? password,
}) async {
  final String stamp = DateFormat('yyyyMMdd-HHmmss').format(DateTime.now());
  switch (format) {
    case BackupFormat.encrypted:
      final String content = await _buildEncryptedPayload(password ?? '');
      return BackupPayload(
        fileName: 'mauth-backup-encrypted-$stamp.json',
        content: content,
        mimeType: 'application/json',
      );
    case BackupFormat.plainText:
      final String content = await _buildPlainTextPayload();
      return BackupPayload(
        fileName: 'mauth-backup-plaintext-$stamp.txt',
        content: content,
        mimeType: 'text/plain',
      );
    case BackupFormat.html:
      if (context == null) {
        throw const FormatException('context is required for HTML export');
      }
      final String content = await generateHtml(context);
      return BackupPayload(
        fileName: 'mauth-backup-plain-$stamp.html',
        content: content,
        mimeType: 'text/html',
      );
  }
}

/// Mirrors `_getAuthDataForExport` in the upstream export widget.
Future<String> _buildPlainTextPayload() async {
  final allCodes = await CodeStore.instance.getAllCodes();
  final buffer = StringBuffer();
  for (final code in allCodes) {
    if (code.hasError) {
      continue;
    }
    buffer.write(
      '${code.rawData.replaceAll('algorithm=Algorithm.', 'algorithm=').replaceAll(',', '%2C')}\n',
    );
  }
  final String data = buffer.toString();
  if (data.trim().isEmpty) {
    throw const EmptyCodesException();
  }
  return data;
}

/// Mirrors `_buildEncryptedPayload` in `local_backup_service.dart`.
Future<String> _buildEncryptedPayload(String password) async {
  final String rawContent = await CodeStore.instance.getCodesForExport();
  final cleanedLines = rawContent
      .split('\n')
      .map((String line) {
        if (line.trim().isEmpty) {
          return null;
        }
        if (line.startsWith('"') && line.endsWith('"')) {
          return jsonDecode(line) as String;
        }
        return line;
      })
      .whereType<String>()
      .toList();

  final String plainTextContent = cleanedLines.join('\n');
  if (plainTextContent.trim().isEmpty) {
    throw const EmptyCodesException();
  }

  final kekSalt = CryptoUtil.getSaltToDeriveKey();
  final derivedKeyResult = await CryptoUtil.deriveSensitiveKey(
    utf8.encode(password),
    kekSalt,
  );

  final encResult = await CryptoUtil.encryptData(
    utf8.encode(plainTextContent),
    derivedKeyResult.key,
  );

  final data = EnteAuthExport(
    version: 1,
    encryptedData: CryptoUtil.bin2base64(encResult.encryptedData!),
    encryptionNonce: CryptoUtil.bin2base64(encResult.header!),
    kdfParams: KDFParams(
      memLimit: derivedKeyResult.memLimit,
      opsLimit: derivedKeyResult.opsLimit,
      salt: CryptoUtil.bin2base64(kekSalt),
    ),
  );

  return jsonEncode(data.toJson());
}
