<?php
declare(strict_types=1);

if (PHP_SAPI !== 'cli') {
    exit;
}
require_once __DIR__ . '/../../core/Database.php';

$config = Database::loadConfig();
$target = $config['db'];
if (!in_array($target['host'], ['127.0.0.1', 'localhost'], true)
    || !preg_match('/^cmp177_tam_test_[0-9a-f]{8}$/D', $target['name'])
    || getenv('CMP177_DB_NAME') !== $target['name']) {
    throw new RuntimeException('Chỉ dùng database QA cục bộ trống cmp177_tam_test_<8 ký tự hex>.');
}
$db = Database::connect($config);
if ($db->query('SELECT DATABASE()')->fetchColumn() !== $target['name']
    || $db->query('SHOW TABLES')->fetch() !== false) {
    throw new RuntimeException('Database kiểm thử phải trống.');
}

// Extract only the five tables owned by Tâm, never execute the shared CREATE DATABASE or USE.
$schema = file_get_contents(__DIR__ . '/../../database/schema/00_cmp177_full_schema.sql');
foreach (['users', 'user_tokens', 'tours', 'tour_departures', 'tour_bookings'] as $table) {
    if (!preg_match("/^CREATE TABLE $table \\(.*?^\\) ENGINE=InnoDB[^;]+;/ms", $schema, $match)) {
        throw new RuntimeException("Không đọc được bảng $table.");
    }
    $db->exec($match[0]);
}

$db->exec("INSERT INTO tours (id, title, description, destination, duration_days, price_vnd, status) VALUES
    (1, 'Đà Lạt mùa thông reo', 'Dạo hồ Xuân Hương, ngắm bình minh trên đồi chè và thăm vườn hoa.', 'Đà Lạt', 3, 2490000, 'published'),
    (2, 'Khám phá vịnh Nha Trang', 'Đi thuyền thăm đảo và thưởng thức hải sản bên bờ vịnh.', 'Nha Trang', 2, 1750000, 'published'),
    (3, 'Tour chưa công bố', NULL, 'Huế', 2, 1900000, 'draft'),
    (4, 'Hội An về đêm', 'Tham quan phố cổ và đi thuyền trên sông Hoài.', 'Hội An', 1, 650000, 'published')");
$db->exec("INSERT INTO tour_departures (id, tour_id, starts_at_utc, capacity, status) VALUES
    (1, 1, UTC_DATE() + INTERVAL 7 DAY, 2, 'scheduled'),
    (2, 1, UTC_DATE() + INTERVAL 15 DAY, 18, 'changed'),
    (3, 2, UTC_DATE() + INTERVAL 10 DAY, NULL, 'scheduled'),
    (4, 3, UTC_DATE() + INTERVAL 12 DAY, 5, 'scheduled'),
    (5, 1, UTC_DATE() - INTERVAL 1 DAY, 10, 'scheduled'),
    (6, 2, UTC_DATE() + INTERVAL 11 DAY, 10, 'cancelled'),
    (7, 4, UTC_DATE() + INTERVAL 20 DAY, 14, 'scheduled')");
echo "Đã tạo dữ liệu mẫu trong {$target['name']}.\n";
