<?php
declare(strict_types=1);

/**
 * Bộ kiểm thử tích hợp HTTP thực tế cho PROMPT 03 (PHP REST API GPS & Chia sẻ vị trí).
 *
 * Gửi request HTTP thật tới PHP server (`php -S 127.0.0.1:<port> -t backend/api`)
 * kết nối tới MySQL cô lập (`cmp177_gps_api_test_<8 hex>`).
 * Không dùng mock cho HTTP routing/auth/database; không chạm database dùng chung.
 */

$dbHost = getenv('CMP177_DB_HOST') ?: '127.0.0.1';
$dbPort = (int) (getenv('CMP177_DB_PORT') ?: 3307);
$dbName = getenv('CMP177_DB_NAME') ?: '';
$dbUser = getenv('CMP177_DB_USER') ?: 'root';
$dbPass = getenv('CMP177_DB_PASS');
if ($dbPass === false) {
    $dbPass = '';
}
$apiBase = rtrim(getenv('CMP177_API_BASE_URL') ?: 'http://127.0.0.1:8089', '/');

if (!preg_match('/^cmp177_gps_api_test_[a-f0-9]{8}$/', $dbName)) {
    fwrite(STDERR, "ERROR: CMP177_DB_NAME phải có dạng cmp177_gps_api_test_<8 hex>.\n");
    exit(1);
}

$rootDir = dirname(__DIR__, 2);
require_once $rootDir . '/backend/core/LocationRepository.php';
require_once $rootDir . '/backend/core/LocationRateLimiter.php';
require_once $rootDir . '/backend/core/LocationApiException.php';

/**
 * Gửi request HTTP thật qua stream context (không phụ thuộc ext-curl).
 *
 * @return array{status:int, headers:array<string,string>, body:array<string,mixed>|null, raw:string}
 */
function httpRequest(string $method, string $url, ?string $token = null, ?array $jsonBody = null): array
{
    $headers = ['Accept: application/json'];
    if ($token !== null) {
        $headers[] = 'Authorization: Bearer ' . $token;
    }
    $content = '';
    if ($jsonBody !== null) {
        $headers[] = 'Content-Type: application/json';
        $content = json_encode($jsonBody, JSON_UNESCAPED_UNICODE | JSON_UNESCAPED_SLASHES) ?: '{}';
    }

    $ctx = stream_context_create([
        'http' => [
            'method' => $method,
            'header' => implode("\r\n", $headers) . "\r\n",
            'content' => $content,
            'ignore_errors' => true,
            'timeout' => 10,
        ],
    ]);

    $raw = @file_get_contents($url, false, $ctx);
    if ($raw === false) {
        return ['status' => 0, 'headers' => [], 'body' => null, 'raw' => ''];
    }

    $respHeaders = [];
    $status = 0;
    foreach ($http_response_header ?? [] as $line) {
        if (preg_match('/^HTTP\/\S+\s+(\d{3})/', $line, $m)) {
            $status = (int) $m[1];
        } elseif (str_contains($line, ':')) {
            [$k, $v] = explode(':', $line, 2);
            $respHeaders[strtolower(trim($k))] = trim($v);
        }
    }

    $decoded = json_decode($raw, true);
    return [
        'status' => $status,
        'headers' => $respHeaders,
        'body' => is_array($decoded) ? $decoded : null,
        'raw' => $raw,
    ];
}

// Chế độ worker con cho kiểm thử đồng thời (gửi HTTP song song từ tiến trình độc lập).
if (isset($argv[1]) && $argv[1] === '--http-worker') {
    $method = (string) $argv[2];
    $url = (string) $argv[3];
    $token = (string) $argv[4];
    $payloadJson = (string) ($argv[5] ?? 'null');
    $delayMs = (int) ($argv[6] ?? 0);
    if ($delayMs > 0) {
        usleep($delayMs * 1000);
    }
    $payload = $payloadJson === 'null' ? null : json_decode($payloadJson, true);
    $res = httpRequest($method, $url, $token !== '' ? $token : null, is_array($payload) ? $payload : null);
    echo json_encode($res) . "\n";
    exit(0);
}

function spawnHttpWorker(string $method, string $url, string $token, ?array $payload = null, int $delayMs = 0): array
{
    $payloadJson = $payload === null ? 'null' : (json_encode($payload) ?: 'null');
    $cmd = [PHP_BINARY, __FILE__, '--http-worker', $method, $url, $token, $payloadJson, (string) $delayMs];
    $proc = proc_open($cmd, [0 => ['pipe', 'r'], 1 => ['pipe', 'w'], 2 => ['pipe', 'w']], $pipes);
    if (!is_resource($proc)) {
        throw new RuntimeException('Không tạo được HTTP worker song song.');
    }
    fclose($pipes[0]);
    return ['proc' => $proc, 'stdout' => $pipes[1], 'stderr' => $pipes[2]];
}

function finishHttpWorker(array $w): array
{
    $out = stream_get_contents($w['stdout']) ?: '';
    fclose($w['stdout']);
    fclose($w['stderr']);
    proc_close($w['proc']);
    $decoded = json_decode(trim($out), true);
    return is_array($decoded) ? $decoded : ['status' => 0, 'body' => null, 'raw' => trim($out)];
}

function isoUtcNow(int $offsetSeconds = 0, int $addMs = 0): string
{
    $micro = microtime(true) + $offsetSeconds + ($addMs / 1000.0);
    $sec = (int) floor($micro);
    $ms = (int) round(($micro - $sec) * 1000);
    if ($ms >= 1000) {
        $sec++;
        $ms -= 1000;
    }
    return gmdate('Y-m-d\TH:i:s', $sec) . sprintf('.%03dZ', $ms);
}

function runSqlScript(PDO $pdo, string $sql): void
{
    $delimiter = ';';
    $buffer = '';
    foreach (preg_split('/\r?\n/', $sql) ?: [] as $line) {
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
                $pdo->exec($stmt);
            }
            $buffer = '';
        }
    }
    $rem = trim($buffer);
    if ($rem !== '') {
        $pdo->exec($rem);
    }
}

$passCount = 0;
$failCount = 0;
$check = static function (int $id, string $label, bool $ok, string $detail = '') use (&$passCount, &$failCount): void {
    if ($ok) {
        $passCount++;
    } else {
        $failCount++;
    }
    echo sprintf("[%02d] %-4s %s%s\n", $id, $ok ? 'PASS' : 'FAIL', $label, $detail !== '' ? " — {$detail}" : '');
};

