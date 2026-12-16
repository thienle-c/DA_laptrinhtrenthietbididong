# TÀI LIỆU NGHIỆM THU CUỐI CÙNG — PHÂN HỆ BẢN ĐỒ GPS & CHIA SẺ VỊ TRÍ

**Đồ án:** Ứng dụng quản lý và hỗ trợ đoàn du lịch — Môn CMP177 (HUTECH)  
**Thành viên phụ trách:** Thiện  
**Công nghệ sử dụng:** Flutter/Dart (`flutter_map`, `latlong2`, `geolocator`), PHP REST API, MySQL 8.0, SQLite, PHP WebSocket (tái sử dụng hệ thống chung của Thiên, **KHÔNG sử dụng Firebase**).

---

## 1. Mục tiêu chức năng & 2. Phạm vi phụ trách của Thiện
- Hiển thị bản đồ OpenStreetMap (kéo, phóng to/thu nhỏ, tuân thủ tile policy & attribution).
- Định vị GPS cá nhân trên thiết bị (chỉ chạy ở foreground khi mở ứng dụng).
- Bật/tắt chia sẻ vị trí tự nguyện theo đoàn với hộp thoại đồng ý rõ ràng.
- Hiển thị vị trí trưởng đoàn, hướng dẫn viên và thành viên cùng đoàn đồng ý chia sẻ.
- Cập nhật vị trí thời gian thực qua WebSocket và tự động chuyển sang REST polling khi mất kết nối.

## 3. Kiến trúc hệ thống & 4. Sơ đồ luồng dữ liệu
```text
Flutter App (UnifiedShell -> PersonalMapScreen)
 ├── PersonalMapController       -> GPS cá nhân cục bộ (geolocator)
 ├── LocationSharingController   -> PUT /locations/sharing.php & PUT /locations/me.php (Bearer Token)
 │    └── SqlitePendingRevokeStore (chỉ lưu pending_revoke theo user_id + group_id)
 └── GroupLocationsController    -> GET /locations/index.php + Shared ChatWebSocketClient
      │
      ▼
PHP Backend (backend/api/locations/* + backend/websocket/server.php)
 ├── LocationRepository (Transaction + SELECT FOR UPDATE + lock order thống nhất)
 ├── LocationRateLimiter (File lock 30 req/phút/người/đoàn, trả 429 + Retry-After)
 └── wsPollLocations() (250ms) -> re-verify DB live -> wsBroadcastToGroup() (re-verify từng người nhận)
      │
      ▼
MySQL 8.0 (location_shares [consent_version + state_revision], group_locations, location_ws_outbox)
```

## 5. Cấu trúc thư mục
- **Flutter:** `lib/features/map/{models,services,controllers,widgets,screens}/`, tích hợp trong `lib/app/unified_shell.dart`.
- **Backend:** `backend/api/locations/{sharing,me,index}.php`, `backend/core/Location*.php`, `backend/websocket/server.php`, `backend/database/migrations/004–007`.
- **Tests:** `test/map/` (5 bộ test Flutter), `backend/tests/gps_{database,api_integration,websocket_integration}_test.php`.

## 6. Database GPS
- `location_shares (group_id, user_id, is_enabled, consent_version, state_revision, consent_updated_at_utc)` — PK `(group_id, user_id)`, mặc định `is_enabled = 0`.
- `group_locations (group_id, user_id, consent_version, latitude, longitude, accuracy_m, captured_at_utc, received_at_utc)` — PK `(group_id, user_id)`, 5 `CHECK` constraints, độ phân giải `DATETIME(3)`, chỉ lưu vị trí mới nhất.
- `location_ws_outbox (group_id, user_id, event_type, consent_version, event_seq, updated_at_utc)` — PK `(group_id, user_id)`, không lưu tọa độ, không tích lũy lịch sử GPS.
- Migrations: `004`, `005`, `006`, `007` đều có file rollback tương ứng và đã kiểm thử đầy đủ (gồm chạy lặp 0 ALTER, gián đoạn giữa chừng, rollback bảo toàn dữ liệu) trên MySQL 8.0.30 cô lập. Lưu ý: rollback Migration 007 sẽ gỡ cột `state_revision` nên chỉ thực hiện khi đã phối hợp đồng bộ phiên bản PHP Backend tương ứng.

## 7. REST API & 8. WebSocket Events
- `GET /locations/sharing.php?group_id={id}` — Trả `{ group_id, is_enabled, consent_version, state_revision, consent_updated_at_utc }`.
- `PUT /locations/sharing.php?group_id={id}` — Khi bật (`is_enabled: true`), **bắt buộc** truyền `expected_state_revision` (số nguyên `>= 0`; thiếu/sai kiểu trả `400 INVALID_REQUEST`, không khớp trả `409 SHARING_STATE_CONFLICT`). Khi tắt (`is_enabled: false`), không bắt buộc `expected_state_revision` (ưu tiên quyền riêng tư, bỏ qua revision cũ).
- `PUT /locations/me.php?group_id={id}` — Body `{ latitude, longitude, accuracy_m, captured_at_utc, consent_version }`. Trả `updated` hoặc `ignored_stale_or_duplicate`.
- `GET /locations/index.php?group_id={id}` — Trả `{ group_id, server_time_utc, location_ttl_seconds, locations[] }` (có `consent_version`, không PII).
- WebSocket (server-only): `location.updated`, `location.revoked` (không tọa độ), `location.snapshot_required`.

