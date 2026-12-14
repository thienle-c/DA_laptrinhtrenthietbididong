import 'package:material_ui/material_ui.dart';

import '../data/preview_store.dart';
import '../models/preview_models.dart';
import '../widgets/preview_widgets.dart';
import 'attendance_screens.dart';
import 'itinerary_screens.dart';
import 'map_screens.dart';
import 'message_screens.dart';

class GroupsScreen extends StatefulWidget {
  const GroupsScreen({super.key, required this.store});
  final PreviewStore store;
  @override
  State<GroupsScreen> createState() => _GroupsScreenState();
}

class _GroupsScreenState extends State<GroupsScreen> {
  DemoView _mode = DemoView.content;
  @override
  Widget build(BuildContext context) => PreviewPage(
    title: 'Đoàn của tôi',
    children: [
      const SectionHeading(
        'Đồng hành cùng nhau',
        subtitle: 'Các đoàn đã có tư cách thành viên trong dữ liệu mẫu.',
      ),
      DemoContent(
        mode: _mode,
        onChanged: (v) => setState(() => _mode = v),
        child: Column(
          children: [
            if (widget.store.groups.isEmpty)
              const InfoCard(
                title: 'Bạn chưa tham gia đoàn nào',
                subtitle: 'Đặt tour không tự động cấp tư cách thành viên.',
              ),
            for (final group in widget.store.groups)
              InfoCard(
                title: group.name,
                subtitle:
                    '${group.members.length} thành viên mẫu · ${group.destination}',
                icon: Icons.groups_outlined,
                onTap: () => openPreview(
                  context,
                  GroupDetailScreen(store: widget.store, group: group),
                ),
              ),
          ],
        ),
      ),
    ],
  );
}

class GroupDetailScreen extends StatelessWidget {
  const GroupDetailScreen({
    super.key,
    required this.store,
    required this.group,
  });
  final PreviewStore store;
  final TravelGroup group;
  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: store,
    builder: (context, _) => PreviewPage(
      title: 'Chi tiết đoàn',
      children: [
        SectionHeading(
          group.name,
          subtitle:
              '${group.destination} · ${group.members.length} thành viên mẫu',
        ),
        Wrap(
          children: [
            StatusPill(
              store.isLeader
                  ? 'Vai trò xem trước: Trưởng đoàn'
                  : 'Vai trò xem trước: Thành viên',
            ),
          ],
        ),
        const SizedBox(height: 24),
        InfoCard(
          title: 'Thành viên trong đoàn',
          icon: Icons.people_outline,
          onTap: () => openPreview(context, MembersScreen(group: group)),
        ),
        InfoCard(
          title: 'Lịch trình đoàn',
          icon: Icons.route_outlined,
          onTap: () =>
              openPreview(context, ItineraryScreen(store: store, group: group)),
        ),
        InfoCard(
          title: 'Điểm danh QR',
          icon: Icons.qr_code_scanner,
          onTap: () => openPreview(
            context,
            AttendanceScreen(store: store, group: group),
          ),
        ),
        InfoCard(
          title: 'Bản đồ đoàn',
          icon: Icons.map_outlined,
          onTap: () =>
              openPreview(context, GroupMapScreen(store: store, group: group)),
        ),
        InfoCard(
          title: 'Trò chuyện với đoàn',
          icon: Icons.chat_bubble_outline,
          onTap: () =>
              openPreview(context, GroupChatScreen(store: store, group: group)),
        ),
        if (store.isLeader)
          InfoCard(
            title: 'Quản lý đoàn',
            subtitle: 'Menu trưởng đoàn mẫu',
            icon: Icons.admin_panel_settings_outlined,
            onTap: () => openPreview(
              context,
              ManageGroupScreen(store: store, group: group),
            ),
          ),
      ],
    ),
  );
}

class MembersScreen extends StatelessWidget {
  const MembersScreen({super.key, required this.group});
  final TravelGroup group;
  @override
  Widget build(BuildContext context) => PreviewPage(
    title: 'Thành viên đoàn',
    children: [
      if (group.members.isEmpty)
        const InfoCard(title: 'Đoàn chưa có thành viên mẫu'),
      for (final member in group.members)
        InfoCard(
          title: member.name,
          subtitle: member.leader ? 'Trưởng đoàn' : 'Thành viên',
          icon: member.leader ? Icons.star_outline : Icons.person_outline,
        ),
    ],
  );
}

class ManageGroupScreen extends StatelessWidget {
  const ManageGroupScreen({
    super.key,
    required this.store,
    required this.group,
  });
  final PreviewStore store;
  final TravelGroup group;
  @override
  Widget build(BuildContext context) => PreviewPage(
    title: 'Quản lý đoàn',
    children: [
      SectionHeading(group.name),
      InfoCard(
        title: '${group.members.length} thành viên',
        subtitle: 'Danh sách mẫu',
        icon: Icons.people_outline,
        onTap: () => openPreview(context, MembersScreen(group: group)),
      ),
      PrimaryAction(
        'Tạo phiên điểm danh mẫu',
        () => openPreview(
          context,
          CreateAttendanceScreen(store: store, group: group),
        ),
        icon: Icons.qr_code,
      ),
      PrimaryAction(
        'Tạo thông báo mẫu',
        () => openPreview(context, NoticeEditorScreen(store: store)),
        icon: Icons.campaign_outlined,
      ),
      InfoCard(
        title: 'Lịch sử điểm danh',
        icon: Icons.history,
        onTap: () => openPreview(
          context,
          AttendanceHistoryScreen(store: store, group: group),
        ),
      ),
    ],
  );
}
