# LCL TBitBtn captions are painted by the form. Windows reports empty titles.
Add-Type -TypeDefinition @"
using System;
using System.Runtime.InteropServices;
public static class LclLayout {
    [StructLayout(LayoutKind.Sequential)]
    struct Rect { public int Left, Top, Right, Bottom; }
    [DllImport("user32.dll")] static extern bool GetWindowRect(IntPtr window, out Rect r);
    [DllImport("user32.dll")] public static extern int GetDlgCtrlID(IntPtr window);
    [DllImport("user32.dll")] public static extern IntPtr GetParent(IntPtr window);
    public static int Left(IntPtr window) {
        Rect r;
        if (!GetWindowRect(window, out r)) throw new InvalidOperationException();
        return r.Left;
    }
    [DllImport("user32.dll")] public static extern bool IsWindowEnabled(IntPtr window);
    public static int Top(IntPtr window) {
        Rect r;
        if (!GetWindowRect(window, out r)) throw new InvalidOperationException();
        return r.Top;
    }
}
"@
function Invoke-LclAnswer($p, [string]$title, [int]$seconds) {
    $deadline = (Get-Date).AddSeconds($seconds)
    do {
        Start-Sleep -Milliseconds 200
        foreach ($win in [LapisIde]::TopWindows($p.Id)) {
            $handle = [IntPtr][long]($win -split '\|')[0]
            $buttons = [LapisIde]::Children($handle)
            $button = $buttons | Where-Object { $_ -match "\|Button\|&?$title$" } | Select-Object -First 1
            if (!$button -and $win -match '\|Window\|(Confirmation|Warning)$') {
                $ordered = @($buttons | Where-Object { $_ -match '\|Button\|$' } |
                    Sort-Object { [LclLayout]::Left([IntPtr][long]($_ -split '\|')[0]) })
                if ($ordered.Count -in 2,3) {
                    $button = if ($title -eq 'Yes') { $ordered[0] } else { $ordered[1] }
                }
            }
            if ($button) {
                [void][LapisIde]::PostMessage([IntPtr][long]($button -split '\|')[0], 0xf5, [IntPtr]::Zero, [IntPtr]::Zero)
                return
            }
        }
    } until ($p.HasExited -or (Get-Date) -gt $deadline)
    throw "Expected $title in dialog. $([LapisIde]::TopWindows($p.Id)) $buttons"
}
function Wait-LclWindow($p, [string]$pattern, [int]$seconds = 10) {
    $deadline = (Get-Date).AddSeconds($seconds)
    do {
        Start-Sleep -Milliseconds 150
        $win = [LapisIde]::TopWindows($p.Id) | Where-Object { $_ -match $pattern } | Select-Object -First 1
    } until ($win -or $p.HasExited -or (Get-Date) -gt $deadline)
    if (!$win) { throw "No window matching $pattern. $([LapisIde]::TopWindows($p.Id))" }
    [IntPtr][long]($win -split '\|')[0]
}
# Common file dialog (Vista or classic): type a full path and press Save/Open, or Cancel when $path is empty.
# The file name box is the combo with ID 1148 (open) or 1001 (save); the address bar's hidden combo is not.
function Invoke-FileDialog($p, [string]$title, [string]$path) {  # title is a regex
    $dialog = Wait-LclWindow $p ('\|#32770\|' + $title + '$') 15
    $deadline = (Get-Date).AddSeconds(10)
    do {
        Start-Sleep -Milliseconds 200
        $all = [LapisIde]::Children($dialog) | ForEach-Object { [IntPtr][long]($_ -split '\|')[0] }
        $edit = $all | Where-Object { [LapisIde]::Cls($_) -eq 'Edit' } | Where-Object {
            $h = $_; $found = $false
            while ($h -ne [IntPtr]::Zero -and $h -ne $dialog) {
                if ([LclLayout]::GetDlgCtrlID($h) -in 1148, 1001, 1152 -and [LapisIde]::Cls($h) -match 'ComboBox|Edit') { $found = $true; break }
                $h = [LclLayout]::GetParent($h)
            }
            $found } | Select-Object -First 1
        $button = $all | Where-Object { [LapisIde]::Cls($_) -eq 'Button' -and [LclLayout]::GetDlgCtrlID($_) -eq $(if ($path) { 1 } else { 2 }) } |
            Select-Object -First 1
    } until (($edit -and $button) -or (Get-Date) -gt $deadline)
    if (!$edit -or !$button) { throw "File dialog controls not found. $([LapisIde]::Children($dialog))" }
    if ($path) { [LapisIde]::SetText($edit, $path) }
    [void][LapisIde]::PostMessage($button, 0xf5, [IntPtr]::Zero, [IntPtr]::Zero)
}