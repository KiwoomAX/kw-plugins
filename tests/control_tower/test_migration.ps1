# 동기화 전환 장치(재건축 계획 단위 1)의 완료 기준을 가짜 PC 에서 실제로 실행해 확인한다.
#
#   pwsh -NoProfile -File tests/control_tower/test_migration.ps1
#   pwsh -NoProfile -File tests/control_tower/test_migration.ps1 -IncludeExisting   # 기존 검사 2개도 실행해 통과를 확인한다
#
# 가짜 PC 는 fake_pc.ps1 의 New-FakePc 로 만든다. USERPROFILE 과 CLAUDE_CONFIG_DIR 이 임시 폴더를 가리키고, claude 명령은 가짜 프로그램이다.
# 동기화는 단계 2·3 만 실행한다(-Steps '2,3'). 파이썬 라이브러리, 사용자 환경 변수, Node.js 를 다루는 단계는 실행하지 않는다.
# 목록은 시험 안에서 만든 가짜 manifest 다. 실제 manifest.json 은 고치지 않는다(단위 7 의 몫).
param([switch]$IncludeExisting)
Set-StrictMode -Off
$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [System.Text.UTF8Encoding]::new($false)
. (Join-Path $PSScriptRoot 'fake_pc.ps1')
$repo = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)

$script:Pass = 0; $script:FailList = @()
function Check([string]$Name, [scriptblock]$Body) {
    $ok = $false; $why = ''
    try { $ok = [bool](& $Body) } catch { $why = " ($($_.Exception.Message))" }
    if ($ok) { $script:Pass++; Write-Host "  ok   $Name" } else { $script:FailList += $Name; Write-Host "  FAIL $Name$why" -ForegroundColor Red }
}

# 실제 사용자 설정 파일의 수정 시각. 끝에서 바뀌지 않았는지 확인한다. 같은 PC 에서 클로드 코드를 쓰는 중이면 그 프로그램이 바꿀 수 있다.
$realCfg = Join-Path ([Environment]::GetFolderPath('UserProfile')) '.claude'
$realFiles = @((Join-Path $realCfg 'settings.json'), (Join-Path $realCfg 'plugins\installed_plugins.json'), (Join-Path $realCfg 'kw-control-tower.state'))
$realBefore = @{}; foreach ($f in $realFiles) { $realBefore[$f] = if (Test-Path -LiteralPath $f) { (Get-Item -LiteralPath $f).LastWriteTimeUtc.Ticks } else { 0 } }

$tmp = Join-Path ([System.IO.Path]::GetTempPath()) ("kwct-mig-" + [guid]::NewGuid().ToString('n').Substring(0, 8))
New-Item -ItemType Directory -Force -Path $tmp | Out-Null

function New-TestManifest([object[]]$Required = @(), [object[]]$Suggested = @(), [object[]]$Retired = @()) {
    [ordered]@{
        marketplaces = @([ordered]@{ name = 'kiwoom-ax'; repo = 'KiwoomAX/kw-plugins'; ours = $true; ref = 'release_AX' })
        releaseBranchRepos = @('KiwoomAX/')
        required = @($Required); suggested = @($Suggested); retiredPlugins = @($Retired)
        retiredMarketplaces = @(); retiredSkills = @(); retiredHooks = @()
        defaultModel = 'opus'; minNodeVersion = '26.13.1'
    }
}
# 가짜 PC 의 설치 버전은 이 저장소 마켓플레이스의 버전과 같게 둔다. 다르면 동기화가 업데이트까지 실행해 시험 조건이 바뀐다.
$curVersion = "$(@((Get-Content -LiteralPath (Join-Path $repo '.claude-plugin\marketplace.json') -Raw -Encoding UTF8 | ConvertFrom-Json).plugins)[0].version)"
function Start-Case([string]$Name, $Manifest, [hashtable]$Pc, [switch]$Brief, [string]$Fail = '') {
    # 시나리오 하나: 가짜 PC 와 가짜 컨트롤 타워를 만들고 단계 2·3 을 실행한다.
    $dir = Join-Path $tmp $Name
    $pcArgs = @{ Version = $curVersion; Root = (Join-Path $dir 'pc') } + $Pc
    $pc = New-FakePc @pcArgs
    $ct = New-FakeControlTower -Root (Join-Path $dir 'ct') -Manifest $Manifest
    $r = Invoke-FakePcSync -Pc $pc -PluginRoot $ct -Steps '2,3' -Brief:$Brief -Fail $Fail
    $r.Pc = $pc
    return $r
}
function Has($R, [string]$Id) { $null -ne $R.Installed.PSObject.Properties[$Id] }
function Called($R, [string]$Pattern) { @($R.Calls | Where-Object { $_ -match $Pattern }).Count -gt 0 }
$devops = 'kw-devops@kiwoom-ax'; $data = 'kw-data@kiwoom-ax'; $build = 'kw-build@kiwoom-ax'; $office = 'kw-office@kiwoom-ax'
$design = 'kw-design@kiwoom-ax'; $dash = 'kw-dashboard@kiwoom-ax'
$splitRetire = [ordered]@{ id = $devops; replacedBy = @($data, $build); since = '2026-12-16' }

Write-Host '가짜 PC 격리'
$r = Start-Case 'isolation' (New-TestManifest -Required @($build)) @{ Installed = @() }
Check '가짜 PC 의 USERPROFILE·CLAUDE_CONFIG_DIR 이 임시 폴더다' { $r.Pc.Env.USERPROFILE.StartsWith($tmp) -and ($r.Pc.Env.CLAUDE_CONFIG_DIR -eq (Join-Path $r.Pc.Env.USERPROFILE '.claude')) }
Check '동기화가 가짜 claude 를 호출하고 가짜 PC 의 설치 기록에 적는다' { (Called $r "^plugin install $([regex]::Escape($build))$") -and (Has $r $build) -and ($r.Output -notmatch 'CLAUDE_CONFIG_DIR 이 가짜 PC 밖') }

