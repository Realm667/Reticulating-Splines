"""Embed a pinned Sparkle distribution into the RS macOS Universal export."""
import base64
import hashlib
from pathlib import Path
import plistlib
import re
import shutil
import subprocess
import urllib.request

SOURCE = Path(__file__).resolve().parent / "macos"
SPARKLE_VERSION = "2.11.0"
SPARKLE_SHA256 = "34940e60a4f8a0b1c3bcbb8a6ecc15a0708b55d0b667e9a3bfc732df354bb89e"
BUNDLE = "net.realm667.reticulating-splines"
HELPER = Path("Contents/Helpers/RSUpdater.app")
EXECUTABLE = HELPER / "Contents/MacOS/RSUpdater"
FEED = "ReticulatingSplines-macos.xml"
DOWNLOADS = "https://github.com/Realm667/Reticulating-Splines/releases/download"
DMG = "ReticulatingSplines-{}-macos-universal.dmg"


def build_number(version):
    # Sparkle compares CFBundleVersion. Never use lexicographic beta numbers.
    match = re.fullmatch(r"(0|[1-9][0-9]{0,4})\.(0|[1-9][0-9]{0,4})\.(0|[1-9][0-9]{0,4})(?:-(beta|rc)\.([1-9][0-9]{0,4}))?", version)
    if not match:
        raise ValueError("Invalid RS update version")
    major, minor, patch, stage, number = match.groups()
    if max(map(int, (major, minor, patch, number or 0))) > 65535:
        raise ValueError("RS update component out of range")
    # The published Beta 3 used 1.0.12. Preserve its offset, allocating
    # non-overlapping numeric ranges to betas, RCs and stable releases.
    rank = {None: 131071, "beta": 0, "rc": 65535}[stage] + int(number or 0)
    return f"{major}.{minor}.{int(patch) * 131072 + 9 + rank}"


def public_key():
    key = (SOURCE / "update-public-key.txt").read_text(encoding="ascii").strip()
    if len(base64.b64decode(key, validate=True)) != 32:
        raise ValueError("Invalid Sparkle public key")
    return key


def settings(version):
    return dict(CFBundleVersion=build_number(version), CFBundleShortVersionString=version.split("-")[0],
                SUPublicEDKey=public_key(), SUEnableAutomaticChecks=False,
                SUAllowsAutomaticUpdates=False, SUAllowsPackageUpdates=False, SUVerifyUpdateBeforeExtraction=True,
                SURequireSignedFeed=True, SURequireFeedBundleIdentifier=True,
                SUSignedFeedFailureExpirationInterval=0, SUAllowsKeyRotationBeforeExtraction=False)


def get_distribution(work):
    archive = work / "sparkle.tar.xz"
    url = f"https://github.com/sparkle-project/Sparkle/releases/download/{SPARKLE_VERSION}/Sparkle-{SPARKLE_VERSION}.tar.xz"
    with urllib.request.urlopen(url, timeout=90) as response, archive.open("xb") as target:
        shutil.copyfileobj(response, target)
    if hashlib.sha256(archive.read_bytes()).hexdigest() != SPARKLE_SHA256:
        raise ValueError("Sparkle download hash mismatch")
    # Preserve the framework symlinks on macOS.
    dest = work / "sparkle"
    dest.mkdir()
    subprocess.run(["tar", "-xJf", str(archive), "-C", str(dest),
                    "./Sparkle.framework", "./LICENSE", "./bin/sign_update"], check=True)
    return dest


def embed(app, work, identity, version):
    distribution = get_distribution(work)
    helper = app / HELPER
    contents = helper / "Contents"
    frameworks = contents / "Frameworks"
    framework = frameworks / "Sparkle.framework"
    frameworks.mkdir(parents=True)
    binary = app / EXECUTABLE
    binary.parent.mkdir()
    shutil.copytree(distribution / "Sparkle.framework", framework, symlinks=True)
    shutil.copyfile(distribution / "LICENSE", app / "Contents/Resources/Sparkle-LICENSE.txt")
    info = dict(CFBundleIdentifier=BUNDLE + ".updater", CFBundleName="Reticulating Splines",
                CFBundleExecutable=binary.name, CFBundlePackageType="APPL",
                CFBundleVersion=build_number(version), CFBundleShortVersionString=version.split("-")[0],
                NSHighResolutionCapable=True, LSMinimumSystemVersion="12.0", LSUIElement=True)
    (contents / "Info.plist").write_bytes(plistlib.dumps(info))
    subprocess.run(["xcrun", "clang", "-fobjc-arc", "-fmodules", "-arch", "x86_64", "-arch", "arm64",
                    "-mmacosx-version-min=12.0", "-F", str(frameworks), "-framework", "Cocoa",
                    "-framework", "Sparkle", "-Wl,-rpath,@executable_path/../Frameworks",
                    str(SOURCE / "RSUpdater.m"), "-o", str(binary)], check=True)
    nested = framework / "Versions/B"
    # This app is not sandboxed. Neither Sparkle XPC service is needed.
    (framework / "XPCServices").unlink()
    shutil.rmtree(nested / "XPCServices")
    flags = ["--force", "--sign", identity]
    if identity != "-":
        flags.extend(["--timestamp", "--options", "runtime"])
    for item in (nested / "Autoupdate", nested / "Updater.app", framework, helper):
        subprocess.run(["codesign", *flags, str(item)], check=True)


def smoke(app, metadata, version):
    if any(metadata.get(k) != v for k, v in settings(version).items()):
        raise ValueError("Update policy, key or build number mismatch")
    binary = app / EXECUTABLE
    subprocess.run(["lipo", str(binary), "-verify_arch", "arm64", "x86_64"], check=True)
    subprocess.run([str(binary), "--self-test"], check=True, timeout=20)
    rejected = subprocess.run([str(binary), "../other"], timeout=10)
    if rejected.returncode != 2:
        raise ValueError("Invalid release path accepted")
