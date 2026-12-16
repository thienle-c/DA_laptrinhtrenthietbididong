# Tài liệu PHP REST API – GPS & Chia sẻ vị trí (Phân hệ Thiện – CMP177)

Tài liệu đặc tả kỹ thuật cho **PROMPT 03 (PHP REST API GPS)** phục vụ tích hợp Flutter ở **PROMPT 04 & 05**.

---

## 1. Mục đích và quy ước chung

- Cung cấp 4 REST API cho phép thành viên đã đăng nhập xem/bật/tắt chia sẻ vị trí, gửi tọa độ GPS cá nhân mới nhất và xem vị trí trực tiếp của trưởng đoàn cùng các thành viên đang chia sẻ trong cùng đoàn.
- **Luồng dữ liệu:** `Flutter -> PHP REST API -> MySQL` (không dùng Firebase, không cho Flutter kết nối trực tiếp MySQL).
- **Quy ước định tuyến (phù hợp cấu trúc `backend/api/` hiện có của dự án):**

| API | Đường dẫn tham khảo | Đường dẫn thực tế trong repo | Phương thức |
| --- | --- | --- | :---: |
| API 01 – Xem trạng thái chia sẻ | `GET /api/groups/{group_id}/location-sharing` | `GET /locations/sharing.php?group_id={group_id}` | `GET` |
| API 02 – Bật/tắt chia sẻ | `PUT /api/groups/{group_id}/location-sharing` | `PUT /locations/sharing.php?group_id={group_id}` | `PUT` |
| API 03 – Gửi vị trí GPS cá nhân | `PUT /api/groups/{group_id}/locations/me` | `PUT /locations/me.php?group_id={group_id}` | `PUT` |
| API 04 – Danh sách vị trí trong đoàn | `GET /api/groups/{group_id}/locations` | `GET /locations/index.php?group_id={group_id}` | `GET` |

- **Xác thực bắt buộc:** Header `Authorization: Bearer <access_token>` (dùng `AuthMiddleware::requireUser($pdo)` đối chiếu bảng `user_tokens` và `users.status = 'active'`).
- **Định dạng phản hồi chuẩn của dự án (`Response.php`):**
  - Thành công: `{ "ok": true, "data": { ... } }`
  - Lỗi: `{ "ok": false, "error": { "code": "...", "message": "..." } }`
- **Định dạng thời gian:** ISO-8601 UTC mili-giây có hậu tố `Z`, ví dụ `2026-12-16T05:30:00.123Z`. Flutter chuyển sang múi giờ thiết bị khi hiển thị.

---

## 2. Chi tiết các Endpoint

### 2.1. API 01 – Lấy trạng thái chia sẻ vị trí của bản thân

- **Endpoint:** `GET /locations/sharing.php?group_id={group_id}`
- **Header:** `Authorization: Bearer <token>`
- **Response `200 OK` (chưa từng bật chia sẻ):**
```json
{
  "ok": true,
  "data": {
    "group_id": 10,
    "is_enabled": false,
    "consent_version": 0,
    "consent_updated_at_utc": null
  }
}
```

### 2.2. API 02 – Bật hoặc tắt chia sẻ vị trí của bản thân

- **Endpoint:** `PUT /locations/sharing.php?group_id={group_id}` (có thể truyền `group_id` trong query hoặc body; nếu truyền cả hai phải khớp nhau).
- **Request Body:**
```json
{
  "is_enabled": true
}
```
- **Quy tắc:**
  - `is_enabled` phải là kiểu `boolean` (`true`/`false`).
  - Chuyển `false -> true`: tăng `consent_version` lên `+1`, cập nhật `consent_updated_at_utc = UTC_TIMESTAMP(3)`, xóa phòng ngừa tọa độ cũ.
  - Gửi lại `true` khi đang bật: idempotent, giữ nguyên `consent_version` và `consent_updated_at_utc`.
  - Gửi `false`: cập nhật `is_enabled = 0`, `consent_updated_at_utc = UTC_TIMESTAMP(3)` và **xóa ngay dòng `group_locations`** trong cùng transaction. Gửi lại `false` vẫn trả `200 OK`.
  - Trưởng đoàn (`leader`) cũng phải tự bật chia sẻ như mọi thành viên khác. Không thể bật/tắt thay người khác (bỏ qua `user_id`/`role` nếu client gửi kèm).
- **Response `200 OK`:**
```json
{
  "ok": true,
  "data": {
    "group_id": 10,
    "is_enabled": true,
    "consent_version": 1,
    "consent_updated_at_utc": "2026-12-16T05:30:00.123Z"
  }
}
```

### 2.3. API 03 – Gửi vị trí GPS cá nhân mới nhất

