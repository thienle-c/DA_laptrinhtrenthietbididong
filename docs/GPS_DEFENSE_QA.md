# CÂU HỎI VÀ TRẢ LỜI BẢO VỆ ĐỒ ÁN CMP177 — PHÂN HỆ GPS (20 CÂU)

1. **Vì sao không kết nối Flutter trực tiếp tới MySQL?**  
   Vì nhúng thông tin kết nối MySQL vào ứng dụng di động sẽ làm lộ mật khẩu DB, không thể kiểm soát phân quyền theo đoàn, không áp dụng được rate limiting và dễ bị truy vấn trái phép. Mọi truy cập đều đi qua PHP REST API.

2. **Vì sao sử dụng PHP REST API cho việc ghi và đọc snapshot GPS?**  
   PHP REST API chịu trách nhiệm xác thực Bearer token, kiểm tra tư cách thành viên `active`, kiểm tra tọa độ/timestamp, giới hạn tần suất (30 req/phút), chạy transaction MySQL và là nguồn chân lý (source of truth) khi đồng bộ snapshot.

3. **Vì sao sử dụng WebSocket thay vì chỉ dùng REST polling?**  
   REST polling 10 giây gây độ trễ cao và tạo nhiều request dư thừa khi không ai di chuyển. WebSocket đẩy sự kiện `location.updated` / `location.revoked` từ server sang client với độ trễ thực đo trung bình ~213 ms (20 mẫu trên loopback), giảm tải HTTP.

4. **Vì sao không sử dụng Firebase?**  
   Theo quy ước công nghệ thống nhất của nhóm đồ án (tự xây dựng stack Flutter + PHP REST API + MySQL + SQLite + WebSocket) để làm chủ hoàn toàn dữ liệu vị trí nhạy cảm trên máy chủ tự quản lý và không phụ thuộc dịch vụ đám mây bên thứ ba.

5. **GPS cá nhân hoạt động thế nào?**  
   `PersonalGpsService` dùng `geolocator` kiểm tra dịch vụ GPS và xin quyền vị trí khi dùng ứng dụng (`whileInUse`), trả về kinh độ, vĩ độ, độ chính xác và hiển thị cục bộ trên `flutter_map` (OpenStreetMap).

6. **Quyền GPS của Android và đồng ý chia sẻ vị trí khác nhau thế nào?**  
   Cấp quyền GPS chỉ cho phép thiết bị đọc vị trí của chính người dùng. Chia sẻ vị trí là hành động tự nguyện theo từng đoàn, mặc định TẮT, yêu cầu người dùng xác nhận hộp thoại đồng ý và chỉ có hiệu lực khi server xác nhận `is_enabled = true`.

7. **`consent_version` dùng để làm gì?**  
   Mỗi lần người dùng chuyển từ tắt sang bật chia sẻ, `consent_version` tăng lên 1. Mọi gói GPS gửi lên phải khớp `consent_version` hiện tại, nhờ đó chặn hoàn toàn tọa độ đến muộn từ phiên chia sẻ cũ và ngăn tọa độ cũ xuất hiện lại khi bật lại.

8. **TTL vị trí (180 giây) dùng để làm gì?**  
   Tránh hiển thị tọa độ đã lỗi thời như vị trí trực tiếp (ví dụ khi thiết bị gửi bị tắt nguồn hoặc mất mạng). Quá 180 giây, cả Backend lẫn Flutter đều tự loại bỏ marker.

9. **Vì sao phải kiểm tra cả `captured_at_utc` và `received_at_utc`?**  
   Nếu chỉ kiểm tra `received_at_utc`, một tọa độ chụp cách đây 10 phút nhưng vừa mới gửi lên server vẫn sẽ bị coi là "mới". Kiểm tra cả hai đảm bảo tọa độ vừa mới được chụp gần đây, vừa mới được server nhận gần đây.

10. **Vì sao cần MySQL transaction và `SELECT ... FOR UPDATE`?**  
    Để xử lý đồng thời an toàn (ví dụ gửi GPS cùng lúc với tắt chia sẻ hoặc rời đoàn) với thứ tự khóa cố định `group_members → location_shares → group_locations → location_ws_outbox`, tránh deadlock và tránh ghi đè dữ liệu không nhất quán.

11. **Vì sao phải tải REST snapshot sau khi WebSocket `joined_group`?**  
    Vì trong lúc chưa join hoặc đang kết nối, client đã bỏ lỡ các sự kiện trước đó. Chỉ snapshot được yêu cầu *sau* `joined_group` mới được dùng để xác nhận trạng thái `"Trực tiếp"`; snapshot tiền-join trả về muộn sẽ bị bỏ qua (FIX 07.1).

