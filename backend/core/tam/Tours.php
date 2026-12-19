<?php
declare(strict_types=1);

require_once __DIR__ . '/Request.php';

final class TamTours
{
    private const OPEN = "t.status = 'published' AND d.status IN ('scheduled','changed')
                         AND d.starts_at_utc > UTC_TIMESTAMP()";
    private const ACTIVE = "status IN ('pending','confirmed')";
    private const MAX_TOTAL = 99999999999999;

    public function __construct(private PDO $db) {}

    public function search(int $id, array $query): array
    {
        $where = [self::OPEN];
        $args = [$id];
        if (isset($query['q']) && $query['q'] !== '') {
            $key = TamRequest::text($query['q'], 200, 'Từ khóa');
            $key = '%' . strtr($key, ['!' => '!!', '%' => '!%', '_' => '!_', 'Đ' => 'D', 'đ' => 'd']) . '%';
            $where[] = "(REPLACE(LOWER(t.title), 'đ', 'd') LIKE ? ESCAPE '!'
                         OR REPLACE(LOWER(t.destination), 'đ', 'd') LIKE ? ESCAPE '!')";
            array_push($args, $key, $key);
        }
        if (isset($query['max_price'])) {
            $max = filter_var($query['max_price'], FILTER_VALIDATE_INT,
                ['options' => ['min_range' => 0, 'max_range' => self::MAX_TOTAL]]);
            if ($max === false) {
                throw new TamError('Ngân sách không hợp lệ.');
            }
            $where[] = 't.price_vnd <= ?';
            $args[] = $max;
        }
        $sql = "SELECT t.id, t.title, t.destination, t.description, t.duration_days, t.price_vnd,
                       t.cover_image_url, d.id AS departure_id, d.starts_at_utc, d.capacity,
                       COALESCE(b.reserved, 0) AS reserved, COALESCE(b.mine, 0) AS mine
                FROM tours t JOIN tour_departures d ON d.tour_id = t.id
                LEFT JOIN (
                    SELECT departure_id, SUM(guest_count) AS reserved, MAX(user_id = ?) AS mine
                    FROM tour_bookings WHERE " . self::ACTIVE . "
                    GROUP BY departure_id
                ) b ON b.departure_id = d.id
                WHERE " . implode(' AND ', $where) . ' ORDER BY d.starts_at_utc, d.id';
        $stmt = $this->db->prepare($sql);
        $stmt->execute($args);
        $tours = [];
        foreach ($stmt as $row) {
            $tourId = (int) $row['id'];
            $tours[$tourId] ??= [
                'id' => $tourId, 'title' => $row['title'], 'destination' => $row['destination'],
                'description' => $row['description'], 'price_vnd' => (int) $row['price_vnd'],
                'duration_days' => (int) $row['duration_days'], 'cover_image_url' => $row['cover_image_url'],
                'departures' => [],
            ];
            $tours[$tourId]['departures'][] = [
                'id' => (int) $row['departure_id'],
                'starts_at_utc' => self::iso($row['starts_at_utc']),
                'remaining' => $row['capacity'] === null ? null : max(0, (int) $row['capacity'] - (int) $row['reserved']),
                'already_booked' => (bool) $row['mine'],
            ];
        }
        return ['tours' => array_values($tours)];
    }

    private static function iso(string $time): string
    {
        return str_replace(' ', 'T', $time) . 'Z';
    }

    public function book(int $id, array $input): array
    {
        $departure = TamRequest::positiveInt($input['departure_id'] ?? null, 'Lịch khởi hành');
        $count = TamRequest::positiveInt($input['guest_count'] ?? null, 'Số khách', 65535);
        return TamRequest::transaction($this->db, function () use ($id, $departure, $count, $input) {
            // Serialize reservations for this departure before checking remaining seats.
            $stmt = $this->db->prepare('SELECT d.capacity, d.starts_at_utc, t.price_vnd FROM tour_departures d
                JOIN tours t ON t.id = d.tour_id WHERE d.id = ? AND ' . self::OPEN . ' FOR UPDATE');
            $stmt->execute([$departure]);
            $row = $stmt->fetch();
            if (!$row) {
                throw new TamError('Lịch khởi hành không còn mở đặt.', 409, 'DEPARTURE_CLOSED');
            }
            $price = (int) $row['price_vnd'];
            if ($price < 0 || $price > intdiv(self::MAX_TOTAL, $count)) {
                throw new TamError('Tổng tiền vượt giới hạn cho phép.');
            }
            if (($input['price_vnd'] ?? null) !== $price
                || ($input['starts_at_utc'] ?? null) !== self::iso($row['starts_at_utc'])) {
                throw new TamError('Giá hoặc lịch đã thay đổi. Vui lòng tải lại tour.', 409, 'TOUR_CHANGED');
            }
            $stmt = $this->db->prepare('SELECT user_id, guest_count FROM tour_bookings
                WHERE departure_id = ? AND ' . self::ACTIVE . ' FOR UPDATE');
            $stmt->execute([$departure]);
            $reserved = 0;
            foreach ($stmt as $booking) {
                if ((int) $booking['user_id'] === $id) {
                    throw new TamError('Bạn đã đặt lịch này. Vui lòng xem Tour đã đặt.', 409, 'ALREADY_BOOKED');
                }
                $reserved += (int) $booking['guest_count'];
            }
            if ($row['capacity'] !== null && $reserved + $count > (int) $row['capacity']) {
                throw new TamError('Không đủ chỗ. Vui lòng chọn lịch khác hoặc giảm số khách.', 409, 'NOT_ENOUGH_SEATS');
            }
            $code = 'T-' . strtoupper(bin2hex(random_bytes(6)));
            $this->db->prepare("INSERT INTO tour_bookings
                (booking_code, user_id, departure_id, guest_count, total_price_vnd, status)
                VALUES (?, ?, ?, ?, ?, 'pending')")
                ->execute([$code, $id, $departure, $count, $price * $count]);
            return ['booking_code' => $code];
        });
    }

    public function history(int $id): array
    {
        $stmt = $this->db->prepare("SELECT b.id, b.booking_code, b.status, b.guest_count, b.total_price_vnd,
                 b.booked_at_utc, b.cancelled_at_utc, d.starts_at_utc, d.status AS departure_status,
                 t.title, t.destination, (d.starts_at_utc > UTC_TIMESTAMP() AND b.status IN ('pending','confirmed')) AS can_cancel
                 FROM tour_bookings b JOIN tour_departures d ON d.id = b.departure_id
                 JOIN tours t ON t.id = d.tour_id WHERE b.user_id = ? ORDER BY b.booked_at_utc DESC, b.id DESC");
        $stmt->execute([$id]);
        $bookings = [];
        foreach ($stmt as $row) {
            foreach (['id', 'guest_count', 'total_price_vnd'] as $key) {
                $row[$key] = (int) $row[$key];
            }
            $row['can_cancel'] = (bool) $row['can_cancel'];
            foreach (['starts_at_utc', 'booked_at_utc', 'cancelled_at_utc'] as $key) {
                if ($row[$key] !== null) {
                    $row[$key] = self::iso($row[$key]);
                }
            }
            $bookings[] = $row;
        }
        return ['bookings' => $bookings];
    }

    public function cancel(int $id, array $input): array
    {
        $booking = TamRequest::positiveInt($input['booking_id'] ?? null, 'Mã đơn');
        $stmt = $this->db->prepare("UPDATE tour_bookings b JOIN tour_departures d ON d.id = b.departure_id
            SET b.status = 'cancelled', b.cancelled_at_utc = UTC_TIMESTAMP()
            WHERE b.id = ? AND b.user_id = ? AND b.status IN ('pending','confirmed')
              AND d.starts_at_utc > UTC_TIMESTAMP()");
        $stmt->execute([$booking, $id]);
        if ($stmt->rowCount() !== 1) {
            throw new TamError('Không tìm thấy đơn có thể hủy. Vui lòng tải lại danh sách.', 409, 'CANNOT_CANCEL');
        }
        return ['status' => 'cancelled'];
    }
}
