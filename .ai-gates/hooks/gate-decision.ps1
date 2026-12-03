# gate-decision.ps1
# 判定真源。Cursor / Claude / Codex 的薄入口点源本文件。
# 本文件不读 stdin，不写 permission / permissionDecision。
# 宿主差异留在入口：允许时的字段名、会话键、Claude 是否把 .claude 当设施。

# 本文件固定在 <仓库根>/.ai-gates/hooks/。点源时用本文件路径，不用调用者目录。
$decisionFile = $PSCommandPath
if ([string]::IsNullOrWhiteSpace($decisionFile)) { $decisionFile = $MyInvocation.MyCommand.Path }
$decisionDir = Split-Path -Parent $decisionFile
if (-not $script:AiGatesDecisionRoot -and -not [string]::IsNullOrWhiteSpace($decisionDir)) {
    $script:AiGatesDecisionRoot = Split-Path -Parent (Split-Path -Parent $decisionDir)
}
if (-not (Get-Command Join-AiGatesPath -ErrorAction SilentlyContinue) -and -not [string]::IsNullOrWhiteSpace($decisionDir)) {
    $aiGatesHostRuntime = Join-Path $decisionDir 'host-runtime.ps1'
    if (Test-Path -LiteralPath $aiGatesHostRuntime) { . $aiGatesHostRuntime }
}

function Get-DangerousGitRules {
    return @(
        @{ Pattern = 'git\s+push\b[^\n]*(--force(?!-with-lease)\b|\s-f\b|\s\+\S+)'; Loose = '(?i)\bgit\b[^\n]*\bpush\b[^\n]*(--force(?!-with-lease)\b|\s-f\b|\s\+\S+)'; Reason = '强制推送（--force / -f / +引用）可能覆盖远端历史，无法找回' },
        @{ Pattern = 'git\s+reset\b[^\n]*--hard\b'; Loose = '(?i)\bgit\b[^\n]*\breset\b[^\n]*--hard\b'; Reason = '硬重置（--hard）会丢弃未提交的工作区改动' },
        @{ Pattern = 'git\s+clean\b[^\n]*-[a-zA-Z]*[dfx]'; Loose = '(?i)\bgit\b[^\n]*\bclean\b[^\n]*-[a-zA-Z]*[dfx]'; Reason = 'git clean 会永久删除未跟踪文件' },
        @{ Pattern = 'git\s+checkout\b[^\n]*(--force(?!-with-lease)\b|\s-f\b|--\s|\.$|\s\.\s)'; Loose = '(?i)\bgit\b[^\n]*\bcheckout\b[^\n]*(--force(?!-with-lease)\b|\s-f\b)'; Reason = 'checkout -f / --force 或 checkout 路径会丢弃未提交改动（对应「方案推翻」流程，须已征得用户确认）' },
        @{ Pattern = 'git\s+branch\b[^\n]*-D\b'; Loose = '(?i)\bgit\b[^\n]*\bbranch\b[^\n]*-D\b'; Reason = '强制删除分支（-D）不检查是否已合并' }
    )
}

function Get-NormalizedGitCommand {
    param([string]$CommandText)
    if ([string]::IsNullOrWhiteSpace($CommandText)) { return '' }
    $text = $CommandText -replace '(?i)\bgit\.exe\b', 'git'
    $withArg = '(?:-C|-c|--git-dir|--work-tree)(?:=|\s+)(?:"[^"]*"|''[^'']*''|\S+)'
    $noArg = '(?:--paginate|--no-pager|-p)\b'
    $opt = "(?:$withArg|$noArg)"
    $guard = 0
    while ($guard -lt 30 -and $text -match ('(?i)(\bgit\s+)' + $opt + '\s+')) {
        $text = [regex]::Replace($text, ('(?i)(\bgit\s+)' + $opt + '\s+'), '$1', 1)
        $guard++
    }
    return $text
}

function Test-GitCommandUnparsed {
    param([string]$CommandText)
    $norm = Get-NormalizedGitCommand -CommandText $CommandText
    return [bool]($norm -match '(?i)(?:^|[\r\n;&|])\s*git\s+-{1,2}\S')
}

function Test-DangerousGitCommand {
    param([string]$CommandText)
    if ([string]::IsNullOrWhiteSpace($CommandText)) { return $null }
    $norm = Get-NormalizedGitCommand -CommandText $CommandText
    foreach ($rule in (Get-DangerousGitRules)) {
        if ($norm -match $rule.Pattern) { return [string]$rule.Reason }
    }
    if (Test-GitCommandUnparsed -CommandText $CommandText) {
        foreach ($rule in (Get-DangerousGitRules)) {
            if ($rule.Loose -and ($norm -match $rule.Loose)) { return [string]$rule.Reason }
        }
    }
    return $null
}

function Test-GitForceWithLease {
    param([string]$CommandText)
    if ([string]::IsNullOrWhiteSpace($CommandText)) { return $false }
    $norm = Get-NormalizedGitCommand -CommandText $CommandText
    return [bool]($norm -match 'git\s+push\b[^\n]*--force-with-lease\b')
}

function Get-ExplicitWritePaths {
    param([string]$CommandText)
    $paths = New-Object System.Collections.Generic.List[string]
    if ([string]::IsNullOrWhiteSpace($CommandText)) { return @($paths) }

    $cmdletPat = '(?i)\b(?:Set-Content|Add-Content|Out-File|Clear-Content)\b[^\r\n]*'
    foreach ($m in [Regex]::Matches($CommandText, $cmdletPat)) {
        $seg = $m.Value
        $flagQuoted = '(?i)(?:-Path|-LiteralPath|-FilePath)\s+["'']([^"'']+)["'']'
        $fm = [Regex]::Match($seg, $flagQuoted)
        if (-not $fm.Success) {
            $flagBare = '(?i)(?:-Path|-LiteralPath|-FilePath)\s+([^\s"'']+)'
            $fm = [Regex]::Match($seg, $flagBare)
        }
        if ($fm.Success) {
            $paths.Add($fm.Groups[1].Value.Trim()) | Out-Null
            continue
        }
        $quotePat = '["'']((?:\\.|[^"''])*)["'']'
        $qm = [Regex]::Match($seg, $quotePat)
        if ($qm.Success) {
            $paths.Add($qm.Groups[1].Value.Trim()) | Out-Null
            continue
        }
        $barePat = '(?i)\b(?:Set-Content|Add-Content|Out-File|Clear-Content)\s+((?:[^\s"''|;&<>])+)'
        $bm = [Regex]::Match($seg, $barePat)
        if ($bm.Success -and -not $bm.Groups[1].Value.StartsWith('-')) {
            $paths.Add($bm.Groups[1].Value.Trim()) | Out-Null
        }
    }

    $ioPat = '\[IO\.File\]::WriteAll\w*\(["'']([^"'']+)["'']'
    foreach ($m in [Regex]::Matches($CommandText, $ioPat)) {
        $paths.Add($m.Groups[1].Value.Trim()) | Out-Null
    }

    $redirPat = '(?<!\d|\*)(?:>>|>)\s*["'']?([^\s"'';|&<>]+)["'']?'
    foreach ($m in [Regex]::Matches($CommandText, $redirPat)) {
        $target = $m.Groups[1].Value.Trim()
        if ($target -match '^&') { continue }
        if ($target -eq 'NUL' -or $target -eq '$null') { continue }
        $paths.Add($target) | Out-Null
    }

    foreach ($p in (Get-ItemCmdletWritePaths -CommandText $CommandText)) {
        $paths.Add($p) | Out-Null
    }

    return @($paths)
}

function Test-LooksLikePathToken {
    param([string]$Token)
    if ([string]::IsNullOrWhiteSpace($Token)) { return $false }
    if ($Token.StartsWith('-')) { return $false }
    return ($Token -match '[\\/]' -or $Token -match '\.')
}

