# TÀI LIỆU KỸ THUẬT: THEO DÕI GPS ĐOÀN THỜI GIAN THỰC QUA WEBSOCKET (PROMPT 06)

Dự án: **Ứng dụng quản lý và hỗ trợ đoàn du lịch** — Môn CMP177 (HUTECH)  
Phân hệ: **Bản đồ GPS & Chia sẻ vị trí thời gian thực** (Thiện)  
Công nghệ: **Flutter/Dart, PHP REST API, MySQL 8.0, SQLite, PHP WebSocket (tái sử dụng hệ thống WebSocket hiện có của Thiên, KHÔNG sử dụng Firebase)**.

---

## 1. Kiến trúc GPS Realtime

```text
Flutter GPS (LocationSharingController)
  │  PUT /locations/sharing.php | PUT /locations/me.php  (Bearer Token)
  ▼
PHP REST API (LocationRepository)
  │  MySQL Transaction (lock order: group_members -> location_shares -> group_locations -> location_ws_outbox)
  ▼
MySQL 8.0 (location_shares, group_locations, location_ws_outbox [PK: group_id, user_id])
  │  Worker poll (250ms) + re-verify live consent/membership/TTL
  ▼
Shared PHP WebSocket Server (backend/websocket/server.php)
  │  Re-verify recipient token & active membership (wsBroadcastToGroup)
  │  location.updated | location.revoked
  ▼
Flutter GroupLocationsController (tái sử dụng ChatWebSocketClient / ChatRealtimeTransport)
  │  Snapshot sync + bounded buffer + tombstone + monotonic TTL + REST polling fallback (10s)
  ▼
PersonalMapScreen (Marker theo vai trò + MemberLocationSheet + trạng thái kết nối)
```

- **MySQL** là nguồn dữ liệu chính; **PHP REST API** là nơi duy nhất xác thực và ghi tọa độ GPS.
- **WebSocket** chỉ truyền sự kiện từ máy chủ (client gửi `location.updated` sẽ bị từ chối với `UNSUPPORTED_EVENT`).
- **REST snapshot** (`GET /locations/index.php`) luôn dùng để đồng bộ trạng thái chuẩn khi mở bản đồ, sau reconnect hoặc khi mất WebSocket.

---

## 2. Thành phần WebSocket tái sử dụng

- **Server:** `backend/websocket/server.php` + `backend/websocket/Protocol.php` (tái sử dụng 100% cơ chế handshake RFC 6455, single-worker `GET_LOCK`, `auth`/`auth_ok`, `join_group`/`joined_group`, `wsBroadcastToGroup`, heartbeat `ping`/`pong`).
- **Flutter Client:** `lib/features/thien/services/chat_websocket_client.dart` (`ChatRealtimeTransport` & `ChatWebSocketClient`). Không tạo hệ thống WebSocket thứ hai và không sửa logic chat/thông báo của Thiên.

---

## 3. Event Contract thực tế

### `location.updated` (server → group members)
```json
{
  "type": "location.updated",
  "event_id": "loc:10:1:3:42",
  "event_seq": 42,
  "group_id": 10,
  "user_id": 1,
  "consent_version": 3,
  "server_time_utc": "2026-12-16T06:00:00.123Z",
  "data": {
    "display_name": "Tên hiển thị",
    "role": "leader",
    "latitude": 10.8025,
    "longitude": 106.7155,
    "accuracy_m": 7.5,
    "captured_at_utc": "2026-12-16T05:59:59.000Z",
    "received_at_utc": "2026-12-16T06:00:00.000Z"
  }
}
```

### `location.revoked` (server → group members, KHÔNG chứa tọa độ)
```json
{
  "type": "location.revoked",
  "event_id": "loc:10:1:3:43",
  "event_seq": 43,
  "group_id": 10,
  "user_id": 1,
  "consent_version": 3,
  "server_time_utc": "2026-12-16T06:01:00.000Z"
}
```

- **Bổ sung tương thích ngược cho REST API 04 (`GET /locations/index.php`):** mỗi phần tử trong `locations[]` nay trả kèm `consent_version` để Flutter đồng bộ chính xác với event WebSocket mà không phải tự suy đoán phiên.
- **Bảo mật dữ liệu:** không bao giờ chứa email, số điện thoại, mật khẩu hoặc access token.

