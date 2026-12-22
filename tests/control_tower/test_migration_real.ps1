# 실제 플러그인 폴더로 0.1.1 PC 를 새 구조로 전환하는 시험(재건축 계획 단위 7a, 설계 8.3 표의 시나리오 8개).
#
#   pwsh -NoProfile -File tests/control_tower/test_migration_real.ps1 [-Quick] [-ReportPath <md 경로>]
#
# 가짜 PC 는 fake_pc.ps1(단위 1 도우미)의 New-FakePc 로 만든다. USERPROFILE 과 CLAUDE_CONFIG_DIR 이 임시 폴더를 가리키고, claude 명령은
# 호출 인자를 기록하고 설치 기록과 설정만 고치는 가짜 프로그램이다. 실제 claude 로 설치·업데이트·제거·비활성화를 확인하지 않았으므로
# 그 동작은 「확인하지 못함」으로 보고한다(실제 claude 확인은 단위 7b 의 승인 대상).
#
# 이전 릴리즈(0.1.1)는 b96e54f 의 .claude-plugin 과 plugins 이다. 새 릴리즈는 이 작업 공간의 .claude-plugin 과 plugins 를 복사하고
# marketplace.json 의 버전 값만 0.2.0 으로 바꾼 것이다(버전 올리기는 릴리즈 PR 의 몫이라 저장소 파일은 고치지 않는다).
# 동기화는 단계 2·3 만 실행한다. 파이썬 라이브러리, 사용자 환경 변수, Node.js 를 다루는 단계는 실제 PC 를 바꾸므로 실행하지 않는다.
# 세션 점검 훅은 동기화 파일을 기록만 하는 대체 파일로 바꾼 컨트롤 타워 복사본으로 실행한다(실제 PC 를 바꾸는 단계가 실행되지 않게).
#
# 임시 폴더 이름에 공백과 한글을 넣는다(빈틈 점검표 「경로↔훅·동기화」). 모든 가짜 PC·동기화·세션 점검 훅이 그 경로에서 실행된다.
#
# 각 세션 뒤에 설계 2절 실패 기준의 스킬(문서 형식 스킬 6개, designing-kiwoom-frontend, starting-feature-repo, saving-work)과 가짜 PC 에
# 복사된 사내 지침에 적힌 스킬 이름이 「설치 기록에 있고, 활성화되어 있고, 설치 폴더의 skills 아래 SKILL.md 가 있는」 스킬로 해석되는지 본다.
#
# 결과는 -ReportPath(기본 리더 작업 공간의 .kdev\report\migration.md)에 쓴다. 빈 값을 주면 쓰지 않는다.
# -Quick 은 세션 점검 훅 시간 측정을 3회로 줄인다(기본 10회).
param(
    [switch]$Quick,
    [string]$ReportPath = 'D:\projects\kw-plugins\.claude\worktrees\rebuild\.kdev\report\migration.md',
    [string]$OldCommit = 'b96e54f'
)
Set-StrictMode -Off
$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [System.Text.UTF8Encoding]::new($false)
. (Join-Path $PSScriptRoot 'fake_pc.ps1')
$repo = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$u8 = [System.Text.UTF8Encoding]::new($false)
$started = Get-Date
Add-Type -AssemblyName System.IO.Compression.FileSystem

$script:Pass = 0; $script:FailList = @(); $script:Rows = [System.Collections.ArrayList]::new(); $script:Scenario = ''
function Check([string]$Name, [scriptblock]$Body) {
    $ok = $false; $why = ''
    try { $ok = [bool](& $Body) } catch { $why = " ($($_.Exception.Message))" }
    if ($ok) { $script:Pass++; Write-Host "  ok   $Name" } else { $script:FailList += "[$script:Scenario] $Name"; Write-Host "  FAIL $Name$why" -ForegroundColor Red }
    [void]$script:Rows.Add([pscustomobject]@{ Scenario = $script:Scenario; Name = $Name; Ok = $ok; Why = $why })
}
function Note([string]$Text) { Write-Host "  참고 $Text"; [void]$script:Rows.Add([pscustomobject]@{ Scenario = $script:Scenario; Name = $Text; Ok = $null; Why = '' }) }

# 실제 사용자 설정 파일의 수정 시각. 끝에서 바뀌지 않았는지 본다. 같은 PC 에서 클로드 코드를 쓰는 중이면 그 프로그램이 바꿀 수 있다.
$realCfg = Join-Path ([Environment]::GetFolderPath('UserProfile')) '.claude'
$realFiles = @((Join-Path $realCfg 'settings.json'), (Join-Path $realCfg 'plugins\installed_plugins.json'), (Join-Path $realCfg 'kw-control-tower.state'),
               (Join-Path $realCfg 'kw-ax\claude-md-ko.md'), (Join-Path $realCfg 'CLAUDE.md'))
