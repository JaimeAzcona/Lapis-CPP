# Bounded natural streams with lifecycle instrumentation. Exploratory only.
param([Parameter(Mandatory=$true)][string]$OutputDir,
      [Parameter(Mandatory=$true)][string]$BuildName)
$ErrorActionPreference='Stop'
$root=Split-Path -Parent $PSScriptRoot | Split-Path -Parent
Push-Location $root
try {
    if (Test-Path -LiteralPath $OutputDir) { throw 'Use a fresh output directory' }
    New-Item -ItemType Directory -Path $OutputDir | Out-Null
    $dir=(Resolve-Path $OutputDir).Path
    $kit=Get-ChildItem 'third_party/out/python-tools-1.1.414-24.24.0' -Directory | Where-Object { Test-Path "$($_.FullName)/Tools/Python/node.exe" } | Select-Object -First 1
    if (!$kit) { throw 'Pinned Python tools missing' }
    $node="$($kit.FullName)/Tools/Python/node.exe"
    $pyright="$($kit.FullName)/Tools/Python/package/langserver.index.js"
    $python="$env:LOCALAPPDATA/Python/bin/python.exe"
    $hidden=(Resolve-Path 'third_party/out/m83-hidden.exe').Path
    $env:LAPIS_ISO_CLANGD=(Resolve-Path 'third_party/toolchains/llvm-mingw/bin/clangd.exe').Path
    $env:LAPIS_ISO_CXX=(Resolve-Path 'third_party/toolchains/llvm-mingw/bin/clang++.exe').Path
    $env:LAPIS_ISO_CC=(Resolve-Path 'third_party/toolchains/llvm-mingw/bin/clang.exe').Path
    $env:LAPIS_ATTRIBUTION_TRACE=''
    foreach ($round in 1..3) { foreach ($lane in @('py-0','cpp-0','cpp-1')) {
        $server,$index=$lane.Split('-')
        $prefix="$dir/$lane-r$round"
        $env:LAPIS_LIFECYCLE_TRACE="$prefix.jsonl"
        $arguments=@('-NoProfile','-ExecutionPolicy','Bypass','-File','tests/lazarus/measure-isolation.ps1',
            '-OutputDir',$OutputDir,'-BuildName',$BuildName,'-Hidden',$hidden,'-Live',$server,
            '-Only','candidate','-Round',"$round",'-Scenarios','stream','-Attempts','3',
            '-Seconds','7200','-Node',$node,'-Pyright',$pyright)
        if ($index -eq '1') { $arguments += '-Index' }
        & powershell @arguments *> "$prefix.log"
        if ($LASTEXITCODE) { Write-Warning "Run failed at $prefix.log"; continue }
        if (!(Test-Path $env:LAPIS_LIFECYCLE_TRACE)) { Write-Warning "Missing trace at $prefix"; continue }
        & $python -B tests/lazarus/analyze_lifecycle.py $env:LAPIS_LIFECYCLE_TRACE *> "$prefix.analysis.json"
        if ($LASTEXITCODE) { Write-Warning "Analysis failed at $prefix" }
    } }
} finally {
    foreach ($name in 'LIFECYCLE_TRACE','CLANGD','CXX','CC') { Remove-Item "Env:LAPIS_ISO_$name" -ErrorAction SilentlyContinue }
    Remove-Item Env:LAPIS_LIFECYCLE_TRACE -ErrorAction SilentlyContinue
    Pop-Location
}
