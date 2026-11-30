# 설치 계획(plan.json)대로 엑셀 파일에 DBGateway 를 부르는 Power Query 를 넣고, 새로 고쳐 결과를 result.json 에 적는다.
# 무엇을 넣을지는 정하지 않는다. 클로드가 쓴 계획과 쿼리 파일을 정해진 순서와 안전 장치로 실행할 뿐이다.
#
# 종료 코드: 0 설치 끝 · 2 파일을 건드리기 전에 멈춤 · 3 설치 중 실패(저장하지 않음, 백업 있음) · 4 설치했지만 새로 고침 실패 있음
param(
    [Parameter(Mandatory)] [string]$Workbook,
    [string]$Plan,
    [string[]]$RemoveConnections = @(),
    [string]$Out,
    [switch]$CheckOnly
)

$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [Text.Encoding]::UTF8

$SkillDir = Split-Path -Parent $PSScriptRoot
$DefaultGatewayUrl = 'http://192.7.9.45:9101'
$SharedQueries = @('Cell', 'CellList', 'Ymd', 'FundCode', 'Periods', 'Gateway')
$LoadKinds = @('sheet', 'hidden', 'connection')
$KeyName = '접근키'
$KeyFileName = '접근키파일'
# 키를 둘 셀. 시트!B2 나 '시트 이름'!B2
$CellRef = '^(?:''(?<sheet>[^'']+)''|(?<sheet>[^!''\s][^!]*))!(?<addr>\$?[A-Za-z]{1,3}\$?\d+)$'
$SettingsSheet = '설정'
# 쿼리 파일에 있으면 안 되는 것. 원본 호출은 공용 쿼리 Gateway 만 하고, 접근 키는 계획의 key 가 정한 곳에만 둔다.
$Forbidden = [ordered]@{
    'Web.Contents'   = 'DBGateway 호출은 공용 쿼리 Gateway 로만 함'
    'kwam_'          = '접근 키는 쿼리에 적지 않음. 키를 둘 곳은 계획의 key 에 적음'
    'Odbc.'          = 'WINUS 직접 접속(ODBC) 금지'
    'OleDb.'         = 'DB 직접 접속(OLE DB) 금지'
    'Oracle.Database' = 'WINUS 직접 접속 금지'
    '<<'             = '틀의 <<…>> 를 채우지 않음'
}

$result = [ordered]@{ ok = $false; stage = 'check'; workbook = $Workbook; backup = $null; key = $null; queries = @(); old_connections = @(); removed = @(); notes = @() }

function Write-Result([int]$code) {
    $path = if ($Out) { $Out } elseif ($Plan) { Join-Path (Split-Path -Parent $Plan) 'result.json' } else { Join-Path $env:TEMP 'linking-excel-result.json' }
    $result | ConvertTo-Json -Depth 6 | Set-Content -Encoding UTF8 -LiteralPath $path
    Write-Output "result: $path"
    exit $code
}
function Stop-Before([string]$message) { $result.error = $message; Write-Result 2 }

function Read-Plan {
    if (-not $Plan) { return [pscustomobject]@{ cells = @(); queries = @() } }
    if (-not (Test-Path -LiteralPath $Plan)) { Stop-Before "계획 파일 없음: $Plan" }
    try { $p = Get-Content -Raw -Encoding UTF8 -LiteralPath $Plan | ConvertFrom-Json }
    catch { Stop-Before "계획 파일 JSON 형식 오류: $Plan. $($_.Exception.Message)" }
    if (-not $p.queries) { $p | Add-Member queries @() -Force }
    if (-not $p.cells) { $p | Add-Member cells @() -Force }
    return $p
}

function Test-QueryFile($q, [string]$text) {
    foreach ($k in $Forbidden.Keys) {
        if ($text.Contains($k)) { return "쿼리 $($q.name): $k 있음. $($Forbidden[$k])" }
    }
    if ($q.series) {
        if ($q.load -eq 'connection') { return "쿼리 $($q.name): 쌓아 가는 쿼리는 자기 결과 표를 읽어야 해서 load 가 sheet 나 hidden 이어야 함" }
    }
    return $null
}