Write-Host '(1) replacedBy 배열: 모두 설치되었을 때만 이전 플러그인을 제거한다'
$m = New-TestManifest -Retired @($splitRetire)
$r = Start-Case 'array-all' $m @{ Installed = @($devops, $data, $build) }
Check '대체 2개가 모두 설치 폴더에 있으면 kw-devops 를 제거한다' { (Called $r "^plugin uninstall $([regex]::Escape($devops))$") -and -not (Has $r $devops) }
Check '그때 대체 2개는 남아 있다' { (Has $r $data) -and (Has $r $build) }
Check '그때 동기화가 실패 없이 끝난다(종료 코드 0)' { $r.ExitCode -eq 0 }
$r = Start-Case 'array-one-missing' $m @{ Installed = @($devops, $data) }
Check '대체 중 kw-build 가 없으면 kw-devops 를 남기고 uninstall 을 호출하지 않는다' { (Has $r $devops) -and -not (Called $r '^plugin uninstall ') }
$dir = Join-Path $tmp 'array-folder-gone'
$pc = New-FakePc -Version $curVersion -Root (Join-Path $dir 'pc') -Installed @($devops, $data, $build)
Remove-Item -LiteralPath (Join-Path $pc.Plugins 'cache\kiwoom-ax\kw-build') -Recurse -Force
$r = Invoke-FakePcSync -Pc $pc -PluginRoot (New-FakeControlTower -Root (Join-Path $dir 'ct') -Manifest $m) -Steps '2,3'
Check '설치 기록에 kw-build 가 있어도 설치 폴더가 없으면 kw-devops 를 남긴다' { (Has $r $devops) -and -not (Called $r '^plugin uninstall ') }

Write-Host '(2) 문자열 replacedBy: 기존 동작 유지'
$m = New-TestManifest -Retired @([ordered]@{ id = 'kw-doc-formats@kw-doc-formats'; replacedBy = 'kw-doc-formats@kiwoom-ax'; since = '2026-09-07' })
$r = Start-Case 'string-done' $m @{ Installed = @('kw-doc-formats@kw-doc-formats', 'kw-doc-formats@kiwoom-ax') }
Check '대체가 설치되어 있으면 이전 플러그인을 제거한다' { (Called $r '^plugin uninstall kw-doc-formats@kw-doc-formats$') -and -not (Has $r 'kw-doc-formats@kw-doc-formats') -and ($r.ExitCode -eq 0) }
$r = Start-Case 'string-missing' $m @{ Installed = @('kw-doc-formats@kw-doc-formats') }
Check '대체가 없으면 이전 플러그인을 남기고 "아직 설치되지 않아 그대로 둡니다" 를 적는다' { (Has $r 'kw-doc-formats@kw-doc-formats') -and -not (Called $r '^plugin uninstall ') -and ($r.Output -match '아직 설치되지 않아 그대로 둡니다') }

Write-Host '(3) suggested 의 follows: 사용자가 제거한 이전 권장의 후속은 설치하지 않는다'
$follows = [ordered]@{ id = $data; follows = $devops }
$m = New-TestManifest -Suggested @($follows, 'superpowers@claude-plugins-official')
$r = Start-Case 'follows-removed' $m @{ Installed = @(); SuggestedDone = @($devops) }
Check 'kw-devops 가 suggestedDone 에 있고 미설치면 kw-data 를 설치하지 않는다' { -not (Called $r 'install') -or -not (Called $r "install .*kw-data") }
Check '그때도 kw-data 가 설치 기록에 없다' { -not (Has $r $data) }
Check '그때 suggestedDone 에 kw-data 를 적는다(ID 그대로)' { $r.SuggestedDone -contains $data }
Check '문자열 권장 항목은 지금처럼 설치한다' { (Called $r '^plugin install superpowers@claude-plugins-official$') -and ($r.SuggestedDone -contains 'superpowers@claude-plugins-official') }
Check 'suggestedDone 에 객체 글자(@{ 나 follows=)가 섞이지 않는다' { -not ($r.State['suggestedDone'] -match '@\{|follows') }
Check '그때 동기화가 실패 없이 끝난다(종료 코드 0)' { $r.ExitCode -eq 0 }
$r = Start-Case 'follows-new-pc' (New-TestManifest -Suggested @($follows)) @{ Installed = @(); SuggestedDone = @() }
Check '이전 권장을 처리한 적 없는 PC 에는 kw-data 를 설치하고 활성화 상태로 둔다' { (Called $r "^plugin install $([regex]::Escape($data))$") -and (Has $r $data) -and ($r.Enabled.$data -eq $true) -and -not (Called $r '^plugin disable ') }
$r = Start-Case 'follows-enabled' (New-TestManifest -Suggested @($follows)) @{ Installed = @($devops); SuggestedDone = @($devops) }
Check 'kw-devops 가 설치·활성화되어 있으면 kw-data 를 설치하고 비활성화하지 않는다' { (Has $r $data) -and ($r.Enabled.$data -eq $true) -and -not (Called $r '^plugin disable ') -and ($r.SuggestedDone -contains $data) }

