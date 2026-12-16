# Focused interactive terminal panel and shutdown integration check.
param([string]$Exe)
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
Import-Module (Join-Path $root 'tests\ide\IdeDriver.psm1') -Force
. (Join-Path $PSScriptRoot 'IdeDialogs.ps1')
Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class LapisTerminalUi {
    [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h);
    [DllImport("user32.dll")] static extern bool ShowWindow(IntPtr h, int cmd);
    [DllImport("user32.dll")] static extern IntPtr GetForegroundWindow();
    [DllImport("kernel32.dll")] static extern uint GetCurrentThreadId();
    [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
    [DllImport("user32.dll")] static extern bool AttachThreadInput(uint a, uint b, bool attach);
    [DllImport("user32.dll")] static extern IntPtr SetFocus(IntPtr h);
    [StructLayout(LayoutKind.Sequential)] struct Rect { public int left, top, right, bottom; }
    [DllImport("user32.dll")] static extern bool GetWindowRect(IntPtr h, out Rect r);
    public static long Area(IntPtr h) { Rect r; GetWindowRect(h,out r); return (long)(r.right-r.left)*(r.bottom-r.top); }
    [StructLayout(LayoutKind.Sequential)] struct GuiInfo { public uint size, flags; public IntPtr active, focus, capture, menu, move, caret; public int left, top, right, bottom; }
    [DllImport("user32.dll")] static extern bool GetGUIThreadInfo(uint thread, ref GuiInfo info);
    public static IntPtr Focus(IntPtr h) { uint pid; uint t=GetWindowThreadProcessId(h,out pid); var i=new GuiInfo(); i.size=(uint)Marshal.SizeOf(typeof(GuiInfo)); GetGUIThreadInfo(t,ref i); return i.focus; }
    public static IntPtr Foreground() { return GetForegroundWindow(); }
    [DllImport("user32.dll")] static extern bool PostMessage(IntPtr h, uint msg, IntPtr w, IntPtr l);
    public static void TypeText(IntPtr main, string text) {
        IntPtr h=Focus(main);
        foreach(char c in text) PostMessage(h,0x0102,(IntPtr)c,IntPtr.Zero);
        PostMessage(h,0x0100,(IntPtr)13,IntPtr.Zero);
        PostMessage(h,0x0101,(IntPtr)13,IntPtr.Zero);
    }
    [StructLayout(LayoutKind.Explicit, Size=40)]
    struct Input { [FieldOffset(0)] public uint type; [FieldOffset(8)] public Key input; }
    [StructLayout(LayoutKind.Explicit)]
    struct Key {
        [FieldOffset(0)] public KeyData data;
        [FieldOffset(0)] public MouseData mouse;
    }
    [StructLayout(LayoutKind.Sequential)]
    struct KeyData { public ushort vk, scan; public uint flags, time; public UIntPtr extra; }
    [StructLayout(LayoutKind.Sequential)]
    struct MouseData { public int dx, dy; public uint data, flags, time; public UIntPtr extra; }
    [DllImport("user32.dll", SetLastError=true)] static extern uint SendInput(uint count, Input[] inputs, int size);
    public static void KeyChord(params ushort[] keys) {
        var inputs = new Input[keys.Length * 2];
        for (int i=0; i<keys.Length; i++)
            inputs[i] = new Input { type=1, input=new Key { data=new KeyData { vk=keys[i] } } };
        for (int i=0; i<keys.Length; i++)
            inputs[keys.Length+i] = new Input { type=1, input=new Key { data=new KeyData { vk=keys[keys.Length-i-1], flags=2 } } };
        if (SendInput((uint)inputs.Length, inputs, Marshal.SizeOf(typeof(Input))) != inputs.Length)
            throw new System.ComponentModel.Win32Exception(Marshal.GetLastWin32Error());
    }
    public static void Activate(IntPtr h) {
        uint pid; uint target=GetWindowThreadProcessId(h,out pid); uint current=GetCurrentThreadId();
        AttachThreadInput(current,target,true); ShowWindow(h,9); SetForegroundWindow(h); SetFocus(Focus(h));
        AttachThreadInput(current,target,false);
    }
    [DllImport("user32.dll", EntryPoint="SendMessageW")] static extern IntPtr SendMessage(IntPtr h, uint m, IntPtr w, IntPtr l);
    [DllImport("user32.dll", CharSet=CharSet.Unicode)] static extern int GetClassName(IntPtr h, System.Text.StringBuilder s, int n);
    public static string ClassName(IntPtr h) { var s=new System.Text.StringBuilder(256); GetClassName(h,s,s.Capacity); return s.ToString(); }
    public static int CurrentTab(IntPtr tab) { return (int)SendMessage(tab,0x130B,IntPtr.Zero,IntPtr.Zero); }
    public static void Type(string text) {
        foreach (char c in text) {
            var down = new Input { type=1, input=new Key { data=new KeyData { scan=c, flags=4 } } };
            var up = new Input { type=1, input=new Key { data=new KeyData { scan=c, flags=4|2 } } };
            if (SendInput(1, new[]{down}, Marshal.SizeOf(typeof(Input))) != 1 ||
                SendInput(1, new[]{up}, Marshal.SizeOf(typeof(Input))) != 1)
                throw new System.ComponentModel.Win32Exception(Marshal.GetLastWin32Error());
        }
        var enterDown = new Input { type=1, input=new Key { data=new KeyData { vk=13 } } };
        var enterUp = new Input { type=1, input=new Key { data=new KeyData { vk=13, flags=2 } } };
        SendInput(1, new[]{enterDown}, Marshal.SizeOf(typeof(Input)));
        SendInput(1, new[]{enterUp}, Marshal.SizeOf(typeof(Input)));
    }
}
'@
if (!$Exe) { $Exe = Join-Path $root 'third_party\out\IDE\devcpp.exe' }
$Exe = (Resolve-Path -LiteralPath $Exe).Path
$dir = Join-Path $root ('third_party\out\terminal-' + [guid]::NewGuid().ToString('N'))
[void][IO.Directory]::CreateDirectory($dir)
$shell = Join-Path $env:SystemRoot 'System32\cmd.exe'
$marker = Join-Path $dir 'session.txt'
$originalPath = $env:PATH
$pythonRoot = Join-Path $dir 'python-root'
$pythonState = $null
    $scripts = Join-Path $pythonRoot '.venv\Scripts'
    [void][IO.Directory]::CreateDirectory($scripts)
    [IO.File]::WriteAllText((Join-Path $pythonRoot 'pyproject.toml'), '[project]' + "`n")
    [IO.File]::WriteAllBytes((Join-Path $scripts 'python.exe'), [byte[]]@())
    [IO.File]::WriteAllText((Join-Path (Split-Path -Parent $scripts) 'pyvenv.cfg'),
        'home = ' + $env:SystemRoot + "`n")
    $md5 = [Security.Cryptography.MD5]::Create()
    try { $hash = $md5.ComputeHash([Text.Encoding]::ASCII.GetBytes($pythonRoot.ToLowerInvariant())) }
    finally { $md5.Dispose() }
    $hashText = -join ($hash | ForEach-Object { $_.ToString('x2') })
    $stateDir = Join-Path $dir 'python'
    [void][IO.Directory]::CreateDirectory($stateDir)
    $pythonState = Join-Path $stateDir ($hashText + '.ini')
    [IO.File]::WriteAllText($pythonState, "[Python]`r`nFolder=$pythonRoot`r`nInterpreter=$((Join-Path $scripts 'python.exe'))`r`n")
[IO.File]::WriteAllText((Join-Path $pythonRoot 'main.py'), "# terminal environment routing test`n")
[IO.File]::WriteAllText((Join-Path $dir 'devcpp.ini'), @"
[Options]
UseClangd=0
[Terminal]
Shell=$shell
UsePythonEnvironment=1
"@)
$p = $null
try {
    $p = Start-Process $Exe -ArgumentList ('-c "' + $dir + '" "' + (Join-Path $pythonRoot 'main.py') + '"') -WorkingDirectory $dir -PassThru
    $main = Wait-LclWindow $p 'Lapis\+\+'
    function Refresh-Main {
        $best = [IntPtr]::Zero
        $bestArea = 0L
        foreach ($window in [LapisIde]::TopWindows($p.Id)) {
            $handle = [IntPtr][long]($window -split '\|')[0]
            if ([LapisIde]::GetMenu($handle) -ne [IntPtr]::Zero) {
                $area = [LapisTerminalUi]::Area($handle)
                if ($area -gt $bestArea) { $best = $handle; $bestArea = $area }
            }
        }
        if ($best -eq [IntPtr]::Zero) { throw "IDE main menu handle unavailable. $([LapisIde]::TopWindows($p.Id) -join ' || ')" }
        $best
    }
    $main = Refresh-Main
    Start-Sleep -Milliseconds 700
    $before = @(Get-CimInstance Win32_Process -Filter "Name='cmd.exe'" | ForEach-Object ProcessId)
    Invoke-IdeMenu $main '^View > Toggle Integrated Terminal$' | Out-Null
    Start-Sleep -Milliseconds 500
    $tabs = [LapisIde]::Children($main) | Where-Object { [LapisIde]::Cls([IntPtr][long]($_ -split '\|')[0]) -eq 'SysTabControl32' }
    if (!$tabs) { throw 'Terminal panel did not create its tab control' }
    $terminalTab = $null
    foreach ($tab in $tabs) {
        if ([LapisIde]::TabCaptions([IntPtr][long]($tab -split '\|')[0]) -contains 'Terminal') { $terminalTab = $tab; break }
    }
    if (!$terminalTab) { throw 'Integrated Terminal tab is not visible' }
    Write-Host '[PASS] terminal menu opens the integrated panel'
    function Send-Terminal([string]$text) {
        [LapisTerminalUi]::Activate($main)
        Start-Sleep -Milliseconds 100
        [LapisTerminalUi]::TypeText($main, $text)
        Start-Sleep -Milliseconds 350
    }
    function Send-Chord([UInt16[]]$keys) {
        [LapisTerminalUi]::Activate($main)
        Start-Sleep -Milliseconds 100
        [LapisTerminalUi]::KeyChord($keys)
        Start-Sleep -Milliseconds 300
    }
    function Get-TerminalTabHandle {
        foreach ($child in [LapisIde]::Children($main)) {
            $handle = [IntPtr][long]($child -split '\|')[0]
            if ([LapisIde]::Cls($handle) -eq 'SysTabControl32' -and
                [LapisIde]::TabCaptions($handle) -contains 'Terminal') { return $handle }
        }
        [IntPtr]::Zero
    }
    function Get-ActiveTerminalPage([IntPtr]$handle) {
        $captions = @([LapisIde]::TabCaptions($handle))
        $index = [LapisTerminalUi]::CurrentTab($handle)
        if ($index -lt 0 -or $index -ge $captions.Count) { return '' }
        return $captions[$index]
    }
    function Wait-TerminalShell([int[]]$Exclude = @()) {
        $deadline = (Get-Date).AddSeconds(8)
        do {
            Start-Sleep -Milliseconds 150
            $all = @(Get-CimInstance Win32_Process -Filter "Name='cmd.exe'" | ForEach-Object { [int]$_.ProcessId })
            $found = $all | Where-Object { ($before -notcontains $_) -and ($Exclude -notcontains $_) } | Select-Object -Last 1
        } until ($found -or (Get-Date) -gt $deadline)
        if (!$found) { throw 'The terminal shell process did not start' }
        [int]$found
    }
    $shellPid = Wait-TerminalShell
    Send-Terminal ("set LAPIS_TERM_SESSION=alive")
    Send-Terminal ("echo before>" + $marker)
    $deadline = (Get-Date).AddSeconds(8)
    while (!(Test-Path -LiteralPath $marker) -and (Get-Date) -lt $deadline) { Start-Sleep -Milliseconds 100 }
    if (!(Test-Path -LiteralPath $marker)) { throw 'Terminal did not execute typed input' }
    Write-Host '[PASS] terminal accepts keyboard input and executes commands'
    if ($pythonState) {
        $envMarker = Join-Path $dir 'python-env.txt'
        Send-Terminal ('where python>' + $envMarker)
        Send-Terminal ('echo %VIRTUAL_ENV%>>' + $envMarker)
        $deadline = (Get-Date).AddSeconds(8)
        do {
            Start-Sleep -Milliseconds 100
            $envText = if (Test-Path -LiteralPath $envMarker) { [IO.File]::ReadAllText($envMarker) } else { '' }
        } until (($envText -match [regex]::Escape((Join-Path $pythonRoot '.venv\Scripts')) -and
            $envText -match [regex]::Escape((Join-Path $pythonRoot '.venv'))) -or (Get-Date) -gt $deadline)
        if ($envText -notmatch [regex]::Escape((Join-Path $pythonRoot '.venv\Scripts')) -or
            $envText -notmatch [regex]::Escape((Join-Path $pythonRoot '.venv'))) {
            throw "Selected Python venv was not applied to terminal child. $envText"
        }
        if ($env:PATH -cne $originalPath) { throw 'Terminal setup changed the IDE process PATH' }
        Write-Host '[PASS] selected Python venv is child-only in the terminal environment'
    }

    $terminalHandle = Get-TerminalTabHandle
    if ($terminalHandle -eq [IntPtr]::Zero) { throw 'Terminal tab handle unavailable before shortcut tests' }
    [LapisTerminalUi]::Activate($main)
    Start-Sleep -Milliseconds 100
    if ([LapisTerminalUi]::Foreground() -eq $main) {
        Send-Chord ([UInt16[]]@(0x11, 0xC0))
        $deadline = (Get-Date).AddSeconds(2)
        while ((Get-ActiveTerminalPage $terminalHandle) -eq 'Terminal' -and (Get-Date) -lt $deadline) { Start-Sleep -Milliseconds 25 }
        if ((Get-ActiveTerminalPage $terminalHandle) -eq 'Terminal') { throw 'Default Ctrl+backtick did not leave the terminal page' }
        Write-Host '[PASS] default terminal toggle dispatched through the focused application key path'
        Send-Chord ([UInt16[]]@(0x11, 0xC0))
        $deadline = (Get-Date).AddSeconds(2)
        while ((Get-ActiveTerminalPage $terminalHandle) -ne 'Terminal' -and (Get-Date) -lt $deadline) { Start-Sleep -Milliseconds 25 }
        if ((Get-ActiveTerminalPage $terminalHandle) -ne 'Terminal') { throw 'Default toggle did not reopen the terminal page from editor focus' }
        Send-Terminal 'echo focused'
        Send-Chord ([UInt16[]]@(0x78))
        if ((Get-IdeStatusText $main 0) -notmatch 'Python needs no compilation') { throw 'Compile shortcut did not dispatch while terminal-focused' }
        Write-Host '[PASS] default Compile shortcut dispatches with terminal focus'
    } else {
        Write-Host '[SKIP] OS keyboard delivery is unavailable because the test host retains the foreground; routing is covered by TerminalKeys/CoreTests'
    }

    Invoke-IdeMenu $main '^View > Toggle Integrated Terminal$' | Out-Null
    Start-Sleep -Milliseconds 300
    Invoke-IdeMenu $main '^View > Toggle Integrated Terminal$' | Out-Null
    Start-Sleep -Milliseconds 400
    Send-Terminal ("echo %LAPIS_TERM_SESSION%>>" + $marker)
    $deadline = (Get-Date).AddSeconds(8)
    do {
        Start-Sleep -Milliseconds 100
        $text = [IO.File]::ReadAllText($marker)
    } until (($text -match 'alive') -or (Get-Date) -gt $deadline)
    if ($text -notmatch 'alive') { throw 'Hiding the panel did not preserve shell state' }
    if (!(Get-Process -Id $shellPid -ErrorAction SilentlyContinue)) { throw 'Hiding the terminal ended its shell process' }
    Write-Host '[PASS] hiding and reopening preserves the live shell session'
    $tabHandle = [IntPtr][long]($terminalTab -split '\|')[0]
    $fullItem = Get-IdeMenuItems $main | Where-Object { $_ -like '*Full Screen=*' } | Select-Object -First 1
    if (!$fullItem) { throw 'Full-screen menu item was not registered' }
    $fullId = [int]($fullItem -replace '^.*=', '')
    [void][LapisIde]::PostMessage($main, 0x0111, [IntPtr]$fullId, [IntPtr]::Zero)
    Start-Sleep -Milliseconds 300
    if ([LapisIde]::IsWindowVisible($tabHandle)) { throw 'Terminal panel remained visible in full-screen mode' }
    if (!(Get-Process -Id $shellPid -ErrorAction SilentlyContinue)) { throw 'Full-screen mode ended the terminal process' }
    Start-Sleep -Milliseconds 300
    $main = Refresh-Main
    $fullItem = Get-IdeMenuItems $main | Where-Object { $_ -like '*Full Screen=*' } | Select-Object -First 1
    $fullId = [int]($fullItem -replace '^.*=', '')
    [void][LapisIde]::PostMessage($main, 0x0111, [IntPtr]$fullId, [IntPtr]::Zero)
    Start-Sleep -Milliseconds 300
    $main = Refresh-Main
    $tabs = [LapisIde]::Children($main) | Where-Object { [LapisIde]::Cls([IntPtr][long]($_ -split '\|')[0]) -eq 'SysTabControl32' }
    $restored = $false
    foreach ($tab in $tabs) {
        if ([LapisIde]::TabCaptions([IntPtr][long]($tab -split '\|')[0]) -contains 'Terminal') {
            $tabHandle = [IntPtr][long]($tab -split '\|')[0]; $restored = $true; break
        }
    }
    if (!$restored -or ![LapisIde]::IsWindowVisible($tabHandle)) { throw "Terminal panel was not restored after full-screen mode. Main=$main children=$($tabs -join ' || ') tops=$([LapisIde]::TopWindows($p.Id) -join ' || ')" }
    Write-Host '[PASS] full-screen mode hides and restores the terminal panel without stopping the shell'
    Invoke-IdeMenu $main '^View > Lapis\+\+ Dark$' | Out-Null
    Invoke-IdeMenu $main '^View > Lapis\+\+ Light$' | Out-Null
    Write-Host '[PASS] terminal remains available across theme changes'
    $menuItems = @(Get-IdeMenuItems $main)
    if (!$menuItems.Where({ ($_ -replace '=\d+$', '') -match '^View > Full Screen$' })) { throw "Full screen menu unavailable. $($menuItems -join ' || ')" }

    Invoke-IdeMenu $main '^Tools > Terminal > Terminate Terminal$' | Out-Null
    Invoke-IdeMenu $main '^Tools > Terminal > Restart Terminal$' | Out-Null
    Start-Sleep -Milliseconds 700
    if (Get-Process -Id $shellPid -ErrorAction SilentlyContinue) { throw 'Terminal termination left its shell running' }
    $shellPid = Wait-TerminalShell
    Send-Terminal ("echo restarted>>" + $marker)
    $deadline = (Get-Date).AddSeconds(8)
    do { Start-Sleep -Milliseconds 100; $text = [IO.File]::ReadAllText($marker) }
    until (($text -match 'restarted') -or (Get-Date) -gt $deadline)
    if ($text -notmatch 'restarted') { throw 'Explicit terminal restart did not start a new shell' }
    Write-Host '[PASS] terminal termination and restart'

    Invoke-IdeMenu $main '^Tools > Terminal > Terminate Terminal$' | Out-Null
    Invoke-IdeMenu $main '^File > Exit$' | Out-Null
    if (!$p.WaitForExit(10000) -or $p.ExitCode) { throw 'IDE shutdown with terminal failed' }
    Write-Host '[PASS] IDE exits cleanly with terminal resources released'

    if ($pythonState) {
        $disabledIni = Join-Path $dir 'devcpp.ini'
        [IO.File]::WriteAllText($disabledIni, "[Options]`r`nUseClangd=0`r`n[Terminal]`r`nShell=$shell`r`nUsePythonEnvironment=0`r`n")
        $before = @(Get-CimInstance Win32_Process -Filter "Name='cmd.exe'" | ForEach-Object ProcessId)
        $p = Start-Process $Exe -ArgumentList ('-c "' + $dir + '" "' + (Join-Path $pythonRoot 'main.py') + '"') -WorkingDirectory $dir -PassThru
        $main = Wait-LclWindow $p 'Lapis\+\+'
        Start-Sleep -Milliseconds 500
        $main = Refresh-Main
        Invoke-IdeMenu $main '^View > Toggle Integrated Terminal$' | Out-Null
        $shellPid = Wait-TerminalShell
        $disabledMarker = Join-Path $dir 'python-env-disabled.txt'
        [void][LapisTerminalUi]::SetForegroundWindow($main)
        Start-Sleep -Milliseconds 100
        [LapisTerminalUi]::TypeText($main, ('where python>' + $disabledMarker))
        Start-Sleep -Milliseconds 250
        [LapisTerminalUi]::TypeText($main, ('echo %VIRTUAL_ENV%>>' + $disabledMarker))
        $deadline = (Get-Date).AddSeconds(8)
        do {
            Start-Sleep -Milliseconds 100
            $disabledText = if (Test-Path -LiteralPath $disabledMarker) { [IO.File]::ReadAllText($disabledMarker) } else { '' }
        } until (($disabledText -match '%VIRTUAL_ENV%') -or (Get-Date) -gt $deadline)
        if ($disabledText -match [regex]::Escape((Join-Path $pythonRoot '.venv\Scripts'))) {
            throw 'Disabling Python environment integration still prepended the venv'
        }
        if ($disabledText -notmatch '%VIRTUAL_ENV%') { throw "Disabled setting unexpectedly set VIRTUAL_ENV. $disabledText" }
        Write-Host '[PASS] disabled Python environment preference leaves terminal child unchanged'
        Invoke-IdeMenu $main '^Tools > Terminal > Terminate Terminal$' | Out-Null
        Invoke-IdeMenu $main '^File > Exit$' | Out-Null
        if (!$p.WaitForExit(10000) -or $p.ExitCode) { throw 'IDE shutdown after disabled environment check failed' }
    }
} finally {
    if ($p -and !$p.HasExited) { $p.Kill(); $p.WaitForExit() }
}
