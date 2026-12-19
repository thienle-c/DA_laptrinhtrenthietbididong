<?php
declare(strict_types=1);

require_once __DIR__ . '/../../core/tam/Accounts.php';

TamRequest::handle(['PUT'], fn(PDO $db, array $body, int $id) =>
    (new TamAccounts($db))->changePassword($id, $body));
