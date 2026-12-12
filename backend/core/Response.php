<?php
declare(strict_types=1);

/**
 * Chuẩn hóa phản hồi JSON cho REST API:
 * Thành công: { "ok": true, "data": ... }
 * Lỗi:       { "ok": false, "error": { "code": "...", "message": "..." } }
 */
final class Response
{
    public static function json(int $statusCode, array $payload): never
    {
        if (!headers_sent()) {
            http_response_code($statusCode);
            header('Content-Type: application/json; charset=utf-8');
            header('X-Content-Type-Options: nosniff');
            header('Cache-Control: no-store');
        }
        echo json_encode($payload, JSON_UNESCAPED_UNICODE | JSON_UNESCAPED_SLASHES);
        exit;
    }

    public static function ok(array $data = [], int $statusCode = 200): never
    {
        self::json($statusCode, [
            'ok' => true,
            'data' => $data,
        ]);
    }

    public static function error(int $statusCode, string $code, string $message): never
    {
        self::json($statusCode, [
            'ok' => false,
            'error' => [
                'code' => $code,
                'message' => $message,
            ],
        ]);
    }
}

