<?php
declare(strict_types=1);

/**
 * Truy vấn MySQL dùng chung cho REST API và WebSocket server
 * để đảm bảo logic lưu tin nhắn, idempotency và phân trang đồng nhất.
 */
final class ChatRepository
{
    /**
     * Lưu tin nhắn vào MySQL với idempotency theo (group_id, sender_id, client_msg_id).
     * Bắt buộc gọi sau khi đã xác thực user và kiểm tra quyền thành viên active của group_id.
     *
     * @return array{message:array<string,mixed>, deduplicated:bool}
     */
    public static function saveMessage(
        PDO $pdo,
        int $groupId,
        int $senderId,
        string $clientMsgId,
        string $content
    ): array {
        $pdo->beginTransaction();
        try {
            $existing = self::findByClientMsgId($pdo, $groupId, $senderId, $clientMsgId);
            if ($existing !== null) {
                $pdo->commit();
                return ['message' => $existing, 'deduplicated' => true];
            }

            $insertSql = 'INSERT INTO group_messages (group_id, sender_id, client_msg_id, body, created_at_utc)
                          VALUES (:group_id, :sender_id, :client_msg_id, :content, UTC_TIMESTAMP())';
            $stmt = $pdo->prepare($insertSql);
            $stmt->execute([
                ':group_id' => $groupId,
                ':sender_id' => $senderId,
                ':client_msg_id' => $clientMsgId,
                ':content' => $content,
            ]);

            $newId = (int) $pdo->lastInsertId();
            $saved = self::findById($pdo, $newId);
            $pdo->commit();

            return ['message' => $saved, 'deduplicated' => false];
        } catch (PDOException $e) {
            if ($pdo->inTransaction()) {
                $pdo->rollBack();
            }
            // Xử lý race condition nếu 2 request cùng client_msg_id đến đồng thời
            if ((int) ($e->errorInfo[1] ?? 0) === 1062) {
                $existing = self::findByClientMsgId($pdo, $groupId, $senderId, $clientMsgId);
                if ($existing !== null) {
                    return ['message' => $existing, 'deduplicated' => true];
                }
            }
            throw $e;
        }
    }

    public static function findByClientMsgId(
        PDO $pdo,
        int $groupId,
        int $senderId,
        string $clientMsgId
    ): ?array {
        $sql = 'SELECT gm.id, gm.group_id, gm.sender_id, u.full_name AS sender_name,
                       gm.client_msg_id, gm.body AS content,
                       DATE_FORMAT(gm.created_at_utc, \'%Y-%m-%dT%H:%i:%sZ\') AS created_at
                FROM group_messages gm
                INNER JOIN users u ON u.id = gm.sender_id
                WHERE gm.group_id = :group_id
                  AND gm.sender_id = :sender_id
                  AND gm.client_msg_id = :client_msg_id
                LIMIT 1';
        $stmt = $pdo->prepare($sql);
        $stmt->execute([
            ':group_id' => $groupId,
            ':sender_id' => $senderId,
            ':client_msg_id' => $clientMsgId,
        ]);
        $row = $stmt->fetch();
        return $row ? self::formatMessageRow($row) : null;
    }

    public static function findById(PDO $pdo, int $messageId): ?array
    {
        $sql = 'SELECT gm.id, gm.group_id, gm.sender_id, u.full_name AS sender_name,
                       gm.client_msg_id, gm.body AS content,
                       DATE_FORMAT(gm.created_at_utc, \'%Y-%m-%dT%H:%i:%sZ\') AS created_at
                FROM group_messages gm
                INNER JOIN users u ON u.id = gm.sender_id
                WHERE gm.id = :id
                LIMIT 1';
        $stmt = $pdo->prepare($sql);
        $stmt->execute([':id' => $messageId]);
        $row = $stmt->fetch();
        return $row ? self::formatMessageRow($row) : null;
    }

    /**
     * Tải lịch sử phân trang (before_id) hoặc tải bù sau reconnect (after_id).
     * Kết quả luôn trả về theo thứ tự tăng dần ổn định (id ASC).
     *
     * @return array{items:array<int,array<string,mixed>>, has_more:bool}
     */
    public static function listMessages(
        PDO $pdo,
        int $groupId,
        ?int $beforeId,
        ?int $afterId,
        int $limit
    ): array {
        $limit = max(1, min(100, $limit));
        $fetchLimit = $limit + 1;

        if ($afterId !== null && $afterId > 0) {
            $sql = 'SELECT gm.id, gm.group_id, gm.sender_id, u.full_name AS sender_name,
                           gm.client_msg_id, gm.body AS content,
                           DATE_FORMAT(gm.created_at_utc, \'%Y-%m-%dT%H:%i:%sZ\') AS created_at
                    FROM group_messages gm
                    INNER JOIN users u ON u.id = gm.sender_id
                    WHERE gm.group_id = :group_id AND gm.id > :after_id
                    ORDER BY gm.id ASC
                    LIMIT :lim';
            $stmt = $pdo->prepare($sql);
            $stmt->bindValue(':group_id', $groupId, PDO::PARAM_INT);
            $stmt->bindValue(':after_id', $afterId, PDO::PARAM_INT);
            $stmt->bindValue(':lim', $fetchLimit, PDO::PARAM_INT);
            $stmt->execute();
            $rows = $stmt->fetchAll();

            $hasMore = count($rows) > $limit;
            if ($hasMore) {
                $rows = array_slice($rows, 0, $limit);
            }

            return [
                'items' => array_map([self::class, 'formatMessageRow'], $rows),
                'has_more' => $hasMore,
            ];
        }

        $whereBefore = ($beforeId !== null && $beforeId > 0) ? 'AND gm.id < :before_id' : '';
        $sql = "SELECT gm.id, gm.group_id, gm.sender_id, u.full_name AS sender_name,
                       gm.client_msg_id, gm.body AS content,
                       DATE_FORMAT(gm.created_at_utc, '%Y-%m-%dT%H:%i:%sZ') AS created_at
                FROM group_messages gm
                INNER JOIN users u ON u.id = gm.sender_id
                WHERE gm.group_id = :group_id {$whereBefore}
                ORDER BY gm.id DESC
                LIMIT :lim";
        $stmt = $pdo->prepare($sql);
        $stmt->bindValue(':group_id', $groupId, PDO::PARAM_INT);
        if ($whereBefore !== '') {
            $stmt->bindValue(':before_id', $beforeId, PDO::PARAM_INT);
        }
        $stmt->bindValue(':lim', $fetchLimit, PDO::PARAM_INT);
        $stmt->execute();
        $rows = $stmt->fetchAll();

        $hasMore = count($rows) > $limit;
        if ($hasMore) {
            $rows = array_slice($rows, 0, $limit);
        }
        $rows = array_reverse($rows);

        return [
            'items' => array_map([self::class, 'formatMessageRow'], $rows),
            'has_more' => $hasMore,
        ];
    }

    public static function formatMessageRow(array $row): array
    {
        return [
            'id' => (int) $row['id'],
            'group_id' => (int) $row['group_id'],
            'sender_id' => (int) $row['sender_id'],
            'sender_name' => (string) $row['sender_name'],
            'client_msg_id' => (string) $row['client_msg_id'],
            'content' => (string) $row['content'],
            'created_at' => (string) $row['created_at'],
        ];
    }
}

