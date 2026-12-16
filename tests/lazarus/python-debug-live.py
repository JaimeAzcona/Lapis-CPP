"""Offline DAP integration against both shipped builds. No pip or external services."""
import ctypes
import importlib.util
import json
import os
from pathlib import Path
import queue
import socket
import subprocess
import sys
import tempfile
import threading
import time
import venv

kit = Path(sys.argv[1]).resolve()
checks = 0


def check(ok, message):
    global checks
    if not ok:
        raise AssertionError(message)
    checks += 1
    print("[PASS]", message, flush=True)


kernel = ctypes.WinDLL("kernel32", use_last_error=True)
kernel.CreateJobObjectW.restype = ctypes.c_void_p
kernel.OpenProcess.restype = ctypes.c_void_p


class Peer:
    def __init__(self, python, script, build="auto", *args):
        self.job = ctypes.c_void_p(kernel.CreateJobObjectW(None, None))
        if not self.job:
            raise ctypes.WinError(ctypes.get_last_error())
        self.seq = 0
        self.messages = queue.Queue()
        self.pending = []
        self.events = []
        self.child = None
        self.proc = subprocess.Popen([python, "-I", "-S", "-B", kit / "adapter.py", build, script, *args],
                                     cwd=script.parent.parent, stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                                     stderr=subprocess.PIPE, env=dict(os.environ, LAPIS_PROOF="ü ok"))
        if not kernel.AssignProcessToJobObject(self.job, ctypes.c_void_p(int(self.proc._handle))):
            self.proc.kill()
            raise ctypes.WinError(ctypes.get_last_error())
        threading.Thread(target=self.read, daemon=True).start()

    def read(self):
        pipe = self.proc.stdout
        try:
            while header := pipe.readline():
                length = int(header.split(b":")[1])
                if pipe.readline() != b"\r\n":
                    raise ValueError("Bad DAP header")
                self.messages.put(json.loads(pipe.read(length)))
        finally:
            self.messages.put(None)

    def send(self, name, **args):
        self.seq += 1
        data = json.dumps(dict(seq=self.seq, type="request", command=name, arguments=args)).encode()
        self.proc.stdin.write(f"Content-Length: {len(data)}\r\n\r\n".encode() + data)
        self.proc.stdin.flush()
        return self.seq

    def take(self, key, value):
        deadline = time.monotonic() + 15
        while True:
            for i, m in enumerate(self.pending):
                if m.get(key) == value:
                    return self.pending.pop(i)
            try:
                msg = self.messages.get(timeout=max(0, deadline - time.monotonic()))
            except queue.Empty:
                raise AssertionError((key, value, self.events, self.pending))
            if msg is None:
                raise AssertionError((key, value, self.events, self.proc.stderr.read(), self.pending))
            if msg["type"] == "request":
                raise AssertionError("Unexpected reverse request")
            if msg["type"] == "event":
                self.events.append(msg["event"])
            self.pending.append(msg)

    def reply(self, seq):
        msg = self.take("request_seq", seq)
        if not msg["success"]:
            raise AssertionError(msg)
        return msg.get("body", {})

    def request(self, name, **args):
        return self.reply(self.send(name, **args))

    def event(self, name):
        return self.take("event", name).get("body", {})

    def start(self, script, lines, build, raised=False):
        info = self.event("lapisAdapter")
        check(info == dict(build=build, version="1.8.22", contract="lapis-stdio-v1"), "locked " + build)
        caps = self.request("initialize", adapterID="debugpy", pathFormat="path", linesStartAt1=True,
                            columnsStartAt1=True, supportsRunInTerminalRequest=False)
        check("uncaught" in [f["filter"] for f in caps["exceptionBreakpointFilters"]], "exception capability")
        attach = self.send("attach", connect={}, justMyCode=True, subProcess=False, redirectOutput=False)
        endpoint = self.event("debugpyWaitingForServer")
        check(endpoint["host"] == "127.0.0.1" and endpoint["port"] > 0, "ephemeral internal loopback")
        pid = self.event("lapisConnected")["pid"]
        self.child = ctypes.c_void_p(kernel.OpenProcess(0x101000, False, pid))
        owned = ctypes.c_int()
        check(self.child and kernel.IsProcessInJob(self.child, self.job, ctypes.byref(owned)) and owned.value,
              f"child PID {pid} contained in job of adapter PID {self.proc.pid}")
        self.event("initialized")
        active = subprocess.check_output([os.path.join(os.environ["SystemRoot"], "System32", "netstat.exe"),
                                          "-ano", "-p", "tcp"], text=True, errors="replace")
        check(not any(len(row) == 5 and row[-1] in (str(pid), str(self.proc.pid)) and row[2] == "0.0.0.0:0"
                      for row in map(str.split, active.splitlines())), "no open adapter or child TCP listener")
        points = self.request("setBreakpoints", source={"path": str(script)},
                              breakpoints=[{"line": n} for n in lines])["breakpoints"]
        check(len(points) == len(lines) and all(b["verified"] for b in points), "breakpoint verification")
        self.request("setExceptionBreakpoints", filters=["uncaught", "raised"] if raised else ["uncaught"])
        self.request("configurationDone")
        self.reply(attach)

    def stopped(self, reason):
        event = self.event("stopped")
        check(event["reason"] == reason, reason + " stop")
        thread = event["threadId"]
        return thread, self.request("stackTrace", threadId=thread)["stackFrames"]

    def close(self):
        kernel.TerminateJobObject(self.job, 1)
        self.proc.wait(5)
        if self.child:
            check(kernel.WaitForSingleObject(self.child, 3000) == 0, "owned debuggee exited")
            kernel.CloseHandle(self.child)
        counts = (ctypes.c_ulong * 12)()
        end = time.monotonic() + 5
        while True:
            if not kernel.QueryInformationJobObject(self.job, 1, counts, ctypes.sizeof(counts), None):
                raise ctypes.WinError(ctypes.get_last_error())
            if counts[10] == 0:
                break
            if time.monotonic() > end:
                raise AssertionError("Job still active after termination")
            time.sleep(0.02)
        kernel.CloseHandle(self.job)
        for f in self.proc.stdin, self.proc.stdout, self.proc.stderr:
            f.close()


