# host-runtime.ps1
# Shared host facts for the existing PowerShell gates. Not a second gate.
# Dot-source only. No param() block, so it does not capture the caller's arguments.
# Windows PowerShell 5.1 and pwsh 7 both load this file.

$script:AiGatesHookShim = '.ai-gates/hooks/invoke-pwsh.sh'
$script:AiGatesHookPrefixExe = 'powershell.exe -NoProfile -ExecutionPolicy Bypass -File '
$script:AiGatesHookPrefix = 'powershell -NoProfile -ExecutionPolicy Bypass -File '

function Get-AiGatesPlatformName {
    if ($env:OS -eq 'Windows_NT') { return 'windows' }
    if ($PSVersionTable.PSEdition -eq 'Desktop') { return 'windows' }
    if ($PSVersionTable.Platform -eq 'Win32NT') { return 'windows' }
    try {
        if ((Get-Variable -Name IsMacOS -Scope Global -ErrorAction SilentlyContinue) -and $IsMacOS) { return 'macos' }
        if ((Get-Variable -Name IsLinux -Scope Global -ErrorAction SilentlyContinue) -and $IsLinux) { return 'linux' }
    } catch { }
    return 'unix'
}

function Test-AiGatesWindowsHost {
    return ((Get-AiGatesPlatformName) -eq 'windows')
}

function Split-AiGatesRelativeSegments {
    param([string]$Relative)
    $list = New-Object System.Collections.Generic.List[string]
    if ([string]::IsNullOrWhiteSpace($Relative)) { return @() }
    foreach ($seg in ($Relative -split '[\\/]+')) {
        if ([string]::IsNullOrWhiteSpace($seg) -or $seg -eq '.') { continue }
        $list.Add($seg) | Out-Null
    }
    return @($list)
}

function Join-AiGatesPath {
    param(
        [Parameter(Mandatory = $true, Position = 0)]
        [string]$Base,
        [Parameter(ValueFromRemainingArguments = $true)]
        [string[]]$Child
    )
    $p = $Base
    foreach ($raw in @($Child)) {
        foreach ($seg in (Split-AiGatesRelativeSegments -Relative $raw)) {
            $p = Join-Path -Path $p -ChildPath $seg
        }
    }
    return $p
}

function Get-AiGatesHomeDirectory {
    param([string]$Platform = '')
    $plat = $Platform
    if ([string]::IsNullOrWhiteSpace($plat)) { $plat = Get-AiGatesPlatformName }
    if ($plat -eq 'windows') {
        if (-not [string]::IsNullOrWhiteSpace([string]$env:USERPROFILE)) { return [string]$env:USERPROFILE }
    } elseif (-not [string]::IsNullOrWhiteSpace([string]$env:HOME)) {
        return [string]$env:HOME
    }
    if (-not [string]::IsNullOrWhiteSpace([string]$env:USERPROFILE)) { return [string]$env:USERPROFILE }
    try { return [Environment]::GetFolderPath('UserProfile') } catch { return $null }
}

function Get-AiGatesCursorProjectsRoot {
    param([string]$HomeDirectory)
    if ([string]::IsNullOrWhiteSpace($HomeDirectory)) { $HomeDirectory = Get-AiGatesHomeDirectory }
    if ([string]::IsNullOrWhiteSpace($HomeDirectory)) { return $null }
    return (Join-AiGatesPath $HomeDirectory '.cursor' 'projects')
}

function Get-AiGatesUnityEditorLogPath {
    param(
        [string]$ExplicitPath,
        [string]$Platform = '',
        [string]$HomeDirectory,
        [string]$LocalAppData
    )
    if (-not [string]::IsNullOrWhiteSpace($ExplicitPath)) { return $ExplicitPath }
    $override = [string]$env:AI_GATES_UNITY_EDITOR_LOG
    if (-not [string]::IsNullOrWhiteSpace($override)) { return $override }
    $plat = $Platform
    if ([string]::IsNullOrWhiteSpace($plat)) { $plat = Get-AiGatesPlatformName }
    $plat = $plat.ToLowerInvariant()
    if ($plat -eq 'windows') {
        $local = $LocalAppData
        if ([string]::IsNullOrWhiteSpace($local)) { $local = [string]$env:LOCALAPPDATA }
        if ([string]::IsNullOrWhiteSpace($local)) { return $null }
        return (Join-AiGatesPath $local 'Unity' 'Editor' 'Editor.log')
    }
    if ($plat -eq 'macos' -or $plat -eq 'osx' -or $plat -eq 'darwin') {
        if ([string]::IsNullOrWhiteSpace($HomeDirectory)) { $HomeDirectory = Get-AiGatesHomeDirectory -Platform 'macos' }
        if ([string]::IsNullOrWhiteSpace($HomeDirectory)) { return $null }
        return (Join-AiGatesPath $HomeDirectory 'Library' 'Logs' 'Unity' 'Editor.log')
    }
    return $null
}

