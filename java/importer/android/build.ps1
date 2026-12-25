<#
.SYNOPSIS
  Builds / tests the PokeWorld Android SAF importer AAR without Gradle.

.DESCRIPTION
  Layout:
    src/main/java/com/pokeworld/importer/core/*.java   pure-Java core (no Android imports)
    src/main/java/com/pokeworld/importer/*.java        Android layer (SafImportSession, AppPrivatePaths, PokeWorldSafImport)
    src/test/java/.../ImportCoreTest.java              standalone JVM test (main(), no framework)
    src/main/AndroidManifest.xml                       library manifest (v2 Godot plugin meta-data, no permissions)
    build/pokeworld-saf-import.aar                     build output
    godot/android/plugins/pokeworld-saf-import.aar     deployed copy (unless -NoDeploy)

  Toolchain (no Gradle, no network access to services.gradle.org needed):
    - JDK 17+ (javac/jar/java). Default: JBR shipped with Android Studio, or $env:JAVA_HOME.
    - Android SDK: platforms/android-*/android.jar (only for the Android layer).
    - godot-lib: an AAR containing org/godotengine/godot/plugin/GodotPlugin.class.
      Resolution order: -GodotLibAar, $env:GODOT_LIB_AAR, cached download
      (build/godot-lib/godot-<version>.aar). If none is available the script still
      compiles the core + plain Android layer (no GodotPlugin) and exits 3 to report
      the blocked AAR step.

  Maven Central coordinates for godot-lib:
    https://repo1.maven.org/maven2/org/godotengine/godot/4.8.0.stable/godot-4.8.0.stable.aar

.EXAMPLE
  pwsh -File java/importer/android/build.ps1 -Task all
  pwsh -File java/importer/android/build.ps1 -Task test
  pwsh -File java/importer/android/build.ps1 -Task aar -GodotLibAar D:\tmp\godot-4.8.0.stable.aar
#>
[CmdletBinding()]
param(
    [ValidateSet('all', 'test', 'compile', 'aar', 'clean')]
    [string]$Task = 'all',

    [string]$JavaHome = $(if ($env:JAVA_HOME) { $env:JAVA_HOME } else { 'D:\DevTool\Android\Android Studio\jbr' }),

    [string]$AndroidSdk = $(if ($env:ANDROID_HOME) { $env:ANDROID_HOME } elseif ($env:ANDROID_SDK_ROOT) { $env:ANDROID_SDK_ROOT } else { 'D:\DevTool\Android\Sdk' }),

    [string]$AndroidJar = '',

    [string]$GodotLibAar = $env:GODOT_LIB_AAR,

    [string]$GodotLibVersion = '4.8.0.stable',

    [string]$GodotLibUrl = '',

    [switch]$NoDownload,

    [switch]$NoDeploy,

    [string]$DeployDir = ''
)

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'

$root = Split-Path -Parent $MyInvocation.MyCommand.Path
# G1 shared core (pokeworld.usum.core): compiled from source and bundled into the AAR so
# SafByteSource / the plugin can consume the SAF descriptor without a separate artifact.
$importerRoot = Split-Path -Parent $root
$usumCoreSrc = Join-Path $importerRoot 'usum-core\src\main\java'
$srcMainJava = Join-Path $root 'src\main\java'
$srcTestJava = Join-Path $root 'src\test\java'
$manifestPath = Join-Path $root 'src\main\AndroidManifest.xml'
$buildDir = Join-Path $root 'build'
$classesDir = Join-Path $buildDir 'classes'
$usumClassesDir = Join-Path $buildDir 'usum-core-classes'
$testClassesDir = Join-Path $buildDir 'test-classes'
$godotLibCache = Join-Path $buildDir 'godot-lib'
$godotClassesJar = Join-Path $godotLibCache 'godot-classes.jar'
$aarOut = Join-Path $buildDir 'pokeworld-saf-import.aar'
$aarName = 'pokeworld-saf-import.aar'
if (-not $DeployDir) {
    $repoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $root))
    $DeployDir = Join-Path $repoRoot 'godot\android\plugins'
}

function Write-Step([string]$Message) {
    Write-Host ""
    Write-Host "== $Message =="
}

function Find-AndroidJar([string]$sdk, [string]$override) {
    if ($override) {
        if (-not (Test-Path $override)) { throw "AndroidJar not found: $override" }
        return (Resolve-Path $override).Path
    }
    $platforms = Join-Path $sdk 'platforms'
    if (-not (Test-Path $platforms)) { throw "Android platforms directory not found: $platforms (use -AndroidSdk or -AndroidJar)" }
    $candidates = @(Get-ChildItem $platforms -Directory |
        Sort-Object -Property Name -Descending |
        ForEach-Object { Join-Path $_.FullName 'android.jar' } |
        Where-Object { Test-Path $_ })
    if ($candidates.Count -eq 0) { throw "No android.jar found under $platforms" }
    return (Resolve-Path $candidates[0]).Path
}

