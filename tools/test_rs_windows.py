"""Round-trip both Windows feeds using disposable keys and synthetic packages."""
import hashlib
import json
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch
import zipfile

from cryptography.exceptions import InvalidSignature

import sign_rs_windows as signer
import rs_windows_update as win


class WindowsRelease(unittest.TestCase):
    def setUp(self):
        private = signer.Ed25519PrivateKey.generate()
        self.key = private.public_key()
        self.seed = private.private_bytes_raw()
        public = signer.encode(self.key.public_bytes_raw())
        patched = patch.object(win, "public_key", return_value=public)
        patched.start()
        self.addCleanup(patched.stop)
        self.folder = Path(self.enterContext(tempfile.TemporaryDirectory()))
        self.version = "1.0.0-beta.5"
        self.commit = "a" * 40
        hashes = {}
        for platform, (_, machine) in win.ARCHES.items():
            base = f"ReticulatingSplines-{self.version}-{platform}"
            archive = self.folder / (base + ".zip")
            header = b"MZ" + bytes(58) + (64).to_bytes(4, "little") + b"PE\0\0" + machine.to_bytes(2, "little")
            with zipfile.ZipFile(archive, "w") as z:
                z.writestr(base + "/" + win.HELPER, header + public.encode())
                z.writestr(base + "/VERSION.txt", f"Reticulating Splines {self.version}\nBuild: {self.version}\nCommit: {self.commit}\n")
                z.writestr(base + "/SHA256SUMS.txt", "inventory")
            hashes[archive.name] = hashlib.sha256(archive.read_bytes()).hexdigest()
        info = dict(version=self.version, label=self.version, commit=self.commit, sha256=hashes, windows_update_public_key=public)
        (self.folder / "build-info.json").write_text(json.dumps(info))
        self.args = (self.folder, self.commit, self.version)

    def test_roundtrip(self):
        signer.release(*self.args, "Neue Städte · 한국어", self.seed)
        signer.release(*self.args)
        x64 = self.folder / "ReticulatingSplines-windows-x64.json"
        arm = self.folder / "ReticulatingSplines-windows-arm64.json"
        arm.write_bytes(x64.read_bytes())
        with self.assertRaises(ValueError):
            signer.release(*self.args)
        with self.assertRaises(FileExistsError):
            signer.release(*self.args, "changed", self.seed)

    def test_reject(self):
        for args in [("notes", bytes(32)), ("", self.seed), ("n" * 65537, self.seed)]:
            with self.assertRaises(ValueError):
                signer.release(*self.args, *args)
        with self.assertRaises(ValueError):
            signer.release(self.folder, "b" * 40, self.version, "notes", self.seed)
        next(self.folder.glob("*.zip")).write_bytes(b"corrupt")
        with self.assertRaises(ValueError):
            signer.release(*self.args, "notes", self.seed)
        self.assertFalse(list(self.folder.glob("ReticulatingSplines-*.json")))

    def test_signature_domain(self):
        private = signer.Ed25519PrivateKey.from_private_bytes(self.seed)
        payload = signer.canonical(dict(notes="notes"))
        data = signer.canonical(dict(payload=signer.encode(payload), signature=signer.encode(private.sign(payload)))) + b"\n"
        with self.assertRaises(InvalidSignature):
            signer.verify(self.key, {}, data)


if __name__ == "__main__":
    unittest.main()
