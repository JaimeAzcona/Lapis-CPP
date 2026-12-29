# Semantic discovery in the real IDE with the real clangd and Pyright: progress, reports,
# analysis of a symbol, navigation, hiding the graph, editing, cancelling and exit. The IDE
# runs on its own hidden desktop, so nothing appears on the user's screen.
#   powershell -File tests/lazarus/test-ide-discovery.ps1 [-Exe <IDE built with LAPIS_SPIDER_SEMANTICS>]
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
if (!$OutputDir) { $OutputDir = Join-Path $root ('third_party\out\ide-discovery-' + [guid]::NewGuid().ToString('N')) }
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
    & $runner 400 "powershell.exe -NoProfile -ExecutionPolicy Bypass -File `"$PSCommandPath`" -Inside -Exe `"$Exe`" -OutputDir `"$OutputDir`" -Clangd `"$Clangd`" -PythonTools `"$PythonTools`""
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
    if ($ok) { "PASS $what" } else { $script:failed++; "FAIL $what" }
}
function Wait-For([scriptblock]$test, [int]$ms = 5000) {
    $end = [DateTime]::UtcNow.AddMilliseconds($ms)
    do { if (& $test) { return $true }; Start-Sleep -Milliseconds 40 } until ([DateTime]::UtcNow -gt $end)
    $false
}
function Servers([int]$parent) { @(Get-CimInstance Win32_Process -Filter "ParentProcessId=$parent" | Where-Object { $_.Name -in 'clangd.exe', 'node.exe' }) }

