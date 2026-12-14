import 'package:material_ui/material_ui.dart';

import '../data/preview_store.dart';
import '../models/preview_models.dart';
import '../widgets/preview_widgets.dart';
import 'tour_screens.dart';

class SplashScreen extends StatelessWidget {
  const SplashScreen({super.key, required this.onContinue});
  final VoidCallback onContinue;
  @override
  Widget build(BuildContext context) => Scaffold(
    body: SafeArea(
      child: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(32),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 480),
            child: Column(
              children: [
                const Icon(
                  Icons.travel_explore,
                  size: 96,
                  color: Color(0xFF0F4C81),
                ),
                const SizedBox(height: 32),
                Text(
                  'Cùng đi, cùng khám phá.',
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.headlineLarge
                      ?.copyWith(fontWeight: FontWeight.w800),
                ),
                const SizedBox(height: 16),
                const Text(
                  'Một hành trình trọn vẹn,\nmột kết nối gần hơn.',
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 32),
                const MockBanner(),
                PrimaryAction('Bắt đầu hành trình', onContinue),
                const SizedBox(height: 24),
                const Text(
                  'CMP177 · HUTECH\nQuản lý và hỗ trợ đoàn du lịch',
                  textAlign: TextAlign.center,
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}

class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key, required this.store, required this.onLogin});
  final PreviewStore store;
  final VoidCallback onLogin;
  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final _form = GlobalKey<FormState>();
  final _email = TextEditingController(text: 'member@example.test');
  final _password = TextEditingController(text: 'demo1234');
  PreviewRole _role = PreviewRole.member;
  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => PreviewPage(
    title: 'Chào mừng bạn trở lại',
    children: [
      const SectionHeading(
        'Hành trình mới đang chờ',
        subtitle: 'Đăng nhập mô phỏng để khám phá giao diện.',
      ),
      Form(
        key: _form,
        child: Column(
          children: [
            PreviewField(
              label: 'Email',
              controller: _email,
              email: true,
              validator: emailValidator,
            ),
            PreviewField(
              label: 'Mật khẩu mẫu',
              controller: _password,
              obscure: true,
              validator: (v) =>
                  (v?.length ?? 0) < 6 ? 'Nhập ít nhất 6 ký tự mẫu' : null,
            ),
            DropdownButtonFormField<PreviewRole>(
              initialValue: _role,
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'Vai trò xem trước'),
              items: const [
                DropdownMenuItem(
                  value: PreviewRole.member,
                  child: Text('Thành viên'),
                ),
                DropdownMenuItem(
                  value: PreviewRole.leader,
                  child: Text('Trưởng đoàn'),
                ),
              ],
              onChanged: (v) => setState(() => _role = v!),
            ),
            PrimaryAction('Đăng nhập mô phỏng', () {
              if (!_form.currentState!.validate()) return;
              widget.store.update(
                () => widget.store.user = widget.store.users.firstWhere(
                  (user) => user.role == _role,
                ),
              );
              widget.onLogin();
            }),
            TextButton(
              onPressed: () => openPreview(context, const RegistrationScreen()),
              child: const Text('Chưa có tài khoản? Đăng ký'),
            ),
          ],
        ),
      ),
      const InfoCard(
        title: 'Chỉ dùng thông tin mẫu',
        subtitle: 'Không xác thực hoặc lưu mật khẩu. Dùng địa chỉ example.test để thử giao diện.',
      ),
    ],
  );
}

String? emailValidator(String? value) =>
    RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$').hasMatch(value ?? '')
    ? null
    : 'Email chưa đúng định dạng';

class RegistrationScreen extends StatefulWidget {
  const RegistrationScreen({super.key});
  @override
  State<RegistrationScreen> createState() => _RegistrationScreenState();
}

