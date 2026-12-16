<?php
declare(strict_types=1);

if (PHP_SAPI !== 'cli') {
    http_response_code(404);
    exit(1);
}

require_once __DIR__ . '/Protocol.php';
require_once __DIR__ . '/../core/Database.php';
require_once __DIR__ . '/../core/AuthMiddleware.php';
require_once __DIR__ . '/../core/AuthorizationPolicy.php';
require_once __DIR__ . '/../core/Validation.php';
require_once __DIR__ . '/../core/ChatRepository.php';
require_once __DIR__ . '/../core/LocationConfig.php';
require_once __DIR__ . '/../core/LocationValidation.php';

$config = Database::loadConfig();
$gpsConfig = LocationConfig::load($config);
$limits = ($config['ws']['limits'] ?? []) + [
    'header_bytes' => 8192,
    'frame_bytes' => 16384,
    'message_bytes' => 16384,
    'buffer_bytes' => 32768,
    'clients' => 64,
    'handshake_seconds' => 5,
    'auth_seconds' => $config['app']['ws_auth_timeout_seconds'] ?? 5,
    'idle_seconds' => 90,
    'frames_per_second' => 5,
    'burst_frames' => 20,
];
foreach ($limits as $value) {
    if (!is_int($value) || $value < 1) {
        fwrite(STDERR, "[CMP177-WS] Limits must be positive integers.\n");
        exit(1);
    }
}
if ($limits['frame_bytes'] > 65535 || $limits['frame_bytes'] < 125
    || $limits['buffer_bytes'] < max($limits['header_bytes'], $limits['frame_bytes'] + 8)
) {
    fwrite(STDERR, "[CMP177-WS] Frame or input buffer configuration is invalid.\n");
    exit(1);
}

$lockName = 'cmp177:outbox:' . substr(hash('sha256', $config['db']['name']), 0, 48);
try {
    $pdo = Database::connect($config);
    $pdo->query('SELECT announcement_id FROM announcement_ws_outbox LIMIT 0');
    $lock = $pdo->prepare('SELECT GET_LOCK(?, 0)');
    $lock->execute([$lockName]);
    if ((int) $lock->fetchColumn() !== 1) {
        fwrite(STDERR, "[CMP177-WS] Another WebSocket worker owns this database.\n");
        exit(1);
    }
} catch (PDOException $e) {
    fwrite(STDERR, "[CMP177-WS] Check MySQL connection and migration 002.\n");
    exit(1);
}

$hasLocationOutbox = false;
try {
    $pdo->query('SELECT event_seq FROM location_ws_outbox LIMIT 0');
    $hasLocationOutbox = true;
} catch (PDOException $e) {
    $hasLocationOutbox = false;
}

$host = $config['ws']['host'] ?? '0.0.0.0';
$port = (int) ($config['ws']['port'] ?? 8081);
$server = stream_socket_server("tcp://{$host}:{$port}", $errno, $errstr);
if ($server === false) {
    fwrite(STDERR, "Khong the mo WebSocket tai {$host}:{$port} - {$errstr} ({$errno})\n");
    exit(1);
}
stream_set_blocking($server, false);
echo "[CMP177-WS] Dang lang nghe tai ws://{$host}:{$port}\n";

$clients = [];
$nextPoll = 0.0;
while (true) {
    $read = [$server];
    foreach ($clients as $client) {
        $read[] = $client['socket'];
    }
    $write = $except = null;
    if (@stream_select($read, $write, $except, 0, 250000) === false) {
        continue;
    }

    $now = wsNow();
    foreach ($clients as $id => $client) {
        if ($client['deadline'] > $now) {
            continue;
        }
        if (!$client['handshake']) {
            @fwrite($client['socket'], WebSocketProtocol::httpError('408 Request Timeout'));
            wsCloseClient($clients, $id);
        } else {
            if ($client['user'] === null) {
                wsSendJson($client['socket'], ['type' => 'error', 'code' => 'AUTH_TIMEOUT']);
            }
            wsCloseClient($clients, $id, 1008);
        }
    }

    if (in_array($server, $read, true)) {
        $conn = @stream_socket_accept($server, 0);
        if ($conn !== false) {
            stream_set_blocking($conn, false);
            if (count($clients) >= $limits['clients']) {
                @fwrite($conn, WebSocketProtocol::httpError('503 Service Unavailable'));
                fclose($conn);
            } else {
                $clients[(int) $conn] = [
                    'socket' => $conn,
                    'handshake' => false,
                    'buffer' => '',
                    'fragment' => null,
                    'deadline' => $now + $limits['handshake_seconds'],
                    'budget' => (float) $limits['burst_frames'],
                    'budget_at' => $now,
                    'token' => null,
                    'user' => null,
                    'groups' => [],
                ];
            }
        }
    }

    try {
        foreach ($read as $socket) {
            if ($socket === $server || !is_resource($socket) || !isset($clients[(int) $socket])) {
                continue;
            }
            wsRead($pdo, $clients, (int) $socket, $limits);
        }
        if ($now >= $nextPoll) {
            $nextPoll = $now + 0.25;
            wsPollAnnouncements($pdo, $clients);
            if ($hasLocationOutbox) {
                wsPollLocations($pdo, $clients, $gpsConfig);
            }
        }
    } catch (PDOException $e) {
        // A failed database check must not leave clients authorized on stale state.
        fwrite(STDERR, "[CMP177-WS] Database unavailable. Restart the WebSocket process after recovery.\n");
        foreach (array_keys($clients) as $id) {
            wsCloseClient($clients, $id, $clients[$id]['handshake'] ? 1011 : null);
        }
        exit(1);
    }
}

