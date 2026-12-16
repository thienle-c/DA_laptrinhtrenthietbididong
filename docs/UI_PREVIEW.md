# CMP177 — giao diện Flutter độc lập

## Phân tích repository và phạm vi thay đổi

`lib/main.dart` hiện chạy màn hình mẫu qua `material_ui`. Ba tệp `lib/Views/home_view.dart`, `contact_view.dart`, `message_view.dart` trống. Phân hệ `lib/features/thien/` đã có models, controllers, repositories REST, WebSocket, SQLite, thông báo cục bộ và ba nhóm màn hình chat/thông báo/nhắc lịch; có hai entrypoint `main_thien_dev.dart` và `main_thien_integration.dart`.

Các tệp có nguy cơ xung đột là `main.dart`, `pubspec.yaml`, `lib/features/thien/**`, các test hiện hữu và backend. Bản giao diện này chỉ **thêm tệp**, không sửa, xóa hoặc di chuyển các phần trên. Không cần thêm package. Không tạo project mới. Không sử dụng các service nghiệp vụ hoặc dependency nền tảng từ phân hệ Thiên.

Màu primary `#0F4C81` đồng bộ `ThienTheme`; Material 3, theme sáng/tối, card bo góc, form, badge, dialog, snackbar và spacing 4/8/12/16/24/32. Nội dung dùng ListView/SafeArea, giới hạn chiều rộng 760 logical pixels trên màn hình rộng, shortcut tự đổi số cột. Chat dùng Expanded/ListView và vùng soạn tin tự co khi bàn phím xuất hiện. Cần chạy kiểm thử Android để xác minh overflow thực tế.

## Cấu trúc và danh sách tệp được tạo

```text
lib/
  main_ui_preview.dart
  ui_preview/
    preview_app.dart
    data/
      mock_data.dart
      preview_repository.dart
      preview_store.dart
    models/
      preview_models.dart
    theme/
      preview_theme.dart
    widgets/
      preview_widgets.dart
    screens/
      account_screens.dart
      home_screen.dart
      tour_screens.dart
      group_screens.dart
      attendance_screens.dart
      itinerary_screens.dart
      message_screens.dart
      map_screens.dart
test/
  ui_preview/
    preview_store_test.dart
    preview_navigation_test.dart
docs/
  UI_PREVIEW.md
```

Danh sách sửa tệp hiện hữu: **không có**. Mã nguồn đầy đủ nằm trong các tệp Dart trên. `map_screens.dart` thuộc khu preview dùng chung; không tạo hoặc đổi tên thư mục phân hệ Thiện/Thiên nên chưa cần quyết định tên thư mục nghiệp vụ của nhóm.

## Chạy trên Samsung Galaxy S24 FE

1. Dùng Flutter SDK đáp ứng ràng buộc Dart `^3.14.0` trong `pubspec.yaml` và ràng buộc trong lockfile hiện hữu. Không tự hạ phiên bản hoặc thay lockfile để chạy preview. Trong Android Studio, cấu hình đường dẫn Flutter SDK và cài Android SDK/JDK phù hợp dự án.
2. Trên điện thoại bật Developer options và USB debugging. Cắm USB, chấp nhận khóa RSA, chọn thiết bị trong Android Studio. Nếu chưa hiện thiết bị, kiểm tra Platform-Tools và driver USB Samsung trên máy tính.
3. Tại thư mục gốc dự án:

```powershell
flutter doctor -v
flutter pub get
flutter devices
flutter run -d <device-id> -t lib/main_ui_preview.dart
```

Android Studio: tạo cấu hình Flutter, Dart entrypoint là `lib/main_ui_preview.dart`, working directory là repository hiện tại. Nếu cần APK riêng:

```powershell
flutter build apk --debug -t lib/main_ui_preview.dart
```

Preview không cần PHP/MySQL/WebSocket, API key bản đồ, camera, quyền vị trí hoặc quyền thông báo. Cấu hình Android hiện hữu được giữ nguyên. Bản build preview có thể chứa dependency đã có trong pubspec nhưng mã preview không gọi chúng.

