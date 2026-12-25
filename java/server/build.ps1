#requires -Version 5.1
<#
.SYNOPSIS
  Downloads missing dependencies (Maven Central), compiles the G2 server into java/server/out.

.PARAMETER JavaHome
  JDK home. Defaults to $env:JAVA_HOME, then to the Android Studio JBR on this machine.

.PARAMETER Proxy
  Optional HTTP proxy (e.g. http://127.0.0.1:7890). Defaults to $env:HTTPS_PROXY / $env:HTTP_PROXY.

.PARAMETER ForceDeps
  Re-download every dependency even if the jar already exists.

.PARAMETER NoDeps
  Never download; fail if a dependency is missing (offline build).

.EXAMPLE
  pwsh -File java/server/build.ps1
  pwsh -File java/server/build.ps1 -ForceDeps -Proxy http://127.0.0.1:7890
#>
[CmdletBinding()]
param(
    [string]$JavaHome = $env:JAVA_HOME,
    [string]$Proxy = '',
    [switch]$ForceDeps,
    [switch]$NoDeps
)

$ErrorActionPreference = 'Stop'
$Root = $PSScriptRoot
$ProbeJbr = 'D:\DevTool\Android\Android Studio\jbr'

if (-not $JavaHome) {
    if (Test-Path (Join-Path $ProbeJbr 'bin\javac.exe')) {
        $JavaHome = $ProbeJbr
    }
}
if (-not $JavaHome) {
    throw "No JDK found. Set JAVA_HOME or pass -JavaHome <jdk dir>."
}
$Javac = Join-Path $JavaHome 'bin\javac.exe'
if (-not (Test-Path $Javac)) {
    throw "javac not found: $Javac (JAVA_HOME=$JavaHome)"
}
if (-not $Proxy) {
    if ($env:HTTPS_PROXY) { $Proxy = $env:HTTPS_PROXY }
    elseif ($env:HTTP_PROXY) { $Proxy = $env:HTTP_PROXY }
}
if ($Proxy -and $Proxy -notmatch '^[a-zA-Z][a-zA-Z0-9+.-]*://') {
    $Proxy = 'http://' + $Proxy
}

$Lib = Join-Path $Root 'lib'
$Out = Join-Path $Root 'out'
New-Item -ItemType Directory -Force -Path $Lib, $Out | Out-Null

# Maven Central artifacts that are NOT shipped with the JDK. Keep this list in sync with README.md.
$Base = 'https://repo.maven.apache.org/maven2'
$Deps = @(
    @{ File = 'Java-WebSocket-1.6.1.jar';           Url = "$Base/org/java-websocket/Java-WebSocket/1.6.1/Java-WebSocket-1.6.1.jar" },
    @{ File = 'slf4j-api-2.0.17.jar';               Url = "$Base/org/slf4j/slf4j-api/2.0.17/slf4j-api-2.0.17.jar" },
    @{ File = 'slf4j-nop-2.0.17.jar';               Url = "$Base/org/slf4j/slf4j-nop/2.0.17/slf4j-nop-2.0.17.jar" },
    @{ File = 'sqlite-jdbc-3.55.0.0.jar';           Url = "$Base/org/xerial/sqlite-jdbc/3.55.0.0/sqlite-jdbc-3.55.0.0.jar" },
    @{ File = 'gson-2.13.2.jar';                    Url = "$Base/com/google/code/gson/gson/2.13.2/gson-2.13.2.jar" },
    # compile-time annotations referenced by Gson's class files; Gson 2.13.x declares it as a required dependency
    @{ File = 'error_prone_annotations-2.41.0.jar'; Url = "$Base/com/google/errorprone/error_prone_annotations/2.41.0/error_prone_annotations-2.41.0.jar" }
)

function Get-Dependency {
    param([hashtable]$Dep)
    $dest = Join-Path $Lib $Dep.File
    if ($ForceDeps -and (Test-Path $dest)) {
        Remove-Item $dest -Force
    }
    if ((Test-Path $dest) -and ((Get-Item $dest).Length -gt 1000)) {
        return
    }
    if ($NoDeps) {
        throw "Dependency missing and -NoDeps was given: $dest"
    }
    $tmp = "$dest.part"
    $errors = @()
    foreach ($attempt in 1..3) {
        foreach ($url in @($Dep.Url)) {
            try {
                if (Test-Path $tmp) { Remove-Item $tmp -Force }
                Write-Host "download $($Dep.File) <- $url" -ForegroundColor Cyan
                $iwr = @{ Uri = $url; OutFile = $tmp; UseBasicParsing = $true; TimeoutSec = 180 }
                if ($Proxy) { $iwr.Proxy = $Proxy }
                Invoke-WebRequest @iwr
                $size = (Get-Item $tmp).Length
                if ($size -lt 1000) { throw "downloaded file is too small ($size bytes)" }
                # jar files are zip archives: check the magic bytes so an HTML error page is never accepted
                $fs = [System.IO.File]::OpenRead($tmp)
                try {
                    $b0 = $fs.ReadByte(); $b1 = $fs.ReadByte()
                } finally { $fs.Dispose() }
                if ($b0 -ne 0x50 -or $b1 -ne 0x4B) { throw "downloaded file is not a jar (bad magic)" }
                Move-Item -Force $tmp $dest
                Write-Host "  ok: $($Dep.File) ($size bytes)"
                return
            } catch {
                $errors += "$url : $($_.Exception.Message)"
                Write-Warning "attempt $attempt failed for $($Dep.File): $($_.Exception.Message)"
                Start-Sleep -Seconds 2
            }
        }
    }
    throw "Could not download $($Dep.File).`n$($errors -join "`n")`nIf Maven Central requires a proxy, pass -Proxy http://HOST:PORT or set HTTPS_PROXY."
}

foreach ($d in $Deps) { Get-Dependency -Dep $d }

$SourceRoot = Join-Path $Root 'src\main\java'
# @(...) keeps the result an array even for a single file (splatting a scalar string passes its characters)
$Sources = @(Get-ChildItem -Path $SourceRoot -Recurse -Filter '*.java' | ForEach-Object { $_.FullName })
if (-not $Sources) { throw "No Java sources under $SourceRoot" }

$ClassPath = ($Deps | ForEach-Object { Join-Path $Lib $_.File }) -join ';'
$TmpOut = Join-Path $Root 'out.tmp'
if (Test-Path $TmpOut) { Remove-Item -Recurse -Force $TmpOut }
New-Item -ItemType Directory -Force -Path $TmpOut | Out-Null

Write-Host "javac ($($Sources.Count) files) -> $Out"
& $Javac --release 17 -encoding UTF-8 -Xlint:all -d $TmpOut -cp $ClassPath @Sources
if ($LASTEXITCODE -ne 0) {
    Remove-Item -Recurse -Force $TmpOut -ErrorAction SilentlyContinue
    throw "javac failed with exit code $LASTEXITCODE"
}

if (Test-Path $Out) { Remove-Item -Recurse -Force $Out }
Move-Item -Force $TmpOut $Out
Write-Host "build ok: $Out" -ForegroundColor Green
