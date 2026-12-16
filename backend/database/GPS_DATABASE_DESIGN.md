# Thiết kế Cơ sở dữ liệu GPS & Chia sẻ vị trí (Phân hệ Thiện – CMP177)

Tài liệu kỹ thuật bàn giao cho **Giai đoạn 2 (Database GPS)** trên MySQL 8.0+ (UTF-8 `utf8mb4`, UTC `*_utc`).

---

## 1. Tổng quan kiến trúc và tái sử dụng schema

Phân hệ GPS của Thiện **tái sử dụng hoàn toàn** các bảng dùng chung hiện có trong `backend/database/schema/00_cmp177_full_schema.sql`, không tạo thêm bảng tài khoản, đoàn hay thành viên trùng lặp:

- `users` (Tâm): lấy `id`, `full_name`, `status` (không lưu trùng họ tên trong bảng GPS).
- `tour_groups` (Thuận): lấy `id`, `name`, `status` (chỉ đoàn `status = 'active'` mới cho phép chia sẻ/xem vị trí trực tiếp).
- `group_members` (Thuận): xác định tư cách thành viên trong đoàn qua `UNIQUE KEY uq_members_group_user (group_id, user_id)`, xác định trưởng đoàn qua `role = 'leader'` và trạng thái hoạt động qua `status = 'active'`.
- Tách biệt hoàn toàn với `tour_bookings` (đặt tour thành công không tự động tạo bản ghi `group_members`) và tách biệt với `checkin_sessions` / `checkin_records` (điểm danh QR + GPS của Thuận).

Hai bảng thuộc phạm vi của Thiện (đã được định nghĩa trong schema chung và được tăng cường ràng buộc ở **Migration 004**):
1. `location_shares`: lưu trạng thái đồng ý chia sẻ vị trí theo từng `(group_id, user_id)`.
2. `group_locations`: lưu **duy nhất vị trí mới nhất** của từng `(group_id, user_id)` đang chia sẻ (không lưu lịch sử di chuyển liên tục để giảm dung lượng và bảo vệ quyền riêng tư).

---

## 2. Sơ đồ ERD phần GPS

```mermaid
erDiagram
    users ||--o{ group_members : "tham gia"
    tour_groups ||--o{ group_members : "chứa"
    group_members ||--o| location_shares : "điều khiển chia sẻ (group_id, user_id)"
    location_shares ||--o| group_locations : "cho phép lưu vị trí mới nhất (ON DELETE CASCADE)"

    users {
        BIGINT_UNSIGNED id PK
        VARCHAR_150 full_name
        ENUM status "active|locked"
    }

    tour_groups {
        BIGINT_UNSIGNED id PK
        BIGINT_UNSIGNED departure_id FK
        VARCHAR_150 name
        ENUM status "forming|active|completed|cancelled"
    }

    group_members {
        BIGINT_UNSIGNED id PK
        BIGINT_UNSIGNED group_id UK
        BIGINT_UNSIGNED user_id UK
        ENUM role "leader|guide|member"
        ENUM status "invited|active|left|removed"
    }

    location_shares {
        BIGINT_UNSIGNED group_id PK_FK
        BIGINT_UNSIGNED user_id PK_FK
        TINYINT_1 is_enabled "DEFAULT 0, CHECK IN (0,1)"
        DATETIME consent_updated_at_utc "UTC"
    }

    group_locations {
        BIGINT_UNSIGNED group_id PK_FK
        BIGINT_UNSIGNED user_id PK_FK
        DECIMAL_10_7 latitude "CHECK -90..90"
        DECIMAL_10_7 longitude "CHECK -180..180"
        DECIMAL_8_2 accuracy_m "NULL, CHECK >= 0"
        DATETIME captured_at_utc "UTC - thời gian thiết bị"
        DATETIME received_at_utc "UTC - thời gian máy chủ"
    }
```

---

## 3. Từ điển dữ liệu

### 3.1. Bảng `location_shares`

