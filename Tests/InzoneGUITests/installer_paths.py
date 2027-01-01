"""Check the native GUI setup bridge with linked files and directories."""

import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile


def check_gui(gui, environment, timeout=10):
    # The Qt application may return zero even after QML calls Qt.exit with an error.
    probe = dict(environment, QT_LOGGING_RULES="qml.debug=true", QT_FORCE_STDERR_LOGGING="1",
                 QT_MESSAGE_PATTERN="%{message}")
    try:
        result = subprocess.run([str(gui)], env=probe, timeout=timeout, stdout=subprocess.PIPE,
                                stderr=subprocess.STDOUT)
    except subprocess.TimeoutExpired as error:
        detail = (error.stdout or b"").decode(errors="replace")
        raise AssertionError(f"Desktop probe timed out after {timeout}s.\n{detail}") from error
    if result.returncode or b"inzone-fixture-success" not in result.stdout.splitlines():
        detail = result.stdout.decode(errors="replace")
        raise AssertionError(f"Desktop probe failed with exit {result.returncode}.\n{detail}")


def check_diagnostics(directory):
    stub = directory / "failing-probe"
    for case, command in [("missing", "exit 0"), ("failed", "exit 7"), ("timeout", "exec /bin/sleep 3")]:
        stub.write_text(f"#!/bin/sh\necho diagnostic-{case} >&2\n{command}\n")
        stub.chmod(0o755)
        try:
            check_gui(stub, {}, timeout=0.5)
        except AssertionError as error:
            assert f"diagnostic-{case}" in str(error), error
        else:
            raise AssertionError(f"Accepted {case} probe")


with tempfile.TemporaryDirectory(prefix="inzone-installer-paths-") as temporary:
    prefix = Path(temporary)
    check_diagnostics(prefix)
    directory = prefix / "bin"
    directory.mkdir()
    gui = directory / "inzone-gui"
    shutil.copy2(sys.argv[1], gui)
    downloads = directory / "Downloads"
    downloads.mkdir()
    installer = downloads / "INZONE Hub.exe"
    installer.touch()
    (directory / "Linked downloads").symlink_to(downloads, target_is_directory=True)
    link = directory / "Selected installer.exe"
    link.symlink_to(installer)
    calls = directory / "setup-calls"
    helper = directory / "inzone-tools"
    helper.write_text("""#!/bin/sh
printf '%s\\n' "$@" >> "$INZONE_TEST_SETUP_CALLS"
case " $* " in *" --force "*) exit 0 ;; *) exit 3 ;; esac
""")
    helper.chmod(0o755)
    template = """import QtQuick
Window {
    id: app
    required property QtObject backend
    visible: true
    Timer {
        interval: 20; repeat: true; running: true
        property bool started: false
        onTriggered: {
            app.backend.poll()
            if (!started) {
                started = true
                let entries = JSON.parse(app.backend.installerDirectory(TEST_DIRECTORY)).entries
                if (!entries.some(row => row.name === "Linked downloads" && row.directory)) {
                    console.error("The file picker hid a linked directory"); Qt.exit(1); return
                }
                app.backend.startSetup(TEST_INSTALLER, false)
            } else if (app.backend.setupStage === "confirm") {
                app.backend.startSetup(TEST_INSTALLER, true)
            } else if (app.backend.setupStage === "done") {
                console.log("inzone-fixture-success"); Qt.quit()
            } else if (app.backend.setupStage === "error") {
                console.error(app.backend.setupDetail); Qt.exit(1)
            }
        }
    }
}"""
    environment = dict(os.environ, HOME=temporary, QT_QPA_PLATFORM="offscreen", QT_QUICK_BACKEND="software",
                       INZONE_TEST_SETUP_CALLS=str(calls))
    for selection, expected in [(link.as_uri(), ["setup", "--installer", str(installer)]), ("", ["setup", "--auto"])]:
        calls.unlink(missing_ok=True)
        (directory / "Main.qml").write_text(template.replace("TEST_DIRECTORY", json.dumps(str(directory)))
                                           .replace("TEST_INSTALLER", json.dumps(selection)))
        check_gui(gui, environment)
        assert calls.read_text().splitlines() == expected + expected + ["--force"]

    # A private session with no activation files must offer an actionable installation step.
    (directory / "Main.qml").write_text("""import QtQuick
Window {
    id: app
    required property QtObject backend
    visible: true
    Component.onCompleted: backend.refresh()
    Timer {
        running: true; repeat: true; interval: 20
        onTriggered: {
            app.backend.poll()
            if (app.backend.refreshing) return
            if (app.backend.connected || app.backend.errorMessage.indexOf("make install") < 0) {
                console.error(app.backend.errorMessage); Qt.exit(1)
            } else { console.log("inzone-fixture-success"); Qt.quit() }
        }
    }
}""")
    check_gui(gui, environment)

    repair = prefix / "libexec/inzone-linux/repair-system"
    repair.parent.mkdir(parents=True)
    repair.write_text("""#!/bin/sh
printf '%s\\n' "$@" >> "$INZONE_TEST_SETUP_CALLS"
case "$1" in
    --check) echo "The system DSP plugin needs repair."; exit "$CHECK_STATUS" ;;
    --request) exit "$AUTH_STATUS" ;;
    *) exit 2 ;;
esac
""")
    repair.chmod(0o755)
    bridge = """import QtQuick
Window {
    id: app
    required property QtObject backend
    Timer {
        running: true; repeat: true; interval: 20
        property int phase: 0
        onTriggered: {
            app.backend.poll()
            if (phase === 0) { app.backend.checkSystemFiles(); phase++; return }
            let stage = app.backend.systemRepairStage
            if (stage === "checking" || stage === "running") return
            if (phase === 1) {
                if (stage !== CHECK_STAGE) { console.error(stage); Qt.exit(1); return }
                app.backend.repairSystemFiles(); phase++; return
            }
            if (stage !== RESULT || !app.backend.systemRepairDetail.includes(DETAIL)) {
                console.error(stage, app.backend.systemRepairDetail); Qt.exit(2); return
            }
            console.log("inzone-fixture-success"); Qt.quit()
        }
    }
}"""
    for desktop in ("KDE", "GNOME"):
        for check, auth, result, detail in [(0, 0, "idle", ""), (10, 126, "required", "cancelled"),
                                            (10, 127, "required", "denied"), (10, 0, "done", "ready")]:
            calls.unlink(missing_ok=True)
            (directory / "Main.qml").write_text(bridge.replace("CHECK_STAGE", json.dumps("required" if check else "idle"))
                                               .replace("RESULT", json.dumps(result)).replace("DETAIL", json.dumps(detail)))
            env = dict(environment, XDG_CURRENT_DESKTOP=desktop, CHECK_STATUS=str(check), AUTH_STATUS=str(auth))
            check_gui(gui, env)
            assert calls.read_text().splitlines() == (["--check", "--request"] if check else ["--check"])
