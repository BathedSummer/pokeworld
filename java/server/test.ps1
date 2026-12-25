#requires -Version 5.1
<#
.SYNOPSIS
  Builds the server and runs the end-to-end test suite (pokeworld.server.ServerTest).

.DESCRIPTION
  Uses a temporary SQLite database and free ephemeral ports, so it never touches
  java/server/data/pokeworld.db or port 8765. The test process exits non-zero if any check fails.

.PARAMETER KeepDb
  Keep the temporary database directory (path is printed) for inspection.
#>
[CmdletBinding()]
param(
    [switch]$KeepDb
)

$ErrorActionPreference = 'Stop'
$Root = $PSScriptRoot

try {
    & (Join-Path $Root 'build.ps1')
} catch {
    Write-Error "build failed: $($_.Exception.Message)"
    exit 1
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
$Javac = Join-Path $JavaHome 'bin\javac.exe'
$Java = Join-Path $JavaHome 'bin\java.exe'

$Lib = Join-Path $Root 'lib'
$Out = Join-Path $Root 'out'
$OutTest = Join-Path $Root 'out-test'
if (Test-Path $OutTest) { Remove-Item -Recurse -Force $OutTest }
New-Item -ItemType Directory -Force -Path $OutTest | Out-Null

# @(...) keeps a single source file an array; splatting a scalar string would pass its characters
$TestSources = @(Get-ChildItem -Path (Join-Path $Root 'src\test\java') -Recurse -Filter '*.java' | ForEach-Object { $_.FullName })
if ($TestSources.Count -eq 0) {
    Write-Error 'No test sources found under src\test\java'
    exit 1
}
$CpCompile = "$Out;$Lib\*"
Write-Host "javac test sources ($($TestSources.Count) files)"
& $Javac --release 17 -encoding UTF-8 -Xlint:all -d $OutTest -cp $CpCompile @TestSources
if ($LASTEXITCODE -ne 0) {
    Write-Error "test compilation failed with exit code $LASTEXITCODE"
    exit 1
}

$RunArgs = @('-cp', "$OutTest;$Out;$Lib\*", 'pokeworld.server.ServerTest')
if ($KeepDb) { $RunArgs += '--keep-db' }
Write-Host "running pokeworld.server.ServerTest"
& $Java @RunArgs
$code = $LASTEXITCODE
Write-Host "test exit code: $code"
exit $code
