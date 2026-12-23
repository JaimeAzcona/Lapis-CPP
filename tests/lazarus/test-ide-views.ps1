# Switching between Source and Spiderweb in the real IDE, judged by what a person
# would see and type. The IDE runs on its own hidden desktop, so nothing appears
# on the user's screen and their input is not touched. Physical input and a real
# screen reader still need a person.
param([string]$Exe, [string]$OutputDir, [switch]$Inside)
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
if (!$Exe) { $Exe = Join-Path $root 'third_party\out\IDE\devcpp.exe' }
$Exe = (Resolve-Path -LiteralPath $Exe).Path
if (!$OutputDir) { $OutputDir = Join-Path $root ('third_party\out\ide-views-' + [guid]::NewGuid().ToString('N')) }
$OutputDir = [IO.Path]::GetFullPath($OutputDir)
if (!$Inside) {
    if (Test-Path -LiteralPath $OutputDir) { throw "Use a fresh output directory: $OutputDir" }
    [void][IO.Directory]::CreateDirectory($OutputDir)
    $runner = Join-Path $OutputDir 'HiddenDesktop.exe'
    Add-Type -Path (Join-Path $PSScriptRoot 'HiddenDesktop.cs') -OutputAssembly $runner -OutputType ConsoleApplication
    & $runner 150 "powershell.exe -NoProfile -ExecutionPolicy Bypass -File `"$PSCommandPath`" -Inside -Exe `"$Exe`" -OutputDir `"$OutputDir`""
    exit $LASTEXITCODE
}
Import-Module (Join-Path $root 'tests\ide\IdeDriver.psm1') -Force
Add-Type -Path (Join-Path $PSScriptRoot 'IdeInput.cs') -ReferencedAssemblies System.Drawing, UIAutomationClient, UIAutomationTypes
[IdeInput]::UsePixels()
$script:failed = 0
function Check([bool]$ok, [string]$what) {
    if ($ok) { "PASS $what" } else { $script:failed++; "FAIL $what" }
}
function Wait-For([scriptblock]$test, [int]$ms = 5000) {
    $end = [DateTime]::UtcNow.AddMilliseconds($ms)
    do { if (& $test) { return $true }; Start-Sleep -Milliseconds 40 } until ([DateTime]::UtcNow -gt $end)
    $false
}

