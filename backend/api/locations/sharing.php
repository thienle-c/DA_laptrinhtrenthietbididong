<?php
declare(strict_types=1);

/**
 * API 01 & API 02: Xem và bật/tắt trạng thái chia sẻ vị trí của chính người dùng trong đoàn.
 *
 * - GET /locations/sharing.php?group_id={group_id}
 * - PUT /locations/sharing.php?group_id={group_id}
 *     Bật: { "is_enabled": true, "expected_state_revision": <int >= 0> } (bắt buộc expected_state_revision)
 *     Tắt: { "is_enabled": false } (không bắt buộc revision, ưu tiên quyền riêng tư)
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

    if ($method === 'GET') {
        $groupCheck = LocationValidation::resolveGroupId($_GET);
        if (!$groupCheck['valid']) {
            Response::error(400, 'INVALID_REQUEST', $groupCheck['error']);
        }

        $state = LocationRepository::getSharingState($pdo, $groupCheck['value'], $user['id']);
        Response::ok($state);
    }

    if ($method === 'PUT') {
        $raw = file_get_contents('php://input');
        $body = json_decode($raw ?: '', true);
        if (!is_array($body)) {
            Response::error(400, 'INVALID_REQUEST', 'Dữ liệu gửi lên không phải JSON hợp lệ.');
        }

        $groupCheck = LocationValidation::resolveGroupId($_GET, $body);
        if (!$groupCheck['valid']) {
            Response::error(400, 'INVALID_REQUEST', $groupCheck['error']);
        }

        if (!array_key_exists('is_enabled', $body)) {
            Response::error(400, 'INVALID_REQUEST', 'Thiếu trường bắt buộc is_enabled.');
        }

        $enabled = LocationValidation::parseStrictBool($body['is_enabled']);
        if ($enabled === null) {
            Response::error(400, 'INVALID_REQUEST', 'Trường is_enabled phải là kiểu boolean (true hoặc false).');
        }

        // FIX 08.1.1: Bắt buộc expected_state_revision (số nguyên không âm) khi BẬT chia sẻ.
        // Thao tác TẮT không bắt buộc revision để ưu tiên quyền riêng tư.
        $expectedStateRevision = null;
        if ($enabled) {
            if (!array_key_exists('expected_state_revision', $body)) {
                Response::error(
                    400,
                    'INVALID_REQUEST',
                    'Thiếu trường bắt buộc expected_state_revision khi bật chia sẻ vị trí.'
                );
            }
            $rawRev = $body['expected_state_revision'];
            if (!is_int($rawRev) || $rawRev < 0) {
                Response::error(
                    400,
                    'INVALID_REQUEST',
                    'Trường expected_state_revision phải là số nguyên không âm hợp lệ.'
                );
            }
            $expectedStateRevision = $rawRev;
        } elseif (array_key_exists('expected_state_revision', $body) && $body['expected_state_revision'] !== null) {
            $rawRev = $body['expected_state_revision'];
            if (!is_int($rawRev) || $rawRev < 0) {
                Response::error(
                    400,
                    'INVALID_REQUEST',
                    'Trường expected_state_revision phải là số nguyên không âm hợp lệ.'
                );
            }
            // Tắt chia sẻ không bị từ chối vì revision cũ (ưu tiên quyền riêng tư).
        }

        // Luôn dùng $user['id'] từ phiên xác thực, bỏ qua user_id/role nếu client gửi kèm.
        $state = LocationRepository::setSharingEnabled(
            $pdo,
            $groupCheck['value'],
            $user['id'],
            $enabled,
            $gpsConfig['transaction_max_attempts'],
            $expectedStateRevision
        );

        Response::ok($state);
    }

    Response::error(405, 'METHOD_NOT_ALLOWED', 'Phương thức HTTP không được hỗ trợ.');
} catch (LocationApiException $e) {
    Response::error($e->getHttpStatus(), $e->getErrorCode(), $e->getMessage());
} catch (Throwable $e) {
    error_log('[locations/sharing] Internal error');
    Response::error(500, 'INTERNAL_SERVER_ERROR', 'Lỗi máy chủ khi xử lý trạng thái chia sẻ vị trí.');
}
