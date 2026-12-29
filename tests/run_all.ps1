#Requires -Version 7.0
# 전체 검사 실행(재건축 계획 2026-12-16 단위 7b). 플러그인별 검사 실행 파일과 저장소 검사를 차례로 실행하고 결과를 모은다.
#   pwsh -NoProfile -ExecutionPolicy Bypass -File .\tests\run_all.ps1 [-Quick] [-Suites repo,build] [-ReportDir <폴더>]
#
# 실행하는 검사(각각 새 pwsh 프로그램, 제한 시간 -SuiteTimeoutMin 분):
#   repo            tests/test_repo.ps1          저장소 전체(단위 7b 기준 1~6·8·10~13)
#   control_tower   tests/test_control_tower.ps1 -ReportDir   컨트롤 타워. 보조 파일 tests/control_tower/ 의 test_history_guard.py, test_git_config.ps1,
#                                                test_migration.ps1, test_unit7a.ps1(test_migration_real.ps1·unit7a_guards.py 포함)을 실행해야 한다
#   plugin_updates  tests/test_plugin_updates.ps1
#   office          tests/test_office.ps1
#   data            tests/test_data.ps1
#   build           tests/test_build.ps1 -HotfixOut -ReportDir  kw-build. 보조 파일 tests/build/save/run.ps1 을 실행해야 한다
# 실행하지 않는 검사: tests/test_real_claude.ps1(실제 claude, -Run 과 승인이 필요), 각 검사의 -RealClaude·-RegistrySelfcheck 항목.
#
# 이 파일이 직접 확인하는 항목(단위 7b 기준 번호):
#   7  엑셀 두 결함: check_excel_template.py 19건 결과가 -ReportDir\excel-hotfix-check.txt 에 이번 실행으로 저장되고 모두 통과
#   8  기본 실행에서 실제 claude 를 실행하지 않음(아래 가짜 claude 의 호출 기록 0), 레지스트리 쓰기 시도 0(아래 차단 기록 0, HKCU\Environment
#      값 그대로), 컨트롤 타워·kw-build 실행 파일이 보조 파일을 실행함(출력에서 보조 파일의 결과 확인, test_migration 연결 포함),
#      실제 claude 항목은 기본 실행에서 「확인하지 못함」으로 출력, 옮긴·버린 항목 목록(tests/moved_items.json) 출력
#   9  검사 임시 폴더 잔류 0: 검사 프로그램의 임시 폴더(TEMP·TMP)를 이 실행 전용 폴더로 바꾸고 끝에 비어 있는지 본다. 시스템 임시 폴더도
#      실행 전후 목록을 비교한다(tmp*·kw*·manifest-selfcheck-*·code-flow-*·kiwoom-issue-*)
#   14 리더 작업 공간·원본 저장소 git status 가 비어 있음, 실제 사용자 설정 파일 수정 시각 그대로
#
# 검사 프로그램의 환경:
#   - PATH 맨 앞에 가짜 claude(claude.cmd·claude.ps1, 호출을 기록하고 97 로 끝남)를 두고, 실제 claude 가 있는 폴더를 PATH 에서 뺀다.
#   - 파이썬은 tests/repo/regguard/sitecustomize.py 를 먼저 불러와 winreg 쓰기를 차단·기록한다(PYTHONPATH 맨 앞).
#   - TEMP·TMP 는 이 실행 전용 폴더다. 끝에 지운다.
#
# -Quick      test_repo·test_control_tower·test_build 에 -Quick 을 준다(전환 시험 반복 수 축소, 시간 측정 생략).
# -Suites     실행할 검사 이름(위 표의 왼쪽 이름). 기본 전부.
# -ReportDir  검사가 쓰는 보고서 폴더(timing.md·migration.md·excel-hotfix-check.txt). 기본 리더 작업 공간의 .kdev\report.
#             판정·시험 실행에서는 시스템 임시 폴더 아래 폴더를 준다.
# -LogDir     검사별 전체 출력을 남길 폴더(기본 -ReportDir\run_all).
param(
    [switch]$Quick,
    [string[]]$Suites = @('repo', 'control_tower', 'plugin_updates', 'office', 'data', 'build'),
    [string]$ReportDir = 'D:\projects\kw-plugins\.claude\worktrees\rebuild\.kdev\report',
    [string]$LogDir = '',
    [string]$LeaderRepo = 'D:\projects\kw-plugins\.claude\worktrees\rebuild',
    [string]$OriginRepo = 'D:\projects\kw-plugins',
    [int]$SuiteTimeoutMin = 45
)

