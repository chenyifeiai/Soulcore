<#
.SYNOPSIS
    SC7.0 一键编译脚本 —— configure + 编译 worldserver / authserver。

.DESCRIPTION
    自动载入本机 MSVC 环境，按既定参数 configure，然后编译。
    依赖路径默认指向 D:\bianyi\_依赖工具（见 docs\编译环境说明.md）。

.PARAMETER Root
    SC7.0 工作区根目录，默认 E:\Soulcore

.PARAMETER Config
    编译配置，默认 RelWithDebInfo（与原产物一致）

.PARAMETER Target
    编译目标，默认 worldserver authserver

.PARAMETER Jobs
    并行数，默认 8

.PARAMETER Reconfigure
    强制重新 configure（改了 CMake 参数或模块增删后用）

.EXAMPLE
    .\build.ps1
    .\build.ps1 -Target worldserver -Jobs 12
    .\build.ps1 -Reconfigure
#>
[CmdletBinding()]
param(
    [string]$Root = 'E:\Soulcore',
    [string]$Config = 'RelWithDebInfo',
    [string[]]$Target = @('worldserver','authserver'),
    [int]$Jobs = 8,
    [switch]$Reconfigure
)

$ErrorActionPreference = 'Stop'

# ── 路径配置（按本机实际情况调整）──────────────────────────────────────────
$TOOLS       = 'D:\bianyi\_依赖工具'
$VCVARS      = 'E:\Microsoft\VC\Auxiliary\Build\vcvars64.bat'
$CMAKE       = Join-Path $TOOLS 'CMake\bin\cmake.exe'
$BOOST       = Join-Path $TOOLS 'boost_1_88_0'
$MYSQL       = Join-Path $TOOLS 'MySQL\MySQL Server 8.4'
$OPENSSL     = Join-Path $TOOLS 'OpenSSL-Win64'

$SourceDir = Join-Path $Root 'core\azerothcore-wotlk'
$BuildDir  = Join-Path $Root 'build'
$InstallDir = Join-Path $BuildDir 'bin'

function Write-Step { param($m) Write-Host "`n==> $m" -ForegroundColor Cyan }
function Write-Ok   { param($m) Write-Host "    [OK] $m" -ForegroundColor Green }
function Fail { param($m) Write-Host "    [X] $m" -ForegroundColor Red; exit 1 }

# ── 前置检查 ────────────────────────────────────────────────────────────────
Write-Host "SC7.0 编译" -ForegroundColor White
Write-Host "源码: $SourceDir"
Write-Host "构建: $BuildDir"

$checks = @{
    'vcvars64.bat' = $VCVARS
    'CMake'        = $CMAKE
    'Boost 头文件'  = Join-Path $BOOST 'boost\version.hpp'
    'MySQL 头文件'  = Join-Path $MYSQL 'include\mysql.h'
    'MySQL 库'      = Join-Path $MYSQL 'lib\libmysql.lib'
    'OpenSSL 头文件'= Join-Path $OPENSSL 'include\openssl\ssl.h'
    'OpenSSL 库'    = Join-Path $OPENSSL 'lib\VC\x64\MD\libssl.lib'
}
$missing = @()
foreach ($k in $checks.Keys) { if (-not (Test-Path -LiteralPath $checks[$k])) { $missing += "$k -> $($checks[$k])" } }
if ($missing.Count -gt 0) {
    Write-Host '缺少以下依赖：' -ForegroundColor Red
    $missing | ForEach-Object { Write-Host "  - $_" -ForegroundColor Red }
    Fail '依赖不完整，请检查 -TOOLS 路径配置。'
}
if (-not (Test-Path (Join-Path $SourceDir 'CMakeLists.txt'))) {
    Fail "源码不存在: $SourceDir`n请先运行 .\setup.ps1"
}

# ── Boost 库收集（bin.v2 深层目录 -> 平坦目录，CMake 才找得到）──────────────
$boostLibs = Join-Path $TOOLS 'boost_libs'
if (-not (Test-Path $boostLibs)) {
    Write-Step '收集 Boost 库到平坦目录'
    New-Item -ItemType Directory -Path $boostLibs -Force | Out-Null
    Get-ChildItem (Join-Path $BOOST 'bin.v2') -Recurse -Filter '*.lib' -ErrorAction SilentlyContinue |
        Copy-Item -Destination $boostLibs -Force
    $n = (Get-ChildItem $boostLibs -Filter '*.lib' | Measure-Object).Count
    Write-Host "    已收集 $n 个 .lib"
    if ($n -eq 0) { Fail 'Boost 库收集失败（bin.v2 下没有 .lib？需要先编译 Boost）' }
}

