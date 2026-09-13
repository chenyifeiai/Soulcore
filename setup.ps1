<#
.SYNOPSIS
    SC7.0 一键拉取脚本 —— 按 MANIFEST 锁定版本拉取核心与全部模块。

.DESCRIPTION
    三层分离结构：
      第1层 核心   -> <Root>\core\azerothcore-wotlk
      第2层 模块   -> <Root>\core\azerothcore-wotlk\modules\<模块名>
      第3层 独有   -> <Root>\{patches,configs,sql,lua_scripts,docs}

    已存在的仓库不会被覆盖，只做 fetch + checkout 到锁定 commit（幂等，可反复执行）。

.PARAMETER Root
    SC7.0 工作区根目录，默认 E:\Soulcore

.PARAMETER SkipCheckout
    只 clone/fetch，不切换到锁定 commit（用于想跟上游最新版时）

.EXAMPLE
    .\setup.ps1
    .\setup.ps1 -Root D:\SC7
#>
[CmdletBinding()]
param(
    [string]$Root = 'E:\Soulcore',
    [switch]$SkipCheckout,
    [switch]$IncludeOptional
)

$ErrorActionPreference = 'Stop'
$script:fail = 0

function Write-Step  { param($m) Write-Host "`n==> $m" -ForegroundColor Cyan }
function Write-Ok    { param($m) Write-Host "    [OK] $m" -ForegroundColor Green }
function Write-Warn2 { param($m) Write-Host "    [!]  $m" -ForegroundColor Yellow }
function Write-Err   { param($m) Write-Host "    [X]  $m" -ForegroundColor Red; $script:fail++ }

# ── 组件定义（与 _manifest\MANIFEST.md 保持一致）────────────────────────────
$CORE = @{
    Name   = 'azerothcore-wotlk'
    Url    = 'https://github.com/mod-playerbots/azerothcore-wotlk.git'
    Branch = 'Playerbot'
    Commit = '06234df3d5ab'
    Path   = 'core\azerothcore-wotlk'
}

$MODULES = @(
    @{ Name='mod-playerbots';      Url='https://github.com/chenyifeiai/mod-playerbots.git';       Branch='soulcore-dev'; Commit=''; Repo='mod-playerbots' }
    @{ Name='mod-ollama-chat';     Url='https://github.com/chenyifeiai/mod-ollama-chat.git';      Branch='soulcore-dev'; Commit=''; Repo='mod-ollama-chat' }
    @{ Name='mod-solo-collections';Url='https://github.com/chenyifeiai/mod-solo-collections.git';Branch='main';         Commit=''; Repo='mod-solo-collections' }
    @{ Name='mod-playerbots-city-life';   Url='https://github.com/vrzgames/mod-playerbots-city-life.git';   Branch='main'; Commit='ce6a05df450f'; Repo='mod-playerbots-city-life' }
    @{ Name='mod-playerbots-pvp-life';    Url='https://github.com/vrzgames/mod-playerbots-pvp-life.git';    Branch='main'; Commit='0773d80f0a38'; Repo='mod-playerbots-pvp-life' }
    @{ Name='mod-playerbots-wintergrasp'; Url='https://github.com/vrzgames/mod-playerbots-wintergrasp.git'; Branch='main'; Commit='f313a99fb6ae'; Repo='mod-playerbots-wintergrasp' }
)

# 备选（默认不拉，加 -IncludeOptional 才拉）
$OPTIONAL = @(
    @{ Name='mod-playerbots-world-pvp'; Url='https://github.com/TopHatMan/mod-playerbots-world-pvp.git'; Branch='main'; Commit='12dd96915f9d'; Repo='mod-playerbots-world-pvp'; Note='与 pvp-life 抢机器人，谨慎同时启用' }
)

function Invoke-Git {
    param([string[]]$GitArgs, [string]$WorkDir)
    $prev = Get-Location
    if ($WorkDir) { Set-Location $WorkDir }
    try {
        $out = & git @GitArgs 2>&1
        if ($LASTEXITCODE -ne 0) { throw ($out -join "`n") }
        return $out
    } finally { Set-Location $prev }
}

function Sync-Repo {
    param(
        [string]$Name, [string]$Url, [string]$Branch, [string]$Commit,
        [string]$Dest, [string]$ExtraRepo = '', [switch]$SparseSubDir
    )

    if (Test-Path (Join-Path $Dest '.git')) {
        Write-Host "    已存在，更新中: $Name"
        try {
            Invoke-Git -GitArgs @('fetch','--all','--tags','--prune') -WorkDir $Dest | Out-Null
            if ($SparseSubDir) {
                # 单体仓库：启用 sparse-checkout 只取需要的子目录（路径为仓库内相对路径）
                Invoke-Git -GitArgs @('sparse-checkout','set',$ExtraRepo) -WorkDir $Dest | Out-Null
                Write-Ok "$Name (sparse: $ExtraRepo)"
            } elseif ($Commit) {
                if ($SkipCheckout) { Write-Ok "$Name (已更新，未切 commit)" }
                else {
                    Invoke-Git -GitArgs @('checkout','--quiet',$Commit) -WorkDir $Dest | Out-Null
                    Write-Ok "$Name -> $Commit"
                }
            } else {
                # 无锁定 commit = 我们自己 fork 的分支，直接拉最新
                $cur = (Invoke-Git -GitArgs @('branch','--show-current') -WorkDir $Dest | Select-Object -First 1)
                if ($cur -ne $Branch) {
                    Invoke-Git -GitArgs @('checkout','--quiet',$Branch) -WorkDir $Dest | Out-Null
                }
                try { Invoke-Git -GitArgs @('pull','--ff-only') -WorkDir $Dest | Out-Null; Write-Ok "$Name (已拉取 $Branch 最新)" }
                catch { Write-Warn2 "$Name: 拉取失败（可能有本地未提交改动），保持现状" }
            }
            return
        } catch { Write-Err "更新 $Name 失败: $_"; return }
    }

    # 新建 clone
    Write-Host "    克隆: $Name"
    try {
        if ($SparseSubDir) {
            # 单体仓库稀疏克隆（路径为仓库内相对路径）
            Invoke-Git -GitArgs @('clone','--filter=blob:none','--sparse','--branch',$Branch,$Url,$Dest) | Out-Null
            Invoke-Git -GitArgs @('sparse-checkout','set',$ExtraRepo) -WorkDir $Dest | Out-Null
            Write-Ok "$Name (sparse: $ExtraRepo)"
        } else {
            Invoke-Git -GitArgs @('clone','--branch',$Branch,$Url,$Dest) | Out-Null
            if (-not $SkipCheckout -and $Commit) {
                Invoke-Git -GitArgs @('checkout','--quiet',$Commit) -WorkDir $Dest | Out-Null
                Write-Ok "$Name -> $Commit"
            } else { Write-Ok "$Name" }
        }
    } catch { Write-Err "克隆 $Name 失败: $_" }
}