Write-Host '(4) 이전 권장이 설치·비활성화면 새 권장을 설치한 뒤 비활성화한다'
$r = Start-Case 'follows-disabled' (New-TestManifest -Suggested @($follows)) @{ Installed = @($devops); Disabled = @($devops); SuggestedDone = @($devops) }
$iIns = [array]::FindIndex([string[]]$r.Calls, [Predicate[string]] { param($c) $c -match "^plugin install $([regex]::Escape($data))$" })
$iDis = [array]::FindIndex([string[]]$r.Calls, [Predicate[string]] { param($c) $c -match "^plugin disable $([regex]::Escape($data))( |$)" })
Check 'kw-data 를 install 한 뒤 claude plugin disable kw-data 를 호출한다' { ($iIns -ge 0) -and ($iDis -gt $iIns) }
Check '설치 뒤 settings.json 의 kw-data 가 비활성화(false)다' { (Has $r $data) -and ($r.Enabled.$data -eq $false) }
Check 'kw-devops 는 비활성화 그대로이고 enable 을 호출하지 않는다' { ($r.Enabled.$devops -eq $false) -and -not (Called $r '^plugin enable ') }
Check 'suggestedDone 에 kw-data 를 적는다' { $r.SuggestedDone -contains $data }
Check '그때 동기화가 실패 없이 끝난다(종료 코드 0)' { $r.ExitCode -eq 0 }
$r2 = Invoke-FakePcSync -Pc $r.Pc -PluginRoot (Join-Path $tmp 'follows-disabled\ct') -Steps '2,3'
Check '다음 동기화에서 kw-data 를 다시 활성화하거나 설치하지 않는다' { -not (Called $r2 '^plugin (install|enable) ') -and ($r2.Enabled.$data -eq $false) }

Write-Host '(5) 이전 플러그인을 비활성화해 두었던 사용자의 새 필수 활성화를 요약에 따로 적는다'
$m = New-TestManifest -Required @($build) -Retired @([ordered]@{ id = $design; replacedBy = $build; since = '2026-12-16' })
$r = Start-Case 'wasoff-string' $m @{ Installed = @($design); Disabled = @($design) }
Check '문자열 replacedBy: "다시 활성화한 것" 에 kw-build 와 이전 이름 안내가 나온다' { ($r.Output -match '다시 활성화한 것') -and ($r.Output -match "$([regex]::Escape($build)) \(이전 이름일 때 비활성화해 두셨던 것입니다\)") }
$m = New-TestManifest -Required @($build) -Retired @($splitRetire)
$r = Start-Case 'wasoff-array' $m @{ Installed = @($devops); Disabled = @($devops); SuggestedDone = @($devops) }
Check '배열 replacedBy: kw-devops 를 비활성화해 둔 PC 에서 kw-build 설치가 "다시 활성화한 것" 에 나온다' { ($r.Output -match '다시 활성화한 것') -and ($r.Output -match "$([regex]::Escape($build)) \(이전 이름일 때 비활성화해 두셨던 것입니다\)") }
Check '그때 kw-build 는 설치·활성화된다' { (Has $r $build) -and ($r.Enabled.$build -eq $true) }
$m = New-TestManifest -Required @($office, $build) -Retired @([ordered]@{ id = $dash; replacedBy = @($office, $build); since = '2026-12-16' })
$r = Start-Case 'wasoff-array-two' $m @{ Installed = @($dash); Disabled = @($dash) }
Check '배열 replacedBy 의 두 필수(kw-office, kw-build)가 모두 따로 적힌다' { ($r.Output -match "$([regex]::Escape($office)) \(이전 이름") -and ($r.Output -match "$([regex]::Escape($build)) \(이전 이름") }
$r = Start-Case 'wasoff-none' $m @{ Installed = @($dash) }
Check '이전 플러그인이 활성화되어 있던 PC 에는 "다시 활성화한 것" 을 적지 않는다' { (Has $r $build) -and ($r.Output -notmatch '다시 활성화한 것') }

