. "$PSScriptRoot/offline_qa_support.ps1"

function Invoke-OfflineBrokerReconnect {
    param($Context)
    $state=Assert-OfflineQaContext $Context
    # Keep the exact QA configuration and password HASHES in memory only.
    $config=docker exec $state.Mqtt cat /mosquitto/config/qa.conf 2>$null
    if ($LASTEXITCODE) {throw 'Cannot back up owned broker configuration.'}
    $passwords=docker exec $state.Mqtt cat /mosquitto/config/passwords 2>$null
    if ($LASTEXITCODE -or -not $passwords) {throw 'Cannot back up owned broker password hashes.'}
    $null=Assert-OfflineQaContext $Context
    docker stop --time 3 $state.Mqtt *> $null
    if ($LASTEXITCODE) {throw 'Could not stop owned broker.'}
    $process=Get-CimInstance Win32_Process -Filter "ProcessId=$([int]$state.Backend.Pid)"
    if (-not $process) {throw 'Backend exited during broker outage.'}
    Assert-QaBackendIdentity $process $state.Backend $state.Id
    Start-Sleep -Seconds 2
    # Existing entrypoint waits for config/ready. tmpfs may be empty after stop.
    docker start $state.Mqtt *> $null
    if ($LASTEXITCODE) {throw 'Could not start owned broker.'}
    $container=Get-OfflineDockerMetadata container $state.Mqtt
    Assert-OfflineContainer $container $state mqtt
    $config | docker exec -i $state.Mqtt sh -c 'cat > /mosquitto/config/qa.conf' 2>$null
    if ($LASTEXITCODE) {throw 'Could not restore QA broker configuration.'}
    $passwords | docker exec -i $state.Mqtt sh -c 'umask 077; cat > /mosquitto/config/passwords' 2>$null
    if ($LASTEXITCODE) {throw 'Could not restore QA broker password hashes.'}
    $restoredConfig=docker exec $state.Mqtt cat /mosquitto/config/qa.conf 2>$null
    if ($LASTEXITCODE) {throw 'Could not verify restored QA configuration.'}
    $restoredPasswords=docker exec $state.Mqtt cat /mosquitto/config/passwords 2>$null
    if ($LASTEXITCODE -or ($restoredConfig -join "`n") -cne ($config -join "`n") -or ($restoredPasswords -join "`n") -cne ($passwords -join "`n")) {throw 'QA broker restoration mismatch.'}
    docker exec $state.Mqtt touch /mosquitto/config/ready *> $null
    if ($LASTEXITCODE) {throw 'Could not release restored broker entrypoint.'}
    $config=$null;$passwords=$null;$restoredPasswords=$null
    Write-Host '[RECONNECT] Owned broker restored; allowing 35 seconds for Paho backoff/subscription.'
    # Paho's maximum reconnect delay is 30 s. Publish once after that bound.
    for ($seconds=0;$seconds -lt 35;$seconds++) {
        Start-Sleep -Seconds 1
        $process=Get-CimInstance Win32_Process -Filter "ProcessId=$([int]$state.Backend.Pid)"
        if (-not $process) {throw 'Backend exited while reconnecting.'}
        Assert-QaBackendIdentity $process $state.Backend $state.Id
    }
    $null=Assert-OfflineQaContext $Context
    $savedToken=$global:VEDASENTIO_ACCESS_TOKEN
    try {
        $global:VEDASENTIO_ACCESS_TOKEN=$Context.Token
        & "$PSScriptRoot/smoke_door_mqtt_api.ps1" -State opened -ApiBaseUrl $Context.BaseUrl -MqttContainer $Context.Container -TimeoutSeconds 15
    } finally {$global:VEDASENTIO_ACCESS_TOKEN=$savedToken}
    Write-Host '[RECONNECT] PASS fresh door_opened observed in JWT API after owned broker restart; backend PID/creation time unchanged.'
}
