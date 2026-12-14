# 컨트롤 타워가 업데이트할 다른 마켓플레이스를 고르는 함수다. 세션 점검 훅과 동기화가 함께 불러온다.
#
# 이 파일 이름은 disciplined-coder 와의 약속이다. 설치되고 활성화된 컨트롤 타워에 이 파일이 있으면 disciplined-coder 는
# 자기 업데이트를 직접 확인하지 않는다. 이름을 바꾸면 두 플러그인이 같은 업데이트를 각자 실행한다.
#
# 불러오는 쪽에 Get-Prop, Read-Json, Test-TakesRef 가 있어야 한다.
# 근거는 docs/superpowers/specs/2026-12-14-plugin-updater-design.md 에 있다.

try { [Console]::OutputEncoding = [System.Text.UTF8Encoding]::new($false) } catch { }

# 브랜치가 적혀 있지 않은 등록에서 먼저 찾는 배포 브랜치다.
$script:ReleaseBranch = 'release_AX'

# 자동 업데이트 값이 없을 때 클로드 코드가 켜진 것으로 보는 Anthropic 공식 마켓플레이스다.
# https://code.claude.com/docs/en/plugins/marketplace-reference.md 의 Official marketplace names 를 옮겼다.
$script:OfficialMarketplaces = @(
    'claude-code-marketplace', 'claude-code-plugins', 'claude-plugins-official', 'anthropic-marketplace', 'anthropic-plugins',
    'agent-skills', 'anthropic-agent-skills', 'life-sciences', 'knowledge-work-plugins', 'claude-for-legal',
    'claude-for-financial-services', 'financial-services-plugins', 'first-party-plugins', 'claude-tag-plugins')

function Test-AutoUpdate($Settings, $Known, [string]$Name) {
    # 클로드 코드와 같은 순서로 본다. 전역 설정, 등록 파일, 기본값이다.
    foreach ($reg in @((Get-Prop (Get-Prop $Settings 'extraKnownMarketplaces') $Name), (Get-Prop $Known $Name))) {
        $v = Get-Prop $reg 'autoUpdate'
        if ($null -ne $v) { return ($v -eq $true) }
    }
    return ($script:OfficialMarketplaces -contains $Name)
}

function Get-UserEntry($InstalledOf, [string]$Id) {
    # claude plugin update 는 사용자 범위로 설치한 것만 업데이트하므로 그 기록만 본다.
    foreach ($e in @(Get-Prop $InstalledOf $Id)) {
        if ($null -ne $e -and @($null, 'user') -contains (Get-Prop $e 'scope')) { return $e }
    }
    return $null
}

function Get-UpdateTargets($Settings, $Known, $InstalledOf, [string[]]$Skip) {
    # 설치된 플러그인이 있고 자동 업데이트가 켜진 마켓플레이스를 돌려준다. $Skip 은 목록(manifest.json)이 따로 다루는 이름이다.
    if ($null -eq $InstalledOf) { return }
    $byMk = [ordered]@{}
    foreach ($id in @($InstalledOf.PSObject.Properties.Name)) {
        $i = $id.LastIndexOf('@')
        if ($i -lt 1 -or $null -eq (Get-UserEntry $InstalledOf $id)) { continue }
        $name = $id.Substring($i + 1)
        if ($Skip -contains $name) { continue }
        if (-not $byMk.Contains($name)) { $byMk[$name] = [System.Collections.ArrayList]::new() }
        [void]$byMk[$name].Add($id)
    }
    foreach ($name in @($byMk.Keys)) {
        if (-not (Test-AutoUpdate $Settings $Known $name)) { continue }
        $reg = Get-Prop $Known $name
        if ($null -eq $reg) { $reg = Get-Prop (Get-Prop $Settings 'extraKnownMarketplaces') $name }
        if (-not (Test-TakesRef $reg)) { continue }
        $src = Get-Prop $reg 'source'
        $url = if (Get-Prop $src 'repo') { "https://github.com/$(Get-Prop $src 'repo').git" } else { "$(Get-Prop $src 'url')" }
        # git 이 주소가 아니라 옵션으로 읽을 수 있는 값은 쓰지 않는다.
        if ($url -notmatch '^(https://|ssh://|git@|file:///)') { continue }
        @{ Name = $name; Url = $url; Ref = "$(Get-Prop $src 'ref')"; Ids = @($byMk[$name]) }
    }
}

