# 기록 보호 훅(plugins/kw-control-tower/hooks/history-guard.py)과 b96e54f 의 kw-github 가드(git_guard.py)를 명령마다 20회씩
# 실행해 중앙값을 기록한다. 측정 값은 합격 조건이 아니고, 기록이 남는지가 조건이다.
#
#   pwsh -File tests\control_tower\hook_timing.ps1 [-Count 20] [-ReportPath <md 경로>]
#
# 근거: 계획(리더 폴더 docs/superpowers/plans/2026-12-16-rebuild.md, 950bf40) 단위 2 와 「확인할 실패 조건」 5번. 이 기록이 실패
# 조건 5의 기준값이다. 훅은 hooks.json 에 등록될 형태(python "<경로>")로 실행한다. 임시 폴더에 origin 주소만 적은 코드 저장소를
# 만들고, USERPROFILE 을 임시 폴더로 바꿔 이 PC 의 설정이 결과를 바꾸지 않게 한다. GitHub 에 접속하지 않는다.
# 기록에 성공하면 0, 훅이 없거나 기록하지 못하면 1 로 끝난다.
param(
    [int]$Count = 20,
    [string]$ReportPath = 'D:\projects\kw-plugins\.claude\worktrees\rebuild\.kdev\report\timing.md'
)

Set-StrictMode -Off
$ErrorActionPreference = 'Stop'
$consoleEncoding = [Console]::OutputEncoding
[Console]::OutputEncoding = New-Object System.Text.UTF8Encoding($false)

$repo    = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$newHook = Join-Path $repo 'plugins\kw-control-tower\hooks\history-guard.py'
$oldCommit = 'b96e54f'
if (-not (Test-Path -LiteralPath $newHook)) {
    Write-Host "기록 보호 훅이 없습니다: $newHook" -ForegroundColor Red
    [Console]::OutputEncoding = $consoleEncoding
    exit 1
}

$root  = Join-Path ([IO.Path]::GetTempPath()) ('kwct-timing-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
$home2 = Join-Path $root 'home'
$work  = Join-Path $root 'repo'
New-Item -ItemType Directory -Path (Join-Path $home2 '.claude'), $work -Force | Out-Null

$saved = @{}
foreach ($name in 'USERPROFILE', 'HOME', 'CLAUDE_CONFIG_DIR') { $saved[$name] = [Environment]::GetEnvironmentVariable($name) }
$code = 1
try {
    # b96e54f 의 plugins/kw-github 를 통째로 푼다. 가드가 옆의 scripts 폴더를 불러오기 때문이다.
    $zip = Join-Path $root 'old.zip'
    git -C $repo archive --format=zip -o $zip $oldCommit plugins/kw-github
    if ($LASTEXITCODE -ne 0) { throw "git archive $oldCommit 실패" }
    Expand-Archive -LiteralPath $zip -DestinationPath (Join-Path $root 'old')
    $oldHook = Join-Path $root 'old\plugins\kw-github\hooks\git_guard.py'

    $env:USERPROFILE = $home2; $env:HOME = $home2; $env:CLAUDE_CONFIG_DIR = Join-Path $home2 '.claude'
    git -C $work init -q -b main | Out-Null
    git -C $work config user.email t@example.com
    git -C $work config user.name t
    git -C $work remote add origin https://github.com/KiwoomAX/kw-tool.git
    git -C $work commit -q --allow-empty -m first
    git -C $work update-ref refs/remotes/origin/feat/x HEAD

    # 판정하지 않는 흔한 명령, 거부하는 명령, 고쳐 실행하는 명령
    $commands = @('git status', 'git push --force origin main', 'git push -f origin feat/x')
    $hooks = [ordered]@{ 'history-guard.py' = $newHook; "git_guard.py ($oldCommit)" = $oldHook }
    $rows = New-Object System.Collections.ArrayList
    foreach ($hookName in $hooks.Keys) {
        foreach ($command in $commands) {
            $payload = @{ session_id = 'timing'; cwd = $work; hook_event_name = 'PreToolUse'; tool_name = 'Bash'
                          tool_input = @{ command = $command; description = 'timing'; timeout = 120000 } } | ConvertTo-Json -Compress
            $times = @()
            for ($i = 0; $i -lt $Count; $i++) {
                $watch = [Diagnostics.Stopwatch]::StartNew()
                $null = $payload | & cmd /c "python `"$($hooks[$hookName])`""
                $watch.Stop()
                $times += $watch.Elapsed.TotalMilliseconds
            }
            $sorted = @($times | Sort-Object)
            $mid = [int][math]::Floor($Count / 2)
            $median = if ($Count % 2) { $sorted[$mid] } else { ($sorted[$mid - 1] + $sorted[$mid]) / 2 }
            [void]$rows.Add([pscustomobject]@{ Hook = $hookName; Command = $command; Median = [math]::Round($median, 1)
                                               Min = [math]::Round($sorted[0], 1); Max = [math]::Round($sorted[-1], 1) })
        }
    }

    $lines = @(
        '# 명령마다 실행되는 가드의 실행 시간',
        '',
        "측정: $(Get-Date -Format 'yyyy-MM-dd HH:mm'), PC $env:COMPUTERNAME, 명령마다 $Count 회, 단위 밀리초.",
        "대상: 기록 보호 훅(작업 폴더 $repo 의 history-guard.py)과 $oldCommit 의 git_guard.py. 실패 조건 5 의 기준값이다(합격 조건 아님).",
        '',
        '| 훅 | 명령 | 중앙값 | 최소 | 최대 |',
        '|---|---|---|---|---|'
    )
    foreach ($row in $rows) { $lines += "| $($row.Hook) | ``$($row.Command)`` | $($row.Median) | $($row.Min) | $($row.Max) |" }
    New-Item -ItemType Directory -Path (Split-Path -Parent $ReportPath) -Force | Out-Null
    [IO.File]::WriteAllText($ReportPath, (($lines -join "`n") + "`n"), (New-Object System.Text.UTF8Encoding($false)))
    $rows | Format-Table -AutoSize | Out-String | Write-Host
    Write-Host "기록: $ReportPath"
    $code = 0
}
catch {
    Write-Host "시간을 기록하지 못했습니다: $($_.Exception.Message)" -ForegroundColor Red
}
finally {
    foreach ($name in $saved.Keys) { [Environment]::SetEnvironmentVariable($name, $saved[$name]) }
    Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue
    [Console]::OutputEncoding = $consoleEncoding
}
exit $code
