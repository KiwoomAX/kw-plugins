# 가짜 PC 도우미. 동기화(sync.ps1)를 실제 사용자 폴더 대신 임시 폴더에서 실행하는 검사가 같이 쓴다.
#
#   . "$PSScriptRoot\fake_pc.ps1"
#   $pc = New-FakePc -Version '0.1.1' -Root <임시 폴더>
#   $ct = New-FakeControlTower -Root <임시 폴더> -Manifest <목록>     # 목록을 생략하면 저장소의 manifest.json 그대로
#   $r  = Invoke-FakePcSync -Pc $pc -PluginRoot $ct -Steps '2,3'
#
# 가짜 PC 는 임시 폴더를 USERPROFILE 로, 그 아래 .claude 를 CLAUDE_CONFIG_DIR 로 지정한다. 동기화는 USERPROFILE 아래 .claude 를
# 쓰고(sync.ps1 389·491행), 클로드 코드는 CLAUDE_CONFIG_DIR 을 쓰므로 두 값이 같은 폴더를 가리킨다.
#
# claude 명령은 가짜 프로그램(임시 폴더의 bin\claude.ps1)이다. 실제 claude 는 로그인한 계정과 네트워크를 쓰므로 가짜 PC 에서 실행하면
# 실제 계정·설정에 닿을 수 있다. 가짜 프로그램은 호출 인자를 기록하고 설치 기록(installed_plugins.json)과 설정(settings.json)만 고친다.
# PATH 는 가짜 프로그램 폴더, pwsh 폴더, System32 만 둔다. 실제 claude 와 git 을 찾지 못하게 하기 위해서다.
# 가짜 프로그램은 CLAUDE_CONFIG_DIR 이 가짜 PC 폴더 밖이면 아무것도 고치지 않고 종료 코드 97 로 끝난다.
#
# 가짜 프로그램의 실패 흉내: Invoke-FakePcSync -Fail 'install kw-build@kiwoom-ax' 처럼 주면 호출 인자가 그 문자열로 시작할 때 종료 코드 1 로 끝난다.
# 여러 개는 ';' 로 구분한다.

$script:FakePcRepo = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$script:FakePcU8 = [System.Text.UTF8Encoding]::new($false)

# 0.1.1 의 목록(release_AX 0.1.1 의 manifest.json)이다.
$script:FakePc011Required = @('kw-doc-formats@kiwoom-ax', 'document-skills@anthropic-agent-skills', 'disciplined-coder@chshin-tools',
                              'kw-design@kiwoom-ax', 'kw-github@kiwoom-ax')
$script:FakePc011Suggested = @('kw-devops@kiwoom-ax', 'kw-dashboard@kiwoom-ax', 'superpowers@claude-plugins-official',
                               'playwright@claude-plugins-official', 'frontend-design@claude-plugins-official')

function Write-FakePcJson([string]$Path, $Value) {
    New-Item -ItemType Directory -Force -Path (Split-Path -Parent $Path) | Out-Null
    [System.IO.File]::WriteAllText($Path, ($Value | ConvertTo-Json -Depth 20), $script:FakePcU8)
}

