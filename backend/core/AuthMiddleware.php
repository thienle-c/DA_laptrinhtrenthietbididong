<?php
declare(strict_types=1);

/**
 * Xác thực phiên đăng nhập dùng chung từ phân hệ của Tâm.
 * Đọc Bearer token, băm SHA-256 và đối chiếu bảng `user_tokens`.
 * Tuyệt đối không tin `sender_id` hoặc `user_id` do client gửi kèm body/query.
 */
final class AuthMiddleware
{
    public static function extractBearerToken(): ?string
    {
        $header = $_SERVER['HTTP_AUTHORIZATION'] ?? '';
        if ($header === '' && function_exists('apache_request_headers')) {
            $headers = apache_request_headers();
            $header = $headers['Authorization'] ?? ($headers['authorization'] ?? '');
        }
        if (preg_match('/^\s*Bearer\s+(\S+)\s*$/i', (string) $header, $matches)) {
            return $matches[1];
        }
        return null;
    }

    /**
     * Trả về thông tin user nếu token hợp lệ, ngược lại trả null.
     *
     * @return array{id:int, full_name:string, role:string, expires_at_utc:string}|null
     */
    public static function authenticateToken(PDO $pdo, string $plainToken): ?array
    {
        $plainToken = trim($plainToken);
        if ($plainToken === '' || strlen($plainToken) > 256) {
            return null;
        }

        $tokenHash = hash('sha256', $plainToken);
        $sql = "SELECT u.id, u.full_name, u.system_role AS role,
                       DATE_FORMAT(ut.expires_at_utc, '%Y-%m-%dT%H:%i:%sZ') AS expires_at_utc
                FROM user_tokens ut
                INNER JOIN users u ON u.id = ut.user_id
                WHERE ut.token_hash = :token_hash
                  AND ut.revoked_at_utc IS NULL
                  AND ut.expires_at_utc > UTC_TIMESTAMP()
                  AND u.status = 'active'
                LIMIT 1";

        $stmt = $pdo->prepare($sql);
        $stmt->execute([':token_hash' => $tokenHash]);
        $row = $stmt->fetch();

        if (!$row) {
            return null;
        }

        return [
            'id' => (int) $row['id'],
            'full_name' => (string) $row['full_name'],
            'role' => (string) $row['role'],
            'expires_at_utc' => (string) $row['expires_at_utc'],
        ];
    }

    /**
     * Dùng cho REST API: tự động trả 401 nếu thiếu hoặc hết hạn token.
     *
     * @return array{id:int, full_name:string, role:string, expires_at_utc:string}
     */
    public static function requireUser(PDO $pdo): array
    {
        $token = self::extractBearerToken();
        if ($token === null) {
            Response::error(401, 'UNAUTHORIZED', 'Thiếu token xác thực hoặc phiên đăng nhập không hợp lệ.');
        }

        $user = self::authenticateToken($pdo, $token);
        if ($user === null) {
            Response::error(401, 'SESSION_EXPIRED', 'Phiên đăng nhập đã hết hạn hoặc bị thu hồi.');
        }

        return $user;
    }
}