$realBefore = @{}; foreach ($f in $realFiles) { $realBefore[$f] = if (Test-Path -LiteralPath $f) { (Get-Item -LiteralPath $f).LastWriteTimeUtc.Ticks } else { 0 } }

$tmp = Join-Path ([System.IO.Path]::GetTempPath()) ("kw u7a 전환 시험 " + [guid]::NewGuid().ToString('n').Substring(0, 8))
New-Item -ItemType Directory -Force -Path $tmp | Out-Null
# 시험이 도중에 멈춰도 임시 폴더를 지운다.
trap {
    Get-ChildItem -LiteralPath $tmp -Recurse -Force -File -ErrorAction SilentlyContinue | ForEach-Object { $_.Attributes = 'Normal' }
    Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
    break
}

$ctId = 'kw-control-tower@kiwoom-ax'
$doc = 'kw-doc-formats@kiwoom-ax'; $devops = 'kw-devops@kiwoom-ax'; $dash = 'kw-dashboard@kiwoom-ax'; $design = 'kw-design@kiwoom-ax'; $gh = 'kw-github@kiwoom-ax'
$office = 'kw-office@kiwoom-ax'; $data = 'kw-data@kiwoom-ax'; $build = 'kw-build@kiwoom-ax'
$oldFive = @($doc, $devops, $dash, $design, $gh)
$newThree = @($office, $data, $build)
$docSkills = @('common', 'docx', 'hwp', 'pdf', 'pptx', 'xlsx')
$mustSkills = @('designing-kiwoom-frontend', 'starting-feature-repo', 'saving-work')

function Read-JsonFile([string]$Path) { Get-Content -LiteralPath $Path -Raw -Encoding UTF8 | ConvertFrom-Json }
function Has($R, [string]$Id) { $null -ne $R.Installed.PSObject.Properties[$Id] }
function Called($R, [string]$Pattern) { @($R.Calls | Where-Object { $_ -match $Pattern }).Count -gt 0 }

# 사내 지침에 적힌 스킬 이름. 역따옴표 안 전체가 스킬 이름 형태이거나 「<이름> 스킬」로 적힌 것이다. 「플러그인:스킬」 형태면 스킬 이름만 쓴다.
function Get-TemplateSkillNames([string]$Text) {
    $names = [System.Collections.Generic.SortedSet[string]]::new()
    foreach ($m in [regex]::Matches($Text, '`(?:[a-z0-9-]+:)?([a-z][a-z0-9]*(?:-[a-z0-9]+)+)`')) { [void]$names.Add($m.Groups[1].Value) }
    foreach ($m in [regex]::Matches($Text, '(?<![\w/.-])(?:[a-z0-9-]+:)?([a-z][a-z0-9]*(?:-[a-z0-9]+)+)`?\s*스킬')) { [void]$names.Add($m.Groups[1].Value) }
    return @($names)
}

# 가짜 PC 에서 쓸 수 있는 스킬: 설치 기록에 있고, settings.json 에서 활성화(true)이고, 설치 폴더의 skills\<폴더>\SKILL.md 가 있는 것.
# 돌려주는 값은 스킬 이름 → 그 스킬을 주는 플러그인 ID 목록이다. 이름은 SKILL.md 머리의 name 이고, 없으면 폴더 이름이다.
function Get-ActiveSkills($Pc) {
    $out = @{}
    $ipFile = Join-Path $Pc.Plugins 'installed_plugins.json'
    if (-not (Test-Path -LiteralPath $ipFile)) { return $out }
    $ip = Read-JsonFile $ipFile
    $set = Read-JsonFile (Join-Path $Pc.Config 'settings.json')
    foreach ($p in @($ip.plugins.PSObject.Properties)) {
        if ($set.enabledPlugins.($p.Name) -ne $true) { continue }
        $path = "$(@($p.Value)[0].installPath)"
        $skills = Join-Path $path 'skills'
        if (-not $path -or -not (Test-Path -LiteralPath $skills)) { continue }
        foreach ($d in Get-ChildItem -LiteralPath $skills -Directory) {
            $md = Join-Path $d.FullName 'SKILL.md'
            if (-not (Test-Path -LiteralPath $md)) { continue }
            $name = $d.Name
            $head = [regex]::Match((Get-Content -LiteralPath $md -Raw -Encoding UTF8), '(?s)^\uFEFF?---\s*\n(.*?)\n---')
            if ($head.Success) { $n = [regex]::Match($head.Groups[1].Value, '(?m)^name:\s*["'']?([^"''\r\n]+)'); if ($n.Success) { $name = $n.Groups[1].Value.Trim() } }
            if (-not $out.ContainsKey($name)) { $out[$name] = @() }
            $out[$name] += $p.Name
        }
    }
    return $out
}

