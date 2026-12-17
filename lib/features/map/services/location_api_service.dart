import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import '../../thien/contracts/thien_integrations.dart';
import '../../thien/services/thien_api_config.dart';
import '../models/group_member_location.dart';
import '../models/location_sharing_models.dart';

/// Giao diện gọi PHP REST API cho tính năng chia sẻ & theo dõi vị trí đoàn (Prompt 04 & 05).
abstract class LocationApiService {
  Future<LocationSharingState> getSharingState({required int groupId});

  Future<LocationSharingState> setSharingEnabled({
    required int groupId,
    required bool isEnabled,
    int? expectedStateRevision,
    String? overrideAccessToken,
    Duration? timeout,
  });

  Future<LocationUpdateResult> updateMyLocation(LocationUpdateRequest request);

  Future<GroupLocationsSnapshot> getGroupLocations({required int groupId});
}

/// Triển khai HTTP thực tế tái sử dụng `ThienApiConfig` và `AuthSessionProvider`.
/// Không hardcode URL/token, không log Bearer token hoặc tọa độ chính xác.
class HttpLocationApiService implements LocationApiService {
  HttpLocationApiService({
    required this.config,
    required this.authProvider,
    http.Client? httpClient,
    this.requestTimeout = const Duration(seconds: 12),
  }) : _client = httpClient ?? http.Client(),
       _ownsClient = httpClient == null;

  final ThienApiConfig config;
  final AuthSessionProvider authProvider;
  final http.Client _client;
  final bool _ownsClient;
  final Duration requestTimeout;

  void close() {
    if (_ownsClient) {
      _client.close();
    }
  }

  @override
  Future<LocationSharingState> getSharingState({required int groupId}) async {
    final data = await _send(
      method: 'GET',
      path: '/locations/sharing.php',
      queryParameters: {'group_id': groupId.toString()},
    );
    return _parseOrThrow(() => LocationSharingState.fromJson(data));
  }

  @override
  Future<LocationSharingState> setSharingEnabled({
    required int groupId,
    required bool isEnabled,
    int? expectedStateRevision,
    String? overrideAccessToken,
    Duration? timeout,
  }) async {
    // FIX 08.1.2: Không cho phép gửi request bật chia sẻ khi thiếu hoặc sai state_revision.
    if (isEnabled &&
        (expectedStateRevision == null || expectedStateRevision < 0)) {
      throw const LocationApiException(
        kind: LocationApiErrorKind.validation,
        code: 'MISSING_STATE_REVISION',
        message: 'Thiếu state_revision hợp lệ từ máy chủ để bật chia sẻ.',
      );
    }
    final data = await _send(
      method: 'PUT',
      path: '/locations/sharing.php',
      queryParameters: {'group_id': groupId.toString()},
      body: <String, dynamic>{
        'is_enabled': isEnabled,
        if (isEnabled) 'expected_state_revision': expectedStateRevision,
      },
      overrideAccessToken: overrideAccessToken,
      timeoutOverride: timeout,
    );
    return _parseOrThrow(() => LocationSharingState.fromJson(data));
  }

  @override
  Future<LocationUpdateResult> updateMyLocation(
    LocationUpdateRequest request,
  ) async {
    final data = await _send(
      method: 'PUT',
      path: '/locations/me.php',
      queryParameters: {'group_id': request.groupId.toString()},
      body: request.toJson(),
    );
    return _parseOrThrow(() => LocationUpdateResult.fromJson(data));
  }

  @override
  Future<GroupLocationsSnapshot> getGroupLocations({
    required int groupId,
  }) async {
    final data = await _send(
      method: 'GET',
      path: '/locations/index.php',
      queryParameters: {'group_id': groupId.toString()},
    );
    return _parseOrThrow(() => GroupLocationsSnapshot.fromJson(data));
  }

  T _parseOrThrow<T>(T Function() parser) {
    try {
      return parser();
    } on FormatException {
      throw const LocationApiException(
        kind: LocationApiErrorKind.server,
        code: 'INVALID_RESPONSE_FORMAT',
        message: 'Dữ liệu phản hồi từ máy chủ không đúng định dạng.',
      );
    }
  }

