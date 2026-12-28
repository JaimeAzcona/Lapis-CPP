// Probe-only native message responsiveness sampler. No UI is activated here.
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Runtime.InteropServices;
using System.Threading;

public sealed class GateUiSampler : IDisposable {
    [DllImport("user32.dll", SetLastError=true)]
    static extern IntPtr SendMessageTimeout(IntPtr hwnd, uint msg, IntPtr w, IntPtr l,
        uint flags, uint timeout, out IntPtr result);
    [DllImport("user32.dll")]
    static extern uint GetWindowThreadProcessId(IntPtr hwnd, out uint pid);
    readonly IntPtr window;
    readonly uint pid;
    readonly string path;
    readonly Thread thread;
    readonly List<string> rows = new List<string>();
    volatile bool stop;
    Exception error;
    public GateUiSampler(IntPtr hwnd, string output) {
        window = hwnd; path = output;
        uint tid = GetWindowThreadProcessId(hwnd, out pid);
        if (tid == 0 || pid == 0) throw new InvalidOperationException("No IDE window");
        thread = new Thread(Sample) { IsBackground = true, Priority = ThreadPriority.Highest };
        thread.Start();
    }
    void Sample() {
        try {
            while (!stop) {
                uint owner;
                uint tid = GetWindowThreadProcessId(window, out owner);
                long a = Stopwatch.GetTimestamp();
                IntPtr result;
                bool ok = tid != 0 && owner == pid &&
                    SendMessageTimeout(window, 0, IntPtr.Zero, IntPtr.Zero, 2, 50, out result) != IntPtr.Zero;
                long b = Stopwatch.GetTimestamp();
                rows.Add(string.Join(",", a, b, Stopwatch.Frequency, window.ToInt64(), pid, ok ? 1 : 0));
                if (!ok) break;
                Thread.Sleep(1);
            }
        } catch (Exception e) { error = e; }
    }
    public void Dispose() {
        stop = true;
        if (!thread.Join(10000)) throw new TimeoutException("UI sampler did not stop");
        if (error != null) throw new InvalidOperationException("UI sampler failed", error);
        using (var f = new StreamWriter(path, false)) {
            f.WriteLine("qpc,end_qpc,frequency,hwnd,pid,ok");
            foreach (string row in rows) f.WriteLine(row);
        }
    }
}
