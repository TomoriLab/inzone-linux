"""Exercise the installed CLI contract without using the desktop bus or hardware."""
import fcntl
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import time

service, client = [Path(arg).resolve() for arg in sys.argv[1:3]]


def invoke(*args, status=0, env=None):
    result = subprocess.run([client, "--json", *args], env=env, capture_output=True, timeout=5)
    assert result.returncode == status, (args, result)
    assert result.stdout.count(b"\n") == 1 and result.stdout.endswith(b"\n"), result
    response = json.loads(result.stdout)
    assert response["version"] == 1 and response["ok"] == (status == 0), response
    if status:
        assert set(response["error"]) == {"code", "message"}
        return response["error"]
    return response["data"]


def run(home):
    missing = dict(os.environ, DBUS_SESSION_BUS_ADDRESS="unix:path=" + str(home / "missing"))
    assert "Usage: inzonectl" in invoke(env=missing)["help"]
    assert invoke("status", env=missing, status=3)["code"] == "bus_unavailable"
    for args in [("firmware", "update"), ("--flash-firmware",), ("device", "set", "firmware", "1"),
                 ("profile", "set", "music", "drc", "{"), ("windows", "import", "music", "file", "0"),
                 ("automation", "bind", "test", "music", "1001")]:
        assert invoke(*args, env=missing, status=2)["code"] == "invalid_request"
    for invalid in ["", "+1", "001", "0.", "1e", "1.2.3", ".5", "true false", '"\\ud800"', '"\\udc00"',
                    "[] trailing", "[1,]", '{"key": }', '{"key":"bad\\x"}', '1,"drc":0', "[" * 80 + "]" * 80]:
        assert invoke("profile", "set", "music", "drc", invalid, status=2, env=missing)["code"] == "invalid_request"
    for valid in ["true", "null", "-2.5e-4", "[1,2,3]", '"\\ud83c\\udfa7"', '{"x":[true,null]}']:
        assert invoke("profile", "set", "music", "drc", valid, status=3, env=missing)["code"] == "bus_unavailable"
    assert "make install" in invoke("status", status=3)["message"]
    server = subprocess.Popen([service, "--offline"], stdout=subprocess.PIPE, stderr=subprocess.PIPE)
    try:
        deadline = time.monotonic() + 5
        while True:
            owned = subprocess.check_output([
                "busctl", "--user", "call", "org.freedesktop.DBus", "/org/freedesktop/DBus",
                "org.freedesktop.DBus", "NameHasOwner", "s", "dev.zeroday0619",
            ])
            if b"true" in owned:
                break
            assert server.poll() is None and time.monotonic() < deadline
            time.sleep(0.02)
        assert invoke("status")["active_profile"] == "original"
        assert invoke("device", "status")["connected"] is False
        assert invoke("host", "status") == {}
        assert len(invoke("profile", "list")) == 5
        assert "flat" in invoke("preset", "list")
        identifier = invoke("profile", "create", "음악 🎧", "music")["id"]
        clone = invoke("profile", "clone", identifier)["id"]
        assert clone != identifier
        assert invoke("profile", "list")[-1]["name"] == "음악 🎧"
        invoke("profile", "rename", identifier, "회의")
        invoke("automation", "bind", "app", identifier, "-10")
        assert invoke("automation", "list")["rules"] == [{"app": "app", "profile": identifier, "priority": -10}]
        invoke("profile", "delete", identifier, status=1)
        invoke("automation", "remove", "app")
        identity = 'game-"quoted"-\\name-🎮-\u202e'
        invoke("automation", "bind", identity, "voice")
        assert invoke("automation", "list")["rules"][0]["app"] == identity
        invoke("automation", "remove", identity)
        invoke("profile", "delete", identifier)
        invoke("profile", "delete", clone)
        with (home / ".config/inzone-h9-ii/switch.lock").open("a") as lock:
            fcntl.flock(lock, fcntl.LOCK_EX)
            assert invoke("profile", "create", "Blocked", status=4)["code"] == "busy"
        assert len(invoke("profile", "list")) == 5
        invoke("profile", "set", "music", "drc", "4", status=2)
        invoke("profile", "set", "music", "playback_frames", "null", status=1)
        invoke("profile", "restore", status=1)
        invoke("preset", "apply", "fps", "flat", status=1)
        invoke("device", "set", "anc", "0", status=1)
        invoke("host", "set", "game_volume", "101", status=2)
        assert invoke("settings", "show") == {}
        settings = home / "saved settings.json"
        invoke("settings", "export", settings)
        assert json.loads(settings.read_bytes()) == {} and settings.stat().st_mode & 0o777 == 0o600
        invoke("settings", "import", settings, status=1)
        settings.write_bytes(b" " * 65537)
        assert invoke("settings", "import", settings, status=1)["code"] == "io_error"
        source = home / "windows.json"
        source.write_text('[{"EQPreset":"CUSTOM","ProfileName":"Game","EQGain_1kHz":2}]')
        assert invoke("windows", "list", source)[0]["name"] == "Game"
        assert invoke("windows", "append", source) == {"imported": 1, "skipped": 0}
        presets = home / ".local/share/inzone-linux/assets/sony-presets.json"
        presets.parent.mkdir(parents=True, exist_ok=True)
        presets.write_text(json.dumps({"presets": {name: {} for name in invoke("preset", "list")}}))
        custom = invoke("profile", "list")[-1]["id"]
        destination = home / "collection.json"
        invoke("windows", "export", custom, destination)
        assert json.loads(destination.read_bytes())[0]["EQGain_1kHz"] == 2
        destination.write_bytes(b"preserved")
        error = invoke("windows", "export-collection", destination, status=1)
        assert error["code"] == "file_exists" and destination.read_bytes() == b"preserved"
        invoke("windows", "export-collection", destination, "--force")
        assert json.loads(destination.read_bytes())[0]["ProfileName"] == "Game"
        assert not list(home.glob("*.inzone-*"))
        assert invoke("personalize", "cleanup-status") == []
        invoke("personalize", "import", source, source, status=1)
        invoke("personalize", "import", source, source, "--replace", status=1)
        unit = home / ".config/systemd/user/inzone-profile-auto.service"
        unit.parent.mkdir(parents=True, exist_ok=True)
        unit.write_text('ExecStart="/usr/bin/inzone-profile" --auto-watch\n')
        result = subprocess.run([client, "--json", "status"], capture_output=True, check=True, timeout=5)
        assert b"Legacy user units" in result.stderr and json.loads(result.stdout)["ok"]
    finally:
        server.terminate()
        _, errors = server.communicate(timeout=5)
        assert server.returncode == 0, errors


if len(sys.argv) == 3:
    with tempfile.TemporaryDirectory(prefix="inzone-cli-") as temporary:
        home = Path(temporary)
        empty = home / "no-activation"
        empty.mkdir()
        environment = dict(os.environ, HOME=temporary, XDG_DATA_HOME=str(empty), XDG_DATA_DIRS=str(empty),
                           XDG_CONFIG_HOME=str(home / ".config"), XDG_STATE_HOME=str(home / ".local/state"))
        # Distributions may add system-wide service directories even when XDG_DATA_DIRS is empty.
        config = home / "test-bus.conf"
        config.write_text("""<busconfig>
          <type>session</type><listen>unix:tmpdir=/tmp</listen>
          <policy context="default">
            <allow own="*"/><allow send_destination="*"/><allow receive_sender="*"/>
          </policy>
        </busconfig>""")
        subprocess.run(["dbus-run-session", "--config-file=" + str(config), "--",
                        sys.executable, __file__, service, client, "private"],
                       env=environment, check=True, timeout=30)
else:
    run(Path.home())
