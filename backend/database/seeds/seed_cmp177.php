<?php
declare(strict_types=1);
/**
 * CMP177: DỮ LIỆU DEMO - dùng trên DB thử nghiệm trống; KHÔNG chạy trên DB thật.
 * Ví dụ PowerShell:
 *   $env:CMP177_DB_HOST='127.0.0.1'; $env:CMP177_DB_PORT='3306'
 *   $env:CMP177_DB_NAME='cmp177_ws_test_1234abcd'; $env:CMP177_DB_USER='root'
 *   $env:CMP177_DB_PASSWORD=''; $env:CMP177_ALLOW_SEED='YES'
 *   php backend/database/seeds/seed_cmp177.php
 */
if (PHP_SAPI !== 'cli') { fwrite(STDERR, "CLI only\n"); exit(1); }
if (getenv('CMP177_ALLOW_SEED') !== 'YES') {
    fwrite(STDERR, "REFUSED: set CMP177_ALLOW_SEED=YES for a local TEST database.\n"); exit(1);
}
$dbName = getenv('CMP177_DB_NAME') ?: '';
$host = getenv('CMP177_DB_HOST') ?: '127.0.0.1';
if (!preg_match('/^cmp177_ws_test_[a-f0-9]{8}$/D', $dbName)
    || !in_array($host, ['127.0.0.1', 'localhost'], true)
) {
    fwrite(STDERR, "REFUSED: use an isolated local cmp177_ws_test_<8 hex digits> database.\n");
    exit(1);
}
$port = getenv('CMP177_DB_PORT') ?: '3306';
if (!ctype_digit($port)) { fwrite(STDERR, "Invalid port\n"); exit(1); }
$user = getenv('CMP177_DB_USER') ?: 'root';
$password = getenv('CMP177_DB_PASSWORD');
if ($password === false) $password = '';
function assertFixture(bool $valid, string $message): void {
    if (!$valid) throw new RuntimeException($message);
}
function insertRow(PDO $pdo, string $table, array $values): int {
    // Table/column names are hardcoded within this script, never user-provided.
    $columns = array_keys($values);
    $query = 'INSERT INTO `' . $table . '` (' . implode(', ', array_map(fn($x) => '`'.$x.'`', $columns)) . ') VALUES (' . implode(',', array_fill(0, count($values), '?')) . ')';
    $stmt = $pdo->prepare($query);
    $stmt->execute(array_values($values));
    return (int)$pdo->lastInsertId();
}
function nowAdd(string $modifier): string {
    return (new DateTimeImmutable('now', new DateTimeZone('UTC')))->modify($modifier)->format('Y-m-d H:i:s');
}
function makeUser(PDO $pdo, string $shortName, string $name, string $systemRole, array &$secrets): int {
    $secret = bin2hex(random_bytes(12));
    $mail = 'cmp177.fixture.' . $shortName . '@example.invalid';
    $id = insertRow($pdo, 'users', [
        'full_name' => $name,
        'email' => $mail,
        'password_hash' => password_hash($secret, PASSWORD_DEFAULT),
        'system_role' => $systemRole,
        'status' => 'active',
    ]);
    $rawToken = bin2hex(random_bytes(32));
    insertRow($pdo, 'user_tokens', [
        'user_id' => $id,
        'token_hash' => hash('sha256', $rawToken),
        'expires_at_utc' => nowAdd('+24 hours'),
    ]);
    $secrets[$shortName] = ['id' => $id, 'email' => $mail, 'password' => $secret, 'bearer_token' => $rawToken];
    return $id;
}
try {
    $pdo = new PDO(
        "mysql:host={$host};port={$port};dbname={$dbName};charset=utf8mb4",
        $user, $password,
        [PDO::ATTR_ERRMODE => PDO::ERRMODE_EXCEPTION, PDO::ATTR_DEFAULT_FETCH_MODE => PDO::FETCH_ASSOC, PDO::ATTR_EMULATE_PREPARES => false]
    );
    $pdo->exec("SET time_zone = '+00:00'");
    // Require a brand-new, empty schema; prevents mixing fixture with existing data.
    $required = [
        'users','user_tokens','tours','tour_departures','tour_bookings','tour_groups',
        'group_members','itinerary_items','group_messages','group_announcements',
        'announcement_reads','checkin_sessions','checkin_records','location_shares','group_locations',
        'announcement_ws_outbox'
    ];
    foreach ($required as $table) {
        $count = (int)$pdo->query("SELECT COUNT(*) FROM `$table`")->fetchColumn();
        assertFixture($count === 0, "REFUSED: $table is not empty ($count rows). Use a NEW test database/schema; no existing rows were changed.");
    }
    $pdo->beginTransaction();
    $secrets = [];
    $leader = makeUser($pdo, 'leader', 'Trưởng đoàn mẫu', 'user', $secrets);
    $member = makeUser($pdo, 'member', 'Thành viên mẫu', 'user', $secrets);
    $guide = makeUser($pdo, 'guide', 'Hướng dẫn viên mẫu', 'user', $secrets);
    $outsider = makeUser($pdo, 'outsider', 'Người ngoài đoàn mẫu', 'user', $secrets);
    $bookedOnly = makeUser($pdo, 'bookedonly', 'Đặt tour chưa xếp đoàn', 'user', $secrets);

    $tour1 = insertRow($pdo, 'tours', [
        'title'=>'[DEMO CMP177] Đà Lạt 3 ngày 2 đêm', 'destination'=>'Đà Lạt',
        'description'=>'Dữ liệu mô phỏng dùng để kiểm thử, không phải tour bán thật.',
        'duration_days'=>3,'price_vnd'=>2500000,'status'=>'published'
    ]);
    $tour2 = insertRow($pdo, 'tours', [
        'title'=>'[DEMO CMP177] Nha Trang 2 ngày 1 đêm', 'destination'=>'Nha Trang',
        'description'=>'Dữ liệu mô phỏng dùng để kiểm thử.',
        'duration_days'=>2,'price_vnd'=>1800000,'status'=>'published'
    ]);
    $start1 = nowAdd('+2 days');
    $start2 = nowAdd('+5 days');
    $dep1 = insertRow($pdo, 'tour_departures', [
        'tour_id'=>$tour1,'starts_at_utc'=>$start1,'ends_at_utc'=>nowAdd('+4 days'),
        'timezone_name'=>'Asia/Ho_Chi_Minh','capacity'=>20,'status'=>'scheduled'
    ]);
    $dep2 = insertRow($pdo, 'tour_departures', [
        'tour_id'=>$tour2,'starts_at_utc'=>$start2,'ends_at_utc'=>nowAdd('+7 days'),
        'timezone_name'=>'Asia/Ho_Chi_Minh','capacity'=>20,'status'=>'scheduled'
    ]);
    $bookingLeader = insertRow($pdo, 'tour_bookings', [
        'booking_code'=>'CMP177-DEMO-LEADER', 'user_id'=>$leader,'departure_id'=>$dep1,
        'guest_count'=>1,'total_price_vnd'=>2500000,'status'=>'confirmed'
    ]);
    $bookingMember = insertRow($pdo, 'tour_bookings', [
        'booking_code'=>'CMP177-DEMO-MEMBER', 'user_id'=>$member,'departure_id'=>$dep1,
        'guest_count'=>1,'total_price_vnd'=>2500000,'status'=>'confirmed'
    ]);
    $bookingOnly = insertRow($pdo, 'tour_bookings', [
        'booking_code'=>'CMP177-DEMO-ONLY', 'user_id'=>$bookedOnly,'departure_id'=>$dep1,
        'guest_count'=>1,'total_price_vnd'=>2500000,'status'=>'confirmed'
    ]);
    $bookingOutsider = insertRow($pdo, 'tour_bookings', [
        'booking_code'=>'CMP177-DEMO-OUTSIDER', 'user_id'=>$outsider,'departure_id'=>$dep2,
        'guest_count'=>1,'total_price_vnd'=>1800000,'status'=>'confirmed'
    ]);
    $group1 = insertRow($pdo, 'tour_groups', ['departure_id'=>$dep1,'name'=>'[DEMO] Đoàn Đà Lạt A','status'=>'active']);
    $group2 = insertRow($pdo, 'tour_groups', ['departure_id'=>$dep2,'name'=>'[DEMO] Đoàn Nha Trang B','status'=>'active']);
    $m1 = insertRow($pdo, 'group_members', ['group_id'=>$group1,'user_id'=>$leader,'booking_id'=>$bookingLeader,'role'=>'leader','status'=>'active','joined_at_utc'=>nowAdd('-1 day')]);
    $m2 = insertRow($pdo, 'group_members', ['group_id'=>$group1,'user_id'=>$member,'booking_id'=>$bookingMember,'role'=>'member','status'=>'active','joined_at_utc'=>nowAdd('-1 day')]);
    $m3 = insertRow($pdo, 'group_members', ['group_id'=>$group1,'user_id'=>$guide,'role'=>'guide','status'=>'active','joined_at_utc'=>nowAdd('-1 day')]);
    $m4 = insertRow($pdo, 'group_members', ['group_id'=>$group2,'user_id'=>$outsider,'booking_id'=>$bookingOutsider,'role'=>'member','status'=>'active','joined_at_utc'=>nowAdd('-1 day')]);
    // bookedOnly is deliberately NOT assigned to any group.
    $it1 = insertRow($pdo, 'itinerary_items', [
        'group_id'=>$group1,'title'=>'[DEMO] Tập trung tại điểm hẹn',
        'description'=>'Lịch demo tự sinh theo giờ chạy seed.','location_name'=>'Quảng trường Lâm Viên',
        'latitude'=>11.9404,'longitude'=>108.4583,'starts_at_utc'=>nowAdd('+47 hours'),
        'ends_at_utc'=>nowAdd('+47 hours +30 minutes'), 'sort_order'=>1,'status'=>'scheduled'
    ]);
    $it2 = insertRow($pdo, 'itinerary_items', [
        'group_id'=>$group1,'title'=>'[DEMO] Khởi hành tham quan','location_name'=>'Đà Lạt',
        'starts_at_utc'=>$start1,'ends_at_utc'=>nowAdd('+2 days +2 hours'), 'sort_order'=>2,'status'=>'scheduled'
    ]);
    $it3 = insertRow($pdo, 'itinerary_items', [
        'group_id'=>$group2,'title'=>'[DEMO] Tập trung đoàn Nha Trang',
        'starts_at_utc'=>nowAdd('+5 days -1 hour'),'sort_order'=>1,'status'=>'scheduled'
    ]);
    insertRow($pdo, 'group_messages', [
        'group_id'=>$group1,'sender_id'=>$leader,'client_msg_id'=>'demo-welcome-leader',
        'body'=>'[DEMO] Chào mừng mọi người đến với đoàn Đà Lạt.'
    ]);
    insertRow($pdo, 'group_messages', [
        'group_id'=>$group1,'sender_id'=>$member,'client_msg_id'=>'demo-reply-member',
        'body'=>'[DEMO] Mình đã nhận lịch trình rồi ạ.'
    ]);
    insertRow($pdo, 'group_messages', [
        'group_id'=>$group2,'sender_id'=>$outsider,'client_msg_id'=>'demo-group2',
        'body'=>'[DEMO] Tin chỉ thuộc đoàn Nha Trang.'
    ]);
    $notice1 = insertRow($pdo, 'group_announcements', [
        'group_id'=>$group1,'author_id'=>$leader,'title'=>'[DEMO] Nhắc giờ tập trung',
        'body'=>'Đây là thông báo thử nghiệm. Hãy đối chiếu giờ tập trung với lịch trên máy chủ.',
        'related_itinerary_item_id'=>$it1
    ]);
    insertRow($pdo, 'group_announcements', [
        'group_id'=>$group2,'author_id'=>$outsider,'title'=>'[DEMO] Thông báo đoàn B',
        'body'=>'Chỉ thành viên của đoàn B được xem.'
    ]);
    insertRow($pdo, 'announcement_reads', ['announcement_id'=>$notice1,'user_id'=>$leader]);
    // No live QR token is published by the fixture. Closed demo session only.
    $checkin = insertRow($pdo, 'checkin_sessions', [
        'group_id'=>$group1,'itinerary_item_id'=>$it1,'created_by'=>$leader,
        'qr_token_hash'=>hash('sha256', random_bytes(32)),
        'center_latitude'=>11.9404,'center_longitude'=>108.4583,
        'allowed_radius_m'=>100,'starts_at_utc'=>nowAdd('-2 days'),
        'expires_at_utc'=>nowAdd('-1 day'),'status'=>'closed'
    ]);
    insertRow($pdo, 'checkin_records', [
        'session_id'=>$checkin,'user_id'=>$member,'latitude'=>11.9404,
        'longitude'=>108.4583,'accuracy_m'=>8,'measured_at_utc'=>nowAdd('-2 days'),
        'distance_m'=>0,'checked_at_utc'=>nowAdd('-2 days')
    ]);
    insertRow($pdo, 'location_shares', ['group_id'=>$group1,'user_id'=>$leader,'is_enabled'=>1,'consent_version'=>1]);
    insertRow($pdo, 'location_shares', ['group_id'=>$group1,'user_id'=>$member,'is_enabled'=>0]);
    insertRow($pdo, 'location_shares', ['group_id'=>$group2,'user_id'=>$outsider,'is_enabled'=>0]);
    insertRow($pdo, 'group_locations', [
        'group_id'=>$group1,'user_id'=>$leader,'consent_version'=>1,'latitude'=>11.9404,'longitude'=>108.4583,
        'accuracy_m'=>12,'captured_at_utc'=>nowAdd('-1 minute')
    ]);

    $pdo->commit();
    $directory = sys_get_temp_dir() . DIRECTORY_SEPARATOR . 'cmp177_test_tokens';
    if (!is_dir($directory) && !mkdir($directory, 0700, true) && !is_dir($directory)) {
        throw new RuntimeException('Could not create private temporary token directory. DB seed already committed.');
    }
    $file = $directory . DIRECTORY_SEPARATOR . 'credentials_' . bin2hex(random_bytes(6)) . '.json';
    $json = json_encode(['database'=>$dbName, 'group_ids'=>['da_lat'=>$group1,'nha_trang'=>$group2], 'itinerary_item_ids'=>[$it1,$it2,$it3], 'users'=>$secrets], JSON_PRETTY_PRINT | JSON_UNESCAPED_UNICODE | JSON_THROW_ON_ERROR);
    if (file_put_contents($file, $json, LOCK_EX) === false) throw new RuntimeException('Could not save credentials; seed committed.');
    @chmod($file, 0600);
    echo "SEED SUCCESS. Database: $dbName\n";
    echo "Group IDs: Da Lat=$group1; Nha Trang=$group2\n";
    echo "Private credentials (DO NOT COMMIT): $file\n";
    echo "Users: leader, member, guide, outsider, bookedonly. Tokens expire in 24 hours.\n";
    echo "NOTE: GPS coordinates and attendance data are SIMULATED; QR session is CLOSED.\n";
} catch (Throwable $error) {
    if (isset($pdo) && $pdo->inTransaction()) $pdo->rollBack();
    fwrite(STDERR, "SEED FAILED: " . $error->getMessage() . "\n");
    exit(1);
}
