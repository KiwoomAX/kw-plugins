#Requires -Version 7.0
# kw-office 플러그인 검사(재건축 단위 4의 완료 기준).
#   pwsh -NoProfile -ExecutionPolicy Bypass -File .\tests\test_office.ps1 [-RealClaude]
#
# kw-office 는 kw-doc-formats 의 스킬 6개와 kw-dashboard 의 엑셀 스킬 2개를 복사해 모은 플러그인이다.
# 검사는 스킬 스크립트를 임시 폴더의 엑셀로 실제 실행해 결과를 본다. 문구 검사는 설계 9절의 예외
# (사내 지침 대표 문구, 플러그인 이름 붙은 스킬 참조, 작업 내부 이름)만 둔다.
# 검사용 엑셀은 tests/office/excel_fixture.py 가 실행할 때마다 임시 폴더에 만든다(.xlsx 는 저장소에 넣지 않는다).
# 사내 공용 폴더의 출처 대응표는 읽지 않는다. tests/office/run_offline.py 가 검사용 대응표(tests/office/rules.json)를 대신 읽게 한다.
#
# -PluginDir 로 다른 폴더를 검사할 수 있다(기본값 plugins/kw-office).
# -RealClaude 를 주면 실제 claude 로 플러그인을 불러와 확인한다(임시 CLAUDE_CONFIG_DIR). 주지 않으면 그 항목은 실행하지 않고
# 확인하지 못함으로 출력한다. 실제 claude 확인은 승인을 받은 뒤 tests/test_real_claude.ps1 -Run 으로 한다.

param([string]$PluginDir = '', [switch]$RealClaude)

$ErrorActionPreference = 'Stop'
$Repo = Split-Path -Parent $PSScriptRoot
if (-not $PluginDir) { $PluginDir = Join-Path $Repo 'plugins/kw-office' }
$PluginDir = [IO.Path]::GetFullPath($PluginDir)
$Helpers   = Join-Path $PSScriptRoot 'office'
$Base      = 'fb6cb1e'   # 이전 플러그인 폴더가 그대로여야 하는 commit

$script:Pass = 0
$script:Fail = 0
function Assert($label, $cond, $detail = '') {
    if ($cond) { $script:Pass++; Write-Host "PASS  $label" -ForegroundColor Green }
    else {
        $script:Fail++; Write-Host "FAIL  $label" -ForegroundColor Red
        if ($detail) { Write-Host "      $detail" -ForegroundColor DarkGray }
    }
}
function Read-TextOrEmpty($path) {
    if ($path -and (Test-Path -LiteralPath $path)) { return [IO.File]::ReadAllText($path) }
    return ''
}
function Read-JsonOrNull($path) {
    try { if (Test-Path -LiteralPath $path) { return (Get-Content -LiteralPath $path -Raw -Encoding utf8 | ConvertFrom-Json) } } catch {}
    return $null
}
# 파이썬을 실행하고 종료 코드와 출력(표준 오류 포함)을 돌려준다.
function Invoke-Py([string[]]$PyArgs) {
    $prev = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
    try {
        $out = & python @PyArgs 2>&1 | ForEach-Object { "$_" }
        return [pscustomobject]@{ Code = $LASTEXITCODE; Out = ($out -join "`n") }
    } finally { $ErrorActionPreference = $prev }
}
function Short($s) { if ($null -eq $s) { return '' } $t = "$s".Trim(); if ($t.Length -gt 300) { $t = $t.Substring(0, 300) + ' ...' } return $t }

[Console]::OutputEncoding = [Text.Encoding]::UTF8
$env:PYTHONIOENCODING = 'utf-8'
$env:PYTHONUTF8 = '1'
$env:PYTHONDONTWRITEBYTECODE = '1'   # 플러그인 폴더에 __pycache__ 를 남기지 않는다

$Skills = [ordered]@{
    'common'                   = 'plugins/kw-doc-formats/skills/common'
    'hwp'                      = 'plugins/kw-doc-formats/skills/hwp'
    'pdf'                      = 'plugins/kw-doc-formats/skills/pdf'
    'pptx'                     = 'plugins/kw-doc-formats/skills/pptx'
    'xlsx'                     = 'plugins/kw-doc-formats/skills/xlsx'
    'docx'                     = 'plugins/kw-doc-formats/skills/docx'
    'explaining-excel-cell'    = 'plugins/kw-dashboard/skills/explaining-excel-cell'
    'extracting-excel-queries' = 'plugins/kw-dashboard/skills/extracting-excel-queries'
    'converting-excel-queries' = 'plugins/kw-dashboard/skills/converting-excel-queries'
}
$OwnPlugins = 'kw-(doc-formats|dashboard|devops|design|github|control-tower|office|data|build)'

