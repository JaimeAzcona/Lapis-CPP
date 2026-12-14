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
function Wait-GitWindow([string]$caption) {
    $deadline = (Get-Date).AddSeconds(12)
    do {
        Start-Sleep -Milliseconds 140
        $window = [LapisIde]::TopWindows($p.Id) | Where-Object { $_ -match "\|$caption$" } | Select-Object -First 1
        if ($window) { return [IntPtr][long]($window -split '\|')[0] }
    } until ($p.HasExited -or (Get-Date) -gt $deadline)
    throw "No $caption dialog. $([LapisIde]::TopWindows($p.Id)) $(Get-IdeControlTexts $main 'Edit')"
}
function Get-GitField([IntPtr]$win, [string]$pattern) {
    $field = [LapisIde]::Children($win) | Where-Object { $_ -match $pattern } | Select-Object -First 1
    if (!$field) { throw "Missing $pattern. $([LapisIde]::Children($win))" }
    return [IntPtr][long]($field -split '\|')[0]
}
function Invoke-GitButton([IntPtr]$win, [string]$caption) {
    $field = Get-GitField $win "\|Button\|&?$caption$"
    [void][LapisIde]::PostMessage($field,0xf5,[IntPtr]::Zero,[IntPtr]::Zero)
}
function Set-GitInput([string]$caption, [string]$value) {
    $dialog = Wait-GitWindow $caption
    [LapisIde]::SetText((Get-GitField $dialog '\|Edit\|'), $value)
    $ok = [LapisIde]::Children($dialog) | Where-Object { $_ -match '\|Button\|(&?OK)?$' } |
        Sort-Object { [LclLayout]::Left([IntPtr][long]($_ -split '\|')[0]) } | Select-Object -First 1
    if (!$ok) { throw 'Missing branch input OK button' }
    [void][LapisIde]::PostMessage([IntPtr][long]($ok -split '\|')[0],0xf5,[IntPtr]::Zero,[IntPtr]::Zero)
}
function Invoke-BranchChoice([string]$action, [int]$row, [int]$current, [int]$count) {
    Invoke-GitAction 'Branches$'
    $win = Wait-GitWindow 'Branches'
    $list = Get-GitField $win '\|LCLListBox\|'
    $n = [LapisIde]::SendMessage($list,0x18b,[IntPtr]::Zero,[IntPtr]::Zero).ToInt32()
    $idx = [LapisIde]::SendMessage($list,0x188,[IntPtr]::Zero,[IntPtr]::Zero).ToInt32()
    if ($n -ne $count -or $idx -ne $current) { throw "Wrong branch count $n or current selection $idx" }
    [void][LapisIde]::SendMessage($list,0x186,[IntPtr]$row,[IntPtr]::Zero)
    Invoke-GitButton $win $action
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
    $viewer = Wait-GitWindow 'Diff - .*'
    $lines = Get-GitField $viewer '\|LCLListBox\|'
    if ([LapisIde]::SendMessage($lines,0x18b,[IntPtr]::Zero,[IntPtr]::Zero).ToInt32() -lt 7) {
        throw 'Diff window has too few lines'
    }
    [void][LapisIde]::PostMessage($viewer,0x10,[IntPtr]::Zero,[IntPtr]::Zero)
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
    # Only fixture branches below. "old" points at the first commit.
    Invoke-FixtureGit branch old 'HEAD^'
    Invoke-BranchChoice 'New\.\.\.' 0 0 2
    Set-GitInput 'Git' 'topic/x'
    [void](Wait-Output "Switched to a new branch 'topic/x'")
    if ((Invoke-FixtureGit branch --show-current) -ne 'topic/x') { throw 'Wrong new branch' }
    Invoke-BranchChoice 'Delete\.\.\.' 2 2 3
    [void](Wait-Output 'topic/x is the current branch')
    $original = [IO.File]::ReadAllText($source)
    [IO.File]::WriteAllText($source, "int local_edit;$lf")
    Invoke-BranchChoice Switch 1 2 3
    [void](Wait-Output 'Git failed')
    if ((Invoke-FixtureGit branch --show-current) -ne 'topic/x' -or
        [IO.File]::ReadAllText($source) -cne "int local_edit;$lf") { throw 'Conflicting switch lost data' }
    [IO.File]::WriteAllText($source, $original)
    Invoke-BranchChoice Switch 1 2 3
    [void](Wait-Output "Switched to branch 'old'")
    # Saving the open buffer must retain the checked-out version, including its LF ending.
    Invoke-IdeMenu $main '^File > Save$'
    Start-Sleep -Milliseconds 500
    if ((Invoke-FixtureGit status --porcelain) -or [IO.File]::ReadAllText($source) -cne "int main() {$lf  return 0;$lf}$lf" -or
        ([LapisIde]::TopWindows($p.Id) -match '\|Warning$')) { throw 'Open editor held stale branch text' }
    Write-Host '[PASS] current branch, creation, switch refusal, disk edits and editor reload'
    Invoke-BranchChoice 'Delete\.\.\.' 2 1 3
    Invoke-LclAnswer $p Yes 10
    [void](Wait-Output 'Git failed')
    if (!(Invoke-FixtureGit branch --list 'topic/x')) { throw 'Removed unmerged branch' }
    Invoke-BranchChoice Switch 0 1 3
    [void](Wait-Output "Switched to branch 'main'")
    Invoke-BranchChoice 'Delete\.\.\.' 2 0 3
    Invoke-LclAnswer $p No 10
    Start-Sleep -Milliseconds 350
    if (!(Invoke-FixtureGit branch --list 'topic/x')) { throw 'Deleted despite No' }
    Invoke-BranchChoice 'Delete\.\.\.' 2 0 3
    Invoke-LclAnswer $p Yes 10
    [void](Wait-Output 'Deleted branch topic/x')
    if ((Invoke-FixtureGit branch --list 'topic/x') -or (Invoke-FixtureGit status --porcelain)) {
        throw 'Merged branch delete failed or dirty tree'
    }
    Write-Host '[PASS] branch deletion checks and confirmation'
    $head = Invoke-FixtureGit rev-parse HEAD
    Invoke-GitAction 'Merge'
    $picker = Wait-GitWindow 'Merge'
    $list = Get-GitField $picker '\|LCLListBox\|'
    if ([LapisIde]::SendMessage($list,0x18b,[IntPtr]::Zero,[IntPtr]::Zero).ToInt32() -ne 1) {
        throw 'Merge picker should list old only'
    }
    Invoke-GitButton $picker 'Cancel'
    Start-Sleep -Milliseconds 350
    if ((Invoke-FixtureGit rev-parse HEAD) -ne $head) { throw 'Merge cancellation moved HEAD' }
    [IO.File]::WriteAllText($other, "stash fixture$lf")
    Invoke-GitAction 'Merge'
    [void](Wait-Output 'commit or stash uncommitted changes first')
    if ((Invoke-FixtureGit rev-parse HEAD) -ne $head -or
        [IO.File]::ReadAllText($other) -ne "stash fixture$lf") { throw 'Merge failed to protect edits' }
    Write-Host '[PASS] merge candidates, cancel and dirty-tree refusal'
    Invoke-GitAction 'Stashes$'
    $stash = Wait-GitWindow 'Stash - .*'
    Invoke-GitButton $stash 'Save\.\.\.'
    Set-GitInput 'Stash' 'stash from Lapis'
    $list = Get-GitField $stash '\|SysListView32\|'
    $deadline = (Get-Date).AddSeconds(10)
    do {
        Start-Sleep -Milliseconds 180
        $rows = @([LapisIde]::ListViewRows($list,3))
    } until ($rows.Count -or (Get-Date) -gt $deadline)
    if ($rows.Count -ne 1 -or $rows[0] -notmatch 'stash@\{0\} .*stash from Lapis' -or
        [IO.File]::ReadAllText($other) -ne "original$lf") { throw "Stash save failed. $rows" }
    Invoke-GitButton $stash 'Pop'
    $deadline = (Get-Date).AddSeconds(10)
    do {
        Start-Sleep -Milliseconds 180
        $rows = @([LapisIde]::ListViewRows($list,3))
    } until (!$rows.Count -or (Get-Date) -gt $deadline)
    if ($rows.Count -or (Invoke-FixtureGit stash list) -or
        [IO.File]::ReadAllText($other) -ne "stash fixture$lf") { throw 'Stash pop failed' }
    Invoke-GitButton $stash 'Close'
    Wait-Rows '-M | b.txt'
    Write-Host '[PASS] stash save, list, pop and refreshed working changes'
    # All remote operations are between directories beneath this test's random root.
    $origin = Join-Path $base 'local origin.git'
    & git clone --quiet --bare --no-hardlinks -- $repo $origin
    if ($LASTEXITCODE) { throw 'Could not create local bare fixture' }
    Invoke-GitAction 'Remotes$'
    $remote = Wait-GitWindow 'Remote - .*'
    Invoke-GitButton $remote 'Add\.\.\.'
    Set-GitInput 'Add remote' 'origin'
    Set-GitInput 'Remote URL' $origin
    $list = Get-GitField $remote '\|SysListView32\|'
    $deadline = (Get-Date).AddSeconds(10)
    do {
        Start-Sleep -Milliseconds 180
        $rows = @([LapisIde]::ListViewRows($list,2))
    } until ($rows.Count -or (Get-Date) -gt $deadline)
    if ($rows.Count -ne 1 -or $rows[0] -notmatch '^origin \| .*local origin\.git' -or
        (Invoke-FixtureGit remote get-url origin) -ne $origin) { throw "Invalid local remote. $rows" }
    Invoke-GitButton $remote 'Fetch'
    $deadline = (Get-Date).AddSeconds(20)
    do {
        Start-Sleep -Milliseconds 200
        $trace = (Get-IdeControlTexts $remote 'Edit') -join [Environment]::NewLine
    } until ($trace -match 'Fetch: done|Fetch failed' -or (Get-Date) -gt $deadline)
    if ($trace -notmatch 'Fetch: done' -or
        (Invoke-FixtureGit rev-parse origin/main) -ne (Invoke-FixtureGit rev-parse HEAD)) { throw "Local fetch failed. $trace" }
    # Push, pull, merge, conflict resolution and merge abort, all against the local bare
    # origin and a second local clone of it (no network).
    function Wait-Remote([IntPtr]$dialog, [string]$what) {
        $before = ([regex]::Matches(((Get-IdeControlTexts $dialog 'Edit') -join "`n"), "$what(: done| failed)")).Count
        Invoke-GitButton $dialog $what
        if ($what -eq 'Push' -and $script:publish) { Invoke-LclAnswer $p Yes 10; $script:publish = $false }
        $deadline = (Get-Date).AddSeconds(30)
        do {
            Start-Sleep -Milliseconds 200
            $trace = (Get-IdeControlTexts $dialog 'Edit') -join "`n"
            $found = [regex]::Matches($trace, "$what(: done| failed)")
        } until ($found.Count -gt $before -or $p.HasExited -or (Get-Date) -gt $deadline)
        if ($found.Count -le $before) { throw "$what did not finish. $trace" }
        return $found[$found.Count - 1].Groups[1].Value
    }
    function Get-OriginHead { & git -C $origin rev-parse main }
    $peer = Join-Path $base 'peer clone'
    function Invoke-PeerGit {
        $r = & git -C $peer @args
        if ($LASTEXITCODE) { throw "peer git $args failed" }
        return $r
    }
    function Set-PeerFile([string]$text, [string]$message) {
        [IO.File]::WriteAllText((Join-Path $peer 'c.txt'), $text)
        Invoke-PeerGit add c.txt
        Invoke-PeerGit commit -qm $message
        Invoke-PeerGit push --quiet origin main
    }
    function Invoke-MergePick {
        Invoke-GitAction 'Merge'
        $picker = Wait-GitWindow 'Merge'
        $list = Get-GitField $picker '\|LCLListBox\|'
        # Local branches, then remote ones: old, origin/main, origin/old (origin/HEAD, a symbolic ref, is left out).
        $n = [LapisIde]::SendMessage($list,0x18b,[IntPtr]::Zero,[IntPtr]::Zero).ToInt32()
        if ($n -ne 3) {
            throw "Merge picker should list old, origin/main and origin/old, not $n. $(Invoke-FixtureGit for-each-ref --format='%(refname)')"
        }
        [void][LapisIde]::SendMessage($list,0x186,[IntPtr]1,[IntPtr]::Zero)
        Invoke-GitButton $picker 'OK'
        Invoke-LclAnswer $p Yes 10   # Merge origin/main into main?
    }
    $merged = Join-Path $repo 'c.txt'
    Invoke-FixtureGit commit -qam 'Local before push'
    # The remote form was opened while main tracked nothing: Push asks to publish it.
    $script:publish = $true
    if ((Wait-Remote $remote 'Push') -ne ': done' -or (Get-OriginHead) -ne (Invoke-FixtureGit rev-parse HEAD) -or
        (Invoke-FixtureGit rev-parse --abbrev-ref '@{u}') -ne 'origin/main') { throw 'Publishing push failed' }
    Write-Host '[PASS] push publishes the branch to the local bare remote and tracks it'
    & git clone --quiet --no-hardlinks -- $origin $peer
    if ($LASTEXITCODE) { throw 'Could not clone the local origin' }
    Invoke-PeerGit config user.name 'Lapis peer'
    Invoke-PeerGit config user.email 'peer@example.invalid'
    Invoke-PeerGit config core.autocrlf false
    Set-PeerFile "peer$lf" 'Peer adds c.txt'
    if ((Wait-Remote $remote 'Pull') -ne ': done' -or (Invoke-FixtureGit rev-parse HEAD) -ne (Get-OriginHead) -or
        [IO.File]::ReadAllText($merged) -cne "peer$lf") { throw 'Fast-forward pull failed' }
    Write-Host '[PASS] pull fast-forwards to the remote branch'
    Set-PeerFile "remote change$lf" 'Peer changes c.txt'
    [IO.File]::WriteAllText($merged, "local change$lf")
    Invoke-FixtureGit commit -qam 'Local changes c.txt'
    $local = Invoke-FixtureGit rev-parse HEAD
    if ((Wait-Remote $remote 'Pull') -ne ' failed' -or (Invoke-FixtureGit rev-parse HEAD) -ne $local -or
        [IO.File]::ReadAllText($merged) -cne "local change$lf" -or (Invoke-FixtureGit status --porcelain)) {
        throw 'Pull on diverged branches changed the branch'
    }
    Write-Host '[PASS] pull refuses diverged branches without touching them'
    Invoke-GitButton $remote 'Close'
    Start-Sleep -Milliseconds 750
    $mergeHead = Join-Path $repo '.git\MERGE_HEAD'
    Invoke-MergePick
    [void](Wait-Output '(?s)Merge stopped on conflicts\..*CONFLICT \(content\)')
    Wait-Rows 'UU | c.txt'
    if (!(Test-Path $mergeHead) -or [IO.File]::ReadAllText($merged) -notmatch '<<<<<<<') { throw 'Conflict not left for editing' }
    Invoke-GitAction 'Merge'
    Invoke-LclAnswer $p No 10
    [void](Wait-Output 'the merge goes on')
    if (!(Test-Path $mergeHead)) { throw 'Declining the abort ended the merge' }
    Invoke-GitAction 'Merge'
    Invoke-LclAnswer $p Yes 10
    Wait-Rows ''
    if ((Test-Path $mergeHead) -or (Invoke-FixtureGit rev-parse HEAD) -ne $local -or
        [IO.File]::ReadAllText($merged) -cne "local change$lf") { throw 'Merge abort did not restore the branch' }
    Write-Host '[PASS] merge stops on a conflict; abort asks, and restores the branch'
    Invoke-MergePick
    [void](Wait-Output '(?s)Merge stopped on conflicts\..*CONFLICT \(content\)')
    Wait-Rows 'UU | c.txt'
    Invoke-GitAction Stage @(0)
    Invoke-LclAnswer $p No 10
    [void](Wait-Output 'Stage: cancelled')
    Wait-Rows 'UU | c.txt'
    [IO.File]::WriteAllText($merged, "resolved$lf")
    Invoke-GitAction Stage @(0)
    Wait-Rows 'M- | c.txt'
    # The commit message is prefilled from MERGE_MSG.
    Invoke-GitAction Commit
    Wait-Rows ''
    if ((Test-Path $mergeHead) -or (Invoke-FixtureGit rev-parse 'HEAD^1') -ne $local -or
        (Invoke-FixtureGit rev-parse 'HEAD^2') -ne (Invoke-FixtureGit rev-parse origin/main) -or
        (Invoke-FixtureGit log -1 --format=%s) -notmatch "^Merge (remote-tracking )?branch 'origin/main'") {
        throw "Resolved merge commit is wrong. $(Invoke-FixtureGit log -1 --format=%s)"
    }
    Invoke-GitAction 'Remotes$'
    $remote = Wait-GitWindow 'Remote - .*'
    if ((Wait-Remote $remote 'Push') -ne ': done' -or (Get-OriginHead) -ne (Invoke-FixtureGit rev-parse HEAD)) {
        throw 'Push of the merge failed'
    }
    Invoke-PeerGit pull --quiet --ff-only
    if ([IO.File]::ReadAllText((Join-Path $peer 'c.txt')) -cne "resolved$lf") { throw 'Peer did not receive the merge' }
    Write-Host '[PASS] conflict resolved, staged with a marker check, committed and pushed'
    foreach ($answer in 'No','Yes') {
        Invoke-GitButton $remote 'Remove\.\.\.'
        Invoke-LclAnswer $p $answer 10
        Start-Sleep -Milliseconds 450
        if ([bool](Invoke-FixtureGit remote) -ne ($answer -eq 'No')) { throw "Remove ignored $answer" }
    }
    Invoke-GitButton $remote 'Close'
    Start-Sleep -Milliseconds 750
    Write-Host '[PASS] add, fetch and confirmed removal of a local remote'
    Invoke-IdeMenu $main '^File > Exit$'
    if (!$p.WaitForExit(5000) -or $p.ExitCode) { throw "IDE exit failed. Code $($p.ExitCode) $([LapisIde]::TopWindows($p.Id)) $([LapisIde]::Children($main))" }
} finally {
    if (!$p.HasExited) { $p.Kill() }
}
# Git > Initialize Repository in a folder outside any repository (the ceiling stops the
# search at the fixture folder): No changes nothing; Yes creates the repository and adds the
# personal session files to the existing .gitignore; a second run reports the repository.
$fresh = Join-Path $base 'new project'
[void][IO.Directory]::CreateDirectory($fresh)
$freshSource = Join-Path $fresh 'main.cpp'
[IO.File]::WriteAllText($freshSource, "int main() { return 0; }$lf")
[IO.File]::WriteAllText((Join-Path $fresh '.gitignore'), 'build/')
$env:GIT_CEILING_DIRECTORIES = $base
$p = Start-Process $Exe -ArgumentList ('-c "' + $base + '" "' + $freshSource + '"') -WindowStyle Hidden -WorkingDirectory $base -PassThru
try {
    $deadline = (Get-Date).AddSeconds(15)
    do {
        Start-Sleep -Milliseconds 200
        $window = [LapisIde]::TopWindows($p.Id) | Where-Object { $_ -match '\|Window\|.*main\.cpp - Lapis' } | Select-Object -First 1
    } until ($window -or $p.HasExited -or (Get-Date) -gt $deadline)
    if (!$window) { throw "No IDE window for the new folder. $([LapisIde]::TopWindows($p.Id))" }
    $main = [IntPtr][long]($window -split '\|')[0]
    Invoke-IdeMenu $main '^Git > Initialize Repository'
    Invoke-LclAnswer $p 'No' 10
    Start-Sleep -Milliseconds 500
    if (Test-Path (Join-Path $fresh '.git')) { throw 'Initialize Repository ignored No' }
    Invoke-IdeMenu $main '^Git > Initialize Repository'
    Invoke-LclAnswer $p 'Yes' 10
    $deadline = (Get-Date).AddSeconds(10)
    while (!(Test-Path (Join-Path $fresh '.git\HEAD')) -and (Get-Date) -lt $deadline) { Start-Sleep -Milliseconds 200 }
    Start-Sleep -Milliseconds 500
    $ignore = [IO.File]::ReadAllText((Join-Path $fresh '.gitignore'))
    $wanted = "build/`r`n`r`n# Lapis++ personal session files`r`n*.layout`r`n"
    if ($ignore -cne $wanted) { throw "Unexpected .gitignore: $ignore" }
    [IO.File]::WriteAllText((Join-Path $fresh 'main.layout'), "[Editors]$lf")
    & git -C $fresh check-ignore -q main.cpp
    if (!$LASTEXITCODE) { throw 'The source file is ignored' }
    & git -C $fresh check-ignore -q main.layout
    if ($LASTEXITCODE) { throw 'The project layout is not ignored' }
    Invoke-IdeMenu $main '^Git > Initialize Repository'
    Invoke-LclAnswer $p 'OK' 10
    Start-Sleep -Milliseconds 300
    if ([IO.File]::ReadAllText((Join-Path $fresh '.gitignore')) -cne $wanted) { throw 'A second run changed .gitignore' }
    Write-Host '[PASS] initialize repository: confirmation, .gitignore keeps its lines and ignores personal session files'
    Invoke-IdeMenu $main '^File > Exit$'
    if (!$p.WaitForExit(5000) -or $p.ExitCode) { throw "IDE exit failed. $([LapisIde]::TopWindows($p.Id))" }
} finally {
    if (!$p.HasExited) { $p.Kill() }
    $env:GIT_CEILING_DIRECTORIES = $null
}