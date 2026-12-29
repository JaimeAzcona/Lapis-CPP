# Builds the IDE with semantic discovery for a trial by hand. The production gate stays
# closed: only this build has it, and it is not for release.
#   powershell -File scripts/build-spider-preview.ps1 [-Start]
# It lies in third_party/out/SpiderPreview and has settings of its own there, so an
# installed Lapis++ keeps its own. It uses the toolchains and Python tools of this checkout.
param([switch]$Start)
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$sdk = "$root\third_party\lazarus\sdk\{app}"; $bin = "$sdk\fpc\3.2.2\bin\x86_64-win64"
if (!(Test-Path "$bin\fpc.cfg")) { throw 'Run scripts\fetch-lazarus.ps1 first' }
$slot = "$root\third_party\out\SpiderPreview"; $exe = "$slot\devcpp.exe"
if (Get-Process devcpp -ErrorAction SilentlyContinue | Where-Object { $_.Path -eq $exe }) { throw 'Close the preview first' }
New-Item -ItemType Directory -Force "$slot\units", "$slot\config-lazarus" | Out-Null
# Without this an old program would seem to be the new one after a failed build.
if (Test-Path -LiteralPath $exe) { Remove-Item -LiteralPath $exe }
$oldPath = $env:Path
Push-Location $root
try {
    $env:Path = "$bin;$sdk;$oldPath"
    & "$bin\windres.exe" --preprocessor=cpp.exe -I Source/Lazarus -O res -o third_party/out/LapisPalette.res Source/Lazarus/LapisPalette.rc
    if ($LASTEXITCODE) { throw 'Editor palette resource compilation failed' }
    & "$sdk\lazbuild.exe" "--pcp=$root\third_party\lazarus\config" "--lazarusdir=$sdk" "--compiler=$bin\fpc.exe" --os=win64 --cpu=x86_64 --widgetset=win32 --build-all --no-write-project "--opt=-dLAPIS_SPIDER_SEMANTICS -o$exe -FU$slot\units" Source\Lazarus\Lapis.lpi > "$slot\build.log"
    if ($LASTEXITCODE) { throw "The IDE does not compile, see $slot\build.log" }
    $gcc = "$root\third_party\toolchains\winlibs-gcc\bin"
    if (Test-Path "$gcc\g++.exe") {
        $env:Path = "$gcc;$env:Path"
        & "$gcc\g++.exe" -std=c++17 -municode -DLAPIS_LAZARUS -O2 -s -static Source\Tools\ConsolePauser\main.cpp -o "$slot\ConsolePauser.exe"
        if ($LASTEXITCODE) { throw 'ConsolePauser build failed' }
    }
} finally {
    Pop-Location
    $env:Path = $oldPath
}
# Settings of the user stay. The first time, both language servers are switched on.
$ini = "$slot\config-lazarus\devcpp.ini"
if (!(Test-Path -LiteralPath $ini)) {
    $lines = @('[Options]', 'UseClangd=1', "ClangdPath=$root\third_party\toolchains\llvm-mingw\bin\clangd.exe")
    $kit = Get-ChildItem "$root\third_party\out\python-tools-1.1.414-24.24.0\stage-*\Tools\Python" -Directory -ErrorAction SilentlyContinue |
        Sort-Object LastWriteTime -Descending | Select-Object -First 1 -ExpandProperty FullName
    if ($kit) { $lines += '[Python]', 'UsePyright=1', "NodePath=$kit\node.exe", "PyrightPath=$kit\package\langserver.index.js" }
    else { 'Pyright was not found, so Python has no reports. See scripts\make-python-tools.ps1' }
    [IO.File]::WriteAllLines($ini, $lines)
}
$commit = & git -C $root rev-parse --short HEAD
if (& git -C $root status --porcelain -- Source) { $commit += ' with changes that are not committed' }
[IO.File]::WriteAllText("$slot\commit.txt", "$commit`r`n")
"Built $commit`: $exe"
if ($Start) { Start-Process -FilePath $exe -WorkingDirectory $slot }
