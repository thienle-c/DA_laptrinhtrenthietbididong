<?php
declare(strict_types=1);

/** Read the shared itinerary without creating another source of schedule data. */
final class ItineraryRepository
{
    public static function activeGroups(PDO $pdo, int $userId): array
    {
        $stmt = $pdo->prepare(
            "SELECT gm.group_id, g.name AS group_name, gm.role AS member_role
             FROM group_members gm JOIN tour_groups g ON g.id = gm.group_id
             WHERE gm.user_id = ? AND gm.status = 'active'
             ORDER BY gm.group_id"
        );
        $stmt->execute([$userId]);
        return array_map(static fn(array $row): array => [
            'group_id' => (int) $row['group_id'],
            'group_name' => $row['group_name'],
            'member_role' => $row['member_role'],
            'is_active_member' => true,
        ], $stmt->fetchAll());
    }

    public static function items(PDO $pdo, int $groupId, ?int $itemId = null): array
    {
        $sql = "SELECT i.id, i.group_id, i.title, i.description, i.location_name,
                       i.latitude, i.longitude, i.sort_order, i.status,
                       DATE_FORMAT(i.starts_at_utc, '%Y-%m-%dT%H:%i:%sZ') AS starts_at_utc,
                       DATE_FORMAT(i.ends_at_utc, '%Y-%m-%dT%H:%i:%sZ') AS ends_at_utc,
                       DATE_FORMAT(i.updated_at_utc, '%Y-%m-%dT%H:%i:%sZ') AS updated_at_utc
                FROM itinerary_items i WHERE i.group_id = ?";
        $params = [$groupId];
        if ($itemId !== null) {
            $sql .= ' AND i.id = ?';
            $params[] = $itemId;
        }
        $stmt = $pdo->prepare($sql . ' ORDER BY i.starts_at_utc, i.sort_order, i.id');
        $stmt->execute($params);
        return array_map(static fn(array $row): array => [
            'itinerary_item_id' => (int) $row['id'],
            'group_id' => (int) $row['group_id'],
            'title' => $row['title'],
            'description' => $row['description'],
            'location_name' => $row['location_name'],
            'latitude' => $row['latitude'] === null ? null : (float) $row['latitude'],
            'longitude' => $row['longitude'] === null ? null : (float) $row['longitude'],
            'sort_order' => (int) $row['sort_order'],
            'status' => $row['status'],
            'starts_at_utc' => $row['starts_at_utc'],
            'ends_at_utc' => $row['ends_at_utc'],
            'updated_at_utc' => $row['updated_at_utc'],
        ], $stmt->fetchAll());
    }
}
