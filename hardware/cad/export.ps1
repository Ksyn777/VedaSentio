param([string]$OpenSCAD = 'C:\Program Files\OpenSCAD\openscad.exe')
$ErrorActionPreference = 'Stop'
$src = Join-Path $PSScriptRoot 'enclosure.scad'
$out = Join-Path (Split-Path $PSScriptRoot -Parent) 'stl'
New-Item -ItemType Directory -Force $out | Out-Null
foreach ($profile in @('door','sos','flood','smoke','co','gas','aa')) {
    foreach ($part in @('base','lid')) {
        $target = Join-Path $out "VS-$profile-$part.stl"
        & $OpenSCAD -o $target -D ('profile="{0}"' -f $profile) -D ('part="{0}"' -f $part) $src
        if ($LASTEXITCODE -ne 0 -or !(Test-Path $target)) { throw "Export failed: $target" }
    }
}
& $OpenSCAD -o (Join-Path $out 'fit-coupon.stl') -D 'part="coupon"' $src
if ($LASTEXITCODE -ne 0) { throw 'Coupon export failed' }
