<?php
declare(strict_types=1);

/**
 * Bộ giới hạn tần suất gửi GPS phía máy chủ (sliding window 60 giây) dùng tệp khóa `flock`.
 * Không cần Redis hay dịch vụ ngoài; tính cả các request bị từ chối để chống spam liên tục.
 *
 * Giới hạn kiến trúc: phù hợp triển khai 1 máy chủ PHP (Laragon / Apache / PHP-FPM cục bộ);
 * nếu mở rộng đa máy chủ cần thay bằng kho lưu trạng thái dùng chung.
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
            @mkdir($storageDir, 0775, true);
        }

        $key = hash('sha256', sprintf('gps_rl:%d:%d', $userId, $groupId));
        $filePath = rtrim($storageDir, '/\\') . DIRECTORY_SEPARATOR . $key . '.json';
        $now = $nowUnix ?? microtime(true);
        $cutoff = $now - self::WINDOW_SECONDS;

        $fp = @fopen($filePath, 'c+');
        if ($fp === false) {
            // Không chặn cứng nếu hệ thống tệp tạm gặp lỗi quyền đột xuất.
            return ['allowed' => true, 'remaining' => $limitPerMinute, 'retry_after_seconds' => 0];
        }

        try {
            if (!flock($fp, LOCK_EX)) {
                return ['allowed' => true, 'remaining' => $limitPerMinute, 'retry_after_seconds' => 0];
            }

            rewind($fp);
            $raw = stream_get_contents($fp);
            $decoded = is_string($raw) && $raw !== '' ? json_decode($raw, true) : [];
            $timestamps = [];
            if (is_array($decoded)) {
                foreach ($decoded as $ts) {
                    if ((is_int($ts) || is_float($ts)) && (float) $ts > $cutoff) {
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
            flock($fp, LOCK_UN);
            fclose($fp);
        }
    }

    /**
     * @param resource $fp
     * @param list<float> $timestamps
     */
    private static function writeTimestamps($fp, array $timestamps): void
    {
        rewind($fp);
        ftruncate($fp, 0);
        fwrite($fp, json_encode(array_values($timestamps)));
        fflush($fp);
    }
}