function Resolve-GodotLib([string]$aarParam, [string]$version, [string]$url, [bool]$noDownload, [string]$cacheDir) {
    if ($aarParam) {
        if (-not (Test-Path $aarParam)) { throw "GodotLibAar not found: $aarParam" }
        return (Resolve-Path $aarParam).Path
    }
    $dest = Join-Path $cacheDir "godot-$version.aar"
    if (Test-Path $dest) { return $dest }
    if ($noDownload) { return $null }
    if (-not $url) {
        $url = "https://repo1.maven.org/maven2/org/godotengine/godot/$version/godot-$version.aar"
    }
    Write-Host "[godot-lib] downloading $url"
    Write-Host "[godot-lib] target $dest"
    New-Item -ItemType Directory -Force -Path $cacheDir | Out-Null
    $tmp = "$dest.part"
    try {
        try { [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 } catch { }
        Invoke-WebRequest -Uri $url -OutFile $tmp -UseBasicParsing -TimeoutSec 900
        Move-Item -Force $tmp $dest
        Write-Host "[godot-lib] downloaded $([math]::Round((Get-Item $dest).Length / 1MB, 1)) MB"
        return $dest
    } catch {
        Write-Warning "[godot-lib] download failed: $($_.Exception.Message)"
        Remove-Item -Force -ErrorAction SilentlyContinue $tmp
        return $null
    }
}

function Expand-GodotClassesJar([string]$aarPath, [string]$outJar) {
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    New-Item -ItemType Directory -Force -Path (Split-Path -Parent $outJar) | Out-Null
    $zip = [System.IO.Compression.ZipFile]::OpenRead($aarPath)
    try {
        $entry = $zip.Entries | Where-Object { $_.FullName -eq 'classes.jar' } | Select-Object -First 1
        if (-not $entry) { throw "classes.jar not found inside $aarPath" }
        [System.IO.Compression.ZipFileExtensions]::ExtractToFile($entry, $outJar, $true)
    } finally {
        $zip.Dispose()
    }
}

function Invoke-Javac([string[]]$sources, [string]$classpath, [string]$outDir, [string]$argFile) {
    if ($sources.Count -eq 0) { throw "No sources to compile for $argFile" }
    New-Item -ItemType Directory -Force -Path $outDir | Out-Null
    $lines = @($sources | ForEach-Object { '"' + ($_ -replace '\\', '/') + '"' })
    Set-Content -Path $argFile -Value $lines -Encoding ASCII
    $arguments = @('-encoding', 'UTF-8', '--release', '17', '-Xlint:all', '-d', $outDir)
    if ($classpath) { $arguments += @('-cp', $classpath) }
    $arguments += ('@' + $argFile)
    & $javac @arguments
    if ($LASTEXITCODE -ne 0) { throw "javac failed (exit $LASTEXITCODE); argfile: $argFile" }
}

function Get-Hash([string]$path) {
    return (Get-FileHash -Algorithm SHA256 -Path $path).Hash.ToLowerInvariant()
}

function Show-Info([string]$path) {
    $item = Get-Item $path
    Write-Host ("  file:   {0}" -f $path)
    Write-Host ("  size:   {0} bytes ({1:N1} KB)" -f $item.Length, ($item.Length / 1KB))
    Write-Host ("  sha256: {0}" -f (Get-Hash $path))
}

# ---- tool lookup --------------------------------------------------------------------------

$javac = Join-Path $JavaHome 'bin\javac.exe'
$java = Join-Path $JavaHome 'bin\java.exe'
$jar = Join-Path $JavaHome 'bin\jar.exe'
if (-not (Test-Path $javac)) { throw "javac not found at $javac (use -JavaHome or set JAVA_HOME)" }
if (-not (Test-Path $java)) { throw "java not found at $java (use -JavaHome or set JAVA_HOME)" }
if (-not (Test-Path $jar)) { throw "jar not found at $jar (use -JavaHome or set JAVA_HOME)" }

$coreSources = @(Get-ChildItem (Join-Path $srcMainJava 'com\pokeworld\importer\core') -Filter '*.java' | ForEach-Object { $_.FullName })
if (-not (Test-Path $usumCoreSrc)) {
    throw "G1 usum-core sources not found: $usumCoreSrc (SafByteSource implements pokeworld.usum.core.ByteSource; expected java\importer\usum-core\src\main\java)"
}
$usumCoreSources = @(Get-ChildItem $usumCoreSrc -Recurse -Filter '*.java' | ForEach-Object { $_.FullName })
$androidSourcesAll = @(Get-ChildItem (Join-Path $srcMainJava 'com\pokeworld\importer') -Filter '*.java' | ForEach-Object { $_.FullName })
$pluginSource = Join-Path $srcMainJava 'com\pokeworld\importer\PokeWorldSafImport.java'
$androidSourcesNoPlugin = @($androidSourcesAll | Where-Object { $_ -ne $pluginSource })
$testSources = @(Get-ChildItem (Join-Path $srcTestJava 'com\pokeworld\importer\core') -Filter '*.java' | ForEach-Object { $_.FullName })

Write-Host "PokeWorld SAF importer build (no Gradle)"
Write-Host "  task:       $Task"
Write-Host "  java home:  $JavaHome"
Write-Host "  build dir:  $buildDir"

if ($Task -eq 'clean') {
    Write-Step 'clean'
    if (Test-Path $buildDir) {
        Remove-Item -Recurse -Force $buildDir
        Write-Host "removed $buildDir"
    } else {
        Write-Host "nothing to clean"
    }
    exit 0
}

# ---- test task (no Android / godot-lib needed) --------------------------------------------

$runTests = {
    Write-Step 'test: compile pure-Java core and ImportCoreTest'
    if (Test-Path $classesDir) { Remove-Item -Recurse -Force $classesDir }
    Invoke-Javac -sources $coreSources -classpath '' -outDir $classesDir -argFile (Join-Path $buildDir 'sources-core.txt')
    if (Test-Path $testClassesDir) { Remove-Item -Recurse -Force $testClassesDir }
    Invoke-Javac -sources $testSources -classpath $classesDir -outDir $testClassesDir -argFile (Join-Path $buildDir 'sources-test.txt')
    Write-Host "[test] running com.pokeworld.importer.core.ImportCoreTest"
    & $java '-Dfile.encoding=UTF-8' -cp "$classesDir;$testClassesDir" 'com.pokeworld.importer.core.ImportCoreTest'
    if ($LASTEXITCODE -ne 0) { throw "ImportCoreTest failed (exit $LASTEXITCODE)" }
}

if ($Task -eq 'test') {
    & $runTests
    exit 0
}

# ---- compile Android layer + AAR ----------------------------------------------------------

$androidJarPath = Find-AndroidJar -sdk $AndroidSdk -override $AndroidJar
Write-Host "  android.jar: $androidJarPath"

$godotAarPath = Resolve-GodotLib -aarParam $GodotLibAar -version $GodotLibVersion -url $GodotLibUrl -noDownload:$NoDownload -cacheDir $godotLibCache
$haveGodotLib = $false
$classpathForAndroid = $androidJarPath
if ($godotAarPath) {
    try {
        Expand-GodotClassesJar -aarPath $godotAarPath -outJar $godotClassesJar
        $haveGodotLib = $true
        Write-Host "  godot-lib:  $godotAarPath"
        Write-Host "  godot classes jar: $godotClassesJar"
    } catch {
        Write-Warning "[godot-lib] could not extract classes.jar: $($_.Exception.Message)"
        $haveGodotLib = $false
    }
} else {
    Write-Warning "[godot-lib] not available: PokeWorldSafImport.java cannot be compiled"
}

if ($Task -eq 'all') {
    & $runTests
}

if ($Task -eq 'all' -or $Task -eq 'compile' -or $Task -eq 'aar') {
    Write-Step 'compile: pure-Java core'
    if (-not (Test-Path (Join-Path $classesDir 'com\pokeworld\importer\core\ImportCore.class'))) {
        if (Test-Path $classesDir) { Remove-Item -Recurse -Force $classesDir }
        Invoke-Javac -sources $coreSources -classpath '' -outDir $classesDir -argFile (Join-Path $buildDir 'sources-core.txt')
    }

    Write-Step 'compile: G1 usum-core (ByteSource adapter dependency, bundled into the AAR)'
    if (Test-Path $usumClassesDir) { Remove-Item -Recurse -Force $usumClassesDir }
    Invoke-Javac -sources $usumCoreSources -classpath '' -outDir $usumClassesDir -argFile (Join-Path $buildDir 'sources-usum-core.txt')
    Write-Host "[compile] usum-core: $($usumCoreSources.Count) sources -> $usumClassesDir"

    Write-Step 'compile: Android layer'
    if ($haveGodotLib) {
        $cp = "$androidJarPath;$godotClassesJar;$classesDir;$usumClassesDir"
        $toCompile = @($coreSources) + @($androidSourcesAll)
        Invoke-Javac -sources $toCompile -classpath $cp -outDir $classesDir -argFile (Join-Path $buildDir 'sources-android.txt')
        Write-Host "[compile] core + Android layer + GodotPlugin + SafByteSource compiled against android.jar, godot-lib and G1 usum-core"
    } else {
        $cp = "$androidJarPath;$classesDir;$usumClassesDir"
        $toCompile = @($coreSources) + @($androidSourcesNoPlugin)
        Invoke-Javac -sources $toCompile -classpath $cp -outDir $classesDir -argFile (Join-Path $buildDir 'sources-android-nogodot.txt')
        Write-Host "[compile] core + plain Android layer (SafImportSession, AppPrivatePaths, SafByteSource) compiled against android.jar and G1 usum-core"
        Write-Host "[blocked] PokeWorldSafImport.java needs org.godotengine.godot.plugin.GodotPlugin."
        Write-Host "          Supply godot-lib with one of:"
        Write-Host "            1) -GodotLibAar <path-to-godot-4.8.0.stable.aar>"
        Write-Host "            2) `$env:GODOT_LIB_AAR=<path>"
        Write-Host "            3) download:"
        Write-Host "               Invoke-WebRequest https://repo1.maven.org/maven2/org/godotengine/godot/$GodotLibVersion/godot-$GodotLibVersion.aar -OutFile `"$godotLibCache\godot-$GodotLibVersion.aar`""
        Write-Host "          AAR not produced. Blocked task: aar."
        if ($Task -eq 'compile') { exit 0 }
        exit 3
    }
}

if ($Task -eq 'compile') {
    exit 0
}

if ($Task -eq 'aar' -or $Task -eq 'all') {
    Write-Step 'aar: package classes.jar + AndroidManifest.xml'
    $stage = Join-Path $buildDir 'aar-stage'
    if (Test-Path $stage) { Remove-Item -Recurse -Force $stage }
    New-Item -ItemType Directory -Force -Path $stage | Out-Null
    $classesJar = Join-Path $stage 'classes.jar'
    $manifestStage = Join-Path $stage 'AndroidManifest.xml'

    & $jar --create --file $classesJar --no-manifest -C $classesDir . -C $usumClassesDir .
    if ($LASTEXITCODE -ne 0) { throw "jar failed creating classes.jar" }
    Copy-Item -Force $manifestPath $manifestStage

    if (Test-Path $aarOut) { Remove-Item -Force $aarOut }
    & $jar --create --file $aarOut --no-manifest -C $stage classes.jar -C $stage AndroidManifest.xml
    if ($LASTEXITCODE -ne 0) { throw "jar failed creating $aarOut" }

    Write-Step 'verify: AAR contents'
    $aarEntries = @(& $jar --list --file $aarOut)
    if ($LASTEXITCODE -ne 0) { throw "jar --list failed on $aarOut" }
    foreach ($entry in $aarEntries) { Write-Host "  aar: $entry" }
    if (-not ($aarEntries -contains 'classes.jar')) { throw "AAR missing classes.jar" }
    if (-not ($aarEntries -contains 'AndroidManifest.xml')) { throw "AAR missing AndroidManifest.xml" }

    $classEntries = @(& $jar --list --file $classesJar)
    foreach ($entry in $classEntries) { Write-Host "  classes.jar: $entry" }
    $requiredClasses = @(
        'com/pokeworld/importer/PokeWorldSafImport.class',
        'com/pokeworld/importer/SafImportSession.class',
        'com/pokeworld/importer/AppPrivatePaths.class',
        'com/pokeworld/importer/SafByteSource.class',
        'com/pokeworld/importer/core/ImportCore.class',
        'com/pokeworld/importer/core/FileChannelRangeSource.class',
        'com/pokeworld/importer/core/RangeSource.class',
        'pokeworld/usum/core/ByteSource.class',
        'pokeworld/usum/core/Ncsd.class',
        'pokeworld/usum/core/UsumException.class'
    )
    foreach ($cls in $requiredClasses) {
        if (-not ($classEntries -contains $cls)) { throw "classes.jar missing $cls" }
    }
    if (-not (Select-String -Path $manifestStage -Pattern 'org\.godotengine\.plugin\.v1\.PokeWorldSafImport' -Quiet)) {
        throw "AndroidManifest.xml missing the v1 plugin meta-data"
    }
    if (Select-String -Path $manifestStage -Pattern 'uses-permission' -Quiet) {
        throw "AndroidManifest.xml must not declare permissions"
    }
    Write-Host "[verify] AAR entries, required classes (incl. SafByteSource + bundled G1 usum-core) and v1 plugin meta-data OK (no permissions declared)"

    Write-Step 'artifact'
    Show-Info $aarOut

    if (-not $NoDeploy) {
        if (-not (Test-Path $DeployDir)) { New-Item -ItemType Directory -Force -Path $DeployDir | Out-Null }
        $deployed = Join-Path $DeployDir $aarName
        Copy-Item -Force $aarOut $deployed
        Write-Step 'deployed'
        Show-Info $deployed
        if (Test-Path (Join-Path $DeployDir 'pokeworld-saf-import.gdap')) {
            Write-Host "  gdap:   $(Join-Path $DeployDir 'pokeworld-saf-import.gdap')"
        }
    }
}

exit 0
