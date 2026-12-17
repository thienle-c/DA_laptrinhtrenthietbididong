<?php
declare(strict_types=1);

/**
 * Bộ kiểm thử tích hợp end-to-end thực tế cho PROMPT 06:
 * Flutter/Client HTTP -> PHP REST API -> MySQL 8.0 (location_ws_outbox) -> PHP WebSocket Server -> Client WebSocket.
 *
 * Bao phủ Nhóm A (01–12), Nhóm B (13–25), kiểm tra chat/thông báo không bị ảnh hưởng
 * và đo độ trễ truyền event thực tế (ms) giữa REST write và WebSocket delivery.
 * Chỉ chạy trên database cô lập `cmp177_gps_ws_test_<8 hex>`, KHÔNG chạm DB dùng chung.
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
$wsHost = getenv('CMP177_WS_HOST') ?: '127.0.0.1';
$wsPort = (int) (getenv('CMP177_WS_PORT') ?: 8082);

if (!preg_match('/^cmp177_gps_ws_test_[a-f0-9]{8}$/', $dbName)) {
    fwrite(STDERR, "ERROR: CMP177_DB_NAME phải có dạng cmp177_gps_ws_test_<8 hex>.\n");
    exit(1);
}

$rootDir = dirname(__DIR__, 2);
require_once $rootDir . '/backend/core/LocationRepository.php';
require_once $rootDir . '/backend/websocket/Protocol.php';

final class WsTestClient
{
    /** @var resource */
    private $socket;
    private string $buffer = '';

    public function __construct(string $host, int $port)
    {
        $sock = @stream_socket_client("tcp://{$host}:{$port}", $errno, $errstr, 5);
        if ($sock === false) {
            throw new RuntimeException("Cannot connect WS {$host}:{$port}: {$errstr} ({$errno})");
        }
        stream_set_timeout($sock, 5);
        $key = base64_encode(random_bytes(16));
        $req = "GET / HTTP/1.1\r\n"
            . "Host: {$host}:{$port}\r\n"
            . "Upgrade: websocket\r\n"
            . "Connection: Upgrade\r\n"
            . "Sec-WebSocket-Key: {$key}\r\n"
            . "Sec-WebSocket-Version: 13\r\n\r\n";
        fwrite($sock, $req);
        $hdr = '';
        while (!str_contains($hdr, "\r\n\r\n")) {
            $chunk = fread($sock, 1024);
            if ($chunk === false || $chunk === '') {
                break;
            }
            $hdr .= $chunk;
        }
        if (!str_starts_with($hdr, 'HTTP/1.1 101 ')) {
            fclose($sock);
            throw new RuntimeException("WS handshake failed: {$hdr}");
        }
        $pos = strpos($hdr, "\r\n\r\n");
        $this->buffer = substr($hdr, $pos + 4);
        $this->socket = $sock;
    }

    public function sendJson(array $payload): void
    {
        $text = json_encode($payload, JSON_UNESCAPED_UNICODE | JSON_UNESCAPED_SLASHES);
        $len = strlen($text);
        $mask = random_bytes(4);
        $frame = chr(0x81);
        if ($len <= 125) {
            $frame .= chr(0x80 | $len);
        } elseif ($len <= 65535) {
            $frame .= chr(0x80 | 126) . pack('n', $len);
        } else {
            throw new RuntimeException('Payload too large');
        }
        $masked = $text ^ str_repeat($mask, intdiv($len + 3, 4));
        fwrite($this->socket, $frame . $mask . $masked);
    }

    /** @return array<string, mixed>|null */
    public function readJson(float $timeoutSec = 3.0): ?array
    {
        $deadline = microtime(true) + $timeoutSec;
        while (microtime(true) < $deadline) {
            $frame = $this->tryDecodeServerFrame();
            if ($frame !== null) {
                $decoded = json_decode($frame, true);
                return is_array($decoded) ? $decoded : null;
            }
            $remaining = max(0.05, $deadline - microtime(true));
            $read = [$this->socket];
            $w = $e = null;
            $ready = @stream_select($read, $w, $e, (int) floor($remaining), (int) (($remaining - floor($remaining)) * 1e6));
            if ($ready > 0) {
                $chunk = @fread($this->socket, 8192);
                if ($chunk === false || ($chunk === '' && feof($this->socket))) {
                    return null;
                }
                $this->buffer .= $chunk;
            }
        }
        return null;
    }

    private function tryDecodeServerFrame(): ?string
    {
        $bufLen = strlen($this->buffer);
        if ($bufLen < 2) {
            return null;
        }
        $opcode = ord($this->buffer[0]) & 0x0f;
        $len = ord($this->buffer[1]) & 0x7f;
        $offset = 2;
        if ($len === 126) {
            if ($bufLen < 4) {
                return null;
            }
            $len = unpack('n', substr($this->buffer, 2, 2))[1];
            $offset = 4;
        } elseif ($len === 127) {
            if ($bufLen < 10) {
                return null;
            }
            $len = unpack('J', substr($this->buffer, 2, 8))[1];
            $offset = 10;
        }
        if ($bufLen < $offset + $len) {
            return null;
        }
        $payload = substr($this->buffer, $offset, $len);
        $this->buffer = substr($this->buffer, $offset + $len);
        if ($opcode === 8) {
            return null;
        }
        if ($opcode === 1) {
            return $payload;
        }
        return $this->tryDecodeServerFrame();
    }

    public function close(): void
    {
        if (is_resource($this->socket)) {
            @fclose($this->socket);
        }
    }
}

