# 세션 점검 훅. 이 PC 가 manifest.json 과 다른 곳을 점검하고, 고칠 수 있는 것이
# 있으면 동기화(sync.ps1)를 호출한다. 사용자가 직접 해야 하는 것은 알리기만 한다.
#
# 점검의 지킬 조건은 5가지다.
# - 세션 시작에 실행되는 훅은 이것 하나다. 새 세션에서는 끝날 때까지 기다리고, 리쥼·클리어·컴팩트·포크에서는
#   -UpdateOnly 로 백그라운드에서 업데이트만 확인한다(2026-12-14 사용자 결정).
# - 외부 프로그램을 새로 호출하려면 개발할 때 사용자에게 먼저 묻는다. 승인된 것은
#   최신 commit 을 확인하는 curl.exe(2026-09-25 사용자 승인)와 git ls-remote(2026-12-14 사용자 승인)다.
# - 네트워크에는 설치된 플러그인의 마켓플레이스마다 최신 commit 을 확인하는 요청만 내보낸다.
# - 읽는 파일을 새로 늘리려면 개발할 때 사용자에게 먼저 묻는다.
# - 훅 자체의 실행 시간이 200밀리초를 넘으면 그 값을 kw-control-tower.slow 에 남긴다.
#   네트워크 시간은 훅 자체의 실행 시간에 포함하지 않는다.
#
# 점검은 설정 파일을 수정하지 않고 세션을 막지 않는다. 스스로 실패하면 사용자에게 아무것도
# 표시하지 않고 종료한다.
#
# PowerShell 7 을 전제한다(2026-09-19 사용자 결정). 설치기가 7 을 winget 으로 설치하고,
# 그래도 없으면 아무것도 설치하지 않고 종료하므로 7 이 없는 PC 에는 이 훅도 없다. 5.1 을
# 지원하지 않기로 한 근거는 설계 문서 「무엇으로 쓰나」에 있다.

param([switch]$UpdateOnly)

Set-StrictMode -Off
$ErrorActionPreference = 'Stop'

# BOM 을 붙이지 않는다. 7 은 BOM 없이도 UTF-8 로 읽고, 5.1 로 잘못 호출하면 한글이 조용히
# 깨지는 대신 문법 오류로 그 줄에서 드러난다. 출력 인코딩은 명시한다. 콘솔 코드페이지는
# 7 에서도 윈도우 기본을 따르는 때가 있다.
try { [Console]::OutputEncoding = [System.Text.UTF8Encoding]::new($false) } catch { }

$script:Budget = @{ Files = 0; Registry = 0 }

