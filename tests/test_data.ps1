#Requires -Version 7.0
# kw-data 플러그인 검사.
#   pwsh -NoProfile -ExecutionPolicy Bypass -File .\tests\test_data.ps1 [-RegistrySelfcheck]
#
# kw-data 는 kw-devops 의 searching-winus·searching-document·managing-sandbox 를 옮기고, DBGateway 주소·접근 키·
# 인증서 확인 설정을 lib/gateway.py 와 reference/gateway.md 로 모은다. 사내 서버와 닿는 통로는 바꾸지 않는다.
# 그래서 같은 호출을 fb6cb1e 코드와 새 코드로 각각 실행해, 보내려던 요청(주소·메서드·헤더·본문·인증서 설정)이 같은지 비교한다.
#
# 사내 서버에는 요청을 보내지 않는다. 파이썬은 tests/data/fake_net.py 가 urllib·httpx 를 가짜로 바꾸고 소켓 연결·
# 브라우저 열기·레지스트리 읽기를 막는다. 리포트 검색(pwsh)은 Invoke-RestMethod·Invoke-WebRequest 를 같은 이름의 함수로
# 가리고, 혹시 실제 명령이 실행되어도 나가지 못하게 프록시를 127.0.0.1:9 로 둔다.
#
# -RegistrySelfcheck 를 주면 fetch_manifest.py --selfcheck 도 실행한다. 그 자체 점검은 HKCU\Environment 에 값을 잠깐 만들었다
# 삭제하므로(레지스트리 쓰기) 기본 실행에서는 실행하지 않고 확인하지 못함으로 출력한다. sandbox.py --selfcheck 는 레지스트리를
# 쓰지 않아 늘 실행한다.
param([switch]$RegistrySelfcheck)

$ErrorActionPreference = 'Stop'
$Repo     = Split-Path -Parent $PSScriptRoot
$New      = Join-Path $Repo 'plugins/kw-data'
$NewLib   = Join-Path $New 'lib'
$DataDir  = Join-Path $PSScriptRoot 'data'
$Fake     = Join-Path $DataDir 'fake_net.py'
$Probe    = Join-Path $DataDir 'probe_ca.pem'
$Base     = 'fb6cb1e'
$Skills   = @('searching-winus', 'searching-document', 'managing-sandbox')

$script:Pass = 0
$script:Fail = 0
function Assert($label, $cond) {
    if ($cond) { $script:Pass++; Write-Host "PASS  $label" -ForegroundColor Green }
    else       { $script:Fail++; Write-Host "FAIL  $label" -ForegroundColor Red }
}

$savedOutEnc = [Console]::OutputEncoding
[Console]::OutputEncoding = [Text.UTF8Encoding]::new($false)
$Work = Join-Path ([IO.Path]::GetTempPath()) ("kw-data-test-" + [guid]::NewGuid().ToString('N').Substring(0, 8))
New-Item -ItemType Directory -Path $Work | Out-Null
$Utf8 = [Text.UTF8Encoding]::new($false)

# 값을 키 순서와 관계없이 비교하려고 정렬된 JSON 문자열로 바꾼다.
function ConvertTo-Canon($x) {
    if ($null -eq $x) { return $null }
    if ($x -is [System.Collections.IDictionary]) {
        $o = [ordered]@{}
        foreach ($k in (@($x.Keys) | Sort-Object -CaseSensitive)) { $o[[string]$k] = ConvertTo-Canon $x[$k] }
        return $o
    }
    if ($x -is [System.Collections.IList]) { return , @($x | ForEach-Object { ConvertTo-Canon $_ }) }
    return $x
}
function Get-Canon($x) { return (ConvertTo-Canon $x) | ConvertTo-Json -Depth 30 -Compress }

# 환경 변수를 잠시 바꿔 실행하고 되돌린다. 값이 $null 이면 지운다.
function Invoke-WithEnv([hashtable]$Vars, [scriptblock]$Body) {
    $saved = @{}
    function Set-EnvValue($k, $v) {
        # [Environment]::SetEnvironmentVariable 에 $null 을 주면 빈 문자열로 바뀌어 남으므로 지울 때는 Remove-Item 을 쓴다.
        if ($null -eq $v) { Remove-Item "Env:$k" -ErrorAction SilentlyContinue } else { Set-Item "Env:$k" $v }
    }
    foreach ($k in $Vars.Keys) {
        $saved[$k] = [Environment]::GetEnvironmentVariable($k, 'Process')
        Set-EnvValue $k $Vars[$k]
    }
    try { & $Body }
    finally { foreach ($k in $saved.Keys) { Set-EnvValue $k $saved[$k] } }
}

# fake_net.py 로 파이썬 코드를 실행한다. 설정 폴더(CLAUDE_CONFIG_DIR)는 실행마다 임시 폴더로 두고, $Config 를 주면 그 폴더를 쓴다.
$script:RunNo = 0
function Invoke-Fake([string]$Name, [hashtable]$Vars, $Rules, [string[]]$FakeArgs, [string]$Config) {
    $script:RunNo++
    $dir = Join-Path $Work ("run{0:d3}-{1}" -f $script:RunNo, $Name)
    New-Item -ItemType Directory -Path $dir | Out-Null
    if (-not $Config) { $Config = Join-Path $dir 'config'; New-Item -ItemType Directory -Path $Config | Out-Null }
    $rulesPath = Join-Path $dir 'rules.json'
    [IO.File]::WriteAllText($rulesPath, (ConvertTo-Json -InputObject @($Rules) -Depth 30), $Utf8)
    $log = Join-Path $dir 'log.json'
    $envs = @{
        CLAUDE_CONFIG_DIR = $Config; USERPROFILE = $Config; HOME = $Config
        PYTHONDONTWRITEBYTECODE = '1'; PYTHONIOENCODING = 'utf-8'
        HTTP_PROXY = $null; HTTPS_PROXY = $null; ALL_PROXY = $null
        QUERY_GATEWAY_URL = $null; KIWOOM_ACCESS_KEY = $null
    }
    foreach ($k in $Vars.Keys) { $envs[$k] = $Vars[$k] }
    $out = Invoke-WithEnv $envs { & python $Fake --log $log --rules $rulesPath --probe $Probe @FakeArgs 2>&1 | Out-String }
    $code = $LASTEXITCODE
    $parsed = if (Test-Path $log) { Get-Content $log -Raw -Encoding utf8 | ConvertFrom-Json -AsHashtable } else { $null }
    return [pscustomobject]@{ Exit = $code; Out = $out; Log = $parsed; Config = $Config }
}

