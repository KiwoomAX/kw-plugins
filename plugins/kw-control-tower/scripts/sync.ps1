# 이 PC 를 목록(manifest.json)에 맞게 동기화한다. 세션 점검 훅과 설치기 9단계가 호출한다.
#
# 단계는 저마다 독립이고, 여러 번 실행해도 결과가 같다. 한 단계가 실패해도 나머지는 실행된다.
# 무엇을 했는지 마지막에 요약하고, 사용자가 비활성화한 것을 다시 활성화했으면 그것을 따로 적는다.
#
# 사내 지침은 단계 6 이 복사한다. 컨트롤 타워를 업데이트한 실행에서는 단계 2 가 새 버전의 지침을 바로 복사한다.

[CmdletBinding()]
param(
    [switch]$WhatIfOnly,
    # 세션 점검 훅이 지정한다. 진행 출력을 화면 대신 기록 파일에 적고, 화면에는 결과만 낸다.
    # 근거는 설계 문서 「동기화가 고친다」의 2026-09-29 사용자 결정이다.
    [switch]$Brief,
    # 세션 점검 훅이 목록과 다른 곳이 있는 단계 번호를 쉼표로 구분해 전달한다. 전달하지 않으면(설치기) 모두 실행한다.
    [string]$Steps = '',
    # 세션 점검 훅이 전달하는 제한 시간이다. 0 이면 제한 시간이 없다(설치기).
    [int]$BudgetSeconds = 0,
    # 세션 점검 훅이 백그라운드로 업데이트만 할 때 지정한다. 플러그인을 설치하거나 다시 활성화하지 않고, 실패를 세지 않는다.
    # 사용자가 모르는 사이에 하루 3번의 시도를 다 쓰지 않게 하기 위해서다.
    [switch]$UpdateOnly
)

Set-StrictMode -Off
$ErrorActionPreference = 'Continue'

# 플러그인이 바뀌면 참이 된다. 클로드 코드는 시작할 때 플러그인을 읽으므로 이 실행에서
# 설치하거나 업데이트하거나 활성화하거나 제거한 것은 이 세션에 적용되지 않는다. 마지막에 한 줄로 알린다.
#
# 재시작이 필요한지는 그 일을 하는 이 스크립트가 판정한다. 세션 점검 훅이 출력 문구로 판정하면
# 문구가 늘 때마다 훅의 정규식을 함께 고쳐야 한다.
$script:Restart = $false
$script:Did      = New-Object System.Collections.ArrayList
$script:Reenab   = New-Object System.Collections.ArrayList
$script:Failed   = New-Object System.Collections.ArrayList
$script:Moved    = New-Object System.Collections.ArrayList   # 릴리즈된 버전으로 업데이트한 플러그인과 이전 버전
$script:UpdateFailed = New-Object System.Collections.ArrayList   # 업데이트 실패. Kind 가 plugin 이면 플러그인과 버전, marketplace 면 마켓플레이스 이름
$script:OtherFailed = New-Object System.Collections.ArrayList   # 업데이트하지 못한 다른 마켓플레이스. kw-plugins 의 실패 횟수와 섞지 않는다
$script:OutOfTime = $false   # 단계 11 의 마켓플레이스 하나가 제한 시간에 걸렸으면 참
$script:CallUntil = $null   # 단계 11 이 마켓플레이스 하나에 쓰는 제한 시각
$script:RefFailed = $false   # 마켓플레이스 등록을 목록의 ref 로 바꾸지 못했으면 참
$script:Log      = New-Object System.Collections.ArrayList   # -Brief 일 때 화면 대신 모은 진행 출력
$script:Covered  = New-Object System.Collections.ArrayList   # 실패 가운데 다른 알림이 이미 말한 것
$script:FailedSteps = New-Object System.Collections.ArrayList
# 전달했는데 비어 있으면 실행할 단계가 없다. 전달하지 않은 것과 구분해, 점검이 찾은 목록과 다른 곳 가운데 단계 번호가 빠진 것 하나가
# 모든 단계를 실행하게 만들지 않는다.
$script:StepsGiven = $PSBoundParameters.ContainsKey('Steps')
$script:Want = @($Steps.Split(',') | Where-Object { $_ -match '^\d+$' } | ForEach-Object { [int]$_ })
$script:Ran = New-Object System.Collections.ArrayList   # 이번 실행에서 실행한 단계
$script:Current = 0                                      # 지금 실행 중인 단계
$script:NewTemplates = ''                                # 이번 실행에서 업데이트한 컨트롤 타워의 템플릿 폴더
$script:Deadline = if ($BudgetSeconds -gt 0) { (Get-Date).AddSeconds($BudgetSeconds) } else { $null }
# 단계를 새로 시작하려면 남아 있어야 하는 초다. pip 과 CLAUDE.md 잠금 대기는 중간에 중단할 수 없다.
$script:Margin = [Math]::Min(20, [int][Math]::Floor($BudgetSeconds / 3))
$script:Deferred = New-Object System.Collections.ArrayList        # 제한 시간이 다 되어 미룬 단계
$script:MaxFails = 3                                              # 하루에 허용하는 업데이트 실패 횟수(2026-10-12 사용자 결정)
$script:TimedOutSteps = New-Object System.Collections.ArrayList   # 제한 시간을 초과해 중단된 호출이 있던 단계
function Get-Remaining {
    if ($null -eq $script:Deadline) { return [int]::MaxValue }
    return [int][Math]::Floor(($script:Deadline - (Get-Date)).TotalSeconds)
}

# 진행 출력은 모두 여기를 거친다. -Brief 면 모았다가 마무리에서 기록 파일에 쓴다.
function Show {
    param([string]$m, [string]$Color)
    if ($Brief) { [void]$script:Log.Add($m); return }
    if ($Color) { Write-Host $m -ForegroundColor $Color } else { Write-Host $m }
}
function Say  { param([string]$m) Show "  $m" }
function Note {
    # 미리보기에서는 한 일이 없으므로 한 일처럼 적지 않는다.
    # -Moved 는 요약에 넣지 않는다. 업데이트한 플러그인은 재시작 안내가 버전과 함께 적는다.
    param([string]$m, [switch]$Moved)
    if ($WhatIfOnly) { $m = "[실행하지 않음 · 미리보기] $m" }
    if (-not $Moved) { [void]$script:Did.Add($m) }
    Show "  + $m" 'Green'
}
function Fail {
    # -Covered 는 버전 알림처럼 다른 알림이 이미 말하는 실패다. 짧은 출력에서 한 번만 말한다.
    param([string]$step, [string]$m, [switch]$Covered, [switch]$NoStuck)
    [void]$script:Failed.Add("$step : $m")
    # 다른 알림이 이미 다루는 실패(업데이트 실패는 버전 알림)와 단계 전체를 보류할 일이 아닌 실패
    # (권장 플러그인 하나의 설치 실패, 마켓플레이스 업데이트 실패)는 단계 확인값으로 적지 않는다.
    if (-not $Covered -and -not $NoStuck -and $step -match '^\d+$') { [void]$script:FailedSteps.Add([int]$step) }
    if ($Covered) { [void]$script:Covered.Add("$step : $m") }
    Show "  ! $m" 'Yellow'
}

try { [Console]::OutputEncoding = New-Object System.Text.UTF8Encoding($false) } catch { }

function Get-CheapHash {
    # 세션 점검 훅과 글자 그대로 같은 계산이어야 한다. 다르면 고쳐도 알림이 멈추지 않는다.
    param([string]$Path)
    $md5 = [System.Security.Cryptography.MD5]::Create()
    try {
        $bytes = [System.IO.File]::ReadAllBytes($Path)
        return [System.BitConverter]::ToString($md5.ComputeHash($bytes)).Replace('-', '')
    } finally { $md5.Dispose() }
}

function Get-StuckPrint {
    # 실패한 원인이 같은지를 목록과 라이브러리 목록의 내용, 날짜, 단계 번호로 구분한다. 목록이 바뀌거나
    # 날이 바뀌면 다시 시도한다. 세션 점검 훅과 동기화 스크립트에 같은 함수가 있다. 글자 그대로 같아야 한다.
    param([string]$Root, [int]$Step)
    $md5 = [System.Security.Cryptography.MD5]::Create()
    try {
        $bytes = [System.Collections.Generic.List[byte]]::new()
        foreach ($f in @('manifest.json', 'requirements.txt')) {
            $p = [System.IO.Path]::Combine($Root, $f)
            if ([System.IO.File]::Exists($p)) { $bytes.AddRange([System.IO.File]::ReadAllBytes($p)) }
        }
        $bytes.AddRange([System.Text.Encoding]::UTF8.GetBytes("step$Step " + [datetime]::Now.ToString('yyyy-MM-dd')))
        return [System.BitConverter]::ToString($md5.ComputeHash($bytes.ToArray())).Replace('-', '')
    } finally { $md5.Dispose() }
}