Write-Host '--- 이전 플러그인 폴더 ---'
# 이전 플러그인은 이번 릴리즈에 fb6cb1e 내용 그대로 남아야 첫 세션의 업데이트가 실패하지 않는다(설계 8.2).
Push-Location $Repo
try {
    $null = & git diff --quiet $Base -- plugins/kw-doc-formats plugins/kw-dashboard 2>&1
    Assert "plugins/kw-doc-formats, plugins/kw-dashboard 가 $Base 와 같다" ($LASTEXITCODE -eq 0)
    $untracked = @(& git status --porcelain --untracked-files=all -- plugins/kw-doc-formats plugins/kw-dashboard)
    Assert '이전 플러그인 폴더에 새 파일이 없다' ($untracked.Count -eq 0) ($untracked -join '; ')
} finally { Pop-Location }

Write-Host '--- plugin.json ---'
$pluginJsonPath = Join-Path $PluginDir '.claude-plugin/plugin.json'
$plugin = Read-JsonOrNull $pluginJsonPath
Assert 'plugin.json 이 있고 JSON 으로 읽힌다' ($null -ne $plugin) $pluginJsonPath
Assert 'plugin.json name 이 kw-office' ($null -ne $plugin -and $plugin.name -eq 'kw-office')
Assert 'plugin.json 에 version 항목이 없다' ($null -ne $plugin -and $null -eq $plugin.PSObject.Properties['version'])
Assert 'plugin.json 에 설명이 있다' ($null -ne $plugin -and $plugin.description -is [string] -and $plugin.description.Trim() -ne '')

Write-Host '--- 스킬 폴더와 머리 형식 ---'
$skillRoot = Join-Path $PluginDir 'skills'
$dirs = @(Get-ChildItem -LiteralPath $skillRoot -Directory -ErrorAction SilentlyContinue | ForEach-Object Name | Sort-Object)
$want = @($Skills.Keys | Sort-Object)
Assert 'skills 아래 폴더가 정확히 스킬 9개' (($dirs -join ',') -eq ($want -join ',')) ("있음: " + ($dirs -join ', '))
foreach ($n in $Skills.Keys) {
    $md   = Join-Path $skillRoot "$n/SKILL.md"
    $text = Read-TextOrEmpty $md
    $orig = Read-TextOrEmpty (Join-Path $Repo "$($Skills[$n])/SKILL.md")
    $head = [regex]::Match($text, '(?s)\A---\r?\n(.*?)\r?\n---\r?\n').Groups[1].Value
    $oh   = [regex]::Match($orig, '(?s)\A---\r?\n(.*?)\r?\n---\r?\n').Groups[1].Value
    Assert "$n SKILL.md 가 머리(---)로 시작한다" ($head -ne '')
    Assert "$n 머리의 name 이 폴더 이름과 같다" (([regex]::Match($head, '(?m)^name:\s*(\S+)\s*$')).Groups[1].Value -eq $n)
    $desc = ([regex]::Match($head, '(?m)^description:\s*(.+)$')).Groups[1].Value
    Assert "$n 머리에 description 이 한 줄로 있다" ($desc.Trim() -ne '')
    # YAML 일반 값은 ": " 나 " #" 에서 끊겨 설명 뒷부분이 사라진다.
    Assert "$n description 이 끊기지 않는 YAML 값이다" ($desc.Trim() -ne '' -and -not ($desc -match ': | #'))
    # 사람이 명령으로만 여는 스킬인지(disable-model-invocation)는 원본과 같아야 한다.
    $dmi  = ([regex]::Match($head, '(?m)^disable-model-invocation:\s*(\S+)\s*$')).Groups[1].Value
    $odmi = ([regex]::Match($oh,   '(?m)^disable-model-invocation:\s*(\S+)\s*$')).Groups[1].Value
    Assert "$n disable-model-invocation 이 원본과 같다('$odmi')" ($head -ne '' -and $dmi -eq $odmi) "지금 '$dmi'"
}

