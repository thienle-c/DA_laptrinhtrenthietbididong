<?php
declare(strict_types=1);

require_once __DIR__ . '/LocationApiException.php';
require_once __DIR__ . '/LocationValidation.php';

/**
 * Tầng truy cập database cho phân hệ GPS & chia sẻ vị trí (Thiện).
 *
 * Thứ tự khóa chuẩn (Canonical Lock Order) cho mọi giao dịch ghi:
 *   1. group_members (group_id, user_id) FOR UPDATE
 *   2. location_shares (group_id, user_id) FOR UPDATE
 *   3. group_locations (group_id, user_id) FOR UPDATE
 *
 * Sử dụng SELECT ... FOR UPDATE rồi INSERT/UPDATE đồng nhất thay cho ON DUPLICATE KEY UPDATE
 * để tránh cập nhật một phần và kiểm soát đồng thời an toàn.
 */
final class LocationRepository
{
    public const MYSQL_ERR_DUP_ENTRY = 1062;
    public const MYSQL_ERR_LOCK_WAIT_TIMEOUT = 1205;
    public const MYSQL_ERR_DEADLOCK = 1213;

    /**
     * Thực thi một giao dịch có thử lại giới hạn khi gặp lỗi tạm thời (1213 deadlock, 1205 lock timeout,
     * hoặc 1062 khi tạo mới location_shares đồng thời). Không thử lại lỗi nghiệp vụ/validation/phân quyền.
     *
     * @template T
     * @param callable():T $operation
     * @return T
     */
    public static function runWithTransactionRetry(
        PDO $pdo,
        callable $operation,
        int $maxAttempts = 3,
        bool $retryOnDuplicateKey = false
    ): mixed {
        $attempts = max(1, $maxAttempts);

        for ($attempt = 1; $attempt <= $attempts; $attempt++) {
            $pdo->beginTransaction();
            try {
                $result = $operation();
                if ($pdo->inTransaction()) {
                    $pdo->commit();
                }
                return $result;
            } catch (LocationApiException $e) {
                if ($pdo->inTransaction()) {
                    $pdo->rollBack();
                }
                throw $e;
            } catch (PDOException $e) {
                if ($pdo->inTransaction()) {
                    $pdo->rollBack();
                }
                $driverCode = (int) ($e->errorInfo[1] ?? 0);
                $isDeadlock = $driverCode === self::MYSQL_ERR_DEADLOCK;
                $isLockTimeout = $driverCode === self::MYSQL_ERR_LOCK_WAIT_TIMEOUT;
                $isDupRace = $retryOnDuplicateKey && $driverCode === self::MYSQL_ERR_DUP_ENTRY;

                if ($isDeadlock || $isLockTimeout || $isDupRace) {
                    if ($attempt < $attempts) {
                        // Phân biệt backoff giữa deadlock (1213) và lock wait timeout (1205).
                        $delayUs = $isDeadlock ? (15000 * $attempt) : ($isLockTimeout ? (30000 * $attempt) : 10000);
                        usleep($delayUs);
                        continue;
                    }
                    throw new LocationApiException(
                        503,
                        'TRANSACTION_RETRY_EXHAUSTED',
                        'Hệ thống đang bận xử lý cập nhật đồng thời. Vui lòng thử lại sau giây lát.'
                    );
                }
                throw $e;
            } catch (Throwable $e) {
                if ($pdo->inTransaction()) {
                    $pdo->rollBack();
                }
                throw $e;
            }
        }

        throw new LocationApiException(
            503,
            'TRANSACTION_RETRY_EXHAUSTED',
            'Hệ thống đang bận xử lý cập nhật đồng thời. Vui lòng thử lại sau giây lát.'
        );
    }

