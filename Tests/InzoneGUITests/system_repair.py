"""Exercise the packaged repair helper against a private filesystem under fakeroot."""

import hashlib
import os
from pathlib import Path
import subprocess
import sys
import tempfile


def write(path, data, mode=0o644):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_bytes(data)
    path.chmod(mode)


os.umask(0o022)
with tempfile.TemporaryDirectory() as temporary:
    root = Path(temporary)
    prefix = root / "usr"
    plugin = prefix / "lib/ladspa/inzone_dsp.so"
    rule = prefix / "lib/udev/rules.d/70-inzone-h9-ii.rules"
    reference = prefix / "lib/inzone-linux/repair/inzone_dsp.so"
    rule_copy = prefix / "share/inzone-linux/setup/configs/udev/70-inzone-h9-ii.rules"
    helper = prefix / "libexec/inzone-linux/repair-system"
    authorizer, udevadm = root / "pkexec", root / "udevadm"
    auth_calls, reloads = root / "auth", root / "reloads"
    good_plugin, good_rule = b"packaged DSP", b"packaged rule"
    write(reference, good_plugin)
    write(rule_copy, good_rule)
    text = Path(sys.argv[1]).read_text()
    for before, after in {
        "prefix=/usr": f"prefix='{prefix}'",
        "lock=/run/inzone-linux-system-repair.lock": f"lock='{root}/repair.lock'",
        "helper=/usr/libexec/inzone-linux/repair-system": f"helper='{helper}'",
        "authorizer=/usr/bin/pkexec": f"authorizer='{authorizer}'",
        "udevadm=/usr/bin/udevadm": f"udevadm='{udevadm}'",
        "@PLUGIN_SHA256@": hashlib.sha256(good_plugin).hexdigest(),
        "@RULE_SHA256@": hashlib.sha256(good_rule).hexdigest(),
    }.items():
        assert text.count(before) == 1, before
        text = text.replace(before, after)
    write(helper, text.encode(), 0o755)
    write(authorizer, b'#!/bin/sh\nprintf "%s\\n" "$@" >> "$AUTH_CALLS"\nexit "$AUTH_STATUS"\n', 0o755)
    write(udevadm, b'#!/bin/sh\nprintf "%s\\n" "$@" >> "$RELOADS"\nexit "$RELOAD_STATUS"\n', 0o755)
    env = dict(os.environ, AUTH_CALLS=str(auth_calls), AUTH_STATUS="126", RELOADS=str(reloads), RELOAD_STATUS="0")

    def run(*args, status=0):
        result = subprocess.run([str(helper), *args], env=env, capture_output=True, text=True, timeout=8)
        assert result.returncode == status, (args, result.returncode, result.stdout, result.stderr)
        return result.stdout + result.stderr

    write(plugin, good_plugin, 0o755)
    write(rule, good_rule)
    run("--check")
    run("--request")
    assert not auth_calls.exists()
    write(plugin, b"damaged", 0o755)
    rule.unlink()
    assert "USB access rule" in run("--check", status=10)
    run("--request", status=126)
    assert auth_calls.read_text().splitlines() == ["--disable-internal-agent", str(helper), "--repair"]
    env["AUTH_STATUS"] = "127"
    run("--request", status=127)
    assert plugin.read_bytes() == b"damaged" and not rule.exists()
    run("--repair", "/unexpected", status=2)
    run("--repair")
    assert plugin.read_bytes() == good_plugin and rule.read_bytes() == good_rule
    assert reloads.read_text().splitlines() == ["control", "--reload-rules"]
    run("--check")
    stamp = rule.stat().st_mtime_ns
    plugin.chmod(0o777)
    run("--repair")
    assert plugin.stat().st_mode & 0o777 == 0o755 and rule.stat().st_mtime_ns == stamp
    assert len(reloads.read_text().splitlines()) == 2
    write(rule, b"broken rule")
    env["RELOAD_STATUS"] = "1"
    assert "udev could not reload" in run("--repair", status=1)
    assert rule.read_bytes() == b"broken rule"
    env["RELOAD_STATUS"] = "0"
    run("--repair")
    run("--check")
    write(reference, b"damaged reference")
    assert "Reinstall" in run("--request", status=1)
    assert plugin.read_bytes() == good_plugin