$script:FakeClaudeText = @'
# 가짜 claude. 호출 인자를 기록하고 설치 기록과 설정만 고친다. 네트워크에 나가지 않는다.
$ErrorActionPreference = 'Stop'
$root = $env:FAKE_PC_ROOT
$cfg = $env:CLAUDE_CONFIG_DIR
if (-not $root -or -not $cfg -or -not ([System.IO.Path]::GetFullPath($cfg)).StartsWith([System.IO.Path]::GetFullPath($root), [System.StringComparison]::OrdinalIgnoreCase)) {
    [Console]::Error.WriteLine("fake claude: CLAUDE_CONFIG_DIR 이 가짜 PC 밖입니다: $cfg"); exit 97
}
$line = $args -join ' '
Add-Content -LiteralPath (Join-Path $root 'claude-calls.log') -Value $line -Encoding UTF8
foreach ($f in ("$env:FAKE_CLAUDE_FAIL" -split ';' | Where-Object { $_ })) {
    if ($line.StartsWith("plugin $f")) { "fake failure: $line"; exit 1 }
}
$u8 = [System.Text.UTF8Encoding]::new($false)
function Save($o, $p) { [System.IO.File]::WriteAllText($p, ($o | ConvertTo-Json -Depth 20), $u8) }
function Load($p) { if (Test-Path -LiteralPath $p) { Get-Content -LiteralPath $p -Raw -Encoding UTF8 | ConvertFrom-Json } else { $null } }
$pd = Join-Path $cfg 'plugins'
$ipPath = Join-Path $pd 'installed_plugins.json'
$setPath = Join-Path $cfg 'settings.json'
if ($args[0] -ne 'plugin') { exit 0 }
$sub = $args[1]
if ($sub -eq 'marketplace') { exit 0 }   # 등록·업데이트·제거는 기록만 한다
$id = @($args | Select-Object -Skip 2 | Where-Object { -not $_.StartsWith('-') })[0]
if ($id -notmatch '^[\w.-]+@[\w.-]+$') { "Plugin not found: $id"; exit 1 }
$name, $mk = $id -split '@'
$ip = Load $ipPath
if ($null -eq $ip) { $ip = [pscustomobject]@{ version = 2; plugins = [pscustomobject]@{} } }
$set = Load $setPath
if ($null -eq $set) { $set = [pscustomobject]@{} }
if ($null -eq $set.PSObject.Properties['enabledPlugins']) { $set | Add-Member enabledPlugins ([pscustomobject]@{}) }
function Get-MkVersion {
    $mj = Load (Join-Path $pd "marketplaces\$mk\.claude-plugin\marketplace.json")
    $e = @($mj.plugins | Where-Object { $_.name -eq $name })[0]
    if ($e -and $e.version) { return "$($e.version)" }
    if ($mj -and @($mj.plugins).Count -gt 0 -and $mj.plugins[0].version) { return "$($mj.plugins[0].version)" }
    return '1.0.0'
}
switch ($sub) {
    'install' {
        if ($null -ne $ip.plugins.PSObject.Properties[$id]) { "already installed: $id"; exit 0 }
        $v = Get-MkVersion
        $to = Join-Path $pd "cache\$mk\$name\$v"
        $from = Join-Path $pd "marketplaces\$mk\plugins\$name"
        New-Item -ItemType Directory -Force -Path $to | Out-Null
        if (Test-Path -LiteralPath $from) { Copy-Item -Path (Join-Path $from '*') -Destination $to -Recurse -Force }
        else { New-Item -ItemType Directory -Force -Path (Join-Path $to '.claude-plugin') | Out-Null; Set-Content -LiteralPath (Join-Path $to '.claude-plugin\plugin.json') -Value "{ `"name`": `"$name`" }" }
        $ip.plugins | Add-Member -NotePropertyName $id -NotePropertyValue @([pscustomobject]@{ scope = 'user'; installPath = $to; version = $v }) -Force
        $set.enabledPlugins | Add-Member -NotePropertyName $id -NotePropertyValue $true -Force
        Save $ip $ipPath; Save $set $setPath
        "Successfully installed plugin: $id"
    }
    'uninstall' {
        $e = $ip.plugins.PSObject.Properties[$id]
        if ($null -eq $e -and $null -eq $set.enabledPlugins.PSObject.Properties[$id]) { "Plugin not installed: $id"; exit 1 }
        if ($e) { foreach ($s in @($e.Value)) { if ($s.installPath -and (Test-Path -LiteralPath $s.installPath)) { Remove-Item -LiteralPath $s.installPath -Recurse -Force } } }
        $ip.plugins.PSObject.Properties.Remove($id)
        $set.enabledPlugins.PSObject.Properties.Remove($id)
        Save $ip $ipPath; Save $set $setPath
        "Successfully uninstalled plugin: $id"
    }
    { $_ -in 'enable', 'disable' } {
        if ($null -eq $ip.plugins.PSObject.Properties[$id]) { "Plugin not installed: $id"; exit 1 }
        $set.enabledPlugins | Add-Member -NotePropertyName $id -NotePropertyValue ($sub -eq 'enable') -Force
        Save $set $setPath
        "Successfully ${sub}d plugin: $id"
    }
    'update' {
        $e = $ip.plugins.PSObject.Properties[$id]
        if ($null -eq $e) { "Plugin not installed: $id"; exit 1 }
        # 실제 명령처럼 마켓플레이스의 새 버전을 새 캐시 폴더에 복사하고 설치 기록의 경로와 버전을 바꾼다.
        $v = Get-MkVersion
        $to = Join-Path $pd "cache\$mk\$name\$v"
        $from = Join-Path $pd "marketplaces\$mk\plugins\$name"
        if (-not (Test-Path -LiteralPath $to)) {
            New-Item -ItemType Directory -Force -Path $to | Out-Null
            if (Test-Path -LiteralPath $from) { Copy-Item -Path (Join-Path $from '*') -Destination $to -Recurse -Force }
        }
        foreach ($s in @($e.Value)) { $s.version = $v; $s.installPath = $to }
        Save $ip $ipPath
        "updated: $id"
    }
}
exit 0
'@

