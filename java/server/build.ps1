<#
.SYNOPSIS
  Build the PokeWorld G2 LAN server (main) and its end-to-end tests.

.DESCRIPTION
  Finds javac/java in this order:
    1. $env:JAVA_HOME\bin
    2. D:\DevTool\Android\Android Studio\jbr\bin
    3. javac.exe on PATH
  Compiles src\main\java -> build\classes and src\test\java -> build\test-classes.
  Writes build\classpath.txt and build\test-classpath.txt (Windows ';' separated).
  No external build tool is needed; the only jar dependency is
  libs\sqlite-jdbc-3.46.1.3.jar.

.PARAMETER Clean
  Remove build\classes, build\test-classes and classpath files before building.

.PARAMETER Test
  After compiling, run the test suite (pokeworld.server.ServerTestMain).
#>
[CmdletBinding()]
param(
    [switch]$Clean,
    [switch]$Test
)

$ErrorActionPreference = 'Stop'
$serverDir = $PSScriptRoot

# UTF-8 console + compiler messages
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
Write-Host ("JDK: " + $jdk.Dir)

$libsDir = Join-Path $serverDir 'libs'
$sqliteJar = Join-Path $libsDir 'sqlite-jdbc-3.46.1.3.jar'
if (-not (Test-Path -LiteralPath $sqliteJar)) {
    Write-Host ("ERROR: missing " + $sqliteJar)
    exit 1
}

$srcMain = Join-Path $serverDir 'src\main\java'
$srcTest = Join-Path $serverDir 'src\test\java'
$buildDir = Join-Path $serverDir 'build'
$classesDir = Join-Path $buildDir 'classes'
$testClassesDir = Join-Path $buildDir 'test-classes'
$classpathFile = Join-Path $buildDir 'classpath.txt'
$testClasspathFile = Join-Path $buildDir 'test-classpath.txt'

if ($Clean) {
    foreach ($p in @($classesDir, $testClassesDir, $classpathFile, $testClasspathFile)) {
        if (Test-Path -LiteralPath $p) { Remove-Item -LiteralPath $p -Recurse -Force }
    }
    Write-Host 'cleaned build outputs.'
}

New-Item -ItemType Directory -Force -Path $classesDir | Out-Null
New-Item -ItemType Directory -Force -Path $testClassesDir | Out-Null
New-Item -ItemType Directory -Force -Path (Join-Path $buildDir 'data') | Out-Null

# main classpath = classes + sqlite jar
$mainCp = $classesDir + ';' + $sqliteJar
Set-Content -LiteralPath $classpathFile -Value $mainCp -Encoding Ascii

$mainSources = @(Get-ChildItem -LiteralPath $srcMain -Recurse -Filter '*.java' | ForEach-Object { $_.FullName })
if ($mainSources.Count -eq 0) {
    Write-Host ('ERROR: no main sources under ' + $srcMain)
    exit 1
}
Write-Host ("compiling main (" + $mainSources.Count + " files)...")
$mainArgFile = Join-Path $buildDir 'main-sources.txt'
Set-Content -LiteralPath $mainArgFile -Value ($mainSources | ForEach-Object { '"' + ($_ -replace '\\', '/') + '"' }) -Encoding Ascii
& $jdk.Javac -encoding UTF-8 --release 17 -Xlint:all -d $classesDir ('@' + $mainArgFile)
if ($LASTEXITCODE -ne 0) {
    Write-Host ('ERROR: javac failed for main (exit ' + $LASTEXITCODE + ')')
    exit $LASTEXITCODE
}

# test classpath = test-classes + classes + sqlite jar
$testCp = $testClassesDir + ';' + $mainCp
Set-Content -LiteralPath $testClasspathFile -Value $testCp -Encoding Ascii

$testSources = @(Get-ChildItem -LiteralPath $srcTest -Recurse -Filter '*.java' 2>$null | ForEach-Object { $_.FullName })
if ($testSources.Count -gt 0) {
    Write-Host ("compiling tests (" + $testSources.Count + " files)...")
    $testArgFile = Join-Path $buildDir 'test-sources.txt'
    Set-Content -LiteralPath $testArgFile -Value ($testSources | ForEach-Object { '"' + ($_ -replace '\\', '/') + '"' }) -Encoding Ascii
    & $jdk.Javac -encoding UTF-8 --release 17 -Xlint:all -cp $mainCp -d $testClassesDir ('@' + $testArgFile)
    if ($LASTEXITCODE -ne 0) {
        Write-Host ('ERROR: javac failed for tests (exit ' + $LASTEXITCODE + ')')
        exit $LASTEXITCODE
    }
} else {
    Write-Host 'no test sources found, skipping test compile.'
}

Write-Host 'BUILD OK'
Write-Host ('  main classes : ' + $classesDir)
Write-Host ('  test classes : ' + $testClassesDir)
Write-Host ('  classpath    : ' + $mainCp)

if ($Test) {
    if ($testSources.Count -eq 0) {
        Write-Host 'ERROR: -Test requested but no test sources exist.'
        exit 1
    }
    Write-Host 'running tests: pokeworld.server.ServerTestMain'
    $testArgs = @('--enable-native-access=ALL-UNNAMED', '-Dfile.encoding=UTF-8', '-Dstdout.encoding=UTF-8',
        '-cp', $testCp, 'pokeworld.server.ServerTestMain')
    $prevEap = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    & $jdk.Java @testArgs 2>&1 | ForEach-Object { Write-Host $_ }
    $testExit = $LASTEXITCODE
    $ErrorActionPreference = $prevEap
    Write-Host ('TEST EXIT CODE: ' + $testExit)
    exit $testExit
}

exit 0
