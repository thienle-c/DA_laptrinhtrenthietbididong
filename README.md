# Ứng dụng quản lý và hỗ trợ đoàn du lịch

Đồ án môn **CMP177 – Lập trình trên thiết bị di động**, HUTECH. Ứng dụng hỗ trợ khách đặt tour, tham gia đoàn, theo dõi lịch trình, điểm danh, trao đổi thông tin và chia sẻ vị trí.

## Phân công

| Thành viên | Chức năng |
| --- | --- |
| Thuận | Quản lý đoàn, điểm danh QR và kiểm tra GPS |
| Việt | Lịch trình, SQLite offline, giao diện chung |
| Tâm | Đăng ký/đăng nhập, tài khoản, đặt/hủy tour |
| Thiên | Chat đoàn, thông báo, nhắc khởi hành |
| Thiện | Bản đồ và chia sẻ vị trí |

## Công nghệ và yêu cầu môi trường

| Thành phần | Vai trò và yêu cầu |
| --- | --- |
| Flutter/Dart | Giao diện và ứng dụng Android. `pubspec.yaml` yêu cầu Dart `^3.14.0`, lockfile yêu cầu Flutter `>=3.47.0`. Ví dụ SDK thỏa cả hai là Flutter 3.50.0 với Dart 3.14.0. |
| Android Studio | Cài SDK, Platform-Tools và Emulator. Dùng JDK 17. Với Flutter 3.50.0, cấu hình hiện dùng minSdk 24 và compileSdk 36. Có thể dùng Android thật với USB debugging. |
| PHP REST API | PHP CLI 8.1 trở lên, bật `PDO`, `pdo_mysql`, `ctype`. Bật `mbstring` để xử lý độ dài văn bản đa byte. |
| MySQL | Dữ liệu dùng chung. Schema ghi MySQL 8.0 trở lên. Dùng Laragon để quản lý MySQL trên Windows. |
| SQLite | Dữ liệu cục bộ trên thiết bị, hiện dùng cho nhắc khởi hành và nằm trong phạm vi triển khai lịch trình offline. |
| WebSocket | Tiến trình PHP riêng cho tin chat và báo có thông báo đoàn mới. Lockfile dùng `web_socket_channel 3.0.3`. |

Dự án không dùng Firebase. Phiên bản kiểm tra trên máy tích hợp gồm PHP 8.1.10, MySQL 8.0.30 và Pixel 6 Emulator API 36. Thư viện nhắc cục bộ khóa ở `flutter_local_notifications 18.0.1`, SQLite ở `sqflite 2.4.6`.

### Đối chiếu CMP177

Workspace ngày 16/12/2026 chưa có giáo trình, slide hoặc bài thực hành của lớp để đối chiếu từng kỹ thuật. Bảng này ghi nhận phạm vi nhóm thống nhất và vai trò thực tế của thư viện.

| Công nghệ | Mục đích | Bằng chứng giáo trình | Kết luận |
| --- | --- | --- | --- |
| Android Studio, Flutter/Dart, PHP REST, MySQL, SQLite, WebSocket | Môi trường và kiến trúc | Chờ tài liệu lớp | Nhóm thống nhất |
| HTTP, JSON, ChangeNotifier, web_socket_channel | Trao đổi dữ liệu, trạng thái và realtime | Chờ đối chiếu | Bổ trợ |
| sqflite, path, intl | Dữ liệu cục bộ, đường dẫn, định dạng ngày giờ | Chờ đối chiếu | Bổ trợ |
| flutter_local_notifications, timezone | Thông báo và lịch nhắc cục bộ | Chờ đối chiếu | Bổ trợ |
| material_ui, cupertino_icons | Thành phần giao diện và bộ biểu tượng khai báo | Chờ đối chiếu | Bổ trợ |
| crypto, Android Keystore, Kotlin MethodChannel, elapsedRealtime và boot_count | Dấu xác minh, bảo vệ quyền và phát hiện lệch giờ | Chưa xác minh | Kỹ thuật bảo mật Android |
| flutter_test, flutter_lints, sqflite_common_ffi | Kiểm thử, phân tích mã và SQLite trên máy phát triển | Chờ đối chiếu | Công cụ phát triển |

