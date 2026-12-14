import 'package:material_ui/material_ui.dart';

import '../data/preview_store.dart';
import '../models/preview_models.dart';
import '../widgets/preview_widgets.dart';

class GroupMapScreen extends StatelessWidget {
  const GroupMapScreen({super.key, required this.store, required this.group});
  final PreviewStore store;
  final TravelGroup group;
  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: store,
    builder: (context, _) => PreviewPage(
      title: 'Bản đồ đoàn',
      children: [
        SectionHeading(
          group.name,
          subtitle: 'Sơ đồ minh họa · Không phải bản đồ thực tế',
        ),
        if (!store.locationPermission)
          InfoCard(
            title: 'Chưa cấp quyền vị trí mẫu',
            subtitle: 'Chạm để xem giao diện cấp quyền.',
            icon: Icons.location_disabled_outlined,
            onTap: () =>
                openPreview(context, LocationConsentScreen(store: store)),
          ),
        if (!store.gps)
          const InfoCard(
            title: 'GPS đã tắt · Mock',
            subtitle: 'Bật trạng thái GPS mẫu để tiếp tục.',
            icon: Icons.gps_off,
          ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('GPS đang bật · Mock'),
          value: store.gps,
          onChanged: (v) => store.update(() {
            store.gps = v;
            if (!v) store.sharing = false;
          }),
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Chia sẻ vị trí với đoàn'),
          subtitle: const Text(
            'Chỉ mô phỏng; cần đồng ý riêng dù đã cấp quyền điểm danh.',
          ),
          value: store.sharing,
          onChanged: (v) {
            if (v && (!store.locationPermission || !store.gps)) {
              openPreview(context, LocationConsentScreen(store: store));
              return;
            }
            store.update(() => store.sharing = v);
          },
        ),
        const SizedBox(height: 8),
        LayoutBuilder(
          builder: (context, constraints) => SizedBox(
            height: 300,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(24),
              child: Stack(
                children: [
                  const Positioned.fill(
                    child: CustomPaint(painter: _MapPainter()),
                  ),
                  const Positioned(
                    left: 16,
                    top: 16,
                    child: StatusPill('BẢN ĐỒ MÔ PHỎNG'),
                  ),
                  for (final member in group.members)
                    Positioned(
                      left: (constraints.maxWidth - 56) * member.x,
                      top: 72 + member.y * 170,
                      child: IconButton.filled(
                        tooltip: '${member.name} · ${member.updated}',
                        style: IconButton.styleFrom(
                          backgroundColor: member.leader
                              ? const Color(0xFF0F4C81)
                              : const Color(0xFF64748B),
                          foregroundColor: Colors.white,
                        ),
                        onPressed: () => openPreview(
                          context,
                          MemberLocationScreen(member: member),
                        ),
                        icon: Icon(member.leader ? Icons.star : Icons.person),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(height: 16),
        const InfoCard(
          title: 'Vị trí thành viên là dữ liệu mẫu',
          subtitle: 'Marker của người khác độc lập với công tắc chia sẻ vị trí của bạn. Không lấy hoặc gửi tọa độ thật.',
        ),
        InfoCard(
          title: 'Thành viên đang chia sẻ · Mock',
          subtitle: '${group.members.length} vị trí mẫu',
          icon: Icons.people_outline,
          onTap: () => openPreview(context, SharedMembersScreen(group: group)),
        ),
        for (final member in group.members.where((m) => m.leader))
          InfoCard(
            title: 'Trưởng đoàn: ${member.name}',
            subtitle: member.location,
            icon: Icons.star_outline,
            onTap: () =>
                openPreview(context, MemberLocationScreen(member: member)),
          ),
      ],
    ),
  );
}

class _MapPainter extends CustomPainter {
  const _MapPainter();
  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(
      Offset.zero & size,
      Paint()..color = const Color(0xFFE5EEE5),
    );
    final park = Paint()..color = const Color(0xFFC4DCC3);
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(size.width * .08, 75, size.width * .35, 110),
        const Radius.circular(28),
      ),
      park,
    );
    final river = Paint()
      ..color = const Color(0xFFB4D8ED)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 35;
    final path = Path()
      ..moveTo(size.width * .75, 0)
      ..cubicTo(
        size.width * .35,
        100,
        size.width,
        170,
        size.width * .6,
        size.height,
      );
    canvas.drawPath(path, river);
    final road = Paint()
      ..color = Colors.white
      ..strokeWidth = 12;
    canvas.drawLine(
      Offset(0, size.height * .7),
      Offset(size.width, size.height * .35),
      road,
    );
    canvas.drawLine(
      Offset(size.width * .2, 0),
      Offset(size.width * .5, size.height),
      road,
    );
  }

  @override
  bool shouldRepaint(covariant _MapPainter oldDelegate) => false;
}

class LocationConsentScreen extends StatelessWidget {
  const LocationConsentScreen({super.key, required this.store});
  final PreviewStore store;
  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: store,
    builder: (context, _) => PreviewPage(
      title: 'Quyền & chia sẻ vị trí',
      children: [
        const Icon(Icons.location_on_outlined, size: 80),
        const SectionHeading('Bạn quyết định khi nào chia sẻ'),
        const Text(
          'Quyền vị trí và đồng ý chia sẻ là hai lựa chọn riêng biệt. Giao diện này chỉ đổi trạng thái mẫu, không hiển thị hộp thoại hệ thống.',
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Cho phép vị trí mẫu'),
          value: store.locationPermission,
          onChanged: (v) => store.update(() {
            store.locationPermission = v;
            if (!v) store.sharing = false;
          }),
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Bật GPS mẫu'),
          value: store.gps,
          onChanged: (v) => store.update(() {
            store.gps = v;
            if (!v) store.sharing = false;
          }),
        ),
        PrimaryAction('Đồng ý chia sẻ trong phiên mẫu', () {
          if (!store.locationPermission || !store.gps) {
            previewSnack(context, 'Hãy bật quyền vị trí và GPS mẫu trước.');
            return;
          }
          store.update(() => store.sharing = true);
          Navigator.pop(context);
        }, icon: Icons.share_location),
      ],
    ),
  );
}

class SharedMembersScreen extends StatelessWidget {
  const SharedMembersScreen({super.key, required this.group});
  final TravelGroup group;
  @override
  Widget build(BuildContext context) => PreviewPage(
    title: 'Vị trí thành viên',
    children: [
      if (group.members.isEmpty)
        const InfoCard(title: 'Chưa có thành viên chia sẻ vị trí mẫu'),
      for (final member in group.members)
        InfoCard(
          title: member.name,
          subtitle: '${member.location}\n${member.updated}',
          icon: Icons.location_on_outlined,
          onTap: () =>
              openPreview(context, MemberLocationScreen(member: member)),
        ),
    ],
  );
}

class MemberLocationScreen extends StatelessWidget {
  const MemberLocationScreen({super.key, required this.member});
  final GroupMember member;
  @override
  Widget build(BuildContext context) => PreviewPage(
    title: 'Chi tiết vị trí',
    children: [
      SectionHeading(
        member.name,
        subtitle: member.leader ? 'Trưởng đoàn' : 'Thành viên',
      ),
      InfoCard(
        title: member.location,
        subtitle: member.updated,
        icon: Icons.pin_drop_outlined,
      ),
      if (member.updated.contains('Vị trí cũ'))
        const InfoCard(
          title: 'Vị trí không còn cập nhật',
          subtitle:
              'Thông tin có thể đã thay đổi. Hãy liên hệ thành viên qua chat.',
          icon: Icons.update_disabled,
        ),
      const Text(
        'Vị trí mô phỏng, không dùng cho chỉ đường hoặc tính khoảng cách thực tế.',
      ),
    ],
  );
}
