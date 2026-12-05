<?php
declare(strict_types=1);

use ReticulatingSplines\Feedback\FeedbackStore;

require_once __DIR__ . '/FeedbackStore.php';

function feedback_config(): array
{
    $file = getenv('RS_FEEDBACK_CONFIG') ?: __DIR__ . '/config.php';
    $config = @include $file;
    if (!is_array($config)) {
        throw new RuntimeException('Invalid feedback configuration');
    }
    $directory = realpath($config['private_dir'] ?? '');
    $documentRoot = $_SERVER['DOCUMENT_ROOT'] ?? '';
    $webroot = $documentRoot !== '' ? realpath($documentRoot) : false;
    if ($directory === false || !is_dir($directory) ||
        ($webroot !== false && ($directory === $webroot || str_starts_with($directory, $webroot . DIRECTORY_SEPARATOR))) ||
        !preg_match('/\A[0-9a-f]{64}\z/', $config['secret'] ?? '') ||
        !filter_var($config['inbox_url'] ?? '', FILTER_VALIDATE_URL) ||
        !str_starts_with($config['inbox_url'], 'https://') ||
        str_contains($config['inbox_url'], '?') || str_contains($config['inbox_url'], '#') ||
        empty($config['admin_user']) || empty($config['admin_password_hash'])) {
        throw new RuntimeException('Invalid feedback configuration');
    }
    $config['private_dir'] = $directory;
    umask(0077);
    return $config;
}

function feedback_store(array $config): FeedbackStore
{
    return new FeedbackStore(new PDO('sqlite:' . $config['private_dir'] . '/feedback.sqlite'), $config['secret']);
}

function feedback_local_test(array $config): bool
{
    return PHP_SAPI === 'cli-server' && ($config['allow_local_http'] ?? false) === true &&
        in_array($_SERVER['REMOTE_ADDR'] ?? '', ['127.0.0.1', '::1'], true);
}
