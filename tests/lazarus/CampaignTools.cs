// SPDX-License-Identifier: GPL-2.0-or-later
// What Windows PowerShell cannot do itself for qualify-isolation.ps1: run a step so
// that nothing of it outlives the campaign, and tell whether the machine slept, ran
// on battery or did other work meanwhile. Loaded with Add-Type.
using System;
using System.ComponentModel;
using System.IO;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Text;
using Microsoft.Win32.SafeHandles;

public static class LapisCampaign {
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
    [StructLayout(LayoutKind.Sequential)] struct Accounting {
        public long User, Kernel, PeriodUser, PeriodKernel; public uint Faults, Total, Active, Terminated;
    }
    [StructLayout(LayoutKind.Sequential)] struct PowerStatus { public byte Line, Flag, Percent, Saver; public int Life, FullLife; }
    [DllImport("kernel32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
    static extern bool CreateProcess(string app, StringBuilder command, IntPtr a, IntPtr b, bool inherit, uint flags,
        IntPtr environment, string directory, ref Startup startup, out Child child);
    // FileStream refuses the device NUL.
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode)]
    static extern SafeFileHandle CreateFile(string name, uint access, int share, IntPtr security, int mode, int flags, IntPtr template);
    [DllImport("kernel32.dll")] static extern bool SetHandleInformation(SafeFileHandle h, int mask, int flags);
    [DllImport("kernel32.dll")] static extern uint WaitForSingleObject(IntPtr h, uint ms);
    [DllImport("kernel32.dll")] static extern bool GetExitCodeProcess(IntPtr h, out int code);
    [DllImport("kernel32.dll")] static extern uint ResumeThread(IntPtr h);
    [DllImport("kernel32.dll")] static extern bool TerminateProcess(IntPtr h, int code);
    [DllImport("kernel32.dll")] static extern bool CloseHandle(IntPtr h);
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode)] static extern IntPtr CreateJobObject(IntPtr a, string name);
    [DllImport("kernel32.dll", SetLastError = true)] static extern bool SetInformationJobObject(IntPtr job, int kind, ref Limits value, int size);
    [DllImport("kernel32.dll")] static extern bool TerminateJobObject(IntPtr job, int code);
    [DllImport("kernel32.dll", SetLastError = true)] static extern bool AssignProcessToJobObject(IntPtr job, IntPtr process);
    [DllImport("kernel32.dll", SetLastError = true)]
    static extern bool QueryInformationJobObject(IntPtr job, int kind, out Accounting value, int size, IntPtr length);
    [DllImport("kernel32.dll", SetLastError = true)]
    static extern bool QueryInformationJobObject(IntPtr job, int kind, IntPtr value, int size, IntPtr length);
    [DllImport("kernel32.dll")] static extern bool GetSystemTimes(out long idle, out long kernel, out long user);
    [DllImport("kernel32.dll")] static extern ulong GetTickCount64();
    [DllImport("kernel32.dll")] static extern bool QueryUnbiasedInterruptTime(out ulong time);
    [DllImport("kernel32.dll")] static extern bool GetSystemPowerStatus(out PowerStatus status);
    [DllImport("kernel32.dll")] static extern IntPtr LocalFree(IntPtr memory);
    [DllImport("powrprof.dll")] static extern uint PowerGetActiveScheme(IntPtr root, out IntPtr scheme);
    [DllImport("powrprof.dll")] static extern uint PowerReadACValueIndex(IntPtr root, IntPtr scheme, ref Guid group, ref Guid setting, out uint value);

    // Of the last step: processor load of the whole machine and of everything that is
    // not part of the step, in percent, and processes that it had left running.
    public static double Load, OtherLoad;
    public static int Left;
    public static string LeftNames = "";

    // Runs a command without a window. Its output goes to a file. Everything it starts
    // belongs to a job that ends with it, or with this process if that is killed.
    public static int Run(string command, string directory, string log) {
        IntPtr job = CreateJobObject(IntPtr.Zero, null);
        if (job == IntPtr.Zero) throw new Win32Exception();
        try {
            var limits = new Limits { Flags = 0x2000 };
            if (!SetInformationJobObject(job, 9, ref limits, Marshal.SizeOf(limits))) throw new Win32Exception();
            using (var output = new FileStream(log, FileMode.Create, FileAccess.Write, FileShare.Read))
            using (var input = CreateFile("NUL", 0x80000000, 3, IntPtr.Zero, 3, 0, IntPtr.Zero)) {
                SetHandleInformation(output.SafeFileHandle, 1, 1);
                SetHandleInformation(input, 1, 1);
                var s = new Startup { Flags = 0x100, Input = input.DangerousGetHandle(),
                    Output = output.SafeFileHandle.DangerousGetHandle(), Error = output.SafeFileHandle.DangerousGetHandle() };
                s.Size = Marshal.SizeOf(s);
                long idle, kernel, user, idle2, kernel2, user2;
                Child child;
                GetSystemTimes(out idle, out kernel, out user);
                if (!CreateProcess(null, new StringBuilder(command), IntPtr.Zero, IntPtr.Zero, true, 0x08000004,
                    IntPtr.Zero, directory, ref s, out child)) throw new Win32Exception();
                if (!AssignProcessToJobObject(job, child.Process)) {
                    var error = new Win32Exception();
                    TerminateProcess(child.Process, 1);
                    throw error;
                }
                ResumeThread(child.Thread);
                CloseHandle(child.Thread);
                int code;
                WaitForSingleObject(child.Process, 0xFFFFFFFF);
                GetExitCodeProcess(child.Process, out code);
                CloseHandle(child.Process);
                GetSystemTimes(out idle2, out kernel2, out user2);
                Accounting used, atEnd;
                if (!QueryInformationJobObject(job, 1, out used, Marshal.SizeOf(typeof(Accounting)), IntPtr.Zero)) throw new Win32Exception();
                atEnd = used;
                // Some still end by themselves. The load is taken before that.
                for (int i = 0; i < 50 && used.Active > 0; i++) {
                    System.Threading.Thread.Sleep(100);
                    Accounting now;
                    if (!QueryInformationJobObject(job, 1, out now, Marshal.SizeOf(typeof(Accounting)), IntPtr.Zero)) throw new Win32Exception();
                    used.Active = now.Active;
                }
                Left = (int)used.Active;
                LeftNames = Left > 0 ? Names(job) : "";
                if (Left > 0) TerminateJobObject(job, 1);
                for (int i = 0; i < 50 && used.Active > 0; i++) {
                    if (i > 0) System.Threading.Thread.Sleep(100);
                    if (!QueryInformationJobObject(job, 1, out used, Marshal.SizeOf(typeof(Accounting)), IntPtr.Zero)) throw new Win32Exception();
                }
                // The time of the kernel contains the idle time.
                double all = kernel2 - kernel + user2 - user, busy = all - (idle2 - idle);
                Load = all > 0 ? Math.Round(100 * busy / all, 1) : 0;
                OtherLoad = all > 0 ? Math.Round(Math.Max(0, 100 * (busy - atEnd.User - atEnd.Kernel) / all), 1) : 0;
                return code;
            }
        } finally { CloseHandle(job); }
    }

    static string Names(IntPtr job) {
        const int most = 256;
        IntPtr list = Marshal.AllocHGlobal(8 + most * IntPtr.Size);
        try {
            // Two numbers, how many there are and how many follow, then the processes.
            if (!QueryInformationJobObject(job, 3, list, 8 + most * IntPtr.Size, IntPtr.Zero)) return "unknown";
            var names = new StringBuilder();
            for (int i = 0; i < Marshal.ReadInt32(list, 4); i++) {
                int pid = (int)Marshal.ReadIntPtr(list, 8 + i * IntPtr.Size);
                string name;
                try { name = System.Diagnostics.Process.GetProcessById(pid).ProcessName; } catch (Exception) { name = "ended"; }
                names.Append(i > 0 ? ", " : "").Append(name).Append(' ').Append(pid);
            }
            return names.ToString();
        } finally { Marshal.FreeHGlobal(list); }
    }

    // SHA-256 of one file. Of several files or folders: of their names and contents.
    public static string Hash(string[] paths) {
        using (var sha = SHA256.Create()) {
            if (paths.Length == 1 && File.Exists(paths[0])) return Of(sha, paths[0]);
            var text = new StringBuilder();
            foreach (string path in paths) {
                string[] files = Directory.Exists(path) ? Directory.GetFiles(path, "*", SearchOption.AllDirectories) : new[] { path };
                Array.Sort(files, StringComparer.Ordinal);
                foreach (string file in files) text.Append(file.Substring(path.Length)).Append(' ').Append(Of(sha, file)).Append('\n');
            }
            return BitConverter.ToString(sha.ComputeHash(Encoding.UTF8.GetBytes(text.ToString()))).Replace("-", "");
        }
    }
    static string Of(SHA256 sha, string file) {
        using (var data = new FileStream(file, FileMode.Open, FileAccess.Read, FileShare.ReadWrite))
            return BitConverter.ToString(sha.ComputeHash(data)).Replace("-", "");
    }

    // Milliseconds that this machine has slept since it was started.
    public static long Slept() {
        ulong awake;
        QueryUnbiasedInterruptTime(out awake);
        return (long)GetTickCount64() - (long)(awake / 10000);
    }

    public static bool OnMains() {
        PowerStatus status;
        return GetSystemPowerStatus(out status) && status.Line == 1;
    }

    // Seconds without input until the machine sleeps or hibernates on mains power. 0: never.
    public static uint SleepsAfter() {
        IntPtr scheme;
        if (PowerGetActiveScheme(IntPtr.Zero, out scheme) != 0) throw new Win32Exception("Cannot read the power scheme");
        try {
            uint first = 0;
            var group = new Guid("238c9fa8-0aad-41ed-83f4-97be242c8f20");
            foreach (string name in new[] { "29f6c1db-86da-48c5-9fdb-f2b67b1f44da", "9d7815a6-7ee4-497e-8888-515a05f02364" }) {
                var setting = new Guid(name);
                uint value;
                if (PowerReadACValueIndex(IntPtr.Zero, scheme, ref group, ref setting, out value) != 0)
                    throw new Win32Exception("Cannot read when the machine sleeps");
                if (value > 0 && (first == 0 || value < first)) first = value;
            }
            return first;
        } finally { LocalFree(scheme); }
    }
}
