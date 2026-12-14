<?php
declare(strict_types=1);

require_once __DIR__ . '/../../core/Database.php';
require_once __DIR__ . '/../../core/Response.php';
require_once __DIR__ . '/../../core/AuthMiddleware.php';
require_once __DIR__ . '/../../core/AuthorizationPolicy.php';
require_once __DIR__ . '/../../core/Validation.php';
require_once __DIR__ . '/../../core/ChatRepository.php';

$method = $_SERVER['REQUEST_METHOD'] ?? 'GET';

try {
    $pdo = Database::connect();
    $user = AuthMiddleware::requireUser($pdo);

    if ($method === 'GET') {
        $groupId = isset($_GET['group_id']) ? (int) $_GET['group_id'] : 0;
        if ($groupId <= 0) {
            Response::error(400, 'INVALID_GROUP', 'Thiếu hoặc sai mã đoàn group_id.');
        }

        $membership = AuthorizationPolicy::requireActiveMember($pdo, $groupId, $user['id']);
        if (array_key_exists('message_id', $_GET)) {
            $messageId = filter_var($_GET['message_id'], FILTER_VALIDATE_INT, ['options' => ['min_range' => 1]]);
            if ($messageId === false) {
                Response::error(400, 'INVALID_MESSAGE', 'Mã tin nhắn không hợp lệ.');
            }
            $message = ChatRepository::findById($pdo, $messageId);
            if ($message === null || $message['group_id'] !== $groupId) {
                Response::error(404, 'MESSAGE_NOT_FOUND', 'Không tìm thấy tin nhắn trong đoàn.');
            }
            Response::ok(['message' => $message]);
        }
        $beforeId = isset($_GET['before_id']) && $_GET['before_id'] !== '' ? (int) $_GET['before_id'] : null;
        $afterId = isset($_GET['after_id']) && $_GET['after_id'] !== '' ? (int) $_GET['after_id'] : null;
        $limit = isset($_GET['limit']) ? (int) $_GET['limit'] : 30;

        $result = ChatRepository::listMessages($pdo, $groupId, $beforeId, $afterId, $limit);
        Response::ok([
            'group_id' => $groupId,
            'group_name' => $membership['group_name'],
            'items' => $result['items'],
            'has_more' => $result['has_more'],
        ]);
    }

    if ($method === 'POST') {
        $raw = file_get_contents('php://input');
        $body = json_decode($raw ?: '', true);
        if (!is_array($body)) {
            Response::error(400, 'INVALID_JSON', 'Dữ liệu gửi lên không phải JSON hợp lệ.');
        }

        $groupId = isset($body['group_id']) ? (int) $body['group_id'] : 0;
        if ($groupId <= 0) {
            Response::error(400, 'INVALID_GROUP', 'Thiếu hoặc sai mã đoàn group_id.');
        }

        // Kiểm tra quyền thành viên trên đúng group_id; lấy sender_id từ phiên xác thực
        AuthorizationPolicy::requireActiveMember($pdo, $groupId, $user['id']);

        $clientIdCheck = Validation::validateClientMsgId($body['client_msg_id'] ?? null);
        if (!$clientIdCheck['valid']) {
            Response::error(422, 'VALIDATION_ERROR', $clientIdCheck['error']);
        }

        $contentCheck = Validation::validateChatContent($body['content'] ?? null);
        if (!$contentCheck['valid']) {
            Response::error(422, 'VALIDATION_ERROR', $contentCheck['error']);
        }

        $saved = ChatRepository::saveMessage(
            $pdo,
            $groupId,
            $user['id'],
            $clientIdCheck['value'],
            $contentCheck['value']
        );

        Response::ok([
            'message' => $saved['message'],
            'deduplicated' => $saved['deduplicated'],
        ], $saved['deduplicated'] ? 200 : 201);
    }

    Response::error(405, 'METHOD_NOT_ALLOWED', 'Phương thức HTTP không được hỗ trợ.');
} catch (Throwable $e) {
    error_log('[chat/messages] ' . $e->getMessage());
    Response::error(500, 'SERVER_ERROR', 'Lỗi máy chủ khi xử lý tin nhắn đoàn.');
}

