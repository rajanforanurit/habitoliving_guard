import 'dart:async';
import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;

import '../config.dart';
import '../models/user.dart';

class ApiException implements Exception {
  ApiException(this.message, {this.statusCode, this.code, this.details});
  final String message;
  final int? statusCode;
  final String? code;

  final Object? details;

  @override
  String toString() => message;
}

class ApiNetworkException extends ApiException {
  ApiNetworkException(super.message, {super.code}) : super(statusCode: 0);
}

const String kNetworkErrorMessage =
    'We couldn\'t connect. Please check your internet connection and try again.';
const String kTimeoutErrorMessage =
    'This is taking longer than usual. Please check your connection and try again.';
const String kServerErrorMessage =
    'Something went wrong on our side. Please try again in a moment.';
const String kUnavailableErrorMessage =
    'The service is temporarily unavailable. Please try again shortly.';
const String kGenericErrorMessage = 'Something went wrong. Please try again.';

const Map<String, String> _codeMessages = {
  'NO_RESIDENCY':
      'Your property access is still awaiting approval by the society admin.',
  'SOCIETY_CONTEXT_REQUIRED': 'Please select your property to continue.',
  'FEATURE_DISABLED': 'This feature is not enabled for your society.',
  'PERMISSION_DENIED': 'You do not have permission to do this.',
  'FORBIDDEN_ROLE': 'Your account cannot use this feature.',
  'TOKEN_MISSING': 'Your session has expired. Please sign in again.',
  'TOKEN_INVALID': 'Your session has expired. Please sign in again.',
  'TOKEN_REVOKED': 'Your session has expired. Please sign in again.',
  'ACCOUNT_INACTIVE':
      'Your account is inactive. Please contact your society office.',
  'SOCIETY_INACTIVE':
      'This society is currently inactive. Please contact your society office.',
  'TENANT_GUARD': kServerErrorMessage,
  'INTERNAL_ERROR': kServerErrorMessage,
  'MALFORMED_JSON': kGenericErrorMessage,
  'INVALID_ID':
      'Something in this request is not valid. Please refresh and try again.',
  'DUPLICATE_KEY': 'This already exists.',
  'CONCURRENT_UPDATE':
      'This was just changed by someone else. Please refresh and try again.',
  'INVALID_TRANSITION':
      'This can no longer be changed in its current state. Please refresh.',
  'PAYLOAD_TOO_LARGE':
      'That is too large to upload. Please choose a smaller file.',
  'UPLOAD_ERROR':
      'The file could not be uploaded. Please try a different file.',
};

final List<RegExp> _technicalPatterns = [
  RegExp(r'://'),
  RegExp(r'/api/', caseSensitive: false),
  RegExp(r'\bv1/'),
  RegExp(r'azurewebsites', caseSensitive: false),
  RegExp(r'localhost|127\.0\.0\.1', caseSensitive: false),
  RegExp(
    r'exception|stack trace|traceback|<html|<!doctype',
    caseSensitive: false,
  ),
  RegExp(r'\b(?:E[A-Z]{3,}|HTTP/[0-9.]+|SQLSTATE|[A-Za-z]+Error)\b'),
  RegExp(r'\b(?:\d{1,3}\.){3}\d{1,3}\b|(?:^|\s)/[\w.-]+/[\w./-]+'),
  RegExp(r'\b(?:[a-z0-9-]+\.)+[a-z]{2,}(?::\d+|/|\b)', caseSensitive: false),
  RegExp(
    r'\b(?:bearer|authorization|accessToken|refreshToken)\b',
    caseSensitive: false,
  ),
  RegExp(r'\bat\s+\S+\s*\(|\.(?:dart|ts|js):\d+', caseSensitive: false),
  RegExp(r'\bErrno\b|OS Error|errno', caseSensitive: false),
  RegExp(r'uri='),
  RegExp(r'#\d+\s'),
  RegExp(r'E11000|Mongo|Cast to|ObjectId', caseSensitive: false),
  RegExp(r'TypeError|NoSuchMethodError|Null check operator|is not a subtype'),
  RegExp(r"type '"),
  RegExp(r'\bstack\b', caseSensitive: false),
  RegExp(r'adb reverse|tcp:\d+'),
  RegExp(r'\b(GET|POST|PUT|PATCH|DELETE)\s+/'),
];

