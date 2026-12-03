# PM 初始化（引导式接入）

> 口令：**`初始化` = `init`**，**`检查健康` = `doctor`**，**`升级` = `upgrade`**。前面不必加「项目经理」或「PM」。  
> 裸写 `init` 且本轮意图为流水线接入时即本流程（勿与 `codegraph init` 混淆）。同义：`流水线初始化`。  
> 由主窗执行；不是新岗位。细则权威：本文件；TL 完整命令仍见 [tl-onboarding.md](./tl-onboarding.md)。

## 目标

一次对话内完成「能跑流水线」的最小接入：

1. 生成/确认 `.cursor/project-context.md` + `regression-index.yaml`
2. 确认并创建**执行文档根目录**（默认 `.ai-gates/Doc/`，可覆盖）
3. 探测并引导安装 **CodeGraph**（征得同意后再装）
4. 列出仍须人工填写的项目专属项（技术栈、回归索引等）

**不做**：替用户编造回归场景、擅自覆盖已有 project-context 内容、未经确认执行高侵入安装。

## Agent 步骤（强制顺序）

1. **Read** 本文件 + 探测仓库状态（优先跑脚本，见下）。
2. 若无 `.cursor/project-context.md` → 运行 `init-project-context.ps1`（或 `pm-init.ps1` 的 CreateContext）。
3. **模型路由（必问一次）**：§模型路由仍是模板占位（`[高质量 slug]` / `[便宜快速 slug]`），或该节不存在时，先问用户，答完再写入。问法只一句：「高档位和低档位各用哪个模型？」高档位写入策划/方案审/代码审核，低档位写入程序员和文档。没答完不填 slug，不从别的仓库抄。已有具体 slug 则不再问、不覆盖。
4. **文档根**：默认 `.ai-gates/Doc/`（见 [doc-path-defaults.md](./doc-path-defaults.md)）。
   - 用户本轮指定路径 → 用用户路径，并在 project-context「执行文档存放约定」写覆盖表。
   - 未指定 → 创建默认 `.ai-gates/Doc/` 与 `.ai-gates/Doc/Weekly/`（已存在则跳过）。
5. **CodeGraph**：
- 已有 `.codegraph/` 或 `codegraph` CLI 可用 → 记「已就绪」，提示必要时重载 Cursor（Codex 用户重开会话）。
   - 未安装 → **先征得用户同意**，再执行 `codegraph install --platform cursor` 与 `codegraph init`；失败则给出手动命令与 [codegraph-probe.md](./codegraph-probe.md)。
6. 输出白话汇总：**已完成 / 跳过 / 失败 / 仍须你填**。模型路由未答时，汇总里必须带上那一句询问。
7. **你下一步**：模型路由仍是占位时，下一动作就是等用户回答并写入，不要先开工。已答或已有 slug 后，再引导编辑技术栈、车道升级表、至少 1～2 条回归索引，填完后跑 `sync-regression-index.ps1`；然后直接说要做的事。**车道升级表**不封车道（与 CORE §四车道判定同步）：每一刀开工 Express。近 20 天失败次数到 2 / 4 / 6 只写建议句，确认或点名才改这一刀。禁止写成「文件数到 3 个进 Direct」或「API 最低 Standard」。

## 用户可见输出（强制）

初始化轮**不做**四车道派岗，不要求回复里出现字面 `[PM]`。面向用户只输出白话：

| 块 | 内容 |
| --- | --- |
| 探测结果 | project-context / 文档根 / CodeGraph 各一行：已有 / 已创建 / 待装 / 失败 |
| 已执行 | 实际跑过的脚本与创建的路径 |
| 模型路由 | 占位或缺失 → 问高档位和低档位各用哪个模型；已有具体 slug → 跳过 |
| 下一步清单（引导式） | `-Apply` 后按序输出：① init-project-context（自动，不覆盖）② rules 对齐 ③ CodeGraph（可选，须同意）④ 询问模型路由 ⑤ 人工填写回归索引等 |
| 仍须你填 | 模型路由（未回答时）、技术栈、回归索引（至少 1～2 条）、车道升级表（可选） |
| **你下一步** | 明确下一动作（改配置 / 同意装 CodeGraph / 重载 Cursor 或 Codex 重开会话 / 直接说要做的事） |

