# Soulcore 总装仓库（SC7.0 拟真亲友服）

魔兽世界 **3.3.5a** 亲友单机联机服务端 —— 基于 **AzerothCore (Playerbot 分叉) + mod-playerbots**，
坚持 **“分不出真人和机器人”的真实服务器氛围**，并循序渐进融入**不破坏沉浸感的高版本玩法与便利体验**。

> 本仓库**只放独有内容**（机读清单、编译工作流、补丁、配置、SQL、文档），核心与模块源码在 **GitHub Actions 云端编译时**按 `_manifest/modules.json` 锁定版本自动拉取。

## 当前构建与部署路线（2026-12-19 更新）

```
_manifest/modules.json（唯一事实来源，开关控制模块增减）
        ↓
GitHub Actions（ubuntu-24.04，带 ccache 缓存，静态编译）
        ↓
产物压缩包 soulcore-ubuntu2404-runXX.tar.gz（含 bin / etc / module-sql / BUILD_MANIFEST.txt）
        ↓
部署到目标服务器 soulcore.ccwu.cc:/srv/wow（Ubuntu 24.04，8C / 7.6G RAM）
```

> 仓库内原有的 `setup.ps1` / `build.ps1` 等 Windows 本地编译脚本仅保留作历史参考，日常构建已切换为 GitHub 在线编译。

## 核心文档导航

| 文档 | 说明 |
|---|---|
| [`_manifest/modules.json`](./_manifest/modules.json) | 机读组件清单与模块开关（GitHub 编译直接读取） |
| [`_manifest/MANIFEST.md`](./_manifest/MANIFEST.md) | 人工阅读版核心与一期模块锁定表、真实性铁律 |
| [`_manifest/TEMPLATE_CATALOGUE.md`](./_manifest/TEMPLATE_CATALOGUE.md) | **全套模板总清单**：15 个原有仓库去留 + 一二三期全部模块模板 + 真实感黑名单 |
| [`.github/workflows/build-ubuntu.yml`](./.github/workflows/build-ubuntu.yml) | GitHub Actions 在线编译工作流模板 |
| [`docs/`](./docs/) | 历史环境说明、工作流与排错记录 |

## 以后怎么增减模块

1. 修改 `_manifest/modules.json` 中对应模块的 `enabled`（`true`/`false`）或新增模块条目。
2. 推送到 GitHub 后，在 **Actions → Build Soulcore (Ubuntu 24.04) → Run workflow** 手动触发编译（推送 `v*` 标签则自动发 Release）。
3. 下载产物包部署到 `/srv/wow`，按包内 `module-sql/` 提示核对并导入所需手工 SQL。

## 关键前提

- **安全感优先**：核心与全部一期 10 个模块已全部同步/复刻至 `chenyifeiai/` 名下，云端编译统统从自家仓库拉取，彻底防上游删库。
- **必须使用分叉核心**：`chenyifeiai/azerothcore-wotlk`（同步自 `mod-playerbots/azerothcore-wotlk` 的 `Playerbot` 分支），不能用官方标准 AzerothCore。
- **必须静态编译模块**：`-DMODULES=static -DSCRIPTS=static`（`wintergrasp` 等模块明确要求）。
- **唯一留存提醒**：`vrzgames` 上游已隐藏/下架 `pvp-life` 和 `wintergrasp`，`chenyifeiai/` 名下同名仓库为唯一留存副本，**严禁删除**。