function wsNow(): float
{
    return hrtime(true) / 1e9;
}

function wsRead(PDO $pdo, array &$clients, int $id, array $limits): void
{
    $client = &$clients[$id];
    $socket = $client['socket'];
    $free = $limits['buffer_bytes'] - strlen($client['buffer']);
    if (!$client['handshake']) {
        $free = min($free, $limits['header_bytes'] - strlen($client['buffer']));
    }
    if ($free <= 0) {
        wsCloseClient($clients, $id, 1009);
        return;
    }
    $chunk = @fread($socket, min(4096, $free));
    if ($chunk === false || ($chunk === '' && feof($socket))) {
        wsCloseClient($clients, $id);
        return;
    }

    $client['buffer'] .= $chunk;
    if (!$client['handshake']) {
        $end = strpos($client['buffer'], "\r\n\r\n");
        if ($end === false) {
            if (strlen($client['buffer']) >= $limits['header_bytes']) {
                @fwrite($socket, WebSocketProtocol::httpError('431 Request Header Fields Too Large'));
                wsCloseClient($clients, $id);
            }
            return;
        }
        $response = WebSocketProtocol::handshake(substr($client['buffer'], 0, $end));
        if (@fwrite($socket, $response) !== strlen($response) || !str_starts_with($response, 'HTTP/1.1 101 ')) {
            wsCloseClient($clients, $id);
            return;
        }
        $client['buffer'] = substr($client['buffer'], $end + 4);
        $client['handshake'] = true;
        $client['deadline'] = wsNow() + $limits['auth_seconds'];
    }

    try {
        while (isset($clients[$id]) && ($frame = WebSocketProtocol::decode($client['buffer'], $limits['frame_bytes'])) !== null) {
            $now = wsNow();
            $client['budget'] = min(
                $limits['burst_frames'],
                $client['budget'] + ($now - $client['budget_at']) * $limits['frames_per_second']
            );
            $client['budget_at'] = $now;
            if ($now >= $client['deadline'] || $client['budget'] < 1) {
                throw new WebSocketProtocolError('Deadline or rate limit exceeded', 1008);
            }
            $client['budget'] -= 1;
            wsHandleFrame($pdo, $clients, $id, $frame, $limits);
            if (isset($clients[$id]) && $client['user'] !== null) {
                $client['deadline'] = wsNow() + $limits['idle_seconds'];
            }
        }
    } catch (WebSocketProtocolError $e) {
        wsCloseClient($clients, $id, $e->getCode());
    }
}

function wsHandleFrame(PDO $pdo, array &$clients, int $id, array $frame, array $limits): void
{
    $client = &$clients[$id];
    $opcode = $frame['opcode'];
    $payload = $frame['payload'];
    if ($opcode === 8) {
        WebSocketProtocol::validateClose($payload);
        wsWrite($client['socket'], WebSocketProtocol::encode($payload, 8));
        wsCloseClient($clients, $id);
        return;
    }
    if ($opcode === 9) {
        wsWrite($client['socket'], WebSocketProtocol::encode($payload, 10));
        return;
    }
    if ($opcode === 10) {
        return;
    }
    if (($opcode === 0) !== ($client['fragment'] !== null)) {
        throw new WebSocketProtocolError('Unexpected continuation or data frame', 1002);
    }
    if ($opcode === 2) {
        throw new WebSocketProtocolError('Binary messages are unsupported', 1003);
    }
    if (strlen($client['fragment'] ?? '') + strlen($payload) > $limits['message_bytes']) {
        throw new WebSocketProtocolError('Message too large', 1009);
    }
    $message = ($client['fragment'] ?? '') . $payload;
    $client['fragment'] = $frame['fin'] ? null : $message;
    if ($frame['fin']) {
        WebSocketProtocol::validateText($message);
        wsHandleMessage($pdo, $clients, $id, $message);
    }
}

