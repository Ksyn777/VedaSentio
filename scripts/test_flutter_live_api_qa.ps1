#Requires -Version 7.0
param(
    [switch]$ConfirmIsolatedEnvironment,
    [string]$BackendPath="$PSScriptRoot/../backend/build/Debug/vedasentio_backend.exe"
)
$ErrorActionPreference='Stop'
. "$PSScriptRoot/flutter_live_qa_common.ps1"
if (-not $ConfirmIsolatedEnvironment) {throw 'Explicit consent required for disposable integration QA.'}
Assert-QaLocalDocker
$inventory=Get-FlutterQaInventory
$id=$null;$fixture=$null;$fixtureDirectory=$null
try {
    $password=[Convert]::ToBase64String([Security.Cryptography.RandomNumberGenerator]::GetBytes(24))
    $secure=ConvertTo-SecureString $password -AsPlainText -Force
    & "$PSScriptRoot/start_flutter_live_qa.ps1" -ConfirmIsolatedEnvironment -BackendPath $BackendPath -Password $secure -NoLaunch
    $id=$global:VEDASENTIO_FLUTTER_QA_ID
    $null=Assert-FlutterQaState $id
    $fixtureDirectory=Join-Path ([IO.Path]::GetTempPath()) ('vedasentio-flutter-'+[Guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path $fixtureDirectory|Out-Null
    $fixture=Join-Path $fixtureDirectory 'session.json'
    @{qa_id=$id;email=$global:VEDASENTIO_QA_EMAIL;password=$password;api_base_url=$env:VEDASENTIO_API_BASE_URL;mqtt_container=$env:VEDASENTIO_TEST_MQTT_CONTAINER;repository_root=(Split-Path $PSScriptRoot)}|ConvertTo-Json|Set-Content -LiteralPath $fixture
    $password=$null
    Push-Location "$PSScriptRoot/../mobile"
    try {
        & flutter test integration_test/live_api_sos_test.dart -d windows --dart-define=VEDASENTIO_QA_DISABLE_PUSH=true "--dart-define=VEDASENTIO_API_BASE_URL=$env:VEDASENTIO_API_BASE_URL" "--dart-define=VEDASENTIO_QA_FIXTURE_FILE=$fixture"
        if ($LASTEXITCODE) {throw 'Real Flutter/API integration failed.'}
    } finally {Pop-Location}
} finally {
    try {
        # Exact owned fixture paths, never recursive deletion or repository files.
        if ($fixture -and (Test-Path -LiteralPath $fixture)) {Remove-Item -LiteralPath $fixture -Force}
        if ($fixtureDirectory -and (Test-Path -LiteralPath $fixtureDirectory)) {Remove-Item -LiteralPath $fixtureDirectory -Force}
        if ($id) {& "$PSScriptRoot/stop_isolated_qa.ps1" -Id $id -ConfirmStop}
    } finally {
        if ((Get-FlutterQaInventory) -cne $inventory) {throw 'Existing container configuration/state changed.'}
        Write-Host '[FLUTTER QA] Existing container configuration/state unchanged.'
    }
}
Write-Host '[FLUTTER QA] PASS real AuthService, native QA storage, MQTT SOS, acknowledge, resolution and logout. Manual UI acceptance remains PENDING.'
exit 0
