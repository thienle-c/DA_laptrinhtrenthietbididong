-- Rollback cho Migration 004 (an toan, khong lam mat du lieu trong bang hien huu).
-- Chi go bo cac CHECK constraint va chi muc do 004_gps_location_hardening.sql them vao.
--
-- CANH BAO MAT DU LIEU:
-- - Script nay KHONG xoa bang location_shares / group_locations nen du lieu GPS duoc giu nguyen.
-- - Neu truoc khi chay 004 database CHUA co hai bang nay va ban muon xoa hoan toan hai bang GPS,
--   viec chay thu cong:
--       DROP TABLE IF EXISTS group_locations;
--       DROP TABLE IF EXISTS location_shares;
--   SE XOA VINH VIEN toan bo trang thai dong y chia se va toa do GPS da phat sinh.

ALTER TABLE group_locations
  DROP CHECK chk_group_locations_latitude,
  DROP CHECK chk_group_locations_longitude,
  DROP CHECK chk_group_locations_accuracy,
  DROP INDEX idx_group_locations_group_received;

ALTER TABLE location_shares
  DROP CHECK chk_location_shares_is_enabled,
  DROP INDEX idx_location_shares_group_enabled;