function wsGroupId(mixed $value): int
{
    if (!is_int($value) && !is_string($value)) {
        return 0;
    }
    return filter_var($value, FILTER_VALIDATE_INT, ['options' => ['min_range' => 1]]) ?: 0;
}

function wsHandleMessage(PDO $pdo, array &$clients, int $clientId, string $payload): void
{
    $data = json_decode($payload, true, 16);
    if (!is_array($data) || !is_string($data['type'] ?? null)) {
        wsSendJson($clients[$clientId]['socket'], [
            'type' => 'error',
            'code' => 'INVALID_PAYLOAD',
            'message' => 'Khung dữ liệu WebSocket không hợp lệ.',
        ]);
        return;
    }

    $type = $data['type'];
    if ($type === 'ping') {
        wsSendJson($clients[$clientId]['socket'], ['type' => 'pong']);
        return;
    }

    if ($type === 'auth') {
        if ($clients[$clientId]['user'] !== null) {
            wsCloseClient($clients, $clientId, 1008);
            return;
        }
        $token = is_string($data['token'] ?? null) ? $data['token'] : '';
        $user = AuthMiddleware::authenticateToken($pdo, $token);
        if ($user === null) {
            wsSendJson($clients[$clientId]['socket'], [
                'type' => 'error',
                'code' => 'SESSION_EXPIRED',
                'message' => 'Token hết hạn hoặc không hợp lệ.',
            ]);
            wsCloseClient($clients, $clientId, 1008);
            return;
        }
        $clients[$clientId]['token'] = $token;
        $clients[$clientId]['user'] = $user;
        wsSendJson($clients[$clientId]['socket'], [
            'type' => 'auth_ok',
            'user_id' => $user['id'],
            'full_name' => $user['full_name'],
        ]);
        return;
    }

    // Mọi thao tác khác đều yêu cầu đã xác thực và re-verify token với MySQL
    $token = $clients[$clientId]['token'] ?? null;
    if (!is_string($token)) {
        wsSendJson($clients[$clientId]['socket'], [
            'type' => 'error',
            'code' => 'UNAUTHORIZED',
            'message' => 'Chưa xác thực kết nối WebSocket.',
        ]);
        return;
    }
    $user = AuthMiddleware::authenticateToken($pdo, $token);
    if ($user === null) {
        wsSendJson($clients[$clientId]['socket'], [
            'type' => 'error',
            'code' => 'SESSION_EXPIRED',
            'message' => 'Phiên đăng nhập đã hết hạn hoặc bị thu hồi.',
        ]);
        wsCloseClient($clients, $clientId, 1008);
        return;
    }
    $clients[$clientId]['user'] = $user;

    if ($type === 'join_group') {
        $groupId = wsGroupId($data['group_id'] ?? null);
        $membership = AuthorizationPolicy::findActiveMembership($pdo, $groupId, $user['id']);
        if ($membership === null) {
            wsSendJson($clients[$clientId]['socket'], [
                'type' => 'error',
                'code' => 'FORBIDDEN_GROUP',
                'group_id' => $groupId,
                'message' => 'Bạn không có quyền tham gia kênh chat của đoàn này.',
            ]);
            return;
        }
        $clients[$clientId]['groups'][$groupId] = true;
        wsSendJson($clients[$clientId]['socket'], [
            'type' => 'joined_group',
            'group_id' => $groupId,
        ]);
        return;
    }

    if ($type === 'leave_group') {
        $groupId = wsGroupId($data['group_id'] ?? null);
        if ($groupId > 0) {
            unset($clients[$clientId]['groups'][$groupId]);
        }
        wsSendJson($clients[$clientId]['socket'], [
            'type' => 'left_group',
            'group_id' => $groupId,
        ]);
        return;
    }

    if ($type === 'send_message') {
        $groupId = wsGroupId($data['group_id'] ?? null);
        $clientMsgIdRaw = is_string($data['client_msg_id'] ?? null) ? $data['client_msg_id'] : null;

        $membership = AuthorizationPolicy::findActiveMembership($pdo, $groupId, $user['id']);
        if ($membership === null) {
            unset($clients[$clientId]['groups'][$groupId]);
            wsSendJson($clients[$clientId]['socket'], [
                'type' => 'error',
                'code' => 'FORBIDDEN_GROUP',
                'group_id' => $groupId,
                'client_msg_id' => $clientMsgIdRaw,
                'message' => 'Bạn không còn quyền gửi tin trong đoàn này.',
            ]);
            return;
        }

        $clientIdCheck = Validation::validateClientMsgId($clientMsgIdRaw);
        if (!$clientIdCheck['valid']) {
            wsSendJson($clients[$clientId]['socket'], [
                'type' => 'error',
                'code' => 'VALIDATION_ERROR',
                'client_msg_id' => $clientMsgIdRaw,
                'message' => $clientIdCheck['error'],
            ]);
            return;
        }

        $contentCheck = Validation::validateChatContent($data['content'] ?? null);
        if (!$contentCheck['valid']) {
            wsSendJson($clients[$clientId]['socket'], [
                'type' => 'error',
                'code' => 'VALIDATION_ERROR',
                'client_msg_id' => $clientIdCheck['value'],
                'message' => $contentCheck['error'],
            ]);
            return;
        }

        // Lưu MySQL thành công trước khi ack & broadcast
        $saved = ChatRepository::saveMessage(
            $pdo,
            $groupId,
            $user['id'],
            $clientIdCheck['value'],
            $contentCheck['value']
        );
        $message = $saved['message'];

        wsSendJson($clients[$clientId]['socket'], [
            'type' => 'message_ack',
            'group_id' => $groupId,
            'client_msg_id' => $message['client_msg_id'],
            'message' => $message,
            'deduplicated' => $saved['deduplicated'],
        ]);

        // Không broadcast lặp lại nếu chỉ là retry idempotent
        if (!$saved['deduplicated']) {
            wsBroadcastToGroup($pdo, $clients, $groupId, [
                'type' => 'chat_message',
                'group_id' => $groupId,
                'message' => $message,
            ]);
        }
        return;
    }

    wsSendJson($clients[$clientId]['socket'], [
        'type' => 'error',
        'code' => 'UNSUPPORTED_EVENT',
        'message' => 'Loại sự kiện WebSocket không được hỗ trợ.',
    ]);
}

