<?php
/**
 * Tệp cấu hình mẫu cho backend phân hệ Thiên (CMP177).
 * Sao chép thành `backend/config/config.php` (đã có trong .gitignore)
 * hoặc thiết lập qua biến môi trường khi chạy thực tế.
 */

$dbPass = getenv('CMP177_DB_PASS');
if ($dbPass === false) {
    $dbPass = getenv('CMP177_DB_PASSWORD');
}

return [
    'db' => [
        'host' => getenv('CMP177_DB_HOST') ?: '127.0.0.1',
        'port' => (int) (getenv('CMP177_DB_PORT') ?: 3306),
        'name' => getenv('CMP177_DB_NAME') ?: 'cmp177_tour_manager',
        'user' => getenv('CMP177_DB_USER') ?: 'YOUR_DB_USER',
        'pass' => $dbPass !== false ? $dbPass : 'YOUR_DB_PASSWORD',
        'charset' => 'utf8mb4',
    ],
    'ws' => [
        'host' => getenv('CMP177_WS_HOST') ?: '0.0.0.0',
        'port' => (int) (getenv('CMP177_WS_PORT') ?: 8081),
    ],
    'app' => [
        // Chỉ định thời gian chờ xác thực khung đầu tiên trên WebSocket (giây)
        'ws_auth_timeout_seconds' => 5,
    ],
];