# ------------------------------------------------------------------ 전환 시나리오(설계 8.3 표)
# 이전 릴리즈(0.1.1)는 b96e54f 의 마켓플레이스와 플러그인이다. 새 릴리즈(0.2.0)는 시험 안에서 만든다. 컨트롤 타워는 이 작업 공간의
# 폴더에 새 목록(설계 8.1 표)을 넣은 것이고, 이전 플러그인 5개와 새 플러그인 3개는 plugin.json 과 스킬 하나만 둔 최소 구성이다.
# 첫 세션은 설치된 이전 컨트롤 타워(b96e54f 의 sync.ps1 과 0.1.1 목록)가, 두 번째 세션은 첫 세션이 업데이트한 새 컨트롤 타워가 실행한다.
# 스킬 내용과 사내 지침의 스킬 이름 해석은 실제 플러그인이 필요해 단위 7 이 확인한다.
Write-Host '전환 시나리오: 0.1.1 → 새 릴리즈'
$old = Join-Path $tmp 'release-0.1.1'
New-Item -ItemType Directory -Force -Path $old | Out-Null
& git -C $repo archive -o (Join-Path $tmp 'old.tar') b96e54f .claude-plugin plugins
& "$env:SystemRoot\System32\tar.exe" -xf (Join-Path $tmp 'old.tar') -C $old
$doc = 'kw-doc-formats@kiwoom-ax'; $gh = 'kw-github@kiwoom-ax'
$oldFive = @($doc, $devops, $dash, $design, $gh)
$newThree = @($office, $data, $build)
$newManifest = New-TestManifest `
    -Required @($office, 'document-skills@anthropic-agent-skills', 'disciplined-coder@chshin-tools', $build) `
    -Suggested @([ordered]@{ id = $data; follows = $devops }, 'superpowers@claude-plugins-official', 'playwright@claude-plugins-official', 'frontend-design@claude-plugins-official') `
    -Retired @(
        [ordered]@{ id = 'kw-doc-formats@kw-doc-formats'; replacedBy = $office; since = '2026-09-07' },
        [ordered]@{ id = $doc; replacedBy = $office; since = '2026-12-16' },
        [ordered]@{ id = $dash; replacedBy = @($office, $build); since = '2026-12-16' },
        [ordered]@{ id = $devops; replacedBy = @($data, $build); since = '2026-12-16' },
        [ordered]@{ id = $design; replacedBy = $build; since = '2026-12-16' },
        [ordered]@{ id = $gh; replacedBy = $build; since = '2026-12-16' })
$newManifest.retiredSkills = @([ordered]@{ name = 'document-formats'; replacedBy = $office; since = '2026-09-06' })
$new = Join-Path $tmp 'release-0.2.0'
$null = New-FakeControlTower -Root (Join-Path $new 'plugins') -Manifest $newManifest
$marker = '<!-- 시험: 새 릴리즈의 사내 지침 -->'
Add-Content -LiteralPath (Join-Path $new 'plugins\kw-control-tower\templates\claude-md-ko.md') -Value $marker -Encoding UTF8
$names = @('kw-control-tower') + @(($oldFive + $newThree) | ForEach-Object { ($_ -split '@')[0] })
foreach ($n in $names | Where-Object { $_ -ne 'kw-control-tower' }) {
    Write-FakePcJson (Join-Path $new "plugins\$n\.claude-plugin\plugin.json") ([ordered]@{ name = $n })
    $sk = Join-Path $new "plugins\$n\skills\$n-skill\SKILL.md"
    New-Item -ItemType Directory -Force -Path (Split-Path $sk) | Out-Null
    [System.IO.File]::WriteAllText($sk, "---`nname: $n-skill`ndescription: 시험용 스킬`n---`n", [System.Text.UTF8Encoding]::new($false))
}
Write-FakePcJson (Join-Path $new '.claude-plugin\marketplace.json') ([ordered]@{
    name = 'kiwoom-ax'; owner = @{ name = 'KiwoomAX' }
    plugins = @($names | ForEach-Object { [ordered]@{ name = $_; source = "./plugins/$_"; version = '0.2.0' } })
})
$ctId = 'kw-control-tower@kiwoom-ax'
function Start-Migration([string]$Name, [hashtable]$Pc = @{}, [string]$Fail2 = '', [scriptblock]$Between) {
    # 0.1.1 가짜 PC 를 만들고 새 릴리즈를 받은 뒤 세션 2번을 실행한다. $Between 은 두 세션 사이에 사용자가 한 일이다.
    $pcArgs = @{ Version = '0.1.1'; Root = (Join-Path $tmp "$Name\pc"); Source = $old } + $Pc
    $pc = New-FakePc @pcArgs
    Set-FakeMarketplace -Pc $pc -Source $new
    $s1 = Invoke-FakePcSync -Pc $pc -PluginRoot (Get-FakeInstallPath $pc $ctId) -Steps '2,3'
    $s1.Pc = $pc
    if ($Between) { & $Between $pc }
    $s2 = Invoke-FakePcSync -Pc $pc -PluginRoot (Get-FakeInstallPath $pc $ctId) -Steps '2,3' -Fail $Fail2
    $s2.Pc = $pc
    return @{ S1 = $s1; S2 = $s2 }
}
function Set-Enabled($Pc, [string]$Id, [bool]$On) {
    $p = Join-Path $Pc.Config 'settings.json'
    $s = Get-Content -LiteralPath $p -Raw -Encoding UTF8 | ConvertFrom-Json
    $s.enabledPlugins | Add-Member -NotePropertyName $Id -NotePropertyValue $On -Force
    Write-FakePcJson $p $s
}

$x = Start-Migration 'mig-two'
$s1 = $x.S1; $s2 = $x.S2
Check '첫 세션만: 이전 컨트롤 타워가 컨트롤 타워와 이전 플러그인 5개를 0.2.0 으로 업데이트한다' {
    @(@($ctId) + $oldFive | Where-Object { "$(@($s1.Installed.$_)[0].version)" -ne '0.2.0' }).Count -eq 0
}
Check '첫 세션만: 새 사내 지침을 곧바로 복사한다' { (Get-Content -LiteralPath (Join-Path $s1.Pc.Config 'kw-ax\claude-md-ko.md') -Raw -Encoding UTF8).Contains($marker) }
Check '첫 세션만: 이전 플러그인을 제거하지 않고 새 플러그인을 아직 설치하지 않는다' { (@($oldFive | Where-Object { -not (Has $s1 $_) }).Count -eq 0) -and (@($newThree | Where-Object { Has $s1 $_ }).Count -eq 0) }
Check '첫 세션만: 실패 없이 끝난다(종료 코드 0)' { $s1.ExitCode -eq 0 }
Check '세션 2번: 새 플러그인 3개가 설치·활성화된다' { @($newThree | Where-Object { -not (Has $s2 $_) -or ($s2.Enabled.$_ -ne $true) }).Count -eq 0 }
Check '세션 2번: 이전 플러그인 5개가 모두 제거된다' { @($oldFive | Where-Object { Has $s2 $_ }).Count -eq 0 }
Check '세션 2번: 실패 없이 끝난다(종료 코드 0)' { $s2.ExitCode -eq 0 }
Check '세션 2번: suggestedDone 에 kw-data 가 적힌다' { $s2.SuggestedDone -contains $data }

$x = Start-Migration 'mig-build-fail' -Fail2 "install $build"
$s2 = $x.S2
Check 'kw-build 설치 실패: kw-design·kw-github·kw-devops·kw-dashboard 가 남아 있다' { @(@($design, $gh, $devops, $dash) | Where-Object { -not (Has $s2 $_) }).Count -eq 0 }
Check 'kw-build 설치 실패: kw-office 가 설치되면 kw-doc-formats 는 제거된다' { (Has $s2 $office) -and -not (Has $s2 $doc) }
Check 'kw-build 설치 실패: 실패를 보고한다(종료 코드 1, "설치에 실패했습니다: kw-build")' { ($s2.ExitCode -eq 1) -and ($s2.Output -match "설치에 실패했습니다: $([regex]::Escape($build))") }

$all011 = @($ctId) + $script:FakePc011Required + $script:FakePc011Suggested
$x = Start-Migration 'mig-devops-removed' @{ Installed = @($all011 | Where-Object { $_ -ne $devops }) }
$s2 = $x.S2
Check 'kw-devops 를 제거한 PC: kw-data 를 설치하지 않고 suggestedDone 에 적는다' { -not (Has $s2 $data) -and -not (Called $s2 'install kw-data') -and ($s2.SuggestedDone -contains $data) }
Check 'kw-devops 를 제거한 PC: kw-build 는 설치된다' { Has $s2 $build }

$x = Start-Migration 'mig-devops-off' @{ Disabled = @($devops) }
$s2 = $x.S2
Check 'kw-devops 를 비활성화한 PC: kw-data 를 설치한 뒤 비활성화한다' { (Has $s2 $data) -and ($s2.Enabled.$data -eq $false) -and (Called $s2 "^plugin disable $([regex]::Escape($data))( |$)") }
Check 'kw-devops 를 비활성화한 PC: kw-build 활성화를 "다시 활성화한 것" 에 따로 적는다' { ($s2.Output -match '다시 활성화한 것') -and ($s2.Output -match "$([regex]::Escape($build)) \(이전 이름일 때") }
Check 'kw-devops 를 비활성화한 PC: kw-devops 는 대체 2개가 설치된 뒤 제거된다' { -not (Has $s2 $devops) }

# kw-design 은 0.1.1 의 필수라 첫 세션의 이전 동기화가 다시 활성화한다(기존 동작). 사용자가 두 세션 사이에 다시 비활성화한 상태로 두 번째 세션을 실행한다.
$x = Start-Migration 'mig-design-off' @{ Disabled = @($design) } -Between { param($pc) Set-Enabled $pc $design $false }
$s1 = $x.S1; $s2 = $x.S2
Check 'kw-design 비활성화: 첫 세션의 이전 동기화가 kw-design 을 다시 활성화하고 알린다(기존 동작)' { ($s1.Output -match '다시 활성화한 것') -and ($s1.Output -match [regex]::Escape($design)) }
Check 'kw-design 비활성화: 두 번째 세션이 kw-build 활성화를 "다시 활성화한 것" 에 따로 적는다' { ($s2.Output -match '다시 활성화한 것') -and ($s2.Output -match "$([regex]::Escape($build)) \(이전 이름일 때") -and ($s2.Enabled.$build -eq $true) }

$x = Start-Migration 'mig-dash-off' @{ Disabled = @($dash) }
$s2 = $x.S2
Check 'kw-dashboard(권장) 비활성화: kw-office·kw-build 활성화를 "다시 활성화한 것" 에 따로 적는다' { ($s2.Output -match "$([regex]::Escape($office)) \(이전 이름일 때") -and ($s2.Output -match "$([regex]::Escape($build)) \(이전 이름일 때") }

Write-Host '(7) 권장 따라가기: kw-data 설치 뒤 비활성화에 실패하면 다음 동기화가 다시 시도한다'
# kw-devops 를 비활성화한 PC 에서 두 번째 세션의 disable kw-data 만 실패시킨다. 두 번째 세션의 단계 3 이 kw-devops 를 제거하므로
# 세 번째 세션은 kw-devops 가 없는 PC 에서 재시도해야 한다. 이전 플러그인이 비활성화였다는 사실을 어디에 남길지는 구현에 맡긴다.
$x = Start-Migration 'mig-devops-off-disable-fail' @{ Disabled = @($devops) } -Fail2 "disable $data"
$s2 = $x.S2
Check '비활성화 실패: kw-data 는 설치되어 있고 실패를 보고한다(종료 코드 1, "비활성화하지 못했습니다: kw-data")' { (Has $s2 $data) -and ($s2.ExitCode -eq 1) -and ($s2.Output -match "비활성화하지 못했습니다: $([regex]::Escape($data))") }
Check '비활성화 실패: 사용자가 직접 비활성화하는 명령 "claude plugin disable kw-data@kiwoom-ax" 를 안내한다' { $s2.Output -match "claude plugin disable $([regex]::Escape($data))" }
Check '비활성화 실패: suggestedDone 에 kw-data 를 적지 않는다' { $s2.SuggestedDone -notcontains $data }
Check '비활성화 실패: 같은 세션의 단계 3 이 kw-devops 를 제거한다(다음 세션은 kw-devops 없이 재시도한다)' { -not (Has $s2 $devops) }
$s3 = Invoke-FakePcSync -Pc $x.S2.Pc -PluginRoot (Get-FakeInstallPath $x.S2.Pc $ctId) -Steps '2,3'
Check '다음 동기화: claude plugin disable kw-data 를 다시 호출하고 kw-data 가 비활성화(false)된다' { (Called $s3 "^plugin disable $([regex]::Escape($data))( |$)") -and ($s3.Enabled.$data -eq $false) }
Check '다음 동기화: 비활성화에 성공하면 suggestedDone 에 kw-data 를 적는다' { $s3.SuggestedDone -contains $data }
Check '다음 동기화: kw-data 를 다시 설치하거나 활성화하지 않고 실패 없이 끝난다(종료 코드 0)' { -not (Called $s3 "^plugin (install|enable) $([regex]::Escape($data))") -and ($s3.ExitCode -eq 0) }

Write-Host '(8) 권장 따라가기의 이전 플러그인 판정은 설치 폴더가 실제로 있는지로 한다(필수·폐기 판정과 같은 기준)'
# 세 PC 모두 suggestedDone 에 kw-devops 가 있다. 설치 폴더가 없으면 사용자가 제거한 것으로 본다.
# 다만 설치 기록 파일(installed_plugins.json) 자체가 없으면 판정 근거가 없으므로 이번에는 설치하지 않고 suggestedDone 에도 적지 않는다.
$m = New-TestManifest -Suggested @($follows)
$dir = Join-Path $tmp 'follows-no-ip-file'
$pc = New-FakePc -Version $curVersion -Root (Join-Path $dir 'pc') -Installed @() -SuggestedDone @($devops)
Remove-Item -LiteralPath (Join-Path $pc.Plugins 'installed_plugins.json') -Force
$r = Invoke-FakePcSync -Pc $pc -PluginRoot (New-FakeControlTower -Root (Join-Path $dir 'ct') -Manifest $m) -Steps '2,3'
Check '설치 기록 파일이 없는 PC: kw-data 를 설치하지 않는다' { -not (Called $r "^plugin install $([regex]::Escape($data))") -and -not (Has $r $data) }
Check '설치 기록 파일이 없는 PC: suggestedDone 에 kw-data 를 적지 않는다(다음에 다시 판정한다)' { ($r.SuggestedDone -notcontains $data) -and ($r.SuggestedDone -contains $devops) }

$dir = Join-Path $tmp 'follows-no-plugins-key'
$pc = New-FakePc -Version $curVersion -Root (Join-Path $dir 'pc') -Installed @() -SuggestedDone @($devops)
Write-FakePcJson (Join-Path $pc.Plugins 'installed_plugins.json') ([ordered]@{ version = 2 })
$r = Invoke-FakePcSync -Pc $pc -PluginRoot (New-FakeControlTower -Root (Join-Path $dir 'ct') -Manifest $m) -Steps '2,3'
Check '설치 기록에 plugins 항목이 없는 PC: kw-devops 를 제거한 것으로 보고 kw-data 를 설치하지 않고 suggestedDone 에 적는다' { -not (Called $r "^plugin install $([regex]::Escape($data))") -and ($r.SuggestedDone -contains $data) }

$dir = Join-Path $tmp 'follows-folder-gone'
$pc = New-FakePc -Version $curVersion -Root (Join-Path $dir 'pc') -Installed @($devops) -SuggestedDone @($devops)
Remove-Item -LiteralPath (Join-Path $pc.Plugins 'cache\kiwoom-ax\kw-devops') -Recurse -Force
$r = Invoke-FakePcSync -Pc $pc -PluginRoot (New-FakeControlTower -Root (Join-Path $dir 'ct') -Manifest $m) -Steps '2,3'
Check 'kw-devops 기록은 있으나 설치 폴더가 없는 PC: kw-data 를 설치하지 않고 suggestedDone 에 적는다' { -not (Called $r "^plugin install $([regex]::Escape($data))") -and -not (Has $r $data) -and ($r.SuggestedDone -contains $data) }

Write-Host '(10) 비활성화 재시도(followsOff): 목록 밖 ID, 이미 비활성화, 설치 기록 판정'
# 모든 PC 의 suggestedDone 은 kw-devops 하나이고, 상태 파일에 followsOff 줄을 덧붙여 지난 동기화가 비활성화에 실패한 PC 를 만든다.
function Add-StateLine($Pc, [string]$Line) { [System.IO.File]::AppendAllLines((Join-Path $Pc.Config 'kw-control-tower.state'), [string[]]@($Line), $script:FakePcU8) }
function OffList($R) { @("$($R.State['followsOff'])" -split ';' | Where-Object { $_ }) }
$m = New-TestManifest -Suggested @($follows)

$dir = Join-Path $tmp 'off-not-listed'
$pc = New-FakePc -Version $curVersion -Root (Join-Path $dir 'pc') -Installed @() -SuggestedDone @($devops)
Add-StateLine $pc 'followsOff=x@y'
$r = Invoke-FakePcSync -Pc $pc -PluginRoot (New-FakeControlTower -Root (Join-Path $dir 'ct') -Manifest $m) -Steps '2'
Check 'followsOff=x@y(권장 목록에 없음): 동기화 단계 2 뒤 followsOff 에서 x@y 가 사라진다' { (OffList $r) -notcontains 'x@y' }

$dir = Join-Path $tmp 'off-update-only'
$pc = New-FakePc -Version $curVersion -Root (Join-Path $dir 'pc') -Installed @($data) -SuggestedDone @($devops)
Add-StateLine $pc "followsOff=x@y;$data"
$r = Invoke-FakePcSync -Pc $pc -PluginRoot (New-FakeControlTower -Root (Join-Path $dir 'ct') -Manifest $m) -Steps '2,3' -UpdateOnly
Check '-UpdateOnly 동기화는 followsOff 를 줄이지 않는다(x@y 와 kw-data 가 남는다)' { ((OffList $r) -contains 'x@y') -and ((OffList $r) -contains $data) }

$dir = Join-Path $tmp 'off-already-disabled'
$pc = New-FakePc -Version $curVersion -Root (Join-Path $dir 'pc') -Installed @($data) -Disabled @($data) -SuggestedDone @($devops)
Add-StateLine $pc "followsOff=$data"
$r = Invoke-FakePcSync -Pc $pc -PluginRoot (New-FakeControlTower -Root (Join-Path $dir 'ct') -Manifest $m) -Steps '2,3'
Check '사용자가 이미 kw-data 를 비활성화한 PC: claude plugin disable 을 호출하지 않고 kw-data 는 비활성화(false) 그대로다' { -not (Called $r "^plugin disable ") -and ($r.Enabled.$data -eq $false) }
Check '사용자가 이미 kw-data 를 비활성화한 PC: suggestedDone 에 kw-data 를 적고 followsOff 에서 지운다' { ($r.SuggestedDone -contains $data) -and ((OffList $r) -notcontains $data) }

$dir = Join-Path $tmp 'off-no-ip-file'
$pc = New-FakePc -Version $curVersion -Root (Join-Path $dir 'pc') -Installed @() -SuggestedDone @($devops)
Remove-Item -LiteralPath (Join-Path $pc.Plugins 'installed_plugins.json') -Force
Add-StateLine $pc "followsOff=$data"
$r = Invoke-FakePcSync -Pc $pc -PluginRoot (New-FakeControlTower -Root (Join-Path $dir 'ct') -Manifest $m) -Steps '2,3'
Check '설치 기록 파일이 없는 PC 의 followsOff=kw-data: 제거한 것으로 판정하지 않는다(suggestedDone 에 적지 않고 followsOff 에 남긴다)' { ($r.SuggestedDone -notcontains $data) -and ((OffList $r) -contains $data) }
Check '설치 기록 파일이 없는 PC 의 followsOff=kw-data: kw-data 를 설치하지 않는다' { -not (Called $r "^plugin install $([regex]::Escape($data))") }

$dir = Join-Path $tmp 'off-folder-gone'
$pc = New-FakePc -Version $curVersion -Root (Join-Path $dir 'pc') -Installed @($data) -SuggestedDone @($devops)
Remove-Item -LiteralPath (Join-Path $pc.Plugins 'cache\kiwoom-ax\kw-data') -Recurse -Force
Add-StateLine $pc "followsOff=$data"
$r = Invoke-FakePcSync -Pc $pc -PluginRoot (New-FakeControlTower -Root (Join-Path $dir 'ct') -Manifest $m) -Steps '2,3'
Check 'kw-data 설치 기록은 있으나 설치 폴더가 없는 PC: 제거한 것으로 보고 disable 을 호출하지 않는다' { -not (Called $r "^plugin disable ") }
Check 'kw-data 설치 기록은 있으나 설치 폴더가 없는 PC: suggestedDone 에 kw-data 를 적고 followsOff 에서 지운다' { ($r.SuggestedDone -contains $data) -and ((OffList $r) -notcontains $data) }

Write-Host '(9) 세션 점검 훅: 목록과 다른 곳이 없어도 followsOff 가 있으면 동기화 단계 2 를 호출한다'
# 목록과 다른 곳이 하나도 없는 PC 를 만든다. 필수(kw-build)는 설치·활성, 폐기 없음, 사내 지침 복사본과 CLAUDE.md 블록 일치,
# 자동 업데이트 2곳 활성, 라이브러리 목록 확인값 일치, 최근 업데이트 시각, outputStyle·model 있음, PATH 에 node 없음.
# 차이는 상태 파일의 followsOff 하나다(지난 동기화가 kw-data 설치 뒤 비활성화에 실패한 PC).
# 훅의 질문 7 은 실제 사용자 환경 변수 PYTHONUTF8 을 읽는다. 없으면 훅이 동기화 단계 5 를 호출해 실제 사용자 환경 변수를 바꾸므로
# 그때는 훅을 실행하지 않고 실패로 적는다.
function New-QuietPc([string]$Name, [string[]]$StateLines) {
    $dir = Join-Path $tmp $Name
    $ct = New-FakeControlTower -Root (Join-Path $dir 'ct') -Manifest (New-TestManifest -Required @($build) -Suggested @([ordered]@{ id = $data; follows = $devops }))
    $pc = New-FakePc -Version $curVersion -Root (Join-Path $dir 'pc') -Installed @($ctId, $build, $data) -SuggestedDone @($devops)
    $sp = Join-Path $pc.Config 'settings.json'
    $s = Get-Content -LiteralPath $sp -Raw -Encoding UTF8 | ConvertFrom-Json
    $s.extraKnownMarketplaces.'kiwoom-ax' | Add-Member autoUpdate $true -Force
    $s | Add-Member outputStyle 'Concise' -Force
    Write-FakePcJson $sp $s
    # 외부 마켓플레이스의 자동 업데이트가 켜져 있으면 훅이 동기화 단계 11 을 호출한다. 이미 비활성화한 PC 로 둔다.
    $kp = Join-Path $pc.Plugins 'known_marketplaces.json'
    $k = Get-Content -LiteralPath $kp -Raw -Encoding UTF8 | ConvertFrom-Json
    foreach ($p in @($k.PSObject.Properties | Where-Object { $_.Name -ne 'kiwoom-ax' })) { $p.Value | Add-Member autoUpdate $false -Force }
    Write-FakePcJson $kp $k
    [System.IO.File]::WriteAllText((Join-Path $pc.Config 'CLAUDE.md'),
        "# BEGIN AX 설치 (자동 생성 블록이므로 직접 고치지 마십시오)`n@kw-ax/claude-md-ko.md`n# END AX 설치`n`n# BEGIN global-memory (자동 생성 블록이므로 직접 고치지 마십시오)`n@global-memory/MEMORY.md`n# END global-memory`n",
        [System.Text.UTF8Encoding]::new($false))
    New-Item -ItemType Directory -Force -Path (Join-Path $pc.Config 'global-memory') | Out-Null
    [System.IO.File]::WriteAllText((Join-Path $pc.Config 'global-memory\MEMORY.md'), "# 전역 메모리 목차`n", [System.Text.UTF8Encoding]::new($false))
    $md5 = [System.Security.Cryptography.MD5]::Create()
    $req = [System.BitConverter]::ToString($md5.ComputeHash([System.IO.File]::ReadAllBytes((Join-Path $ct 'requirements.txt')))).Replace('-', '')
    $md5.Dispose()
    $lines = @("suggestedDone=$devops", "requirements=$req", "refreshed=$([datetime]::Now.ToString('o'))") + $StateLines
    [System.IO.File]::WriteAllLines((Join-Path $pc.Config 'kw-control-tower.state'), [string[]]$lines, [System.Text.UTF8Encoding]::new($false))
    return @{ Pc = $pc; Ct = $ct }
}
$pyUtf8 = [Environment]::GetEnvironmentVariable('PYTHONUTF8', 'User')
Check '전제: 실제 사용자 환경 변수 PYTHONUTF8 이 있다(없으면 훅이 단계 5 로 실제 환경 변수를 바꾸므로 아래를 실행하지 않는다)' { $null -ne $pyUtf8 }
if ($null -ne $pyUtf8) {
    $q = New-QuietPc 'hook-quiet' @()
    $h0 = Invoke-FakePcSessionCheck -Pc $q.Pc -PluginRoot $q.Ct
    Check 'followsOff 없는 같은 PC: 훅이 오류 기록 없이 끝나고 동기화를 호출하지 않는다(가짜 claude 호출·동기화 기록 없음)' {
        ($h0.ExitCode -eq 0) -and -not $h0.Error -and ($h0.Calls.Count -eq 0) -and -not $h0.SyncLog -and ($h0.Output -notmatch 'systemMessage')
    }
    Check 'followsOff 없는 같은 PC: 훅이 네트워크 확인(curl·git)을 시도하지 않는다' { $h0.CurlCalls.Count -eq 0 }

    $q = New-QuietPc 'hook-follows-off' @("followsOff=$data")
    $h1 = Invoke-FakePcSessionCheck -Pc $q.Pc -PluginRoot $q.Ct
    Check 'followsOff=kw-data 만 있는 PC: 훅이 오류 기록 없이 끝난다' { ($h1.ExitCode -eq 0) -and -not $h1.Error }
    Check 'followsOff=kw-data 만 있는 PC: 훅이 동기화를 호출해 claude plugin disable kw-data 가 실행되고 kw-data 가 비활성화(false)된다' {
        (Called $h1 "^plugin disable $([regex]::Escape($data))( |$)") -and ($h1.Enabled.$data -eq $false)
    }
    Check 'followsOff=kw-data 만 있는 PC: 성공 뒤 상태 파일의 followsOff 가 비고 suggestedDone 에 kw-data 가 적힌다' {
        (-not $h1.State['followsOff']) -and ($h1.SuggestedDone -contains $data)
    }
    Check 'followsOff=kw-data 만 있는 PC: 훅이 네트워크 확인(curl·git)을 시도하지 않는다' { $h1.CurlCalls.Count -eq 0 }

    # 권장 목록에 없는 ID 가 followsOff 에 남으면 훅이 세션마다 동기화를 호출하게 된다. 동기화 단계 2 가 지운 뒤에는 호출하지 않아야 한다.
    $q = New-QuietPc 'hook-off-not-listed' @('followsOff=x@y')
    $s = Invoke-FakePcSync -Pc $q.Pc -PluginRoot $q.Ct -Steps '2'
    $h2 = Invoke-FakePcSessionCheck -Pc $q.Pc -PluginRoot $q.Ct
    Check 'followsOff=x@y(목록 밖)인 PC: 동기화 단계 2 뒤 followsOff 가 비고, 다음 세션 점검 훅이 동기화를 호출하지 않는다(가짜 claude 호출·동기화 기록 없음)' {
        (-not $s.State['followsOff']) -and ($h2.ExitCode -eq 0) -and -not $h2.Error -and ($h2.Calls.Count -eq 0) -and -not $h2.SyncLog
    }
    # 실행 시간은 이 단위의 완료 기준이 아니다(단위 7a 에서 측정한다). 기록만 남긴다.
    Write-Host "  참고 훅 프로그램 전체 실행 시간: followsOff 없음 $($h0.ElapsedMs)ms, followsOff 있음 $($h1.ElapsedMs)ms. 훅 자체 시간 기록(200ms 초과 때만): [$("$($h0.Slow)".Trim())] / [$("$($h1.Slow)".Trim())]"
}

