/// Cấu hình địa chỉ backend cho phân hệ Thiên.
/// Mặc định trỏ tới `10.0.2.2` (Android Emulator tới máy host) và có thể truyền qua `--dart-define`.
class ThienApiConfig {
  const ThienApiConfig({required this.apiBaseUrl, required this.wsUrl});

  final String apiBaseUrl;
  final String wsUrl;

  factory ThienApiConfig.fromEnvironment() {
    const apiBase = String.fromEnvironment(
      'CMP177_API_BASE_URL',
      defaultValue: 'http://10.0.2.2/cmp177/backend/api',
    );
    const ws = String.fromEnvironment(
      'CMP177_WS_URL',
      defaultValue: 'ws://10.0.2.2:8081',
    );
    return const ThienApiConfig(apiBaseUrl: apiBase, wsUrl: ws);
  }
}
