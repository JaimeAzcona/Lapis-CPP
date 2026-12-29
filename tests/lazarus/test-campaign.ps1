# Tests qualify-isolation.ps1 itself: order, records, failures, interruption, sleep,
# battery, other work and changed programs. The script is the real one, in a small repository of
# its own whose steps only write files. Measures nothing, opens no window and writes
# only below third_party/out. About five minutes. Exit code 0: everything passed.
#   powershell -File tests/lazarus/test-campaign.ps1 [-Keep]
param([switch]$Keep)
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot | Split-Path -Parent
# The blank is part of the test.
$place = "$root\third_party\out\campaign test\$(Get-Date -Format yyyyMMdd-HHmmss)-$PID"
$repo = "$place\repo one"; $here = "$repo\tests\lazarus"; $third = "$repo\third_party"
$utf8 = New-Object Text.UTF8Encoding $false
$script:passed = 0; $script:failed = 0
function Check([bool]$Ok, [string]$What) {
    if ($Ok) { $script:passed++; "  pass $What" } else { $script:failed++; "  FAIL $What" }
}
function Save([string]$Path, [string]$Text) {
    [void][IO.Directory]::CreateDirectory((Split-Path $Path))
    [IO.File]::WriteAllText($Path, $Text, $utf8)
}
# Also while a campaign writes the file.
function Read-Shared([string]$Path) {
    $file = [IO.File]::Open($Path, 'Open', 'Read', 'ReadWrite')
    try { (New-Object IO.StreamReader $file).ReadToEnd() } finally { $file.Close() }
}
function Edit([string]$Path, [string]$Old, [string]$New) {
    $text = [IO.File]::ReadAllText($Path)
    if (($text.Length - $text.Replace($Old, '').Length) -ne $Old.Length) { throw "Not once in ${Path}: $Old" }
    Save $Path $text.Replace($Old, $New)
}
function Invoke-Git { & git -C $repo -c core.autocrlf=false -c user.name=test -c user.email=test@localhost @args; if ($LASTEXITCODE) { throw "git $args" } }

# The steps of the simulation. Files in the folder switch steer them.
$fake = @'
$o = @{}; $flags = @()
for ($i = 0; $i -lt $args.Count; $i++) {
    if ($args[$i] -match '^-[A-Z]') {
        $n = $args[$i].Substring(1)
        if ($i + 1 -lt $args.Count -and "$($args[$i + 1])" -notmatch '^-[A-Z]') { $o[$n] = $args[++$i] } else { $flags += $n }
    }
}
$root = Split-Path -Parent $PSScriptRoot | Split-Path -Parent
$switch = "$root\third_party\switch"; $dir = $o.OutputDir
function Test-Switch([string]$Name) { Test-Path -LiteralPath "$switch\$Name" }
if ($flags -contains 'Build') {
    $build = $o.BuildName
    if ($build -cnotmatch '^IsolationGate-[0-9a-f]{32}$') { 'no isolated build name'; exit 1 }
    foreach ($n in $(if ($flags -contains 'TickSteps') { "${build}Steps-candidate" } else { "$build-m7","$build-candidate" })) {
        New-Item -ItemType Directory -Force "$root\third_party\out\$n" | Out-Null
        [IO.File]::WriteAllText("$root\third_party\out\$n\IsolationBench.exe", $n)
    }
    exit 0
}
if ($flags -contains 'SelfTest') { exit 0 }
if ($flags -contains 'Trace') {
    foreach ($n in 'm7','off','graph') {
        [IO.File]::WriteAllText("$dir\trace-$n.txt", 'same')
        [IO.File]::WriteAllText("$dir\trace-$n.log", 'DONE')
    }
    exit 0
}
if ($flags -contains 'Report') {
    $n = @(Get-ChildItem -LiteralPath $dir -Filter 'report*.md').Count
    [IO.File]::WriteAllText("$dir\report$(if ($n) { "-$($n + 1)" }).md", 'judged')
    exit [int][IO.File]::ReadAllText("$switch\result")
}
$name = (@($flags + $o.Live + $o.Round | Where-Object { $_ }) -join '-') + $(if ($o.Scenarios) { '-methods' })
$run = [guid]::NewGuid().ToString('N')
[void][IO.Directory]::CreateDirectory("$dir\cfg-$run")
[IO.File]::WriteAllText("$dir\cfg-$run\settings", 'x')
"ran $name with $($o.Manifest) $($o.Node)"
$bad = 0
foreach ($v in 'm7','candidate') {
$base = "$dir\$name-$v-$run"
[IO.File]::WriteAllText("$base.json", '{"status":"started"}')
[IO.File]::WriteAllText("$base.csv", $run)
while (Test-Switch 'wait') { Start-Sleep -Milliseconds 100 }
if (Test-Switch 'unplug') { [IO.File]::WriteAllText("$switch\battery", ''); Remove-Item "$switch\unplug" }
if (Test-Switch 'edit') { [IO.File]::AppendAllText("$root\Source\Main.pas", 'x'); Remove-Item "$switch\edit" }
if ((Test-Switch 'leave') -and [IO.File]::ReadAllText("$switch\leave") -eq $name) { Remove-Item "$switch\leave"; [void][Diagnostics.Process]::Start("$root\third_party\work\LapisSimulatedWork.exe") }
$said = if (Test-Switch 'fail') { [IO.File]::ReadAllLines("$switch\fail") | Where-Object { $_.Split('|')[0] -eq $name } }
$status = 'complete'; $log = 'DONE'
if ($said -and $v -eq 'candidate') { $bad = 1; $status = 'failed'; $log = "rows 3`n$("$said".Split('|')[1])" }
[IO.File]::WriteAllText("$base.log", $log)
$hash = @{}; foreach ($n in 'csv','log') { $hash[$n] = (Get-FileHash -LiteralPath "$base.$n").Hash }
[IO.File]::WriteAllText("$base.json", (ConvertTo-Json @{ status = $status; exit = $bad; csv = $hash.csv; log = $hash.log }))
}
while ((Test-Switch 'hold') -and $name -eq [IO.File]::ReadAllText("$switch\hold")) { Start-Sleep -Milliseconds 50 }
exit $bad
'@
$fakeFiles = @'
[CmdletBinding()] # refuses arguments that the real one does not know
param([string]$OutputDir, [string]$BuildDir, [string]$PythonTools, [string]$Manifest, [switch]$SelfTest, [switch]$Build, [switch]$Run, [switch]$Report,
    [string]$Kinds, [string]$Scenarios, [int]$Rounds, [int]$Attempts)
