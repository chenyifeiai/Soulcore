# patches/ —— 我们自己的补丁

存放 SC7.0 相对于上游的所有自定义改动（补丁形式）。

## 当前

| 补丁 | 来源 | 作用 | 基线 |
|---|---|---|---|
| `mod-playerbots-dungeon-lead.patch` | Sugyn/mod-playerbots-dungeon-lead | 坦克带队打5人本 | mod-playerbots `b949b50b` |

## 使用

补丁**应用在 fork 后的模块上**，不要直接改上游 clone。
完整流程见 `docs/改造工作流.md`。

下载 dungeon-lead 补丁：

```powershell
Invoke-WebRequest `
  -Uri 'https://raw.githubusercontent.com/Sugyn/mod-playerbots-dungeon-lead/main/mod-playerbots-dungeon-lead.patch' `
  -OutFile 'E:\Soulcore\patches\mod-playerbots-dungeon-lead.patch'
```
