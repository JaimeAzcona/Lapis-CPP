"""Write test keystrokes to the IDE-launched debuggee's dedicated Windows console."""
import ctypes
from ctypes import wintypes
import sys

kernel = ctypes.WinDLL("kernel32", use_last_error=True)
kernel.FreeConsole()
if not kernel.AttachConsole(int(sys.argv[1])):
    raise ctypes.WinError(ctypes.get_last_error())

kernel.CreateFileW.restype = wintypes.HANDLE
kernel.WriteConsoleInputW.argtypes = [wintypes.HANDLE, ctypes.c_void_p, wintypes.DWORD,
                                     ctypes.POINTER(wintypes.DWORD)]
kernel.CloseHandle.argtypes = [wintypes.HANDLE]
console = kernel.CreateFileW("CONIN$", 0xC0000000, 3, None, 3, 0, None)
if console == ctypes.c_void_p(-1).value:
    raise ctypes.WinError(ctypes.get_last_error())


class Key(ctypes.Structure):
    _fields_ = [("type", wintypes.WORD), ("padding", wintypes.WORD),
                ("down", wintypes.BOOL), ("repeat", wintypes.WORD),
                ("vk", wintypes.WORD), ("scan", wintypes.WORD),
                ("char", wintypes.WCHAR), ("state", wintypes.DWORD)]


try:
    for ch in "M7 answer\r":
        record = Key(1, 0, True, 1, 13 if ch == "\r" else 0, 0, ch, 0)
        count = wintypes.DWORD()
        if not kernel.WriteConsoleInputW(console, ctypes.byref(record), 1, ctypes.byref(count)) or count.value != 1:
            raise ctypes.WinError(ctypes.get_last_error())
finally:
    kernel.CloseHandle(console)
    kernel.FreeConsole()
