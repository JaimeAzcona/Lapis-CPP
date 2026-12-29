#requires -Version 7.3
# Create unsigned, test-only packages. No execution of Windows Installer actions.
param([Parameter(Mandatory)][string]$Installed, [Parameter(Mandatory)][string]$Output)
$ErrorActionPreference = 'Stop'
$root = Split-Path (Split-Path $PSScriptRoot)
$Installed = (Resolve-Path -LiteralPath $Installed).Path
if (!(Test-Path "$Installed\lapis-installed.txt") -or (Test-Path "$Installed\config-lazarus")) { throw 'Use the pristine installed fixture extracted by test-release-package' }
$Output = [IO.Path]::GetFullPath($Output)
[void](New-Item -ItemType Directory -Path $Output)
$stage = "$Output\stage"
Copy-Item -LiteralPath $Installed -Destination $stage -Recurse
$meta = Get-Content "$stage\distribution.json" -Raw | ConvertFrom-Json
$v = [version]$meta.version
$meta.version = "$($v.Major).$($v.Minor).$($v.Build+1)"
$meta | ConvertTo-Json -Depth 6 | Set-Content "$stage\distribution.json" -Encoding utf8NoBOM
Set-Content "$stage\test-upgrade.txt" 'Only for disposable installer tests.'
foreach ($kind in 'upgrade','rollback') {
    & "$PSHOME\pwsh.exe" -NoProfile -NonInteractive -File "$root\scripts\new-lapis-msi.ps1" -Stage $stage -Destination "$Output\$kind.msi" -Version $meta.version
    if ($LASTEXITCODE) { throw "$kind fixture authoring failed" }
}
# Execute the script inside the transaction, then fail before finalization.
# The type 19 action only displays an error and returns failure.
function Invoke-Method($object,$method,[object[]]$values=@()) {
    $object.GetType().InvokeMember($method,'InvokeMethod',$null,$object,$values)
}
$installer = New-Object -ComObject WindowsInstaller.Installer
$db = $null
try {
    $db = Invoke-Method $installer OpenDatabase @("$Output\rollback.msi",1)
    foreach ($sql in @(
        'CREATE TABLE ~CustomAction~ (~Action~ CHAR(72) NOT NULL, ~Type~ SHORT NOT NULL, ~Source~ CHAR(72), ~Target~ CHAR(255) PRIMARY KEY ~Action~)',
        "INSERT INTO ~CustomAction~ (~Action~,~Type~,~Target~) VALUES ('LapisFail',19,'LAPIS_TEST_ROLLBACK')",
        "INSERT INTO ~InstallExecuteSequence~ (~Action~,~Sequence~) VALUES ('InstallExecute',6500)",
        "INSERT INTO ~InstallExecuteSequence~ (~Action~,~Sequence~) VALUES ('LapisFail',6550)"
    )) {
        $view = Invoke-Method $db OpenView @($sql.Replace('~',[char]96))
        try {
            [void](Invoke-Method $view Execute)
        } finally {
            try { [void](Invoke-Method $view Close) }
            finally { [void][Runtime.InteropServices.Marshal]::FinalReleaseComObject($view) }
        }
    }
    [void](Invoke-Method $db Commit)
} finally {
    # Release the writable database before returning it to the caller.
    if ($db) { [void][Runtime.InteropServices.Marshal]::FinalReleaseComObject($db) }
    [void][Runtime.InteropServices.Marshal]::FinalReleaseComObject($installer)
}
Write-Host "TEST ONLY. Guest fixtures in $Output for $($meta.version)"