| Cột | Kiểu dữ liệu | Null | Mặc định | Ràng buộc / Ý nghĩa |
| --- | --- | :---: | --- | --- |
| `group_id` | `BIGINT UNSIGNED` | NO | — | PK (phần 1), FK tới `group_members(group_id, user_id)` (`ON DELETE RESTRICT`). |
| `user_id` | `BIGINT UNSIGNED` | NO | — | PK (phần 2), FK tới `group_members(group_id, user_id)` (`ON DELETE RESTRICT`). |
| `is_enabled` | `TINYINT(1)` | NO | `0` | Trạng thái đồng ý chia sẻ (`0` = tắt, `1` = bật). `CHECK (is_enabled IN (0, 1))`. |
| `consent_updated_at_utc` | `DATETIME` | NO | `CURRENT_TIMESTAMP` | Thời điểm UTC gần nhất người dùng thay đổi trạng thái bật/tắt chia sẻ. |

**Chỉ mục (Indexes):**
- `PRIMARY KEY (group_id, user_id)` — đảm bảo mỗi thành viên chỉ có đúng 1 cấu hình chia sẻ trong mỗi đoàn.
- `KEY idx_location_shares_group_enabled (group_id, is_enabled, user_id)` — tối ưu truy vấn lọc thành viên đang bật chia sẻ (`is_enabled = 1`) theo đoàn.

### 3.2. Bảng `group_locations`

| Cột | Kiểu dữ liệu | Null | Mặc định | Ràng buộc / Ý nghĩa |
| --- | --- | :---: | --- | --- |
| `group_id` | `BIGINT UNSIGNED` | NO | — | PK (phần 1), FK tới `location_shares(group_id, user_id)` (`ON DELETE CASCADE`). |
| `user_id` | `BIGINT UNSIGNED` | NO | — | PK (phần 2), FK tới `location_shares(group_id, user_id)` (`ON DELETE CASCADE`). |
| `latitude` | `DECIMAL(10,7)` | NO | — | Vĩ độ GPS (độ chính xác ~1.1 cm). `CHECK (latitude >= -90.0000000 AND latitude <= 90.0000000)`. |
| `longitude` | `DECIMAL(10,7)` | NO | — | Kinh độ GPS. `CHECK (longitude >= -180.0000000 AND longitude <= 180.0000000)`. |
| `accuracy_m` | `DECIMAL(8,2)` | YES | `NULL` | Độ chính xác GPS theo mét. `CHECK (accuracy_m IS NULL OR accuracy_m >= 0.00)`. |
| `captured_at_utc` | `DATETIME` | NO | — | Thời điểm UTC thiết bị đọc được tọa độ GPS (dùng để chống gói cũ ghi đè gói mới). |
| `received_at_utc` | `DATETIME` | NO | `CURRENT_TIMESTAMP` | Thời điểm UTC đáng tin cậy do máy chủ MySQL/PHP ghi nhận (dùng để tính hết hạn TTL). |

**Chỉ mục (Indexes):**
- `PRIMARY KEY (group_id, user_id)` — đảm bảo tối đa 1 bản ghi vị trí mới nhất cho mỗi thành viên trong mỗi đoàn.
- `KEY idx_group_locations_captured (group_id, captured_at_utc)` — hỗ trợ sắp xếp/đối chiếu thời điểm thiết bị lấy mẫu.
- `KEY idx_group_locations_group_received (group_id, received_at_utc)` — tối ưu lọc vị trí còn hạn theo thời gian máy chủ (`received_at_utc`).

---

## 4. Migration SQL, hướng dẫn áp dụng và rollback

- **Migration tiến (forward):** `backend/database/migrations/004_gps_location_hardening.sql`
- **Rollback an toàn:** `backend/database/migrations/004_gps_location_hardening_rollback.sql`
- **Schema cài mới đồng bộ:** `backend/database/schema/00_cmp177_full_schema.sql` (đã tích hợp sẵn 4 `CHECK` và 2 index của Migration 004).

### 4.1. Hướng dẫn áp dụng trên database hiện hữu

> Chỉ chạy trên database đã tồn tại trước Migration 004 (MySQL 8.0.16 trở lên). Không chạy trên database mới tạo từ `00_cmp177_full_schema.sql` đã tích hợp 004.

1. Sao lưu database hiện hữu ngoài repository bằng `mysqldump --single-transaction`.
2. Kiểm tra điều kiện trước khi chạy:
   ```sql
   SELECT VERSION(), DATABASE(), @@session.time_zone;
   SELECT CONSTRAINT_NAME, TABLE_NAME
   FROM information_schema.TABLE_CONSTRAINTS
   WHERE TABLE_SCHEMA = DATABASE()
     AND TABLE_NAME IN ('location_shares', 'group_locations');
   ```
