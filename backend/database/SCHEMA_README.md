# Cơ sở dữ liệu dùng chung CMP177

Ngày 16/12/2026, máy phát triển đã áp dụng 003 cho `cmp177_tour_manager` sau khi sao lưu bằng mysqldump. Outbox 002 đã có. Cả 5 thông báo cũ nhận `general`. Hash dữ liệu các cột cũ của 16 bảng và 24 ràng buộc khóa ngoại khớp trước và sau. Database QA `cmp177_ws_test_2f389daf` đã có cả 002 và 003. Mỗi máy của thành viên cần kiểm tra schema riêng trước khi chạy migration.

Schema dùng chung gồm **16 bảng và 24 ràng buộc khóa ngoại** trên MySQL 8.0. Backend PHP dùng MySQL cho dữ liệu dùng chung. Flutter dùng SQLite cho nhắc khởi hành cục bộ.

| Phụ trách | Bảng |
| --- | --- |
| Tâm | `users`, `user_tokens`, `tours`, `tour_departures`, `tour_bookings` |
| Thuận | `tour_groups`, `group_members`, `checkin_sessions`, `checkin_records` |
| Việt | `itinerary_items` |
| Thiên | `group_messages`, `group_announcements`, `announcement_reads` |
| Thiện | `location_shares`, `group_locations` |
| Hệ thống | `announcement_ws_outbox` |

## Cài mới

Chạy [schema đầy đủ](schema/00_cmp177_full_schema.sql) trên MySQL mới hoặc database trống. File tự tạo và chọn `cmp177_tour_manager`. Schema đã bao gồm outbox và category. Bỏ qua migration 002 và 003.

