# Read-only QA checks and API helpers for the independent offline runner.
. "$PSScriptRoot/qa_local_common.ps1"

function Get-OfflineDockerMetadata {
    param([string]$Kind,[string]$Id)
    if ($Id -cnotmatch '^[a-f0-9]{64}$') { throw 'Invalid QA resource ID.' }
    $raw=& docker $Kind inspect $Id 2>$null
    if ($LASTEXITCODE) { throw 'QA resource unavailable.' }
    try { return @($raw | ConvertFrom-Json)[0] } catch { throw 'Invalid QA metadata.' }
}

function Assert-OfflineContainer {
    param($Container,$State,[string]$Role)
    $id=if ($Role -eq 'db') {$State.Db} else {$State.Mqtt}
    $port=if ($Role -eq 'db') {'5432/tcp'} else {'1883/tcp'}
    $hostPort=if ($Role -eq 'db') {$State.DbPort} else {$State.MqttPort}
    Assert-QaContainerIdentity $Container $State.Id $Role $id
    $bindings=@($Container.NetworkSettings.Ports.$port)
    if (-not $Container.State.Running -or $Container.State.Paused -or $bindings.Count -ne 1 -or
        $bindings[0].HostIp -cne '127.0.0.1' -or $bindings[0].HostPort -ne [string]$hostPort -or
        $Container.NetworkSettings.Networks."vsqa-$($State.Id)".NetworkID -cne $State.Network) {
        throw 'QA container state/ports/network mismatch.'
    }
}

function Assert-OfflineQaContext {
    param($Context)
    $statePath=Get-QaStatePath $Context.QaId
    Assert-QaLocalDocker
    try { $state=Get-Content -LiteralPath $statePath -Raw | ConvertFrom-Json } catch { throw 'QA state unavailable.' }
    if ($state.Id -cne $Context.QaId -or (Get-QaApiBaseUrl $Context.BaseUrl) -cne "http://127.0.0.1:$($state.ApiPort)" -or
        (Get-QaMqttContainer $Context.Container) -cne "vsqa-$($state.Id)-mqtt" -or -not $state.Backend) { throw 'QA identity/address mismatch.' }
    foreach ($role in @('db','mqtt')) {
        $id=if ($role -eq 'db') {$state.Db} else {$state.Mqtt}
        Assert-OfflineContainer (Get-OfflineDockerMetadata container $id) $state $role
    }
    $network=Get-OfflineDockerMetadata network $state.Network
    if ($network.Id -cne $state.Network -or $network.Name -cne "vsqa-$($state.Id)" -or $network.Labels.'org.vedasentio.qa' -cne $state.Id) { throw 'QA network ownership mismatch.' }
    foreach ($member in $network.Containers.PSObject.Properties.Name) {
        if ($member -notin @($state.Db,$state.Mqtt)) { throw 'Foreign container attached to QA network.' }
    }
    $process=Get-CimInstance Win32_Process -Filter "ProcessId=$([int]$state.Backend.Pid)"
    if (-not $process) { throw 'QA backend absent.' }
    Assert-QaBackendIdentity $process $state.Backend $state.Id
    $listeners=@(Get-NetTCPConnection -LocalPort $state.ApiPort -State Listen -ErrorAction SilentlyContinue)
    if ($listeners.Count -ne 1 -or $listeners[0].LocalAddress -cne '127.0.0.1' -or $listeners[0].OwningProcess -ne $state.Backend.Pid) { throw 'QA API listener ownership mismatch.' }
    return $state
}

function Read-OfflineQaApi {
    param($Context,[string]$Path)
    if ([string]::IsNullOrWhiteSpace($Context.Token)) { throw 'JWT missing; no publication.' }
    try {
        $response=Invoke-RestMethod -Uri "$($Context.BaseUrl)/api/homes/home_001/$Path" -Headers @{Authorization="Bearer $($Context.Token)"} -TimeoutSec 3 -MaximumRedirection 0
    } catch {
        $status=if ($_.Exception.Response) {[int]$_.Exception.Response.StatusCode} else {'unavailable'}
        throw "QA API failed ($status)."
    }
    $rows=@($response)
    if ($rows.Count -ge 500) { throw 'API list may be truncated; use fresh QA.' }
    foreach ($row in $rows) { if ($null -eq $row) {throw 'Invalid API row.'}; Write-Output $row }
}

function ConvertTo-OfflineTimestamp {
    param($Value)
    try {
        if ([string]::IsNullOrWhiteSpace($Value)) {throw 'Missing timestamp'}
        return [DateTimeOffset]::Parse([string]$Value,[Globalization.CultureInfo]::InvariantCulture,[Globalization.DateTimeStyles]::AssumeUniversal)
    } catch { throw 'Invalid API timestamp.' }
}

