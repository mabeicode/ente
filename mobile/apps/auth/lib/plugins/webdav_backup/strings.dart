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
  String get backupSection => pick('立即备份', 'Back up now');
  String get encrypted => pick('已加密（JSON）', 'Encrypted (JSON)');
  String get plainText => pick('纯文本', 'Plain text');
  String get plainHtml => pick('纯 HTML', 'Plain HTML');
  String get encryptedNote => pick(
        '与 App 自带导出的加密格式相同，可用「导入」恢复',
        'Same format as the built-in encrypted export, restorable with Import',
      );
  String get save => pick('保存', 'Save');
  String get ok => pick('确定', 'OK');
  String get cancel => pick('取消', 'Cancel');
  String get delete => pick('删除', 'Delete');
  String get connected => pick('连接成功', 'Connected');
  String get connectionFailed => pick('连接失败', 'Connection failed');
  String get backupFailed => pick('备份失败', 'Backup failed');
  String backupDone(String name) => pick('已上传 $name', 'Uploaded $name');
  String get lastBackup => pick('上次备份', 'Last backup');
  String get manageFiles => pick('清理旧备份', 'Manage backups');
  String get noFiles => pick('服务器上还没有备份文件', 'No backups on the server yet');
  String get loading => pick('加载中…', 'Loading…');
  String get encryptTitle => pick('设置加密口令', 'Set an encryption password');
  String get encryptBody => pick(
        '加密备份需要口令，至少 4 位；会同时保存为本地备份密码。',
        'Encrypted backups need a password of at least 4 characters. '
            'It is also saved as the app backup password.',
      );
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
      pick('从服务器删除 $name？', 'Delete $name from the server?');
  String get deleted => pick('已删除', 'Deleted');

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
}
