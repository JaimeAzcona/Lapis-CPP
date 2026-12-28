# The full qualification campaign of the isolation gate. Runs every step alone, one
# after another, on a hidden desktop. It decides nothing itself: a failed step is
# recorded and the next one runs. The last step is the report, whose exit code is
# that of the campaign: 0 everything passed, 3 complete but some graph methods are
# not eligible, 4 no row failed but one needs a ruling of the operator, 1 anything
# else. No code opens the gate. For a campaign that has ended it judges again.
#
#   qualify-isolation.ps1 -OutputDir <new folder> -Node <node.exe> -Pyright <langserver.index.js>
#   qualify-isolation.ps1 -OutputDir <same folder> -Continue    goes on where it stopped
#   qualify-isolation.ps1 -OutputDir <same folder> -Repeat live-cpp-0,live-py-0
#       more rounds for lanes that the report calls undecided. All rounds count.
#   qualify-isolation.ps1 -List [-Files]                        shows the steps only
#   qualify-isolation.ps1 -OutputDir <folder> -Prepare ...      only the preparation, with all regressions
#   ... -After <folder>    begins a campaign with the preparation of another one. Only
#       with the same Source, tests, scripts, programs and servers, and if it was complete
#   ... -Files             the campaign for files that other programs change
#   qualify-isolation.ps1 -OutputDir <main campaign> -With <campaign for changed files>
#       the overall verdict. It needs both.
#   ... -Trial    a few attempts of everything. Shows that it runs, never passes.
#
# Needs mains power and a machine that never sleeps by itself. It changes no setting.
# Source, tests, scripts, programs and servers must stay the same all the time. That is
# checked before and after each step. A step does not count and runs again if the
# machine slept, lost its power supply or did too much other work beside it. That excuses
# no failure: a step that failed counts, unless timing alone failed it. Then it runs
# again at most twice, and the report asks for a ruling. See look_at in report_isolation.py.
param(
    [string]$OutputDir = '',
    [string]$Node = '', [string]$Pyright = '',
    [switch]$Continue, [string]$Repeat = '', [switch]$List, [switch]$Trial,
    [switch]$Prepare, [string]$After = '', [switch]$Files, [string]$With = '',
    [string]$PreparationManifestSha256 = '', [string]$PreparationStepsSha256 = ''
)
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot | Split-Path -Parent
# The finished milestone 7, the control. report_isolation.py accepts no other.
$control = '789d3fd42bfc70ac84bda1b60e3cabbe1b90f649'
$Repeats = @($Repeat.Split(',') | Where-Object { $_ })
$most = 10  # rounds of a lane
$changed = [bool]$Files  # names are the same in capitals, and there is a $files below
$othersMost = 10  # % of the machine that other work may take on average during a step

