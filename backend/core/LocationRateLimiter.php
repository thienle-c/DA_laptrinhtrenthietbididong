<?php
declare(strict_types=1);

require_once __DIR__ . '/LocationApiException.php';

/**
 * Bộ giới hạn tần suất gửi GPS phía máy chủ (sliding window 60 giây) dùng tệp khóa `flock`.
 * Không cần Redis hay dịch vụ ngoài; tính cả các request bị từ chối để chống spam liên tục.
 *
 * Lưu ý an toàn (Prompt 04 / 4.3):
 * - Thư mục lưu trữ mặc định nằm trong `sys_get_temp_dir()`, ngoài document root `backend/api/` nên
 *   không thể truy cập công khai qua HTTP.
 * - Không âm thầm bỏ qua lỗi lưu trữ/khóa tệp: nếu không tạo được thư mục, không mở được tệp hoặc
 *   không lấy được `flock`, ném `LocationApiException(503, 'RATE_LIMITER_UNAVAILABLE', ...)` mà không
 *   tiết lộ đường dẫn nội bộ máy chủ.
 * - Chỉ áp dụng cho endpoint gửi tọa độ (`me.php`), KHÔNG áp dụng cho `sharing.php` để lỗi lưu trữ
 *   không bao giờ ngăn người dùng thu hồi quyền chia sẻ vị trí.
 */
final class LocationRateLimiter
{
    public const WINDOW_SECONDS = 60.0;

    /**
     * Kiểm tra và ghi nhận một lượt gọi API cho (user_id, group_id).
     *
     * @return array{allowed:bool, remaining:int, retry_after_seconds:int}
     */
    public static function consume(
        string $storageDir,
        int $userId,
        int $groupId,
        int $limitPerMinute,
        ?float $nowUnix = null
    ): array {
        if ($limitPerMinute < 1) {
            return ['allowed' => true, 'remaining' => 1, 'retry_after_seconds' => 0];
        }

        if (!is_dir($storageDir)) {
            if (!@mkdir($storageDir, 0775, true) && !is_dir($storageDir)) {
                error_log('[LocationRateLimiter] Unable to initialize rate-limit storage directory.');
                throw new LocationApiException(
                    503,
                    'RATE_LIMITER_UNAVAILABLE',
                    'Dịch vụ kiểm soát tần suất tạm thời không khả dụng. Vui lòng thử lại sau.'
                );
            }
        }

        $key = hash('sha256', sprintf('gps_rl:%d:%d', $userId, $groupId));
        $filePath = rtrim($storageDir, '/\\') . DIRECTORY_SEPARATOR . $key . '.json';
        $now = $nowUnix ?? microtime(true);
        $cutoff = $now - self::WINDOW_SECONDS;

        $fp = @fopen($filePath, 'c+');
        if ($fp === false) {
            error_log('[LocationRateLimiter] Unable to open rate-limit bucket file.');
            throw new LocationApiException(
                503,
                'RATE_LIMITER_UNAVAILABLE',
                'Dịch vụ kiểm soát tần suất tạm thời không khả dụng. Vui lòng thử lại sau.'
            );
        }

        $locked = false;
        try {
            if (!flock($fp, LOCK_EX)) {
                error_log('[LocationRateLimiter] Unable to acquire exclusive lock on rate-limit bucket.');
                throw new LocationApiException(
                    503,
                    'RATE_LIMITER_UNAVAILABLE',
                    'Dịch vụ kiểm soát tần suất tạm thời không khả dụng. Vui lòng thử lại sau.'
                );
            }
            $locked = true;

            rewind($fp);
            $raw = stream_get_contents($fp);
            $decoded = is_string($raw) && $raw !== '' ? json_decode($raw, true) : [];
            // Nếu file JSON bị hỏng, tự đặt lại cửa sổ rỗng an toàn thay vì crash hoặc bỏ qua rate limit.
            $timestamps = [];
            if (is_array($decoded)) {
                foreach ($decoded as $ts) {
                    if ((is_int($ts) || is_float($ts)) && (float) $ts > $cutoff && (float) $ts <= ($now + 5.0)) {
                        $timestamps[] = (float) $ts;
                    }
                }
            }

            if (count($timestamps) >= $limitPerMinute) {
                $oldest = min($timestamps);
                $retryAfter = max(1, (int) ceil(($oldest + self::WINDOW_SECONDS) - $now));
                self::writeTimestamps($fp, $timestamps);
                return [
                    'allowed' => false,
                    'remaining' => 0,
                    'retry_after_seconds' => $retryAfter,
                ];
            }

            $timestamps[] = $now;
            self::writeTimestamps($fp, $timestamps);
            return [
                'allowed' => true,
                'remaining' => max(0, $limitPerMinute - count($timestamps)),
                'retry_after_seconds' => 0,
            ];
        } finally {
            if ($locked) {
                flock($fp, LOCK_UN);
            }
            fclose($fp);
        }
    }

    /**
     * @param resource $fp
     * @param list<float> $timestamps
     */
    private static function writeTimestamps($fp, array $timestamps): void
    {
        $encoded = json_encode(array_values($timestamps));
        if ($encoded === false) {
            throw new LocationApiException(
                503,
                'RATE_LIMITER_UNAVAILABLE',
                'Dịch vụ kiểm soát tần suất tạm thời không khả dụng. Vui lòng thử lại sau.'
            );
        }
        rewind($fp);
        $written = fwrite($fp, $encoded);
        if (!ftruncate($fp, strlen($encoded)) || $written === false || $written !== strlen($encoded) || !fflush($fp)) {
            error_log('[LocationRateLimiter] Unable to persist rate-limit bucket.');
            throw new LocationApiException(
                503,
                'RATE_LIMITER_UNAVAILABLE',
                'Dịch vụ kiểm soát tần suất tạm thời không khả dụng. Vui lòng thử lại sau.'
            );
        }
    }
}
