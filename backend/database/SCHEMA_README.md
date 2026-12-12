# CMP177 - Cơ sở dữ liệu dùng chung (ĐỀ XUẤT)

**Dành cho cả 5 thành viên:** Tâm, Thuận, Việt, Thiên, Thiện. Hệ thống: Flutter/Dart → PHP REST API → MySQL; SQLite chỉ dùng dữ liệu cục bộ, WebSocket cho sự kiện thời gian thực. Không Firebase.

> **Quan trọng:** Đây là schema khởi tạo mới, được xây dựng theo phạm vi chức năng nhóm đã trao đổi, **chưa được đối chiếu với toàn bộ repository thực tế**. Không được coi đây là migration nâng cấp an toàn cho cơ sở dữ liệu hiện hữu. Chỉ dùng khi nhóm thống nhất schema và DB chưa có bảng trùng tên. File SQL không có seed, không có mật khẩu.

## 1. Chạy trên Laragon

Ảnh cấu hình của bạn cho biết **Apache cổng 800** và **MySQL cổng 3306**. Cổng Apache không phải cổng MySQL; WebSocket cần cổng riêng (chẳng hạn 8081) nếu nhóm thống nhất.

1. Mở Laragon và bật **Start All**; kiểm tra MySQL đang chạy ở `127.0.0.1:3306`.
2. Dùng HeidiSQL / phpMyAdmin đi kèm Laragon (nếu đã cài), kết nối MySQL, mở tệp `backend/database/schema/00_cmp177_full_schema.sql`, chạy trên **cơ sở dữ liệu mới**. Tệp tự tạo DB `cmp177_tour_manager`.
3. Hoặc trong PowerShell ở thư mục gốc dự án, dùng cú pháp (đường dẫn `mysql.exe` phụ thuộc phiên bản Laragon; dùng executable hiện có):

   ```powershell
   mysql -h 127.0.0.1 -P 3306 -u root -p -e "SELECT VERSION();"
   mysql -h 127.0.0.1 -P 3306 -u root -p -e "SOURCE backend/database/schema/00_cmp177_full_schema.sql"
   ```

   Nếu MySQL CLI không nhận `SOURCE` hoặc vị trí hiện tại khác, mở tệp SQL trong HeidiSQL. Nhập mật khẩu khi công cụ hỏi; **không ghi mật khẩu vào Git**.
4. Kiểm tra bằng SQL:

   ```sql
   USE cmp177_tour_manager;
   SHOW TABLES;
   SELECT COUNT(*) AS table_count FROM information_schema.tables
     WHERE table_schema = 'cmp177_tour_manager' AND table_type='BASE TABLE';
   ```

   Kỳ vọng **15 bảng**, nếu DB vừa tạo trống trước khi nhập. **Chưa xác minh chạy thật với máy Laragon của bạn.**

## 2. Danh sách bảng và phân công

| Người phụ trách | Bảng chính | Mục đích |
|---|---|---|
| **Tâm** | `users`, `user_tokens`, `tours`, `tour_departures`, `tour_bookings` | Tài khoản, đăng nhập, danh mục tour, đợt khởi hành và lượt đặt/hủy |
| **Thuận** | `tour_groups`, `group_members`, `checkin_sessions`, `checkin_records` | Quản lý đoàn, phân vai và điểm danh QR + GPS |
| **Việt** | `itinerary_items` | Lịch trình chung do server quản lý; sao chép sang SQLite để xem offline |
| **Thiên** | `group_messages`, `group_announcements`, `announcement_reads` | Chat theo đoàn, thông báo và trạng thái đã đọc |
| **Thiện** | `location_shares`, `group_locations` | Đồng ý chia sẻ và vị trí mới nhất của thành viên đã bật chia sẻ |

Lưu ý `tour_groups` gắn với `tour_departures`; `tour_bookings` là lượt đặt tour; `group_members` là quyền tham gia đoàn, **không tự suy ra từ booking**.

## 3. Quan hệ cốt lõi

```mermaid
erDiagram
    users ||--o{ user_tokens : has
    users ||--o{ tour_bookings : places
    tours ||--o{ tour_departures : schedules
    tour_departures ||--o{ tour_bookings : receives
    tour_departures ||--o{ tour_groups : contains
    tour_groups ||--o{ group_members : includes
    users ||--o{ group_members : joins
    tour_bookings o|--o{ group_members : can_link
    tour_groups ||--o{ itinerary_items : follows
    tour_groups ||--o{ group_messages : has
    users ||--o{ group_messages : sends
    tour_groups ||--o{ group_announcements : has
    users ||--o{ group_announcements : publishes
    itinerary_items o|--o{ group_announcements : relates_to
    group_announcements ||--o{ announcement_reads : tracked_by
    users ||--o{ announcement_reads : reads
    tour_groups ||--o{ checkin_sessions : holds
    itinerary_items o|--o{ checkin_sessions : relates_to
    checkin_sessions ||--o{ checkin_records : contains
    users ||--o{ checkin_records : checks_in
    group_members ||--o| location_shares : controls
    location_shares ||--o| group_locations : permits
```