Write-Host '(6) 설치기와 닿는 통로: param 블록과 경로'
function Get-ParamText([string]$Text) {
    $tokens = $null; $errs = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseInput($Text, [ref]$tokens, [ref]$errs)
    if ($errs.Count -gt 0) { throw "구문 오류: $($errs[0].Message)" }
    return $ast.ParamBlock.Extent.Text
}
$syncPath = Join-Path $repo 'plugins\kw-control-tower\scripts\sync.ps1'
$base = (& git -C $repo show 'b96e54f:plugins/kw-control-tower/scripts/sync.ps1') -join "`n"
Check 'sync.ps1 이 plugins\kw-control-tower\scripts\sync.ps1 에 있다' { Test-Path -LiteralPath $syncPath }
Check 'sync.ps1 의 param 블록이 b96e54f 와 글자 그대로 같다(줄바꿈 무시)' {
    $now = Get-ParamText ([System.IO.File]::ReadAllText($syncPath))
    $was = Get-ParamText $base
    ($now -replace "`r", '') -eq ($was -replace "`r", '')
}

if ($IncludeExisting) {
    Write-Host '기존 검사'
    $ps7 = (Get-Process -Id $PID).Path
    foreach ($t in @('tests\test_control_tower.ps1', 'tests\test_plugin_updates.ps1')) {
        $out = & $ps7 -NoProfile -File (Join-Path $repo $t) 2>&1
        $code = $LASTEXITCODE
        $last = @($out | ForEach-Object { "$_" } | Where-Object { $_ -match '^통과 ' })[-1]
        Check "$t 가 통과한다 ($last)" { $code -eq 0 }
    }
}

Write-Host '실제 사용자 폴더'
Check "실제 $realCfg 의 settings.json·installed_plugins.json·상태 파일 수정 시각이 시험 전과 같다" {
    @($realFiles | Where-Object { $realBefore[$_] -ne $(if (Test-Path -LiteralPath $_) { (Get-Item -LiteralPath $_).LastWriteTimeUtc.Ticks } else { 0 }) }).Count -eq 0
}

Get-ChildItem -LiteralPath $tmp -Recurse -Force -File -ErrorAction SilentlyContinue | ForEach-Object { $_.Attributes = 'Normal' }
Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
Write-Host ''
if ($script:FailList.Count -eq 0) { Write-Host "통과 $($script:Pass) 건, 실패 없음"; exit 0 }
Write-Host "통과 $($script:Pass) 건, 실패 $($script:FailList.Count) 건"
foreach ($f in $script:FailList) { Write-Host "  - $f" }
exit 1