# ── 组装 CMake 参数 ─────────────────────────────────────────────────────────
$cmakeArgs = @(
    '-S', $SourceDir, '-B', $BuildDir,
    '-G', 'Visual Studio 17 2022', '-A', 'x64',
    "-DCMAKE_INSTALL_PREFIX=$($InstallDir -replace '\\','/')",
    '-DMODULES=static',
    '-DSCRIPTS=static',
    '-DTOOLS_BUILD=all',
    '-DBUILD_TESTING=OFF',
    "-DBoost_INCLUDE_DIR=$($BOOST -replace '\\','/')",
    "-DBoost_LIBRARY_DIR_RELEASE=$($boostLibs -replace '\\','/')",
    "-DBoost_LIBRARY_DIR_DEBUG=$($boostLibs -replace '\\','/')",
    "-DMYSQL_INCLUDE_DIR=$((Join-Path $MYSQL 'include') -replace '\\','/')",
    "-DMYSQL_LIBRARY=$((Join-Path $MYSQL 'lib\libmysql.lib') -replace '\\','/')",
    "-DMYSQL_EXECUTABLE=$((Join-Path $MYSQL 'bin\mysql.exe') -replace '\\','/')",
    "-DOPENSSL_ROOT_DIR=$($OPENSSL -replace '\\','/')",
    "-DOPENSSL_INCLUDE_DIR=$((Join-Path $OPENSSL 'include') -replace '\\','/')"
)

# ── 载入 MSVC 环境变量 ──────────────────────────────────────────────────────
# 不用中间 .bat 文件：本机代码页 936，写入含中文路径的 .bat 会变乱码导致 cmd 找不到路径。
# 改为直接捕获 vcvars64.bat 导出的环境变量，注入当前进程。
function Import-VcEnv {
    param([string]$VcVars)
    $raw = cmd /c "`"$VcVars`" >nul 2>&1 && set"
    if (-not $raw) { Fail "无法从 vcvars64.bat 读取环境: $VcVars" }
    $count = 0
    foreach ($line in $raw) {
        $i = $line.IndexOf('=')
        if ($i -lt 1) { continue }
        $name = $line.Substring(0, $i)
        $val  = $line.Substring($i + 1)
        # 跳过 cmd 内部变量
        if ($name -match '^(PROMPT|COMSPEC|PATHEXT|=)') { continue }
        Set-Item -Path "env:$name" -Value $val -ErrorAction SilentlyContinue
        $count++
    }
    return $count
}

Write-Step '载入 MSVC 环境'
$n = Import-VcEnv -VcVars $VCVARS
Write-Host "    已注入 $n 个环境变量"
if (-not (Get-Command cl.exe -ErrorAction SilentlyContinue)) {
    Fail 'cl.exe 不在 PATH，MSVC 环境载入失败。'
}
Write-Ok ("cl.exe -> " + (Get-Command cl.exe).Source)

# ── 执行 CMake ──────────────────────────────────────────────────────────────
$needConfigure = $Reconfigure -or (-not (Test-Path (Join-Path $BuildDir 'CMakeCache.txt')))

if ($needConfigure) {
    Write-Step '配置 (CMake configure)'
    & $CMAKE @cmakeArgs
    if ($LASTEXITCODE -ne 0) { Fail "configure 失败（exit $LASTEXITCODE）" }
    Write-Ok 'configure 完成'
} else {
    Write-Host "`n    沿用已有配置（要重新配置加 -Reconfigure）" -ForegroundColor DarkGray
}

Write-Step '编译'
$buildArgs = @('--build', $BuildDir, '--config', $Config, '--parallel', $Jobs)
foreach ($t in $Target) { $buildArgs += @('--target', $t) }
Write-Host "    配置: $Config   目标: $($Target -join ', ')   并行: $Jobs"
Write-Host ''
& $CMAKE @buildArgs
$code = $LASTEXITCODE

Write-Host ''
if ($code -ne 0) { Fail "编译失败（exit $code）。完整日志见上面的输出。" }

# ── 结果 ────────────────────────────────────────────────────────────────────
Write-Step '编译产物'
Get-ChildItem $InstallDir -Filter '*.exe' -ErrorAction SilentlyContinue |
    Sort-Object Name |
    ForEach-Object { "    {0,-24} {1,12:N0} 字节   {2}" -f $_.Name, $_.Length, $_.LastWriteTime.ToString('yyyy-MM-dd HH:mm') }

Write-Host ''
Write-Host "编译成功。" -ForegroundColor Green
Write-Host "产物目录: $InstallDir"
Write-Host "提示：部署时把产物 + configs\ + data\ + lua_scripts\ 一起拷到运行目录。"
