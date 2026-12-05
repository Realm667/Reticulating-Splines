<?php
declare(strict_types=1);

use ReticulatingSplines\Feedback\FeedbackStore;
use ReticulatingSplines\Feedback\SubmissionError;

header('Cache-Control: no-store');
header('X-Content-Type-Options: nosniff');
header('Referrer-Policy: no-referrer');

function feedback_json(int $status, array $response): never
{
    http_response_code($status);
    header('Content-Type: application/json; charset=utf-8');
    echo json_encode($response, JSON_THROW_ON_ERROR);
    exit;
}

try {
    require_once (getenv('RS_FEEDBACK_BOOTSTRAP') ?: dirname(__DIR__) . '/bootstrap.php');
    $config = feedback_config();
    if (!in_array($_SERVER['HTTPS'] ?? '', ['1', 'on'], true) && !feedback_local_test($config)) {
        feedback_json(400, ['error' => 'https_required']);
    }
    $path = parse_url($_SERVER['REQUEST_URI'] ?? '', PHP_URL_PATH);
    if ($path === '/feedback/inbox') {
        require __DIR__ . '/inbox.php';
        exit;
    }
    if ($path !== '/feedback/api/v1/reports') {
        feedback_json(404, ['error' => 'not_found']);
    }
    if ($_SERVER['REQUEST_METHOD'] !== 'POST') {
        header('Allow: POST');
        feedback_json(405, ['error' => 'method_not_allowed']);
    }
    if (strtolower(trim(explode(';', $_SERVER['CONTENT_TYPE'] ?? '')[0])) !== 'application/json') {
        feedback_json(415, ['error' => 'json_required']);
    }
    $body = file_get_contents('php://input', false, null, 0, FeedbackStore::MAX_REQUEST + 1);
    if ($body === false || strlen($body) > FeedbackStore::MAX_REQUEST) {
        feedback_json(413, ['error' => 'too_large']);
    }
    $input = json_decode($body, true, depth: 8);
    if (!is_array($input)) {
        feedback_json(422, ['error' => 'invalid_report']);
    }
    $id = feedback_store($config)->submit($input, $_SERVER['REMOTE_ADDR'] ?? '', time());
    feedback_json(201, ['report' => 'RS-' . $id]);
} catch (SubmissionError $error) {
    feedback_json($error->httpStatus, ['error' => $error->getMessage()]);
} catch (Throwable) {
    feedback_json(503, ['error' => 'unavailable']);
}