3. Áp dụng migration:
   ```powershell
   mysql -h 127.0.0.1 -P 3306 -u root -p cmp177_tour_manager < backend/database/migrations/004_gps_location_hardening.sql
   ```

### 4.2. Hướng dẫn rollback

- Chạy script rollback an toàn (chỉ gỡ 4 `CHECK` constraint và 2 index mới, **không làm mất dữ liệu GPS**):
  ```powershell
  mysql -h 127.0.0.1 -P 3306 -u root -p cmp177_tour_manager < backend/database/migrations/004_gps_location_hardening_rollback.sql
  ```
- **Cảnh báo mất dữ liệu:** Nếu database trước Migration 004 chưa có hai bảng `location_shares` / `group_locations` và quản trị viên chủ động chạy `DROP TABLE group_locations; DROP TABLE location_shares;`, toàn bộ trạng thái đồng ý chia sẻ và tọa độ GPS mới phát sinh sẽ bị xóa vĩnh viễn.

---

## 5. Các truy vấn SQL mẫu

### 5.1. Bật chia sẻ vị trí (kể cả trưởng đoàn phải tự bật)
```sql
INSERT INTO location_shares (group_id, user_id, is_enabled, consent_updated_at_utc)
VALUES (:group_id, :user_id, 1, UTC_TIMESTAMP())
ON DUPLICATE KEY UPDATE
  is_enabled = 1,
  consent_updated_at_utc = UTC_TIMESTAMP();
```

### 5.2. Tắt chia sẻ vị trí và xóa ngay tọa độ (trong cùng transaction)
```sql
START TRANSACTION;

INSERT INTO location_shares (group_id, user_id, is_enabled, consent_updated_at_utc)
VALUES (:group_id, :user_id, 0, UTC_TIMESTAMP())
ON DUPLICATE KEY UPDATE
  is_enabled = 0,
  consent_updated_at_utc = UTC_TIMESTAMP();

DELETE FROM group_locations
WHERE group_id = :group_id AND user_id = :user_id;

COMMIT;
```

### 5.3. Cập nhật vị trí mới nhất (không cho gói GPS cũ ghi đè vị trí mới hơn)
*(Chỉ thực hiện ở PHP API sau khi xác nhận `group_members.status = 'active'` và `location_shares.is_enabled = 1`)*
```sql
INSERT INTO group_locations (
  group_id, user_id, latitude, longitude, accuracy_m, captured_at_utc, received_at_utc
)
VALUES (
  :group_id, :user_id, :latitude, :longitude, :accuracy_m, :captured_at_utc, UTC_TIMESTAMP()
)
AS new_loc
ON DUPLICATE KEY UPDATE
  latitude        = IF(new_loc.captured_at_utc >= group_locations.captured_at_utc, new_loc.latitude, group_locations.latitude),
  longitude       = IF(new_loc.captured_at_utc >= group_locations.captured_at_utc, new_loc.longitude, group_locations.longitude),
  accuracy_m      = IF(new_loc.captured_at_utc >= group_locations.captured_at_utc, new_loc.accuracy_m, group_locations.accuracy_m),
  received_at_utc = IF(new_loc.captured_at_utc >= group_locations.captured_at_utc, new_loc.received_at_utc, group_locations.received_at_utc),
  captured_at_utc = IF(new_loc.captured_at_utc >= group_locations.captured_at_utc, new_loc.captured_at_utc, group_locations.captured_at_utc);
```

### 5.4. Truy xuất vị trí trực tiếp trong một đoàn (lọc tắt chia sẻ, rời đoàn, quá hạn và tọa độ cũ trước lần bật lại)
```sql
SELECT
  gm.group_id,
  gm.user_id,
  u.full_name,
  gm.role,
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
  AND gl.received_at_utc >= ls.consent_updated_at_utc
  AND gl.received_at_utc >= UTC_TIMESTAMP() - INTERVAL :ttl_seconds SECOND
ORDER BY FIELD(gm.role, 'leader', 'guide', 'member'), gl.received_at_utc DESC;
```

---

## 6. Phân tách trách nhiệm: MySQL vs PHP REST API / WebSocket

