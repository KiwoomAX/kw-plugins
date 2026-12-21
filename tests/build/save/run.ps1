#Requires -Version 7.0
# kw-build 저장 흐름(계획 2026-12-16 단위 6a)의 완료 기준을 모두 실행한다. 단위 6b 의 tests/test_build.ps1 이 생기면 단위 7b 가
# 그 파일이 이 파일을 실행하게 합친다.
#
#   pwsh -NoProfile -ExecutionPolicy Bypass -File tests\build\save\run.ps1 [-SkipTiming] [-ReportPath <timing.md 경로>]
#
# 실행하는 검사:
#   1. test_save_flow.py  저장 흐름 가드와 b96e54f git_guard.py 비교, 기록 보호 훅과 함께 실행(실패 조건 2), 전환 기간
#                         (kw-github 설치·활성화 PC, 프로젝트 설정 상태), 기능 저장 훅(일반 폴더 출력 없음, 점검 질문 13,
#                         git 명의 안내), D11, D4, 문구 정리, plugin.json·hooks.json·공백 경로 실행, plugins/kw-github 가 b96e54f 와 같음
#   1-2. word_false_positive.py  heredoc 본문·commit 메시지·echo·Set-Content 인자·파일 경로 안의 git·push 같은 낱말에 가드가
#                         반응하지 않는지, 실제 금지 명령은 계속 거부하는지(빈틈 점검표 「훅↔입력」). 저장 흐름 가드 항목만
#                         이 단위의 합격 조건이다. 기록 보호 훅 항목은 결과 끝에 「단위 7a 에서 고침」으로 따로 적고 세지 않는다
#   2. moved_github.ps1   tests/test_github.ps1 의 동작 검사를 새 경로(plugins/kw-build)로 옮긴 검사
#   3. save_timing.ps1    실패 조건 4·5 시간 판정, 결과를 timing.md 끝에 덧붙임(-SkipTiming 이면 실행하지 않고 확인하지 못함으로 출력한다.
#                         빠른 실행 tests/test_build.ps1 -Quick 이 쓴다)
#   4. 리더 작업 공간(D:\projects\kw-plugins\.claude\worktrees\rebuild) 의 git status 가 비어 있음
#   5. 이 실행이 임시 폴더에 만든 kwbs-* 폴더가 남지 않음(남았으면 실패로 세고 지운다)
# 실제 claude 명령, 실제 홈·레지스트리·사용자 환경 변수 변경, GitHub·사내 서버 접속이 없다.
#
# tests/test_github.ps1(b96e54f, 656건)에서 옮긴 항목과 버린 항목. 607건을 moved_github.ps1 로, 9건을 test_save_flow.py 로
# 옮기고 40건을 버렸다. moved_github.ps1 을 -PluginDir plugins/kw-github -OldGuard 로 b96e54f 코드에 실행하면 611건(옮긴 607건과
# 가짜 PC·정리 확인 4건)이 통과한다(2026-12-16 확인).
#   옮김(moved_github.ps1):ASCII JSON 출력, 로컬 bare 원격으로 commit·upload, 기능 코드 저장소 가드, 세션 시작 훅(남은 변경
#     commit, 검토 기록, push 하지 않음, 3일 묵은 작업), 작업 branch 두 개, 서브에이전트 작업 폴더, sync-main, 기본 branch main,
#     예전 기록 초기화, 공유 대시보드(switch-feature, check-boundary, 가드), 저장소 종류별 가드 표 전체(보호 branch, 삭제,
#     --no-verify, 줄임말, 주석, 역슬래시, 검토 요청 병합, 코드 저장소 설정, graphql, 최종 리뷰 지적, push 표기 통일, 고쳐 실행,
#     훅 출력), pre-push 훅, 검토 화면, fold-unpushed, 확인값 검사, 이슈 소유. 스킬 frontmatter 이름, python3 미사용,
#     스킬이 가리키는 스크립트 존재.
#   바꿔 옮김: 가드 검사는 기록 보호 훅과 저장 흐름 가드를 함께 실행해 읽는다. git_guard.rewrite() 를 직접 부르던 검사는 훅
#     출력으로 읽고, 「고치지 않음」은 고친 명령이 없다는 뜻으로 읽는다. 기록 보호 훅이 먼저 고쳐 실행하는 3개 항목(공유
#     대시보드 섞인 push, 공유 대시보드 강제 push, 기능 코드 저장소 gh pr merge -d)은 다시 실행한 마지막 결과를 본다.
#     *_REASON 문구 검사는 두 가드 파일의 상수를 읽는다. pre-push 표시 줄과 검토 화면 폴더는 kw-github·kw-build 둘 다 받는다.
#     _ref_exists 를 바꿔 끼워 예외를 거부로 바꾸는지 보던 검사는 test_save_flow.py T1 test_error_becomes_refusal(git 실행을
#     예외로 바꿈)로 옮겼다. 훅 등록 검사 6건은 test_save_flow.py T8(공백 경로 실행)로, plugin.json 이름·version 2건은 T8 로
#     옮겼다. 작업 branch 두 개의 prepare-upload 는 b96e54f 원본이 실제 gh 로 GitHub 에 물었으므로 가짜 gh(하네스)로 실행한다.
#   버림(문구 존재 검사이거나 다른 단위 몫): marketplace·manifest·사내 지침의 kw-github 스킬 이름(단위 7a), plugin.json 과
#     marketplace 설명 일치(단위 7a), saving-work 고정 문구·절 제목·참조 문서 이동 확인 16건과 starting-feature-repo 의
#     gh repo create 문구, 옛 push 질문 절 참조 검사(단위 7b 문서 정리), session_start.py 원문의 「push 질문」, 셀프 리뷰어 문서의
#     git log -p 문구, git_guard.py docstring 의 release_AX, pre-push main 만 주석, history_guard.py 의 HISTORY_REASON 없음,
#     pull-request.md 의 pre-push 문구 3건(단위 7b 문서 정리).
param(
    [switch]$SkipTiming,
    [string]$ReportPath = 'D:\projects\kw-plugins\.claude\worktrees\rebuild\.kdev\report\timing.md'
)

