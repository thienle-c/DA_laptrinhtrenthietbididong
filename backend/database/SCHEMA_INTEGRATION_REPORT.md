# Báo cáo tích hợp Schema dùng chung CMP177

Tài liệu này đối chiếu bộ schema dùng chung tại [00_cmp177_full_schema.sql](schema/00_cmp177_full_schema.sql) (15 bảng, database `cmp177_tour_manager`) với các migration tham chiếu cũ của phân hệ Thiên (`migrations/000_reference_shared_tables.sql` và `migrations/001_thien_chat_and_notifications.sql`).

> **Nguyên tắc an toàn:** Không chạy đè `000_reference_shared_tables.sql` hoặc `001_thien_chat_and_notifications.sql` lên database `cmp177_tour_manager` đã khởi tạo từ `00_cmp177_full_schema.sql`.

---

## 1. So sánh chi tiết các bảng liên quan trực tiếp

| Bảng | Migration cũ (`000_` / `001_`) | Schema chung (`00_cmp177_full_schema.sql`) | Khác biệt & Ảnh hưởng API |
|---|---|---|---|
| `users` | `full_name VARCHAR(120)`, `role ENUM('customer','guide','leader','admin')`, `created_at` | `full_name VARCHAR(150)`, thêm `phone`, đổi `role` → `system_role ENUM('user','admin')`, thêm `status ENUM('active','locked')`, `created_at_utc`, `updated_at_utc` | `AuthMiddleware.php` phải đọc `u.system_role AS role` và kiểm tra `u.status = 'active'`. |
| `user_tokens` | `expires_at`, `revoked_at`, `created_at` | `expires_at_utc`, `revoked_at_utc`, `created_at_utc` | `AuthMiddleware.php` phải kiểm tra `revoked_at_utc IS NULL AND expires_at_utc > UTC_TIMESTAMP()`. |
| `tour_groups` | `tour_id`, `departure_time`, `status ENUM('planned','active','completed','cancelled')`, `created_at` | `departure_id` (FK `tour_departures.id`), `status ENUM('forming','active','completed','cancelled')`, `created_at_utc` | Bỏ `tour_id` trực tiếp trên đoàn; `AuthorizationPolicy.php` chỉ đọc `tg.name` nên tương thích. |
| `group_members` | PK kép `(group_id, user_id)`, `role ENUM('member','guide','leader','admin')`, `status ENUM('active','removed','left')`, `joined_at` | Thêm `id` PK + `UNIQUE (group_id, user_id)`, thêm `booking_id` (FK `tour_bookings.id` `ON DELETE SET NULL`), `role ENUM('leader','guide','member')`, `status ENUM('invited','active','left','removed')`, `joined_at_utc`, `created_at_utc` | `AuthorizationPolicy.php` lọc `status = 'active'` vẫn hoạt động. Chính sách đề xuất đăng thông báo cập nhật thành `['leader', 'guide']`. |
| `group_messages` | `content TEXT`, `created_at`, FK `ON DELETE CASCADE` | `body TEXT`, `created_at_utc`, FK `ON DELETE RESTRICT` | `ChatRepository.php` phải `INSERT` vào `body`, `created_at_utc` và `SELECT gm.body AS content`, `created_at_utc AS created_at` để giữ nguyên JSON cho Flutter. |
| `group_announcements` | `category ENUM(...)`, `related_itinerary_id VARCHAR(64)`, `created_at`, FK `ON DELETE CASCADE` | Bỏ cột `category`, đổi `related_itinerary_id` → `related_itinerary_item_id BIGINT UNSIGNED` (FK `itinerary_items.id` `ON DELETE SET NULL`), `created_at_utc`, FK `ON DELETE RESTRICT` | `announcements/index.php` và `websocket/server.php` đọc/ghi `related_itinerary_item_id` (kiểu số nguyên hoặc `NULL`) và `created_at_utc`; tạm trả `'category' => 'general'` trong JSON để giữ tương thích Flutter cho đến khi nhóm chốt có thêm cột `category` hay không. |
| `announcement_reads` | `read_at` | `read_at_utc`, FK `fk_reads_user ON DELETE RESTRICT` | `announcements/index.php` và `announcements/read.php` phải dùng `read_at_utc`. |

---

## 2. Bảng giữ nguyên vs Bảng cần chuyển đổi

- **Nếu khởi tạo mới (như DB `cmp177_tour_manager` hiện tại):** dùng trực tiếp 15 bảng trong `backend/database/schema/00_cmp177_full_schema.sql`. Không cần bảng nào khác; nhắc lịch cục bộ của Thiên lưu trong SQLite trên thiết bị.
- **Nếu có môi trường cũ đã lỡ chạy `000_` + `001_` và có dữ liệu thật:** không chạy `00_cmp177_full_schema.sql`; cần viết script `ALTER TABLE` chuyển đổi từng cột (`content` → `body`, `created_at` → `created_at_utc`, `read_at` → `read_at_utc`, `related_itinerary_id` → `related_itinerary_item_id`, `role` → `system_role`, v.v.) và giữ nguyên dữ liệu hiện có.

---

## 3. Tác động tới từng thành viên

- **Tâm (`users`, `user_tokens`, `tours`, `tour_departures`, `tour_bookings`):** dùng `system_role`, `status`, `*_utc`; tách biệt `tour_bookings` với `group_members` (đặt tour thành công không tự thêm vào đoàn).
- **Thuận (`tour_groups`, `group_members`, `checkin_sessions`, `checkin_records`):** `tour_groups` gắn `departure_id`; `group_members` có `status` gồm `invited`/`active`/`left`/`removed` và liên kết tùy chọn `booking_id`.
- **Việt (`itinerary_items`):** là bảng nguồn cho `group_announcements.related_itinerary_item_id` và `checkin_sessions.itinerary_item_id`; app đọc về SQLite để xem offline và làm đầu vào cho nhắc lịch của Thiên.
- **Thiên (`group_messages`, `group_announcements`, `announcement_reads` + SQLite nhắc lịch):** đã cập nhật toàn bộ `AuthMiddleware.php`, `ChatRepository.php`, `AuthorizationPolicy.php`, `announcements/index.php`, `announcements/read.php`, `websocket/server.php` và `config.example.php` khớp với `00_cmp177_full_schema.sql` trong khi vẫn giữ nguyên hợp đồng JSON với Flutter.
- **Thiện (`location_shares`, `group_locations`):** bảng mới trong schema chung, tách biệt hoàn toàn với phần của Thiên; khóa ngoại trỏ `(group_id, user_id)` của `group_members`.

---

## 4. Lệnh khởi tạo và kiểm tra MySQL dùng chung (Laragon)

```powershell
# 1. Khởi tạo mới (chỉ chạy khi DB chưa có bảng)
mysql -h 127.0.0.1 -P 3306 -u root -p -e "SOURCE backend/database/schema/00_cmp177_full_schema.sql"

# 2. Kiểm tra đủ 15 bảng và khóa ngoại
mysql -h 127.0.0.1 -P 3306 -u root -p -e "USE cmp177_tour_manager; SHOW TABLES;"
```

- Khi chạy PHP local, sao chép `backend/config/config.example.php` thành `backend/config/config.php` (đã có trong `.gitignore`) và cấu hình thông tin MySQL cục bộ, không đưa mật khẩu hay token lên Git.

