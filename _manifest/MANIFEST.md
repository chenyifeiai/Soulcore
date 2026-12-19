# SC7.0 组件清单（MANIFEST）

> **这是防丢与可复现的核心文档。**
> 机读唯一事实来源已迁移至 `_manifest/modules.json`，完整候选与去留总表见 `_manifest/TEMPLATE_CATALOGUE.md`。
>
> 最新快照时间：**2026-12-19**（目标环境：Ubuntu 24.04，GitHub Actions 在线编译 → `soulcore.ccwu.cc:/srv/wow`）

## 一、核心（第 1 层，不改造）

⚠️ `mod-playerbots` 必须使用**分叉核心**，官方标准 AzerothCore 不可直接替代：

| 组件 | 仓库（自家拉取） | 分支 | 锁定 commit | 更新日期 |
|---|---|---|---|---|
| **核心（实际使用）** | `chenyifeiai/azerothcore-wotlk`（同步自 `mod-playerbots/azerothcore-wotlk`） | `Playerbot` | `020e207d73eb` | 2026-12-15 |
| 官方 AZ（仅追踪上游） | `azerothcore/azerothcore-wotlk` | `master` | 不锁定 | — |

## 二、一期首版启用模块（第 2 层，共 10 个，全部来自 `chenyifeiai/` 自家仓）

全部由 `_manifest/modules.json` 驱动，在 GitHub Actions 中以 `-DMODULES=static -DSCRIPTS=static` 统一静态编译，彻底防上游删库跑路：

| 目录名 (`modules/`) | 自家仓库 | 分支 | 锁定 commit | 备注 |
|---|---|---|---|---|
| `mod-playerbots` | `chenyifeiai/mod-playerbots` | `master` | `43b4ac648533` | 机器人核心，已同步上游最新，不再打侵入式补丁 |
| `mod-dungeon-lead` | `chenyifeiai/mod-playerbots-dungeon-lead` | `main` | `eec7a873341f` | 12 月新版独立模块；旧版已备份至 `backup-20260913` |
| `mod-playerbots-city-life` | `chenyifeiai/mod-playerbots-city-life` | `main` | `ce6a05df450f` | 主城生态，与 `pvp-life` 官方协调 |
| `mod-playerbots-pvp-life` | `chenyifeiai/mod-playerbots-pvp-life` | `main` | `0773d80f0a38` | ⚠️ 上游已隐藏/下架，严禁删本仓 |
| `mod-playerbots-wintergrasp` | `chenyifeiai/mod-playerbots-wintergrasp` | `main` | `e395eb469cca` | ⚠️ 上游已隐藏/下架，严禁删本仓（已适配 12 月新核心接口） |
| `mod-ah-bot-plus` | `chenyifeiai/mod-ah-bot-plus` | `master` | `f685832994c8` | 改良拍卖行机器人 |
| `mod-solo-collections` | `chenyifeiai/mod-solo-collections` | `main` | `0d666dcd0b32` | 军团风格幻化与账号收藏服务端（已移除两处非标准坐骑钩子以兼容新核心） |
| `mod-aoe-loot` | `chenyifeiai/mod-aoe-loot` | `master` | `957f9a1a6861` | 群体拾取（已复刻收归名下） |
| `mod-quest-loot-party` | `chenyifeiai/mod-quest-loot-party` | `master` | `c3955915c76d` | 组队共享任务物品（已复刻收归名下；需验证 PR #16509 钩子） |
| `mod-account-bound` | `chenyifeiai/mod-account-bound` | `main` | `a5a89a179730` | 账号共享体系（已复刻收归名下；静默同步并排除 `RND` 机器人） |

## 三、二期 / 三期与黑名单

完整清单（二期 AI 对话与社交记忆、三期高版本候选模块、以及为保证真实感明确拒绝的模块黑名单）统一维护在 [`_manifest/TEMPLATE_CATALOGUE.md`](./TEMPLATE_CATALOGUE.md)。

## 四、关键真实性与兼容约定

1. **宁缺毋滥，一切真实**：禁用 `mod-player-bot-level-brackets`、`mod-rndbot-sync` 等强行调等级/装等的模块；在 `playerbots.conf` 关闭定期重置随机机器人等级，让机器人自然升级。
2. **带本路线坚持 `mod-dungeon-lead`**：不与 `mod-dungeon-clear` 混用；遇到早期测试阶段未覆盖的复杂机关副本，按需补路线或真人带点机关。
3. **冲突隔离**：禁用 `TopHatMan/mod-playerbots-world-pvp`，避免与 `mod-playerbots-pvp-life` 抢机器人。
4. **AI 聊天方向**：目标服务器为 8 核 / 7.6G 内存无独显，二期推荐使用 `mod-llm-chatter`（异步桥接外接云端大模型），并关闭原生闲聊。
5. **编译方式**：统一在 GitHub Actions (`ubuntu-24.04`) 在线编译，**不在目标服务器上直接重编译**；历史 Windows 本地脚本（`setup.ps1` / `build.ps1`）仅留作归档参考。