Máy tích hợp đã áp dụng 003 trên `cmp177_tour_manager`. QA `cmp177_ws_test_2f389daf` đã có 003. Xem [ghi nhận và quy trình migration](backend/database/SCHEMA_README.md).

## Cấu trúc repository

| Đường dẫn | Nội dung |
| --- | --- |
| `lib/` | Entrypoint và mã Flutter |
| `lib/features/thien/` | Chat, thông báo, nhắc lịch, SQLite và client REST/WebSocket |
| `lib/features/viet/` | Lịch trình REST và bản tải ngoại tuyến SQLite |
| `lib/Views/` | Các màn hình mẫu hiện có |
| `backend/api/` | Document root và endpoint REST |
| `backend/core/` | PDO, xác thực Bearer, phân quyền đoàn, lưu chat |
| `backend/websocket/` | Tiến trình và giao thức WebSocket |
| `backend/database/` | Schema, migration và seed |
| `test/`, `backend/tests/` | Kiểm thử Flutter, PHP, REST và WebSocket |

## Cài đặt

```powershell
git clone https://github.com/thienle-c/DA_laptrinhtrenthietbididong.git
cd DA_laptrinhtrenthietbididong
flutter pub get
flutter doctor -v
flutter devices
```

### MySQL

1. Bật MySQL từ Laragon và kiểm tra `127.0.0.1:3306`. Dùng terminal Laragon hoặc đường dẫn đầy đủ tới `php.exe` và `mysql.exe` nếu chưa có trong PATH.
2. Với database **mới và trống**, dùng [schema 16 bảng, 24 khóa ngoại](backend/database/schema/00_cmp177_full_schema.sql). Tệp tự tạo và chọn `cmp177_tour_manager`. Bỏ qua migration 002 và 003 khi cài từ schema này. Các tệp 000 và 001 nằm trong [legacy/reference](backend/database/legacy/reference/) để tra cứu.
3. Với database dùng chung hiện hữu, xác nhận quyền nâng cấp, sao lưu ngoài Git và thử khôi phục trên bản sao. Chạy [002](backend/database/migrations/002_announcement_ws_outbox.sql) nếu thiếu outbox, rồi chạy [003](backend/database/migrations/003_announcement_category.sql) một lần nếu thiếu cột category. Đối với cấu trúc khác, đối chiếu riêng trước khi nâng cấp. [Quy trình database](backend/database/SCHEMA_README.md)
4. Sao chép `backend/config/config.example.php` thành `backend/config/config.php` và đặt thông tin MySQL. REST và WebSocket cần dùng cùng database. Khi dùng cấu hình mẫu trực tiếp, có thể đặt `CMP177_DB_HOST`, `CMP177_DB_PORT`, `CMP177_DB_NAME`, `CMP177_DB_USER` và `CMP177_DB_PASS`.

```powershell
# Chỉ dùng trên database mới
mysql -h 127.0.0.1 -P 3306 -u root -p -e "SOURCE backend/database/schema/00_cmp177_full_schema.sql"
```

Có thể chạy schema bằng HeidiSQL. Trong SQL console của database đích, kiểm tra số bảng, khóa ngoại và cột phân loại.

```sql
SELECT VERSION(), DATABASE();
SHOW TABLES;
SELECT COUNT(*) FROM information_schema.TABLES
WHERE TABLE_SCHEMA = DATABASE() AND TABLE_TYPE = 'BASE TABLE';
SELECT COUNT(*) FROM information_schema.REFERENTIAL_CONSTRAINTS
WHERE CONSTRAINT_SCHEMA = DATABASE();
SHOW COLUMNS FROM group_announcements LIKE 'category';
```

