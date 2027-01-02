# Exploring relationships in the real IDE with the real clangd and Pyright: the map of the
# files, the surroundings of a symbol, routes, impact, base classes, navigation, history, edits, cancelling
# and exit. The IDE runs on its own hidden desktop, so nothing appears on the user's screen.
#   powershell -File tests/lazarus/test-ide-explore.ps1 [-Exe <IDE built with LAPIS_SPIDER_SEMANTICS>]
# Without -Exe it builds one in third_party/out/IDE-semantics. The ordinary program has no
# part of this.
param([string]$Exe, [string]$OutputDir, [string]$Clangd, [string]$PythonTools, [switch]$Inside)
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
if (!$Exe) {
    $sdk = "$root\third_party\lazarus\sdk\{app}"; $bin = "$sdk\fpc\3.2.2\bin\x86_64-win64"; $slot = "$root\third_party\out\IDE-semantics"
    [void][IO.Directory]::CreateDirectory("$slot\units")
    $Exe = "$slot\devcpp.exe"
    if (Test-Path -LiteralPath $Exe) { Remove-Item -LiteralPath $Exe }
    $oldPath = $env:Path; $env:Path = "$bin;$sdk;$oldPath"
    try {
        & "$sdk\lazbuild.exe" "--pcp=$root\third_party\lazarus\config" "--lazarusdir=$sdk" "--compiler=$bin\fpc.exe" --os=win64 --cpu=x86_64 --widgetset=win32 --build-all --no-write-project "--opt=-dLAPIS_SPIDER_SEMANTICS -o$Exe -FU$slot\units" "$root\Source\Lazarus\Lapis.lpi" > "$slot\build.log"
        if ($LASTEXITCODE) { throw "The IDE does not compile, see $slot\build.log" }
    } finally { $env:Path = $oldPath }
}
$Exe = (Resolve-Path -LiteralPath $Exe).Path
if (!$OutputDir) { $OutputDir = Join-Path $root ('third_party\out\ide-explore-' + [guid]::NewGuid().ToString('N')) }
$OutputDir = [IO.Path]::GetFullPath($OutputDir)
if (!$Clangd) { $Clangd = "$root\third_party\toolchains\llvm-mingw\bin\clangd.exe" }
if (!$PythonTools) {
    $PythonTools = Get-ChildItem "$root\third_party\out\python-tools-1.1.414-24.24.0\stage-*\Tools\Python" -Directory |
        Sort-Object LastWriteTime -Descending | Select-Object -First 1 -ExpandProperty FullName
}
if (!$Inside) {
    if (Test-Path -LiteralPath $OutputDir) { throw "Use a fresh output directory: $OutputDir" }
    [void][IO.Directory]::CreateDirectory($OutputDir)
    $runner = Join-Path $OutputDir 'HiddenDesktop.exe'
    Add-Type -Path (Join-Path $PSScriptRoot 'HiddenDesktop.cs') -OutputAssembly $runner -OutputType ConsoleApplication
    & $runner 600 "powershell.exe -NoProfile -ExecutionPolicy Bypass -File `"$PSCommandPath`" -Inside -Exe `"$Exe`" -OutputDir `"$OutputDir`" -Clangd `"$Clangd`" -PythonTools `"$PythonTools`""
    exit $LASTEXITCODE
}
Import-Module (Join-Path $root 'tests\ide\IdeDriver.psm1') -Force
Add-Type -Path (Join-Path $PSScriptRoot 'IdeInput.cs') -ReferencedAssemblies System.Drawing, UIAutomationClient, UIAutomationTypes
[IdeInput]::UsePixels()
Add-Type -Namespace Lapis -Name Pause -MemberDefinition '
[DllImport("ntdll.dll")] public static extern int NtSuspendProcess(IntPtr process);
[DllImport("ntdll.dll")] public static extern int NtResumeProcess(IntPtr process);'
$script:failed = 0
function Check([bool]$ok, [string]$what) {
    if ($ok) { "PASS $what"; return }
    $script:failed++
    "FAIL $what"
    # What the window showed then, for a failure that does not come again.
    try { "  status: $(Status)"; "  view: $(Summary)"; Shot "failed-$script:failed" } catch { "  no picture: $_" }
}
function Wait-For([scriptblock]$test, [int]$ms = 5000) {
    $end = [DateTime]::UtcNow.AddMilliseconds($ms)
    do { if (& $test) { return $true }; Start-Sleep -Milliseconds 40 } until ([DateTime]::UtcNow -gt $end)
    $false
}
function Servers([int]$parent) { @(Get-CimInstance Win32_Process -Filter "ParentProcessId=$parent" | Where-Object { $_.Name -in 'clangd.exe', 'node.exe' }) }

