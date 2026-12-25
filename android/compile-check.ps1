#!/usr/bin/env pwsh
# android/compile-check.ps1  (UTF-8 with BOM so Windows PowerShell 5.1 parses the Chinese text)
#
# G2 Android 导入层 · 本机可执行的全部验证（无 gradle / 无 godot-lib.aar 时的替代品）：
#   1) 编译 usum-core（纯 Java，只读引用，不修改）
#   2) 编译 compileStub（GodotPlugin/UsedByGodot/Godot 桩，仅 javac 检查用，不发布）
#   3) 编译 usum-importer 的 main 源码（android.jar + usum-core + 桩）
#   4) 编译并运行纯 JDK 单测 UsumImportJobTest（含 usum-core 的合成镜像测试构造器）
#
# 用法:  powershell -NoProfile -ExecutionPolicy Bypass -File android\compile-check.ps1 [-SkipRun]
# 退出码: 0 = 编译 + 单测全部通过；1 = 编译失败或单测失败。
#
# 明确未覆盖: Gradle/AGP 构建 AAR、godot-lib 真实 API 兼容性、Android 运行时（SAF / 线程 / 存储）。
param(
    [switch]$SkipRun
)

$ErrorActionPreference = 'Stop'
try {
    [Console]::OutputEncoding = [System.Text.UTF8Encoding]::new($false)
    $OutputEncoding = [System.Text.UTF8Encoding]::new($false)
} catch {
    # 非交互宿主下设置控制台编码可能失败，不影响检查本身
}

$androidDir   = $PSScriptRoot
$root         = Split-Path $androidDir -Parent
$moduleDir    = Join-Path $androidDir 'usum-importer'
$javac        = 'D:\DevTool\Android\Android Studio\jbr\bin\javac.exe'
$java         = 'D:\DevTool\Android\Android Studio\jbr\bin\java.exe'
$androidJar   = 'D:\DevTool\Android\Sdk\platforms\android-36\android.jar'
$coreMainDir  = Join-Path $root 'java\importer\usum-core\src\main\java'
$coreTestDir  = Join-Path $root 'java\importer\usum-core\src\test\java\pokeworld\usum\core'
$outRoot      = Join-Path $androidDir 'build\compile-check'

$sep = [System.IO.Path]::PathSeparator

foreach ($req in @($javac, $java, $androidJar, $coreMainDir, $moduleDir)) {
    if (-not (Test-Path -LiteralPath $req)) {
        Write-Host "COMPILE-CHECK FAILED: missing required path: $req"
        exit 1
    }
}

if (Test-Path -LiteralPath $outRoot) { Remove-Item -LiteralPath $outRoot -Recurse -Force }
$stubOut = Join-Path $outRoot 'stub'
$coreOut = Join-Path $outRoot 'core'
$mainOut = Join-Path $outRoot 'main'
$testOut = Join-Path $outRoot 'test'
foreach ($d in @($stubOut, $coreOut, $mainOut, $testOut)) { New-Item -ItemType Directory -Path $d -Force | Out-Null }

Write-Host "[env] javac : $javac"
Write-Host "[env] android.jar : $androidJar"
$prevEap = $ErrorActionPreference
$ErrorActionPreference = 'Continue'
& $javac -version 2>&1 | ForEach-Object { Write-Host "[env] $_" }
$ErrorActionPreference = $prevEap

function Get-JavaSources([string]$dir) {
    return @(Get-ChildItem -LiteralPath $dir -Recurse -File -Filter '*.java' | ForEach-Object { $_.FullName })
}

function Invoke-Compile([string]$step, [string[]]$sources, [string]$classpath, [string]$outDir, [string[]]$expectClasses) {
    Write-Host ""
    Write-Host "== [$step] javac $($sources.Count) source file(s) -> $outDir"
    $argList = @('-J-Dstdout.encoding=UTF-8', '-J-Dstderr.encoding=UTF-8', '-encoding', 'UTF-8', '-d', $outDir)
    if ($classpath) { $argList += @('-classpath', $classpath) }
    $argList += $sources
    $code = 1
    $prev = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        & $javac @argList
        $code = $LASTEXITCODE
    } catch {
        Write-Host "== [$step] javac threw: $($_.Exception.Message)"
        $code = 1
    } finally {
        $ErrorActionPreference = $prev
    }
    $missing = @()
    foreach ($rel in $expectClasses) {
        if (-not (Test-Path -LiteralPath (Join-Path $outDir $rel))) { $missing += $rel }
    }
    Write-Host "== [$step] javac exit=$code expected-classes-missing=$($missing.Count)"
    if ($code -ne 0 -or $missing.Count -gt 0) {
        foreach ($m in $missing) { Write-Host "   missing class: $m" }
        Write-Host "COMPILE-CHECK FAILED: step '$step' did not compile."
        exit 1
    }
}