if (!(Test-Path "$PythonTools\package\langserver.index.js")) { 'no kit'; exit 1 }
if (($Run -or $Report) -and (!$Manifest -or !(Test-Path -LiteralPath $Manifest))) { 'no campaign manifest'; exit 1 }
if ($Build -and $SelfTest) {
    if (Test-Path $BuildDir) { 'an old build'; exit 1 }
    foreach ($n in 'm7','candidate') { New-Item -ItemType Directory -Force "$BuildDir\$n" | Out-Null; [IO.File]::WriteAllText("$BuildDir\$n\FileLoadBench.exe", $n) }
}
New-Item -ItemType Directory -Force $OutputDir | Out-Null
if ($Run) { foreach ($n in 'json','manifest.json','writer.log') { [IO.File]::WriteAllText("$OutputDir\$Kinds-$Scenarios-off-r1.$n", "$Kinds$n") }; "ran $Rounds $Attempts" }
if ($Report) { "$(@(Get-ChildItem $OutputDir -Filter '*-r1.json').Count) results"; 'ACCEPTED' }
'@
function New-Repository {
    foreach ($file in 'qualify-isolation.ps1','CampaignTools.cs','HiddenDesktop.cs','report_isolation.py') {
        [void][IO.Directory]::CreateDirectory($here); Copy-Item "$PSScriptRoot\$file" "$here\$file"
    }
    Save "$here\measure-isolation.ps1" $fake
    Save "$here\measure-files.ps1" $fakeFiles
    # The real campaign wants the log of each of them.
    $suites = 'Isolation Core IDE editor documents spider-host spider-python language-guards test-python test-recovery test-diagnostics test-spider-debug test-ide-views locations file-watch transport methods pyright-pauses campaign verify-preparation verify-relationships verify-native-delivery native-evidence qualify-passive qualification-plan verify-gates native-scopes native-gates planned-arms'
    Save "$here\test-all.sh" "[ -f third_party/switch/regressions ] && { echo SOMETHING FAILED; exit 1; }`nmkdir -p third_party/out/`$1`nfor n in $suites; do echo pass > third_party/out/`$1/`$n.log; done`necho ALL PASSED`n"
    Save "$here\collect-gate-artifacts.ps1" 'param([string]$Preparation, [string]$Hidden) if (!(Test-Path -LiteralPath "$Preparation\regressions\Core.log")) { exit 1 }'
    Save "$here\verify_preparation.py" '# has tests of its own'
    Save "$repo\scripts\build.ps1" '# nothing'
    Save "$repo\Source\Main.pas" 'the control'
    Save "$repo\.gitignore" "third_party/`n"
    Invoke-Git init -q .
    Invoke-Git add Source .gitignore
    Invoke-Git commit -q -m control
    $control = "$(Invoke-Git rev-parse HEAD)"
    # The only changes to the script: names, so that a real campaign and real work do
    # not count here, and a power supply that the test can switch.
    Edit "$here\qualify-isolation.ps1" '789d3fd42bfc70ac84bda1b60e3cabbe1b90f649' $control
    Edit "$here\qualify-isolation.ps1" 'Local\LapisIsolationCampaign' "Local\LapisCampaignTest$PID"
    Edit "$here\qualify-isolation.ps1" "'IsolationBench','EditorTests','TransportTests','MethodTests','PyrightPauseTests','FileLoadBench','clangd','fpc','ppcx64'" "'LapisSimulatedWork'"
    Edit "$here\qualify-isolation.ps1" "'langserver|report_isolation|qualification[\\/]'" "'LapisSimulatedWork'"
    Edit "$here\qualify-isolation.ps1" '$other = [LapisCampaign]::OtherLoad' "`$other = if ((Test-Path -LiteralPath '$third\switch\load') -and `$Step.name -match [IO.File]::ReadAllText('$third\switch\load')) { 85 } else { 1.5 }"
    Edit "$here\qualify-isolation.ps1" '$patience = 600' '$patience = 20'
    Edit "$here\CampaignTools.cs" 'public static bool OnMains() {' "public static bool OnMains() { return !File.Exists(@`"$third\switch\battery`"); } static bool Real() {"
    Edit "$here\CampaignTools.cs" 'public static uint SleepsAfter() {' "public static uint SleepsAfter() { return File.Exists(@`"$third\switch\sleeps`") ? 1800u : 0; } static uint RealSleep() {"
    Save "$repo\Source\Main.pas" 'the candidate'
    Invoke-Git add -A
    Invoke-Git commit -q -m candidate
    # Programs that tell a version.
    [void][IO.Directory]::CreateDirectory("$third\switch"); Save "$third\switch\result" '0'
    Add-Type -TypeDefinition 'static class P { static void Main() { System.Console.WriteLine("fake 1.2.3"); } }' -OutputAssembly "$place\fake.exe" -OutputType ConsoleApplication
    [void][IO.Directory]::CreateDirectory("$third\work")
    Add-Type -TypeDefinition 'static class W { static void Main() { System.Threading.Thread.Sleep(120000); } }' -OutputAssembly "$third\work\LapisSimulatedWork.exe" -OutputType ConsoleApplication
    foreach ($exe in 'lazarus\sdk\{app}\fpc\3.2.2\bin\x86_64-win64\fpc.exe','toolchains\llvm-mingw\bin\clangd.exe','kit here\node.exe') {
        [void][IO.Directory]::CreateDirectory((Split-Path "$third\$exe")); Copy-Item "$place\fake.exe" "$third\$exe"
    }
    Save "$third\kit here\package\package.json" '{"version":"1.1.1"}'
    Save "$third\kit here\package\langserver.index.js" '// nothing'
    [void][IO.Directory]::CreateDirectory("$third\out")
}
$servers = @('-Node',"$third\kit here\node.exe",'-Pyright',"$third\kit here\package\langserver.index.js")
function Start-Campaign([string]$Folder, [string[]]$More) {
    $list = @('-NoProfile','-ExecutionPolicy','Bypass','-File',"$here\qualify-isolation.ps1",'-OutputDir',"$place\$Folder") + $More
    $line = ($list | ForEach-Object { if ($_ -match '\s') { "`"$_`"" } else { $_ } }) -join ' '
    $p = Start-Process "$PSHOME\powershell.exe" $line -PassThru -NoNewWindow -RedirectStandardOutput "$place\$($Folder -replace "\W").out" -RedirectStandardError "$place\$($Folder -replace "\W").err"
    $null = $p.Handle # Windows PowerShell 5.1 reports ExitCode only with a cached handle
    $p
}
function Invoke-Campaign([string]$Folder, [string[]]$More) {
    $p = Start-Campaign $Folder $More
    if (!$p.WaitForExit(900000)) { $p.Kill(); throw 'The campaign does not end' }
    $p.WaitForExit()
    [pscustomobject]@{ code = $p.ExitCode; text = (Read-Shared "$place\$($Folder -replace "\W").out") + (Read-Shared "$place\$($Folder -replace "\W").err").Replace("`r`n", '') }
}
function Set-Switch([string]$Name, [string]$Text = '') { Save "$third\switch\$Name" $Text }
function Clear-Switch([string]$Name) { Remove-Item -LiteralPath "$third\switch\$Name" -ErrorAction SilentlyContinue }
function Get-Records([string]$Folder) {
    foreach ($line in (Read-Shared "$place\$Folder\steps.jsonl").Split("`n")) { if ($line) { try { ConvertFrom-Json $line } catch { [pscustomobject]@{ event = 'torn' } } } }
}
# Every file with its content, without those of the campaign itself.
function Get-State([string]$Folder) {
    @(Get-ChildItem -LiteralPath "$place\$Folder" -Recurse -File | Where-Object FullName -notmatch '\\(aside|cfg-[^\\]*)\\|progress\.txt|steps\.jsonl' |
        ForEach-Object { "$($_.FullName) $((Get-FileHash -LiteralPath $_.FullName).Hash)" })
}
function Test-Kept([string[]]$Before, [string[]]$After) { !@($Before | Where-Object { $After -notcontains $_ }) }
function Wait-Step([string]$Folder, [int]$Step) {
    # The step has written its first file.
    $end = (Get-Date).AddSeconds(120)
    while ((Get-Date) -lt $end) {
        if ((Test-Path "$place\$Folder\steps.jsonl") -and (Test-Path "$place\$Folder\logs\$Step-*.log") -and
            (Read-Shared (Get-Item "$place\$Folder\logs\$Step-*.log").FullName) -match 'ran ') { return }
        Start-Sleep -Milliseconds 100
    }
    throw "Step $Step does not begin"
}
function Get-Names([string]$Folder) { @(Get-Records $Folder | Where-Object { $_.event -eq 'end' -and $_.valid } | ForEach-Object name) }

New-Repository
try {
    $planned = @(Invoke-Campaign 'unused' @('-List')).text -split "`r?`n" | Where-Object { $_ }
    Check ($planned.Count -eq 42 -and $planned[-1] -match '^41 report' -and @($planned -match ' (form|files)-').Count -eq 0 -and @($planned -match ' peer-\d+ ').Count -eq 3 -and @($planned -match ' live-').Count -eq 33) 'the plan has 3 rounds of the peer and of each live lane'
    $planned = @(Invoke-Campaign 'unused' @('-List','-Files')).text -split "`r?`n" | Where-Object { $_ }
    Check ($planned.Count -eq 19 -and $planned[-1] -match '^18 report' -and @($planned -match ' form-(cpp|py)-\w+ .*-Rounds 3 -Attempts 35').Count -eq 4 -and
        @($planned -match ' files-(cpp|py)-\w+ .*-Rounds 4 -Attempts 25').Count -eq 12 -and @($planned -match ' (peer|live|dialog)-').Count -eq 0) 'the campaign for changed files is another one'

    $r = Invoke-Campaign 'one' ($servers + '-Trial')
    $names = Get-Names 'one'; $all = $names.Count
    Check ($r.code -eq 0 -and $all -eq 18 -and $names[0] -eq 'preparation' -and $names[-1] -eq 'report') 'a whole campaign runs in order'
    $records = @(Get-Records 'one'); $plan = [IO.File]::ReadAllText("$place\one\plan.json") | ConvertFrom-Json
    $m = [IO.File]::ReadAllText("$place\one\manifest.json") | ConvertFrom-Json
    Check ($m.regressions.result -eq 'ALL PASSED' -and $m.servers.clangd.version -eq '1.2.3' -and $m.benches.m7 -and $m.benches.'candidate-steps') 'the manifest names programs and regressions'
    $loose = @(Get-State 'one' | Where-Object { $_ -notmatch 'plan\.json|(?<!\.)manifest\.json|m7\.zip' })
    $noted = ($records | Where-Object event -eq 'end' | ForEach-Object { $_.files.PSObject.Properties } | Measure-Object).Count
    Check ($loose.Count -eq $noted) "every file belongs to a step ($($loose.Count) and $noted)"
    Check ((Get-Content "$place\one\logs\4-live-py-0-1.log" -Raw) -match 'kit here') 'the paths of the servers arrive whole'

    $first = [IO.File]::ReadAllText("$place\one\manifest.json") | ConvertFrom-Json
    Check ($first.plan -eq (Get-FileHash "$place\one\plan.json").Hash -and $plan.others_most -eq 10 -and
        ($plan.files.order | ForEach-Object { $_ -join ' ' }) -join '|' -eq 'm7 m7-told off candidate|m7-told off candidate m7|off candidate m7 m7-told|candidate m7 m7-told off') 'the manifest names the plan, and the plan the order of the rounds'
    $before = Get-State 'one'
    Set-Switch 'result' '4'
    $r = Invoke-Campaign 'one' $servers
    Check ($r.code -eq 4 -and $r.text -match 'All 17 steps have ended' -and (Test-Kept $before (Get-State 'one')) -and
        (Test-Path "$place\one\report-2.md") -and (Get-Names 'one').Count -eq $all) 'a finished campaign is judged again and nothing else runs'
    $r = Invoke-Campaign 'one' @('-Repeat','ticks')
    Check ($r.code -eq 1 -and $r.text -match 'There is no lane ticks') 'only lanes can be repeated'
    Set-Switch 'result' '3'
    $r = Invoke-Campaign 'one' @('-Repeat','live-cpp-0')
    $names = Get-Names 'one'; $plan = [IO.File]::ReadAllText("$place\one\plan.json") | ConvertFrom-Json
    Check ($r.code -eq 3 -and $names.Count -eq $all + 19 -and $names[-1] -eq 'report-2' -and $names[-2] -eq 'live-cpp-0-methods-10') 'more rounds of one lane, and a result of 3'
    Check ($plan.lanes.'live-cpp-0'.rounds -eq 10 -and $plan.lanes.'live-cpp-0'.first -eq 1 -and $plan.lanes.'live-c-0'.rounds -eq 1) 'the plan keeps the number of the first rounds'
    Check ((Get-FileHash "$place\one\plan-first.json").Hash -eq $first.plan) 'the plan of the beginning stays'
    Check (Test-Kept $before.Where({ $_ -notmatch 'plan\.json' }) (Get-State 'one')) 'the first rounds and their report stay'
    Check ((Invoke-Campaign 'one' @('-Repeat','live-cpp-0')).text -match 'has all 10 rounds') 'no more than 10 rounds'
    $r = Invoke-Campaign 'one' @('-Repeat','peer')
    $names = Get-Names 'one'
    Check ($r.code -eq 3 -and $names.Count -eq $all + 29 -and $names[-1] -eq 'report-3' -and $names[-2] -eq 'peer-10') 'the test peer can be repeated, too'

    # Two campaigns with one preparation
    Set-Switch 'result' '0'
    $oldControl = "$third\out\m7-control\keep.txt"
    $oldFileBuild = "$third\out\FileLoadGate\keep.txt"
    $oldIsolation = "$third\out\IsolationGate-candidate\IsolationBench.exe"
    Save $oldControl 'existing control'
    Save $oldFileBuild 'existing file build'
    Save $oldIsolation 'existing isolation build'
    $r = Invoke-Campaign 'prepared' ($servers + '-Prepare')
    Check ($r.code -eq 0 -and "$(Get-Names 'prepared')" -eq 'preparation') 'a preparation alone'
    Check ([IO.File]::ReadAllText($oldControl) -eq 'existing control' -and
        [IO.File]::ReadAllText($oldFileBuild) -eq 'existing file build' -and
        [IO.File]::ReadAllText($oldIsolation) -eq 'existing isolation build') 'preparation leaves existing build folders intact'
    Set-Switch 'regressions' # they would fail now
    $r = Invoke-Campaign 'files' @('-After',"$place\prepared",'-Files','-Trial')
    $names = Get-Names 'files'; $m = [IO.File]::ReadAllText("$place\files\manifest.json") | ConvertFrom-Json
    $log = Get-Content -LiteralPath (Get-Item "$place\files\logs\*-files-report.log").FullName -Raw
    Check ($r.code -eq 0 -and $names.Count -eq 19 -and $log -match '12 results' -and $names[-2] -eq 'files-report' -and $m.benches.'files-candidate') 'changed files are measured and checked in a campaign of their own'
    $from = [IO.File]::ReadAllText("$place\prepared\manifest.json") | ConvertFrom-Json
    Check ($m.after -eq (Get-FileHash "$place\prepared\manifest.json").Hash -and $m.build_slot -eq $from.build_slot -and
        (ConvertTo-Json $m.regressions -Depth 5) -eq (ConvertTo-Json $from.regressions -Depth 5) -and
        $m.regressions.benches.m7 -eq $m.benches.m7 -and $m.regressions.servers.pyright -eq $m.servers.pyright.hash) 'it names the regressions and what they belong to'
    $slot = $from.build_slot
    Check ((Get-FileHash -LiteralPath "$third\out\IsolationGate-$slot-candidate\IsolationBench.exe").Hash -eq $m.benches.candidate -and
           (Get-FileHash -LiteralPath "$third\out\IsolationGate-${slot}Steps-candidate\IsolationBench.exe").Hash -eq $m.benches.'candidate-steps') 'the campaign reuses its own main programs'
    Clear-Switch 'regressions'
    $later = Invoke-Campaign 'later-preparation' ($servers + '-Prepare')
    $laterManifest = [IO.File]::ReadAllText("$place\later-preparation\manifest.json") | ConvertFrom-Json
    Check ($later.code -eq 0 -and $laterManifest.build_slot -ne $slot -and
        (Get-FileHash -LiteralPath "$third\out\IsolationGate-$slot-candidate\IsolationBench.exe").Hash -eq $from.benches.candidate -and
        (Get-FileHash -LiteralPath "$third\out\qualification-build-$slot\FileLoadGate\m7\FileLoadBench.exe").Hash -eq $from.benches.'files-m7') 'another preparation leaves these campaign programs usable'
    Set-Switch 'regressions'
    Check ((Invoke-Campaign 'no-hashes' @('-After',"$place\prepared")).text -match 'Supply independently recorded') 'no real campaign without the hashes of its preparation'
    $prepLog = "$place\prepared\logs\0-regressions.log"
    $prepText = [IO.File]::ReadAllText($prepLog)
    Save $prepLog ("FAIL a regression" + [Environment]::NewLine + $prepText)
    Check ((Invoke-Campaign 'tampered-prep' @('-After',"$place\prepared",'-Trial')).text -match '0-regressions.log is missing, changed or absent') 'no preparation with a changed regression log'
    Save $prepLog $prepText
    $prepTrace = "$place\prepared\trace-off.txt"
    $traceText = [IO.File]::ReadAllText($prepTrace)
    Save $prepTrace 'another trace'
    Check ((Invoke-Campaign 'tampered-trace' @('-After',"$place\prepared",'-Trial')).text -match 'trace-off.txt is missing, changed or absent') 'no preparation with a changed trace'
    Save $prepTrace $traceText
    $prepCommit = "$(Invoke-Git rev-parse HEAD)"
    Invoke-Git commit -q --allow-empty -m 'same trees, different commit'
    Check ((Invoke-Campaign 'wrong-commit' @('-After',"$place\prepared",'-Trial')).text -match 'another commit') 'no preparation from a different commit with the same trees'
    Invoke-Git switch -q --detach $prepCommit
    $r = Invoke-Campaign 'one' @('-With',"$place\files")
    Check ($r.code -eq 1 -and (Get-Content "$place\one\overall.md" -Raw) -match '# Overall verdict\s+(?s:.*)Result 1: the main campaign ended with 1, the one for changed files with 1') 'the overall verdict judges both folders'
    Check ((Invoke-Campaign 'files' @('-Repeat','peer')).text -match 'Only lanes of the main campaign') 'no more rounds for changed files'
    $file = "$third\out\IsolationGate-$slot-candidate\IsolationBench.exe"; $old = [IO.File]::ReadAllBytes($file)
    [IO.File]::WriteAllBytes($file, $old + [byte]32)
    Check ((Invoke-Campaign 'other' @('-After',"$place\prepared",'-Trial')).text -match 'Another program') 'no preparation of other programs'
    [IO.File]::WriteAllBytes($file, $old)
    Check ((Invoke-Campaign 'other2' @('-After',$place)).text -match 'No complete preparation') 'nor one that did not end'
    Clear-Switch 'regressions'; Set-Switch 'result' '3'

    # Other work beside a step excuses a failure only if timing alone failed it, and at most twice.
    # peer-1 leaves a process, live-py-0-1 has a wrong answer, live-cpp-1-1 too few overlaps.
    Set-Switch 'load' '^(peer-1|live-py-0-1|live-cpp-1-1)$'; Set-Switch 'leave' 'Peer-1'
    Set-Switch 'fail' "py-1|FAIL hover shows area`nIndex-cpp-1|FAIL insufficient overlap outline hover: 1 of 40 in 1280 tries"
    $null = Invoke-Campaign 'eight' ($servers + '-Trial')
    $ends = @(Get-Records 'eight' | Where-Object event -eq 'end')
    $step = @($ends | Where-Object name -eq 'live-py-0-1')
    Check ($step.Count -eq 1 -and $step[0].valid -and $step[0].exit -eq 1 -and $step[0].why -match '85%') 'a wrong answer beside other work counts and is not repeated'
    $step = @($ends | Where-Object name -eq 'live-cpp-1-1')
    Check ($step.Count -eq 3 -and !$step[0].valid -and !$step[1].valid -and $step[2].valid -and !($step | Where-Object exit -ne 1)) 'too few overlaps beside other work are repeated twice, then they count'
    $left = @($ends | Where-Object { $_.left_running -ge 1 })
    Check ($left.Count -eq 1 -and $left[0].valid -and $left[0].left_names -match 'LapisSimulatedWork \d+') 'a step that leaves a process counts, and the process is named'
    Check ((Get-Names 'eight').Count -eq $all) 'the other steps run'
    Clear-Switch 'load'; Clear-Switch 'fail'

    # An attempt that was cut off after its last receipt counts by it.
    foreach ($case in 0,1) {
        Set-Switch 'hold' 'Peer-1'; if ($case) { Set-Switch 'fail' 'Peer-1|FAIL hover shows area' }
        $p = Start-Campaign "held$case" ($servers + '-Trial')
        while (@(Get-ChildItem "$place\held$case" -Filter 'Peer-1-candidate-*.log' -ErrorAction SilentlyContinue).Count -eq 0) { Start-Sleep -Milliseconds 50 }
        Start-Sleep 1; $p.Kill(); $p.WaitForExit(); Start-Sleep 1
        Clear-Switch 'hold'; if ($case) { Clear-Switch 'fail' }
        $r = Invoke-Campaign "held$case" @('-Continue')
        $step = @(Get-Records "held$case" | Where-Object { $_.event -eq 'end' -and $_.name -eq 'peer-1' })
        Check ($step.Count -eq 1 -and $step[0].by -eq 'receipts' -and $step[0].exit -eq $case -and (Get-Names "held$case").Count -eq $all -and
            !(Test-Path "$place\held$case\aside")) "a step that was cut off after its receipts counts by them, exit code $case"
    }

    # A step that fails is evidence. A loss of power may cut off the last record.
    Set-Switch 'fail' 'Peer-1'; Set-Switch 'wait'
    $p = Start-Campaign 'two' ($servers + '-Trial')
    Wait-Step 'two' 1
    $second = Invoke-Campaign 'three' ($servers + '-Trial')
    Check ($second.code -eq 1 -and $second.text -match 'Another campaign') 'no second campaign beside the first'
    Clear-Switch 'wait'
    while (@(Get-Records 'two' | Where-Object { $_.event -eq 'end' }).Count -lt 6) { Start-Sleep -Milliseconds 50 }
    Set-Switch 'wait'
    $step = @(Get-Records 'two')[-1]
    if ($step.event -ne 'begin') { Start-Sleep 2; $step = @(Get-Records 'two')[-1] }
    Wait-Step 'two' $step.step
    $children = @(Get-CimInstance Win32_Process -Filter "ParentProcessId=$($p.Id)" | Where-Object Name -eq 'powershell.exe')
    $p.Kill(); $p.WaitForExit()
    Start-Sleep 1
    Check ($children.Count -eq 1 -and !(Get-Process -Id $children[0].ProcessId -ErrorAction SilentlyContinue)) 'a step ends with its campaign'
    Clear-Switch 'wait'
    [IO.File]::AppendAllText("$place\two\steps.jsonl", '{"event":"en')
    $before = Get-State 'two'
    $r = Invoke-Campaign 'two' $servers
    Check ($r.code -eq 2 -and $r.text -match "Step $($step.step) of 17" -and !(Compare-Object $before (Get-State 'two'))) 'without -Continue an interrupted campaign only tells its next step'
    $r = Invoke-Campaign 'two' @('-Repeat','live-cpp-0')
    Check ($r.code -eq 1 -and $r.text -match 'Finish the campaign first') 'no repeat before the end'
    $r = Invoke-Campaign 'two' @('-Continue')
    $records = @(Get-Records 'two'); $names = Get-Names 'two'
    Check ($r.code -eq 3 -and $names.Count -eq $all -and @($names | Select-Object -Unique).Count -eq $all) 'going on runs the rest, each step once'
    $aside = @($records | Where-Object event -eq 'aside')
    Check ($aside.Count -eq 1 -and $aside[0].count -eq 3 -and $aside[0].files.PSObject.Properties.Name.Count -eq 3 -and @(Get-ChildItem "$place\two\aside" -Recurse -Filter '*.csv').Count -eq 1) 'only what the cut off step had left is set aside'
    Check (@($records | Where-Object event -eq 'torn').Count -eq 1) 'a torn record harms no other'
    $peer = @($records | Where-Object { $_.event -eq 'end' -and $_.name -eq 'peer-1' })
    Check ($peer.Count -eq 1 -and $peer[0].exit -eq 1 -and $names[-1] -eq 'report') 'a failed step is recorded, not repeated, and the next ones run'
    $kept = @($records | Where-Object { $_.event -eq 'end' -and $_.valid } | ForEach-Object { $_.files.PSObject.Properties } |
        Where-Object { !(Test-Path -LiteralPath "$place\two\$($_.Name)") -or (Get-FileHash -LiteralPath "$place\two\$($_.Name)").Hash -ne $_.Value })
    Check (!$kept) 'the files of all steps are unchanged at the end'
    Clear-Switch 'fail'

    # Power
    Set-Switch 'battery'
    $r = Invoke-Campaign 'four' ($servers + '-Trial')
    Check ($r.code -eq 1 -and $r.text -match 'on battery' -and !(Test-Path "$place\four")) 'no start on battery'
    Clear-Switch 'battery'; Set-Switch 'sleeps'
    $r = Invoke-Campaign 'four' ($servers + '-Trial')
    Check ($r.code -eq 1 -and $r.text -match 'sleeps after 30 minutes') 'no start on a machine that will sleep'
    Clear-Switch 'sleeps'
    Set-Switch 'regressions'
    $r = Invoke-Campaign 'four' ($servers + '-Trial')
    Check ($r.code -eq 1 -and $r.text -match 'regressions failed' -and !(Test-Path "$place\four\manifest.json")) 'no campaign without its regressions'
    Clear-Switch 'regressions'; Set-Switch 'unplug'
    $r = Invoke-Campaign 'four' ($servers + '-Trial')
    $records = @(Get-Records 'four')
    Check (@(Get-ChildItem $place -Directory -Filter 'four-unprepared-*').Count -eq 1) 'a preparation that failed is kept beside the new one'
    Check ($r.code -eq 1 -and $r.text -match 'on battery' -and !$records[-2].valid -and $records[-2].why -match 'power source' -and $records[-1].event -eq 'aside') 'a step whose power source changed does not count'
    Clear-Switch 'battery'
    $r = Invoke-Campaign 'four' @('-Continue')
    $spoilt = @(Get-Records 'four' | Where-Object { $_.event -eq 'end' -and $_.step -eq 1 })
    Check ($r.code -eq 3 -and $spoilt.Count -eq 2 -and $spoilt[1].valid -and (Get-Names 'four').Count -eq $all) 'it runs again'

    # Changed programs and sources
    $slot = ([IO.File]::ReadAllText("$place\four\manifest.json") | ConvertFrom-Json).build_slot
    foreach ($file in "$third\out\IsolationGate-$slot-candidate\IsolationBench.exe","$third\toolchains\llvm-mingw\bin\clangd.exe",
            "$third\out\qualification-build-$slot\FileLoadGate\m7\FileLoadBench.exe","$third\kit here\package\package.json") {
        $old = [IO.File]::ReadAllBytes($file)
        [IO.File]::WriteAllBytes($file, $old + [byte]32)
        $r = Invoke-Campaign 'four' @('-Repeat','live-c-0')
        Check ($r.code -eq 1 -and $r.text -match 'Another') "no going on with another $(Split-Path -Leaf $file)"
        [IO.File]::WriteAllBytes($file, $old)
    }
    Save "$repo\Source\Main.pas" 'changed'
    Check ((Invoke-Campaign 'four' @('-Repeat','live-c-0')).text -match 'Commit or remove') 'no going on with changes'
    Invoke-Git commit -q -a -m changed
    Check ((Invoke-Campaign 'four' @('-Repeat','live-c-0')).text -match 'Begin again') 'no going on with other sources'

    # Changes and other work while it runs
    Set-Switch 'edit'; Clear-Switch 'battery'
    $r = Invoke-Campaign 'seven' ($servers + '-Trial')
    $ends = @(Get-Records 'seven' | Where-Object event -eq 'end')
    Check ($r.code -eq 1 -and $ends.Count -eq 2 -and !$ends[1].valid -and $ends[1].why -match 'Commit or remove') 'a step during which a source changed does not count, and no other runs'
    Save "$repo\Source\Main.pas" 'changed'
    Set-Switch 'load'
    $r = Invoke-Campaign 'seven' @('-Continue')
    $ends = @(Get-Records 'seven' | Where-Object { $_.event -eq 'end' -and $_.why -match 'other work took 85%' })
    Check ($r.code -eq 1 -and $ends.Count -eq 2 -and !($ends | Where-Object valid) -and $r.text -match 'disturbed three times') 'a step beside too much other work does not count'
    Clear-Switch 'load'; Set-Switch 'wait'
    $p = Start-Campaign 'seven' @('-Continue')
    $end = (Get-Date).AddSeconds(120)
    while (!(Get-ChildItem "$place\seven" -Recurse -Filter '*.csv' | Where-Object FullName -notmatch '\\aside\\') -and (Get-Date) -lt $end) { Start-Sleep -Milliseconds 100 }
    $work = Start-Process "$third\work\LapisSimulatedWork.exe" -PassThru -NoNewWindow
    Clear-Switch 'wait'
    while (@(Get-Records 'seven' | Where-Object { $_.event -eq 'end' -and $_.why -match 'ran beside it: LapisSimulatedWork' }).Count -lt 1 -and (Get-Date) -lt $end) { Start-Sleep -Milliseconds 100 }
    $work.Kill(); $work.WaitForExit()
    if (!$p.WaitForExit(900000)) { $p.Kill(); throw 'The campaign does not end' }
    $records = @(Get-Records 'seven'); $ends = @($records | Where-Object { $_.event -eq 'end' -and $_.step -eq 1 })
    Check ($ends[-2].why -match 'ran beside it' -and !$ends[-2].valid -and $ends[-1].valid -and (Get-Names 'seven').Count -eq $all) 'nor one with a foreign worker beside it. It waits until that has ended'

    Check ((Invoke-Campaign 'five[1]' $servers).text -match 'must not contain') 'no folder that PowerShell takes for a pattern'
    [void][IO.Directory]::CreateDirectory("$place\six"); Save "$place\six\mine.txt" 'mine'
    Check ((Invoke-Campaign 'six' $servers).text -match 'other files' -and (Test-Path "$place\six\mine.txt")) 'no folder that holds something else'
} finally {
    # Never more than this run has made. It holds no links.
    if (!$Keep -and !$script:failed) { Remove-Item -LiteralPath $place -Recurse -Force -ErrorAction SilentlyContinue } else { "Kept in $place" }
}
"$script:passed passed, $script:failed not passed"
if ($script:failed) { exit 1 }
