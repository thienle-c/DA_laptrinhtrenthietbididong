# TÀI LIỆU TÍCH HỢP PHÂN HỆ BẢN ĐỒ GPS & CHIA SẺ VỊ TRÍ (PROMPT 07)

Dự án: **Ứng dụng quản lý và hỗ trợ đoàn du lịch** — Môn CMP177 (HUTECH)  
Thành viên phụ trách: **Thiện**  
Công nghệ: **Flutter/Dart (`flutter_map`, `latlong2`, `geolocator`), PHP REST API, MySQL 8.0, SQLite, PHP WebSocket (tái sử dụng hệ thống WebSocket chung của Thiên, KHÔNG dùng Firebase)**.

---

## 1. Kiến trúc GPS hoàn chỉnh

```text
[UnifiedShell (Việt)] ── Tab "Đoàn của tôi" ──► [PersonalMapScreen (Thiện)]
   │                                                 ├── PersonalMapController (GPS cá nhân, Prompt 01)
   │ (Sở hữu chung theo phiên đăng nhập)             ├── LocationSharingController (Chia sẻ tự nguyện, Prompt 04/04.1/05)
   └──────────────────────────────────────────────►  │    └── SqlitePendingRevokeStore (chỉ lưu pending revoke)
                                                     └── GroupLocationsController (Theo dõi đoàn, Prompt 05/06/07)
                                                          ├── LocationApiService (GET /locations/index.php)
                                                          └── ChatWebSocketClient (tái sử dụng từ Thiên)
                                                               │
                                                               ▼
                                          PHP REST API + Shared PHP WebSocket Server
                                          (backend/api/locations/* + backend/websocket/server.php)
                                                               │
                                                               ▼
                                          MySQL 8.0 (location_shares, group_locations, location_ws_outbox)
```

---

## 2. Cấu trúc thư mục phân hệ GPS

### Flutter (`lib/features/map/`)
- `models/personal_location.dart` — Tọa độ GPS cá nhân & kết quả định vị.
- `models/location_sharing_models.dart` — Trạng thái chia sẻ (`LocationSharingState`), payload gửi GPS (`LocationUpdateRequest`), kết quả cập nhật (`LocationUpdateResult`), lỗi API (`LocationApiException`).
- `models/group_member_location.dart` — Model `GroupMemberRole`, `GroupMemberLocation`, `GroupLocationsSnapshot` (parse an toàn, chống `NaN`/`Infinity`, không gán `(0,0)`).
- `models/location_realtime_event.dart` — Parser an toàn cho `location.updated`, `location.revoked`, `location.snapshot_required`.
- `services/personal_gps_service.dart` — Gói `geolocator`, chỉ xin quyền khi dùng ứng dụng (foreground).
- `services/location_api_service.dart` — Gọi 4 endpoint PHP REST API qua Bearer Token.
- `services/pending_revoke_store.dart` — Lưu yêu cầu thu hồi đang chờ vào SQLite theo `(user_id, group_id)` (KHÔNG lưu lịch sử tọa độ).
- `controllers/personal_map_controller.dart` — Điều phối GPS cá nhân & trạng thái lỗi tile/GPS.
- `controllers/location_sharing_controller.dart` — Điều phối bật/tắt chia sẻ, `consent_version`, hàng đợi tuần tự hóa thao tác, pending revoke và logout an toàn.
- `controllers/group_locations_controller.dart` — Điều phối WebSocket realtime, đồng bộ snapshot sau join (FIX 07.1), xử lý tràn buffer (FIX 07.2), đồng hồ đơn điệu TTL (FIX 07.3), ẩn marker khi mất kết nối & REST fallback tôn trọng `Retry-After` (FIX 07.4).
- `widgets/location_sharing_panel.dart` — Bảng điều khiển bật/tắt chia sẻ & hộp thoại đồng ý đầy đủ 5 nội dung.
- `widgets/group_map_widgets.dart` — Marker phân biệt vai trò (màu + icon + nhãn) và thanh trạng thái kết nối.
- `widgets/member_location_sheet.dart` — Bottom sheet chi tiết marker, tự đóng khi thu hồi/hết hạn.
- `screens/personal_map_screen.dart` — Màn hình bản đồ đoàn tích hợp đầy đủ, chống overflow trên màn hình nhỏ & chữ lớn.

### Backend (`backend/`)
- `api/locations/sharing.php` — API 01 (`GET`) & API 02 (`PUT`) trạng thái chia sẻ.
- `api/locations/me.php` — API 03 (`PUT`) gửi tọa độ GPS mới nhất.
- `api/locations/index.php` — API 04 (`GET`) danh sách vị trí hợp lệ trong đoàn (kèm `consent_version`).
- `core/LocationRepository.php`, `LocationConfig.php`, `LocationValidation.php`, `LocationRateLimiter.php`, `LocationApiException.php`.
- `websocket/server.php` — Máy chủ WebSocket dùng chung, bổ sung `wsPollLocations()` (250ms) và `leave_group`.
- `database/migrations/004_*`, `005_*`, `006_gps_realtime_outbox.sql` (+ rollback).

---

## 3. Cơ chế đồng bộ Snapshot, Buffer, TTL và REST Fallback (Hardening PROMPT 07)

1. **Snapshot sau WebSocket join (FIX 07.1):**
   - Mỗi lần nhận `joined_group`, controller tăng `_wsConnectionGeneration` và mở chu kỳ đồng bộ mới (`_syncCycleId`), luôn gửi yêu cầu REST snapshot **mới** gắn với chu kỳ đó.
   - Mọi snapshot tiền-join hoặc thuộc chu kỳ/kết nối cũ trả về muộn đều bị bỏ qua, tuyệt đối không xác nhận trạng thái `"Trực tiếp"`.
