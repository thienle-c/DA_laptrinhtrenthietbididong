# TÀI LIỆU KỸ THUẬT: BẢN ĐỒ ĐOÀN VÀ THEO DÕI VỊ TRÍ THÀNH VIÊN (PROMPT 05)

Dự án: **Ứng dụng quản lý và hỗ trợ đoàn du lịch** — Môn CMP177 (HUTECH)  
Phân hệ: **Bản đồ GPS & Chia sẻ vị trí** (Thiện)  
Công nghệ: **Flutter/Dart (`flutter_map`, `latlong2`, `geolocator`), PHP REST API, MySQL, SQLite (không sử dụng Firebase)**.

---

## 1. Kiến trúc chức năng

```text
PersonalMapScreen (UI mở rộng từ bản đồ cá nhân, không tạo màn hình trùng lặp)
 ├── PersonalMapController       -> Định vị GPS cá nhân trên thiết bị (Prompt 01)
 ├── LocationSharingController   -> Chia sẻ vị trí cá nhân theo đoàn (Prompt 04 / 04.1 + FIX 01–02)
 │    └── SqlitePendingRevokeStore (chỉ lưu yêu cầu thu hồi pending revoke, KHÔNG lưu lịch sử vị trí)
 └── GroupLocationsController    -> Tải & đồng bộ vị trí đoàn bằng REST API polling (Prompt 05)
      └── LocationApiService (HttpLocationApiService)
           └── GET /locations/index.php?group_id={group_id}  (Bearer Token)
                └── PHP Backend (AuthMiddleware + LocationRepository::listGroupLocations)
                     └── MySQL 8.0 (location_shares, group_locations, group_members, tour_groups, users)
```

---

## 2. Danh sách tệp tạo mới và chỉnh sửa

### Tệp tạo mới
- `lib/features/map/models/group_member_location.dart` — Model `GroupMemberRole`, `GroupMemberLocation`, `GroupLocationsSnapshot` với parser an toàn.
- `lib/features/map/controllers/group_locations_controller.dart` — Controller quản lý polling REST API, TTL, quyền riêng tư, lifecycle và hook cho WebSocket Prompt 06.
- `lib/features/map/widgets/group_map_widgets.dart` — `GroupMemberMarkerWidget` (phân biệt màu + icon + nhãn vai trò) và `GroupMapStatusBar` (số người chia sẻ, trạng thái đồng bộ, chú thích marker).
- `lib/features/map/widgets/member_location_sheet.dart` — Bottom sheet chi tiết marker, tự động đóng nếu marker bị thu hồi hoặc hết TTL trong lúc đang mở.
- `test/map/group_map_test.dart` — Bộ kiểm thử Nhóm A, B, C, D (model, API, marker, popup, polling, lifecycle, bảo mật & quyền riêng tư).
- `docs/GPS_GROUP_MAP_DOCUMENTATION.md` — Tài liệu bàn giao PROMPT 05.

### Tệp chỉnh sửa
- `lib/features/map/controllers/location_sharing_controller.dart` — Sửa 2 lỗi hồi quy PROMPT 04.1 (FIX 01: pending revoke không bị mất khi generation thay đổi; FIX 02: đăng xuất khi yêu cầu bật chia sẻ đang chờ response).
- `lib/features/map/services/location_api_service.dart` — Bổ sung `getGroupLocations({required int groupId})` gọi `GET /locations/index.php`.
- `lib/features/map/screens/personal_map_screen.dart` — Mở rộng thành bản đồ đoàn: marker vai trò, không trùng bản thân, giữ nguyên camera khi polling, nút Tìm trưởng đoàn, nút Hiển thị toàn bộ, nút Làm mới thủ công, thanh trạng thái & chú thích.
- `lib/app/unified_shell.dart` — Truyền `apiConfig`, `authProvider`, `onSessionExpired` vào `PersonalMapScreen` (tối thiểu 4 dòng, không thay đổi 5 tab điều hướng của Việt).
- `test/map/location_sharing_test.dart` — Bổ sung stub `getGroupLocations` cho fake và 3 bài test hồi quy Nhóm E (FIX 01 & FIX 02).