class _RegistrationScreenState extends State<RegistrationScreen> {
  final _form = GlobalKey<FormState>();
  final _name = TextEditingController(),
      _email = TextEditingController(),
      _password = TextEditingController(),
      _confirm = TextEditingController();
  @override
  void dispose() {
    for (final c in [_name, _email, _password, _confirm]) {
      c.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => PreviewPage(
    title: 'Tạo tài khoản',
    children: [
      Form(
        key: _form,
        child: Column(
          children: [
            PreviewField(label: 'Họ và tên mẫu', controller: _name),
            PreviewField(
              label: 'Email',
              controller: _email,
              email: true,
              validator: emailValidator,
            ),
            PreviewField(
              label: 'Mật khẩu mẫu',
              controller: _password,
              obscure: true,
              validator: (v) =>
                  (v?.length ?? 0) < 6 ? 'Nhập ít nhất 6 ký tự' : null,
            ),
            PreviewField(
              label: 'Nhập lại mật khẩu',
              controller: _confirm,
              obscure: true,
              validator: (v) => v != _password.text || (v?.isEmpty ?? true)
                  ? 'Mật khẩu chưa khớp'
                  : null,
            ),
            PrimaryAction('Đăng ký mô phỏng', () {
              if (_form.currentState!.validate()) {
                Navigator.pop(context);
                previewSnack(
                  context,
                  'Biểu mẫu hợp lệ. Chưa tạo tài khoản thật.',
                );
              }
            }),
          ],
        ),
      ),
    ],
  );
}

class AccountScreen extends StatelessWidget {
  const AccountScreen({super.key, required this.store, required this.onLogout});
  final PreviewStore store;
  final VoidCallback onLogout;
  @override
  Widget build(BuildContext context) => PreviewPage(
    title: 'Tài khoản',
    children: [
      const Center(
        child: CircleAvatar(
          radius: 36,
          child: Icon(Icons.person_outline, size: 40),
        ),
      ),
      SectionHeading(store.user.name, subtitle: store.user.email),
      StatusPill(store.isLeader ? 'Trưởng đoàn · Mock' : 'Thành viên · Mock'),
      const SizedBox(height: 24),
      InfoCard(
        title: 'Chỉnh sửa hồ sơ',
        icon: Icons.edit_outlined,
        onTap: () => openPreview(context, EditProfileScreen(store: store)),
      ),
      InfoCard(
        title: 'Tour đã đặt',
        subtitle: '${store.bookings.length} lượt đặt mẫu',
        icon: Icons.luggage_outlined,
        onTap: () => openPreview(context, BookingsScreen(store: store)),
      ),
      SwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: const Text('Xem vai trò trưởng đoàn'),
        subtitle: const Text('Mô phỏng menu; không phải phân quyền bảo mật.'),
        value: store.isLeader,
        onChanged: (v) => store.update(
          () => store.user = store.users.firstWhere(
            (user) =>
                user.role == (v ? PreviewRole.leader : PreviewRole.member),
          ),
        ),
      ),
      SwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: const Text('Giao diện tối'),
        value: store.themeMode == ThemeMode.dark,
        onChanged: (v) => store.update(
          () => store.themeMode = v ? ThemeMode.dark : ThemeMode.light,
        ),
      ),
      PrimaryAction('Đăng xuất phiên mẫu', () async {
        if (await previewConfirm(
          context,
          'Kết thúc phiên mẫu?',
          'Các thay đổi mô phỏng trong phiên này sẽ được xóa.',
        )) {
          store.resetSession();
          onLogout();
        }
      }, icon: Icons.logout),
    ],
  );
}

class EditProfileScreen extends StatefulWidget {
  const EditProfileScreen({super.key, required this.store});
  final PreviewStore store;
  @override
  State<EditProfileScreen> createState() => _EditProfileScreenState();
}

class _EditProfileScreenState extends State<EditProfileScreen> {
  final _form = GlobalKey<FormState>();
  late final _name = TextEditingController(text: widget.store.user.name);
  late final _email = TextEditingController(text: widget.store.user.email);
  @override
  void dispose() {
    _name.dispose();
    _email.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => PreviewPage(
    title: 'Chỉnh sửa hồ sơ',
    children: [
      Form(
        key: _form,
        child: Column(
          children: [
            PreviewField(label: 'Họ và tên mẫu', controller: _name),
            PreviewField(
              label: 'Email',
              controller: _email,
              email: true,
              validator: emailValidator,
            ),
            PrimaryAction('Lưu hồ sơ mẫu', () {
              if (!_form.currentState!.validate()) return;
              widget.store.update(
                () => widget.store.user = PreviewUser(
                  _name.text.trim(),
                  _email.text.trim(),
                  widget.store.user.role,
                ),
              );
              Navigator.pop(context);
            }, icon: Icons.check),
          ],
        ),
      ),
    ],
  );
}
