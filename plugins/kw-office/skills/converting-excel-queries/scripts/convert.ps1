# 원본 엑셀의 사본에 조회 매크로를 넣고(install), 시험 사본에서 실행해 보고(test), 확인이 끝난 DB 연결을 삭제한다(unlink).
# 무엇을 넣을지는 정하지 않는다. 클로드가 쓴 계획(plan.json)과 매크로 파일을 정해진 순서와 안전 장치로 처리할 뿐이다.
#
# 원본은 켜지 않는다. 모든 작업은 임시 사본에서 하고, 성공했을 때만 전환본을 바꾼다.
#
#   convert.ps1 -Action check                                      보안 설정의 지금 값을 보인다
#   convert.ps1 -Action install -Plan plan.json [-AllowVbaAccess]  전환본에 매크로 · 자동 조회 · 버튼을 넣는다
#   convert.ps1 -Action test    -Plan plan.json -TestCopy <경로> [-Tests 'a|b'] [-Replies <폴더>] [-TestSeconds 300]
#                                                                  전환본의 사본에서 조건을 바꾸고 매크로를 실행한다. 이름을 적으면 그 시험만 한다
#                                                                  Replies 를 적으면 쿼리를 DBGateway 에 요청하지 않고 그 폴더에 저장한 응답(save_reply.py)을 쓴다
#                                                                  값을 넣고 확인까지 마친 표를 계획 폴더의 written-tables.json 에 적는다
#                                                                  시험 하나가 TestSeconds 초를 넘기면 작업용 엑셀을 끝내고, 시험이 하나라도 실패하면 남은 시험은 하지 않는다
#   convert.ps1 -Action unlink  -Plan plan.json -Connections 'a|b' 전환본에서 이름으로 고른 연결을 삭제한다. 값은 남는다. 이름은 | 로 구분한다
#                                                                  시험에서 값을 넣어 보지 않은 표가 있으면 삭제하지 않는다
#
# 종료 코드: 0 성공 · 2 시작하기 전에 멈춤 · 3 작업 중 실패(전환본은 그대로) · 4 시험 매크로에 오류 있음 · 5 보안 설정을 켜도 되는지 승인 필요
#            6 보안 설정을 원래 값으로 되돌리지 못함
param(
    [Parameter(Mandatory)] [ValidateSet('check', 'install', 'test', 'unlink')] [string]$Action,
    [string]$Plan,
    [string]$TestCopy,
    [string]$Tests,
    [string]$Replies,
    [string]$Connections,
    [switch]$AllowVbaAccess,
    [ValidateRange(10, 3600)] [int]$TestSeconds = 300
)

$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [Text.Encoding]::UTF8

$CommonModule = Join-Path (Split-Path -Parent $PSScriptRoot) 'assets\DBGatewayCommon.bas'
# 엑셀 2016 부터 Microsoft 365 까지 모두 16.0 을 쓴다.
$SecurityKey = 'HKCU:\Software\Microsoft\Office\16.0\Excel\Security'
$BlockStart = "' [DBGateway 자동 조회 시작]"
$BlockEnd = "' [DBGateway 자동 조회 끝]"

$result = [ordered]@{ ok = $false; action = $Action; output = $null; excel_pid = $null; vba_access_before = $null; vba_access_after = $null; done = @(); tests = @(); tables_not_tested = @(); connections_left = @(); notes = @() }

function Write-Result([int]$code) {
    if ($Plan) {
        $path = Join-Path (Split-Path -Parent $Plan) "result-$Action.json"
        $result | ConvertTo-Json -Depth 6 | Set-Content -Encoding UTF8 -LiteralPath $path
        Write-Output "결과: $path"
    }
    if ($result.error) { Write-Output "오류: $($result.error)" }
    foreach ($n in $result.notes) { Write-Output "알림: $n" }
    exit $code
}
function Stop-Before([string]$message, [int]$code = 2) { $result.error = $message; Write-Result $code }

function Get-VbaAccess { (Get-ItemProperty -LiteralPath $SecurityKey -ErrorAction SilentlyContinue).AccessVBOM }