function wsPollAnnouncements(PDO $pdo, array &$clients): void
{
    $events = $pdo->query(
        'SELECT q.announcement_id, a.group_id
         FROM announcement_ws_outbox q
         INNER JOIN group_announcements a ON a.id = q.announcement_id
         ORDER BY q.announcement_id LIMIT 32'
    )->fetchAll();
    $delete = $pdo->prepare('DELETE FROM announcement_ws_outbox WHERE announcement_id = ?');
    foreach ($events as $event) {
        $groupId = (int) $event['group_id'];
        $announcementId = (int) $event['announcement_id'];
        wsBroadcastToGroup($pdo, $clients, $groupId, [
            'type' => 'announcement_new',
            'group_id' => $groupId,
            'announcement' => ['id' => $announcementId],
        ]);
        $delete->execute([$announcementId]);
    }
}

function wsPollLocations(PDO $pdo, array &$clients, array $gpsConfig): void
{
    $events = $pdo->query(
        'SELECT group_id, user_id, event_type, consent_version, event_seq
         FROM location_ws_outbox
         ORDER BY event_seq ASC
         LIMIT 64'
    )->fetchAll();
    if (empty($events)) {
        return;
    }

    $serverTimeRaw = (string) $pdo->query(
        "SELECT DATE_FORMAT(UTC_TIMESTAMP(3), '%Y-%m-%d %H:%i:%s.%f')"
    )->fetchColumn();
    $serverTimeIso = LocationValidation::formatMysqlUtcToIso(substr($serverTimeRaw, 0, 23)) ?? '';

    $ttlSeconds = (int) ($gpsConfig['ttl_seconds'] ?? 180);
    $maxFutureSkew = (int) ($gpsConfig['max_future_skew_seconds'] ?? 60);

    $verifyStmt = $pdo->prepare(
        "SELECT gm.user_id,
                u.full_name AS display_name,
                gm.role,
                gl.consent_version,
                gl.latitude,
                gl.longitude,
                gl.accuracy_m,
                gl.captured_at_utc,
                gl.received_at_utc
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
           AND ls.user_id = :user_id
           AND ls.is_enabled = 1
           AND gm.status = 'active'
           AND tg.status = 'active'
           AND u.status = 'active'
           AND gl.consent_version = ls.consent_version
           AND gl.consent_version = :expected_version
           AND gl.captured_at_utc >= ls.consent_updated_at_utc
           AND gl.received_at_utc >= ls.consent_updated_at_utc
           AND gl.received_at_utc >= UTC_TIMESTAMP(3) - INTERVAL :ttl_received SECOND
           AND gl.captured_at_utc >= UTC_TIMESTAMP(3) - INTERVAL :ttl_captured SECOND
           AND gl.captured_at_utc <= UTC_TIMESTAMP(3) + INTERVAL :max_future_skew SECOND
         LIMIT 1"
    );
    $deleteStmt = $pdo->prepare(
        'DELETE FROM location_ws_outbox WHERE group_id = ? AND user_id = ? AND event_seq = ?'
    );

    foreach ($events as $event) {
        $groupId = (int) $event['group_id'];
        $userId = (int) $event['user_id'];
        $eventType = (string) $event['event_type'];
        $consentVersion = (int) $event['consent_version'];
        $eventSeq = (int) $event['event_seq'];
        $eventId = "loc:{$groupId}:{$userId}:{$consentVersion}:{$eventSeq}";

        if ($eventType === 'revoked') {
            wsBroadcastToGroup($pdo, $clients, $groupId, [
                'type' => 'location.revoked',
                'event_id' => $eventId,
                'event_seq' => $eventSeq,
                'group_id' => $groupId,
                'user_id' => $userId,
                'consent_version' => $consentVersion,
                'server_time_utc' => $serverTimeIso,
            ]);
            $deleteStmt->execute([$groupId, $userId, $eventSeq]);
            continue;
        }

        if ($eventType === 'updated') {
            $verifyStmt->execute([
                ':group_id' => $groupId,
                ':user_id' => $userId,
                ':expected_version' => $consentVersion,
                ':ttl_received' => $ttlSeconds,
                ':ttl_captured' => $ttlSeconds,
                ':max_future_skew' => $maxFutureSkew,
            ]);
            $row = $verifyStmt->fetch();
            if ($row !== false) {
                wsBroadcastToGroup($pdo, $clients, $groupId, [
                    'type' => 'location.updated',
                    'event_id' => $eventId,
                    'event_seq' => $eventSeq,
                    'group_id' => $groupId,
                    'user_id' => $userId,
                    'consent_version' => (int) $row['consent_version'],
                    'server_time_utc' => $serverTimeIso,
                    'data' => [
                        'display_name' => (string) $row['display_name'],
                        'role' => (string) $row['role'],
                        'latitude' => (float) $row['latitude'],
                        'longitude' => (float) $row['longitude'],
                        'accuracy_m' => $row['accuracy_m'] === null ? null : (float) $row['accuracy_m'],
                        'captured_at_utc' => LocationValidation::formatMysqlUtcToIso((string) $row['captured_at_utc']) ?? '',
                        'received_at_utc' => LocationValidation::formatMysqlUtcToIso((string) $row['received_at_utc']) ?? '',
                    ],
                ]);
            }
            $deleteStmt->execute([$groupId, $userId, $eventSeq]);
        }
    }
}

