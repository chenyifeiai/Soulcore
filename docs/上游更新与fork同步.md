# 上游更新与 fork 同步

## 核心概念：fork 是「静态快照」

**fork 之后，上游更新不会自动同步到你的仓库，GitHub 也不会通知你。**

| 问题 | 答案 |
|---|---|
| 上游更新会自动同步吗？ | ❌ 不会。fork 永久停在 fork 那一刻 |
| 会收到邮件/推送通知吗？ | ❌ 不会。GitHub 对 fork 无更新通知 |
| 有提示吗？ | ⚠️ 只有你**主动打开网页**时，顶部显示 "This branch is N commits behind" |
| 怎么同步？ | 手动执行 `git fetch upstream` + `git merge` |

所以本仓库提供了 `check-updates.ps1` 来主动检查。

---

## ⚠️ 最重要的警告：不要用网页的「Sync fork」按钮

GitHub 仓库页那个绿色 **Sync fork** 按钮，对**含有你自己提交的分支**是危险的。

本项目的分支约定：

| 分支 | 内容 | 能否用 Sync fork |
|---|---|---|
| `master` / `main` | 纯上游镜像 | ✅ 可以（但通常没必要） |
| **`soulcore-dev`** | **你的改造**（如 dungeon-lead 补丁） | ❌ **绝对不要用** |
| `soulcore`（核心） | 核心的跟踪分支 | ❌ 不要用 |

**在 `soulcore-dev` 上用 Sync fork，会覆盖或搞乱你的改造。**
正确的同步方式是命令行 `git merge upstream/master`——它会正常产生冲突让你解决，
而不是静默覆盖。

---

## 检查更新

### 方式一：手动跑（最快）

```powershell
cd E:\Soulcore
.\check-updates.ps1              # 查远端（不用本地 clone，快）
.\check-updates.ps1 -Local       # 查本地工作区（能看到未提交/未推送改动）
.\check-updates.ps1 -Local -Fetch   # 先拉上游再比较（最准）
.\check-updates.ps1 -Quiet       # 只显示有更新的
```

输出示例：

```
  核心 azerothcore-wotlk           最新           基准 playerbots/Playerbot
  mod-playerbots                 最新           基准 master  领先 1（含本地改造）
  mod-solo-collections           最新           基准 main
```

- **落后 N 提交** = 上游有新东西，可以考虑合并
- **领先 N（含本地改造）** = 你自己的提交，正常
- **未推送/未提交 ⚠** = 有改动没保存到远程，注意

退出码：`0` = 全部最新，`1` = 有更新（便于脚本/定时任务判断）。

### 方式二：自动（已装计划任务）

已注册 Windows 计划任务 **`SC7-检查上游更新`**，每周一 09:00 自动跑，
结果追加到 `E:\Soulcore\logs\update-check.log`。

```powershell
# 立刻跑一次
Start-ScheduledTask -TaskName 'SC7-检查上游更新'

# 看日志
Get-Content E:\Soulcore\logs\update-check.log -Tail 40

# 改时间 / 换星期
.\install-update-task.ps1 -Time 20:00 -DayOfWeek Friday

# 卸载
.\install-update-task.ps1 -Uninstall

# 看任务状态
Get-ScheduledTaskInfo -TaskName 'SC7-检查上游更新'
```

> 注意：计划任务只在**开机且已登录**时执行。电脑关机期间不会补跑
> （但设了 `-StartWhenAvailable`，开机后会尽快补一次）。

---

## 同步上游更新（手动合并）

发现某个模块落后了，这样合并：

```powershell
cd E:\Soulcore\core\azerothcore-wotlk\modules\mod-playerbots

# 1. 确认在改造分支上！
git branch --show-current      # 应是 soulcore-dev

# 2. 拉上游
git fetch upstream

# 3. 合并（可能产生冲突，需手工解决）
git merge upstream/master

# 4. 解决冲突后
git add -A
git commit

# 5. 推到你的 fork
git push
```

### 合并前建议先备份

```powershell
git branch backup-$(Get-Date -Format yyyyMMdd)   # 建个备份分支，搞砸可回退
```

---

## 各仓库的远程结构

每个组件都有两个远程，`origin` = 你的 fork，`upstream` = 原作者：

| 组件 | origin（你的） | upstream（原作者） |
|---|---|---|
| 核心 azerothcore-wotlk | `chenyifeiai/azerothcore-wotlk` | `mod-playerbots/azerothcore-wotlk`（另存 `playerbots` 远程） |
| mod-playerbots | `chenyifeiai/mod-playerbots` | `mod-playerbots/mod-playerbots` |
| mod-ollama-chat | `chenyifeiai/mod-ollama-chat` | `DustinHendrickson/mod-ollama-chat` |
| mod-solo-collections | `chenyifeiai/mod-solo-collections` | `haha2345/SoloCollectionsPlatform`（单体仓库） |
| mod-playerbots-city-life | `chenyifeiai/mod-playerbots-city-life` | `vrzgames/mod-playerbots-city-life` |
| mod-playerbots-pvp-life | `chenyifeiai/mod-playerbots-pvp-life` | `vrzgames/mod-playerbots-pvp-life` |
| mod-playerbots-wintergrasp | `chenyifeiai/mod-playerbots-wintergrasp` | `vrzgames/mod-playerbots-wintergrasp` |
| mod-playerbots-world-pvp | `chenyifeiai/mod-playerbots-world-pvp` | `TopHatMan/mod-playerbots-world-pvp` |
| mod-playerbots-dungeon-lead | `chenyifeiai/mod-playerbots-dungeon-lead` | `Sugyn/mod-playerbots-dungeon-lead` |

> 核心比较特殊：它的上游是 **`mod-playerbots/azerothcore-wotlk`** 的
> `Playerbot` 分支（**不是**官方 `azerothcore/azerothcore-wotlk`——官方核心
> 不兼容 mod-playerbots）。远程命名为 `playerbots` 以免与 `upstream` 混淆。
> 官方 AZ 保留为 `upstream`，仅供查阅代码用。

查看某组件的远程：

```powershell
cd <模块目录>
git remote -v
```

---

## 幻化模块的特殊情况

`mod-solo-collections` 的上游 `haha2345/SoloCollectionsPlatform` 是个**单体仓库**，
我们的独立仓库是用 `git subtree split` 切出来的，两者提交数**不可直接比较**。

要同步上游改动，需从单体仓库取子目录的变化：

```powershell
cd E:\Soulcore\core\azerothcore-wotlk\modules\mod-solo-collections
git fetch upstream
# upstream/main 里的 mod-solo-collections/ 子目录变化，需手工挑选合并
git log upstream/main --oneline -- mod-solo-collections | Select-Object -First 20
```

检查脚本对它显示「需手工核对」，属正常现象。

---

## 日常维护节奏建议

| 频率 | 做什么 |
|---|---|
| 大改代码前 | `.\check-updates.ps1 -Local` 确认没有未提交改动 |
| 每月 | 看一次计划任务日志 |
| 上游有重要更新时 | 按上文手动 merge，先建备份分支 |
| 编译成功后 | 把成功的 commit 记进 `_manifest\MANIFEST.md` |

> **核心原则**：`_manifest\MANIFEST.md` 是唯一真相。任何能成功编译的组合，
> 都应把当时的 commit 记进去，这样将来才能复现。
