# linking-excel-to-winus 의 add_queries.ps1 을 실제 엑셀로 실행해 본다. 사람이 윈도우 PC 에서 실행한다.
# 엑셀이 있어야 해서 test_devops.ps1 에 넣지 않았다. 가짜 DBGateway(fake_dbgateway.py)만 부르므로 원본에 닿지 않는다.
# 다른 엑셀 파일은 열어 두어도 된다. 설치 스크립트는 이미 떠 있는 엑셀에 붙지 않는다.
#
# 실행: powershell -NoProfile -ExecutionPolicy Bypass -File tests/excel_com_check.ps1
param([int]$Port = 18765)

$ErrorActionPreference = 'Stop'
$script:Pass = 0; $script:Fail = 0
function Assert([string]$name, [bool]$ok) {
    if ($ok) { $script:Pass++; Write-Host "PASS  $name" } else { $script:Fail++; Write-Host "FAIL  $name" }
}

$Repo      = Split-Path -Parent $PSScriptRoot
$SkillDir  = Join-Path $Repo 'plugins/kw-devops/skills/linking-excel-to-winus'
$Installer = Join-Path $SkillDir 'scripts/add_queries.ps1'
$Work      = Join-Path ([IO.Path]::GetTempPath()) ('le-com-' + [guid]::NewGuid().ToString('N'))
$Log       = Join-Path $Work 'requests.log'
$Book      = Join-Path $Work 'book.xlsx'
New-Item -ItemType Directory -Path $Work | Out-Null
$Utf8 = [Text.UTF8Encoding]::new($false)
function Write-Work([string]$name, [string]$text) { [IO.File]::WriteAllText((Join-Path $Work $name), $text, $Utf8) }

$series = [IO.File]::ReadAllText((Join-Path $SkillDir 'templates/series.pq'))
$filled = @{
    '<<쿼리 id>>' = '450'; '<<상세 기간 줄의 최대 일수>>' = '31'; '<<결과에서 날짜가 든 열>>' = '일자'
    '<<#date(2024, 1, 1) 처럼 요청의 시작일>>' = '#date(2026, 10, 1)'
    '<<지금까지면 DateTime.Date(DateTime.LocalNow()), 정한 날까지면 #date(…)>>' = '#date(2026, 11, 26)'
    '<<다시 받을 지난 날 수>>' = '1'; '<<이 쿼리 이름>>' = '종가'
    '<<기간 인자 밖의 인자>>' = 'fund_code = List.Transform(CellList("펀드목록"), FundCode)'
}
foreach ($k in $filled.Keys) { $series = $series.Replace($k, $filled[$k]) }
Write-Work '종가.pq' $series
Write-Work '기준일조회.pq' 'Gateway(7, [#"오늘" = Ymd(Cell("기준일"))])'
Write-Work '잇기.pq' 'Gateway(5, [d0 = 기준일조회{0}[기준일]])'
Write-Work '펀드정보.pq' 'Gateway(451, [])'
Write-Work '펀드별평균.pq' @'
let
    Price = Excel.CurrentWorkbook(){[Name = "종가"]}[Content],
    Avg = Table.Group(Price, {"펀드코드"}, {{"평균종가", each List.Average(List.Transform([종가], Number.From)), type number}}),
    Joined = Table.NestedJoin(Avg, {"펀드코드"}, 펀드정보, {"펀드코드"}, "정보", JoinKind.LeftOuter)
in
    Table.ExpandTableColumn(Joined, "정보", {"펀드명"})
'@
Write-Work '위아래.pq' 'Table.Combine({펀드정보, 펀드정보})'
Write-Work '거절.pq' 'Gateway(999, [])'
function Write-Plan($key) {
Write-Work 'plan.json' (@{
    gateway_url = "http://127.0.0.1:$Port"
    key = $key
    cells = @(@{ name = '기준일'; value = '=DATE(2026,11,27)' }, @{ name = '펀드목록'; values = @('101', '0102') })
    queries = @(
        @{ name = '기준일조회'; file = '기준일조회.pq'; load = 'connection' },
        @{ name = '잇기'; file = '잇기.pq'; load = 'sheet' },
        @{ name = '종가'; file = '종가.pq'; load = 'hidden'; series = $true },
        @{ name = '펀드정보'; file = '펀드정보.pq'; load = 'connection' },
        @{ name = '펀드별평균'; file = '펀드별평균.pq'; load = 'sheet' },
        @{ name = '위아래'; file = '위아래.pq'; load = 'sheet' },
        @{ name = '거절'; file = '거절.pq'; load = 'sheet' }
    )
} | ConvertTo-Json -Depth 5)
}
$KeyFile = Join-Path $Work 'key\access_key'

