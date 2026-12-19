import 'dart:convert';

import 'package:material_ui/material_ui.dart';

import 'tam_api.dart';
import 'widgets.dart';

enum AccountMode { login, register, edit, password }

class AccountForm extends StatefulWidget {
  const AccountForm(this.api, {super.key, this.mode = AccountMode.login});
  final TamApi api;
  final AccountMode mode;
  @override
  State<AccountForm> createState() => _AccountFormState();
}

class _AccountFormState extends State<AccountForm> {
  final _form = GlobalKey<FormState>();
  late AccountMode _mode = widget.mode;
  late final _name = TextEditingController(text: widget.api.profile?.name);
  late final _phone = TextEditingController(text: widget.api.profile?.phone);
  late final _email = TextEditingController(text: widget.api.profile?.email);
  final _current = TextEditingController();
  final _password = TextEditingController();
  final _repeat = TextEditingController();
  bool _busy = false;
  String? _error;

  bool get _auth => _mode == AccountMode.login || _mode == AccountMode.register;
  bool get _login => _mode == AccountMode.login;
  bool get _edit => _mode == AccountMode.edit;
  bool get _change => _mode == AccountMode.password;

  @override
  void dispose() {
    for (final field in [_name, _phone, _email, _current, _password, _repeat]) {
      field.dispose();
    }
    super.dispose();
  }

  void _toggle() {
    _form.currentState?.reset();
    _password.clear();
    _repeat.clear();
    setState(() {
      _error = null;
      _mode = _login ? AccountMode.register : AccountMode.login;
    });
  }

