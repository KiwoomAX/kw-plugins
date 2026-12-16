#Requires -Version 7.0
# 실패 조건 4·5(계획 2026-12-16 「확인할 실패 조건」)를 실행 시간으로 판정하고, 결과를 .kdev/report/timing.md 끝에 절로 덧붙인다.
#
#   pwsh -NoProfile -ExecutionPolicy Bypass -File tests\build\save\save_timing.ps1 [-Count 20] [-ReportPath <md 경로>]
#
# - 실패 조건 5: 명령마다 기록 보호 훅(kw-control-tower/hooks/history-guard.py)과 저장 흐름 가드(kw-build/hooks/save_guard.py)
#   중앙값의 합이 「b96e54f git_guard.py 중앙값의 1.2배 + 같은 PC 에서 같은 방식으로 실행한 빈 파이썬 파일 중앙값」 이하
#   (결정 기록 2026-12-16 「단위 6a 구현(059b33f) 시간 기준 처리」: 두 훅이 서로 다른 플러그인이라 파이썬 실행이 두 번이다).
#   넷(두 훅, 이전 가드, 빈 파이썬 파일)을 같은 명령 입력으로 번갈아 Count 회씩 실행한다.
# - 실패 조건 4: 일반 폴더(git 이 아닌 폴더, KiwoomAX 도구 코드 저장소)에서 기능 저장 훅(kw-build/hooks/session_start.py)이
#   아무것도 출력하지 않고, 실행 시간 중앙값이 같은 폴더의 b96e54f session_start.py 중앙값 이하.
# - 훅은 hooks.json 에 등록될 형태(python "<경로>")로 cmd 에서 실행한다(단위 2 의 hook_timing.ps1 과 같은 방식).
# - 이 프로세스의 USERPROFILE·HOME·APPDATA·LOCALAPPDATA·CLAUDE_CONFIG_DIR·TMP 를 임시 폴더로 바꾼다(kw-github 가 없는 가짜 PC).
#   GitHub 에 접속하지 않는다(origin 주소만 적은 저장소, GIT_ALLOW_PROTOCOL=file).
# - 기록은 덮어쓰지 않고 파일 끝에 절을 덧붙인다. 기준을 모두 통과하고 기록했으면 0, 아니면 1 로 끝난다.
param(
    [int]$Count = 20,
    [string]$ReportPath = 'D:\projects\kw-plugins\.claude\worktrees\rebuild\.kdev\report\timing.md'
)

Set-StrictMode -Off
$ErrorActionPreference = 'Stop'
$consoleEncoding = [Console]::OutputEncoding
[Console]::OutputEncoding = New-Object System.Text.UTF8Encoding($false)

$repo        = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSScriptRoot))
$historyHook = Join-Path $repo 'plugins\kw-control-tower\hooks\history-guard.py'
$saveGuard   = Join-Path $repo 'plugins\kw-build\hooks\save_guard.py'
$newStart    = Join-Path $repo 'plugins\kw-build\hooks\session_start.py'
$oldCommit   = 'b96e54f'

$missing = @($historyHook, $saveGuard, $newStart | Where-Object { -not (Test-Path -LiteralPath $_) })
if ($missing) {
    Write-Host "FAIL  측정할 훅이 없습니다: $($missing -join ', ')" -ForegroundColor Red
    [Console]::OutputEncoding = $consoleEncoding
    exit 1
}

