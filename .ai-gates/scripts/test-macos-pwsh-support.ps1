# Focused checks for the PowerShell 7 macOS/Linux launcher.
# Windows PowerShell 5.1 runs the in-process cases. Git Bash, when present, runs the POSIX linker and shim.
# Git Bash is not a macOS run. A passing result here does not mean a Mac client invoked the hooks.
$ErrorActionPreference = 'Stop'
$failed = 0
$skipped = 0
$scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$packRoot = Split-Path -Parent $scriptDir
$repoRoot = Split-Path -Parent $packRoot
$utf8 = New-Object System.Text.UTF8Encoding $false

function Assert-Mac {
    param([string]$Name, [bool]$Ok, [string]$Detail)
    if ($Ok) { Write-Host "PASS $Name" }
    else { Write-Host "FAIL $Name $Detail"; $script:failed++ }
}

function Assert-LeafChain {
    param([string]$Path, [string[]]$Names)
    $cur = $Path
    for ($i = $Names.Length - 1; $i -ge 0; $i--) {
        $leaf = [IO.Path]::GetFileName($cur)
        if ($leaf -ne $Names[$i]) { return $false }
        $cur = [IO.Path]::GetDirectoryName($cur)
    }
    return $true
}

function Write-Utf8 {
    param([string]$Path, [string]$Text)
    $parent = Split-Path -Parent $Path
    if (-not (Test-Path -LiteralPath $parent)) { New-Item -ItemType Directory -Path $parent -Force | Out-Null }
    [System.IO.File]::WriteAllText($Path, $Text, $utf8)
}

function Write-Lf {
    param([string]$Path, [string]$Text)
    $Text = $Text -replace "`r`n", "`n" -replace "`r", "`n"
    Write-Utf8 $Path $Text
}

function Remove-FixtureTree {
    param([string]$Root)
    if (-not (Test-Path -LiteralPath $Root)) { return }
    $items = @(Get-ChildItem -LiteralPath $Root -Force -Recurse -ErrorAction SilentlyContinue | Where-Object {
        $_.Attributes -band [IO.FileAttributes]::ReparsePoint
    })
    foreach ($item in ($items | Sort-Object { $_.FullName.Length } -Descending)) {
        try { $item.Delete() } catch { }
    }
    Remove-Item -LiteralPath $Root -Recurse -Force -ErrorAction SilentlyContinue
}

function New-MiniGates {
    param([string]$Root, [string]$HooksText)
    $central = Join-Path $Root '.ai-gates'
    foreach ($dir in @('skills', 'hooks', 'scripts', 'rules', 'codex', 'claude', 'claude\agents')) {
        New-Item -ItemType Directory -Path (Join-Path $central $dir) -Force | Out-Null
    }
    Write-Utf8 (Join-Path $central 'skills\CORE.md') "# core`n"
    Write-Utf8 (Join-Path $central 'hooks.json') $HooksText
    Write-Utf8 (Join-Path $central 'codex\hooks.json') $HooksText
    Write-Utf8 (Join-Path $central 'codex\config.toml') "central-config`n"
    Write-Utf8 (Join-Path $central 'claude\settings.json') $HooksText
    Write-Utf8 (Join-Path $central 'claude\mcp.json') "{`n  `"mcpServers`": {}`n}`n"
    Write-Utf8 (Join-Path $central 'claude\agents\placeholder.md') "agent`n"
}

. (Join-Path $packRoot 'hooks\host-runtime.ps1')
. (Join-Path $scriptDir 'check-hooks-policy.ps1')

