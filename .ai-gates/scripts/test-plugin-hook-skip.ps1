# test-plugin-hook-skip.ps1 — 插件通道在项目 hooks 落地后必须空跑。
# Usage:
#   powershell -ExecutionPolicy Bypass -File .ai-gates/scripts/test-plugin-hook-skip.ps1

$ErrorActionPreference = 'Stop'
$scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$hooksDir = Join-Path (Split-Path $scriptDir -Parent) 'hooks'
$common = Join-Path $hooksDir 'cursor-hooks-common.ps1'
$invoke = Join-Path $hooksDir 'plugin\invoke.ps1'
$pluginHooks = Join-Path (Split-Path $scriptDir -Parent) 'cursor-marketplace\plugin-hooks.json'
if (-not (Test-Path -LiteralPath $common)) { throw "missing $common" }
if (-not (Test-Path -LiteralPath $invoke)) { throw "missing $invoke" }
if (-not (Test-Path -LiteralPath $pluginHooks)) { throw "missing $pluginHooks" }

$failed = 0
function Assert-True {
    param([bool]$Cond, [string]$Name)
    if ($Cond) { Write-Host "PASS $Name" -ForegroundColor Green }
    else { Write-Host "FAIL $Name" -ForegroundColor Red; $script:failed++ }
}

$manifest = Get-Content -LiteralPath $pluginHooks -Raw | ConvertFrom-Json
$commands = @()
foreach ($event in $manifest.hooks.PSObject.Properties) {
    foreach ($hook in @($event.Value)) { $commands += [string]$hook.command }
}
$repoRoot = Split-Path -Parent (Split-Path -Parent $scriptDir)
$publishedPluginHooks = Join-Path $repoRoot 'plugin-hooks.json'
if (Test-Path -LiteralPath $publishedPluginHooks) {
    $publishedManifest = Get-Content -LiteralPath $publishedPluginHooks -Raw | ConvertFrom-Json
    $publishedCommands = @()
    foreach ($event in $publishedManifest.hooks.PSObject.Properties) {
        foreach ($hook in @($event.Value)) { $publishedCommands += [string]$hook.command }
    }
    Assert-True -Cond (($commands -join "`n") -eq ($publishedCommands -join "`n")) -Name 'published and source plugin hooks stay aligned'
    $commands += $publishedCommands
}
Assert-True -Cond ($commands.Count -gt 0 -and @($commands | Where-Object { $_ -notmatch '^pwsh -NoProfile -ExecutionPolicy Bypass -File ' }).Count -eq 0) -Name 'marketplace hooks use pwsh 7 on every platform'

$tmp = Join-Path ([System.IO.Path]::GetTempPath()) ("ai-gates-hook-skip-" + [guid]::NewGuid().ToString('n'))
$cursorDir = Join-Path $tmp '.cursor'
$cursorHooksDir = Join-Path $cursorDir 'hooks'
$cursorHooksFile = Join-Path $cursorDir 'hooks.json'
$projectGate = Join-Path $cursorHooksDir 'pre-write-gate.ps1'
New-Item -ItemType Directory -Path $cursorHooksDir -Force | Out-Null
Set-Content -LiteralPath $cursorHooksFile -Value '{"version":1}' -Encoding UTF8
Set-Content -LiteralPath $projectGate -Value '# dummy' -Encoding UTF8

$oldPlugin = $env:CURSOR_PLUGIN_ROOT
$oldProject = $env:CURSOR_PROJECT_DIR
try {
    $env:CURSOR_PROJECT_DIR = $tmp
    $env:CURSOR_PLUGIN_ROOT = Join-Path $tmp 'fake-plugin'
    . $common
    Assert-True -Cond ((Get-AiGatesHookChannel) -eq 'plugin') -Name 'channel=plugin'
    Assert-True -Cond (-not (Test-AiGatesShouldRunHook)) -Name 'plugin skip when project hooks present'

    Remove-Item -LiteralPath $projectGate -Force
    Assert-True -Cond (Test-AiGatesShouldRunHook) -Name 'plugin runs when project gate script missing'

    Set-Content -LiteralPath $projectGate -Value '# dummy' -Encoding UTF8
    $env:CURSOR_PLUGIN_ROOT = $null
    Assert-True -Cond ((Get-AiGatesHookChannel) -eq 'project') -Name 'channel=project'
    Assert-True -Cond (Test-AiGatesShouldRunHook) -Name 'project channel always runs'

    $env:CURSOR_PLUGIN_ROOT = Join-Path $tmp 'fake-plugin'
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = (Get-Process -Id $PID).Path
    $psi.Arguments = "-NoProfile -ExecutionPolicy Bypass -File `"$invoke`" -Target git-safety-check"
    $psi.UseShellExecute = $false
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardInput = $true
    $psi.RedirectStandardError = $true
    $psi.CreateNoWindow = $true
    $psi.EnvironmentVariables['CURSOR_PLUGIN_ROOT'] = $env:CURSOR_PLUGIN_ROOT
    $psi.EnvironmentVariables['CURSOR_PROJECT_DIR'] = $tmp
    $p = [System.Diagnostics.Process]::Start($psi)
    $p.StandardInput.Write('{"command":"git status"}')
    $p.StandardInput.Close()
    $stdout = $p.StandardOutput.ReadToEnd()
    $p.WaitForExit()
    Assert-True -Cond ($stdout -match '"permission"\s*:\s*"allow"') -Name 'invoke skip stdout allow'
    Assert-True -Cond ($p.ExitCode -eq 0) -Name 'invoke skip exit 0'
} finally {
    $env:CURSOR_PLUGIN_ROOT = $oldPlugin
    $env:CURSOR_PROJECT_DIR = $oldProject
    Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
}

if ($failed -gt 0) {
    Write-Host "FAILED $failed" -ForegroundColor Red
    exit 1
}
Write-Host 'OK test-plugin-hook-skip'
exit 0