---

## 3. API thực tế được sử dụng

- **Endpoint:** `GET /locations/index.php?group_id={group_id}`
- **Xác thực:** Header `Authorization: Bearer <ACCESS_TOKEN>` (tái sử dụng `AuthSessionProvider` và `ThienApiConfig`, không truyền `user_id` của người xem từ client).
- **Ràng buộc Backend (`LocationRepository::listGroupLocations`):**
  - Chạy trong snapshot transaction `REPEATABLE READ`.
  - Kiểm tra đồng thời trong cùng truy vấn: người xem đăng nhập hợp lệ, `viewer_u.status = 'active'`, `viewer_gm.status = 'active'`, `tg.status = 'active'`, thành viên hiển thị `gm.status = 'active'`, `u.status = 'active'`, `ls.is_enabled = 1`, `gl.consent_version = ls.consent_version`, `captured_at_utc >= consent_updated_at_utc`, `received_at_utc >= consent_updated_at_utc`, TTL trên cả `captured_at_utc` và `received_at_utc`, và `max_future_skew`.
  - Sắp xếp theo thứ tự `leader` → `guide` → `member`, sau đó theo `received_at_utc DESC`.

---

## 4. Model và cấu trúc JSON

Cấu trúc JSON thực tế trả về từ `GET /locations/index.php`:

```json
{
  "ok": true,
  "data": {
    "group_id": 10,
    "server_time_utc": "2026-12-16T06:00:00.000Z",
    "location_ttl_seconds": 180,
    "locations": [
      {
        "user_id": 1,
        "display_name": "Tên hiển thị",
        "role": "leader",
        "latitude": 10.8017,
        "longitude": 106.7145,
        "accuracy_m": 6.0,
        "captured_at_utc": "2026-12-16T05:59:52.000Z",
        "received_at_utc": "2026-12-16T05:59:56.000Z"
      }
    ]
  }
}
```

- **Lưu ý trung thực về `consent_version`:** API 04 hiện lọc `gl.consent_version = ls.consent_version` trên máy chủ và không trả trường `consent_version` trong từng phần tử `locations[]`. Model `GroupMemberLocation` giữ `consentVersion` là `int?` tùy chọn (parse nếu API sau này bổ sung, không bịa giá trị mặc định).
- **Quy tắc parse an toàn:** Chấp nhận `int`, `double` và chuỗi số hợp lệ; loại bỏ `NaN`, `Infinity`, `latitude` ngoài `[-90, 90]`, `longitude` ngoài `[-180, 180]`, `accuracy_m < 0`, timestamp không hợp lệ hoặc thiếu trường bắt buộc. Không thay bằng `(0, 0)` và không làm crash ứng dụng khi có bản ghi lỗi.

---

## 5. Controller và luồng Polling

`GroupLocationsController` sử dụng cơ chế **one-shot timer sau mỗi lần fetch hoàn tất**:
1. Khi mở bản đồ (`startPolling()`), tải ngay snapshot đầu tiên và bật timer kiểm tra TTL cục bộ.
2. Không tạo trùng timer và không gửi request chồng chéo (`_inFlightFetch != null` thì `startPolling()` / `refresh()` dùng chung Future đang chạy).
3. Sau khi fetch xong, lên lịch `Timer` kế tiếp:
   - Thành công: `pollingInterval` (mặc định **10 giây**, cấu hình được).
   - HTTP 429: tôn trọng `Retry-After` (mặc định 15 giây, giới hạn 1–300 giây).
   - Mất mạng / timeout / HTTP 5xx: backoff giới hạn `[5s, 10s, 20s, 40s]`.
   - HTTP 401 / 403: dừng polling, xóa sạch marker từ xa, kích hoạt `onSessionExpired` khi 401.

---

## 6. Cấu hình Polling và TTL

