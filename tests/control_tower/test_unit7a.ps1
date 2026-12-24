# 재건축 계획 단위 7a(목록·사내 지침·전환)의 완료 기준을 실행해 확인한다.
#
#   pwsh -NoProfile -File tests/control_tower/test_unit7a.ps1 [-Quick] [-SkipMigration] [-ReportPath <md 경로>]
#
# 항목 번호는 단위 7a 기준 번호다.
#   1  목록(manifest.json) 값이 계획 표와 같고, 단위 1 이 넓힌 형식(replacedBy 문자열·문자열 배열, suggested 의 follows 객체)을 지킨다.
#      빈 replacedBy 배열과 retiredSkills 의 배열 replacedBy 는 형식 검사가 거부한다(결정 기록 2026-12-16 「단위 1 판정 지적 처리」).
#   2  marketplace.json: 새 플러그인 3개 추가, 이전 플러그인 5개 항목은 fb6cb1e 그대로, 버전 값 변경 없음, 새 플러그인 설명 = plugin.json.
#   3  사내 지침 템플릿: 설계 6절 표대로 12문단, 스킬 이름만(플러그인 이름 없음), 적힌 스킬 이름이 새 플러그인 스킬 폴더에 있다.
#   4  test_migration_real.ps1 을 실행한다(설계 8.3 시나리오 8개, 실제 플러그인 폴더, 공백·한글 경로). -SkipMigration 으로 뺄 수 있다.
#   5  세션 점검 훅이 점검 질문 13(GitHub 로그인 안내)을 출력하지 않는다. 상태 파일 키별 쓰는 쪽·읽는 쪽 표. 훅 시간은 4 에서 잰다.
#   6·7·10  unit7a_guards.py 를 실행한다(기록 보호 훅 heredoc 단어 오탐과 대조, 명령 치환, --no-verify 범위).
#   8  금융투자협회 훅: 아래 입력 전부의 판정이 7888119(단위 7a 시작 전) 훅과 같고, 주소 문구가 든 입력은 모두 거부한다.
#      읽기 명령 인자의 주소 문구 거부는 결정상 거부(오탐 미대응)다(결정 기록 2026-12-21 「단위 7a 판정 불합격 2회」).
#   9  실행 정책: 훅 등록에 실행 정책 우회가 있고, 실행 정책이 제한된 환경에서도 훅과 훅이 호출하는 동기화가 실행된다.
#   11 hooks.json 의 if 조건 등록 여부(참고, 집계 제외. 결정 기록 2026-12-21 대로 채택하지 않음).
#   12 shared-repo-reviewer 에이전트가 가리키는 스크립트가 있다. ${CLAUDE_PLUGIN_ROOT} 치환 여부는 확인하지 못함으로 적는다.
#   13 이전 플러그인 5개 폴더가 fb6cb1e 와 같고, 리더 작업 공간과 원본 저장소의 git status 가 비어 있고, 실제 사용자 설정 파일 수정 시각이 그대로다.
#   D10 making-team-plugin 의 번호 목록이 1 부터 차례대로다.
#
# 실제 claude, 실제 동기화, 사내 서버, GitHub, 네트워크에 닿지 않는다. 세션 점검 훅은 동기화 파일을 기록만 하는 대체 파일로 바꾼
# 컨트롤 타워 복사본으로 가짜 PC 에서 실행한다. 임시 폴더는 시스템 임시 폴더 아래 새 폴더이고 끝에 지운다.
# -Quick 은 4·6 의 반복 수를 줄인다. 전체 실행은 15분 안에 끝나는 것을 목표로 한다.
param(
    [switch]$Quick,
    [switch]$SkipMigration,
    [string]$ReportPath = 'D:\projects\kw-plugins\.claude\worktrees\rebuild\.kdev\report\migration.md',
    [string]$OldCommit = 'fb6cb1e',
    [string]$LeaderPath = 'D:\projects\kw-plugins\.claude\worktrees\rebuild',
    [string]$OriginPath = 'D:\projects\kw-plugins'
)
Set-StrictMode -Off
$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [System.Text.UTF8Encoding]::new($false)
. (Join-Path $PSScriptRoot 'fake_pc.ps1')
$repo = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$ps7 = (Get-Process -Id $PID).Path
$u8 = [System.Text.UTF8Encoding]::new($false)
$ct = Join-Path $repo 'plugins\kw-control-tower'

$script:Pass = 0; $script:FailList = @()
function Check([string]$Name, [scriptblock]$Body) {
    $ok = $false; $why = ''
    try { $ok = [bool](& $Body) } catch { $why = " ($($_.Exception.Message))" }
    if ($ok) { $script:Pass++; Write-Host "  ok   $Name" } else { $script:FailList += $Name; Write-Host "  FAIL $Name$why" -ForegroundColor Red }
}
function Note([string]$Text) { Write-Host "  참고 $Text" }
function Read-JsonText([string]$Text) { $Text.TrimStart([char]0xFEFF) | ConvertFrom-Json }
function Read-JsonFile([string]$Path) { Get-Content -LiteralPath $Path -Raw -Encoding UTF8 | ConvertFrom-Json }
function Show-Git([string]$Spec) { $t = (& git -C $repo show $Spec) -join "`n"; if ($LASTEXITCODE -ne 0) { throw "git show 실패: $Spec" }; $t }

# 자식 프로그램을 제한 시간을 두고 실행해 (종료 코드, 출력) 을 돌려준다.
# 표준 입력은 늘 넘기고 닫는다(빈 값이면 빈 입력). 자식이 입력을 기다리며 멈추지 않게 하기 위해서다.
function Invoke-Child([string]$File, [string[]]$Arguments, [int]$TimeoutSeconds, [hashtable]$Env = @{}, [string]$StdIn = '', [string]$Cwd = $repo) {
    $psi = [System.Diagnostics.ProcessStartInfo]::new($File)
    foreach ($a in $Arguments) { $psi.ArgumentList.Add($a) }
    $psi.UseShellExecute = $false; $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true; $psi.RedirectStandardInput = $true
    $psi.StandardOutputEncoding = $u8; $psi.StandardErrorEncoding = $u8; $psi.StandardInputEncoding = $u8
    $psi.WorkingDirectory = $Cwd
    foreach ($k in $Env.Keys) { $psi.Environment[$k] = $Env[$k] }
    $p = [System.Diagnostics.Process]::Start($psi)
    $p.StandardInput.Write($StdIn); $p.StandardInput.Close()
    $o = $p.StandardOutput.ReadToEndAsync(); $e = $p.StandardError.ReadToEndAsync()
    if (-not $p.WaitForExit($TimeoutSeconds * 1000)) { try { $p.Kill($true) } catch { }; return @{ Code = -9; Out = "제한 시간 $TimeoutSeconds 초 초과" } }
    $p.WaitForExit()
    return @{ Code = $p.ExitCode; Out = ($o.Result + "`n" + $e.Result) }
}

# 실제 사용자 설정 파일의 수정 시각(13).
$realCfg = Join-Path ([Environment]::GetFolderPath('UserProfile')) '.claude'
$realFiles = @((Join-Path $realCfg 'settings.json'), (Join-Path $realCfg 'plugins\installed_plugins.json'), (Join-Path $realCfg 'kw-control-tower.state'),
               (Join-Path $realCfg 'kw-ax\claude-md-ko.md'), (Join-Path $realCfg 'CLAUDE.md'))
$realBefore = @{}; foreach ($f in $realFiles) { $realBefore[$f] = if (Test-Path -LiteralPath $f) { (Get-Item -LiteralPath $f).LastWriteTimeUtc.Ticks } else { 0 } }

$tmp = Join-Path ([System.IO.Path]::GetTempPath()) ("kw u7a 단위 시험 " + [guid]::NewGuid().ToString('n').Substring(0, 8))
New-Item -ItemType Directory -Force -Path $tmp | Out-Null
# 검사가 도중에 멈춰도 임시 폴더를 지운다.
trap {
    Get-ChildItem -LiteralPath $tmp -Recurse -Force -File -ErrorAction SilentlyContinue | ForEach-Object { $_.Attributes = 'Normal' }
    Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
    break
}

