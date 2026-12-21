// SPDX-License-Identifier: GPL-2.0-or-later
using System;
using System.ComponentModel;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading;

// The measured IDE starts suspended so every descendant joins its job.
// The job has no kill-on-close policy and places no limit on the IDE.
public sealed class SpiderMemorySampler : IDisposable
{
    const uint ChildAccess = 0x1010 | 0x00100000; // QUERY_LIMITED_INFORMATION, VM_READ, SYNCHRONIZE
    const int ErrorAccessDenied = 5;
    const int ErrorInvalidParameter = 87;
    const int ErrorPartialCopy = 299;

    [StructLayout(LayoutKind.Sequential)]
    struct Startup
    {
        public int Size;
        public IntPtr Reserved, Desktop, Title;
        public int X, Y, Width, Height, CharsX, CharsY, Fill, Flags;
        public short Show, ReservedLength;
        public IntPtr ReservedData, StdIn, StdOut, StdErr;
    }

    [StructLayout(LayoutKind.Sequential)]
    struct ProcessInfo
    {
        public IntPtr Process, Thread;
        public int Pid, Tid;
    }

    [StructLayout(LayoutKind.Sequential)]
    struct Memory
    {
        public int Size, Faults;
        public UIntPtr PeakWS, WS, PeakPaged, Paged, PeakNonPaged, NonPaged, Pagefile, PeakPagefile, Private;
    }

    [StructLayout(LayoutKind.Sequential)]
    struct BasicLimits
    {
        public long ProcessTime, JobTime;
        public uint Flags;
        public UIntPtr MinWS, MaxWS;
        public uint ActiveLimit;
        public UIntPtr Affinity;
        public uint Priority, Scheduling;
    }

    [StructLayout(LayoutKind.Sequential)]
    struct ExtendedLimits
    {
        public BasicLimits Limits;
        public ulong Reads, Writes, Other, ReadBytes, WriteBytes, OtherBytes;
        public UIntPtr ProcessCommitLimit, JobCommitLimit, PeakProcessCommit, PeakJobCommit;
    }

    struct SampleRow
    {
        public long Stamp, ReadTicks, GuiTicks;
        public ulong IdePrivate, IdeWS, TreePrivate, TreeWS;
        public uint Handles, Gdi, User;
        public int Members, Collections;
    }

    [DllImport("kernel32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
    static extern bool CreateProcess(string exe, StringBuilder args, IntPtr processAttributes, IntPtr threadAttributes,
        bool inherit, uint flags, IntPtr env, string cwd, ref Startup startup, out ProcessInfo process);
    [DllImport("kernel32.dll", SetLastError = true)]
    static extern IntPtr CreateJobObject(IntPtr attributes, IntPtr name);
    [DllImport("kernel32.dll", SetLastError = true)]
    static extern bool AssignProcessToJobObject(IntPtr job, IntPtr process);
    [DllImport("kernel32.dll", SetLastError = true)]
    static extern bool QueryInformationJobObject(IntPtr job, int kind, IntPtr buffer, int size, out int returned);
    [DllImport("kernel32.dll", SetLastError = true)]
    static extern uint ResumeThread(IntPtr thread);
    [DllImport("kernel32.dll", SetLastError = true)]
    static extern IntPtr OpenProcess(uint access, bool inherit, int pid);
    [DllImport("kernel32.dll", SetLastError = true)]
    static extern bool GetProcessHandleCount(IntPtr process, out uint count);
    [DllImport("kernel32.dll", SetLastError = true)]
    static extern bool GetExitCodeProcess(IntPtr process, out uint code);
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode)]
    static extern bool QueryFullProcessImageName(IntPtr process, int flags, StringBuilder path, ref int length);
    [DllImport("kernel32.dll")]
    static extern uint WaitForSingleObject(IntPtr handle, uint timeout);
    [DllImport("kernel32.dll")]
    static extern bool CloseHandle(IntPtr handle);
    [DllImport("psapi.dll", SetLastError = true)]
    static extern bool GetProcessMemoryInfo(IntPtr process, ref Memory memory, int size);
    [DllImport("user32.dll")]
    static extern uint GetGuiResources(IntPtr process, uint kind);
    [DllImport("winmm.dll")]
    static extern uint timeBeginPeriod(uint period);
    [DllImport("winmm.dll")]
    static extern uint timeEndPeriod(uint period);

