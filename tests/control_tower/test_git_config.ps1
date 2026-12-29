# git 설정을 사용자 폴더의 파일 하나로 모으는 기능(세션 점검 훅의 질문 19, 동기화 단계 12)을 검사한다.
#
# 가짜 홈만 쓴다. 실제 .gitconfig 와 실제 사용자 환경 변수를 수정하지 않는다. git 은 진짜를 실행한다.
#
#   pwsh -NoProfile -File tests/control_tower/test_git_config.ps1
Set-StrictMode -Off
$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [System.Text.UTF8Encoding]::new($false)
$plugin = Join-Path (Split-Path -Parent (Split-Path -Parent $PSScriptRoot)) 'plugins\kw-control-tower'
$ps7 = (Get-Process -Id $PID).Path
$u8 = [System.Text.UTF8Encoding]::new($false)
$script:Pass = 0; $script:FailList = @()
function Check([string]$Name, [scriptblock]$Body) {
    $ok = $false; $why = ''
    try { $ok = [bool](& $Body) } catch { $why = " ($($_.Exception.Message))" }
    if ($ok) { $script:Pass++; Write-Host "  ok   $Name" } else { $script:FailList += $Name; Write-Host "  FAIL $Name$why" -ForegroundColor Red }
}
function Get-FunctionText([string]$File, [string]$Name) {
    $ast = [System.Management.Automation.Language.Parser]::ParseFile($File, [ref]$null, [ref]$null)
    $ast.Find({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq $Name }.GetNewClosure(), $true).Extent.Text
}
$realValue = [Environment]::GetEnvironmentVariable('GIT_CONFIG_GLOBAL', 'User')
$syncFile = Join-Path $plugin 'scripts\sync.ps1'; $hookFile = Join-Path $plugin 'hooks\session-check.ps1'
foreach ($f in 'Test-GitConfigSplit', 'Read-GitConfig', 'Merge-GitConfig') { Invoke-Expression (Get-FunctionText $syncFile $f) }
$tmp = Join-Path ([System.IO.Path]::GetTempPath()) ("kwct-git-" + [guid]::NewGuid().ToString('n').Substring(0, 8))
New-Item -ItemType Directory -Force -Path $tmp | Out-Null
$saved = @{}; foreach ($k in 'GIT_CONFIG_GLOBAL', 'USERPROFILE', 'HOME', 'HOMEDRIVE', 'HOMEPATH') { $saved[$k] = [Environment]::GetEnvironmentVariable($k) }
try {

Write-Host '대상 판정'
Check '세션 점검 훅과 동기화의 판정 함수가 글자 그대로 같다' { (Get-FunctionText $hookFile 'Test-GitConfigSplit') -ceq (Get-FunctionText $syncFile 'Test-GitConfigSplit') }
$cases = @(
    @{ N = '홈 폴더가 네트워크 드라이브이면 대상이다'; Want = $true }
    @{ N = 'Git Bash 가 HOME 을 같은 드라이브로 정해도 대상이다'; Home = 'U:/'; Want = $true }
    @{ N = '홈 폴더가 사용자 폴더와 같으면 대상이 아니다'; Drive = 'C:'; Path = '\Users\a'; Want = $false }
    @{ N = '홈 폴더 값이 없으면 대상이 아니다'; Drive = ''; Path = ''; Want = $false }
    @{ N = 'HOME 을 직접 정했으면 대상이 아니다'; Home = 'D:\my'; Want = $false }
    @{ N = '이 창에 GIT_CONFIG_GLOBAL 이 있으면 대상이 아니다'; Global = 'D:\g'; Want = $false }
    @{ N = '사용자 환경 변수에 이미 있으면 대상이 아니다'; User = 'C:\Users\a\.gitconfig'; Want = $false }
    @{ N = 'USERPROFILE 을 바꾼 시험용 환경은 대상이 아니다'; Real = 'C:\Users\b'; Want = $false }
)
foreach ($c in $cases) {
    Check $c.N {
        $env:USERPROFILE = 'C:\Users\a'; $env:GIT_CONFIG_GLOBAL = $c.Global; $env:HOME = $c.Home
        $env:HOMEDRIVE = $(if ($c.ContainsKey('Drive')) { $c.Drive } else { 'U:' }); $env:HOMEPATH = $(if ($c.ContainsKey('Path')) { $c.Path } else { '\' })
        (Test-GitConfigSplit $c.User $(if ($c.Real) { $c.Real } else { 'C:\Users\a' })) -eq $c.Want
    }
}
foreach ($k in $saved.Keys) { [Environment]::SetEnvironmentVariable($k, $saved[$k]) }

Write-Host '설정 옮기기'
$src = Join-Path $tmp 'src.gitconfig'; $dst = Join-Path $tmp 'dst.gitconfig'
$srcText = @"
[user]
	name = 홍길동
	email = hong@example.com
[core]
	longpaths
[credential "https://github.com"]
	helper = 
	helper = !'C:\\Program Files\\GitHub CLI\\gh.exe' auth git-credential
[alias]
	say = "!echo \"a b\" # c"
[include]
	path = more/extra.gitconfig
"@
$dstText = "# 직접 쓴 설명`n[user]`n`tname = OLD`n`temail = old@example.com`n[diff]`n`ttool = vimdiff`n"
[System.IO.File]::WriteAllText($src, $srcText, $u8); [System.IO.File]::WriteAllText($dst, $dstText, $u8)
Merge-GitConfig @($src) $dst
Check '지금 쓰는 이름과 메일이 이긴다' { ((git config --file $dst --get-all user.name) -eq '홍길동') -and ((git config --file $dst --get-all user.email) -eq 'hong@example.com') }
Check '빈 값과 여러 줄인 로그인 연결을 순서대로 옮긴다' {
    $h = @(git config --file $dst --get-all credential.https://github.com.helper)
    ($h.Count -eq 2) -and ($h[0] -eq '') -and ($h[1] -eq "!'C:\Program Files\GitHub CLI\gh.exe' auth git-credential")
}
Check '따옴표와 값 없는 항목을 옮긴다' { ((git config --file $dst alias.say) -eq '!echo "a b" # c') -and ((git config --file $dst --type=bool core.longpaths) -eq 'true') }
Check '다른 파일을 불러오는 상대 경로를 전체 경로로 바꾼다' { (git config --file $dst --no-includes include.path) -eq "$($tmp.Replace('\', '/'))/more/extra.gitconfig" }
Check '사용자 폴더에만 있던 항목과 설명을 남긴다' { ((git config --file $dst diff.tool) -eq 'vimdiff') -and ([System.IO.File]::ReadAllText($dst).Contains('# 직접 쓴 설명')) }
Check '백업을 남기고 원본과 임시 파일을 그대로 정리한다' {
    ([System.IO.File]::ReadAllText("$dst.kw.bak") -ceq $dstText) -and ([System.IO.File]::ReadAllText($src) -ceq $srcText) -and -not (Test-Path "$dst.kwtmp")
}
$before = [System.IO.File]::ReadAllText($dst)
Merge-GitConfig @($src) $dst
Check '두 번 실행해도 결과가 같다' { (@(Read-GitConfig $dst | ForEach-Object { "$($_.Key)=$($_.Value)" }) -join '|') -ceq (& { [System.IO.File]::WriteAllText("$tmp\b", $before, $u8); @(Read-GitConfig "$tmp\b" | ForEach-Object { "$($_.Key)=$($_.Value)" }) -join '|' }) }
$new = Join-Path $tmp 'new.gitconfig'
Merge-GitConfig @() $new
Check '옮길 설정이 없으면 빈 파일을 만든다' { (Test-Path $new) -and ((Get-Item $new).Length -eq 0) }
[System.IO.File]::WriteAllText("$tmp\bad", "[user`nname"); $keep = [System.IO.File]::ReadAllText($dst)
Check '형식 오류이면 오류로 멈추고 기존 파일을 바꾸지 않는다' {
    $threw = $false; try { Merge-GitConfig @("$tmp\bad") $dst } catch { $threw = $true }
    $threw -and ([System.IO.File]::ReadAllText($dst) -ceq $keep) -and -not (Test-Path "$dst.kwtmp")
}
Write-Host '순서와 여러 파일'
[System.IO.File]::WriteAllText("$tmp\corp", "[user]`n`temail = corp@x`n", $u8)
$orders = @(
    @{ N = '불러오는 파일 뒤에 적은 메일'; S = "[user]`n`tname = a`n[include]`n`tpath = corp`n[user]`n`temail = mine@x`n"; T = '' }
    @{ N = '사용자 폴더에 다른 메일이 있을 때의 메일'; S = "[include]`n`tpath = corp`n[user]`n`temail = mine@x`n"; T = "[user]`n`temail = old@x`n`tsigningkey = k`n" }
    @{ N = '사용자 폴더의 파일이 다른 파일을 불러올 때의 메일'; S = "[user]`n`temail = mine@x`n"; T = "[user]`n`temail = old@x`n`tsigningkey = k`n[include]`n`tpath = corp`n" }
)
foreach ($o in $orders) {
    [System.IO.File]::WriteAllText("$tmp\os", $o.S, $u8); [System.IO.File]::WriteAllText("$tmp\ot", $o.T, $u8)
    Merge-GitConfig @("$tmp\os") "$tmp\ot"
    Check "$($o.N)이 바뀌지 않는다" { (git config --file "$tmp\ot" --includes user.email) -eq 'mine@x' }
}
[System.IO.File]::WriteAllBytes("$tmp\bad", [byte[]]($u8.GetBytes("[user]`n`tname = ") + 0xB1, 0xE8 + $u8.GetBytes("`n"))); [System.IO.File]::WriteAllText("$tmp\ot", '')
Merge-GitConfig @("$tmp\bad") "$tmp\ot"
Check 'UTF-8 이 아닌 이름을 바이트 그대로 옮긴다' { [Convert]::ToHexString([System.IO.File]::ReadAllBytes("$tmp\ot")).Contains('B1E8') }
[System.IO.File]::WriteAllText("$tmp\bom", "[user]`n`tname = b`n", [System.Text.UTF8Encoding]::new($true)); [System.IO.File]::WriteAllText("$tmp\ot", $dstText, $u8)
Merge-GitConfig @("$tmp\os", "$tmp\bom") "$tmp\ot"
Check '파일 2개를 차례로 옮기고 맨 앞의 UTF-8 표시를 뺀다' { ((git config --file "$tmp\ot" user.name) -eq 'b') -and ((git config --file "$tmp\ot" user.email) -eq 'mine@x') }
Check '옮긴 값이 다르면 멈추고 기존 파일을 바꾸지 않는다' {
    $real = ${function:Read-GitConfig}; $keep = [System.IO.File]::ReadAllText("$tmp\ot"); $threw = $false
    function Read-GitConfig([string]$File, [switch]$Includes) { foreach ($e in @(& $real $File -Includes:$Includes)) { if ($File -like '*.kwtmp') { $e.Value = 'broken' }; $e } }
    try { Merge-GitConfig @("$tmp\os") "$tmp\ot" } catch { $threw = "$_" -match '확인 실패' }
    $threw -and ([System.IO.File]::ReadAllText("$tmp\ot") -ceq $keep)
}

$ot = "$tmp\ot".Replace('\', '/')
[System.IO.File]::WriteAllText("$tmp\os", "[user]`n`temail = mine@x`n[include]`n`tpath = $ot`n", $u8); [System.IO.File]::WriteAllText("$tmp\ot", "[user]`n`tname = nm`n", $u8)
Merge-GitConfig @("$tmp\os") "$tmp\ot"
Check '사용자 폴더의 파일을 불러오던 설정을 옮겨도 자기 자신을 불러오지 않는다' { ((git config --file "$tmp\ot" --includes user.name) -eq 'nm') -and ((git config --file "$tmp\ot" --includes user.email) -eq 'mine@x') }
[System.IO.File]::WriteAllText("$tmp\loop", "[include]`n`tpath = $ot`n", $u8); [System.IO.File]::WriteAllText("$tmp\os", "[include]`n`tpath = loop`n", $u8); [System.IO.File]::WriteAllText("$tmp\ot", "[user]`n`tname = nm`n", $u8)
[System.IO.File]::WriteAllText("$tmp\ms", "[include]`n`tpath = $tmp/mt`n[safe]`n`tdirectory = D:/c`n".Replace('\', '/'), $u8); [System.IO.File]::WriteAllText("$tmp\mt", "[safe]`n`tdirectory = D:/a`n`tdirectory = D:/b`n", $u8)
Merge-GitConfig @("$tmp\ms") "$tmp\mt"
Check '사용자 폴더의 파일을 불러오던 설정은 여러 값을 모두 남긴다' { "$(git config --file "$tmp\mt" --get-all safe.directory)" -eq 'D:/a D:/b D:/c' }
[System.IO.File]::WriteAllText("$tmp\cs", "[includeIf `"gitdir:c:/w/`"]`n`tpath = corp`n[includeIf `"gitdir:C:/w/`"]`n`tpath = corp`n", $u8); [System.IO.File]::WriteAllText("$tmp\ct", '')
Merge-GitConfig @("$tmp\cs") "$tmp\ct"
Check '대소문자만 다른 조건의 경로도 모두 바꾼다' { @(git config --file "$tmp\ct" --list | Where-Object { $_ -match '^includeif\.' -and $_ -like '*=?:/*/corp' }).Count -eq 2 }
Check '다른 파일을 거쳐 자기 자신을 불러오면 되돌리고 멈춘다' {
    $threw = $false; try { Merge-GitConfig @("$tmp\os") "$tmp\ot" } catch { $threw = $true }
    $threw -and ((git config --file "$tmp\ot" --includes user.name) -eq 'nm')
}
[System.IO.File]::WriteAllText("$tmp\os", "[user]`n`temail = mine@x`n[includeIf `"gitdir:./work/`"]`n`tpath = corp`n", $u8)
[System.IO.File]::WriteAllText("$tmp\keep", "[alias]`n`tst = status`n", $u8); [System.IO.File]::WriteAllText("$tmp\ot", "[include]`n`tpath = keep`n", $u8); Set-ItemProperty -LiteralPath "$tmp\ot" -Name IsReadOnly -Value $true
New-Item -ItemType Directory -Force -Path "$tmp\sub" | Out-Null; Move-Item -LiteralPath "$tmp\ot" -Destination "$tmp\sub\ot"; Copy-Item "$tmp\keep" "$tmp\sub\keep"
Merge-GitConfig @("$tmp\os") "$tmp\sub\ot"
Check 'gitdir:./ 조건을 전체 경로로 바꾼다' { "$(git config --file "$tmp\sub\ot" --name-only --list)".Contains("includeif.gitdir:$($tmp.Replace('\', '/'))/work/.path", [StringComparison]::OrdinalIgnoreCase) }
Check '읽기 전용 파일이어도 옮기고 거기에만 있던 불러오기를 남긴다' { (git config --file "$tmp\sub\ot" --includes alias.st) -eq 'status' }

Write-Host '세션 점검 훅과 동기화'
# 플러그인 폴더의 복사본에서 실제 사용자 폴더와 사용자 환경 변수를 읽고 쓰는 곳만 가짜로 바꾼다. 다른 단계가 이 PC 를 바꾸지 않게
# 목록을 비우고, 훅이 동기화에 전달하는 단계를 12 로 제한한다.
$root = Join-Path $tmp 'root'; Copy-Item -LiteralPath $plugin -Destination $root -Recurse
$m = Get-Content (Join-Path $root 'manifest.json') -Raw | ConvertFrom-Json
foreach ($k in 'marketplaces', 'required', 'suggested', 'retiredPlugins', 'retiredMarketplaces', 'retiredSkills', 'retiredHooks') { $m.$k = @() }
[System.IO.File]::WriteAllText((Join-Path $root 'manifest.json'), ($m | ConvertTo-Json -Depth 9), $u8)
$swap = @(
    @("[Environment]::GetEnvironmentVariable('GIT_CONFIG_GLOBAL', 'User')", "`$(if (Test-Path `$env:FAKE_REG) { [IO.File]::ReadAllText(`$env:FAKE_REG) })", 1),
    @("[Environment]::GetFolderPath('UserProfile')", "`$env:FAKE_REAL", 1)
)
foreach ($f in 'scripts\sync.ps1', 'hooks\session-check.ps1') {
    $p = Join-Path $root $f; $t = [System.IO.File]::ReadAllText($p)
    $pairs = $swap
    if ($f -like '*sync*') { $pairs += , @("[Environment]::SetEnvironmentVariable('GIT_CONFIG_GLOBAL', `$gitTarget, 'User')", "[IO.File]::WriteAllText(`$env:FAKE_REG, `$gitTarget)", 1) }
    else { $pairs += , @("-Steps (`$runSteps -join ',')", "-Steps (@(`$runSteps | Where-Object { `$_ -eq 12 }) -join ',')", 1) }
    foreach ($x in $pairs) {
        if ([regex]::Matches($t, [regex]::Escape($x[0])).Count -ne $(if ($f -like '*check*' -and $x[0] -notlike '-Steps*') { 2 } else { $x[2] })) { throw "바꿀 코드가 $($x[2])곳이 아님: $f $($x[0])" }
        $t = $t.Replace($x[0], $x[1])
    }
    [System.IO.File]::WriteAllText($p, $t, $u8)
}
function New-GitPc {
    $h = Join-Path $tmp ([guid]::NewGuid().ToString('n').Substring(0, 6)); $net = "$h-net"
    New-Item -ItemType Directory -Force -Path (Join-Path $h '.claude\plugins'), $net | Out-Null
    [System.IO.File]::WriteAllText("$h\.claude\settings.json", '{"outputStyle":"x","model":"x"}', $u8)
    New-Item -ItemType Directory -Force -Path "$net\.config\git" | Out-Null; [System.IO.File]::WriteAllText("$net\.config\git\config", "[pull]`n`trebase = true`n", $u8)
    [System.IO.File]::WriteAllText("$net\.gitconfig", $srcText, $u8); [System.IO.File]::WriteAllText("$h\.gitconfig", $dstText, $u8)
    @{ Home = $h; Net = $net; Reg = "$h-reg" }
}
function Start-GitHook($Pc, [string]$Real = $Pc.Home, [switch]$UpdateOnly) {
    $drive = $Pc.Net.Substring(0, 2); $path = $Pc.Net.Substring(2)
    $out = & $ps7 -NoProfile -NonInteractive -ExecutionPolicy Bypass -Command ("`$env:USERPROFILE='$($Pc.Home)'; `$env:HOMEDRIVE='$drive'; `$env:HOMEPATH='$path'; `$env:HOME=`$null; `$env:XDG_CONFIG_HOME=`$null; " +
        "`$env:GIT_CONFIG_GLOBAL=`$null; `$env:FAKE_REG='$($Pc.Reg)'; `$env:FAKE_REAL='$Real'; `$env:CLAUDE_PLUGIN_ROOT='$root'; & '$root\hooks\session-check.ps1' $(if ($UpdateOnly) { '-UpdateOnly' })") 2>&1
    $st = "$($Pc.Home)\.claude\kw-control-tower.state"; $err = "$($Pc.Home)\.claude\kw-control-tower.error"
    @{ Raw = "$out"; Reg = "$(if (Test-Path $Pc.Reg) { Get-Content $Pc.Reg -Raw })"; Quiet = "$out" -match 'GIT_CONFIG_GLOBAL 을 `'; State = "$(if (Test-Path $st) { Get-Content $st -Raw })"; Error = "$(if (Test-Path $err) { Get-Content $err -Raw })" }
}
$pc = New-GitPc
$r = Start-GitHook $pc -UpdateOnly
Check '백그라운드 확인에서는 바꾸지 않는다' { $r.Reg -eq '' }
$r = Start-GitHook $pc -Real 'C:\Users\someone-else'
Check '시험용 환경에서는 바꾸지 않는다' { ($r.Reg -eq '') -and ([System.IO.File]::ReadAllText("$($pc.Home)\.gitconfig") -ceq $dstText) }
$r = Start-GitHook $pc
Check '새 세션에서 설정을 옮기고 환경 변수를 정한 뒤 알린다' {
    ($r.Reg -eq "$($pc.Home)\.gitconfig") -and ((git config --file "$($pc.Home)\.gitconfig" user.email) -eq 'hong@example.com') -and ($r.Raw -match '모두 닫고 새로 열면') -and $r.Quiet -and ($r.Error -eq '')
}
Check '.config\git\config 의 항목도 옮긴다' { (git config --file "$($pc.Home)\.gitconfig" pull.rebase) -eq 'true' }
Check '네트워크 드라이브의 파일을 수정하지 않는다' { [System.IO.File]::ReadAllText("$($pc.Net)\.gitconfig") -ceq $srcText }
$r = Start-GitHook $pc
Check '다음 세션에서는 다시 실행하지 않는다' { ($r.Reg -ne '') -and ($r.Raw -notmatch 'systemMessage') }
Check '이전에 연 터미널의 세션에는 클로드에게만 새 위치를 지정하라고 알린다' { $r.Quiet }
$r = Start-GitHook $pc -UpdateOnly
Check '이어서 연 세션에도 새 위치를 지정하라고 알린다' { $r.Quiet -and ($r.Raw -notmatch 'systemMessage') }
$pc = New-GitPc; Remove-Item -LiteralPath $pc.Net -Recurse -Force
$r = Start-GitHook $pc
Check '홈 폴더에 접속할 수 없으면 바꾸지 않고 날짜를 적는다' { ($r.Reg -eq '') -and ($r.State -match "gitConfigWait=$(Get-Date -Format 'yyyy-MM-dd')") }
$r = Start-GitHook $pc
Check '접속하지 못한 날에는 동기화를 다시 호출하지 않는다' { $r.Raw.Trim() -eq '' }
$pc = New-GitPc; [System.IO.File]::WriteAllText("$($pc.Net)\.gitconfig", "[user`nname", $u8)
$r = Start-GitHook $pc
Check '옮기지 못하면 환경 변수를 정하지 않고 실패를 알린다' { ($r.Reg -eq '') -and ($r.Raw -match 'git 설정을 옮기지 못했습니다') -and ([System.IO.File]::ReadAllText("$($pc.Home)\.gitconfig") -ceq $dstText) }
Check '실제 사용자 환경 변수를 바꾸지 않았다' { [Environment]::GetEnvironmentVariable('GIT_CONFIG_GLOBAL', 'User') -eq $realValue }

} finally {
    foreach ($k in $saved.Keys) { [Environment]::SetEnvironmentVariable($k, $saved[$k]) }
    Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
}
Write-Host ''
if ($script:FailList.Count -eq 0) { Write-Host "통과 $($script:Pass) 건, 실패 없음"; exit 0 }
Write-Host "통과 $($script:Pass) 건, 실패 $($script:FailList.Count) 건"
foreach ($f in $script:FailList) { Write-Host "  - $f" }
exit 1