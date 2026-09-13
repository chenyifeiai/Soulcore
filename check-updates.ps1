<#
.SYNOPSIS
    检查所有组件相对上游落后了多少提交。

.DESCRIPTION
    fork 是静态快照，GitHub 不会通知你上游更新。
    本脚本逐个比较「你 fork 的分支」与「上游对应分支」，列出落后情况。

    三种运行模式：
      默认      —— 读取远端（无需本地 clone，速度快）
      -Local    —— 检查本地工作区（需先跑过 setup.ps1），能看到未推送改动
      -Fetch    —— 先 git fetch 各 upstream 再比较（最准，需代理）

.PARAMETER Root
    SC7.0 工作区根目录，默认 E:\Soulcore

.PARAMETER Local
    检查本地工作区状态（而非远端 API）

.PARAMETER Fetch
    先拉取各 upstream 最新，再比较（配合 -Local 使用最准）

.PARAMETER Quiet
    只输出有更新的项（适合放定时任务）

.EXAMPLE
    .\check-updates.ps1
    .\check-updates.ps1 -Local -Fetch
#>
[CmdletBinding()]
param(
    [string]$Root = 'E:\Soulcore',
    [switch]$Local,
    [switch]$Fetch,
    [switch]$Quiet,
    [string]$LogFile = ''
)

$ErrorActionPreference = 'Continue'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

# ── 组件清单（与 _manifest\MANIFEST.md 一致）────────────────────────────────
# Mine = 你 fork 的完整名, Up = 上游, MyBranch = 你的分支, UpBranch = 上游对应分支
$COMPONENTS = @(
    @{ Name='核心 azerothcore-wotlk'; Mine='chenyifeiai/azerothcore-wotlk';        Up='mod-playerbots/azerothcore-wotlk';    MyBranch='soulcore';     UpBranch='Playerbot'; Dir='core\azerothcore-wotlk'; Note='上游是 mod-playerbots 分叉的 Playerbot 分支'; LocalRemote='playerbots' }
    @{ Name='mod-playerbots';        Mine='chenyifeiai/mod-playerbots';           Up='mod-playerbots/mod-playerbots';       MyBranch='soulcore-dev'; UpBranch='master';    Dir='core\azerothcore-wotlk\modules\mod-playerbots' }
    @{ Name='mod-ollama-chat';       Mine='chenyifeiai/mod-ollama-chat';          Up='DustinHendrickson/mod-ollama-chat';   MyBranch='soulcore-dev'; UpBranch='main';      Dir='core\azerothcore-wotlk\modules\mod-ollama-chat' }
    @{ Name='mod-solo-collections';  Mine='chenyifeiai/mod-solo-collections';     Up='haha2345/SoloCollectionsPlatform';    MyBranch='main';         UpBranch='main';      Dir='core\azerothcore-wotlk\modules\mod-solo-collections'; Note='上游是单体仓库，提交数不可直接比较' }
    @{ Name='mod-playerbots-city-life';   Mine='chenyifeiai/mod-playerbots-city-life';   Up='vrzgames/mod-playerbots-city-life';   MyBranch='main'; UpBranch='main'; Dir='core\azerothcore-wotlk\modules\mod-playerbots-city-life' }
    @{ Name='mod-playerbots-pvp-life';    Mine='chenyifeiai/mod-playerbots-pvp-life';    Up='vrzgames/mod-playerbots-pvp-life';    MyBranch='main'; UpBranch='main'; Dir='core\azerothcore-wotlk\modules\mod-playerbots-pvp-life' }
    @{ Name='mod-playerbots-wintergrasp'; Mine='chenyifeiai/mod-playerbots-wintergrasp'; Up='vrzgames/mod-playerbots-wintergrasp'; MyBranch='main'; UpBranch='main'; Dir='core\azerothcore-wotlk\modules\mod-playerbots-wintergrasp' }
    @{ Name='mod-playerbots-world-pvp';   Mine='chenyifeiai/mod-playerbots-world-pvp';   Up='TopHatMan/mod-playerbots-world-pvp';  MyBranch='main'; UpBranch='main'; Dir='core\azerothcore-wotlk\modules\mod-playerbots-world-pvp'; Note='未启用，与 pvp-life 抢机器人' }
    @{ Name='mod-playerbots-dungeon-lead';Mine='chenyifeiai/mod-playerbots-dungeon-lead';Up='Sugyn/mod-playerbots-dungeon-lead';   MyBranch='main'; UpBranch='main'; Dir='patches\mod-playerbots-dungeon-lead'; Note='补丁源仓库（非模块），已应用到 mod-playerbots' }
)

