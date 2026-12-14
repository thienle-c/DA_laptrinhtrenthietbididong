<?php
declare(strict_types=1);
// Read-only verification for a fresh seed, before generating QA activity.
$host = getenv('CMP177_DB_HOST') ?: '127.0.0.1';
$port = getenv('CMP177_DB_PORT') ?: '3306';
$db = getenv('CMP177_DB_NAME') ?: '';
$user = getenv('CMP177_DB_USER') ?: 'root';
$pass = getenv('CMP177_DB_PASSWORD') ?: '';
if (PHP_SAPI !== 'cli' || !preg_match('/^cmp177_ws_test_[a-f0-9]{8}$/D', $db)
    || !in_array($host, ['127.0.0.1', 'localhost'], true) || !ctype_digit($port)
) {
    fwrite(STDERR, "Run via PHP CLI on a freshly seeded local cmp177_ws_test_<8 hex digits> database.\n");
    exit(1);
}
try {
    $pdo = new PDO("mysql:host=$host;port=$port;dbname=$db;charset=utf8mb4", $user, $pass, [PDO::ATTR_ERRMODE=>PDO::ERRMODE_EXCEPTION]);
    $queries = [
        '16 tables' => ["SELECT COUNT(*) FROM information_schema.TABLES WHERE TABLE_SCHEMA=DATABASE() AND TABLE_TYPE='BASE TABLE'", 16],
        '24 foreign keys' => ["SELECT COUNT(*) FROM information_schema.REFERENTIAL_CONSTRAINTS WHERE CONSTRAINT_SCHEMA=DATABASE()", 24],
        'Announcement categories and default' => [
            "SELECT COUNT(*) FROM information_schema.COLUMNS
             WHERE TABLE_SCHEMA=DATABASE() AND TABLE_NAME='group_announcements' AND COLUMN_NAME='category'
               AND COLUMN_TYPE = 'enum(''general'',''schedule_change'',''departure'',''urgent'')'
               AND COLUMN_DEFAULT = 'general' AND IS_NULLABLE = 'NO'",
            1,
        ],
        'Fresh seed does not enqueue historical announcements' => ['SELECT COUNT(*) FROM announcement_ws_outbox', 0],
        'Five fixture users' => ["SELECT COUNT(*) FROM users WHERE email LIKE 'cmp177.fixture.%@example.invalid'", 5],
        'Two demo tours' => ["SELECT COUNT(*) FROM tours WHERE title LIKE '[DEMO CMP177]% ' OR title LIKE '[DEMO CMP177]%'", 2],
        'Two groups' => ["SELECT COUNT(*) FROM tour_groups WHERE name LIKE '[DEMO]%'", 2],
        'Four active memberships' => ["SELECT COUNT(*) FROM group_members gm JOIN users u ON gm.user_id=u.id WHERE u.email LIKE 'cmp177.fixture.%@example.invalid' AND gm.status='active'", 4],
        'Booking without membership' => ["SELECT COUNT(*) FROM tour_bookings b JOIN users u ON b.user_id=u.id WHERE u.email='cmp177.fixture.bookedonly@example.invalid' AND b.status='confirmed' AND NOT EXISTS (SELECT 1 FROM group_members gm WHERE gm.user_id=u.id)", 1],
        'Group A has 3 active members' => ["SELECT COUNT(*) FROM group_members gm JOIN tour_groups g ON g.id=gm.group_id WHERE g.name='[DEMO] Đoàn Đà Lạt A' AND gm.status='active'", 3],
        'Two sample group A messages' => ["SELECT COUNT(*) FROM group_messages gm JOIN tour_groups g ON g.id=gm.group_id WHERE g.name='[DEMO] Đoàn Đà Lạt A'", 2],
        'Two group-restricted announcements' => ["SELECT COUNT(*) FROM group_announcements ga WHERE ga.title LIKE '[DEMO]%'", 2],
        'One recorded read' => ["SELECT COUNT(*) FROM announcement_reads ar JOIN group_announcements a ON a.id=ar.announcement_id WHERE a.title='[DEMO] Nhắc giờ tập trung'", 1],
        'One closed QR session' => ["SELECT COUNT(*) FROM checkin_sessions cs JOIN tour_groups g ON g.id=cs.group_id WHERE g.name='[DEMO] Đoàn Đà Lạt A' AND cs.status='closed'", 1],
        'One successful check-in' => ["SELECT COUNT(*) FROM checkin_records cr JOIN users u ON u.id=cr.user_id WHERE u.email='cmp177.fixture.member@example.invalid'", 1],
        'Only consent-enabled member has stored live location' => ["SELECT COUNT(*) FROM group_locations l JOIN location_shares s ON s.group_id=l.group_id AND s.user_id=l.user_id WHERE s.is_enabled=1", 1],
        'No location stored for disabled consent' => ["SELECT COUNT(*) FROM group_locations l JOIN location_shares s ON s.group_id=l.group_id AND s.user_id=l.user_id WHERE s.is_enabled=0", 0],
    ];
    $passed = 0;
    foreach ($queries as $name => [$sql, $expected]) {
        $count = (int)$pdo->query($sql)->fetchColumn();
        if ($count !== $expected) throw new RuntimeException("FAIL $name (expected $expected; got $count)");
        $passed++;
        echo "PASS $name ($count)\n";
    }
    echo "VERIFIED $passed DB invariants. REST, WebSocket, Flutter and Android NOT tested by this script.\n";
} catch (Throwable $e) { fwrite(STDERR, $e->getMessage()."\n"); exit(1); }
