"""Run the installed fetch command outside a checkout with an isolated desktop home."""

import hashlib
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile


def release(version, contents):
    digest = hashlib.sha256(contents).hexdigest()
    return {"version": version, "url": f"https://fixture.invalid/{version}.exe",
            "size": len(contents), "sha256": digest, "msi": {"offset": 0, "size": len(contents), "sha256": digest},
            "payload": {"audio": {"size": len(contents), "sha256": digest}}}


with tempfile.TemporaryDirectory(prefix="inzone-packaged-fetch-") as temporary:
    prefix = Path(temporary)
    binary = prefix / "bin/inzone-tools"
    binary.parent.mkdir()
    shutil.copy2(sys.argv[1], binary)
    current, previous = b"current", b"earlier"
    catalog = prefix / "share/inzone-linux/setup/evidence/installer.json"
    catalog.parent.mkdir(parents=True)
    catalog.write_text(json.dumps({**release("current", current), "previous": [release("previous", previous)]}))
    home = prefix / "home"
    downloads = home / '받은 파일'
    downloads.mkdir(parents=True)
    config = prefix / "config"
    config.mkdir()
    (config / "user-dirs.dirs").write_text('XDG_DOWNLOAD_DIR="$HOME/받은 파일"\n')
    cache = prefix / "cache"
    cached = cache / "inzone-linux/setup/downloads/previous.exe"
    cached.parent.mkdir(parents=True)
    cached.write_bytes(previous)
    local = downloads / "INZONE Hub (1).EXE"
    local.write_bytes(current)

    def run(*arguments, status=0):
        result = subprocess.run([str(binary), *arguments], cwd=home,
                                env=dict(os.environ, HOME=str(home), XDG_CONFIG_HOME=str(config), XDG_CACHE_HOME=str(cache)),
                                stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, timeout=10)
        assert result.returncode == status, result.stdout
        return result.stdout

    def fetch(*arguments, status=0):
        return run("fetch", "--offline", "--download-only", *arguments, status=status)

    assert str(local) in fetch()
    local.write_bytes(b"unknown")
    assert str(cached) in fetch()
    cached.unlink()
    assert "No verified INZONE Hub installer" in fetch(status=1)
    assert local.read_bytes() == b"unknown"
    assert not any((home / name).exists() for name in ("evidence", "downloads", "analysis", "assets", "tools"))
    assert str(home / "evidence/installer.json") in fetch("--repository", str(home), status=1)

    external = prefix / "Shared Downloads"
    external.mkdir()
    external_file = external / "shared.exe"
    external_file.write_bytes(current)
    (config / "user-dirs.dirs").write_text(f'XDG_DOWNLOAD_DIR="{external}"\n')
    assert str(external_file) in fetch()
    (config / "user-dirs.dirs").unlink()
    default_file = home / "Downloads/default.exe"
    default_file.parent.mkdir()
    default_file.write_bytes(current)
    assert str(default_file) in fetch()

    marker = home / ".config/inzone-h9-ii/balanced.conf"
    marker.parent.mkdir(parents=True)
    marker.touch()
    assert "INZONE setup already exists" in run("setup", "--auto", status=3)
    assert "packaged inzone-profile executable is missing" in run("setup", "--auto", "--force", status=1)
