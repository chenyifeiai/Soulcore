# SC7.0 总装仓库（Soulcore）

魔兽世界 3.3.5a 单机服务端 —— 基于 **AzerothCore (Playerbot 分叉) + mod-playerbots**，
整合幻化收藏、AI 聊天、机器人城市生活/PVP 等模块，并包含我们自己的改造。

> 本仓库**只放我们独有的内容**（清单、补丁、配置、SQL、LUA、文档）。
> 核心与模块源码**不在本仓库内**，而是按 `_manifest/MANIFEST.md` 锁定版本拉取。

## 快速开始

```powershell
cd E:\Soulcore

# 1. 拉取核心与全部模块（按清单锁定版本，幂等可重复执行）
.\setup.ps1

# 2. 编译（自动载入 MSVC 环境）
.\build.ps1

# 3. 检查上游是否有更新
.\check-updates.ps1
```

> 首次拉取核心较慢（含全部历史）。只想快速开始可加 `-SkipCheckout`，
> 但**这会丢失版本锁定**，不建议用于正式构建。

## ⚠️ 位置说明：工作区分两个盘

| 内容 | 位置 |
|---|---|
| **源码 + 编译**（本仓库） | **`E:\Soulcore`** |
| 编译依赖工具 | `D:\bianyi\_依赖工具` |
| 编译产物 | `E:\Soulcore\build\bin\RelWithDebInfo\worldserver.exe` |

**编译不在 `D:\bianyi` 里**——E 盘空间充裕（373 GB vs D 盘 66.8 GB），
且 VS Build Tools 装在 `E:\Microsoft`，与构建产物同盘。
依赖工具留在 D 盘（`build.ps1` 以绝对路径引用）。
详见 `docs/编译环境说明.md`。

## 目录结构

```
E:\Soulcore\
├── setup.ps1              一键拉取核心 + 全部模块（按锁定 commit）
├── build.ps1              一键 configure + 编译
├── check-updates.ps1      检查各组件相对上游落后情况
├── install-update-task.ps1 注册每周自动检查的计划任务
├── _manifest/
│   └── MANIFEST.md        ⭐ 组件清单与 commit 锁定表（防丢核心）
├── patches/               我们自己的补丁（含 dungeon-lead）
├── configs/               服务端配置（worldserver.conf / playerbots.conf ...）
├── sql/                   数据库改动
├── lua_scripts/           LUA 脚本
├── logs/                  更新检查日志（不进 git）
└── docs/                  编译环境、改造工作流、上游同步、排错记录
```

拉取后会生成：

```
Soulcore/
├── core/
│   └── azerothcore-wotlk/         核心（mod-playerbots 分叉，Playerbot 分支）
│       └── modules/               全部模块放在这里（核心 .gitignore 排除 /modules/*）
└── build/                         编译目录与产物
```

## 为什么这样组织（三层分离）

```
第 1 层  核心    直接 clone 上游分叉，不改造、不进本仓库
第 2 层  模块    需改造的 fork 到我们自己账号，不需改造的直接引用上游
第 3 层  Soulcore 只放我们的独有内容
```

**为什么核心不放进本仓库？**

1. 核心 `.gitignore` 已排除 `/modules/*` —— 模块天生不归核心管。
2. 体积：核心 1600+ 源文件 + deps，塞进来会让每次改造产生巨量 diff。
3. 升级：核心必须能持续跟上 mod-playerbots 的修复，混在一起将永远合不上。

**为什么必须锁 commit？**
上游（尤其 playerbots 生态）更新频繁。不锁定的话，今天能编过的版本
明天可能就编不过。`MANIFEST.md` 保证任何时候都能精确复现。

## ⚠️ 关键前提

**核心不能用官方 AzerothCore。** `mod-playerbots` 官方要求：

> All `mod-playerbots` installations require a custom fork of AzerothCore:
> `mod-playerbots/azerothcore-wotlk` (Playerbot branch).
> The standard AzerothCore repository will **not** work.

所以 `setup.ps1` 拉的是分叉核心，官方 AZ 只作为 `upstream` 远程用于追踪上游变化。

## 本机编译环境

| 组件 | 路径 |
|---|---|
| MSVC | `E:\Microsoft\VC\Tools\MSVC\14.44.35207` |
| vcvars64 | `E:\Microsoft\VC\Auxiliary\Build\vcvars64.bat` |
| CMake 4.0.3 | `D:\bianyi\_依赖工具\CMake\bin\cmake.exe` |
| Boost 1.88 | `D:\bianyi\_依赖工具\boost_1_88_0` |
| MySQL 8.4 | `D:\bianyi\_依赖工具\MySQL\MySQL Server 8.4` |
| OpenSSL | `D:\bianyi\_依赖工具\OpenSSL-Win64` |

详见 `docs/编译环境说明.md`。若换了机器，改 `build.ps1` 顶部的路径配置即可。

## 模块与上游同步

需改造的模块已 fork 到 `chenyifeiai/` 下，同步上游：

```powershell
cd core\azerothcore-wotlk\modules\<模块名>
git remote add upstream <上游地址>
git fetch upstream
git merge upstream/<分支>
```

改造**不要**直接改上游 clone 下来的模块目录，先 fork 再改（见 MANIFEST 第 5 节）。

## 已知冲突

- `mod-playerbots-world-pvp`（第三方）与 `vrzgames` 的 `pvp-life` **会抢机器人**，
  因为前者与后者没有协调机制。当前只启用 vrzgames 系列。
- `mod-ollama-chat` 需在 `playerbots.conf` 关闭原生闲聊，否则 AI 聊天被淹没。

详见 `_manifest/MANIFEST.md` 第三节。