# 점검은 PowerShell 의 경로·파일·JSON·날짜 명령 대신 .NET 을 직접 호출한다. 명령을 처음 쓰면 그 명령이
# 든 모듈을 불러오는데, 2026-11-16 이 PC 에서 New-Object 하나가 pwsh 실행 시간을 0.9초에서 1.4초로 늘렸다.
# 이 시간은 아래 $sw 에 잡히지 않는다. 동기화를 호출하는 쪽과 오류 기록은 드물게 실행되므로 명령을 그대로 쓴다.
$script:U8 = [System.Text.UTF8Encoding]::new($false)
function Join-PathText([string]$Parent, [string]$Child) { return $Parent.TrimEnd('\') + '\' + $Child }
function Test-Exists([string]$Path) { return [System.IO.File]::Exists($Path) -or [System.IO.Directory]::Exists($Path) }

# 블록 하나를 찾는 정규식. 동기화의 Set-ManagedBlock 과 같은 규칙이다. 표시 줄 앞뒤 공백을 받고, 이름 뒤는
# 공백이나 줄 끝이어야 한다. 규칙이 다르면 동기화가 고칠 것이 없는 파일을 이 훅이 매 세션 고칠 것으로 본다.
function Get-BlockPattern([string]$Name) {
    $ws = '[^\S\r\n]'
    $n = [regex]::Escape($Name)
    return "(?ms)^$ws*#$ws*BEGIN$ws+$n(?=\s|`$).*?^$ws*#$ws*END$ws+$n(?=\s|`$)[^\r\n]*"
}

function Get-CheapHash {
    # MD5 를 직접 호출한다. Get-FileHash 보다 9배 빠르다(8ms 대 72ms).
    # 파일이 바뀌었는지만 구분하므로 암호 강도는 필요 없다.
    # .NET 의 문자열 GetHashCode 는 프로그램마다 값이 달라 쓸 수 없다.
    param([string]$Path)
    $md5 = [System.Security.Cryptography.MD5]::Create()
    try {
        $bytes = [System.IO.File]::ReadAllBytes($Path)
        return [System.BitConverter]::ToString($md5.ComputeHash($bytes)).Replace('-', '')
    } finally { $md5.Dispose() }
}

function Get-StuckPrint {
    # 실패한 원인이 같은지를 목록과 라이브러리 목록의 내용, 날짜, 단계 번호로 구분한다. 목록이 바뀌거나
    # 날이 바뀌면 다시 시도한다. 세션 점검 훅과 동기화 스크립트에 같은 함수가 있다. 글자 그대로 같아야 한다.
    param([string]$Root, [int]$Step)
    $md5 = [System.Security.Cryptography.MD5]::Create()
    try {
        $bytes = [System.Collections.Generic.List[byte]]::new()
        foreach ($f in @('manifest.json', 'requirements.txt')) {
            $p = [System.IO.Path]::Combine($Root, $f)
            if ([System.IO.File]::Exists($p)) { $bytes.AddRange([System.IO.File]::ReadAllBytes($p)) }
        }
        $bytes.AddRange([System.Text.Encoding]::UTF8.GetBytes("step$Step " + [datetime]::Now.ToString('yyyy-MM-dd')))
        return [System.BitConverter]::ToString($md5.ComputeHash($bytes.ToArray())).Replace('-', '')
    } finally { $md5.Dispose() }
}

function Read-Json {
    # 없는 것과 형식 오류를 구분한다. 없으면 $null 이고 그것은 정상일 수 있다.
    # 형식 오류면 오류로 멈춰 catch 가 기록을 남기게 한다. 오류를 무시하면 설정이 망가진 PC 와
    # 정상 PC 가 구별되지 않는다.
    #
    # System.Text.Json 으로 읽고 ConvertFrom-Json 과 같은 형태로 바꾼다. 읽지 못하면 ConvertFrom-Json 으로
    # 다시 읽는다. 두 해석기가 받아들이는 형식이 조금 달라도 판정은 ConvertFrom-Json 의 결과를 따른다.
    param([string]$Path)
    $script:Budget.Files++
    if (-not (Test-Exists $Path)) { return $null }
    # 비어 있거나 공백뿐인 파일도 ConvertFrom-Json 으로 읽는다. 그때 무엇을 돌려주는지까지 이전과 같게 두기 위해서다.
    try {
        $text = [System.IO.File]::ReadAllText($Path, $script:U8)
        if (-not [string]::IsNullOrWhiteSpace($text)) {
            $opt = [System.Text.Json.JsonDocumentOptions]::new()
            $opt.CommentHandling = [System.Text.Json.JsonCommentHandling]::Skip
            $opt.AllowTrailingCommas = $true
            $doc = [System.Text.Json.JsonDocument]::Parse($text, $opt)
            try { return (ConvertFrom-JsonElement $doc.RootElement) } finally { $doc.Dispose() }
        }
    } catch { }
    try { return (Get-Content -LiteralPath $Path -Raw -Encoding UTF8 | ConvertFrom-Json) }
    catch { throw "JSON 형식 오류: $Path" }
}

function ConvertFrom-JsonElement($E) {
    # ConvertFrom-Json 과 같은 형태로 바꾼다. 객체는 PSCustomObject, 배열은 object[], 정수는 Int64(넘치면
    # BigInteger), 소수는 Double, ISO 형식 날짜 문자열은 DateTime 이다. 배열은 , 를 붙여 돌려준다. 붙이지
    # 않으면 PowerShell 이 펼쳐서 빈 배열은 $null 이, 원소 1개 배열은 그 원소가 된다. 대소문자만 다른 이름이
    # 두 번 나오면 ConvertFrom-Json 은 오류를 내지만 Add 는 덮어쓰므로 직접 오류를 내고, Read-Json 이
    # ConvertFrom-Json 으로 다시 읽어 그 판정을 따른다. 날짜는 시각까지 적힌 문자열만 바꾼다. 날짜만 적힌
    # "2026-11-16" 은 ConvertFrom-Json 이 문자열로 둔다.
    switch ($E.ValueKind) {
        'Object' {
            $o = [pscustomobject]@{}
            foreach ($p in $E.EnumerateObject()) {
                if ($null -ne $o.PSObject.Properties[$p.Name]) { throw "같은 이름: $($p.Name)" }
                $o.PSObject.Properties.Add([System.Management.Automation.PSNoteProperty]::new($p.Name, (ConvertFrom-JsonElement $p.Value)))
            }
            return $o
        }
        'Array' {
            $list = [System.Collections.Generic.List[object]]::new()
            foreach ($x in $E.EnumerateArray()) { $list.Add((ConvertFrom-JsonElement $x)) }
            return ,$list.ToArray()
        }
        'String' {
            $s = $E.GetString()
            $dt = [datetime]::MinValue
            if ($s -cmatch '^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}(\.[0-9]{1,7})?(Z|[+-][0-9]{2}:[0-9]{2})?$' -and
                $E.TryGetDateTime([ref]$dt)) { return $dt }
            # 위 형식 밖의 날짜 비슷한 문자열은 두 해석기의 판정이 다를 수 있어 ConvertFrom-Json 에 맡긴다.
            if (($s.Length -ge 16 -and $s[10] -eq 'T' -and [char]::IsDigit($s[0])) -or $s.StartsWith('/Date(')) { throw "날짜 형식 확인 필요: $s" }
            return $s
        }
        'Number' {
            $n = [long]0
            if ($E.TryGetInt64([ref]$n)) { return $n }
            $raw = $E.GetRawText()
            if ($raw -notmatch '[.eE]') { return [System.Numerics.BigInteger]::Parse($raw) }
            return $E.GetDouble()
        }
        'True'  { return $true }
        'False' { return $false }
    }
    return $null
}

function Get-Prop {
    # PSCustomObject 에서 이름으로 값을 꺼낸다. 없는 이름이면 $null 이다.
    #
    # null 조건 연산자(?.)로 줄이지 않는다. PowerShell 의 ?. 은 C# 과 달리 바로 뒤의 멤버
    # 접근 하나만 막아서, $Object?.PSObject.Properties[$Name] 은 $Object 가 $null 일 때
    # "null 배열로 인덱싱할 수 없습니다" 오류로 멈춘다.
    param($Object, [string]$Name)
    if ($null -eq $Object) { return $null }
    $p = $Object.PSObject.Properties[$Name]
    if ($null -eq $p) { return $null }
    return $p.Value
}

function Test-Marketplace {
    # 마켓플레이스가 두 파일 가운데 어디에 등록되어 있는지 확인한다.
    param($Settings, $Known, [string]$Name)
    $a = Get-Prop (Get-Prop $Settings 'extraKnownMarketplaces') $Name
    $b = Get-Prop (Get-Prop $Known   'marketplaces')            $Name
    if ($null -eq $b) { $b = Get-Prop $Known $Name }
    return @{ InSettings = ($null -ne $a); InKnown = ($null -ne $b); Settings = $a; Known = $b }
}

# AX 블록을 조립한다. 동기화(sync.ps1)에도 같은 함수가 있다. 둘이 다르게
# 조립하면 동기화가 쓴 블록을 훅이 다르다고 알린다. 원칙과 금지어 목록은 필수 플러그인인
# disciplined-coder 가 불러온다(2026-10-05 사용자 결정).
function Get-AxBlock {
    return "# BEGIN AX 설치 (자동 생성 블록이므로 직접 고치지 마십시오)`n@kw-ax/claude-md-ko.md`n# END AX 설치"
}

# kw-ax 로 복사하고 대조할 템플릿이다. 동기화(sync.ps1)에도 같은 함수가 있다.
function Get-AxCopies { return @('claude-md-ko.md') }

function Read-KwState([string]$Path) {
    # 상태 파일을 한 번만 읽어 여러 질문이 나눠 쓴다.
    $s = @{}
    $script:Budget.Files++
    if (Test-Exists $Path) {
        foreach ($line in [System.IO.File]::ReadAllLines($Path, $script:U8)) {
            $i = $line.IndexOf('=')
            if ($i -gt 0) { $s[$line.Substring(0, $i)] = $line.Substring($i + 1) }
        }
    }
    return $s
}

function Read-GitIdentity([string]$Path) {
    # ~/.gitconfig 에서 git 명의와, 그 메일을 사용자가 승인한 기록을 읽는다. git 을 실행하지
    # 않고 파일을 직접 읽는다. 점검이 외부 프로그램을 늘리지 않는다는 지킬 조건 때문이다.
    # git 처럼 섹션과 항목 이름의 대소문자를 구분하지 않고, 따옴표와 줄 끝 주석을 값에서 뺀다.
    # include 로 다른 파일에 둔 값은 읽을 수 없다. 그런 PC 는 명의 스크립트가 승인한 값을 이
    # 파일에 다시 적으므로 한 번 확인하면 안내가 멈춘다.
    $id = @{ Name = $null; Email = $null; Approved = $null }
    $script:Budget.Files++
    if (-not (Test-Exists $Path)) { return $id }
    $section = ''
    foreach ($line in [System.IO.File]::ReadAllLines($Path, $script:U8)) {
        $t = $line.Trim()
        if ($t -match '^\[\s*([^\]\s"]+)') { $section = $Matches[1].ToLowerInvariant(); continue }
        if ($t -notmatch '^([A-Za-z][\w-]*)\s*=\s*(.*)$') { continue }
        $key = "$section.$($Matches[1].ToLowerInvariant())"
        $val = ($Matches[2] -replace '\s+[#;].*$', '').Trim().Trim('"')
        switch ($key) {
            'user.name'                      { $id.Name = $val }
            'user.email'                     { $id.Email = $val }
            'kw-control-tower.approvedemail' { $id.Approved = $val }
        }
    }
    return $id
}

function Get-MarketplaceHead {
    # 내려받은 마켓플레이스의 commit 번호를 디스크에서 읽는다.
    # git 으로 내려받은 마켓플레이스는 HEAD 가 가리키는 ref 파일에 commit 번호가 있고,
    # git 이 아닌 마켓플레이스는 .gcs-sha 파일 하나에 적어 둔다. 두 형식이 모두 쓰이므로 둘 다 읽는다.
    param([string]$Dir)
    $g = Join-PathText $Dir '.git'
    $h = Join-PathText $g 'HEAD'
    $script:Budget.Files++
    if (Test-Exists $h) {
        $line = [System.IO.File]::ReadAllText($h, $script:U8).Trim()
        if ($line.StartsWith('ref: ')) {
            $refFile = Join-PathText $g ($line.Substring(5))
            $script:Budget.Files++
            if (Test-Exists $refFile) {
                return [System.IO.File]::ReadAllText($refFile, $script:U8).Trim()
            }
            return $null
        }
        return $line
    }
    $gcs = Join-PathText $Dir '.gcs-sha'
    $script:Budget.Files++
    if (Test-Exists $gcs) { return [System.IO.File]::ReadAllText($gcs, $script:U8).Trim() }
    return $null
}

function Get-ReleasedVersion {
    # 내려받은 마켓플레이스에서 릴리즈된 버전을 읽는다. 플러그인 항목의 version 이 모두 있고 모두 같고
    # MAJOR.MINOR.PATCH 형식일 때만 그 값이고, 아니면 $null 이다. 동기화(sync.ps1)에도 같은 함수가 있다.
    param([string]$Dir)
    # 형식 오류나 잠긴 파일에서 멈추면 앞에서 찾은 다른 곳까지 모두 알리지 못한다.
    try { $items = @(Get-Prop (Read-Json (Join-PathText $Dir '.claude-plugin\marketplace.json')) 'plugins') } catch { return $null }
    if ($items.Count -eq 0) { return $null }
    $first = "$(Get-Prop $items[0] 'version')"
    if ($first -notmatch '^\d+\.\d+\.\d+$') { return $null }
    foreach ($i in $items) { if ("$(Get-Prop $i 'version')" -ne $first) { return $null } }
    return $first
}

function Get-OldVersionText {
    # 알림에 적을 업데이트 전 버전이다. 플러그인마다 다르면 가장 낮은 값을 쓰고, 버전 형식이 아닌 값
    # (버전을 쓰기 전에 설치되어 commit 번호가 적힌 플러그인)이 있으면 '이전 버전' 으로 적는다.
    # 동기화(sync.ps1)에도 같은 함수가 있다.
    param([string[]]$Versions)
    $low = $null
    foreach ($v in $Versions) {
        if ($v -notmatch '^\d+\.\d+\.\d+$') { return '이전 버전' }
        if ($null -eq $low -or [version]$v -lt [version]$low) { $low = $v }
    }
    if ($null -eq $low) { return '이전 버전' }
    return $low
}

function Test-OlderVersion([string]$Version, [string]$Released) {
    # 설치된 버전이 릴리즈된 버전보다 낮으면 참이다. 버전 형식이 아닌 값은 버전을 쓰기 전에 설치한 것이라 낮다고 본다.
    # 다르기만 해도 업데이트하면 claude plugin update 가 더 낮은 버전으로 내린다. 동기화(sync.ps1)에도 같은 함수가 있다.
    if ($Version -notmatch '^\d+\.\d+\.\d+$') { return $true }
    return ([version]$Version -lt [version]$Released)
}

function Test-TakesRef($Registration) {
    # 등록에 브랜치를 지정할 수 있는지 본다. 폴더를 직접 등록한 것(source 가 directory)이나 source 가 없는 것에는
    # ref 를 적을 수 없다. 바꾸려 하면 매 세션 실패가 되풀이된다. 동기화(sync.ps1)에도 같은 함수가 있다.
    $source = Get-Prop $Registration 'source'
    return ($null -ne (Get-Prop $source 'repo')) -or ($null -ne (Get-Prop $source 'url'))
}

function Get-RemoteUrl {
    # 마켓플레이스 등록의 source 에서 코드 저장소 주소를 만든다. 최신 commit 을 확인할 수 없는
    # 형식이면 $null 이다. github 이면 코드 저장소 이름으로 만들고, https 주소면 그대로 쓴다.
    param($Source)
    if ($null -eq $Source) { return $null }
    $repo = Get-Prop $Source 'repo'
    if ((Get-Prop $Source 'source') -eq 'github' -and $repo) { return "https://github.com/$repo.git" }
    $url = Get-Prop $Source 'url'
    if ($url -and $url.StartsWith('https://')) { return $url }
    return $null
}

function Get-RemoteHead {
    # GitHub 코드 저장소에서 지정한 브랜치(없으면 기본 브랜치)의 최신 commit 번호를 읽는다. 읽을 수 없거나
    # 그 브랜치가 없으면 $null 이다.
    #
    # REST API 대신 git 이 쓰는 info/refs 를 curl.exe 로 읽는다. 점검이 외부 프로그램을
    # 호출하지 않는다는 지킬 조건의 유일한 예외다. 근거와 측정값은 설계 문서의 「GitHub의 최신 버전은 git의
    # `info/refs`로 읽는다」와 그다음 문단에 있다.
    # 'curl' 로 적으면 Invoke-WebRequest 의 별칭이 되므로 반드시 curl.exe 로 적는다.
    # curl.exe 는 시스템 프록시를 읽지 않으므로 명시적 프록시만 있는 망에서는 실패하고,
    # 그때는 내려받은 마켓플레이스와 비교한다.
    #
    # 응답의 첫 ref 줄은 '<길이 4자><sha> HEAD\0<기능 목록>' 이고, 그다음 줄은 '<길이 4자><sha> refs/heads/<브랜치>' 다.
    # 이름 바로 앞의 40자를 읽으므로 길이 접두사가 sha 에 섞이지 않는다. 비공개 코드 저장소의 401 은 -f 가
    # 실패로 돌려주고 그때도 $null 이다.
    param([string]$Url, [string]$Ref)
    $want = if ($Ref) { "refs/heads/$([regex]::Escape($Ref))(\x00|\n|`$)" } else { 'HEAD' }
    try {
        $text = (& curl.exe -s -f -m 2 "$Url/info/refs?service=git-upload-pack" 2>$null) -join "`n"
        if ($LASTEXITCODE -ne 0) { return $null }
        $m = [regex]::Match($text, "([0-9a-f]{40}) $want")
        if ($m.Success) { return $m.Groups[1].Value }
    } catch { }
    return $null
}

$sw = [System.Diagnostics.Stopwatch]::StartNew()
$notes = [System.Collections.ArrayList]::new()   # 동기화가 고칠 수 있는 것
$noteSteps = [System.Collections.ArrayList]::new()   # $notes 와 같은 순서로 동기화 단계 번호
function Add-Note([int[]]$Step, [string]$Text, [switch]$Update) {
    if ($UpdateOnly -and -not $Update) { return }   # 백그라운드에서는 업데이트 외의 것을 고치지 않는다
    [void]$notes.Add($Text)
    [void]$noteSteps.Add($Step)
}
$asks  = [System.Collections.ArrayList]::new()   # 사용자가 직접 해야 하는 것
$heldSay = [System.Collections.ArrayList]::new()   # 오늘 업데이트를 보류한 것
$askHints = [System.Collections.ArrayList]::new()   # $asks 와 같은 순서로 클로드에게만 주는 지시
function Add-Ask([string]$Text, [string]$Hint) {
    [void]$asks.Add($Text)
    [void]$askHints.Add($Hint)
}
# 화면에 내지 않고 클로드에게만 주는 규칙. 매 세션 전달되어도 대화를 끊지 않게, 클로드가 먼저
# 언급하지 않고 해당하는 작업을 할 때만 지키도록 Send-Hook 이 머리말을 붙인다.
$quietRules = [System.Collections.ArrayList]::new()
function Add-QuietRule([string]$Rule) { [void]$quietRules.Add($Rule) }
$remoteOf = @{}          # 마켓플레이스 이름 → GitHub 의 최신 commit 번호. 동기화에 전달한다
$updates = [System.Collections.ArrayList]::new()   # 동기화 단계 11 이 업데이트할 다른 마켓플레이스
$records = @{}           # 동기화 단계 11 이 상태 파일에 적을 값. 빈 값이면 그 줄을 삭제한다
$script:NetMs = 0        # 훅 자체의 실행 시간에 포함하지 않는 네트워크 시간

# 자동 실행 세션(claude -p, SDK)은 끝날 때 백그라운드 훅을 중단한다. 업데이트 도중에 끊기지 않게 시작하지 않는다.
if ($UpdateOnly -and "$env:CLAUDE_CODE_ENTRYPOINT".StartsWith('sdk-', [StringComparison]::Ordinal)) { exit 0 }

try {
    $userHome = $env:USERPROFILE
    if ([string]::IsNullOrEmpty($userHome)) { exit 0 }   # 윈도우가 아니면 종료한다
    $root = $env:CLAUDE_PLUGIN_ROOT
    if ([string]::IsNullOrEmpty($root)) { exit 0 }

    $cfg     = Join-PathText $userHome '.claude'
    $plugins = Join-PathText $cfg 'plugins'
    # 전역 CLAUDE.md 판정 함수(동기화와 삭제 스크립트가 같은 파일을 쓴다)와 지운 원문을 모아 두는 폴더.
    # 폴더 확인은 Send-Hook 이 한다. Send-Hook 을 거치는 종료 경로(고칠 것이 없는 세션, 동기화 단계 생략, 동기화 호출 전후)에서는 모두 처리 지시가 나간다. 목록을 읽을 수 없어 끝나는 경로와 오류로 끝나는 경로는 훅 출력을 내지 않으므로 지시도 나가지 않는다.
    $moveDir  = Join-PathText (Join-PathText $cfg 'global-memory') '_옮길내용'
    $rulesLib = Join-PathText $root 'scripts\claude-md-rules.ps1'
    $script:Budget.Files++
    $hasRules = Test-Exists $rulesLib
    if ($hasRules) { . $rulesLib }

    $manifest = Read-Json (Join-PathText $root 'manifest.json')
    if ($null -eq $manifest) { exit 0 }   # 목록을 읽을 수 없으면 아무 말도 하지 않는다

    # 읽을 수 있는 것과 형식이 맞는 것은 다르다. 항목이 빠진 목록으로 판정하면 그 질문만
    # 조용히 사라져, 목록과 다른 PC 를 정상으로 본다. 동기화는 이때 멈추고 알리지만, 이 훅은
    # 세션을 어지럽히지 않도록 기록만 남기고 종료한다.
    foreach ($k in @('marketplaces', 'required', 'suggested', 'retiredPlugins',
                     'retiredMarketplaces', 'retiredSkills', 'retiredHooks', 'defaultModel', 'minNodeVersion')) {
        if ($null -eq $manifest.PSObject.Properties[$k]) { throw "목록에 항목 없음: $k ($root\manifest.json)" }
    }

    $settings  = Read-Json (Join-PathText $cfg     'settings.json')
    $installed = Read-Json (Join-PathText $plugins 'installed_plugins.json')
    $known     = Read-Json (Join-PathText $plugins 'known_marketplaces.json')
    $kwState = Read-KwState (Join-PathText $cfg 'kw-control-tower.state')

    $enabled     = Get-Prop $settings  'enabledPlugins'
    $installedOf = Get-Prop $installed 'plugins'

    # 질문 19 의 GitHub 확인을 먼저 시작만 해 둔다. 아래 점검을 하는 동안 모든 저장소를 동시에 확인한다.
    $knownRoot = Get-Prop $known 'marketplaces'; if ($null -eq $knownRoot) { $knownRoot = $known }
    $script:Budget.Files++
    . (Join-PathText $root 'scripts\plugin-updates.ps1')
    $oursNames = @($manifest.marketplaces | Where-Object { (Get-Prop $_ 'ours') -eq $true } | ForEach-Object { Get-Prop $_ 'name' }) +
        @($manifest.retiredMarketplaces | ForEach-Object { Get-Prop $_ 'name' })
    $targets = @(Get-UpdateTargets $settings $knownRoot $installedOf $oursNames)
    foreach ($t in $targets) { $t.Check = Start-RemoteCheck $t }
    $checkUntil = [datetime]::UtcNow.AddSeconds(5)

    # --- 질문 1과 2. 필수 플러그인이 설치되어 있나, 활성화되어 있나 --------
    # 두 질문은 답이 있는 파일도, 고치는 명령도 다르다. install 은 사용자가 비활성화한 것을
    # true 로 덮으므로 설치된 것에는 쓰지 않는다.
    $missing  = [System.Collections.ArrayList]::new()
    $disabled = [System.Collections.ArrayList]::new()

    foreach ($id in @($manifest.required)) {
        $entry = Get-Prop $installedOf $id
        $onDisk = $false
        if ($null -ne $entry) {
            foreach ($scope in @($entry)) {
                $p = Get-Prop $scope 'installPath'
                if ($p -and (Test-Exists $p)) { $onDisk = $true }
            }
        }
        if (-not $onDisk) { [void]$missing.Add($id); continue }

        $state = Get-Prop $enabled $id
        if ($state -ne $true) { [void]$disabled.Add($id) }
    }

    if ($missing.Count -gt 0) {
        Add-Note 2 "필수 플러그인이 설치되어 있지 않습니다: $($missing -join ', ')"
    }
    if ($disabled.Count -gt 0) {
        Add-Note 2 "필수 플러그인이 비활성화되어 있습니다: $($disabled -join ', ')"
    }

    # --- 질문 3. 폐기한 플러그인이 남았나 ----------------------------------
    $staleP = [System.Collections.ArrayList]::new()
    foreach ($p in @($manifest.retiredPlugins)) {
        $id = Get-Prop $p 'id'
        if (-not $id) { continue }
        if ((Get-Prop $installedOf $id) -or ($null -ne (Get-Prop $enabled $id))) { [void]$staleP.Add($id) }
    }
    if ($staleP.Count -gt 0) {
        Add-Note 3 "더 이상 쓰지 않는 플러그인이 남아 있습니다: $($staleP -join ', ')"
    }

    # --- 질문 4. 폐기한 마켓플레이스가 남았나 -----------------------------
    $staleM = [System.Collections.ArrayList]::new()
    foreach ($mk in @($manifest.retiredMarketplaces)) {
        $name = Get-Prop $mk 'name'
        if (-not $name) { continue }
        $m = Test-Marketplace $settings $known $name
        if ($m.InSettings -or $m.InKnown) { [void]$staleM.Add($name) }
    }
    if ($staleM.Count -gt 0) {
        Add-Note 3 "더 이상 쓰지 않는 마켓플레이스가 남아 있습니다: $($staleM -join ', ')"
    }

    # --- 질문 5. 우리 마켓플레이스의 자동 업데이트가 2곳 모두 활성화되어 있나 ---
    # 두 파일은 서로 값을 주고받지 않는다. 그래서 2곳 모두 본다.
    $offAuto = [System.Collections.ArrayList]::new()
    foreach ($mk in @($manifest.marketplaces)) {
        if ((Get-Prop $mk 'ours') -ne $true) { continue }   # 외부 마켓플레이스는 검사하지 않는다
        $name = Get-Prop $mk 'name'
        $m = Test-Marketplace $settings $known $name
        if (-not ($m.InSettings -or $m.InKnown)) { [void]$offAuto.Add("$name (등록 없음)"); continue }
        $a = Get-Prop $m.Settings 'autoUpdate'
        $b = Get-Prop $m.Known    'autoUpdate'
        if (($a -ne $true) -or ($b -ne $true)) { [void]$offAuto.Add($name) }
    }
    if ($offAuto.Count -gt 0) {
        Add-Note 1 "자동 업데이트가 비활성화되어 있습니다: $($offAuto -join ', ')"
    }

    # --- 질문 6. 파이썬 라이브러리 목록이 바뀌었나 -------------------------
    # 제한 시간 안에서 이 PC 를 직접 읽을 수 없는 것은 이것 하나뿐이라 확인값으로 비교한다.
    # 확인값을 계산하는 대상은 파일이다. JSON 의 하위 트리로 계산하면 프로그램마다 값이 달라진다.
    $reqFile   = Join-PathText $root 'requirements.txt'
    $script:Budget.Files++
    if (Test-Exists $reqFile) {
        $now = Get-CheapHash $reqFile
        $was = $kwState['requirements']
        if ($now -ne $was) {
            Add-Note 4 '파이썬 라이브러리 목록이 이 PC에 마지막으로 동기화한 것과 다릅니다.'
        }
    }

    # --- 질문 7. PYTHONUTF8 이 설정되었나 ------------------------------------
    # 사용자가 일부러 0 으로 둔 것은 그대로 두는 것이 맞으므로 그때는 말하지 않는다.
    $script:Budget.Registry++
    $utf8 = [Environment]::GetEnvironmentVariable('PYTHONUTF8', 'User')
    if ($null -eq $utf8) {
        Add-Note 5 'PYTHONUTF8 이 설정되어 있지 않습니다. 한글이 깨질 수 있습니다.'
    }

    # --- 질문 8. CLAUDE.md 의 사내 지침이 템플릿과 같나 ---------------------
    # 버전이나 확인값이 아니라 글자를 비교한다. 줄바꿈 차이는 다름이 아니므로 통일한 뒤에
    # 비교한다.
    $tpl = Join-PathText $root 'templates\claude-md-ko.md'
    $mem = Join-PathText $cfg 'CLAUDE.md'
    $script:Budget.Files += 2
    $u8 = $script:U8
    # 블록은 kw-ax 의 복사본을 @import 로 불러온다. 복사본이 없으면 @import 가 알리지 않고
    # 아무것도 불러오지 않으며, 낡으면 이전 사내 지침을 불러온다. CLAUDE.md 만 보아서는 둘 다
    # 드러나지 않는다. 동기화가 Get-AxCopies 의 파일을 복사하므로 여기서도 같은 파일을 대조한다.
    $memText = if (Test-Exists $mem) { [System.IO.File]::ReadAllText($mem, $u8) } else { '' }
    if (Test-Exists $tpl) {
        $stale = [System.Collections.ArrayList]::new()
        $tplDir = [System.IO.Path]::GetDirectoryName($tpl)
        foreach ($name in @(Get-AxCopies)) {
            $src  = Join-PathText $tplDir $name
            $copy = Join-PathText (Join-PathText $cfg 'kw-ax') $name
            $script:Budget.Files += 2
            if (-not (Test-Exists $src)) { continue }
            if (-not (Test-Exists $copy) -or
                ([System.IO.File]::ReadAllText($copy, $u8) -ne [System.IO.File]::ReadAllText($src, $u8))) {
                [void]$stale.Add($name)
            }
        }
        if ($stale.Count -gt 0) {
            Add-Note 6 "CLAUDE.md 가 불러오는 사내 지침 복사본이 없거나 배포된 것과 다릅니다: $($stale -join ', ')"
        }
    }
    if ((Test-Exists $tpl) -and (Test-Exists $mem)) {
        $now   = $memText
        $block = Get-AxBlock
        $re    = Get-BlockPattern 'AX'
        $found = [regex]::Match($now, $re)
        $norm  = { param($t) ($t -replace "`r`n", "`n").Trim() }
        $howMany = @([regex]::Matches($now, $re)).Count
        if (-not $found.Success) {
            Add-Note 6 'CLAUDE.md 에 AX 블록이 없습니다.'
        } elseif ($howMany -gt 1) {
            # 개수를 따로 세는 것은 위 정규식이 첫 블록만 찾기 때문이다. 개수를 보지
            # 않으면 같은 블록이 2개인 파일이 "이미 같다" 로 읽혀 조용히 남는다.
            Add-Note 6 "CLAUDE.md 에 AX 블록이 $howMany 개 있습니다."
        } elseif ((& $norm $found.Value) -ne (& $norm $block)) {
            Add-Note 6 'CLAUDE.md 의 AX 블록이 배포된 것과 다릅니다.'
        }
    }
    # 같은 질문에서 전역 메모리도 확인한다. 위에서 읽은 $memText 를 다시 읽지 않는다.
    # 블록 밖 원문은 동기화가 지우고 클로드가 전역 메모리로 옮긴다. 목차 파일이 지워지면 @import 가
    # 알리지 않고 아무것도 불러오지 않으므로 목차 파일도 본다.
    if ($hasRules -and (Test-Exists $mem)) {
        if (@((Get-ClaudeMdVerdict $memText).Removed).Count -gt 0) {
            Add-Note 6 'CLAUDE.md 에 블록 밖 원문이 있습니다.'
        }
        $gmRe = Get-BlockPattern 'global-memory'
        if (@([regex]::Matches($memText, $gmRe)).Count -ne 1) {
            Add-Note 6 'CLAUDE.md 에 전역 메모리 블록이 없거나 여러 개입니다.'
        }
        $script:Budget.Files++
        if (-not (Test-Exists (Join-PathText (Join-PathText $cfg 'global-memory') 'MEMORY.md'))) {
            Add-Note 6 '전역 메모리 목차가 없습니다.'
        }
    }

    # --- 질문 9와 10. 폐기한 스킬과 훅이 남았나 ----------------------------
    $staleS = [System.Collections.ArrayList]::new()
    foreach ($s in @($manifest.retiredSkills)) {
        $name = Get-Prop $s 'name'
        if (-not $name) { continue }
        if (Test-Exists (Join-PathText (Join-PathText $cfg 'skills') $name)) { [void]$staleS.Add($name) }
    }
    if ($staleS.Count -gt 0) {
        Add-Note 7 "이전에 복사해 둔 스킬 가운데 더 이상 쓰지 않는 것이 남아 있습니다: $($staleS -join ', ')"
    }

    # 훅 연결은 파일 이름이 아니라 경로로 구분한다. 이 플러그인이 등록하는 훅의 파일 이름이
    # 이전 것과 같아서, 이름만 보면 자기 연결을 폐기한 연결로 오인한다.
    $staleH = [System.Collections.ArrayList]::new()
    $hookBlob = ''
    # 대조할 것이 없으면 ConvertTo-Json 을 호출하지 않는다. 호출하면 그 모듈을 불러오느라 세션 시작이 느려진다.
    $hooksVal = Get-Prop $settings 'hooks'
    if ($null -ne $hooksVal -and @($manifest.retiredHooks).Count -gt 0) {
        try { $hookBlob = ($hooksVal | ConvertTo-Json -Depth 20 -Compress) } catch { $hookBlob = '' }
    }
    foreach ($h in @($manifest.retiredHooks)) {
        $file = Get-Prop $h 'file'
        $pathBit = Get-Prop $h 'pathContains'
        if ($file -and $pathBit -and $hookBlob -and $hookBlob.Contains($file) -and $hookBlob.Contains($pathBit)) {
            [void]$staleH.Add($file)
        }
    }
    if ($staleH.Count -gt 0) {
        Add-Note 7 "더 이상 쓰지 않는 훅 연결이 남아 있습니다: $($staleH -join ', ')"
    }

    # --- 질문 11. 우리 마켓플레이스의 설치된 플러그인이 릴리즈된 버전인가 ---
    # 자동 업데이트가 활성화되어 있어도 업데이트되지 않을 수 있어 직접 확인한다.
    # 외부 마켓플레이스는 보지 않는다. 외부의 것을 언제 업데이트할지는 사용자가 정한다.
    #
    # 3가지를 본다. 등록이 목록의 ref(release_AX)를 받는지, 내려받은 마켓플레이스가 GitHub 의 release_AX 최신
    # commit 인지, 설치된 버전이 내려받은 마켓플레이스에 적힌 버전보다 낮은지다. commit 번호는 폴더를
    # 업데이트할지 정할 때만 쓰고, 플러그인을 업데이트할지는 버전으로만 정한다. 근거는
    # docs/superpowers/specs/2026-12-08-version-release-design.md 에 있다.
    #
    # 업데이트하지 못했어도 세션마다 동기화를 다시 호출한다(2026-10-12 사용자 결정). 일시적인 실패로
    # 업데이트가 멈추지 않게 하기 위해서다. 다만 그날 3번 실패했거나 제한 시간에 막혔으면 동기화가
    # updateFails 에 날짜와 횟수를 적고, 점검은 그날 업데이트를 건너뛴다. 날짜가 바뀌면 다시 시도한다.
    $fDay, $fN = "$($kwState['updateFails'])" -split ';'
    $heldToday = ($fDay -eq [datetime]::Now.ToString('yyyy-MM-dd')) -and ([int]$fN -ge 3)
    foreach ($mk in @($manifest.marketplaces)) {
        if ((Get-Prop $mk 'ours') -ne $true) { continue }
        $mkName = Get-Prop $mk 'name'
        if (-not $mkName) { continue }
        $wantRef = "$(Get-Prop $mk 'ref')"
        $mkDir = Join-PathText (Join-PathText $plugins 'marketplaces') $mkName
        $m = Test-Marketplace $settings $known $mkName

        # 등록이 없는 파일은 마켓플레이스 등록을 보는 질문이 다룬다.
        $refLate = $false
        $regLate = $false   # 폴더가 아니라 등록 파일이 다른 브랜치를 가리킨다
        $takesRef = $false
        foreach ($reg in @($m.Known, $m.Settings)) {
            if ($wantRef -and (Test-TakesRef $reg)) {
                $takesRef = $true
                if ("$(Get-Prop (Get-Prop $reg 'source') 'ref')" -ne $wantRef) { $refLate = $true; $regLate = $true }
            }
        }
        # 등록 파일만 바뀌고 폴더가 이전 브랜치에 남은 PC 도 다시 바꾸게 한다. 동기화는 폴더가 그 브랜치가 아니면
        # 플러그인을 업데이트하지 않으므로, 여기서 놓치면 업데이트가 알림 없이 멈춘다.
        $headFile = Join-PathText $mkDir '.git\HEAD'
        if ($takesRef -and -not $refLate) {
            $script:Budget.Files++
            if ((Test-Exists $headFile) -and [System.IO.File]::ReadAllText($headFile, $script:U8).Trim() -ne "ref: refs/heads/$wantRef") { $refLate = $true }
        }

        # 등록을 아직 바꾸지 않은 PC 의 폴더는 다른 브랜치라 비교할 수 없다. 등록을 바꾸면 폴더도 함께 바뀐다.
        $cloneLate = $false
        if ($regLate -or -not $refLate) {
            $src = Get-Prop $m.Known 'source'
            if ($null -eq $src) { $src = Get-Prop $m.Settings 'source' }
            $url = Get-RemoteUrl $src
            $remote = $null
            if ($url) {
                $sw.Stop()
                $net = [System.Diagnostics.Stopwatch]::StartNew()
                $remote = Get-RemoteHead $url $wantRef
                $script:NetMs += $net.ElapsedMilliseconds
                $sw.Start()
            }
            # 그 브랜치가 GitHub 에 아직 없거나 읽지 못했으면 등록을 바꿀 수 없다. 없는 브랜치를 적으면 업데이트가 멈추므로
            # 그대로 두고, 확인되는 세션에 바꾼다.
            if ($regLate -and -not $remote) { continue }
            if ($remote -and -not $regLate) {
                $remoteOf[$mkName] = $remote
                $head = Get-MarketplaceHead $mkDir
                $cloneLate = (-not $head) -or (-not $remote.StartsWith($head) -and -not $head.StartsWith($remote))
            }
        }

        $late = [System.Collections.ArrayList]::new()
        $released = if ($null -ne $installedOf) { Get-ReleasedVersion $mkDir } else { $null }
        if ($released) {
            foreach ($pluginId in @($installedOf.PSObject.Properties.Name)) {
                if (-not $pluginId.EndsWith("@$mkName")) { continue }
                foreach ($scope in @(Get-Prop $installedOf $pluginId)) {
                    # 프로젝트 범위로 설치한 것은 그 프로젝트의 몫이라 사용자 범위만 업데이트한다.
                    if (@($null, 'user') -notcontains (Get-Prop $scope 'scope')) { continue }
                    $ver = "$(Get-Prop $scope 'version')"
                    if (Test-OlderVersion $ver $released) {
                        [void]$late.Add(@{ Id = $pluginId; Ver = $ver })
                        break
                    }
                }
            }
        }

        if ($heldToday) {
            if ($late.Count -gt 0) {
                $old = Get-OldVersionText @($late | ForEach-Object { $_.Ver })
                $names = @($late | ForEach-Object { $_.Id.Substring(0, $_.Id.IndexOf('@')) }) -join ', '
                [void]$heldSay.Add("  - kw-control-tower : $old → $released 업데이트에 실패했습니다: $names")
            }
            if ($cloneLate -or $refLate) { [void]$heldSay.Add('  - kw-control-tower : GitHub 에 새 릴리즈가 있지만 받지 못했습니다.') }
            if ($late.Count -gt 0 -or $cloneLate -or $refLate) {
                [void]$heldSay.Add('  지금 업데이트하려면 아래를 실행해 주십시오.')
                [void]$heldSay.Add("      claude plugin marketplace update $mkName")
                foreach ($l in $late) { [void]$heldSay.Add("      claude plugin update $($l.Id) --scope user") }
            }
            continue
        }
        if ($refLate) { Add-Note @(1, 2) "마켓플레이스 등록이 release_AX 를 받지 않습니다: $mkName" -Update }
        if ($cloneLate) { Add-Note @(1, 2) '내려받은 마켓플레이스가 GitHub 의 release_AX 와 다릅니다.' -Update }
        if ($late.Count -gt 0) { Add-Note 2 "설치된 플러그인이 릴리즈된 버전이 아닙니다: $(@($late | ForEach-Object { $_.Id }) -join ', ')" -Update }
    }
    # --- 질문 12. 내려받은 마켓플레이스를 오래 업데이트하지 않았나 -----------
    # 최신 commit 을 확인할 수 없는 PC 에서는 내려받은 마켓플레이스가 낡았는지 알 수 없으므로
    # 마지막으로 업데이트한 시각을 본다. 동기화가 업데이트할 때마다 그 시각을 적으므로, 코드
    # 저장소에 새 commit 이 없어 내려받은 마켓플레이스가 바뀌지 않을 때에도 이 질문이
    # 되풀이되지 않는다.
    $refreshed = $kwState['refreshed']
    $stale = $true
    if ($refreshed) {
        try { $stale = ([datetime]::Parse($refreshed) -lt [datetime]::Now.AddDays(-14)) } catch { $stale = $true }
    }
    if ($stale -and -not $heldToday) {
        Add-Note 1 '내려받은 마켓플레이스를 14일 넘게 업데이트하지 않았습니다.'
    }

    # --- 질문 13. 사내 GitHub 로그인이 되어 있나 ---------------------------
    # 화면에 알리지 않고 클로드에게만 전달한다(2026-12-14 사용자 결정). kw-plugins 는 공개 코드 저장소라 설치와
    # 업데이트에 로그인이 필요 없고, 코드를 올리거나 비공개 코드 저장소를 받을 때만 필요하다.
    #
    # 파일로 알 수 있는 것은 "로그인한 적 있다" 까지다. 토큰이 만료되거나 취소되어도 파일은
    # 남는다. 그것까지 확인하려면 gh 를 실행하고 네트워크에 나가야 한다.
    $script:Budget.Files++
    $ghHosts = Join-PathText (Join-PathText $env:APPDATA 'GitHub CLI') 'hosts.yml'
    $loggedIn = $false
    if (Test-Exists $ghHosts) {
        foreach ($line in [System.IO.File]::ReadAllLines($ghHosts, $script:U8)) {
            if ($line -match '^\s*github\.com\s*:') { $loggedIn = $true; break }
        }
    }
    # 클로드가 대신 실행하면 gh 가 브라우저를 열지 않으므로 코드 입력 페이지를 start 로 먼저
    # 연다. 두 명령을 ; 로 이었으므로 cmd 에서는 동작하지 않는다. 근거는 설계 문서의 「로그인
    # 명령은 코드 입력 페이지를 먼저 연다」에 있다. user:email 은 git 명의를 GitHub 계정의
    # 메일로 맞추는 데 쓰며 기본 로그인에는 없다.
    # 명의 스크립트(git-identity.ps1)에도 같은 명령이 있다. 글자 그대로 같아야 한다.
    $loginCommand = 'start https://github.com/login/device; gh auth login --web --git-protocol https --skip-ssh-key --clipboard --scopes user:email'

    # --- 질문 14. git 명의를 사용자가 확인했나 -----------------------------
    # 명의가 비어 있으면 클로드가 대화 맥락에 있는 클로드 계정 메일로 채워, 직원의 체크포인트가
    # 다른 사람의 이름으로 올라간다(이슈 #28). 비어 있는지만 보면 이미 다른 사람의 메일이 적힌
    # PC 를 정상으로 보므로, 지금 메일이 사용자가 승인한 메일과 같은지를 본다. 승인은 명의
    # 스크립트가 같은 파일에 적는다.
    #
    # 이것도 $asks 로 간다. 무엇이 본인 메일인지는 사용자가 승인해야 하므로 동기화가 대신할 수
    # 없다. 로그인 전에는 GitHub 에서 메일을 읽을 수 없으므로 화면 안내를 내지 않고,
    # 로그인이 필요한 작업을 할 때 클로드가 로그인 뒤에 이어 간다. ~/.gitconfig 를 읽는 것은 2026-10-02 사용자 승인이다.
    $gitId = Read-GitIdentity (Join-PathText $userHome '.gitconfig')
    $idOk = $gitId.Name -and $gitId.Email -and ($gitId.Approved -eq $gitId.Email)
    # 로그인과 메일 읽기 권한 추가는 사람이 브라우저에서 승인할 때까지 끝나지 않아, 도구의 기본
    # 제한 시간 2분으로는 끊긴다. 이미 로그인한 직원은 모두 처음 한 번 권한을 추가하므로 명의 안내에도
    # 같은 지시를 붙인다(PR #42 리뷰).
    $browserHint = "먼저 '열리는 브라우저 페이지에 Ctrl+V 로 코드를 붙여 넣고 승인하십시오'라고 본문에 알리고, 제한 시간을 10분으로 두고 실행하라."
    # 훅은 모두 -ExecutionPolicy Bypass 로 실행된다. 명의 스크립트는 클로드의 터미널에서 따로 실행되어
    # 그것을 물려받지 않으므로 같은 옵션을 적는다(PR #42 리뷰).
    $idScript = Join-PathText ([System.IO.Path]::GetDirectoryName($PSScriptRoot)) 'scripts\git-identity.ps1'
    $idHint = "git 명의는 pwsh -NoProfile -ExecutionPolicy Bypass -File `"$idScript`" 로 제안을 받아 지금 값과 제안 값을 본문에 보이고, " +
              '사용자가 승인한 뒤에만 같은 스크립트를 -Apply -Name -Email 로 실행하라. 대화 맥락에 있는 이름이나 메일로 채우지 말라. ' +
              "스크립트가 메일 읽기 권한을 추가하는 명령을 알리면 그 명령을 실행할 때도 $browserHint"
    # 월요일이 아닌 날 명의가 비어 있으면 화면 안내 대신 클로드에게만 주는 보호 규칙. Send-Hook 이
    # "사용자에게 먼저 언급하지 말고 해당하는 작업을 할 때만 지켜라" 는 머리말을 붙이므로 규칙 내용만 적는다.
    $idQuietRule = "git 명의가 비어 있다. git commit 을 실행하려는데 명의가 필요하면 대화 맥락에 있는 이름이나 메일로 채우지 말고, " +
                   "pwsh -NoProfile -ExecutionPolicy Bypass -File `"$idScript`" 로 제안을 받아 사용자가 승인한 뒤에 적용하라."

    if (-not $loggedIn) {
        $hint = 'GitHub 에 로그인되어 있지 않다. 플러그인 설치와 업데이트에는 로그인이 필요 없으니 로그인하라고 하지 마라. ' +
                "코드를 GitHub 에 올리거나 비공개 코드 저장소를 받을 때만 로그인을 안내하라. 명령은 $loginCommand 이다. 대신 실행할 때는 $browserHint"
        if (-not $idOk) { $hint += " 로그인이 끝나면 git 명의 확인으로 이어 가라. $idHint" }
        Add-QuietRule $hint
        if (-not $gitId.Name -or -not $gitId.Email) { Add-QuietRule $idQuietRule }
    } elseif (-not $idOk -and [datetime]::Now.DayOfWeek -eq [DayOfWeek]::Monday) {
        # 월요일에만 안내한다. 근거와 부작용은 설계 문서 「명의 안내는 월요일에만 낸다」에 있다.
        $text = if ($gitId.Email) { "git 명의를 아직 확인하지 않았습니다(user.email: $($gitId.Email))." }
                else { 'git 명의(user.name · user.email)가 비어 있습니다.' }
        Add-Ask "$text 클로드에게 「git 명의 맞춰 줘」라고 하십시오." $idHint
    } elseif (-not $gitId.Name -or -not $gitId.Email) {
        # 명의가 적혀 있으면 git commit 이 그대로 성공해 클로드가 명의를 채울 일이 없으므로 비었을 때만 준다.
        Add-QuietRule $idQuietRule
    }

    # --- 질문 15. 전역 설정에 outputStyle 항목이 있나 ------------------------
    # 항목이 없을 때만 목록과 다르다고 본다. 값이 무엇이든 항목이 있으면 사용자가 정한 것이라 말하지 않는다.
    # "default" 로 바꾼 사람에게 매 세션 Concise 를 다시 넣지 않기 위해서다(2026-10-12 사용자 결정).
    # settings.json 이 없으면 고칠 대상이 없으므로 말하지 않는다. 이미 읽은 파일이라 읽는 파일 수가 늘지 않는다.
    if ($null -ne $settings -and $null -eq $settings.PSObject.Properties['outputStyle']) {
        Add-Note 8 '전역 설정에 outputStyle 이 없습니다.'
    }

    # --- 질문 16. 마켓플레이스 교체에 실패해 남은 폴더가 있나 ---------------
    # 클로드 코드가 마켓플레이스를 교체하다 실패하면 <이름>.bak 이나 <이름>..clone 폴더가 남고, 남은 .bak 은
    # 다음 교체를 멈춘다. 마켓플레이스를 구분하지 않고 본다(2026-10-12 사용자 결정). 10분 안에 바뀐 폴더는
    # 다른 창이 교체 중일 수 있어 세지 않는다. 동기화 단계 1 이 같은 기준으로 삭제한다.
    $script:Budget.Files++
    $mkRoot = Join-PathText $plugins 'marketplaces'
    $mkNames = @(if ($null -ne $known) { $known.PSObject.Properties.Name })
    $leftover = @(if ([System.IO.Directory]::Exists($mkRoot)) {
        # 이전 Get-ChildItem -ErrorAction SilentlyContinue 처럼 폴더를 읽지 못하면 남은 폴더 0개로 본다.
        try {
            foreach ($dir in [System.IO.DirectoryInfo]::new($mkRoot).EnumerateDirectories()) {
                if (($dir.Name -match '(\.bak|\.\.clone)$') -and ($mkNames -notcontains $dir.Name) -and
                    (([datetime]::Now - $dir.LastWriteTime).TotalMinutes -ge 10)) { $dir }
            }
        } catch { }
    })
    if ($leftover.Count -gt 0) {
        Add-Note 1 "마켓플레이스 교체에 실패해 남은 폴더가 있습니다: $(($leftover | ForEach-Object Name) -join ', ')"
    }

    # --- 질문 17. 전역 설정에 기본 모델이 있고, 이전 모델 허용 목록이 남아 있지 않나 ---
    # 질문 15 와 같이 model 항목이 없을 때만 목록과 다르다고 본다. 항목이 있으면 사용자가 정한 것이다.
    # 이전 버전의 동기화가 적은 모델 허용 목록(opus, sonnet, haiku)이 남아 있으면 단계 9 가 제거한다.
    # 모델 제한을 없앴기 때문이다(2026-11-13 사용자 결정). 사용자가 직접 적은 다른 값은 말하지 않는다.
    # settings.json 이 없으면 고칠 대상이 없으므로 말하지 않는다. 이미 읽은 파일이라 읽는 파일 수가 늘지 않는다.
    if ($null -ne $settings) {
        if ($null -eq $settings.PSObject.Properties['model']) { Add-Note 9 '전역 설정에 기본 모델(model)이 없습니다.' }
        if ((@(Get-Prop $settings 'availableModels') -join ',') -ceq 'opus,sonnet,haiku') { Add-Note 9 '전역 설정에 이전 모델 허용 목록이 남아 있습니다.' }
    }

    # --- 질문 18. Node.js 가 목록의 minNodeVersion 보다 낮은가 ----------------
    # winget 이 설치한 Node.js 이면 동기화 단계 10 이 winget 을 별도 프로그램으로 띄운다. 단계 10 은 기다리지 않으므로
    # 내려받기와 관리자 승인이 훅의 제한 시간 90초를 넘겨도 된다(2026-10-29 사용자 결정). 단계 10 이 오늘 이미 띄웠으면
    # 상태 파일의 nodeUpdate 가 오늘 날짜이므로 알리지 않는다. 실행 중인 winget 을 다시 띄우지 않기 위해서다.
    #
    # node 를 실행하지 않고 node.exe 파일의 버전 정보를 읽는다. node --version 은 이 PC 에서 93밀리초라
    # 고르지 않았다. 읽는 파일이 하나 늘어나는 것은 2026-10-29 사용자 승인이다.
    # Get-Command 는 쓰지 않는다. node 가 없으면 모듈까지 찾느라 이 PC 에서 첫 호출이 1.8초, 이후 150밀리초였다.
    # PATH 의 폴더를 차례로 보는 것은 있든 없든 20밀리초 안이었다. Join-Path 는 없는 드라이브에서 오류를 내므로 문자열로 잇는다.
    $script:Budget.Files++
    $nodeExe = $null
    foreach ($d in ($env:PATH -split ';')) {
        if ($d -and [System.IO.File]::Exists($d.TrimEnd('\') + '\node.exe')) { $nodeExe = $d.TrimEnd('\') + '\node.exe'; break }
    }
    if ($nodeExe) {
        # 제품 이름이 Node.js 인 파일만 판정한다. Volta·Scoop 의 대리 실행 파일도 이름이 node.exe 이지만
        # 버전 정보는 자기 것이라, 판정하면 사용자가 없앨 수 없는 잘못된 알림이 세션마다 나온다.
        $fv = [System.Diagnostics.FileVersionInfo]::GetVersionInfo($nodeExe)
        $nodeVer = [version]::new($fv.FileMajorPart, $fv.FileMinorPart, $fv.FileBuildPart)
        $minNode = $manifest.minNodeVersion
        if ($fv.ProductName -eq 'Node.js' -and $nodeVer -lt [version]$minNode) {
            # winget 은 자기가 설치한 위치(%ProgramFiles%\nodejs)의 Node.js 만 업데이트한다. 다른 곳의 node 에
            # 실행하면 그 폴더에 두 번째 Node.js 를 설치하고 PATH 의 node 는 그대로 낮다. 이전 nvm-windows 는 그
            # 폴더를 링크로 만들어 두므로 링크이면 winget 이 설치한 것으로 보지 않는다.
            $msiDir = "$env:ProgramFiles\nodejs"
            $byWinget = ($nodeExe -eq "$msiDir\node.exe") -and
                -not ([System.IO.File]::GetAttributes($msiDir) -band [System.IO.FileAttributes]::ReparsePoint)
            if ($byWinget) {
                if ($kwState['nodeUpdate'] -ne [datetime]::Now.ToString('yyyy-MM-dd')) {
                    Add-Note 10 "Node.js $nodeVer 이 기준 $minNode 보다 낮습니다."
                }
            } else {
                Add-Ask "Node.js $nodeVer($nodeExe) 이 기준 $minNode 보다 낮습니다. 이 Node.js 를 설치한 도구로 업데이트하십시오." `
                    'winget 으로 설치하지 마라. 두 번째 Node.js 가 생기고 PATH 의 node 는 그대로 낮다. NVM_HOME 환경 변수가 있으면 nvm install lts 와 nvm use lts 를 제안하고, 없으면 그 node 를 무엇으로 설치했는지 사용자에게 물어라.'
            }
        }
    }

    # --- 질문 19. 자동 업데이트가 켜진 다른 마켓플레이스에 새 commit 이 있나 ---
    # 클로드 코드의 자동 업데이트는 첫 메시지 뒤 최대 10분 안의 무작위 시각에 실행되고 실패해도 알리지 않는다. 그래서 같은
    # 명령을 동기화가 정해진 시점에 실행하고 결과를 확인한다(2026-12-14 사용자 결정). 업데이트를 마친 commit 번호를
    # 상태 파일의 synced-<이름> 에 적고 GitHub 와 비교한다. 폴더의 commit 번호만 보면 폴더는 새것인데 플러그인 업데이트에
    # 실패한 PC 를 놓친다. GitHub 를 5초 안에 읽지 못하면 다음 세션에 다시 확인한다.
    #
    # 확인하지 못한 첫 날짜와 마지막으로 알린 날짜는 상태 파일의 unchecked-<이름> 에 둔다. 훅은 파일을 고치지 않으므로 값이
    # 바뀌는 세션에만 동기화에 맡긴다. 7일 넘게 확인하지 못했거나 등록에 적힌 브랜치가 사라졌으면 하루에 한 번 알린다.
    $todayText = [datetime]::Now.ToString('yyyy-MM-dd')
    foreach ($t in $targets) {
        $sw.Stop()
        $net = [System.Diagnostics.Stopwatch]::StartNew()
        $refs = Wait-RemoteCheck $t.Check $checkUntil
        $script:NetMs += $net.ElapsedMilliseconds
        $sw.Start()
        $choice = Get-RemoteChoice $refs $t.Ref (Test-ReleaseRepo $t.Url (Get-Prop $manifest 'releaseBranchRepos'))
        $key = "unchecked-$($t.Name)"
        if ($null -eq $choice) {
            $since, $told = "$($kwState[$key])" -split ';'
            if (-not $since) { $since = $todayText }
            $names = @($t.Ids | ForEach-Object { $_.Substring(0, $_.LastIndexOf('@')) }) -join ', '
            $gone = $refs -and $t.Ref
            $long = try { [datetime]::ParseExact($since, 'yyyy-MM-dd', $null) -lt [datetime]::Today.AddDays(-7) } catch { $false }
            if (($gone -or $long) -and $told -ne $todayText -and -not $UpdateOnly) {
                $told = $todayText
                if ($gone) { Add-Ask "$names 의 마켓플레이스 등록에 적힌 브랜치 $($t.Ref) 가 GitHub 에 없어 새 버전을 확인하지 못했습니다. 플러그인 담당자에게 문의해 주십시오: $($t.Name)" }
                else { Add-Ask "$names 의 새 버전을 7일 넘게 확인하지 못했습니다. GitHub 접속과 로그인을 확인해 주십시오: $($t.Name)" }
            }
            if ($kwState[$key] -ne "$since;$told") { $records[$key] = "$since;$told" }
            continue
        }
        if ($kwState[$key]) { $records[$key] = '' }
        $switch = $choice.Ref -and (@($t.Refs | Where-Object { $_ -ne $choice.Ref }).Count -gt 0)
        $official = $script:OfficialMarketplaces -contains $t.Name
        if (-not $switch -and -not (Test-UpdateDue $kwState["synced-$($t.Name)"] $choice.Sha $official)) { continue }
        $day, $n, $failed = "$($kwState["fails-$($t.Name)"])" -split ';'
        # 사용자가 직접 업데이트했으면 보류하지 않는다. 동기화가 확인하고 실패 기록을 삭제한다.
        if ($day -eq $todayText -and [int]$n -ge 3 -and
            ($switch -or -not (Test-AllCurrent (Join-PathText (Join-PathText $plugins 'marketplaces') $t.Name) $installedOf $t.Ids $choice.Sha))) {
            foreach ($l in (Get-UpdateFailureLines $t ("$failed" -split ','))) { [void]$heldSay.Add($l) }
            continue
        }
        [void]$updates.Add(@{ Name = $t.Name; Ref = $choice.Ref; Sha = $choice.Sha; Switch = [bool]$switch; Ids = $t.Ids })
    }
    if ($updates.Count -gt 0) { Add-Note 11 "새 버전이 있는 마켓플레이스가 있습니다: $(($updates | ForEach-Object { $_.Name }) -join ', ')" -Update }
    elseif ($records.Count -gt 0) { Add-Note 11 '마켓플레이스를 확인한 기록을 바꿉니다.' -Update }
}
catch {
    # 사용자에게는 아무것도 표시하지 않고 종료한다. 세션 시작을 훅의 사정으로 어지럽히지 않는다.
    # 다만 기록은 남긴다. 조용한 실패는 버그를 숨긴다.
    # 덧붙여 적는다. 같은 오류가 반복되는지가 원인을 구분하는 단서다. 계속 실패하는 PC 에서
    # 파일이 커지지 않게 마지막 20줄만 남긴다.
    try {
        $log = Join-Path (Join-Path $env:USERPROFILE '.claude') 'kw-control-tower.error'
        $line = "$(Get-Date -Format o) $($_.Exception.GetType().Name): $($_.Exception.Message) @ $($_.InvocationInfo.ScriptLineNumber)"
        $keep = @()
        if (Test-Path -LiteralPath $log) { $keep = @(Get-Content -LiteralPath $log -Encoding UTF8) }
        $keep = @($keep + $line)
        if ($keep.Count -gt 20) { $keep = $keep[($keep.Count - 20)..($keep.Count - 1)] }
        $keep | Out-File -LiteralPath $log -Encoding UTF8
    } catch { }
    exit 0
}

$sw.Stop()

# 제한 시간을 넘겼으면 그 사실을 남긴다. 사용자가 고칠 것이 아니므로 알림에는 섞지 않는다.
#
# 덧붙이지 않고 덮어쓴다. 알고 싶은 것은 "요즘도 넘기는가"이고, 덧붙이면 PC 를 시작한 뒤 첫
# 실행마다 한 줄씩 계속 쌓인다. 디스크 캐시가 비어 있는 첫 세션은 제한 시간을 넘길 수 있다.
if ($sw.ElapsedMilliseconds -gt 200) {
    try {
        $over = Join-PathText (Join-PathText $env:USERPROFILE '.claude') 'kw-control-tower.slow'
        [System.IO.File]::WriteAllText($over,
            "$([datetime]::Now.ToString('o')) $($sw.ElapsedMilliseconds)ms files=$($script:Budget.Files) net=$($script:NetMs)ms`r`n",
            $script:U8)
    } catch { }
}

# --- 출력 -------------------------------------------------------------------
#
# 할 말을 모아 두었다가 끝에 훅 JSON 하나로 낸다. 그대로 출력하면 클로드의 맥락에만 전달되고
# 사용자 화면에는 보이지 않는다. systemMessage 는 사용자에게 표시하고, 같은 문장을
# additionalContext 로도 넣어 클로드가 첫 답에서 /reload-plugins 입력이나 직접 할 일을 전하게 한다.
# disciplined-coder 와 2026-09-25 에 이 형식으로 맞췄다.
$say = [System.Collections.ArrayList]::new()
$syncLog = $null   # 동기화를 호출했으면 그 진행 기록 파일. 클로드에게만 알린다.
# 플러그인이 바뀌었으면 모든 알림 뒤에 이 줄을 한 번만 낸다(2026-12-14 사용자 결정). 바뀌었는지는 동기화가 판정해
# $reloadMark 한 줄로 알린다. 화면에는 흰색 볼드체로, 밝은 테마에서는 검은색 볼드체로 낸다.
$reloadLine = '/reload-plugins 를 입력해 주십시오.'
$reloadMark = '@@reload-plugins@@'
$needReload = $false
function Get-JsonOption {
    # ConvertTo-Json 대신 System.Text.Json 으로 쓴다. 이유는 위 Join-PathText 의 주석과 같다.
    # 한글을 \uXXXX 로 바꾸지 않도록 완화된 이스케이프를 쓴다. ConvertTo-Json 도 한글을 그대로 쓴다.
    $opt = [System.Text.Json.JsonSerializerOptions]::new()
    $opt.Encoder = [System.Text.Encodings.Web.JavaScriptEncoder]::UnsafeRelaxedJsonEscaping
    return $opt
}
function Send-Hook {
    if ($UpdateOnly) {
        # 백그라운드 훅의 출력은 화면에 나오지 않고 다음 메시지 때 클로드에게만 전달된다. 새 버전을 설치했을 때만 내고,
        # 실패는 다음 새 세션이 알린다.
        $moved = @($say | Where-Object { $_ -match '^[^ ]+: (버전이 바뀌었습니다|새 버전으로 업데이트했습니다)\.' })
        if (-not $needReload -or $moved.Count -eq 0) { return }
        $out = @{ hookSpecificOutput = @{ hookEventName = 'SessionStart'; additionalContext =
            "플러그인이 업데이트되었다. 다음 답변 끝에 아래 줄을 그대로 붙이고 마지막 줄은 굵게 적어라. 한 번만 전하라.`n`n$(($moved + $reloadLine) -join "`n")" } }
        [System.Text.Json.JsonSerializer]::Serialize($out, [hashtable], (Get-JsonOption))
        return
    }
    # 전역 CLAUDE.md 에서 지운 원문을 클로드가 전역 메모리로 옮기게 하는 지시. 화면 알림과 따로 정하고
    # 사용자 화면(systemMessage)에는 넣지 않는다. 낼 말이 없는 세션에서도 나간다.
    # 자동 실행 세션(claude -p, SDK)에는 내지 않는다(2026-12-14 사용자 결정). 맡은 작업의 결과에 옮긴 내용이 섞인다.
    # 파일은 그대로 남아 다음 대화형 세션이 옮긴다. 값이 없거나 모르는 값이면 대화형으로 보고 낸다.
    $pending = @()
    if (-not "$env:CLAUDE_CODE_ENTRYPOINT".StartsWith('sdk-', [StringComparison]::Ordinal)) {
        try { $pending = Get-PendingMoves $moveDir ([datetime]::Now) } catch { }
    }
    if ($null -eq $pending) { $pending = @() }
    if ($say.Count -eq 0 -and -not $needReload -and $quietRules.Count -eq 0 -and $pending.Count -eq 0) { return }
    $ctx = @()
    $out = @{ hookSpecificOutput = @{ hookEventName = 'SessionStart' } }
    if ($say.Count -gt 0 -or $needReload) {
        $text = ($say -join "`n").TrimEnd()
        $out.systemMessage = $text
        if ($needReload) {
            $color = if ("$(Get-Prop $settings 'theme')".StartsWith('light')) { '1;30' } else { '1;97' }
            $out.systemMessage = "$text`n$([char]27)[${color}m$reloadLine$([char]27)[0m".TrimStart()
            $text = "$text`n$reloadLine".TrimStart()
        }
        $alert = $text + "`n`n이 알림을 사용자의 첫 요청에 답하기 전에 먼저 전하라."
        if ($needReload) { $alert += ' 클로드 코드를 다시 켜지 말고 입력창에 /reload-plugins 를 입력해 달라고 안내하라. 이 명령은 사용자만 실행할 수 있다.' }
        if ($text -match '(?m)^\s+claude plugin ') { $alert += ' 적힌 명령을 대신 실행할지 물어라.' }
        foreach ($hint in $askHints) { if ($hint) { $alert += " $hint" } }
        if ($syncLog) { $alert += " 동기화의 진행 기록은 $syncLog 에 있다." }
        $ctx += $alert
    }
    if ($quietRules.Count -gt 0) {
        $ctx += '다음 규칙은 사용자에게 먼저 언급하지 말고, 해당하는 작업을 할 때만 지켜라. ' + ($quietRules -join ' ')
    }
    if ($pending.Count -gt 0) {
        $ctx += '전역 CLAUDE.md 에서 지운 원문이 `{0}` 에 있다. 사용자의 첫 요청을 처리하기 전에 먼저 파일 이름 끝에 `.처리중` 을 붙여 다른 세션이 같은 파일을 처리하지 않게 하라. 이름을 바꾸지 못하면 다른 세션이 맡은 것이니 처리하지 마라. 파일을 읽고, 사내 지침(`kw-ax/claude-md-ko.md`), 전역 CLAUDE.md 의 다른 블록과 `@import` 줄이 불러오는 파일, 기존 전역 메모리와 같은 행동을 같은 방향으로 지시하는 내용만 버려라. 플러그인 지시와 다르거나 플러그인 지시에 예외를 두는 내용은 사용자의 결정이므로 남겨라. 나머지는 사내 지침의 전역 메모리 형식으로 저장하라. 지운 줄이 `@파일` 이면 연결만 지운 것이고 연결된 파일은 그대로 있다. 그 파일(상대 경로는 `~/.claude/` 기준)을 읽어 같은 기준으로 판단하고, 남길 내용이 있으면 파일 경로와 언제 열어야 하는지를 적은 전역 메모리 항목을 만들어라. 그 파일은 고치거나 지우지 마라. 끝나면 이름 끝을 `.done` 으로 바꿔라. 무엇을 옮겼는지, 무엇을 어떤 근거(파일과 행)로 버렸는지 사용자에게 표로 알려라.' -f ($pending -join ', ')
    }
    $out.hookSpecificOutput.additionalContext = $ctx -join "`n`n"
    [System.Text.Json.JsonSerializer]::Serialize($out, [hashtable], (Get-JsonOption))
}

# 다른 곳(클로드 코드의 자동 업데이트, disciplined-coder)이 업데이트한 플러그인은 알리지 않는다.
# 업데이트는 그것을 실행한 훅이 그 세션에서만 알린다(2026-09-29 사용자 결정). 알리면 disciplined-coder 가
# 이미 알린 업데이트를 다음 세션에 한 번 더 알리게 된다. 오늘 보류한 업데이트는 직접 실행할 명령이 있으므로
# 알린다. 첫 줄 형식은 disciplined-coder 와 2026-09-25 에 맞췄다.
if ($heldSay.Count -gt 0) {
    [void]$say.Add('kw-control-tower: 플러그인 버전 알림')
    [void]$say.Add('  오늘 업데이트가 막혀 다시 시도하지 않았습니다. 날짜가 바뀐 뒤 처음 시작하는 세션에서 다시 시도합니다.')
    foreach ($s in $heldSay) { [void]$say.Add($s) }
    [void]$say.Add('')
}

# 사용자가 직접 해야 하는 것을 먼저 말한다. 한 가지를 한 줄로 낸다. 직접 할 일은 동기화를
# 호출하는 이유가 아니므로 아래의 동기화와 무관하게 표시된다.
foreach ($a in $asks) { [void]$say.Add("KW 컨트롤 타워: $a") }
if ($asks.Count -gt 0 -and $notes.Count -gt 0) { [void]$say.Add('') }

if ($notes.Count -eq 0) { Send-Hook; exit 0 }   # 동기화가 고칠 것이 없으면 동기화를 호출하지 않는다

# --- 여기부터 제한 시간 밖이다 ----------------------------------------------
#
# 위의 점검까지가 제한 시간 안이다. 목록과 다른 곳이 하나도 없으면 바로 위에서 종료하므로
# 평소 세션은 제한 시간을 넘지 않는다. 아래는 목록과 다른 곳이 있는 세션에서만 실행되고,
# 동기화는 외부 프로그램을 실행하고 네트워크에 나간다. 그 비용을 치르기로 한 것은 사용자 결정이다.
#
# 알리기만 하면 알림을 읽고 명령을 실행하는 사람이 없을 때 아무것도 바뀌지 않는다.
#
# 동기화는 여러 번 실행해도 결과가 같다. 없거나 목록과 다른 것만 고치고 이미 맞는 것은 수정하지
# 않는다. 실패해도 세션을 막지 않는다. 실패한 단계만 다음 세션에 다시 알리고 나머지는 조용하다.

# 같은 원인으로 이미 실패한 단계는 다시 호출하지 않는다. 호출해도 같은 실패가 되풀이될 뿐이다.
$runSteps = [System.Collections.ArrayList]::new()
$held     = [System.Collections.ArrayList]::new()
$stepSet  = [System.Collections.Generic.SortedSet[int]]::new()
foreach ($ns in $noteSteps) { foreach ($n in $ns) { [void]$stepSet.Add($n) } }
foreach ($n in $stepSet) {
    if ($kwState["stuck-step$n"] -eq (Get-StuckPrint $root $n)) { [void]$held.Add($n) } else { [void]$runSteps.Add($n) }
}
if ($held.Count -gt 0) {
    [void]$say.Add("kw-control-tower: 동기화가 단계 $($held -join ', ') 에서 같은 원인으로 이미 실패해 다시 시도하지 않았습니다. 기록: $(Join-PathText $cfg 'kw-control-tower.sync.log')")
}
if ($runSteps.Count -eq 0) { Send-Hook; exit 0 }

# 별도 프로그램으로 호출한다. 같은 프로그램 안에서 호출하면 동기화의 Write-Host 가 성공 스트림에
# 포함되지 않아 출력을 받을 수 없다. 둘 다 출력을 UTF-8 로 맞춰 두어 한국어가 깨지지 않는다.
$sync = Join-PathText ([System.IO.Path]::GetDirectoryName($PSScriptRoot)) 'scripts\sync.ps1'
if (-not (Test-Exists $sync)) {
    # 동기화를 호출할 수 없을 때만 목록과 다른 곳을 나열한다. 동기화가 실행되면 그 결과가 무엇을
    # 고쳤는지 말하므로 함께 나열하면 같은 플러그인이 2번 나온다.
    [void]$say.Add('KW 컨트롤 타워: 이 PC 가 사내 설정과 다릅니다.')
    foreach ($n in $notes) { [void]$say.Add("  - $n") }
    [void]$say.Add('동기화 스크립트를 찾을 수 없어 고치지 못했습니다. 설치기를 다시 실행하십시오.')
    Send-Hook
    exit 0
}

try {
    # 점검이 확인한 GitHub 의 최신 commit 번호를 전달한다. 동기화는 내려받은 마켓플레이스를 그 commit 까지
    # 업데이트하지 못했으면 실패 횟수를 센다.
    $env:KWCT_REMOTE_HEAD = (@($remoteOf.GetEnumerator() | ForEach-Object { "$($_.Key)=$($_.Value)" }) -join ';')
    $env:KWCT_UPDATES = [System.Text.Json.JsonSerializer]::Serialize($updates.ToArray(), [object[]], (Get-JsonOption))
    $env:KWCT_RECORDS = [System.Text.Json.JsonSerializer]::Serialize($records, [hashtable], (Get-JsonOption))
    # -Brief 로 호출한다. 동기화는 진행 출력을 기록 파일에 두고 결과만 낸다.
    $out = & pwsh -NoProfile -NonInteractive -File $sync -Brief -Steps ($runSteps -join ',') -BudgetSeconds 60 @(if ($UpdateOnly) { '-UpdateOnly' }) 2>&1
    $syncLog = Join-PathText $cfg 'kw-control-tower.sync.log'
    # 동기화가 낸 결과를 그대로 전달한다. 무엇이 /reload-plugins 를 요구하는지는 그 일을 하는 동기화가 알므로
    # 여기서 문구로 판정하지 않고 동기화가 낸 표시 줄만 본다.
    foreach ($line in $out) { if ("$line" -eq $reloadMark) { $needReload = $true } else { [void]$say.Add("$line") } }
} catch {
    [void]$say.Add("동기화를 실행하지 못했습니다: $($_.Exception.Message)")
}
Send-Hook
exit 0
