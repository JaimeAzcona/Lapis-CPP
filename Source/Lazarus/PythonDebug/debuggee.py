# SPDX-License-Identifier: GPL-2.0-or-later
"""Run with the selected interpreter's normal script flags, cwd and console."""
import os
import sys


def connect():
    import msvcrt
    handle, folder, target = sys.argv[1:4]
    with os.fdopen(msvcrt.open_osfhandle(int(handle), os.O_RDONLY | os.O_BINARY), "rb") as stream:
        port, token = stream.read(128).decode("ascii").split()
    sys.argv[:] = sys.argv[3:]
    if not getattr(sys.flags, "safe_path", False):
        sys.path[0] = os.path.dirname(target)
    normal_path = sys.path[:]
    environment = os.environ.copy()
    write_bytecode = sys.dont_write_bytecode
    sys.dont_write_bytecode = True
    # Keep the project and user overrides out of the adapter bootstrap.
    sys.path[:] = [folder] + [p for p in normal_path if p and p != os.path.dirname(target)]
    for key in list(os.environ):
        if key.startswith(("PYDEVD_", "DEBUGPY_")):
            del os.environ[key]
    os.environ["PYDEVD_DISABLE_FILE_VALIDATION"] = "1"
    if os.path.basename(folder) == "universal":
        os.environ["PYDEVD_USE_CYTHON"] = "NO"
    import debugpy
    if debugpy.__version__ != "1.8.22" or os.path.dirname(os.path.dirname(debugpy.__file__)) != folder:
        raise RuntimeError("Expected the verified debugpy 1.8.22 kit.")
    debugpy.configure(subProcess=False, qt="none")
    debugpy.connect(("127.0.0.1", int(port)), access_token=token)
    del token
    debugpy.wait_for_client()
    sys.dont_write_bytecode = write_bytecode
    sys.path[:] = normal_path
    for key in set(os.environ) - environment.keys():
        del os.environ[key]
    os.environ.update(environment)


if __name__ == "__main__":
    import runpy
    connect()
    runpy.run_path(sys.argv[0], run_name="__main__")