$ErrorActionPreference = 'Continue'
$savedEncoding = [Console]::OutputEncoding
[Console]::OutputEncoding = New-Object System.Text.UTF8Encoding($false)
$here = $PSScriptRoot
$repo = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $here))
$leader = 'D:\projects\kw-plugins\.claude\worktrees\rebuild'
$tempDir = [IO.Path]::GetTempPath()
$before = @(Get-ChildItem -LiteralPath $tempDir -Directory -Filter 'kwbs-*' -ErrorAction SilentlyContinue | ForEach-Object Name)

$results = New-Object System.Collections.ArrayList
function Add-Result([string]$Name, [bool]$Ok, [string]$Detail) {
    [void]$results.Add([pscustomobject]@{ Name = $Name; Ok = $Ok; Detail = $Detail })
    $color = if ($Ok) { 'Green' } else { 'Red' }
    Write-Host ("{0}  {1} {2}" -f $(if ($Ok) { 'PASS' } else { 'FAIL' }), $Name, $Detail) -ForegroundColor $color
}
function Remove-TestDir([string]$Path) {
    if (-not (Test-Path -LiteralPath $Path)) { return }
    Get-ChildItem -LiteralPath $Path -Recurse -Force -File -ErrorAction SilentlyContinue |
        Where-Object { $_.IsReadOnly } | ForEach-Object { $_.IsReadOnly = $false }
    Remove-Item -LiteralPath $Path -Recurse -Force -ErrorAction SilentlyContinue
}

Write-Host '=== 1. test_save_flow.py ==='
$pyOut = & python (Join-Path $here 'test_save_flow.py') 2>&1 | ForEach-Object { "$_" }
$pyCode = $LASTEXITCODE
$pyOut | Write-Host
$ran = ([regex]::Match(($pyOut -join "`n"), 'Ran (\d+) tests?')).Groups[1].Value
$bad = ([regex]::Match(($pyOut -join "`n"), 'FAILED \(([^)]*)\)')).Groups[1].Value
Add-Result 'test_save_flow.py' ($pyCode -eq 0) "(검사 $ran 개$(if ($bad) { ", $bad" }))"

