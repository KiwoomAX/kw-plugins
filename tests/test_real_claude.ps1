#Requires -Version 7.0
# 실제 claude 확인 검사(재건축 계획 2026-12-16 단위 7b, 승인 real-claude-check — 사전 승인 2026-12-16 17:42).
#   pwsh -NoProfile -ExecutionPolicy Bypass -File .\tests\test_real_claude.ps1            실행할 명령 목록만 출력하고 아무것도 실행하지 않는다
#   pwsh -NoProfile -ExecutionPolicy Bypass -File .\tests\test_real_claude.ps1 -Run       실제 claude 를 아래 목록대로 실행한다
#
# tests/run_all.ps1 은 이 파일을 실행하지 않는다. -Run 은 리더가 승인 조건을 확인한 뒤에만 준다.
#
# -Run 일 때 실행하는 명령(모두 시스템 임시 폴더 아래 새 폴더를 CLAUDE_CONFIG_DIR 로 지정한 프로그램으로 실행한다):
#   1. claude --version
#   2. 새 플러그인 4개마다  claude --plugin-dir <저장소>\plugins\<플러그인> plugin details <플러그인>
#        → 클로드 코드가 인식한 스킬 목록이 스킬 폴더와 같은지, 훅 등록이 hooks.json 의 이벤트와 같은지
#   3. 새 플러그인 4개마다  claude plugin validate --json <저장소>\plugins\<플러그인>      → 오류 없음
#   4. claude plugin validate <저장소>                                                    → 마켓플레이스 전체 검증이 0 으로 끝남
#   5. 에이전트 본문의 ${CLAUDE_PLUGIN_ROOT} 치환: 임시 폴더에 시험 플러그인(kwprobe, agents/probe.md 본문에 경로 변수)을 만들고
#        claude -p --plugin-dir <시험 플러그인> --agent kwprobe:probe --max-turns 2 "<지시>"
#      를 실행해 출력의 ROOT= 값이 시험 플러그인 경로로 바뀌었는지 본다. 임시 설정 폴더에는 로그인 기록이 없으므로 로그인이 필요하다는
#      응답이면 「확인하지 못함」으로 적는다(로그인 기록을 복사하지 않는다).
#
# 사전 승인 조건을 코드로 지킨다.
#   - CLAUDE_CONFIG_DIR 는 시스템 임시 폴더 아래 새 폴더만 쓴다. 실제 홈의 .claude 아래이면 실행하지 않는다.
#   - 실제 홈을 대상으로 하는 설치·제거·활성화·비활성화·업데이트·마켓플레이스 등록·동기화 명령은 실행하지 않는다.
#     claude 인자에 install·uninstall·enable·disable·update·add·remove·sync·marketplace 가 있으면 실행 전에 멈춘다.
#   - claude 를 실행할 때마다 전후로 실제 홈의 ~/.claude/settings.json·plugins/known_marketplaces.json·plugins/installed_plugins.json
#     확인값(SHA256)을 비교하고, 바뀌면 그 자리에서 중단하고 보고서에 남긴다(종료 코드 2).
#   - ~/.claude.json 은 끝에 임시 경로와 시험 이름(kwprobe)이 없는지만 본다(실행 중인 다른 세션도 쓰는 파일이라 확인값은 비교하지 않는다).
#   - 레지스트리(HKCU\Environment)와 사용자 환경 변수를 바꾸는 명령은 없다. 실행 전후 HKCU\Environment 값을 읽어 비교한다.
#
# 결과는 -ReportPath 에 쓴다(기본 리더 작업 공간의 .kdev\report\real-claude-check.md). 임시 폴더는 끝에 지운다.
# -ClaudeExe·-RealHome 은 검사용이다(tests/test_repo.ps1 이 가짜 claude 와 가짜 홈으로 위 조건을 확인한다).
param(
    [switch]$Run,
    [string]$ClaudeExe = '',
    [string]$RealHome = [Environment]::GetFolderPath('UserProfile'),
    [string]$ReportPath = 'D:\projects\kw-plugins\.claude\worktrees\rebuild\.kdev\report\real-claude-check.md',
    [int]$TimeoutSec = 180
)