$demo = Join-Path $OutputDir 'demo'; $other = Join-Path $OutputDir 'other'; $profile_ = Join-Path $OutputDir 'profile'
foreach ($d in $demo, $other, $profile_) { [void][IO.Directory]::CreateDirectory($d) }
$source = "#include `"helper.h`"`r`n`r`nint main() {`r`n    int   total = add(2, 3);`r`n    return total - 5;`r`n}`r`n"
[IO.File]::WriteAllText("$demo\main.cpp", $source)
[IO.File]::WriteAllText("$demo\helper.cpp", "int add(int a, int b) { return a + b; }`r`n")
[IO.File]::WriteAllText("$demo\helper.h", "int add(int a, int b);`r`n")
[IO.File]::WriteAllText("$other\main.cpp", "int main() { return 1; }`r`n")
[IO.File]::WriteAllLines("$demo\Views.dev", @('[Project]', 'Name=Views', 'UnitCount=3', 'Type=1',
    '[Unit1]', 'FileName=main.cpp', 'Folder=App', '[Unit2]', 'FileName=helper.cpp', 'Folder=Library',
    '[Unit3]', 'FileName=helper.h', 'Folder=Library'))
[IO.File]::WriteAllLines("$profile_\devcpp.ini", @('[Options]', 'UseClangd=0', 'UseCMake=0', 'Dark=1', 'Style=10', '[Python]', 'UsePyright=0'))

$p = Start-Process $Exe -ArgumentList "-c `"$profile_`" `"$demo\Views.dev`"" -WorkingDirectory $demo -PassThru
try {
    $null = $p.Handle
    $script:main = [IntPtr]::Zero
    [void](Wait-For { $w = [LapisIde]::TopWindows($p.Id) | Where-Object { $_ -match 'main\.cpp - Lapis\+\+' } | Select-Object -First 1
        if ($w) { $script:main = [IntPtr][long]($w -split '\|')[0]; $true } } 20000)
    if ($main -eq [IntPtr]::Zero) { throw 'The IDE did not open' }
    [void][IdeInput]::ShowWindow($main, 3)
    [void][IdeInput]::SetForegroundWindow($main)
    Start-Sleep -Milliseconds 800

    function Windows([string]$class, [string]$title = '*') {
        [IdeInput]::Children($main) | Where-Object { [IdeInput]::Class($_) -eq $class -and [IdeInput]::Title($_) -like $title -and [IdeInput]::IsWindowVisible($_) }
    }
    function Press-Button([string]$title) {
        $b = Windows 'Button' $title | Select-Object -First 1
        if (!$b) { throw "No visible button $title" }
        $r = [IdeInput]::Bounds($b)
        [void][IdeInput]::Click([int](($r.L + $r.R) / 2), [int](($r.T + $r.B) / 2), $false)
    }
    function File-Name { ([IdeInput]::Title($main) -replace ' - Lapis\+\+.*$', '') }
    function Tab-Names { @([LapisIde]::TabCaptions($tabs)) }
    # The active document is on top, takes the keyboard and has the expected path.
    function Check-Source([string]$path, [string]$what) {
        $ok = Wait-For { (File-Name) -eq $path -and [IdeInput]::Seen($tabs) -eq 100 -and [IdeInput]::IsChild($tabs, [IdeInput]::Focus($main)) } 3000
        Check $ok "$what [file $(File-Name | Split-Path -Leaf), editor uncovered $([IdeInput]::Seen($tabs))%, focus in editor $([IdeInput]::IsChild($tabs, [IdeInput]::Focus($main)))]"
    }
    function Show-Graph {
        Invoke-IdeMenu $main '^View > Spiderweb$' | Out-Null
        $script:canvas = [IntPtr]::Zero
        [void](Wait-For { $script:canvas = [IdeInput]::Focus($main); [IdeInput]::Title($script:canvas) -like 'Workspace structure*' -or [IdeInput]::Title($script:canvas) -match ', file|contains' })
        [void](Wait-For { (Windows 'SysListView32').Count -ge 1 -and (Windows 'Button' 'Close Spiderweb') })
        Start-Sleep -Milliseconds 400
    }

    $script:tabs = [IdeInput]::Children($main) | Where-Object { [IdeInput]::Class($_) -eq 'SysTabControl32' -and @([LapisIde]::TabCaptions($_)) -contains 'main.cpp' } | Select-Object -First 1
    $left = [IdeInput]::Children($main) | Where-Object { [IdeInput]::Class($_) -eq 'SysTabControl32' -and @([LapisIde]::TabCaptions($_)) -contains 'Views.dev' } | Select-Object -First 1
    $tree = [IdeInput]::Children($left) | Where-Object { [IdeInput]::IsWindowVisible($_) } | Select-Object -Last 1
    $box = [IdeInput]::Bounds($tree)
    # App, main.cpp, Library, helper.cpp, helper.h. The row height follows the font.
    $rowHeight = 24
    function Open-Row([int]$row) { [void][IdeInput]::Click($box.L + 70, $box.T + $rowHeight * $row + 14, $true) }
    $menuY = [IdeInput]::ClientTop($main) - 12
    $bar = [IdeInput]::Pixel($main, -40, $menuY)
    $white = { param($c) $c -match '^f[0-9a-f]f[0-9a-f]f[0-9a-f]$' }

    # Views. Switching must not move the rest of the window.
    $places = { ($tree, $left, (Windows 'Button' 'Compile') | ForEach-Object { [IdeInput]::Describe($_) }) -join ' ' }
    $placed = & $places
    for ($i = 1; $i -le 3; $i++) {
        Show-Graph
        Check ([IdeInput]::Seen($canvas) -eq 100 -and [IdeInput]::Seen($tabs) -eq 0) "the graph covers the editor, round $i"
        Press-Button '&Source'
        Check-Source "$demo\main.cpp" "Source shows the editor, round $i"
        Check ([IdeInput]::Seen((Windows 'Button' 'Spider&web')) -eq 100) "Spiderweb stays available, round $i"
    }
    Check ((& $places) -eq $placed) 'switching views moves neither the toolbar nor the project tree'
    [IdeInput]::Save($main, "$OutputDir\source.png")
    Check (@([IdeInput]::Children($main) | Where-Object { [IdeInput]::Title($_) -in 'SpiderwebHost', 'StructuralSpiderweb' }).Count -eq 0) 'no internal name is used as a caption'
    [IdeInput]::Type($main, 'x')
    Check ((Tab-Names) -contains 'main.cpp *') 'typing in the restored editor reaches it'
    [IdeInput]::Key($main, 0x5A, $true, $false, $false)
    [void](Wait-For { (Tab-Names) -contains 'main.cpp' } 1500)

    # Files from the project tree.
    Open-Row 3; Check-Source "$demo\helper.cpp" 'the project tree opens a file from Source'
    Open-Row 1; Check-Source "$demo\main.cpp" 'the project tree returns to an open file'
    Show-Graph
    Open-Row 3; Check-Source "$demo\helper.cpp" 'the project tree shows an open file from the graph'
    Show-Graph
    Open-Row 4; Check-Source "$demo\helper.h" 'the project tree opens a new file from the graph'
    $e = [IdeInput]::Bounds([IdeInput]::Focus($main)); $m = [IdeInput]::Bounds($main)
    $corner = [IdeInput]::Pixel($main, $e.R - $m.L - 8, [int](($e.T + $e.B) / 2) - $m.T)
    Check (!(& $white $corner)) "an editor opened over the graph has a dark scroll bar ($corner)"
    Check ((Tab-Names).Count -eq 3) "each file has one tab: $((Tab-Names) -join ', ')"
    [void][IdeInput]::Click($box.L + 70, $box.T + $rowHeight + 14, $false)
    Start-Sleep -Milliseconds 700
    [IdeInput]::Key($main, 13, $false, $false, $false)
    Check-Source "$demo\main.cpp" 'Enter opens the file selected in the project tree'

    # Files from the graph. Click across the canvas until the file is named.
    Show-Graph
    $c = [IdeInput]::Bounds($canvas); $spot = $null
    :search for ($x = $c.R - 120; $x -gt $c.L; $x -= 90) {
        for ($y = $c.T + 20; $y -lt $c.B; $y += 26) {
            [void][IdeInput]::Click($x, $y, $false); Start-Sleep -Milliseconds 25
            if ([IdeInput]::Title($canvas) -match 'helper\.cpp' -and [IdeInput]::Title($canvas) -notmatch 'contains') { $spot = $x, $y; break search }
        }
    }
    Check ($null -ne $spot) 'helper.cpp can be found in the graph with the mouse'
    if ($spot) {
        Start-Sleep -Milliseconds 700
        $before = (Tab-Names).Count
        [void][IdeInput]::Click($spot[0], $spot[1], $true)
        Check-Source "$demo\helper.cpp" 'a double-click in the graph opens the file'
        Check ((Tab-Names).Count -eq $before) 'opening from the graph reuses the document'
        Press-Button 'Spider&web'
        Check (Wait-For { [IdeInput]::Seen($canvas) -eq 100 }) 'the graph is available after opening a file'
    }

    # What a screen reader receives.
    [IdeInput]::WatchNames($p.Id, $canvas)
    [IdeInput]::Listen($canvas)
    [void][IdeInput]::Named(); [void][IdeInput]::Heard(); [void][IdeInput]::Renamed()
    [IdeInput]::Key($main, 0x25, $false, $false, $false); Start-Sleep -Milliseconds 300
    $names = [IdeInput]::Named()
    Check ($names.Count -ge 1 -and $names[-1] -notmatch ':\\' -and $names[-1].Length -lt 80) "an arrow key reports a short new name: $($names -join ' | ')"
    $uia = [IdeInput]::Renamed()
    Check ($uia.Count -eq 1 -and $uia[0] -eq $names[-1]) "UI Automation delivers the same name once: $($uia -join ' | ')"
    Check ([IdeInput]::UiaName($canvas) -eq [IdeInput]::Title($canvas)) "UI Automation reads the name: $([IdeInput]::UiaName($canvas))"
    [IdeInput]::Key($main, 0x27, $false, $false, $false); Start-Sleep -Milliseconds 300
    [void][IdeInput]::Named(); [void][IdeInput]::Heard()
    [IdeInput]::Key($main, 0x20, $false, $false, $false); Start-Sleep -Milliseconds 600
    $names = [IdeInput]::Named(); $said = [IdeInput]::Heard()
    Check ([bool]($names -match ' contains ')) "Space reports the membership as the new name: $($names -join ' | ')"
    Check ([bool]($said -match ' contains ')) "Space also raises a spoken notification: $($said -join ' | ')"

    # The hidden source.
    $canvasFocus = [IdeInput]::Focus($main) -eq $canvas
    $open = [LapisIde]::TopWindows($p.Id).Count
    [IdeInput]::Key($main, 0x49, $true, $true, $false); [IdeInput]::Key($main, 0x52, $true, $false, $false)
    foreach ($k in 0x72, 0x73, 0x2E) { [IdeInput]::Key($main, $k, $false, $false, $false) }
    [IdeInput]::Type($main, 'abc'); [IdeInput]::Key($main, 0x56, $true, $false, $false)
    Start-Sleep -Milliseconds 500
    Check ($canvasFocus -and [LapisIde]::TopWindows($p.Id).Count -eq $open) 'source commands open no dialog over the graph'
    Check (!((Tab-Names) -match '\*')) 'keys on the graph change no hidden source'
    Check (!(& $white ([IdeInput]::Pixel($main, -40, $menuY)))) "the menu bar keeps its dark end with the graph shown ($bar, then $([IdeInput]::Pixel($main, -40, $menuY)))"
    [IdeInput]::Save($main, "$OutputDir\graph.png")

    # The terminal, typed as keys, beside the graph and beside the source.
    Invoke-IdeMenu $main '^View > Toggle Integrated Terminal' | Out-Null
    Start-Sleep -Milliseconds 2500
    foreach ($view in 'graph', 'source') {
        if ($view -eq 'source') { Press-Button '&Source'; Start-Sleep -Milliseconds 500 }
        $t = [IdeInput]::Focus($main)
        $r = [IdeInput]::Bounds((Windows 'SysTabControl32' | Sort-Object { -[IdeInput]::Bounds($_).T } | Select-Object -First 1))
        [void][IdeInput]::Click([int](($r.L + $r.R) / 2), [int](($r.T + $r.B) / 2), $false); Start-Sleep -Milliseconds 200
        [IdeInput]::Type($main, "echo sources-with-$view > typed-$view.txt")
        [IdeInput]::Key($main, 13, $false, $false, $false)
        [void](Wait-For { (Test-Path "$demo\typed-$view.txt") -and (Get-Item "$demo\typed-$view.txt").Length -gt 0 } 6000)
        $text = if (Test-Path "$demo\typed-$view.txt") { (Get-Content -Raw "$demo\typed-$view.txt") } else { '' }
        Check ("$text".Trim() -eq "sources-with-$view") "typed characters reach the terminal beside the $view ('$("$text".Trim())')"
        [IdeInput]::Save($main, "$OutputDir\terminal-$view.png")
        $shown = if ($view -eq 'graph') { $canvas } else { $tabs }
        Check ([IdeInput]::Seen($shown) -eq 100) "the $view stays in view beside the terminal"
    }
    Check (!((Tab-Names) -match '\*')) 'terminal typing changes no source'
    Check ([IO.File]::ReadAllText("$demo\main.cpp") -ceq $source) 'main.cpp is unchanged on disk'

    # Tabs that do not fit get two arrows.
    [IdeInput]::Resize($main, 620, 700); Start-Sleep -Milliseconds 600
    $arrows = @(Windows 'msctls_updown32')
    $m = [IdeInput]::Bounds($main)
    $colours = @($arrows | ForEach-Object { $r = [IdeInput]::Bounds($_); [IdeInput]::Pixel($main, $r.L - $m.L + 4, $r.T - $m.T + 4) })
    Check ($arrows.Count -ge 1 -and !($colours -match '^[d-f].[d-f].[d-f].$')) "the arrows beside overflowing tabs are dark ($($colours -join ', '))"
    [IdeInput]::Save($main, "$OutputDir\narrow.png")

    # Two different files with one name.
    $second = Start-Process $Exe -ArgumentList "-c `"$profile_-2`" `"$demo\Views.dev`" `"$other\main.cpp`"" -WorkingDirectory $demo -PassThru
    try {
        $script:w2 = $null
        [void](Wait-For { $script:w2 = [LapisIde]::TopWindows($second.Id) | Where-Object { $_ -match 'other\\main\.cpp - Lapis' } | Select-Object -First 1; $w2 } 20000)
        $m2 = [IntPtr][long]($w2 -split '\|')[0]
        $names = @([IdeInput]::Children($m2) | Where-Object { [IdeInput]::Class($_) -eq 'SysTabControl32' } | ForEach-Object { [LapisIde]::TabCaptions($_) } | Where-Object { $_ -like 'main.cpp*' })
        Check (($names -join ',') -eq 'main.cpp (demo),main.cpp (other)') "tabs tell two files with one name apart: $($names -join ', ')"
        Start-Sleep -Milliseconds 500
        [IdeInput]::Save($m2, "$OutputDir\namesakes.png")
    } finally { if (!$second.HasExited) { $second.Kill() } }
    if ($p.HasExited) { Check $false 'the IDE is still running' }
} finally { if (!$p.HasExited) { $p.Kill() } }
"$script:failed failed. Screenshots in $OutputDir"
exit [int]($script:failed -gt 0)