Tại Splash chọn **Bắt đầu hành trình**. Form đã điền thông tin mẫu, chọn vai trò Thành viên/Trưởng đoàn rồi **Đăng nhập mô phỏng**. Đổi vai trò và theme ở tab Tài khoản. Thông tin tài khoản mẫu chỉ dùng `example.test`; không nhập mật khẩu thật. Mọi thay đổi chỉ nằm trong bộ nhớ, mất khi đóng app/đăng xuất.

## Danh mục màn hình và đường đi kiểm tra

Tất cả các mục dưới đây **đã có mã nguồn**. Các luồng trong bộ test preview đã được xác minh bằng Flutter widget/unit test; chưa đi qua toàn bộ bảng trên Android thật. Những mục như form chat, tìm kiếm, bộ lọc ngày và các trạng thái lỗi được gộp trong màn hình phù hợp; không tạo route thừa chỉ để tách trạng thái.

| Mục | Điểm mở / thao tác | Kết quả UI cần xác minh |
| --- | --- | --- |
| A1 Splash | Chạy entrypoint | Branding, nhãn Mock, nút Bắt đầu |
| A2 Đăng nhập | Splash → Bắt đầu | Email sai/mật khẩu dưới 6 ký tự có lỗi; chọn vai trò mẫu |
| A3 Đăng ký | Đăng nhập → Đăng ký | Validate tên/email/mật khẩu và xác nhận; snackbar, về đăng nhập |
| A4 Trang chủ | Đăng nhập mô phỏng | Chuyến đi, shortcut, tour mẫu, badge thông báo |
| A5 Danh sách tour | Trang chủ → Khám phá tour | Ba tour có tên, giá, số ngày, điểm đến |
| A6 Tìm tour | Nhập ô tìm kiếm | Lọc tên/điểm đến; từ khóa không khớp hiện empty state |
| A7 Bộ lọc | Biểu tượng tune / chip | Điểm đến, ngân sách; áp dụng giữ từ khóa; xóa bộ lọc |
| A8 Chi tiết tour | Chạm tour | Mô tả, gói tour, lịch khởi hành |
| A9 Yêu cầu đặt | Chi tiết → Chọn lịch | Chọn ngày/số khách, tạm tính, thêm lượt đặt chờ xác nhận |
| A10 Tour đã đặt | Trang chủ/Tài khoản → Tour đã đặt | Danh sách và trạng thái mẫu |
| A11 Chi tiết lượt đặt | Chạm lượt đặt | Mã mẫu, ngày, số người, tổng tiền, trạng thái |
| A12 Xác nhận hủy | Chi tiết lượt đặt → Hủy | Quay lại giữ dữ liệu; Xác nhận đổi sang Đã hủy |
| A13 Hồ sơ | Tab Tài khoản | Avatar, tên/email mẫu, vai trò, theme, đăng xuất có xác nhận |
| A14 Sửa hồ sơ | Tài khoản → Chỉnh sửa | Validate rồi lưu tên/email trong phiên |
| B1 Danh sách đoàn | Tab Đoàn của tôi | Danh sách thành viên độc lập danh sách đặt tour |
| B2 Chi tiết đoàn | Chạm đoàn | Mở thành viên/lịch trình/điểm danh/bản đồ/chat |
| B3 Thành viên | Chi tiết đoàn → Thành viên | Tên, avatar, phân biệt trưởng đoàn |
| B4 Quản lý đoàn | Vai trò trưởng đoàn → Chi tiết đoàn | Menu tạo QR, tạo thông báo, lịch sử |
| B5 Tạo phiên QR | Điểm danh/Quản lý → Tạo phiên | Validate tên, chọn bán kính và thời hạn mẫu |
| B6 Hiển thị QR | Tạo phiên → Hiển thị | Biểu tượng QR minh họa, hiệu lực, chuyển hết hạn/tạo lại |
| B7 Quét QR | Điểm danh → Quét QR | Khung camera giả, quét mẫu hoặc QR hết hạn |
| B8 Kiểm tra GPS | Quét mẫu thành công | Quyền điểm danh độc lập chia sẻ, khoảng cách mẫu, chọn kịch bản |
| B9 Kết quả | Kiểm tra → Xem kết quả | Thành công, thất bại, hết hạn, ngoài bán kính; lời hướng dẫn |
| B10 Lịch sử | Điểm danh/Quản lý/Kết quả → Lịch sử | Chỉ các kết quả của đoàn đang mở; empty state khi chưa có |
| C1 Danh sách lịch trình | Tab Lịch trình | Chọn đoàn; Đà Nẵng minh họa chưa công bố lịch |
| C2 Chi tiết lịch trình | Chạm đoàn Đà Lạt | Tên đoàn, trạng thái offline và đồng bộ |
| C3 Theo ngày | Chọn chip Ngày 1/2/3 | Thay đổi hoạt động theo ngày |
| C4 Timeline | Trong chi tiết lịch trình | Giờ, tên, điểm đến, mô tả, badge trạng thái |
| C5 Chi tiết hoạt động | Chạm hoạt động | Toàn bộ mô tả và thông tin chuẩn bị |
| C6 Đã tải offline | Tải lịch trình offline mẫu | Badge đã tải, bản lưu v1, đọc khi mất mạng mẫu |
| C7 Chưa tải | Xóa bản tải mẫu | Không có bản lưu, v0; mất mạng không hiển thị timeline |
| C8 Mất kết nối | Bật Mô phỏng mất kết nối | Banner và hướng dẫn; ngăn tải/đồng bộ khi offline |
| C9 Đồng bộ | Tắt mất kết nối → Đồng bộ | Progress ngắn, cập nhật thời điểm; bản đã tải đổi lên v2 |
| C10 Đồng bộ gần nhất | Sau đồng bộ | Thời gian giờ thiết bị; chưa đồng bộ có nhãn rõ |
| D1 Cuộc trò chuyện | Tab Tin nhắn | Hai đoàn với lịch sử chat độc lập |
| D2 Chat nhóm | Chạm cuộc trò chuyện | Bubble trái/phải, tên, giờ, trạng thái gửi |
| D3 Soạn tin | Nhập nội dung → nút Gửi | Chặn rỗng, thêm tin mẫu, cuộn cuối, không gửi mạng |
| D4 Thông báo | Chuông ở Trang chủ/Tin nhắn | Đã/chưa đọc, lọc chưa đọc, badge tự cập nhật |
| D5 Chi tiết thông báo | Chạm thông báo | Đánh dấu đã đọc, hiển thị toàn văn |
| D6 Tạo thông báo | Vai trò trưởng đoàn → nút + / Quản lý | Validate tiêu đề/nội dung, thêm vào danh sách mẫu |
| D7 Nhắc khởi hành | Trang chủ → Nhắc lịch / Tin nhắn → alarm | Danh sách, bật/tắt nhắc mẫu |
| D8 Tạo/sửa nhắc | Nút + / Chỉnh sửa | Chọn hoạt động, 15/30/45/60/120 phút; lưu UI |
| D9 Trạng thái tin | Gửi / bật Gửi thất bại / Gửi lại | Đang gửi → Đã gửi hoặc Thất bại; gửi lại có phản hồi |
| D10 WebSocket mất kết nối | Chat → chip Mất kết nối | Banner offline, tin mẫu chuyển thất bại |
| E1 Bản đồ đoàn | Trang chủ hoặc Chi tiết đoàn → Bản đồ | Sơ đồ CustomPainter và marker, không tải map dịch vụ |
| E2 Người chia sẻ | Bản đồ → Thành viên đang chia sẻ | Danh sách vị trí giả lập và thời điểm |
| E3 Vị trí trưởng đoàn | Card trưởng đoàn / marker ngôi sao | Chi tiết trưởng đoàn mẫu |
| E4 Vị trí thành viên | Marker / danh sách | Tên, vị trí minh họa, lần cập nhật |
| E5 Bật/tắt chia sẻ | Công tắc trên bản đồ | Cần quyền và GPS mẫu; đồng ý chia sẻ riêng |
| E6 Chưa có quyền | Card Chưa cấp quyền → mở màn hình đồng ý | Công tắc quyền mô phỏng, không hỏi hệ điều hành |
| E7 GPS tắt | Tắt GPS mẫu | Banner GPS tắt, ngừng chia sẻ mẫu |
| E8 Vị trí cũ | Chọn Gia Bảo trong đoàn Đà Lạt | Nhãn 35 phút trước và hướng dẫn liên hệ |
| Chung: giữ tab | Đoàn → chip Trống → đổi tab rồi quay lại | Vẫn giữ trạng thái danh sách |
| Chung: Back | Mở màn hình con → Back | Về đúng màn hình trước, chỉ một bottom bar ở shell |
| Chung: Loading/Trống/Lỗi | Chip ở danh sách tour/đoàn/lịch trình/thông báo | Loading minh họa, empty, retry về dữ liệu |
| Chung: Bàn phím | Đăng nhập, đăng ký, sửa hồ sơ, thông báo, chat | Cuộn được, thấy nút hành động, không overflow |
| Chung: Sáng/tối | Tài khoản → Giao diện tối | Màu theme đổi cho màn hình và màn hình con |
| Chung: Kết thúc phiên | Tài khoản → Đăng xuất → Xác nhận | Về đăng nhập, xóa thay đổi trong bộ nhớ |