String? cleanErrorText(String? text) {
  final t = text?.trim() ?? '';
  if (t.isEmpty || t.length > 300) return null;
  for (final p in _technicalPatterns) {
    if (p.hasMatch(t)) return null;
  }
  return t;
}

bool looksLikeNetworkError(String text) {
  return text.contains('SocketException') ||
      text.contains('ClientException') ||
      text.contains('HandshakeException') ||
      text.contains('HttpException') ||
      text.contains('Failed host lookup') ||
      text.contains('Connection refused') ||
      text.contains('Connection reset') ||
      text.contains('Network is unreachable');
}

class ApiClient {
  ApiClient._() : _storage = const FlutterSecureStorage();
  static final ApiClient instance = ApiClient._();

  static const _kAccessToken = 'accessToken';
  static const _kRefreshToken = 'refreshToken';

  final FlutterSecureStorage _storage;
  final http.Client _http = http.Client();

  String? _accessToken;
  String? _refreshToken;

  Future<bool>? _refreshing;

  String? get accessToken => _accessToken;

  String? get refreshToken => _refreshToken;

  /// Told about every new access token (sign-in and each 15-minute refresh),
  /// so the socket can re-handshake with a valid token.
  void Function(String accessToken)? onAccessToken;

  /// Rotates the token pair now; true when it worked.
  Future<bool> refreshAccessToken() => _tryRefresh();

  Future<void> saveTokens(AuthTokens tokens) async {
    _accessToken = tokens.accessToken;
    _refreshToken = tokens.refreshToken;
    onAccessToken?.call(tokens.accessToken);
    await _storage.write(key: _kAccessToken, value: tokens.accessToken);
    await _storage.write(key: _kRefreshToken, value: tokens.refreshToken);
  }

  Future<bool> restoreTokens() async {
    if (_accessToken != null) return true;
    _accessToken = await _storage.read(key: _kAccessToken);
    _refreshToken = await _storage.read(key: _kRefreshToken);
    return _accessToken != null;
  }

  Future<void> clearTokens() async {
    _accessToken = null;
    _refreshToken = null;
    await _storage.delete(key: _kAccessToken);
    await _storage.delete(key: _kRefreshToken);
  }

  Future<dynamic> get(
    String path, {
    Map<String, String>? query,
    bool auth = true,
  }) async {
    final uri = Uri.parse(
      '$kApiBaseUrl$path',
    ).replace(queryParameters: (query == null || query.isEmpty) ? null : query);
    return _send('GET', uri, auth: auth);
  }

  Future<dynamic> post(String path, {Object? body, bool auth = true}) async {
    return _send(
      'POST',
      Uri.parse('$kApiBaseUrl$path'),
      body: body,
      auth: auth,
    );
  }

  Future<dynamic> patch(String path, {Object? body, bool auth = true}) async {
    return _send(
      'PATCH',
      Uri.parse('$kApiBaseUrl$path'),
      body: body,
      auth: auth,
    );
  }

  Future<dynamic> put(String path, {Object? body, bool auth = true}) async {
    return _send('PUT', Uri.parse('$kApiBaseUrl$path'), body: body, auth: auth);
  }

  Future<dynamic> delete(String path, {bool auth = true}) async {
    return _send('DELETE', Uri.parse('$kApiBaseUrl$path'), auth: auth);
  }

  Future<dynamic> request(
    String method,
    String path, {
    Object? body,
    bool auth = true,
  }) async {
    return _send(
      method,
      Uri.parse('$kApiBaseUrl$path'),
      body: body,
      auth: auth,
    );
  }