function Read-Text([string]$path) { (Get-Content -Raw -Encoding UTF8 -LiteralPath $path) -replace "`r?`n", "`r`n" }

# 매크로 파일을 엑셀에 넣기 전에 확인한다. 문제가 있으면 이유를 돌려준다.
function Test-Code([string]$name, [string]$text) {
    if ($text -match 'kwam_') { return "${name}: 접근 키로 보이는 글자가 있음. 키는 환경 변수에서만 읽음" }
    if ($text -match '(?i)\bPWD\s*=|Password\s*=|ADODB\.Connection|OraOLEDB') { return "${name}: DB 직접 접속 코드가 있음" }
    foreach ($line in $text -split "`r`n") {
        if ($line -match '(?i)^\s*''') { continue }
        # 시험은 엑셀을 화면에 보이지 않게 켜고 실행한다. 이때 창이 뜨면 누를 수 없어 시험이 끝나지 않는다.
        if ($line -match '(?i)\b(MsgBox|InputBox)\b' -and $line -notmatch '(?i)Application\.Visible') { return "${name}: 알림 창은 'If Application.Visible Then MsgBox ...' 처럼 한 줄로 적음: $($line.Trim())" }
    }
    return $null
}

function Read-Plan {
    if (-not $Plan) { Stop-Before '-Plan 없음' }
    $script:Plan = [IO.Path]::GetFullPath($Plan)
    if (-not (Test-Path -LiteralPath $Plan)) { Stop-Before "계획 파일 없음: $Plan" }
    try { $p = Get-Content -Raw -Encoding UTF8 -LiteralPath $Plan | ConvertFrom-Json } catch { Stop-Before "계획 파일 형식 오류: $($_.Exception.Message)" }
    foreach ($k in 'source', 'output') { if (-not $p.$k) { Stop-Before "계획에 $k 없음" } }
    foreach ($k in 'modules', 'sheet_events', 'buttons', 'tests', 'tables') { if (-not $p.$k) { $p | Add-Member $k @() -Force } }
    $p.source = [IO.Path]::GetFullPath($p.source); $p.output = [IO.Path]::GetFullPath($p.output)
    if ($p.source -eq $p.output) { Stop-Before '원본과 전환본 경로가 같음' }
    if ($p.output -notmatch '\.xlsm$') { Stop-Before '전환본 이름은 .xlsm 으로 끝나야 함' }
    if (-not (Test-Path -LiteralPath $p.source)) { Stop-Before "원본 없음: $($p.source)" }
    $base = Split-Path -Parent $Plan
    foreach ($item in @($p.modules) + @($p.sheet_events)) {
        $f = Join-Path $base $item.file
        if (-not (Test-Path -LiteralPath $f)) { Stop-Before "매크로 파일 없음: $f" }
        $text = Read-Text $f
        $problem = Test-Code $item.file $text
        if ($problem) { Stop-Before $problem }
        $item | Add-Member code $text -Force
    }
    foreach ($m in $p.modules) { if ($m.name -notmatch '^[A-Za-z]\w{0,30}$' -or $m.name -eq 'DBGatewayCommon') { Stop-Before "모듈 이름으로 쓸 수 없음: $($m.name). 영문으로 시작하는 31자 이내" } }
    return $p
}

# 시험에서 값을 넣고 확인까지 마친 표의 이름. 매크로를 다시 넣으면 처음부터 다시 시험한다.
function Get-WrittenPath { Join-Path (Split-Path -Parent $Plan) 'written-tables.json' }
function Get-WrittenTables {
    $path = Get-WrittenPath
    if (-not (Test-Path -LiteralPath $path)) { return @() }
    @((Get-Content -Raw -Encoding UTF8 -LiteralPath $path | ConvertFrom-Json).tables)
}
function Add-WrittenTables([string]$joined) {
    $all = @(@(Get-WrittenTables) + @($joined -split '\|') | Where-Object { $_ } | Select-Object -Unique)
    @{ tables = $all } | ConvertTo-Json | Set-Content -Encoding UTF8 -LiteralPath (Get-WrittenPath)
}
function Get-TablesNotTested($p) {
    $have = @(Get-WrittenTables)
    @($p.tables | Where-Object { $have -notcontains $_ })
}