- `pollingInterval`: `10s` (đề xuất cấu hình, phù hợp giới hạn API).
- `expirationCheckInterval`: `2s` (quét cục bộ loại bỏ marker hết TTL).
- `defaultTtlSeconds`: `180s` (tự cập nhật theo `location_ttl_seconds` từ API).
- `maxFutureSkewSeconds`: `60s`.
- Độ lệch đồng hồ: tính `_serverClockOffset = server_time_utc - localNowUtc` để kiểm tra TTL trên cả `captured_at_utc` và `received_at_utc`, không dùng thời điểm Flutter nhận response để gia hạn tuổi tọa độ.

---

## 7. Quy tắc hiển thị Marker

- **Bản thân:** chấm tròn màu `primary` viền trắng + vòng tròn độ chính xác (`_PersonalLocationMarker`). Ưu tiên vị trí GPS cá nhân và loại trừ `selfUserId` khỏi danh sách marker từ xa để **tuyệt đối không hiển thị 2 marker cho bản thân**.
- **Trưởng đoàn (`leader`):** màu hổ phách (`#D97706`) + icon cờ (`Icons.flag_rounded`) + nhãn `"Trưởng đoàn"`.
- **Hướng dẫn viên (`guide`):** màu xanh ngọc (`#0F766E`) + icon la bàn (`Icons.explore_rounded`) + nhãn `"HDV"`.
- **Thành viên (`member`):** màu xanh dương (`#2563EB`) + icon định vị (`Icons.person_pin_circle_rounded`) + tên rút gọn.
- **Bảo toàn camera:** không khởi tạo lại `FlutterMap` khi polling, không tự kéo bản đồ về trưởng đoàn sau mỗi chu kỳ polling.
- **Popup chi tiết (`MemberLocationSheet`):** chỉ hiển thị tên hiển thị, vai trò, thời điểm cập nhật gần nhất, thời điểm máy chủ ghi nhận, độ chính xác GPS và trạng thái còn hiệu lực. Tự đóng ngay nếu marker bị thu hồi/hết hạn trong lúc đang mở.

---

## 8. Quy tắc quyền riêng tư

- Chỉ hiển thị thành viên do Backend trả về hợp lệ cho đúng đoàn hiện tại.
- Mỗi snapshot thành công **thay thế toàn bộ** danh sách trước đó (loại bỏ ngay marker của người vừa tắt chia sẻ hoặc rời đoàn).
- **Khi mất mạng / timeout / HTTP 401 / HTTP 403:** xóa ngay toàn bộ marker từ xa (ưu tiên quyền riêng tư; marker GPS cá nhân vẫn hiển thị cục bộ).
- **Không lưu lịch sử vị trí thành viên vào SQLite.**
- Tắt chia sẻ cá nhân không làm mất quyền xem thành viên khác trong cùng đoàn nếu tài khoản vẫn là thành viên `active`.
- Trưởng đoàn cũng phải tự bật đồng ý chia sẻ vị trí.

---

## 9. Lifecycle và xử lý mất mạng

- Chuyển tab / rời màn hình (`dispose` hoặc `isVisible = false`) hoặc xuống nền (`paused`/`inactive`/`detached`): dừng ngay polling và timer hết hạn, vô hiệu hóa response đến muộn.
- Quay lại foreground (`resumed`): quét loại bỏ marker hết TTL rồi gọi `fetchSnapshot()` tải lại snapshot mới nhất.
- Đổi đoàn (`switchGroup`): xóa ngay danh sách vị trí cũ, đặt lại `_serverClockOffset` và generation, tải đoàn mới.
- Đổi tài khoản / đăng xuất (`clearSession`): xóa sạch marker từ xa và dừng toàn bộ timer.

---

## 10. Cách kiểm thử bằng hai tài khoản cùng đoàn