Write-Host '--- converting-excel-queries ---'
# 매크로는 엑셀 없이 실행할 수 없어, 접근 키·주소·값 쓰기의 안전 조건을 소스에서 확인한다.
$CxDir   = Join-Path $skillRoot 'converting-excel-queries'
$cxMacro = Read-TextOrEmpty (Join-Path $CxDir 'assets/DBGatewayCommon.bas')
Assert '전환 매크로는 접근 키를 환경 변수에서만 읽는다' (($cxMacro -match 'EnvValue\("KIWOOM_ACCESS_KEY"\)') -and -not ($cxMacro -match 'kwam_'))
Assert '전환 매크로는 환경 변수를 Environ 이 아니라 Windows 함수로 읽는다' (($cxMacro -match 'GetEnvironmentVariableW') -and -not ($cxMacro -match '(?m)^[^'']*\bEnviron\$?\('))
Assert '전환 매크로는 날짜 함수를 VBA. 을 붙여 실행한다' (($cxMacro -match 'VBA\.Year\(') -and -not ($cxMacro -match '(?m)^[^'']*(?<![\w.])(Year|Month|Day)\('))
Assert '전환 매크로의 기본 주소가 AX1 서버이고 그 주소의 인증서 확인을 끈다(임시)' (($cxMacro -match 'DEFAULT_URL As String = "https://115\.71\.30\.60/dbgateway"') -and ($cxMacro -match 'IGNORE_CERT_ERRORS As Long = 13056') -and ($cxMacro -match 'http\.Option\(4\) = IGNORE_CERT_ERRORS'))
Assert '전환 매크로는 리다이렉트를 따라가지 않는다(접근 키를 다른 주소로 보내지 않음)' ($cxMacro -match 'Option\(6\) = False')
Assert '전환 매크로에 목록·기간 나눠 받기 함수가 있다' (($cxMacro -match 'Public Function DBGatewayRowsByList\(') -and ($cxMacro -match 'Public Function DBGatewayRowsByPeriod\('))
Assert '전환 매크로는 나눠 받는 한도를 게이트웨이에서 읽는다' (($cxMacro -match '/winus/manifest/queries/') -and ($cxMacro -match '"max_items"') -and ($cxMacro -match '"max_days_between"'))
Assert '전환 매크로는 쿼리 하나를 50회까지만 요청한다' ($cxMacro -match 'MAX_CALLS As Long = 50')
Assert '전환 매크로는 2번째 이후 묶음의 원본 사용 한도 초과를 구분한다' (($cxMacro -match '"""source_time_exceeded"""') -and ($cxMacro -match 'SOURCE_TIME_EXCEEDED And k > 1'))
Assert '전환 매크로는 값을 넣기 전에 필터를 풀고 넣은 뒤 되돌린다' (($cxMacro -match 'Private Sub ClearFilters\(') -and ($cxMacro -match '(?s)ClearFilters tbl\.Parent, filters.*?WriteColumn .*?RestoreFilters filters'))
Assert '전환 매크로는 넣은 값을 다시 읽어 확인한다' ($cxMacro -match '(?s)area\.Value2 = sent\s+back = ColumnValues\(area, False\).*?SameValue\(')
Assert '전환 매크로는 시험이 켤 때만 저장한 응답을 쓴다' (($cxMacro -match 'Public Sub DBGatewayUseReplies\(') -and -not ($cxMacro -match 'replyFolder = EnvValue'))
$cxConvert = Read-TextOrEmpty (Join-Path $CxDir 'scripts/convert.ps1')
Assert 'convert.ps1 은 모든 표를 시험에서 채운 뒤에만 연결을 삭제한다' (($cxConvert -match "'tables'") -and ($cxConvert -match 'Get-TablesNotTested \$p'))
$cxPs = [IO.File]::ReadAllBytes((Join-Path $CxDir 'scripts/convert.ps1'))
Assert 'convert.ps1 에 Windows PowerShell 5 용 BOM 이 있다' ($cxPs[0] -eq 0xEF -and $cxPs[1] -eq 0xBB -and $cxPs[2] -eq 0xBF)
$cxErr = $null; $null = [Management.Automation.Language.Parser]::ParseInput($cxConvert, [ref]$null, [ref]$cxErr)
Assert 'convert.ps1 에 문법 오류가 없다' ($cxConvert -ne '' -and @($cxErr).Count -eq 0) ("$cxErr")
foreach ($f in 'inspect_usage.py', 'compare.py', 'save_reply.py', '_workbook.py') {
    $r = Invoke-Py @('-c', 'import ast,sys; ast.parse(open(sys.argv[1],encoding="utf-8").read())', (Join-Path $CxDir "scripts/$f"))
    Assert "converting-excel-queries $f 에 문법 오류가 없다" ($r.Code -eq 0) (Short $r.Out)
}

