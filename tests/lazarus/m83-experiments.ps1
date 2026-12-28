# Serialized exploratory measurements. These runs cannot open the gate.
param([Parameter(Mandatory=$true)][string]$OutputDir,
      [string]$BuildName='IsolationGate', [int]$Attempts=30, [int]$Rounds=3)
$ErrorActionPreference='Stop'
$root=Split-Path -Parent $PSScriptRoot | Split-Path -Parent
Push-Location $root
try {
    if (Test-Path -LiteralPath $OutputDir) { throw 'Use a fresh output directory' }
    New-Item -ItemType Directory -Path $OutputDir | Out-Null
    $kit=Get-ChildItem 'third_party/out/python-tools-1.1.414-24.24.0' -Directory | Where-Object { Test-Path "$($_.FullName)/Tools/Python/node.exe" } | Select-Object -First 1
    if (!$kit) { throw 'Pinned Python tools missing' }
    $node="$($kit.FullName)/Tools/Python/node.exe"
    $pyright="$($kit.FullName)/Tools/Python/package/langserver.index.js"
    $hidden=(Resolve-Path 'third_party/out/m83-hidden.exe').Path
    $env:LAPIS_ISO_CLANGD=(Resolve-Path 'third_party/toolchains/llvm-mingw/bin/clangd.exe').Path
    $env:LAPIS_ISO_CXX=(Resolve-Path 'third_party/toolchains/llvm-mingw/bin/clang++.exe').Path
    $env:LAPIS_ISO_CC=(Resolve-Path 'third_party/toolchains/llvm-mingw/bin/clang.exe').Path
    $env:LAPIS_ATTRIBUTION_TRACE=''; $env:LAPIS_LIFECYCLE_TRACE=''
    $lanes=@(
        @{server='py'; index=$false; scenarios='incoming,edit-incoming'; count=$Attempts; tag='pressure'},
        @{server='cpp'; index=$false; scenarios='incoming,edit-incoming'; count=12; tag='pressure'},
        @{server='cpp'; index=$true; scenarios='incoming,edit-incoming,references,edit-references'; count=12; tag='pressure'},
        @{server='c'; index=$true; scenarios='incoming,edit-incoming,references,edit-references'; count=12; tag='pressure'},
        @{server='py'; index=$false; scenarios='stream'; count=3; tag='natural'},
        @{server='cpp'; index=$true; scenarios='stream'; count=3; tag='natural'},
        @{server='cpp'; index=$false; scenarios='stream'; count=3; tag='natural'}
    )
    foreach ($round in 1..$Rounds) {
        foreach ($lane in $lanes) {
            $order=if ($round % 2) { @('m7','candidate') } else { @('candidate','m7') }
            foreach ($variant in $order) {
                $arguments=@('-NoProfile','-ExecutionPolicy','Bypass','-File','tests/lazarus/measure-isolation.ps1',
                    '-OutputDir',$OutputDir,'-BuildName',$BuildName,'-Hidden',$hidden,'-Live',$lane.server,
                    '-Scenarios',$lane.scenarios,'-Only',$variant,'-Round',"$round",'-Attempts',"$($lane.count)",
                    '-Seconds','7200','-Node',$node,'-Pyright',$pyright)
                if ($lane.index) { $arguments += '-Index' }
                $log="$OutputDir/$($lane.server)-$([int]$lane.index)-$($lane.tag)-$variant-r$round.txt"
                & powershell @arguments *> $log
                if ($LASTEXITCODE) { Write-Warning "Measurement failed, preserved at $log" }
            }
        }
    }
} finally {
    foreach ($name in 'CLANGD','CXX','CC') { Remove-Item "Env:LAPIS_ISO_$name" -ErrorAction SilentlyContinue }
    Pop-Location
}