Set-StrictMode -Off
$ErrorActionPreference = 'Stop'
$Repo = Split-Path -Parent $PSScriptRoot
$Plugins = @('kw-control-tower', 'kw-office', 'kw-data', 'kw-build')
$Utf8 = [Text.UTF8Encoding]::new($false)
$savedOutEnc = [Console]::OutputEncoding
[Console]::OutputEncoding = $Utf8

$planned = @('claude --version') +
    @($Plugins | ForEach-Object { "claude --plugin-dir $Repo\plugins\$_ plugin details $_" }) +
    @($Plugins | ForEach-Object { "claude plugin validate --json $Repo\plugins\$_" }) +
    @("claude plugin validate $Repo", 'claude -p --plugin-dir <임시>\kwprobe --agent kwprobe:probe --max-turns 2 "<지시>"')

if (-not $Run) {
    Write-Host '실제 claude 확인 검사: -Run 이 없어 실행하지 않음. -Run 을 주면 아래 명령을 임시 CLAUDE_CONFIG_DIR 로 실행한다.'
    $planned | ForEach-Object { Write-Host "  - $_" }
    [Console]::OutputEncoding = $savedOutEnc
    exit 0
}

if (-not $ClaudeExe) { $ClaudeExe = (Get-Command claude -ErrorAction Stop).Source }
$RealCfg = [IO.Path]::GetFullPath((Join-Path $RealHome '.claude'))
$Watched = @('settings.json', 'plugins\known_marketplaces.json', 'plugins\installed_plugins.json') | ForEach-Object { Join-Path $RealCfg $_ }
$Tmp = Join-Path ([IO.Path]::GetTempPath()) ('kw-realclaude-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
$Cfg = [IO.Path]::GetFullPath((Join-Path $Tmp 'config'))
$Forbidden = '^(install|uninstall|enable|disable|update|add|remove|sync|marketplace|i)$'

$script:Rows = [Collections.Generic.List[object]]::new()
$script:Fail = 0
function Add-Row($name, $state, $detail = '') {
    $script:Rows.Add([pscustomobject]@{ Name = $name; State = $state; Detail = $detail })
    if ($state -eq 'FAIL') { $script:Fail++ }
    $color = @{ PASS = 'Green'; FAIL = 'Red' }[$state]; if (-not $color) { $color = 'Yellow' }
    Write-Host ("{0,-10} {1}" -f $state, $name) -ForegroundColor $color
    if ($detail -and $state -ne 'PASS') { Write-Host ("           " + (($detail -split "`n" | Select-Object -First 6) -join "`n           ")) -ForegroundColor DarkGray }
}
function Get-Watch { $h = [ordered]@{}; foreach ($f in $Watched) { $h[$f] = if (Test-Path -LiteralPath $f) { (Get-FileHash -LiteralPath $f -Algorithm SHA256).Hash } else { '(없음)' } }; $h }
function Get-RegEnv {
    $o = [ordered]@{}
    try { $k = Get-Item -LiteralPath 'HKCU:\Environment'; foreach ($n in ($k.GetValueNames() | Sort-Object)) { $o[$n] = "$($k.GetValue($n, $null, 'DoNotExpandEnvironmentNames'))" } } catch {}
    ($o.GetEnumerator() | ForEach-Object { "$($_.Key)=$($_.Value)" }) -join "`n"
}
function Write-Report($headline) {
    if (-not $ReportPath) { return }
    $lines = [Collections.Generic.List[string]]::new()
    $lines.Add('# 실제 claude 확인 결과(tests/test_real_claude.ps1)'); $lines.Add('')
    $lines.Add("실행: $((Get-Date).ToString('yyyy-MM-dd HH:mm')), claude $ClaudeExe, 임시 CLAUDE_CONFIG_DIR $Cfg, 저장소 $Repo"); $lines.Add('')
    $lines.Add($headline); $lines.Add('')
    $lines.Add('| 항목 | 결과 | 내용 |'); $lines.Add('|---|---|---|')
    foreach ($r in $script:Rows) { $lines.Add("| $($r.Name) | $($r.State) | $((($r.Detail -replace '\|', '/') -split "`n" | Select-Object -First 3) -join ' / ') |") }
    New-Item -ItemType Directory -Force -Path (Split-Path -Parent $ReportPath) | Out-Null
    [IO.File]::WriteAllLines($ReportPath, [string[]]$lines, $Utf8)
    Write-Host "보고서: $ReportPath"
}
function Stop-Run($why) {
    Add-Row '실행 중단' 'FAIL' $why
    Write-Report "중단: $why"
    Remove-TmpDir
    [Console]::OutputEncoding = $savedOutEnc
    Write-Host "중단: $why" -ForegroundColor Red
    exit 2
}
function Remove-TmpDir {
    if (Test-Path -LiteralPath $Tmp) {
        Get-ChildItem -LiteralPath $Tmp -Recurse -Force -File -ErrorAction SilentlyContinue | ForEach-Object { $_.Attributes = 'Normal' }
        Remove-Item -LiteralPath $Tmp -Recurse -Force -ErrorAction SilentlyContinue
    }
}

# 실행 전 조건: 설정 폴더가 임시 폴더 아래이고 실제 홈 .claude 밖인지
$tempRoot = [IO.Path]::GetFullPath([IO.Path]::GetTempPath())
if (-not $Cfg.StartsWith($tempRoot, [StringComparison]::OrdinalIgnoreCase) -or $Cfg.StartsWith($RealCfg, [StringComparison]::OrdinalIgnoreCase)) {
    Write-Host "임시 설정 폴더가 시스템 임시 폴더 밖이거나 실제 홈 안입니다: $Cfg" -ForegroundColor Red; exit 2
}
New-Item -ItemType Directory -Force -Path $Cfg | Out-Null
$watch0 = Get-Watch
$reg0 = Get-RegEnv

# claude 실행. 금지 인자가 있으면 실행하지 않고 멈춘다. 실행 뒤 실제 홈 설정 파일 확인값이 바뀌면 중단한다.
function Invoke-Claude([string[]]$ClaudeArgs, [string]$Cwd = $Repo) {
    $bad = @($ClaudeArgs | Where-Object { $_ -match $Forbidden })
    if ($bad) { Stop-Run "금지 인자 $($bad -join ',') 가 있는 claude 명령: $($ClaudeArgs -join ' ')" }
    if ($ClaudeExe -like '*.ps1') { $psi = [Diagnostics.ProcessStartInfo]::new((Get-Process -Id $PID).Path); foreach ($a in @('-NoProfile', '-NonInteractive', '-File', $ClaudeExe)) { $psi.ArgumentList.Add($a) } }
    else { $psi = [Diagnostics.ProcessStartInfo]::new($ClaudeExe) }
    foreach ($a in $ClaudeArgs) { $psi.ArgumentList.Add($a) }
    $psi.UseShellExecute = $false; $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true; $psi.RedirectStandardInput = $true
    $psi.StandardOutputEncoding = $Utf8; $psi.StandardErrorEncoding = $Utf8; $psi.WorkingDirectory = $Cwd
    $psi.Environment['CLAUDE_CONFIG_DIR'] = $Cfg
    foreach ($k in @('CLAUDECODE', 'CLAUDE_CODE_ENTRYPOINT', 'CLAUDE_CODE_SSE_PORT', 'CLAUDE_PROJECT_DIR', 'CLAUDE_PLUGIN_ROOT')) { [void]$psi.Environment.Remove($k) }
    $before = Get-Watch
    $pr = [Diagnostics.Process]::Start($psi)
    $pr.StandardInput.Close()
    $o = $pr.StandardOutput.ReadToEndAsync(); $e = $pr.StandardError.ReadToEndAsync()
    $timedOut = -not $pr.WaitForExit($TimeoutSec * 1000)
    if ($timedOut) { try { $pr.Kill($true) } catch {} }
    $after = Get-Watch
    $changed = @($before.Keys | Where-Object { $before[$_] -ne $after[$_] })
    if ($changed) { Stop-Run "claude $($ClaudeArgs -join ' ') 실행 뒤 실제 홈 설정 파일 확인값이 바뀜: $($changed -join ', ')" }
    if ((Get-RegEnv) -ne $reg0) { Stop-Run "claude $($ClaudeArgs -join ' ') 실행 뒤 HKCU\Environment 값이 바뀜" }
    [pscustomobject]@{ Code = $(if ($timedOut) { -1 } else { $pr.ExitCode }); Out = ($o.Result + $(if ($e.Result) { "`n" + $e.Result })); TimedOut = $timedOut }
}
function Short($t) { (($t -split "`n" | Where-Object { $_.Trim() } | Select-Object -First 8) -join "`n") }

try {
    $v = Invoke-Claude @('--version')
    Add-Row 'claude --version' $(if ($v.Code -eq 0) { 'PASS' } else { 'FAIL' }) (Short $v.Out)

    foreach ($p in $Plugins) {
        $dir = Join-Path $Repo "plugins\$p"
        $want = @(Get-ChildItem -LiteralPath (Join-Path $dir 'skills') -Directory -ErrorAction SilentlyContinue | Where-Object { Test-Path (Join-Path $_.FullName 'SKILL.md') } | ForEach-Object Name | Sort-Object)
        $hooksJson = Join-Path $dir 'hooks\hooks.json'
        $events = @(if (Test-Path -LiteralPath $hooksJson) { (Get-Content -LiteralPath $hooksJson -Raw -Encoding utf8 | ConvertFrom-Json).hooks.PSObject.Properties.Name | Sort-Object })
        $d = Invoke-Claude @('--plugin-dir', $dir, 'plugin', 'details', $p)
        $m = [regex]::Match($d.Out, '(?m)^\s*Skills \((\d+)\)\s+(.+)$')
        $got = @($m.Groups[2].Value -split ',\s*' | ForEach-Object { ($_.Trim() -replace "^${p}:", '') } | Where-Object { $_ } | Sort-Object)
        Add-Row "$p : claude 가 인식한 스킬 목록 = 스킬 폴더($($want.Count)개)" $(if ($d.Code -eq 0 -and $m.Success -and ($got -join ',') -eq ($want -join ',')) { 'PASS' } else { 'FAIL' }) ("인식: $($got -join ', ')`n" + (Short $d.Out))
        if ($events.Count -eq 0) { Add-Row "$p : 훅 등록(hooks.json 없음)" 'PASS' '등록할 훅 없음' }
        elseif ($d.Out -match '(?i)hooks?') {
            $lack = @($events | Where-Object { $d.Out -notmatch [regex]::Escape($_) })
            Add-Row "$p : claude 가 인식한 훅 이벤트 = hooks.json($($events -join ','))" $(if ($lack.Count -eq 0) { 'PASS' } else { 'FAIL' }) ("빠진 이벤트: $($lack -join ', ')`n" + (Short $d.Out))
        } else { Add-Row "$p : 훅 등록" '확인하지 못함' ("plugin details 출력에 훅 정보가 없음`n" + (Short $d.Out)) }

        $val = Invoke-Claude @('plugin', 'validate', '--json', $dir)
        $vj = $null; try { $vj = $val.Out.Trim() | ConvertFrom-Json } catch {}
        Add-Row "$p : claude plugin validate 오류 없음" $(if ($val.Code -eq 0 -and $vj -and $vj.success -eq $true -and @($vj.manifest.errors).Count -eq 0) { 'PASS' } else { 'FAIL' }) (Short $val.Out)
    }

    $mv = Invoke-Claude @('plugin', 'validate', $Repo)
    Add-Row 'claude plugin validate <저장소>(마켓플레이스)가 0 으로 끝남' $(if ($mv.Code -eq 0) { 'PASS' } else { 'FAIL' }) (Short $mv.Out)

    # 에이전트 본문의 ${CLAUDE_PLUGIN_ROOT} 치환
    $probe = Join-Path $Tmp 'kwprobe'
    New-Item -ItemType Directory -Force -Path (Join-Path $probe '.claude-plugin'), (Join-Path $probe 'agents') | Out-Null
    [IO.File]::WriteAllText((Join-Path $probe '.claude-plugin\plugin.json'), '{ "name": "kwprobe", "description": "경로 변수 치환 확인용 시험 플러그인" }', $Utf8)
    [IO.File]::WriteAllText((Join-Path $probe 'agents\probe.md'), "---`nname: probe`ndescription: 경로 변수 치환 확인용 시험 에이전트`n---`n도구를 쓰지 말고 다음 한 줄만 글자 그대로 출력하라.`nROOT=`${CLAUDE_PLUGIN_ROOT}`n", $Utf8)
    $a = Invoke-Claude @('-p', '--plugin-dir', $probe, '--agent', 'kwprobe:probe', '--max-turns', '2', '지시받은 한 줄만 출력하라.') $Tmp
    $probeFwd = ($probe -replace '\\', '/')
    if ($a.Out -match 'ROOT=\$\{CLAUDE_PLUGIN_ROOT\}') { Add-Row '에이전트 본문의 ${CLAUDE_PLUGIN_ROOT} 가 치환됨' 'FAIL' (Short $a.Out) }
    elseif (($a.Out -replace '\\', '/') -match [regex]::Escape("ROOT=$probeFwd")) { Add-Row '에이전트 본문의 ${CLAUDE_PLUGIN_ROOT} 가 치환됨' 'PASS' (Short $a.Out) }
    else { Add-Row '에이전트 본문의 ${CLAUDE_PLUGIN_ROOT} 치환' '확인하지 못함' ("종료 $($a.Code)(로그인 기록 없는 임시 설정 폴더이면 응답을 받지 못한다)`n" + (Short $a.Out)) }

    # 끝 확인: ~/.claude.json 에 임시 경로·시험 이름이 없는지, 레지스트리가 그대로인지
    $cj = Join-Path $RealHome '.claude.json'
    $cjText = if (Test-Path -LiteralPath $cj) { [IO.File]::ReadAllText($cj) } else { '' }
    $marks = @($Tmp, ($Tmp -replace '\\', '\\'), ($Tmp -replace '\\', '/'), 'kwprobe') | Where-Object { $cjText.Contains($_) }
    Add-Row '~/.claude.json 에 임시 경로·시험 이름이 없음' $(if ($marks.Count -eq 0) { 'PASS' } else { 'FAIL' }) ($marks -join ', ')
    $watch1 = Get-Watch
    Add-Row '실제 홈 settings.json·known_marketplaces.json·installed_plugins.json 확인값이 처음과 같음' $(if ((($watch0.Values) -join ',') -eq (($watch1.Values) -join ',')) { 'PASS' } else { 'FAIL' })
    Add-Row 'HKCU\Environment 값이 처음과 같음' $(if ((Get-RegEnv) -eq $reg0) { 'PASS' } else { 'FAIL' })
}
finally {
    Remove-TmpDir
}

Write-Report $(if ($script:Fail -eq 0) { '실패 없음(확인하지 못함 항목은 표 참고)' } else { "실패 $($script:Fail)건" })
[Console]::OutputEncoding = $savedOutEnc
Write-Host ("FAIL={0}, 확인하지 못함={1}" -f $script:Fail, @($script:Rows | Where-Object { $_.State -eq '확인하지 못함' }).Count)
if ($script:Fail -ne 0) { exit 1 }
exit 0
