<?php
declare(strict_types=1);

/**
 * API 03: Gửi/cập nhật tọa độ GPS mới nhất của chính người dùng trong đoàn.
 *
 * - PUT /locations/me.php?group_id={group_id}
 *   Body: { "latitude": 10.8, "longitude": 106.7, "accuracy_m": 8.5, "captured_at_utc": "...", "consent_version": 1 }
 */

require_once __DIR__ . '/../../core/Database.php';
require_once __DIR__ . '/../../core/Response.php';
require_once __DIR__ . '/../../core/AuthMiddleware.php';
require_once __DIR__ . '/../../core/LocationConfig.php';
require_once __DIR__ . '/../../core/LocationValidation.php';
require_once __DIR__ . '/../../core/LocationRateLimiter.php';
require_once __DIR__ . '/../../core/LocationRepository.php';
require_once __DIR__ . '/../../core/LocationApiException.php';

$method = $_SERVER['REQUEST_METHOD'] ?? 'GET';

try {
    $appConfig = Database::loadConfig();
    $gpsConfig = LocationConfig::load($appConfig);
    $pdo = Database::connect($appConfig);
    $user = AuthMiddleware::requireUser($pdo);

    if ($method !== 'PUT') {
        Response::error(405, 'METHOD_NOT_ALLOWED', 'Phương thức HTTP không được hỗ trợ.');
    }

    $raw = file_get_contents('php://input');
    $body = json_decode($raw ?: '', true);
    if (!is_array($body)) {
        Response::error(400, 'INVALID_REQUEST', 'Dữ liệu gửi lên không phải JSON hợp lệ.');
    }

    $groupCheck = LocationValidation::resolveGroupId($_GET, $body);
    if (!$groupCheck['valid']) {
        Response::error(400, 'INVALID_REQUEST', $groupCheck['error']);
    }
    $groupId = $groupCheck['value'];

    // Áp dụng rate limit phía máy chủ trước khi ghi DB (tính cả các request lỗi để chống spam).
    $rl = LocationRateLimiter::consume(
        $gpsConfig['rate_limit_dir'],
        $user['id'],
        $groupId,
        $gpsConfig['rate_limit_per_minute']
    );
    if (!$rl['allowed']) {
        if (!headers_sent()) {
            header('Retry-After: ' . $rl['retry_after_seconds']);
        }
        Response::error(
            429,
            'RATE_LIMIT_EXCEEDED',
            'Bạn gửi cập nhật vị trí quá nhanh. Vui lòng thử lại sau ít giây.'
        );
    }

    $validation = LocationValidation::validateLocationPayload($body, $gpsConfig);
    if (!$validation['valid']) {
        $errorCode = $validation['error_code'] ?? 'INVALID_REQUEST';
        $httpStatus = $errorCode === 'INVALID_REQUEST' ? 400 : 422;
        Response::error($httpStatus, $errorCode, $validation['error'] ?? 'Dữ liệu tọa độ không hợp lệ.');
    }

    // Luôn dùng $user['id'] từ phiên xác thực, không tin user_id/role từ client.
    $result = LocationRepository::upsertMyLocation(
        $pdo,
        $groupId,
        $user['id'],
        $validation['consent_version'],
        $validation['latitude'],
        $validation['longitude'],
        $validation['accuracy_m'],
        $validation['captured_at_mysql'],
        $gpsConfig['transaction_max_attempts']
    );

    Response::ok($result, 200);
} catch (LocationApiException $e) {
    Response::error($e->getHttpStatus(), $e->getErrorCode(), $e->getMessage());
} catch (Throwable $e) {
    error_log('[locations/me] Internal error');
    Response::error(500, 'INTERNAL_SERVER_ERROR', 'Lỗi máy chủ khi cập nhật vị trí GPS.');
}
