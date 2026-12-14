# Chạy UI Preview trên máy ảo Android

1. Mở thư mục gốc dự án (thư mục chứa `pubspec.yaml`) trong Android Studio.
2. Trong **Settings > Languages & Frameworks > Flutter**, chọn Flutter SDK có Dart đáp ứng `pubspec.yaml`. Trên máy hiện tại: `F:\flutter_windows_3.50.3-stable\flutter`.
3. Mở **Device Manager** và khởi động máy ảo Android.
4. Chọn cấu hình **UI Preview** trên thanh công cụ, chọn máy ảo rồi bấm **Run**. Nếu chưa thấy cấu hình, mở lại dự án hoặc tạo Flutter Run Configuration với Dart entrypoint `lib/main_ui_preview.dart`.

Chạy tương đương trong PowerShell:

```powershell
& 'F:\flutter_windows_3.50.3-stable\flutter\bin\flutter.bat' devices
& 'F:\flutter_windows_3.50.3-stable\flutter\bin\flutter.bat' run -d emulator-5554 -t lib/main_ui_preview.dart
```

Thay `emulator-5554` bằng ID hiển thị trong danh sách thiết bị nếu khác.

## Đường dẫn có dấu trên Windows

Dự án hiện nằm trong thư mục `Dự án cá nhân`. `android/gradlew.bat` dùng classpath và đường dẫn entrypoint tương đối để tránh mất ký tự tiếng Việt khi Java đọc tham số trên Windows. `android/gradle.properties` bật `android.overridePathCheck=true` để Android Gradle Plugin cho phép build tại đây. Giữ hai thay đổi này khi cập nhật cấu hình Android.

Lần build đầu có thể cần tải thêm Android SDK hoặc thư viện Gradle; chờ quá trình cài đặt hoàn tất.

Đã kiểm tra build, cài đặt và mở UI Preview trên `emulator-5554` (Android 17/API 37). Công cụ `aapt` vẫn có thể báo không đọc được đường dẫn APK có dấu; trong lần kiểm tra, Flutter tự dùng manifest nguồn và tiếp tục cài, mở ứng dụng thành công.
