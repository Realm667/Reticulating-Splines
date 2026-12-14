"""Offline release and tampering tests. All keys here are single-use test keys."""
import base64
import hashlib
import json
from pathlib import Path
import plistlib
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch
import xml.etree.ElementTree as ET

from cryptography.exceptions import InvalidSignature
from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PrivateKey

import rs_macos_update as mac
import sign_rs_macos as signer


class MacUpdateTest(unittest.TestCase):
    def setUp(self):
        self.private = Ed25519PrivateKey.generate()
        self.key = self.private.public_key()
        self.version = "1.0.0-beta.12"
        self.data = b"Dummy DMG for testing only"
        self.notes = "Neue Karte <A/B> & Wetter\nÉclairage\n그래픽"
        self.feed = signer.signed_feed(self.private, self.version, self.data, self.notes)

    def test_build_numbers_and_policy(self):
        versions = ("1.0.0-beta.3", "1.0.0-beta.4", "1.0.0-beta.10", "1.0.0-beta.65535",
                    "1.0.0-rc.1", "1.0.0-rc.65535", "1.0.0", "1.0.1-beta.1", "1.1.0", "2.0.0")
        previous = (0, 0, 0)
        self.assertEqual(mac.build_number(versions[0]), "1.0.12")
        for version in versions:
            info = plistlib.loads(plistlib.dumps(mac.settings(version)))
            number = tuple(map(int, info["CFBundleVersion"].split(".")))
            self.assertGreater(number, previous)
            previous = number
            self.assertEqual(info["CFBundleShortVersionString"], version.split("-")[0])
            self.assertEqual(len(base64.b64decode(info["SUPublicEDKey"])), 32)
            for name in ("SURequireSignedFeed", "SURequireFeedBundleIdentifier", "SUVerifyUpdateBeforeExtraction"):
                self.assertIs(info[name], True)
            self.assertFalse(info["SUEnableAutomaticChecks"])
            self.assertFalse(info["SUAllowsAutomaticUpdates"])
            self.assertEqual(info["SUSignedFeedFailureExpirationInterval"], 0)
        for version in ("1.2.3-beta.0", "../4", "1.0.0-rc.65536", "1.0.0/other", "01.2.3", "1.0.0\n"):
            with self.assertRaises(ValueError):
                mac.build_number(version)

    def test_signed_metadata_and_archive(self):
        signer.verify(self.key, self.version, self.data, self.feed)
        channel = ET.fromstring(self.feed).find("channel")
        self.assertEqual(channel.findtext(f"{{{signer.NS}}}bundleIdentifier"), mac.BUNDLE)
        self.assertEqual(channel.findtext("item/description"), self.notes)
        self.assertEqual(channel.find("item/enclosure").attrib["url"],
                         "https://github.com/Realm667/Reticulating-Splines/releases/download/v1.0.0-beta.12/"
                         "ReticulatingSplines-1.0.0-beta.12-macos-universal.dmg")

    def test_refuse_tampering_wrong_release_and_untrusted_key(self):
        with self.assertRaises(InvalidSignature):
            signer.verify(self.key, self.version, self.data + b"!", self.feed)
        with self.assertRaises(InvalidSignature):
            signer.verify(Ed25519PrivateKey.generate().public_key(), self.version, self.data, self.feed)
        with self.assertRaises(ValueError):
            signer.verify(self.key, "1.0.0-beta.13", self.data, self.feed)
        for invalid in (self.feed.replace(b"github.com", b"example.io"), self.feed.split(signer.BLOCK)[0],
                        self.feed.replace(b"Neue", b"Alte"), self.feed + b"\n", self.feed[:-10]):
            with self.assertRaises((InvalidSignature, ValueError)):
                signer.verify(self.key, self.version, self.data, invalid)

    def test_final_release_input_gates(self):
        public = signer.encode(self.key.public_bytes_raw())
        with tempfile.TemporaryDirectory() as directory, patch.object(mac, "public_key", return_value=public):
            root = Path(directory)
            archive = mac.DMG.format(self.version)
            (root / archive).write_bytes(self.data)
            (root / "build-info.json").write_text(json.dumps(dict(commit="test", label=self.version,
                version=self.version, macos_signing=dict(update_public_key=public),
                sha256={archive: hashlib.sha256(self.data).hexdigest()})))
            with self.assertRaises(ValueError):
                signer.release(root, "other", self.version)
            with self.assertRaises(ValueError):
                signer.release(root, "test", self.version, self.notes, Ed25519PrivateKey.generate().private_bytes_raw())
            self.assertFalse((root / mac.FEED).exists())
            signer.release(root, "test", self.version, self.notes, self.private.private_bytes_raw())
            signer.release(root, "test", self.version)
            self.assertEqual((root / mac.FEED).read_bytes(), self.feed)
            with self.assertRaises(FileExistsError):
                signer.release(root, "test", self.version, self.notes, self.private.private_bytes_raw())
            (root / archive).write_bytes(b"changed")
            with self.assertRaises(ValueError):
                signer.release(root, "test", self.version)

    if sys.platform == "darwin":
        def test_sparkle_verifies_local_signer(self):
            with tempfile.TemporaryDirectory() as directory:
                root = Path(directory)
                tool = mac.get_distribution(root) / "bin/sign_update"
                feed = root / mac.FEED
                feed.write_bytes(self.feed)
                dmg = root / "test.dmg"
                dmg.write_bytes(self.data)
                signature = ET.fromstring(self.feed).find("channel/item/enclosure").attrib[f"{{{signer.NS}}}edSignature"]
                for args in ([feed], [dmg, signature]):
                    subprocess.run([str(tool), "--ed-key-file", "-", "--verify", *args],
                                   input=base64.b64encode(self.private.private_bytes_raw()) + b"\n", check=True)
                bad = feed.read_bytes().replace(b"Neue", b"Alte")
                feed.write_bytes(bad)
                result = subprocess.run([str(tool), "--ed-key-file", "-", "--verify", feed],
                                        input=base64.b64encode(self.private.private_bytes_raw()) + b"\n")
                self.assertNotEqual(result.returncode, 0)