function Test-FileInUse([string]$path) {
    if (-not (Test-Path -LiteralPath $path)) { return $false }
    if (Test-Path -LiteralPath (Join-Path (Split-Path -Parent $path) ('~$' + (Split-Path -Leaf $path)))) { return $true }
    try { $s = [IO.File]::Open($path, 'Open', 'ReadWrite', 'None'); $s.Close(); return $false } catch { return $true }
}

# 켤 때 새로 고치는 연결은 사본을 켜는 순간 DB 를 조회하거나 접속 창을 띄운다. 켜기 전에 사본에서 끄고 이름을 돌려준다.
function Disable-RefreshOnOpen([string]$path) {
    Add-Type -AssemblyName System.IO.Compression, System.IO.Compression.FileSystem
    $names = @()
    $zip = [IO.Compression.ZipFile]::Open($path, 'Update')
    try {
        foreach ($entry in @($zip.Entries | Where-Object { $_.FullName -eq 'xl/connections.xml' -or $_.FullName -like 'xl/queryTables/*.xml' })) {
            $doc = New-Object Xml.XmlDocument
            $doc.PreserveWhitespace = $true
            $s = $entry.Open(); $doc.Load($s); $s.Close()
            $changed = $false
            foreach ($node in @($doc.SelectNodes('//*[@refreshOnLoad="1" or @refreshOnLoad="true"]'))) {
                if ($node.LocalName -eq 'connection') { $names += $node.GetAttribute('name') }
                $node.SetAttribute('refreshOnLoad', '0'); $changed = $true
            }
            if ($changed) { $s = $entry.Open(); $s.SetLength(0); $doc.Save($s); $s.Close() }
        }
    } finally { $zip.Dispose() }
    return , $names
}

function Get-OdbcConnections($wb) { @($wb.Connections | Where-Object { $_.Type -eq 2 }) }

# 조회 결과 표와 값은 남기고 연결만 삭제한다.
function Remove-DbConnection($wb, [string]$name) {
    foreach ($ws in $wb.Worksheets) {
        foreach ($lo in @($ws.ListObjects)) {
            $qt = $null
            try { $qt = $lo.QueryTable } catch { }
            if ($qt -and $qt.WorkbookConnection.Name -eq $name) { $lo.Unlink() }
        }
        foreach ($qt in @($ws.QueryTables)) { if ($qt.WorkbookConnection.Name -eq $name) { $qt.Delete() } }
    }
    $left = @($wb.Connections | Where-Object { $_.Name -eq $name })
    if ($left.Count) { $left[0].Delete() }
}

function Set-Module($project, [string]$name, [string]$text) {
    foreach ($c in @($project.VBComponents)) { if ($c.Name -eq $name) { $project.VBComponents.Remove($c) } }
    $c = $project.VBComponents.Add(1)
    $c.Name = $name
    if ($c.CodeModule.CountOfLines) { $c.CodeModule.DeleteLines(1, $c.CodeModule.CountOfLines) }
    # 파일이 아니라 글자로 넣어야 한글이 깨지지 않는다.
    $c.CodeModule.AddFromString(($text -replace '(?m)^Attribute .*\r\n', ''))
}