# 세션 하나가 끝난 뒤 실패 기준 스킬과 사내 지침의 스킬 이름이 모두 해석되는지 확인한다.
function Test-SessionSkills($Pc, [string]$Label) {
    $active = Get-ActiveSkills $Pc
    $tpl = Get-Content -LiteralPath (Join-Path $Pc.Config 'kw-ax\claude-md-ko.md') -Raw -Encoding UTF8
    $named = Get-TemplateSkillNames $tpl
    $missDoc = @($docSkills | Where-Object { -not $active.ContainsKey($_) })
    $missMust = @($mustSkills | Where-Object { -not $active.ContainsKey($_) })
    $missTpl = @($named | Where-Object { -not $active.ContainsKey($_) })
    Check "$Label 뒤: 문서 형식 스킬 6개를 쓸 수 있다 $(if ($missDoc) { '(없음: ' + ($missDoc -join ', ') + ')' })" { $missDoc.Count -eq 0 }
    Check "$Label 뒤: designing-kiwoom-frontend·starting-feature-repo·saving-work 를 쓸 수 있다 $(if ($missMust) { '(없음: ' + ($missMust -join ', ') + ')' })" { $missMust.Count -eq 0 }
    Check "$Label 뒤: 가짜 PC 의 사내 지침에 적힌 스킬 이름($($named -join ', '))이 모두 해석된다 $(if ($missTpl) { '(없음: ' + ($missTpl -join ', ') + ')' })" { ($named.Count -gt 0) -and ($missTpl.Count -eq 0) }
    return $active
}

# --- 릴리즈 준비 ----------------------------------------------------------------
$old = Join-Path $tmp 'release-0.1.1'
$zip = Join-Path $tmp 'old.zip'
& git -C $repo archive --format=zip -o $zip $OldCommit .claude-plugin plugins
if ($LASTEXITCODE -ne 0) { throw "git archive 실패: $OldCommit" }
[System.IO.Compression.ZipFile]::ExtractToDirectory($zip, $old)

function New-Release([string]$Dir, [string[]]$Drop = @()) {
    New-Item -ItemType Directory -Force -Path $Dir | Out-Null
    Copy-Item -LiteralPath (Join-Path $repo '.claude-plugin') -Destination $Dir -Recurse -Force
    Copy-Item -LiteralPath (Join-Path $repo 'plugins') -Destination $Dir -Recurse -Force
    $mkPath = Join-Path $Dir '.claude-plugin\marketplace.json'
    $mk = Read-JsonFile $mkPath
    $mk.plugins = @($mk.plugins | Where-Object { $Drop -notcontains "$($_.name)@kiwoom-ax" })
    foreach ($p in $mk.plugins) { $p | Add-Member -NotePropertyName version -NotePropertyValue '0.2.0' -Force }
    [System.IO.File]::WriteAllText($mkPath, ($mk | ConvertTo-Json -Depth 20), $u8)
    foreach ($id in $Drop) { Remove-Item -LiteralPath (Join-Path $Dir "plugins\$(($id -split '@')[0])") -Recurse -Force }
}
$new = Join-Path $tmp 'release-0.2.0'
New-Release $new
# 다음 릴리즈: 이전 플러그인 5개의 폴더와 마켓플레이스 항목을 지운 릴리즈(계획 단위 8 「다음 릴리즈」).
$next = Join-Path $tmp 'release-next'
New-Release $next -Drop $oldFive
$newTemplate = (Get-Content -LiteralPath (Join-Path $repo 'plugins\kw-control-tower\templates\claude-md-ko.md') -Raw -Encoding UTF8) -replace "`r", ''

function Start-Migration([string]$Name, [hashtable]$Pc = @{}, [string]$Source = $new, [string]$Fail1 = '', [string]$Fail2 = '', [scriptblock]$Between) {
    # 0.1.1 가짜 PC 를 만들고 새 릴리즈를 받은 뒤 세션 2번(동기화 단계 2·3)을 실행한다. $Between 은 두 세션 사이에 실행한다.
    $pcArgs = @{ Version = '0.1.1'; Root = (Join-Path $tmp "$Name\가짜 PC"); Source = $old } + $Pc
    $pc = New-FakePc @pcArgs
    Set-FakeMarketplace -Pc $pc -Source $Source
    $s1 = Invoke-FakePcSync -Pc $pc -PluginRoot (Get-FakeInstallPath $pc $ctId) -Steps '2,3' -Fail $Fail1 -TimeoutSeconds 300
    $s1.Pc = $pc
    if ($Between) { & $Between $pc $s1 }
    $s2 = Invoke-FakePcSync -Pc $pc -PluginRoot (Get-FakeInstallPath $pc $ctId) -Steps '2,3' -Fail $Fail2 -TimeoutSeconds 300
    $s2.Pc = $pc
    return @{ S1 = $s1; S2 = $s2; Pc = $pc }
}