function New-FakePc {
    # 0.1.1 구성의 가짜 PC 를 만든다. 설치된 플러그인 기록, 설정, 상태 파일, 사내 지침 복사본, 로컬 마켓플레이스(kiwoom-ax)가 있다.
    #
    # -Installed      설치된 플러그인 ID. 생략하면 0.1.1 의 필수·권장 전부와 kw-control-tower 다.
    # -Disabled       settings.json 의 enabledPlugins 에 false 로 적을 플러그인 ID. 설치하지 않은 ID 도 적을 수 있다.
    # -SuggestedDone  상태 파일의 suggestedDone. 생략하면 0.1.1 의 권장 전부다.
    # -Source         로컬 마켓플레이스로 복사할 저장소 폴더(.claude-plugin\marketplace.json 과 plugins\ 가 있는 곳). 생략하면 이 저장소다.
    #
    # 돌려주는 값: Root, Home(=USERPROFILE), Config(=CLAUDE_CONFIG_DIR), Plugins, Bin, CallLog, Env(자식 프로그램에 줄 환경 변수).
    param(
        [string]$Version = '0.1.1',
        [Parameter(Mandatory)][string]$Root,
        [string[]]$Installed,
        [string[]]$Disabled = @(),
        [string[]]$SuggestedDone,
        [string]$Source = $script:FakePcRepo
    )
    if (-not $PSBoundParameters.ContainsKey('Installed')) { $Installed = @('kw-control-tower@kiwoom-ax') + $script:FakePc011Required + $script:FakePc011Suggested }
    if (-not $PSBoundParameters.ContainsKey('SuggestedDone')) { $SuggestedDone = $script:FakePc011Suggested }

    $Root = [System.IO.Path]::GetFullPath($Root)
    $realHome = [Environment]::GetFolderPath('UserProfile')
    if ($Root.StartsWith((Join-Path $realHome '.claude'), [System.StringComparison]::OrdinalIgnoreCase)) { throw "가짜 PC 폴더가 실제 사용자 설정 폴더 안입니다: $Root" }
    $cfg = Join-Path $Root '.claude'
    $pd = Join-Path $cfg 'plugins'
    $bin = Join-Path $Root 'bin'
    New-Item -ItemType Directory -Force -Path $pd, $bin | Out-Null
    [System.IO.File]::WriteAllText((Join-Path $bin 'claude.ps1'), $script:FakeClaudeText, [System.Text.UTF8Encoding]::new($true))

    # 로컬 마켓플레이스. 등록은 폴더(directory) 등록이라 브랜치를 확인하지 않고 git 도 쓰지 않는다.
    $mkDir = Join-Path $pd 'marketplaces\kiwoom-ax'
    New-Item -ItemType Directory -Force -Path $mkDir | Out-Null
    Copy-Item -LiteralPath (Join-Path $Source '.claude-plugin') -Destination $mkDir -Recurse -Force
    Copy-Item -LiteralPath (Join-Path $Source 'plugins') -Destination $mkDir -Recurse -Force
    $mkReg = [ordered]@{ source = [ordered]@{ source = 'directory'; path = $mkDir }; installLocation = $mkDir; autoUpdate = $true }
    $known = [ordered]@{ 'kiwoom-ax' = $mkReg }
    foreach ($o in @(@('claude-plugins-official', 'anthropics/claude-plugins-official'), @('anthropic-agent-skills', 'anthropics/skills'), @('chshin-tools', 'chshin84/disciplined-coder'))) {
        $known[$o[0]] = [ordered]@{ source = [ordered]@{ source = 'github'; repo = $o[1] }; installLocation = (Join-Path $pd "marketplaces\$($o[0])") }
    }
    Write-FakePcJson (Join-Path $pd 'known_marketplaces.json') $known

    $plugins = [ordered]@{}
    $enabled = [ordered]@{}
    foreach ($id in $Installed) {
        $name, $mk = $id -split '@'
        $to = Join-Path $pd "cache\$mk\$name\$Version"
        New-Item -ItemType Directory -Force -Path $to | Out-Null
        $from = Join-Path $mkDir "plugins\$name"
        if ($mk -eq 'kiwoom-ax' -and (Test-Path -LiteralPath $from)) { Copy-Item -Path (Join-Path $from '*') -Destination $to -Recurse -Force }
        else { Write-FakePcJson (Join-Path $to '.claude-plugin\plugin.json') @{ name = $name } }
        $plugins[$id] = @([ordered]@{ scope = 'user'; installPath = $to; version = $Version })
        $enabled[$id] = $true
    }
    foreach ($id in $Disabled) { $enabled[$id] = $false }
    Write-FakePcJson (Join-Path $pd 'installed_plugins.json') ([ordered]@{ version = 2; plugins = $plugins })
    Write-FakePcJson (Join-Path $cfg 'settings.json') ([ordered]@{
        model = 'opus'; enabledPlugins = $enabled
        extraKnownMarketplaces = [ordered]@{ 'kiwoom-ax' = [ordered]@{ source = [ordered]@{ source = 'directory'; path = $mkDir } } }
    })

    # 사내 지침 복사본과 CLAUDE.md 의 AX 블록(sync.ps1 Get-AxBlock 과 같은 글자).
    $axDir = Join-Path $cfg 'kw-ax'
    New-Item -ItemType Directory -Force -Path $axDir | Out-Null
    Copy-Item -LiteralPath (Join-Path $Source 'plugins\kw-control-tower\templates\claude-md-ko.md') -Destination $axDir -Force
    [System.IO.File]::WriteAllText((Join-Path $cfg 'CLAUDE.md'), "# BEGIN AX 설치 (자동 생성 블록이므로 직접 고치지 마십시오)`n@kw-ax/claude-md-ko.md`n# END AX 설치`n", $script:FakePcU8)

    [System.IO.File]::WriteAllLines((Join-Path $cfg 'kw-control-tower.state'), [string[]]@("suggestedDone=$($SuggestedDone -join ';')"), $script:FakePcU8)

    $ps7Dir = [System.IO.Path]::GetDirectoryName((Get-Process -Id $PID).Path)
    $pc = @{
        Root = $Root; Home = $Root; Config = $cfg; Plugins = $pd; Bin = $bin; CallLog = (Join-Path $Root 'claude-calls.log')
        Env = @{
            USERPROFILE = $Root; HOME = $Root; CLAUDE_CONFIG_DIR = $cfg
            APPDATA = (Join-Path $Root 'AppData\Roaming'); LOCALAPPDATA = (Join-Path $Root 'AppData\Local')
            PATH = "$bin;$ps7Dir;$env:SystemRoot\System32"
            FAKE_PC_ROOT = $Root
        }
    }
    New-Item -ItemType Directory -Force -Path $pc.Env.APPDATA, $pc.Env.LOCALAPPDATA | Out-Null
    return $pc
}

