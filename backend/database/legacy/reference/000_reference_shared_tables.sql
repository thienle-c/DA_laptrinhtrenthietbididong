-- ============================================================================
-- [CẢNH BÁO TÍCH HỢP] TỆP THAM CHIẾU CŨ — KHÔNG CHẠY TRÊN DB `cmp177_tour_manager`
-- Đã được thay thế bởi schema dùng chung: `backend/database/schema/00_cmp177_full_schema.sql`.
-- Giữ lại tạm thời để nhóm đối chiếu lịch sử; không chạy đè vì sẽ tạo bảng/cột lệch chuẩn.
-- ============================================================================
-- BẢNG THAM CHIẾU TỪ PHÂN HỆ CỦA TÂM (AUTH) VÀ THUẬN (ĐOÀN KHÁCH)
-- Chỉ dùng khi chạy thử độc lập phân hệ Thiên trên database trống.
-- Nếu database nhóm đã có các bảng users / user_tokens / tour_groups / group_members,
-- KHÔNG chạy đè file này; chỉ đối chiếu tên cột để khớp hợp đồng dữ liệu.
-- ============================================================================

CREATE TABLE IF NOT EXISTS users (
    id BIGINT UNSIGNED AUTO_INCREMENT PRIMARY KEY,
    full_name VARCHAR(120) NOT NULL,
    email VARCHAR(190) NOT NULL UNIQUE,
    password_hash VARCHAR(255) NOT NULL,
    role ENUM('customer', 'guide', 'leader', 'admin') NOT NULL DEFAULT 'customer',
    created_at DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE IF NOT EXISTS user_tokens (
    id BIGINT UNSIGNED AUTO_INCREMENT PRIMARY KEY,
    user_id BIGINT UNSIGNED NOT NULL,
    token_hash CHAR(64) NOT NULL UNIQUE,
    expires_at DATETIME NOT NULL,
    revoked_at DATETIME NULL,
    created_at DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
    INDEX idx_user_tokens_user (user_id),
    CONSTRAINT fk_user_tokens_user FOREIGN KEY (user_id) REFERENCES users(id) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE IF NOT EXISTS tour_groups (
    id BIGINT UNSIGNED AUTO_INCREMENT PRIMARY KEY,
    tour_id BIGINT UNSIGNED NOT NULL,
    name VARCHAR(150) NOT NULL,
    departure_time DATETIME NULL,
    status ENUM('planned', 'active', 'completed', 'cancelled') NOT NULL DEFAULT 'planned',
    created_at DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE IF NOT EXISTS group_members (
    group_id BIGINT UNSIGNED NOT NULL,
    user_id BIGINT UNSIGNED NOT NULL,
    role ENUM('member', 'guide', 'leader', 'admin') NOT NULL DEFAULT 'member',
    status ENUM('active', 'removed', 'left') NOT NULL DEFAULT 'active',
    joined_at DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (group_id, user_id),
    INDEX idx_group_members_user (user_id, status),
    CONSTRAINT fk_group_members_group FOREIGN KEY (group_id) REFERENCES tour_groups(id) ON DELETE CASCADE,
    CONSTRAINT fk_group_members_user FOREIGN KEY (user_id) REFERENCES users(id) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

