# 컨트롤 타워가 지킬 조건을 검사한다. 이 PC 를 바꾸지 않는다.
#
#   pwsh -File tests\test_control_tower.ps1
#
# 세션 점검 훅은 격리된 가짜 홈에서 실행해 실제 설정을 수정하지 않는다.

Set-StrictMode -Off
$ErrorActionPreference = 'Continue'

$repo   = Split-Path -Parent $PSScriptRoot
$plugin = Join-Path $repo 'plugins\kw-control-tower'
$ps7    = 'pwsh'   # 컨트롤 타워는 7 을 전제한다. 설치기는 7 이 없으면 아무것도 설치하지 않는다.

# 세션 점검 훅은 PATH 의 node 를 본다. 이 PC 의 Node.js 버전에 따라 결과가 달라지지 않게
# node.exe 가 있는 폴더를 PATH 에서 뺀다. Node.js 검사는 가짜 node.exe 를 둔 폴더를 앞에 붙여 실행한다.
$env:PATH = @($env:PATH -split ';' | Where-Object { $_ -and -not (Test-Path -LiteralPath (Join-Path $_ 'node.exe')) }) -join ';'

# 훅·동기화·명의 스크립트는 UTF-8 로 출력하고, PowerShell 은 자식 프로그램의 출력을
# [Console]::OutputEncoding 으로 읽는다. 이 값은 PC 의 코드페이지를 따르므로(한국어 윈도우는 949)
# 맞추지 않으면 한글이 깨져 출력을 대조하는 검사가 모두 실패한다. 결과를 낸 뒤 원래 값으로 되돌린다.
$consoleEncoding = [Console]::OutputEncoding
[Console]::OutputEncoding = New-Object System.Text.UTF8Encoding($false)

$script:Pass = 0
$script:FailList = New-Object System.Collections.ArrayList

function Check {
    param([string]$Name, [scriptblock]$Body)
    try {
        $r = & $Body
        if ($r) { $script:Pass++; Write-Host "  ok   $Name" -ForegroundColor Green }
        else { [void]$script:FailList.Add($Name); Write-Host "  FAIL $Name" -ForegroundColor Red }
    } catch {
        [void]$script:FailList.Add("$Name ($($_.Exception.Message))")
        Write-Host "  FAIL $Name : $($_.Exception.Message)" -ForegroundColor Red
    }
}

# 실패로 판정하지 않고 사용자에게 물을 것으로 모은다. 훅의 제약 3가지(외부 프로그램, 네트워크,
# 훅 자체의 실행 시간 200밀리초)는 금지가 아니라 "개발할 때 먼저 묻는다" 이다(2026-09-25 사용자 결정).
# 이 검사에 걸리면 측정값이나 새 호출을 보이고 사용자 승인을 받은 뒤 승인 목록을 고친다.
$script:AskList = New-Object System.Collections.ArrayList
function Ask {
    param([string]$Name, [scriptblock]$Body)
    $r = $false
    try { $r = & $Body } catch { $r = $false }
    if ($r) { $script:Pass++; Write-Host "  ok   $Name" -ForegroundColor Green }
    else { [void]$script:AskList.Add($Name); Write-Host "  ASK  $Name" -ForegroundColor Yellow }
}

Write-Host ''
Write-Host '컨트롤 타워가 지킬 조건 검사' -ForegroundColor Cyan
Write-Host ''

# --- 있어야 할 파일 --------------------------------------------------------
Write-Host '있어야 할 파일'
Check '있다: .claude-plugin\marketplace.json (코드 저장소 최상위)' { Test-Path -LiteralPath (Join-Path $repo '.claude-plugin\marketplace.json') }
foreach ($rel in @(
    '.claude-plugin\plugin.json',
    'manifest.json',
    'hooks\hooks.json',
    'hooks\session-check.ps1',
    'scripts\sync.ps1',
    'scripts\git-identity.ps1',
    'requirements.txt'
)) {
    Check "있다: $rel" { Test-Path -LiteralPath (Join-Path $plugin $rel) }
}

# --- 형식 -----------------------------------------------------------------
Write-Host ''
Write-Host '형식'
Check 'marketplace.json 이 JSON 이다' { $null -ne (Get-Content (Join-Path $repo '.claude-plugin\marketplace.json') -Raw | ConvertFrom-Json) }
Check 'plugin.json 이 JSON 이다'      { $null -ne (Get-Content (Join-Path $plugin '.claude-plugin\plugin.json') -Raw | ConvertFrom-Json) }
Check 'manifest.json 이 JSON 이다'    { $null -ne (Get-Content (Join-Path $plugin 'manifest.json') -Raw | ConvertFrom-Json) }
Check 'hooks.json 이 JSON 이다'       { $null -ne (Get-Content (Join-Path $plugin 'hooks\hooks.json') -Raw | ConvertFrom-Json) }

# 클로드 코드가 읽는 JSON 에 밑줄 접두 항목을 두지 않는다. 형식에 없는 항목이라 플러그인을 불러올
# 때마다 "unknown keys ignored" 경고가 표시되어, 이상이 없으면 아무 말도 하지 않는다는 이
# 플러그인의 첫째 규율을 매 세션 어긴다. 설명은 이 검사들의 주석과 README 에 둔다.
#
# manifest.json 은 뺀다. 클로드 코드가 아니라 sync.ps1 이 읽는 파일이라 경고가 나지 않고,
# 그 주석은 목록을 고칠 사람이 바로 보는 곳이다.
#
# 아는 항목을 나열해 비교하지 않고 밑줄만 막는다. 나열하면 형식에 항목이 늘 때마다 이 목록을
# 직접 고쳐야 하고, 고치지 않으면 멀쩡한 항목에서 검사가 실패한다.
# 플러그인을 추가할 때 이 목록을 직접 고치지 않도록 plugins 아래를 모은다.
$claudeJsonFiles = @((Join-Path $repo '.claude-plugin\marketplace.json'), (Join-Path $plugin 'hooks\hooks.json')) +
    @(Get-ChildItem (Join-Path $repo 'plugins') -Directory | ForEach-Object { Join-Path $_.FullName '.claude-plugin\plugin.json' } | Where-Object { Test-Path -LiteralPath $_ })
Check '클로드 코드가 읽는 JSON 에 밑줄 주석 항목이 없다' {
    $files = $claudeJsonFiles
    $bad = 0
    foreach ($f in $files) {
        $j = Get-Content $f -Raw | ConvertFrom-Json
        $bad += @($j.PSObject.Properties.Name | Where-Object { $_.StartsWith('_') }).Count
    }
    $bad -eq 0
}
Check '밑줄 항목 검사가 모든 플러그인의 plugin.json 을 본다' {
    $want = @(Get-ChildItem (Join-Path $repo 'plugins') -Directory | ForEach-Object { Join-Path $_.FullName '.claude-plugin\plugin.json' } | Where-Object { Test-Path -LiteralPath $_ })
    ($want.Count -ge 4) -and (@($want | Where-Object { $claudeJsonFiles -notcontains $_ }).Count -eq 0)
}

# 버전은 marketplace.json 에만 적는다. plugin.json 의 값이 마켓플레이스 항목의 값보다 앞서기 때문이다.
Check 'plugin.json 에 version 이 없다' {
    $j = Get-Content (Join-Path $plugin '.claude-plugin\plugin.json') -Raw | ConvertFrom-Json
    $null -eq $j.PSObject.Properties['version']
}
Check 'marketplace.json 의 플러그인 항목 버전은 모두 없거나 모두 같은 MAJOR.MINOR.PATCH 다' {
    $m = Get-Content (Join-Path $repo '.claude-plugin\marketplace.json') -Raw | ConvertFrom-Json
    $v = @($m.plugins | ForEach-Object { "$($_.version)" })
    $u = @($v | Select-Object -Unique)
    ($v.Count -ge 6) -and ($u.Count -eq 1) -and (($u[0] -eq '') -or ($u[0] -match '^\d+\.\d+\.\d+$'))
}
Check 'manifest.json 의 우리 마켓플레이스가 release_AX 를 기준으로 한다' {
    $mf = Get-Content (Join-Path $plugin 'manifest.json') -Raw | ConvertFrom-Json
    (@($mf.marketplaces | Where-Object { $_.ours -eq $true -and $_.ref -eq 'release_AX' }).Count -eq 1)
}
# 따옴표 하나가 빠져도 스크립트 전체가 실행되지 않고, 동기화는 모든 PC 에서 한꺼번에 멈춘다.
# 리뷰 화면에서 제안을 반영하면 이 검사를 거치지 않고 병합될 수 있으므로 문법부터 따로 본다.
# 스크립트가 늘어도 빠지지 않게 목록을 적지 않고 hooks 와 scripts 폴더의 스크립트를 모두 본다.
foreach ($f in @(Get-ChildItem -LiteralPath (Join-Path $plugin 'hooks'), (Join-Path $plugin 'scripts') -Filter '*.ps1')) {
    Check "문법 오류 없이 읽힌다: $($f.Name)" {
        $tokens = $null; $errors = $null
        [void][System.Management.Automation.Language.Parser]::ParseFile($f.FullName, [ref]$tokens, [ref]$errors)
        foreach ($e in $errors) { Write-Host "       $($e.Extent.StartLineNumber)행: $($e.Message)" }
        $errors.Count -eq 0
    }
}

# --- 훅의 제한 시간 --------------------------------------------------------
Write-Host ''
Write-Host '훅의 제한 시간'
$hookSrc = Get-Content (Join-Path $plugin 'hooks\session-check.ps1') -Raw

# 주석을 제외한 코드만 검사한다. 주석에 적힌 단어까지 코드로 세면 설명이 검사를
# 실패시킨다.
function Get-CodeOnly {
    param([string]$Text)
    ($Text -split "`n" | Where-Object { $_ -notmatch '^\s*#' }) -join "`n"
}
$hookCode = Get-CodeOnly $hookSrc

# 제한 시간은 점검에만 적용된다. 목록과 다른 곳을 찾은 뒤 동기화를 호출하는 것은 제한 시간
# 밖이라고 설계가 정했으므로, 그 경계 앞의 코드만 떼어 제한 시간 검사를 적용한다. 경계는 알릴
# 것이 없을 때 그대로 종료하는 줄이다.
$guard = '$notes.Count -eq 0'
$gi = $hookCode.IndexOf($guard)
$hookDetect = if ($gi -ge 0) { $hookCode.Substring(0, $gi) } else { $hookCode }
Check '점검과 동기화를 구분하는 경계가 있다' { $gi -ge 0 }

# 시점마다 따로 등록하지만 같은 파일이고, 한 시점에는 하나만 실행된다.
Check '세션이 시작하는 시점마다 세션 점검 훅 하나만 실행된다' {
    $j = Get-Content (Join-Path $plugin 'hooks\hooks.json') -Raw | ConvertFrom-Json
    $all = @($j.hooks.SessionStart | ForEach-Object { $_.hooks })
    $when = @($j.hooks.SessionStart | ForEach-Object { $_.matcher -split '\|' })
    ($all.Count -eq @($j.hooks.SessionStart).Count) -and (@($when | Select-Object -Unique).Count -eq $when.Count) -and
        (@($all | Where-Object { $_.args -notcontains '${CLAUDE_PLUGIN_ROOT}/hooks/session-check.ps1' }).Count -eq 0)
}
Check '훅을 pwsh 로 실행한다' {
    $j = Get-Content (Join-Path $plugin 'hooks\hooks.json') -Raw | ConvertFrom-Json
    $j.hooks.SessionStart[0].hooks[0].command -eq 'pwsh'
}
# 한 문자열로 적으면 터미널이 그것을 다시 나누므로, 사용자 이름에 공백이 포함된 PC 에서
# 플러그인 경로가 깨진다. 나눠 적으면 터미널을 거치지 않는다.
Check '명령과 인자를 나눠 적는다' {
    $j = Get-Content (Join-Path $plugin 'hooks\hooks.json') -Raw | ConvertFrom-Json
    $all = @($j.hooks.SessionStart[0].hooks) + @($j.hooks.PreToolUse | ForEach-Object { $_.hooks })
    @($all | Where-Object { $_.command -ne 'pwsh' -or @($_.args).Count -lt 6 }).Count -eq 0
}
# matcher 는 도구 이름만 거른다. 명령 내용을 거르는 것은 if 이고, 이것이 없으면
# 도커도 python3 도 아닌 명령마다 프로그램이 실행된다. WebFetch 는 명령이 아니라 주소를 거르고
# 드물게 호출되므로 if 없이 훅이 호스트를 직접 판정한다.
Check '명령 도구 훅마다 if 규칙이 적용되어 있다' {
    $j = Get-Content (Join-Path $plugin 'hooks\hooks.json') -Raw | ConvertFrom-Json
    $tool = @($j.hooks.PreToolUse | Where-Object { $_.matcher -in @('Bash', 'PowerShell') } | ForEach-Object { $_.hooks })
    (@($tool).Count -gt 0) -and (@($tool | Where-Object { -not $_.'if' }).Count -eq 0)
}
Check 'if 규칙이 그 훅의 도구와 짝이 맞는다' {
    $j = Get-Content (Join-Path $plugin 'hooks\hooks.json') -Raw | ConvertFrom-Json
    $bad = 0
    foreach ($g in @($j.hooks.PreToolUse | Where-Object { $_.matcher -in @('Bash', 'PowerShell') })) {
        foreach ($h in @($g.hooks)) { if (-not $h.'if'.StartsWith($g.matcher + '(')) { $bad++ } }
    }
    $bad -eq 0
}
# 주소를 받는 도구는 명령이 아니라 주소를 보므로 if 없이 가드가 호스트를 판정한다.
foreach ($m in @('WebFetch', 'mcp__plugin_playwright_playwright__browser_navigate')) {
    Check "주소 도구에 금융투자협회 가드가 붙어 있다: $m" {
        $j = Get-Content (Join-Path $plugin 'hooks\hooks.json') -Raw | ConvertFrom-Json
        $w = @($j.hooks.PreToolUse | Where-Object { $_.matcher -eq $m } | ForEach-Object { $_.hooks } | Where-Object { @($_.args) -contains '${CLAUDE_PLUGIN_ROOT}/hooks/kofia-guard.ps1' })
        @($w).Count -gt 0
    }
}
# 점검이 외부 프로그램을 호출하면 목록과 다른 곳이 없는 세션까지 그 비용을 치른다. 동기화를
# 호출하는 것은 이 검사 뒤의 코드이고, 목록과 다른 곳이 있는 세션에서만 실행된다. 승인된 것은 최신 버전을
# 확인하는 curl.exe 와 git ls-remote(2026-12-14 사용자 승인)다. 그 밖의 것이 보이면 실패가 아니라 사용자에게 물을 것이다.
Ask '점검의 외부 프로그램이 승인된 curl.exe 뿐이다' {
    # & 뒤가 변수나 괄호면 스크립트 블록 호출이라 뺀다. 이름으로 부르는 것만 프로그램이다.
    $calls = @([regex]::Matches($hookDetect, '(?m)^[^#\r\n]*?&\s*([A-Za-z][\w.\-]*)') | ForEach-Object { $_.Groups[1].Value })
    (@($calls | Where-Object { $_ -ne 'curl.exe' }).Count -eq 0) -and
    ($hookDetect -notmatch 'Start-Process') -and
    ($hookDetect -notmatch '(?m)^\s*(&\s*)?claude\s+plugin') -and
    ($hookDetect -notmatch 'Get-FileHash')
}
Ask '점검이 불러오는 업데이트 함수의 외부 프로그램이 승인된 git ls-remote 뿐이다' {
    $lib = Get-CodeOnly (Get-Content (Join-Path $plugin 'scripts\plugin-updates.ps1') -Raw)
    (@([regex]::Matches($lib, 'ProcessStartInfo\]::new\(([^)]*)\)') | ForEach-Object { $_.Groups[1].Value }) -join ',') -eq '$script:GitExe' -and ($lib -match 'GitExe = "[^"]*\\git\.exe"') -and
    ($lib -match "@\('ls-remote', \`$Target\.Url") -and ($lib -notmatch '(?m)^[^#\r\n]*?&\s*[A-Za-z]') -and ($lib -notmatch 'Start-Process|Invoke-WebRequest|Invoke-RestMethod')
}
# 점검이 사용하는 네트워크는 최신 버전을 확인하는 요청 하나뿐이다. REST API 는 IP 하나에
# 시간당 60회라 사내 PC 들이 나눠 쓰면 금방 소진된다. 새 호출이 보이면 사용자에게 물을 것이다.
Ask '훅의 네트워크 요청이 승인된 최신 버전 확인 하나뿐이다' {
    (@([regex]::Matches($hookCode, '&\s*curl\.exe')).Count -eq 1) -and
    ($hookCode -notmatch 'Invoke-WebRequest|Invoke-RestMethod|api\.github\.com|System\.Net\.') -and
    ($hookCode -match 'info/refs\?service=git-upload-pack')
}
# 'curl' 은 Invoke-WebRequest 의 별칭이다. 제한 시간이 없으면 망이 멈춘 PC 에서 세션 시작이
# 함께 멈춘다. -f 가 없으면 401 응답 본문을 성공으로 읽는다.
Check 'GitHub 요청을 curl.exe 로 제한 시간 2초와 -f 를 두고 적는다' { $hookCode -match '&\s*curl\.exe -s -f -m 2\b' }
Check '네트워크 시간을 훅 자체의 실행 시간에 포함하지 않는다' {
    $hookCode -match '(?s)\$sw\.Stop\(\).{0,120}Get-RemoteHead.{0,120}\$sw\.Start\(\)'
}
# 허용하는 쓰기는 기록 파일 2개(느림 $over, 오류 $log)뿐이다. 명령 이름뿐 아니라
# [IO.File]::WriteAllText 같은 .NET 쓰기까지 줄마다 찾고, 그 줄이 허용한 파일을 가리키지
# 않으면 위반으로 센다.
function Get-HookWriteViolations {
    param([string]$Code)
    $write = '\[(System\.)?IO\.File\]::(WriteAll\w+|Append\w+|Create\w*|Open\w*|Delete|Move|Copy|Replace)|' +
             '\b(Set-Content|Add-Content|Clear-Content|Out-File|New-Item|Remove-Item|Move-Item|Copy-Item|Rename-Item|Tee-Object)\b|' +
             '(?<![0-9])>>?\s*(?!\$null\b)[\$''"\w]'
    @($Code -split "`n" | Where-Object { $_ -match $write -and $_ -notmatch '\$(over|log)\b' })
}
Check '훅이 아무 파일도 고치지 않는다 (기록 파일 2개는 제외한다)' {
    (Get-HookWriteViolations $hookCode).Count -eq 0
}
# 위 검사가 실제로 위반을 잡는지 쓰기 수단마다 한 줄씩 넣은 복사본으로 본다.
Check '쓰기 검사가 쓰기 수단마다 위반을 잡는다' {
    $bad = @(
        "[System.IO.File]::WriteAllText('x', 'y')", "[IO.File]::WriteAllLines(`$p, `$l)",
        "[System.IO.File]::AppendAllText(`$p, 'y')", "'y' | Out-File -LiteralPath `$p",
        "Add-Content -LiteralPath `$p -Value 'y'", "Set-Content `$p 'y'",
        "New-Item -ItemType File `$p", "Remove-Item -LiteralPath `$p", "'y' > `$p", "'y' >> `$p"
    )
    $missed = @($bad | Where-Object { (Get-HookWriteViolations ($hookCode + "`n" + $_)).Count -eq 0 })
    if ($missed.Count -gt 0) { Write-Host "       잡지 못한 줄: $($missed -join ' | ')" }
    $missed.Count -eq 0
}
# 기록 파일이 끝없이 커지면 그것도 이 PC 를 바꾸는 것이다.
Check '느림 기록은 덧붙이지 않고 덮어쓴다' { $hookCode -match 'WriteAllText\(\$over' }
Check '오류 기록은 20줄까지만 남긴다'   { $hookCode -match '\$keep\.Count -gt 20' }
# 점검 표에 적은 질문을 훅이 모두 확인해야 한다. 표에만 있고 훅에 없는 질문은 그
# 차이를 아무도 알아채지 못한다.
Check '훅이 점검 표의 질문을 모두 확인한다' {
    $spec2 = Get-Content (Join-Path $repo 'docs\superpowers\specs\2026-09-06-control-tower-design.md') -Raw -Encoding UTF8
    # 표 머리에 바로 붙여 잡는다. 절 머리부터 잡으면 표 앞 문단에서 끊긴다.
    $tbl = [regex]::Match($spec2, "(?s)\| 질문 \| 확인하는 곳 \|.*?(?=\r?\n\r?\n)").Value
    $rows = @([regex]::Matches($tbl, "(?m)^\|(?!-)")).Count - 1   # 머리 줄을 뺀다
    $asked = @([regex]::Matches($hookSrc, "(?m)^\s*# --- 질문 ")).Count
    # 한 주석이 질문 2개를 덮는 곳이 있어 주석 수가 아니라 번호의 최댓값을 센다.
    # 그때 앞말에 따라 '과' 도 쓰고 '와' 도 쓴다.
    $nums = @([regex]::Matches($hookSrc, '# --- 질문 (\d+)(?:[과와] (\d+))?')) |
            ForEach-Object { [int]$_.Groups[1].Value; if ($_.Groups[2].Success) { [int]$_.Groups[2].Value } }
    ($asked -gt 0) -and (($nums | Measure-Object -Maximum).Maximum -eq $rows)
}
Check '훅이 CLAUDE.md 의 사내 지침을 비교한다' {
    ($hookCode -match 'claude-md-ko\.md') -and ($hookCode -match 'BEGIN AX')
}
# 5.1 의 문법 제약은 더 지키지 않고, 5.1 로 되돌아가지 않았는지만 본다.
# 훅이 powershell.exe 로 실행되면 한국어가 ANSI 로 읽혀 조용히 깨진다.
Check '훅이 5.1 을 호출하지 않는다' {
    ($hookCode -notmatch 'powershell\.exe') -and ($hookCode -match 'pwsh')
}

# --- 한글이 깨지지 않는다 -----------------------------------------
Write-Host ''
Write-Host '한글'
# BOM 을 붙이지 않는다. 7 은 BOM 없이도 UTF-8 로 읽고, BOM 이 없으면 5.1 로 잘못 실행했을 때
# 한글이 조용히 깨지지 않고 그 줄에서 문법 오류로 드러난다.
foreach ($f in @((Join-Path $plugin 'hooks\session-check.ps1'), (Join-Path $plugin 'scripts\sync.ps1'),
                 (Join-Path $plugin 'hooks\python3-guard.ps1'), (Join-Path $plugin 'hooks\docker-cert-reminder.ps1'),
                 (Join-Path $plugin 'hooks\kofia-guard.ps1'), (Join-Path $plugin 'hooks\claude-md-guard.ps1'))) {
    Check "UTF-8 BOM 이 없다: $(Split-Path $f -Leaf)" {
        $b = [System.IO.File]::ReadAllBytes($f)
        -not ($b.Length -ge 3 -and $b[0] -eq 239 -and $b[1] -eq 187 -and $b[2] -eq 191)
    }
    Check "한글이 깨지지 않고 읽힌다: $(Split-Path $f -Leaf)" {
        (Get-Content -LiteralPath $f -Raw -Encoding UTF8) -match '[가-힣]'
    }
}
# 이 검사는 파일 맨 앞에서 콘솔을 UTF-8 로 맞추고, 그 설정은 자식 프로그램에도 이어질 수 있다.
# 그러면 스크립트가 스스로 UTF-8 출력을 설정하지 않아도 출력 대조 검사가 통과하지만, 클로드 코드가
# 실행할 때는 코드페이지가 949 인 PC 에서 한글이 깨진다. 그래서 설정이 코드에 있는지를 따로 본다.
# 스크립트가 늘어도 빠지지 않게 목록을 적지 않고 hooks 와 scripts 폴더의 스크립트를 모두 본다.
foreach ($f in @(Get-ChildItem -LiteralPath (Join-Path $plugin 'hooks'), (Join-Path $plugin 'scripts') -Filter '*.ps1')) {
    Check "출력 인코딩을 UTF-8 로 맞춘다: $($f.Name)" {
        (Get-CodeOnly (Get-Content -LiteralPath $f.FullName -Raw)) -match '\[Console\]::OutputEncoding = (New-Object System\.Text\.UTF8Encoding\(|\[System\.Text\.UTF8Encoding\]::new\()\$false\)'
    }
}

# --- 훅과 동기화가 같은 확인값을 낸다 --------------------------------------
Write-Host ''
Write-Host '확인값이 훅과 동기화에서 같다'
Check '세션 점검 훅과 동기화가 같은 확인값 함수를 쓴다' {
    $a = ([regex]::Match($hookSrc, '(?s)function Get-CheapHash \{.*?\n\}')).Value
    $s = Get-Content (Join-Path $plugin 'scripts\sync.ps1') -Raw
    $b = ([regex]::Match($s, '(?s)function Get-CheapHash \{.*?\n\}')).Value
    # 주석은 다를 수 있으므로 계산하는 줄만 비교한다
    $strip = { param($t) ($t -split "`n" | Where-Object { $_ -notmatch '^\s*#' }) -join "`n" }
    (& $strip $a).Trim() -eq (& $strip $b).Trim()
}