function Set-SheetEvent($wb, $project, [string]$sheet, [string]$text) {
    $ws = @($wb.Worksheets | Where-Object { $_.Name -eq $sheet })[0]
    if (-not $ws) { throw "시트 없음: $sheet" }
    # 매크로가 이미 든 파일을 다시 열면 시트 코드 영역의 Properties 가 비어 있을 수 있어 코드 이름으로 찾는다.
    $c = $null
    if ($ws.CodeName) { $c = @($project.VBComponents | Where-Object { $_.Name -eq $ws.CodeName })[0] }
    if (-not $c) { $c = @($project.VBComponents | Where-Object { $_.Type -eq 100 -and $_.Properties -and $_.Properties.Item('Name').Value -eq $sheet })[0] }
    if (-not $c) { throw "시트 $sheet 의 코드 영역을 찾지 못함" }
    $code = $c.CodeModule
    $old = if ($code.CountOfLines) { $code.Lines(1, $code.CountOfLines) } else { '' }
    $kept = [regex]::Replace($old, "(?s)$([regex]::Escape($BlockStart)).*?$([regex]::Escape($BlockEnd))(\r\n)?", '')
    foreach ($m in [regex]::Matches($text, '(?im)^\s*(?:Private |Public )?Sub (\w+)')) {
        if ($kept -match "(?im)^\s*(?:Private |Public )?Sub $($m.Groups[1].Value)\b") { throw "시트 $sheet 에 $($m.Groups[1].Value) 매크로가 이미 있음. 원래 코드와 합치는 방법을 정해야 함" }
    }
    if ($code.CountOfLines) { $code.DeleteLines(1, $code.CountOfLines) }
    $code.AddFromString($kept.TrimEnd() + "`r`n" + $BlockStart + "`r`n" + $text.TrimEnd() + "`r`n" + $BlockEnd + "`r`n")
}

function Set-Button($wb, $b) {
    $ws = $wb.Worksheets.Item($b.sheet)
    foreach ($s in @($ws.Shapes)) { if ($s.Name -eq $b.name) { $s.Delete() } }
    $at = $ws.Range($b.cell)
    $w = 120; $h = 26
    if ($b.width) { $w = [double]$b.width }
    if ($b.height) { $h = [double]$b.height }
    $button = $ws.Buttons().Add($at.Left + 2, $at.Top + 2, $w, $h)
    $button.Name = $b.name; $button.Caption = $b.caption; $button.OnAction = $b.macro
}

# 작업용 엑셀이 끝나면 $true 를 돌려준다.
function Wait-ExcelExit([int]$id, [int]$seconds) {
    try { Wait-Process -Id $id -Timeout $seconds -ErrorAction Stop; return $true } catch { return -not (Get-Process -Id $id -ErrorAction SilentlyContinue) }
}

# 시험 매크로에 처리하지 않은 오류가 있으면 보이지 않는 엑셀에 오류 창이 떠서 Run 이 돌아오지 않는다.
# 그래서 시험마다 감시 프로그램을 따로 띄워, 시간이 지나면 그 창의 글자를 남기고 작업용 엑셀을 끝낸다.
$WatchdogScript = @'
param([int]$Id, [int]$Seconds, [string]$Out)
Start-Sleep -Seconds $Seconds
Add-Type @"
using System; using System.Text; using System.Runtime.InteropServices; using System.Collections.Generic;
public static class ExcelDialog {
    public delegate bool Walk(IntPtr h, IntPtr l);
    [DllImport("user32.dll")] static extern bool EnumWindows(Walk w, IntPtr l);
    [DllImport("user32.dll")] static extern bool EnumChildWindows(IntPtr p, Walk w, IntPtr l);
    [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr h, out uint id);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetWindowText(IntPtr h, StringBuilder s, int n);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetClassName(IntPtr h, StringBuilder s, int n);
    public static List<string> Read(uint target) {
        var found = new List<string>();
        EnumWindows((h, l) => {
            uint id; GetWindowThreadProcessId(h, out id);
            var c = new StringBuilder(64); GetClassName(h, c, 64);
            if (id == target && c.ToString() == "#32770") {
                EnumChildWindows(h, (k, l2) => {
                    var kc = new StringBuilder(64); GetClassName(k, kc, 64);
                    var t = new StringBuilder(2048); GetWindowText(k, t, 2048);
                    if (kc.ToString() == "Static" && t.Length > 0) found.Add(t.ToString().Replace("\r", " ").Replace("\n", " "));
                    return true;
                }, IntPtr.Zero);
            }
            return true;
        }, IntPtr.Zero);
        return found;
    }
}
"@
$text = ([ExcelDialog]::Read([uint32]$Id) -join ' / ')
if (-not $text) { $text = '뜬 창 없음' }
Set-Content -Encoding UTF8 -LiteralPath $Out -Value $text
Stop-Process -Id $Id -Force -ErrorAction SilentlyContinue
'@

