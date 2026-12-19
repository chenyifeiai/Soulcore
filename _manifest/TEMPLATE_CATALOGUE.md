# Soulcore 全套模块与模板总清单（2026-12-19 整理版）

> **安全感归属策略（2026-12-19 更新）**：核心 + 全部一期 10 个模块 **100% 从 `chenyifeiai/` 自家仓库拉取**，并保留 `upstream` 字段追踪上游更新，彻底防上游删库跑路。
> 编译方式：GitHub Actions 云端自动编译 Ubuntu 24.04 版本 → 产物部署至 `soulcore.ccwu.cc:/srv/wow`。

---

## 一、原有 15 个 GitHub 仓库去留处置

| 仓库名 | 性质 | 上游动态（对比 2026-09） | 处置建议 | 原因 |
|---|---|---|---|---|
| `Soulcore` | 自建 | 总装仓库 | **核心保留** | 已升级为机读清单 + GitHub 在线编译模板 |
| `azerothcore-wotlk` | 复刻 | 上游 12-15 大更新 | **保留/同步参考** | 云端编译直接锁定上游 `mod-playerbots/azerothcore-wotlk` 最新 `Playerbot` 分支 |
| `mod-playerbots` | 复刻 | 上游 12-15/12-18 高频更新 | **保留/建议同步** | 原 `soulcore-dev` 分支仅打了旧版坦克带本补丁，现已改用新版独立模块，无需再改核心源码 |
| `mod-playerbots-city-life` | 自建 | 上游 10 月仅改 README | **一期启用（核心）** | 主城生态，与 `pvp-life` 官方预约表协调不抢人 |
| `mod-playerbots-pvp-life` | 自建 | **上游已隐藏/下架** | **一期启用（严禁删）** | 唯一留存副本，野外动态 PvP 与决斗区 |
| `mod-playerbots-wintergrasp` | 自建 | **上游已隐藏/下架** | **一期启用（严禁删）** | 唯一留存副本，冬拥湖自动排队与进场 |
| `mod-solo-collections` | 自建 | 独立拆出的幻化仓 | **一期启用（核心）** | 军团风格幻化与账号收藏服务端 |
| `SoloCollectionsPlatform` | 复刻 | 上游无更新 | **留存备用（不进编译）** | 仅用于提取客户端 `SoloCollections` 轻插件 |
| `mod-ah-bot-plus` | 复刻 | 上游无更新 | **一期启用（升入主力）** | 改良拍卖行机器人，撑起拟真服务器经济 |
| `mod-playerbots-dungeon-lead` | 复刻 | 上游 12-09 重大更新 | **留存参考（编译拉上游）** | 作者已将其改为**独立模块**，一期直接从上游拉取至 `modules/mod-dungeon-lead` |
| `mod-llm-chatter` | 复刻 | 上游 12-01 更新（103★） | **二期启用（推荐主选）** | 异步桥接外接云端大模型，适配 7.6G 服务器 |
| `mod-bot-social` | 复刻 | 上游无更新 | **二期候选** | 长期社交记忆网，不直接耦合 `mod-playerbots` |
| `mod-ollama-chat` | 复刻 | 上游 12-18 更新 | **暂缓/归档参考** | 7.6G 无独显服务器跑不动本地大模型；`soulcore-dev` 分支无独有私改 |
| `mod-playerbots-world-pvp` | 复刻 | 上游 10-24 小修 | **暂不启用（冲突）** | 与 `pvp-life` 抢机器人，仅留作参考 |
| `azerothcore-humanlike-playerbots` | 复刻 | 上游无更新 | **仅作参考（不进编译）** | 500 拟人机器人整套方案参考（偏提示词与行为思路借鉴） |

---

## 二、一期首版启用模板（10 个，共编进首版 Ubuntu 产物）

所有一期模块已写入 `_manifest/modules.json` 且 `enabled: true`，直接由 GitHub Actions 统一静态编译。

| 目录名 | 中文名称 | 上游来源 | 客户端要求 | 数据库导入说明 |
|---|---|---|---|---|
| `mod-playerbots` | 玩家机器人核心 | `mod-playerbots/mod-playerbots` | 无 | 首次启动自动管理 `acore_playerbots` |
| `mod-dungeon-lead` | 坦克带队打 5 人本（拟真版） | `Sugyn/mod-playerbots-dungeon-lead` | 无 | 需导入路线与威胁表 SQL 到 `acore_playerbots` |
| `mod-playerbots-city-life` | 主城与社交枢纽生态 | `chenyifeiai/mod-playerbots-city-life` | 无 | 需导入 `world_city_life.sql` 到 `world` 库 |
| `mod-playerbots-pvp-life` | 野外动态 PvP 与决斗区 | `chenyifeiai/mod-playerbots-pvp-life` | 无 | 需导入 `world_pvp_life.sql` 到 `world` 库 |
| `mod-playerbots-wintergrasp` | 冬拥湖自动排队与进场 | `chenyifeiai/mod-playerbots-wintergrasp` | 无 | 无手工 SQL |
| `mod-ah-bot-plus` | 改良版拍卖行机器人 | `NathanHandley/mod-ah-bot-plus` | 无 | 纯配置驱动（需建普通角色作拍卖行号） |
| `mod-solo-collections` | 军团风格幻化与账号收藏 | `chenyifeiai/mod-solo-collections` | 可选轻插件 | 按 `module-sql` 核对导入 |
| `mod-aoe-loot` | 群体拾取（AoE Loot） | `azerothcore/mod-aoe-loot` | 无 | 无手工 SQL |
| `mod-quest-loot-party` | 组队共享任务物品 | `pangolp/mod-quest-loot-party` | 无 | 无手工 SQL |
| `mod-account-bound` | 账号共享体系 | `AlsoNotMehh/mod-account-bound` | 无 | 按模块说明核对 |