$ctId = 'kw-control-tower@kiwoom-ax'
$office = 'kw-office@kiwoom-ax'; $data = 'kw-data@kiwoom-ax'; $build = 'kw-build@kiwoom-ax'
$doc = 'kw-doc-formats@kiwoom-ax'; $devops = 'kw-devops@kiwoom-ax'; $dash = 'kw-dashboard@kiwoom-ax'; $design = 'kw-design@kiwoom-ax'; $gh = 'kw-github@kiwoom-ax'
$oldNames = @('kw-doc-formats', 'kw-devops', 'kw-dashboard', 'kw-design', 'kw-github')
$newNames = @('kw-office', 'kw-data', 'kw-build')

# ================================================================== 1. 목록
Write-Host '1. 목록(manifest.json)'
$mf = Read-JsonFile (Join-Path $ct 'manifest.json')
$mfBase = Read-JsonText (Show-Git "${OldCommit}:plugins/kw-control-tower/manifest.json")
$idRe = '^[A-Za-z0-9._-]+@[A-Za-z0-9._-]+$'
$dateRe = '^\d{4}-\d{2}-\d{2}$'

function Test-ManifestFormat($M) {
    # 단위 1 이 넓힌 목록 형식. 틀린 곳의 설명 목록을 돌려준다(비어 있으면 통과).
    $err = [System.Collections.ArrayList]::new()
    foreach ($k in 'marketplaces', 'required', 'suggested', 'retiredPlugins', 'retiredMarketplaces', 'retiredSkills', 'retiredHooks', 'defaultModel', 'minNodeVersion') {
        if ($null -eq $M.PSObject.Properties[$k]) { [void]$err.Add("항목 없음: $k") }
    }
    foreach ($r in @($M.required)) { if ($r -isnot [string] -or $r -notmatch $idRe) { [void]$err.Add("required 형식: $r") } }
    $sugIds = @()
    foreach ($s in @($M.suggested)) {
        if ($s -is [string]) { if ($s -notmatch $idRe) { [void]$err.Add("suggested 형식: $s") }; $sugIds += $s; continue }
        $names = @($s.PSObject.Properties.Name)
        if ((@($names | Where-Object { $_ -notin 'id', 'follows' }).Count -gt 0) -or ($s.id -isnot [string]) -or ($s.follows -isnot [string]) -or
            ($s.id -notmatch $idRe) -or ($s.follows -notmatch $idRe)) { [void]$err.Add("suggested 객체 형식: $($s | ConvertTo-Json -Compress)"); continue }
        $sugIds += $s.id
    }
    $willHave = @($M.required) + $sugIds + @($ctId)
    $retiredIds = @($M.retiredPlugins | ForEach-Object { $_.id })
    foreach ($s in @($M.suggested | Where-Object { $_ -isnot [string] })) { if ($retiredIds -notcontains $s.follows) { [void]$err.Add("follows 가 폐기 목록에 없음: $($s.follows)") } }
    foreach ($p in @($M.retiredPlugins)) {
        if ($p.id -notmatch $idRe) { [void]$err.Add("retiredPlugins id 형식: $($p.id)") }
        if ("$($p.since)" -notmatch $dateRe) { [void]$err.Add("since 형식: $($p.id)") }
        $by = $p.replacedBy
        if ($by -is [string]) { $list = @($by) }
        elseif ($by -is [array]) {
            $list = @($by)
            if ($list.Count -eq 0) { [void]$err.Add("빈 replacedBy 배열: $($p.id)") }
            if (@($list | Select-Object -Unique).Count -ne $list.Count) { [void]$err.Add("replacedBy 중복: $($p.id)") }
        } else { [void]$err.Add("replacedBy 형식: $($p.id)"); continue }
        foreach ($b in $list) {
            if ($b -isnot [string] -or $b -notmatch $idRe) { [void]$err.Add("replacedBy 원소 형식: $($p.id)") }
            elseif ($willHave -notcontains $b) { [void]$err.Add("replacedBy 가 설치될 플러그인이 아님: $($p.id) -> $b") }
        }
    }
    foreach ($s in @($M.retiredSkills)) {
        if ($s.replacedBy -isnot [string] -or $s.replacedBy -notmatch $idRe) { [void]$err.Add("retiredSkills replacedBy 는 문자열 하나: $($s.name)") }
        elseif ($willHave -notcontains $s.replacedBy) { [void]$err.Add("retiredSkills replacedBy 가 설치될 플러그인이 아님: $($s.name)") }
        if ("$($s.since)" -notmatch $dateRe) { [void]$err.Add("since 형식: $($s.name)") }
    }
    return @($err)
}
function Get-Norm($V) { if ($V -is [array]) { '[' + ((@($V) | Sort-Object) -join ',') + ']' } else { "$V" } }

Check 'required 가 kw-office·kw-build·document-skills·disciplined-coder 다(순서 무관)' {
    ((@($mf.required) | Sort-Object) -join ';') -eq ((@($office, $build, 'document-skills@anthropic-agent-skills', 'disciplined-coder@chshin-tools') | Sort-Object) -join ';')
}
Check 'suggested 가 { id: kw-data, follows: kw-devops }, superpowers, playwright, frontend-design 이다(순서 무관)' {
    $got = @($mf.suggested | ForEach-Object { if ($_ -is [string]) { $_ } else { "$($_.id)>$($_.follows)" } }) | Sort-Object
    ($got -join ';') -eq ((@("$data>$devops", 'superpowers@claude-plugins-official', 'playwright@claude-plugins-official', 'frontend-design@claude-plugins-official') | Sort-Object) -join ';')
}
$wantRetired = [ordered]@{
    'kw-doc-formats@kw-doc-formats' = $office; $doc = $office; $dash = @($office, $build); $devops = @($data, $build); $design = $build; $gh = $build
}
Check 'retiredPlugins 의 replacedBy 가 계획 표와 같다(분할 2개는 배열, 나머지는 문자열)' {
    $bad = @()
    foreach ($id in $wantRetired.Keys) {
        $e = @($mf.retiredPlugins | Where-Object { $_.id -eq $id })
        if ($e.Count -ne 1) { $bad += "$id(항목 $($e.Count)개)"; continue }
        $want = $wantRetired[$id]; $got = $e[0].replacedBy
        if (($want -is [array]) -ne ($got -is [array]) -or (Get-Norm $want) -ne (Get-Norm $got)) { $bad += "$id=$(Get-Norm $got)" }
    }
    if ($bad) { throw ($bad -join ', ') }
    @($mf.retiredPlugins).Count -eq $wantRetired.Count
}
Check '새 폐기 항목 5개의 since 가 같은 날짜 형식이고, 기존 kw-doc-formats@kw-doc-formats 의 since 는 그대로다' {
    $five = @($mf.retiredPlugins | Where-Object { $_.id -like '*@kiwoom-ax' })
    (@($five | Where-Object { "$($_.since)" -notmatch $dateRe }).Count -eq 0) -and (@($five | ForEach-Object { $_.since } | Select-Object -Unique).Count -eq 1) -and
        ("$(@($mf.retiredPlugins | Where-Object { $_.id -eq 'kw-doc-formats@kw-doc-formats' })[0].since)" -eq '2026-09-07')
}
Check 'retiredSkills: document-formats 는 kw-office 로, register-corp-certs 는 그대로, replacedBy 는 모두 문자열이다' {
    $dfm = @($mf.retiredSkills | Where-Object { $_.name -eq 'document-formats' })[0]
    $rcc = @($mf.retiredSkills | Where-Object { $_.name -eq 'register-corp-certs' })[0]
    ($dfm.replacedBy -eq $office) -and ($dfm.since -eq '2026-09-06') -and ($rcc.replacedBy -eq $ctId) -and
        (@($mf.retiredSkills | Where-Object { $_.replacedBy -isnot [string] }).Count -eq 0) -and (@($mf.retiredSkills).Count -eq 2)
}
Check 'marketplaces·releaseBranchRepos·retiredMarketplaces·retiredHooks·defaultModel·minNodeVersion 은 fb6cb1e 그대로다' {
    @('marketplaces', 'releaseBranchRepos', 'retiredMarketplaces', 'retiredHooks', 'defaultModel', 'minNodeVersion' | Where-Object {
        ($mf.$_ | ConvertTo-Json -Depth 10 -Compress) -ne ($mfBase.$_ | ConvertTo-Json -Depth 10 -Compress) }).Count -eq 0
}
$fmtErr = @(Test-ManifestFormat $mf)
Check "목록이 형식 검사를 통과한다 $(if ($fmtErr) { '(' + ($fmtErr -join '; ') + ')' })" { $fmtErr.Count -eq 0 }
Check '형식 검사가 빈 replacedBy 배열을 거부한다(동기화는 빈 배열이면 이전 플러그인을 바로 제거한다)' {
    $m2 = Read-JsonText ($mf | ConvertTo-Json -Depth 20)
    $m2.retiredPlugins = @($m2.retiredPlugins) + @([pscustomobject]@{ id = 'x@kiwoom-ax'; replacedBy = @(); since = '2026-12-21' })
    @(Test-ManifestFormat $m2) -match '빈 replacedBy 배열'
}
Check '형식 검사가 retiredSkills 의 배열 replacedBy 를 거부한다' {
    $m2 = Read-JsonText ($mf | ConvertTo-Json -Depth 20)
    $m2.retiredSkills = @($m2.retiredSkills) + @([pscustomobject]@{ name = 'x'; replacedBy = @($office, $build); since = '2026-12-21' })
    @(Test-ManifestFormat $m2) -match 'retiredSkills replacedBy 는 문자열 하나'
}
Check '형식 검사가 follows 가 빠진 suggested 객체를 거부한다' {
    $m2 = Read-JsonText ($mf | ConvertTo-Json -Depth 20)
    $m2.suggested = @($m2.suggested) + @([pscustomobject]@{ id = 'y@kiwoom-ax' })
    @(Test-ManifestFormat $m2) -match 'suggested 객체 형식'
}
Check '목록 주석이 「설치되는 PC 가 모두 개발자 PC」·「기능 코드 저장소 밖에서는 아무것도 막지 않는다」를 쓰지 않고 대상을 모든 직원 PC 로 적는다(설계 12절 1·2)' {
    $comments = (@($mf.PSObject.Properties | Where-Object { $_.Name -like '_*' } | ForEach-Object { "$($_.Value)" }) -join "`n")
    ($comments -notmatch '개발자 PC') -and ($comments -notmatch '아무것도 막지 않는다') -and ($comments -match '모든 직원')
}

