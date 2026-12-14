import 'package:material_ui/material_ui.dart';

import '../models/preview_models.dart';

void previewSnack(BuildContext context, String text) =>
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));

Future<T?> openPreview<T>(BuildContext context, Widget screen) =>
    Navigator.of(context).push<T>(MaterialPageRoute(builder: (_) => screen));

Future<bool> previewConfirm(
  BuildContext context,
  String title,
  String text,
) async =>
    await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: Text(text),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Quay lại'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Xác nhận'),
          ),
        ],
      ),
    ) ??
    false;

class PreviewPage extends StatelessWidget {
  const PreviewPage({
    super.key,
    required this.title,
    required this.children,
    this.actions = const [],
  });
  final String title;
  final List<Widget> children, actions;
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(title), actions: actions),
    body: SafeArea(
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760),
          child: ListView(
            padding: const EdgeInsets.all(16),
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            children: [const MockBanner(), ...children],
          ),
        ),
      ),
    ),
  );
}

class MockBanner extends StatelessWidget {
  const MockBanner({super.key});
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 16),
    child: Row(
      children: [
        Icon(
          Icons.science_outlined,
          size: 16,
          color: Theme.of(context).colorScheme.primary,
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            'MOCK DATA · Bản xem trước giao diện',
            style: Theme.of(context).textTheme.labelSmall,
          ),
        ),
      ],
    ),
  );
}

class SectionHeading extends StatelessWidget {
  const SectionHeading(this.text, {super.key, this.subtitle});
  final String text;
  final String? subtitle;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 8, bottom: 16),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          text,
          style: Theme.of(context).textTheme.titleLarge
              ?.copyWith(fontWeight: FontWeight.w800),
        ),
        if (subtitle != null) ...[const SizedBox(height: 8), Text(subtitle!)],
      ],
    ),
  );
}

class InfoCard extends StatelessWidget {
  const InfoCard({
    super.key,
    required this.title,
    this.subtitle,
    this.icon = Icons.info_outline,
    this.onTap,
    this.trailing,
  });
  final String title;
  final String? subtitle;
  final IconData icon;
  final VoidCallback? onTap;
  final Widget? trailing;
  @override
  Widget build(BuildContext context) => Card(
    child: ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      leading: CircleAvatar(
        backgroundColor: Theme.of(context).colorScheme.primaryContainer,
        child: Icon(
          icon,
          color: Theme.of(context).colorScheme.onPrimaryContainer,
        ),
      ),
      title: Text(title, style: const TextStyle(fontWeight: FontWeight.w600)),
      subtitle: subtitle == null
          ? null
          : Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(subtitle!),
            ),
      trailing:
          trailing ?? (onTap == null ? null : const Icon(Icons.chevron_right)),
      onTap: onTap,
    ),
  );
}

class StatusPill extends StatelessWidget {
  const StatusPill(this.text, {super.key, this.color});
  final String text;
  final Color? color;
  @override
  Widget build(BuildContext context) {
    final tone = color ?? Theme.of(context).colorScheme.primary;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(
        color: tone.withValues(alpha: .12),
        borderRadius: BorderRadius.circular(24),
      ),
      child: Text(
        text,
        style: TextStyle(
          color: tone,
          fontWeight: FontWeight.w600,
          fontSize: 12,
        ),
      ),
    );
  }
}

class PrimaryAction extends StatelessWidget {
  const PrimaryAction(
    this.label,
    this.onPressed, {
    super.key,
    this.icon = Icons.arrow_forward,
  });
  final String label;
  final VoidCallback? onPressed;
  final IconData icon;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 8),
    child: SizedBox(
      width: double.infinity,
      child: FilledButton.icon(
        onPressed: onPressed,
        icon: Icon(icon),
        label: Text(label),
      ),
    ),
  );
}

class PreviewField extends StatelessWidget {
  const PreviewField({
    super.key,
    required this.label,
    required this.controller,
    this.obscure = false,
    this.email = false,
    this.lines = 1,
    this.validator,
  });
  final String label;
  final TextEditingController controller;
  final bool obscure, email;
  final int lines;
  final String? Function(String?)? validator;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 16),
    child: TextFormField(
      controller: controller,
      obscureText: obscure,
      maxLines: lines,
      keyboardType: email
          ? TextInputType.emailAddress
          : (lines > 1 ? TextInputType.multiline : TextInputType.text),
      decoration: InputDecoration(labelText: label),
      autovalidateMode: AutovalidateMode.onUserInteraction,
      validator:
          validator ??
          (value) => value == null || value.trim().isEmpty
              ? 'Vui lòng nhập $label'
              : null,
    ),
  );
}

/// Reusable states can be exercised without making any network requests.
class DemoContent extends StatelessWidget {
  const DemoContent({
    super.key,
    required this.mode,
    required this.onChanged,
    required this.child,
  });
  final DemoView mode;
  final ValueChanged<DemoView> onChanged;
  final Widget child;
  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Wrap(
        spacing: 8,
        children: DemoView.values
            .map(
              (value) => ChoiceChip(
                label: Text(
                  ['Dữ liệu', 'Loading', 'Trống', 'Lỗi'][value.index],
                ),
                selected: mode == value,
                onSelected: (_) => onChanged(value),
              ),
            )
            .toList(),
      ),
      const SizedBox(height: 16),
      switch (mode) {
        DemoView.content => child,
        DemoView.loading => const Padding(
          padding: EdgeInsets.all(32),
          child: Column(
            children: [
              CircularProgressIndicator(),
              SizedBox(height: 16),
              Text('Đang tải dữ liệu mẫu…'),
            ],
          ),
        ),
        DemoView.empty => const InfoCard(
          title: 'Chưa có dữ liệu',
          subtitle: 'Nội dung mới sẽ xuất hiện tại đây.',
          icon: Icons.inbox_outlined,
        ),
        DemoView.error => InfoCard(
          title: 'Không thể tải dữ liệu mẫu',
          subtitle: 'Chạm để thử lại.',
          icon: Icons.cloud_off_outlined,
          onTap: () => onChanged(DemoView.content),
        ),
      },
    ],
  );
}