    /**
     * API 01: Lấy trạng thái chia sẻ vị trí hiện tại của chính người dùng trong đoàn.
     *
     * @return array{group_id:int, is_enabled:bool, consent_version:int, consent_updated_at_utc:?string}
     */
    public static function getSharingState(PDO $pdo, int $groupId, int $userId): array
    {
        self::requireActiveGroupMember($pdo, $groupId, $userId, false);

        $stmt = $pdo->prepare(
            "SELECT is_enabled, consent_version, state_revision, consent_updated_at_utc
             FROM location_shares
             WHERE group_id = :group_id AND user_id = :user_id
             LIMIT 1"
        );
        $stmt->execute([':group_id' => $groupId, ':user_id' => $userId]);
        $row = $stmt->fetch();

        if ($row === false) {
            return [
                'group_id' => $groupId,
                'is_enabled' => false,
                'consent_version' => 0,
                'state_revision' => 0,
                'consent_updated_at_utc' => null,
            ];
        }

        return [
            'group_id' => $groupId,
            'is_enabled' => ((int) $row['is_enabled']) === 1,
            'consent_version' => (int) $row['consent_version'],
            'state_revision' => (int) $row['state_revision'],
            'consent_updated_at_utc' => LocationValidation::formatMysqlUtcToIso(
                (string) $row['consent_updated_at_utc']
            ),
        ];
    }