Set-StrictMode -Off
$ErrorActionPreference = 'Stop'
$Repo = Split-Path -Parent $PSScriptRoot
$Utf8 = [Text.UTF8Encoding]::new($false)
$savedOutEnc = [Console]::OutputEncoding
[Console]::OutputEncoding = $Utf8
$started = Get-Date
$sw = [Diagnostics.Stopwatch]::StartNew()
$Suites = @($Suites | ForEach-Object { $_ -split ',' } | ForEach-Object { $_.Trim() } | Where-Object { $_ })
$ReportDir = [IO.Path]::GetFullPath($ReportDir)
if (-not $LogDir) { $LogDir = Join-Path $ReportDir 'run_all' }
New-Item -ItemType Directory -Force -Path $ReportDir, $LogDir | Out-Null

$script:Pass = 0; $script:FailList = [Collections.Generic.List[string]]::new()
function Assert($label, $cond, $detail = '') {
    if ($cond) { $script:Pass++; Write-Host "PASS  $label" -ForegroundColor Green }
    else {
        $script:FailList.Add($label); Write-Host "FAIL  $label" -ForegroundColor Red
        if ($detail) { Write-Host ("      " + (($detail -split "`n" | Select-Object -First 20) -join "`n      ")) -ForegroundColor DarkGray }
    }
}

# ── 실행 전 기록 ──
$SysTemp = [IO.Path]::GetFullPath([IO.Path]::GetTempPath())
$TempPatterns = @('tmp*', 'kw*', 'manifest-selfcheck-*', 'code-flow-*', 'kiwoom-issue-*')
function Get-TempEntries { @(foreach ($p in $TempPatterns) { Get-ChildItem -LiteralPath $SysTemp -Filter $p -Force -ErrorAction SilentlyContinue }) | Sort-Object FullName -Unique }
$tempBefore = @{}; foreach ($e in (Get-TempEntries)) { $tempBefore[$e.Name] = $true }
$RealCfg = Join-Path ([Environment]::GetFolderPath('UserProfile')) '.claude'
$realFiles = @('settings.json', 'plugins\installed_plugins.json', 'plugins\known_marketplaces.json') | ForEach-Object { Join-Path $RealCfg $_ }
$realBefore = @{}; foreach ($f in $realFiles) { $realBefore[$f] = if (Test-Path -LiteralPath $f) { (Get-Item -LiteralPath $f).LastWriteTimeUtc.Ticks } else { 0 } }
function Get-RegEnv {
    try { $k = Get-Item -LiteralPath 'HKCU:\Environment'; (($k.GetValueNames() | Sort-Object) | ForEach-Object { "$_=$($k.GetValue($_, $null, 'DoNotExpandEnvironmentNames'))" }) -join "`n" } catch { '' }
}
$regBefore = Get-RegEnv

