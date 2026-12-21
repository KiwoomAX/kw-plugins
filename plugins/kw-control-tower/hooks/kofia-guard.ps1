# 도구를 호출하기 전 훅. 금융투자협회 홈페이지(kofia.or.kr 와 그 아래 주소 전체)로 가는 호출을 거부한다.
#
# 접속 금지 규칙과 그 이유는 사내 지침(templates/claude-md-ko.md)의 금융투자협회 문단에만 적는다(PR #68,
# 2026-10-22 사용자 결정. 설계 2026-12-16 6절). 사내 지침의 문구는 권고라서 긴 대화에서는 지켜지지
# 않을 수 있다. 그래서 호출하는 순간에 여기서 멈춘다. 정당한 단건 조회도 같이 멈춘다. 필요하면
# 사용자가 브라우저로 직접 연다. 거부 문구는 무엇을 거부했는지와 대신 쓸 방법만 적고 규칙은 그 문단을 가리킨다.
#
# 훅이 막는 범위와 사내 지침만 막는 범위가 다르다. 둘을 섞지 않는다.
# - 훅이 막는다: tool_input.url 이 있는 도구(WebFetch, 브라우저 자동화 도구와 Chrome 확장의 주소 이동)는 주소의
#   호스트가 kofia.or.kr 이거나 그 아래 주소일 때 멈춘다. Bash 와 PowerShell 은 명령 안에
#   kofia.or.kr 가 있으면 멈춘다(파일을 읽거나 찾기만 하는 명령은 아래 예외). hooks.json 의 if 가 명령에 kofia.or.kr 가 있을 때만 이 훅을
#   실행하게 하지만(대소문자는 구분하지 않는다. 2026-10-22 Windows 에서 확인), 판정은 여기서 다시 한다.
# - 사내 지침만 막는다: 스크립트 파일을 써서 실행하는 경로. 명령에는 파일 이름만 있고 주소는 파일 안에
#   있어 훅이 볼 수 없다. 그래서 지침의 줄을 훅이 있다는 이유로 빼지 않는다.
# 명령 안의 글자를 보므로 따옴표 안의 주소(예: 체크포인트 메시지)도 멈춘다. 호출하는지 적어 두는지를
# 구분할 수 없고, 접속을 놓치는 쪽이 더 비싸다. 같은 이유로 입력을 읽지 못해도 원문에 주소가 있으면 멈춘다.
# 예외는 하나다. 명령 전체가 파일을 읽거나 찾기만 하는 명령(Test-ReadOnlyCommand)이면 주소 문구가 있어도
# 통과시킨다. 주소 문구가 든 파일을 sed·head 로 읽는 명령까지 멈춰 작업이 멈춘 일이 있었기 때문이다
# (2026-12-16 재건축 단위 4). 그 형태인지 확실하지 않으면 예외로 보지 않고 멈춘다.

Set-StrictMode -Off
$ErrorActionPreference = 'Stop'
try { [Console]::OutputEncoding = New-Object System.Text.UTF8Encoding($false) } catch { }

# kofia.or.kr 앞이 글자·숫자·하이픈이면 다른 이름(예: notkofia.or.kr)이다. 점이면 아래 주소다.
$kofiaPattern = '(?i)(?<![A-Za-z0-9\-])kofia\.or\.kr(?![A-Za-z0-9\-])'

function Test-KofiaHost([string]$Url) {
    $u = $null
    if (-not [System.Uri]::TryCreate($Url, [System.UriKind]::Absolute, [ref]$u)) {
        # 방식이 없는 주소(예: www.kofia.or.kr/a)도 호스트를 읽을 수 있게 http 를 붙여 다시 읽는다.
        if (-not [System.Uri]::TryCreate("http://$Url", [System.UriKind]::Absolute, [ref]$u)) { return ($Url -match $kofiaPattern) }
    }
    # 호스트 끝의 점(www.kofia.or.kr.)도 같은 사이트로 접속되므로 떼고 비교한다.
    $h = $u.DnsSafeHost.ToLowerInvariant().TrimEnd('.')
    return ($h -eq 'kofia.or.kr' -or $h.EndsWith('.kofia.or.kr'))
}