  Future<dynamic> upload(
    String path, {
    required List<int> bytes,
    required String fileName,
    String fieldName = 'file',
    String mimeType = 'application/octet-stream',
    Map<String, String> extra = const {},
    bool auth = true,
  }) async {
    final uri = Uri.parse('$kApiBaseUrl$path');
    final request = http.MultipartRequest('POST', uri);
    if (auth && _accessToken != null) {
      request.headers['Authorization'] = 'Bearer $_accessToken';
    }
    request.headers['Accept'] = 'application/json';
    request.headers['X-File-Type'] = mimeType;
    request.files.add(
      http.MultipartFile.fromBytes(
        fieldName,
        bytes,
        filename: fileName,
        contentType: http.MediaType.parse(mimeType),
      ),
    );
    request.fields.addAll(extra);

    final response = await _guard(() async {
      final streamed = await request.send().timeout(
        const Duration(seconds: 60),
      );
      return http.Response.fromStream(streamed);
    });
    if (response.statusCode == 401 && auth) {
      final refreshed = await _tryRefresh();
      if (!refreshed) return _handle(response);
      final retry = http.MultipartRequest('POST', uri)
        ..headers['Authorization'] = 'Bearer $_accessToken'
        ..headers['Accept'] = 'application/json';
      retry.headers['X-File-Type'] = mimeType;
      retry.files.add(
        http.MultipartFile.fromBytes(
          fieldName,
          bytes,
          filename: fileName,
          contentType: http.MediaType.parse(mimeType),
        ),
      );
      retry.fields.addAll(extra);
      final retried = await _guard(() async {
        final streamed = await retry.send().timeout(
          const Duration(seconds: 60),
        );
        return http.Response.fromStream(streamed);
      });
      return _handle(retried);
    }
    return _handle(response);
  }

  Map<String, dynamic>? get lastMeta => _lastMeta;
  Map<String, dynamic>? _lastMeta;

  Future<List<int>> fetchBytes(String path, {bool auth = true}) async {
    final uri = Uri.parse('$kApiBaseUrl$path');
    final response = await _guard(() => _request('GET', uri, null, auth));
    if (response.statusCode == 401 && auth) {
      final refreshed = await _tryRefresh();
      if (refreshed) {
        final retried = await _guard(() => _request('GET', uri, null, auth));
        if (retried.statusCode >= 200 && retried.statusCode < 300) {
          return retried.bodyBytes;
        }
        throw _apiException(retried, _decode(retried));
      }
    }
    if (response.statusCode >= 200 && response.statusCode < 300) {
      return response.bodyBytes;
    }
    throw _apiException(response, _decode(response));
  }

  Future<dynamic> _send(
    String method,
    Uri uri, {
    Object? body,
    required bool auth,
  }) async {
    final response = await _guard(() => _request(method, uri, body, auth));
    if (response.statusCode == 401 && auth) {
      final refreshed = await _tryRefresh();
      if (refreshed) {
        final retried = await _guard(() => _request(method, uri, body, auth));
        return _handle(retried);
      }
    }
    return _handle(response);
  }

  Future<T> _guard<T>(Future<T> Function() run) async {
    try {
      return await run();
    } on ApiException {
      rethrow;
    } on TimeoutException {
      throw ApiNetworkException(kTimeoutErrorMessage, code: 'TIMEOUT');
    } catch (_) {
      throw ApiNetworkException(kNetworkErrorMessage, code: 'NETWORK_ERROR');
    }
  }

  Future<http.Response> _request(
    String method,
    Uri uri,
    Object? body,
    bool auth,
  ) {
    final headers = <String, String>{'Accept': 'application/json'};
    if (body != null) headers['Content-Type'] = 'application/json';
    if (auth && _accessToken != null) {
      headers['Authorization'] = 'Bearer $_accessToken';
    }
    final request = http.Request(method, uri)..headers.addAll(headers);
    if (body != null) request.body = jsonEncode(body);
    return _http
        .send(request)
        .then(http.Response.fromStream)
        .timeout(const Duration(seconds: 15));
  }

  dynamic _handle(http.Response response) {
    final decoded = _decode(response);
    if (response.statusCode >= 200 && response.statusCode < 300) {
      if (decoded is Map<String, dynamic>) {
        final meta = decoded['meta'];
        if (meta is Map) {
          _lastMeta = meta.map((k, v) => MapEntry(k.toString(), v));
        }
        if (decoded.containsKey('data')) return decoded['data'];
      }
      return decoded;
    }
    throw _apiException(response, decoded);
  }

  ApiException _apiException(http.Response response, dynamic decoded) {
    String raw = '';
    String? code;
    Object? details;
    if (decoded is Map<String, dynamic>) {
      final error = decoded['error'];
      if (error is Map<String, dynamic>) {
        raw = error['message'] is String ? error['message'] as String : '';
        code = error['code'] is String ? error['code'] as String : null;
        details = error['details'];
      } else if (decoded['message'] is String) {
        raw = decoded['message'] as String;
      }
    }
    final status = response.statusCode;

    final message = _friendlyMessage(
      status,
      code,
      _validationMessage(details) ?? raw,
    );
    return ApiException(
      message,
      statusCode: status,
      code: code,
      details: details,
    );
  }

