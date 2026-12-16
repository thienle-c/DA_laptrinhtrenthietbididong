# Thiết kế Cơ sở dữ liệu GPS & Chia sẻ vị trí (Phân hệ Thiện – CMP177)

Tài liệu kỹ thuật bàn giao cuối cùng cho **Giai đoạn 2 (Prompt 02 + 02.1 + 02.2)** trên **MySQL 8.0.19+** (UTF-8 `utf8mb4`, UTC `*_utc`, phiên bản kiểm thử thực tế: **MySQL 8.0.30**).

---

## 1. Tổng quan kiến trúc, tương thích MySQL và tái sử dụng schema

- **Yêu cầu phiên bản MySQL:** **MySQL 8.0.19 trở lên** (đã kiểm thử thực tế trên **MySQL 8.0.30**). `CHECK` constraints có hiệu lực từ MySQL 8.0.16+.
- **Tái sử dụng hoàn toàn schema chung** ([00_cmp177_full_schema.sql](schema/00_cmp177_full_schema.sql) — giữ nguyên **16 bảng, 24 khóa ngoại**):
  - `users` (Tâm): lấy `id`, `full_name`, `status` (không lưu trùng họ tên).
  - `tour_groups` (Thuận): kiểm tra đoàn `status = 'active'`.
  - `group_members` (Thuận): xác định tư cách thành viên qua `UNIQUE KEY uq_members_group_user (group_id, user_id)`, xác định trưởng đoàn qua `role = 'leader'` và quyền truy cập qua `status = 'active'`.
  - Tách biệt hoàn toàn với `tour_bookings`, `checkin_sessions`, `checkin_records`.
- **Hai bảng GPS của Thiện:**
  1. `location_shares`: quản lý trạng thái đồng ý chia sẻ và số phiên chia sẻ (`consent_version`) theo từng `(group_id, user_id)`.
  2. `group_locations`: lưu **duy nhất vị trí mới nhất** của từng `(group_id, user_id)` kèm `consent_version`.

---

## 2. Sơ đồ ERD phần GPS

```mermaid
erDiagram
    users ||--o{ group_members : "tham gia"
    tour_groups ||--o{ group_members : "chứa"
    group_members ||--o| location_shares : "điều khiển chia sẻ (group_id, user_id)"
    location_shares ||--o| group_locations : "lưu vị trí mới nhất (ON DELETE CASCADE)"
```

---

## 3. Từ điển dữ liệu

### 3.1. Bảng `location_shares`

| Cột | Kiểu dữ liệu | Null | Mặc định | Ràng buộc / Ý nghĩa |
| --- | --- | :---: | --- | --- |
| `group_id` | `BIGINT UNSIGNED` | NO | — | PK (phần 1), FK tới `group_members(group_id, user_id)` (`ON DELETE RESTRICT`). |
| `user_id` | `BIGINT UNSIGNED` | NO | — | PK (phần 2), FK tới `group_members(group_id, user_id)` (`ON DELETE RESTRICT`). |
| `is_enabled` | `TINYINT(1)` | NO | `0` | Trạng thái đồng ý chia sẻ (`0` = tắt, `1` = bật). `CHECK (is_enabled IN (0, 1))`. |
| `consent_version` | `BIGINT UNSIGNED` | NO | `0` | Số phiên chia sẻ tăng đơn điệu khi chuyển `0 -> 1` (giữ nguyên khi đang bật). |
| `consent_updated_at_utc` | `DATETIME(3)` | NO | `CURRENT_TIMESTAMP(3)` | Thời điểm UTC (mili-giây) gần nhất thay đổi trạng thái chia sẻ. |

**Chỉ mục:** `PRIMARY KEY (group_id, user_id)`, `KEY idx_location_shares_group_enabled (group_id, is_enabled, user_id)`.

### 3.2. Bảng `group_locations`

| Cột | Kiểu dữ liệu | Null | Mặc định | Ràng buộc / Ý nghĩa |
| --- | --- | :---: | --- | --- |
| `group_id` | `BIGINT UNSIGNED` | NO | — | PK (phần 1), FK tới `location_shares(group_id, user_id)` (`ON DELETE CASCADE`). |
| `user_id` | `BIGINT UNSIGNED` | NO | — | PK (phần 2), FK tới `location_shares(group_id, user_id)` (`ON DELETE CASCADE`). |
| `consent_version` | `BIGINT UNSIGNED` | NO | `1` | Số phiên chia sẻ sinh ra tọa độ này. `CHECK (consent_version >= 1)`. |
| `latitude` | `DECIMAL(10,7)` | NO | — | Vĩ độ GPS. `CHECK (latitude >= -90.0000000 AND latitude <= 90.0000000)`. |
| `longitude` | `DECIMAL(10,7)` | NO | — | Kinh độ GPS. `CHECK (longitude >= -180.0000000 AND longitude <= 180.0000000)`. |
| `accuracy_m` | `DECIMAL(8,2)` | YES | `NULL` | Độ chính xác GPS theo mét. `CHECK (accuracy_m IS NULL OR accuracy_m >= 0.00)`. |
| `captured_at_utc` | `DATETIME(3)` | NO | — | Thời điểm UTC (mili-giây) thiết bị lấy GPS. |
| `received_at_utc` | `DATETIME(3)` | NO | `CURRENT_TIMESTAMP(3)` | Thời điểm UTC (mili-giây) máy chủ nhận GPS. |