Write-Host '--- 복사본과 원본 ---'
# 스크립트와 화면 파일은 동작을 바꾸지 않고 복사한다. 옮긴 뒤 일부러 고친 파일만 아래 목록에 이유와 함께 적는다.
# 이전 플러그인 폴더는 다음 릴리즈에 삭제하므로 고치지 않는다.
$fixedAfterCopy = @{
    'extracting-excel-queries/scripts/_ooxml.py' = '자체 점검이 임시 폴더를 남기던 결함을 고침(2026-12-21)'
    'converting-excel-queries/macro-guide.md' = '「부르다」를 「호출하다」로 바꿈(docs/style-guide.md, 2026-12-22)'
}
foreach ($n in $Skills.Keys) {
    $src = Join-Path $Repo $Skills[$n]
    $dst = Join-Path $skillRoot $n
    $files = @(Get-ChildItem -LiteralPath $src -Recurse -File -ErrorAction SilentlyContinue |
        Where-Object { $_.Name -ne 'SKILL.md' -and $_.FullName -notmatch '__pycache__' } |
        ForEach-Object { [IO.Path]::GetRelativePath($src, $_.FullName) })
    $dfiles = @(Get-ChildItem -LiteralPath $dst -Recurse -File -ErrorAction SilentlyContinue |
        Where-Object { $_.Name -ne 'SKILL.md' -and $_.FullName -notmatch '__pycache__' } |
        ForEach-Object { [IO.Path]::GetRelativePath($dst, $_.FullName) })
    $diff = @(Compare-Object @($files | Sort-Object) @($dfiles | Sort-Object) -ErrorAction SilentlyContinue | ForEach-Object { "$($_.SideIndicator) $($_.InputObject)" })
    Assert "$n 의 SKILL.md 밖 파일 목록이 원본과 같다($($files.Count)개)" ((Test-Path -LiteralPath $dst) -and $diff.Count -eq 0) ($diff -join '; ')
    $changed = @(foreach ($f in $files) {
        $d = Join-Path $dst $f
        if ($fixedAfterCopy.ContainsKey("$n/$($f -replace '\\', '/')")) { continue }
        if (-not (Test-Path -LiteralPath $d) -or (Get-FileHash -LiteralPath (Join-Path $src $f)).Hash -ne (Get-FileHash -LiteralPath $d).Hash) { $f }
    })
    Assert "$n 의 스크립트·화면 파일 내용이 원본과 같다" ((Test-Path -LiteralPath $dst) -and $changed.Count -eq 0) ($changed -join '; ')

    # 원본 SKILL.md 에서 플러그인 이름 붙은 스킬 참조가 없는 줄이 새 SKILL.md 에 그대로 있는지 본다. 2026-12 문구 정리(docs/style-guide.md)가
    # 줄을 일부러 고쳤으므로 실패로 세지 않고, 바뀐 줄 수만 참고로 출력한다.
    $orig = (Read-TextOrEmpty (Join-Path $src 'SKILL.md')) -split '\r?\n'
    $new  = [Collections.Generic.HashSet[string]]::new([string[]]((Read-TextOrEmpty (Join-Path $dst 'SKILL.md')) -split '\r?\n'))
    $lost = @($orig | Where-Object { $_.Trim() -ne '' -and -not ($_ -match "$OwnPlugins`:") -and -not $new.Contains($_) })
    Write-Host "참고  $n SKILL.md 에서 원본과 달라진 줄(참조 줄 제외) $($lost.Count)개"
}

Write-Host '--- 문구 정리 규칙 ---'
$textFiles = @(Get-ChildItem -LiteralPath $PluginDir -Recurse -File -ErrorAction SilentlyContinue |
    Where-Object { $_.Extension -in '.md', '.py', '.json', '.html', '.txt', '.ps1' -and $_.FullName -notmatch '__pycache__' })