Để chạy QA, sao chép schema ra ngoài repo và thay tên database ở cả `CREATE DATABASE` và `USE` bằng một tên mới dạng `cmp177_ws_test_<8 ký tự hex>`. Cấu hình REST và WebSocket cùng trỏ tới database QA đó. Seed chỉ chạy trên database QA cục bộ có đủ bảng và còn trống. PDO dùng UTC, API trả timestamp có hậu tố `Z` và Flutter hiển thị theo giờ thiết bị.

### Khởi động REST và WebSocket

Trong terminal tại thư mục gốc, chạy PHP REST trên cổng 8080. Nếu chọn Apache Laragon cổng 800, cấu hình document root hoặc alias vào `backend/api/` và nhập URL đó trong app. Mỗi môi trường chỉ cần một phương án phục vụ REST.

```powershell
php -S 0.0.0.0:8080 -t backend/api
```

Chạy WebSocket ở terminal riêng, mặc định cổng 8081. Mỗi database dùng một worker với PHP CLI và MySQL đã có outbox. Thông báo có bốn loại `general`, `schedule_change`, `departure`, `urgent`.

```powershell
php backend/websocket/server.php
```

Worker hỗ trợ text UTF-8, JSON và ghép frame text theo [RFC 6455](https://www.rfc-editor.org/rfc/rfc6455.html). Mặc định 8 KiB header, 16 KiB/frame, 16 KiB/message, 32 KiB bộ đệm đầu vào mỗi client, 64 kết nối, 5 giây handshake, 5 giây xác thực, 90 giây idle và 5 frame/giây với burst 20. Có thể chỉnh trong `ws.limits` của cấu hình PHP. Android native và trình duyệt đều xác thực bằng Bearer token.

REST lưu thông báo và mục hàng đợi trong cùng giao dịch MySQL. Worker đọc mục đã commit và gửi `announcement_new` gồm `group_id` và `announcement: {id}`. Flutter tải nội dung bằng REST và loại trùng theo ID. Mục chưa xử lý tồn tại qua restart. Worker có thể gửi lại cùng ID nếu dừng giữa lúc gửi và xóa mục. Socket không có xác nhận giao tới từng thiết bị, REST đồng bộ lại khi mở app hoặc reconnect.

### Chạy ứng dụng

```powershell
flutter devices
flutter run -d <device-id> -t lib/main.dart
flutter run -d <device-id> -t lib/main_integration.dart
flutter run -d <device-id> -t lib/main_ui_preview.dart
flutter run -d <device-id> -t lib/main_thien_dev.dart
flutter run -d <device-id> -t lib/main_thien_integration.dart
```

- `main.dart` giữ màn hình mặc định của nhóm. `main_integration.dart` là giao diện tích hợp kiểm thử với REST/MySQL/WebSocket thật và năm tab của Việt. Đăng nhập ở đây dùng Bearer token fixture.
- `main_ui_preview.dart` chạy prototype của Việt với dữ liệu và trạng thái ngoại tuyến mô phỏng. Các màn hình tích hợp dùng lại theme và widget trình bày của prototype.
- `main_thien_dev.dart` chạy Mock để thử giao diện và luồng cục bộ.
- `main_thien_integration.dart` chạy chat, thông báo và nhắc khởi hành với backend thật trong giao diện riêng của Thiên. Kiểm thử giao diện chung dùng `main_integration.dart`.

Giao diện tích hợp có lịch trình thật, chat, thông báo và nhắc khởi hành. Chọn đoàn trong Lịch trình hoặc Tin nhắn để đổi phạm vi. Thông báo Android được định tuyến theo đoàn và người nhận đã xác thực. Tâm cung cấp `AuthSessionProvider` và luồng đăng nhập chính thức. Thuận cung cấp `GroupAccessProvider` và luồng quản lý đoàn/QR. Thiện cung cấp luồng bản đồ và chia sẻ vị trí. Những tác vụ này có trạng thái chờ tích hợp trong giao diện chung.

### Lịch trình và bản tải offline

- REST chỉ đọc và yêu cầu Bearer token. `GET /itineraries/index.php` liệt kê đoàn active. Thêm `group_id` để lấy danh sách đã sắp xếp. `GET /itineraries/detail.php?group_id=…&itinerary_item_id=…` lấy chi tiết trong đoàn. Nhắc lịch dùng cùng ID và trạng thái qua `ItinerarySourceProvider`.
- Trong tab Lịch trình, chọn đoàn rồi bấm **Tải lịch trình offline** khi có mạng. **Làm mới** cập nhật bản đã tải và đối chiếu nhắc khởi hành. **Xóa bản tải** chỉ xóa lịch của đoàn đang chọn. Khi mất mạng, app hiển thị thời điểm đồng bộ của bản tải.
- Sau khi đóng app, nhập lại đúng token thử nghiệm đã xác thực và đúng địa chỉ REST. Khi REST không liên lạc được, Android có thể mở chế độ chỉ xem bản tải. Dấu xác minh nằm trong vùng mã hóa bằng Android Keystore và hết hiệu lực theo hạn token hoặc tối đa 8 giờ, tùy mốc đến trước. SQLite lưu lịch theo máy chủ, người dùng và đoàn. Đổi tài khoản dọn bản tải của tài khoản trước. Phản hồi 401 hoặc 403 thu hồi quyền đọc cache tương ứng.
- Quyền bị thu hồi trên máy chủ chỉ có thể xác minh khi có kết nối. Chế độ mở lại offline không tạo phiên cho chat, thông báo đoàn hay REST.

Emulator dùng `http://10.0.2.2:8080` và `ws://10.0.2.2:8081` để truy cập máy chạy backend. Điện thoại thật dùng IP LAN của máy tính, cùng mạng và firewall cho phép hai cổng. Có thể sửa URL ở màn hình truy cập tích hợp hoặc đặt `--dart-define=CMP177_API_BASE_URL=...` và `--dart-define=CMP177_WS_URL=...`. `localhost` trên Android chỉ chính thiết bị.

### Tài khoản kiểm thử

Quyền offline yêu cầu giờ UTC từ API phiên, Android Keystore và mã fixture 64 ký tự hex. SQLite chứa lịch trình dạng rõ trong vùng dữ liệu ứng dụng. Khi đăng xuất, ứng dụng xóa quyền, bản tải và nhắc cũ. Khi hết hạn, khởi động lại thiết bị hoặc lệch hơn 60 giây so với thời gian máy chủ cộng thời gian Android đã chạy, cần xác thực online lại. Đổi múi giờ chỉ thay cách hiển thị. Khi app đang chạy, kiểm tra đồng hồ mỗi hai giây. Thay đổi giờ rồi hoàn tác giữa hai lần kiểm tra có thể không được ghi nhận. Hạn quyền vẫn dựa trên thời gian đã trôi qua.

Trong bản debug tích hợp, chọn **Tin nhắn → Nhắc lịch → Công cụ kiểm thử thông báo → Thử thông báo chat**. Nhập ba số cách nhau bằng khoảng trắng theo thứ tự mã đoàn, mã tin nhắn và mã người nhận. Chạm thông báo Android để kiểm tra tài khoản và đoàn rồi mở hộp thoại đúng ID qua GET `/chat/messages.php?group_id=…&message_id=…`, kể cả tin ngoài trang hiện tại. Đây là công cụ tạo thông báo cục bộ. WebSocket cần kết nối đang hoạt động, ứng dụng tải bù qua REST khi kết nối lại.

Trên database QA cục bộ trống có tên dạng `cmp177_ws_test_<8 ký tự hex>`, cấu hình biến `CMP177_DB_*` theo [script seed](backend/database/seeds/seed_cmp177.php), dùng `CMP177_DB_PASSWORD` và đặt `CMP177_ALLOW_SEED=YES`. Chạy `php backend/database/seeds/seed_cmp177.php`. Script in vị trí tệp JSON trong thư mục tạm `cmp177_test_tokens`. Nhập Bearer token vào màn hình truy cập tích hợp. Token seed có thời hạn 24 giờ. Dùng `php backend/tests/verify_cmp177_seed.php` với cùng cấu hình ngay sau seed. Database QA đã có hoạt động kiểm thử cần đối chiếu với dữ liệu thực tế của lượt chạy.

| Vai trò | Quyền trong dữ liệu mẫu |
| --- | --- |
| `leader` | Trưởng đoàn A, có quyền đăng thông báo |
| `guide` | Hướng dẫn viên đoàn A, có quyền đăng thông báo |
| `member` | Thành viên đoàn A, đọc thông báo và chat |
| `outsider` | Thuộc đoàn B, bị từ chối khi truy cập đoàn A |
| `bookedonly` | Đã đặt tour, chưa vào đoàn nên không có quyền chat/thông báo đoàn |

## Kiểm thử

```powershell
dart format --output=none --set-exit-if-changed lib/features/thien test/thien
flutter analyze
flutter test
flutter build apk --debug -t lib/main_integration.dart
flutter build apk --debug
flutter build apk --debug -t lib/main_thien_integration.dart
Get-ChildItem backend -Recurse -Filter *.php | Where-Object Name -ne 'config.php' |
  ForEach-Object { php -l $_.FullName; if ($LASTEXITCODE -ne 0) { throw "PHP lint failed" } }
php backend/tests/websocket_protocol_test.php
```

- **REST và WebSocket.** Chạy cả hai tiến trình trên cổng mặc định với fixture thử nghiệm riêng. Đặt `CMP177_QA_FIXTURE=YES`, chạy `dart backend/tests/websocket_integration.dart <đường-dẫn-json-fixture>`. Bài thử ghi chat, tạo thông báo và đánh dấu đã đọc trong database đích. Kiểm tra cả quyền từ API và hành vi UI khi mất mạng, restart worker và kết nối lại.
- **SQLite.** Chạy `flutter test test/thien/departure_reminder_test.dart`. Trên Android, thử đặt nhắc và xác nhận dữ liệu còn sau khi mở lại hoặc ngắt mạng.
- **Android.** Cấp quyền thông báo. Tại tab Nhắc lịch, tạo thông báo thử rồi chạm thông báo trong notification shade khi app đang mở, sau khi bấm Home và sau khi đóng qua Recents. Kiểm tra màn hình đích, đoàn, mốc lịch, chi tiết thông báo, quyền tài khoản và trạng thái đã đọc. Đối chiếu log `CMP177-NOTIF` và thời điểm thao tác.
- **Hẹn thử +15 giây.** Ghi thời điểm đặt, giờ hẹn, lúc thông báo thực sự xuất hiện và đích sau khi chạm. Android có thể giao trễ với `inexactAllowWhileIdle`. Phân biệt Recents với force-stop. Widget test chỉ xác minh luồng Flutter.

## Bảo mật và phối hợp Git

- Flutter truy cập dữ liệu qua PHP. MySQL chỉ nhận kết nối từ backend hoặc công cụ quản trị được phép.
- HTTP/WS chỉ dùng cho môi trường phát triển đáng tin cậy. Triển khai qua mạng không đáng tin cậy cần HTTPS/WSS. WebSocket chỉ gửi đến kết nối đang mở. Android có thể trì hoãn hoặc ngăn nhắc lịch sau force-stop.
- Luồng gửi chat chính của Flutter dùng WebSocket (lưu MySQL trước khi broadcast). Endpoint `POST /chat/messages.php` chỉ là đường dự phòng lưu MySQL và không broadcast realtime ngay sang các kết nối WebSocket đang mở.
- Pull cập nhật trước khi sửa. Giữ thay đổi trong phân hệ phụ trách và thống nhất thay đổi schema/API với cả nhóm.
- Rà `git status` và diff trước khi commit. Giữ `.env`, `config.php`, token, log, APK, cache và skill global bên ngoài Git.
