# LCL TBitBtn captions are painted by the form. Windows reports empty titles.
Add-Type -TypeDefinition @"
using System;
using System.Runtime.InteropServices;
public static class LclLayout {
    [StructLayout(LayoutKind.Sequential)]
    struct Rect { public int Left, Top, Right, Bottom; }
    [DllImport("user32.dll")] static extern bool GetWindowRect(IntPtr window, out Rect r);
    public static int Left(IntPtr window) {
        Rect r;
        if (!GetWindowRect(window, out r)) throw new InvalidOperationException();
        return r.Left;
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