$demo = Join-Path $OutputDir 'demo'; $profile_ = Join-Path $OutputDir 'profile'
foreach ($d in $demo, $profile_) { [void][IO.Directory]::CreateDirectory($d) }
$source = "#include `"helper.h`"`r`n`r`nint twice(int a) { return add(a, a); }`r`n`r`nint main() {`r`n    return twice(2) + add(2, 3);`r`n}`r`n"
[IO.File]::WriteAllText("$demo\main.cpp", $source)
[IO.File]::WriteAllText("$demo\helper.cpp", "#include `"helper.h`"`r`n`r`nint add(int a, int b) { return a + b; }`r`n")
[IO.File]::WriteAllText("$demo\helper.h", "#pragma once`r`nint add(int a, int b);`r`n")
[IO.File]::WriteAllText("$demo\tool.py", "def leaf():`n    return 1`n`n`ndef branch():`n    return leaf()`n")
[IO.File]::WriteAllText("$demo\pair.h", "#pragma once`r`nstatic int small(void) { return 1; }`r`nstatic int big(void) { return small(); }`r`n")
$body = 'caller(int a) { return leaf(a) + big(); }'
[IO.File]::WriteAllText("$demo\pair.c", "#include `"pair.h`"`r`nint leaf(int a) { return a; }`r`nint $body`r`n")
[IO.File]::WriteAllLines("$demo\Reports.dev", @('[Project]', 'Name=Reports', 'UnitCount=3', 'Type=1',
    '[Unit1]', 'FileName=main.cpp', '[Unit2]', 'FileName=helper.cpp', '[Unit3]', 'FileName=helper.h'))
[IO.File]::WriteAllLines("$profile_\devcpp.ini", @('[Options]', 'UseClangd=1', 'UseCMake=0', "ClangdPath=$Clangd", 'Dark=1', 'Style=10',
    '[Python]', 'UsePyright=1', "NodePath=$PythonTools\node.exe", "PyrightPath=$PythonTools\package\langserver.index.js"))

$p = Start-Process $Exe -ArgumentList "-c `"$profile_`" `"$demo\Reports.dev`" `"$demo\helper.cpp`" `"$demo\tool.py`" `"$demo\pair.h`" `"$demo\pair.c`" `"$demo\main.cpp`"" -WorkingDirectory $demo -PassThru
$children = @()
try {
    $null = $p.Handle
    $script:main = [IntPtr]::Zero
    [void](Wait-For { $w = [LapisIde]::TopWindows($p.Id) | Where-Object { $_ -match 'main\.cpp - Lapis\+\+' } | Select-Object -First 1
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
    function List { [IdeInput]::Children($main) | Where-Object { [IdeInput]::Class($_) -eq 'SysListView32' -and [IdeInput]::IsWindowVisible($_) } | Sort-Object { -[IdeInput]::Bounds($_).T } | Select-Object -First 1 }
    function Rows { @([LapisIde]::ListViewRows((List), 5)) }
    function File-Name { ([IdeInput]::Title($main) -replace ' - Lapis\+\+.*$', '' | Split-Path -Leaf) }
    function Ended { $script:said = Status; $said -match 'every question was answered|is incomplete' }
    # The caret before a name in the active editor: the line, then steps back from its end.
    function Put-Caret([int]$line, [int]$back) {
        [IdeInput]::Key($main, 0x24, $true, $false, $false)
        for ($i = 1; $i -lt $line; $i++) { [IdeInput]::Key($main, 0x28, $false, $false, $false) }
        [IdeInput]::Key($main, 0x23, $false, $false, $false)
        for ($i = 0; $i -lt $back; $i++) { [IdeInput]::Key($main, 0x25, $false, $false, $false) }
    }

    Invoke-IdeMenu $main '^View > Spiderweb$' | Out-Null
    Check (Wait-For { Windows 'Analyze symbol at cursor' 'Button' } 10000) 'the reports appear below the graph'
    $script:said = ''
    $ok = Wait-For { $script:said = Status; $said -match '^Outlines of (\d+) of \1 open files\.$' -and $said -notmatch ' 0 of' } 60000
    Start-Sleep -Milliseconds 300 # the list is filled five times in a second
    Check $ok "every open file is outlined by itself: $said"
    # The list follows a new size of the window a moment later, in both directions.
    function List-Fits {
        $list = List; if (!$list) { return $false }
        $inner = [IdeInput]::Bounds($list); $outer = [IdeInput]::Bounds([IdeInput]::GetParent($list))
        [Math]::Abs($inner.R - $outer.R) -le 1 -and [Math]::Abs($inner.B - $outer.B) -le 1 -and [Math]::Abs($inner.L - $outer.L) -le 1
    }
    $before = [IdeInput]::Bounds((List))
    [void][IdeInput]::ShowWindow($main, 9)
    [void][IdeInput]::MoveWindow($main, 20, 20, 900, 640, $true)
    Check (Wait-For { $now = [IdeInput]::Bounds((List)); ($now.R - $now.L) -lt ($before.R - $before.L) -and (List-Fits) } 3000) 'the list follows a smaller window'
    [void][IdeInput]::ShowWindow($main, 3)
    Check (Wait-For { $now = [IdeInput]::Bounds((List)); ($now.R - $now.L) -eq ($before.R - $before.L) -and (List-Fits) } 3000) 'and a larger one'
    $rows = Rows
    Check ([bool]($rows -match 'main.*uses.*add.*main\.cpp:6.*not validated')) "a use of add in main is reported ($($rows.Count) rows)"
    Check ([bool]($rows -match 'branch.*uses.*leaf.*tool\.py:6.*Pyright.*not validated')) 'and one of leaf in Python'
    Check (!($rows | Where-Object { $_ -match 'uses|may call' -and $_ -notmatch 'not validated' })) 'every report says that it is not validated'
    $rows | ForEach-Object { "     $_" }
    [IdeInput]::Save($main, "$OutputDir\passive.png")
    $children = Servers $p.Id
    Check (@($children | Where-Object Name -eq 'clangd.exe').Count -eq 1 -and @($children | Where-Object Name -eq 'node.exe').Count -eq 1) "one server for each language: $(@($children.Name) -join ', ')"

    # A symbol at the caret of the hidden source.
    Press-Button '&Source'; Start-Sleep -Milliseconds 500
    Put-Caret 6 10
    Invoke-IdeMenu $main 'Analyze Symbol in Spiderweb$' | Out-Null
    Check (Wait-For { Ended } 60000) "the analysis ends: $said"
    Check ($said -match '^add') 'it is about the symbol at the caret'
    $rows = Rows
    Check ([bool]($rows -match 'main.*may call.*add') -and [bool]($rows -match 'twice.*may call.*add')) "both possible callers are there ($($rows.Count) rows)"
    Check (@($rows | Select-Object -Unique).Count -eq $rows.Count) 'no report is listed twice'
    $rows | ForEach-Object { "     $_" }
    [IdeInput]::Save($main, "$OutputDir\analysis.png")

    # Navigation.
    $at = 0..($rows.Count - 1) | Where-Object { $rows[$_] -match 'main.*uses.*add' } | Select-Object -First 1
    [LapisIde]::SelectListViewRows((List), @($at))
    Start-Sleep -Milliseconds 400
    Press-Button 'Go to target'
    Check (Wait-For { (File-Name) -match '^helper\.(cpp|h)$' }) "Go to target shows the source: $(File-Name)"
    Press-Button 'Spider&web'
    Check (Wait-For { (Status) -eq $said } 5000) 'the analysis is still there in the graph'

    # Hidden and edited in the middle, then shown again.
    [LapisIde]::SelectListViewRows((List), @($at))
    Start-Sleep -Milliseconds 400
    Press-Button 'Go to place' # the caret is then at add in main.cpp
    Check (Wait-For { (File-Name) -eq 'main.cpp' }) 'Go to place shows the use'
    Start-Sleep -Milliseconds 300
    Invoke-IdeMenu $main 'Analyze Symbol in Spiderweb$' | Out-Null
    Press-Button '&Source'
    Start-Sleep -Milliseconds 1500
    Press-Button 'Spider&web'
    Check (Wait-For { Ended } 60000) "an analysis goes on by itself after the graph was hidden: $said"

    # Cancel and Resume. clangd is held for it, or the analysis ends too soon.
    $children = Servers $p.Id
    $clangd_ = Get-Process -Id ($children | Where-Object Name -eq 'clangd.exe').ProcessId
    [void][Lapis.Pause]::NtSuspendProcess($clangd_.Handle)
    Press-Button 'Analyze symbol at cursor'
    Check (Wait-For { (Status) -match '^Asking about add' } 3000) "the analysis runs: $(Status)"
    Press-Button 'Cancel'
    Check (Wait-For { (Status) -match '^Cancelled' } 1000) "Cancel works while the server hangs: $(Status)"
    Press-Button '&Source'; Start-Sleep -Milliseconds 300
    $watch = [Diagnostics.Stopwatch]::StartNew()
    [IdeInput]::Type($main, 'x')
    Check (Wait-For { [IdeInput]::Children($main) | Where-Object { [IdeInput]::Class($_) -eq 'SysTabControl32' -and @([LapisIde]::TabCaptions($_)) -contains 'main.cpp *' } } 1000) "typing works while the server hangs ($($watch.ElapsedMilliseconds) ms)"
    [IdeInput]::Key($main, 0x5A, $true, $false, $false)
    Press-Button 'Spider&web'
    [void][Lapis.Pause]::NtResumeProcess($clangd_.Handle)
    Start-Sleep -Milliseconds 2000
    Check ((Status) -match '^Cancelled') "a cancelled analysis stays cancelled: $(Status)"
    Press-Button 'Resume'
    Check (Wait-For { Ended } 60000) "Resume finishes it: $said"
    Check ([bool]((Rows) -match 'main.*may call.*add')) 'with its results'

    # A validated use, only in C and only while no header is unsaved. An analysis shows
    # its own reports, so the way to another file is its tab.
    function Show-File([string]$name) {
        Press-Button '&Source'; Start-Sleep -Milliseconds 300
        for ($i = 0; $i -lt 8 -and (File-Name) -ne $name; $i++) { [IdeInput]::Key($main, 0x09, $true, $false, $false); Start-Sleep -Milliseconds 250 }
        Check ((File-Name) -eq $name) "$name is shown"
    }
    Show-File 'pair.c'
    Put-Caret 3 $body.Length
    Invoke-IdeMenu $main 'Analyze Symbol in Spiderweb$' | Out-Null
    Check (Wait-For { (Ended) -and $said -match '^caller' } 60000) "the analysis in C ends: $said"
    Start-Sleep -Milliseconds 300
    $rows = Rows
    $rows | ForEach-Object { "     $_" }
    [IdeInput]::Save($main, "$OutputDir\validated.png")
    Check (@($rows -match 'caller \| uses \| leaf \| pair\.c:3 \| clangd: direct use, validated with its settings$').Count -eq 1) 'the use of leaf is validated'
    Check (@($rows -match '(?<!not )validated( with its settings)?$').Count -eq 1) 'and nothing else, not the call and not what the header has'
    Show-File 'pair.h'
    [IdeInput]::Key($main, 0x23, $true, $false, $false) # the end of the file
    [IdeInput]::Type($main, ' ')
    Check (Wait-For { [IdeInput]::Children($main) | Where-Object { [IdeInput]::Class($_) -eq 'SysTabControl32' -and @([LapisIde]::TabCaptions($_)) -contains 'pair.h *' } }) 'pair.h is not saved'
    Show-File 'pair.c'
    Put-Caret 3 $body.Length
    Invoke-IdeMenu $main 'Analyze Symbol in Spiderweb$' | Out-Null
    # The status can still be that of the last analysis, so wait for the reports of this one.
    Start-Sleep -Milliseconds 500
    Check (Wait-For { (Ended) -and $said -match '^caller' -and ((Rows) -match 'may call') } 60000) "the analysis ends again: $said"
    Start-Sleep -Milliseconds 500
    $rows = Rows
    $rows | ForEach-Object { "     $_" }
    Check ([bool]($rows -match 'pair\.h is not saved')) 'the reason is shown'
    Check ([bool]($rows -match 'caller.*may call.*leaf.*not validated') -and !($rows -match '(?<!not )validated( with its settings)?$')) 'with an unsaved header nothing is validated'
    Show-File 'pair.h'
    [IdeInput]::Key($main, 0x5A, $true, $false, $false)
    Show-File 'main.cpp'
    Put-Caret 6 10
    Press-Button 'Spider&web'
    $watch = [Diagnostics.Stopwatch]::StartNew()
    Check (Wait-For { Windows 'Analyze symbol at cursor' 'Button' } 5000) "the reports are shown again after $($watch.ElapsedMilliseconds) ms"

    # Exit during an analysis, while the server hangs.
    [void][Lapis.Pause]::NtSuspendProcess($clangd_.Handle)
    Press-Button 'Analyze symbol at cursor'
    Start-Sleep -Milliseconds 300
    $asked = Status
    $watch = [Diagnostics.Stopwatch]::StartNew()
    [void][LapisIde]::PostMessage($main, 0x10, [IntPtr]::Zero, [IntPtr]::Zero)
    $gone = $p.WaitForExit(10000)
    Check ($gone -and $asked -match '^Asking') "the IDE exits during an analysis with a stuck server after $($watch.ElapsedMilliseconds) ms"
    if (!$gone) { [IdeInput]::Save($main, "$OutputDir\exit.png") }
    Check (Wait-For { !(Get-Process -Id @($children.ProcessId) -ErrorAction SilentlyContinue) } 5000) 'and leaves no language server'
    Check ([IO.File]::ReadAllText("$demo\main.cpp") -ceq $source) 'main.cpp is unchanged on disk'
} finally { if (!$p.HasExited) { $p.Kill() } }
"$script:failed failed. Screenshots in $OutputDir"
exit [int]($script:failed -gt 0)
