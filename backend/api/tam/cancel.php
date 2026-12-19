<?php
declare(strict_types=1);

require_once __DIR__ . '/../../core/tam/Tours.php';

TamRequest::handle(['POST'], fn(PDO $db, array $body, int $id) =>
    (new TamTours($db))->cancel($id, $body));
