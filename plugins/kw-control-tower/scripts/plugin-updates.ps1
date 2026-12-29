# 컨트롤 타워가 업데이트할 다른 마켓플레이스를 고르는 함수다. 세션 점검 훅과 동기화가 함께 불러온다.
#
# 이 파일 이름은 disciplined-coder 와의 약속이다. 설치되고 활성화된 컨트롤 타워에 이 파일이 있으면 disciplined-coder 는
# 자기 업데이트를 직접 확인하지 않는다. 이름을 바꾸면 두 플러그인이 같은 업데이트를 각자 실행한다.
#
# 불러오는 쪽에 Get-Prop, Read-Json, Test-TakesRef 가 있어야 한다.
# 근거는 docs/superpowers/specs/2026-12-14-plugin-updater-design.md 에 있다.

try { [Console]::OutputEncoding = [System.Text.UTF8Encoding]::new($false) } catch { }

# 자동으로 업데이트하는 유일한 브랜치다. 허용한 저장소(manifest.json 의 releaseBranchRepos)에서만 받는다(2026-12-22 사용자 결정).
$script:ReleaseBranch = 'release_AX'

# 자동 업데이트 값이 없을 때 클로드 코드가 켜진 것으로 보는 Anthropic 공식 마켓플레이스다.
# https://code.claude.com/docs/en/plugins/marketplace-reference.md 의 Official marketplace names 를 옮겼다.
$script:OfficialMarketplaces = @(
    'claude-code-marketplace', 'claude-code-plugins', 'claude-plugins-official', 'anthropic-marketplace', 'anthropic-plugins',
    'agent-skills', 'anthropic-agent-skills', 'life-sciences', 'knowledge-work-plugins', 'claude-for-legal',
    'claude-for-financial-services', 'financial-services-plugins', 'first-party-plugins', 'claude-tag-plugins')

# 공식이지만 클로드 코드가 값이 없을 때 꺼진 것으로 보는 마켓플레이스다.
$script:OfficialOffByDefault = @('knowledge-work-plugins', 'first-party-plugins')

# git 은 절대 경로로 실행한다. 작업 폴더에 놓인 같은 이름의 프로그램을 실행하지 않기 위해서다.
# Get-Command 는 처음 부를 때 135밀리초가 걸려(2026-12-14 측정) PATH 를 직접 본다.
$script:GitExe = ''
foreach ($d in "$env:PATH".Split(';')) {
    $d = $d.Trim('"', ' ')
    if ($d -match '^[A-Za-z]:\\' -and [System.IO.File]::Exists("$($d.TrimEnd('\'))\git.exe")) { $script:GitExe = "$($d.TrimEnd('\'))\git.exe"; break }
}

function Test-UpdatesOff {
    # 사용자가 환경 변수로 자동 업데이트를 모두 껐는지 본다. 클로드 코드와 같은 변수를 쓴다.
    $on = { param($n) "$([Environment]::GetEnvironmentVariable($n))" -match '^(1|true|yes|on)$' }
    if (& $on 'FORCE_AUTOUPDATE_PLUGINS') { return $false }
    return (& $on 'DISABLE_UPDATES') -or (& $on 'DISABLE_AUTOUPDATER') -or (& $on 'CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC')
}

function Test-AutoUpdate($Settings, $Known, [string]$Name) {
    # 클로드 코드와 같은 순서로 본다. 전역 설정, 등록 파일, 기본값이다.
    foreach ($reg in @((Get-Prop (Get-Prop $Settings 'extraKnownMarketplaces') $Name), (Get-Prop $Known $Name))) {
        $v = Get-Prop $reg 'autoUpdate'
        if ($null -ne $v) { return ($v -eq $true) }
    }
    return ($script:OfficialMarketplaces -contains $Name) -and ($script:OfficialOffByDefault -notcontains $Name)
}