# 파일을 읽거나 찾기만 하는 명령 이름이다. 인자로 다른 프로그램을 실행할 수 있는 명령(sort 의 --compress-program,
# less 등)은 넣지 않는다. rg 의 --pre 와 sed 의 e·r·w 명령도 다른 프로그램을 실행하거나 다른 파일을 열므로 아래에서 따로 본다.
$readCommands = @('cat', 'head', 'tail', 'grep', 'egrep', 'fgrep', 'rg', 'sed', 'wc', 'findstr',
                  'select-string', 'sls', 'get-content', 'gc')
# 이 글자가 있으면 명령 나누기·백그라운드 실행·명령 치환·묶음·넘겨주기·변수 확장이 일어날 수 있다. 줄바꿈도 명령을 나눈다.
# PowerShell 은 굽은 따옴표(‘ ’ “ ” 등)도 따옴표로 읽어 아래 단어 나누기와 결과가 달라지므로 함께 본다.
$readForbidden = '[;&`$(){}<>\r\n\u2018-\u201F]'
# sed 는 줄 번호나 /찾을 문구/ 뒤에 p 만 쓰는 형태만 받는다. e(실행)·r(파일 읽기)·w(파일 쓰기) 명령을 쓸 수 없게 하기 위해서다.
$sedScript = '^(\d+(,\d+)?|/[^/]*/(,/[^/]*/)?)p$'