Assert 'kw-office 에 검사할 글자 파일이 있다' ($textFiles.Count -gt 0)
function Find-Hits($pattern) {
    @(foreach ($f in $textFiles) {
        $i = 0
        foreach ($line in [IO.File]::ReadAllLines($f.FullName)) {
            $i++
            if ($line -match $pattern) { "$([IO.Path]::GetRelativePath($PluginDir, $f.FullName)):$i" }
        }
    })
}
$hits = Find-Hits "$OwnPlugins`:[A-Za-z]"
Assert '플러그인 이름 붙은 스킬 참조(kw-doc-formats: 등)가 없다' ($hits.Count -eq 0) ($hits -join ', ')
# 사내 지침 규칙은 사내 지침(plugins/kw-control-tower/templates/claude-md-ko.md)에만 적는다(설계 6절). 가리키는 문장은 이 문구를 쓰지 않는다.
foreach ($p in @('kofia.or.kr', '115.71.30.60/ax', 'git config user.name')) {
    $hits = Find-Hits ([regex]::Escape($p))
    Assert "사내 지침 대표 문구 '$p' 가 없다" ($hits.Count -eq 0) ($hits -join ', ')
}
foreach ($p in @('Task \d', '리뷰 지적')) {
    $hits = Find-Hits $p
    Assert "작업 내부 이름 '$p' 가 없다" ($hits.Count -eq 0) ($hits -join ', ')
}
Push-Location $Repo
try {
    $rel = [IO.Path]::GetRelativePath($Repo, $PluginDir)
    $junk = @(& git ls-files -- $rel 2>$null | Where-Object { $_ -match '__pycache__|\.pyc$|\.xls[xmb]?$' })
    Assert 'kw-office 의 commit 된 파일에 __pycache__·.pyc·엑셀 파일이 없다' ($junk.Count -eq 0) ($junk -join ', ')
} finally { Pop-Location }

Write-Host '--- 엑셀 스킬 스크립트 실행 ---'
$QxScripts = Join-Path $skillRoot 'extracting-excel-queries/scripts'
$ExScript  = Join-Path $skillRoot 'explaining-excel-cell/scripts/explain_cell.py'
$Runner    = Join-Path $Helpers 'run_offline.py'
$Rules     = Join-Path $Helpers 'rules.json'
$Fixture   = Join-Path $Helpers 'excel_fixture.py'
$libs = Invoke-Py @('-c', 'import openpyxl, olefile, oletools')
Assert '파이썬 라이브러리 openpyxl·olefile·oletools 가 있다' ($libs.Code -eq 0) (Short $libs.Out)