# 가드 하나를 가짜 PC 의 홈으로 실행해 결과를 돌려준다. 'allow'(출력 없음)·'deny'·'rewrite'·'broken'.
function Invoke-Guard([string]$Hook, $Pc, [string]$Cwd, [string]$Command) {
    if (-not (Test-Path -LiteralPath $Hook)) { return "broken(훅 파일 없음: $Hook)" }
    $psi = [System.Diagnostics.ProcessStartInfo]::new('python')
    $psi.ArgumentList.Add($Hook)
    $psi.UseShellExecute = $false; $psi.RedirectStandardInput = $true; $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
    $psi.StandardOutputEncoding = $u8; $psi.StandardErrorEncoding = $u8; $psi.StandardInputEncoding = $u8
    $psi.WorkingDirectory = $Cwd
    foreach ($k in @($psi.Environment.Keys)) { if ($k -like 'CLAUDE_*' -or $k -like 'GIT_*' -or $k -like 'GH_*') { [void]$psi.Environment.Remove($k) } }
    foreach ($k in @('USERPROFILE', 'HOME', 'CLAUDE_CONFIG_DIR', 'APPDATA', 'LOCALAPPDATA')) { $psi.Environment[$k] = $Pc.Env[$k] }
    $psi.Environment['GIT_CONFIG_NOSYSTEM'] = '1'; $psi.Environment['GIT_TERMINAL_PROMPT'] = '0'; $psi.Environment['GIT_ALLOW_PROTOCOL'] = 'file'
    $psi.Environment['PYTHONIOENCODING'] = 'utf-8'
    $psi.Environment['PATH'] = (@($env:PATH -split ';' | Where-Object { $_ -and -not (Test-Path -LiteralPath (Join-Path $_ 'gh.exe')) }) -join ';')
    $payload = @{ session_id = 'u7a'; cwd = $Cwd; hook_event_name = 'PreToolUse'; tool_name = 'Bash'; permission_mode = 'default'
                  tool_input = @{ command = $Command; description = 't' } } | ConvertTo-Json -Depth 5 -Compress
    $p = [System.Diagnostics.Process]::Start($psi)
    $p.StandardInput.Write($payload); $p.StandardInput.Close()
    $o = $p.StandardOutput.ReadToEndAsync(); $e = $p.StandardError.ReadToEndAsync()
    if (-not $p.WaitForExit(120000)) { try { $p.Kill($true) } catch { }; return 'broken(제한 시간)' }
    $p.WaitForExit()
    $out = $o.Result.Trim()
    if ($p.ExitCode -ne 0) { return "broken(종료 코드 $($p.ExitCode): $($e.Result.Trim()))" }
    if (-not $out) { return 'allow' }
    try { $h = ($out | ConvertFrom-Json).hookSpecificOutput } catch { return "broken($out)" }
    if ($null -ne $h.PSObject.Properties['updatedInput']) { return 'rewrite' }
    if ($h.permissionDecision -eq 'deny') { if ("$($h.permissionDecisionReason)".StartsWith('이 명령은 다음처럼 고쳐 실행해야 합니다')) { return 'rewrite' } ; return 'deny' }
    return "broken($out)"
}

# 가짜 PC 에 설치된 플러그인의 가드를 실행한다. 설치되어 있지 않으면 'broken(설치 안 됨)'.
function Invoke-InstalledGuard($Pc, [string]$Id, [string]$Rel, [string]$Command) {
    $path = Get-FakeInstallPath $Pc $Id
    if (-not $path) { return "broken($Id 설치 안 됨)" }
    return Invoke-Guard (Join-Path $path $Rel) $Pc $guardRepo $Command
}

# 가드 실행용 KiwoomAX 도구 코드 저장소(origin 주소만 GitHub 이고 접속하지 않는다).
$guardRepo = Join-Path $tmp '가드 저장소'
New-Item -ItemType Directory -Force -Path $guardRepo | Out-Null
$gitEnv = @('-c', 'user.name=t', '-c', 'user.email=t@example.com', '-c', 'core.autocrlf=false')
& git -C $guardRepo init -q -b main | Out-Null
& git -C $guardRepo remote add origin 'https://github.com/KiwoomAX/kw-tool.git'
& git -C $guardRepo @gitEnv commit -q --allow-empty -m first | Out-Null
& git -C $guardRepo update-ref refs/remotes/origin/main HEAD
$forceMain = 'git push --force origin main'

