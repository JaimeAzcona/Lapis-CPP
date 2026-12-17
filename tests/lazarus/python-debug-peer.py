"""Deterministic offline DAP peer for the Lazarus debugger widget tests."""
import itertools
import json
import sys
import threading

source = sys.argv[2]
sequence = itertools.count(1)
lock = threading.Lock()
stdin = sys.stdin.buffer
stdout = sys.stdout.buffer


def send(**message):
    with lock:
        data = json.dumps(dict(message, seq=next(sequence))).encode("utf-8")
        stdout.write(f"Content-Length: {len(data)}\r\n\r\n".encode() + data)
        stdout.flush()


def reject(request, message):
    send(type="response", request_seq=request["seq"], command=request["command"],
         success=False, message=message)


def reply(request, **body):
    send(type="response", request_seq=request["seq"], command=request["command"],
         success=True, body=body)


def event(name, **body):
    send(type="event", event=name, body=body)


def late(request, marker, **body):
    def deliver():
        reply(request, **body)
        event("output", output=marker)

    timer = threading.Timer(5.6, deliver)
    timer.daemon = True
    timer.start()


event("lapisAdapter", version="1.8.22", contract="lapis-stdio-v1", build="native")
attach = None
point = None
pauses = 0
thread_requests = 0
slow_evaluate = None
point_updates = 0
variable_requests = 0
while header := stdin.readline():
    size = int(header.split(b":")[1])
    assert stdin.readline() == b"\r\n"
    request = json.loads(stdin.read(size))
    command = request["command"]
    args = request.get("arguments", {})
    if command == "initialize":
        reply(request, supportsConfigurationDoneRequest=True)
    elif command == "attach":
        attach = request
        event("initialized")
    elif command == "configurationDone":
        reply(request)
        reply(attach)
    elif command == "setBreakpoints":
        point_updates += 1
        if point_updates == 1:
            point = dict(id=0, line=1, verified=False, source=args["source"])
            reply(request, breakpoints=[point])
        elif point_updates == 2:
            assert [p["line"] for p in args["breakpoints"]] == [1, 3]
            reject(request, "fixture rejected breakpoint replacement")
            event("breakpoint", reason="changed", breakpoint=dict(point, verified=True, line=4))
            event("output", output="old breakpoint event sent")
        else:
            assert [p["line"] for p in args["breakpoints"]] == [1]
            reply(request, breakpoints=[dict(point, verified=True, line=2, id=1)])
            event("output", output="breakpoint retry accepted")
    elif command == "threads":
        thread_requests += 1
        if thread_requests != 1:
            reply(request, threads=[dict(id=1, name="MainThread")])
    elif command == "pause":
        pauses += 1
        if pauses == 1:
            continue
        reply(request)
        if pauses == 3:
            event("breakpoint", reason="changed", breakpoint=dict(point, verified=True, line=2))
            event("stopped", reason="pause", threadId=1)
    elif command == "stackTrace":
        reply(request, stackFrames=[dict(id=i, name=f"frame{i}", line=i, source=dict(path=source))
                                    for i in (1, 2)])
    elif command == "scopes":
        if args["frameId"] == 1:
            late(request, "obsolete scope reply sent", scopes=[dict(name="Obsolete", variablesReference=1)])
            event("output", output="first scope held")
        else:
            reply(request, scopes=[dict(name="Locals", variablesReference=2)])
    elif command == "variables":
        variable_requests += 1
        if variable_requests == 1:
            reject(request, "fixture rejected variables")
        else:
            reply(request, variables=[dict(name=f"item{i:04}", value=str(i), variablesReference=0)
                                      for i in range(3000)])
    elif command == "evaluate":
        if args["expression"] == "slow":
            slow_evaluate = request
        else:
            assert args["expression"] == "retry" and slow_evaluate is not None
            reply(slow_evaluate, result="obsolete evaluated value")
            event("output", output="late evaluation reply sent")
            reply(request, result="42")
    elif command == "disconnect":
        reply(request)
        break
    else:
        raise AssertionError(command)