1. Khởi chạy PHP Backend (`php -S 127.0.0.1:8089 -t backend/api`) kết nối tới MySQL kiểm thử cô lập đã áp dụng Schema/Migration 004 & 005.
2. Đăng nhập **Tài khoản 1 (Trưởng đoàn)** và **Tài khoản 2 (Thành viên)** cùng thuộc một `group_id` `active`, và **Tài khoản 3 (Ngoài đoàn)**.
3. Tài khoản 1 bật chia sẻ (`PUT /locations/sharing.php`) và gửi GPS (`PUT /locations/me.php`).
4. Tài khoản 2 mở **Đoàn của tôi → Bản đồ và chia sẻ vị trí**: xác nhận thấy marker Trưởng đoàn, nhấn marker xem bottom sheet, bấm **Tìm trưởng đoàn** và **Hiển thị toàn bộ**.
5. Tài khoản 1 tắt chia sẻ → sau tối đa 1 chu kỳ polling (hoặc bấm làm mới), marker Trưởng đoàn biến mất và popup (nếu đang mở) tự đóng; nút **Tìm trưởng đoàn** bị vô hiệu hóa.
6. Tài khoản 3 gọi `GET /locations/index.php?group_id=...` → nhận HTTP `403 GROUP_ACCESS_DENIED`.

---

## 11. Kết quả sửa hồi quy PROMPT 04.1

- **FIX 01 (Pending revoke & generation):** `LocationSharingController.disableSharing()` chụp đồng bộ `(userId, accessToken, groupId)` và gọi `_safeMarkPendingRevoke()` ngay lập tức trước khi đưa vào `_stateQueue`. Nếu người dùng lập tức chuyển đoàn hoặc đổi tài khoản làm tăng `_generation`, pending revoke vẫn được lưu đúng `(userId, groupId)` ban đầu, không dùng token tài khoản mới và không ghi đè UI phiên mới.
- **FIX 02 (Logout khi đang bật chia sẻ):** Bổ sung cờ `_isLoggingOut` và tập `_possiblyEnabledTargets`. `revokeBeforeLogout()` chặn mọi thao tác bật mới, tuần tự hóa lệnh tắt sau yêu cầu bật đang chờ bằng đúng token sắp đăng xuất (timeout 4 giây) và giữ pending revoke nếu mất mạng/chưa được xác nhận.

---

## 12. Giới hạn của REST Polling

- REST API polling cập nhật định kỳ (mặc định 10 giây/lần), có độ trễ tối đa ~10 giây so với thời điểm thành viên di chuyển hoặc tắt chia sẻ.
- **Không** phải cơ chế đẩy thời gian thực (WebSocket realtime).
- Không chạy định vị hay polling ở chế độ nền (background/foreground service).

---

## 13. Hướng tích hợp WebSocket ở PROMPT 06

`GroupLocationsController` đã tách sẵn các phương thức nguyên tử để PROMPT 06 chỉ cần đăng ký listener WebSocket mà không phải viết lại giao diện hay model:
- `fetchSnapshot()` — đồng bộ toàn bộ snapshot khi kết nối lại WebSocket (resync).
- `validateLocations(...)` — kiểm tra hợp lệ tọa độ và TTL cho sự kiện nhận được.
- `applySnapshot(...)` — thay thế toàn bộ danh sách từ snapshot đồng bộ.
- `removeMarker(int userId)` — xóa ngay marker khi nhận sự kiện tắt chia sẻ / rời đoàn qua WebSocket.
- `clearSession()` — dọn dẹp khi đăng xuất / mất phiên.
- `expireLocations()` — tiếp tục bảo vệ TTL cục bộ nếu WebSocket im lặng.

---

## 14. Các vấn đề chưa hoàn thành / Chờ phối hợp

- Kiểm thử end-to-end trực tiếp bằng 2 thiết bị Android/Emulator thật trên cùng mạng cục bộ: chưa thực hiện trong lượt kiểm thử tự động này (được ghi rõ `NOT TESTED` trong báo cáo).
- Tích hợp `LocationRepository::revokeSharingInsideTransaction()` vào luồng rời đoàn / xóa thành viên của **Thuận**: vẫn giữ trạng thái `PENDING INTEGRATION` (không tự ý sửa module của Thuận).
- Tích hợp WebSocket GPS thời gian thực: thuộc phạm vi **PROMPT 06**.
