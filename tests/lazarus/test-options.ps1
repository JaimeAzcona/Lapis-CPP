# Per-instance options validation, cancel, defaults and restart.
param([string]$Exe)
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
Import-Module (Join-Path $root 'tests\ide\IdeDriver.psm1') -Force
. (Join-Path $PSScriptRoot 'IdeDialogs.ps1')
if (!$Exe) { $Exe = Join-Path $root 'third_party\out\IDE\devcpp.exe' }
$Exe = (Resolve-Path -LiteralPath $Exe).Path
$dir = Join-Path $root ('third_party\out\options-' + [guid]::NewGuid().ToString('N'))
[void][IO.Directory]::CreateDirectory($dir)
$ini = Join-Path $dir 'devcpp.ini'
$src = Join-Path $dir 'main.cpp'
# The header is only in the compiler set's C++ include folder (Tools > Compiler Options).
$incs = Join-Path $dir 'set includes'
[void][IO.Directory]::CreateDirectory($incs)
[IO.File]::WriteAllText((Join-Path $incs 'fromset.h'), "#define FROM_SET 1`n")
[IO.File]::WriteAllText($src, "#include `"fromset.h`"`nint main(){return 0;}")
Add-Type -Name EditStyle -Namespace Lapis -MemberDefinition '[System.Runtime.InteropServices.DllImport("user32.dll")] public static extern int GetWindowLong(System.IntPtr h, int i);'
function Get-Memos([IntPtr]$owner) {
    @([LapisIde]::Children($owner) | Where-Object { $_ -match '\|Edit\|' } |
        ForEach-Object { [IntPtr][long]($_ -split '\|')[0] } |
        Where-Object { [Lapis.EditStyle]::GetWindowLong($_, -16) -band 4 } | Sort-Object { [LclLayout]::Top($_) })
}
$vcpkg = Join-Path $root 'third_party\vcpkg'
$usePackages = Test-Path "$vcpkg\vcpkg.exe"
[IO.File]::WriteAllLines($ini, @('[Other]', 'keep=1','[Options]','RecoveryInterval=15'))
if ($usePackages) { [IO.File]::AppendAllText($ini, ('VcpkgPath="' + $vcpkg + '"' + [Environment]::NewLine)) }
function Wait-Window([string]$pattern) {
    $deadline = (Get-Date).AddSeconds(10)
    do {
        Start-Sleep -Milliseconds 150
        $w = [LapisIde]::TopWindows($p.Id) | Where-Object { $_ -match $pattern } | Select-Object -First 1
        if ($w) { return [IntPtr][long]($w -split '\|')[0] }
    } until ($p.HasExited -or (Get-Date) -gt $deadline)
    throw "Expected $pattern. Exited: $($p.HasExited) $(if ($p.HasExited) { $p.ExitCode }). $([LapisIde]::TopWindows($p.Id))"
}
function Get-Field([IntPtr]$owner, [string]$pattern) {
    $w = [LapisIde]::Children($owner) | Where-Object { $_ -match $pattern } | Select-Object -First 1
    if (!$w) { throw "Missing $pattern. $([LapisIde]::Children($owner))" }
    return [IntPtr][long]($w -split '\|')[0]
}
function Invoke-Button([IntPtr]$button) {
    [void][LapisIde]::PostMessage($button, 0xf5, [IntPtr]::Zero, [IntPtr]::Zero)
    Start-Sleep -Milliseconds 350
}
function Open-Options {
    Invoke-IdeMenu $main '^Tools > Environment Options' | Out-Host
    return Wait-Window '\|Environment Options$'
}
function Assert-Invalid([IntPtr]$field, [string]$value) {
    [LapisIde]::SetText($field, $value)
    Invoke-Button (Get-Field $dlg '\|Button\|OK$')
    $errorBox = Wait-Window '\|Error$'
    Invoke-Button (Get-Field $errorBox '\|Button\|')
    if ((Get-FileHash $ini).Hash -ne $before -or (Wait-Window '\|Environment Options$') -ne $dlg) {
        throw 'Invalid setting persisted or closed options'
    }
}
foreach ($pass in 1,2) {
    $p = Start-Process $Exe -ArgumentList ('-c "' + $dir + '" "' + $src + '"') -WorkingDirectory $dir -PassThru -WindowStyle Hidden
    try {
        $main = Wait-Window '\|Window\|.*main.cpp - Lapis'
        $dlg = Open-Options
        $before = (Get-FileHash $ini).Hash
        if ($pass -eq 1) {
            if ($usePackages) {
                $folder = Get-Field $dlg '\|Edit\|.*\\vcpkg$'
                Assert-Invalid $folder $dir
                [LapisIde]::SetText($folder, $vcpkg)
            }
            $recovery = Get-Field $dlg '\|Edit\|15$'
            Assert-Invalid $recovery '3'
            [LapisIde]::SetText($recovery, '30')
            $blank = Get-Field $dlg '\|Edit\|$'
            Assert-Invalid $blank 'Z:\missing\tool.exe'
            [LapisIde]::SetText($blank, '')
            Write-Host '[PASS] refused invalid recovery and tool settings without saving'
            Invoke-Button (Get-Field $dlg '\|Button\|Use clangd')
            Invoke-Button (Get-Field $dlg '\|Button\|Build the files')
            # Compiler page edits, top to bottom; Editor page: bracket matching.
            # Tab sheets have no window text: the Compiler page is the only one with exactly two edits.
            $groups = @([LapisIde]::Children($dlg) | Where-Object { $_ -match '\|Edit\|' } |
                ForEach-Object { [IntPtr][long]($_ -split '\|')[0] } |
                Group-Object { [LclLayout]::GetParent($_) } | Where-Object Count -eq 2)
            if ($groups.Count -ne 1) { throw "Expected one page with two edits, found $($groups.Count)" }
            $edits = @($groups[0].Group | Sort-Object { [LclLayout]::Top($_) })
            if ($edits.Count -ne 2) { throw "Expected two compiler command fields. $([LapisIde]::Children($dlg))" }
            [LapisIde]::SetText($edits[0], '-DFROM_OPTIONS=3')
            [LapisIde]::SetText($edits[1], '-static')
            Invoke-Button (Get-Field $dlg '\|Button\|Insert matching brackets')
            Invoke-Button (Get-Field $dlg '\|Button\|OK$')
            Invoke-IdeMenu $main '^Format > Format on Save'
            Invoke-IdeMenu $main '^View > Lapis\+\+ Dark'
            Start-Sleep -Milliseconds 700
            $settings = Get-Content -LiteralPath $ini
            foreach ($entry in 'keep=1','RecoveryInterval=30','UseClangd=0','UseCMake=0','FormatOnSave=1','Dark=1','AddToCompiler=-DFROM_OPTIONS=3','AddToLinker=-static','InsertMatchingBracket=1') {
                if ($settings -notcontains $entry) { throw "Missing $entry. $settings" }
            }
            if ($usePackages -and $settings -notcontains ('VcpkgPath="' + $vcpkg + '"')) { throw 'vcpkg folder was lost' }
            Write-Host '[PASS] preference changes saved to the selected folder, including compiler commands'
            Invoke-IdeMenu $main '^Tools > Compiler Options' | Out-Host
            $sets = Wait-Window '\|Compiler Options$'
            $before = (Get-FileHash $ini).Hash
            $gcc = Get-Field $sets '\|Edit\|(gcc|clang)\.exe$'
            $compiler = [LapisIde]::Text($gcc)
            [LapisIde]::SetText($gcc, 'missing-compiler.exe')
            Invoke-Button (Get-Field $sets '\|Button\|OK$')
            $errorBox = Wait-Window '\|Error$'
            Invoke-Button (Get-Field $errorBox '\|Button\|')
            if ((Get-FileHash $ini).Hash -ne $before) { throw 'A missing compiler was saved' }
            [LapisIde]::SetText($gcc, $compiler)
            $memos = Get-Memos $sets
            if ($memos.Count -ne 4) { throw "Expected four folder lists. $([LapisIde]::Children($sets))" }
            [LapisIde]::SetText($memos[3], $incs)
            Invoke-Button (Get-Field $sets '\|Button\|OK$')
            Start-Sleep -Milliseconds 500
            $settings = Get-Content -LiteralPath $ini
            if (!($settings -match '^\[CompilerSet (winlibs-gcc|llvm-mingw)\]$') -or $settings -notcontains "Cpp=$incs") {
                throw "Compiler set folders not saved. $settings"
            }
            $program = [IO.Path]::ChangeExtension($src, '.exe')
            Invoke-IdeMenu $main '^Execute > Compile$' | Out-Host
            $deadline = (Get-Date).AddSeconds(60)
            while (!(Test-Path $program) -and (Get-Date) -lt $deadline) { Start-Sleep -Milliseconds 300 }
            if (!(Test-Path $program)) { throw 'The compiler set include folder did not reach the compiler' }
            Start-Sleep -Milliseconds 2000 # the build finishes after linking; Exit waits for an idle build
            Write-Host '[PASS] compiler set: missing compiler refused, include folder saved and used'
            # Editor Options > Colors: the first token (Assembler) made bold, saved in Delphi's form.
            $dlg = Open-Options
            Invoke-Button (Get-Field $dlg '\|Button\|Bold$')
            Invoke-Button (Get-Field $dlg '\|Button\|OK$')
            Start-Sleep -Milliseconds 500
            $style = @(Get-Content -LiteralPath $ini | Where-Object { $_ -like 'Assembler=*' })
            if ($style.Count -ne 1 -or $style[0] -notmatch '^Assembler=\$[0-9A-F]{8}, clNone, 1, 0, 0$' -or
                (Get-Content -LiteralPath $ini) -notcontains '[Editor.TokenStyles]') { throw "Token style not saved. $style" }
            Write-Host "[PASS] token style saved: $($style[0])"
        } else {
            $recovery = Get-Field $dlg '\|Edit\|30$'
            Invoke-Button (Get-Field $dlg '\|Button\|Cancel$')
            Invoke-IdeMenu $main '^Tools > Compiler Options' | Out-Host
            $sets = Wait-Window '\|Compiler Options$'
            if ([LapisIde]::Text((Get-Memos $sets)[3]) -ne $incs) { throw 'Compiler set folders lost after restart' }
            Invoke-Button (Get-Field $sets '\|Button\|Defaults$')
            if ([LapisIde]::Text((Get-Memos $sets)[3]) -ne '') { throw 'Compiler set defaults kept the folder' }
            Invoke-Button (Get-Field $sets '\|Button\|Cancel$')
            if ((Get-FileHash $ini).Hash -ne $before) { throw 'Cancel changed compiler sets' }
            Write-Host '[PASS] compiler set folders restored after restart; defaults and cancel'
            $dlg = Open-Options
            $recovery = Get-Field $dlg '\|Edit\|30$'
            if (Get-CimInstance Win32_Process -Filter "Name='clangd.exe'" | Where-Object { $_.ParentProcessId -eq $p.Id }) {
                throw 'Disabled clangd launched after restart'
            }
            Invoke-Button (Get-Field $dlg '\|Button\|Defaults$')
            if ([LapisIde]::Text($recovery) -ne '15') { throw "Defaults left recovery at $([LapisIde]::Text($recovery)). $([LapisIde]::TopWindows($p.Id))" }
            Invoke-Button (Get-Field $dlg '\|Button\|Cancel$')
            if ((Get-FileHash $ini).Hash -ne $before) { throw 'Cancel changed settings' }
            Invoke-IdeMenu $main '^File > Save$'
            # The save (format, then an atomic replace) can still hold the file: retry reads until a deadline.
            $deadline = (Get-Date).AddSeconds(15); $saved = ''
            do {
                Start-Sleep -Milliseconds 300
                try { $saved = [IO.File]::ReadAllText($src) } catch [IO.IOException] { $saved = '' }
            } until ($saved -match 'int main\(\) \{ return 0; \}' -or (Get-Date) -gt $deadline)
            if ($saved -notmatch 'int main\(\) \{ return 0; \}') { throw "Format on save was lost: $saved" }
            $dlg = Open-Options
            if ([LapisIde]::SendMessage((Get-Field $dlg '\|Button\|Bold$'), 0xF0, [IntPtr]::Zero, [IntPtr]::Zero) -ne 1) {
                throw 'The token style was not restored after restart'
            }
            Invoke-Button (Get-Field $dlg '\|Button\|Defaults$')
            Invoke-Button (Get-Field $dlg '\|Button\|OK$')
            Start-Sleep -Milliseconds 1200
            $settings = Get-Content -LiteralPath $ini
            if (Get-Content -LiteralPath $ini | Where-Object { $_ -like 'Assembler=*' }) { throw 'Defaults kept a token style' }
            foreach ($entry in 'keep=1','RecoveryInterval=15','UseClangd=1','UseCMake=1','FormatOnSave=0','AddToCompiler=','AddToLinker=','InsertMatchingBracket=1') {
                if ($settings -notcontains $entry) { throw "Defaults missing $entry. $settings" }
            }
            if (!(Get-CimInstance Win32_Process -Filter "Name='clangd.exe'" | Where-Object { $_.ParentProcessId -eq $p.Id })) {
                throw 'Enabling clangd failed'
            }
            if ($settings -notcontains 'VcpkgPath=""') { throw 'Defaults did not clear vcpkg path' }
            Write-Host '[PASS] restart, cancel, format on save, defaults and live clangd restart'
        }
        Invoke-IdeMenu $main '^File > Exit$'
        if (!$p.WaitForExit(5000) -or $p.ExitCode) { throw 'IDE exit failed' }
    } finally {
        if (!$p.HasExited) { $p.Kill() }
    }
}
