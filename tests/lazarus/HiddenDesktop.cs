// SPDX-License-Identifier: GPL-2.0-or-later
// Runs one command on a separate, never displayed Windows desktop and returns
// its exit code. Windows created there cannot cover the user's screen or take
// their keyboard focus, and the user's input cannot reach them.
// HiddenDesktop.exe <seconds> <command line>
using System;
using System.ComponentModel;
using System.Runtime.InteropServices;
using System.Text;

static class HiddenDesktop {
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)] struct Startup {
        public int Size; public string Reserved, Desktop, Title;
        public int X, Y, XSize, YSize, XChars, YChars, Fill, Flags;
        public short Show, Reserved2; public IntPtr Reserved3, Input, Output, Error;
    }
    [StructLayout(LayoutKind.Sequential)] struct Child { public IntPtr Process, Thread; public int Pid, Tid; }
    [StructLayout(LayoutKind.Sequential)] struct Limits {
        public long ProcessTime, JobTime; public uint Flags; public UIntPtr MinSet, MaxSet;
        public uint Active; public UIntPtr Affinity; public uint Priority, Scheduling;
        public ulong R1, R2, R3, R4, R5, R6; public UIntPtr M1, M2, M3, M4;
    }
    [DllImport("user32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
    static extern IntPtr CreateDesktop(string name, IntPtr device, IntPtr mode, int flags, uint access, IntPtr security);
    [DllImport("user32.dll")] static extern bool CloseDesktop(IntPtr desktop);
    [DllImport("kernel32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
    static extern bool CreateProcess(string app, StringBuilder command, IntPtr a, IntPtr b, bool inherit, uint flags,
        IntPtr environment, string directory, ref Startup startup, out Child child);
    [DllImport("kernel32.dll")] static extern IntPtr GetStdHandle(int id);
    [DllImport("kernel32.dll")] static extern bool SetHandleInformation(IntPtr h, int mask, int flags);
    [DllImport("kernel32.dll")] static extern uint WaitForSingleObject(IntPtr h, uint ms);
    [DllImport("kernel32.dll")] static extern bool GetExitCodeProcess(IntPtr h, out int code);
    [DllImport("kernel32.dll")] static extern uint ResumeThread(IntPtr h);
    [DllImport("kernel32.dll")] static extern bool CloseHandle(IntPtr h);
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode)] static extern IntPtr CreateJobObject(IntPtr a, string name);
    [DllImport("kernel32.dll", SetLastError = true)] static extern bool SetInformationJobObject(IntPtr job, int kind, ref Limits value, int size);
    [DllImport("kernel32.dll", SetLastError = true)] static extern bool AssignProcessToJobObject(IntPtr job, IntPtr process);

    static int Main(string[] args) {
        int seconds;
        if (args.Length != 2 || !int.TryParse(args[0], out seconds)) {
            Console.Error.WriteLine("HiddenDesktop.exe <seconds> <command line>");
            return 2;
        }
        string name = "Lapis" + Guid.NewGuid().ToString("N");
        IntPtr desktop = CreateDesktop(name, IntPtr.Zero, IntPtr.Zero, 0, 0x10000000, IntPtr.Zero);
        if (desktop == IntPtr.Zero) throw new Win32Exception();
        // Closing the job ends everything the command left behind.
        IntPtr job = CreateJobObject(IntPtr.Zero, null);
        try {
            var limits = new Limits { Flags = 0x2000 };
            if (!SetInformationJobObject(job, 9, ref limits, Marshal.SizeOf(limits))) throw new Win32Exception();
            var s = new Startup { Desktop = "winsta0\\" + name, Flags = 0x100,
                Input = GetStdHandle(-10), Output = GetStdHandle(-11), Error = GetStdHandle(-12) };
            s.Size = Marshal.SizeOf(s);
            foreach (IntPtr h in new[] { s.Input, s.Output, s.Error }) SetHandleInformation(h, 1, 1);
            Child child;
            // Suspended, without a console window.
            if (!CreateProcess(null, new StringBuilder(args[1]), IntPtr.Zero, IntPtr.Zero, true, 0x08000004,
                IntPtr.Zero, null, ref s, out child)) throw new Win32Exception();
            if (!AssignProcessToJobObject(job, child.Process)) throw new Win32Exception();
            ResumeThread(child.Thread);
            CloseHandle(child.Thread);
            int code = 124;
            if (WaitForSingleObject(child.Process, (uint)seconds * 1000) == 0) GetExitCodeProcess(child.Process, out code);
            else Console.Error.WriteLine("TIMEOUT after " + seconds + " s");
            CloseHandle(child.Process);
            return code;
        } finally { CloseHandle(job); CloseDesktop(desktop); }
    }
}
