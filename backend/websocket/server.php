<?php
declare(strict_types=1);

/**
 * WebSocket Server thuần PHP (RFC 6455) cho phân hệ Thiên (CMP177).
 * Chạy bằng CLI: `php backend/websocket/server.php`
 *
 * Bảo mật & nghiệp vụ:
 * 1. Client phải gửi frame `auth` với Bearer token hợp lệ trong 5 giây đầu.
 * 2. Kiểm tra quyền thành viên active với MySQL khi `join_group` và mỗi lần `send_message`.
 * 3. Lưu MySQL thành công (idempotent theo client_msg_id) trước khi ack & broadcast.
 */

if (PHP_SAPI !== 'cli') {
    fwrite(STDERR, "WebSocket server chi duoc chay qua PHP CLI.\n");
    exit(1);
}

require_once __DIR__ . '/../core/Database.php';
require_once __DIR__ . '/../core/AuthMiddleware.php';
require_once __DIR__ . '/../core/AuthorizationPolicy.php';
require_once __DIR__ . '/../core/Validation.php';
require_once __DIR__ . '/../core/ChatRepository.php';

$config = Database::loadConfig();
$pdo = Database::connect($config);

$host = $config['ws']['host'] ?? '0.0.0.0';
$port = (int) ($config['ws']['port'] ?? 8081);
$authTimeout = (int) ($config['app']['ws_auth_timeout_seconds'] ?? 5);

$server = stream_socket_server("tcp://{$host}:{$port}", $errno, $errstr);
if ($server === false) {
    fwrite(STDERR, "Khong the mo WebSocket tai {$host}:{$port} - {$errstr} ({$errno})\n");
    exit(1);
}
stream_set_blocking($server, false);
echo "[CMP177-WS] Dang lang nghe tai ws://{$host}:{$port}\n";

/** @var array<int, array<string, mixed>> $clients */
$clients = [];

while (true) {
    $read = [$server];
    foreach ($clients as $client) {
        $read[] = $client['socket'];
    }
    $write = null;
    $except = null;

    $changed = @stream_select($read, $write, $except, 1);
    if ($changed === false) {
        continue;
    }

    if (in_array($server, $read, true)) {
        $conn = @stream_socket_accept($server, 0);
        if ($conn !== false) {
            stream_set_blocking($conn, false);
            $id = (int) $conn;
            $clients[$id] = [
                'id' => $id,
                'socket' => $conn,
                'handshake' => false,
                'buffer' => '',
                'connected_at' => time(),
                'token' => null,
                'user' => null,
                'groups' => [],
            ];
        }
        $key = array_search($server, $read, true);
        if ($key !== false) {
            unset($read[$key]);
        }
    }

    foreach ($read as $sock) {
        $id = (int) $sock;
        if (!isset($clients[$id])) {
            continue;
        }
        $chunk = @fread($sock, 8192);
        if ($chunk === false || $chunk === '') {
            if (@feof($sock) || $chunk === false) {
                wsCloseClient($clients, $id);
            }
            continue;
        }

        if (!$clients[$id]['handshake']) {
            $clients[$id]['buffer'] .= $chunk;
            if (str_contains($clients[$id]['buffer'], "\r\n\r\n")) {
                if (!wsPerformHandshake($clients[$id])) {
                    wsCloseClient($clients, $id);
                }
            }
            continue;
        }

        $clients[$id]['buffer'] .= $chunk;
        while (($frame = wsDecodeFrame($clients[$id]['buffer'])) !== null) {
            if ($frame['opcode'] === 0x8) { // Close
                wsCloseClient($clients, $id);
                break;
            }
            if ($frame['opcode'] === 0x9) { // Ping
                wsSendRaw($clients[$id]['socket'], wsEncodeFrame($frame['payload'], 0xA));
                continue;
            }
            if ($frame['opcode'] === 0x1) { // Text
                wsHandleMessage($pdo, $clients, $id, $frame['payload']);
                if (!isset($clients[$id])) {
                    break;
                }
            }
        }
    }

    // Ngắt kết nối nếu client chưa xác thực trong thời gian quy định
    $now = time();
    foreach ($clients as $id => $client) {
        if ($client['handshake'] && $client['user'] === null && ($now - $client['connected_at']) > $authTimeout) {
            wsSendJson($client['socket'], [
                'type' => 'error',
                'code' => 'AUTH_TIMEOUT',
                'message' => 'Hết thời gian xác thực kết nối WebSocket.',
            ]);
            wsCloseClient($clients, $id);
        }
    }
}

