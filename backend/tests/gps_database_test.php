<?php
declare(strict_types=1);

/**
 * Kiem thu SQL tu dong cho Prompt 02 + Prompt 02.1 + Prompt 02.2 (Database GPS - Thien).
 * Bao gom:
 *   - 25 kich ban hoi quy tu Prompt 02 & 02.1 (kiem tra chinh xac ma loi MySQL).
 *   - 7 kich ban hoi quy moi (Prompt 02.2: partial-update, Com_alter_table=0, gian doan 005, du lieu hong, rollback, 3 trang thai UPSERT, du lieu nghiep vu).
 *   - 5 kich ban transaction dong thoi thuc su bang 2 ket noi MySQL doc lap (proc_open).
 *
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

function connectDb(string $host, int $port, string $dbName, string $user, string $pass): PDO
{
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
    $pdo->exec("SET SESSION innodb_lock_wait_timeout = 5");
    return $pdo;
}

/**
 * Thu tu khoa chuan (Canonical Lock Order) giam deadlock:
 *   1. group_members (group_id, user_id) FOR UPDATE
 *   2. location_shares (group_id, user_id) FOR UPDATE
 *   3. group_locations (group_id, user_id) FOR UPDATE
 *
 * Bat chia se idempotent trong transaction; xu ly duplicate key 1062 / deadlock 1213 bang retry.
 *
 * @return array{is_enabled:int, consent_version:int, consent_updated_at_utc:string}
 */
function enableSharingTx(PDO $pdo, int $groupId, int $userId, int $holdMs = 0): array
{
    $attempts = 0;
    while (true) {
        $attempts++;
        $pdo->beginTransaction();
        try {
            // Buoc 1: Khoa group_members truoc (thu tu khoa chuan).
            $gmStmt = $pdo->prepare(
                "SELECT gm.status AS member_status, tg.status AS group_status, u.status AS user_status
                 FROM group_members gm
                 INNER JOIN tour_groups tg ON tg.id = gm.group_id
                 INNER JOIN users u ON u.id = gm.user_id
                 WHERE gm.group_id = :g AND gm.user_id = :u
                 FOR UPDATE"
            );
            $gmStmt->execute([':g' => $groupId, ':u' => $userId]);
            $gm = $gmStmt->fetch();
            if (
                $gm === false
                || $gm['member_status'] !== 'active'
                || $gm['group_status'] !== 'active'
                || $gm['user_status'] !== 'active'
            ) {
                $pdo->rollBack();
                throw new RuntimeException('FORBIDDEN_INACTIVE_MEMBER');
            }

            // Buoc 2: Khoa location_shares.
            $lsStmt = $pdo->prepare(
                "SELECT is_enabled, consent_version, consent_updated_at_utc
                 FROM location_shares
                 WHERE group_id = :g AND user_id = :u
                 FOR UPDATE"
            );
            $lsStmt->execute([':g' => $groupId, ':u' => $userId]);
            $row = $lsStmt->fetch();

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
                // Buoc 3: Khoa & xoa phong ngua dong toa do cu (neu con).
                $del = $pdo->prepare("DELETE FROM group_locations WHERE group_id = :g AND user_id = :u");
                $del->execute([':g' => $groupId, ':u' => $userId]);
            }
            // Neu is_enabled == 1: no-op, khong lam mat hieu luc phien hien tai.

            if ($holdMs > 0) {
                usleep($holdMs * 1000);
            }

            $lsStmt->execute([':g' => $groupId, ':u' => $userId]);
            $final = $lsStmt->fetch();
            $pdo->commit();
            return [
                'is_enabled' => (int) $final['is_enabled'],
                'consent_version' => (int) $final['consent_version'],
                'consent_updated_at_utc' => (string) $final['consent_updated_at_utc'],
            ];
        } catch (PDOException $e) {
            if ($pdo->inTransaction()) {
                $pdo->rollBack();
            }
            $driverCode = (int) ($e->errorInfo[1] ?? 0);
            if (($driverCode === 1062 || $driverCode === 1213) && $attempts < 3) {
                usleep(20000);
                continue;
            }
            throw $e;
        } catch (Throwable $e) {
            if ($pdo->inTransaction()) {
                $pdo->rollBack();
            }
            throw $e;
        }
    }
}

/**
 * Tat chia se trong transaction theo thu tu khoa chuan (group_members -> location_shares -> group_locations).
 */
function disableSharingTx(PDO $pdo, int $groupId, int $userId, int $holdMs = 0, bool $alsoLeaveGroup = false): void
{
    $pdo->beginTransaction();
    try {
        // Buoc 1: Khoa group_members truoc.
        $gmStmt = $pdo->prepare(
            "SELECT status FROM group_members WHERE group_id = :g AND user_id = :u FOR UPDATE"
        );
        $gmStmt->execute([':g' => $groupId, ':u' => $userId]);
        if ($alsoLeaveGroup) {
            $leave = $pdo->prepare("UPDATE group_members SET status = 'left' WHERE group_id = :g AND user_id = :u");
            $leave->execute([':g' => $groupId, ':u' => $userId]);
        }

        // Buoc 2: Khoa location_shares.
        $lsStmt = $pdo->prepare(
            "SELECT is_enabled FROM location_shares WHERE group_id = :g AND user_id = :u FOR UPDATE"
        );
        $lsStmt->execute([':g' => $groupId, ':u' => $userId]);
        if ($lsStmt->fetch() === false) {
            $ins = $pdo->prepare(
                "INSERT INTO location_shares (group_id, user_id, is_enabled, consent_version, consent_updated_at_utc)
                 VALUES (:g, :u, 0, 0, UTC_TIMESTAMP(3))"
            );
            $ins->execute([':g' => $groupId, ':u' => $userId]);
        } else {
            $upd = $pdo->prepare(
                "UPDATE location_shares
                 SET is_enabled = 0, consent_updated_at_utc = UTC_TIMESTAMP(3)
                 WHERE group_id = :g AND user_id = :u"
            );
            $upd->execute([':g' => $groupId, ':u' => $userId]);
        }

        // Buoc 3: Xoa ngay toa do trong group_locations.
        $del = $pdo->prepare("DELETE FROM group_locations WHERE group_id = :g AND user_id = :u");
        $del->execute([':g' => $groupId, ':u' => $userId]);

        if ($holdMs > 0) {
            usleep($holdMs * 1000);
        }

        $pdo->commit();
    } catch (Throwable $e) {
        if ($pdo->inTransaction()) {
            $pdo->rollBack();
        }
        throw $e;
    }
}

