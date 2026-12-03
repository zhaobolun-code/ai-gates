# link-platform.ps1 — 创建各 IDE 到中央技能库 .ai-gates/ 的传送门（软连接）。
#
# 单源约定（2026-08-04 起）：中央技能库 = 仓库根 .ai-gates/（git 跟踪），内含
#   skills/（Skill 文件）、hooks/（Cursor 7 个 + codex/ 8 个 + claude/ 12 个）、scripts/、
#   rules/、hooks.json（Cursor 接线）、codex/hooks.json + codex/config.toml（Codex 接线）、
#   claude/settings.json + claude/agents/（Claude Code 接线）、package-release.ps1、
#   README.md、LICENSE。
# 各 IDE 只认自己的目录，因此建传送门：
#   .cursor/skills|hooks|scripts|rules  → junction/符号链接 → .ai-gates/对应目录
#   .cursor/hooks.json                  → 文件链接（Windows 优先硬链接，跨卷退符号链接）
#   .codex                              → junction/符号链接 → .ai-gates/codex
#   .trae/skills                        → junction/符号链接 → .ai-gates/skills（或 .cursor/skills）
#   .claude/settings.json               → 文件链接 → .ai-gates/claude/settings.json
#   .claude/agents                      → junction/符号链接 → .ai-gates/claude/agents
#   .claude/skills                      → junction/符号链接 → .ai-gates/skills（Claude Code 技能）
#   .mcp.json（项目根）                 → 文件链接 → .ai-gates/claude/mcp.json（Claude Code MCP 接线；.claude/mcp.json 不被读取，不建）
#   （.claude/settings.local.json 为机器本地文件，保持不动，不做传送门）
# Windows 目录用 Junction（无需管理员；同卷）；Unix 用符号链接（link-platform.sh）。
#
# 用法（仓库根）：
#   powershell -ExecutionPolicy Bypass -File .ai-gates/link-platform.ps1
#
# 幂等：已存在的合法链接直接确认；真实目录/文件占据传送门位置时：
#   - .codex：自动迁移（内容并入 .ai-gates/codex/ 后删除重建链接）——旧版 .codex 为真实目录。
#   - 其余：报错拒绝（防数据丢失），需人工处理。
param(
    # 真迁移模式：.codex 等旧真实目录存在时允许自动迁移（默认开）
    [switch]$NoMigrate,
    [switch]$AcceptCodexMigration,
    [string]$RepoRoot = '',
    # auto: Windows keeps central powershell links; macOS/Linux generate project-side pwsh commands.
    [ValidateSet('auto', 'windows', 'unix')]
    [string]$PlatformHookCommands = 'auto'
)
$ErrorActionPreference = 'Stop'
$portalConflicts = New-Object System.Collections.Generic.List[string]
if ([string]::IsNullOrWhiteSpace($RepoRoot)) {
    $repoRoot = Split-Path (Split-Path -Parent $MyInvocation.MyCommand.Path) -Parent
} else {
    $repoRoot = [IO.Path]::GetFullPath($RepoRoot)
}
$central = Join-Path $repoRoot '.ai-gates'
if (-not (Get-Command Join-AiGatesPath -ErrorAction SilentlyContinue)) {
    . (Join-Path $PSScriptRoot (Join-Path 'hooks' 'host-runtime.ps1'))
}
if (-not (Test-Path (Join-AiGatesPath $central 'skills' 'CORE.md'))) {
    throw "central library not found: $(Join-AiGatesPath $central 'skills' 'CORE.md')"
}
$onWindows = Test-AiGatesWindowsHost
$useUnixHooks = $false
if ($PlatformHookCommands -eq 'unix') { $useUnixHooks = $true }
elseif ($PlatformHookCommands -eq 'windows') { $useUnixHooks = $false }
else { $useUnixHooks = -not $onWindows }

