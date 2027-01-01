"""Return old and malformed replies on the private test bus only."""

import ctypes as c
from pathlib import Path
import sys

lib = c.CDLL("libsystemd.so.0")
ptr = c.c_void_p
string = c.c_char_p
handler = c.CFUNCTYPE(c.c_int, ptr, ptr, ptr)


def signature(name, result, *args):
    function = getattr(lib, name)
    function.argtypes = args
    function.restype = result
    return function


get_member = signature("sd_bus_message_get_member", string, ptr)
send = signature("sd_bus_reply_method_return", c.c_int, ptr, string)
error = signature("sd_bus_error_set", c.c_int, ptr, string, string)
process = signature("sd_bus_process", c.c_int, ptr, ptr)
wait = signature("sd_bus_wait", c.c_int, ptr, c.c_uint64)
home = Path.home()


@handler
def reply(message, _, failure):
    mode = (home / "mode").read_text()
    method = get_member(message)
    if mode == "spawn":
        return error(failure, b"org.freedesktop.DBus.Error.Spawn.ChildExited", b"Activation failed")
    if method == b"GetState":
        return send(message, b"s", string((home / "state").read_bytes()))
    if mode == "legacy" and method.endswith(b"WithResult"):
        return error(failure, b"org.freedesktop.DBus.Error.UnknownMethod", b"Old service")
    with (home / "writes").open("ab") as log:
        log.write(method + b"\n")
    if mode == "signature":
        return send(message, b"i", c.c_int(1))
    if mode == "disconnect":
        return error(failure, b"org.freedesktop.DBus.Error.Disconnected", b"Connection lost")
    return send(message, b"s", string(b"{" if mode == "json" else b'{"version":1}'))


if __name__ == "__main__":
    assert sys.argv[1:] == ["private"]
    bus = ptr()
    assert signature("sd_bus_open_user", c.c_int, ptr)(c.byref(bus)) >= 0
    register = signature("sd_bus_add_object", c.c_int, ptr, ptr, string, handler, ptr)
    assert register(bus, None, b"/dev/zeroday0619", reply, None) >= 0
    acquire = signature("sd_bus_request_name", c.c_int, ptr, string, c.c_uint64)
    assert acquire(bus, b"dev.zeroday0619", 0) >= 0
    print("ready", flush=True)
    while True:
        status = process(bus, None)
        if status < 0 or (status == 0 and wait(bus, 10_000_000) < 0):
            sys.exit(1)
