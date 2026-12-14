# 컨트롤 타워가 다른 마켓플레이스의 플러그인을 업데이트하는지 검사한다.
#
# 가짜 홈과 이 PC 안에 만든 git 코드 저장소만 쓴다. 네트워크에 나가지 않고 진짜 ~/.claude 를 수정하지 않는다.
# claude 명령은 테스트용 가짜 프로그램으로 바꾸고, git 은 진짜를 실행한다.
#
#   pwsh -NoProfile -File tests/test_plugin_updates.ps1
Set-StrictMode -Off
$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [System.Text.UTF8Encoding]::new($false)
$repo = Split-Path -Parent $PSScriptRoot
$plugin = Join-Path $repo 'plugins\kw-control-tower'
$ps7 = (Get-Process -Id $PID).Path
$script:Pass = 0; $script:FailList = @()
function Check([string]$Name, [scriptblock]$Body) {
    $ok = $false; $why = ''
    try { $ok = [bool](& $Body) } catch { $why = " ($($_.Exception.Message))" }
    if ($ok) { $script:Pass++; Write-Host "  ok   $Name" } else { $script:FailList += $Name; Write-Host "  FAIL $Name$why" -ForegroundColor Red }
}
$tmp = Join-Path ([System.IO.Path]::GetTempPath()) ("kwct-up-" + [guid]::NewGuid().ToString('n').Substring(0, 8))
New-Item -ItemType Directory -Force -Path (Join-Path $tmp 'bin') | Out-Null
$u8 = [System.Text.UTF8Encoding]::new($false)
function Write-Json([string]$Path, $Value) {
    New-Item -ItemType Directory -Force -Path (Split-Path -Parent $Path) | Out-Null
    [System.IO.File]::WriteAllText($Path, ($Value | ConvertTo-Json -Depth 9), $u8)
}

# 가짜 claude. marketplace update 는 등록에 적힌 브랜치를 git 으로 받고, plugin update 는 내려받은 폴더의 버전을 설치 기록에 적는다.
@'
if ($env:STUB_LOG) { Add-Content -LiteralPath $env:STUB_LOG -Value ($args -join ' ') }
$pd = Join-Path $env:USERPROFILE '.claude\plugins'
if ($args[1] -eq 'marketplace' -and $args[2] -eq 'update') {
    $n = $args[3]
    if ($env:STUB_MK_FAIL -eq $n) { 'network error'; exit 1 }
    $d = Join-Path $pd "marketplaces\$n"
    $ref = (Get-Content (Join-Path $pd 'known_marketplaces.json') -Raw | ConvertFrom-Json).$n.source.ref
    if (-not $ref) { $ref = 'main' }
    git -C $d fetch -q origin "+refs/heads/${ref}:refs/remotes/origin/$ref" 2>&1 | Out-Null
    git -C $d checkout -q -f -B $ref "origin/$ref" 2>&1 | Out-Null
    exit $LASTEXITCODE
}
if ($args[1] -eq 'update') {
    $id = $args[2]; $p, $n = $id -split '@'
    if ($env:STUB_UP_FAIL -eq $id) { exit 1 }
    $d = Join-Path $pd "marketplaces\$n"
    $v = (Get-Content (Join-Path $d "$p\.claude-plugin\plugin.json") -Raw | ConvertFrom-Json).version
    if (-not $v) { $v = "$(git -C $d rev-parse HEAD)".Substring(0, 12) }
    $f = Join-Path $pd 'installed_plugins.json'
    $j = Get-Content $f -Raw | ConvertFrom-Json
    foreach ($s in @($j.plugins.$id | Where-Object { $_.scope -ne 'project' })) { $s.version = $v }
    $j | ConvertTo-Json -Depth 9 | Set-Content $f
}
exit 0
'@ | Set-Content -LiteralPath (Join-Path $tmp 'bin\claude.ps1') -Encoding UTF8

# 플러그인 폴더의 복사본이다. 목록을 비우고 동기화의 단계 3~10 을 떼어, 이 PC 의 파이썬과 레지스트리를 바꾸지 않게 한다.
$root = Join-Path $tmp 'root'
Copy-Item -LiteralPath $plugin -Destination $root -Recurse
$m = Get-Content (Join-Path $root 'manifest.json') -Raw | ConvertFrom-Json
foreach ($k in 'marketplaces', 'required', 'suggested', 'retiredPlugins', 'retiredMarketplaces', 'retiredSkills', 'retiredHooks') { $m.$k = @() }
Write-Json (Join-Path $root 'manifest.json') $m
$sync = Join-Path $root 'scripts\sync.ps1'
$text = [System.IO.File]::ReadAllText($sync)
$mark = '# ---------------------------------------------------------------- '
$a = $text.IndexOf("${mark}단계 3"); $b = $text.IndexOf("${mark}단계 11")
if ($b -lt 0) { $b = $text.IndexOf("${mark}마무리") }
[System.IO.File]::WriteAllText($sync, $text.Substring(0, $a) + $text.Substring($b), $u8)