  Future<void> _submit() async {
    if (_busy || !_form.currentState!.validate()) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      if (_edit) {
        await widget.api.editProfile(
          _name.text,
          _email.text,
          _phone.text,
          _current.text,
        );
        if (mounted) {
          Navigator.pop(context);
          ScaffoldMessenger.of(
            context,
          ).showSnackBar(const SnackBar(content: Text('Đã cập nhật hồ sơ.')));
        }
      } else if (_change) {
        await widget.api.changePassword(_current.text, _password.text);
      } else {
        await widget.api.authenticate(
          email: _email.text,
          password: _password.text,
          name: _login ? null : _name.text,
          phone: _login ? null : _phone.text,
        );
      }
    } on TamException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _field(
    TextEditingController controller,
    String label,
    IconData icon,
    TextInputType type,
    String? Function(String) validate,
  ) => Padding(
    padding: const EdgeInsets.only(bottom: 16),
    child: TextFormField(
      key: ValueKey(label),
      controller: controller,
      keyboardType: type,
      textInputAction: TextInputAction.next,
      textCapitalization: type == TextInputType.name
          ? TextCapitalization.words
          : TextCapitalization.none,
      decoration: InputDecoration(
        labelText: label,
        prefixIcon: Icon(icon),
        errorMaxLines: 2,
      ),
      validator: (s) => validate(s?.trim() ?? ''),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final title = switch (_mode) {
      AccountMode.login => 'Đăng nhập',
      AccountMode.register => 'Tạo tài khoản',
      AccountMode.edit => 'Sửa hồ sơ',
      AccountMode.password => 'Đổi mật khẩu',
    };
    final theme = Theme.of(context);
    return Scaffold(
      appBar: _auth ? null : AppBar(title: Text(title)),
      body: PageBody(
        width: 490,
        children: [
          if (_auth) ...[
            ClipRRect(
              borderRadius: BorderRadius.circular(24),
              child: Landscape(height: _login ? 178 : 104),
            ),
            const SizedBox(height: 24),
            Text(
              _login ? 'Chào mừng trở lại' : title,
              style: theme.textTheme.headlineSmall?.copyWith(
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              _login
                  ? 'Đăng nhập để tìm và quản lý tour của bạn.'
                  : 'Đăng ký để đặt tour và theo dõi yêu cầu.',
              style: TextStyle(color: theme.colorScheme.onSurfaceVariant),
            ),
            const SizedBox(height: 24),
            if (_login && widget.api.notice != null && _error == null)
              FeedbackText(widget.api.notice!, error: false),
          ],
          if (_change)
            const FeedbackText(
              'Sau khi đổi mật khẩu, bạn sẽ đăng xuất trên tất cả thiết bị.',
              error: false,
            ),
          AutofillGroup(
            child: Form(
              key: _form,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (!_login && !_change)
                    _field(
                      _name,
                      'Họ và tên',
                      Icons.person_outline,
                      TextInputType.name,
                      (s) => s.isEmpty || s.runes.length > 150
                          ? 'Nhập họ và tên, tối đa 150 ký tự.'
                          : null,
                    ),
                  if (!_change)
                    _field(
                      _email,
                      'Email',
                      Icons.mail_outline,
                      TextInputType.emailAddress,
                      (s) =>
                          s.length > 190 ||
                              !RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(s)
                          ? 'Địa chỉ email không hợp lệ.'
                          : null,
                    ),
                  if (!_login && !_change)
                    _field(
                      _phone,
                      'Số điện thoại (không bắt buộc)',
                      Icons.phone_outlined,
                      TextInputType.phone,
                      (s) =>
                          s.isNotEmpty &&
                              !RegExp(r'^\+?[0-9]{9,15}$').hasMatch(s)
                          ? 'Nhập từ 9 đến 15 chữ số.'
                          : null,
                    ),
                  if (!_auth)
                    _Secret(
                      'Mật khẩu hiện tại',
                      _current,
                      submit: _edit ? _submit : null,
                    ),
                  if (!_edit)
                    _Secret(
                      _change ? 'Mật khẩu mới' : 'Mật khẩu',
                      _password,
                      creating: !_login,
                      submit: _login ? _submit : null,
                    ),
                  if (!_login && !_edit)
                    _Secret(
                      'Nhập lại mật khẩu',
                      _repeat,
                      match: _password,
                      submit: _submit,
                    ),
                  if (_error != null) FeedbackText(_error!),
                  FilledButton(
                    onPressed: _busy ? null : _submit,
                    child: Text(
                      _busy
                          ? 'Đang xử lý…'
                          : _edit
                          ? 'Lưu thay đổi'
                          : title,
                    ),
                  ),
                  if (_auth) ...[
                    const SizedBox(height: 8),
                    TextButton(
                      onPressed: _busy ? null : _toggle,
                      child: Text(
                        _login
                            ? 'Chưa có tài khoản? Đăng ký'
                            : 'Đã có tài khoản? Đăng nhập',
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _Secret extends StatefulWidget {
  const _Secret(
    this.label,
    this.controller, {
    this.creating = false,
    this.match,
    this.submit,
  });
  final String label;
  final TextEditingController controller;
  final TextEditingController? match;
  final bool creating;
  final VoidCallback? submit;
  @override
  State<_Secret> createState() => _SecretState();
}

class _SecretState extends State<_Secret> {
  bool _hide = true;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 16),
    child: TextFormField(
      key: ValueKey(widget.label),
      controller: widget.controller,
      obscureText: _hide,
      enableSuggestions: false,
      autocorrect: false,
      textInputAction: widget.submit == null
          ? TextInputAction.next
          : TextInputAction.done,
      onFieldSubmitted: widget.submit == null ? null : (_) => widget.submit!(),
      decoration: InputDecoration(
        labelText: widget.label,
        prefixIcon: const Icon(Icons.lock_outline),
        helperText: widget.creating ? 'Ít nhất 8 ký tự' : null,
        errorMaxLines: 2,
        suffixIcon: IconButton(
          tooltip: _hide ? 'Hiện mật khẩu' : 'Ẩn mật khẩu',
          icon: Icon(
            _hide ? Icons.visibility_outlined : Icons.visibility_off_outlined,
          ),
          onPressed: () => setState(() => _hide = !_hide),
        ),
      ),
      validator: (s) {
        if (s == null || s.trim().isEmpty) return 'Vui lòng nhập mật khẩu.';
        if (widget.creating &&
            (s.runes.length < 8 || utf8.encode(s).length > 72)) {
          return 'Cần ít nhất 8 ký tự và tối đa 72 byte.';
        }
        if (widget.match != null && s != widget.match!.text) {
          return 'Mật khẩu chưa khớp.';
        }
        return null;
      },
    ),
  );
}

class AccountScreen extends StatefulWidget {
  const AccountScreen(this.api, {super.key});
  final TamApi api;
  @override
  State<AccountScreen> createState() => _AccountScreenState();
}

class _AccountScreenState extends State<AccountScreen> {
  bool _busy = false;
  void _open(AccountMode mode) {
    Navigator.push(
      context,
      MaterialPageRoute<void>(
        builder: (_) => AccountForm(widget.api, mode: mode),
      ),
    );
  }

  Future<void> _logout() async {
    if (!await confirm(
          context,
          'Đăng xuất?',
          'Bạn sẽ cần đăng nhập để xem lại các tour đã đặt.',
          'Đăng xuất',
        ) ||
        !mounted) {
      return;
    }
    setState(() => _busy = true);
    await widget.api.logout();
  }

  @override
  Widget build(BuildContext context) {
    final user = widget.api.profile;
    if (user == null) return const SizedBox.shrink();
    final theme = Theme.of(context);
    return PageBody(
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              children: [
                CircleAvatar(
                  radius: 34,
                  child: Text(
                    user.name.characters.first.toUpperCase(),
                    style: theme.textTheme.headlineMedium,
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  user.name,
                  textAlign: TextAlign.center,
                  style: theme.textTheme.titleLarge?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 8),
                Text(user.email),
                if (user.phone.isNotEmpty) Text(user.phone),
              ],
            ),
          ),
        ),
        Card(
          child: Column(
            children: [
              ListTile(
                leading: const Icon(Icons.manage_accounts_outlined),
                title: const Text('Sửa hồ sơ'),
                trailing: const Icon(Icons.chevron_right),
                onTap: _busy ? null : () => _open(AccountMode.edit),
              ),
              const Divider(height: 1),
              ListTile(
                leading: const Icon(Icons.lock_outline),
                title: const Text('Đổi mật khẩu'),
                trailing: const Icon(Icons.chevron_right),
                onTap: _busy ? null : () => _open(AccountMode.password),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        OutlinedButton.icon(
          onPressed: _busy ? null : _logout,
          icon: const Icon(Icons.logout),
          label: Text(_busy ? 'Đang đăng xuất…' : 'Đăng xuất'),
        ),
      ],
    );
  }
}
