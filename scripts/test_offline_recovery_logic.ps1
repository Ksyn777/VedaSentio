# Unit logic only: simulated HTTP/MQTT and monotonic time, not real E2E.
$ErrorActionPreference='Stop'
. "$PSScriptRoot/offline_recovery_flow.ps1"
function Get-OfflineClock {return $script:clock}
function Wait-OfflinePoll {$script:clock+=1}
function Assert-OfflineQaContext {
    param($Context)
    $null=Get-QaStatePath $Context.QaId
    if ($Context.Container -cne "vsqa-$($Context.QaId)-mqtt") {throw 'Foreign QA container.'}
}
function Send-OfflineHeartbeat {
    param($Context)
    $null=Assert-OfflineQaContext $Context
    $script:sent++
    if ($script:sent -eq 1) {$script:seen=[DateTimeOffset]::UtcNow;$script:sentClock=$script:clock}
}
function Invoke-RestMethod {
    param($Uri,$Headers,$TimeoutSec,$MaximumRedirection)
    if ($script:case -eq 'api-unavailable' -or $Headers.Authorization -eq 'Bearer invalid') {throw 'SECRET_SENTINEL must never be logged'}
    $online=$script:sent -gt 1 -or ($script:sent -gt 0 -and ($script:clock-$script:sentClock) -lt 120)
    if ($script:case -eq 'no-mqtt-response') {$online=$false}
    if ($Uri -like '*/devices') {
        if ($script:case -eq 'unknown-device') {return ,@()}
        $seenValue=if ($script:sent -gt 0 -and $script:case -ne 'no-mqtt-response') {$script:seen.ToString('o')} else {$null}
        if ($script:sent -gt 1 -and $script:case -ne 'stale-recovery') {$seenValue=$script:seen.AddSeconds(200).ToString('o')}
        if ($script:case -eq 'invalid-timestamp') {$seenValue='SECRET_SENTINEL invalid date'}
        if ($script:case -eq 'online-without-timestamp') {$online=$true;$seenValue=$null}
        if ($script:case -eq 'invalid-online') {$online='false'}
        return ,@([pscustomobject]@{id='door_001';home_id='home_001';device_type='door_contact';is_active=($script:case -ne 'inactive-device');is_online=$online;last_seen_at=$seenValue})
    }
    if ($Uri -like '*/events*') {
        if ($script:case -eq 'heartbeat-stored' -and $script:sent -gt 0) {return ,@([pscustomobject]@{id=1})}
        return ,@()
    }
    if ($script:sent -eq 0 -or $script:clock-$script:sentClock -lt 130 -or $script:case -eq 'no-alarm') {return ,@()}
    $alarm=[pscustomobject]@{id=7;home_id='home_001';device_id='door_001';alarm_type='device_offline';status='active';severity='warning';started_at=$script:seen.AddSeconds(130).ToString('o');resolved_at=$null;resolution_source=$null}
    if ($script:sent -gt 1 -and $script:case -ne 'resolve-failed') {
        $alarm.status='resolved';$alarm.resolution_source='sensor';$alarm.resolved_at=$script:seen.AddSeconds(200).ToString('o')
        if ($script:case -eq 'wrong-resolution') {$alarm.resolution_source='user'}
        if ($Uri -like '*active=true*') {return ,@()}
    }
    switch ($script:case) {
        'wrong-home' {$alarm.home_id='other'}
        'wrong-device' {$alarm.device_id='other'}
        'wrong-type' {$alarm.alarm_type='flood'}
        'wrong-id' {if ($script:clock-$script:sentClock -gt 135) {$alarm.id=8}}
        'wrong-recovery-id' {if ($script:sent -gt 1) {$alarm.id=8}}
        'wrong-severity' {$alarm.severity='critical'}
        'early-alarm' {$alarm.started_at=$script:seen.AddSeconds(110).ToString('o')}
        'invalid-status' {$alarm.status='unknown'}
    }
    if ($script:case -eq 'duplicate') {return ,@($alarm,$alarm)}
    return ,@($alarm)
}
$scenarios=@('valid','missing-jwt','invalid-jwt','api-unavailable','inactive-device','unknown-device','no-mqtt-response','no-alarm','duplicate','foreign-qa','invalid-qa-id','invalid-online','invalid-timestamp','online-without-timestamp','wrong-home','wrong-device','wrong-type','wrong-id','wrong-recovery-id','wrong-severity','early-alarm','invalid-status','resolve-failed','wrong-resolution','stale-recovery','heartbeat-stored')
$checks=0
foreach ($scenario in $scenarios) {
    $script:case=$scenario;$script:clock=0;$script:sent=0;$script:sentClock=0;$script:seen=$null
    $context=[pscustomobject]@{QaId='123456abcdef';BaseUrl='http://127.0.0.1:18080';Container='vsqa-123456abcdef-mqtt';Token='synthetic-token'}
    switch ($scenario) {
        'missing-jwt' {$context.Token=''}
        'invalid-jwt' {$context.Token='invalid'}
        'foreign-qa' {$context.Container='foreign'}
        'invalid-qa-id' {$context.QaId='../foreign'}
    }
    $failed=$false;$message=''
    try {
        $result=Start-OfflineObservation $context 160 6>$null
        Complete-OfflineRecovery $context $result 6>$null
    } catch {$failed=$true;$message=$_.Exception.Message}
    if ($message -match 'SECRET_SENTINEL') {throw 'Secret leaked.'}
    if ($scenario -eq 'valid') {
        if ($failed -or $result.AlarmId -ne 7 -or $script:clock -lt 152 -or $script:sent -ne 2) {throw "Valid flow failed: $message"}
    } elseif (-not $failed) {throw "False success: $scenario"}
    if ($scenario -in @('missing-jwt','invalid-jwt','api-unavailable','inactive-device','unknown-device','foreign-qa','invalid-qa-id','invalid-online','invalid-timestamp','online-without-timestamp') -and $script:sent -ne 0) {throw 'Publication before validation.'}
    $checks++;Write-Host "[UNIT] PASS $scenario"
}
# Exercise the actual resource guard, not the simulated context boundary above.
$state=[pscustomobject]@{Id='123456abcdef';Db=('a'*64);Mqtt=('b'*64);Network=('c'*64);DbPort=15433;MqttPort=28883}
$container=[pscustomobject]@{Id=$state.Mqtt;Name='/vsqa-123456abcdef-mqtt';Config=@{Labels=@{'org.vedasentio.qa'=$state.Id;'org.vedasentio.qa.role'='mqtt'}};State=@{Running=$true;Paused=$false};NetworkSettings=@{Ports=@{'1883/tcp'=@(@{HostIp='127.0.0.1';HostPort='28883'})};Networks=@{'vsqa-123456abcdef'=@{NetworkID=$state.Network}}}}
Assert-OfflineContainer $container $state mqtt;$checks++
foreach ($mutation in @('foreign-label','foreign-id','public-port')) {
    $candidate=$container | ConvertTo-Json -Depth 10 | ConvertFrom-Json
    switch ($mutation) {
        'foreign-label' {$candidate.Config.Labels.'org.vedasentio.qa'='foreign'}
        'foreign-id' {$candidate.Id='d'*64}
        'public-port' {$candidate.NetworkSettings.Ports.'1883/tcp'[0].HostIp='0.0.0.0'}
    }
    $rejected=$false
    try {Assert-OfflineContainer $candidate $state mqtt} catch {$rejected=$true}
    if (-not $rejected) {throw 'Resource guard failed.'}
    $checks++;Write-Host "[UNIT] PASS $mutation"
}
Get-ChildItem "$PSScriptRoot/*.ps1" | ForEach-Object {
    $tokens=$null;$errors=$null
    [Management.Automation.Language.Parser]::ParseFile($_.FullName,[ref]$tokens,[ref]$errors)|Out-Null
    if ($errors) {throw "PowerShell syntax error: $($_.Name)"}
}
Write-Host "[UNIT] $checks checks passed (simulated transport/time plus real resource predicate); syntax passed."
exit 0
