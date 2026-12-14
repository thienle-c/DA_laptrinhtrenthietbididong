<?php
declare(strict_types=1);

require_once __DIR__ . '/../../core/Database.php';
require_once __DIR__ . '/../../core/Response.php';
require_once __DIR__ . '/../../core/AuthMiddleware.php';
require_once __DIR__ . '/../../core/AuthorizationPolicy.php';
require_once __DIR__ . '/../../core/Validation.php';

$method = $_SERVER['REQUEST_METHOD'] ?? 'GET';

try {
    $pdo = Database::connect();
    $user = AuthMiddleware::requireUser($pdo);

    if ($method === 'GET') {
        $groupId = isset($_GET['group_id']) && $_GET['group_id'] !== '' ? (int) $_GET['group_id'] : null;
        $limit = max(1, min(100, isset($_GET['limit']) ? (int) $_GET['limit'] : 30));
        $offset = max(0, isset($_GET['offset']) ? (int) $_GET['offset'] : 0);
        $announcementId = null;
        if (array_key_exists('announcement_id', $_GET)) {
            $announcementId = filter_var($_GET['announcement_id'], FILTER_VALIDATE_INT, [
                'options' => ['min_range' => 1],
            ]);
            if ($announcementId === false || $groupId === null) {
                Response::error(400, 'INVALID_ANNOUNCEMENT', 'Cần mã thông báo và mã đoàn hợp lệ.');
            }
            $offset = 0;
        }

        $canPost = false;
        if ($groupId !== null) {
            if ($groupId <= 0) {
                Response::error(400, 'INVALID_GROUP', 'Mã đoàn group_id không hợp lệ.');
            }
            $membership = AuthorizationPolicy::requireActiveMember($pdo, $groupId, $user['id']);
            $canPost = AuthorizationPolicy::canPostAnnouncement($membership);
        } else {
            $roleCheckSql = "SELECT role FROM group_members
                             WHERE user_id = :user_id AND status = 'active'";
            $roleStmt = $pdo->prepare($roleCheckSql);
            $roleStmt->execute([':user_id' => $user['id']]);
            foreach ($roleStmt->fetchAll() as $r) {
                if (in_array((string) $r['role'], AuthorizationPolicy::ANNOUNCEMENT_POST_ROLES, true)) {
                    $canPost = true;
                    break;
                }
            }
        }

        $groupFilter = $groupId !== null ? 'AND ga.group_id = :group_id' : '';
        $idFilter = $announcementId !== null ? 'AND ga.id = :announcement_id' : '';
        $sql = "SELECT ga.id, ga.group_id, tg.name AS group_name, ga.author_id,
                       u.full_name AS author_name, ga.title, ga.body, ga.category,
                       ga.related_itinerary_item_id,
                       DATE_FORMAT(ga.created_at_utc, '%Y-%m-%dT%H:%i:%sZ') AS created_at,
                       IF(ar.read_at_utc IS NULL, 0, 1) AS is_read,
                       DATE_FORMAT(ar.read_at_utc, '%Y-%m-%dT%H:%i:%sZ') AS read_at
                FROM group_announcements ga
                INNER JOIN group_members gm
                    ON gm.group_id = ga.group_id
                   AND gm.user_id = :member_user_id
                   AND gm.status = 'active'
                INNER JOIN tour_groups tg ON tg.id = ga.group_id
                INNER JOIN users u ON u.id = ga.author_id
                LEFT JOIN announcement_reads ar
                    ON ar.announcement_id = ga.id
                   AND ar.user_id = :read_user_id
                WHERE 1=1 {$groupFilter} {$idFilter}
                ORDER BY ga.created_at_utc DESC, ga.id DESC
                LIMIT :lim OFFSET :off";

        $stmt = $pdo->prepare($sql);
        $stmt->bindValue(':member_user_id', $user['id'], PDO::PARAM_INT);
        $stmt->bindValue(':read_user_id', $user['id'], PDO::PARAM_INT);
        if ($groupId !== null) {
            $stmt->bindValue(':group_id', $groupId, PDO::PARAM_INT);
        }
        if ($announcementId !== null) {
            $stmt->bindValue(':announcement_id', $announcementId, PDO::PARAM_INT);
        }
        $stmt->bindValue(':lim', $limit, PDO::PARAM_INT);
        $stmt->bindValue(':off', $offset, PDO::PARAM_INT);
        $stmt->execute();

        $items = array_map(static function (array $row): array {
            return [
                'id' => (int) $row['id'],
                'group_id' => (int) $row['group_id'],
                'group_name' => (string) $row['group_name'],
                'author_id' => (int) $row['author_id'],
                'author_name' => (string) $row['author_name'],
                'title' => (string) $row['title'],
                'body' => (string) $row['body'],
                'category' => (string) $row['category'],
                'related_itinerary_id' => $row['related_itinerary_item_id'] !== null
                    ? (string) $row['related_itinerary_item_id']
                    : null,
                'created_at' => (string) $row['created_at'],
                'is_read' => ((int) $row['is_read']) === 1,
                'read_at' => $row['read_at'] !== null ? (string) $row['read_at'] : null,
            ];
        }, $stmt->fetchAll());

        if ($announcementId !== null && $items === []) {
            Response::error(404, 'ANNOUNCEMENT_NOT_FOUND', 'Không tìm thấy thông báo trong đoàn.');
        }
        Response::ok([
            'items' => $items,
            'can_post' => $canPost,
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

        $membership = AuthorizationPolicy::requireActiveMember($pdo, $groupId, $user['id']);
        if (!AuthorizationPolicy::canPostAnnouncement($membership)) {
            Response::error(
                403,
                'FORBIDDEN_POST_ANNOUNCEMENT',
                'Chỉ trưởng đoàn hoặc hướng dẫn viên của đoàn mới có quyền đăng thông báo.'
            );
        }

        $validated = Validation::validateAnnouncementInput($body);
        if (!$validated['valid']) {
            Response::error(422, 'VALIDATION_ERROR', $validated['error']);
        }

        $rawItineraryId = $body['related_itinerary_item_id'] ?? ($body['related_itinerary_id'] ?? null);
        $relatedItineraryItemId = null;
        if ($rawItineraryId !== null) {
            if (!is_int($rawItineraryId) && !is_string($rawItineraryId)) {
                Response::error(422, 'INVALID_ITINERARY', 'Mã lịch trình không hợp lệ.');
            }
            $digits = trim((string) $rawItineraryId);
            $normalizedId = ltrim($digits, '0');
            $relatedItineraryItemId = filter_var($normalizedId, FILTER_VALIDATE_INT, [
                'options' => ['min_range' => 1],
            ]);
            if (!ctype_digit($digits) || $relatedItineraryItemId === false) {
                Response::error(422, 'INVALID_ITINERARY', 'Mã lịch trình không hợp lệ.');
            }
        }

        $insertSql = 'INSERT INTO group_announcements
                      (group_id, author_id, title, body, category, related_itinerary_item_id, created_at_utc)
                      VALUES (:group_id, :author_id, :title, :body, :category, :related_itinerary_item_id, UTC_TIMESTAMP())';
        $pdo->beginTransaction();
        if ($relatedItineraryItemId !== null) {
            $itinerary = $pdo->prepare(
                'SELECT id FROM itinerary_items WHERE id = ? AND group_id = ? LOCK IN SHARE MODE'
            );
            $itinerary->execute([$relatedItineraryItemId, $groupId]);
            if ($itinerary->fetchColumn() === false) {
                $pdo->rollBack();
                Response::error(422, 'INVALID_ITINERARY', 'Lịch trình không thuộc đoàn này.');
            }
        }
        $stmt = $pdo->prepare($insertSql);
        $stmt->execute([
            ':group_id' => $groupId,
            ':author_id' => $user['id'],
            ':title' => $validated['title'],
            ':body' => $validated['body'],
            ':category' => $validated['category'],
            ':related_itinerary_item_id' => $relatedItineraryItemId,
        ]);

        $newId = (int) $pdo->lastInsertId();
        $enqueue = $pdo->prepare('INSERT INTO announcement_ws_outbox (announcement_id) VALUES (?)');
        $enqueue->execute([$newId]);
        $fetchSql = 'SELECT ga.id, ga.group_id, tg.name AS group_name, ga.author_id,
                            u.full_name AS author_name, ga.title, ga.body, ga.category,
                            ga.related_itinerary_item_id,
                            DATE_FORMAT(ga.created_at_utc, \'%Y-%m-%dT%H:%i:%sZ\') AS created_at
                     FROM group_announcements ga
                     INNER JOIN tour_groups tg ON tg.id = ga.group_id
                     INNER JOIN users u ON u.id = ga.author_id
                     WHERE ga.id = :id
                     LIMIT 1';
        $fetchStmt = $pdo->prepare($fetchSql);
        $fetchStmt->execute([':id' => $newId]);
        $row = $fetchStmt->fetch();
        $pdo->commit();

        Response::ok([
            'announcement' => [
                'id' => (int) $row['id'],
                'group_id' => (int) $row['group_id'],
                'group_name' => (string) $row['group_name'],
                'author_id' => (int) $row['author_id'],
                'author_name' => (string) $row['author_name'],
                'title' => (string) $row['title'],
                'body' => (string) $row['body'],
                'category' => (string) $row['category'],
                'related_itinerary_id' => $row['related_itinerary_item_id'] !== null
                    ? (string) $row['related_itinerary_item_id']
                    : null,
                'created_at' => (string) $row['created_at'],
                'is_read' => false,
                'read_at' => null,
            ],
        ], 201);
    }

    Response::error(405, 'METHOD_NOT_ALLOWED', 'Phương thức HTTP không được hỗ trợ.');
} catch (Throwable $e) {
    if (isset($pdo) && $pdo->inTransaction()) {
        $pdo->rollBack();
    }
    error_log('[announcements/index] ' . $e->getMessage());
    Response::error(500, 'SERVER_ERROR', 'Lỗi máy chủ khi xử lý thông báo đoàn.');
}

