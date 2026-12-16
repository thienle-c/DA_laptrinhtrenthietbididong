-- Rollback Migration 006: Gỡ bỏ bảng outbox GPS realtime.
-- Lưu ý: Chỉ xóa các sự kiện WebSocket GPS chưa kịp đẩy; KHÔNG ảnh hưởng dữ liệu location_shares,
-- group_locations hay bất kỳ bảng nghiệp vụ nào khác.

DROP TABLE IF EXISTS location_ws_outbox;
