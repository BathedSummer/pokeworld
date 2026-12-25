<#
.SYNOPSIS
  Run the PokeWorld G2 LAN server.

.DESCRIPTION
  Runs pokeworld.server.Main with the classpath written by build.ps1.
  Builds first if build\classes is missing. Working directory is java\server,
  so a relative -Database resolves against java\server.

.PARAMETER Port
  Listen port (default 7777).

.PARAMETER Database
  SQLite file path (default: java\server\build\data\pokeworld.db).

.PARAMETER Maps
  Comma separated map registry (default: area_3070).
#>
[CmdletBinding()]
param(
    [int]$Port = 7777,
    [string]$Database = '',
    [string]$Maps = ''
)

$ErrorActionPreference = 'Stop'
$serverDir = $PSScriptRoot

try { [Console]::OutputEncoding = [System.Text.Encoding]::UTF8 } catch { }

function Find-JdkBin {
    $candidates = @()
    if ($env:JAVA_HOME) { $candidates += (Join-Path $env:JAVA_HOME 'bin') }
    $candidates += 'D:\DevTool\Android\Android Studio\jbr\bin'
    foreach ($dir in $candidates) {
        $javac = Join-Path $dir 'javac.exe'
        if (Test-Path -LiteralPath $javac) {
            $java = Join-Path $dir 'java.exe'
            if (Test-Path -LiteralPath $java) {
                return [pscustomobject]@{ Javac = $javac; Java = $java; Dir = $dir }
            }
        }
    }
    $cmd = Get-Command javac.exe -ErrorAction SilentlyContinue
    if ($cmd) {
        $javaCmd = Get-Command java.exe -ErrorAction SilentlyContinue
        if ($javaCmd) {
            return [pscustomobject]@{ Javac = $cmd.Source; Java = $javaCmd.Source; Dir = (Split-Path -Parent $cmd.Source) }
        }
    }
    return $null
}

$jdk = Find-JdkBin
if (-not $jdk) {
    Write-Host 'ERROR: no JDK found (set JAVA_HOME, or install under D:\DevTool\Android\Android Studio\jbr, or put javac on PATH).'
    exit 1
}

$classesDir = Join-Path $serverDir 'build\classes'
$classpathFile = Join-Path $serverDir 'build\classpath.txt'
$needBuild = $true
if (Test-Path -LiteralPath $classpathFile) {
    $existing = @(Get-ChildItem -LiteralPath $classesDir -Recurse -Filter '*.class' -ErrorAction SilentlyContinue)
    if ($existing.Count -gt 0) { $needBuild = $false }
}
if ($needBuild) {
    Write-Host 'build outputs missing, running build.ps1...'
    & (Join-Path $serverDir 'build.ps1')
    if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
}

$classpath = (Get-Content -LiteralPath $classpathFile -Raw).Trim()
$javaArgs = @(
    '--enable-native-access=ALL-UNNAMED',
    ('-Dpw.server.dir=' + $serverDir),
    '-Dfile.encoding=UTF-8',
    '-Dstdout.encoding=UTF-8',
    '-cp', $classpath,
    'pokeworld.server.Main',
    '--port', [string]$Port
)
if ($Database -ne '') { $javaArgs += @('--db', $Database) }
if ($Maps -ne '') { $javaArgs += @('--maps', $Maps) }

$prevEap = $ErrorActionPreference
$ErrorActionPreference = 'Continue'
Push-Location -LiteralPath $serverDir
try {
    & $jdk.Java @javaArgs 2>&1 | ForEach-Object { Write-Host $_ }
    $code = $LASTEXITCODE
} finally {
    Pop-Location
    $ErrorActionPreference = $prevEap
}
exit $code
