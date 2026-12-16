# Thiết kế Cơ sở dữ liệu GPS & Chia sẻ vị trí (Phân hệ Thiện – CMP177)

Tài liệu kỹ thuật bàn giao sau **Prompt 02 + Prompt 02.1 (Code Review Fixes)** trên **MySQL 8.0.19+** (UTF-8 `utf8mb4`, UTC `*_utc`, phiên bản kiểm thử thực tế: **MySQL 8.0.30**).

---

## 1. Tổng quan kiến trúc, tương thích MySQL và tái sử dụng schema

- **Yêu cầu phiên bản MySQL thống nhất:** **MySQL 8.0.19 trở lên** (đã xác minh trên môi trường nhóm: MySQL `8.0.30`).
  - `CHECK` constraints được thực thi thực sự từ **MySQL 8.0.16+**.
  - Cú pháp `INSERT ... VALUES (...) AS new_loc ON DUPLICATE KEY UPDATE ...` yêu cầu **MySQL 8.0.19+** (thay thế `VALUES(col)` đã bị deprecated từ MySQL 8.0.20).
- **Tái sử dụng hoàn toàn schema chung** ([00_cmp177_full_schema.sql](schema/00_cmp177_full_schema.sql) — giữ nguyên 16 bảng, 24 khóa ngoại):
  - `users` (Tâm): lấy `id`, `full_name`, `status` (không lưu trùng họ tên).
  - `tour_groups` (Thuận): kiểm tra đoàn `status = 'active'`.
  - `group_members` (Thuận): xác định tư cách thành viên qua `UNIQUE KEY uq_members_group_user (group_id, user_id)`, xác định trưởng đoàn qua `role = 'leader'` và quyền truy cập qua `status = 'active'`.
  - Tách biệt hoàn toàn với `tour_bookings`, `checkin_sessions`, `checkin_records`.
- **Hai bảng GPS của Thiện:**
  1. `location_shares`: quản lý trạng thái đồng ý chia sẻ và số phiên chia sẻ (`consent_version`) theo từng `(group_id, user_id)`.
  2. `group_locations`: lưu **duy nhất vị trí mới nhất** của từng `(group_id, user_id)` kèm `consent_version` của phiên chia sẻ tương ứng.

---

## 2. Sơ đồ ERD phần GPS