$g = @('-c', 'user.name=t', '-c', 'user.email=t@t', '-c', 'core.autocrlf=false')
function Add-Release($Pc, [string]$Mk, [string]$Branch, [string]$Version) {
    # 코드 저장소 $Mk 의 $Branch 브랜치에 $Version 을 적은 commit 을 만든다. 빈 값이면 version 을 적지 않는다.
    $src = Join-Path $Pc.Home "src-$Mk"
    & git -C $src checkout -q $Branch 2>$null
    if ($LASTEXITCODE -ne 0) { & git -C $src checkout -q -b $Branch }
    $pj = @{ name = "p-$Mk"; description = [guid]::NewGuid().ToString() }; if ($Version) { $pj.version = $Version }
    Write-Json (Join-Path $src "p-$Mk\.claude-plugin\plugin.json") $pj
    Write-Json (Join-Path $src '.claude-plugin\marketplace.json') @{ name = $Mk; plugins = @(@{ name = "p-$Mk"; source = "./p-$Mk" }) }
    & git -C $src add -A; & git @g -C $src commit -q -m x
    "$(& git -C $src rev-parse HEAD)".Trim()
}
function New-Pc([hashtable]$Auto = @{ a = $true; b = $true }, [string]$Version = '1.0.0', [switch]$Release, [string]$Ref, [string]$Scope = 'user') {
    # 마켓플레이스마다 코드 저장소, 내려받은 폴더, 설치된 플러그인 하나를 둔 가짜 PC 다.
    $pc = @{ Home = (Join-Path $tmp ([guid]::NewGuid().ToString('n').Substring(0, 6))); Log = '' }
    $pd = Join-Path $pc.Home '.claude\plugins'; $pc.Plugins = $pd; $pc.Log = Join-Path $pc.Home 'calls.log'
    $known = @{}; $inst = @{}
    foreach ($mk in $Auto.Keys) {
        $src = Join-Path $pc.Home "src-$mk"
        New-Item -ItemType Directory -Force -Path $src | Out-Null
        & git -C $src init -q; & git -C $src symbolic-ref HEAD refs/heads/main
        $null = Add-Release $pc $mk 'main' $Version
        $url = "file:///$($src -replace '\\', '/')"
        & git clone -q --single-branch --branch main $url (Join-Path $pd "marketplaces\$mk") 2>$null
        $s = @{ source = 'git'; url = $url }; if ($Ref) { $s.ref = $Ref }
        $known[$mk] = @{ source = $s }; if ($null -ne $Auto[$mk]) { $known[$mk].autoUpdate = $Auto[$mk] }
        $v = if ($Version) { $Version } else { "$(& git -C $src rev-parse HEAD)".Substring(0, 12) }
        $inst["p-$mk@$mk"] = @(@{ scope = $Scope; version = $v; installPath = $pd })
    }
    Write-Json (Join-Path $pd 'known_marketplaces.json') $known
    Write-Json (Join-Path $pd 'installed_plugins.json') @{ version = 2; plugins = $inst }
    Write-Json (Join-Path $pc.Home '.claude\settings.json') @{ outputStyle = 'x'; model = 'x' }
    $pc
}
function Start-Hook($Pc, [switch]$UpdateOnly, [string]$MkFail, [string]$UpFail, [string]$Entry = 'cli', [switch]$NoGit) {
    if (Test-Path $Pc.Log) { Remove-Item $Pc.Log }
    $env:STUB_LOG = $Pc.Log; $env:STUB_MK_FAIL = $MkFail; $env:STUB_UP_FAIL = $UpFail
    $path = if ($NoGit) { "'$tmp\bin;$([System.IO.Path]::GetDirectoryName($ps7));C:\Windows\System32'" } else { "'$tmp\bin;' + `$env:PATH" }
    $out = & $ps7 -NoProfile -NonInteractive -ExecutionPolicy Bypass -Command ("`$env:USERPROFILE='$($Pc.Home)'; `$env:APPDATA='$($Pc.Home)'; `$env:CLAUDE_PLUGIN_ROOT='$root'; " +
        "`$env:CLAUDE_CODE_ENTRYPOINT='$Entry'; `$env:PATH=$path; & '$root\hooks\session-check.ps1' $(if ($UpdateOnly) { '-UpdateOnly' })") 2>&1
    foreach ($v in 'STUB_LOG', 'STUB_MK_FAIL', 'STUB_UP_FAIL') { Remove-Item "Env:\$v" -ErrorAction SilentlyContinue }
    $raw = ($out | ForEach-Object { "$_" }) -join "`n"
    $j = $null; try { $j = $raw | ConvertFrom-Json } catch { }
    $ip = (Get-Content (Join-Path $Pc.Plugins 'installed_plugins.json') -Raw | ConvertFrom-Json).plugins
    $st = Join-Path $Pc.Home '.claude\kw-control-tower.state'
    @{
        Raw = $raw; Screen = "$($j.systemMessage)"; Context = "$($j.hookSpecificOutput.additionalContext)"
        A = @($ip.'p-a@a')[0].version; B = @($ip.'p-b@b')[0].version
        Calls = $(if (Test-Path $Pc.Log) { Get-Content $Pc.Log -Raw } else { '' })
        State = "$(if (Test-Path $st) { Get-Content $st -Raw })"
        Known = (Get-Content (Join-Path $Pc.Plugins 'known_marketplaces.json') -Raw | ConvertFrom-Json)
        Error = $(if (Test-Path (Join-Path $Pc.Home '.claude\kw-control-tower.error')) { Get-Content (Join-Path $Pc.Home '.claude\kw-control-tower.error') -Raw } else { '' })
    }
}
$esc = [char]27
$today = Get-Date -Format 'yyyy-MM-dd'
$reload = '/reload-plugins 를 입력해 주십시오.'