/** @return array{status:int, body:array<string,mixed>|null} */
function httpCall(string $method, string $url, ?string $token = null, ?array $jsonBody = null): array
{
    $headers = ['Accept: application/json'];
    if ($token !== null) {
        $headers[] = 'Authorization: Bearer ' . $token;
    }
    $content = '';
    if ($jsonBody !== null) {
        $headers[] = 'Content-Type: application/json';
        $content = json_encode($jsonBody, JSON_UNESCAPED_UNICODE | JSON_UNESCAPED_SLASHES);
    }
    $ctx = stream_context_create([
        'http' => [
            'method' => $method,
            'header' => implode("\r\n", $headers),
            'content' => $content,
            'ignore_errors' => true,
            'timeout' => 8,
        ],
    ]);
    $raw = @file_get_contents($url, false, $ctx);
    $status = 0;
    if (isset($http_response_header[0]) && preg_match('/\s(\d{3})\s/', $http_response_header[0], $m)) {
        $status = (int) $m[1];
    }
    $decoded = is_string($raw) ? json_decode($raw, true) : null;
    return ['status' => $status, 'body' => is_array($decoded) ? $decoded : null];
}

function isoUtcOffset(int $offsetSec = 0): string
{
    $dt = new DateTimeImmutable('now', new DateTimeZone('UTC'));
    if ($offsetSec !== 0) {
        $dt = $dt->modify(($offsetSec > 0 ? '+' : '') . $offsetSec . ' seconds');
    }
    return $dt->format('Y-m-d\TH:i:s.v\Z');
}

$pass = 0;
$fail = 0;
$check = static function (int $num, string $label, bool $ok, string $note = '') use (&$pass, &$fail): void {
    if ($ok) {
        $pass++;
    } else {
        $fail++;
    }
    $tag = $ok ? 'PASS' : 'FAIL';
    echo sprintf("[%02d] %s %s%s\n", $num, $tag, $label, $note !== '' ? " — {$note}" : '');
};

$pdo = new PDO(
    "mysql:host={$dbHost};port={$dbPort};dbname={$dbName};charset=utf8mb4",
    $dbUser,
    $dbPass,
    [PDO::ATTR_ERRMODE => PDO::ERRMODE_EXCEPTION, PDO::ATTR_DEFAULT_FETCH_MODE => PDO::FETCH_ASSOC]
);

$tokens = [];
$addToken = static function (PDO $pdo, int $userId, string $label, int $ttlHours = 24) use (&$tokens): void {
    $plain = 'ws_test_' . $label . '_' . bin2hex(random_bytes(8));
    $hash = hash('sha256', $plain);
    $pdo->prepare("INSERT INTO user_tokens (user_id, token_hash, expires_at_utc) VALUES (?, ?, UTC_TIMESTAMP() + INTERVAL ? HOUR)")
        ->execute([$userId, $hash, $ttlHours]);
    $tokens[$label] = $plain;
};

