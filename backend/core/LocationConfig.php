<?php
declare(strict_types=1);

/**
 * Cấu hình tập trung cho phân hệ GPS & chia sẻ vị trí (Thiện).
 * Các giá trị mặc định là đề xuất có thể cấu hình qua `config['gps']` hoặc biến môi trường,
 * không hardcode rải rác ở nhiều tệp.
 */
final class LocationConfig
{
    public const DEFAULT_TTL_SECONDS = 180;
    public const DEFAULT_MAX_FUTURE_SKEW_SECONDS = 60;
    public const DEFAULT_UPDATE_INTERVAL_SECONDS = 15;
    public const DEFAULT_MIN_DISTANCE_METERS = 10;
    public const DEFAULT_RATE_LIMIT_PER_MINUTE = 30;
    public const DEFAULT_TRANSACTION_MAX_ATTEMPTS = 3;
    public const MAX_ACCURACY_METERS = 999999.99; // Tương ứng DECIMAL(8,2)

    /**
     * @param array<string, mixed>|null $appConfig
     * @return array{
     *   ttl_seconds:int,
     *   max_future_skew_seconds:int,
     *   update_interval_seconds:int,
     *   min_distance_meters:int,
     *   rate_limit_per_minute:int,
     *   transaction_max_attempts:int,
     *   rate_limit_dir:string
     * }
     */
    public static function load(?array $appConfig = null): array
    {
        $gps = is_array($appConfig['gps'] ?? null) ? $appConfig['gps'] : [];

        return [
            'ttl_seconds' => self::positiveInt(
                getenv('CMP177_LOCATION_TTL_SECONDS'),
                $gps['ttl_seconds'] ?? null,
                self::DEFAULT_TTL_SECONDS
            ),
            'max_future_skew_seconds' => self::positiveInt(
                getenv('CMP177_LOCATION_MAX_FUTURE_SKEW_SECONDS'),
                $gps['max_future_skew_seconds'] ?? null,
                self::DEFAULT_MAX_FUTURE_SKEW_SECONDS
            ),
            'update_interval_seconds' => self::positiveInt(
                getenv('CMP177_LOCATION_UPDATE_INTERVAL_SECONDS'),
                $gps['update_interval_seconds'] ?? null,
                self::DEFAULT_UPDATE_INTERVAL_SECONDS
            ),
            'min_distance_meters' => self::positiveInt(
                getenv('CMP177_LOCATION_MIN_DISTANCE_METERS'),
                $gps['min_distance_meters'] ?? null,
                self::DEFAULT_MIN_DISTANCE_METERS
            ),
            'rate_limit_per_minute' => self::positiveInt(
                getenv('CMP177_LOCATION_RATE_LIMIT_PER_MINUTE'),
                $gps['rate_limit_per_minute'] ?? null,
                self::DEFAULT_RATE_LIMIT_PER_MINUTE
            ),
            'transaction_max_attempts' => self::positiveInt(
                getenv('CMP177_LOCATION_TRANSACTION_MAX_ATTEMPTS'),
                $gps['transaction_max_attempts'] ?? null,
                self::DEFAULT_TRANSACTION_MAX_ATTEMPTS
            ),
            'rate_limit_dir' => self::resolveRateLimitDir($gps['rate_limit_dir'] ?? null),
        ];
    }

    private static function positiveInt(string|false $envVal, mixed $cfgVal, int $default): int
    {
        if ($envVal !== false && $envVal !== '') {
            $parsed = filter_var($envVal, FILTER_VALIDATE_INT, ['options' => ['min_range' => 1]]);
            if ($parsed !== false) {
                return (int) $parsed;
            }
        }
        if (is_int($cfgVal) && $cfgVal >= 1) {
            return $cfgVal;
        }
        return $default;
    }

    private static function resolveRateLimitDir(mixed $cfgDir): string
    {
        $envDir = getenv('CMP177_LOCATION_RATE_LIMIT_DIR');
        if ($envDir !== false && trim($envDir) !== '') {
            return trim($envDir);
        }
        if (is_string($cfgDir) && trim($cfgDir) !== '') {
            return trim($cfgDir);
        }
        return rtrim(sys_get_temp_dir(), '/\\') . DIRECTORY_SEPARATOR . 'cmp177_gps_ratelimit';
    }
}