function Read-Log { if (Test-Path $Log) { @(Get-Content -Encoding UTF8 $Log | ForEach-Object { $_ | ConvertFrom-Json }) } else { @() } }
function Get-Ranges($entries) { @($entries | Where-Object { $_.path -eq '/winus/query/450' } | ForEach-Object { "$($_.body.args.from_dt)-$($_.body.args.to_dt)" } | Sort-Object -Unique) }
function Invoke-Install {
    & powershell -NoProfile -ExecutionPolicy Bypass -File $Installer -Workbook $Book -Plan (Join-Path $Work 'plan.json') | Out-Null
    $code = $LASTEXITCODE
    $r = Get-Content -Raw -Encoding UTF8 (Join-Path $Work 'result.json') | ConvertFrom-Json
    return @($code, $r)
}
function Get-Entry($r, [string]$name) { $r.queries | Where-Object { $_.name -eq $name } }
# 엑셀 파일은 zip 이다. 안의 XML 어디에든 키 글자가 있으면 파일에 키가 남은 것이다.
Add-Type -AssemblyName System.IO.Compression.FileSystem
function Test-KeyInBook {
    $zip = [IO.Compression.ZipFile]::OpenRead($Book)
    try {
        foreach ($e in $zip.Entries) {
            $reader = New-Object IO.StreamReader($e.Open())
            try { if ($reader.ReadToEnd().Contains($env:KIWOOM_ACCESS_KEY)) { return $true } } finally { $reader.Dispose() }
        }
        return $false
    } finally { $zip.Dispose() }
}
function Test-AllKeyOk($entries) { $entries.Count -gt 0 -and @($entries | Where-Object { -not $_.key_ok }).Count -eq 0 }

