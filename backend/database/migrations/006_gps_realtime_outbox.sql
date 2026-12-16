-- Migration 006: Transactional coalescing outbox cho GPS realtime WebSocket (PROMPT 06).
-- Chạy an toàn, idempotent trên database đã áp dụng Migration 004 & 005.
-- Không lưu tọa độ GPS trong outbox và chỉ giữ tối đa 1 dòng/thành viên/đoàn (tránh tích lũy lịch sử).
-- Không chạy trực tiếp trên database dùng chung khi chưa được chủ sở hữu cho phép.

CREATE TABLE IF NOT EXISTS location_ws_outbox (
  group_id BIGINT UNSIGNED NOT NULL,
  user_id BIGINT UNSIGNED NOT NULL,
  event_type ENUM('updated', 'revoked') NOT NULL,
  consent_version BIGINT UNSIGNED NOT NULL DEFAULT 0,
  event_seq BIGINT UNSIGNED NOT NULL AUTO_INCREMENT,
  updated_at_utc DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3),
  PRIMARY KEY (group_id, user_id),
  UNIQUE KEY uq_location_ws_outbox_seq (event_seq),
  CONSTRAINT fk_location_ws_outbox_membership FOREIGN KEY (group_id, user_id)
    REFERENCES group_members(group_id, user_id) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;
