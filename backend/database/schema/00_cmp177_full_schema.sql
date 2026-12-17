-- CMP177 - DE XUAT CO SO DU LIEU CHUNG (FRESH INSTALL ONLY)
-- MySQL 8.0+ / MariaDB 10.6+; default charset utf8mb4.
-- CAUTION: Do NOT run blindly on existing group databases or after separate
-- legacy/reference/000_reference_shared_tables.sql / 001_thien_chat_and_notifications.sql.
-- Schema and business rules are PROPOSED, subject to group approval.
-- Use UTC for all *_utc DATETIME values; convert for display on device.

CREATE DATABASE IF NOT EXISTS cmp177_tour_manager
  CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
USE cmp177_tour_manager;
SET time_zone = '+00:00';

-- TAM: registration / sign-in / user management
CREATE TABLE users (
  id BIGINT UNSIGNED NOT NULL AUTO_INCREMENT,
  full_name VARCHAR(150) NOT NULL,
  email VARCHAR(190) NOT NULL,
  phone VARCHAR(25) NULL,
  password_hash VARCHAR(255) NOT NULL,
  system_role ENUM('user','admin') NOT NULL DEFAULT 'user',
  status ENUM('active','locked') NOT NULL DEFAULT 'active',
  created_at_utc DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
  updated_at_utc DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
  PRIMARY KEY (id),
  UNIQUE KEY uq_users_email (email),
  UNIQUE KEY uq_users_phone (phone)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE user_tokens (
  id BIGINT UNSIGNED NOT NULL AUTO_INCREMENT,
  user_id BIGINT UNSIGNED NOT NULL,
  token_hash CHAR(64) NOT NULL,
  expires_at_utc DATETIME NOT NULL,
  revoked_at_utc DATETIME NULL,
  created_at_utc DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
  PRIMARY KEY (id),
  UNIQUE KEY uq_user_tokens_hash (token_hash),
  KEY idx_user_tokens_user_expiry (user_id, expires_at_utc),
  CONSTRAINT fk_user_tokens_user FOREIGN KEY (user_id) REFERENCES users(id) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- TAM: tour catalog and bookings; bookings do not automatically confer group membership
CREATE TABLE tours (
  id BIGINT UNSIGNED NOT NULL AUTO_INCREMENT,
  title VARCHAR(200) NOT NULL,
  description TEXT NULL,
  destination VARCHAR(200) NOT NULL,
  duration_days SMALLINT UNSIGNED NOT NULL,
  price_vnd DECIMAL(14,0) NOT NULL DEFAULT 0,
  cover_image_url VARCHAR(500) NULL,
  status ENUM('draft','published','archived') NOT NULL DEFAULT 'draft',
  created_at_utc DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
  updated_at_utc DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
  PRIMARY KEY (id),
  KEY idx_tours_status (status)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE tour_departures (
  id BIGINT UNSIGNED NOT NULL AUTO_INCREMENT,
  tour_id BIGINT UNSIGNED NOT NULL,
  starts_at_utc DATETIME NOT NULL,
  ends_at_utc DATETIME NULL,
  timezone_name VARCHAR(64) NOT NULL DEFAULT 'Asia/Ho_Chi_Minh',
  capacity INT UNSIGNED NULL,
  status ENUM('scheduled','changed','cancelled','completed') NOT NULL DEFAULT 'scheduled',
  updated_at_utc DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
  PRIMARY KEY (id),
  KEY idx_departures_tour_start (tour_id, starts_at_utc),
  CONSTRAINT fk_departures_tour FOREIGN KEY (tour_id) REFERENCES tours(id) ON DELETE RESTRICT
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE tour_bookings (
  id BIGINT UNSIGNED NOT NULL AUTO_INCREMENT,
  booking_code VARCHAR(32) NOT NULL,
  user_id BIGINT UNSIGNED NOT NULL,
  departure_id BIGINT UNSIGNED NOT NULL,
  guest_count SMALLINT UNSIGNED NOT NULL DEFAULT 1,
  total_price_vnd DECIMAL(14,0) NOT NULL,
  status ENUM('pending','confirmed','cancelled','rejected') NOT NULL DEFAULT 'pending',
  booked_at_utc DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
  cancelled_at_utc DATETIME NULL,
  PRIMARY KEY (id),
  UNIQUE KEY uq_booking_code (booking_code),
  KEY idx_booking_user_status (user_id, status),
  KEY idx_booking_departure_status (departure_id, status),
  CONSTRAINT fk_bookings_user FOREIGN KEY (user_id) REFERENCES users(id) ON DELETE RESTRICT,
  CONSTRAINT fk_bookings_departure FOREIGN KEY (departure_id) REFERENCES tour_departures(id) ON DELETE RESTRICT
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- THUAN: managed groups and memberships, assigned separately from bookings
CREATE TABLE tour_groups (
  id BIGINT UNSIGNED NOT NULL AUTO_INCREMENT,
  departure_id BIGINT UNSIGNED NOT NULL,
  name VARCHAR(150) NOT NULL,
  status ENUM('forming','active','completed','cancelled') NOT NULL DEFAULT 'forming',
  created_at_utc DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
  PRIMARY KEY (id),
  KEY idx_groups_departure (departure_id),
  CONSTRAINT fk_groups_departure FOREIGN KEY (departure_id) REFERENCES tour_departures(id) ON DELETE RESTRICT
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE group_members (
  id BIGINT UNSIGNED NOT NULL AUTO_INCREMENT,
  group_id BIGINT UNSIGNED NOT NULL,
  user_id BIGINT UNSIGNED NOT NULL,
  booking_id BIGINT UNSIGNED NULL,
  role ENUM('leader','guide','member') NOT NULL DEFAULT 'member',
  status ENUM('invited','active','left','removed') NOT NULL DEFAULT 'invited',
  joined_at_utc DATETIME NULL,
  created_at_utc DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
  PRIMARY KEY (id),
  UNIQUE KEY uq_members_group_user (group_id, user_id),
  KEY idx_members_user_status (user_id, status),
  KEY idx_members_booking (booking_id),
  CONSTRAINT fk_members_group FOREIGN KEY (group_id) REFERENCES tour_groups(id) ON DELETE RESTRICT,
  CONSTRAINT fk_members_user FOREIGN KEY (user_id) REFERENCES users(id) ON DELETE RESTRICT,
  CONSTRAINT fk_members_booking FOREIGN KEY (booking_id) REFERENCES tour_bookings(id) ON DELETE SET NULL
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- VIET: per-group itinerary, downloadable to SQLite for offline reading
CREATE TABLE itinerary_items (
  id BIGINT UNSIGNED NOT NULL AUTO_INCREMENT,
  group_id BIGINT UNSIGNED NOT NULL,
  title VARCHAR(200) NOT NULL,
  description TEXT NULL,
  location_name VARCHAR(200) NULL,
  latitude DECIMAL(10,7) NULL,
  longitude DECIMAL(10,7) NULL,
  starts_at_utc DATETIME NOT NULL,
  ends_at_utc DATETIME NULL,
  sort_order INT UNSIGNED NOT NULL DEFAULT 0,
  status ENUM('scheduled','updated','cancelled') NOT NULL DEFAULT 'scheduled',
  updated_at_utc DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
  PRIMARY KEY (id),
  KEY idx_itinerary_group_start (group_id, starts_at_utc),
  KEY idx_itinerary_group_updated (group_id, updated_at_utc),
  CONSTRAINT fk_itinerary_group FOREIGN KEY (group_id) REFERENCES tour_groups(id) ON DELETE RESTRICT
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- THIEN: group chat and announcements
CREATE TABLE group_messages (
  id BIGINT UNSIGNED NOT NULL AUTO_INCREMENT,
  group_id BIGINT UNSIGNED NOT NULL,
  sender_id BIGINT UNSIGNED NOT NULL,
  client_msg_id VARCHAR(64) NOT NULL,
  body TEXT NOT NULL,
  created_at_utc DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
  PRIMARY KEY (id),
  UNIQUE KEY uq_group_sender_client_msg (group_id, sender_id, client_msg_id),
  KEY idx_messages_group_id (group_id, id),
  CONSTRAINT fk_messages_group FOREIGN KEY (group_id) REFERENCES tour_groups(id) ON DELETE RESTRICT,
  CONSTRAINT fk_messages_sender FOREIGN KEY (sender_id) REFERENCES users(id) ON DELETE RESTRICT
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE group_announcements (
  id BIGINT UNSIGNED NOT NULL AUTO_INCREMENT,
  group_id BIGINT UNSIGNED NOT NULL,
  author_id BIGINT UNSIGNED NOT NULL,
  title VARCHAR(150) NOT NULL,
  body TEXT NOT NULL,
  category ENUM('general','schedule_change','departure','urgent') NOT NULL DEFAULT 'general',
  related_itinerary_item_id BIGINT UNSIGNED NULL,
  created_at_utc DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
  PRIMARY KEY (id),
  KEY idx_announcements_group_id (group_id, id),
  CONSTRAINT fk_announcements_group FOREIGN KEY (group_id) REFERENCES tour_groups(id) ON DELETE RESTRICT,
  CONSTRAINT fk_announcements_author FOREIGN KEY (author_id) REFERENCES users(id) ON DELETE RESTRICT,
  CONSTRAINT fk_announcements_itinerary FOREIGN KEY (related_itinerary_item_id) REFERENCES itinerary_items(id) ON DELETE SET NULL
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE announcement_ws_outbox (
  announcement_id BIGINT UNSIGNED NOT NULL,
  PRIMARY KEY (announcement_id),
  CONSTRAINT fk_announcement_ws_outbox_announcement FOREIGN KEY (announcement_id)
    REFERENCES group_announcements(id) ON DELETE CASCADE
) ENGINE=InnoDB;

CREATE TABLE announcement_reads (
  announcement_id BIGINT UNSIGNED NOT NULL,
  user_id BIGINT UNSIGNED NOT NULL,
  read_at_utc DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
  PRIMARY KEY (announcement_id, user_id),
  KEY idx_reads_user (user_id),
  CONSTRAINT fk_reads_announcement FOREIGN KEY (announcement_id) REFERENCES group_announcements(id) ON DELETE CASCADE,
  CONSTRAINT fk_reads_user FOREIGN KEY (user_id) REFERENCES users(id) ON DELETE RESTRICT
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- THUAN: QR sessions + GPS validation during attendance
CREATE TABLE checkin_sessions (
  id BIGINT UNSIGNED NOT NULL AUTO_INCREMENT,
  group_id BIGINT UNSIGNED NOT NULL,
  itinerary_item_id BIGINT UNSIGNED NULL,
  created_by BIGINT UNSIGNED NOT NULL,
  qr_token_hash CHAR(64) NOT NULL,
  center_latitude DECIMAL(10,7) NOT NULL,
  center_longitude DECIMAL(10,7) NOT NULL,
  allowed_radius_m INT UNSIGNED NOT NULL,
  starts_at_utc DATETIME NOT NULL,
  expires_at_utc DATETIME NOT NULL,
  status ENUM('open','closed','expired') NOT NULL DEFAULT 'open',
  created_at_utc DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
  PRIMARY KEY (id),
  UNIQUE KEY uq_checkin_qr_token_hash (qr_token_hash),
  KEY idx_checkin_sessions_group (group_id, status),
  CONSTRAINT fk_checkin_sessions_group FOREIGN KEY (group_id) REFERENCES tour_groups(id) ON DELETE RESTRICT,
  CONSTRAINT fk_checkin_sessions_itinerary FOREIGN KEY (itinerary_item_id) REFERENCES itinerary_items(id) ON DELETE SET NULL,
  CONSTRAINT fk_checkin_sessions_creator FOREIGN KEY (created_by) REFERENCES users(id) ON DELETE RESTRICT
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- Only SUCCESSFUL attendance is stored here. Failed attempts may retry.
CREATE TABLE checkin_records (
  id BIGINT UNSIGNED NOT NULL AUTO_INCREMENT,
  session_id BIGINT UNSIGNED NOT NULL,
  user_id BIGINT UNSIGNED NOT NULL,
  latitude DECIMAL(10,7) NOT NULL,
  longitude DECIMAL(10,7) NOT NULL,
  accuracy_m DECIMAL(8,2) NULL,
  measured_at_utc DATETIME NOT NULL,
  distance_m DECIMAL(10,2) NOT NULL,
  checked_at_utc DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
  PRIMARY KEY (id),
  UNIQUE KEY uq_checkin_session_user (session_id, user_id),
  KEY idx_checkin_records_user (user_id),
  CONSTRAINT fk_checkin_records_session FOREIGN KEY (session_id) REFERENCES checkin_sessions(id) ON DELETE RESTRICT,
  CONSTRAINT fk_checkin_records_user FOREIGN KEY (user_id) REFERENCES users(id) ON DELETE RESTRICT
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- THIEN (reminders): per-device reminder preferences / scheduled notifications
-- are stored locally in SQLite, not duplicated in shared MySQL by default.

-- THIEN (Thiện): map and opt-in live location (different member from Thiên/chat).
CREATE TABLE location_shares (
  group_id BIGINT UNSIGNED NOT NULL,
  user_id BIGINT UNSIGNED NOT NULL,
  is_enabled TINYINT(1) NOT NULL DEFAULT 0,
  consent_version BIGINT UNSIGNED NOT NULL DEFAULT 0,
  state_revision BIGINT UNSIGNED NOT NULL DEFAULT 0,
  consent_updated_at_utc DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3),
  PRIMARY KEY (group_id, user_id),
  KEY idx_location_shares_group_enabled (group_id, is_enabled, user_id),
  CONSTRAINT chk_location_shares_is_enabled CHECK (is_enabled IN (0, 1)),
  CONSTRAINT fk_location_shares_membership FOREIGN KEY (group_id, user_id)
    REFERENCES group_members(group_id, user_id) ON DELETE RESTRICT
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE group_locations (
  group_id BIGINT UNSIGNED NOT NULL,
  user_id BIGINT UNSIGNED NOT NULL,
  consent_version BIGINT UNSIGNED NOT NULL DEFAULT 1,
  latitude DECIMAL(10,7) NOT NULL,
  longitude DECIMAL(10,7) NOT NULL,
  accuracy_m DECIMAL(8,2) NULL,
  captured_at_utc DATETIME(3) NOT NULL,
  received_at_utc DATETIME(3) NOT NULL DEFAULT CURRENT_TIMESTAMP(3),
  PRIMARY KEY (group_id, user_id),
  KEY idx_group_locations_captured (group_id, captured_at_utc),
  KEY idx_group_locations_group_received (group_id, received_at_utc),
  CONSTRAINT chk_group_locations_latitude CHECK (latitude >= -90.0000000 AND latitude <= 90.0000000),
  CONSTRAINT chk_group_locations_longitude CHECK (longitude >= -180.0000000 AND longitude <= 180.0000000),
  CONSTRAINT chk_group_locations_accuracy CHECK (accuracy_m IS NULL OR accuracy_m >= 0.00),
  CONSTRAINT chk_group_locations_consent_version CHECK (consent_version >= 1),
  CONSTRAINT fk_group_locations_share FOREIGN KEY (group_id, user_id)
    REFERENCES location_shares(group_id, user_id) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- Transactional coalescing outbox for realtime GPS WebSocket events (PROMPT 06).
-- Stores no coordinates and retains at most one pending row per (group_id, user_id).
CREATE TABLE location_ws_outbox (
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
