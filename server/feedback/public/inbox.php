<?php
declare(strict_types=1);

use ReticulatingSplines\Feedback\FeedbackStore;

if (!isset($config)) {
    http_response_code(404);
    exit;
}
$user = (string) ($_SERVER['PHP_AUTH_USER'] ?? '');
$password = (string) ($_SERVER['PHP_AUTH_PW'] ?? '');
$correctPassword = password_verify($password, $config['admin_password_hash']);
if (!hash_equals($config['admin_user'], $user) || !$correctPassword) {
    header('WWW-Authenticate: Basic realm="Reticulating Splines Feedback", charset="UTF-8"');
    feedback_json(401, ['error' => 'authentication_required']);
}

function feedback_h(string|int $text): string
{
    return htmlspecialchars((string) $text, ENT_QUOTES | ENT_SUBSTITUTE, 'UTF-8');
}

function inbox_id(array $values, string $key): int
{
    $value = $values[$key] ?? '';
    return is_string($value) && ctype_digit($value) ? (int) $value : 0;
}

$store = feedback_store($config);
$method = $_SERVER['REQUEST_METHOD'];
if (!in_array($method, ['GET', 'POST'], true)) {
    header('Allow: GET, POST');
    feedback_json(405, ['error' => 'method_not_allowed']);
}
header("Content-Security-Policy: default-src 'none'; img-src 'self'; style-src 'unsafe-inline'; frame-ancestors 'none'; form-action 'self'; base-uri 'none'");
if ($method === 'GET' && isset($_GET['image'])) {
    $report = $store->report(inbox_id($_GET, 'image'));
    if ($report === false || $report['screenshot'] === '') {
        feedback_json(404, ['error' => 'not_found']);
    }
    header('Content-Type: image/png');
    echo base64_decode($report['screenshot'], true);
    exit;
}

$id = $method === 'POST' ? inbox_id($_POST, 'id') : inbox_id($_GET, 'id');
$csrf = hash_hmac('sha256', "review:$id", $config['secret']);
$report = $id ? $store->report($id) : false;
$notice = '';
if ($method === 'POST') {
    if (!$report || !hash_equals($csrf, is_string($_POST['csrf'] ?? null) ? $_POST['csrf'] : '')) {
        feedback_json(403, ['error' => 'invalid_review']);
    }
    try {
        $status = is_string($_POST['status'] ?? null) ? $_POST['status'] : '';
        $store->review($id, $status, inbox_id($_POST, 'duplicate'));
        header('Location: /feedback/inbox?id=' . $id, true, 303);
        exit;
    } catch (InvalidArgumentException $error) {
        $notice = $error->getMessage();
    }
}
if ($id && !$report) {
    feedback_json(404, ['error' => 'not_found']);
}

header('Content-Type: text/html; charset=utf-8');
$kinds = ['bug' => 'Bug report', 'suggestion' => 'Feature suggestion'];
?>
<!doctype html>
<html lang="en">
<meta charset="UTF-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>Feedback inbox · Reticulating Splines</title>
<style>
:root { color-scheme: dark; font: 16px/1.5 system-ui, sans-serif; background: #202731; color: #eef2f5; }
body { margin: 3rem auto; padding: 0 1.2rem; max-width: 62rem; }
a { color: #d7ed9f; } h1, h2 { line-height: 1.2; } main { display: grid; gap: 1.2rem; }
section, li { background: #2b3541; padding: 1rem 1.2rem; border-radius: .45rem; }
ul { padding: 0; list-style: none; display: grid; gap: .55rem; }
small, .meta { color: #c9d4df; } p { margin: .45rem 0; }
pre { margin: .4rem 0 1rem; white-space: pre-wrap; overflow-wrap: anywhere; font: inherit; }
img { max-width: 100%; } input, select, button { margin: .35rem; padding: .3rem .5rem; font: inherit; }
</style>
<h1>Feedback inbox</h1>
<main>
<?php if ($report): ?>
<a href="/feedback/inbox">All reports</a>
<section>
    <p class="meta">RS-<?= $id ?> · <?= feedback_h($kinds[$report['kind']]) ?>
        · <?= feedback_h(gmdate('Y-m-d H:i', (int) $report['created'])) ?> UTC</p>
    <h2><?= feedback_h($report['title']) ?></h2>
    <pre><?= feedback_h($report['body']) ?></pre>
    <?php
    $captions = ['version' => 'Game version', 'platform' => 'Platform', 'steps' => 'Steps to reproduce',
        'expected' => 'Expected result', 'diagnostics' => 'Graphics diagnostics', 'log' => 'Log excerpt'];
    foreach (json_decode($report['details'], true, flags: JSON_THROW_ON_ERROR) as $key => $value): ?>
        <strong><?= feedback_h($captions[$key]) ?></strong><pre><?= feedback_h($value) ?></pre>
    <?php endforeach; ?>
    <?php if ($report['screenshot'] !== ''): ?>
        <p><a href="?image=<?= $id ?>"><img src="?image=<?= $id ?>" alt="Screenshot attached to the report"></a></p>
    <?php endif; ?>
</section>
<section>
    <h2>Review</h2>
    <?php if ($notice !== ''): ?><p role="alert"><?= feedback_h($notice) ?></p><?php endif; ?>
    <form method="post" action="/feedback/inbox">
        <input type="hidden" name="id" value="<?= $id ?>">
        <input type="hidden" name="csrf" value="<?= feedback_h($csrf) ?>">
        <label>Status <select name="status">
            <?php foreach (FeedbackStore::STATUSES as $status): ?>
                <option<?= $report['status'] === $status ? ' selected' : '' ?>><?= feedback_h($status) ?></option>
            <?php endforeach; ?>
        </select></label>
        <label>Original report number <input type="number" name="duplicate" min="1" value="<?= feedback_h($report['duplicate_of'] ?? '') ?>"></label>
        <button>Save</button>
    </form>
    <?php if ($report['duplicate_of'] !== null): ?>
        <p>Original <a href="?id=<?= (int) $report['duplicate_of'] ?>">RS-<?= (int) $report['duplicate_of'] ?></a></p>
    <?php endif; ?>
    <p>Email <?= $report['sent'] !== null ? 'accepted by SMTP' : 'queued' ?> · <?= (int) $report['attempts'] ?> failed attempts</p>
</section>
<?php else:
    $rows = $store->page(inbox_id($_GET, 'before'));
    $more = count($rows) > 50;
    if ($more) {
        array_pop($rows);
    }
    if (!$rows): ?><p>There are no reports on this page.</p><?php endif; ?>
    <ul>
    <?php foreach ($rows as $item): ?>
        <li><a href="?id=<?= (int) $item['id'] ?>"><?= feedback_h($item['title']) ?></a><br>
            <small>RS-<?= (int) $item['id'] ?> · <?= feedback_h($kinds[$item['kind']]) ?>
                · <?= feedback_h($item['status']) ?> · <?= feedback_h(gmdate('Y-m-d', (int) $item['created'])) ?></small></li>
    <?php endforeach; ?>
    </ul>
    <?php if ($more): ?><a href="?before=<?= (int) end($rows)['id'] ?>">Older reports</a><?php endif; ?>
<?php endif; ?>
</main>
