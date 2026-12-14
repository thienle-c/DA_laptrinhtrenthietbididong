import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import '../contracts/thien_integrations.dart';
import 'thien_api_config.dart';
import 'thien_api_exception.dart';

class ThienHttpClient {
  ThienHttpClient({
    required this.config,
    required this.authProvider,
    http.Client? httpClient,
  }) : _client = httpClient ?? http.Client();

  final ThienApiConfig config;
  final AuthSessionProvider authProvider;
  final http.Client _client;

  void close() => _client.close();

  Future<Map<String, dynamic>> getJson(
    String path, {
    Map<String, String>? queryParameters,
  }) async {
    return _send('GET', path, queryParameters: queryParameters);
  }

  Future<Map<String, dynamic>> postJson(
    String path, {
    required Map<String, dynamic> body,
  }) async {
    return _send('POST', path, body: body);
  }

  Future<Map<String, dynamic>> _send(
    String method,
    String path, {
    Map<String, String>? queryParameters,
    Map<String, dynamic>? body,
  }) async {
    final session = authProvider.currentSession;
    if (session == null || session.accessToken.trim().isEmpty) {
      throw const ThienApiException(
        kind: ThienApiErrorKind.unauthorized,
        code: 'NO_SESSION',
        message: 'Phiên đăng nhập chưa sẵn sàng. Vui lòng đăng nhập lại.',
        statusCode: 401,
      );
    }

    final normalizedBase = config.apiBaseUrl.endsWith('/')
        ? config.apiBaseUrl.substring(0, config.apiBaseUrl.length - 1)
        : config.apiBaseUrl;
    final normalizedPath = path.startsWith('/') ? path : '/$path';
    final uri = Uri.parse('$normalizedBase$normalizedPath')
        .replace(queryParameters: queryParameters);

    final headers = <String, String>{
      'Accept': 'application/json',
      'Authorization': 'Bearer ${session.accessToken}',
      if (body != null) 'Content-Type': 'application/json; charset=utf-8',
    };

    try {
      final http.Response response;
      if (method == 'POST') {
        response = await _client
            .post(uri, headers: headers, body: jsonEncode(body ?? {}))
            .timeout(const Duration(seconds: 12));
      } else {
        response = await _client
            .get(uri, headers: headers)
            .timeout(const Duration(seconds: 12));
      }

      return _parseResponse(response);
    } on SocketException {
      throw const ThienApiException(
        kind: ThienApiErrorKind.network,
        code: 'NETWORK_ERROR',
        message: 'Không có kết nối mạng hoặc không thể liên hệ máy chủ.',
      );
    } on TimeoutException {
      throw const ThienApiException(
        kind: ThienApiErrorKind.network,
        code: 'TIMEOUT',
        message: 'Kết nối máy chủ quá thời gian chờ.',
      );
    } on http.ClientException {
      throw const ThienApiException(
        kind: ThienApiErrorKind.network,
        code: 'CLIENT_NETWORK_ERROR',
        message: 'Lỗi kết nối mạng khi gửi yêu cầu tới máy chủ.',
      );
    }
  }

  Map<String, dynamic> _parseResponse(http.Response response) {
    Map<String, dynamic> decoded;
    try {
      final raw = jsonDecode(utf8.decode(response.bodyBytes));
      if (raw is! Map<String, dynamic>) {
        throw const FormatException('Root JSON is not an object');
      }
      decoded = raw;
    } catch (_) {
      throw ThienApiException(
        kind: ThienApiErrorKind.server,
        code: 'INVALID_JSON_RESPONSE',
        message:
            'Máy chủ trả về dữ liệu không hợp lệ (HTTP ${response.statusCode}).',
        statusCode: response.statusCode,
      );
    }

    final ok = decoded['ok'] == true;
    if (ok && response.statusCode >= 200 && response.statusCode < 300) {
      final data = decoded['data'];
      if (data is Map<String, dynamic>) {
        return data;
      }
      return <String, dynamic>{};
    }

    final errorObj = decoded['error'];
    final code = errorObj is Map<String, dynamic>
        ? (errorObj['code'] as String?) ?? 'HTTP_${response.statusCode}'
        : 'HTTP_${response.statusCode}';
    final message = errorObj is Map<String, dynamic>
        ? (errorObj['message'] as String?) ?? 'Yêu cầu thất bại.'
        : 'Yêu cầu thất bại (HTTP ${response.statusCode}).';

    final ThienApiErrorKind kind;
    if (response.statusCode == 401) {
      kind = ThienApiErrorKind.unauthorized;
    } else if (response.statusCode == 403) {
      kind = ThienApiErrorKind.forbidden;
    } else if (response.statusCode == 400 || response.statusCode == 422) {
      kind = ThienApiErrorKind.validation;
    } else {
      kind = ThienApiErrorKind.server;
    }

    throw ThienApiException(
      kind: kind,
      code: code,
      message: message,
      statusCode: response.statusCode,
    );
  }
}