$Run = Join-Path $SysTemp ('kw-runall-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
$ChildTemp = Join-Path $Run 'temp'
$Shim = Join-Path $Run 'shim'
$ClaudeLog = Join-Path $Run 'claude-calls.log'
$RegLog = Join-Path $Run 'registry-writes.log'
New-Item -ItemType Directory -Force -Path $ChildTemp, $Shim | Out-Null
[IO.File]::WriteAllText((Join-Path $Shim 'claude.cmd'), "@echo off`r`necho %*>>`"$ClaudeLog`"`r`necho run_all: 검사 중 실제 claude 실행 차단 1>&2`r`nexit /b 97`r`n", [Text.Encoding]::Default)
[IO.File]::WriteAllText((Join-Path $Shim 'claude.ps1'), "Add-Content -LiteralPath '$ClaudeLog' -Value (`$args -join ' ') -Encoding utf8`n[Console]::Error.WriteLine('run_all: 검사 중 실제 claude 실행 차단')`nexit 97`n", [Text.UTF8Encoding]::new($true))
$realClaudeDirs = @($env:PATH -split ';' | Where-Object { $d = $_; $d -and @('claude.exe', 'claude.cmd', 'claude.ps1', 'claude.bat', 'claude') | Where-Object { Test-Path -LiteralPath (Join-Path $d $_) -PathType Leaf } })
$ChildPath = (@($Shim) + @($env:PATH -split ';' | Where-Object { $_ -and $realClaudeDirs -notcontains $_ })) -join ';'
$RegGuard = Join-Path $PSScriptRoot 'repo\regguard'

$SuiteTable = [ordered]@{
    repo           = @{ File = 'tests/test_repo.ps1';           Args = @(); Quick = $true }
    control_tower  = @{ File = 'tests/test_control_tower.ps1';  Args = @('-ReportDir', $ReportDir); Quick = $true }
    plugin_updates = @{ File = 'tests/test_plugin_updates.ps1'; Args = @(); Quick = $false }
    office         = @{ File = 'tests/test_office.ps1';         Args = @(); Quick = $false }
    data           = @{ File = 'tests/test_data.ps1';           Args = @(); Quick = $false }
    build          = @{ File = 'tests/test_build.ps1';          Args = @('-HotfixOut', (Join-Path $ReportDir 'excel-hotfix-check.txt'), '-ReportDir', $ReportDir); Quick = $true }
}
$unknown = @($Suites | Where-Object { -not $SuiteTable.Contains($_) })
if ($unknown) { Write-Host "알 수 없는 검사 이름: $($unknown -join ', ') (가능: $(@($SuiteTable.Keys) -join ', '))" -ForegroundColor Red; exit 2 }

function Get-Counts($text) {
    $m = [regex]::Matches($text, 'PASS=(\d+) FAIL=(\d+)'); if ($m.Count) { $l = $m[$m.Count - 1]; return "통과 $($l.Groups[1].Value), 실패 $($l.Groups[2].Value)" }
    $m = [regex]::Match($text, '통과 (\d+) 건, 실패 (\d+) 건'); if ($m.Success) { return "통과 $($m.Groups[1].Value), 실패 $($m.Groups[2].Value)" }
    $m = [regex]::Match($text, '통과 (\d+) 건, 실패 없음'); if ($m.Success) { return "통과 $($m.Groups[1].Value), 실패 0" }
    $m = [regex]::Match($text, '결과: 통과 (\d+), 실패 (\d+)'); if ($m.Success) { return "통과 $($m.Groups[1].Value), 실패 $($m.Groups[2].Value)" }
    return '집계 줄 없음'
}

$results = [ordered]@{}
$outputs = @{}
foreach ($name in $Suites) {
    $s = $SuiteTable[$name]
    $file = Join-Path $Repo ($s.File -replace '/', '\')
    Write-Host ''
    Write-Host "=== $name : $($s.File) ===" -ForegroundColor Cyan
    if (-not (Test-Path -LiteralPath $file)) { $results[$name] = [pscustomobject]@{ Ok = $false; Code = $null; Sec = 0; Counts = '파일 없음' }; Write-Host '파일 없음' -ForegroundColor Red; continue }
    $psi = [Diagnostics.ProcessStartInfo]::new((Get-Process -Id $PID).Path)
    foreach ($a in @('-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'Bypass', '-File', $file) + $s.Args + @(if ($Quick -and $s.Quick) { '-Quick' })) { $psi.ArgumentList.Add($a) }
    $psi.UseShellExecute = $false; $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true; $psi.RedirectStandardInput = $true
    $psi.StandardOutputEncoding = $Utf8; $psi.StandardErrorEncoding = $Utf8; $psi.WorkingDirectory = $Repo
    $psi.Environment['PATH'] = $ChildPath
    $psi.Environment['TEMP'] = $ChildTemp; $psi.Environment['TMP'] = $ChildTemp
    $psi.Environment['PYTHONPATH'] = (@($RegGuard) + @($env:PYTHONPATH | Where-Object { $_ })) -join ';'
    $psi.Environment['KW_RUNALL_REGLOG'] = $RegLog
    $psi.Environment['PYTHONDONTWRITEBYTECODE'] = '1'
    $t0 = $sw.Elapsed.TotalSeconds
    $pr = [Diagnostics.Process]::Start($psi)
    $pr.StandardInput.Close()
    $oTask = $pr.StandardOutput.ReadToEndAsync(); $eTask = $pr.StandardError.ReadToEndAsync()
    $done = $pr.WaitForExit($SuiteTimeoutMin * 60 * 1000)
    if (-not $done) { try { $pr.Kill($true) } catch {}; $pr.WaitForExit(10000) | Out-Null }
    $text = $oTask.Result + $(if ($eTask.Result) { "`n[표준 오류]`n" + $eTask.Result })
    $sec = [Math]::Round($sw.Elapsed.TotalSeconds - $t0, 1)
    [IO.File]::WriteAllText((Join-Path $LogDir "$name.log"), $text, $Utf8)
    $outputs[$name] = $text
    $code = if ($done) { $pr.ExitCode } else { -1 }
    $counts = if ($done) { Get-Counts $text } else { "제한 시간 $SuiteTimeoutMin 분 초과로 중단" }
    $results[$name] = [pscustomobject]@{ Ok = ($done -and $code -eq 0); Code = $code; Sec = $sec; Counts = $counts }
    $fails = @($text -split "`r?`n" | Where-Object { $_ -match '^\s*(FAIL\b|- )' -or $_ -match '^\s+FAIL ' } | Select-Object -First 40)
    $fails | ForEach-Object { Write-Host "  $_" -ForegroundColor DarkYellow }
    Write-Host ("결과: {0} (종료 코드 {1}, {2}초) 전체 출력: {3}" -f $counts, $code, $sec, (Join-Path $LogDir "$name.log"))
}

Write-Host ''
Write-Host '=== run_all 확인 항목 ===' -ForegroundColor Cyan
foreach ($name in $results.Keys) { Assert "검사 $name($($SuiteTable[$name].File)) 통과: $($results[$name].Counts)" $results[$name].Ok }

# 7. 엑셀 두 결함 결과 파일
if ($Suites -contains 'build') {
    $hot = Join-Path $ReportDir 'excel-hotfix-check.txt'
    $ht = if (Test-Path -LiteralPath $hot) { [IO.File]::ReadAllText($hot) } else { '' }
    $fresh = (Test-Path -LiteralPath $hot) -and (Get-Item -LiteralPath $hot).LastWriteTime -ge $started
    $hp = ([regex]::Matches($ht, '(?m)^PASS  ')).Count; $hf = ([regex]::Matches($ht, '(?m)^FAIL  ')).Count
    Assert "7. 엑셀 두 결함 check_excel_template.py 19건 결과를 이번 실행에서 $hot 에 저장했고 모두 통과(PASS $hp, FAIL $hf)" ($fresh -and $hp -eq 19 -and $hf -eq 0)
}

# 8. 실제 claude·레지스트리 쓰기, 보조 파일 연결
$claudeCalls = @(if (Test-Path -LiteralPath $ClaudeLog) { Get-Content -LiteralPath $ClaudeLog -Encoding utf8 | Where-Object { $_.Trim() } })
Assert "8. 기본 실행에서 실제 claude 를 실행하지 않음(가짜 claude 호출 $($claudeCalls.Count)회)" ($claudeCalls.Count -eq 0) (($claudeCalls | Select-Object -First 10) -join "`n")
$regWrites = @(if (Test-Path -LiteralPath $RegLog) { Get-Content -LiteralPath $RegLog -Encoding utf8 | Where-Object { $_.Trim() } })
$regAfter = Get-RegEnv
Assert "8. 기본 실행에서 레지스트리 쓰기 시도가 없고(차단 기록 $($regWrites.Count)건) HKCU\Environment 값이 그대로" ($regWrites.Count -eq 0 -and $regAfter -eq $regBefore) (($regWrites | Select-Object -First 10) -join "`n")
foreach ($rn in @('office', 'control_tower')) {
    if ($outputs.ContainsKey($rn)) { Assert "8. $rn 검사가 실제 claude 항목을 기본 실행에서 「확인하지 못함」으로 출력" ($outputs[$rn] -match '확인하지 못함[^\r\n]*(claude|RealClaude)|(claude|RealClaude)[^\r\n]*확인하지 못함') }
}
if ($outputs.ContainsKey('data')) { Assert '8. data 검사가 레지스트리 자체 점검(--selfcheck) 항목을 기본 실행에서 「확인하지 못함」으로 출력' ($outputs['data'] -match '확인하지 못함[^\r\n]*(selfcheck|RegistrySelfcheck|레지스트리)|(selfcheck|RegistrySelfcheck|레지스트리)[^\r\n]*확인하지 못함') }
$links = [ordered]@{
    'control_tower' = [ordered]@{
        'test_history_guard.py' = 'Ran \d+ tests?'
        'test_git_config.ps1'   = '지금 쓰는 이름과 메일이 이긴다'
        'test_migration.ps1'    = 'kw-data 를 install 한 뒤 claude plugin disable kw-data 를 호출한다'
        'test_unit7a.ps1'       = '4\. 전환 시험\(test_migration_real\.ps1\)'
    }
    'build' = [ordered]@{ 'tests/build/save/run.ps1' = '=== 2\. moved_github\.ps1 ===' }
}
foreach ($sn in $links.Keys) {
    if (-not $outputs.ContainsKey($sn)) { continue }
    foreach ($aux in $links[$sn].Keys) { Assert "8. $sn 실행 파일이 보조 파일 $aux 를 실행함(출력에 그 결과가 있음)" ($outputs[$sn] -match $links[$sn][$aux]) }
}
Write-Host ''
Write-Host '옮긴·버린 항목 목록(tests/moved_items.json):'
$miPath = Join-Path $PSScriptRoot 'moved_items.json'
if (Test-Path -LiteralPath $miPath) {
    try {
        $mi = Get-Content -LiteralPath $miPath -Raw -Encoding utf8 | ConvertFrom-Json
        foreach ($p in $mi.PSObject.Properties) {
            Write-Host "  $($p.Name): 옮김 $(@($p.Value.moved).Count), 버림 $(@($p.Value.dropped).Count)"
            foreach ($x in @($p.Value.moved)) { Write-Host "    옮김  $($x.item) → $($x.to)" }
            foreach ($x in @($p.Value.dropped)) { Write-Host "    버림  $($x.item) ($($x.reason))" }
        }
    } catch { Write-Host "  형식 오류: $miPath" }
} else { Write-Host "  없음: $miPath" }
Write-Host '실행하지 않은 검사: tests/test_real_claude.ps1(실제 claude, -Run 과 승인 필요)'

# 9. 검사 임시 폴더 잔류
$left = @(Get-ChildItem -LiteralPath $ChildTemp -Force -ErrorAction SilentlyContinue)
Assert "9. 검사 프로그램이 임시 폴더(TEMP·TMP)에 남긴 것이 없음($($left.Count)개)" ($left.Count -eq 0) (($left | ForEach-Object { $n = $_.Name; $inside = @(Get-ChildItem -LiteralPath $_.FullName -Recurse -Force -File -ErrorAction SilentlyContinue | Select-Object -First 4 | ForEach-Object Name) -join ', '; "$n $(if ($inside) { "($inside)" })" }) -join "`n")
$newSys = @(Get-TempEntries | Where-Object { -not $tempBefore.ContainsKey($_.Name) -and $_.FullName -ne $Run -and $_.CreationTime -ge $started })
# 검사 프로그램의 TEMP·TMP 는 모두 $ChildTemp 이므로 판정은 위 항목으로 한다. 시스템 임시 폴더에는 같은 PC 의
# 다른 세션·다른 저장소 시험이 만든 폴더도 섞이므로 집계하지 않고, 검사 이름(kw*)이 든 것만 판정한다.
$newOurs = @($newSys | Where-Object { $_.Name -like 'kw*' -or $_.Name -like 'manifest-selfcheck-*' -or $_.Name -like 'code-flow-*' -or $_.Name -like 'kiwoom-issue-*' })
Assert "9. 시스템 임시 폴더에 이번 실행 중 생긴 kw-plugins 검사 이름의 폴더(kw*·manifest-selfcheck-*·code-flow-*·kiwoom-issue-*)가 없음($($newOurs.Count)개)" ($newOurs.Count -eq 0) (($newOurs | ForEach-Object { "$($_.Name) $($_.CreationTime.ToString('HH:mm:ss'))" }) -join "`n")
Write-Host "  참고(집계하지 않음): 시스템 임시 폴더에 이번 실행 중 생긴 그 밖의 tmp* 폴더 $(@($newSys).Count - $newOurs.Count)개(같은 PC 의 다른 세션 것일 수 있음)"

# 14. 끝 확인
foreach ($g in @(@{ N = '리더 작업 공간'; P = $LeaderRepo }, @{ N = '원본 저장소'; P = $OriginRepo })) {
    if ($g.P -and (Test-Path -LiteralPath (Join-Path $g.P '.git'))) {
        $st = & git -C $g.P status --porcelain 2>&1
        Assert "14. $($g.N)($($g.P)) git status 가 비어 있음" ($LASTEXITCODE -eq 0 -and -not ($st | Where-Object { "$_".Trim() })) (($st | Select-Object -First 10) -join "`n")
    } else { Write-Host "참고  14. $($g.N) git status 확인하지 못함($($g.P) 없음)" -ForegroundColor Yellow }
}
$changedReal = @($realFiles | Where-Object { $now = if (Test-Path -LiteralPath $_) { (Get-Item -LiteralPath $_).LastWriteTimeUtc.Ticks } else { 0 }; $now -ne $realBefore[$_] })
Assert "14. 실제 사용자 설정 파일(settings.json·installed_plugins.json·known_marketplaces.json) 수정 시각이 그대로(같은 PC 의 다른 클로드 코드 세션이 쓰면 바뀔 수 있다)" ($changedReal.Count -eq 0) ($changedReal -join "`n")

# 정리
if (Test-Path -LiteralPath $Run) {
    Get-ChildItem -LiteralPath $Run -Recurse -Force -File -ErrorAction SilentlyContinue | ForEach-Object { $_.Attributes = 'Normal' }
    Remove-Item -LiteralPath $Run -Recurse -Force -ErrorAction SilentlyContinue
}
$total = [Math]::Round($sw.Elapsed.TotalSeconds, 1)
Write-Host ''
Write-Host '=== 검사별 결과 ===' -ForegroundColor Cyan
foreach ($name in $results.Keys) { $r = $results[$name]; Write-Host ("  {0,-15} {1,-6} {2,7}초  {3}" -f $name, $(if ($r.Ok) { '통과' } else { '실패' }), $r.Sec, $r.Counts) }
Write-Host ("전체 실행 시간: {0}초{1}" -f $total, $(if ($Quick) { ' (빠른 모드)' }))
[Console]::OutputEncoding = $savedOutEnc
if ($script:FailList.Count -eq 0) { Write-Host "run_all: 통과 $($script:Pass) 건, 실패 없음" -ForegroundColor Green; exit 0 }
Write-Host "run_all: 통과 $($script:Pass) 건, 실패 $($script:FailList.Count) 건" -ForegroundColor Red
foreach ($f in $script:FailList) { Write-Host "  - $f" }
exit 1
