# Exploratory only. Run after the operator's engineering coordinator releases the performance slot.
param([Parameter(Mandatory=$true)][string]$BuildName,
      [Parameter(Mandatory=$true)][string]$OutputDir,
      [string]$Root='C:\Users\jazco\.codex\worktrees\m8-wip\Lapis-CPP',
      [switch]$Execute)
$ErrorActionPreference='Stop'
if (!$Execute) { throw 'Pass -Execute only after the performance slot is released.' }
if ($BuildName -notmatch '^IsolationGate-[0-9a-f]{32}$') { throw 'Invalid build name' }
if (Test-Path -LiteralPath $OutputDir) { throw 'Use a new output directory' }
$Root=(Resolve-Path -LiteralPath $Root).Path
$OutputDir=[IO.Path]::GetFullPath($OutputDir)
$bin=Join-Path $Root "third_party/out/$BuildName-candidate/IsolationBench.exe"
$m7=Join-Path $Root "third_party/out/$BuildName-m7/IsolationBench.exe"
$hidden=Join-Path $Root 'third_party/out/m83-hidden.exe'
$kit=(Get-ChildItem -LiteralPath (Join-Path $Root 'third_party/out/python-tools-1.1.414-24.24.0') -Directory -Filter 'stage-*' | Select-Object -First 1).FullName + '\Tools\Python'
$node=Join-Path $kit 'node.exe'; $py=Join-Path $kit 'package/langserver.index.js'
$clang=Join-Path $Root 'third_party/toolchains/llvm-mingw/bin/clangd.exe'
$cc=Join-Path $Root 'third_party/toolchains/llvm-mingw/bin/clang.exe'
$cxx=Join-Path $Root 'third_party/toolchains/llvm-mingw/bin/clang++.exe'
foreach($f in @($bin,$m7,$hidden,$node,$py,$clang,$cc,$cxx)) { if (!(Test-Path -LiteralPath $f -PathType Leaf)) { throw "Missing $f" } }
New-Item -ItemType Directory -Path $OutputDir | Out-Null
$hashes=@($bin,$m7,$hidden,$node,$py,$clang,$cc,$cxx) | ForEach-Object { @{path=$_;sha256=(Get-FileHash -LiteralPath $_).Hash} }
@{purpose='exploratory only';build=$BuildName;root=$Root;head=(git -C $Root rev-parse HEAD);files=$hashes;blocks=3;naturalAttempts=12;explicitAttempts=2;started=(Get-Date -Format o)} | ConvertTo-Json -Depth 5 | Set-Content -Encoding UTF8 (Join-Path $OutputDir 'pilot-manifest.json')
# Counterbalance lane order. measure-isolation alternates M7/candidate by round;
# candidate's graph-off/on observations are interleaved inside its process.
$lanes=@(
 @{kind='py';index=$false;mode='natural';scenarios='stream'},
 @{kind='cpp';index=$true;mode='natural';scenarios='stream'},
 @{kind='cpp';index=$false;mode='natural';scenarios='stream'},
 @{kind='c';index=$true;mode='natural';scenarios='stream'},
 @{kind='py';index=$false;mode='explicit';scenarios='incoming,edit-incoming'},
 @{kind='cpp';index=$true;mode='explicit';scenarios='references,edit-references'}
)
$names='LAPIS_POLICY_NATURAL','LAPIS_POLICY_FIXED_PRESSURE','LAPIS_ISO_CLANGD','LAPIS_ISO_CC','LAPIS_ISO_CXX','LAPIS_ATTRIBUTION_TRACE','LAPIS_LIFECYCLE_TRACE','LAPIS_QUAL_TICKS'
$previous=@{}; foreach($n in $names){$previous[$n]=[Environment]::GetEnvironmentVariable($n,'Process')}
Push-Location $Root
try {
 $env:LAPIS_ISO_CLANGD=$clang; $env:LAPIS_ISO_CC=$cc; $env:LAPIS_ISO_CXX=$cxx
 $env:LAPIS_QUAL_TICKS='1'
 $env:LAPIS_ATTRIBUTION_TRACE=''; $env:LAPIS_LIFECYCLE_TRACE=''
 foreach($block in 1..3) {
  $order=if($block -eq 2){@(5,4,3,2,1,0)}elseif($block -eq 3){@(2,3,0,1,5,4)}else{@(0,1,2,3,4,5)}
  foreach($i in $order) {
   $lane=$lanes[$i]; $dir=Join-Path $OutputDir "b$block-$($lane.kind)-$([int]$lane.index)-$($lane.mode)"
   New-Item -ItemType Directory -Path $dir | Out-Null
   $env:LAPIS_POLICY_NATURAL=if($lane.mode -eq 'natural'){'1'}else{''}
   $env:LAPIS_POLICY_FIXED_PRESSURE=if($lane.mode -eq 'explicit'){'1'}else{''}
   $attempts=if($lane.mode -eq 'natural'){12}else{2}; $seconds=if($lane.mode -eq 'natural'){180}else{240}
   $args_=@('-NoProfile','-ExecutionPolicy','Bypass','-File','tests/lazarus/measure-isolation.ps1','-OutputDir',$dir,'-BuildName',$BuildName,'-Hidden',$hidden,'-Live',$lane.kind,'-Scenarios',$lane.scenarios,'-Round',"$block",'-Attempts',"$attempts",'-Seconds',"$seconds",'-Node',$node,'-Pyright',$py)
   if($lane.index){$args_+='-Index'}
   $start=Get-Date; $exit=1
   try { & powershell @args_ *> (Join-Path $dir 'driver.log'); $exit=$LASTEXITCODE }
   catch { $_ | Out-String | Add-Content (Join-Path $dir 'driver.log') }
   @{begun=$start.ToString('o');ended=(Get-Date -Format o);exit=$exit;block=$block;lane=$lane} | ConvertTo-Json -Depth 4 | Set-Content -Encoding UTF8 (Join-Path $dir 'driver-status.json')
   Write-Output "$dir exit=$exit"
   # Retain failed runs and continue independent lanes. The analysis rejects failures.
  }
 }
} finally {
 Pop-Location
 foreach($n in $names){[Environment]::SetEnvironmentVariable($n,$previous[$n],'Process')}
}