function wsBroadcastToGroup(PDO $pdo, array &$clients, int $groupId, array $payload): void
{
    foreach ($clients as $id => $client) {
        if ($client['user'] === null || empty($client['groups'][$groupId])) {
            continue;
        }
        $user = AuthMiddleware::authenticateToken($pdo, $client['token']);
        if ($user === null || $user['id'] !== $client['user']['id']) {
            wsSendJson($client['socket'], ['type' => 'error', 'code' => 'SESSION_EXPIRED']);
            wsCloseClient($clients, $id, 1008);
            continue;
        }
        if (AuthorizationPolicy::findActiveMembership($pdo, $groupId, $user['id']) === null) {
            unset($clients[$id]['groups'][$groupId]);
            continue;
        }
        wsSendJson($client['socket'], $payload);
    }
}

function wsSendJson($socket, array $payload): void
{
    $json = json_encode($payload, JSON_UNESCAPED_UNICODE | JSON_UNESCAPED_SLASHES);
    if ($json !== false) {
        wsWrite($socket, WebSocketProtocol::encode($json));
    }
}

function wsWrite($socket, string $frame): void
{
    if (@fwrite($socket, $frame) !== strlen($frame)) {
        // Fail a slow connection rather than retaining an unbounded output queue.
        @stream_socket_shutdown($socket, STREAM_SHUT_RDWR);
    }
}

function wsCloseClient(array &$clients, int $id, ?int $code = null): void
{
    $socket = $clients[$id]['socket'];
    if ($code !== null) {
        wsWrite($socket, WebSocketProtocol::encode(pack('n', $code), 8));
    }
    fclose($socket);
    unset($clients[$id]);
}