## 脚本入口

Windows 示例用 `powershell`；macOS / Linux 安装 PowerShell 7 后用 `pwsh` 执行同一份 `.ps1`。没有 pwsh 时先安装解释器，不能宣称这些体检命令已运行。

```powershell
# 仅探测（默认；零副作用）
powershell -ExecutionPolicy Bypass -File .cursor/scripts/pm-init.ps1

# 引导式 Apply：创建缺失的 project-context / 默认文档根（不覆盖已有 context），并输出「下一步清单」
# （① init-project-context ② rules 对齐 ③ 可选 CodeGraph ④ 询问模型路由 ⑤ 人工填写项）
powershell -ExecutionPolicy Bypass -File .cursor/scripts/pm-init.ps1 -Apply

# 指定文档根（相对仓库根）
powershell -ExecutionPolicy Bypass -File .cursor/scripts/pm-init.ps1 -Apply -DocRoot "docs"

# 同意后尝试安装 CodeGraph（需本机已有 codegraph CLI 或可下载安装器；失败则打印手动命令）
powershell -ExecutionPolicy Bypass -File .cursor/scripts/pm-init.ps1 -Apply -InstallCodeGraph
```

Agent 应优先 `-Apply` 做安全创建；`-InstallCodeGraph` **仅在用户明确同意后**使用。

## 与冷启动的关系

- 未初始化时改代码仍走 CORE §无 project-context 冷启动：每一刀 Express。
- `初始化` / `init` 是**主动接入**口令，完成后 `project_context: loaded`，车道判定可按项目表执行。
- 已初始化仓库再跑 → 幂等探测 + 补缺，不得 `-Force` 覆盖已有 project-context（除非用户明确要求覆盖）。

## 检查健康（doctor）

下面两条示例是 Windows 命令；macOS / Linux 将命令开头的 `powershell` 换为 `pwsh`，参数不变。

用户说「检查健康」或 `doctor` 时，跑下面两条只读探针。不安装，不覆盖，也不证明钩子已经在这个客户端里触发过。

1. 版本核对（只比版本，不克隆、不改文件）：

```powershell
powershell -ExecutionPolicy Bypass -File .ai-gates/scripts/install-ai-gates.ps1 -CheckUpdate
```

脚本实际打印且只认这四句：`UPDATE AVAILABLE`、`UP TO DATE`、`NOT INSTALLED`、`CHECK FAILED`。stdout 含字面 `UPDATE AVAILABLE` 时，用户可见正文必须有「有新版本，需要更新。」其余三句不说这句。检查健康不得改跑不带 `-CheckUpdate` 的 `install-ai-gates.ps1`，不得下载或覆盖 skills/hooks/scripts，即使用户确认也不装。

2. 本地初始化与接线探测（不加 `-Apply`，零副作用，脚本末尾 `exit 0`）：

```powershell
powershell -ExecutionPolicy Bypass -File .ai-gates/scripts/pm-init.ps1
```

传送门建好后，`.cursor/scripts/pm-init.ps1` 是同一份文件。探针只打印这些状态：

| 项 | 状态 |
| --- | --- |
| project-context | `present` / `missing` |
| regression-index.yaml | `present` / `missing` |
| AGENTS.md | `present` / `missing` |
| doc-root | `present` / `missing` |
| CodeGraph | `ready` / `partial` / `missing` |
| machine-hooks | `not-wired` 当运行时码是 `hooks_not_wired_no_pwsh` 或 `hooks_command_is_powershell`；`windows_powershell` 写 `interpreter-ok`；`unix_pwsh` 也写 `interpreter-ok`，明细写明解释器在场不等于客户端已接线。缺少 `check-hooks-policy.ps1` 时写 `unknown` |

`hooks_not_wired_no_pwsh` 是没有 pwsh。`hooks_command_is_powershell` 是活动命令仍由 `powershell` 启动，或启动器认不出来；这时即使 pwsh 已安装也不算接上。`unix_pwsh` 只表示活动命令指向 pwsh 或 `invoke-pwsh.sh`，并且解释器找得到。`Wired` 在这个码上仍是 false。没有单独的运行时回放。结尾两句是 `Probe only...` 和 `After user consent...`。`-Apply` 不属于检查健康。Windows 上这条探针仍打印 `windows_powershell`。
