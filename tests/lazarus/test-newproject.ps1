# Called by test-lcl.ps1 -Fixture NewProject before the build loop. Dir is an empty disposable folder.
# Leaves "Lapis New.dev" open with main.cpp in the editor.
param([IntPtr]$Main, [Diagnostics.Process]$Process, [string]$Dir, [ValidateSet('Create','Search')][string]$Stage = 'Create')
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'IdeDialogs.ps1')
$p = $Process
$dev = Join-Path $Dir 'Lapis New.dev'
$unit = Join-Path $Dir 'main.cpp'
function Get-ProjectFiles {
    @(Get-ChildItem -LiteralPath $Dir -File | Where-Object { $_.Extension -in '.dev', '.cpp', '.c', '.h' } |
        ForEach-Object Name)
}
function Get-Handle([IntPtr]$parent, [string]$pattern) {
    $entry = [LapisIde]::Children($parent) | Where-Object { $_ -match $pattern } | Select-Object -First 1
    if (!$entry) { throw "Expected $pattern. $([LapisIde]::Children($parent))" }
    [IntPtr][long]($entry -split '\|')[0]
}
function Click([IntPtr]$button) { [void][LapisIde]::PostMessage($button, 0xf5, [IntPtr]::Zero, [IntPtr]::Zero) }
# Opens File > New Project, picks the console template, names it and presses OK or Cancel.
function Invoke-NewProject([string]$button) {
    Invoke-IdeMenu $Main '^File > New Project'
    $dialog = Wait-LclWindow $p '\|Window\|New Project$'
    $list = Get-Handle $dialog '\|LCLListBox\|'
    if ([LapisIde]::SendMessage($list, 0x18b, [IntPtr]::Zero, [IntPtr]::Zero).ToInt32() -lt 15) { throw 'Templates missing' }
    # LB_SELECTSTRING: first item starting with the text.
    if ([LapisIde]::SendMessageStr($list, 0x18c, [IntPtr](-1), 'Console Application').ToInt32() -lt 0) {
        throw 'No console template'
    }
    $cpp = Get-Handle $dialog '\|Button\|C&\+\+ Project$'
    if ([LapisIde]::SendMessage($cpp, 0xf0, [IntPtr]::Zero, [IntPtr]::Zero).ToInt32() -ne 1) { throw 'C++ is not the default' }
    [LapisIde]::SetText((Get-Handle $dialog '\|Edit\|Project\d+$'), 'Lapis New')
    Click (Get-Handle $dialog "\|Button\|$button$")
}
# LCL draws TTreeView itself, so read the project tab caption: the .dev name, or "Project" when none is open.
function Get-ProjectTab {
    foreach ($tc in [LapisIde]::Children($Main) | Where-Object { $_ -match '\|SysTabControl32\|' }) {
        $caps = [LapisIde]::TabCaptions([IntPtr][long]($tc -split '\|')[0])
        if ($caps -contains 'Project' -or ($caps | Where-Object { $_ -like '*.dev' })) {
            return @($caps | Where-Object { $_ -eq 'Project' -or $_ -like '*.dev' })[0]
        }
    }
    throw 'No project tab'
}
function Wait-Title([string]$pattern) {
    $deadline = (Get-Date).AddSeconds(15)
    while ([LapisIde]::Title($Main) -notmatch $pattern) {
        if ($p.HasExited -or (Get-Date) -gt $deadline) { throw "Title $([LapisIde]::Title($Main)) does not match $pattern" }
        Start-Sleep -Milliseconds 150
    }
}