  static String _friendlyMessage(int status, String? code, String raw) {
    final known = code == null ? null : _codeMessages[code];
    if (known != null) return known;
    if (status == 502 || status == 503 || status == 504) {
      return kUnavailableErrorMessage;
    }
    if (status >= 500) return kServerErrorMessage;
    if (status == 404 && (code == null || code == 'ROUTE_NOT_FOUND')) {
      return 'We couldn\'t find what you were looking for. It may have been removed.';
    }
    if (status == 413) {
      return 'That is too large to upload. Please choose a smaller file.';
    }
    if (status == 429) {
      return 'Too many attempts. Please wait a moment and try again.';
    }
    final clean = cleanErrorText(raw);
    if (clean != null) return clean;
    if (status == 401) return 'Your session has expired. Please sign in again.';
    if (status == 403) return 'You do not have access to this.';
    if (status == 404) return 'We couldn\'t find what you were looking for.';
    if (status == 409) {
      return 'This conflicts with an existing record. Please refresh and try again.';
    }
    if (status == 400 || status == 422) {
      return 'Some details are not valid. Please check and try again.';
    }
    return kGenericErrorMessage;
  }

  String? _validationMessage(Object? details) {
    if (details is! List || details.isEmpty) return null;
    final parts = <String>[];
    for (final d in details) {
      if (d is Map) {
        final path = d['path']?.toString().trim() ?? '';
        final msg = _humanizeIssue(d['message']?.toString().trim() ?? '');
        if (msg.isEmpty) continue;
        final field = _fieldLabel(path);
        parts.add(field.isEmpty ? msg : '$field $msg');
      }
    }
    if (parts.isEmpty) return null;
    return parts.toSet().take(3).join('\n');
  }

  static String _fieldLabel(String path) {
    final last =
        path
            .split('.')
            .where((p) => p.isNotEmpty && int.tryParse(p) == null)
            .lastOrNull ??
        '';
    if (last.isEmpty) return '';
    final spaced = last
        .replaceAllMapped(RegExp(r'([a-z])([A-Z])'), (m) => '${m[1]} ${m[2]}')
        .replaceAll('_', ' ')
        .toLowerCase()
        .replaceAll(RegExp(r'\s+id$'), '');
    return spaced.isEmpty
        ? ''
        : '${spaced[0].toUpperCase()}${spaced.substring(1)}';
  }

  static String _humanizeIssue(String msg) {
    if (msg.isEmpty) return '';
    final min = RegExp(r'>=?\s*(\d+) characters').firstMatch(msg);
    if (msg.contains('Too small') && min != null) {
      return 'must be at least ${min[1]} characters.';
    }
    final max = RegExp(r'<=?\s*(\d+) characters').firstMatch(msg);
    if (msg.contains('Too big') && max != null) {
      return 'must be at most ${max[1]} characters.';
    }
    if (msg == 'Required' || msg.contains('received undefined')) {
      return 'is required.';
    }
    if (msg.toLowerCase().contains('invalid')) return 'is not valid.';
    final clean = cleanErrorText(msg);
    if (clean == null) return 'is not valid.';
    return clean.endsWith('.') ? clean : '$clean.';
  }

  dynamic _decode(http.Response response) {
    if (response.body.isEmpty) return null;
    try {
      return jsonDecode(response.body);
    } catch (_) {
      return null;
    }
  }

  Future<bool> _tryRefresh() {
    return _refreshing ??= _doRefresh().whenComplete(() => _refreshing = null);
  }

  Future<bool> _doRefresh() async {
    final refreshToken = _refreshToken;
    if (refreshToken == null) return false;
    try {
      final response = await post(
        '/auth/refresh',
        body: {'refreshToken': refreshToken},
        auth: false,
      );
      if (response is Map<String, dynamic> &&
          response['accessToken'] is String) {
        await saveTokens(AuthTokens.fromJson(response));
        return true;
      }
      return false;
    } on ApiException catch (e) {
      if (e.statusCode == 401) await clearTokens();
      return false;
    }
  }
}