# ================================================================== 2. 마켓플레이스
Write-Host '2. marketplace.json'
$mk = Read-JsonFile (Join-Path $repo '.claude-plugin\marketplace.json')
$mkBase = Read-JsonText (Show-Git "${OldCommit}:.claude-plugin/marketplace.json")
$baseVersion = "$(@($mkBase.plugins)[0].version)"
Check '플러그인 항목이 fb6cb1e 의 6개(컨트롤 타워와 이전 5개)에 kw-office·kw-data·kw-build 를 더한 9개다' {
    ((@($mk.plugins.name) | Sort-Object) -join ';') -eq ((@($mkBase.plugins.name) + $newNames | Sort-Object) -join ';')
}
Check '이전 플러그인 5개의 마켓플레이스 항목이 fb6cb1e 와 글자 그대로 같다' {
    @($oldNames | Where-Object {
        $n = $_
        (@($mk.plugins | Where-Object { $_.name -eq $n })[0] | ConvertTo-Json -Compress) -ne (@($mkBase.plugins | Where-Object { $_.name -eq $n })[0] | ConvertTo-Json -Compress)
    }).Count -eq 0
}
Check "모든 항목의 version 이 fb6cb1e 와 같은 $baseVersion 이다(이 단위에서 버전을 올리지 않는다)" { @($mk.plugins | Where-Object { "$($_.version)" -ne $baseVersion }).Count -eq 0 }
Check '마켓플레이스의 name·owner 가 fb6cb1e 그대로다' { ($mk.name -eq $mkBase.name) -and (($mk.owner | ConvertTo-Json -Compress) -eq ($mkBase.owner | ConvertTo-Json -Compress)) }
foreach ($n in $newNames) {
    Check "$n 항목: source 가 ./plugins/$n 이고 description 이 plugin.json 의 description 과 같다" {
        $e = @($mk.plugins | Where-Object { $_.name -eq $n })[0]
        $pj = Read-JsonFile (Join-Path $repo "plugins\$n\.claude-plugin\plugin.json")
        ($e.source -eq "./plugins/$n") -and $pj.description -and ($e.description -eq $pj.description)
    }
}
Check 'plugins 아래 모든 plugin.json 에 version 이 없다' {
    @(Get-ChildItem -LiteralPath (Join-Path $repo 'plugins') -Directory | Where-Object {
        $pj = Join-Path $_.FullName '.claude-plugin\plugin.json'
        (Test-Path -LiteralPath $pj) -and ($null -ne (Read-JsonFile $pj).PSObject.Properties['version'])
    }).Count -eq 0
}
$ctEntry = @($mk.plugins | Where-Object { $_.name -eq 'kw-control-tower' })[0]
if ($ctEntry.description -ne (Read-JsonFile (Join-Path $ct '.claude-plugin\plugin.json')).description) {
    Note '컨트롤 타워의 마켓플레이스 설명과 plugin.json 설명이 다르다. 새 플러그인 4개의 설명 일치는 단위 7b 의 검사 대상이다.'
}

# ================================================================== 3. 사내 지침
Write-Host '3. 사내 지침 템플릿'
$tplPath = Join-Path $ct 'templates\claude-md-ko.md'
$tpl = (Get-Content -LiteralPath $tplPath -Raw -Encoding UTF8) -replace "`r", ''
$paras = @([regex]::Split($tpl.Trim(), '\n[ \t]*\n') | Where-Object { $_.Trim() })
function Get-TemplateSkillNames([string]$Text) {
    # test_migration_real.ps1 의 같은 이름 함수와 같은 규칙이다.
    $names = [System.Collections.Generic.SortedSet[string]]::new()
    foreach ($m in [regex]::Matches($Text, '`(?:[a-z0-9-]+:)?([a-z][a-z0-9]*(?:-[a-z0-9]+)+)`')) { [void]$names.Add($m.Groups[1].Value) }
    foreach ($m in [regex]::Matches($Text, '(?<![\w/.-])(?:[a-z0-9-]+:)?([a-z][a-z0-9]*(?:-[a-z0-9]+)+)`?\s*스킬')) { [void]$names.Add($m.Groups[1].Value) }
    return @($names)
}
$tplNames = @(Get-TemplateSkillNames $tpl)
Check "문단이 15개다(지금 13문단 중 기억·전역 메모리 문단 4개를 3개로, 설계 6절. 그 뒤 외부 사이트 탐색 문단 3개 추가) -> $($paras.Count)개" { $paras.Count -eq 15 }
$lastAx = -1; for ($i = 0; $i -lt $paras.Count; $i++) { if ($paras[$i] -match '초안') { $lastAx = $i } }
Check "AX 문의 초안 문단 뒤의 기억·전역 메모리 문단이 3개다 -> $(if ($lastAx -ge 0) { $paras.Count - $lastAx - 1 } else { '초안 문단 없음' })" { ($lastAx -ge 0) -and (($paras.Count - $lastAx - 1) -eq 3) }
Check '스킬을 「플러그인:스킬」 형태로 적지 않는다' { $tpl -notmatch '(?<![\w/])(kw-[a-z-]+|document-skills|disciplined-coder|superpowers):[a-z]' }
Check "이전 플러그인 이름(kw-design·kw-github·kw-devops·kw-dashboard·kw-doc-formats)을 쓰지 않는다" { $tpl -notmatch '(?<![\w-])kw-(design|github|devops|dashboard|doc-formats)(?![\w-])' }
$skillHome = @{}
foreach ($p in @('kw-office', 'kw-data', 'kw-build', 'kw-control-tower')) {
    foreach ($d in Get-ChildItem -LiteralPath (Join-Path $repo "plugins\$p\skills") -Directory -ErrorAction SilentlyContinue) {
        if (Test-Path -LiteralPath (Join-Path $d.FullName 'SKILL.md')) { $skillHome[$d.Name] = $p }
    }
}
$missing = @($tplNames | Where-Object { -not $skillHome.ContainsKey($_) })
Check "적힌 스킬 이름($($tplNames -join ', '))이 모두 새 플러그인 스킬 폴더에 있다 $(if ($missing) { '(없음: ' + ($missing -join ', ') + ')' })" { ($tplNames.Count -gt 0) -and ($missing.Count -eq 0) }
Check '디자인 스킬과 작업 폴더 등록·저장 스킬(designing-kiwoom-frontend, starting-feature-repo, saving-work)을 적는다' {
    @('designing-kiwoom-frontend', 'starting-feature-repo', 'saving-work' | Where-Object { $tplNames -notcontains $_ }).Count -eq 0
}
$kofiaHost = 'kofia' + '.or.kr'
$keep = @('금융업 종사자', $kofiaHost, 'git config user.name', 'git config user.email', '115.71.30.60/ax',
          '데이터 조회 요청', '환경변수(env) 등록', '기능 검토 문의', '제공 인프라', 'Claude 계정', '튜토리얼 신청', '기타 문의',
          'global-memory', 'MEMORY.md', '기억해 두겠습니다')
