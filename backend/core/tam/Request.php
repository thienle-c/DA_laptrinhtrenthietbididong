<?php
declare(strict_types=1);

require_once __DIR__ . '/../Database.php';
require_once __DIR__ . '/../Response.php';
require_once __DIR__ . '/../AuthMiddleware.php';

final class TamError extends RuntimeException
{
    public function __construct(
        string $message,
        public readonly int $status = 422,
        public readonly string $reason = 'INVALID_INPUT'
    ) {
        parent::__construct($message);
    }
}

final class TamRequest
{
    /** @param callable(PDO, array, ?int, string): array $action */
    public static function handle(
        array $methods, callable $action, bool $protected = true, int $successStatus = 200
    ): never {
        $method = $_SERVER['REQUEST_METHOD'];
        if (!in_array($method, $methods, true)) {
            header('Allow: ' . implode(', ', $methods));
            Response::error(405, 'METHOD_NOT_ALLOWED', 'Phương thức không được hỗ trợ.');
        }
        try {
            $input = $method === 'GET' ? $_GET : self::body();
            $db = Database::connect();
            $userId = $protected ? AuthMiddleware::requireUser($db)['id'] : null;
            $result = $action($db, $input, $userId, $method);
            Response::ok($result, $successStatus);
        } catch (TamError $e) {
            Response::error($e->status, $e->reason, $e->getMessage());
        } catch (Throwable $e) {
            error_log('Tam API: ' . get_class($e) . ' ' . $e->getCode());
            Response::error(500, 'SERVER_ERROR', 'Máy chủ đang bận. Vui lòng thử lại sau.');
        }
    }

    private static function body(): array
    {
        $raw = file_get_contents('php://input', false, null, 0, 16385);
        if ($raw === false || strlen($raw) > 16384) {
            throw new TamError('Nội dung yêu cầu quá lớn.', 413, 'BODY_TOO_LARGE');
        }
        $data = json_decode($raw, false, 8);
        if (!is_object($data)) {
            throw new TamError('Cần gửi một đối tượng JSON.', 400, 'INVALID_JSON');
        }
        return (array) $data;
    }

    public static function text(mixed $value, int $max, string $label): string
    {
        $text = is_string($value) ? trim($value) : '';
        if ($text === '' || preg_match('/[\x00-\x1F\x7F]/', $text)
            || preg_match('/^.{1,' . $max . '}$/uD', $text) !== 1) {
            throw new TamError("$label cần từ 1 đến $max ký tự.");
        }
        return $text;
    }

    public static function positiveInt(mixed $value, string $label, int $max = PHP_INT_MAX): int
    {
        if (!is_int($value) || $value < 1 || $value > $max) {
            throw new TamError("$label không hợp lệ.");
        }
        return $value;
    }

    public static function transaction(PDO $db, callable $work): array
    {
        $db->beginTransaction();
        try {
            $data = $work();
            $db->commit();
            return $data;
        } catch (Throwable $e) {
            if ($db->inTransaction()) {
                $db->rollBack();
            }
            throw $e;
        }
    }
}
