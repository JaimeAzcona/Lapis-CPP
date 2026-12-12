<#
.SYNOPSIS
  Builds a Delphi project or package through the Delphi IDE's batch-build mode.

.DESCRIPTION
  Delphi Community Edition disables the command-line compiler (dcc32 and the MSBuild DCC task
  print "This version of the product does not support command line compiling"). The IDE itself can
  still build without user interaction: "bds.exe -pDelphi -ns -b <project>". It compiles the
  project's active configuration, writes the compiler log to <project>.err, and exits.

  Notes:
  - On first load, the IDE upgrades an old .dproj in place (and creates one for a bare .dpk/.dpr).
  - The batch build is unattended only if the IDE has nothing to ask. Old-format .dproj files are
    upgraded in memory and then trigger "save changes?" prompts; forms whose component classes are
    not registered trigger "Error reading form". Keep project files in the current format and install
    the design-time packages (see docs/BUILDING.md).
  - This script watches only the IDE instance it started. A dialog is any visible window of that
    instance while the main IDE window is disabled or not shown yet. Rules:
    * The Community Edition "EULA Reminder" (informational, reviewed by the user) is dismissed, but
      only in its known shape (one OK/Close button, no accept wording, no checkbox). An image is kept
      as <project>.eula-reminder-<time>-0.png. The same reminder also comes as a notification window
      (TCENotificationDialog, empty title, painted text): its text is read with Windows' built-in OCR,
      and it is dismissed only if it reads "Community Edition EULA Reminder", has one OK button and
      nothing else, and asks nothing to be accepted (otherwise exit 3).
    * Any other dialog whose title mentions a licence/EULA/agreement/terms, or that asks to
      accept/agree/decline: never answered.
      The instance is closed and the script exits with code 3 so a person can handle it.
    * "Save changes to project ...?" after the build: No (Yes with -SaveProject). No files are written
      unless -SaveProject is given.
    * "Error Reading Form": stops the build, unless -CancelFormReadErrors (then Cancel, never Ignore,
      and the IDE's follow-up "Error creating form in X.dfm" message is acknowledged with OK).
    * Any other dialog open for 10 s: an image is saved as <project>.dialog<n>.png, the instance is
      closed and the script exits with code 2.
  - Overall timeout: -TimeoutSeconds (default 900). The instance is then closed and the exit code is 1.

.PARAMETER Project
  Path to a .dproj, .dpk or .dpr.

.PARAMETER SaveProject
  Answer the IDE's "Save changes to project ...?" prompt with Yes instead of No. Use once to store an
  old .dproj in the current format; later batch builds of it then run without any prompt.

.PARAMETER CancelFormReadErrors
  Answer "Error Reading Form" with Cancel (never Ignore) and continue. Only for building a package whose
  own design-time forms use the classes that package registers, so the error is unavoidable before its
  first install. Cancel opens no form and changes no file. Without this switch the build stops.

.PARAMETER TimeoutSeconds
  How long to wait for the IDE (default 900).

.OUTPUTS
  Prints the tail of the log. Exit code 0 on "Success", 1 on failure or timeout, 2 when an unknown
  dialog blocked the build, 3 when a licence dialog needs a person.
#>
param(
    [Parameter(Mandatory)] [string]$Project,
    [switch]$SaveProject,
    [switch]$CancelFormReadErrors,
    [int]$TimeoutSeconds = 900,
    [int]$TailLines = 40
)

$ErrorActionPreference = 'Stop'
$studio = Get-ChildItem 'C:\Program Files (x86)\Embarcadero\Studio' -Directory -ErrorAction SilentlyContinue |
          Where-Object { Test-Path (Join-Path $_.FullName 'bin\bds.exe') } |
          Sort-Object { [version]$_.Name } | Select-Object -Last 1
if (-not $studio) { Write-Error 'No Delphi installation (Studio\<ver>\bin\bds.exe) found.' }
$bds = Join-Path $studio.FullName 'bin\bds.exe'

$Project = (Resolve-Path $Project).Path
$err = [IO.Path]::ChangeExtension($Project, '.err')
if (Test-Path $err) { Remove-Item $err -Force }

# Finds the modal windows of the IDE instance (any class) and describes them as
# "[WindowClass] Title | ChildClass=ChildText | ...", so prompts can be answered or reported.
if (-not ('LapisDialogProbe' -as [type])) {
    Add-Type -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using System.Text;
public static class LapisDialogProbe {
    delegate bool EnumProc(IntPtr hWnd, IntPtr lParam);
    [DllImport("user32.dll")] static extern bool EnumWindows(EnumProc cb, IntPtr lParam);
    [DllImport("user32.dll")] static extern bool EnumChildWindows(IntPtr parent, EnumProc cb, IntPtr lParam);
    [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr hWnd, out uint pid);
    [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr hWnd);
    [DllImport("user32.dll")] static extern bool IsWindowEnabled(IntPtr hWnd);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetClassName(IntPtr hWnd, StringBuilder sb, int max);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetWindowText(IntPtr hWnd, StringBuilder sb, int max);
    [StructLayout(LayoutKind.Sequential)] struct RECT { public int L, T, R, B; }
    [DllImport("user32.dll")] static extern bool GetWindowRect(IntPtr hWnd, out RECT r);
    [DllImport("user32.dll")] static extern bool PrintWindow(IntPtr hWnd, IntPtr hdc, uint flags);
    static readonly List<IntPtr> handles = new List<IntPtr>();
    [DllImport("user32.dll")] static extern IntPtr SendMessage(IntPtr hWnd, uint msg, IntPtr w, IntPtr l);
    // Clicks the child button whose caption is buttonText (e.g. "&No") in the dialogs found by the
    // last Dialogs() call. Returns true if a button was clicked.
    public static bool ClickButton(string buttonText) {
        bool clicked = false;
        foreach (var h in handles) {
            EnumChildWindows(h, (ch, l) => {
                if (!clicked && Text(ch) == buttonText) { SendMessage(ch, 0x00F5 /* BM_CLICK */, IntPtr.Zero, IntPtr.Zero); clicked = true; }
                return true;
            }, IntPtr.Zero);
        }
        return clicked;
    }
    // Clicks the button with this text in dialog 'index' of the last Dialogs() call only
    public static bool ClickButtonIn(int index, string buttonText) {
        bool clicked = false;
        if (index < 0 || index >= handles.Count) return false;
        EnumChildWindows(handles[index], (ch, l) => {
            if (!clicked && Text(ch) == buttonText) { SendMessage(ch, 0x00F5 /* BM_CLICK */, IntPtr.Zero, IntPtr.Zero); clicked = true; }
            return true;
        }, IntPtr.Zero);
        return clicked;
    }
    // Saves an image of dialog 'index' of the last Dialogs() call
    public static bool CaptureOne(int index, string path) {
        if (index < 0 || index >= handles.Count) return false;
        RECT r; if (!GetWindowRect(handles[index], out r)) return false;
        int w = r.R - r.L, ht = r.B - r.T; if (w <= 0 || ht <= 0) return false;
        using (var bmp = new System.Drawing.Bitmap(w, ht))
        using (var g = System.Drawing.Graphics.FromImage(bmp)) {
            IntPtr dc = g.GetHdc(); PrintWindow(handles[index], dc, 2); g.ReleaseHdc(dc);
            bmp.Save(path, System.Drawing.Imaging.ImageFormat.Png);
        }
        return true;
    }
    // Saves an image of each dialog found by the last Dialogs() call (the question text of VCL
    // message boxes is painted, not a child window, so it can only be read from an image).
    public static void Capture(string pathPrefix) {
        int i = 0;
        foreach (var h in handles) {
            RECT r; if (!GetWindowRect(h, out r)) continue;
            int w = r.R - r.L, ht = r.B - r.T; if (w <= 0 || ht <= 0) continue;
            using (var bmp = new System.Drawing.Bitmap(w, ht))
            using (var g = System.Drawing.Graphics.FromImage(bmp)) {
                IntPtr dc = g.GetHdc(); PrintWindow(h, dc, 2); g.ReleaseHdc(dc);
                bmp.Save(pathPrefix + (i++) + ".png", System.Drawing.Imaging.ImageFormat.Png);
            }
        }
    }
    static string Text(IntPtr h) { var sb = new StringBuilder(1024); GetWindowText(h, sb, 1024); return sb.ToString(); }
    static string Cls(IntPtr h) { var sb = new StringBuilder(256); GetClassName(h, sb, 256); return sb.ToString(); }
    // A modal window is assumed when the IDE main window (TAppBuilder) is not visible yet or is
    // disabled. Then every other visible top-level window of the process is returned, whatever its
    // class (message boxes, VCL forms such as licence reminders, Windows dialogs).
    public static string[] Dialogs(uint processId) {
        var found = new List<string>();
        handles.Clear();
        var windows = new List<IntPtr>();
        IntPtr main = IntPtr.Zero;
        EnumWindows((h, l) => {
            uint pid; GetWindowThreadProcessId(h, out pid);
            if (pid == processId && IsWindowVisible(h)) {
                string c = Cls(h);
                if (c == "TAppBuilder") main = h;
                else if (c != "TApplication" && c.IndexOf("Hint", StringComparison.OrdinalIgnoreCase) < 0 &&
                         c.IndexOf("tooltip", StringComparison.OrdinalIgnoreCase) < 0) windows.Add(h);
            }
            return true;
        }, IntPtr.Zero);
        bool modal = main == IntPtr.Zero || !IsWindowEnabled(main);
        foreach (var h in windows) {
            string c = Cls(h);
            if (!modal && c != "#32770" && c != "TMessageForm") continue;
            var parts = new List<string> { "[" + c + "] " + Text(h) };
            EnumChildWindows(h, (ch, l2) => { string t = Text(ch); if (t.Length > 0) parts.Add(Cls(ch) + "=" + t); return true; }, IntPtr.Zero);
            found.Add(string.Join(" | ", parts));
            handles.Add(h);
        }
        return found.ToArray();
    }
}
'@ -ReferencedAssemblies System.Drawing
}

# Text in an image, read with the OCR built into Windows (Windows.Media.Ocr; nothing is installed).
# Used for dialogs whose text is painted rather than held by child windows.
function Get-ImageText([string]$Path) {
    Add-Type -AssemblyName System.Runtime.WindowsRuntime
    $null = [Windows.Storage.StorageFile, Windows.Storage, ContentType = WindowsRuntime]
    $null = [Windows.Media.Ocr.OcrEngine, Windows.Foundation, ContentType = WindowsRuntime]
    $null = [Windows.Graphics.Imaging.BitmapDecoder, Windows.Foundation, ContentType = WindowsRuntime]
    $asTask = @([System.WindowsRuntimeSystemExtensions].GetMethods() | Where-Object {
        $_.Name -eq 'AsTask' -and $_.GetParameters().Count -eq 1 -and $_.GetParameters()[0].ParameterType.Name -eq 'IAsyncOperation`1' })[0]
    function Wait-Op($Op, [Type]$T) { $task = $asTask.MakeGenericMethod($T).Invoke($null, @($Op)); [void]$task.Wait(-1); $task.Result }
    $file = Wait-Op ([Windows.Storage.StorageFile]::GetFileFromPathAsync($Path)) ([Windows.Storage.StorageFile])
    $stream = Wait-Op ($file.OpenAsync([Windows.Storage.FileAccessMode]::Read)) ([Windows.Storage.Streams.IRandomAccessStream])
    try {
        $decoder = Wait-Op ([Windows.Graphics.Imaging.BitmapDecoder]::CreateAsync($stream)) ([Windows.Graphics.Imaging.BitmapDecoder])
        $bitmap = Wait-Op ($decoder.GetSoftwareBitmapAsync()) ([Windows.Graphics.Imaging.SoftwareBitmap])
        $engine = [Windows.Media.Ocr.OcrEngine]::TryCreateFromUserProfileLanguages()
        (Wait-Op ($engine.RecognizeAsync($bitmap)) ([Windows.Media.Ocr.OcrResult])).Text
    } finally { $stream.Dispose() }
}

Write-Host "Delphi $($studio.Name): building $Project"
$p = Start-Process $bds -ArgumentList '-pDelphi', '-ns', '-b', "`"$Project`"" -PassThru
$deadline = (Get-Date).AddSeconds($TimeoutSeconds)
$dialogSince = $null
$formErrorAnswered = $false
while (-not $p.WaitForExit(2000)) {
    $dlgs = [LapisDialogProbe]::Dialogs([uint32]$p.Id)
    $buildDone = (Test-Path $err) -and [bool](Get-Content $err | Where-Object { $_ -match '^\s*(Success|Failed)\s*$' })

    # 0. The same EULA reminder also comes as a TCENotificationDialog with an empty title, whose text
    #    is painted (no child window holds it), possibly while other windows are open. Its text is read
    #    from an image with OCR; it is dismissed only if it is that reminder, with one OK button and no
    #    other control, and nothing in it asks to accept or agree.
    $handled = $false
    for ($i = 0; $i -lt $dlgs.Count; $i++) {
        $dparts = $dlgs[$i] -split ' \| '
        if ($dparts[0] -notmatch '^\[TCENotificationDialog\]') { continue }
        $shot = [IO.Path]::ChangeExtension($Project, ".eula-reminder-$(Get-Date -Format 'yyyyMMdd-HHmmss').png")
        $text = ''
        try { if ([LapisDialogProbe]::CaptureOne($i, $shot)) { $text = Get-ImageText $shot } } catch { $text = '' }
        $others = @($dparts | Select-Object -Skip 1 | Where-Object { $_ -ne 'TButton=OK' })
        if ($text -match '(?i)\b(accept|agree|decline)\b|i have read') { # whole words: 'Agreement' is in the reminder
            Stop-Process -Id $p.Id -Force
            Write-Host 'NEEDS YOUR ACTION: a Community Edition notification asks to accept or agree. It was not'
            Write-Host 'answered, and the build instance was closed. Handle it yourself in Delphi, then build again.'
            Write-Host "  Text (OCR): $text"
            Write-Host "  Image: $shot"
            exit 3
        }
        if ($text -match 'Community Edition EULA Reminder' -and $dparts.Count -eq 2 -and $others.Count -eq 0 -and
            [LapisDialogProbe]::ClickButtonIn($i, 'OK')) {
            Write-Host "Dismissed the Community Edition EULA reminder (notification window; image: $shot)"
            $dialogSince = $null
            $handled = $true
            break
        }
        Remove-Item $shot -ErrorAction SilentlyContinue # not the reminder: left to the rules below
    }
    if ($handled) { continue }

    if ($dlgs.Count -eq 1) {
        $parts = $dlgs[0] -split ' \| '
        $title = $parts[0] -replace '^\[[^\]]*\] ', ''
        $controls = @($parts | Select-Object -Skip 1 | Where-Object { $_ -match '^[^=]*(Button|CheckBox)[^=]*=' } |
                      ForEach-Object { $_.Substring($_.IndexOf('=') + 1) })
        $buttons = @($parts | Select-Object -Skip 1 | Where-Object { $_ -match '^[^=]*Button[^=]*=' -and $_ -notmatch 'RadioButton' } |
                     ForEach-Object { $_.Substring($_.IndexOf('=') + 1) })
        $hasChoice = [bool]($parts | Select-Object -Skip 1 | Where-Object { $_ -match '^[^=]*(CheckBox|RadioButton)[^=]*=' })
        $acceptWords = $dlgs[0] -match '(?i)\baccept|\bagree|\bdecline|i have read'
        $licenceWords = $title -match '(?i)licen[cs]e|EULA|agreement|terms'

        # 1. The Community Edition "EULA Reminder" (reviewed by the user, informational): dismiss it
        #    only in its known shape: one OK/Close button, no accept wording, no checkbox or radio button.
        if ($title -match '(?i)EULA Reminder' -and -not $acceptWords -and -not $hasChoice -and
            $buttons.Count -eq 1 -and $controls.Count -eq 1 -and $buttons[0] -match '^&?(OK|Close)$') {
            $shot = [IO.Path]::ChangeExtension($Project, ".eula-reminder-$(Get-Date -Format 'yyyyMMdd-HHmmss')-")
            try { [LapisDialogProbe]::Capture($shot) } catch { }
            if ([LapisDialogProbe]::ClickButton($buttons[0])) {
                Write-Host "Dismissed the Community Edition EULA reminder (image: ${shot}0.png)"
                $dialogSince = $null
                continue
            }
        }

        # 2. Anything else about a licence, or asking to accept/agree: never answered.
        # (A checkbox alone is not enough: the IDE's build progress window has one.)
        if ($parts[0] -notmatch '^\[TProgressForm\]' -and ($acceptWords -or $licenceWords)) {
            $shot = [IO.Path]::ChangeExtension($Project, '.licence')
            try { [LapisDialogProbe]::Capture($shot) } catch { }
            Stop-Process -Id $p.Id -Force
            Write-Host 'NEEDS YOUR ACTION: the IDE shows a licence or acceptance dialog. It was not answered,'
            Write-Host 'and the build instance was closed. Handle it yourself in Delphi, then build again.'
            Write-Host "  $($dlgs[0])"
            Write-Host "  Image: ${shot}0.png"
            exit 3
        }

        # 2b. The build progress window stays open with an OK button when a compile ends with errors.
        #     Closing it lets the IDE write <project>.err and exit; the log then decides the result.
        if ($parts[0] -match '^\[TProgressForm\]' -and $buttons.Count -eq 1 -and $buttons[0] -eq 'OK') {
            if ([LapisDialogProbe]::ClickButton('OK')) {
                Write-Host 'Closed the build progress window (the compile reported errors).'
                $dialogSince = $null
                continue
            }
        }

        # 3. The IDE's "Save changes to project ...?" once the build has finished: No, or Yes with -SaveProject.
        if ($buildDone -and $title -eq 'Confirm' -and ($buttons -contains '&Yes') -and
            ($buttons -contains '&No') -and ($buttons -contains 'Cancel')) {
            $answer = if ($SaveProject) { '&Yes' } else { '&No' }
            if ([LapisDialogProbe]::ClickButton($answer)) {
                Write-Host "Answered the IDE's save prompt: $($answer.TrimStart('&'))"
                $dialogSince = $null
                continue
            }
        }

        # 4. "Error Reading Form": Cancel only when explicitly allowed; never Ignore (it can drop properties).
        #    The IDE then reports "Error creating form in X.dfm" (OK only), which is acknowledged.
        if ($CancelFormReadErrors -and $title -match '^Error Reading Form' -and ($buttons -contains 'Cancel')) {
            if ([LapisDialogProbe]::ClickButton('Cancel')) {
                Write-Host "WARNING: answered Cancel to: $title (form not opened, nothing changed)"
                $formErrorAnswered = $true
                $dialogSince = $null
                continue
            }
        }
        if ($CancelFormReadErrors -and $formErrorAnswered -and $title -eq 'Error' -and
            $buttons.Count -eq 1 -and $buttons[0] -eq 'OK') {
            $shot = [IO.Path]::ChangeExtension($Project, ".form-error-$(Get-Date -Format 'yyyyMMdd-HHmmss')-")
            try { [LapisDialogProbe]::Capture($shot) } catch { }
            if ([LapisDialogProbe]::ClickButton('OK')) {
                Write-Host "WARNING: acknowledged the follow-up form error (image: ${shot}0.png)"
                $dialogSince = $null
                continue
            }
        }
    }
    if ($dlgs.Count -gt 0) {
        # Give transient progress dialogs a few seconds to go away on their own
        if (-not $dialogSince) { $dialogSince = Get-Date }
        elseif (((Get-Date) - $dialogSince).TotalSeconds -ge 10) {
            $shot = [IO.Path]::ChangeExtension($Project, '.dialog')
            try { [LapisDialogProbe]::Capture($shot) } catch { Write-Host "  (could not capture dialog image: $_)" }
            Stop-Process -Id $p.Id -Force
            Write-Host 'BLOCKED: the IDE opened a dialog during the batch build and was closed:'
            $dlgs | ForEach-Object { Write-Host "  $_" }
            Write-Host "  Image(s): $shot<n>.png"
            if (Test-Path $err) { Get-Content $err | Select-Object -Last $TailLines | ForEach-Object { Write-Host $_ } }
            exit 2
        }
    } else { $dialogSince = $null }
    if ((Get-Date) -gt $deadline) {
        Stop-Process -Id $p.Id -Force
        Write-Host "TIMEOUT after $TimeoutSeconds s; the IDE instance started by this script was closed."
        exit 1
    }
}
if (-not (Test-Path $err)) { Write-Host "No log written ($err)."; exit 1 }

$log = Get-Content $err
$log | Select-Object -Last $TailLines | ForEach-Object { Write-Host $_ }
$ok = [bool]($log | Where-Object { $_ -match '^\s*Success\s*$' })
if ($ok) { exit 0 } else { exit 1 }