$demo = Join-Path $OutputDir 'demo'; $profile_ = Join-Path $OutputDir 'profile'
foreach ($d in $demo, $profile_) { [void][IO.Directory]::CreateDirectory($d) }
# main -> print_all -> summary -> area -> scale, each in another file than the next but one.
[IO.File]::WriteAllText("$demo\shapes.h", "#pragma once`r`nint area(int w, int h);`r`nint scale(int v);`r`n")
[IO.File]::WriteAllText("$demo\shapes.cpp", "#include `"shapes.h`"`r`nint scale(int v) { return v * 2; }`r`nint area(int w, int h) { return scale(w) * scale(h); }`r`n")
[IO.File]::WriteAllText("$demo\report.h", "#pragma once`r`nint print_all();`r`n")
[IO.File]::WriteAllText("$demo\report.cpp", "#include `"shapes.h`"`r`n#include `"report.h`"`r`nint summary(int a) { return area(a, a); }`r`nint print_all() { return summary(3) + summary(4); }`r`n")
[IO.File]::WriteAllText("$demo\main.cpp", "#include `"report.h`"`r`n`r`nint main() { return print_all(); }`r`n")
# Everything in one file of C can be validated. ping and pong use each other.
$chain = "int low(int a) { return a; }`r`nint mid(int a) { return low(a) + low(a + 1); }`r`nint top(int a) { return mid(a); }`r`n" +
    "int pong(int a);`r`nint ping(int a) { return a ? pong(a - 1) : top(a); }`r`nint pong(int a) { return ping(a); }`r`nint alone(int a) { return a; }`r`n"
[IO.File]::WriteAllText("$demo\chain.c", $chain)
# A hierarchy of classes: two bases, one of them virtual, another name, and a base in a header.
$animals = "#include `"living.h`"`r`nstruct Animal { virtual int legs() { return 4; } };`r`nstruct Swimmer { int depth; };`r`n" +
    "struct Bird : public Animal { int legs() override { return 2; } };`r`nstruct Duck : Bird, virtual Swimmer {};`r`n" +
    "using Pet = Animal;`r`nstruct Dog : Pet {};`r`nstruct Moss : Living {};`r`nint count(Duck *d) { return d->legs(); }`r`n"
[IO.File]::WriteAllText("$demo\animals.cpp", $animals)
[IO.File]::WriteAllText("$demo\living.h", "#pragma once`r`nstruct Living { int age; };`r`n")
[IO.File]::WriteAllText("$demo\supplier.py", "def value():`n    return 1`n")
[IO.File]::WriteAllText("$demo\tool.py", "def leaf():`n    return 1`n`n`ndef branch():`n    return leaf()`n`n`ndef trunk():`n    return branch()`n`nimport supplier as local`nfrom supplier import value as val`n")
[IO.File]::WriteAllLines("$demo\Explore.dev", @('[Project]', 'Name=Explore', 'UnitCount=7', 'Type=1',
    '[Unit1]', 'FileName=main.cpp', '[Unit2]', 'FileName=report.cpp', '[Unit3]', 'FileName=shapes.cpp', '[Unit4]', 'FileName=shapes.h', '[Unit5]', 'FileName=report.h', '[Unit6]', 'FileName=animals.cpp', '[Unit7]', 'FileName=living.h'))
[IO.File]::WriteAllLines("$profile_\devcpp.ini", @('[Options]', 'UseClangd=1', 'UseCMake=0', "ClangdPath=$Clangd", 'Dark=1', 'Style=10',
    '[Python]', 'UsePyright=1', "NodePath=$PythonTools\node.exe", "PyrightPath=$PythonTools\package\langserver.index.js"))

$p = Start-Process $Exe -ArgumentList "-c `"$profile_`" `"$demo\Explore.dev`" `"$demo\report.cpp`" `"$demo\shapes.cpp`" `"$demo\animals.cpp`" `"$demo\supplier.py`" `"$demo\tool.py`" `"$demo\main.cpp`" `"$demo\chain.c`"" -WorkingDirectory $demo -PassThru
$children = @()
try {
    $null = $p.Handle
    $script:main = [IntPtr]::Zero
    [void](Wait-For { $w = [LapisIde]::TopWindows($p.Id) | Where-Object { $_ -match 'chain\.c - Lapis\+\+' } | Select-Object -First 1
        if ($w) { $script:main = [IntPtr][long]($w -split '\|')[0]; $true } } 20000)
    if ($main -eq [IntPtr]::Zero) { throw 'The IDE did not open' }
    [void][IdeInput]::ShowWindow($main, 3)
    [void][IdeInput]::SetForegroundWindow($main)
    Start-Sleep -Milliseconds 800

    function Windows([string]$title, [string]$class = '*') {
        [IdeInput]::Children($main) | Where-Object { [IdeInput]::Title($_) -like $title -and [IdeInput]::Class($_) -like $class -and [IdeInput]::IsWindowVisible($_) }
    }
    function Press-Button([string]$title) {
        $b = Windows $title 'Button' | Select-Object -First 1
        if (!$b) { throw "No visible button $title" }
        $r = [IdeInput]::Bounds($b)
        [void][IdeInput]::Click([int](($r.L + $r.R) / 2), [int](($r.T + $r.B) / 2), $false)
    }
    function Status { $s = Windows '*' | Where-Object { [IdeInput]::Title($_) -match '^(Outlines of|Asking about|Cancelled:|No language server)|every question was answered|is incomplete|no name at the cursor' } | Select-Object -First 1
        if ($s) { [IdeInput]::Title($s) } else { '' } }
    # The text that tells what the view shows.
    function Summary { $s = Windows '*' | Where-Object { [IdeInput]::Title($_) -match '^(Around |Relationships found|No route|Validated route|Possible route|Potential dependents|Choose a symbol|From |To |Select a symbol|Both ends|The text has changed|The relationships of|[\w.]+: \d+ (symbol|class))' -and [IdeInput]::Class($_) -match 'Static' } | Select-Object -First 1
        if ($s) { [IdeInput]::Title($s) } else { '' } }
    function Sees([string]$pattern, [int]$ms = 15000) { Wait-For { $script:saw = Summary; $script:saw -match $pattern } $ms }
    function Lists { @([IdeInput]::Children($main) | Where-Object { [IdeInput]::Class($_) -eq 'SysListView32' -and [IdeInput]::IsWindowVisible($_) } | Sort-Object { [IdeInput]::Bounds($_).T }) }
    function Rows { @([LapisIde]::ListViewRows((Lists)[-1], 5)) }
    # The canvas says what is selected. It is the largest plain window with a text.
    function Canvas { [IdeInput]::Children($main) | Where-Object { [IdeInput]::Class($_) -eq 'Window' -and [IdeInput]::Title($_) -and [IdeInput]::IsWindowVisible($_) } |
        Sort-Object { $r = [IdeInput]::Bounds($_); -($r.R - $r.L) * ($r.B - $r.T) } | Select-Object -First 1 }
    function Spoken { [IdeInput]::Title((Canvas)) }
    function Says([string]$pattern, [int]$ms = 3000) { Wait-For { $script:spoke = Spoken; $script:spoke -match $pattern } $ms }
    function Key([int]$vk, [bool]$ctrl = $false) { [IdeInput]::Key($main, $vk, $ctrl, $false, $false); Start-Sleep -Milliseconds 120 }
    function Focus-Canvas { Press-Button 'Spider&web'; Start-Sleep -Milliseconds 250 }
    # The boxes of the explorer, from the left. The first one is the mode.
    function Choose([int]$box, [int]$item) {
        $boxes = @(Windows '*' 'LCLComboBox' | Where-Object { [IdeInput]::GetParent([IdeInput]::GetParent($_)) -eq $script:panel } | Sort-Object { [IdeInput]::Bounds($_).T * 10000 + [IdeInput]::Bounds($_).L })
        if ($boxes.Count -le $box) { throw "No box $box among $($boxes.Count) of $(@(Windows '*' '*ombo*').Count): $((Windows '*' '*ombo*') | ForEach-Object { [IdeInput]::Describe($_) })" }
        [void][LapisIde]::SendMessage([IntPtr]$boxes[$box], [uint32]0x14E, [IntPtr]$item, [IntPtr]::Zero)
        [void][LapisIde]::SendMessage([IdeInput]::GetParent($boxes[$box]), [uint32]0x111, [IntPtr](1 -shl 16), [IntPtr]$boxes[$box])
    }
    function Pick([string]$name) {
        $edit = Windows '*' 'Edit' | Where-Object { [IdeInput]::Bounds($_).L -gt [IdeInput]::Bounds((Canvas)).L } | Select-Object -First 1
        [LapisIde]::SetText($edit, $name)
        Start-Sleep -Milliseconds 250
        $rows = @([LapisIde]::ListViewRows((Lists)[0], 1))
        $at = 0..([Math]::Max(0, $rows.Count - 1)) | Where-Object { $rows[$_] -match "^$name\b" } | Select-Object -First 1
        if ($null -eq $at) { Check $false "the search finds $name in: $($rows -join ' / ')"; return }
        [LapisIde]::SelectListViewRows((Lists)[0], @($at))
        Start-Sleep -Milliseconds 250
        if (!(Says "^(\+ )?$name\b")) { Check $false "$name is selected: $spoke" }
    }
    function File-Name { ([IdeInput]::Title($main) -replace ' - Lapis\+\+.*$', '' | Split-Path -Leaf) }
    function Quiet { Wait-For { $script:said = Status; $said -match 'every question was answered|is incomplete' } 60000 | Out-Null; Start-Sleep -Milliseconds 700 }
    # Each symbol on the way takes some questions, and only a few are sent in a second. The
    # number of tries says nothing then, so it is the time that is limited.
    function Ask-Until([string]$pattern) {
        $watch = [Diagnostics.Stopwatch]::StartNew(); $times = 0
        while (!(Sees $pattern 1500) -and $watch.ElapsedMilliseconds -lt 60000) { Press-Button 'Ask further'; $times++; Quiet }
        "  asked further $times times, $($watch.ElapsedMilliseconds) ms"
    }
    function Put-Caret([int]$line, [int]$back) {
        [IdeInput]::Key($main, 0x24, $true, $false, $false)
        for ($i = 1; $i -lt $line; $i++) { [IdeInput]::Key($main, 0x28, $false, $false, $false) }
        [IdeInput]::Key($main, 0x23, $false, $false, $false)
        for ($i = 0; $i -lt $back; $i++) { [IdeInput]::Key($main, 0x25, $false, $false, $false) }
    }
    function Show-File([string]$name) {
        Press-Button '&Source'; Start-Sleep -Milliseconds 300
        for ($i = 0; $i -lt 8 -and (File-Name) -ne $name; $i++) { [IdeInput]::Key($main, 0x09, $true, $false, $false); Start-Sleep -Milliseconds 250 }
        Check ((File-Name) -eq $name) "$name is shown"
    }
    function Shot([string]$name) { [IdeInput]::Save($main, "$OutputDir\$name.png") }

    # Visualize: what the files have to do with each other, on top of the structure.
    Invoke-IdeMenu $main '^View > Spiderweb$' | Out-Null
    Check (Wait-For { Windows 'Explore from here' 'Button' } 10000) 'the explorer appears'
    $script:panel = [IdeInput]::GetParent([IdeInput]::GetParent((Windows 'Explore from here' 'Button' | Select-Object -First 1)))
    Check (Wait-For { (Status) -match '^Outlines of (\d+) of \1 open files' } 60000) "the outlines are there: $(Status)"
    Check (Sees 'Relationships found in 7 of 7 open files.*drawn') "the map: $saw"
    Start-Sleep -Milliseconds 1500
    Shot 'map'
    $rows = @([LapisIde]::ListViewRows((Lists)[0], 1))
    [LapisIde]::SelectListViewRows((Lists)[0], @(0..($rows.Count - 1) | Where-Object { $rows[$_] -match '^main\.cpp' } | Select-Object -First 1))
    Focus-Canvas
    Check (Says '^main\.cpp, file') "a file is selected: $spoke"
    Key 0x20
    Check (Says 'contains main\.cpp') "its membership is still there: $spoke"
    Key 0x20
    Check (Says 'main\.cpp uses report\.(cpp|h).*not validated') "then its relationship: $spoke"
    Start-Sleep -Milliseconds 400
    Check (@(Rows).Count -gt 0 -and !((Rows) -notmatch 'main.*print_all|Not fully known')) "the list has the places of it: $((Rows) -join ' / ')"
    Key 0x0D
    Check (Wait-For { (File-Name) -eq 'main.cpp' -and !(Windows 'Explore from here' 'Button') }) "Enter goes to the place: $(File-Name)"

    # A closed header is a boundary. Open it from the include report itself.
    Focus-Canvas
    for ($i = 0; $i -lt 6 -and (Spoken) -notmatch '^main.cpp includes report.h'; $i++) { Key 0x20 }
    Check (Says '^main.cpp includes report.h.*not followed') "closed header on the map: $spoke"
    Check (Wait-For { @(Rows)[0] -match '^main.cpp \| includes \| report.h .*not validated' }) "its directive: $((Rows) -join ' / ')"
    [LapisIde]::SelectListViewRows((Lists)[-1], @(0))
    Start-Sleep -Milliseconds 300
    Press-Button 'Go to target'
    Check (Wait-For { (File-Name) -eq 'report.h' }) 'the header is open'
    Focus-Canvas
    $rows = @([LapisIde]::ListViewRows((Lists)[0], 1))
    [LapisIde]::SelectListViewRows((Lists)[0], @(0..($rows.Count - 1) | Where-Object { $rows[$_] -match '^main\.cpp' } | Select-Object -First 1))
    Check (Wait-For { (Rows) -match 'main.cpp \| includes \| report.h .*(?<!not )validated with' } 20000) "the map has a resolved include: $((Rows) -join ' / ')"
    Press-Button 'Explore from here'
    Check (Sees '^main.cpp:') "file symbols remain available: $saw"
    Choose 3 1
    Check (Sees '^Around main.cpp.*Includes: 1 validated') "file dependencies: $saw"
    Focus-Canvas
    Press-Button 'Trace from here'
    Focus-Canvas
    Key 0x27
    Check (Says '^report.h') "Right reaches the included header: $spoke"
    Press-Button 'Trace to here'
    Check (Sees '^Validated route of 1 step: main.cpp → report.h.*Include dependencies') "file route: $saw"
    Shot 'include-trace'
    Focus-Canvas
    Key 0x27
    Check (Says '^report.h') "select header: $spoke"
    Press-Button 'Impact of this'
    Check (Sees '^Potential dependents of report.h.*2 direct.*does not make a change safe') "file impact: $saw"
    Shot 'include-impact'
    Press-Button 'Workspace'
    Check (Sees '^Relationships found') 'return to the map before analyzing a symbol'

    # Pyright reports a module token, not the imported member.
    function Select-MapFile([string]$name) {
        $files = @([LapisIde]::ListViewRows((Lists)[0], 1))
        $at = 0..($files.Count - 1) | Where-Object { $files[$_].StartsWith($name) } | Select-Object -First 1
        if ($null -eq $at) { throw "No $name in $files" }
        [LapisIde]::SelectListViewRows((Lists)[0], @($at))
        Start-Sleep -Milliseconds 300
    }
    Select-MapFile 'tool.py'
    Check (Wait-For { @((Rows) -match '^tool.py \| imports \| supplier.py .*not validated').Count -eq 2 } 20000) "module and from-import sites: $((Rows) -join ' / ')"
    Press-Button 'Explore from here'
    Check (Sees '^tool.py:') 'the Python outline remains available'
    Choose 3 1
    Check (Sees '^Around tool.py.*Imports: 1 reported') "Python dependencies: $saw"
    Focus-Canvas
    Press-Button 'Trace from here'
    Focus-Canvas
    Key 0x27
    Press-Button 'Trace to here'
    Check (Sees '^No route from tool.py to supplier.py.*unverified') "default excludes imports: $saw"
    Press-Button 'Follow unverified reports'
    Check (Sees '^Possible route.*tool.py → supplier.py.*Import hints') "module route: $saw"
    Focus-Canvas
    Key 0x27
    Press-Button 'Impact of this'
    Check (Sees '^Potential dependents of supplier.py.*0 direct.*unverified') "default impact: $saw"
    Press-Button 'Follow unverified reports'
    Check (Sees '^Potential dependents of supplier.py.*1 direct.*Import hints') "possible importers: $saw"
    Shot 'import-impact'
    Press-Button 'Workspace'
    Check (Sees '^Relationships found') 'back to the map from Python'
    Select-MapFile 'main.cpp'

    # Explore.
    Show-File 'chain.c'
    Put-Caret 2 (($chain -split "`r`n")[1].Length - 4) # at mid
    Invoke-IdeMenu $main 'Analyze Symbol in Spiderweb$' | Out-Null
    Check (Sees '^Around mid') "the view goes to the symbol: $saw"
    Quiet
    Check ($said -match '^mid') "after its analysis: $said"
    Shot 'explore'
    Check (Says '^mid · chain\.c:2, function') "it is selected, and asked about: $spoke"
    Check ([bool]((Rows) -match 'mid \| uses \| low \| chain\.c:2.*validated with')) 'the list has the validated uses'
    Key 0x27
    Check (Says '^\+ low') "Right goes to what it uses, not asked about yet: $spoke"
    Key 0x20
    Check (Says '^mid uses low, validated in 2 places') "Space goes to the relationship: $spoke"
    Start-Sleep -Milliseconds 400
    Check (!((Rows) -notmatch '^mid \|.*\| low \||Not fully known')) 'and the list to its places'
    Key 0x1B; Key 0x24
    # From one symbol to the next. What is known stays.
    Pick 'top'
    Press-Button 'Explore from here'
    Check (Sees '^Around top') "another centre: $saw"
    Quiet
    Focus-Canvas
    Check (Says '^top') "top is selected: $spoke"
    Key 0x27
    Check (Says 'mid') "mid is next to it: $spoke"
    Key 0x0D $true # Ctrl+Enter
    Start-Sleep -Milliseconds 800
    Key 0x27
    Check (Says 'low') "expanded, with what it uses: $spoke"
    Key 0x20
    Check (Says '^mid uses low, validated') "and an earlier validation is still there: $spoke"
    Shot 'expanded'
    Press-Button 'Back'
    Check (Sees '^Around mid') "Back goes to the last symbol: $saw"
    Press-Button 'Forward'
    Check (Sees '^Around top') "and Forward to the next: $saw"
    Pick 'leaf'
    Press-Button 'Explore from here'
    Check (Sees '^Around leaf\. Used by: 1 ') "Python: $saw"
    Quiet
    Focus-Canvas
    Key 0x25
    Check (Says 'branch') "branch uses leaf: $spoke"
    Key 0x0D $true # only an analysis of the user validates what it uses
    Quiet
    Focus-Canvas
    Key 0x20
    Check (Says '^branch uses leaf, validated') "and that is validated: $spoke"

    # Trace.
    Pick 'ping'
    Press-Button 'Trace from here'
    Pick 'low'
    Press-Button 'Trace to here'
    Check (Sees 'route') "a route is looked for: $saw"
    Quiet
    Ask-Until '^Validated route'
    Check (Sees '^Validated route of 3 steps: ping → top → mid → low\..*not known' 3000) "found through a cycle: $saw"
    Shot 'trace'
    Choose 1 1
    Check (Sees '^No route from ping to low.*does not show that there is none') "not the other way: $saw"
    Pick 'main'
    Press-Button 'Trace from here'
    Pick 'scale'
    Press-Button 'Trace to here'
    Choose 1 0
    Check (Sees '^No route from main to scale.*unverified') "reports are not followed by themselves: $saw"
    Shot 'trace-none'
    Press-Button 'Follow unverified reports'
    Ask-Until '^Possible route'
    Check (Sees '^Possible route through unverified reports of 4 steps: main → print_all → summary → area → scale' 3000) "only when the user wants it: $saw"
    Shot 'trace-reports'

    # Impact.
    Pick 'low'
    Press-Button 'Impact of this'
    Check (Sees '^Potential dependents of low.*: 1 direct, 1 indirect in 1 file \(chain\.c\)') "impact by validated uses: $saw"
    Check ($saw -match 'beyond the chosen depth' -and $saw -match 'does not make a change safe') 'and what it does not know'
    Choose 1 5
    Ask-Until '1 direct, 3 indirect'
    Check (Sees '1 direct, 3 indirect' 3000) "deeper, and the cycle ends: $saw"
    Shot 'impact'
    Pick 'alone'
    Press-Button 'Impact of this'
    Check (Sees '^Potential dependents of alone.*0 direct, 0 indirect.*does not make a change safe') "nobody is no proof: $saw"
    Pick 'scale'
    Press-Button 'Impact of this'
    Quiet
    Check (Sees 'dependents of scale.*unverified') "another file: $saw"
    Press-Button 'Follow unverified reports'
    Choose 1 5
    Ask-Until '1 direct, 3 indirect in 3 files'
    Check (Sees '1 direct, 3 indirect in 3 files' 3000) "across files with reports: $saw"
    Shot 'impact-reports'

    # Base classes. They are known without any analysis, and the uses never show them.
    Pick 'Duck'
    Press-Button 'Explore from here'
    Check (Sees '^Around Duck.*Used by:.*2 relationships to base or derived classes: choose Inheritance') "the uses of a class say that there is more: $saw"
    Quiet
    Choose 3 1
    Check (Sees '^Around Duck\. Derived classes: none.*Base classes: 2 validated') "two bases: $saw"
    Focus-Canvas
    Key 0x27
    Check (Says '^(\+ )?(Bird|Swimmer) ') "Right goes to a base: $spoke"
    Key 0x20
    Check (Says '^Duck derives from (Bird|Swimmer), validated') "and Space to the base clause: $spoke"
    Start-Sleep -Milliseconds 400
    Check ([bool]((Rows) -match '^Duck \| derives from \| (Bird|Swimmer) \| animals\.cpp:5.*validated with')) "with its place: $((Rows) -join ' / ')"
    Shot 'bases'
    Key 0x1B
    Pick 'Dog'
    Press-Button 'Explore from here'
    Check (Sees '^Around Dog.*Base classes: 1 validated') "through another name, and still inheritance: $saw"
    Pick 'Moss'
    Press-Button 'Explore from here'
    Check (Sees '^Around Moss.*Base classes: 1 (reported|not followed)') "a base in a header is not validated: $saw"
    Pick 'Duck'
    Press-Button 'Trace from here'
    Pick 'Animal'
    Press-Button 'Trace to here'
    Check (Sees '^Validated route of 2 steps: Duck → Bird → Animal\..*nothing about calls or overriding') "a route of base clauses: $saw"
    Shot 'bases-trace'
    Choose 2 0
    Check (Sees '^No route from Duck to Animal') "which is no route of uses: $saw"
    Choose 2 1
    Pick 'Animal'
    Press-Button 'Impact of this'
    Check (Sees '^Potential dependents of Animal.*: 2 direct, 1 indirect in 1 file \(animals\.cpp\).*Only derived classes') "what derives from it: $saw"
    Shot 'bases-impact'
    Press-Button 'Workspace'
    Check (Sees '^Relationships found') 'the map once more'
    Select-MapFile 'animals.cpp'
    Press-Button 'Explore from here'
    Check (Sees '^animals\.cpp: ') "the file: $saw"
    Press-Button 'Workspace'
    Select-MapFile 'main.cpp' # the map keeps this one for the end
    Press-Button 'Forward'
    Check (Sees '^animals\.cpp: ') "and back to it: $saw"
    Choose 4 1
    Check (Sees '^animals\.cpp: \d+ classes') "only its classes: $saw"
    Shot 'bases-file'
    Pick 'Bird'
    Press-Button 'Explore from here'
    Check (Sees '^Around Bird') "one of them: $saw"
    Show-File 'animals.cpp'
    [IdeInput]::Key($main, 0x24, $true, $false, $false)
    [IdeInput]::Type($main, '/* new */ ')
    [IdeInput]::Key($main, 0x0D, $false, $false, $false)
    Focus-Canvas
    Choose 3 1
    Check (Wait-For { (Rows) -match '^Bird \| derives from \| Animal \| animals\.cpp:5.*(?<!not )validated with' } 60000) "after an edit it is validated again by itself, one line below: $((Rows) -join ' / ')"
    Show-File 'animals.cpp'
    function Dirty { [bool]([IdeInput]::Children($main) | Where-Object { [IdeInput]::Class($_) -eq 'SysTabControl32' -and @([LapisIde]::TabCaptions($_)) -contains 'animals.cpp *' }) }
    for ($i = 0; $i -lt 40 -and (Dirty); $i++) { [IdeInput]::Key($main, 0x5A, $true, $false, $false); Start-Sleep -Milliseconds 60 }
    Check (!(Dirty)) 'that edit is undone'
    Focus-Canvas
    Start-Sleep -Milliseconds 2500 # the outlines are read again

    # An edit.
    Pick 'mid'
    Press-Button 'Explore from here'
    Check (Sees '^Around mid') "back to C: $saw"
    Quiet
    Show-File 'chain.c'
    [IdeInput]::Key($main, 0x24, $true, $false, $false)
    [IdeInput]::Type($main, '/* new */ ')
    [IdeInput]::Key($main, 0x0D, $false, $false, $false)
    Focus-Canvas
    Check (Says 'mid · chain\.c:3' 20000) "the symbol is found one line below: $spoke"
    Check (Wait-For { !((Rows) -match 'chain\.c.*(?<!not )validated with') } 5000) 'nothing from before the edit stays validated'
    Shot 'edited'
    Press-Button 'Ask further'
    Quiet
    Check (Wait-For { (Rows) -match 'mid \| uses \| low \| chain\.c:3.*(?<!not )validated with' } 20000) 'and asked again it is validated at the new place'
    Show-File 'chain.c'
    Put-Caret 3 (($chain -split "`r`n")[1].Length - 7) # behind mid
    [IdeInput]::Type($main, 'dle')
    Start-Sleep -Milliseconds 300
    Focus-Canvas
    Check (Sees '^Choose a symbol' 20000) "a renamed symbol is not guessed: $saw"
    Show-File 'chain.c'
    function Changed { [bool]([IdeInput]::Children($main) | Where-Object { [IdeInput]::Class($_) -eq 'SysTabControl32' -and @([LapisIde]::TabCaptions($_)) -contains 'chain.c *' }) }
    for ($i = 0; $i -lt 40 -and (Changed); $i++) { [IdeInput]::Key($main, 0x5A, $true, $false, $false); Start-Sleep -Milliseconds 60 }
    Check (!(Changed)) 'every edit is undone'
    Focus-Canvas
    Start-Sleep -Milliseconds 1500

    # Cancelled while the server hangs, and gone on with.
    $children = Servers $p.Id
    Check (@($children | Where-Object Name -eq 'clangd.exe').Count -eq 1 -and @($children | Where-Object Name -eq 'node.exe').Count -eq 1) "still one server for each language: $(@($children.Name) -join ', ')"
    [void](Wait-For { Pick 'top'; (Spoken) -match 'top' } 5000)
    $clangd_ = Get-Process -Id ($children | Where-Object Name -eq 'clangd.exe').ProcessId
    [void][Lapis.Pause]::NtSuspendProcess($clangd_.Handle)
    Press-Button 'Explore from here'
    Check (Wait-For { (Status) -match '^Asking about top' } 5000) "the question runs: $(Status)"
    $watch = [Diagnostics.Stopwatch]::StartNew()
    Choose 0 3
    Check (Sees '^Potential dependents of top' 3000) "the views work while the server hangs ($($watch.ElapsedMilliseconds) ms): $saw"
    Press-Button 'Cancel'
    Check (Wait-For { (Status) -match '^Cancelled' } 1000) "Cancel works: $(Status)"
    [void][Lapis.Pause]::NtResumeProcess($clangd_.Handle)
    Start-Sleep -Milliseconds 1500
    Check ((Status) -match '^Cancelled') 'and nothing goes on by itself'
    Press-Button 'Ask further'
    Quiet
    Check ($said -match 'every question was answered|is incomplete') "asked again it ends: $said"

    # Back to the structure, and to the views again.
    Press-Button 'Workspace'
    Check (Sees '^Relationships found') "the map again: $saw"
    Check (Says 'main\.cpp') "with its old selection: $spoke"
    Press-Button 'Forward'
    Check (Sees '^Potential dependents of top') "Forward returns to the views: $saw"

    # Exit in the middle of everything.
    [void][Lapis.Pause]::NtSuspendProcess($clangd_.Handle)
    Pick 'pong'
    Press-Button 'Explore from here'
    Start-Sleep -Milliseconds 100
    $watch = [Diagnostics.Stopwatch]::StartNew()
    [void][LapisIde]::PostMessage($main, 0x10, [IntPtr]::Zero, [IntPtr]::Zero)
    $gone = $p.WaitForExit(10000)
    Check $gone "the IDE exits with a stuck server after $($watch.ElapsedMilliseconds) ms"
    if (!$gone) { Shot 'exit' }
    Check (Wait-For { !(Get-Process -Id @($children.ProcessId) -ErrorAction SilentlyContinue) } 5000) 'and leaves no language server'
    Check ([IO.File]::ReadAllText("$demo\chain.c") -ceq $chain) 'chain.c is unchanged on disk'
} finally { if (!$p.HasExited) { $p.Kill() } }
"$script:failed failed. Screenshots in $OutputDir"
exit [int]($script:failed -gt 0)