  Future<Map<String, dynamic>> _send({
    required String method,
    required String path,
    Map<String, String>? queryParameters,
    Map<String, dynamic>? body,
    String? overrideAccessToken,
    Duration? timeoutOverride,
  }) async {
    final token =
        (overrideAccessToken ?? authProvider.currentSession?.accessToken ?? '')
            .trim();
    if (token.isEmpty) {
      throw const LocationApiException(
        kind: LocationApiErrorKind.unauthorized,
        code: 'NO_SESSION',
        message: 'Phiên đăng nhập đã hết hạn. Vui lòng đăng nhập lại.',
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
      'Authorization': 'Bearer $token',
      if (body != null) 'Content-Type': 'application/json; charset=utf-8',
    };

    final effectiveTimeout = timeoutOverride ?? requestTimeout;
    try {
      final http.Response response;
      if (method == 'PUT') {
        response = await _client
            .put(uri, headers: headers, body: jsonEncode(body ?? const {}))
            .timeout(effectiveTimeout);
      } else {
        response = await _client
            .get(uri, headers: headers)
            .timeout(effectiveTimeout);
      }
      return _parseHttpResponse(response);
    } on TimeoutException {
      throw const LocationApiException(
        kind: LocationApiErrorKind.timeout,
        code: 'TIMEOUT',
        message: 'Kết nối máy chủ quá thời gian chờ.',
      );
    } on SocketException {
      throw const LocationApiException(
        kind: LocationApiErrorKind.network,
        code: 'NETWORK_ERROR',
        message: 'Mất kết nối mạng hoặc không thể liên hệ máy chủ.',
      );
    } on http.ClientException {
      throw const LocationApiException(
        kind: LocationApiErrorKind.network,
        code: 'CLIENT_NETWORK_ERROR',
        message: 'Lỗi kết nối mạng khi gửi yêu cầu tới máy chủ.',
      );
    }
  }

  Map<String, dynamic> _parseHttpResponse(http.Response response) {
    final retryAfterHeader = response.headers['retry-after'];
    final retryAfterSeconds = retryAfterHeader == null
        ? null
        : int.tryParse(retryAfterHeader.trim());

    Map<String, dynamic> decoded;
    try {
      final raw = jsonDecode(utf8.decode(response.bodyBytes));
      if (raw is! Map<String, dynamic>) {
        throw const FormatException('Root JSON is not an object');
      }
      decoded = raw;
    } catch (_) {
      if (response.statusCode == 401) {
        throw const LocationApiException(
          kind: LocationApiErrorKind.unauthorized,
          code: 'HTTP_401_NON_JSON',
          message: 'Phiên đăng nhập đã hết hạn hoặc không hợp lệ.',
          statusCode: 401,
        );
      }
      if (response.statusCode == 403) {
        throw const LocationApiException(
          kind: LocationApiErrorKind.forbidden,
          code: 'HTTP_403_NON_JSON',
          message: 'Bạn không có quyền truy cập chức năng này.',
          statusCode: 403,
        );
      }
      if (response.statusCode == 429) {
        throw LocationApiException(
          kind: LocationApiErrorKind.rateLimited,
          code: 'HTTP_429_NON_JSON',
          message: 'Bạn gửi yêu cầu quá nhanh. Vui lòng thử lại sau.',
          statusCode: 429,
          retryAfterSeconds: retryAfterSeconds,
        );
      }
      throw LocationApiException(
        kind: LocationApiErrorKind.server,
        code: 'INVALID_JSON_RESPONSE',
        message:
            'Máy chủ trả về dữ liệu không hợp lệ (HTTP ${response.statusCode}).',
        statusCode: response.statusCode,
      );
    }

    if (decoded['ok'] == true &&
        response.statusCode >= 200 &&
        response.statusCode < 300) {
      final data = decoded['data'];
      if (data is Map<String, dynamic>) {
        return data;
      }
      throw const LocationApiException(
        kind: LocationApiErrorKind.server,
        code: 'MISSING_DATA_OBJECT',
        message: 'Phản hồi máy chủ thiếu trường data hợp lệ.',
      );
    }

    final errorObj = decoded['error'];
    final rawCode = errorObj is Map<String, dynamic> ? errorObj['code'] : null;
    final rawMessage = errorObj is Map<String, dynamic>
        ? errorObj['message']
        : null;
    final code = rawCode is String && rawCode.trim().isNotEmpty
        ? rawCode.trim()
        : 'HTTP_${response.statusCode}';
    final message = rawMessage is String && rawMessage.trim().isNotEmpty
        ? rawMessage.trim()
        : 'Yêu cầu thất bại (HTTP ${response.statusCode}).';

    final LocationApiErrorKind kind;
    if (response.statusCode == 401) {
      kind = LocationApiErrorKind.unauthorized;
    } else if (response.statusCode == 403) {
      kind = LocationApiErrorKind.forbidden;
    } else if (response.statusCode == 409 &&
        code == 'LOCATION_SHARING_DISABLED') {
      kind = LocationApiErrorKind.sharingDisabled;
    } else if (response.statusCode == 409 &&
        code == 'CONSENT_VERSION_MISMATCH') {
      kind = LocationApiErrorKind.consentVersionMismatch;
    } else if (response.statusCode == 409 && code == 'SHARING_STATE_CONFLICT') {
      kind = LocationApiErrorKind.sharingStateConflict;
    } else if (response.statusCode == 429 || code == 'RATE_LIMIT_EXCEEDED') {
      kind = LocationApiErrorKind.rateLimited;
    } else if (response.statusCode == 400 || response.statusCode == 422) {
      kind = LocationApiErrorKind.validation;
    } else {
      kind = LocationApiErrorKind.server;
    }

    throw LocationApiException(
      kind: kind,
      code: code,
      message: message,
      statusCode: response.statusCode,
      retryAfterSeconds: retryAfterSeconds,
    );
  }
}