function Get-UserEntry($InstalledOf, [string]$Id) {
    # 프로젝트 범위로 설치한 것은 그 프로젝트의 몫이라 사용자 범위의 기록만 본다.
    foreach ($e in @(Get-Prop $InstalledOf $Id)) {
        if ($null -ne $e -and @($null, 'user') -contains (Get-Prop $e 'scope')) { return $e }
    }
    return $null
}

function Get-SourceUrl($Source) {
    # 등록의 source 에서 git 주소를 만든다. git 이 주소가 아니라 옵션으로 읽을 수 있는 값은 쓰지 않는다.
    $url = if (Get-Prop $Source 'repo') { "https://github.com/$(Get-Prop $Source 'repo').git" } else { "$(Get-Prop $Source 'url')" }
    if ($url -match '^(https://|ssh://|git@|file:///)') { return $url }
    return $null
}

function Test-ReleaseRepo([string]$Url, $Repos) {
    # release_AX 를 배포 브랜치로 쓰기로 한 저장소인지 본다. 목록은 manifest.json 의 releaseBranchRepos 다. 남의 저장소에
    # 우연히 같은 이름의 브랜치가 있어도 받지 않는다. '/' 로 끝나는 항목은 그 아래 저장소 전부다.
    $path = if ($Url -match '^(?:https://github\.com/|git@github\.com:|ssh://git@github\.com/)(.+?)(?:\.git)?/?$') { $Matches[1] } else { '' }
    foreach ($r in @($Repos)) {
        if (-not $r) { continue }
        $text = if ("$r".Contains('://')) { $Url } else { $path }
        if ($text -eq $r -or ("$r".EndsWith('/') -and $text.StartsWith($r, [StringComparison]::OrdinalIgnoreCase))) { return $true }
    }
    return $false
}

function Get-Registrations($Settings, $Known, [string]$Name) {
    # 전역 설정과 등록 파일에 있는 등록이다. 사용자가 고치는 파일은 전역 설정이므로 먼저 본다.
    foreach ($reg in @((Get-Prop (Get-Prop $Settings 'extraKnownMarketplaces') $Name), (Get-Prop $Known $Name))) { if ($null -ne $reg) { $reg } }
}

function Test-AllowedMarketplace($Regs, $Repos) {
    # 두 등록 파일이 모두 허용한 저장소를 가리킬 때만 참이다. 한쪽이 외부 저장소면 거기서 받을 수 있다.
    $Regs = @($Regs)
    if ($Regs.Count -eq 0) { return $false }
    foreach ($reg in $Regs) {
        $url = Get-SourceUrl (Get-Prop $reg 'source')
        if (-not $url -or -not (Test-ReleaseRepo $url $Repos)) { return $false }
    }
    return $true
}

function Get-ExternalAutoNames($Settings, $Known, $Repos, [string[]]$Skip) {
    # 자동 업데이트가 켜진 외부 마켓플레이스다. 동기화가 자동 업데이트를 비활성화한다. 외부 저장소가 침해되면 악성 코드가
    # 정상 업데이트처럼 들어오기 때문이다. 이 PC 의 폴더나 파일을 가리키는 등록은 외부에서 받지 않으므로 그대로 둔다.
    $names = @(foreach ($o in @((Get-Prop $Settings 'extraKnownMarketplaces'), $Known)) { if ($null -ne $o) { $o.PSObject.Properties.Name } }) | Select-Object -Unique
    foreach ($name in @($names)) {
        if (-not $name -or $Skip -contains $name -or -not (Test-AutoUpdate $Settings $Known $name)) { continue }
        $regs = @(Get-Registrations $Settings $Known $name | Where-Object { $null -ne (Get-Prop $_ 'source') })
        $remote = @($regs | Where-Object { @('directory', 'file', 'settings') -notcontains "$(Get-Prop (Get-Prop $_ 'source') 'source')" })
        if ($remote.Count -gt 0 -and -not (Test-AllowedMarketplace $remote $Repos)) { $name }
    }
}