    readonly IntPtr job;
    readonly ProcessInfo ide;
    readonly Thread sampler;
    readonly Action<int, IntPtr> beforeChildMemoryQuery;
    readonly ManualResetEventSlim firstSample = new ManualResetEventSlim();
    volatile bool stop;
    Exception sampleError;

    public int Id { get { return ide.Pid; } }
    public int ExitedChildQueries { get; private set; }

    public SpiderMemorySampler(string exe, string args, string cwd, string samples)
        : this(exe, args, cwd, samples, null)
    {
    }

    internal SpiderMemorySampler(string exe, string args, string cwd, string samples,
        Action<int, IntPtr> beforeChildMemoryQuery)
    {
        this.beforeChildMemoryQuery = beforeChildMemoryQuery;
        job = CreateJobObject(IntPtr.Zero, IntPtr.Zero);
        if (job == IntPtr.Zero) throw new Win32Exception();
        var startup = new Startup { Size = Marshal.SizeOf(typeof(Startup)) };
        if (!CreateProcess(exe, new StringBuilder("\"" + exe + "\" " + args), IntPtr.Zero,
            IntPtr.Zero, false, 4, IntPtr.Zero, cwd, ref startup, out ide))
        {
            var error = new Win32Exception();
            CloseHandle(job);
            throw error;
        }
        try
        {
            if (!AssignProcessToJobObject(job, ide.Process)) throw new Win32Exception();
            sampler = new Thread(() => Sample(samples)) { IsBackground = true, Priority = ThreadPriority.Highest };
            sampler.Start();
            if (!firstSample.Wait(5000)) throw new TimeoutException("Memory sampler did not start");
            if (sampleError != null) throw new InvalidOperationException("Memory sampling failed", sampleError);
        }
        catch
        {
            Dispose();
            throw;
        }
        finally
        {
            uint resumed = ResumeThread(ide.Thread);
            CloseHandle(ide.Thread);
            if (resumed == uint.MaxValue) throw new Win32Exception();
        }
    }

    static Memory ReadMemory(IntPtr process)
    {
        var memory = new Memory { Size = Marshal.SizeOf(typeof(Memory)) };
        if (!GetProcessMemoryInfo(process, ref memory, memory.Size)) throw new Win32Exception();
        return memory;
    }

    internal static bool ExitedDuringMemoryQuery(IntPtr process, int error)
    {
        // These reads can fail when the address space is torn down. Require
        // the same handle to be signaled and preserve any other query error.
        return (error == ErrorAccessDenied || error == ErrorPartialCopy) &&
            WaitForSingleObject(process, 0) == 0;
    }

