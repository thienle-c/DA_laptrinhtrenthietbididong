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
    $options = ['options' => ['min_range' => 1]];
    $groupId = filter_var($_GET['group_id'] ?? null, FILTER_VALIDATE_INT, $options);
    $itemId = filter_var($_GET['itinerary_item_id'] ?? null, FILTER_VALIDATE_INT, $options);
    if ($groupId === false || $itemId === false) {
        Response::error(400, 'INVALID_ITINERARY', 'Mã đoàn hoặc mốc lịch trình không hợp lệ.');
    }
    $membership = AuthorizationPolicy::requireActiveMember($pdo, $groupId, $user['id']);
    $item = ItineraryRepository::items($pdo, $groupId, $itemId)[0] ?? null;
    if ($item === null) {
        Response::error(404, 'ITINERARY_NOT_FOUND', 'Không tìm thấy mốc lịch trình trong đoàn.');
    }
    Response::ok([
        'group_name' => $membership['group_name'],
        'item' => $item,
        'server_time_utc' => gmdate('Y-m-d\TH:i:s\Z'),
    ]);
} catch (Throwable $e) {
    error_log('[itineraries/detail] ' . $e->getMessage());
    Response::error(500, 'SERVER_ERROR', 'Không thể tải chi tiết lịch trình.');
}