## 9–14. Quy trình chia sẻ, OCC, Snapshot/Buffer, TTL, REST Fallback & Quyền riêng tư
- **Kiểm soát thứ tự bật/tắt (FIX 08.1 & 08.1.1–08.1.2):** `location_shares.state_revision` (khác `consent_version`) tăng trên mỗi thao tác tắt/bật. Thao tác bật bắt buộc `expected_state_revision` ở cả PHP endpoint, `LocationRepository`, `HttpLocationApiService` lẫn `LocationSharingController` (tự đồng bộ `GET` trước khi bật nếu chưa có `state_revision`). Thao tác tắt luôn được ưu tiên quyền riêng tư; request bật bị timeout hoặc từ thiết bị khác dùng revision cũ bị từ chối `409 SHARING_STATE_CONFLICT`.
- **Snapshot, Buffer & Bounded Retry (FIX 07.1–07.2, 08.4, 08.1.3):** Chỉ snapshot yêu cầu *sau* `joined_group` mới được xác nhận trạng thái `"Trực tiếp"`; buffer tràn (max 100) hủy chu kỳ hiện tại, xóa marker chưa xác minh và đồng bộ lại có backoff; sự kiện `location.snapshot_required` liên tiếp được gộp, không dùng `Duration.zero`, giới hạn tối đa `maxSyncRetries` lần thử rồi chuyển an toàn sang `pollingFallback`.
- **TTL (FIX 07.3):** 180 giây, kiểm tra cả `captured_at_utc` và `received_at_utc`, neo `server_time_utc` vào `Stopwatch` đơn điệu (không chạy lùi, không bị kéo dài khi chỉnh đồng hồ máy).
- **REST Fallback & Retry-After (FIX 07.4, 08.3):** Mất WebSocket lập tức xóa marker chưa xác minh và chuyển sang REST polling (10s); mọi đường gọi đều tôn trọng `Retry-After` khi gặp HTTP 429.
- **Quyền riêng tư (FIX 08.5–08.6):** Hộp thoại đồng ý ràng buộc chặt `(userId, groupId, generation)`; `MemberLocationSheet` ràng buộc `(groupId, userId)` và tự đóng khi thu hồi/đổi đoàn/hết TTL; không lưu lịch sử vị trí vào SQLite.

## 15–18. Tích hợp với 4 thành viên còn lại
- **Tâm (Auth/Tour):** Tái sử dụng `AuthSessionProvider`, `AuthMiddleware`, `user_tokens`, luồng logout gọi `revokeBeforeLogout()`.
- **Thuận (Đoàn/QR):** Tái sử dụng `group_id`/`role`, tách biệt hoàn toàn GPS điểm danh QR; hàm `LocationRepository::revokeSharingInsideTransaction()` đã hỗ trợ cả thành viên chưa từng có bản ghi `location_shares` (chèn `state_revision = 1` để chặn request bật cũ `rev = 0` với HTTP `409`) và sẵn sàng tích hợp (`PENDING INTEGRATION` chờ API rời đoàn của Thuận).
- **Thiên (Chat/WS):** Tái sử dụng `server.php` và `ChatWebSocketClient`; chat nhóm & thông báo hoạt động song song không ảnh hưởng.
- **Việt (UI/Lịch trình):** Tái sử dụng `previewTheme` và 5 tab `UnifiedShell`; không đụng SQLite lịch trình.

## 19–20. Hướng dẫn cấu hình, chạy & kiểm thử
- PHP API: `php -S 0.0.0.0:8080 -t backend/api`
- WebSocket: `php backend/websocket/server.php`
- Flutter test: `flutter analyze --no-pub` và `flutter test --no-pub`
- Build APK Debug: `cd android; .\gradlew.bat assembleDebug -Pkotlin.incremental=false -Ptarget=lib/main_integration.dart`

## 21–23. Kết quả nghiệm thu, Giới hạn & Việc cần phối hợp
- **Kiểm thử tự động đã chạy thực tế (PROMPT 08.1):** **234 PASS, 0 FAIL** (94 Flutter + 12 WebSocket Protocol + 18 GPS WebSocket + 69 GPS REST API + 41 GPS Database gồm Migration 007); `flutter analyze`: 0 lỗi; Android Debug APK build thành công.
- **Trạng thái đề xuất:** **`CONDITIONAL ACCEPTANCE`**.
- **Giới hạn & Blocker:** (1) Chưa kiểm thử tay E2E trên 2 thiết bị Android thật (`adb devices` = 0 thiết bị); (2) Tích hợp rời/xóa đoàn với module Thuận ở trạng thái `PENDING INTEGRATION` chờ Thuận hợp nhất API quản lý đoàn.
