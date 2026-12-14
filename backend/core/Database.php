<?php
declare(strict_types=1);

/**
 * Kết nối PDO MySQL dùng chung cho REST API và WebSocket server.
 */
final class Database
{
    public static function loadConfig(): array
    {
        $localConfig = __DIR__ . '/../config/config.php';
        $exampleConfig = __DIR__ . '/../config/config.example.php';
        if (is_file($localConfig)) {
            /** @var array $cfg */
            $cfg = require $localConfig;
            return $cfg;
        }
        /** @var array $cfg */
        $cfg = require $exampleConfig;
        return $cfg;
    }

    public static function connect(?array $config = null): PDO
    {
        $cfg = $config ?? self::loadConfig();
        $db = $cfg['db'];
        $dsn = sprintf(
            'mysql:host=%s;port=%d;dbname=%s;charset=%s',
            $db['host'],
            (int) $db['port'],
            $db['name'],
            $db['charset'] ?? 'utf8mb4'
        );

        $pdo = new PDO($dsn, $db['user'], $db['pass'], [
            PDO::ATTR_ERRMODE => PDO::ERRMODE_EXCEPTION,
            PDO::ATTR_DEFAULT_FETCH_MODE => PDO::FETCH_ASSOC,
            PDO::ATTR_EMULATE_PREPARES => false,
        ]);
        $pdo->exec("SET time_zone = '+00:00'");
        return $pdo;
    }
}

