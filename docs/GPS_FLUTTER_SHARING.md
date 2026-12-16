# Kiến trúc Flutter GPS Location Sharing (Phân hệ Thiện – PROMPT 04)

Tài liệu kỹ thuật bàn giao cho **PROMPT 04** (tích hợp chia sẻ vị trí cá nhân từ Flutter lên PHP REST API & MySQL).

> **Phạm vi:** PROMPT 04 chỉ hỗ trợ chia sẻ vị trí cá nhân ở **foreground** và đồng bộ trạng thái với PHP REST API. Chưa triển khai marker của trưởng đoàn/thành viên khác và chưa triển khai WebSocket GPS (sẽ thực hiện ở PROMPT 05–06).

---

## 1. Cấu trúc tệp và trách nhiệm

| Tệp | Trách nhiệm |
| --- | --- |
| `lib/features/map/models/location_sharing_models.dart` | `LocationSharingState`, `LocationUpdateRequest`, `LocationUpdateResult`, `LocationApiException` & `LocationApiErrorKind`. |
| `lib/features/map/services/location_api_service.dart` | `LocationApiService` & `HttpLocationApiService` gọi `GET/PUT /locations/sharing.php` và `PUT /locations/me.php` qua `ThienApiConfig` & `AuthSessionProvider` (tôn trọng `Retry-After`, không log token/tọa độ). |
| `lib/features/map/services/pending_revoke_store.dart` | `PendingRevokeStore` (`SqlitePendingRevokeStore` / `InMemoryPendingRevokeStore`) chỉ lưu cờ `(user_id, group_id)` khi tắt chia sẻ lúc mất mạng. **Tuyệt đối không lưu tọa độ GPS vào SQLite.** |
| `lib/features/map/controllers/location_sharing_controller.dart` | Quản lý máy trạng thái (`LocationSharingPhase`), `consent_version`, bộ đếm phiên `_generation`, 1 `StreamSubscription` GPS + 1 `Timer` nhịp tim 15s, xử lý mất mạng, vòng đời app, đổi đoàn, đăng xuất. |
| `lib/features/map/widgets/location_sharing_panel.dart` | Khu vực giao diện **Chia sẻ vị trí** dùng theme chung (`previewTheme`, hỗ trợ dark mode), hộp thoại xác nhận đồng ý chia sẻ, hiển thị trạng thái tiếng Việt và nút thử lại/cài đặt. |
| `lib/features/map/screens/personal_map_screen.dart` | Tích hợp `LocationSharingPanel` và `WidgetsBindingObserver` (foreground/background), giữ nguyên bản đồ GPS cá nhân của PROMPT 01. |
| `lib/app/unified_shell.dart` | Truyền `groupId`, `groupName`, `apiConfig`, `authProvider`, `onSessionExpired` khi mở `PersonalMapScreen` từ tab *Đoàn của tôi*. |

---

## 2. API contract thực tế được sử dụng

- `GET /locations/sharing.php?group_id={groupId}` — Đồng bộ trạng thái chia sẻ chính thức từ MySQL.
- `PUT /locations/sharing.php?group_id={groupId}` — Bật/tắt chia sẻ (`{"is_enabled": true | false}`), nhận `consent_version` từ Backend.
- `PUT /locations/me.php?group_id={groupId}` — Gửi tọa độ mới nhất (`latitude`, `longitude`, `accuracy_m`, `captured_at_utc` ISO-8601 `Z`, `consent_version`). Không gửi `user_id` hoặc `role`.

---

## 3. State management, `consent_version` và chống race condition

- **Nguồn sự thật duy nhất:** MySQL thông qua PHP REST API. Không coi trạng thái công tắc cục bộ hoặc quyền GPS là sự đồng ý chia sẻ.
- **Các trạng thái (`LocationSharingPhase`):** `loading`, `disabled`, `enabling`, `activeWaitingGps`, `activeSharing` (chỉ hiện sau khi Backend xác nhận bản ghi GPS gần nhất), `activeGpsInterrupted`, `disabling`, `pendingServerDisable`, `noGpsPermission`, `noActiveGroup`, `sessionExpired`, `error`.
- **Quản lý `consent_version`:** Chỉ nhận từ Backend, không tự tăng ở Flutter. Mỗi lần tắt chia sẻ, đổi đoàn, chuyển background, đăng xuất hoặc `dispose()`, bộ đếm `_generation` tăng lên và toàn bộ response đến muộn của phiên cũ bị bỏ qua.

---

## 4. Chính sách gửi GPS, xử lý offline và vòng đời ứng dụng

- **Chính sách cập nhật đề xuất (khớp `LocationConfig.php`):** chu kỳ 15 giây, ngưỡng dịch chuyển 10 mét, TTL 180 giây, max future skew 60 giây, tối đa 1 request gửi GPS tại cùng một thời điểm (`_isSendingLocation`). Người dùng đứng yên vẫn lấy mẫu GPS mới theo nhịp tim 15s (không thay đổi timestamp của mẫu cũ).
- **Xử lý mất mạng khi tắt chia sẻ:** Dừng GPS cục bộ ngay, lưu cờ `(user_id, group_id)` vào `PendingRevokeStore`, hiển thị *"Đã dừng gửi vị trí, đang chờ xác nhận tắt"*. Khi có mạng/quay lại foreground, tự động gửi lại yêu cầu tắt và **không tự bật lại**. Không lưu hàng đợi tọa độ offline.
- **Vòng đời foreground:** Khi ứng dụng chuyển `paused`/`inactive`/`detached`, dừng ngay GPS và timer. Khi `resumed`, kiểm tra lại quyền GPS, đẩy pending revoke nếu có và đồng bộ lại trạng thái Backend.
- **Đăng xuất (`revokeBeforeLogout`):** Dừng GPS trước, gửi tắt chia sẻ bằng token hiện tại với timeout ngắn 4 giây để không chặn đăng xuất khi offline; không dùng token tài khoản mới để thu hồi phiên tài khoản cũ.

---

## 5. Cấu hình Android, kiểm thử và điểm tích hợp còn phụ thuộc

- **AndroidManifest.xml:** Chỉ sử dụng `ACCESS_FINE_LOCATION` và `ACCESS_COARSE_LOCATION` (foreground only, **không** khai báo `ACCESS_BACKGROUND_LOCATION`). Không có thư viện Firebase.
- **Cách chạy kiểm thử:**
  - Flutter: `flutter analyze --no-pub lib/features/map lib/app/unified_shell.dart test/map` và `flutter test --no-pub`.
  - Backend: `php backend/tests/gps_api_integration_test.php` (62 kịch bản) và `php backend/tests/gps_database_test.php` (37 kịch bản) trên MySQL 8.0 cô lập.
- **Điểm tích hợp còn phụ thuộc Thuận (`PENDING INTEGRATION`):** Hàm `LocationRepository::revokeSharingInsideTransaction($pdo, $groupId, $userId)` đã hoàn thiện và kiểm thử ở Backend; khi Thuận triển khai API rời đoàn/xóa thành viên, cần gọi hàm này trong cùng transaction sau khi cập nhật `group_members.status` sang `'left'`/`'removed'`.
- **Chuẩn bị cho PROMPT 05 & 06:** Dùng API 04 (`GET /locations/index.php?group_id=...`) để hiển thị marker trưởng đoàn (`leader`), hướng dẫn viên (`guide`) và thành viên (`member`) ở PROMPT 05, sau đó kết nối WebSocket GPS realtime với worker của Thiên ở PROMPT 06.