**Chỉ mục:** `PRIMARY KEY (group_id, user_id)`, `KEY idx_group_locations_captured (group_id, captured_at_utc)`, `KEY idx_group_locations_group_received (group_id, received_at_utc)`.

---

## 4. Migration SQL, an toàn triển khai và rollback

| Tệp | Mục đích |
| --- | --- |
| `backend/database/migrations/004_gps_location_hardening.sql` | Migration 004 đã bàn giao (giữ nguyên, không sửa lịch sử). |
| `backend/database/migrations/004_gps_location_hardening_rollback.sql` | Rollback của Migration 004. |
| `backend/database/migrations/005_gps_location_review_fixes.sql` | **Migration 005 (Idempotent & không ALTER thừa)**: kiểm tra dữ liệu hỏng trước `CHECK` (`SIGNAL 45000`), kiểm tra `DATETIME_PRECISION` trước khi `MODIFY COLUMN`, backfill an toàn (không tự khôi phục phiên chia sẻ cũ chưa xác minh: chuyển `is_enabled=0` & xóa tọa độ chưa có phiên), phục hồi được nếu 004 hoặc 005 bị gián đoạn giữa chừng. |
| `backend/database/migrations/005_gps_location_review_fixes_rollback.sql` | Rollback an toàn đưa 2 bảng GPS về trạng thái sau 004 (giữ nguyên dữ liệu nghiệp vụ; cảnh báo: gỡ `consent_version` làm mất số phiên và chuyển `DATETIME(3)` -> `DATETIME` cắt bỏ mili-giây). |
| `backend/database/schema/00_cmp177_full_schema.sql` | Schema cài mới đồng bộ 100% với cấu trúc sau Migration 005. |

> **Lưu ý về lịch sử migration:** Nếu một môi trường khác đã áp dụng phiên bản Migration 005 cũ từ commit `41d1a77`, không ghi đè lịch sử trên môi trường đó; thay vào đó đối chiếu `DATETIME_PRECISION`, `consent_version` và dữ liệu `is_enabled = 1 AND consent_version = 0` hoặc tạo migration bổ sung `006` nếu cần điều chỉnh dữ liệu.

---

## 5. Thứ tự khóa chuẩn, Transaction và SQL UPSERT cuối cùng

### 5.1. Thứ tự khóa chuẩn (Canonical Lock Order) giảm deadlock

Mọi giao dịch GPS (`enableSharing`, `disableSharing`, `upsertLocation`, `leaveGroupAndRevokeSharing`) **bắt buộc** khóa bản ghi theo đúng một chiều duy nhất:

1. `group_members` (`WHERE group_id = :g AND user_id = :u FOR UPDATE`)
2. `location_shares` (`WHERE group_id = :g AND user_id = :u FOR UPDATE`)
3. `group_locations` (`WHERE group_id = :g AND user_id = :u FOR UPDATE`)

Khi hai yêu cầu bật chia sẻ đồng thời chạy lúc chưa có dòng `location_shares`, PHP API bắt lỗi MySQL `1062` (duplicate key) hoặc `1213` (deadlock), `ROLLBACK` và thử lại tối đa 3 lần bằng `SELECT ... FOR UPDATE`.

### 5.2. Giải pháp UPSERT GPS cuối cùng (khắc phục lỗi đánh giá trái-sang-phải của `ON DUPLICATE KEY UPDATE`)

Thay vì dùng `ON DUPLICATE KEY UPDATE` (nơi việc gán `consent_version` trước có thể làm các biểu thức sau thấy giá trị đã đổi và gây cập nhật một phần), mọi thao tác ghi GPS dùng transaction `SELECT ... FOR UPDATE` rồi `INSERT` hoặc `UPDATE` đồng nhất cả 6 cột, trả về 3 trạng thái rõ ràng:

- `updated`: đã chèn mới hoặc cập nhật đồng nhất toàn bộ 6 trường (`consent_version`, `latitude`, `longitude`, `accuracy_m`, `captured_at_utc`, `received_at_utc`).
- `ignored_stale_or_duplicate`: cùng `consent_version` nhưng `captured_at_utc <=` bản ghi hiện tại (gói cũ hoặc trùng timestamp) — **không** cập nhật tọa độ và **không** làm mới `received_at_utc`.
- `rejected_invalid_session`: thành viên/đoàn/tài khoản không `active`, đã tắt chia sẻ (`is_enabled != 1`), lệch `consent_version`, `captured_at_utc < consent_updated_at_utc`, hoặc `expected_consent_version < existing.consent_version`.

```sql
START TRANSACTION;

-- Bước 1: Khóa group_members và xác thực trạng thái active.
SELECT gm.status AS member_status, tg.status AS group_status, u.status AS user_status
FROM group_members gm
INNER JOIN tour_groups tg ON tg.id = gm.group_id
INNER JOIN users u ON u.id = gm.user_id
WHERE gm.group_id = :group_id AND gm.user_id = :user_id
FOR UPDATE;

-- Bước 2: Khóa location_shares và xác thực phiên chia sẻ hiện hành.
SELECT is_enabled, consent_version, consent_updated_at_utc
FROM location_shares
WHERE group_id = :group_id AND user_id = :user_id
FOR UPDATE;
-- Nếu không hợp lệ -> ROLLBACK và trả 'rejected_invalid_session'.

-- Bước 3: Khóa group_locations hiện tại (nếu có).
SELECT consent_version, captured_at_utc
FROM group_locations
WHERE group_id = :group_id AND user_id = :user_id
FOR UPDATE;

-- Trường hợp A (chưa có dòng): INSERT mới -> COMMIT -> trả 'updated'.
-- Trường hợp B (existing.consent_version > :expected_consent_version): ROLLBACK -> trả 'rejected_invalid_session'.
-- Trường hợp C (existing.consent_version < :expected_consent_version HOẶC :captured_at_utc > existing.captured_at_utc):
UPDATE group_locations
SET consent_version = :consent_version,
    latitude = :latitude,
    longitude = :longitude,
    accuracy_m = :accuracy_m,
    captured_at_utc = :captured_at_utc,
    received_at_utc = UTC_TIMESTAMP(3)
WHERE group_id = :group_id AND user_id = :user_id;
-- COMMIT -> trả 'updated'.

-- Trường hợp D (cùng phiên và :captured_at_utc <= existing.captured_at_utc):
-- Không UPDATE -> COMMIT -> trả 'ignored_stale_or_duplicate'.
```

### 5.3. SQL truy vấn vị trí trực tiếp cuối cùng

```sql
SELECT
  gm.group_id,
  gm.user_id,
  u.full_name,
  gm.role,
  ls.consent_version,
  gl.latitude,
  gl.longitude,
  gl.accuracy_m,
  gl.captured_at_utc,
  gl.received_at_utc
FROM location_shares ls
INNER JOIN group_members gm
  ON gm.group_id = ls.group_id AND gm.user_id = ls.user_id
INNER JOIN tour_groups tg
  ON tg.id = gm.group_id
INNER JOIN users u
  ON u.id = gm.user_id
INNER JOIN group_locations gl
  ON gl.group_id = ls.group_id AND gl.user_id = ls.user_id
WHERE ls.group_id = :group_id
  AND ls.is_enabled = 1
  AND gm.status = 'active'
  AND tg.status = 'active'
  AND u.status = 'active'
  AND gl.consent_version = ls.consent_version
  AND gl.captured_at_utc >= ls.consent_updated_at_utc
  AND gl.received_at_utc >= ls.consent_updated_at_utc
  AND gl.received_at_utc >= UTC_TIMESTAMP(3) - INTERVAL :ttl_received SECOND
  AND gl.captured_at_utc >= UTC_TIMESTAMP(3) - INTERVAL :ttl_captured SECOND
  AND gl.captured_at_utc <= UTC_TIMESTAMP(3) + INTERVAL :max_future_skew SECOND
ORDER BY FIELD(gm.role, 'leader', 'guide', 'member'), gl.received_at_utc DESC;
```

---

## 6. Hợp đồng nghiệp vụ chuẩn bị cho PHP REST API (Prompt 03)

*(Chưa triển khai mã PHP API hay WebSocket trong giai đoạn này; đây là hợp đồng đầu vào cho Prompt 03 và phối hợp nhóm).*

