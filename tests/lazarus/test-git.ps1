# Native Git panel regression. All operations use a new, local repository.
param([string]$Exe)
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
Import-Module (Join-Path $root 'tests\ide\IdeDriver.psm1') -Force
. (Join-Path $PSScriptRoot 'IdeDialogs.ps1')
if (!$Exe) { $Exe = Join-Path $root 'third_party\out\IDE\devcpp.exe' }
$Exe = (Resolve-Path -LiteralPath $Exe).Path
$base = Join-Path $root ('third_party\out\git-' + [guid]::NewGuid().ToString('N'))
$repo = Join-Path $base 'repo with spaces'
[void][IO.Directory]::CreateDirectory($repo)
$env:GIT_CONFIG_NOSYSTEM = '1'
$env:GIT_CONFIG_GLOBAL = 'NUL'
$env:GIT_DIR = $null
$env:GIT_WORK_TREE = $null
$env:GIT_INDEX_FILE = $null
$env:GIT_TERMINAL_PROMPT = '0'
function Invoke-FixtureGit {
    $r = & git -C $repo @args
    if ($LASTEXITCODE) { throw "git $args failed" }
    return $r
}
Invoke-FixtureGit init --quiet -b main
if (!(Test-Path "$repo\.git\HEAD")) { throw 'Fixture repository missing' }
Invoke-FixtureGit config user.name 'Lapis fixture'
Invoke-FixtureGit config user.email 'fixture@example.invalid'
Invoke-FixtureGit config core.autocrlf false
$source = Join-Path $repo 'a.cpp'
$other = Join-Path $repo 'b.txt'
$lf = [char]10
[IO.File]::WriteAllText($source, "int main() {$lf  return 0;$lf}$lf")
[IO.File]::WriteAllText($other, "original$lf")
Invoke-FixtureGit add -- a.cpp b.txt
Invoke-FixtureGit commit -qm First
[IO.File]::WriteAllText($source, "int main() {$lf  return 42;$lf}$lf")
[IO.File]::WriteAllText($other, "changed$lf")
[IO.File]::WriteAllText((Join-Path $repo 'new.txt'), "new$lf")
function Get-Control([string]$pattern) {
    $tabs = [LapisIde]::Children($main) | Where-Object { $_ -match '\|SysTabControl32\|' } |
        ForEach-Object { [IntPtr][long]($_ -split '\|')[0] } |
        Where-Object { [LapisIde]::TabCaptions($_) -contains 'Project' } | Select-Object -First 1
    if (!$tabs) { throw 'Missing project and Git tabs' }
    $control = [LapisIde]::Children($tabs) | Where-Object { $_ -match $pattern } | Select-Object -First 1
    if ($control) { return [IntPtr][long]($control -split '\|')[0] }
    return [IntPtr]::Zero
}
function Wait-Rows([string]$wanted) {
    $deadline = (Get-Date).AddSeconds(12)
    do {
        Start-Sleep -Milliseconds 150
        $lv = Get-Control '\|SysListView32\|'
        if ($lv -ne [IntPtr]::Zero) {
            $actual = [LapisIde]::ListViewRows($lv, 2) -join '; '
            if ($actual -ceq $wanted) { return }
        }
    } until ($p.HasExited -or (Get-Date) -gt $deadline)
    throw "Expected '$wanted' but saw '$actual'. $([LapisIde]::Children($main)) $(Get-IdeControlTexts $main 'Edit')"
}
function Invoke-GitAction([string]$name, [int[]]$rows) {
    $lv = Get-Control '\|SysListView32\|'
    if ($rows.Count) { [LapisIde]::SelectListViewRows($lv, $rows) }
    Invoke-IdeMenu $main "^Git > $name"
}
function Wait-Output([string]$pattern) {
    $deadline = (Get-Date).AddSeconds(10)
    do {
        Start-Sleep -Milliseconds 200
        $output = (Get-IdeControlTexts $main 'Edit') -join [Environment]::NewLine
        if ($output -match $pattern) { return $output }
    } until ($p.HasExited -or (Get-Date) -gt $deadline)
    throw "Missing $pattern from Git output. $output"
}
$p = Start-Process $Exe -ArgumentList ('-c "' + $base + '" "' + $source + '"') -WindowStyle Hidden -WorkingDirectory $base -PassThru
try {
    $deadline = (Get-Date).AddSeconds(15)
    do {
        Start-Sleep -Milliseconds 150
        $window = [LapisIde]::TopWindows($p.Id) | Where-Object { $_ -match '\|Window\|.*a.cpp - Lapis\+\+' } | Select-Object -First 1
    } until ($window -or $p.HasExited -or (Get-Date) -gt $deadline)
    if (!$window) { throw 'IDE window did not appear' }
    $main = [IntPtr][long]($window -split '\|')[0]
    Invoke-IdeMenu $main '^Git > Refresh$'
    Wait-Rows '-M | a.cpp; -M | b.txt; ?? | new.txt'
    Write-Host '[PASS] tracked and untracked rows'
    Invoke-GitAction Stage @(0,2)
    $staged = 'M- | a.cpp; -M | b.txt; A- | new.txt'
    Wait-Rows $staged
    if ((Invoke-FixtureGit diff --cached --name-only) -join ',' -ne 'a.cpp,new.txt') { throw 'Wrong index' }
    Invoke-GitAction Unstage @(2)
    Wait-Rows 'M- | a.cpp; -M | b.txt; ?? | new.txt'
    Invoke-GitAction Stage @(2)
    Wait-Rows $staged
    Invoke-GitAction Diff @(0)
    $diff = Wait-Output '\+\s*return 42;'
    if ($diff -notmatch '-\s*return 0;') { throw "Missing old diff line. $diff" }
    Write-Host '[PASS] multi-select staging, unstage and staged diff'
    foreach ($answer in 'No','Yes') {
        Invoke-GitAction Discard @(1)
        Invoke-LclAnswer $p $answer 10
        if ($answer -eq 'No') {
            Start-Sleep -Milliseconds 400
            if ([IO.File]::ReadAllText($other) -cne "changed$lf") { throw 'Discard ignored No' }
        } else {
            Wait-Rows 'M- | a.cpp; A- | new.txt'
            if ([IO.File]::ReadAllText($other) -cne "original$lf") { throw 'Discard failed' }
        }
    }
    Write-Host '[PASS] discard confirmation and refusal'
    $message = Get-Control '\|Edit\|$'
    if (!$message) { throw 'Missing commit editor' }
    [LapisIde]::SetText($message, "Second commit from Lapis$lf$lf" + 'Body line')
    Invoke-GitAction Commit
    Wait-Rows ''
    if ((Invoke-FixtureGit log -1 --format=%s) -ne 'Second commit from Lapis' -or
        (Invoke-FixtureGit show --name-only --format= HEAD) -join ',' -ne 'a.cpp,new.txt' -or
        [LapisIde]::Text($message) -ne '') { throw 'Commit validation failed' }
    Invoke-GitAction History
    [void](Wait-Output '(?s)\(HEAD -> main\) Second commit from Lapis.*[a-f0-9]{7,} First')
    Write-Host '[PASS] commit, clean status, message clearing and history'
    Invoke-IdeMenu $main '^File > Exit$'
    if (!$p.WaitForExit(5000) -or $p.ExitCode) { throw "IDE exit failed. Code $($p.ExitCode) $([LapisIde]::TopWindows($p.Id)) $([LapisIde]::Children($main))" }
} finally {
    if (!$p.HasExited) { $p.Kill() }
}