function New-FakeControlTower {
    # 컨트롤 타워 폴더의 복사본을 만든다. 동기화는 목록을 자기 폴더(CLAUDE_PLUGIN_ROOT)의 manifest.json 에서 읽는다(sync.ps1 488-498행).
    # -Manifest 를 주면 그 목록으로 바꾼다. -Source 는 복사할 저장소 폴더다.
    param([Parameter(Mandatory)][string]$Root, $Manifest, [string]$Source = $script:FakePcRepo)
    $ct = Join-Path $Root 'kw-control-tower'
    if (Test-Path -LiteralPath $ct) { Remove-Item -LiteralPath $ct -Recurse -Force }
    New-Item -ItemType Directory -Force -Path $Root | Out-Null
    Copy-Item -LiteralPath (Join-Path $Source 'plugins\kw-control-tower') -Destination $ct -Recurse
    if ($null -ne $Manifest) { Write-FakePcJson (Join-Path $ct 'manifest.json') $Manifest }
    return $ct
}

function Set-FakeMarketplace {
    # 로컬 마켓플레이스(kiwoom-ax)의 내용을 -Source 로 바꾼다. 새 릴리즈를 받은 상태를 흉내 낸다(마켓플레이스 업데이트는 가짜 claude 가 기록만 한다).
    param([Parameter(Mandatory)]$Pc, [Parameter(Mandatory)][string]$Source)
    $mkDir = Join-Path $Pc.Plugins 'marketplaces\kiwoom-ax'
    Get-ChildItem -LiteralPath $mkDir -Force | Remove-Item -Recurse -Force
    Copy-Item -LiteralPath (Join-Path $Source '.claude-plugin') -Destination $mkDir -Recurse -Force
    Copy-Item -LiteralPath (Join-Path $Source 'plugins') -Destination $mkDir -Recurse -Force
}

