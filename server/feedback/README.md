# In-game feedback

The game submits a bug report or feature suggestion to HTTPS POST
/feedback/api/v1/reports. The response is a receipt of durable storage.
The matching notification is accepted asynchronously by SMTP. The private
inbox is at /feedback/inbox and uses a separate administrator login.

## Hosting

- Use PHP 8.1 or later with PDO SQLite, OpenSSL, iconv and ctype.
- Keep FeedbackStore.php, bootstrap.php, config.php, send_notifications.php,
  a copy of server/cloud/SmtpMailer.php and the SQLite data directory outside
  the document root. Copy config.example.php to the private config.php.
- Route exactly /feedback/api/v1/reports and /feedback/inbox to public/index.php
  and keep inbox.php beside it. Set RS_FEEDBACK_BOOTSTRAP to the absolute path
  of the private bootstrap.php, or set that private path in the deployed front
  controller. Set RS_FEEDBACK_CONFIG if the configuration is in a different
  private directory. Preserve HTTPS and forward HTTP Basic credentials to PHP.
  The service requires PHP to see HTTPS on its HTTPS server variable.
- Choose a private, persistent data directory writable by PHP and the cron
  user. Generate a random configuration secret and an administrator password
  hash as shown in config.example.php. Keep the two credentials private.
- Configure the authenticated SMTP sender and its private credentials. The
  worker sends to info@realm667.com and sets the [Reticulating Splines] subject
  prefix. Screenshots, logs and reproduction details are viewed in the inbox.
  Issue creation is a separate manual action after review.
- Schedule php /absolute/private/feedback/send_notifications.php every
  five minutes under a user with access to the private data directory. Each
  run sends up to 20 due reports and reports sent/retry counts without including
  report content. Temporary SMTP failures back off up to about four hours.
- Back up the private SQLite database consistently using the SQLite backup
  facility and protect the private configuration separately.

Repeated POSTs with the same submission token and fields return the same
receipt. Guests are limited per source and globally. The database keeps a
keyed hash for rate limiting and stores no raw source address. The endpoint
accepts one bounded PNG and only the documented text fields. Server or proxy
access logs follow the operator's separate hosting configuration.

## Local verification

Run python server/feedback/tests/flow_test.py --php /path/to/php. This uses
a PHP development server and an authenticated loopback SMTP server with a
temporary certificate. With an imported Godot project, add --godot /path/to/godot
to include a submission from the real dialog. It never uses production
credentials or connects to an external mail server.
