# Build only from the local, pinned Win64 SDK. Keep compiler outputs out of Source.
param(
    [ValidateSet('Core','IDE','EditorTests','Isolation')][string]$Target = 'IDE',
    [switch]$Toolchains
)
if ($Toolchains -and $Target -in 'IDE','Isolation') { throw 'Use -Toolchains with Core or EditorTests' }
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$sdk = Join-Path $root 'third_party\lazarus\sdk\{app}'
$bin = Join-Path $sdk 'fpc\3.2.2\bin\x86_64-win64'
if (!(Test-Path "$bin\fpc.cfg")) { throw 'Run scripts\fetch-lazarus.ps1 first' }
$out = Join-Path $root "third_party\out\$Target"
New-Item -ItemType Directory -Force -Path $out | Out-Null
$oldPath = $env:Path
Push-Location $root
try {
    $env:Path = "$bin;$sdk;$oldPath"
    if ($Target -eq 'Isolation') {
        # Language-server isolation (M8.3a). Shows no window. Parts can be named: client-fences.
        & "$bin\fpc.exe" -Mdelphi -FcUTF8 -B -gl -Cr -Co -Ci -FuSource -FuSource\Lazarus -Futests\lazarus "-Fu$sdk\components\lazutils\lib\x86_64-win64" "-Fu$sdk\lcl\units\x86_64-win64" "-Fu$sdk\lcl\units\x86_64-win64\win32" "-FU$out" "-FE$out" tests\lazarus\IsolationTests.lpr
        if ($LASTEXITCODE) { throw 'FPC compilation failed' }
        & "$out\IsolationTests.exe"
        if ($LASTEXITCODE) { throw 'Isolation tests failed' }
        return
    }
    if ($Target -ne 'Core') {
        # FPC 3.2.2 quotes a trailing backslash in windres's include path on Windows.
        # Supply the SDK preprocessor explicitly so cpp reads the file, not stdin.
        & "$bin\windres.exe" --preprocessor=cpp.exe -I Source/Lazarus -O res -o third_party/out/LapisPalette.res Source/Lazarus/LapisPalette.rc
        if ($LASTEXITCODE) { throw 'Editor palette resource compilation failed' }
        $project = if ($Target -eq 'IDE') { 'Source\Lazarus\Lapis.lpi' } else { 'tests\lazarus\EditorTests.lpi' }
        New-Item -ItemType Directory -Force -Path "$out\units" | Out-Null
        $arguments = @("--pcp=$root\third_party\lazarus\config", "--lazarusdir=$sdk",
            "--compiler=$bin\fpc.exe", '--os=win64', '--cpu=x86_64', '--widgetset=win32',
            '--build-all', '--no-write-project', $project)
        & "$sdk\lazbuild.exe" @arguments
        if ($LASTEXITCODE) { throw "lazbuild failed for $project" }
        $gcc = Join-Path $root 'third_party\toolchains\winlibs-gcc\bin'
        if ($Target -eq 'IDE' -and (Test-Path "$gcc\g++.exe")) {
            $env:Path = "$gcc;$env:Path"
            & "$gcc\g++.exe" -std=c++17 -municode -DLAPIS_LAZARUS -O2 -s -static Source\Tools\ConsolePauser\main.cpp -o "$out\ConsolePauser.exe"
            if ($LASTEXITCODE) { throw 'ConsolePauser build failed' }
        }
        if ($Target -eq 'EditorTests') {
            if ($Toolchains) { & "$out\EditorTests.exe" --toolchains }
            else { & "$out\EditorTests.exe" }
            if ($LASTEXITCODE) { throw 'Widget tests failed' }
        }
        return
    }
    & "$bin\fpc.exe" -Mdelphi -FcUTF8 -B -gl -Cr -Co -Ci -FuSource -FuSource\Lazarus "-Fu$sdk\components\lazutils\lib\x86_64-win64" "-FU$out" "-FE$out" tests\lazarus\CoreTests.lpr
    if ($LASTEXITCODE) { throw 'FPC compilation failed' }
    if ($Toolchains) {
        $env:Path = "$root\third_party\toolchains\winlibs-gcc\bin;$root\third_party\toolchains\llvm-mingw\bin;$env:Path"
        & "$out\CoreTests.exe" --toolchains
    } else {
        & "$out\CoreTests.exe"
    }
    if ($LASTEXITCODE) { throw 'Core tests failed' }
} finally {
    Pop-Location
    $env:Path = $oldPath
}