Write-Host '업데이트와 알림'
$pc = New-Pc
$null = Add-Release $pc 'a' 'main' '1.1.0'; $null = Add-Release $pc 'b' 'main' '2.0.0'
$r = Start-Hook $pc
Check '자동 업데이트가 켜진 마켓플레이스의 플러그인을 모두 업데이트한다' { ($r.A -eq '1.1.0') -and ($r.B -eq '2.0.0') }
Check '플러그인마다 버전 한 줄을 내고 맨 끝에 /reload-plugins 를 흰색 볼드체로 한 번만 낸다' {
    $lines = @($r.Screen -split "`n" | Where-Object { $_.Trim() })
    ($r.Screen -match '(?m)^p-a: 버전이 바뀌었습니다\. 1\.0\.0 → 1\.1\.0$') -and ($r.Screen -match '(?m)^p-b: 버전이 바뀌었습니다\. 1\.0\.0 → 2\.0\.0$') -and
        ($lines[-1] -eq "$esc[1;97m$reload$esc[0m") -and (@([regex]::Matches($r.Screen, 'reload-plugins')).Count -eq 1)
}
Check '클로드에게는 색 표시 없이 /reload-plugins 안내를 지시한다' { ($r.Context -notmatch $esc) -and ($r.Context -match '입력창에 /reload-plugins 를 입력해 달라고 안내하라') }
$r = Start-Hook $pc
Check '바뀐 것이 없으면 다음 세션에서 claude 를 실행하지 않는다' { ($r.Calls -eq '') -and ($r.Screen -notmatch '버전이 바뀌었습니다|reload-plugins') }
Check '점검이 오류 기록을 남기지 않는다' { $r.Error -eq '' }

$pc = New-Pc
$s = Get-Content (Join-Path $pc.Home '.claude\settings.json') -Raw | ConvertFrom-Json
$s | Add-Member theme 'light'; Write-Json (Join-Path $pc.Home '.claude\settings.json') $s
$null = Add-Release $pc 'a' 'main' '1.1.0'
Check '밝은 테마에서는 마지막 줄을 검은색 볼드체로 낸다' { (Start-Hook $pc).Screen.TrimEnd().EndsWith("$esc[1;30m$reload$esc[0m") }

$pc = New-Pc -Version ''
$null = Add-Release $pc 'a' 'main' ''
$r = Start-Hook $pc
Check '버전을 적지 않은 플러그인은 commit 번호를 보이지 않고 알린다' { ($r.Screen -match '(?m)^p-a: 새 버전으로 업데이트했습니다\.$') -and ($r.Screen -notmatch '[0-9a-f]{12}') }

