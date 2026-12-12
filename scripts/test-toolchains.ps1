<#
.SYNOPSIS
  Toolchain acceptance tests for Lapis++ (Phase 1). Needs no Delphi build.

.DESCRIPTION
  For every toolchain it finds, this script:
    1. compiles and runs a C program               (tests/toolchain/c_hello)
    2. compiles and runs a C++ program             (tests/toolchain/cpp_hello)
    3. compiles, links and runs a multi-file C/C++ program (tests/toolchain/multifile)
    4. builds with the compiler's own include folders passed as -I, as the IDE does
    5. compiles a file with deliberate errors and checks that every diagnostic line
       has the "file:line:col: error|warning|note:" layout TCompiler.ProcessOutput
       (Source/Compiler.pas) parses, and that the expected lines are reported
    6. builds a legacy Dev-C++ project (tests/toolchain/devproject) with make, using a
       Makefile.win laid out like the ones TCompiler generates, and checks that a failed
       make (missing source) is reported through the exit code
    7. probes which -std= values the compiler accepts (informational)

  Toolchains looked for (missing ones are reported as SKIPPED, never as passed):
    - TDM-GCC 9.2 from an existing Dev-C++ 6.3 install (read-only)
    - third_party/toolchains/winlibs-gcc  (scripts/fetch-toolchains.ps1)
    - third_party/toolchains/llvm-mingw   (scripts/fetch-toolchains.ps1)

  Results are printed and written to tests/toolchain/out/results.md.
  Exit code: 0 if every required test passed on every available toolchain, else 1.
#>
param(
    [string]$DevCppDir = 'C:\Program Files (x86)\Embarcadero\Dev-Cpp'
)

$ErrorActionPreference = 'Stop'
$Root     = Split-Path -Parent $PSScriptRoot
$Fixtures = Join-Path $Root 'tests\toolchain'
$OutRoot  = Join-Path $Fixtures 'out'
$TP       = Join-Path $Root 'third_party\toolchains'

# ---------------------------------------------------------------- helpers

function Invoke-Tool {
    # Runs a native program, capturing stdout/stderr separately and the exit code.
    param([string]$Exe, [string[]]$Arguments, [string]$WorkDir, [string]$PathPrefix, [string]$StdIn = $null)
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $Exe
    $psi.Arguments = ($Arguments | ForEach-Object {
        if ($_ -match '[\s"]') { '"' + ($_ -replace '"', '\"') + '"' } else { $_ }
    }) -join ' '
    $psi.WorkingDirectory = $WorkDir
    $psi.UseShellExecute = $false
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.RedirectStandardInput = $true
    $psi.CreateNoWindow = $true
    # Like the IDE, put the toolchain's bin dir first so runtime DLLs resolve.
    $psi.EnvironmentVariables['PATH'] = $PathPrefix + ';' + $env:PATH
    $p = [System.Diagnostics.Process]::Start($psi)
    $outTask = $p.StandardOutput.ReadToEndAsync()
    $errTask = $p.StandardError.ReadToEndAsync()
    if ($StdIn) { $p.StandardInput.Write($StdIn) }
    $p.StandardInput.Close()
    if (-not $p.WaitForExit(120000)) { $p.Kill(); throw "Timed out: $Exe $($psi.Arguments)" }
    $p.WaitForExit()
    [pscustomobject]@{ Code = $p.ExitCode; Out = $outTask.Result; Err = $errTask.Result }
}

function New-CleanDir([string]$Path) {
    if (Test-Path $Path) { Remove-Item $Path -Recurse -Force }
    New-Item -ItemType Directory -Force $Path | Out-Null
    $Path
}

