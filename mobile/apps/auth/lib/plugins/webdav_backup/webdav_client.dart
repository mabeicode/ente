import 'dart:convert';
import 'dart:io' show HttpDate;
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:native_dio_adapter/native_dio_adapter.dart';

class WebDavException implements Exception {
  const WebDavException(this.message, {this.statusCode});

  /// The URL answered, but it is not a WebDAV folder we can read.
  static const String notCollection = 'not-a-webdav-folder';

  /// `PUT` answered 2xx, yet no such file is on the server afterwards.
  static const String uploadNotStored = 'upload-not-stored';

  /// The folder is readable but the probe file could not be written into it.
  static const String probeWriteFailed = 'probe-write-failed';

  final String message;
  final int? statusCode;

  @override
  String toString() => message;
}

class WebDavEntry {
  const WebDavEntry({required this.name, this.size, this.modified});

  final String name;
  final int? size;
  final DateTime? modified;
}

/// Minimal WebDAV client: PROPFIND / MKCOL / PUT / DELETE.
///
/// It owns its `Dio` instance on purpose. The shared instances carry
/// `X-Client-Package` style headers and the local-only egress guard, neither
/// of which belongs in a request to the user's own server.
class WebDavClient {
  WebDavClient({
    required String baseUrl,
    required this.username,
    required this.password,
    required String directory,
  })  : _baseUrl = _trimTrailingSlash(baseUrl),
        _directory = directory;

  final String _baseUrl;
  final String _directory;
  final String username;
  final String password;

  static String _trimTrailingSlash(String value) {
    var url = value.trim();
    while (url.endsWith('/')) {
      url = url.substring(0, url.length - 1);
    }
    return url;
  }

