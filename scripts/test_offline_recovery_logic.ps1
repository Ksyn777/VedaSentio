# Unit logic with simulated HTTP/MQTT and clock; never claim real E2E from this suite.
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
    if ($script:sent -eq 1) {$script:seen=[DateTimeOffset]::UtcNow; $script:sentClock=$script:clock}
}
function Invoke-RestMethod {
    param($Uri,$Headers,$TimeoutSec,$MaximumRedirection)
    if ($script:case -eq 'api-unavailable') {throw 'SECRET_SENTINEL must never be logged'}
    if ($Headers.Authorization -eq 'Bearer invalid') {throw 'SECRET_SENTINEL invalid token'}
    $online=$script:sent -gt 1 -or ($script:sent -gt 0 -and ($script:clock-$script:sentClock) -lt 120)
    if ($script:case -eq 'no-mqtt-response') {$online=$false}
    if ($Uri -like '*/devices') {
        if ($script:case -eq 'unknown-device') {return ,@()}
        $seenValue=if ($script:sent -gt 0 -and $script:case -ne 'no-mqtt-response') {$script:seen.ToString('o')} else {$null}
        if ($script:sent -gt 1) {$seenValue=$script:seen.AddSeconds(200).ToString('o')}
        return ,@([pscustomobject]@{id='door_001';home_id='home_001';device_type='door_contact';is_active=($script:case -ne 'inactive-device');is_online=$online;last_seen_at=$seenValue})
    }
    if ($Uri -like '*/events*') {return ,@()}
    if ($script:sent -eq 0 -or $script:clock-$script:sentClock -lt 130 -or $script:case -eq 'no-alarm') {return ,@()}
    $alarm=[pscustomobject]@{id=7;home_id='home_001';device_id='door_001';alarm_type='device_offline';status='active';severity='warning';started_at=$script:seen.AddSeconds(130).ToString('o');resolved_at=$null;resolution_source=$null}
    if ($script:sent -gt 1) {$alarm.status='resolved';$alarm.resolution_source='sensor';$alarm.resolved_at=$script:seen.AddSeconds(200).ToString('o');if ($Uri -like '*active=true*') {return ,@()}}
    if ($script:case -eq 'duplicate') {return ,@($alarm,$alarm)}
    return ,@($alarm)
}
$checks=0
foreach ($scenario in @('valid','missing-jwt','invalid-jwt','api-unavailable','inactive-device','unknown-device','no-mqtt-response','no-alarm','duplicate','foreign-qa')) {
    $script:case=$scenario;$script:clock=0;$script:sent=0;$script:sentClock=0;$script:seen=$null
    $context=[pscustomobject]@{QaId='123456abcdef';BaseUrl='http://127.0.0.1:18080';Container='vsqa-123456abcdef-mqtt';Token='synthetic-token'}
    if ($scenario -eq 'missing-jwt') {$context.Token=''}
    if ($scenario -eq 'invalid-jwt') {$context.Token='invalid'}
    if ($scenario -eq 'foreign-qa') {$context.Container='foreign'}
    $failed=$false;$message=''
    try {$result=Start-OfflineObservation $context 160 6>$null} catch {$failed=$true;$message=$_.Exception.Message}
    if ($message -match 'SECRET_SENTINEL') {throw 'Secret leaked.'}
    if ($scenario -eq 'valid') {
        if (-not $failed) {Complete-OfflineRecovery $context $result 6>$null}
        if ($failed -or $result.AlarmId -ne 7 -or $script:clock -lt 152 -or $script:sent -ne 2) {throw 'Valid offline flow failed.'}
    } elseif (-not $failed) {throw "False success: $scenario"}
    if ($scenario -in @('missing-jwt','invalid-jwt','api-unavailable','inactive-device','unknown-device','foreign-qa') -and $script:sent -ne 0) {throw 'Publication before validation.'}
    $checks++;Write-Host "[UNIT] PASS $scenario"
}
Get-ChildItem "$PSScriptRoot/*.ps1" | ForEach-Object {
    $tokens=$null;$errors=$null
    [Management.Automation.Language.Parser]::ParseFile($_.FullName,[ref]$tokens,[ref]$errors)|Out-Null
    if ($errors) {throw "PowerShell syntax error: $($_.Name)"}
}
Write-Host "[UNIT] $checks scenarios passed (simulated transport and time); syntax passed."
exit 0
