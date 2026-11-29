. "$PSScriptRoot/offline_qa_support.ps1"
function Get-OfflineClock {return [Diagnostics.Stopwatch]::GetTimestamp()/[Diagnostics.Stopwatch]::Frequency}
function Wait-OfflinePoll {Start-Sleep -Milliseconds 1000}

function Assert-OneOfflineAlarm {
    param($Snapshot,[long]$ExpectedId=0)
    if ($Snapshot.Open.Count -ne 1 -or $Snapshot.History.Count -ne 1) {throw 'Expected exactly one offline alarm in active list and history.'}
    $alarm=$Snapshot.Open[0]
    if ($alarm.status -cne 'active' -or $alarm.severity -cne 'warning' -or $alarm.home_id -cne 'home_001' -or
        $alarm.device_id -cne 'door_001' -or $alarm.alarm_type -cne 'device_offline' -or [long]$alarm.id -lt 1 -or
        [long]$Snapshot.History[0].id -ne [long]$alarm.id -or ($ExpectedId -gt 0 -and [long]$alarm.id -ne $ExpectedId)) {throw 'Offline alarm identity/status mismatch.'}
    return $alarm
}

function Start-OfflineObservation {
    param($Context,[int]$OfflineTimeoutSeconds=160)
    if ([string]::IsNullOrWhiteSpace($Context.Token)) {throw 'JWT missing; no publication.'}
    $null=Assert-OfflineQaContext $Context
    $initial=Get-OfflineSnapshot $Context
    if ($initial.Open.Count -or $initial.History.Count) {throw 'Use fresh QA without prior offline alarms for door_001.'}
    $events=Get-OfflineEventIds $Context
    $priorSeen=if ($initial.Device.last_seen_at) {ConvertTo-OfflineTimestamp $initial.Device.last_seen_at} else {[DateTimeOffset]::MinValue}
    $sentAt=[DateTimeOffset]::UtcNow
    Send-OfflineHeartbeat $Context
    $deadline=(Get-OfflineClock)+15
    do {
        $snapshot=Get-OfflineSnapshot $Context
        if ($snapshot.Device.is_online -and $snapshot.Device.last_seen_at) {
            $seen=ConvertTo-OfflineTimestamp $snapshot.Device.last_seen_at
            if ($seen -gt $priorSeen -and $seen -ge $sentAt.AddSeconds(-2)) {break}
        }
        Wait-OfflinePoll
    } while ((Get-OfflineClock) -lt $deadline)
    if (-not $snapshot.Device.is_online -or -not $seen -or $seen -le $priorSeen -or $seen -lt $sentAt.AddSeconds(-2)) {throw 'Timeout waiting for MQTT heartbeat/online.'}
    Write-Host "[OFFLINE] PASS heartbeat -> online; last_seen_at=$($seen.ToString('o'))"
    $started=Get-OfflineClock; $deadline=$started+$OfflineTimeoutSeconds; $progress=$started
    $alarm=$null
    do {
        $snapshot=Get-OfflineSnapshot $Context
        if ((ConvertTo-OfflineTimestamp $snapshot.Device.last_seen_at) -ne $seen) {throw 'Unexpected device contact during natural offline wait.'}
        if ($snapshot.Open.Count -gt 1 -or $snapshot.History.Count -gt 1) {throw 'Duplicate offline alarm.'}
        if (-not $snapshot.Device.is_online -and $snapshot.Open.Count) {
            $alarm=Assert-OneOfflineAlarm $snapshot
            if ((ConvertTo-OfflineTimestamp $alarm.started_at) -lt $seen.AddSeconds(120)) {throw 'Offline alarm appeared before production threshold.'}
            break
        }
        if ((Get-OfflineClock)-$progress -ge 20) {
            Write-Host "[OFFLINE] Natural wait: $([int]((Get-OfflineClock)-$started)) seconds; production threshold unchanged."
            $progress=Get-OfflineClock
        }
        Wait-OfflinePoll
    } while ((Get-OfflineClock) -lt $deadline)
    if (-not $alarm) {throw 'Timeout waiting for natural offline and alarm.'}
    $hold=Get-OfflineClock
    do {
        Wait-OfflinePoll
        $snapshot=Get-OfflineSnapshot $Context
        if ($snapshot.Device.is_online -or (ConvertTo-OfflineTimestamp $snapshot.Device.last_seen_at) -ne $seen) {throw 'Unexpected device recovery during offline hold.'}
        $null=Assert-OneOfflineAlarm $snapshot $alarm.id
    } while ((Get-OfflineClock)-$hold -lt 22)
    Write-Host "[OFFLINE] PASS natural offline + warning alarm ID=$($alarm.id); single alarm through 22 additional seconds."
    return [pscustomobject]@{AlarmId=[long]$alarm.id;LastSeen=$seen;EventIds=$events}
}
