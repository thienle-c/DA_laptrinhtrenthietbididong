<?php
declare(strict_types=1);

final class WebSocketProtocolError extends RuntimeException {}

final class WebSocketProtocol
{
    public static function handshake(string $header): string
    {
        $badRequest = self::httpError('400 Bad Request');
        $lines = explode("\r\n", $header);
        $request = array_shift($lines);
        if (!preg_match('~^GET /[^\x00-\x20\x7f]* HTTP/1\.1$~D', $request)) {
            return $badRequest;
        }

        $headers = [];
        foreach ($lines as $line) {
            if (!preg_match('/^([!#$%&\x27*+.^_`|~0-9a-z-]+):[ \t]*([^\x00-\x08\x0a-\x1f\x7f]*)$/iD', $line, $match)) {
                return $badRequest;
            }
            $headers[strtolower($match[1])][] = trim($match[2], " \t");
        }
        foreach (['host', 'sec-websocket-key', 'sec-websocket-version'] as $name) {
            if (count($headers[$name] ?? []) !== 1) {
                return $badRequest;
            }
        }
        if (!preg_match('~^(?:\[[0-9a-f:.]+\]|[a-z0-9._-]+)(?::[0-9]+)?$~iD', $headers['host'][0])
            || !self::hasToken($headers['upgrade'] ?? [], 'websocket')
            || !self::hasToken($headers['connection'] ?? [], 'upgrade')
            || isset($headers['transfer-encoding'])
            || (isset($headers['content-length']) && $headers['content-length'] !== ['0'])
        ) {
            return $badRequest;
        }
        if ($headers['sec-websocket-version'][0] !== '13') {
            return self::httpError('426 Upgrade Required', "Sec-WebSocket-Version: 13\r\n");
        }
        $key = $headers['sec-websocket-key'][0];
        $decoded = base64_decode($key, true);
        if ($decoded === false || strlen($decoded) !== 16 || base64_encode($decoded) !== $key) {
            return $badRequest;
        }
        $accept = base64_encode(sha1($key . '258EAFA5-E914-47DA-95CA-C5AB0DC85B11', true));
        return "HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\n"
            . "Connection: Upgrade\r\nSec-WebSocket-Accept: {$accept}\r\n\r\n";
    }

    public static function httpError(string $status, string $headers = ''): string
    {
        return "HTTP/1.1 {$status}\r\n{$headers}Connection: close\r\nContent-Length: 0\r\n\r\n";
    }

    private static function hasToken(array $values, string $token): bool
    {
        foreach (explode(',', strtolower(implode(',', $values))) as $value) {
            if (trim($value, " \t") === $token) {
                return true;
            }
        }
        return false;
    }

    /** Decode one masked client frame, leaving incomplete input in the buffer. */
    public static function decode(string &$buffer, int $maxFrameBytes): ?array
    {
        if (strlen($buffer) < 2) {
            return null;
        }
        $first = ord($buffer[0]);
        $second = ord($buffer[1]);
        $opcode = $first & 0x0f;
        $fin = ($first & 0x80) !== 0;
        $length = $second & 0x7f;
        if (($first & 0x70) !== 0 || ($second & 0x80) === 0
            || !in_array($opcode, [0, 1, 2, 8, 9, 10], true)
            || ($opcode >= 8 && (!$fin || $length > 125))
        ) {
            throw new WebSocketProtocolError('Invalid frame header', 1002);
        }

        $offset = 2;
        if ($length === 126) {
            if (strlen($buffer) < 4) {
                return null;
            }
            $length = unpack('n', substr($buffer, 2, 2))[1];
            $offset = 4;
            if ($length < 126) {
                throw new WebSocketProtocolError('Non-minimal payload length', 1002);
            }
        } elseif ($length === 127) {
            if (strlen($buffer) < 10) {
                return null;
            }
            if ((ord($buffer[2]) & 0x80) !== 0 || substr($buffer, 2, 6) === str_repeat("\0", 6)) {
                throw new WebSocketProtocolError('Invalid 64-bit payload length', 1002);
            }
            // Configuration caps frames at 65535 bytes. Avoid converting untrusted uint64 to int.
            throw new WebSocketProtocolError('Frame too large', 1009);
        }
        if ($length > $maxFrameBytes) {
            throw new WebSocketProtocolError('Frame too large', 1009);
        }
        if (strlen($buffer) < $offset + 4 + $length) {
            return null;
        }
        $mask = substr($buffer, $offset, 4);
        $payload = substr($buffer, $offset + 4, $length);
        $buffer = substr($buffer, $offset + 4 + $length);
        return [
            'opcode' => $opcode,
            'fin' => $fin,
            'payload' => $payload ^ str_repeat($mask, intdiv($length + 3, 4)),
        ];
    }

    public static function validateClose(string $payload): void
    {
        if ($payload === '') {
            return;
        }
        if (strlen($payload) === 1) {
            throw new WebSocketProtocolError('Invalid close payload', 1002);
        }
        $code = unpack('n', $payload)[1];
        if (!in_array($code, [1000, 1001, 1002, 1003, 1007, 1008, 1009, 1010, 1011, 1012, 1013, 1014], true)
            && ($code < 3000 || $code > 4999)
        ) {
            throw new WebSocketProtocolError('Invalid close code', 1002);
        }
        self::validateText(substr($payload, 2));
    }

    public static function validateText(string $payload): void
    {
        if (preg_match('//u', $payload) !== 1) {
            throw new WebSocketProtocolError('Invalid UTF-8', 1007);
        }
    }

    public static function encode(string $payload, int $opcode = 1): string
    {
        $length = strlen($payload);
        $header = chr(0x80 | $opcode);
        if ($length <= 125) {
            return $header . chr($length) . $payload;
        }
        if ($length <= 65535) {
            return $header . chr(126) . pack('n', $length) . $payload;
        }
        return $header . chr(127) . pack('J', $length) . $payload;
    }
}
