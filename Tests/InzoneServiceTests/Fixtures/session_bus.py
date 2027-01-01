"""Exercise the real D-Bus server and Embedded Swift client on an isolated session bus."""

import ctypes
import json
import os
import select
import shutil
from pathlib import Path
import subprocess
import sys
import tempfile
import time

service_binary, client_library = sys.argv[1:3]
client = ctypes.CDLL(client_library)
client.inzone_dbus_call.argtypes = [
    ctypes.c_char_p, ctypes.c_char_p, ctypes.c_char_p, ctypes.c_int32,
    ctypes.POINTER(ctypes.c_void_p), ctypes.POINTER(ctypes.c_void_p),
]
client.inzone_dbus_call.restype = ctypes.c_int
client.inzone_dbus_free.argtypes = [ctypes.c_void_p]


client.inzone_dbus_call_full.argtypes = [
    ctypes.c_char_p, ctypes.c_char_p, ctypes.c_char_p, ctypes.c_int32, ctypes.c_int, ctypes.c_int,
    ctypes.POINTER(ctypes.c_void_p), ctypes.POINTER(ctypes.c_int),
    ctypes.POINTER(ctypes.c_void_p), ctypes.POINTER(ctypes.c_void_p),
]


def wait_for_marker(stream, marker, timeout):
    """Read raw chunks so buffered warnings cannot hide a later marker."""
    limit = time.monotonic() + timeout
    received = bytearray()
    while marker not in received:
        remaining = limit - time.monotonic()
        if remaining <= 0 or not select.select([stream], [], [], remaining)[0]:
            raise AssertionError(f"Timed out waiting for {marker!r}: {received[-4096:]!r}")
        block = os.read(stream.fileno(), 4096)
        if not block:
            raise AssertionError(f"GUI exited before {marker!r}: {received[-4096:]!r}")
        received.extend(block)
    return bytes(received)


def transfer(method, first="", value=0, fd1=-1, fd2=-1, expected_error=None):
    reply, name, message = ctypes.c_void_p(), ctypes.c_void_p(), ctypes.c_void_p()
    output = ctypes.c_int(-1)
    result = client.inzone_dbus_call_full(
        method.encode(), first.encode(), b"", value, fd1, fd2, ctypes.byref(reply), ctypes.byref(output),
        ctypes.byref(name), ctypes.byref(message))
    try:
        if expected_error:
            assert result < 0 and name.value and ctypes.string_at(name).decode().endswith(expected_error), method
            return
        assert result == 0, ctypes.string_at(message) if message.value else method
        if output.value >= 0:
            assert not os.get_inheritable(output.value)
            return json.loads(os.pread(output.value, 16 * 1024 * 1024, 0))
        return json.loads(ctypes.string_at(reply))
    finally:
        if output.value >= 0:
            os.close(output.value)
        for item in (reply, name, message):
            client.inzone_dbus_free(item)


def call(method, first="", second="", value=0):
    response = ctypes.c_void_p()
    error = ctypes.c_void_p()
    result = client.inzone_dbus_call(
        method.encode(), first.encode(), second.encode(), value,
        ctypes.byref(response), ctypes.byref(error),
    )
    try:
        if result < 0:
            message = ctypes.string_at(error).decode() if error.value else "No error message"
            raise RuntimeError(message)
        return json.loads(ctypes.string_at(response).decode())
    finally:
        client.inzone_dbus_free(response)
        client.inzone_dbus_free(error)


def rejected(method, first="", second="", value=0, message=None):
    try:
        call(method, first, second, value)
    except RuntimeError as error:
        if message:
            assert message in str(error), str(error)
    else:
        raise AssertionError(f"{method} unexpectedly succeeded")


