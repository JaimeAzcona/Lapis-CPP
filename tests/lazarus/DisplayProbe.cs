// SPDX-License-Identifier: GPL-2.0-or-later
// Presentation controls that share no code with the IDE, the LCL or FPC.
//   record <csv> <stop-file>  display, session and compositor state on the QPC clock
//   blit <csv> <trials>       double-buffered GDI painting after interleaved idle times
//   animate <stop-file>       a small unrelated window that repaints at about 60 Hz
//   witness <csv> <stop-file> <normal|high>  1 ms sleep intervals of a thread that queries nothing
//   ui <csv> <stop-file> <hwnd>              WM_NULL round trips to another process's UI thread
//   awake <stop-file> <max-seconds>          idle-priority threads that keep processors from idling
// Changes no power, display or driver setting.
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Globalization;
using System.IO;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading;

public static class DisplayProbe
{
    delegate IntPtr WndProc(IntPtr window, uint message, IntPtr w, IntPtr l);
    delegate uint PowerCallback(IntPtr context, uint type, IntPtr setting);

    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    struct WndClass
    {
        public uint Style;
        public WndProc Proc;
        public int ClassExtra, WindowExtra;
        public IntPtr Instance, Icon, Cursor, Background;
        public string Menu, Name;
    }
    [StructLayout(LayoutKind.Sequential)]
    struct Message { public IntPtr Window; public uint Id; public IntPtr W, L; public uint Time; public int X, Y; }
    [StructLayout(LayoutKind.Sequential)]
    struct Rect { public int Left, Top, Right, Bottom; }
    [StructLayout(LayoutKind.Sequential)]
    struct LastInput { public uint Size, Time; }
    [StructLayout(LayoutKind.Sequential)]
    struct Subscribe { public PowerCallback Callback; public IntPtr Context; }
    [StructLayout(LayoutKind.Sequential)]
    struct PowerStatus { public byte Ac, Charge, Percent, Saver; public int Life, FullLife; }
    // DWM_TIMING_INFO is packed to one byte. Only the leading fields are read.
    [StructLayout(LayoutKind.Sequential, Pack = 1)]
    struct Timing
    {
        public uint Size, RefreshNum, RefreshDen;
        public ulong RefreshPeriod;
        public uint ComposeNum, ComposeDen;
        public ulong VBlank, Refresh;
        public uint DxRefresh;
        public ulong Compose, Frame;
        [MarshalAs(UnmanagedType.ByValArray, SizeConst = 400)] public byte[] Rest;
    }

