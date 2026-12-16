<?php
declare(strict_types=1);

/**
 * Kiem thu SQL tu dong cho Prompt 02 + Prompt 02.1 (Database GPS - Thien).
 * Chi chay tren database kiem thu co lap co ten bat dau bang `cmp177_gps_test_`.
 * Tuyet doi khong chay tren database dung chung `cmp177_tour_manager`.
 */

$host = getenv('CMP177_DB_HOST') ?: '127.0.0.1';
$port = (int) (getenv('CMP177_DB_PORT') ?: 3307);
$dbName = getenv('CMP177_DB_NAME') ?: '';
$user = getenv('CMP177_DB_USER') ?: 'root';
$pass = getenv('CMP177_DB_PASS');
if ($pass === false) {
    $pass = '';
}

if (!preg_match('/^cmp177_gps_test_[a-f0-9]{8}$/', $dbName)) {
    fwrite(STDERR, "ERROR: CMP177_DB_NAME phai co dang cmp177_gps_test_<8 hex> de bao ve DB dung chung.\n");
    exit(1);
}

$rootDir = dirname(__DIR__, 2);
$schemaPath = $rootDir . '/backend/database/schema/00_cmp177_full_schema.sql';
$migration004Path = $rootDir . '/backend/database/migrations/004_gps_location_hardening.sql';
$migration005Path = $rootDir . '/backend/database/migrations/005_gps_location_review_fixes.sql';
$rollback004Path = $rootDir . '/backend/database/migrations/004_gps_location_hardening_rollback.sql';
$rollback005Path = $rootDir . '/backend/database/migrations/005_gps_location_review_fixes_rollback.sql';

$results = [];
$passCount = 0;
$failCount = 0;

function recordResult(array &$results, int &$passCount, int &$failCount, int $id, string $name, bool $ok, string $detail = ''): void
{
    $status = $ok ? 'PASS' : 'FAIL';
    if ($ok) {
        $passCount++;
    } else {
        $failCount++;
    }
    $results[] = [$id, $name, $status, $detail];
    echo sprintf("[%02d] %-4s %s%s\n", $id, $status, $name, $detail !== '' ? " — {$detail}" : '');
}

function expectSqlFailure(PDO $pdo, string $sql, array $params = []): ?string
{
    try {
        $stmt = $pdo->prepare($sql);
        $stmt->execute($params);
        return null;
    } catch (PDOException $e) {
        return $e->getMessage();
    }
}

/**
 * Thuc thi file SQL co ho tro DELIMITER (vi du stored procedure trong migration 005).
 */
function runSqlScript(PDO $pdo, string $sql): void
{
    $delimiter = ';';
    $buffer = '';
    $lines = preg_split('/\r?\n/', $sql) ?: [];

    foreach ($lines as $line) {
        $trimmed = trim($line);
        if ($trimmed === '' || str_starts_with($trimmed, '--')) {
            continue;
        }
        if (preg_match('/^DELIMITER\s+(\S+)$/i', $trimmed, $m)) {
            $delimiter = $m[1];
            continue;
        }
        $buffer .= $line . "\n";
        if (str_ends_with(rtrim($buffer), $delimiter)) {
            $stmt = substr(rtrim($buffer), 0, -strlen($delimiter));
            $stmt = trim($stmt);
            if ($stmt !== '') {
                $pdo->exec($stmt);
            }
            $buffer = '';
        }
    }
    $remaining = trim($buffer);
    if ($remaining !== '') {
        $pdo->exec($remaining);
    }
}

/**
 * Tao schema mo phong trang thai TRUOC Migration 004 tu 00_cmp177_full_schema.sql.
 */