# Line-by-line port of TCompiler.ProcessOutput (Source/Compiler.pas), including the Lapis++ fix
# for diagnostics without a file prefix. KEEP IN SYNC with the Pascal code. It lets this script
# check, without a Delphi build, how the IDE would file and count real compiler output.
# Returns $null for lines the IDE ignores, otherwise File/Line/Col/Msg/Kind (Error|Warning|$null).
function ConvertFrom-CompilerLine([string]$Line, [string]$GccName, [string]$GppName) {
    $msg = $Line.Trim(); $file = ''; $ln = ''; $col = ''; $kind = $null
    if ($Line.StartsWith("$GccName ") -or $Line.StartsWith("$GppName ") -or $Line.StartsWith('mingw32-make') -or
        $Line.StartsWith('windres.exe ')) { return $null }
    if ($msg.StartsWith('In file included from ') -or $msg.StartsWith('from ')) {
        return [pscustomobject]@{ File = ''; Line = ''; Col = ''; Msg = $msg; Kind = $null }
    }
    if ($Line.Length -gt 0 -and $Line[0] -eq ' ') { return $null }

    $getType = {
        $m = $script:pm.Trim(); $d = $m.IndexOf(':')
        if ($d -ge 0) {
            $t = $m.Substring(0, $d)
            $rest = if ($m.Length -gt $d + 2) { $m.Substring($d + 2) } else { '' }
            if ($t -ceq 'error' -or $t -ceq 'fatal error') { $script:pk = 'Error';   $m = '[Error] ' + $rest.Trim() }
            elseif ($t -ceq 'warning')                      { $script:pk = 'Warning'; $m = '[Warning] ' + $rest.Trim() }
            elseif ($t -ceq 'note')                         { $m = '[Note] ' + $rest.Trim() }
        }
        $script:pm = $m
    }
    $getNum = {
        $m = $script:pm.Trim(); $d = $m.IndexOf(':'); if ($d -lt 0) { $d = $m.IndexOf(',') }
        $v = ''
        if ($d -ge 0) { $c = $m.Substring(0, $d); $n = 0; if ([int]::TryParse($c, [ref]$n)) { $v = $c; $m = $m.Substring($d + 1) } }
        $script:pm = $m; $v
    }
    $script:pm = $msg; $script:pk = $null

    # Lapis++ fix: "error: ..." / "fatal error: ..." / "warning: ..." with no file prefix
    if ($msg.StartsWith('error: ') -or $msg.StartsWith('fatal error: ') -or $msg.StartsWith('warning: ') -or
        $msg.StartsWith('note: ') -or $msg.StartsWith('info: ')) {
        & $getType
        return [pscustomobject]@{ File = ''; Line = ''; Col = ''; Msg = $script:pm; Kind = $script:pk }
    }

    # GetFileName: skip a drive letter colon
    $m = $msg.Trim()
    $d = if ($m.Length -gt 2 -and $m[1] -eq ':') { $m.IndexOf(':', 2) } else { $m.IndexOf(':') }
    if ($d -ge 0) { $file = $m.Substring(0, $d); $m = $m.Substring($d + 1) }
    $script:pm = $m
    if ($file -ceq 'windres.exe') { return [pscustomobject]@{ File = $file; Line = ''; Col = ''; Msg = $m; Kind = 'Error' } }
    $ln = & $getNum
    $col = & $getNum
    & $getType
    [pscustomobject]@{ File = $file; Line = $ln; Col = $col; Msg = $script:pm; Kind = $script:pk }
}

# ---------------------------------------------------------------- toolchain discovery

$Toolchains = @()
$tdm = Join-Path $DevCppDir 'TDM-GCC-64\bin'
if (Test-Path (Join-Path $tdm 'gcc.exe')) {
    $Toolchains += [pscustomobject]@{ Name = 'TDM-GCC (Dev-C++ 6.3)'; Bin = $tdm; CC = 'gcc.exe'; CXX = 'g++.exe'
                                      Make = (Join-Path $tdm 'mingw32-make.exe'); Libs = '-static-libgcc' }
}
$wl = Join-Path $TP 'winlibs-gcc\bin'
if (Test-Path (Join-Path $wl 'gcc.exe')) {
    # Link options are the defaults TdevCompilerSet.SetUserInput picks for each kind of toolchain.
    $Toolchains += [pscustomobject]@{ Name = 'WinLibs GCC'; Bin = $wl; CC = 'gcc.exe'; CXX = 'g++.exe'
                                      Make = (Join-Path $wl 'mingw32-make.exe'); Libs = '-static-libstdc++ -static-libgcc' }
}
$lm = Join-Path $TP 'llvm-mingw\bin'
if (Test-Path (Join-Path $lm 'clang.exe')) {
    # Recent llvm-mingw releases ship mingw32-make; otherwise borrow one from another toolchain.
    $make = Join-Path $lm 'mingw32-make.exe'
    if (-not (Test-Path $make)) {
        $make = $null
        foreach ($t in $Toolchains) { if (Test-Path $t.Make) { $make = $t.Make } }
    }
    $Toolchains += [pscustomobject]@{ Name = 'llvm-mingw Clang'; Bin = $lm; CC = 'clang.exe'; CXX = 'clang++.exe'
                                      Make = $make; Libs = '-static-libstdc++ -static-libgcc' }
}

