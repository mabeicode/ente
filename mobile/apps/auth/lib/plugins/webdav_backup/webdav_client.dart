import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:native_dio_adapter/native_dio_adapter.dart';

class WebDavException implements Exception {
  const WebDavException(this.message, {this.statusCode});

  final String message;
  final int? statusCode;

  @override
  String toString() => message;
}

class WebDavEntry {
  const WebDavEntry({required this.name});

  final String name;
}

/// Minimal WebDAV client: OPTIONS / PROPFIND / MKCOL / PUT / DELETE.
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
      '<d:resourcetype/><d:getcontentlength/>'
      '</d:prop></d:propfind>';

  Future<void> test() async {
    final Response<dynamic> optionsResponse = await _run(
      () => _dio.requestUri(
        Uri.parse(_baseUrl),
        options: Options(
          method: 'OPTIONS',
          headers: _authHeaders,
          responseType: ResponseType.plain,
        ),
      ),
    );
    final int code = optionsResponse.statusCode ?? 0;
    if (code == 200 || code == 204 || code == 207) {
      return;
    }
    if (code == 405 || code == 501) {
      final Response<dynamic> propfindResponse = await _run(
        () => _dio.requestUri(
          Uri.parse(_dirUrl),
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
      final int propfindCode = propfindResponse.statusCode ?? 0;
      if (propfindCode == 200 || propfindCode == 207) {
        return;
      }
      throw WebDavException('PROPFIND failed', statusCode: propfindCode);
    }
    throw WebDavException('OPTIONS failed', statusCode: code);
  }

  /// Creates the target folder one level at a time; `405` means "already
  /// there" and is treated as success.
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
  }

  Future<int> put(String name, String content, String contentType) async {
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
    if (code == 200 || code == 201 || code == 204) {
      return utf8.encode(content).length;
    }
    throw WebDavException('PUT failed', statusCode: code);
  }

  Future<List<WebDavEntry>> list() async {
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
    final RegExp pattern = RegExp(
      r'<[A-Za-z0-9]*:?href[^>]*>(.*?)</[A-Za-z0-9]*:?href>',
      caseSensitive: false,
      dotAll: true,
    );
    final String selfPath = Uri.parse(_dirUrl).path;
    final List<WebDavEntry> entries = <WebDavEntry>[];
    for (final RegExpMatch match in pattern.allMatches(body)) {
      final String raw = match.group(1) ?? '';
      final String href = raw.replaceAll('&amp;', '&').trim();
      if (href.isEmpty) {
        continue;
      }
      final String path = Uri.parse(href).path;
      if (path.isEmpty || path == selfPath || path.endsWith('/')) {
        continue;
      }
      final String name = Uri.decodeComponent(path.split('/').last);
      if (name.isEmpty) {
        continue;
      }
      entries.add(WebDavEntry(name: name));
    }
    entries.sort((WebDavEntry a, WebDavEntry b) => b.name.compareTo(a.name));
    return entries;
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
