"""Check the native GUI setup bridge with linked files and directories."""

import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile


with tempfile.TemporaryDirectory(prefix="inzone-installer-paths-") as temporary:
    directory = Path(temporary)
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
                Qt.quit()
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
        subprocess.run([str(gui)], env=environment, timeout=10, check=True)
        assert calls.read_text().splitlines() == expected + expected + ["--force"]