function Read-Json {
    # 파일이 없는 것과 형식 오류를 구분한다. 없으면 $null 이고 그것은 정상일 수 있다.
    # 형식 오류면 오류로 멈춘다. 오류를 무시하면 설정이 망가진 PC 에서 이 스크립트가 아무것도
    # 하지 않고 "바꾼 것이 없습니다" 라고 말한다. 설치기도 같은 이유로 형식 오류가 있는
    # settings.json 위에는 절대 쓰지 않는다.
    param([string]$Path)
    if (-not (Test-Path -LiteralPath $Path)) { return $null }
    try { return (Get-Content -LiteralPath $Path -Raw -Encoding UTF8 | ConvertFrom-Json) }
    catch { throw "JSON 형식 오류: $Path (수정 후 다시 실행)" }
}
function Get-Prop {
    param($Object, [string]$Name)
    if ($null -eq $Object) { return $null }
    $p = $Object.PSObject.Properties[$Name]
    if ($null -eq $p) { return $null }
    return $p.Value
}
function Get-SuggestedDone {
    # 한 번 처리한 권장 플러그인이다. 이전 버전은 ranOnce 하나로 권장 분기를 통째로 닫았으므로, 그 표시만
    # 있는 PC 는 전환 때(2026-09-30)의 권장 목록을 처리한 것으로 본다. 그 PC 에서 사용자가 제거한 것을
    # 되살리지 않고, 그 뒤에 권장에 올린 것은 한 번 설치하기 위해서다.
    param($State)
    if ($State.ContainsKey('suggestedDone')) { return @($State['suggestedDone'].Split(';') | Where-Object { $_ }) }
    if ($State.ContainsKey('ranOnce')) {
        return @('kw-devops@kiwoom-ax', 'superpowers@claude-plugins-official', 'document-skills@anthropic-agent-skills',
                 'playwright@claude-plugins-official', 'frontend-design@claude-plugins-official')
    }
    return @()
}
function Save-Json {
    # 외부에서 써 둔 것을 삭제하지 않으려고 통째로 읽어 고친 뒤 그대로 다시 쓴다.
    #
    # 3가지를 지킨다. 고치기 전에 백업을 남기고, 다시 읽을 수 없는 것은 쓰지 않고,
    # 사람이 읽을 수 있는 글자로 쓴다.
    param($Object, [string]$Path)

    $json = ($Object | ConvertTo-Json -Depth 30)

    # 다시 읽을 수 없는 것은 쓰지 않는다. 사용자 설정을 잃느니 이 단계를 실패로 두는 편이 낫다.
    $null = $json | ConvertFrom-Json

    if (Test-Path -LiteralPath $Path) {
        Copy-Item -LiteralPath $Path -Destination "$Path.kw.bak" -Force
    }
    $tmp = "$Path.kwtmp"
    [System.IO.File]::WriteAllText($tmp, $json, (New-Object System.Text.UTF8Encoding($false)))
    Move-Item -LiteralPath $tmp -Destination $Path -Force
}
function Remove-RetiredHookEntries {
    # settings.json 의 hooks 항목에서 폐기한 훅 연결만 제거하고 제거한 개수를 돌려준다.
    #
    # 폐기한 훅이 없는 그룹은 모양이 어떻든 수정하지 않는다. hooks 항목이 없는 그룹이나 배열 안의
    # null 에서 이 단계가 멈추면 매 세션 같은 실패가 되풀이된다(2026-09-28 다른 직원 PC).
    # 폐기한 훅만 포함하던 그룹은 비게 되므로 통째로 제거한다.
    param($Hooks, $Retired)
    $removed = 0
    foreach ($evt in @($Hooks.PSObject.Properties.Name)) {
        if ($null -eq $Hooks.$evt) { continue }
        $keptGroups = New-Object System.Collections.ArrayList
        foreach ($g in @($Hooks.$evt)) {
            $entries = Get-Prop $g 'hooks'
            if ($null -eq $entries) { [void]$keptGroups.Add($g); continue }
            $keptEntries = New-Object System.Collections.ArrayList
            foreach ($e in @($entries)) {
                $blob = ''
                try { $blob = ($e | ConvertTo-Json -Depth 10 -Compress) } catch { }
                $isOld = $false
                foreach ($h in $Retired) {
                    $file = Get-Prop $h 'file'
                    $pathBit = Get-Prop $h 'pathContains'
                    if ($file -and $pathBit -and $blob -and $blob.Contains($file) -and $blob.Contains($pathBit)) { $isOld = $true }
                }
                if ($isOld) { $removed++ } else { [void]$keptEntries.Add($e) }
            }
            if ($keptEntries.Count -eq @($entries).Count) { [void]$keptGroups.Add($g); continue }
            if ($keptEntries.Count -gt 0) {
                $g.hooks = @($keptEntries)
                [void]$keptGroups.Add($g)
            }
        }
        $Hooks.$evt = @($keptGroups)
    }
    return $removed
}
function Want([int]$n) {
    # 전달받은 단계만 실행한다. 전달받은 것이 없으면 모두 실행한다. 남은 시간이 여유보다 적으면
    # 다음 세션으로 미룬다.
    if ($script:StepsGiven -and $script:Want -notcontains $n) { return $false }
    if ((Get-Remaining) -lt [Math]::Max(1, $script:Margin)) { [void]$script:Deferred.Add($n); return $false }
    [void]$script:Ran.Add($n)
    $script:Current = $n
    return $true
}
function Resolve-Utf8Action([string]$Current) {
    # 비어 있으면 넣는다. 1 이면 할 일이 없고, 0 은 사용자가 비활성화한 것이라 그대로 둔다.
    if ([string]::IsNullOrEmpty($Current)) { return 'set' }
    if ($Current -eq '1' -or $Current -eq '0') { return 'keep' }
    return 'fail'
}
function Start-ClaudeProcess($Info, [int]$Left) {
    # 클로드 코드는 자동 업데이트할 때 claude.exe 의 이름을 바꾼 뒤 새 파일을 놓는다. 그 사이에는 파일이 없어 실행이
    # 실패하므로(2026-12-15 이 PC 에서 확인) 파일이 다시 생길 때까지 최대 10초 기다린다. 끝까지 없으면 이후 호출은 기다리지 않는다.
    $until = (Get-Date).AddSeconds($(if ($script:ClaudeGone) { 0 } else { [Math]::Min(10, $Left) }))
    while ($true) {
        try {
            if (-not (Test-Path -LiteralPath $script:ClaudeExe)) { throw "클로드 코드 실행 파일이 없습니다: $script:ClaudeExe" }
            $p = [System.Diagnostics.Process]::Start($Info)
            $script:ClaudeGone = $false
            return $p
        } catch {
            if ((Get-Date) -ge $until) { $script:ClaudeGone = $true; throw }
        }
        Start-Sleep -Milliseconds 200
    }
}
function Invoke-Claude {
    # 클로드를 이름으로 호출하지 않고 시작할 때 한 번 찾아 둔 절대 경로로 호출한다.
    # 남은 시간만큼만 기다리고 넘으면 그 프로그램을 하위 프로그램까지 함께 중단한다.
    # -Optional 은 중단되어도 단계 전체를 중단된 것으로 적지 않는 호출이다(권장 플러그인 설치).
    param([string[]]$ClaudeArgs, [switch]$Optional)
    $script:LastOut = @()   # 호출이 낸 줄. 실패 원인을 문구로 구분할 때 본다
    if ($WhatIfOnly) { Say "[미리보기] claude $($ClaudeArgs -join ' ')"; return $true }
    if (-not $script:ClaudeExe) { throw '클로드 코드 찾기 실패: PATH 에 claude 없음' }
    $left = Get-Remaining
    if ($null -ne $script:CallUntil) { $left = [Math]::Min($left, [int][Math]::Floor(($script:CallUntil - (Get-Date)).TotalSeconds)) }
    if ($left -le 0) {
        # 시작하지 않은 호출은 미룬 것이다. 중단된 것으로 적으면 앞 단계 탓에 이 단계가 그날 보류된다.
        $script:OutOfTime = $true
        Say "제한 시간이 다 되어 실행하지 않았습니다: claude $($ClaudeArgs -join ' ')"
        [void]$script:Deferred.Add($script:Current)
        return $false
    }
    $file = $script:ClaudeExe
    if ($file -like '*.ps1') {
        # npm 으로 설치한 PC 에서는 claude 가 .ps1 이다. 같은 프로그램 안에서 실행하면 제한 시간에 중단할 수 없어 따로 실행한다.
        $ClaudeArgs = @('-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'Bypass', '-File', $file) + $ClaudeArgs
        $file = [System.Diagnostics.Process]::GetCurrentProcess().MainModule.FileName
    }
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $file
    foreach ($a in $ClaudeArgs) { $psi.ArgumentList.Add($a) }
    $psi.UseShellExecute = $false
    $psi.RedirectStandardInput  = $true
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError  = $true
    $psi.StandardOutputEncoding = New-Object System.Text.UTF8Encoding($false)
    $psi.StandardErrorEncoding  = New-Object System.Text.UTF8Encoding($false)
    $started = Get-Date
    $p = Start-ClaudeProcess $psi $left
    $left = [Math]::Max(1, $left - [int][Math]::Floor(((Get-Date) - $started).TotalSeconds))   # 기다린 시간은 제한 시간에서 뺀다
    $p.StandardInput.Close()   # 입력을 기다리는 명령이 있어도 곧바로 끝을 받게 한다
    $outTask = $p.StandardOutput.ReadToEndAsync()
    $errTask = $p.StandardError.ReadToEndAsync()
    $ms = if ($left -ge 2000000) { -1 } else { $left * 1000 }
    if (-not $p.WaitForExit($ms)) {
        try { $p.Kill($true) } catch { }
        $script:OutOfTime = $true
        Say "제한 시간이 다 되어 멈췄습니다: claude $($ClaudeArgs -join ' ')"
        if (-not $Optional) { [void]$script:TimedOutSteps.Add($script:Current) }
        # 쓰기 도중에 중단했으면 설정 파일이 반쯤 쓰였을 수 있다. 읽을 수 있는지 확인하고 형식 오류면 알린다.
        foreach ($cf in @((Join-Path $pluginsDir 'installed_plugins.json'), $knownPath)) {
            try { $null = Read-Json $cf } catch { Fail "$script:Current" "claude 명령을 중단한 뒤 설정 파일에 형식 오류가 생겼습니다. 클로드 코드를 재시작해 확인해 주십시오: $cf" }
        }
        return $false
    }
    $script:LastOut = @(($outTask.Result + "`n" + $errTask.Result) -split "`r?`n" | Where-Object { $_ })
    foreach ($l in $script:LastOut) { Say $l }
    return ($p.ExitCode -eq 0)
}

function Wait-PluginVersion([string]$Id, [string]$Released, [int]$Seconds) {
    # 설치 기록에서 사용자 범위의 버전이 릴리즈된 버전이 될 때까지 기다리고, 되면 그 기록을 돌려준다. 안 되면 $null 이다.
    # 다른 세션, 자동 업데이트, disciplined-coder 가 같은 파일을 동시에 고칠 수 있어, 쓰는 도중이라 읽지 못하면 다시 읽는다.
    $until = [datetime]::UtcNow.AddSeconds($Seconds)
    while ($true) {
        try {
            $entries = @(Get-Prop (Get-Prop (Read-Json (Join-Path $pluginsDir 'installed_plugins.json')) 'plugins') $Id |
                         Where-Object { $_ -and (@($null, 'user') -contains (Get-Prop $_ 'scope')) })
            if ($entries.Count -gt 0 -and @($entries | Where-Object { Test-OlderVersion "$(Get-Prop $_ 'version')" $Released }).Count -eq 0) { return $entries[0] }
        } catch { }
        if ([datetime]::UtcNow -ge $until -or (Get-Remaining) -le 0) { return $null }
        Start-Sleep -Milliseconds 200
    }
}

function Update-CloneInPlace([string]$Name, [string]$Ref) {
    # 클로드 코드는 마켓플레이스를 옆 폴더에 새로 내려받은 뒤 기존 폴더의 이름을 .bak 으로 바꿔 교체한다. 다른 프로그램이
    # 그 폴더를 사용 중이면 이름 변경만 실패한다. 2026-10-12 에 이 PC 에서 VS Code 가 내려받은 마켓플레이스의 SKILL.md 를
    # 열어 둔 채 폴더와 .git 을 사용 중이어서 그렇게 됐다. 폴더 안 파일 쓰기는 막히지 않으므로 내려받은 마켓플레이스 안에서 git 으로 업데이트한다.
    #
    # $Ref 를 주면 폴더가 어느 브랜치에 있든 그 브랜치로 옮긴다. 마켓플레이스 등록을 release_AX 로 바꿀 때도 쓴다.
    #
    # 백업은 업데이트하기 전의 commit 번호다. 받아 둔 commit 의 마켓플레이스 파일에 형식 오류가 있거나 업데이트한 뒤 형식 오류가 생기면 그 commit 으로
    # 되돌린다. 내려받은 마켓플레이스에서 직접 수정한 것은 지켜야 할 대상이 아니다(2026-10-12 사용자 결정).
    $dir = Join-Path (Join-Path $pluginsDir 'marketplaces') $Name
    if (-not (Test-Path -LiteralPath (Join-Path $dir '.git')) -or -not (Get-Command git -ErrorAction SilentlyContinue)) { return $false }
    # git 호출은 제한 시간으로 중단할 수 없다. 받아 두기가 멈춰도 제한 시간 안에 끝나도록 남은 시간이 넉넉할 때만 한다.
    if ((Get-Remaining) -lt 30) { $script:OutOfTime = $true; return $false }
    $old = "$(& git -C $dir rev-parse HEAD 2>$null)".Trim()
    if (-not $old) { return $false }
    # 네트워크가 멈추면 10초 뒤 중단한다. 훅의 제한 시간 안에 끝나야 한다.
    # 처음에 한 브랜치만 받은 폴더에는 다른 브랜치의 자리가 없으므로 받을 곳을 함께 적는다.
    $spec = @(if ($Ref) { "+refs/heads/${Ref}:refs/remotes/origin/${Ref}" })
    $target = if ($Ref) { "origin/$Ref" } else { '@{u}' }
    & git -C $dir -c http.lowSpeedLimit=1 -c http.lowSpeedTime=10 fetch -q --depth 1 origin @spec 2>&1 | ForEach-Object { Say "$_" }
    if ($LASTEXITCODE -ne 0) { return $false }
    if (-not (Test-MarketplaceJson ((& git -C $dir show "${target}:.claude-plugin/marketplace.json" 2>$null) -join "`n"))) { return $false }
    if ($Ref) { & git -C $dir checkout -q -f -B $Ref $target 2>&1 | ForEach-Object { Say "$_" } }
    else { & git -C $dir reset -q --hard $target 2>&1 | ForEach-Object { Say "$_" } }
    $ok = ($LASTEXITCODE -eq 0) -and (Test-MarketplaceJson ((Get-Content -LiteralPath (Join-Path $dir '.claude-plugin\marketplace.json') -Raw -ErrorAction SilentlyContinue) + ''))
    if (-not $ok) { & git -C $dir reset -q --hard $old 2>&1 | ForEach-Object { Say "$_" } }
    return $ok
}
function Test-MarketplaceRef([string]$Name, [string]$Ref) {
    # 우리 마켓플레이스가 목록의 ref 를 받는지 디스크에서 확인한다. 등록이 있는 파일의 source.ref 와 내려받은 폴더의
    # 브랜치가 모두 같아야 한다. 등록만 바뀌고 폴더가 남아 있으면 이전 브랜치의 내용으로 업데이트하게 된다.
    $takesRef = $false
    $known = Read-Json $knownPath
    $kr = Get-Prop $known 'marketplaces'; if ($null -eq $kr) { $kr = $known }
    foreach ($reg in @((Get-Prop $kr $Name), (Get-Prop (Get-Prop (Read-Json $settingsPath) 'extraKnownMarketplaces') $Name))) {
        if (-not (Test-TakesRef $reg)) { continue }
        $takesRef = $true
        if ("$(Get-Prop (Get-Prop $reg 'source') 'ref')" -ne $Ref) { return $false }
    }
    if (-not $takesRef) { return $true }
    $h = Join-Path $pluginsDir "marketplaces\$Name\.git\HEAD"
    if (-not (Test-Path -LiteralPath $h)) { return $false }
    return ((Get-Content -LiteralPath $h -Raw -Encoding UTF8).Trim() -eq "ref: refs/heads/$Ref")
}
function Set-SourceRef($Registration, [string]$Ref) {
    # 등록의 source 에 ref 를 적고, 바꿨으면 참을 돌려준다. 등록이 없으면 바꾸지 않는다.
    $source = Get-Prop $Registration 'source'
    if (-not (Test-TakesRef $Registration) -or "$(Get-Prop $source 'ref')" -eq $Ref) { return $false }
    $source | Add-Member -NotePropertyName 'ref' -NotePropertyValue $Ref -Force
    return $true
}
function Test-RemoteBranch([string]$Url, [string]$Ref) {
    # GitHub 에 그 브랜치가 있는지 본다. 있으면 참, 없으면 거짓, 읽지 못했으면 $null 이다.
    if (-not $Url) { return $null }
    $text = Wait-RemoteCheck (Start-RemoteCheck @{ Url = $Url; Ref = '' }) ([datetime]::UtcNow.AddSeconds(10))
    if (-not $text) { return $null }
    return ($text -match "(?m)\trefs/heads/$([regex]::Escape($Ref))\r?$")
}
function Add-MarketplaceFailure([string]$Name) {
    # 마켓플레이스 하나의 실패는 알림과 실패 횟수에 한 번만 넣는다.
    if (@($script:UpdateFailed | Where-Object { $_.Kind -eq 'marketplace' -and $_.Mk -eq $Name }).Count -gt 0) { return }
    [void]$script:UpdateFailed.Add(@{ Kind = 'marketplace'; Mk = $Name })
}
function Remove-MarketplaceLeftovers($Known) {
    # 클로드 코드는 마켓플레이스를 교체할 때 새 버전을 <이름>..clone 에 내려받고 기존 폴더의 이름을 <이름>.bak 으로 바꾼 뒤
    # .bak 을 삭제한다. 중간에 실패하면 두 폴더가 남고, 남은 .bak 이 있으면 다음 교체가 멈춘다. 내려받은 마켓플레이스 안에서
    # git 으로 업데이트하는 경로(Update-CloneInPlace)가 생겨 이 폴더들은 쓸 데가 없다. 우리 마켓플레이스와 외부 마켓플레이스를
    # 구분하지 않고 삭제한다(2026-10-12 사용자 결정).
    #
    # 등록된 마켓플레이스 이름과 같은 폴더는 삭제하지 않는다. 10분 안에 바뀐 폴더는 다른 창에서 교체 중일 수 있어 남긴다.
    $root = Join-Path $pluginsDir 'marketplaces'
    if (-not (Test-Path -LiteralPath $root)) { return }
    $registered = @(if ($null -ne $Known) { $Known.PSObject.Properties.Name })
    foreach ($d in @(Get-ChildItem -LiteralPath $root -Directory -Force -ErrorAction SilentlyContinue)) {
        if ($d.Name -notmatch '(\.bak|\.\.clone)$' -or $registered -contains $d.Name) { continue }
        if (((Get-Date) - $d.LastWriteTime).TotalMinutes -lt 10) { continue }
        if ($WhatIfOnly) { Note "남은 마켓플레이스 교체 폴더를 삭제합니다: $($d.Name)"; continue }
        try {
            Remove-Item -LiteralPath $d.FullName -Recurse -Force -ErrorAction Stop
            Note "남은 마켓플레이스 교체 폴더를 삭제했습니다: $($d.Name)"
        } catch { Say "남은 마켓플레이스 교체 폴더를 삭제하지 못했습니다: $($d.Name) ($($_.Exception.Message))" }
    }
}
function Test-MarketplaceJson([string]$Text) {
    if ([string]::IsNullOrWhiteSpace($Text)) { return $false }
    try { $null = $Text | ConvertFrom-Json -ErrorAction Stop; return $true } catch { return $false }
}

$userHome = $env:USERPROFILE
if ([string]::IsNullOrEmpty($userHome)) { Write-Error '윈도우 아님: 이 스크립트는 윈도우 전용'; exit 1 }

# AX 블록을 조립한다. 블록은 사내 지침을 직접 포함하지 않고 ~/.claude/kw-ax/ 에 복사한
# 템플릿을 @import 로 불러온다. 템플릿이 바뀌어도 블록은 그대로라 CLAUDE.md 를 다시 쓰지 않는다.
# 원칙과 금지어 목록은 필수 플러그인인 disciplined-coder 가 불러온다(2026-10-05 사용자 결정).
# 세션 점검 훅에도 같은 함수가 있다. 둘이 다르게 조립하면 동기화가 쓴 블록을 훅이 다르다고 알린다.
function Get-AxBlock {
    return "# BEGIN AX 설치 (자동 생성 블록이므로 직접 고치지 마십시오)`n@kw-ax/claude-md-ko.md`n# END AX 설치"
}

# kw-ax 로 복사하고 대조할 템플릿이다. 세션 점검 훅에도 같은 함수가 있다.
function Get-AxCopies { return @('claude-md-ko.md') }

function Copy-AxFiles([string]$TemplateDir) {
    # CLAUDE.md 의 블록이 @import 로 불러오는 파일을 템플릿 폴더에서 복사한다. 단계 2 와 단계 6 이 함께 쓴다.
    $axDir = Join-Path $cfg 'kw-ax'
    foreach ($name in @(Get-AxCopies)) {
        $src  = Join-Path $TemplateDir $name
        if (-not (Test-Path -LiteralPath $src)) { continue }
        $copy = Join-Path $axDir $name
        $same = (Test-Path -LiteralPath $copy) -and
                ([System.IO.File]::ReadAllText($copy) -eq [System.IO.File]::ReadAllText($src))
        if ($same) { continue }
        if ($WhatIfOnly) { Say "[미리보기] $copy 를 템플릿으로 바꿉니다."; continue }
        if (-not (Test-Path -LiteralPath $axDir)) { New-Item -ItemType Directory -Path $axDir | Out-Null }
        Copy-Item -LiteralPath $src -Destination $copy -Force
        Note "$copy 를 템플릿으로 바꿨습니다."
    }
}

function Get-MarketplaceHead {
    # 내려받은 마켓플레이스의 commit 번호를 읽는다. 세션 점검 훅의 같은 이름 함수와 같은 것을 본다.
    # 둘이 다른 값을 보면 알림이 말한 것을 동기화가 고칠 수 없는 PC 가 생긴다. git 이 ref 파일을 packed-refs 로
    # 옮긴 폴더는 여기서만 읽는다. 훅은 읽지 못하면 다르다고 보고 동기화를 호출한다.
    param([string]$Dir)
    $g = Join-Path $Dir '.git'
    $h = Join-Path $g 'HEAD'
    if (Test-Path -LiteralPath $h) {
        $line = (Get-Content -LiteralPath $h -Raw -Encoding UTF8).Trim()
        if ($line.StartsWith('ref: ')) {
            $refFile = Join-Path $g ($line.Substring(5))
            if (Test-Path -LiteralPath $refFile) {
                return (Get-Content -LiteralPath $refFile -Raw -Encoding UTF8).Trim()
            }
            $packed = Join-Path $g 'packed-refs'
            if (Test-Path -LiteralPath $packed) {
                $m = [regex]::Match((Get-Content -LiteralPath $packed -Raw -Encoding UTF8), "(?m)^([0-9a-f]{40}) $([regex]::Escape($line.Substring(5)))\r?$")
                if ($m.Success) { return $m.Groups[1].Value }
            }
            return $null
        }
        return $line
    }
    $gcs = Join-Path $Dir '.gcs-sha'
    if (Test-Path -LiteralPath $gcs) { return (Get-Content -LiteralPath $gcs -Raw -Encoding UTF8).Trim() }
    return $null
}

function Get-ReleasedVersion {
    # 내려받은 마켓플레이스에서 릴리즈된 버전을 읽는다. 플러그인 항목의 version 이 모두 있고 모두 같고
    # MAJOR.MINOR.PATCH 형식일 때만 그 값이고, 아니면 $null 이다. 세션 점검 훅에도 같은 함수가 있다.
    param([string]$Dir)
    try { $items = @(Get-Prop (Read-Json (Join-Path $Dir '.claude-plugin\marketplace.json')) 'plugins') } catch { return $null }
    if ($items.Count -eq 0) { return $null }
    $first = "$(Get-Prop $items[0] 'version')"
    if ($first -notmatch '^\d+\.\d+\.\d+$') { return $null }
    foreach ($i in $items) { if ("$(Get-Prop $i 'version')" -ne $first) { return $null } }
    return $first
}

function Test-OlderVersion([string]$Version, [string]$Released) {
    # 설치된 버전이 릴리즈된 버전보다 낮으면 참이다. 버전 형식이 아닌 값은 버전을 쓰기 전에 설치한 것이라 낮다고 본다.
    # 다르기만 해도 업데이트하면 claude plugin update 가 더 낮은 버전으로 내린다. 세션 점검 훅에도 같은 함수가 있다.
    if ($Version -notmatch '^\d+\.\d+\.\d+$') { return $true }
    return ([version]$Version -lt [version]$Released)
}

function Test-TakesRef($Registration) {
    # 등록에 브랜치를 지정할 수 있는지 본다. 폴더를 직접 등록한 것(source 가 directory)이나 source 가 없는 것에는
    # ref 를 적을 수 없다. 바꾸려 하면 매 세션 실패가 되풀이된다. 세션 점검 훅에도 같은 함수가 있다.
    $source = Get-Prop $Registration 'source'
    return ($null -ne (Get-Prop $source 'repo')) -or ($null -ne (Get-Prop $source 'url'))
}

function Test-GitConfigSplit([string]$UserValue, [string]$RealHome) {
    # git 이 사용자 폴더(C:\Users\<이름>)가 아닌 곳의 .gitconfig 를 읽는 PC 인지 본다. 회사 계정의 홈 폴더가 네트워크 드라이브로
    # 지정된 PC 가 그렇다. 세션 점검 훅과 동기화 스크립트에 같은 함수가 있다. 글자 그대로 같아야 한다.
    # 위치를 직접 정한 PC(GIT_CONFIG_GLOBAL 이 있거나 HOME 이 회사 계정의 홈 폴더와 다름)는 그대로 둔다. USERPROFILE 이
    # 실제 사용자 폴더와 다르면 시험용 환경이므로 실제 사용자 환경 변수를 바꾸지 않게 거짓을 돌려준다.
    if ($env:GIT_CONFIG_GLOBAL -or $UserValue) { return $false }
    if (-not $RealHome -or "$env:USERPROFILE".TrimEnd('\') -ne $RealHome.TrimEnd('\')) { return $false }
    $account = "$env:HOMEDRIVE$env:HOMEPATH".Replace('/', '\').TrimEnd('\')
    if (-not $account -or $account -eq $RealHome.TrimEnd('\')) { return $false }
    return (-not $env:HOME) -or ($env:HOME.Replace('/', '\').TrimEnd('\') -eq $account)
}
function Read-GitConfig([string]$File, [switch]$Includes) {
    # 설정 파일의 항목을 적힌 순서대로 돌려준다. -Includes 는 그 파일이 불러오는 다른 파일의 항목까지 읽는다.
    $raw = @(& git config --file $File $(if ($Includes) { '--includes' } else { '--no-includes' }) --null --list 2>$null) -join "`n"
    if ($LASTEXITCODE -ne 0) { throw "git 설정 읽기 실패: $File" }
    foreach ($item in $raw.Split([char]0)) {
        if (-not $item) { continue }
        $i = $item.IndexOf("`n")
        if ($i -lt 0) { @{ Key = $item; Value = '' } } else { @{ Key = $item.Substring(0, $i); Value = $item.Substring($i + 1) } }
    }
}
function Merge-GitConfig([string[]]$Sources, [string]$Target) {
    # git 이 지금 쓰는 파일($Sources)의 내용을 $Target 끝에 그대로 붙인다. 뒤에 적힌 값이 이기므로 지금 쓰는 값과 순서가 유지된다.
    # $Target 에 있던 같은 항목은 먼저 삭제하고, 거기에만 있는 항목은 남긴다. 임시 파일에서 고치고 다시 읽어 확인한 뒤에만
    # 바꾼다. 원본 파일은 수정하지 않는다.
    $tmp = "$Target.kwtmp"; $part = "$Target.kwpart"; $incKey = '^include(if\..*)?\.path$'
    try {
        if (Test-Path -LiteralPath $Target) { Copy-Item -LiteralPath $Target -Destination $tmp -Force; Set-ItemProperty -LiteralPath $tmp -Name IsReadOnly -Value $false }
        else { [System.IO.File]::WriteAllText($tmp, '') }
        # 항목 이름의 대소문자를 구분해 값을 모두 모은다. git 은 [url "…"] 이나 gitdir: 조건의 대소문자를 구분한다.
        $collect = { param($Files)
            $all = [System.Collections.Generic.Dictionary[string, object]]::new([StringComparer]::Ordinal)
            foreach ($f in $Files) { foreach ($e in @(Read-GitConfig $f -Includes)) {
                if (-not $all.ContainsKey($e.Key)) { $all[$e.Key] = [System.Collections.Generic.List[string]]::new() }
                $all[$e.Key].Add($e.Value)
            } }
            $all
        }
        $want = & $collect $Sources   # 옮긴 뒤에도 남아야 하는 값
        $path = { param($File, $Value) if ($Value -match '^(~|[A-Za-z]:|[\\/])') { $Value } else { [System.IO.Path]::GetFullPath($Value, [System.IO.Path]::GetDirectoryName($File)).Replace('\', '/') } }
        # 원본이 $Target 을 불러오면 $Target 의 값도 지금 쓰는 값이므로 삭제하지 않는다.
        $usesTarget = @(foreach ($s in $Sources) { foreach ($e in @(Read-GitConfig $s)) { if ($e.Key -match $incKey -and (& $path $s $e.Value).Replace('/', '\') -eq $Target) { $true } } }).Count -gt 0
        if (-not $usesTarget) { foreach ($k in @($Sources | ForEach-Object { Read-GitConfig $_ } | ForEach-Object { $_.Key } | Where-Object { $_ -notmatch $incKey } | Select-Object -Unique)) {
            & git config --file $tmp --unset-all $k 2>$null
            if (@(0, 5) -notcontains $LASTEXITCODE) { throw "git 설정 쓰기 실패: $k" }   # 5 는 삭제할 항목이 없다는 뜻이다
        } }
        foreach ($s in $Sources) {
            Copy-Item -LiteralPath $s -Destination $part -Force; Set-ItemProperty -LiteralPath $part -Name IsReadOnly -Value $false
            $dir = [System.IO.Path]::GetDirectoryName($s); $done = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
            foreach ($e in @(Read-GitConfig $s | Where-Object { $_.Key -match $incKey })) {
                if (-not $done.Add("$($e.Key)=$($e.Value)")) { continue }
                # 다른 파일을 불러오는 상대 경로는 파일이 옮겨지면 달라지므로 전체 경로로 바꾼다.
                $full = & $path $s $e.Value
                & git config --file $tmp --fixed-value --unset-all $e.Key $full 2>$null   # 대상에 같은 줄이 있으면 한 번만 남긴다
                if (@(0, 5) -notcontains $LASTEXITCODE) { throw "git 설정 쓰기 실패: $($e.Key)" }
                if ($full.Replace('/', '\') -eq $Target) { & git config --file $part --fixed-value --unset-all $e.Key $e.Value }   # 자기 자신을 불러오면 git 이 멈춘다
                elseif ($full -cne $e.Value) { & git config --file $part --fixed-value --replace-all $e.Key $full $e.Value }
                else { continue }
                if ($LASTEXITCODE -ne 0) { throw "git 설정 쓰기 실패: $($e.Key)" }
            }
            # gitdir:./ 조건도 설정 파일이 있는 폴더를 기준으로 하므로 전체 경로로 바꾼다.
            foreach ($k in @(Read-GitConfig $part | ForEach-Object { $_.Key } | Where-Object { $_ -match '^includeif\.gitdir(/i)?:\./' } | Select-Object -Unique)) {
                $cond = $k.Substring(10, $k.Length - 15)
                & git config --file $part --rename-section "includeIf.$cond" "includeIf.$($cond.Replace(':./', ":$($dir.Replace('\', '/').TrimEnd('/'))/"))" 2>$null
                if ($LASTEXITCODE -ne 0) { throw "git 설정 쓰기 실패: $k" }
            }
            # 글자로 바꾸지 않고 바이트 그대로 붙여 UTF-8 이 아닌 이름도 지금과 같게 남긴다. 파일 맨 앞의 UTF-8 표시만 뺀다.
            $bytes = [System.IO.File]::ReadAllBytes($part)
            $skip = if ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF) { 3 } else { 0 }
            $out = [System.IO.File]::Open($tmp, [System.IO.FileMode]::Append)
            try { $out.WriteByte(10); $out.Write($bytes, $skip, $bytes.Length - $skip) } finally { $out.Dispose() }
        }
        $have = & $collect $tmp   # 값이 모두 남고, 이기는 마지막 값이 같은지 본다
        foreach ($k in $want.Keys) {
            if ($k -match $incKey) { continue }
            if (-not $have.ContainsKey($k) -or $have[$k][-1] -cne $want[$k][-1] -or @($want[$k] | Where-Object { -not $have[$k].Contains($_) }).Count -gt 0) { throw "git 설정 확인 실패: $k" }
        }
        $had = Test-Path -LiteralPath $Target
        if ($had) { Copy-Item -LiteralPath $Target -Destination "$Target.kw.bak" -Force }
        Move-Item -LiteralPath $tmp -Destination $Target -Force
        # 다른 파일을 거쳐 이 파일을 다시 불러오는 설정은 바꾼 뒤에만 드러난다. 읽지 못하면 되돌린다.
        try { [void]@(Read-GitConfig $Target -Includes) }
        catch {
            if ($had) { Copy-Item -LiteralPath "$Target.kw.bak" -Destination $Target -Force } else { Remove-Item -LiteralPath $Target -Force }
            throw
        }
    } finally { Remove-Item -LiteralPath $tmp, $part -Force -ErrorAction SilentlyContinue }
}
function Get-OldVersionText {
    # 알림에 적을 업데이트 전 버전이다. 플러그인마다 다르면 가장 낮은 값을 쓰고, 버전 형식이 아닌 값
    # (버전을 쓰기 전에 설치되어 commit 번호가 적힌 플러그인)이 있으면 '이전 버전' 으로 적는다.
    # 세션 점검 훅에도 같은 함수가 있다.
    param([string[]]$Versions)
    $low = $null
    foreach ($v in $Versions) {
        if ($v -notmatch '^\d+\.\d+\.\d+$') { return '이전 버전' }
        if ($null -eq $low -or [version]$v -lt [version]$low) { $low = $v }
    }
    if ($null -eq $low) { return '이전 버전' }
    return $low
}

$root = $env:CLAUDE_PLUGIN_ROOT
if ([string]::IsNullOrEmpty($root)) { $root = Split-Path -Parent $PSScriptRoot }

$cfg          = Join-Path $userHome '.claude'
$pluginsDir   = Join-Path $cfg 'plugins'
$settingsPath = Join-Path $cfg 'settings.json'
$knownPath    = Join-Path $pluginsDir 'known_marketplaces.json'
$statePath    = Join-Path $cfg 'kw-control-tower.state'
$backupDir    = Join-Path $cfg 'kw-control-tower-backups'

$manifest = Read-Json (Join-Path $root 'manifest.json')
if ($null -eq $manifest) { Write-Error "목록 없음: $root\manifest.json"; exit 1 }

# JSON 으로 읽을 수 있는 것과 항목이 다 있는 것은 다르다. 항목 이름을 하나 잘못 적으면 JSON 으로는
# 읽을 수 있고 그 목록만 조용히 비어, 아무것도 하지 않고 성공으로 끝난다. 있어야 할 항목이
# 다 있는지 확인하고 없으면 멈춘다. 값이 비어 있는 것은 정상이라 개수는 확인하지 않는다.
$required = @('marketplaces', 'required', 'suggested', 'retiredPlugins',
              'retiredMarketplaces', 'retiredSkills', 'retiredHooks', 'defaultModel', 'minNodeVersion')
$missing = @($required | Where-Object { $null -eq $manifest.PSObject.Properties[$_] })
if ($missing.Count -gt 0) {
    Write-Error "목록에 항목 없음: $($missing -join ', ') ($root\manifest.json)"
    exit 1
}

# 동기화는 한 번에 하나만 실행한다. 창을 둘 이상 동시에 열면 훅이 저마다 동기화를 호출해 pip 과
# claude plugin 과 상태 파일 쓰기가 겹친다. 잠금 폴더를 먼저 만든 쪽만 실행하고 만들지 못한 쪽은
# 이번 세션을 건너뛴다. 상태 파일을 읽기 전에 잠가야 직전 동기화가 적은 값을 덮지 않는다.
# 동기화가 강제로 종료되면 finally 가 실행되지 않아 잠금 폴더가 남는다. 그래서 잠금 폴더에
# 만든 프로그램의 번호와 시작 시각을 적어 두고, 그 프로그램이 종료되었으면 바로 삭제한다.
# 번호만 보면 종료된 프로그램의 번호를 새 프로그램이 받았을 때 실행 중으로 잘못 보므로 시작 시각도 비교한다.
# 프로그램이 실행 중이어도 10분 넘은 것은 멈춘 것으로 보고 삭제한다.
$syncLock = Join-Path $cfg 'kw-control-tower.sync.lock'
$lockOwner = Join-Path $syncLock 'owner'
$env:GIT_TERMINAL_PROMPT = '0'
if ($Brief) {
    # 훅이 호출한 실행에서는 git 이 로그인 창이나 비밀번호 창을 열지 않게 한다. 사용자는 무슨 창인지 알 수 없다.
    $env:GCM_INTERACTIVE = 'never'
    Remove-Item Env:\GIT_ASKPASS, Env:\SSH_ASKPASS -ErrorAction SilentlyContinue
}
if (-not $WhatIfOnly) {
    if (Test-Path -LiteralPath $syncLock) {
        # 확인 직후 다른 창이 잠금 폴더를 삭제했으면 Get-Item 이 오류를 내고 훅이 그 오류를 전달한다. 오류를 무시한다.
        $lockItem = Get-Item -LiteralPath $syncLock -ErrorAction SilentlyContinue
        $owner = Get-Content -LiteralPath $lockOwner -Raw -ErrorAction SilentlyContinue
        # 번호를 적기 전의 잠금 폴더와 이전 버전이 만든 잠금 폴더에는 owner 파일이 없다. 그때는 만든 시각만 본다.
        $ownerGone = $false
        if ("$owner" -match '^(\d+)\|(\d+)') {
            $p = Get-Process -Id ([int]$Matches[1]) -ErrorAction SilentlyContinue
            $ownerGone = ($null -eq $p) -or ($p.StartTime.ToUniversalTime().Ticks -ne [long]$Matches[2])
        }
        if ($null -ne $lockItem -and ($ownerGone -or ((Get-Date) - $lockItem.CreationTime).TotalMinutes -ge 10)) {
            Remove-Item -LiteralPath $syncLock -Recurse -Force -ErrorAction SilentlyContinue
        }
    }
    try { New-Item -ItemType Directory -Path $syncLock -ErrorAction Stop | Out-Null }
    catch { Write-Host 'kw-control-tower: 다른 창에서 동기화가 실행 중이라 이번에는 건너뜁니다. 그 창에 새 버전 알림이 나오면 이 창에서도 /reload-plugins 를 입력해 주십시오.'; exit 0 }
    $me = [System.Diagnostics.Process]::GetCurrentProcess()
    "$($me.Id)|$($me.StartTime.ToUniversalTime().Ticks)" | Set-Content -LiteralPath $lockOwner -Encoding ascii -NoNewline -ErrorAction SilentlyContinue
}
# 여기서부터 끝까지를 감싼다. exit 와 예외와 중단 모두에서 finally 가 잠금 폴더를 삭제한다.
try {

# 상태 파일에는 단계가 기억해야 하는 것만 적는다. 라이브러리 목록 확인값(requirements), 마켓플레이스를 업데이트한 시각
# (refreshed), 권장 기록(suggestedDone), 비활성화를 다시 시도할 권장 플러그인(followsOff), 단계별 실패 확인값(stuck-step<N>), kw-plugins 의 하루 실패 횟수(updateFails)다.
# 다른 마켓플레이스는 이름마다 업데이트를 마친 commit 번호(synced-), 하루 실패 횟수와 실패한 플러그인(fails-), 제한 시간에 걸려
# 남은 업데이트(partial-), GitHub 를 확인하지 못한 날짜(unchecked-)를 적는다.
# 회사 계정의 홈 폴더에 접속하지 못한 날짜(gitConfigWait)도 적는다.
# 이전 버전이 적은 ranOnce 는 권장 기록으로 전환할 때만 읽는다.
$state = @{}
if (Test-Path -LiteralPath $statePath) {
    foreach ($line in (Get-Content -LiteralPath $statePath -Encoding UTF8)) {
        $i = $line.IndexOf('=')
        if ($i -gt 0) { $state[$line.Substring(0, $i)] = $line.Substring($i + 1) }
    }
}
# 이전 버전의 단계 8 이 적던 python3 판정이다. 가드가 호출될 때 직접 판정하므로 남은 줄을 삭제한다.
$state.Remove('python3'); $state.Remove('python3Target')
$script:Refreshed = $false

# 단계가 끝날 때마다 호출한다. 훅의 제한 시간에 막혀 도중에 중단되더라도 거기까지의 진행이
# 디스크에 남아, 다음 세션이 같은 단계를 처음부터 되풀이하지 않고 이어받는다.
#
# 세션 점검 훅은 목록과 다른 곳이 있는 단계만 전달하고 설치기는 모두 실행한다. 단계는 여러 번 실행해도 결과가 같아 다시 실행해도 해가 없다.
function Save-State {
    if ($WhatIfOnly) { return }
    $lines = foreach ($k in $state.Keys) { "$k=$($state[$k])" }
    $lines | Out-File -LiteralPath $statePath -Encoding UTF8
}

$script:ClaudeExe = (Get-Command claude -ErrorAction SilentlyContinue).Source

Show ''
Show 'KW 컨트롤 타워 동기화' 'Cyan'
Show ''
if (-not $script:ClaudeExe -and -not $WhatIfOnly) {
    Show '  클로드 코드를 찾을 수 없습니다. 플러그인을 다루는 단계 3개는 건너뜁니다.' 'Yellow'
    Show '  나머지 단계는 그대로 실행합니다.'
}

# ---------------------------------------------------------------- 단계 1
Show '1. 마켓플레이스를 등록하고 업데이트합니다.'
if (Want 1) {
try {
    $settings = Read-Json $settingsPath
    if ($null -eq $settings) { throw "settings.json 읽기 실패" }
    $known = Read-Json $knownPath
    if (-not $UpdateOnly) { Remove-MarketplaceLeftovers $known }
    . (Join-Path $root 'scripts\plugin-updates.ps1')

    foreach ($mk in @($manifest.marketplaces)) {
        $name = Get-Prop $mk 'name'
        $repo = Get-Prop $mk 'repo'
        $ours = ((Get-Prop $mk 'ours') -eq $true)
        $ref  = if ($ours) { "$(Get-Prop $mk 'ref')" } else { '' }   # PC 가 받을 브랜치

        $inSettings = ($null -ne (Get-Prop (Get-Prop $settings 'extraKnownMarketplaces') $name))
        $knownRoot  = Get-Prop $known 'marketplaces'
        if ($null -eq $knownRoot) { $knownRoot = $known }
        $inKnown    = ($null -ne (Get-Prop $knownRoot $name))

        if (-not $inSettings -and -not $inKnown) {
            if ($UpdateOnly) { continue }   # 백그라운드에서는 업데이트만 한다
            if ($ref -and -not $WhatIfOnly -and (Test-RemoteBranch "https://github.com/$repo.git" $ref) -eq $false) { $ref = '' }
            if (Invoke-Claude @('plugin', 'marketplace', 'add', $(if ($ref) { "$repo#$ref" } else { $repo }))) { Note "마켓플레이스를 등록했습니다: $name" }
            else { Fail '1' "마켓플레이스 등록에 실패했습니다: $name" }
            continue
        }

        # 자동 업데이트는 우리 마켓플레이스만 활성화한다. 외부 마켓플레이스는 단계 11 이 비활성화한다.
        if (-not $ours) { continue }

        $settings = Read-Json $settingsPath
        $known    = Read-Json $knownPath
        $a = Get-Prop (Get-Prop $settings 'extraKnownMarketplaces') $name
        $kr = Get-Prop $known 'marketplaces'; if ($null -eq $kr) { $kr = $known }
        $b = Get-Prop $kr $name

        $wrote = $false
        if (-not $UpdateOnly -and $null -ne $a -and (Get-Prop $a 'autoUpdate') -ne $true) {
            if (-not $WhatIfOnly) {
                $a | Add-Member -NotePropertyName 'autoUpdate' -NotePropertyValue $true -Force
                Save-Json $settings $settingsPath
            }
            $wrote = $true
        }
        if (-not $UpdateOnly -and $null -ne $b -and (Get-Prop $b 'autoUpdate') -ne $true) {
            if (-not $WhatIfOnly) {
                $b | Add-Member -NotePropertyName 'autoUpdate' -NotePropertyValue $true -Force
                Save-Json $known $knownPath
            }
            $wrote = $true
        }
        if ($wrote) { Note "자동 업데이트를 활성화했습니다: $name" }

        # 등록이 목록의 ref 를 받지 않으면 두 등록 파일에 ref 를 적는다. 등록을 지웠다가 다시 만들면 그 마켓플레이스에서
        # 설치한 플러그인이 모두 제거되므로 파일을 고친다. 이어지는 marketplace update 가 폴더를 그 브랜치로 다시 내려받는다.
        #
        # 그 브랜치가 GitHub 에 있는 것을 확인했을 때만 적는다. 없는 브랜치를 적으면 그 PC 의 업데이트가 모두 멈춘다.
        $switch = $ref -and -not (Test-MarketplaceRef $name $ref)
        $regLate = @(@($a, $b) | Where-Object { (Test-TakesRef $_) -and "$(Get-Prop (Get-Prop $_ 'source') 'ref')" -ne $ref })
        if ($switch -and $regLate.Count -gt 0 -and -not $WhatIfOnly -and
            (Test-RemoteBranch (Get-SourceUrl (Get-Prop $regLate[-1] 'source')) $ref) -ne $true) {
            Say "$name : GitHub 에서 $ref 브랜치를 확인하지 못해 등록을 그대로 둡니다."
            $switch = $false
            $ref = ''
        }
        if ($switch -and -not $WhatIfOnly) {
            if (Set-SourceRef $a $ref) { Save-Json $settings $settingsPath }
            if (Set-SourceRef $b $ref) { Save-Json $known $knownPath }
        }

        # 자동 업데이트를 활성화해 두어도 내려받은 마켓플레이스가 최신 commit 이 된다는 보장이 없어 여기서 직접 업데이트한다.
        # 근거는 설계 문서 「질문과 파일과 명령」에서 "설치된 플러그인이 최신 버전인지 보는 검사" 문단에 있다.
        if ($WhatIfOnly) {
            if ($switch) { Say "$name : 마켓플레이스 등록을 $ref 로 바꿉니다." }
            Say "$name : 마켓플레이스를 업데이트합니다."
            continue
        }
        $ok = Invoke-Claude @('plugin', 'marketplace', 'update', $name)
        $inUse = (-not $ok) -and (($script:LastOut -join "`n") -match 'because it is in use')
        if ($inUse -or ($ok -and $switch -and -not (Test-MarketplaceRef $name $ref))) {
            if ($switch -and (Get-Remaining) -lt 30) {
                # 폴더 안 git 업데이트를 시작할 시간이 없다. 실패가 아니라 미룬 것으로 적는다.
                [void]$script:Deferred.Add(1)
                continue
            }
            $ok = Update-CloneInPlace $name $ref
            if ($ok) { Say "$name : 내려받은 마켓플레이스 안에서 git 으로 업데이트했습니다." }
        }
        if ($ok) { $script:Refreshed = $true }

        # 마켓플레이스 업데이트는 세션마다 다시 시도한다(2026-10-12 사용자 결정). 단계 확인값을 적으면 그날 단계 1 이 보류된다.
        if ($switch -and -not (Test-MarketplaceRef $name $ref)) {
            Fail '1' "마켓플레이스 등록을 $ref 로 바꾸지 못했습니다: $name" -NoStuck
            $script:RefFailed = $true
            Add-MarketplaceFailure $name
        } else {
            if ($switch) { Note "마켓플레이스 등록을 $ref 로 바꿨습니다: $name" }
            if (-not $ok) { Fail '1' "마켓플레이스를 업데이트하지 못했습니다: $name" -NoStuck }
        }
    }
} catch { Fail '1' $_.Exception.Message }

# 업데이트한 시각을 적는다. 세션 점검 훅이 이 값을 보고 오랫동안 업데이트하지 않았는지 판정한다. GitHub 에
# 새 릴리즈가 없어 내려받은 마켓플레이스가 바뀌지 않을 때에도 이 값은 바뀌므로 알림이 되풀이되지 않는다.
if ($script:Refreshed) { $state['refreshed'] = (Get-Date -Format o) }
} else { Say '이 단계는 고칠 것이 없어 건너뜁니다.' }
Save-State

# ---------------------------------------------------------------- 단계 2
Show '2. 필수 플러그인을 동기화합니다.'
if (Want 2) {
try {
    $installed = Read-Json (Join-Path $pluginsDir 'installed_plugins.json')
    $settings  = Read-Json $settingsPath
    $installedOf = Get-Prop $installed 'plugins'
    $enabled     = Get-Prop $settings 'enabledPlugins'

    foreach ($id in @(if (-not $UpdateOnly) { $manifest.required })) {
        $entry = Get-Prop $installedOf $id
        $onDisk = $false
        if ($null -ne $entry) {
            foreach ($scope in @($entry)) {
                $p = Get-Prop $scope 'installPath'
                if ($p -and (Test-Path -LiteralPath $p)) { $onDisk = $true }
            }
        }

        if (-not $onDisk) {
            # 설치되지 않은 것에만 install 을 쓴다. install 은 사용자가 비활성화해 둔 값을 true 로 덮는다.
            #
            # 플러그인 ID 가 바뀐 플러그인이 이 분기로 온다. 새 플러그인 ID 에는 활성화 항목이 없어 "설치되지 않음" 으로
            # 판정되기 때문이다. 그때 사용자가 이전 플러그인 ID 를 비활성화해 두었다면 install 이 그 뜻을 조용히
            # 뒤집는다. 활성화 자체는 회사가 필수로 정했으니 맞지만, 알리지 않고 지나가면 아래
            # '다시 활성화한 것' 이 비어 사용자가 자기 결정이 뒤집힌 줄 모른다.
            # replacedBy 는 플러그인 ID 하나이거나 여러 개(배열)다. 여러 개면 그 가운데 이 플러그인이 있는지 본다.
            $wasOff = $false
            foreach ($rp in @($manifest.retiredPlugins)) {
                if (@(Get-Prop $rp 'replacedBy') -notcontains $id) { continue }
                $oldId = Get-Prop $rp 'id'
                if ($oldId -and (Get-Prop $enabled $oldId) -eq $false) { $wasOff = $true }
            }
            if (Invoke-Claude @('plugin', 'install', $id)) {
                Note "플러그인을 설치했습니다: $id"
                $script:Restart = $true
                if ($wasOff) { [void]$script:Reenab.Add("$id (이전 이름일 때 비활성화해 두셨던 것입니다)") }
            }
            else { Fail '2' "설치에 실패했습니다: $id" }
            continue
        }

        if ((Get-Prop $enabled $id) -ne $true) {
            if (Invoke-Claude @('plugin', 'enable', $id)) {
                Note "비활성화되어 있던 필수 플러그인을 다시 활성화했습니다: $id"
                $script:Restart = $true
                [void]$script:Reenab.Add($id)
            } else { Fail '2' "다시 활성화하지 못했습니다: $id" }
        }
    }

    # 권장은 플러그인마다 한 번만 설치한다. 설치했거나 이미 있던 것은 suggestedDone 에 적고, 사용자가
    # 나중에 제거해도 다시 설치하지 않는다. uninstall 은 흔적을 모두 삭제해 제거한 것과 처음 보는 것이
    # 구별되지 않으므로 이 기록이 유일한 근거다. 설치에 실패한 것만 다음에 다시 시도한다.
    #
    # 권장 항목은 플러그인 ID 이거나 { "id": <플러그인 ID>, "follows": <이전 플러그인 ID> } 다. follows 는 이전 권장
    # 플러그인을 이어받는 새 플러그인에 적고, 사용자가 이전 플러그인에 내린 결정을 새 플러그인에도 그대로 적용한다.
    # 이전 플러그인을 제거했으면(suggestedDone 에 있고 설치되어 있지 않음) 새 플러그인도 설치하지 않고 처리한 것으로 적는다.
    # 이전 플러그인을 비활성화해 두었으면 새 플러그인을 설치한 뒤 비활성화한다(2026-09-29 사용자 결정: 비활성화한 권장 플러그인은 그대로 둔다).
    #
    # 이전 플러그인이 설치되어 있는지는 설치 기록의 설치 폴더가 실제로 있는지로 본다(필수·폐기 판정과 같은 기준).
    # 설치 기록 파일(installed_plugins.json)이 아예 없으면 판정 근거가 없으므로 이번에는 설치하지 않고 suggestedDone 에도 적지 않는다.
    #
    # 새 플러그인을 설치한 뒤 비활성화에 실패하면 suggestedDone 에 적지 않고 플러그인 ID 를 followsOff 에 적는다.
    # 이전 플러그인은 단계 3 이 곧 제거하므로, 다음 동기화는 이전 플러그인을 다시 보지 않고 이 기록만 보고 비활성화를 다시 시도한다.
    $done = @(Get-SuggestedDone $state)
    $offLeft = @(if ($state.ContainsKey('followsOff')) { $state['followsOff'].Split(';') | Where-Object { $_ } })
    $ipFileHere = Test-Path -LiteralPath (Join-Path $pluginsDir 'installed_plugins.json')
    foreach ($item in @(if (-not $UpdateOnly) { $manifest.suggested })) {
        if ($item -is [string]) { $id = $item; $follows = '' }
        else { $id = "$(Get-Prop $item 'id')"; $follows = "$(Get-Prop $item 'follows')" }
        if (-not $id) { continue }
        if ($done -contains $id) { $offLeft = @($offLeft | Where-Object { $_ -ne $id }); continue }
        if ($offLeft -contains $id) {
            # 지난 동기화에서 비활성화하지 못한 플러그인이다. 설치 기록 파일이 아예 없으면 제거했는지 알 수 없으므로
            # 이번에는 판단하지 않고 followsOff 에 남긴다.
            if (-not $ipFileHere) {
                Say "$id : 설치 기록 파일이 없어 설치 여부를 알 수 없습니다. 다음 동기화에서 다시 판단합니다."
                continue
            }
            # 설치 폴더가 실제로 없으면 사용자가 제거한 것으로 보고, 사용자가 이미 비활성화해 두었으면 그대로 두고 처리한 것으로 적는다.
            $here = $false
            foreach ($scope in @(Get-Prop $installedOf $id)) {
                $p = Get-Prop $scope 'installPath'
                if ($p -and (Test-Path -LiteralPath $p)) { $here = $true }
            }
            if (-not $here -or (Get-Prop $enabled $id) -eq $false) {
                $done += $id
                $offLeft = @($offLeft | Where-Object { $_ -ne $id })
                continue
            }
            if (Invoke-Claude @('plugin', 'disable', $id) -Optional) {
                Note "이어받는 $follows 를 비활성화해 두셔서 권장 플러그인도 비활성화했습니다: $id"
                $script:Restart = $true
                $done += $id
                $offLeft = @($offLeft | Where-Object { $_ -ne $id })
            }
            else { Fail '2' "권장 플러그인을 비활성화하지 못했습니다: $id. 직접 비활성화하려면 claude plugin disable $id 를 실행해 주십시오." -NoStuck }
            continue
        }
        if ($null -ne (Get-Prop $installedOf $id)) { $done += $id; continue }
        $keepOff = $false
        if ($follows) {
            if (-not $ipFileHere) {
                Say "$id : 설치 기록 파일이 없어 이어받는 $follows 의 설치 여부를 알 수 없습니다. 다음 동기화에서 다시 판단합니다."
                continue
            }
            $prevHere = $false
            foreach ($scope in @(Get-Prop $installedOf $follows)) {
                $p = Get-Prop $scope 'installPath'
                if ($p -and (Test-Path -LiteralPath $p)) { $prevHere = $true }
            }
            if (-not $prevHere -and $done -contains $follows) {
                Say "$id : 이어받는 $follows 를 제거해 두셔서 설치하지 않습니다."
                $done += $id
                continue
            }
            $keepOff = $prevHere -and ((Get-Prop $enabled $follows) -eq $false)
        }
        if (Invoke-Claude @('plugin', 'install', $id) -Optional) {
            Note "권장 플러그인을 설치했습니다: $id"
            $script:Restart = $true
            if ($keepOff) {
                if (Invoke-Claude @('plugin', 'disable', $id) -Optional) {
                    Note "이어받는 $follows 를 비활성화해 두셔서 권장 플러그인도 비활성화했습니다: $id"
                    $done += $id
                }
                else {
                    # 다시 설치하지 않도록 followsOff 에 적고, 다음 동기화가 비활성화만 다시 시도한다.
                    $offLeft += $id
                    Fail '2' "권장 플러그인을 비활성화하지 못했습니다: $id. 직접 비활성화하려면 claude plugin disable $id 를 실행해 주십시오." -NoStuck
                }
            }
            else { $done += $id }
        }
        else { Fail '2' "권장 플러그인 설치에 실패했습니다: $id" -NoStuck }
    }
    # 권장 목록에서 빠진 플러그인은 다시 시도하지 않는다. 업데이트만 하는 동기화는 목록을 보지 않았으므로 줄이지 않는다.
    if (-not $UpdateOnly) {
        $listed = @(foreach ($item in @($manifest.suggested)) { if ($item -is [string]) { $item } else { "$(Get-Prop $item 'id')" } })
        $offLeft = @($offLeft | Where-Object { $listed -contains $_ })
    }
    if (-not $WhatIfOnly) {
        $state['suggestedDone'] = ($done -join ';')
        if ($offLeft.Count) { $state['followsOff'] = (@($offLeft | Select-Object -Unique) -join ';') } else { $state.Remove('followsOff') }
    }

    # 우리 마켓플레이스에서 온 플러그인의 설치된 버전이 릴리즈된 버전보다 낮으면 업데이트한다. 자동 업데이트가 해 주기로 되어
    # 있는 일인데 실제로는 멈추는 것을 확인했다. install 은 이미 설치된 것에 쓰지 않는다.
    # 사용자가 비활성화해 둔 값을 true 로 덮기 때문이고, 버전만 바꾸는 것은 update 다.
    $ipPath = Join-Path $pluginsDir 'installed_plugins.json'
    $ipOf = Get-Prop (Read-Json $ipPath) 'plugins'
    function Test-ReplacedOnDisk([string]$Id) {
        # 폐기 목록의 이 플러그인 항목에 적힌 대체 플러그인이 모두 설치 폴더에 있으면 $true 다. 단계 3 과 같은 기준이다.
        $rp = @($manifest.retiredPlugins | Where-Object { (Get-Prop $_ 'id') -eq $Id }) | Select-Object -First 1
        if ($null -eq $rp) { return $false }
        $by = @(Get-Prop $rp 'replacedBy' | Where-Object { $_ })
        if ($by.Count -eq 0) { return $false }
        $ipNowOf = Get-Prop (Read-Json $ipPath) 'plugins'
        foreach ($b in $by) {
            $onDisk = $false
            foreach ($scope in @(Get-Prop $ipNowOf $b)) {
                $pth = Get-Prop $scope 'installPath'
                if ($pth -and (Test-Path -LiteralPath $pth)) { $onDisk = $true }
            }
            if (-not $onDisk) { return $false }
        }
        return $true
    }
    foreach ($mk in @($manifest.marketplaces)) {
        if ((Get-Prop $mk 'ours') -ne $true) { continue }
        $mkName = Get-Prop $mk 'name'
        $ref = "$(Get-Prop $mk 'ref')"
        # 등록을 ref 로 바꾸지 못한 PC 의 폴더에는 릴리즈하지 않은 내용이 있다. 거기서 업데이트하지 않는다.
        if ($ref -and -not (Test-MarketplaceRef $mkName $ref)) { continue }
        $released = Get-ReleasedVersion (Join-Path (Join-Path $pluginsDir 'marketplaces') $mkName)
        if (-not $released -or $null -eq $ipOf) { continue }
        foreach ($pluginId in @($ipOf.PSObject.Properties.Name)) {
            if (-not $pluginId.EndsWith("@$mkName")) { continue }
            # 프로젝트 범위로 설치한 것은 그 프로젝트의 몫이다. --scope 를 적지 않으면 명령이 프로젝트 범위를 먼저 고른다.
            $old = @(Get-Prop $ipOf $pluginId | Where-Object { @($null, 'user') -contains (Get-Prop $_ 'scope') } |
                     ForEach-Object { "$(Get-Prop $_ 'version')" } | Where-Object { Test-OlderVersion $_ $released })
            if ($old.Count -eq 0) { continue }
            # 폐기 목록에 있고 대체 플러그인이 모두 설치 폴더에 있는 이전 플러그인은 업데이트하지 않는다. 단계 3 이 곧바로
            # 제거하고, 마켓플레이스에서 빠진 뒤에는 업데이트가 실패해 같은 실패를 세션마다 다시 알리게 되기 때문이다
            # (설계 2026-12-16 8.3 「다음 릴리즈 전까지 동기화하지 않은 PC」). 대체가 아직 없으면 지금처럼 업데이트한다.
            if (Test-ReplacedOnDisk $pluginId) { continue }
            $ok = Invoke-Claude @('plugin', 'update', $pluginId, '--scope', 'user')
            if ($WhatIfOnly) { continue }
            # 명령의 성공 여부가 아니라 설치 기록의 버전으로 확인한다. 명령이 성공했으면 기록이 바뀔 때까지 3초까지 기다리고,
            # 실패했으면 다른 프로그램이 먼저 업데이트했는지 한 번만 본다.
            $entry = Wait-PluginVersion $pluginId $released $(if ($ok) { 3 } else { 0 })
            $ok = $null -ne $entry
            if ($ok) {
                Note "플러그인을 새 버전으로 업데이트했습니다: $pluginId" -Moved
                $script:Restart = $true
                [void]$script:Moved.Add(@{ Id = $pluginId; Old = (Get-OldVersionText $old); New = $released })
                # 지금 실행 중인 이 파일은 이전 버전이라 자기 폴더의 사내 지침도 이전 버전이다. 설치를 확인한 뒤 새 버전
                # 폴더에서 바로 복사한다. 실패해도 다음 세션의 단계 6 이 복사하므로 업데이트 실패로 적지 않는다.
                if ($pluginId -eq "kw-control-tower@$mkName") {
                    $newTpl = Join-Path "$(Get-Prop $entry 'installPath')" 'templates'
                    try {
                        if (Test-Path -LiteralPath (Join-Path $newTpl 'claude-md-ko.md')) { $script:NewTemplates = $newTpl; Copy-AxFiles $newTpl }
                    } catch { Say "새 버전의 사내 지침을 복사하지 못했습니다. 다음 세션에서 복사합니다: $($_.Exception.Message)" }
                }
            }
            else {
                Fail '2' "플러그인을 업데이트하지 못했습니다: $pluginId" -Covered
                [void]$script:UpdateFailed.Add(@{ Kind = 'plugin'; Id = $pluginId; Mk = $mkName; Old = (Get-OldVersionText $old); Target = $released })
            }
        }
    }
    # 내려받은 마켓플레이스가 세션 점검 훅이 전달한 GitHub 의 commit 인지 확인한다. 마켓플레이스 업데이트에 실패해 이전
    # 릴리즈에 머물면 위 반복은 설치된 버전과 같다고 보고 지나가므로 여기서 실패로 적는다.
    $remoteOf = @{}
    foreach ($pair in ("$env:KWCT_REMOTE_HEAD" -split ';')) {
        $i = $pair.IndexOf('=')
        if ($i -gt 0) { $remoteOf[$pair.Substring(0, $i)] = $pair.Substring($i + 1) }
    }
    if ($remoteOf.Count -gt 0 -and -not $WhatIfOnly) {
        foreach ($mkName in @($remoteOf.Keys)) {
            $head = Get-MarketplaceHead (Join-Path (Join-Path $pluginsDir 'marketplaces') $mkName)
            if (-not $head -or (-not $remoteOf[$mkName].StartsWith($head) -and -not $head.StartsWith($remoteOf[$mkName]))) {
                Add-MarketplaceFailure $mkName
                # 실패로도 적는다. 설치기의 '완료하지 못한 것' 에 남고 종료 코드가 1 이 된다.
                Fail '2' "마켓플레이스를 GitHub 의 release_AX 로 업데이트하지 못했습니다: $mkName" -Covered
            }
            # 이 스크립트의 이전 버전은 GitHub 의 같은 최신 commit 으로 실패하면 이 항목을 적고 새 버전이 생길 때까지 재시도하지 않았다.
            # 이제 세션마다 다시 시도하므로(2026-10-12 사용자 결정) 남은 기록을 삭제한다.
            $state.Remove("stuck-$mkName")
        }
    }
} catch { Fail '2' $_.Exception.Message }
} else { Say '이 단계는 고칠 것이 없어 건너뜁니다.' }
Save-State

# ---------------------------------------------------------------- 단계 3
Show '3. 더 이상 쓰지 않는 플러그인과 마켓플레이스를 정리합니다.'
if (Want 3) {
try {
    # 플러그인을 먼저 제거하고 마켓플레이스를 나중에 제거한다. 마켓플레이스를 먼저 제거하면 그 플러그인을
    # 이름으로 호출할 수 없다.
    $installed = Read-Json (Join-Path $pluginsDir 'installed_plugins.json')
    $settings  = Read-Json $settingsPath
    $installedOf = Get-Prop $installed 'plugins'
    $enabled     = Get-Prop $settings 'enabledPlugins'

    foreach ($p in @($manifest.retiredPlugins)) {
        $id = Get-Prop $p 'id'
        if (-not $id) { continue }
        if (-not ((Get-Prop $installedOf $id) -or ($null -ne (Get-Prop $enabled $id)))) { continue }

        # 대체가 확인된 뒤에만 제거한다. 먼저 제거하고 설치가 실패하면 그 플러그인이 아예
        # 없는 PC 가 된다(2026-09-06 이 PC 에서 문서 스킬이 그렇게 사라졌다).
        # replacedBy 는 플러그인 ID 하나이거나 여러 개(배열)다. 기능이 둘로 나뉜 플러그인은 여러 개를 적고,
        # 그 플러그인이 모두 설치 폴더에 있을 때만 제거한다. 하나라도 없으면 그 기능이 빠진 PC 가 된다.
        $by = @(Get-Prop $p 'replacedBy' | Where-Object { $_ })
        if ($by.Count -gt 0) {
            $ipNowOf = Get-Prop (Read-Json (Join-Path $pluginsDir 'installed_plugins.json')) 'plugins'
            $notYet = @($by | Where-Object {
                $onDisk = $false
                foreach ($scope in @(Get-Prop $ipNowOf $_)) {
                    $pth = Get-Prop $scope 'installPath'
                    if ($pth -and (Test-Path -LiteralPath $pth)) { $onDisk = $true }
                }
                -not $onDisk
            })
            if ($notYet.Count -gt 0) {
                Say "$id : 대체할 $($notYet -join ', ') 가 아직 설치되지 않아 그대로 둡니다."
                continue
            }
        }

        if (Invoke-Claude @('plugin', 'uninstall', $id)) { Note "플러그인을 제거했습니다: $id"; $script:Restart = $true }
        else { Fail '3' "제거하지 못했습니다: $id" }
    }

    foreach ($mk in @($manifest.retiredMarketplaces)) {
        $name = Get-Prop $mk 'name'
        if (-not $name) { continue }
        $settings = Read-Json $settingsPath
        $known    = Read-Json $knownPath
        $kr = Get-Prop $known 'marketplaces'; if ($null -eq $kr) { $kr = $known }
        $present = ($null -ne (Get-Prop (Get-Prop $settings 'extraKnownMarketplaces') $name)) -or ($null -ne (Get-Prop $kr $name))

        # 그 마켓플레이스에서 온 플러그인이 아직 설치되어 있으면 등록을 제거하지 않는다. 위의 플러그인
        # 분기가 대체할 플러그인을 찾지 못해 건너뛰었을 때 여기서만 제거하면, 이전 플러그인은 설치된 채
        # 마켓플레이스만 사라진 PC 가 된다. 플러그인과 같은 대체 확인을 마켓플레이스에도 적용한다.
        $ipNow = Read-Json (Join-Path $pluginsDir 'installed_plugins.json')
        $ipOf  = Get-Prop $ipNow 'plugins'
        $left  = @()
        if ($null -ne $ipOf) { $left = @($ipOf.PSObject.Properties.Name | Where-Object { $_ -like "*@$name" }) }
        if ($left.Count -gt 0) {
            Say "$name : 이 마켓플레이스에서 온 $($left -join ', ') 가 아직 설치되어 있어 그대로 둡니다."
            continue
        }

        if ($present) {
            if (Invoke-Claude @('plugin', 'marketplace', 'remove', $name)) { Note "마켓플레이스를 제거했습니다: $name" }
            else { Fail '3' "마켓플레이스를 제거하지 못했습니다: $name" }
        }
    }
} catch { Fail '3' $_.Exception.Message }
} else { Say '이 단계는 고칠 것이 없어 건너뜁니다.' }
Save-State

# ---------------------------------------------------------------- 단계 4
Show '4. 파이썬 라이브러리를 동기화합니다.'
if (Want 4) {
try {
    $req = Join-Path $root 'requirements.txt'
    if (-not (Test-Path -LiteralPath $req)) { throw "라이브러리 목록 없음: $req" }
    $newHash = Get-CheapHash $req
    if ($state['requirements'] -eq $newHash) {
        # 지난번에 이 라이브러리 목록으로 설치했다. 점검도 같은 확인값으로 판정한다.
        Say '라이브러리 목록대로 이미 설치되어 있습니다.'
    } else {
        $py = (Get-Command python -ErrorAction SilentlyContinue)
        if ($null -eq $py) { throw '파이썬 찾기 실패: PATH 에 python 없음' }
        if ($WhatIfOnly) {
            Say "[미리보기] $($py.Source) -m pip install -r $req"
        } else {
            # pip 은 이미 설치된 것마다 한 줄씩 출력해 요약을 가린다. 출력 없이 실행하고 실패했을 때만 보여 준다.
            # 연결되지 않을 때 재시도로 수십 초를 쓰지 않게 대기와 재시도를 줄인다. 세션 점검 훅의 제한 시간으로는 pip 을 중단할 수 없다.
            $pipOut = & $py.Source -m pip install --quiet --disable-pip-version-check --timeout 10 --retries 1 -r $req 2>&1
            if ($LASTEXITCODE -ne 0) {
                foreach ($l in $pipOut) { Say $l }
                throw "pip 실패: 종료 코드 $LASTEXITCODE"
            }
            Note '파이썬 라이브러리를 라이브러리 목록에 맞게 설치했습니다.'
            $state['requirements'] = $newHash
        }
    }
} catch { Fail '4' $_.Exception.Message }
} else { Say '이 단계는 고칠 것이 없어 건너뜁니다.' }
Save-State

# ---------------------------------------------------------------- 단계 5
Show '5. PYTHONUTF8 을 확인합니다.'
if (Want 5) {
try {
    # 점검이 "비어 있다" 를 목록과 다른 곳으로 보므로 같은 규칙이어야 알림이 멈춘다.
    $now = [Environment]::GetEnvironmentVariable('PYTHONUTF8', 'User')
    switch (Resolve-Utf8Action $now) {
        'set'  {
            if (-not $WhatIfOnly) { [Environment]::SetEnvironmentVariable('PYTHONUTF8', '1', 'User') }
            Note 'PYTHONUTF8 을 1 로 설정했습니다.'
        }
        'keep' { Say "이미 $now 입니다. 그대로 둡니다." }
        'fail' { Fail '5' "값이 '$now' 입니다. 직접 1 이나 0 으로 수정해 주십시오." }
    }
} catch { Fail '5' $_.Exception.Message }
} else { Say '이 단계는 고칠 것이 없어 건너뜁니다.' }
Save-State

# ---------------------------------------------------------------- 단계 6
Show '6. CLAUDE.md 의 원문을 정리하고 AX 블록과 전역 메모리 블록을 동기화합니다.'
if (Want 6) {

try {
    $tplDir = Join-Path $root 'templates'
    $tpl    = Join-Path $tplDir 'claude-md-ko.md'
    if (-not (Test-Path -LiteralPath $tpl)) { throw "사내 지침 템플릿 없음: $tpl" }

    $utf8 = New-Object System.Text.UTF8Encoding($false)

    # 삭제 함수와 판정 규칙을 불러온다. 이 파일의 단독 실행 분기는 불러올 때 실행되지 않는다.
    # 점검 훅과 삭제 스크립트가 같은 규칙을 쓰므로 판정을 여기서 다시 만들지 않는다.
    . (Join-Path $root 'scripts\claude-md-clean.ps1')

    # 블록이 @import 로 불러오는 파일을 먼저 복사하고 그다음에 블록을 쓴다. 순서가 반대면
    # 블록이 아직 없는 파일을 가리키는 세션이 생기고, @import 는 없는 파일을 알리지 않는다.
    $target = Join-Path $userHome '.claude\CLAUDE.md'
    # 세션 점검 훅도 Get-AxCopies 로 같은 복사본 목록을 대조한다.
    Copy-AxFiles $(if ($script:NewTemplates) { $script:NewTemplates } else { $tplDir })

    $lock   = "$target.lock"

    # 잠금 방식을 disciplined-coder 와 맞춘다. 같은 파일을 두 플러그인이 고치므로 동시에
    # 고치지 않아야 한다. 방식은 폴더를 만드는 것이 곧 잠그는 것이고, .gate 폴더를
    # 따로 두어 잠금의 경과 시간을 확인하는 시점과 강제로 가져오는 시점 사이에 다른 쪽이 끼어들지 않게 한다.
    $token = [guid]::NewGuid().ToString('n')
    $held  = $false
    if (-not $WhatIfOnly) {
        $gateMiss = 0
        for ($tick = 0; $tick -lt 600; $tick++) {
            $gate = "$lock.gate"
            try {
                New-Item -ItemType Directory -Path $gate -ErrorAction Stop | Out-Null
                $gateMiss = 0
                try {
                    New-Item -ItemType Directory -Path $lock -ErrorAction Stop | Out-Null
                    [System.IO.File]::WriteAllText((Join-Path $lock 'heldsince'), [string][int][double]::Parse((Get-Date -UFormat %s)))
                    [System.IO.File]::WriteAllText((Join-Path $lock 'owner'), $token)
                    $held = $true
                } catch {
                    # 다른 쪽이 이미 잠금을 사용 중이다. 10초를 넘게 사용 중이면 강제로 가져온다.
                    $born = 0
                    try { $born = [int](Get-Content -LiteralPath (Join-Path $lock 'heldsince') -ErrorAction Stop) } catch { }
                    $now = [int][double]::Parse((Get-Date -UFormat %s))
                    if ($born -eq 0 -or ($now - $born) -ge 10) { Remove-Item -LiteralPath $lock -Recurse -Force -ErrorAction SilentlyContinue }
                }
                Remove-Item -LiteralPath $gate -Recurse -Force -ErrorAction SilentlyContinue
            } catch {
                # 다른 쪽이 .gate 폴더를 만든 채 종료되면 .gate 폴더가 남는다. .gate 폴더는 잠금을 가져오는 순간에만 사용하므로
                # 연속으로 200번(약 10초) 만들지 못하면 남은 것으로 보고 삭제한다.
                $gateMiss++
                if ($gateMiss -ge 200) { Remove-Item -LiteralPath $gate -Recurse -Force -ErrorAction SilentlyContinue; $gateMiss = 0 }
                Start-Sleep -Milliseconds 50; continue
            }
            if ($held) { break }
            Start-Sleep -Milliseconds 50
        }
        if (-not $held) { throw "CLAUDE.md 잠금 실패: $lock" }
    }

    try {
        # 먼저 블록 밖 원문을 지운다. 지운 줄은 백업과 옮길내용 폴더에 남는다. 미리보기는 아무것도 쓰지 않는다.
        # 삭제 전에 지울 줄이 있는지 센다. 결과 문구는 실제로 지웠을 때만 쓴다.
        $removedCount = 0
        if (Test-Path -LiteralPath $target) { $removedCount = (Get-ClaudeMdVerdict (Read-ClaudeMdText $target)).Removed.Count }
        $cleanLines = @(Invoke-ClaudeMdClean -Target $target -BackupDir (Join-Path $cfg 'kw-control-tower-backups') `
            -MoveDir (Join-Path $cfg 'global-memory\_옮길내용') -WhatIfOnly:$WhatIfOnly)
        foreach ($l in $cleanLines) { Note $l }

        # 파일에 실제로 있는 것($fileNow)과 고쳐 나가는 것($original)을 구분한다.
        # 둘을 한 변수로 두면, 메모리에서 고친 뒤 그 고친 것과 결과를 비교하게 되어
        # "이미 같다" 로 끝나고 파일은 고쳐지지 않는다.
        # 삭제 뒤의 파일을 다시 읽는다. 미리보기는 파일이 그대로이므로 지운 뒤의 모양을 판정 함수로 계산한다.
        # 줄마다 UTF-8 또는 CP949 로 읽는다(Read-ClaudeMdText). 블록 안에 남은 CP949 @import 줄을 UTF-8 로만
        # 읽으면 깨진 글자로 바뀐 채 다시 쓰인다.
        $fileNow = ''
        if (Test-Path -LiteralPath $target) { $fileNow = Read-ClaudeMdText $target }
        $original = $fileNow
        if ($WhatIfOnly -and $fileNow -and $removedCount -gt 0) { $original = (Get-ClaudeMdVerdict $fileNow).Kept }

        # 이전 버전은 금지어 목록을 AX 블록 바깥의 공용 블록으로 불러왔다. 금지어 목록은 이제
        # disciplined-coder 가 불러오므로, kw-ax 복사본을 가리키는 공용 블록이 남아 있으면 삭제한다.
        $reShared = '(?ms)^#\s*BEGIN korean-banned-words\b[^\r\n]*\r?\n@kw-ax/korean-banned-words\.md\r?\n#\s*END korean-banned-words[^\r\n]*(\r?\n)?'
        if ($original -match $reShared) {
            $original = [regex]::Replace($original, $reShared, '') -replace '(\r?\n){3,}', '$1$1'
            Note 'CLAUDE.md 에서 이전 금지어 공용 블록을 삭제합니다. 금지어 목록은 이제 disciplined-coder 가 불러옵니다.'
        }

        # 템플릿의 줄바꿈은 git 이 파일을 어떻게 내려받았는지에 따라 달라진다. 그대로 쓰면 PC 마다
        # 한 번씩 줄바꿈만 바꾸는 불필요한 쓰기를 하고, 파일의 줄바꿈이 섞이게 된다.
        # 대상 파일이 쓰는 줄바꿈에 맞춘다. 파일이 없으면 윈도우 기본인 CRLF 다.
        $nl = "`r`n"
        if ($fileNow -and ([regex]::Matches($fileNow, "`r`n").Count -eq 0)) { $nl = "`n" }
        function ConvertTo-FileNewLine([string]$Text) {
            $t = ($Text -replace "`r`n", "`n")
            if ($nl -eq "`r`n") { $t = ($t -replace "`n", "`r`n") }
            return $t
        }

        # 시작 표시 줄과 끝 표시 줄은 영문으로 된 앞부분으로만 찾는다. 뒤는 한국어라 괄호 안 문구가 바뀌어도 찾을 수 있다.
        # 점검 훅의 판정 함수처럼 # 앞뒤 공백과 단어 사이 공백 여러 개도 받는다. 안 받으면
        # 판정이 남긴 블록을 못 찾아 하나 더 붙인다. 공백은 줄을 넘지 않는 문자로만 받는다.
        function Set-ManagedBlock([string]$Text, [string]$Name, [string]$Block, [string]$Label) {
            # 이름 뒤는 공백이나 줄 끝이어야 한다. AX-old 같은 다른 이름의 블록을 우리 것으로 보지 않는다.
            # 공백은 판정 함수의 \s 와 같되 줄을 넘지 않는 문자만 받는다.
            $ws = '[^\S\r\n]'
            $beginRe = "(?m)^$ws*#$ws*BEGIN$ws+$([regex]::Escape($Name))(?=\s|`$)"
            $re = "(?ms)^$ws*#$ws*BEGIN$ws+$([regex]::Escape($Name))(?=\s|`$).*?^$ws*#$ws*END$ws+$([regex]::Escape($Name))(?=\s|`$)[^\r\n]*"

            # 시작 표시 줄이 짝보다 많으면 고치지 않는다. 다른 블록 안에 우리 시작 표시 줄이 끼어 있으면
            # 아래 정규식이 그 줄부터 우리 끝 표시 줄까지를 한 블록으로 보고, 사이의 다른 블록을 통째로 지운다.
            # 블록 수는 1개로 맞으므로 블록을 세는 검사로는 이것을 잡을 수 없다.
            $opens = @([regex]::Matches($Text, $beginRe)).Count
            $pairs = @([regex]::Matches($Text, $re)).Count
            if ($opens -gt $pairs) {
                throw "CLAUDE.md 의 $Label 시작 표시 줄이 끝 표시 줄과 짝이 맞지 않거나 다른 블록 안에 있어 파일을 고치지 않았습니다."
            }

            # 블록이 둘 이상이면 먼저 하나로 줄인다. 그렇지 않으면 아래 정규식이 첫 블록만
            # 보고 "이미 같다" 로 끝나, 중복이 조용히 남는다. 삭제하는 것은 우리 시작 표시 줄과 끝 표시 줄 사이뿐이라
            # 사용자가 쓴 것은 수정하지 않는다. 첫 블록을 남기고 뒤의 블록을 제거한다.
            $blocks = @([regex]::Matches($Text, $re))
            if ($blocks.Count -gt 1) {
                for ($i = $blocks.Count - 1; $i -ge 1; $i--) {
                    $Text = $Text.Remove($blocks[$i].Index, $blocks[$i].Length)
                }
                $Text = ($Text -replace '(\r?\n){3,}', ($nl + $nl))
                Note "CLAUDE.md 에 $Label 블록이 $($blocks.Count) 개 있어 하나로 줄였습니다."
            }

            if ($Text -match $re) {
                $merged = [regex]::Replace($Text, $re, { $Block })
                $mode = '고쳤습니다'
            } elseif ($Text.Trim()) {
                $merged = $Text.TrimEnd() + $nl + $nl + $Block + $nl
                $mode = '뒤에 붙였습니다'
            } else {
                $merged = $Block + $nl
                $mode = '새로 만들었습니다'
            }
            return @{ Text = $merged; Mode = $mode; Re = $re }
        }

        $ax = Set-ManagedBlock $original 'AX' (ConvertTo-FileNewLine (Get-AxBlock)) 'AX'
        $gm = Set-ManagedBlock $ax.Text 'global-memory' (ConvertTo-FileNewLine (Get-GlobalMemoryBlock)) '전역 메모리'
        $merged = $gm.Text
        # 한쪽 블록만 바뀌었을 때 다른 쪽 문구가 나오지 않게, 각 블록이 실제로 바뀌었는지는 앞 단계 결과와 대조한다.
        $axChanged = ($ax.Text -ne $original)
        $gmChanged = ($gm.Text -ne $ax.Text)

        # 블록이 불러오는 목차를 블록보다 먼저 만든다. @import 는 없는 파일을 알리지 않는다.
        # 전역 메모리 목차는 없을 때만 만든다. 있으면 사용자와 클로드가 고친 것이므로 건드리지 않는다.
        $memIndex = Join-Path $cfg 'global-memory\MEMORY.md'
        if (-not (Test-Path -LiteralPath $memIndex)) {
            if ($WhatIfOnly) { Say "[미리보기] $memIndex 를 빈 목차로 만듭니다." }
            else {
                New-Item -ItemType Directory -Force -Path (Split-Path -Parent $memIndex) | Out-Null
                [System.IO.File]::WriteAllText($memIndex, '# 전역 메모리 목차', $utf8)
                Note "$memIndex 를 빈 목차로 만들었습니다."
            }
        }

        if ($merged -eq $fileNow) { Say '이미 템플릿과 같습니다.' }
        elseif ($WhatIfOnly) {
            if ($axChanged) { Say "[미리보기] CLAUDE.md 의 AX 블록을 $($ax.Mode)" }
            if ($gmChanged) { Say "[미리보기] CLAUDE.md 의 전역 메모리 블록을 $($gm.Mode)" }
        }
        else {
            # 쓰기 전에 결과를 확인한다. 블록이 하나가 아니면 다음 실행이 자기 블록을 찾지
            # 못해 블록을 하나 더 붙인다. 사용자 파일이라 그렇게 두느니 쓰지 않는다.
            foreach ($b in @(@{ N = 'AX'; R = $ax.Re }, @{ N = '전역 메모리'; R = $gm.Re })) {
                $count = @([regex]::Matches($merged, $b.R)).Count
                if ($count -ne 1) { throw "$($b.N) 블록 수 오류: 1개여야 하나 $count 개 (CLAUDE.md 수정하지 않음)" }
            }

            if ($fileNow) { [System.IO.File]::WriteAllText("$target.bak", $fileNow, $utf8) }
            [System.IO.File]::WriteAllText($target, $merged, $utf8)

            # 쓴 뒤에도 확인한다. 백업이 있으니 되돌릴 수 있고, 조용히 망가뜨리는 것보다
            # 무엇이 잘못됐는지 말하는 편이 낫다.
            $after = Read-ClaudeMdText $target
            foreach ($b in @(@{ N = 'AX'; R = $ax.Re }, @{ N = '전역 메모리'; R = $gm.Re })) {
                if (@([regex]::Matches($after, $b.R)).Count -ne 1) {
                    throw "쓴 뒤 $($b.N) 블록 수 오류: 1개 아님 (백업: $target.bak)"
                }
            }
            if ($axChanged) { Note ("CLAUDE.md 의 AX 블록을 $($ax.Mode)." + $(if ($removedCount -gt 0) { ' 블록 밖 원문은 삭제 단계에서 정리했습니다.' } else { '' })) }
            if ($gmChanged) { Note "CLAUDE.md 의 전역 메모리 블록을 $($gm.Mode)." }
        }

    } finally {
        if ($held) {
            $owner = ''
            try { $owner = (Get-Content -LiteralPath (Join-Path $lock 'owner') -Raw -ErrorAction Stop).Trim() } catch { }
            # 다른 쪽이 강제로 가져간 잠금을 내 것으로 알고 삭제하지 않는다.
            if ($owner -eq $token) { Remove-Item -LiteralPath $lock -Recurse -Force -ErrorAction SilentlyContinue }
        }
    }
} catch { Fail '6' $_.Exception.Message }
} else { Say '이 단계는 고칠 것이 없어 건너뜁니다.' }
Save-State

# ---------------------------------------------------------------- 단계 7
Show '7. 이전에 복사해 둔 스킬과 더 이상 쓰지 않는 훅 연결을 정리합니다.'
if (Want 7) {
try {
    $skillsRoot = Join-Path $cfg 'skills'
    foreach ($s in @($manifest.retiredSkills)) {
        $name = Get-Prop $s 'name'
        $by   = Get-Prop $s 'replacedBy'
        if ([string]::IsNullOrEmpty($name)) { continue }
        # 이름은 허용 목록으로 검사한다. 거부 목록과 달리 예상하지 못한 이름이 통과하지 않는다.
        if ($name -notmatch '^[A-Za-z0-9._-]+$' -or $name -eq '.' -or $name -eq '..') {
            throw "스킬 이름 오류: '$name' (폴더 이름 하나가 아님)"
        }
        $dir = Join-Path $skillsRoot $name
        if (-not (Test-Path -LiteralPath $dir)) { continue }

        # 대체가 확인된 뒤에만 삭제한다. 먼저 삭제하고 설치가 실패하면 그 스킬이 없는 PC 가 된다.
        if ($by) {
            $ip = Read-Json (Join-Path $pluginsDir 'installed_plugins.json')
            if ($null -eq (Get-Prop (Get-Prop $ip 'plugins') $by)) {
                Say "$name : 대체할 $by 가 아직 설치되지 않아 그대로 둡니다."
                continue
            }
        }

        $files   = @(Get-ChildItem -LiteralPath $dir -Recurse -Force -File)
        $subdirs = @(Get-ChildItem -LiteralPath $dir -Recurse -Force -Directory)

        if ($subdirs.Count -eq 0 -and $files.Count -eq 0) {
            if (-not $WhatIfOnly) { Remove-Item -LiteralPath $dir -Recurse -Force }
            Note "$name : 빈 폴더라 삭제했습니다. 남길 백업이 없습니다."
            continue
        }
        # 판정은 3가지 조건을 함께 확인한다. 하위 폴더가 없고, 파일이 하나이고, 그 이름이 SKILL.md 인 것이다.
        $onlySkill = ($subdirs.Count -eq 0) -and ($files.Count -eq 1) -and ($files[0].Name -eq 'SKILL.md')
        if (-not $onlySkill) {
            Say "$name : SKILL.md 외에 다른 것이 있어 그대로 둡니다."
            continue
        }
        if ($WhatIfOnly) { Say "[미리보기] $dir 의 백업을 남긴 뒤 삭제합니다."; continue }
        if (-not (Test-Path -LiteralPath $backupDir)) { New-Item -ItemType Directory -Force -Path $backupDir | Out-Null }
        Copy-Item -LiteralPath $files[0].FullName -Destination (Join-Path $backupDir "$name.SKILL.md.bak") -Force
        Remove-Item -LiteralPath $dir -Recurse -Force
        Note "$name : 백업을 남기고 삭제했습니다."
    }

    # 훅 연결은 파일 이름이 아니라 경로로 구분한다. 이 플러그인이 등록하는 훅의 파일 이름이
    # 이전 훅과 같아서, 이름으로 제거하면 동기화가 매번 자기 연결을 제거한다. 이전 훅은 설치기가
    # %LOCALAPPDATA%\corp-certs\ 아래에 놓은 복사본을 가리키고 새 훅은 플러그인 설치 폴더를
    # 가리키므로 경로가 구분된다.
    $retiredHooks = @($manifest.retiredHooks)
    if ($retiredHooks.Count -gt 0) {
        $settings = Read-Json $settingsPath
        $hooks = Get-Prop $settings 'hooks'
        $removed = 0
        if ($null -ne $hooks) { $removed = Remove-RetiredHookEntries $hooks $retiredHooks }
        if ($removed -gt 0) {
            if ($WhatIfOnly) { Say "[미리보기] 이전 훅 연결 $removed 개를 제거합니다." }
            else { Save-Json $settings $settingsPath; Note "이전 훅 연결 $removed 개를 제거했습니다. 동일 작업을 플러그인의 훅이 이어서 합니다." }
        }
    }
} catch { Fail '7' $_.Exception.Message }
} else { Say '이 단계는 고칠 것이 없어 건너뜁니다.' }
Save-State

# ---------------------------------------------------------------- 단계 8
Show '8. 전역 설정의 출력 스타일을 확인합니다.'
if (Want 8) {
try {
    # 항목이 없을 때만 Concise 를 넣는다. 항목이 있으면 값이 무엇이든 사용자가 정한 것이라 그대로 둔다
    # (2026-10-12 사용자 결정). 10턴 대화 시험에서 내장 Concise 가 비용 16%, 출력 토큰 21% 를 줄였다.
    # 값은 대소문자를 구분한다. 소문자로 쓰면 Default 가 적용된다.
    # 파일이 없거나 형식 오류가 있으면 쓰지 않는다. 형식 오류면 Read-Json 이 오류로 멈춰 실패로 남는다.
    $settings = Read-Json $settingsPath
    if ($null -eq $settings) { Say 'settings.json 이 없어 그대로 둡니다.' }
    elseif ($null -ne $settings.PSObject.Properties['outputStyle']) { Say "이미 '$($settings.outputStyle)' 입니다. 그대로 둡니다." }
    else {
        if (-not $WhatIfOnly) {
            $settings | Add-Member -NotePropertyName 'outputStyle' -NotePropertyValue 'Concise'
            Save-Json $settings $settingsPath
        }
        Note "전역 설정에 `"outputStyle`": `"Concise`" 를 적용했습니다(백업: $settingsPath.kw.bak). 되돌리려면 값을 `"default`" 로 바꾸십시오."
    }
} catch { Fail '8' $_.Exception.Message }
} else { Say '이 단계는 고칠 것이 없어 건너뜁니다.' }
Save-State

# ---------------------------------------------------------------- 단계 9
Show '9. 전역 설정의 기본 모델을 확인합니다.'
if (Want 9) {
try {
    # 단계 8 과 같이 model 항목이 없을 때만 목록의 기본 모델을 넣는다. 항목이 있으면 사용자가 /model 로
    # 고른 것이라 그대로 둔다. 이전 버전의 동기화가 적은 모델 허용 목록(opus, sonnet, haiku)은 제거한다.
    # 모델 제한을 없앴기 때문이다(2026-11-13 사용자 결정). 사용자가 직접 적은 다른 값은 그대로 둔다.
    # 파일이 없거나 형식 오류가 있으면 쓰지 않는다. 형식 오류면 Read-Json 이 오류로 멈춰 실패로 남는다.
    $settings = Read-Json $settingsPath
    if ($null -eq $settings) { Say 'settings.json 이 없어 그대로 둡니다.' }
    else {
        $addModel = ($null -eq $settings.PSObject.Properties['model'])
        $dropList = ((@(Get-Prop $settings 'availableModels') -join ',') -ceq 'opus,sonnet,haiku')
        if (-not $addModel -and -not $dropList) { Say "이미 '$($settings.model)' 입니다. 그대로 둡니다." }
        else {
            if (-not $WhatIfOnly) {
                if ($addModel) { $settings | Add-Member -NotePropertyName 'model' -NotePropertyValue $manifest.defaultModel }
                if ($dropList) { $settings.PSObject.Properties.Remove('availableModels') }
                Save-Json $settings $settingsPath
            }
            if ($addModel) { Note "전역 설정에 `"model`": `"$($manifest.defaultModel)`" 를 적용했습니다(백업: $settingsPath.kw.bak). 다른 모델은 /model 로 고르십시오." }
            if ($dropList) { Note "전역 설정에서 이전 모델 허용 목록(`"availableModels`")을 제거했습니다(백업: $settingsPath.kw.bak)." }
        }
    }
} catch { Fail '9' $_.Exception.Message }
} else { Say '이 단계는 고칠 것이 없어 건너뜁니다.' }
Save-State

# ---------------------------------------------------------------- 단계 10
Show '10. Node.js 를 최신 LTS 로 업데이트합니다.'
if (Want 10) {
try {
    # 세션 점검 훅이 winget 이 설치한 Node.js 가 목록의 minNodeVersion 보다 낮다고 판정해 단계를 지정했을 때만 실행한다.
    # 판정은 훅 한 곳에만 둔다. 두 곳에 두면 판정이 달라질 때 훅은 세션마다 이 단계를 호출하고 이 단계는 할 일이 없다고
    # 끝나 실패 기록도 남지 않는다(PR #88 리뷰). 설치기는 단계를 지정하지 않고 호출하며, 프로그램 단계에서 이미 Node.js 를 올린다.
    # update-node.ps1 을 별도 프로그램으로 띄우고 기다리지 않는다. winget 은 내려받기와 관리자 승인을 기다려
    # 훅의 제한 시간 90초를 넘길 수 있다. 훅이 끝나거나 강제 종료되어도 띄운 프로그램은 끝까지 실행된다
    # (2026-10-29 Node.js 의 하위 프로그램으로 재현해 확인했다. Bun 으로 만든 클로드 코드도 같다는 것은 가정이다).
    # 같은 날 다시 띄우지 않도록 nodeUpdate 에 날짜를 적는다. 성공했는지는 다음 세션에 훅이 버전을 다시 읽어
    # 판정하고, 여전히 낮으면 다음 날 다시 띄운다(2026-10-29 사용자 결정).
    $today = Get-Date -Format 'yyyy-MM-dd'
    $updater = Join-Path $root 'scripts\update-node.ps1'
    $nodeLog = Join-Path $cfg 'kw-control-tower.node-update.log'
    if (-not $script:StepsGiven) { Say '세션 점검 훅이 지정할 때만 실행합니다. 설치기는 프로그램 단계에서 Node.js 를 올립니다.' }
    elseif ($state['nodeUpdate'] -eq $today) { Say '오늘 이미 업데이트를 시작했습니다. 그대로 둡니다.' }
    elseif (-not (Test-Path -LiteralPath $updater)) { throw "업데이트 스크립트 없음: $updater" }
    elseif ($WhatIfOnly) { Say "[미리보기] 별도 프로그램으로 실행: $updater (기록: $nodeLog)" }
    else {
        # 쉘을 거쳐(Start-Process) cmd.exe 를 띄우고, cmd.exe 가 pwsh 를 실행한다. 2026-10-29 이 PC 에서 확인한 것 2가지 때문이다.
        # - 쉘을 거치지 않으면(Process.Start) 이 프로그램의 출력 파이프를 물려받아, 출력을 읽는 세션 점검 훅이 winget 이
        #   끝날 때까지 기다린다. 가짜 winget 이 20초 걸리면 동기화도 24.8초 뒤에 끝났다.
        # - 쉘을 거쳐 pwsh 를 직접 띄우면 마이크로소프트 스토어판 pwsh 가 PATH 를 물려받지 못해(항목 17개가 2개로) winget 을
        #   찾지 못한다. cmd.exe 는 pwsh 를 쉘 없이 실행하므로 PATH 가 그대로 이어진다.
        $cmdLine = "/d /s /c `"pwsh -NoProfile -NonInteractive -ExecutionPolicy Bypass -File `"$updater`" -Log `"$nodeLog`"`""
        Start-Process -FilePath $env:ComSpec -ArgumentList $cmdLine -WindowStyle Hidden
        $state['nodeUpdate'] = $today
        Note "Node.js 를 최신 LTS 로 업데이트하는 winget 을 시작했습니다. 관리자 승인 창이 뜨면 승인해 주십시오. 기록: $nodeLog"
    }
} catch { Fail '10' $_.Exception.Message }
} else { Say '이 단계는 고칠 것이 없어 건너뜁니다.' }
Save-State

# ---------------------------------------------------------------- 단계 12
# 단계 11 은 시간이 모자랄 때 밀리도록 맨 마지막에 실행하므로 이 단계를 그 앞에 둔다.
Show '12. git 설정을 사용자 폴더의 파일 하나로 모읍니다.'
if (Want 12) {
try {
    # 회사 계정의 홈 폴더가 네트워크 드라이브(예: U:\)인 PC 에서 git 은 그 폴더의 .gitconfig 를 읽고, 홈 폴더를 사용자 폴더로 보는
    # 프로그램은 C:\Users\<이름>\.gitconfig 를 읽는다. 로그인 연결이 한쪽에만 있으면 GitHub 로그인 창이 뜬다. 지금 쓰는 값을
    # 사용자 폴더의 파일로 옮기고 GIT_CONFIG_GLOBAL 이 그 파일을 가리키게 한다(2026-12-29 사용자 결정).
    $gitTarget = Join-Path $userHome '.gitconfig'
    $userValue = [Environment]::GetEnvironmentVariable('GIT_CONFIG_GLOBAL', 'User')
    if (-not (Test-GitConfigSplit $userValue ([Environment]::GetFolderPath('UserProfile')))) { Say '이미 한 파일만 쓰거나 위치를 직접 정한 PC 입니다. 그대로 둡니다.' }
    elseif (-not (Get-Command git -CommandType Application -ErrorAction SilentlyContinue)) { Say 'git 이 없어 그대로 둡니다.' }
    elseif (-not (Test-Path -LiteralPath "$env:HOMEDRIVE$env:HOMEPATH" -PathType Container)) {
        if (-not $WhatIfOnly) { $state['gitConfigWait'] = Get-Date -Format 'yyyy-MM-dd' }
        Say "홈 폴더에 접속할 수 없어 내일 다시 확인합니다: $env:HOMEDRIVE$env:HOMEPATH"
    }
    else {
        $xdg = if ($env:XDG_CONFIG_HOME) { $env:XDG_CONFIG_HOME } else { Join-Path "$env:HOMEDRIVE$env:HOMEPATH" '.config' }
        $gitSources = @("$xdg\git\config", (Join-Path "$env:HOMEDRIVE$env:HOMEPATH" '.gitconfig') | Where-Object { Test-Path -LiteralPath $_ -PathType Leaf })
        if (-not $WhatIfOnly) {
            Merge-GitConfig $gitSources $gitTarget
            [Environment]::SetEnvironmentVariable('GIT_CONFIG_GLOBAL', $gitTarget, 'User')
            $state.Remove('gitConfigWait')
        }
        Note "git 이 $gitTarget 만 읽도록 바꾸고 지금 쓰던 git 설정을 옮겼습니다. 열려 있는 터미널과 클로드 코드를 모두 닫고 새로 열면 적용됩니다."
    }
} catch { Fail '12' "git 설정을 옮기지 못했습니다. 이전 설정은 그대로입니다: $($_.Exception.Message)" }
} else { Say '이 단계는 고칠 것이 없어 건너뜁니다.' }
Save-State
# ---------------------------------------------------------------- 단계 11
# 세션 점검 훅이 전달한 마켓플레이스만 업데이트한다. kw-plugins 는 단계 1·2 가 다룬다. 시간이 모자라면 이 단계만
# 다음 세션으로 밀리도록 맨 마지막에 둔다.
function Get-InstalledEntry([string]$Id) {
    try { return (Get-UserEntry (Get-Prop (Read-Json (Join-Path $pluginsDir 'installed_plugins.json')) 'plugins') $Id) } catch { return $null }
}
function Test-OtherRef($T) {
    # 태그로 고정한 등록은 폴더가 브랜치에 있지 않으므로 commit 번호로 확인한다.
    if (-not $T.Ref -or (Test-MarketplaceRef $T.Name $T.Ref)) { return $true }
    return (Test-SameCommit "$(Get-MarketplaceHead (Join-Path (Join-Path $pluginsDir 'marketplaces') $T.Name))" $T.Sha)
}
function Update-OtherMarketplace($T) {
    # 마켓플레이스 하나와 거기서 설치한 플러그인을 업데이트하고, 업데이트하지 못한 플러그인을 돌려준다. 명령이 성공했다는
    # 출력이 아니라 폴더의 commit 번호와 설치 기록의 버전으로 확인한다.
    $dir = Join-Path (Join-Path $pluginsDir 'marketplaces') $T.Name
    $before = Get-MarketplaceHead $dir
    if ($T.Switch) {
        # 훅이 고른 브랜치를 두 등록 파일에 같이 적는다. 이어지는 명령이 폴더를 그 브랜치로 옮긴다.
        $known = Read-Json $knownPath
        $kr = Get-Prop $known 'marketplaces'; if ($null -eq $kr) { $kr = $known }
        if (Set-SourceRef (Get-Prop $kr $T.Name) $T.Ref) { Save-Json $known $knownPath }
        $settings = Read-Json $settingsPath
        if (Set-SourceRef (Get-Prop (Get-Prop $settings 'extraKnownMarketplaces') $T.Name) $T.Ref) { Save-Json $settings $settingsPath }
    }
    $ok = Invoke-Claude @('plugin', 'marketplace', 'update', $T.Name) -Optional
    $inUse = (-not $ok) -and (($script:LastOut -join "`n") -match 'because it is in use')
    if ($inUse -or ($ok -and -not (Test-OtherRef $T))) { $ok = Update-CloneInPlace $T.Name $T.Ref }
    if (-not $ok -or -not (Test-OtherRef $T)) { return @($T.Ids) }
    $head = Get-MarketplaceHead $dir
    if (Test-Path -LiteralPath (Join-Path $dir '.git')) {
        # 확인한 뒤 GitHub 에 commit 이 더 올라왔으면 폴더가 더 새것이다. 그대로 남아 있을 때만 실패다.
        if (-not $head -or ($head -ne $T.Sha -and $head -eq $before)) { return @($T.Ids) }
        $done = $head
    } else {
        # git 이 아닌 공식 마켓플레이스는 GitHub 보다 늦게 바뀔 수 있다. 아직이면 실패가 아니라 받은 commit 까지만 적는다.
        $done = if (-not $head -or (Test-SameCommit $head $T.Sha)) { $T.Sha } else { $head }
    }

    $key = "partial-$($T.Name)"
    $pSha, $pIds = "$($state[$key])" -split ';'
    $finished = [System.Collections.ArrayList]@(if ($pSha -eq $done) { "$pIds" -split ',' | Where-Object { $_ } })
    $settings = Read-Json $settingsPath
    $failed = [System.Collections.ArrayList]::new()
    foreach ($id in @($T.Ids)) {
        if ($finished -contains $id) { continue }
        $plugin = $id.Substring(0, $id.LastIndexOf('@'))
        # 마켓플레이스가 목록에서 뺀 플러그인은 업데이트할 것이 없다. 설치된 것은 그대로 둔다.
        if (-not (Test-Listed $dir $plugin)) { Say "$id : 마켓플레이스 목록에 없어 업데이트하지 않습니다."; continue }
        $entry = Get-InstalledEntry $id
        $old = "$(Get-Prop $entry 'version')"; $oldDir = "$(Get-Prop $entry 'installPath')"
        $want = Get-ListedVersion $dir $plugin
        if ($want -and ($want -eq $old)) { continue }
        # 적힌 버전이 더 낮으면 내리지 않는다.
        if ($want -match '^\d+\.\d+\.\d+$' -and $old -match '^\d+\.\d+\.\d+$' -and [version]$want -lt [version]$old) { continue }
        # 실행하지 못해 예외가 나도 이 플러그인만 실패로 적고, 이미 업데이트한 플러그인은 실패로 적지 않는다.
        try { $ok = Invoke-Claude @('plugin', 'update', $id, '--scope', 'user') -Optional } catch { Say "$id : $($_.Exception.Message)"; $ok = $false }
        $entry = Get-InstalledEntry $id; $new = "$(Get-Prop $entry 'version')"
        if ($want) {
            $until = [datetime]::UtcNow.AddSeconds($(if ($ok) { 3 } else { 0 }))
            while ($new -ne $want -and [datetime]::UtcNow -lt $until) { Start-Sleep -Milliseconds 200; $entry = Get-InstalledEntry $id; $new = "$(Get-Prop $entry 'version')" }
            $ok = ($new -eq $want)
        }
        if ($ok) {
            [void]$finished.Add($id)
            $script:Progress = $true
            $state[$key] = "$done;$($finished -join ',')"
        } else { [void]$failed.Add($id) }
        if ($new -and $new -ne $old) {
            Note "플러그인을 새 버전으로 업데이트했습니다: $id" -Moved
            # 비활성화한 플러그인과 번호만 바뀌고 내용이 같은 플러그인은 알리지 않는다. 다시 불러올 것이 없다.
            if ((Get-Prop (Get-Prop $settings 'enabledPlugins') $id) -eq $false) { continue }
            if ($new -notmatch '^\d+\.\d+\.\d+' -and (Test-SameContent $oldDir "$(Get-Prop $entry 'installPath')")) { continue }
            $script:Restart = $true
            [void]$script:Moved.Add(@{ Id = $id; Old = $old; New = $new; Other = $true })
        }
    }
    # 업데이트를 마친 commit 번호다. 세션 점검 훅이 GitHub 와 비교한다.
    if ($failed.Count -eq 0) {
        $state["synced-$($T.Name)"] = "$done;$(Get-Date -Format 'yyyy-MM-dd')"
        $state.Remove($key)
    }
    return @($failed)
}
function Set-AutoUpdate([string]$Name, [bool]$On) {
    # 두 등록 파일에 있는 등록에 자동 업데이트 값을 적는다. 공식 마켓플레이스는 값이 없으면 켜진 것이라 거짓을 직접 적는다.
    $settings = Read-Json $settingsPath
    $known = Read-Json $knownPath
    $kr = Get-Prop $known 'marketplaces'; if ($null -eq $kr) { $kr = $known }
    foreach ($f in @(@{ Reg = (Get-Prop (Get-Prop $settings 'extraKnownMarketplaces') $Name); Doc = $settings; Path = $settingsPath },
                     @{ Reg = (Get-Prop $kr $Name); Doc = $known; Path = $knownPath })) {
        if ($null -eq $f.Reg -or (Get-Prop $f.Reg 'autoUpdate') -eq $On) { continue }
        $f.Reg | Add-Member -NotePropertyName 'autoUpdate' -NotePropertyValue $On -Force
        Save-Json $f.Doc $f.Path
    }
}
function Update-AutoValues {
    # 외부 마켓플레이스는 훅이 전달하지 않아도 여기서 직접 찾는다. 설치기가 방금 등록한 것도 같은 실행에서 비활성화하기 위해서다.
    $known = Read-Json $knownPath
    $kr = Get-Prop $known 'marketplaces'; if ($null -eq $kr) { $kr = $known }
    $skip = @($manifest.marketplaces | Where-Object { (Get-Prop $_ 'ours') -eq $true } | ForEach-Object { Get-Prop $_ 'name' }) +
        @($manifest.retiredMarketplaces | ForEach-Object { Get-Prop $_ 'name' })
    $jobs = @(Get-ExternalAutoNames (Read-Json $settingsPath) $kr (@(Get-Prop $manifest 'releaseBranchRepos') + @(Get-Prop $manifest 'officialRepos')) $skip | ForEach-Object { @{ Name = $_; On = $false; External = $true } })
    $auto = "$env:KWCT_AUTO" | Where-Object { $_ } | ConvertFrom-Json
    $jobs += @($auto.PSObject.Properties | Where-Object { $_ } | ForEach-Object { @{ Name = $_.Name; On = [bool]$_.Value; External = $false } })
    foreach ($j in $jobs) {
        $name = $j.Name
        try {
            if (-not $WhatIfOnly) { Set-AutoUpdate $name $j.On }
            if ($j.External) { Note "외부 마켓플레이스의 자동 업데이트를 비활성화했습니다: $name. 업데이트하려면 claude plugin marketplace update $name 을 실행한 뒤 claude plugin update 를 실행해 주십시오." }
            elseif ($j.On) { if (-not $WhatIfOnly) { $state.Remove("autooff-$name") }; Note "release_AX 브랜치가 확인되어 자동 업데이트를 다시 활성화했습니다: $name" }
            else { if (-not $WhatIfOnly) { $state["autooff-$name"] = '1' }; Note "release_AX 브랜치를 받는 마켓플레이스가 아니어서 자동 업데이트를 비활성화했습니다: $name. 플러그인 담당자에게 문의해 주십시오." }
        } catch { Fail '11' "자동 업데이트 값을 바꾸지 못했습니다: $name ($($_.Exception.Message))" -NoStuck }
    }
}
Show '11. 허용한 저장소의 release_AX 만 자동으로 업데이트합니다.'
if (Want 11) {
    . (Join-Path $root 'scripts\plugin-updates.ps1')
    if (-not $UpdateOnly) { Update-AutoValues }
    $records = "$env:KWCT_RECORDS" | Where-Object { $_ } | ConvertFrom-Json
    foreach ($r in @($records.PSObject.Properties | Where-Object { $_ -and -not $WhatIfOnly })) {
        if ($r.Value) { $state[$r.Name] = "$($r.Value)" } else { $state.Remove($r.Name) }
    }
    foreach ($t in @("$env:KWCT_UPDATES" | Where-Object { $_ } | ConvertFrom-Json)) {
        if ($WhatIfOnly) { Say "$($t.Name) : 마켓플레이스와 플러그인을 업데이트합니다."; continue }
        $left = Get-Remaining
        if ($left -lt 5) { [void]$script:Deferred.Add(11); break }
        # 멈춘 저장소 하나가 나머지 시간을 모두 쓰지 않게 한다.
        $script:CallUntil = (Get-Date).AddSeconds(25)
        $script:OutOfTime = $false; $script:Progress = $false
        $undone = @($t.Ids)
        try { $undone = @(Update-OtherMarketplace $t) } catch { Say "$($t.Name) : $($_.Exception.Message)" }
        $script:CallUntil = $null
        $key = "fails-$($t.Name)"
        if ($undone.Count -eq 0) { $state.Remove($key); continue }
        # 시간이 모자란 것은 실패가 아니라 미룬 것이다. 끝낸 플러그인은 partial- 에 적혀 있어 다음 세션이 나머지를 이어서 한다.
        # 25초를 모두 받고도 하나도 끝내지 못했으면 저장소가 멈춘 것이므로 실패로 센다.
        if ($script:OutOfTime -and ($script:Progress -or $left -lt 30)) { [void]$script:Deferred.Add(11); continue }
        if (-not $UpdateOnly) {
            $today = Get-Date -Format 'yyyy-MM-dd'
            $day, $n, $null = "$($state[$key])" -split ';'   # 날짜;횟수;플러그인
            $state[$key] = "$today;$(if ($day -eq $today) { [int]$n + 1 } else { 1 });$($undone -join ',')"
        }
        [void]$script:OtherFailed.Add(@{ Target = $t; Ids = $undone })
        Fail '11' "플러그인을 업데이트하지 못했습니다: $($undone -join ', ')" -Covered
    }
} else { Say '이 단계는 고칠 것이 없어 건너뜁니다.' }
Save-State

# ---------------------------------------------------------------- 마무리
# 실행한 단계마다 실패했거나 제한 시간을 초과해 중단되었으면 확인값을 적고, 끝까지 성공했으면 삭제한다. 시간이 모자라
# 중간에 미룬 단계는 원인이 앞 단계에 있을 수 있어 기록을 수정하지 않는다. 중단된 단계는 중단된 뒤의
# 호출이 미뤄지므로 미룬 단계에도 포함되지만, 원인이 그 단계에 있으므로 미룬 것보다 먼저 확인한다.
# 미뤄진 호출도 호출한 곳이 Fail 을 부르므로 실패는 미룬 것 뒤에 확인한다.
if (-not $WhatIfOnly -and -not $UpdateOnly) {
    foreach ($n in ($script:Ran | Sort-Object -Unique)) {
        if ($script:TimedOutSteps -contains $n) { $state["stuck-step$n"] = Get-StuckPrint $root $n; continue }
        if ($script:Deferred -contains $n) { continue }
        if ($script:FailedSteps -contains $n) { $state["stuck-step$n"] = Get-StuckPrint $root $n }
        else { $state.Remove("stuck-step$n") }
    }
}

# 업데이트는 세션을 시작할 때마다 시도하되 하루 3번까지만 실패를 허용한다. 3번째 실패나 제한 시간에 막힌
# 날은 더 시도하지 않고, 날짜가 바뀐 뒤 처음 시작하는 세션에서 다시 시도한다(2026-10-12 사용자 결정).
# updateFails 에 날짜와 그날 실패 횟수를 적고, 세션 점검 훅이 그 값을 보고 그날 업데이트를 건너뛴다.
$script:FailsToday = 0
# 등록을 바꾸지 못한 것은 디스크만 보고 판정하므로 GitHub 를 읽지 못한 세션에서도 센다.
$askedUpdate = ("$env:KWCT_REMOTE_HEAD" -and ((-not $script:StepsGiven) -or ($script:Want -contains 2))) -or $script:RefFailed
if (-not $WhatIfOnly -and $askedUpdate) {
    $today = Get-Date -Format 'yyyy-MM-dd'
    $cut = @(@(1, 2) | Where-Object { ($script:TimedOutSteps -contains $_) -or ($script:Deferred -contains $_) })
    $updated = ($script:Ran -contains 2) -and ($cut.Count -eq 0) -and ($script:UpdateFailed.Count -eq 0)
    if ($updated) { $state.Remove('updateFails') }
    elseif (-not $UpdateOnly -and ($cut.Count -gt 0 -or $script:UpdateFailed.Count -gt 0)) {
        $day, $n = "$($state['updateFails'])" -split ';'
        $script:FailsToday = if ($cut.Count -gt 0) { $script:MaxFails } elseif ($day -eq $today) { [int]$n + 1 } else { 1 }
        $state['updateFails'] = "$today;$script:FailsToday"
    }
}
Save-State

# 짧은 출력은 진행 출력을 기록 파일에 두고 결과만 낸다. 기록은 매번 덮어쓴다. 알고 싶은
# 것은 마지막 동기화가 무엇을 했는가이다.
$logPath = Join-Path $cfg 'kw-control-tower.sync.log'
if ($Brief) {
    try { [System.IO.File]::WriteAllLines($logPath, [string[]]@($script:Log), (New-Object System.Text.UTF8Encoding($false))) } catch { }
}

if (-not $Brief) {
    Write-Host ''
    Write-Host '요약' -ForegroundColor Cyan
    if ($script:Did.Count -eq 0) { Write-Host '  바꾼 것이 없습니다. 이 PC 는 이미 목록과 같습니다.' }
    else { foreach ($d in $script:Did) { Write-Host "  - $d" } }
}

if ($script:Reenab.Count -gt 0 -and -not $Brief) {
    Write-Host ''
    Write-Host '다시 활성화한 것' -ForegroundColor Yellow
    Write-Host "  비활성화되어 있던 필수 플러그인을 다시 활성화했습니다: $($script:Reenab -join ', ')"
    Write-Host '  회사가 필수로 정한 것이라 다시 활성화했습니다.'
}

# 업데이트한 플러그인마다 이전 버전과 새 버전을 한 줄로 적는다. kw-plugins 의 플러그인은 버전이 모두 같으므로
# kw-control-tower 한 줄로 대표한다(2026-12-14 사용자 결정). commit 번호는 화면에 적지 않는다.
# /reload-plugins 안내는 여기서 내지 않고 모든 출력의 맨 끝에 Show-Reload 가 한 번만 낸다.
function Show-Moved([string]$Name, [string[]]$Old, [string]$New) {
    if ($New -match '^\d+\.\d+\.\d+') { Write-Host "${Name}: 버전이 바뀌었습니다. $(Get-OldVersionText $Old) → $New" -ForegroundColor Cyan }
    else { Write-Host "${Name}: 새 버전으로 업데이트했습니다." -ForegroundColor Cyan }
}
function Show-Reload {
    if (-not $script:Restart) { return }
    # 세션 점검 훅은 이 표시 줄을 보고 자기 알림까지 모두 낸 뒤 맨 끝에 안내를 붙인다.
    if ($Brief) { Write-Host '@@reload-plugins@@'; return }
    Write-Host ''
    Write-Host '클로드 코드를 켜 둔 창이 있으면 그 창마다 /reload-plugins 를 입력해 주십시오.' -ForegroundColor White
}
if (-not $Brief -and $script:Moved.Count -gt 0) { Write-Host '' }
$kwMoved = @($script:Moved | Where-Object { -not $_.Other })
if ($kwMoved.Count -gt 0) { Show-Moved 'kw-control-tower' @($kwMoved | ForEach-Object { $_.Old }) $kwMoved[0].New }
foreach ($mv in @($script:Moved | Where-Object { $_.Other })) { Show-Moved $mv.Id.Substring(0, $mv.Id.LastIndexOf('@')) @($mv.Old) $mv.New }
# 짧은 출력에서는 요약이 따로 없으므로 업데이트 외에 한 일을 여기에 한 줄씩 적는다.
if ($Brief -and $script:Did.Count -gt 0) {
    Write-Host 'kw-control-tower: 사내 설정을 동기화했습니다.' -ForegroundColor Cyan
    foreach ($d in $script:Did) { Write-Host "  - $d" }
}
if ($script:Deferred.Count -gt 0) {
    Write-Host "kw-control-tower: 제한 시간이 다 되어 단계 $(($script:Deferred | Sort-Object -Unique) -join ', ') 는 다음 세션으로 미뤘습니다." -ForegroundColor Yellow
}
if ($script:FailsToday -ge $script:MaxFails -and $script:UpdateFailed.Count -eq 0) {
    Write-Host 'kw-control-tower: 플러그인 업데이트가 제한 시간에 막혔습니다. 날짜가 바뀐 뒤 처음 시작하는 세션에서 다시 시도합니다.' -ForegroundColor Yellow
}
# 업데이트에 실패한 것은 재시작을 안내하지 않고 버전 알림으로 낸다. 형식은 disciplined-coder 와
# 맞췄다. kw-plugins 는 kw-control-tower 로 대표해 버전을 이전 → 새 순서로 적고 직접 실행할 명령을 붙인다.
if ($script:UpdateFailed.Count -gt 0) {
    Write-Host ''
    Write-Host 'kw-control-tower: 플러그인 버전 알림' -ForegroundColor Yellow
    $pluginFails = @($script:UpdateFailed | Where-Object { $_.Kind -eq 'plugin' })
    if ($pluginFails.Count -gt 0) {
        $names = @($pluginFails | ForEach-Object { $_.Id.Substring(0, $_.Id.IndexOf('@')) }) -join ', '
        Write-Host "  - kw-control-tower : $(Get-OldVersionText @($pluginFails | ForEach-Object { $_.Old })) → $($pluginFails[0].Target) 업데이트에 실패했습니다: $names"
    }
    if ($pluginFails.Count -lt $script:UpdateFailed.Count) { Write-Host '  - kw-control-tower : GitHub 에 새 릴리즈가 있지만 받지 못했습니다.' }
    Write-Host '  지금 업데이트하려면 아래를 실행해 주십시오.'
    foreach ($mk in @($script:UpdateFailed | ForEach-Object { $_.Mk } | Select-Object -Unique)) { Write-Host "      claude plugin marketplace update $mk" }
    foreach ($u in $pluginFails) { Write-Host "      claude plugin update $($u.Id) --scope user" }
    # 다음 시도가 언제인지 적는다. 하루 실패 횟수는 마무리에서 셌다.
    if ($script:FailsToday -ge $script:MaxFails) {
        Write-Host '  오늘은 더 시도하지 않습니다. 날짜가 바뀐 뒤 처음 시작하는 세션에서 다시 시도합니다.'
    } elseif ($script:FailsToday -gt 0) {
        Write-Host "  다음 세션을 시작할 때 다시 시도합니다. 오늘 $script:FailsToday/$script:MaxFails 번째 실패입니다."
    }
}

if ($script:OtherFailed.Count -gt 0) {
    Write-Host ''
    if ($script:UpdateFailed.Count -eq 0) { Write-Host 'kw-control-tower: 플러그인 버전 알림' -ForegroundColor Yellow }
    foreach ($t in $script:OtherFailed) { foreach ($l in (Get-UpdateFailureLines $t.Target $t.Ids)) { Write-Host $l } }
    Write-Host '  다음 세션을 시작할 때 다시 시도합니다. 하루에 3번 실패하면 다음 날로 미룹니다.'
}

if ($script:Failed.Count -gt 0) {
    if ($Brief) {
        # 버전 알림이 이미 말한 실패는 다시 적지 않는다. 종료 코드는 그대로 1 이다.
        $rest = @($script:Failed | Where-Object { $script:Covered -notcontains $_ })
        if ($rest.Count -gt 0) {
            Write-Host ''
            Write-Host "kw-control-tower: 동기화하지 못한 것이 있습니다. 기록: $logPath" -ForegroundColor Yellow
            foreach ($f in $rest) { Write-Host "  - $f" }
        }
        Show-Reload
        exit 1
    }
    Write-Host ''
    Write-Host '완료하지 못한 것' -ForegroundColor Yellow
    foreach ($f in $script:Failed) { Write-Host "  - $f" }
    Write-Host '  완료되지 않은 단계만 다음 세션에 알립니다. 나머지는 다시 알리지 않습니다.'
    Show-Reload
    exit 1
}
Show-Reload
exit 0
} finally {
    if (-not $WhatIfOnly) { Remove-Item -LiteralPath $syncLock -Recurse -Force -ErrorAction SilentlyContinue }
}
