#Requires -Version 7.0
param(
    [switch]$ConfirmIsolatedEnvironment,
    [string]$BackendPath="$PSScriptRoot/../backend/build/Debug/vedasentio_backend.exe",
    [ValidateRange(140,240)][int]$OfflineTimeoutSeconds=160,
    [ValidateSet('OfflineRecovery','BrokerReconnect','Both')][string]$Scenario='OfflineRecovery'
)
$ErrorActionPreference='Stop'
. "$PSScriptRoot/offline_recovery_flow.ps1"
. "$PSScriptRoot/offline_qa_broker.ps1"
if (-not $ConfirmIsolatedEnvironment) {throw 'Pass -ConfirmIsolatedEnvironment to create disposable QA.'}
Assert-QaLocalDocker
if (-not (Test-Path -LiteralPath $BackendPath -PathType Leaf)) {throw 'Compiled backend missing. Build as documented or pass -BackendPath.'}
$BackendPath=(Resolve-Path -LiteralPath $BackendPath).Path
$binaryDirectory=Split-Path $BackendPath
if (-not (Test-Path "$binaryDirectory/vedasentio_create_dev_user.exe")) {throw 'Existing QA user tool missing beside backend.'}
$inventory=Get-OfflineExistingInventory
$createdId=$null
try {
    # Capture only the ID emitted by our own start invocation, including partial startup failures.
    & "$PSScriptRoot/start_isolated_qa.ps1" -ConfirmIsolatedEnvironment -BackendPath $BackendPath 6>&1 | ForEach-Object {
        $message=[string]$_
        if ($message -match '^\[QA\] Environment ID: ([a-f0-9]{12}) ') {$createdId=$Matches[1]}
        Write-Host $message
    }
    if (-not $createdId -or $createdId -cne $global:VEDASENTIO_QA_ID) {throw 'Startup QA ID mismatch.'}
    $context=[pscustomobject]@{QaId=$createdId;BaseUrl=(Get-QaApiBaseUrl);Container=(Get-QaMqttContainer);Token=$null}
    $state=Assert-OfflineQaContext $context
    if ($env:VEDASENTIO_DB_HOST -cne '127.0.0.1' -or $env:VEDASENTIO_DB_PORT -ne [string]$state.DbPort -or
        $env:VEDASENTIO_DB_NAME -cne "vsqa_$createdId" -or $env:VEDASENTIO_DB_USER -cne "qa_$createdId") {throw 'QA database environment mismatch.'}
    $context.Token=New-OfflineQaSession $createdId $context.BaseUrl $binaryDirectory
    $before=Get-OfflineSnapshot $context
    foreach ($negative in @('missing-jwt','invalid-jwt','foreign-container','invalid-qa-id')) {
        $candidate=$context.PSObject.Copy()
        switch ($negative) {
            'missing-jwt' {$candidate.Token=''}
            'invalid-jwt' {$candidate.Token='invalid-qa-token'}
            'foreign-container' {$candidate.Container='vedasentio-mqtt'}
            'invalid-qa-id' {$candidate.QaId='../foreign'}
        }
        $rejected=$false
        try {$null=Start-OfflineObservation $candidate $OfflineTimeoutSeconds}
        catch {
            $expected=switch ($negative) {'missing-jwt' {'JWT missing'} 'invalid-jwt' {'401'} 'foreign-container' {'mismatch'} default {'Invalid QA environment ID'}}
            $rejected=$_.Exception.Message -match $expected
        }
        if (-not $rejected) {throw "Negative QA preflight failed: $negative"}
        Write-Host "[OFFLINE] PASS rejected $negative before heartbeat."
    }
    $after=Get-OfflineSnapshot $context
    if ($before.Device.last_seen_at -cne $after.Device.last_seen_at -or $after.Open.Count -or $after.History.Count) {throw 'Negative checks changed device/alarm state.'}
    if ($Scenario -ne 'BrokerReconnect') {
        $observation=Start-OfflineObservation $context $OfflineTimeoutSeconds
        Complete-OfflineRecovery $context $observation
    }
    if ($Scenario -ne 'OfflineRecovery') {Invoke-OfflineBrokerReconnect $context}
} catch {
    throw "[OFFLINE] FAIL - $($_.Exception.Message)"
} finally {
    try {
        if ($createdId) {& "$PSScriptRoot/stop_isolated_qa.ps1" -Id $createdId -ConfirmStop}
    } finally {
        if ((Get-OfflineExistingInventory) -cne $inventory) {throw 'Existing container configuration/state changed.'}
        Write-Host '[OFFLINE] PASS existing container configuration/state unchanged.'
    }
}
Write-Host "[OFFLINE] PASS selected scenario $Scenario through real MQTT, backend, PostgreSQL and JWT API."
exit 0
