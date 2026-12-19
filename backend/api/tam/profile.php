<?php
declare(strict_types=1);

require_once __DIR__ . '/../../core/tam/Accounts.php';

TamRequest::handle(['GET', 'PUT'], function (PDO $db, array $body, int $id, string $method) {
    $accounts = new TamAccounts($db);
    return ['user' => $method === 'GET' ? $accounts->profile($id) : $accounts->update($id, $body)];
});