function Get-GitHubToken {
    $cred = "protocol=https`nhost=github.com`n`n" | git credential fill 2>&1
    $t = ($cred | Where-Object { $_ -match '^password=' }) -replace '^password=',''
    return $t
}

function Get-RemoteStatus {
    param($Token, $Mine, $Up, $MyBranch, $UpBranch)

    $headers = @{ 'User-Agent' = 'sc7-check' }
    if ($Token) { $headers['Authorization'] = "Bearer $Token" }

    # GitHub compare API 需要「用户名:仓库名:分支」形式指向 fork
    # 例：mod-playerbots/mod-playerbots/compare/master...chenyifeiai:mod-playerbots:soulcore-dev
    $owner = $Mine.Split('/')[0]
    $repo  = $Mine.Split('/')[1]
    $head  = "${owner}:${repo}:${MyBranch}"

    $url = "https://api.github.com/repos/$Up/compare/${UpBranch}...${head}"
    try {
        $r = Invoke-RestMethod -Uri $url -Headers $headers -TimeoutSec 30
        $msg = ''
        if ($r.commits -and $r.commits.Count -gt 0) { $msg = $r.commits[-1].commit.message.Split("`n")[0] }
        return @{ Behind = $r.behind_by; Ahead = $r.ahead_by; Total = $r.total_commits; Ok = $true; Latest = $msg }
    } catch {
        return @{ Ok = $false; Err = $_.Exception.Message }
    }
}

function Get-LocalStatus {
    param($Dir, $FullDir, $UpBranch, $UpRemote = 'upstream', [switch]$DoFetch)

    if (-not (Test-Path $FullDir)) { return @{ Ok = $false; Err = '未 clone（先跑 setup.ps1）' } }
    if (-not (Test-Path (Join-Path $FullDir '.git'))) { return @{ Ok = $false; Err = '非 git 仓库' } }

    Push-Location $FullDir
    try {
        $remotes = (& git remote 2>&1)
        if ($remotes -notcontains $UpRemote) { return @{ Ok = $false; Err = "无 $UpRemote 远程（可加：git remote add $UpRemote <上游地址>）" } }

        if ($DoFetch) { & git fetch $UpRemote --quiet 2>&1 | Out-Null }

        $cur = (& git branch --show-current 2>&1 | Select-Object -First 1)

        # 优先用配置指定的上游分支，再退回 master/main
        $upRef = $null
        foreach ($b in @($UpBranch, 'master', 'main')) {
            if (-not $b) { continue }
            $cand = "$UpRemote/$b"
            $ok = (& git rev-parse --verify --quiet $cand 2>&1)
            if ($ok) { $upRef = $cand; break }
        }
        if (-not $upRef) { return @{ Ok = $false; Err = "找不到 $UpRemote 分支（试过 $UpBranch/master/main）" } }

        $behind = (& git rev-list --count "HEAD..$upRef" 2>&1 | Select-Object -First 1)
        $ahead  = (& git rev-list --count "$upRef..HEAD" 2>&1 | Select-Object -First 1)

        $dirty = (& git status --porcelain 2>&1 | Measure-Object).Count
        $unpushed = 0
        $upstreamRef = (& git rev-parse --verify --quiet '@{u}' 2>&1)
        if ($upstreamRef) { $unpushed = (& git rev-list --count '@{u}..HEAD' 2>&1 | Select-Object -First 1) }

        return @{ Ok = $true; Branch = $cur; UpRef = $upRef; Behind = [int]$behind; Ahead = [int]$ahead; Dirty = $dirty; Unpushed = [int]$unpushed }
    } finally { Pop-Location }
}

# ── 主流程 ──────────────────────────────────────────────────────────────────
# 屏幕用彩色输出，同时收集纯文本行（供 -LogFile 写日志，
# 避免 Write-Host -NoNewline 在流重定向时被拆成多行）
$plain = New-Object System.Collections.Generic.List[string]
function Emit([string]$line, [string]$color) {
    Write-Host $line -ForegroundColor $color
    $plain.Add($line)
}

Emit '' 'White'
Emit '  SC7.0 上游更新检查' 'White'
Emit "  工作区: $Root" 'DarkGray'
Emit "  时间:   $(Get-Date -Format 'yyyy-MM-dd HH:mm')" 'DarkGray'
Emit ('  ' + ('─' * 74)) 'DarkGray'

$token = $null
if (-not $Local) {
    $token = Get-GitHubToken
    if (-not $token) {
        Write-Host '  [!] 未取到 GitHub 凭据，改用公开 API（可能受速率限制）' -ForegroundColor Yellow
    }
}

