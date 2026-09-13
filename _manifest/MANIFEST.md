# SC7.0 组件清单（MANIFEST）

> **这是防丢的核心文件。** 任何时候想精确复现 SC7.0，照此表拉取即可。
> 上游在持续更新，所以**必须锁定 commit**，而不是跟着 `master` 漂移。
>
> 快照时间：2026-09-13

## 一、核心（第 1 层，不改造）

⚠️ **重要**：`mod-playerbots` 官方明确要求使用**分叉核心**，官方 AZ 核心**不能直接用**：

> All `mod-playerbots` installations require a custom fork of AzerothCore:
> `mod-playerbots/azerothcore-wotlk` (Playerbot branch).
> The standard AzerothCore repository will **not** work.

| 组件 | 仓库 | 分支 | 锁定 commit |
|---|---|---|---|
| **核心（实际使用）** | `mod-playerbots/azerothcore-wotlk` | `Playerbot` | `06234df3d5ab` |
| 官方 AZ（仅作 upstream 追踪） | `azerothcore/azerothcore-wotlk` | `master` | 不锁定，仅 `git fetch upstream` 查看 |

```powershell
git clone https://github.com/mod-playerbots/azerothcore-wotlk.git --branch=Playerbot
cd azerothcore-wotlk
git remote add upstream https://github.com/azerothcore/azerothcore-wotlk.git
```

## 二、模块（第 2 层）

### 必须（核心功能）

| 模块 | 仓库 | 分支 | 锁定 | 说明 |
|---|---|---|---|---|
| `mod-playerbots` | **`chenyifeiai/mod-playerbots`**（fork） | `soulcore-dev` | 跟随 fork | ✅ 已应用 dungeon-lead 补丁 |
| `mod-ollama-chat` | **`chenyifeiai/mod-ollama-chat`**（fork） | `soulcore-dev` | 跟随 fork | ✅ 待改造 AI 聊天 |

> 上游分别为 `mod-playerbots/mod-playerbots`（master）与
> `DustinHendrickson/mod-ollama-chat`（main），已配置为各 fork 的 `upstream` 远程。
> `mod-playerbots` 另有 `test-staging` 分支（新功能先行测试，可能不稳定）。
>
> **注意**：这两个模块的 `Commit` 在 `setup.ps1` 中留空，表示"跟随我们自己的
> fork 分支"。因为我们已在上面做了改造，锁死上游 commit 会覆盖掉改造。

### 收藏/幻化

| 模块 | 仓库 | 分支 | 说明 |
|---|---|---|---|
| `mod-solo-collections` | **`chenyifeiai/mod-solo-collections`**（fork） | `main` | ✅ 已切出独立历史（516 提交） |

⚠️ **幻化模块的结构变更（重要）**：
- 原服务端模块 `haha2345/mod-solo-collections` **已归档**（archived=True），
  后续开发并入单体仓库 **`haha2345/SoloCollectionsPlatform`** 的 `mod-solo-collections/` 子目录。
- 但单体仓库的子目录**没有独立 git 历史**，直接拷贝会导致改造无法追踪。
- **已处理**：用 `git subtree split -P mod-solo-collections` 从单体仓库切出独立历史
  （516 提交），推送到 **`chenyifeiai/mod-solo-collections`**。
  本地模块目录现在就是从这个 fork clone 的，改造可正常 commit/push。
- `upstream` 已指向单体仓库，日后同步上游：
  ```powershell
  cd core\azerothcore-wotlk\modules\mod-solo-collections
  git fetch upstream
  # 按需手工合并 upstream/main 中 mod-solo-collections/ 的变化
  ```

| 组件 | 来源 | 用途 |
|---|---|---|
| 服务端模块 | `chenyifeiai/mod-solo-collections` | 编进 worldserver |
| 客户端 AddOn | `haha2345/SoloCollections` 或 `SoloCollectionsPlatform/SoloCollections/` | 放进客户端 `Interface/AddOns/` |

> **许可证注意**：C++ 部分为 **AGPL-3.0**，AddOn 为 GPL-3.0-or-later。
> 若 SC7.0 要对外发布，需履行开源义务。
> 该模块 fork 自 `azerothcore/mod-transmog`（base commit `33ac64b2c305`）。

### 机器人生活/PVP（vrzgames 系列，已选定）

| 模块 | 仓库 | 分支 | 锁定 commit |
|---|---|---|---|
| `mod-playerbots-city-life` | `vrzgames/mod-playerbots-city-life` | `main` | `ce6a05df450f` |
| `mod-playerbots-pvp-life` | `vrzgames/mod-playerbots-pvp-life` | `main` | `0773d80f0a38` |
| `mod-playerbots-wintergrasp` | `vrzgames/mod-playerbots-wintergrasp` | `main` | `f313a99fb6ae` |

