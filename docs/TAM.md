# Tài khoản và đặt tour của Tâm

Mở dự án trong Android Studio, chọn **Tam - Tai khoan va Tour** và chạy trên Android Emulator. Điểm vào là `lib/main_tam.dart`. Màn hình mặc định và màn hình tích hợp của nhóm vẫn giữ nguyên.

## Chạy nhanh trên máy đã chuẩn bị demo

Nếu có tệp `qa-artifacts\Tam\Start-TamDemo.cmd`, nhấp đúp để mở máy chủ riêng trên máy tính. Chờ dòng **San sang**, giữ cửa sổ này mở rồi chạy cấu hình Android Studio bên trên. Chọn **Đăng ký** để tạo tài khoản thử. Nhấn Enter trong cửa sổ máy chủ khi dùng xong.

Bản demo dùng cổng 8080 cho PHP và 33481 cho MySQL trên localhost. Công cụ và dữ liệu thử nằm trong thư mục tạm của Windows, có thể mất khi dọn ổ đĩa. Chỉ nhập dữ liệu thử. Nếu đã dọn thư mục tạm hoặc chuyển máy, dùng cách cài đặt bên dưới.

## Chạy máy chủ

Dùng PHP 8.1 trở lên với `pdo_mysql`, MySQL 8 và cấu hình `CMP177_DB_*` của nhóm. Nếu đã có `backend/config/config.php` thì kiểm tra cấu hình trong tệp này trước, vì backend ưu tiên tệp đó.

Dùng một database cá nhân đã có năm bảng `users`, `user_tokens`, `tours`, `tour_departures`, `tour_bookings`. Không cần migration mới. Muốn thử riêng từ đầu, tạo một database **trống** trong MySQL cục bộ bằng `CREATE DATABASE cmp177_tam_test_a1b2c3d4 CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci`. Chọn tên khác có hậu tố 8 ký tự hex nếu tên này đã tồn tại.

Trong PowerShell tại thư mục dự án, thay thông tin kết nối theo máy. Với database trống vừa tạo, chạy `fixture.php` một lần để lấy đúng năm bảng từ schema chung và thêm tour mẫu Đà Lạt, Nha Trang, Hội An. Script từ chối database có bảng hoặc tên ngoài mẫu kiểm thử.

```powershell
$env:CMP177_DB_HOST = '127.0.0.1'
$env:CMP177_DB_PORT = '3306'
$env:CMP177_DB_NAME = 'cmp177_tam_test_a1b2c3d4'
$env:CMP177_DB_USER = Read-Host 'Tên người dùng MySQL'
$env:CMP177_DB_PASS = [Net.NetworkCredential]::new('', (Read-Host 'Mật khẩu MySQL' -AsSecureString)).Password
php backend/tests/tam/fixture.php
php -S 127.0.0.1:8080 -t backend/api
```

Giữ cửa sổ PHP mở. Ở cửa sổ thứ hai, chạy bằng Android Studio hoặc dùng lệnh sau.

```powershell
flutter pub get
flutter run -t lib/main_tam.dart
```

Địa chỉ mặc định là `http://10.0.2.2:8080` cho máy ảo Android chạy bản debug. Với máy thật dùng cáp USB, chạy `adb reverse tcp:8080 tcp:8080` và `flutter run -t lib/main_tam.dart --dart-define=CMP177_API_BASE_URL=http://127.0.0.1:8080`. Khi dùng máy chủ từ xa, truyền địa chỉ HTTPS trỏ đến thư mục API, không thêm `/tam`.

## Thử các chức năng

1. Chọn **Đăng ký**, nhập họ tên, email, mật khẩu từ 8 ký tự và xác nhận lại. Điện thoại là tùy chọn. Đăng ký thành công sẽ đăng nhập ngay.
2. Mở **Tài khoản** để sửa họ tên, email, số điện thoại hoặc đổi mật khẩu. Hai thao tác đều yêu cầu mật khẩu hiện tại. Đổi mật khẩu sẽ đăng xuất trên mọi thiết bị. Phiên có hạn 24 giờ và ứng dụng chỉ giữ token trong bộ nhớ.
3. Trong **Khám phá**, nhập tên hoặc điểm đến như `Da Lat` và chọn mức giá tối đa mỗi khách. Kết quả cập nhật khi ngừng gõ. Nhấn kính lúp để tìm ngay.
4. Mở một tour, chọn giờ khởi hành theo giờ Việt Nam, số khách và xác nhận tổng tiền. Đơn mới ở trạng thái **Chờ xác nhận**. Giá và số chỗ được kiểm tra lại ở máy chủ. Mỗi tài khoản có thể có một đơn đang chờ hoặc đã xác nhận cho mỗi lịch. Cả hai trạng thái đều giữ chỗ.
5. Trong **Tour đã đặt**, chọn **Hủy đặt tour** rồi xác nhận. Đơn đã hủy vẫn hiện trong lịch sử và trả lại chỗ. Chỉ chủ đơn có thể hủy trước giờ khởi hành. Đặt hoặc hủy không thay đổi thành viên đoàn.

## API và kiểm thử

Tất cả đường dẫn dưới đây thuộc `backend/api/tam/`. Trừ đăng ký và đăng nhập, yêu cầu cần `Authorization: Bearer <token>`. Các lệnh ghi gửi đối tượng JSON.

| Đường dẫn | Phương thức | Dữ liệu chính |
| --- | --- | --- |
| `register.php` | POST | full_name, email, phone (tùy chọn), password |
| `login.php` | POST | email, password |
| `logout.php` | POST | `{}` |
| `profile.php` | GET, PUT | PUT gửi full_name, email, phone, current_password |
| `password.php` | PUT | current_password, new_password |
| `tours.php` | GET | q, max_price (tùy chọn) |
| `bookings.php` | GET, POST | POST gửi departure_id, guest_count, price_vnd, starts_at_utc từ lịch đã chọn |
| `cancel.php` | POST | booking_id |

Dùng `flutter test --no-pub test/tam` cho kiểm thử Flutter. Dùng `php backend/tests/tam/integration.php` với **một database QA mới và trống khác** theo quy tắc trên. Bài kiểm thử tự chạy fixture, khởi động máy chủ HTTP cục bộ, tạo dữ liệu kiểm thử và dừng máy chủ sau khi chạy. Không dùng database đang chạy demo hoặc database nhóm.