    void Sample(string path)
    {
        const int BufferSize = 8 + 1024 * 8;
        // Keep serialization and per-sample boxing outside the timed loop.
        var samples = new SampleRow[120000];
        int count = 0;
        IntPtr list = Marshal.AllocHGlobal(BufferSize);
        bool highResolution = timeBeginPeriod(1) == 0;
        try
        {
            if (!highResolution) throw new InvalidOperationException("Cannot set sampling timer resolution");
            using (var images = new StreamWriter(Path.Combine(Path.GetDirectoryName(path), "members.csv")))
            {
                var seen = new HashSet<int>();
                var image = new StringBuilder(1024);
                images.WriteLine("qpc,pid,image");
                do
                {
                    long stamp = Stopwatch.GetTimestamp();
                    int returned;
                    if (!QueryInformationJobObject(job, 3, list, BufferSize, out returned)) throw new Win32Exception();
                    int members = Marshal.ReadInt32(list, 4);
                    ulong treePrivate = 0, treeWS = 0, idePrivate = 0, ideWS = 0;
                    uint handles = 0, gdi = 0, user = 0;
                    long guiTicks = 0;
                    for (int i = 0; i < members; i++)
                    {
                        int pid = Marshal.ReadIntPtr(list, 8 + i * IntPtr.Size).ToInt32();
                        bool root = pid == ide.Pid;
                        IntPtr process = root ? ide.Process : OpenProcess(ChildAccess, false, pid);
                        if (process == IntPtr.Zero)
                        {
                            int error = Marshal.GetLastWin32Error();
                            if (error == ErrorInvalidParameter) continue; // exited after the job snapshot
                            throw new Win32Exception(error);
                        }
                        try
                        {
                            if (!seen.Contains(pid))
                            {
                                int length = image.Capacity;
                                if (QueryFullProcessImageName(process, 0, image, ref length))
                                {
                                    images.WriteLine("{0},{1},{2}", stamp, pid, Path.GetFileName(image.ToString()));
                                    seen.Add(pid);
                                }
                            }
                            Memory memory;
                            try
                            {
                                if (!root && beforeChildMemoryQuery != null)
                                    beforeChildMemoryQuery(pid, process);
                                memory = ReadMemory(process);
                            }
                            catch (Win32Exception error)
                            {
                                // A child can exit between the job snapshot and memory query.
                                if (!ExitedDuringMemoryQuery(process, error.NativeErrorCode)) throw;
                                if (!root) ExitedChildQueries++;
                                continue;
                            }
                            treePrivate += memory.Private.ToUInt64();
                            treeWS += memory.WS.ToUInt64();
                            if (root)
                            {
                                idePrivate = memory.Private.ToUInt64();
                                ideWS = memory.WS.ToUInt64();
                                GetProcessHandleCount(process, out handles);
                                long guiStart = Stopwatch.GetTimestamp();
                                gdi = GetGuiResources(process, 0);
                                user = GetGuiResources(process, 1);
                                guiTicks = Stopwatch.GetTimestamp() - guiStart;
                            }
                        }
                        finally { if (!root) CloseHandle(process); }
                    }
                    if (count == samples.Length) throw new InvalidOperationException("Memory sample buffer exhausted");
                    long readTicks = Stopwatch.GetTimestamp() - stamp;
                    samples[count++] = new SampleRow {
                        Stamp = stamp, IdePrivate = idePrivate, IdeWS = ideWS, Handles = handles, Gdi = gdi,
                        User = user, TreePrivate = treePrivate, TreeWS = treeWS, Members = members,
                        ReadTicks = readTicks, GuiTicks = guiTicks,
                        // Collections in this measuring process suspend the sampler thread too.
                        Collections = GC.CollectionCount(0)
                    };
                    if (count == 1) firstSample.Set();
                    if (members == 0) break;
                    // A slow read has already used this interval's wait budget.
                    if (readTicks < Stopwatch.Frequency / 1000) Thread.Sleep(1);
                } while (!stop);
            }
        }
        catch (Exception error) { sampleError = error; }
        finally
        {
            firstSample.Set();
            if (highResolution) timeEndPeriod(1);
            Marshal.FreeHGlobal(list);
            using (var csv = new StreamWriter(path))
            {
                csv.WriteLine("qpc,ide_private,ide_ws,ide_handles,ide_gdi,ide_user,tree_private,tree_ws,members,read_ticks,gui_ticks,gc");
                for (int i = 0; i < count; i++)
                {
                    var row = samples[i];
                    csv.WriteLine(string.Join(",", row.Stamp, row.IdePrivate, row.IdeWS, row.Handles,
                        row.Gdi, row.User, row.TreePrivate, row.TreeWS, row.Members, row.ReadTicks, row.GuiTicks, row.Collections));
                }
            }
        }
    }

    public ulong Finish()
    {
        if (!sampler.Join(5000)) throw new TimeoutException("IDE job did not become empty");
        if (sampleError != null) throw new InvalidOperationException("Memory sampling failed", sampleError);
        int size = Marshal.SizeOf(typeof(ExtendedLimits));
        IntPtr info = Marshal.AllocHGlobal(size);
        try
        {
            int returned;
            if (!QueryInformationJobObject(job, 9, info, size, out returned)) throw new Win32Exception();
            return ((ExtendedLimits)Marshal.PtrToStructure(info, typeof(ExtendedLimits))).PeakJobCommit.ToUInt64();
        }
        finally { Marshal.FreeHGlobal(info); }
    }

    public uint WaitForExit(uint milliseconds)
    {
        if (WaitForSingleObject(ide.Process, milliseconds) != 0)
            throw new TimeoutException("IDE shutdown timed out, PID " + ide.Pid);
        uint code;
        if (!GetExitCodeProcess(ide.Process, out code)) throw new Win32Exception();
        return code;
    }

    public void Dispose()
    {
        stop = true;
        if (sampler != null) sampler.Join();
        CloseHandle(ide.Process);
        CloseHandle(job);
        firstSample.Dispose();
    }
}
