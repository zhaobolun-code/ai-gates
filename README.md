# ai-gates

中文版：[技能包里的说明](https://github.com/zhaobolun-code/ai-gates/blob/main/.ai-gates/README.md)

AI often says the work is done. Can the old config still be read? Did anyone actually run a test? Ask, and the answer is sometimes vague. There are also hallucinations: functions, files, or interfaces that do not exist in this project, described as if they were already wired up.

ai-gates is a guardrail you install inside the project. You state the need in ordinary language. Every change starts on the fast lane. If the file you are about to change has failed often enough in the last 20 days, the guardrail only suggests a slower lane. If you do not reply, it stays on the fast lane. After you confirm the standard lane or the full process, it writes a plan first. The review that lane requires happens before you reply `approve`. Only then does it edit code. A test that was not run is reported as not run. It is not reported as passed. This is for a project you will keep changing. A one-off script does not need it.

When it says it is finished, it has to say how far verification went: not run, static checks only, or actually run. Two rounds in a row with only static checks and no real run stop here until someone runs a real check.

## An example

Add hot reload for config, and keep old config files readable. This change starts on the fast lane. After you confirm the standard lane or the full process, it writes which files change, how old config stays compatible, and how to verify that. The review comes first. After you reply `approve`, it edits the code.

A later pass looks from another angle, and tries not to lean on the implementation story or on the author's own explanation. It then says which tests actually ran and which did not. Whether your project can still read the config is something you check yourself.

A one-line comment, when you have already said which line to change and what to change it to, is edited in the same turn.

## How this differs from 5.4.0

These are the lane rules shipped in 6.0.1. The fast lane is the default. The Auto lane starts only when you yourself write `Auto车道`. A suggestion appears when the file you are about to change failed in the last 20 days: twice suggests the direct lane, four times the standard lane, six times the full process. The latest result has to be a failure. The lane changes only after you confirm or name it. If you do not reply, the change stays on the fast lane. The next change starts from the fast lane again.

| | 5.4.0 | 6.0.0 |
| --- | --- | --- |
| When you do not name a lane | Fewer than 3 business files, and not designing core logic: fast lane. 3 or more, or this change designs core logic: direct lane. An API, saved data, a cross-module change, or an unclear scope moves up to the standard lane. A fast-lane change that hits the stop-loss also moves up. Core logic means writing or rewriting a decision, control flow, conservation, on/off, or direction | File count, core logic, an API, saved data, a cross-module change, an unclear scope, and stop-loss do not change the lane label. Only the failure count is written as a suggestion |
| If you do not reply to the suggestion | The conditions above set the lane | Stay on the fast lane |
| You name `Auto车道` | This row did not exist | It is not one of the four route lanes. It starts only when you name it. It asks until the technical points are clear, writes a document after `approve`, tests with UnitySkills, then edits, then tests again, and stops after the same failure three times in a row. After a pass, an isolated review runs. A second `approve` is required before the commit. If you did not name it, the change stays on the fast lane |

## Install

Paste the block below into Cursor, Codex, or Claude Code. It will list the files it intends to change and wait until you agree.

### Paste this to the agent (recommended)

```text
Install ai-gates (the AI development pipeline skill pack) from https://github.com/zhaobolun-code/ai-gates into this project. This replaces a manual download and unzip. Initialization is not part of this step:
- Take the latest release tag. Clone or download it into a temp directory. Require a root .ai-gates/ whose skills/VERSION is a legal x.y.z equal to that tag, or stop.
- Copy skills, hooks, scripts, rules, codex, claude, the root docs, hooks.json, link-platform.*, and LICENSE from the temp .ai-gates/ into the project .ai-gates/. If it is already installed, compare versions and replace only when updating. Keep project-context, mcp.json, hooks-log, tmp, verify, regression-*, pipeline-*, and other project state.
- Run link-platform.ps1 to create the portals and write install-info.json. On macOS or Linux, link-platform.sh is only for creating portals. It is not a full one-step installer. Machine hooks still need PowerShell 7, and the registered command name is still powershell.
- Run pm-init.ps1 -Apply. It only creates files such as .cursor/project-context.md. Without -Apply it only probes and does not create those files. It does not choose models for me. Do not say work can start. The regression index can be filled in later.
- Then report the version and portal status. Ask me to say "doctor" first. Project notes and model choice wait until I say "init".
List a plan and wait for my confirm before touching files. On failure or network problems, do not change files. Give a manual download path.
```

### Two other ways

- One Windows command: `powershell -ExecutionPolicy Bypass -c "irm https://raw.githubusercontent.com/zhaobolun-code/ai-gates/main/.ai-gates/scripts/install-ai-gates.ps1 | iex"`
- Download the archive from [Releases](https://github.com/zhaobolun-code/ai-gates/releases/latest) and extract it into the project root. The archive contains `.ai-gates/`.

macOS and Linux have no full one-step installer. The `.sh` script only creates portals.

## After install

Install stops here: the files are in place, the portals (the entry files for each app) have been created, and the install record has been written. First say `doctor`, and see whether the hooks (the automatic blocks) are connected, and whether a newer version exists.

Initialization is the next step. Say `init`. It asks which model to use for the higher tier and which for the lower tier, and it asks you to confirm the project notes. The script in the paste above only creates the notes file. It does not pick models for you. The regression index can wait. You can start work without it.

After that, say what you want done. It reads the resident card first. After you confirm the standard lane or the full process, you reply `approve` to the plan. When it asks you to try something, open it yourself.

To upgrade, say `升级 ai-gates`.

| You say | Also | What it does |
| --- | --- | --- |
| `approve` | `准` | Accept this plan, or accept writing it down |
| `init` | `初始化` | Fill in the project notes the first time |
| `doctor` | `检查健康` | See whether the entry files and the blocks are connected, and whether a newer version exists |
| `升级 ai-gates` | `upgrade` | Update this guardrail |

## What each app can actually block

Windows uses the PowerShell that comes with the system. macOS and Linux need PowerShell 7, command name `pwsh`. If the machine has only `pwsh` and no `powershell`, the blocks do not start. `doctor` reports an error, and that does not count as installed. If neither command exists, only the rules in the conversation remain.

| App | What actually happens |
| --- | --- |
| Cursor | Can block. Whether it is connected is what doctor reports |
| Codex CLI | Can block. Whether it is connected is what doctor reports |
| Codex desktop | `apply_patch` may skip the block. Do not rely on every write being stopped |
| Claude Code | Can block. Whether it is connected is what doctor reports |
| Trae | No automatic block. The rules are still there |

`doctor` checks whether the entry files and the blocks are connected. A business-code write no longer looks for `[PM]`. The allow reason is `business_write`. Editing a facility file inside the skill pack still requires a write to `.ai-gates/CHANGELOG.md` in this session within the last 120 minutes. An allow does not mean this item finished its routing decision, and it does not mean this change was reviewed or accepted. If a command is not recognized, or a state file cannot be read, that check lets the action through. The block is not an absolute boundary. What to do when you are blocked is in the [user guide](https://github.com/zhaobolun-code/ai-gates/blob/main/.ai-gates/USER-GUIDE.md).

## Four lanes

The fast lane is the default. The direct lane, the standard lane, and the full process start only after you confirm or name them. Naming `Auto车道` starts a separate path: ask, test first, then edit. That path is not one of the four. If you do not name it, the change stays on the fast lane. The assistant writing `Auto车道` does not count. The guardrail mainly stops four things: editing before the lane is chosen, calling a test passed when it was not run, sending a tiny change through the full process, and meeting the same mistake again under a new name.

| Lane | When | Example |
| --- | --- | --- |
| Express | The default. If you already said which line to change and what to change it to, the edit happens in the same turn. Failure counts are only a suggestion. No reply stays here | Lower the floor for bubble density |
| Direct | You confirm the suggestion to use the direct lane, or you name that lane. Suggested only after 2 failures in the last 20 days | This file failed a test twice in the last 20 days |
| Standard | You confirm the suggestion to use the standard lane, or you name that lane. Suggested only after 4 failures in the last 20 days | This file failed four times in the last 20 days, and you confirm the standard lane |
| Full | You confirm the suggestion to use the full process, or you name that process. Suggested only after 6 failures | You name the full process |

After the lane is chosen, only that lane's card is read. The instability ledger and the file failure counts are two separate books. They are not added together. Stop-write is off by default. `治理信号` and `治理选择` are recorded in the instability ledger only when each stands on its own line. Starting work is still just saying what you want done.

## What the project remembers

Failures go into a lesson book. A failed test is noted first. After the fix, you confirm before it is written into this project. The next plan looks at related lessons. A similar area later gets a stricter review.

An approach that was finished and verified can get a short name and be recorded as an allusion: a verified approach. Mention the name later and the agreement comes back with its limits. You do not explain it again. One example is keeping pitfalls and structure in separate records.

Both stay in this project by default. `approve` only agrees to write them here. It does not upload them. Say `upload` to hand them to the public collection. After a maintainer merges them, other projects can pull the result with `升级 ai-gates`. Window ids and paths do not travel with them.

## The map

When there are many folders, people and the assistant both stare at the one in front of them. The fog map is drawn from the project's work documents. A work folder that exists is drawn. A link appears only when the relation is strong enough. Something only named in a document, with no work folder yet, is drawn as fog. Ordinary data directories are not added just because they exist.

The map navigates how the work relates. It is not an index of the code. The detail stays in the original documents. The assistant asks whether to create or update the map, and draws it only after you agree. Then double-click `.ai-gates/verify/fog-map.html`. No local web server is required. A very small change can skip creating a folder, and then the map does not gain a tile. An older copy in some other directory does not count.

## An optional extra check

You can ask two assistants to look for holes in each other's work, walk backward from what would count as failure, or write two views in the same round and compare them. This does not run unless you ask. It also costs more time and money. Ordinary work still uses an ordinary review.

[User guide](https://github.com/zhaobolun-code/ai-gates/blob/main/.ai-gates/USER-GUIDE.md) · [Why this design](https://github.com/zhaobolun-code/ai-gates/blob/main/.ai-gates/METHODOLOGY.md) · [Changelog](https://github.com/zhaobolun-code/ai-gates/blob/main/.ai-gates/CHANGELOG.md)
