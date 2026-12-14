<?php
declare(strict_types=1);

require_once __DIR__ . '/../../core/Database.php';
require_once __DIR__ . '/../../core/Response.php';
require_once __DIR__ . '/../../core/AuthMiddleware.php';
require_once __DIR__ . '/../../core/AuthorizationPolicy.php';

if (($_SERVER['REQUEST_METHOD'] ?? 'GET') !== 'POST') {
    Response::error(405, 'METHOD_NOT_ALLOWED', 'Chỉ hỗ trợ phương thức POST.');
}

try {
    $pdo = Database::connect();
    $user = AuthMiddleware::requireUser($pdo);

    $raw = file_get_contents('php://input');
    $body = json_decode($raw ?: '', true);
    if (!is_array($body)) {
        Response::error(400, 'INVALID_JSON', 'Dữ liệu gửi lên không phải JSON hợp lệ.');
    }

    $announcementId = isset($body['announcement_id']) ? (int) $body['announcement_id'] : 0;
    if ($announcementId <= 0) {
        Response::error(400, 'INVALID_ANNOUNCEMENT', 'Thiếu hoặc sai mã thông báo announcement_id.');
    }

    $stmt = $pdo->prepare('SELECT id, group_id FROM group_announcements WHERE id = :id LIMIT 1');
    $stmt->execute([':id' => $announcementId]);
    $announcement = $stmt->fetch();
    if (!$announcement) {
        Response::error(404, 'ANNOUNCEMENT_NOT_FOUND', 'Không tìm thấy thông báo.');
    }

    $groupId = (int) $announcement['group_id'];
    AuthorizationPolicy::requireActiveMember($pdo, $groupId, $user['id']);

    $upsertSql = 'INSERT INTO announcement_reads (announcement_id, user_id, read_at_utc)
                  VALUES (:announcement_id, :user_id, UTC_TIMESTAMP())
                  ON DUPLICATE KEY UPDATE read_at_utc = COALESCE(read_at_utc, UTC_TIMESTAMP())';
    $upsertStmt = $pdo->prepare($upsertSql);
    $upsertStmt->execute([
        ':announcement_id' => $announcementId,
        ':user_id' => $user['id'],
    ]);

    $readStmt = $pdo->prepare(
        'SELECT DATE_FORMAT(read_at_utc, \'%Y-%m-%dT%H:%i:%sZ\') AS read_at
         FROM announcement_reads
         WHERE announcement_id = :announcement_id AND user_id = :user_id
         LIMIT 1'
    );
    $readStmt->execute([
        ':announcement_id' => $announcementId,
        ':user_id' => $user['id'],
    ]);
    $readRow = $readStmt->fetch();

    Response::ok([
        'announcement_id' => $announcementId,
        'user_id' => $user['id'],
        'is_read' => true,
        'read_at' => $readRow ? (string) $readRow['read_at'] : null,
    ]);
} catch (Throwable $e) {
    error_log('[announcements/read] ' . $e->getMessage());
    Response::error(500, 'SERVER_ERROR', 'Lỗi máy chủ khi cập nhật trạng thái đọc.');
}

