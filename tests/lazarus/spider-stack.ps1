Add-Type -TypeDefinition @"
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Runtime.InteropServices;
using System.Threading;
// Diagnostic sampler: suspends a thread every millisecond and records its
// instruction pointer plus stack words that point into the given module.
public static class UiThreadSampler {
    [DllImport("kernel32.dll")] static extern IntPtr OpenThread(uint access, bool inherit, uint id);
    [DllImport("kernel32.dll")] static extern uint SuspendThread(IntPtr thread);
    [DllImport("kernel32.dll")] static extern uint ResumeThread(IntPtr thread);
    [DllImport("kernel32.dll")] static extern bool GetThreadContext(IntPtr thread, IntPtr context);
    [DllImport("kernel32.dll")] static extern bool CloseHandle(IntPtr h);
    [DllImport("kernel32.dll")] static extern IntPtr OpenProcess(uint access, bool inherit, int pid);
    [DllImport("kernel32.dll")] static extern bool ReadProcessMemory(IntPtr process, IntPtr address, byte[] buffer, IntPtr size, out IntPtr read);
    [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr window, IntPtr pid);
    [DllImport("winmm.dll")] static extern uint timeBeginPeriod(uint period);
    [DllImport("winmm.dll")] static extern uint timeEndPeriod(uint period);
    static Thread worker;
    static volatile bool stop;
    static List<string> lines;
    public static uint UiThread(IntPtr main) { return GetWindowThreadProcessId(main, IntPtr.Zero); }
    // Samples every thread of the process; each line starts with QPC and thread id.
    public static void Start(IntPtr main, int pid, long low, long high, int milliseconds) {
        lines = new List<string>();
        stop = false;
        var ids = new List<uint>();
        foreach (ProcessThread t in Process.GetProcessById(pid).Threads) ids.Add((uint)t.Id);
        worker = new Thread(() => {
            var threads = new List<IntPtr>();
            foreach (uint id in ids) threads.Add(OpenThread(0x0002 | 0x0008 | 0x0040, false, id));
            IntPtr process = OpenProcess(0x0010 | 0x0400, false, pid);
            // CONTEXT is 1232 bytes and 16-byte aligned on x64.
            IntPtr raw = Marshal.AllocHGlobal(1232 + 16);
            IntPtr ctx = new IntPtr((raw.ToInt64() + 15) & ~15L);
            byte[] stack = new byte[16384];
            timeBeginPeriod(1);
            var clock = Stopwatch.StartNew();
            try {
                while (!stop && clock.ElapsedMilliseconds < milliseconds) {
                  for (int n = 0; n < threads.Count; ++n) {
                    IntPtr thread = threads[n];
                    if (thread == IntPtr.Zero) continue;
                    for (int i = 0; i < 1232; i += 8) Marshal.WriteInt64(ctx, i, 0);
                    Marshal.WriteInt32(ctx, 0x30, 0x100003); // CONTEXT_CONTROL | CONTEXT_INTEGER for AMD64
                    if (SuspendThread(thread) == 0xFFFFFFFF) continue;
                    long qpc = Stopwatch.GetTimestamp();
                    long rip = 0, rsp = 0; IntPtr read = IntPtr.Zero; bool ok = false;
                    try {
                        if (GetThreadContext(thread, ctx)) {
                            rip = Marshal.ReadInt64(ctx, 0xF8);
                            rsp = Marshal.ReadInt64(ctx, 0x98);
                            ok = ReadProcessMemory(process, new IntPtr(rsp), stack, new IntPtr(stack.Length), out read);
                        }
                    } finally { ResumeThread(thread); }
                    var sb = new System.Text.StringBuilder();
                    sb.Append(qpc).Append(' ').Append(ids[n]).Append(' ').Append(rip.ToString("X"));
                    if (ok) for (int i = 0; i + 8 <= read.ToInt64(); i += 8) {
                        long v = BitConverter.ToInt64(stack, i);
                        if (v >= low && v < high) sb.Append(' ').Append(v.ToString("X"));
                    }
                    lines.Add(sb.ToString());
                  }
                  Thread.Sleep(1);
                }
            } finally {
                timeEndPeriod(1);
                Marshal.FreeHGlobal(raw);
                foreach (IntPtr thread in threads) if (thread != IntPtr.Zero) CloseHandle(thread);
                CloseHandle(process);
            }
        });
        worker.IsBackground = true;
        worker.Start();
    }
    public static void Finish(string path) {
        stop = true;
        worker.Join();
        File.WriteAllLines(path, lines.ToArray());
    }
}
"@
