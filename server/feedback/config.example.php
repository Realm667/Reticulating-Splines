<?php
declare(strict_types=1);

return [
    'private_dir' => '/absolute/private/feedback-data',
    'inbox_url' => 'https://rs.realm667.com/feedback/inbox',
    'secret' => '', // bin2hex(random_bytes(32))
    'admin_user' => '',
    'admin_password_hash' => '', // password_hash($password, PASSWORD_DEFAULT)
    'smtp_adapter' => __DIR__ . '/SmtpMailer.php',
    'smtp' => [
        'host' => '',
        'username' => '',
        'password' => '',
        'from' => '',
    ],
];
