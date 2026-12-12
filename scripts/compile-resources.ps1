<#
.SYNOPSIS
  Compiles the resource scripts devcpp.dproj needs, without prompts (replaces running
  Source\CompileResources.bat and Source\VCL\vcl-styles-utils\Common\CompileResources.bat by hand).

.DESCRIPTION
  Runs Delphi's brcc32 on:
    Source\DefaultFiles.rc, Source\Icons.rc                -> .RES next to them
    Source\VCL\vcl-styles-utils\Common\AwesomeFont.rc       -> AwesomeFont.RES
  The .RES files are build output (ignored by git).

.PARAMETER Root
  Repository root (default: the parent of this script's folder).
#>
param([string]$Root = (Split-Path -Parent $PSScriptRoot))

$ErrorActionPreference = 'Stop'
$studio = Get-ChildItem 'C:\Program Files (x86)\Embarcadero\Studio' -Directory |
          Where-Object { Test-Path (Join-Path $_.FullName 'bin\brcc32.exe') } |
          Sort-Object { [version]$_.Name } | Select-Object -Last 1
if (-not $studio) { throw 'brcc32.exe not found (install Delphi).' }
$brcc = Join-Path $studio.FullName 'bin\brcc32.exe'

$jobs = @(
    @{ Dir = 'Source'; Rc = 'DefaultFiles.rc' },
    @{ Dir = 'Source'; Rc = 'Icons.rc' },
    @{ Dir = 'Source\VCL\vcl-styles-utils\Common'; Rc = 'AwesomeFont.rc' }
)
$failed = 0
foreach ($j in $jobs) {
    $dir = Join-Path $Root $j.Dir
    Push-Location $dir
    try {
        & $brcc $j.Rc | Out-Null
        $res = [IO.Path]::ChangeExtension((Join-Path $dir $j.Rc), '.RES')
        if ($LASTEXITCODE -ne 0 -or -not (Test-Path $res)) { Write-Host "FAILED: $($j.Dir)\$($j.Rc)"; $failed++ }
        else { Write-Host "OK: $res ($((Get-Item $res).Length) bytes)" }
    } finally { Pop-Location }
}
exit $failed