try {
    $adminPdo = new PDO(
        sprintf('mysql:host=%s;port=%d;charset=utf8mb4', $dbHost, $dbPort),
        $dbUser,
        $dbPass,
        [PDO::ATTR_ERRMODE => PDO::ERRMODE_EXCEPTION, PDO::ATTR_DEFAULT_FETCH_MODE => PDO::FETCH_ASSOC]
    );
    $mysqlVer = (string) $adminPdo->query('SELECT VERSION()')->fetchColumn();
    echo "PHP version: " . PHP_VERSION . " | MySQL version: {$mysqlVer}\n";
    echo "Isolated API test DB: {$dbName} | API base: {$apiBase}\n\n";

    $schemaSql = file_get_contents($rootDir . '/backend/database/schema/00_cmp177_full_schema.sql');
    if ($schemaSql === false) {
        throw new RuntimeException('Không đọc được full schema.');
    }
    $adminPdo->exec("DROP DATABASE IF EXISTS `{$dbName}`");
    runSqlScript($adminPdo, str_replace('cmp177_tour_manager', $dbName, $schemaSql));

    $pdo = new PDO(
        sprintf('mysql:host=%s;port=%d;dbname=%s;charset=utf8mb4', $dbHost, $dbPort, $dbName),
        $dbUser,
        $dbPass,
        [PDO::ATTR_ERRMODE => PDO::ERRMODE_EXCEPTION, PDO::ATTR_DEFAULT_FETCH_MODE => PDO::FETCH_ASSOC, PDO::ATTR_EMULATE_PREPARES => false]
    );
    $pdo->exec("SET time_zone = '+00:00'");

    // Tạo dữ liệu người dùng, token, đoàn kiểm thử (không hardcode mật khẩu thật).
    $tokens = [
        'leaderA'    => 'tok_test_leader_a_01',
        'guideA'     => 'tok_test_guide_a_02',
        'memberA1'   => 'tok_test_member_a1_03',
        'memberA2'   => 'tok_test_member_a2_04',
        'invitedA'   => 'tok_test_invited_a_05',
        'outsiderB'  => 'tok_test_outsider_b_06',
        'bookedOnly' => 'tok_test_booked_only_07',
        'lockedUser' => 'tok_test_locked_08',
        'expiredTok' => 'tok_test_expired_09',
        'rateUser'   => 'tok_test_rate_limit_10',
    ];

    $pdo->exec("
        INSERT INTO users (id, full_name, email, phone, password_hash, system_role, status) VALUES
          (1, 'Trưởng đoàn A', 'leader.a@test.local', '0900000001', 'h1', 'user', 'active'),
          (2, 'HDV Đoàn A',    'guide.a@test.local',  '0900000002', 'h2', 'user', 'active'),
          (3, 'Thành viên A1', 'mem.a1@test.local',   '0900000003', 'h3', 'user', 'active'),
          (4, 'Thành viên A2', 'mem.a2@test.local',   '0900000004', 'h4', 'user', 'active'),
          (5, 'Chưa kích hoạt','inv.a@test.local',    '0900000005', 'h5', 'user', 'active'),
          (6, 'Người đoàn B',  'out.b@test.local',    '0900000006', 'h6', 'user', 'active'),
          (7, 'Chỉ đặt tour',  'book@test.local',     '0900000007', 'h7', 'user', 'active'),
          (8, 'Tài khoản khóa','lock@test.local',     '0900000008', 'h8', 'user', 'locked'),
          (9, 'Thành viên RL', 'rl@test.local',       '0900000009', 'h9', 'user', 'active');

        INSERT INTO tours (id, title, destination, duration_days, price_vnd, status) VALUES
          (1, 'Tour Đà Lạt', 'Đà Lạt', 3, 2500000, 'published');
        INSERT INTO tour_departures (id, tour_id, starts_at_utc, status) VALUES
          (1, 1, '2026-12-20 00:00:00', 'scheduled');
        INSERT INTO tour_bookings (id, booking_code, user_id, departure_id, total_price_vnd, status) VALUES
          (1, 'BK-007', 7, 1, 2500000, 'confirmed');
        INSERT INTO tour_groups (id, departure_id, name, status) VALUES
          (10, 1, 'Đoàn A', 'active'),
          (20, 1, 'Đoàn B', 'active'),
          (30, 1, 'Đoàn Đã Xong', 'completed');
        INSERT INTO group_members (group_id, user_id, role, status, joined_at_utc) VALUES
          (10, 1, 'leader', 'active',  UTC_TIMESTAMP()),
          (10, 2, 'guide',  'active',  UTC_TIMESTAMP()),
          (10, 3, 'member', 'active',  UTC_TIMESTAMP()),
          (10, 4, 'member', 'active',  UTC_TIMESTAMP()),
          (10, 5, 'member', 'invited', NULL),
          (10, 9, 'member', 'active',  UTC_TIMESTAMP()),
          (20, 6, 'leader', 'active',  UTC_TIMESTAMP()),
          (30, 1, 'leader', 'active',  UTC_TIMESTAMP());
    ");

    $tokStmt = $pdo->prepare("INSERT INTO user_tokens (user_id, token_hash, expires_at_utc) VALUES (:u, :h, :e)");
    $futureExp = gmdate('Y-m-d H:i:s', time() + 86400);
    $pastExp = gmdate('Y-m-d H:i:s', time() - 3600);
    $tokMap = [
        [1, $tokens['leaderA'], $futureExp],
        [2, $tokens['guideA'], $futureExp],
        [3, $tokens['memberA1'], $futureExp],
        [4, $tokens['memberA2'], $futureExp],
        [5, $tokens['invitedA'], $futureExp],
        [6, $tokens['outsiderB'], $futureExp],
        [7, $tokens['bookedOnly'], $futureExp],
        [8, $tokens['lockedUser'], $futureExp],
        [1, $tokens['expiredTok'], $pastExp],
        [9, $tokens['rateUser'], $futureExp],
    ];
    foreach ($tokMap as [$uid, $plain, $exp]) {
        $tokStmt->execute([':u' => $uid, ':h' => hash('sha256', $plain), ':e' => $exp]);
    }

    // ==================== NHÓM A: XÁC THỰC & PHÂN QUYỀN (01-10) ====================
    $r01 = httpRequest('GET', "{$apiBase}/locations/sharing.php?group_id=10");
    $check(1, 'Request không có token -> 401', $r01['status'] === 401 && ($r01['body']['error']['code'] ?? '') === 'UNAUTHORIZED');

    $r02 = httpRequest('GET', "{$apiBase}/locations/sharing.php?group_id=10", 'invalid_token_xyz');
    $check(2, 'Token không hợp lệ -> 401', $r02['status'] === 401 && ($r02['body']['error']['code'] ?? '') === 'SESSION_EXPIRED');

    $r03 = httpRequest('GET', "{$apiBase}/locations/sharing.php?group_id=10", $tokens['expiredTok']);
    $check(3, 'Token hết hạn -> 401', $r03['status'] === 401 && ($r03['body']['error']['code'] ?? '') === 'SESSION_EXPIRED');

    $r04 = httpRequest('GET', "{$apiBase}/locations/sharing.php?group_id=10", $tokens['lockedUser']);
    $check(4, 'Tài khoản bị khóa -> 401', $r04['status'] === 401 && ($r04['body']['error']['code'] ?? '') === 'SESSION_EXPIRED');

    $r05 = httpRequest('GET', "{$apiBase}/locations/index.php?group_id=10", $tokens['outsiderB']);
    $check(5, 'Người dùng không thuộc đoàn -> 403', $r05['status'] === 403 && ($r05['body']['error']['code'] ?? '') === 'GROUP_ACCESS_DENIED');

    $r06 = httpRequest('GET', "{$apiBase}/locations/sharing.php?group_id=10", $tokens['invitedA']);
    $check(6, 'Thành viên chưa active (invited) -> 403', $r06['status'] === 403 && ($r06['body']['error']['code'] ?? '') === 'GROUP_ACCESS_DENIED');

    $r07 = httpRequest('GET', "{$apiBase}/locations/index.php?group_id=10", $tokens['bookedOnly']);
    $check(7, 'Chỉ đặt tour chưa vào đoàn -> 403', $r07['status'] === 403 && ($r07['body']['error']['code'] ?? '') === 'GROUP_ACCESS_DENIED');

    $r08 = httpRequest('GET', "{$apiBase}/locations/index.php?group_id=20", $tokens['memberA1']);
    $check(8, 'Thành viên đoàn A truy cập đoàn B -> 403', $r08['status'] === 403 && ($r08['body']['error']['code'] ?? '') === 'GROUP_ACCESS_DENIED');

    // 09: Giả mạo user_id=1 và role=leader khi đăng nhập bằng memberA1 (user_id=3, role=member).
    $r09Share = httpRequest('PUT', "{$apiBase}/locations/sharing.php?group_id=10", $tokens['memberA1'], [
        'is_enabled' => true,
        'expected_state_revision' => 0,
        'user_id' => 1,
        'role' => 'leader',
    ]);
    usleep(10000);
    $r09Loc = httpRequest('PUT', "{$apiBase}/locations/me.php?group_id=10", $tokens['memberA1'], [
        'user_id' => 1,
        'role' => 'leader',
        'latitude' => 10.8017,
        'longitude' => 106.7145,
        'accuracy_m' => 8.5,
        'captured_at_utc' => isoUtcNow(),
        'consent_version' => $r09Share['body']['data']['consent_version'] ?? 1,
    ]);
    $check(9, 'Giả mạo user_id/role bị bỏ qua, ghi đúng user_id từ token', $r09Loc['status'] === 200 && ($r09Loc['body']['data']['user_id'] ?? 0) === 3);

    $r10 = httpRequest('GET', "{$apiBase}/locations/index.php?group_id=30", $tokens['leaderA']);
    $check(10, 'Đoàn không còn hoạt động (completed) -> 403', $r10['status'] === 403 && ($r10['body']['error']['code'] ?? '') === 'GROUP_ACCESS_DENIED');

    // ==================== NHÓM B: CHIA SẺ VỊ TRÍ (11-20) ====================
    $r11 = httpRequest('GET', "{$apiBase}/locations/sharing.php?group_id=10", $tokens['memberA2']);
    $d11 = $r11['body']['data'] ?? [];
    $check(11, 'Trạng thái mặc định là tắt', $r11['status'] === 200 && ($d11['is_enabled'] ?? true) === false && ($d11['consent_version'] ?? -1) === 0 && array_key_exists('consent_updated_at_utc', $d11) && $d11['consent_updated_at_utc'] === null);

    $r12 = httpRequest('PUT', "{$apiBase}/locations/sharing.php?group_id=10", $tokens['memberA2'], [
        'is_enabled' => true,
        'expected_state_revision' => 0,
    ]);
    $v12 = $r12['body']['data']['consent_version'] ?? 0;
    $rev12 = (int) ($r12['body']['data']['state_revision'] ?? -1);
    $t12 = $r12['body']['data']['consent_updated_at_utc'] ?? '';
    $check(12, 'Bật chia sẻ lần đầu -> v=1', $r12['status'] === 200 && ($r12['body']['data']['is_enabled'] ?? false) === true && $v12 === 1 && $rev12 === 1);

    usleep(15000);
    $r13 = httpRequest('PUT', "{$apiBase}/locations/sharing.php?group_id=10", $tokens['memberA2'], [
        'is_enabled' => true,
        'expected_state_revision' => $rev12,
    ]);
    $check(13, 'Gửi lại yêu cầu bật giữ nguyên phiên', $r13['status'] === 200 && ($r13['body']['data']['consent_version'] ?? 0) === $v12 && ($r13['body']['data']['consent_updated_at_utc'] ?? '') === $t12);

    // Gửi tọa độ cho memberA2 trước khi test tắt xóa tọa độ.
    usleep(10000);
    httpRequest('PUT', "{$apiBase}/locations/me.php?group_id=10", $tokens['memberA2'], [
        'latitude' => 10.8022, 'longitude' => 106.7155, 'accuracy_m' => 10.0, 'captured_at_utc' => isoUtcNow(), 'consent_version' => $v12,
    ]);

    $r14 = httpRequest('PUT', "{$apiBase}/locations/sharing.php?group_id=10", $tokens['memberA2'], ['is_enabled' => false]);
    $check(14, 'Tắt chia sẻ -> is_enabled=false', $r14['status'] === 200 && ($r14['body']['data']['is_enabled'] ?? true) === false);

    $r15 = httpRequest('PUT', "{$apiBase}/locations/sharing.php?group_id=10", $tokens['memberA2'], ['is_enabled' => false]);
    $rev15 = (int) ($r15['body']['data']['state_revision'] ?? 0);
    $check(15, 'Gửi lại yêu cầu tắt không gây lỗi', $r15['status'] === 200 && ($r15['body']['data']['is_enabled'] ?? true) === false);

    $cnt16 = (int) $pdo->query("SELECT COUNT(*) FROM group_locations WHERE group_id = 10 AND user_id = 4")->fetchColumn();
    $check(16, 'Tắt chia sẻ xóa tọa độ trong DB', $cnt16 === 0);

    $r17 = httpRequest('PUT', "{$apiBase}/locations/sharing.php?group_id=10", $tokens['memberA2'], [
        'is_enabled' => true,
        'expected_state_revision' => $rev15,
    ]);
    $v17 = $r17['body']['data']['consent_version'] ?? 0;
    $check(17, 'Bật lại tạo phiên mới -> v=2', $r17['status'] === 200 && $v17 === 2);

    $r18 = httpRequest('GET', "{$apiBase}/locations/index.php?group_id=10", $tokens['memberA2']);
    $ids18 = array_map(static fn(array $x): int => (int) $x['user_id'], $r18['body']['data']['locations'] ?? []);
    $check(18, 'Bật lại không khôi phục tọa độ cũ', !in_array(4, $ids18, true));

    // 19: Trưởng đoàn (user_id=1) chưa đồng ý chia sẻ -> không có trong danh sách.
    $check(19, 'Trưởng đoàn chưa đồng ý chia sẻ không hiển thị', !in_array(1, $ids18, true));

    // 20: memberA2 gửi user_id=1 để cố tắt/bật thay leader -> trạng thái leader vẫn là false.
    httpRequest('PUT', "{$apiBase}/locations/sharing.php?group_id=10", $tokens['memberA2'], ['is_enabled' => false, 'user_id' => 1]);
    $r20 = httpRequest('GET', "{$apiBase}/locations/sharing.php?group_id=10", $tokens['leaderA']);
    $check(20, 'Thành viên không thể thay đổi chia sẻ của người khác', ($r20['body']['data']['is_enabled'] ?? true) === false);

    // ==================== NHÓM C: GỬI GPS (21-36) ====================
    $rL = httpRequest('PUT', "{$apiBase}/locations/sharing.php?group_id=10", $tokens['leaderA'], [
        'is_enabled' => true,
        'expected_state_revision' => 0,
    ]);
    $vL = $rL['body']['data']['consent_version'] ?? 1;
    usleep(15000);
    $cap21 = isoUtcNow();
    $r21 = httpRequest('PUT', "{$apiBase}/locations/me.php?group_id=10", $tokens['leaderA'], [
        'latitude' => 10.8017123, 'longitude' => 106.7145123, 'accuracy_m' => 6.5, 'captured_at_utc' => $cap21, 'consent_version' => $vL,
    ]);
    $check(21, 'Gửi tọa độ hợp lệ -> 200 updated', $r21['status'] === 200 && ($r21['body']['data']['status'] ?? '') === 'updated');

    $r22 = httpRequest('PUT', "{$apiBase}/locations/me.php?group_id=10", $tokens['leaderA'], [
        'latitude' => 91.5, 'longitude' => 106.7, 'accuracy_m' => 5.0, 'captured_at_utc' => isoUtcNow(), 'consent_version' => $vL,
    ]);
    $check(22, 'Latitude ngoài giới hạn -> 422 INVALID_COORDINATES', $r22['status'] === 422 && ($r22['body']['error']['code'] ?? '') === 'INVALID_COORDINATES');

    $r23 = httpRequest('PUT', "{$apiBase}/locations/me.php?group_id=10", $tokens['leaderA'], [
        'latitude' => 10.8, 'longitude' => -181.2, 'accuracy_m' => 5.0, 'captured_at_utc' => isoUtcNow(), 'consent_version' => $vL,
    ]);
    $check(23, 'Longitude ngoài giới hạn -> 422 INVALID_COORDINATES', $r23['status'] === 422 && ($r23['body']['error']['code'] ?? '') === 'INVALID_COORDINATES');

    $r24a = httpRequest('PUT', "{$apiBase}/locations/me.php?group_id=10", $tokens['leaderA'], [
        'latitude' => 10.8, 'longitude' => 106.7, 'accuracy_m' => -2.0, 'captured_at_utc' => isoUtcNow(), 'consent_version' => $vL,
    ]);
    $r24b = httpRequest('PUT', "{$apiBase}/locations/me.php?group_id=10", $tokens['leaderA'], [
        'latitude' => 10.8, 'longitude' => 106.7, 'accuracy_m' => 1000000.0, 'captured_at_utc' => isoUtcNow(), 'consent_version' => $vL,
    ]);
    $check(24, 'Accuracy âm hoặc vượt DECIMAL(8,2) -> 422', $r24a['status'] === 422 && $r24b['status'] === 422);

    $r25 = httpRequest('PUT', "{$apiBase}/locations/me.php?group_id=10", $tokens['leaderA'], [
        'latitude' => 10.8, 'captured_at_utc' => isoUtcNow(), 'consent_version' => $vL,
    ]);
    $check(25, 'Thiếu trường bắt buộc -> 400 INVALID_REQUEST', $r25['status'] === 400 && ($r25['body']['error']['code'] ?? '') === 'INVALID_REQUEST');

    $r26 = httpRequest('PUT', "{$apiBase}/locations/me.php?group_id=10", $tokens['leaderA'], [
        'latitude' => 'not_a_number', 'longitude' => 106.7, 'accuracy_m' => 5.0, 'captured_at_utc' => isoUtcNow(), 'consent_version' => $vL,
    ]);
    $check(26, 'Kiểu dữ liệu không hợp lệ -> 422', $r26['status'] === 422 && ($r26['body']['error']['code'] ?? '') === 'INVALID_COORDINATES');

    $r27 = httpRequest('PUT', "{$apiBase}/locations/me.php?group_id=10", $tokens['leaderA'], [
        'latitude' => 10.8, 'longitude' => 106.7, 'accuracy_m' => 5.0, 'captured_at_utc' => '2026-12-16 05:30:00', 'consent_version' => $vL,
    ]);
    $check(27, 'Timestamp sai định dạng (thiếu Z) -> 422', $r27['status'] === 422 && ($r27['body']['error']['code'] ?? '') === 'INVALID_LOCATION_TIMESTAMP');

    $r28 = httpRequest('PUT', "{$apiBase}/locations/me.php?group_id=10", $tokens['leaderA'], [
        'latitude' => 10.8, 'longitude' => 106.7, 'accuracy_m' => 5.0, 'captured_at_utc' => isoUtcNow(-400), 'consent_version' => $vL,
    ]);
    $check(28, 'GPS quá cũ (-400s) -> 422 INVALID_LOCATION_TIMESTAMP', $r28['status'] === 422 && ($r28['body']['error']['code'] ?? '') === 'INVALID_LOCATION_TIMESTAMP');

    $r29 = httpRequest('PUT', "{$apiBase}/locations/me.php?group_id=10", $tokens['leaderA'], [
        'latitude' => 10.8, 'longitude' => 106.7, 'accuracy_m' => 5.0, 'captured_at_utc' => isoUtcNow(600), 'consent_version' => $vL,
    ]);
    $check(29, 'GPS ở tương lai vượt ngưỡng (+600s) -> 422', $r29['status'] === 422 && ($r29['body']['error']['code'] ?? '') === 'INVALID_LOCATION_TIMESTAMP');

    // 30 & 31: Gửi tọa độ mới hơn cap21, sau đó gửi cap21 (cũ hơn) và gửi trùng cap30.
    usleep(30000);
    $cap30New = isoUtcNow();
    $r30New = httpRequest('PUT', "{$apiBase}/locations/me.php?group_id=10", $tokens['leaderA'], [
        'latitude' => 10.8055, 'longitude' => 106.7188, 'accuracy_m' => 5.0, 'captured_at_utc' => $cap30New, 'consent_version' => $vL,
    ]);
    $recBefore31 = $r30New['body']['data']['received_at_utc'] ?? '';
    $r30Old = httpRequest('PUT', "{$apiBase}/locations/me.php?group_id=10", $tokens['leaderA'], [
        'latitude' => 10.7000, 'longitude' => 106.6000, 'accuracy_m' => 25.0, 'captured_at_utc' => $cap21, 'consent_version' => $vL,
    ]);
    $check(30, 'GPS cũ hơn vị trí hiện tại -> 200 ignored_stale_or_duplicate', $r30Old['status'] === 200 && ($r30Old['body']['data']['status'] ?? '') === 'ignored_stale_or_duplicate' && abs(($r30Old['body']['data']['latitude'] ?? 0) - 10.8055) < 0.0001);

    usleep(50000);
    $r31Dup = httpRequest('PUT', "{$apiBase}/locations/me.php?group_id=10", $tokens['leaderA'], [
        'latitude' => 10.9999, 'longitude' => 106.9999, 'accuracy_m' => 1.0, 'captured_at_utc' => $cap30New, 'consent_version' => $vL,
    ]);
    $check(31, 'GPS trùng timestamp không làm mới received_at_utc', $r31Dup['status'] === 200 && ($r31Dup['body']['data']['status'] ?? '') === 'ignored_stale_or_duplicate' && ($r31Dup['body']['data']['received_at_utc'] ?? '') === $recBefore31);

    $r32 = httpRequest('PUT', "{$apiBase}/locations/me.php?group_id=10", $tokens['leaderA'], [
        'latitude' => 10.8, 'longitude' => 106.7, 'accuracy_m' => 5.0, 'captured_at_utc' => isoUtcNow(), 'consent_version' => 0,
    ]);
    $check(32, 'consent_version không hợp lệ (0) -> 400', $r32['status'] === 400 && ($r32['body']['error']['code'] ?? '') === 'INVALID_REQUEST');

    // 33: memberA2 đang tắt chia sẻ -> gửi GPS bị 409 LOCATION_SHARING_DISABLED.
    $r33 = httpRequest('PUT', "{$apiBase}/locations/me.php?group_id=10", $tokens['memberA2'], [
        'latitude' => 10.8, 'longitude' => 106.7, 'accuracy_m' => 5.0, 'captured_at_utc' => isoUtcNow(), 'consent_version' => 2,
    ]);
    $check(33, 'Gửi GPS khi chia sẻ đang tắt -> 409 LOCATION_SHARING_DISABLED', $r33['status'] === 409 && ($r33['body']['error']['code'] ?? '') === 'LOCATION_SHARING_DISABLED');

    // 34: Gửi GPS sau khi rời đoàn.
    $pdo->exec("UPDATE group_members SET status = 'left' WHERE group_id = 10 AND user_id = 4");
    $r34 = httpRequest('PUT', "{$apiBase}/locations/me.php?group_id=10", $tokens['memberA2'], [
        'latitude' => 10.8, 'longitude' => 106.7, 'accuracy_m' => 5.0, 'captured_at_utc' => isoUtcNow(), 'consent_version' => 2,
    ]);
    $check(34, 'Gửi GPS sau khi rời đoàn -> 403 GROUP_ACCESS_DENIED', $r34['status'] === 403 && ($r34['body']['error']['code'] ?? '') === 'GROUP_ACCESS_DENIED');
    $pdo->exec("UPDATE group_members SET status = 'active' WHERE group_id = 10 AND user_id = 4");

    // 35: Gửi GPS thuộc phiên chia sẻ cũ (memberA2 bật lên v3, gửi v2).
    $r35Cur = httpRequest('GET', "{$apiBase}/locations/sharing.php?group_id=10", $tokens['memberA2']);
    $r35On = httpRequest('PUT', "{$apiBase}/locations/sharing.php?group_id=10", $tokens['memberA2'], [
        'is_enabled' => true,
        'expected_state_revision' => (int) ($r35Cur['body']['data']['state_revision'] ?? 0),
    ]);
    $v35 = $r35On['body']['data']['consent_version'] ?? 0;
    usleep(10000);
    $r35 = httpRequest('PUT', "{$apiBase}/locations/me.php?group_id=10", $tokens['memberA2'], [
        'latitude' => 10.8, 'longitude' => 106.7, 'accuracy_m' => 5.0, 'captured_at_utc' => isoUtcNow(), 'consent_version' => $v35 - 1,
    ]);
    $check(35, 'Gửi GPS thuộc phiên chia sẻ cũ -> 409 CONSENT_VERSION_MISMATCH', $r35['status'] === 409 && ($r35['body']['error']['code'] ?? '') === 'CONSENT_VERSION_MISMATCH');

    // 36: Rate limiting (rateUser gửi quá giới hạn cấu hình).
    $rlLimit = (int) (getenv('CMP177_LOCATION_RATE_LIMIT_PER_MINUTE') ?: 30);
    $hit429 = false;
    $hasRetryAfter = false;
    for ($i = 0; $i < $rlLimit + 2; $i++) {
        $rr = httpRequest('PUT', "{$apiBase}/locations/me.php?group_id=10", $tokens['rateUser'], [
            'latitude' => 999.0, 'longitude' => 106.7, 'accuracy_m' => 5.0, 'captured_at_utc' => isoUtcNow(), 'consent_version' => 1,
        ]);
        if ($rr['status'] === 429 && ($rr['body']['error']['code'] ?? '') === 'RATE_LIMIT_EXCEEDED') {
            $hit429 = true;
            $hasRetryAfter = isset($rr['headers']['retry-after']);
            break;
        }
    }
    $check(36, 'Gửi GPS vượt giới hạn tần suất (tính cả request lỗi) -> 429', $hit429 && $hasRetryAfter, "limit={$rlLimit}/min");

    // ==================== NHÓM D: LẤY DANH SÁCH VỊ TRÍ (37-46) ====================
    // Bật chia sẻ & gửi GPS cho guideA (user 2) và outsiderB (group 20, user 6).
    $rG = httpRequest('PUT', "{$apiBase}/locations/sharing.php?group_id=10", $tokens['guideA'], [
        'is_enabled' => true,
        'expected_state_revision' => 0,
    ]);
    $rB = httpRequest('PUT', "{$apiBase}/locations/sharing.php?group_id=20", $tokens['outsiderB'], [
        'is_enabled' => true,
        'expected_state_revision' => 0,
    ]);
    usleep(15000);
    httpRequest('PUT', "{$apiBase}/locations/me.php?group_id=10", $tokens['guideA'], [
        'latitude' => 10.8040, 'longitude' => 106.7160, 'accuracy_m' => 9.0, 'captured_at_utc' => isoUtcNow(), 'consent_version' => $rG['body']['data']['consent_version'] ?? 1,
    ]);
    httpRequest('PUT', "{$apiBase}/locations/me.php?group_id=20", $tokens['outsiderB'], [
        'latitude' => 11.9404, 'longitude' => 108.4583, 'accuracy_m' => 7.0, 'captured_at_utc' => isoUtcNow(), 'consent_version' => $rB['body']['data']['consent_version'] ?? 1,
    ]);

    $r37 = httpRequest('GET', "{$apiBase}/locations/index.php?group_id=10", $tokens['memberA1']);
    $locs37 = $r37['body']['data']['locations'] ?? [];
    $ids37 = array_map(static fn(array $x): int => (int) $x['user_id'], $locs37);
    $roles37 = array_map(static fn(array $x): string => (string) $x['role'], $locs37);
    $check(37, 'Lấy danh sách vị trí cùng đoàn A', $r37['status'] === 200 && count($locs37) === 3 && in_array(1, $ids37, true) && in_array(2, $ids37, true) && in_array(3, $ids37, true));
    $check(38, 'Không lộ dữ liệu đoàn B (user 6)', !in_array(6, $ids37, true));
    $check(44, 'Phân biệt đúng role và sắp xếp leader -> guide -> member', $roles37 === ['leader', 'guide', 'member'], implode(',', $roles37));

    $rawJson37 = $r37['raw'];
    $noPii = !str_contains($rawJson37, 'email') && !str_contains($rawJson37, 'phone') && !str_contains($rawJson37, 'password') && !str_contains($rawJson37, 'token');
    $check(46, 'Không lộ email/phone/password/token trong response', $noPii);

    // 39: Tắt chia sẻ của memberA1 (user 3) -> biến mất khỏi danh sách.
    httpRequest('PUT', "{$apiBase}/locations/sharing.php?group_id=10", $tokens['memberA1'], ['is_enabled' => false]);
    $ids39 = array_map(static fn(array $x): int => (int) $x['user_id'], httpRequest('GET', "{$apiBase}/locations/index.php?group_id=10", $tokens['leaderA'])['body']['data']['locations'] ?? []);
    $check(39, 'Không hiển thị người đã tắt chia sẻ', !in_array(3, $ids39, true));

    // 40: GPS hết hạn (received_at_utc > 180s) trên guideA -> bị loại.
    $pdo->exec("UPDATE group_locations SET captured_at_utc = UTC_TIMESTAMP(3) - INTERVAL 400 SECOND, received_at_utc = UTC_TIMESTAMP(3) - INTERVAL 400 SECOND WHERE group_id = 10 AND user_id = 2");
    $ids40 = array_map(static fn(array $x): int => (int) $x['user_id'], httpRequest('GET', "{$apiBase}/locations/index.php?group_id=10", $tokens['leaderA'])['body']['data']['locations'] ?? []);
    $check(40, 'Không hiển thị GPS hết hạn (received > TTL)', !in_array(2, $ids40, true));

    // 41: GPS cũ vừa được nhận (captured > 180s, received vừa mới) -> bị loại.
    $pdo->exec("UPDATE group_locations SET captured_at_utc = UTC_TIMESTAMP(3) - INTERVAL 400 SECOND, received_at_utc = UTC_TIMESTAMP(3) WHERE group_id = 10 AND user_id = 2");
    $ids41 = array_map(static fn(array $x): int => (int) $x['user_id'], httpRequest('GET', "{$apiBase}/locations/index.php?group_id=10", $tokens['leaderA'])['body']['data']['locations'] ?? []);
    $check(41, 'Không hiển thị GPS cũ vừa được server nhận (captured > TTL)', !in_array(2, $ids41, true));

    // 42: Người đã rời đoàn -> không hiển thị.
    $pdo->exec("UPDATE group_locations SET captured_at_utc = UTC_TIMESTAMP(3), received_at_utc = UTC_TIMESTAMP(3) WHERE group_id = 10 AND user_id = 2");
    $pdo->exec("UPDATE group_members SET status = 'left' WHERE group_id = 10 AND user_id = 2");
    $ids42 = array_map(static fn(array $x): int => (int) $x['user_id'], httpRequest('GET', "{$apiBase}/locations/index.php?group_id=10", $tokens['leaderA'])['body']['data']['locations'] ?? []);
    $check(42, 'Không hiển thị người đã rời đoàn', !in_array(2, $ids42, true));
    $pdo->exec("UPDATE group_members SET status = 'active' WHERE group_id = 10 AND user_id = 2");

    // 43: Không hiển thị tọa độ thuộc phiên cũ (gl.consent_version != ls.consent_version).
    $pdo->exec("UPDATE location_shares SET consent_version = consent_version + 1 WHERE group_id = 10 AND user_id = 2");
    $ids43 = array_map(static fn(array $x): int => (int) $x['user_id'], httpRequest('GET', "{$apiBase}/locations/index.php?group_id=10", $tokens['leaderA'])['body']['data']['locations'] ?? []);
    $check(43, 'Không hiển thị tọa độ thuộc phiên chia sẻ cũ', !in_array(2, $ids43, true));

    // 45: Danh sách rỗng khi không có ai chia sẻ (tắt leaderA ở đoàn A, kiểm tra đoàn B tắt outsiderB).
    httpRequest('PUT', "{$apiBase}/locations/sharing.php?group_id=20", $tokens['outsiderB'], ['is_enabled' => false]);
    $r45 = httpRequest('GET', "{$apiBase}/locations/index.php?group_id=20", $tokens['outsiderB']);
    $check(45, 'Danh sách rỗng [] khi không có ai chia sẻ', $r45['status'] === 200 && ($r45['body']['data']['locations'] ?? null) === []);

    // ==================== NHÓM E: ĐỒNG THỜI & PHỤC HỒI (47-55) ====================
    // 49: Hai yêu cầu bật chia sẻ đồng thời với expected_state_revision=0 khi chưa có bản ghi location_shares.
    $w49a = spawnHttpWorker('PUT', "{$apiBase}/locations/sharing.php?group_id=10", $tokens['rateUser'], ['is_enabled' => true, 'expected_state_revision' => 0]);
    $w49b = spawnHttpWorker('PUT', "{$apiBase}/locations/sharing.php?group_id=10", $tokens['rateUser'], ['is_enabled' => true, 'expected_state_revision' => 0]);
    $r49a = finishHttpWorker($w49a);
    $r49b = finishHttpWorker($w49b);
    $cnt49 = (int) $pdo->query("SELECT COUNT(*) FROM location_shares WHERE group_id = 10 AND user_id = 9")->fetchColumn();
    $ok49 = (($r49a['status'] === 200 && $r49b['status'] === 409) || ($r49a['status'] === 409 && $r49b['status'] === 200)) && $cnt49 === 1;
    $check(49, 'Hai yêu cầu bật chia sẻ đồng thời (OCC) -> 1 thành công, 1 xung đột 409, 1 dòng v=1', $ok49);

    // 47: Hai thiết bị gửi GPS đồng thời qua 2 HTTP worker song song (memberA2, v35).
    usleep(15000);
    $t47a = isoUtcNow(0, 0);
    $t47b = isoUtcNow(0, 40);
    $w47a = spawnHttpWorker('PUT', "{$apiBase}/locations/me.php?group_id=10", $tokens['memberA2'], [
        'latitude' => 10.8111, 'longitude' => 106.7111, 'accuracy_m' => 12.0, 'captured_at_utc' => $t47a, 'consent_version' => $v35,
    ]);
    $w47b = spawnHttpWorker('PUT', "{$apiBase}/locations/me.php?group_id=10", $tokens['memberA2'], [
        'latitude' => 10.8222, 'longitude' => 106.7222, 'accuracy_m' => 6.0, 'captured_at_utc' => $t47b, 'consent_version' => $v35,
    ]);
    $r47a = finishHttpWorker($w47a);
    $r47b = finishHttpWorker($w47b);
    $row47 = $pdo->query("SELECT latitude FROM group_locations WHERE group_id = 10 AND user_id = 4")->fetch();
    $check(47, 'Hai thiết bị gửi GPS đồng thời -> giữ tọa độ mới hơn', $r47a['status'] === 200 && $r47b['status'] === 200 && $row47['latitude'] === '10.8222000');

    // 48: Gửi GPS đồng thời với tắt chia sẻ (2 HTTP worker song song; kiểm tra cuối cùng không rò rỉ tọa độ sau tắt).
    $w48Off = spawnHttpWorker('PUT', "{$apiBase}/locations/sharing.php?group_id=10", $tokens['memberA2'], ['is_enabled' => false]);
    $w48Gps = spawnHttpWorker('PUT', "{$apiBase}/locations/me.php?group_id=10", $tokens['memberA2'], [
        'latitude' => 10.8333, 'longitude' => 106.7333, 'accuracy_m' => 5.0, 'captured_at_utc' => isoUtcNow(0, 80), 'consent_version' => $v35,
    ], 30);
    $r48Off = finishHttpWorker($w48Off);
    $r48Gps = finishHttpWorker($w48Gps);
    $cnt48 = (int) $pdo->query("SELECT COUNT(*) FROM group_locations WHERE group_id = 10 AND user_id = 4")->fetchColumn();
    $check(48, 'Gửi GPS đồng thời tắt chia sẻ -> không rò rỉ tọa độ', $r48Off['status'] === 200 && in_array($r48Gps['status'], [200, 409], true) && $cnt48 === 0);

    // 50: GPS phiên cũ đến sau khi bật lại.
    $r50Cur = httpRequest('GET', "{$apiBase}/locations/sharing.php?group_id=10", $tokens['memberA2']);
    $r50On = httpRequest('PUT', "{$apiBase}/locations/sharing.php?group_id=10", $tokens['memberA2'], [
        'is_enabled' => true,
        'expected_state_revision' => (int) ($r50Cur['body']['data']['state_revision'] ?? 0),
    ]);
    $v50 = $r50On['body']['data']['consent_version'] ?? 0;
    usleep(10000);
    $r50 = httpRequest('PUT', "{$apiBase}/locations/me.php?group_id=10", $tokens['memberA2'], [
        'latitude' => 10.8444, 'longitude' => 106.7444, 'accuracy_m' => 5.0, 'captured_at_utc' => isoUtcNow(), 'consent_version' => $v35,
    ]);
    $check(50, 'GPS phiên cũ đến sau khi bật lại -> 409 CONSENT_VERSION_MISMATCH', $r50['status'] === 409 && ($r50['body']['error']['code'] ?? '') === 'CONSENT_VERSION_MISMATCH');

    // 51: Rời đoàn đồng thời với ghi GPS (giữ khóa group_members FOR UPDATE rồi revoke, worker HTTP bị chặn rồi nhận 403).
    $w51 = spawnHttpWorker('PUT', "{$apiBase}/locations/me.php?group_id=10", $tokens['memberA2'], [
        'latitude' => 10.8555, 'longitude' => 106.7555, 'accuracy_m' => 5.0, 'captured_at_utc' => isoUtcNow(), 'consent_version' => $v50,
    ], 40);
    $pdo->beginTransaction();
    $pdo->query("SELECT status FROM group_members WHERE group_id = 10 AND user_id = 4 FOR UPDATE")->fetch();
    $pdo->exec("UPDATE group_members SET status = 'left' WHERE group_id = 10 AND user_id = 4");
    LocationRepository::revokeSharingInsideTransaction($pdo, 10, 4);
    usleep(150000);
    $pdo->commit();
    $r51 = finishHttpWorker($w51);
    $cnt51 = (int) $pdo->query("SELECT COUNT(*) FROM group_locations WHERE group_id = 10 AND user_id = 4")->fetchColumn();
    $check(51, 'Rời đoàn đồng thời ghi GPS -> 403 & 0 dòng group_locations', $r51['status'] === 403 && $cnt51 === 0);

    // 52: Transaction rollback khi có lỗi.
    $rbCaught = false;
    try {
        LocationRepository::runWithTransactionRetry($pdo, static function () use ($pdo): void {
            $pdo->exec("UPDATE location_shares SET is_enabled = 1 WHERE group_id = 10 AND user_id = 4");
            throw new RuntimeException('simulated_failure');
        }, 3);
    } catch (RuntimeException) {
        $rbCaught = true;
    }
    $stillOff52 = (int) $pdo->query("SELECT is_enabled FROM location_shares WHERE group_id = 10 AND user_id = 4")->fetchColumn();
    $check(52, 'Transaction rollback khi có lỗi -> không lưu thay đổi dở', $rbCaught && $stillOff52 === 0);

    // 53: Retry deadlock (1213) thành công ở lần thử thứ 2.
    $try53 = 0;
    $res53 = LocationRepository::runWithTransactionRetry($pdo, static function () use (&$try53): string {
        $try53++;
        if ($try53 === 1) {
            $ex = new PDOException('Deadlock found');
            $ex->errorInfo = ['40001', 1213, 'Deadlock found when trying to get lock'];
            throw $ex;
        }
        return 'ok_after_retry';
    }, 3);
    $check(53, 'Retry deadlock (1213) thành công ở lần thử thứ 2', $res53 === 'ok_after_retry' && $try53 === 2);

    // 54: Retry vượt giới hạn (1213/1205) -> 503 TRANSACTION_RETRY_EXHAUSTED.
    $try54 = 0;
    $code54 = '';
    $http54 = 0;
    try {
        LocationRepository::runWithTransactionRetry($pdo, static function () use (&$try54): void {
            $try54++;
            $ex = new PDOException('Lock wait timeout');
            $ex->errorInfo = ['HY000', 1205, 'Lock wait timeout exceeded'];
            throw $ex;
        }, 3);
    } catch (LocationApiException $e) {
        $code54 = $e->getErrorCode();
        $http54 = $e->getHttpStatus();
    }
    $check(54, 'Retry vượt giới hạn (1205) -> 503 TRANSACTION_RETRY_EXHAUSTED', $try54 === 3 && $http54 === 503 && $code54 === 'TRANSACTION_RETRY_EXHAUSTED');

    // 55: Không tạo bản ghi vị trí trùng.
    $dupGroups55 = (int) $pdo->query("
        SELECT COUNT(*) FROM (
          SELECT group_id, user_id, COUNT(*) AS c FROM group_locations GROUP BY group_id, user_id HAVING c > 1
        ) t
    ")->fetchColumn();
    $check(55, 'Không có bản ghi vị trí trùng lặp', $dupGroups55 === 0);

    // ==================== NHÓM F: HỒI QUY (57-60; #56 chạy bằng gps_database_test.php) ====================
    $r57 = httpRequest('GET', "{$apiBase}/thien/session_context.php", $tokens['leaderA']);
    $check(57, 'API xác thực hiện tại (/thien/session_context.php) hoạt động bình thường', $r57['status'] === 200 && ($r57['body']['ok'] ?? false) === true);

    $r58 = httpRequest('GET', "{$apiBase}/chat/messages.php?group_id=10", $tokens['leaderA']);
    $check(58, 'API đoàn hiện tại (/chat/messages.php) hoạt động bình thường', $r58['status'] === 200 && ($r58['body']['ok'] ?? false) === true);

    $tCnt59 = (int) $pdo->query("SELECT COUNT(*) FROM information_schema.TABLES WHERE TABLE_SCHEMA = DATABASE() AND TABLE_TYPE = 'BASE TABLE'")->fetchColumn();
    $fkCnt59 = (int) $pdo->query("SELECT COUNT(*) FROM information_schema.REFERENTIAL_CONSTRAINTS WHERE CONSTRAINT_SCHEMA = DATABASE()")->fetchColumn();
    $check(59, 'Cấu trúc database không thay đổi ngoài phạm vi (17 bảng, 25 FK gồm location_ws_outbox)', $tCnt59 === 17 && $fkCnt59 === 25);

    $chk60 = (int) $pdo->query("SELECT COUNT(*) FROM information_schema.TABLE_CONSTRAINTS WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME IN ('location_shares','group_locations') AND CONSTRAINT_TYPE = 'CHECK'")->fetchColumn();
    $check(60, 'Schema & Migration 005 tương thích 100% với API mới', $chk60 === 5);

    // 61: Prompt 04 (4.3) - Rate limiter gặp lỗi lưu trữ ném 503 RATE_LIMITER_UNAVAILABLE và không lộ đường dẫn máy chủ.
    $badFileAsDir = tempnam(sys_get_temp_dir(), 'cmp177_rl_bad_');
    $rl503Code = '';
    $rl503Status = 0;
    $rl503NoPathLeak = false;
    try {
        LocationRateLimiter::consume($badFileAsDir . DIRECTORY_SEPARATOR . 'sub', 1, 10, 5);
    } catch (LocationApiException $e) {
        $rl503Status = $e->getHttpStatus();
        $rl503Code = $e->getErrorCode();
        $rl503NoPathLeak = !str_contains($e->getMessage(), $badFileAsDir) && !str_contains($e->getMessage(), ':\\');
    } finally {
        if (is_string($badFileAsDir) && is_file($badFileAsDir)) {
            @unlink($badFileAsDir);
        }
    }
    $check(61, '[P04-4.3] Rate limiter lỗi lưu trữ -> 503 RATE_LIMITER_UNAVAILABLE không lộ đường dẫn', $rl503Status === 503 && $rl503Code === 'RATE_LIMITER_UNAVAILABLE' && $rl503NoPathLeak);

    // 62: Prompt 04 (4.3) - Rate limiter tự phục hồi an toàn khi file JSON bị hỏng.
    $corruptRlDir = sys_get_temp_dir() . DIRECTORY_SEPARATOR . 'cmp177_rl_corrupt_' . bin2hex(random_bytes(4));
    mkdir($corruptRlDir, 0775, true);
    $corruptKey = hash('sha256', 'gps_rl:99:10');
    file_put_contents($corruptRlDir . DIRECTORY_SEPARATOR . $corruptKey . '.json', '{BROKEN_JSON');
    $rlRec1 = LocationRateLimiter::consume($corruptRlDir, 99, 10, 1);
    $rlRec2 = LocationRateLimiter::consume($corruptRlDir, 99, 10, 1);
    @unlink($corruptRlDir . DIRECTORY_SEPARATOR . $corruptKey . '.json');
    @rmdir($corruptRlDir);
    $check(62, '[P04-4.3] Rate limiter phục hồi khi file JSON bị hỏng và vẫn giới hạn tần suất', $rlRec1['allowed'] === true && $rlRec2['allowed'] === false);

    // 63: Prompt 04 (4.4) - Postman Collection dùng timestamp động & đồng bộ consent_version, không chứa token thật.
    $postmanRaw = file_get_contents($rootDir . '/backend/docs/gps_api.postman_collection.json') ?: '';
    $postmanJson = json_decode($postmanRaw, true);
    $okPostman = is_array($postmanJson)
        && str_contains($postmanRaw, 'new Date().toISOString()')
        && str_contains($postmanRaw, '{{captured_at_utc}}')
        && str_contains($postmanRaw, "pm.collectionVariables.set('consent_version'")
        && str_contains($postmanRaw, 'YOUR_ACCESS_TOKEN');
    $check(63, '[P04-4.4] Postman Collection dùng timestamp động & consent_version thật, không token thật', $okPostman);

    // 64–66: Prompt 08 (FIX 08.1) — Chống request bật chia sẻ cũ/timeout xử lý muộn sau request tắt (OCC state_revision).
    $cur64 = httpRequest('GET', "{$apiBase}/locations/sharing.php?group_id=10", $tokens['leaderA']);
    $revBefore = (int) ($cur64['body']['data']['state_revision'] ?? -1);
    // Giả lập request tắt đến trước (tăng state_revision), sau đó request bật cũ mang expected_state_revision cũ đến muộn.
    $dis64 = httpRequest('PUT', "{$apiBase}/locations/sharing.php?group_id=10", $tokens['leaderA'], ['is_enabled' => false]);
    $revAfterDis = (int) ($dis64['body']['data']['state_revision'] ?? -1);
    $lateEnable64 = httpRequest('PUT', "{$apiBase}/locations/sharing.php?group_id=10", $tokens['leaderA'], [
        'is_enabled' => true,
        'expected_state_revision' => $revBefore,
    ]);
    $final64 = httpRequest('GET', "{$apiBase}/locations/sharing.php?group_id=10", $tokens['leaderA']);
    $check(
        64,
        '[P08-FIX 08.1] Request bật cũ/timeout đến sau tắt bị từ chối 409 SHARING_STATE_CONFLICT và giữ trạng thái tắt',
        $revAfterDis > $revBefore
            && $lateEnable64['status'] === 409
            && ($lateEnable64['body']['error']['code'] ?? '') === 'SHARING_STATE_CONFLICT'
            && ($final64['body']['data']['is_enabled'] ?? true) === false
    );

    // 65: Hai thiết bị cùng tài khoản / replay request bật với revision cũ sau khi đã bật -> tắt bị chặn 409.
    $en65 = httpRequest('PUT', "{$apiBase}/locations/sharing.php?group_id=10", $tokens['leaderA'], [
        'is_enabled' => true,
        'expected_state_revision' => $revAfterDis,
    ]);
    $dis65 = httpRequest('PUT', "{$apiBase}/locations/sharing.php?group_id=10", $tokens['leaderA'], ['is_enabled' => false]);
    $replay65 = httpRequest('PUT', "{$apiBase}/locations/sharing.php?group_id=10", $tokens['leaderA'], [
        'is_enabled' => true,
        'expected_state_revision' => $revAfterDis,
    ]);
    $check(
        65,
        '[P08-FIX 08.1] Replay request bật cũ hoặc thiết bị khác dùng revision cũ bị chặn 409 SHARING_STATE_CONFLICT',
        $en65['status'] === 200
            && $dis65['status'] === 200
            && $replay65['status'] === 409
            && ($replay65['body']['error']['code'] ?? '') === 'SHARING_STATE_CONFLICT'
    );

    // 66: Tắt lặp lại vẫn thành công và tăng state_revision để vô hiệu mọi enable đang chờ.
    $revBeforeRep = (int) ($dis65['body']['data']['state_revision'] ?? 0);
    $dis66 = httpRequest('PUT', "{$apiBase}/locations/sharing.php?group_id=10", $tokens['leaderA'], ['is_enabled' => false]);
    $revAfterRep = (int) ($dis66['body']['data']['state_revision'] ?? 0);
    $check(
        66,
        '[P08-FIX 08.1] Tắt lặp lại thành công và tăng state_revision',
        $dis66['status'] === 200 && ($dis66['body']['data']['is_enabled'] ?? true) === false && $revAfterRep > $revBeforeRep
    );

    // 67: Prompt 08.1 (FIX 08.1.1) — Bật chia sẻ thiếu hoặc sai kiểu expected_state_revision -> 400 INVALID_REQUEST.
    $invalidRevPayloads = [
        ['is_enabled' => true],
        ['is_enabled' => true, 'expected_state_revision' => null],
        ['is_enabled' => true, 'expected_state_revision' => true],
        ['is_enabled' => true, 'expected_state_revision' => '1'],
        ['is_enabled' => true, 'expected_state_revision' => 1.5],
        ['is_enabled' => true, 'expected_state_revision' => -1],
        ['is_enabled' => true, 'expected_state_revision' => 99999999999999999999999.0],
    ];
    $allBadRevRejected = true;
    foreach ($invalidRevPayloads as $badPayload) {
        $respBad = httpRequest('PUT', "{$apiBase}/locations/sharing.php?group_id=10", $tokens['leaderA'], $badPayload);
        if ($respBad['status'] !== 400 || ($respBad['body']['error']['code'] ?? '') !== 'INVALID_REQUEST') {
            $allBadRevRejected = false;
            break;
        }
    }
    $check(67, '[P08.1-08.1.1] Bật thiếu/sai kiểu/âm/vượt phạm vi expected_state_revision -> 400 INVALID_REQUEST', $allBadRevRejected);

    // 68: Prompt 08.1 (FIX 08.1.1) — Gọi trực tiếp LocationRepository::setSharingEnabled(true) thiếu revision bị chặn 400.
    $repoBlocked = false;
    try {
        LocationRepository::setSharingEnabled($pdo, 10, 1, true, 3, null);
    } catch (LocationApiException $e) {
        $repoBlocked = $e->getHttpStatus() === 400 && $e->getErrorCode() === 'INVALID_REQUEST';
    }
    $check(68, '[P08.1-08.1.1] Gọi trực tiếp LocationRepository::setSharingEnabled(true) thiếu revision bị chặn 400', $repoBlocked);

    // 69: Prompt 08.1 (FIX 08.1.1) — Tắt với expected_state_revision cũ vẫn thành công (ưu tiên quyền riêng tư).
    $dis69 = httpRequest('PUT', "{$apiBase}/locations/sharing.php?group_id=10", $tokens['leaderA'], [
        'is_enabled' => false,
        'expected_state_revision' => 0,
    ]);
    $check(69, '[P08.1-08.1.1] Tắt với expected_state_revision cũ vẫn thành công (ưu tiên quyền riêng tư)', $dis69['status'] === 200 && ($dis69['body']['data']['is_enabled'] ?? true) === false);

    // 70: Prompt 08.1 (FIX 08.1.6) — revokeSharingInsideTransaction trên user chưa từng có location_shares chặn enable cũ (rev=0) sau khi tham gia lại.
    $pdo->exec("INSERT INTO group_members (group_id, user_id, role, status, joined_at_utc) VALUES (20, 3, 'member', 'active', UTC_TIMESTAMP())");
    $pdo->beginTransaction();
    LocationRepository::revokeSharingInsideTransaction($pdo, 20, 3);
    $pdo->commit();
    $staleAfterRejoin = httpRequest('PUT', "{$apiBase}/locations/sharing.php?group_id=20", $tokens['memberA1'], [
        'is_enabled' => true,
        'expected_state_revision' => 0,
    ]);
    $check(
        70,
        '[P08.1-08.1.6] revokeSharingInsideTransaction trên user chưa có dòng share chặn enable cũ (rev=0) với 409',
        $staleAfterRejoin['status'] === 409 && ($staleAfterRejoin['body']['error']['code'] ?? '') === 'SHARING_STATE_CONFLICT'
    );

    // Dọn dẹp DB kiểm thử cô lập.
    $adminPdo->exec("DROP DATABASE IF EXISTS `{$dbName}`");

    echo "\nAPI INTEGRATION SUMMARY: {$passCount} PASS, {$failCount} FAIL (Test #56 chạy riêng bằng gps_database_test.php)\n";
    exit($failCount === 0 ? 0 : 1);
} catch (Throwable $e) {
    fwrite(STDERR, "API TEST ERROR: {$e->getMessage()}\n");
    exit(1);
}
