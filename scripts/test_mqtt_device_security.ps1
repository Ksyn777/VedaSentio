#Requires -Version 7.0
param([switch]$ConfirmIsolatedEnvironment,[string]$BinaryDirectory="$PSScriptRoot/../backend/build/Debug")
$ErrorActionPreference='Stop'
if (-not $ConfirmIsolatedEnvironment) { throw 'Explicit confirmation required for isolated MQTT security QA.' }
. "$PSScriptRoot/qa_local_common.ps1"
Assert-QaLocalDocker
$binary=(Resolve-Path -LiteralPath $BinaryDirectory).Path
python "$PSScriptRoot/test_mqtt_device_security.py" --confirm-isolated --binary-directory $binary
if ($LASTEXITCODE -ne 0) { throw 'MQTT security QA failed; see reported check. Secrets suppressed.' }