    [DllImport("user32.dll", CharSet = CharSet.Unicode, SetLastError = true)] static extern ushort RegisterClassW(ref WndClass c);
    [DllImport("user32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    static extern IntPtr CreateWindowExW(uint ex, string cls, string title, uint style, int x, int y, int w, int h, IntPtr parent, IntPtr menu, IntPtr instance, IntPtr param);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern IntPtr DefWindowProcW(IntPtr w, uint m, IntPtr wp, IntPtr lp);
    [DllImport("user32.dll")] static extern bool PeekMessageW(out Message m, IntPtr w, uint a, uint b, uint remove);
    [DllImport("user32.dll")] static extern IntPtr DispatchMessageW(ref Message m);
    [DllImport("user32.dll")] static extern bool DestroyWindow(IntPtr w);
    [DllImport("user32.dll")] static extern IntPtr GetDC(IntPtr w);
    [DllImport("user32.dll")] static extern int ReleaseDC(IntPtr w, IntPtr dc);
    [DllImport("user32.dll")] static extern int FillRect(IntPtr dc, ref Rect r, IntPtr brush);
    [DllImport("user32.dll")] static extern uint MsgWaitForMultipleObjectsEx(uint n, IntPtr h, uint ms, uint mask, uint flags);
    [DllImport("user32.dll")] static extern bool GetLastInputInfo(ref LastInput i);
    [DllImport("user32.dll")] static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr w, out uint pid);
    [DllImport("user32.dll", SetLastError = true)] static extern IntPtr OpenInputDesktop(uint flags, bool inherit, uint access);
    [DllImport("user32.dll")] static extern bool CloseDesktop(IntPtr d);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    static extern bool GetUserObjectInformationW(IntPtr h, int index, StringBuilder text, int size, out int needed);
    [DllImport("gdi32.dll")] static extern IntPtr CreateCompatibleDC(IntPtr dc);
    [DllImport("gdi32.dll")] static extern IntPtr CreateCompatibleBitmap(IntPtr dc, int w, int h);
    [DllImport("gdi32.dll")] static extern IntPtr SelectObject(IntPtr dc, IntPtr o);
    [DllImport("gdi32.dll")] static extern IntPtr CreateSolidBrush(uint color);
    [DllImport("gdi32.dll")] static extern bool DeleteObject(IntPtr o);
    [DllImport("gdi32.dll")] static extern bool DeleteDC(IntPtr dc);
    [DllImport("gdi32.dll")] static extern bool BitBlt(IntPtr dc, int x, int y, int w, int h, IntPtr src, int sx, int sy, uint op);
    [DllImport("gdi32.dll")] static extern bool GdiFlush();
    [DllImport("dwmapi.dll")] static extern int DwmGetCompositionTimingInfo(IntPtr w, ref Timing t);
    [DllImport("powrprof.dll")] static extern uint PowerSettingRegisterNotification(ref Guid setting, uint flags, ref Subscribe s, out IntPtr handle);
    [DllImport("powrprof.dll")] static extern uint PowerSettingUnregisterNotification(IntPtr handle);
    [DllImport("kernel32.dll")] static extern bool GetSystemPowerStatus(out PowerStatus s);
    [DllImport("winmm.dll")] static extern uint timeBeginPeriod(uint p);
    [DllImport("winmm.dll")] static extern uint timeEndPeriod(uint p);

    [DllImport("user32.dll", SetLastError = true)]
    static extern IntPtr SendMessageTimeoutW(IntPtr w, uint m, IntPtr wp, IntPtr lp, uint flags, uint ms, out IntPtr result);
    [DllImport("user32.dll")] static extern bool IsWindow(IntPtr w);

    static readonly WndProc Proc = DefWindowProcW;
    static volatile int display = -1;

    static double Ms(long ticks) { return ticks * 1000.0 / Stopwatch.Frequency; }

    static IntPtr Window(uint ex, int x, int y, int w, int h)
    {
        var c = new WndClass { Proc = Proc, Name = "LapisDisplayProbe" };
        RegisterClassW(ref c);
        IntPtr window = CreateWindowExW(ex, c.Name, "Lapis presentation control", 0x90000000, x, y, w, h,
            IntPtr.Zero, IntPtr.Zero, IntPtr.Zero, IntPtr.Zero);
        if (window == IntPtr.Zero) throw new InvalidOperationException("Cannot create the control window");
        return window;
    }

    static void Pump(int ms)
    {
        long end = Stopwatch.GetTimestamp() + ms * Stopwatch.Frequency / 1000;
        do
        {
            Message m;
            while (PeekMessageW(out m, IntPtr.Zero, 0, 0, 1)) DispatchMessageW(ref m);
            MsgWaitForMultipleObjectsEx(0, IntPtr.Zero, 5, 0x04FF, 4);
        } while (Stopwatch.GetTimestamp() < end);
    }

    static uint OnPower(IntPtr context, uint type, IntPtr setting)
    {
        // POWERBROADCAST_SETTING: GUID, DWORD length, data. 0 off, 1 on, 2 dimmed.
        if (type == 0x8013) display = Marshal.ReadInt32(setting, 20);
        return 0;
    }

    static string InputDesktop()
    {
        IntPtr d = OpenInputDesktop(0, false, 1);
        if (d == IntPtr.Zero) return "denied" + Marshal.GetLastWin32Error();
        try
        {
            var name = new StringBuilder(64);
            int needed;
            return GetUserObjectInformationW(d, 2, name, 128, out needed) ? name.ToString() : "unknown";
        }
        finally { CloseDesktop(d); }
    }

    static void Record(string path, string stop)
    {
        Guid state = new Guid("6fe69556-704a-47a0-8f24-c28d936fda47"); // GUID_CONSOLE_DISPLAY_STATE
        PowerCallback callback = OnPower;
        var subscription = new Subscribe { Callback = callback };
        IntPtr handle;
        uint error = PowerSettingRegisterNotification(ref state, 2, ref subscription, out handle);
        if (error != 0) throw new InvalidOperationException("Display state notification failed: " + error);
        try
        {
            using (var csv = new StreamWriter(path))
            {
                csv.WriteLine("qpc,display,desktop,idle_ms,ac,foreground_pid,refresh_hz,dwm_refresh,dwm_frame");
                while (!File.Exists(stop))
                {
                    var input = new LastInput { Size = 8 };
                    GetLastInputInfo(ref input);
                    PowerStatus power;
                    GetSystemPowerStatus(out power);
                    uint pid;
                    GetWindowThreadProcessId(GetForegroundWindow(), out pid);
                    var t = new Timing();
                    t.Size = 292;
                    int hr = DwmGetCompositionTimingInfo(IntPtr.Zero, ref t);
                    csv.WriteLine(string.Format(CultureInfo.InvariantCulture, "{0},{1},{2},{3},{4},{5},{6:F2},{7},{8}",
                        Stopwatch.GetTimestamp(), display, InputDesktop(), (uint)Environment.TickCount - input.Time,
                        power.Ac, pid, hr == 0 && t.RefreshDen != 0 ? (double)t.RefreshNum / t.RefreshDen : -hr,
                        t.Refresh, t.Frame));
                    csv.Flush();
                    Thread.Sleep(50);
                }
            }
        }
        finally { PowerSettingUnregisterNotification(handle); GC.KeepAlive(callback); }
    }

    static void Blit(string path, int trials)
    {
        int[] idles = { 50, 100, 250, 500, 1000 };
        const int W = 900, H = 550;
        IntPtr window = Window(0x08000000, 100, 100, W, H);
        IntPtr dc = GetDC(window), memory = CreateCompatibleDC(dc), bitmap = CreateCompatibleBitmap(dc, W, H);
        IntPtr old = SelectObject(memory, bitmap);
        IntPtr[] brushes = { CreateSolidBrush(0x804020), CreateSolidBrush(0x205080) };
        ReleaseDC(window, dc);
        var all = new Rect { Right = W, Bottom = H };
        var order = new List<int>();
        for (int i = 0; i < trials; i++) order.AddRange(idles);
        var random = new Random(8021);
        for (int i = order.Count - 1; i > 0; i--)
        {
            int j = random.Next(i + 1), t = order[i];
            order[i] = order[j];
            order[j] = t;
        }
        try
        {
            using (var csv = new StreamWriter(path))
            {
                csv.WriteLine("qpc,trial,idle_ms,getdc_ms,fill_ms,blit_ms,flush_ms,total_ms");
                Pump(500);
                for (int i = 0; i < order.Count; i++)
                {
                    Pump(order[i]);
                    long a = Stopwatch.GetTimestamp();
                    dc = GetDC(window);
                    long b = Stopwatch.GetTimestamp();
                    FillRect(memory, ref all, brushes[i & 1]);
                    long c = Stopwatch.GetTimestamp();
                    BitBlt(dc, 0, 0, W, H, memory, 0, 0, 0xCC0020);
                    long d = Stopwatch.GetTimestamp();
                    GdiFlush();
                    ReleaseDC(window, dc);
                    long e = Stopwatch.GetTimestamp();
                    csv.WriteLine(string.Format(CultureInfo.InvariantCulture,
                        "{0},{1},{2},{3:F4},{4:F4},{5:F4},{6:F4},{7:F4}",
                        a, i, order[i], Ms(b - a), Ms(c - b), Ms(d - c), Ms(e - d), Ms(e - a)));
                }
            }
        }
        finally
        {
            SelectObject(memory, old);
            DeleteObject(bitmap);
            DeleteDC(memory);
            foreach (IntPtr brush in brushes) DeleteObject(brush);
            DestroyWindow(window);
        }
    }

    static void Animate(string stop)
    {
        // WS_EX_TOPMOST, TOOLWINDOW and NOACTIVATE: never takes focus.
        IntPtr window = Window(0x08000088, 8, 8, 48, 48);
        var all = new Rect { Right = 48, Bottom = 48 };
        IntPtr[] brushes = { CreateSolidBrush(0x404040), CreateSolidBrush(0x606060) };
        timeBeginPeriod(1);
        try
        {
            for (int i = 0; !File.Exists(stop); i++)
            {
                IntPtr dc = GetDC(window);
                FillRect(dc, ref all, brushes[i & 1]);
                ReleaseDC(window, dc);
                Pump(15);
            }
        }
        finally
        {
            timeEndPeriod(1);
            DestroyWindow(window);
            foreach (IntPtr brush in brushes) DeleteObject(brush);
        }
    }

    // The same wait and priority as the memory sampler without its queries. A gap
    // here at the same time is a scheduling delay outside any measured process.
    static void Witness(string path, string stop, bool high)
    {
        using (Process self = Process.GetCurrentProcess())
            self.PriorityClass = high ? ProcessPriorityClass.High : ProcessPriorityClass.Normal;
        Thread.CurrentThread.Priority = ThreadPriority.Highest;
        var stamps = new long[600000];
        int count = 0;
        timeBeginPeriod(1);
        try
        {
            while (count < stamps.Length)
            {
                stamps[count++] = Stopwatch.GetTimestamp();
                if ((count & 63) == 0 && File.Exists(stop)) break;
                Thread.Sleep(1);
            }
        }
        finally { timeEndPeriod(1); }
        using (var csv = new StreamWriter(path))
        {
            csv.WriteLine("qpc,gap_ms");
            for (int i = 1; i < count; i++)
                csv.WriteLine(string.Format(CultureInfo.InvariantCulture, "{0},{1:F4}", stamps[i], Ms(stamps[i] - stamps[i - 1])));
        }
    }

    // The threads must see a flag: a loop without one can hold up process exit.
    static volatile bool awakeDone;

    // Idle-priority threads that keep every processor out of its idle states. Any
    // other thread preempts them. The time limit covers a caller that dies.
    static void Awake(string stop, double seconds)
    {
        Process.GetCurrentProcess().PriorityClass = ProcessPriorityClass.Idle;
        for (int i = 0; i < Environment.ProcessorCount; i++)
            new Thread(() => { while (!awakeDone) Thread.SpinWait(200); })
                { IsBackground = true, Priority = ThreadPriority.Lowest }.Start();
        var elapsed = Stopwatch.StartNew();
        while (!File.Exists(stop) && elapsed.Elapsed.TotalSeconds < seconds) Thread.Sleep(100);
        awakeDone = true;
    }

    static void Ui(string path, string stop, IntPtr window)
    {
        var stamps = new List<long>(400000);
        timeBeginPeriod(1);
        try
        {
            while (!File.Exists(stop) && IsWindow(window))
            {
                IntPtr result;
                long start = Stopwatch.GetTimestamp();
                if (SendMessageTimeoutW(window, 0, IntPtr.Zero, IntPtr.Zero, 0, 5000, out result) == IntPtr.Zero && !IsWindow(window)) break;
                stamps.Add(start);
                stamps.Add(Stopwatch.GetTimestamp());
                Thread.Sleep(2);
            }
        }
        finally { timeEndPeriod(1); }
        using (var csv = new StreamWriter(path))
        {
            csv.WriteLine("qpc,latency_ms");
            for (int i = 0; i < stamps.Count; i += 2)
                csv.WriteLine(string.Format(CultureInfo.InvariantCulture, "{0},{1:F4}", stamps[i], Ms(stamps[i + 1] - stamps[i])));
        }
    }

    public static int Main(string[] args)
    {
        if (args.Length == 3 && args[0] == "record") Record(args[1], args[2]);
        else if (args.Length == 3 && args[0] == "blit") Blit(args[1], int.Parse(args[2]));
        else if (args.Length == 2 && args[0] == "animate") Animate(args[1]);
        else if (args.Length == 4 && args[0] == "witness") Witness(args[1], args[2], args[3] == "high");
        else if (args.Length == 3 && args[0] == "awake") Awake(args[1], double.Parse(args[2], CultureInfo.InvariantCulture));
        else if (args.Length == 4 && args[0] == "ui") Ui(args[1], args[2], new IntPtr(long.Parse(args[3])));
        else return 2;
        return 0;
    }
}