# --- 시나리오 1·2: 세션 2번, 첫 세션만 -----------------------------------------------
$script:Scenario = '1·2 세션 2번 / 첫 세션만'
Write-Host "시나리오 $script:Scenario"
$guardAfter1 = @{}
$x = Start-Migration 'mig-two' -Between {
    param($pc, $s1)
    # 시나리오 7: 두 가드가 함께 활성화된 상태(새 컨트롤 타워의 기록 보호 훅과 이전 kw-github 가드).
    $guardAfter1.History = Invoke-InstalledGuard $pc $ctId 'hooks\history-guard.py' $forceMain
    $guardAfter1.Old = Invoke-InstalledGuard $pc $gh 'hooks\git_guard.py' $forceMain
    $guardAfter1.Active = Get-ActiveSkills $pc
    $guardAfter1.Template = Get-Content -LiteralPath (Join-Path $pc.Config 'kw-ax\claude-md-ko.md') -Raw -Encoding UTF8
    $guardAfter1.Ct = Get-FakeInstallPath $pc $ctId
}
$s1 = $x.S1; $s2 = $x.S2; $migTwo = $x.Pc
Check '첫 세션만: 이전 컨트롤 타워가 컨트롤 타워와 이전 플러그인 5개를 0.2.0 으로 업데이트한다' {
    @(@($ctId) + $oldFive | Where-Object { "$(@($s1.Installed.$_)[0].version)" -ne '0.2.0' }).Count -eq 0
}
Check '첫 세션만: 새 사내 지침(이 작업 공간의 templates/claude-md-ko.md)을 곧바로 복사한다' { ($guardAfter1.Template -replace "`r", '') -eq $newTemplate }
Check '첫 세션만: 이전 플러그인을 제거하지 않고 새 플러그인을 아직 설치하지 않는다' { (@($oldFive | Where-Object { -not (Has $s1 $_) }).Count -eq 0) -and (@($newThree | Where-Object { Has $s1 $_ }).Count -eq 0) }
Check '첫 세션만: 실패 없이 끝난다(종료 코드 0)' { $s1.ExitCode -eq 0 }
# 첫 세션 뒤 상태는 Between 에서 본 값으로 판정한다(두 번째 세션이 이미 실행되었으므로).
$missTpl = @(Get-TemplateSkillNames $guardAfter1.Template | Where-Object { -not $guardAfter1.Active.ContainsKey($_) })
$missAll = @(($docSkills + $mustSkills) | Where-Object { -not $guardAfter1.Active.ContainsKey($_) })
Check "첫 세션 뒤: 실패 기준 스킬을 모두 쓸 수 있다 $(if ($missAll) { '(없음: ' + ($missAll -join ', ') + ')' })" { $missAll.Count -eq 0 }
Check "첫 세션 뒤: 새 사내 지침의 스킬 이름이 이전 플러그인 스킬로 해석된다 $(if ($missTpl) { '(없음: ' + ($missTpl -join ', ') + ')' })" {
    $names = @(Get-TemplateSkillNames $guardAfter1.Template)
    ($names.Count -gt 0) -and ($missTpl.Count -eq 0) -and
        (@($names | Where-Object { @($guardAfter1.Active[$_] | Where-Object { $oldFive -contains $_ -or $_ -eq $ctId }).Count -eq 0 }).Count -eq 0)
}
Check '세션 2번: 새 플러그인 3개가 설치·활성화된다' { @($newThree | Where-Object { -not (Has $s2 $_) -or ($s2.Enabled.$_ -ne $true) }).Count -eq 0 }
Check '세션 2번: 이전 플러그인 5개가 모두 제거된다' { @($oldFive | Where-Object { Has $s2 $_ }).Count -eq 0 }
Check '세션 2번: 실패 없이 끝난다(종료 코드 0)' { $s2.ExitCode -eq 0 }
$null = Test-SessionSkills $migTwo '세션 2번의 두 번째 세션'

# --- 시나리오 3: kw-build 설치 실패 ----------------------------------------------------
$script:Scenario = '3 kw-build 설치 실패'
Write-Host "시나리오 $script:Scenario"
$x = Start-Migration 'mig-build-fail' -Fail2 "install $build"
$s2 = $x.S2
Check 'kw-design·kw-github·kw-devops·kw-dashboard 가 남아 있다' { @(@($design, $gh, $devops, $dash) | Where-Object { -not (Has $s2 $_) }).Count -eq 0 }
Check '실패를 보고한다(종료 코드 1, "설치에 실패했습니다: kw-build")' { ($s2.ExitCode -eq 1) -and ($s2.Output -match "설치에 실패했습니다: $([regex]::Escape($build))") }
$null = Test-SessionSkills $x.Pc '설치 실패 세션'

