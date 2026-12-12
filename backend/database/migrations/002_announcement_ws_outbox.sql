-- Apply to the selected CMP177 database after group_announcements exists.
-- This migration does not enqueue historical announcements.
CREATE TABLE IF NOT EXISTS announcement_ws_outbox (
    announcement_id BIGINT UNSIGNED NOT NULL,
    PRIMARY KEY (announcement_id),
    CONSTRAINT fk_announcement_ws_outbox_announcement
        FOREIGN KEY (announcement_id) REFERENCES group_announcements(id) ON DELETE CASCADE
) ENGINE=InnoDB;