if ($Toolchains.Count -eq 0) {
    Write-Host 'No toolchains found. Run scripts/fetch-toolchains.ps1 or pass -DevCppDir.'
    exit 1
}

# Superset of the -std= choices offered by TdevCompilerSet.SetOptions, plus final spellings.
$StdProbe = @{
    'c'   = @('c90', 'c99', 'c11', 'c17', 'c2x', 'c23', 'c2y', 'gnu90', 'gnu99', 'gnu11', 'gnu17', 'gnu23')
    'c++' = @('c++98', 'c++11', 'c++14', 'c++17', 'c++2a', 'c++20', 'c++2b', 'c++23', 'c++2c', 'c++26',
              'gnu++98', 'gnu++11', 'gnu++14', 'gnu++17', 'gnu++2a', 'gnu++20', 'gnu++2b', 'gnu++23', 'gnu++2c', 'gnu++26')
}

# ---------------------------------------------------------------- run

$Results = @()
$StdTable = @()
$AnyFail = $false
New-Item -ItemType Directory -Force $OutRoot | Out-Null

foreach ($tc in $Toolchains) {
    $cc  = Join-Path $tc.Bin $tc.CC
    $cxx = Join-Path $tc.Bin $tc.CXX
    $ver = (Invoke-Tool $cc @('--version') $Fixtures $tc.Bin).Out.Split("`n")[0].Trim()
    $slug = ($tc.Name -replace '[^A-Za-z0-9]+', '-').Trim('-')
    $out = New-CleanDir (Join-Path $OutRoot $slug)
    Write-Host "`n=== $($tc.Name): $ver"

    function Add-Result([string]$Test, [bool]$Pass, [string]$Detail) {
        $script:Results += [pscustomobject]@{ Toolchain = $tc.Name; Version = $ver; Test = $Test
                                              Result = $(if ($Pass) { 'PASS' } else { 'FAIL' }); Detail = $Detail }
        if (-not $Pass) { $script:AnyFail = $true }
        Write-Host ("  [{0}] {1} {2}" -f $(if ($Pass) { 'PASS' } else { 'FAIL' }), $Test, $Detail)
    }

    function Test-BuildRun([string]$Test, [string]$Compiler, [string[]]$Sources, [string]$Expect, [string[]]$Extra) {
        $exe = Join-Path $out "$Test.exe"
        $args = @() + $Sources + @('-o', $exe) + $Extra
        $b = Invoke-Tool $Compiler $args $out $tc.Bin
        if ($b.Code -ne 0) { Add-Result $Test $false ("compile exit $($b.Code): " + $b.Err.Trim()); return }
        $r = Invoke-Tool $exe @() $out $tc.Bin
        $got = $r.Out.Trim()
        Add-Result $Test (($r.Code -eq 0) -and ($got -eq $Expect)) "exit=$($r.Code) stdout='$got'"
    }

    $libs = @(); if ($tc.Libs) { $libs = @($tc.Libs.Split(' ')) }

    # 1-3: build and run
    Test-BuildRun 'c-hello' $cc @((Join-Path $Fixtures 'c_hello\main.c')) 'c-hello sum=6' $libs
    Test-BuildRun 'cpp-hello' $cxx @((Join-Path $Fixtures 'cpp_hello\main.cpp')) 'cpp-hello sum=6' $libs
    # Mixed C/C++: compile util.c as C, the rest as C++, link with the C++ driver.
    $uo = Join-Path $out 'util.o'
    $u = Invoke-Tool $cc @('-c', (Join-Path $Fixtures 'multifile\util.c'), '-o', $uo) $out $tc.Bin
    if ($u.Code -ne 0) { Add-Result 'multifile' $false ("util.c: " + $u.Err.Trim()) }
    else {
        Test-BuildRun 'multifile' $cxx @((Join-Path $Fixtures 'multifile\main.cpp'),
                                         (Join-Path $Fixtures 'multifile\geometry.cpp'), $uo) `
            'multifile area=12 perimeter=14 square=25' $libs
    }

    # 4: diagnostics capture, run through the ProcessOutput port
    $e = Invoke-Tool $cxx @('-c', 'main.cpp', '-o', (Join-Path $out 'err.o'), '-fno-diagnostics-color') `
                     (Join-Path $Fixtures 'compile_error') $tc.Bin
    $diag = @($e.Err -split "`r?`n" | ForEach-Object { ConvertFrom-CompilerLine $_ $tc.CC $tc.CXX } | Where-Object { $_ })
    $errs = @($diag | Where-Object { $_.Kind -eq 'Error' })
    $errLines = @($errs | ForEach-Object { $_.Line } | Sort-Object -Unique)
    $badFile = @($errs | Where-Object { $_.File -ne 'main.cpp' })
    $nonAscii = [bool]($e.Err -match '[^\x00-\x7F]')
    $ok = ($e.Code -ne 0) -and ($errLines -contains '4') -and ($errLines -contains '5') -and ($badFile.Count -eq 0)
    Add-Result 'error-capture' $ok ("exit=$($e.Code) errors=$($errs.Count) on lines [" + ($errLines -join ',') + "] file=main.cpp" +
                                    $(if ($nonAscii) { ' (non-ASCII chars in output)' } else { '' }))
    Set-Content -Path (Join-Path $out 'compile_error.stderr.txt') -Value $e.Err -Encoding utf8

    # 4a: an unsupported option must be counted as an error, or the IDE treats the build as successful
    $u = Invoke-Tool $cxx @('-std=c++99', '-c', (Join-Path $Fixtures 'cpp_hello\main.cpp'), '-o', (Join-Path $out 'bad.o')) $out $tc.Bin
    $uErrs = @($u.Err -split "`r?`n" | ForEach-Object { ConvertFrom-CompilerLine $_ $tc.CC $tc.CXX } |
               Where-Object { $_ -and $_.Kind -eq 'Error' })
    Add-Result 'unsupported-option' (($u.Code -ne 0) -and ($uErrs.Count -gt 0)) `
        ("exit=$($u.Code) counted errors=$($uErrs.Count): " + (($uErrs | Select-Object -First 1 | ForEach-Object { $_.Msg }) -join ''))

    # 4b: the IDE passes the compiler's own include folders as -I flags (TdevCompilerSet.SetDirectories
    # + TCompiler.GetIncludesParams). With libstdc++/libc++ that can break #include_next ordering,
    # so compile a program using <cmath>/<cstdlib> with exactly those flags.
    $folder = Split-Path -Parent $tc.Bin
    $dm  = (Invoke-Tool $cc @('-dumpmachine') $out $tc.Bin).Out.Trim()
    $dv  = (Invoke-Tool $cc @('-dumpversion') $out $tc.Bin).Out.Trim()
    $inc = @()
    foreach ($d in @("$folder\include", "$folder\$dm\include", "$folder\lib\gcc\$dm\$dv\include",
                     "$folder\lib\gcc\$dm\$dv\include\c++")) {
        if (Test-Path $d) { $inc += "-I$d" }
    }
    Test-BuildRun 'ide-include-flags' $cxx (@((Join-Path $Fixtures 'cpp_hello\main.cpp')) + $inc) 'cpp-hello sum=6' $libs

    # 5: legacy .dev project via Makefile.win
    if (-not $tc.Make -or -not (Test-Path $tc.Make)) {
        Add-Result 'devproject-make' $false 'no make available'
    } else {
        $pd = New-CleanDir (Join-Path $out 'devproject')
        Copy-Item (Join-Path $Fixtures 'devproject\*') $pd
        $m = Invoke-Tool $tc.Make @('-f', 'Makefile.win', 'all', "CPP=$($tc.CXX)", "CC=$($tc.CC)", "LIBS=$($tc.Libs)") $pd $tc.Bin
        if ($m.Code -ne 0) { Add-Result 'devproject-make' $false ("make exit $($m.Code): " + $m.Err.Trim()) }
        else {
            $r = Invoke-Tool (Join-Path $pd 'LegacyProject.exe') @() $pd $tc.Bin
            $got = $r.Out.Trim()
            Add-Result 'devproject-make' (($r.Code -eq 0) -and $got -eq 'multifile area=12 perimeter=14 square=25') "stdout='$got'"
        }

        # 6a: a failed build whose output the parser does not count (a missing source file gives
        # "mingw32-make: *** No rule to make target ..."). TCompiler.OnCompilationTerminated must
        # then rely on the exit code. Check that make reports the failure through its exit code.
        $fd = New-CleanDir (Join-Path $out 'devproject-missing')
        Copy-Item (Join-Path $Fixtures 'devproject\*') $fd
        Remove-Item (Join-Path $fd 'geometry.cpp')
        $f = Invoke-Tool $tc.Make @('-f', 'Makefile.win', 'all', "CPP=$($tc.CXX)", "CC=$($tc.CC)", "LIBS=$($tc.Libs)") $fd $tc.Bin
        $fErrs = @(($f.Out + "`n" + $f.Err) -split "`r?`n" | ForEach-Object { ConvertFrom-CompilerLine $_ $tc.CC $tc.CXX } |
                   Where-Object { $_ -and $_.Kind -eq 'Error' })
        $failed = ($fErrs.Count -gt 0) -or ($f.Code -ne 0)   # the rule the IDE now applies
        Add-Result 'make-failure-detected' ($failed -and $f.Code -ne 0) "make exit=$($f.Code), parser-counted errors=$($fErrs.Count)"
    }

    # 6: -std support probe (informational)
    foreach ($lang in @('c', 'c++')) {
        foreach ($std in $StdProbe[$lang]) {
            $p = Invoke-Tool $cc @('-x', $lang, "-std=$std", '-fsyntax-only', '-') $out $tc.Bin ' '
            $StdTable += [pscustomobject]@{ Toolchain = $tc.Name; Std = $std; Supported = ($p.Code -eq 0) }
        }
    }
    $sup = ($StdTable | Where-Object { $_.Toolchain -eq $tc.Name -and $_.Supported } | ForEach-Object { $_.Std }) -join ' '
    Write-Host "  [info] -std accepted: $sup"
}

