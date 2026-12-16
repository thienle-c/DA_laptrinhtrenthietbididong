# KỊCH BẢN DEMO BẢO VỆ ĐỒ ÁN CMP177 — PHÂN HỆ BẢN ĐỒ GPS (5–7 PHÚT)

**Người trình bày:** Thiện | **Phân hệ:** Bản đồ GPS & Chia sẻ vị trí đoàn thời gian thực.

---

## Phút 0:00 – 0:45 | Giới thiệu phạm vi & Kiến trúc
- Giới thiệu bài toán: hỗ trợ trưởng đoàn và thành viên theo dõi vị trí tự nguyện trên bản đồ OpenStreetMap để tránh lạc đoàn.
- Nhấn mạnh công nghệ thống nhất của nhóm: Flutter (`flutter_map`, `latlong2`, `geolocator`) → PHP REST API → MySQL 8.0 + PHP WebSocket (tái sử dụng server của Thiên) + SQLite (`pending_revoke`), **không dùng Firebase**.

## Phút 0:45 – 1:45 | Đăng nhập, Bản đồ cá nhân & Quyền GPS
1. Đăng nhập Tài khoản A (Trưởng đoàn) và Tài khoản B (Thành viên cùng đoàn) trên 2 thiết bị/emulator.
2. Mở tab **Đoàn của tôi → Bản đồ và chia sẻ vị trí**.
3. Chỉ rõ:
   - Bản đồ OpenStreetMap kèm attribution `© OpenStreetMap contributors`, kéo/zoom mượt.
   - Vị trí cá nhân hiển thị cục bộ kèm vòng độ chính xác.
   - Công tắc chia sẻ **mặc định TẮT** — giải thích sự khác biệt giữa quyền GPS thiết bị và sự đồng ý chia sẻ với đoàn.

## Phút 1:45 – 3:15 | Bật chia sẻ tự nguyện & Cập nhật Realtime qua WebSocket
1. Trên thiết bị A (Trưởng đoàn), bật công tắc **Chia sẻ vị trí** → chỉ rõ hộp thoại đồng ý (5 nội dung: ai xem, mục đích, foreground-only, quyền tắt, tách biệt điểm danh QR).
2. Xác nhận trên thiết bị B: nhãn trạng thái hiển thị **`Trực tiếp`**, marker **Trưởng đoàn** (màu hổ phách + icon cờ + nhãn `"Trưởng đoàn"`) xuất hiện ngay lập tức.
3. Nhấn vào marker Trưởng đoàn để mở **MemberLocationSheet** (tên, vai trò, thời gian cập nhật, độ chính xác — không lộ email/SĐT).
4. Demo nút **Tìm trưởng đoàn**, **Về vị trí hiện tại**, **Hiển thị toàn bộ vị trí hợp lệ** và chỉ rõ camera **không tự recenter** khi có sự kiện mới.

## Phút 3:15 – 4:15 | Tắt chia sẻ, Thu hồi tức thì & Bảo vệ quyền riêng tư
1. Trên thiết bị A, tắt công tắc chia sẻ.
2. Quan sát trên thiết bị B: marker Trưởng đoàn biến mất ngay qua sự kiện `location.revoked` (không chứa tọa độ), bottom sheet tự động đóng và nút **Tìm trưởng đoàn** chuyển sang trạng thái vô hiệu hóa.
3. Giải thích cơ chế `consent_version`, `state_revision` (chống request bật timeout đến muộn sau lệnh tắt) và SQLite `pending_revoke` khi tắt lúc mất mạng.

## Phút 4:15 – 5:15 | Mất kết nối, REST Fallback & Tích hợp chung
1. Tạm dừng `backend/websocket/server.php`: chỉ rõ trên ứng dụng nhãn rời **`Trực tiếp`** → **`Đang kết nối lại`** / **`Cập nhật định kỳ`**, marker chưa xác minh bị ẩn và chỉ hiển thị lại sau khi REST polling xác minh snapshot.
2. Khởi động lại `server.php`: ứng dụng tự reconnect, đồng bộ snapshot hậu-join và quay lại **`Trực tiếp`**.
3. Chuyển sang tab **Tin nhắn** và **Lịch trình**: chứng minh chat nhóm của Thiên và lịch trình offline của Việt hoạt động bình thường.

## Phút 5:15 – 6:00 | Tổng kết & Nêu rõ giới hạn
- Tóm tắt điểm mạnh: kiến trúc chuẩn, bảo mật theo đoàn, đồng hồ đơn điệu chống kéo dài TTL, 234 test tự động PASS (0 FAIL).
- Nêu trung thực giới hạn: chỉ hỗ trợ foreground (không GPS chạy nền), và điểm gọi `revokeSharingInsideTransaction()` đang chờ tích hợp vào API rời đoàn của Thuận.

## Phương án dự phòng khi mạng phòng bảo vệ gặp sự cố
- Phát Wi-Fi hotspot cục bộ từ laptop chạy sẵn PHP API (`0.0.0.0:8080`) + WebSocket (`0.0.0.0:8081`) + MySQL 8.0.
- Nếu không thể kết nối 2 điện thoại thật, chạy trực tiếp bộ test tích hợp end-to-end thật `backend/tests/gps_websocket_integration_test.php` (20 mẫu đo độ trễ thực tế) và `flutter test` trước hội đồng (tuyệt đối không dùng dữ liệu giả giả vờ là realtime thật).