---

## 4. Authentication và Authorization

- Khi kết nối: bắt buộc gửi `{"type":"auth","token":"<ACCESS_TOKEN>"}` trong `auth_seconds` (5s). Token sai, hết hạn hoặc tài khoản bị khóa bị từ chối với `SESSION_EXPIRED` và đóng kết nối.
- Khi subscribe đoàn: gửi `{"type":"join_group","group_id":N}` → máy chủ kiểm tra `AuthorizationPolicy::findActiveMembership()`. Người ngoài đoàn hoặc chỉ đặt tour nhận `FORBIDDEN_GROUP`.
- **Re-verify trực tiếp trước mỗi lần phát (`wsBroadcastToGroup`):** trước khi gửi event cho từng client trong room, máy chủ kiểm tra lại token (`AuthMiddleware::authenticateToken`) và tư cách thành viên `active` (`AuthorizationPolicy::findActiveMembership`). Thành viên vừa rời đoàn, bị xóa hoặc hết hạn token lập tức bị loại khỏi room và không nhận dữ liệu GPS.
- Production: cấu hình `wss://` qua reverse proxy TLS; không tắt kiểm tra chứng chỉ TLS.

---

## 5. Luồng cập nhật GPS & thu hồi chia sẻ

- **Cập nhật GPS (`LocationRepository::upsertMyLocation`):** chỉ gọi `enqueueOutboxEvent(..., 'updated', $expectedConsentVersion)` khi kết quả là `updated`. Không phát event cho `ignored_stale_or_duplicate` hoặc giao dịch rollback.
- **Tắt chia sẻ (`LocationRepository::setSharingEnabled(..., false)`):** tắt `location_shares`, xóa `group_locations`, và ghi `event_type = 'revoked'` vào `location_ws_outbox` trong cùng transaction.
- **Bật chia sẻ (`is_enabled = true`):** không ghi event `updated` nếu chưa có tọa độ mới → không bao giờ phát lại tọa độ cũ.

---

## 6. Transactional Outbox và Retention (Migration 006)

- Bảng `location_ws_outbox` (`backend/database/migrations/006_gps_realtime_outbox.sql`, rollback: `006_gps_realtime_outbox_rollback.sql`).
- `PRIMARY KEY (group_id, user_id)` + `UNIQUE KEY (event_seq)` (`AUTO_INCREMENT`):
  - **Không lưu tọa độ GPS** trong outbox.
  - **Tối đa 1 dòng/thành viên/đoàn** (coalescing tự động, không tích lũy lịch sử GPS).
  - `wsPollLocations()` (chạy mỗi 250ms) xác minh lại trực tiếp `is_enabled=1`, `gm.status='active'`, `tg.status='active'`, `u.status='active'`, khớp `consent_version`, TTL (180s) và `max_future_skew` (60s) trước khi phát `location.updated`, sau đó xóa nguyên tử theo `(group_id, user_id, event_seq)`.

---

## 7. Consent Version, Event Ordering và Snapshot Synchronization

- **Chống trùng:** lưu tập `_seenEventIds` giới hạn 500 phần tử.
- **Tombstone thu hồi (`_revokedConsentVersions`):** khi nhận `location.revoked(userId, v)`:
  - Bỏ qua nếu marker hiện tại đã có `consent_version > v` (revoke cũ không xóa phiên mới).
  - Lưu `maxRevokedVersion = v` và xóa marker → mọi `location.updated` có `consent_version <= v` đến muộn đều bị chặn.
- **Đồng bộ Snapshot + WebSocket:**
  1. WS nhận `joined_group` → chuyển sang `synchronizing`, bật buffer giới hạn (`maxSyncBufferSize = 100`).
  2. Gọi REST `GET /locations/index.php` lấy snapshot.
  3. Áp dụng snapshot (không phục hồi marker đã có tombstone và không ghi đè marker WS mới hơn).
  4. Xả buffer theo thứ tự (nếu buffer tràn → hủy buffer và đồng bộ lại snapshot mới).
  5. Chuyển sang trạng thái `realtime` và tắt polling 10s (chuyển sang reconciliation chu kỳ dài 60s).