- **Endpoint:** `PUT /locations/me.php?group_id={group_id}`
- **Request Body:**
```json
{
  "latitude": 10.8012345,
  "longitude": 106.7123456,
  "accuracy_m": 8.5,
  "captured_at_utc": "2026-12-16T05:30:00.123Z",
  "consent_version": 1
}
```
- **Kiểu dữ liệu & ràng buộc:**
  - `latitude` (`number`, bắt buộc): `-90` đến `90`, không `NaN`/`Infinity`.
  - `longitude` (`number`, bắt buộc): `-180` đến `180`, không `NaN`/`Infinity`.
  - `accuracy_m` (`number | null`, tùy chọn): `0` đến `999999.99` (khớp `DECIMAL(8,2)`).
  - `captured_at_utc` (`string`, bắt buộc): UTC ISO-8601 có hậu tố `Z`, không quá cũ (> TTL) và không vượt tương lai (> `max_future_skew_seconds`).
  - `consent_version` (`integer`, bắt buộc): `>= 1`, phải khớp phiên hiện hành trong `location_shares`.
- **Response `200 OK`:**
  - `data.status = "updated"` khi tọa độ được chèn mới hoặc cập nhật (tọa độ mới hơn thực sự `captured_at_utc > existing`).
  - `data.status = "ignored_stale_or_duplicate"` khi gói GPS cùng phiên nhưng cũ hơn hoặc trùng `captured_at_utc` (không thay đổi tọa độ và không làm mới `received_at_utc`).
```json
{
  "ok": true,
  "data": {
    "status": "updated",
    "group_id": 10,
    "user_id": 1,
    "consent_version": 1,
    "latitude": 10.8012345,
    "longitude": 106.7123456,
    "accuracy_m": 8.5,
    "captured_at_utc": "2026-12-16T05:30:00.123Z",
    "received_at_utc": "2026-12-16T05:30:01.045Z"
  }
}
```

### 2.4. API 04 – Lấy danh sách vị trí trực tiếp trong đoàn

- **Endpoint:** `GET /locations/index.php?group_id={group_id}`
- **Quy tắc:**
  - Chỉ thành viên `active` của đoàn `active` mới được xem.
  - Chỉ trả về các thành viên `active` đang bật `is_enabled = 1`, khớp `consent_version`, `captured_at_utc >= consent_updated_at_utc`, `received_at_utc >= consent_updated_at_utc`, còn hạn theo **cả** `received_at_utc` và `captured_at_utc`, và không vượt ngưỡng tương lai.
  - Sắp xếp ưu tiên: `leader` -> `guide` -> `member`, sau đó mới nhất trước.
  - Không trả `email`, `phone`, `password_hash`, `token`. Nếu không có ai chia sẻ trả `"locations": []`.
- **Response `200 OK`:**
```json
{
  "ok": true,
  "data": {
    "group_id": 10,
    "server_time_utc": "2026-12-16T05:30:05.123Z",
    "location_ttl_seconds": 180,
    "locations": [
      {
        "user_id": 1,
        "display_name": "Trưởng đoàn mẫu",
        "role": "leader",
        "latitude": 10.8012345,
        "longitude": 106.7123456,
        "accuracy_m": 8.5,
        "captured_at_utc": "2026-12-16T05:30:00.123Z",
        "received_at_utc": "2026-12-16T05:30:01.045Z"
      }
    ]
  }
}
```

---

## 3. Mã lỗi chuẩn

| HTTP | Mã lỗi (`error.code`) | Ý nghĩa |
| :---: | --- | --- |
| `400` | `INVALID_REQUEST` | JSON lỗi, thiếu trường bắt buộc, `group_id`/`is_enabled`/`consent_version` sai kiểu |
| `401` | `UNAUTHORIZED` / `SESSION_EXPIRED` | Thiếu token, token sai, hết hạn, bị thu hồi hoặc tài khoản bị khóa |
| `403` | `GROUP_ACCESS_DENIED` | Không thuộc đoàn, chưa `active`, đã rời đoàn hoặc đoàn không còn `active` |
| `405` | `METHOD_NOT_ALLOWED` | Sai phương thức HTTP |
| `409` | `LOCATION_SHARING_DISABLED` | Gửi GPS khi đang tắt chia sẻ |
| `409` | `CONSENT_VERSION_MISMATCH` | `consent_version` cũ hoặc `captured_at_utc` trước thời điểm bật phiên hiện tại |
| `422` | `INVALID_COORDINATES` | `latitude`, `longitude`, `accuracy_m` ngoài phạm vi hoặc sai kiểu |
| `422` | `INVALID_LOCATION_TIMESTAMP` | `captured_at_utc` sai định dạng UTC `Z`, quá cũ (> TTL) hoặc tương lai vượt ngưỡng |
| `429` | `RATE_LIMIT_EXCEEDED` | Vượt giới hạn tần suất gửi GPS (kèm header `Retry-After`) |
| `500` | `INTERNAL_SERVER_ERROR` | Lỗi nội bộ máy chủ (không trả SQL/stack trace) |
| `503` | `TRANSACTION_RETRY_EXHAUSTED` | Hết số lần thử lại transaction khi tranh chấp khóa kéo dài |

---

## 4. Quy tắc cấu hình, Transaction và Rate Limiting