if ($Stage -eq 'Search') {
    # Search > Find and Replace in the open main.cpp (TFindForm's find and replace pages).
    function Set-SearchText([IntPtr]$dialog, [string[]]$values) {
        $combos = @([LapisIde]::Children($dialog) | Where-Object { $_ -match '\|(LCL)?ComboBox\|' } |
            ForEach-Object { [IntPtr][long]($_ -split '\|')[0] } | Sort-Object { [LclLayout]::Top($_) })   # find field first
        if ($combos.Count -ne $values.Count) { throw "Expected $($values.Count) search fields. $([LapisIde]::Children($dialog))" }
        for ($i = 0; $i -lt $values.Count; $i++) {
            # Type like a user: LCL keeps its own copy of the combo text, updated by edit notifications.
            $edit = [IntPtr][long](([LapisIde]::Children($combos[$i]) | Where-Object { $_ -match '\|Edit\|' } |
                Select-Object -First 1) -split '\|')[0]
            [void][LapisIde]::SendMessage($edit, 0xb1, [IntPtr]::Zero, [IntPtr](-1))   # EM_SETSEL all
            foreach ($ch in $values[$i].ToCharArray()) {
                [void][LapisIde]::SendMessage($edit, 0x102, [IntPtr][int]$ch, [IntPtr]::Zero)   # WM_CHAR
            }
            if ([LapisIde]::Text($combos[$i]) -ne $values[$i]) { throw "Search field $i reads '$([LapisIde]::Text($combos[$i]))'" }
        }
    }
    Invoke-IdeMenu $Main '^Search > Find\.\.\.$'
    $dialog = Wait-LclWindow $p '\|Window\|Find Text$'
    Set-SearchText $dialog @('lapis_missing')
    Click (Get-Handle $dialog '\|Button\|&Find$')
    $box = Wait-LclWindow $p '\|(Window|#32770)\|Information$'
    $buttons = @([LapisIde]::Children($box) | Where-Object { $_ -match '\|Button\|' })
    if ($buttons.Count -lt 1) { throw "Unexpected not-found message. $([LapisIde]::Children($box))" }
    $ok = [LapisIde]::Children($box) | Where-Object { $_ -match '\|Button\|&?OK$' } | Select-Object -First 1
    if (!$ok) { $ok = $buttons[0] }
    Click ([IntPtr][long]($ok -split '\|')[0])
    $deadline = (Get-Date).AddSeconds(5)
    while ([LapisIde]::TopWindows($p.Id) | Where-Object { $_ -match '\|Information$' }) {
        if ((Get-Date) -gt $deadline) { throw "Not-found message did not close. $([LapisIde]::Children($box))" }
        Start-Sleep -Milliseconds 150
    }
    Write-Host '[PASS] Find reports a missing string'
    Invoke-IdeMenu $Main '^Search > Replace\.\.\.$'
    $dialog = Wait-LclWindow $p '\|Window\|Replace Text$'
    Set-SearchText $dialog @('return 0', 'return 7')
    # The caret may be past the match after the builds: search the entire scope.
    Click (Get-Handle $dialog '\|Button\|Entire scope$')
    Start-Sleep -Milliseconds 200
    Click (Get-Handle $dialog '\|Button\|Replace &All$')
    $deadline = (Get-Date).AddSeconds(5)
    while (-not ([LapisIde]::Children($Main) | Where-Object { $_ -match '\|SysTabControl32\|' } |
            Where-Object { [LapisIde]::TabCaptions([IntPtr][long]($_ -split '\|')[0]) -contains 'main.cpp *' })) {
        if ((Get-Date) -gt $deadline) { throw "Replace All did not modify the editor. $(([LapisIde]::TopWindows($p.Id) | ForEach-Object { [LapisIde]::Children([IntPtr][long]($_ -split '\|')[0]) | ForEach-Object { [LapisIde]::Text([IntPtr][long]($_ -split '\|')[0]) } }) -join ' / ') | $(([LapisIde]::Children($Main) | Where-Object { $_ -match '\|SysTabControl32\|' } | ForEach-Object { [LapisIde]::TabCaptions([IntPtr][long]($_ -split '\|')[0]) }) -join ', ')" }
        Start-Sleep -Milliseconds 150
    }
    Write-Host '[PASS] Replace All changed the buffer'
    # The dialog's options (here Entire scope) become the defaults in devcpp.ini.
    $ini = Get-Content -LiteralPath (Join-Path $Dir 'config\devcpp.ini')
    $find = $ini[([array]::IndexOf($ini, '[Find]') + 1)..($ini.Count - 1)]
    if ($ini -notcontains '[Find]' -or $find -notcontains 'EntireScope=1' -or $find -notcontains 'MatchCase=0') {
        throw "Find options not saved. $ini"
    }
    Write-Host '[PASS] Find options saved as defaults'
    return
}
Invoke-NewProject 'Cancel'
Start-Sleep -Milliseconds 600
if ((Get-ProjectFiles).Count -or ([LapisIde]::TopWindows($p.Id) | Where-Object { $_ -match '\|#32770\|' })) {
    throw 'Cancel in the template dialog continued'
}
Invoke-NewProject 'OK'
Invoke-FileDialog $p 'Save New Project' ''
Start-Sleep -Milliseconds 600
if ((Get-ProjectFiles).Count) { throw "Cancel in the save dialog wrote $(Get-ProjectFiles)" }
Write-Host '[PASS] New Project cancelled in both dialogs without writing files'

[IO.File]::WriteAllText($unit, 'int existing;')
Invoke-NewProject 'OK'
Invoke-FileDialog $p 'Save New Project' $dev
$box = Wait-LclWindow $p '\|(Window|#32770)\|Error$'
$message = ([LapisIde]::Children($box) | ForEach-Object { ($_ -split '\|', 3)[2] }) -join ' '
$buttons = @([LapisIde]::Children($box) | Where-Object { $_ -match '\|Button\|' })
if ($buttons.Count -ne 1) { throw "Unexpected error dialog. $([LapisIde]::Children($box))" }
Click ([IntPtr][long]($buttons[0] -split '\|')[0])
Start-Sleep -Milliseconds 600
if ((Test-Path -LiteralPath $dev) -or [IO.File]::ReadAllText($unit) -ne 'int existing;' -or (Get-ProjectFiles).Count -ne 1) {
    throw "Existing unit not protected. $(Get-ProjectFiles) $message"
}
Remove-Item -LiteralPath $unit
Write-Host '[PASS] existing main.cpp kept and no project written'