function Find-AiGatesPwsh {
    $explicit = [string]$env:AI_GATES_PWSH
    if (-not [string]::IsNullOrWhiteSpace($explicit)) {
        if (Test-Path -LiteralPath $explicit -PathType Leaf) { return $explicit }
        return $null
    }
    $cmd = Get-Command pwsh -ErrorAction SilentlyContinue
    if ($cmd -and -not [string]::IsNullOrWhiteSpace([string]$cmd.Source)) { return [string]$cmd.Source }
    $candidates = @(
        '/opt/homebrew/bin/pwsh',
        '/usr/local/bin/pwsh',
        '/usr/local/microsoft/powershell/7/pwsh',
        '/usr/bin/pwsh'
    )
    $homeDirectory = Get-AiGatesHomeDirectory
    if (-not [string]::IsNullOrWhiteSpace($homeDirectory)) {
        $candidates += (Join-AiGatesPath $homeDirectory '.local' 'bin' 'pwsh')
    }
    foreach ($candidate in $candidates) {
        if (Test-Path -LiteralPath $candidate -PathType Leaf) { return $candidate }
    }
    return $null
}

function Format-AiGatesLauncherToken {
    param([string]$Token)
    if ($Token -match '^[A-Za-z0-9._/+:@=-]+$') { return $Token }
    return '\"' + $Token + '\"'
}

function Convert-AiGatesHookCommandText {
    param(
        [string]$Text,
        [string]$Shim = ''
    )
    if ([string]::IsNullOrEmpty($Text)) { return $Text }
    if ([string]::IsNullOrWhiteSpace($Shim)) { $Shim = $script:AiGatesHookShim }
    $guard = 0
    while ($guard -lt 64) {
        $guard++
        $idxExe = $Text.IndexOf($script:AiGatesHookPrefixExe, [StringComparison]::Ordinal)
        $idxPs = $Text.IndexOf($script:AiGatesHookPrefix, [StringComparison]::Ordinal)
        $idx = -1
        $marker = $null
        if ($idxExe -ge 0 -and ($idxPs -lt 0 -or $idxExe -le $idxPs)) {
            $idx = $idxExe
            $marker = $script:AiGatesHookPrefixExe
        } elseif ($idxPs -ge 0) {
            $idx = $idxPs
            $marker = $script:AiGatesHookPrefix
        } else {
            break
        }
        $after = $Text.Substring($idx + $marker.Length)
        $token = ''
        $consumed = 0
        if ($after.StartsWith('\"', [StringComparison]::Ordinal)) {
            $end = $after.IndexOf('\"', 2, [StringComparison]::Ordinal)
            if ($end -lt 2) { break }
            $token = $after.Substring(2, $end - 2)
            $consumed = $end + 2
        } else {
            $i = 0
            while ($i -lt $after.Length) {
                $ch = $after[$i]
                if ($ch -eq ' ' -or $ch -eq '"' -or $ch -eq "`t" -or $ch -eq "`r" -or $ch -eq "`n") { break }
                $i++
            }
            if ($i -le 0) { break }
            $token = $after.Substring(0, $i)
            $consumed = $i
        }
        if ([string]::IsNullOrWhiteSpace($token) -or $consumed -le 0) { break }
        $replacement = '/bin/sh ' + (Format-AiGatesLauncherToken $Shim) + ' ' + (Format-AiGatesLauncherToken $token)
        $Text = $Text.Substring(0, $idx) + $replacement + $after.Substring($consumed)
    }
    return $Text
}

function Get-AiGatesSha256Hex {
    param([byte[]]$Bytes)
    $sha = [System.Security.Cryptography.SHA256]::Create()
    try {
        return (([BitConverter]::ToString($sha.ComputeHash($Bytes))).Replace('-', '')).ToLowerInvariant()
    } finally {
        $sha.Dispose()
    }
}

function Get-AiGatesFileSha256Hex {
    param([string]$Path)
    return (Get-AiGatesSha256Hex -Bytes ([System.IO.File]::ReadAllBytes($Path)))
}

function Test-AiGatesSameBytes {
    param([byte[]]$Left, [byte[]]$Right)
    if ($null -eq $Left -or $null -eq $Right) { return $false }
    if ($Left.Length -ne $Right.Length) { return $false }
    for ($i = 0; $i -lt $Left.Length; $i++) {
        if ($Left[$i] -ne $Right[$i]) { return $false }
    }
    return $true
}