    /**
     * API 02: Bật hoặc tắt chia sẻ vị trí của chính người dùng trong đoàn.
     *
     * Hỗ trợ kiểm soát xung đột lạc quan `expected_state_revision` khi bật chia sẻ (FIX 08.1):
     * - Thao tác tắt (`$enabled === false`) luôn được ưu tiên quyền riêng tư và tăng `state_revision`.
     * - Thao tác bật (`$enabled === true`) mang `expected_state_revision` cũ sẽ bị từ chối với HTTP 409
     *   `SHARING_STATE_CONFLICT` nếu máy chủ đã chuyển trạng thái mới hơn (ví dụ đã tắt hoặc từ thiết bị khác).
     *
     * @return array{group_id:int, is_enabled:bool, consent_version:int, state_revision:int, consent_updated_at_utc:string}
     */
    public static function setSharingEnabled(
        PDO $pdo,
        int $groupId,
        int $userId,
        bool $enabled,
        int $maxAttempts = 3,
        ?int $expectedStateRevision = null
    ): array {
        // FIX 08.1.1: Không cho phép gọi trực tiếp repository để bỏ qua kiểm tra revision khi bật.
        if ($enabled && ($expectedStateRevision === null || $expectedStateRevision < 0)) {
            throw new LocationApiException(
                400,
                'INVALID_REQUEST',
                'Thiếu hoặc không hợp lệ trường bắt buộc expected_state_revision khi bật chia sẻ vị trí.'
            );
        }

        return self::runWithTransactionRetry(
            $pdo,
            static function () use ($pdo, $groupId, $userId, $enabled, $expectedStateRevision): array {
                // Bước 1: Khóa group_members + xác thực đoàn/tài khoản/thành viên active.
                self::requireActiveGroupMember($pdo, $groupId, $userId, true);

                // Bước 2: Khóa location_shares.
                $lsStmt = $pdo->prepare(
                    "SELECT is_enabled, consent_version, state_revision, consent_updated_at_utc
                     FROM location_shares
                     WHERE group_id = :group_id AND user_id = :user_id
                     FOR UPDATE"
                );
                $lsStmt->execute([':group_id' => $groupId, ':user_id' => $userId]);
                $row = $lsStmt->fetch();
                $currentRev = $row === false ? 0 : (int) $row['state_revision'];

                if ($enabled) {
                    if ($currentRev !== $expectedStateRevision) {
                        throw new LocationApiException(
                            409,
                            'SHARING_STATE_CONFLICT',
                            'Trạng thái chia sẻ vị trí đã thay đổi. Vui lòng đồng bộ lại trước khi bật.'
                        );
                    }
                    if ($row === false) {
                        $ins = $pdo->prepare(
                            "INSERT INTO location_shares (
                               group_id, user_id, is_enabled, consent_version, state_revision, consent_updated_at_utc
                             ) VALUES (:group_id, :user_id, 1, 1, 1, UTC_TIMESTAMP(3))"
                        );
                        $ins->execute([':group_id' => $groupId, ':user_id' => $userId]);
                    } elseif (((int) $row['is_enabled']) === 0) {
                        $upd = $pdo->prepare(
                            "UPDATE location_shares
                             SET is_enabled = 1,
                                 consent_version = consent_version + 1,
                                 state_revision = state_revision + 1,
                                 consent_updated_at_utc = UTC_TIMESTAMP(3)
                             WHERE group_id = :group_id AND user_id = :user_id"
                        );
                        $upd->execute([':group_id' => $groupId, ':user_id' => $userId]);

                        // Bước 3: Xóa phòng ngừa tọa độ cũ trước khi phiên mới bắt đầu.
                        $del = $pdo->prepare(
                            "DELETE FROM group_locations WHERE group_id = :group_id AND user_id = :user_id"
                        );
                        $del->execute([':group_id' => $groupId, ':user_id' => $userId]);
                    }
                    // Nếu đang bật (is_enabled == 1): idempotent no-op, giữ nguyên phiên hiện tại.
                } else {
                    if ($row === false) {
                        // Tăng state_revision lên 1 để chặn request bật cũ (expected=0) đến muộn.
                        $ins = $pdo->prepare(
                            "INSERT INTO location_shares (
                               group_id, user_id, is_enabled, consent_version, state_revision, consent_updated_at_utc
                             ) VALUES (:group_id, :user_id, 0, 0, 1, UTC_TIMESTAMP(3))"
                        );
                        $ins->execute([':group_id' => $groupId, ':user_id' => $userId]);
                    } elseif (((int) $row['is_enabled']) === 1) {
                        $upd = $pdo->prepare(
                            "UPDATE location_shares
                             SET is_enabled = 0,
                                 state_revision = state_revision + 1,
                                 consent_updated_at_utc = UTC_TIMESTAMP(3)
                             WHERE group_id = :group_id AND user_id = :user_id"
                        );
                        $upd->execute([':group_id' => $groupId, ':user_id' => $userId]);
                    } else {
                        // Tắt lặp lại khi đang tắt: tăng state_revision để vô hiệu mọi enable đang chờ.
                        $upd = $pdo->prepare(
                            "UPDATE location_shares
                             SET state_revision = state_revision + 1,
                                 consent_updated_at_utc = UTC_TIMESTAMP(3)
                             WHERE group_id = :group_id AND user_id = :user_id"
                        );
                        $upd->execute([':group_id' => $groupId, ':user_id' => $userId]);
                    }

                    // Bước 3: Xóa ngay tọa độ hiện tại trong cùng transaction.
                    $del = $pdo->prepare(
                        "DELETE FROM group_locations WHERE group_id = :group_id AND user_id = :user_id"
                    );
                    $del->execute([':group_id' => $groupId, ':user_id' => $userId]);

                    // Bước 4: Đưa sự kiện thu hồi vào transactional outbox (chỉ phát sau khi commit).
                    $revokedVersion = $row === false ? 0 : (int) $row['consent_version'];
                    self::enqueueOutboxEvent($pdo, $groupId, $userId, 'revoked', $revokedVersion);
                }

                $lsStmt->execute([':group_id' => $groupId, ':user_id' => $userId]);
                $final = $lsStmt->fetch();

                return [
                    'group_id' => $groupId,
                    'is_enabled' => ((int) $final['is_enabled']) === 1,
                    'consent_version' => (int) $final['consent_version'],
                    'state_revision' => (int) $final['state_revision'],
                    'consent_updated_at_utc' => LocationValidation::formatMysqlUtcToIso(
                        (string) $final['consent_updated_at_utc']
                    ) ?? '',
                ];
            },
            $maxAttempts,
            true
        );
    }

    /**
     * API 03: Gửi/cập nhật vị trí GPS mới nhất của chính người dùng trong đoàn.
     *
     * @return array{
     *   status:string,
     *   group_id:int,
     *   user_id:int,
     *   consent_version:int,
     *   latitude:float,
     *   longitude:float,
     *   accuracy_m:?float,
     *   captured_at_utc:string,
     *   received_at_utc:string
     * }
     */
    public static function upsertMyLocation(
        PDO $pdo,
        int $groupId,
        int $userId,
        int $expectedConsentVersion,
        float $latitude,
        float $longitude,
        ?float $accuracyM,
        string $capturedAtMysql,
        int $maxAttempts = 3
    ): array {
        return self::runWithTransactionRetry(
            $pdo,
            static function () use (
                $pdo,
                $groupId,
                $userId,
                $expectedConsentVersion,
                $latitude,
                $longitude,
                $accuracyM,
                $capturedAtMysql
            ): array {
                // Bước 1: Khóa group_members + xác thực đoàn/tài khoản/thành viên active.
                self::requireActiveGroupMember($pdo, $groupId, $userId, true);

                // Bước 2: Khóa location_shares + xác thực bật chia sẻ và đúng phiên chia sẻ.
                $lsStmt = $pdo->prepare(
                    "SELECT is_enabled, consent_version, consent_updated_at_utc
                     FROM location_shares
                     WHERE group_id = :group_id AND user_id = :user_id
                     FOR UPDATE"
                );
                $lsStmt->execute([':group_id' => $groupId, ':user_id' => $userId]);
                $share = $lsStmt->fetch();

                if ($share === false || ((int) $share['is_enabled']) !== 1) {
                    throw new LocationApiException(
                        409,
                        'LOCATION_SHARING_DISABLED',
                        'Chia sẻ vị trí đang tắt trong đoàn này.'
                    );
                }

                $activeVersion = (int) $share['consent_version'];
                if ($activeVersion !== $expectedConsentVersion) {
                    throw new LocationApiException(
                        409,
                        'CONSENT_VERSION_MISMATCH',
                        'Phiên chia sẻ vị trí đã thay đổi. Vui lòng đồng bộ lại trạng thái chia sẻ.'
                    );
                }

                $consentUpdatedAt = (string) $share['consent_updated_at_utc'];
                if ($capturedAtMysql < $consentUpdatedAt) {
                    throw new LocationApiException(
                        409,
                        'CONSENT_VERSION_MISMATCH',
                        'Tọa độ GPS được chụp trước thời điểm bật phiên chia sẻ hiện tại.'
                    );
                }

                // Bước 3: Khóa group_locations hiện tại (nếu có).
                $locStmt = $pdo->prepare(
                    "SELECT consent_version, latitude, longitude, accuracy_m, captured_at_utc, received_at_utc
                     FROM group_locations
                     WHERE group_id = :group_id AND user_id = :user_id
                     FOR UPDATE"
                );
                $locStmt->execute([':group_id' => $groupId, ':user_id' => $userId]);
                $existing = $locStmt->fetch();

                $latStr = number_format($latitude, 7, '.', '');
                $lngStr = number_format($longitude, 7, '.', '');
                $accStr = $accuracyM === null ? null : number_format($accuracyM, 2, '.', '');

                if ($existing === false) {
                    $ins = $pdo->prepare(
                        "INSERT INTO group_locations (
                           group_id, user_id, consent_version, latitude, longitude, accuracy_m, captured_at_utc, received_at_utc
                         ) VALUES (
                           :group_id, :user_id, :consent_version, :latitude, :longitude, :accuracy_m, :captured_at_utc, UTC_TIMESTAMP(3)
                         )"
                    );
                    $ins->execute([
                        ':group_id' => $groupId,
                        ':user_id' => $userId,
                        ':consent_version' => $expectedConsentVersion,
                        ':latitude' => $latStr,
                        ':longitude' => $lngStr,
                        ':accuracy_m' => $accStr,
                        ':captured_at_utc' => $capturedAtMysql,
                    ]);
                    $status = 'updated';
                } else {
                    $existingVer = (int) $existing['consent_version'];
                    $existingCap = (string) $existing['captured_at_utc'];

                    if ($expectedConsentVersion < $existingVer) {
                        throw new LocationApiException(
                            409,
                            'CONSENT_VERSION_MISMATCH',
                            'Không thể ghi đè tọa độ bằng phiên chia sẻ cũ.'
                        );
                    }

                    if ($expectedConsentVersion > $existingVer || $capturedAtMysql > $existingCap) {
                        $upd = $pdo->prepare(
                            "UPDATE group_locations
                             SET consent_version = :consent_version,
                                 latitude = :latitude,
                                 longitude = :longitude,
                                 accuracy_m = :accuracy_m,
                                 captured_at_utc = :captured_at_utc,
                                 received_at_utc = UTC_TIMESTAMP(3)
                             WHERE group_id = :group_id AND user_id = :user_id"
                        );
                        $upd->execute([
                            ':consent_version' => $expectedConsentVersion,
                            ':latitude' => $latStr,
                            ':longitude' => $lngStr,
                            ':accuracy_m' => $accStr,
                            ':captured_at_utc' => $capturedAtMysql,
                            ':group_id' => $groupId,
                            ':user_id' => $userId,
                        ]);
                        $status = 'updated';
                    } else {
                        // Cùng phiên và gói cũ/trùng timestamp: bỏ qua, không làm mới received_at_utc.
                        $status = 'ignored_stale_or_duplicate';
                    }
                }

                if ($status === 'updated') {
                    // Bước 4: Đưa sự kiện cập nhật vào transactional outbox (chỉ khi thực sự cập nhật).
                    self::enqueueOutboxEvent($pdo, $groupId, $userId, 'updated', $expectedConsentVersion);
                }

                $locStmt->execute([':group_id' => $groupId, ':user_id' => $userId]);
                $saved = $locStmt->fetch();

                return [
                    'status' => $status,
                    'group_id' => $groupId,
                    'user_id' => $userId,
                    'consent_version' => (int) $saved['consent_version'],
                    'latitude' => (float) $saved['latitude'],
                    'longitude' => (float) $saved['longitude'],
                    'accuracy_m' => $saved['accuracy_m'] === null ? null : (float) $saved['accuracy_m'],
                    'captured_at_utc' => LocationValidation::formatMysqlUtcToIso((string) $saved['captured_at_utc']) ?? '',
                    'received_at_utc' => LocationValidation::formatMysqlUtcToIso((string) $saved['received_at_utc']) ?? '',
                ];
            },
            $maxAttempts,
            false
        );
    }

    /**
     * API 04: Lấy danh sách vị trí trực tiếp hợp lệ trong đoàn (trưởng đoàn trước, rồi guide, member).
     *
     * @return array{
     *   group_id:int,
     *   server_time_utc:string,
     *   location_ttl_seconds:int,
     *   locations:list<array<string, mixed>>
     * }
     */
    public static function listGroupLocations(
        PDO $pdo,
        int $groupId,
        int $userId,
        int $ttlSeconds,
        int $maxFutureSkewSeconds
    ): array {
        // Đọc trong cùng một snapshot transaction (REPEATABLE READ) và kiểm tra quyền người xem
        // trực tiếp trong cùng câu truy vấn vị trí để tránh chênh lệch quyền giữa hai bước.
        $startedTx = !$pdo->inTransaction();
        if ($startedTx) {
            $pdo->beginTransaction();
        }
        try {
            self::requireActiveGroupMember($pdo, $groupId, $userId, false);

            $serverTimeRaw = (string) $pdo->query("SELECT DATE_FORMAT(UTC_TIMESTAMP(3), '%Y-%m-%d %H:%i:%s.%f')")->fetchColumn();
            $serverTimeIso = LocationValidation::formatMysqlUtcToIso(substr($serverTimeRaw, 0, 23)) ?? '';

            $stmt = $pdo->prepare(
                "SELECT gm.user_id,
                        u.full_name AS display_name,
                        gm.role,
                        gl.consent_version,
                        gl.latitude,
                        gl.longitude,
                        gl.accuracy_m,
                        gl.captured_at_utc,
                        gl.received_at_utc
                 FROM location_shares ls
                 INNER JOIN group_members gm
                   ON gm.group_id = ls.group_id AND gm.user_id = ls.user_id
                 INNER JOIN tour_groups tg
                   ON tg.id = gm.group_id
                 INNER JOIN users u
                   ON u.id = gm.user_id
                 INNER JOIN group_locations gl
                   ON gl.group_id = ls.group_id AND gl.user_id = ls.user_id
                 INNER JOIN group_members viewer_gm
                   ON viewer_gm.group_id = tg.id
                  AND viewer_gm.user_id = :viewer_user_id
                  AND viewer_gm.status = 'active'
                 INNER JOIN users viewer_u
                   ON viewer_u.id = viewer_gm.user_id
                  AND viewer_u.status = 'active'
                 WHERE ls.group_id = :group_id
                   AND ls.is_enabled = 1
                   AND gm.status = 'active'
                   AND tg.status = 'active'
                   AND u.status = 'active'
                   AND gl.consent_version = ls.consent_version
                   AND gl.captured_at_utc >= ls.consent_updated_at_utc
                   AND gl.received_at_utc >= ls.consent_updated_at_utc
                   AND gl.received_at_utc >= UTC_TIMESTAMP(3) - INTERVAL :ttl_received SECOND
                   AND gl.captured_at_utc >= UTC_TIMESTAMP(3) - INTERVAL :ttl_captured SECOND
                   AND gl.captured_at_utc <= UTC_TIMESTAMP(3) + INTERVAL :max_future_skew SECOND
                 ORDER BY FIELD(gm.role, 'leader', 'guide', 'member'), gl.received_at_utc DESC"
            );
            $stmt->execute([
                ':viewer_user_id' => $userId,
                ':group_id' => $groupId,
                ':ttl_received' => $ttlSeconds,
                ':ttl_captured' => $ttlSeconds,
                ':max_future_skew' => $maxFutureSkewSeconds,
            ]);

            $locations = [];
            foreach ($stmt->fetchAll() as $row) {
                $locations[] = [
                    'user_id' => (int) $row['user_id'],
                    'display_name' => (string) $row['display_name'],
                    'role' => (string) $row['role'],
                    'consent_version' => (int) $row['consent_version'],
                    'latitude' => (float) $row['latitude'],
                    'longitude' => (float) $row['longitude'],
                    'accuracy_m' => $row['accuracy_m'] === null ? null : (float) $row['accuracy_m'],
                    'captured_at_utc' => LocationValidation::formatMysqlUtcToIso((string) $row['captured_at_utc']) ?? '',
                    'received_at_utc' => LocationValidation::formatMysqlUtcToIso((string) $row['received_at_utc']) ?? '',
                ];
            }

            if ($startedTx && $pdo->inTransaction()) {
                $pdo->commit();
            }

            return [
                'group_id' => $groupId,
                'server_time_utc' => $serverTimeIso,
                'location_ttl_seconds' => $ttlSeconds,
                'locations' => $locations,
            ];
        } catch (Throwable $e) {
            if ($startedTx && $pdo->inTransaction()) {
                $pdo->rollBack();
            }
            throw $e;
        }
    }

    /**
     * Hàm hỗ trợ sẵn để tích hợp vào luồng rời đoàn / xóa thành viên của Thuận trong cùng transaction.
     * Chưa tự gắn vào mã của Thuận ở Prompt 03.
     */
    public static function revokeSharingInsideTransaction(PDO $pdo, int $groupId, int $userId): void
    {
        $lsStmt = $pdo->prepare(
            "SELECT is_enabled, consent_version FROM location_shares WHERE group_id = :group_id AND user_id = :user_id FOR UPDATE"
        );
        $lsStmt->execute([':group_id' => $groupId, ':user_id' => $userId]);
        $shareRow = $lsStmt->fetch();
        $revokedVersion = 0;
        if ($shareRow !== false) {
            $revokedVersion = (int) $shareRow['consent_version'];
            $upd = $pdo->prepare(
                "UPDATE location_shares
                 SET is_enabled = 0,
                     state_revision = state_revision + 1,
                     consent_updated_at_utc = UTC_TIMESTAMP(3)
                 WHERE group_id = :group_id AND user_id = :user_id"
            );
            $upd->execute([':group_id' => $groupId, ':user_id' => $userId]);
        } else {
            // FIX 08.1.6: Nếu chưa có bản ghi location_shares, tạo dòng tắt với state_revision=1
            // để vô hiệu hóa mọi request bật cũ (expected_state_revision=0) dù thành viên tham gia lại.
            $ins = $pdo->prepare(
                "INSERT INTO location_shares (
                   group_id, user_id, is_enabled, consent_version, state_revision, consent_updated_at_utc
                 ) VALUES (:group_id, :user_id, 0, 0, 1, UTC_TIMESTAMP(3))"
            );
            $ins->execute([':group_id' => $groupId, ':user_id' => $userId]);
        }

        $del = $pdo->prepare("DELETE FROM group_locations WHERE group_id = :group_id AND user_id = :user_id");
        $del->execute([':group_id' => $groupId, ':user_id' => $userId]);

        self::enqueueOutboxEvent($pdo, $groupId, $userId, 'revoked', $revokedVersion);
    }

    /**
     * Đưa sự kiện GPS (chỉ tham chiếu + phiên, KHÔNG lưu tọa độ) vào bảng coalescing outbox
     * trong cùng transaction MySQL. Tối đa 1 dòng/thành viên/đoàn, `event_seq` luôn tăng đơn điệu.
     */
    private static function enqueueOutboxEvent(
        PDO $pdo,
        int $groupId,
        int $userId,
        string $eventType,
        int $consentVersion
    ): void {
        try {
            $del = $pdo->prepare(
                'DELETE FROM location_ws_outbox WHERE group_id = :group_id AND user_id = :user_id'
            );
            $del->execute([':group_id' => $groupId, ':user_id' => $userId]);

            $ins = $pdo->prepare(
                'INSERT INTO location_ws_outbox (group_id, user_id, event_type, consent_version, updated_at_utc)
                 VALUES (:group_id, :user_id, :event_type, :consent_version, UTC_TIMESTAMP(3))'
            );
            $ins->execute([
                ':group_id' => $groupId,
                ':user_id' => $userId,
                ':event_type' => $eventType,
                ':consent_version' => $consentVersion,
            ]);
        } catch (PDOException $e) {
            // Tương thích ngược nếu môi trường kiểm thử cũ chưa áp dụng Migration 006.
            if ($e->getCode() === '42S02') {
                return;
            }
            throw $e;
        }
    }

    /**
     * Xác thực thành viên, đoàn và tài khoản đều đang active.
     * Không tiết lộ đoàn có tồn tại hay không cho người ngoài đoàn (trả 403 GROUP_ACCESS_DENIED).
     *
     * @return array{group_id:int, user_id:int, role:string}
     */
    private static function requireActiveGroupMember(
        PDO $pdo,
        int $groupId,
        int $userId,
        bool $forUpdate
    ): array {
        $sql = "SELECT gm.group_id, gm.user_id, gm.role,
                       gm.status AS member_status,
                       tg.status AS group_status,
                       u.status AS user_status
                FROM group_members gm
                INNER JOIN tour_groups tg ON tg.id = gm.group_id
                INNER JOIN users u ON u.id = gm.user_id
                WHERE gm.group_id = :group_id AND gm.user_id = :user_id
                LIMIT 1" . ($forUpdate ? ' FOR UPDATE' : '');

        $stmt = $pdo->prepare($sql);
        $stmt->execute([':group_id' => $groupId, ':user_id' => $userId]);
        $row = $stmt->fetch();

        if (
            $row === false
            || $row['member_status'] !== 'active'
            || $row['group_status'] !== 'active'
            || $row['user_status'] !== 'active'
        ) {
            throw new LocationApiException(
                403,
                'GROUP_ACCESS_DENIED',
                'Bạn không có quyền truy cập đoàn này hoặc đoàn không còn hoạt động.'
            );
        }

        return [
            'group_id' => (int) $row['group_id'],
            'user_id' => (int) $row['user_id'],
            'role' => (string) $row['role'],
        ];
    }
}
