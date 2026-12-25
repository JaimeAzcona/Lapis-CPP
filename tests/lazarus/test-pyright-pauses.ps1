# Builds and runs PyrightPauseTests: diagnostics of the real Pyright while the graph
# broker keeps asking. Shows no window and writes only below third_party/out/<Out>.
#   powershell -File tests/lazarus/test-pyright-pauses.ps1 [-Edits 24] [-Repeat 1] [-NoBuild]
param([int]$Edits = 24, [int]$Repeat = 1, [string]$Out = 'pyright-pauses', [string]$PythonTools, [int]$Seconds = 600, [switch]$NoBuild)
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot | Split-Path -Parent
$sdk = "$root\third_party\lazarus\sdk\{app}"; $bin = "$sdk\fpc\3.2.2\bin\x86_64-win64"
if (!(Test-Path "$bin\fpc.exe")) { throw 'The Lazarus SDK is missing, see scripts\fetch-lazarus.ps1' }
if (!$PythonTools) {
    $kit = Get-ChildItem "$root\third_party\out\python-tools-1.1.414-24.24.0\stage-*\Tools\Python" -Directory -ErrorAction SilentlyContinue |
        Sort-Object LastWriteTime -Descending | Select-Object -First 1
    if ($kit) { $PythonTools = $kit.FullName }
}
foreach ($file in "$PythonTools\node.exe", "$PythonTools\package\langserver.index.js") {
    if (!(Test-Path -LiteralPath $file)) { throw "Missing server file $file" }
}
$target = "$root\third_party\out\$Out"
New-Item -ItemType Directory -Force "$target\units" | Out-Null
$oldPath = $env:Path
Push-Location $root
try {
    if (!$NoBuild) {
        $env:Path = "$bin;$sdk;$oldPath"
        $packages = 'components\lazutils\lib','lcl\units','components\synedit\units','components\lazcontrols\lib','components\freetype\lib','components\datetimectrls\lib' |
            ForEach-Object { "-Fu$sdk\$_\x86_64-win64"; "-Fu$sdk\$_\x86_64-win64\win32" }
        & "$bin\fpc.exe" -Mdelphi -FcUTF8 -B -gl -Cr -Co -Ci -vw-n-h- -FuSource -FuSource\Lazarus -FiSource -Futests\lazarus $packages "-FU$target\units" "-FE$target" tests\lazarus\PyrightPauseTests.lpr > "$target\build.log"
        $code = $LASTEXITCODE
        Select-String "$target\build.log" -Pattern 'Error|Fatal|lines compiled' | ForEach-Object Line
        if ($code) { throw "PyrightPauseTests does not compile, see $target\build.log" }
    }
    $env:LAPIS_ISO_NODE = "$PythonTools\node.exe"
    $env:LAPIS_ISO_PYRIGHT = "$PythonTools\package\langserver.index.js"
    $failed = $false
    for ($i = 1; $i -le $Repeat; $i++) {
        $log = "$target\run-$i.log"
        $child = Start-Process "$target\PyrightPauseTests.exe" -ArgumentList "`"$target\project`" $Edits" -NoNewWindow -PassThru -RedirectStandardOutput $log
        $null = $child.Handle # Windows PowerShell 5.1 reports ExitCode only with a cached handle
        $done = $child.WaitForExit(1000 * $Seconds)
        if (!$done) { $child.Kill(); $child.WaitForExit(); "No end within $Seconds s" }
        Get-Content -LiteralPath $log -Encoding UTF8
        if (!$done -or $child.ExitCode) { $failed = $true }
    }
    if ($failed) { exit 1 }
} finally {
    Pop-Location
    $env:Path = $oldPath
}
