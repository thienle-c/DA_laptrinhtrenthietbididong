<?php
declare(strict_types=1);

/**
 * Kiem thu SQL tu dong cho Prompt 02 (Database GPS - Thien).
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
$migrationPath = $rootDir . '/backend/database/migrations/004_gps_location_hardening.sql';
$rollbackPath = $rootDir . '/backend/database/migrations/004_gps_location_hardening_rollback.sql';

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

function runMultiSql(PDO $pdo, string $sql): void
{
    $statements = array_filter(
        array_map('trim', preg_split('/;\s*(?:\r?\n|$)/', $sql) ?: []),
        static function (string $stmt): bool {
            $lines = array_filter(
                array_map('trim', explode("\n", $stmt)),
                static fn(string $line): bool => $line !== '' && !str_starts_with($line, '--')
            );
            return count($lines) > 0;
        }
    );
    foreach ($statements as $statement) {
        $pdo->exec($statement);
    }
}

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

    // Tao database kiem thu moi theo cau truc TRUOC migration 004 de kiem thu nang cap thuc te.
    $adminPdo->exec("DROP DATABASE IF EXISTS `{$dbName}`");
    $baseSchema = file_get_contents($schemaPath);
    if ($baseSchema === false) {
        throw new RuntimeException('Khong doc duoc schema goc.');
    }
    // Thay ten DB sang DB kiem thu co lap.
    $baseSchema = str_replace('cmp177_tour_manager', $dbName, $baseSchema);
    // Loai bo cac dong CHECK va index moi cua 004 de mo phong schema hien huu truoc khi chay 004.
    $linesToStrip = [
        '  KEY idx_location_shares_group_enabled (group_id, is_enabled, user_id),',
        '  CONSTRAINT chk_location_shares_is_enabled CHECK (is_enabled IN (0, 1)),',
        '  KEY idx_group_locations_group_received (group_id, received_at_utc),',
        '  CONSTRAINT chk_group_locations_latitude CHECK (latitude >= -90.0000000 AND latitude <= 90.0000000),',
        '  CONSTRAINT chk_group_locations_longitude CHECK (longitude >= -180.0000000 AND longitude <= 180.0000000),',
        '  CONSTRAINT chk_group_locations_accuracy CHECK (accuracy_m IS NULL OR accuracy_m >= 0.00),',
    ];
    $pre004Schema = str_replace(
        array_map(static fn(string $l): string => $l . "\r\n", $linesToStrip),
        '',
        $baseSchema
    );
    $pre004Schema = str_replace(
        array_map(static fn(string $l): string => $l . "\n", $linesToStrip),
        '',
        $pre004Schema
    );
    runMultiSql($adminPdo, $pre004Schema);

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

    // 1. Migration chay thanh cong.
    $migrationSql = file_get_contents($migrationPath);
    if ($migrationSql === false) {
        throw new RuntimeException('Khong doc duoc migration 004.');
    }
    runMultiSql($pdo, $migrationSql);
    $checkCount = (int) $pdo->query("
        SELECT COUNT(*) FROM information_schema.TABLE_CONSTRAINTS
        WHERE TABLE_SCHEMA = DATABASE()
          AND TABLE_NAME IN ('location_shares', 'group_locations')
          AND CONSTRAINT_TYPE = 'CHECK'
    ")->fetchColumn();
    recordResult($results, $passCount, $failCount, 1, 'Migration 004 chay thanh cong', $checkCount === 4, "CHECK constraints = {$checkCount}");

    // 2. Khoa chinh hoat dong dung.
    $pdo->exec("INSERT INTO location_shares (group_id, user_id) VALUES (10, 1)");
    $dupShareErr = expectSqlFailure($pdo, "INSERT INTO location_shares (group_id, user_id) VALUES (10, 1)");
    recordResult($results, $passCount, $failCount, 2, 'Khoa chinh location_shares (group_id, user_id)', $dupShareErr !== null, 'Chan ban ghi trung PK');

    // 3. Khoa ngoai hoat dong dung (booked-only user 5 khong co trong group_members bi chan; group_locations khong co share bi chan).
    $fkMemberErr = expectSqlFailure($pdo, "INSERT INTO location_shares (group_id, user_id, is_enabled) VALUES (10, 5, 1)");
    $fkShareErr = expectSqlFailure($pdo, "
        INSERT INTO group_locations (group_id, user_id, latitude, longitude, accuracy_m, captured_at_utc)
        VALUES (10, 2, 10.8017000, 106.7145000, 10.0, UTC_TIMESTAMP())
    ");
    recordResult(
        $results,
        $passCount,
        $failCount,
        3,
        'Khoa ngoai fk_location_shares_membership va fk_group_locations_share',
        $fkMemberErr !== null && $fkShareErr !== null,
        'Chan user chi dat tour chua vao doan & chan toa do khong co ban ghi share'
    );

    // 4. Khong tao nhieu ban ghi vi tri cho cung thanh vien trong cung doan.
    $pdo->exec("UPDATE location_shares SET is_enabled = 1, consent_updated_at_utc = UTC_TIMESTAMP() WHERE group_id = 10 AND user_id = 1");
    $pdo->exec("
        INSERT INTO group_locations (group_id, user_id, latitude, longitude, accuracy_m, captured_at_utc, received_at_utc)
        VALUES (10, 1, 10.8017000, 106.7145000, 8.50, '2026-12-16 05:00:00', UTC_TIMESTAMP())
    ");
    $dupLocErr = expectSqlFailure($pdo, "
        INSERT INTO group_locations (group_id, user_id, latitude, longitude, accuracy_m, captured_at_utc, received_at_utc)
        VALUES (10, 1, 10.8020000, 106.7150000, 9.00, '2026-12-16 05:01:00', UTC_TIMESTAMP())
    ");
    recordResult($results, $passCount, $failCount, 4, 'Khong tao nhieu ban ghi vi tri cung thanh vien/doan', $dupLocErr !== null, 'PK (group_id, user_id) tren group_locations');

    // 5. Khong chap nhan toa do ngoai pham vi, accuracy am, is_enabled ngoai 0/1.
    $badLatErr = expectSqlFailure($pdo, "UPDATE group_locations SET latitude = 91.0000000 WHERE group_id = 10 AND user_id = 1");
    $badLngErr = expectSqlFailure($pdo, "UPDATE group_locations SET longitude = -181.0000000 WHERE group_id = 10 AND user_id = 1");
    $badAccErr = expectSqlFailure($pdo, "UPDATE group_locations SET accuracy_m = -1.00 WHERE group_id = 10 AND user_id = 1");
    $badFlagErr = expectSqlFailure($pdo, "UPDATE location_shares SET is_enabled = 2 WHERE group_id = 10 AND user_id = 1");
    recordResult(
        $results,
        $passCount,
        $failCount,
        5,
        'CHECK constraint toa do, do chinh xac va co chia se',
        $badLatErr !== null && $badLngErr !== null && $badAccErr !== null && $badFlagErr !== null,
        'Chan lat=91, lng=-181, accuracy=-1, is_enabled=2'
    );

    // 6. Trang thai chia se mac dinh la tat (0).
    $pdo->exec("INSERT INTO location_shares (group_id, user_id) VALUES (10, 2)");
    $defaultEnabled = (int) $pdo->query("SELECT is_enabled FROM location_shares WHERE group_id = 10 AND user_id = 2")->fetchColumn();
    recordResult($results, $passCount, $failCount, 6, 'Trang thai chia se mac dinh la tat (0)', $defaultEnabled === 0, "is_enabled = {$defaultEnabled}");

    // 7. Cap nhat vi tri moi nhat (UPSERT).
    $upsertSql = "
        INSERT INTO group_locations (group_id, user_id, latitude, longitude, accuracy_m, captured_at_utc, received_at_utc)
        VALUES (:group_id, :user_id, :lat, :lng, :acc, :captured_at, UTC_TIMESTAMP())
        AS new_loc
        ON DUPLICATE KEY UPDATE
          latitude = IF(new_loc.captured_at_utc >= group_locations.captured_at_utc, new_loc.latitude, group_locations.latitude),
          longitude = IF(new_loc.captured_at_utc >= group_locations.captured_at_utc, new_loc.longitude, group_locations.longitude),
          accuracy_m = IF(new_loc.captured_at_utc >= group_locations.captured_at_utc, new_loc.accuracy_m, group_locations.accuracy_m),
          received_at_utc = IF(new_loc.captured_at_utc >= group_locations.captured_at_utc, new_loc.received_at_utc, group_locations.received_at_utc),
          captured_at_utc = IF(new_loc.captured_at_utc >= group_locations.captured_at_utc, new_loc.captured_at_utc, group_locations.captured_at_utc)
    ";
    $upsertStmt = $pdo->prepare($upsertSql);
    $upsertStmt->execute([
        ':group_id' => 10,
        ':user_id' => 1,
        ':lat' => '10.8055000',
        ':lng' => '106.7188000',
        ':acc' => '6.25',
        ':captured_at' => '2026-12-16 05:05:00',
    ]);
    $row7 = $pdo->query("SELECT latitude, longitude, accuracy_m, captured_at_utc FROM group_locations WHERE group_id = 10 AND user_id = 1")->fetch();
    $ok7 = $row7['latitude'] === '10.8055000' && $row7['captured_at_utc'] === '2026-12-16 05:05:00';
    recordResult($results, $passCount, $failCount, 7, 'Cap nhat vi tri moi nhat', $ok7, "lat={$row7['latitude']}, captured={$row7['captured_at_utc']}");

    // 8. Khong de vi tri cu ghi de vi tri moi.
    $upsertStmt->execute([
        ':group_id' => 10,
        ':user_id' => 1,
        ':lat' => '10.7000000',
        ':lng' => '106.6000000',
        ':acc' => '50.00',
        ':captured_at' => '2026-12-16 04:55:00',
    ]);
    $row8 = $pdo->query("SELECT latitude, captured_at_utc FROM group_locations WHERE group_id = 10 AND user_id = 1")->fetch();
    $ok8 = $row8['latitude'] === '10.8055000' && $row8['captured_at_utc'] === '2026-12-16 05:05:00';
    recordResult($results, $passCount, $failCount, 8, 'Khong de vi tri cu ghi de vi tri moi', $ok8, "Giu nguyen lat={$row8['latitude']}, captured={$row8['captured_at_utc']}");

    // 9. Truy van thanh vien dang chia se trong mot doan.
    $pdo->exec("
        UPDATE location_shares SET is_enabled = 1, consent_updated_at_utc = UTC_TIMESTAMP() - INTERVAL 10 SECOND WHERE group_id = 10 AND user_id = 2;
        INSERT INTO group_locations (group_id, user_id, latitude, longitude, accuracy_m, captured_at_utc, received_at_utc)
        VALUES (10, 2, 10.8033000, 106.7166000, 12.00, UTC_TIMESTAMP(), UTC_TIMESTAMP());
    ");
    $liveQuerySql = "
        SELECT gm.group_id, gm.user_id, u.full_name, gm.role,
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
          AND gl.received_at_utc >= ls.consent_updated_at_utc
          AND gl.received_at_utc >= UTC_TIMESTAMP() - INTERVAL :ttl_seconds SECOND
        ORDER BY FIELD(gm.role, 'leader', 'guide', 'member'), gl.received_at_utc DESC
    ";
    $liveStmt = $pdo->prepare($liveQuerySql);
    $liveStmt->execute([':group_id' => 10, ':ttl_seconds' => 180]);
    $liveRows9 = $liveStmt->fetchAll();
    $ok9 = count($liveRows9) === 2 && (int) $liveRows9[0]['user_id'] === 1 && $liveRows9[0]['role'] === 'leader';
    recordResult($results, $passCount, $failCount, 9, 'Truy van thanh vien dang chia se trong doan A', $ok9, 'Tra ve 2 thanh vien (leader truoc, member sau)');

    // 10. Khong tra ve vi tri cua nguoi da tat chia se (user 2 tat chia se -> xoa toa do trong cung transaction).
    $pdo->beginTransaction();
    $pdo->exec("UPDATE location_shares SET is_enabled = 0, consent_updated_at_utc = UTC_TIMESTAMP() WHERE group_id = 10 AND user_id = 2");
    $pdo->exec("DELETE FROM group_locations WHERE group_id = 10 AND user_id = 2");
    $pdo->commit();
    $liveStmt->execute([':group_id' => 10, ':ttl_seconds' => 180]);
    $liveIds10 = array_map(static fn(array $r): int => (int) $r['user_id'], $liveStmt->fetchAll());
    recordResult($results, $passCount, $failCount, 10, 'Khong tra ve vi tri nguoi da tat chia se', $liveIds10 === [1], 'Chi con user_id=1');

    // 11. Khong tra ve vi tri qua han trong truy van vi tri truc tiep (user 3 co vi tri cu hon 180s).
    $pdo->exec("
        INSERT INTO location_shares (group_id, user_id, is_enabled, consent_updated_at_utc)
        VALUES (10, 3, 1, UTC_TIMESTAMP() - INTERVAL 600 SECOND);
        INSERT INTO group_locations (group_id, user_id, latitude, longitude, accuracy_m, captured_at_utc, received_at_utc)
        VALUES (10, 3, 10.8099000, 106.7199000, 15.00, UTC_TIMESTAMP() - INTERVAL 400 SECOND, UTC_TIMESTAMP() - INTERVAL 400 SECOND);
    ");
    $liveStmt->execute([':group_id' => 10, ':ttl_seconds' => 180]);
    $liveIds11 = array_map(static fn(array $r): int => (int) $r['user_id'], $liveStmt->fetchAll());
    recordResult($results, $passCount, $failCount, 11, 'Khong tra ve vi tri qua han (TTL=180s)', $liveIds11 === [1], 'Loai bo user_id=3 (received 400s truoc)');

    // 12. Khong tron du lieu vi tri giua hai doan (Doan B co user 4 dang chia se).
    $pdo->exec("
        INSERT INTO location_shares (group_id, user_id, is_enabled, consent_updated_at_utc)
        VALUES (20, 4, 1, UTC_TIMESTAMP() - INTERVAL 10 SECOND);
        INSERT INTO group_locations (group_id, user_id, latitude, longitude, accuracy_m, captured_at_utc, received_at_utc)
        VALUES (20, 4, 11.9404000, 108.4583000, 9.00, UTC_TIMESTAMP(), UTC_TIMESTAMP());
    ");
    $liveStmt->execute([':group_id' => 10, ':ttl_seconds' => 180]);
    $liveIds12A = array_map(static fn(array $r): int => (int) $r['user_id'], $liveStmt->fetchAll());
    $liveStmt->execute([':group_id' => 20, ':ttl_seconds' => 180]);
    $liveIds12B = array_map(static fn(array $r): int => (int) $r['user_id'], $liveStmt->fetchAll());
    recordResult($results, $passCount, $failCount, 12, 'Khong tron du lieu vi tri giua doan A va doan B', $liveIds12A === [1] && $liveIds12B === [4], 'Doan A=[1], Doan B=[4]');

    // 13. Xu ly quan he khi thanh vien roi doan (status='left').
    $pdo->exec("UPDATE group_members SET status = 'left' WHERE group_id = 10 AND user_id = 1");
    $liveStmt->execute([':group_id' => 10, ':ttl_seconds' => 180]);
    $liveIds13 = $liveStmt->fetchAll();
    recordResult($results, $passCount, $failCount, 13, 'Thanh vien roi doan (status=left) ngung hien thi vi tri', count($liveIds13) === 0, 'Tra ve 0 ban ghi cho doan A');

    // 14. Bat lai chia se khong lam xuat hien vi tri cu.
    // Truong hop 14a: user 2 bat lai sau khi da xoa group_locations khi tat -> 0 ban ghi.
    $pdo->exec("UPDATE location_shares SET is_enabled = 1, consent_updated_at_utc = UTC_TIMESTAMP() WHERE group_id = 10 AND user_id = 2");
    // Truong hop 14b: ngay ca neu ban ghi cu van con (user 3), consent_updated_at_utc moi hon received_at_utc cu -> khong hien thi.
    $pdo->exec("UPDATE location_shares SET is_enabled = 1, consent_updated_at_utc = UTC_TIMESTAMP() WHERE group_id = 10 AND user_id = 3");
    $liveStmt->execute([':group_id' => 10, ':ttl_seconds' => 180]);
    $liveIds14 = $liveStmt->fetchAll();
    recordResult($results, $passCount, $failCount, 14, 'Bat lai chia se khong lam xuat hien vi tri cu', count($liveIds14) === 0, 'Ca user 2 va user 3 deu khong lo toa do cu');

    // 15. Cac bang nghiep vu cu khong bi anh huong.
    $tableCount = (int) $pdo->query("SELECT COUNT(*) FROM information_schema.TABLES WHERE TABLE_SCHEMA = DATABASE() AND TABLE_TYPE = 'BASE TABLE'")->fetchColumn();
    $fkCount = (int) $pdo->query("SELECT COUNT(*) FROM information_schema.REFERENTIAL_CONSTRAINTS WHERE CONSTRAINT_SCHEMA = DATABASE()")->fetchColumn();
    $userCount = (int) $pdo->query("SELECT COUNT(*) FROM users")->fetchColumn();
    $bookingCount = (int) $pdo->query("SELECT COUNT(*) FROM tour_bookings")->fetchColumn();
    recordResult(
        $results,
        $passCount,
        $failCount,
        15,
        'Cac bang nghiep vu cu khong bi anh huong',
        $tableCount === 16 && $fkCount === 24 && $userCount === 5 && $bookingCount === 1,
        "tables={$tableCount}, fks={$fkCount}, users={$userCount}, bookings={$bookingCount}"
    );

    // 16. Rollback migration 004 tren database kiem thu (khong mat du lieu dang ton tai).
    $beforeRows = (int) $pdo->query("SELECT COUNT(*) FROM group_locations")->fetchColumn();
    $rollbackSql = file_get_contents($rollbackPath);
    if ($rollbackSql === false) {
        throw new RuntimeException('Khong doc duoc rollback 004.');
    }
    runMultiSql($pdo, $rollbackSql);
    $remainingChecks = (int) $pdo->query("
        SELECT COUNT(*) FROM information_schema.TABLE_CONSTRAINTS
        WHERE TABLE_SCHEMA = DATABASE()
          AND TABLE_NAME IN ('location_shares', 'group_locations')
          AND CONSTRAINT_TYPE = 'CHECK'
    ")->fetchColumn();
    $afterRows = (int) $pdo->query("SELECT COUNT(*) FROM group_locations")->fetchColumn();
    recordResult(
        $results,
        $passCount,
        $failCount,
        16,
        'Rollback migration 004 an toan tren DB kiem thu',
        $remainingChecks === 0 && $afterRows === $beforeRows,
        "CHECK con lai={$remainingChecks}, so dong group_locations giu nguyen={$afterRows}"
    );

    // Don dep DB kiem thu co lap.
    $adminPdo->exec("DROP DATABASE IF EXISTS `{$dbName}`");

    echo "\nSUMMARY: {$passCount} PASS, {$failCount} FAIL\n";
    exit($failCount === 0 ? 0 : 1);
} catch (Throwable $e) {
    fwrite(STDERR, "TEST HARNESS ERROR: {$e->getMessage()}\n");
    exit(1);
}
