<?php
declare(strict_types=1);

/**
 * API 04: Lấy danh sách vị trí trực tiếp hợp lệ của trưởng đoàn và thành viên đang chia sẻ trong đoàn.
 *
 * - GET /locations/index.php?group_id={group_id}
 */

require_once __DIR__ . '/../../core/Database.php';
require_once __DIR__ . '/../../core/Response.php';
require_once __DIR__ . '/../../core/AuthMiddleware.php';
require_once __DIR__ . '/../../core/LocationConfig.php';
require_once __DIR__ . '/../../core/LocationValidation.php';
require_once __DIR__ . '/../../core/LocationRepository.php';
require_once __DIR__ . '/../../core/LocationApiException.php';

$method = $_SERVER['REQUEST_METHOD'] ?? 'GET';

try {
    $appConfig = Database::loadConfig();
    $gpsConfig = LocationConfig::load($appConfig);
    $pdo = Database::connect($appConfig);
    $user = AuthMiddleware::requireUser($pdo);

    if ($method !== 'GET') {
        Response::error(405, 'METHOD_NOT_ALLOWED', 'Phương thức HTTP không được hỗ trợ.');
    }

    $groupCheck = LocationValidation::resolveGroupId($_GET);
    if (!$groupCheck['valid']) {
        Response::error(400, 'INVALID_REQUEST', $groupCheck['error']);
    }

    $result = LocationRepository::listGroupLocations(
        $pdo,
        $groupCheck['value'],
        $user['id'],
        $gpsConfig['ttl_seconds'],
        $gpsConfig['max_future_skew_seconds']
    );

    Response::ok($result);
} catch (LocationApiException $e) {
    Response::error($e->getHttpStatus(), $e->getErrorCode(), $e->getMessage());
} catch (Throwable $e) {
    error_log('[locations/index] Internal error');
    Response::error(500, 'INTERNAL_SERVER_ERROR', 'Lỗi máy chủ khi tải danh sách vị trí đoàn.');
}