function Get-ItemCmdletWritePaths {
    param([string]$CommandText)
    $found = New-Object System.Collections.Generic.List[string]
    if ([string]::IsNullOrWhiteSpace($CommandText)) { return @($found) }
    $segPat = '(?i)\b(?:Copy-Item|Move-Item|Remove-Item)\b[^|\r\n;&]*'
    foreach ($m in [Regex]::Matches($CommandText, $segPat)) {
        $seg = $m.Value
        $kind = 'copy'
        if ($seg -match '(?i)^Move-Item\b') { $kind = 'move' }
        elseif ($seg -match '(?i)^Remove-Item\b') { $kind = 'remove' }
        $tokens = New-Object System.Collections.Generic.List[string]
        foreach ($tm in [Regex]::Matches($seg, '"([^"]*)"|''([^'']*)''|(\S+)')) {
            if ($tm.Groups[1].Success) { $tokens.Add($tm.Groups[1].Value) | Out-Null }
            elseif ($tm.Groups[2].Success) { $tokens.Add($tm.Groups[2].Value) | Out-Null }
            else { $tokens.Add($tm.Groups[3].Value) | Out-Null }
        }
        $sources = New-Object System.Collections.Generic.List[string]
        $dests = New-Object System.Collections.Generic.List[string]
        for ($i = 1; $i -lt $tokens.Count; $i++) {
            $t = [string]$tokens[$i]
            if ($t -match '^(?i)-(Path|LiteralPath|Destination)$') {
                $i++
                if ($i -ge $tokens.Count) { break }
                $val = [string]$tokens[$i]
                if ($t -match '(?i)Destination') { $dests.Add($val) | Out-Null }
                elseif (Test-LooksLikePathToken $val) { $sources.Add($val) | Out-Null }
                continue
            }
            if ($t.StartsWith('-')) { continue }
            if (Test-LooksLikePathToken $t) { $sources.Add($t) | Out-Null }
        }
        if ($kind -eq 'remove') {
            foreach ($s in $sources) { $found.Add($s) | Out-Null }
        } elseif ($kind -eq 'move') {
            foreach ($s in $sources) { $found.Add($s) | Out-Null }
            foreach ($d in $dests) { $found.Add($d) | Out-Null }
        } elseif ($dests.Count -gt 0) {
            foreach ($d in $dests) { $found.Add($d) | Out-Null }
        } elseif ($sources.Count -gt 0) {
            $found.Add([string]$sources[$sources.Count - 1]) | Out-Null
        }
    }
    return @($found)
}

function Test-AuthScriptInvoke {
    param([string]$CommandText)
    if ([string]::IsNullOrWhiteSpace($CommandText)) { return $false }
    return [bool]($CommandText -match '(?i)(?:^|[\s''"\\/])(?:mark-pm-gate|mark-changelog-write|set-knife-state|mark-human-tested|enable-kill-switch|disable-kill-switch)\.ps1\b')
}

function Test-GateAuthStatePath {
    param([string]$FilePath)
    if ([string]::IsNullOrWhiteSpace($FilePath)) { return $false }
    $norm = $FilePath -replace '\\', '/'
    return [bool]($norm -match '(?i)(?:^|/)hooks-log/(?:pm-gate\.json|changelog-writes\.json|knife-state\.json)$')
}

function Test-KillSwitchPath {
    param([string]$FilePath)
    if ([string]::IsNullOrWhiteSpace($FilePath)) { return $false }
    $norm = $FilePath -replace '\\', '/'
    return [bool]($norm -match '(?i)(?:^|/)hooks-log/pm-gate-disabled$')
}

function ConvertTo-GateUtcTime {
    param($Value)
    if ($Value -is [DateTime]) { return $Value.ToUniversalTime() }
    return [DateTime]::Parse([string]$Value).ToUniversalTime()
}

function Test-KillSwitchActive {
    param([string]$FilePath)
    if ([string]::IsNullOrWhiteSpace($FilePath)) { return $false }
    if (-not (Test-Path -LiteralPath $FilePath)) { return $false }
    try {
        $raw = [System.IO.File]::ReadAllText($FilePath, [System.Text.Encoding]::UTF8)
        if ([string]::IsNullOrWhiteSpace($raw)) { return $false }
        $obj = $raw | ConvertFrom-Json -ErrorAction Stop
    } catch { return $false }
    if ($null -eq $obj) { return $false }
    try {
        if ([int64]$obj.schema -ne 1) { return $false }
    } catch { return $false }
    if ([string]$obj.source -cne 'interactive-console') { return $false }
    if ([string]$obj.phrase -cne 'ENABLE KILL SWITCH') { return $false }
    if ([string]$obj.host -cne 'ConsoleHost') { return $false }
    $confirmed = $obj.confirmedAtUtc
    if ([string]::IsNullOrWhiteSpace([string]$confirmed)) { return $false }
    try {
        $at = ConvertTo-GateUtcTime -Value $confirmed
    } catch { return $false }
    if ($at -gt [DateTime]::UtcNow.AddMinutes(5)) { return $false }
    return $true
}

function Get-KillSwitchEscapeHint {
    return '请在本机终端（不要经过 Agent）运行 .ai-gates/scripts/enable-kill-switch.ps1，并按提示输入 ENABLE KILL SWITCH。空文件和 Agent 写入不算。'
}

function Test-GeneratedWritePath {
    param([string]$FilePath)
    if (-not $FilePath) { return $false }
    $norm = $FilePath -replace '\\', '/'
    if ($norm -match '(?i)(?:^|/)(bin|obj|library|temp|logs|node_modules)(?:/|$)') { return $true }
    if ($norm -match '(?i)\.ai-gates/(tmp|hooks-log|verify|releases)(?:/|$)') { return $true }
    if ($norm -match '(?:^|/)\.git(?:/|$)') { return $true }
    return $false
}

function Test-InfraWritePath {
    param([string]$FilePath, [switch]$IncludeClaude)
    if (-not $FilePath) { return $false }
    $names = 'cursor|ai-gates|codex'
    if ($IncludeClaude) { $names = 'cursor|ai-gates|codex|claude' }
    return ($FilePath -match "[\\/]\.($names)[\\/]" -or $FilePath -match "^\.($names)[\\/]")
}

# 文件缺失 = 不新鲜。读坏或时间戳不可解析 = 放行（与写门禁 fail-open 相同）。
function Test-SessionStampFresh {
    param(
        [string]$FilePath,
        [string]$SessionId,
        [string]$StampName,
        [int]$FreshnessMinutes = 120
    )
    if ([string]::IsNullOrWhiteSpace($FilePath) -or -not (Test-Path -LiteralPath $FilePath)) { return $false }
    try {
        $raw = [System.IO.File]::ReadAllText($FilePath, [System.Text.Encoding]::UTF8)
        $obj = $raw | ConvertFrom-Json -ErrorAction Stop
    } catch { return $true }
    $entry = $obj.$SessionId
    if (-not $entry -or -not $entry.$StampName) { return $false }
    try {
        $lastUtc = ConvertTo-GateUtcTime -Value $entry.$StampName
    } catch { return $true }
    return (([DateTime]::UtcNow - $lastUtc).TotalMinutes -le $FreshnessMinutes)
}

function Get-ShellWriteBlocks {
    param(
        [string[]]$Paths,
        [bool]$HasFreshPm,
        [bool]$HasFreshChangelog,
        [switch]$IncludeClaude
    )
    $blocks = New-Object System.Collections.Generic.List[object]
    foreach ($p in @($Paths)) {
        if ([string]::IsNullOrWhiteSpace($p)) { continue }
        if (Test-GateAuthStatePath -FilePath $p) {
            $blocks.Add([pscustomobject]@{ Path = $p; Reason = 'gate_auth_state' }) | Out-Null
            continue
        }
        if (Test-KillSwitchPath -FilePath $p) {
            $blocks.Add([pscustomobject]@{ Path = $p; Reason = 'kill_switch_human_only' }) | Out-Null
            continue
        }
        if (Test-GeneratedWritePath -FilePath $p) { continue }
        if (Test-InfraWritePath -FilePath $p -IncludeClaude:$IncludeClaude) {
            if (-not $HasFreshChangelog) {
                $blocks.Add([pscustomobject]@{ Path = $p; Reason = 'infra_no_recent_changelog' }) | Out-Null
            }
        }
    }
    return ,$blocks
}