function Start-Watchdog([int]$excelId, [string]$out) {
    $path = Join-Path $work 'watchdog.ps1'
    if (-not (Test-Path -LiteralPath $path)) { Set-Content -Encoding UTF8 -LiteralPath $path -Value $WatchdogScript }
    Start-Process powershell -WindowStyle Hidden -PassThru -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$path`"", '-Id', $excelId, '-Seconds', $TestSeconds, '-Out', "`"$out`"")
}

function Invoke-Tests($excel, $wb, $tests, [int]$excelId) {
    $all = @($tests)
    if ($Replies) { [void]$excel.Run("'$($wb.Name)'!DBGatewayUseReplies", $Replies) }
    for ($i = 0; $i -lt $all.Count; $i++) {
        $t = $all[$i]
        $entry = [ordered]@{ name = $t.name; ok = $true; error = $null; seconds = $null; status = $null }
        $timedOut = Join-Path $work "timeout-$i.txt"
        $watch = [Diagnostics.Stopwatch]::StartNew()
        $dog = Start-Watchdog $excelId $timedOut
        try {
            $excel.StatusBar = $false
            foreach ($s in @($t.set)) {
                if (-not $s) { continue }
                $v = $s.value
                if ($v -is [int] -or $v -is [long] -or $v -is [decimal]) { $v = [double]$v }
                $wb.Worksheets.Item($s.sheet).Range($s.cell).Value2 = $v
            }
            if ($t.run) { [void]$excel.Run("'$($wb.Name)'!$($t.run)") }
            $excel.CalculateUntilAsyncQueriesDone()
        } catch { $entry.ok = $false; $entry.error = $_.Exception.Message }
        finally { if (-not $dog.HasExited) { Stop-Process -Id $dog.Id -Force -ErrorAction SilentlyContinue } }
        $entry.seconds = [Math]::Round($watch.Elapsed.TotalSeconds, 1)
        if (Test-Path -LiteralPath $timedOut) {
            $script:excelGone = $true
            $entry.ok = $false
            $entry.error = "${TestSeconds}초 안에 끝나지 않아 작업용 엑셀을 끝냄. 엑셀에 뜬 창: $((Get-Content -Raw -Encoding UTF8 -LiteralPath $timedOut).Trim())"
        } else {
            $status = if ($excel.StatusBar -is [string] -and $excel.StatusBar -ne 'FALSE') { $excel.StatusBar } else { '' }
            $entry.status = $status
            # 자동 조회와 버튼 매크로는 실패를 상태 표시줄에 '조회 실패' 로 적는다. 잘못된 조건을 넣은 시험은 실패해야 통과다.
            $failed = $status -like '조회 실패*'
            if ($entry.ok -and $failed -ne [bool]$t.expect_failure) { $entry.ok = $false; $entry.error = if ($failed) { $status } else { '실패해야 하는 조건인데 조회됨' } }
        }
        if ($entry.ok) { Add-WrittenTables ([string]$excel.Run("'$($wb.Name)'!DBGatewayWritten", 0)) }
        $result.tests += $entry
        Write-Output "시험 $($t.name): $(if ($entry.ok) { '통과' } else { '실패. ' + $entry.error }) $($entry.seconds)초 $($entry.status)"
        # 시험은 같은 파일에서 이어지므로 앞 시험이 실패하면 뒤 시험의 결과를 믿을 수 없다.
        # 시험용 주소로 바꾸는 시험이 실패한 채 계속하면 실제 DBGateway 로 요청이 갈 수도 있다.
        if (-not $entry.ok) {
            $rest = @($all | Select-Object -Skip ($i + 1) | ForEach-Object { $_.name })
            if ($rest.Count) { $result.notes += "앞 시험이 실패해 남은 시험을 하지 않음: $($rest -join ', ')" }
            break
        }
    }
}