function Read-AiGatesGeneratedStamp {
    param([string]$Path)
    $stamp = @{ source_sha256 = ''; generated_sha256 = '' }
    if (-not (Test-Path -LiteralPath $Path)) { return $stamp }
    foreach ($line in [System.IO.File]::ReadAllLines($Path)) {
        if ($line -match '^(source_sha256|generated_sha256)=([0-9a-fA-F]+)$') {
            $stamp[$Matches[1]] = $Matches[2].ToLowerInvariant()
        }
    }
    return $stamp
}

function Write-AiGatesGeneratedStamp {
    param([string]$Path, [string]$SourceHash, [string]$GeneratedHash)
    $text = "source_sha256=$SourceHash`ngenerated_sha256=$GeneratedHash`n"
    $utf8 = New-Object System.Text.UTF8Encoding $false
    [System.IO.File]::WriteAllText($Path, $text, $utf8)
}

function Remove-AiGatesFileName {
    param([string]$Path)
    $item = Get-Item -LiteralPath $Path -Force
    if ($item.PSIsContainer -and ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
        $item.Delete()
        return
    }
    [System.IO.File]::Delete($item.FullName)
}

function Get-AiGatesGeneratedHookBytes {
    # The exact bytes link-platform writes for a unix hook command file: canonical text (BOM dropped),
    # powershell launchers rewritten to the pwsh shim, UTF-8 without BOM.
    param([byte[]]$CanonicalBytes, [string]$Shim = '')
    $utf8 = New-Object System.Text.UTF8Encoding $false
    $canonicalText = $utf8.GetString($CanonicalBytes)
    if ($canonicalText.Length -gt 0 -and [int][char]$canonicalText[0] -eq 0xFEFF) {
        $canonicalText = $canonicalText.Substring(1)
    }
    return $utf8.GetBytes((Convert-AiGatesHookCommandText -Text $canonicalText -Shim $Shim))
}

function Test-AiGatesHookFileCurrent {
    # A real (non-link) hook command file is healthy in exactly two shapes: a byte copy of the canonical file
    # (Windows hardlink / copy portal) or the generated shim form (unix layout). Anything else is drift.
    param([string]$Path, [string]$CanonicalPath)
    if (-not (Test-Path -LiteralPath $Path) -or -not (Test-Path -LiteralPath $CanonicalPath)) { return $false }
    $destBytes = [System.IO.File]::ReadAllBytes($Path)
    $canonicalBytes = [System.IO.File]::ReadAllBytes($CanonicalPath)
    if (Test-AiGatesSameBytes -Left $destBytes -Right $canonicalBytes) { return $true }
    return (Test-AiGatesSameBytes -Left $destBytes -Right (Get-AiGatesGeneratedHookBytes -CanonicalBytes $canonicalBytes))
}

function Get-AiGatesCodexLayoutIssues {
    # .codex is healthy as a link to .ai-gates/codex (Windows) or as the unix layout from link-platform:
    # a real directory with config.toml linked/copied from the central file and a current generated hooks.json.
    param([string]$RepoRoot)
    $issues = New-Object System.Collections.Generic.List[string]
    $codex = Join-AiGatesPath $RepoRoot '.codex'
    $centralCodex = Join-AiGatesPath $RepoRoot '.ai-gates' 'codex'
    if (-not (Test-Path -LiteralPath $codex)) {
        $issues.Add("portal missing: .codex (run link-platform)") | Out-Null
        return @($issues)
    }
    $it = Get-Item -LiteralPath $codex -Force
    if ($it.Attributes -band [IO.FileAttributes]::ReparsePoint) { return @($issues) }
    if (Test-AiGatesWindowsHost) {
        # Windows layout is a junction; a real directory is the pre-junction layout that link-platform.ps1 migrates.
        $issues.Add(".codex is a real dir (run link-platform.ps1 to auto-migrate)") | Out-Null
        return @($issues)
    }
    $config = Join-AiGatesPath $codex 'config.toml'
    $centralConfig = Join-AiGatesPath $centralCodex 'config.toml'
    if (-not (Test-Path -LiteralPath $config)) {
        $issues.Add(".codex is a real dir without config.toml (run link-platform)") | Out-Null
    } elseif (-not (Get-Item -LiteralPath $config -Force).LinkType -and (Test-Path -LiteralPath $centralConfig) -and
        -not (Test-AiGatesSameBytes -Left ([System.IO.File]::ReadAllBytes($config)) -Right ([System.IO.File]::ReadAllBytes($centralConfig)))) {
        $issues.Add("stale real file: .codex/config.toml differs from .ai-gates/codex/config.toml (run link-platform)") | Out-Null
    }
    $hooks = Join-AiGatesPath $codex 'hooks.json'
    if (-not (Test-AiGatesHookFileCurrent -Path $hooks -CanonicalPath (Join-AiGatesPath $centralCodex 'hooks.json'))) {
        $issues.Add(".codex is a real dir whose hooks.json is not generated from .ai-gates/codex/hooks.json (run link-platform)") | Out-Null
    }
    return @($issues)
}

