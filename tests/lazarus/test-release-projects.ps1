# No downloads or GUI. Use the SDK and toolchains already present under ThirdParty.
param([string]$ThirdParty, [switch]$Toolchains, [string]$Python, [string]$ToolchainRoot)
$ErrorActionPreference = 'Stop'
$repo = Split-Path (Split-Path $PSScriptRoot)
if (!$ThirdParty) { $ThirdParty = Join-Path $repo third_party }
$sdk = (Resolve-Path -LiteralPath "$ThirdParty\lazarus\sdk\{app}").Path
$bin = "$sdk\fpc\3.2.2\bin\x86_64-win64"
$out = (New-Item -ItemType Directory -Path "$repo\third_party\out\projects-$([guid]::NewGuid().ToString('N').Substring(0,8))").FullName
$app = (New-Item -ItemType Directory -Path "$out\Portable Lapis").FullName
$oldPath = $env:Path
$oldCC = $env:CC
$oldCXX = $env:CXX
Push-Location $repo
try {
    $env:Path = "$bin;$sdk;$oldPath"
    $options = @('-n','-Mdelphi','-FcUTF8','-B','-gl','-Cr','-Co','-Ci','-FuSource','-FuSource\Lazarus',
        "-Fu$sdk\components\lazutils\lib\x86_64-win64","-Fu$sdk\lcl\units\x86_64-win64",
        "-Fu$sdk\lcl\units\x86_64-win64\win32","-Fu$sdk\packager\units\x86_64-win64",
        "-Fu$sdk\fpc\3.2.2\units\x86_64-win64\*","-FU$out","-FE$out")
    & "$bin\fpc.exe" @options Source/Lazarus/LclNewProject.pas
    if ($LASTEXITCODE) { throw 'Dialog compilation failed' }
    & "$bin\fpc.exe" @options tests/lazarus/ReleaseProjectTests.lpr
    if ($LASTEXITCODE) { throw 'Project test compilation failed' }
    Copy-Item "$out\ReleaseProjectTests.exe" $app
    New-Item -ItemType File "$app\lapis-portable.txt" | Out-Null
    & "$app\ReleaseProjectTests.exe" --missing
    if ($LASTEXITCODE) { throw 'Missing-template test failed' }
    Copy-Item -LiteralPath "$repo\Templates" -Destination $app -Recurse
    & "$app\ReleaseProjectTests.exe"
    if ($LASTEXITCODE) { throw 'New Project tests failed' }
    if ($Python) {
        & "$app\ReleaseProjectTests.exe" --python (Resolve-Path -LiteralPath $Python).Path
        if ($LASTEXITCODE) { throw 'Python starter test failed' }
    }
    if ($Toolchains) {
        $env:CC = $null
        $env:CXX = $null
        if (!$ToolchainRoot) { $ToolchainRoot = Join-Path $ThirdParty toolchains }
        foreach ($tool in 'winlibs-gcc','llvm-mingw') {
            $tools = (Resolve-Path -LiteralPath "$ToolchainRoot\$tool\bin").Path
            $env:Path = "$tools;$env:SystemRoot\System32;$env:SystemRoot"
            & "$app\ReleaseProjectTests.exe" $tool $tools
            if ($LASTEXITCODE) { throw "Generated project build failed with $tool" }
        }
    }
    Write-Host "Disposable projects in $out"
} finally {
    Pop-Location
    $env:Path = $oldPath
    $env:CC = $oldCC
    $env:CXX = $oldCXX
}
