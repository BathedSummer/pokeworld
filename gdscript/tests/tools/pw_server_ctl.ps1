# Test harness helper for gdscript/tests/usum_net_reconnect_live.gd.
# NOT a production script: stops / starts the LAN server on a TCP port so the
# Godot test can exercise the real "server goes away and comes back" path.
#
# Usage (Windows PowerShell 5.1):
#   powershell -NoProfile -ExecutionPolicy Bypass -File pw_server_ctl.ps1 -Action stop  -Port 7777
#   powershell -NoProfile -ExecutionPolicy Bypass -File pw_server_ctl.ps1 -Action start -Port 7777
#   powershell -NoProfile -ExecutionPolicy Bypass -File pw_server_ctl.ps1 -Action status -Port 7777
#
# Exit codes: 0 ok, 1 operation failed, 3 listener on the port is not java.
param(
    [Parameter(Mandatory = $true)]
    [ValidateSet('stop', 'start', 'status')]
    [string]$Action,
    [int]$Port = 7777
)

$ErrorActionPreference = 'Stop'

function Get-Listener {
    Get-NetTCPConnection -LocalPort $Port -State Listen -ErrorAction SilentlyContinue | Select-Object -First 1
}

if ($Action -eq 'status') {
    $l = Get-Listener
    if ($l) {
        Write-Output "STATUS listening pid=$($l.OwningProcess)"
        exit 0
    }
    Write-Output 'STATUS down'
    exit 1
}

if ($Action -eq 'stop') {
    $l = Get-Listener
    if (-not $l) {
        Write-Output "SERVER_DOWN port=$Port (nothing to stop)"
        exit 0
    }
    $p = Get-Process -Id $l.OwningProcess -ErrorAction SilentlyContinue
    if (-not $p -or $p.ProcessName -ne 'java') {
        $name = if ($p) { $p.ProcessName } else { '<gone>' }
        Write-Output "ERROR: listener on $Port is not java ($name)"
        exit 3
    }
    Stop-Process -Id $p.Id -Force
    Write-Output "SERVER_STOPPED pid=$($p.Id)"
    for ($i = 0; $i -lt 40; $i++) {
        Start-Sleep -Milliseconds 250
        if (-not (Get-Listener)) { break }
    }
    if (Get-Listener) {
        Write-Output "ERROR: port $Port still listening"
        exit 1
    }
    Write-Output 'SERVER_STOPPED_CONFIRMED'
    exit 0
}

# Action = start
if (Get-Listener) {
    Write-Output "SERVER_ALREADY_UP port=$Port"
    exit 0
}
$serverDir = Join-Path (Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSScriptRoot))) 'java\server'
$runPs1 = Join-Path $serverDir 'run.ps1'
if (-not (Test-Path -LiteralPath $runPs1)) {
    Write-Output "ERROR: run.ps1 not found at $runPs1"
    exit 1
}
$logDir = Join-Path $serverDir 'build\logs'
New-Item -ItemType Directory -Force -Path $logDir | Out-Null
$outLog = Join-Path $logDir 'pw-server-ctl.out.log'
$errLog = Join-Path $logDir 'pw-server-ctl.err.log'
$argLine = "-NoProfile -ExecutionPolicy Bypass -File `"$runPs1`" -Port $Port"
$proc = Start-Process -FilePath 'powershell.exe' -ArgumentList $argLine -WorkingDirectory $serverDir -WindowStyle Hidden -RedirectStandardOutput $outLog -RedirectStandardError $errLog -PassThru
for ($i = 0; $i -lt 80; $i++) {
    Start-Sleep -Milliseconds 250
    if (Get-Listener) {
        Write-Output "SERVER_STARTED pid=$($proc.Id)"
        exit 0
    }
}
Write-Output "ERROR: server did not open port $Port within 20 s"
exit 1