function Test-BusinessSourcePath {
    param([string]$FilePath)
    if ([string]::IsNullOrWhiteSpace($FilePath)) { return $false }
    $norm = ($FilePath -replace '\\', '/')
    if ($norm -notmatch '\.(cs|lua)$') { return $false }
    if ($norm -match '/\.(ai-gates|cursor|claude|codex)/') { return $false }
    return $true
}

# 状态对不上、读坏、缺文件 = 不拒绝。待测只是提醒，不挡下一行。三个字段齐全且热修已满 2 次且车道未升 = 拒绝。
function Get-KnifeBusinessDeny {
    param([string]$FilePath, [string]$StateJson)
    if (-not (Test-BusinessSourcePath -FilePath $FilePath)) { return $null }
    if ([string]::IsNullOrWhiteSpace($StateJson)) { return $null }
    try { $state = $StateJson | ConvertFrom-Json -ErrorAction Stop } catch { return $null }
    $window = [string]$state.window
    $acceptance = [string]$state.acceptance
    $symptom = [string]$state.symptom
    if ([string]::IsNullOrWhiteSpace($window) -or [string]::IsNullOrWhiteSpace($acceptance) -or [string]::IsNullOrWhiteSpace($symptom)) { return $null }
    $count = 0
    try { $count = [int]$state.hotfixCount } catch { return $null }
    $lane = [string]$state.lane
    $hotfixLane = [string]$state.hotfixLane
    if (-not [string]::IsNullOrWhiteSpace($lane) -and -not [string]::IsNullOrWhiteSpace($hotfixLane) -and ($lane -ne $hotfixLane)) { return $null }
    if ($count -ge 2) { return 'third_hotfix' }
    return $null
}

# 旧上下文占比过高：输入至少 20 万，且缓存读达到输入的 80%。AlreadyPrompted 仅供调用方自行抑制。
function Test-OldContextHeavy {
    param($InputTokens, $CacheReadTokens, [bool]$AlreadyPrompted)
    if ($AlreadyPrompted) { return $false }
    if ($null -eq $InputTokens -or [int64]$InputTokens -lt 200000) { return $false }
    if ($null -eq $CacheReadTokens -or [int64]$CacheReadTokens -le 0) { return $false }
    return (([double]$CacheReadTokens / [double]$InputTokens) -ge 0.80)
}

# 满 5 位写成万，保留一位小数；整万不写小数。不足 5 位保持原数。空值写成未记到。
function Format-TokenCount {
    param($Value)
    if ($null -eq $Value) { return '未记到' }
    $n = [int64]$Value
    if ([Math]::Abs($n) -lt 10000) { return [string]$n }
    $wan = [Math]::Round(([double]$n) / 10000.0, 1, [MidpointRounding]::AwayFromZero)
    $text = $wan.ToString('0.0', [System.Globalization.CultureInfo]::InvariantCulture)
    if ($text.EndsWith('.0')) { $text = $text.Substring(0, $text.Length - 2) }
    return ($text + '万')
}

# 本对话第一次记账时记下起点。之后又增加至少 20 万，才允许写换窗行。
function Get-ConversationFirstInput {
    param($StoredFirstInput, $CurrentInput)
    if ($null -ne $StoredFirstInput -and "$StoredFirstInput" -ne '') { return [int64]$StoredFirstInput }
    return [int64]$CurrentInput
}

function Test-ShowHandoverNotice {
    param($InputTokens, $CacheReadTokens, $FirstInput)
    $first = Get-ConversationFirstInput -StoredFirstInput $FirstInput -CurrentInput $InputTokens
    if (([int64]$InputTokens - $first) -lt 200000) { return $false }
    return Test-OldContextHeavy -InputTokens $InputTokens -CacheReadTokens $CacheReadTokens -AlreadyPrompted $false
}

# token 行是模型会原样抄的那段。ShowNotice 为真时必须换行，下一行写换窗通知。
function Get-TurnTokenLine {
    param(
        $InputTokens,
        $OutputTokens,
        $CacheReadTokens,
        $CacheWriteTokens,
        [bool]$ShowNotice
    )
    $line = "token：上一轮 输入 $(Format-TokenCount $InputTokens) / 输出 $(Format-TokenCount $OutputTokens) / 缓存读 $(Format-TokenCount $CacheReadTokens) / 缓存写 $(Format-TokenCount $CacheWriteTokens)"
    if ($ShowNotice) {
        $line = $line + "`n已满足换窗条件, 请执行换窗逻辑减少token消耗"
    }
    return $line
}

# 注入句把两行分开说。换行符在附加上下文里会被折成空格，所以用文字要求换行。
function Get-TurnTokenHint {
    param([string]$TokenLine)
    $parts = @($TokenLine -split "`r?`n", 2)
    $hint = "上一轮回复的实测 token 已记下。若本轮回复含 [PM]，在 YAML 结束后先单独写这一行，不要估算本轮，不要改数字：$($parts[0])"
    if ($parts.Count -gt 1 -and -not [string]::IsNullOrWhiteSpace([string]$parts[1])) {
        $hint = $hint + " 写完后必须换行。下一行单独写：$($parts[1]) 禁止把这句接在 token 同一行，禁止用空格代替换行。每次过线都写。不要因此输出八段交接。"
    }
    return $hint
}

function Test-HumanTestEvidence {
    param([string]$Symptom, [string]$EvidenceText)
    if ([string]::IsNullOrWhiteSpace($Symptom)) { return $false }
    if ([string]::IsNullOrWhiteSpace($EvidenceText)) { return $false }
    return $EvidenceText.Contains($Symptom)
}

function Update-KnifeState {
    param(
        [string]$ExistingJson,
        [string]$Window,
        [string]$Acceptance,
        [string]$Symptom,
        [string]$Lane,
        [bool]$NeedsHumanTest
    )
    $count = 0
    $hotfixLane = $Lane
    if (-not [string]::IsNullOrWhiteSpace($ExistingJson)) {
        try {
            $old = $ExistingJson | ConvertFrom-Json -ErrorAction Stop
            $same = ([string]$old.window -eq $Window) -and ([string]$old.acceptance -eq $Acceptance) -and ([string]$old.symptom -eq $Symptom)
            if ($same) {
                $count = [int]$old.hotfixCount + 1
                if (-not [string]::IsNullOrWhiteSpace([string]$old.hotfixLane)) { $hotfixLane = [string]$old.hotfixLane }
            }
        } catch { }
    }
    return [pscustomobject]@{
        awaitingHumanTest = [bool]$NeedsHumanTest
        window = $Window
        acceptance = $Acceptance
        symptom = $Symptom
        hotfixCount = $count
        lane = $Lane
        hotfixLane = $hotfixLane
    }
}

function Test-CrStampPath {
    param([string]$FilePath)
    if ([string]::IsNullOrWhiteSpace($FilePath)) { return $false }
    $norm = ($FilePath -replace '\\', '/')
    return [bool]($norm -match '(?i)(?:^|/)\.ai-gates/hooks-log/cr-stamp\.json$')
}

function Get-CrStampDeny {
    param([string]$FilePath, [bool]$IsMainWindow)
    if (-not (Test-CrStampPath -FilePath $FilePath)) { return $null }
    if ($IsMainWindow) { return 'cr_stamp_main_window' }
    return $null
}

function Test-OfficialChangelogPath {
    param([string]$FilePath)
    if ([string]::IsNullOrWhiteSpace($FilePath)) { return $false }
    $norm = ($FilePath -replace '\\', '/').TrimEnd('/')
    $rel = $norm -replace '^\./', ''
    if ($rel -match '(?i)^\.ai-gates/CHANGELOG\.md$') { return $true }
    $root = [string]$script:AiGatesDecisionRoot
    if ([string]::IsNullOrWhiteSpace($root)) { return $false }
    $official = (($root -replace '\\', '/').TrimEnd('/')) + '/.ai-gates/CHANGELOG.md'
    return [string]::Equals($norm, $official, [System.StringComparison]::OrdinalIgnoreCase)
}