if ($Action -eq 'check') {
    $v = Get-VbaAccess
    Write-Output "VBA 프로젝트 개체 모델에 안전하게 액세스: $(if ($v -eq 1) { '켜짐' } else { '꺼짐' })"
    Write-Output "켜진 엑셀: $(@(Get-Process EXCEL -ErrorAction SilentlyContinue).Count)개"
    exit 0
}

# 1. 엑셀을 켜기 전에 계획과 파일을 확인한다.
$p = Read-Plan
$result.output = $p.output
if ($Action -ne 'install' -and -not (Test-Path -LiteralPath $p.output)) { Stop-Before "전환본 없음: $($p.output). install 을 먼저 실행" }
if (Test-FileInUse $p.output) { Stop-Before "전환본이 켜져 있음: $($p.output). 그 파일을 닫은 뒤 다시 실행" }
if ($Action -eq 'test') {
    if (-not $TestCopy -or $TestCopy -notmatch '\.xlsm$') { Stop-Before '-TestCopy 에 .xlsm 경로를 적음' }
    $TestCopy = [IO.Path]::GetFullPath($TestCopy)
    if (@($p.source, $p.output) -contains $TestCopy) { Stop-Before '시험 사본 경로가 원본이나 전환본과 같음' }
    if (Test-FileInUse $TestCopy) { Stop-Before "시험 사본이 켜져 있음: $TestCopy" }
    if ($Tests) {
        $wanted = @($Tests -split '\|' | ForEach-Object Trim)
        $p.tests = @($p.tests | Where-Object { $wanted -contains $_.name })
        if ($p.tests.Count -ne $wanted.Count) { Stop-Before "계획의 tests 에서 이름을 찾지 못함: $Tests" }
    }
    if (-not @($p.tests).Count) { Stop-Before '계획에 tests 없음' }
    if ($Replies) {
        $Replies = [IO.Path]::GetFullPath($Replies)
        if (-not (Test-Path -LiteralPath $Replies -PathType Container)) { Stop-Before "저장한 응답 폴더 없음: $Replies" }
    }
}
if (@($p.modules).Count -and -not @($p.tables).Count) { Stop-Before '계획에 tables 없음. 매크로가 값을 넣는 표의 이름을 모두 적음. 표가 없으면 시트!첫 칸(예: 결과!A2)을 적음' }
$names = @($Connections -split '\|' | ForEach-Object Trim | Where-Object { $_ })
if ($Action -eq 'unlink' -and -not $names.Count) { Stop-Before '-Connections 에 삭제할 연결 이름을 적음' }
if ($Action -eq 'unlink') {
    $result.tables_not_tested = @(Get-TablesNotTested $p)
    if ($result.tables_not_tested.Count) { Stop-Before "시험에서 값을 넣어 보지 않은 표가 있어 연결을 삭제하지 않음: $($result.tables_not_tested -join ', '). test 로 이 표에 값을 넣은 뒤 다시 실행" }
}

$hadKey = Test-Path -LiteralPath $SecurityKey
$oldAccess = Get-VbaAccess
$result.vba_access_before = $oldAccess
$needAccess = $Action -eq 'install' -and $oldAccess -ne 1
if ($needAccess -and -not $AllowVbaAccess) { Stop-Before "매크로를 넣으려면 엑셀 보안 설정 'VBA 프로젝트 개체 모델에 안전하게 액세스'를 잠시 켜야 함. 사용자에게 승인받은 뒤 -AllowVbaAccess 를 붙여 다시 실행. 끝나면 원래 값으로 되돌림" 5 }

