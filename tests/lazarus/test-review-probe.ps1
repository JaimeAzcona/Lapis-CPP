# Builds and runs ReviewProbe: sources written to deceive the check of validated uses, with
# the real clangd and Pyright. Shows no window and writes only below
# third_party/out/ReviewProbe. A false validated use gives exit code 1.
#   powershell -File tests/lazarus/test-review-probe.ps1 [-Only cpp,py,live,fuzz] [-Case part] [-NoBuild]
param([string[]]$Only = @('cpp','py','live'), [string]$Case = '', [switch]$NoBuild, [int]$Seconds = 900)
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot | Split-Path -Parent
$sdk = "$root\third_party\lazarus\sdk\{app}"; $bin = "$sdk\fpc\3.2.2\bin\x86_64-win64"
$kit = Get-ChildItem "$root\third_party\out\python-tools-1.1.414-24.24.0\stage-*\Tools\Python" -Directory | Sort-Object LastWriteTime -Descending | Select-Object -First 1
$env:LAPIS_CLANGD = "$root\third_party\toolchains\llvm-mingw\bin\clangd.exe"
$env:LAPIS_ISO_NODE = "$($kit.FullName)\node.exe"
$env:LAPIS_ISO_PYRIGHT = "$($kit.FullName)\package\langserver.index.js"
$target = "$root\third_party\out\ReviewProbe"
New-Item -ItemType Directory -Force "$target\units" | Out-Null
$oldPath = $env:Path; $bad = 0
Push-Location $root
try {
    if (!$NoBuild) {
        $env:Path = "$bin;$sdk;$oldPath"
        $packages = 'components\lazutils\lib','lcl\units','components\synedit\units','components\lazcontrols\lib','components\freetype\lib','components\datetimectrls\lib' |
            ForEach-Object { "-Fu$sdk\$_\x86_64-win64"; "-Fu$sdk\$_\x86_64-win64\win32" }
        & "$bin\fpc.exe" -Mdelphi -FcUTF8 -gl -Cr -Co -Ci -vw-n-h- -FuSource -FuSource\Lazarus -FiSource -Futests\lazarus $packages "-FU$target\units" "-FE$target" tests\lazarus\ReviewProbe.lpr > "$target\build.log"
        $code = $LASTEXITCODE
        Select-String "$target\build.log" -Pattern 'Error|Fatal|lines compiled' | ForEach-Object Line
        if ($code) { throw "ReviewProbe does not compile, see $target\build.log" }
    }
    # One after the other, to keep the load low.
    foreach ($name in ($Only -split ',')) {
        $log = "$target\$name.log"
        $source = if ($name -in 'live','fuzz') { $name } else { "tests\lazarus\review\$name.txt" }
        $words = @($source, "`"$target\work-$name`""); if ($Case) { $words += $Case }
        $child = Start-Process "$target\ReviewProbe.exe" -ArgumentList $words -NoNewWindow -PassThru -RedirectStandardOutput $log
        $null = $child.Handle
        if (!$child.WaitForExit($Seconds * 1000)) { $child.Kill(); $child.WaitForExit(); "$name did not end"; $bad = 1 }
        elseif ($child.ExitCode) { $bad = 1 }
        Get-Content $log -Encoding UTF8
    }
} finally { Pop-Location; $env:Path = $oldPath }
exit $bad