# --- 시나리오 4: kw-devops 를 제거한 PC, 비활성화한 PC ----------------------------------
$script:Scenario = '4 kw-devops 제거·비활성화'
Write-Host "시나리오 $script:Scenario"
$all011 = @($ctId) + $script:FakePc011Required + $script:FakePc011Suggested
$x = Start-Migration 'mig-devops-removed' @{ Installed = @($all011 | Where-Object { $_ -ne $devops }) }
$s2 = $x.S2
Check '제거한 PC: kw-data 를 설치하지 않고 suggestedDone 에 적는다' { -not (Has $s2 $data) -and -not (Called $s2 'install kw-data') -and ($s2.SuggestedDone -contains $data) }
Check '제거한 PC: kw-build·kw-office 는 설치된다' { (Has $s2 $build) -and (Has $s2 $office) }
$null = Test-SessionSkills $x.Pc '제거한 PC 의 두 번째 세션'
$x = Start-Migration 'mig-devops-off' @{ Disabled = @($devops) }
$s2 = $x.S2
Check '비활성화한 PC: kw-data 를 설치한 뒤 비활성화한다' { (Has $s2 $data) -and ($s2.Enabled.$data -eq $false) -and (Called $s2 "^plugin disable $([regex]::Escape($data))( |$)") }
Check '비활성화한 PC: 실패 없이 끝난다(종료 코드 0)' { $s2.ExitCode -eq 0 }
$null = Test-SessionSkills $x.Pc '비활성화한 PC 의 두 번째 세션'

# --- 시나리오 5: kw-design 을 비활성화해 두었던 PC -----------------------------------------
# 결정 기록 2026-12-16 「단위 1 기준 발견 처리」: kw-design 은 0.1.1 필수라 첫 세션의 이전 동기화가 다시 활성화한다. 따라서 두 번째
# 세션에 kw-build 활성화 알림은 나타나지 않는 것이 기대값이다(「알림 없음(이전 동기화가 이미 활성화)」).
$script:Scenario = '5 kw-design 비활성화'
Write-Host "시나리오 $script:Scenario"
$x = Start-Migration 'mig-design-off' @{ Disabled = @($design) }
$s1 = $x.S1; $s2 = $x.S2
Check '첫 세션의 이전 동기화가 kw-design 을 다시 활성화한다' { $s1.Enabled.$design -eq $true }
Check '두 번째 세션: kw-build 활성화를 「다시 활성화한 것」에 적지 않는다(이전 동기화가 이미 활성화)' { $s2.Output -notmatch "$([regex]::Escape($build)) \(이전 이름일 때" }
Check '두 번째 세션: kw-build 는 설치·활성화된다' { (Has $s2 $build) -and ($s2.Enabled.$build -eq $true) }
$null = Test-SessionSkills $x.Pc 'kw-design 비활성화 PC 의 두 번째 세션'

# --- 시나리오 6: 다음 릴리즈(이전 플러그인 삭제) 전까지 동기화하지 않은 PC -------------------
# 마켓플레이스에서 빠진 플러그인의 업데이트는 실제 claude 에서 실패한다. 가짜 claude 는 실패하지 않으므로 두 세션 모두 그 업데이트를
# 실패로 흉내 낸다. 실제 claude 의 실패 문구와 종료 코드는 확인하지 못했다.
$script:Scenario = '6 다음 릴리즈 전 미동기화 PC'
Write-Host "시나리오 $script:Scenario"
$oldFail = (@($oldFive | ForEach-Object { "update $_" }) -join ';')
$x = Start-Migration 'mig-next' -Source $next -Fail1 $oldFail -Fail2 $oldFail
$s1 = $x.S1; $s2 = $x.S2
$failRe = '플러그인을 업데이트하지 못했습니다: (kw-doc-formats|kw-devops|kw-dashboard|kw-design|kw-github)@kiwoom-ax'
Check '첫 세션: 이전 플러그인 업데이트 실패를 보고한다' { $s1.Output -match $failRe }
Check '첫 세션: 컨트롤 타워는 업데이트된다' { "$(@($s1.Installed.$ctId)[0].version)" -eq '0.2.0' }
Check '두 번째 세션: 이전 플러그인 업데이트 실패를 다시 보고하지 않는다' { $s2.Output -notmatch $failRe }
Check '두 번째 세션: 새 플러그인 3개 설치, 이전 플러그인 5개 제거' { (@($newThree | Where-Object { -not (Has $s2 $_) }).Count -eq 0) -and (@($oldFive | Where-Object { Has $s2 $_ }).Count -eq 0) }
Check '두 번째 세션: 실패 없이 끝난다(종료 코드 0)' { $s2.ExitCode -eq 0 }
$null = Test-SessionSkills $x.Pc '미동기화 PC 의 두 번째 세션'

