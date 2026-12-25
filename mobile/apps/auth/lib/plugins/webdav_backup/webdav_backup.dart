import 'dart:typed_data';

import 'package:ente_auth/plugins/webdav_backup/backup_payload.dart';
import 'package:ente_auth/plugins/webdav_backup/webdav_client.dart';
import 'package:ente_auth/plugins/webdav_backup/webdav_config.dart';

class WebDavBackupService {
  WebDavBackupService._();

  static final WebDavBackupService instance = WebDavBackupService._();

  Future<WebDavConfig> loadConfig() => WebDavStore.instance.load();

  Future<WebDavClient> _client() async {
    final WebDavConfig resolved = await loadConfig();
    if (!resolved.isConfigured) {
      throw const WebDavException('not configured');
    }
    return WebDavClient(
      baseUrl: resolved.url,
      username: resolved.username,
      password: resolved.password,
      directory: resolved.directory,
    );
  }

  /// One real read-write round trip. Both the "Test connection" row and the
  /// pre-flight check before a backup use this, so there is only ever one
  /// definition of "this server works".
  Future<void> testConnection() async {
    final WebDavClient client = await _client();
    await client.probe();
  }

  Future<String> upload(BackupPayload payload) async {
    final WebDavClient client = await _client();
    await client.ensureDirectory();
    final int bytes = await client.put(
      payload.fileName,
      payload.content,
      payload.mimeType,
    );
    final int kb = (bytes / 1024).ceil();
    await WebDavStore.instance.setLastBackup('${payload.fileName} · $kb KB');
    return payload.fileName;
  }

  Future<List<WebDavEntry>> list() async {
    final WebDavClient client = await _client();
    return client.list();
  }

  Future<Uint8List> download(String name) async {
    final WebDavClient client = await _client();
    return client.download(name);
  }

  Future<void> delete(String name) async {
    final WebDavClient client = await _client();
    await client.delete(name);
  }
}