function Get-UpdateTargets($Settings, $Known, $InstalledOf, [string[]]$Skip, $Repos, $State = @{}) {
    # 설치된 플러그인이 있고 자동 업데이트가 켜진, 허용한 저장소의 마켓플레이스를 돌려준다. $Skip 은 목록(manifest.json)이 따로
    # 다루는 이름이다. release_AX 가 없어 동기화가 자동 업데이트를 비활성화한 마켓플레이스(상태 파일의 autooff-<이름>)도
    # 돌려준다. 담당자가 나중에 release_AX 를 만들면 다시 활성화하기 위해서다.
    if ($null -eq $InstalledOf -or (Test-UpdatesOff)) { return }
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
        $auto = Test-AutoUpdate $Settings $Known $name
        if (-not $auto -and -not $State["autooff-$name"]) { continue }
        $regs = @(Get-Registrations $Settings $Known $name | Where-Object { Test-TakesRef $_ })
        if (-not (Test-AllowedMarketplace $regs $Repos)) { continue }
        $refs = @($regs | ForEach-Object { "$(Get-Prop (Get-Prop $_ 'source') 'ref')" })
        @{ Name = $name; Url = (Get-SourceUrl (Get-Prop $regs[-1] 'source')); Ref = "$($refs | Where-Object { $_ } | Select-Object -First 1)"
           Refs = $refs; Ids = @($byMk[$name]); Auto = $auto }
    }
}

function Start-RemoteCheck($Target) {
    # git ls-remote 를 시작만 하고 기다리지 않는다. 로그인 창과 비밀번호 질문은 열지 않는다.
    if (-not $script:GitExe) { return $null }   # git 이 없는 PC 다
    $psi = [System.Diagnostics.ProcessStartInfo]::new($script:GitExe)
    foreach ($a in @('-c', 'core.askPass=') + @('ls-remote', $Target.Url, 'HEAD', "refs/heads/$script:ReleaseBranch")) { $psi.ArgumentList.Add($a) }
    $psi.UseShellExecute = $false
    $psi.CreateNoWindow = $true
    $psi.RedirectStandardInput = $true; $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
    $psi.Environment['GIT_TERMINAL_PROMPT'] = '0'
    $psi.Environment['GCM_INTERACTIVE'] = 'never'
    $psi.Environment['GIT_SSH_COMMAND'] = 'ssh -oBatchMode=yes'
    # 위 값이 있어도 git 은 askpass 프로그램을 실행해 비밀번호 창을 연다. VS Code 터미널에는 이 변수가 있다.
    [void]$psi.Environment.Remove('GIT_ASKPASS'); [void]$psi.Environment.Remove('SSH_ASKPASS')
    try {
        $p = [System.Diagnostics.Process]::Start($psi)
        $p.StandardInput.Close()
        return @{ Process = $p; Out = $p.StandardOutput.ReadToEndAsync(); Err = $p.StandardError.ReadToEndAsync() }
    } catch { return $null }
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
    # release_AX 의 commit 번호를 돌려준다. GitHub 에 그 브랜치가 없거나, 사용자가 등록에 다른 브랜치나 태그를 적었으면 $null 이다.
    # 다른 브랜치로 바꾸지도, 기본 브랜치를 대신 받지도 않는다.
    if ($Ref -and $Ref -ne $script:ReleaseBranch) { return $null }
    $m = [regex]::Match("$Text", "(?m)^([0-9a-f]{40})\trefs/heads/$script:ReleaseBranch\r?$")
    if ($m.Success) { return @{ Ref = $script:ReleaseBranch; Sha = $m.Groups[1].Value } }
    return $null
}

