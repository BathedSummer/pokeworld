<#
.SYNOPSIS
  PokeWorld USUM 导入器（importer-java）统一构建 / 测试 / 运行脚本。
  不依赖 Gradle：使用 JBR 的 javac.exe / java.exe，锁定源码级别 17（--release 17），零第三方依赖。

.DESCRIPTION
  产物目录：importer-java/out/（已 gitignore）
    out/classes         usum-core（core 包，不含 convert/）+ cli 的编译结果
    out/test-classes    合成字节单测 + 真实 CCI 集成测试的编译结果
    out/inventory.json  inventory 任务的默认 JSON 输出
    out/cache/          cache 任务的默认缓存目录（含 manifest.json）

  任务：
    build       编译 usum-core（pokeworld.usum.core）与 cli
    test        编译并运行单测（合成字节）；设置 POKEWORLD_USUM_CCI（或 -Cci）时追加真实 CCI 集成测试
    inventory   盘点 CCI（默认写 out/inventory.json）
    extract     按路径解出 RomFS 文件；GARC 可加 -List / -Entry/-Sub
    cache       写最小 manifest.json 到 -OutDir（默认 out/cache）
    cache-info  校验并打印 -OutDir 下的 manifest.json
    clean       删除 out/classes、out/test-classes、out/inventory.json（保留 out/cache 与已提取文件）

.EXAMPLE
  ./build.ps1 -Task build
  ./build.ps1 -Task test
  $env:POKEWORLD_USUM_CCI = 'D:\Pokemon.onl\精灵宝可梦：究极之日.cci'; ./build.ps1 -Task test
  ./build.ps1 -Task inventory -Cci 'D:\Pokemon.onl\精灵宝可梦：究极之日.cci' -JsonOut out/inventory.json
  ./build.ps1 -Task extract -Cci '<cci>' -Path 'a/0/8/6' -List
  ./build.ps1 -Task extract -Cci '<cci>' -Path 'a/0/8/6' -Entry 0 -Sub 0 -OutFile "$env:TEMP\g1-entry0.bin"
  ./build.ps1 -Task cache -Cci '<cci>' -OutDir "$env:TEMP\usum-cache-g1" -Sha256
  ./build.ps1 -Task cache-info -OutDir "$env:TEMP\usum-cache-g1"
