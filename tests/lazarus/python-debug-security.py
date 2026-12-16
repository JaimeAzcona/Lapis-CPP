# SPDX-License-Identifier: GPL-2.0-or-later
"""Offline security contract checks for the pinned Python debug kit."""
import contextlib
import importlib.util
import io
import os
from pathlib import Path
import shutil
import socket
import sys
import tempfile
import time
from types import SimpleNamespace

sys.dont_write_bytecode = True
kit = Path(sys.argv[1]).resolve()
spec = importlib.util.spec_from_file_location("lapis_bootstrap", kit / "adapter.py")
adapter = importlib.util.module_from_spec(spec)
spec.loader.exec_module(adapter)
checks = 0


def check(value, message):
    global checks
    if not value:
        raise AssertionError(message)
    checks += 1
    print("[PASS]", message)


def rejects(fn, message):
    try:
        fn()
    except RuntimeError:
        check(True, message)
    else:
        raise AssertionError(message)


check(adapter.select_build("cpython", (3, 14), "win-amd64", 0) == "native", "native selection")
check(adapter.select_build("cpython", (3, 10), "win-amd64", 0) == "universal", "3.10 fallback")
check(adapter.select_build("cpython", (3, 15), "win-amd64", 0) == "universal", "future regular fallback")
check(adapter.select_build("cpython", (3, 14), "win-amd64", 0, True) == "universal", "explicit fallback")
rejects(lambda: adapter.select_build("cpython", (3, 14), "win-amd64", 1), "reject free-threaded")
rejects(lambda: adapter.select_build("cpython", (3, 9), "win-amd64", 0), "reject old Python")
rejects(lambda: adapter.select_build("pypy", (3, 10), "win-amd64", 0), "reject other implementation")
for build in ("native", "universal"):
    check(adapter.verify_files(kit, build) == kit / build, "verified " + build)

with tempfile.TemporaryDirectory(prefix="Lapis lock ü ") as tmp:
    copy = Path(tmp)
    wheel = next(kit.glob("*cp314*.whl"))
    shutil.copy2(wheel, copy / wheel.name)
    shutil.copytree(kit / "native", copy / "native")
    victim = copy / "native" / "debugpy" / "__init__.py"
    victim.write_bytes(victim.read_bytes() + b"\\n# altered")
    rejects(lambda: adapter.verify_files(copy, "native"), "reject modified import tree")
    (copy / wheel.name).write_bytes(b"invalid wheel")
    rejects(lambda: adapter.verify_files(copy, "native"), "reject modified wheel")

sys.path.insert(0, str(kit / "native"))
import debugpy
from debugpy import adapter as upstream
from debugpy.adapter import clients, servers

adapter.check_api(debugpy, upstream, clients, servers)
check(True, "pinned private API accepted")
version = debugpy.__version__
try:
    debugpy.__version__ = "wrong"
    rejects(lambda: adapter.check_api(debugpy, upstream, clients, servers), "reject version mismatch")
finally:
    debugpy.__version__ = version
original = servers.wait_for_connection
try:
    servers.wait_for_connection = lambda: None
    rejects(lambda: adapter.check_api(debugpy, upstream, clients, servers), "reject private signature mismatch")
finally:
    servers.wait_for_connection = original

# Exercise debugpy's actual authorization method with a controlled peer response.
secret = "test-only-token-never-log"
upstream.access_token = secret
servers.access_token = secret


class Channel:
    def __init__(self, answer):
        self.answer = answer
        self.closed = False

    def request(self, command, args):
        if command != "pydevdAuthorize" or args["debugServerAccessToken"] != secret:
            raise AssertionError("Unexpected authentication request")
        return {"clientAccessToken": self.answer}

    def close(self):
        self.closed = True


connection = servers.Connection.__new__(servers.Connection)
connection.channel = Channel("wrong")
output = io.StringIO()
with contextlib.redirect_stdout(output), contextlib.redirect_stderr(output):
    rejects(connection.authenticate, "reject wrong token")
check(connection.channel.closed, "rejected channel closed")
connection.channel = Channel(secret)
connection.authenticate()
check(not connection.channel.closed, "accept matching token")
check(secret not in output.getvalue(), "authentication does not print token")
upstream.access_token = None
servers.access_token = None

# A real IPv4 connection must resolve to the expected process, never an arbitrary PID.
class Child:
    def __init__(self, pid):
        self.pid = pid

    def poll(self):
        return None


with socket.socket() as listener:
    listener.bind(("127.0.0.1", 0))
    listener.listen(1)
    local = listener.getsockname()
    with socket.create_connection(local) as client:
        accepted, peer = listener.accept()
        with accepted:
            owner = None
            for _ in range(20):
                owner = adapter.connection_owner(Child(os.getpid()), peer, local)
                if owner:
                    break
                time.sleep(0.05)
            check(owner == os.getpid(), "verify TCP peer ownership")
            check(not adapter.connection_owner(Child(-1), peer, local), "reject foreign TCP peer")
            check(not adapter.connection_owner(Child(os.getpid()), ("127.0.0.2", peer[1]), local),
                  "reject non-loopback peer")
print(f"{checks} offline security checks passed")
