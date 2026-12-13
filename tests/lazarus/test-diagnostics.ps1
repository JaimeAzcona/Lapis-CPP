# The compiler diagnostics cases in tests/ide/test-ide.ps1, driven via LCL.
param([string]$Exe)
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
Import-Module (Join-Path $root 'tests\ide\IdeDriver.psm1') -Force
if (!$Exe) { $Exe = Join-Path $root 'third_party\out\IDE\devcpp.exe' }
$Exe = (Resolve-Path -LiteralPath $Exe).Path
$base = Join-Path $root ('third_party\out\diagnostics-' + [guid]::NewGuid().ToString('N'))
[void][IO.Directory]::CreateDirectory($base)
foreach ($case in 'clang-bad-std','make-failure','cmake-compile-error','cmake-configure-error') {
    $dir = Join-Path $base $case
    $profile = 0
    if ($case -like 'cmake-*') {
        Copy-Item (Join-Path $root 'tests\cmake\project') -Destination $dir -Recurse
        $open = Join-Path $dir 'src\main.cpp'
        $cm = Join-Path $dir 'CMakeLists.txt'
        if ($case -eq 'cmake-compile-error') {
            [IO.File]::WriteAllText($open, [IO.File]::ReadAllText($open).Replace('geometry::area(r)','geometry::volume(r)'))
        } else {
            $line = [IO.File]::ReadAllLines($cm).Count + 1
            Add-Content $cm 'add_executable(broken src/missing.cpp)' -Encoding Ascii
        }
    } else {
        Copy-Item (Join-Path $root 'tests\toolchain\devproject') -Destination $dir -Recurse
        $open = Join-Path $dir 'LegacyProject.dev'
        $dev = [IO.File]::ReadAllText($open)
        if ($case -eq 'make-failure') {
            $dev = $dev.Replace('UseCustomMakefile=0','UseCustomMakefile=1').Replace('CustomMakefile=' + [char]13, 'CustomMakefile=test.mk' + [char]13)
            $dev = $dev -replace '(?m)^CustomMakefile=\r?$', 'CustomMakefile=test.mk'
            [IO.File]::WriteAllLines((Join-Path $dir 'test.mk'), @('all:', ([char]9 + 'cmd /c exit 3'), 'clean:', ([char]9 + 'cmd /c exit 0')))
        } else {
            $profile = 1
            $dev = $dev.Replace('CppCompiler=', 'CppCompiler=-std=c++99')
        }
        [IO.File]::WriteAllText($open, $dev)
    }
    $p = Start-Process $Exe -ArgumentList ('-c "' + $base + '" "' + $open + '"') -WorkingDirectory $dir -PassThru -WindowStyle Hidden
    try {
        $deadline = (Get-Date).AddSeconds(15)
        do {
            Start-Sleep -Milliseconds 150
            $win = [LapisIde]::TopWindows($p.Id) | Where-Object { $_ -match 'main.cpp - Lapis\+\+' } | Select-Object -First 1
        } until ($win -or $p.HasExited -or (Get-Date) -gt $deadline)
        if (!$win) { throw "No editor. $([LapisIde]::TopWindows($p.Id))" }
        $main = [IntPtr][long]($win -split '\|')[0]
        $combo = [LapisIde]::Children($main) | Where-Object { $_ -match '\|LCLComboBox\|' } | Select-Object -First 1
        [void][LapisIde]::SendMessage([IntPtr][long]($combo -split '\|')[0], 0x14e, [IntPtr]$profile, [IntPtr]::Zero)
        Invoke-IdeMenu $main '^Execute > Compile$'
        $deadline = (Get-Date).AddSeconds(60)
        do {
            Start-Sleep -Milliseconds 250
            $log = (Get-IdeControlTexts $main 'Edit') -join [Environment]::NewLine
        } until (($log -match 'Exit code ') -or $p.HasExited -or (Get-Date) -gt $deadline)
        $tabs = [LapisIde]::Children($main) | Where-Object { $_ -match '\|SysTabControl32\|' } |
            ForEach-Object { [IntPtr][long]($_ -split '\|')[0] } |
            Where-Object { [LapisIde]::TabCaptions($_) -contains 'Compile Log' } | Select-Object -First 1
        $messages = [LapisIde]::Children($tabs) | Where-Object { $_ -match '\|SysListView32\|' } | Select-Object -First 1
        if (!$messages) { throw 'Missing compiler output list' }
        $rows = @([LapisIde]::ListViewRows([IntPtr][long]($messages -split '\|')[0], 4))
        $errors = @($rows -match '\[Error\]').Count
        if (!$errors -or $log -notmatch 'Exit code [1-9]' -or
            !([LapisIde]::TabCaptions($tabs) -match "Compiler \($errors errors")) { throw "No error count for $case. $rows $log" }
        switch ($case) {
            clang-bad-std {
                if (!($rows -match "\[Error\] invalid value 'c\+\+99'") -or ($rows -match '\\note \|')) { throw "Incorrect clang diagnostic. $rows" }
            }
            make-failure {
                if ($errors -ne 1 -or !($rows -match 'build command failed \(exit code 2\)')) { throw "Make fallback error. $rows $log" }
            }
            cmake-compile-error {
                if (!($rows -match '^7 \|.*main\.cpp \| \[Error\].*volume') -or
                    ($rows -notmatch '\[(Error|Warning|Note|Info)\]|In file included|^\s*\|?\s*from ')) { throw "Incorrect compiler rows. $rows" }
            }
            cmake-configure-error {
                if (!($rows -match "^$line \|.*CMakeLists\.txt \| \[Error\] CMake: error in add_executable")) { throw "Incorrect configure rows. $rows" }
            }
        }
        Write-Host "[PASS] $case ($errors errors)"
        Invoke-IdeMenu $main '^File > Exit$'
        if (!$p.WaitForExit(5000) -or $p.ExitCode) { throw 'Unclean exit' }
    } finally {
        if (!$p.HasExited) { $p.Kill() }
    }
}