## 4. Quy tắc dữ liệu còn cần nhóm chốt

- **Xếp đoàn:** Booking `confirmed` chưa tự động tạo `group_members`. Backend có chức năng xếp đoàn riêng. Nếu `group_members.booking_id` có giá trị, server phải kiểm tra booking thuộc cùng user và đợt khởi hành của đoàn (FK một mình chưa đủ để bảo đảm quy tắc liên bảng).
- **Vai trò:** Vai trò đoàn đề xuất `leader`, `guide`, `member`. `system_role` ở `users` đề xuất `user`, `admin`. Quyền đăng thông báo do PHP kiểm tra và nhóm phê duyệt.
- **QR/GPS:** Thời hạn QR, bán kính, độ mới tọa độ và sai số GPS là tham số từng phiên/chính sách server; không có giá trị cố định bắt buộc. `qr_token_hash` là băm, không lưu QR token rõ. `checkin_records` chỉ ghi **điểm danh thành công** với khóa duy nhất `(session_id, user_id)`, cho phép người bị từ chối thử lại; nếu cần lưu các lần từ chối thì thống nhất thêm bảng audit riêng.
- **Chia sẻ vị trí:** `location_shares.is_enabled` không tương đương quyền GPS để điểm danh. Backend chỉ nhận vị trí và trả dữ liệu khi thành viên đang active, đồng ý chia sẻ và mẫu có `captured_at_utc` đủ mới. Khi tắt chia sẻ, backend phải xóa dòng trong `group_locations` cùng giao dịch; không hiển thị cache như trực tiếp.
- **Ngày giờ:** Mọi cột `*_utc` lưu **UTC**; hiển thị theo `tour_departures.timezone_name`. MySQL `DATETIME` không tự chuyển múi giờ; PHP phải chuyển đổi rõ ràng trước khi ghi/đọc.
- **Nhắc lịch:** Thiên lưu cấu hình/lịch thông báo cục bộ trong **SQLite** của Flutter; không có bảng MySQL nhắc riêng. Thông báo do WebSocket không bảo đảm nhận khi app đóng/buộc dừng.
- **Xác thực:** PHP dùng `password_hash()`/`password_verify()` cho `password_hash`. Chỉ lưu SHA-256 (hoặc cơ chế token băm đã được nhóm chốt) của Bearer token ngẫu nhiên trong `user_tokens`; phải kiểm tra hết hạn/thu hồi trên REST và WebSocket. Không để bí mật trong Flutter.

## 5. Tích hợp với backend Thiên hiện tại: bắt buộc đối chiếu

Dựa trên báo cáo có sẵn, repository đã có:

- `backend/database/migrations/000_reference_shared_tables.sql`
- `backend/database/migrations/001_thien_chat_and_notifications.sql`

Chúng có thể **tạo các bảng trùng**: `users`, `user_tokens`, `tour_groups`, `group_members`, `group_messages`, `group_announcements`, `announcement_reads`.

**Không chạy** file SQL mới trên cùng database đã chạy hai migration trên. Trước khi tích hợp, mở các file hiện có và so khớp từng trường/kiểu/khóa/chỉ mục với schema dùng chung này. Sau khi thống nhất, chọn một trong hai cách:

- **DB mới dùng chung (khuyên dùng khi chưa có dữ liệu thật):** áp dụng schema trong tệp này, cập nhật PHP/backend Thiên theo cấu trúc chung, loại bỏ việc chạy lại những migration tham chiếu cũ trong setup mới; không xóa file đang có nếu chưa được nhóm duyệt.
- **DB đã có dữ liệu:** tạo migration `ALTER TABLE` **không phá dữ liệu** dựa trên trạng thái thực và kế hoạch chuyển đổi; không chạy bản fresh-install này.

Các API/controllers hiện tại có thể dựa vào tên như `client_msg_id`, `group_id`, `status` và JSON cụ thể. Phải xác minh mã PHP thật trước khi đổi tên cột hoặc chạy migration. Việc đổi bảng/ID cần được Tâm, Thuận, Việt, Thiên, Thiện đồng thuận.

## 6. Đặt trong repository

Chép thư mục **`backend/database/schema`** vào **`<ROOT_DU_AN>/backend/database/schema/`**. Có thể lưu README này tại `backend/database/SCHEMA_README.md` để tất cả thành viên đọc. Chỉ đưa vào Git các file `.sql` schema và tài liệu hướng dẫn cần thiết sau khi được nhóm duyệt. Không commit dữ liệu Laragon (`data/`), dump dữ liệu thật, file cấu hình có mật khẩu, token, cache hoặc công cụ skill.

**Đây là tệp schema, không phải kết quả đã cập nhật trực tiếp thư mục trên Windows của bạn.**