12. **Buffer overflow khi đang đồng bộ WebSocket được xử lý thế nào?**  
    Buffer giới hạn tối đa 100 event. Nếu bị tràn, chu kỳ đồng bộ hiện tại bị đánh dấu không đáng tin cậy: không áp dụng snapshot cũ (tránh lộ marker đã thu hồi), xóa marker từ xa chưa xác minh và mở chu kỳ đồng bộ mới có backoff và giới hạn retry (FIX 07.2).

13. **Vì sao cần REST fallback khi đã có WebSocket?**  
    Khi WebSocket mất kết nối hoặc bị tường lửa chặn, ứng dụng lập tức rời trạng thái `"Trực tiếp"`, xóa marker chưa xác minh và chuyển sang REST polling 10 giây (tôn trọng `Retry-After`) để vẫn theo dõi được đoàn an toàn.

14. **Vì sao không lưu lịch sử vị trí thành viên vào SQLite?**  
    Để bảo vệ quyền riêng tư, tránh biến ứng dụng thành công cụ theo dõi lịch sử di chuyển và không hiển thị dữ liệu vị trí cũ khi thiết bị ngoại tuyến.

15. **Cơ chế `pending_revoke` trên SQLite hoạt động thế nào?**  
    Khi người dùng tắt chia sẻ, Flutter dừng GPS ngay lập tức và ghi `(user_id, group_id)` vào bảng `pending_revoke` trên SQLite *trước* khi gọi API tắt. Nếu mất mạng hoặc tắt app đột ngột, khi có mạng hoặc mở lại app, đúng tài khoản đó sẽ tự động gửi lại lệnh tắt cho đến khi server xác nhận `is_enabled = false`.

16. **Làm sao ngăn người ngoài đoàn xem vị trí?**  
    Cả REST API (`LocationRepository::listGroupLocations` trong transaction `REPEATABLE READ`) lẫn WebSocket (`join_group` và re-verify trực tiếp trong `wsBroadcastToGroup`) đều kiểm tra token hợp lệ, tài khoản `active`, đoàn `active` và thành viên `active` thuộc đúng `group_id`.

17. **Làm sao chống request bật chia sẻ cũ/timeout xử lý muộn sau request tắt?**  
    Sử dụng `state_revision` trên bảng `location_shares` (tách biệt với `consent_version`, áp dụng Optimistic Concurrency Control — FIX 08.1 & 08.1.1). Thao tác bật **bắt buộc** truyền `expected_state_revision` (số nguyên `>= 0`; thiếu/sai kiểu trả `400 INVALID_REQUEST`, không khớp trả `409 SHARING_STATE_CONFLICT`). Mọi thao tác tắt đều không yêu cầu revision (ưu tiên quyền riêng tư) và tăng `state_revision` để vô hiệu hóa các request bật cũ.

18. **Khi mất mạng thì điều gì xảy ra trên ứng dụng?**  
    Về phía xem: xóa ngay toàn bộ marker từ xa (ưu tiên quyền riêng tư), hiển thị trạng thái mất kết nối; GPS cá nhân vẫn hiển thị cục bộ. Về phía chia sẻ: tạm dừng gửi, không tích lũy hàng đợi tọa độ offline; nếu đang tắt chia sẻ thì lưu `pending_revoke`.

19. **Khi ứng dụng bị buộc dừng (force stop) thì điều gì xảy ra?**  
    Ứng dụng không chạy GPS nền hay foreground service nên sẽ ngừng gửi GPS và ngắt WebSocket. Vị trí cuối trên server sẽ tự hết hạn sau 180 giây (TTL); khi mở lại ứng dụng sẽ đồng bộ lại trạng thái thật từ server.

20. **Phân hệ GPS phối hợp với 4 thành viên còn lại như thế nào?**  
    Tái sử dụng xác thực token của **Tâm**, giao diện `previewTheme` & 5 tab `UnifiedShell` của **Việt**, máy chủ WebSocket & `ChatWebSocketClient` của **Thiên**, và chuẩn bị sẵn hàm `LocationRepository::revokeSharingInsideTransaction()` để tích hợp vào luồng rời/xóa đoàn của **Thuận** (hiện ở trạng thái `PENDING INTEGRATION` chờ module của Thuận hợp nhất).