function Test-KeyPlan($k) {
    if (-not $k -or -not $k.store) { return '계획에 key 없음. 접근 키를 둘 곳을 사용자에게 묻고 store 를 cell 이나 file 로 적음' }
    if ($k.store -eq 'cell') {
        if ($k.cell -and -not ([string]$k.cell -match $CellRef)) { return "key.cell 형식 아님: $($k.cell). 시트!B2 처럼 적음" }
        return $null
    }
    if ($k.store -ne 'file') { return "key.store 값 $($k.store) 아님. cell 이나 file" }
    if (-not $k.path) { return 'key.path 없음. 키 파일 경로를 적음' }
    $path = [Environment]::ExpandEnvironmentVariables([string]$k.path)
    if (-not ($path -match '^[A-Za-z]:\\')) { return "key.path 가 이 PC 의 드라이브 경로 아님: $path. 공유 폴더나 상대 경로에는 키를 두지 않음" }
    if (([IO.DriveInfo]::new($path.Substring(0, 1))).DriveType -eq 'Network') { return "key.path 가 네트워크 드라이브: $path. 다른 사람이 읽을 수 있는 곳에는 키를 두지 않음" }
    $k | Add-Member resolved ([IO.Path]::GetFullPath($path)) -Force
    return $null
}

function Test-Plan($p) {
    $problem = Test-KeyPlan $p.key
    if ($problem) { return $problem }
    $seen = @{}
    foreach ($q in $p.queries) {
        if (-not $q.name -or -not $q.file) { return '쿼리 항목에 name 이나 file 없음' }
        if ($SharedQueries -contains $q.name) { return "쿼리 $($q.name): 공용 쿼리 이름이라 쓸 수 없음" }
        if ($seen.ContainsKey($q.name)) { return "쿼리 $($q.name): 이름 겹침" }
        $seen[$q.name] = $true
        if (-not $q.load) { $q | Add-Member load 'sheet' -Force }
        if ($LoadKinds -notcontains $q.load) { return "쿼리 $($q.name): load 값 $($q.load) 아님. sheet · hidden · connection 중 하나" }
        $f = Join-Path (Split-Path -Parent $Plan) $q.file
        if (-not (Test-Path -LiteralPath $f)) { return "쿼리 $($q.name): 파일 없음 $f" }
        $q | Add-Member path $f -Force
        $problem = Test-QueryFile $q (Get-Content -Raw -Encoding UTF8 -LiteralPath $f)
        if ($problem) { return $problem }
    }
    foreach ($c in $p.cells) {
        if (-not $c.name) { return '셀 항목에 name 없음' }
        if (@($KeyName, $KeyFileName) -contains $c.name) { return "셀 $($c.name) 은 스크립트가 계획의 key 대로 채움. cells 에 적지 않음" }
    }
    return $null
}

function Test-FileInUse([string]$path) {
    if (-not (Test-Path -LiteralPath $path)) { return $false }
    $owner = Join-Path (Split-Path -Parent $path) ('~$' + (Split-Path -Leaf $path))
    if (Test-Path -LiteralPath $owner) { return $true }
    try { $s = [IO.File]::Open($path, 'Open', 'ReadWrite', 'None'); $s.Close(); return $false } catch { return $true }
}

function Get-AccessKey {
    $k = [Environment]::GetEnvironmentVariable('KIWOOM_ACCESS_KEY', 'Process')
    if (-not $k) { $k = [Environment]::GetEnvironmentVariable('KIWOOM_ACCESS_KEY', 'User') }
    if ($k) { $k = $k.Trim() }
    if (-not $k -or -not $k.StartsWith('kwam_')) { Stop-Before '접근 키 없음: 환경 변수 KIWOOM_ACCESS_KEY. searching-winus 의 fetch_manifest.py 를 실행해 그 출력대로 등록' }
    return $k
}

function Get-SharedFormula([string]$name, [string]$gatewayUrl) {
    $text = Get-Content -Raw -Encoding UTF8 -LiteralPath (Join-Path $SkillDir "templates\$name.pq")
    return $text.Replace('{{GATEWAY_URL}}', $gatewayUrl)
}

function Get-Sheet($wb, [string]$name) {
    foreach ($s in $wb.Worksheets) { if ($s.Name -eq $name) { return $s } }
    return $null
}

function Find-Table($wb, [string]$name) {
    foreach ($s in $wb.Worksheets) { foreach ($lo in $s.ListObjects) { if ($lo.Name -eq $name) { return $lo } } }
    return $null
}