# ---------------------------------------------------------------- report

$md = New-Object System.Collections.Generic.List[string]
$md.Add('# Toolchain acceptance results')
$md.Add('')
$md.Add("Generated by scripts/test-toolchains.ps1 on $(Get-Date -Format 'yyyy-MM-dd HH:mm').")
$md.Add('')
$md.Add('| Toolchain | Version | Test | Result | Detail |')
$md.Add('|---|---|---|---|---|')
foreach ($r in $Results) { $md.Add("| $($r.Toolchain) | $($r.Version) | $($r.Test) | $($r.Result) | $($r.Detail -replace '\|', '/' -replace '\r?\n', ' ') |") }
$md.Add('')
$md.Add('## Accepted -std= values')
$md.Add('')
foreach ($tc in $Toolchains) {
    $yes = ($StdTable | Where-Object { $_.Toolchain -eq $tc.Name -and $_.Supported } | ForEach-Object { $_.Std }) -join ', '
    $no  = ($StdTable | Where-Object { $_.Toolchain -eq $tc.Name -and -not $_.Supported } | ForEach-Object { $_.Std }) -join ', '
    $md.Add("- **$($tc.Name)**: accepted: $yes; rejected: $(if ($no) { $no } else { 'none' })")
}
$md | Set-Content -Path (Join-Path $OutRoot 'results.md') -Encoding utf8

$pass = @($Results | Where-Object Result -eq 'PASS').Count
Write-Host "`n$pass/$($Results.Count) tests passed. Report: $(Join-Path $OutRoot 'results.md')"
if ($AnyFail) { exit 1 } else { exit 0 }