| Quy tắc nghiệp vụ / Quyền riêng tư | Thực thi tại MySQL | Thực thi tại PHP REST API / WebSocket (Giai đoạn 3–4) |
| --- | --- | --- |
| Tối đa 1 bản ghi vị trí mới nhất / thành viên / đoàn | `PRIMARY KEY (group_id, user_id)` | Dùng `INSERT ... ON DUPLICATE KEY UPDATE` |
| Chỉ người có trong `group_members` mới tạo được `location_shares` | `FK fk_location_shares_membership` | Kiểm tra `AuthorizationPolicy::requireActiveMember()` (`status = 'active'`) |
| Đặt tour (`tour_bookings`) không tự vào đoàn | Tách bảng + FK chỉ trỏ `group_members` | Không suy diễn quyền đoàn từ `tour_bookings` |
| Tọa độ hợp lệ (`-90..90`, `-180..180`), `accuracy_m >= 0`, `is_enabled IN (0,1)` | 4 `CHECK` constraints (MySQL 8.0.16+) | Validate đầu vào sớm trả HTTP `422` |
| Trạng thái chia sẻ mặc định là tắt | `DEFAULT 0` | Chỉ bật khi người dùng (kể cả `leader`) chủ động gửi yêu cầu bật |
| Tắt chia sẻ xóa ngay tọa độ, bật lại không lộ tọa độ cũ | `FK ON DELETE CASCADE` + lọc `received_at_utc >= consent_updated_at_utc` | Transaction `UPDATE is_enabled = 0` + `DELETE FROM group_locations` |
| Không cho GPS cũ ghi đè vị trí mới hơn | Điều kiện `IF(new_loc.captured_at_utc >= ...)` trong UPSERT | Kiểm tra thêm lệch đồng hồ thiết bị (clock skew) |
| Ngừng truy cập/chia sẻ khi rời đoàn (`left`/`removed`) | Điều kiện `gm.status = 'active'` trong truy vấn | Chặn ghi/đọc ở REST + ngắt/loại khỏi phòng WebSocket |
| Không hiển thị vị trí quá hạn như trực tiếp | Lọc `received_at_utc >= UTC_TIMESTAMP() - INTERVAL :ttl SECOND` | Cấu hình tham số TTL và báo trạng thái `stale` trên client nếu cần |
| Không trộn dữ liệu giữa hai đoàn | Lọc theo `group_id` + khóa chính ghép | Xác thực quyền theo từng `group_id` từ Bearer token |

---

## 7. Các thông số đề xuất và quyết định nghiệp vụ cần nhóm thống nhất

*(Các giá trị dưới đây là **đề xuất có thể cấu hình** trong `backend/config/config.php`, chưa coi là quy định cứng của nhóm)*:

1. **Thời hạn vị trí trực tiếp (TTL):** Đề xuất mặc định `180` giây (3 phút) tính theo `received_at_utc`.
2. **Tần suất gửi GPS từ Flutter:** Đề xuất 10–15 giây/lần hoặc khi di chuyển tối thiểu 10–15 mét, chỉ gửi khi người dùng bật chia sẻ và đang mở ứng dụng.
3. **Ngưỡng lệch đồng hồ thiết bị (`captured_at_utc`):** Đề xuất từ chối hoặc chuẩn hóa nếu `captured_at_utc` vượt quá tương lai > 60 giây so với `UTC_TIMESTAMP()`.
4. **Quyền xem vị trí giữa các vai trò:** Đề xuất mọi thành viên `status = 'active'` trong đoàn đều xem được vị trí của các thành viên khác đã bật `is_enabled = 1` trong cùng đoàn (phân biệt rõ biểu tượng `leader`, `guide`, `member`).
5. **Chính sách dọn dữ liệu khi đoàn kết thúc (`tour_groups.status IN ('completed','cancelled')`):** Đề xuất ngừng chia sẻ và xóa các dòng `group_locations` của đoàn đã kết thúc.
6. **Cơ chế đẩy realtime WebSocket (Giai đoạn 4):** Có thể tái sử dụng worker `backend/websocket/server.php` theo mô hình outbox tương tự `announcement_ws_outbox` hoặc đẩy trực tiếp qua phòng `group_id` (sẽ chốt khi sang Prompt 04).