✅ `city-life` 与 `pvp-life` **有官方协调机制**：共享内存级机器人预约注册表
（shared bot reservation registry），保证两个模块**不会选中同一个机器人**。

### 待定 / 未启用

| 模块 | 仓库 | 状态 |
|---|---|---|
| `mod-playerbots-world-pvp` | `TopHatMan/mod-playerbots-world-pvp` | ⏸️ **暂不启用**，见下方冲突说明 |
| `mod-playerbots-dungeon-lead` | `Sugyn/mod-playerbots-dungeon-lead` | ⚠️ **是补丁不是模块**，见下 |

## 三、⚠️ 重要冲突与差异说明

### 1. world-pvp 与 pvp-life 会抢机器人

- `pvp-life` 与 `city-life` 之间有官方协调（共享预约表）。
- `TopHatMan/mod-playerbots-world-pvp` 是**第三方独立实现**（README 里引用的还是旧地址
  `liyunfan1223/mod-playerbots`），**与 pvp-life 没有协调声明**。
- **结论：两者同时启用会争抢机器人。先只用 vrzgames 系列，world-pvp 留作备选。**

### 2. dungeon-lead 是补丁，不是模块

- 仓库里是 `mod-playerbots-dungeon-lead.patch`（187 KB），作者原话：
  > This isn't a standalone module you clone into `modules/` - it's a patch on top of an existing…
- 补丁针对 `mod-playerbots master @ b949b50b`，**会改 mod-playerbots 源码**（8 新文件 + 12 修改）。
- **处理方式**：把它 apply 到我们自己 fork 的 `mod-playerbots` 上（见第 5 节）。
- 它还需要 `acore_playerbots` 库（补丁会新建一张表），并依赖 `playerbots_dungeon_route.sql`。

### 3. ollama-chat 必须关掉 playerbots 原生闲聊

否则 AI 聊天会被原生随机闲聊淹没。在 `playerbots.conf` 里设置：

```ini
AiPlayerbot.EnableBroadcasts = 0
AiPlayerbot.RandomBotTalk = 0
AiPlayerbot.RandomBotEmote = 0
AiPlayerbot.RandomBotSuggestDungeons = 0
AiPlayerbot.EnableGreet = 0
AiPlayerbot.GuildFeedback = 0
```

## 四、仓库组织策略（三层分离）

```
第 1 层  核心        → 直接 clone mod-playerbots 分叉，不改造、不进我们仓库
第 2 层  模块        → 需改造的 fork 到 chenyifeiai/ 下；不需改造的直接引用上游
第 3 层  Soulcore    → 只放我们的独有内容：清单、补丁、配置、SQL、LUA、文档
```

**为什么核心不进我们仓库？** 三个硬理由：
1. 核心 `.gitignore` 已排除 `/modules/*` —— 模块天生不归核心管。
2. 体积：核心 1600+ 源文件 + deps，塞进自己仓库会让每次改造产生巨量 diff。
3. 升级：核心必须能持续 `git pull` 跟 mod-playerbots 的修复，混在一起将永远合不上。

## 五、需要 fork 的模块

按你的选择，以下模块 fork 到 `chenyifeiai/` 下改造：

| fork 后的仓库 | 上游 | 改造内容 |
|---|---|---|
| `chenyifeiai/mod-playerbots` | `mod-playerbots/mod-playerbots` | 打 dungeon-lead 补丁 + 后续独有改造 |
| `chenyifeiai/mod-ollama-chat` | `DustinHendrickson/mod-ollama-chat` | AI 聊天改造 |
| `chenyifeiai/mod-solo-collections` | `haha2345/SoloCollectionsPlatform` 的 `mod-solo-collections/` | 幻化改造 |

> 其他模块「都有可能改造」，建议**保持随时可 fork 的状态**：
> 不要修改 `modules/` 下直接 clone 的上游模块，要改造时先 fork 再改。

### fork 后如何与上游同步

```powershell
cd <fork 的仓库>
git remote add upstream <上游仓库地址>
git fetch upstream
git merge upstream/<分支>     # 或 git rebase
```

## 六、编译要求

- 所有模块必须 **`-DMODULES=static`**（wintergrasp 明确要求，且战术控制器要用
  playerbots 的公开 AI 类）。
- 编译配置见 `docs/编译环境说明.md`。

## 七、⚠️ 提交身份提醒

当前 git 全局身份与仓库所有者**不一致**：

| 项 | 值 |
|---|---|
| git `user.name` | `chenkaiexport-rgb` |
| git `user.email` | `chengkaiexport@gmail.com` |
| Soulcore 仓库所有者 | `chenyifeiai` |

**建议先统一**，否则提交记录会显示成另一个身份：

```powershell
git config --global user.name "chenyifeiai"
git config --global user.email "<你的GitHub邮箱>"
```
