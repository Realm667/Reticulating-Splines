"""Exercise HTTPS routing, the private inbox and retryable submission with local SMTP."""
import argparse
import base64
import contextlib
import email
import email.policy
import json
import os
import re
from pathlib import Path
import socket
import socketserver
import sqlite3
import ssl
import subprocess
import sys
import tempfile
import threading
import time
import urllib.error
import urllib.request
from urllib.parse import urlencode

ROOT = Path(__file__).resolve().parents[1]
ADAPTER = ROOT.parent / "cloud/SmtpMailer.php"
PNG = "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVQIHWP4z8DwHwAFgAI/ScLbtAAAAABJRU5ErkJggg=="


def run(args, cwd=None, env=None):
    return subprocess.run(args, cwd=cwd, env=env, check=True, capture_output=True, text=True, timeout=30).stdout


def word(value):
    return "'" + str(value).replace("\\", "/").replace("'", "\\'") + "'"


def fixture_config(directory, password_hash):
    database = directory / "data"
    database.mkdir()
    path = directory / "config.php"
    path.write_text(
        "<?php return [" +
        f"'private_dir'=>{word(database)},'secret'=>'{'ab' * 32}'," +
        f"'admin_user'=>'reviewer','admin_password_hash'=>{word(password_hash)}," +
        "'inbox_url'=>'https://feedback.example.invalid/feedback/inbox','allow_local_http'=>true," +
        f"'smtp_adapter'=>{word(ADAPTER)}," +
        "'smtp'=>['host'=>'localhost','username'=>'fixture','password'=>'fixture-password'," +
        "'from'=>'sender@example.invalid']];",
        encoding="utf-8",
    )
    return path, database / "feedback.sqlite"


def available_port():
    with socket.socket() as sock:
        sock.bind(("127.0.0.1", 0))
        return sock.getsockname()[1]


def call(base, route, payload=None, auth=False, form=None):
    headers = {"Connection": "close"}
    if auth:
        headers["Authorization"] = "Basic " + base64.b64encode(b"reviewer:test-password").decode()
    if payload is not None:
        headers["Content-Type"] = "application/json"
        data = json.dumps(payload).encode()
    elif form is not None:
        headers["Content-Type"] = "application/x-www-form-urlencoded"
        data = urlencode(form).encode()
    else:
        data = None
    request = urllib.request.Request(base + route, data=data, headers=headers)
    try:
        with urllib.request.urlopen(request, timeout=12) as response:
            return response.status, response.read()
    except urllib.error.HTTPError as error:
        return error.code, error.read()


class SmtpFixture(socketserver.TCPServer):
    allow_reuse_address = True

    def __init__(self, context):
        super().__init__(("127.0.0.1", 587), SmtpHandler)
        self.context = context
        self.fail_once = True
        self.messages = []


class SmtpHandler(socketserver.BaseRequestHandler):
    def handle(self):
        channel = self.request
        channel.settimeout(8)

        def reply(value):
            channel.sendall(value + b"\r\n")

        def read_line():
            result = bytearray()
            while not result.endswith(b"\r\n"):
                data = channel.recv(1)
                if not data:
                    raise EOFError
                result.extend(data)
            return bytes(result[:-2])

        def expect(value):
            assert read_line().startswith(value), value

        try:
            reply(b"220 loopback SMTP")
            expect(b"EHLO ")
            reply(b"250-Loopback")
            reply(b"250 STARTTLS")
            expect(b"STARTTLS")
            reply(b"220 ready")
            channel = self.server.context.wrap_socket(channel, server_side=True)
            with channel:
                expect(b"EHLO ")
                reply(b"250-Loopback")
                reply(b"250 AUTH LOGIN")
                expect(b"AUTH LOGIN")
                reply(b"334 VXNlcm5hbWU6")
                expect(base64.b64encode(b"fixture"))
                reply(b"334 UGFzc3dvcmQ6")
                expect(base64.b64encode(b"fixture-password"))
                reply(b"235 authenticated")
                expect(b"MAIL FROM:<sender@example.invalid>")
                reply(b"250 ok")
                expect(b"RCPT TO:<info@realm667.com>")
                reply(b"250 ok")
                expect(b"DATA")
                reply(b"354 end with dot")
                lines = []
                while (line := read_line()) != b".":
                    lines.append(line[1:] if line.startswith(b"..") else line)
                if self.server.fail_once:
                    self.server.fail_once = False
                    reply(b"451 temporary failure")
                    return
                message = email.message_from_bytes(b"\r\n".join(lines), policy=email.policy.default)
                self.server.messages.append(message)
                reply(b"250 queued")
                expect(b"QUIT")
        except EOFError:
            pass