# --- 시나리오 7: 두 가드가 함께 활성화된 상태 ---------------------------------------------
$script:Scenario = '7 두 가드 함께 활성화'
Write-Host "시나리오 $script:Scenario"
Check "첫 세션 뒤(kw-github 설치·활성화): 기록 보호 훅이 $forceMain 을 판정하지 않는다(출력 없음) -> $($guardAfter1.History)" { $guardAfter1.History -eq 'allow' }
Check "첫 세션 뒤: 이전 kw-github 가드가 거부한다 -> $($guardAfter1.Old)" { $guardAfter1.Old -eq 'deny' }
$h2 = Invoke-InstalledGuard $migTwo $ctId 'hooks\history-guard.py' $forceMain
$sv2 = Invoke-InstalledGuard $migTwo $build 'hooks\save_guard.py' $forceMain
Check "두 번째 세션 뒤(kw-github 제거): 기록 보호 훅이 거부한다 -> $h2" { $h2 -eq 'deny' }
Check "두 번째 세션 뒤: 저장 흐름 가드는 판정하지 않는다(기록 보호 훅 몫) -> $sv2" { $sv2 -eq 'allow' }

# --- 시나리오 8: 세션 점검 훅 시간 --------------------------------------------------------
# 훅 자체의 실행 시간(네트워크 시간 제외)은 훅이 200ms 를 넘을 때만 kw-control-tower.slow 에 적는다. 시험용 복사본에서는 그 조건을 0ms 로
# 바꿔 매번 적게 하고, 동기화 파일은 호출 인자만 적는 대체 파일로 바꾼다. 0.1.1(b96e54f) 훅은 0.1.1 가짜 PC 에서, 새 훅은 전환을 마친
# 가짜 PC(시나리오 1 의 PC)에서 번갈아 실행한다.
# 판정 기준: 새 훅 중앙값 ≤ 0.1.1 훅 중앙값 + max(10ms, 10%). 오차 허용 폭은 근거 없는 가정이다(리더가 정함). 200ms 를 넘으면 실패가
# 아니라 사용자 확인 사항으로 적는다(설계 2절).
$script:Scenario = '8 세션 점검 훅 시간'
Write-Host "시나리오 $script:Scenario"
function New-TimingCopy([string]$From, [string]$To) {
    Copy-Item -LiteralPath $From -Destination $To -Recurse
    [System.IO.File]::WriteAllText((Join-Path $To 'scripts\sync.ps1'), "Add-Content -LiteralPath (Join-Path `$env:FAKE_PC_ROOT 'sync-stub.log') -Value (`$args -join ' ')`nexit 0`n", $u8)
    $hookPath = Join-Path $To 'hooks\session-check.ps1'
    $text = [System.IO.File]::ReadAllText($hookPath)
    if (-not $text.Contains('ElapsedMilliseconds -gt 200)')) { throw "훅 자체 실행 시간 기록 조건(ElapsedMilliseconds -gt 200)을 찾지 못했습니다: $hookPath" }
    [System.IO.File]::WriteAllText($hookPath, $text.Replace('ElapsedMilliseconds -gt 200)', 'ElapsedMilliseconds -ge 0)'), [System.Text.UTF8Encoding]::new($false))
    return $To
}
$timing = @{ Old = @(); New = @(); OldTotal = @(); NewTotal = @() }
$timingError = ''
try {
    $pcOld = New-FakePc -Version '0.1.1' -Root (Join-Path $tmp 'timing\0.1.1 가짜 PC') -Source $old
    $ctOld = New-TimingCopy (Get-FakeInstallPath $pcOld $ctId) (Join-Path $tmp 'timing\ct 0.1.1')
    $ctNew = New-TimingCopy (Get-FakeInstallPath $migTwo $ctId) (Join-Path $tmp 'timing\ct 새')
    $n = if ($Quick) { 3 } else { 10 }
    for ($i = 0; $i -lt $n; $i++) {
        foreach ($k in 'Old', 'New') {
            $h = if ($k -eq 'Old') { Invoke-FakePcSessionCheck -Pc $pcOld -PluginRoot $ctOld } else { Invoke-FakePcSessionCheck -Pc $migTwo -PluginRoot $ctNew }
            $m = [regex]::Match("$($h.Slow)", '(\d+)ms')
            $timing[$k] += $(if ($m.Success) { [int]$m.Groups[1].Value } else { -1 })
            $timing["${k}Total"] += $h.ElapsedMs
        }
    }
} catch { $timingError = $_.Exception.Message }
function Get-Median([double[]]$V) { $s = @($V | Sort-Object); if ($s.Count -eq 0) { return -1 }; if ($s.Count % 2) { return $s[[int][math]::Floor($s.Count / 2)] }; return ($s[$s.Count / 2 - 1] + $s[$s.Count / 2]) / 2 }
$medOld = Get-Median $timing.Old; $medNew = Get-Median $timing.New
Check "훅 자체 실행 시간을 매번 측정했다 $(if ($timingError) { "($timingError)" })" { -not $timingError -and ($timing.Old.Count -gt 0) -and (@($timing.Old + $timing.New | Where-Object { $_ -lt 0 }).Count -eq 0) }
Check "전환 뒤 훅 자체 실행 시간 중앙값이 0.1.1 보다 늘지 않는다(새 $medNew ms, 0.1.1 $medOld ms, 허용 폭 max(10ms, 10%))" {
    ($medOld -ge 0) -and ($medNew -ge 0) -and ($medNew -le $medOld + [math]::Max(10, $medOld * 0.1))
}
if ($medNew -gt 200) { Note "새 훅 자체 실행 시간 중앙값 $medNew ms 가 200ms 를 넘는다. 실패가 아니라 사용자 확인 사항이다(설계 2절)." }
Note "훅 프로그램 전체 실행 시간 중앙값(프로그램 시작 포함): 0.1.1 $(Get-Median $timing.OldTotal) ms, 새 $(Get-Median $timing.NewTotal) ms. 측정 $($timing.Old.Count) 회."