Invoke-NewProject 'OK'
Invoke-FileDialog $p 'Save New Project' $dev
Wait-Title ('^' + [regex]::Escape($unit) + ' - ')
$ini = Get-Content -LiteralPath $dev
foreach ($line in 'Name=Lapis New', 'Type=1', 'IsCpp=1', 'UnitCount=1', 'FileName=main.cpp', 'CompileCpp=1') {
    if ($ini -notcontains $line) { throw "Missing $line in the new project. $ini" }
}
if ((Get-FileHash $unit).Hash -ne (Get-FileHash (Join-Path (Split-Path $PSScriptRoot | Split-Path) 'Templates\ConsoleApp_cpp.txt')).Hash) {
    throw 'main.cpp differs from the template'
}
if ((Get-ProjectTab) -ne 'Lapis New.dev') { throw "Project not open: $(Get-ProjectTab)" }
Write-Host '[PASS] console project created, saved and opened'

Invoke-IdeMenu $Main '^File > Close Project$'
Wait-Title '^Lapis\+\+ 0\.1\.0$'
if ((Get-ProjectTab) -ne 'Project') { throw 'Close Project kept the project' }
Invoke-IdeMenu $Main '^File > Open'
Invoke-FileDialog $p 'Open.*' $dev
Wait-Title ('^' + [regex]::Escape($unit) + ' - ')
if ((Get-ProjectTab) -ne 'Lapis New.dev') { throw 'Project not reopened' }
Write-Host '[PASS] project closed and reopened from disk'

$hash = (Get-FileHash $dev).Hash
Invoke-NewProject 'OK'
Invoke-LclAnswer $p 'No' 10
Start-Sleep -Milliseconds 600
if ([LapisIde]::TopWindows($p.Id) | Where-Object { $_ -match '\|#32770\|' }) { throw 'Save dialog shown after No' }
if ((Get-FileHash $dev).Hash -ne $hash -or (Get-ProjectTab) -ne 'Lapis New.dev') { throw 'Declining changed the open project' }
Write-Host '[PASS] declining to close the open project keeps it'
Invoke-NewProject 'OK'
Invoke-LclAnswer $p 'Yes' 10
Invoke-FileDialog $p 'Save New Project' ''
Start-Sleep -Milliseconds 600
if ((Get-FileHash $dev).Hash -ne $hash -or (Get-ProjectTab) -ne 'Lapis New.dev') { throw 'Destination cancel closed the existing project' }
Write-Host '[PASS] destination cancel keeps the existing project open'

$blocked = Join-Path $Dir 'destination collision'
[void][IO.Directory]::CreateDirectory($blocked)
$blockedUnit = Join-Path $blocked 'main.cpp'
$blockedProject = Join-Path $blocked 'Lapis New.dev'
[IO.File]::WriteAllText($blockedUnit, 'int existing;')
Invoke-NewProject 'OK'
Invoke-LclAnswer $p 'Yes' 10
Invoke-FileDialog $p 'Save New Project' $blockedProject
$box = Wait-LclWindow $p '\|(Window|#32770)\|Error$'
$button = Get-Handle $box '\|Button\|'
Click $button
Wait-Title ('^' + [regex]::Escape($unit) + ' - ')
if ((Get-ProjectTab) -ne 'Lapis New.dev' -or (Get-FileHash $dev).Hash -ne $hash -or
    [IO.File]::ReadAllText($blockedUnit) -ne 'int existing;' -or (Test-Path -LiteralPath $blockedProject)) {
    throw 'A refused destination changed the original project or files'
}
Write-Host '[PASS] destination collision keeps the existing project and editor open'

