<?php
declare(strict_types=1);

/**
 * Kiểm tra dữ liệu đầu vào phía máy chủ cho chat và thông báo.
 */
final class Validation
{
    public const MAX_CHAT_LENGTH = 1000;
    public const MIN_TITLE_LENGTH = 3;
    public const MAX_TITLE_LENGTH = 150;
    public const MAX_BODY_LENGTH = 3000;
    public const ALLOWED_ANNOUNCEMENT_CATEGORIES = [
        'general',
        'schedule_change',
        'departure',
        'urgent',
    ];

    public static function stringLength(string $text): int
    {
        return function_exists('mb_strlen') ? mb_strlen($text, 'UTF-8') : strlen($text);
    }

    /**
     * @return array{valid:bool, value?:string, error?:string}
     */
    public static function validateChatContent(mixed $rawContent): array
    {
        if (!is_string($rawContent)) {
            return ['valid' => false, 'error' => 'Nội dung tin nhắn phải là chuỗi văn bản.'];
        }

        $trimmed = trim($rawContent);
        $len = self::stringLength($trimmed);
        if ($len === 0) {
            return ['valid' => false, 'error' => 'Tin nhắn không được để trống.'];
        }
        if ($len > self::MAX_CHAT_LENGTH) {
            return [
                'valid' => false,
                'error' => 'Tin nhắn vượt quá giới hạn ' . self::MAX_CHAT_LENGTH . ' ký tự.',
            ];
        }

        return ['valid' => true, 'value' => $trimmed];
    }

    /**
     * @return array{valid:bool, value?:string, error?:string}
     */
    public static function validateClientMsgId(mixed $rawId): array
    {
        if (!is_string($rawId)) {
            return ['valid' => false, 'error' => 'Thiếu mã định danh tin nhắn client_msg_id.'];
        }
        $trimmed = trim($rawId);
        if (!preg_match('/^[A-Za-z0-9_-]{8,64}$/', $trimmed)) {
            return [
                'valid' => false,
                'error' => 'Mã client_msg_id không hợp lệ (cần 8-64 ký tự chữ, số, _ hoặc -).',
            ];
        }
        return ['valid' => true, 'value' => $trimmed];
    }

    /**
     * @return array{valid:bool, title?:string, body?:string, category?:string, error?:string}
     */
    public static function validateAnnouncementInput(array $input): array
    {
        $title = is_string($input['title'] ?? null) ? trim($input['title']) : '';
        $body = is_string($input['body'] ?? null) ? trim($input['body']) : '';
        $rawCategory = $input['category'] ?? 'general';
        $category = is_string($rawCategory) ? trim($rawCategory) : '';

        $titleLen = self::stringLength($title);
        if ($titleLen < self::MIN_TITLE_LENGTH || $titleLen > self::MAX_TITLE_LENGTH) {
            return [
                'valid' => false,
                'error' => 'Tiêu đề thông báo phải từ 3 đến 150 ký tự.',
            ];
        }

        $bodyLen = self::stringLength($body);
        if ($bodyLen === 0 || $bodyLen > self::MAX_BODY_LENGTH) {
            return [
                'valid' => false,
                'error' => 'Nội dung thông báo phải từ 1 đến 3000 ký tự.',
            ];
        }

        if (!in_array($category, self::ALLOWED_ANNOUNCEMENT_CATEGORIES, true)) {
            return [
                'valid' => false,
                'error' => 'Loại thông báo không hợp lệ.',
            ];
        }

        return [
            'valid' => true,
            'title' => $title,
            'body' => $body,
            'category' => $category,
        ];
    }
}

