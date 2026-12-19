<?php
declare(strict_types=1);
require __DIR__ . '/fixture.php';

// Run the real endpoints in a child process that inherits this isolated configuration.
$socket = stream_socket_server('tcp://127.0.0.1:0');
$address = stream_socket_get_name($socket, false);
fclose($socket);
$args = [PHP_BINARY];
if (php_ini_loaded_file()) {
    array_push($args, '-c', php_ini_loaded_file());
} elseif (PHP_OS_FAMILY === 'Windows') {
    array_push($args, '-n', '-d', 'extension_dir=' . ini_get('extension_dir'), '-d', 'extension=pdo_mysql');
}
array_push($args, '-S', $address, '-t', realpath(__DIR__ . '/../../api'));
$server = proc_open($args, [0 => STDIN, 1 => STDOUT, 2 => STDERR], $pipes);
if (!is_resource($server)) {
    throw new RuntimeException('Không thể chạy PHP.');
}
$passed = 0;
function check(bool $ok, string $label): void
{
    global $passed;
    if (!$ok) {
        throw new RuntimeException("FAIL: $label");
    }
    ++$passed;
}

function api(string $route, string $method, int $expected, ?string $token = null, array $data = []): array
{
    global $address;
    $headers = "Content-Type: application/json\r\nConnection: close\r\n";
    if ($token) {
        $headers .= "Authorization: Bearer $token\r\n";
    }
    $context = stream_context_create(['http' => [
        'method' => $method, 'header' => $headers, 'ignore_errors' => true, 'timeout' => 5,
        'content' => $method === 'GET' ? '' : json_encode((object) $data),
    ]]);
    $raw = file_get_contents("http://$address/tam/$route", false, $context);
    $body = json_decode($raw, true, 32, JSON_THROW_ON_ERROR);
    $status = (int) explode(' ', $http_response_header[0])[1];
    check($status === $expected && $body['ok'] === ($expected < 400), "$method $route: $status, expected $expected");
    return $body['data'] ?? $body['error'];
}