$savedUserProfile = $env:USERPROFILE
$savedHome = $env:HOME
$savedUnityLog = $env:AI_GATES_UNITY_EDITOR_LOG
$savedPwsh = $env:AI_GATES_PWSH
$fx = Join-Path (Join-Path $packRoot 'tmp') ('mac-support-fx-' + [Guid]::NewGuid().ToString('N'))
try {
    Remove-FixtureTree $fx
    New-Item -ItemType Directory -Path $fx -Force | Out-Null
    $hanExample = ([string][char]0x793A) + [char]0x4F8B
    $hanSpace = ([string][char]0x7A7A) + ' ' + [char]0x683C
    $sampleHome = Join-Path $fx $hanExample
    $sampleLocal = Join-Path $fx 'Local'

    $segments = @(Split-AiGatesRelativeSegments '.cursor\projects')
    Assert-Mac 'backslash child splits into cursor and projects' ($segments.Count -eq 2 -and $segments[0] -eq '.cursor' -and $segments[1] -eq 'projects') ($segments -join ',')
    $slashSegments = @(Split-AiGatesRelativeSegments '.cursor/projects')
    Assert-Mac 'slash child splits the same way' ($slashSegments.Count -eq 2 -and $slashSegments[0] -eq '.cursor' -and $slashSegments[1] -eq 'projects') ($slashSegments -join ',')
    $joinedA = Join-AiGatesPath $sampleHome '.cursor\projects'
    $joinedB = Join-AiGatesPath $sampleHome '.cursor' 'projects'
    Assert-Mac 'joined cursor projects path matches either spelling' ($joinedA -eq $joinedB) "a=$joinedA b=$joinedB"

    Remove-Item Env:AI_GATES_UNITY_EDITOR_LOG -ErrorAction SilentlyContinue
    $macLog = Get-AiGatesUnityEditorLogPath -Platform macos -HomeDirectory $sampleHome
    Assert-Mac 'macos unity log uses Library Logs Unity Editor.log' (Assert-LeafChain $macLog @($hanExample, 'Library', 'Logs', 'Unity', 'Editor.log')) $macLog
    $winLog = Get-AiGatesUnityEditorLogPath -Platform windows -LocalAppData $sampleLocal
    Assert-Mac 'windows unity log stays under LocalAppData' (Assert-LeafChain $winLog @('Local', 'Unity', 'Editor', 'Editor.log')) $winLog
    $linuxLog = Get-AiGatesUnityEditorLogPath -Platform linux -HomeDirectory '/home/a' -LocalAppData '/tmp'
    Assert-Mac 'linux unity log is unsupported' ([string]::IsNullOrWhiteSpace([string]$linuxLog)) "value=$linuxLog"
    $env:AI_GATES_UNITY_EDITOR_LOG = Join-Path $fx 'from-env.log'
    $explicitLog = Join-Path $fx 'from-arg.log'
    $fromArg = Get-AiGatesUnityEditorLogPath -ExplicitPath $explicitLog -Platform macos -HomeDirectory $sampleHome
    Assert-Mac 'explicit unity log beats env and platform' ($fromArg -eq $explicitLog) $fromArg
    $fromEnv = Get-AiGatesUnityEditorLogPath -Platform windows -LocalAppData $sampleLocal
    Assert-Mac 'env unity log beats platform default' ($fromEnv -eq $env:AI_GATES_UNITY_EDITOR_LOG) $fromEnv
    Remove-Item Env:AI_GATES_UNITY_EDITOR_LOG -ErrorAction SilentlyContinue
    if (-not [string]::IsNullOrWhiteSpace([string]$env:LOCALAPPDATA)) {
        $auto = Get-AiGatesUnityEditorLogPath
        $classic = Join-AiGatesPath $env:LOCALAPPDATA 'Unity' 'Editor' 'Editor.log'
        Assert-Mac 'this windows host default matches LocalAppData Editor.log' ($auto -eq $classic) "auto=$auto classic=$classic"
    }

    $canonicalHooks = [System.IO.File]::ReadAllText((Join-Path $packRoot 'hooks.json'), $utf8)
    $generatedHooks = Convert-AiGatesHookCommandText $canonicalHooks
    Assert-Mac 'canonical cursor hooks stay powershell' ($canonicalHooks.Contains('powershell -NoProfile -ExecutionPolicy Bypass -File .cursor/hooks/pre-shell-gate.ps1')) 'missing original command'
    Assert-Mac 'generated cursor hooks call the shim' ($generatedHooks.Contains('/bin/sh .ai-gates/hooks/invoke-pwsh.sh .cursor/hooks/pre-shell-gate.ps1') -and $generatedHooks -notmatch 'powershell(\.exe)? -NoProfile') $generatedHooks
    $parsed = $generatedHooks | ConvertFrom-Json
    $failClosed = @()
    foreach ($ev in $parsed.hooks.PSObject.Properties) {
        foreach ($entry in @($ev.Value)) { if ([bool]$entry.failClosed) { $failClosed += $ev.Name } }
    }
    Assert-Mac 'generated cursor hooks keep failClosed false' ($failClosed.Count -eq 0) ($failClosed -join ',')

    $spacedScript = 'dir/my hook ' + $hanExample + '.ps1'
    $spaceText = '{"notes":"keep this powershell word","hooks":{"sessionStart":[{"command":"powershell -NoProfile -ExecutionPolicy Bypass -File \"' + $spacedScript + '\","failClosed":false,"timeout":10}]}}'
    $spaceOut = Convert-AiGatesHookCommandText $spaceText
    Assert-Mac 'notes text is not treated as a launcher' ($spaceOut.Contains('keep this powershell word')) $spaceOut
    Assert-Mac 'spaced non-ascii script path stays quoted' ($spaceOut.Contains('/bin/sh .ai-gates/hooks/invoke-pwsh.sh \"' + $spacedScript + '\"')) $spaceOut

    $fake = Join-Path $fx 'fake-pwsh.cmd'
    Write-Utf8 $fake "@echo off`r`n"
    $env:AI_GATES_PWSH = $fake
    $present = Get-HooksRuntimeStatus -Platform unix -CommandStartsWithPowershell $false -CommandUsesPwsh $true
    Assert-Mac 'unix shim command with pwsh is unix_pwsh and not wired' ($present.Code -eq 'unix_pwsh' -and $present.Interpreter -and -not $present.Wired) "code=$($present.Code) wired=$($present.Wired)"
    $wrong = Get-HooksRuntimeStatus -Platform unix -CommandStartsWithPowershell $true -CommandUsesPwsh $false
    Assert-Mac 'powershell command stays unwired even when pwsh exists' ($wrong.Code -eq 'hooks_command_is_powershell' -and -not $wrong.Wired -and $wrong.Interpreter) "code=$($wrong.Code) interpreter=$($wrong.Interpreter)"
    $env:AI_GATES_PWSH = Join-Path $fx 'missing-pwsh'
    $missing = Get-HooksRuntimeStatus -Platform unix -CommandStartsWithPowershell $false -CommandUsesPwsh $true
    Assert-Mac 'unavailable configured pwsh is hooks_not_wired_no_pwsh' ($missing.Code -eq 'hooks_not_wired_no_pwsh' -and -not $missing.Wired -and -not $missing.Interpreter) "code=$($missing.Code)"
    Remove-Item Env:AI_GATES_PWSH -ErrorAction SilentlyContinue

    $policyRoot = Join-Path $fx 'policy'
    New-Item -ItemType Directory -Path (Join-Path $policyRoot '.cursor') -Force | Out-Null
    $policyHooks = Join-Path $policyRoot '.cursor\hooks.json'
    Write-Utf8 $policyHooks '{"hooks":{"sessionStart":[{"command":"powershell -NoProfile -ExecutionPolicy Bypass -File .cursor/hooks/check-hooks-drift.ps1","failClosed":false,"timeout":15}]}}'
    $env:AI_GATES_PWSH = $fake
    $policy = Get-HooksPolicyReport -RepoRoot $policyRoot -Platform unix
    Assert-Mac 'policy names powershell command as not a pwsh launch' ($policy.Runtime.Code -eq 'hooks_command_is_powershell' -and -not $policy.Runtime.Wired) "code=$($policy.Runtime.Code)"
    $policyIssue = ($policy.Issues -join "`n")
    Assert-Mac 'policy issue text does not call that state wired' ($policyIssue -match 'hooks_command_is_powershell' -and $policyIssue -notmatch 'Wired=true') $policyIssue
    Write-Utf8 $policyHooks '{'
    $bad = Get-HooksPolicyReport -RepoRoot $policyRoot -Platform unix
    Assert-Mac 'malformed hooks.json does not throw' ($null -ne $bad -and $bad.Runtime.Code) "code=$($bad.Runtime.Code)"
    Remove-Item Env:AI_GATES_PWSH -ErrorAction SilentlyContinue

    $fixtureHome = Join-Path $fx 'home'
    $env:USERPROFILE = $fixtureHome
    $env:HOME = $fixtureHome
    $sub = Join-AiGatesPath $fixtureHome '.cursor' 'projects' 'proj' 'agent-transcripts' 'parent-1' 'subagents'
    New-Item -ItemType Directory -Path $sub -Force | Out-Null
    Write-Utf8 (Join-AiGatesPath $sub 'child-9.jsonl') "{}"
    . (Join-Path $packRoot 'hooks\gate-decision.ps1')
    $parentId = Resolve-UniqueParentConversationId -ChildId 'child-9'
    Assert-Mac 'parent transcript resolves under the home cursor projects tree' ($parentId -eq 'parent-1') "id=$parentId"
    Assert-Mac 'force push stays denied' ([bool](Test-DangerousGitCommand -CommandText 'git push --force')) ''
    Assert-Mac 'status stays allowed by the dangerous-git rule' (-not (Test-DangerousGitCommand -CommandText 'git status')) ''
    $parse = Get-WriteGateVerdict -HostName cursor -Paths @('Assets/Foo.cs') -ParseFailed $true -OwnPm Fresh
    Assert-Mac 'malformed write still fail-opens' ($parse.Allow -and $parse.Detail -eq 'parse_failed_fail_open') $parse.Detail

    # Shared fixture for the Windows hardlink block and the unix-mode / bash linker blocks below. Defining it only inside the Windows branch left it empty on Linux.
    $sample = "{`"command`":`"powershell -NoProfile -ExecutionPolicy Bypass -File .cursor/hooks/pre-shell-gate.ps1`",`"failClosed`":false}`n"

    if (Test-AiGatesWindowsHost) {
        $canon = Join-Path $fx 'canon-hooks.json'
        $dest = Join-Path $fx 'dest-hooks.json'
        Write-Utf8 $canon $sample
        $canonBefore = [System.IO.File]::ReadAllBytes($canon)
        New-Item -ItemType HardLink -Path $dest -Target $canon | Out-Null
        $sync = Sync-AiGatesGeneratedHookFile -CanonicalPath $canon -DestinationPath $dest
        $canonAfter = [System.IO.File]::ReadAllBytes($canon)
        $destText = [System.IO.File]::ReadAllText($dest, $utf8)
        Assert-Mac 'hardlink replace does not edit the canonical bytes' (Test-AiGatesSameBytes -Left $canonBefore -Right $canonAfter) "status=$($sync.Status)"
        Assert-Mac 'hardlink destination now calls the shim' ($sync.Status -eq 'written' -and $destText.Contains('/bin/sh .ai-gates/hooks/invoke-pwsh.sh .cursor/hooks/pre-shell-gate.ps1')) $destText
        $again = Sync-AiGatesGeneratedHookFile -CanonicalPath $canon -DestinationPath $dest
        Assert-Mac 'second generate is unchanged' ($again.Status -eq 'unchanged') $again.Status
        $custom = $destText + "custom`n"
        Write-Utf8 $dest $custom
        $conflict = Sync-AiGatesGeneratedHookFile -CanonicalPath $canon -DestinationPath $dest
        $kept = [System.IO.File]::ReadAllText($dest, $utf8)
        Assert-Mac 'custom hook file is kept' ($conflict.Status -eq 'conflict' -and $kept -eq $custom) "status=$($conflict.Status)"
    } else {
        Write-Host 'SKIP Windows hardlink replacement checks: this host is not Windows.'
        $skipped++
    }

    $hostExe = (Get-Process -Id $PID).Path
    $linkScript = Join-Path $packRoot 'link-platform.ps1'
    if (Test-AiGatesWindowsHost) {
        $winFx = Join-Path $fx 'win'
        New-MiniGates -Root $winFx -HooksText $sample
        & $hostExe -NoProfile -ExecutionPolicy Bypass -File $linkScript -RepoRoot $winFx -PlatformHookCommands windows
        Assert-Mac 'windows linker exits 0' ($LASTEXITCODE -eq 0) "exit=$LASTEXITCODE"
        $winHooks = Get-Item -LiteralPath (Join-Path $winFx '.cursor\hooks.json') -Force
        $winLinked = [bool]($winHooks.LinkType -eq 'HardLink' -or ($winHooks.Attributes -band [IO.FileAttributes]::ReparsePoint))
        $winBody = [System.IO.File]::ReadAllText($winHooks.FullName, $utf8)
        $winCanon = [System.IO.File]::ReadAllText((Join-Path $winFx '.ai-gates\hooks.json'), $utf8)
        Assert-Mac 'windows hooks.json stays a link to the powershell file' ($winLinked -and $winBody -eq $winCanon -and $winCanon.Contains('powershell -NoProfile')) "link=$($winHooks.LinkType) body=$winBody"
    } else {
        Write-Host 'SKIP Windows linker checks: this host is not Windows.'
        $skipped++
    }

    $unixFx = Join-Path $fx $hanSpace
    New-MiniGates -Root $unixFx -HooksText $sample
    & $hostExe -NoProfile -ExecutionPolicy Bypass -File $linkScript -RepoRoot $unixFx -PlatformHookCommands unix
    Assert-Mac 'unix-mode linker exits 0 on a spaced path' ($LASTEXITCODE -eq 0) "exit=$LASTEXITCODE"
    $unixBody = [System.IO.File]::ReadAllText((Join-Path $unixFx '.cursor\hooks.json'), $utf8)
    $unixCanon = [System.IO.File]::ReadAllText((Join-Path $unixFx '.ai-gates\hooks.json'), $utf8)
    $unixItem = Get-Item -LiteralPath (Join-Path $unixFx '.cursor\hooks.json') -Force
    Assert-Mac 'unix-mode cursor hooks are a generated file' ($unixBody.Contains('/bin/sh .ai-gates/hooks/invoke-pwsh.sh') -and $unixCanon.Contains('powershell -NoProfile') -and -not ($unixItem.Attributes -band [IO.FileAttributes]::ReparsePoint)) $unixBody
    $claudeBody = [System.IO.File]::ReadAllText((Join-Path $unixFx '.claude\settings.json'), $utf8)
    Assert-Mac 'unix-mode claude settings are generated' ($claudeBody.Contains('invoke-pwsh.sh') -and $unixCanon.Contains('powershell -NoProfile')) $claudeBody
    $codexPrivate = Join-Path $unixFx '.codex\private-note.txt'
    Write-Utf8 $codexPrivate 'keep private configuration'
    & $hostExe -NoProfile -ExecutionPolicy Bypass -File $linkScript -RepoRoot $unixFx -PlatformHookCommands unix
    Assert-Mac 'unix-mode linker is idempotent' ($LASTEXITCODE -eq 0) "exit=$LASTEXITCODE"
    Assert-Mac 'unix-mode relink preserves unrelated codex files' ((Test-Path -LiteralPath $codexPrivate) -and [IO.File]::ReadAllText($codexPrivate) -eq 'keep private configuration') $codexPrivate
    # SessionStart drift checks must read this generated layout as healthy and still catch hand edits.
    Assert-Mac 'drift check accepts generated cursor hooks' (Test-AiGatesHookFileCurrent -Path (Join-Path $unixFx '.cursor\hooks.json') -CanonicalPath (Join-Path $unixFx '.ai-gates\hooks.json')) ''
    Assert-Mac 'drift check accepts generated claude settings' (Test-AiGatesHookFileCurrent -Path (Join-Path $unixFx '.claude\settings.json') -CanonicalPath (Join-Path $unixFx '.ai-gates\claude\settings.json')) ''
    $codexIssues = @(Get-AiGatesCodexLayoutIssues -RepoRoot $unixFx)
    if (Test-AiGatesWindowsHost) {
        Assert-Mac 'windows drift check still reports a real .codex dir' ($codexIssues.Count -eq 1 -and $codexIssues[0] -match 'real dir') ($codexIssues -join '; ')
    } else {
        Assert-Mac 'drift check accepts the unix .codex layout' ($codexIssues.Count -eq 0) ($codexIssues -join '; ')
        $codexHooks = Join-Path $unixFx '.codex\hooks.json'
        $codexHooksBefore = [System.IO.File]::ReadAllBytes($codexHooks)
        Write-Utf8 $codexHooks '{"hooks":{}}'
        $tampered = @(Get-AiGatesCodexLayoutIssues -RepoRoot $unixFx)
        [System.IO.File]::WriteAllBytes($codexHooks, $codexHooksBefore)
        Assert-Mac 'drift check flags an edited .codex/hooks.json' ($tampered.Count -eq 1 -and $tampered[0] -match 'hooks\.json') ($tampered -join '; ')
    }
    $marked = $unixBody.TrimEnd() + ",`"custom`":true}`n"
    Write-Utf8 (Join-Path $unixFx '.cursor\hooks.json') $marked
    & $hostExe -NoProfile -ExecutionPolicy Bypass -File $linkScript -RepoRoot $unixFx -PlatformHookCommands unix
    $afterCustom = [System.IO.File]::ReadAllText((Join-Path $unixFx '.cursor\hooks.json'), $utf8)
    Assert-Mac 'unix-mode linker refuses a custom hooks file' ($LASTEXITCODE -eq 1 -and $afterCustom -eq $marked) "exit=$LASTEXITCODE body=$afterCustom"
    Assert-Mac 'drift check flags an edited generated hooks file' (-not (Test-AiGatesHookFileCurrent -Path (Join-Path $unixFx '.cursor\hooks.json') -CanonicalPath (Join-Path $unixFx '.ai-gates\hooks.json'))) ''

    $bash = $null
    foreach ($candidate in @($env:AI_GATES_BASH, 'D:\Program Files\Git\bin\bash.exe', 'C:\Program Files\Git\bin\bash.exe')) {
        if ($candidate -and (Test-Path -LiteralPath $candidate)) { $bash = $candidate; break }
    }
    if (-not $bash) {
        $cmd = Get-Command bash -ErrorAction SilentlyContinue
        if ($cmd) { $bash = $cmd.Source }
    }
    if (-not $bash) {
        if (Test-AiGatesWindowsHost) {
            Write-Host 'SKIP POSIX shell checks: Bash is not installed on this Windows host.'
            $skipped++
        } else {
            Assert-Mac 'unix shell bash is available' $false 'bash not found'
        }
    } else {
        Write-Host "UNIX_SHELL bash=$bash"
        $bashFx = Join-Path $fx 'bash'
        New-Item -ItemType Directory -Path $bashFx -Force | Out-Null
        $compareSh = Join-Path $bashFx 'compare.sh'
        $shimSh = Join-Path $bashFx 'shim.sh'
        $fakeSh = Join-Path $bashFx 'fake-pwsh.sh'
        $linkSh = Join-Path $packRoot 'link-platform.sh'
        $realShim = Join-Path $packRoot 'hooks\invoke-pwsh.sh'
        Write-Lf $compareSh @'
#!/usr/bin/env bash
set -eu
posix_path() {
  if command -v cygpath >/dev/null 2>&1; then
    cygpath -u "$1"
  else
    printf '%s' "$1"
  fi
}
src=$(posix_path "$1")
out=$(posix_path "$2")
link=$(posix_path "$3")
bash --noprofile --norc "$link" --print-hook-text "$src" > "$out"
'@
        Write-Lf $fakeSh @'
#!/bin/sh
printf '%s\n' "$@" > "$AI_GATES_FAKE_LOG"
exit 0
'@
        Write-Lf $shimSh @'
#!/usr/bin/env bash
set -eu
posix_path() {
  if command -v cygpath >/dev/null 2>&1; then
    cygpath -u "$1"
  else
    printf '%s' "$1"
  fi
}
shim=$(posix_path "$1")
log=$(posix_path "$2")
script=$(posix_path "$3")
fake=$(posix_path "$4")
chmod +x "$fake" "$shim"
export AI_GATES_PWSH="$fake"
export AI_GATES_FAKE_LOG="$log"
/bin/sh "$shim" "$script" -Extra
'@
        $sources = @(
            (Join-Path $packRoot 'hooks.json'),
            (Join-Path $packRoot 'claude\settings.json'),
            (Join-Path $packRoot 'codex\hooks.json')
        )
        $spaceFile = Join-Path $bashFx 'space.json'
        Write-Utf8 $spaceFile ($spaceText + "`n")
        $sources += $spaceFile
        $bomFile = Join-Path $bashFx 'bom.json'
        [IO.File]::WriteAllText($bomFile, ($spaceText + "`n"), (New-Object Text.UTF8Encoding $true))
        $sources += $bomFile
        foreach ($src in $sources) {
            $out = Join-Path $bashFx (([IO.Path]::GetFileName($src)) + '.out')
            $psi = New-Object System.Diagnostics.ProcessStartInfo
            $psi.FileName = $bash
            $psi.Arguments = "--noprofile --norc `"$compareSh`" `"$src`" `"$out`" `"$linkSh`""
            $psi.UseShellExecute = $false
            $psi.RedirectStandardOutput = $true
            $psi.RedirectStandardError = $true
            $psi.CreateNoWindow = $true
            $proc = [Diagnostics.Process]::Start($psi)
            $stdout = $proc.StandardOutput.ReadToEnd()
            $stderr = $proc.StandardError.ReadToEnd()
            $proc.WaitForExit()
            $psBytes = $utf8.GetBytes((Convert-AiGatesHookCommandText ([System.IO.File]::ReadAllText($src, $utf8))))
            $bashBytes = @()
            if (Test-Path -LiteralPath $out) { $bashBytes = [System.IO.File]::ReadAllBytes($out) }
            $sameBytes = (Test-AiGatesSameBytes -Left $psBytes -Right $bashBytes)
            Assert-Mac ("bash generator matches powershell for " + [IO.Path]::GetFileName($src)) ($proc.ExitCode -eq 0 -and $sameBytes) "exit=$($proc.ExitCode) ps=$($psBytes.Length) bash=$($bashBytes.Length) stderr=$stderr stdout=$stdout"
        }
        $scriptWithSpace = Join-Path $bashFx (Join-Path ('dir ' + $hanExample) 'hook.ps1')
        New-Item -ItemType Directory -Path (Split-Path -Parent $scriptWithSpace) -Force | Out-Null
        Write-Utf8 $scriptWithSpace "Write-Output 'not-run'`n"
        $log = Join-Path $bashFx 'fake-log.txt'
        $psi2 = New-Object System.Diagnostics.ProcessStartInfo
        $psi2.FileName = $bash
        $psi2.Arguments = "--noprofile --norc `"$shimSh`" `"$realShim`" `"$log`" `"$scriptWithSpace`" `"$fakeSh`""
        $psi2.UseShellExecute = $false
        $psi2.RedirectStandardOutput = $true
        $psi2.RedirectStandardError = $true
        $psi2.CreateNoWindow = $true
        $proc2 = [Diagnostics.Process]::Start($psi2)
        $stderr2 = $proc2.StandardError.ReadToEnd()
        $proc2.StandardOutput.ReadToEnd() | Out-Null
        $proc2.WaitForExit()
        $logged = ''
        if (Test-Path -LiteralPath $log) { $logged = [System.IO.File]::ReadAllText($log, $utf8) }
        Assert-Mac 'shim execs AI_GATES_PWSH with the spaced script path' ($proc2.ExitCode -eq 0 -and $logged.Contains('-File') -and $logged.Contains($hanExample) -and $logged.Contains('hook.ps1') -and $logged.Contains('-Extra')) "exit=$($proc2.ExitCode) log=$logged stderr=$stderr2"
        $missingSh = Join-Path $bashFx 'missing.sh'
        Write-Lf $missingSh @'
#!/usr/bin/env bash
set +e
posix_path() {
  if command -v cygpath >/dev/null 2>&1; then
    cygpath -u "$1"
  else
    printf '%s' "$1"
  fi
}
shim=$(posix_path "$1")
err=$(posix_path "$2")
chmod +x "$shim"
AI_GATES_PWSH=/no-such-ai-gates-pwsh /bin/sh "$shim" foo.ps1 >"$err" 2>&1
printf '%s' "$?"
'@
        $errFile = Join-Path $bashFx 'missing-err.txt'
        $psi3 = New-Object System.Diagnostics.ProcessStartInfo
        $psi3.FileName = $bash
        $psi3.Arguments = "--noprofile --norc `"$missingSh`" `"$realShim`" `"$errFile`""
        $psi3.UseShellExecute = $false
        $psi3.RedirectStandardOutput = $true
        $psi3.RedirectStandardError = $true
        $psi3.CreateNoWindow = $true
        $proc3 = [Diagnostics.Process]::Start($psi3)
        $codeText = $proc3.StandardOutput.ReadToEnd()
        $proc3.StandardError.ReadToEnd() | Out-Null
        $proc3.WaitForExit()
        $errText = ''
        if (Test-Path -LiteralPath $errFile) { $errText = [System.IO.File]::ReadAllText($errFile, $utf8) }
        Assert-Mac 'unavailable configured pwsh exits 127 and says unwired' ($codeText.Trim() -eq '127' -and $errText -match 'unwired') "code=$codeText err=$errText"

        $linkFx = Join-Path $fx ('bash-link ' + $hanExample)
        New-MiniGates -Root $linkFx -HooksText $sample
        $linkRun = Join-Path $bashFx 'link-run.sh'
        Write-Lf $linkRun @'
#!/usr/bin/env bash
set -eu
posix_path() {
  if command -v cygpath >/dev/null 2>&1; then
    cygpath -u "$1"
  else
    printf '%s' "$1"
  fi
}
root=$(posix_path "$1")
link=$(posix_path "$2")
case "$(uname -s)" in
  MINGW*|MSYS*)
    export MSYS="${MSYS:+$MSYS }winsymlinks:nativestrict"
    if ! ln -s . "$root/.native-symlink-probe"; then
      echo "MSYS native symlink creation is not permitted" >&2
      exit 77
    fi
    rm "$root/.native-symlink-probe"
    ;;
esac
bash --noprofile --norc "$link" --repo-root "$root"
'@
        $psi4 = New-Object System.Diagnostics.ProcessStartInfo
        $psi4.FileName = $bash
        $psi4.Arguments = "--noprofile --norc `"$linkRun`" `"$linkFx`" `"$linkSh`""
        $psi4.UseShellExecute = $false
        $psi4.RedirectStandardOutput = $true
        $psi4.RedirectStandardError = $true
        $psi4.CreateNoWindow = $true
        $proc4 = [Diagnostics.Process]::Start($psi4)
        $linkOut = $proc4.StandardOutput.ReadToEnd()
        $linkErr = $proc4.StandardError.ReadToEnd()
        $proc4.WaitForExit()
        if ($proc4.ExitCode -eq 77 -and (Test-AiGatesWindowsHost)) {
            Write-Host "SKIP POSIX linker lifecycle: native MSYS symlinks unavailable. $linkErr"
            $skipped++
        } else {
        $linkedHooks = Join-Path $linkFx '.cursor\hooks.json'
        $linkedText = ''
        if (Test-Path -LiteralPath $linkedHooks) { $linkedText = [System.IO.File]::ReadAllText($linkedHooks, $utf8) }
        $centralStill = [System.IO.File]::ReadAllText((Join-Path $linkFx '.ai-gates\hooks.json'), $utf8)
        Assert-Mac 'bash linker writes shim commands without editing canonical' ($proc4.ExitCode -eq 0 -and $linkedText.Contains('invoke-pwsh.sh') -and $centralStill.Contains('powershell -NoProfile')) "exit=$($proc4.ExitCode) stderr=$linkErr stdout=$linkOut body=$linkedText"
        # The bash and PowerShell generators must agree byte for byte, or drift checks misfire on unix.
        Assert-Mac 'drift check accepts bash-generated cursor hooks' (Test-AiGatesHookFileCurrent -Path $linkedHooks -CanonicalPath (Join-Path $linkFx '.ai-gates\hooks.json')) $linkedText
        $psi5 = New-Object System.Diagnostics.ProcessStartInfo
        $psi5.FileName = $bash
        $psi5.Arguments = $psi4.Arguments
        $psi5.UseShellExecute = $false
        $psi5.RedirectStandardOutput = $true
        $psi5.RedirectStandardError = $true
        $psi5.CreateNoWindow = $true
        $proc5 = [Diagnostics.Process]::Start($psi5)
        $repeatOut = $proc5.StandardOutput.ReadToEnd()
        $repeatErr = $proc5.StandardError.ReadToEnd()
        $proc5.WaitForExit()
        Assert-Mac 'bash linker second run exits 0' ($proc5.ExitCode -eq 0) "exit=$($proc5.ExitCode) stdout=$repeatOut stderr=$repeatErr"
        $customLink = $linkedText.TrimEnd() + "`n"
        if ($customLink -notmatch 'custom-bash') { $customLink = $linkedText + "custom-bash`n" }
        Write-Utf8 $linkedHooks $customLink
        $psi6 = New-Object System.Diagnostics.ProcessStartInfo
        $psi6.FileName = $bash
        $psi6.Arguments = $psi4.Arguments
        $psi6.UseShellExecute = $false
        $psi6.RedirectStandardOutput = $true
        $psi6.RedirectStandardError = $true
        $psi6.CreateNoWindow = $true
        $proc6 = [Diagnostics.Process]::Start($psi6)
        $conflictOut = $proc6.StandardOutput.ReadToEnd()
        $proc6.StandardError.ReadToEnd() | Out-Null
        $proc6.WaitForExit()
        $keptLink = [System.IO.File]::ReadAllText($linkedHooks, $utf8)
        Assert-Mac 'bash linker keeps a custom hooks file' ($proc6.ExitCode -ne 0 -and $keptLink -eq $customLink -and $conflictOut -match 'CONFLICT') "exit=$($proc6.ExitCode) out=$conflictOut"
        }
    }
} finally {
    if ($null -eq $savedUserProfile) { Remove-Item Env:USERPROFILE -ErrorAction SilentlyContinue }
    else { $env:USERPROFILE = $savedUserProfile }
    if ($null -eq $savedHome) { Remove-Item Env:HOME -ErrorAction SilentlyContinue }
    else { $env:HOME = $savedHome }
    if ($null -eq $savedUnityLog) { Remove-Item Env:AI_GATES_UNITY_EDITOR_LOG -ErrorAction SilentlyContinue }
    else { $env:AI_GATES_UNITY_EDITOR_LOG = $savedUnityLog }
    if ($null -eq $savedPwsh) { Remove-Item Env:AI_GATES_PWSH -ErrorAction SilentlyContinue }
    else { $env:AI_GATES_PWSH = $savedPwsh }
    Remove-FixtureTree $fx
}

if ($failed -gt 0) { exit 1 }
Write-Host "macos-pwsh-support: passed (skipped=$skipped; native Mac client integration not run)"
exit 0
