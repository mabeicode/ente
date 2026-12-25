import 'package:ente_auth/plugins/webdav_backup/webdav_client.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

/// Tiny bilingual string table.
///
/// MAuth deliberately avoids touching the ARB / l10n pipeline: new strings
/// live here so that upstream translation churn never conflicts.
class MauthS {
  const MauthS(this.isZh);

  final bool isZh;

  static MauthS of(BuildContext context) {
    final String code = Localizations.localeOf(context).languageCode;
    return MauthS(code == 'zh');
  }

  String pick(String zh, String en) => isZh ? zh : en;

  String get title => pick('WebDAV 备份', 'WebDAV backup');
  String get subtitle => pick(
        '把验证码备份到你自己的 WebDAV 服务器',
        'Back up your codes to your own WebDAV server',
      );
  String get serverUrl => pick('服务器地址', 'Server URL');
  String get serverUrlHint => pick(
        'https://nas.local:5006/dav',
        'https://nas.local:5006/dav',
      );
  String get username => pick('用户名', 'Username');
  String get password => pick('密码', 'Password');
  String get directory => pick('目标目录', 'Folder');
  String get directoryHint => pick('/mauth', '/mauth');
  String get notSet => pick('未设置', 'Not set');
  String get testConnection => pick('测试连接', 'Test connection');
  String get backup => pick('备份', 'Back up');
  String get save => pick('保存', 'Save');
  String get ok => pick('确定', 'OK');
  String get cancel => pick('取消', 'Cancel');
  String get delete => pick('删除', 'Delete');
  String get restore => pick('恢复', 'Restore');
  String get connectedWritable => pick(
        '连接成功，已验证可读写',
        'Connected — read and write verified',
      );
  String get checkingConnection => pick(
        '正在检查连接…',
        'Checking the connection…',
      );
  String get connectionFailed => pick('连接失败', 'Connection failed');
  String get backupFailed => pick('备份失败', 'Backup failed');
  String backupDone(String name) => pick('已上传 $name', 'Uploaded $name');
  String get lastBackup => pick('上次备份', 'Last backup');
  String get backupFiles => pick('备份文件', 'Backup files');
  String get noFiles => pick('服务器上还没有备份文件', 'No backups on the server yet');
  String get loading => pick('加载中…', 'Loading…');
  String get passwordTooShort => pick('口令至少 4 位', 'At least 4 characters');
  String get notConfigured => pick(
        '请先填写服务器地址、用户名和密码',
        'Fill in the URL, username and password first',
      );
  String get emptyCodes => pick('没有可备份的验证码', 'No codes to back up');
  String get localOnlyNote => pick(
        '本版本不联网：除你填的这台 WebDAV 服务器外，App 不会向任何地址发送请求。',
        'This build is offline by design: apart from your own WebDAV server '
            'the app sends no requests at all.',
      );
  String get shareUnsupported => pick(
        '本地版不支持分享链接（链接会经过第三方站点），请用二维码或复制',
        'Link sharing is disabled in this build; use the QR code or copy',
      );
  String deleteConfirm(String name) =>
      pick('从服务器删除 $name？此操作不可撤销。', 'Delete $name from the server?');
  String get deleted => pick('已删除', 'Deleted');

  // --- upload -------------------------------------------------------------
  String get uploadTitle => pick('上传到 WebDAV', 'Upload to WebDAV');
  String uploadBody(String name, String size) => pick(
        '把 $name（$size）上传到 WebDAV 服务器？',
        'Upload $name ($size) to your WebDAV server?',
      );

  // --- restore ------------------------------------------------------------
  String get restoreTitle => pick('恢复备份', 'Restore backup');
  String get restoreAuthReason =>
      pick('恢复备份需要验证身份', 'Authenticate to restore a backup');
  String restoreConfirm(String name) => pick(
        '从 $name 恢复？现有验证码不会被删除。',
        'Restore from $name? Your existing codes are kept.',
      );
  String restoreInstruction(String time) =>
      pick('导入文件：恢复到 $time', 'Import file: restore to $time');
  String get restoreRulesTitle => pick('恢复规则', 'How restore works');
  String get restoreRuleMerge => pick(
        '与现有验证码合并，不会删除任何已有条目',
        'Merged with your existing codes, nothing is deleted',
      );
  String get restoreRuleDuplicate => pick(
        '完全相同的条目会跳过，不会重复',
        'Identical entries are skipped, never duplicated',
      );
  String get restoreRuleSameName => pick(
        '同名但内容不同的条目会新增一条，原有条目保持不变',
        'A same-name entry with different content is added as a new item',
      );
  String get downloading => pick('正在下载…', 'Downloading…');
  String get restoreFailed => pick('恢复失败', 'Restore failed');
  String get htmlNotRestorable => pick(
        '这是 HTML 导出文件，只能看不能恢复。请选择加密 JSON 或纯文本备份。',
        'That is an HTML export, which can only be viewed. Pick an encrypted '
            'JSON or a plain-text backup instead.',
      );
  String get unsupportedFile => pick(
        '无法识别的备份文件，暂不支持恢复',
        'Unrecognised backup file, cannot be restored',
      );
  String get downloadFailed => pick('下载失败', 'Download failed');

  // --- file list ----------------------------------------------------------
  String loadMore(int remaining) =>
      pick('再显示 $remaining 个', 'Show $remaining more');
  String get timeUnknown => pick('时间未知', 'Time unknown');

  String httpError(int status) {
    switch (status) {
      case 401:
        return pick('用户名或密码错误', 'Wrong username or password');
      case 403:
        return pick('该账号无权访问这个目录', 'This account may not access that folder');
      case 404:
        return pick('目录不存在', 'Folder does not exist');
      case 405:
        return pick('服务器不支持该操作', 'The server does not support this action');
      case 409:
        return pick('父目录不存在', 'Parent folder is missing');
      case 507:
        return pick('服务器空间不足', 'Not enough space on the server');
      default:
        return pick('服务器返回 $status', 'Server returned $status');
    }
  }

  /// HTTP status first, raw message only when the server never answered.
  String describeError(Object error) {
    if (error is WebDavException) {
      if (error.message == WebDavException.notCollection) {
        return notWebDavFolder;
      }
      if (error.message == WebDavException.uploadNotStored) {
        return uploadNotStored;
      }
      if (error.message == WebDavException.probeWriteFailed) {
        return probeWriteFailed;
      }
      final int? statusCode = error.statusCode;
      if (statusCode != null) {
        return httpError(statusCode);
      }
      return error.message;
    }
    return error.toString();
  }

  String get notWebDavFolder => pick(
        '这个地址不是可读写的 WebDAV 目录，请检查服务器地址与目录名',
        'That address is not a writable WebDAV folder. Check the URL and folder',
      );

  String get uploadNotStored => pick(
        '服务器上没有出现这份文件，上传没有生效。请检查服务器地址与目录名',
        'The file never appeared on the server, so nothing was uploaded. '
            'Check the URL and folder',
      );

  String get probeWriteFailed => pick(
        '能读到这个目录，但写不进去。请检查账号的写权限与目录名',
        'The folder is readable but not writable. '
            'Check the account\'s write permission and the folder name',
      );

  String fileSize(int bytes) {
    if (bytes < 1024) {
      return '$bytes B';
    }
    if (bytes < 1024 * 1024) {
      return '${(bytes / 1024).toStringAsFixed(1)} KB';
    }
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }

  String formatTime(DateTime? time) {
    if (time == null) {
      return timeUnknown;
    }
    return DateFormat('yyyy-MM-dd HH:mm:ss').format(time.toLocal());
  }
}
