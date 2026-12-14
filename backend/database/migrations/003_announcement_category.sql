-- Run once on the previous shared schema after backing up the database.
-- Do not run on the updated fresh-install schema or legacy migrations 000/001.
-- Check SHOW COLUMNS FROM group_announcements LIKE 'category' before running.
ALTER TABLE group_announcements
  ADD COLUMN category ENUM('general','schedule_change','departure','urgent')
  NOT NULL DEFAULT 'general' AFTER body;