#>
[CmdletBinding()]
param(
    [ValidateSet('build', 'test', 'inventory', 'extract', 'cache', 'cache-info', 'clean')]
    [string]$Task = 'build',

    # CCI 路径（只读，绝不复制进仓库）。缺省取环境变量 POKEWORLD_USUM_CCI。
    [string]$Cci = $env:POKEWORLD_USUM_CCI,

    # extract：RomFS 路径（如 a/0/8/6）
    [string]$Path,

    # extract：GARC 条目索引（-1 表示不解条目，只做摘要/列表）
    [int]$Entry = -1,

    # extract：子文件索引（默认 0）
    [int]$Sub = 0,

    # extract：输出文件（写到仓库外的临时目录）
    [string]$OutFile,

    # extract：二进制写到标准输出
    [switch]$Stdout,

    # extract：列出 GARC 条目表
    [switch]$List,

    # extract：限制列表条目数（0 = 全部）
    [int]$Limit = 0,

    # inventory：JSON 输出路径（默认 out/inventory.json）
    [string]$JsonOut,

    # cache / cache-info：缓存目录（cache 默认 out/cache；cache-info 必填）
    [string]$OutDir,

    # cache：额外计算源 CCI 的 SHA-256（3.4 GiB，约数秒）
    [switch]$Sha256,

    # JBR（JDK）根目录
    [string]$JavaHome = 'D:\DevTool\Android\Android Studio\jbr'
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

# 子进程（java）输出为 UTF-8；控制台按 UTF-8 解码，避免中文乱码。
try {
    [Console]::OutputEncoding = [System.Text.UTF8Encoding]::new($false)
} catch {
    # 无控制台或重定向时忽略
}
$OutputEncoding = [System.Text.UTF8Encoding]::new($false)

$root = $PSScriptRoot
# 注意：PowerShell 变量大小写不敏感，产物目录不能叫 $outDir（会覆盖参数 $OutDir）。
$outRoot = Join-Path $root 'out'
$classesDir = Join-Path $outRoot 'classes'
$testClassesDir = Join-Path $outRoot 'test-classes'
$javaExe = Join-Path $JavaHome 'bin\java.exe'
$javacExe = Join-Path $JavaHome 'bin\javac.exe'

function Assert-Jdk {
    if (-not (Test-Path -LiteralPath $javacExe)) {
        throw "找不到 javac：$javacExe（用 -JavaHome 指定 JDK/JBR 根目录）"
    }
    if (-not (Test-Path -LiteralPath $javaExe)) {
        throw "找不到 java：$javaExe（用 -JavaHome 指定 JDK/JBR 根目录）"
    }
}

function Invoke-Java {
    param([string[]]$JavaArgs, [hashtable]$Env = @{})
    $saved = @{}
    foreach ($k in $Env.Keys) {
        $saved[$k] = [Environment]::GetEnvironmentVariable($k, 'Process')
        [Environment]::SetEnvironmentVariable($k, $Env[$k], 'Process')
    }
    try {
        # 注意：Windows PowerShell 5.1 会把未加引号的 -Dfile.encoding=UTF-8 拆成两个参数（-Dfile 与 .encoding=UTF-8），
        # 因此这里不传 -D 选项：CLI 的 Main 与测试入口 TestMain 都在代码里显式以 UTF-8 写出。
        # Out-Host：让子进程输出直接上屏，而不是被函数当作返回值收集（否则调用方拿到的是输出数组而非退出码）。
        & $javaExe @JavaArgs | Out-Host
        return $LASTEXITCODE
    } finally {
        foreach ($k in $Env.Keys) {
            [Environment]::SetEnvironmentVariable($k, $saved[$k], 'Process')
        }
    }
}

function Invoke-Build {
    Assert-Jdk
    $coreDir = Join-Path $root 'usum-core\src\main\java\pokeworld\usum\core'
    $cliDir = Join-Path $root 'cli\src\main\java\pokeworld\usum\cli'
    if (-not (Test-Path -LiteralPath $coreDir)) { throw "缺少源码目录：$coreDir" }
    if (-not (Test-Path -LiteralPath $cliDir)) { throw "缺少源码目录：$cliDir" }

    # 只编译 core 包 + cli：显式列出文件，避免误编并行开发的 pokeworld.usum.convert 包。
    $sources = @()
    $sources += (Get-ChildItem -LiteralPath $coreDir -Recurse -File -Filter '*.java' | Sort-Object FullName | ForEach-Object { $_.FullName })
    $sources += (Get-ChildItem -LiteralPath $cliDir -Recurse -File -Filter '*.java' | Sort-Object FullName | ForEach-Object { $_.FullName })
    if ($sources.Count -eq 0) { throw '没有找到可编译的 Java 源文件' }

    if (Test-Path -LiteralPath $classesDir) { Remove-Item -LiteralPath $classesDir -Recurse -Force }
    New-Item -ItemType Directory -Force -Path $classesDir | Out-Null

    Write-Host "== javac (--release 17) 编译 core+cli，共 $($sources.Count) 个源文件 =="
    & $javacExe --release 17 -encoding UTF-8 -Xlint:all -d $classesDir @sources | Out-Host
    if ($LASTEXITCODE -ne 0) { throw "javac 失败（退出码 $LASTEXITCODE）" }
    Write-Host "构建完成：$classesDir"
}

function Invoke-BuildTests {
    Assert-Jdk
    $testDir = Join-Path $root 'usum-core\src\test\java\pokeworld\usum\core'
    if (-not (Test-Path -LiteralPath $testDir)) { throw "缺少测试源码目录：$testDir" }
    $testSources = @(Get-ChildItem -LiteralPath $testDir -Recurse -File -Filter '*.java' | Sort-Object FullName | ForEach-Object { $_.FullName })
    if ($testSources.Count -eq 0) { throw '没有找到测试源文件' }

    if (-not (Test-Path -LiteralPath $classesDir)) { Invoke-Build }
    if (Test-Path -LiteralPath $testClassesDir) { Remove-Item -LiteralPath $testClassesDir -Recurse -Force }
    New-Item -ItemType Directory -Force -Path $testClassesDir | Out-Null

    Write-Host "== javac (--release 17) 编译测试，共 $($testSources.Count) 个源文件 =="
    & $javacExe --release 17 -encoding UTF-8 -Xlint:all -cp $classesDir -d $testClassesDir @testSources | Out-Host
    if ($LASTEXITCODE -ne 0) { throw "测试 javac 失败（退出码 $LASTEXITCODE）" }

    $envTable = @{}
    if (-not [string]::IsNullOrWhiteSpace($Cci)) {
        $envTable['POKEWORLD_USUM_CCI'] = $Cci
        Write-Host "== 真实 CCI 集成测试已启用：$Cci =="
    } else {
        Write-Host '== 未设置 POKEWORLD_USUM_CCI：只跑合成字节单测（集成测试 SKIP）=='
    }
    $cp = "$classesDir;$testClassesDir"
    return (Invoke-Java -JavaArgs @('-cp', $cp, 'pokeworld.usum.core.TestMain') -Env $envTable)
}

function Invoke-Cli {
    param([string[]]$CliArgs)
    if (-not (Test-Path -LiteralPath $classesDir)) { Invoke-Build }
    Write-Host ("== java pokeworld.usum.cli.Main " + ($CliArgs -join ' ') + " ==")
    return (Invoke-Java -JavaArgs (@('-cp', $classesDir, 'pokeworld.usum.cli.Main') + $CliArgs))
}

function Require-Cci {
    if ([string]::IsNullOrWhiteSpace($Cci)) {
        throw '缺少 -Cci <cci 路径>（或设置环境变量 POKEWORLD_USUM_CCI）'
    }
    if (-not (Test-Path -LiteralPath $Cci -PathType Leaf)) {
        throw "CCI 文件不存在：$Cci"
    }
}

function Require-OutDir {
    if ([string]::IsNullOrWhiteSpace($OutDir)) {
        throw '缺少 -OutDir <缓存目录>'
    }
}

$clock = [System.Diagnostics.Stopwatch]::StartNew()
$code = 0
switch ($Task) {
    'build' {
        Invoke-Build
        $code = 0
    }
    'test' {
        Invoke-Build
        $code = Invoke-BuildTests
    }
    'inventory' {
        Require-Cci
        if ([string]::IsNullOrWhiteSpace($JsonOut)) {
            New-Item -ItemType Directory -Force -Path $outRoot | Out-Null
            $JsonOut = Join-Path $outRoot 'inventory.json'
        }
        $a = @('inventory', '--cci', $Cci, '--json', $JsonOut)
        $code = Invoke-Cli -CliArgs $a
        if ($code -eq 0) { Write-Host "JSON 已写出：$JsonOut" }
    }
    'extract' {
        Require-Cci
        if ([string]::IsNullOrWhiteSpace($Path)) { throw 'extract 需要 -Path <RomFS 路径>' }
        $a = @('extract', '--cci', $Cci, '--path', $Path)
        if ($Entry -ge 0) {
            $a += @('--entry', "$Entry", '--sub', "$Sub")
            if (-not $Stdout -and [string]::IsNullOrWhiteSpace($OutFile)) {
                throw 'GARC 条目解出需要 -OutFile <文件>（建议写到 %TEMP%）或 -Stdout'
            }
        }
        if ($List) { $a += '--list' }
        if ($Limit -gt 0) { $a += @('--limit', "$Limit") }
        if ($Stdout) { $a += '--stdout' }
        if (-not [string]::IsNullOrWhiteSpace($OutFile)) { $a += @('--out', $OutFile) }
        $code = Invoke-Cli -CliArgs $a
        if ($code -eq 0 -and -not [string]::IsNullOrWhiteSpace($OutFile)) { Write-Host "已写出：$OutFile" }
    }
    'cache' {
        Require-Cci
        if ([string]::IsNullOrWhiteSpace($OutDir)) {
            $OutDir = Join-Path $outRoot 'cache'
            Write-Host "未指定 -OutDir，使用默认：$OutDir"
        }
        $a = @('cache', '--cci', $Cci, '--out', $OutDir)
        if ($Sha256) { $a += '--sha256' }
        $code = Invoke-Cli -CliArgs $a
    }
    'cache-info' {
        Require-OutDir
        $a = @('cache-info', '--dir', $OutDir)
        $code = Invoke-Cli -CliArgs $a
    }
    'clean' {
        foreach ($p in @($classesDir, $testClassesDir, (Join-Path $outRoot 'inventory.json'))) {
            if (Test-Path -LiteralPath $p) {
                Remove-Item -LiteralPath $p -Recurse -Force
                Write-Host "已删除：$p"
            }
        }
        $code = 0
    }
}
$clock.Stop()
Write-Host ("任务 {0} 结束（退出码 {1}，耗时 {2} ms）" -f $Task, $code, $clock.ElapsedMilliseconds)
exit $code