## Kiểm thử và trạng thái thực tế

Đã cài Flutter **3.50.3 stable**, Dart **3.14.3** tại `F:\Development\flutter`, thêm `bin` vào PATH của tài khoản Windows và cấu hình Android SDK/JDK có sẵn. Mở terminal/Android Studio mới để nhận PATH. `flutter doctor` xác nhận Android toolchain và giấy phép Android hợp lệ; chưa có thiết bị Android kết nối. Chưa build APK hoặc kiểm thử Samsung thật.

Đã chạy `dart format` trên 18 tệp Dart mới và `flutter pub get`. Analyzer riêng `lib/main_ui_preview.dart lib/ui_preview test/ui_preview`: **No issues found**. Import Material của preview đã theo package `material_ui` có sẵn trong dự án, phù hợp thay đổi của Flutter 3.50. Không thêm package hoặc sửa lockfile. Phân hệ cũ giữ nguyên.

`flutter test test/ui_preview`: **10/10 bài thành công**. Bao gồm không gán thành viên/quyền vị trí khi đặt tour; cách ly chat theo đoàn; reset phiên; chuyển tab/giữ trạng thái/Back; hủy tour có xác nhận; quyền GPS điểm danh không bật chia sẻ; chat đang gửi/thất bại/gửi lại; kích thước 320 và 412 logical pixels, bản đồ với text scale 1.5 và cả hai theme. Sau khi sửa lint/import, chạy lại toàn bộ suite: **31 thành công, 1 thất bại ở test cũ** được mô tả dưới đây. Không phát hiện overflow trong các trường hợp widget test đã chạy; điều này không thay thế kiểm thử toàn bộ màn hình trên điện thoại thật.

