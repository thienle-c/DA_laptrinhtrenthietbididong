-- ============================================================================
-- [CẢNH BÁO TÍCH HỢP] MIGRATION CŨ CỦA THIÊN — KHÔNG CHẠY TRÊN DB `cmp177_tour_manager`
-- Đã được tích hợp vào schema dùng chung: `backend/database/schema/00_cmp177_full_schema.sql`.
-- Giữ lại tạm thời để đối chiếu; các cột mới dùng `body`, `created_at_utc`,
-- `related_itinerary_item_id`, `read_at_utc` (xem `backend/database/SCHEMA_INTEGRATION_REPORT.md`).
-- ============================================================================
-- MIGRATION PHÂN HỆ THIÊN (CMP177)
-- Phạm vi: Chat nhóm theo đoàn, Thông báo cập nhật & Trạng thái đọc từng người.
-- An toàn: Chỉ dùng CREATE TABLE IF NOT EXISTS, không xóa hoặc đổi tên bảng cũ.
-- ============================================================================

CREATE TABLE IF NOT EXISTS group_messages (
    id BIGINT UNSIGNED AUTO_INCREMENT PRIMARY KEY,
    group_id BIGINT UNSIGNED NOT NULL,
    sender_id BIGINT UNSIGNED NOT NULL,
    client_msg_id VARCHAR(64) NOT NULL,
    content TEXT NOT NULL,
    created_at DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
    UNIQUE KEY uq_group_sender_client_msg (group_id, sender_id, client_msg_id),
    INDEX idx_group_id (group_id, id),
    CONSTRAINT fk_group_messages_group FOREIGN KEY (group_id) REFERENCES tour_groups(id) ON DELETE CASCADE,
    CONSTRAINT fk_group_messages_sender FOREIGN KEY (sender_id) REFERENCES users(id) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE IF NOT EXISTS group_announcements (
    id BIGINT UNSIGNED AUTO_INCREMENT PRIMARY KEY,
    group_id BIGINT UNSIGNED NOT NULL,
    author_id BIGINT UNSIGNED NOT NULL,
    title VARCHAR(150) NOT NULL,
    body TEXT NOT NULL,
    category ENUM('general', 'schedule_change', 'departure', 'urgent') NOT NULL DEFAULT 'general',
    related_itinerary_id VARCHAR(64) NULL,
    created_at DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
    INDEX idx_ann_group_created (group_id, created_at, id),
    CONSTRAINT fk_group_announcements_group FOREIGN KEY (group_id) REFERENCES tour_groups(id) ON DELETE CASCADE,
    CONSTRAINT fk_group_announcements_author FOREIGN KEY (author_id) REFERENCES users(id) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE IF NOT EXISTS announcement_reads (
    announcement_id BIGINT UNSIGNED NOT NULL,
    user_id BIGINT UNSIGNED NOT NULL,
    read_at DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (announcement_id, user_id),
    INDEX idx_announcement_reads_user (user_id, read_at),
    CONSTRAINT fk_announcement_reads_ann FOREIGN KEY (announcement_id) REFERENCES group_announcements(id) ON DELETE CASCADE,
    CONSTRAINT fk_announcement_reads_user FOREIGN KEY (user_id) REFERENCES users(id) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