$Tmp = Join-Path ([IO.Path]::GetTempPath()) ("kw-office-test-" + [guid]::NewGuid().ToString('N').Substring(0, 8))
New-Item -ItemType Directory -Path $Tmp | Out-Null
try {
    $mk = Invoke-Py @($Fixture, 'make', $Tmp)
    Assert '검사용 엑셀 3개를 임시 폴더에 만든다' ($mk.Code -eq 0 -and (Test-Path "$Tmp/book.xlsx") -and (Test-Path "$Tmp/conn.xlsx") -and (Test-Path "$Tmp/plain.xlsx")) (Short $mk.Out)

    # 쿼리 분리 스킬 모듈의 자체 검사. _index.py 는 fb6cb1e 에서도 윈도우에서 실패한다(WSL 경로 기대값). 그 동작은 아래 실제 실행이 확인한다.
    foreach ($m in @('_classify', '_model', '_mquery', '_ooxml', '_secrets', '_vba', '_vba_scan', '_vba_sql', '_xls')) {
        $r = Invoke-Py @((Join-Path $QxScripts "$m.py"))
        Assert "extracting-excel-queries $m.py 자체 검사 통과" ($r.Code -eq 0 -and $r.Out -match 'selfcheck ok') (Short $r.Out)
    }
    $r = Invoke-Py @($Runner, $Rules, (Join-Path $QxScripts 'extract_queries.py'), '--selfcheck')
    Assert 'extract_queries.py --selfcheck 통과' ($r.Code -eq 0 -and $r.Out -match 'selfcheck ok') (Short $r.Out)

    # 쿼리 분리: 외부 연결 2개(ODBC 쿼리, 외부 통합문서 링크)가 있는 엑셀
    $q = Join-Path $Tmp 'q'
    $Extract = @($Runner, $Rules, (Join-Path $QxScripts 'extract_queries.py'), (Join-Path $Tmp 'conn.xlsx'), '--out', $q)
    $r = Invoke-Py $Extract
    Assert '쿼리 분리 실행이 종료 코드 0' ($r.Code -eq 0) (Short $r.Out)
    $lines = @($r.Out -split "`n")
    Assert '쿼리 분리 출력 첫 줄이 「출처 대응표: 읽음」' ($lines.Count -gt 0 -and $lines[0].Trim() -eq '출처 대응표: 읽음') (Short $r.Out)
    Assert '쿼리 분리 출력에 원본 줄 「conn.xlsx 2 0 0」' ($r.Out -match "(?m)^conn\.xlsx\t2\t0\t0\t\s*$") (Short $r.Out)
    $rowsOut = Invoke-Py @($Fixture, 'rows', (Join-Path $q 'index.xlsx'))
    $rows = $null; try { $rows = @($rowsOut.Out | ConvertFrom-Json) } catch {}
    Assert 'index.xlsx 에 연결 2행' ($null -ne $rows -and $rows.Count -eq 2) (Short $rowsOut.Out)
    $odbc = $rows | Where-Object { $null -ne $_ -and $_[5] -eq 'ODBC 쿼리 테이블' } | Select-Object -First 1
    $ext  = $rows | Where-Object { $null -ne $_ -and $_[5] -eq '외부 통합문서 링크' } | Select-Object -First 1
    Assert 'ODBC 연결 행의 출처 분류가 WINUS(검사용 대응표)' ($null -ne $odbc -and $odbc[7] -eq 'WINUS')
    Assert '외부 통합문서 링크 행의 출처 분류가 외부' ($null -ne $ext -and $ext[7] -eq '외부')
    $sqlFile = if ($null -ne $odbc -and $odbc[3]) { Join-Path $q $odbc[3] } else { '' }
    Assert 'ODBC 연결의 .sql 파일에 SQL 원문이 있다' ((Read-TextOrEmpty $sqlFile) -match 'select a from SCHEMA_A\.T')
    $allOut = ($rowsOut.Out + (@(Get-ChildItem $q -Recurse -Filter *.sql -ErrorAction SilentlyContinue | ForEach-Object { [IO.File]::ReadAllText($_.FullName) }) -join "`n"))
    Assert '결과(index.xlsx, .sql)에 DB 비밀번호가 없다' ((Test-Path -LiteralPath (Join-Path $q 'index.xlsx')) -and -not ($allOut -match 'tiger9secret'))
    $r = Invoke-Py $Extract
    Assert '같은 원본을 다시 분석하면 종료 코드 3' ($r.Code -eq 3) "종료 코드 $($r.Code)"
    $r = Invoke-Py ($Extract + '--replace')
    Assert '--replace 로 다시 분석하면 종료 코드 0' ($r.Code -eq 0) (Short $r.Out)
    New-Item -ItemType Directory -Path $q -Force | Out-Null
    Set-Content -LiteralPath (Join-Path $q '~$index.xlsx') -Value 'x'
    $r = Invoke-Py ($Extract + '--replace')
    Assert 'index.xlsx 가 열려 있으면(~$ 파일) 종료 코드 2' ($r.Code -eq 2) "종료 코드 $($r.Code)"
    Remove-Item -LiteralPath (Join-Path $q '~$index.xlsx') -Force
    $r = Invoke-Py @($Runner, $Rules, (Join-Path $QxScripts 'extract_queries.py'), '--out')
    Assert '인자 오류는 종료 코드 4' ($r.Code -eq 4) "종료 코드 $($r.Code)"

    # 엑셀 설명기: 셀 모드
    $book = Join-Path $Tmp 'book.xlsx'
    $hints = Join-Path $Tmp 'explain_hints.json'
    $r = Invoke-Py @($Runner, $Rules, $ExScript, $book, '결과', 'B2', '--hints', $hints)
    Assert '설명기 --hints 실행이 종료 코드 0' ($r.Code -eq 0) (Short $r.Out)
    $h = @(Read-JsonOrNull $hints)
    $ha = $h | Where-Object { $null -ne $_ -and $_.id -eq '결과!A' } | Select-Object -First 1
    $hs = $h | Where-Object { $null -ne $_ -and $_.id -eq '원천!A' } | Select-Object -First 1
    Assert '열 이름 재료에 결과!A 의 수식 =SUM(원천!A2:A4)' ($null -ne $ha -and $ha.formula -eq '=SUM(원천!A2:A4)')
    Assert '열 이름 재료에 원천!A 의 규칙 이름 「금액」' ($null -ne $hs -and $hs.rule -eq '금액')
    $cellHtml = Join-Path $Tmp 'explain_2_B2.html'
    $r = Invoke-Py @($Runner, $Rules, $ExScript, $book, '결과', 'B2', '--title', '두배 값', '--out', $cellHtml)
    Assert '설명기 셀 화면 실행이 「단계 3개」를 출력' ($r.Code -eq 0 -and $r.Out -match '단계 3개') (Short $r.Out)
    Assert '셀 화면 HTML 에 원천 수식이 있다' ((Read-TextOrEmpty $cellHtml) -match [regex]::Escape('SUM(원천!A2:A4)'))
    $r = Invoke-Py @($Runner, $Rules, $ExScript, $book, '결과', 'B2', '--out', $cellHtml)
    Assert '같은 출력 이름이면 「출력 파일 중복」으로 실패' ($r.Code -ne 0 -and $r.Out -match '출력 파일 중복') (Short $r.Out)

    # 엑셀 설명기: 전체 모드 2번 실행과 사실 자료
    $allHtml = Join-Path $Tmp 'explain_all.html'
    $r = Invoke-Py @($Runner, $Rules, $ExScript, $book, '--all', '--out', $allHtml)
    Assert '전체 모드 1번째 실행이 「결과표 후보 시트 1개」' ($r.Code -eq 0 -and $r.Out -match '결과표 후보 시트 1개') (Short $r.Out)
    $cand = Read-JsonOrNull (Join-Path $Tmp 'explain_candidates.json')
    $ids = @($cand.candidates | ForEach-Object { $_.tables } | ForEach-Object { $_.id })
    Assert '후보 파일에 결과표 결과!A1:B2' ($ids -contains '결과!A1:B2') ($ids -join ', ')
    $resultsPath = Join-Path $Tmp 'explain_results.json'
    $results = '{"excel":"book.xlsx","base_sheets":{},"results":[{"table":"결과!A1:B2","sheet":"결과","row_order":"순위 순"}],' +
               '"names":{"g1":"원천 금액"},"settings":{"date_input":{"on":false},"refresh_unit":"일자","allow_today":false}}'
    [IO.File]::WriteAllText($resultsPath, $results, [Text.UTF8Encoding]::new($false))
    $r = Invoke-Py @($Runner, $Rules, $ExScript, $book, '--all', '--results', $resultsPath, '--out', $allHtml)
    Assert '전체 모드 2번째 실행이 결과표 페이지와 단계 화면 폴더를 만든다' ($r.Code -eq 0 -and (Test-Path (Join-Path $Tmp 'explain_all_r1.html')) -and (Test-Path (Join-Path $Tmp 'explain_all_r1_steps'))) (Short $r.Out)
    $res = Read-JsonOrNull $resultsPath
    Assert '2번째 실행이 결과 파일에 표 정의(definitions)를 제안한다' ($null -ne $res -and @($res.definitions | Where-Object { $null -ne $_ }).Count -gt 0)
    $r = Invoke-Py @($Runner, $Rules, $ExScript, $book, '--all', '--results', $resultsPath, '--out', $allHtml)
    Assert '--replace 없이 다시 실행하면 「출력 파일 중복」' ($r.Code -ne 0 -and $r.Out -match '출력 파일 중복') (Short $r.Out)
    $r = Invoke-Py @($Runner, $Rules, $ExScript, $book, '--all', '--results', $resultsPath, '--out', $allHtml, '--replace')
    Assert '--replace 로 다시 실행하면 성공' ($r.Code -eq 0) (Short $r.Out)
    $factsPath = Join-Path $Tmp 'explain_facts.json'
    $r = Invoke-Py @($Runner, $Rules, $ExScript, $book, '--all', '--results', $resultsPath, '--out', $factsPath, '--facts')
    Assert '--facts 실행이 사실 자료 파일을 만든다' ($r.Code -eq 0 -and $r.Out -match '사실 자료') (Short $r.Out)
    $facts = Read-JsonOrNull $factsPath
    # 「읽음」은 설명기가 같은 플러그인의 쿼리 분리 스킬 코드를 찾아 출처 대응표를 읽었을 때만 나온다(scripts/query_sources.py).
    Assert '사실 자료의 출처 대응표 상태가 「읽음」(설명기가 쿼리 분리 스킬 코드를 찾음)' ($null -ne $facts -and $facts.source_rules -eq '읽음') "source_rules=$($facts.source_rules)"
    Assert '사실 자료의 결과에 쓰이는 셀에 원천!A2:A4' ($null -ne $facts -and @($facts.used_cells.'원천') -contains 'A2:A4')
    $r = Invoke-Py @($Runner, $Rules, $ExScript, (Join-Path $Tmp 'plain.xlsx'), '--all', '--out', (Join-Path $Tmp 'plain.html'))
    Assert '수식 없는 엑셀은 「계산 규칙 없음」으로 끝난다' ($r.Code -ne 0 -and $r.Out -match '계산 규칙 없음') (Short $r.Out)
    $r = Invoke-Py @($Runner, $Rules, $ExScript, (Join-Path $Tmp 'none.xlsx'), '결과', 'B2', '--out', (Join-Path $Tmp 'none.html'))
    Assert '없는 엑셀은 「엑셀 파일 없음」' ($r.Code -ne 0 -and $r.Out -match '엑셀 파일 없음') (Short $r.Out)
} finally {
    Remove-Item -LiteralPath $Tmp -Recurse -Force -ErrorAction SilentlyContinue
}