$sw = [System.Diagnostics.Stopwatch]::StartNew()

# 1) usum-core main（纯 Java）
$coreSources = Get-JavaSources $coreMainDir
Invoke-Compile 'usum-core' $coreSources '' $coreOut @(
    'pokeworld\usum\core\Json.class',
    'pokeworld\usum\core\Ncsd.class',
    'pokeworld\usum\core\Ncch.class',
    'pokeworld\usum\core\RomFs.class',
    'pokeworld\usum\core\Garc.class',
    'pokeworld\usum\core\UsumCci.class'
)

# 2) compileStub（需要 android.jar 的 Activity/Intent）
$stubSources = Get-JavaSources (Join-Path $moduleDir 'src\compileStub\java')
Invoke-Compile 'compileStub' $stubSources $androidJar $stubOut @(
    'org\godotengine\godot\Godot.class',
    'org\godotengine\godot\plugin\GodotPlugin.class',
    'org\godotengine\godot\plugin\UsedByGodot.class'
)

# 3) usum-importer main（Android + 纯 Java 任务 + Godot 桩）
$mainSources = Get-JavaSources (Join-Path $moduleDir 'src\main\java')
Invoke-Compile 'usum-importer-main' $mainSources ("$androidJar$sep$coreOut$sep$stubOut") $mainOut @(
    'pokeworld\android\usum\UsumImportJob.class',
    'pokeworld\android\usum\UsumImportJob$Result.class',
    'pokeworld\android\usum\UsumImportJob$ProgressListener.class',
    'pokeworld\android\usum\SafUriStreams.class',
    'pokeworld\android\usum\UsumImporterPlugin.class'
)

# 4) 测试：本模块 test 源码 + usum-core 的合成镜像构造器（只读引用）
$testSources = @(Get-JavaSources (Join-Path $moduleDir 'src\test\java'))
$helperNames = @('TestSupport.java', 'RomFsBuilder.java', 'GarcBuilder.java', 'SyntheticCci.java')
foreach ($h in $helperNames) {
    $hp = Join-Path $coreTestDir $h
    if (-not (Test-Path -LiteralPath $hp)) {
        Write-Host "COMPILE-CHECK FAILED: missing usum-core test helper: $hp"
        exit 1
    }
    $testSources += $hp
}
Invoke-Compile 'usum-importer-test' $testSources ("$mainOut$sep$coreOut") $testOut @(
    'pokeworld\android\usum\UsumImportJobTest.class',
    'pokeworld\usum\core\SyntheticCciBridge.class',
    'pokeworld\usum\core\SyntheticCci.class'
)

$sw.Stop()
Write-Host ""
Write-Host "[compile] all javac steps OK in $($sw.ElapsedMilliseconds) ms"

if ($SkipRun) {
    Write-Host "COMPILE-CHECK PASSED (compile only; -SkipRun)"
    exit 0
}

Write-Host ""
Write-Host "== [test] java -cp <test;main;core> pokeworld.android.usum.UsumImportJobTest"
$testCp = "$testOut$sep$mainOut$sep$coreOut"
$testCode = 1
$prev = $ErrorActionPreference
$ErrorActionPreference = 'Continue'
try {
    & $java '-Dfile.encoding=UTF-8' '-Dstdout.encoding=UTF-8' '-Dstderr.encoding=UTF-8' '-cp' $testCp 'pokeworld.android.usum.UsumImportJobTest'
    $testCode = $LASTEXITCODE
} catch {
    Write-Host "== [test] java threw: $($_.Exception.Message)"
    $testCode = 1
} finally {
    $ErrorActionPreference = $prev
}
Write-Host "== [test] exit=$testCode"

if ($testCode -ne 0) {
    Write-Host "COMPILE-CHECK FAILED: unit tests exited $testCode"
    exit 1
}
Write-Host ""
Write-Host "COMPILE-CHECK PASSED"
exit 0
