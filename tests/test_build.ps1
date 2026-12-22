#Requires -Version 7.0
# kw-build 플러그인 검사(재건축 단위 6b 의 완료 기준: 화면·대시보드·배포 스킬 5개).
#   pwsh -NoProfile -ExecutionPolicy Bypass -File .\tests\test_build.ps1 [-PluginDir <폴더>] [-UnitBase <commit>] [-HotfixOut <파일>] [-ReportDir <폴더>] [-Quick]
#
# 단위 6b 는 kw-design·kw-dashboard·kw-devops 의 스킬 5개를 plugins/kw-build/skills/ 아래로 복사해 옮기고,
# 엑셀 템플릿의 결함(D1~D3)과 D4~D7 을 고친다. 이 파일은 스킬 폴더만 대상으로 한다(plugin.json·훅은 단위 6a 소관이고,
# 6a 의 검사 tests/build/save/ 는 단위 7b 가 이 파일에 합친다).
#
# 검사는 스킬의 스크립트와 템플릿 코드를 임시 폴더에서 실제로 실행해 결과를 본다. 파이썬 실행에는 모두
# tests/build/screens/netguard/sitecustomize.py 가 먼저 실행되어 이 PC 밖으로의 연결과 사내 공용 폴더 접근을 막고 기록한다.
# DBGateway 요청은 tests/build/screens/probe_backend.py 의 가짜 httpx 가 받아 주소·헤더·인증서 설정·리다이렉트 설정만 기록한다. 실제 claude 는 실행하지 않는다.
# 파이썬 실행의 사용자 폴더·설정 폴더·임시 폴더는 검사용 임시 폴더로 바꾼다.
#
# -PluginDir  다른 폴더를 kw-build 로 보고 검사한다(기본값 plugins/kw-build).
# -UnitBase   단위 브랜치가 시작한 commit. 주면 그 뒤 바뀐 파일이 이 단위의 폴더 안에만 있는지 확인한다.
# -HotfixOut  엑셀 두 결함 검사(check_excel_template.py) 출력을 이 파일에도 남긴다(.kdev/report/excel-hotfix-check.txt 용).
# -ReportDir  저장 흐름 보조 검사(tests/build/save/run.ps1)가 시간 기록 timing.md 를 덧붙일 폴더(기본값 리더 작업 공간의 .kdev\report).
# -Quick      저장 흐름 보조 검사의 시간 측정(save_timing.ps1)을 실행하지 않는다. 그 항목은 확인하지 못함으로 출력한다.
# 저장 흐름 보조 검사 tests/build/save/run.ps1 은 이 파일 끝에서 실행한다.
# -LeaderRepo 끝에 git status 가 비어 있어야 하는 리더 작업 공간(기본값 D:\projects\kw-plugins\.claude\worktrees\rebuild, 없으면 확인하지 못함).

param(
    [string]$PluginDir = '',
    [string]$UnitBase = '',
    [string]$HotfixOut = '',
    [string]$LeaderRepo = 'D:\projects\kw-plugins\.claude\worktrees\rebuild',
    [string]$ReportDir = 'D:\projects\kw-plugins\.claude\worktrees\rebuild\.kdev\report',
    [switch]$Quick
)

$ErrorActionPreference = 'Stop'
$Repo = Split-Path -Parent $PSScriptRoot
if (-not $PluginDir) { $PluginDir = Join-Path $Repo 'plugins/kw-build' }
$PluginDir = [IO.Path]::GetFullPath($PluginDir)
$SkillsDir = Join-Path $PluginDir 'skills'
$Helpers   = Join-Path $PSScriptRoot 'build/screens'
$NetGuard  = Join-Path $Helpers 'netguard'
$OfficeDir = Join-Path $Repo 'plugins/kw-office'
$KwDataLib = Join-Path $Repo 'plugins/kw-data/lib'
$Base      = 'fb6cb1e'   # 이전 플러그인 폴더가 그대로여야 하는 commit
$Python    = (Get-Command python -ErrorAction Stop).Source

# 이 단위의 스킬 5개와 옮겨 오기 전 위치
$Moves = [ordered]@{
    'designing-kiwoom-frontend'     = 'plugins/kw-design/skills/designing-kiwoom-frontend'
    'building-kiwoom-dashboard'     = 'plugins/kw-dashboard/skills/building-kiwoom-dashboard'
    'building-dashboard-from-excel' = 'plugins/kw-dashboard/skills/building-dashboard-from-excel'
    'explaining-code-flow'          = 'plugins/kw-dashboard/skills/explaining-code-flow'
    'deploying-kiwoom-service'      = 'plugins/kw-devops/skills/deploying-kiwoom-service'
}
$OldPlugins = @('plugins/kw-design', 'plugins/kw-dashboard', 'plugins/kw-devops')

$script:Pass = 0
$script:Fail = 0
function Assert($label, $cond, $detail = '') {
    if ($cond) { $script:Pass++; Write-Host "PASS  $label" -ForegroundColor Green }
    else {
        $script:Fail++; Write-Host "FAIL  $label" -ForegroundColor Red
        if ($detail) { Write-Host "      $detail" -ForegroundColor DarkGray }
    }
}
function Note($label) { Write-Host "확인하지 못함  $label" -ForegroundColor Yellow }
function Read-Text($path) { if ($path -and (Test-Path -LiteralPath $path)) { return [IO.File]::ReadAllText($path) } return '' }
function Read-Json($path) { if (Test-Path -LiteralPath $path) { return (Get-Content -LiteralPath $path -Raw -Encoding utf8 | ConvertFrom-Json -AsHashtable) } return $null }
function Get-Lf($text) { return ($text -replace "`r`n", "`n") }
# 마크다운 제목(같거나 높은 단계의 다음 제목 전까지)의 본문
function Get-Section($text, $headingRegex) {
    $m = [regex]::Match($text, "(?m)^(#+)\s*$headingRegex.*$")
    if (-not $m.Success) { return '' }
    $level = $m.Groups[1].Value.Length
    $rest = $text.Substring($m.Index + $m.Length)
    $n = [regex]::Match($rest, "(?m)^#{1,$level}\s")
    return $m.Value + $(if ($n.Success) { $rest.Substring(0, $n.Index) } else { $rest })
}
function Get-Fences($text) { return @([regex]::Matches((Get-Lf $text), '(?ms)^```[^\n]*\n.*?^```') | ForEach-Object { $_.Value }) }

$savedOutEnc = [Console]::OutputEncoding
[Console]::OutputEncoding = [Text.UTF8Encoding]::new($false)
$Utf8 = [Text.UTF8Encoding]::new($false)
$Work = Join-Path ([IO.Path]::GetTempPath()) ("kw-build-test-" + [guid]::NewGuid().ToString('N').Substring(0, 8))
$ChildTemp  = Join-Path $Work 'tmp'
$FakeHome   = Join-Path $Work 'home'
$FakeConfig = Join-Path $FakeHome '.claude'
$NetLog     = Join-Path $Work 'netlog.txt'
foreach ($d in @($Work, $ChildTemp, $FakeHome, $FakeConfig)) { New-Item -ItemType Directory -Path $d -Force | Out-Null }
New-Item -ItemType File -Path $NetLog | Out-Null

# 실제 사용자 설정 파일의 수정 시각(검사가 바꾸지 않았는지 끝에 비교). ~/.claude.json 은 실행 중인 클로드 코드가 계속 쓰므로 비교하지 않는다.
$RealHomeFiles = @((Join-Path $HOME '.claude/settings.json'), (Join-Path $HOME '.claude/plugins/installed_plugins.json')) |
    Where-Object { Test-Path -LiteralPath $_ }
$RealHomeBefore = @{}; foreach ($f in $RealHomeFiles) { $RealHomeBefore[$f] = (Get-Item -LiteralPath $f).LastWriteTimeUtc }

function Set-EnvValue($k, $v) {
    if ($null -eq $v) { Remove-Item -LiteralPath "Env:$k" -ErrorAction SilentlyContinue } else { Set-Item -LiteralPath "Env:$k" -Value $v }
}
function Invoke-WithEnv([hashtable]$Vars, [scriptblock]$Body) {
    $saved = @{}
    foreach ($k in $Vars.Keys) { $saved[$k] = [Environment]::GetEnvironmentVariable($k, 'Process'); Set-EnvValue $k $Vars[$k] }
    try { & $Body }
    finally { foreach ($k in $saved.Keys) { Set-EnvValue $k $saved[$k] } }
}
# 파이썬을 검사 환경으로 실행한다. 출력과 종료 코드를 돌려준다.
$script:PyRuns = 0
function Invoke-Py([string[]]$PyArgs, [hashtable]$Vars = @{}) {
    $script:PyRuns++
    $envs = @{
        TEMP = $ChildTemp; TMP = $ChildTemp; PYTHONPATH = $NetGuard; KW_BUILD_NETLOG = $NetLog
        PYTHONDONTWRITEBYTECODE = '1'; PYTHONIOENCODING = 'utf-8'
        USERPROFILE = $FakeHome; HOME = $FakeHome; CLAUDE_CONFIG_DIR = $FakeConfig
        HTTP_PROXY = $null; HTTPS_PROXY = $null; ALL_PROXY = $null; QUERY_GATEWAY_URL = $null; KIWOOM_ACCESS_KEY = $null
    }
    foreach ($k in $Vars.Keys) { $envs[$k] = $Vars[$k] }
    $out = Invoke-WithEnv $envs { & $Python @PyArgs 2>&1 | Out-String }
    return [pscustomobject]@{ Exit = $LASTEXITCODE; Out = $out }
}
$script:RunNo = 0
function New-RunDir($name) {
    $script:RunNo++
    $d = Join-Path $Work ("run{0:d3}-{1}" -f $script:RunNo, $name)
    New-Item -ItemType Directory -Path $d | Out-Null
    return $d
}