Khi có SDK, chạy theo thứ tự:

```powershell
dart format lib/main_ui_preview.dart lib/ui_preview test/ui_preview
flutter analyze
flutter test test/ui_preview
flutter test
flutter build apk --debug -t lib/main_ui_preview.dart
flutter run -d <device-id> -t lib/main_ui_preview.dart
```

Lỗi baseline đã xác nhận khi chạy toàn bộ suite: `test/widget_test.dart:10` đòi chuỗi `Hello Flutter!` trong khi `main.dart` hiển thị chuỗi khác. Bản preview không sửa test hoặc entrypoint của thành viên khác. Analyzer toàn repository còn ba lint `file_names` của các tệp `lib/Views/*View.dart`; phần preview sạch lint.

Trên Galaxy S24 FE cần đi qua toàn bộ bảng trên; kiểm tra thêm portrait/landscape, text size lớn, keyboard, Back hệ thống, cuộn danh sách dài, dark mode và app restart. Width 412 trong widget test chỉ là mô phỏng layout, không phải xác minh thiết bị thật.

## Mock Data và giới hạn UI-only

`mock_data.dart` chứa ba tour, hai tài khoản/role, hai đoàn, năm thành viên, lịch trình ba ngày với bảy hoạt động, tin nhắn mẫu và thông báo. Store tạo lượt đặt/nhắc lịch mẫu và lưu các thao tác tạm thời. Mọi route có nhãn **MOCK DATA**. Vị trí marker là tỷ lệ x/y trên hình placeholder, không phải tọa độ GPS. QR là icon, không chứa mã nghiệp vụ. Bán kính và kết quả chỉ là các kịch bản chọn trước.