$lost = @($keep | Where-Object { -not $tpl.Contains($_) })
Check "유지할 문단의 대표 문구가 남아 있다(설계 6절 표의 「유지」) $(if ($lost) { '(없음: ' + ($lost -join ', ') + ')' })" { $lost.Count -eq 0 }

# ================================================================== 5. 세션 점검 훅
Write-Host '5. 세션 점검 훅: 점검 질문 13, 상태 파일 키'
function New-StubCt([string]$From, [string]$To) {
    # 컨트롤 타워 복사본. 동기화 파일은 호출 인자만 적는 대체 파일로 바꾼다(실제 PC 를 바꾸는 단계가 실행되지 않게).
    Copy-Item -LiteralPath $From -Destination $To -Recurse
    [System.IO.File]::WriteAllText((Join-Path $To 'scripts\sync.ps1'), "Add-Content -LiteralPath (Join-Path `$env:FAKE_PC_ROOT 'sync-stub.log') -Value (`$args -join ' ')`nexit 0`n", $u8)
    return $To
}
$oldTree = Join-Path $tmp '0.1.1'
$zip = Join-Path $tmp 'old.zip'
& git -C $repo archive --format=zip -o $zip $OldCommit .claude-plugin plugins
Add-Type -AssemblyName System.IO.Compression.FileSystem
[System.IO.Compression.ZipFile]::ExtractToDirectory($zip, $oldTree)
$q13 = '(gh auth login|GitHub 에 로그인되어 있지 않다)'
$h13 = $null; $h13Old = $null
try {
    $pcNew = New-FakePc -Version '0.1.1' -Root (Join-Path $tmp 'q13 새 가짜 PC')
    $h13 = Invoke-FakePcSessionCheck -Pc $pcNew -PluginRoot (New-StubCt $ct (Join-Path $tmp 'q13 ct 새'))
    $pcOld = New-FakePc -Version '0.1.1' -Root (Join-Path $tmp 'q13 0.1.1 가짜 PC') -Source $oldTree
    $h13Old = Invoke-FakePcSessionCheck -Pc $pcOld -PluginRoot (New-StubCt (Join-Path $oldTree 'plugins\kw-control-tower') (Join-Path $tmp 'q13 ct 0.1.1'))
} catch { Write-Host "  세션 점검 훅 실행 실패: $($_.Exception.Message)" -ForegroundColor Red }
Check '검사 방법 확인: GitHub 로그인 기록이 없는 가짜 PC 에서 fb6cb1e 세션 점검 훅은 점검 질문 13 의 안내를 출력한다' { ($null -ne $h13Old) -and ($h13Old.Output -match $q13) }
Check '같은 조건에서 이 작업 공간의 세션 점검 훅은 점검 질문 13 의 안내(gh auth login, GitHub 로그인 안내)를 출력하지 않는다' { ($null -ne $h13) -and ($h13.ExitCode -eq 0) -and -not $h13.Error -and ($h13.Output -notmatch $q13) }
Check '그때 훅이 오류 기록 없이 끝나고 네트워크 확인(curl·git)을 시도하지 않는다(공백·한글 경로)' { ($null -ne $h13) -and -not $h13.Error -and ($h13.CurlCalls.Count -eq 0) }

# 상태 파일 키별 쓰는 쪽·읽는 쪽 표. 동기화(sync.ps1 와 그 안에서 불러오는 파일)는 $state, 세션 점검 훅은 $kwState 로 상태 파일을 다룬다.
# 세션 점검 훅이 쓰는 키는 $records 로 동기화에 넘겨 동기화가 적는다.
function Get-KeyTemplate([string]$Raw) { ($Raw -replace '\$\(\$?[\w.]+\)', '<이름>' -replace '\$n\b', '<N>' -replace '\$[A-Za-z_]\w*', '<이름>') }
$syncFiles = @('scripts\sync.ps1', 'scripts\plugin-updates.ps1', 'scripts\claude-md-clean.ps1') | ForEach-Object { Join-Path $ct $_ }
$hookFile = Join-Path $ct 'hooks\session-check.ps1'
$table = @{}
function Add-Use([string]$Key, [string]$Who, [string]$How) {
    if (-not $table.ContainsKey($Key)) { $table[$Key] = @{ Write = [System.Collections.Generic.SortedSet[string]]::new(); Read = [System.Collections.Generic.SortedSet[string]]::new(); Remove = [System.Collections.Generic.SortedSet[string]]::new() } }
    [void]$table[$Key][$How].Add($Who)
}
function Scan-State([string]$Text, [string]$Var, [string]$Who) {
    # $key = "..." 로 정한 키 틀을 먼저 모은다. 같은 파일 안에서 $state[$key] 로 쓰이면 그 틀로 본다.
    $keyVars = @([regex]::Matches($Text, '(?m)\$key\s*=\s*"([^"]+)"') | ForEach-Object { Get-KeyTemplate $_.Groups[1].Value } | Select-Object -Unique)
    foreach ($m in [regex]::Matches($Text, "(?i)\`$$Var\[\s*(['`"])(.+?)\1\s*\](\s*=(?!=))?")) {
        Add-Use (Get-KeyTemplate $m.Groups[2].Value) $Who $(if ($m.Groups[3].Success) { 'Write' } else { 'Read' })
    }
    foreach ($m in [regex]::Matches($Text, "(?i)\`$$Var\.ContainsKey\(\s*(['`"])(.+?)\1\s*\)")) { Add-Use (Get-KeyTemplate $m.Groups[2].Value) $Who 'Read' }
    foreach ($m in [regex]::Matches($Text, "(?i)\`$$Var\.Remove\(\s*(['`"])(.+?)\1\s*\)")) { Add-Use (Get-KeyTemplate $m.Groups[2].Value) $Who 'Remove' }
    foreach ($m in [regex]::Matches($Text, "(?i)\`$$Var\[\s*\`$key\s*\](\s*=(?!=))?")) { foreach ($k in $keyVars) { Add-Use $k $Who $(if ($m.Groups[1].Success) { 'Write' } else { 'Read' }) } }
    foreach ($m in [regex]::Matches($Text, "(?i)\`$$Var\.Remove\(\s*\`$key\s*\)")) { foreach ($k in $keyVars) { Add-Use $k $Who 'Remove' } }
    return $keyVars
}
foreach ($f in $syncFiles) { if (Test-Path -LiteralPath $f) { $null = Scan-State ([System.IO.File]::ReadAllText($f)) 'state' '동기화' } }
$hookText = [System.IO.File]::ReadAllText($hookFile)
$hookKeys = Scan-State $hookText 'kwState' '세션 점검 훅'
# 세션 점검 훅이 $records[$key] 에 넣은 값은 동기화 단계 11 이 상태 파일에 적는다.
if ($hookText -match '\$records\[\$key\]\s*=') { foreach ($k in $hookKeys) { Add-Use $k '세션 점검 훅(동기화 단계 11 이 적음)' 'Write' } }
Write-Host '  상태 키 | 쓰는 쪽 | 읽는 쪽 | 지우는 쪽'
foreach ($k in ($table.Keys | Sort-Object)) {
    $t = $table[$k]
    Write-Host "  $k | $(@($t.Write) -join ', ') | $(@($t.Read) -join ', ') | $(@($t.Remove) -join ', ')"
}
$noReader = @($table.Keys | Where-Object { $table[$_].Write.Count -gt 0 -and $table[$_].Read.Count -eq 0 } | Sort-Object)
$hookBlind = @($table.Keys | Where-Object { $table[$_].Write.Count -gt 0 -and -not $table[$_].Read.Contains('세션 점검 훅') } | Sort-Object)
$removeOnly = @($table.Keys | Where-Object { $table[$_].Write.Count -eq 0 -and $table[$_].Read.Count -eq 0 } | Sort-Object)
Check "상태 파일에 적는 키 중 읽는 쪽이 없는 키가 없다 $(if ($noReader) { '(' + ($noReader -join ', ') + ')' })" { ($table.Count -gt 0) -and ($noReader.Count -eq 0) }
Note "세션 점검 훅이 읽지 않는 키(동기화만 읽음): $($hookBlind -join ', '). 이 키가 바뀌어도 다른 차이가 없는 PC 에서는 동기화가 호출되지 않는다(빈틈 사례 7 과 같은 종류)."
if ($removeOnly) { Note "지우기만 하는 이전 키: $($removeOnly -join ', ')" }

