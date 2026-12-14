"""Sign or verify both final Windows ZIP manifests locally, using cryptography >= 41."""
import argparse
import base64
import hashlib
import json
from pathlib import Path
import sys
import zipfile

from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PrivateKey, Ed25519PublicKey

import rs_windows_update as win
from rs_macos_update import build_number

DOMAIN = b"ReticulatingSplines/windows/v1\n"


def encode(value):
    return base64.b64encode(value).decode("ascii")


def canonical(record):
    return json.dumps(record, sort_keys=True, ensure_ascii=False, separators=(",", ":"), allow_nan=False).encode()


def signed(private, fields, notes):
    payload = canonical(dict(fields, notes=notes.strip()))
    signature = private.sign(DOMAIN + payload)
    return canonical(dict(payload=encode(payload), signature=encode(signature))) + b"\n"


def verify(key, fields, data):
    if len(data) > 128 << 10:
        raise ValueError("Manifest too large")
    envelope = json.loads(data)
    payload = base64.b64decode(envelope["payload"], validate=True)
    key.verify(base64.b64decode(envelope["signature"], validate=True), DOMAIN + payload)
    notes = json.loads(payload)["notes"]
    if not isinstance(notes, str) or not notes.strip() or len(notes.encode()) > 65536:
        raise ValueError("Expected plain-text release notes")
    if payload != canonical(dict(fields, notes=notes)) or data != canonical(envelope) + b"\n":
        raise ValueError("Unexpected release, architecture or archive digest")


def release(folder, commit, version, notes=None, seed=None):
    build_number(version)
    info = json.loads((folder / "build-info.json").read_bytes())
    public = win.public_key()
    if (info["label"] != version or info["version"] != version or info["commit"] != commit
            or info["windows_update_public_key"] != public):
        raise ValueError("Unexpected version, source commit or update key")
    key = Ed25519PublicKey.from_public_bytes(base64.b64decode(public, validate=True))
    private = None if seed is None else Ed25519PrivateKey.from_private_bytes(seed)
    if private and encode(private.public_key().public_bytes_raw()) != public:
        raise ValueError("Signing key mismatch")
    ready = {}
    for platform in win.ARCHES:
        base = f"ReticulatingSplines-{version}-{platform}"
        archive = folder / (base + ".zip")
        with archive.open("rb") as stream:
            digest = hashlib.file_digest(stream, "sha256").hexdigest()
        size = archive.stat().st_size
        if digest != info["sha256"][archive.name] or not 0 < size <= 1 << 30:
            raise ValueError(f"Unexpected ZIP size or hash for {platform}")
        with zipfile.ZipFile(archive) as z:
            win.verify_binary(z.read(base + "/" + win.HELPER), platform)
            label = z.read(base + "/VERSION.txt").decode().splitlines()
            if label[:3] != [f"Reticulating Splines {version}", f"Build: {version}", f"Commit: {commit}"]:
                raise ValueError("Internal build metadata mismatch")
            if not z.read(base + "/SHA256SUMS.txt"):
                raise ValueError("Missing package inventory")
        fields = dict(version=version, arch=platform.removeprefix("windows-"), size=size, sha256=digest)
        path = folder / f"ReticulatingSplines-{platform}.json"
        data = signed(private, fields, notes) if private else path.read_bytes()
        verify(key, fields, data)
        if private and path.exists() and path.read_bytes() != data:
            raise FileExistsError(path)
        ready[path] = data
    for path, data in ready.items():
        if private and not path.exists():
            with path.open("xb") as output:
                output.write(data)
        if path.read_bytes() != data:
            raise ValueError("Unexpected manifest change")
        print(f"{hashlib.sha256(data).hexdigest()}  {path.name}")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("folder", type=Path)
    parser.add_argument("--commit", required=True)
    parser.add_argument("--version", required=True)
    parser.add_argument("--sign-with-notes", type=Path, help="Supply a base64 Ed25519 seed on stdin. Default is verification only.")
    args = parser.parse_args()
    if args.sign_with_notes:
        release(args.folder, args.commit, args.version, args.sign_with_notes.read_text(encoding="utf-8-sig"),
                base64.b64decode(sys.stdin.buffer.readline().strip(), validate=True))
    else:
        release(args.folder, args.commit, args.version)
