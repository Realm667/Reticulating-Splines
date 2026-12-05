<?php
declare(strict_types=1);

namespace ReticulatingSplines\Feedback;

use InvalidArgumentException;
use PDO;
use RuntimeException;
use Throwable;

final class FeedbackStore
{
    /** Base64-encoded screenshot, text and optional diagnostics fit under this cap. */
    public const MAX_REQUEST = 800_000;
    private const MAX_PNG = 512_000;
    public const STATUSES = ['new', 'reviewed', 'duplicate', 'closed'];

    public function __construct(private PDO $db, private string $rateKey)
    {
        $db->setAttribute(PDO::ATTR_ERRMODE, PDO::ERRMODE_EXCEPTION);
        $db->setAttribute(PDO::ATTR_DEFAULT_FETCH_MODE, PDO::FETCH_ASSOC);
        $db->exec('PRAGMA foreign_keys = ON; PRAGMA busy_timeout = 5000; PRAGMA journal_mode = WAL');
        $db->exec(<<<'SQL'
CREATE TABLE IF NOT EXISTS reports (
 id INTEGER PRIMARY KEY,
 token TEXT NOT NULL UNIQUE,
 fingerprint TEXT NOT NULL,
 created INTEGER NOT NULL,
 sender_key TEXT NOT NULL,
 kind TEXT NOT NULL,
 title TEXT NOT NULL,
 body TEXT NOT NULL,
 details TEXT NOT NULL,
 screenshot TEXT NOT NULL,
 status TEXT NOT NULL DEFAULT 'new',
 duplicate_of INTEGER REFERENCES reports(id)
);
CREATE INDEX IF NOT EXISTS report_rate ON reports(sender_key, created);
CREATE INDEX IF NOT EXISTS report_time ON reports(created);
CREATE TABLE IF NOT EXISTS outbox (
 report_id INTEGER PRIMARY KEY REFERENCES reports(id),
 attempts INTEGER NOT NULL DEFAULT 0,
 next_attempt INTEGER NOT NULL,
 sent INTEGER
);
SQL);
    }

    /** Save the report and its notification together. The same token can be safely retried. */
    public function submit(array $input, string $address, int $now): int
    {
        $report = self::validate($input);
        $fingerprint = hash('sha256', json_encode($report, JSON_THROW_ON_ERROR));
        $senderKey = hash_hmac('sha256', $address, $this->rateKey);
        $this->db->exec('BEGIN IMMEDIATE');
        try {
            $stmt = $this->db->prepare('SELECT id, fingerprint FROM reports WHERE token = ?');
            $stmt->execute([$report['token']]);
            $previous = $stmt->fetch();
            if ($previous !== false) {
                if (!hash_equals($previous['fingerprint'], $fingerprint)) {
                    throw new SubmissionError('request_conflict', 409);
                }
                $id = (int) $previous['id'];
            } else {
                $window = $now - 3600;
                $count = $this->db->prepare('SELECT COUNT(*) FROM reports WHERE sender_key = ? AND created > ?');
                $count->execute([$senderKey, $window]);
                $fromSender = (int) $count->fetchColumn();
                $count = $this->db->prepare('SELECT COUNT(*) FROM reports WHERE created > ?');
                $count->execute([$window]);
                if ($fromSender >= 5 || (int) $count->fetchColumn() >= 60) {
                    throw new SubmissionError('rate_limit', 429);
                }
                $stmt = $this->db->prepare(
                    'INSERT INTO reports(token,fingerprint,created,sender_key,kind,title,body,details,screenshot) VALUES (?,?,?,?,?,?,?,?,?)'
                );
                $stmt->execute([$report['token'], $fingerprint, $now, $senderKey, $report['kind'], $report['title'],
                    $report['body'], json_encode($report['details'], JSON_THROW_ON_ERROR), $report['screenshot']]);
                $id = (int) $this->db->lastInsertId();
                $this->db->prepare('INSERT INTO outbox(report_id,next_attempt) VALUES (?,?)')->execute([$id, $now]);
            }
            $this->db->exec('COMMIT');
            return $id;
        } catch (Throwable $error) {
            $this->db->exec('ROLLBACK');
            throw $error;
        }
    }

    public function page(int $before): array
    {
        $stmt = $this->db->prepare(
            'SELECT id, created, kind, title, status FROM reports WHERE id < ? ORDER BY id DESC LIMIT 51'
        );
        $stmt->execute([$before ?: PHP_INT_MAX]);
        return $stmt->fetchAll();
    }

    public function report(int $id): array|false
    {
        $stmt = $this->db->prepare(
            'SELECT reports.*, outbox.sent, outbox.attempts, outbox.next_attempt FROM reports JOIN outbox ON outbox.report_id = reports.id WHERE reports.id = ?'
        );
        $stmt->execute([$id]);
        return $stmt->fetch();
    }