function Split-ReadPipeline([string]$Cmd, [string]$Tool) {
    # 명령을 | 로 나눈 조각마다 단어 목록을 돌려준다. 따옴표 안의 | 와 공백은 나누지 않고 따옴표는 뗀다.
    # 나눌 수 없거나 모호하면 $null 이다. Bash 는 역슬래시가 따옴표를 글자로 바꿔 이 나누기와 결과가 달라지므로
    # 역슬래시가 있으면 $null 이다(PowerShell 에서는 경로 구분 글자라 그대로 둔다).
    if ($Cmd -match $readForbidden) { return $null }
    if ($Tool -eq 'Bash' -and $Cmd.Contains('\')) { return $null }
    $segs = [System.Collections.Generic.List[object]]::new()
    $cur = [System.Collections.Generic.List[string]]::new()
    $sb = $null
    $i = 0; $n = $Cmd.Length
    while ($i -lt $n) {
        $c = $Cmd[$i]
        if ($c -eq ' ' -or $c -eq "`t" -or $c -eq '|') {
            if ($null -ne $sb) { $cur.Add($sb.ToString()); $sb = $null }
            if ($c -eq '|') {
                if ($cur.Count -eq 0) { return $null }
                $segs.Add($cur.ToArray()); $cur = [System.Collections.Generic.List[string]]::new()
            }
            $i++; continue
        }
        if ($null -eq $sb) { $sb = [System.Text.StringBuilder]::new() }
        if ($c -eq "'" -or $c -eq '"') {
            $close = $Cmd.IndexOf($c, $i + 1)
            if ($close -lt 0) { return $null }
            [void]$sb.Append($Cmd.Substring($i + 1, $close - $i - 1)); $i = $close + 1; continue
        }
        [void]$sb.Append($c); $i++
    }
    if ($null -ne $sb) { $cur.Add($sb.ToString()) }
    if ($cur.Count -eq 0) { return $null }
    $segs.Add($cur.ToArray())
    return , $segs
}

function Test-ReadOnlyCommand([string]$Cmd, [string]$Tool) {
    # 명령 전체가 파일을 읽거나 찾기만 하는 명령이면 $true 다. 확실하지 않으면 $false 다.
    if ($Tool -ne 'Bash' -and $Tool -ne 'PowerShell') { return $false }
    $segs = Split-ReadPipeline $Cmd $Tool
    if ($null -eq $segs) { return $false }
    foreach ($words in $segs) {
        $name = $words[0].ToLowerInvariant()
        if ($name.EndsWith('.exe')) { $name = $name.Substring(0, $name.Length - 4) }
        if ($readCommands -notcontains $name) { return $false }
        $rest = @($words | Select-Object -Skip 1)
        foreach ($w in $rest) {
            # \\서버 나 //서버 로 시작하는 경로는 윈도우가 그 서버에 접속한다.
            if ($w -match '^[\\/]{2}' -or $w -match '^-[\w-]+[:=][\\/]{2}') { return $false }
            if ($name -eq 'rg' -and $w -match '^--pre') { return $false }
        }
        if ($name -eq 'sed') {
            $script = $null
            foreach ($w in $rest) {
                if ($w -cin @('-n', '-E', '-r', '-s')) { continue }
                if ($w.StartsWith('-')) { return $false }
                if ($null -eq $script) { $script = $w; if ($w -notmatch $sedScript) { return $false } }
            }
            if ($null -eq $script) { return $false }
        }
    }
    return $true
}

function Write-Deny {
    $reason = "금융투자협회 홈페이지(kofia.or.kr 와 그 아래 주소)로 가는 호출을 거부했다. 사내 지침의 금융투자협회 문단을 따른다. 이 호출을 다시 실행하지 말고, 필요한 자료는 사용자가 브라우저에서 직접 내려받거나 사내에 이미 있는 데이터 경로가 있는지 사용자에게 확인하라."
    $out = @{
        hookSpecificOutput = @{
            hookEventName            = 'PreToolUse'
            permissionDecision       = 'deny'
            permissionDecisionReason = $reason
        }
    }
    Write-Output ($out | ConvertTo-Json -Depth 5 -Compress)
}

$raw = ''
try {
    # 표준입력을 UTF-8 로 직접 읽는다. [Console]::In 은 콘솔 코드페이지(한국어 윈도우는 949)로
    # 해석해 한글이 깨지고, 그러면 JSON 을 읽지 못한다.
    $stdin  = [Console]::OpenStandardInput()
    $reader = New-Object System.IO.StreamReader($stdin, (New-Object System.Text.UTF8Encoding($false)))
    try { $raw = $reader.ReadToEnd() } finally { $reader.Dispose() }
    if ([string]::IsNullOrWhiteSpace($raw)) { exit 0 }
    $payload = $raw | ConvertFrom-Json

    $hit = $false
    $url = [string]$payload.tool_input.url
    $cmd = [string]$payload.tool_input.command
    if (-not [string]::IsNullOrWhiteSpace($url)) { $hit = Test-KofiaHost $url }
    elseif (-not [string]::IsNullOrWhiteSpace($cmd)) {
        $hit = ($cmd -match $kofiaPattern) -and -not (Test-ReadOnlyCommand $cmd ([string]$payload.tool_name))
    }
    if ($hit) { Write-Deny }
    exit 0
}
catch {
    # 입력을 읽지 못해도 원문에 주소가 있으면 멈춘다. 접속을 놓치는 쪽이 더 비싸다.
    try { if ($raw -match $kofiaPattern) { Write-Deny } } catch { }
    # 가드가 스스로 실패했다고 사용자의 명령을 막지 않는다. 기록만 남긴다.
    try {
        $log = Join-Path (Join-Path $env:USERPROFILE '.claude') 'kw-control-tower.error'
        # 예외 메시지를 그대로 적지 않는다. 5.1 의 ConvertFrom-Json 은 예외 메시지에 입력 전체를
        # 포함해 명령 전문이 기록에 쌓인다. 종류와 앞머리만 남긴다.
        $msg = "$($_.Exception.GetType().Name): $($_.Exception.Message)"
        if ($msg.Length -gt 120) { $msg = $msg.Substring(0, 120) + " …(줄임)" }
        "$(Get-Date -Format o) kofia-guard $msg" | Out-File -LiteralPath $log -Encoding UTF8 -Append
    } catch { }
    exit 0
}