Write-Host '--- 실제 클로드 코드로 불러오기 ---'
# claude --plugin-dir 로 불러와 스킬 목록을 본다. 모델 호출 없이 끝나는 「plugin details」 명령을 쓴다.
# 사용자 설정을 바꾸지 않도록 CLAUDE_CONFIG_DIR 를 임시 폴더로 지정한다.
if (-not $RealClaude) {
    Write-Host '확인하지 못함  실제 claude 로 불러오기(plugin details·plugin validate): -RealClaude 를 주지 않아 실행하지 않음' -ForegroundColor Yellow
    $claude = $null
} else {
    $claude = Get-Command claude -ErrorAction SilentlyContinue
    Assert 'claude 명령이 있다' ($null -ne $claude)
}
if ($null -ne $claude) {
    $cfg = Join-Path ([IO.Path]::GetTempPath()) ("kw-office-claude-" + [guid]::NewGuid().ToString('N').Substring(0, 8))
    New-Item -ItemType Directory -Path $cfg | Out-Null
    $prevCfg = $env:CLAUDE_CONFIG_DIR
    $prevEap = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
    try {
        $env:CLAUDE_CONFIG_DIR = $cfg
        $det = (& claude --plugin-dir $PluginDir plugin details kw-office 2>&1 | ForEach-Object { "$_" }) -join "`n"
        $detCode = $LASTEXITCODE
        $val = (& claude plugin validate --json $PluginDir 2>$null | ForEach-Object { "$_" }) -join "`n"
        $valCode = $LASTEXITCODE
    } finally {
        $ErrorActionPreference = $prevEap
        if ($null -eq $prevCfg) { Remove-Item Env:CLAUDE_CONFIG_DIR -ErrorAction SilentlyContinue } else { $env:CLAUDE_CONFIG_DIR = $prevCfg }
        Remove-Item -LiteralPath $cfg -Recurse -Force -ErrorAction SilentlyContinue
    }
    Assert 'claude --plugin-dir 로 kw-office 를 불러온다(Source: kw-office@inline)' ($detCode -eq 0 -and $det -match 'kw-office@inline') (Short $det)
    $line = ([regex]::Match($det, '(?m)^\s*Skills \((\d+)\)\s+(.+)$'))
    $listed = @($line.Groups[2].Value -split ',\s*' | ForEach-Object { $_.Trim() } | Where-Object { $_ } | Sort-Object)
    Assert 'claude 가 인식한 스킬이 8개이고 이름이 맞다' ($line.Groups[1].Value -eq '8' -and ($listed -join ',') -eq ($want -join ',')) ("인식: " + ($listed -join ', '))
    $vj = $null; try { $vj = $val | ConvertFrom-Json } catch {}
    Assert 'claude plugin validate 가 오류 없이 통과' ($valCode -eq 0 -and $null -ne $vj -and $vj.success -eq $true -and @($vj.manifest.errors).Count -eq 0) (Short $val)
    $vs = @($vj.provides.skills | Sort-Object)
    Assert 'validate 가 kw-office:<스킬> 8개를 보고' (($vs -join ',') -eq (($want | ForEach-Object { "kw-office:$_" }) -join ',')) ($vs -join ', ')
}

Write-Host ''
Write-Host ("PASS={0} FAIL={1}" -f $script:Pass, $script:Fail)
if ($script:Fail -ne 0) { exit 1 }
