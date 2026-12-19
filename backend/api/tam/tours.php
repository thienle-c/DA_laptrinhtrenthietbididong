<?php
declare(strict_types=1);

require_once __DIR__ . '/../../core/tam/Tours.php';

TamRequest::handle(['GET'], fn(PDO $db, array $query, int $id) =>
    (new TamTours($db))->search($id, $query));