function Set-NamedCells($wb, $ws, [string]$name, [object[]]$values) {
    $existing = $null
    foreach ($n in $wb.Names) { if ($n.Name -eq $name) { $existing = $n } }
    if ($existing) {
        $start = $existing.RefersToRange.Cells.Item(1, 1)
        $existing.RefersToRange.ClearContents() | Out-Null
    } else {
        $row = if ($ws.Cells.Item(1, 1).Value2 -eq $null) { 1 } else { $ws.Cells.Item($ws.Rows.Count, 1).End(-4162).Row + 1 }
        $ws.Cells.Item($row, 1).Value2 = $name
        $start = $ws.Cells.Item($row, 2)
    }
    for ($i = 0; $i -lt $values.Count; $i++) {
        $cell = $start.Offset($i, 0)
        $v = [string]$values[$i]
        if ($v.StartsWith('=')) { $cell.Formula = $v } else { $cell.NumberFormat = '@'; $cell.Value2 = $v }
    }
    $target = $start.Worksheet.Range($start, $start.Offset($values.Count - 1, 0))
    $refersTo = "='" + $start.Worksheet.Name + "'!" + $target.Address()
    if ($existing) { $existing.RefersTo = $refersTo } else { $wb.Names.Add($name, $refersTo) | Out-Null }
}

function Get-Name($wb, [string]$name) {
    foreach ($n in $wb.Names) { if ($n.Name -eq $name) { return $n } }
    return $null
}

# 이름이 가리키는 셀을 비우고 이름을 지운다. 「설정」 시트처럼 왼쪽 칸에 이름을 적어 둔 경우 그 칸도 비운다.
function Clear-NamedCells($wb, [string]$name) {
    $n = Get-Name $wb $name
    if (-not $n) { return }
    $r = $n.RefersToRange
    if ($r.Column -gt 1 -and $r.Cells.Item(1, 1).Offset(0, -1).Value2 -eq $name) { $r.Cells.Item(1, 1).Offset(0, -1).ClearContents() | Out-Null }
    $r.ClearContents() | Out-Null
    $n.Delete()
}

# 계획의 key 대로 접근 키를 둔다. 다른 방식으로 남아 있던 키는 지워, 키가 한 곳에만 있게 한다.
function Set-AccessKey($wb, $ws, $plan, [string]$key) {
    if ($plan.store -eq 'file') {
        Clear-NamedCells $wb $KeyName
        $dir = Split-Path -Parent $plan.resolved
        if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir | Out-Null }
        [IO.File]::WriteAllText($plan.resolved, $key, [Text.UTF8Encoding]::new($false))
        Set-NamedCells $wb $ws $KeyFileName @($plan.resolved)
        return [ordered]@{ store = 'file'; location = $plan.resolved }
    }
    Clear-NamedCells $wb $KeyFileName
    if (-not $plan.cell) {
        $old = Get-Name $wb $KeyName
        if ($old -and $old.RefersToRange.Worksheet.Name -ne $SettingsSheet) { Clear-NamedCells $wb $KeyName }
        Set-NamedCells $wb $ws $KeyName @($key)
        return [ordered]@{ store = 'cell'; location = "'$SettingsSheet'!" + (Get-Name $wb $KeyName).RefersToRange.Address() }
    }
    $m = [regex]::Match([string]$plan.cell, $CellRef)
    $sheet = Get-Sheet $wb $m.Groups['sheet'].Value
    if (-not $sheet) {
        $sheet = $wb.Worksheets.Add([Type]::Missing, $wb.Worksheets.Item($wb.Worksheets.Count))
        $sheet.Name = $m.Groups['sheet'].Value
    }
    $target = $sheet.Range($m.Groups['addr'].Value)
    $location = "'" + $sheet.Name + "'!" + $target.Address()
    $old = Get-Name $wb $KeyName
    $same = $old -and ("'" + $old.RefersToRange.Worksheet.Name + "'!" + $old.RefersToRange.Address()) -eq $location
    if (-not $same) {
        if ($null -ne $target.Value2) { throw "키를 둘 셀이 비어 있지 않음: $location. 사용자의 값을 덮지 않음" }
        Clear-NamedCells $wb $KeyName
    }
    $target.NumberFormat = '@'
    $target.Value2 = $key
    if ($same) { $old.RefersTo = '=' + $location } else { $wb.Names.Add($KeyName, '=' + $location) | Out-Null }
    return [ordered]@{ store = 'cell'; location = $location }
}