Chưa có xác thực/đăng ký thật, thanh toán, đặt/hủy tour thật, cấp tư cách thành viên, phân quyền bảo mật, tạo/quét QR thật, GPS, REST PHP, MySQL, SQLite offline, WebSocket, bản đồ dịch vụ, thông báo hệ thống hoặc nhắc nền. Preview không gọi Firebase. Công tắc vai trò chỉ minh họa menu; cấp quyền cho điểm danh không bật chia sẻ vị trí. Đặt tour không thêm đoàn. Không dùng token, mật khẩu hoặc dữ liệu cá nhân thật.

## Điểm tích hợp của từng thành viên

| Thành viên | UI preview | Điểm thay Mock / tích hợp sau |
| --- | --- | --- |
| Tâm | `account_screens.dart`, `tour_screens.dart` | Models Tour/Booking/PreviewUser; thay dữ liệu qua PreviewRepository, nối submit form vào controller xác thực/đặt tour. Server xác nhận quyền và trạng thái. |
| Thuận | `group_screens.dart`, `attendance_screens.dart` | TravelGroup/GroupMember/AttendanceRecord; thay handler tạo/quét/kiểm tra bằng nghiệp vụ thật, lấy tư cách thành viên độc lập lượt đặt. |
| Việt | `itinerary_screens.dart`, theme/widgets/shell | Activity và danh sách activities qua PreviewRepository; thay downloaded/cachedVersion/lastSync bằng trạng thái cache SQLite và phiên bản REST; cập nhật store khi tác vụ hoàn thành. |
| Thiên | `message_screens.dart` (chỉ preview) | Viết adapter view model từ ChatMessage/GroupAnnouncement/DepartureReminderRecord hoặc gắn các màn hình thật vào shell khi nhóm thống nhất; dùng các contracts AuthSessionProvider/GroupAccessProvider/ItinerarySourceProvider hiện hữu. Không sửa controller/service của Thiên trong bản này. |
| Thiện | `map_screens.dart` | GroupMember và vị trí; thay CustomPainter/marker bằng map provider trong phạm vi nghiệp vụ sau; xin quyền và đồng ý chia sẻ riêng, xử lý tọa độ cũ. |

`PreviewRepository` là hợp đồng đọc snapshot có kiểu; `MockPreviewRepository` cung cấp dữ liệu giả và `PreviewStore` quản lý state UI. Có thể inject repository khác vào constructor store; bản hiện tại không có adapter REST hay cơ chế refresh API thực tế. Khi tích hợp, thêm adapter/controller cho tác vụ bất đồng bộ và chuyển kết quả vào model hiện tại; không cần viết lại bố cục màn hình. Các nút mô phỏng không phải hợp đồng ghi API hoàn chỉnh. Điều hướng con dùng `openPreview`, shell giữ tab bằng IndexedStack, không tự import mã nghiệp vụ hiện hữu.
