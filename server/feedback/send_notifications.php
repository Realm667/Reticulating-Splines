<?php
declare(strict_types=1);

use ReticulatingSplines\Cloud\SmtpMailer;

if (PHP_SAPI !== 'cli') {
    http_response_code(404);
    exit;
}
require_once __DIR__ . '/bootstrap.php';

$config = feedback_config();
require_once $config['smtp_adapter'];
$lock = fopen($config['private_dir'] . '/mailer.lock', 'c');
if ($lock === false) {
    throw new RuntimeException('Cannot open task lock');
}
if (!flock($lock, LOCK_EX | LOCK_NB)) {
    fclose($lock);
    exit;
}
try {
    $mailer = new SmtpMailer($config['smtp']);
    $result = feedback_store($config)->deliver(
        time(),
        static fn (string $subject, string $body, string $id) => $mailer->sendText('info@realm667.com', $subject, $body, $id),
        $config['inbox_url']
    );
    echo json_encode($result, JSON_THROW_ON_ERROR) . PHP_EOL;
} finally {
    fclose($lock);
}
