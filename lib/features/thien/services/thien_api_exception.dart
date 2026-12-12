enum ThienApiErrorKind { unauthorized, forbidden, validation, network, server }

class ThienApiException implements Exception {
  const ThienApiException({
    required this.kind,
    required this.code,
    required this.message,
    this.statusCode,
  });

  final ThienApiErrorKind kind;
  final String code;
  final String message;
  final int? statusCode;

  bool get isAuthFailure => kind == ThienApiErrorKind.unauthorized;
  bool get isForbidden => kind == ThienApiErrorKind.forbidden;

  @override
  String toString() => 'ThienApiException($code): $message';
}