// Seed tối giản trên DB cô lập đã tạo sẵn schema + migration 006.
$pdo->exec("
    INSERT INTO users (id, full_name, email, phone, password_hash, system_role, status) VALUES
      (1, 'Trưởng đoàn A', 'lead@test.local', '0900000001', 'h', 'user', 'active'),
      (2, 'Thành viên A',  'mema@test.local', '0900000002', 'h', 'user', 'active'),
      (3, 'Người ngoài',   'out@test.local',  '0900000003', 'h', 'user', 'active'),
      (4, 'Thành viên B',  'memb@test.local', '0900000004', 'h', 'user', 'active'),
      (5, 'Tài khoản khóa','ban@test.local',  '0900000005', 'h', 'user', 'locked');
    INSERT INTO tours (id, title, destination, duration_days, price_vnd, status) VALUES
      (1, 'Tour Đà Lạt', 'Đà Lạt', 3, 2500000, 'published');
    INSERT INTO tour_departures (id, tour_id, starts_at_utc, status) VALUES
      (1, 1, '2026-12-20 00:00:00', 'scheduled');
    INSERT INTO tour_groups (id, departure_id, name, status) VALUES
      (10, 1, 'Đoàn A', 'active'),
      (20, 1, 'Đoàn B', 'active');
    INSERT INTO group_members (group_id, user_id, role, status, joined_at_utc) VALUES
      (10, 1, 'leader', 'active', UTC_TIMESTAMP()),
      (10, 2, 'member', 'active', UTC_TIMESTAMP()),
      (20, 4, 'member', 'active', UTC_TIMESTAMP());
");
$addToken($pdo, 1, 'leaderA');
$addToken($pdo, 2, 'memberA');
$addToken($pdo, 3, 'outsider');
$addToken($pdo, 4, 'memberB');
$addToken($pdo, 5, 'inactive');
$addToken($pdo, 2, 'expired', -2);

$clients = [];
try {
    // [01] Token sai & hết hạn bị từ chối
    $cBad = new WsTestClient($wsHost, $wsPort);
    $clients[] = $cBad;
    $cBad->sendJson(['type' => 'auth', 'token' => 'wrong_token']);
    $rBad = $cBad->readJson(2.0);
    $check(1, 'Token sai bị từ chối (SESSION_EXPIRED)', ($rBad['code'] ?? '') === 'SESSION_EXPIRED');

    $cExp = new WsTestClient($wsHost, $wsPort);
    $clients[] = $cExp;
    $cExp->sendJson(['type' => 'auth', 'token' => $tokens['expired']]);
    $rExp = $cExp->readJson(2.0);
    $check(2, 'Token hết hạn bị từ chối (SESSION_EXPIRED)', ($rExp['code'] ?? '') === 'SESSION_EXPIRED');

    $cInact = new WsTestClient($wsHost, $wsPort);
    $clients[] = $cInact;
    $cInact->sendJson(['type' => 'auth', 'token' => $tokens['inactive']]);
    $rInact = $cInact->readJson(2.0);
    $check(3, 'Tài khoản inactive bị từ chối', ($rInact['code'] ?? '') === 'SESSION_EXPIRED');

    // [02] Kết nối thành công & phân quyền subscribe đoàn
    $wsLeader = new WsTestClient($wsHost, $wsPort);
    $wsMemberA = new WsTestClient($wsHost, $wsPort);
    $wsOutsider = new WsTestClient($wsHost, $wsPort);
    $wsMemberB = new WsTestClient($wsHost, $wsPort);
    array_push($clients, $wsLeader, $wsMemberA, $wsOutsider, $wsMemberB);

    foreach ([
        [$wsLeader, $tokens['leaderA']],
        [$wsMemberA, $tokens['memberA']],
        [$wsOutsider, $tokens['outsider']],
        [$wsMemberB, $tokens['memberB']],
    ] as [$c, $tok]) {
        $c->sendJson(['type' => 'auth', 'token' => $tok]);
        $ok = $c->readJson(2.0);
        if (($ok['type'] ?? '') !== 'auth_ok') {
            throw new RuntimeException('Auth failed for valid user');
        }
    }
    $check(4, 'Token hợp lệ xác thực WebSocket thành công', true);

    $wsLeader->sendJson(['type' => 'join_group', 'group_id' => 10]);
    $wsMemberA->sendJson(['type' => 'join_group', 'group_id' => 10]);
    $wsOutsider->sendJson(['type' => 'join_group', 'group_id' => 10]);
    $wsMemberB->sendJson(['type' => 'join_group', 'group_id' => 20]);

    $jL = $wsLeader->readJson(2.0);
    $jM = $wsMemberA->readJson(2.0);
    $jO = $wsOutsider->readJson(2.0);
    $jB = $wsMemberB->readJson(2.0);
    $check(5, 'Thành viên active subscribe đúng đoàn (joined_group)', ($jL['type'] ?? '') === 'joined_group' && ($jM['type'] ?? '') === 'joined_group');
    $check(6, 'Người ngoài đoàn không subscribe được (FORBIDDEN_GROUP)', ($jO['code'] ?? '') === 'FORBIDDEN_GROUP');

    // [03] Client không được tự giả mạo phát location.updated qua WebSocket
    $wsMemberA->sendJson(['type' => 'location.updated', 'group_id' => 10, 'user_id' => 1]);
    $rForge = $wsMemberA->readJson(2.0);
    $check(7, 'Client không thể tự phát location.updated (UNSUPPORTED_EVENT)', ($rForge['code'] ?? '') === 'UNSUPPORTED_EVENT');

    // [04] Bật chia sẻ chưa có GPS -> KHÔNG phát tọa độ cũ
    $enRes = httpCall('PUT', "{$apiBase}/locations/sharing.php?group_id=10", $tokens['leaderA'], [
        'is_enabled' => true,
        'expected_state_revision' => 0,
    ]);
    $v1 = (int) ($enRes['body']['data']['consent_version'] ?? 0);
    $noEventOnEnable = $wsMemberA->readJson(0.6);
    $check(8, 'Bật chia sẻ chưa gửi GPS không phát location.updated', $enRes['status'] === 200 && $v1 === 1 && $noEventOnEnable === null);

    // [05] Gửi GPS hợp lệ qua REST -> Member A nhận location.updated qua WebSocket + đo độ trễ (20 mẫu — PROMPT 08)
    $latenciesMs = [];
    $sampleErrors = 0;
    $lastEvent = null;
    $lastCap = '';
    for ($i = 0; $i < 20; $i++) {
        $lat = 10.8010 + ($i * 0.0002);
        $lng = 106.7140 + ($i * 0.0002);
        $cap = isoUtcOffset(0);
        $lastCap = $cap;
        $t0 = hrtime(true);
        $put = httpCall('PUT', "{$apiBase}/locations/me.php?group_id=10", $tokens['leaderA'], [
            'latitude' => $lat,
            'longitude' => $lng,
            'accuracy_m' => 7.5,
            'captured_at_utc' => $cap,
            'consent_version' => $v1,
        ]);
        $evtM = $wsMemberA->readJson(3.0);
        $t1 = hrtime(true);
        $evtL = $wsLeader->readJson(1.0); // dọn khung gửi về chính leader
        if ($put['status'] === 200 && ($evtM['type'] ?? '') === 'location.updated') {
            $latenciesMs[] = round(($t1 - $t0) / 1e6, 1);
            $lastEvent = $evtM;
        } else {
            $sampleErrors++;
        }
        usleep(40000);
    }

    $hasSensitiveLeak = $lastEvent !== null && (
        array_key_exists('email', $lastEvent['data'] ?? [])
        || array_key_exists('phone', $lastEvent['data'] ?? [])
        || array_key_exists('token', $lastEvent)
    );
    $check(
        9,
        'GPS hợp lệ tạo outbox & đẩy location.updated đúng đoàn, không lộ PII (20 mẫu)',
        count($latenciesMs) === 20
            && $sampleErrors === 0
            && ($lastEvent['group_id'] ?? 0) === 10
            && ($lastEvent['user_id'] ?? 0) === 1
            && ($lastEvent['consent_version'] ?? 0) === 1
            && is_string($lastEvent['event_id'] ?? null)
            && is_int($lastEvent['event_seq'] ?? null)
            && !$hasSensitiveLeak,
        '20/20 mẫu, errors=' . $sampleErrors
    );

    // [06] Không rò rỉ sang Outsider và Đoàn B
    $wsOutsider->sendJson(['type' => 'ping']);
    $wsMemberB->sendJson(['type' => 'ping']);
    $pO = $wsOutsider->readJson(1.5);
    $pB = $wsMemberB->readJson(1.5);
    $check(10, 'Người ngoài đoàn và Đoàn B không nhận được event GPS của Đoàn A', ($pO['type'] ?? '') === 'pong' && ($pB['type'] ?? '') === 'pong');

    // [07] Gửi GPS trùng timestamp -> ignored_stale_or_duplicate -> KHÔNG phát event
    $stalePut = httpCall('PUT', "{$apiBase}/locations/me.php?group_id=10", $tokens['leaderA'], [
        'latitude' => 10.8099,
        'longitude' => 106.7199,
        'accuracy_m' => 5.0,
        'captured_at_utc' => $lastCap,
        'consent_version' => $v1,
    ]);
    $noEventStale = $wsMemberA->readJson(0.6);
    $check(
        11,
        'GPS cũ/trùng (ignored_stale_or_duplicate) không tạo event WebSocket',
        ($stalePut['body']['data']['status'] ?? '') === 'ignored_stale_or_duplicate' && $noEventStale === null
    );

    // [08] Outbox không tích lũy lịch sử (sau khi worker xử lý -> 0 dòng; trước khi xử lý tối đa 1 dòng/user/group)
    $outboxCount = (int) $pdo->query('SELECT COUNT(*) FROM location_ws_outbox')->fetchColumn();
    $check(12, 'Outbox không lưu lịch sử GPS (đã dọn sau phát)', $outboxCount === 0, "rows={$outboxCount}");

    // [09] Tắt chia sẻ -> đẩy location.revoked (KHÔNG chứa tọa độ)
    $disRes = httpCall('PUT', "{$apiBase}/locations/sharing.php?group_id=10", $tokens['leaderA'], ['is_enabled' => false]);
    $revEvt = $wsMemberA->readJson(3.0);
    $wsLeader->readJson(1.0);
    $check(
        13,
        'Tắt chia sẻ phát location.revoked không chứa tọa độ',
        $disRes['status'] === 200
            && ($revEvt['type'] ?? '') === 'location.revoked'
            && ($revEvt['group_id'] ?? 0) === 10
            && ($revEvt['user_id'] ?? 0) === 1
            && ($revEvt['consent_version'] ?? 0) === 1
            && !array_key_exists('data', $revEvt)
            && !array_key_exists('latitude', $revEvt)
    );

    // [10] Rollback transaction không phát event
    $pdo->beginTransaction();
    $pdo->exec("INSERT INTO location_ws_outbox (group_id, user_id, event_type, consent_version, updated_at_utc) VALUES (10, 1, 'revoked', 1, UTC_TIMESTAMP(3))");
    $pdo->rollBack();
    $noEventRollback = $wsMemberA->readJson(0.6);
    $check(14, 'Transaction rollback không phát event WebSocket', $noEventRollback === null);

    // [11] Event outbox có vị trí đã hết TTL -> worker KHÔNG phát tọa độ & tự dọn
    $pdo->exec("
        UPDATE location_shares SET is_enabled = 1, consent_version = 2, consent_updated_at_utc = UTC_TIMESTAMP(3) - INTERVAL 500 SECOND WHERE group_id = 10 AND user_id = 1;
        INSERT INTO group_locations (group_id, user_id, consent_version, latitude, longitude, accuracy_m, captured_at_utc, received_at_utc)
        VALUES (10, 1, 2, 10.8050000, 106.7150000, 5.00, UTC_TIMESTAMP(3) - INTERVAL 300 SECOND, UTC_TIMESTAMP(3) - INTERVAL 300 SECOND);
        INSERT INTO location_ws_outbox (group_id, user_id, event_type, consent_version, updated_at_utc)
        VALUES (10, 1, 'updated', 2, UTC_TIMESTAMP(3));
    ");
    $noEventExpired = $wsMemberA->readJson(0.8);
    $outboxAfterExpired = (int) $pdo->query('SELECT COUNT(*) FROM location_ws_outbox')->fetchColumn();
    $check(15, 'Event hết TTL không phát tọa độ & được dọn khỏi outbox', $noEventExpired === null && $outboxAfterExpired === 0);

    // [12] revokeSharingInsideTransaction (helper cho Thuận) phát location.revoked sau commit
    $pdo->beginTransaction();
    LocationRepository::revokeSharingInsideTransaction($pdo, 10, 1);
    $pdo->commit();
    $revHelperEvt = $wsMemberA->readJson(3.0);
    $wsLeader->readJson(1.0);
    $check(
        16,
        'revokeSharingInsideTransaction() phát location.revoked sau commit',
        ($revHelperEvt['type'] ?? '') === 'location.revoked' && ($revHelperEvt['user_id'] ?? 0) === 1
    );

    // [13] Thành viên rời đoàn (gm.status = 'left') lập tức không nhận event GPS nữa
    $pdo->exec("UPDATE group_members SET status = 'left' WHERE group_id = 10 AND user_id = 2");
    $curEn2 = httpCall('GET', "{$apiBase}/locations/sharing.php?group_id=10", $tokens['leaderA']);
    $en2 = httpCall('PUT', "{$apiBase}/locations/sharing.php?group_id=10", $tokens['leaderA'], [
        'is_enabled' => true,
        'expected_state_revision' => (int) ($curEn2['body']['data']['state_revision'] ?? 0),
    ]);
    $v3 = (int) ($en2['body']['data']['consent_version'] ?? 0);
    httpCall('PUT', "{$apiBase}/locations/me.php?group_id=10", $tokens['leaderA'], [
        'latitude' => 10.8080,
        'longitude' => 106.7180,
        'accuracy_m' => 5.0,
        'captured_at_utc' => isoUtcOffset(0),
        'consent_version' => $v3,
    ]);
    $leaderGot = $wsLeader->readJson(2.0);
    $leftMemberGot = $wsMemberA->readJson(0.7);
    $check(
        17,
        'Thành viên đã rời đoàn không nhận event GPS mới (re-verify trực tiếp)',
        ($leaderGot['type'] ?? '') === 'location.updated' && $leftMemberGot === null
    );

    // [14] Chat nhóm của Thiên vẫn hoạt động bình thường trên cùng WebSocket server
    $pdo->exec("UPDATE group_members SET status = 'active' WHERE group_id = 10 AND user_id = 2");
    $wsMemberA->sendJson(['type' => 'join_group', 'group_id' => 10]);
    $wsMemberA->readJson(2.0);
    $wsLeader->sendJson([
        'type' => 'send_message',
        'group_id' => 10,
        'client_msg_id' => 'gps-coexist-' . time(),
        'content' => 'Kiểm thử chat hoạt động cùng GPS realtime',
    ]);
    $ackChat = $wsLeader->readJson(2.0);
    $wsLeader->readJson(1.0);
    $recvChat = $wsMemberA->readJson(2.0);
    $check(
        18,
        'Chat nhóm của Thiên hoạt động bình thường song song với GPS realtime',
        ($ackChat['type'] ?? '') === 'message_ack' && ($recvChat['type'] ?? '') === 'chat_message'
    );

    $sortedLat = $latenciesMs;
    sort($sortedLat);
    $nLat = count($sortedLat);
    $avgLatency = $nLat > 0 ? round(array_sum($sortedLat) / $nLat, 1) : -1;
    $medianLatency = $nLat > 0
        ? ($nLat % 2 === 1 ? $sortedLat[intdiv($nLat, 2)] : round(($sortedLat[$nLat / 2 - 1] + $sortedLat[$nLat / 2]) / 2, 1))
        : -1;
    $p95Idx = $nLat > 0 ? (int) max(0, ceil($nLat * 0.95) - 1) : 0;
    $p95Latency = $nLat > 0 ? $sortedLat[$p95Idx] : -1;
    $maxLatency = $nLat > 0 ? max($sortedLat) : -1;
    echo "\nLATENCY SUMMARY (REST write -> outbox -> WS -> client): n={$nLat}, errors={$sampleErrors}, avg={$avgLatency}ms, median={$medianLatency}ms, p95={$p95Latency}ms, max={$maxLatency}ms\n";
    echo "GPS WEBSOCKET INTEGRATION SUMMARY: {$pass} PASS, {$fail} FAIL\n";
    exit($fail > 0 ? 1 : 0);
} finally {
    foreach ($clients as $c) {
        $c->close();
    }
}