function Get-OfflineSnapshot {
    param($Context)
    $devices=@(Read-OfflineQaApi $Context 'devices')
    $device=@($devices | Where-Object { $_.home_id -ceq 'home_001' -and $_.id -ceq 'door_001' })
    if ($device.Count -ne 1 -or $device[0].device_type -cne 'door_contact' -or $device[0].is_active -isnot [bool] -or
        -not $device[0].is_active -or $device[0].is_online -isnot [bool]) { throw 'Active QA door_001 not found or invalid device response.' }
    if ($device[0].is_online) {$null=ConvertTo-OfflineTimestamp $device[0].last_seen_at}
    $history=@(Read-OfflineQaApi $Context 'alarms?active=false&limit=500')
    $open=@(Read-OfflineQaApi $Context 'alarms?active=true&limit=500')
    foreach ($row in @($history)+@($open)) {
        if ($row.home_id -cne 'home_001' -or $null -eq $row.id -or [long]$row.id -lt 1 -or
            $row.status -notin @('active','acknowledged','resolved')) { throw 'Invalid alarm API response.' }
    }
    $filter={ $_.device_id -ceq 'door_001' -and $_.alarm_type -ceq 'device_offline' }
    return [pscustomobject]@{Device=$device[0];History=@($history | Where-Object $filter);Open=@($open | Where-Object $filter)}
}

function Get-OfflineEventIds {
    param($Context)
    return @(Read-OfflineQaApi $Context 'events?limit=500' | ForEach-Object { [long]$_.id }) -join ','
}

function Send-OfflineHeartbeat {
    param($Context)
    $null=Assert-OfflineQaContext $Context
    & "$PSScriptRoot/mqtt_test_event.ps1" -HomeId home_001 -DeviceId door_001 -EventType heartbeat -ValueJson true -MqttContainer $Context.Container
}

function New-OfflineQaSession {
    param([string]$QaId,[string]$BaseUrl,[string]$BinaryDirectory)
    # Reuse the existing native account tool; no user SQL, hashing or schema logic is duplicated.
    $values=@{ EMAIL="offline-$QaId@example.invalid";PASSWORD=[Convert]::ToBase64String([Security.Cryptography.RandomNumberGenerator]::GetBytes(24));FIRST_NAME='Offline';LAST_NAME='QA';PHONE='+48000000000';HOME_ID='home_001';ROLE='owner' }
    $saved=@{}
    try {
        foreach ($key in $values.Keys) {
            $name="VEDASENTIO_NEW_USER_$key"; $saved[$name]=[Environment]::GetEnvironmentVariable($name)
            [Environment]::SetEnvironmentVariable($name,$values[$key],'Process')
        }
        $output=& (Join-Path $BinaryDirectory 'vedasentio_create_dev_user.exe') 2>&1
        if ($LASTEXITCODE) {throw 'Existing QA user tool failed; output suppressed.'}
        try {
            $login=Invoke-RestMethod -Method Post -Uri "$BaseUrl/api/auth/login" -ContentType application/json -Body (@{email=$values.EMAIL;password=$values.PASSWORD}|ConvertTo-Json) -TimeoutSec 5 -MaximumRedirection 0
        } catch {throw 'QA login failed; credentials suppressed.'}
        if ([string]::IsNullOrWhiteSpace($login.access_token)) {throw 'QA login returned no token.'}
        return [string]$login.access_token
    } finally {
        foreach ($name in $saved.Keys) {[Environment]::SetEnvironmentVariable($name,$saved[$name],'Process')}
    }
}

function Get-OfflineExistingInventory {
    $ids=@(docker ps -aq)
    if ($LASTEXITCODE) {throw 'Docker inventory failed.'}
    $summary=@()
    if ($ids.Count) {
        $raw=docker inspect @ids
        if ($LASTEXITCODE) {throw 'Docker inspection failed.'}
        $summary=@($raw | ConvertFrom-Json | Sort-Object Id | ForEach-Object {
            [ordered]@{Id=$_.Id;Config=$_.Config;HostConfig=$_.HostConfig;Mounts=@($_.Mounts|Sort-Object Destination);Status=$_.State.Status;StartedAt=$_.State.StartedAt;FinishedAt=$_.State.FinishedAt;RestartCount=$_.RestartCount}
        })
    }
    # Hash in memory: full Docker metadata can contain existing user secrets.
    $json=ConvertTo-Json -InputObject $summary -Depth 30 -Compress
    return [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData([Text.Encoding]::UTF8.GetBytes($json)))
}
