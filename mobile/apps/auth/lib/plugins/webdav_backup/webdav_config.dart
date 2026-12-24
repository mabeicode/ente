import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

class WebDavConfig {
  const WebDavConfig({
    required this.url,
    required this.username,
    required this.password,
    required this.directory,
  });

  final String url;
  final String username;
  final String password;
  final String directory;

  bool get isConfigured =>
      url.trim().isNotEmpty &&
      username.trim().isNotEmpty &&
      password.isNotEmpty;

  WebDavConfig copyWith({
    String? url,
    String? username,
    String? password,
    String? directory,
  }) {
    return WebDavConfig(
      url: url ?? this.url,
      username: username ?? this.username,
      password: password ?? this.password,
      directory: directory ?? this.directory,
    );
  }
}

/// Settings storage for the WebDAV plugin.
///
/// Everything lives under `mauth.webdav.*`, so nothing collides with upstream
/// preference keys. The password goes to the platform keystore, never to
/// SharedPreferences.
class WebDavStore {
  WebDavStore._();

  static final WebDavStore instance = WebDavStore._();

  static const String defaultDirectory = '/mauth';

  static const String _urlKey = 'mauth.webdav.url';
  static const String _userKey = 'mauth.webdav.user';
  static const String _dirKey = 'mauth.webdav.dir';
  static const String _passwordKey = 'mauth.webdav.password';
  static const String _lastBackupKey = 'mauth.webdav.lastBackup';

  final FlutterSecureStorage _secureStorage = const FlutterSecureStorage();

  Future<WebDavConfig> load() async {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    String password = '';
    try {
      password = await _secureStorage.read(key: _passwordKey) ?? '';
    } catch (_) {
      // Restored devices can fail to decrypt; treat as "not set".
      password = '';
    }
    return WebDavConfig(
      url: prefs.getString(_urlKey) ?? '',
      username: prefs.getString(_userKey) ?? '',
      password: password,
      directory: prefs.getString(_dirKey) ?? defaultDirectory,
    );
  }

  Future<void> setUrl(String value) async {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    var url = value.trim();
    while (url.endsWith('/')) {
      url = url.substring(0, url.length - 1);
    }
    await prefs.setString(_urlKey, url);
  }

  Future<void> setUsername(String value) async {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    await prefs.setString(_userKey, value.trim());
  }

  Future<void> setPassword(String value) async {
    if (value.isEmpty) {
      await _secureStorage.delete(key: _passwordKey);
      return;
    }
    await _secureStorage.write(key: _passwordKey, value: value);
  }

  Future<void> setDirectory(String value) async {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    var dir = value.trim();
    if (dir.isEmpty) {
      dir = defaultDirectory;
    }
    if (!dir.startsWith('/')) {
      dir = '/$dir';
    }
    while (dir.endsWith('/')) {
      dir = dir.substring(0, dir.length - 1);
    }
    if (dir.isEmpty) {
      dir = defaultDirectory;
    }
    await prefs.setString(_dirKey, dir);
  }

  Future<String?> lastBackup() async {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    return prefs.getString(_lastBackupKey);
  }

  Future<void> setLastBackup(String value) async {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    await prefs.setString(_lastBackupKey, value);
  }
}
