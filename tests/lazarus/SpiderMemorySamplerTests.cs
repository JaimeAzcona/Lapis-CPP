// SPDX-License-Identifier: GPL-2.0-or-later
using System;
using System.ComponentModel;
using System.Diagnostics;
using System.IO;
using System.Reflection;
using System.Threading;

static class SpiderMemorySamplerTests
{
    static string Self { get { return Assembly.GetExecutingAssembly().Location; } }

    static int WaitForRelease(string name)
    {
        using (var release = EventWaitHandle.OpenExisting(name))
            return release.WaitOne(8000) ? 0 : 1;
    }

    static int RunParent(string childRelease, string parentRelease)
    {
        var start = new ProcessStartInfo(Self, "--child " + childRelease) {
            UseShellExecute = false, CreateNoWindow = true
        };
        using (var child = Process.Start(start))
        {
            if (!child.WaitForExit(10000) || child.ExitCode != 0) return 1;
            return WaitForRelease(parentRelease);
        }
    }

    static void Check(bool passed, string description)
    {
        if (!passed) throw new InvalidOperationException(description);
        Console.WriteLine("PASS " + description);
    }

    static void Run(string output)
    {
        string childName = "SpiderSamplerChild-" + Guid.NewGuid().ToString("N");
        string parentName = "SpiderSamplerParent-" + Guid.NewGuid().ToString("N");
        Directory.CreateDirectory(output);
        using (var childRelease = new EventWaitHandle(false, EventResetMode.ManualReset, childName))
        using (var parentRelease = new EventWaitHandle(false, EventResetMode.ManualReset, parentName))
        using (var queryWindow = new ManualResetEventSlim())
        {
            bool entered = false;
            bool rejectedLiveFailure = false;
            bool rejectedUnrelatedFailure = false;
            Action<int, IntPtr> exitBeforeRead = (pid, sampleHandle) =>
            {
                if (entered) return;
                entered = true;
                using (var child = Process.GetProcessById(pid))
                {
                    // Wait independently from the sampler handle so the regression
                    // still reaches the actual memory read with the old access mask.
                    if (child.Handle == IntPtr.Zero) throw new InvalidOperationException("Fixture child handle is unavailable");
                    rejectedLiveFailure = !SpiderMemorySampler.ExitedDuringMemoryQuery(sampleHandle, 5);
                    childRelease.Set();
                    if (!child.WaitForExit(5000)) throw new TimeoutException("Fixture child did not exit");
                    rejectedUnrelatedFailure = !SpiderMemorySampler.ExitedDuringMemoryQuery(sampleHandle, 6);
                    queryWindow.Set();
                    // PSAPI can return counters from a retained exited handle.
                    // Inject the failing-query result after this real child exits.
                    throw new Win32Exception(299);
                }
            };
            using (var sampler = new SpiderMemorySampler(Self, "--parent " + childName + " " + parentName,
                output, Path.Combine(output, "samples.csv"), exitBeforeRead))
            {
                try
                {
                    Check(queryWindow.Wait(5000), "short-lived child exited between handle open and memory query");
                    parentRelease.Set();
                    Check(sampler.WaitForExit(10000) == 0, "fixture parent exited cleanly");
                    sampler.Finish();
                    Check(sampler.ExitedChildQueries == 1, "sampler recovered exactly one exited child query");
                    Check(rejectedLiveFailure, "access denied on a live child is not an exit race");
                    Check(rejectedUnrelatedFailure, "an unrelated error on an exited child is not suppressed");
                }
                finally
                {
                    childRelease.Set();
                    parentRelease.Set();
                }
            }
        }
    }

    public static int Main(string[] args)
    {
        try
        {
            if (args[0] == "--child") return WaitForRelease(args[1]);
            if (args[0] == "--parent") return RunParent(args[1], args[2]);
            Run(Path.GetFullPath(args[0]));
            return 0;
        }
        catch (Exception error)
        {
            Console.Error.WriteLine(error);
            return 1;
        }
    }
}
