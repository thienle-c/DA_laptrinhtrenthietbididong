<?php
declare(strict_types=1);

require_once __DIR__ . '/LocationConfig.php';

/**
 * Kiểm tra chặt chẽ dữ liệu đầu vào cho các API GPS và chia sẻ vị trí.
 */
final class LocationValidation
{
    public static function parsePositiveInt(mixed $raw): ?int
    {
        if (is_bool($raw) || is_float($raw) || is_array($raw) || is_object($raw) || $raw === null) {
            return null;
        }
        if (is_int($raw)) {
            return $raw >= 1 ? $raw : null;
        }
        if (is_string($raw)) {
            $trimmed = trim($raw);
            if ($trimmed === '' || !ctype_digit($trimmed)) {
                return null;
            }
            $val = filter_var($trimmed, FILTER_VALIDATE_INT, ['options' => ['min_range' => 1]]);
            return $val === false ? null : (int) $val;
        }
        return null;
    }

    public static function parseStrictBool(mixed $raw): ?bool
    {
        return is_bool($raw) ? $raw : null;
    }

    /**
     * Đọc group_id từ query hoặc body; nếu cả hai đều có thì phải trùng nhau.
     *
     * @param array<string, mixed> $query
     * @param array<string, mixed>|null $body
     * @return array{valid:bool, value?:int, error?:string}
     */
    public static function resolveGroupId(array $query, ?array $body = null): array
    {
        $hasQuery = array_key_exists('group_id', $query) && $query['group_id'] !== '';
        $hasBody = $body !== null && array_key_exists('group_id', $body);

        if (!$hasQuery && !$hasBody) {
            return ['valid' => false, 'error' => 'Thiếu mã đoàn group_id.'];
        }

        $qVal = $hasQuery ? self::parsePositiveInt($query['group_id']) : null;
        $bVal = $hasBody ? self::parsePositiveInt($body['group_id']) : null;

        if ($hasQuery && $qVal === null) {
            return ['valid' => false, 'error' => 'Mã đoàn group_id trên query không hợp lệ.'];
        }
        if ($hasBody && $bVal === null) {
            return ['valid' => false, 'error' => 'Mã đoàn group_id trong body không hợp lệ.'];
        }
        if ($qVal !== null && $bVal !== null && $qVal !== $bVal) {
            return ['valid' => false, 'error' => 'Mã đoàn group_id giữa query và body không khớp.'];
        }

        return ['valid' => true, 'value' => $qVal ?? $bVal];
    }

