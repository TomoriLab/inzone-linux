"""Run one legacy command against a private service with fixture-only audio and HID."""
import fcntl
import os
from pathlib import Path
import subprocess
import sys
import time


if len(sys.argv) < 2 or sys.argv[1] != "--private":
    config = Path.cwd() / "private-bus.conf"
    config.write_text("""<busconfig>
      <type>session</type><listen>unix:tmpdir=/tmp</listen>
      <policy context="default">
        <allow own="*"/><allow send_destination="*"/><allow receive_sender="*"/>
      </policy>
    </busconfig>""")
    os.execv("/usr/bin/dbus-run-session", [
        "dbus-run-session", "--dbus-daemon=/usr/bin/dbus-daemon", "--config-file=" + str(config),
        "--", sys.executable, __file__, "--private", *sys.argv[1:],
    ])

# The service must never probe the physical dongle in these fixtures.
lock = Path.home() / ".config/inzone-h9-ii/device.lock"
lock.parent.mkdir(parents=True, exist_ok=True)
with lock.open("a") as handle:
    fcntl.flock(handle, fcntl.LOCK_EX)
    service = subprocess.Popen([sys.argv[2]], stdout=subprocess.DEVNULL, stderr=subprocess.PIPE)
    try:
        deadline = time.monotonic() + 4
        while True:
            owner = subprocess.check_output([
                "/usr/bin/busctl", "--user", "call", "org.freedesktop.DBus", "/org/freedesktop/DBus",
                "org.freedesktop.DBus", "NameHasOwner", "s", "dev.zeroday0619",
            ])
            if b"true" in owner:
                break
            assert service.poll() is None and time.monotonic() < deadline
            time.sleep(0.01)
        result = subprocess.run(sys.argv[3:], timeout=8)
    finally:
        service.terminate()
        _, errors = service.communicate(timeout=2)
        assert service.returncode == 0, errors
    sys.exit(result.returncode)
