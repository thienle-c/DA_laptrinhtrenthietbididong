<?php
declare(strict_types=1);

require_once __DIR__ . '/../websocket/Protocol.php';

function check(bool $condition, string $name): void
{
    if (!$condition) {
        throw new RuntimeException("FAIL: $name");
    }
    echo "PASS: $name\n";
}

function checkFrameRejection(string $buffer, int $expectedCode, string $name): void
{
    try {
        WebSocketProtocol::decode($buffer, 128);
    } catch (WebSocketProtocolError $error) {
        check($error->getCode() === $expectedCode, $name);
        return;
    }
    check(false, $name);
}

$headers = [
    'GET / HTTP/1.1',
    'Host: localhost:8081',
    'Upgrade: WebSocket',
    'Connection: keep-alive, Upgrade',
    'Sec-WebSocket-Version: 13',
    'Sec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==',
];
$response = WebSocketProtocol::handshake(implode("\r\n", $headers));
check(str_starts_with($response, 'HTTP/1.1 101 ')
    && str_contains($response, 'Sec-WebSocket-Accept: s3pPLMBiTxaQ9kYGzzhZRbK+xOo='), 'RFC handshake and accept');

$withoutUpgrade = $headers;
unset($withoutUpgrade[2]);
check(str_starts_with(WebSocketProtocol::handshake(implode("\r\n", $withoutUpgrade)), 'HTTP/1.1 400 '), 'Missing Upgrade');

$oldVersion = $headers;
$oldVersion[4] = 'Sec-WebSocket-Version: 12';
$response = WebSocketProtocol::handshake(implode("\r\n", $oldVersion));
check(str_starts_with($response, 'HTTP/1.1 426 ')
    && str_contains($response, 'Sec-WebSocket-Version: 13'), 'Version negotiation');

$invalidKey = $headers;
$invalidKey[5] = 'Sec-WebSocket-Key: invalid';
check(str_starts_with(WebSocketProtocol::handshake(implode("\r\n", $invalidKey)), 'HTTP/1.1 400 '), 'Invalid key');

// RFC 6455 section 5.7 masked "Hello" example.
$first = hex2bin('818537fa');
$rest = hex2bin('213d7f9f4d5158');
$buffer = $first;
check(WebSocketProtocol::decode($buffer, 16384) === null && $buffer === $first, 'Incomplete masked frame');
$buffer .= $rest . $first . $rest;
$expected = ['opcode' => 1, 'fin' => true, 'payload' => 'Hello'];
check(WebSocketProtocol::decode($buffer, 16384) === $expected
    && WebSocketProtocol::decode($buffer, 16384) === $expected
    && $buffer === '', 'Two buffered frames');
check(bin2hex(WebSocketProtocol::encode('Hello')) === '810548656c6c6f', 'Unmasked server text frame');
checkFrameRejection(WebSocketProtocol::encode('Hello'), 1002, 'Client decoder requires masking');
checkFrameRejection(hex2bin('838000000000'), 1002, 'Reserved opcode rejected');
checkFrameRejection(hex2bin('81fe0081'), 1009, '16-bit size checked before reading payload');
checkFrameRejection(hex2bin('81ff0000000000010000'), 1009, '64-bit size checked before reading payload');
WebSocketProtocol::validateClose(pack('n', 1000));
check(bin2hex(WebSocketProtocol::encode(pack('n', 1000), 8)) === '880203e8', 'Normal close frame');