    /**
     * Validate toàn bộ payload gửi vị trí GPS (API 03).
     *
     * @param array<string, mixed> $body
     * @param array{ttl_seconds:int, max_future_skew_seconds:int} $config
     * @return array{
     *   valid:bool,
     *   error_code?:string,
     *   error?:string,
     *   latitude?:float,
     *   longitude?:float,
     *   accuracy_m?:?float,
     *   captured_at_mysql?:string,
     *   captured_at_iso?:string,
     *   consent_version?:int
     * }
     */
    public static function validateLocationPayload(
        array $body,
        array $config,
        ?DateTimeImmutable $serverNowUtc = null
    ): array {
        foreach (['latitude', 'longitude', 'captured_at_utc', 'consent_version'] as $field) {
            if (!array_key_exists($field, $body)) {
                return [
                    'valid' => false,
                    'error_code' => 'INVALID_REQUEST',
                    'error' => "Thiếu trường bắt buộc {$field}.",
                ];
            }
        }

        $lat = self::parseFiniteFloat($body['latitude']);
        if ($lat === null || $lat < -90.0 || $lat > 90.0) {
            return [
                'valid' => false,
                'error_code' => 'INVALID_COORDINATES',
                'error' => 'Vĩ độ latitude phải là số thực hợp lệ trong khoảng -90 đến 90.',
            ];
        }

        $lng = self::parseFiniteFloat($body['longitude']);
        if ($lng === null || $lng < -180.0 || $lng > 180.0) {
            return [
                'valid' => false,
                'error_code' => 'INVALID_COORDINATES',
                'error' => 'Kinh độ longitude phải là số thực hợp lệ trong khoảng -180 đến 180.',
            ];
        }

        $accuracy = null;
        if (array_key_exists('accuracy_m', $body) && $body['accuracy_m'] !== null) {
            $accuracy = self::parseFiniteFloat($body['accuracy_m']);
            if ($accuracy === null || $accuracy < 0.0 || $accuracy > LocationConfig::MAX_ACCURACY_METERS) {
                return [
                    'valid' => false,
                    'error_code' => 'INVALID_COORDINATES',
                    'error' => 'Độ chính xác accuracy_m phải không âm và không vượt quá 999999.99 mét.',
                ];
            }
        }

        $consentVersion = self::parsePositiveInt($body['consent_version']);
        if ($consentVersion === null) {
            return [
                'valid' => false,
                'error_code' => 'INVALID_REQUEST',
                'error' => 'Trường consent_version phải là số nguyên dương >= 1.',
            ];
        }

        $parsedTime = self::parseIsoUtcTimestamp($body['captured_at_utc']);
        if ($parsedTime === null) {
            return [
                'valid' => false,
                'error_code' => 'INVALID_LOCATION_TIMESTAMP',
                'error' => 'Trường captured_at_utc phải theo định dạng UTC ISO-8601 có hậu tố Z (ví dụ 2026-12-16T05:30:00.123Z).',
            ];
        }

        $now = $serverNowUtc ?? new DateTimeImmutable('now', new DateTimeZone('UTC'));
        $nowMs = self::toEpochMilliseconds($now);
        $capturedMs = self::toEpochMilliseconds($parsedTime);
        $ttlMs = $config['ttl_seconds'] * 1000;
        $skewMs = $config['max_future_skew_seconds'] * 1000;

        if ($capturedMs < ($nowMs - $ttlMs)) {
            return [
                'valid' => false,
                'error_code' => 'INVALID_LOCATION_TIMESTAMP',
                'error' => 'Dữ liệu GPS đã quá hạn so với thời gian máy chủ và không được ghi nhận.',
            ];
        }
        if ($capturedMs > ($nowMs + $skewMs)) {
            return [
                'valid' => false,
                'error_code' => 'INVALID_LOCATION_TIMESTAMP',
                'error' => 'Thời điểm captured_at_utc vượt quá ngưỡng tương lai cho phép so với máy chủ.',
            ];
        }

        return [
            'valid' => true,
            'latitude' => round($lat, 7),
            'longitude' => round($lng, 7),
            'accuracy_m' => $accuracy === null ? null : round($accuracy, 2),
            'captured_at_mysql' => $parsedTime->format('Y-m-d H:i:s.v'),
            'captured_at_iso' => $parsedTime->format('Y-m-d\TH:i:s.v\Z'),
            'consent_version' => $consentVersion,
        ];
    }

    public static function formatMysqlUtcToIso(?string $mysqlDatetime): ?string
    {
        if ($mysqlDatetime === null || trim($mysqlDatetime) === '') {
            return null;
        }
        $dt = DateTimeImmutable::createFromFormat('Y-m-d H:i:s.u', $mysqlDatetime, new DateTimeZone('UTC'))
            ?: DateTimeImmutable::createFromFormat('Y-m-d H:i:s', $mysqlDatetime, new DateTimeZone('UTC'));
        if ($dt === false) {
            return null;
        }
        return $dt->format('Y-m-d\TH:i:s.v\Z');
    }

    private static function parseFiniteFloat(mixed $raw): ?float
    {
        if (is_bool($raw) || is_string($raw) || is_array($raw) || is_object($raw) || $raw === null) {
            return null;
        }
        if (!is_int($raw) && !is_float($raw)) {
            return null;
        }
        $val = (float) $raw;
        if (is_nan($val) || is_infinite($val)) {
            return null;
        }
        return $val;
    }

    private static function parseIsoUtcTimestamp(mixed $raw): ?DateTimeImmutable
    {
        if (!is_string($raw)) {
            return null;
        }
        $trimmed = trim($raw);
        if (!preg_match('/^(\d{4})-(\d{2})-(\d{2})T(\d{2}):(\d{2}):(\d{2})(?:\.(\d{1,6}))?Z$/', $trimmed, $m)) {
            return null;
        }
        $year = (int) $m[1];
        $month = (int) $m[2];
        $day = (int) $m[3];
        $hour = (int) $m[4];
        $minute = (int) $m[5];
        $second = (int) $m[6];
        if (!checkdate($month, $day, $year) || $hour > 23 || $minute > 59 || $second > 59) {
            return null;
        }
        $frac = isset($m[7]) ? str_pad(substr($m[7], 0, 3), 3, '0') . '000' : '000000';
        $normalized = sprintf('%04d-%02d-%02d %02d:%02d:%02d.%s', $year, $month, $day, $hour, $minute, $second, $frac);
        $dt = DateTimeImmutable::createFromFormat('Y-m-d H:i:s.u', $normalized, new DateTimeZone('UTC'));
        return $dt === false ? null : $dt;
    }

    private static function toEpochMilliseconds(DateTimeImmutable $dt): int
    {
        $seconds = (int) $dt->format('U');
        $ms = (int) $dt->format('v');
        return ($seconds * 1000) + $ms;
    }
}
