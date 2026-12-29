#requires -Version 7.3
# Negative packaging cases. Use local inputs and disposable staging only.
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$Dependencies,
    [Parameter(Mandatory)][string]$Binaries
)
$ErrorActionPreference = 'Stop'
$root = Split-Path (Split-Path $PSScriptRoot)
$packager = "$root\scripts\make-release.ps1"
$Dependencies = (Resolve-Path -LiteralPath $Dependencies).Path
$Binaries = (Resolve-Path -LiteralPath $Binaries).Path
$run = (New-Item -ItemType Directory "$root\third_party\out\package-inputs-$([guid]::NewGuid().ToString('N').Substring(0,8))").FullName
Write-Host "Package input evidence in $run"

function Test-Rejected([string]$Name, [string]$Deps, [string]$Bin, [string]$Expected, [switch]$IdeOnly) {
    $destination = "$run\$Name"
    $failure = $null
    try {
        & $packager -Dependencies $Deps -Binaries $Bin -Output $destination -IdeOnly:$IdeOnly *> "$destination.log"
    } catch {
        $failure = $_.Exception.GetBaseException().Message
        Add-Content -LiteralPath "$destination.log" -Value $failure
    }
    if (!$failure -or !$failure.Contains($Expected)) { throw "Unexpected result for $Name. See $destination.log" }
    if ((Test-Path -LiteralPath $destination) -or (Get-ChildItem -LiteralPath $run -Filter "$Name.partial-*")) {
        throw "Packaging left output or staging for $Name"
    }
    Write-Host "PASS $Name rejected and staging removed"
}

$fixtureBin = (New-Item -ItemType Directory "$run\binaries").FullName
Copy-Item -LiteralPath "$Binaries\devcpp.exe" -Destination $fixtureBin
Test-Rejected 'missing-helper' $Dependencies $fixtureBin 'ConsolePauser.exe' -IdeOnly
$helper = "$fixtureBin\ConsolePauser.exe"
Copy-Item -LiteralPath "$Binaries\ConsolePauser.exe" -Destination $helper
$truncated = [IO.File]::OpenWrite($helper)
try { $truncated.SetLength(4096) } finally { $truncated.Dispose() }
Test-Rejected 'truncated-helper' $Dependencies $fixtureBin 'Incomplete PE section' -IdeOnly

$fixtureDeps = "$run\dependencies"
$spec = Get-Content -LiteralPath "$root\scripts\windows-payload.v1.json" -Raw | ConvertFrom-Json
foreach ($notice in $spec.sdkNotices) {
    $relative = "lazarus\sdk\{app}\$($notice.path)"
    $target = "$fixtureDeps\$relative"
    [void][IO.Directory]::CreateDirectory((Split-Path $target))
    Copy-Item -LiteralPath "$Dependencies\$relative" -Destination $target
}
$llvmNotice = 'toolchains\llvm-mingw\LICENSE.TXT'
[void][IO.Directory]::CreateDirectory((Split-Path "$fixtureDeps\$llvmNotice"))
Copy-Item -LiteralPath "$Dependencies\$llvmNotice" -Destination "$fixtureDeps\$llvmNotice"
[void][IO.Directory]::CreateDirectory("$fixtureDeps\downloads")
$archiveName = [IO.Path]::GetFileName($spec.tools[0].url)
$archive = "$fixtureDeps\downloads\$archiveName"
Test-Rejected 'missing-archive' $fixtureDeps $Binaries $archiveName
[IO.File]::WriteAllText($archive, 'Deliberately corrupt test fixture.')
Test-Rejected 'corrupt-archive' $fixtureDeps $Binaries 'SHA-256 mismatch'
$lock = [IO.File]::Open($archive, 'Open', 'Read', 'None')
try {
    Test-Rejected 'locked-archive' $fixtureDeps $Binaries $archiveName
} finally { $lock.Dispose() }
