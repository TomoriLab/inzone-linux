"""Check both blur protocols with libwayland on a private socket pair."""
import ctypes as c
import socket
import struct
import sys

ptr, uint = c.c_void_p, c.c_uint32
client = c.CDLL("libwayland-client.so.0")
blur = c.CDLL(sys.argv[1])
repaint = c.CFUNCTYPE(None, ptr)


def signature(function, result, *args):
    function.argtypes = args
    function.restype = result


signature(client.wl_display_connect_to_fd, ptr, c.c_int)
signature(client.wl_display_disconnect, None, ptr)
signature(client.wl_display_flush, c.c_int, ptr)
signature(client.wl_display_dispatch, c.c_int, ptr)
signature(client.wl_proxy_create, ptr, ptr, ptr)
signature(client.wl_proxy_get_id, uint, ptr)
signature(client.wl_proxy_destroy, None, ptr)
signature(blur.inzone_blur_create, ptr, ptr, ptr, ptr, ptr, ptr, repaint)
signature(blur.inzone_blur_destroy, None, ptr)
signature(blur.inzone_blur_update, None, ptr, ptr, c.c_bool)
signature(blur.inzone_blur_surface_destroyed, None, ptr)


def interface(name):
    return c.addressof(c.c_char.in_dll(client, name + "_interface"))


def exercise(legacy):
    peer, connection = socket.socketpair()
    peer.settimeout(2)
    display = client.wl_display_connect_to_fd(connection.detach())
    assert display
    compositor = client.wl_proxy_create(display, interface("wl_compositor"))
    surface = client.wl_proxy_create(display, interface("wl_surface"))
    surface_id = client.wl_proxy_get_id(surface)
    updates = []
    changed = repaint(lambda _: updates.append(True))
    context = blur.inzone_blur_create(display, compositor, interface("wl_surface"), interface("wl_region"),
                                      None, changed)
    assert context

    def event(target, opcode, payload):
        size = len(payload) + 8
        peer.sendall(struct.pack("=II", target, (size << 16) | opcode) + payload)
        assert client.wl_display_dispatch(display) >= 0

    def requests():
        assert client.wl_display_flush(display) >= 0
        data = peer.recv(4096)
        packets = []
        while data:
            target, header = struct.unpack_from("=II", data)
            size = header >> 16
            assert 8 <= size <= len(data)
            packets.append((target, header & 0xffff, data[8:size]))
            data = data[size:]
        return packets

    def word(data):
        return struct.unpack("=I", data)[0]

    try:
        registry = word(requests()[0][2])
        name = b"org_kde_kwin_blur_manager\0" if legacy else b"ext_background_effect_manager_v1\0"
        notification = struct.pack("=II", 10, len(name)) + name + bytes(-len(name) % 4) + struct.pack("=I", 1)
        event(registry, 0, notification)
        binding, = requests()
        assert binding[:2] == (registry, 0) and name in binding[2]
        manager = word(binding[2][-4:])
        blur.inzone_blur_update(context, surface, True)
        if not legacy:
            assert not updates
            event(manager, 0, struct.pack("=I", 1))
        messages = requests()
        effect, target = struct.unpack("=II", messages[0][2])
        assert messages[0][:2] == (manager, 0 if legacy else 1) and target == surface_id
        if legacy:
            assert messages[1:] == [(effect, 1, bytes(4)), (effect, 0, b"")]
        else:
            region = word(messages[1][2])
            assert messages[1][:2] == (client.wl_proxy_get_id(compositor), 1)
            assert messages[2] == (region, 1, struct.pack("=iiii", 0, 0, 2**31 - 1, 2**31 - 1))
            assert messages[3:] == [(effect, 1, struct.pack("=I", region)), (region, 0, b"")]
        assert len(updates) == 1
        blur.inzone_blur_update(context, surface, True)
        blur.inzone_blur_update(context, surface, False)
        if legacy:
            assert requests() == [(manager, 1, struct.pack("=I", surface_id)), (effect, 2, b"")]
        else:
            assert requests() == [(effect, 0, b"")]
        blur.inzone_blur_update(context, surface, True)
        recreated = word(requests()[0][2][:4])
        blur.inzone_blur_surface_destroyed(context)
        assert requests() == [(recreated, 2 if legacy else 0, b"")]
        event(registry, 1, struct.pack("=I", 10))
        if not legacy:
            assert requests() == [(manager, 0, b"")]
    finally:
        blur.inzone_blur_destroy(context)
        client.wl_proxy_destroy(surface)
        client.wl_proxy_destroy(compositor)
        client.wl_display_disconnect(display)
        peer.close()


exercise(False)
exercise(True)
