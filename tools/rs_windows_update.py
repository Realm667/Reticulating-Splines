"""Build the portable Windows release helper without downloading Go dependencies."""
import os
from pathlib import Path
import shutil
import struct
import subprocess

from rs_macos_update import public_key

ARCHES = {"windows-x64": ("amd64", 0x8664), "windows-arm64": ("arm64", 0xaa64)}
HELPER = "RSUpdater.exe"


def verify_binary(data, platform):
    if data[:2] != b"MZ" or len(data) < 64:
        raise ValueError("Invalid Windows updater")
    offset, = struct.unpack_from("<I", data, 60)
    if (data[offset:offset+4] != b"PE\0\0" or data[offset+4:offset+6] != struct.pack("<H", ARCHES[platform][1])
            or public_key().encode("ascii") not in data):
        raise ValueError("Unexpected update key or Windows architecture")


def build(source, folder, platform):
    target = (folder / HELPER).resolve()
    env = dict(os.environ, GOOS="windows", GOARCH=ARCHES[platform][0], CGO_ENABLED="0",
               GOTOOLCHAIN="local", GOENV="off", GOPROXY="off", GOWORK="off", GOFLAGS="")
    cwd = source / "tools/windows-updater"
    subprocess.run(["go", "build", "-buildvcs=false", "-trimpath",
                    "-ldflags", f"-s -w -H=windowsgui -X main.publicKey={public_key()}",
                    "-o", str(target), "."], cwd=cwd, env=env, check=True)
    verify_binary(target.read_bytes(), platform)
    goroot = Path(subprocess.check_output(["go", "env", "GOROOT"], cwd=cwd, env=env, text=True).strip())
    (folder / "licenses").mkdir(exist_ok=True)
    shutil.copyfile(goroot / "LICENSE", folder / "licenses/Go.txt")
    with (folder / "INSTALL.md").open("a", encoding="utf-8") as instructions:
        instructions.write("\nKeep RSUpdater.exe and SHA256SUMS.txt beside the game. From the main menu, "
                           "check for updates, review the release notes, download and confirm the restart. "
                           "Signed updates preserve your own files. Modified program files stop the update.\n")
