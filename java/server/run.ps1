#requires -Version 5.1
<#
.SYNOPSIS
  Builds (unless -NoBuild) and starts the PokeWorld G2 server.

.EXAMPLE
  pwsh -File java/server/run.ps1
  pwsh -File java/server/run.ps1 -Port 8766 -Db D:\tmp\pw.db
  pwsh -File java/server/run.ps1 -NoBuild

.NOTES
  The -ListenHost name avoids the PowerShell automatic variable $Host.
  Stop the server with Ctrl+C; connected characters are persisted on shutdown.
#>
param(
    [string]$ListenHost = '0.0.0.0',
    [int]$Port = 8765,
    [string]$Db = '',
    [string]$Node = '',
    [string]$Sidecar = '',
    [string]$SidecarDir = '',
    [switch]$NoBuild
)

$ErrorActionPreference = 'Stop'
$Root = $PSScriptRoot

if (-not $Db) {
    $Db = Join-Path $Root 'data\pokeworld.db'
}
if (-not $NoBuild) {
    & (Join-Path $Root 'build.ps1')
}

$JavaHome = $env:JAVA_HOME
if (-not $JavaHome) {
    $ProbeJbr = 'D:\DevTool\Android\Android Studio\jbr'
    if (Test-Path (Join-Path $ProbeJbr 'bin\javac.exe')) { $JavaHome = $ProbeJbr }
}
if (-not $JavaHome) {
    Write-Error 'No JDK found. Set JAVA_HOME.'
    exit 1
}
$Java = Join-Path $JavaHome 'bin\java.exe'
if (-not (Test-Path $Java)) {
    Write-Error "java not found: $Java"
    exit 1
}

$DbDir = Split-Path -Parent $Db
if ($DbDir -and -not (Test-Path $DbDir)) {
    New-Item -ItemType Directory -Force -Path $DbDir | Out-Null
}

$Cp = "$Root\out;$Root\lib\*"
Write-Host "starting: ws://${ListenHost}:${Port}  db=$Db"
$RunArgs = @('-cp', $Cp, 'pokeworld.server.Main', '--host', $ListenHost, '--port', "$Port", '--db', $Db)
if ($Node) { $RunArgs += @('--node', $Node) }
if ($Sidecar) { $RunArgs += @('--sidecar', $Sidecar) }
if ($SidecarDir) { $RunArgs += @('--sidecar-dir', $SidecarDir) }
& $Java @RunArgs
exit $LASTEXITCODE
