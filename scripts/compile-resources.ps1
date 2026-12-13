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
$fso = New-Object -ComObject Scripting.FileSystemObject
$failed = 0
foreach ($j in $jobs) {
    $dir = Join-Path $Root $j.Dir
    # brcc32 truncates paths at the first dot (e.g. a worktree under C:\Users\x\.codex) and then
    # writes an empty 32-byte .RES without an error. Its 8.3 form has no dots in folder names.
    $short = $fso.GetFolder((Resolve-Path -LiteralPath $dir).Path).ShortPath
    $res = [IO.Path]::ChangeExtension((Join-Path $dir $j.Rc), '.RES')
    Remove-Item -LiteralPath $res -ErrorAction SilentlyContinue
    $p = Start-Process -FilePath $brcc -ArgumentList $j.Rc -WorkingDirectory $short `
                       -NoNewWindow -Wait -PassThru -RedirectStandardOutput ([IO.Path]::GetTempFileName())
    if ($p.ExitCode -ne 0 -or -not (Test-Path -LiteralPath $res) -or (Get-Item -LiteralPath $res).Length -le 32) {
        Write-Host "FAILED: $($j.Dir)\$($j.Rc) (no resources written)"; $failed++ }
    else { Write-Host "OK: $res ($((Get-Item -LiteralPath $res).Length) bytes)" }
}
exit $failed
