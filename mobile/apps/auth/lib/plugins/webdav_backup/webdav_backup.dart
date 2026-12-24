import 'package:ente_auth/plugins/webdav_backup/backup_payload.dart';
import 'package:ente_auth/plugins/webdav_backup/webdav_client.dart';
import 'package:ente_auth/plugins/webdav_backup/webdav_config.dart';
import 'package:material_ui/material_ui.dart';

class WebDavBackupService {
  WebDavBackupService._();

  static final WebDavBackupService instance = WebDavBackupService._();

  Future<WebDavConfig> _loadConfig() => WebDavStore.instance.load();

  Future<WebDavClient> _client({WebDavConfig? config}) async {
    final WebDavConfig resolved = config ?? await _loadConfig();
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

  Future<void> testConnection() async {
    final WebDavClient client = await _client();
    await client.test();
    await client.ensureDirectory();
  }

  Future<String> backup({
    required BackupFormat format,
    BuildContext? context,
    String? password,
  }) async {
    final WebDavClient client = await _client();
    final BackupPayload payload = await buildBackupPayload(
      format: format,
      context: context,
      password: password,
    );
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

  Future<void> delete(String name) async {
    final WebDavClient client = await _client();
    await client.delete(name);
  }
}