Write-Host '=== 1-2. word_false_positive.py ==='
$fpOut = & python (Join-Path $here 'word_false_positive.py') 2>&1 | ForEach-Object { "$_" }
$fpOut | Write-Host
$fpText = $fpOut -join "`n"
$fpSave = [regex]::Match($fpText, 'save_guard PASS=(\d+) FAIL=(\d+)')
$fpHistory = [regex]::Match($fpText, 'history-guard PASS=(\d+) FAIL=(\d+)')
Add-Result 'word_false_positive.py 저장 흐름 가드 항목' ($fpSave.Success -and $fpSave.Groups[2].Value -eq '0') `
    "($(if ($fpSave.Success) { $fpSave.Value } else { '끝까지 실행되지 않음' }))"
# 기록 보호 훅 항목은 이 단위가 고치지 않는다. 결과만 따로 적고 이 단위의 합격 판정에 세지 않는다.
$laterLines = @($fpOut | Where-Object { $_ -like 'FAIL  `[기록 보호 훅*' })
$laterSummary = if ($fpHistory.Success) { $fpHistory.Value } else { '끝까지 실행되지 않음' }

Write-Host '=== 2. moved_github.ps1 ==='
$psOut = & pwsh -NoProfile -ExecutionPolicy Bypass -File (Join-Path $here 'moved_github.ps1') 2>&1 | ForEach-Object { "$_" }
$psCode = $LASTEXITCODE
$psOut | Write-Host
$sum = [regex]::Match(($psOut -join "`n"), 'PASS=(\d+) FAIL=(\d+)')
Add-Result 'moved_github.ps1' ($psCode -eq 0 -and $sum.Success -and $sum.Groups[2].Value -eq '0') "($(if ($sum.Success) { $sum.Value } else { '끝까지 실행되지 않음' }))"

Write-Host '=== 3. save_timing.ps1 ==='
if ($SkipTiming) {
    Write-Host '참고  save_timing.ps1 확인하지 못함(-SkipTiming 으로 실행하지 않음: 실패 조건 4·5 시간 판정)'
} else {
    & pwsh -NoProfile -ExecutionPolicy Bypass -File (Join-Path $here 'save_timing.ps1') -ReportPath $ReportPath 2>&1 | ForEach-Object { "$_" } | Write-Host
    Add-Result 'save_timing.ps1' ($LASTEXITCODE -eq 0) "(기록: $ReportPath)"
}

Write-Host '=== 4. 리더 작업 공간 ==='
$status = & git -C $leader status --porcelain 2>&1
Add-Result '리더 작업 공간 git status 가 비어 있음' ($LASTEXITCODE -eq 0 -and -not ($status | Where-Object { "$_".Trim() })) "($leader$(if ($status) { ': ' + ($status -join ', ') }))"

Write-Host '=== 5. 임시 폴더 ==='
$left = @(Get-ChildItem -LiteralPath $tempDir -Directory -Filter 'kwbs-*' -ErrorAction SilentlyContinue | Where-Object { $before -notcontains $_.Name })
Add-Result '이 실행의 kwbs-* 임시 폴더가 남지 않음' ($left.Count -eq 0) "$(if ($left) { '(' + ($left.Name -join ', ') + ')' })"
foreach ($d in $left) { Remove-TestDir $d.FullName }

$failed = @($results | Where-Object { -not $_.Ok })
Write-Host ''
Write-Host ("결과: 통과 {0}, 실패 {1}" -f ($results.Count - $failed.Count), $failed.Count)
Write-Host ("단위 7a 에서 고침(이 단위의 합격 판정에 세지 않음): 기록 보호 훅 낱말 오탐 검사 {0}" -f $laterSummary)
$laterLines | Write-Host
[Console]::OutputEncoding = $savedEncoding
if ($failed) { exit 1 }
exit 0