function Start-RemoteCheck($Target) {
    # git ls-remote 를 시작만 하고 기다리지 않는다. 로그인 창과 비밀번호 질문은 열지 않는다.
    $psi = [System.Diagnostics.ProcessStartInfo]::new('git')
    foreach ($a in @('ls-remote', $Target.Url, 'HEAD', "refs/heads/$script:ReleaseBranch")) { $psi.ArgumentList.Add($a) }
    if ($Target.Ref) { $psi.ArgumentList.Add("refs/heads/$($Target.Ref)") }
    $psi.UseShellExecute = $false
    $psi.CreateNoWindow = $true
    $psi.RedirectStandardInput = $true; $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
    $psi.Environment['GIT_TERMINAL_PROMPT'] = '0'
    $psi.Environment['GCM_INTERACTIVE'] = 'never'
    $psi.Environment['GIT_SSH_COMMAND'] = 'ssh -oBatchMode=yes'
    try {
        $p = [System.Diagnostics.Process]::Start($psi)
        $p.StandardInput.Close()
        return @{ Process = $p; Out = $p.StandardOutput.ReadToEndAsync(); Err = $p.StandardError.ReadToEndAsync() }
    } catch { return $null }   # git 이 없는 PC 다
}

function Wait-RemoteCheck($Check, [datetime]$Until) {
    # $Until 까지 기다리고 출력을 돌려준다. 넘기거나 실패하면 $null 이다.
    if ($null -eq $Check) { return $null }
    $left = [int][Math]::Max(0, ($Until - [datetime]::UtcNow).TotalMilliseconds)
    if (-not $Check.Process.WaitForExit($left)) { try { $Check.Process.Kill($true) } catch { }; return $null }
    if ($Check.Process.ExitCode -ne 0) { return $null }
    return $Check.Out.Result
}

function Get-RemoteChoice([string]$Text, [string]$Ref) {
    # 받을 브랜치와 그 commit 번호를 고른다. 등록에 적힌 브랜치, 배포 브랜치, 기본 브랜치 순서다.
    # Ref 가 비어 있으면 기본 브랜치다. 적힌 브랜치가 GitHub 에 없으면 다른 브랜치로 바꾸지 않고 $null 을 돌려준다.
    $heads = @{}
    foreach ($m in [regex]::Matches("$Text", '(?m)^([0-9a-f]{40})\t(\S+)\r?$')) { $heads[$m.Groups[2].Value] = $m.Groups[1].Value }
    if ($Ref) {
        if ($heads["refs/heads/$Ref"]) { return @{ Ref = $Ref; Sha = $heads["refs/heads/$Ref"]; Switch = $false } }
        return $null
    }
    if ($heads["refs/heads/$script:ReleaseBranch"]) { return @{ Ref = $script:ReleaseBranch; Sha = $heads["refs/heads/$script:ReleaseBranch"]; Switch = $true } }
    if ($heads['HEAD']) { return @{ Ref = ''; Sha = $heads['HEAD']; Switch = $false } }
    return $null
}

function Test-UpdateDue([string]$Record, [string]$Sha, [bool]$Official) {
    # 업데이트를 마친 commit 번호와 날짜('<commit>;<날짜>')를 GitHub 와 비교한다. 공식 마켓플레이스는 하루에 10번 넘게
    # 바뀌므로 하루에 한 번만 업데이트한다. 매번 하면 새 세션을 열 때마다 기다리게 된다.
    $done, $day = $Record -split ';'
    if ($done -eq $Sha) { return $false }
    return -not ($Official -and $day -eq [datetime]::Now.ToString('yyyy-MM-dd'))
}

function Get-ListedVersion([string]$Dir, [string]$Plugin) {
    # 내려받은 마켓플레이스에 적힌 플러그인 버전이다. 클로드 코드와 같이 plugin.json, marketplace.json 순서로 본다.
    # 코드가 다른 저장소에 있거나 버전이 적혀 있지 않으면 $null 이다.
    try {
        $entry = @(Get-Prop (Read-Json "$Dir\.claude-plugin\marketplace.json") 'plugins') | Where-Object { (Get-Prop $_ 'name') -eq $Plugin } | Select-Object -First 1
        $src = Get-Prop $entry 'source'
        if ($src -isnot [string] -or -not $src.StartsWith('./')) { return $null }
        $path = [System.IO.Path]::Combine($Dir, $src.Substring(2).Replace('/', '\'), '.claude-plugin\plugin.json')
        $v = if ([System.IO.File]::Exists($path)) { Get-Prop (Read-Json $path) 'version' }
        if (-not $v) { $v = Get-Prop $entry 'version' }
        if ($v) { return "$v" }
    } catch { }
    return $null
}

function Get-UpdateFailureLines($Target) {
    # 업데이트하지 못한 마켓플레이스의 알림이다. 플러그인 이름과 직접 실행할 명령을 적는다.
    $names = @($Target.Ids | ForEach-Object { $_.Substring(0, $_.LastIndexOf('@')) }) -join ', '
    "  - $names : 새 버전이 있지만 업데이트하지 못했습니다."
    '  지금 업데이트하려면 아래를 실행해 주십시오.'
    "      claude plugin marketplace update $($Target.Name)"
    foreach ($id in $Target.Ids) { "      claude plugin update $id" }
}