  final Dio _dio = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 10),
      sendTimeout: const Duration(seconds: 120),
      receiveTimeout: const Duration(seconds: 60),
      validateStatus: (int? status) => status != null && status < 600,
      followRedirects: true,
    ),
  );

  bool _switchedToNative = false;

  Map<String, String> get _authHeaders => <String, String>{
        'Authorization':
            'Basic ${base64Encode(utf8.encode('$username:$password'))}',
      };

  List<String> get _segments => _directory
      .split('/')
      .map((String segment) => segment.trim())
      .where((String segment) => segment.isNotEmpty)
      .toList();

  String get _dirUrl {
    if (_segments.isEmpty) {
      return _baseUrl;
    }
    return '$_baseUrl/${_segments.map(Uri.encodeComponent).join('/')}';
  }

  String fileUrl(String name) => '$_dirUrl/${Uri.encodeComponent(name)}';

  /// `dart:io` sockets occasionally stall inside the Android container, so a
  /// transport-level failure is retried once on the platform network stack
  /// (cronet) before giving up.
  Future<Response<dynamic>> _run(
    Future<Response<dynamic>> Function() call,
  ) async {
    try {
      return await call();
    } on DioException catch (e) {
      final bool retryable = e.type == DioExceptionType.connectionError ||
          e.type == DioExceptionType.connectionTimeout ||
          e.type == DioExceptionType.sendTimeout ||
          e.type == DioExceptionType.receiveTimeout;
      if (!retryable || _switchedToNative) {
        throw WebDavException(e.message ?? 'network error');
      }
      _switchedToNative = true;
      _dio.httpClientAdapter = NativeAdapter();
      return await call();
    }
  }

  static const String _propfindBody = '<?xml version="1.0" encoding="utf-8"?>'
      '<d:propfind xmlns:d="DAV:"><d:prop>'
      '<d:resourcetype/><d:getcontentlength/><d:getlastmodified/>'
      '</d:prop></d:propfind>';

  /// Fixed name so a leftover copy can never pile up: the next probe
  /// overwrites it, and the files page filters it out.
  static const String _probeName = 'mauth-probe.txt';
  static const String _probePrefix = 'mauth-probe.';
  static const String _probeBody = 'mauth webdav probe';

  /// One real read *and* write check — the only "can I use this?" verdict.
  ///
  /// Builds the folder, writes an 18-byte probe file, waits for it to show up
  /// in the file-level PROPFIND, then deletes it. `OPTIONS` and `MKCOL` alone
  /// are not enough: plain web pages answer them too, and neither proves the
  /// account may write (see issues §28).
  Future<void> probe() async {
    await ensureDirectory();
    try {
      await put(_probeName, _probeBody, 'text/plain');
    } on WebDavException catch (e) {
      final int? code = e.statusCode;
      if (code == 403 || code == 405 || code == 507) {
        throw WebDavException(
          WebDavException.probeWriteFailed,
          statusCode: code,
        );
      }
      rethrow;
    }
    try {
      await delete(_probeName);
    } on WebDavException {
      // Leaving one 18-byte file behind is harmless: the name is fixed, so the
      // next probe overwrites it, and [list] hides it from the files page.
      return;
    }
  }

  /// Creates the target folder one level at a time; `405` means "already
  /// there" and is treated as success.
  ///
  /// `405` is also exactly what a plain web page answers, so the folder is
  /// confirmed by listing it afterwards: MKCOL alone cannot tell "my folder is
  /// already there" from "this URL is not WebDAV at all".
  Future<void> ensureDirectory() async {
    final StringBuffer buffer = StringBuffer(_baseUrl);
    for (final String segment in _segments) {
      buffer.write('/');
      buffer.write(Uri.encodeComponent(segment));
      final Response<dynamic> response = await _run(
        () => _dio.requestUri(
          Uri.parse(buffer.toString()),
          options: Options(method: 'MKCOL', headers: _authHeaders),
        ),
      );
      final int code = response.statusCode ?? 0;
      if (code == 200 || code == 201 || code == 204 || code == 405) {
        continue;
      }
      throw WebDavException('MKCOL failed', statusCode: code);
    }
    await _requireCollection();
  }

  /// Proves the configured directory really is a readable WebDAV collection.
  ///
  /// Implemented on top of [list] on purpose: that is the exact request the
  /// files page already performs against the user's server, so the check can
  /// only fail where the files page would fail too.
  Future<void> _requireCollection() async {
    try {
      await list();
    } on WebDavException catch (e) {
      final int? code = e.statusCode;
      if (code == null || code == 401 || code == 403) {
        rethrow;
      }
      throw const WebDavException(WebDavException.notCollection);
    }
  }

  Future<int> put(String name, String content, String contentType) async {
    final int length = utf8.encode(content).length;
    final Response<dynamic> response = await _run(
      () => _dio.putUri(
        Uri.parse(fileUrl(name)),
        data: content,
        options: Options(
          headers: _authHeaders,
          contentType: '$contentType; charset=utf-8',
        ),
      ),
    );
    final int code = response.statusCode ?? 0;
    if (code != 200 && code != 201 && code != 204) {
      throw WebDavException('PUT failed', statusCode: code);
    }
    // A 2xx only proves "some server answered". Ask the server for that one
    // file and require it to be there with the bytes we sent: otherwise a
    // wrong address turns into a silent "backup done" while nothing was
    // stored. One file-level PROPFIND instead of a whole directory listing
    // keeps this cheap once the folder has hundreds of backups.
    if (!await _exists(name, length)) {
      await Future<void>.delayed(const Duration(milliseconds: 300));
      if (!await _exists(name, length)) {
        throw const WebDavException(WebDavException.uploadNotStored);
      }
    }
    return length;
  }

  /// True when [name] is really on the server with [length] bytes.
  ///
  /// `Depth: 0` PROPFIND aimed at the file itself: `404` is a clean "no",
  /// `403/405/501` means the server refuses file-level PROPFIND (fall back to
  /// the directory listing), and anything that is not a DAV body — a `200`
  /// HTML page, say — counts as "not stored".
  Future<bool> _exists(String name, int length) async {
    final Response<dynamic> response = await _run(
      () => _dio.requestUri(
        Uri.parse(fileUrl(name)),
        data: _propfindBody,
        options: Options(
          method: 'PROPFIND',
          responseType: ResponseType.plain,
          headers: <String, String>{
            ..._authHeaders,
            'Depth': '0',
            'Content-Type': 'application/xml; charset=utf-8',
          },
        ),
      ),
    );
    final int code = response.statusCode ?? 0;
    if (code == 404) {
      return false;
    }
    if (code == 403 || code == 405 || code == 501) {
      return _listed(name, length);
    }
    if (code != 200 && code != 207) {
      return false;
    }
    final String body = response.data?.toString() ?? '';
    if (!_looksLikeDav(body)) {
      return false;
    }
    final int? size = int.tryParse(_tagText(body, 'getcontentlength').trim());
    return size == null || size == length;
  }

  /// A real WebDAV answer always names the format; a web page never does.
  ///
  /// This is the check r7 was missing: `200` plus zero parsed entries used to
  /// pass as "empty folder", which is exactly what an HTML page looks like.
  static bool _looksLikeDav(String body) {
    final String lower = body.toLowerCase();
    return lower.contains('<d:response') ||
        lower.contains('<response') ||
        lower.contains(':multistatus');
  }

  /// True when [list] shows [name] (and, if the server reports a size, that
  /// the size is what we just wrote).
  Future<bool> _listed(String name, int length) async {
    final List<WebDavEntry> entries = await list(includeProbe: true);
    for (final WebDavEntry entry in entries) {
      if (entry.name == name) {
        final int? size = entry.size;
        return size == null || size == length;
      }
    }
    return false;
  }

  /// [includeProbe] is only true for internal verification: the files page
  /// must never show the probe file.
  Future<List<WebDavEntry>> list({bool includeProbe = false}) async {
    final Response<dynamic> response = await _run(
      () => _dio.requestUri(
        Uri.parse(_dirUrl),
        data: _propfindBody,
        options: Options(
          method: 'PROPFIND',
          responseType: ResponseType.plain,
          headers: <String, String>{
            ..._authHeaders,
            'Depth': '1',
            'Content-Type': 'application/xml; charset=utf-8',
          },
        ),
      ),
    );
    final int code = response.statusCode ?? 0;
    if (code != 200 && code != 207) {
      throw WebDavException('PROPFIND failed', statusCode: code);
    }
    final String body = response.data?.toString() ?? '';
    // Status code first, format second. An empty folder still answers with one
    // response block for the folder itself, so this cannot reject a legit
    // empty folder — it only rejects "200 with an HTML page".
    if (!_looksLikeDav(body)) {
      throw const WebDavException(WebDavException.notCollection);
    }
    final String selfPath = Uri.parse(_dirUrl).path;
    final List<WebDavEntry> entries = <WebDavEntry>[];

    // One <d:response> per resource; parsing per block keeps size and
    // last-modified attached to their own href instead of leaking across.
    final RegExp blockPattern = RegExp(
      r'<[A-Za-z0-9]*:?response[\s>][\s\S]*?</[A-Za-z0-9]*:?response>',
      caseSensitive: false,
    );
    final List<RegExpMatch> blocks = blockPattern.allMatches(body).toList();
    for (final RegExpMatch block in blocks) {
      final String chunk = block.group(0) ?? '';
      final WebDavEntry? entry = _entryFromBlock(chunk, selfPath);
      if (entry != null) {
        entries.add(entry);
      }
    }

    // Some servers answer a Depth:1 PROPFIND with bare hrefs; fall back to the
    // names-only scan rather than showing an empty page.
    if (blocks.isEmpty) {
      final RegExp hrefPattern = RegExp(
        r'<[A-Za-z0-9]*:?href[^>]*>(.*?)</[A-Za-z0-9]*:?href>',
        caseSensitive: false,
        dotAll: true,
      );
      for (final RegExpMatch match in hrefPattern.allMatches(body)) {
        final WebDavEntry? entry =
            _entryFromHref(match.group(1) ?? '', selfPath);
        if (entry != null) {
          entries.add(entry);
        }
      }
    }

    // Newest first. `getlastmodified` is the only field that means "when this
    // backup was taken"; the name cannot, because the type segment
    // (encrypted / plaintext / html) sits before the timestamp and the r4
    // files use a different prefix, so sorting by name groups by type instead
    // of by age. Name order is kept only as a tie-break (and for servers that
    // omit last-modified) so refresh never reshuffles equal entries.
    entries.sort((WebDavEntry a, WebDavEntry b) {
      final int? left = a.modified?.millisecondsSinceEpoch;
      final int? right = b.modified?.millisecondsSinceEpoch;
      if (left != null && right != null) {
        return right.compareTo(left);
      }
      if (left != null) {
        return -1;
      }
      if (right != null) {
        return 1;
      }
      return b.name.compareTo(a.name);
    });
    if (!includeProbe) {
      entries.removeWhere(
        (WebDavEntry entry) => entry.name.startsWith(_probePrefix),
      );
    }
    return entries;
  }

  WebDavEntry? _entryFromBlock(String chunk, String selfPath) {
    final WebDavEntry? base = _entryFromHref(_tagText(chunk, 'href'), selfPath);
    if (base == null) {
      return null;
    }
    final String rawSize = _tagText(chunk, 'getcontentlength').trim();
    final String rawModified = _tagText(chunk, 'getlastmodified').trim();
    DateTime? modified;
    if (rawModified.isNotEmpty) {
      try {
        modified = HttpDate.parse(rawModified);
      } catch (_) {
        modified = null;
      }
    }
    return WebDavEntry(
      name: base.name,
      size: int.tryParse(rawSize),
      modified: modified,
    );
  }

  WebDavEntry? _entryFromHref(String raw, String selfPath) {
    final String href = raw.replaceAll('&amp;', '&').trim();
    if (href.isEmpty) {
      return null;
    }
    final String path = Uri.parse(href).path;
    if (path.isEmpty || path == selfPath || path.endsWith('/')) {
      return null;
    }
    final String name = Uri.decodeComponent(path.split('/').last);
    if (name.isEmpty) {
      return null;
    }
    return WebDavEntry(name: name);
  }

  static String _tagText(String chunk, String tag) {
    final RegExp pattern = RegExp(
      '<[A-Za-z0-9]*:?$tag[^>]*>(.*?)</[A-Za-z0-9]*:?$tag>',
      caseSensitive: false,
      dotAll: true,
    );
    return pattern.firstMatch(chunk)?.group(1) ?? '';
  }

  Future<Uint8List> download(String name) async {
    final Response<dynamic> response = await _run(
      () => _dio.getUri(
        Uri.parse(fileUrl(name)),
        options: Options(
          responseType: ResponseType.bytes,
          headers: _authHeaders,
        ),
      ),
    );
    final int code = response.statusCode ?? 0;
    if (code != 200) {
      throw WebDavException('GET failed', statusCode: code);
    }
    final dynamic data = response.data;
    if (data is Uint8List) {
      return data;
    }
    if (data is List<int>) {
      return Uint8List.fromList(data);
    }
    throw const WebDavException('empty response body');
  }

  Future<void> delete(String name) async {
    final Response<dynamic> response = await _run(
      () => _dio.deleteUri(
        Uri.parse(fileUrl(name)),
        options: Options(headers: _authHeaders),
      ),
    );
    final int code = response.statusCode ?? 0;
    if (code == 200 || code == 204 || code == 404) {
      return;
    }
    throw WebDavException('DELETE failed', statusCode: code);
  }
}