    public function review(int $id, string $status, int $duplicate): void
    {
        if (!in_array($status, self::STATUSES, true)) {
            throw new InvalidArgumentException('Invalid status.');
        }
        // A duplicate refers to an earlier report, so references cannot form a cycle.
        if ($status === 'duplicate' && ($duplicate <= 0 || $duplicate >= $id || !$this->report($duplicate))) {
            throw new InvalidArgumentException('Select an earlier report as the original.');
        }
        $this->db->prepare('UPDATE reports SET status = ?, duplicate_of = ? WHERE id = ?')
            ->execute([$status, $status === 'duplicate' ? $duplicate : null, $id]);
    }

    /** The caller holds the separate worker lock. Do not hold a DB write lock during SMTP. */
    public function deliver(int $now, callable $send, string $inbox): array
    {
        $stmt = $this->db->prepare(
            'SELECT reports.id, reports.kind, reports.title, reports.body, reports.details, outbox.attempts
             FROM outbox JOIN reports ON reports.id = outbox.report_id
             WHERE sent IS NULL AND next_attempt <= ? ORDER BY next_attempt, reports.id LIMIT 20'
        );
        $stmt->execute([$now]);
        $jobs = $stmt->fetchAll();
        $result = ['sent' => 0, 'retry' => 0];
        foreach ($jobs as $job) {
            $number = 'RS-' . $job['id'];
            $kind = $job['kind'] === 'bug' ? 'Fehlermeldung' : 'Funktionsvorschlag';
            $subject = "[Reticulating Splines] $kind $number – " . $job['title'];
            $details = json_decode($job['details'], true, flags: JSON_THROW_ON_ERROR);
            $body = $job['body'] . "\n\nSpielversion: " . $details['version'] . "\n";
            if (isset($details['platform'])) {
                $body .= 'Plattform: ' . $details['platform'] . "\n";
            }
            $body .= "\nPrivater Posteingang: " . $inbox . '?id=' . $job['id'] . "\n";
            try {
                $send($subject, $body, 'feedback-' . $job['id']);
            } catch (RuntimeException) {
                $attempts = (int) $job['attempts'] + 1;
                $delay = 60 * (2 ** min($attempts - 1, 8));
                $this->db->prepare('UPDATE outbox SET attempts = ?, next_attempt = ? WHERE report_id = ?')
                    ->execute([$attempts, $now + $delay, $job['id']]);
                $result['retry']++;
                continue;
            }
            $this->db->prepare('UPDATE outbox SET sent = ? WHERE report_id = ?')->execute([$now, $job['id']]);
            $result['sent']++;
        }
        return $result;
    }

    private static function validate(array $input): array
    {
        $kind = $input['kind'] ?? '';
        if (!in_array($kind, ['bug', 'suggestion'], true) || !is_string($input['token'] ?? null)
            || !preg_match('/\A[a-f0-9]{32}\z/', $input['token'])) {
            throw new SubmissionError('invalid_report', 422);
        }
        $isBug = $kind === 'bug';
        $details = ['version' => self::text($input, 'version', 100, true, true)];
        $screenshot = '';
        if ($isBug) {
            $details['platform'] = self::text($input, 'platform', 60, true, true);
            foreach (['steps' => 4000, 'expected' => 2000, 'diagnostics' => 1200, 'log' => 4096] as $key => $limit) {
                $value = self::text($input, $key, $limit);
                if ($value !== '') {
                    $details[$key] = $value;
                }
            }
            $screenshot = self::text($input, 'screenshot', 4 * (int) ceil(self::MAX_PNG / 3));
            if ($screenshot !== '') {
                $data = base64_decode($screenshot, true);
                $size = $data === false ? false : @getimagesizefromstring($data);
                if ($size === false || strlen($data) > self::MAX_PNG || $size[2] !== IMAGETYPE_PNG
                    || min($size[0], $size[1]) < 1 || max($size[0], $size[1]) > 1200) {
                    throw new SubmissionError('invalid_screenshot', 422);
                }
                $screenshot = base64_encode($data);
            }
        }
        return [
            'kind' => $kind, 'token' => $input['token'],
            'title' => self::text($input, 'title', 400, true, true),
            'body' => self::text($input, 'body', 8000, true),
            'details' => $details, 'screenshot' => $screenshot,
        ];
    }

    private static function text(array $input, string $key, int $limit, bool $required = false, bool $singleLine = false): string
    {
        $value = $input[$key] ?? '';
        if (!is_string($value) || strlen($value) > $limit || !preg_match('//u', $value)
            || preg_match($singleLine ? '/[\x00-\x1f\x7f]/' : '/[\x00-\x08\x0b\x0c\x0e-\x1f\x7f]/', $value)
            || ($required && trim($value) === '')) {
            throw new SubmissionError('invalid_report', 422);
        }
        return trim(str_replace(["\r\n", "\r"], "\n", $value));
    }
}

final class SubmissionError extends RuntimeException
{
    public function __construct(string $reason, public readonly int $httpStatus)
    {
        parent::__construct($reason);
    }
}