try {
    # ── 옮기기 전 스킬(fb6cb1e) 꺼내기 ──
    $Old = Join-Path $Work 'old'
    New-Item -ItemType Directory -Path $Old | Out-Null
    $zip = Join-Path $Work 'old.zip'
    & git -C $Repo archive --format=zip -o $zip $Base -- @($Moves.Values)
    if ($LASTEXITCODE) { throw "git archive $Base 실패" }
    Expand-Archive -Path $zip -DestinationPath $Old
    function Old-Skill($name) { return Join-Path $Old $Moves[$name] }
    function New-Skill($name) { return Join-Path $SkillsDir $name }

    Write-Host '--- 스킬 폴더 ---'
    foreach ($s in $Moves.Keys) {
        $md = Join-Path (New-Skill $s) 'SKILL.md'
        $t = Read-Text $md
        Assert "$s 의 SKILL.md 가 있고 frontmatter 이름이 폴더와 같음" (([regex]::Match($t, '(?m)^name:\s*(\S+)\s*$')).Groups[1].Value -eq $s)
        $desc = ([regex]::Match($t, '(?m)^description:\s*(.+)$')).Groups[1].Value
        Assert "$s 설명이 「Use when」으로 시작하고 YAML 일반 값으로 읽힘(': '·' #' 없음)" ($desc -match '^Use when ' -and -not ($desc -match ': | #'))
    }
    $allFiles = @(foreach ($s in $Moves.Keys) { Get-ChildItem (New-Skill $s) -Recurse -File -ErrorAction SilentlyContinue | Where-Object { $_.FullName -notmatch '[\\/]__pycache__[\\/]' } })
    $docFiles = @($allFiles | Where-Object { $_.Extension -in '.md', '.py', '.json', '.txt', '.ps1' })
    $mdFiles  = @($allFiles | Where-Object { $_.Extension -eq '.md' })

    # ══ 1. 엑셀 두 결함(긴급 수정 브랜치 검사 19건) ══
    Write-Host '--- 엑셀 템플릿 두 결함(check_excel_template.py) ---'
    $Tpl = Join-Path (New-Skill 'building-dashboard-from-excel') 'templates'
    $hot = Invoke-Py @((Join-Path $Helpers 'check_excel_template.py'), $Tpl)
    Write-Host ($hot.Out.TrimEnd() -replace '(?m)^', '    | ')
    if ($HotfixOut) { [IO.File]::WriteAllText([IO.Path]::GetFullPath($HotfixOut), $hot.Out, $Utf8) }
    $hp = ([regex]::Matches($hot.Out, '(?m)^PASS  ')).Count
    $hf = ([regex]::Matches($hot.Out, '(?m)^FAIL  ')).Count
    Assert "check_excel_template.py 19건이 모두 통과(PASS $hp, FAIL $hf, 종료 코드 $($hot.Exit))" ($hot.Exit -eq 0 -and $hp -eq 19 -and $hf -eq 0)

    # ══ 2. D3: 템플릿 백엔드의 DBGateway 연결 ══
    Write-Host '--- D3 템플릿 백엔드 연결 ---'
    $Back = Join-Path $Tpl 'backend'
    $gwCopy = Join-Path $Back 'gateway.py'
    $gwOrig = Join-Path $KwDataLib 'gateway.py'
    $same = (Test-Path $gwCopy) -and (Test-Path $gwOrig) -and
            ([Convert]::ToBase64String([IO.File]::ReadAllBytes($gwCopy)) -eq [Convert]::ToBase64String([IO.File]::ReadAllBytes($gwOrig)))
    Assert 'templates/backend/gateway.py 가 kw-data lib/gateway.py 와 바이트 단위로 같음' $same

    $Probe = Join-Path $Helpers 'probe_backend.py'
    function Invoke-Probe($backDir, $mode, [hashtable]$Vars, [string[]]$Extra = @()) {
        $d = New-RunDir "probe-$mode"
        $out = Join-Path $d 'probe.json'
        $r = Invoke-Py (@($Probe, $backDir, $mode, $out) + $Extra + @('--kwdata-lib', $KwDataLib)) $Vars
        $j = Read-Json $out
        if ($null -eq $j) { Write-Host "      probe 출력: $($r.Out.Trim())" -ForegroundColor DarkGray }
        return $j
    }
    $key = @{ KIWOOM_ACCESS_KEY = " key-123`n" }
    $other = 'http://gw.example/dbg'

    # 키 없음: winus.fetch 가 요청 없이 MissingKeyError(kw-data 의 발급 안내 문구)
    $nk = Invoke-Probe $Back 'winus' @{}
    $nkMsg = if ($nk -and $nk.kwdata.key_error) { $nk.kwdata.key_error.message } else { $null }
    Assert "접근 키가 없으면 winus.fetch 가 gateway 복사본의 MissingKeyError 를 냄(받은 오류: $($nk.error.module).$($nk.error.type))" (
        $nk -and $nk.error -and $nk.error.type -eq 'MissingKeyError' -and $nk.error.module -eq 'gateway')
    Assert 'MissingKeyError 문구가 kw-data gateway.access_key() 의 발급 안내와 같음' ($nk -and $nkMsg -and $nk.error.message -eq $nkMsg) "받은 문구: $($nk.error.message)"
    Assert '접근 키가 없으면 요청을 보내지 않음' ($nk -and @($nk.requests).Count -eq 0)

    # 화면 업로드 흐름의 키 없음(2026-12-16 결정: upload.fetch_winus 가 MissingKeyError 를 잡아 발급 안내를 화면에 보인다).
    # 응답 모양: fetch_winus 는 다른 조회 실패(권한 없음·응답 이상)와 같이 (None, {"status": "failed", "message": ...}) 를 돌려주므로
    # 화면 API 는 200 과 그 실패 응답을 돌려준다. 화면(ExcelFeaturePage.tsx)은 200 의 message 와 200 이 아닌 응답의 detail(글자)을
    # 같은 자리에 보이므로, 4xx 와 detail 로 돌려줘도 통과로 본다. 500 은 화면에 「요청 실패(500)」만 보인다.
    $ud = New-RunDir 'upload-nokey'
    $null = Invoke-Py @((Join-Path $Helpers 'probe_upload.py'), $Back, (Join-Path $ud 'r.json'), (Join-Path $ud 'state'), '--kwdata-lib', $KwDataLib)
    $uj = Read-Json (Join-Path $ud 'r.json')
    $keyMsg = if ($uj -and $uj.kwdata.key_error) { [string]$uj.kwdata.key_error.message } else { '' }
    $keyPage = if ($uj) { [string]$uj.kwdata.key_page } else { '' }
    $hasGuide = { param($t) $keyMsg -and $keyPage -and ($t -is [string]) -and $t.Contains($keyMsg) -and $t.Contains($keyPage) }
    $dr = if ($uj) { $uj.runs.direct } else { $null }
    Assert '접근 키가 없으면 upload.fetch_winus 가 오류를 내지 않고 실패 응답(status failed)에 kw-data 의 발급 안내 문구(발급 화면 주소 포함)를 넣어 돌려줌' (
        $dr -and -not $dr.exception -and $null -eq $dr.rows -and $dr.failed -and $dr.failed.status -eq 'failed' -and (& $hasGuide $dr.failed.message)) "결과: $($dr | ConvertTo-Json -Compress -Depth 4) 오류: $($uj.error.message)"
    Assert '접근 키가 없으면 upload.fetch_winus 가 요청을 보내지 않음' ($dr -and @($dr.requests).Count -eq 0)
    foreach ($c in @(@{ n = '업로드(POST /upload)'; k = 'upload' }, @{ n = 'WINUS 다시 받기(POST /refetch)'; k = 'refetch' })) {
        $r = if ($uj) { $uj.runs[$c.k] } else { $null }
        $sc = if ($r) { $r.status_code } else { $null }
        $shown = $r -and $r.body -and (($sc -eq 200 -and ($r.body.status -in @('failed', 'rejected')) -and (& $hasGuide $r.body.message)) -or
                                       ($sc -ge 400 -and $sc -lt 500 -and (& $hasGuide $r.body.detail)))
        Assert "접근 키가 없으면 화면 API $($c.n)이 500 이 아니라 발급 안내(kw-data 문구·발급 화면 주소)를 화면에 보일 응답으로 돌려줌(상태 코드 $sc)" $shown "응답: $($r | ConvertTo-Json -Compress -Depth 4)"
        Assert "접근 키가 없으면 화면 API $($c.n)이 요청을 보내지 않음" ($r -and $null -ne $r.requests -and @($r.requests).Count -eq 0)
        $rk = if ($uj) { $uj.runs["$($c.k)_key"] } else { $null }
        Assert "대조: 접근 키가 있으면 같은 $($c.n) 흐름이 WINUS 조회 1건을 보내고 저장함(키 없음 실행이 조회 단계까지 가는 흐름임)" (
            $rk -and $rk.status_code -eq 200 -and $rk.body.status -eq 'saved' -and @($rk.requests).Count -eq 1) "응답: $($rk | ConvertTo-Json -Compress -Depth 4)"
    }

    # 주소·키를 gateway_url()·access_key() 로 얻는지(복사본의 두 함수를 표시 값으로 바꿔 실행)
    $sw = Invoke-Probe $Back 'winus' $key @('--sentinel')
    $ss = Invoke-Probe $Back 'store' @{} @('--sentinel')
    Assert 'winus.fetch 가 주소를 gateway_url(), 키를 access_key() 로 얻음' ($sw -and -not $sw.error -and @($sw.requests).Count -eq 1 -and
        $sw.requests[0].url -eq 'http://sentinel.invalid/gw/winus/query/7' -and $sw.requests[0].headers.Authorization -eq 'Bearer sentinel-key') "요청: $($sw.requests | ConvertTo-Json -Compress -Depth 5) 오류: $($sw.error.message)"
    Assert '샌드박스 저장(SandboxClient)이 주소를 gateway_url() 로 얻고 로그인 토큰을 그대로 보냄' ($ss -and -not $ss.error -and @($ss.requests).Count -eq 1 -and
        $ss.requests[0].url -eq 'http://sentinel.invalid/gw/sandbox/select' -and $ss.requests[0].headers.Authorization -eq 'Bearer tok') "요청: $($ss.requests | ConvertTo-Json -Compress -Depth 5) 오류: $($ss.error.message)"

    # 주소·헤더가 데이터 스킬(kw-data gateway.py)과 같음
    $wDef = Invoke-Probe $Back 'winus' $key
    $wSet = Invoke-Probe $Back 'winus' ($key + @{ QUERY_GATEWAY_URL = $other })
    $sDef = Invoke-Probe $Back 'store' @{}
    foreach ($c in @(@{ n = 'winus 기본 주소'; r = $wDef; path = '/winus/query/7'; auth = { param($k) "Bearer $($k.key)" } },
                     @{ n = 'winus QUERY_GATEWAY_URL 지정'; r = $wSet; path = '/winus/query/7'; auth = { param($k) "Bearer $($k.key)" } },
                     @{ n = '샌드박스 기본 주소'; r = $sDef; path = '/sandbox/select'; auth = { param($k) 'Bearer tok' } })) {
        $r = $c.r
        $ok = $r -and -not $r.error -and @($r.requests).Count -eq 1 -and $r.kwdata.url -and
              $r.requests[0].url -eq ($r.kwdata.url.TrimEnd('/') + $c.path) -and $r.requests[0].headers.Authorization -eq (& $c.auth $r.kwdata)
        Assert "$($c.n): 보낸 주소·인증 헤더가 kw-data gateway_url()·access_key() 와 같음" $ok "요청: $($r.requests | ConvertTo-Json -Compress -Depth 5) kw-data: $($r.kwdata | ConvertTo-Json -Compress) 오류: $($r.error.message)"
    }

    # 인증서·리다이렉트: kw-data 데이터 스킬과 같음(2026-12-16 사내 인증서 신뢰 추가 승인).
    # gateway.py 복사본의 client()(또는 tls_context())로 연결하고, AX1 주소에서만 인증서 확인을 끄고(임시), 리다이렉트를 따라가지 않는다.
    function Get-TlsCanon($t) {
        if (-not $t) { return '<기록 없음>' }
        return ([ordered]@{ kind = $t.kind; verify_mode = $t.verify_mode; check_hostname = $t.check_hostname
                default_store = $t.default_store; follow_redirects = $t.follow_redirects } | ConvertTo-Json -Compress)
    }
    foreach ($c in @(@{ n = 'winus'; r = $wDef }, @{ n = '샌드박스 저장'; r = $sDef })) {
        $r = $c.r
        $ref = if ($r -and $r.kwdata.client) { Get-TlsCanon $r.kwdata.client.tls } else { '<kw-data client() 기록 없음>' }
        $got = if ($r -and @($r.requests).Count -eq 1) { Get-TlsCanon $r.requests[0].tls } else { '<요청 기록 없음>' }
        Assert "$($c.n) 요청의 인증서·리다이렉트 설정이 kw-data gateway.client() 와 같음(kw-data $ref, 템플릿 $got)" ($ref -notmatch '^<' -and $ref -eq $got)
        $t = if ($r -and @($r.requests).Count -eq 1) { $r.requests[0].tls } else { $null }
        Assert "$($c.n) 요청이 AX1 기본 주소에서 인증서 확인을 끄고(임시) 리다이렉트를 따라가지 않음" (
            $t -and $t.kind -eq 'context' -and $t.verify_mode -eq 'CERT_NONE' -and $t.follow_redirects -eq $false)
        Assert "$($c.n) 실행이 gateway.py 복사본의 client() 또는 tls_context() 를 거침(호출: $(@($r.tls_calls) -join ', '))" ($r -and @($r.tls_calls).Count -gt 0)
    }
    $https = @{ QUERY_GATEWAY_URL = 'https://gw.test.invalid/dbgateway' }
    foreach ($c in @(@{ n = 'winus'; r = (Invoke-Probe $Back 'winus' ($key + $https)) }, @{ n = '샌드박스 저장'; r = (Invoke-Probe $Back 'store' $https) })) {
        $t = if ($c.r -and @($c.r.requests).Count -eq 1) { $c.r.requests[0].tls } else { $null }
        Assert "$($c.n) 요청이 AX1 이 아닌 https 주소에서는 기본 신뢰 목록으로 인증서를 확인함" ($t -and $t.default_store -and $t.verify_mode -eq 'CERT_REQUIRED' -and $t.check_hostname)
    }
    $verifyOff = @(Get-ChildItem $Back -Filter *.py -File -ErrorAction SilentlyContinue | Where-Object { $_.Name -ne 'gateway.py' -and [IO.File]::ReadAllText($_.FullName) -match 'verify\s*=\s*False|CERT_NONE|check_hostname\s*=\s*False' })
    Assert "templates/backend 의 gateway.py 밖에 인증서 확인을 끄는 코드(verify=False 등)가 없음$(if ($verifyOff) { ': ' + ($verifyOff.Name -join ', ') })" ((Test-Path $Back) -and $verifyOff.Count -eq 0)
    $tplDocs = (@(Get-ChildItem $Tpl -Recurse -Filter *.md -File -ErrorAction SilentlyContinue | ForEach-Object { [IO.File]::ReadAllText($_.FullName) }) -join "`n")
    $certPara = @(($tplDocs -split "`n\s*`n") | Where-Object { $_ -match '인증서' -and $_ -match '임시' -and $_ -match '교체' })
    Assert '템플릿 문서(templates 아래 .md)가 AX1 주소의 인증서 확인을 임시로 끈 사실과 교체 방법을 안내함' ($certPara.Count -gt 0)

    # 연결 지점이 한 곳
    $sites = @($wDef, $sDef) | Where-Object { $_ } | ForEach-Object { $_.clients } | ForEach-Object { $_.site } | Sort-Object -Unique
    Assert "실행: winus·샌드박스 요청의 연결을 만드는 템플릿 코드가 1곳(gateway.py 복사본 안은 세지 않음. 찾은 곳: $($sites -join ', '))" (
        @($sites).Count -eq 1 -and -not ($sites[0] -like 'gateway.py:*'))
    $httpxRe = '\bhttpx\.(Client|AsyncClient|post|get|put|patch|delete|request|stream|head|options)\s*\(|\bgateway\.client\s*\(|(?<![\w.])client\s*\('
    $staticHits = @(Get-ChildItem $Back -Filter *.py -File -ErrorAction SilentlyContinue | Where-Object Name -ne 'gateway.py' | ForEach-Object {
            $f = $_
            $n = 0
            foreach ($line in (Get-Content -LiteralPath $f.FullName -Encoding utf8)) { $n++; if ($line -match $httpxRe -and $line -notmatch '^\s*#') { "$($f.Name):$n" } }
        })
    Assert "정적: templates/backend 의 gateway.py 밖에서 연결을 만드는 줄(httpx.Client 등·client())이 정확히 1줄($($staticHits -join ', '))" ($staticHits.Count -eq 1)
    $envHits = @(Get-ChildItem $Back -Filter *.py -File -ErrorAction SilentlyContinue | Where-Object Name -ne 'gateway.py' |
            Where-Object { [IO.File]::ReadAllText($_.FullName) -match '(environ|getenv)[^\n]*(KIWOOM_ACCESS_KEY|QUERY_GATEWAY_URL)' })
    Assert "templates/backend 의 gateway.py 밖 파일이 KIWOOM_ACCESS_KEY·QUERY_GATEWAY_URL 을 환경 변수에서 직접 읽지 않음$(if ($envHits) { ': ' + ($envHits.Name -join ', ') })" (
        (Test-Path $Back) -and $envHits.Count -eq 0)
    $readme = Read-Text (Join-Path $Tpl 'README.md')
    $gwLine = @(($readme -split "`n") | Where-Object { $_ -match 'QUERY_GATEWAY_URL' })
    Assert 'templates/README.md 가 QUERY_GATEWAY_URL 에 기본값이 있다고 안내함(D2)' ($gwLine.Count -gt 0 -and @($gwLine | Where-Object { $_ -match '기본값' }).Count -gt 0)
    $imp = New-RunDir 'imports'
    $null = Invoke-Py @((Join-Path $Helpers 'probe_misc.py'), 'imports', (Join-Path (New-Skill 'building-dashboard-from-excel') 'scripts'), (Join-Path $imp 'r.json'))
    $ij = Read-Json (Join-Path $imp 'r.json')
    Assert "엑셀 스킬 스크립트와 템플릿 백엔드 모듈을 불러올 수 있음(gateway 복사본 경로 포함)$(if ($ij -and $ij.errors.Count) { ': ' + (($ij.errors.GetEnumerator() | ForEach-Object { "$($_.Key) $($_.Value)" }) -join '; ') })" (
        $ij -and $ij.errors.Count -eq 0 -and @($ij.ok).Count -eq 9)

    # ══ 3. D4: 보조 문서의 경로 변수 ══
    Write-Host '--- D4 경로 변수 ---'
    $pathVar = @($mdFiles | Where-Object { $_.Name -ne 'SKILL.md' -and [IO.File]::ReadAllText($_.FullName) -match 'CLAUDE_SKILL_DIR|CLAUDE_PLUGIN_ROOT' })
    Assert "보조 문서(SKILL.md 밖의 .md)에 경로 변수가 없음$(if ($pathVar) { ': ' + ($pathVar | ForEach-Object { $_.FullName.Substring($SkillsDir.Length + 1) }) -join ', ' })" ($mdFiles.Count -gt 0 -and $pathVar.Count -eq 0)
    $bkdText = Read-Text (Join-Path (New-Skill 'building-kiwoom-dashboard') 'SKILL.md')
    foreach ($s in @('check_central.py', 'check_feature.py', 'import_feature.py', 'resume_state.py', 'cleanup_check.py')) {
        Assert "building-kiwoom-dashboard SKILL.md 가 $s 를 `${CLAUDE_SKILL_DIR}/scripts/ 로 실행함(adopting-feature-repo.md 에서 옮김)" ($bkdText.Contains('${CLAUDE_SKILL_DIR}/scripts/' + $s))
    }
    $broken = @()
    foreach ($f in $mdFiles) {
        $t = [IO.File]::ReadAllText($f.FullName)
        foreach ($l in [regex]::Matches($t, '\]\(([^)#\s]+)')) {
            $target = $l.Groups[1].Value
            if ($target -match '^[a-z]+:') { continue }
            if (-not (Test-Path (Join-Path $f.DirectoryName $target))) { $broken += "$($f.Name) -> $target" }
        }
        if ($f.Name -eq 'SKILL.md') {
            foreach ($l in [regex]::Matches($t, '\$\{CLAUDE_SKILL_DIR\}/([^"\s`)<]+)')) {
                if (-not (Test-Path (Join-Path $f.DirectoryName $l.Groups[1].Value))) { $broken += "$($f.Directory.Name)/SKILL.md -> `${CLAUDE_SKILL_DIR}/$($l.Groups[1].Value)" }
            }
        }
    }
    Assert "문서의 상대 링크와 SKILL.md 의 `${CLAUDE_SKILL_DIR} 경로가 모두 실제로 있음$(if ($broken) { ': ' + ($broken -join ', ') })" ($mdFiles.Count -gt 0 -and $broken.Count -eq 0)

    # ══ 4. D5: run_repo.py doctor 가 찾는 브라우저 ══
    Write-Host '--- D5 브라우저 찾기 ---'
    $runRepo = Join-Path (New-Skill 'explaining-code-flow') 'scripts/run_repo.py'
    function Invoke-Doctor($name, [string[]]$browsers) {
        $d = New-RunDir "doctor-$name"
        $dirs = @{}
        foreach ($k in 'pf', 'pf86', 'local', 'bin') { $dirs[$k] = Join-Path $d $k; New-Item -ItemType Directory -Path $dirs[$k] | Out-Null }
        New-Item -ItemType File -Path (Join-Path $dirs.bin 'uv.exe') | Out-Null   # doctor 가 찾는 uv(빈 파일)
        foreach ($b in $browsers) {
            $p = $b.Replace('<pf>', $dirs.pf).Replace('<pf86>', $dirs.pf86).Replace('<local>', $dirs.local)
            New-Item -ItemType Directory -Path (Split-Path $p) -Force | Out-Null
            New-Item -ItemType File -Path $p | Out-Null
        }
        # 64비트 프로세스의 ProgramFiles 는 Windows 가 ProgramW6432 값으로 다시 채우므로 두 값을 같은 가짜 폴더로 둔다.
        return Invoke-Py @($runRepo, 'doctor') @{
            ProgramFiles = $dirs.pf; 'ProgramFiles(x86)' = $dirs.pf86; ProgramW6432 = $dirs.pf; LOCALAPPDATA = $dirs.local; PATH = $dirs.bin
        }
    }
    $dNone  = Invoke-Doctor 'none' @()
    $dLocal = Invoke-Doctor 'local-chrome' @('<local>\Google\Chrome\Application\chrome.exe')
    $dPf    = Invoke-Doctor 'pf-chrome' @('<pf>\Google\Chrome\Application\chrome.exe')
    $dEdge  = Invoke-Doctor 'edge' @('<pf86>\Microsoft\Edge\Application\msedge.exe')
    Assert '가짜 PC: 브라우저가 없으면 doctor 가 실패(종료 코드 1)' ((Test-Path $runRepo) -and $dNone.Exit -eq 1) $dNone.Out.Trim()
    Assert '가짜 PC: %LOCALAPPDATA%\Google\Chrome\Application\chrome.exe 만 있으면 doctor 통과' ($dLocal.Exit -eq 0) $dLocal.Out.Trim()
    Assert '가짜 PC: Program Files 의 Chrome 만 있으면 doctor 통과(기존 동작)' ($dPf.Exit -eq 0) $dPf.Out.Trim()
    Assert '가짜 PC: Edge(Program Files (x86)\Microsoft\Edge\Application\msedge.exe)만 있으면 doctor 통과' ($dEdge.Exit -eq 0) $dEdge.Out.Trim()
    # doctor 가 Edge 만 있는 PC 를 통과시키면 화면 캡처도 Edge 로 실행되어야 한다(정적 확인: capture.py 가 msedge 채널을 씀)
    $capText = Read-Text (Join-Path (New-Skill 'explaining-code-flow') 'scripts/capture.py')
    Assert '정적: doctor 가 Edge 만 있는 PC 를 통과시키면 capture.py 도 msedge 채널을 쓸 수 있음' ($dEdge.Exit -ne 0 -or $capText -match 'msedge')

    # ══ 5. D6: 샌드박스 create 안내를 인자 해석기에 넣기 ══
    Write-Host '--- D6 샌드박스 create 안내 ---'
    # 2026-12-16 결정: kw-data 는 꺼질 수 있으므로 엑셀 스킬 안에 sandbox.py 복사본을 두고 11단계는 그 복사본을 쓴다.
    # 복사본과 kw-data 원본의 일치 검사는 단위 7b 소관이라 여기서 하지 않는다.
    $bxSkill = New-Skill 'building-dashboard-from-excel'
    $bxText = Read-Text (Join-Path $bxSkill 'SKILL.md')
    $copySandbox = @(Get-ChildItem $bxSkill -Recurse -File -Filter 'sandbox.py' -ErrorAction SilentlyContinue)
    Assert "엑셀 스킬 안에 sandbox.py 복사본이 하나 있음($(@($copySandbox | ForEach-Object { $_.FullName.Substring($bxSkill.Length + 1) }) -join ', '))" ($copySandbox.Count -eq 1)
    $sandboxPy = if ($copySandbox.Count -eq 1) { $copySandbox[0].FullName } else { $null }
    Write-Host "    인자 해석기: $(if ($sandboxPy) { $sandboxPy } else { '<복사본 없음>' })"
    $sec11 = Get-Section $bxText '11\.'
    $copyRel = if ($sandboxPy) { $sandboxPy.Substring($bxSkill.Length + 1).Replace('\', '/') } else { '<복사본 없음>' }
    Assert "엑셀 스킬 11단계가 복사본을 `${CLAUDE_SKILL_DIR}/$copyRel 로 실행함" ($sandboxPy -and $sec11.Contains('${CLAUDE_SKILL_DIR}/' + $copyRel))
    $spans = @([regex]::Matches($sec11, '`([^`]*\bcreate\s+--spec\b[^`]*)`') | ForEach-Object { $_.Groups[1].Value })
    Assert "엑셀 스킬 11단계에 샌드박스 create --spec 안내가 있음($($spans.Count)곳)" ($spans.Count -gt 0)
    foreach ($sp in $(if ($sandboxPy) { $spans } else { @() })) {
        $cmdText = [regex]::Replace($sp, '<[^>]*>', 'X')
        $cmdText = $cmdText -replace '^.*?\bcreate\b', 'create'
        $argv = @([regex]::Matches($cmdText, '"([^"]*)"|''([^'']*)''|(\S+)') | ForEach-Object { if ($_.Groups[1].Success) { $_.Groups[1].Value } elseif ($_.Groups[2].Success) { $_.Groups[2].Value } else { $_.Groups[3].Value } })
        $d = New-RunDir 'parse'
        $null = Invoke-Py (@((Join-Path $Helpers 'probe_misc.py'), 'parse', $sandboxPy, (Join-Path $d 'r.json')) + $argv)
        $pj = Read-Json (Join-Path $d 'r.json')
        Assert "안내 「$sp」 를 샌드박스 인자 해석기에 넣으면 create 로 해석되고 --purpose 가 채워짐" ($pj -and $pj.parsed -and $pj.args.cmd -eq 'create' -and $pj.args.purpose) "결과: $($pj | ConvertTo-Json -Compress -Depth 4)"
    }

    # ══ 5b. 엑셀 스킬 5·8단계가 kw-data 없이 실행됨(2026-12-17 단위 6b 판정 불합격 1회 처리) ══
    # 설계 5.4 「kw-data 없이도 모든 단계」: 5·8단계는 searching-winus 스킬이 아니라 엑셀 스킬 안의 fetch_manifest.py 복사본으로 실행한다.
    Write-Host '--- 엑셀 스킬 5·8단계 → fetch_manifest.py 복사본 ---'
    $fmRel = 'copies/skills/searching-winus/scripts/fetch_manifest.py'
    $fmPy = Join-Path $bxSkill $fmRel
    Assert "엑셀 스킬 안에 fetch_manifest.py 복사본이 있음($fmRel)" (Test-Path -LiteralPath $fmPy)
    Write-Host "    인자 해석기: $fmPy"
    foreach ($st in @(@{ n = '5'; t = (Get-Section $bxText '5\.') }, @{ n = '8'; t = (Get-Section $bxText '8\.') })) {
        $secT = Get-Lf $st.t
        Assert "엑셀 스킬 $($st.n)단계가 복사본을 `${CLAUDE_SKILL_DIR}/$fmRel 로 실행함" ($secT.Contains('${CLAUDE_SKILL_DIR}/' + $fmRel))
        # 명령은 줄 안 코드(`...`)나 코드 블록의 한 줄에 있다. 경로 뒤의 인자만 꺼내고 <...> 자리는 1 로 채운다(id·글자 인자 모두 받는 값).
        $cmds = @(@([regex]::Matches($secT, '`([^`\n]*fetch_manifest\.py[^`\n]*)`') | ForEach-Object { $_.Groups[1].Value }) +
                  @(Get-Fences $secT | ForEach-Object { $_ -split "`n" } | Where-Object { $_ -match 'fetch_manifest\.py' }) | Sort-Object -Unique)
        Assert "엑셀 스킬 $($st.n)단계에 fetch_manifest.py 를 실행하는 명령이 있음($($cmds.Count)곳)" ($cmds.Count -gt 0)
        foreach ($cmd in $(if (Test-Path -LiteralPath $fmPy) { $cmds } else { @() })) {
            $tail = ([regex]::Match($cmd, 'fetch_manifest\.py"?\s*(.*)$')).Groups[1].Value
            $tail = [regex]::Replace($tail, '<[^>]*>', '1')
            $argv = @([regex]::Matches($tail, '"([^"]*)"|''([^'']*)''|(\S+)') | ForEach-Object { if ($_.Groups[1].Success) { $_.Groups[1].Value } elseif ($_.Groups[2].Success) { $_.Groups[2].Value } else { $_.Groups[3].Value } })
            $d = New-RunDir 'manifest-parse'
            $null = Invoke-Py (@((Join-Path $Helpers 'probe_misc.py'), 'manifest-parse', $fmPy, (Join-Path $d 'r.json')) + $argv)
            $pj = Read-Json (Join-Path $d 'r.json')
            Assert "$($st.n)단계 명령 「$cmd」 를 fetch_manifest.py 복사본의 인자 해석기에 넣으면 해석되고 자체 점검(--selfcheck)이 아님" (
                $pj -and $pj.parsed -and -not $pj.args.selfcheck) "결과: $($pj | ConvertTo-Json -Compress -Depth 4)"
        }
        # searching-winus 를 말하는 문장은 「kw-data 가 있으면」 같은 선택 문구일 때만 허용한다(복사본 경로 안의 이름은 세지 않는다).
        $plain = $secT.Replace($fmRel, '').Replace('copies/skills/searching-winus', '')
        $bad = @(($plain -split '(?<=[.?!])\s+|\n') | Where-Object { $_ -match 'searching-winus' -and $_ -notmatch '있으면' })
        Assert "엑셀 스킬 $($st.n)단계가 searching-winus 스킬로 하라고 하지 않음(「있으면」 선택 문구만 허용)$(if ($bad) { ': ' + ($bad -join ' / ') })" ($secT -ne '' -and $bad.Count -eq 0)
    }
    # 복사본 위치에서 자체 점검: 레지스트리에 값을 만들었다 지우는 _selfcheck_registry 는 빼고 실행한다(실제 사용자 환경을 바꾸므로).
    $d = New-RunDir 'manifest-selfcheck'
    $null = Invoke-Py @((Join-Path $Helpers 'probe_misc.py'), 'manifest-selfcheck', $fmPy, (Join-Path $d 'r.json'))
    $sj = Read-Json (Join-Path $d 'r.json')
    $copiesRoot = [IO.Path]::GetFullPath((Join-Path $bxSkill 'copies')).TrimEnd('\', '/') + [IO.Path]::DirectorySeparatorChar
    $gwFile = if ($sj -and $sj.gateway_file) { [IO.Path]::GetFullPath([string]$sj.gateway_file) } else { '' }
    Assert "fetch_manifest.py 복사본이 엑셀 스킬 안의 gateway.py 복사본을 불러옴(불러온 파일: $gwFile)" ($gwFile -and $gwFile.StartsWith($copiesRoot, [StringComparison]::OrdinalIgnoreCase))
    $docs = if ($sj -and $sj.docs) { @($sj.docs.GetEnumerator()) } else { @() }
    $missing = @($docs | Where-Object { -not $_.Value.is_file } | ForEach-Object { "$($_.Key)=$($_.Value.path)" })
    Assert "fetch_manifest.py 복사본이 경로로 가리키는 문서(access-key.md 등 $($docs.Count)개)가 모두 있음$(if ($missing) { ': ' + ($missing -join ', ') })" (
        $docs.Count -gt 0 -and $missing.Count -eq 0)
    Assert "fetch_manifest.py 복사본 위치에서 자체 점검(--selfcheck, 레지스트리 점검 제외)이 이 PC 안의 가짜 서버로 통과$(if ($sj -and -not $sj.ok) { ': ' + $sj.error })" (
        $sj -and $sj.ok -and @($sj.registry_writes).Count -eq 0) "$(if ($sj) { $sj.trace })"

    # ══ 6. D7: intake_common 의 임시 폴더 삭제 ══
    Write-Host '--- D7 임시 폴더 삭제(파이썬 3.12 미만·이상) ---'
    $bkdScripts = Join-Path (New-Skill 'building-kiwoom-dashboard') 'scripts'
    $rm = @{}
    foreach ($m in 'old', 'new') {
        $d = New-RunDir "rmtree-$m"
        $null = Invoke-Py @((Join-Path $Helpers 'probe_misc.py'), 'rmtree', $bkdScripts, $m, (Join-Path $d 'r.json'))
        $rm[$m] = Read-Json (Join-Path $d 'r.json')
    }
    $o = $rm.old
    Assert "3.12 미만 분기: onerror 로 읽기 전용 파일이 든 임시 폴더를 지움(넘긴 인자 $(@($o.used) -join ', '), 오류 $($o.error))" (
        $o -and -not $o.error -and $o.code -eq 0 -and @($o.used)[-1] -eq 'onerror' -and $o.base -and -not $o.base_left)
    $n = $rm.new
    if ($n -and $n.python -and ([int]$n.python[0] -gt 3 -or ([int]$n.python[0] -eq 3 -and [int]$n.python[1] -ge 12))) {
        Assert "3.12 이상 분기(이 PC 파이썬 $(@($n.python) -join '.')): onexc 로 임시 폴더를 지움(넘긴 인자 $(@($n.used) -join ', '))" (
            -not $n.error -and $n.code -eq 0 -and (@($n.used) -join ',') -eq 'onexc' -and $n.base -and -not $n.base_left)
    } else { Note "3.12 이상 분기: 이 PC 파이썬이 3.12 미만이라 실행하지 못함" }

    # ══ 7. 엑셀 스킬이 엑셀 분석기를 찾는다(원본은 kw-office 로 옮겨지고, 엑셀 스킬은 안에 둔 복사본을 쓴다) ══
    Write-Host '--- 엑셀 스킬 → 엑셀 분석기(스킬 안 복사본) ---'
    $xlsx = Join-Path $Work 'book.xlsx'
    $null = Invoke-Py @((Join-Path $Helpers 'probe_misc.py'), 'xlsx', $xlsx)
    $resultsJson = Join-Path $Work 'results.json'
    $factsJson   = Join-Path $Work 'facts.json'
    [IO.File]::WriteAllText($resultsJson, '{"settings":{"date_input":"x","refresh_unit":"일","allow_today":false},"definitions":[],"date_groups":[],"base_date":"2026-01-02"}', $Utf8)
    [IO.File]::WriteAllText($factsJson, '{"used_cells":{}}', $Utf8)
    function Test-Analyzer($label, $excelSkill, [hashtable]$Vars) {
        $d = New-RunDir 'analyzer'
        $scripts = Join-Path $excelSkill 'scripts'
        $null = Invoke-Py @((Join-Path $Helpers 'probe_misc.py'), 'analyzer', $scripts, $xlsx, (Join-Path $d 'r.json')) $Vars
        $aj = Read-Json (Join-Path $d 'r.json')
        Assert "${label}: initial_load.open_book 이 분석기로 엑셀을 엶" ($aj -and -not $aj.error -and $aj.book -eq 'Book') "결과: $($aj | ConvertTo-Json -Compress)"
        # 2026-12-16 결정: 분석기는 엑셀 스킬 안의 복사본을 쓴다(다른 플러그인 폴더의 버전 경로를 찾지 않음). 원본과의 일치 검사는 단위 7b 소관.
        $ec = if ($aj -and $aj.explain_cell) { [IO.Path]::GetFullPath([string]$aj.explain_cell) } else { '' }
        $root = [IO.Path]::GetFullPath($excelSkill).TrimEnd('\', '/') + [IO.Path]::DirectorySeparatorChar
        Assert "${label}: 분석기(explain_cell)를 엑셀 스킬 안의 복사본에서 불러옴(불러온 파일: $ec)" ($ec -and $ec.StartsWith($root, [StringComparison]::OrdinalIgnoreCase))
        $tp = Invoke-Py @((Join-Path $Helpers 'probe_misc.py'), 'offline', (Join-Path $scripts 'table_plan.py'), 'check', $xlsx, '--results', $resultsJson, '--facts', $factsJson) $Vars
        Assert "${label}: table_plan.py check 가 분석기를 불러 끝남(종료 코드 0)" ($tp.Exit -eq 0) (($tp.Out.Trim() -split "`n" | Select-Object -Last 3) -join ' / ')
    }
    Test-Analyzer '저장소 배치(plugins/kw-build, plugins/kw-office)' (New-Skill 'building-dashboard-from-excel') @{}
    # 설치된 PC 의 배치: 플러그인마다 <설정 폴더>/plugins/cache/kiwoom-ax/<플러그인>/<버전>/ 에 따로 있다.
    $cfgB = Join-Path $Work 'installed/.claude'
    $cache = Join-Path $cfgB 'plugins/cache/kiwoom-ax'
    $instBuild = Join-Path $cache 'kw-build/9.9.9'
    $instOffice = Join-Path $cache 'kw-office/9.9.9'
    if ((Test-Path $PluginDir) -and (Test-Path $OfficeDir)) {
        New-Item -ItemType Directory -Path (Split-Path $instBuild), (Split-Path $instOffice) -Force | Out-Null
        Copy-Item -LiteralPath $PluginDir -Destination $instBuild -Recurse
        Copy-Item -LiteralPath $OfficeDir -Destination $instOffice -Recurse
        $installed = [ordered]@{ version = 2; plugins = [ordered]@{
                'kw-build@kiwoom-ax'  = @([ordered]@{ scope = 'user'; installPath = $instBuild; version = '9.9.9' })
                'kw-office@kiwoom-ax' = @([ordered]@{ scope = 'user'; installPath = $instOffice; version = '9.9.9' }) } }
        [IO.File]::WriteAllText((Join-Path $cfgB 'plugins/installed_plugins.json'), ($installed | ConvertTo-Json -Depth 6), $Utf8)
        Test-Analyzer '설치된 PC 배치(cache/kiwoom-ax/<플러그인>/<버전>)' (Join-Path $instBuild 'skills/building-dashboard-from-excel') @{ CLAUDE_CONFIG_DIR = $cfgB }
    } else {
        Assert '설치된 PC 배치를 만들 kw-build·kw-office 폴더가 있음' $false "$PluginDir / $OfficeDir"
    }

    # ══ 8. 배포 스킬: 사내 인프라 통로(이동 전후 내용 일치) ══
    Write-Host '--- 배포 스킬 이동 전후 ---'
    $depOld = Old-Skill 'deploying-kiwoom-service'
    $depNew = New-Skill 'deploying-kiwoom-service'
    # 2026-12 문구 정리(docs/style-guide.md)가 설명 문장을 고쳤으므로 문서 전체가 아니라 사내 인프라 통로를 본다.
    # 명령·양식 블록이 같고, 주소·서버·설정 파일·자격증명 이름이 모두 그대로 남아 있어야 한다.
    $infraToken = 'https?://[^\s`)|]+|115\.71\.30\.60[^\s`)|]*|kiwoom-deploy\.yml|Jenkinsfile|env-[A-Za-z<>_-]+|/ax/[^\s`)|]*'
    foreach ($f in @('compose-and-env.md', 'github-repo.md', 'jenkins-logs.md', 'jenkinsfile.md', 'local-verify.md', 'secrets.md')) {
        $oldText = Read-Text (Join-Path $depOld $f); $newText = Read-Text (Join-Path $depNew $f)
        $a = Get-Fences $oldText; $b = Get-Fences $newText
        $newTokens = @([regex]::Matches($newText, $infraToken) | ForEach-Object Value | Sort-Object -Unique)
        $lostInfra = @([regex]::Matches($oldText, $infraToken) | ForEach-Object Value | Sort-Object -Unique | Where-Object { $newTokens -cnotcontains $_ })
        Assert "배포 스킬 $f 의 명령·양식 블록($($a.Count)개)과 주소·서버·설정 파일·자격증명 이름이 fb6cb1e 와 같음$(if ($lostInfra) { ': ' + ($lostInfra -join ', ') })" (
            $oldText -ne '' -and (($a -join "`n#`n") -eq ($b -join "`n#`n")) -and $lostInfra.Count -eq 0)
    }
    foreach ($f in @('SKILL.md', 'ax-requests.md')) {
        $a = Get-Fences (Read-Text (Join-Path $depOld $f)); $b = Get-Fences (Read-Text (Join-Path $depNew $f))
        Assert "배포 스킬 $f 의 명령·양식 블록($($a.Count)개)이 fb6cb1e 와 같음" ($a.Count -gt 0 -and (($a -join "`n#`n") -eq ($b -join "`n#`n")))
    }
    $extraDep = @(Get-ChildItem $depNew -Recurse -File -ErrorAction SilentlyContinue | Where-Object { -not (Test-Path (Join-Path $depOld $_.FullName.Substring($depNew.Length + 1))) })
    Assert "배포 스킬에 fb6cb1e 에 없던 파일이 없음$(if ($extraDep) { ': ' + ($extraDep.Name -join ', ') })" ((Test-Path $depNew) -and $extraDep.Count -eq 0)

    # ══ 9. 기존 검사에서 옮긴 동작 검사 ══
    Write-Host '--- 기존 검사(test_design·test_dashboard·test_devops)에서 옮긴 항목 ---'
    # designing-kiwoom-frontend (test_design.ps1)
    $dsDir = New-Skill 'designing-kiwoom-frontend'
    $dsText = Read-Text (Join-Path $dsDir 'SKILL.md')
    foreach ($t in @('templates/dashboard-mockup.html', 'templates/feature-mockup.html', 'templates/tokens.css', 'templates/components/index.ts')) {
        Assert "designing-kiwoom-frontend: $t 가 있고 SKILL.md 가 링크함" ((Test-Path (Join-Path $dsDir $t)) -and $dsText.Contains("]($t)"))
    }
    $dash = Read-Text (Join-Path $dsDir 'templates/dashboard-mockup.html')
    Assert 'designing-kiwoom-frontend: 대시보드 목업이 doctype 으로 시작(브레인스토밍 화면이 그대로 보여 줌)' ($dash -match '^\s*<!doctype html>')
    $outside = @([regex]::Matches($dash, '(?:src|href)="([^"]+)"') | ForEach-Object { $_.Groups[1].Value } | Where-Object { -not ($_ -match '^(data:|#)') })
    Assert 'designing-kiwoom-frontend: 대시보드 목업이 파일 밖에서 아무것도 불러오지 않음' ($dash -ne '' -and $outside.Count -eq 0)
    Assert 'designing-kiwoom-frontend: 대시보드 목업에 고칠 설정과 페이지 틀이 있고 셸을 코드로 그림' (($dash -match 'id="mockup-config"') -and ($dash -match '<template data-path="/"') -and ($dash -match 'createRoot'))
    $tokText = Get-Lf (Read-Text (Join-Path $dsDir 'templates/tokens.css'))
    $tokBody = ($tokText -split "\*/`n", 2)[1]
    $tokSha  = if ($tokBody) { [BitConverter]::ToString([Security.Cryptography.SHA256]::Create().ComputeHash([Text.Encoding]::UTF8.GetBytes($tokBody))).Replace('-', '').ToLower() } else { '' }
    $tplSha  = ([regex]::Match($dash, 'name="kw-tokens-sha256" content="([0-9a-f]{64})"')).Groups[1].Value
    Assert 'designing-kiwoom-frontend: tokens.css 와 대시보드 목업이 같은 토큰에서 나옴(sha256)' ($tplSha -and $tokSha -eq $tplSha)
    # 2026-12-17: tokens.css 는 dashboard-template 셸 원본의 복사본이라 고치지 않는다(주석 한 줄도). fb6cb1e 의 kw-design 원본과 같아야 한다.
    $tokRel = 'templates/tokens.css'
    $tokNew = Join-Path $dsDir $tokRel
    $tokOld = Join-Path (Old-Skill 'designing-kiwoom-frontend') $tokRel
    $tokBytesSame = (Test-Path -LiteralPath $tokNew) -and (Test-Path -LiteralPath $tokOld) -and
                    ([Convert]::ToBase64String([IO.File]::ReadAllBytes($tokNew)) -eq [Convert]::ToBase64String([IO.File]::ReadAllBytes($tokOld)))
    $blobNew = if (Test-Path -LiteralPath $tokNew) { (& git -C $Repo hash-object -- $tokNew) } else { '' }
    $blobOld = & git -C $Repo rev-parse "${Base}:$($Moves['designing-kiwoom-frontend'])/$tokRel"
    Assert "designing-kiwoom-frontend: tokens.css 가 fb6cb1e 의 kw-design 원본과 바이트 단위로 같음(저장 내용 $blobNew, 원본 $blobOld)" ($tokBytesSame -and $blobNew -and $blobNew -eq $blobOld)
    $oldDash = Read-Text (Join-Path (Old-Skill 'designing-kiwoom-frontend') 'templates/dashboard-mockup.html')
    $oldTplSha = ([regex]::Match($oldDash, 'name="kw-tokens-sha256" content="([0-9a-f]{64})"')).Groups[1].Value
    $oldTokBody = ((Get-Lf (Read-Text $tokOld)) -split "\*/`n", 2)[1]
    $oldTokSha = if ($oldTokBody) { [BitConverter]::ToString([Security.Cryptography.SHA256]::Create().ComputeHash([Text.Encoding]::UTF8.GetBytes($oldTokBody))).Replace('-', '').ToLower() } else { '' }
    Assert "designing-kiwoom-frontend: 대시보드 목업의 kw-tokens-sha256($tplSha)이 원본 tokens.css 의 해시($oldTokSha)·fb6cb1e 목업의 값($oldTplSha)과 같음" (
        $tplSha -and $tplSha -eq $oldTokSha -and $tplSha -eq $oldTplSha)
    $feature = Get-Lf (Read-Text (Join-Path $dsDir 'templates/feature-mockup.html'))
    $featureOutside = @([regex]::Matches($feature, '(?:src|href)="([^"]+)"') | ForEach-Object { $_.Groups[1].Value } | Where-Object { -not ($_ -match '^(data:|#)') })
    Assert 'designing-kiwoom-frontend: 기능 목업이 doctype 으로 시작하고 파일 밖에서 불러오지 않으며 글꼴 파일을 넣지 않음' (($feature -match '^\s*<!doctype html>') -and $featureOutside.Count -eq 0 -and -not ($feature -match 'data:font/') -and -not ($dash -match 'data:font/'))
    Assert 'designing-kiwoom-frontend: 기능 목업이 tokens.css 의 토큰을 그대로 가짐' ($tokBody -and $feature.Contains($tokBody.Trim()))
    $uiDir = Join-Path $dsDir 'templates/components'
    $uiNames = [string[]]@(Get-ChildItem $uiDir -File -ErrorAction SilentlyContinue | Where-Object { $_.Name -notlike '*.test.*' } | ForEach-Object { $_.Name })
    [Array]::Sort($uiNames, [StringComparer]::Ordinal)
    $uiText = ($uiNames | ForEach-Object { "--- $_`n" + (Get-Lf (Read-Text (Join-Path $uiDir $_))) }) -join ''
    $uiSha = [BitConverter]::ToString([Security.Cryptography.SHA256]::Create().ComputeHash([Text.Encoding]::UTF8.GetBytes($uiText))).Replace('-', '').ToLower()
    $tplUi = ([regex]::Match($dash, 'name="kw-ui-sha256" content="([0-9a-f]{64})"')).Groups[1].Value
    Assert 'designing-kiwoom-frontend: 공용 컴포넌트 복사본과 대시보드 목업이 같은 코드에서 나옴(sha256)' ($uiNames.Count -gt 0 -and $tplUi -and $uiSha -eq $tplUi)
    $uiCss = Get-Lf (Read-Text (Join-Path $uiDir 'ui.css'))
    Assert 'designing-kiwoom-frontend: 기능 목업이 컴포넌트 스타일을 가짐' ($uiCss -and $feature.Contains($uiCss.Trim()))

    # building-kiwoom-dashboard (test_dashboard.ps1)
    $bkdDir = New-Skill 'building-kiwoom-dashboard'
    foreach ($ref in @('migrating-existing-dashboard.md', 'adopting-feature-repo.md')) {
        Assert "building-kiwoom-dashboard: $ref 가 있고 SKILL.md 가 링크함" ((Test-Path (Join-Path $bkdDir $ref)) -and $bkdText.Contains("]($ref)"))
    }
    Assert 'building-kiwoom-dashboard: 템플릿 저장소 KiwoomAX/dashboard-template 를 가리킴' ($bkdText -match 'KiwoomAX/dashboard-template')
    $bkdAll = (@(Get-ChildItem $bkdDir -Filter *.md -File -ErrorAction SilentlyContinue | ForEach-Object { [IO.File]::ReadAllText($_.FullName) }) -join "`n")
    Assert 'building-kiwoom-dashboard: 넘겨주는 배포 스킬 deploying-kiwoom-service 가 이 플러그인에 있음' (($bkdAll -match 'deploying-kiwoom-service') -and (Test-Path (Join-Path (New-Skill 'deploying-kiwoom-service') 'SKILL.md')))
    Assert 'building-kiwoom-dashboard: 메뉴 항목에 본부 승인을 요구하지 않음' ($bkdText -ne '' -and -not ($bkdText -match '본부 승인'))
    foreach ($s in @('check_central.py', 'check_feature.py', 'import_feature.py', 'resume_state.py', 'cleanup_check.py')) {
        $py = Join-Path $bkdScripts $s
        $r = Invoke-Py @($py, '--check')
        Assert "building-kiwoom-dashboard: $s --check 통과" ((Test-Path $py) -and $r.Exit -eq 0) (($r.Out.Trim() -split "`n" | Select-Object -Last 2) -join ' / ')
    }
    # 저장 흐름 쪽(kw-build 의 scripts/shared_repo.py, 없으면 아직 남은 kw-github 의 같은 파일)과 대시보드 구조가 같아야 경계 검사가 거부하지 않는다.
    $shared = @((Join-Path $PluginDir 'scripts/shared_repo.py'), (Join-Path $Repo 'plugins/kw-github/scripts/shared_repo.py')) | Where-Object { Test-Path $_ } | Select-Object -First 1
    if ($shared) {
        $same = 'import sys; sys.path[:0] = sys.argv[1:3]; import intake_common as a, shared_repo as b; ' +
                'sys.exit(0 if list(a.STRUCTURE_FILES) == list(b.STRUCTURE_FILES) and (a.FE_FEATURES, a.BE_FEATURES) == (b.FRONT, b.BACK) else 1)'
        $r = Invoke-Py @('-c', $same, $bkdScripts, (Split-Path -Parent $shared))
        Assert "building-kiwoom-dashboard: 구조 파일·기능 폴더가 저장 흐름의 shared_repo.py 와 같음($($shared.Substring($Repo.Length + 1)))" ($r.Exit -eq 0) $r.Out.Trim()
    } else { Note 'building-kiwoom-dashboard: 비교할 shared_repo.py 가 없음' }

    # explaining-code-flow (test_dashboard.ps1)
    $flowDir = New-Skill 'explaining-code-flow'
    $flowText = Read-Text (Join-Path $flowDir 'SKILL.md')
    foreach ($ref in @('analysis-prompt.md', 'tips-prompt.md', 'areas-prompt.md')) {
        Assert "explaining-code-flow: $ref 가 있고 SKILL.md 가 링크함" ((Test-Path (Join-Path $flowDir $ref)) -and $flowText.Contains("]($ref)"))
    }
    foreach ($s in @('render.py', 'run_repo.py', 'capture.py', 'draw_boxes.py')) {
        $py = Join-Path $flowDir "scripts/$s"
        Assert "explaining-code-flow: SKILL.md 가 $s 를 `${CLAUDE_SKILL_DIR}/scripts/ 로 실행함" ($flowText.Contains('${CLAUDE_SKILL_DIR}/scripts/' + $s))
        $r = Invoke-Py @($py, '--check')
        Assert "explaining-code-flow: $s --check 통과" ((Test-Path $py) -and $r.Exit -eq 0) (($r.Out.Trim() -split "`n" | Select-Object -Last 2) -join ' / ')
    }
    Assert 'explaining-code-flow: 화면 틀 두 파일(movie_template.html·manual_template.html)이 있음' ((Test-Path (Join-Path $flowDir 'scripts/movie_template.html')) -and (Test-Path (Join-Path $flowDir 'scripts/manual_template.html')))
    Assert 'explaining-code-flow: SKILL.md 가 두 화면을 결과 폴더에 만듦' ($flowText.Contains('render.py" <레포>/docs/code-flow/flow.json --out-dir <레포>/docs/code-flow'))
    foreach ($row in @('설명 대조 검토', '장면 · 화면 대조', '순서 검토', '알아 둘 점 검토')) {
        Assert "explaining-code-flow: 절차에 「$row」 단계가 있음" ($flowText -match "\| $row \|")
    }
    Assert 'explaining-code-flow: 합치는 표가 단계별 화면(scenes.<id>.frames)을 가짐' ($flowText.Contains('scenes.<id>.frames'))
    $analysisText = Read-Text (Join-Path $flowDir 'analysis-prompt.md')
    Assert 'explaining-code-flow: 분석이 흐름 동작을 캡처 단계(step)와 잇고 결과 범위 전체를 끝 대상으로 고름' (($analysisText -match '`step`') -and ($analysisText -match '범위 전체'))
    $tipsText = Read-Text (Join-Path $flowDir 'tips-prompt.md')
    Assert 'explaining-code-flow: 알아 둘 점이 core·ref 로 나뉘고 장면마다 정한 개수가 없음' (($tipsText -match '`core`') -and ($tipsText -match '`ref`') -and -not ($tipsText -match '\d개 (안팎|이하)'))
    $flowPy = (Get-ChildItem (Join-Path $flowDir 'scripts') -Filter *.py -File -ErrorAction SilentlyContinue | ForEach-Object { [IO.File]::ReadAllText($_.FullName) }) -join "`n"
    Assert 'explaining-code-flow: 사용자에게 보이는 스크립트 문구에 Docker 가 없음' ($flowPy -ne '' -and -not ($flowPy -match '(RepoError|print)\(f?"[^"]*[Dd]ocker'))
    Assert 'explaining-code-flow: 화면 틀이 챗봇 기능을 개발 중으로 보임' ((Read-Text (Join-Path $flowDir 'scripts/movie_template.html')) -match '챗봇 기능 안내는 개발 중입니다')
    Assert 'explaining-code-flow: 설명에 사용자 설명서가 있음' (([regex]::Match($flowText, '(?m)^description:\s*(.+)$')).Groups[1].Value -match '사용자 설명서')

    # building-dashboard-from-excel (test_dashboard.ps1)
    $bxDir = New-Skill 'building-dashboard-from-excel'
    Assert 'building-dashboard-from-excel: scripts/requirements.txt 가 있음' (Test-Path (Join-Path $bxDir 'scripts/requirements.txt'))
    Assert 'building-dashboard-from-excel: 템플릿이 통계 행을 그리지 않고 통계 수식 모듈이 없음' ((Test-Path (Join-Path $bxDir 'templates/frontend/ExcelFeaturePage.tsx')) -and
        -not (Test-Path (Join-Path $bxDir 'templates/frontend/summary.ts')) -and -not ((Read-Text (Join-Path $bxDir 'templates/frontend/ExcelFeaturePage.tsx')) -match 'ummar') -and
        -not (Test-Path (Join-Path $bxDir 'templates/backend/summary_expr.py')))
    foreach ($k in @('출처 설명', '표 정의', '등록 요청', 'query_requests.md', '응용화면', '구조 변경', '로그인 토큰', 'table_plan.json',
                     '작업할 엑셀의 실제 업데이트 프로세스를 설명해 주시면 분석에 도움이 됩니다', '--facts', 'table_plan.py check', '이렇게 저장할까요',
                     'HANDOFF-', '등록 뒤에 이어서 하기를 권장합니다', '새 구조를 임시로 만들어 계산 결과를 엑셀에 저장했습니다', '샌드박스(AX DB)에 저장할까요?')) {
        Assert "building-dashboard-from-excel: SKILL.md 에 「$k」 가 있음" ($bxText.Contains($k))
    }
    foreach ($k in @('영문 이름을 정해 주세요', 'PC 저장', '화면 코드는 고치지 않는다')) {
        Assert "building-dashboard-from-excel: SKILL.md 에 「$k」 가 없음" ($bxText -ne '' -and -not $bxText.Contains($k))
    }
    Assert 'building-dashboard-from-excel: 템플릿 README 가 복사한 코드 고치기를 금지하지 않고 모듈 이름 제약을 알림' ($readme -ne '' -and -not $readme.Contains('복사한 코드를 고치지 않는다') -and $readme.Contains('모듈 이름이 같아서'))
    $bxCalc = Read-Text (Join-Path $bxDir 'calc-guide.md')
    Assert 'building-dashboard-from-excel: 계산 안내가 통계 표를 돌려줌(summaries 아님)' ($bxCalc.Contains('통계 표') -and -not $bxCalc.Contains('summaries'))
    Assert 'building-dashboard-from-excel: 스크립트를 uv run 으로 실행함' ($bxText -match 'uv run')

    # deploying-kiwoom-service (test_devops.ps1)
    $depText = Read-Text (Join-Path $depNew 'SKILL.md')
    $depRefs = @('compose-and-env.md', 'jenkins-logs.md', 'ax-requests.md', 'jenkinsfile.md', 'local-verify.md', 'secrets.md', 'github-repo.md')
    foreach ($ref in $depRefs) { Assert "deploying-kiwoom-service: $ref 가 있고 SKILL.md 가 링크함" ((Test-Path (Join-Path $depNew $ref)) -and $depText.Contains("]($ref)")) }
    $depRefText = ($depRefs | ForEach-Object { Read-Text (Join-Path $depNew $_) }) -join "`n"
    $depAll = $depText + "`n" + $depRefText
    Assert 'deploying-kiwoom-service: 포트 고르기 스크립트와 그 기록이 없음' ($depText -ne '' -and -not (Test-Path (Join-Path $depNew 'scripts/pick_port.py')) -and -not ($depAll -match 'pick_port|kw_deploy|:8700'))
    Assert 'deploying-kiwoom-service: compose 양식이 호스트 포트를 열지 않음' ($depText -ne '' -and -not ($depAll -match '(?m)^\s+ports:\s*$'))
    Assert 'deploying-kiwoom-service: 컨테이너 포트를 화면 80·백엔드 8000 으로 둠' ($depText -match '화면\(nginx\) `80`' -and $depText -match '백엔드 `8000`')
    Assert 'deploying-kiwoom-service: 조직 자격증명 이름이 env-ax·env-am' (($depText -match 'env-ax') -and ((Read-Text (Join-Path $depNew 'compose-and-env.md')) -match 'env-ax'))
    Assert 'deploying-kiwoom-service: 임시 서버 주소·관리자 전용 문의 주소를 안내하지 않음' ($depText -ne '' -and -not ($depAll -match '192\.7\.9\.45') -and -not ($depAll.Contains('/ax/inquiry')))
    foreach ($kind in @('배포', '스케줄 등록', '게이트웨이 등록')) {
        Assert "deploying-kiwoom-service: $kind 요청은 「제공 인프라」 유형(스킬이 정한 요청 방법)" ($depText -match "(?m)^\| $kind \|.*「제공 인프라」 유형")
    }
    Assert 'deploying-kiwoom-service: 환경 변수 등록은 「환경변수(env) 등록」 유형' ($depText.Contains('「환경변수(env) 등록」'))
    Assert 'deploying-kiwoom-service: AX 팀 요청을 메일로 보내지 않고 메일 스크립트가 없음' ($depText -ne '' -and -not ($depAll -match '메일|request-ax|outlook-email|SMTP') -and -not (Test-Path (Join-Path $depNew 'scripts/request-ax.ps1')))
    Assert 'deploying-kiwoom-service: 1단계가 origin 을 먼저 읽고 새 저장소는 github-repo.md 에서만 비공개로 만듦' (($depText -match '(?m)^git remote get-url origin') -and -not ($depText -match 'gh repo create') -and ($depRefText -match 'gh repo create \S+ --private'))
    Assert 'deploying-kiwoom-service: 강제 push 하지 않음' ($depText -ne '' -and -not ($depAll -match '(?m)^\s*git push\b.*(--force|-f\b)'))

    # 옮긴 스킬 공통(test_design·test_dashboard·test_devops 의 문서 항목)
    $mdAll = ($mdFiles | ForEach-Object { [IO.File]::ReadAllText($_.FullName) }) -join "`n"
    Assert '스킬 문서가 개인 스킬 폴더(~/.claude)를 가리키지 않음' ($mdAll -ne '' -and -not ($mdAll -match '~/\.claude'))
    Assert '스킬 문서가 python3 을 실행하지 않음' ($mdAll -ne '' -and -not ($mdAll -match '\bpython3\b'))

    # ══ 10. 문구 정리 규칙 ══
    Write-Host '--- 문구 정리 규칙 ---'
    function Rel($f) { return $f.FullName.Substring($SkillsDir.Length + 1) }
    $skillNames = @(Get-ChildItem (Join-Path $Repo 'plugins') -Directory | ForEach-Object { Get-ChildItem (Join-Path $_.FullName 'skills') -Directory -ErrorAction SilentlyContinue } | ForEach-Object { $_.Name } | Sort-Object -Unique)
    $nameAlt = ($skillNames | ForEach-Object { [regex]::Escape($_) }) -join '|'
    $qualRe = "\bkw-[a-z0-9-]+:[a-z][a-z0-9-]+|(?<![\w-])kw-[a-z0-9-]+[\s의``'""(:]{1,6}($nameAlt)(?![\w-])"
    $qualified = @($docFiles | Where-Object { [IO.File]::ReadAllText($_.FullName) -match $qualRe })
    Assert "플러그인 이름을 붙인 스킬 참조가 없음$(if ($qualified) { ': ' + (($qualified | ForEach-Object { Rel $_ }) -join ', ') })" ($docFiles.Count -gt 0 -and $qualified.Count -eq 0)
    $oldName = @($allFiles | Where-Object { $_.Extension -in '.md', '.py' -and [IO.File]::ReadAllText($_.FullName) -match '(?<![\w-])kw-(design|dashboard|devops|github|doc-formats)(?![\w-])' })
    Assert "문서·스크립트(.md·.py)에 다음 릴리즈에 삭제할 이전 플러그인 이름이 없음$(if ($oldName) { ': ' + (($oldName | ForEach-Object { Rel $_ }) -join ', ') })" ($docFiles.Count -gt 0 -and $oldName.Count -eq 0)

    # 사내 지침 규칙의 대표 문구를 다시 적지 않는다(접근 키 발급 화면 /ax/access-key 는 키 없음 안내에 필요해 허용).
    $phrases = [ordered]@{
        '금융투자협회 주소 kofia.or.kr'        = 'kofia\.or\.kr'
        'AX 문의 화면 주소 115.71.30.60/ax'   = '115\.71\.30\.60/ax(?!/access-key)'
        'git 명의 확인 git config user.*'     = 'git config user\.(name|email)'
        '문의 초안'                           = '문의 초안'
        '전역 메모리'                         = 'global-memory|전역 메모리'
    }
    foreach ($p in $phrases.Keys) {
        $hit = @($allFiles | Where-Object { $_.Extension -in '.md', '.py', '.json', '.txt', '.html' -and [IO.File]::ReadAllText($_.FullName) -match $phrases[$p] })
        Assert "사내 지침 문구 「$p」 를 다시 적지 않음$(if ($hit) { ': ' + (($hit | ForEach-Object { Rel $_ }) -join ', ') })" ($docFiles.Count -gt 0 -and $hit.Count -eq 0)
    }
    $kinds = @('데이터 조회 요청', '환경변수(env) 등록', '기능 검토 문의', '제공 인프라', 'Claude 계정', '튜토리얼 신청', '기타 문의')
    $kindList = @($mdFiles | Where-Object { $t = [IO.File]::ReadAllText($_.FullName); @($kinds | Where-Object { $t.Contains($_) }).Count -ge 3 })
    Assert "AX 문의 유형 목록(7개 중 3개 이상)을 다시 적은 문서가 없음$(if ($kindList) { ': ' + (($kindList | ForEach-Object { Rel $_ }) -join ', ') })" ($mdFiles.Count -gt 0 -and $kindList.Count -eq 0)
    # 「디자인 스킬 먼저 읽기」와 「작업 폴더 등록」은 사내 지침 문단을 가리키는 줄에만 나온다.
    $pointRules = [ordered]@{
        '디자인 스킬을 그리기 전에 읽기' = '(그리기|그리|만들기|쓰기) 전에[^\n.]{0,40}(스킬|designing-kiwoom-frontend)[^\n.]{0,20}읽'
        '작업 폴더 등록(starting-feature-repo)' = 'starting-feature-repo|작업 폴더를 (새로 )?(등록|준비)'
    }
    foreach ($p in $pointRules.Keys) {
        $bad = @(foreach ($f in $mdFiles) {
                $n = 0
                foreach ($line in ([IO.File]::ReadAllText($f.FullName) -split "`n")) { $n++; if ($line -match $pointRules[$p] -and $line -notmatch '사내 지침') { "$(Rel $f):$n" } }
            })
        Assert "「$p」 를 다시 적지 않고 사내 지침 문단을 가리킴$(if ($bad) { ': ' + ($bad -join ', ') })" ($mdFiles.Count -gt 0 -and $bad.Count -eq 0)
    }
    $axSection = Get-Section $depText 'AX 팀에 요청하기'
    Assert '배포 스킬 「AX 팀에 요청하기」 절이 사내 지침의 AX 문의 문단을 가리킴' ($axSection -ne '' -and $axSection.Contains('사내 지침'))
    Assert '배포 스킬 ax-requests.md 가 사내 지침의 AX 문의 문단을 가리킴' ((Read-Text (Join-Path $depNew 'ax-requests.md')).Contains('사내 지침'))

    # explaining-code-flow 의 설명 대상(설계 12절 8번)
    $flowMd = (Get-ChildItem $flowDir -Filter *.md -File -ErrorAction SilentlyContinue | ForEach-Object { [IO.File]::ReadAllText($_.FullName) }) -join "`n"
    Assert 'explaining-code-flow: SKILL.md 가 설명 대상을 「코드를 읽지 않는 직원」으로 적음' ($flowText.Contains('코드를 읽지 않는 직원'))
    Assert 'explaining-code-flow: 문서에 「개발자용」·「바이브 코더」·vibe coder 가 없음' ($flowMd -ne '' -and -not ($flowMd -match '개발자용|바이브 코더|vibe coder'))

    # 사내망 단계의 외부망 안내(설계 5.4)
    # 2026-12-17: 5단계(매니페스트 조회)·6단계(샌드박스 스키마 조회)·8단계(응답 받기)도 사내 서버에 접속한다.
    foreach ($c in @(@{ n = '엑셀 스킬 5단계(등록 쿼리 찾기)'; t = (Get-Section $bxText '5\.') },
                     @{ n = '엑셀 스킬 6단계(샌드박스 스키마 조회)'; t = (Get-Section $bxText '6\.') },
                     @{ n = '엑셀 스킬 8단계(쿼리 응답 받기)'; t = (Get-Section $bxText '8\.') },
                     @{ n = '엑셀 스킬 9단계(WINUS 재조회)'; t = (Get-Section $bxText '9\.') },
                     @{ n = '엑셀 스킬 11단계(샌드박스 저장)'; t = (Get-Section $bxText '11\.') },
                     @{ n = '배포 스킬 5단계(배포 확인)'; t = (Get-Section $depText '5\.') })) {
        Assert "$($c.n) 가 외부망 PC 에서는 사내망 PC 로 확인하라고 안내함" ($c.t -ne '' -and $c.t.Contains('외부망') -and $c.t.Contains('사내망'))
    }
    $offnet = @(([regex]::Matches($bxText, '[^.\n]*(외부망[^.\n]*에서도[^.\n]*(만들|실행|할) 수 있|1\s*~\s*8\s*단계[^.\n]*외부망)[^.\n]*')) | ForEach-Object { $_.Value.Trim() })
    Assert "엑셀 스킬 SKILL.md 에 「1~8단계의 파일은 외부망 PC 에서도 만들 수 있다」 같은 문장이 없음$(if ($offnet) { ': ' + ($offnet -join ' / ') })" ($bxText -ne '' -and $offnet.Count -eq 0)

    # ══ 11. 이전 플러그인·사내 자원·작업 공간 ══
    Write-Host '--- 이전 플러그인 폴더·사내 자원·작업 공간 ---'
    & git -C $Repo diff --quiet $Base -- @OldPlugins
    $sameTracked = ($LASTEXITCODE -eq 0)
    $extra = & git -C $Repo status --porcelain --untracked-files=all -- @OldPlugins
    Assert "이전 플러그인 폴더($($OldPlugins -join ', '))가 fb6cb1e 와 같음" ($sameTracked -and -not $extra) ($extra -join ' ')
    if ($UnitBase) {
        $changed = @(& git -C $Repo diff --name-only $UnitBase -- .) + @(& git -C $Repo status --porcelain --untracked-files=all | ForEach-Object { $_.Substring(3) })
        $allowed = '^(plugins/kw-build/skills/(' + (($Moves.Keys | ForEach-Object { [regex]::Escape($_) }) -join '|') + ')/|tests/test_build\.ps1$|tests/build/screens/)'
        $outside = @($changed | Where-Object { $_ -and $_ -notmatch $allowed } | Sort-Object -Unique)
        Assert "$UnitBase 뒤 바뀐 파일이 이 단위의 스킬 5개 폴더와 검사 파일 안에만 있음$(if ($outside) { ': ' + ($outside -join ', ') })" ($outside.Count -eq 0)
    } else { Note '이 단위가 바꾼 파일의 범위(-UnitBase 를 주면 확인)' }
}
finally {
    [Console]::OutputEncoding = $savedOutEnc
    $netLines = @(if (Test-Path $NetLog) { Get-Content -LiteralPath $NetLog -Encoding utf8 | Where-Object { $_.Trim() } })
    $residue = @(if (Test-Path $ChildTemp) { Get-ChildItem -LiteralPath $ChildTemp -Force })
    # 검사 폴더 삭제: git 저장소 임시 파일처럼 읽기 전용인 파일도 지운다.
    if (Test-Path $Work) {
        Get-ChildItem -LiteralPath $Work -Recurse -Force -File -ErrorAction SilentlyContinue | ForEach-Object { if ($_.IsReadOnly) { $_.IsReadOnly = $false } }
        Remove-Item -LiteralPath $Work -Recurse -Force -ErrorAction SilentlyContinue
    }
}

Assert "사내 서버·외부 주소·공용 폴더 접근 시도 0건(파이썬 실행 $script:PyRuns 회의 차단 기록)$(if ($netLines) { ': ' + ($netLines | Select-Object -First 5) -join ' | ' })" ($script:PyRuns -gt 0 -and $netLines.Count -eq 0)
Assert "검사가 실행한 프로그램이 임시 폴더에 남긴 것이 없음$(if ($residue) { ': ' + ($residue.Name -join ', ') })" ($residue.Count -eq 0)
Assert '검사 임시 폴더를 모두 지움' (-not (Test-Path $Work))
$changedHome = @($RealHomeFiles | Where-Object { (Get-Item -LiteralPath $_).LastWriteTimeUtc -ne $RealHomeBefore[$_] })
# 검사의 파이썬 실행은 사용자 폴더·설정 폴더를 검사용 임시 폴더로 바꿔 실행한다. 실제 설정 파일은 실행 중인 다른 클로드 코드 세션도 쓰므로,
# 수정 시각이 바뀌었으면 실패로 보지 않고 확인하지 못함으로 알린다.
if ($changedHome) { Note "실제 사용자 설정 파일의 수정 시각이 검사 중 바뀜(다른 세션이 썼을 수 있음): $($changedHome -join ', ')" }
else { Assert '실제 사용자 설정 파일(settings.json·installed_plugins.json)의 수정 시각이 그대로' $true }
if ($LeaderRepo -and (Test-Path (Join-Path $LeaderRepo '.git'))) {
    $ls = & git -C $LeaderRepo status --porcelain
    Assert "리더 작업 공간($LeaderRepo)의 git status 가 비어 있음$(if ($ls) { ': ' + ($ls -join ' | ') })" (-not $ls)
} else { Note "리더 작업 공간 git status($LeaderRepo 없음)" }

# 저장 흐름 보조 검사(기록 보호 훅과 함께 실행, 옮긴 test_github 동작 검사, 시간 판정)
Write-Host ''
Write-Host '--- 저장 흐름 보조 검사: tests/build/save/run.ps1 ---'
$saveArgs = @('-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'Bypass', '-File', (Join-Path $PSScriptRoot 'build/save/run.ps1'),
              '-ReportPath', (Join-Path ([IO.Path]::GetFullPath($ReportDir)) 'timing.md'))
if ($Quick) { $saveArgs += '-SkipTiming' }
# 보조 검사는 UTF-8 로 출력한다. 읽는 동안만 콘솔 인코딩을 UTF-8 로 맞춘다.
[Console]::OutputEncoding = [Text.UTF8Encoding]::new($false)
try { $saveOut = @(& (Get-Process -Id $PID).Path @saveArgs 2>&1 | ForEach-Object { "$_" }); $saveCode = $LASTEXITCODE }
finally { [Console]::OutputEncoding = $savedOutEnc }
$saveOut | ForEach-Object { Write-Host "  $_" }
$saveSum = [regex]::Match(($saveOut -join "`n"), '결과: 통과 (\d+), 실패 (\d+)')
Assert "저장 흐름 보조 검사 tests/build/save/run.ps1 통과($(if ($saveSum.Success) { $saveSum.Value } else { '끝까지 실행되지 않음' }))" ($saveCode -eq 0 -and $saveSum.Success)

Write-Host ''
Write-Host ("PASS={0} FAIL={1}" -f $script:Pass, $script:Fail)
if ($script:Fail -ne 0) { exit 1 }