$needUpdate = 0
$failed = 0
$rows = @()

foreach ($c in $COMPONENTS) {
    if ($Local) {
        $full = Join-Path $Root $c.Dir
        $upRemote = if ($c.LocalRemote) { $c.LocalRemote } else { 'upstream' }
        $st = Get-LocalStatus -Dir $c.Dir -FullDir $full -UpBranch $c.UpBranch -UpRemote $upRemote -DoFetch:$Fetch
    } else {
        $st = Get-RemoteStatus -Token $token -Mine $c.Mine -Up $c.Up -MyBranch $c.MyBranch -UpBranch $c.UpBranch
    }

    if (-not $st.Ok) {
        $failed++
        $rows += [PSCustomObject]@{ 组件=$c.Name; 状态='查询失败'; 详情=$st.Err; 落后='-'; 领先='-' }
        continue
    }

    # 上游是单体仓库时，提交数与我们的独立仓库不可直接比较
    if ($c.Name -eq 'mod-solo-collections' -and -not $Local) {
        $rows += [PSCustomObject]@{ 组件=$c.Name; 状态='需手工核对'; 详情='上游为单体仓库，请到网页比较 mod-solo-collections/ 子目录'; 落后=-1; 领先=-1 }
        continue
    }

    if ($Local) {
        $behindTxt = if ($st.Behind -gt 0) { "$($st.Behind) 提交" } else { '最新' }
        $extra = @()
        if ($st.UpRef) { $extra += "基准 $($st.UpRef -replace '^upstream/','')" }
        if ($st.Ahead -gt 0)    { $extra += "领先 $($st.Ahead)（含本地改造）" }
        if ($st.Unpushed -gt 0) { $extra += "未推送 $($st.Unpushed) ⚠" }
        if ($st.Dirty -gt 0)    { $extra += "未提交改动 $($st.Dirty) ⚠" }
        if ($st.Behind -gt 0) { $needUpdate++ }
        $rows += [PSCustomObject]@{ 组件=$c.Name; 状态=$behindTxt; 详情=($extra -join '  '); 落后=$st.Behind; 领先=$st.Ahead }
    } else {
        if ($st.Behind -gt 0) { $needUpdate++ }
        $st2 = if ($st.Behind -gt 0) { "$($st.Behind) 提交" } else { '最新' }
        $det = @()
        if ($st.Ahead -gt 0) { $det += "领先 $($st.Ahead)" }
        if ($c.Note) { $det += $c.Note }
        $rows += [PSCustomObject]@{ 组件=$c.Name; 状态=$st2; 详情=($det -join '  '); 落后=$st.Behind; 领先=$st.Ahead }
    }
}

# 输出（Emit 已在上方定义）
foreach ($r in $rows) {
    if ($Quiet -and $r.落后 -le 0) { continue }
    $color = if ($r.状态 -eq '查询失败') { 'Red' }
             elseif ($r.状态 -eq '需手工核对') { 'DarkYellow' }
             elseif ($r.落后 -gt 0) { 'Yellow' }
             else { 'Green' }
    $line = "  {0,-30} {1,-12} {2}" -f $r.组件, $r.状态, $r.详情
    Emit $line.TrimEnd() $color
}

Emit ('  ' + ('─' * 74)) 'DarkGray'
if ($needUpdate -gt 0) {
    Emit "  $needUpdate 个组件有上游更新。" 'Yellow'
    Emit '' 'White'
    Emit '  同步方法（务必在改造分支上操作，不要用网页 Sync fork）：' 'White'
    Emit '    cd <模块目录>' 'DarkGray'
    Emit '    git fetch upstream' 'DarkGray'
    Emit '    git merge upstream/<上游分支>   # 解决冲突后 commit' 'DarkGray'
    Emit '    git push' 'DarkGray'
} elseif ($failed -eq 0) {
    Emit '  全部为最新。' 'Green'
} else {
    Emit '  未能完成检查（见上）。' 'Yellow'
}
if ($failed -gt 0) { Emit "  $failed 个组件查询失败。" 'Red' }
Emit '' 'White'

# 若指定 -LogFile，写入纯文本报告（计划任务用）
if ($LogFile) {
    $stamp = Get-Date -Format 'yyyy-MM-dd HH:mm:ss'
    Add-Content -Path $LogFile -Value ("`n===== $stamp =====") -Encoding UTF8
    Add-Content -Path $LogFile -Value $plain -Encoding UTF8
}

# 退出码：有更新返回 1，便于定时任务判断
exit $(if ($needUpdate -gt 0) { 1 } else { 0 })