Để tạo fixture cô lập, sao chép SQL ra thư mục tạm, đổi đúng tên đích trong cả `CREATE DATABASE` và `USE` thành `cmp177_ws_test_<8 ký tự hex>`. Xác minh tên chưa tồn tại, rồi chạy bản sao. Cấu hình REST, WebSocket và seed trỏ cùng database đó. Hướng dẫn [cấu hình và seed](../../README.md#mysql).

## Nâng cấp schema dùng chung hiện hữu

1. Xác nhận database, phiên bản, kiểu bảng, số bản ghi và cấu trúc thực tế. Tạm ngừng ghi và dừng worker khi cần đối chiếu outbox. Sao lưu schema và dữ liệu bên ngoài repository, kiểm tra mã thoát và thử khôi phục vào database cô lập. Với InnoDB dùng `mysqldump --single-transaction` và tránh chạy DDL khi dump đang chạy. [Tài liệu MySQL](https://dev.mysql.com/doc/refman/8.0/en/mysqldump.html#option_mysqldump_single-transaction)
2. Nếu `announcement_ws_outbox` chưa có, chạy [002](migrations/002_announcement_ws_outbox.sql). Nếu bảng đã có, kiểm tra khóa chính `announcement_id` và FK tới `group_announcements.id` với `ON DELETE CASCADE`.
3. Nếu `group_announcements.category` chưa có, chạy [003](migrations/003_announcement_category.sql) một lần. Dữ liệu cũ nhận `general`. Nếu cột đã đúng, bỏ qua. Với cấu trúc khác, xác định phương án chuyển đổi riêng trước khi triển khai.
4. Đối chiếu dữ liệu và khóa ngoại, rồi triển khai REST và WebSocket cùng phiên bản. Database dùng chung cần được chủ sở hữu phê duyệt trước khi nâng cấp.

Ví dụ sao lưu bằng PowerShell sau khi xác nhận tên database đích. MySQL sẽ hỏi mật khẩu.

```powershell
$dbTarget = 'cmp177_tour_manager'
$backup = Join-Path $env:TEMP ("{0}-before-003-{1}.sql" -f $dbTarget, (Get-Date -Format yyyyMMdd-HHmmss))
mysqldump -h 127.0.0.1 -P 3306 -u root -p --single-transaction --no-tablespaces --skip-add-drop-table --set-gtid-purged=OFF "--result-file=$backup" $dbTarget
if ($LASTEXITCODE -ne 0) { throw 'Backup MySQL failed' }
Get-Item -LiteralPath $backup
Get-FileHash -LiteralPath $backup -Algorithm SHA256
```

```sql
SELECT DATABASE(), VERSION(), @@session.time_zone;
SHOW TABLES LIKE 'announcement_ws_outbox';
SHOW COLUMNS FROM group_announcements LIKE 'category';
SELECT COUNT(*) FROM information_schema.TABLES
WHERE TABLE_SCHEMA = DATABASE() AND TABLE_TYPE = 'BASE TABLE';
SELECT COUNT(*) FROM information_schema.REFERENTIAL_CONSTRAINTS
WHERE CONSTRAINT_SCHEMA = DATABASE();
```

Chỉ chạy `SHOW CREATE TABLE` với bảng đã xác nhận tồn tại. Hai SQL trong [legacy/reference](legacy/reference/) ghi lại schema thử nghiệm cũ của Thiên, chỉ dùng để tra cứu. Database xuất phát từ bộ SQL đó cần kế hoạch chuyển đổi riêng. Xem [lịch sử khác biệt](SCHEMA_INTEGRATION_REPORT.md).

## Thông báo, ngày giờ và quan hệ

- `category` là ENUM `general`, `schedule_change`, `departure`, `urgent` với mặc định `general`. REST nhận `related_itinerary_item_id` hoặc alias `related_itinerary_id`; trường JSON trả về vẫn dùng `related_itinerary_id`. Mốc được liên kết phải thuộc chính đoàn đăng thông báo.
- PDO đặt múi giờ **phiên** là `+00:00`. Cột `*_utc` chứa UTC, các timestamp của API dùng hậu tố `Z`. Flutter chuyển sang giờ thiết bị để hiển thị. Giữ nguyên giá trị lịch sử khi múi giờ nguồn chưa được xác định.
- Outbox có một hàng tối đa cho mỗi thông báo. REST tạo thông báo và outbox trong cùng giao dịch. Worker chỉ gửi tín hiệu realtime để app tải nội dung và quyền truy cập qua REST.

```mermaid
erDiagram
    users ||--o{ user_tokens : owns
    tours ||--o{ tour_departures : schedules
    users ||--o{ tour_bookings : makes
    tour_departures ||--o{ tour_bookings : receives
    tour_departures ||--o{ tour_groups : contains
    tour_groups ||--o{ group_members : includes
    users ||--o{ group_members : joins
    tour_bookings o|--o{ group_members : links
    tour_groups ||--o{ itinerary_items : follows
    tour_groups ||--o{ group_messages : contains
    users ||--o{ group_messages : sends
    tour_groups ||--o{ group_announcements : contains
    users ||--o{ group_announcements : publishes
    itinerary_items o|--o{ group_announcements : concerns
    group_announcements ||--o| announcement_ws_outbox : enqueues
    group_announcements ||--o{ announcement_reads : tracks
    users ||--o{ announcement_reads : marks
    tour_groups ||--o{ checkin_sessions : holds
    itinerary_items o|--o{ checkin_sessions : concerns
    users ||--o{ checkin_sessions : creates
    checkin_sessions ||--o{ checkin_records : records
    users ||--o{ checkin_records : checks_in
    group_members ||--o| location_shares : controls
    location_shares ||--o| group_locations : permits
```

## Quy tắc nghiệp vụ cần nhóm chốt

- Booking xác nhận và xếp đoàn là hai bước. Nếu liên kết `group_members.booking_id`, backend quản lý đoàn phải kiểm tra cùng tài khoản và đợt khởi hành.
- Xác nhận chính sách vai trò và điều kiện xếp đoàn, ngưỡng QR/GPS, cách lưu lần điểm danh bị từ chối, thời hạn mẫu vị trí và quy tắc dừng chia sẻ.
- Thiên hiện dùng `leader` và `guide` để đăng thông báo, quyền đọc dựa trên thành viên active và phiên hợp lệ.