def proof(python, script, mode, expected):
    args = ["one two", 'a"b', "", "--listen", "café", "x&y", "tail\\"]
    env = dict(os.environ, LAPIS_PROOF="ü ok")
    cwd = script.parent.parent
    out = cwd / "result.json"
    subprocess.run([python, script, *args], cwd=cwd, env=env, check=True, timeout=10,
                   creationflags=subprocess.CREATE_NEW_CONSOLE)
    run = out.read_bytes()
    out.unlink()
    client = Peer(python, script, mode, *args)
    try:
        client.start(script, [5, 8], expected)
        thread, frames = client.stopped("breakpoint")
        check(frames[0]["line"] == 5 and len(frames) >= 2, "before input and caller")
        check(client.request("threads")["threads"], "threads")
        caller = frames[1]["id"]
        check(client.request("evaluate", frameId=caller, expression="caller", context="repl")["result"] == "17",
              "explicit evaluation in selected caller frame")
        client.request("next", threadId=thread)
        thread, frames = client.stopped("step")
        check(frames[0]["line"] == 6, "step over")
        client.request("continue", threadId=thread)
        thread, frames = client.stopped("breakpoint")
        frame = frames[0]["id"]
        scopes = client.request("scopes", frameId=frame)["scopes"]
        variables = client.request("variables", variablesReference=scopes[0]["variablesReference"])["variables"]
        check(frames[0]["line"] == 8 and any(v["name"] == "answer" and "42" in v["value"] for v in variables),
              "console answer visible after input")
        client.request("continue", threadId=thread)
        check(client.event("exited")["exitCode"] == 0 and client.proc.wait(5) == 0, "normal exit")
        check(run == out.read_bytes() and str(python) == json.loads(run)["exe"],
              "Run parity for interpreter, sibling, argv, cwd, flags, import path, child environment and output")
    finally:
        client.close()


with tempfile.TemporaryDirectory(prefix="Lapis M7 ü ") as tmp:
    root = Path(tmp)
    project = root / "project space"
    project.mkdir()
    script = project / "main ü.py"
    script.write_text("""import os, sys, json
import sibling
caller = 17
def run():
    number = sibling.value
    sibling.type_answer()
    answer = input('Answer? ')
    print(answer, number, flush=True)
    try: raise ValueError('handled')
    except ValueError: pass
    with open('result.json', 'w') as f:
        json.dump(dict(exe=sys.executable, flags=str(sys.flags), argv=sys.argv, cwd=os.getcwd(),
                       path=sys.path, env=os.environ['LAPIS_PROOF'], value=number, answer=answer), f)
run()
""", encoding="utf-8")
    (project / "sibling.py").write_text(r"""import ctypes
from ctypes import wintypes
value = 23
def type_answer():
    k = ctypes.windll.kernel32
    class Key(ctypes.Structure):
        _fields_ = [('type', wintypes.DWORD), ('down', wintypes.BOOL), ('repeat', wintypes.WORD),
                    ('vk', wintypes.WORD), ('scan', wintypes.WORD), ('char', wintypes.WCHAR),
                    ('state', wintypes.DWORD)]
    for ch in '42\r':
        key = Key(1, True, 1, ord(ch), 0, ch, 0)
        n = wintypes.DWORD()
        if not k.WriteConsoleInputW(k.GetStdHandle(-10), ctypes.byref(key), 1, ctypes.byref(n)):
            raise ctypes.WinError()
""", encoding="utf-8")
    for name, mode, build in [("one ü", "auto", "native"), ("two", "universal", "universal")]:
        folder = root / name
        venv.EnvBuilder(with_pip=False).create(folder)
        python = folder / "Scripts/python.exe"
        proof(python, script, mode, build)


# Uncaught exceptions, explicit disconnect, and abrupt adapter loss use owned jobs.
with tempfile.TemporaryDirectory(prefix="Lapis failures ü ") as tmp:
    root = Path(tmp)
    folder = root / "venv ü"
    venv.EnvBuilder(with_pip=False).create(folder)
    python = folder / "Scripts/python.exe"
    script = root / "failure ü.py"
    script.write_text("try:\n    raise ValueError('handled')\nexcept ValueError:\n    pass\nraise RuntimeError('uncaught')\n", encoding="utf-8")
    client = Peer(python, script)
    try:
        client.start(script, [], "native")
        thread, frames = client.stopped("exception")
        check(frames[0]["line"] == 5 and Path(frames[0]["source"]["path"]) == script,
              "uncaught exception at raising source; handled exception did not stop")
        client.request("continue", threadId=thread)
        check(client.event("exited")["exitCode"] != 0, "uncaught exception exits nonzero")
    finally:
        client.close()
    script.write_text("value = 1\nwhile True:\n    value += 1\n", encoding="utf-8")
    for action in ("disconnect", "crash"):
        client = Peer(python, script)
        try:
            client.start(script, [2], "native")
            client.stopped("breakpoint")
            if action == "disconnect":
                client.request("disconnect", terminateDebuggee=True)
                check(True, "explicit disconnect acknowledged; job cleanup follows")
            else:
                client.proc.kill()
                check(client.proc.wait(5) != 0, "adapter crash observed")
        finally:
            client.close()

print(f"{checks} live Python debug checks passed")