/**
 * Ghi/cap nhat toa do GPS an toan bang SELECT ... FOR UPDATE + INSERT/UPDATE dong nhat.
 * Khac phuc triet de loi thu tu danh gia trai-sang-phai cua ON DUPLICATE KEY UPDATE.
 *
 * Tra ve 1 trong 3 trang thai ro rang:
 *   - 'updated'
 *   - 'ignored_stale_or_duplicate'
 *   - 'rejected_invalid_session'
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
): string {
    $pdo->beginTransaction();
    try {
        // Buoc 1: Khoa group_members + kiem tra tour_groups & users active.
        $gmStmt = $pdo->prepare(
            "SELECT gm.status AS member_status, tg.status AS group_status, u.status AS user_status
             FROM group_members gm
             INNER JOIN tour_groups tg ON tg.id = gm.group_id
             INNER JOIN users u ON u.id = gm.user_id
             WHERE gm.group_id = :g AND gm.user_id = :u
             FOR UPDATE"
        );
        $gmStmt->execute([':g' => $groupId, ':u' => $userId]);
        $gm = $gmStmt->fetch();
        if (
            $gm === false
            || $gm['member_status'] !== 'active'
            || $gm['group_status'] !== 'active'
            || $gm['user_status'] !== 'active'
        ) {
            $pdo->rollBack();
            return 'rejected_invalid_session';
        }

        // Buoc 2: Khoa location_shares + xac thuc trang thai chia se va phien chia se.
        $lsStmt = $pdo->prepare(
            "SELECT is_enabled, consent_version, consent_updated_at_utc
             FROM location_shares
             WHERE group_id = :g AND user_id = :u
             FOR UPDATE"
        );
        $lsStmt->execute([':g' => $groupId, ':u' => $userId]);
        $share = $lsStmt->fetch();
        if (
            $share === false
            || (int) $share['is_enabled'] !== 1
            || (int) $share['consent_version'] !== $expectedConsentVersion
            || $capturedAtUtc < (string) $share['consent_updated_at_utc']
        ) {
            $pdo->rollBack();
            return 'rejected_invalid_session';
        }

        // Buoc 3: Khoa ban ghi group_locations hien tai (neu co) de quyet dinh INSERT hay UPDATE dong nhat.
        $locStmt = $pdo->prepare(
            "SELECT consent_version, captured_at_utc
             FROM group_locations
             WHERE group_id = :g AND user_id = :u
             FOR UPDATE"
        );
        $locStmt->execute([':g' => $groupId, ':u' => $userId]);
        $existing = $locStmt->fetch();

        if ($existing === false) {
            $ins = $pdo->prepare(
                "INSERT INTO group_locations (
                   group_id, user_id, consent_version, latitude, longitude, accuracy_m, captured_at_utc, received_at_utc
                 ) VALUES (
                   :g, :u, :v, :lat, :lng, :acc, :cap, UTC_TIMESTAMP(3)
                 )"
            );
            $ins->execute([
                ':g' => $groupId,
                ':u' => $userId,
                ':v' => $expectedConsentVersion,
                ':lat' => $lat,
                ':lng' => $lng,
                ':acc' => $acc,
                ':cap' => $capturedAtUtc,
            ]);
            $pdo->commit();
            return 'updated';
        }

        $existingVer = (int) $existing['consent_version'];
        $existingCap = (string) $existing['captured_at_utc'];

        // Khong bao gio cho phien cu ghi de phien moi.
        if ($expectedConsentVersion < $existingVer) {
            $pdo->rollBack();
            return 'rejected_invalid_session';
        }

        // Phien moi hon (gap ban ghi cu con sot) HOAC cung phien nhung captured_at_utc moi hon thuc su (>):
        // cap nhat DONG NHAT toan bo 6 truong trong 1 cau lenh UPDATE.
        if ($expectedConsentVersion > $existingVer || $capturedAtUtc > $existingCap) {
            $upd = $pdo->prepare(
                "UPDATE group_locations
                 SET consent_version = :v,
                     latitude = :lat,
                     longitude = :lng,
                     accuracy_m = :acc,
                     captured_at_utc = :cap,
                     received_at_utc = UTC_TIMESTAMP(3)
                 WHERE group_id = :g AND user_id = :u"
            );
            $upd->execute([
                ':v' => $expectedConsentVersion,
                ':lat' => $lat,
                ':lng' => $lng,
                ':acc' => $acc,
                ':cap' => $capturedAtUtc,
                ':g' => $groupId,
                ':u' => $userId,
            ]);
            $pdo->commit();
            return 'updated';
        }

        // Cung phien va captured_at_utc <= ban ghi hien tai (cu hoac trung timestamp): bo qua, khong lam moi received_at_utc.
        $pdo->commit();
        return 'ignored_stale_or_duplicate';
    } catch (Throwable $e) {
        if ($pdo->inTransaction()) {
            $pdo->rollBack();
        }
        throw $e;
    }
}

// --- CHE DO WORKER CON CHO KIEM THU DONG THOI 2 KET NOI DOC LAP ---
if (isset($argv[1]) && str_starts_with($argv[1], '--worker=')) {
    $mode = substr($argv[1], strlen('--worker='));
    try {
        $workerPdo = connectDb($host, $port, $dbName, $user, $pass);
        if ($mode === 'enable') {
            $g = (int) $argv[2];
            $u = (int) $argv[3];
            $delayMs = (int) ($argv[4] ?? 0);
            if ($delayMs > 0) {
                usleep($delayMs * 1000);
            }
            $res = enableSharingTx($workerPdo, $g, $u);
            echo json_encode(['ok' => true, 'result' => $res]) . "\n";
            exit(0);
        }
        if ($mode === 'upsert') {
            $g = (int) $argv[2];
            $u = (int) $argv[3];
            $ver = (int) $argv[4];
            $lat = (string) $argv[5];
            $lng = (string) $argv[6];
            $acc = (string) $argv[7];
            $cap = (string) $argv[8];
            $delayMs = (int) ($argv[9] ?? 0);
            if ($delayMs > 0) {
                usleep($delayMs * 1000);
            }
            $status = upsertLocationTx($workerPdo, $g, $u, $ver, $lat, $lng, $acc, $cap);
            echo json_encode(['ok' => true, 'status' => $status]) . "\n";
            exit(0);
        }
        echo json_encode(['ok' => false, 'error' => 'unknown_worker_mode']) . "\n";
        exit(1);
    } catch (Throwable $e) {
        echo json_encode(['ok' => false, 'error' => $e->getMessage()]) . "\n";
        exit(1);
    }
}

/**
 * Khoi chay 1 tien trinh PHP doc lap (mo ket noi MySQL rieng) de kiem thu dong thoi thuc su.
 *
 * @return array{proc:resource, stdout:resource, stderr:resource}
 */
function spawnWorker(array $args): array
{
    $cmd = array_merge([PHP_BINARY, __FILE__], $args);
    $descriptors = [
        0 => ['pipe', 'r'],
        1 => ['pipe', 'w'],
        2 => ['pipe', 'w'],
    ];
    $proc = proc_open($cmd, $descriptors, $pipes);
    if (!is_resource($proc)) {
        throw new RuntimeException('Khong tao duoc worker PHP dong thoi.');
    }
    fclose($pipes[0]);
    return ['proc' => $proc, 'stdout' => $pipes[1], 'stderr' => $pipes[2]];
}

/**
 * @param array{proc:resource, stdout:resource, stderr:resource} $worker
 * @return array<string, mixed>
 */
function finishWorker(array $worker): array
{
    $out = stream_get_contents($worker['stdout']) ?: '';
    $err = stream_get_contents($worker['stderr']) ?: '';
    fclose($worker['stdout']);
    fclose($worker['stderr']);
    $code = proc_close($worker['proc']);
    $decoded = json_decode(trim($out), true);
    if (!is_array($decoded)) {
        return ['ok' => false, 'exit' => $code, 'raw' => trim($out), 'err' => trim($err)];
    }
    $decoded['exit'] = $code;
    return $decoded;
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

/**
 * Kiem tra chinh xac ma loi MySQL (tranh PASS gia do mot loi SQL bat ky).
 */
function expectMySqlErrorCode(PDO $pdo, string $sql, int $expectedDriverCode, array $params = []): bool
{
    try {
        $stmt = $pdo->prepare($sql);
        $stmt->execute($params);
        return false;
    } catch (PDOException $e) {
        $code = (int) ($e->errorInfo[1] ?? 0);
        return $code === $expectedDriverCode;
    }
}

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
            $stmt = trim(substr(rtrim($buffer), 0, -strlen($delimiter)));
            if ($stmt !== '') {
                if (preg_match('/^EXECUTE\b/i', $stmt)) {
                    $q = $pdo->query($stmt);
                    if ($q !== false) {
                        $q->fetchAll();
                        $q->closeCursor();
                    }
                } else {
                    $pdo->exec($stmt);
                }
            }
            $buffer = '';
        }
    }
    $remaining = trim($buffer);
    if ($remaining !== '') {
        $pdo->exec($remaining);
    }
}