try {
    for ($attempt = 0; $attempt < 50; $attempt++) {
        $client = @stream_socket_client("tcp://$address", $errno, $error, 0.1);
        if ($client) {
            fclose($client);
            break;
        }
        usleep(50000);
    }
    $password = bin2hex(random_bytes(12));
    $user = ['full_name' => 'Nguyễn Tâm', 'email' => 'Tam@example.test', 'password' => $password, 'system_role' => 'admin'];
    api('register.php', 'POST', 422, null, ['password' => 'x'] + $user);
    api('register.php', 'POST', 422, null, ['email' => 'bad'] + $user);
    $session = api('register.php', 'POST', 201, null, $user);
    $a = $session['access_token'];
    check($session['user']['role'] === 'user' && !isset($session['user']['password_hash']), 'profile privacy');
    check($db->query('SELECT token_hash FROM user_tokens')->fetchColumn() === hash('sha256', $a), 'hashed token');
    check(password_verify($password, $db->query('SELECT password_hash FROM users')->fetchColumn()), 'hashed password');
    api('register.php', 'POST', 409, null, ['email' => 'tam@example.test'] + $user);
    api('login.php', 'POST', 401, null, ['password' => 'wrong'] + $user);
    $b = api('register.php', 'POST', 201, null, ['email' => 'b@example.test'] + $user)['access_token'];
    api('profile.php', 'GET', 401);
    $edit = ['full_name' => 'Phan Thanh Tâm', 'email' => 'tam2@example.test', 'phone' => '0901234567', 'current_password' => $password];
    api('profile.php', 'PUT', 403, $a, ['current_password' => 'wrong'] + $edit);
    api('profile.php', 'PUT', 200, $a, $edit);
    api('profile.php', 'PUT', 409, $b, ['email' => 'b@example.test'] + $edit);
    check(api('profile.php', 'GET', 200, $a)['user']['full_name'] === $edit['full_name'], 'update name');
    $tours = api('tours.php', 'GET', 200, $a)['tours'];
    check(count($tours) === 3 && count($tours[0]['departures']) === 2, 'filter closed departures and drafts');
    check(count(api('tours.php?q=Da%20Lat', 'GET', 200, $a)['tours']) === 1, 'search without accents');
    check(api('tours.php?q=%25', 'GET', 200, $a)['tours'] === [], 'literal wildcard');
    check(count(api('tours.php?max_price=1800000', 'GET', 200, $a)['tours']) === 2, 'budget');
    $order = ['departure_id' => 1, 'guest_count' => 2, 'starts_at_utc' => $tours[0]['departures'][0]['starts_at_utc'],
              'price_vnd' => 2490000, 'total_price_vnd' => 1, 'user_id' => 2, 'status' => 'confirmed'];
    api('bookings.php', 'POST', 422, $a, ['guest_count' => 0] + $order);
    api('bookings.php', 'POST', 422, $a, ['guest_count' => 1.5] + $order);
    foreach ([4, 5, 6] as $closed) {
        api('bookings.php', 'POST', 409, $a, ['departure_id' => $closed] + $order);
    }
    api('bookings.php', 'POST', 409, $a, ['price_vnd' => 1] + $order);
    api('bookings.php', 'POST', 409, $a, ['starts_at_utc' => 'stale'] + $order);
    api('bookings.php', 'POST', 200, $a, $order);
    $booking = api('bookings.php', 'GET', 200, $a)['bookings'][0];
    check($booking['total_price_vnd'] === 4980000 && $booking['status'] === 'pending', 'price and status from DB');
    check(api('bookings.php?user_id=1', 'GET', 200, $b)['bookings'] === [], 'private orders');
    api('bookings.php', 'POST', 409, $a, $order);
    api('bookings.php', 'POST', 409, $b, $order);
    $full = api('tours.php', 'GET', 200, $a)['tours'][0]['departures'][0];
    check($full['remaining'] === 0 && $full['already_booked'], 'held seats in tour list');
    $cancel = ['booking_id' => $booking['id']];
    api('cancel.php', 'POST', 409, $b, $cancel);
    api('cancel.php', 'POST', 200, $a, $cancel);
    api('cancel.php', 'POST', 409, $a, $cancel);
    check(api('bookings.php', 'GET', 200, $a)['bookings'][0]['cancelled_at_utc'] !== null, 'cancellation recorded');
    api('bookings.php', 'POST', 200, $b, $order);
    $db->exec("UPDATE tour_bookings SET status = 'confirmed' WHERE id = 2");
    api('cancel.php', 'POST', 200, $b, ['booking_id' => 2]);
    api('bookings.php', 'POST', 200, $b, $order);
    $active = api('bookings.php', 'GET', 200, $b)['bookings'][0];
    $db->exec("UPDATE tour_departures SET starts_at_utc = UTC_TIMESTAMP() WHERE id = 1");
    api('cancel.php', 'POST', 409, $b, ['booking_id' => $active['id']]);
    check(!api('bookings.php', 'GET', 200, $b)['bookings'][0]['can_cancel'], 'departure cutoff');
    $credentials = ['email' => $edit['email'], 'password' => $password];
    $other = api('login.php', 'POST', 200, null, $credentials)['access_token'];
    $new = bin2hex(random_bytes(12));
    api('password.php', 'PUT', 403, $a, ['current_password' => 'wrong', 'new_password' => $new]);
    api('password.php', 'PUT', 200, $a, ['current_password' => $password, 'new_password' => $new]);
    api('profile.php', 'GET', 401, $a);
    api('profile.php', 'GET', 401, $other);
    api('login.php', 'POST', 401, null, $credentials);
    $fresh = api('login.php', 'POST', 200, null, ['password' => $new] + $credentials)['access_token'];
    api('logout.php', 'POST', 200, $fresh);
    api('tours.php', 'GET', 401, $fresh);
    $db->exec("UPDATE users SET status = 'locked' WHERE email = 'b@example.test'");
    api('bookings.php', 'GET', 401, $b);
    echo "$passed checks passed\n";
} finally {
    proc_terminate($server);
    proc_close($server);
}