1. **Xác thực Bearer token:** Mọi endpoint GPS đều gọi `AuthMiddleware::authenticate($pdo)`.
2. **Danh tính người dùng:** Luôn lấy `user_id` từ phiên đăng nhập đã xác thực (`$authUser['id']`), **tuyệt đối không tin `user_id` do client gửi trong query/body**.
3. **Kiểm tra trạng thái hoạt động:** Xác nhận đồng thời `users.status = 'active'`, `tour_groups.status = 'active'`, và `group_members.status = 'active'` qua `AuthorizationPolicy::requireActiveMember()` (trả HTTP `403` nếu không hợp lệ).
4. **Kiểm tra `consent_version`:**
   - API bật chia sẻ trả `consent_version` hiện hành cho client.
   - API ghi tọa độ bắt buộc client gửi `consent_version`; nếu lệch phiên hoặc đã tắt chia sẻ trả HTTP `409 Conflict` kèm trạng thái chia sẻ mới nhất để client đồng bộ.
5. **Kiểm tra dữ liệu GPS đầu vào trước khi ghi:**
   - `latitude` trong `[-90, 90]`, `longitude` trong `[-180, 180]`, `accuracy_m >= 0` (hoặc `null`), `captured_at_utc` đúng định dạng ISO-8601 UTC.
   - Từ chối sớm bằng HTTP `422 Unprocessable Entity` nếu `captured_at_utc` quá cũ (> TTL) hoặc ở tương lai quá ngưỡng `max_future_skew_seconds`.
6. **Quyền xem vị trí:** Chỉ thành viên `status = 'active'` trong chính `group_id` đó mới được gọi `GET /api/locations/index.php?group_id=...`; không trả về vị trí của đoàn khác hoặc thành viên đã tắt chia sẻ.
7. **Thu hồi chia sẻ khi rời đoàn (phối hợp Thuận):** Khi thành viên chuyển sang `left`/`removed` hoặc rời đoàn, quy trình rời đoàn phải gọi chung hàm thu hồi chia sẻ trong cùng transaction (`is_enabled = 0`, `consent_updated_at_utc = UTC_TIMESTAMP(3)`, `DELETE FROM group_locations`) theo thứ tự khóa chuẩn để không tự khôi phục quyền chia sẻ nếu tham gia lại.
8. **Chuẩn bị tích hợp WebSocket (phối hợp Thiên):** Ở Prompt 04, tái sử dụng xác thực Bearer token và phòng theo `group_id` của `backend/websocket/server.php`, chỉ phát sự kiện `location_updated` / `location_share_disabled` cho các kết nối đang là thành viên `active` của cùng `group_id`.
9. **Các thông số đề xuất có thể cấu hình (chưa chốt cứng nếu nhóm chưa thống nhất):**
   - `location_ttl_seconds`: đề xuất `180` giây.
   - `location_max_future_skew_seconds`: đề xuất `60` giây.
   - `location_min_update_interval_seconds`: đề xuất `10`–`15` giây (rate limit ở REST API).
   - Quyền xem theo vai trò: đề xuất mọi thành viên `active` trong đoàn đều xem được vị trí của các thành viên đã bật chia sẻ trong đoàn đó (có thể cấu hình lại thành chỉ xem trưởng đoàn nếu nhóm yêu cầu).

---

## 7. Kết quả kiểm thử tự động (MySQL `8.0.30` cô lập — `37 PASS, 0 FAIL`)

Chạy trên phiên bản MySQL `8.0.30` cô lập tạm thời (DB `cmp177_gps_test_b4c5d6e7` và các DB phụ `_p`, `_f`, `_i`, `_c`, tự xóa sạch sau khi chạy):

- **25 kịch bản cũ (Prompt 02 & 02.1):** **25/25 PASS** (đã siết kiểm tra chính xác mã lỗi MySQL `1062`, `1452`, `3819`).
- **7 kịch bản hồi quy mới (Prompt 02.2):** **7/7 PASS** (phát hiện & chống partial update khi phiên mới gặp dòng cũ `[26]`, `Com_alter_table delta=0` khi chạy lại 005 `[27]`, phục hồi khi 005 gián đoạn và không tự bật lại phiên cũ `[28]`, chặn dữ liệu hỏng bằng `SIGNAL 45000` mã `1644` `[29]`, rollback 005 giữ nguyên dữ liệu `[30]`, phân biệt 3 trạng thái UPSERT `[31]`, dữ liệu `users`/`tour_bookings` nguyên vẹn `[37]`).
- **5 kịch bản transaction đồng thời thực sự bằng 2 kết nối MySQL độc lập (`proc_open`):** **5/5 PASS** (`[32]` bật chia sẻ đồng thời khi chưa có dòng, `[33]` gửi GPS đồng thời với tắt chia sẻ, `[34]` 2 gói GPS sai thứ tự thời gian, `[35]` gói GPS phiên cũ đến sau khi bật lại, `[36]` rời đoàn đồng thời với ghi GPS không deadlock).
- **Chưa kiểm thử (NOT IMPLEMENTED):** Các kiểm thử HTTP REST API (Bearer token, 403/409/422, rate limiting) và WebSocket realtime — thuộc **Prompt 03** và **Prompt 04**.