- **Cấu hình tập trung tại `backend/core/LocationConfig.php`** (giá trị đề xuất, cấu hình qua `config['gps']` hoặc biến môi trường `CMP177_LOCATION_*`):
  - `ttl_seconds`: `180`
  - `max_future_skew_seconds`: `60`
  - `update_interval_seconds`: `15` (gợi ý cho Flutter)
  - `min_distance_meters`: `10` (gợi ý cho Flutter; tách biệt hoàn toàn với bán kính điểm danh QR của Thuận)
  - `rate_limit_per_minute`: `30`
  - `transaction_max_attempts`: `3`
- **Thứ tự khóa transaction chuẩn:** `group_members -> location_shares -> group_locations` (`FOR UPDATE`). Chỉ retry có giới hạn cho lỗi MySQL `1213` (deadlock), `1205` (lock timeout) và `1062` khi tạo dòng `location_shares` đồng thời.
- **Rate limiting (`LocationRateLimiter.php`):** Sliding window 60 giây dùng tệp khóa `flock` theo `(user_id, group_id)`, tính cả request lỗi. Phù hợp 1 máy chủ PHP; khi mở rộng đa máy chủ cần thay bằng kho lưu dùng chung.

---

## 5. Ví dụ `curl`

```bash
# 1. Xem trạng thái chia sẻ
curl -s "http://127.0.0.1:8080/locations/sharing.php?group_id=10" \
  -H "Authorization: Bearer YOUR_ACCESS_TOKEN"

# 2. Bật chia sẻ
curl -s -X PUT "http://127.0.0.1:8080/locations/sharing.php?group_id=10" \
  -H "Authorization: Bearer YOUR_ACCESS_TOKEN" \
  -H "Content-Type: application/json" \
  -d '{"is_enabled": true}'

# 3. Gửi tọa độ GPS mới nhất
curl -s -X PUT "http://127.0.0.1:8080/locations/me.php?group_id=10" \
  -H "Authorization: Bearer YOUR_ACCESS_TOKEN" \
  -H "Content-Type: application/json" \
  -d '{"latitude":10.8017,"longitude":106.7145,"accuracy_m":8.5,"captured_at_utc":"2026-12-16T05:30:00.123Z","consent_version":1}'

# 4. Lấy danh sách vị trí trong đoàn
curl -s "http://127.0.0.1:8080/locations/index.php?group_id=10" \
  -H "Authorization: Bearer YOUR_ACCESS_TOKEN"
```

---

## 6. Điều kiện migration, cách chạy backend và kiểm thử

- **Điều kiện database:** MySQL `8.0.19+`, đã chạy `00_cmp177_full_schema.sql` bản mới hoặc nâng cấp đủ Migration `004` + `005`.
- **Chạy PHP REST server cục bộ:**
  ```powershell
  php -S 0.0.0.0:8080 -t backend/api
  ```
- **Chạy kiểm thử tự động trên DB cô lập:**
  - Database regression (37 kịch bản): `php backend/tests/gps_database_test.php`
  - HTTP API integration (59 kịch bản): `php backend/tests/gps_api_integration_test.php` (kèm `CMP177_DB_NAME=cmp177_gps_api_test_<8 hex>` và `CMP177_API_BASE_URL=http://127.0.0.1:<port>`).
- **Kết quả kiểm thử gần nhất (PHP 8.1.10 + MySQL 8.0.30 cô lập):**
  - HTTP API Integration (`gps_api_integration_test.php`): **59 PASS, 0 FAIL**.
  - GPS Database Regression (`gps_database_test.php` – Test #56): **37 PASS, 0 FAIL**.
  - Tổng cộng toàn bộ 60 hạng mục Prompt 03: **60/60 PASS**.

---

## 7. Hướng dẫn tích hợp Flutter cho PROMPT 04 & 05

1. Khi mở màn hình bản đồ đoàn, gọi `GET /locations/sharing.php?group_id={groupId}` để đồng bộ trạng thái công tắc chia sẻ và lưu `consent_version` hiện tại trong bộ nhớ.
2. Khi người dùng bật/tắt công tắc chia sẻ, gọi `PUT /locations/sharing.php?group_id={groupId}` với `{"is_enabled": true|false}` và cập nhật `consent_version` từ response.
3. Chỉ khi `is_enabled == true` và người dùng đang mở màn hình/ứng dụng (foreground), mới gửi `PUT /locations/me.php?group_id={groupId}` theo chu kỳ 15s hoặc dịch chuyển >= 10m kèm `consent_version` hiện hành.
4. Nếu nhận `409 CONSENT_VERSION_MISMATCH` hoặc `409 LOCATION_SHARING_DISABLED`, dừng gửi GPS và gọi lại `GET /locations/sharing.php` để đồng bộ trạng thái. Nếu nhận `429 RATE_LIMIT_EXCEEDED`, tôn trọng header `Retry-After`.
5. Polling `GET /locations/index.php?group_id={groupId}` (hoặc kết hợp WebSocket ở Prompt 05) để vẽ marker `leader` (biểu tượng trưởng đoàn nổi bật), `guide`, và `member`.
