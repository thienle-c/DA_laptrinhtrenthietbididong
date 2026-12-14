<?php
declare(strict_types=1);

require_once __DIR__ . '/../../core/Database.php';
require_once __DIR__ . '/../../core/Response.php';
require_once __DIR__ . '/../../core/AuthMiddleware.php';
require_once __DIR__ . '/../../core/AuthorizationPolicy.php';
require_once __DIR__ . '/../../core/ItineraryRepository.php';

if (($_SERVER['REQUEST_METHOD'] ?? 'GET') !== 'GET') {
    Response::error(405, 'METHOD_NOT_ALLOWED', 'Chỉ hỗ trợ phương thức GET.');
}

try {
    $pdo = Database::connect();
    $user = AuthMiddleware::requireUser($pdo);
    $serverTime = gmdate('Y-m-d\TH:i:s\Z');
    if (!array_key_exists('group_id', $_GET)) {
        Response::ok([
            'groups' => ItineraryRepository::activeGroups($pdo, $user['id']),
            'server_time_utc' => $serverTime,
        ]);
    }
    $groupId = filter_var($_GET['group_id'], FILTER_VALIDATE_INT, ['options' => ['min_range' => 1]]);
    if ($groupId === false) {
        Response::error(400, 'INVALID_GROUP', 'Mã đoàn không hợp lệ.');
    }
    $membership = AuthorizationPolicy::requireActiveMember($pdo, $groupId, $user['id']);
    Response::ok([
        'group_id' => $groupId,
        'group_name' => $membership['group_name'],
        'items' => ItineraryRepository::items($pdo, $groupId),
        'server_time_utc' => $serverTime,
    ]);
} catch (Throwable $e) {
    error_log('[itineraries/index] ' . $e->getMessage());
    Response::error(500, 'SERVER_ERROR', 'Không thể tải lịch trình.');
}