# --- 동기화가 이전 훅 연결만 제거한다 --------------------------------------
# hooks 항목이 없는 그룹에서 Get-Prop 이 $null 을 돌려주면 @() 가 그것을 원소 하나로 세어 없는
# 속성에 값을 넣으려 한다(2026-09-28 다른 직원 PC 에서 단계 7 실패). 사용자가 써 둔 그룹은
# 모양과 관계없이 그대로 남아야 한다.
Write-Host ''
Write-Host '동기화가 이전 훅 연결만 제거한다'
$syncSrcH = Get-Content (Join-Path $plugin 'scripts\sync.ps1') -Raw
foreach ($fn in @('Get-Prop', 'Remove-RetiredHookEntries')) {
    . ([scriptblock]::Create(([regex]::Match($syncSrcH, "(?s)function $fn \{.*?\n\}")).Value))
}
$retiredH = @([pscustomobject]@{ file = 'docker-cert-reminder.ps1'; pathContains = 'corp-certs' })
$oldH = '{ "type": "command", "command": "pwsh -File C:\\Users\\u\\AppData\\Local\\corp-certs\\docker-cert-reminder.ps1" }'
$newH = '{ "type": "command", "command": "pwsh -File C:\\Users\\u\\.claude\\plugins\\cache\\kiwoom-ax\\kw-control-tower\\x\\hooks\\docker-cert-reminder.ps1" }'
function Invoke-HookPrune([string]$Json) {
    $h = $Json | ConvertFrom-Json
    $n = Remove-RetiredHookEntries $h $retiredH
    # 저장했다 다시 읽은 모양으로 비교한다. 동기화는 이것을 settings.json 에 쓴다.
    @{ Removed = $n; Hooks = ($h | ConvertTo-Json -Depth 20 | ConvertFrom-Json) }
}
Check 'hooks 항목이 없는 그룹을 만나도 멈추지 않고 그 그룹에 hooks 를 새로 만들지 않는다' {
    $r = Invoke-HookPrune "{ `"PreToolUse`": [ { `"matcher`": `"Bash`" }, { `"matcher`": `"Write`", `"hooks`": [ $oldH, $newH ] } ] }"
    $g = @($r.Hooks.PreToolUse)
    ($r.Removed -eq 1) -and ($g.Count -eq 2) -and ($g[0].matcher -eq 'Bash') -and
        ($null -eq $g[0].PSObject.Properties['hooks']) -and (@($g[1].hooks).Count -eq 1) -and
        (@($g[1].hooks)[0].command -like '*kiwoom-ax*')
}
Check '그룹 배열 안의 null 은 그대로 남는다' {
    $r = Invoke-HookPrune "{ `"PreToolUse`": [ null, { `"matcher`": `"Write`", `"hooks`": [ $oldH, $newH ] } ] }"
    $g = @($r.Hooks.PreToolUse)
    ($r.Removed -eq 1) -and ($g.Count -eq 2) -and ($null -eq $g[0]) -and (@($g[1].hooks).Count -eq 1)
}
Check 'hooks 가 빈 배열인 그룹은 그대로 남는다' {
    $r = Invoke-HookPrune "{ `"PreToolUse`": [ { `"matcher`": `"Bash`", `"hooks`": [] }, { `"matcher`": `"Write`", `"hooks`": [ $oldH ] } ] }"
    $g = @($r.Hooks.PreToolUse)
    ($r.Removed -eq 1) -and ($g.Count -eq 1) -and ($g[0].matcher -eq 'Bash') -and ($null -ne $g[0].PSObject.Properties['hooks'])
}
Check '이전 훅과 새 훅이 섞인 그룹에서 이전 훅만 제거하고 다른 이벤트는 그대로 둔다' {
    $r = Invoke-HookPrune "{ `"PreToolUse`": [ { `"matcher`": `"Write`", `"hooks`": [ $oldH, $newH ] } ], `"Stop`": [ { `"hooks`": [ { `"type`": `"command`", `"command`": `"echo hi`" } ] } ] }"
    ($r.Removed -eq 1) -and (@(@($r.Hooks.PreToolUse)[0].hooks).Count -eq 1) -and
        (@(@($r.Hooks.PreToolUse)[0].hooks)[0].command -like '*kiwoom-ax*') -and
        (@(@($r.Hooks.Stop)[0].hooks)[0].command -eq 'echo hi')
}

# --- 세션 점검 훅이 가짜 홈에서 아무 말도 하지 않는다 -----------------------
Write-Host ''
Write-Host '세션 점검 훅의 동작'
$fake = Join-Path ([System.IO.Path]::GetTempPath()) ("kwct-" + [guid]::NewGuid().ToString('n').Substring(0,8))
New-Item -ItemType Directory -Force -Path (Join-Path $fake '.claude\plugins') | Out-Null
# 동기화 스크립트를 뺀 복사본으로 훅을 실행한다. 훅은 자기 폴더 옆의 scripts\sync.ps1 을 호출하므로,
# 진짜 폴더의 훅을 실행하면 가짜 홈에서도 진짜 동기화가 실행된다.
$quietRoot = Join-Path ([System.IO.Path]::GetTempPath()) ("kwct-q-" + [guid]::NewGuid().ToString('n').Substring(0,8))
Copy-Item -LiteralPath $plugin -Destination $quietRoot -Recurse
Remove-Item -LiteralPath (Join-Path $quietRoot 'scripts\sync.ps1')

Check '설정 파일이 하나도 없으면 조용히 종료한다' {
    $out = & $ps7 -NoProfile -NonInteractive -ExecutionPolicy Bypass -Command @"
`$env:USERPROFILE='$fake'; `$env:CLAUDE_PLUGIN_ROOT='$quietRoot'
& '$quietRoot\hooks\session-check.ps1'
"@ 2>&1
    # 목록은 읽히지만 필수 플러그인이 없으므로 알림은 낸다. 다만 오류 없이 종료해야 한다.
    $LASTEXITCODE -eq 0
}

Check '목록이 없으면 아무 말도 하지 않는다' {
    $empty = Join-Path ([System.IO.Path]::GetTempPath()) ("kwct-empty-" + [guid]::NewGuid().ToString('n').Substring(0,8))
    New-Item -ItemType Directory -Force -Path $empty | Out-Null
    $out = & $ps7 -NoProfile -NonInteractive -ExecutionPolicy Bypass -Command @"
`$env:USERPROFILE='$fake'; `$env:CLAUDE_PLUGIN_ROOT='$empty'
& '$quietRoot\hooks\session-check.ps1'
"@ 2>&1
    Remove-Item -LiteralPath $empty -Recurse -Force -ErrorAction SilentlyContinue
    [string]::IsNullOrWhiteSpace(($out | Out-String).Trim())
}

# 그냥 출력하면 클로드 맥락에만 전달되고 사용자 화면에는 보이지 않는다. 할 말이 있으면 훅 JSON
# 한 줄로 내고 systemMessage 와 additionalContext 를 둘 다 채운다.
Check '할 말이 있으면 훅 JSON 으로 사용자와 클로드에게 함께 낸다' {
    $out = & $ps7 -NoProfile -NonInteractive -ExecutionPolicy Bypass -Command @"
`$env:USERPROFILE='$fake'; `$env:CLAUDE_PLUGIN_ROOT='$quietRoot'
& '$quietRoot\hooks\session-check.ps1'
"@ 2>&1
    $lines = @($out | ForEach-Object { "$_" } | Where-Object { $_.Trim() })
    $j = $null
    try { $j = ($lines -join "`n") | ConvertFrom-Json } catch { }
    ($lines.Count -eq 1) -and $j -and $j.systemMessage -and
    ($j.hookSpecificOutput.hookEventName -eq 'SessionStart') -and
    ($j.hookSpecificOutput.additionalContext.StartsWith($j.systemMessage))
}

# 제한 시간을 넘겨도 실패가 아니라 측정값을 보이고 사용자에게 물을 것으로 남긴다. 측정값을 기록하는지는 따로 검사한다.
$slowNote = ''
Ask '훅 자체의 실행 시간이 200밀리초를 넘지 않는다' {
    $slow = Join-Path $fake '.claude\kw-control-tower.slow'
    Remove-Item -LiteralPath $slow -ErrorAction SilentlyContinue
    & $ps7 -NoProfile -NonInteractive -ExecutionPolicy Bypass -Command @"
`$env:USERPROFILE='$fake'; `$env:CLAUDE_PLUGIN_ROOT='$quietRoot'
& '$quietRoot\hooks\session-check.ps1'
"@ 2>&1 | Out-Null
    if (Test-Path -LiteralPath $slow) { $script:slowNote = (Get-Content -LiteralPath $slow -Raw).Trim(); Write-Host "       측정값: $script:slowNote" }
    -not (Test-Path -LiteralPath $slow)
}
Check '훅 자체의 실행 시간이 200밀리초를 넘으면 측정값을 기록한다' { $hookCode -match 'kw-control-tower\.slow' -and $hookCode -match 'ElapsedMilliseconds -gt 200' }

Check '훅이 스스로 오류를 남기지 않았다' {
    -not (Test-Path -LiteralPath (Join-Path $fake '.claude\kw-control-tower.error'))
}

Remove-Item -LiteralPath $fake -Recurse -Force -ErrorAction SilentlyContinue

# --- 동기화가 미리보기에서 아무것도 바꾸지 않는다 --------------------------
Write-Host ''
Write-Host '동기화의 미리보기'
$syncSrc = Get-Content (Join-Path $plugin 'scripts\sync.ps1') -Raw
Check '미리보기가 한 일처럼 적지 않는다' { $syncSrc -match '실행하지 않음 · 미리보기' }
Check '설치되지 않은 것에만 install 을 쓴다'    { $syncSrc -match "if \(-not \`$onDisk\)" -and $syncSrc -match "'plugin', 'enable'" }
# 파이썬을 다루는 단계처럼 클로드를 다루는 단계도 클로드가 없을 때 무엇이 없는지 알아듣게
# 말해야 한다. 이름으로 부르면 터미널 오류가 그대로 나온다.
Check '클로드를 이름이 아니라 찾아 둔 경로로 부른다' {
    ($syncSrc -match '\$script:ClaudeExe = \(Get-Command claude') -and
    ($syncSrc -match '\$file = \$script:ClaudeExe') -and
    ($syncSrc -notmatch '& claude @ClaudeArgs')
}
Check '클로드가 없으면 무엇이 없는지 말한다' {
    ($syncSrc -match '클로드 코드 찾기 실패: PATH 에 claude 없음') -and ($syncSrc -match '클로드 코드를 찾을 수 없습니다\.')
}
Check '다시 활성화한 것을 따로 적는다'         { $syncSrc -match '다시 활성화한 것' }
Check '스킬 이름을 허용 목록으로 막는다'    { $syncSrc -match "\^\[A-Za-z0-9\._-\]\+\$" }
Check '삭제하기 전에 백업을 남긴다'          { $syncSrc -match 'Copy-Item' -and $syncSrc -match 'kw-control-tower-backups' }
Check '삭제 판정이 조건 3개를 함께 본다'    { $syncSrc -match "\`$subdirs\.Count -eq 0\) -and \(\`$files\.Count -eq 1\) -and \(\`$files\[0\]\.Name -eq 'SKILL\.md'\)" }

# 점검과 같은 규칙으로 비어 있으면 넣는다. 파이썬의 기본 인코딩으로는 판정하지 않는다.
# sys.getdefaultencoding() 은 파이썬 3 에서 언제나 utf-8 이라 한 번도 넣지 못한다.
Check 'PYTHONUTF8 이 비어 있으면 넣고 0 과 1 은 그대로 둔다' {
    $ast = [System.Management.Automation.Language.Parser]::ParseFile((Join-Path $plugin 'scripts\sync.ps1'), [ref]$null, [ref]$null)
    $fn  = $ast.Find({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Resolve-Utf8Action' }, $true)
    if ($null -eq $fn) { return $false }
    . ([scriptblock]::Create($fn.Extent.Text))
    ((Resolve-Utf8Action $null) -eq 'set') -and ((Resolve-Utf8Action '') -eq 'set') -and
    ((Resolve-Utf8Action '1') -eq 'keep') -and ((Resolve-Utf8Action '0') -eq 'keep') -and
    ((Resolve-Utf8Action 'x') -eq 'fail')
}
Check '동기화가 파이썬 기본 인코딩으로 판정하지 않는다' { $syncSrc -notmatch 'getdefaultencoding' }

# 점검은 라이브러리 목록의 확인값으로 판정한다. 동기화도 확인값이 같으면 pip 을 호출하지 않아,
# 설치기가 모든 단계를 실행할 때 사내 프록시를 거치는 pip 이 매번 실행되지 않게 한다.
Check '라이브러리 목록이 같으면 pip 을 호출하지 않는다' {
    $b = [regex]::Match($syncSrc, "(?s)Show '4\..*?(?=Show '5\.)").Value
    $gate = $b.IndexOf("`$state['requirements'] -eq `$newHash")
    ($gate -ge 0) -and ($gate -lt $b.IndexOf('pip install')) -and ($b -match '--retries 1')
}

# --- 목록이 지킬 조건 -------------------------------------------------------
Write-Host ''
Write-Host '목록'
$mf = Get-Content (Join-Path $plugin 'manifest.json') -Raw | ConvertFrom-Json
# kw-dashboard 는 배포를 권장인 kw-devops 에 맡기므로 같은 등급이다. kw-doc-formats 는 공식
# document-skills 를 기반으로 하는 보정 스킬이라 기본 스킬이 늘 있어야 한다(2026-09-30 사용자 결정).
Check 'kw-dashboard 는 권장이고 document-skills 는 필수다' {
    (@($mf.suggested) -contains 'kw-dashboard@kiwoom-ax') -and (@($mf.required) -notcontains 'kw-dashboard@kiwoom-ax') -and
    (@($mf.required) -contains 'document-skills@anthropic-agent-skills') -and (@($mf.suggested) -notcontains 'document-skills@anthropic-agent-skills')
}
Check '필수 플러그인의 마켓플레이스가 목록에 등록되어 있다' {
    $mkNames = @($mf.marketplaces | ForEach-Object { $_.name })
    @($mf.required | Where-Object { $mkNames -notcontains ($_ -split '@')[1] }).Count -eq 0
}
# replacedBy 는 이 PC 에 실제로 설치될 플러그인 이름이어야 한다. 마켓플레이스 이름을 잘못 적으면
# installed_plugins.json 의 항목 이름과 맞지 않아 단계 7 이 대체가 아직 없다며 계속 건너뛴다. 그러면
# 이전에 복사해 둔 스킬이 남아 같은 스킬을 2번 불러오고, 화면에는 이유가 틀린 안내만 표시된다.
Check 'replacedBy 가 이 PC 에 실제로 설치될 플러그인을 가리킨다' {
    # 컨트롤 타워 자신은 목록에 없다. 설치기가 설치하고, 이 스크립트는 그 안에서 실행된다.
    $willHave = @($mf.required) + @($mf.suggested) + @('kw-control-tower@kiwoom-ax')
    $named    = @(@($mf.retiredPlugins) + @($mf.retiredSkills) |
                  Where-Object { $_.replacedBy } | ForEach-Object { $_.replacedBy })
    @($named | Where-Object { $willHave -notcontains $_ }).Count -eq 0
}
Check '정리 항목마다 언제 넣었는지 적혀 있다' {
    $all = @($mf.retiredPlugins) + @($mf.retiredMarketplaces) + @($mf.retiredSkills) + @($mf.retiredHooks)
    @($all | Where-Object { -not $_.since }).Count -eq 0
}
Check '폐기한 훅은 이름과 경로를 함께 적는다' {
    @($mf.retiredHooks | Where-Object { -not $_.file -or -not $_.pathContains }).Count -eq 0
}
# JSON 형식이 맞는 것과 목록의 형식이 맞는 것은 다르다. 항목 이름을 하나 잘못 적으면 JSON 형식
# 오류는 없고 그 목록만 조용히 비어, 아무것도 하지 않고 성공으로 끝난다.
$manifestKeys = @('marketplaces','required','suggested','retiredPlugins','retiredMarketplaces','retiredSkills','retiredHooks','defaultModel','minNodeVersion')
Check '목록에 있어야 할 항목이 모두 있다' {
    @($manifestKeys | Where-Object { $null -eq $mf.PSObject.Properties[$_] }).Count -eq 0
}
Check '동기화가 항목이 빠진 목록에서 멈춘다' {
    @($manifestKeys | Where-Object { $syncSrc -notmatch [regex]::Escape("'$_'") }).Count -eq 0 -and
    ($syncSrc -match '목록에 항목 없음')
}
Check '세션 점검 훅도 항목이 빠진 목록에서 종료한다' { $hookCode -match "목록에 항목 없음: \`$k" }

$badManifest = Join-Path ([System.IO.Path]::GetTempPath()) ("kwct-bad-" + [guid]::NewGuid().ToString('n').Substring(0,8))
New-Item -ItemType Directory -Force -Path $badManifest | Out-Null
# 홈도 가짜로 준다. 훅은 항목이 빠진 목록을 만나면 종료하면서 기록을 남기므로, 진짜
# USERPROFILE 을 전달하면 실제 프로필의 kw-control-tower.error 가 커져 이 파일 첫 줄의
# "이 PC 를 바꾸지 않는다" 를 어긴다.
$badHome = Join-Path ([System.IO.Path]::GetTempPath()) ("kwct-badhome-" + [guid]::NewGuid().ToString('n').Substring(0,8))
New-Item -ItemType Directory -Force -Path (Join-Path $badHome '.claude') | Out-Null
Check '항목이 빠진 목록으로는 세션 점검 훅이 아무 말도 하지 않는다' {
    '{ "marketplaces": [], "required": [] }' | Set-Content -LiteralPath (Join-Path $badManifest 'manifest.json')
    $out = & $ps7 -NoProfile -NonInteractive -ExecutionPolicy Bypass -Command "`$env:USERPROFILE='$badHome'; `$env:CLAUDE_PLUGIN_ROOT='$badManifest'; & '$quietRoot\hooks\session-check.ps1'" 2>&1
    [string]::IsNullOrWhiteSpace(($out | Out-String).Trim())
}
# 기록이 가짜 홈 안에 남아야 샌드박스가 성립한다. 위 검사는 훅이 조용한지만 보고
# 어디에 적었는지는 보지 않는다.
Check '종료하며 남긴 기록이 가짜 홈 안에 남는다' {
    Test-Path -LiteralPath (Join-Path $badHome '.claude\kw-control-tower.error')
}
Remove-Item -LiteralPath $badManifest -Recurse -Force -ErrorAction SilentlyContinue
Remove-Item -LiteralPath $badHome -Recurse -Force -ErrorAction SilentlyContinue
# 이 마켓플레이스는 자기 코드 저장소 안의 플러그인만 배포한다. 외부 코드 저장소를 플러그인
# 원본으로 가리키면 SSH 로 내려받으려다 사내 PC 에서 실패한다(2026-09-06 확인).
Check '마켓플레이스가 외부 코드 저장소를 원본으로 가리키지 않는다' {
    $mk = Get-Content (Join-Path $repo '.claude-plugin\marketplace.json') -Raw | ConvertFrom-Json
    @($mk.plugins | Where-Object { $_.source -isnot [string] -or -not $_.source.StartsWith('./') }).Count -eq 0
}
# required 에 적은 것이 마켓플레이스 목록(marketplace.json)에 없으면 이름으로 설치할 수 없다.
# 배포 전에는 드러나지 않고 사내 PC 마다 동기화가 설치에 실패하면서 드러난다. 고칠 곳이 2곳이라
# 한 곳만 고치기 쉬우므로 지킬 조건으로 고정한다.
Check '필수 목록의 플러그인이 마켓플레이스 목록에도 있다' {
    $mk2 = Get-Content (Join-Path $repo '.claude-plugin\marketplace.json') -Raw -Encoding UTF8 | ConvertFrom-Json
    $sold = @($mk2.plugins | ForEach-Object { $_.name })
    $bad = @()
    foreach ($id in @($mf.required) + @($mf.suggested)) {
        if ($id -notlike '*@kiwoom-ax') { continue }   # 외부 마켓플레이스는 여기서 확인할 수 없다
        if ($sold -notcontains $id.Split('@')[0]) { $bad += $id }
    }
    $bad.Count -eq 0
}
# 먼저 제거하고 설치가 실패하면 그 플러그인이 아예 없는 PC 가 된다. 그래서 대체자를
# 지킬 조건으로 요구한다.
Check '정리할 플러그인에는 대체자가 적혀 있다' {
    @($mf.retiredPlugins | Where-Object { -not $_.replacedBy }).Count -eq 0
}
Check '동기화가 대체를 확인한 뒤에 제거한다' {
    $syncSrc -match '대체할 \$by 가 아직 설치되지 않아'
}
# 마켓플레이스에도 플러그인과 같은 대체 가드를 둔다. 없으면 설치가 실패해 이전 플러그인이 그대로
# 남은 PC 에서 마켓플레이스만 제거되어, 설치된 플러그인의 출처가 사라진다.
Check '동기화가 남은 플러그인이 있는 마켓플레이스를 제거하지 않는다' {
    $syncSrc -match '가 아직 설치되어 있어 그대로 둡니다'
}

# --- python3 가드 -----------------------------------------------------------
Write-Host ''
Write-Host 'python3 가드'
$guard = Join-Path $plugin 'hooks\python3-guard.ps1'
$fake2 = Join-Path ([System.IO.Path]::GetTempPath()) ("kwct-g-" + [guid]::NewGuid().ToString('n').Substring(0,8))
New-Item -ItemType Directory -Force -Path (Join-Path $fake2 '.claude') | Out-Null

function Invoke-Guard {
    # 판정은 가드가 호출할 때 한다. 검사는 KWCT_PYTHON3_PROBE 로 판정을 주입해 이 PC 의 python3 에
    # 기대지 않는다. 빈 값을 주면 주입하지 않고 실제 판정 경로를 실행한다.
    param([string]$Command, [string]$Verdict = 'redirector')
    $payload = @{ tool_name = 'Bash'; tool_input = @{ command = $Command } } | ConvertTo-Json -Compress
    $probe = if ($Verdict) { "`$env:KWCT_PYTHON3_PROBE='$Verdict'; " } else { '' }
    return ($payload | & $ps7 -NoProfile -NonInteractive -ExecutionPolicy Bypass -Command "`$env:USERPROFILE='$fake2'; $probe& '$guard'" 2>&1 | Out-String)
}

Check '맨 앞의 python3 을 막는다'            { (Invoke-Guard 'python3 -c "print(1)"') -match 'deny' }
Check '판정이 가짜 python3 이 아니면 막지 않는다' { -not ((Invoke-Guard 'python3 -c "print(1)"' 'real') -match 'deny') }
Check 'python3 이 없으면 막지 않는다'           { -not ((Invoke-Guard 'python3 -c "print(1)"' 'absent') -match 'deny') }
Check 'python 은 막지 않는다'                 { -not ((Invoke-Guard 'python -c "print(1)"') -match 'deny') }
Check 'py -3 은 막지 않는다'                  { -not ((Invoke-Guard 'py -3 -c "print(1)"') -match 'deny') }
Check 'python312 처럼 이름이 다르면 막지 않는다' { -not ((Invoke-Guard 'python312 -V') -match 'deny') }
Check 'python3.12 도 막지 않는다'              { -not ((Invoke-Guard 'python3.12 -V') -match 'deny') }
Check 'wsl 안의 python3 은 막지 않는다'        { -not ((Invoke-Guard 'wsl python3 -c "print(1)"') -match 'deny') }
Check 'docker exec 안의 python3 도 막지 않는다' { -not ((Invoke-Guard 'docker exec c python3 -V') -match 'deny') }
Check '따옴표 안의 python3 은 막지 않는다'     { -not ((Invoke-Guard 'echo "run python3 later"') -match 'deny') }
Check '파이프 뒤의 python3 은 막는다'          { (Invoke-Guard 'cat x | python3 -') -match 'deny' }
Check '앞에 VAR=값 이 붙어도 막는다'           { (Invoke-Guard 'FOO=1 python3 -V') -match 'deny' }
# 이전 버전이 상태 파일에 적은 판정이 남아 있어도 가드는 그것을 보지 않는다.
Check '가드가 상태 파일을 읽지 않는다' { (Get-Content $guard -Raw) -notmatch 'kw-control-tower\.state' }
Check '이전 판정 줄이 남아 있어도 주입한 판정을 따른다' {
    'python3=redirector' | Set-Content -LiteralPath (Join-Path $fake2 '.claude\kw-control-tower.state')
    -not ((Invoke-Guard 'python3 -V' 'real') -match 'deny')
}
# 주입 없이 실제 경로를 실행해도 가드가 스스로 실패하지 않는다. 실패하면 기록을 남긴다.
Check '실제 판정 경로가 오류 없이 끝난다' {
    Remove-Item -LiteralPath (Join-Path $fake2 '.claude\kw-control-tower.error') -ErrorAction SilentlyContinue
    $null = Invoke-Guard 'python3 -V' ''
    -not (Test-Path -LiteralPath (Join-Path $fake2 '.claude\kw-control-tower.error'))
}
Check '동기화가 python3 을 판정하지 않는다' { $syncSrc -notmatch 'fsutil' }

Remove-Item -LiteralPath $fake2 -Recurse -Force -ErrorAction SilentlyContinue

# --- 금융투자협회 가드 ------------------------------------------------------
Write-Host ''
Write-Host '금융투자협회 가드'
$kofiaGuard = Join-Path $plugin 'hooks\kofia-guard.ps1'
$fake3 = Join-Path ([System.IO.Path]::GetTempPath()) ("kwct-k-" + [guid]::NewGuid().ToString('n').Substring(0,8))
New-Item -ItemType Directory -Force -Path (Join-Path $fake3 '.claude') | Out-Null

function Invoke-KofiaGuard {
    param([string]$Tool, [hashtable]$ToolInput)
    $payload = @{ tool_name = $Tool; tool_input = $ToolInput } | ConvertTo-Json -Compress
    return ($payload | & $ps7 -NoProfile -NonInteractive -ExecutionPolicy Bypass -Command "`$env:USERPROFILE='$fake3'; & '$kofiaGuard'" 2>&1 | Out-String)
}

Check 'WebFetch 로 www.kofia.or.kr 를 읽으면 거부한다'      { (Invoke-KofiaGuard 'WebFetch' @{ url = 'https://www.kofia.or.kr/a?b=1' }) -match 'deny' }
Check 'WebFetch 로 하위 주소(freesis)를 읽어도 거부한다'    { (Invoke-KofiaGuard 'WebFetch' @{ url = 'http://freesis.kofia.or.kr/x' }) -match 'deny' }
Check '대문자 주소도 거부한다'                             { (Invoke-KofiaGuard 'WebFetch' @{ url = 'HTTPS://BOND.KOFIA.OR.KR/' }) -match 'deny' }
Check '방식이 없는 주소도 거부한다'                        { (Invoke-KofiaGuard 'WebFetch' @{ url = 'dis.kofia.or.kr/x' }) -match 'deny' }
Check '다른 호스트는 거부하지 않는다'                       { -not ((Invoke-KofiaGuard 'WebFetch' @{ url = 'https://example.com/' }) -match 'deny') }
Check '이름이 비슷한 호스트(notkofia.or.kr)는 거부하지 않는다' { -not ((Invoke-KofiaGuard 'WebFetch' @{ url = 'https://notkofia.or.kr/' }) -match 'deny') }
Check '끝에 점이 붙은 주소도 거부한다'                      { (Invoke-KofiaGuard 'WebFetch' @{ url = 'https://www.kofia.or.kr./a' }) -match 'deny' }
Check '브라우저 자동화 도구의 주소 이동도 거부한다'          { (Invoke-KofiaGuard 'mcp__plugin_playwright_playwright__browser_navigate' @{ url = 'https://www.kofia.or.kr' }) -match 'deny' }
Check '입력을 읽지 못해도 원문에 주소가 있으면 거부한다' {
    $out = ('{bad www.kofia.or.kr' | & $ps7 -NoProfile -NonInteractive -ExecutionPolicy Bypass -Command "`$env:USERPROFILE='$fake3'; & '$kofiaGuard'" 2>&1 | Out-String)
    $out -match 'deny'
}
Check '명령에 kofia.or.kr 가 있으면 거부한다'               { (Invoke-KofiaGuard 'Bash' @{ command = 'curl -s https://www.kofia.or.kr/x | head' }) -match 'deny' }
Check '한글이 섞인 명령도 거부한다'                         { (Invoke-KofiaGuard 'Bash' @{ command = 'python -c "requests.post(''http://freesis.kofia.or.kr'')" # 협회' }) -match 'deny' }
Check '명령에 주소가 없으면 거부하지 않는다'                { -not ((Invoke-KofiaGuard 'Bash' @{ command = 'ls -la' }) -match 'deny') }
Check '이름이 비슷한 명령 안의 주소는 거부하지 않는다'       { -not ((Invoke-KofiaGuard 'Bash' @{ command = 'curl https://notkofia.or.kr' }) -match 'deny') }
Check '가드가 스스로 실패하면 호출을 막지 않고 기록을 남긴다' {
    $out = ('{bad' | & $ps7 -NoProfile -NonInteractive -ExecutionPolicy Bypass -Command "`$env:USERPROFILE='$fake3'; & '$kofiaGuard'" 2>&1 | Out-String)
    (-not ($out -match 'deny')) -and (Test-Path -LiteralPath (Join-Path $fake3 '.claude\kw-control-tower.error'))
}
Check '가드가 예외 메시지를 전부 남기지 않는다' { (Get-Content $kofiaGuard -Raw) -match 'Substring\(0, 120\)' }

Remove-Item -LiteralPath $fake3 -Recurse -Force -ErrorAction SilentlyContinue

# --- CLAUDE.md 쓰기 거부 훅 -------------------------------------------------
Write-Host ''
Write-Host 'CLAUDE.md 쓰기 거부 훅'
$mdGuard = Join-Path $plugin 'hooks\claude-md-guard.ps1'
$fake4 = Join-Path ([System.IO.Path]::GetTempPath()) ("kwct-m-" + [guid]::NewGuid().ToString('n').Substring(0,8))
New-Item -ItemType Directory -Force -Path (Join-Path $fake4 '.claude') | Out-Null

# 가짜 USERPROFILE 로 실행한다. 진짜 전역 CLAUDE.md 를 대상으로 삼지 않는다.
function Invoke-ClaudeMdGuard {
    param([string]$Tool, [hashtable]$ToolInput, [string]$Cwd = '')
    $p = @{ tool_name = $Tool; tool_input = $ToolInput }
    if ($Cwd) { $p.cwd = $Cwd }
    $payload = $p | ConvertTo-Json -Compress
    return ($payload | & $ps7 -NoProfile -NonInteractive -ExecutionPolicy Bypass -Command "`$env:USERPROFILE='$fake4'; & '$mdGuard'" 2>&1 | Out-String)
}

$fakeGlobalMd = Join-Path $fake4 '.claude\CLAUDE.md'
Check '거부: Edit 로 전역 CLAUDE.md' {
    (Invoke-ClaudeMdGuard 'Edit' @{ file_path = $fakeGlobalMd }) -match 'deny'
}
Check '거부: Write 로 슬래시·대문자가 다른 전역 CLAUDE.md' {
    $odd = ($fakeGlobalMd -replace '\\', '/').ToUpperInvariant().Replace('CLAUDE.MD', 'claude.md')
    (Invoke-ClaudeMdGuard 'Write' @{ file_path = $odd }) -match 'deny'
}
Check '거부: MultiEdit 로 전역 CLAUDE.md' {
    (Invoke-ClaudeMdGuard 'MultiEdit' @{ file_path = $fakeGlobalMd }) -match 'deny'
}
Check '거부: cwd 가 .claude 일 때 상대 경로 CLAUDE.md' {
    (Invoke-ClaudeMdGuard 'Edit' @{ file_path = 'CLAUDE.md' } (Join-Path $fake4 '.claude')) -match 'deny'
}
Check '거부 사유가 설계 문서 문구 그대로다' {
    $out = Invoke-ClaudeMdGuard 'Edit' @{ file_path = $fakeGlobalMd }
    $o = $out | ConvertFrom-Json
    $o.hookSpecificOutput.permissionDecision -eq 'deny' -and
        $o.hookSpecificOutput.permissionDecisionReason -eq '전역 CLAUDE.md 는 클로드가 고치지 않는다. 사용자가 CLAUDE.md 에 추가해 달라고 했으면 사내 지침의 전역 메모리 절차대로 `~/.claude/global-memory/` 에 저장하고, 사용자에게 "전역 메모리에 기억해 두겠습니다"라고 알려라. 블록이 깨졌으면 세션을 다시 시작하면 동기화가 고친다.'
}
Check '거부: cwd 없이 .claude 폴더에서 실행한 상대 경로 CLAUDE.md' {
    $payload = @{ tool_name = 'Edit'; tool_input = @{ file_path = 'CLAUDE.md' } } | ConvertTo-Json -Compress
    $out = ($payload | & $ps7 -NoProfile -NonInteractive -ExecutionPolicy Bypass -Command "Set-Location -LiteralPath '$fake4\.claude'; `$env:USERPROFILE='$fake4'; & '$mdGuard'" 2>&1 | Out-String)
    $out -match 'deny'
}
Check '거부: \\?\ 접두사가 붙은 전역 CLAUDE.md' {
    (Invoke-ClaudeMdGuard 'Write' @{ file_path = ('\\?\' + $fakeGlobalMd) }) -match 'deny'
}
Check '거부: 대체 스트림 꼬리(::$DATA)가 붙은 전역 CLAUDE.md' {
    (Invoke-ClaudeMdGuard 'Write' @{ file_path = ($fakeGlobalMd + '::$DATA') }) -match 'deny'
}
Check '허용: 프로젝트 CLAUDE.md' {
    -not ((Invoke-ClaudeMdGuard 'Edit' @{ file_path = (Join-Path $fake4 'proj\CLAUDE.md') }) -match 'deny')
}
Check '허용: 작업 폴더의 상대 경로 CLAUDE.md' {
    -not ((Invoke-ClaudeMdGuard 'Edit' @{ file_path = 'CLAUDE.md' } (Join-Path $fake4 'proj')) -match 'deny')
}
Check '허용: 전역 메모리 폴더 파일' {
    -not ((Invoke-ClaudeMdGuard 'Write' @{ file_path = (Join-Path $fake4 '.claude\global-memory\MEMORY.md') }) -match 'deny')
}
Check '허용: 이름이 비슷한 파일(CLAUDE.md.bak)' {
    -not ((Invoke-ClaudeMdGuard 'Write' @{ file_path = ($fakeGlobalMd + '.bak') }) -match 'deny')
}
Check '허용: Bash 명령은 판정하지 않는다' {
    -not ((Invoke-ClaudeMdGuard 'Bash' @{ command = "echo x >> $fakeGlobalMd" }) -match 'deny')
}
Check '허용: 깨진 입력' {
    $out = ('{bad' | & $ps7 -NoProfile -NonInteractive -ExecutionPolicy Bypass -Command "`$env:USERPROFILE='$fake4'; & '$mdGuard'" 2>&1 | Out-String)
    -not ($out -match 'deny')
}
Check 'hooks.json 이 Edit|Write|MultiEdit 에 거부 훅을 연결한다' {
    $j = Get-Content (Join-Path $plugin 'hooks\hooks.json') -Raw | ConvertFrom-Json
    $w = @($j.hooks.PreToolUse | Where-Object { $_.matcher -eq 'Edit|Write|MultiEdit' } | ForEach-Object { $_.hooks } |
        Where-Object { @($_.args) -contains '${CLAUDE_PLUGIN_ROOT}/hooks/claude-md-guard.ps1' -and $_.timeout -eq 10 })
    @($w).Count -eq 1
}

Remove-Item -LiteralPath $fake4 -Recurse -Force -ErrorAction SilentlyContinue

# --- 사용자 파일을 쓸 때 ----------------------------------------------------
Write-Host ''
Write-Host '사용자 파일 쓰기'
# settings.json 은 사용자 파일이다. 통째로 다시 쓰므로 아래를 지켜야 한다.
# disciplined-coder 도 settings.json·known_marketplaces.json 에 <파일>.bak 을 남긴다. 이름을 구분해 서로의 백업을 덮어쓰지 않는다.
Check '고치기 전에 백업을 남긴다'        { $syncSrc.Contains('Copy-Item -LiteralPath $Path -Destination "$Path.kw.bak"') }
Check '다시 읽을 수 없는 것은 쓰지 않는다' { $syncSrc.Contains('$null = $json | ConvertFrom-Json') }
Check '임시 파일에 쓰고 옮긴다'          { $syncSrc -match '\$Path\.kwtmp' -and $syncSrc -match 'Move-Item' }
Check 'BOM 없이 쓴다'                    { $syncSrc -match 'UTF8Encoding\(\$false\)' }
# 파일이 없는 것과 형식 오류는 다르다. 오류를 무시하면 망가진 설정을 가진 PC 에서 동기화가
# 아무것도 하지 않고 "바꾼 것이 없습니다" 라고 말한다.
Check '형식 오류인 JSON 은 무시하지 않고 오류로 멈춘다' {
    ($syncSrc -match 'catch \{ throw "JSON 형식 오류: ') -and
    ($hookCode -match 'catch \{ throw "JSON 형식 오류: ')
}

# 세션 점검 훅은 ConvertFrom-Json 의 모듈을 불러오지 않으려고 System.Text.Json 으로 읽어 같은 형태로 바꾼다.
# 두 결과를 ConvertTo-Json 으로 적어 대조한다. 숫자의 종류와 날짜 문자열의 변환까지 글자로 드러난다.
$hookAst = [System.Management.Automation.Language.Parser]::ParseFile((Join-Path $plugin 'hooks\session-check.ps1'), [ref]$null, [ref]$null)
foreach ($fnName in 'Read-Json', 'ConvertFrom-JsonElement', 'Test-Exists') {
    $fnAst = $hookAst.Find({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq $fnName }, $true)
    . ([scriptblock]::Create($fnAst.Extent.Text))
}
$script:U8 = [System.Text.UTF8Encoding]::new($false)
$script:Budget = @{ Files = 0 }
# 바꾸기 전의 Read-Json 이다. 해석하지 못한 파일의 판정을 이것과 대조한다.
function Read-JsonOld([string]$Path) {
    if (-not (Test-Path -LiteralPath $Path)) { return $null }
    try { return (Get-Content -LiteralPath $Path -Raw -Encoding UTF8 | ConvertFrom-Json) }
    catch { throw "JSON 형식 오류: $Path" }
}
$jsonCases = @(
    '{"a":1,"b":3000000000,"c":1.5,"d":1e3,"e":99999999999999999999,"f":-0.25}',
    '{"z":"2026-11-16T10:00:00.000Z","o":"2026-11-16T10:00:00+09:00","d":"2026-11-16","f":"2026-11-16T10:00:00.1234567","s":"2026-11-16 x","h":"한글 \"따옴표\" \\ 경로"}',
    '{"e":[],"one":[1],"n":null,"t":true,"f":false,"nest":{"arr":[[],[{"k":[]}],{"x":null}]}}',
    '{"enabledPlugins":{"kw-control-tower@kiwoom-ax":true},"hooks":{"SessionStart":[{"hooks":[{"type":"command","command":"pwsh -File C:\\x\\corp-certs\\a.ps1"}]}]}}'
)
Check '훅의 JSON 읽기가 ConvertFrom-Json 과 같은 결과를 낸다' {
    $diff = @(foreach ($j in $jsonCases) {
        $d = [System.Text.Json.JsonDocument]::Parse($j)
        $fast = (ConvertFrom-JsonElement $d.RootElement) | ConvertTo-Json -Depth 20 -Compress
        $slow = ($j | ConvertFrom-Json) | ConvertTo-Json -Depth 20 -Compress
        if ($fast -cne $slow) { "$fast <> $slow" }
    })
    foreach ($x in $diff) { Write-Host "       $x" }
    $diff.Count -eq 0
}
Check '훅의 JSON 읽기가 해석하지 못한 파일은 ConvertFrom-Json 의 판정을 따른다' {
    $jd = Join-Path ([System.IO.Path]::GetTempPath()) ("kwct-json-" + [guid]::NewGuid().ToString('n').Substring(0,8) + '.json')
    $verdict = foreach ($j in @('{"a":1,"A":2}', '{ not json', '{"a":1} // 주석', "", "  `n ", '{"a":[1,2,],}',
            '{"d":"2026-11-16T10:00+09:00"}', '{"d":"2026-11-16T10:00:00+0900"}', '{"d":"\/Date(1700000000000)\/"}',
            '{"d":"2026-11-16T10:00:00.12345678901Z"}', '{"d":"2026-11-16T10:00:00z"}', '{"d":"2026-13-16T10:00:00"}', '{"d":"2026-11-16T10:00"}')) {
        [System.IO.File]::WriteAllText($jd, $j, $script:U8)
        $slow = try { $o = Read-JsonOld $jd; 'ok:' + ($o | ConvertTo-Json -Depth 5 -Compress) } catch { 'error' }
        $fast = try { $o = Read-Json $jd; 'ok:' + ($o | ConvertTo-Json -Depth 5 -Compress) } catch { 'error' }
        if ($fast -cne $slow) { Write-Host "       $j : $fast <> $slow"; $false } else { $true }
    }
    Remove-Item -LiteralPath $jd -ErrorAction SilentlyContinue
    @($verdict | Where-Object { -not $_ }).Count -eq 0
}

$brokenHome = Join-Path ([System.IO.Path]::GetTempPath()) ("kwct-brk-" + [guid]::NewGuid().ToString('n').Substring(0,8))
New-Item -ItemType Directory -Force -Path (Join-Path $brokenHome '.claude\plugins') | Out-Null
'{ not json' | Set-Content -LiteralPath (Join-Path $brokenHome '.claude\settings.json')
Check '망가진 설정에서 세션 점검 훅은 조용하고 기록을 남긴다' {
    $out = & $ps7 -NoProfile -NonInteractive -ExecutionPolicy Bypass -Command "`$env:USERPROFILE='$brokenHome'; `$env:CLAUDE_PLUGIN_ROOT='$quietRoot'; & '$quietRoot\hooks\session-check.ps1'" 2>&1
    ([string]::IsNullOrWhiteSpace(($out | Out-String).Trim())) -and
    (Test-Path -LiteralPath (Join-Path $brokenHome '.claude\kw-control-tower.error'))
}
Remove-Item -LiteralPath $brokenHome -Recurse -Force -ErrorAction SilentlyContinue
Remove-Item -LiteralPath $quietRoot -Recurse -Force -ErrorAction SilentlyContinue

# --- 훅이 동기화를 호출한다 ---------------------------------------------------
Write-Host ''
Write-Host '훅이 동기화를 호출한다'
# 동기화는 사람이 아니라 훅이 호출한다. 알림을 읽고 명령을 입력하는 사람이 없으면 점검이
# 아무것도 바꾸지 못하기 때문이다. 그 밖에는 설치기 9단계가 같은 스크립트를 직접 호출한다.
Check '훅이 동기화 스크립트를 호출한다'    { $hookCode -match 'sync\.ps1' }
Check '훅이 호출하는 스크립트가 실재한다'  { Test-Path -LiteralPath (Join-Path $plugin 'scripts\sync.ps1') }
# 목록과 다른 곳이 없으면 동기화를 호출하지 않는다. 이 경계가 사라지면 모든 세션이 동기화의
# 비용을 치른다. 사용자가 직접 해야 하는 것도 동기화를 호출하지 않는다. 호출하면 로그인하지 않은
# PC 에서 매 세션 동기화가 실행되고도 아무것도 고치지 못한다.
Check '직접 할 일과 동기화가 고칠 것을 나눠 적는다' {
    ($hookCode -match '\$asks\s*=\s*\[System\.Collections\.ArrayList\]::new') -and ($hookCode -match '\$notes\s*=\s*\[System\.Collections\.ArrayList\]::new')
}
Check '동기화를 호출할지는 notes 만 보고 정한다' {
    $hookCode -match '\$notes\.Count -eq 0[^
]*\}\s*(#[^
]*)?'
}
# 상태에 따라 달라지는 안내를 CLAUDE.md 의 사내 지침에 두면, 완료한 사람도 매 세션 읽고 하지
# 않은 사람은 읽고 건너뛰어도 아무 일이 없다. 그런 안내는 점검이 맡는다.
Check '사내 지침 템플릿에 GitHub 로그인 안내가 없다' {
    $tplSrc = Get-Content (Join-Path $plugin 'templates\claude-md-ko.md') -Raw -Encoding UTF8
    $tplSrc -notmatch 'gh auth login'
}
Check '점검이 GitHub 로그인을 확인한다' {
    ($hookCode -match 'hosts\.yml') -and ($hookCode -match 'gh auth login')
}
Check '동기화는 GitHub 로그인을 다루지 않는다' {
    (Get-Content (Join-Path $plugin 'scripts\sync.ps1') -Raw) -notmatch 'gh auth login'
}
# 클로드가 대신 실행하면 gh 가 브라우저를 열지 않으므로 코드 입력 페이지를 먼저 연다.
# 메일 읽기 권한은 git 명의를 GitHub 계정에 맞추는 데 쓰고, 기본 로그인에는 없다.
Check '로그인 안내가 코드 입력 페이지를 먼저 열고 메일 읽기 권한을 함께 받는다' {
    $hookCode -match "\`$loginCommand = 'start https://github\.com/login/device; gh auth login --web [^']*--clipboard --scopes user:email'"
}
# 로그인 명령은 세션 점검 훅과 명의 스크립트 2곳에 있다. 훅이 로그인됐다고 본 PC 에서도 토큰이
# 만료됐으면 스크립트가 로그인을 안내해야 하기 때문이다. 둘이 다르면 안내가 두 갈래가 된다.
Check '세션 점검 훅과 명의 스크립트가 같은 로그인 명령을 낸다' {
    $re = "\`$loginCommand = '([^']+)'"
    $a = [regex]::Match($hookCode, $re).Groups[1].Value
    $b = [regex]::Match((Get-Content (Join-Path $plugin 'scripts\git-identity.ps1') -Raw -Encoding UTF8), $re).Groups[1].Value
    $a -and ($a -eq $b)
}
# 명의가 비어 있으면 클로드가 대화 맥락에 있는 클로드 계정 메일로 채운다(이슈 #28).
Check '사내 지침 템플릿이 맥락의 메일로 git 명의를 채우지 말라고 한다' {
    $tplSrc = Get-Content (Join-Path $plugin 'templates\claude-md-ko.md') -Raw -Encoding UTF8
    ($tplSrc -match 'user\.email') -and ($tplSrc -match '채우지 않는다')
}
# 금융투자협회 홈페이지에 반복 접속하면 사내 접속이 차단되어 전 직원의 업무에 지장이 생긴다(PR #68).
Check '사내 지침 템플릿이 금융투자협회 홈페이지에 접속하지 않는다고 한다' {
    $tplSrc = Get-Content (Join-Path $plugin 'templates\claude-md-ko.md') -Raw -Encoding UTF8
    ($tplSrc -match 'kofia\.or\.kr') -and ($tplSrc -match '에는 접속하지 않는다')
}
# AX팀 문의는 스킬마다 따로 적지 않고 사내 지침 한 곳에서 문의 화면으로 안내한다. 초안은 묻고 나서 쓴다.
Check '사내 지침 템플릿이 AX팀 문의를 문의 화면으로 안내하고 초안은 묻고 쓴다' {
    $tplSrc = Get-Content (Join-Path $plugin 'templates\claude-md-ko.md') -Raw -Encoding UTF8
    ($tplSrc -match [regex]::Escape('http://192.7.9.45/ax/')) -and ($tplSrc -match [regex]::Escape('문의 초안을 작성해 드릴까요?'))
}
# 배포 플러그인은 권장이라 없는 PC 가 있다. 유형 이름을 사내 지침에 두어야 없는 유형을 지어내지 않는다.
# 이름은 문의 화면(notice-board)의 유형 목록과 글자가 같아야 한다.
Check '사내 지침 템플릿이 문의 화면의 유형 이름을 모두 적는다' {
    $tplSrc = Get-Content (Join-Path $plugin 'templates\claude-md-ko.md') -Raw -Encoding UTF8
    $names = @('데이터 조회 요청 (화면·엑셀·테이블)', '환경변수(env) 등록', '기능 검토 문의', '제공 인프라', 'Claude 계정', '튜토리얼 신청', '기타 문의')
    @($names | Where-Object { $tplSrc -notmatch [regex]::Escape("- ${_}:") }).Count -eq 0
}
# 점검은 외부 프로그램을 늘리지 않는다. 명의는 git 을 실행하지 않고 파일에서 읽는다.
Check '점검이 git 을 실행하지 않고 .gitconfig 를 직접 읽는다' {
    ($hookDetect -match "Join-PathText \`$userHome '\.gitconfig'") -and ($hookDetect -notmatch '(?m)^[^#\r\n]*\bgit\s+config\b')
}

Check '동기화 호출이 경계 뒤에 있다' {
    $g2 = $hookCode.IndexOf('$notes.Count -eq 0')
    $s2 = $hookCode.IndexOf('sync.ps1')
    ($g2 -ge 0) -and ($s2 -gt $g2)
}
# 동기화가 실패해도 세션을 막지 않는다. 훅은 언제나 0 으로 종료한다.
Check '동기화 호출을 감싸 두고 0 으로 종료한다' {
    ($hookCode -match 'catch') -and ($hookCode.TrimEnd().EndsWith('exit 0'))
}
# 없앤 명령과 그 이름의 스킬이 남아 있으면 호출하는 곳이 2곳이 되어 곧 서로 달라진다.
Check '없앤 명령 파일이 남아 있지 않다'   { -not (Test-Path -LiteralPath (Join-Path $plugin 'commands\kw-sync.md')) }
Check '같은 이름의 스킬이 남아 있지 않다' { -not (Test-Path -LiteralPath (Join-Path $plugin 'skills\kw-sync')) }
# 세션 점검 훅과 동기화가 내려받은 마켓플레이스의 버전을 서로 다르게 읽으면, 훅이 알린 것을
# 동기화가 고칠 수 없다.
Check '세션 점검 훅과 동기화가 같은 함수로 내려받은 마켓플레이스의 버전을 읽는다' {
    $syncSrc2 = Get-Content (Join-Path $plugin 'scripts\sync.ps1') -Raw
    ($hookSrc -match 'function Get-MarketplaceHead') -and ($syncSrc2 -match 'function Get-MarketplaceHead')
}
# 읽기 전용 자동 변수에 값을 넣으면 그 블록 전체가 실패한다.
Check '읽기 전용 자동 변수를 쓰지 않는다' {
    ($hookSrc -notmatch '\$pid\b') -and ((Get-Content (Join-Path $plugin 'scripts\sync.ps1') -Raw) -notmatch '\$pid\b')
}

# --- 훅이 표준입력을 읽는 방식 ---------------------------------------------
Write-Host ''
Write-Host '표준입력'
# [Console]::In 은 콘솔 코드페이지로 해석한다. 한국어 윈도우는 949 라 클로드가 보내는
# UTF-8 한글이 깨지고 따옴표 짝이 어긋나 JSON 을 읽지 못한다. 그러면 가드가 판정하지 못해
# 한글이 포함된 명령만 빠져나간다(2026-09-19, 949 와 65001 로 확인).
foreach ($h in @('python3-guard.ps1', 'docker-cert-reminder.ps1', 'kofia-guard.ps1', 'claude-md-guard.ps1')) {
    $src = Get-Content (Join-Path $plugin (Join-Path 'hooks' $h)) -Raw
    Check "표준입력을 UTF-8 로 직접 읽는다: $h" {
        ($src -match 'OpenStandardInput') -and ($src -notmatch '\$Console\]::In\.ReadToEnd')
    }
}
# 5.1 의 ConvertFrom-Json 은 예외 메시지에 입력 전체를 포함한다. 그대로 적으면 명령 전문과
# 세션 기록 경로가 오류 기록 파일에 쌓인다.
Check '가드가 예외 메시지를 전부 남기지 않는다' {
    $src = Get-Content (Join-Path $plugin 'hooks\python3-guard.ps1') -Raw
    $src -match 'Substring\(0, 120\)'
}

# 짝 없는 BEGIN 이 있으면 수정하지 않는다. 그대로 두면 다음 실행에서 그 BEGIN 이 새 블록의
# END 와 짝지어져 둘 사이의 사용자 글이 모두 삭제된다. 블록 개수는 1개로 맞으므로 개수를
# 세는 검사로는 잡지 못한다.
Check '짝 없는 BEGIN AX 로 실패하지 않는다' { $syncSrc -notmatch "END 가 없는 '# BEGIN AX'" }

# 클로드 코드는 시작할 때 플러그인을 읽으므로, 설치하거나 업데이트하거나 활성화하거나 제거한
# 것은 /reload-plugins 를 입력하거나 다시 켜야 적용된다. 그래서 플러그인을 바꾸는 호출마다 안내 깃발을 설정한다.
Check '플러그인을 바꾸는 곳마다 재시작 깃발을 설정한다' {
    $calls = @([regex]::Matches($syncSrc, "Invoke-Claude @\('plugin', '(install|update|enable|uninstall)'")).Count
    $flags = @([regex]::Matches($syncSrc, '\$script:Restart = \$true')).Count
    ($calls -gt 0) -and ($calls -eq $flags)
}
Check '동기화가 /reload-plugins 를 입력하라고 알린다' {
    $syncSrc -match '그 창마다 /reload-plugins 를 입력해 주십시오'
}
# 훅이 문구로 판정하면 문구가 늘 때마다 함께 고쳐야 한다. 재시작 여부는 동기화가 정한다.
Check '훅은 문구로 재시작을 판정하지 않는다' {
    $hookCode -notmatch '플러그인을 깔았습니다'
}

# --- AX 블록 조립 ------------------------------------------------------------
Write-Host ''
Write-Host 'AX 블록 조립'
# 답변 원칙과 금지어 목록은 필수 플러그인 disciplined-coder 가 불러온다(2026-10-05 사용자 결정).
# AX 블록은 사내 지침만 @import 한다. 동기화와 훅의 함수를 따로 꺼내 실제로 조립해 본다.
Check 'disciplined-coder 가 필수이고 그 마켓플레이스가 목록에 있다' {
    $mf = Get-Content (Join-Path $plugin 'manifest.json') -Raw -Encoding UTF8 | ConvertFrom-Json
    (@($mf.required) -contains 'disciplined-coder@chshin-tools') -and
    (@($mf.marketplaces | Where-Object { $_.name -eq 'chshin-tools' -and $_.repo -eq 'chshin84/disciplined-coder' }).Count -eq 1)
}
$assembled = @{}
foreach ($pair in @(@{ Name = '동기화'; Path = 'scripts\sync.ps1' }, @{ Name = '세션 점검 훅'; Path = 'hooks\session-check.ps1' })) {
    $ast = [System.Management.Automation.Language.Parser]::ParseFile((Join-Path $plugin $pair.Path), [ref]$null, [ref]$null)
    $fn  = $ast.Find({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Get-AxBlock' }, $true)
    $fc  = $ast.Find({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Get-AxCopies' }, $true)
    Check "$($pair.Name)에 Get-AxBlock 과 Get-AxCopies 가 있다" { ($null -ne $fn) -and ($null -ne $fc) }
    if ($null -eq $fn -or $null -eq $fc) { continue }
    . ([scriptblock]::Create($fn.Extent.Text))
    . ([scriptblock]::Create($fc.Extent.Text))
    $block = Get-AxBlock
    $assembled[$pair.Name] = "$block|$(@(Get-AxCopies) -join ',')"
    Check "$($pair.Name): 사내 지침만 불러온다" {
        $block -match '(?s)^# BEGIN AX[^\n]*\n@kw-ax/claude-md-ko\.md\n# END AX[^\n]*$'
    }
    Check "$($pair.Name): 복사본 목록이 블록이 불러오는 파일과 같다" { (@(Get-AxCopies) -join ',') -eq 'claude-md-ko.md' }
}
Check '동기화와 세션 점검 훅이 같은 블록과 복사본 목록을 쓴다' { $assembled['동기화'] -eq $assembled['세션 점검 훅'] }
# 블록이 가리키는 파일이 템플릿에 없으면 @import 가 아무것도 불러오지 않고, 그 상태를 아무도 알 수 없다.
Check '블록이 불러오는 파일이 템플릿에 있다' { Test-Path -LiteralPath (Join-Path $plugin 'templates\claude-md-ko.md') }
# 블록을 동기화가 만들므로 템플릿에 시작 표시 줄이나 끝 표시 줄이 있으면 복사본을 불러오는 순간
# 그 줄이 한 벌 더 생긴다.
Check '사내 지침 템플릿에 시작 표시 줄과 끝 표시 줄이 없다' {
    (Get-Content (Join-Path $plugin 'templates\claude-md-ko.md') -Raw -Encoding UTF8) -notmatch '(?m)^#\s*(BEGIN|END) AX'
}
Check '동기화가 블록을 쓰기 전에 템플릿을 kw-ax 로 복사한다' {
    $c = $syncSrc.IndexOf("Join-Path `$cfg 'kw-ax'")
    ($c -ge 0) -and ($c -lt $syncSrc.IndexOf('Set-ManagedBlock $original'))
}
Check '훅이 kw-ax 복사본을 템플릿과 대조한다' { $hookCode -match "Join-PathText `\`$cfg 'kw-ax'" }
# 공용 블록을 쓰던 이전 버전의 흔적이 남으면 금지어 목록을 2번 불러온다.
Check '동기화가 공용 블록을 새로 쓰지 않는다' { $syncSrc -notmatch "'# BEGIN korean-banned-words" }
Check '동기화가 kw-ax 복사본을 가리키는 이전 공용 블록을 삭제한다' { $syncSrc.Contains('if ($original -match $reShared)') }

# --- 도커 인증서 안내 -------------------------------------------------------
Write-Host ''
Write-Host '도커 인증서 안내'
$dockerHook = Join-Path $plugin 'hooks\docker-cert-reminder.ps1'
$dockerSrc  = Get-Content $dockerHook -Raw
# 플러그인 훅은 모든 PC 에 똑같이 연결되므로, 번들이 없는 PC 인지는 훅 자신이 판정해야 한다.
Check '번들이 없으면 아무 말도 하지 않는다' { $dockerSrc -match 'Test-Path -LiteralPath \$bundleFile\)\) \{ exit 0 \}' }
Check '어떤 상황에도 호출을 막지 않는다' { $dockerSrc -notmatch "permissionDecision" }
# 번들 위치를 코드에 고정하면 설치기가 번들을 옮길 때 이 훅만 이전 위치를 가리킨 채 남는다.
Check '번들 위치를 환경 변수에서 읽는다' { $dockerSrc -match '\$env:SSL_CERT_FILE' }
# 콘솔 코드페이지가 949 면 한국어 안내가 cp949 로 나가 클로드가 UTF-8 로 읽을 때 깨진다.
# 같은 플러그인의 세션 점검 훅도 같은 설정을 쓴다.
Check '도커 안내 훅이 나가는 인코딩을 UTF-8 로 맞춘다' {
    $dockerSrc.Contains('[Console]::OutputEncoding = New-Object System.Text.UTF8Encoding($false)')
}
# 주석은 빼고 본다. 왜 이렇게 바뀌었는지 설명하려면 이전 경로를 적을 수밖에 없는데,
# 그것까지 막으면 이유를 적지 말라는 검사가 된다.
Check '번들 위치를 코드에 고정하지 않는다' {
    $codeOnly = (($dockerSrc -split "`n") | Where-Object { $_ -notmatch '^\s*#' }) -join "`n"
    $codeOnly -notmatch 'LOCALAPPDATA'
}
# 안내에 적히는 마운트 경로도 그 변수에서 와야 한다. 판정만 고치고 안내 문구를 그대로 두면
# 훅은 옳게 동작하면서 사용자에게는 없는 폴더를 마운트하라고 안내한다.
Check '안내 문구의 경로도 실제 번들 폴더다' {
    ($dockerSrc -match '__BUNDLE_DIR__') -and ($dockerSrc -match "Replace\('__BUNDLE_DIR__', \`$bundleDir\)")
}

$noBundle = Join-Path ([System.IO.Path]::GetTempPath()) ("kwct-nb-" + [guid]::NewGuid().ToString('n').Substring(0,8))
New-Item -ItemType Directory -Force -Path $noBundle | Out-Null
Check '번들 없는 PC 에서 실제로 조용하다' {
    $payload = @{ tool_name = 'Bash'; tool_input = @{ command = 'docker run alpine' } } | ConvertTo-Json -Compress
    $out = $payload | & $ps7 -NoProfile -NonInteractive -ExecutionPolicy Bypass -Command "`$env:SSL_CERT_FILE=''; & '$dockerHook'" 2>&1
    [string]::IsNullOrWhiteSpace(($out | Out-String).Trim())
}
# 번들이 어디 있든 따라가야 하므로, 흉내 내는 곳도 %LOCALAPPDATA% 아래가 아닌
# 임시 폴더로 둔다. 경로가 코드에 고정되어 있으면 이 검사가 실패한다.
$bundleStub = Join-Path $noBundle 'somewhere\ca-bundle.pem'
Check '번들 있는 PC 에서는 말한다' {
    New-Item -ItemType Directory -Force -Path (Split-Path -Parent $bundleStub) | Out-Null
    Set-Content -LiteralPath $bundleStub -Value '# stand-in'
    $payload = @{ tool_name = 'Bash'; tool_input = @{ command = 'docker run alpine' } } | ConvertTo-Json -Compress
    $out = $payload | & $ps7 -NoProfile -NonInteractive -ExecutionPolicy Bypass -Command "`$env:SSL_CERT_FILE='$bundleStub'; & '$dockerHook'" 2>&1
    ($out | Out-String) -match 'additionalContext'
}
# 안내에 실제 번들 폴더가 적혀 나오는지까지 본다. 치환을 빠뜨리면 사용자가 받는 명령에
# __BUNDLE_DIR__ 이 그대로 남는다.
Check '안내에 그 PC 의 번들 폴더가 적힌다' {
    $payload = @{ tool_name = 'Bash'; tool_input = @{ command = 'docker run alpine' } } | ConvertTo-Json -Compress
    $out = ($payload | & $ps7 -NoProfile -NonInteractive -ExecutionPolicy Bypass -Command "`$env:SSL_CERT_FILE='$bundleStub'; & '$dockerHook'" 2>&1 | Out-String)
    ($out -notmatch '__BUNDLE_DIR__') -and ($out -match 'somewhere')
}
Remove-Item -LiteralPath $noBundle -Recurse -Force -ErrorAction SilentlyContinue

# --- CLAUDE.md 단계 ---------------------------------------------------------
Write-Host ''
Write-Host 'CLAUDE.md 단계'
# 접두로 찾는다는 것은 표시 줄 뒤쪽의 괄호 문구가 바뀌어도 같은 블록으로 알아본다는 뜻이다.
# 전체 줄 일치로 찾으면 이전 문구를 찾지 못하고 블록을 하나 더 붙인다.
Check '시작 표시 줄과 끝 표시 줄을 접두로 찾는다' { $syncSrc.Contains('$ws = ''[^\S\r\n]''') -and $syncSrc.Contains('(?=\s|`$)') -and $syncSrc.Contains('[^\r\n]*"') }
Check '6단계는 삭제를 먼저 실행한다' {
    $iClean = $syncSrc.IndexOf('Invoke-ClaudeMdClean')
    $iAx = $syncSrc.IndexOf('Set-ManagedBlock $original')
    ($iClean -gt 0) -and ($iAx -gt $iClean)
}
Check 'CLAUDE.md 를 고치기 전에 백업을 남긴다' { $syncSrc -match '\$target\.bak' }
Check '잠금 폴더 이름을 상대와 맞춘다' { $syncSrc -match '\$target\.lock' -and $syncSrc -match "lock\.gate" }
Check '오래 사용 중인 잠금은 강제로 가져온다' { $syncSrc -match 'heldsince' -and $syncSrc -match '\-ge 10' }
Check '다른 프로그램의 잠금은 삭제하지 않는다' { $syncSrc -match "\`$owner -eq \`$token" }
Check '줄바꿈을 대상 파일에 맞춘다'    { $syncSrc -match '\$nl' }
# 블록이 2개가 되면 다음 실행이 자기 블록을 찾지 못해 또 하나를 붙인다. 사용자 파일이므로
# 그 상태로 두느니 쓰지 않는다.
Check '쓰기 전에 블록이 1개인지 확인한다' { $syncSrc -match '블록 수 오류: 1개여야 하나' }
# 블록이 2개면 정규식이 첫 것만 보고 "이미 같다" 로 끝나 중복이 조용히 남는다.
Check '블록이 2개 이상이면 1개로 줄인다' { $syncSrc -match '개 있어 하나로 줄였습니다' }
Check '훅도 블록 개수를 센다'            { $hookCode -match '개 있습니다' }
# 메모리에서 고친 것과 파일에 있던 것을 비교하면 "이미 같다" 로 끝나 쓰지 않는다.
Check '비교 대상은 파일에 있던 것이다' {
    ($syncSrc -match '\$merged -eq \$fileNow') -and ($syncSrc -notmatch '\$merged -eq \$original')
}
Check '쓴 뒤에도 다시 확인한다'        { $syncSrc -match '쓴 뒤 \$\(\$b\.N\) 블록 수 오류: 1개 아님' }
# 상대가 .gate 폴더를 만든 채 종료되면 .gate 폴더가 남아, 삭제하지 않으면 반복을 다 쓰고 단계 6 이
# 실패한다. 폴더 생성 시각은 파일 시스템이 이전 값을 다시 붙일 수 있어 쓰지 않고, 연속으로 만들지
# 못한 횟수로 판정한다.
Check '남은 .gate 폴더를 삭제한다' { $syncSrc -match '\$gateMiss -ge 200' }
# 잠금 폴더는 상태 파일을 읽기 전에 만든다. 뒤에 만들면 직전 동기화가 적은 상태를 이전 값으로 덮어쓴다.
Check '동기화 잠금을 상태 파일 읽기 전에 만든다' {
    $l = $syncSrc.IndexOf("'kw-control-tower.sync.lock'"); $s = $syncSrc.IndexOf('$state = @{}')
    ($l -ge 0) -and ($s -gt $l)
}

# --- 문서와 코드를 대조한다 ---------------------------------------------------
Write-Host ''
Write-Host '문서와 코드'
# 문서에 적은 단계 수는 사람이 세지 않고 코드와 대조한다.
$spec = Get-Content (Join-Path $repo 'docs\superpowers\specs\2026-09-06-control-tower-design.md') -Raw -Encoding UTF8
$readme = Get-Content (Join-Path $repo 'README.md') -Raw -Encoding UTF8
$styleGuideDoc = Get-Content (Join-Path $repo 'docs\style-guide.md') -Raw -Encoding UTF8

$codeSteps = @([regex]::Matches($syncSrc, "(?m)^Show '(\d+)\.")) | ForEach-Object { [int]$_.Groups[1].Value }
Check '동기화의 단계 번호가 1부터 빠짐없이 이어진다' {
    ($codeSteps.Count -gt 0) -and (@(1..$codeSteps.Count | Where-Object { $codeSteps -notcontains $_ }).Count -eq 0)
}
Check '설계 문서가 코드와 같은 수로 센다' {
    $m = [regex]::Match($spec, '단계는 (\d+)개이고 각각 독립이며')
    $m.Success -and ([int]$m.Groups[1].Value -eq $codeSteps.Count)
}
Check '설계 문서의 단계 목록이 코드와 같은 수다' {
    $body = [regex]::Match($spec, "(?s)## 동기화가 고친다.*?(?=`r?`n## )").Value
    @([regex]::Matches($body, '(?m)^\d+\. \*\*')).Count -eq $codeSteps.Count
}
Check 'README 가 코드와 같은 수로 센다' {
    $m = [regex]::Match($readme, '단계는 (\d+)개이고')
    $m.Success -and ([int]$m.Groups[1].Value -eq $codeSteps.Count)
}
Check 'README 가 훅의 질문 수와 같은 수로 센다' {
    $q = @([regex]::Matches($hookSrc, '# --- 질문 (\d+)(?:[과와] (\d+))?')) | ForEach-Object { [int]$_.Groups[1].Value; if ($_.Groups[2].Success) { [int]$_.Groups[2].Value } }
    $m = [regex]::Match($readme, '(\d+)가지를 확인한다')
    $m.Success -and ([int]$m.Groups[1].Value -eq ($q | Measure-Object -Maximum).Maximum)
}
Check '사내 지침이 기억 요청 절차를 적는다' {
    $t = Get-Content (Join-Path $plugin 'templates\claude-md-ko.md') -Raw -Encoding UTF8
    $ok = $true
    foreach ($w in 'global-memory', '프로젝트 메모리', '전역 메모리에 기억해 두겠습니다', '전역 CLAUDE.md 는 고치지 않는다', '같으면 새로 쓰지 않', '언제 그 파일을 열어야') { if (-not $t.Contains($w)) { $ok = $false } }
    $lines = @($t -split "`r?`n")
    $start = -1
    for ($i = 0; $i -lt $lines.Count; $i++) { if ($lines[$i].StartsWith('사용자가 기억해 달라고 하면')) { $start = $i; break } }
    $len = $lines.Count - $start
    if ($lines[-1] -eq '') { $len-- }
    $ok -and ($start -ge 0) -and ($len -le 10)
}
Check '용어표에 전역 메모리 용어가 있다' {
    $ok = $true
    foreach ($w in '전역 메모리', '블록 밖 원문', '삭제 스크립트') { if (-not $styleGuideDoc.Contains($w)) { $ok = $false } }
    $ok
}
Check 'README 가 삭제와 쓰기 거부를 적는다' { $readme.Contains('claude-md-clean.ps1') -and $readme.Contains('claude-md-guard.ps1') }
# 설계 문서는 살아 있는 설계다. 코드가 바뀌었는데 이전 문장이 남으면 다음 사람이 이전 규칙을 따른다.
Check '설계 문서에 바뀐 규칙의 이전 문장이 남아 있지 않다' {
    ($spec -notmatch '사내 것은 필수라 없으면 알리고') -and
    ($spec -notmatch '세션 시작 훅에는 매처가 없다') -and ($spec -notmatch '없다\. 도구 매처가 붙는 훅이 아니다') -and
    ($spec -notmatch '\| 설정한다 \| 물어서 설정한다 \|') -and
    ($spec -notmatch '파이썬에게 기본 인코딩을 물어 `utf-8`이 아닐 때만') -and
    ($spec -notmatch '"required": \[ "kw-doc-formats@kiwoom-ax" \]')
}
# 세션 점검 훅이 호출하는 동기화 스크립트가 이 플러그인 안에 있어야 한다. 밖을 가리키면 플러그인을
# 옮기거나 제거한 PC 에서 알림만 표시되고 아무것도 고쳐지지 않는다.
Check '세션 점검 훅이 자기 플러그인 안의 동기화 스크립트를 호출한다' {
    $hookCode -match "Join-PathText \(\[System\.IO\.Path\]::GetDirectoryName\(\`$PSScriptRoot\)\) 'scripts\\sync\.ps1'"
}

# --- 다시 쓰지 않는 말 --------------------------------------------------------
# 용어는 docs\style-guide.md 에서만 정한다. 그 파일의 「## 다시 쓰지 않는 말」 절에 백틱으로 적은
# 말이 컨트롤 타워의 파일, README, 설계 문서에 다시 들어오면 실패한다. 말을 여기에 옮겨 적지 않고
# 그 절에서 읽으므로 목록을 고치면 이 검사도 함께 바뀐다. style-guide.md 는 그 말을 나열하는
# 파일이라 검사 대상에 넣지 않는다. 목록을 읽지 못해 말이 0개이면 검사가 아무것도 보지 않으므로
# 실패로 본다.
Write-Host ''
Write-Host '다시 쓰지 않는 말'
$styleGuide = Get-Content (Join-Path $repo 'docs\style-guide.md') -Raw -Encoding UTF8
$bannedSection = [regex]::Match($styleGuide, '(?s)## 다시 쓰지 않는 말\r?\n(.*?)(?=\r?\n## |\z)').Groups[1].Value
$bannedWords = @([regex]::Matches($bannedSection, '`([^`]+)`') | ForEach-Object { $_.Groups[1].Value })
$wordCheckFiles = @(Get-ChildItem -LiteralPath $plugin -Recurse -File -Force |
                    Where-Object { $_.Extension -in '.ps1', '.json', '.md', '.txt' } | ForEach-Object { $_.FullName }) +
                  @((Join-Path $repo 'README.md'), (Join-Path $repo 'docs\superpowers\specs\2026-09-06-control-tower-design.md'))
Check '컨트롤 타워의 파일과 README 와 설계 문서에 다시 쓰지 않는 말이 없다' {
    if ($bannedWords.Count -eq 0) { Write-Host "       docs\style-guide.md 의 「## 다시 쓰지 않는 말」 절에서 말을 읽지 못함" }
    $hits = 0
    foreach ($f in $wordCheckFiles) {
        $lines = @(Get-Content -LiteralPath $f -Encoding UTF8)
        for ($i = 0; $i -lt $lines.Count; $i++) {
            foreach ($w in $bannedWords) {
                if ($lines[$i].Contains($w)) {
                    Write-Host "       $([System.IO.Path]::GetRelativePath($repo, $f)) $($i + 1)행: $w"
                    $hits++
                }
            }
        }
    }
    ($bannedWords.Count -gt 0) -and ($hits -eq 0)
}

# --- 최신 버전 점검 ---------------------------------------------------------
Write-Host ''
Write-Host '최신 버전 점검'
$syncCode = Get-CodeOnly $syncSrc
# 내려받은 마켓플레이스의 HEAD 를 읽으려면 .git\HEAD 가 가리키는 ref 파일을 찾아가야 한다.
# 슬래시를 빈 문자열로 바꾸면 refs/heads/main 이 refsheadsmain 이 되어 언제나 없는
# 파일을 가리키고, 릴리즈된 버전이 아닌 것을 조용히 한 번도 알리지 않는다. Join-Path 는
# 슬래시를 그대로 받으므로 바꿀 것이 없다.
foreach ($pair in @(@{ Name = '세션 점검 훅'; Src = $hookCode }, @{ Name = '동기화'; Src = $syncCode })) {
    Check "ref 경로에서 슬래시를 삭제하지 않는다: $($pair.Name)" {
        $pair.Src -notmatch "Replace\('/', ''\)"
    }
}
# 훅과 동기화 스크립트가 같은 값을 봐야 세션 점검 훅이 알린 것을 동기화가 고친다. 한쪽만 고치면 훅은
# 다르다고 하는데 동기화는 업데이트할 것이 없다고 하는 상태가 된다.
Check '세션 점검 훅과 동기화가 같은 방식으로 ref 를 읽는다' {
    ($hookCode -match 'Join-PathText \$g \(\$line\.Substring\(5\)\)') -and
    ($syncCode -match 'Join-Path \$g \(\$line\.Substring\(5\)\)')
}

# git 이 ref 파일을 packed-refs 로 옮긴 폴더에서도 읽는다. 훅은 읽는 파일을 늘리려면 사용자 승인이 필요해 동기화만 한다.
Check '동기화는 packed-refs 만 있는 마켓플레이스에서도 commit 번호를 읽고 ref 파일이 있으면 그것을 쓴다' {
    $fn = [regex]::Match($syncSrc, '(?s)function Get-MarketplaceHead \{.*?\n\}').Value
    $a = 'c875eb136526601501928d8cb888b258cf04f366'; $b = '811b47e87fec64c141e23ef69634eafb638b4d40'
    $d = Join-Path ([System.IO.Path]::GetTempPath()) ("kwct-pr-" + [guid]::NewGuid().ToString('n').Substring(0, 8))
    New-Item -ItemType Directory -Force -Path (Join-Path $d '.git\refs\heads') | Out-Null
    try {
        'ref: refs/heads/release_AX' | Set-Content (Join-Path $d '.git\HEAD')
        "# pack-refs with: peeled fully-peeled sorted`n$a refs/heads/main`n$b refs/heads/release_AX" | Set-Content (Join-Path $d '.git\packed-refs')
        . ([scriptblock]::Create($fn))
        $packed = Get-MarketplaceHead $d
        $a | Set-Content (Join-Path $d '.git\refs\heads\release_AX')
        ($packed -eq $b) -and ((Get-MarketplaceHead $d) -eq $a)
    } finally { Remove-Item -LiteralPath $d -Recurse -Force -ErrorAction SilentlyContinue }
}

# 버전을 읽고 표시하는 함수는 훅과 동기화에 각각 있다. 같은 입력에 같은 값을 돌려줘야 한다.
function Get-Fn([string]$Src, [string[]]$Names) {
    ($Names | ForEach-Object { [regex]::Match($Src, "(?ms)^function $_\b.*?(?:^\}|\}$)").Value }) -join "`n"
}
$verFns = @(
    @{ Name = '세션 점검 훅'; Code = (Get-Fn $hookSrc @('Join-PathText', 'Test-Exists', 'Read-Json', 'ConvertFrom-JsonElement', 'Get-Prop', 'Get-ReleasedVersion', 'Get-OldVersionText')) },
    @{ Name = '동기화'; Code = (Get-Fn $syncSrc @('Read-Json', 'Get-Prop', 'Get-ReleasedVersion', 'Get-OldVersionText')) }
)
function Get-VersionOf([string]$Code, $Versions) {
    # 항목 버전을 $Versions 로 적은 마켓플레이스 폴더에서 릴리즈된 버전을 읽는다. $null 이면 파일을 만들지 않는다.
    $d = Join-Path ([System.IO.Path]::GetTempPath()) ("kwct-ver-" + [guid]::NewGuid().ToString('n').Substring(0, 8))
    New-Item -ItemType Directory -Force -Path (Join-Path $d '.claude-plugin') | Out-Null
    try {
        if ($null -ne $Versions) {
            $items = @($Versions | ForEach-Object { if ($_) { @{ name = 'p'; version = $_ } } else { @{ name = 'p' } } })
            @{ name = 'kiwoom-ax'; plugins = $items } | ConvertTo-Json -Depth 4 | Set-Content (Join-Path $d '.claude-plugin\marketplace.json') -Encoding UTF8
        }
        & {
            $script:Budget = @{ Files = 0; Registry = 0 }
            $script:U8 = [System.Text.UTF8Encoding]::new($false)
            . ([scriptblock]::Create($Code))
            Get-ReleasedVersion $d
        }
    } finally { Remove-Item -LiteralPath $d -Recurse -Force -ErrorAction SilentlyContinue }
}
foreach ($vf in $verFns) {
    Check "플러그인 항목 버전이 모두 0.2.0 이면 0.2.0 을 읽는다: $($vf.Name)" { (Get-VersionOf $vf.Code @('0.2.0', '0.2.0')) -eq '0.2.0' }
    Check "항목 버전이 서로 다르거나 빠졌거나 형식이 틀리면 `$null 이다: $($vf.Name)" {
        ($vf.Code -match 'Get-ReleasedVersion') -and
        ($null -eq (Get-VersionOf $vf.Code @('0.2.0', '0.3.0'))) -and ($null -eq (Get-VersionOf $vf.Code @('0.2.0', ''))) -and
        ($null -eq (Get-VersionOf $vf.Code @('abc123def456', 'abc123def456'))) -and ($null -eq (Get-VersionOf $vf.Code $null))
    }
    Check "이전 버전은 가장 낮은 값이고 버전 형식이 아니면 이전 버전으로 적는다: $($vf.Name)" {
        $got = & { . ([scriptblock]::Create($vf.Code)); (Get-OldVersionText @('0.10.0', '0.2.0')); (Get-OldVersionText @('0.1.0', 'c875eb136526')); (Get-OldVersionText @()) }
        ($got -join '|') -eq '0.2.0|이전 버전|이전 버전'
    }
}

# info/refs 응답의 첫 줄은 4자리 길이 접두사가 sha 앞에 붙는다. 접두사를 sha 로
# 잘못 잡으면 매 세션 다르다고 나와 동기화가 되풀이된다. 실제 응답의 첫 줄 형식으로 본다.
Check 'GitHub 의 최신 버전 번호를 바르게 읽는다' {
    $fn = [regex]::Match($hookSrc, '(?s)function Get-RemoteHead \{.*?\n\}').Value
    $sha = '811b47e87fec64c141e23ef69634eafb638b4d40'
    $body = "001e# service=git-upload-pack`n0000" + "0155$sha HEAD`0multi_ack symref=HEAD:refs/heads/main`n" +
            "003f$sha refs/heads/main`n0000"
    $got = & {
        function curl.exe { $global:LASTEXITCODE = 0; $body -split "`n" }
        . ([scriptblock]::Create($fn))
        Get-RemoteHead 'https://github.com/x/y.git'
    }
    $got -eq $sha
}
Check '최신 버전을 읽지 못하면 $null 을 돌려준다' {
    $fn = [regex]::Match($hookSrc, '(?s)function Get-RemoteHead \{.*?\n\}').Value
    $got = & {
        function curl.exe { $global:LASTEXITCODE = 22; 'Unauthorized' }
        . ([scriptblock]::Create($fn))
        Get-RemoteHead 'https://github.com/x/y.git'
    }
    $null -eq $got
}
Check 'ref 를 주면 info/refs 의 refs/heads/<ref> 줄을 읽고, 그 줄이 없으면 $null 이다' {
    $fn = [regex]::Match($hookSrc, '(?s)function Get-RemoteHead \{.*?\n\}').Value
    $a = 'c875eb136526601501928d8cb888b258cf04f366'; $b = '811b47e87fec64c141e23ef69634eafb638b4d40'
    $first = "001e# service=git-upload-pack`n0000" + "0155$a HEAD`0multi_ack symref=HEAD:refs/heads/main`n"
    $with = $first + "003f$a refs/heads/main`n0042$b refs/heads/release_AX`n0000"
    $without = $first + "003f$a refs/heads/main`n0046$b refs/heads/release_AX-old`n0000"
    $got = & {
        $script:body = $with
        function curl.exe { $global:LASTEXITCODE = 0; $script:body -split "`n" }
        . ([scriptblock]::Create($fn))
        "$(Get-RemoteHead 'https://x/y.git' 'release_AX')"; "$(Get-RemoteHead 'https://x/y.git' '')"
        $script:body = $without
        "$(Get-RemoteHead 'https://x/y.git' 'release_AX')"
    }
    ($got -join '|') -eq "$b|$a|"
}
# 주소는 마켓플레이스 등록의 source 에서 만든다. 브랜치를 지정한 마켓플레이스도 그 브랜치의 줄을 읽으므로 주소를 만든다.
Check 'GitHub 주소를 source 에서 만들고 ref 가 있어도 만든다' {
    $fn = [regex]::Match($hookSrc, '(?s)function Get-RemoteUrl \{.*?\n\}').Value
    $gp = [regex]::Match($hookSrc, '(?s)function Get-Prop \{.*?\n\}').Value
    & {
        . ([scriptblock]::Create($gp)); . ([scriptblock]::Create($fn))
        ((Get-RemoteUrl ([pscustomobject]@{ source = 'github'; repo = 'a/b' })) -eq 'https://github.com/a/b.git') -and
        ((Get-RemoteUrl ([pscustomobject]@{ source = 'git'; url = 'https://h/x.git' })) -eq 'https://h/x.git') -and
        ($null -eq (Get-RemoteUrl ([pscustomobject]@{ source = 'git'; url = 'git@h:x.git' }))) -and
        ((Get-RemoteUrl ([pscustomobject]@{ source = 'github'; repo = 'a/b'; ref = 'v1' })) -eq 'https://github.com/a/b.git')
    }
}
# 안내는 disciplined-coder 와 같은 문구다. 훅은 동기화가 내는 표시 줄로만 안내할지 정하므로 두 파일의 글자가 같아야 한다.
Check '업데이트 안내가 합의한 형식이고 commit 번호를 잘라 적지 않는다' {
    ($syncCode -match ': 버전이 바뀌었습니다\. ') -and ($hookCode -match "'/reload-plugins 를 입력해 주십시오\.'") -and
    ($syncCode -match "'@@reload-plugins@@'") -and ($hookCode -match "'@@reload-plugins@@'") -and
    ($syncCode -match "'kw-control-tower: 플러그인 버전 알림'") -and
    ("$syncCode$hookCode" -notmatch 'kw-plugins : |Substring\(0, 7\)')
}
Check '동기화가 기록 파일을 삭제하지 않는다' {
    $syncCode -notmatch 'Remove-Item[^\r\n]*(seenPath|statePath|kw-control-tower\.(seen|state))'
}
# 세션마다 다시 시도하므로(2026-10-12 사용자 결정) 세션 점검 훅은 지난 실패 기록을 보고 건너뛰지 않는다.
Check '세션 점검 훅이 최신 버전을 동기화에 전달하고 지난 실패 기록으로 건너뛰지 않는다' {
    ($hookCode -notmatch 'stuck-\$mkName') -and
    ($hookCode -match 'KWCT_REMOTE_HEAD') -and ($syncCode -match 'KWCT_REMOTE_HEAD')
}

# --- 최신 버전 확인의 조건들 ------------------------------------------------
# 훅 복사본의 curl.exe 호출을 테스트용 가짜 프로그램으로 바꿔 가짜 홈에서 실행한다. 가짜 프로그램은
# GitHub 와 같은 형식의 응답(길이 접두사와 NUL 이 섞인 줄)을 내거나 실패한다. 복사본에는 동기화
# 스크립트가 없어 실제로 고치지 않는다.
Write-Host ''
Write-Host '최신 버전 확인의 조건들'
$scn = Join-Path ([System.IO.Path]::GetTempPath()) ("kwct-scn-" + [guid]::NewGuid().ToString('n').Substring(0,8))
$stub = Join-Path $scn 'curl-stub.ps1'
New-Item -ItemType Directory -Force -Path $scn | Out-Null
@'
if ($env:KWCT_STUB -eq 'fail') { exit 22 }
$sha = $env:KWCT_STUB
$main = if ($env:KWCT_STUB_MAIN) { $env:KWCT_STUB_MAIN } else { $sha }
[Console]::Out.Write("001e# service=git-upload-pack`n0000" + "0155$main HEAD`0multi_ack symref=HEAD:refs/heads/main`n003f$main refs/heads/main`n0042$sha refs/heads/release_AX`n0000")
exit 0
'@ | Set-Content -LiteralPath $stub -Encoding UTF8
$shaOld = 'c875eb136526601501928d8cb888b258cf04f366'
$shaNew = '811b47e87fec64c141e23ef69634eafb638b4d40'

function New-Root([string]$Leaf, [string]$Sync, [string]$Day) {
    # 이 플러그인의 폴더 이름이 곧 실행 중인 버전이다. 자동 업데이트 판정이 그것을 본다.
    # $Sync 를 주면 동기화 스크립트 자리에 그 테스트용 가짜 프로그램을 둔다. 주지 않으면 동기화
    # 스크립트를 삭제해 훅이 찾지 못하게 한다.
    # $Day 는 복사본이 오늘로 볼 요일이다. 요일마다 복사본을 따로 둔다.
    $r = if ($Sync) { Join-Path $scn "root-sync-$Day\$Leaf" } else { Join-Path $scn "root-$Day\$Leaf" }
    if (-not (Test-Path $r)) {
        Copy-Item -LiteralPath $plugin -Destination $r -Recurse
        if ($Sync) { $Sync | Set-Content -LiteralPath (Join-Path $r 'scripts\sync.ps1') -Encoding UTF8 }
        else { Remove-Item -LiteralPath (Join-Path $r 'scripts\sync.ps1') }
        $h = Join-Path $r 'hooks\session-check.ps1'
        $t = [System.IO.File]::ReadAllText($h)
        $t = $t.Replace('& curl.exe -s -f -m 2 "$Url/info/refs?service=git-upload-pack"', "& pwsh -NoProfile -File '$stub'")
        $t = $t.Replace('[datetime]::Now.DayOfWeek', "[DayOfWeek]::$Day")
        [System.IO.File]::WriteAllText($h, $t, (New-Object System.Text.UTF8Encoding($false)))
    }
    $r
}
function Invoke-Scenario {
    # 가짜 홈을 만들고 훅을 실행해 사용자에게 보일 본문을 돌려준다.
    #
    # 기본값은 업데이트할 것이 없는 PC 다. 내려받은 마켓플레이스는 GitHub 의 release_AX 와 같은 commit 이고,
    # 릴리즈된 버전과 설치된 버전은 모두 0.1.0 이다. -Clone 'none' 은 내려받은 폴더가 없는 PC,
    # -Released 'none' 은 마켓플레이스 파일이 없는 PC, 'mixed' 는 항목마다 버전이 다른 PC 다.
    # -SettingsSource 를 주면 settings.json 에도 우리 마켓플레이스를 그 source 로 등록한다.
    # -RemoteMain 은 GitHub 의 main 이 release_AX 와 다를 때의 commit 번호다.
    param([string]$Installed, [string]$Remote, [hashtable]$Source = @{ source = 'github'; repo = 'KiwoomAX/kw-plugins'; ref = 'release_AX' },
          [hashtable]$SettingsSource, [string]$RemoteMain, [string]$Released = '0.1.0', [string]$CloneBranch = 'release_AX', [string]$ProjectVersion,
          [string]$Clone, [string]$State, [string]$Seen, [string]$Version = '0.1.0', [string]$Leaf = 'c875eb136526',
          [string]$Other, [string]$OtherUpdated, [switch]$NoGh, [string]$Sync,
          [string]$GitConfig, [switch]$Context, [string]$Day = 'Monday', [string[]]$Leftover = @(),
          [string]$ClaudeMd, [switch]$MemoryIndex)
    # -Context 를 주면 사용자에게 보일 본문 대신 클로드에게만 가는 지시를 돌려준다.
    # -Day 는 훅이 오늘로 볼 요일이다. 명의 안내가 월요일에만 표시되므로 기본을 월요일로 둔다.
    $home2 = Join-Path $scn ("h-" + [guid]::NewGuid().ToString('n').Substring(0,6))
    # 로그인 여부는 APPDATA 아래 hosts.yml 로 판정한다. 미로그인을 흉내 낼 때는 빈 폴더를 준다.
    $app = Join-Path $home2 'appdata'
    New-Item -ItemType Directory -Force -Path (Join-Path $app 'GitHub CLI') | Out-Null
    if (-not $NoGh) { 'github.com:' | Set-Content (Join-Path $app 'GitHub CLI\hosts.yml') }
    $pd = Join-Path $home2 '.claude\plugins'
    New-Item -ItemType Directory -Force -Path (Join-Path $pd 'cache\x') | Out-Null
    $plug = @{ 'kw-control-tower@kiwoom-ax' = @(@{ installPath = (Join-Path $pd 'cache\x'); gitCommitSha = $Installed; version = $Version; lastUpdated = '2000-01-01T00:00:00Z' }) }
    if ($ProjectVersion) { $plug['kw-control-tower@kiwoom-ax'] += @{ scope = 'project'; installPath = (Join-Path $pd 'cache\x'); version = $ProjectVersion } }
    if ($Other) { $plug['other@elsewhere'] = @(@{ installPath = (Join-Path $pd 'cache\x'); version = $Other; lastUpdated = $OtherUpdated }) }
    @{ version = 2; plugins = $plug } | ConvertTo-Json -Depth 6 | Set-Content (Join-Path $pd 'installed_plugins.json')
    @{ 'kiwoom-ax' = @{ source = $Source; autoUpdate = $true } } | ConvertTo-Json -Depth 5 | Set-Content (Join-Path $pd 'known_marketplaces.json')
    if ($SettingsSource) {
        @{ extraKnownMarketplaces = @{ 'kiwoom-ax' = @{ source = $SettingsSource; autoUpdate = $true } } } | ConvertTo-Json -Depth 6 | Set-Content (Join-Path $home2 '.claude\settings.json')
    }
    if (-not $Clone -and $Remote -ne 'fail') { $Clone = $Remote }
    if ($Clone -and $Clone -ne 'none' -and $Leftover -notcontains '!dangling') {
        $g = Join-Path $pd 'marketplaces\kiwoom-ax\.git'
        New-Item -ItemType Directory -Force -Path (Join-Path $g 'refs\heads') | Out-Null
        "ref: refs/heads/$CloneBranch" | Set-Content (Join-Path $g 'HEAD')
        $Clone | Set-Content (Join-Path $g "refs\heads\$CloneBranch")
    }
    if ($Released -ne 'none' -and $Clone -ne 'none' -and $Leftover -notcontains '!dangling') {
        $mf = New-Item -ItemType Directory -Force -Path (Join-Path $pd 'marketplaces\kiwoom-ax\.claude-plugin')
        $vs = if ($Released -eq 'mixed') { @('0.2.0', '0.3.0') } else { @($Released, $Released) }
        @{ name = 'kiwoom-ax'; plugins = @($vs | ForEach-Object { @{ name = 'p'; version = $_ } }) } | ConvertTo-Json -Depth 4 | Set-Content (Join-Path $mf.FullName 'marketplace.json')
        if ($Released -eq 'broken') { '{ "name": "kiwoom-ax", "plu' | Set-Content (Join-Path $mf.FullName 'marketplace.json') }
    }
    if ($State) { $State | Set-Content (Join-Path $home2 '.claude\kw-control-tower.state') }
    foreach ($lo in $Leftover) {
        # '!dangling' 은 대상이 지워진 junction 이다. 있다고 나오지만 목록을 읽으면 오류가 난다.
        if ($lo -eq '!dangling') {
            $gone = New-Item -ItemType Directory -Force -Path (Join-Path $home2 'gone')
            New-Item -ItemType Junction -Path (Join-Path $pd 'marketplaces') -Target $gone.FullName | Out-Null
            Remove-Item -LiteralPath $gone.FullName -Force
            continue
        }
        # '이름|fresh' 는 방금 바뀐 폴더다. 그 밖에는 15분 전에 바뀐 것으로 둔다.
        $n, $age = $lo -split '\|'
        $dir = New-Item -ItemType Directory -Force -Path (Join-Path $pd "marketplaces\$n")
        if ($age -ne 'fresh') { $dir.LastWriteTime = (Get-Date).AddMinutes(-15) }
    }
    if ($Seen)  { $Seen  | Set-Content (Join-Path $home2 '.claude\kw-control-tower.seen') }
    # -ClaudeMd 는 가짜 홈의 전역 CLAUDE.md 본문이고, -MemoryIndex 는 전역 메모리 목차 파일을 둔다.
    if ($ClaudeMd) { [System.IO.File]::WriteAllText((Join-Path $home2 '.claude\CLAUDE.md'), $ClaudeMd, (New-Object System.Text.UTF8Encoding($false))) }
    if ($MemoryIndex) {
        New-Item -ItemType Directory -Force -Path (Join-Path $home2 '.claude\global-memory') | Out-Null
        '# 전역 메모리 목차' | Set-Content (Join-Path $home2 '.claude\global-memory\MEMORY.md')
    }
    if ($GitConfig) { [System.IO.File]::WriteAllText((Join-Path $home2 '.gitconfig'), $GitConfig, (New-Object System.Text.UTF8Encoding($false))) }
    $root = New-Root $Leaf $Sync $Day
    $env:KWCT_STUB = $Remote
    if ($RemoteMain) { $env:KWCT_STUB_MAIN = $RemoteMain }
    $out = & $ps7 -NoProfile -NonInteractive -ExecutionPolicy Bypass -Command "`$env:USERPROFILE='$home2'; `$env:APPDATA='$app'; `$env:CLAUDE_PLUGIN_ROOT='$root'; & '$root\hooks\session-check.ps1'" 2>&1
    Remove-Item Env:\KWCT_STUB, Env:\KWCT_STUB_MAIN -ErrorAction SilentlyContinue
    $txt = ($out | ForEach-Object { "$_" }) -join "`n"
    try {
        $j = $txt | ConvertFrom-Json
        if ($Context) { return $j.hookSpecificOutput.additionalContext }
        return $j.systemMessage
    } catch { return $txt }
}
$late = '설치된 플러그인이 릴리즈된 버전이 아닙니다'
$mkLate = '내려받은 마켓플레이스가 GitHub 의 release_AX 와 다릅니다'
$refLate = '마켓플레이스 등록이 release_AX 를 받지 않습니다'
$noRef = @{ source = 'github'; repo = 'KiwoomAX/kw-plugins' }

Check '릴리즈된 버전과 설치된 버전이 다르면 알린다' {
    $o = Invoke-Scenario -Installed $shaOld -Version '0.1.0' -Released '0.2.0' -Remote $shaNew
    ($o -match $late) -and ($o -notmatch $mkLate) -and ($o -notmatch $refLate)
}
Check '버전이 같으면 commit 번호가 달라도 업데이트하지 않는다' {
    $o = Invoke-Scenario -Installed $shaOld -Version '0.2.0' -Released '0.2.0' -Remote $shaNew
    ($o -match '사내 설정과 다릅니다') -and ($o -notmatch $late) -and ($o -notmatch $mkLate)
}
Check 'GitHub 를 읽지 못하면 내려받은 마켓플레이스의 버전과 비교하고 마켓플레이스 차이로 보지 않는다' {
    $a = Invoke-Scenario -Installed $shaOld -Remote 'fail' -Clone $shaNew -Version '0.1.0' -Released '0.2.0'
    $b = Invoke-Scenario -Installed $shaOld -Remote 'fail' -Clone $shaNew -Version '0.2.0' -Released '0.2.0'
    ($a -match $late) -and ($b -match '사내 설정과 다릅니다') -and ($b -notmatch $late) -and ("$a$b" -notmatch $mkLate)
}
Check '마켓플레이스만 다르면 업데이트를 요청하고 버전 알림은 내지 않는다' {
    $o = Invoke-Scenario -Installed $shaOld -Remote $shaNew -Clone $shaOld
    ($o -match $mkLate) -and ($o -notmatch $late) -and ($o -notmatch '플러그인 버전 알림')
}
Check '내려받은 마켓플레이스의 commit 번호를 읽지 못하면 마켓플레이스 차이로 본다' {
    (Invoke-Scenario -Installed $shaOld -Remote $shaNew -Clone 'none') -match $mkLate
}
Check 'main 이 앞서 있어도 release_AX 와 같으면 업데이트하지 않는다' {
    $o = Invoke-Scenario -Installed $shaNew -Remote $shaNew -RemoteMain $shaOld
    ($o -match '사내 설정과 다릅니다') -and ($o -notmatch $mkLate) -and ($o -notmatch $late)
}
Check '릴리즈된 버전을 읽지 못하면 버전 비교를 하지 않는다' {
    $a = Invoke-Scenario -Installed $shaNew -Remote $shaNew -Released 'none'
    $b = Invoke-Scenario -Installed $shaNew -Remote $shaNew -Released 'mixed'
    ($a -match '사내 설정과 다릅니다') -and ($b -match '사내 설정과 다릅니다') -and ("$a$b" -notmatch $late)
}
Check '두 등록 파일 중 하나라도 release_AX 를 받지 않으면 등록을 바꾸게 한다' {
    $rel = @{ source = 'github'; repo = 'KiwoomAX/kw-plugins'; ref = 'release_AX' }
    ((Invoke-Scenario -Installed $shaNew -Remote $shaNew -Source $noRef) -match "${refLate}: kiwoom-ax") -and
    ((Invoke-Scenario -Installed $shaNew -Remote $shaNew -SettingsSource $noRef) -match $refLate) -and
    ((Invoke-Scenario -Installed $shaNew -Remote $shaNew -SettingsSource $rel) -notmatch $refLate)
}
# 등록을 아직 바꾸지 않은 PC 의 폴더는 main 이다. release_AX 와 비교하면 main 에 병합할 때마다 다르다고 나온다.
Check '등록이 release_AX 가 아니면 GitHub 와 폴더를 비교하지 않는다' {
    $o = Invoke-Scenario -Installed $shaOld -Remote $shaNew -Clone $shaOld -Source $noRef
    ($o -match $refLate) -and ($o -notmatch $mkLate)
}
# 등록 파일만 바뀌고 폴더가 main 에 남은 PC 다. 놓치면 동기화가 플러그인 업데이트를 매 세션 조용히 건너뛴다.
Check '등록은 release_AX 인데 폴더가 다른 브랜치이면 다시 바꾸게 한다' {
    ((Invoke-Scenario -Installed $shaNew -Remote $shaNew -CloneBranch 'main') -match $refLate) -and
    ((Invoke-Scenario -Installed $shaNew -Remote 'fail' -Clone $shaOld -CloneBranch 'main') -match $refLate)
}
Check '내려받은 마켓플레이스 파일에 형식 오류가 있어도 나머지 알림을 전달한다' {
    (Invoke-Scenario -Installed $shaOld -Remote $shaNew -Clone $shaOld -Released 'broken') -match $mkLate
}
Check '설치된 버전이 릴리즈된 버전보다 높으면 내리지 않는다: 세션 점검 훅' {
    $o = Invoke-Scenario -Installed $shaNew -Remote $shaNew -Version '0.10.0' -Released '0.9.0'
    ($o -match '사내 설정과 다릅니다') -and ($o -notmatch $late)
}
# 프로젝트 범위로 설치한 것은 그 프로젝트의 몫이라 훅이 업데이트하지 않는다.
Check '프로젝트 범위로 설치한 플러그인의 버전은 보지 않는다: 세션 점검 훅' {
    $o = Invoke-Scenario -Installed $shaNew -Remote $shaNew -Version '0.2.0' -Released '0.2.0' -ProjectVersion '0.1.0'
    ($o -match '사내 설정과 다릅니다') -and ($o -notmatch $late)
}
Check '브랜치를 지정할 수 없는 등록은 바꾸게 하지 않는다' {
    $o = Invoke-Scenario -Installed $shaNew -Remote $shaNew -Clone 'none' -Source @{ source = 'directory'; path = 'C:\x' }
    ($o -match '사내 설정과 다릅니다') -and ($o -notmatch $refLate)
}
Check 'GitHub 에서 release_AX 를 확인하지 못하면 등록을 바꾸게 하지 않는다' {
    $o = Invoke-Scenario -Installed $shaOld -Remote 'fail' -Clone $shaOld -Source $noRef
    $h = Invoke-Scenario -Installed $shaOld -Remote 'fail' -Clone $shaOld -Source $noRef -State "updateFails=$(Get-Date -Format 'yyyy-MM-dd');3"
    ($o -match '사내 설정과 다릅니다') -and ("$o$h" -notmatch $refLate) -and ($h -notmatch '새 릴리즈가 있지만')
}
# 그날 3번 실패했거나 제한 시간에 막혔으면 그날은 다시 시도하지 않는다(2026-10-12 사용자 결정).
$today = Get-Date -Format 'yyyy-MM-dd'
Check '그날 3번 실패했으면 동기화를 호출하지 않고 버전 한 줄과 명령을 알린다' {
    $o = Invoke-Scenario -Installed $shaOld -Version '0.1.0' -Released '0.2.0' -Remote $shaNew -State "updateFails=$today;3"
    ($o -match '(?m)^kw-control-tower: 플러그인 버전 알림') -and ($o -match '오늘 업데이트가 막혀') -and ($o -notmatch $late) -and
    ($o -match '(?m)^  - kw-control-tower : 0\.1\.0 → 0\.2\.0 업데이트에 실패했습니다: kw-control-tower$') -and
    ($o -match '(?m)^\s+claude plugin update kw-control-tower@kiwoom-ax') -and ($o -notmatch $shaOld.Substring(0, 7))
}
Check '그날 보류이면 마켓플레이스 차이와 등록 차이도 요청하지 않는다' {
    $a = Invoke-Scenario -Installed $shaOld -Remote $shaNew -Clone $shaOld -State "updateFails=$today;3"
    $b = Invoke-Scenario -Installed $shaNew -Remote $shaNew -Source $noRef -State "updateFails=$today;3"
    $want = '(?s)오늘 업데이트가 막혀.*  - kw-control-tower : GitHub 에 새 릴리즈가 있지만 받지 못했습니다\..*claude plugin marketplace update kiwoom-ax'
    ($a -match $want) -and ($b -match $want) -and ("$a$b" -notmatch $mkLate) -and ("$a$b" -notmatch $refLate)
}
Check '그날 보류여도 업데이트할 것이 없으면 버전 알림을 내지 않는다' {
    (Invoke-Scenario -Installed $shaNew -Remote $shaNew -State "updateFails=$today;3") -notmatch '플러그인 버전 알림'
}
Check '3번 미만이거나 날짜가 지났으면 다시 시도한다' {
    $a = Invoke-Scenario -Installed $shaOld -Released '0.2.0' -Remote $shaNew -State "updateFails=$today;2"
    $b = Invoke-Scenario -Installed $shaOld -Released '0.2.0' -Remote $shaNew -State 'updateFails=2000-01-01;3'
    ($a -match $late) -and ($b -match $late) -and ("$a$b" -notmatch '오늘 업데이트가 막혀')
}
# 마켓플레이스 교체에 실패해 남은 폴더는 마켓플레이스를 구분하지 않고 동기화에 전달한다(2026-10-12 사용자 결정).
Check '마켓플레이스 교체에 실패해 남은 폴더를 알린다' {
    (Invoke-Scenario -Installed $shaNew -Remote $shaNew -Leaf '811b47e87fec' -Leftover 'other.bak', 'x..clone') -match '남은 폴더가 있습니다: (other\.bak, x\.\.clone|x\.\.clone, other\.bak)'
}
Check '방금 바뀐 교체 폴더와 등록된 이름의 폴더는 알리지 않는다' {
    (Invoke-Scenario -Installed $shaNew -Remote $shaNew -Leaf '811b47e87fec' -Leftover 'other.bak|fresh', 'kiwoom-ax') -notmatch '남은 폴더'
}
Check '마켓플레이스 폴더를 읽지 못해도 나머지 알림을 전달한다' {
    (Invoke-Scenario -Installed $shaOld -Remote $shaNew -Leftover '!dangling') -match $mkLate
}
# 세션마다 업데이트를 시도한다(2026-10-12 사용자 결정). 이전 버전이 적은 실패 기록이 남아 있어도 건너뛰지 않는다.
Check '같은 릴리즈로 실패한 기록이 있어도 다시 시도한다' {
    $o = Invoke-Scenario -Installed $shaOld -Released '0.2.0' -Remote $shaNew -State "stuck-kiwoom-ax=$shaNew"
    ($o -match $late) -and ($o -notmatch '이미 갱신에 실패해')
}
# 다른 곳(클로드 코드의 자동 업데이트, disciplined-coder)이 업데이트한 플러그인은 알리지 않는다.
# 업데이트는 그것을 실행한 훅이 그 세션에서만 알린다(2026-09-29 사용자 결정). 이전 버전 기억 파일이
# 남은 PC 에서 예전이면 알렸을 2가지 경우를 본다.
Check '자동 업데이트가 업데이트한 우리 플러그인을 알리지 않는다' {
    $a = Invoke-Scenario -Installed $shaNew -Remote $shaNew -Seen 'kw-control-tower@kiwoom-ax=c875eb136526' -Leaf '811b47e87fec'
    $b = Invoke-Scenario -Installed $shaNew -Remote $shaNew -Seen 'kw-control-tower@kiwoom-ax=c875eb136526' -Leaf 'c875eb136526'
    ("$a$b" -notmatch '플러그인 버전 알림') -and ("$a$b" -notmatch 'reload-plugins') -and ("$a$b" -notmatch '버전이 바뀌었습니다')
}
Check '다른 플러그인이 업데이트된 것을 알리지 않는다' {
    $o = Invoke-Scenario -Installed $shaNew -Remote $shaNew -Leaf '811b47e87fec' -Other 'bbbbbbbbbbbb' -OtherUpdated '2999-01-01T00:00:00Z' `
            -Seen "kw-control-tower@kiwoom-ax=811b47e87fec`nother@elsewhere=aaaaaaaaaaaa"
    ($o -notmatch 'other@elsewhere') -and ($o -notmatch 'reload-plugins')
}
# 세션 점검 훅의 알림은 짧게 둔다(2026-09-29 사용자 결정). 로그인 안내는 한 줄이고 동기화를
# 호출하지 않는다. 동기화를 호출하면 목록과 다른 곳의 나열과 진행 출력 대신 동기화의 짧은 결과만 붙인다.
$syncStub = @'
param([switch]$Brief, [switch]$WhatIfOnly, [string]$Steps, [int]$BudgetSeconds)
if ($Brief) {
    Write-Host 'kw-control-tower: 버전이 바뀌었습니다. 0.1.0 → 0.2.0'
    Write-Host '@@reload-plugins@@'
} else { Write-Host '1. 마켓플레이스를 등록하고 최신 버전으로 업데이트합니다.' }
'@
# kw-plugins 설치와 업데이트에는 로그인이 필요 없다. 화면에는 내지 않고 필요한 작업에서만 클로드가 안내한다(2026-12-14 사용자 결정).
Check '로그인하지 않은 PC 의 화면에는 로그인 안내를 내지 않고 클로드에게만 필요할 때 안내하라고 한다' {
    $o = Invoke-Scenario -Installed $shaNew -Remote $shaNew -Leaf '811b47e87fec' -NoGh -Day 'Monday'
    $c = Invoke-Scenario -Installed $shaNew -Remote $shaNew -Leaf '811b47e87fec' -NoGh -Day 'Monday' -Context
    # 필수 플러그인 안내에 kw-github 라는 이름이 나오므로 대소문자를 가리는 -cmatch 로 GitHub 만 찾는다.
    ($o -cnotmatch 'GitHub|gh auth') -and ($c -match '사용자에게 먼저 언급하지 말고[^\n]*gh auth login --web') -and ($c -match '올리거나 비공개 코드 저장소를 받을 때만')
}
Check '로그인한 PC 에는 로그인 안내를 내지 않는다' {
    (Invoke-Scenario -Installed $shaNew -Remote $shaNew -Leaf '811b47e87fec') -notmatch 'gh auth login'
}
# 명의가 비어 있는지만 보면 이미 다른 사람의 메일이 적힌 PC 를 정상으로 본다. 그래서 사용자가
# 승인한 메일과 지금 메일이 같은지를 본다. 승인은 명의 스크립트가 같은 파일에 적는다.
$idLine = 'git 명의'
$idSet = "[user]`n`tname = 홍길동`n`temail = hong@kiwoomam.com`n"
$idApproved = $idSet + "[kw-control-tower]`n`tapprovedEmail = hong@kiwoomam.com`n"
Check 'git 명의가 비어 있으면 확인을 안내한다' {
    (Invoke-Scenario -Installed $shaNew -Remote $shaNew -Leaf '811b47e87fec') -match "(?m)^KW 컨트롤 타워: $idLine.*비어 있습니다"
}
Check '승인하지 않은 명의가 적혀 있으면 그 메일을 보이고 확인을 안내한다' {
    (Invoke-Scenario -Installed $shaNew -Remote $shaNew -Leaf '811b47e87fec' -GitConfig $idSet) -match "(?m)^KW 컨트롤 타워: $idLine.*hong@kiwoomam\.com"
}
Check '승인한 명의와 같으면 안내하지 않는다' {
    (Invoke-Scenario -Installed $shaNew -Remote $shaNew -Leaf '811b47e87fec' -GitConfig $idApproved) -notmatch $idLine
}
Check '승인한 뒤 메일이 바뀌면 다시 안내한다' {
    $cfg = "[user]`n`tname = 홍길동`n`temail = ax@kiwoomam.com`n[kw-control-tower]`n`tapprovedEmail = hong@kiwoomam.com`n"
    (Invoke-Scenario -Installed $shaNew -Remote $shaNew -Leaf '811b47e87fec' -GitConfig $cfg) -match "$idLine.*ax@kiwoomam\.com"
}
# 요일 규칙의 근거는 설계 문서의 「명의 안내는 월요일에만 낸다」에 있다.
# 시나리오는 복사본의 요일 판정을 바꿔 끼워 실행한다. 원본의 그 글자가 바뀌면 치환이 조용히
# 빗나가 실제 실행 요일을 따르므로, 글자가 그대로인지 먼저 본다.
Check '명의 안내의 요일 판정이 시나리오가 바꿔 끼우는 글자 그대로다' {
    $hookCode -match '-not \$idOk -and \[datetime\]::Now\.DayOfWeek -eq \[DayOfWeek\]::Monday'
}
# 명의가 비어 있으면 월요일이 아닌 날에도 이슈 #28 을 막는 규칙이 매 세션 클로드에게 간다.
# 화면에는 내지 않고, 클로드가 먼저 언급하지 않게 Send-Hook 이 규칙 앞에 붙이는 머리말로 구분한다.
$quietLead = '사용자에게 먼저 언급하지 말고'
Check '월요일이 아니어도 명의가 비어 있으면 화면에 내지 않고 클로드에게만 보호 규칙을 준다' {
    $o = Invoke-Scenario -Installed $shaNew -Remote $shaNew -Leaf '811b47e87fec' -Day 'Tuesday'
    $c = Invoke-Scenario -Installed $shaNew -Remote $shaNew -Leaf '811b47e87fec' -Day 'Tuesday' -Context
    ($o -notmatch $idLine) -and ($c -match $quietLead) -and ($c -match 'git-identity\.ps1') -and ($c -match '대화 맥락')
}
# 명의가 적혀 있으면 git commit 이 그대로 성공해 클로드가 명의를 채울 일이 없다. 승인 전이어도 규칙을 주지 않는다.
Check '월요일이 아니면 승인 전 명의가 적혀 있어도 안내도 보호 규칙도 내지 않는다' {
    $o = Invoke-Scenario -Installed $shaNew -Remote $shaNew -Leaf '811b47e87fec' -GitConfig $idSet -Day 'Tuesday'
    $c = Invoke-Scenario -Installed $shaNew -Remote $shaNew -Leaf '811b47e87fec' -GitConfig $idSet -Day 'Tuesday' -Context
    ($o -notmatch $idLine) -and ($c -notmatch $quietLead) -and ($c -notmatch 'git-identity\.ps1')
}
Check '승인한 명의면 요일과 상관없이 보호 규칙을 주지 않는다' {
    $c = Invoke-Scenario -Installed $shaNew -Remote $shaNew -Leaf '811b47e87fec' -GitConfig $idApproved -Day 'Tuesday' -Context
    ($c -notmatch $quietLead) -and ($c -notmatch 'git-identity\.ps1')
}
# 가짜 홈은 목록과 다른 곳이 늘 있어 화면에 낼 말이 없는 세션을 시나리오로 만들 수 없다. 그래서
# Send-Hook 을 떼어 화면에 낼 말 없이 규칙만 있는 세션을 본다.
# 시험을 실행한 세션의 값이 섞이지 않게 실행 방식(CLAUDE_CODE_ENTRYPOINT)을 시험마다 지정하고 되돌린다.
function Invoke-SendHook([string[]]$Screen, [string[]]$Rules, [string]$MoveDir, [string]$Entry = 'cli') {
    $oldEntry = $env:CLAUDE_CODE_ENTRYPOINT
    $env:CLAUDE_CODE_ENTRYPOINT = $Entry
    $fn = Get-Fn $hookSrc @('Get-Prop', 'Get-JsonOption', 'Send-Hook')
    $rulesLib = Join-Path $plugin 'scripts\claude-md-rules.ps1'
    try { & {
        $say = New-Object System.Collections.ArrayList; foreach ($s in $Screen) { [void]$say.Add($s) }
        $quietRules = New-Object System.Collections.ArrayList; foreach ($r in $Rules) { [void]$quietRules.Add($r) }
        $askHints = @(); $syncLog = $null; $reloadLine = '/reload-plugins 를 입력해 주십시오.'; $needReload = $false; $UpdateOnly = $false; $settings = $null
        $moveDir = $MoveDir
        . $rulesLib
        . ([scriptblock]::Create($fn))
        Send-Hook
    } } finally { $env:CLAUDE_CODE_ENTRYPOINT = $oldEntry }
}
Check '화면에 낼 말 없이 규칙만 있으면 화면 알림과 먼저 전하라는 지시 없이 규칙만 준다' {
    $j = Invoke-SendHook -Rules @('규칙 하나.') | ConvertFrom-Json
    $ctx = $j.hookSpecificOutput.additionalContext
    ($null -eq $j.PSObject.Properties['systemMessage']) -and ($ctx -match $quietLead) -and
        ($ctx -match '규칙 하나') -and ($ctx -notmatch '먼저 전하라')
}
Check '화면에 낼 말이 있으면 규칙은 머리말을 붙여 따로 준다' {
    $j = Invoke-SendHook -Screen @('KW 컨트롤 타워: 알림.') -Rules @('규칙 하나.') | ConvertFrom-Json
    $ctx = $j.hookSpecificOutput.additionalContext
    ($j.systemMessage -eq 'KW 컨트롤 타워: 알림.') -and ($j.systemMessage -notmatch '규칙 하나') -and
        ($ctx -match '먼저 전하라') -and ($ctx -match "$quietLead.*규칙 하나")
}
Check '화면에 낼 말도 규칙도 없으면 아무것도 내지 않는다' {
    $null -eq (Invoke-SendHook)
}
# 지운 원문을 옮기라는 지시는 화면 알림이 없어도 나가야 한다. 동기화 전에 끝나는 세션에서도 나가야 하기 때문이다.
Check '이전 지시: 화면 알림이 없어도 나간다' {
    $md = Join-Path $scn 'move-a'
    New-Item -ItemType Directory -Force -Path $md | Out-Null
    'x' | Set-Content (Join-Path $md '20261211-090000.md')
    $j = Invoke-SendHook -MoveDir $md | ConvertFrom-Json
    $ctx = $j.hookSpecificOutput.additionalContext
    ($null -eq $j.PSObject.Properties['systemMessage']) -and ($ctx -match '\.처리중') -and
        ($ctx -match [regex]::Escape((Join-Path $md '20261211-090000.md'))) -and ($ctx -notmatch '먼저 전하라')
}
Check '이전 지시: 옮길 파일이 없으면 아무것도 내지 않는다' {
    $md = Join-Path $scn 'move-b'
    New-Item -ItemType Directory -Force -Path $md | Out-Null
    'x' | Set-Content (Join-Path $md '20261211-090000.md.done')
    $null -eq (Invoke-SendHook -MoveDir $md)
}
Check '이전 지시: 폴더가 없어도 오류 없이 아무것도 내지 않는다' {
    $null -eq (Invoke-SendHook -MoveDir (Join-Path $scn 'move-none'))
}
Check '이전 지시: 화면 알림과 함께 있어도 화면에는 지시를 내지 않는다' {
    $md = Join-Path $scn 'move-c'
    New-Item -ItemType Directory -Force -Path $md | Out-Null
    'x' | Set-Content (Join-Path $md '20261211-090000.md')
    $j = Invoke-SendHook -Screen @('KW 컨트롤 타워: 알림.') -MoveDir $md | ConvertFrom-Json
    ($j.systemMessage -eq 'KW 컨트롤 타워: 알림.') -and ($j.hookSpecificOutput.additionalContext -match '\.처리중')
}
# claude -p 와 SDK 는 값이 sdk- 로 시작한다. 2026-12-14 에 claude -p 의 훅에서 sdk-cli 를 확인했다.
Check '이전 지시: 자동 실행 세션에는 내지 않고 옮길 파일은 그대로 둔다' {
    $md = Join-Path $scn 'move-d'
    New-Item -ItemType Directory -Force -Path $md | Out-Null
    $f = Join-Path $md '20261211-090000.md'
    'x' | Set-Content $f
    $none = @('sdk-cli', 'sdk-ts', 'sdk-py' | Where-Object { $null -ne (Invoke-SendHook -MoveDir $md -Entry $_) })
    ($none.Count -eq 0) -and (Test-Path -LiteralPath $f)
}
Check '이전 지시: 자동 실행 세션에도 화면 알림과 규칙은 그대로 준다' {
    $md = Join-Path $scn 'move-d'
    $j = Invoke-SendHook -Screen @('KW 컨트롤 타워: 알림.') -Rules @('규칙 하나.') -MoveDir $md -Entry 'sdk-cli' | ConvertFrom-Json
    $ctx = $j.hookSpecificOutput.additionalContext
    ($j.systemMessage -eq 'KW 컨트롤 타워: 알림.') -and ($ctx -match '규칙 하나') -and ($ctx -notmatch '\.처리중')
}
Check '이전 지시: 실행 방식 값이 없거나 다른 대화형 화면이면 낸다' {
    $md = Join-Path $scn 'move-d'
    $got = @('', 'claude-vscode', 'claude-desktop' | Where-Object { (Invoke-SendHook -MoveDir $md -Entry $_) -match '\.처리중' })
    $got.Count -eq 3
}
# 가짜 홈에는 동기화 스크립트가 없어 훅이 점검에서 찾은 다른 곳을 그대로 나열한다. 6단계 해당 여부를 그 나열로 본다.
$gmBlock = "# BEGIN AX 설치 (자동 생성 블록이므로 직접 고치지 마십시오)`n@kw-ax/claude-md-ko.md`n# END AX 설치`n`n# BEGIN global-memory (자동 생성 블록이므로 직접 고치지 마십시오)`n@global-memory/MEMORY.md`n# END global-memory`n"
Check '세션 점검: 블록 밖 원문이 있으면 6단계를 실행한다' {
    $o = Invoke-Scenario -Installed $shaNew -Remote $shaNew -Leaf '811b47e87fec' -ClaudeMd ("직접 쓴 줄`n`n" + $gmBlock) -MemoryIndex
    $o -match 'CLAUDE\.md 에 블록 밖 원문이 있습니다'
}
Check '세션 점검: 목차만 지운 상태에서도 6단계를 실행한다' {
    $o = Invoke-Scenario -Installed $shaNew -Remote $shaNew -Leaf '811b47e87fec' -ClaudeMd $gmBlock
    ($o -match '전역 메모리 목차가 없습니다') -and ($o -notmatch '블록 밖 원문') -and ($o -notmatch '전역 메모리 블록이 없거나')
}
Check '세션 점검: 전역 메모리 블록이 없거나 여러 개면 6단계를 실행한다' {
    $ax = ($gmBlock -split "`n`n")[0] + "`n"
    $none = Invoke-Scenario -Installed $shaNew -Remote $shaNew -Leaf '811b47e87fec' -ClaudeMd $ax -MemoryIndex
    $two = Invoke-Scenario -Installed $shaNew -Remote $shaNew -Leaf '811b47e87fec' -ClaudeMd ($gmBlock + "`n" + (($gmBlock -split "`n`n")[1])) -MemoryIndex
    ($none -match '전역 메모리 블록이 없거나 여러 개입니다') -and ($two -match '전역 메모리 블록이 없거나 여러 개입니다')
}
Check '세션 점검: 원문이 없고 블록과 목차가 있으면 전역 메모리 점검은 아무것도 내지 않는다' {
    $o = Invoke-Scenario -Installed $shaNew -Remote $shaNew -Leaf '811b47e87fec' -ClaudeMd $gmBlock -MemoryIndex
    ($o -notmatch '블록 밖 원문') -and ($o -notmatch '전역 메모리 블록이 없거나') -and ($o -notmatch '전역 메모리 목차가 없습니다')
}
# 훅은 동기화(Set-ManagedBlock)와 같은 규칙으로 블록을 센다. 다르면 동기화가 고칠 것이 없는데 매 세션 6단계를 실행한다.
Check '세션 점검: 이름이 비슷한 블록(global-memory-x, AX-old)은 우리 블록으로 세지 않는다' {
    $o = Invoke-Scenario -Installed $shaNew -Remote $shaNew -Leaf '811b47e87fec' -MemoryIndex `
        -ClaudeMd ($gmBlock + "`n# BEGIN global-memory-x (y)`n@x.md`n# END global-memory-x`n`n# BEGIN AX-old`n@y.md`n# END AX-old`n")
    ($o -notmatch '전역 메모리 블록이 없거나') -and ($o -notmatch 'AX 블록이 \d+ 개') -and ($o -notmatch 'AX 블록이 배포된 것과 다릅니다')
}
Check '세션 점검: 앞에 공백이 있는 전역 메모리 표시 줄도 블록으로 센다' {
    $o = Invoke-Scenario -Installed $shaNew -Remote $shaNew -Leaf '811b47e87fec' -MemoryIndex `
        -ClaudeMd ($gmBlock.Replace('# BEGIN global-memory', '  # BEGIN global-memory').Replace('# END global-memory', ' #  END global-memory'))
    ($o -notmatch '전역 메모리 블록이 없거나') -and ($o -notmatch '블록 밖 원문')
}
# git 은 섹션과 항목 이름의 대소문자를 구분하지 않고, 따옴표와 줄 끝 주석을 값에서 뺀다. 훅이 다르게 읽으면
# 승인한 PC 에서도 안내가 끝나지 않는다.
Check '대소문자와 따옴표와 주석이 달라도 같은 명의로 읽는다' {
    $cfg = "# 메모`n[User]`n`tName = `"홍길동`"`n`tEMAIL = hong@kiwoomam.com ; 사내 메일`n[kw-control-tower]`n`tapprovedemail = hong@kiwoomam.com`n"
    (Invoke-Scenario -Installed $shaNew -Remote $shaNew -Leaf '811b47e87fec' -GitConfig $cfg) -notmatch $idLine
}
# 로그인 전에는 명의를 GitHub 에서 읽을 수 없다. 화면 안내를 내지 않고, 클로드가 로그인 뒤에 이어 가게 한다.
# 로그인은 사람이 브라우저에서 승인할 때까지 끝나지 않으므로 기본 제한 시간 2분으로는 중단된다.
Check '로그인하지 않은 PC 에는 명의 안내를 따로 내지 않고 로그인 뒤에 이어 가게 한다' {
    $o = Invoke-Scenario -Installed $shaNew -Remote $shaNew -Leaf '811b47e87fec' -NoGh
    $c = Invoke-Scenario -Installed $shaNew -Remote $shaNew -Leaf '811b47e87fec' -NoGh -Context
    ($o -notmatch $idLine) -and ($c -match 'git-identity\.ps1') -and ($c -match 'Ctrl\+V') -and ($c -match '10분')
}
Check '명의 안내는 클로드에게 승인을 받은 뒤에만 적용하라고 한다' {
    $c = Invoke-Scenario -Installed $shaNew -Remote $shaNew -Leaf '811b47e87fec' -Context
    ($c -match 'git-identity\.ps1') -and ($c -match '-Apply') -and ($c -match '승인')
}
# 훅은 모두 -ExecutionPolicy Bypass 로 실행된다. 명의 스크립트는 클로드의 터미널에서 따로 실행되어
# 그것을 물려받지 않으므로, 정책이 Restricted 나 AllSigned 인 PC 에서 거부된다(PR #42 리뷰).
Check '명의 스크립트를 실행 정책을 우회해 실행하라고 한다' {
    $c = Invoke-Scenario -Installed $shaNew -Remote $shaNew -Leaf '811b47e87fec' -Context
    $c -match 'pwsh -NoProfile -ExecutionPolicy Bypass -File "[^"]*git-identity\.ps1"'
}
# 이미 로그인한 직원은 처음 한 번 메일 읽기 권한을 더한다. 그것도 브라우저 승인을 기다리므로
# 로그인과 같은 안내가 없으면 기본 제한 시간 2분에 중단된다(PR #42 리뷰).
Check '로그인한 PC 의 명의 안내에도 권한 추가의 붙여 넣기 안내와 제한 시간이 있다' {
    $c = Invoke-Scenario -Installed $shaNew -Remote $shaNew -Leaf '811b47e87fec' -Context
    ($c -match '권한') -and ($c -match 'Ctrl\+V') -and ($c -match '10분')
}
# 가짜 홈은 목록과 다른 곳이 늘 있어 "로그인 안내만 있는 PC" 를 만들 수 없다. 동기화를 호출하는
# 조건이 목록과 다른 곳을 모은 $notes 하나뿐인지를 코드에서 본다.
Check '로그인 안내는 동기화를 호출하는 조건이 아니다' {
    ($hookCode -match '(?m)^if \(\$notes\.Count -eq 0\) \{ Send-Hook; exit 0 \}') -and
        ($hookCode -notmatch '\$notes\.Add\([^)]*GitHub')
}
Check '동기화를 호출하면 짧은 결과만 붙이고 목록과 다른 곳의 나열과 진행 출력은 붙이지 않는다' {
    $o = Invoke-Scenario -Installed $shaOld -Released '0.2.0' -Remote $shaNew -Sync $syncStub
    ($o -match '(?m)^kw-control-tower: 버전이 바뀌었습니다\. 0\.1\.0 → 0\.2\.0$') -and
        ($o -match '/reload-plugins 를 입력해 주십시오\.\x1b\[0m$') -and ($o -notmatch '@@') -and
        ($o -notmatch $late) -and ($o -notmatch '사내 설정과 다릅니다') -and ($o -notmatch '마켓플레이스를 등록하고')
}
# 점검은 무엇이 다른지 안다. 그것을 전달하지 않으면 다른 곳 하나에 모든 단계가 실행된다.
$stepsStub = @'
param([switch]$Brief, [switch]$WhatIfOnly, [string]$Steps, [int]$BudgetSeconds)
Write-Host 'kw-control-tower: 사내 설정을 동기화했습니다.'
Write-Host "  - steps=$Steps budget=$BudgetSeconds"
'@
Check '점검이 목록과 다른 단계만 동기화에 전달한다' {
    $o = Invoke-Scenario -Installed $shaOld -Remote $shaNew -Clone $shaOld -Sync $stepsStub -Leaf 'a1a1a1a1a1a1'
    $m = [regex]::Match($o, 'steps=([\d,]+)')
    $got = if ($m.Success) { @($m.Groups[1].Value.Split(',') | ForEach-Object { [int]$_ }) } else { @() }
    # 가짜 홈은 마켓플레이스 차이(1,2)와 필수 미설치(2)와 kw-ax 복사본 없음(6)을 늘 가지고, 이전 스킬·훅(7)은 없다.
    ($got -contains 1) -and ($got -contains 2) -and ($got -contains 6) -and ($got -notcontains 7)
}
# 목록과 다른 곳을 적는 곳이 하나라도 Add-Note 를 거치지 않으면 단계 번호가 빠져 그곳을 동기화하지 못한다.
Check '점검이 찾은 다른 곳은 모두 단계 번호와 함께 적힌다' { @([regex]::Matches($hookCode, '\$notes\.Add\(')).Count -eq 1 }
# 같은 원인으로 이미 실패한 단계만 남았으면 동기화를 호출하지 않고 알리기만 한다.
$fnPrint = [regex]::Match($hookSrc, '(?s)function Get-StuckPrint \{.*?\n\}').Value
Check '같은 원인으로 실패한 단계만 남으면 동기화를 호출하지 않는다' {
    . ([scriptblock]::Create($fnPrint))
    $all = (1..7 | ForEach-Object { "stuck-step$_=$(Get-StuckPrint $plugin $_)" }) -join "`n"
    $o = Invoke-Scenario -Installed $shaNew -Remote $shaNew -Sync $stepsStub -Leaf 'b2b2b2b2b2b2' -State $all
    ($o -notmatch 'steps=') -and ($o -match '같은 원인으로 이미 실패해 다시 시도하지 않았습니다')
}
Check '동기화와 훅이 같은 확인값을 만든다' {
    $a = [regex]::Match($hookSrc, '(?s)function Get-StuckPrint \{.*?\n\}').Value
    $b = [regex]::Match((Get-Content (Join-Path $plugin 'scripts\sync.ps1') -Raw), '(?s)function Get-StuckPrint \{.*?\n\}').Value
    $a -and ($a -eq $b)
}
# --- git 명의 스크립트 ------------------------------------------------------
# gh 자리에 테스트용 가짜 프로그램을 두고 가짜 홈에서 실행한다. 스크립트는 ~/.gitconfig 만 고치므로
# 진짜 설정을 수정하지 않는다. 가짜 프로그램은 KWCT_GH_USER 가 fail 이면 로그인되지 않은 것을,
# KWCT_GH_EMAILS 가 scope 면 메일 읽기 권한이 없는 것을 흉내 낸다.
Write-Host ''
Write-Host 'git 명의 스크립트'
$idScript = Join-Path $plugin 'scripts\git-identity.ps1'
Check '메일은 인증된 사내 메일을 먼저 고르고 없으면 주 메일을 고른다' {
    $ast = [System.Management.Automation.Language.Parser]::ParseFile($idScript, [ref]$null, [ref]$null)
    $fn  = $ast.Find({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Select-CommitEmail' }, $true)
    if ($null -eq $fn) { return $false }
    . ([scriptblock]::Create($fn.Extent.Text))
    $mk = { param($e, $p, $v) [pscustomobject]@{ email = $e; primary = $p; verified = $v } }
    $corp = '@kiwoomam.com'
    $a = Select-CommitEmail @((& $mk 'me@gmail.com' $true $true), (& $mk 'hong@kiwoomam.com' $false $true)) $corp
    $b = Select-CommitEmail @((& $mk 'hong@kiwoomam.com' $false $false), (& $mk 'me@gmail.com' $true $true)) $corp
    $c = Select-CommitEmail @((& $mk 'x@kiwoomam.com' $false $true), (& $mk 'y@KiwoomAM.com' $true $true)) $corp
    $d = Select-CommitEmail @((& $mk 'me@gmail.com' $false $false)) $corp
    ($a -eq 'hong@kiwoomam.com') -and ($b -eq 'me@gmail.com') -and ($c -eq 'y@KiwoomAM.com') -and ($null -eq $d)
}
$ghBin = Join-Path $scn 'gh-bin'
New-Item -ItemType Directory -Force -Path $ghBin | Out-Null
@'
$a = $args -join ' '
if ($a -eq 'api user') {
    if ($env:KWCT_GH_USER -eq 'fail') { 'gh: To get started with GitHub CLI, please run:  gh auth login'; exit 4 }
    '{"login":"hong","name":"홍길동","id":1}'; exit 0
}
if ($a -eq 'api user/emails') {
    if ($env:KWCT_GH_EMAILS -eq 'scope') { 'gh: This API operation needs the "user" scope.'; exit 1 }
    $env:KWCT_GH_EMAILS; exit 0
}
exit 1
'@ | Set-Content -LiteralPath (Join-Path $ghBin 'gh.ps1') -Encoding UTF8
function Invoke-Identity {
    # 가짜 홈에서 명의 스크립트를 실행해 출력과 종료 코드와 남은 .gitconfig 를 돌려준다.
    # git 은 HOME 이 있으면 그 아래 .gitconfig 를 전역 설정으로 읽는다. 기본은 가짜 홈과 같게 두고,
    # -GitHome 을 주면 git 이 다른 파일을 읽는 PC 를 흉내 낸다.
    param([string]$Emails, [string]$GitConfig, [string]$ArgText, [string]$User, [string]$GitHome)
    $h = Join-Path $scn ("i-" + [guid]::NewGuid().ToString('n').Substring(0,6))
    New-Item -ItemType Directory -Force -Path $h | Out-Null
    $gitHomeDir = if ($GitHome) { $GitHome } else { $h }
    $cfgPath = Join-Path $h '.gitconfig'
    if ($GitConfig) { [System.IO.File]::WriteAllText($cfgPath, $GitConfig, (New-Object System.Text.UTF8Encoding($false))) }
    $env:KWCT_GH_EMAILS = $Emails
    $env:KWCT_GH_USER = $User
    $out = & $ps7 -NoProfile -NonInteractive -ExecutionPolicy Bypass -Command "`$env:USERPROFILE='$h'; `$env:HOME='$gitHomeDir'; `$env:PATH='$ghBin;' + `$env:PATH; & '$idScript' $ArgText; exit `$LASTEXITCODE" 2>&1
    $code = $LASTEXITCODE
    Remove-Item Env:\KWCT_GH_EMAILS, Env:\KWCT_GH_USER -ErrorAction SilentlyContinue
    @{
        Out    = ($out | ForEach-Object { "$_" }) -join "`n"
        Code   = $code
        Config = if (Test-Path -LiteralPath $cfgPath) { [System.IO.File]::ReadAllText($cfgPath) } else { $null }
    }
}
$emailsJson = '[{"email":"me@gmail.com","primary":true,"verified":true},{"email":"hong@kiwoomam.com","primary":false,"verified":true}]'
Check '제안할 때는 지금 값과 GitHub 계정의 값을 보이고 아무것도 적지 않는다' {
    $before = "[user]`n`temail = ax@kiwoomam.com`n"
    $r = Invoke-Identity -Emails $emailsJson -GitConfig $before
    ($r.Code -eq 0) -and ($r.Out -match 'ax@kiwoomam\.com') -and ($r.Out -match '홍길동') -and
        ($r.Out -match 'pwsh -NoProfile -ExecutionPolicy Bypass -File "[^"]+" -Apply -Name "홍길동" -Email "hong@kiwoomam\.com"') -and
        ($r.Config -eq $before)
}
Check '메일 읽기 권한이 없으면 권한을 더하는 명령을 알리고 멈춘다' {
    $r = Invoke-Identity -Emails 'scope'
    ($r.Code -eq 3) -and ($r.Out -match 'start https://github\.com/login/device; gh auth refresh -h github\.com -s user:email --clipboard') -and
        ($null -eq $r.Config)
}
Check '로그인되어 있지 않으면 로그인 명령을 알리고 멈춘다' {
    $r = Invoke-Identity -Emails $emailsJson -User 'fail'
    ($r.Code -eq 2) -and ($r.Out -match 'gh auth login --web') -and ($null -eq $r.Config)
}
Check '이미 승인한 값이 GitHub 계정과 같으면 바꿀 것이 없다고 한다' {
    $r = Invoke-Identity -Emails $emailsJson -GitConfig $idApproved
    ($r.Code -eq 0) -and ($r.Out -match '바꿀 것이 없습니다') -and ($r.Out -notmatch '-Apply')
}
# 스크립트가 적는 항목과 훅이 읽는 항목이 다르면 승인해도 안내가 끝나지 않는다. 둘을 이어서 실행한다.
Check '승인한 값을 적으면 세션 점검 훅이 더 묻지 않는다' {
    $r = Invoke-Identity -ArgText "-Apply -Name '홍길동' -Email 'hong@kiwoomam.com'"
    ($r.Code -eq 0) -and $r.Config -and
        ((Invoke-Scenario -Installed $shaNew -Remote $shaNew -Leaf '811b47e87fec' -GitConfig $r.Config) -notmatch $idLine)
}
Check '메일 형식이 아니면 적지 않고 실패한다' {
    $r = Invoke-Identity -ArgText "-Apply -Name '홍길동' -Email 'not-an-email'"
    ($r.Code -ne 0) -and ($null -eq $r.Config)
}
# HOME 이 따로 있거나 홈 폴더가 다른 드라이브인 PC 에서는 git 이 ~/.gitconfig 가 아닌 파일을 읽는다.
# 그때 승인을 적으면 훅의 안내는 사라지는데 체크포인트는 여전히 다른 명의로 남는다. 승인을 적기 전에
# git 이 실제로 읽는 값을 확인하고, 다르면 승인을 적지 않고 어느 파일인지 알린다(PR #42 리뷰).
Check 'git 이 다른 전역 설정을 읽으면 승인을 적지 않고 그 사실을 알린다' {
    $other = Join-Path $scn ("g-" + [guid]::NewGuid().ToString('n').Substring(0,6))
    New-Item -ItemType Directory -Force -Path $other | Out-Null
    $r = Invoke-Identity -ArgText "-Apply -Name '홍길동' -Email 'hong@kiwoomam.com'" -GitHome $other
    ($r.Code -ne 0) -and ($r.Config -match 'hong@kiwoomam\.com') -and ($r.Config -notmatch '(?i)approvedEmail') -and
        ($r.Out -match 'HOME')
}
Remove-Item -LiteralPath $scn -Recurse -Force -ErrorAction SilentlyContinue

# --- 동기화의 업데이트 기록 -------------------------------------------------
# 동기화가 업데이트에 성공하면 재시작을 안내하는지, 실패하면 버전 알림을 내고 다시 시도하는지
# 실제로 실행해 확인한다. PATH 앞에 테스트용 가짜 프로그램 claude.ps1 을 둔다. 동기화는 단계 1·2 와
# 마무리만 떼어 실행한다. 나머지 단계는 파이썬을 설치하고 진짜 레지스트리를 수정해 가짜 홈에 가둘 수 없다.
Write-Host ''
Write-Host '동기화의 업데이트 기록'
$sy = Join-Path ([System.IO.Path]::GetTempPath()) ("kwct-sync-" + [guid]::NewGuid().ToString('n').Substring(0,8))
New-Item -ItemType Directory -Force -Path (Join-Path $sy 'bin') | Out-Null
# 테스트용 가짜 프로그램은 .cmd 가 아니라 .ps1 로 둔다. .cmd 가 호출하는 pwsh 가 스토어 버전이면
# 가짜 홈에서 "Access is denied." 로 실행되지 않는다. .ps1 은 동기화의 프로그램 안에서 실행되고
# 출력과 종료 코드를 그대로 돌려준다.
@'
if ($env:STUB_LOG) { Add-Content -LiteralPath $env:STUB_LOG -Value ($args -join ' ') }
$a = $args
$pd = Join-Path $env:USERPROFILE '.claude\plugins'
if ($a[0] -eq 'plugin' -and $a[1] -eq 'marketplace' -and $a[2] -eq 'update') {
    if ($env:STUB_SLEEP) { Start-Sleep -Seconds ([int]$env:STUB_SLEEP) }
    if ($env:STUB_MK -eq 'fail') { exit 1 }
    if ($env:STUB_MK -eq 'inuse') {
        'Could not replace the marketplace directory at X because it is in use; the existing copy was kept and the next refresh will try again.'
        exit 1
    }
    if ($a[3] -eq 'kiwoom-ax') {
        $mk = Join-Path $pd 'marketplaces\kiwoom-ax'
        if ($env:STUB_UPDATE_SWITCH) {
            $ref = (Get-Content -LiteralPath (Join-Path $pd 'known_marketplaces.json') -Raw | ConvertFrom-Json).'kiwoom-ax'.source.ref
            if ($ref) { Set-Content -LiteralPath (Join-Path $mk '.git\HEAD') "ref: refs/heads/$ref" }
        }
        $head = (Get-Content -LiteralPath (Join-Path $mk '.git\HEAD') -Raw).Trim().Substring(5)
        Set-Content -LiteralPath (Join-Path $mk ".git\$head") $env:STUB_NEW
        @{ name = 'kiwoom-ax'; plugins = @(@{ name = 'p'; version = $env:STUB_VER_NEW }) } | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath (Join-Path $mk '.claude-plugin\marketplace.json')
    }
    exit 0
}
if ($a[0] -eq 'plugin' -and $a[1] -eq 'install') {
    if ($env:STUB_INSTALL_FAIL -and $a[2] -eq $env:STUB_INSTALL_FAIL) { exit 1 }
    $f = Join-Path $pd 'installed_plugins.json'
    $j = Get-Content -LiteralPath $f -Raw | ConvertFrom-Json
    $j.plugins | Add-Member -NotePropertyName $a[2] -NotePropertyValue @(@{ installPath = (Join-Path $pd 'cache\x'); gitCommitSha = $env:STUB_NEW; version = $env:STUB_VER_NEW }) -Force
    $j | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath $f
    exit 0
}
if ($a[0] -eq 'plugin' -and $a[1] -eq 'update') {
    if ($env:STUB_UP -eq 'fail' -or $a[2] -eq $env:STUB_UP_PARTIAL) { exit 1 }
    if ($env:STUB_UP -eq 'noop') { exit 0 }
    # 'late' 는 명령이 끝난 뒤에 설치 기록이 바뀌는 상황이다. 같은 파일을 뒤에서 한 번 더 실행해 늦게 적는다.
    if ($env:STUB_UP -eq 'late') {
        if (-not $env:STUB_CHILD) {
            $env:STUB_CHILD = 'yes'
            Start-Process (Get-Process -Id $PID).Path -WindowStyle Hidden -ArgumentList (@('-NoProfile', '-File', $PSCommandPath) + $a)
            Remove-Item Env:\STUB_CHILD
            exit 0
        }
        Start-Sleep -Milliseconds 500
    }
    $f = Join-Path $pd 'installed_plugins.json'
    $j = Get-Content -LiteralPath $f -Raw | ConvertFrom-Json
    foreach ($s in @($j.plugins.($a[2]) | Where-Object { $_.scope -ne 'project' })) { $s.gitCommitSha = $env:STUB_NEW; $s.version = $env:STUB_VER_NEW }
    $j | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath $f
    if ($env:STUB_UP -eq 'updatedfail') { exit 1 }   # 다른 프로그램이 먼저 업데이트해 명령은 실패한 상황
    exit 0
}
exit 0
'@ | Set-Content -LiteralPath (Join-Path $sy 'bin\claude.ps1') -Encoding UTF8
$syncText = [System.IO.File]::ReadAllText((Join-Path $plugin 'scripts\sync.ps1'))
$cut3 = $syncText.IndexOf('# ---------------------------------------------------------------- 단계 3')
$cutEnd = $syncText.IndexOf('# ---------------------------------------------------------------- 마무리')
$syncCut = Join-Path $sy 'sync-cut.ps1'
Check '동기화를 단계 1·2 와 마무리로 뗄 수 있다' { ($cut3 -gt 0) -and ($cutEnd -gt $cut3) }
[System.IO.File]::WriteAllText($syncCut, $syncText.Substring(0, $cut3) + $syncText.Substring($cutEnd), (New-Object System.Text.UTF8Encoding($false)))
# 6단계 시험용 사본이다. 단계 1·2 와 6 과 마무리만 남긴다. 다른 시나리오가 6단계를 실행하지 않게 따로 둔다.
$cut6 = $syncText.IndexOf('# ---------------------------------------------------------------- 단계 6')
$cut7 = $syncText.IndexOf('# ---------------------------------------------------------------- 단계 7')
$syncCut6 = Join-Path $sy 'sync-cut6.ps1'
Check '동기화를 단계 6 만 남기고 뗄 수 있다' { ($cut6 -gt $cut3) -and ($cut7 -gt $cut6) -and ($cutEnd -gt $cut7) }
[System.IO.File]::WriteAllText($syncCut6, $syncText.Substring(0, $cut3) + $syncText.Substring($cut6, $cut7 - $cut6) + $syncText.Substring($cutEnd), (New-Object System.Text.UTF8Encoding($false)))

# 동기화 시나리오의 가짜 PC 에 설치되어 있는 플러그인이다. 플러그인을 추가할 때 이 목록만 고치면 된다.
$script:ScenarioIds = @('kw-control-tower@kiwoom-ax', 'kw-doc-formats@kiwoom-ax', 'kw-devops@kiwoom-ax', 'kw-dashboard@kiwoom-ax',
                        'kw-design@kiwoom-ax', 'kw-github@kiwoom-ax', 'document-skills@anthropic-agent-skills', 'disciplined-coder@chshin-tools')

function Invoke-SyncScenario {
    # 가짜 홈에서 떼어 낸 동기화를 실행하고 출력과 상태 파일과 설치된 플러그인의 버전을 돌려준다.
    #
    # 기본은 등록이 release_AX 이고 설치된 버전과 내려받은 마켓플레이스가 0.1.0 인 PC 다. 가짜 claude 가 0.2.0 으로 업데이트한다.
    # -Ref 는 두 등록 파일과 폴더의 브랜치다(빈 값이면 ref 없는 이전 등록과 main 폴더). -SettingsRef 는 settings.json 쪽만
    # 다르게 둔다. -UpdateSwitch 는 marketplace update 가 폴더를 등록의 ref 로 옮기는 진짜 동작을 흉내 낸다.
    # -NoRemote 는 세션 점검 훅이 GitHub 를 읽지 못했거나 읽지 않은 세션이다.
    param([string]$Mk = 'ok', [string]$Up = 'ok', [string]$State = '', [switch]$Brief, [string]$Steps = '', [int]$Budget = 0, [int]$Sleep = 0, [string]$Bin = '',
          [switch]$NoRanOnce, [string]$InstallFail = '', [string[]]$Drop = @(), [string]$Lock = '', [switch]$CloneCurrent, [string]$RealClone = '',
          [string[]]$Leftover = @(), [string]$Ref = 'release_AX', [string]$SettingsRef, [switch]$NoRegistration, [switch]$UpdateSwitch,
          [switch]$NoRemote, [string]$OldVersion = '0.1.0', [string]$Released = '0.1.0', [string]$UpPartial = '', [string]$ProjectVersion, [hashtable]$Source,
          [string]$ClaudeMd = $null, [string]$MemoryIndex = $null, [switch]$WhatIf, [switch]$Step6Code, [byte[]]$ClaudeMdBytes = $null, [string]$NewGuide)
    if (-not $PSBoundParameters.ContainsKey('SettingsRef')) { $SettingsRef = $Ref }
    $mkSource = { param($r) if ($Source) { return $Source }; $s = @{ source = 'github'; repo = 'KiwoomAX/kw-plugins' }; if ($r) { $s.ref = $r }; $s }
    $branch = if ($Ref) { $Ref } else { 'main' }
    $h = Join-Path $sy ("h-" + [guid]::NewGuid().ToString('n').Substring(0,6))
    $pd = Join-Path $h '.claude\plugins'
    New-Item -ItemType Directory -Force -Path (Join-Path $pd 'cache\x') | Out-Null
    # -NewGuide 는 새로 설치된 버전의 폴더에 있는 사내 지침이다.
    if ($NewGuide) {
        New-Item -ItemType Directory -Force -Path (Join-Path $pd 'cache\x\templates') | Out-Null
        [System.IO.File]::WriteAllText((Join-Path $pd 'cache\x\templates\claude-md-ko.md'), $NewGuide)
    }
    $ids = $script:ScenarioIds
    $plug = @{}; $en = @{}
    foreach ($id in $ids) {
        $plug[$id] = @(@{ installPath = (Join-Path $pd 'cache\x'); gitCommitSha = $shaOld; version = $OldVersion })
        $en[$id] = $true
    }
    foreach ($d in $Drop) { $plug.Remove($d) }
    if ($ProjectVersion) { $plug['kw-control-tower@kiwoom-ax'] += @{ scope = 'project'; installPath = (Join-Path $pd 'cache\x'); version = $ProjectVersion } }
    @{ version = 2; plugins = $plug } | ConvertTo-Json -Depth 6 | Set-Content (Join-Path $pd 'installed_plugins.json')
    $set = @{ enabledPlugins = $en }
    if (-not $NoRegistration) { $set.extraKnownMarketplaces = @{ 'kiwoom-ax' = @{ source = (& $mkSource $SettingsRef); autoUpdate = $true } } }
    $set | ConvertTo-Json -Depth 6 | Set-Content (Join-Path $h '.claude\settings.json')
    $(if ($NoRegistration) { @{} } else { @{ 'kiwoom-ax' = @{ source = (& $mkSource $Ref); autoUpdate = $true } } }) |
        ConvertTo-Json -Depth 5 | Set-Content (Join-Path $pd 'known_marketplaces.json')
    $g = Join-Path $pd 'marketplaces\kiwoom-ax\.git'
    New-Item -ItemType Directory -Force -Path (Join-Path $g 'refs\heads') | Out-Null
    "ref: refs/heads/$branch" | Set-Content (Join-Path $g 'HEAD')
    $(if ($CloneCurrent) { $shaNew } else { $shaOld }) | Set-Content (Join-Path $g "refs\heads\$branch")
    $mkFile = New-Item -ItemType Directory -Force -Path (Join-Path $pd 'marketplaces\kiwoom-ax\.claude-plugin')
    $vs = if ($Released -eq 'mixed') { @('0.2.0', '0.3.0') } else { @($Released, $Released) }
    @{ name = 'kiwoom-ax'; plugins = @($vs | ForEach-Object { @{ name = 'p'; version = $_ } }) } | ConvertTo-Json -Depth 4 | Set-Content (Join-Path $mkFile.FullName 'marketplace.json')
    if ($RealClone) {
        # git 으로 실제로 내려받은 마켓플레이스를 둔다. 원본 코드 저장소의 첫 commit 에서 $branch 브랜치만
        # 내려받은 뒤 원본의 release_AX 에만 2번째 commit 을 만든다.
        # $RealClone 이 'badjson' 이면 2번째 commit 의 마켓플레이스 파일이 JSON 형식이 아니다.
        $src = Join-Path $h 'src'; $mkDir = Split-Path -Parent $g
        Remove-Item -LiteralPath $mkDir -Recurse -Force
        New-Item -ItemType Directory -Force -Path (Join-Path $src '.claude-plugin') | Out-Null
        $git = @('-c', 'user.name=t', '-c', 'user.email=t@t', '-c', 'init.defaultBranch=main')
        & git -C $src init -q 2>&1 | Out-Null
        '{"name":"kiwoom-ax"}' | Set-Content (Join-Path $src '.claude-plugin\marketplace.json')
        & git -C $src add -A; & git @git -C $src commit -q -m one 2>&1 | Out-Null
        & git -C $src branch -M main 2>&1 | Out-Null   # 기본 브랜치 이름은 PC 의 git 설정마다 다르다
        & git -C $src branch release_AX 2>&1 | Out-Null
        & git clone -q --single-branch --branch $branch "file:///$($src -replace '\\', '/')" $mkDir 2>&1 | Out-Null
        & git -C $src checkout -q release_AX 2>&1 | Out-Null
        $(if ($RealClone -eq 'badjson') { '{ broken' } else { '{"name":"kiwoom-ax","v":2}' }) | Set-Content (Join-Path $src '.claude-plugin\marketplace.json')
        & git -C $src add -A; & git @git -C $src commit -q -m two 2>&1 | Out-Null
    }
    $u8 = New-Object System.Text.UTF8Encoding($false)
    if ($PSBoundParameters.ContainsKey('ClaudeMd')) { [System.IO.File]::WriteAllText((Join-Path $h '.claude\CLAUDE.md'), $ClaudeMd, $u8) }
    # -ClaudeMdBytes 는 인코딩이 섞인 파일처럼 글자로 적을 수 없는 본문이다.
    if ($null -ne $ClaudeMdBytes) { [System.IO.File]::WriteAllBytes((Join-Path $h '.claude\CLAUDE.md'), $ClaudeMdBytes) }
    if ($PSBoundParameters.ContainsKey('MemoryIndex')) {
        New-Item -ItemType Directory -Force -Path (Join-Path $h '.claude\global-memory') | Out-Null
        [System.IO.File]::WriteAllText((Join-Path $h '.claude\global-memory\MEMORY.md'), $MemoryIndex, $u8)
    }
    $(if ($NoRanOnce) { $State } else { "ranOnce=2026-01-01`n$State" }).Trim() | Set-Content (Join-Path $h '.claude\kw-control-tower.state')
    foreach ($lo in $Leftover) {
        $n, $age = $lo -split '\|'
        $dir = New-Item -ItemType Directory -Force -Path (Join-Path $pd "marketplaces\$n")
        'x' | Set-Content (Join-Path $dir.FullName 'f.txt')
        if ($age -ne 'fresh') { $dir.LastWriteTime = (Get-Date).AddMinutes(-15) }
    }
    $lockDir = Join-Path $h '.claude\kw-control-tower.sync.lock'
    if ($Lock) {
        New-Item -ItemType Directory -Force -Path $lockDir | Out-Null
        if ($Lock -eq 'stale') { (Get-Item -LiteralPath $lockDir).CreationTime = (Get-Date).AddMinutes(-15) }
        # 'alive' 는 이 검사 프로그램이 잠금을 쥔 것으로, 'dead' 는 시작 시각이 다른 프로그램(번호를 이어받은 새 프로그램)이 쥔 것으로 적는다.
        $ticks = (Get-Process -Id $PID).StartTime.ToUniversalTime().Ticks
        if ($Lock -eq 'alive') { "$PID|$ticks" | Set-Content -LiteralPath (Join-Path $lockDir 'owner') -NoNewline }
        if ($Lock -eq 'dead')  { "$PID|$($ticks - 1)" | Set-Content -LiteralPath (Join-Path $lockDir 'owner') -NoNewline }
    }
    $env:STUB_MK = $Mk; $env:STUB_UP = $Up; $env:STUB_NEW = $shaNew; $env:KWCT_REMOTE_HEAD = $(if ($NoRemote) { '' } else { "kiwoom-ax=$shaNew" }); $env:STUB_LOG = Join-Path $h 'calls.log'
    $env:STUB_SLEEP = if ($Sleep) { "$Sleep" } else { '' }
    $env:STUB_INSTALL_FAIL = $InstallFail
    $env:STUB_VER_NEW = '0.2.0'; $env:STUB_UP_PARTIAL = $UpPartial; $env:STUB_UPDATE_SWITCH = if ($UpdateSwitch) { 'yes' } else { '' }
    $out = & $ps7 -NoProfile -NonInteractive -ExecutionPolicy Bypass -Command "`$env:USERPROFILE='$h'; `$env:CLAUDE_PLUGIN_ROOT='$plugin'; `$env:PATH='$(if ($Bin) { $Bin } else { "$sy\bin" });' + `$env:PATH; & '$(if ($Step6Code) { $syncCut6 } else { $syncCut })' $(if ($Brief) { '-Brief' }) $(if ($WhatIf) { '-WhatIfOnly' }) $(if ($Steps) { "-Steps '$Steps'" }) $(if ($Budget) { "-BudgetSeconds $Budget" }); exit `$LASTEXITCODE" 2>&1
    $code = $LASTEXITCODE
    $log = Join-Path $h '.claude\kw-control-tower.sync.log'
    foreach ($v in 'STUB_MK', 'STUB_UP', 'STUB_NEW', 'KWCT_REMOTE_HEAD', 'STUB_LOG', 'STUB_SLEEP', 'STUB_INSTALL_FAIL', 'STUB_VER_NEW', 'STUB_UP_PARTIAL', 'STUB_UPDATE_SWITCH') { Remove-Item "Env:\$v" -ErrorAction SilentlyContinue }
    $ip = Get-Content (Join-Path $pd 'installed_plugins.json') -Raw | ConvertFrom-Json
    @{
        Home  = $h
        Out   = ($out | ForEach-Object { "$_" }) -join "`n"
        State = (Get-Content (Join-Path $h '.claude\kw-control-tower.state') -Raw)
        Ver   = @($ip.plugins.'kw-control-tower@kiwoom-ax')[0].version
        KnownRef    = (Get-Content (Join-Path $pd 'known_marketplaces.json') -Raw | ConvertFrom-Json).'kiwoom-ax'.source.ref
        SettingsRef = (Get-Content (Join-Path $h '.claude\settings.json') -Raw | ConvertFrom-Json).extraKnownMarketplaces.'kiwoom-ax'.source.ref
        Head  = "$(Get-Content (Join-Path $pd 'marketplaces\kiwoom-ax\.git\HEAD') -Raw -ErrorAction SilentlyContinue)".Trim()
        Guide = $(if (Test-Path -LiteralPath (Join-Path $h '.claude\kw-ax\claude-md-ko.md')) { [System.IO.File]::ReadAllText((Join-Path $h '.claude\kw-ax\claude-md-ko.md')) } else { '' })
        Log   = $(if (Test-Path -LiteralPath $log) { Get-Content -LiteralPath $log -Raw -Encoding UTF8 } else { '' })
        Calls = $(if (Test-Path -LiteralPath (Join-Path $h 'calls.log')) { Get-Content -LiteralPath (Join-Path $h 'calls.log') -Raw } else { '' })
        LockLeft = (Test-Path -LiteralPath $lockDir)
        Code  = $code
        Dirs  = @(Get-ChildItem -LiteralPath (Join-Path $pd 'marketplaces') -Directory -Force | ForEach-Object Name)
        Clone = $(if ($RealClone) { "$(& git -C (Join-Path $pd 'marketplaces\kiwoom-ax') rev-parse HEAD)".Trim() } else { '' })
        Src   = $(if ($RealClone) { "$(& git -C (Join-Path $h 'src') rev-parse HEAD)".Trim() } else { '' })
    }
}

$r = Invoke-SyncScenario -State "stuck-kiwoom-ax=$shaNew"
Check '업데이트에 성공하면 설치된 버전이 릴리즈된 버전이 된다' { $r.Ver -eq '0.2.0' }
Check '이전 버전이 적은 마켓플레이스 실패 기록을 삭제한다' { $r.State -notmatch 'stuck-kiwoom-ax' }
Check '업데이트에 성공하면 /reload-plugins 와 이전 버전 → 새 버전을 안내한다' {
    ($r.Out -match '(?m)^kw-control-tower: 버전이 바뀌었습니다\. 0\.1\.0 → 0\.2\.0\s*$') -and ($r.Out.TrimEnd() -match '/reload-plugins 를 입력해 주십시오\.$')
}
$r = Invoke-SyncScenario -Steps '1,2' -NewGuide '새 지침'
Check '업데이트에 성공하면 같은 실행에서 새 버전의 사내 지침을 복사한다' { ($r.Ver -eq '0.2.0') -and ($r.Guide -ceq '새 지침') -and ($r.Code -eq 0) }
$r = Invoke-SyncScenario -Step6Code -NewGuide '새 지침'
Check '업데이트한 실행의 6단계가 사내 지침을 이전 버전으로 되돌리지 않는다' { ($r.Ver -eq '0.2.0') -and ($r.Guide -ceq '새 지침') }
$r = Invoke-SyncScenario -Up 'fail' -Steps '1,2' -NewGuide '새 지침'
Check '업데이트에 실패하면 사내 지침을 복사하지 않는다' { ($r.Ver -eq '0.1.0') -and ($r.Guide -eq '') }
$r = Invoke-SyncScenario -Steps '1,2'
Check '새 버전 폴더에 사내 지침이 없어도 업데이트는 성공으로 끝난다' { ($r.Ver -eq '0.2.0') -and ($r.Code -eq 0) }
$r = Invoke-SyncScenario -Up 'late' -Steps '1,2' -NewGuide '새 지침'
Check '설치 기록이 늦게 바뀌어도 기다렸다가 확인하고 사내 지침을 복사한다' { ($r.Ver -eq '0.2.0') -and ($r.Guide -ceq '새 지침') -and ($r.Code -eq 0) }
$r = Invoke-SyncScenario -Up 'updatedfail' -Steps '1,2' -NewGuide '새 지침'
Check '다른 프로그램이 먼저 업데이트했으면 명령이 실패해도 성공으로 적는다' { ($r.Guide -ceq '새 지침') -and ($r.Code -eq 0) -and ($r.State -notmatch 'updateFails') }
$r = Invoke-SyncScenario -Steps '6'
Check '전달받은 단계가 아니면 실행하지 않는다' {
    ($r.Ver -eq '0.1.0') -and [string]::IsNullOrWhiteSpace($r.Calls) -and ($r.Out -match '이 단계는 고칠 것이 없어 건너뜁니다')
}
# 6단계: 원문 삭제 뒤 AX 블록과 전역 메모리 블록을 하나씩 둔다. 가짜 홈에서만 실행한다.
$dcBlock = "# BEGIN disciplined-coder (managed)`r`n@disciplined-coder/agent-principles.md`r`n# END disciplined-coder (managed)"
$r = Invoke-SyncScenario -Steps '6' -Step6Code -ClaudeMd ("직접 쓴 첫 줄`r`n직접 쓴 둘째 줄`r`n직접 쓴 셋째 줄`r`n`r`n$dcBlock`r`n")
$cm = [System.IO.File]::ReadAllText((Join-Path $r.Home '.claude\CLAUDE.md'))
$mi = Join-Path $r.Home '.claude\global-memory\MEMORY.md'
Check '6단계: 동기화 출력이 삭제한 줄 수를 알린다' {
    $r.Out.Contains('직접 쓴 내용 3줄을 지웠습니다')
}
Check '6단계: 원문을 지우고 AX 블록과 전역 메모리 블록을 하나씩 둔다' {
    ($cm -notmatch '직접 쓴') -and (@([regex]::Matches($cm, '(?m)^# BEGIN AX\b')).Count -eq 1) -and
    (@([regex]::Matches($cm, '(?m)^# BEGIN global-memory\b')).Count -eq 1) -and ($cm.Contains($dcBlock)) -and
    (Test-Path -LiteralPath $mi) -and ([System.IO.File]::ReadAllText($mi) -ceq '# 전역 메모리 목차')
}
Check '6단계: 삭제한 원문을 옮길내용 폴더에 남긴다' {
    $mv = @(Get-ChildItem -LiteralPath (Join-Path $r.Home '.claude\global-memory\_옮길내용') -File -ErrorAction SilentlyContinue)
    ($mv.Count -eq 1) -and ([System.IO.File]::ReadAllText($mv[0].FullName).Contains('직접 쓴 둘째 줄'))
}
$r2 = Invoke-SyncScenario -Steps '6' -Step6Code -ClaudeMd $cm
Check '6단계: 다시 실행하면 파일이 바뀌지 않는다' {
    [System.IO.File]::ReadAllText((Join-Path $r2.Home '.claude\CLAUDE.md')) -ceq $cm
}
$r = Invoke-SyncScenario -Steps '6' -Step6Code
$cm = [System.IO.File]::ReadAllText((Join-Path $r.Home '.claude\CLAUDE.md'))
Check '6단계: CLAUDE.md 가 없어도 두 블록을 만든다' {
    (@([regex]::Matches($cm, '(?m)^# BEGIN AX\b')).Count -eq 1) -and (@([regex]::Matches($cm, '(?m)^# BEGIN global-memory\b')).Count -eq 1) -and
    (Test-Path -LiteralPath (Join-Path $r.Home '.claude\global-memory\MEMORY.md'))
}
$r = Invoke-SyncScenario -Steps '6' -Step6Code -ClaudeMd "# 내 지침`n" -MemoryIndex "# 내가 고친 목차`n- 항목"
Check '6단계: 목차가 있으면 고치지 않는다' {
    [System.IO.File]::ReadAllText((Join-Path $r.Home '.claude\global-memory\MEMORY.md')) -ceq "# 내가 고친 목차`n- 항목"
}
$r = Invoke-SyncScenario -Steps '6' -Step6Code -ClaudeMd "#   BEGIN AX 설치`n@kw-ax/claude-md-ko.md`n#  END AX 설치`n"
Check '6단계: 공백이 다른 표시 줄의 블록도 알아보고 하나 더 붙이지 않는다' {
    $t = [System.IO.File]::ReadAllText((Join-Path $r.Home '.claude\CLAUDE.md'))
    @([regex]::Matches($t, '(?m)^[ \t]*#[ \t]*BEGIN[ \t]+AX\b')).Count -eq 1
}
# 다른 블록 안에 우리 시작 표시 줄이 끼어 있으면 삭제 단계가 그 줄만 지운다. 남기면 수리가 그 줄부터 끝 표시 줄까지를 한 블록으로 보고 사이의 블록을 지운다.
$inner = "# BEGIN disciplined-coder (managed)`n@disciplined-coder/agent-principles.md`n# BEGIN AX old`n# END disciplined-coder`n`n" +
         "# BEGIN global-memory (x)`n@global-memory/MEMORY.md`n# END global-memory`n`n# BEGIN AX 설치 (x)`n@kw-ax/claude-md-ko.md`n# END AX 설치`n"
$r = Invoke-SyncScenario -Steps '6' -Step6Code -ClaudeMd $inner
Check '6단계: 다른 블록 안에 낀 시작 표시 줄만 지우고 블록은 모두 남긴다' {
    $t = [System.IO.File]::ReadAllText((Join-Path $r.Home '.claude\CLAUDE.md')) -replace "`r`n", "`n"
    $t.Contains("# BEGIN disciplined-coder (managed)`n@disciplined-coder/agent-principles.md`n# END disciplined-coder") -and
    (@([regex]::Matches($t, '(?m)^# BEGIN AX\b')).Count -eq 1) -and (@([regex]::Matches($t, '(?m)^# BEGIN global-memory\b')).Count -eq 1) -and
    ($r.State -notmatch 'stuck-step6')
}
$other = "# BEGIN AX-old`n@x.md`n# END AX-old`n"
$r = Invoke-SyncScenario -Steps '6' -Step6Code -ClaudeMd $other
Check '6단계: AX-old 같은 다른 이름의 블록은 그대로 두고 우리 블록을 따로 둔다' {
    $t = [System.IO.File]::ReadAllText((Join-Path $r.Home '.claude\CLAUDE.md'))
    $t.Contains($other.TrimEnd()) -and (@([regex]::Matches($t, '(?m)^# BEGIN AX 설치')).Count -eq 1)
}
Check '6단계: 지운 줄이 없으면 삭제 단계 문구를 쓰지 않는다' { $r.Out -notmatch '블록 밖 원문은 삭제 단계에서 정리했습니다' }
$r = Invoke-SyncScenario -Steps '6' -Step6Code -ClaudeMd "직접 쓴 줄`n"
Check '6단계: 지운 줄이 있으면 삭제 단계 문구를 쓴다' { $r.Out -match '블록 밖 원문은 삭제 단계에서 정리했습니다' }
$r = Invoke-SyncScenario -Steps '6' -Step6Code -WhatIf -ClaudeMd "직접 쓴 줄`n"
Check '6단계: 미리보기는 아무것도 쓰지 않는다' {
    ([System.IO.File]::ReadAllText((Join-Path $r.Home '.claude\CLAUDE.md')) -ceq "직접 쓴 줄`n") -and
    -not (Test-Path -LiteralPath (Join-Path $r.Home '.claude\global-memory')) -and
    -not (Test-Path -LiteralPath (Join-Path $r.Home '.claude\kw-control-tower-backups'))
}
# 수리는 AX 블록을 템플릿으로 다시 쓴다. 그 안에 쓴 원문은 삭제 단계가 먼저 옮길내용 파일로 남겨야 사라지지 않는다.
$r = Invoke-SyncScenario -Steps '6' -Step6Code -ClaudeMd "# BEGIN AX 설치 (x)`n@kw-ax/claude-md-ko.md`n사용자가 블록 안에 쓴 지시`n# END AX 설치`n"
Check '6단계: AX 블록 안에 쓴 원문은 옮길내용 파일에 남고 그대로 두었다고 하지 않는다' {
    $mv = @(Get-ChildItem -LiteralPath (Join-Path $r.Home '.claude\global-memory\_옮길내용') -File -ErrorAction SilentlyContinue)
    $t = [System.IO.File]::ReadAllText((Join-Path $r.Home '.claude\CLAUDE.md'))
    ($mv.Count -eq 1) -and [System.IO.File]::ReadAllText($mv[0].FullName).Contains('사용자가 블록 안에 쓴 지시') -and
        -not $t.Contains('사용자가 블록 안에 쓴 지시') -and ($r.Out -notmatch '그대로 두었습니다')
}
# 블록 안의 CP949 @import 줄은 남고 원문은 옮긴다. 어느 쪽도 깨진 글자로 바뀌면 안 된다.
try { [System.Text.Encoding]::RegisterProvider([System.Text.CodePagesEncodingProvider]::Instance) } catch { }
$cp949s = [System.Text.Encoding]::GetEncoding(949)
$u8s = New-Object System.Text.UTF8Encoding($false)
$r = Invoke-SyncScenario -Steps '6' -Step6Code -ClaudeMdBytes ([byte[]]($u8s.GetBytes("# BEGIN credit-report (x)`r`n@credit-report/m.md`r`n") +
    $cp949s.GetBytes("@credit-report/팀메모.md`r`n팀 메모 한 줄`r`n") + $u8s.GetBytes("# END credit-report`r`n`r`n") + $cp949s.GetBytes("# 직접 쓴 한글 줄`r`n")))
Check '6단계: CP949 줄을 깨진 글자 없이 옮기고 다시 쓴다' {
    $t = (New-Object System.Text.UTF8Encoding($false, $true)).GetString([System.IO.File]::ReadAllBytes((Join-Path $r.Home '.claude\CLAUDE.md')))
    $mv = @(Get-ChildItem -LiteralPath (Join-Path $r.Home '.claude\global-memory\_옮길내용') -File -ErrorAction SilentlyContinue)
    $t.Contains("@credit-report/m.md`r`n@credit-report/팀메모.md`r`n# END credit-report") -and -not $t.Contains([string][char]0xFFFD) -and
        ($mv.Count -eq 1) -and [System.IO.File]::ReadAllText($mv[0].FullName).Contains("팀 메모 한 줄`r`n# 직접 쓴 한글 줄")
}
$r = Invoke-SyncScenario -Steps '1,2'
Check '전달받은 단계는 실행한다' { $r.Ver -eq '0.2.0' }
# 훅의 제한 시간은 90초다. 동기화가 그것을 넘기면 알림이 사라진다고 보고, 동기화 스스로 멈추고 남은
# 단계를 다음 세션으로 미룬다. .ps1 가짜 프로그램은 이 프로그램 안에서 실행되어 한 호출 안에서는
# 중단할 수 없다.
$r = Invoke-SyncScenario -Budget 3 -Sleep 4 -Brief
Check '제한 시간을 넘기면 남은 호출을 하지 않고 다음 세션으로 미룬다' {
    ($r.Ver -eq '0.1.0') -and ($r.Out -match '다음 세션으로 미뤘습니다') -and ($r.Calls -notmatch 'plugin update')
}
# 진짜 claude.exe 호출은 제한 시간을 넘기면 동기화가 중단한다. 인자와 표준입력에 관계없이 30초를
# 기다리는 claude.cmd 를 두고 확인한다. .cmd 는 CreateProcess 가 cmd.exe 로 실행한다.
$hang = Join-Path $sy 'hang'
New-Item -ItemType Directory -Force -Path $hang | Out-Null
'@ping -n 30 127.0.0.1 >nul' | Set-Content -LiteralPath (Join-Path $hang 'claude.cmd') -Encoding ascii
$sw = [System.Diagnostics.Stopwatch]::StartNew()
$hangRun = Invoke-SyncScenario -Budget 3 -Bin $hang -Steps '1'
$sw.Stop()
Check '제한 시간을 넘긴 claude 호출을 중단한다' {
    ($sw.Elapsed.TotalSeconds -lt 20) -and ($hangRun.Out -match '제한 시간이 다 되어 멈췄습니다')
}
$r = Invoke-SyncScenario -Steps '2' -Drop 'document-skills@anthropic-agent-skills' -InstallFail 'document-skills@anthropic-agent-skills'
Check '단계가 실패하면 그 단계의 확인값을 적는다' { $r.State -match '(?m)^stuck-step2=[0-9A-F]{32}\s*$' }
# 마켓플레이스 업데이트는 세션마다 다시 시도한다. 확인값을 적으면 그날 단계 1 이 보류된다.
$r = Invoke-SyncScenario -Mk 'fail' -Steps '1'
Check '마켓플레이스를 업데이트하지 못해도 단계 확인값을 적지 않는다' { $r.State -notmatch 'stuck-step1' }
# 다른 프로그램이 내려받은 마켓플레이스 폴더를 사용 중이어서 클로드 코드가 교체하지 못하면 그 안에서
# git 으로 업데이트한다(2026-10-12).
$r = Invoke-SyncScenario -Mk 'inuse' -Steps '1' -RealClone 'ok'
Check '내려받은 마켓플레이스 폴더가 사용 중이면 그 안에서 git 으로 업데이트한다' {
    ($r.Clone -eq $r.Src) -and ($r.Out -notmatch '마켓플레이스를 업데이트하지 못했습니다') -and ($r.State -match '(?m)^refreshed=')
}
$r = Invoke-SyncScenario -Mk 'inuse' -Steps '1' -RealClone 'badjson'
Check '받아 둔 체크포인트의 마켓플레이스 파일에 형식 오류가 있으면 업데이트하지 않고 실패로 알린다' {
    ($r.Clone -ne $r.Src) -and ($r.Out -match '마켓플레이스를 업데이트하지 못했습니다')
}
$r = Invoke-SyncScenario -Mk 'fail' -Steps '1' -RealClone 'ok'
Check '폴더가 사용 중이어서가 아닌 실패에는 git 으로 업데이트하지 않는다' { $r.Clone -ne $r.Src }
# 내려받은 마켓플레이스가 이전 릴리즈라 단계 2 가 업데이트할 것이 없다고 본 실행도 GitHub 의 release_AX 까지
# 업데이트하지 못했으면 실패해야 재시도가 멈추지 않는다.
$r = Invoke-SyncScenario -Steps '2'
Check '내려받은 마켓플레이스가 GitHub 의 release_AX 가 아니면 0 이 아닌 코드로 종료한다' { ($r.Ver -eq '0.1.0') -and ($r.Code -ne 0) }
$r = Invoke-SyncScenario -Mk 'inuse' -Steps '1' -RealClone 'ok' -Budget 20
Check '남은 시간이 모자라면 git 으로 업데이트하지 않는다' { $r.Clone -ne $r.Src }
# --- 마켓플레이스 등록을 release_AX 로 바꾸기
# 동기화가 git 으로 GitHub 를 확인하는 주소를 이 PC 안의 저장소로 바꿔 네트워크에 나가지 않게 한다.
$gh = Join-Path $sy 'gh\KiwoomAX\kw-plugins.git'
New-Item -ItemType Directory -Force -Path $gh | Out-Null
& git -C $gh init -q; & git -C $gh -c user.name=t -c user.email=t@t commit -q --allow-empty -m x; & git -C $gh branch -M main
$env:GIT_CONFIG_COUNT = '1'; $env:GIT_CONFIG_KEY_0 = "url.file:///$((Join-Path $sy 'gh') -replace '\\', '/')/.insteadOf"; $env:GIT_CONFIG_VALUE_0 = 'https://github.com/'
$r = Invoke-SyncScenario -Ref '' -NoRemote -Steps '1,2'
Check 'GitHub 에 release_AX 가 없으면 등록을 그대로 두고 실패로 세지 않는다' {
    (-not $r.KnownRef) -and (-not $r.SettingsRef) -and ($r.Code -eq 0) -and ($r.State -notmatch 'updateFails') -and ($r.Out -notmatch '바꾸지 못했습니다')
}
$r = Invoke-SyncScenario -NoRegistration -Steps '1'
Check 'GitHub 에 release_AX 가 없으면 브랜치를 지정하지 않고 등록한다' { $r.Calls -match '(?m)^plugin marketplace add KiwoomAX/kw-plugins\s*$' }
& git -C $gh branch release_AX
$r = Invoke-SyncScenario -Ref '' -UpdateSwitch -NoRemote -Steps '1,2'
Check '등록이 release_AX 가 아니면 두 등록 파일을 고쳐 release_AX 로 바꾸고 플러그인을 제거하지 않는다' {
    ($r.KnownRef -eq 'release_AX') -and ($r.SettingsRef -eq 'release_AX') -and ($r.Head -eq 'ref: refs/heads/release_AX') -and
    ($r.Out -match '마켓플레이스 등록을 release_AX 로 바꿨습니다') -and ($r.Calls -notmatch 'marketplace remove|plugin uninstall')
}
Check '등록을 바꾼 세션에 플러그인도 업데이트한다' { $r.Ver -eq '0.2.0' }
$r = Invoke-SyncScenario -SettingsRef '' -NoRemote -Steps '1'
Check 'settings.json 쪽만 ref 가 없어도 고친다' { ($r.KnownRef -eq 'release_AX') -and ($r.SettingsRef -eq 'release_AX') -and ($r.Out -match '등록을 release_AX 로 바꿨습니다') }
$r = Invoke-SyncScenario -Ref '' -NoRemote -Steps '1'
Check '등록 바꾸기에 실패하면 마켓플레이스 실패로 적고 GitHub 를 읽지 못한 세션에서도 센다' {
    ($r.Out -match '마켓플레이스 등록을 release_AX 로 바꾸지 못했습니다') -and ($r.Code -eq 1) -and
    ($r.State -match "(?m)^updateFails=$(Get-Date -Format 'yyyy-MM-dd');1\s*$") -and ($r.State -notmatch 'stuck-step1')
}
# 등록을 바꾸지 못한 PC 의 폴더는 main 이다. 거기 적힌 버전으로 업데이트하면 릴리즈하지 않은 내용이 들어간다.
$r = Invoke-SyncScenario -Ref '' -NoRemote -Released '0.2.0' -Steps '2'
Check '등록이 release_AX 가 아니면 플러그인을 업데이트하지 않는다' { $r.Calls -notmatch 'plugin update' }
$r = Invoke-SyncScenario -Ref '' -NoRemote -Mk 'inuse' -RealClone 'ok' -Budget 40 -Sleep 15 -Steps '1'
Check '남은 시간이 모자라면 등록 바꾸기를 미루고 실패로 세지 않는다' {
    ($r.Out -match '다음 세션으로 미뤘습니다') -and ($r.Out -notmatch '바꾸지 못했습니다') -and ($r.State -notmatch 'updateFails')
}
$r = Invoke-SyncScenario -NoRegistration -Steps '1'
Check '등록이 없는 PC 는 release_AX 를 지정해 등록한다' { $r.Calls -match '(?m)^plugin marketplace add KiwoomAX/kw-plugins#release_AX\s*$' }
Check '외부 마켓플레이스는 브랜치를 지정하지 않고 등록한다' { $r.Calls -match '(?m)^plugin marketplace add anthropics/skills\s*$' }
$r = Invoke-SyncScenario -Ref '' -NoRemote -Mk 'inuse' -Steps '1' -RealClone 'ok'
Check 'main 만 받은 폴더가 사용 중이면 그 안에서 git 으로 release_AX 로 옮긴다' {
    ($r.Clone -eq $r.Src) -and ($r.Head -eq 'ref: refs/heads/release_AX') -and ($r.Out -match '등록을 release_AX 로 바꿨습니다')
}
# --- 버전으로 업데이트 대상 고르기
$r = Invoke-SyncScenario -Steps '2' -OldVersion '0.2.0' -Released '0.2.0'
Check '버전이 같으면 commit 번호가 달라도 업데이트하지 않는다: 동기화' { $r.Calls -notmatch 'plugin update' }
$r = Invoke-SyncScenario -Steps '2' -OldVersion '0.10.0' -Released '0.9.0'
Check '설치된 버전이 릴리즈된 버전보다 높으면 내리지 않는다: 동기화' { $r.Calls -notmatch 'plugin update' }
$r = Invoke-SyncScenario -ProjectVersion '0.1.0'
Check '프로젝트 범위로 설치한 플러그인이 이전 버전이어도 실패로 적지 않는다: 동기화' { ($r.Ver -eq '0.2.0') -and ($r.Code -eq 0) -and ($r.Out -notmatch '업데이트에 실패') }
$r = Invoke-SyncScenario -NoRemote -Steps '1' -Source @{ source = 'directory'; path = 'C:\x' }
Check '브랜치를 지정할 수 없는 등록은 고치지 않고 실패로 적지 않는다' { ($r.KnownRef -eq $null) -and ($r.SettingsRef -eq $null) -and ($r.Code -eq 0) -and ($r.State -notmatch 'updateFails') }
$r = Invoke-SyncScenario -Steps '2' -Released 'mixed'
Check '릴리즈된 버전을 읽지 못하면 업데이트하지 않는다' { $r.Calls -notmatch 'plugin update' }
$r = Invoke-SyncScenario -Up 'noop'
Check '업데이트 명령이 성공해도 버전이 그대로면 실패로 적는다' { ($r.Code -eq 1) -and ($r.Out -match '업데이트에 실패했습니다: ') -and ($r.Out -notmatch 'reload-plugins') }
$r = Invoke-SyncScenario -UpPartial 'kw-devops@kiwoom-ax'
Check '일부 플러그인만 실패하면 그 플러그인만 실패로 적는다' { $r.Out -match '(?m)^  - kw-control-tower : 0\.1\.0 → 0\.2\.0 업데이트에 실패했습니다: kw-devops\s*$' }
$r = Invoke-SyncScenario -OldVersion $shaOld.Substring(0, 12)
Check '버전을 쓰기 전의 commit 번호에서 올라가면 이전 버전으로 적는다' { $r.Out -match '(?m)^kw-control-tower: 버전이 바뀌었습니다\. 이전 버전 → 0\.2\.0\s*$' }
$r = Invoke-SyncScenario -Steps '1' -State 'stuck-step1=00000000000000000000000000000000'
Check '단계가 성공하면 확인값을 삭제한다' { $r.State -notmatch 'stuck-step1' }
# 매번 제한 시간을 넘기는 단계를 클로드 코드를 시작할 때마다 다시 실행하지 않게, 중단된 단계도 그날은
# 다시 호출하지 않는다.
Check '제한 시간에 중단된 단계도 확인값을 적는다' { $hangRun.State -match '(?m)^stuck-step1=' }
# 시간이 모자라 시작하지 못한 호출은 실패로 적지 않는다. 원인이 앞 단계에 있다.
$r = Invoke-SyncScenario -Budget 30 -Sleep 22 -Steps '1,2'
Check '시작하지 못해 미룬 단계는 확인값을 적지 않는다' { ($r.Out -match '단계 2 는 다음 세션으로 미뤘습니다') -and ($r.State -notmatch 'stuck-step') }
# 권장은 플러그인마다 한 번이다. 하나가 실패해도 성공한 것은 기록되고, 실패한 것만 다시 해 본다.
$r = Invoke-SyncScenario -NoRanOnce -Steps '2' -InstallFail 'playwright@claude-plugins-official'
Check '권장 설치에 성공한 것만 기록한다' {
    ($r.State -match '(?m)^suggestedDone=.*superpowers@claude-plugins-official') -and
    ($r.State -notmatch 'playwright@claude-plugins-official')
}
# 권장 하나의 실패는 단계 2 전체를 막지 않는다. 막으면 같은 날 필수 플러그인 교정까지 보류된다.
Check '권장 설치 실패는 단계 확인값을 남기지 않는다' { $r.State -notmatch 'stuck-step2' }
# 기록된 것은 사용자가 제거한 뒤에도 다시 설치하지 않는다.
$r = Invoke-SyncScenario -NoRanOnce -Steps '2' -Drop 'kw-dashboard@kiwoom-ax' `
        -State 'suggestedDone=kw-devops@kiwoom-ax;kw-dashboard@kiwoom-ax;superpowers@claude-plugins-official;playwright@claude-plugins-official;frontend-design@claude-plugins-official'
Check '기록된 권장 플러그인은 제거해도 다시 설치하지 않는다' { $r.Calls -notmatch 'plugin install kw-dashboard' }
# ranOnce 만 있는 이전 버전의 PC 는 전환 때의 권장 목록을 처리한 것으로 본다. 그 목록의 것은 다시
# 설치하지 않고, 전환 뒤 권장에 새로 올린 것은 한 번 설치한다.
$r = Invoke-SyncScenario -Steps '2' -Drop 'superpowers@claude-plugins-official'
Check 'ranOnce 만 있는 PC 에서 이전 권장은 제거했으면 다시 설치하지 않는다' { $r.Calls -notmatch 'plugin install superpowers' }
$r = Invoke-SyncScenario -Steps '2' -Drop 'kw-dashboard@kiwoom-ax'
Check 'ranOnce 만 있는 PC 에도 새 권장은 한 번 설치한다' { $r.Calls -match 'plugin install kw-dashboard@kiwoom-ax' }
$r = Invoke-SyncScenario -Steps '1,2'
Check '동기화가 끝나면 잠금을 삭제한다' { ($r.Ver -eq '0.2.0') -and -not $r.LockLeft }
$r = Invoke-SyncScenario -Steps '1,2' -Lock 'fresh'
Check '다른 동기화가 실행 중이면 건너뛴다' { ($r.Ver -eq '0.1.0') -and ($r.Out -match '이번에는 건너뜁니다') -and ($r.Code -eq 0) }
$r = Invoke-SyncScenario -Steps '1,2' -Lock 'stale'
Check '10분 넘은 잠금은 삭제하고 실행한다' { ($r.Ver -eq '0.2.0') -and -not $r.LockLeft }
# 강제 종료된 동기화의 잠금은 10분을 기다리지 않고 삭제한다. 17:07 동기화가 남긴 잠금이 다음 세션의 Node.js 업데이트를 건너뛰게 한 일이 있었다.
$r = Invoke-SyncScenario -Steps '1,2' -Lock 'dead'
Check '잠금을 만든 프로그램이 종료되었으면 바로 삭제하고 실행한다' { ($r.Ver -eq '0.2.0') -and -not $r.LockLeft }
$r = Invoke-SyncScenario -Steps '1,2' -Lock 'alive'
Check '잠금을 만든 프로그램이 실행 중이면 건너뛴다' { ($r.Ver -eq '0.1.0') -and ($r.Out -match '이번에는 건너뜁니다') }
# 제한 시간에 중단된 실행도 잠금을 남기지 않는다. 위의 중단 시나리오를 다시 실행한다.
$r = Invoke-SyncScenario -Budget 3 -Bin $hang -Steps '1'
Check '제한 시간에 중단된 실행도 잠금을 삭제한다' { -not $r.LockLeft }

$r = Invoke-SyncScenario -Up 'fail'
Check 'plugin update 가 실패해도 마켓플레이스 실패 기록을 남기지 않는다' { $r.State -notmatch 'stuck-kiwoom-ax' }
Check 'plugin update 가 실패하면 재시작 대신 버전 알림과 명령을 낸다' {
    ($r.Out -notmatch 'reload-plugins') -and ($r.Out -match '(?m)^kw-control-tower: 플러그인 버전 알림') -and
    ($r.Out -match 'kw-control-tower : 0\.1\.0 → 0\.2\.0 업데이트에 실패했습니다: .*kw-control-tower') -and ($r.Out -match '(?m)^\s+claude plugin update kw-control-tower@kiwoom-ax')
}

$r = Invoke-SyncScenario -Mk 'fail'
Check '마켓플레이스를 업데이트하지 못하면 새 릴리즈를 받지 못했다고 알리고 실패 횟수를 센다' {
    ($r.Out -match '(?m)^  - kw-control-tower : GitHub 에 새 릴리즈가 있지만 받지 못했습니다\.\s*$') -and
    ($r.Out -match '(?m)^\s+claude plugin marketplace update kiwoom-ax') -and ($r.Out -notmatch '(?m)^\s+claude plugin update ') -and
    ($r.State -match "(?m)^updateFails=$(Get-Date -Format 'yyyy-MM-dd');1\s*$") -and ($r.Code -eq 1)
}

# 세션 점검 훅은 동기화를 -Brief 로 호출한다. 진행 출력은 기록 파일로 가고 화면에는 재시작
# 안내와 업데이트한 플러그인 한 줄씩만 남는다.
$r = Invoke-SyncScenario -Brief
Check '짧게 부르면 버전 한 줄과 한 일을 내고 맨 끝에 표시 줄을 낸다' {
    $lines = @($r.Out -split "`n" | ForEach-Object { $_.Trim() } | Where-Object { $_ })
    ($lines[0] -eq 'kw-control-tower: 버전이 바뀌었습니다. 0.1.0 → 0.2.0') -and ($lines[-1] -eq '@@reload-plugins@@') -and
        (@($lines | Where-Object { $_ -match '버전이 바뀌었습니다|@@' }).Count -eq 2) -and
        ($r.Out -notmatch "$($shaOld.Substring(0, 7))|$($shaNew.Substring(0, 7))")
}
Check '짧게 부르면 진행 출력을 기록 파일에 남긴다' {
    ($r.Log -match '1\. 마켓플레이스를 등록하고') -and ($r.Log -match '플러그인을 새 버전으로 업데이트했습니다')
}
$r = Invoke-SyncScenario -Brief -Up 'fail'
Check '짧게 불러도 업데이트 실패는 명령과 함께 한 번만 알린다' {
    ($r.Out -match '(?m)^kw-control-tower: 플러그인 버전 알림') -and
        ($r.Out -match '(?m)^\s+claude plugin update kw-control-tower@kiwoom-ax') -and
        (([regex]::Matches($r.Out, '(?m)^  - kw-control-tower : ')).Count -eq 1) -and ($r.Out -notmatch '마켓플레이스를 등록하고')
}
# 업데이트는 세션마다 시도하되 하루 3번 실패하거나 제한 시간에 막히면 다음 날로 미룬다(2026-10-12 사용자 결정).
$today = Get-Date -Format 'yyyy-MM-dd'
$r = Invoke-SyncScenario -Brief -Up 'fail'
Check '첫 실패는 횟수만 적고 다음 세션에 다시 시도한다고 알린다' {
    ($r.State -match "(?m)^updateFails=$today;1\s*$") -and ($r.Out -match '다음 세션을 시작할 때 다시 시도합니다\. 오늘 1/3')
}
$r = Invoke-SyncScenario -Brief -Up 'fail' -State "updateFails=$today;2"
Check '그날 3번째 실패면 다음 날로 미룬다고 알린다' {
    ($r.State -match "(?m)^updateFails=$today;3\s*$") -and ($r.Out -match '오늘은 더 시도하지 않습니다')
}
$r = Invoke-SyncScenario -Brief -Up 'fail' -State 'updateFails=2000-01-01;3'
Check '날짜가 바뀌면 실패 횟수를 1 부터 다시 센다' { $r.State -match "(?m)^updateFails=$today;1\s*$" }
$r = Invoke-SyncScenario -Budget 3 -Sleep 4 -Brief
Check '제한 시간에 막히면 바로 다음 날로 미룬다' {
    ($r.State -match "(?m)^updateFails=$today;3\s*$") -and ($r.Out -match '날짜가 바뀐 뒤 처음 시작하는 세션에서')
}
$r = Invoke-SyncScenario -Brief -State "updateFails=$today;2"
Check '업데이트에 성공하면 실패 횟수를 삭제한다' { ($r.Ver -eq '0.2.0') -and ($r.State -notmatch 'updateFails') }
Check '훅과 동기화의 하루 실패 허용 횟수가 같다' {
    ($syncCode -match '\$script:MaxFails = 3\b') -and ($hookCode -match "\[int\]\`$fN -ge 3\)")
}
# 남은 교체 폴더는 마켓플레이스를 구분하지 않고 삭제한다. 등록된 이름과 방금 바뀐 폴더는 남긴다.
$r = Invoke-SyncScenario -Steps '1' -Leftover 'kiwoom-ax.bak', 'other..clone', 'third.bak|fresh', 'keep'
Check '남은 마켓플레이스 교체 폴더를 삭제한다' {
    ($r.Dirs -notcontains 'kiwoom-ax.bak') -and ($r.Dirs -notcontains 'other..clone') -and
    ($r.Dirs -contains 'third.bak') -and ($r.Dirs -contains 'keep') -and ($r.Dirs -contains 'kiwoom-ax')
}
# 이전 단계 8 이 적은 줄을 동기화가 삭제한다. 남기면 읽는 곳이 없는 줄이 상태 파일에 영영 남는다.
$r = Invoke-SyncScenario -State "python3=redirector`npython3Target=C:\x\python3.exe"
Check '동기화가 이전 python3 판정 줄을 삭제한다' { $r.State -notmatch '(?m)^python3' }
Remove-Item Env:\GIT_CONFIG_COUNT, Env:\GIT_CONFIG_KEY_0, Env:\GIT_CONFIG_VALUE_0 -ErrorAction SilentlyContinue
Remove-Item -LiteralPath $sy -Recurse -Force -ErrorAction SilentlyContinue

# --- 출력 스타일 -------------------------------------------------------------
Write-Host ''
Write-Host '출력 스타일'
# 동기화의 앞머리와 단계 8 부터 마무리까지만 떼어 가짜 홈에서 실행한다. 클로드를 다루는 단계가 없어
# 테스트용 가짜 프로그램이 필요 없다. 아래 기본 모델 검사도 같은 복사본으로 단계 9 를 실행한다.
$os = Join-Path ([System.IO.Path]::GetTempPath()) ("kwct-os-" + [guid]::NewGuid().ToString('n').Substring(0,8))
New-Item -ItemType Directory -Force -Path $os | Out-Null
$cut1 = $syncText.IndexOf('# ---------------------------------------------------------------- 단계 1')
$cut8 = $syncText.IndexOf('# ---------------------------------------------------------------- 단계 8')
$osCut = Join-Path $os 'sync-os.ps1'
[System.IO.File]::WriteAllText($osCut, $syncText.Substring(0, $cut1) + $syncText.Substring($cut8), (New-Object System.Text.UTF8Encoding($false)))

function Invoke-OutputStyle {
    # $Settings 가 $null 이면 settings.json 을 만들지 않는다. 문자열이면 그대로 쓴다.
    param($Settings, [string]$Step = '8')
    $h = Join-Path $os ("h-" + [guid]::NewGuid().ToString('n').Substring(0,6))
    New-Item -ItemType Directory -Force -Path (Join-Path $h '.claude') | Out-Null
    $sp = Join-Path $h '.claude\settings.json'
    if ($null -ne $Settings) { [System.IO.File]::WriteAllText($sp, $Settings, (New-Object System.Text.UTF8Encoding($false))) }
    $out = & $ps7 -NoProfile -NonInteractive -ExecutionPolicy Bypass -Command "`$env:USERPROFILE='$h'; `$env:CLAUDE_PLUGIN_ROOT='$plugin'; & '$osCut' -Brief -Steps '$Step'; exit `$LASTEXITCODE" 2>&1
    @{
        Code = $LASTEXITCODE
        Out  = ($out | ForEach-Object { "$_" }) -join "`n"
        Text = $(if (Test-Path -LiteralPath $sp) { [System.IO.File]::ReadAllText($sp) } else { $null })
        Bak  = (Test-Path -LiteralPath "$sp.kw.bak")
    }
}

$r = Invoke-OutputStyle '{ "model": "opus", "enabledPlugins": { "a@b": true } }'
Check '항목이 없으면 Concise 를 넣고 다른 항목은 그대로 둔다' {
    $j = $r.Text | ConvertFrom-Json
    ($j.outputStyle -ceq 'Concise') -and ($j.model -eq 'opus') -and ($j.enabledPlugins.'a@b' -eq $true)
}
Check '넣기 전에 백업을 남긴다' { $r.Bak }
Check '넣었으면 백업 경로와 되돌리는 법을 한 줄로 알린다' {
    $r.Out -match '(?m)^  - 전역 설정에 "outputStyle": "Concise" 를 적용했습니다\(백업: .+settings\.json\.kw\.bak\)\. 되돌리려면 값을 "default" 로 바꾸십시오\.$'
}
$r = Invoke-OutputStyle '{ "outputStyle": "default" }'
Check '항목이 있으면 값이 무엇이든 그대로 두고 말하지 않는다' {
    ($r.Text -match '"outputStyle": "default"') -and -not $r.Bak -and [string]::IsNullOrWhiteSpace($r.Out)
}
$r = Invoke-OutputStyle '{ "outputStyle": '
Check 'JSON 이 깨져 있으면 고치지 않는다' { ($r.Text -eq '{ "outputStyle": ') -and -not $r.Bak -and ($r.Code -ne 0) }
$r = Invoke-OutputStyle $null
Check 'settings.json 이 없으면 만들지 않는다' { ($null -eq $r.Text) -and [string]::IsNullOrWhiteSpace($r.Out) }

# 점검은 항목이 없을 때만 단계 8 을 전달한다. 동기화 스크립트를 뺀 복사본으로 훅을 실행하면 목록과
# 다른 곳의 나열이 그대로 나온다.
$osQuiet = Join-Path $os 'quiet'
Copy-Item -LiteralPath $plugin -Destination $osQuiet -Recurse
Remove-Item -LiteralPath (Join-Path $osQuiet 'scripts\sync.ps1')
function Invoke-HookWith([string]$Settings) {
    $h = Join-Path $os ("k-" + [guid]::NewGuid().ToString('n').Substring(0,6))
    New-Item -ItemType Directory -Force -Path (Join-Path $h '.claude\plugins') | Out-Null
    [System.IO.File]::WriteAllText((Join-Path $h '.claude\settings.json'), $Settings, (New-Object System.Text.UTF8Encoding($false)))
    $out = & $ps7 -NoProfile -NonInteractive -ExecutionPolicy Bypass -Command "`$env:USERPROFILE='$h'; `$env:CLAUDE_PLUGIN_ROOT='$osQuiet'; & '$osQuiet\hooks\session-check.ps1'" 2>&1
    ($out | ForEach-Object { "$_" }) -join "`n"
}
Check '점검이 outputStyle 항목이 없으면 알린다' { (Invoke-HookWith '{}') -match 'outputStyle 이 없습니다' }
Check '점검이 outputStyle 항목이 있으면 말하지 않는다' { (Invoke-HookWith '{ "outputStyle": "default" }') -notmatch 'outputStyle' }

# --- 기본 모델 ---------------------------------------------------------------
Write-Host ''
Write-Host '기본 모델'
Check '목록에 모델 허용 목록이 없고 기본 모델이 있다' { ($null -eq $mf.PSObject.Properties['availableModels']) -and $mf.defaultModel }
$r = Invoke-OutputStyle '{ "enabledPlugins": { "a@b": true } }' -Step '9'
Check 'model 항목이 없으면 목록의 기본 모델을 넣고 다른 항목은 그대로 둔다' {
    $j = $r.Text | ConvertFrom-Json
    ($j.model -ceq $mf.defaultModel) -and ($j.enabledPlugins.'a@b' -eq $true)
}
Check '넣기 전에 백업을 남기고 한 줄로 알린다' {
    $r.Bak -and ($r.Out -match '(?m)^  - 전역 설정에 "model": ".+" 를 적용했습니다\(백업: .+settings\.json\.kw\.bak\)\.')
}
$r = Invoke-OutputStyle '{ "model": "sonnet", "availableModels": ["opus", "fable"] }' -Step '9'
Check 'model 항목이 있고 사용자가 적은 허용 목록이면 그대로 두고 말하지 않는다' {
    $j = $r.Text | ConvertFrom-Json
    ($j.model -eq 'sonnet') -and ((@($j.availableModels) -join ',') -ceq 'opus,fable') -and -not $r.Bak -and [string]::IsNullOrWhiteSpace($r.Out)
}
# 이전 버전의 동기화가 적은 값이 남으면 모델 제한이 계속 적용되므로 제거한다.
$r = Invoke-OutputStyle '{ "model": "sonnet", "availableModels": ["opus", "sonnet", "haiku"] }' -Step '9'
Check '이전 동기화가 적은 모델 허용 목록을 제거하고 model 은 그대로 둔다' {
    $j = $r.Text | ConvertFrom-Json
    ($null -eq $j.PSObject.Properties['availableModels']) -and ($j.model -eq 'sonnet') -and $r.Bak -and ($r.Out -match '이전 모델 허용 목록\("availableModels"\)을 제거했습니다')
}
$r = Invoke-OutputStyle '{ "model": ' -Step '9'
Check '기본 모델 단계는 JSON 이 깨져 있으면 고치지 않는다' { ($r.Text -eq '{ "model": ') -and -not $r.Bak -and ($r.Code -ne 0) }
$r = Invoke-OutputStyle $null -Step '9'
Check '기본 모델 단계는 settings.json 이 없으면 만들지 않는다' { ($null -eq $r.Text) -and [string]::IsNullOrWhiteSpace($r.Out) }
Check '점검이 model 항목이 없으면 알린다' { (Invoke-HookWith '{}') -match '기본 모델\(model\)이 없습니다' }
Check '점검이 이전 모델 허용 목록이 남아 있으면 알린다' { (Invoke-HookWith '{ "model": "opus", "availableModels": ["opus", "sonnet", "haiku"] }') -match '이전 모델 허용 목록이 남아 있습니다' }
Check '점검이 model 항목이 있으면 말하지 않는다' { (Invoke-HookWith '{ "model": "fable", "availableModels": ["fable"] }') -notmatch '모델' }

# --- Node.js 버전 -------------------------------------------------------------
Write-Host ''
Write-Host 'Node.js 버전'
$minNode = [version]$mf.minNodeVersion
$minRe = [regex]::Escape($mf.minNodeVersion)
Check '목록의 Node.js 기준을 버전으로 읽을 수 있다' { $null -ne $minNode }
# 가짜 node.exe 는 윈도우에 들어 있는 .NET Framework 의 csc.exe 로 만든다. 실제 node.exe 처럼 제품 이름과
# 버전을 파일의 버전 정보에 넣는다. 훅은 node 를 실행하지 않으므로 내용은 비어 있어도 된다.
$csc = Join-Path $env:SystemRoot 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'
function New-FakeNode([string]$Dir, [string]$Version, [string]$Product = 'Node.js') {
    New-Item -ItemType Directory -Force -Path $Dir | Out-Null
    $src = Join-Path $Dir 'node.cs'
    Set-Content -LiteralPath $src -Encoding ascii -Value "[assembly: System.Reflection.AssemblyProduct(`"$Product`")] [assembly: System.Reflection.AssemblyFileVersion(`"$Version`")] class P { static void Main() {} }"
    & $csc /nologo /target:exe "/out:$(Join-Path $Dir 'node.exe')" $src | Out-Null
}
$pf = Join-Path $os 'pf'   # 가짜 %ProgramFiles%. winget 이 Node.js 를 설치하는 폴더가 그 아래 nodejs 다
New-FakeNode (Join-Path $pf 'nodejs') '1.0.0'
New-FakeNode (Join-Path $os 'nvm') '1.0.0'
New-FakeNode (Join-Path $os 'newer') "$($minNode.Major + 1).0.0"
New-FakeNode (Join-Path $os 'shim') '1.0.0' 'Volta'
# 이전 nvm-windows 처럼 winget 의 폴더를 nvm 의 폴더로 가는 링크로 만든 PC 다.
$pfLinked = Join-Path $os 'pf-linked'
New-Item -ItemType Directory -Force -Path $pfLinked | Out-Null
New-Item -ItemType Junction -Path (Join-Path $pfLinked 'nodejs') -Target (Join-Path $os 'nvm') | Out-Null
# 윈도우는 새 프로그램을 시작할 때 ProgramFiles 를 다시 정하므로, 실행된 훅 프로그램 안에서 바꾼다.
function Invoke-HookWithNode([string]$Bin, [string]$ProgramFiles = $pf, [string]$State = '') {
    $h = Join-Path $os ("k-" + [guid]::NewGuid().ToString('n').Substring(0,6))
    New-Item -ItemType Directory -Force -Path (Join-Path $h '.claude\plugins') | Out-Null
    [System.IO.File]::WriteAllText((Join-Path $h '.claude\settings.json'), '{}', (New-Object System.Text.UTF8Encoding($false)))
    if ($State) { [System.IO.File]::WriteAllText((Join-Path $h '.claude\kw-control-tower.state'), $State, (New-Object System.Text.UTF8Encoding($false))) }
    $out = & $ps7 -NoProfile -NonInteractive -ExecutionPolicy Bypass -Command "`$env:USERPROFILE='$h'; `$env:ProgramFiles='$ProgramFiles'; `$env:PATH='$Bin;' + `$env:PATH; `$env:CLAUDE_PLUGIN_ROOT='$osQuiet'; & '$osQuiet\hooks\session-check.ps1'" 2>&1
    ($out | ForEach-Object { "$_" }) -join "`n"
}
$today = Get-Date -Format 'yyyy-MM-dd'
# 동기화 스크립트를 뺀 복사본이라, 동기화가 고칠 것은 "  - " 로 시작해 나열된다.
$r = Invoke-HookWithNode (Join-Path $pf 'nodejs')
Check '점검이 winget 이 설치한 낮은 Node.js 를 동기화 단계 10 으로 넘긴다' { $r -match "  - Node\.js 1\.0\.0 이 기준 $minRe 보다 낮습니다\." }
$r = Invoke-HookWithNode (Join-Path $pf 'nodejs') $pf "nodeUpdate=$today"
Check '점검이 오늘 이미 업데이트를 시작했으면 다시 넘기지 않는다' { $r -notmatch 'Node\.js \d' }
$r = Invoke-HookWithNode (Join-Path $pf 'nodejs') $pf 'nodeUpdate=2000-01-01'
Check '점검이 지난날 시작한 업데이트가 실패했으면 다시 넘긴다' { $r -match '  - Node\.js 1\.0\.0 이 기준' }
$r = Invoke-HookWithNode (Join-Path $os 'nvm')
Check '점검이 다른 곳의 낮은 Node.js 에는 winget 대신 설치한 도구를 안내한다' {
    ($r -match "Node\.js 1\.0\.0\(.+\) 이 기준 $minRe 보다 낮습니다\. 이 Node\.js 를 설치한 도구로 업데이트하십시오") -and
    ($r -match 'winget 으로 설치하지 마라') -and ($r -notmatch '  - Node\.js')
}
$r = Invoke-HookWithNode (Join-Path $pfLinked 'nodejs') $pfLinked
Check '점검이 링크로 바뀐 winget 폴더의 Node.js 를 다른 곳의 것으로 본다' {
    ($r -match '이 Node\.js 를 설치한 도구로 업데이트하십시오') -and ($r -notmatch '  - Node\.js')
}
Check '점검이 기준 이상인 Node.js 는 말하지 않는다' { (Invoke-HookWithNode (Join-Path $os 'newer')) -notmatch 'Node\.js \d' }
Check '점검이 제품 이름이 Node.js 가 아닌 node.exe 는 판정하지 않는다' { (Invoke-HookWithNode (Join-Path $os 'shim')) -notmatch 'Node\.js \d' }
Check '점검이 Node.js 가 없으면 말하지 않는다' { (Invoke-HookWith '{}') -notmatch 'Node\.js \d' }
Remove-Item -LiteralPath (Join-Path $pfLinked 'nodejs') -Force

# 동기화 단계 10 은 update-node.ps1 을 별도 프로그램으로 띄운다. 가짜 winget 이 받은 인자와 종료 코드를 남긴다.
$wgBin = Join-Path $os 'wgbin'
New-Item -ItemType Directory -Force -Path $wgBin | Out-Null
Set-Content -LiteralPath (Join-Path $wgBin 'winget.cmd') -Encoding ascii -Value @(
    '@echo off', 'echo %*>"%~dp0args.txt"', 'if defined KW_FAKE_SLOW ping -n 16 127.0.0.1 >nul', 'echo fake winget output',
    'if defined KW_FAKE_RC exit /b %KW_FAKE_RC%', 'exit /b 0')
function Invoke-NodeStep([string]$UserHome, [string]$StepArgs) {
    $out = & $ps7 -NoProfile -NonInteractive -ExecutionPolicy Bypass -Command "`$env:USERPROFILE='$UserHome'; `$env:CLAUDE_PLUGIN_ROOT='$plugin'; `$env:PATH='$wgBin;' + `$env:PATH; & '$osCut' $StepArgs; exit `$LASTEXITCODE" 2>&1
    ($out | ForEach-Object { "$_" }) -join "`n"
}
function Wait-File([string]$Path, [string]$Pattern) {
    foreach ($i in 1..60) { if ((Test-Path -LiteralPath $Path) -and ((Get-Content -LiteralPath $Path -Raw) -match $Pattern)) { return $true }; Start-Sleep -Milliseconds 500 }
    return $false
}
$nh = Join-Path $os 'node-home'
New-Item -ItemType Directory -Force -Path (Join-Path $nh '.claude') | Out-Null
$nodeLog = Join-Path $nh '.claude\kw-control-tower.node-update.log'
$o = Invoke-NodeStep $nh "-Steps '10'"
Check '동기화 단계 10 이 업데이트를 띄우고 기다리지 않고 알린다' { $o -match 'winget 을 시작했습니다\. 관리자 승인 창이 뜨면 승인해 주십시오\. 기록: ' }
Check '띄운 업데이트가 winget 을 최신 LTS 설치 인자로 실행한다' {
    (Wait-File (Join-Path $wgBin 'args.txt') 'install') -and
    ((Get-Content -LiteralPath (Join-Path $wgBin 'args.txt') -Raw) -match '^install --id OpenJS\.NodeJS\.LTS --exact --source winget --silent')
}
Check '띄운 업데이트가 winget 의 출력과 종료 코드를 기록에 남긴다' {
    (Wait-File $nodeLog '끝') -and ((Get-Content -LiteralPath $nodeLog -Raw) -match '(?s)fake winget output.*winget 종료 코드: 0')
}
Check '동기화가 오늘 날짜를 상태 파일에 적는다' { (Get-Content -LiteralPath (Join-Path $nh '.claude\kw-control-tower.state') -Raw) -match "(?m)^nodeUpdate=$today" }
# 세션 점검 훅은 동기화의 출력을 읽으므로, 띄운 프로그램이 그 출력 파이프를 물려받으면 winget 이 끝날 때까지 기다린다.
# 2026-10-29 에 그렇게 동기화가 24.8초를 기다렸다. 15초 걸리는 가짜 winget 이 끝나기 전에 동기화가 끝나야 한다.
Check '동기화가 띄운 winget 을 기다리지 않는다' {
    $nh3 = Join-Path $os 'node-home3'; New-Item -ItemType Directory -Force -Path (Join-Path $nh3 '.claude') | Out-Null
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    $o3 = & $ps7 -NoProfile -NonInteractive -ExecutionPolicy Bypass -Command "`$env:KW_FAKE_SLOW='1'; `$env:USERPROFILE='$nh3'; `$env:CLAUDE_PLUGIN_ROOT='$plugin'; `$env:PATH='$wgBin;' + `$env:PATH; & '$osCut' -Brief -Steps '10'" 2>&1
    $sw.Stop()
    $log3 = Join-Path $nh3 '.claude\kw-control-tower.node-update.log'
    $notYet = -not ((Test-Path -LiteralPath $log3) -and ((Get-Content -LiteralPath $log3 -Raw) -match '끝'))
    Write-Host "       동기화가 끝난 시간: $([Math]::Round($sw.Elapsed.TotalSeconds, 1))초"
    ($sw.Elapsed.TotalSeconds -lt 12) -and $notYet -and (Wait-File $log3 '끝')
}
Check '같은 날 다시 호출되면 띄우지 않는다' { (Invoke-NodeStep $nh "-Steps '10'") -match '오늘 이미 업데이트를 시작했습니다' }
Check '설치기처럼 단계를 지정하지 않으면 띄우지 않는다' {
    $nh2 = Join-Path $os 'node-home2'; New-Item -ItemType Directory -Force -Path (Join-Path $nh2 '.claude') | Out-Null
    $o2 = Invoke-NodeStep $nh2 '-WhatIfOnly'
    ($o2 -match '세션 점검 훅이 지정할 때만 실행합니다') -and ($o2 -notmatch 'winget 을 시작했습니다')
}
Check '업데이트 스크립트가 winget 실패의 종료 코드를 기록에 남긴다' {
    $failLog = Join-Path $os 'fail.log'
    & $ps7 -NoProfile -NonInteractive -ExecutionPolicy Bypass -Command "`$env:KW_FAKE_RC='5'; `$env:PATH='$wgBin;' + `$env:PATH; & '$(Join-Path $plugin 'scripts\update-node.ps1')' -Log '$failLog'" | Out-Null
    (Get-Content -LiteralPath $failLog -Raw) -match 'winget 종료 코드: 5'
}
Remove-Item -LiteralPath $os -Recurse -Force -ErrorAction SilentlyContinue

# --- 동기화가 끝까지 간다 ---------------------------------------------------
Write-Host ''
Write-Host '동기화가 끝까지 간다'
# 동기화는 네트워크와 pip 을 거치므로 오래 걸린다. 훅이 동기화가 끝날 때까지 기다리므로 훅의 제한
# 시간이 짧으면 중간에 중단된다. 보통의 PC 가 한 번에 끝낼 만큼 제한 시간을 둔다.
Check '세션 점검 훅의 제한 시간이 동기화를 끝낼 만큼이다' {
    $j = Get-Content (Join-Path $plugin 'hooks\hooks.json') -Raw | ConvertFrom-Json
    $j.hooks.SessionStart[0].hooks[0].timeout -ge 90
}
Check '훅이 동기화에 훅의 제한 시간보다 짧은 제한 시간을 전달한다' {
    $j = Get-Content (Join-Path $plugin 'hooks\hooks.json') -Raw | ConvertFrom-Json
    $m = [regex]::Match($hookCode, '-BudgetSeconds (\d+)')
    $m.Success -and (@($j.hooks.SessionStart | Where-Object { [int]$m.Groups[1].Value -ge $_.hooks[0].timeout }).Count -eq 0)
}
# 중단된 claude 가 표준입력을 기다리지 않게 바로 닫는다.
Check '동기화가 claude 의 표준입력을 바로 닫는다' { $syncSrc -match '\$p\.StandardInput\.Close\(\)' }
# 새 세션에서만 기다린다. 리쥼, 클리어, 컴팩트는 백그라운드로 업데이트만 확인한다(2026-12-14 사용자 결정).
Check '사용자를 기다리게 하는 세션 점검 훅은 새 세션에서만 실행된다' {
    $j = Get-Content (Join-Path $plugin 'hooks\hooks.json') -Raw | ConvertFrom-Json
    $wait = @($j.hooks.SessionStart | Where-Object { $_.hooks[0].async -ne $true })
    ($wait.Count -eq 1) -and ($wait[0].matcher -eq 'startup')
}
# 훅 출력은 훅이 끝난 뒤에 한 번에 보인다. 동기화 전에 "기다려 달라" 고 적어도 동기화가 끝난
# 뒤에야 읽히므로, 대신 동기화의 결과가 출력에 포함되는지를 본다.
Check '동기화의 출력을 훅 출력에 포함한다' {
    $hookCode -match 'foreach \(\$line in \$out\) \{.*\[void\]\$say\.Add\("\$line"\)'
}
# 상태를 마지막에 한 번만 적으면 제한 시간에 막혀 중단된 실행이 아무것도 하지 않은 것으로 남아,
# 다음 세션이 처음부터 다시 실행하고 그것이 끝없이 되풀이된다. 단계는 저마다 독립이고 여러 번
# 실행해도 결과가 같으므로 단계가 끝날 때마다 적어 거기까지의 진행을 남긴다.
$stepBodies = @([regex]::Split($syncCode, "(?m)^Show '\d+\. ") | Select-Object -Skip 1)
Check '단계 조각이 단계 수와 같다' { $stepBodies.Count -eq $codeSteps.Count }
Check '단계마다 끝에서 상태를 적는다' {
    @($stepBodies | Where-Object { $_ -notmatch '(?m)^Save-State\b' }).Count -eq 0
}
# 적는 곳이 단계 안에 있기만 해서는 모자란다. 상태를 고치고 나서 적어야 한다.
# 적고 나서 고치면 그 값은 다음 단계가 끝날 때까지 디스크에 남지 않아, 그 사이에
# 실행이 끊기면 유실된다.
Check '단계마다 상태를 고친 뒤에 적는다' {
    $bad = 0
    foreach ($b in $stepBodies) {
        $lastWrite = @([regex]::Matches($b, 'state\[''[^'']+''\] =')) | Select-Object -Last 1
        $lastSave  = @([regex]::Matches($b, '(?m)^Save-State\b')) | Select-Object -Last 1
        if ($null -eq $lastSave) { $bad++; continue }
        if ($null -ne $lastWrite -and $lastWrite.Index -gt $lastSave.Index) { $bad++ }
    }
    $bad -eq 0
}
# 적는 곳이 여럿이면 한 곳만 고쳐지고 나머지가 이전 방식으로 남는다.
Check '상태 파일을 적는 곳이 한 곳이다' {
    @([regex]::Matches($syncCode, 'Out-File -LiteralPath \$statePath')).Count -eq 1
}

# --- CLAUDE.md 판정 ---------------------------------------------------------
# 판정 함수는 파일을 쓰지 않는다. 처리할 파일 고르기만 임시 폴더를 만들어 읽는다.
Write-Host ''
Write-Host 'CLAUDE.md 판정'
. (Join-Path $plugin 'scripts\claude-md-rules.ps1')

Check '블록 밖 원문을 지울 줄로 고른다' {
    $v = Get-ClaudeMdVerdict "# BEGIN AX 설치 (x)`n@kw-ax/claude-md-ko.md`n# END AX 설치`n`n# 메모`n내용`n"
    (($v.Removed -join '|') -eq '# 메모|내용') -and $v.Kept.Contains('@kw-ax/claude-md-ko.md') -and -not $v.Kept.Contains('내용')
}
Check '블록 밖 @import 줄도 지울 줄로 고른다' {
    $v = Get-ClaudeMdVerdict "@notes/a.md`n본문`n"
    (($v.Removed -join '|') -eq '@notes/a.md|본문') -and ($v.Kept -eq '')
}
Check '다른 플러그인 블록 안에서도 @import 줄만 남긴다' {
    $v = Get-ClaudeMdVerdict "# BEGIN foo (x)`n@a.md`n원문`n# END foo`n"
    (($v.Removed -join '|') -eq '원문') -and ($v.Kept -ceq "# BEGIN foo (x)`n@a.md`n# END foo`n")
}
Check '짝 없는 시작 표시 줄과 그 뒤 @import 줄을 지운다' {
    $v = Get-ClaudeMdVerdict "# BEGIN AX 설치`n@kw-ax/claude-md-ko.md`n"
    (($v.Removed -join '|') -eq '# BEGIN AX 설치|@kw-ax/claude-md-ko.md') -and ($v.Kept -eq '')
}
Check '짝 없는 끝 표시 줄은 지운다' {
    $v = Get-ClaudeMdVerdict "# END foo`n"
    (($v.Removed -join '|') -eq '# END foo') -and $v.Kept -eq ''
}
Check '공백 변형 표시 줄도 블록으로 본다' {
    $v = Get-ClaudeMdVerdict "#   BEGIN disciplined-coder (managed — do not edit)  `n@x.md`n#END disciplined-coder (managed — do not edit)`n"
    ($v.Removed.Count -eq 0) -and $v.Kept.Contains('@x.md')
}
Check '블록 안에 다른 블록이 통째로 있으면 안쪽 블록을 남긴다' {
    $v = Get-ClaudeMdVerdict "# BEGIN a`n# BEGIN b`n@x.md`n# END b`n# END a`n"
    (($v.Removed -join '|') -eq '# BEGIN a|# END a') -and ($v.Kept -ceq "# BEGIN b`n@x.md`n# END b`n")
}
Check '블록 안에 짝 없는 시작 표시 줄만 끼어 있으면 그 줄만 지운다' {
    $v = Get-ClaudeMdVerdict "# BEGIN a`n@x.md`n# BEGIN b`n# END a`n"
    (($v.Removed -join '|') -eq '# BEGIN b') -and ($v.Kept -ceq "# BEGIN a`n@x.md`n# END a`n")
}
Check '끝 표시 줄이 빠진 블록이 다른 블록을 삼키지 않는다' {
    $v = Get-ClaudeMdVerdict "# BEGIN AX 설치`n@old.md`n# BEGIN dc`n@dc.md`n# END dc`n# BEGIN AX 설치`n@kw-ax/claude-md-ko.md`n# END AX 설치`n"
    (($v.Removed -join '|') -eq '# BEGIN AX 설치|@old.md') -and
        ($v.Kept -ceq "# BEGIN dc`n@dc.md`n# END dc`n`n# BEGIN AX 설치`n@kw-ax/claude-md-ko.md`n# END AX 설치`n")
}
Check 'CRLF 와 BOM 이 있어도 판정이 같고 CRLF 를 유지한다' {
    $lf   = "# BEGIN a`n@x.md`n# END a`n`n메모`n"
    $crlf = [string][char]0xFEFF + $lf.Replace("`n", "`r`n")
    $a = Get-ClaudeMdVerdict $lf
    $b = Get-ClaudeMdVerdict $crlf
    (($a.Removed -join '|') -eq ($b.Removed -join '|')) -and $b.NewLine -eq "`r`n" -and
        $b.Kept.Contains("`r`n") -and ($b.Kept.Replace("`r`n", '').Contains("`n") -eq $false) -and
        -not $b.Kept.Contains([string][char]0xFEFF)
}
Check '다시 판정해도 Kept 가 같다' {
    $v1 = Get-ClaudeMdVerdict "잡글`n# BEGIN a`n@x.md`n# END a`n`n`n@y.md`n# BEGIN b`n@z.md`n# END b`n# END c`n끝"
    $v2 = Get-ClaudeMdVerdict $v1.Kept
    ($v1.Kept -ne '') -and ($v2.Kept -ceq $v1.Kept) -and ($v2.Removed.Count -eq 0)
}
Check '블록 사이 빈 줄은 하나로 맞춘다' {
    $v = Get-ClaudeMdVerdict "# BEGIN a`n@x.md`n# END a`n`n`n`n# BEGIN b`n@y.md`n# END b`n"
    $v.Kept -ceq "# BEGIN a`n@x.md`n# END a`n`n# BEGIN b`n@y.md`n# END b`n"
}
Check 'AX·전역 메모리 블록 안 원문은 지울 줄로 고르고 블록은 남긴다' {
    $v = Get-ClaudeMdVerdict "# BEGIN AX 설치 (x)`n@kw-ax/claude-md-ko.md`n사용자가 블록 안에 쓴 지시`n# END AX 설치`n`n# BEGIN global-memory (x)`n@global-memory/MEMORY.md`n메모 한 줄`n# END global-memory`n"
    (($v.Removed -join '|') -eq '사용자가 블록 안에 쓴 지시|메모 한 줄') -and
        ($v.Kept -ceq "# BEGIN AX 설치 (x)`n@kw-ax/claude-md-ko.md`n# END AX 설치`n`n# BEGIN global-memory (x)`n@global-memory/MEMORY.md`n# END global-memory`n")
}
Check '지운 @import 줄을 옮기는 방법을 클로드에게 지시한다' {
    $hookCode.Contains('연결된 파일은 그대로 있다') -and $hookCode.Contains('그 파일은 고치거나 지우지 마라')
}
Check '빈 입력은 빈 판정이다' {
    $v = Get-ClaudeMdVerdict ''
    ($v.Kept -eq '') -and $v.Removed.Count -eq 0
}
Check '전역 메모리 블록 문구' {
    (Get-GlobalMemoryBlock) -ceq ("# BEGIN global-memory (자동 생성 블록이므로 직접 고치지 마십시오)`n@global-memory/MEMORY.md`n# END global-memory")
}
Check '처리할 파일: 시각 이름 파일과 하루 지난 .처리중 만 고른다' {
    $dir = Join-Path ([System.IO.Path]::GetTempPath()) ("kwct-mv-" + [guid]::NewGuid().ToString('n').Substring(0, 8))
    New-Item -ItemType Directory -Force -Path $dir | Out-Null
    try {
        $now = [datetime]'2026-12-11 12:00:00'
        foreach ($n in '20261211-090000.md', '20261210-090000.md.처리중', '20261211-100000.md.처리중', '20261209-090000.md.done', '메모.md') {
            Set-Content -LiteralPath (Join-Path $dir $n) -Value 'x'
        }
        (Get-Item -LiteralPath (Join-Path $dir '20261210-090000.md.처리중')).LastWriteTime = $now.AddDays(-2)
        (Get-Item -LiteralPath (Join-Path $dir '20261211-100000.md.처리중')).LastWriteTime = $now
        $got = @(Get-PendingMoves $dir $now | ForEach-Object { Split-Path -Leaf $_ })
        ($got -join '|') -eq '20261210-090000.md.처리중|20261211-090000.md'
    } finally { Remove-Item -LiteralPath $dir -Recurse -Force }
}
Check '처리할 파일: 하나만 맞아도 배열로 돌려준다' {
    $dir = Join-Path ([System.IO.Path]::GetTempPath()) ("kwct-mv-" + [guid]::NewGuid().ToString('n').Substring(0, 8))
    New-Item -ItemType Directory -Force -Path $dir | Out-Null
    try {
        Set-Content -LiteralPath (Join-Path $dir '20261211-090000.md') -Value 'x'
        $one = Get-PendingMoves $dir (Get-Date)
        $none = Get-PendingMoves (Join-Path $dir '없음') (Get-Date)
        ($one -is [string[]]) -and $one.Count -eq 1 -and ($none -is [string[]]) -and $none.Count -eq 0
    } finally { Remove-Item -LiteralPath $dir -Recurse -Force }
}
Check '처리할 파일: 같은 시각에 번호가 붙은 파일도 고른다' {
    $dir = Join-Path ([System.IO.Path]::GetTempPath()) ("kwct-mv-" + [guid]::NewGuid().ToString('n').Substring(0, 8))
    New-Item -ItemType Directory -Force -Path $dir | Out-Null
    try {
        foreach ($n in '20261211-090000.md', '20261211-090000-2.md', '20261211-090000-x.md') { Set-Content -LiteralPath (Join-Path $dir $n) -Value 'x' }
        $got = @(Get-PendingMoves $dir (Get-Date) | ForEach-Object { Split-Path -Leaf $_ })
        ($got -join '|') -eq '20261211-090000-2.md|20261211-090000.md'
    } finally { Remove-Item -LiteralPath $dir -Recurse -Force }
}
Check '처리할 파일: 폴더가 없으면 빈 배열' {
    (Get-PendingMoves (Join-Path ([System.IO.Path]::GetTempPath()) 'kwct-없는폴더-x') (Get-Date)).Count -eq 0
}

# --- CLAUDE.md 삭제 스크립트 ------------------------------------------------
# 가짜 홈 폴더(임시 폴더)에 CLAUDE.md 를 만들어 삭제 함수를 직접 호출한다. 진짜 홈은 건드리지 않는다.
Write-Host ''
Write-Host 'CLAUDE.md 삭제 스크립트'
$cleanScript = Join-Path $plugin 'scripts\claude-md-clean.ps1'
. $cleanScript

function New-CleanFixture {
    param([string]$Text)
    $root = Join-Path ([System.IO.Path]::GetTempPath()) ("kwct-clean-" + [guid]::NewGuid().ToString('n').Substring(0, 8))
    New-Item -ItemType Directory -Force -Path $root | Out-Null
    $target = Join-Path $root 'CLAUDE.md'
    [System.IO.File]::WriteAllText($target, $Text, (New-Object System.Text.UTF8Encoding($false)))
    [pscustomobject]@{ Root = $root; Target = $target; Backup = (Join-Path $root 'backups'); Move = (Join-Path $root 'moves') }
}
function Get-DirCount { param([string]$Dir) if (Test-Path -LiteralPath $Dir) { @(Get-ChildItem -LiteralPath $Dir -File).Count } else { 0 } }

$cleanBlocks = "# BEGIN disciplined-coder (managed)`n@disciplined-coder/a.md`n@disciplined-coder/b.md`n# END disciplined-coder`n`n# BEGIN credit-report (x)`n@credit-report/m.md`n# END credit-report`n"

Check '삭제: 원문을 지우고 옮길내용과 시각 백업에 남긴다' {
    $orig = "직접 쓴 첫 줄`n$cleanBlocks`n직접 쓴 둘째 줄`n"
    $fx = New-CleanFixture $orig
    try {
        $out = @(Invoke-ClaudeMdClean -Target $fx.Target -BackupDir $fx.Backup -MoveDir $fx.Move)
        $now = [System.IO.File]::ReadAllText($fx.Target)
        $mv = @(Get-ChildItem -LiteralPath $fx.Move -Filter '*.md' -File)
        $bak = @(Get-ChildItem -LiteralPath $fx.Backup -Filter 'CLAUDE.md.*.bak' -File)
        $mvText = if ($mv.Count -eq 1) { [System.IO.File]::ReadAllText($mv[0].FullName) } else { '' }
        $bakText = if ($bak.Count -eq 1) { [System.IO.File]::ReadAllText($bak[0].FullName) } else { '' }
        (-not $now.Contains('직접 쓴')) -and $mv.Count -eq 1 -and $mvText.Contains('직접 쓴 첫 줄') -and $mvText.Contains('직접 쓴 둘째 줄') -and
            $mv[0].Name -match '^\d{8}-\d{6}\.md$' -and $mvText.StartsWith('<!-- ') -and
            $bak.Count -eq 1 -and ($bakText -ceq $orig) -and
            (($out -join "`n").Contains('직접 쓴 내용 2줄을 지웠습니다')) -and (($out -join "`n").Contains($mv[0].FullName))
    } finally { Remove-Item -LiteralPath $fx.Root -Recurse -Force }
}
Check '삭제: 다른 플러그인 블록은 그대로다' {
    $fx = New-CleanFixture "잡글`n$cleanBlocks"
    try {
        Invoke-ClaudeMdClean -Target $fx.Target -BackupDir $fx.Backup -MoveDir $fx.Move | Out-Null
        [System.IO.File]::ReadAllText($fx.Target) -ceq $cleanBlocks
    } finally { Remove-Item -LiteralPath $fx.Root -Recurse -Force }
}
Check '삭제: 지울 것이 없으면 파일·백업·옮길내용을 만들지 않는다' {
    $fx = New-CleanFixture $cleanBlocks
    try {
        (Get-Item -LiteralPath $fx.Target).LastWriteTime = [datetime]'2026-01-01 00:00:00'
        $before = (Get-Item -LiteralPath $fx.Target).LastWriteTimeUtc
        $out = @(Invoke-ClaudeMdClean -Target $fx.Target -BackupDir $fx.Backup -MoveDir $fx.Move)
        ((Get-Item -LiteralPath $fx.Target).LastWriteTimeUtc -eq $before) -and (Get-DirCount $fx.Backup) -eq 0 -and (Get-DirCount $fx.Move) -eq 0 -and $out.Count -eq 0
    } finally { Remove-Item -LiteralPath $fx.Root -Recurse -Force }
}
Check '삭제: 미리보기는 아무것도 바꾸지 않는다' {
    $fx = New-CleanFixture "잡글`n$cleanBlocks"
    try {
        $h1 = (Get-FileHash -LiteralPath $fx.Target).Hash
        $out = @(Invoke-ClaudeMdClean -Target $fx.Target -BackupDir $fx.Backup -MoveDir $fx.Move -WhatIfOnly)
        $h1 -eq (Get-FileHash -LiteralPath $fx.Target).Hash -and (Get-DirCount $fx.Backup) -eq 0 -and (Get-DirCount $fx.Move) -eq 0 -and $out.Count -ge 1
    } finally { Remove-Item -LiteralPath $fx.Root -Recurse -Force }
}
Check '삭제: 표시 줄 없는 @import 줄은 지우고 옮길내용에 남기며 연결된 파일은 그대로 둔다' {
    $fx = New-CleanFixture "@notes/a.md`n직접 쓴 줄`n$cleanBlocks"
    try {
        $note = Join-Path (Split-Path -Parent $fx.Target) 'notes\a.md'
        New-Item -ItemType Directory -Force -Path (Split-Path -Parent $note) | Out-Null
        [System.IO.File]::WriteAllText($note, '연결된 내용')
        $out = @(Invoke-ClaudeMdClean -Target $fx.Target -BackupDir $fx.Backup -MoveDir $fx.Move)
        $now = [System.IO.File]::ReadAllText($fx.Target)
        $moved = [System.IO.File]::ReadAllText(@(Get-ChildItem -LiteralPath $fx.Move -File)[0].FullName)
        -not $now.Contains('@notes/a.md') -and -not $now.Contains('직접 쓴 줄') -and $moved.Contains('@notes/a.md') -and
            ([System.IO.File]::ReadAllText($note) -ceq '연결된 내용') -and ($out[0] -match '직접 쓴 내용 2줄을 지웠습니다')
    } finally { Remove-Item -LiteralPath $fx.Root -Recurse -Force }
}
Check '삭제: 이미 옮긴 내용이 블록에 다시 생기면 지우기만 하고 파일을 더 만들지 않는다' {
    $again = "# BEGIN foo (x)`n@a.md`n플러그인이 다시 쓰는 줄`n# END foo`n"
    $fx = New-CleanFixture $again
    try {
        [void]@(Invoke-ClaudeMdClean -Target $fx.Target -BackupDir $fx.Backup -MoveDir $fx.Move)
        Get-ChildItem -LiteralPath $fx.Move -File | Rename-Item -NewName { $_.Name + '.done' }
        [System.IO.File]::WriteAllText($fx.Target, $again)
        $out = @(Invoke-ClaudeMdClean -Target $fx.Target -BackupDir $fx.Backup -MoveDir $fx.Move)
        $same = (Get-DirCount $fx.Move) -eq 1 -and (Get-DirCount $fx.Backup) -eq 1 -and
            -not [System.IO.File]::ReadAllText($fx.Target).Contains('다시 쓰는 줄') -and ($out[0] -match '이미 옮긴 내용과 같은 1줄')
        # 한 줄이라도 새로 생기면 전처럼 남긴다.
        [System.IO.File]::WriteAllText($fx.Target, "새로 쓴 줄`n$again")
        [void]@(Invoke-ClaudeMdClean -Target $fx.Target -BackupDir $fx.Backup -MoveDir $fx.Move)
        $same -and (Get-DirCount $fx.Move) -eq 2 -and (Get-DirCount $fx.Backup) -eq 2
    } finally { Remove-Item -LiteralPath $fx.Root -Recurse -Force }
}
Check '삭제: 같은 시각에 다시 실행해도 앞서 남긴 파일을 덮어쓰지 않는다' {
    $fx = New-CleanFixture "잡글`
$cleanBlocks"
    try {
        $t = [datetime]'2026-12-11 09:00:00'
        New-Item -ItemType Directory -Force -Path $fx.Move, $fx.Backup | Out-Null
        $mv1 = Join-Path $fx.Move '20261211-090000.md'
        $bk1 = Join-Path $fx.Backup 'CLAUDE.md.20261211-090000.bak'
        Set-Content -LiteralPath $mv1 -Value '먼저 남긴 원문'
        Set-Content -LiteralPath $bk1 -Value '먼저 남긴 백업'
        Invoke-ClaudeMdClean -Target $fx.Target -BackupDir $fx.Backup -MoveDir $fx.Move -Now $t | Out-Null
        [System.IO.File]::WriteAllText($fx.Target, "또 잡글`
$cleanBlocks")
        Invoke-ClaudeMdClean -Target $fx.Target -BackupDir $fx.Backup -MoveDir $fx.Move -Now $t | Out-Null
        ((Get-Content -LiteralPath $mv1 -Raw).Trim() -eq '먼저 남긴 원문') -and ((Get-Content -LiteralPath $bk1 -Raw).Trim() -eq '먼저 남긴 백업') -and
            (Test-Path -LiteralPath (Join-Path $fx.Move '20261211-090000-2.md')) -and (Test-Path -LiteralPath (Join-Path $fx.Backup 'CLAUDE.md.20261211-090000-2.bak')) -and
            (Test-Path -LiteralPath (Join-Path $fx.Move '20261211-090000-3.md')) -and (Test-Path -LiteralPath (Join-Path $fx.Backup 'CLAUDE.md.20261211-090000-3.bak'))
    } finally { Remove-Item -LiteralPath $fx.Root -Recurse -Force }
}
Check '삭제: 단독 실행은 -Apply 없이 쓰지 않는다' {
    $fx = New-CleanFixture "잡글`n$cleanBlocks"
    $oldHome = $env:USERPROFILE
    try {
        New-Item -ItemType Directory -Force -Path (Join-Path $fx.Root '.claude') | Out-Null
        $claude = Join-Path $fx.Root '.claude\CLAUDE.md'
        Move-Item -LiteralPath $fx.Target -Destination $claude
        $h1 = (Get-FileHash -LiteralPath $claude).Hash
        $env:USERPROFILE = $fx.Root
        & $ps7 -NoProfile -File $cleanScript | Out-Null
        $h1 -eq (Get-FileHash -LiteralPath $claude).Hash
    } finally { $env:USERPROFILE = $oldHome; Remove-Item -LiteralPath $fx.Root -Recurse -Force }
}
Check '삭제: AX 블록 안에 쓴 원문도 옮길내용과 백업에 남기고 그대로 두었다고 하지 않는다' {
    $orig = "# BEGIN AX 설치 (x)`n@kw-ax/claude-md-ko.md`n사용자가 블록 안에 쓴 지시`n# END AX 설치`n`n$cleanBlocks"
    $fx = New-CleanFixture $orig
    try {
        $out = @(Invoke-ClaudeMdClean -Target $fx.Target -BackupDir $fx.Backup -MoveDir $fx.Move)
        $now = [System.IO.File]::ReadAllText($fx.Target)
        $mv = @(Get-ChildItem -LiteralPath $fx.Move -Filter '*.md' -File)
        $bak = @(Get-ChildItem -LiteralPath $fx.Backup -Filter 'CLAUDE.md.*.bak' -File)
        (-not $now.Contains('사용자가 블록 안에 쓴 지시')) -and $now.Contains("# BEGIN AX 설치 (x)`n@kw-ax/claude-md-ko.md`n# END AX 설치") -and
            $mv.Count -eq 1 -and [System.IO.File]::ReadAllText($mv[0].FullName).Contains('사용자가 블록 안에 쓴 지시') -and
            $bak.Count -eq 1 -and ([System.IO.File]::ReadAllText($bak[0].FullName) -ceq $orig) -and
            -not (($out -join "`n") -match 'AX 블록 안에 원문이 있어 그대로 두었습니다') -and
            (($out -join "`n").Contains('직접 쓴 내용 1줄을 지웠습니다'))
    } finally { Remove-Item -LiteralPath $fx.Root -Recurse -Force }
}
# cmd 의 echo >> 나 Windows PowerShell 5.1 의 Add-Content 는 CP949 로 덧붙인다. 옮길내용 파일에 한글이 깨지지 않고 남아야 한다.
try { [System.Text.Encoding]::RegisterProvider([System.Text.CodePagesEncodingProvider]::Instance) } catch { }
$cp949 = [System.Text.Encoding]::GetEncoding(949)
$u8strict = New-Object System.Text.UTF8Encoding($false, $true)
Check '읽기: UTF-8 파일에 덧붙인 CP949 줄을 줄마다 알맞게 읽는다' {
    $root = Join-Path ([System.IO.Path]::GetTempPath()) ("kwct-enc-" + [guid]::NewGuid().ToString('n').Substring(0, 8))
    New-Item -ItemType Directory -Force -Path $root | Out-Null
    try {
        $f = Join-Path $root 'CLAUDE.md'
        $bytes = [byte[]](@(0xEF, 0xBB, 0xBF) + $u8strict.GetBytes("# BEGIN a`r`n@x.md`r`n# END a`r`n") + $cp949.GetBytes("# 메일 검색`r`n본문 한 줄`r`n"))
        [System.IO.File]::WriteAllBytes($f, $bytes)
        $t = Read-ClaudeMdText $f
        ($t -ceq "# BEGIN a`r`n@x.md`r`n# END a`r`n# 메일 검색`r`n본문 한 줄`r`n") -and
            ((Read-ClaudeMdText (Join-Path $root '없음')) -ceq '')
    } finally { Remove-Item -LiteralPath $root -Recurse -Force }
}
# Windows PowerShell 5.1 의 > 는 UTF-16LE(BOM 있음) 파일을 만든다. 바이트를 LF 로 나누면 블록을 알아보지 못해 지운다.
Check '삭제: UTF-16LE 파일도 블록은 남기고 원문은 한글 그대로 옮긴다' {
    $fx = New-CleanFixture ''
    try {
        $u16 = [System.Text.Encoding]::Unicode
        $text = "# BEGIN disciplined-coder (managed)`r`n@disciplined-coder/a.md`r`n# END disciplined-coder`r`n`r`n직접 쓴 한글 지시`r`n"
        [System.IO.File]::WriteAllBytes($fx.Target, [byte[]]($u16.GetPreamble() + $u16.GetBytes($text)))
        $out = @(Invoke-ClaudeMdClean -Target $fx.Target -BackupDir $fx.Backup -MoveDir $fx.Move)
        $mv = @(Get-ChildItem -LiteralPath $fx.Move -Filter '*.md' -File)
        $now = $u8strict.GetString([System.IO.File]::ReadAllBytes($fx.Target))
        ($now -ceq "# BEGIN disciplined-coder (managed)`r`n@disciplined-coder/a.md`r`n# END disciplined-coder`r`n") -and
            $mv.Count -eq 1 -and $u8strict.GetString([System.IO.File]::ReadAllBytes($mv[0].FullName)).Contains('직접 쓴 한글 지시') -and
            (($out -join "`n").Contains('직접 쓴 내용 1줄을 지웠습니다'))
    } finally { Remove-Item -LiteralPath $fx.Root -Recurse -Force }
}
Check '삭제: 덧붙인 CP949 줄도 옮길내용 파일에 한글 그대로 남고 정리한 파일은 UTF-8 이다' {
    $fx = New-CleanFixture "$cleanBlocks"
    try {
        $bytes = [byte[]]([System.IO.File]::ReadAllBytes($fx.Target) + $cp949.GetBytes("# 메일 검색`n메일은 보관함 DB 에서 찾는다`n"))
        [System.IO.File]::WriteAllBytes($fx.Target, $bytes)
        Invoke-ClaudeMdClean -Target $fx.Target -BackupDir $fx.Backup -MoveDir $fx.Move | Out-Null
        $mv = @(Get-ChildItem -LiteralPath $fx.Move -Filter '*.md' -File)
        $mvText = $u8strict.GetString([System.IO.File]::ReadAllBytes($mv[0].FullName))
        $now = $u8strict.GetString([System.IO.File]::ReadAllBytes($fx.Target))
        $mv.Count -eq 1 -and $mvText.Contains('# 메일 검색') -and $mvText.Contains('메일은 보관함 DB 에서 찾는다') -and
            -not $mvText.Contains([string][char]0xFFFD) -and ($now -ceq $cleanBlocks) -and
            ((Get-FileHash -LiteralPath @(Get-ChildItem -LiteralPath $fx.Backup -File)[0].FullName).Hash -eq
             (Get-FileHash -InputStream ([System.IO.MemoryStream]::new($bytes))).Hash)
    } finally { Remove-Item -LiteralPath $fx.Root -Recurse -Force }
}

# --- 검사가 이 PC 를 바꾸지 않는다 ------------------------------------------
Write-Host ''
Write-Host '검사가 이 PC 를 바꾸지 않는다'
# 훅을 호출하는 검사는 홈을 반드시 가짜로 준다. 진짜 USERPROFILE 을 전달하면 훅이 남기는
# 기록이 사용자의 프로필에 쌓이고, 그것을 보는 검사가 없어 아무도 모른다.
Check '훅을 호출하는 검사가 진짜 홈을 전달하지 않는다' {
    $self = Get-Content $PSCommandPath -Raw -Encoding UTF8
    $self -notmatch "USERPROFILE='\`$env:USERPROFILE'"
}

# 진짜 플러그인 폴더의 훅을 실행하면 훅이 옆의 진짜 동기화 스크립트를 찾아 호출한다. 가짜 홈에는
# 필수 플러그인이 없어 목록과 다른 곳이 늘 생기므로 동기화가 실행되고, 이 PC 의 파이썬과 레지스트리가 바뀐다.
Check '훅을 호출하는 검사가 진짜 플러그인 폴더의 훅을 실행하지 않는다' {
    $self = Get-Content $PSCommandPath -Raw -Encoding UTF8
    $self -notmatch '''\$plugin\\hooks\\session-check\.ps1'''
}

# --- 마켓플레이스 검증 ------------------------------------------------------
# 코드 저장소 전체를 여기서 한 번만 검증한다. 플러그인별 검사는 같은 검증을 따로 실행하지 않는다.
Write-Host ''
Write-Host '마켓플레이스 검증'
Push-Location $repo
try { $null = & claude plugin validate ./ 2>&1 | Out-String; $validateCode = $LASTEXITCODE } finally { Pop-Location }
Check 'claude plugin validate 가 0 으로 끝난다(경고는 허용)' { $validateCode -eq 0 }

# --- 결과 -----------------------------------------------------------------
[Console]::OutputEncoding = $consoleEncoding
Write-Host ''
if ($script:AskList.Count -gt 0) {
    Write-Host "사용자에게 물을 것 $($script:AskList.Count) 건 (실패가 아니다)" -ForegroundColor Yellow
    foreach ($a in $script:AskList) { Write-Host "  - $a" }
}
if ($script:FailList.Count -eq 0) {
    Write-Host "통과 $($script:Pass) 건, 실패 없음" -ForegroundColor Green
    exit 0
}
Write-Host "통과 $($script:Pass) 건, 실패 $($script:FailList.Count) 건" -ForegroundColor Red
foreach ($f in $script:FailList) { Write-Host "  - $f" }
exit 1
