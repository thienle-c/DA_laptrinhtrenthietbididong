<?php
declare(strict_types=1);

require_once __DIR__ . '/../../core/Database.php';
require_once __DIR__ . '/../../core/Response.php';
require_once __DIR__ . '/../../core/AuthMiddleware.php';

if (($_SERVER['REQUEST_METHOD'] ?? 'GET') !== 'GET') {
    Response::error(405, 'METHOD_NOT_ALLOWED', 'Chỉ hỗ trợ phương thức GET.');
}

try {
    $pdo = Database::connect();
    $user = AuthMiddleware::requireUser($pdo);

    $groupsSql = "SELECT gm.group_id, tg.name AS group_name, gm.role AS member_role,
                         gm.status AS member_status, tg.status AS group_status
                  FROM group_members gm
                  INNER JOIN tour_groups tg ON tg.id = gm.group_id
                  WHERE gm.user_id = :user_id
                    AND gm.status = 'active'
                  ORDER BY gm.group_id ASC";
    $groupsStmt = $pdo->prepare($groupsSql);
    $groupsStmt->execute([':user_id' => $user['id']]);
    $groupRows = $groupsStmt->fetchAll();

    $groups = array_map(static function (array $row): array {
        return [
            'group_id' => (int) $row['group_id'],
            'group_name' => (string) $row['group_name'],
            'member_role' => (string) $row['member_role'],
            'is_active_member' => ((string) $row['member_status']) === 'active',
        ];
    }, $groupRows);

    $itinerarySql = "SELECT ii.id, ii.group_id, tg.name AS group_name, ii.title,
                            ii.location_name, ii.status,
                            DATE_FORMAT(ii.starts_at_utc, '%Y-%m-%dT%H:%i:%sZ') AS starts_at_utc
                     FROM itinerary_items ii
                     INNER JOIN group_members gm
                         ON gm.group_id = ii.group_id
                        AND gm.user_id = :user_id
                        AND gm.status = 'active'
                     INNER JOIN tour_groups tg ON tg.id = ii.group_id
                     ORDER BY ii.starts_at_utc ASC, ii.id ASC";
    $itStmt = $pdo->prepare($itinerarySql);
    $itStmt->execute([':user_id' => $user['id']]);
    $itineraryItems = array_map(static function (array $row): array {
        return [
            'itinerary_item_id' => (string) $row['id'],
            'group_id' => (int) $row['group_id'],
            'group_name' => (string) $row['group_name'],
            'title' => (string) $row['title'],
            'meeting_point' => $row['location_name'] !== null ? (string) $row['location_name'] : null,
            'starts_at_utc' => (string) $row['starts_at_utc'],
            'is_cancelled' => ((string) $row['status']) === 'cancelled',
        ];
    }, $itStmt->fetchAll());

    Response::ok([
        'server_time_utc' => gmdate('Y-m-d\TH:i:s\Z'),
        'user' => $user,
        'groups' => $groups,
        'itinerary_items' => $itineraryItems,
    ]);
} catch (Throwable $e) {
    error_log('[thien/session_context] ' . $e->getMessage());
    Response::error(500, 'SERVER_ERROR', 'Lỗi máy chủ khi đọc ngữ cảnh phiên.');
}