function Convert-ToComparablePath {
    param([string]$Path)
    if ([string]::IsNullOrWhiteSpace($Path)) { return '' }
    $p = $Path -replace '^\\\\\?\\', '' -replace '^\?\?\\', ''
    try { $p = [IO.Path]::GetFullPath($p) } catch { }
    return $p.TrimEnd('\', '/')
}

function Test-SamePortalTarget {
    param([string]$Actual, [string]$Expected)
    $a = Convert-ToComparablePath $Actual
    $b = Convert-ToComparablePath $Expected
    if ([string]::IsNullOrWhiteSpace($a) -or [string]::IsNullOrWhiteSpace($b)) { return $false }
    if ($onWindows) {
        return [string]::Equals($a, $b, [StringComparison]::OrdinalIgnoreCase)
    }
    return $a -ceq $b
}

function Get-ExistingLinkTarget {
    param($Item)
    $t = $Item.Target
    if ($null -eq $t) { return $null }
    if ($t -is [array]) {
        if ($t.Count -eq 0) { return $null }
        $t = $t[0]
    }
    $raw = [string]$t
    if ([string]::IsNullOrWhiteSpace($raw)) { return $null }
    if (-not [IO.Path]::IsPathRooted($raw)) {
        $parent = Split-Path -Parent $Item.FullName
        $raw = Join-Path $parent $raw
    }
    return Convert-ToComparablePath $raw
}

function Test-HardLinkPointsTo {
    param([string]$Link, [string]$Target)
    if (-not (Test-Path -LiteralPath $Link) -or -not (Test-Path -LiteralPath $Target)) { return $false }
    $it = Get-Item -LiteralPath $Link -Force
    $expected = Convert-ToComparablePath $Target
    foreach ($cand in @($it.Target)) {
        if ([string]::IsNullOrWhiteSpace([string]$cand)) { continue }
        $raw = [string]$cand
        if (-not [IO.Path]::IsPathRooted($raw)) {
            $raw = Join-Path (Split-Path -Parent $it.FullName) $raw
        }
        if (Test-SamePortalTarget $raw $expected) { return $true }
    }
    if (Test-SamePortalTarget $it.FullName $expected) { return $true }
    try {
        $listed = cmd /c "fsutil hardlink list `"$Link`"" 2>$null
        $drive = [IO.Path]::GetPathRoot($it.FullName)
        foreach ($line in @($listed)) {
            $p = ([string]$line).Trim()
            if ([string]::IsNullOrWhiteSpace($p)) { continue }
            if ($p -match '^[\\/]' -and $p -notmatch '^[A-Za-z]:') {
                $p = $drive.TrimEnd('\') + $p
            }
            if (Test-SamePortalTarget $p $expected) { return $true }
        }
    } catch { }
    try {
        if ($it.LinkType -eq 'HardLink') {
            $h1 = ([BitConverter]::ToString([System.Security.Cryptography.SHA256]::Create().ComputeHash([System.IO.File]::ReadAllBytes($Link))) -replace '-','')
            $h2 = ([BitConverter]::ToString([System.Security.Cryptography.SHA256]::Create().ComputeHash([System.IO.File]::ReadAllBytes($Target))) -replace '-','')
            if ($h1 -eq $h2) { return $true }
        }
    } catch { }
    return $false
}

function Test-ExistingPortalMatch {
    param($Item, [string]$ExpectedTarget)
    if ($Item.LinkType -eq 'HardLink') {
        return (Test-HardLinkPointsTo -Link $Item.FullName -Target $ExpectedTarget)
    }
    if ($Item.Attributes -band [IO.FileAttributes]::ReparsePoint) {
        $actual = Get-ExistingLinkTarget $Item
        return (Test-SamePortalTarget $actual $ExpectedTarget)
    }
    if ($Item.LinkType) {
        $actual = Get-ExistingLinkTarget $Item
        return (Test-SamePortalTarget $actual $ExpectedTarget)
    }
    return $false
}

function Write-StalePortal {
    param([string]$Label, [string]$Link, [string]$Actual, [string]$Expected)
    Write-Host "STALE: $Label -> $Actual (expected $Expected)" -ForegroundColor Yellow
    $portalConflicts.Add("$Label (stale link: $Link)") | Out-Null
}

function New-DirPortal {
    param([string]$Link, [string]$Target, [string]$Label)
    if (Test-Path -LiteralPath $Link) {
        $it = Get-Item -LiteralPath $Link -Force
        if ($it.Attributes -band [IO.FileAttributes]::ReparsePoint) {
            if (Test-ExistingPortalMatch -Item $it -ExpectedTarget $Target) {
                Write-Host "OK (linked): $Label -> $(Get-ExistingLinkTarget $it)" -ForegroundColor Green
            } else {
                Write-StalePortal -Label $Label -Link $Link -Actual (Get-ExistingLinkTarget $it) -Expected (Convert-ToComparablePath $Target)
            }
            return
        }
        $portalConflicts.Add("$Label (real dir: $Link)") | Out-Null
        Write-Host "CONFLICT: $Label occupied by a real directory (old-version layout) - $Link" -ForegroundColor Yellow
        return
    }
    New-Item -ItemType Directory -Path (Split-Path $Link -Parent) -Force | Out-Null
    if ($onWindows) {
        New-Item -ItemType Junction -Path $Link -Target $Target | Out-Null
    } else {
        New-Item -ItemType SymbolicLink -Path $Link -Target $Target | Out-Null
    }
    Write-Host "linked: $Label -> $Target" -ForegroundColor Green
}
function New-FilePortal {
    param([string]$Link, [string]$Target, [string]$Label)
    if (Test-Path -LiteralPath $Link) {
        $it = Get-Item -LiteralPath $Link -Force
        if ($it.LinkType -or ($it.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
            if (Test-ExistingPortalMatch -Item $it -ExpectedTarget $Target) {
                Write-Host "OK (file portal exists): $Label" -ForegroundColor Green
            } else {
                Write-StalePortal -Label $Label -Link $Link -Actual (Get-ExistingLinkTarget $it) -Expected (Convert-ToComparablePath $Target)
            }
            return
        }
        # 升级残留检测（2026-08-04）：真实文件且与中央库不一致 → 提示替换，不自动删除（防误删自定义接线）
        $same = ([BitConverter]::ToString([System.Security.Cryptography.SHA256]::Create().ComputeHash([System.IO.File]::ReadAllBytes($Link))) -replace '-','') -eq ([BitConverter]::ToString([System.Security.Cryptography.SHA256]::Create().ComputeHash([System.IO.File]::ReadAllBytes($Target))) -replace '-','')
        if ($same) {
            Write-Host "OK (file matches central copy): $Label" -ForegroundColor Green
        } else {
            Write-Host "STALE: $Label is a real file and differs from $Target (old-version wiring)." -ForegroundColor Yellow
            $portalConflicts.Add("$Label (stale real file: $Link)") | Out-Null
            Write-Host "  Fix: remove $Link and re-run this script to link the new hooks.json." -ForegroundColor Yellow
            Write-Host "  (keep it only if you intentionally customized the project hooks wiring)" -ForegroundColor Yellow
        }
        return
    }
    New-Item -ItemType Directory -Path (Split-Path $Link -Parent) -Force | Out-Null
    try {
        New-Item -ItemType HardLink -Path $Link -Target $Target -ErrorAction Stop | Out-Null
        Write-Host "linked (hardlink): $Label -> $Target" -ForegroundColor Green
    } catch {
        New-Item -ItemType SymbolicLink -Path $Link -Target $Target | Out-Null
        Write-Host "linked (symlink): $Label -> $Target" -ForegroundColor Green
    }
}
function New-CodexPortal {
    $link = Join-Path $repoRoot '.codex'
    $target = Join-Path $central 'codex'
    if (Test-Path -LiteralPath $link) {
        $it = Get-Item -LiteralPath $link -Force
        if ($it.Attributes -band [IO.FileAttributes]::ReparsePoint) {
            if (Test-ExistingPortalMatch -Item $it -ExpectedTarget $target) {
                if ($useUnixHooks) {
                    Remove-AiGatesFileName -Path $link
                    Install-UnixCodexLayout
                    return
                } else {
                    Write-Host "OK (linked): .codex -> $(Get-ExistingLinkTarget $it)" -ForegroundColor Green
                    return
                }
            } else {
                Write-StalePortal -Label '.codex' -Link $link -Actual (Get-ExistingLinkTarget $it) -Expected (Convert-ToComparablePath $target)
                return
            }
        }
        if ($useUnixHooks) {
            Install-UnixCodexLayout
            return
        }
        if ($NoMigrate) {
            throw ".codex exists as a real directory; re-run without -NoMigrate to migrate it into .ai-gates/codex/ and relink."
        }
        if (-not (Test-Path -LiteralPath $target)) {
            New-Item -ItemType Directory -Path $target -Force | Out-Null
        }
        $stamp = Get-Date -Format 'yyyyMMddHHmmss'
        $backupRoot = Join-AiGatesPath $central 'tmp' ("codex-migrate-backup-" + $stamp)
        $contentDiff = $false
        foreach ($f in @('hooks.json', 'config.toml')) {
            $src = Join-Path $link $f
            $dst = Join-Path $target $f
            if ((Test-Path -LiteralPath $src) -and -not (Test-Path -LiteralPath $dst)) {
                Copy-Item -LiteralPath $src -Destination $dst -Force
                Write-Host "migrated: $src -> $dst" -ForegroundColor Yellow
            } elseif ((Test-Path -LiteralPath $src) -and (Test-Path -LiteralPath $dst)) {
                $same = ([BitConverter]::ToString([System.Security.Cryptography.SHA256]::Create().ComputeHash([System.IO.File]::ReadAllBytes($src))) -replace '-','') -eq ([BitConverter]::ToString([System.Security.Cryptography.SHA256]::Create().ComputeHash([System.IO.File]::ReadAllBytes($dst))) -replace '-','')
                if ($same) {
                    Write-Host "migrate skip (same hash): $f" -ForegroundColor DarkGray
                } else {
                    New-Item -ItemType Directory -Path $backupRoot -Force | Out-Null
                    $bak = Join-Path $backupRoot $f
                    Copy-Item -LiteralPath $src -Destination $bak -Force
                    Write-Host "DIFF: old=$src new=$dst backup=$bak" -ForegroundColor Yellow
                    $contentDiff = $true
                }
            }
        }
        if ($contentDiff -and -not $AcceptCodexMigration) {
            Write-Host "Review the backup, then re-run with -AcceptCodexMigration. Not deleting old .codex, not creating a new link." -ForegroundColor Yellow
            $portalConflicts.Add(".codex (content differs; backup $backupRoot)") | Out-Null
            return
        }
        try {
            Remove-Item -LiteralPath $link -Recurse -Force -ErrorAction Stop
        } catch {
            Write-Host "WARN: .codex is locked by a running session (config.toml in use). Content already migrated to .ai-gates/codex/; re-run link-platform.ps1 after closing Codex sessions to finish the link swap." -ForegroundColor Yellow
            return
        }
    }
    if ($useUnixHooks) {
        Install-UnixCodexLayout
        return
    }
    if ($onWindows) {
        New-Item -ItemType Junction -Path $link -Target $target | Out-Null
    } else {
        New-Item -ItemType SymbolicLink -Path $link -Target $target | Out-Null
    }
    Write-Host "linked: .codex -> $target" -ForegroundColor Green
}

function Publish-GeneratedHookFile {
    param([string]$Canonical, [string]$Destination, [string]$Label)
    $sync = Sync-AiGatesGeneratedHookFile -CanonicalPath $Canonical -DestinationPath $Destination
    if ($sync.Status -eq 'conflict') {
        $portalConflicts.Add("$Label ($($sync.Detail))") | Out-Null
        Write-Host "CONFLICT: $($sync.Detail)" -ForegroundColor Yellow
        return
    }
    Write-Host "$($sync.Status): $Label" -ForegroundColor Green
}

function Install-UnixCodexLayout {
    $link = Join-AiGatesPath $repoRoot '.codex'
    $target = Join-AiGatesPath $central 'codex'
    if (Test-Path -LiteralPath $link) {
        $it = Get-Item -LiteralPath $link -Force
        if ($it.Attributes -band [IO.FileAttributes]::ReparsePoint) {
            $portalConflicts.Add('.codex (still a link; refusing to generate inside the central directory)') | Out-Null
            Write-Host "CONFLICT: .codex is still a link. Not writing hook commands through it." -ForegroundColor Yellow
            return
        }
    } else {
        New-Item -ItemType Directory -Path $link -Force | Out-Null
    }
    New-FilePortal -Link (Join-AiGatesPath $link 'config.toml') -Target (Join-AiGatesPath $target 'config.toml') -Label '.codex/config.toml'
    Publish-GeneratedHookFile -Canonical (Join-AiGatesPath $target 'hooks.json') -Destination (Join-AiGatesPath $link 'hooks.json') -Label '.codex/hooks.json'
}
function New-ClaudePortal {
    # Claude Code 侧传送门（2026-08-10；mcp.json 2026-08-11）：
    #   .claude/settings.json → 文件链接 → .ai-gates/claude/settings.json（hooks 接线）
    #   .claude/agents        → junction → .ai-gates/claude/agents（岗位代理）
    #   .claude/skills        → junction → .ai-gates/skills（Skill 内容零移植）
    #   .mcp.json（项目根）   → 文件链接 → .ai-gates/claude/mcp.json（Claude Code MCP 接线；
    #                           注：Claude Code 不读取 .claude/mcp.json，不建该路径）
    # 注意：.claude 目录本身**不做** junction——.claude/settings.local.json 是机器本地
    # 权限文件（gitignore），必须留在真实目录里；只建子级传送门。
    $centralClaude = Join-Path $central 'claude'
    if ($useUnixHooks) {
        Publish-GeneratedHookFile -Canonical (Join-AiGatesPath $centralClaude 'settings.json') -Destination (Join-AiGatesPath $repoRoot '.claude' 'settings.json') -Label '.claude/settings.json'
    } else {
        New-FilePortal -Link (Join-AiGatesPath $repoRoot '.claude' 'settings.json') -Target (Join-AiGatesPath $centralClaude 'settings.json') -Label '.claude/settings.json'
    }
    New-FilePortal -Link (Join-Path $repoRoot '.mcp.json') -Target (Join-AiGatesPath $centralClaude 'mcp.json') -Label '.mcp.json'
    New-DirPortal -Link (Join-AiGatesPath $repoRoot '.claude' 'agents') -Target (Join-AiGatesPath $centralClaude 'agents') -Label '.claude/agents'
    New-DirPortal -Link (Join-AiGatesPath $repoRoot '.claude' 'skills') -Target (Join-Path $central 'skills') -Label '.claude/skills'
}

function New-TraePortal {
    $link = Join-AiGatesPath $repoRoot '.trae' 'skills'
    $target = Join-Path $central 'skills'
    if (Test-Path -LiteralPath $link) {
        $it = Get-Item -LiteralPath $link -Force
        if ($it.Attributes -band [IO.FileAttributes]::ReparsePoint) {
            if (Test-ExistingPortalMatch -Item $it -ExpectedTarget $target) {
                Write-Host "OK (linked): .trae/skills -> $(Get-ExistingLinkTarget $it)" -ForegroundColor Green
            } else {
                Write-StalePortal -Label '.trae/skills' -Link $link -Actual (Get-ExistingLinkTarget $it) -Expected (Convert-ToComparablePath $target)
            }
        } else {
            $portalConflicts.Add(".trae/skills (real dir: $link)") | Out-Null
            Write-Host "CONFLICT: .trae/skills occupied by a real directory (old-version layout) - $link" -ForegroundColor Yellow
        }
    } else {
        New-Item -ItemType Directory -Path (Split-Path $link -Parent) -Force | Out-Null
        if ($onWindows) {
            New-Item -ItemType Junction -Path $link -Target $target | Out-Null
        } else {
            New-Item -ItemType SymbolicLink -Path $link -Target $target | Out-Null
        }
        Write-Host "linked: .trae/skills -> $target" -ForegroundColor Green
    }
    # 2026-08-05：Trae 侧规则目录传送门（.trae/rules -> .ai-gates/rules），与 Cursor 侧对齐。
    $linkRules = Join-AiGatesPath $repoRoot '.trae' 'rules'
    $targetRules = Join-Path $central 'rules'
    if (Test-Path -LiteralPath $linkRules) {
        $it = Get-Item -LiteralPath $linkRules -Force
        if ($it.Attributes -band [IO.FileAttributes]::ReparsePoint) {
            if (Test-ExistingPortalMatch -Item $it -ExpectedTarget $targetRules) {
                Write-Host "OK (linked): .trae/rules -> $(Get-ExistingLinkTarget $it)" -ForegroundColor Green
            } else {
                Write-StalePortal -Label '.trae/rules' -Link $linkRules -Actual (Get-ExistingLinkTarget $it) -Expected (Convert-ToComparablePath $targetRules)
            }
        } else {
            $portalConflicts.Add(".trae/rules (real dir: $linkRules)") | Out-Null
            Write-Host "CONFLICT: .trae/rules occupied by a real directory - $linkRules" -ForegroundColor Yellow
        }
    } else {
        New-Item -ItemType Directory -Path (Split-Path $linkRules -Parent) -Force | Out-Null
        if ($onWindows) {
            New-Item -ItemType Junction -Path $linkRules -Target $targetRules | Out-Null
        } else {
            New-Item -ItemType SymbolicLink -Path $linkRules -Target $targetRules | Out-Null
        }
        Write-Host "linked: .trae/rules -> $targetRules" -ForegroundColor Green
    }
}

function Migrate-ProjectState {
    # 老用户升级（2026-08-05）：.cursor 根的项目状态/中间文件 → .ai-gates 对应位置。
    # 目标已存在则跳过（不覆盖）；拷贝成功后删除旧源（等同移动，避免双份漂移）。
    $mappings = @(
        @{ Name = 'regression-index.yaml' },
        @{ Name = 'lessons-learned.md' },
        @{ Name = 'lessons-outline.md' },
        @{ Name = 'pipeline-outcome.log' },
        @{ Name = 'pipeline-snapshot.log' },
        @{ Name = 'pipeline-recovery-log.md' },
        @{ Name = 'hooks-log' },
        @{ Name = 'tmp' },
        @{ Name = 'verify' }
    )
    foreach ($m in $mappings) {
        $src = Join-AiGatesPath $repoRoot '.cursor' $m.Name
        $dst = Join-Path $central $m.Name
        if (-not (Test-Path -LiteralPath $src)) { continue }
        if (Test-Path -LiteralPath $dst) {
            Write-Host "MIGRATE skip (target exists): .ai-gates/$($m.Name)" -ForegroundColor DarkGray
            continue
        }
        try {
            if ((Get-Item -LiteralPath $src -Force).PSIsContainer) {
                Copy-Item -LiteralPath $src -Destination $dst -Recurse -Force
            } else {
                Copy-Item -LiteralPath $src -Destination $dst -Force
            }
            Remove-Item -LiteralPath $src -Recurse -Force
            Write-Host "MIGRATED: .cursor/$($m.Name) -> .ai-gates/$($m.Name)" -ForegroundColor Green
        } catch {
            Write-Host "MIGRATE WARN: $($m.Name) copy failed: $($_.Exception.Message)" -ForegroundColor Yellow
        }
    }
}

Write-Host "=== link-platform: central = $central ===" -ForegroundColor Cyan
Migrate-ProjectState
foreach ($d in @('skills', 'hooks', 'scripts', 'rules')) {
    New-DirPortal -Link (Join-AiGatesPath $repoRoot '.cursor' $d) -Target (Join-Path $central $d) -Label ".cursor/$d"
}
if ($useUnixHooks) {
    Publish-GeneratedHookFile -Canonical (Join-AiGatesPath $central 'hooks.json') -Destination (Join-AiGatesPath $repoRoot '.cursor' 'hooks.json') -Label '.cursor/hooks.json'
} else {
    New-FilePortal -Link (Join-AiGatesPath $repoRoot '.cursor' 'hooks.json') -Target (Join-AiGatesPath $central 'hooks.json') -Label '.cursor/hooks.json'
}
New-CodexPortal
New-ClaudePortal
New-TraePortal
if ($portalConflicts.Count -gt 0) {
    Write-Host ""
    Write-Host "=== 升级处理指引 ===" -ForegroundColor Cyan
    Write-Host "以下位置被旧版真实目录/文件占据，脚本拒绝自动删除（防误删项目数据）：" -ForegroundColor Yellow
    $portalConflicts | ForEach-Object { Write-Host "  - $_" -ForegroundColor Yellow }
    Write-Host ""
    Write-Host "处理步骤：" -ForegroundColor Cyan
    Write-Host "1) 确认 .cursor/skills|hooks|scripts|rules 里没有项目自己放的文件（按设计只放技能内容）；"
    Write-Host "2) 删除这些旧目录和旧的 .cursor/hooks.json；"
    Write-Host "3) 项目状态文件（regression-index.yaml、lessons-*、pipeline-*.log、hooks-log/、tmp/、verify/）已自动迁入 .ai-gates/；保留、不要删：.cursor/project-context.md、mcp.json；"
    Write-Host "4) 删除后重新运行本脚本。"
    Write-Host "（.codex 旧真实目录：内容不同时先备份，确认后带 -AcceptCodexMigration 再换链接。）" -ForegroundColor DarkGray
    exit 1
}
Write-Host 'link-platform: all portals ready.' -ForegroundColor Green
