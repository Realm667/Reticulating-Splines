"""Sign the final, verified macOS DMG and per-tag Sparkle appcast locally.

Requires cryptography >= 41. No private key is passed to the desktop build.
"""
import argparse
import base64
import hashlib
import json
from pathlib import Path
import sys
import xml.etree.ElementTree as ET

from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PrivateKey, Ed25519PublicKey

import rs_macos_update as mac

NS = "http://www.andymatuschak.org/xml-namespaces/sparkle"
BLOCK = b"<!-- sparkle-signatures:\n"
ET.register_namespace("sparkle", NS)


def encode(data):
    return base64.b64encode(data).decode("ascii")


def feed_bytes(version, size, signature, notes):
    build = mac.build_number(version)
    if not notes.strip() or len(notes.encode()) > 65536:
        raise ValueError("Provide concise plain-text release notes")
    rss = ET.Element("rss", version="2.0")
    channel = ET.SubElement(rss, "channel")
    ET.SubElement(channel, "title").text = "Reticulating Splines"
    ET.SubElement(channel, f"{{{NS}}}bundleIdentifier").text = mac.BUNDLE
    item = ET.SubElement(channel, "item")
    ET.SubElement(item, "title").text = f"Reticulating Splines {version}"
    ET.SubElement(item, f"{{{NS}}}version").text = build
    ET.SubElement(item, f"{{{NS}}}shortVersionString").text = version
    ET.SubElement(item, "description", {f"{{{NS}}}format": "plain-text"}).text = notes.strip()
    ET.SubElement(item, "enclosure", {
        "url": f"{mac.DOWNLOADS}/v{version}/{mac.DMG.format(version)}",
        "type": "application/octet-stream", "length": str(size), f"{{{NS}}}edSignature": encode(signature)})
    result = ET.tostring(rss, encoding="utf-8", xml_declaration=True) + b"\n"
    ET.fromstring(result)
    return result


def signed_feed(key, version, dmg, notes):
    content = feed_bytes(version, len(dmg), key.sign(dmg), notes)
    return content + BLOCK + f"edSignature: {encode(key.sign(content))}\nlength: {len(content)}\n-->\n".encode()


def verify(key, version, dmg, feed):
    content, marker, trailer = feed.rpartition(BLOCK)
    if not marker:
        raise ValueError("No signed appcast")
    first = trailer.split(b"\n", 1)[0]
    signature = base64.b64decode(first.removeprefix(b"edSignature: "), validate=True)
    if trailer != f"edSignature: {encode(signature)}\nlength: {len(content)}\n-->\n".encode():
        raise ValueError("Malformed appcast signature")
    key.verify(signature, content)
    item = ET.fromstring(content).find("channel/item")
    archive_signature = base64.b64decode(item.find("enclosure").attrib[f"{{{NS}}}edSignature"], validate=True)
    key.verify(archive_signature, dmg)
    if content != feed_bytes(version, len(dmg), archive_signature, item.findtext("description")):
        raise ValueError("Unexpected release, URL, size or appcast format")


def release(folder, commit, version, notes=None, seed=None):
    mac.build_number(version)
    info = json.loads((folder / "build-info.json").read_bytes())
    public = mac.public_key()
    if (info["label"] != version or info["version"] != version or info["commit"] != commit
            or info["macos_signing"]["update_public_key"] != public):
        raise ValueError("Release metadata does not match the requested source and key")
    name = mac.DMG.format(version)
    dmg = (folder / name).read_bytes()
    if not dmg or hashlib.sha256(dmg).hexdigest() != info["sha256"][name]:
        raise ValueError("Mac archive hash mismatch")
    key = Ed25519PublicKey.from_public_bytes(base64.b64decode(public, validate=True))
    target = folder / mac.FEED
    if seed is not None:
        private = Ed25519PrivateKey.from_private_bytes(seed)
        if encode(private.public_key().public_bytes_raw()) != public:
            raise ValueError("Signing key mismatch")
        feed = signed_feed(private, version, dmg, notes)
        verify(key, version, dmg, feed)
        with target.open("xb") as output:
            output.write(feed)
    verify(key, version, dmg, target.read_bytes())
    print(f"{hashlib.sha256(target.read_bytes()).hexdigest()}  {target.name}")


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