function buildPre004Schema(string $fullSchema, string $targetDb): string
{
    $sql = str_replace('cmp177_tour_manager', $targetDb, $fullSchema);
    return preg_replace(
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
}

function utcNowMs(PDO $pdo): string
{
    return substr((string) $pdo->query("SELECT DATE_FORMAT(UTC_TIMESTAMP(3), '%Y-%m-%d %H:%i:%s.%f')")->fetchColumn(), 0, 23);
}

$partialDbName = $dbName . '_p';
$freshDbName = $dbName . '_f';
$interruptedDbName = $dbName . '_i';
$corruptDbName = $dbName . '_c';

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
    $pdo = connectDb($host, $port, $dbName, $user, $pass);

    // Nap du lieu mau cho cac bang dung chung (Tam, Thuan, Viet).
    $pdo->exec("
        INSERT INTO users (id, full_name, email, password_hash) VALUES
          (1, 'Leader A', 'leader.a@test.local', 'hash_1'),
          (2, 'Member A1', 'member.a1@test.local', 'hash_2'),
          (3, 'Member A2', 'member.a2@test.local', 'hash_3'),
          (4, 'Outsider B', 'outsider.b@test.local', 'hash_4'),
          (5, 'Booked Only', 'booked@test.local', 'hash_5'),
          (6, 'Member A3', 'member.a3@test.local', 'hash_6');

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
          (10, 6, 'member', 'active', UTC_TIMESTAMP()),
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

    // 02. Khoa chinh (kiem tra chinh xac ma loi 1062 ER_DUP_ENTRY).
    $pdo->exec("INSERT INTO location_shares (group_id, user_id) VALUES (10, 1)");
    $dupShareOk = expectMySqlErrorCode($pdo, "INSERT INTO location_shares (group_id, user_id) VALUES (10, 1)", 1062);
    recordResult($results, $passCount, $failCount, 2, 'Khoa chinh location_shares (ma loi 1062)', $dupShareOk, 'MySQL 1062 ER_DUP_ENTRY');

    // 03. Khoa ngoai (kiem tra chinh xac ma loi 1452 ER_NO_REFERENCED_ROW_2).
    $fkMemberOk = expectMySqlErrorCode($pdo, "INSERT INTO location_shares (group_id, user_id, is_enabled) VALUES (10, 5, 1)", 1452);
    $fkShareOk = expectMySqlErrorCode($pdo, "
        INSERT INTO group_locations (group_id, user_id, consent_version, latitude, longitude, accuracy_m, captured_at_utc)
        VALUES (10, 2, 1, 10.8017000, 106.7145000, 10.0, UTC_TIMESTAMP(3))
    ", 1452);
    recordResult($results, $passCount, $failCount, 3, 'Khoa ngoai membership & share (ma loi 1452)', $fkMemberOk && $fkShareOk, 'MySQL 1452 ER_NO_REFERENCED_ROW_2');

    // 04. Khong tao nhieu ban ghi vi tri cho cung thanh vien/doan (ma loi 1062).
    $s1 = enableSharingTx($pdo, 10, 1);
    $now1 = utcNowMs($pdo);
    $stIns = upsertLocationTx($pdo, 10, 1, $s1['consent_version'], '10.8017000', '106.7145000', '8.50', $now1);
    $dupLocOk = expectMySqlErrorCode($pdo, "
        INSERT INTO group_locations (group_id, user_id, consent_version, latitude, longitude, accuracy_m, captured_at_utc)
        VALUES (10, 1, 1, 10.8020000, 106.7150000, 9.00, UTC_TIMESTAMP(3))
    ", 1062);
    recordResult($results, $passCount, $failCount, 4, 'Khong tao nhieu ban ghi vi tri (ma loi 1062)', $stIns === 'updated' && $dupLocOk, 'status=updated, duplicate=1062');

    // 05. CHECK constraint (kiem tra chinh xac ma loi 3819 ER_CHECK_CONSTRAINT_VIOLATED).
    $badLatOk = expectMySqlErrorCode($pdo, "UPDATE group_locations SET latitude = 91.0000000 WHERE group_id = 10 AND user_id = 1", 3819);
    $badLngOk = expectMySqlErrorCode($pdo, "UPDATE group_locations SET longitude = -181.0000000 WHERE group_id = 10 AND user_id = 1", 3819);
    $badAccOk = expectMySqlErrorCode($pdo, "UPDATE group_locations SET accuracy_m = -1.00 WHERE group_id = 10 AND user_id = 1", 3819);
    $badFlagOk = expectMySqlErrorCode($pdo, "UPDATE location_shares SET is_enabled = 2 WHERE group_id = 10 AND user_id = 1", 3819);
    $badVerOk = expectMySqlErrorCode($pdo, "UPDATE group_locations SET consent_version = 0 WHERE group_id = 10 AND user_id = 1", 3819);
    recordResult($results, $passCount, $failCount, 5, '5 CHECK constraint (ma loi 3819)', $badLatOk && $badLngOk && $badAccOk && $badFlagOk && $badVerOk, 'MySQL 3819 cho ca 5 rang buoc');

    // 06. Trang thai chia se mac dinh la tat.
    $pdo->exec("INSERT INTO location_shares (group_id, user_id) VALUES (10, 2)");
    $defRow = $pdo->query("SELECT is_enabled, consent_version FROM location_shares WHERE group_id = 10 AND user_id = 2")->fetch();
    recordResult($results, $passCount, $failCount, 6, 'Trang thai chia se mac dinh la tat', (int) $defRow['is_enabled'] === 0 && (int) $defRow['consent_version'] === 0, 'is_enabled=0, consent_version=0');

    // 07. Cap nhat vi tri moi nhat.
    usleep(20000);
    $now2 = utcNowMs($pdo);
    $st7 = upsertLocationTx($pdo, 10, 1, $s1['consent_version'], '10.8055000', '106.7188000', '6.25', $now2);
    $row7 = $pdo->query("SELECT latitude, captured_at_utc, received_at_utc FROM group_locations WHERE group_id = 10 AND user_id = 1")->fetch();
    recordResult($results, $passCount, $failCount, 7, 'Cap nhat vi tri moi nhat', $st7 === 'updated' && $row7['latitude'] === '10.8055000', "status={$st7}, lat={$row7['latitude']}");

    // 08. Khong de vi tri cu ghi de vi tri moi.
    $st8 = upsertLocationTx($pdo, 10, 1, $s1['consent_version'], '10.7000000', '106.6000000', '50.00', $now1);
    $row8 = $pdo->query("SELECT latitude, captured_at_utc, received_at_utc FROM group_locations WHERE group_id = 10 AND user_id = 1")->fetch();
    recordResult($results, $passCount, $failCount, 8, 'Khong de vi tri cu ghi de vi tri moi', $st8 === 'ignored_stale_or_duplicate' && $row8['latitude'] === '10.8055000' && $row8['received_at_utc'] === $row7['received_at_utc'], "status={$st8}");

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

    // 09. Truy van thanh vien dang chia se trong doan A.
    $s2 = enableSharingTx($pdo, 10, 2);
    usleep(10000);
    upsertLocationTx($pdo, 10, 2, $s2['consent_version'], '10.8033000', '106.7166000', '12.00', utcNowMs($pdo));
    $live9 = $fetchLive(10);
    recordResult($results, $passCount, $failCount, 9, 'Truy van thanh vien dang chia se trong doan A', count($live9) === 2 && (int) $live9[0]['user_id'] === 1 && $live9[0]['role'] === 'leader', '2 thanh vien (leader truoc)');

    // 10. Khong tra ve vi tri nguoi da tat chia se.
    disableSharingTx($pdo, 10, 2);
    $liveIds10 = array_map(static fn(array $r): int => (int) $r['user_id'], $fetchLive(10));
    recordResult($results, $passCount, $failCount, 10, 'Khong tra ve vi tri nguoi da tat chia se', $liveIds10 === [1], 'Chi con user_id=1');

    // 11. Khong tra ve vi tri qua han (received_at_utc > 180s).
    $pdo->exec("
        INSERT INTO location_shares (group_id, user_id, is_enabled, consent_version, consent_updated_at_utc)
        VALUES (10, 3, 1, 1, UTC_TIMESTAMP(3) - INTERVAL 600 SECOND);
        INSERT INTO group_locations (group_id, user_id, consent_version, latitude, longitude, accuracy_m, captured_at_utc, received_at_utc)
        VALUES (10, 3, 1, 10.8099000, 106.7199000, 15.00, UTC_TIMESTAMP(3) - INTERVAL 400 SECOND, UTC_TIMESTAMP(3) - INTERVAL 400 SECOND);
    ");
    $liveIds11 = array_map(static fn(array $r): int => (int) $r['user_id'], $fetchLive(10));
    recordResult($results, $passCount, $failCount, 11, 'Khong tra ve vi tri qua han (received_at_utc > 180s)', $liveIds11 === [1], 'Loai bo user_id=3');

    // 12. Khong tron du lieu vi tri giua doan A va doan B.
    $s4 = enableSharingTx($pdo, 20, 4);
    usleep(10000);
    upsertLocationTx($pdo, 20, 4, $s4['consent_version'], '11.9404000', '108.4583000', '9.00', utcNowMs($pdo));
    $liveIds12A = array_map(static fn(array $r): int => (int) $r['user_id'], $fetchLive(10));
    $liveIds12B = array_map(static fn(array $r): int => (int) $r['user_id'], $fetchLive(20));
    recordResult($results, $passCount, $failCount, 12, 'Khong tron du lieu vi tri giua doan A va doan B', $liveIds12A === [1] && $liveIds12B === [4], 'Doan A=[1], Doan B=[4]');

    // 13. Thanh vien roi doan (status=left) ngung hien thi vi tri.
    $pdo->exec("UPDATE group_members SET status = 'left' WHERE group_id = 10 AND user_id = 1");
    recordResult($results, $passCount, $failCount, 13, 'Thanh vien roi doan ngung hien thi vi tri', count($fetchLive(10)) === 0, '0 ban ghi cho doan A');

    // 14. Bat lai chia se khong lam xuat hien vi tri cu.
    enableSharingTx($pdo, 10, 2);
    $pdo->exec("UPDATE group_members SET status = 'active' WHERE group_id = 10 AND user_id = 1");
    $liveIds14 = array_map(static fn(array $r): int => (int) $r['user_id'], $fetchLive(10));
    recordResult($results, $passCount, $failCount, 14, 'Bat lai chia se khong lam xuat hien vi tri cu', $liveIds14 === [1], 'User 2 bat lai khong lo toa do cu');

    // 15. Cac bang nghiep vu cu khong bi anh huong.
    $tableCount = (int) $pdo->query("SELECT COUNT(*) FROM information_schema.TABLES WHERE TABLE_SCHEMA = DATABASE() AND TABLE_TYPE = 'BASE TABLE'")->fetchColumn();
    $fkCount = (int) $pdo->query("SELECT COUNT(*) FROM information_schema.REFERENTIAL_CONSTRAINTS WHERE CONSTRAINT_SCHEMA = DATABASE()")->fetchColumn();
    recordResult($results, $passCount, $failCount, 15, 'Cac bang nghiep vu cu khong bi anh huong', $tableCount === 16 && $fkCount === 24, "tables={$tableCount}, fks={$fkCount}");

    // 17. [FIX 01] GPS cu (captured>180s) vua duoc server nhan khong hien thi.
    $pdo->exec("
        UPDATE location_shares SET is_enabled = 1, consent_version = 1, consent_updated_at_utc = UTC_TIMESTAMP(3) - INTERVAL 600 SECOND
        WHERE group_id = 10 AND user_id = 3;
        UPDATE group_locations
        SET consent_version = 1, captured_at_utc = UTC_TIMESTAMP(3) - INTERVAL 400 SECOND, received_at_utc = UTC_TIMESTAMP(3)
        WHERE group_id = 10 AND user_id = 3;
    ");
    $liveIds17 = array_map(static fn(array $r): int => (int) $r['user_id'], $fetchLive(10));
    recordResult($results, $passCount, $failCount, 17, '[FIX 01] GPS cu (captured>180s) vua duoc server nhan khong hien thi', !in_array(3, $liveIds17, true), 'Loai user_id=3');

    // 18. [FIX 02] GPS trung timestamp khong lam moi received_at_utc.
    $before18 = $pdo->query("SELECT latitude, captured_at_utc, received_at_utc FROM group_locations WHERE group_id = 10 AND user_id = 1")->fetch();
    usleep(50000);
    $st18 = upsertLocationTx($pdo, 10, 1, $s1['consent_version'], '10.9999000', '106.9999000', '1.00', (string) $before18['captured_at_utc']);
    $after18 = $pdo->query("SELECT latitude, captured_at_utc, received_at_utc FROM group_locations WHERE group_id = 10 AND user_id = 1")->fetch();
    recordResult($results, $passCount, $failCount, 18, '[FIX 02] GPS trung timestamp khong lam moi received_at_utc', $st18 === 'ignored_stale_or_duplicate' && $after18['latitude'] === $before18['latitude'] && $after18['received_at_utc'] === $before18['received_at_utc'], "status={$st18}");

    // 19. [FIX 01] GPS thoi gian tuong lai bat hop ly (+600s) khong hien thi.
    $pdo->exec("UPDATE group_locations SET captured_at_utc = UTC_TIMESTAMP(3) + INTERVAL 600 SECOND, received_at_utc = UTC_TIMESTAMP(3) WHERE group_id = 10 AND user_id = 3");
    $liveIds19 = array_map(static fn(array $r): int => (int) $r['user_id'], $fetchLive(10));
    recordResult($results, $passCount, $failCount, 19, '[FIX 01] GPS thoi gian tuong lai (+600s) khong hien thi', !in_array(3, $liveIds19, true), 'Chan boi max_future_skew=60s');

    // 20. [FIX 04] GPS tu phien chia se cu den muon bi tu choi.
    $oldVer = $s1['consent_version'];
    disableSharingTx($pdo, 10, 1);
    $newSession = enableSharingTx($pdo, 10, 1);
    usleep(10000);
    $st20 = upsertLocationTx($pdo, 10, 1, $oldVer, '10.8001000', '106.7001000', '10.00', utcNowMs($pdo));
    $cnt20 = (int) $pdo->query("SELECT COUNT(*) FROM group_locations WHERE group_id = 10 AND user_id = 1")->fetchColumn();
    recordResult($results, $passCount, $failCount, 20, '[FIX 04] GPS tu phien cu den muon bi tu choi', $st20 === 'rejected_invalid_session' && $cnt20 === 0, "status={$st20}");

    // 21. [FIX 03/04] Bat/tat chia se trong cung 1 giay.
    $vStart = $newSession['consent_version'];
    $tStart = $newSession['consent_updated_at_utc'];
    disableSharingTx($pdo, 10, 1);
    usleep(5000);
    $vNext = enableSharingTx($pdo, 10, 1);
    recordResult($results, $passCount, $failCount, 21, '[FIX 03/04] Bat/tat trong cung 1 giay tang version & ms', $vNext['consent_version'] === $vStart + 1 && $vNext['consent_updated_at_utc'] > $tStart, "v{$vStart} -> v{$vNext['consent_version']}");

    // 22. [FIX 04] Bat chia se lap lai giu nguyen phien hien tai.
    usleep(10000);
    upsertLocationTx($pdo, 10, 1, $vNext['consent_version'], '10.8066000', '106.7177000', '7.00', utcNowMs($pdo));
    usleep(10000);
    $rep = enableSharingTx($pdo, 10, 1);
    $liveIds22 = array_map(static fn(array $r): int => (int) $r['user_id'], $fetchLive(10));
    recordResult($results, $passCount, $failCount, 22, '[FIX 04] Bat chia se lap lai giu nguyen phien hien tai', $rep['consent_version'] === $vNext['consent_version'] && $rep['consent_updated_at_utc'] === $vNext['consent_updated_at_utc'] && in_array(1, $liveIds22, true), "Giu v{$rep['consent_version']}");

    // 23. [FIX 04] Roi doan roi tham gia lai khong tu bat lai chia se.
    disableSharingTx($pdo, 10, 1, 0, true);
    $pdo->exec("UPDATE group_members SET status = 'active' WHERE group_id = 10 AND user_id = 1");
    $rejoinEnabled = (int) $pdo->query("SELECT is_enabled FROM location_shares WHERE group_id = 10 AND user_id = 1")->fetchColumn();
    recordResult($results, $passCount, $failCount, 23, '[FIX 04] Roi doan roi tham gia lai khong tu bat chia se', $rejoinEnabled === 0 && !in_array(1, array_map(static fn(array $r): int => (int) $r['user_id'], $fetchLive(10)), true), 'is_enabled=0');

    // --- 7 BAI KIEM THU HOI QUY BO SUNG (PROMPT 02.2) ---

    // 26. Phien chia se moi gap ban ghi toa do phien cu con sot -> cap nhat DONG NHAT tat ca 6 cot (khong partial update).
    $s26 = enableSharingTx($pdo, 10, 1); // v4
    // Mo phong ban ghi toa do phien cu (v3) con sot lai voi timestamp tuong lai gia de ep dieu kien version moi hon nhung timestamp nho hon.
    $pdo->prepare("
        INSERT INTO group_locations (group_id, user_id, consent_version, latitude, longitude, accuracy_m, captured_at_utc, received_at_utc)
        VALUES (10, 1, :old_v, 10.1111000, 106.1111000, 99.00, UTC_TIMESTAMP(3) + INTERVAL 30 SECOND, UTC_TIMESTAMP(3))
    ")->execute([':old_v' => $s26['consent_version'] - 1]);
    usleep(10000);
    $t26 = utcNowMs($pdo);
    $st26 = upsertLocationTx($pdo, 10, 1, $s26['consent_version'], '10.8088000', '106.7188000', '5.50', $t26);
    $row26 = $pdo->query("SELECT consent_version, latitude, longitude, accuracy_m, captured_at_utc FROM group_locations WHERE group_id = 10 AND user_id = 1")->fetch();
    $ok26 = $st26 === 'updated'
        && (int) $row26['consent_version'] === $s26['consent_version']
        && $row26['latitude'] === '10.8088000'
        && $row26['longitude'] === '106.7188000'
        && $row26['accuracy_m'] === '5.50'
        && $row26['captured_at_utc'] === $t26;
    recordResult($results, $passCount, $failCount, 26, '[02.2] Phien moi gap ban ghi cu con sot cap nhat DONG NHAT 6 cot (khong partial update)', $ok26, "v={$row26['consent_version']}, lat={$row26['latitude']}, acc={$row26['accuracy_m']}");

    // 27. Migration 005 chay lai khong thuc hien ALTER TABLE thua (Com_alter_table delta = 0).
    $alterBefore = (int) $pdo->query("SHOW SESSION STATUS LIKE 'Com_alter_table'")->fetch()['Value'];
    runSqlScript($pdo, $migration005Sql);
    $alterAfter = (int) $pdo->query("SHOW SESSION STATUS LIKE 'Com_alter_table'")->fetch()['Value'];
    recordResult($results, $passCount, $failCount, 27, '[02.2] Migration 005 chay lai khong thuc hien ALTER TABLE thua', ($alterAfter - $alterBefore) === 0, 'Com_alter_table delta=' . ($alterAfter - $alterBefore));

    // 28. Migration 005 bi gian doan sau ADD COLUMN consent_version nhung truoc backfill -> phuc hoi an toan & khong tu bat lai quyen chia se cu.
    $adminPdo->exec("DROP DATABASE IF EXISTS `{$interruptedDbName}`");
    runSqlScript($adminPdo, buildPre004Schema($fullSchema, $interruptedDbName));
    $intPdo = connectDb($host, $port, $interruptedDbName, $user, $pass);
    $intPdo->exec("
        INSERT INTO users (id, full_name, email, password_hash) VALUES (1, 'U1', 'u1@t.local', 'h');
        INSERT INTO tours (id, title, destination, duration_days, price_vnd, status) VALUES (1, 'T', 'D', 1, 100, 'published');
        INSERT INTO tour_departures (id, tour_id, starts_at_utc, status) VALUES (1, 1, '2026-12-20 00:00:00', 'scheduled');
        INSERT INTO tour_groups (id, departure_id, name, status) VALUES (10, 1, 'G', 'active');
        INSERT INTO group_members (group_id, user_id, role, status) VALUES (10, 1, 'member', 'active');
        INSERT INTO location_shares (group_id, user_id, is_enabled) VALUES (10, 1, 1);
        INSERT INTO group_locations (group_id, user_id, latitude, longitude, accuracy_m, captured_at_utc)
        VALUES (10, 1, 10.8017000, 106.7145000, 10.0, UTC_TIMESTAMP());
        -- Mo phong gian doan ngay sau khi ADD COLUMN consent_version (chua backfill, chua DATETIME(3), chua CHECK):
        ALTER TABLE location_shares ADD COLUMN consent_version BIGINT UNSIGNED NOT NULL DEFAULT 0 AFTER is_enabled;
    ");
    runSqlScript($intPdo, $migration005Sql);
    $intShare = $intPdo->query("SELECT is_enabled, consent_version FROM location_shares WHERE group_id = 10 AND user_id = 1")->fetch();
    $intLocCnt = (int) $intPdo->query("SELECT COUNT(*) FROM group_locations WHERE group_id = 10 AND user_id = 1")->fetchColumn();
    recordResult($results, $passCount, $failCount, 28, '[02.2] Phuc hoi khi 005 gian doan & khong tu khoi phuc phien chia se cu', (int) $intShare['is_enabled'] === 0 && $intLocCnt === 0, 'is_enabled=0, da xoa toa do chua co phien');

    // 29. Migration 005 chan du lieu GPS hong truoc khi them CHECK (ma loi 1644 SIGNAL 45000).
    $adminPdo->exec("DROP DATABASE IF EXISTS `{$corruptDbName}`");
    runSqlScript($adminPdo, buildPre004Schema($fullSchema, $corruptDbName));
    $corPdo = connectDb($host, $port, $corruptDbName, $user, $pass);
    $corPdo->exec("
        INSERT INTO users (id, full_name, email, password_hash) VALUES (1, 'U1', 'u1@t.local', 'h');
        INSERT INTO tours (id, title, destination, duration_days, price_vnd, status) VALUES (1, 'T', 'D', 1, 100, 'published');
        INSERT INTO tour_departures (id, tour_id, starts_at_utc, status) VALUES (1, 1, '2026-12-20 00:00:00', 'scheduled');
        INSERT INTO tour_groups (id, departure_id, name, status) VALUES (10, 1, 'G', 'active');
        INSERT INTO group_members (group_id, user_id, role, status) VALUES (10, 1, 'member', 'active');
        INSERT INTO location_shares (group_id, user_id, is_enabled) VALUES (10, 1, 1);
        INSERT INTO group_locations (group_id, user_id, latitude, longitude, accuracy_m, captured_at_utc)
        VALUES (10, 1, 95.0000000, 106.7145000, 10.0, UTC_TIMESTAMP());
    ");
    $caughtSignal1644 = false;
    try {
        runSqlScript($corPdo, $migration005Sql);
    } catch (PDOException $e) {
        $caughtSignal1644 = (int) ($e->errorInfo[1] ?? 0) === 1644;
    }
    recordResult($results, $passCount, $failCount, 29, '[02.2] Migration 005 chan du lieu toa do hong truoc CHECK (ma loi 1644)', $caughtSignal1644, 'SIGNAL 45000 (MySQL 1644)');

    // 31. Phan biet 3 trang thai UPSERT (updated / ignored_stale_or_duplicate / rejected_invalid_session).
    $st31Rej = upsertLocationTx($pdo, 10, 1, $s26['consent_version'] - 1, '10.8089000', '106.7189000', '5.00', utcNowMs($pdo));
    $st31Dup = upsertLocationTx($pdo, 10, 1, $s26['consent_version'], '10.8089000', '106.7189000', '5.00', $t26);
    usleep(10000);
    $st31Upd = upsertLocationTx($pdo, 10, 1, $s26['consent_version'], '10.8091000', '106.7191000', '4.50', utcNowMs($pdo));
    recordResult($results, $passCount, $failCount, 31, '[02.2] Phan biet 3 trang thai UPSERT', $st31Rej === 'rejected_invalid_session' && $st31Dup === 'ignored_stale_or_duplicate' && $st31Upd === 'updated', 'rejected + ignored + updated');

    // --- 5 BAI KIEM THU TRANSACTION DONG THOI THUC SU (2 KET NOI MYSQL DOC LAP) ---

    // 32. [Concurrency #1] Hai ket noi doc lap bat chia se dong thoi khi chua co location_shares (user 6).
    $w32a = spawnWorker(['--worker=enable', '10', '6', '0']);
    $w32b = spawnWorker(['--worker=enable', '10', '6', '0']);
    $r32a = finishWorker($w32a);
    $r32b = finishWorker($w32b);
    $row32 = $pdo->query("SELECT is_enabled, consent_version FROM location_shares WHERE group_id = 10 AND user_id = 6")->fetch();
    $ok32 = ($r32a['ok'] ?? false) === true
        && ($r32b['ok'] ?? false) === true
        && (int) $row32['is_enabled'] === 1
        && (int) $row32['consent_version'] === 1;
    recordResult($results, $passCount, $failCount, 32, '[Concurrency #1] 2 ket noi bat chia se dong thoi khi chua co dong share', $ok32, "ca 2 thanh cong, 1 dong v={$row32['consent_version']}");

    // 33. [Concurrency #2] Gui GPS dong thoi voi tat chia se (2 ket noi doc lap, giu khoa FOR UPDATE 200ms).
    $v33 = (int) $row32['consent_version'];
    $t33 = utcNowMs($pdo);
    $w33 = spawnWorker(['--worker=upsert', '10', '6', (string) $v33, '10.8100000', '106.7200000', '8.00', $t33, '40']);
    disableSharingTx($pdo, 10, 6, 200);
    $r33 = finishWorker($w33);
    $cnt33 = (int) $pdo->query("SELECT COUNT(*) FROM group_locations WHERE group_id = 10 AND user_id = 6")->fetchColumn();
    recordResult($results, $passCount, $failCount, 33, '[Concurrency #2] Gui GPS dong thoi voi tat chia se (2 ket noi)', ($r33['status'] ?? '') === 'rejected_invalid_session' && $cnt33 === 0, "worker status={$r33['status']}, rows=0");

    // 34. [Concurrency #3] 2 ket noi doc lap gui 2 goi GPS sai thu tu thoi gian.
    $s34 = enableSharingTx($pdo, 10, 6);
    usleep(10000);
    $tOld34 = utcNowMs($pdo);
    usleep(30000);
    $tNew34 = utcNowMs($pdo);
    $pdo2 = connectDb($host, $port, $dbName, $user, $pass);
    $stNew34 = upsertLocationTx($pdo, 10, 6, $s34['consent_version'], '10.8122000', '106.7222000', '6.00', $tNew34);
    $stOld34 = upsertLocationTx($pdo2, 10, 6, $s34['consent_version'], '10.8111000', '106.7211000', '20.00', $tOld34);
    $row34 = $pdo->query("SELECT latitude, captured_at_utc FROM group_locations WHERE group_id = 10 AND user_id = 6")->fetch();
    recordResult($results, $passCount, $failCount, 34, '[Concurrency #3] 2 ket noi gui GPS sai thu tu thoi gian', $stNew34 === 'updated' && $stOld34 === 'ignored_stale_or_duplicate' && $row34['latitude'] === '10.8122000', "new={$stNew34}, old={$stOld34}");

    // 35. [Concurrency #4] 2 ket noi doc lap: goi GPS phien cu den sau khi bat lai.
    $oldVer35 = $s34['consent_version'];
    disableSharingTx($pdo, 10, 6);
    $newSess35 = enableSharingTx($pdo, 10, 6);
    usleep(10000);
    $st35 = upsertLocationTx($pdo2, 10, 6, $oldVer35, '10.8133000', '106.7233000', '7.00', utcNowMs($pdo2));
    $cnt35 = (int) $pdo->query("SELECT COUNT(*) FROM group_locations WHERE group_id = 10 AND user_id = 6")->fetchColumn();
    recordResult($results, $passCount, $failCount, 35, '[Concurrency #4] 2 ket noi: GPS phien cu den sau khi bat lai', $st35 === 'rejected_invalid_session' && $cnt35 === 0, "oldV={$oldVer35}, newV={$newSess35['consent_version']}, status={$st35}");

    // 36. [Concurrency #5] 2 ket noi doc lap: roi doan dong thoi voi ghi GPS (cung thu tu khoa, khong deadlock).
    $v36 = $newSess35['consent_version'];
    $t36 = utcNowMs($pdo);
    $w36 = spawnWorker(['--worker=upsert', '10', '6', (string) $v36, '10.8144000', '106.7244000', '5.00', $t36, '40']);
    disableSharingTx($pdo, 10, 6, 200, true);
    $r36 = finishWorker($w36);
    $cnt36 = (int) $pdo->query("SELECT COUNT(*) FROM group_locations WHERE group_id = 10 AND user_id = 6")->fetchColumn();
    $gm36 = (string) $pdo->query("SELECT status FROM group_members WHERE group_id = 10 AND user_id = 6")->fetchColumn();
    recordResult($results, $passCount, $failCount, 36, '[Concurrency #5] Roi doan dong thoi voi ghi GPS (khong deadlock)', ($r36['status'] ?? '') === 'rejected_invalid_session' && $cnt36 === 0 && $gm36 === 'left', "worker status={$r36['status']}, gm={$gm36}");

    // 16 & 30. Rollback migration 005 + 004 an toan, giu nguyen du lieu nghiep vu va kiem chung mat consent_version/ms.
    $beforeRows16 = (int) $pdo->query("SELECT COUNT(*) FROM group_locations")->fetchColumn();
    runSqlScript($pdo, $rollback005Sql);
    $precAfterRb5 = (int) $pdo->query("SELECT DATETIME_PRECISION FROM information_schema.COLUMNS WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'group_locations' AND COLUMN_NAME = 'captured_at_utc'")->fetchColumn();
    $hasVerAfterRb5 = (int) $pdo->query("SELECT COUNT(*) FROM information_schema.COLUMNS WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'location_shares' AND COLUMN_NAME = 'consent_version'")->fetchColumn();
    $afterRowsRb5 = (int) $pdo->query("SELECT COUNT(*) FROM group_locations")->fetchColumn();
    recordResult($results, $passCount, $failCount, 30, '[02.2] Rollback 005 go consent_version & ms, giu nguyen dong du lieu', $precAfterRb5 === 0 && $hasVerAfterRb5 === 0 && $afterRowsRb5 === $beforeRows16, "precision={$precAfterRb5}, rows={$afterRowsRb5}");

    runSqlScript($pdo, $rollback004Sql);
    $remainingChecks16 = (int) $pdo->query("
        SELECT COUNT(*) FROM information_schema.TABLE_CONSTRAINTS
        WHERE TABLE_SCHEMA = DATABASE()
          AND TABLE_NAME IN ('location_shares', 'group_locations')
          AND CONSTRAINT_TYPE = 'CHECK'
    ")->fetchColumn();
    $afterRows16 = (int) $pdo->query("SELECT COUNT(*) FROM group_locations")->fetchColumn();
    recordResult($results, $passCount, $failCount, 16, 'Rollback migration 005 + 004 an toan tren DB kiem thu', $remainingChecks16 === 0 && $afterRows16 === $beforeRows16, "CHECK=0, rows={$afterRows16}");

    // 37. Du lieu users va tour_bookings khong thay doi sau toan bo migration + rollback.
    $uCnt37 = (int) $pdo->query("SELECT COUNT(*) FROM users")->fetchColumn();
    $bCnt37 = (int) $pdo->query("SELECT COUNT(*) FROM tour_bookings")->fetchColumn();
    $bCode37 = (string) $pdo->query("SELECT booking_code FROM tour_bookings WHERE id = 1")->fetchColumn();
    recordResult($results, $passCount, $failCount, 37, '[02.2] Du lieu users va tour_bookings khong doi sau migration/rollback', $uCnt37 === 6 && $bCnt37 === 1 && $bCode37 === 'BK-TEST-005', "users={$uCnt37}, bookings={$bCnt37}");

    // 24. [FIX 06] Migration 004 chay do -> Migration 005 phuc hoi thanh cong & idempotent.
    $adminPdo->exec("DROP DATABASE IF EXISTS `{$partialDbName}`");
    runSqlScript($adminPdo, buildPre004Schema($fullSchema, $partialDbName));
    $partialPdo = connectDb($host, $port, $partialDbName, $user, $pass);
    $partialPdo->exec("
        ALTER TABLE location_shares
          ADD CONSTRAINT chk_location_shares_is_enabled CHECK (is_enabled IN (0, 1)),
          ADD KEY idx_location_shares_group_enabled (group_id, is_enabled, user_id);
    ");
    runSqlScript($partialPdo, $migration005Sql);
    $altB24 = (int) $partialPdo->query("SHOW SESSION STATUS LIKE 'Com_alter_table'")->fetch()['Value'];
    runSqlScript($partialPdo, $migration005Sql);
    $altA24 = (int) $partialPdo->query("SHOW SESSION STATUS LIKE 'Com_alter_table'")->fetch()['Value'];
    $partialChecks = (int) $partialPdo->query("
        SELECT COUNT(*) FROM information_schema.TABLE_CONSTRAINTS
        WHERE TABLE_SCHEMA = DATABASE()
          AND TABLE_NAME IN ('location_shares', 'group_locations')
          AND CONSTRAINT_TYPE = 'CHECK'
    ")->fetchColumn();
    recordResult($results, $passCount, $failCount, 24, '[FIX 06] Migration 005 phuc hoi DB chay do 004 & chay lap 0 ALTER', $partialChecks === 5 && ($altA24 - $altB24) === 0, "CHECK={$partialChecks}, rerun ALTER=0");

    // 25. [FIX 06] Full schema cai moi + 005 no-op (0 ALTER).
    $adminPdo->exec("DROP DATABASE IF EXISTS `{$freshDbName}`");
    runSqlScript($adminPdo, str_replace('cmp177_tour_manager', $freshDbName, $fullSchema));
    $freshPdo = connectDb($host, $port, $freshDbName, $user, $pass);
    $altB25 = (int) $freshPdo->query("SHOW SESSION STATUS LIKE 'Com_alter_table'")->fetch()['Value'];
    runSqlScript($freshPdo, $migration005Sql);
    $altA25 = (int) $freshPdo->query("SHOW SESSION STATUS LIKE 'Com_alter_table'")->fetch()['Value'];
    $freshTables = (int) $freshPdo->query("SELECT COUNT(*) FROM information_schema.TABLES WHERE TABLE_SCHEMA = DATABASE() AND TABLE_TYPE = 'BASE TABLE'")->fetchColumn();
    $freshFks = (int) $freshPdo->query("SELECT COUNT(*) FROM information_schema.REFERENTIAL_CONSTRAINTS WHERE CONSTRAINT_SCHEMA = DATABASE()")->fetchColumn();
    $freshChecks = (int) $freshPdo->query("
        SELECT COUNT(*) FROM information_schema.TABLE_CONSTRAINTS
        WHERE TABLE_SCHEMA = DATABASE()
          AND TABLE_NAME IN ('location_shares', 'group_locations')
          AND CONSTRAINT_TYPE = 'CHECK'
    ")->fetchColumn();
    recordResult($results, $passCount, $failCount, 25, '[FIX 06] Full schema cai moi + 005 no-op (0 ALTER)', $freshTables === 17 && $freshFks === 25 && $freshChecks === 5 && ($altA25 - $altB25) === 0, "tables={$freshTables}, fks={$freshFks}, checks={$freshChecks}, rerun ALTER=0");

    // 38-41. [FIX 08.1.5] Kiem thu Migration 007 (state_revision) & rollback tren DB co lap.
    $mig007Sql = file_get_contents($rootDir . '/backend/database/migrations/007_gps_sharing_state_revision.sql');
    $rb007Sql = file_get_contents($rootDir . '/backend/database/migrations/007_gps_sharing_state_revision_rollback.sql');
    $mig007DbName = 'cmp177_mig007_' . bin2hex(random_bytes(4));
    $adminPdo->exec("DROP DATABASE IF EXISTS `{$mig007DbName}`");
    runSqlScript($adminPdo, str_replace('cmp177_tour_manager', $mig007DbName, $fullSchema));
    $m7Pdo = connectDb($host, $port, $mig007DbName, $user, $pass);

    // Kiem tra Migration 007 tren Full Schema la no-op (0 ALTER).
    $altB38Fresh = (int) $m7Pdo->query("SHOW SESSION STATUS LIKE 'Com_alter_table'")->fetch()['Value'];
    runSqlScript($m7Pdo, $mig007Sql);
    $altA38Fresh = (int) $m7Pdo->query("SHOW SESSION STATUS LIKE 'Com_alter_table'")->fetch()['Value'];
    $fullSchema007Noop = ($altA38Fresh - $altB38Fresh) === 0;

    // Seed du lieu nghiep vu + rollback 007 de mo phong DB pre-007.
    $m7Pdo->exec("INSERT INTO users (id, full_name, email, password_hash) VALUES (1, 'A', 'm7_a@test.local', 'h'), (2, 'B', 'm7_b@test.local', 'h'), (3, 'C', 'm7_c@test.local', 'h')");
    $m7Pdo->exec("INSERT INTO tours (id, title, destination, duration_days, price_vnd, status) VALUES (1, 'Tour M7', 'Da Lat', 1, 100000, 'published')");
    $m7Pdo->exec("INSERT INTO tour_departures (id, tour_id, starts_at_utc, status) VALUES (1, 1, '2026-12-20 00:00:00', 'scheduled')");
    $m7Pdo->exec("INSERT INTO tour_groups (id, departure_id, name, status) VALUES (10, 1, 'Group M7', 'active')");
    $m7Pdo->exec("INSERT INTO group_members (group_id, user_id, role, status, joined_at_utc) VALUES (10, 1, 'leader', 'active', UTC_TIMESTAMP()), (10, 2, 'member', 'active', UTC_TIMESTAMP()), (10, 3, 'member', 'active', UTC_TIMESTAMP())");
    $m7Pdo->exec("INSERT INTO location_shares (group_id, user_id, is_enabled, consent_version, state_revision, consent_updated_at_utc) VALUES (10, 1, 1, 3, 9, UTC_TIMESTAMP(3)), (10, 2, 0, 2, 5, UTC_TIMESTAMP(3)), (10, 3, 0, 0, 0, UTC_TIMESTAMP(3))");
    $m7Pdo->exec("INSERT INTO group_locations (group_id, user_id, latitude, longitude, accuracy_m, consent_version, captured_at_utc, received_at_utc) VALUES (10, 1, 10.8000000, 106.7000000, 5.00, 3, UTC_TIMESTAMP(3), UTC_TIMESTAMP(3))");

    // Rollback 007 -> kiem tra cot bi go nhung du lieu nghiep vu duoc bao toan.
    runSqlScript($m7Pdo, $rb007Sql);
    $hasColAfterRb = (int) $m7Pdo->query("SELECT COUNT(*) FROM information_schema.COLUMNS WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'location_shares' AND COLUMN_NAME = 'state_revision'")->fetchColumn();
    $locCountAfterRb = (int) $m7Pdo->query("SELECT COUNT(*) FROM group_locations WHERE group_id = 10 AND user_id = 1")->fetchColumn();
    $u1VerAfterRb = (int) $m7Pdo->query("SELECT consent_version FROM location_shares WHERE group_id = 10 AND user_id = 1")->fetchColumn();
    $u1EnAfterRb = (int) $m7Pdo->query("SELECT is_enabled FROM location_shares WHERE group_id = 10 AND user_id = 1")->fetchColumn();
    recordResult(
        $results,
        $passCount,
        $failCount,
        38,
        '[08.1.5] Migration 007 rollback go state_revision, bao toan is_enabled/consent_version/group_locations',
        $fullSchema007Noop && $hasColAfterRb === 0 && $locCountAfterRb === 1 && $u1VerAfterRb === 3 && $u1EnAfterRb === 1,
        "fullSchemaNoop=" . ($fullSchema007Noop ? 'true' : 'false') . ", hasCol={$hasColAfterRb}, loc={$locCountAfterRb}"
    );

    // Chay Migration 007 lan 1 tren DB pre-007 -> kiem tra metadata cot + backfill.
    runSqlScript($m7Pdo, $mig007Sql);
    $colMeta39 = $m7Pdo->query("
        SELECT COLUMN_TYPE, IS_NULLABLE, COLUMN_DEFAULT
        FROM information_schema.COLUMNS
        WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'location_shares' AND COLUMN_NAME = 'state_revision'
    ")->fetch();
    $revs39 = $m7Pdo->query("SELECT user_id, state_revision FROM location_shares WHERE group_id = 10 ORDER BY user_id")->fetchAll(PDO::FETCH_KEY_PAIR);
    $metaOk39 = $colMeta39 !== false
        && stripos((string) $colMeta39['COLUMN_TYPE'], 'bigint') !== false
        && stripos((string) $colMeta39['COLUMN_TYPE'], 'unsigned') !== false
        && $colMeta39['IS_NULLABLE'] === 'NO'
        && (string) $colMeta39['COLUMN_DEFAULT'] === '0';
    $backfillOk39 = (int) ($revs39[1] ?? -1) === 3 && (int) ($revs39[2] ?? -1) === 2 && (int) ($revs39[3] ?? -1) === 0;
    recordResult(
        $results,
        $passCount,
        $failCount,
        39,
        '[08.1.5] Migration 007 lan 1 tao cot BIGINT UNSIGNED NOT NULL DEFAULT 0 & backfill dung',
        $metaOk39 && $backfillOk39,
        "type=" . ($colMeta39['COLUMN_TYPE'] ?? 'none') . ", revs=" . json_encode($revs39)
    );

    // Tang state_revision cua user 1 len 9, chay lai Migration 007 lan 2 -> idempotent (0 ALTER) & khong ghi de gia tri cao hon.
    $m7Pdo->exec("UPDATE location_shares SET state_revision = 9 WHERE group_id = 10 AND user_id = 1");
    $altB40 = (int) $m7Pdo->query("SHOW SESSION STATUS LIKE 'Com_alter_table'")->fetch()['Value'];
    runSqlScript($m7Pdo, $mig007Sql);
    $altA40 = (int) $m7Pdo->query("SHOW SESSION STATUS LIKE 'Com_alter_table'")->fetch()['Value'];
    $u1Rev40 = (int) $m7Pdo->query("SELECT state_revision FROM location_shares WHERE group_id = 10 AND user_id = 1")->fetchColumn();
    recordResult(
        $results,
        $passCount,
        $failCount,
        40,
        '[08.1.5] Migration 007 lan 2 idempotent (0 ALTER) & khong ghi de state_revision cao hon',
        ($altA40 - $altB40) === 0 && $u1Rev40 === 9,
        "alter=" . ($altA40 - $altB40) . ", u1Rev={$u1Rev40}"
    );

    // Mo phong Migration 007 bi gian doan sau ADD COLUMN truoc backfill (state_revision = 0 du consent_version = 2) -> chay lai phuc hoi backfill.
    $m7Pdo->exec("UPDATE location_shares SET state_revision = 0 WHERE group_id = 10 AND user_id = 2");
    $altB41 = (int) $m7Pdo->query("SHOW SESSION STATUS LIKE 'Com_alter_table'")->fetch()['Value'];
    runSqlScript($m7Pdo, $mig007Sql);
    $altA41 = (int) $m7Pdo->query("SHOW SESSION STATUS LIKE 'Com_alter_table'")->fetch()['Value'];
    $u2Rev41 = (int) $m7Pdo->query("SELECT state_revision FROM location_shares WHERE group_id = 10 AND user_id = 2")->fetchColumn();
    $u1Rev41 = (int) $m7Pdo->query("SELECT state_revision FROM location_shares WHERE group_id = 10 AND user_id = 1")->fetchColumn();
    recordResult(
        $results,
        $passCount,
        $failCount,
        41,
        '[08.1.5] Migration 007 phuc hoi khi gian doan giua ADD COLUMN va backfill (0 ALTER)',
        ($altA41 - $altB41) === 0 && $u2Rev41 === 2 && $u1Rev41 === 9,
        "alter=" . ($altA41 - $altB41) . ", u2Rev={$u2Rev41}, u1Rev={$u1Rev41}"
    );

    // Don dep toan bo DB kiem thu co lap.
    $adminPdo->exec("DROP DATABASE IF EXISTS `{$mig007DbName}`");
    $adminPdo->exec("DROP DATABASE IF EXISTS `{$dbName}`");
    $adminPdo->exec("DROP DATABASE IF EXISTS `{$partialDbName}`");
    $adminPdo->exec("DROP DATABASE IF EXISTS `{$freshDbName}`");
    $adminPdo->exec("DROP DATABASE IF EXISTS `{$interruptedDbName}`");
    $adminPdo->exec("DROP DATABASE IF EXISTS `{$corruptDbName}`");

    echo "\nSUMMARY: {$passCount} PASS, {$failCount} FAIL\n";
    exit($failCount === 0 ? 0 : 1);
} catch (Throwable $e) {
    fwrite(STDERR, "TEST HARNESS ERROR: {$e->getMessage()}\n");
    exit(1);
}