function Set-Query($wb, [string]$name, [string]$formula) {
    foreach ($x in $wb.Queries) { if ($x.Name -eq $name) { $x.Formula = $formula; return } }
    $wb.Queries.Add($name, $formula) | Out-Null
}

function Get-LoadedTable($wb, $q) {
    $lo = Find-Table $wb $q.name
    if ($lo) { return $lo }
    if (Get-Sheet $wb $q.name) { throw "시트 이름 겹침: $($q.name) 시트가 이미 있는데 같은 이름의 표가 없음. 직원의 시트라 건드리지 않음" }
    $ws = $wb.Worksheets.Add([Type]::Missing, $wb.Worksheets.Item($wb.Worksheets.Count))
    $ws.Name = $q.name
    $conn = "OLEDB;Provider=Microsoft.Mashup.OleDb.1;Data Source=`$Workbook`$;Location=$($q.name);Extended Properties=`"`""
    $lo = $ws.ListObjects.Add(0, $conn, [Type]::Missing, 1, $ws.Range('A1'))
    $lo.Name = $q.name
    $qt = $lo.QueryTable
    $qt.CommandType = 2
    $qt.CommandText = "SELECT * FROM [$($q.name)]"
    $qt.WorkbookConnection.Name = "쿼리 - $($q.name)"
    if ($q.load -eq 'hidden') { $ws.Visible = 0 }
    return $lo
}

function Invoke-Refresh($lo) {
    $sw = [Diagnostics.Stopwatch]::StartNew()
    $qt = $lo.QueryTable
    $qt.BackgroundQuery = $false
    $qt.RefreshOnFileOpen = $false
    $qt.Refresh($false) | Out-Null
    return [ordered]@{ rows = $lo.ListRows.Count; columns = @($lo.HeaderRowRange.Value2); ms = $sw.ElapsedMilliseconds }
}

function Get-OldConnections($wb) {
    $list = @()
    foreach ($c in $wb.Connections) {
        $text = ''
        if ($c.Type -eq 1) { $text = [string]$c.OLEDBConnection.Connection }
        elseif ($c.Type -eq 2) { $text = [string]$c.ODBCConnection.Connection }
        if ($text -match 'Microsoft\.Mashup') { continue }
        # 연결 문자열에는 접속 정보가 있을 수 있어 결과에 옮기지 않는다.
        $list += [ordered]@{ name = $c.Name; type = $c.Type; has_password = [bool]($text -match '(?i)PWD=|Password=') }
    }
    return $list
}

# 1. 계획과 쿼리 파일을 검사한다. 엑셀을 띄우기 전이다.
$planData = Read-Plan
$problem = Test-Plan $planData
if ($problem) { Stop-Before $problem }
if ($CheckOnly) { $result.ok = $true; Write-Result 0 }

$Workbook = [IO.Path]::GetFullPath($Workbook)
$result.workbook = $Workbook
if (Test-FileInUse $Workbook) { Stop-Before "대상 파일이 열려 있음: $Workbook. 그 파일만 닫은 뒤 다시 실행" }
$key = Get-AccessKey
$gatewayUrl = if ($planData.gateway_url) { [string]$planData.gateway_url } else { $DefaultGatewayUrl }

# 2. 우리가 띄운 엑셀인지 확인한다. 이미 떠 있는 엑셀에 붙으면 Quit() 이 직원이 열어 둔 문서를 모두 닫는다.
$before = @(Get-Process EXCEL -ErrorAction SilentlyContinue | ForEach-Object Id)
$excel = New-Object -ComObject Excel.Application
$after = @(Get-Process EXCEL -ErrorAction SilentlyContinue | ForEach-Object Id)
$ours = @($after | Where-Object { $before -notcontains $_ })
if ($ours.Count -ne 1 -or $excel.Workbooks.Count -ne 0) {
    [Runtime.InteropServices.Marshal]::ReleaseComObject($excel) | Out-Null
    Stop-Before '새 엑셀을 띄우지 못하고 이미 떠 있는 엑셀에 붙음. 직원의 문서를 건드리지 않도록 멈춤. 엑셀을 모두 닫은 뒤 다시 실행'
}

$code = 0
$wb = $null
try {
    $excel.Visible = $false
    $excel.DisplayAlerts = $false
    $excel.AskToUpdateLinks = $false
    $excel.AutomationSecurity = 3  # 파일의 매크로를 실행하지 않는다

    # 3. 원본을 수정하기 전에 같은 폴더에 백업한다.
    $result.stage = 'install'
    if (Test-Path -LiteralPath $Workbook) {
        $stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
        $backup = Join-Path (Split-Path -Parent $Workbook) ("{0}.{1}.bak{2}" -f [IO.Path]::GetFileNameWithoutExtension($Workbook), $stamp, [IO.Path]::GetExtension($Workbook))
        Copy-Item -LiteralPath $Workbook -Destination $backup
        $result.backup = $backup
        $wb = $excel.Workbooks.Open($Workbook, 0, $false)
        if ($wb.ReadOnly) { throw "대상 파일이 읽기 전용으로 열림: 다른 곳에서 열려 있을 수 있음" }
    } else {
        $wb = $excel.Workbooks.Add()
    }

    # 4. 「설정」 시트와 셀. 접근 키는 환경 변수에서 계획의 key 가 정한 곳으로 바로 쓰고 출력하지 않는다.
    $ws = Get-Sheet $wb $SettingsSheet
    if (-not $ws) { $ws = $wb.Worksheets.Add([Type]::Missing, $wb.Worksheets.Item($wb.Worksheets.Count)); $ws.Name = $SettingsSheet }
    $result.key = Set-AccessKey $wb $ws $planData.key $key
    foreach ($c in $planData.cells) {
        $values = if ($c.values) { @($c.values) } else { @($c.value) }
        Set-NamedCells $wb $ws $c.name $values
    }

    # 5. 공용 쿼리는 늘 틀에서 다시 쓴다. 직원 파일의 이전 판이 남지 않게 한다.
    foreach ($n in $SharedQueries) { Set-Query $wb $n (Get-SharedFormula $n $gatewayUrl) }
    foreach ($q in $planData.queries) { Set-Query $wb $q.name (Get-Content -Raw -Encoding UTF8 -LiteralPath $q.path) }
    $wb.Queries.FastCombine = $true

    # 6. 표로 불러오고 새로 고친다. 계획에 적힌 순서대로다. 다른 쿼리를 읽는 쿼리는 그 뒤에 적혀 있다.
    foreach ($q in $planData.queries) {
        $entry = [ordered]@{ name = $q.name; load = $q.load; series = [bool]$q.series }
        if ($q.load -ne 'connection') {
            try {
                $lo = Get-LoadedTable $wb $q
                $entry.first = Invoke-Refresh $lo
                if ($q.series) {
                    # 두 번째 새로 고침이 빠르고 행 수가 같으면 자기 결과 표를 읽고 새 날짜만 받는 것이다.
                    $entry.second = Invoke-Refresh $lo
                    $entry.incremental = ($entry.second.rows -ge $entry.first.rows -and $entry.first.rows -gt 0)
                }
            } catch {
                $entry.error = $_.Exception.Message
                $code = 4
            }
        }
        $result.queries += $entry
    }

    # 7. 이전 연결은 목록만 알린다. 삭제는 직원이 승인한 이름만 한다.
    foreach ($name in $RemoveConnections) {
        $found = $false
        foreach ($c in $wb.Connections) { if ($c.Name -eq $name) { $found = $true } }
        if ($found) { $wb.Connections.Item($name).Delete(); $result.removed += $name }
        else { $result.notes += "삭제할 연결 없음: $name" }
    }
    $result.old_connections = @(Get-OldConnections $wb)

    if (Test-Path -LiteralPath $Workbook) { $wb.Save() }
    else { $wb.SaveAs($Workbook, $(if ($Workbook -match '\.xlsm$') { 52 } else { 51 })) }
    $result.stage = 'done'
    $result.ok = ($code -eq 0)
} catch {
    $result.error = $_.Exception.Message
    $code = 3
} finally {
    if ($wb) {
        try { $wb.Close($false) } catch { $result.notes += "파일 닫기 실패: $($_.Exception.Message)" }
    }
    if ($excel.Workbooks.Count -eq 0) {
        $excel.Quit()
    } else {
        # 작업 중 직원이 연 문서가 이 엑셀로 들어왔다. 닫지 않고 보이게 남긴다.
        $excel.Visible = $true
        $result.notes += '작업 중 다른 문서가 이 엑셀에 열려 종료하지 않고 화면에 남김'
    }
    [Runtime.InteropServices.Marshal]::ReleaseComObject($excel) | Out-Null
}
Write-Result $code