Write-Host '대상 고르기'
$pc = New-Pc -Auto @{ a = $false; b = $null }
$null = Add-Release $pc 'a' 'main' '1.1.0'; $null = Add-Release $pc 'b' 'main' '1.1.0'
$r = Start-Hook $pc
Check '자동 업데이트가 꺼졌거나 값이 없는 외부 마켓플레이스는 업데이트하지 않는다' { ($r.A -eq '1.0.0') -and ($r.B -eq '1.0.0') -and ($r.Calls -eq '') }
$pc = New-Pc -Auto @{ a = $true }
$s = Get-Content (Join-Path $pc.Home '.claude\settings.json') -Raw | ConvertFrom-Json
$s | Add-Member extraKnownMarketplaces @{ a = @{ source = @{ source = 'git'; url = 'https://example.invalid/x.git' }; autoUpdate = $false } }
Write-Json (Join-Path $pc.Home '.claude\settings.json') $s
$null = Add-Release $pc 'a' 'main' '1.1.0'
Check '전역 설정에서 끈 자동 업데이트가 등록 파일보다 먼저다' { (Start-Hook $pc).Calls -eq '' }
$pc = New-Pc -Auto @{ a = $true } -Scope 'project'
$null = Add-Release $pc 'a' 'main' '1.1.0'
Check '프로젝트 범위로만 설치한 플러그인은 보지 않는다' { (Start-Hook $pc).Calls -eq '' }
$pc = New-Pc -Auto @{ a = $true }
$null = Add-Release $pc 'a' 'main' '0.9.0'
$r = Start-Hook $pc
Check '더 낮은 버전으로 내리지 않는다' { ($r.A -eq '1.0.0') -and ($r.Calls -notmatch 'plugin update') }
$pc = New-Pc -Auto @{ a = $true }
$null = Add-Release $pc 'a' 'main' '1.1.0'
$r = Start-Hook $pc -NoGit
Check 'git 이 없는 PC 에서는 조용히 지나간다' { ($r.A -eq '1.0.0') -and ($r.Error -eq '') }

Write-Host '브랜치'
$pc = New-Pc -Auto @{ a = $true }
$null = Add-Release $pc 'a' 'release_AX' '1.1.0'; $null = Add-Release $pc 'a' 'main' '1.2.0'
$r = Start-Hook $pc
Check '등록에 브랜치가 없고 release_AX 가 있으면 등록에 적고 그 브랜치를 받는다' { ($r.Known.a.source.ref -eq 'release_AX') -and ($r.A -eq '1.1.0') }
$null = Add-Release $pc 'a' 'main' '1.3.0'
Check 'release_AX 를 받는 PC 는 main 이 바뀌어도 업데이트하지 않는다' { (Start-Hook $pc).Calls -eq '' }
$pc = New-Pc -Auto @{ a = $true } -Ref 'main'
$null = Add-Release $pc 'a' 'release_AX' '1.1.0'; $null = Add-Release $pc 'a' 'main' '1.2.0'
$r = Start-Hook $pc
Check '등록에 적힌 브랜치가 release_AX 보다 먼저다' { ($r.Known.a.source.ref -eq 'main') -and ($r.A -eq '1.2.0') }

Write-Host '실패'
$pc = New-Pc
$null = Add-Release $pc 'a' 'main' '1.1.0'; $null = Add-Release $pc 'b' 'main' '1.1.0'
$r = Start-Hook $pc -MkFail 'a'
Check '한 마켓플레이스가 실패해도 다른 마켓플레이스는 업데이트한다' { ($r.A -eq '1.0.0') -and ($r.B -eq '1.1.0') }
Check '실패를 플러그인 이름과 명령으로 알리고 kw-plugins 의 실패로 세지 않는다' {
    ($r.Screen -match '(?m)^  - p-a : 새 버전이 있지만 업데이트하지 못했습니다\.$') -and ($r.Screen -match '(?m)^\s+claude plugin marketplace update a$') -and
        ($r.State -match "(?m)^fails-a=$today;1\s*$") -and ($r.State -notmatch 'updateFails|stuck-step11')
}
Check '실패 알림이 있어도 /reload-plugins 가 맨 끝이다' { $r.Screen.TrimEnd().EndsWith("$reload$esc[0m") }
$r = Start-Hook $pc
Check '실패한 마켓플레이스를 다음 세션에서 다시 업데이트하고 실패 기록을 삭제한다' { ($r.A -eq '1.1.0') -and ($r.State -notmatch 'fails-a') }
$pc = New-Pc -Auto @{ a = $true }
$null = Add-Release $pc 'a' 'main' '1.1.0'
$r = Start-Hook $pc -UpFail 'p-a@a'
Check '플러그인 업데이트 명령이 실패하면 실패로 알리고 /reload-plugins 를 안내하지 않는다' {
    ($r.Screen -match 'p-a : 새 버전이 있지만') -and ($r.Screen -match '(?m)^\s+claude plugin update p-a@a$') -and ($r.Screen -notmatch 'reload-plugins')
}
[System.IO.File]::WriteAllText((Join-Path $pc.Home '.claude\kw-control-tower.state'), "fails-a=$today;3`n", $u8)
$r = Start-Hook $pc
Check '그날 3번 실패한 마켓플레이스는 실행하지 않고 명령을 알린다' { ($r.Calls -eq '') -and ($r.Screen -match '오늘 업데이트가 막혀') -and ($r.Screen -match 'p-a : 새 버전이 있지만') }

