# Only run on a disposable GitHub-hosted Windows runner.
$ErrorActionPreference = 'Stop'
if ($env:GITHUB_ACTIONS -ne 'true' -or $env:RUNNER_ENVIRONMENT -ne 'github-hosted' -or !$env:RUNNER_TEMP) {
    throw 'This check installs the public release and is only for a disposable GitHub runner'
}
function Fetch-Verified($Url, $Path, $Sha256) {
    Invoke-WebRequest -Uri $Url -OutFile $Path
    if ((Get-FileHash -LiteralPath $Path).Hash -ne $Sha256) { throw "Download hash mismatch: $Path" }
}
function Run-Installer($Path, $Label) {
    $p = Start-Process -FilePath $Path -ArgumentList @('/VERYSILENT', '/SUPPRESSMSGBOXES', '/SP-', '/NORESTART', ('/LOG="' + (Join-Path $env:RUNNER_TEMP "$Label.log") + '"')) -Wait -PassThru
    if ($p.ExitCode -ne 0) {
        Get-Content -LiteralPath (Join-Path $env:RUNNER_TEMP "$Label.log") -Tail 60 -ErrorAction SilentlyContinue
        throw "$Label failed (exit $($p.ExitCode))"
    }
}
$null = Add-Type -AssemblyName System.IO.Compression.FileSystem
$project = Split-Path $PSScriptRoot
$artifacts = Join-Path $project 'artifacts'
$release = Join-Path $artifacts 'release'
$portable = @(Get-ChildItem -LiteralPath $artifacts -Filter '*-release-net48-portable.zip')
$payload = @(Get-ChildItem -LiteralPath $artifacts -Directory -Filter '*-build-release-net48')
if ($portable.Count -ne 1 -or $payload.Count -ne 1) { throw 'Expected one frozen payload and ZIP' }
$version = (Get-Content -LiteralPath (Join-Path $payload[0].FullName 'BUILD-INFO.json') -Raw | ConvertFrom-Json).version
$binary = Join-Path $payload[0].FullName 'WorkIsland.exe'
if ($version -ne '0.1.25' -or (Get-Item $binary).VersionInfo.FileVersion -ne '0.1.25.26') { throw "Unexpected release version: $version" }
$compilerInstaller = Join-Path $env:RUNNER_TEMP 'innosetup-7.1.0-x64.exe'
$compilerDir = Join-Path $env:RUNNER_TEMP 'work-island-inno-7.1.0'
Fetch-Verified 'https://github.com/jrsoftware/issrc/releases/download/is-7_1_0/innosetup-7.1.0-x64.exe' $compilerInstaller '0362a383ed217d4c4239b5933866dd96d3eb2102737da92f80f6057a4b40df2f'
$p = Start-Process -FilePath $compilerInstaller -ArgumentList @('/VERYSILENT','/SUPPRESSMSGBOXES','/SP-','/NORESTART','/CURRENTUSER',('/DIR="' + $compilerDir + '"')) -Wait -PassThru
if ($p.ExitCode -ne 0) { throw "Inno Setup installation failed: $($p.ExitCode)" }
$installerName = 'WorkIsland-0.1.25-win-x64-release-net48-setup'
& (Join-Path $PSScriptRoot 'build-installer.ps1') -BuiltinFramework -Compiler (Join-Path $compilerDir 'ISCC.exe') -PayloadDir $payload[0].FullName -OutputDir $release -PackageName $installerName
$setup = Join-Path $release "$installerName.exe"
$previous = Join-Path $env:RUNNER_TEMP 'previous-work-island-setup.exe'
Fetch-Verified 'https://github.com/Yoturnfish/Work-Island/releases/download/windows-v0.1.24/WorkIsland-0.1.24-win-x64-20261113-net48-r2-setup.exe' $previous '3d58d29a6f9926ca6c0cca442840e77564ecb2fb2211f0a5eca6f05f690eda79'
$app = Join-Path $env:LOCALAPPDATA 'Programs\WorkIsland'
$data = Join-Path $env:LOCALAPPDATA 'WorkIsland'
if ((Test-Path $app) -or (Test-Path $data)) { throw 'Runner already has a Work Island installation or data' }
Run-Installer $previous 'old-install'
$exe = Join-Path $app 'WorkIsland.exe'
if ((Get-Item $exe).VersionInfo.FileVersion -ne '0.1.24.25') { throw 'Wrong version installed before upgrade' }
New-Item -ItemType Directory -Path $data -Force | Out-Null
$state = Join-Path $data 'state.json'
$session = [ordered]@{id='22675a44-a10f-470c-a6d0-cbcaab375997';applicationIdentifier='acceptance.exe';applicationName='Acceptance';categoryRawValue='other';dayKey='2026-12-07';startedAt='2026-12-07T09:00:00+00:00';endedAt='2026-12-07T09:30:00+00:00';effectiveSeconds=1800}
[ordered]@{schemaVersion=2;settings=@{goalSeconds=7200;paused=$true;hasCompletedOnboarding=$true;rules=@()};sessions=@($session)} | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath $state
$before = (Get-FileHash -LiteralPath $state).Hash
Run-Installer $setup 'new-upgrade'
if ((Get-Item $exe).VersionInfo.FileVersion -ne '0.1.25.26' -or (Get-FileHash $exe).Hash -ne (Get-FileHash $binary).Hash) { throw 'Wrong executable after upgrade' }
if ((Get-FileHash -LiteralPath $state).Hash -ne $before) { throw 'Upgrade changed user data bytes' }
$shortcut = Join-Path ([Environment]::GetFolderPath('Programs')) 'Work Island\Work Island.lnk'
if (!(Test-Path -LiteralPath $shortcut)) { throw 'Start menu shortcut is missing after upgrade' }
Run-Installer (Join-Path $app 'unins000.exe') 'uninstall'
if ((Test-Path $exe) -or (Get-FileHash -LiteralPath $state).Hash -ne $before) { throw 'Uninstall failed or changed user data' }
Write-Host 'Verified: public 0.1.24 to 0.1.25 upgrade, binary hash, Start menu shortcut and data preservation on install/uninstall.'
Copy-Item -LiteralPath $portable[0].FullName -Destination $release
Remove-Item -LiteralPath ($setup + '.build.json')
Get-ChildItem -LiteralPath $release -File | Sort-Object Name | ForEach-Object { '{0}  {1}' -f (Get-FileHash -LiteralPath $_.FullName).Hash.ToLowerInvariant(), $_.Name } | Set-Content -LiteralPath (Join-Path $release 'SHA256SUMS.txt') -Encoding ascii