function Test-UpdateDue([string]$Record, [string]$Sha) {
    # 업데이트를 마친 commit 번호('<commit>;<날짜>')를 GitHub 와 비교한다.
    return ($Record -split ';')[0] -ne $Sha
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

function Test-Listed([string]$Dir, [string]$Plugin) {
    # 마켓플레이스 목록에 그 플러그인이 있는지 본다. 목록을 읽지 못하면 있는 것으로 본다.
    try { $items = @(Get-Prop (Read-Json "$Dir\.claude-plugin\marketplace.json") 'plugins') } catch { return $true }
    return ($items.Count -eq 0) -or ($null -eq $items[0]) -or (@($items | ForEach-Object { Get-Prop $_ 'name' }) -contains $Plugin)
}

function Test-SameCommit([string]$A, [string]$B) {
    # git 이 아닌 공식 마켓플레이스의 번호는 GitHub 의 commit 번호와 앞 12자만 같다.
    return ($A.Length -ge 12) -and ($B.Length -ge 12) -and ($A.Substring(0, 12) -eq $B.Substring(0, 12))
}

function Test-AllCurrent([string]$Dir, $InstalledOf, $Ids, [string]$Sha) {
    # 폴더가 그 commit 이고 설치된 플러그인이 모두 거기 적힌 버전인지 본다. 사용자가 직접 업데이트한 PC 를 알아보는 데 쓴다.
    if (-not (Test-SameCommit "$(Get-MarketplaceHead $Dir)" $Sha)) { return $false }
    foreach ($id in @($Ids)) {
        $plugin = $id.Substring(0, $id.LastIndexOf('@'))
        if (-not (Test-Listed $Dir $plugin)) { continue }
        $have = "$(Get-Prop (Get-UserEntry $InstalledOf $id) 'version')"
        $want = Get-ListedVersion $Dir $plugin
        $same = if ($want) { $have -eq $want } else { Test-SameCommit $have $Sha }
        if (-not $same) { return $false }
    }
    return $true
}

function Test-SameContent([string]$A, [string]$B) {
    # 설치된 폴더 두 개의 내용이 같은지 본다. 버전이 commit 번호인 플러그인은 자기 내용이 그대로여도 번호가 바뀐다.
    # 클로드 코드가 폴더에 남기는 표시 파일은 비교하지 않는다.
    if (-not $A -or -not $B -or $A -eq $B -or -not [System.IO.Directory]::Exists($A) -or -not [System.IO.Directory]::Exists($B)) { return $false }
    $list = { param($d)
        $m = @{}
        foreach ($f in [System.IO.Directory]::EnumerateFiles($d, '*', [System.IO.SearchOption]::AllDirectories)) {
            $rel = $f.Substring($d.TrimEnd('\').Length + 1)
            if ($rel -notmatch '^(\.in_use|\.orphaned_at|\.git)(\\|$)') { $m[$rel] = [System.IO.FileInfo]::new($f).Length }
        }
        $m
    }
    try {
        $x = & $list $A; $y = & $list $B
        if ($x.Count -ne $y.Count) { return $false }
        foreach ($k in $x.Keys) { if ($x[$k] -ne $y[$k]) { return $false } }
        foreach ($k in $x.Keys) {
            if ((Get-FileHash -LiteralPath "$A\$k").Hash -ne (Get-FileHash -LiteralPath "$B\$k").Hash) { return $false }
        }
        return $true
    } catch { return $false }
}

function Get-UpdateFailureLines($Target, $Ids) {
    # 업데이트하지 못한 마켓플레이스의 알림이다. 실패한 플러그인 이름과 직접 실행할 명령을 적는다.
    $Ids = @($Ids | Where-Object { $_ })
    if ($Ids.Count -eq 0) { $Ids = $Target.Ids }
    $names = @($Ids | ForEach-Object { $_.Substring(0, $_.LastIndexOf('@')) }) -join ', '
    "  - $names : 새 버전이 있지만 업데이트하지 못했습니다."
    '  지금 업데이트하려면 아래를 실행해 주십시오.'
    "      claude plugin marketplace update $($Target.Name)"
    foreach ($id in $Ids) { "      claude plugin update $id --scope user" }
}
