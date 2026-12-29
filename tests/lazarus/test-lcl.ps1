# Run the native LCL build against a fresh fixture copy.
param([string]$Exe, [ValidateSet('CMake','Dev','Packages','CMakePackages','NewProject')][string]$Fixture = 'CMake', [switch]$WithCompilerOptions)
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
if (!$Exe) { $Exe = Join-Path $root 'third_party\out\IDE\devcpp.exe' }
$Exe = (Resolve-Path -LiteralPath $Exe).Path
$bytes = [IO.File]::ReadAllBytes($Exe)
$pe = [BitConverter]::ToInt32($bytes, 60)
if ([BitConverter]::ToUInt32($bytes, $pe) -ne 0x4550 -or
    [BitConverter]::ToUInt16($bytes, $pe + 4) -ne 0x8664 -or
    [BitConverter]::ToUInt16($bytes, $pe + 24) -ne 0x20b) { throw 'Expected AMD64 PE32+' }
Import-Module (Join-Path $root 'tests\ide\IdeDriver.psm1') -Force
$out = Join-Path $root ('third_party\out\ui-' + [guid]::NewGuid().ToString('N'))
$useCMake = $Fixture -in 'CMake','CMakePackages'
$useVcpkg = $Fixture -in 'Packages','CMakePackages'
switch ($Fixture) {
    CMake    { $folder = 'tests\cmake\project'; $open = 'src\main.cpp'; $expected = '3x4 area=12 checksum=102740997' }
    Dev      { $folder = 'tests\toolchain\devproject'; $open = 'LegacyProject.dev'; $expected = 'multifile area=12 perimeter=14 square=25' }
    # File > New Project with the console template. Its program prints nothing and returns 0.
    NewProject { $folder = $null; $open = 'Lapis New.dev'; $expected = 'Exit code 0' }
    Packages {
        $folder = 'tests\vcpkg\devproject'
        $open = 'Packages.dev'
        $expected = 'lapis: 19 \+ 23 = 42'
    }
    CMakePackages {
        $folder = 'tests\vcpkg\project'
        $open = 'src\main.cpp'
        $expected = '19 \+ 23 =   42'
    }
}
if ($useVcpkg) {
    $env:VCPKG_DEFAULT_BINARY_CACHE = Join-Path $root 'third_party\vcpkg-binary-cache'
    [void][IO.Directory]::CreateDirectory($env:VCPKG_DEFAULT_BINARY_CACHE)
    $env:VCPKG_DISABLE_METRICS = '1'
}
if ($folder) { Copy-Item -LiteralPath (Join-Path $root $folder) -Destination $out -Recurse }
else { [void][IO.Directory]::CreateDirectory($out) }
$src = Join-Path $out 'main.cpp'
$open = Join-Path $out $open
if ($useCMake) { $src = $open }
if ($WithCompilerOptions) {
    if ($Fixture -ne 'Dev') { throw 'Compiler settings fixture requires -Fixture Dev' }
    $options = '0;0;0;0;0;0;2;2;18;0;1;1;0;0;0;0;0;0;1;0;0;0;0;0;0;1'
    $data = [IO.File]::ReadAllText($open) -replace 'CompilerSettings=0+', ('CompilerSettings=' + $options)
    $data = $data.Replace('CppCompiler=', 'CppCompiler=-DCPP_BEFORE=1')
    [IO.File]::WriteAllText($open,$data)
}
if ($Fixture -ne 'NewProject') { $before = (Get-FileHash $src).Hash }
$originalPath = $env:Path
$env:Path = "$env:SystemRoot\System32;$env:SystemRoot;$env:SystemRoot\System32\Wbem;$env:SystemRoot\System32\WindowsPowerShell\v1.0"
$env:VCPKG_ROOT = $null
# This test inspects the program's output in the log. test-console covers interactive runs.
[void][IO.Directory]::CreateDirectory("$out\config")
$options = @('[Options]', 'CaptureOutput=1')
if ($Fixture -eq 'CMakePackages') {
    $vcpkg = Join-Path $root 'third_party\vcpkg'
    $options += 'VcpkgPath="' + $vcpkg + '"'
}
[IO.File]::WriteAllLines("$out\config\devcpp.ini", $options)
$env:LAPIS_LSP_LOG = Join-Path $out 'clangd.log'
$arguments = '-c "' + $out + '\config"'
if ($Fixture -ne 'NewProject') { $arguments += ' "' + $open + '"' }
$p = Start-Process -FilePath $Exe -ArgumentList $arguments -WorkingDirectory $out -WindowStyle Hidden -PassThru
$env:Path = $originalPath
try {
    $deadline = (Get-Date).AddSeconds(30)
    do {
        Start-Sleep -Milliseconds 200
        $title = if ($Fixture -eq 'NewProject') { '\|Window\|Lapis\+\+ 0\.1\.0$' } else { '\|Window\|.*main.cpp - Lapis\+\+ 0\.1\.0$' }
        # LCL's hidden application window has the same title as an empty main form: take the one with the compiler list.
        $window = [LapisIde]::TopWindows($p.Id) | Where-Object { $_ -match $title } |
            Where-Object { [LapisIde]::Children([IntPtr][long]($_ -split '\|')[0]) -match '\|LCLComboBox\|' } | Select-Object -First 1
    } until ($window -or $p.HasExited -or (Get-Date) -gt $deadline)
    if (!$window) { throw "No editor window. $([LapisIde]::TopWindows($p.Id))" }
    $main = [IntPtr][long]($window -split '\|')[0]
    $combo = [LapisIde]::Children($main) | Where-Object { $_ -match '\|LCLComboBox\|' } | Select-Object -First 1
    $combo = [IntPtr][long]($combo -split '\|')[0]
    # Without a file to open the title appears before FormCreate finishes probing compilers; wait for both.
    $deadline = (Get-Date).AddSeconds(20)
    while ([LapisIde]::SendMessage($combo,0x146,[IntPtr]::Zero,[IntPtr]::Zero).ToInt32() -ne 2) {
        if ((Get-Date) -gt $deadline) { throw 'Missing compiler profiles' }
        Start-Sleep -Milliseconds 200
    }
    if ($Fixture -eq 'NewProject') {
        & (Join-Path $PSScriptRoot 'test-newproject.ps1') -Main $main -Process $p -Dir $out
        $before = (Get-FileHash $src).Hash
    }
    if ($WithCompilerOptions) {
        $projectHash = (Get-FileHash $open).Hash
        foreach ($button in 'Cancel','OK') {
            Invoke-IdeMenu $main '^Project > Project Options'
            $deadline = (Get-Date).AddSeconds(8)
            do {
                Start-Sleep -Milliseconds 150
                $win = [LapisIde]::TopWindows($p.Id) | Where-Object { $_ -match '\|Project Options$' } | Select-Object -First 1
            } until ($win -or (Get-Date) -gt $deadline)
            if (!$win) { throw "No Project Options window. $([LapisIde]::TopWindows($p.Id))" }
            $fields = [LapisIde]::Children([IntPtr][long]($win -split '\|')[0])
            $editor = $fields | Where-Object { $_ -match '\|Edit\|-DCPP_BEFORE=1$' } | Select-Object -First 1
            $accept = $fields | Where-Object { $_ -match "\|Button\|$button$" } | Select-Object -First 1
            $options = $fields | Where-Object { $_ -match '\|LCLListBox\|' } | Select-Object -First 1
            if (!$editor -or !$accept -or !$options) { throw "Missing project fields. $fields" }
            if ([LapisIde]::SendMessage([IntPtr][long]($options -split '\|')[0], 0x18b, [IntPtr]::Zero, [IntPtr]::Zero).ToInt32() -ne 26) {
                throw 'Expected all 26 compiler options'
            }
            [LapisIde]::SetText([IntPtr][long]($editor -split '\|')[0], '-DCPP_AFTER=2')
            [void][LapisIde]::PostMessage([IntPtr][long]($accept -split '\|')[0], 0xf5, [IntPtr]::Zero, [IntPtr]::Zero)
            Start-Sleep -Milliseconds 550
            if (($button -eq 'Cancel') -ne ((Get-FileHash $open).Hash -eq $projectHash)) { throw "Unexpected project change with $button" }
        }
        Write-Host '[PASS] all compiler settings, cancel and save'
    }
    foreach ($index in 0,1) {
        [void][LapisIde]::SendMessage($combo,0x14e,[IntPtr]$index,[IntPtr]::Zero)
        Invoke-IdeMenu $main '^Execute > Compile +Run$'
        $deadline = (Get-Date).AddSeconds($(if ($useVcpkg) { 900 } else { 90 }))
        $compiler = @('MinGW-GCC','Clang')[$index]
        if (!$useCMake) { $compiler = @('winlibs-gcc','llvm-mingw')[$index] }
        do {
            Start-Sleep -Milliseconds 250
            $log = (Get-IdeControlTexts $main 'Edit') -join [Environment]::NewLine
        } until (($log -match $compiler -and $log -match 'Exit code|Failed') -or $p.HasExited -or (Get-Date) -gt $deadline)
        if ($log -notmatch $compiler -or $log -notmatch $expected -or $log -notmatch 'Exit code 0') {
            throw "Failed $compiler build or run. $log"
        }
        if (!$useCMake) {
            $db = Join-Path $out 'compile_commands.json'
            $entries = Get-Content -LiteralPath $db -Raw -Encoding UTF8 | ConvertFrom-Json
            $count = if ($Fixture -eq 'Dev') { 3 } else { 1 }
            if (@($entries).Count -ne $count) { throw 'Wrong unit count' }
            foreach ($entry in $entries) {
                $driver = $entry.arguments[0]
                if (!(Test-Path -LiteralPath $driver) -or $driver -notmatch $compiler) { throw "Bad driver $driver" }
                if (($entry.file -match '\.cpp$') -ne ($driver -match '\+\+\.exe$')) { throw "Wrong language for $($entry.file)" }
                if ($WithCompilerOptions) {
                    if (($entry.file -match '\.cpp$') -ne ($entry.arguments -ccontains '-DCPP_AFTER=2')) {
                        throw "Edited settings did not reach the selected driver"
                    }
                    foreach ($flag in '-O2','-m64','-Wall','-Wextra','-g3','-pipe') {
                        if ($entry.arguments -cnotcontains $flag) { throw "Missing $flag in $($entry.arguments)" }
                    }
                    if (($entry.file -match '\.cpp$') -ne ($entry.arguments -ccontains '-std=c++17')) {
                        throw "Dialect selected for the wrong unit. $($entry.arguments)"
                    }
                }
                if (!(Test-Path -LiteralPath $entry.output)) { throw "Missing object $($entry.output)" }
            }
        }
        if ($Fixture -eq 'CMakePackages') {
            $build = Get-ChildItem "$out\build" -Directory | Where-Object { $_.Name -match $compiler } | Select-Object -ExpandProperty FullName
            if (!$build -or !(Test-Path "$build\vcpkg_installed\x64-mingw-static\include\fmt\format.h") -or
                !(Test-Path "$build\compile_commands.json") -or !(Test-Path "$build\greet.exe") -or
                !(Select-String -LiteralPath "$build\CMakeCache.txt" -Pattern '^CMAKE_TOOLCHAIN_FILE:.*vcpkg\.cmake$') -or
                !(Select-String -LiteralPath "$build\CMakeCache.txt" -Pattern '^VCPKG_TARGET_TRIPLET:.*=x64-mingw-static$')) {
                throw "Missing CMake vcpkg artifacts in $build. $log"
            }
        }
        if ($Fixture -eq 'Packages') {
            if ($log -notmatch 'openssl major = 3' -or
                $log -notmatch 'sha256\(abc\) = ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad' -or
                @(Get-ChildItem "$out\vcpkg_installed\*\lapis-installed.txt").Count -ne ($index + 1)) { throw "Package test failed. $log" }
        }
        $deadline = (Get-Date).AddSeconds(40)
        do {
            Start-Sleep -Milliseconds 200
            $trace = @(Get-Content -LiteralPath $env:LAPIS_LSP_LOG -Encoding UTF8)
            $updates = @($trace | Where-Object { $_ -match 'publishDiagnostics' -and $_ -match '"version":1' -and $_ -match '"diagnostics":\[\]' })
            if ($Fixture -eq 'NewProject') {
                # The console template includes <iostream> without using it: clangd's include cleaner
                # reports exactly that, and nothing else.
                $updates = @($trace | Where-Object { $_ -match 'publishDiagnostics' -and $_ -match '"version":1' } |
                    Where-Object { ([regex]::Matches($_, '"message":')).Count -eq 1 -and
                        $_ -match '"code":"unused-includes"' -and $_ -match 'iostream' })
            }
        } until ($updates.Count -gt $index -or (Get-Date) -gt $deadline)
        if ($updates.Count -le $index) { throw "Missing clean clangd diagnostics after $compiler build" }
        Write-Host "[PASS] $compiler $Fixture compile and run with clean diagnostics"
        if ($Fixture -eq 'Packages' -and $index -eq 0) {
            & (Join-Path $PSScriptRoot 'test-packages-dialog.ps1') -Main $main -Process $p -Dir $out
        }
    }
    if ((Get-FileHash $src).Hash -ne $before) { throw 'Source changed on disk' }
    if ($Fixture -eq 'NewProject') {
        & (Join-Path $PSScriptRoot 'test-newproject.ps1') -Main $main -Process $p -Dir $out -Stage Search
        Invoke-IdeMenu $main '^Execute > Compile +Run$'
        Start-Sleep -Milliseconds 800  # the IDE clears the previous run's log when the build starts
        $deadline = (Get-Date).AddSeconds(90)
        do {
            Start-Sleep -Milliseconds 250
            $log = (Get-IdeControlTexts $main 'Edit') -join [Environment]::NewLine
        } until ($log -match 'Exit code|Failed' -or $p.HasExited -or (Get-Date) -gt $deadline)
        if ($log -notmatch 'Exit code 7' -or !(Select-String -SimpleMatch 'return 7;' $src)) {
            throw "Replaced source was not saved, built and run. $log"
        }
        Write-Host '[PASS] replaced source saved, rebuilt and returned 7'
        $built = Join-Path $out 'Lapis New.exe'
        $info = [Diagnostics.FileVersionInfo]::GetVersionInfo($built)
        # The template's [VersionInfo] is 1.0.0.0 with empty strings, as Delphi writes for new projects.
        if ($info.FileMajorPart -ne 1 -or $info.FileMinorPart -ne 0 -or $info.FileVersion -ne '' -or
            !(Test-Path -LiteralPath "$built.Manifest") -or !(Test-Path -LiteralPath (Join-Path $out 'Lapis_New_private.rc'))) {
            throw "Version info or manifest missing from $built ($($info.ProductName))"
        }
        Write-Host '[PASS] IDE build embeds the version info and manifest'
        $raw = Join-Path $out 'Raw Build Output.txt'
        # The formatted log is only written when there are messages; these builds are clean.
        if (!(Test-Path -LiteralPath $raw) -or
            ((Select-String -LiteralPath $raw -SimpleMatch 'Appending to log...').Count -lt 2)) {
            throw 'Compiler log autosave did not append each build'
        }
        Write-Host '[PASS] compiler log autosaved after each build'
        $before = (Get-FileHash $src).Hash
    }
    if ($Fixture -eq 'Dev') {
        $foreign = ConvertTo-Json -InputObject @(@{ directory=$out; file='foreign.cpp'; arguments=@('clang++','-c','foreign.cpp') })
        Invoke-IdeMenu $main '^Search > Find in Files'
        $deadline = (Get-Date).AddSeconds(8)
        do {
            Start-Sleep -Milliseconds 100
            $dialog = [LapisIde]::TopWindows($p.Id) | Where-Object { $_ -match '\|Find in Files$' } | Select-Object -First 1
        } until ($dialog -or (Get-Date) -gt $deadline)
        if (!$dialog) { throw 'Find in Files did not open' }
        $handle = [IntPtr][long]($dialog -split '\|')[0]
        $controls = [LapisIde]::Children($handle)
        $field = $controls | Where-Object { $_ -match '\|Edit\|$' } | Select-Object -First 1
        $find = $controls | Where-Object { $_ -match '\|Button\|Find All$' } | Select-Object -First 1
        if (!$field -or !$find) { throw "Find dialog missing required controls. $controls" }
        [LapisIde]::SetText([IntPtr][long]($field -split '\|')[0], 'geometry.h')
        [void][LapisIde]::PostMessage([IntPtr][long]($find -split '\|')[0], 0xf5, [IntPtr]::Zero, [IntPtr]::Zero)
        $bottom = [LapisIde]::Children($main) | Where-Object { $_ -match '\|SysTabControl32\|' } |
            ForEach-Object { [IntPtr][long]($_ -split '\|')[0] } |
            Where-Object { [LapisIde]::TabCaptions($_) -contains 'Compile Log' } | Select-Object -First 1
        if (!$bottom) { throw 'Missing output tabs' }
        $list = [LapisIde]::Children($bottom) | Where-Object { $_ -match '\|LCLListBox\|' } | Select-Object -First 1
        $deadline = (Get-Date).AddSeconds(10)
        do {
            Start-Sleep -Milliseconds 200
            $matchesFound = [LapisIde]::SendMessage([IntPtr][long]($list -split '\|')[0], 0x18b, [IntPtr]::Zero, [IntPtr]::Zero).ToInt32()
        } until ($matchesFound -eq 2 -or (Get-Date) -gt $deadline)
        if ($matchesFound -ne 2) { throw "Expected 2 header includes in Find results, found $matchesFound. $controls" }
        Write-Host '[PASS] background Find in Files returned both includes'
        [IO.File]::WriteAllText($db, $foreign)
        $foreignHash = (Get-FileHash $db).Hash
        Invoke-IdeMenu $main '^Execute > Compile +Run$'
        $deadline = (Get-Date).AddSeconds(45)
        do {
            Start-Sleep -Milliseconds 200
            $log = (Get-IdeControlTexts $main 'Edit') -join [Environment]::NewLine
        } until (($log -match 'Kept foreign' -and $log -match 'Exit code') -or $p.HasExited -or (Get-Date) -gt $deadline)
        if ($log -notmatch 'Kept foreign' -or $log -notmatch $expected -or $log -notmatch 'Exit code 0' -or
            (Get-FileHash $db).Hash -ne $foreignHash) { throw "Foreign database preservation failed. $log" }
        Write-Host '[PASS] foreign compilation database preserved'
    }
    [IO.File]::WriteAllText((Join-Path $out '.clang-format'), "BasedOnStyle: LLVM" + [Environment]::NewLine + "IndentWidth: 8")
    Invoke-IdeMenu $main '^Format > Format Current File'
    Start-Sleep -Milliseconds 500
    if ((Get-FileHash $src).Hash -ne $before) { throw 'Formatter wrote to disk before save' }
    Invoke-IdeMenu $main '^Edit > Undo'
    Invoke-IdeMenu $main '^Format > Format on Save'
    Invoke-IdeMenu $main '^File > Save$'
    $deadline = (Get-Date).AddSeconds(10)
    do { Start-Sleep -Milliseconds 200 } until ((Get-FileHash $src).Hash -ne $before -or (Get-Date) -gt $deadline)
    if ($Fixture -eq 'NewProject') {
        # LLVM style joins the template's short main onto one line; check its pointer style instead.
        if (!(Select-String -SimpleMatch 'int main(int argc, char **argv) { return 7; }' $src)) {
            throw 'Format on save did not apply the project style'
        }
    } elseif (!(Select-String '^        \S' $src)) { throw 'Format on save did not apply the project indentation' }
    Write-Host '[PASS] format on save'
    $servers = @(Get-CimInstance Win32_Process -Filter "Name='clangd.exe'" | Where-Object { $_.ParentProcessId -eq $p.Id })
    if ($servers.Count -ne 1) { throw 'Expected one clangd child' }
    Invoke-IdeMenu $main '^File > Exit$'
    if (!$p.WaitForExit(5000) -or $p.ExitCode) { throw 'Unclean IDE exit' }
    if (Get-Process -Id $servers[0].ProcessId -ErrorAction SilentlyContinue) { throw 'clangd outlived IDE' }
    Write-Host '[PASS] AMD64 PE32+, native menu, two compiler profiles and clean shutdown'
} finally {
    if (!$p.HasExited) { $p.Kill() }
}
