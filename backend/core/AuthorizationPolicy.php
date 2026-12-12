<?php
declare(strict_types=1);

/**
 * Chính sách phân quyền theo đoàn khách (group_id) cho phân hệ Thiên.
 *
 * Quy tắc cốt lõi:
 * - Phạm vi chat và thông báo là `group_id` (đoàn khách), KHÔNG dùng `tour_id`.
 * - Chỉ thành viên có `status = 'active'` trong `group_members` mới có quyền.
 * - Không mặc định đặt tour thành công là được vào đoàn.
 */
final class AuthorizationPolicy
{
    /**
     * Đề xuất chính sách đăng thông báo (tách riêng để nhóm dễ điều chỉnh sau).
     * Trong schema chung `group_members.role` gồm `leader`, `guide`, `member`.
     */
    public const ANNOUNCEMENT_POST_ROLES = ['leader', 'guide'];

    /**
     * Kiểm tra quyền thành viên đang hoạt động trong đoàn.
     *
     * @return array{group_id:int, user_id:int, role:string, status:string, group_name:string}|null
     */
    public static function findActiveMembership(PDO $pdo, int $groupId, int $userId): ?array
    {
        if ($groupId <= 0 || $userId <= 0) {
            return null;
        }

        $sql = "SELECT gm.group_id, gm.user_id, gm.role, gm.status, tg.name AS group_name
                FROM group_members gm
                INNER JOIN tour_groups tg ON tg.id = gm.group_id
                WHERE gm.group_id = :group_id
                  AND gm.user_id = :user_id
                  AND gm.status = 'active'
                LIMIT 1";

        $stmt = $pdo->prepare($sql);
        $stmt->execute([
            ':group_id' => $groupId,
            ':user_id' => $userId,
        ]);
        $row = $stmt->fetch();

        if (!$row) {
            return null;
        }

        return [
            'group_id' => (int) $row['group_id'],
            'user_id' => (int) $row['user_id'],
            'role' => (string) $row['role'],
            'status' => (string) $row['status'],
            'group_name' => (string) $row['group_name'],
        ];
    }

    /**
     * Dùng cho REST API: trả 403 nếu không phải thành viên active của đoàn.
     *
     * @return array{group_id:int, user_id:int, role:string, status:string, group_name:string}
     */
    public static function requireActiveMember(PDO $pdo, int $groupId, int $userId): array
    {
        $membership = self::findActiveMembership($pdo, $groupId, $userId);
        if ($membership === null) {
            Response::error(
                403,
                'FORBIDDEN_GROUP',
                'Bạn không còn quyền truy cập đoàn này hoặc chưa được thêm vào đoàn.'
            );
        }
        return $membership;
    }

    /**
     * Kiểm tra quyền đăng thông báo cập nhật cho đoàn.
     * Chính sách đề xuất: trưởng đoàn (leader), hướng dẫn viên (guide) hoặc quản trị (admin).
     */
    public static function canPostAnnouncement(array $membership): bool
    {
        return in_array($membership['role'], self::ANNOUNCEMENT_POST_ROLES, true);
    }
}