function Test-ReviewDispatchPath {
    param([string]$FilePath)
    if ([string]::IsNullOrWhiteSpace($FilePath)) { return $false }
    $norm = ($FilePath -replace '\\', '/')
    return [bool]($norm -match '(?i)(?:方案审核派发|代码审核派发)\.md$')
}

function New-GateVerdict {
    param([bool]$Allow, [string]$Detail, [string]$Message = "")
    [pscustomobject]@{ Allow = $Allow; Detail = $Detail; Message = $Message }
}

function Get-PmDetailCode {
    param([string]$HostName, [string]$Kind)
    $session = $HostName -ne 'cursor'
    switch ($Kind) {
        'no_pm' { if ($session) { return 'no_pm_marker_for_session' } else { return 'no_pm_marker_for_conversation' } }
        'no_changelog' { if ($session) { return 'no_changelog_write_for_session_level1' } else { return 'no_changelog_write_for_conversation_level1' } }
        'parse_business' { if ($session) { return 'parse_failed_business_code' } else { return 'main_window_business_code' } }
        default { return $Kind }
    }
}

function Get-GateRelativePath {
    param([string]$FilePath, [bool]$IncludeClaude)
    if ([string]::IsNullOrWhiteSpace($FilePath)) { return $null }
    $norm = $FilePath -replace '\\', '/'
    $m = [Regex]::Match($norm, '(?:^|/)\.(cursor|ai-gates)/(.*)$')
    if ($m.Success) { return $m.Groups[2].Value }
    $m2 = [Regex]::Match($norm, '(?:^|/)\.codex/(.*)$')
    if ($m2.Success) { return 'codex/' + $m2.Groups[1].Value }
    if ($IncludeClaude) {
        $m3 = [Regex]::Match($norm, '(?:^|/)\.claude/(.*)$')
        if ($m3.Success) { return 'claude/' + $m3.Groups[1].Value }
    }
    return $null
}

function Get-WritePathClass {
    param([string]$FilePath, [bool]$IncludeClaude, [bool]$RootReadmeIsFacility, [bool]$RootDocsAreLevel1 = $false)
    if (Test-CrStampPath -FilePath $FilePath) { return 'stamp' }
    # 正式 CHANGELOG 先判：仓库放在 temp/logs 之类的目录下时，生成路径规则会把它吞掉。
    if (Test-OfficialChangelogPath -FilePath $FilePath) { return 'level0' }
    if (Test-GeneratedWritePath -FilePath $FilePath) { return 'generated' }
    $rel = Get-GateRelativePath -FilePath $FilePath -IncludeClaude $IncludeClaude
    $norm = [string]$FilePath -replace '\\', '/'
    $infra = [bool]$rel
    if (-not $infra) {
        if ($norm -match '(?:^|/)\.(cursor|ai-gates|codex)(?:/|$)') { $infra = $true }
        elseif ($IncludeClaude -and $norm -match '(?:^|/)\.claude(?:/|$)') { $infra = $true }
    }
    if (-not $infra) {
        if ($RootReadmeIsFacility -and $norm -match '(?i)(?:^|/)README\.md$') { return 'level1' }
        return 'business'
    }
    if (-not $rel) { return 'level2' }
    if ($rel -match '(?i)(?:^|/)hooks-log/cr-stamp\.json$') { return 'stamp' }
    if (Test-OfficialChangelogPath -FilePath $FilePath) { return 'level0' }
    if ($rel -match '(?:^|/)hooks-log(?:/|$)') { return 'level0' }
    if ($rel -match '(?:^|/)(project-context\.md|regression-index\.yaml|lessons-[^/]*|pipeline-recovery-log\.md|pipeline-snapshot\.log|pipeline-outcome\.log)$') { return 'level0' }
    if ($rel -match '(?:^|/)settings\.local\.json$') { return 'level0' }
    if ($rel -match '(?:^|/)(skills|hooks|scripts|rules)(?:/|$)') { return 'level1' }
    if ($rel -eq 'hooks.json') { return 'level1' }
    if ($rel -match '^codex(?:/|$)') { return 'level1' }
    if ($IncludeClaude -and $rel -match '^claude(?:/|$)') { return 'level1' }
    # 只认 .ai-gates 根上这四份。 .cursor/README.md 收成 README.md 后不能再升 Level 1。
    if (($IncludeClaude -or $RootDocsAreLevel1) -and $norm -match '(?i)(?:^|/)\.ai-gates/(README|SKILLS|USER-GUIDE|METHODOLOGY)\.md$') { return 'level1' }
    return 'level2'
}

function Get-WriteDenyHint {
    param([string]$Detail)
    $ks = Get-KillSwitchEscapeHint
    if ($Detail -eq 'kill_switch_human_only') {
        return $ks
    }
    if ($Detail -eq 'parent_pm_not_marked' -or $Detail -like 'stale_pm_marker_age*' -or $Detail -eq 'timestamp_unparseable' -or $Detail -eq 'gate_file_unreadable') {
        return ('这条拒绝不再要求写出 [PM]。或' + $ks + ' 或手动编辑目标文件。')
    }
    if ($Detail -like 'stale_changelog_write_age*' -or $Detail -like 'no_changelog_write_*' -or $Detail -eq 'changelog_writes_missing_level1') {
        return ('逃生：先写 .ai-gates/CHANGELOG.md（CHANGELOG 自身 Level 0 豁免）后重试；或' + $ks + ' 或手动编辑目标文件。顺序见 MAINTAINER 文首「改 skill 五步」。')
    }
    if ($Detail -eq 'main_window_business_code' -or $Detail -eq 'parse_failed_business_code' -or $Detail -eq 'cr_stamp_main_window' -or $Detail -eq 'dispatch_main_window' -or $Detail -eq 'gate_auth_state' -or $Detail -eq 'awaiting_human_test' -or $Detail -eq 'third_hotfix') {
        return 'Do not edit the file in this window.'
    }
    return ('逃生：按拒绝原因处理。改技能包先写 .ai-gates/CHANGELOG.md。或' + $ks + ' 或手动编辑目标文件。')
}

function Complete-GateDeny {
    param([string]$Detail, [string]$Base)
    $hint = Get-WriteDenyHint -Detail $Detail
    if ([string]::IsNullOrWhiteSpace($hint)) { return $Base }
    return ($Base.TrimEnd() + ' ' + $hint)
}