def wait_for_http(base, server):
    until = time.monotonic() + 10
    while time.monotonic() < until and server.poll() is None:
        try:
            code, body = call(base, "/feedback/inbox")
            assert (code, json.loads(body)["error"]) == (401, "authentication_required"), (code, body)
            return
        except urllib.error.URLError:
            time.sleep(0.05)
    raise RuntimeError("Local feedback server did not start")


def verify_http(base):
    route = "/feedback/api/v1/reports"
    bug = {
        "token": "1" * 32, "kind": "bug", "title": "Graue Stadt <b>sichtbar</b>",
        "body": "Die Stadt bleibt grau.\n.Beim Drehen bleibt sie grau.", "version": "1.0.0",
        "platform": "macOS", "diagnostics": "Backend: Metal", "log": "Renderer warning", "screenshot": PNG,
        "steps": "Eine Stadt laden", "expected": "Farben sichtbar",
    }
    assert call(base, route)[0] == 405
    assert call(base, route, {**bug, "title": "Line\r\nBreak"})[0] == 422
    assert call(base, route, {**bug, "screenshot": "bad"})[0] == 422
    first = call(base, route, bug)
    assert first[0] == 201 and json.loads(first[1]) == {"report": "RS-1"}, first
    assert call(base, route, bug) == first
    assert call(base, route, {**bug, "title": "Changed"})[0] == 409
    feature = {"token": "2" * 32, "kind": "suggestion", "title": "Buslinien", "body": "Farben pro Linie",
               "version": "1.0.0", "platform": "Never stored", "log": "Never stored", "screenshot": PNG}
    assert call(base, route, feature)[0] == 201
    assert call(base, "/feedback/inbox?id=1")[0] == 401
    assert call(base, "/feedback/inbox?image=1")[0] == 401
    assert call(base, "/feedback/inbox?image=1", auth=True)[1] == base64.b64decode(PNG)
    assert call(base, "/feedback/inbox?image=2", auth=True)[0] == 404
    assert b"Never stored" not in call(base, "/feedback/inbox?id=2", auth=True)[1]
    code, html = call(base, "/feedback/inbox?id=1", auth=True)
    assert code == 200 and b"<b>sichtbar</b>" not in html and b"&lt;b&gt;sichtbar&lt;/b&gt;" in html
    assert b"Renderer warning" in html and b"Eine Stadt laden" in html
    assert call(base, "/feedback/inbox", auth=True, form={"id": 2, "status": "duplicate"})[0] == 403
    detail = call(base, "/feedback/inbox?id=2", auth=True)[1].decode()
    token = re.search(r'name="csrf" value="([a-f0-9]+)"', detail).group(1)
    reply = call(base, "/feedback/inbox", auth=True, form={"id": 2, "csrf": token, "status": "duplicate", "duplicate": 1})
    assert reply[0] == 200 and b"Original <a" in reply[1]
    return bug