function buildPre004Schema(string $fullSchema, string $targetDb): string
{
    $sql = str_replace('cmp177_tour_manager', $targetDb, $fullSchema);
    $sql = preg_replace(
        '/-- THIEN \(Thiện\):.*$/s',
        <<<'SQL'
-- THIEN (Thiện): pre-004 legacy GPS tables for upgrade testing
CREATE TABLE location_shares (
  group_id BIGINT UNSIGNED NOT NULL,
  user_id BIGINT UNSIGNED NOT NULL,
  is_enabled TINYINT(1) NOT NULL DEFAULT 0,
  consent_updated_at_utc DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
  PRIMARY KEY (group_id, user_id),
  CONSTRAINT fk_location_shares_membership FOREIGN KEY (group_id, user_id)
    REFERENCES group_members(group_id, user_id) ON DELETE RESTRICT
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE group_locations (
  group_id BIGINT UNSIGNED NOT NULL,
  user_id BIGINT UNSIGNED NOT NULL,
  latitude DECIMAL(10,7) NOT NULL,
  longitude DECIMAL(10,7) NOT NULL,
  accuracy_m DECIMAL(8,2) NULL,
  captured_at_utc DATETIME NOT NULL,
  received_at_utc DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
  PRIMARY KEY (group_id, user_id),
  KEY idx_group_locations_captured (group_id, captured_at_utc),
  CONSTRAINT fk_group_locations_share FOREIGN KEY (group_id, user_id)
    REFERENCES location_shares(group_id, user_id) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;
SQL,
        $sql
    ) ?? $sql;
    return $sql;
}

/**
 * Bat chia se idempotent trong transaction: chi tang consent_version khi chuyen 0 -> 1.
 * Neu dang bat (is_enabled = 1), giu nguyen consent_version va consent_updated_at_utc.
 *
 * @return array{is_enabled:int, consent_version:int, consent_updated_at_utc:string}
 */
function enableSharingTx(PDO $pdo, int $groupId, int $userId): array
{
    $pdo->beginTransaction();
    try {
        $stmt = $pdo->prepare(
            "SELECT is_enabled, consent_version, consent_updated_at_utc
             FROM location_shares
             WHERE group_id = :g AND user_id = :u
             FOR UPDATE"
        );
        $stmt->execute([':g' => $groupId, ':u' => $userId]);
        $row = $stmt->fetch();

        if ($row === false) {
            $ins = $pdo->prepare(
                "INSERT INTO location_shares (group_id, user_id, is_enabled, consent_version, consent_updated_at_utc)
                 VALUES (:g, :u, 1, 1, UTC_TIMESTAMP(3))"
            );
            $ins->execute([':g' => $groupId, ':u' => $userId]);
        } elseif ((int) $row['is_enabled'] === 0) {
            $upd = $pdo->prepare(
                "UPDATE location_shares
                 SET is_enabled = 1,
                     consent_version = consent_version + 1,
                     consent_updated_at_utc = UTC_TIMESTAMP(3)
                 WHERE group_id = :g AND user_id = :u"
            );
            $upd->execute([':g' => $groupId, ':u' => $userId]);
            $del = $pdo->prepare("DELETE FROM group_locations WHERE group_id = :g AND user_id = :u");
            $del->execute([':g' => $groupId, ':u' => $userId]);
        }
        // Neu is_enabled == 1: no-op, khong lam mat hieu luc phien hien tai.

        $stmt->execute([':g' => $groupId, ':u' => $userId]);
        $final = $stmt->fetch();
        $pdo->commit();
        return [
            'is_enabled' => (int) $final['is_enabled'],
            'consent_version' => (int) $final['consent_version'],
            'consent_updated_at_utc' => (string) $final['consent_updated_at_utc'],
        ];
    } catch (Throwable $e) {
        if ($pdo->inTransaction()) {
            $pdo->rollBack();
        }
        throw $e;
    }
}

/**
 * Tat chia se trong transaction: set is_enabled = 0 va xoa ngay toa do.
 */
function disableSharingTx(PDO $pdo, int $groupId, int $userId): void
{
    $pdo->beginTransaction();
    try {
        $stmt = $pdo->prepare(
            "INSERT INTO location_shares (group_id, user_id, is_enabled, consent_version, consent_updated_at_utc)
             VALUES (:g, :u, 0, 0, UTC_TIMESTAMP(3))
             ON DUPLICATE KEY UPDATE
               is_enabled = 0,
               consent_updated_at_utc = UTC_TIMESTAMP(3)"
        );
        $stmt->execute([':g' => $groupId, ':u' => $userId]);
        $del = $pdo->prepare("DELETE FROM group_locations WHERE group_id = :g AND user_id = :u");
        $del->execute([':g' => $groupId, ':u' => $userId]);
        $pdo->commit();
    } catch (Throwable $e) {
        if ($pdo->inTransaction()) {
            $pdo->rollBack();
        }
        throw $e;
    }
}

/**
 * Ghi toa do GPS trong transaction co khoa FOR UPDATE tren location_shares
 * de tranh race condition voi tat chia se va chan goi tu phien cu.
 */
function upsertLocationTx(
    PDO $pdo,
    int $groupId,
    int $userId,
    int $expectedConsentVersion,
    string $lat,
    string $lng,
    string $acc,
    string $capturedAtUtc
): bool {
    $pdo->beginTransaction();
    try {
        $check = $pdo->prepare(
            "SELECT ls.is_enabled, ls.consent_version, ls.consent_updated_at_utc, gm.status AS member_status
             FROM location_shares ls
             INNER JOIN group_members gm
               ON gm.group_id = ls.group_id AND gm.user_id = ls.user_id
             WHERE ls.group_id = :g AND ls.user_id = :u
             FOR UPDATE"
        );
        $check->execute([':g' => $groupId, ':u' => $userId]);
        $share = $check->fetch();

        if (
            $share === false
            || $share['member_status'] !== 'active'
            || (int) $share['is_enabled'] !== 1
            || (int) $share['consent_version'] !== $expectedConsentVersion
            || $capturedAtUtc < (string) $share['consent_updated_at_utc']
        ) {
            $pdo->rollBack();
            return false;
        }

        // UPSERT chi cap nhat khi captured_at_utc MOI HON THUC SU (>), khong lam moi khi trung timestamp.
        $upsert = $pdo->prepare(
            "INSERT INTO group_locations (
               group_id, user_id, consent_version, latitude, longitude, accuracy_m, captured_at_utc, received_at_utc
             )
             VALUES (
               :group_id, :user_id, :consent_version, :lat, :lng, :acc, :captured_at, UTC_TIMESTAMP(3)
             )
             AS new_loc
             ON DUPLICATE KEY UPDATE
               consent_version = IF(
                 new_loc.consent_version > group_locations.consent_version
                 OR new_loc.captured_at_utc > group_locations.captured_at_utc,
                 new_loc.consent_version,
                 group_locations.consent_version
               ),
               latitude = IF(
                 new_loc.consent_version > group_locations.consent_version
                 OR new_loc.captured_at_utc > group_locations.captured_at_utc,
                 new_loc.latitude,
                 group_locations.latitude
               ),
               longitude = IF(
                 new_loc.consent_version > group_locations.consent_version
                 OR new_loc.captured_at_utc > group_locations.captured_at_utc,
                 new_loc.longitude,
                 group_locations.longitude
               ),
               accuracy_m = IF(
                 new_loc.consent_version > group_locations.consent_version
                 OR new_loc.captured_at_utc > group_locations.captured_at_utc,
                 new_loc.accuracy_m,
                 group_locations.accuracy_m
               ),
               received_at_utc = IF(
                 new_loc.consent_version > group_locations.consent_version
                 OR new_loc.captured_at_utc > group_locations.captured_at_utc,
                 new_loc.received_at_utc,
                 group_locations.received_at_utc
               ),
               captured_at_utc = IF(
                 new_loc.consent_version > group_locations.consent_version
                 OR new_loc.captured_at_utc > group_locations.captured_at_utc,
                 new_loc.captured_at_utc,
                 group_locations.captured_at_utc
               )"
        );
        $upsert->execute([
            ':group_id' => $groupId,
            ':user_id' => $userId,
            ':consent_version' => $expectedConsentVersion,
            ':lat' => $lat,
            ':lng' => $lng,
            ':acc' => $acc,
            ':captured_at' => $capturedAtUtc,
        ]);
        $pdo->commit();
        return true;
    } catch (Throwable $e) {
        if ($pdo->inTransaction()) {
            $pdo->rollBack();
        }
        throw $e;
    }
}

$partialDbName = $dbName . '_p';
$freshDbName = $dbName . '_f';

try {
    $adminPdo = new PDO(
        sprintf('mysql:host=%s;port=%d;charset=utf8mb4', $host, $port),
        $user,
        $pass,
        [
            PDO::ATTR_ERRMODE => PDO::ERRMODE_EXCEPTION,
            PDO::ATTR_DEFAULT_FETCH_MODE => PDO::FETCH_ASSOC,
        ]
    );
    $version = (string) $adminPdo->query('SELECT VERSION()')->fetchColumn();
    echo "MySQL test server version: {$version}\n";
    echo "Isolated test database: {$dbName}\n\n";

    $fullSchema = file_get_contents($schemaPath);
    $migration004Sql = file_get_contents($migration004Path);
    $migration005Sql = file_get_contents($migration005Path);
    $rollback004Sql = file_get_contents($rollback004Path);
    $rollback005Sql = file_get_contents($rollback005Path);
    if ($fullSchema === false || $migration004Sql === false || $migration005Sql === false || $rollback004Sql === false || $rollback005Sql === false) {
        throw new RuntimeException('Khong doc duoc tep SQL schema/migration/rollback.');
    }

    // Khoi tao DB kiem thu chinh o trang thai TRUOC 004.
    $adminPdo->exec("DROP DATABASE IF EXISTS `{$dbName}`");
    runSqlScript($adminPdo, buildPre004Schema($fullSchema, $dbName));

    $pdo = new PDO(
        sprintf('mysql:host=%s;port=%d;dbname=%s;charset=utf8mb4', $host, $port, $dbName),
        $user,
        $pass,
        [
            PDO::ATTR_ERRMODE => PDO::ERRMODE_EXCEPTION,
            PDO::ATTR_DEFAULT_FETCH_MODE => PDO::FETCH_ASSOC,
            PDO::ATTR_EMULATE_PREPARES => false,
        ]
    );
    $pdo->exec("SET time_zone = '+00:00'");

    // Nap du lieu mau cho cac bang dung chung (Tam, Thuan, Viet).
    $pdo->exec("
        INSERT INTO users (id, full_name, email, password_hash) VALUES
          (1, 'Leader A', 'leader.a@test.local', 'hash_1'),
          (2, 'Member A1', 'member.a1@test.local', 'hash_2'),
          (3, 'Member A2', 'member.a2@test.local', 'hash_3'),
          (4, 'Outsider B', 'outsider.b@test.local', 'hash_4'),
          (5, 'Booked Only', 'booked@test.local', 'hash_5');

        INSERT INTO tours (id, title, destination, duration_days, price_vnd, status) VALUES
          (1, 'Tour Da Lat', 'Da Lat', 3, 2500000, 'published');

        INSERT INTO tour_departures (id, tour_id, starts_at_utc, status) VALUES
          (1, 1, '2026-12-20 00:00:00', 'scheduled');

        INSERT INTO tour_bookings (id, booking_code, user_id, departure_id, total_price_vnd, status) VALUES
          (1, 'BK-TEST-005', 5, 1, 2500000, 'confirmed');

        INSERT INTO tour_groups (id, departure_id, name, status) VALUES
          (10, 1, 'Doan A', 'active'),
          (20, 1, 'Doan B', 'active');

        INSERT INTO group_members (group_id, user_id, role, status, joined_at_utc) VALUES
          (10, 1, 'leader', 'active', UTC_TIMESTAMP()),
          (10, 2, 'member', 'active', UTC_TIMESTAMP()),
          (10, 3, 'member', 'active', UTC_TIMESTAMP()),
          (20, 4, 'leader', 'active', UTC_TIMESTAMP());
    ");

    // 01. Migration 004 + 005 chay thanh cong tren schema pre-004.
    runSqlScript($pdo, $migration004Sql);
    runSqlScript($pdo, $migration005Sql);
    $checkCount = (int) $pdo->query("
        SELECT COUNT(*) FROM information_schema.TABLE_CONSTRAINTS
        WHERE TABLE_SCHEMA = DATABASE()
          AND TABLE_NAME IN ('location_shares', 'group_locations')
          AND CONSTRAINT_TYPE = 'CHECK'
    ")->fetchColumn();
    $dtPrec = (int) $pdo->query("
        SELECT DATETIME_PRECISION FROM information_schema.COLUMNS
        WHERE TABLE_SCHEMA = DATABASE()
          AND TABLE_NAME = 'group_locations'
          AND COLUMN_NAME = 'captured_at_utc'
    ")->fetchColumn();
    recordResult($results, $passCount, $failCount, 1, 'Migration 004 + 005 chay thanh cong', $checkCount === 5 && $dtPrec === 3, "CHECK={$checkCount}, DATETIME_PRECISION={$dtPrec}");

    // 02. Khoa chinh hoat dong dung.
    $pdo->exec("INSERT INTO location_shares (group_id, user_id) VALUES (10, 1)");
    $dupShareErr = expectSqlFailure($pdo, "INSERT INTO location_shares (group_id, user_id) VALUES (10, 1)");
    recordResult($results, $passCount, $failCount, 2, 'Khoa chinh location_shares (group_id, user_id)', $dupShareErr !== null, 'Chan ban ghi trung PK');

    // 03. Khoa ngoai hoat dong dung.
    $fkMemberErr = expectSqlFailure($pdo, "INSERT INTO location_shares (group_id, user_id, is_enabled) VALUES (10, 5, 1)");
    $fkShareErr = expectSqlFailure($pdo, "
        INSERT INTO group_locations (group_id, user_id, consent_version, latitude, longitude, accuracy_m, captured_at_utc)
        VALUES (10, 2, 1, 10.8017000, 106.7145000, 10.0, UTC_TIMESTAMP(3))
    ");
    recordResult($results, $passCount, $failCount, 3, 'Khoa ngoai fk_location_shares_membership va fk_group_locations_share', $fkMemberErr !== null && $fkShareErr !== null, 'Chan user chi dat tour & chan toa do mo coi');

    // 04. Khong tao nhieu ban ghi vi tri cho cung thanh vien trong cung doan.
    $s1 = enableSharingTx($pdo, 10, 1);
    $now1 = (string) $pdo->query("SELECT DATE_FORMAT(UTC_TIMESTAMP(3), '%Y-%m-%d %H:%i:%s.%f')")->fetchColumn();
    $now1 = substr($now1, 0, 23);
    $okIns = upsertLocationTx($pdo, 10, 1, $s1['consent_version'], '10.8017000', '106.7145000', '8.50', $now1);
    $dupLocErr = expectSqlFailure($pdo, "
        INSERT INTO group_locations (group_id, user_id, consent_version, latitude, longitude, accuracy_m, captured_at_utc)
        VALUES (10, 1, 1, 10.8020000, 106.7150000, 9.00, UTC_TIMESTAMP(3))
    ");
    recordResult($results, $passCount, $failCount, 4, 'Khong tao nhieu ban ghi vi tri cung thanh vien/doan', $okIns && $dupLocErr !== null, 'PK (group_id, user_id) tren group_locations');

    // 05. Khong chap nhan toa do ngoai pham vi, accuracy am, is_enabled ngoai 0/1, consent_version=0.
    $badLatErr = expectSqlFailure($pdo, "UPDATE group_locations SET latitude = 91.0000000 WHERE group_id = 10 AND user_id = 1");
    $badLngErr = expectSqlFailure($pdo, "UPDATE group_locations SET longitude = -181.0000000 WHERE group_id = 10 AND user_id = 1");
    $badAccErr = expectSqlFailure($pdo, "UPDATE group_locations SET accuracy_m = -1.00 WHERE group_id = 10 AND user_id = 1");
    $badFlagErr = expectSqlFailure($pdo, "UPDATE location_shares SET is_enabled = 2 WHERE group_id = 10 AND user_id = 1");
    $badVerErr = expectSqlFailure($pdo, "UPDATE group_locations SET consent_version = 0 WHERE group_id = 10 AND user_id = 1");
    recordResult($results, $passCount, $failCount, 5, 'CHECK constraint toa do, accuracy, is_enabled va consent_version', $badLatErr !== null && $badLngErr !== null && $badAccErr !== null && $badFlagErr !== null && $badVerErr !== null, 'Chan ca 5 truong hop vi pham CHECK');

    // 06. Trang thai chia se mac dinh la tat (0) va consent_version = 0.
    $pdo->exec("INSERT INTO location_shares (group_id, user_id) VALUES (10, 2)");
    $defRow = $pdo->query("SELECT is_enabled, consent_version FROM location_shares WHERE group_id = 10 AND user_id = 2")->fetch();
    recordResult($results, $passCount, $failCount, 6, 'Trang thai chia se mac dinh la tat', (int) $defRow['is_enabled'] === 0 && (int) $defRow['consent_version'] === 0, "is_enabled=0, consent_version=0");

    // 07. Cap nhat vi tri moi nhat.
    usleep(20000); // 20ms de dam bao captured_at_utc moi hon thuc su.
    $now2 = substr((string) $pdo->query("SELECT DATE_FORMAT(UTC_TIMESTAMP(3), '%Y-%m-%d %H:%i:%s.%f')")->fetchColumn(), 0, 23);
    $ok7 = upsertLocationTx($pdo, 10, 1, $s1['consent_version'], '10.8055000', '106.7188000', '6.25', $now2);
    $row7 = $pdo->query("SELECT latitude, captured_at_utc, received_at_utc FROM group_locations WHERE group_id = 10 AND user_id = 1")->fetch();
    recordResult($results, $passCount, $failCount, 7, 'Cap nhat vi tri moi nhat', $ok7 && $row7['latitude'] === '10.8055000', "lat={$row7['latitude']}, captured={$row7['captured_at_utc']}");

    // 08. Khong de vi tri cu ghi de vi tri moi.
    $ok8Call = upsertLocationTx($pdo, 10, 1, $s1['consent_version'], '10.7000000', '106.6000000', '50.00', $now1);
    $row8 = $pdo->query("SELECT latitude, captured_at_utc, received_at_utc FROM group_locations WHERE group_id = 10 AND user_id = 1")->fetch();
    recordResult($results, $passCount, $failCount, 8, 'Khong de vi tri cu ghi de vi tri moi', $ok8Call && $row8['latitude'] === '10.8055000' && $row8['captured_at_utc'] === $row7['captured_at_utc'], "Giu nguyen lat={$row8['latitude']}");

    // Truy van vi tri truc tiep cuoi cung (kiem tra ca received_at_utc, captured_at_utc, future skew, consent_version).
    $liveQuerySql = "
        SELECT gm.group_id, gm.user_id, u.full_name, gm.role,
               ls.consent_version,
               gl.latitude, gl.longitude, gl.accuracy_m,
               gl.captured_at_utc, gl.received_at_utc
        FROM location_shares ls
        INNER JOIN group_members gm
          ON gm.group_id = ls.group_id AND gm.user_id = ls.user_id
        INNER JOIN tour_groups tg
          ON tg.id = gm.group_id
        INNER JOIN users u
          ON u.id = gm.user_id
        INNER JOIN group_locations gl
          ON gl.group_id = ls.group_id AND gl.user_id = ls.user_id
        WHERE ls.group_id = :group_id
          AND ls.is_enabled = 1
          AND gm.status = 'active'
          AND tg.status = 'active'
          AND u.status = 'active'
          AND gl.consent_version = ls.consent_version
          AND gl.captured_at_utc >= ls.consent_updated_at_utc
          AND gl.received_at_utc >= ls.consent_updated_at_utc
          AND gl.received_at_utc >= UTC_TIMESTAMP(3) - INTERVAL :ttl_received SECOND
          AND gl.captured_at_utc >= UTC_TIMESTAMP(3) - INTERVAL :ttl_captured SECOND
          AND gl.captured_at_utc <= UTC_TIMESTAMP(3) + INTERVAL :max_future_skew SECOND
        ORDER BY FIELD(gm.role, 'leader', 'guide', 'member'), gl.received_at_utc DESC
    ";
    $liveStmt = $pdo->prepare($liveQuerySql);
    $fetchLive = static function (int $groupId, int $ttl = 180, int $skew = 60) use ($liveStmt): array {
        $liveStmt->execute([
            ':group_id' => $groupId,
            ':ttl_received' => $ttl,
            ':ttl_captured' => $ttl,
            ':max_future_skew' => $skew,
        ]);
        return $liveStmt->fetchAll();
    };

    // 09. Truy van thanh vien dang chia se trong mot doan.
    $s2 = enableSharingTx($pdo, 10, 2);
    usleep(10000);
    $nowU2 = substr((string) $pdo->query("SELECT DATE_FORMAT(UTC_TIMESTAMP(3), '%Y-%m-%d %H:%i:%s.%f')")->fetchColumn(), 0, 23);
    upsertLocationTx($pdo, 10, 2, $s2['consent_version'], '10.8033000', '106.7166000', '12.00', $nowU2);
    $live9 = $fetchLive(10);
    recordResult($results, $passCount, $failCount, 9, 'Truy van thanh vien dang chia se trong doan A', count($live9) === 2 && (int) $live9[0]['user_id'] === 1 && $live9[0]['role'] === 'leader', 'Tra ve 2 thanh vien (leader truoc, member sau)');

    // 10. Khong tra ve vi tri cua nguoi da tat chia se.
    disableSharingTx($pdo, 10, 2);
    $liveIds10 = array_map(static fn(array $r): int => (int) $r['user_id'], $fetchLive(10));
    recordResult($results, $passCount, $failCount, 10, 'Khong tra ve vi tri nguoi da tat chia se', $liveIds10 === [1], 'Chi con user_id=1');

    // 11. Khong tra ve vi tri qua han (received_at_utc cu hon TTL).
    $pdo->exec("
        INSERT INTO location_shares (group_id, user_id, is_enabled, consent_version, consent_updated_at_utc)
        VALUES (10, 3, 1, 1, UTC_TIMESTAMP(3) - INTERVAL 600 SECOND);
        INSERT INTO group_locations (group_id, user_id, consent_version, latitude, longitude, accuracy_m, captured_at_utc, received_at_utc)
        VALUES (10, 3, 1, 10.8099000, 106.7199000, 15.00, UTC_TIMESTAMP(3) - INTERVAL 400 SECOND, UTC_TIMESTAMP(3) - INTERVAL 400 SECOND);
    ");
    $liveIds11 = array_map(static fn(array $r): int => (int) $r['user_id'], $fetchLive(10));
    recordResult($results, $passCount, $failCount, 11, 'Khong tra ve vi tri qua han (received_at_utc > 180s)', $liveIds11 === [1], 'Loai bo user_id=3');

    // 12. Khong tron du lieu vi tri giua hai doan.
    $s4 = enableSharingTx($pdo, 20, 4);
    usleep(10000);
    $nowU4 = substr((string) $pdo->query("SELECT DATE_FORMAT(UTC_TIMESTAMP(3), '%Y-%m-%d %H:%i:%s.%f')")->fetchColumn(), 0, 23);
    upsertLocationTx($pdo, 20, 4, $s4['consent_version'], '11.9404000', '108.4583000', '9.00', $nowU4);
    $liveIds12A = array_map(static fn(array $r): int => (int) $r['user_id'], $fetchLive(10));
    $liveIds12B = array_map(static fn(array $r): int => (int) $r['user_id'], $fetchLive(20));
    recordResult($results, $passCount, $failCount, 12, 'Khong tron du lieu vi tri giua doan A va doan B', $liveIds12A === [1] && $liveIds12B === [4], 'Doan A=[1], Doan B=[4]');

    // 13. Xu ly quan he khi thanh vien roi doan.
    $pdo->exec("UPDATE group_members SET status = 'left' WHERE group_id = 10 AND user_id = 1");
    $live13 = $fetchLive(10);
    recordResult($results, $passCount, $failCount, 13, 'Thanh vien roi doan (status=left) ngung hien thi vi tri', count($live13) === 0, 'Doan A tra ve 0 ban ghi');

    // 14. Bat lai chia se khong lam xuat hien vi tri cu.
    enableSharingTx($pdo, 10, 2);
    // Phuc hoi status user 1 de phuc vu cac bai test 17-23.
    $pdo->exec("UPDATE group_members SET status = 'active' WHERE group_id = 10 AND user_id = 1");
    $liveIds14 = array_map(static fn(array $r): int => (int) $r['user_id'], $fetchLive(10));
    recordResult($results, $passCount, $failCount, 14, 'Bat lai chia se khong lam xuat hien vi tri cu', $liveIds14 === [1], 'User 2 bat lai khong lo toa do cu');

    // 15. Cac bang nghiep vu cu khong bi anh huong.
    $tableCount = (int) $pdo->query("SELECT COUNT(*) FROM information_schema.TABLES WHERE TABLE_SCHEMA = DATABASE() AND TABLE_TYPE = 'BASE TABLE'")->fetchColumn();
    $fkCount = (int) $pdo->query("SELECT COUNT(*) FROM information_schema.REFERENTIAL_CONSTRAINTS WHERE CONSTRAINT_SCHEMA = DATABASE()")->fetchColumn();
    recordResult($results, $passCount, $failCount, 15, 'Cac bang nghiep vu cu khong bi anh huong', $tableCount === 16 && $fkCount === 24, "tables={$tableCount}, fks={$fkCount}");

    // --- 9 BAI KIEM THU BO SUNG (PROMPT 02.1) ---

    // 17. FIX 01: GPS cu vua duoc may chu nhan (captured_at_utc qua han 400s, received_at_utc moi tinh).
    $pdo->exec("
        UPDATE location_shares SET is_enabled = 1, consent_version = 1, consent_updated_at_utc = UTC_TIMESTAMP(3) - INTERVAL 600 SECOND
        WHERE group_id = 10 AND user_id = 3;
        UPDATE group_locations
        SET consent_version = 1,
            captured_at_utc = UTC_TIMESTAMP(3) - INTERVAL 400 SECOND,
            received_at_utc = UTC_TIMESTAMP(3)
        WHERE group_id = 10 AND user_id = 3;
    ");
    $liveIds17 = array_map(static fn(array $r): int => (int) $r['user_id'], $fetchLive(10));
    recordResult($results, $passCount, $failCount, 17, '[FIX 01] GPS cu (captured>180s) vua duoc server nhan khong hien thi', !in_array(3, $liveIds17, true), 'Loai bo user_id=3 du received_at_utc vua moi');

    // 18. FIX 02: GPS trung timestamp khong ghi de toa do va khong lam moi received_at_utc.
    $before18 = $pdo->query("SELECT latitude, captured_at_utc, received_at_utc FROM group_locations WHERE group_id = 10 AND user_id = 1")->fetch();
    usleep(50000); // Cho 50ms de neu co cap nhat received_at_utc thi gia tri se khac.
    upsertLocationTx($pdo, 10, 1, $s1['consent_version'], '10.9999000', '106.9999000', '1.00', (string) $before18['captured_at_utc']);
    $after18 = $pdo->query("SELECT latitude, captured_at_utc, received_at_utc FROM group_locations WHERE group_id = 10 AND user_id = 1")->fetch();
    $ok18 = $after18['latitude'] === $before18['latitude'] && $after18['received_at_utc'] === $before18['received_at_utc'];
    recordResult($results, $passCount, $failCount, 18, '[FIX 02] GPS trung timestamp khong lam moi received_at_utc', $ok18, "received_at_utc giu nguyen={$after18['received_at_utc']}");

    // 19. FIX 01: GPS co thoi gian tuong lai bat hop ly (+600s) bi loai khoi truy van truc tiep.
    $pdo->exec("
        UPDATE group_locations
        SET captured_at_utc = UTC_TIMESTAMP(3) + INTERVAL 600 SECOND,
            received_at_utc = UTC_TIMESTAMP(3)
        WHERE group_id = 10 AND user_id = 3;
    ");
    $liveIds19 = array_map(static fn(array $r): int => (int) $r['user_id'], $fetchLive(10));
    recordResult($results, $passCount, $failCount, 19, '[FIX 01] GPS thoi gian tuong lai bat hop ly (+600s) khong hien thi', !in_array(3, $liveIds19, true), 'Bi chan boi nguong max_future_skew=60s');

    // 20. FIX 04: GPS tu phien chia se cu den muon bi tu choi boi consent_version.
    $oldVer = $s1['consent_version'];
    disableSharingTx($pdo, 10, 1);
    $newSession = enableSharingTx($pdo, 10, 1);
    usleep(10000);
    $lateTime = substr((string) $pdo->query("SELECT DATE_FORMAT(UTC_TIMESTAMP(3), '%Y-%m-%d %H:%i:%s.%f')")->fetchColumn(), 0, 23);
    $staleAccepted = upsertLocationTx($pdo, 10, 1, $oldVer, '10.8001000', '106.7001000', '10.00', $lateTime);
    $row20 = $pdo->query("SELECT COUNT(*) FROM group_locations WHERE group_id = 10 AND user_id = 1")->fetchColumn();
    recordResult($results, $passCount, $failCount, 20, '[FIX 04] GPS tu phien chia se cu den muon bi tu choi', !$staleAccepted && (int) $row20 === 0 && $newSession['consent_version'] === $oldVer + 1, "oldVer={$oldVer}, newVer={$newSession['consent_version']}, rejected=true");

    // 21. FIX 03 + 04: Bat/tat chia se nhieu lan trong cung mot giay.
    $vStart = $newSession['consent_version'];
    $tStart = $newSession['consent_updated_at_utc'];
    disableSharingTx($pdo, 10, 1);
    usleep(5000); // 5ms (cung 1 giay)
    $vNext = enableSharingTx($pdo, 10, 1);
    $ok21 = $vNext['consent_version'] === $vStart + 1 && $vNext['consent_updated_at_utc'] > $tStart;
    recordResult($results, $passCount, $failCount, 21, '[FIX 03/04] Bat/tat chia se trong cung 1 giay tang version & ms', $ok21, "v{$vStart} ({$tStart}) -> v{$vNext['consent_version']} ({$vNext['consent_updated_at_utc']})");

    // 22. FIX 04: Bat chia se lap lai khi dang bat khong lam mat hieu luc phien hien tai.
    usleep(10000);
    $tLive22 = substr((string) $pdo->query("SELECT DATE_FORMAT(UTC_TIMESTAMP(3), '%Y-%m-%d %H:%i:%s.%f')")->fetchColumn(), 0, 23);
    upsertLocationTx($pdo, 10, 1, $vNext['consent_version'], '10.8066000', '106.7177000', '7.00', $tLive22);
    usleep(10000);
    $repeatedEnable = enableSharingTx($pdo, 10, 1);
    $liveIds22 = array_map(static fn(array $r): int => (int) $r['user_id'], $fetchLive(10));
    $ok22 = $repeatedEnable['consent_version'] === $vNext['consent_version']
        && $repeatedEnable['consent_updated_at_utc'] === $vNext['consent_updated_at_utc']
        && in_array(1, $liveIds22, true);
    recordResult($results, $passCount, $failCount, 22, '[FIX 04] Bat chia se lap lai giu nguyen phien hien tai', $ok22, "Giu nguyen v{$repeatedEnable['consent_version']} va toa do van live");

    // 23. FIX 04: Thanh vien roi doan roi tham gia lai khong tu khoi phuc quyen chia se cu.
    // Quy trinh roi doan: cap nhat group_members.status = 'left' va goi disableSharingTx.
    $pdo->exec("UPDATE group_members SET status = 'left' WHERE group_id = 10 AND user_id = 1");
    disableSharingTx($pdo, 10, 1);
    // Thanh vien tham gia lai doan:
    $pdo->exec("UPDATE group_members SET status = 'active' WHERE group_id = 10 AND user_id = 1");
    $rejoinShare = $pdo->query("SELECT is_enabled FROM location_shares WHERE group_id = 10 AND user_id = 1")->fetchColumn();
    $liveIds23 = array_map(static fn(array $r): int => (int) $r['user_id'], $fetchLive(10));
    recordResult($results, $passCount, $failCount, 23, '[FIX 04] Roi doan roi tham gia lai khong tu bat lai chia se', (int) $rejoinShare === 0 && !in_array(1, $liveIds23, true), 'is_enabled van = 0, 0 toa do');

    // 16. Rollback migration 005 va 004 tren DB kiem thu chinh (khong mat dong group_locations hien co).
    $beforeRows16 = (int) $pdo->query("SELECT COUNT(*) FROM group_locations")->fetchColumn();
    runSqlScript($pdo, $rollback005Sql);
    runSqlScript($pdo, $rollback004Sql);
    $remainingChecks16 = (int) $pdo->query("
        SELECT COUNT(*) FROM information_schema.TABLE_CONSTRAINTS
        WHERE TABLE_SCHEMA = DATABASE()
          AND TABLE_NAME IN ('location_shares', 'group_locations')
          AND CONSTRAINT_TYPE = 'CHECK'
    ")->fetchColumn();
    $afterRows16 = (int) $pdo->query("SELECT COUNT(*) FROM group_locations")->fetchColumn();
    recordResult($results, $passCount, $failCount, 16, 'Rollback migration 005 + 004 an toan tren DB kiem thu', $remainingChecks16 === 0 && $afterRows16 === $beforeRows16, "CHECK con lai=0, giu nguyen {$afterRows16} dong group_locations");

    // 24. FIX 06: Migration 004 chay do (chi chay phan location_shares) -> Migration 005 phuc hoi thanh cong & idempotent.
    $adminPdo->exec("DROP DATABASE IF EXISTS `{$partialDbName}`");
    runSqlScript($adminPdo, buildPre004Schema($fullSchema, $partialDbName));
    $partialPdo = new PDO(
        sprintf('mysql:host=%s;port=%d;dbname=%s;charset=utf8mb4', $host, $port, $partialDbName),
        $user,
        $pass,
        [PDO::ATTR_ERRMODE => PDO::ERRMODE_EXCEPTION, PDO::ATTR_DEFAULT_FETCH_MODE => PDO::FETCH_ASSOC]
    );
    // Mo phong 004 chay do: moi them CHECK + index tren location_shares, chua sua group_locations.
    $partialPdo->exec("
        ALTER TABLE location_shares
          ADD CONSTRAINT chk_location_shares_is_enabled CHECK (is_enabled IN (0, 1)),
          ADD KEY idx_location_shares_group_enabled (group_id, is_enabled, user_id);
    ");
    // Chay 005 lan 1 (phuc hoi 004 do) va chay 005 lan 2 (kiem tra idempotent).
    runSqlScript($partialPdo, $migration005Sql);
    runSqlScript($partialPdo, $migration005Sql);
    $partialChecks = (int) $partialPdo->query("
        SELECT COUNT(*) FROM information_schema.TABLE_CONSTRAINTS
        WHERE TABLE_SCHEMA = DATABASE()
          AND TABLE_NAME IN ('location_shares', 'group_locations')
          AND CONSTRAINT_TYPE = 'CHECK'
    ")->fetchColumn();
    recordResult($results, $passCount, $failCount, 24, '[FIX 06] Migration 005 xu ly an toan DB chay do 004 & chay lap', $partialChecks === 5, "CHECK={$partialChecks}, chay lap 2 lan khong loi");

    // 25. FIX 06: Full schema cai moi (00_cmp177_full_schema.sql) tuong thich 100% va chay 005 lap an toan.
    $adminPdo->exec("DROP DATABASE IF EXISTS `{$freshDbName}`");
    runSqlScript($adminPdo, str_replace('cmp177_tour_manager', $freshDbName, $fullSchema));
    $freshPdo = new PDO(
        sprintf('mysql:host=%s;port=%d;dbname=%s;charset=utf8mb4', $host, $port, $freshDbName),
        $user,
        $pass,
        [PDO::ATTR_ERRMODE => PDO::ERRMODE_EXCEPTION, PDO::ATTR_DEFAULT_FETCH_MODE => PDO::FETCH_ASSOC]
    );
    runSqlScript($freshPdo, $migration005Sql);
    $freshTables = (int) $freshPdo->query("SELECT COUNT(*) FROM information_schema.TABLES WHERE TABLE_SCHEMA = DATABASE() AND TABLE_TYPE = 'BASE TABLE'")->fetchColumn();
    $freshFks = (int) $freshPdo->query("SELECT COUNT(*) FROM information_schema.REFERENTIAL_CONSTRAINTS WHERE CONSTRAINT_SCHEMA = DATABASE()")->fetchColumn();
    $freshChecks = (int) $freshPdo->query("
        SELECT COUNT(*) FROM information_schema.TABLE_CONSTRAINTS
        WHERE TABLE_SCHEMA = DATABASE()
          AND TABLE_NAME IN ('location_shares', 'group_locations')
          AND CONSTRAINT_TYPE = 'CHECK'
    ")->fetchColumn();
    recordResult($results, $passCount, $failCount, 25, '[FIX 06] Full schema cai moi (16 bang, 24 FK, 5 CHECK) + 005 no-op', $freshTables === 16 && $freshFks === 24 && $freshChecks === 5, "tables={$freshTables}, fks={$freshFks}, checks={$freshChecks}");

    // Don dep toan bo DB kiem thu co lap.
    $adminPdo->exec("DROP DATABASE IF EXISTS `{$dbName}`");
    $adminPdo->exec("DROP DATABASE IF EXISTS `{$partialDbName}`");
    $adminPdo->exec("DROP DATABASE IF EXISTS `{$freshDbName}`");

    echo "\nSUMMARY: {$passCount} PASS, {$failCount} FAIL\n";
    exit($failCount === 0 ? 0 : 1);
} catch (Throwable $e) {
    fwrite(STDERR, "TEST HARNESS ERROR: {$e->getMessage()}\n");
    exit(1);
}
