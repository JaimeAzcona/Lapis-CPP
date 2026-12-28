# Collect native gate artifacts before preparation step 0 is sealed.
# Requires the usual clean candidate build from test-all and a hidden desktop runner.
param([Parameter(Mandatory)][string]$Preparation,
      [Parameter(Mandatory)][string]$Hidden, [switch]$OnlyUi)
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$prep = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Preparation)
$Hidden = (Resolve-Path -LiteralPath $Hidden).Path
function Hash([string]$p) { (Get-FileHash -LiteralPath $p -Algorithm SHA256).Hash.ToLowerInvariant() }
function Json([string]$p, $v) {
    [IO.File]::WriteAllText($p, ($v | ConvertTo-Json -Depth 8), (New-Object Text.UTF8Encoding $false))
}
function Text([string]$p, [string]$v) {
    [IO.File]::WriteAllText($p, $v, (New-Object Text.UTF8Encoding $false))
}
function Logged([string]$log, [scriptblock]$run) {
    $old = $ErrorActionPreference
    try {
        $ErrorActionPreference = 'Continue'
        & $run 2>&1 | Out-File -LiteralPath $log -Encoding utf8
        $code = $LASTEXITCODE
    } finally { $ErrorActionPreference = $old }
    if ($code -ne 0) { throw "Native collector exited $code, see $log" }
}
function Hidden-Run([int]$seconds, [string]$command) {
    # Windows PowerShell must resolve its own modules when invoked from pwsh.
    $modules = $env:PSModulePath
    try {
        Remove-Item Env:PSModulePath -ErrorAction SilentlyContinue
        & $Hidden $seconds $command
    } finally { $env:PSModulePath = $modules }
}
Push-Location $root
try {
    if (git status --porcelain -- Source tests scripts) { throw 'Candidate source is dirty' }
    $candidate = "$(git rev-parse HEAD)"
    $tree = "$(git rev-parse HEAD:Source)"
    $tests = "$(git rev-parse HEAD:tests)"
    $scripts = "$(git rev-parse HEAD:scripts)"
    $typing = "$prep/gates/typing"; $ui = "$prep/gates/ui"
    if ((Test-Path $typing) -or (Test-Path $ui)) { throw 'Gate output already exists' }
    [void][IO.Directory]::CreateDirectory($typing)
    [void][IO.Directory]::CreateDirectory($ui)
    $identity = @{ candidate=$candidate; source_tree=$tree; tests_tree=$tests; scripts_tree=$scripts }
    $sdk = "$root/third_party/lazarus/sdk/{app}"
    $bin = "$sdk/fpc/3.2.2/bin/x86_64-win64"
    if (!$OnlyUi) {
    $slot = "$root/third_party/out/gate-audit-$([guid]::NewGuid().ToString('N'))"
    [void][IO.Directory]::CreateDirectory($slot)
    [void][IO.Directory]::CreateDirectory("$slot/units")
    $oldPath = $env:Path
    try {
        $env:Path = "$bin;$sdk;$oldPath"
        Logged "$typing/build.log" {
            & "$sdk/lazbuild.exe" "--pcp=$root/third_party/lazarus/config" "--lazarusdir=$sdk" "--compiler=$bin/fpc.exe" --os=win64 --cpu=x86_64 --widgetset=win32 --build-all --no-write-project "--opt=-dSPIDER_MEMORY_AUDIT -o$slot/devcpp.exe -FU$slot/units" Source/Lazarus/Lapis.lpi
        }
    } finally { $env:Path = $oldPath }
    Copy-Item -LiteralPath "$slot/devcpp.exe" -Destination "$typing/devcpp.exe"
    $audit = Hash "$typing/devcpp.exe"
    Json "$typing/build.json" ($identity + @{ executable_sha256=$audit; build='SPIDER_MEMORY_AUDIT'; exit=0 })
    $typingArgs = "-NoProfile -ExecutionPolicy Bypass -File `"$PSScriptRoot/measure-spider-typing.ps1`" -OutputDir `"$typing/native`" -Exe `"$slot/devcpp.exe`" -Rounds 5 -Keys 120 -Units 10000 -Ime off"
    Logged "$typing/run.log" {
        Hidden-Run 900 "powershell.exe $typingArgs"
    }
    Json "$typing/run.json" ($identity + @{ executable_sha256=$audit; ime='off'; rounds=5; keys_per_round=120; units=10000; frequency=[Diagnostics.Stopwatch]::Frequency; exit=0 })
    }

    # Build the UI image here so an old IDE binary cannot inherit this identity.
    $uiSlot = "$root/third_party/out/gate-ui-$([guid]::NewGuid().ToString('N'))"
    [void][IO.Directory]::CreateDirectory("$uiSlot/units")
    $oldPath = $env:Path
    try {
        $env:Path = "$bin;$sdk;$oldPath"
        Logged "$ui/build.log" {
            & "$sdk/lazbuild.exe" "--pcp=$root/third_party/lazarus/config" "--lazarusdir=$sdk" "--compiler=$bin/fpc.exe" --os=win64 --cpu=x86_64 --widgetset=win32 --build-all --no-write-project "--opt=-o$uiSlot/devcpp.exe -FU$uiSlot/units" Source/Lazarus/Lapis.lpi
        }
    } finally { $env:Path = $oldPath }
    $exe = "$uiSlot/devcpp.exe"
    Copy-Item -LiteralPath $exe -Destination "$ui/devcpp.exe"
    $uiHash = Hash "$ui/devcpp.exe"
    if ((Hash $exe) -ne $uiHash) { throw 'UI executable copy differs' }
    Json "$ui/build.json" ($identity + @{ executable_sha256=$uiHash; build='normal'; exit=0 })
    $script = [IO.File]::ReadAllText("$PSScriptRoot/test-ide-views.ps1")
    function Replace-Once([string]$from, [string]$to) {
        if ([regex]::Matches($script, [regex]::Escape($from)).Count -ne 1) { throw "UI probe anchor changed: $from" }
        $script.Replace($from, $to)
    }
    # Preserve the original source directory when executing the instrumented copy.
    $script = $script.Replace('$PSScriptRoot', ("'" + $PSScriptRoot.Replace("'", "''") + "'"))
    $script = Replace-Once '$p = Start-Process $Exe' '$script:gateSampler = $null; $p = Start-Process $Exe'
    $check = 'function Check([bool]$ok, [string]$what) {'
    $mark = @'
$script:gateMarks = New-Object 'Collections.Generic.List[string]'
$script:gateMarks.Add('qpc,ok,what64')
function Check([bool]$ok, [string]$what) {
    $stamp = [Diagnostics.Stopwatch]::GetTimestamp()
    $encoded = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($what))
    $script:gateMarks.Add("$stamp,$([int]$ok),$encoded")
'@
    $script = Replace-Once $check $mark
    $anchor = "if (`$main -eq [IntPtr]::Zero) { throw 'The IDE did not open' }"
    $replacement = $anchor + '; $script:gateSampler = [GateUiSampler]::new($main, "$OutputDir/samples.csv")'
    $script = Replace-Once $anchor $replacement
    $script = Replace-Once '} finally { if (!$p.HasExited) { $p.Kill() } }' '} finally { [IO.File]::WriteAllLines("$OutputDir/marks.csv", $script:gateMarks); if ($script:gateSampler) { $script:gateSampler.Dispose() }; if (!$p.HasExited) { $p.Kill() } }'
    Text "$ui/views-probe.ps1" $script
    # The sampler class must be loaded in the hidden PowerShell process.
    $script = [IO.File]::ReadAllText("$ui/views-probe.ps1")
    $script = $script.Replace('Import-Module (Join-Path', ('Add-Type -Path ' + "'" + "$PSScriptRoot/GateUiSampler.cs".Replace("'", "''") + "'" + "`nImport-Module (Join-Path"))
    Text "$ui/views-probe.ps1" $script
    $viewArgs = "-NoProfile -ExecutionPolicy Bypass -File `"$ui/views-probe.ps1`" -Inside -Exe `"$exe`" -OutputDir `"$ui/native`""
    Logged "$ui/views.log" { Hidden-Run 150 "powershell.exe $viewArgs" }
    Move-Item -LiteralPath "$ui/native/samples.csv" -Destination "$ui/samples.csv"
    Move-Item -LiteralPath "$ui/native/marks.csv" -Destination "$ui/marks.csv"
    Move-Item -LiteralPath "$ui/native/samples.csv.image.sha256" -Destination "$ui/image.sha256"
    if ((Hash $exe) -ne $uiHash -or (Get-Content "$ui/image.sha256" -Raw).Trim() -ne $uiHash) { throw 'UI executable identity changed' }
    Json "$ui/run.json" ($identity + @{ executable_sha256=$uiHash; frequency=[Diagnostics.Stopwatch]::Frequency; exit=0; sampler='WM_NULL' })
    if (git status --porcelain -- Source tests scripts) { throw 'Candidate source changed during collection' }
    if ("$(git rev-parse HEAD)" -ne $candidate) { throw 'Candidate changed during collection' }
} finally { Pop-Location }
