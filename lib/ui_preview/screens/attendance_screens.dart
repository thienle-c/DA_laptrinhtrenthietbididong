import 'package:material_ui/material_ui.dart';

import '../data/preview_store.dart';
import '../models/preview_models.dart';
import '../widgets/preview_widgets.dart';

const attendanceResults = [
  'Thành công',
  'Thất bại',
  'QR hết hạn',
  'Ngoài bán kính cho phép',
];

class AttendanceScreen extends StatelessWidget {
  const AttendanceScreen({super.key, required this.store, required this.group});
  final PreviewStore store;
  final TravelGroup group;
  @override
  Widget build(BuildContext context) => PreviewPage(
    title: 'Điểm danh',
    children: [
      SectionHeading(group.name),
      const InfoCard(
        title: 'Điểm danh mô phỏng',
        subtitle: 'QR, khoảng cách và kết quả đều là dữ liệu mẫu; không mở camera hoặc đọc GPS.',
      ),
      if (store.isLeader)
        PrimaryAction(
          'Tạo phiên QR',
          () => openPreview(
            context,
            CreateAttendanceScreen(store: store, group: group),
          ),
          icon: Icons.qr_code,
        ),
      PrimaryAction(
        'Quét QR mẫu',
        () => openPreview(context, ScanQrScreen(store: store, group: group)),
        icon: Icons.qr_code_scanner,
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

class CreateAttendanceScreen extends StatefulWidget {
  const CreateAttendanceScreen({
    super.key,
    required this.store,
    required this.group,
  });
  final PreviewStore store;
  final TravelGroup group;
  @override
  State<CreateAttendanceScreen> createState() => _CreateAttendanceScreenState();
}

class _CreateAttendanceScreenState extends State<CreateAttendanceScreen> {
  final _form = GlobalKey<FormState>();
  final _title = TextEditingController(text: 'Tập trung trước khi khởi hành');
  int _radius = 100, _duration = 5;
  @override
  void dispose() {
    _title.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => PreviewPage(
    title: 'Tạo phiên điểm danh',
    children: [
      Form(
        key: _form,
        child: Column(
          children: [
            PreviewField(label: 'Tên phiên', controller: _title),
            DropdownButtonFormField<int>(
              initialValue: _radius,
              decoration: const InputDecoration(labelText: 'Bán kính mẫu'),
              items: [50, 100, 200]
                  .map((v) => DropdownMenuItem(value: v, child: Text('$v m')))
                  .toList(),
              onChanged: (v) => setState(() => _radius = v!),
            ),
            const SizedBox(height: 16),
            DropdownButtonFormField<int>(
              initialValue: _duration,
              decoration: const InputDecoration(labelText: 'Hiệu lực mẫu'),
              items: [5, 10, 15]
                  .map(
                    (v) => DropdownMenuItem(value: v, child: Text('$v phút')),
                  )
                  .toList(),
              onChanged: (v) => setState(() => _duration = v!),
            ),
            PrimaryAction('Hiển thị QR mô phỏng', () {
              if (_form.currentState!.validate()) {
                openPreview(
                  context,
                  DisplayQrScreen(
                    title: _title.text,
                    radius: _radius,
                    duration: _duration,
                  ),
                );
              }
            }, icon: Icons.qr_code),
          ],
        ),
      ),
    ],
  );
}

class DisplayQrScreen extends StatefulWidget {
  const DisplayQrScreen({
    super.key,
    required this.title,
    required this.radius,
    required this.duration,
  });
  final String title;
  final int radius, duration;
  @override
  State<DisplayQrScreen> createState() => _DisplayQrScreenState();
}

class _DisplayQrScreenState extends State<DisplayQrScreen> {
  bool _expired = false;
  @override
  Widget build(BuildContext context) => PreviewPage(
    title: 'QR điểm danh mẫu',
    children: [
      SectionHeading(widget.title),
      Center(
        child: Container(
          padding: const EdgeInsets.all(24),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(24),
          ),
          child: const Icon(Icons.qr_code_2, size: 180, color: Colors.black),
        ),
      ),
      const SizedBox(height: 16),
      Center(
        child: StatusPill(
          _expired ? 'QR đã hết hạn · Mock' : 'QR đang hoạt động · Mock',
          color: _expired ? Colors.red : Colors.green,
        ),
      ),
      const SizedBox(height: 16),
      Text(
        'Hiệu lực minh họa: ${widget.duration} phút · Bán kính: ${widget.radius} m',
        textAlign: TextAlign.center,
      ),
      const SizedBox(height: 12),
      const Text(
        'Hình QR chỉ là biểu tượng minh họa, không chứa mã nghiệp vụ.',
        textAlign: TextAlign.center,
      ),
      PrimaryAction(
        _expired ? 'Tạo lại trạng thái QR' : 'Mô phỏng QR hết hạn',
        () => setState(() => _expired = !_expired),
        icon: Icons.refresh,
      ),
    ],
  );
}

class ScanQrScreen extends StatelessWidget {
  const ScanQrScreen({super.key, required this.store, required this.group});
  final PreviewStore store;
  final TravelGroup group;
  @override
  Widget build(BuildContext context) => PreviewPage(
    title: 'Quét QR',
    children: [
      const SectionHeading('Đưa mã QR vào khung'),
      Container(
        height: 240,
        decoration: BoxDecoration(
          color: Theme.of(context).colorScheme.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(24),
          border: Border.all(
            color: Theme.of(context).colorScheme.primary,
            width: 2,
          ),
        ),
        child: const Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.qr_code_scanner, size: 88),
              SizedBox(height: 16),
              Text('Khung camera mô phỏng'),
            ],
          ),
        ),
      ),
      const SizedBox(height: 16),
      const Text('Không mở camera và không yêu cầu quyền thiết bị.'),
      PrimaryAction(
        'Mô phỏng quét thành công',
        () => openPreview(context, GpsCheckScreen(store: store, group: group)),
      ),
      PrimaryAction('Mô phỏng QR hết hạn', () {
        store.recordAttendance(group.id, attendanceResults[2]);
        openPreview(
          context,
          AttendanceResultScreen(
            store: store,
            group: group,
            result: attendanceResults[2],
          ),
        );
      }, icon: Icons.timer_off_outlined),
    ],
  );
}

