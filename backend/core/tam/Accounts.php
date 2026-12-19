<?php
declare(strict_types=1);

require_once __DIR__ . '/Request.php';

final class TamAccounts
{
    public function __construct(private PDO $db) {}

    private function email(array $input): string
    {
        $email = strtolower(TamRequest::text($input['email'] ?? null, 190, 'Email'));
        if (!filter_var($email, FILTER_VALIDATE_EMAIL)) {
            throw new TamError('Email không hợp lệ.');
        }
        return $email;
    }

    private function fields(array $input): array
    {
        $name = TamRequest::text($input['full_name'] ?? null, 150, 'Họ và tên');
        $phone = $input['phone'] ?? '';
        if (!is_string($phone) || !preg_match('/^(?:\+?[0-9]{9,15})?$/D', trim($phone))) {
            throw new TamError('Số điện thoại cần từ 9 đến 15 chữ số.');
        }
        return [$name, $this->email($input), trim($phone) === '' ? null : trim($phone)];
    }

    private function password(mixed $value, bool $creating = false): string
    {
        if (!is_string($value) || trim($value) === '' || str_contains($value, "\0") || strlen($value) > 72
            || ($creating && !preg_match('/^.{8,}$/usD', $value))) {
            throw new TamError('Mật khẩu cần ít nhất 8 ký tự và tối đa 72 byte.');
        }
        return $value;
    }

    private function save(string $sql, array $args): void
    {
        try {
            $this->db->prepare($sql)->execute($args);
        } catch (PDOException $e) {
            if (($e->errorInfo[1] ?? 0) === 1062) {
                throw new TamError('Email hoặc số điện thoại đã được sử dụng.', 409, 'CONTACT_IN_USE');
            }
            throw $e;
        }
    }

    public function register(array $input): array
    {
        $fields = $this->fields($input);
        $fields[] = password_hash($this->password($input['password'] ?? null, true), PASSWORD_DEFAULT);
        return TamRequest::transaction($this->db, function () use ($fields) {
            $this->save('INSERT INTO users (full_name, email, phone, password_hash) VALUES (?, ?, ?, ?)', $fields);
            return $this->issueSession((int) $this->db->lastInsertId());
        });
    }

    public function login(array $input): array
    {
        $email = $this->email($input);
        $password = $this->password($input['password'] ?? null);
        return TamRequest::transaction($this->db, function () use ($email, $password) {
            $stmt = $this->db->prepare('SELECT id, password_hash, status FROM users WHERE email = ? FOR UPDATE');
            $stmt->execute([$email]);
            $row = $stmt->fetch();
            if (!$row || !password_verify($password, $row['password_hash']) || $row['status'] !== 'active') {
                throw new TamError('Email hoặc mật khẩu không đúng, hoặc tài khoản đã bị khóa.', 401, 'LOGIN_FAILED');
            }
            return $this->issueSession((int) $row['id']);
        });
    }

    private function issueSession(int $id): array
    {
        $token = bin2hex(random_bytes(32));
        $this->db->prepare('INSERT INTO user_tokens (user_id, token_hash, expires_at_utc)
                            VALUES (?, ?, DATE_ADD(UTC_TIMESTAMP(), INTERVAL 24 HOUR))')
            ->execute([$id, hash('sha256', $token)]);
        return ['access_token' => $token, 'user' => $this->profile($id)];
    }

    public function profile(int $id): array
    {
        $stmt = $this->db->prepare("SELECT id, full_name, email, phone, system_role AS role
                                   FROM users WHERE id = ? AND status = 'active'");
        $stmt->execute([$id]);
        $row = $stmt->fetch();
        if (!$row) {
            throw new TamError('Phiên đăng nhập đã hết hạn.', 401, 'SESSION_EXPIRED');
        }
        $row['id'] = (int) $row['id'];
        return $row;
    }

    private function verifyCurrent(int $id, array $input): void
    {
        $stmt = $this->db->prepare("SELECT password_hash FROM users WHERE id = ? AND status = 'active' FOR UPDATE");
        $stmt->execute([$id]);
        $hash = $stmt->fetchColumn();
        if (!$hash || !password_verify($this->password($input['current_password'] ?? null), $hash)) {
            throw new TamError('Mật khẩu hiện tại không đúng.', 403, 'WRONG_PASSWORD');
        }
    }

    public function update(int $id, array $input): array
    {
        $fields = $this->fields($input);
        return TamRequest::transaction($this->db, function () use ($id, $input, $fields) {
            $this->verifyCurrent($id, $input);
            $this->save('UPDATE users SET full_name = ?, email = ?, phone = ? WHERE id = ?', [...$fields, $id]);
            return $this->profile($id);
        });
    }

    public function changePassword(int $id, array $input): array
    {
        $new = $this->password($input['new_password'] ?? null, true);
        return TamRequest::transaction($this->db, function () use ($id, $input, $new) {
            $this->verifyCurrent($id, $input);
            if ($new === $input['current_password']) {
                throw new TamError('Mật khẩu mới cần khác mật khẩu hiện tại.');
            }
            $this->db->prepare('UPDATE users SET password_hash = ? WHERE id = ?')
                ->execute([password_hash($new, PASSWORD_DEFAULT), $id]);
            $this->db->prepare('UPDATE user_tokens SET revoked_at_utc = UTC_TIMESTAMP()
                                WHERE user_id = ? AND revoked_at_utc IS NULL')->execute([$id]);
            return [];
        });
    }

    public function logout(int $id): array
    {
        $this->db->prepare('UPDATE user_tokens SET revoked_at_utc = UTC_TIMESTAMP()
                            WHERE user_id = ? AND token_hash = ? AND revoked_at_utc IS NULL')
            ->execute([$id, hash('sha256', AuthMiddleware::extractBearerToken())]);
        return [];
    }
}