# 根目录说明默认不算设施。HostName 决定会话字段用 conversation 还是 session。
function Get-WriteGateVerdict {
    param(
        [string]$HostName,
        [string[]]$Paths,
        [bool]$ParseFailed,
        [ValidateSet('Missing','Unreadable','Ok')][string]$GateState = 'Missing',
        [ValidateSet('Missing','Unparseable','Fresh','Stale')][string]$OwnPm = 'Missing',
        [ValidateSet('Missing','Unreadable','NonObject','Ok')][string]$ChangelogState = 'Missing',
        [ValidateSet('Missing','Unparseable','Fresh','Stale')][string]$ChangelogStamp = 'Missing',
        [bool]$ParentHasFreshPm = $false,
        [string]$ParentId = "",
        [string]$InheritReason = "",
        [string]$KnifeJson = "",
        [bool]$IncludeClaude = $false,
        [bool]$RootReadmeIsFacility = $false,
        [bool]$RootDocsAreLevel1 = $false,
        [int]$AgeMinutes = 0
    )
    $pathsIn = @($Paths | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
    $classes = @()
    foreach ($p in $pathsIn) {
        $classes += Get-WritePathClass -FilePath $p -IncludeClaude $IncludeClaude -RootReadmeIsFacility $RootReadmeIsFacility -RootDocsAreLevel1 $RootDocsAreLevel1
    }
    $hasBusiness = ((-not $ParseFailed) -and $pathsIn.Count -eq 0) -or ($classes -contains 'business')
    $hasLevel1 = $classes -contains 'level1'
    $hasStamp = $classes -contains 'stamp'
    $businessCode = @($pathsIn | Where-Object { Test-BusinessSourcePath -FilePath $_ })

    if ($ParseFailed) {
        return New-GateVerdict -Allow $true -Detail 'parse_failed_fail_open'
    }

    $isMainWindow = (-not $ParentHasFreshPm) -and [string]::IsNullOrWhiteSpace($ParentId)

    if ($hasStamp -and $isMainWindow) {
        $base = 'PM gate deny detail=cr_stamp_main_window : only the code-reviewer subagent may write hooks-log/cr-stamp.json.'
        return New-GateVerdict -Allow $false -Detail 'cr_stamp_main_window' -Message (Complete-GateDeny -Detail 'cr_stamp_main_window' -Base $base)
    }

    $authState = @($pathsIn | Where-Object { Test-GateAuthStatePath -FilePath $_ })
    if ($authState.Count -gt 0) {
        $base = 'PM gate deny detail=gate_auth_state : pm-gate.json, changelog-writes.json, and knife-state.json are written by the hooks and the official scripts. Do not write them from the editor or an explicit shell redirect.'
        return New-GateVerdict -Allow $false -Detail 'gate_auth_state' -Message (Complete-GateDeny -Detail 'gate_auth_state' -Base $base)
    }

    $killWrites = @($pathsIn | Where-Object { Test-KillSwitchPath -FilePath $_ })
    if ($killWrites.Count -gt 0) {
        $base = 'PM gate deny detail=kill_switch_human_only : pm-gate-disabled can only be written by the interactive console script.'
        return New-GateVerdict -Allow $false -Detail 'kill_switch_human_only' -Message (Complete-GateDeny -Detail 'kill_switch_human_only' -Base $base)
    }

    $dispatch = @($pathsIn | Where-Object { Test-ReviewDispatchPath -FilePath $_ })
    if ($dispatch.Count -gt 0 -and $isMainWindow) {
        $base = 'PM gate deny detail=dispatch_main_window : the main window must not edit review dispatch files. The planner refreshes the plan dispatch. The programmer refreshes the code dispatch.'
        return New-GateVerdict -Allow $false -Detail 'dispatch_main_window' -Message (Complete-GateDeny -Detail 'dispatch_main_window' -Base $base)
    }

    $businessAllow = $null
    if ($hasBusiness) {
        $businessAllow = 'business_write'
        if ($businessCode.Count -gt 0 -and -not [string]::IsNullOrWhiteSpace($KnifeJson)) {
            foreach ($bp in $businessCode) {
                $knife = Get-KnifeBusinessDeny -FilePath $bp -StateJson $KnifeJson
                if ($knife) {
                    $base = "PM gate deny detail=$knife : business .cs/.lua stays blocked until the knife state allows it."
                    return New-GateVerdict -Allow $false -Detail $knife -Message (Complete-GateDeny -Detail $knife -Base $base)
                }
            }
        }
    }

    if ($hasLevel1) {
        $level1Base = 'PM gate Level-1 deny : no fresh CHANGELOG write for this session within 120 min (changing facilities requires a CHANGELOG entry; this gate does NOT read [PM] markers). Order: MAINTAINER.md 「改 skill 五步」.'
        if ($ChangelogState -eq 'Missing') {
            return New-GateVerdict -Allow $false -Detail 'changelog_writes_missing_level1' -Message (Complete-GateDeny -Detail 'changelog_writes_missing_level1' -Base $level1Base)
        }
        if ($ChangelogState -eq 'Unreadable') { return New-GateVerdict -Allow $true -Detail 'changelog_writes_unreadable_fail_open' }
        if ($ChangelogState -eq 'NonObject') { return New-GateVerdict -Allow $true -Detail 'changelog_writes_nonobject_fail_open' }
        if ($ChangelogStamp -eq 'Unparseable') { return New-GateVerdict -Allow $true -Detail 'changelog_timestamp_unparseable_fail_open' }
        if ($ChangelogStamp -eq 'Missing') {
            $code = Get-PmDetailCode -HostName $HostName -Kind 'no_changelog'
            return New-GateVerdict -Allow $false -Detail $code -Message (Complete-GateDeny -Detail $code -Base $level1Base)
        }
        if ($ChangelogStamp -eq 'Stale') {
            $detail = 'stale_changelog_write_age'
            if ($AgeMinutes -gt 0) { $detail = ('stale_changelog_write_age={0}min_level1' -f [Math]::Round($AgeMinutes, 1)) }
            return New-GateVerdict -Allow $false -Detail $detail -Message (Complete-GateDeny -Detail $detail -Base $level1Base)
        }
        if (-not $businessAllow) { return New-GateVerdict -Allow $true -Detail 'recent_changelog_write' }
    }

    if ($businessAllow) { return New-GateVerdict -Allow $true -Detail $businessAllow }
    return New-GateVerdict -Allow $true -Detail 'allow'
}

function Resolve-UniqueParentConversationId {
    param([string]$ChildId)
    if ([string]::IsNullOrWhiteSpace($ChildId) -or $ChildId -eq 'unknown') { return $null }
    $projectsRoot = Get-AiGatesCursorProjectsRoot
    if ([string]::IsNullOrWhiteSpace($projectsRoot) -or -not (Test-Path -LiteralPath $projectsRoot)) { return $null }
    $hits = New-Object System.Collections.Generic.List[string]
    try { $projDirs = [System.IO.Directory]::GetDirectories($projectsRoot) } catch { return $null }
    foreach ($proj in $projDirs) {
        $transcriptsRoot = Join-Path $proj 'agent-transcripts'
        if (-not [System.IO.Directory]::Exists($transcriptsRoot)) { continue }
        try { $parentDirs = [System.IO.Directory]::GetDirectories($transcriptsRoot) } catch { continue }
        foreach ($parentDir in $parentDirs) {
            $childFile = Join-AiGatesPath $parentDir 'subagents' ($ChildId + '.jsonl')
            if ([System.IO.File]::Exists($childFile)) { $hits.Add([System.IO.Path]::GetFileName($parentDir)) | Out-Null }
        }
    }
    if ($hits.Count -ne 1) { return $null }
    return $hits[0]
}

function Test-ParentTranscriptHasRecentPm {
    param([string]$ParentConversationId)
    if ([string]::IsNullOrWhiteSpace($ParentConversationId) -or $ParentConversationId -eq 'unknown') { return $false }
    $projectsRoot = Get-AiGatesCursorProjectsRoot
    if ([string]::IsNullOrWhiteSpace($projectsRoot) -or -not (Test-Path -LiteralPath $projectsRoot)) { return $false }
    try { $projDirs = [System.IO.Directory]::GetDirectories($projectsRoot) } catch { return $false }
    foreach ($proj in $projDirs) {
        $file = Join-AiGatesPath $proj 'agent-transcripts' $ParentConversationId ($ParentConversationId + '.jsonl')
        if (-not [System.IO.File]::Exists($file)) { continue }
        try {
            $info = New-Object System.IO.FileInfo $file
            if (([DateTime]::UtcNow - $info.LastWriteTimeUtc).TotalMinutes -gt 120) { continue }
            $len = [int64]$info.Length
            if ($len -le 0) { continue }
            $chunk = [int64]524288
            $maxScan = [int64]4194304
            $scanned = [int64]0
            $end = $len
            while ($end -gt 0 -and $scanned -lt $maxScan) {
                $start = $end - $chunk
                if ($start -lt 0) { $start = 0 }
                $take = [int]($end - $start)
                $fs = [System.IO.File]::Open($file, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::ReadWrite)
                try {
                    $null = $fs.Seek($start, [System.IO.SeekOrigin]::Begin)
                    $buf = New-Object byte[] $take
                    $read = $fs.Read($buf, 0, $take)
                } finally { $fs.Dispose() }
                if ($read -le 0) { break }
                $text = [System.Text.Encoding]::UTF8.GetString($buf, 0, $read)
                if ($text.Contains('[PM]')) { return $true }
                $scanned += $take
                $newest = $null
                foreach ($m in [regex]::Matches($text, '\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(?:\.\d+)?Z?')) {
                    try {
                        $t = [DateTime]::Parse($m.Value).ToUniversalTime()
                        if (-not $newest -or $t -gt $newest) { $newest = $t }
                    } catch { }
                }
                if ($newest -and (([DateTime]::UtcNow - $newest).TotalMinutes -gt 120)) { break }
                if ($start -eq 0) { break }
                $nextEnd = $start + 32
                if ($nextEnd -ge $end) { break }
                $end = $nextEnd
            }
        } catch { continue }
    }
    return $false
}

function Get-InheritedParentPmReason {
    param([string]$ConversationId, $Gate)
    if ($ConversationId -eq 'unknown') { return $null }
    $foundParent = Resolve-UniqueParentConversationId -ChildId $ConversationId
    if (-not $foundParent) { return $null }
    $parentEntry = $Gate.$foundParent
    if ($parentEntry -and $parentEntry.lastPmAtUtc) {
        try {
            $parentPmUtc = ConvertTo-GateUtcTime -Value $parentEntry.lastPmAtUtc
            $parentAgeMinutes = ([DateTime]::UtcNow - $parentPmUtc).TotalMinutes
            if ($parentAgeMinutes -le 120) {
                return ('window_pm_not_this_turn_inherited_parent_pm_age={0}min parent={1}' -f [Math]::Round($parentAgeMinutes, 1), $foundParent)
            }
        } catch { }
    }
    if (Test-ParentTranscriptHasRecentPm -ParentConversationId $foundParent) {
        return ('window_pm_not_this_turn_inherited_parent_pm_transcript parent={0}' -f $foundParent)
    }
    return $null
}

function Resolve-WriteGateVerdictFromFiles {
    param(
        [string]$HostName,
        [string]$SessionId,
        [string[]]$Paths,
        [bool]$ParseFailed,
        [string]$LogDir,
        [bool]$IncludeClaude = $false,
        [bool]$RootDocsAreLevel1 = $false,
        [bool]$RootReadmeIsFacility = $false
    )
    if ([string]::IsNullOrWhiteSpace($SessionId)) { $SessionId = 'unknown' }
    $gateState = 'Missing'
    $own = 'Missing'
    $ageMinutes = 0
    $gate = $null
    $gateFile = Join-Path $LogDir 'pm-gate.json'
    if (Test-Path -LiteralPath $gateFile) {
        try {
            $gate = [System.IO.File]::ReadAllText($gateFile, [System.Text.Encoding]::UTF8) | ConvertFrom-Json -ErrorAction Stop
            $gateState = 'Ok'
            $entry = $gate.$SessionId
            if ($entry -and $entry.lastPmAtUtc) {
                try {
                    $last = ConvertTo-GateUtcTime -Value $entry.lastPmAtUtc
                    $ageMinutes = [int]([DateTime]::UtcNow - $last).TotalMinutes
                    if (([DateTime]::UtcNow - $last).TotalMinutes -le 120) { $own = 'Fresh' } else { $own = 'Stale' }
                } catch { $own = 'Unparseable' }
            }
        } catch { $gateState = 'Unreadable' }
    }
    $changelogState = 'Missing'
    $changelogStamp = 'Missing'
    $changelogAge = 0
    $changelogFile = Join-Path $LogDir 'changelog-writes.json'
    if (Test-Path -LiteralPath $changelogFile) {
        try {
            $changelog = [System.IO.File]::ReadAllText($changelogFile, [System.Text.Encoding]::UTF8) | ConvertFrom-Json -ErrorAction Stop
            if (-not ($changelog -is [System.Management.Automation.PSCustomObject])) { $changelogState = 'NonObject' }
            else {
                $changelogState = 'Ok'
                $centry = $changelog.$SessionId
                if ($centry -and $centry.lastChangelogWriteAtUtc) {
                    try {
                        $clast = ConvertTo-GateUtcTime -Value $centry.lastChangelogWriteAtUtc
                        $changelogAge = [int]([DateTime]::UtcNow - $clast).TotalMinutes
                        if (([DateTime]::UtcNow - $clast).TotalMinutes -le 120) { $changelogStamp = 'Fresh' } else { $changelogStamp = 'Stale' }
                    } catch { $changelogStamp = 'Unparseable' }
                }
            }
        } catch { $changelogState = 'Unreadable' }
    }
    $parentId = ''
    $parentFresh = $false
    $inheritReason = ''
    $needsParent = $false
    if (-not $ParseFailed -and $gateState -eq 'Ok') {
        $clean = @($Paths | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
        if ($clean.Count -eq 0) { $needsParent = $own -ne 'Fresh' }
        else {
            foreach ($p in $clean) {
                $cls = Get-WritePathClass -FilePath $p -IncludeClaude $IncludeClaude -RootReadmeIsFacility $RootReadmeIsFacility -RootDocsAreLevel1 $RootDocsAreLevel1
                if ($cls -eq 'stamp') { $needsParent = $true }
                elseif (($cls -eq 'business') -and ($own -ne 'Fresh')) { $needsParent = $true }
            }
        }
    }
    if ($needsParent -and $gate) {
        $inheritReason = [string](Get-InheritedParentPmReason -ConversationId $SessionId -Gate $gate)
        if (-not [string]::IsNullOrWhiteSpace($inheritReason)) { $parentFresh = $true }
        else {
            $foundParent = Resolve-UniqueParentConversationId -ChildId $SessionId
            if ($foundParent) { $parentId = [string]$foundParent }
        }
    }
    $knife = ''
    $knifePath = Join-Path $LogDir 'knife-state.json'
    if (Test-Path -LiteralPath $knifePath) {
        try { $knife = [System.IO.File]::ReadAllText($knifePath, [System.Text.Encoding]::UTF8) } catch { $knife = '' }
    }
    $ageForVerdict = $ageMinutes
    if ($changelogStamp -eq 'Stale' -and $changelogAge -gt $ageForVerdict) { $ageForVerdict = $changelogAge }
    return Get-WriteGateVerdict -HostName $HostName -Paths $Paths -ParseFailed $ParseFailed -GateState $gateState -OwnPm $own -ChangelogState $changelogState -ChangelogStamp $changelogStamp -ParentHasFreshPm $parentFresh -ParentId $parentId -InheritReason $inheritReason -KnifeJson $knife -IncludeClaude $IncludeClaude -RootReadmeIsFacility $RootReadmeIsFacility -RootDocsAreLevel1 $RootDocsAreLevel1 -AgeMinutes $ageForVerdict
}

$script:ShapeRejectCompareMessage = '形状拒绝：局部变量的赋值已改，后面的运算仍使用未改的操作数。'
$script:ShapeRejectConditionMessage = '形状拒绝：if 条件里的成员已去掉，该成员的声明还在。'

function Test-ShapeRejectWorktreePath {
    param([string]$FilePath)
    if ([string]::IsNullOrWhiteSpace($FilePath)) { return $false }
    $norm = $FilePath -replace '\\', '/'
    return [bool]($norm -match '(?i)(^|/)Chemical-p0c-s\d+-stub(/|$)')
}

function Get-ShapeExecutableText {
    param([string]$Text)
    if ([string]::IsNullOrEmpty($Text)) { return '' }
    $sb = New-Object System.Text.StringBuilder
    $i = 0
    $n = $Text.Length
    while ($i -lt $n) {
        $c = $Text[$i]
        $next = if (($i + 1) -lt $n) { $Text[$i + 1] } else { [char]0 }
        if ($c -eq '/' -and $next -eq '/') {
            while ($i -lt $n -and $Text[$i] -ne "`n") { $i++ }
            continue
        }
        if ($c -eq '/' -and $next -eq '*') {
            $i += 2
            while (($i + 1) -lt $n -and -not ($Text[$i] -eq '*' -and $Text[$i + 1] -eq '/')) { $i++ }
            if (($i + 1) -lt $n) { $i += 2 } else { $i = $n }
            [void]$sb.Append(' ')
            continue
        }
        if ($c -eq '@' -and $next -eq '"') {
            $i += 2
            while ($i -lt $n) {
                if ($Text[$i] -eq '"') {
                    if (($i + 1) -lt $n -and $Text[$i + 1] -eq '"') { $i += 2; continue }
                    $i++
                    break
                }
                $i++
            }
            [void]$sb.Append(' ')
            continue
        }
        if ($c -eq '"') {
            $i++
            while ($i -lt $n) {
                if ($Text[$i] -eq '\') { $i += 2; continue }
                if ($Text[$i] -eq '"') { $i++; break }
                $i++
            }
            [void]$sb.Append(' ')
            continue
        }
        if ($c -eq "'") {
            $i++
            while ($i -lt $n) {
                if ($Text[$i] -eq '\') { $i += 2; continue }
                if ($Text[$i] -eq "'") { $i++; break }
                $i++
            }
            [void]$sb.Append(' ')
            continue
        }
        [void]$sb.Append($c)
        $i++
    }
    return $sb.ToString()
}

function Get-ShapeMethods {
    param([string]$Executable)
    $found = New-Object System.Collections.Generic.List[object]
    if ([string]::IsNullOrEmpty($Executable)) { return $found }
    $n = $Executable.Length
    $i = 0
    $cursor = 0
    while ($i -lt $n) {
        if ($Executable[$i] -ne '{') { $i++; continue }
        $j = $i - 1
        while ($j -ge 0 -and [char]::IsWhiteSpace($Executable[$j])) { $j-- }
        if ($j -lt 0 -or $Executable[$j] -ne ')') { $i++; continue }
        $depth = 0
        $k = $j
        $matched = $false
        while ($k -ge 0) {
            if ($Executable[$k] -eq ')') { $depth++ }
            elseif ($Executable[$k] -eq '(') {
                $depth--
                if ($depth -eq 0) { $matched = $true; break }
            }
            $k--
        }
        if (-not $matched) { $i++; continue }
        $depth = 1
        $p = $i + 1
        while ($p -lt $n -and $depth -gt 0) {
            if ($Executable[$p] -eq '{') { $depth++ }
            elseif ($Executable[$p] -eq '}') { $depth-- }
            $p++
        }
        if ($depth -ne 0) { break }
        $sig = ([regex]::Replace($Executable.Substring($cursor, $i - $cursor), '\s+', ' ')).Trim()
        $bodyLen = ($p - 1) - ($i + 1)
        $body = if ($bodyLen -gt 0) { $Executable.Substring($i + 1, $bodyLen) } else { '' }
        $found.Add([pscustomobject]@{ Sig = $sig; Body = $body }) | Out-Null
        $cursor = $p
        $i = $p
    }
    return $found
}

function Split-ShapeStatements {
    param([string]$Body)
    $parts = New-Object System.Collections.Generic.List[string]
    if ([string]::IsNullOrEmpty($Body)) { return $parts }
    $sb = New-Object System.Text.StringBuilder
    $paren = 0
    $brace = 0
    foreach ($ch in $Body.ToCharArray()) {
        if ($ch -eq '(') { $paren++ }
        elseif ($ch -eq ')' -and $paren -gt 0) { $paren-- }
        elseif ($ch -eq '{') { $brace++ }
        elseif ($ch -eq '}' -and $brace -gt 0) { $brace-- }
        if ($ch -eq ';' -and $paren -eq 0 -and $brace -eq 0) {
            $parts.Add($sb.ToString()) | Out-Null
            [void]$sb.Clear()
        }
        else { [void]$sb.Append($ch) }
    }
    if ($sb.Length -gt 0) { $parts.Add($sb.ToString()) | Out-Null }
    return $parts
}

function Get-ShapeAssignment {
    param([string]$Statement)
    if ([string]::IsNullOrWhiteSpace($Statement)) { return $null }
    $m = [regex]::Match($Statement, '(?s)^\s*(?:[A-Za-z_][\w<>\[\],\.\?]*\s+)*([A-Za-z_][A-Za-z0-9_]*)\s*=(?!=)\s*(.*)$')
    if (-not $m.Success) { return $null }
    $before = $m.Groups[1].Index - 1
    if ($before -ge 0) {
        $prev = $Statement[$before]
        if ($prev -eq '.' -or [char]::IsLetterOrDigit($prev) -or $prev -eq '_') { return $null }
    }
    return [pscustomobject]@{ Name = $m.Groups[1].Value; Rhs = $m.Groups[2].Value.Trim() }
}

function Test-ShapeUsesName {
    param([string]$Statement, [string]$Name)
    if ([string]::IsNullOrEmpty($Statement) -or [string]::IsNullOrEmpty($Name)) { return $false }
    return [regex]::IsMatch($Statement, '(?<![\w.])' + [regex]::Escape($Name) + '(?![\w])')
}

function Test-ShapeOperatorStatement {
    param([string]$Statement, [string]$Name)
    if (-not (Test-ShapeUsesName -Statement $Statement -Name $Name)) { return $false }
    return [regex]::IsMatch($Statement, '(==|!=|<=|>=)|(?<![+\-*/%<>=!])[+\-*/%<>]')
}

function Get-ShapeOtherOperands {
    param([string]$Statement, [string]$Self)
    $found = New-Object System.Collections.Generic.List[string]
    $skip = @{
        float = $true; int = $true; var = $true; bool = $true; double = $true; decimal = $true
        string = $true; void = $true; object = $true; return = $true; if = $true; else = $true
        new = $true; true = $true; false = $true; null = $true; const = $true
    }
    foreach ($m in [regex]::Matches($Statement, '(?<![\w.])([A-Za-z_][A-Za-z0-9_]*\.[A-Za-z_][A-Za-z0-9_]*)(?![\w.])')) {
        if ($m.Groups[1].Value -ne $Self) { $found.Add($m.Groups[1].Value) | Out-Null }
    }
    $masked = [regex]::Replace($Statement, '(?<![\w.])[A-Za-z_][A-Za-z0-9_]*\.[A-Za-z_][A-Za-z0-9_]*(?![\w.])', ' ')
    foreach ($m in [regex]::Matches($masked, '(?<![\w.])([A-Za-z_][A-Za-z0-9_]*)(?![\w])')) {
        $name = $m.Groups[1].Value
        if ($name -eq $Self -or $skip.ContainsKey($name)) { continue }
        $found.Add($name) | Out-Null
    }
    return $found
}

function Get-ShapeAssignLists {
    param($Statements)
    $map = @{}
    foreach ($statement in @($Statements)) {
        $assign = Get-ShapeAssignment -Statement $statement
        if (-not $assign) { continue }
        if (-not $map.ContainsKey($assign.Name)) { $map[$assign.Name] = New-Object System.Collections.Generic.List[string] }
        $map[$assign.Name].Add($assign.Rhs) | Out-Null
    }
    return $map
}

function Test-ShapeAssignUnchanged {
    param($BeforeMap, $AfterMap, [string]$Name)
    $before = @()
    $after = @()
    if ($BeforeMap.ContainsKey($Name)) { $before = @($BeforeMap[$Name]) }
    if ($AfterMap.ContainsKey($Name)) { $after = @($AfterMap[$Name]) }
    if ($before.Count -ne $after.Count) { return $false }
    for ($i = 0; $i -lt $before.Count; $i++) {
        if ($before[$i] -ne $after[$i]) { return $false }
    }
    return $true
}

function Get-ShapeIfConditions {
    param([string]$Body)
    $list = New-Object System.Collections.Generic.List[string]
    if ([string]::IsNullOrEmpty($Body)) { return $list }
    $i = 0
    while ($i -lt $Body.Length) {
        $slice = $Body.Substring($i)
        $m = [regex]::Match($slice, '(?<![\w.])if\s*\(')
        if (-not $m.Success) { break }
        $i = $i + $m.Index + $m.Length
        $depth = 1
        $sb = New-Object System.Text.StringBuilder
        while ($i -lt $Body.Length -and $depth -gt 0) {
            $ch = $Body[$i]
            if ($ch -eq '(') { $depth++ }
            elseif ($ch -eq ')') {
                $depth--
                if ($depth -eq 0) { $i++; break }
            }
            [void]$sb.Append($ch)
            $i++
        }
        $list.Add($sb.ToString()) | Out-Null
    }
    return $list
}

function Get-ShapeMemberTails {
    param([string]$Condition)
    $tails = New-Object System.Collections.Generic.List[string]
    if ([string]::IsNullOrEmpty($Condition)) { return $tails }
    foreach ($m in [regex]::Matches($Condition, '(?<![\w.])[A-Za-z_][A-Za-z0-9_]*\.([A-Za-z_][A-Za-z0-9_]*)(?![\w.])')) {
        $tails.Add($m.Groups[1].Value) | Out-Null
    }
    return $tails
}

function Test-ShapeConditionsHaveName {
    param($Conditions, [string]$Name)
    $pat = '(?<![\w])' + [regex]::Escape($Name) + '(?![\w])'
    foreach ($condition in @($Conditions)) {
        if ($condition -match $pat) { return $true }
    }
    return $false
}

function Test-ShapeDeclaresName {
    param([string]$Executable, [string]$Name)
    if ([string]::IsNullOrEmpty($Executable) -or [string]::IsNullOrEmpty($Name)) { return $false }
    $pat = '(?m)(?:^|[;{}])\s*(?:\[[^\]]+\]\s*)*(?:(?:public|private|protected|internal|static|const|readonly|volatile|new|partial|extern|unsafe|override|virtual|abstract|sealed)\s+)*[A-Za-z_][\w\.\?]*\s+' + [regex]::Escape($Name) + '\s*(=|;|,|\{)'
    return [regex]::IsMatch($Executable, $pat)
}

function Test-ShapeCompareReject {
    param([string]$BeforeBody, [string]$AfterBody)
    $beforeStatements = @(Split-ShapeStatements -Body $BeforeBody)
    $afterStatements = @(Split-ShapeStatements -Body $AfterBody)
    if ($beforeStatements.Count -ne $afterStatements.Count) { return $false }
    $beforeAssign = Get-ShapeAssignLists -Statements $beforeStatements
    $afterAssign = Get-ShapeAssignLists -Statements $afterStatements
    for ($i = 0; $i -lt $beforeStatements.Count; $i++) {
        $beforeOne = Get-ShapeAssignment -Statement $beforeStatements[$i]
        $afterOne = Get-ShapeAssignment -Statement $afterStatements[$i]
        if (-not $beforeOne -or -not $afterOne) { continue }
        if ($beforeOne.Name -ne $afterOne.Name) { continue }
        if ($beforeOne.Rhs -eq $afterOne.Rhs) { continue }
        $name = $afterOne.Name
        for ($j = $i + 1; $j -lt $afterStatements.Count; $j++) {
            if (-not (Test-ShapeOperatorStatement -Statement $afterStatements[$j] -Name $name)) { continue }
            if ($beforeStatements[$j].Trim() -ne $afterStatements[$j].Trim()) { continue }
            foreach ($operand in @(Get-ShapeOtherOperands -Statement $afterStatements[$j] -Self $name)) {
                if (Test-ShapeAssignUnchanged -BeforeMap $beforeAssign -AfterMap $afterAssign -Name $operand) { return $true }
            }
        }
    }
    return $false
}

function Test-ShapeConditionReject {
    param([string]$BeforeBody, [string]$AfterBody, [string]$BeforeFile, [string]$AfterFile)
    $beforeIfs = @(Get-ShapeIfConditions -Body $BeforeBody)
    $afterIfs = @(Get-ShapeIfConditions -Body $AfterBody)
    $seen = @{}
    foreach ($condition in $beforeIfs) {
        foreach ($tail in @(Get-ShapeMemberTails -Condition $condition)) {
            if ($seen.ContainsKey($tail)) { continue }
            $seen[$tail] = $true
            if (Test-ShapeConditionsHaveName -Conditions $afterIfs -Name $tail) { continue }
            $declaredBefore = Test-ShapeDeclaresName -Executable $BeforeFile -Name $tail
            $declaredAfter = Test-ShapeDeclaresName -Executable $AfterFile -Name $tail
            if ($declaredBefore -and -not $declaredAfter) { continue }
            return $true
        }
    }
    return $false
}

function Test-ShapeRejectWrite {
    param([string]$FilePath, [string]$Before, [string]$After)
    if (-not (Test-ShapeRejectWorktreePath -FilePath $FilePath)) { return $null }
    if (-not (Test-BusinessSourcePath -FilePath $FilePath)) { return $null }
    $beforeText = Get-ShapeExecutableText -Text $Before
    $afterText = Get-ShapeExecutableText -Text $After
    if ($beforeText -eq $afterText) { return $null }
    $beforeMethods = @(Get-ShapeMethods -Executable $beforeText)
    $afterMethods = @(Get-ShapeMethods -Executable $afterText)
    $afterBySig = @{}
    foreach ($method in $afterMethods) {
        if (-not $afterBySig.ContainsKey($method.Sig)) { $afterBySig[$method.Sig] = New-Object System.Collections.Generic.List[object] }
        $afterBySig[$method.Sig].Add($method) | Out-Null
    }
    $beforeBySig = @{}
    foreach ($method in $beforeMethods) {
        if (-not $beforeBySig.ContainsKey($method.Sig)) { $beforeBySig[$method.Sig] = New-Object System.Collections.Generic.List[object] }
        $beforeBySig[$method.Sig].Add($method) | Out-Null
    }
    foreach ($sig in @($beforeBySig.Keys)) {
        if (-not $afterBySig.ContainsKey($sig)) { continue }
        if ($beforeBySig[$sig].Count -ne 1 -or $afterBySig[$sig].Count -ne 1) { continue }
        $beforeBody = [string]$beforeBySig[$sig][0].Body
        $afterBody = [string]$afterBySig[$sig][0].Body
        if (Test-ShapeCompareReject -BeforeBody $beforeBody -AfterBody $afterBody) { return $script:ShapeRejectCompareMessage }
        if (Test-ShapeConditionReject -BeforeBody $beforeBody -AfterBody $afterBody -BeforeFile $beforeText -AfterFile $afterText) { return $script:ShapeRejectConditionMessage }
    }
    return $null
}

function Get-ShapeAfterText {
    param([string]$Before, $ToolInput)
    if ($null -eq $ToolInput) { return $null }
    foreach ($key in @('contents', 'content')) {
        $prop = $ToolInput.PSObject.Properties[$key]
        if ($prop -and $null -ne $prop.Value) { return [string]$prop.Value }
    }
    $oldProp = $ToolInput.PSObject.Properties['old_string']
    $newProp = $ToolInput.PSObject.Properties['new_string']
    if (-not $oldProp -or -not $newProp) { return $null }
    $old = [string]$oldProp.Value
    $new = [string]$newProp.Value
    if ([string]::IsNullOrEmpty($old)) { return $null }
    $idx = $Before.IndexOf($old)
    if ($idx -lt 0) { return $null }
    $replaceAll = $false
    $allProp = $ToolInput.PSObject.Properties['replace_all']
    if ($allProp -and $allProp.Value -eq $true) { $replaceAll = $true }
    if ($replaceAll) { return $Before.Replace($old, $new) }
    return $Before.Remove($idx, $old.Length).Insert($idx, $new)
}

function Get-ShapeRejectFromToolInput {
    param([string]$FilePath, $ToolInput)
    if (-not (Test-ShapeRejectWorktreePath -FilePath $FilePath)) { return $null }
    if (-not (Test-BusinessSourcePath -FilePath $FilePath)) { return $null }
    $before = ''
    if (Test-Path -LiteralPath $FilePath) {
        try { $before = [System.IO.File]::ReadAllText($FilePath) } catch { return $null }
    }
    $after = Get-ShapeAfterText -Before $before -ToolInput $ToolInput
    if ($null -eq $after) { return $null }
    return Test-ShapeRejectWrite -FilePath $FilePath -Before $before -After $after
}