class GpsCheckScreen extends StatefulWidget {
  const GpsCheckScreen({super.key, required this.store, required this.group});
  final PreviewStore store;
  final TravelGroup group;
  @override
  State<GpsCheckScreen> createState() => _GpsCheckScreenState();
}

class _GpsCheckScreenState extends State<GpsCheckScreen> {
  String _result = attendanceResults.first;
  bool _permission = false;
  @override
  Widget build(BuildContext context) => PreviewPage(
    title: 'Kiểm tra khoảng cách GPS',
    children: [
      const Icon(Icons.my_location, size: 72),
      const SectionHeading('Kiểm tra vị trí điểm danh'),
      SwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: const Text('Quyền vị trí cho điểm danh · Mock'),
        subtitle: const Text('Độc lập với đồng ý chia sẻ vị trí đoàn.'),
        value: _permission,
        onChanged: (v) => setState(() => _permission = v),
      ),
      InfoCard(
        title: _permission
            ? 'Khoảng cách mô phỏng: ${_result == attendanceResults[3] ? 250 : 45} m'
            : 'Chưa cấp quyền vị trí mẫu',
        subtitle: 'Bán kính cho phép: 100 m · Không đọc tọa độ thật.',
        icon: Icons.radar,
      ),
      DropdownButtonFormField<String>(
        initialValue: _result,
        isExpanded: true,
        decoration: const InputDecoration(labelText: 'Kịch bản kiểm thử UI'),
        items: attendanceResults
            .map((v) => DropdownMenuItem(value: v, child: Text(v)))
            .toList(),
        onChanged: (v) => setState(() => _result = v!),
      ),
      PrimaryAction('Xem kết quả mẫu', () {
        if (!_permission) {
          previewSnack(context, 'Hãy bật quyền vị trí mô phỏng cho điểm danh.');
          return;
        }
        widget.store.recordAttendance(widget.group.id, _result);
        openPreview(
          context,
          AttendanceResultScreen(
            store: widget.store,
            group: widget.group,
            result: _result,
          ),
        );
      }),
    ],
  );
}

class AttendanceResultScreen extends StatelessWidget {
  const AttendanceResultScreen({
    super.key,
    required this.store,
    required this.group,
    required this.result,
  });
  final PreviewStore store;
  final TravelGroup group;
  final String result;
  @override
  Widget build(BuildContext context) {
    final success = result == attendanceResults.first;
    return PreviewPage(
      title: 'Kết quả điểm danh',
      children: [
        Icon(
          success ? Icons.check_circle_outline : Icons.error_outline,
          size: 88,
          color: success ? Colors.green : Colors.red,
        ),
        SectionHeading(
          result,
          subtitle: 'Kết quả mô phỏng; chưa ghi nhận điểm danh thật.',
        ),
        Text(switch (result) {
          'Thành công' => 'Bạn đang ở trong phạm vi cho phép của phiên mẫu.',
          'QR hết hạn' => 'Vui lòng yêu cầu trưởng đoàn tạo phiên QR mới.',
          'Ngoài bán kính cho phép' =>
            'Hãy di chuyển đến điểm tập trung và thử lại.',
          _ => 'Không thể kiểm tra phiên mẫu. Vui lòng thử lại.',
        }),
        PrimaryAction(
          'Xem lịch sử mẫu',
          () => openPreview(
            context,
            AttendanceHistoryScreen(store: store, group: group),
          ),
          icon: Icons.history,
        ),
        OutlinedButton(
          onPressed: () => Navigator.pop(context),
          child: Text(success ? 'Quay lại' : 'Thử lại'),
        ),
      ],
    );
  }
}

class AttendanceHistoryScreen extends StatelessWidget {
  const AttendanceHistoryScreen({
    super.key,
    required this.store,
    required this.group,
  });
  final PreviewStore store;
  final TravelGroup group;
  @override
  Widget build(BuildContext context) {
    final records = store.attendance
        .where((a) => a.groupId == group.id)
        .toList()
        .reversed;
    return PreviewPage(
      title: 'Lịch sử điểm danh',
      children: [
        if (records.isEmpty)
          const InfoCard(
            title: 'Chưa có lượt điểm danh mẫu',
            subtitle: 'Thử quét QR mô phỏng để xem kết quả tại đây.',
          ),
        for (final record in records)
          InfoCard(
            title: record.result,
            subtitle: record.time,
            icon: Icons.fact_check_outlined,
          ),
      ],
    );
  }
}
