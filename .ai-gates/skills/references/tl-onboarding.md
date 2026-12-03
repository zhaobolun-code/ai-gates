# TL 项目接入完整步骤

> 精简版入口见 [USER-GUIDE.md](../../USER-GUIDE.md) 的「安装和初始化是两步」和「第一次填项目说明」。本文件是**完整命令 + 细则**，供 TL 首次接入项目或排查冷启动问题时查阅。
>
> 顺序：包在 `.ai-gates/` → 建传送门 → 「检查健康」只跑 `install-ai-gates.ps1 -CheckUpdate` 和不加 `-Apply` 的 `pm-init.ps1` → 你说「初始化」才问模型。手动解压本身不建传送门。下面的 `-Apply` 属于初始化，不属于检查健康。
>
> Windows 传送门：`powershell -ExecutionPolicy Bypass -File .ai-gates/link-platform.ps1`。中央库钩子命令仍是 `powershell`。
>
> macOS / Linux：先安装 PowerShell 7。有 pwsh 时运行 `pwsh -NoProfile -File .ai-gates/link-platform.ps1`。还没有 pwsh 时运行 `bash .ai-gates/link-platform.sh`。项目侧命令改由 `hooks/invoke-pwsh.sh` 启动，不改中央库。pwsh 不在，或命令仍是 `powershell`，检查健康都是 `not-wired`。`unix_pwsh` 只说明解释器找得到，不说明 Cursor / Claude / Codex 已经执行过钩子。Linux 的 Unity `Editor.log` 没有既定默认路径。Mac 默认是 `~/Library/Logs/Unity/Editor.log`，显式 `-EditorLogPath` 和 `AI_GATES_UNITY_EDITOR_LOG` 优先。Cursor 市场插件的 `plugin-hooks.json` 仍是 `powershell`，Mac 实机没有跑过这条插件命令。

## TL 必做（首次改代码前）

**推荐**：在 Agent 说 `初始化`（半自动；见 [pm-init.md](./pm-init.md)）。前面不必加「项目经理」。

或手动：

下面的 `.ps1` 示例在 Windows 用 `powershell`，macOS / Linux 安装 PowerShell 7 后用 `pwsh`，其余参数相同。解释器尚未安装时，`link-platform.sh` 只能先准备传送门，机器钩子仍未接通。

1. 初始化项目配置：

```powershell
powershell -ExecutionPolicy Bypass -File .cursor/scripts/pm-init.ps1 -Apply
# 等价于 init-project-context.ps1 + 创建默认 .ai-gates/Doc/
```

2. 编辑 **`.cursor/project-context.md`** — 技术栈、§运行回归索引（至少 1～2 条 Unity 场景）。`初始化` 会先问高档位和低档位各用哪个模型，答完再写入 §模型路由；手动接时自己填这一节。填完回归表后运行 sync 脚本保持一致。
3. （可选）复制并编辑 **`.ai-gates/regression-index.yaml`**，与 project-context 回归表保持一致：

```powershell
powershell -ExecutionPolicy Bypass -File .cursor/scripts/sync-regression-index.ps1
```

**双写纪律**：改 project-context 回归索引时，须同步 YAML（或运行 sync 脚本），避免脚本/pre-commit 读到旧数据。见 [anti-patterns.md](./anti-patterns.md)。

## 推荐：安装 CodeGraph

降低 Agent 漂移、辅助代码审核影响面探测。**Standard 强烈推荐；Full 的业务 C# 没有代码图也没有 CodeGraph 时，代码审不收口。Skill/Doc 无图谱只记软风险。**

在 `初始化` 流程中征得同意后可用：

```powershell
powershell -ExecutionPolicy Bypass -File .cursor/scripts/pm-init.ps1 -Apply -InstallCodeGraph
```

或手动：

```bash
codegraph install --platform cursor
codegraph init
```

- 探测与降级规则 → [codegraph-probe.md](./codegraph-probe.md)
- 可选审查增强 CRG（非必须）→ 同文件 §可选升级
- Agent 步骤权威 → [pm-init.md](./pm-init.md)

## 冷启动（无 project-context）

| 场景 | Agent 行为 |
| --- | --- |
| 只读咨询 | 不阻塞 |
| 改代码 | 每一刀开工 **Express**。热度只建议，不回不改标签。白话提示用户联系 TL 完成上述步骤 |
| Express 小改 | 调整数值、修改现象、修改注释都算。API、存档、跨模块不改车道标签 |

用户无需记内部术语；跟 Agent **你下一步** 即可。初始化完成后车道判定会更准。