2. **Xử lý tràn buffer (FIX 07.2):**
   - Khi số event đến trong lúc `synchronizing` vượt `maxSyncBufferSize` (100): đánh dấu chu kỳ không đáng tin cậy, **không áp dụng snapshot cũ**, xóa sạch marker từ xa chưa xác minh (giữ nguyên bản đồ và GPS cá nhân), và lên lịch chu kỳ đồng bộ lại có backoff và giới hạn retry (`maxSyncRetries = 3`).
3. **TTL & đồng hồ server đơn điệu (FIX 07.3):**
   - Thời gian server ước tính được neo bằng `server_time_utc` + `Stopwatch` đơn điệu (`monotonicMs`).
   - `_updateServerTimeAnchor()` so sánh với `estimatedServerNowUtc` hiện tại để thời gian server không bao giờ chạy lùi khi nhận sự kiện đến muộn; chỉnh lùi đồng hồ điện thoại không thể kéo dài TTL (180s).
4. **Mất kết nối & REST fallback (FIX 07.4):**
   - Khi WebSocket ngắt (`reconnecting`/`disconnected`): xóa ngay marker từ xa chưa xác minh lại, rời trạng thái `"Trực tiếp"`, chuyển sang REST polling (10s) và chỉ hiển thị lại marker khi có snapshot hợp lệ.
   - Khi nhận HTTP `429` kèm `Retry-After`: nút làm mới thủ công cũng tôn trọng thời gian chờ bắt buộc của máy chủ.

---

## 4. Quyền riêng tư

- Chỉ thành viên `active` thuộc đoàn `active` mới được chia sẻ hoặc xem vị trí trong đoàn đó.
- Tắt chia sẻ: dừng GPS cục bộ ngay lập tức, lưu `pending_revoke` xuống SQLite trước khi gọi API tắt, xóa tọa độ trong MySQL và phát `location.revoked` (không chứa tọa độ) qua WebSocket.
- Không lưu lịch sử tọa độ thành viên vào SQLite; không chạy GPS nền; không hiển thị email/SĐT/token trong popup hay log.
- Hộp thoại đồng ý lần đầu nêu rõ ai có thể xem, mục đích, phạm vi foreground, quyền tắt bất kỳ lúc nào và tách biệt hoàn toàn với GPS điểm danh QR.

---

## 5. Điểm tích hợp với 4 thành viên còn lại

| Thành viên | Điểm tích hợp | Trạng thái |
|---|---|---|
| **Tâm** (Auth/Tour) | Tái sử dụng `AuthSessionProvider`, `AuthMiddleware`, `user_tokens`, luồng `UnifiedShell._logout()` gọi `revokeBeforeLogout()`. | Đã tích hợp |
| **Việt** (UI/Lịch trình) | Tái sử dụng `previewTheme`, `StatusPill`, 5 tab của `UnifiedShell` (mở bản đồ từ tab "Đoàn của tôi"). Không đụng SQLite lịch trình. | Đã tích hợp |
| **Thiên** (Chat/WS) | Tái sử dụng `backend/websocket/server.php` và `ChatWebSocketClient`. Không làm gián đoạn chat/thông báo (đã test song song). | Đã tích hợp |
| **Thuận** (Đoàn/QR) | Chuẩn bị sẵn `LocationRepository::revokeSharingInsideTransaction($pdo, $groupId, $userId)` để gọi trong cùng transaction khi thành viên rời/bị xóa khỏi đoàn. | **PENDING INTEGRATION** (chưa có API rời đoàn của Thuận trong repo) |

---

## 6. Hướng dẫn chạy & kiểm thử

- **PHP REST API:** `php -S 0.0.0.0:8080 -t backend/api`
- **WebSocket Server:** `php backend/websocket/server.php`
- **Flutter Analyze & Test:** `flutter analyze --no-pub lib/features/map lib/app/unified_shell.dart test/map` và `flutter test --no-pub`
- **Backend & WS Integration (DB cô lập):** chạy `backend/tests/gps_database_test.php`, `backend/tests/gps_api_integration_test.php`, `backend/tests/websocket_protocol_test.php`, `backend/tests/gps_websocket_integration_test.php`.
- **Build Android Debug APK (Windows):** `.\gradlew.bat assembleDebug -Pkotlin.incremental=false -Ptarget=lib/main_integration.dart`

---

## 7. Giới hạn còn tồn tại & Việc cần làm cho PROMPT 08

1. **Kiểm thử thực tế trên 2 thiết bị / emulator Android:** chưa thực hiện chạy tay E2E hai tài khoản đồng thời trên mạng LAN (`NOT TESTED`).
2. **Tích hợp rời/xóa thành viên của Thuận:** đang ở trạng thái `PENDING INTEGRATION` chờ module quản lý đoàn của Thuận được hợp nhất vào repository.
3. **Thứ tự thao tác enable timeout vs disable trên server:** phía Flutter đã tuần tự hóa hàng đợi và giữ `pending_revoke`; nếu nhóm muốn bảo đảm tuyệt đối thứ tự khi mạng rớt gói đến lệch thứ tự ở tầng HTTP, đề xuất thảo luận bổ sung trường tùy chọn `client_op_seq` ở PROMPT 08 (chưa tự ý sửa hợp đồng API dùng chung).
4. **PROMPT 08:** Kiểm thử nghiệm thu E2E hai thiết bị thật, chụp ảnh màn hình demo báo cáo đồ án, hoàn tất tích hợp điểm gọi `revokeSharingInsideTransaction()` với Thuận và chuẩn bị slide/tài liệu bảo vệ môn CMP177.
