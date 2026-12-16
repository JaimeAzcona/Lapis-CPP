# SPDX-License-Identifier: GPL-2.0-or-later
"""Pinned debugpy adapter entry. Launched by the IDE with -I -S -B."""
import ctypes
import hashlib
import inspect
import msvcrt
import os
from pathlib import Path
import secrets
import socket
import struct
import subprocess
import sys
import sysconfig
import threading
import zipfile

VERSION = "1.8.22"
CONTRACT = "lapis-stdio-v1"
WHEELS = {
    "native": ("cp314-cp314-win_amd64", "d593a330297332ec435f3965c448b6d500e03f33675cf2063178bc76377a788e"),
    "universal": ("py2.py3-none-any", "a9e9d3550e15ca479c59333e90845029190531f0cacfedab3b815a57bd913947"),
}
LOCK_ERROR = ("Incompatible debugpy kit or private API. Restore the verified 1.8.22 kit. "
              "A version change requires new isolation tests.")


def select_build(implementation, version, platform, free_threaded, universal=False):
    if implementation != "cpython" or version < (3, 10) or free_threaded:
        raise RuntimeError("Select standard GIL-enabled CPython 3.10 or newer in Tools > Python Interpreter. "
                           "Free-threaded builds are unsupported.")
    return "native" if version == (3, 14) and platform == "win-amd64" and not universal else "universal"


def verify_files(kit, build):
    tag, expected = WHEELS[build]
    wheel = kit / f"debugpy-{VERSION}-{tag}.whl"
    folder = kit / build
    try:
        with wheel.open("rb") as stream:
            if hashlib.sha256(stream.read()).hexdigest() != expected:
                raise ValueError()
            with zipfile.ZipFile(stream) as package:
                # Validate the actual import tree, including native extensions.
                members = {item.filename for item in package.infolist() if not item.is_dir()}
                actual = {p.relative_to(folder).as_posix() for p in folder.rglob("*") if p.is_file()}
                if members != actual:
                    raise ValueError()
                for member in members:
                    if (folder / member).read_bytes() != package.read(member):
                        raise ValueError()
    except (OSError, ValueError, zipfile.BadZipFile):
        raise RuntimeError(LOCK_ERROR) from None
    return folder


def check_api(debugpy, adapter, clients, servers):
    try:
        signatures = (
            (clients.Client, "sock"), (clients.Client.attach_request, "self request"),
            (servers.Connection, "sock"), (servers.Connection.authenticate, "self"),
            (servers.wait_for_connection, "session predicate timeout"),
            (servers.stop_serving, ""), (servers.connections, ""),
            (debugpy.connect, "__endpoint access_token parent_session_pid"),
            (debugpy.wait_for_client, ""),
        )
        if (debugpy.__version__ != VERSION or adapter.access_token is not None or
                hasattr(clients, "listener") or servers.listener is not None or
                any(list(inspect.signature(fn).parameters) != args.split() for fn, args in signatures)):
            raise ValueError()
    except (AttributeError, TypeError, ValueError):
        raise RuntimeError(LOCK_ERROR) from None


def owned_pid(child, pid):
    if child.poll() is not None:
        return False
    if pid == child.pid:
        return True
    # Windows venv launchers can create one base interpreter child.
    class Entry(ctypes.Structure):
        _fields_ = [("size", ctypes.c_uint32), ("usage", ctypes.c_uint32), ("pid", ctypes.c_uint32),
                    ("heap", ctypes.c_size_t), ("module", ctypes.c_uint32), ("threads", ctypes.c_uint32),
                    ("parent", ctypes.c_uint32), ("priority", ctypes.c_int32), ("flags", ctypes.c_uint32),
                    ("exe", ctypes.c_wchar * 260)]
    kernel = ctypes.windll.kernel32
    kernel.CreateToolhelp32Snapshot.restype = ctypes.c_void_p
    snapshot = ctypes.c_void_p(kernel.CreateToolhelp32Snapshot(2, 0))
    if snapshot.value == ctypes.c_void_p(-1).value:
        raise ctypes.WinError()
    try:
        entry = Entry()
        entry.size = ctypes.sizeof(entry)
        valid = kernel.Process32FirstW(snapshot, ctypes.byref(entry))
        while valid:
            if entry.pid == pid:
                return entry.parent == child.pid and child.poll() is None
            valid = kernel.Process32NextW(snapshot, ctypes.byref(entry))
        return False
    finally:
        kernel.CloseHandle(snapshot)