```mermaid
erDiagram
    users ||--o{ group_members : "tham gia"
    tour_groups ||--o{ group_members : "chứa"
    group_members ||--o| location_shares : "điều khiển chia sẻ (group_id, user_id)"
    location_shares ||--o| group_locations : "lưu vị trí mới nhất (ON DELETE CASCADE)"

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
        BIGINT_UNSIGNED consent_version "DEFAULT 0, tăng khi 0->1"
        DATETIME_3 consent_updated_at_utc "UTC mili-giây"
    }

    group_locations {
        BIGINT_UNSIGNED group_id PK_FK
        BIGINT_UNSIGNED user_id PK_FK
        BIGINT_UNSIGNED consent_version "DEFAULT 1, CHECK >= 1"
        DECIMAL_10_7 latitude "CHECK -90..90"
        DECIMAL_10_7 longitude "CHECK -180..180"
        DECIMAL_8_2 accuracy_m "NULL, CHECK >= 0"
        DATETIME_3 captured_at_utc "UTC mili-giây - thiết bị"
        DATETIME_3 received_at_utc "UTC mili-giây - máy chủ"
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
| `consent_version` | `BIGINT UNSIGNED` | NO | `0` | Số phiên chia sẻ tăng đơn điệu mỗi khi chuyển `0 -> 1` (không tăng khi đang bật). |
| `consent_updated_at_utc` | `DATETIME(3)` | NO | `CURRENT_TIMESTAMP(3)` | Thời điểm UTC (mili-giây) gần nhất thay đổi trạng thái chia sẻ. |

**Chỉ mục:**
- `PRIMARY KEY (group_id, user_id)`
- `KEY idx_location_shares_group_enabled (group_id, is_enabled, user_id)`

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

**Chỉ mục:**
- `PRIMARY KEY (group_id, user_id)`
- `KEY idx_group_locations_captured (group_id, captured_at_utc)`
- `KEY idx_group_locations_group_received (group_id, received_at_utc)`

---

## 4. Migration SQL, an toàn triển khai và rollback

| Tệp | Mục đích |
| --- | --- |
| `backend/database/migrations/004_gps_location_hardening.sql` | Migration 004 đã bàn giao ở Prompt 02 (giữ nguyên, không sửa nội dung cũ). |
| `backend/database/migrations/004_gps_location_hardening_rollback.sql` | Rollback của Migration 004. |
| `backend/database/migrations/005_gps_location_review_fixes.sql` | **Migration 005 (Idempotent)**: bổ sung `consent_version`, `DATETIME(3)`, `chk_group_locations_consent_version`, và tự hoàn thiện mọi ràng buộc/index của 004 nếu thiếu. |
| `backend/database/migrations/005_gps_location_review_fixes_rollback.sql` | Rollback an toàn đưa 2 bảng GPS về trạng thái sau 004 (không xóa bảng, không xóa dòng tọa độ). |
| `backend/database/schema/00_cmp177_full_schema.sql` | Schema cài mới đã đồng bộ sẵn cấu trúc sau Migration 005. |

### 4.1. Ma trận an toàn khi áp dụng Migration 005

| Trạng thái database đích | Hành vi khi chạy `005_gps_location_review_fixes.sql` |
| --- | --- |
| Chưa chạy 004 | Tạo đủ 5 `CHECK`, 2 index, `consent_version`, nâng cấp `DATETIME(3)`. |
| Đã chạy 004 | Bỏ qua phần 004 đã có, chỉ thêm `consent_version`, `chk_group_locations_consent_version` và `DATETIME(3)`. |
| 004 chạy dở (chỉ sửa được 1 phần) | Tự phát hiện qua `information_schema` và bổ sung đúng các thành phần còn thiếu mà không lỗi trùng. |
| Cài mới từ `00_cmp177_full_schema.sql` | Bỏ qua được `004` và `005`; nếu lỡ chạy lại `005` vẫn an toàn (no-op), không mất dữ liệu. |

### 4.2. Hướng dẫn áp dụng & rollback

1. Luôn sao lưu trước khi nâng cấp bằng `mysqldump --single-transaction`.
2. Kiểm tra dữ liệu hiện có trước khi thêm `CHECK` (đảm bảo không có tọa độ ngoài phạm vi hoặc `accuracy_m < 0`):
   ```sql
   SELECT COUNT(*) AS invalid_coords
   FROM group_locations
   WHERE latitude < -90 OR latitude > 90
      OR longitude < -180 OR longitude > 180
      OR (accuracy_m IS NOT NULL AND accuracy_m < 0);
   ```
3. Áp dụng Migration 005 (chỉ trên database được chủ sở hữu phê duyệt):
   ```powershell
   mysql -h 127.0.0.1 -P 3306 -u root -p cmp177_tour_manager < backend/database/migrations/005_gps_location_review_fixes.sql
   ```
4. Rollback Migration 005 (lưu ý: xóa cột `consent_version` làm mất số phiên chia sẻ, đưa `DATETIME(3)` về `DATETIME` cắt bỏ mili-giây):
   ```powershell
   mysql -h 127.0.0.1 -P 3306 -u root -p cmp177_tour_manager < backend/database/migrations/005_gps_location_review_fixes_rollback.sql
   ```

---

## 5. Quy trình quản lý phiên chia sẻ và SQL chuẩn cuối cùng

### 5.1. Bật chia sẻ (idempotent trong transaction)

- Khóa dòng `location_shares` bằng `SELECT ... FOR UPDATE`.
- Nếu chưa có dòng: chèn `is_enabled = 1, consent_version = 1, consent_updated_at_utc = UTC_TIMESTAMP(3)`.
- Nếu đang tắt (`is_enabled = 0`): cập nhật `is_enabled = 1, consent_version = consent_version + 1, consent_updated_at_utc = UTC_TIMESTAMP(3)` và `DELETE FROM group_locations` (phòng ngừa).
- Nếu đang bật (`is_enabled = 1`): **giữ nguyên** `consent_version` và `consent_updated_at_utc` để tránh làm mất hiệu lực phiên hiện tại khi người dùng bấm bật lặp lại.
- Trả `consent_version` về cho client để đính kèm trong các lần gửi tọa độ.

### 5.2. Tắt chia sẻ hoặc khi thành viên rời đoàn (trong transaction)

- Khóa dòng `location_shares` bằng `SELECT ... FOR UPDATE`.
- Cập nhật `is_enabled = 0, consent_updated_at_utc = UTC_TIMESTAMP(3)` (giữ nguyên `consent_version` hiện tại để lần bật kế tiếp tăng lên `+1`).
- Thực thi `DELETE FROM group_locations WHERE group_id = :group_id AND user_id = :user_id`.
- Khi thành viên rời đoàn (`group_members.status IN ('left', 'removed')`), dịch vụ quản lý đoàn / PHP API gọi cùng quy trình tắt chia sẻ này để nếu sau này thành viên tham gia lại (`status = 'active'`) sẽ **không tự khôi phục quyền chia sẻ cũ**.

### 5.3. Ghi tọa độ GPS trong transaction (chống race condition & phiên cũ)

1. `START TRANSACTION;`
2. Khóa và kiểm tra đồng nhất:
   ```sql
   SELECT ls.is_enabled, ls.consent_version, ls.consent_updated_at_utc, gm.status AS member_status
   FROM location_shares ls
   INNER JOIN group_members gm
     ON gm.group_id = ls.group_id AND gm.user_id = ls.user_id
   WHERE ls.group_id = :group_id AND ls.user_id = :user_id
   FOR UPDATE;
   ```
   - Từ chối (rollback) nếu `member_status != 'active'`, `is_enabled != 1`, `ls.consent_version != :expected_consent_version`, hoặc `:captured_at_utc < ls.consent_updated_at_utc`.
3. Thực thi **SQL UPSERT cuối cùng** (chỉ cập nhật khi `captured_at_utc` **mới hơn thực sự** `>` hoặc chuyển sang `consent_version` mới hơn; gói trùng timestamp không làm mới `received_at_utc` và không kéo dài TTL):
   ```sql
   INSERT INTO group_locations (
     group_id, user_id, consent_version, latitude, longitude, accuracy_m, captured_at_utc, received_at_utc
   )
   VALUES (
     :group_id, :user_id, :consent_version, :latitude, :longitude, :accuracy_m, :captured_at_utc, UTC_TIMESTAMP(3)
   )
   AS new_loc
   ON DUPLICATE KEY UPDATE
     consent_version = IF(
       new_loc.consent_version > group_locations.consent_version
       OR new_loc.captured_at_utc > group_locations.captured_at_utc,
       new_loc.consent_version,
       group_locations.consent_version
     ),
     latitude = IF(
       new_loc.consent_version > group_locations.consent_version
       OR new_loc.captured_at_utc > group_locations.captured_at_utc,
       new_loc.latitude,
       group_locations.latitude
     ),
     longitude = IF(
       new_loc.consent_version > group_locations.consent_version
       OR new_loc.captured_at_utc > group_locations.captured_at_utc,
       new_loc.longitude,
       group_locations.longitude
     ),
     accuracy_m = IF(
       new_loc.consent_version > group_locations.consent_version
       OR new_loc.captured_at_utc > group_locations.captured_at_utc,
       new_loc.accuracy_m,
       group_locations.accuracy_m
     ),
     received_at_utc = IF(
       new_loc.consent_version > group_locations.consent_version
       OR new_loc.captured_at_utc > group_locations.captured_at_utc,
       new_loc.received_at_utc,
       group_locations.received_at_utc
     ),
     captured_at_utc = IF(
       new_loc.consent_version > group_locations.consent_version
       OR new_loc.captured_at_utc > group_locations.captured_at_utc,
       new_loc.captured_at_utc,
       group_locations.captured_at_utc
     );
   ```
4. `COMMIT;`

### 5.4. SQL truy vấn vị trí trực tiếp cuối cùng

Kiểm tra đồng thời: trạng thái đoàn/tài khoản/thành viên `active`, `is_enabled = 1`, khớp `consent_version`, `captured_at_utc >= consent_updated_at_utc`, `received_at_utc >= consent_updated_at_utc`, TTL theo **cả** `received_at_utc` lẫn `captured_at_utc`, và chặn đồng hồ tương lai bất hợp lý (`max_future_skew`):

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

## 6. Kết quả kiểm thử tự động (Prompt 02 + Prompt 02.1)

- **Môi trường kiểm thử:** MySQL `8.0.30` cô lập tạm thời (không đụng database dùng chung), tên DB kiểm thử duy nhất `cmp177_gps_test_f9e8d7c6` (+ `_p` và `_f` cho bài test chạy dở & cài mới, tự xóa sạch sau khi test).
- **Lệnh kiểm thử:** `php backend/tests/gps_database_test.php`
- **Tổng kết:** **25 PASS, 0 FAIL** (các hạng mục cần PHP REST API / WebSocket được đánh dấu **NOT IMPLEMENTED** ở mục 7).

| STT | Kịch bản kiểm thử | Kết quả |
| --- | --- | :---: |
| 01 | Migration 004 + 005 chạy thành công (`CHECK=5`, `DATETIME_PRECISION=3`) | **PASS** |
| 02 | Khóa chính `location_shares (group_id, user_id)` chặn trùng | **PASS** |
| 03 | Khóa ngoại chặn user chỉ đặt tour & chặn tọa độ mồ côi | **PASS** |
| 04 | Khóa chính `group_locations (group_id, user_id)` không tạo nhiều dòng | **PASS** |
| 05 | 5 `CHECK` constraint chặn `lat=91`, `lng=-181`, `accuracy=-1`, `is_enabled=2`, `consent_version=0` | **PASS** |
| 06 | Trạng thái chia sẻ mặc định là tắt (`is_enabled=0`, `consent_version=0`) | **PASS** |
| 07 | Cập nhật vị trí mới nhất (UPSERT) | **PASS** |
| 08 | Không để vị trí cũ ghi đè vị trí mới | **PASS** |
| 09 | Truy vấn thành viên đang chia sẻ trong đoàn A (`leader` trước `member`) | **PASS** |
| 10 | Không trả về vị trí của người đã tắt chia sẻ | **PASS** |
| 11 | Không trả về vị trí quá hạn (`received_at_utc > 180s`) | **PASS** |
| 12 | Không trộn dữ liệu vị trí giữa đoàn A và đoàn B | **PASS** |
| 13 | Thành viên rời đoàn (`status='left'`) ngừng hiển thị vị trí | **PASS** |
| 14 | Bật lại chia sẻ không làm xuất hiện vị trí cũ | **PASS** |
| 15 | 16 bảng, 24 khóa ngoại và dữ liệu bảng nghiệp vụ cũ không bị ảnh hưởng | **PASS** |
| 16 | Rollback Migration 005 + 004 an toàn, giữ nguyên các dòng `group_locations` | **PASS** |
| 17 | **[FIX 01]** GPS cũ (`captured_at_utc > 180s`) vừa được server nhận không hiển thị | **PASS** |
| 18 | **[FIX 02]** GPS trùng timestamp không ghi đè tọa độ và không làm mới `received_at_utc` | **PASS** |
| 19 | **[FIX 01]** GPS thời gian tương lai bất hợp lý (`+600s`) bị loại khỏi truy vấn trực tiếp | **PASS** |
| 20 | **[FIX 04]** GPS từ phiên chia sẻ cũ đến muộn bị từ chối bởi `consent_version` | **PASS** |
| 21 | **[FIX 03/04]** Bật/tắt chia sẻ trong cùng 1 giây tăng `consent_version` & độ phân giải ms | **PASS** |
| 22 | **[FIX 04]** Bật chia sẻ lặp lại khi đang bật giữ nguyên phiên và vị trí đang live | **PASS** |
| 23 | **[FIX 04]** Rời đoàn rồi tham gia lại không tự khôi phục quyền chia sẻ cũ | **PASS** |
| 24 | **[FIX 06]** Migration 005 phục hồi an toàn DB chạy dở 004 & chạy lặp 2 lần không lỗi | **PASS** |
| 25 | **[FIX 06]** Full schema cài mới (`00_cmp177_full_schema.sql`) + chạy 005 an toàn (no-op) | **PASS** |

---

## 7. Các quy tắc cần triển khai ở PHP REST API (Prompt 03) và WebSocket (Prompt 04)

- Xác thực Bearer token (`AuthMiddleware`), kiểm tra thành viên active (`AuthorizationPolicy::requireActiveMember`).
- Kiểm tra lệch đồng hồ và từ chối sớm (HTTP `422`) các gói GPS có `captured_at_utc` quá cũ (> TTL cấu hình) hoặc ở tương lai quá ngưỡng (`max_future_skew_seconds`, đề xuất 60s).
- Bắt buộc client gửi `consent_version` nhận được từ API bật chia sẻ; nếu lệch phiên trả HTTP `409 Conflict` để client đồng bộ lại trạng thái chia sẻ.
- Thực thi transaction `SELECT ... FOR UPDATE` khi bật/tắt chia sẻ và khi ghi GPS để loại bỏ race condition.
- Khi có API rời đoàn/xóa thành viên, đồng bộ tắt chia sẻ và xóa dòng `group_locations`.
- Chống spam tốc độ gửi GPS (rate limiting) và đẩy sự kiện vị trí theo phòng `group_id` qua WebSocket ở Prompt 04.