# Project > Add to Project and Remove from Project rewrite only the unit sections.
$header = Join-Path $Dir 'helper.h'
Set-Content -LiteralPath $header -Value '#pragma once' -Encoding ascii
Invoke-IdeMenu $Main '^Project > Add to Project'
Invoke-FileDialog $p 'Add to Project' $header
$deadline = (Get-Date).AddSeconds(10)
while ((Get-Content -LiteralPath $dev) -notcontains 'UnitCount=2') {
    if ((Get-Date) -gt $deadline) { throw "helper.h not added. $(Get-Content -LiteralPath $dev)" }
    Start-Sleep -Milliseconds 150
}
$ini = Get-Content -LiteralPath $dev
foreach ($line in '[Unit2]', 'FileName=helper.h', 'Name=Lapis New') {
    if ($ini -notcontains $line) { throw "Missing $line after adding a unit. $ini" }
}
Write-Host '[PASS] Add to Project writes a second unit'
Invoke-IdeMenu $Main '^File > Open'
Invoke-FileDialog $p 'Open.*' $header
Wait-Title ('^' + [regex]::Escape($header) + ' - ')
Invoke-IdeMenu $Main '^Project > Remove from Project'
$dialog = Wait-LclWindow $p '\|Window\|Remove from project$'
$list = Get-Handle $dialog '\|LCLListBox\|'
if ([LapisIde]::SendMessage($list, 0x18b, [IntPtr]::Zero, [IntPtr]::Zero).ToInt32() -ne 2) { throw 'Expected two units to remove' }
[void][LapisIde]::SendMessage($list, 0x185, [IntPtr]0, [IntPtr](-1))   # LB_SETSEL: clear
[void][LapisIde]::SendMessage($list, 0x185, [IntPtr]1, [IntPtr]1)      # select helper.h
Click (Get-Handle $dialog '\|Button\|&Remove$')
$deadline = (Get-Date).AddSeconds(10)
while ((Get-Content -LiteralPath $dev) -notcontains 'UnitCount=1') {
    if ((Get-Date) -gt $deadline) { throw "helper.h not removed. $(Get-Content -LiteralPath $dev)" }
    Start-Sleep -Milliseconds 150
}
$ini = Get-Content -LiteralPath $dev
if ($ini -contains 'FileName=helper.h' -or $ini -notcontains 'FileName=main.cpp' -or !(Test-Path -LiteralPath $header)) {
    throw "Remove from Project removed the wrong unit or the file. $ini"
}
Wait-Title ('^' + [regex]::Escape($unit) + ' - ')
Remove-Item -LiteralPath $header
Write-Host '[PASS] Remove from Project keeps the file on disk and closes its editor'

# Execute > Parameters stores the project's arguments; the host field is only for DLL projects.
Invoke-IdeMenu $Main '^Execute > Parameters'
$dialog = Wait-LclWindow $p '\|Window\|Parameters$'
$edits = @([LapisIde]::Children($dialog) | Where-Object { $_ -match '\|Edit\|' } |
    ForEach-Object { [IntPtr][long]($_ -split '\|')[0] } | Sort-Object { [LclLayout]::Top($_) })
if ($edits.Count -ne 2) { throw "Expected argument and host fields. $([LapisIde]::Children($dialog))" }
if ([LclLayout]::IsWindowEnabled($edits[1])) { throw 'Host application enabled for a console project' }
[LapisIde]::SetText($edits[0], 'alpha "two words"')
Click (Get-Handle $dialog '\|Button\|OK$')
$deadline = (Get-Date).AddSeconds(10)
while ((Get-Content -LiteralPath $dev) -notcontains 'CommandLine=alpha "two words"') {
    if ((Get-Date) -gt $deadline) { throw "Arguments not saved. $(Get-Content -LiteralPath $dev)" }
    Start-Sleep -Milliseconds 150
}
Write-Host '[PASS] Execute > Parameters saves the project arguments'

# Project Options: the General and Version Info pages write their keys, and the later
# GCC and Clang builds then link the generated private resource and manifest.
Invoke-IdeMenu $Main '^Project > Project Options'
$dialog = Wait-LclWindow $p '\|Window\|Project Options$'
foreach ($box in 'Support Windows XP Themes', 'Include version info in project', 'Compiler log autosave:') {
    $handle = Get-Handle $dialog "\|Button\|$([regex]::Escape($box))$"
    if ([LapisIde]::SendMessage($handle, 0xf0, [IntPtr]::Zero, [IntPtr]::Zero).ToInt32() -ne 0) { throw "$box already set" }
    [void][LapisIde]::SendMessage($handle, 0xf5, [IntPtr]::Zero, [IntPtr]::Zero)   # BM_CLICK
}
Click (Get-Handle $dialog '\|Button\|OK$')
$deadline = (Get-Date).AddSeconds(10)
while ((Get-Content -LiteralPath $dev) -notcontains 'IncludeVersionInfo=1') {
    if ((Get-Date) -gt $deadline) { throw "Project options not saved. $(Get-Content -LiteralPath $dev)" }
    Start-Sleep -Milliseconds 150
}
if ((Get-Content -LiteralPath $dev) -notcontains 'SupportXPThemes=1' -or (Get-Content -LiteralPath $dev) -notcontains 'LogOutputEnabled=1') {
    throw 'XP themes or log option not saved'
}
Write-Host '[PASS] Project Options saves General, Output and Version Info settings'