$env:KIWOOM_ACCESS_KEY = 'kwam_fakefakefakefakefakefakefakefakefakefakefake'
$excelBefore = @(Get-Process EXCEL -ErrorAction SilentlyContinue | ForEach-Object Id)
$server = Start-Process python -ArgumentList @("`"$PSScriptRoot\fake_dbgateway.py`"", $Port, "`"$Log`"") -PassThru -WindowStyle Hidden
try {
    $ready = $false
    for ($i = 0; $i -lt 20 -and -not $ready; $i++) {
        try { $c = New-Object Net.Sockets.TcpClient('127.0.0.1', $Port); $c.Close(); $ready = $true } catch { Start-Sleep -Milliseconds 250 }
    }
    Assert 'fake DBGateway is listening' $ready
    Remove-Item $Log -ErrorAction SilentlyContinue

    Write-Host '--- first install (new workbook, key in the 설정 sheet) ---'
    Write-Plan @{ store = 'cell' }
    $code, $r = Invoke-Install
    $log1 = Read-Log
    Assert 'the refused query makes the installer exit 4' ($code -eq 4)
    Assert 'the workbook was saved' ((Test-Path $Book) -and $r.stage -eq 'done')
    Assert 'a new workbook gets no backup' ($null -eq $r.backup)
    Assert 'every request carries the key from the 접근키 cell and a JSON body' (@($log1 | Where-Object { -not $_.key_ok -or $_.content_type -ne 'application/json' }).Count -eq 0)
    Assert 'a date cell goes out as yyyymmdd' (@($log1 | Where-Object { $_.path -eq '/winus/query/7' -and $_.body.args.'오늘' -eq '20261127' }).Count -gt 0)
    Assert 'chaining passes the 기준일 result into the next query' (@($log1 | Where-Object { $_.path -eq '/winus/query/5' -and $_.body.args.d0 -eq '20261126' }).Count -gt 0)
    Assert 'FundCode pads 101 to 0101' (@($log1 | Where-Object { $_.path -eq '/winus/query/450' -and ($_.body.args.fund_code -join ',') -eq '0101,0102' }).Count -gt 0)
    $s = Get-Entry $r '종가'
    Assert 'the series query loads every weekday for both funds' ($s.first.rows -eq 82 -and ($s.first.columns -join ',') -eq '일자,펀드코드,종가')
    Assert 'the second refresh keeps the rows' ($s.incremental -and $s.second.rows -eq 82)
    Assert 'the series query asks the source for two periods, then only the overlap day' ((Get-Ranges $log1) -join ' ' -eq '20261001-20261101 20261102-20261126 20261126-20261126')
    $avg = Get-Entry $r '펀드별평균'
    Assert 'grouping and merging read the loaded table' ($avg.first.rows -eq 2 -and ($avg.first.columns -join ',') -eq '펀드코드,평균종가,펀드명')
    Assert 'appending combines two results' ((Get-Entry $r '위아래').first.rows -eq 4)
    Assert 'the refusal shows its code and detail' ((Get-Entry $r '거절').error -match 'period_too_long' -and (Get-Entry $r '거절').error -match '31일')

    Write-Host '--- second install (same plan, existing workbook) ---'
    $count1 = $log1.Count
    $code, $r = Invoke-Install
    $log2 = @(Read-Log | Select-Object -Skip $count1)
    Assert 'reinstalling backs the workbook up first' ($r.backup -and (Test-Path $r.backup))
    Assert 'reinstalling keeps the accumulated rows' ((Get-Entry $r '종가').first.rows -eq 82)
    Assert 'reinstalling asks the source only for the overlap day' ((Get-Ranges $log2) -join ' ' -eq '20261126-20261126')
    Assert 'no old connection is reported' (@($r.old_connections).Count -eq 0)
    Assert 'the key sits in the 설정 sheet' ($r.key.store -eq 'cell' -and $r.key.location -eq "'설정'!`$B`$1" -and (Test-KeyInBook))

    Write-Host '--- third install (key moved to a file) ---'
    $count2 = (Read-Log).Count
    Write-Plan @{ store = 'file'; path = $KeyFile }
    $code, $r = Invoke-Install
    $log3 = @(Read-Log | Select-Object -Skip $count2)
    Assert 'the installer writes the key file' ((Test-Path $KeyFile) -and [IO.File]::ReadAllText($KeyFile) -eq $env:KIWOOM_ACCESS_KEY)
    Assert 'the workbook no longer holds the key' ($r.key.store -eq 'file' -and -not (Test-KeyInBook))
    Assert 'every request carries the key read from the file' (Test-AllKeyOk $log3)

    Write-Host '--- fourth install (key in a cell the user chose) ---'
    Remove-Item -LiteralPath $KeyFile
    $count3 = (Read-Log).Count
    Write-Plan @{ store = 'cell'; cell = '키 보관!C3' }
    $code, $r = Invoke-Install
    $log4 = @(Read-Log | Select-Object -Skip $count3)
    Assert 'the key moves to the chosen cell' ($r.key.location -eq "'키 보관'!`$C`$3" -and (Test-KeyInBook))
    # 키 파일을 지웠으므로 접근키파일 이름이 남았으면 모든 새로 고침이 「키 파일 없음」으로 실패한다.
    Assert 'every request carries the key from the chosen cell' ((Test-AllKeyOk $log4) -and (Get-Entry $r '종가').first.rows -eq 82)
} finally {
    Stop-Process -Id $server.Id -ErrorAction SilentlyContinue
    Remove-Item Env:KIWOOM_ACCESS_KEY
}
# Quit() 뒤 프로그램이 내려가기까지 몇 초 걸린다.
$left = @()
for ($i = 0; $i -lt 20; $i++) {
    $left = @(Get-Process EXCEL -ErrorAction SilentlyContinue | ForEach-Object Id | Where-Object { $excelBefore -notcontains $_ })
    if ($left.Count -eq 0) { break }
    Start-Sleep -Milliseconds 500
}
Assert 'the installer leaves no Excel of its own running' ($left.Count -eq 0)

Write-Host ''
Write-Host ("PASS={0} FAIL={1}" -f $script:Pass, $script:Fail)
if ($script:Fail -eq 0) { Remove-Item -LiteralPath $Work -Recurse -Force } else { Write-Host "작업 폴더를 남김: $Work" }
if ($script:Fail -ne 0) { exit 1 }