$root  = Join-Path ([IO.Path]::GetTempPath()) ('kwbs-timing-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
$home2 = Join-Path $root 'home'
$tool  = Join-Path $root 'tool'
$plain = Join-Path $root 'plain'
New-Item -ItemType Directory -Path (Join-Path $home2 '.claude'), (Join-Path $home2 'AppData\Roaming'), (Join-Path $home2 'AppData\Local'),
    (Join-Path $root 'tmp'), $tool, $plain -Force | Out-Null

$names = 'USERPROFILE', 'HOME', 'CLAUDE_CONFIG_DIR', 'APPDATA', 'LOCALAPPDATA', 'TMP', 'TEMP', 'GIT_CONFIG_NOSYSTEM', 'GIT_ALLOW_PROTOCOL', 'PATH'
$saved = @{}
foreach ($name in $names) { $saved[$name] = [Environment]::GetEnvironmentVariable($name) }
$code = 1

function Get-Median([double[]]$values) {
    $sorted = @($values | Sort-Object)
    $mid = [int][math]::Floor($sorted.Count / 2)
    if ($sorted.Count % 2) { return $sorted[$mid] }
    return ($sorted[$mid - 1] + $sorted[$mid]) / 2
}
function Measure-Hook([string]$Hook, [string]$Payload) {
    $watch = [Diagnostics.Stopwatch]::StartNew()
    # 오류 출력도 함께 읽는다. 훅이 예외로 끝나면 표준 출력이 비어도 실패다.
    $out = $Payload | & cmd /c "python `"$Hook`" 2>&1"
    $code = $LASTEXITCODE
    $watch.Stop()
    return [pscustomobject]@{ Ms = $watch.Elapsed.TotalMilliseconds; Out = (($out | Out-String).Trim()); Code = $code }
}
function Remove-TestDir([string]$Path) {
    if (-not (Test-Path -LiteralPath $Path)) { return }
    Get-ChildItem -LiteralPath $Path -Recurse -Force -File -ErrorAction SilentlyContinue |
        Where-Object { $_.IsReadOnly } | ForEach-Object { $_.IsReadOnly = $false }
    Remove-Item -LiteralPath $Path -Recurse -Force -ErrorAction SilentlyContinue
}

try {
    $zip = Join-Path $root 'old.zip'
    git -C $repo archive --format=zip -o $zip $oldCommit plugins/kw-github
    if ($LASTEXITCODE -ne 0) { throw "git archive $oldCommit 실패" }
    Expand-Archive -LiteralPath $zip -DestinationPath (Join-Path $root 'old')
    $oldGuard = Join-Path $root 'old\plugins\kw-github\hooks\git_guard.py'
    $oldStart = Join-Path $root 'old\plugins\kw-github\hooks\session_start.py'
    # 빈 파이썬 파일. 훅과 같은 방식(python "<경로>", 표준 입력에 같은 훅 입력)으로 실행해 파이썬 실행 한 번의 시간을 본다.
    $emptyPy = Join-Path $root 'empty.py'
    [IO.File]::WriteAllText($emptyPy, '')

    $env:USERPROFILE = $home2; $env:HOME = $home2; $env:CLAUDE_CONFIG_DIR = Join-Path $home2 '.claude'
    $env:APPDATA = Join-Path $home2 'AppData\Roaming'; $env:LOCALAPPDATA = Join-Path $home2 'AppData\Local'
    $env:TMP = Join-Path $root 'tmp'; $env:TEMP = $env:TMP
    $env:GIT_CONFIG_NOSYSTEM = '1'; $env:GIT_ALLOW_PROTOCOL = 'file'
    $env:PATH = (($env:PATH -split ';') | Where-Object { $_ -and -not (Test-Path -LiteralPath (Join-Path $_ 'gh.exe')) }) -join ';'

    git -C $tool init -q -b main | Out-Null
    git -C $tool config user.email t@example.com
    git -C $tool config user.name t
    git -C $tool remote add origin https://github.com/KiwoomAX/kw-tool.git
    git -C $tool commit -q --allow-empty -m first
    git -C $tool update-ref refs/remotes/origin/feat/x HEAD

    # --- 실패 조건 5: 명령마다 실행되는 가드 ---
    $commands = @('ls -la', 'git status', 'git push --force origin main', 'git push -f origin feat/x', 'git push --no-verify origin feat/x')
    $guards = [ordered]@{ 'history-guard.py' = $historyHook; 'save_guard.py' = $saveGuard; "git_guard.py ($oldCommit)" = $oldGuard
                          'empty.py' = $emptyPy }
    $guardRows = New-Object System.Collections.ArrayList
    foreach ($command in $commands) {
        $payload = @{ session_id = 'kwbs-timing'; cwd = $tool; hook_event_name = 'PreToolUse'; tool_name = 'Bash'
                      tool_input = @{ command = $command; description = 'timing'; timeout = 120000 } } | ConvertTo-Json -Compress
        $times = @{}; foreach ($k in $guards.Keys) { $times[$k] = @() }
        $crashed = $false
        for ($i = 0; $i -lt $Count; $i++) {
            foreach ($k in $guards.Keys) {
                $r = Measure-Hook $guards[$k] $payload; $times[$k] += $r.Ms
                if ($r.Code -ne 0 -or ($r.Out -match 'Traceback')) { $crashed = $true }
            }
        }
        $h = Get-Median $times['history-guard.py']; $s = Get-Median $times['save_guard.py']; $o = Get-Median $times["git_guard.py ($oldCommit)"]
        $e = Get-Median $times['empty.py']
        $limit = $o * 1.2 + $e
        [void]$guardRows.Add([pscustomobject]@{ Command = $command; History = [math]::Round($h, 1); Save = [math]::Round($s, 1)
                                                Sum = [math]::Round($h + $s, 1); Old = [math]::Round($o, 1); Empty = [math]::Round($e, 1)
                                                Limit = [math]::Round($limit, 1)
                                                Crashed = $crashed; Pass = (-not $crashed -and ($h + $s) -le $limit) })
    }

    # --- 실패 조건 4: 일반 폴더의 기능 저장 훅 ---
    $folders = [ordered]@{ 'git 이 아닌 폴더' = $plain; 'KiwoomAX 도구 코드 저장소' = $tool }
    $startRows = New-Object System.Collections.ArrayList
    foreach ($folderName in $folders.Keys) {
        $payload = @{ session_id = 'kwbs-timing'; cwd = $folders[$folderName]; hook_event_name = 'SessionStart'; source = 'startup' } | ConvertTo-Json -Compress
        $newTimes = @(); $oldTimes = @(); $outputs = @()
        for ($i = 0; $i -lt $Count; $i++) {
            $r = Measure-Hook $newStart $payload; $newTimes += $r.Ms
            if ($r.Out -or $r.Code -ne 0) { $outputs += "종료 코드 $($r.Code): $($r.Out)" }
            $oldTimes += (Measure-Hook $oldStart $payload).Ms
        }
        $n = Get-Median $newTimes; $o = Get-Median $oldTimes
        [void]$startRows.Add([pscustomobject]@{ Folder = $folderName; New = [math]::Round($n, 1); Old = [math]::Round($o, 1)
                                                Silent = ($outputs.Count -eq 0); Pass = ($outputs.Count -eq 0 -and $n -le $o)
                                                First = ($outputs | Select-Object -First 1) })
    }

    $allPass = -not @($guardRows | Where-Object { -not $_.Pass }) -and -not @($startRows | Where-Object { -not $_.Pass })
    $lines = @(
        '',
        "## 단위 6a: 저장 흐름 가드와 기능 저장 훅 ($(Get-Date -Format 'yyyy-MM-dd HH:mm'))",
        '',
        "측정: PC $env:COMPUTERNAME, 명령·폴더마다 $Count 회(훅을 번갈아 실행), 단위 밀리초. 작업 폴더 $repo.",
        '',
        ("실패 조건 5: 기록 보호 훅과 저장 흐름 가드 중앙값의 합이 「$oldCommit git_guard.py 중앙값의 1.2배 + 같은 방식으로 실행한 " +
         "빈 파이썬 파일 중앙값」 이하인가(결정 기록 2026-12-16 「단위 6a 구현(059b33f) 시간 기준 처리」)."),
        '',
        '| 명령 | 기록 보호 훅 | 저장 흐름 가드 | 합 | git_guard.py | 빈 파이썬 파일 | 기준(1.2배+빈 파이썬) | 판정 |',
        '|---|---|---|---|---|---|---|---|'
    )
    foreach ($r in $guardRows) {
        $lines += "| ``$($r.Command)`` | $($r.History) | $($r.Save) | $($r.Sum) | $($r.Old) | $($r.Empty) | $($r.Limit) | $(if ($r.Pass) { '통과' } else { '실패' }) |"
    }
    $lines += @('', "실패 조건 4: 일반 폴더에서 기능 저장 훅이 출력하지 않고, 중앙값이 $oldCommit session_start.py 이하인가.", '',
                '| 폴더 | session_start.py(kw-build) | session_start.py(b96e54f) | 출력 없음 | 판정 |', '|---|---|---|---|---|')
    foreach ($r in $startRows) {
        $lines += "| $($r.Folder) | $($r.New) | $($r.Old) | $(if ($r.Silent) { '예' } else { '아니오' }) | $(if ($r.Pass) { '통과' } else { '실패' }) |"
    }
    New-Item -ItemType Directory -Path (Split-Path -Parent $ReportPath) -Force | Out-Null
    # 덮어쓰지 않고 끝에 덧붙인다.
    [IO.File]::AppendAllText($ReportPath, (($lines -join "`n") + "`n"), (New-Object System.Text.UTF8Encoding($false)))
    $guardRows | Format-Table -AutoSize | Out-String | Write-Host
    $startRows | Format-Table -AutoSize | Out-String | Write-Host
    foreach ($r in $guardRows) {
        $label = "실패 조건 5 '$($r.Command)': 합 $($r.Sum) <= 기준 $($r.Limit)(1.2배 $([math]::Round($r.Old * 1.2, 1)) + 빈 파이썬 $($r.Empty))$(if ($r.Crashed) { ', 훅이 예외로 끝남' })"
        if ($r.Pass) { Write-Host "PASS  $label" -ForegroundColor Green } else { Write-Host "FAIL  $label" -ForegroundColor Red }
    }
    foreach ($r in $startRows) {
        $label = "실패 조건 4 $($r.Folder): 출력 없음 $($r.Silent), 중앙값 $($r.New) <= $($r.Old)$(if ($r.First) { ', 첫 출력: ' + $r.First.Substring(0, [math]::Min(200, $r.First.Length)) })"
        if ($r.Pass) { Write-Host "PASS  $label" -ForegroundColor Green } else { Write-Host "FAIL  $label" -ForegroundColor Red }
    }
    Write-Host "기록(끝에 덧붙임): $ReportPath"
    $code = if ($allPass) { 0 } else { 1 }
}
catch {
    Write-Host "FAIL  시간을 측정하지 못했습니다: $($_.Exception.Message)" -ForegroundColor Red
}
finally {
    foreach ($name in $saved.Keys) { [Environment]::SetEnvironmentVariable($name, $saved[$name]) }
    Remove-TestDir $root
    if (Test-Path -LiteralPath $root) { Write-Host "FAIL  임시 폴더가 남았습니다: $root" -ForegroundColor Red; $code = 1 }
    [Console]::OutputEncoding = $consoleEncoding
}
exit $code