def connection_owner(child, peer, local):
    # Windows TCP_TABLE_OWNER_PID_ALL, IPv4. Verify the peer process before
    # handing even the first byte of an accepted connection to debugpy.
    if local[0] != "127.0.0.1" or peer[0] != local[0]:
        return False
    table = ctypes.windll.iphlpapi.GetExtendedTcpTable
    size = ctypes.c_ulong()
    for _ in range(4):
        buf = ctypes.create_string_buffer(size.value)
        result = table(buf, ctypes.byref(size), False, socket.AF_INET, 5, 0)
        if result == 122:  # ERROR_INSUFFICIENT_BUFFER
            continue
        if result != 0:
            return False
        for i in range(struct.unpack_from("<I", buf)[0]):
            state, addr, port, remote, other, owner = struct.unpack_from("<6I", buf, 4 + i * 24)
            if (state == 5 and addr == remote == 0x0100007F and
                    socket.ntohs(port & 65535) == peer[1] and socket.ntohs(other & 65535) == local[1]):
                return owner if owned_pid(child, owner) else None
        return False
    return False


def spawn(folder, port, token, argv, environment):
    # The IDE's non-breakaway kill-on-close job is inherited at creation.
    read_fd, write_fd = os.pipe()
    with os.fdopen(read_fd, "rb") as reader, os.fdopen(write_fd, "wb") as writer:
        handle = msvcrt.get_osfhandle(reader.fileno())
        os.set_handle_inheritable(handle, True)
        startup = subprocess.STARTUPINFO()
        startup.lpAttributeList = {"handle_list": [handle]}
        cmd = [sys.executable, str(folder.parent / "debuggee.py"), str(handle), str(folder), *argv]
        child = subprocess.Popen(cmd, executable=sys.executable, env=environment, close_fds=True,
                                 startupinfo=startup, creationflags=subprocess.CREATE_NEW_CONSOLE)
        writer.write(f"{port} {token}".encode("ascii"))
    return child


def main():
    if len(sys.argv) < 3 or sys.argv[1] not in ("auto", "universal") or not os.path.isabs(sys.argv[2]):
        raise RuntimeError("Invalid Python debugger launch.")
    build = select_build(sys.implementation.name, sys.version_info[:2], sysconfig.get_platform(),
                         sysconfig.get_config_var("Py_GIL_DISABLED"), sys.argv[1] == "universal")
    folder = verify_files(Path(__file__).resolve().parent, build)
    environment = os.environ.copy()
    for key in list(os.environ):
        if key.startswith(("DEBUGPY_", "PYDEVD_")):
            del os.environ[key]
    sys.path.insert(0, str(folder))
    try:
        import debugpy
        from debugpy import adapter
        from debugpy.adapter import clients, servers
        check_api(debugpy, adapter, clients, servers)
    except Exception:
        raise RuntimeError(LOCK_ERROR) from None

    # Upstream sets this attribute only in serve(). No TCP DAP client.
    clients.listener = None
    adapter.access_token = secrets.token_hex(32)
    ready = threading.Event()
    child = None
    failure = None
    listener = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
    listener.setsockopt(socket.SOL_SOCKET, socket.SO_EXCLUSIVEADDRUSE, 1)
    listener.bind(("127.0.0.1", 0))
    listener.listen(1)
    listener.settimeout(8)
    servers.listener = listener

    def accept_owned(session, predicate, timeout=None):
        # The pinned attach handler has already obtained this listener's address.
        # No clients.serve(), launcher socket, runInTerminal or network DAP.
        nonlocal child, failure
        try:
            if child is not None or clients.listener is not None or servers.listener is not listener:
                raise RuntimeError(LOCK_ERROR)
            local = listener.getsockname()
            child = spawn(folder, local[1], adapter.access_token, sys.argv[2:], environment)
            sock, peer = listener.accept()
            servers.stop_serving()
            pid = connection_owner(child, peer, local)
            if not pid:
                sock.close()
                raise RuntimeError("Python debugger connection ownership check failed.")
            sock.settimeout(None)
            conn = servers.Connection(sock)  # pydevdAuthorize, then pydevdSystemInfo
            if conn not in servers.connections() or conn.pid != pid or not predicate(conn):
                raise RuntimeError("Python debugger authentication failed.")
            session.client.channel.send_event("lapisConnected", {"pid": pid})
            return conn
        except Exception as exc:
            failure = str(exc) if isinstance(exc, RuntimeError) else "Could not connect the Python debuggee."
            raise
        finally:
            ready.set()

    servers.wait_for_connection = accept_owned
    client = clients.Client("stdio")
    client.channel.send_event("lapisAdapter", {"build": build, "version": VERSION, "contract": CONTRACT})
    if not ready.wait(10):
        raise RuntimeError("Python debugger startup timed out.")
    if failure:
        raise RuntimeError(failure)
    code = child.wait()
    try:
        client.channel.send_event("exited", {"exitCode": code})
    finally:
        # The stdio reader may still be blocked. No Python cleanup may join it.
        os._exit(code if 0 <= code <= 255 else 1)


if __name__ == "__main__":
    try:
        main()
    except Exception as exc:
        print(str(exc) if isinstance(exc, RuntimeError) else "Python debugger startup failed: " + type(exc).__name__,
              file=sys.stderr, flush=True)
        os._exit(1)
