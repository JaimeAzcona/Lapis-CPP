#requires -Version 7.3
# Run independently of lazbuild and the shared SDK config. Core and EditorTests
# expect a private third_party/toolchains layout relative to the repository.
param(
    [Parameter(Mandatory)][string]$Dependencies,
    [Parameter(Mandatory)][string]$Exe,
    [string[]]$Cases = @('Core','EditorTests','debug','Dev','NewProject','CMake','theme','options','window'),
    [switch]$OfflineOnly
)
$ErrorActionPreference = 'Stop'
$root = Split-Path (Split-Path $PSScriptRoot)
$exe = (Resolve-Path -LiteralPath $Exe).Path
$sdk = (Resolve-Path -LiteralPath "$Dependencies\lazarus\sdk\{app}").Path
$fpc = "$sdk\fpc\3.2.2"
$bin = "$fpc\bin\x86_64-win64"
$logs = "$root\third_party\out\functional-$([guid]::NewGuid().ToString('N').Substring(0,8))"
[void][IO.Directory]::CreateDirectory($logs)
Write-Host "Results in $logs"
$runner = "$logs\HiddenDesktop.exe"
& "$env:windir\Microsoft.NET\Framework64\v4.0.30319\csc.exe" /nologo "/out:$runner" "$PSScriptRoot\HiddenDesktop.cs"
if ($LASTEXITCODE) { throw 'Launcher failed to compile' }
$oldPath = $env:Path
$oldModulePath = $env:PSModulePath
$oldTrace = $env:LAPIS_LSP_LOG
$failed = @()
Push-Location $root
try {
    foreach ($case in $Cases) {
        $env:Path = $oldPath
        $env:PSModulePath = $oldModulePath
        $env:LAPIS_LSP_LOG = "$logs\$case-lsp.log"
        if ($case -in 'Core','EditorTests') {
            $out = "$root\third_party\out\$case"
            [void][IO.Directory]::CreateDirectory("$out\units")
            $env:Path = "$bin;$oldPath"
            $flags = @('-n','-B','-Mdelphi','-FcUTF8','-gl','-FuSource','-FuSource\Lazarus',
                "-Fu$sdk\components\lazutils\lib\x86_64-win64","-FU$out\units","-FE$out")
            if ($case -eq 'Core') {
                $flags += @('-Cr','-Co','-Ci')
            } else {
                & "$bin\windres.exe" --preprocessor=cpp.exe -I Source/Lazarus -O res -o third_party/out/LapisPalette.res Source/Lazarus/LapisPalette.rc
                if ($LASTEXITCODE) { throw 'windres failed' }
                foreach ($dir in 'components\lazcontrols\lib','lcl\units','packager\units','components\freetype\lib') {
                    $flags += "-Fu$sdk\$dir\x86_64-win64"
                }
                $flags += @("-Fu$sdk\lcl\units\x86_64-win64\win32","-Fu$sdk\components\synedit\units\x86_64-win64\win32")
            }
            # LCL Menus precedes the Free Vision unit of the same name.
            $flags += @("-Fu$fpc\units\x86_64-win64\*",'-vwni')
            $program = if ($case -eq 'Core') { 'CoreTests' } else { 'EditorTests' }
            & "$bin\fpc.exe" @flags "-o$out\$program.exe" "tests\lazarus\$program.lpr" *> "$logs\$case-build.log"
            if ($LASTEXITCODE) { Get-Content "$logs\$case-build.log" -Tail 10; throw "$case build failed" }
            $env:Path = $oldPath
            if ($case -eq 'Core') { $env:Path = "$root\third_party\toolchains\winlibs-gcc\bin;$root\third_party\toolchains\llvm-mingw\bin;$oldPath" }
            $command = '"{0}\{1}.exe"' -f $out,$program
            if (!$OfflineOnly) { $command += ' --toolchains' }
        } else {
            if ($case -notin 'debug','Dev','NewProject','CMake','window','theme','options','tools','external','diagnostics','console','productivity','git','recovery','terminal','DebugCMake') { throw "Unknown fixture $case" }
            $suite = $case
            $extra = ''
            if ($case -in 'Dev','NewProject','CMake') { $suite = 'lcl'; $extra = " -Fixture $case" }
            if ($case -eq 'DebugCMake') { $suite = 'debug'; $extra = ' -CMake' }
            # The 5.1 fixtures use Get-FileHash and CIM from Windows PowerShell.
            $env:PSModulePath = "$env:windir\System32\WindowsPowerShell\v1.0\Modules"
            $command = '"{0}\System32\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -NonInteractive -ExecutionPolicy Bypass -File "{1}\test-{2}.ps1" -Exe "{3}"{4}' -f $env:windir,$PSScriptRoot,$suite,$exe,$extra
        }
        & $runner 240 $command *> "$logs\$case.log"
        $code = $LASTEXITCODE
        if ($code -ne 0 -or (Select-String -LiteralPath "$logs\$case.log" -Pattern '^(FAIL |An unhandled exception|EAccessViolation)')) {
            $failed += $case
            Get-Content "$logs\$case.log" -Tail 12
            $line = "FAIL $case ($code)"
        } else { $line = "PASS $case" }
        $line | Add-Content "$logs\results.txt"
        Write-Host $line
    }
} finally {
    Pop-Location
    $env:Path = $oldPath
    $env:PSModulePath = $oldModulePath
    $env:LAPIS_LSP_LOG = $oldTrace
}
if ($failed.Count) { throw "Failed: $failed" }