function wsPerformHandshake(array &$client): bool
{
    $raw = $client['buffer'];
    $headerEnd = strpos($raw, "\r\n\r\n");
    if ($headerEnd === false) {
        return false;
    }
    $headers = substr($raw, 0, $headerEnd);
    $client['buffer'] = substr($raw, $headerEnd + 4);

    if (!preg_match('/Sec-WebSocket-Key:\s*(.+)\r\n/i', $headers, $matches)) {
        return false;
    }
    $key = trim($matches[1]);
    $accept = base64_encode(sha1($key . '258EAFA5-E914-47DA-95CA-C5AB0DC85B11', true));

    $response = "HTTP/1.1 101 Switching Protocols\r\n"
        . "Upgrade: websocket\r\n"
        . "Connection: Upgrade\r\n"
        . "Sec-WebSocket-Accept: {$accept}\r\n\r\n";

    @fwrite($client['socket'], $response);
    $client['handshake'] = true;
    return true;
}

function wsHandleMessage(PDO $pdo, array &$clients, int $clientId, string $payload): void
{
    $data = json_decode($payload, true);
    if (!is_array($data) || !isset($data['type'])) {
        wsSendJson($clients[$clientId]['socket'], [
            'type' => 'error',
            'code' => 'INVALID_PAYLOAD',
            'message' => 'Khung dữ liệu WebSocket không hợp lệ.',
        ]);
        return;
    }

    $type = (string) $data['type'];
    if ($type === 'ping') {
        wsSendJson($clients[$clientId]['socket'], ['type' => 'pong']);
        return;
    }

    if ($type === 'auth') {
        $token = is_string($data['token'] ?? null) ? $data['token'] : '';
        $user = AuthMiddleware::authenticateToken($pdo, $token);
        if ($user === null) {
            wsSendJson($clients[$clientId]['socket'], [
                'type' => 'error',
                'code' => 'SESSION_EXPIRED',
                'message' => 'Token hết hạn hoặc không hợp lệ.',
            ]);
            wsCloseClient($clients, $clientId);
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
        wsCloseClient($clients, $clientId);
        return;
    }
    $clients[$clientId]['user'] = $user;

    if ($type === 'join_group') {
        $groupId = isset($data['group_id']) ? (int) $data['group_id'] : 0;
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

    if ($type === 'send_message') {
        $groupId = isset($data['group_id']) ? (int) $data['group_id'] : 0;
        $clientMsgIdRaw = $data['client_msg_id'] ?? null;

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

    if ($type === 'announcement_created') {
        $groupId = isset($data['group_id']) ? (int) $data['group_id'] : 0;
        $announcementId = isset($data['announcement_id']) ? (int) $data['announcement_id'] : 0;
        $membership = AuthorizationPolicy::findActiveMembership($pdo, $groupId, $user['id']);
        if ($membership === null || !AuthorizationPolicy::canPostAnnouncement($membership)) {
            wsSendJson($clients[$clientId]['socket'], [
                'type' => 'error',
                'code' => 'FORBIDDEN_POST_ANNOUNCEMENT',
                'message' => 'Không có quyền phát thông báo mới cho đoàn.',
            ]);
            return;
        }

        $stmt = $pdo->prepare(
            'SELECT ga.id, ga.group_id, tg.name AS group_name, ga.author_id,
                    u.full_name AS author_name, ga.title, ga.body,
                    ga.related_itinerary_item_id,
                    DATE_FORMAT(ga.created_at_utc, "%Y-%m-%dT%H:%i:%sZ") AS created_at
             FROM group_announcements ga
             INNER JOIN tour_groups tg ON tg.id = ga.group_id
             INNER JOIN users u ON u.id = ga.author_id
             WHERE ga.id = :id AND ga.group_id = :group_id
             LIMIT 1'
        );
        $stmt->execute([':id' => $announcementId, ':group_id' => $groupId]);
        $row = $stmt->fetch();
        if ($row) {
            wsBroadcastToGroup($pdo, $clients, $groupId, [
                'type' => 'announcement_new',
                'group_id' => $groupId,
                'announcement' => [
                    'id' => (int) $row['id'],
                    'group_id' => (int) $row['group_id'],
                    'group_name' => (string) $row['group_name'],
                    'author_id' => (int) $row['author_id'],
                    'author_name' => (string) $row['author_name'],
                    'title' => (string) $row['title'],
                    'body' => (string) $row['body'],
                    'category' => 'general',
                    'related_itinerary_id' => $row['related_itinerary_item_id'] !== null
                        ? (string) $row['related_itinerary_item_id']
                        : null,
                    'created_at' => (string) $row['created_at'],
                    'is_read' => false,
                    'read_at' => null,
                ],
            ]);
        }
    }
}

function wsBroadcastToGroup(PDO $pdo, array &$clients, int $groupId, array $payload): void
{
    foreach ($clients as $id => $client) {
        if ($client['user'] === null || empty($client['groups'][$groupId])) {
            continue;
        }
        // Kiểm tra lại quyền thành viên trước khi đẩy tin realtime
        $stillMember = AuthorizationPolicy::findActiveMembership($pdo, $groupId, (int) $client['user']['id']);
        if ($stillMember === null) {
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
        wsSendRaw($socket, wsEncodeFrame($json, 0x1));
    }
}

function wsSendRaw($socket, string $frame): void
{
    @fwrite($socket, $frame);
}

function wsCloseClient(array &$clients, int $id): void
{
    if (isset($clients[$id])) {
        @fclose($clients[$id]['socket']);
        unset($clients[$id]);
    }
}

function wsEncodeFrame(string $payload, int $opcode = 0x1): string
{
    $firstByte = 0x80 | ($opcode & 0x0F);
    $len = strlen($payload);
    if ($len <= 125) {
        return chr($firstByte) . chr($len) . $payload;
    }
    if ($len <= 65535) {
        return chr($firstByte) . chr(126) . pack('n', $len) . $payload;
    }
    return chr($firstByte) . chr(127) . pack('J', $len) . $payload;
}

function wsDecodeFrame(string &$buffer): ?array
{
    $len = strlen($buffer);
    if ($len < 2) {
        return null;
    }
    $firstByte = ord($buffer[0]);
    $secondByte = ord($buffer[1]);
    $opcode = $firstByte & 0x0F;
    $masked = ($secondByte & 0x80) !== 0;
    $payloadLen = $secondByte & 0x7F;
    $offset = 2;

    if ($payloadLen === 126) {
        if ($len < 4) {
            return null;
        }
        $payloadLen = unpack('n', substr($buffer, 2, 2))[1];
        $offset = 4;
    } elseif ($payloadLen === 127) {
        if ($len < 10) {
            return null;
        }
        $payloadLen = unpack('J', substr($buffer, 2, 8))[1];
        $offset = 10;
    }

    $maskLen = $masked ? 4 : 0;
    if ($len < $offset + $maskLen + $payloadLen) {
        return null;
    }

    $maskKey = $masked ? substr($buffer, $offset, 4) : '';
    $offset += $maskLen;
    $payload = substr($buffer, $offset, $payloadLen);
    $buffer = substr($buffer, $offset + $payloadLen);

    if ($masked) {
        $unmasked = '';
        for ($i = 0; $i < $payloadLen; $i++) {
            $unmasked .= $payload[$i] ^ $maskKey[$i % 4];
        }
        $payload = $unmasked;
    }

    return ['opcode' => $opcode, 'payload' => $payload];
}

