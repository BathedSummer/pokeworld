# Test harness for gdscript/tests/usum_net_reconnect_live.gd (run as a
# separate process while the Godot test runs): waits, stops the LAN server,
# waits, starts it again on the same port/DB. ASCII only (PS 5.1).
#
# Usage (Windows PowerShell 5.1):
#   powershell -NoProfile -ExecutionPolicy Bypass -File reconnect_outage.ps1 -Port 7777 -DownAfterSeconds 10 -DownSeconds 5
param(
    [int]$Port = 7777,
    [int]$DownAfterSeconds = 10,
    [int]$DownSeconds = 5
)

$ErrorActionPreference = 'Stop'
$ctl = Join-Path $PSScriptRoot 'pw_server_ctl.ps1'

Start-Sleep -Seconds $DownAfterSeconds
Write-Output "OUTAGE stopping port=$Port"
& $ctl -Action stop -Port $Port
Start-Sleep -Seconds $DownSeconds
Write-Output "OUTAGE starting port=$Port"
& $ctl -Action start -Port $Port
Write-Output 'OUTAGE_DONE'
