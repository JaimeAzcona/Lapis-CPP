// SPDX-License-Identifier: GPL-2.0-or-later
// What a person sees and types, for the IDE tests that run on their own desktop.
// Sight is asked of Windows by screen position, so a control that is "visible"
// under another one counts as covered. Keys are posted as key messages. The IDE's
// own message loop has to turn them into characters.
using System;
using System.Collections.Generic;
using System.Drawing;
using System.Drawing.Imaging;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading;
using System.Windows.Automation;

public static class IdeInput {
    [StructLayout(LayoutKind.Sequential)] public struct Rect { public int L, T, R, B; }
    [StructLayout(LayoutKind.Sequential)] public struct Pt { public int X, Y; }
    [StructLayout(LayoutKind.Sequential)] struct Gui { public int Size, Flags; public IntPtr Active, Focus, Capture, MenuOwner, MoveSize, Caret; public Rect CaretRect; }
    delegate bool EnumProc(IntPtr h, IntPtr p);
    [DllImport("user32.dll")] static extern bool EnumChildWindows(IntPtr h, EnumProc f, IntPtr p);
    [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr h);
    [DllImport("user32.dll")] public static extern bool IsChild(IntPtr parent, IntPtr h);
    [DllImport("user32.dll")] public static extern IntPtr GetParent(IntPtr h);
    [DllImport("user32.dll")] static extern bool GetWindowRect(IntPtr h, out Rect r);
    [DllImport("user32.dll")] static extern bool ScreenToClient(IntPtr h, ref Pt p);
    [DllImport("user32.dll")] static extern IntPtr WindowFromPoint(Pt p);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetClassName(IntPtr h, StringBuilder s, int n);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetWindowText(IntPtr h, StringBuilder s, int n);
    [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
    [DllImport("user32.dll")] static extern bool GetGUIThreadInfo(uint tid, ref Gui g);
    [DllImport("user32.dll")] static extern bool PostMessage(IntPtr h, uint m, IntPtr w, IntPtr l);
    [DllImport("user32.dll")] static extern IntPtr SendMessage(IntPtr h, uint m, IntPtr w, IntPtr l);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern short VkKeyScanEx(char c, IntPtr layout);
    [DllImport("user32.dll")] static extern IntPtr GetKeyboardLayout(uint tid);
    [DllImport("user32.dll")] static extern uint MapVirtualKeyEx(uint code, uint kind, IntPtr layout);
    [DllImport("user32.dll")] static extern bool AttachThreadInput(uint a, uint b, bool on);
    [DllImport("kernel32.dll")] static extern uint GetCurrentThreadId();
    [DllImport("user32.dll")] static extern bool GetKeyboardState(byte[] s);
    [DllImport("user32.dll")] static extern bool SetKeyboardState(byte[] s);
    [DllImport("user32.dll")] static extern bool PrintWindow(IntPtr h, IntPtr dc, uint flags);
    [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h);
    [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr h, int n);
    [DllImport("user32.dll")] public static extern bool MoveWindow(IntPtr h, int x, int y, int w, int t, bool paint);

    [DllImport("user32.dll")] static extern IntPtr SetThreadDpiAwarenessContext(IntPtr kind);

    // Physical pixels, as the IDE uses. Call it on the thread that runs the test.
    public static void UsePixels() { SetThreadDpiAwarenessContext((IntPtr)(-4)); }
    public static string Class(IntPtr h) { var s = new StringBuilder(256); GetClassName(h, s, 256); return s.ToString(); }
    public static string Title(IntPtr h) { var s = new StringBuilder(2048); GetWindowText(h, s, 2048); return s.ToString(); }
    public static Rect Bounds(IntPtr h) { Rect r; GetWindowRect(h, out r); return r; }
    public static IntPtr[] Children(IntPtr h) {
        var all = new List<IntPtr>();
        EnumChildWindows(h, (c, p) => { all.Add(c); return true; }, IntPtr.Zero);
        return all.ToArray();
    }
    public static string Describe(IntPtr h) {
        Rect r = Bounds(h);
        return string.Format("{0} {1} '{2}' {3},{4} {5}x{6} visible={7}", h, Class(h), Title(h), r.L, r.T, r.R - r.L, r.B - r.T, IsWindowVisible(h));
    }
    // The window a click would reach.
    public static IntPtr At(int x, int y) { return WindowFromPoint(new Pt { X = x, Y = y }); }
    // Share of a 5 by 5 grid over the control that belongs to it or its children.
    public static int Seen(IntPtr h) {
        if (!IsWindowVisible(h)) return 0;
        Rect r = Bounds(h);
        int seen = 0;
        for (int i = 1; i <= 5; i++) for (int j = 1; j <= 5; j++) {
            IntPtr at = At(r.L + (r.R - r.L) * i / 6, r.T + (r.B - r.T) * j / 6);
            if (at == h || IsChild(h, at)) seen++;
        }
        return seen * 4;
    }
    public static IntPtr Focus(IntPtr main) {
        uint pid; var g = new Gui(); g.Size = Marshal.SizeOf(g);
        GetGUIThreadInfo(GetWindowThreadProcessId(main, out pid), ref g);
        return g.Focus;
    }
    static IntPtr Where(IntPtr h, int x, int y) {
        var p = new Pt { X = x, Y = y }; ScreenToClient(h, ref p);
        return (IntPtr)((p.Y << 16) | (p.X & 0xffff));
    }
    // Clicks whatever is on top at the screen position, as a mouse would.
    public static IntPtr Click(int x, int y, bool twice) {
        IntPtr h = At(x, y), at = Where(h, x, y);
        // LCL counts clicks by the real pointer, which does not move here. Another
        // button between two clicks keeps them from becoming a double-click.
        PostMessage(h, 0x207, (IntPtr)0x10, at); PostMessage(h, 0x208, IntPtr.Zero, at);
        PostMessage(h, 0x200, IntPtr.Zero, at);
        PostMessage(h, 0x201, (IntPtr)1, at); PostMessage(h, 0x202, IntPtr.Zero, at);
        if (twice) { Thread.Sleep(60); PostMessage(h, 0x203, (IntPtr)1, at); PostMessage(h, 0x202, IntPtr.Zero, at); }
        return h;
    }
    public static void Key(IntPtr main, int vk, bool ctrl, bool shift, bool alt) {
        uint pid, tid = GetWindowThreadProcessId(main, out pid), me = GetCurrentThreadId();
        IntPtr layout = GetKeyboardLayout(tid), h = Focus(main);
        if (h == IntPtr.Zero) throw new Exception("The IDE has no focused window");
        uint scan = MapVirtualKeyEx((uint)vk, 0, layout);
        var saved = new byte[256]; var keys = new byte[256];
        AttachThreadInput(me, tid, true);
        try {
            GetKeyboardState(saved); Array.Copy(saved, keys, 256);
            if (ctrl) keys[0x11] = keys[0xA2] = 0x80;
            if (shift) keys[0x10] = keys[0xA0] = 0x80;
            if (alt) keys[0x12] = keys[0xA5] = 0x80;
            SetKeyboardState(keys);
            long down = 1 | ((long)scan << 16) | (alt ? 1L << 29 : 0);
            uint kind = alt && !ctrl ? 0x104u : 0x100u;
            PostMessage(h, kind, (IntPtr)vk, (IntPtr)down);
            PostMessage(h, kind + 1, (IntPtr)vk, (IntPtr)(down | 0xC0000000L));
            // Both messages, and the character between them, before the state goes back.
            for (int i = 0; i < 3; i++) { SendMessage(main, 0, IntPtr.Zero, IntPtr.Zero); Thread.Sleep(15); }
            SetKeyboardState(saved);
        } finally { AttachThreadInput(me, tid, false); }
    }
    public static void Type(IntPtr main, string text) {
        uint pid; IntPtr layout = GetKeyboardLayout(GetWindowThreadProcessId(main, out pid));
        foreach (char c in text) {
            short k = VkKeyScanEx(c, layout);
            if (k == -1) throw new Exception("No key for " + c);
            Key(main, k & 0xff, (k & 0x200) != 0, (k & 0x100) != 0, (k & 0x400) != 0);
        }
    }
    // PrintWindow draws the children in their stacking order. It needs no display.
    public static void Save(IntPtr h, string path) {
        Rect r = Bounds(h);
        using (var b = new Bitmap(r.R - r.L, r.B - r.T)) {
            using (var g = Graphics.FromImage(b)) { IntPtr dc = g.GetHdc(); PrintWindow(h, dc, 2); g.ReleaseHdc(dc); }
            b.Save(path, ImageFormat.Png);
        }
    }
    // Colour at a position measured from the window's top left corner, as "rrggbb".
    public static string Pixel(IntPtr h, int x, int y) {
        Rect r = Bounds(h);
        using (var b = new Bitmap(r.R - r.L, r.B - r.T)) {
            using (var g = Graphics.FromImage(b)) { IntPtr dc = g.GetHdc(); PrintWindow(h, dc, 2); g.ReleaseHdc(dc); }
            Color c = b.GetPixel(x < 0 ? b.Width + x : x, y);
            return c.R.ToString("x2") + c.G.ToString("x2") + c.B.ToString("x2");
        }
    }
    [DllImport("user32.dll")] static extern bool ClientToScreen(IntPtr h, ref Pt p);
    [DllImport("user32.dll")] static extern bool SetWindowPos(IntPtr h, IntPtr after, int x, int y, int w, int t, uint flags);
    public static void Resize(IntPtr h, int w, int t) { ShowWindow(h, 1); SetWindowPos(h, IntPtr.Zero, 0, 0, w, t, 0x14); }
    // Height of the title and menu bars.
    public static int ClientTop(IntPtr h) { var p = new Pt(); ClientToScreen(h, ref p); return p.Y - Bounds(h).T; }

    // UI Automation notifications raised by a window, as a screen reader receives them.
    static readonly List<string> heard = new List<string>();
    static AutomationEventHandler listener;
    public static void Listen(IntPtr h) {
        listener = (s, e) => { var n = e as NotificationEventArgs; if (n != null) lock (heard) heard.Add(n.DisplayString); };
        Automation.AddAutomationEventHandler(AutomationElementIdentifiers.NotificationEvent,
            AutomationElement.FromHandle(h), TreeScope.Element, listener);
        renamer = (s, e) => { lock (renamed) renamed.Add((string)e.NewValue); };
        Automation.AddAutomationPropertyChangedEventHandler(AutomationElement.FromHandle(h), TreeScope.Element,
            renamer, AutomationElement.NameProperty);
    }
    static readonly List<string> renamed = new List<string>();
    static AutomationPropertyChangedEventHandler renamer;
    // Name changes as UI Automation delivers them.
    public static string[] Renamed() { lock (renamed) { var all = renamed.ToArray(); renamed.Clear(); return all; } }
    public static string UiaName(IntPtr h) { return AutomationElement.FromHandle(h).Current.Name; }
    public static string[] Heard() { lock (heard) { var all = heard.ToArray(); heard.Clear(); return all; } }

    // Name changes that Windows reports to assistive tools.
    delegate void WinEvent(IntPtr hook, uint e, IntPtr h, int obj, int child, uint tid, uint time);
    [DllImport("user32.dll")] static extern IntPtr SetWinEventHook(uint a, uint b, IntPtr module, WinEvent f, uint pid, uint tid, uint flags);
    [StructLayout(LayoutKind.Sequential)] struct Msg { public IntPtr H; public uint M; public IntPtr W, L; public uint T; public Pt P; }
    [DllImport("user32.dll")] static extern int GetMessage(out Msg m, IntPtr h, uint a, uint b);
    static readonly List<string> named = new List<string>();
    static WinEvent hook;
    public static void WatchNames(uint pid, IntPtr window) {
        hook = (k, e, h, obj, child, tid, time) => { if (h == window) lock (named) named.Add(Title(h)); };
        var t = new Thread(() => { SetWinEventHook(0x800C, 0x800C, IntPtr.Zero, hook, pid, 0, 0); Msg m; while (GetMessage(out m, IntPtr.Zero, 0, 0) > 0) { } });
        t.IsBackground = true;
        t.Start();
        Thread.Sleep(100);
    }
    public static string[] Named() { lock (named) { var all = named.ToArray(); named.Clear(); return all; } }
}