function Get-FakeInstallPath {
    # 가짜 PC 의 설치 기록에서 플러그인의 설치 폴더를 읽는다. 설치된 컨트롤 타워로 다음 세션의 동기화를 실행할 때 쓴다.
    param([Parameter(Mandatory)]$Pc, [Parameter(Mandatory)][string]$Id)
    $ip = Get-Content -LiteralPath (Join-Path $Pc.Plugins 'installed_plugins.json') -Raw -Encoding UTF8 | ConvertFrom-Json
    return "$(@($ip.plugins.$Id)[0].installPath)"
}

function Invoke-FakePcSessionCheck {
    # 가짜 PC 환경으로 세션 점검 훅(hooks\session-check.ps1)을 별도 프로그램에서 실행하고 결과를 돌려준다.
    # 훅이 동기화를 호출하면 그 동기화도 같은 가짜 PC 환경에서 실행된다(훅은 PATH 의 pwsh 를 호출한다).
    #
    # 훅은 마켓플레이스의 최신 commit 을 curl.exe 와 git ls-remote 로 확인한다. 가짜 PC 에서는 네트워크에 나가지 않게
    # 세 가지를 둔다. PATH 에 git.exe 가 없고(훅이 git 을 찾지 못해 ls-remote 를 시작하지 않는다), 가짜 프로그램 폴더의
    # curl.exe.cmd 가 System32 의 curl.exe 보다 먼저 찾아져 호출 인자만 curl-calls.log 에 적고 실패로 끝나며,
    # HTTP(S)_PROXY 를 닫힌 주소(127.0.0.1:9)로 둔다. CurlCalls 가 비어 있으면 훅이 네트워크 확인을 시도하지 않은 것이다.
    #
    # 돌려주는 값: ExitCode, Output(훅의 출력), Calls(가짜 claude 호출), CurlCalls, ElapsedMs(훅 프로그램 전체의 실행 시간),
    # Slow(훅이 남긴 kw-control-tower.slow 내용), Error(훅이 남긴 kw-control-tower.error 내용), SyncLog(동기화 기록 파일이 생겼는지),
    # Enabled, State, SuggestedDone.
    param([Parameter(Mandatory)]$Pc, [Parameter(Mandatory)][string]$PluginRoot, [string]$Fail = '', [int]$TimeoutSeconds = 120)
    foreach ($f in @($Pc.CallLog, (Join-Path $Pc.Root 'curl-calls.log'), (Join-Path $Pc.Config 'kw-control-tower.slow'),
                     (Join-Path $Pc.Config 'kw-control-tower.error'), (Join-Path $Pc.Config 'kw-control-tower.sync.log'))) {
        if (Test-Path -LiteralPath $f) { Remove-Item -LiteralPath $f }
    }
    $shim = Join-Path $Pc.Bin 'curl.exe.cmd'
    [System.IO.File]::WriteAllText($shim, "@echo off`r`necho %*>>`"%FAKE_PC_ROOT%\curl-calls.log`"`r`nexit /b 7`r`n", [System.Text.Encoding]::ASCII)
    foreach ($d in ($Pc.Env.PATH -split ';')) { if ($d -and (Test-Path -LiteralPath (Join-Path $d 'git.exe'))) { throw "가짜 PC 의 PATH 에 git.exe 가 있습니다: $d" } }

    $psi = [System.Diagnostics.ProcessStartInfo]::new((Get-Process -Id $PID).Path)
    foreach ($a in @('-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'Bypass', '-File', (Join-Path $PluginRoot 'hooks\session-check.ps1'))) { $psi.ArgumentList.Add($a) }
    $psi.UseShellExecute = $false
    $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
    $psi.StandardOutputEncoding = $script:FakePcU8; $psi.StandardErrorEncoding = $script:FakePcU8
    foreach ($k in $Pc.Env.Keys) { $psi.Environment[$k] = $Pc.Env[$k] }
    $psi.Environment['CLAUDE_PLUGIN_ROOT'] = $PluginRoot
    $psi.Environment['FAKE_CLAUDE_FAIL'] = $Fail
    foreach ($k in @('HTTP_PROXY', 'HTTPS_PROXY', 'http_proxy', 'https_proxy', 'ALL_PROXY')) { $psi.Environment[$k] = 'http://127.0.0.1:9' }
    foreach ($k in @('KWCT_REMOTE_HEAD', 'KWCT_UPDATES', 'KWCT_RECORDS', 'CLAUDE_CODE_ENTRYPOINT', 'CLAUDECODE', 'NO_PROXY', 'no_proxy')) { [void]$psi.Environment.Remove($k) }
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    $p = [System.Diagnostics.Process]::Start($psi)
    $o = $p.StandardOutput.ReadToEndAsync(); $e = $p.StandardError.ReadToEndAsync()
    if (-not $p.WaitForExit($TimeoutSeconds * 1000)) { try { $p.Kill($true) } catch { }; throw "세션 점검 훅이 $TimeoutSeconds 초 안에 끝나지 않았습니다." }
    $p.WaitForExit()
    $sw.Stop()
    $read = { param($f) if (Test-Path -LiteralPath $f) { (Get-Content -LiteralPath $f -Raw -Encoding UTF8) } else { '' } }
    $set = Get-Content -LiteralPath (Join-Path $Pc.Config 'settings.json') -Raw -Encoding UTF8 | ConvertFrom-Json
    $state = @{}
    foreach ($l in @(Get-Content -LiteralPath (Join-Path $Pc.Config 'kw-control-tower.state') -Encoding UTF8 -ErrorAction SilentlyContinue)) {
        $i = $l.IndexOf('='); if ($i -gt 0) { $state[$l.Substring(0, $i)] = $l.Substring($i + 1) }
    }
    return @{
        ExitCode = $p.ExitCode
        Output = ($o.Result + "`n" + $e.Result)
        Calls = @(if (Test-Path -LiteralPath $Pc.CallLog) { Get-Content -LiteralPath $Pc.CallLog -Encoding UTF8 })
        CurlCalls = @(if (Test-Path -LiteralPath (Join-Path $Pc.Root 'curl-calls.log')) { Get-Content -LiteralPath (Join-Path $Pc.Root 'curl-calls.log') })
        ElapsedMs = $sw.ElapsedMilliseconds
        Slow = (& $read (Join-Path $Pc.Config 'kw-control-tower.slow'))
        Error = (& $read (Join-Path $Pc.Config 'kw-control-tower.error'))
        SyncLog = (Test-Path -LiteralPath (Join-Path $Pc.Config 'kw-control-tower.sync.log'))
        Enabled = $set.enabledPlugins
        State = $state
        SuggestedDone = @("$($state['suggestedDone'])" -split ';' | Where-Object { $_ })
    }
}

