# Called after the first successful build of the Packages.dev fixture.
param([IntPtr]$Main, [Diagnostics.Process]$Process, [string]$Dir)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'IdeDialogs.ps1')
function Get-ChildHandle([string]$pattern) {
    $entry = [LapisIde]::Children($dialog) | Where-Object { $_ -match $pattern } | Select-Object -First 1
    if (!$entry) { throw "Expected $pattern. $([LapisIde]::Children($dialog))" }
    return [IntPtr][long]($entry -split '\|')[0]
}
function Invoke-PackageButton([string]$caption) {
    $button = Get-ChildHandle "\|Button\|$caption$"
    [void][LapisIde]::PostMessage($button,0xf5,[IntPtr]::Zero,[IntPtr]::Zero)
}
function Wait-Package([string]$activity) {
    $deadline = (Get-Date).AddSeconds(900)
    do {
        Start-Sleep -Milliseconds 400
        $text = (Get-IdeControlTexts $dialog 'Edit') -join [Environment]::NewLine
        if ($text -match "$activity.*(vcpkg failed|stopped)") { throw $text }
        if ($text -match "$activity.*done in") { return }
    } until ($Process.HasExited -or (Get-Date) -gt $deadline)
    throw "Package operation timed out. $text"
}
Invoke-IdeMenu $Main '^Execute > Rebuild All'
$deadline = (Get-Date).AddSeconds(180)
do {
    Start-Sleep -Milliseconds 200
    $log = (Get-IdeControlTexts $Main 'Edit') -join [Environment]::NewLine
} until (($log -match 'Exit code' -and $log -notmatch 'lapis: 19') -or (Get-Date) -gt $deadline)
if ($log -match 'Installing the packages' -or $log -notmatch 'Exit code 0' -or $log -match 'lapis: 19') {
    throw "Unexpected reinstallation or rebuild failure. $log"
}
Write-Host '[PASS] package rebuild reused the existing install'
Invoke-IdeMenu $Main '^Project > Packages'
$deadline = (Get-Date).AddSeconds(12)
do {
    Start-Sleep -Milliseconds 150
    $win = [LapisIde]::TopWindows($Process.Id) | Where-Object { $_ -match '\|Packages \(vcpkg\)' } | Select-Object -First 1
} until ($win -or (Get-Date) -gt $deadline)
if (!$win) { throw "Missing package dialog. $([LapisIde]::TopWindows($Process.Id))" }
$dialog = [IntPtr][long]($win -split '\|')[0]
$lists = @([LapisIde]::Children($dialog) | Where-Object { $_ -match '\|SysListView32\|' } |
    ForEach-Object { [IntPtr][long]($_ -split '\|')[0] } | Sort-Object { [LclLayout]::Left($_) })
if ($lists.Count -ne 2) { throw "Missing package lists. $([LapisIde]::Children($dialog))" }
$available = $lists[0]
$deps = $lists[1]
$deadline = (Get-Date).AddSeconds(90)
do {
    Start-Sleep -Milliseconds 250
    $count = [LapisIde]::SendMessage($available,0x1004,[IntPtr]::Zero,[IntPtr]::Zero).ToInt32()
} until ($count -gt 1000 -or $Process.HasExited -or (Get-Date) -gt $deadline)
if ($count -le 1000) { throw "Port catalog returned $count. $([LapisIde]::Children($dialog))" }
$rows = @([LapisIde]::ListViewRows($deps,4))
if ($rows.Count -ne 3 -or @($rows -match '^(fmt|nlohmann-json|openssl) \| [^|]+ \| [^|]+ \| installed$').Count -ne 3) {
    throw "Installed packages mismatch. $rows"
}
Write-Host "[PASS] loaded $count ports and 3 installed dependencies"
$search = [LapisIde]::Children($dialog) | Where-Object { $_ -match '\|Edit\|' } |
    ForEach-Object { [IntPtr][long]($_ -split '\|')[0] } | Sort-Object { [LclLayout]::Left($_) } -Descending | Select-Object -First 1
[LapisIde]::SetText($search, 'zlib')
Start-Sleep -Milliseconds 800
$matchesFound = [LapisIde]::SendMessage($available,0x1004,[IntPtr]::Zero,[IntPtr]::Zero).ToInt32()
if ($matchesFound -lt 1 -or $matchesFound -eq $count) { throw "Filter failed. $([LapisIde]::Children($dialog))" }
$ports = @([LapisIde]::ListViewRows($available,3))
if ($ports[0] -notmatch '^zlib \| ') { throw "Expected exact result first. $($ports[0])" }
Invoke-PackageButton 'Add'
Wait-Package 'Adding zlib'
$manifest = Join-Path $Dir 'vcpkg.json'
$rows = @([LapisIde]::ListViewRows($deps,4))
if ((Get-Content $manifest -Raw) -notmatch '"zlib"' -or @($rows -match '^zlib \| .* \| installed$').Count -ne 1) {
    throw "Failed to install zlib. $rows"
}
Write-Host '[PASS] exact match, add dependency and install'
$index = [array]::IndexOf(@($rows | ForEach-Object { ($_ -split ' \| ')[0] }), 'zlib')
[LapisIde]::SelectListViewRows($deps,@($index))
Start-Sleep -Milliseconds 300
Invoke-PackageButton 'Remove\.\.\.'
Invoke-LclAnswer $Process Yes 10
Wait-Package 'Removing zlib'
$rows = @([LapisIde]::ListViewRows($deps,4))
if ((Get-Content $manifest -Raw) -match 'zlib' -or $rows.Count -ne 3 -or
    @(Get-ChildItem "$Dir\vcpkg_installed" -Recurse -Filter 'zlib.h').Count) { throw "Failed to uninstall zlib. $rows" }
Invoke-PackageButton 'Close'
Start-Sleep -Milliseconds 500
if ([LapisIde]::TopWindows($Process.Id) -match '\|Packages \(vcpkg\)') { throw 'Package dialog remained open' }
Write-Host '[PASS] confirmation, manifest removal, uninstall and close'
