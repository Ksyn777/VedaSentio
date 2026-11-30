# Shared only by the Flutter QA launcher and its real integration runner.
. "$PSScriptRoot/qa_local_common.ps1"
function Assert-FlutterQaState {
    param([string]$Id)
    Assert-QaLocalDocker
    $state=Get-Content -LiteralPath (Get-QaStatePath $Id) -Raw | ConvertFrom-Json
    if ($state.Id -cne $Id -or -not $state.Backend) {throw 'Flutter QA state mismatch.'}
    foreach ($role in @('db','mqtt')) {
        $resource=if ($role -eq 'db') {$state.Db} else {$state.Mqtt}
        if ($resource -cnotmatch '^[a-f0-9]{64}$') {throw 'Invalid QA container ID.'}
        $raw=docker container inspect $resource 2>$null
        if ($LASTEXITCODE) {throw 'QA container unavailable.'}
        $container=@($raw|ConvertFrom-Json)[0]
        Assert-QaContainerIdentity $container $Id $role $resource
        $port=if ($role -eq 'db') {'5432/tcp'} else {'1883/tcp'}
        $hostPort=if ($role -eq 'db') {$state.DbPort} else {$state.MqttPort}
        $bindings=@($container.NetworkSettings.Ports.$port)
        if (-not $container.State.Running -or $bindings.Count -ne 1 -or $bindings[0].HostIp -ne '127.0.0.1' -or
            $bindings[0].HostPort -ne [string]$hostPort -or $container.NetworkSettings.Networks."vsqa-$Id".NetworkID -cne $state.Network) {throw 'QA container ports/network mismatch.'}
    }
    if ($state.Network -cnotmatch '^[a-f0-9]{64}$') {throw 'Invalid QA network ID.'}
    $rawNetwork=docker network inspect $state.Network 2>$null
    if ($LASTEXITCODE) {throw 'QA network unavailable.'}
    $network=@($rawNetwork|ConvertFrom-Json)[0]
    if ($network.Name -cne "vsqa-$Id" -or $network.Labels.'org.vedasentio.qa' -cne $Id) {throw 'QA network ownership mismatch.'}
    foreach ($member in $network.Containers.PSObject.Properties.Name) {
        if ($member -notin @($state.Db,$state.Mqtt)) {throw 'Foreign member in QA network.'}
    }
    $process=Get-CimInstance Win32_Process -Filter "ProcessId=$([int]$state.Backend.Pid)"
    if (-not $process) {throw 'QA backend absent.'}
    Assert-QaBackendIdentity $process $state.Backend $Id
    $listeners=@(Get-NetTCPConnection -LocalPort $state.ApiPort -State Listen -ErrorAction SilentlyContinue)
    if ($listeners.Count -ne 1 -or $listeners[0].LocalAddress -ne '127.0.0.1' -or $listeners[0].OwningProcess -ne $state.Backend.Pid) {throw 'QA API listener mismatch.'}
    if ((Get-QaApiBaseUrl) -cne "http://127.0.0.1:$($state.ApiPort)" -or (Get-QaMqttContainer) -cne "vsqa-$Id-mqtt" -or
        $env:VEDASENTIO_DB_NAME -cne "vsqa_$Id" -or $env:VEDASENTIO_DB_USER -cne "qa_$Id" -or
        $env:VEDASENTIO_DB_HOST -cne '127.0.0.1' -or $env:VEDASENTIO_DB_PORT -ne [string]$state.DbPort) {throw 'QA environment mismatch.'}
    return $state
}

function New-FlutterQaOwner {
    param($State,[string]$BackendPath,[Security.SecureString]$Password)
    $email="flutter-$($State.Id)@example.invalid"
    $pointer=[Runtime.InteropServices.Marshal]::SecureStringToBSTR($Password)
    $saved=@{}
    try {
        $plain=[Runtime.InteropServices.Marshal]::PtrToStringBSTR($pointer)
        if ($plain.Length -lt 10) {throw 'QA password must have at least 10 characters.'}
        $fields=@{EMAIL=$email;PASSWORD=$plain;FIRST_NAME='Flutter';LAST_NAME='QA';PHONE='+48000000000';HOME_ID='home_001';ROLE='owner'}
        foreach ($key in $fields.Keys) {
            $name="VEDASENTIO_NEW_USER_$key";$saved[$name]=[Environment]::GetEnvironmentVariable($name)
            [Environment]::SetEnvironmentVariable($name,$fields[$key],'Process')
        }
        $output=& (Join-Path (Split-Path $BackendPath) 'vedasentio_create_dev_user.exe') 2>&1
        if ($LASTEXITCODE) {throw 'Existing QA user tool failed; output suppressed.'}
        return $email
    } finally {
        [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($pointer)
        foreach ($name in $saved.Keys) {[Environment]::SetEnvironmentVariable($name,$saved[$name],'Process')}
        $plain=$null
    }
}

function Get-FlutterQaInventory {
    $ids=@(docker ps -aq)
    if ($LASTEXITCODE) {throw 'Cannot read Docker inventory.'}
    $rows=@()
    if ($ids.Count) {
        $raw=docker inspect @ids
        if ($LASTEXITCODE) {throw 'Cannot inspect existing containers.'}
        $rows=@($raw|ConvertFrom-Json|Sort-Object Id|ForEach-Object {
            [ordered]@{Id=$_.Id;Config=$_.Config;HostConfig=$_.HostConfig;Mounts=@($_.Mounts|Sort-Object Destination);Status=$_.State.Status;Started=$_.State.StartedAt;Finished=$_.State.FinishedAt;Restarts=$_.RestartCount}
        })
    }
    $json=ConvertTo-Json -InputObject $rows -Depth 30 -Compress
    return [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData([Text.Encoding]::UTF8.GetBytes($json)))
}
