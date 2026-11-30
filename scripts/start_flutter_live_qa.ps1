#Requires -Version 7.0
param(
    [switch]$ConfirmIsolatedEnvironment,
    [string]$BackendPath="$PSScriptRoot/../backend/build/Debug/vedasentio_backend.exe",
    [string]$FlutterPath="$PSScriptRoot/../mobile/build/windows/x64/runner/Debug/vedasentio_mobile.exe",
    [Security.SecureString]$Password,
    [switch]$NoLaunch
)
$ErrorActionPreference='Stop'
. "$PSScriptRoot/flutter_live_qa_common.ps1"
if (-not $ConfirmIsolatedEnvironment) {throw 'Pass -ConfirmIsolatedEnvironment to create disposable QA.'}
if (-not $NoLaunch -and -not (Test-Path -LiteralPath $FlutterPath)) {throw 'Build the explicit debug Flutter QA first, or use -NoLaunch for tests.'}
if (-not $NoLaunch) {
    $configPath="$PSScriptRoot/../mobile/windows/flutter/ephemeral/generated_config.cmake"
    $config=if (Test-Path $configPath) {Get-Content $configPath -Raw} else {''}
    $qaFlag=[Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes('VEDASENTIO_QA_DISABLE_PUSH=true'))
    $apiFlag=[Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes('VEDASENTIO_API_BASE_URL=http://127.0.0.1:18080'))
    if (-not (Test-Path -LiteralPath $FlutterPath) -or $config -notmatch 'FLUTTER_TARGET=[^"\r\n]*lib[\\/]+main\.dart' -or
        -not $config.Contains($qaFlag) -or -not $config.Contains($apiFlag)) {
        throw 'Build the normal lib/main.dart Windows debug app with the documented QA flags before launching; integration_test overwrites its output.'
    }
}
$createdId=$null
try {
    & "$PSScriptRoot/start_isolated_qa.ps1" -ConfirmIsolatedEnvironment -BackendPath $BackendPath 6>&1 | ForEach-Object {
        $message=[string]$_
        if ($message -match '^\[QA\] Environment ID: ([a-f0-9]{12}) ') {$createdId=$Matches[1]}
        Write-Host $message
    }
    if (-not $createdId -or $createdId -cne $global:VEDASENTIO_QA_ID) {throw 'QA startup ID mismatch.'}
    $state=Assert-FlutterQaState $createdId
    if (-not $Password) {$Password=Read-Host 'Choose a disposable QA password (minimum 10 characters)' -AsSecureString}
    $global:VEDASENTIO_QA_EMAIL=New-FlutterQaOwner $state (Resolve-Path $BackendPath).Path $Password
    $global:VEDASENTIO_FLUTTER_QA_ID=$createdId
    Write-Host "[FLUTTER QA] Login email: $global:VEDASENTIO_QA_EMAIL (password not printed)."
    if (-not $NoLaunch) {Start-Process -FilePath (Resolve-Path $FlutterPath).Path -WindowStyle Normal|Out-Null}
    Write-Host "[FLUTTER QA] Stop only this QA: ./scripts/stop_isolated_qa.ps1 -Id $createdId -ConfirmStop"
} catch {
    if ($createdId) {& "$PSScriptRoot/stop_isolated_qa.ps1" -Id $createdId -ConfirmStop}
    throw
}