function Invoke-FakePcSync {
    # 가짜 PC 환경으로 동기화를 별도 프로그램에서 실행하고 결과를 돌려준다. 이 검사 프로그램의 환경 변수는 바꾸지 않는다.
    # 세션 점검 훅이 넘기는 KWCT_REMOTE_HEAD 는 비워 GitHub 확인을 하지 않게 한다.
    # -UpdateOnly 는 세션 점검 훅이 백그라운드에서 업데이트만 확인할 때 동기화에 넘기는 값과 같다.
    param([Parameter(Mandatory)]$Pc, [Parameter(Mandatory)][string]$PluginRoot, [string]$Steps = '2,3', [switch]$Brief, [switch]$UpdateOnly, [string]$Fail = '', [int]$TimeoutSeconds = 120)
    if (Test-Path -LiteralPath $Pc.CallLog) { Remove-Item -LiteralPath $Pc.CallLog }
    $psi = [System.Diagnostics.ProcessStartInfo]::new((Get-Process -Id $PID).Path)
    foreach ($a in @('-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'Bypass', '-File', (Join-Path $PluginRoot 'scripts\sync.ps1'), '-Steps', $Steps)) { $psi.ArgumentList.Add($a) }
    if ($Brief) { $psi.ArgumentList.Add('-Brief') }
    if ($UpdateOnly) { $psi.ArgumentList.Add('-UpdateOnly') }
    $psi.UseShellExecute = $false
    $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
    $psi.StandardOutputEncoding = $script:FakePcU8; $psi.StandardErrorEncoding = $script:FakePcU8
    foreach ($k in $Pc.Env.Keys) { $psi.Environment[$k] = $Pc.Env[$k] }
    $psi.Environment['CLAUDE_PLUGIN_ROOT'] = $PluginRoot
    $psi.Environment['FAKE_CLAUDE_FAIL'] = $Fail
    foreach ($k in @('KWCT_REMOTE_HEAD', 'CLAUDE_CODE_ENTRYPOINT', 'CLAUDECODE')) { [void]$psi.Environment.Remove($k) }
    $p = [System.Diagnostics.Process]::Start($psi)
    $o = $p.StandardOutput.ReadToEndAsync(); $e = $p.StandardError.ReadToEndAsync()
    if (-not $p.WaitForExit($TimeoutSeconds * 1000)) { try { $p.Kill($true) } catch { }; throw "동기화가 $TimeoutSeconds 초 안에 끝나지 않았습니다." }
    $p.WaitForExit()
    # 설치 기록이 없거나 plugins 항목이 없는 PC 도 시험한다. 그때 Installed 는 빈 값이다.
    $ipFile = Join-Path $Pc.Plugins 'installed_plugins.json'
    $ip = if (Test-Path -LiteralPath $ipFile) { Get-Content -LiteralPath $ipFile -Raw -Encoding UTF8 | ConvertFrom-Json } else { $null }
    $ipOf = if ($null -ne $ip -and $null -ne $ip.PSObject.Properties['plugins']) { $ip.plugins } else { [pscustomobject]@{} }
    $set = Get-Content -LiteralPath (Join-Path $Pc.Config 'settings.json') -Raw -Encoding UTF8 | ConvertFrom-Json
    $state = @{}
    foreach ($l in @(Get-Content -LiteralPath (Join-Path $Pc.Config 'kw-control-tower.state') -Encoding UTF8 -ErrorAction SilentlyContinue)) {
        $i = $l.IndexOf('='); if ($i -gt 0) { $state[$l.Substring(0, $i)] = $l.Substring($i + 1) }
    }
    return @{
        ExitCode = $p.ExitCode
        Output = ($o.Result + "`n" + $e.Result)
        Calls = @(if (Test-Path -LiteralPath $Pc.CallLog) { Get-Content -LiteralPath $Pc.CallLog -Encoding UTF8 })
        Installed = $ipOf
        Enabled = $set.enabledPlugins
        State = $state
        SuggestedDone = @("$($state['suggestedDone'])" -split ';' | Where-Object { $_ })
    }
}
