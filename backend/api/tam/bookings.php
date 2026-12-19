<?php
declare(strict_types=1);

require_once __DIR__ . '/../../core/tam/Tours.php';

TamRequest::handle(['GET', 'POST'], function (PDO $db, array $body, int $id, string $method) {
    $tours = new TamTours($db);
    return $method === 'GET' ? $tours->history($id) : $tours->book($id, $body);
});
