import 'package:material_ui/material_ui.dart';

import '../theme/thien_theme.dart';
import '../widgets/thien_state_view.dart';

class IntegrationLoginScreen extends StatefulWidget {
  const IntegrationLoginScreen({
    super.key,
    required this.initialApiBaseUrl,
    required this.initialWsUrl,
    required this.onAuthenticate,
    this.initialError,
    this.hasPendingNotification = false,
  });

  final String initialApiBaseUrl;
  final String initialWsUrl;
  final Future<String?> Function({
    required String token,
    required String apiBaseUrl,
    required String wsUrl,
  })
  onAuthenticate;
  final String? initialError;
  final bool hasPendingNotification;

  @override
  State<IntegrationLoginScreen> createState() => _IntegrationLoginScreenState();
}

class _IntegrationLoginScreenState extends State<IntegrationLoginScreen> {
  late final TextEditingController _tokenCtrl;
  late final TextEditingController _apiCtrl;
  late final TextEditingController _wsCtrl;
  bool _obscureToken = true;
  bool _submitting = false;
  String? _errorText;

  @override
  void initState() {
    super.initState();
    _tokenCtrl = TextEditingController();
    _apiCtrl = TextEditingController(text: widget.initialApiBaseUrl);
    _wsCtrl = TextEditingController(text: widget.initialWsUrl);
    _errorText = widget.initialError;
  }

  @override
  void dispose() {
    _tokenCtrl.dispose();
    _apiCtrl.dispose();
    _wsCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_submitting) return;
    FocusManager.instance.primaryFocus?.unfocus();

    final token = _tokenCtrl.text.trim();
    final apiUrl = _apiCtrl.text.trim();
    final wsUrl = _wsCtrl.text.trim();

    if (token.isEmpty) {
      setState(() => _errorText = 'Vui lòng nhập Bearer token để kiểm thử.');
      return;
    }
    if (apiUrl.isEmpty || wsUrl.isEmpty) {
      setState(
        () => _errorText = 'Vui lòng nhập đầy đủ địa chỉ REST và WebSocket.',
      );
      return;
    }

    setState(() {
      _submitting = true;
      _errorText = null;
    });

    final err = await widget.onAuthenticate(
      token: token,
      apiBaseUrl: apiUrl,
      wsUrl: wsUrl,
    );

    if (!mounted) return;
    if (err != null) {
      setState(() {
        _submitting = false;
        _errorText = err;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text(
          'Truy cập tài khoản kiểm thử',
          style: TextStyle(fontSize: 17, fontWeight: FontWeight.w600),
        ),
      ),
      body: SafeArea(
        child: ThienResponsiveContainer(
          maxWidth: 520,
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: ThienTheme.resolve(
                      context,
                      ThienTheme.primary,
                    ).withValues(alpha: 0.08),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                      color: ThienTheme.resolve(
                        context,
                        ThienTheme.primary,
                      ).withValues(alpha: 0.28),
                    ),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Chế độ tích hợp kiểm thử (Thiên)',
                        style: Theme.of(context).textTheme.titleSmall?.copyWith(
                          color: ThienTheme.resolve(
                            context,
                            ThienTheme.primary,
                          ),
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'Màn hình này chỉ dùng Bearer token từ dữ liệu seed để kiểm thử với PHP/MySQL/WebSocket thật; không thay thế đăng nhập chính thức của Tâm.',
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: ThienTheme.resolve(
                            context,
                            ThienTheme.textPrimary,
                          ),
                          height: 1.4,
                        ),
                      ),
                    ],
                  ),
                ),
                if (widget.hasPendingNotification) ...[
                  const SizedBox(height: 12),
                  ThienConnectionBanner(
                    label: 'Bạn vừa mở ứng dụng từ một thông báo. Hãy xác thực phiên để mở đúng nội dung.',
                    color: ThienTheme.resolve(context, ThienTheme.primary),
                  ),
                ],
                const SizedBox(height: 16),
                TextField(
                  controller: _tokenCtrl,
                  enabled: !_submitting,
                  obscureText: _obscureToken,
                  autocorrect: false,
                  enableSuggestions: false,
                  decoration: InputDecoration(
                    labelText: 'Bearer token tài khoản seed',
                    hintText:
                        'Dán token của leader / member / guide / outsider...',
                    border: const OutlineInputBorder(),
                    suffixIcon: IconButton(
                      tooltip: _obscureToken ? 'Hiện token' : 'Ẩn token',
                      onPressed: () =>
                          setState(() => _obscureToken = !_obscureToken),
                      icon: Icon(
                        _obscureToken
                            ? Icons.visibility_outlined
                            : Icons.visibility_off_outlined,
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _apiCtrl,
                  enabled: !_submitting,
                  keyboardType: TextInputType.url,
                  decoration: const InputDecoration(
                    labelText: 'Địa chỉ PHP REST API',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _wsCtrl,
                  enabled: !_submitting,
                  keyboardType: TextInputType.url,
                  decoration: const InputDecoration(
                    labelText: 'Địa chỉ WebSocket',
                    border: OutlineInputBorder(),
                  ),
                ),
                if (_errorText != null) ...[
                  const SizedBox(height: 12),
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: ThienTheme.resolve(
                        context,
                        ThienTheme.danger,
                      ).withValues(alpha: 0.08),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(
                        color: ThienTheme.resolve(
                          context,
                          ThienTheme.danger,
                        ).withValues(alpha: 0.3),
                      ),
                    ),
                    child: Text(
                      _errorText!,
                      style: TextStyle(
                        color: ThienTheme.resolve(context, ThienTheme.danger),
                        fontSize: 13,
                      ),
                    ),
                  ),
                ],
                const SizedBox(height: 16),
                SizedBox(
                  height: 48,
                  child: FilledButton(
                    onPressed: _submitting ? null : _submit,
                    style: FilledButton.styleFrom(
                      backgroundColor: ThienTheme.resolve(
                        context,
                        ThienTheme.primary,
                      ),
                    ),
                    child: _submitting
                        ? const Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: Colors.white,
                                ),
                              ),
                              SizedBox(width: 10),
                              Text('Đang xác thực với máy chủ...'),
                            ],
                          )
                        : const Text('Vào ứng dụng'),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