> **配置铁律**：首版上线后，在 `playerbots.conf` 中关闭“定期重置/强行洗牌随机机器人等级”，保证机器人在艾泽拉斯世界里自然做任务、刷怪、下本逐步升级，绝不出现“昨天 20 级今天 80 级”的穿帮现象。

---

## 三、二期 AI 灵魂与社交记忆模板（3 个，已预置进 `modules.json`，默认关闭）

| 模块 | 中文名称 | 上游来源 | 说明 |
|---|---|---|---|
| `mod-llm-chatter` | AI 拟人对话引擎 | `Hokken/mod-llm-chatter` | 强烈推荐；独立异步桥接服务外接云端大模型，不拖慢 7.6G 游戏服，支持公共频道、公会与世界感知 |
| `mod-bot-social` | 机器人长期社交记忆网 | `Wewillsee86/mod-bot-social` | 让机器人记住恩怨、朋友和公会关系并据此行动 |
| `mod-llm-guide` | 游戏内 AI 攻略向导 | `Hokken/mod-llm-guide` | 按需开启，注意调低存在感避免像客服机器人 |

---

## 四、三期高版本玩法模板库（按对朋友的门槛分类）

### A. 零门槛纯服务端（朋友无需装任何东西）
- `mod-warband-camp`（战团营地/账号共享家园，11-23 更新）— 动态位面、50+ 摆件、邮箱、木桩、休息经验
- `mod-abyssal-storage`（账号共享无限材料库，11-24 更新）— 自动入库、专业自动扣材料（与材料银行插件版二选一）
- `mod-mythic-plus`（大秘境钥石挑战）— 满级终局追求
- `mod-flightmaster-whistle`（军团飞行管理员哨子）— 有冷却传送最近鸟点
- `mod-reforging`（大灾变装备重铸）— 经典配装优化
- `mod-item-upgrade`（装备等级升级）— 终局数值节奏扩展
- `mod-individual-progression`（个人进度锁 60→70→80，12-06 更新）— 仅当想按版本开荒时考虑，与“开服即全阶段生态”需权衡

### B. 服务端 + 轻插件（需给朋友发小插件压缩包）
- `wow-mod-forever-journal`（正式服风格地下城手册，11-06 更新）— 实时展示本服 Boss 技能、掉落与爆率
- `mod-guild-expansion`（公会升级 25 级福利 + 随从任务桌，12-08 更新）— 超适合亲友公会一起养
- `mod-reagent-bank-account`（账号共享材料银行插件版）— 与 `mod-abyssal-storage` 二选一

### C. Lua / Eluna 扩展（不在当前 C++ 默认编译链路内，按需另装）
- `Youpeoples/Black-Market-Auction-House`（熊猫人黑市拍卖行）— 极契合真实服务器世界观
- `araxiaonline/Delves`（地心之战灵感·地下堡）

### D. 重度客户端补丁（暂缓，避免劝退朋友）
- `heyitsbench/mod-worgoblin`（狼人与地精可玩种族，12-10 更新）
- `Helias/mod-bg-twinpeaks`、`Helias/mod-bg-battle-for-gilneas`、`Helias/mod-arena-tolviron`、`Helias/mod-arena-tigerspeak`（大灾变新战场与竞技场）
- `berubejd/mod-uac`（全种族全职业）

---

## 五、明确拒绝的“破坏真实感”黑名单

| 模块 | 拒绝原因 |
|---|---|
| `DustinHendrickson/mod-player-bot-level-brackets` | 强制把机器人往各等级段调配，会出现“昨天 20 级今天突然 80 级/掉级”的穿帮现象 |
| `Yuof/mod-rndbot-sync` | 强制让全服随机机器人跟着真人进度跳变等级和装等，破坏真实服务器感 |
| `jrad7/mod-dungeon-clear` | 虽工程成熟度高，但交互方式偏“机器人操控控制台”，与 `mod-dungeon-lead` 的“真人野队老司机坦克”理念冲突且不能共存 |
| `TopHatMan/mod-playerbots-world-pvp` | 与 `mod-playerbots-pvp-life` 无协调机制，会抢机器人 |
| 无冷却炉石 / 自动采集钓鱼 / 免费满技能 NPC 等 | 浓重私服外挂感，破坏 3.3.5a 仿真体验 |

---

## 六、以后怎么加减模块（GitHub 在线编译模板用法）

1. 打开 `_manifest/modules.json`，把想启用的模块 `enabled` 从 `false` 改成 `true`（或新增一条模块记录，填好仓库、分支、锁定 commit 和目录名）。
2. 提交并推送到 GitHub `Soulcore` 仓库。
3. 在 GitHub 页面打开 **Actions → Build Soulcore (Ubuntu 24.04) → Run workflow** 一键云端编译；也可推 `v*` 标签自动发布 Release 安装包。
4. 下载产物 `soulcore-ubuntu2404-runXX.tar.gz`，部署到 `soulcore.ccwu.cc:/srv/wow`，按 `module-sql/` 提示导入所需手工 SQL 后启动即可。
