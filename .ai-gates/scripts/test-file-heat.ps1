# File heat: ai_pass must not flip last_result to pass (human test is the official result).
$ErrorActionPreference = "Stop"
. (Join-Path $PSScriptRoot "file-heat-lib.ps1")
$failed = 0
function Assert-Heat {
    param([string]$Name, [bool]$Ok, [string]$Detail)
    if ($Ok) { Write-Host "PASS $Name" }
    else { Write-Host "FAIL $Name $Detail"; $script:failed++ }
}

$files = New-Object System.Collections.Generic.List[object]
for ($i = 1; $i -le 4; $i++) {
    Apply-FileHeatEvent -Files $files -Event 'human_fail' -Paths @('Assets/Foo.cs') -Day ('2026-11-{0:00}' -f (10 + $i))
}
$f = $files[0]
Assert-Heat "four human_fail" (($f.fail_count -eq 4) -and ($f.last_result -eq 'fail')) "count=$($f.fail_count) last=$($f.last_result)"

Apply-FileHeatEvent -Files $files -Event 'ai_pass' -Paths @('Assets/Foo.cs') -Day '2026-12-01'
$f = $files[0]
Assert-Heat "ai_pass keeps last_result fail" (($f.fail_count -eq 3) -and ($f.last_result -eq 'fail') -and ($f.unconfirmed_delta -eq 1) -and ($f.last_updated -eq '2026-12-01')) "count=$($f.fail_count) last=$($f.last_result) delta=$($f.unconfirmed_delta) updated=$($f.last_updated)"

$afterAi = New-Object System.Collections.Generic.List[object]
foreach ($row in $files) {
    [void]$afterAi.Add([ordered]@{ path = $row.path; fail_count = $row.fail_count; last_result = $row.last_result; last_updated = $row.last_updated; unconfirmed_delta = $row.unconfirmed_delta; last_fail_ts = $row.last_fail_ts })
}
Apply-FileHeatEvent -Files $afterAi -Event 'human_pass' -Paths @('Assets/Foo.cs') -Day '2026-12-02'
$p = $afterAi[0]
Assert-Heat "human_pass suppresses hint" (($p.fail_count -eq 3) -and ($p.last_result -eq 'pass') -and ($p.unconfirmed_delta -eq 0)) "count=$($p.fail_count) last=$($p.last_result) delta=$($p.unconfirmed_delta)"

Apply-FileHeatEvent -Files $files -Event 'human_fail' -Paths @('Assets/Foo.cs') -Day '2026-12-02'
$f = $files[0]
Assert-Heat "human_fail after ai_pass restores heat" (($f.fail_count -eq 5) -and ($f.last_result -eq 'fail') -and ($f.unconfirmed_delta -eq 0) -and ($f.last_fail_ts -eq '2026-12-02')) "count=$($f.fail_count) last=$($f.last_result) delta=$($f.unconfirmed_delta) fail_ts=$($f.last_fail_ts)"

$fresh = New-Object System.Collections.Generic.List[object]
Apply-FileHeatEvent -Files $fresh -Event 'ai_pass' -Paths @('Assets/Bar.cs') -Day '2026-12-03'
$b = $fresh[0]
Assert-Heat "ai_pass on zero does not invent last_result" (($b.fail_count -eq 0) -and ($b.last_result -eq '') -and ($b.unconfirmed_delta -eq 0)) "count=$($b.fail_count) last='$($b.last_result)' delta=$($b.unconfirmed_delta)"

$expired = New-Object System.Collections.Generic.List[object]
Apply-FileHeatEvent -Files $expired -Event 'human_fail' -Paths @('Assets/Old.cs') -Day '2026-10-01'
Clear-ExpiredFileHeat -Files $expired -Now ([datetime]'2026-12-02')
$o = $expired[0]
Assert-Heat "expiry clears last_result" (($o.fail_count -eq 0) -and ($o.last_result -eq '') -and ($o.unconfirmed_delta -eq 0)) "count=$($o.fail_count) last='$($o.last_result)' delta=$($o.unconfirmed_delta)"

$noStamp = New-Object System.Collections.Generic.List[object]
[void]$noStamp.Add([ordered]@{ path = 'Assets/NoStamp.cs'; fail_count = 2; last_result = 'fail'; last_updated = '2026-10-01'; unconfirmed_delta = 1; last_fail_ts = '' })
[void]$noStamp.Add([ordered]@{ path = 'Assets/Recent.cs'; fail_count = 2; last_result = 'fail'; last_updated = '2026-12-01'; unconfirmed_delta = 0; last_fail_ts = '' })
Clear-ExpiredFileHeat -Files $noStamp -Now ([datetime]'2026-12-02')
Assert-Heat "expiry falls back to last_updated when last_fail_ts is empty" (($noStamp[0].fail_count -eq 0) -and ($noStamp[0].last_result -eq '') -and ($noStamp[1].fail_count -eq 2)) "old=$($noStamp[0].fail_count) recent=$($noStamp[1].fail_count)"

if ($failed -gt 0) { exit 1 }
exit 0