Write-Host '리쥼, 클리어, 컴팩트'
$pc = New-Pc -Auto @{ a = $true }
$null = Add-Release $pc 'a' 'main' '1.1.0'
$r = Start-Hook $pc -UpdateOnly -MkFail 'a'
Check '백그라운드 확인은 실패하면 아무것도 내지 않고 횟수도 세지 않는다' { ($r.Raw.Trim() -eq '') -and ($r.State -notmatch 'fails-a') }
$r = Start-Hook $pc -UpdateOnly -Entry 'sdk-cli'
Check '자동 실행 세션에서는 백그라운드 확인을 하지 않는다' { ($r.Raw.Trim() -eq '') -and ($r.Calls -eq '') }
$r = Start-Hook $pc -UpdateOnly
Check '백그라운드 확인은 클로드에게 답변 끝에 버전과 /reload-plugins 를 붙이라고만 지시한다' {
    ($r.A -eq '1.1.0') -and ($r.Screen -eq '') -and ($r.Context -match 'p-a: 버전이 바뀌었습니다\. 1\.0\.0 → 1\.1\.0') -and
        ($r.Context -match '답변 끝') -and ($r.Context.Contains($reload)) -and ($r.Context -notmatch 'GitHub 로그인|git 명의')
}
$r = Start-Hook $pc -UpdateOnly
Check '백그라운드 확인은 바뀐 것이 없으면 아무것도 내지 않는다' { ($r.Raw.Trim() -eq '') -and ($r.Calls -eq '') }
$hooks = (Get-Content (Join-Path $plugin 'hooks\hooks.json') -Raw | ConvertFrom-Json).hooks.SessionStart
Check '새 세션은 기다리고, 리쥼·클리어·컴팩트·포크는 백그라운드로 실행한다' {
    ($hooks.Count -eq 2) -and ($hooks[0].matcher -eq 'startup') -and (-not $hooks[0].hooks[0].async) -and ($hooks[0].hooks[0].statusMessage -match '업데이트를 확인하고 있습니다') -and
        ($hooks[1].matcher -eq 'resume|clear|compact|fork') -and ($hooks[1].hooks[0].async -eq $true) -and ($hooks[1].hooks[0].args[-1] -eq '-UpdateOnly')
}

Write-Host '판정 함수'
$lib = Join-Path $plugin 'scripts\plugin-updates.ps1'
if (Test-Path $lib) { . $lib }
function Get-Prop($Object, [string]$Name) { if ($null -ne $Object -and $Object.PSObject.Properties[$Name]) { $Object.$Name } }
Check '공식 마켓플레이스는 값이 없으면 켜진 것으로 본다' { (Test-AutoUpdate $null $null 'claude-plugins-official') -and -not (Test-AutoUpdate $null $null 'x') }
Check '공식 마켓플레이스는 하루에 한 번만 업데이트한다' {
    (-not (Test-UpdateDue "old;$today" 'new' $true)) -and (Test-UpdateDue 'old;2000-01-01' 'new' $true) -and (Test-UpdateDue "old;$today" 'new' $false) -and -not (Test-UpdateDue 'new;2000-01-01' 'new' $false)
}
Check '등록에 적힌 브랜치가 GitHub 에 없으면 다른 브랜치로 바꾸지 않는다' {
    $sha = 'a' * 40
    ($null -eq (Get-RemoteChoice "$sha`tHEAD`n$sha`trefs/heads/release_AX" 'stable')) -and ((Get-RemoteChoice "$sha`tHEAD" '').Ref -eq '')
}

Get-ChildItem -LiteralPath $tmp -Recurse -Force -File | ForEach-Object { $_.Attributes = 'Normal' }
Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
Write-Host ''
if ($script:FailList.Count -eq 0) { Write-Host "통과 $($script:Pass) 건, 실패 없음"; exit 0 }
Write-Host "통과 $($script:Pass) 건, 실패 $($script:FailList.Count) 건"
foreach ($f in $script:FailList) { Write-Host "  - $f" }
exit 1