function Sync-AiGatesGeneratedHookFile {
    param(
        [Parameter(Mandatory = $true)][string]$CanonicalPath,
        [Parameter(Mandatory = $true)][string]$DestinationPath,
        [string]$Shim = ''
    )
    if (-not (Test-Path -LiteralPath $CanonicalPath)) {
        return [ordered]@{ Status = 'conflict'; Detail = "canonical hook file missing: $CanonicalPath" }
    }
    $canonicalBytes = [System.IO.File]::ReadAllBytes($CanonicalPath)
    $generatedBytes = Get-AiGatesGeneratedHookBytes -CanonicalBytes $canonicalBytes -Shim $Shim
    $sourceHash = Get-AiGatesSha256Hex -Bytes $canonicalBytes
    $generatedHash = Get-AiGatesSha256Hex -Bytes $generatedBytes
    $stampPath = $DestinationPath + '.aigates-generated'

    $item = Get-Item -LiteralPath $DestinationPath -Force -ErrorAction SilentlyContinue
    if ($null -ne $item) {
        $isReparse = [bool]($item.Attributes -band [IO.FileAttributes]::ReparsePoint)
        if ($isReparse) {
            $target = $null
            if ($item.Target) {
                $raw = $item.Target
                if ($raw -is [array]) { $raw = $raw[0] }
                $target = [string]$raw
                if (-not [string]::IsNullOrWhiteSpace($target) -and -not [IO.Path]::IsPathRooted($target)) {
                    $target = Join-Path (Split-Path -Parent $item.FullName) $target
                }
            }
            $same = $false
            if (-not [string]::IsNullOrWhiteSpace($target)) {
                try {
                    $comparison = [StringComparison]::Ordinal
                    if (Test-AiGatesWindowsHost) { $comparison = [StringComparison]::OrdinalIgnoreCase }
                    $same = [string]::Equals(
                        [IO.Path]::GetFullPath($target).TrimEnd('\', '/'),
                        [IO.Path]::GetFullPath($CanonicalPath).TrimEnd('\', '/'),
                        $comparison)
                } catch { $same = $false }
            }
            if (-not $same) {
                return [ordered]@{ Status = 'conflict'; Detail = "hook link does not point at the canonical file: $DestinationPath" }
            }
            Remove-AiGatesFileName -Path $DestinationPath
        } else {
            $destBytes = [System.IO.File]::ReadAllBytes($DestinationPath)
            $destHash = Get-AiGatesSha256Hex -Bytes $destBytes
            if (Test-AiGatesSameBytes -Left $destBytes -Right $generatedBytes) {
                Write-AiGatesGeneratedStamp -Path $stampPath -SourceHash $sourceHash -GeneratedHash $generatedHash
                return [ordered]@{ Status = 'unchanged'; Detail = $DestinationPath }
            }
            $stamp = Read-AiGatesGeneratedStamp -Path $stampPath
            $owned = (-not [string]::IsNullOrWhiteSpace($stamp.generated_sha256) -and $stamp.generated_sha256 -eq $destHash)
            $copyOfCanonical = (Test-AiGatesSameBytes -Left $destBytes -Right $canonicalBytes)
            if (-not $owned -and -not $copyOfCanonical) {
                return [ordered]@{ Status = 'conflict'; Detail = "custom hook command file left unchanged: $DestinationPath" }
            }
            Remove-AiGatesFileName -Path $DestinationPath
        }
    }

    $parent = Split-Path -Parent $DestinationPath
    if (-not [string]::IsNullOrWhiteSpace($parent) -and -not (Test-Path -LiteralPath $parent)) {
        New-Item -ItemType Directory -Path $parent -Force | Out-Null
    }
    [System.IO.File]::WriteAllBytes($DestinationPath, $generatedBytes)
    Write-AiGatesGeneratedStamp -Path $stampPath -SourceHash $sourceHash -GeneratedHash $generatedHash
    return [ordered]@{ Status = 'written'; Detail = $DestinationPath }
}

function Get-AiGatesHookLaunchKind {
    param([string]$Command)
    if ([string]::IsNullOrWhiteSpace($Command)) { return 'other' }
    $t = $Command.Trim()
    if ($t -match '(?i)invoke-pwsh\.sh') { return 'pwsh-shim' }
    if ($t -match '(?i)^\s*(?:/\S+/)?pwsh(?:\.exe)?\b') { return 'pwsh' }
    if ($t -match '(?i)^\s*(?:/\S+/)?powershell(?:\.exe)?\b') { return 'powershell' }
    return 'other'
}