# --- 실제 사용자 폴더 ---------------------------------------------------------------
$script:Scenario = '실제 사용자 폴더'
Check "실제 $realCfg 의 설정·설치 기록·상태·사내 지침 복사본·CLAUDE.md 수정 시각이 시험 전과 같다" {
    @($realFiles | Where-Object { $realBefore[$_] -ne $(if (Test-Path -LiteralPath $_) { (Get-Item -LiteralPath $_).LastWriteTimeUtc.Ticks } else { 0 }) }).Count -eq 0
}

Get-ChildItem -LiteralPath $tmp -Recurse -Force -File -ErrorAction SilentlyContinue | ForEach-Object { $_.Attributes = 'Normal' }
Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
$script:Scenario = '정리'
Check '임시 폴더를 지웠다' { -not (Test-Path -LiteralPath $tmp) }

# --- 보고서 -------------------------------------------------------------------------
if ($ReportPath) {
    $head = (& git -C $repo rev-parse --short HEAD).Trim()
    $lines = [System.Collections.ArrayList]::new()
    [void]$lines.Add('# 전환 시험 결과(단위 7a)')
    [void]$lines.Add('')
    [void]$lines.Add("실행: $($started.ToString('yyyy-MM-dd HH:mm')), PC $env:COMPUTERNAME, 작업 공간 $repo (commit $head), 이전 릴리즈 $OldCommit, 시험 파일 tests/control_tower/test_migration_real.ps1$(if ($Quick) { ' -Quick' }).")
    [void]$lines.Add("가짜 PC 경로: 시스템 임시 폴더 아래 「kw u7a 전환 시험 <번호>」(공백·한글 포함). 결과: 통과 $($script:Pass) 건, 실패 $($script:FailList.Count) 건.")
    [void]$lines.Add('')
    [void]$lines.Add('| 시나리오 | 확인 | 결과 |')
    [void]$lines.Add('|---|---|---|')
    foreach ($r in $script:Rows) {
        $res = if ($null -eq $r.Ok) { '참고' } elseif ($r.Ok) { '통과' } else { "실패$($r.Why)" }
        [void]$lines.Add("| $($r.Scenario) | $(($r.Name -replace '\|', '\|').Trim()) | $res |")
    }
    [void]$lines.Add('')
    [void]$lines.Add("세션 점검 훅 자체 실행 시간(ms): 0.1.1 [$($timing.Old -join ', ')], 새 [$($timing.New -join ', ')].")
    [void]$lines.Add('')
    [void]$lines.Add('## 확인하지 못한 항목')
    [void]$lines.Add('')
    [void]$lines.Add('- 실제 claude 의 plugin install·update·uninstall·disable 동작과 실패 문구. 모든 세션은 가짜 claude 로 실행했다(실제 claude 확인은 단위 7b 승인 대상).')
    [void]$lines.Add('- 다음 릴리즈 시나리오의 「마켓플레이스에서 빠진 플러그인의 업데이트 실패」는 가짜 claude 의 실패 흉내다.')
    [void]$lines.Add('- 클로드 코드가 SKILL.md 를 실제로 불러오는지. 스킬 해석은 설치 기록·활성화·설치 폴더의 SKILL.md 로 판정했다.')
    [void]$lines.Add('- kw-design 비활성화 PC 의 기대값은 결정 기록 2026-12-16 「단위 1 기준 발견 처리」대로 「알림 없음(이전 동기화가 이미 활성화)」이다(설계 8.3 표의 기대값 정정).')
    New-Item -ItemType Directory -Force -Path (Split-Path -Parent $ReportPath) | Out-Null
    [System.IO.File]::WriteAllLines($ReportPath, [string[]]$lines, $u8)
    Write-Host "보고서: $ReportPath"
}

Write-Host ''
if ($script:FailList.Count -eq 0) { Write-Host "통과 $($script:Pass) 건, 실패 없음"; exit 0 }
Write-Host "통과 $($script:Pass) 건, 실패 $($script:FailList.Count) 건"
foreach ($f in $script:FailList) { Write-Host "  - $f" }
exit 1