$first = -not (Test-Path -LiteralPath $p.output)
$from = if ($first) { $p.source } else { $p.output }
$work = Join-Path ([IO.Path]::GetTempPath()) ("excel-convert-" + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory $work | Out-Null
$temp = Join-Path $work ('work' + [IO.Path]::GetExtension($from))
$saved = Join-Path $work 'saved.xlsm'

$code = 0; $excel = $null; $wb = $null; $ours = @()
try {
    Copy-Item -LiteralPath $from -Destination $temp
    Set-ItemProperty -LiteralPath $temp IsReadOnly $false
    $onOpen = Disable-RefreshOnOpen $temp

    # 2. 설정은 엑셀을 켜기 전에 바꿔야 적용된다.
    if ($needAccess) {
        if (-not $hadKey) { New-Item $SecurityKey -Force | Out-Null }
        Set-ItemProperty -LiteralPath $SecurityKey AccessVBOM 1 -Type DWord
    }

    # 3. 새로 켠 엑셀인지 확인한다. 이미 켜진 엑셀에 붙으면 끝낼 때 사용자의 문서까지 닫는다.
    $before = @(Get-Process EXCEL -ErrorAction SilentlyContinue | ForEach-Object Id)
    $excel = New-Object -ComObject Excel.Application
    $ours = @(Get-Process EXCEL -ErrorAction SilentlyContinue | ForEach-Object Id | Where-Object { $before -notcontains $_ })
    if ($ours.Count -ne 1 -or $excel.Workbooks.Count -ne 0) {
        [void][Runtime.InteropServices.Marshal]::ReleaseComObject($excel); $excel = $null; $ours = @()
        throw '새 엑셀을 켜지 못하고 이미 켜진 엑셀에 붙음. 엑셀을 모두 닫은 뒤 다시 실행'
    }
    $result.excel_pid = $ours[0]
    Write-Output "작업용 엑셀의 프로그램 번호: $($ours[0])"
    $excel.Visible = $false; $excel.DisplayAlerts = $false; $excel.AskToUpdateLinks = $false
    $excel.AutomationSecurity = $(if ($Action -eq 'test') { 1 } else { 3 })   # 1 매크로 허용, 3 매크로 끔
    $excel.EnableEvents = $false   # 파일을 켤 때 실행되는 매크로를 막는다
    $wb = $excel.Workbooks.Open($temp, 0, $false)

    if ($Action -eq 'install') {
        if ($first) { $wb.SaveAs($saved, 52) }
        try { $project = $wb.VBProject; $locked = $project.Protection -eq 1 } catch { throw "매크로 프로젝트에 접근하지 못함. 회사 정책으로 막혀 있을 수 있음: $($_.Exception.Message)" }
        if ($locked) { throw '매크로 프로젝트가 암호로 잠겨 있음' }
        Set-Module $project 'DBGatewayCommon' (Read-Text $CommonModule)
        foreach ($m in $p.modules) { Set-Module $project $m.name $m.code; $result.done += "모듈 $($m.name)" }
        foreach ($e in $p.sheet_events) { Set-SheetEvent $wb $project $e.sheet $e.code; $result.done += "자동 조회 $($e.sheet)" }
        foreach ($b in $p.buttons) { Set-Button $wb $b; $result.done += "버튼 $($b.caption)" }
    } elseif ($Action -eq 'unlink') {
        $have = @(Get-OdbcConnections $wb | ForEach-Object Name)
        $unknown = @($names | Where-Object { $have -notcontains $_ })
        if ($unknown.Count) { throw "전환본에 없는 연결: $($unknown -join ', '). 있는 연결: $($have -join ', ')" }
        foreach ($n in $names) { Remove-DbConnection $wb $n; $result.done += "연결 삭제 $n" }
    } else {
        # 조건 칸을 바꾸면 남은 연결이 DB 를 조회하므로 시험 사본에서는 모두 삭제한다.
        foreach ($n in @(Get-OdbcConnections $wb | ForEach-Object Name)) { Remove-DbConnection $wb $n }
        $excel.EnableEvents = $true
        Invoke-Tests $excel $wb $p.tests $ours[0]
        if (@($result.tests | Where-Object { -not $_.ok }).Count) { $code = 4 }
        $result.tables_not_tested = @(Get-TablesNotTested $p)
        if ($result.tables_not_tested.Count) { $result.notes += "아직 시험에서 값을 넣어 보지 않은 표: $($result.tables_not_tested -join ', ')" }
    }

    if ($script:excelGone) {
        # 감시 프로그램이 작업용 엑셀을 끝냈다. 시험 사본은 만들지 않는다.
        $wb = $null
        $result.notes += '작업용 엑셀을 끝내서 시험 사본을 만들지 않음'
    } else {
        # 4. 아직 남은 연결은 원래대로 켤 때 새로 고치게 되돌린다.
        $result.connections_left = @(Get-OdbcConnections $wb | ForEach-Object Name)
        foreach ($c in Get-OdbcConnections $wb) { if ($onOpen -contains $c.Name) { $c.ODBCConnection.RefreshOnFileOpen = $true } }
        $wb.Save()
        $file = $wb.FullName
        $wb.Close($false); $wb = $null
        $target = if ($Action -eq 'test') { $TestCopy } else { $p.output }
        Copy-Item -LiteralPath $file -Destination $target -Force
        if ($Action -eq 'install') { Remove-Item -LiteralPath (Get-WrittenPath) -ErrorAction SilentlyContinue }
    }
    $result.ok = ($code -eq 0)
} catch {
    $result.error = "$($_.Exception.Message) (convert.ps1 $($_.InvocationInfo.ScriptLineNumber)행)"
    $code = 3
} finally {
    if ($wb) { try { $wb.Close($false) } catch { $result.notes += "작업 파일 닫기 실패: $($_.Exception.Message)" } }
    $quit = $false
    if ($excel) {
        try {
            if ($excel.Workbooks.Count -eq 0) { $excel.Quit(); $quit = $true }
            else { $excel.Visible = $true; $result.notes += '작업 중 다른 문서가 이 엑셀에 켜져 종료하지 않고 화면에 남김' }
        } catch { $quit = $true }   # 작업용 엑셀이 이미 끝났다
        try { [void][Runtime.InteropServices.Marshal]::ReleaseComObject($excel) } catch { }
    }
    $project = $null; $excel = $null; [GC]::Collect(); [GC]::WaitForPendingFinalizers()
    # 5. 엑셀이 완전히 끝난 뒤에 설정을 되돌린다. 켜진 동안 되돌리면 엑셀이 끝나면서 켠 값을 다시 쓴다.
    #    매크로 프로젝트를 다룬 엑셀은 이 스크립트가 끝날 때까지 스스로 끝나지 않는 일이 흔하다(2분 기다려도 끝나지 않았다).
    #    작업 파일은 이미 저장해 닫았거나 버릴 임시 사본이므로, 잠시 기다린 뒤 이 스크립트가 켠 엑셀만 끝낸다.
    $exited = $ours.Count -eq 0
    if ($quit -and $ours.Count) {
        $exited = Wait-ExcelExit $ours[0] 15
        if (-not $exited) {
            Stop-Process -Id $ours[0] -Force -ErrorAction SilentlyContinue
            $exited = Wait-ExcelExit $ours[0] 10
        }
        if (-not $exited) { $result.notes += "작업용 엑셀(프로그램 번호 $($ours[0]))을 끝내지 못함" }
    }
    if ($needAccess) {
        if ($null -eq $oldAccess) { Remove-ItemProperty -LiteralPath $SecurityKey AccessVBOM -ErrorAction SilentlyContinue } else { Set-ItemProperty -LiteralPath $SecurityKey AccessVBOM $oldAccess }
        if (-not $hadKey) { Remove-Item -LiteralPath $SecurityKey -ErrorAction SilentlyContinue }
        Start-Sleep -Seconds 2
    }
    $result.vba_access_after = Get-VbaAccess
    if ($result.vba_access_after -ne $oldAccess -or ($needAccess -and -not $exited)) {
        $restoreError = "보안 설정 'VBA 프로젝트 개체 모델에 안전하게 액세스'를 원래 값으로 되돌리지 못했을 수 있음. 전: [$oldAccess] 지금: [$($result.vba_access_after)]. 작업용 엑셀 종료: $exited"
        $result.error = (@($result.error, $restoreError) | Where-Object { $_ }) -join ' / '
        $result.ok = $false
        $code = 6
    }
    Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue
}
Write-Result $code