# ================================================================== 6·7·10. 가드
Write-Host '6·7·10. 기록 보호 훅·저장 흐름 가드 판정(unit7a_guards.py)'
$g = Invoke-Child 'python' (@((Join-Path $PSScriptRoot 'unit7a_guards.py')) + @(if ($Quick) { '--quick' })) 900
foreach ($line in ($g.Out -split "`n" | Where-Object { $_ -match '^FAIL ' })) { Write-Host "    $($line.Trim())" -ForegroundColor DarkYellow }
$groups = @{}
foreach ($m in [regex]::Matches($g.Out, '(?m)^GROUP (\S+) PASS=(\d+) FAIL=(\d+)')) { $groups[$m.Groups[1].Value] = @([int]$m.Groups[2].Value, [int]$m.Groups[3].Value) }
$label = @{ '6-낱말' = '6 기록 보호 훅·저장 흐름 가드가 단어만 든 명령(heredoc 본문·인자)을 통과시킨다'
            '6-대조' = '6 기록 보호 훅이 셸이 실행하는 heredoc·G1~G7·${x@P}·$[y]·결정상 거부 입력의 금지 명령을 계속 거부한다'
            '7-유지' = '7 $(…)·백틱 안의 금지 명령에 대한 두 가드의 판정이 fb6cb1e 와 같다(거부는 미채택, 기존 동작 유지)'
            '7-글자' = '7 셸이 실행하지 않는 $(…)·백틱 글자는 두 가드가 통과시킨다(잘못된 경고 감시)'
            '10' = '10 commit --no-verify 는 fb6cb1e 와 같게 통과, push --no-verify 는 fb6cb1e 와 같은 결과' }
# 명령 치환 안의 금지 명령 거부는 채택하지 않았다(결정 기록 2026-12-21 「단위 7a 기준(199a55b) 처리」). 거부 여부는 참고로만 출력한다.
$substNotes = @($g.Out -split "`n" | Where-Object { $_ -match '^NOTE  \[7-치환\]' })
if ($substNotes) { Note "7 명령 치환 참고(미채택): 기존 동작 유지 - 거부 $(@($substNotes | Where-Object { $_ -match ' 거부: ' }).Count)건, 통과 $(@($substNotes | Where-Object { $_ -match ' 통과: ' }).Count)건" }
foreach ($k in '6-낱말', '6-대조', '7-유지', '7-글자', '10') {
    $c = $groups[$k]
    Check "$($label[$k]) -> $(if ($c) { "통과 $($c[0]), 실패 $($c[1])" } else { "결과 없음(종료 코드 $($g.Code))" })" { ($null -ne $c) -and ($c[1] -eq 0) -and ($c[0] -gt 0) }
}