# ── 开始 ────────────────────────────────────────────────────────────────────
Write-Host "SC7.0 组件拉取" -ForegroundColor White
Write-Host "工作区: $Root"

if (-not (Get-Command git -ErrorAction SilentlyContinue)) {
    Write-Err 'git 未找到。请把 D:\bianyi\_依赖工具\Git\cmd 加入 PATH，或用其完整路径。'
    exit 1
}

# 1) 核心
Write-Step '第 1 层：核心 (mod-playerbots 分叉的 azerothcore-wotlk)'
$coreDest = Join-Path $Root $CORE.Path
Sync-Repo -Name $CORE.Name -Url $CORE.Url -Branch $CORE.Branch -Commit $CORE.Commit -Dest $coreDest

if (-not (Test-Path $coreDest)) {
    Write-Err "核心未就绪，模块拉取中止。"
    exit 1
}

# 加 upstream（官方 AZ，仅用于追踪）
if (Test-Path (Join-Path $coreDest '.git')) {
    Push-Location $coreDest
    $remotes = & git remote 2>&1
    if ($remotes -notcontains 'upstream') {
        & git remote add upstream https://github.com/azerothcore/azerothcore-wotlk.git 2>&1 | Out-Null
        Write-Ok '已添加 upstream 远程（官方 AZ，仅供追踪）'
    } else { Write-Ok 'upstream 远程已存在' }
    Pop-Location
}

# 2) 模块
Write-Step '第 2 层：模块'
$modDir = Join-Path $coreDest 'modules'
if (-not (Test-Path $modDir)) { New-Item -ItemType Directory -Path $modDir -Force | Out-Null }

foreach ($m in $MODULES) {
    $dest = Join-Path $modDir $m.Name
    if ($m.SubDir) {
        # 单体仓库：clone 到临时位置后把子目录搬进来
        $tmp = Join-Path $env:TEMP "sc7-$($m.Name)"
        if (Test-Path $tmp) { Remove-Item $tmp -Recurse -Force }
        Sync-Repo -Name $m.Name -Url $m.Url -Branch $m.Branch -Commit $m.Commit -Dest $tmp -ExtraRepo $m.SubPath -SparseSubDir
        $src = Join-Path $tmp $m.SubPath
        if (Test-Path $src) {
            if (Test-Path $dest) { Remove-Item $dest -Recurse -Force }
            Copy-Item $src $dest -Recurse -Force
            Remove-Item (Join-Path $dest '.git') -Recurse -Force -ErrorAction SilentlyContinue
            Write-Ok "$($m.Name) (取自 $($m.SubPath))"
            # 记录来源，便于日后更新
            "$($m.Url) @ $($m.Branch) :: $($m.SubPath)" | Set-Content (Join-Path $dest '.source') -Encoding UTF8
        } else { Write-Err "$($m.Name) 子目录未找到: $($m.SubPath)" }
        Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue
    } else {
        Sync-Repo -Name $m.Name -Url $m.Url -Branch $m.Branch -Commit $m.Commit -Dest $dest
    }
}

# 3) 备选
if ($IncludeOptional) {
    Write-Step '备选模块'
    foreach ($m in $OPTIONAL) {
        Write-Warn2 "$($m.Name): $($m.Note)"
        Sync-Repo -Name $m.Name -Url $m.Url -Branch $m.Branch -Commit $m.Commit -Dest (Join-Path $modDir $m.Name)
    }
}

# ── 汇总 ────────────────────────────────────────────────────────────────────
Write-Step '拉取结果'
$coreVer = ''
if (Test-Path (Join-Path $coreDest '.git')) {
    Push-Location $coreDest
    $coreVer = (& git rev-parse --short HEAD 2>&1)
    Pop-Location
}
Write-Host "    核心 HEAD: $coreVer"
Get-ChildItem $modDir -Directory -ErrorAction SilentlyContinue | ForEach-Object {
    $sha = ''
    if (Test-Path (Join-Path $_.FullName '.git')) {
        Push-Location $_.FullName; $sha = (& git rev-parse --short HEAD 2>&1); Pop-Location
    } elseif (Test-Path (Join-Path $_.FullName '.source')) { $sha = '(来自单体仓库)' }
    "    {0,-36} {1}" -f $_.Name, $sha
}

Write-Host ''
if ($script:fail -eq 0) {
    Write-Host "全部就绪。下一步：.\build.ps1" -ForegroundColor Green
} else {
    Write-Host "有 $script:fail 项失败，请检查上面的 [X] 行。" -ForegroundColor Red
    exit 1
}