with tempfile.TemporaryDirectory(prefix="inzone-dbus-test-") as directory:
    environment = dict(os.environ, HOME=directory)
    service = subprocess.Popen([service_binary, "--offline"], env=environment,
                               stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
    try:
        deadline = time.monotonic() + 5
        while True:
            ownership = subprocess.check_output([
                "busctl", "--user", "call", "org.freedesktop.DBus", "/org/freedesktop/DBus",
                "org.freedesktop.DBus", "NameHasOwner", "s", "dev.zeroday0619",
            ], text=True)
            if "true" in ownership:
                break
            if service.poll() is not None or time.monotonic() > deadline:
                raise RuntimeError("The isolated service did not acquire its bus name.")
            time.sleep(0.02)
        state = call("GetState")
        assert state["version"] == 1
        assert state["supports_inactive_edits"] and state["supports_playback_volume"]
        assert state["active_profile"] == "original"
        assert state["device"]["connected"] is False
        assert len(state["profiles"]) == 5
        assert state["playback_frame_choices"] == [32, 64, 128, 256, 512]
        defaults = {"fps": 128, "music": 512, "voice": 256, "balanced": 256, "surround": 256}
        for profile in state["profiles"]:
            assert profile["template_playback_frames"] == defaults[profile["template"]]
            assert profile["playback_frames_inherited"] is True
            assert profile["options"]["playback_frames"] == defaults[profile["template"]]
        assert len(state["device_fields"]) == 14
        assert "bass_boost" in state["presets"]
        if len(sys.argv) > 3:
            diagnostics = Path(directory, "gui.json")
            subprocess.run(
                [sys.argv[3], "--smoke-test", "--diagnostics", str(diagnostics)],
                env=dict(environment, QT_QPA_PLATFORM="offscreen", QT_QUICK_BACKEND="software"),
                timeout=15, check=True,
            )
            displayed = json.loads(diagnostics.read_text())["availableProfileCount"]
            assert displayed == len(state["profiles"]), f"The desktop displayed {displayed} profiles from the service."
            # Both lines can be ready before the first read. Keep the writer open.
            read_fd, write_fd = os.pipe()
            try:
                with os.fdopen(read_fd, "rb", buffering=0) as stream:
                    os.write(write_fd, b"warning\nwaiting-for-cli\n")
                    wait_for_marker(stream, b"waiting-for-cli", 1)
            finally:
                os.close(write_fd)
            # The probe refreshes once. Only a StateChanged notification can reveal the CLI edit.
            probe = Path(directory, "gui-probe")
            probe.mkdir()
            desktop = probe / "inzone-gui"
            shutil.copy2(sys.argv[3], desktop)
            (probe / "Main.qml").write_text("""import QtQuick
Window {
    id: window
    visible: true
    required property QtObject backend
    Component.onCompleted: backend.refresh()
    Timer {
        interval: 25; repeat: true; running: true
        property bool ready: false
        onTriggered: {
            window.backend.poll()
            if (!window.backend.connected || window.backend.refreshing) return
            let state = JSON.parse(window.backend.stateJSON)
            if (!ready) { ready = true; console.log("waiting-for-cli") }
            if (state.profiles.some(row => row.name === "From inzonectl")) {
                if (state.result || window.backend.busy || window.backend.notice.length > 0) Qt.exit(2)
                else { console.log("cli-change-observed"); Qt.quit() }
            }
        }
    }
    Timer { interval: 17000; running: true; onTriggered: Qt.exit(3) }
}
""")
            probe_env = dict(environment, QT_QPA_PLATFORM="offscreen", QT_QUICK_BACKEND="software",
                             QT_LOGGING_RULES="qml.debug=true", QT_FORCE_STDERR_LOGGING="1",
                             QT_MESSAGE_PATTERN="%{message}")
            gui = subprocess.Popen([desktop], stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                                   env=probe_env, bufsize=0)
            try:
                initial = wait_for_marker(gui.stdout, b"waiting-for-cli", 6)
                created = subprocess.check_output(
                    [Path(service_binary).with_name("inzonectl"), "--json", "profile", "create", "From inzonectl"],
                    env=environment, timeout=4)
                diagnostics, _ = gui.communicate(timeout=6)
                assert gui.returncode == 0 and b"cli-change-observed" in diagnostics, initial + diagnostics
                call("DeleteProfile", json.loads(created)["data"]["id"])
            finally:
                if gui.poll() is None:
                    gui.terminate()
                    gui.wait(timeout=3)
        introspection = subprocess.check_output([
            "busctl", "--user", "--xml-interface", "introspect",
            "dev.zeroday0619", "/dev/zeroday0619",
        ], text=True)
        assert 'interface name="dev.zeroday0619.Control1"' in introspection
        assert 'signal name="StateChanged"' in introspection
        properties = ["busctl", "--user", "call", "dev.zeroday0619", "/dev/zeroday0619",
                      "org.freedesktop.DBus.Properties", "GetAll", "s"]
        assert subprocess.check_output(properties + ["dev.zeroday0619.Control1"], text=True).strip() == "a{sv} 0"
        assert subprocess.run(properties + ["dev.zeroday0619.Missing"], capture_output=True).returncode != 0
        for method in ("SetProfileOptions", "CreateProfile", "ApplyPreset"):
            assert f'method name="{method}"' in introspection
            assert f'method name="{method}WithResult"' in introspection
        # Existing clients still call the original names directly.
        subprocess.check_output([
            "busctl", "--user", "call", "dev.zeroday0619", "/dev/zeroday0619",
            "dev.zeroday0619.Control1", "CreateProfile", "ss", "Legacy", "music",
        ], text=True)
        legacy_id = next(p["id"] for p in call("GetState")["profiles"] if p["name"] == "Legacy")
        call("DeleteProfile", legacy_id)
        state = call("CreateProfile", "D-Bus profile", "voice")
        profile = next(profile for profile in state["profiles"] if not profile["built_in"])
        identifier = profile["id"]
        assert state["result"] == {"id": identifier}
        clone = call("CloneProfile", identifier, "")
        clone_id = clone["result"]["id"]
        assert clone_id != identifier and clone["profiles"][-1]["template"] == "voice"
        assert "result" not in call("GetState")
        call("DeleteProfile", clone_id)
        state = call("RenameProfile", identifier, "D-Bus renamed")
        assert state["profiles"][-1]["name"] == "D-Bus renamed"
        state = call("BindApplication", "inzone-test-app", identifier, -7)
        assert state["automation"]["rules"] == [
            {"app": "inzone-test-app", "profile": identifier, "priority": -7}
        ]
        rejected("DeleteProfile", identifier, message="Remove automatic rules")
        state = call("RemoveApplication", "inzone-test-app")
        assert state["automation"]["rules"] == []
        state = call("DeleteProfile", identifier)
        assert len(state["profiles"]) == 5
        rejected("SetProfileOptions", "balanced", '{"playback_frames":48}', message="playback_frames")
        rejected("SetProfileOptions", "balanced", '{"playback_frames":128}', message="offline")
        rejected("SetProfileOptions", "voice", '{"mic_agc":1}', message="must be a boolean")
        rejected("SetProfileOptions", "voice", '{"mic_agc":true}', message="offline")
        rejected("SetDeviceField", "firmware", value=1, message="Unknown device field")
        rejected("SetDeviceField", "anc", value=0, message="offline")
        rejected("SetHostField", "mic_volume", value=50, message="offline")
        rejected("SetPlaybackVolume", "inzone.sony-downmix", value=50, message="offline")
        rejected("SetPlaybackVolume", "inzone.sony-downmix", value=101, message="0 to 100")
        rejected("ActivateProfile", "voice", message="offline")
        rejected("ApplyPreset", "music", "bass_boost", message="offline")
        rejected("SetAutomationEnabled", value=1, message="offline")
        rejected("Unknown", message="Unknown D-Bus method")
        assert call("ExportSettings") == {}
        assert call("GetPersonalizationCleanupStatus") == []
        transfer("ImportSettings", "{}" + " " * 65535, expected_error=".InvalidRequest")
        transfer("ImportSettings", "{}", expected_error=".OperationFailed")
        assert transfer("ExportWindowsCollection") == []
        with tempfile.TemporaryFile() as input_file:
            fd = input_file.fileno()
            payload = [{"ProfileName": "From file", "EQPreset": "CUSTOM", "EQGain_1kHz": 3}]
            input_file.write(json.dumps(payload).encode())
            input_file.flush()
            offset = input_file.tell()
            listed = transfer("ListWindows", fd1=fd)
            assert listed[0]["index"] == 1 and listed[0]["name"] == "From file"
            assert os.lseek(fd, 0, os.SEEK_CUR) == offset
            transfer("ImportWindows", "music", 0, fd, expected_error=".InvalidRequest")
            transfer("ImportWindows", "music", 1, fd, expected_error=".OperationFailed")
            transfer("ReplaceWindowsCollection", fd1=fd, expected_error=".OperationFailed")
            transfer("ImportPersonalization", fd1=fd, fd2=fd, expected_error=".OperationFailed")
            result = transfer("ImportWindowsCollection", fd1=fd)
            assert result["result"] == {"imported": 1, "skipped": 0}
            presets = Path(directory, ".local/share/inzone-linux/assets/sony-presets.json")
            presets.parent.mkdir(parents=True, exist_ok=True)
            presets.write_text(json.dumps({"presets": {key: {} for key in state["presets"]}}))
            exported = transfer("ExportWindows", result["profiles"][-1]["id"])
            assert exported[0]["EQGain_1kHz"] == 3
            assert transfer("ExportWindowsCollection")[0]["ProfileName"] == "From file"
            input_file.truncate(16 * 1024 * 1024 + 1)
            transfer("ListWindows", fd1=fd, expected_error=".InvalidRequest")
        read_end, write_end = os.pipe()
        try:
            transfer("ListWindows", fd1=read_end, expected_error=".InvalidRequest")
        finally:
            os.close(read_end)
            os.close(write_end)
        malformed = subprocess.run([
            "busctl", "--user", "call", "dev.zeroday0619",
            "/dev/zeroday0619", "dev.zeroday0619.Control1",
            "SetHostField", "ss", "mic_volume", "50",
        ], capture_output=True, text=True)
        assert malformed.returncode != 0
        assert not Path(directory, ".config/wireplumber").exists()
        print("D-Bus integration passed: introspection, Embedded Swift client signatures, profile CRUD, rules, validation, and offline isolation.")
    finally:
        service.terminate()
        stdout, stderr = service.communicate(timeout=5)
        assert service.returncode == 0, (service.returncode, stdout, stderr)