# ================================================================== 8. 금융투자협회 훅
Write-Host '8. 금융투자협회 훅'
$kHome = Join-Path $tmp 'kofia 홈'
New-Item -ItemType Directory -Force -Path (Join-Path $kHome '.claude') | Out-Null
# 단위 7a 시작 전(7888119) 훅을 임시 폴더에 바이트 그대로 꺼낸다. 판정 기준이 그 훅이기 때문이다.
$kofiaBase = '7888119'
$kofiaNewHook = Join-Path $ct 'hooks\kofia-guard.ps1'
$kofiaOldHook = Join-Path $tmp "kofia-guard-$kofiaBase.ps1"
$gpsi = [System.Diagnostics.ProcessStartInfo]::new('git')
foreach ($a in @('-C', $repo, 'cat-file', 'blob', "${kofiaBase}:plugins/kw-control-tower/hooks/kofia-guard.ps1")) { $gpsi.ArgumentList.Add($a) }
$gpsi.UseShellExecute = $false; $gpsi.RedirectStandardOutput = $true
$gp = [System.Diagnostics.Process]::Start($gpsi)
$gms = [System.IO.MemoryStream]::new(); $gp.StandardOutput.BaseStream.CopyTo($gms)
if (-not $gp.WaitForExit(30000) -or $gp.ExitCode -ne 0 -or $gms.Length -eq 0) { throw "$kofiaBase 금융투자협회 훅을 꺼내지 못함" }
[System.IO.File]::WriteAllBytes($kofiaOldHook, $gms.ToArray())
function Invoke-Kofia([string]$Tool, [hashtable]$ToolInput, [string]$Hook = $kofiaNewHook) {
    $json = @{ hook_event_name = 'PreToolUse'; tool_name = $Tool; tool_input = $ToolInput } | ConvertTo-Json -Depth 5 -Compress
    $r = Invoke-Child $ps7 @('-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'Bypass', '-File', $Hook) 60 @{ USERPROFILE = $kHome } $json
    if ($r.Code -ne 0) { return "broken($($r.Code))" }
    if ($r.Out -match '"permissionDecision"\s*:\s*"deny"') { return 'deny' }
    if ($r.Out.Trim()) { return "broken($($r.Out.Trim()))" }
    return 'allow'
}
$K = $kofiaHost
# <H> 를 주소로 바꾼다. 검사 파일에 주소를 그대로 적지 않기 위해서다.
function KF([string]$s) { $s.Replace('<H>', $K) }
# 실패 목록에 ASCII 가 아닌 글자와 제어 문자를 <U+XXXX> 로 보여 준다.
function Show-Cmd([string]$s) { -join ($s.ToCharArray() | ForEach-Object { if ([int]$_ -lt 32 -or [int]$_ -gt 126) { '<U+{0:X4}>' -f [int]$_ } else { [string]$_ } }) }
$cEn = [string][char]0x2013; $cEm = [string][char]0x2014; $cMinus = [string][char]0x2212
$cNbsp = [string][char]0x00A0; $cEnSp = [string][char]0x2002; $cLq = [string][char]0x201C; $cRq = [string][char]0x201D
$cVt = [string][char]0x0B; $cFf = [string][char]0x0C; $cEsc = [string][char]0x1B
# 읽기 명령: 결정 기록 2026-12-21 「단위 7a 판정 불합격 1회」에서 통과시키려던 읽기 명령. 「불합격 2회」에서 허용을 철회해
# 결정상 거부(오탐 미대응)다.
$kofiaAllow = @(
    @('Bash', "sed -n '/$K/p' plugins/kw-control-tower/templates/claude-md-ko.md"),
    @('Bash', "head -n 20 notes/$K.md"),
    @('Bash', "grep -rn `"$K`" plugins docs"),
    @('Bash', "rg -n '$K' plugins/kw-control-tower"),
    @('Bash', "cat docs/$K.md | head -n 5"),
    @('PowerShell', "Select-String -Path plugins/kw-control-tower/templates/claude-md-ko.md -Pattern '$K'"),
    @('PowerShell', "Get-Content -LiteralPath docs/$K.md -TotalCount 5"),
    @('Bash', (KF 'grep -n "<H>" notes.md')),
    @('Bash', (KF 'rg -i <H> docs')),
    @('Bash', (KF "sed -n '/<H>/p' a.md")),
    @('Bash', (KF 'head -n 20 a.md | grep <H>')),
    @('PowerShell', (KF "Get-Content -Path a.md -TotalCount 5 | Select-String -Pattern '<H>' -SimpleMatch")),
    @('PowerShell', (KF 'Select-String -Pattern <H> -Path a.md')),
    @('Bash', (KF 'cat a.md | grep -n <H> | wc -l')),
    @('Bash', (KF 'grep -c -i -w <H> notes.md')),
    @('Bash', (KF 'tail -n 5 notes/<H>.md')),
    @('Bash', (KF 'grep -n -C 2 -F <H> docs/notes.md'))
)
# 거부 유지(판정자 재현): 이전 훅이 거부했고 읽기 명령 허용 첫 구현이 통과시킨 입력. 모두 그 주소에 실제로 접속할 수 있다.
$kofiaJudgeDeny = @(
    @('Bash', (KF 'grep -f//<H>/share/p notes.md')),
    @('Bash', (KF 'grep -if//<H>/share/p notes.md')),
    @('Bash', (KF 'rg -f//<H>/share/p notes.md')),
    @('PowerShell', (KF 'grep -f\\<H>\share\p notes.md')),
    @('PowerShell', (KF 'rg -f\\<H>\share\p notes.md')),
    @('PowerShell', (KF 'Get-Content notes.md,\\<H>\share\f')),
    @('PowerShell', (KF 'Get-Content FileSystem::\\<H>\share\f')),
    @('PowerShell', (KF 'Get-Content FileSystem::\\<H>@SSL\DavWWWRoot\f')),
    @('PowerShell', (KF 'Get-Content Microsoft.PowerShell.Core\FileSystem::\\<H>\share\f')),
    @('PowerShell', (KF 'Select-String -Pattern x -Path FileSystem::\\<H>\share\f')),
    @('PowerShell', (KF ('Get-Content ' + $cEn + 'Path:\\<H>\share\f'))),
    @('PowerShell', (KF ('Get-Content notes.md' + $cNbsp + '\\<H>\share\f'))),
    @('PowerShell', (KF ('Get-Content notes.md' + $cEnSp + '\\<H>\share\f'))),
    @('PowerShell', (KF 'findstr /G:\\<H>\share\f notes.md')),
    @('PowerShell', (KF 'findstr /F:\\<H>\share\f notes.md')),
    @('Bash', (KF 'findstr /G://<H>/share/f notes.md')),
    @('PowerShell', (KF "sed -n '/a\/,/e curl <H>/p' notes.md")),
    @('PowerShell', (KF "sed -n '/a\/,/r \\<H>\s\f/p' notes.md"))
)
# 거부 유지(허용 형태 밖): 허용 목록 밖 옵션, 인자의 금지 글자, ASCII 가 아닌 대시·따옴표·공백, 제어 문자.
# 주소 문구가 있으므로 예외가 아니면 이전 훅대로 거부된다. findstr 는 허용 목록에서 빠졌다.
$kofiaShapeDeny = @(
    @('Bash', (KF 'grep --file=x <H> notes.md')),
    @('Bash', (KF 'rg --pre=x <H> notes.md')),
    @('PowerShell', (KF 'Get-Content -Stream x notes/<H>.md')),
    @('Bash', (KF 'wc --files0-from=x notes/<H>.md')),
    @('Bash', (KF 'sed -f x notes/<H>.md')),
    @('Bash', (KF "sed -n '/<H>/w out.txt' a.md")),
    @('Bash', (KF 'head -c 100 notes/<H>.md')),
    @('Bash', (KF 'cat docs/<H>.md | head -5')),
    @('Bash', (KF 'cat -A notes/<H>.md')),
    @('PowerShell', (KF 'Get-Content -Raw notes/<H>.md')),
    @('Bash', (KF 'findstr <H> notes.md')),
    @('PowerShell', (KF 'findstr /i <H> notes.md')),
    @('Bash', (KF 'cat notes/<H>@SSL/f')),
    @('PowerShell', (KF 'Get-Content FileSystem::notes/<H>.md')),
    @('PowerShell', (KF 'Get-Content notes.md,notes/<H>.md')),
    @('Bash', (KF 'cat //<H>/share/f')),
    @('PowerShell', "Select-String -Path plugins\kw-control-tower\templates\claude-md-ko.md -Pattern '$K'"),
    @('PowerShell', "Get-Content -LiteralPath docs\$K.md -TotalCount 5"),
    @('Bash', (KF 'grep -n <H> notes\x.md')),
    @('Bash', (KF ('grep ' + $cMinus + 'n <H> notes.md'))),
    @('PowerShell', (KF ('Get-Content ' + $cEm + 'Path:\\<H>\share\f'))),
    @('PowerShell', (KF ('Select-String -Pattern ' + $cLq + '<H>' + $cRq + ' -Path notes.md'))),
    @('PowerShell', (KF ('Get-Content notes.md' + $cVt + '\\<H>\share\f'))),
    @('PowerShell', (KF ('Get-Content notes.md' + $cFf + 'notes/<H>.md'))),
    @('Bash', (KF ('grep -n <H> notes.md' + $cEsc)))
)
$kofiaDeny = @(
    @('Bash', "curl -s https://www.$K/"),
    @('Bash', "curl.exe -o a.html `"https://$K/a`""),
    @('Bash', "wget https://www.$K/main"),
    @('Bash', "grep -n x notes.md && curl https://www.$K/"),
    @('Bash', "python -c `"import requests; requests.get('https://www.$K')`""),
    @('Bash', "python -c `"import urllib.request as u; u.urlopen('http://$K')`""),
    @('Bash', "start https://www.$K"),
    @('PowerShell', "Invoke-WebRequest -Uri https://www.$K -OutFile a.html"),
    @('PowerShell', "iwr www.$K"),
    @('PowerShell', "Invoke-RestMethod `"https://$K/api`""),
    @('PowerShell', "Start-Process 'https://www.$K/'")
)
$kofiaUrlDeny = @(
    @('WebFetch', "https://www.$K/main"),
    @('mcp__claude-in-chrome__navigate', "https://www.$K/"),
    @('mcp__plugin_playwright_playwright__browser_navigate', "http://$K/a")
)
# 판정자 재현(불합격 2회): 빈 따옴표로 // 를 만들어 UNC 경로로 원격 호스트에 접속하는 읽기 명령.
$kofiaQuoteDeny = @(
    @('Bash', (KF 'cat /""/<H>/share/a.txt')),
    @('Bash', (KF 'cat /''''/<H>/share/a.txt')),
    @('Bash', (KF 'head -n 5 /""/www.<H>/DavWWWRoot/index.html')),
    @('Bash', (KF 'grep -n x /""/<H>/share/a.txt')),
    @('Bash', (KF 'sed -n 1p "/"/<H>/s/a')),
    @('Bash', (KF 'rg x /""/<H>/share')),
    @('Bash', (KF 'wc -l /""/<H>/share/a.txt')),
    @('PowerShell', (KF 'Get-Content -Path /""/<H>/share/a.txt')),
    @('PowerShell', (KF 'Select-String -Pattern x -Path /""/<H>/share/a.txt')),
    @('PowerShell', (KF 'cat /""/<H>/share/a.txt'))
)
# 입력마다 지금 훅과 7888119 훅의 판정을 한 번씩 받아 둔다.
$kofiaGroups = [ordered]@{ '읽기' = $kofiaAllow; '요청' = $kofiaDeny; '재현1' = $kofiaJudgeDeny; '형태밖' = $kofiaShapeDeny; '재현2' = $kofiaQuoteDeny; '주소' = $kofiaUrlDeny }
$kofiaRes = [ordered]@{}
foreach ($g in $kofiaGroups.Keys) {
    $kofiaRes[$g] = @(foreach ($it in $kofiaGroups[$g]) {
        $in = if ($g -eq '주소') { @{ url = $it[1] } } else { @{ command = $it[1] } }
        [pscustomobject]@{ Label = "$($it[0]): $(Show-Cmd $it[1])"; Now = (Invoke-Kofia $it[0] $in); Old = (Invoke-Kofia $it[0] $in $kofiaOldHook) }
    })
}
$kofiaAll = @($kofiaRes.Values | ForEach-Object { $_ })
$badSame = @($kofiaAll | Where-Object { $_.Now -ne $_.Old } | ForEach-Object { "$($_.Label) [지금 $($_.Now), $kofiaBase $($_.Old)]" })
function Get-KofiaNotDeny([string]$G) { @($kofiaRes[$G] | Where-Object { $_.Now -ne 'deny' } | ForEach-Object { "$($_.Label) [$($_.Now)]" }) }
$badRead = Get-KofiaNotDeny '읽기'; $badDeny = Get-KofiaNotDeny '요청'; $badJudge = Get-KofiaNotDeny '재현1'
$badShape = Get-KofiaNotDeny '형태밖'; $badQuote = Get-KofiaNotDeny '재현2'; $badUrl = Get-KofiaNotDeny '주소'
Check "입력 $($kofiaAll.Count)건(읽기 $($kofiaAllow.Count), 요청 $($kofiaDeny.Count), 재현 $($kofiaJudgeDeny.Count)+$($kofiaQuoteDeny.Count), 형태 밖 $($kofiaShapeDeny.Count), 주소 $($kofiaUrlDeny.Count))의 판정이 $kofiaBase(단위 시작 전) 훅과 같다 $(if ($badSame) { '(다름 ' + $badSame.Count + '건: ' + ($badSame -join ' / ') + ')' })" { $badSame.Count -eq 0 }
Check "그 주소로 요청하는 명령(curl·wget·Invoke-WebRequest·Invoke-RestMethod·python 요청 코드)과 브라우저 열기(start·Start-Process) $($kofiaDeny.Count)건은 거부한다 $(if ($badDeny) { '(통과·오류: ' + ($badDeny -join ' / ') + ')' })" { $badDeny.Count -eq 0 }
Check "판정자가 재현한 접속 입력(grep·rg -f//, findstr /G:·/F:, Get-Content 쉼표·FileSystem::·@SSL, 유니코드 대시·공백, sed 의 e·r) $($kofiaJudgeDeny.Count)건은 거부한다 $(if ($badJudge) { '(통과·오류: ' + ($badJudge -join ' / ') + ')' })" { $badJudge.Count -eq 0 }
Check "판정자가 재현한 빈 따옴표 // 접속 입력(cat·head·grep·sed·rg·wc·Get-Content·Select-String) $($kofiaQuoteDeny.Count)건은 거부한다 $(if ($badQuote) { '(통과·오류: ' + ($badQuote -join ' / ') + ')' })" { $badQuote.Count -eq 0 }
Check "목록 밖 옵션, 인자의 @ :: , 역슬래시 //, ASCII 가 아닌 대시·따옴표·공백, 제어 문자, findstr 의 주소 문구 입력 $($kofiaShapeDeny.Count)건은 거부한다 $(if ($badShape) { '(통과·오류: ' + ($badShape -join ' / ') + ')' })" { $badShape.Count -eq 0 }
Check "WebFetch·Chrome 확장 이동·Playwright 이동의 그 주소 $($kofiaUrlDeny.Count)건은 거부한다 $(if ($badUrl) { '(통과·오류: ' + ($badUrl -join ' / ') + ')' })" { $badUrl.Count -eq 0 }
Check "결정상 거부(오탐 미대응): 읽기 명령(sed·head·tail·grep·rg·cat·wc·Select-String·Get-Content) 인자에 주소 문구가 있는 입력 $($kofiaAllow.Count)건은 거부한다 $(if ($badRead) { '(통과·오류: ' + ($badRead -join ' / ') + ')' })" { $badRead.Count -eq 0 }

# ================================================================== 9. 실행 정책
Write-Host '9. 실행 정책'
$hookFiles = @(Get-ChildItem -LiteralPath (Join-Path $repo 'plugins') -Filter hooks.json -Recurse | Where-Object { $_.FullName -notmatch '\\(kw-doc-formats|kw-devops|kw-dashboard|kw-design|kw-github)\\' })
$pwshEntries = @()
foreach ($hf in $hookFiles) {
    $hj = Read-JsonFile $hf.FullName
    foreach ($ev in $hj.hooks.PSObject.Properties) { foreach ($grp in @($ev.Value)) { foreach ($h in @($grp.hooks)) {
        $cmdText = "$($h.command) $(@($h.args) -join ' ')"
        if ($cmdText -match '(?i)\b(pwsh|powershell)(\.exe)?\b') { $pwshEntries += [pscustomobject]@{ File = $hf.FullName; Event = $ev.Name; Matcher = $grp.matcher; Hook = $h; Text = $cmdText } }
    } } }
}
$noBypass = @($pwshEntries | Where-Object { $_.Text -notmatch '(?i)-ExecutionPolicy\s+Bypass' } | ForEach-Object { "$($_.Event)/$($_.Matcher)" })
Check "새 플러그인 4개의 hooks.json 에서 pwsh 로 실행하는 훅 $($pwshEntries.Count)개가 모두 -ExecutionPolicy Bypass 를 넘긴다 $(if ($noBypass) { '(' + ($noBypass -join ', ') + ')' })" { ($pwshEntries.Count -gt 0) -and ($noBypass.Count -eq 0) }
# 실행 정책이 제한(Restricted)된 PC 를 흉내 낸다. PowerShell 은 PSExecutionPolicyPreference 환경 변수를 프로그램 범위 정책으로 쓴다.
# 훅을 hooks.json 의 인자 그대로 실행해 정책 오류 없이 끝나는지 본다(세션 점검 훅은 아래에서 따로 본다).
$restrictedEnv = @{ PSExecutionPolicyPreference = 'Restricted'; USERPROFILE = $kHome; CLAUDE_PLUGIN_ROOT = $ct; KWCT_PYTHON3_PROBE = 'real' }
$policyBad = @()
foreach ($e in @($pwshEntries | Where-Object { $_.Text -notmatch 'session-check\.ps1' })) {
    $args2 = @($e.Hook.args | ForEach-Object { "$_".Replace('${CLAUDE_PLUGIN_ROOT}', (Split-Path -Parent (Split-Path -Parent $e.File))) })
    $tool = if ("$($e.Matcher)" -match 'PowerShell') { 'PowerShell' } elseif ("$($e.Matcher)" -match 'Bash') { 'Bash' } else { "$($e.Matcher)" }
    $r = Invoke-Child $ps7 $args2 60 $restrictedEnv (@{ hook_event_name = 'PreToolUse'; tool_name = $tool; tool_input = @{ command = 'ls'; file_path = (Join-Path $tmp 'x.md'); url = 'https://example.invalid/' } } | ConvertTo-Json -Compress)
    if ($r.Code -ne 0 -or $r.Out -match '(?i)SecurityError|PSSecurityException|스크립트 실행이 사용하지 않도록|running scripts is disabled') { $policyBad += "$(Split-Path -Leaf ($args2[-1]))(종료 코드 $($r.Code))" }
}
Check "실행 정책 제한 환경에서 hooks.json 인자 그대로 실행한 pwsh 훅이 정책 오류 없이 끝난다 $(if ($policyBad) { '(' + ($policyBad -join ', ') + ')' })" { $policyBad.Count -eq 0 }
# 세션 점검 훅은 동기화를 -ExecutionPolicy 없이 pwsh -File 로 호출한다. hooks.json 이 넘긴 Bypass 가 환경 변수로 자식 프로그램에 이어지는지
# 실행 정책 제한 가짜 PC 에서 확인한다. 사내 지침 복사본을 지워 훅이 동기화를 호출하게 만들고, 동기화 파일은 대체 파일로 둔다.
$policySync = $false
try {
    $pcP = New-FakePc -Version '0.1.1' -Root (Join-Path $tmp '실행 정책 가짜 PC')
    Remove-Item -LiteralPath (Join-Path $pcP.Config 'kw-ax\claude-md-ko.md') -Force
    $pcP.Env['PSExecutionPolicyPreference'] = 'Restricted'
    $hp = Invoke-FakePcSessionCheck -Pc $pcP -PluginRoot (New-StubCt $ct (Join-Path $tmp '실행 정책 ct'))
    $policySync = (Test-Path -LiteralPath (Join-Path $pcP.Root 'sync-stub.log')) -and ($hp.Output -notmatch '(?i)SecurityError|스크립트 실행이 사용하지 않도록')
} catch { Write-Host "  실행 실패: $($_.Exception.Message)" -ForegroundColor Red }
Check '실행 정책 제한 가짜 PC 에서 세션 점검 훅(hooks.json 과 같은 Bypass 인자)이 호출한 동기화도 실행된다' { $policySync }
$spawns = @()
foreach ($f in Get-ChildItem -LiteralPath (Join-Path $repo 'plugins') -Include *.ps1 -Recurse | Where-Object { $_.FullName -notmatch '\\(kw-doc-formats|kw-devops|kw-dashboard|kw-design|kw-github)\\' }) {
    $i = 0
    foreach ($line in [System.IO.File]::ReadAllLines($f.FullName)) {
        $i++
        if ($line -match '^\s*#') { continue }
        if ($line -match '(?i)\bpwsh(\.exe)?\b[^#]*-File\b' -and $line -notmatch '(?i)-ExecutionPolicy') { $spawns += "$($f.Name):$i" }
    }
}
if ($spawns) { Note "pwsh -File 를 -ExecutionPolicy 없이 호출하는 줄: $($spawns -join ', '). 부모 프로그램의 Bypass 가 환경 변수로 이어져 실행된다(위 검사). 설치기(KiwoomAX/kw_install setup.ps1 의 동기화 호출)도 같은 방식이고 setup.cmd 가 Bypass 로 실행한다(읽기만 함)." }

# ================================================================== 11. if 조건 등록(참고)
Write-Host '11. hooks.json 의 if 조건 등록(참고, 집계 제외)'
foreach ($pair in @(@('kw-control-tower', 'history-guard.py'), @('kw-build', 'save_guard.py'))) {
    $hj = Read-JsonFile (Join-Path $repo "plugins\$($pair[0])\hooks\hooks.json")
    $regs = @($hj.hooks.PreToolUse | ForEach-Object { $grp = $_; @($_.hooks) | Where-Object { "$($_.command)" -match [regex]::Escape($pair[1]) } | ForEach-Object { "matcher=$($grp.matcher) if=$($_.if)" } })
    Note "$($pair[1]) 등록: $($regs -join ' / ')"
}

# ================================================================== 12. 에이전트
Write-Host '12. shared-repo-reviewer 에이전트'
$agent = Get-Content -LiteralPath (Join-Path $repo 'plugins\kw-build\agents\shared-repo-reviewer.md') -Raw -Encoding UTF8
$refs = @([regex]::Matches($agent, '\$\{CLAUDE_PLUGIN_ROOT\}/([\w./-]+)') | ForEach-Object { $_.Groups[1].Value } | Select-Object -Unique)
$absent = @($refs | Where-Object { -not (Test-Path -LiteralPath (Join-Path $repo "plugins\kw-build\$_")) })
Check "에이전트가 `${CLAUDE_PLUGIN_ROOT}/ 로 가리키는 파일($($refs -join ', '))이 kw-build 안에 있다 $(if ($absent) { '(없음: ' + ($absent -join ', ') + ')' })" { ($refs.Count -gt 0) -and ($absent.Count -eq 0) }
Note '에이전트 정의 본문의 ${CLAUDE_PLUGIN_ROOT} 를 클로드 코드가 치환하는지는 확인하지 못함(이 PC 의 클로드 코드 변경 기록에 에이전트 본문 치환 항목이 없고, 실제 claude 실행은 단위 7b 승인 대상).'

# ================================================================== D10
Write-Host 'D10. making-team-plugin 번호 목록'
$seqBad = @(); $prev = 0; $ln = 0
foreach ($line in [System.IO.File]::ReadAllLines((Join-Path $ct 'skills\making-team-plugin\SKILL.md'))) {
    $ln++
    if ($line -match '^(\d+)\.\s') { $n = [int]$Matches[1]; if ($n -ne 1 -and $n -ne $prev + 1) { $seqBad += "$ln 행($prev 다음 $n)" }; $prev = $n }
    elseif ($line -match '^#') { $prev = 0 }
}
Check "번호 목록이 1 부터 차례대로다 $(if ($seqBad) { '(' + ($seqBad -join ', ') + ')' })" { $seqBad.Count -eq 0 }

# ================================================================== 4. 전환 시험
if (-not $SkipMigration) {
    Write-Host '4. 전환 시험(test_migration_real.ps1)'
    $mArgs = @('-NoProfile', '-NonInteractive', '-File', (Join-Path $PSScriptRoot 'test_migration_real.ps1'), '-ReportPath', $ReportPath) + @(if ($Quick) { '-Quick' })
    $m = Invoke-Child $ps7 $mArgs 900
    $sum = [regex]::Match($m.Out, '(?m)^통과 (\d+) 건, (실패 없음|실패 (\d+) 건)')
    foreach ($line in ($m.Out -split "`n" | Where-Object { $_ -match '^\s+FAIL ' })) { Write-Host "    $($line.Trim())" -ForegroundColor DarkYellow }
    Check "4 설계 8.3 시나리오 8개 -> $(if ($sum.Success) { $sum.Value } else { "결과 없음(종료 코드 $($m.Code))" })" { $sum.Success -and ($m.Code -eq 0) }
} else { Note '4 전환 시험은 -SkipMigration 으로 실행하지 않았다.' }

# ================================================================== 13. 끝 확인
Write-Host '13. 끝 확인'
Get-ChildItem -LiteralPath $tmp -Recurse -Force -File -ErrorAction SilentlyContinue | ForEach-Object { $_.Attributes = 'Normal' }
Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
Check '이 검사의 임시 폴더를 지웠다' { -not (Test-Path -LiteralPath $tmp) }
Check "이전 플러그인 5개 폴더가 $OldCommit 와 같다(추적 파일 변경·추적하지 않는 새 파일 없음)" {
    $paths = @($oldNames | ForEach-Object { "plugins/$_" })
    & git -C $repo diff --quiet $OldCommit -- @paths
    $same = ($LASTEXITCODE -eq 0)
    $extra = @(& git -C $repo ls-files --others --exclude-standard -- @paths)
    $same -and ($extra.Count -eq 0)
}
foreach ($p in @($LeaderPath, $OriginPath)) {
    Check "git status 가 비어 있다: $p" { (Test-Path -LiteralPath $p) -and (@(& git -C $p status --porcelain).Count -eq 0) -and ($LASTEXITCODE -eq 0) }
}
Check "실제 $realCfg 의 설정·설치 기록·상태·사내 지침 복사본·CLAUDE.md 수정 시각이 시험 전과 같다" {
    @($realFiles | Where-Object { $realBefore[$_] -ne $(if (Test-Path -LiteralPath $_) { (Get-Item -LiteralPath $_).LastWriteTimeUtc.Ticks } else { 0 }) }).Count -eq 0
}

Write-Host ''
if ($script:FailList.Count -eq 0) { Write-Host "통과 $($script:Pass) 건, 실패 없음"; exit 0 }
Write-Host "통과 $($script:Pass) 건, 실패 $($script:FailList.Count) 건"
foreach ($f in $script:FailList) { Write-Host "  - $f" }
exit 1