def verify_worker(php, directory, env, database):
    cert = directory / "tls.pem"
    key = directory / "tls.key"
    options = directory / "openssl.conf"
    options.write_text("[req]\ndistinguished_name = dn\n[dn]\n[ext]\n"
                       "basicConstraints=critical,CA:TRUE\nsubjectAltName=DNS:localhost\n")
    generate = (
        '$options=["config"=>$argv[1],"digest_alg"=>"sha256","private_key_bits"=>2048,'
        '"x509_extensions"=>"ext"];'
        '$key=openssl_pkey_new($options);'
        '$request=openssl_csr_new(["commonName"=>"localhost"],$key,$options);'
        '$cert=openssl_csr_sign($request,null,$key,1,$options);'
        'if (!openssl_x509_export_to_file($cert,$argv[2]) || !openssl_pkey_export_to_file($key,$argv[3],null,$options)) {exit(1);}'
    )
    run([php, "-r", generate, str(options), str(cert), str(key)])
    context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    context.load_cert_chain(cert, key)
    worker = [php, "-d", "openssl.cafile=" + str(cert), str(ROOT / "send_notifications.php")]
    with SmtpFixture(context) as smtp:
        thread = threading.Thread(target=smtp.serve_forever, daemon=True)
        thread.start()
        try:
            assert json.loads(run(worker, env=env)) == {"sent": 1, "retry": 1}
            assert json.loads(run(worker, env=env)) == {"sent": 0, "retry": 0}
            with contextlib.closing(sqlite3.connect(database)) as conn:
                assert conn.execute("SELECT COUNT(*) FROM outbox").fetchone()[0] == 2
                conn.execute("UPDATE outbox SET next_attempt = 0 WHERE sent IS NULL")
                conn.commit()
            assert json.loads(run(worker, env=env)) == {"sent": 1, "retry": 0}
            messages = {str(message["Message-ID"]).split("@")[0]: message for message in smtp.messages}
            assert set(messages) == {"<feedback-1", "<feedback-2"}
            first = messages["<feedback-1"]
            assert str(first["To"]) == "info@realm667.com"
            assert str(first["Subject"]) == "[Reticulating Splines] Fehlermeldung RS-1 – Graue Stadt <b>sichtbar</b>"
            text = first.get_content()
            assert "\n.Beim Drehen bleibt sie grau." in text
            assert "https://feedback.example.invalid/feedback/inbox?id=1" in text
            assert "Renderer warning" not in text and "Eine Stadt laden" not in text
            assert str(messages["<feedback-2"]["Subject"]).startswith("[Reticulating Splines] Funktionsvorschlag RS-2")
        finally:
            smtp.shutdown()
            thread.join()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--php", default="php")
    parser.add_argument("--godot", help="Also test the Godot dialog against the loopback HTTP API.")
    args = parser.parse_args()
    with tempfile.TemporaryDirectory(prefix="rs-feedback-test-") as folder:
        directory = Path(folder)
        hashed = run([args.php, "-r", 'echo password_hash("test-password", PASSWORD_DEFAULT);']).strip()
        config, database = fixture_config(directory, hashed)
        env = dict(os.environ, RS_FEEDBACK_CONFIG=str(config))
        port = available_port()
        base = f"http://127.0.0.1:{port}"
        with (directory / "php.log").open("w+b") as output:
            server = subprocess.Popen([args.php, "-S", f"127.0.0.1:{port}", "-t", str(ROOT / "public"),
                                       str(ROOT / "public/index.php")],
                                      stdin=subprocess.DEVNULL, stdout=output, stderr=output, env=env)
            try:
                wait_for_http(base, server)
                bug = verify_http(base)
                verify_worker(args.php, directory, env, database)
                route = "/feedback/api/v1/reports"
                for index in range(3, 6):
                    assert call(base, route, {**bug, "token": str(index) * 32})[0] == 201
                assert call(base, route, {**bug, "token": "6" * 32})[0] == 429
                assert call(base, route, bug)[0] == 201
                if args.godot:
                    with contextlib.closing(sqlite3.connect(database)) as conn:
                        conn.execute("UPDATE reports SET created = 0")
                        conn.commit()
                    game = ROOT.parents[1] / "game"
                    user_data = str(directory / "godot-user")
                    command = [args.godot, "--headless", "--audio-driver", "Dummy", "--path", str(game),
                               "--script", "res://tests/player_feedback_test.gd", "--", "--feedback-endpoint=" + base + route]
                    test_env = dict(env, APPDATA=user_data, LOCALAPPDATA=user_data, XDG_DATA_HOME=user_data)
                    result = subprocess.run(command, env=test_env, capture_output=True, text=True, timeout=30)
                    output = result.stdout + result.stderr
                    assert result.returncode == 0 and "ERROR:" not in output, output
                    assert "PASS feedback submission through HTTP" in output, output
                    assert b"The city is grey." in call(base, "/feedback/inbox?id=6", auth=True)[1]
            except BaseException:
                output.seek(0)
                print(output.read().decode(errors="replace"), file=sys.stderr)
                raise
            finally:
                server.terminate()
                server.wait(timeout=8)
    print("PASS feedback HTTP, inbox and authenticated STARTTLS outbox")


if __name__ == "__main__":
    main()