# 비교할 요청 목록. 어느 라이브러리로 보냈는지(lib)는 비교하지 않는다.
function Get-Requests($run, [switch]$NoTls) {
    if ($null -eq $run.Log) { return '<기록 없음>' }
    $list = @($run.Log.requests | ForEach-Object { $r = [ordered]@{}; foreach ($k in $_.Keys) { if ($k -ne 'lib' -and -not ($NoTls -and $k -eq 'tls')) { $r[$k] = $_[$k] } }; $r })
    # 대상 파일·코드 블록이 없어 실행하지 못한 상태(setup_error)는 요청이 없어도 같다고 보지 않는다.
    return Get-Canon @{ requests = $list; exit = $run.Exit; blocked = @($run.Log.blocked); setup_error = [bool]$run.Log.setup_error }
}
# 브라우저 열기는 fake_net.py 가 가로채 기록만 하므로(열리지 않음) 실제 연결 시도만 본다.
function Test-NoNetwork($run) { return ($null -ne $run.Log -and @($run.Log.blocked).Count -eq 0) }

try {
    # ── 기준 코드(fb6cb1e) 꺼내기 ──
    $Old = Join-Path $Work 'old'
    New-Item -ItemType Directory -Path $Old | Out-Null
    $zip = Join-Path $Work 'old.zip'
    & git -C $Repo archive --format=zip -o $zip $Base -- plugins/kw-devops
    Expand-Archive -Path $zip -DestinationPath $Old
    $OldSkills = Join-Path $Old 'plugins/kw-devops/skills'
    $oldWinusMd = [IO.File]::ReadAllText((Join-Path $OldSkills 'searching-winus/SKILL.md'))
    $km = [regex]::Match($oldWinusMd, 'KEY_PAGE = "([^"]+)"')
    $mm = [regex]::Match($oldWinusMd, 'raise SystemExit\(f"(접근 키 없음[^"]*)"\)')
    $MissingKeyMessage = $mm.Groups[1].Value.Replace('{KEY_PAGE}', $km.Groups[1].Value)
    if (-not $km.Success -or -not $mm.Success) { throw "fb6cb1e searching-winus SKILL.md 에서 접근 키 안내 문구를 찾지 못함" }

    $Paths = @{
        old = @{
            Fetch   = Join-Path $OldSkills 'searching-winus/scripts/fetch_manifest.py'
            Sandbox = Join-Path $OldSkills 'managing-sandbox/scripts/sandbox.py'
            WinusMd = Join-Path $OldSkills 'searching-winus/SKILL.md'
            DocMd   = Join-Path $OldSkills 'searching-document/SKILL.md'
            Lib     = @()
        }
        new = @{
            Fetch   = Join-Path $New 'skills/searching-winus/scripts/fetch_manifest.py'
            Sandbox = Join-Path $New 'skills/managing-sandbox/scripts/sandbox.py'
            WinusMd = Join-Path $New 'skills/searching-winus/SKILL.md'
            DocMd   = Join-Path $New 'skills/searching-document/SKILL.md'
            Lib     = @($NewLib)
        }
    }

    # ── 가짜 응답 ──
    $row = [ordered]@{
        query_id = 1; query_name = '기준일'; description = '기준일을 정한다. 값 − 범위'; sql = 'SELECT 1 FROM T'; tables = @('S.T')
        screens = @(); type = 'FSP'; sql_analysis = '정상'; problems = @(); periods = @()
        arguments = @([ordered]@{ name = 'dt'; kind = '스칼라'; format = 'yyyymmdd' })
    }
    $R = @{
        Manifest200 = @{ url = '/winus/manifest$'; responses = @(@{ status = 200; headers = @{ ETag = '"e1"' }; json = @{ queries = @($row) } }) }
        Manifest304 = @{ url = '/winus/manifest$'; responses = @(@{ status = 304; headers = @{ ETag = '"e1"' }; text = '' }) }
        Manifest401 = @{ url = '/winus/manifest$'; responses = @(@{ status = 401; json = @{ kind = '신원 거절'; code = 'bad_key'; detail = '키 거절' } }) }
        Redirect    = @{ url = '/winus/(manifest|query/7)$'; responses = @(@{ status = 302; headers = @{ Location = 'https://elsewhere.test.invalid/x' }; text = '' }) }
        Elsewhere   = @{ url = 'elsewhere\.test\.invalid'; responses = @(@{ status = 200; json = @{ queries = @($row) } }) }
        Query       = @{ url = '/winus/query/7$'; responses = @(@{ status = 200; json = @{ query_id = 7; query_name = '기준일'; columns = @('기준일'); rows = @(@{ '기준일' = '20260914' }); truncated = $false; cached = $true; produced_at = '2026-12-16T09:00:00+09:00'; source = @{} } }) }
        Query400    = @{ url = '/winus/query/7$'; responses = @(
                @{ status = 200; json = @{ query_id = 7; columns = @(); rows = @(); truncated = $false; cached = $false; produced_at = 'x'; source = @{} } },
                @{ status = 400; json = @{ kind = '범위 초과 거절'; code = 'too_many_rows'; detail = '행이 많음' } }) }
        Schemas     = @{ url = '/sandbox/schemas$'; responses = @(@{ status = 200; json = @{ schemas = @(@{ schema = 'BS'; used_bytes = 10; cap_bytes = 100 }) } }) }
        SchemaBS    = @{ url = '/sandbox/schemas/BS$'; responses = @(@{ status = 200; json = @{ schema = 'BS'; tables = @(@{ table = 't'; estimated_rows = 1; size_bytes = 10; description = '설명' }) } }) }
        Describe    = @{ url = '/sandbox/table/describe$'; responses = @(@{ status = 200; json = @{ schema = 'BS'; table = 't'; description = '값 − 범위'; columns = @(@{ name = 'a'; type = 'text' }); primary_key = @('a'); indexes = @(); foreign_keys = @(); referenced_by = @() } }) }
        Select      = @{ url = '/sandbox/rows/select$'; responses = @(@{ status = 200; json = @{ columns = @('a'); rows = @(, @('1')); truncated = $false } }) }
        Sandbox401  = @{ url = '/sandbox/'; responses = @(@{ status = 401; json = @{ kind = '신원 거절'; code = 'bad_key'; detail = '키 거절' } }) }
    }
    $SandboxRules = @($R.Schemas, $R.SchemaBS, $R.Describe, $R.Select)
    $selectReq = Join-Path $Work 'select.json'
    [IO.File]::WriteAllText($selectReq, '{"schema": "BS", "table": "t", "limit": 10}', $Utf8)

    function New-Call($fn, $callArgs) {
        $p = Join-Path $Work ("call-" + [guid]::NewGuid().ToString('N').Substring(0, 6) + '.json')
        [IO.File]::WriteAllText($p, (ConvertTo-Json -InputObject ([ordered]@{ fn = $fn; args = $callArgs }) -Depth 20), $Utf8)
        return $p
    }
    $callFetch   = New-Call 'fetch' @(7, [ordered]@{ dt = '20260911'; codes = @('001', '002') })
    $callOver    = New-Call 'fetch_batches' @(7, @(1..51 | ForEach-Object { @{ args = @{ dt = "$_" } } }))
    $callBatches = New-Call 'fetch_batches' @(7, @(@{ args = @{ dt = '1' } }, @{ args = @{ dt = '2' } }, @{ args = @{ dt = '3' } }))

    $EnvCombos = [ordered]@{
        '주소·키 있음' = @{ QUERY_GATEWAY_URL = 'https://gw.test.invalid/dbgateway'; KIWOOM_ACCESS_KEY = 'kwam_test_key' }
        '키만 있음'   = @{ KIWOOM_ACCESS_KEY = 'kwam_test_key' }
        '주소만 있음' = @{ QUERY_GATEWAY_URL = 'https://gw.test.invalid/dbgateway' }
        '둘 다 없음'  = @{}
    }

    # 같은 호출을 기준 코드와 새 코드로 실행해 요청 기록을 비교한다.
    $script:AllRuns = [System.Collections.Generic.List[object]]::new()
    # -NoTls: 이전 쿼리 코드는 모든 주소에서 인증서 확인을 껐고(TLS = False), 새 코드는 AX1 주소에서만 끈다. 그 차이는 아래에서 따로 확인한다.
    function Compare-Passage([string]$Label, [scriptblock]$RunOne, [switch]$NoTls) {
        $o = & $RunOne 'old'
        $n = & $RunOne 'new'
        foreach ($x in @($o) + @($n)) { $script:AllRuns.Add($x) }
        $oc = (@($o) | ForEach-Object { Get-Requests $_ -NoTls:$NoTls }) -join "`n"
        $nc = (@($n) | ForEach-Object { Get-Requests $_ -NoTls:$NoTls }) -join "`n"
        Assert "통로 유지: $Label" ($oc -eq $nc)
        if ($oc -ne $nc) {
            Write-Host "      fb6cb1e: $oc" -ForegroundColor DarkGray
            Write-Host "      새 코드: $nc" -ForegroundColor DarkGray
        }
        return @{ old = $o; new = $n }
    }

    Write-Host '--- 통로 유지: fb6cb1e 와 새 코드의 요청 비교 ---'
    $Kept = @{}
    foreach ($combo in $EnvCombos.Keys) {
        $vars = $EnvCombos[$combo]
        # 매니페스트: 처음 실행은 전체를 받고, 두 번째 실행은 저장된 확인값(If-None-Match)으로 최신 여부만 묻는다.
        $Kept["manifest|$combo"] = Compare-Passage "매니페스트 조회 두 번($combo)" {
            param($side)
            $first = Invoke-Fake "manifest1-$side" $vars @($R.Manifest200) @('script', $Paths[$side].Fetch)
            $second = Invoke-Fake "manifest2-$side" $vars @($R.Manifest304) @('script', $Paths[$side].Fetch) $first.Config
            $first; $second
        }
        $Kept["schemas|$combo"] = Compare-Passage "샌드박스 schemas($combo)" {
            param($side) Invoke-Fake "schemas-$side" $vars $SandboxRules @('script', $Paths[$side].Sandbox, 'schemas')
        }
        $Kept["describe|$combo"] = Compare-Passage "샌드박스 describe($combo)" {
            param($side) Invoke-Fake "describe-$side" $vars $SandboxRules @('script', $Paths[$side].Sandbox, 'describe', '--schema', 'BS', '--table', 't')
        }
        $Kept["select|$combo"] = Compare-Passage "샌드박스 select($combo)" {
            param($side) Invoke-Fake "select-$side" $vars $SandboxRules @('script', $Paths[$side].Sandbox, 'select', '--request', $selectReq)
        }
        $Kept["query|$combo"] = Compare-Passage -NoTls "WINUS 쿼리 코드 fetch($combo)" {
            param($side) Invoke-Fake "query-$side" $vars @($R.Query) (@('code', $Paths[$side].WinusMd, $callFetch) + $Paths[$side].Lib)
        }
    }
    $keyOnly = $EnvCombos['키만 있음']
    $Kept['manifest401'] = Compare-Passage '매니페스트 401 거절' {
        param($side) Invoke-Fake "manifest401-$side" $keyOnly @($R.Manifest401) @('script', $Paths[$side].Fetch)
    }
    $Kept['redirect'] = Compare-Passage '매니페스트 다른 호스트 리다이렉트(따라가지 않음)' {
        param($side) Invoke-Fake "redirect-$side" $keyOnly @($R.Redirect, $R.Elsewhere) @('script', $Paths[$side].Fetch)
    }
    $Kept['sandbox401'] = Compare-Passage '샌드박스 401 거절' {
        param($side) Invoke-Fake "sandbox401-$side" $keyOnly @($R.Sandbox401) @('script', $Paths[$side].Sandbox, 'schemas')
    }
    $Kept['record'] = Compare-Passage '샌드박스 record add' {
        param($side) Invoke-Fake "record-$side" $keyOnly $SandboxRules @('script', $Paths[$side].Sandbox, 'record', 'add', '--schema', 'BS', '--table', 't', '--purpose', '검사용')
    }
    $Kept['queryRedirect'] = Compare-Passage -NoTls 'WINUS 쿼리 코드 리다이렉트(따라가지 않음)' {
        param($side) Invoke-Fake "qredirect-$side" $keyOnly @($R.Redirect, $R.Elsewhere) (@('code', $Paths[$side].WinusMd, $callFetch) + $Paths[$side].Lib)
    }
    $Kept['over'] = Compare-Passage -NoTls 'WINUS 쿼리 코드 51회 요청은 한 번도 보내지 않음' {
        param($side) Invoke-Fake "over-$side" $keyOnly @($R.Query) (@('code', $Paths[$side].WinusMd, $callOver) + $Paths[$side].Lib)
    }
    $Kept['batches'] = Compare-Passage -NoTls 'WINUS 쿼리 코드 묶음 중 400 거절' {
        param($side) Invoke-Fake "batches-$side" $keyOnly @($R.Query400) (@('code', $Paths[$side].WinusMd, $callBatches) + $Paths[$side].Lib)
    }

    # 비교가 의미 있으려면 기준 코드가 실제로 요청을 기록해야 한다(검사 장치 자체의 확인).
    $oldManifest = @($Kept['manifest|키만 있음'].old)
    Assert '검사 장치: 기준 코드의 매니페스트 요청이 기본 주소로 기록됨' ($oldManifest[0].Log -and @($oldManifest[0].Log.requests).Count -eq 1 -and $oldManifest[0].Log.requests[0].url -eq 'https://115.71.30.60/dbgateway/winus/manifest')
    Assert '검사 장치: 기준 코드의 두 번째 매니페스트 요청에 If-None-Match 가 있음' ($oldManifest[1].Log -and $oldManifest[1].Log.requests[0].headers['if-none-match'] -eq '"e1"')
    $oldQuery = @($Kept['query|주소·키 있음'].old)[0]
    Assert '검사 장치: 기준 코드의 쿼리 요청이 기록됨' ($oldQuery.Log -and $oldQuery.Log.requests[0].url -eq 'https://gw.test.invalid/dbgateway/winus/query/7')
    # 인증서 확인은 AX1 주소에서만 끈다(임시). 다른 https 주소는 확인한다.
    foreach ($k in 'manifest', 'schemas', 'query') {
        $ax1 = @($Kept["$k|키만 있음"].new)[0].Log.requests[0]; $etc = @($Kept["$k|주소·키 있음"].new)[0].Log.requests[0]
        Assert "$k 요청: AX1 주소는 인증서 확인을 끄고 다른 주소는 확인함" ($ax1.url.StartsWith('https://115.71.30.60/') -and $ax1.tls.verify_mode -eq 'CERT_NONE' -and
            $etc.url.StartsWith('https://gw.test.invalid/') -and $etc.tls.verify_mode -eq 'CERT_REQUIRED' -and $etc.tls.check_hostname -and $etc.tls.default_store)
    }

    Write-Host '--- 옮긴 동작 검사(새 경로) ---'
    $q = @($Kept['query|키만 있음'].new)[0]
    Assert 'WINUS 쿼리 코드 fetch 가 응답 전체(rows·cached·produced_at·truncated)를 돌려줌' ($q.Log -and $q.Log.result.keys -and (@('rows', 'cached', 'produced_at', 'truncated') | Where-Object { @($q.Log.result.keys) -notcontains $_ }).Count -eq 0)
    Assert 'WINUS 쿼리 코드는 POST 로 보냄' ($q.Log -and $q.Log.requests[0].method -eq 'POST')
    $ov = @($Kept['over'].new)[0]
    Assert 'WINUS 쿼리 코드는 51회 요청을 보내기 전에 거절함' ($ov.Log -and @($ov.Log.requests).Count -eq 0 -and $ov.Log.result.error -eq 'ValueError')
    $bt = @($Kept['batches'].new)[0]
    Assert 'WINUS 쿼리 코드는 400 거절을 보낸 횟수에 넣음(sent=2, received=1)' ($bt.Log -and $bt.Log.result.sent -eq 2 -and $bt.Log.result.received -eq 1)
    $nm = @($Kept['manifest|키만 있음'].new)
    Assert '매니페스트를 설정 폴더 아래 cache/searching-winus/manifest.db 에 저장함' ($nm.Count -ge 1 -and (Test-Path (Join-Path $nm[0].Config 'cache/searching-winus/manifest.db')))
    $rec = @($Kept['record'].new)[0]
    $recFile = Join-Path $rec.Config 'managing-sandbox/tables.json'
    Assert '내 테이블 목록을 설정 폴더 아래 managing-sandbox/tables.json 에 저장함(cache 밖)' ((Test-Path $recFile) -and ((Get-Content $recFile -Raw) -match '"t"'))
    # 윈도우에서 출력이 파이프로 나가면 CP949 로 쓰여 '−' 같은 문자에서 멈춘다. 스크립트가 UTF-8 로 고정하는지 실행으로 본다.
    $u1 = Invoke-Fake 'utf8-manifest' @{ KIWOOM_ACCESS_KEY = 'kwam_test_key'; PYTHONIOENCODING = 'cp949' } @($R.Manifest200) @('script', $Paths.new.Fetch, '--detail', '1')
    Assert 'fetch_manifest.py 는 CP949 출력 설정에서도 − 를 출력함' ($u1.Exit -eq 0 -and $u1.Out.Contains('−'))
    $u2 = Invoke-Fake 'utf8-sandbox' @{ KIWOOM_ACCESS_KEY = 'kwam_test_key'; PYTHONIOENCODING = 'cp949' } $SandboxRules @('script', $Paths.new.Sandbox, 'describe', '--schema', 'BS', '--table', 't')
    Assert 'sandbox.py 는 CP949 출력 설정에서도 − 를 출력함' ($u2.Exit -eq 0 -and $u2.Out.Contains('−'))
    $script:AllRuns.Add($u1); $script:AllRuns.Add($u2)
    $selfTargets = @(@{ n = 'sandbox.py'; p = $Paths.new.Sandbox })
    if ($RegistrySelfcheck) { $selfTargets = @(@{ n = 'fetch_manifest.py'; p = $Paths.new.Fetch }) + $selfTargets }
    else { Write-Host '확인하지 못함  fetch_manifest.py --selfcheck(레지스트리 HKCU\Environment 쓰기): -RegistrySelfcheck 를 주지 않아 실행하지 않음' -ForegroundColor Yellow }
    foreach ($s in $selfTargets) {
        $self = if (Test-Path $s.p) { Invoke-WithEnv @{ PYTHONDONTWRITEBYTECODE = '1'; PYTHONIOENCODING = 'utf-8' } { & python $s.p --selfcheck 2>&1 | Out-String } } else { '' }
        Assert "$($s.n) --selfcheck 통과" ((Test-Path $s.p) -and $LASTEXITCODE -eq 0 -and $self -match 'selfcheck ok')
    }

    Write-Host '--- 리포트 검색(searching-document) 호출 비교 ---'
    # SKILL.md 의 pwsh 예시 블록을 그대로 실행하되, 요청 명령은 같은 이름의 함수로 가려 기록만 한다.
    # 병렬 실행 블록(-Parallel 등)은 다른 실행 공간에서 실제 명령을 부르므로 실행하지 않는다.
    $docRunner = @'
param($BlockFile, $LogFile, $Dir, [switch]$Existing)
$ErrorActionPreference = 'Stop'
$calls = [System.Collections.Generic.List[object]]::new()
function Write-Call($cmd, $b) {
    $calls.Add([ordered]@{ cmd = $cmd; method = "$($b.Method)"; uri = "$($b.Uri)"; contentType = $b.ContentType; body = $b.Body
                           timeoutSec = $b.TimeoutSec; outFile = $(if ($b.OutFile) { Split-Path -Leaf $b.OutFile }) })
}
function Invoke-RestMethod { [CmdletBinding()] param($Method, $Uri, $ContentType, $Body, $TimeoutSec, $OutFile, $Headers, [switch]$SkipCertificateCheck)
    Write-Call 'Invoke-RestMethod' $PSBoundParameters
    [pscustomobject]@{ results = @(); count = 0; collection = 'fnguide_reports_hybrid' } }
function Invoke-WebRequest { [CmdletBinding()] param($Method, $Uri, $ContentType, $Body, $TimeoutSec, $OutFile, $Headers, [switch]$SkipCertificateCheck, [switch]$UseBasicParsing)
    Write-Call 'Invoke-WebRequest' $PSBoundParameters
    if ($OutFile) { if (-not ([IO.Path]::GetFullPath($OutFile)).StartsWith($Dir)) { throw "검사 폴더 밖 저장: $OutFile" }; [IO.File]::WriteAllBytes($OutFile, [byte[]](37, 80, 68, 70, 45)) } }
function New-Item { [CmdletBinding()] param($Path, $ItemType, [switch]$Force, $Value)
    if (-not ([IO.Path]::GetFullPath($Path)).StartsWith($Dir)) { throw "검사 폴더 밖 생성: $Path" }
    Microsoft.PowerShell.Management\New-Item @PSBoundParameters }
$res = [pscustomobject]@{ results = @([pscustomobject]@{ payload = [pscustomobject]@{ source_pdf = '보고서 1.pdf'; file_path = '2026/09/보고서 a#1.pdf'; '일자' = 20260922 } }) }
if ($Existing) { [IO.File]::WriteAllBytes((Join-Path $Dir '보고서 1.pdf'), [byte[]](1)) }
$text = [IO.File]::ReadAllText($BlockFile)
$text = [regex]::Replace($text, '(?m)^\$dir\s*=.*$', "`$dir = '$Dir'")
$err = $null
try { . ([scriptblock]::Create($text)) } catch { $err = "$_" }
[IO.File]::WriteAllText($LogFile, (ConvertTo-Json -InputObject ([ordered]@{ calls = @($calls); error = $err }) -Depth 10), [Text.UTF8Encoding]::new($false))
'@
    $runnerPath = Join-Path $Work 'doc_runner.ps1'
    [IO.File]::WriteAllText($runnerPath, $docRunner, [Text.UTF8Encoding]::new($true))
    function Get-DocBlock([string]$md, [string]$needle) {
        if (-not (Test-Path $md)) { return $null }
        $blocks = [regex]::Matches([IO.File]::ReadAllText($md), '(?s)```powershell\r?\n(.*?)```') | ForEach-Object { $_.Groups[1].Value }
        return @($blocks | Where-Object { $_.Contains($needle) -and $_ -notmatch '-Parallel|Start-Job|Start-ThreadJob' })[0]
    }
    function Invoke-DocBlock([string]$side, [string]$name, [string]$needle, [switch]$Existing) {
        $block = Get-DocBlock $Paths[$side].DocMd $needle
        if (-not $block) { return '<블록 없음>' }
        $dir = Join-Path $Work "doc-$name-$side"
        New-Item -ItemType Directory -Path $dir | Out-Null
        $bf = Join-Path $dir 'block.ps1'; [IO.File]::WriteAllText($bf, $block, $Utf8)
        $lf = Join-Path $dir 'log.json'
        $guard = @{ HTTP_PROXY = 'http://127.0.0.1:9'; HTTPS_PROXY = 'http://127.0.0.1:9'; ALL_PROXY = 'http://127.0.0.1:9'; NO_PROXY = '' }
        $runArgs = @('-NoProfile', '-NonInteractive', '-File', $runnerPath, '-BlockFile', $bf, '-LogFile', $lf, '-Dir', ((Resolve-Path $dir).Path + '\'))
        if ($Existing) { $runArgs += '-Existing' }
        Invoke-WithEnv $guard { & pwsh @runArgs 2>&1 | Out-Null }
        if (-not (Test-Path $lf)) { return '<기록 없음>' }
        $log = Get-Content $lf -Raw -Encoding utf8 | ConvertFrom-Json -AsHashtable
        foreach ($c in @($log.calls)) { if ($c.body) { $c.body = $c.body | ConvertFrom-Json -AsHashtable } }
        return $log
    }
    $docCases = @(
        @{ name = 'search'; needle = 'Invoke-RestMethod'; label = '하이브리드 검색 예시' },
        @{ name = 'download'; needle = 'Invoke-WebRequest'; label = '원문 받기 예시' },
        @{ name = 'exists'; needle = 'Invoke-WebRequest'; label = '원문 받기, 같은 이름 파일이 있을 때'; existing = $true }
    )
    $Doc = @{}
    foreach ($c in $docCases) {
        $o = Invoke-DocBlock 'old' $c.name $c.needle -Existing:([bool]$c.existing)
        $n = Invoke-DocBlock 'new' $c.name $c.needle -Existing:([bool]$c.existing)
        $Doc[$c.name] = @{ old = $o; new = $n }
        $oc = if ($o -is [string]) { $o } else { Get-Canon @{ calls = @($o.calls); failed = [bool]$o.error } }
        $nc = if ($n -is [string]) { $n } else { Get-Canon @{ calls = @($n.calls); failed = [bool]$n.error } }
        Assert "통로 유지: 리포트 검색 $($c.label)" ($oc -eq $nc -and $o -isnot [string])
        if ($oc -ne $nc) { Write-Host "      fb6cb1e: $oc" -ForegroundColor DarkGray; Write-Host "      새 코드: $nc" -ForegroundColor DarkGray }
    }
    $ds = $Doc['search'].new
    $dsCall = if ($ds -isnot [string]) { @($ds.calls)[0] }
    $gte = if ($dsCall) { $dsCall.body.payload_filter.must[0].range.gte }
    Assert '리포트 검색은 리랭커를 끄고(use_rerank false) 기간 조건을 객체로 보냄' ($dsCall -and $dsCall.body.use_rerank -eq $false -and ($gte -is [long] -or $gte -is [int]))
    $dd = $Doc['download'].new
    $ddCall = if ($dd -isnot [string]) { @($dd.calls)[0] }
    Assert '원문 받기는 파일 경로의 공백·# 을 인코딩함' ($ddCall -and $ddCall.uri -match '%20' -and $ddCall.uri -match '%23' -and $ddCall.uri -match '/v1/files/2026/09/')
    $de = $Doc['exists'].new
    Assert '원문 받기는 같은 이름 파일이 있으면 받지 않고 멈춤' ($de -isnot [string] -and @($de.calls).Count -eq 0 -and $de.error)

    Write-Host '--- 공통 코드 gateway.py ---'
    $g = @{}
    $g.urlSet   = Invoke-Fake 'gw-url-set' @{ QUERY_GATEWAY_URL = 'https://gw.test.invalid/dbgateway' } @() @('gateway', $NewLib, 'url')
    $g.urlUnset = Invoke-Fake 'gw-url-unset' @{} @() @('gateway', $NewLib, 'url')
    $g.keySet   = Invoke-Fake 'gw-key-set' @{ KIWOOM_ACCESS_KEY = " kwam_x`n" } @() @('gateway', $NewLib, 'key')
    $g.keyUnset = Invoke-Fake 'gw-key-unset' @{} @() @('gateway', $NewLib, 'key')
    $g.keyBlank = Invoke-Fake 'gw-key-blank' @{ KIWOOM_ACCESS_KEY = '   ' } @() @('gateway', $NewLib, 'key')
    $g.client   = Invoke-Fake 'gw-client' @{} @() @('gateway', $NewLib, 'client')
    $g.clientEtc = Invoke-Fake 'gw-client-etc' @{ QUERY_GATEWAY_URL = 'https://gw.test.invalid/dbgateway' } @() @('gateway', $NewLib, 'client')
    foreach ($x in $g.Values) { $script:AllRuns.Add($x) }
    Assert 'gateway_url() 은 QUERY_GATEWAY_URL 값을 돌려줌' ($g.urlSet.Log.result.value -eq 'https://gw.test.invalid/dbgateway')
    Assert 'gateway_url() 은 환경 변수가 없으면 https://115.71.30.60/dbgateway' ($g.urlUnset.Log.result.value -eq 'https://115.71.30.60/dbgateway')
    Assert 'access_key() 는 KIWOOM_ACCESS_KEY 의 앞뒤 공백·줄바꿈을 지운 값' ($g.keySet.Log.result.value -eq 'kwam_x')
    Assert 'access_key() 는 키가 없으면 MissingKeyError' ($g.keyUnset.Log.result.is_missing_key_error -eq $true)
    Assert 'MissingKeyError 메시지가 fb6cb1e searching-winus 의 발급 안내 문구와 같음' ($g.keyUnset.Log.result.message -eq $MissingKeyMessage)
    Assert 'access_key() 는 공백뿐인 키도 MissingKeyError' ($g.keyBlank.Log.result.is_missing_key_error -eq $true)
    $ct = $g.client.Log.result
    Assert 'client() 는 httpx.Client' ($ct.is_httpx_client -eq $true)
    Assert 'client() 는 AX1 주소에서만 인증서 확인을 끔(임시)' ($ct.tls -and $ct.tls.verify_mode -eq 'CERT_NONE')
    $ce = $g.clientEtc.Log.result
    Assert 'client() 는 다른 https 주소에서 기본 신뢰 목록으로 인증서를 확인함' ($ce.tls -and $ce.tls.default_store -and $ce.tls.verify_mode -eq 'CERT_REQUIRED' -and $ce.tls.check_hostname)
    Assert 'client() 는 리다이렉트를 따라가지 않음(접근 키를 다른 주소로 보내지 않음)' ($ct.follow_redirects -eq $false)

    Write-Host '--- 스킬 스크립트가 gateway.py 를 쓰는지(대체 실행) ---'
    # 새 플러그인을 임시 폴더에 복사하고 그 gateway.py 의 주소·키·인증서만 다른 값으로 바꾼다. 스크립트가 gateway.py 를
    # 거쳐 주소·키·인증서를 얻으면 요청이 바뀐 값으로 나가고, 자기 값을 따로 가지면 원래 값으로 나간다.
    $ProbeRoot = Join-Path $Work 'probe/kw-data'
    $probeReady = $false
    if (Test-Path (Join-Path $NewLib 'gateway.py')) {
        New-Item -ItemType Directory -Path (Split-Path $ProbeRoot) | Out-Null
        Copy-Item $New $ProbeRoot -Recurse
        $gwPath = Join-Path $ProbeRoot 'lib/gateway.py'
        $gwText = [IO.File]::ReadAllText($gwPath)
        $probePem = ([IO.File]::ReadAllText($Probe)).Trim()
        $gwText += "`n`n# kw-data 검사: 실행 경로 확인용 대체`ndef gateway_url():`n    return `"https://probe.test.invalid/gw`"`n`n`ndef access_key():`n    return `"kwam_probe_key`"`n`n`ndef tls_context():`n    context = ssl.create_default_context()`n    context.load_verify_locations(cadata=`"`"`"$probePem`n`"`"`")`n    return context`n"
        [IO.File]::WriteAllText($gwPath, $gwText, $Utf8)
        $probeReady = $true
    }
    Assert '대체 실행 준비: gateway.py 가 있음' $probeReady
    $probeVars = @{ QUERY_GATEWAY_URL = 'https://env.test.invalid/gw'; KIWOOM_ACCESS_KEY = 'kwam_env_key' }
    $probeCases = @(
        @{ label = 'fetch_manifest.py'; rules = @($R.Manifest200); args = @('script', (Join-Path $ProbeRoot 'skills/searching-winus/scripts/fetch_manifest.py')) },
        @{ label = 'sandbox.py'; rules = $SandboxRules; args = @('script', (Join-Path $ProbeRoot 'skills/managing-sandbox/scripts/sandbox.py'), 'schemas') },
        @{ label = 'searching-winus SKILL.md 코드'; rules = @($R.Query); args = @('code', (Join-Path $ProbeRoot 'skills/searching-winus/SKILL.md'), $callFetch, (Join-Path $ProbeRoot 'lib')) }
    )
    foreach ($pc in $probeCases) {
        $run = Invoke-Fake "probe-$($pc.label -replace '[^\w]', '')" $probeVars $pc.rules $pc.args
        $script:AllRuns.Add($run)
        $reqs = if ($run.Log) { @($run.Log.requests) } else { @() }
        Assert "$($pc.label) 는 gateway.py 의 주소·키·인증서로 요청함" ($probeReady -and $reqs.Count -ge 1 -and
            @($reqs | Where-Object { -not $_.url.StartsWith('https://probe.test.invalid/gw/') -or $_.headers['authorization'] -ne 'Bearer kwam_probe_key' -or -not $_.tls.trusts_probe }).Count -eq 0)
    }

    Write-Host '--- 문서·구성 ---'
    $pj = Join-Path $New '.claude-plugin/plugin.json'
    $pluginJson = if (Test-Path $pj) { Get-Content $pj -Raw | ConvertFrom-Json } else { $null }
    Assert 'plugin.json 이름이 kw-data' ($pluginJson.name -eq 'kw-data')
    Assert 'plugin.json 에 version 없음' ($null -ne $pluginJson -and $null -eq $pluginJson.PSObject.Properties['version'])
    foreach ($s in $Skills) {
        $md = Join-Path $New "skills/$s/SKILL.md"
        $name = if (Test-Path $md) { ([regex]::Match([IO.File]::ReadAllText($md), '(?m)^name:\s*(\S+)\s*$')).Groups[1].Value } else { '' }
        Assert "$s 스킬이 있고 frontmatter 이름이 폴더와 같음" ($name -eq $s)
    }
    Assert 'lib/gateway.py 와 reference/gateway.md 가 있음' ((Test-Path (Join-Path $NewLib 'gateway.py')) -and (Test-Path (Join-Path $New 'reference/gateway.md')))
    $winusScripts = @(Get-ChildItem (Join-Path $New 'skills/searching-winus/scripts') -File -ErrorAction SilentlyContinue)
    Assert 'searching-winus scripts 폴더에는 fetch_manifest.py 만 있음' ($winusScripts.Count -eq 1 -and $winusScripts[0].Name -eq 'fetch_manifest.py')
    Assert '매니페스트 발행 코드(build_manifest.py·schema.sql)가 kw-data 에 없음' (@(Get-ChildItem $New -Recurse -File -Include 'build_manifest.py', 'schema.sql' -ErrorAction SilentlyContinue).Count -eq 0)

    $files = @(Get-ChildItem $New -Recurse -File -ErrorAction SilentlyContinue | Where-Object { $_.Extension -in '.md', '.py', '.json', '.ps1', '.txt' })
    $mdFiles = @($files | Where-Object { $_.Extension -eq '.md' })
    # DBGateway 주소와 인증서 값은 공통 코드와 공통 참고 문서에만 둔다(스킬마다 따로 적지 않음).
    $gwHome = @((Join-Path $NewLib 'gateway.py'), (Join-Path $New 'reference/gateway.md')) | ForEach-Object { [IO.Path]::GetFullPath($_) }
    $dupAddr = @($files | Where-Object { $gwHome -notcontains $_.FullName -and [IO.File]::ReadAllText($_.FullName) -match '192\.7\.4\.221' })
    $dupCert = @($files | Where-Object { $gwHome -notcontains $_.FullName -and [IO.File]::ReadAllText($_.FullName) -match 'BEGIN CERTIFICATE' })
    Assert "DBGateway 기본 주소가 공통 코드·참고 문서 밖에 없음$(if ($dupAddr) { ': ' + ($dupAddr.Name -join ', ') })" ($files.Count -gt 0 -and $dupAddr.Count -eq 0)
    Assert "인증서 값이 공통 코드·참고 문서 밖에 없음$(if ($dupCert) { ': ' + ($dupCert.Name -join ', ') })" ($files.Count -gt 0 -and $dupCert.Count -eq 0)
    # DBGateway 를 쓰는 스킬 2개는 공통 참고 문서를 링크한다. 리포트 검색은 DBGateway 를 쓰지 않는다.
    $gwDoc = [IO.Path]::GetFullPath((Join-Path $New 'reference/gateway.md'))
    foreach ($s in @('searching-winus', 'managing-sandbox')) {
        $linked = @(Get-ChildItem (Join-Path $New "skills/$s") -Recurse -Filter '*.md' -ErrorAction SilentlyContinue | Where-Object {
                $f = $_
                [regex]::Matches([IO.File]::ReadAllText($f.FullName), '\]\(([^)#\s]+)') | Where-Object { [IO.Path]::GetFullPath((Join-Path $f.DirectoryName $_.Groups[1].Value)) -eq $gwDoc }
            })
        Assert "$s 문서가 reference/gateway.md 를 링크함" ((Test-Path $gwDoc) -and $linked.Count -gt 0)
    }
    # 문서에 적힌 상대 경로 링크와 SKILL.md 의 ${CLAUDE_SKILL_DIR} 경로는 실제로 있어야 한다.
    $broken = @()
    foreach ($f in $mdFiles) {
        $t = [IO.File]::ReadAllText($f.FullName)
        foreach ($l in [regex]::Matches($t, '\]\(([^)#\s]+)')) {
            $target = $l.Groups[1].Value
            if ($target -match '^[a-z]+:') { continue }
            if (-not (Test-Path (Join-Path $f.DirectoryName $target))) { $broken += "$($f.Name) -> $target" }
        }
        if ($f.Name -eq 'SKILL.md') {
            foreach ($l in [regex]::Matches($t, '\$\{CLAUDE_SKILL_DIR\}/([^"\s`)]+)')) {
                if (-not (Test-Path (Join-Path $f.DirectoryName $l.Groups[1].Value))) { $broken += "$($f.Name) -> `${CLAUDE_SKILL_DIR}/$($l.Groups[1].Value)" }
            }
        }
    }
    Assert "문서의 링크·경로가 모두 실제로 있음$(if ($broken) { ': ' + ($broken -join ', ') })" ($mdFiles.Count -gt 0 -and $broken.Count -eq 0)
    # 경로 변수는 SKILL.md 에서만 바뀐다. 보조 문서에 적으면 글자 그대로 남는다.
    $pathVar = @($mdFiles | Where-Object { $_.Name -ne 'SKILL.md' -and [IO.File]::ReadAllText($_.FullName) -match 'CLAUDE_SKILL_DIR|CLAUDE_PLUGIN_ROOT' })
    Assert "보조 문서에 경로 변수가 없음$(if ($pathVar) { ': ' + ($pathVar.Name -join ', ') })" ($mdFiles.Count -gt 0 -and $pathVar.Count -eq 0)

    Write-Host '--- 문구 정리 규칙 ---'
    # 다른 스킬은 플러그인 이름 없이 스킬 이름만으로 가리킨다.
    $qualified = @($files | Where-Object { [IO.File]::ReadAllText($_.FullName) -match '\bkw-[a-z0-9-]+:[a-z][a-z0-9-]+' })
    Assert "플러그인 이름을 붙인 스킬 참조가 없음$(if ($qualified) { ': ' + ($qualified.Name -join ', ') })" ($files.Count -gt 0 -and $qualified.Count -eq 0)
    # 사내 지침 규칙의 대표 문구를 다시 적지 않는다. 접근 키 발급 화면(/ax/access-key)은 AX 문의 화면이 아니라 허용한다.
    $phrases = [ordered]@{
        'kofia.or.kr'           = 'kofia\.or\.kr'
        '115.71.30.60/ax(문의 화면)' = '115\.71\.30\.60/ax(?!/access-key)'
        'git config user.name'  = 'git config user\.name'
        '문의 초안'             = '문의 초안'
    }
    foreach ($p in $phrases.Keys) {
        $hit = @($files | Where-Object { [IO.File]::ReadAllText($_.FullName) -match $phrases[$p] })
        Assert "사내 지침 문구 '$p' 를 다시 적지 않음$(if ($hit) { ': ' + ($hit.Name -join ', ') })" ($files.Count -gt 0 -and $hit.Count -eq 0)
    }

    Write-Host '--- 이전 플러그인 폴더 ---'
    & git -C $Repo diff --quiet $Base -- plugins/kw-devops
    $sameTracked = ($LASTEXITCODE -eq 0)
    $extra = & git -C $Repo status --porcelain --untracked-files=all -- plugins/kw-devops
    Assert 'plugins/kw-devops 가 fb6cb1e 와 같음' ($sameTracked -and -not $extra)

    Write-Host '--- 사내 서버에 요청하지 않음 ---'
    $leaks = @($script:AllRuns | Where-Object { $_ -and $_.Log -and -not (Test-NoNetwork $_) })
    Assert "모든 파이썬 실행에서 실제 네트워크 연결 시도가 없음(브라우저 열기는 가로채 기록만 함)$(if ($leaks) { ': ' + $leaks.Count + '건' })" ($script:AllRuns.Count -gt 0 -and $leaks.Count -eq 0)
}
finally {
    [Console]::OutputEncoding = $savedOutEnc
    Remove-Item $Work -Recurse -Force -ErrorAction SilentlyContinue
}

Write-Host ''
Write-Host ("PASS={0} FAIL={1}" -f $script:Pass, $script:Fail)
if ($script:Fail -ne 0) { exit 1 }