---

## 8. Reconnect, REST Polling Fallback và TTL

- **Mất kết nối WebSocket:** lập tức rời trạng thái `"Trực tiếp"`, chuyển sang `"Đang kết nối lại"` / `"Cập nhật định kỳ"` và tự động kích hoạt REST polling (10s) để xác minh marker.
- **Mất mạng hoàn toàn / HTTP 401 / HTTP 403 / `SESSION_EXPIRED`:** xóa ngay toàn bộ marker từ xa (ưu tiên quyền riêng tư), dừng reconnect khi token hết hạn.
- **TTL theo đồng hồ đơn điệu:** neo `server_time_utc` vào `Stopwatch` đơn điệu (`monotonicMs`), quét hết hạn mỗi 2 giây. Chỉnh lùi đồng hồ hệ thống thiết bị không thể kéo dài TTL (180s).

---

## 9. Lifecycle

- Rời màn hình bản đồ (`dispose`), chuyển tab (`isVisible = false`) hoặc app xuống nền (`paused`/`inactive`/`detached`): dừng polling, hủy listener và ngắt kết nối WebSocket của màn hình bản đồ (không ảnh hưởng kết nối WebSocket chat/thông báo riêng của Thiên).
- Quay lại màn hình (`resumed`): quét TTL, kết nối lại WebSocket, đồng bộ REST snapshot trước khi hiển thị `"Trực tiếp"`.
- Chuyển đoàn / Đổi tài khoản / Logout: xóa sạch marker, buffer, `_seenEventIds`, tombstone cũ và dừng mọi timer/subscription.

---

## 10. Hướng dẫn vận hành & kiểm thử hai thiết bị

### Chạy PHP REST API
```powershell
php -S 0.0.0.0:8080 -t backend/api
```

### Chạy WebSocket Server (cần đã áp dụng Migration 002 và 006)
```powershell
php backend/websocket/server.php
```

### Cấu hình Flutter
Truyền `ThienApiConfig(apiBaseUrl: 'http://<LAN_IP>:8080', wsUrl: 'ws://<LAN_IP>:8081')` khi chạy `lib/main_integration.dart`.

### Kiểm thử hai thiết bị / emulator cùng đoàn
1. Đăng nhập Tài khoản A (Trưởng đoàn) và Tài khoản B (Thành viên) cùng thuộc 1 đoàn `active` trên 2 thiết bị cùng mạng LAN.
2. Mở **Đoàn của tôi → Bản đồ và chia sẻ vị trí** trên B, xác nhận nhãn trạng thái `"Trực tiếp"`.
3. A bật chia sẻ vị trí và di chuyển → marker A xuất hiện và di chuyển trên B qua WebSocket (độ trễ server→client ~150–250ms trong mạng cục bộ).
4. A tắt chia sẻ → marker trên B biến mất ngay lập tức và `MemberLocationSheet` (nếu đang mở) tự đóng.
5. Tạm dừng `server.php` → B tự chuyển sang `"Đang kết nối lại"` / `"Cập nhật định kỳ"` (REST polling 10s). Khởi động lại `server.php` → B tự đồng bộ snapshot và quay lại `"Trực tiếp"`.

---

## 11. Xử lý lỗi thường gặp & Điểm phối hợp

- **Lỗi `Another WebSocket worker owns this database`:** đã có 1 tiến trình `server.php` đang chạy giữ `GET_LOCK` trên cùng database.
- **Không thấy event GPS nhưng chat vẫn chạy:** kiểm tra đã áp dụng `backend/database/migrations/006_gps_realtime_outbox.sql` chưa.
- **Phối hợp với Thuận (PENDING INTEGRATION):** khi Thuận triển khai API rời đoàn / xóa thành viên, cần gọi `LocationRepository::revokeSharingInsideTransaction($pdo, $groupId, $userId)` bên trong cùng transaction cập nhật `group_members.status` để đồng thời thu hồi consent, xóa tọa độ và phát sự kiện `location.revoked` sau commit.
- **Phối hợp với Thiên:** giữ nguyên toàn bộ protocol chat (`send_message`, `chat_message`, `message_ack`) và thông báo (`announcement_new`, `announcement_ws_outbox`).