# --- The plan ---
$lanes = [ordered]@{
    'live-py-0' = @('-Live','py'); 'live-cpp-1' = @('-Live','cpp','-Index'); 'live-cpp-0' = @('-Live','cpp')
    'live-cpp-1-product' = @('-Live','cpp','-Index','-ProductLimit'); 'live-c-1' = @('-Live','c','-Index'); 'live-c-0' = @('-Live','c')
}
$short = 'definition,prepare,outgoing,commands'
$named = @{
    'live-py-0' = "$short,closed-outline"; 'live-cpp-1' = "$short,sized-incoming"; 'live-c-1' = "$short,sized-incoming"
    'live-cpp-0' = $short; 'live-c-0' = $short
}
function New-Step([string]$Name, [object[]]$Arguments) { [pscustomobject]@{ name = $Name; arguments = [string[]]$Arguments } }
function New-LiveStep([string]$Lane, [int]$Round, [int]$Attempts, [bool]$Methods) {
    $list = $lanes[$Lane] + @('-Round',$Round,'-Attempts',$Attempts)
    if ($Methods) { New-Step "$Lane-methods-$Round" ($list + @('-Scenarios',$named[$Lane])) } else { New-Step "$Lane-$Round" $list }
}
function New-PeerStep([int]$Round, [int]$Attempts) { New-Step "peer-$Round" @('-Peer','-Round',$Round,'-Attempts',$Attempts) }
function Get-Order([string[]]$Names, [int]$Rounds) {
    foreach ($round in 1..$Rounds) { , @(0..($Names.Count - 1) | ForEach-Object { $Names[($_ + $round - 1) % $Names.Count] }) }
}
function New-Plan {
    $rounds = @{ peer = 3; live = 3 }; $attempts = 40; $dialogs = @('-Rounds',10,'-Attempts',140)
    if ($Trial) { $rounds = @{ peer = 1; live = 1 }; $attempts = 10; $dialogs = @('-Rounds',1,'-Attempts',10) }
    $live = @(foreach ($r in 1..$rounds.live) {
        New-LiveStep 'live-py-0' $r $attempts $false
        New-LiveStep 'live-cpp-1' $r $attempts $false
        New-LiveStep 'live-py-0' $r $attempts $true
        New-LiveStep 'live-cpp-1' $r $attempts $true
        New-LiveStep 'live-cpp-0' $r $attempts $false
        New-LiveStep 'live-cpp-1-product' $r $attempts $false
        New-LiveStep 'live-c-1' $r $attempts $false
        New-LiveStep 'live-c-0' $r $attempts $false
        New-LiveStep 'live-cpp-0' $r $attempts $true
        New-LiveStep 'live-c-1' $r $attempts $true
        New-LiveStep 'live-c-0' $r $attempts $true
    })
    $steps = @(New-Step 'memory' @('-Memory')) + @(New-Step 'ticks' @('-TickSteps','-Peer','-Only','candidate'))
    # The rounds of the test peer are spread over the day.
    $peer = 0
    for ($i = 0; $i -lt $live.Count; $i++) {
        if ($peer -lt $rounds.peer -and $i -ge [Math]::Round($peer * $live.Count / $rounds.peer)) {
            $peer++
            $steps += New-PeerStep $peer $attempts
        }
        $steps += $live[$i]
    }
    $steps += New-Step 'dialog-peer' (@('-Dialog','-Peer') + $dialogs)
    $steps += New-Step 'dialog-cpp' (@('-Dialog','-Live','cpp') + $dialogs)
    # The other campaign: files that other programs change. Every condition is once at each place of the order,
    # so there are as many rounds as conditions. First typing in the real main form.
    $files = [ordered]@{ rounds = 4; attempts = 25; order = @(Get-Order @('m7','m7-told','off','candidate') 4)
        form_rounds = 3; form_groups = 35; form_order = @(Get-Order @('m7','off','candidate') 3)
        rule = 'all rounds count, a round that differs clearly is flagged' }
    if ($Trial) { $files.rounds = 1; $files.attempts = 5; $files.form_rounds = 1; $files.form_groups = 5 }
    if ($changed) { $steps = @() }
    if ($changed) { foreach ($scenario in 'switch','steady') { foreach ($kind in 'cpp','py') {
        $steps += New-Step "form-$kind-$scenario" @('-Form','-Live',$kind,'-Scenarios',$scenario,'-Rounds',$files.form_rounds,'-Attempts',$files.form_groups)
    } } }
    # The other operations. An own script measures and checks them, measure-files.ps1.
    $size = @('-Rounds',$files.rounds,'-Attempts',$files.attempts)
    if ($changed) { foreach ($scenario in 'quiet','build','save','burst','switch','steady') {
        foreach ($kind in 'cpp','py') { $steps += New-Step "files-$kind-$scenario" (@('-Run','-Kinds',$kind,'-Scenarios',$scenario) + $size) }
    }
    $steps += New-Step 'files-report' (@('-Report') + $size) }
    $steps += New-Step 'report' @('-Report')
    if ($Prepare) { $steps = @() }
    $table = [ordered]@{ peer = [ordered]@{ rounds = $rounds.peer; attempts = $attempts; first = $rounds.peer } }
    if ($changed) { $table.Clear() }
    if (!$changed) { foreach ($lane in $lanes.Keys) { $table[$lane] = [ordered]@{ rounds = $rounds.live; attempts = $attempts; first = $rounds.live } } }
    [pscustomobject]@{ planned = (Get-Date -Format s); part = $(if ($changed) { 'files' } else { 'main' }); others_most = $othersMost; lanes = [pscustomobject]$table; files = [pscustomobject]$files; steps = $steps }
}
if ($List) {
    $i = 0
    "0 preparation: regressions, both benches, their own tests, traces"
    foreach ($step in (New-Plan).steps) { $i++; "$i $($step.name) $($step.arguments -join ' ')" }
    return
}
if (!$OutputDir) { throw 'Where to? Use -OutputDir' }
$OutputDir = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($OutputDir).TrimEnd('\')
if ($OutputDir -match '[\[\]*?"]') { throw 'The folder must not contain any of [ ] * ? "' }

# --- Files and records ---
$logs = "$OutputDir\logs"; $record = "$OutputDir\steps.jsonl"; $tools = "$logs\HiddenDesktop.exe"
$utf8 = New-Object Text.UTF8Encoding $false
# Written through to the disk, because a loss of power is one reason for going on.
function Write-Through([string]$Path, [string]$Text, [bool]$Append) {
    $file = [IO.File]::Open($Path, $(if ($Append) { 'Append' } else { 'Create' }), 'Write', 'Read')
    try { $bytes = $utf8.GetBytes($Text); $file.Write($bytes, 0, $bytes.Length); $file.Flush($true) } finally { $file.Close() }
}
function Say([string]$Text) {
    $line = "$(Get-Date -Format s) $Text"
    $line
    Write-Through "$OutputDir\progress.txt" "$line`r`n" $true
}
function Add-Record([Collections.IDictionary]$Value) {
    $all = [ordered]@{ event = $Value.event; time = (Get-Date -Format o) }
    foreach ($key in $Value.more.Keys) { $all[$key] = $Value.more[$key] }
    $line = ConvertTo-Json $all -Compress -Depth 4
    # The end of a line that was cut off must not spoil this one.
    if ((Test-Path -LiteralPath $record) -and ($old = [IO.File]::ReadAllText($record)) -and !$old.EndsWith("`n")) { $line = "`n$line" }
    Write-Through $record "$line`n" $true
}
function Get-Records {
    if (!(Test-Path -LiteralPath $record)) { return }
    foreach ($line in [IO.File]::ReadAllLines($record)) {
        if ($line) { try { ConvertFrom-Json $line } catch { } } # cut off
    }
}
function Get-Hash([string]$Path) { (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash }
# Everything measured. Not the records of the campaign itself and not the settings of
# an editor that has ended.
function Get-Evidence {
    foreach ($file in Get-ChildItem -LiteralPath $OutputDir -Recurse -File) {
        $name = $file.FullName.Substring($OutputDir.Length + 1).Replace('\', '/')
        if ($name -notmatch '^(aside/|steps\.jsonl$|plan\.json$|plan-first\.json$|manifest\.json$|progress\.txt$|logs/m7\.zip$)' -and $name -notmatch '(^|/)cfg-') { $name }
    }
}
function Get-Known {
    $known = New-Object 'Collections.Generic.HashSet[string]'
    foreach ($r in Get-Records) {
        if ($r.event -eq 'end' -and $r.valid) { foreach ($p in $r.files.PSObject.Properties) { [void]$known.Add($p.Name) } }
    }
    ,$known
}
# What a step left that does not count is kept beside the evidence, not in it.
function Move-Aside([int]$Step, [string]$Why) {
    $known = Get-Known; $folder = "aside/$Step-$(Get-Date -Format yyyyMMdd-HHmmss)"; $count = 0; $hashes = [ordered]@{}
    foreach ($name in @(Get-Evidence)) {
        if ($known.Contains($name)) { continue }
        $target = "$OutputDir\$folder\$name".Replace('/', '\')
        $hashes[$name] = Get-Hash "$OutputDir\$name".Replace('/', '\')
        [void][IO.Directory]::CreateDirectory((Split-Path $target))
        [IO.File]::Move("$OutputDir\$name".Replace('/', '\'), $target)
        $count++
    }
    Add-Record @{ event = 'aside'; more = [ordered]@{ step = $Step; why = $Why; count = $count; folder = $folder; files = $hashes } }
}

# Of which kind the attempt is that no record names yet: fail, timing, whole, part or none.
function Get-Attempt([int]$Step) {
    $kind = "$(& python -I -B "$PSScriptRoot\report_isolation.py" $OutputDir --attempt $Step)"
    if ($LASTEXITCODE -or $kind -notin 'fail','timing','whole','part','none') { 'fail' } else { $kind }
}
# An attempt that was cut off after its last receipt, or that had failed, counts by its
# receipts. Otherwise a campaign could be stopped whenever a result displeases.
function Resume-Attempt([int]$Number, $Step) {
    $kind = if ($Step.name -like 'report*') { 'none' } else { Get-Attempt $Number }
    if ($kind -in 'part','none') { Move-Aside $Number 'it was cut off'; return $false }
    $code = [int]($kind -ne 'whole'); $known = Get-Known; $files = [ordered]@{}
    foreach ($name in Get-Evidence) { if (!$known.Contains($name)) { $files[$name] = Get-Hash "$OutputDir\$name".Replace('/', '\') } }
    Add-Record @{ event = 'end'; more = [ordered]@{
        step = $Number; name = $Step.name; exit = $code; valid = $true; why = ''; by = 'receipts'; seconds = $null
        load_mean = $null; load_others = $null; left_running = 0; left_names = ''; others = @(); files = $files } }
    Say "step $Number $($Step.name) was cut off after its receipt and counts by it, exit $code" | Out-Host
    $true
}

# --- The machine ---
function Test-Power {
    if (![LapisCampaign]::OnMains()) { throw 'The machine runs on battery' }
    $after = [LapisCampaign]::SleepsAfter()
    if ($after) { throw "The machine sleeps after $([int]($after / 60)) minutes on mains power. Set that to never for the campaign, it takes most of a day" }
}
$workers = 'IsolationBench','EditorTests','TransportTests','MethodTests','PyrightPauseTests','FileLoadBench','clangd','fpc','ppcx64'
function Get-Others {
    foreach ($p in Get-Process $workers -ErrorAction SilentlyContinue) { "$($p.ProcessName) $($p.Id)" }
    foreach ($p in Get-CimInstance Win32_Process -Filter "Name='node.exe' OR Name='python.exe'") {
        if ($p.CommandLine -match 'langserver|report_isolation|qualification[\\/]') { "$($p.Name) $($p.ProcessId)" }
    }
}
# Why the time since then does not count, or nothing.
function Get-Disturbance([DateTime]$Since, [long]$Slept, [bool]$Mains) {
    if ([LapisCampaign]::Slept() - $Slept -gt 1000) { return 'the machine slept' }
    $found = @(Get-WinEvent -FilterHashtable @{ LogName = 'System'; ProviderName = 'Microsoft-Windows-Kernel-Power'; Id = 42,105,107,506,507; StartTime = $Since } -ErrorAction SilentlyContinue)
    if ($found | Where-Object Id -ne 105) { return 'the machine slept' }
    if ($found -or !$Mains -or ![LapisCampaign]::OnMains()) { return 'the power source changed' }
}

# --- Running ---
function Join-Arguments([object[]]$All) { ($All | ForEach-Object { if ("$_" -match '\s') { "`"$_`"" } else { "$_" } }) -join ' ' }
function Invoke-Runner([object[]]$Arguments, [string]$Log) {
    $all = @("$PSHOME\powershell.exe",'-NoProfile','-ExecutionPolicy','Bypass','-File',"$PSScriptRoot\measure-isolation.ps1") + $Arguments +
        @('-M7Source',"$m7\Source",'-Hidden',$tools,'-OutputDir',$OutputDir,'-BuildName',$isolationBuild)
    [LapisCampaign]::Run((Join-Arguments $all), $root, $Log)
}
function Invoke-Files([object[]]$Arguments, [string]$Log) {
    $all = @("$PSHOME\powershell.exe",'-NoProfile','-ExecutionPolicy','Bypass','-File',"$PSScriptRoot\measure-files.ps1") + $Arguments +
        @('-BuildDir',$filesBuild,'-OutputDir',"$OutputDir\files",'-PythonTools',(Split-Path $Node))
    [LapisCampaign]::Run((Join-Arguments $all), $root, $Log)
}
function Get-Version([string]$Exe, [string]$Flag) {
    $text = @(& $Exe $Flag)
    if ($LASTEXITCODE -or !$text) { throw "Cannot tell the version of $Exe" }
    $line = "$($text[0])".Trim()
    if ($line -match '\d+\.\d+[^\s]*') { $Matches[0] } else { $line }
}
$benches = [ordered]@{
    m7 = 'IsolationGate-m7\IsolationBench.exe'; candidate = 'IsolationGate-candidate\IsolationBench.exe'
    'candidate-steps' = 'IsolationGateSteps-candidate\IsolationBench.exe'
    'files-m7' = 'FileLoadGate\m7\FileLoadBench.exe'; 'files-candidate' = 'FileLoadGate\candidate\FileLoadBench.exe'
}
function Use-BuildSlot([string]$Slot) {
    if ($Slot -cnotmatch '^[0-9a-f]{32}$') { throw 'Invalid qualification build directory identifier' }
    $script:buildSlot = $Slot
    $script:buildPath = "$root\third_party\out\qualification-build-$Slot"
    $script:isolationBuild = "IsolationGate-$Slot"
    $script:m7 = "$buildPath\m7-control"
    $script:filesBuild = "$buildPath\FileLoadGate"
}
function Get-BenchPath([string]$Name) {
    if ($Name -like 'files-*') { return "$buildPath\$($benches[$Name])" }
    "$root\third_party\out\$($benches[$Name].Replace('IsolationGate',$isolationBuild))"
}
function Get-Trees { foreach ($part in 'Source','tests','scripts') { "$(git rev-parse "HEAD:$part")" } }

function New-Manifest([string]$Regressions, $From) {
    $trees = @(Get-Trees); $system = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion'
    $cpu = @(Get-CimInstance Win32_Processor)[0]; $hashes = [ordered]@{}
    New-Item -ItemType Directory "$OutputDir\bench" | Out-Null
    foreach ($name in $benches.Keys) {
        # The programs run where the IDE finds its toolchains. These copies are the evidence.
        Copy-Item -LiteralPath (Get-BenchPath $name) "$OutputDir\bench\$name.exe"
        $hashes[$name] = Get-Hash "$OutputDir\bench\$name.exe"
    }
    $clangd = "$root\third_party\toolchains\llvm-mingw\bin\clangd.exe"
    $package = Split-Path $Pyright
    $about = if (Test-Path -LiteralPath "$package\package.json") { ([IO.File]::ReadAllText("$package\package.json") | ConvertFrom-Json).version }
    if (!$about) { throw "No version in $package\package.json" }
    $python = (Get-Command python).Source
    $all = [pscustomobject][ordered]@{
        commit = "$(git rev-parse HEAD)"; source_tree = $trees[0]; tests_tree = $trees[1]; scripts_tree = $trees[2]
        m7_commit = $control; m7_tree = "$(git rev-parse "$($control):Source")"
        windows = "Windows $($system.CurrentBuild).$($system.UBR)"
        processor = "$($cpu.Name.Trim()), $($cpu.NumberOfLogicalProcessors) threads, $([Math]::Round((Get-CimInstance Win32_ComputerSystem).TotalPhysicalMemory / 1GB)) GB"
        power = "mains power, scheme $((& powercfg.exe /getactivescheme) -replace '^.*?:\s*' -join ' ')"
        fpc = Get-Version "$root\third_party\lazarus\sdk\{app}\fpc\3.2.2\bin\x86_64-win64\fpc.exe" '-iV'
        python = Get-Version $python '--version'
        hidden_desktop = Get-Hash $tools; build_slot = $buildSlot
        benches = $hashes
        servers = [ordered]@{
            clangd = [ordered]@{ path = $clangd; version = Get-Version $clangd '--version'; hash = [LapisCampaign]::Hash([string[]]@($clangd)) }
            node = [ordered]@{ path = $Node; version = Get-Version $Node '--version'; hash = Get-Hash $Node }
            pyright = [ordered]@{ path = $Pyright; version = $about; hash = [LapisCampaign]::Hash([string[]]@($package, $Node)) }
        }
        plan = Get-Hash "$OutputDir\plan.json"
    }
    # What the regressions belong to. Those of another preparation stay as they were, and
    # the report compares them with everything above.
    $tests = [ordered]@{ result = $Regressions; commit = $all.commit; trees = $trees; benches = $hashes
        servers = [ordered]@{ clangd = $all.servers.clangd.hash; node = $all.servers.node.hash; pyright = $all.servers.pyright.hash } }
    if ($From) { $tests = $From.regressions; $all | Add-Member after (Get-Hash "$After\manifest.json") }
    $all | Add-Member regressions $tests
    $all
}
# Nothing that the measured programs come from may have changed.
function Test-Manifest($Manifest) {
    if (git status --porcelain -- Source tests scripts) { throw 'Commit or remove the changes in Source, tests and scripts first' }
    $now = (Get-Trees) -join ' '; $then = $Manifest.source_tree, $Manifest.tests_tree, $Manifest.scripts_tree -join ' '
    if ($now -ne $then) { throw 'Source, tests or scripts changed. Begin again in a new folder.' }
    if ("$(git rev-parse HEAD)" -cne $Manifest.commit -or $Manifest.regressions.commit -cne $Manifest.commit) {
        throw 'The campaign or preparation is of another commit. Begin again in a new folder.'
    }
    foreach ($name in $benches.Keys) {
        foreach ($file in (Get-BenchPath $name),"$OutputDir\bench\$name.exe") {
            if (!(Test-Path -LiteralPath $file) -or (Get-Hash $file) -ne $Manifest.benches.$name) { throw "Another program than at the start: $file" }
        }
    }
    if ((Get-Hash $tools) -ne $Manifest.hidden_desktop) { throw "Another program than at the start: $tools" }
    $s = $Manifest.servers
    if ([LapisCampaign]::Hash([string[]]@($s.clangd.path)) -ne $s.clangd.hash -or (Get-Hash $s.node.path) -ne $s.node.hash -or
        [LapisCampaign]::Hash([string[]]@((Split-Path $s.pyright.path), $s.node.path)) -ne $s.pyright.hash) { throw 'Another language server than at the start' }
}
function Copy-Preparation {
    # The same programs, regressions and traces. Test-Manifest has compared everything.
    foreach ($name in $preparationFiles) {
        [void][IO.Directory]::CreateDirectory((Split-Path "$OutputDir\$name"))
        Copy-Item -LiteralPath "$After/$name" "$OutputDir/$name"
        if ((Get-Hash "$OutputDir/$name") -ne $preparationReceipt.$name) { throw "Preparation file $name changed while it was copied" }
    }
    Write-Through "$OutputDir\manifest.json" (ConvertTo-Json (New-Manifest $source.regressions.result $source) -Depth 6) $false
}
function Invoke-Preparation {
    if ($After) { Copy-Preparation; return }
    # A unique, empty build directory belongs to this preparation.
    New-Item -ItemType Directory $buildPath | Out-Null
    New-Item -ItemType Directory $m7 | Out-Null
    git archive --format=zip "--output=$logs\m7.zip" $control Source
    if ($LASTEXITCODE) { throw "Cannot read the control $control" }
    # Two icons differ only in the case of their names. PowerShell and .NET stop there.
    & "$env:SystemRoot\System32\tar.exe" -xf "$logs\m7.zip" -C $m7
    if ($LASTEXITCODE) { throw 'Cannot unpack the control' }
    Add-Type -Path "$PSScriptRoot\HiddenDesktop.cs" -OutputAssembly $tools -OutputType ConsoleApplication
    # First, because it also builds the program and with it the shared palette.
    $git = Split-Path (Get-Command git).Source
    while ($git -and !(Test-Path -LiteralPath "$git\bin\bash.exe")) { $git = Split-Path $git }
    if (!$git) { throw 'Git Bash is missing' } # that of Windows is another
    $log = "$logs\0-regressions.log"
    $regressionName = "m83-regressions-$([guid]::NewGuid().ToString('N'))"
    $code = [LapisCampaign]::Run("`"$git\bin\bash.exe`" tests/lazarus/test-all.sh $regressionName", $root, $log)
    $lines = @(Get-Content -LiteralPath $log)
    $last = "$($lines[-1])"
    if ($code -or $last -cne 'ALL PASSED' -or $lines -cmatch '^\s*FAIL') { throw "The regressions failed, see $log" }
    # Bind the nested regression logs as well as the driver summary to step 0.
    # The original regression output remains in place.
    $regressionRoot = "$root\third_party\out\$regressionName"
    $nestedLogs = @(Get-ChildItem -LiteralPath $regressionRoot -Recurse -File -Filter '*.log')
    if (!$nestedLogs.Count) { throw "No nested regression logs in $regressionRoot" }
    foreach ($file in $nestedLogs) {
        $relative = $file.FullName.Substring($regressionRoot.Length + 1)
        $destination = "$OutputDir\regressions\$relative"
        [void][IO.Directory]::CreateDirectory((Split-Path $destination))
        Copy-Item -LiteralPath $file.FullName -Destination $destination
    }
    & powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$PSScriptRoot/collect-gate-artifacts.ps1" -Preparation "$OutputDir" -Hidden "$tools"
    if ($LASTEXITCODE) { throw 'Native gate collection failed' }
    foreach ($part in @('-Build','-QualProbe'),@('-Build','-TickSteps'),@('-SelfTest'),@('-Trace')) {
        $name = ($part -join '').Trim('-')
        if (Invoke-Runner $part "$logs\0-$name.log") { throw "$name failed, see $logs\0-$name.log" }
    }
    if (Invoke-Files @('-Build','-SelfTest') "$logs\0-files.log") { throw "The program for changed files failed, see $logs\0-files.log" }
    if (git status --porcelain -- Source tests scripts) { throw 'The preparation changed Source, tests or scripts' }
    Write-Through "$OutputDir\manifest.json" (ConvertTo-Json (New-Manifest $last) -Depth 6) $false
}
# One step from its begin to its record. Returns the exit code, or nothing if the time does not count.
function Invoke-Step([int]$Number, $Step) {
    # The step before may have just ended, or somebody works beside the campaign.
    $wait = [Diagnostics.Stopwatch]::StartNew(); $others = @(Get-Others)
    while ($others -and $wait.Elapsed.TotalSeconds -lt $patience) { Start-Sleep -Seconds 5; $others = @(Get-Others) }
    if ($others) { throw "Other work is running: $($others -join ', '). Go on with -Continue when it has ended" }
    if ($Number) { Test-Manifest $manifest }
    $begun = Get-Date; $slept = [LapisCampaign]::Slept(); $mains = [LapisCampaign]::OnMains()
    Add-Record @{ event = 'begin'; more = [ordered]@{ step = $Number; name = $Step.name; others = $others } }
    $load = $null; $other = $null
    if ($Step.name -like 'files-*') {
        $code = Invoke-Files ($Step.arguments + @('-Manifest',"$OutputDir\manifest.json")) "$logs\$Number-$($Step.name).log"
    } elseif ($Number) {
        $code = Invoke-Runner ($Step.arguments + @('-Manifest',"$OutputDir\manifest.json")) "$logs\$Number-$($Step.name).log"
    } else { Invoke-Preparation; $code = 0 }
    if ($Number) { $load = [LapisCampaign]::Load; $other = [LapisCampaign]::OtherLoad }
    $why = Get-Disturbance $begun $slept $mains; $others = @(Get-Others)
    if ($Number -and !$why) {
        if ($others) { $why = "other work ran beside it: $($others -join ', ')" }
        elseif ($Step.name -notlike 'report*' -and $other -gt $plan.others_most) { $why = "other work took $other% of the machine" }
        else { try { Test-Manifest $manifest } catch { $why = "$_" } }
    }
    # The preparation measures nothing that sleep could spoil.
    $valid = !$why -or !$Number
    if (!$valid -and $Step.name -notlike 'report*') {
        # A disturbance excuses only timing. Anything else has failed whatever ran beside it.
        $kind = Get-Attempt $Number
        $before = @(Get-Records | Where-Object { $_.event -eq 'end' -and $_.step -eq $Number -and !$_.valid -and $_.exit }).Count
        if ([LapisCampaign]::Left -or $kind -eq 'fail' -or ($code -and ($kind -ne 'timing' -or $before -ge 2))) { $valid = $true }
    }
    $known = Get-Known; $files = [ordered]@{}
    foreach ($name in Get-Evidence) { if (!$known.Contains($name)) { $files[$name] = Get-Hash "$OutputDir\$name".Replace('/', '\') } }
    $seconds = [int]((Get-Date) - $begun).TotalSeconds
    Add-Record @{ event = 'end'; more = [ordered]@{
        step = $Number; name = $Step.name; exit = $code; valid = $valid; why = "$why"; seconds = $seconds
        load_mean = $load; load_others = $other; left_running = [LapisCampaign]::Left; left_names = [LapisCampaign]::LeftNames; others = $others; files = $files } }
    Say "step $Number $($Step.name) exit $code, $seconds s, load $load%, of others $other%$(if ($why) { ", $why" })" | Out-Host
    if ($valid) { $code }
}

$mutex = $null
Push-Location $root
try {
    # One campaign on this machine, and no other measurement beside it. The system
    # gives the name free when this process ends, in whatever way.
    $first = $false
    $mutex = New-Object Threading.Mutex $true, 'Local\LapisIsolationCampaign', ([ref]$first)
    if (!$first) { throw 'Another campaign or measurement is running' }
    $env:LAPIS_CAMPAIGN = "$PID"
    if (!('LapisCampaign' -as [type])) { Add-Type -Path "$PSScriptRoot\CampaignTools.cs" }
    if (git status --porcelain -- Source tests scripts) { throw 'Commit or remove the changes in Source, tests and scripts first' }
    $patience = 600  # seconds
    $records = @(Get-Records)
    $done = @($records | Where-Object { $_.event -eq 'end' -and $_.valid } | ForEach-Object step)
    if ($done -contains 0) {
        $manifest = [IO.File]::ReadAllText("$OutputDir\manifest.json") | ConvertFrom-Json
        Use-BuildSlot $manifest.build_slot
        $plan = [IO.File]::ReadAllText("$OutputDir\plan.json") | ConvertFrom-Json
        $next = 1 + ($done | Measure-Object -Maximum).Maximum
        if ($Repeats) {
            if ($next -le $plan.steps.Count) { throw "Step $next is next. Finish the campaign first, with -Continue" }
            if ($plan.part -ne 'main') { throw 'Only lanes of the main campaign can be repeated' }
            foreach ($lane in $Repeats) {
                if ($lane -ne 'peer' -and !$lanes.Contains($lane)) { throw "There is no lane $lane. They are peer, $($lanes.Keys -join ', ')" }
                if ($plan.lanes.$lane.rounds -ge $most) { throw "$lane has all $most rounds already" }
            }
        } elseif ($With -and $next -gt $plan.steps.Count) {
            Test-Manifest $manifest
            $file = "$OutputDir\overall.md"; $n = 1
            while (Test-Path -LiteralPath $file) { $n++; $file = "$OutputDir\overall-$n.md" }
            & python -I -B "$PSScriptRoot\report_isolation.py" $OutputDir --with-files $With | Out-File -LiteralPath $file -Encoding utf8
            $code = $LASTEXITCODE
            Get-Content -LiteralPath $file -Tail 8
            "Overall result $code, see $file"
            exit $code
        } elseif (!$plan.steps.Count) {
            "$OutputDir holds a preparation. Begin a campaign with -After $OutputDir"
            exit 0
        } elseif ($next -gt $plan.steps.Count) {
            # Its files may have changed since then, so an old result says nothing.
            "All $($plan.steps.Count) steps have ended. Judging again what is in $OutputDir"
            Test-Manifest $manifest
            $code = Invoke-Runner @('-Report') "$logs\again-$(Get-Date -Format yyyyMMdd-HHmmss).log"
            Add-Record @{ event = 'judged'; more = [ordered]@{ exit = $code } }
            "Result $code, see the newest report there"
            exit $code
        } elseif (!$Continue) {
            "$OutputDir holds a campaign. Step $next of $($plan.steps.Count), $($plan.steps[$next - 1].name), is next. Go on with -Continue."
            exit 2
        }
    } elseif ($Continue -or $Repeats -or $With) { throw 'Nothing to go on with. Begin without -Continue.' }

    Test-Power
    $null = Get-WinEvent -LogName System -MaxEvents 1 # must be readable, see Get-Disturbance
    $busy = @(Get-Others)
    if ($busy) { throw "Other work is running: $($busy -join ', ')" }

    if ($done -contains 0) {
        Test-Manifest $manifest
        $Node = $manifest.servers.node.path; $Pyright = $manifest.servers.pyright.path
        if ($Repeats) {
            $steps = @($plan.steps)
            # The manifest names the plan of the beginning, so that one stays.
            if (!(Test-Path -LiteralPath "$OutputDir\plan-first.json")) { Copy-Item -LiteralPath "$OutputDir\plan.json" "$OutputDir\plan-first.json" }
            Add-Record @{ event = 'extended'; more = [ordered]@{ lanes = ($Repeats -join ', ') } }
            foreach ($lane in $Repeats) {
                foreach ($r in ($plan.lanes.$lane.rounds + 1)..$most) {
                    if ($lane -eq 'peer') { $steps += New-PeerStep $r $plan.lanes.peer.attempts; continue }
                    $steps += New-LiveStep $lane $r $plan.lanes.$lane.attempts $false
                    if ($named[$lane]) { $steps += New-LiveStep $lane $r $plan.lanes.$lane.attempts $true }
                }
                $plan.lanes.$lane.rounds = $most
            }
            $steps += New-Step "report-$(1 + @($steps | Where-Object name -like 'report*').Count)" @('-Report')
            $plan.steps = $steps
            Write-Through "$OutputDir\plan.json" (ConvertTo-Json $plan -Depth 6) $false
        }
        Say "going on at step $next"
        $begun = @(Get-Records | Where-Object { $_.event -in 'begin','end','aside' })[-1]
        if ($begun.event -eq 'begin') { if (Resume-Attempt $next $plan.steps[$next - 1]) { $next++ } } elseif ($begun.event -eq 'end' -and !$begun.valid) { Move-Aside $next $begun.why }
    } else {
        if ($After) {
            $After = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($After).TrimEnd('\')
            $ended = @(@(if (Test-Path -LiteralPath "$After\steps.jsonl") { foreach ($line in [IO.File]::ReadAllLines("$After\steps.jsonl")) { try { ConvertFrom-Json $line } catch { } } }) |
                Where-Object { $_.event -eq 'end' -and $_.step -eq 0 -and $_.name -ceq 'preparation' -and $_.valid -eq $true -and $_.exit -eq 0 })
            if ($ended.Count -ne 1 -or !(Test-Path -LiteralPath "$After\manifest.json")) { throw "No complete preparation in $After" }
            if (!$PreparationManifestSha256 -or !$PreparationStepsSha256) {
                if (!$Trial) { throw 'Supply independently recorded preparation manifest and steps SHA-256 hashes' }
                $PreparationManifestSha256 = Get-Hash "$After/manifest.json"
                $PreparationStepsSha256 = Get-Hash "$After/steps.jsonl"
            }
            $candidate = "$(git rev-parse HEAD)"
            & python -I -B "$PSScriptRoot/verify_preparation.py" $After --manifest-sha256 $PreparationManifestSha256 --steps-sha256 $PreparationStepsSha256 --candidate $candidate
            if ($LASTEXITCODE) { throw 'Preparation artifact verification failed' }
            $source = [IO.File]::ReadAllText("$After\manifest.json") | ConvertFrom-Json
            Use-BuildSlot $source.build_slot
            $preparationReceipt = $ended[0].files
            $preparationFiles = 'trace-m7.txt','trace-m7.log','trace-off.txt','trace-off.log','trace-graph.txt','trace-graph.log',
                'logs/0-regressions.log','logs/0-Build-QualProbe.log','logs/0-Build-TickSteps.log','logs/0-SelfTest.log','logs/0-Trace.log','logs/0-files.log'
            $regressionNames = 'Isolation','Core','IDE','editor','documents','spider-host','spider-python','language-guards',
                'test-python','test-recovery','test-diagnostics','test-spider-debug','test-ide-views','locations',
                'file-watch','transport','methods','pyright-pauses','campaign','verify-preparation','verify-relationships','verify-native-delivery','native-evidence','qualify-passive','qualification-plan','verify-gates','native-scopes','native-gates','planned-arms'
            $preparationFiles += @($regressionNames | ForEach-Object { "regressions/$_.log" })
            $preparationFiles += @($preparationReceipt.PSObject.Properties.Name | Where-Object { $_ -like 'gates/*' })
            foreach ($name in ($preparationFiles + 'logs/HiddenDesktop.exe')) {
                $path = "$After/$name"
                if (!$preparationReceipt.$name -or !(Test-Path -LiteralPath $path -PathType Leaf) -or (Get-Hash $path) -ne $preparationReceipt.$name) {
                    throw "Preparation file $name is missing, changed or absent from the original receipt"
                }
            }
            $regressionLines = @(Get-Content -LiteralPath "$After/logs/0-regressions.log")
            if ($source.regressions.result -cne 'ALL PASSED' -or "$($regressionLines[-1])" -cne 'ALL PASSED' -or $regressionLines -cmatch '^\s*FAIL') {
                throw "The regression log of $After failed"
            }
            $Node = $source.servers.node.path; $Pyright = $source.servers.pyright.path
        } else { Use-BuildSlot ([guid]::NewGuid().ToString('N')) }
        foreach ($file in $Node,$Pyright) { if (!$file -or !(Test-Path -LiteralPath $file)) { throw "Not found: $file. Use -Node and -Pyright" } }
        # The servers start in another folder, so their paths must be complete.
        $Node = (Resolve-Path -LiteralPath $Node).ProviderPath; $Pyright = (Resolve-Path -LiteralPath $Pyright).ProviderPath
        # measure-files.ps1 takes both from one folder, as the IDE does.
        if ($Pyright -ne "$(Split-Path $Node)\package\langserver.index.js") { throw 'Pyright must be in the folder package beside node.exe' }
        & python -c 'import sys; sys.exit(sys.version_info < (3, 12))'
        if ($LASTEXITCODE) { throw 'Python 3.12 or newer is missing, the regressions need it' }
        # A preparation that did not end measured nothing. It is kept beside the new one.
        if (Test-Path -LiteralPath $OutputDir) {
            if (!$records -and (Get-ChildItem -LiteralPath $OutputDir)) { throw 'The folder holds other files. Use a new one' }
            if ($records) { Move-Item -LiteralPath $OutputDir "$OutputDir-unprepared-$(Get-Date -Format yyyyMMdd-HHmmss)" }
        }
        New-Item -ItemType Directory -Force $logs | Out-Null
        if ($After) {
            Copy-Item -LiteralPath "$After\logs\HiddenDesktop.exe" $tools
            $own = $OutputDir; $OutputDir = $After
            try { Test-Manifest $source } finally { $OutputDir = $own }
        }
        $plan = New-Plan
        Write-Through "$OutputDir\plan.json" (ConvertTo-Json $plan -Depth 6) $false
        Say "begun at $(git rev-parse HEAD), $($plan.steps.Count) steps"
        $null = Invoke-Step 0 ([pscustomobject]@{ name = 'preparation'; arguments = @() })
        $manifest = [IO.File]::ReadAllText("$OutputDir\manifest.json") | ConvertFrom-Json
        $next = 1
    }

    $code = [int]!!$plan.steps.Count
    for ($i = $next; $i -le $plan.steps.Count; $i++) {
        $step = $plan.steps[$i - 1]
        # measure-files.ps1 has its own way to name them.
        if ($step.arguments -contains 'py' -and $step.name -notlike 'files-*') { $step.arguments += @('-Node',$Node,'-Pyright',$Pyright) }
        do {
            $code = Invoke-Step $i $step
            if ($null -ne $code) { break }
            $spoilt = @(Get-Records | Where-Object { $_.event -eq 'end' -and $_.step -eq $i })
            Move-Aside $i $spoilt[-1].why
            if ($spoilt.Count % 3 -eq 0) { throw "Step $i was disturbed three times. Go on with -Continue when the machine is left alone" }
            Test-Power
        } while ($true)
    }
    Say "end, result $code. Report and its reasons in $OutputDir"
    exit $code
}
finally {
    if ($mutex) { $mutex.Dispose() }
    Remove-Item Env:LAPIS_CAMPAIGN -ErrorAction SilentlyContinue
    Pop-Location
}
