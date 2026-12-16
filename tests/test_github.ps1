#Requires -Version 7.0
# Contract tests for the kw-github plugin.
#   pwsh -NoProfile -ExecutionPolicy Bypass -File .\tests\test_github.ps1
#
# Only the core contracts live here: registration, the scripts the skills call,
# ASCII JSON output, one commit -> upload run against a local bare remote, the
# guard, and that the session start hook never pushes. The full pytest suite
# (timeouts, push races, fake gh responses) stays on the maintainer's PC because
# it swaps Python internals that PowerShell cannot reach (decided 2026-10-21).

$ErrorActionPreference = 'Stop'
$Repo      = Split-Path -Parent $PSScriptRoot
$PluginDir = Join-Path $Repo 'plugins/kw-github'
$Scripts   = Join-Path $PluginDir 'scripts'
$Hooks     = Join-Path $PluginDir 'hooks'
# 가드가 고친 명령을 안내할 때 그 명령 앞에 붙이는 문구다(Task 1 결론 방식 B).
$GuardFixedText = '이 명령은 다음처럼 고쳐 실행해야 합니다. 다시 실행해 주세요: '

$script:Pass = 0
$script:Fail = 0
function Assert($label, $cond) {
    if ($cond) { $script:Pass++; Write-Host "PASS  $label" -ForegroundColor Green }
    else       { $script:Fail++; Write-Host "FAIL  $label" -ForegroundColor Red }
}
function Read-JsonOrNull($path) {
    if (Test-Path $path) { return (Get-Content $path -Raw -Encoding UTF8 | ConvertFrom-Json) }
    return $null
}
function Read-TextOrEmpty($path) {
    if (Test-Path $path) { return [IO.File]::ReadAllText($path) }
    return ''
}
# Runs a plugin script and returns its stdout. The scripts print ASCII-only JSON.
function Invoke-Py([string[]]$ArgList, [string]$StdIn = $null, [string]$Cwd = $null) {
    $psi = [Diagnostics.ProcessStartInfo]::new('python')
    foreach ($a in $ArgList) { $psi.ArgumentList.Add($a) }
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.RedirectStandardInput = $true
    $psi.StandardOutputEncoding = [Text.Encoding]::UTF8
    $psi.StandardInputEncoding = [Text.UTF8Encoding]::new($false)
    if ($Cwd) { $psi.WorkingDirectory = $Cwd }
    $p = [Diagnostics.Process]::Start($psi)
    if ($StdIn) { $p.StandardInput.Write($StdIn) }
    $p.StandardInput.Close()
    $out = $p.StandardOutput.ReadToEnd()
    $null = $p.StandardError.ReadToEnd()
    $p.WaitForExit()
    return $out
}
function Invoke-Git([string]$Dir, [string[]]$ArgList) {
    $out = & git -C $Dir @ArgList 2>&1
    if ($LASTEXITCODE -ne 0) { throw "git $($ArgList -join ' ') failed: $out" }
    return ($out -join "`n")
}

# upload merges on GitHub through the branch merge API. This harness replaces gh inside Python so the merge
# runs against the local bare remote and no real GitHub call is made. Arguments: <scripts> <bare remote> <save_work args>.
$GhHarness = @'
import os, subprocess, sys, tempfile
from pathlib import Path
sys.path.insert(0, sys.argv[1])
remote = sys.argv[2]
import gitcmd, save_work
def value(args, key):
    for i, a in enumerate(args):
        if a == "-f" and i + 1 < len(args) and args[i + 1].startswith(key + "="):
            return args[i + 1][len(key) + 1:]
def git(*args, **kwargs):
    return subprocess.run(["git", *args], capture_output=True, **kwargs).returncode
def merge(head, message):
    work = str(Path(tempfile.mkdtemp(prefix="kwgh-merge-")) / "w")
    git("clone", "-q", "-c", "core.autocrlf=false", remote, work)
    git("-C", work, "config", "user.email", "t@example.com"); git("-C", work, "config", "user.name", "t")
    if git("-C", work, "merge-base", "--is-ancestor", head, "main") == 0:
        return 0, "HTTP/2.0 204 No Content\r\n\r\n", ""
    if git("-C", work, "merge", "--no-ff", "-q", "-m", message, head) != 0:
        return 1, 'HTTP/2.0 409 Conflict\r\n\r\n{"message": "Merge conflict"}', "gh: Merge conflict (HTTP 409)"
    git("-C", work, "push", "-q", "origin", "main")
    return 0, "HTTP/2.0 201 Created\r\n\r\n{}", ""
def gh_try(*args, **kwargs):
    if args[:2] == ("api", "user"):
        return 0, "tester\n", ""
    if args[:2] == ("pr", "list"):
        # KWGH_OPEN_HEADS 에 적은 branch 는 검토 요청이 열려 있는 것으로 답한다.
        head = args[args.index("--head") + 1] if "--head" in args else ""
        if head and head in os.environ.get("KWGH_OPEN_HEADS", "").split(","):
            return 0, '[{"state": "OPEN", "createdAt": "2026-12-01T00:00:00Z", "headRefOid": "0"}]', ""
        return 0, "[]", ""
    if args[:2] == ("pr", "view"):
        return 0, '{"state": "OPEN", "headRefName": "feat/pr", "isCrossRepository": false, "url": "u"}', ""
    # prepare-upload 가 기능 이슈를 만들 때 부르는 명령이다. GitHub 레포의 기본 branch 조회는 아직 없는 레포로 답한다.
    if args[:1] == ("api",) and "--jq" in args:
        return 1, "", "gh: Not Found (HTTP 404)"
    if args[:2] == ("repo", "edit"):
        return 0, "", ""
    if args[:2] == ("issue", "list"):
        return 0, "[]", ""
    if args[:2] == ("issue", "create"):
        return 0, "https://github.com/KiwoomAX/kwgh-first/issues/5\n", ""
    if args[:1] == ("api",) and any(str(a).endswith("/merges") for a in args):
        return merge(value(args, "head"), value(args, "commit_message"))
    return 1, "", "gh: not faked: " + " ".join(map(str, args))
def gh(*args, **kwargs):
    code, out, err = gh_try(*args, **kwargs)
    if code:
        raise gitcmd.GitError(err)
    return out
gitcmd.gh_try, gitcmd.gh = gh_try, gh
sys.exit(save_work.main(sys.argv[3:]))
'@
$GhHarnessFile = Join-Path ([IO.Path]::GetTempPath()) ("kwgh-harness-" + [guid]::NewGuid().ToString('N').Substring(0, 8) + '.py')
[IO.File]::WriteAllText($GhHarnessFile, $GhHarness)
function Invoke-SaveWork([string]$Remote, [string[]]$ArgList) {
    return Invoke-Py (@($GhHarnessFile, $Scripts, $Remote) + $ArgList)
}
# upload·open-pr·pr-push 는 review-page 가 돌려준 확인값을 --reviewed 로 받아야 올린다(spec 2026-12-01 「승인의 유효 범위」).
# Range 의 합치기가 아닌 commit 마다 같은 문장을 넣어 검토 화면을 만들고 확인값을 돌려준다.
# GitHub 코드를 들여오지 않은 합치기 commit 도 문장이 필요하므로 합치기 commit 도 넣는다. 필요 없는 번호는 무시된다.
function Get-Reviewed([string]$Remote, [string]$Dir, [string]$Range, [string[]]$Extra = @()) {
    $shas = @((Invoke-Git $Dir @('rev-list', $Range)) -split "`n" | Where-Object { $_.Trim() })
    $changes = @{}; foreach ($s in $shas) { $changes[$s.Trim()] = '작업을 바꿨습니다.' }
    $tmp = Join-Path ([IO.Path]::GetTempPath()) ("kwgh-rv-" + [guid]::NewGuid().ToString('N').Substring(0, 8))
    New-Item -ItemType Directory -Path $tmp | Out-Null
    try {
        $in = Join-Path $tmp 'input.json'
        $data = @{ summary = @('작업을 바꿨습니다.'); changes = $changes; checks = @(); unchecked = @(); runs = @(); notice = $null }
        [IO.File]::WriteAllText($in, ($data | ConvertTo-Json -Depth 6), [Text.UTF8Encoding]::new($false))
        $made = Invoke-SaveWork $Remote (@('review-page', '--repo', $Dir, '--input', $in, '--no-open', '--reviews-dir', $tmp) + $Extra) | ConvertFrom-Json
        return $made.reviewed
    } finally { Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue }
}

$PluginName = 'kw-github'
$PluginId   = 'kw-github@kiwoom-ax'

Write-Host '--- manifests ---'
$pluginJson = Read-JsonOrNull (Join-Path $PluginDir '.claude-plugin/plugin.json')
$mkt        = Read-JsonOrNull (Join-Path $Repo '.claude-plugin/marketplace.json')
$manifest   = Read-JsonOrNull (Join-Path $Repo 'plugins/kw-control-tower/manifest.json')

Assert "plugin.json name is $PluginName" ($pluginJson.name -eq $PluginName)
$entry = $null
if ($mkt -and $mkt.plugins) { $entry = @($mkt.plugins) | Where-Object { $_.name -eq $PluginName } | Select-Object -First 1 }
Assert "the marketplace ships $PluginName" ($null -ne $entry)
Assert 'the plugin source is an in-repo path' ($null -ne $entry -and $entry.source -eq './plugins/kw-github')
Assert 'both descriptions are the same text' ($null -ne $pluginJson.description -and $null -ne $entry -and $pluginJson.description -eq $entry.description)
Assert 'plugin.json carries no version (commit-based auto update)' ($null -ne $pluginJson -and $null -eq $pluginJson.PSObject.Properties['version'])
# Required: every PC on this list is a developer PC, and the plugin keeps company code from reaching GitHub unchecked (decided 2026-10-22).
Assert "the control tower requires $PluginId" ($null -ne $manifest -and @($manifest.required) -contains $PluginId)
Assert "the control tower does not also suggest $PluginId" ($null -ne $manifest -and @($manifest.suggested) -notcontains $PluginId)

# The always-loaded company instructions point Claude at the two skills, so they trigger in any folder.
$axTemplate = Read-TextOrEmpty (Join-Path $Repo 'plugins/kw-control-tower/templates/claude-md-ko.md')
Assert 'the company instructions name both kw-github skills' (($axTemplate -match 'kw-github:starting-feature-repo') -and ($axTemplate -match 'kw-github:saving-work'))

Write-Host '--- hooks ---'
$hooksJson = Read-JsonOrNull (Join-Path $Hooks 'hooks.json')
$start = @($hooksJson.hooks.SessionStart)
Assert 'the session start hook runs on startup and resume' ($start.Count -eq 1 -and $start[0].matcher -eq 'startup|resume')
Assert 'the guard watches both shell tools' (@($hooksJson.hooks.PreToolUse)[0].matcher -eq 'Bash|PowerShell')
Assert 'a session end hook clears this session mark' ($null -ne $hooksJson.hooks.SessionEnd)
$commands = @($hooksJson.hooks.PSObject.Properties.Value | ForEach-Object { $_.hooks } | ForEach-Object { $_.command })
foreach ($c in $commands) {
    $rel = ([regex]::Match($c, '\$\{CLAUDE_PLUGIN_ROOT\}/([^"]+)')).Groups[1].Value
    Assert "hook runs python, not python3, on an existing file: $rel" (
        $c.StartsWith('python ') -and -not ($c -match '\bpython3\b') -and $rel -and (Test-Path (Join-Path $PluginDir $rel)))
}

Write-Host '--- skills ---'
foreach ($skill in @('starting-feature-repo', 'saving-work')) {
    $text = Read-TextOrEmpty (Join-Path $PluginDir "skills/$skill/SKILL.md")
    $name = ([regex]::Match($text, '(?m)^name:\s*(\S+)\s*$')).Groups[1].Value
    Assert "$skill frontmatter name matches the folder" ($name -eq $skill)
    # The reference files under references/ are part of the skill and call scripts too.
    Get-ChildItem -LiteralPath (Join-Path $PluginDir "skills/$skill/references") -Filter *.md -ErrorAction SilentlyContinue |
        ForEach-Object { $text += "`n" + (Read-TextOrEmpty $_.FullName) }
    Assert "$skill does not call python3" (-not ($text -match '\bpython3\b'))
    $called = @([regex]::Matches($text, '\$\{CLAUDE_PLUGIN_ROOT\}/scripts/([\w.]+\.py)') | ForEach-Object { $_.Groups[1].Value } | Sort-Object -Unique)
    foreach ($f in $called) { Assert "$skill calls a script that ships: $f" (Test-Path (Join-Path $Scripts $f)) }
}
$saving = Read-TextOrEmpty (Join-Path $PluginDir 'skills/saving-work/SKILL.md')
# The confirmation question, its choices and the business-data choices are sentences the user fixed (spec 2026-12-01).
foreach ($fixed in @('화면에서 바뀐 내용을 확인하셨나요?', '확인했어요, 올려 주세요', '확인했어요, 나중에 올릴게요', '고칠 곳이 있어요', '지워 주세요(권장)', '가짜 값이라 괜찮아요')) {
    Assert "saving-work keeps the fixed text: $fixed" ($saving.Contains($fixed))
}
Assert 'saving-work no longer asks the old per-commit upload question' (-not $saving.Contains('지금까지 작업을 GitHub에 올릴까요?'))
# 사용자 결정 2026-12-02: 요청을 마칠 때는 화면을 만들지 않고 이 한 줄만 알린다. 화면은 개발자가 올려 달라고 할 때 만든다.
$doneLine = "작업을 마쳤습니다. 회사 GitHub 에 올리고 싶으시면 '올려줘'라고 말씀해 주세요. 올리기 전에 바뀐 내용을 화면으로 보여 드립니다."
Assert 'saving-work tells the one line when a request is done' ($saving.Contains($doneLine))
# 사용자 결정 2026-12-11: 기능이 끝나 보일 때와 작업이 묵었을 때는 선택 창 없이 한 문장으로 올릴지 묻는다.
Assert 'saving-work has the nudge section the hook names' ($saving.Contains('**올리기 권유.**') -and $saving.Contains('회사 GitHub 에 올려 둘까요?'))
# 사용자 결정 2026-12-02: 이전·이후 비교는 올릴 범위 전체에 한 쌍이다. 저장 내용마다 이전 버전을 꺼내지 않는다.
Assert 'saving-work no longer takes out the previous version of every saved change' (-not $saving.Contains('^`)') -and -not $saving.Contains('kw-before-<번호>'))
# 적대 검토 지적 4: 지운 값을 세션 기억에 기대지 않고 올리기 전 검토에서 다시 찾는다.
Assert 'saving-work does not rely on remembering removed values in the session' (-not $saving.Contains('이 세션에서 기억해 둔다'))
# The session-start hook points to this section by name.
Assert 'saving-work has the section the hook names' ($saving -match '(?m)^## 업로드 전 검토\s*$')
foreach ($cmd in @('review-page', 'fold-unpushed')) {
    Assert "saving-work runs $cmd" ($saving -match ('save_work\.py" ' + $cmd + ' '))
}
Assert 'saving-work passes --reviewed to the upload' ($saving -match 'upload --repo "[^"]+"[^\r\n]*--reviewed')
Assert 'saving-work has the section the hook names for work issues' ($saving -match '(?m)^## 작업 이슈\s*$')
Assert 'saving-work has the section the hook names for leftover stashes' ($saving -match '(?m)^## 남은 임시 보관\s*$')
$refDir = Join-Path $PluginDir 'skills/saving-work/references'
$sharedRef = Read-TextOrEmpty (Join-Path $refDir 'shared-dashboard.md')
$prRef = Read-TextOrEmpty (Join-Path $refDir 'pull-request.md')
$issuesRef = Read-TextOrEmpty (Join-Path $refDir 'issues.md')
Assert 'saving-work moved the shared dashboard steps to a reference' (
    -not ($saving -match '(?m)^## 공유 대시보드 레포') -and ($sharedRef -match '(?m)^## 공유 대시보드 레포') -and ($sharedRef -match '(?m)^### 올리기 흐름'))
Assert 'saving-work moved the pull request steps to a reference' (
    -not ($saving -match '(?m)^## 검토 요청\s*$') -and ($prRef -match '(?m)^## 검토 요청\s*$') -and ($prRef -match '(?m)^### 검토 요청 반영') -and ($prRef -match '(?m)^## PR 추가 수정'))
Assert 'saving-work moved the feature issue record to a reference' (
    ($issuesRef -match '(?m)^## 기능 이슈에 남기는 기록') -and -not ($saving -match '(?m)^## 기능 이슈에 남기는 기록'))
Assert 'saving-work points to each moved reference' (
    $saving.Contains('references/issues.md') -and $saving.Contains('references/pull-request.md') -and $saving.Contains('references/shared-dashboard.md'))
# The session start hook names these two sections; the files that hold them must ship.
Assert 'the session start hook points to reference files that ship' (
    ($sharedRef -match '(?m)^### 올리기 흐름') -and ($prRef -match '(?m)^## PR 추가 수정'))
$savingDescription = ([regex]::Match($saving, '(?m)^description:\s*(.+)$')).Groups[1].Value
Assert 'saving-work is written for office staff who do not know git' (-not $savingDescription.Contains('사내 개발자'))
Assert 'saving-work no longer says the guard refuses direct commit and push' (-not $saving.Contains('가드 훅도 그 명령을 거부한다'))
$oldSection = @(Get-ChildItem -LiteralPath (Join-Path $PluginDir 'skills'), (Join-Path $PluginDir 'agents'), (Join-Path $Repo 'plugins/kw-dashboard/skills') -Recurse -Filter *.md |
    Where-Object { (Read-TextOrEmpty $_.FullName).Contains('push 질문') })
Assert "no skill, reference or agent refers to the removed push question section: $($oldSection.Name -join ', ')" ($oldSection.Count -eq 0)
$starting = Read-TextOrEmpty (Join-Path $PluginDir 'skills/starting-feature-repo/SKILL.md')
Assert 'starting-feature-repo creates nothing on GitHub' (-not ($starting -match 'gh repo create|gh issue create'))

Write-Host '--- ASCII JSON output ---'
# PowerShell set to cp949 garbles UTF-8 Korean held in a variable, so the scripts print \uXXXX only.
$plain = Join-Path ([IO.Path]::GetTempPath()) ("kwgh-한글-" + [guid]::NewGuid().ToString('N').Substring(0, 8))
New-Item -ItemType Directory -Path $plain | Out-Null
try {
    foreach ($cmd in @(@('commit', '--message', '저장', '--branch', 'feat/x'), @('prepare-upload'), @('upload', '--task', '1', '--title', '제목'), @('review-upload'))) {
        $out = Invoke-Py (@((Join-Path $Scripts 'save_work.py'), $cmd[0], '--repo', $plain) + @($cmd | Select-Object -Skip 1))
        $json = $null; try { $json = $out | ConvertFrom-Json } catch { }
        Assert "save_work $($cmd[0]) prints ASCII JSON" ($out.Trim() -and ($out -cmatch '^[\x00-\x7F]*$') -and $null -ne $json -and $json.status)
    }
} finally { Remove-Item -LiteralPath $plain -Recurse -Force -ErrorAction SilentlyContinue }

Write-Host '--- commit and upload against a local remote ---'
$work = Join-Path ([IO.Path]::GetTempPath()) ("kwgh-" + [guid]::NewGuid().ToString('N').Substring(0, 8))
$repoDir = Join-Path $work 'repo'
$remote  = Join-Path $work 'remote.git'
New-Item -ItemType Directory -Path $repoDir | Out-Null
try {
    $null = Invoke-Git $work @('init', '-q', '--bare', '-b', 'main', $remote)
    $null = Invoke-Git $repoDir @('init', '-q', '-b', 'main')
    foreach ($kv in @(@('user.email', 't@example.com'), @('user.name', 't'), @('core.autocrlf', 'false'))) { $null = Invoke-Git $repoDir (@('config') + $kv) }
    # origin keeps a real GitHub address; insteadOf sends fetch and push to the local bare remote.
    $url = 'https://github.com/KiwoomAX/kwgh-test.git'
    $null = Invoke-Git $repoDir @('remote', 'add', 'origin', $url)
    $null = Invoke-Git $repoDir @('config', "url.$($remote.Replace('\', '/')).insteadOf", $url)
    [IO.File]::WriteAllText((Join-Path $repoDir '.kiwoom-feature'), "name=kwgh-test`ntitle=시험`nissue=1`n")
    [IO.File]::WriteAllText((Join-Path $repoDir 'a.py'), "x = 1`n")
    [IO.File]::WriteAllText((Join-Path $repoDir 'nav.csv'), "d,v`n1,2`n")

    $first = Invoke-Py @((Join-Path $Scripts 'save_work.py'), 'commit', '--repo', $repoDir, '--message', '작업 폴더 준비') | ConvertFrom-Json
    Assert 'the first commit lands on main' ($first.status -eq 'committed' -and $first.branch -eq 'main')
    Assert 'a data file is left out of the commit' (-not ((Invoke-Git $repoDir @('ls-files')) -match 'nav\.csv'))

    [IO.File]::WriteAllText((Join-Path $repoDir 'b.py'), "y = 2`n")
    $second = Invoke-Py @((Join-Path $Scripts 'save_work.py'), 'commit', '--repo', $repoDir, '--message', '화면 추가', '--branch', 'feat/x') | ConvertFrom-Json
    Assert 'later commits go to a work branch' ($second.status -eq 'committed' -and $second.branch -eq 'feat/x' -and $second.unpushed)
    Assert 'commit does not push' (-not ((Invoke-Git $remote @('for-each-ref', '--format=%(refname)')) -match 'refs/heads'))

    $rv = Get-Reviewed $remote $repoDir 'HEAD'
    $up = Invoke-SaveWork $remote @('upload', '--repo', $repoDir, '--task', '7', '--title', '화면 추가', '--reviewed', $rv) | ConvertFrom-Json
    Assert 'upload finishes' ($up.status -eq 'uploaded')
    $parents = (Invoke-Git $remote @('log', '-1', '--format=%P', 'main')).Trim().Split(' ')
    $body = Invoke-Git $remote @('log', '-1', '--format=%B', 'main')
    Assert 'main gets a --no-ff merge commit' ($parents.Count -eq 2)
    Assert 'the merge commit closes the task issue and links the feature issue' ($body -match '(?m)^closes #7$' -and $body -match '(?m)^#1$')
    Assert 'the merged work branch is deleted on both sides' (
        -not ((Invoke-Git $remote @('branch', '--list')) -match 'feat/x') -and -not ((Invoke-Git $repoDir @('branch', '--list')) -match 'feat/x'))

    Write-Host '--- guard ---'
    function Invoke-Guard($cwd, $command) {
        Invoke-Py @((Join-Path $Hooks 'git_guard.py')) (@{ tool_name = 'Bash'; cwd = $cwd; session_id = 'kwgh-test'; tool_input = @{ command = $command } } | ConvertTo-Json -Compress)
    }
    Assert 'the guard lets a direct git push through in a feature folder' (-not (Invoke-Guard $repoDir 'git push origin main').Trim())
    Assert 'the guard lets a direct git commit through in a feature folder' (-not (Invoke-Guard $repoDir 'git commit -m x').Trim())
    # lease push 는 받아 온 GitHub 의 branch 에만 통과한다(최종 리뷰 지적 1). 받아 온 상태를 만들고 확인 뒤 지운다.
    Assert 'the guard refuses a lease push to a branch not fetched' ((Invoke-Guard $repoDir 'git push --force-with-lease origin feat/y') -match '"deny"')
    $null = Invoke-Git $repoDir @('update-ref', 'refs/remotes/origin/feat/y', 'HEAD')
    Assert 'the guard lets the lease form through in a feature folder' (-not (Invoke-Guard $repoDir 'git push --force-with-lease=refs/heads/feat/y origin feat/y:refs/heads/feat/y').Trim())
    $lease = Invoke-Guard $repoDir 'git push --force-with-lease origin feat/y'
    Assert 'the guard refuses a bare lease push with the lease form' ($lease -match '"deny"' -and ($lease | ConvertFrom-Json).hookSpecificOutput.permissionDecisionReason -ceq ($GuardFixedText + 'git push --force-with-lease=refs/heads/feat/y origin feat/y:refs/heads/feat/y'))
    $null = Invoke-Git $repoDir @('update-ref', '-d', 'refs/remotes/origin/feat/y')
    $force = Invoke-Guard $repoDir 'git push --force origin feat/y'
    Assert 'the guard denies a force push of an unfetched work branch with a plain push' ($force -match '"deny"' -and ($force | ConvertFrom-Json).hookSpecificOutput.permissionDecisionReason -ceq ($GuardFixedText + 'git push origin feat/y:refs/heads/feat/y'))
    Assert 'the guard still denies a history-erasing push in a feature folder' ((Invoke-Guard $repoDir 'git push --force origin main') -match '"deny"')
    Assert 'the guard still denies gh pr merge in a feature folder' ((Invoke-Guard $repoDir 'gh pr merge 1') -match '"deny"')
    Assert 'the guard still denies gh repo create --push in a feature folder' ((Invoke-Guard $repoDir 'gh repo create x --private --source . --push') -match '"deny"')
    $allow = Invoke-Guard $repoDir 'git switch -c feat/y'
    Assert 'the guard lets branch commands through' (-not $allow.Trim())
    # origin 이 회사 GitHub 밖인 기능 레포도 같은 저장 전용 레포다.
    $outside = Join-Path ([IO.Path]::GetTempPath()) ("kwgh-" + [guid]::NewGuid().ToString('N').Substring(0, 8))
    New-Item -ItemType Directory -Path $outside | Out-Null
    try {
        $null = Invoke-Git $outside @('init', '-q', '-b', 'main')
        $null = Invoke-Git $outside @('remote', 'add', 'origin', 'https://github.com/someone/x.git')
        [IO.File]::WriteAllText((Join-Path $outside '.kiwoom-feature'), "name=x`ntitle=t`nissue=1`n")
        Assert 'the guard denies a history-erasing push in a feature folder outside the company origin' ((Invoke-Guard $outside 'git push --force origin main') -match '"deny"')
        Assert 'the guard denies gh pr merge in a feature folder outside the company origin' ((Invoke-Guard $outside 'gh pr merge 1') -match '"deny"')
        Assert 'the guard lets a direct git push through in a feature folder outside the company origin' (-not (Invoke-Guard $outside 'git push origin main').Trim())
    } finally { Remove-Item -LiteralPath $outside -Recurse -Force -ErrorAction SilentlyContinue }

    Write-Host '--- session start ---'
    $before = (Invoke-Git $remote @('rev-parse', 'main')).Trim()
    [IO.File]::WriteAllText((Join-Path $repoDir 'c.py'), "z = 3`n")
    $ctx = Invoke-Py @((Join-Path $Hooks 'session_start.py')) (@{ cwd = $repoDir; session_id = 'kwgh-test' } | ConvertTo-Json -Compress)
    $context = ($ctx | ConvertFrom-Json).hookSpecificOutput.additionalContext
    $notice = "회사 GitHub 에 아직 올리지 않은 작업이 있습니다. 올리고 싶으시면 '올려줘'라고 말씀해 주세요. 올리기 전에 바뀐 내용을 화면으로 보여 드립니다."
    Assert 'the session start hook commits leftovers and gives the one-line notice without a push question' (
        $context.Contains($notice) -and -not $context.Contains('「push 질문」'))
    $startSource = Get-Content -LiteralPath (Join-Path $Hooks 'session_start.py') -Raw -Encoding UTF8
    Assert 'no notice constant in session_start.py mentions the push question section' (-not $startSource.Contains('「push 질문」'))
    $reviewFile = (Invoke-Git $repoDir @('rev-parse', '--absolute-git-dir')).Trim() + '/kw-review.json'
    [IO.File]::WriteAllText($reviewFile, '{}')
    # 이어서 연 세션(resume)은 같은 대화이므로 그 대화에서 받은 검토 기록을 남긴다.
    $null = Invoke-Py @((Join-Path $Hooks 'session_start.py')) (@{ cwd = $repoDir; session_id = 'kwgh-test'; source = 'resume' } | ConvertTo-Json -Compress)
    Assert 'the session start hook keeps the review record on resume' (Test-Path -LiteralPath $reviewFile)
    # 적대 검토 지적 10: 같은 폴더에서 다른 세션(kwgh-test)이 작업 중이면 그 세션이 받은 검토 기록을 지우지 않는다.
    $null = Invoke-Py @((Join-Path $Hooks 'session_start.py')) (@{ cwd = $repoDir; session_id = 'kwgh-test2' } | ConvertTo-Json -Compress)
    Assert 'the session start hook keeps the review record while another session works in the same folder' (Test-Path -LiteralPath $reviewFile)
    $marks = (Invoke-Git $repoDir @('rev-parse', '--absolute-git-dir')).Trim() + '/kiwoom-sessions'
    Remove-Item -LiteralPath $marks -Recurse -Force -ErrorAction SilentlyContinue
    $null = Invoke-Py @((Join-Path $Hooks 'session_start.py')) (@{ cwd = $repoDir; session_id = 'kwgh-test3' } | ConvertTo-Json -Compress)
    Assert 'the session start hook deletes the review record' (-not (Test-Path -LiteralPath $reviewFile))
    Assert 'the session start hook never pushes' ((Invoke-Git $remote @('rev-parse', 'main')).Trim() -eq $before)
    # 사용자 결정 2026-12-11: 올리지 않은 작업이 3일 이상 묵으면 한 줄 안내 대신 올릴지 한 문장으로 묻는다.
    Assert 'fresh unpushed work gets only the one-line notice' (-not $context.Contains('「올리기 권유」'))
    [IO.File]::WriteAllText((Join-Path $repoDir 'old.py'), "o = 1`n")
    $null = Invoke-Git $repoDir @('add', 'old.py')
    # 일수는 author 시각으로 센다. committer 시각은 지금으로 두어 고쳐 쓴 commit 도 처음 저장한 때로 세는지 본다.
    $env:GIT_AUTHOR_DATE = (Get-Date).AddDays(-5).ToString('yyyy-MM-ddTHH:mm:ss')
    try { $null = Invoke-Git $repoDir @('commit', '-q', '-m', 'old') } finally { Remove-Item Env:GIT_AUTHOR_DATE }
    Remove-Item -LiteralPath $marks -Recurse -Force -ErrorAction SilentlyContinue
    $stale = ((Invoke-Py @((Join-Path $Hooks 'session_start.py')) (@{ cwd = $repoDir; session_id = 'kwgh-test4' } | ConvertTo-Json -Compress)) | ConvertFrom-Json).hookSpecificOutput.additionalContext
    Assert 'unpushed work older than three days asks once with the nudge section' ($stale.Contains('「올리기 권유」') -and $stale.Contains('올려 둘까요?') -and -not $stale.Contains($notice))
} finally { Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue }

Write-Host '--- two work branches ---'
# upload sends only the branch it targets, and the commit list for the task issue matches it (PR #63 review).
$work2 = Join-Path ([IO.Path]::GetTempPath()) ("kwgh-" + [guid]::NewGuid().ToString('N').Substring(0, 8))
$repo2   = Join-Path $work2 'repo'
$remote2 = Join-Path $work2 'remote.git'
New-Item -ItemType Directory -Path $repo2 | Out-Null
try {
    $null = Invoke-Git $work2 @('init', '-q', '--bare', '-b', 'main', $remote2)
    $null = Invoke-Git $repo2 @('init', '-q', '-b', 'main')
    foreach ($kv in @(@('user.email', 't@example.com'), @('user.name', 't'), @('core.autocrlf', 'false'))) { $null = Invoke-Git $repo2 (@('config') + $kv) }
    $url2 = 'https://github.com/KiwoomAX/kwgh-two.git'
    $null = Invoke-Git $repo2 @('remote', 'add', 'origin', $url2)
    $null = Invoke-Git $repo2 @('config', "url.$($remote2.Replace('\', '/')).insteadOf", $url2)
    # issue= is already set, so prepare-upload calls no gh and only reports the commit list.
    [IO.File]::WriteAllText((Join-Path $repo2 '.kiwoom-feature'), "name=kwgh-two`ntitle=시험`nissue=1`n")
    [IO.File]::WriteAllText((Join-Path $repo2 'a.py'), "x = 1`n")
    $null = Invoke-Py @((Join-Path $Scripts 'save_work.py'), 'commit', '--repo', $repo2, '--message', '작업 폴더 준비')
    $null = Invoke-Git $repo2 @('push', '-q', '-u', 'origin', 'main')
    foreach ($b in @('feat/b', 'feat/a')) {
        $null = Invoke-Git $repo2 @('switch', '-q', '-c', $b, 'main')
        [IO.File]::WriteAllText((Join-Path $repo2 ($b.Replace('/', '_') + '.py')), "y = 1`n")
        $null = Invoke-Git $repo2 @('add', '-A')
        $null = Invoke-Git $repo2 @('commit', '-q', '-m', "$b work")
    }
    $prep = Invoke-Py @((Join-Path $Scripts 'save_work.py'), 'prepare-upload', '--repo', $repo2) | ConvertFrom-Json
    $listed = @($prep.commits | ForEach-Object { $_.Split(' ', 2)[1] })
    Assert 'prepare-upload lists only the commits of the branch being uploaded' (($listed -join '|') -eq 'feat/a work')
    $rv2 = Get-Reviewed $remote2 $repo2 'origin/main..HEAD'
    $up2 = Invoke-SaveWork $remote2 @('upload', '--repo', $repo2, '--task', '7', '--title', 'a 올리기', '--reviewed', $rv2) | ConvertFrom-Json
    $log2 = Invoke-Git $remote2 @('log', '--format=%s', 'main')
    Assert 'upload sends the current work branch only' ($up2.status -eq 'uploaded' -and $log2 -match 'feat/a work' -and $log2 -notmatch 'feat/b work')
    Assert 'the other work branch stays on this PC' ((Invoke-Git $repo2 @('branch', '--list')) -match 'feat/b')
} finally { Remove-Item -LiteralPath $work2 -Recurse -Force -ErrorAction SilentlyContinue }

Write-Host '--- subagent work folders ---'
# Claude Code subagents work in linked work folders on a worktree-agent-<id> branch. commit there makes the
# work branch in place and looks only at that folder's branch (reported 2026-12-04).
$work6   = Join-Path ([IO.Path]::GetTempPath()) ("kwgh-" + [guid]::NewGuid().ToString('N').Substring(0, 8))
$repo6   = Join-Path $work6 'repo'
$remote6 = Join-Path $work6 'remote.git'
New-Item -ItemType Directory -Path $repo6 | Out-Null
# git 출력의 한글 commit 제목을 그대로 읽는다. 콘솔 인코딩이 cp949 이면 같은 제목도 달라 보인다.
$savedEncoding6 = [Console]::OutputEncoding
try {
    [Console]::OutputEncoding = [Text.UTF8Encoding]::new($false)
    $null = Invoke-Git $work6 @('init', '-q', '--bare', '-b', 'main', $remote6)
    $null = Invoke-Git $repo6 @('init', '-q', '-b', 'main')
    foreach ($kv in @(@('user.email', 't@example.com'), @('user.name', 't'), @('core.autocrlf', 'false'))) { $null = Invoke-Git $repo6 (@('config') + $kv) }
    $url6 = 'https://github.com/KiwoomAX/kwgh-agent.git'
    $null = Invoke-Git $repo6 @('remote', 'add', 'origin', $url6)
    $null = Invoke-Git $repo6 @('config', "url.$($remote6.Replace('\', '/')).insteadOf", $url6)
    [IO.File]::WriteAllText((Join-Path $repo6 '.kiwoom-feature'), "name=kwgh-agent`ntitle=시험`nissue=1`n")
    [IO.File]::WriteAllText((Join-Path $repo6 'a.py'), "x = 1`n")
    $null = Invoke-Py @((Join-Path $Scripts 'save_work.py'), 'commit', '--repo', $repo6, '--message', '작업 폴더 준비')
    $null = Invoke-Git $repo6 @('push', '-q', '-u', 'origin', 'main')
    $main6 = (Invoke-Git $repo6 @('rev-parse', 'main')).Trim()

    $wtA = Join-Path $work6 'wtA'; $wtB = Join-Path $work6 'wtB'; $wtC = Join-Path $work6 'wtC'
    $null = Invoke-Git $repo6 @('worktree', 'add', '-q', '-b', 'worktree-agent-a', $wtA)
    $null = Invoke-Git $repo6 @('worktree', 'add', '-q', '-b', 'worktree-agent-b', $wtB)
    $null = Invoke-Git $repo6 @('worktree', 'add', '-q', '-b', 'worktree-agent-c', $wtC)
    [IO.File]::WriteAllText((Join-Path $wtA 'fa.py'), "a = 1`n")
    $ca = Invoke-Py @((Join-Path $Scripts 'save_work.py'), 'commit', '--repo', $wtA, '--message', 'a 작업', '--branch', 'fix/a') | ConvertFrom-Json
    Assert 'a subagent work folder commits on a new work branch' (
        $ca.status -eq 'committed' -and $ca.branch -eq 'fix/a' -and (Invoke-Git $wtA @('branch', '--show-current')).Trim() -eq 'fix/a')
    [IO.File]::WriteAllText((Join-Path $wtB 'fb.py'), "b = 1`n")
    $cb6 = Invoke-Py @((Join-Path $Scripts 'save_work.py'), 'commit', '--repo', $wtB, '--message', 'b 작업', '--branch', 'fix/b') | ConvertFrom-Json
    Assert 'a second subagent work folder commits while fix/a also has unpushed commits' (
        $cb6.status -eq 'committed' -and $cb6.branch -eq 'fix/b' -and (Invoke-Git $wtB @('log', '-1', '--format=%s')).Trim() -eq 'b 작업')
    [IO.File]::WriteAllText((Join-Path $wtA 'fa2.py'), "a = 2`n")
    $ca2 = Invoke-Py @((Join-Path $Scripts 'save_work.py'), 'commit', '--repo', $wtA, '--message', 'a 이어서', '--branch', 'fix/other') | ConvertFrom-Json
    Assert 'a later commit in that folder stays on its own work branch' ($ca2.status -eq 'committed' -and $ca2.branch -eq 'fix/a')
    [IO.File]::WriteAllText((Join-Path $wtC 'fc.py'), "c = 1`n")
    $cc = Invoke-Py @((Join-Path $Scripts 'save_work.py'), 'commit', '--repo', $wtC, '--message', 'c 작업', '--branch', 'fix/a') | ConvertFrom-Json
    Assert 'a subagent work folder does not take a branch another folder uses' (
        $cc.status -eq 'failed' -and (Invoke-Git $repo6 @('log', '-1', '--format=%s', 'fix/a')).Trim() -eq 'a 이어서')
    Assert 'subagent commits never move main' ((Invoke-Git $repo6 @('rev-parse', 'main')).Trim() -eq $main6)

    [IO.File]::WriteAllText((Join-Path $repo6 'm.py'), "m = 1`n")
    $multi = Invoke-Py @((Join-Path $Scripts 'save_work.py'), 'commit', '--repo', $repo6, '--message', 'm', '--branch', 'fix/m') | ConvertFrom-Json
    Assert 'the main work folder still stops when several work branches have unpushed commits' (
        $multi.status -eq 'failed' -and $multi.detail -match 'fix/a' -and $multi.detail -match 'fix/b')
    foreach ($b in @('worktree-agent-z', 'local-history')) {
        $null = Invoke-Git $repo6 @('switch', '-q', '-c', $b)
        $own = Invoke-Py @((Join-Path $Scripts 'save_work.py'), 'commit', '--repo', $repo6, '--message', 'm', '--branch', 'fix/m') | ConvertFrom-Json
        Assert "the main work folder still refuses to commit on $b" ($own.status -eq 'failed' -and $own.detail -match [regex]::Escape($b))
        $null = Invoke-Git $repo6 @('switch', '-q', 'main')
    }
} finally {
    [Console]::OutputEncoding = $savedEncoding6
    foreach ($wt in @('wtA', 'wtB', 'wtC')) { & git -C $repo6 worktree remove --force (Join-Path $work6 $wt) 2>$null }
    Remove-Item -LiteralPath $work6 -Recurse -Force -ErrorAction SilentlyContinue
}

Write-Host '--- sync-main ---'
# AX팀이 GitHub main 에 올린 변경을 개발자의 작업 branch 에 반영한다(decided 2026-11-03).
$work3 = Join-Path ([IO.Path]::GetTempPath()) ("kwgh-" + [guid]::NewGuid().ToString('N').Substring(0, 8))
$repo3   = Join-Path $work3 'repo'
$remote3 = Join-Path $work3 'remote.git'
$ax3     = Join-Path $work3 'ax'
New-Item -ItemType Directory -Path $repo3 | Out-Null
try {
    $null = Invoke-Git $work3 @('init', '-q', '--bare', '-b', 'main', $remote3)
    $null = Invoke-Git $repo3 @('init', '-q', '-b', 'main')
    foreach ($kv in @(@('user.email', 't@example.com'), @('user.name', 't'), @('core.autocrlf', 'false'))) { $null = Invoke-Git $repo3 (@('config') + $kv) }
    $url3 = 'https://github.com/KiwoomAX/kwgh-sync.git'
    $null = Invoke-Git $repo3 @('remote', 'add', 'origin', $url3)
    $null = Invoke-Git $repo3 @('config', "url.$($remote3.Replace('\', '/')).insteadOf", $url3)
    [IO.File]::WriteAllText((Join-Path $repo3 '.kiwoom-feature'), "name=kwgh-sync`ntitle=시험`nissue=1`n")
    [IO.File]::WriteAllText((Join-Path $repo3 'a.py'), "x = 1`n")
    $null = Invoke-Py @((Join-Path $Scripts 'save_work.py'), 'commit', '--repo', $repo3, '--message', '작업 폴더 준비')
    $null = Invoke-Git $repo3 @('push', '-q', '-u', 'origin', 'main')
    [IO.File]::WriteAllText((Join-Path $repo3 'a.py'), "x = 2`n")
    $null = Invoke-Py @((Join-Path $Scripts 'save_work.py'), 'commit', '--repo', $repo3, '--message', '내 작업', '--branch', 'feat/x')
    $null = Invoke-Git $work3 @('clone', '-q', '-c', 'core.autocrlf=false', $remote3, $ax3)
    foreach ($kv in @(@('user.email', 'ax@example.com'), @('user.name', 'ax'))) { $null = Invoke-Git $ax3 (@('config') + $kv) }
    [IO.File]::WriteAllText((Join-Path $ax3 'deploy.yml'), "x: 1`n")
    $null = Invoke-Git $ax3 @('add', '-A')
    $null = Invoke-Git $ax3 @('commit', '-q', '-m', 'AX팀 수정')
    $null = Invoke-Git $ax3 @('push', '-q', 'origin', 'main')
    $sync = Invoke-Py @((Join-Path $Scripts 'save_work.py'), 'sync-main', '--repo', $repo3) | ConvertFrom-Json
    Assert 'sync-main merges the AX team change into the work branch' ($sync.status -eq 'updated' -and (Test-Path (Join-Path $repo3 'deploy.yml')))
    Assert 'sync-main keeps the work branch and its own change' (((Invoke-Git $repo3 @('branch', '--show-current')).Trim() -eq 'feat/x') -and ([IO.File]::ReadAllText((Join-Path $repo3 'a.py')) -eq "x = 2`n"))
} finally { Remove-Item -LiteralPath $work3 -Recurse -Force -ErrorAction SilentlyContinue }

Write-Host '--- default branch main ---'
# Company repos use main (decided 2026-10-28). Without origin, normalize-main renames on this PC only and calls no gh.
$work4 = Join-Path ([IO.Path]::GetTempPath()) ("kwgh-" + [guid]::NewGuid().ToString('N').Substring(0, 8))
New-Item -ItemType Directory -Path $work4 | Out-Null
try {
    $null = Invoke-Git $work4 @('init', '-q', '-b', 'master')
    foreach ($kv in @(@('user.email', 't@example.com'), @('user.name', 't'), @('core.autocrlf', 'false'))) { $null = Invoke-Git $work4 (@('config') + $kv) }
    [IO.File]::WriteAllText((Join-Path $work4 'a.py'), "x = 1`n")
    $null = Invoke-Git $work4 @('add', '-A'); $null = Invoke-Git $work4 @('commit', '-q', '-m', 'first')
    $norm = Invoke-Py @((Join-Path $Scripts 'save_work.py'), 'normalize-main', '--repo', $work4) | ConvertFrom-Json
    Assert 'normalize-main renames master to main' ($norm.status -eq 'normalized' -and (Invoke-Git $work4 @('branch', '--format=%(refname:short)')).Trim() -eq 'main')

    $null = Invoke-Git $work4 @('switch', '-q', '-c', 'master')
    [IO.File]::WriteAllText((Join-Path $work4 'b.py'), "y = 1`n")
    $null = Invoke-Git $work4 @('add', '-A'); $null = Invoke-Git $work4 @('commit', '-q', '-m', 'master only')
    $null = Invoke-Git $work4 @('switch', '-q', 'main')
    $ask = Invoke-Py @((Join-Path $Scripts 'save_work.py'), 'normalize-main', '--repo', $work4) | ConvertFrom-Json
    Assert 'normalize-main asks before touching work that main lacks' ($ask.status -eq 'needs-decision' -and $ask.old_branch -eq 'master')
    $refused = Invoke-Py @((Join-Path $Scripts 'save_work.py'), 'normalize-main', '--repo', $work4, '--merge-old', 'feat/x') | ConvertFrom-Json
    Assert '--merge-old refuses a work branch' ($refused.status -eq 'failed')
    $merged = Invoke-Py @((Join-Path $Scripts 'save_work.py'), 'normalize-main', '--repo', $work4, '--merge-old', 'master') | ConvertFrom-Json
    Assert '--merge-old brings the old work into main and deletes the old branch' (
        $merged.status -eq 'normalized' -and (Test-Path (Join-Path $work4 'b.py')) -and (Invoke-Git $work4 @('branch', '--format=%(refname:short)')).Trim() -eq 'main')
} finally { Remove-Item -LiteralPath $work4 -Recurse -Force -ErrorAction SilentlyContinue }

Write-Host '--- old history reset ---'
# reset_history moves the old history aside so only the current files reach GitHub.
$work5 = Join-Path ([IO.Path]::GetTempPath()) ("kwgh-" + [guid]::NewGuid().ToString('N').Substring(0, 8))
New-Item -ItemType Directory -Path $work5 | Out-Null
try {
    $null = Invoke-Git $work5 @('init', '-q', '-b', 'main')
    foreach ($kv in @(@('user.email', 't@example.com'), @('user.name', 't'), @('core.autocrlf', 'false'))) { $null = Invoke-Git $work5 (@('config') + $kv) }
    [IO.File]::WriteAllText((Join-Path $work5 'a.py'), "x = 1`n")
    $null = Invoke-Git $work5 @('add', '-A'); $null = Invoke-Git $work5 @('commit', '-q', '-m', 'first')
    [IO.File]::WriteAllText((Join-Path $work5 'a.py'), "x = 2`n")
    $null = Invoke-Git $work5 @('add', '-A'); $null = Invoke-Git $work5 @('commit', '-q', '-m', 'second')
    $null = Invoke-Git $work5 @('branch', 'feat/login')
    $null = Invoke-Git $work5 @('switch', '-q', '--detach', 'HEAD~1')
    $before = Invoke-Git $work5 @('for-each-ref', '--format=%(refname) %(objectname)')
    $old = Invoke-Py @((Join-Path $Scripts 'reset_history.py'), '--repo', $work5) | ConvertFrom-Json
    Assert 'reset refuses an old detached commit and changes nothing' (
        $old.status -eq 'refused' -and $old.reason -eq 'detached' -and (Invoke-Git $work5 @('for-each-ref', '--format=%(refname) %(objectname)')) -eq $before)
    $null = Invoke-Git $work5 @('switch', '-q', 'main')
    $done = Invoke-Py @((Join-Path $Scripts 'reset_history.py'), '--repo', $work5) | ConvertFrom-Json
    $names = (Invoke-Git $work5 @('for-each-ref', '--format=%(refname:lstrip=2)', 'refs/heads/')) -split "`n"
    Assert 'reset keeps other branches as local-history-<name>' (
        $done.status -eq 'reset' -and $done.kept.'feat/login' -eq 'local-history-feat-login' -and
        ($names -join ',') -eq 'local-history,local-history-feat-login' -and (Get-Content (Join-Path $work5 'a.py') -Raw) -eq "x = 2`n")
} finally { Remove-Item -LiteralPath $work5 -Recurse -Force -ErrorAction SilentlyContinue }

Write-Host '--- shared dashboard repo ---'
# A KiwoomAX repo whose name ends in "dashboard" is shared by several developers, one feature folder each.
$work3   = Join-Path ([IO.Path]::GetTempPath()) ("kwgh-" + [guid]::NewGuid().ToString('N').Substring(0, 8))
$repo3   = Join-Path $work3 'repo'
$remote3 = Join-Path $work3 'remote.git'
New-Item -ItemType Directory -Path $repo3 | Out-Null
try {
    $null = Invoke-Git $work3 @('init', '-q', '--bare', '-b', 'main', $remote3)
    $null = Invoke-Git $repo3 @('init', '-q', '-b', 'main')
    foreach ($kv in @(@('user.email', 't@example.com'), @('user.name', 't'), @('core.autocrlf', 'false'))) { $null = Invoke-Git $repo3 (@('config') + $kv) }
    $url3 = 'https://github.com/KiwoomAX/sample-dashboard.git'
    $null = Invoke-Git $repo3 @('remote', 'add', 'origin', $url3)
    $null = Invoke-Git $repo3 @('config', "url.$($remote3.Replace('\', '/')).insteadOf", $url3)
    foreach ($rel in @('src/frontend/src/features/fund/menu.ts', 'src/backend/features/fund/router.py', 'src/frontend/src/routes.tsx')) {
        $path = Join-Path $repo3 $rel
        New-Item -ItemType Directory -Path (Split-Path -Parent $path) -Force | Out-Null
        [IO.File]::WriteAllText($path, "// $rel`n")
    }
    $null = Invoke-Git $repo3 @('add', '-A')
    $null = Invoke-Git $repo3 @('commit', '-q', '-m', 'dashboard start')
    $null = Invoke-Git $repo3 @('push', '-q', '-u', 'origin', 'main')

    $sw = Invoke-SaveWork $remote3 @('switch-feature', '--repo', $repo3, '--feature', 'fund', '--summary', 'list')
    Assert 'switch-feature makes the fund work branch' (($sw | ConvertFrom-Json).branch -eq 'feat/fund-tester-list')
    [IO.File]::AppendAllText((Join-Path $repo3 'src/frontend/src/features/fund/menu.ts'), "// fund change`n")
    $cb = Invoke-Py @((Join-Path $Scripts 'save_work.py'), 'check-boundary', '--repo', $repo3, '--feature', 'fund')
    Assert 'a change inside the fund folder is inside' (($cb | ConvertFrom-Json).status -eq 'inside')
    Assert 'check-boundary prints ASCII JSON' ($cb.Trim() -and ($cb -cmatch '^[\x00-\x7F]*$'))

    # 기능 이전이 아니면 배포 설정 수정도 멈추지 않고 셀프 리뷰어가 확인한다(사용자 결정 2026-11-15).
    [IO.File]::WriteAllText((Join-Path $repo3 'docker-compose.yml'), "services: {}`n")
    $cb3 = (Invoke-Py @((Join-Path $Scripts 'save_work.py'), 'check-boundary', '--repo', $repo3, '--feature', 'fund')) | ConvertFrom-Json
    Assert 'a deploy setting change is not stopped' ($cb3.status -eq 'inside')
    Assert 'check-boundary lists the deploy setting' (@($cb3.deploy) -contains 'docker-compose.yml')
    function Invoke-Guard3($command) {
        Invoke-Py @((Join-Path $Hooks 'git_guard.py')) (@{ tool_name = 'Bash'; cwd = $repo3; session_id = 'kwgh-test'; tool_input = @{ command = $command } } | ConvertTo-Json -Compress)
    }
    Assert 'the guard still denies a direct git push in a shared dashboard repo' ((Invoke-Guard3 'git push origin main') -match '"deny"')
    Assert 'the guard denies a lease push in a shared dashboard repo' ((Invoke-Guard3 'git push --force-with-lease origin feat/fund-tester-list') -match '"deny"')
    Assert 'the guard lets a direct git commit through in a shared dashboard repo' (-not (Invoke-Guard3 'git commit -m x').Trim())
} finally { Remove-Item -LiteralPath $work3 -Recurse -Force -ErrorAction SilentlyContinue }
$help = Invoke-Py @((Join-Path $Scripts 'save_work.py'), 'upload', '--help')
Assert 'upload --help lists --intake' ($help -match '--intake')
Assert 'the shared repo self reviewer ships' (Test-Path (Join-Path $PluginDir 'agents/shared-repo-reviewer.md'))
# 적대 검토 지적 3: 셀프 리뷰어는 누적 차이뿐 아니라 올리지 않은 저장 내용마다 바뀐 내용도 읽어 중간에만 남은 값을 찾는다.
$reviewerText = Read-TextOrEmpty (Join-Path $PluginDir 'agents/shared-repo-reviewer.md')
Assert 'the shared repo self reviewer reads the history of every unpushed commit' ($reviewerText.Contains('git log -p'))

# 가드 판정을 코드 저장소 종류마다 확인한다(spec 2026-12-15 「이 문서의 코드 저장소 구분」의 다섯 종류와 origin 없는 기능 코드 저장소).
function New-GuardRepo([string]$Kind) {
    $dir = Join-Path ([IO.Path]::GetTempPath()) ("kwgh-guard-$Kind-" + [guid]::NewGuid().ToString('N').Substring(0, 8))
    New-Item -ItemType Directory -Path $dir | Out-Null
    $null = Invoke-Git $dir @('init', '-q', '-b', 'main')
    foreach ($kv in @(@('user.email', 't@example.com'), @('user.name', 't'), @('core.autocrlf', 'false'))) { $null = Invoke-Git $dir (@('config') + $kv) }
    $origin = @{
        'feature' = 'https://github.com/KiwoomAX/sample-feature.git'
        'shared' = 'https://github.com/KiwoomAX/sample-dashboard.git'
        'shared-old' = 'https://github.com/KiwoomAX/sample-dashboard.git'
        'tool' = 'https://github.com/KiwoomAX/kw-tool.git'
        'external' = 'https://github.com/someone/other.git'
    }[$Kind]
    if ($origin) { $null = Invoke-Git $dir @('remote', 'add', 'origin', $origin) }
    if ($Kind -like 'feature*') {
        [IO.File]::WriteAllText((Join-Path $dir '.kiwoom-feature'), "name=sample`ntitle=t`nissue=1`n")
        $null = Invoke-Git $dir @('add', '.kiwoom-feature')
        $null = Invoke-Git $dir @('commit', '-q', '-m', 'feature')
    }
    if ($Kind -eq 'shared') {
        foreach ($rel in @('src/frontend/src/features/fund/menu.ts', 'src/backend/features/fund/router.py')) {
            $path = Join-Path $dir $rel
            New-Item -ItemType Directory -Path (Split-Path -Parent $path) -Force | Out-Null
            [IO.File]::WriteAllText($path, "// $rel`n")
        }
        $null = Invoke-Git $dir @('add', '-A')
        $null = Invoke-Git $dir @('commit', '-q', '-m', 'dashboard')
    }
    if ($Kind -eq 'shared-old') { $null = Invoke-Git $dir @('commit', '-q', '--allow-empty', '-m', 'dashboard') }
    if ($Kind -like 'shared*') { $null = Invoke-Git $dir @('update-ref', 'refs/remotes/origin/main', 'HEAD') }
    if ($Kind -in 'tool', 'external') { $null = Invoke-Git $dir @('commit', '-q', '--allow-empty', '-m', 'tool') }
    # fetch 로 받아 온 GitHub 의 branch 다. 가드는 받아 오지 않은 이름의 삭제를 대상을 알 수 없다고 본다(최종 리뷰 지적 1).
    foreach ($b in 'feat/x', 'feat/a', 'feat/b', 'Main') { $null = Invoke-Git $dir @('update-ref', "refs/remotes/origin/$b", 'HEAD') }
    if ($Kind -in 'tool', 'feature', 'external') {
        $null = Invoke-Git $dir @('tag', 'v1')
        # feat/y 의 GitHub 끝에는 다른 이메일로 만든 commit 이 있다.
        $other = (Invoke-Git $dir @('-c', 'user.email=other@example.com', 'commit-tree', 'HEAD^{tree}', '-p', 'HEAD', '-m', 'other')).Trim()
        $null = Invoke-Git $dir @('update-ref', 'refs/remotes/origin/feat/y', $other)
    }
    return $dir
}
# 가드가 거부하면 그 이유를, 통과시키면 빈 문자열을 돌려준다. 한국어 이유는 \uXXXX 로 나오므로 JSON 을 풀어 읽는다.
function Invoke-GuardReason([string]$Cwd, [string]$Command) {
    $out = Invoke-Py @((Join-Path $Hooks 'git_guard.py')) (@{ tool_name = 'Bash'; cwd = $Cwd; session_id = 'kwgh-test'; tool_input = @{ command = $Command } } | ConvertTo-Json -Compress)
    if (-not $out.Trim()) { return '' }
    return [string](($out | ConvertFrom-Json).hookSpecificOutput.permissionDecisionReason)
}
# 가드의 rewrite 가 돌려주는 (고친 명령, 안내) 를 Command, Note 로 돌려준다. 고칠 것이 없으면 둘 다 $null 이다.
function Invoke-GuardRewrite([string]$Cwd, [string]$Command) {
    $code = 'import json, sys; sys.path.insert(0, sys.argv[1]); import git_guard; print(json.dumps(git_guard.rewrite(sys.argv[2], sys.argv[3])))'
    $out = Invoke-Py @('-c', $code, $Hooks, $Command, $Cwd)
    if (-not $out.Trim()) { return [pscustomobject]@{ Command = 'ERROR'; Note = 'ERROR' } }
    $r = $out | ConvertFrom-Json -NoEnumerate
    return [pscustomobject]@{ Command = $r[0]; Note = $r[1] }
}
# 훅에 Bash 도구 입력 전체(제한 시간, 백그라운드 실행, 설명)를 넣어 실행하고 hookSpecificOutput 을 돌려준다. 출력이 없으면 $null 이다.
function Invoke-GuardOutput([string]$Cwd, [string]$Command) {
    $toolInput = @{ command = $Command; timeout = 120000; run_in_background = $false; description = 'push the branch' }
    $out = Invoke-Py @((Join-Path $Hooks 'git_guard.py')) (@{ tool_name = 'Bash'; cwd = $Cwd; session_id = 'kwgh-test'; tool_input = $toolInput } | ConvertTo-Json -Compress)
    if (-not $out.Trim()) { return $null }
    return ($out | ConvertFrom-Json).hookSpecificOutput
}

Write-Host '--- guard: protected branches and branch deletion ---'
$guardRepos = @{}
try {
    foreach ($k in 'feature', 'feature-noorigin', 'shared', 'shared-old', 'tool', 'external') { $guardRepos[$k] = New-GuardRepo $k }
    foreach ($k in 'feature', 'feature-noorigin', 'shared', 'shared-old', 'tool') {
        $d = $guardRepos[$k]
        # 이름만 적은 삭제는 refs/heads/<이름> 으로 고친 명령을 안내하고, 고친 명령은 통과한다.
        foreach ($pair in @(@('git push origin --delete feat/x', 'git push origin --delete refs/heads/feat/x'), @('git push origin :feat/x', 'git push origin :refs/heads/feat/x'),
                            @('git push -d origin feat/x', 'git push -d origin refs/heads/feat/x'), @('git push origin --delete Main', 'git push origin --delete refs/heads/Main'))) {
            Assert "${k}: '$($pair[0])' is fixed to '$($pair[1])'" ((Invoke-GuardReason $d $pair[0]) -ceq ($GuardFixedText + $pair[1]))
            Assert "${k}: '$($pair[1])' passes" (-not (Invoke-GuardReason $d $pair[1]))
        }
        foreach ($p in 'main', 'master', 'release_AX', 'refs/heads/main', 'heads/release_AX', 'HEAD', 'refs/tags/v1', 'tags/v1') {
            Assert "${k}: refuse deleting $p" (Invoke-GuardReason $d "git push origin --delete $p")
        }
        Assert "${k}: refuse if any target is protected" (Invoke-GuardReason $d 'git push origin --delete feat/a main')
        Assert "${k}: refuse --mirror"     (Invoke-GuardReason $d 'git push --mirror origin')
        Assert "${k}: refuse --prune"      (Invoke-GuardReason $d 'git push --prune origin')
        Assert "${k}: refuse --no-verify"  (Invoke-GuardReason $d 'git push --no-verify origin feat/x')
        Assert "${k}: refuse --no-verify with --dry-run" (Invoke-GuardReason $d 'git push --dry-run --no-verify origin feat/x')
        Assert "${k}: refuse lease on release_AX" (Invoke-GuardReason $d 'git push --force-with-lease origin release_AX')
        Assert "${k}: refuse core.hooksPath" (Invoke-GuardReason $d 'git config core.hooksPath x')
        Assert "${k}: allow --dry-run push" (-not (Invoke-GuardReason $d 'git push --dry-run origin feat/x'))
    }
    foreach ($k in 'feature', 'shared', 'tool') {
        $d = $guardRepos[$k]; $r = (Invoke-Git $d @('remote', 'get-url', 'origin')) -replace '^https://github.com/', '' -replace '\.git$', ''
        Assert "${k}: refs delete API on a work branch" (-not (Invoke-GuardReason $d "gh api -X DELETE repos/$r/git/refs/heads/feat/x"))
        Assert "${k}: refuse refs delete API on release_AX" (Invoke-GuardReason $d "gh api -X DELETE repos/$r/git/refs/heads/release_AX")
    }
    foreach ($cmd in 'gh pr merge 1 -d', 'gh pr merge 1 -sd', 'gh pr merge 1 --delete-branch=true', 'gh pr close 1 --delete-branch', 'gh pr close 1 -d') {
        Assert "tool: refuse '$cmd'" (Invoke-GuardReason $guardRepos['tool'] $cmd)
    }
    Assert 'tool: refuse graphql deleteRef' (Invoke-GuardReason $guardRepos['tool'] "gh api graphql -f query='mutation{deleteRef(input:{refId:\`"x\`"}){clientMutationId}}'")
    Assert 'shared: mixed push with a delete is still a direct push' ((Invoke-GuardReason $guardRepos['shared'] 'git push origin feat/a :feat/b') -match 'saving-work')
    Assert 'external: lease push on main stays allowed' (-not (Invoke-GuardReason $guardRepos['external'] 'git push --force-with-lease origin main'))
    # 이름 안의 . 과 .. 는 다른 ref 를 가리킬 수 있어 대상을 알 수 없다고 본다(Task 1 리뷰 지적).
    foreach ($name in '../tags/v1', '../heads/main', './main') {
        Assert "tool: refuse refs delete API on $name" (Invoke-GuardReason $guardRepos['tool'] "gh api -X DELETE repos/KiwoomAX/kw-tool/git/refs/heads/$name")
        Assert "tool: refuse deleting $name" (Invoke-GuardReason $guardRepos['tool'] "git push origin --delete $name")
    }
    # git 은 긴 옵션의 줄임말을 받는다. 거부하는 옵션은 줄임말도 거부한다.
    foreach ($opt in '--de', '--del', '--dele', '--delet') {
        Assert "tool: refuse '$opt' on main" (Invoke-GuardReason $guardRepos['tool'] "git push $opt origin main")
    }
    Assert 'tool: --del on a work branch is a named delete' ((Invoke-GuardReason $guardRepos['tool'] 'git push --del origin feat/x') -ceq ($GuardFixedText + 'git push --del origin refs/heads/feat/x'))
    Assert 'tool: refuse --mir' (Invoke-GuardReason $guardRepos['tool'] 'git push --mir origin')
    Assert 'tool: refuse --pru' (Invoke-GuardReason $guardRepos['tool'] 'git push --pru origin')
    Assert 'tool: refuse --no-ver' (Invoke-GuardReason $guardRepos['tool'] 'git push --no-ver origin feat/x')
    Assert 'tool: refuse --no-ver with --dry-run' (Invoke-GuardReason $guardRepos['tool'] 'git push --dry-run --no-ver origin feat/x')
    Assert 'tool: refuse a short --force on a work branch' (Invoke-GuardReason $guardRepos['tool'] 'git push --forc origin feat/x')
    Assert 'tool: refuse a short --force-with-lease on main' (Invoke-GuardReason $guardRepos['tool'] 'git push --force-w origin main')
    Assert 'tool: an abbreviated --dry-run is not a dry run' (Invoke-GuardReason $guardRepos['tool'] 'git push --dry --mirror origin')
    # Bash 와 PowerShell 은 단어 첫 글자 # 부터 줄 끝까지를 주석으로 버린다. 주석 안의 글자를 옵션으로 읽지 않는다(최종 검토 Important 1).
    foreach ($cmd in 'git push --force origin main # not a --dry-run', 'git push origin --delete main # -n',
                     'git push origin --delete main # cleanup after --dry-run check') {
        Assert "tool: a comment does not hide '$cmd'" ((Invoke-GuardReason $guardRepos['tool'] $cmd) -match 'release_AX')
    }
    # 주석을 지운 읽기와 지우지 않은 읽기의 고친 명령이 다르면 고치지 않고 이유로 거부한다(재검토 지적 2026-12-16).
    Assert 'tool: a comment does not cancel --no-verify' ((Invoke-GuardReason $guardRepos['tool'] 'git push --no-verify origin feat/x # then --verify later') -match '--no-verify push')
    # 이스케이프한 따옴표·공백 뒤의 # 은 셸이 주석으로 읽지 않을 수 있다. 어느 쪽으로 읽어도 거부하면 거부한다.
    foreach ($cmd in 'gh pr merge 6 --subject "Merge \"feat #3\"" --delete-branch', 'git push -o "a\" # " --force origin main',
                     'git push -o "x \"y #z\"" --delete origin main', 'git push -o a\ #b --delete origin main') {
        Assert "tool: refuse escaped-quote comment '$cmd'" (Invoke-GuardReason $guardRepos['tool'] $cmd)
    }
    Assert 'tool: a plain comment still passes' (-not (Invoke-GuardReason $guardRepos['tool'] 'git push origin feat/x # note'))
    # 역슬래시·백틱이 든 push 와 검토 요청 병합은 셸이 어떻게 읽을지 알 수 없어 고치지 않고 거부한다(재검토 2 지적).
    foreach ($cmd in 'git push -o "a\" #" --force origin main # --dry-run', 'git push -o "a\" #" --delete origin main # -n',
                     'git push -o "a\" #" --mirror origin # --dry-run', 'git push -o "a\" #" --no-verify origin feat/x # --verify',
                     'git push -o a\ #b --delete origin main # --dry-run', 'git push -o "a\"b" --force origin main -o "c\"d"',
                     'git push -o "a`"b" --force origin main -o "c`"d"', 'git push origin -o "a\"b" +main -o "c\"d" feat/x') {
        Assert "tool: refuse escape characters '$cmd'" ((Invoke-GuardReason $guardRepos['tool'] $cmd) -match '역슬래시')
    }
    Assert 'tool: a Windows path outside push is not affected' (-not (Invoke-GuardReason $guardRepos['tool'] 'git add C:\tmp\a.txt'))
    Assert 'tool: a plain push is not affected' (-not (Invoke-GuardReason $guardRepos['tool'] 'git push origin feat/x'))
    Assert 'external: a push with escape characters is not affected' (-not (Invoke-GuardReason $guardRepos['external'] 'git push -o "a\"b" --force origin main -o "c\"d"'))
    Assert 'tool: # inside a word is not a comment' (-not (Invoke-GuardReason $guardRepos['tool'] 'git push origin feat#1'))
    Assert 'tool: words after feat#1 are still read' (Invoke-GuardReason $guardRepos['tool'] 'git push origin feat#1 --no-verify')
    Assert 'tool: # inside quotes is not a comment' (Invoke-GuardReason $guardRepos['tool'] "git push origin 'a #b' --no-verify")
    # 최종 검토 Minor: lease 옵션은 -- 앞에 넣는다. -d=false 는 그대로 두고, gh 가 읽지 못하는 값은 고치지 않는다.
    Assert 'tool: lease goes before --' ((Invoke-GuardReason $guardRepos['tool'] 'git push -f -- origin feat/x') -ceq ($GuardFixedText + 'git push --force-with-lease=refs/heads/feat/x -- origin feat/x:refs/heads/feat/x'))
    Assert 'tool: allow gh pr merge -d=false' (-not (Invoke-GuardReason $guardRepos['tool'] 'gh pr merge 6 -d=false'))
    Assert 'tool: -d=true is removed whole' ((Invoke-GuardReason $guardRepos['tool'] 'gh pr merge 6 -sd=true') -ceq ($GuardFixedText + 'gh pr merge 6 -s'))
    foreach ($c in 'gh pr merge 6 --delete-branch=yes', 'gh pr merge 6 -d=yes') {
        Assert "tool: '$c' is refused, not rewritten" ((Invoke-GuardReason $guardRepos['tool'] $c) -match 'refs/heads/<branch>')
    }
    Assert 'tool: a named lease does not check other targets' ((Invoke-GuardReason $guardRepos['tool'] 'git push --force-with-lease=refs/heads/feat/x origin feat/x:refs/heads/feat/x feat/z') -eq '')

    Write-Host '--- guard: pr merge and repo settings ---'
    $tool = $guardRepos['tool']; $feature = $guardRepos['feature']; $shared = $guardRepos['shared']; $external = $guardRepos['external']
    foreach ($k in 'tool', 'shared-old') {
        $d = $guardRepos[$k]; $r = (Invoke-Git $d @('remote', 'get-url', 'origin')) -replace '^https://github.com/', '' -replace '\.git$', ''
        foreach ($cmd in "gh pr merge 6 --merge", "gh pr merge 6 -R $r", "gh pr merge 6 -R https://github.com/$r.git", "gh pr merge 6 -R git@github.com:$r.git",
                         "gh pr merge https://github.com/$r/pull/6", "GH_REPO=$r gh pr merge 6", "gh api -X PUT repos/$r/pulls/6/merge", 'gh api -X PUT repos/{owner}/{repo}/pulls/6/merge') {
            Assert "${k}: allow '$cmd'" (-not (Invoke-GuardReason $d $cmd))
        }
    }
    foreach ($k in 'feature', 'feature-noorigin', 'shared') {
        Assert "${k}: gh pr merge points to pr-merge" ((Invoke-GuardReason $guardRepos[$k] 'gh pr merge 6') -match 'pr-merge')
        Assert "${k}: {owner} merge API points to pr-merge" ((Invoke-GuardReason $guardRepos[$k] 'gh api -X PUT repos/{owner}/{repo}/pulls/6/merge') -match 'pr-merge')
    }
    Assert 'tool: refuse -R another KiwoomAX repo'   (Invoke-GuardReason $tool 'gh pr merge 6 -R KiwoomAX/sample-feature')
    Assert 'tool: refuse GH_REPO another KiwoomAX repo' (Invoke-GuardReason $tool 'GH_REPO=KiwoomAX/other gh pr merge 6')
    Assert 'tool: refuse graphql mergePullRequest' (Invoke-GuardReason $tool "gh api graphql -f query='mutation{mergePullRequest(input:{pullRequestId:\`"x\`"}){clientMutationId}}'")
    Assert 'tool: cd into a feature folder then merge is refused' (Invoke-GuardReason $tool "cd '$feature' && gh pr merge 6")
    Assert 'non-repo folder: refuse gh pr merge' (Invoke-GuardReason $env:TEMP 'gh pr merge 6')
    Assert 'tool: allow merge API on an outside repo' (-not (Invoke-GuardReason $tool 'gh api -X PUT repos/someone/other/pulls/6/merge'))
    Assert 'feature: merges API still refused'  (Invoke-GuardReason $feature 'gh api -X POST repos/KiwoomAX/sample-feature/merges -f base=main -f head=x')
    Assert 'shared: contents API still refused' (Invoke-GuardReason $shared 'gh api -X PUT repos/KiwoomAX/sample-dashboard/contents/a.txt -f message=x')
    Assert 'external: allow deleting a personal repo' (-not (Invoke-GuardReason $external 'gh repo delete someone/other --yes'))
    Assert 'external: refuse deleting a KiwoomAX repo' ((Invoke-GuardReason $external 'gh repo delete KiwoomAX/x --yes') -match 'AX팀')
    Assert 'external: refuse GH_REPO KiwoomAX delete' (Invoke-GuardReason $external 'GH_REPO=KiwoomAX/kw-tool gh repo delete --yes')
    Assert 'tool: refuse bare gh repo delete'    (Invoke-GuardReason $tool 'gh repo delete --yes')
    foreach ($d in $tool, $external, $env:TEMP) {
        Assert "refuse visibility change in $d" ((Invoke-GuardReason $d 'gh repo edit --visibility public --accept-visibility-change-consequences') -match 'AX팀')
    }
    Assert 'refuse visibility via API (outside owner too)' (Invoke-GuardReason $external 'gh api -X PATCH repos/someone/other -F private=false')
    Assert 'refuse repo PATCH with --input'          (Invoke-GuardReason $tool 'gh api -X PATCH repos/KiwoomAX/kw-tool --input body.json')
    # 리뷰 항목: origin 을 다르게 적어도 -R 값과 검토 요청 주소의 여러 표기를 같은 코드 저장소로 본다.
    $null = Invoke-Git $tool @('remote', 'set-url', 'origin', 'git@github.com:KiwoomAX/kw-tool.git')
    try {
        foreach ($cmd in 'gh pr merge 6 -R KiwoomAX/kw-tool', 'gh pr merge 6 -R https://github.com/KiwoomAX/kw-tool.git', 'gh pr merge 6 --repo=kiwoomax/KW-TOOL',
                         'gh pr merge 6 -RKiwoomAX/kw-tool', 'gh pr merge 6 -R github.com/KiwoomAX/kw-tool', 'gh pr merge https://github.com/KiwoomAX/kw-tool/pull/6') {
            Assert "tool with ssh origin: allow '$cmd'" (-not (Invoke-GuardReason $tool $cmd))
        }
    } finally { $null = Invoke-Git $tool @('remote', 'set-url', 'origin', 'https://github.com/KiwoomAX/kw-tool.git') }
    Assert 'tool: refuse a PR address of another KiwoomAX repo' (Invoke-GuardReason $tool 'gh pr merge https://github.com/KiwoomAX/sample-feature/pull/6')
    Assert 'tool: refuse --repo= another KiwoomAX repo' (Invoke-GuardReason $tool 'gh pr merge 6 --repo=KiwoomAX/sample-feature')
    Assert 'tool: allow -R an outside repo' (-not (Invoke-GuardReason $tool 'gh pr merge 6 -R someone/other'))
    Assert 'tool: refuse an unreadable -R value' (Invoke-GuardReason $tool 'gh pr merge 6 -R $R')
    Assert 'tool: refuse a half placeholder merge API' (Invoke-GuardReason $tool 'gh api -X PUT repos/{owner}/sample-feature/pulls/6/merge')
    Assert 'feature: cd into the tool folder then merge is allowed' (-not (Invoke-GuardReason $feature "cd '$tool' && gh pr merge 6"))
    Assert 'external: refuse an unreadable delete target' (Invoke-GuardReason $external 'gh repo delete $R --yes')
    Assert 'external: refuse repo DELETE API on KiwoomAX' ((Invoke-GuardReason $external 'gh api -X DELETE repos/KiwoomAX/x') -match 'AX팀')
    Assert 'external: refuse --visibility=private' (Invoke-GuardReason $external 'gh repo edit --visibility=private')
    Assert 'external: refuse visibility API field' (Invoke-GuardReason $external 'gh api -X PATCH repos/someone/other --field=visibility=public')
    Assert 'external: allow a repo PATCH without visibility' (-not (Invoke-GuardReason $external 'gh api -X PATCH repos/someone/other -f description=x'))
    # graphql 로도 코드 저장소 삭제와 공개 설정 변경을 거부한다. graphql 은 소유자를 읽을 수 없어 폴더와 무관하게 본다.
    foreach ($d in $tool, $external) {
        Assert "refuse graphql deleteRepository in $d" ((Invoke-GuardReason $d "gh api graphql -f query='mutation{deleteRepository(input:{repositoryId:\`"x\`"}){clientMutationId}}'") -match 'AX팀')
        Assert "allow graphql viewer query in $d" (-not (Invoke-GuardReason $d "gh api graphql -f query='query { viewer { login } }'"))
    }
    Assert 'external: refuse graphql updateRepository visibility' ((Invoke-GuardReason $external "gh api graphql -f query='mutation{updateRepository(input:{repositoryId:\`"x\`",visibility:PUBLIC}){clientMutationId}}'") -match 'AX팀')
    Assert 'tool: allow graphql updateRepository description' (-not (Invoke-GuardReason $tool "gh api graphql -f query='mutation{updateRepository(input:{repositoryId:\`"x\`",description:\`"d\`"}){clientMutationId}}'"))
    # 파일로 준 graphql 본문은 내용을 볼 수 없어, 작업 폴더가 KiwoomAX 이거나 알 수 없을 때 거부한다.
    foreach ($cmd in 'gh api graphql --input q.json', 'gh api graphql -F query=@q.graphql', 'gh api graphql --field=query=@q.graphql') {
        Assert "tool: refuse '$cmd'" ((Invoke-GuardReason $tool $cmd) -match '파일에서 읽은')
        Assert "non-repo folder: refuse '$cmd'" ((Invoke-GuardReason $env:TEMP $cmd) -match '파일에서 읽은')
        Assert "feature-noorigin: refuse '$cmd'" ((Invoke-GuardReason $guardRepos['feature-noorigin'] $cmd) -match '파일에서 읽은')
        Assert "external: allow '$cmd'" (-not (Invoke-GuardReason $external $cmd))
    }
    Assert 'graphql file reason does not talk about repo deletion' (-not ((Invoke-GuardReason $tool 'gh api graphql --input q.json') -match '삭제|AX팀'))
    # 안내 문구와 문서
    $g = Read-TextOrEmpty (Join-Path $Hooks 'git_guard.py'); $h = Read-TextOrEmpty (Join-Path $PluginDir 'scripts/history_guard.py')
    Assert 'the guard docstring names release_AX as protected' ($g -match 'release_AX')
    Assert 'protected-branch reason names release_AX' ((Invoke-GuardReason $guardRepos['tool'] 'git push origin --delete main') -match 'release_AX')
    Assert 'unknown-target reason asks for a branch name' ((Invoke-GuardReason $guardRepos['tool'] 'git push origin --delete HEAD') -match 'branch 이름')
    Assert 'repo delete reason does not talk about branches' (-not ((Invoke-GuardReason $guardRepos['external'] 'gh repo delete KiwoomAX/x --yes') -match 'branch'))
    Assert 'force reason names release_AX' ((Invoke-GuardReason $guardRepos['tool'] 'git push --forc origin feat') -match 'release_AX')
    $m = [regex]::Match($h, 'PRE_PUSH_HISTORY_REASON = "([^"]+)"')
    Assert 'pre-push reason found and does not name master' ($m.Success -and -not $m.Groups[1].Value.Contains('master'))
    Assert 'AX team contact only in the allowed reasons' (-not ([regex]::Matches($g + $h, '"[^"]*AX팀에 문의[^"]*"') | Where-Object { $_.Value -notmatch 'main|release_AX|코드 저장소' }))
    # 경우마다 맞는 안내 문구가 나온다.
    $tl = $guardRepos['tool']
    foreach ($c in 'git push --mirror origin', 'git push --prune origin', 'git push --mir origin') {
        Assert "unknown-target reason for '$c'" ((Invoke-GuardReason $tl $c) -match 'branch 이름')
    }
    foreach ($pair in @(@('git push --no-verify origin feat/x', 'git push origin feat/x'), @('git push --dry-run --no-verify origin feat/x', 'git push --dry-run origin feat/x'),
                        @('git push --no-ver origin feat/x', 'git push origin feat/x'))) {
        Assert "no-verify is fixed for '$($pair[0])'" ((Invoke-GuardReason $tl $pair[0]) -ceq ($GuardFixedText + $pair[1]))
    }
    $r = Invoke-GuardReason $tl 'git push --no-verify --frob origin feat/x'
    Assert 'no-verify reason when the guard cannot fix it' ($r -match '--no-verify' -and $r -notmatch 'AX팀|release_AX')
    foreach ($c in 'git push --force --tags origin', 'git push --force origin HEAD~1:refs/tags/v1', 'gh api -X DELETE repos/KiwoomAX/kw-tool/git/refs/tags/v1', "gh api graphql -f query='mutation{deleteRef(input:{refId:\`"refs/tags/v1\`"}){clientMutationId}}'") {
        $r = Invoke-GuardReason $tl $c
        Assert "tag reason for '$c'" ($r -match '태그' -and $r -notmatch 'AX팀')
    }
    Assert 'protected ref API delete keeps release_AX reason' ((Invoke-GuardReason $tl 'gh api -X DELETE repos/KiwoomAX/kw-tool/git/refs/heads/main') -match 'release_AX')
    Assert 'unclassified graphql ref write keeps release_AX reason' ((Invoke-GuardReason $tl "gh api graphql -f query='mutation{updateRef(input:{refId:\`"x\`"}){clientMutationId}}'") -match 'release_AX')
    Assert 'force reason is polite style' ((Invoke-GuardReason $tl 'git push --forc origin feat') -match '습니다')
    Assert 'no stale pre-push main-only comment' (-not ($g -match 'pre-push 훅은 main 만'))
    Assert 'history_guard has no unused HISTORY_REASON' (-not ($h -match '(?m)^HISTORY_REASON'))
    Assert 'tool: allow graphql -f query=@ text (raw field is not a file)' (-not (Invoke-GuardReason $tool "gh api graphql -f query='@x query { viewer { login } }'"))

    Write-Host '--- guard: final review fixes ---'
    # 지적 1: 이름만 적은 삭제·lease push 는 GitHub 에 그 이름의 branch 가 없으면 같은 이름의 태그를 지운다.
    foreach ($k in 'tool', 'feature') {
        $d = $guardRepos[$k]
        # 이름만 적은 삭제는 refs/heads/<이름> 으로 고쳐 태그를 건드리지 않는다. lease push 는 같은 이름 태그가 있으면 거부한다.
        Assert "${k}: tag reason for short name lease push" ((Invoke-GuardReason $d 'git push --force-with-lease origin HEAD:v1') -match '태그')
        foreach ($pair in @(@('git push origin --delete v1', 'git push origin --delete refs/heads/v1'), @('git push origin :v1', 'git push origin :refs/heads/v1'),
                            @('git push -d origin v1', 'git push -d origin refs/heads/v1'), @('git push origin --delete v2', 'git push origin --delete refs/heads/v2'),
                            @('git push origin :v2', 'git push origin :refs/heads/v2'), @('git push --force-with-lease origin HEAD:v2', 'git push origin HEAD:refs/heads/v2'),
                            @('git push --force-with-lease origin feat/new', 'git push origin feat/new:refs/heads/feat/new'),
                            @('git push upstream --delete feat/x', 'git push upstream --delete refs/heads/feat/x'),
                            @('git push origin --delete feat/x feat/a', 'git push origin --delete refs/heads/feat/x refs/heads/feat/a'))) {
            Assert "${k}: '$($pair[0])' is fixed to '$($pair[1])'" ((Invoke-GuardReason $d $pair[0]) -ceq ($GuardFixedText + $pair[1]))
        }
        Assert "${k}: lease push over another person's commit refused" ((Invoke-GuardReason $d 'git push --force-with-lease origin HEAD:feat/y') -match '다른 사람')
    }
    foreach ($c in 'git push origin --delete v1', 'git push origin :v2', 'git push --force-with-lease origin HEAD:v2') {
        Assert "external: allow '$c'" (-not (Invoke-GuardReason $external $c))
    }
    # 지적 2: 값을 받는 옵션의 줄임말 뒤의 -n 은 dry-run 이 아니라 그 옵션의 값이다.
    foreach ($c in 'git push --rece -n origin --delete main', 'git push --e -n origin --delete main', 'git push --push-opt -n origin --delete release_AX',
                   'git push --rece -n --force origin HEAD:main', 'git push --pu -n origin --delete main', 'git push --rep -n origin --delete main',
                   'git push --recu -n origin --delete main', 'git push --xyz -n origin --delete main') {
        Assert "tool: refuse '$c'" ((Invoke-GuardReason $tool $c) -match 'release_AX')
    }
    Assert 'tool: --recurse-submodules value does not shift the remote' ((Invoke-GuardReason $tool 'git push --recurse-submodules no --force-with-lease origin HEAD:feat/y') -match '다른 사람')
    Assert 'tool: --recurse-submodules=no dry run stays allowed' (-not (Invoke-GuardReason $tool 'git push --recurse-submodules=no --dry-run origin --delete main'))
    # 지적 3: 이 폴더에서 판정할 수 없는 병합은 pr-merge 가 아니라 그 코드 저장소 폴더에서 병합하라고 안내한다.
    foreach ($pair in @(@($tool, 'gh pr merge 6 -R KiwoomAX/sample-feature'), @($env:TEMP, 'gh pr merge 6'), @($tool, 'gh pr merge 6 -R $R'),
                        @($tool, "gh api graphql -f query='mutation{mergePullRequest(input:{pullRequestId:\`"x\`"}){clientMutationId}}'"))) {
        $r = Invoke-GuardReason $pair[0] $pair[1]
        Assert "merge target reason for '$($pair[1])'" ($r -match '판정할 수 없' -and $r -match '습니다' -and $r -notmatch 'pr-merge')
    }
    Assert 'feature: merge reason is polite' ((Invoke-GuardReason $feature 'gh pr merge 6') -match 'pr-merge.*합니다')
    Assert 'feature: repo create reason is polite' ((Invoke-GuardReason $feature 'gh repo create x --push') -match '합니다')
    # 지적 6: core.hooksPath 와 refs API 의 거부 문구가 경우에 맞는다.
    foreach ($c in 'git config core.hooksPath x', 'git -c core.hooksPath=x push origin feat/x') {
        $r = Invoke-GuardReason $tool $c
        Assert "hooks path reason for '$c'" ($r -match 'core.hooksPath' -and $r -notmatch 'release_AX')
    }
    foreach ($c in 'gh api -X PATCH repos/KiwoomAX/kw-tool/git/refs/heads/feat/x -f sha=x', 'gh api -X POST repos/KiwoomAX/kw-tool/git/refs -f ref=refs/heads/x -f sha=y') {
        $r = Invoke-GuardReason $tool $c
        Assert "ref API reason for '$c'" ($r -match 'git push' -and $r -notmatch 'release_AX')
    }
    Assert 'feature: outside refs PATCH still refused' ((Invoke-GuardReason $feature 'gh api -X PATCH repos/someone/x/git/refs/heads/feat/x -f sha=x') -match 'git push')
    Assert 'external: outside refs PATCH allowed' (-not (Invoke-GuardReason $external 'gh api -X PATCH repos/someone/x/git/refs/heads/feat/x -f sha=x'))
    # 지적 7: --delete-branch=false 는 branch 를 지우지 않는다.
    foreach ($c in 'gh pr close 7 --delete-branch=false', 'gh pr merge 6 --delete-branch=false') {
        Assert "tool: allow '$c'" (-not (Invoke-GuardReason $tool $c))
    }
    foreach ($c in 'gh pr close 7 --delete-branch=1', 'gh pr close 7 --delete-branch=True') {
        Assert "tool: refuse '$c'" (Invoke-GuardReason $tool $c)
    }
    # 지적 4: pull-request.md 가 지금 pre-push 훅이 내는 문장을 그대로 적는다.
    $prDoc = Read-TextOrEmpty (Join-Path $PluginDir 'skills/saving-work/references/pull-request.md')
    $tagText = [regex]::Match($h, '(?m)^TAG_REASON = "([^"]+)"').Groups[1].Value
    Assert 'pull-request.md quotes the current pre-push texts' ($m.Success -and $tagText -and $prDoc.Contains($m.Groups[1].Value) -and $prDoc.Contains($tagText))
    Assert 'pull-request.md has no stale pre-push text' (-not $prDoc.Contains('이전 기록을 지우는 push'))
    Assert 'pull-request.md limits the gh pr merge note to this repo' ($prDoc -match '이 코드 저장소에서는 `gh pr merge`')

    Write-Host '--- guard: push normalization ---'
    # git push 는 git 이 옵션을 읽는 규칙 그대로 풀어 판정한다(spec 2026-12-15 「표기 통일」).
    foreach ($c in 'git push -vo -n origin --delete main', 'git push -n --no-dry-run origin --delete main', 'git push --push-option -n origin --delete main',
                   'git push --dry-run --no-dry-run origin :main', 'git push --dry-r --no-dry-run origin :main') {
        Assert "normalize: refuse '$c'" ((Invoke-GuardReason $tool $c) -match 'release_AX')
    }
    foreach ($c in 'git push -n origin --delete main', 'git push --no-dry-run --dry-run origin :main', 'git push -o -n -n origin --delete main',
                   'git push origin --delete refs/heads/feat/x', 'git push --no-verify --verify origin feat/x') {
        Assert "normalize: allow '$c'" (-not (Invoke-GuardReason $tool $c))
    }
    foreach ($c in 'git push origin --delete refs/heads/main', 'git push origin --delete refs/tags/v1', 'git push origin --delete heads/feat/x') {
        Assert "normalize: refuse '$c'" (Invoke-GuardReason $tool $c)
    }
    # Task 2 리뷰 Minor 4: refs/heads/ 대상 lease 는 태그를 확인하지 않고, 기댓값 lease 는 받아 온 branch 를 확인하고,
    # --no-force-with-lease 는 앞의 lease 를 취소한다.
    Assert 'normalize: lease on refs/heads/v1 skips the tag check' (-not (Invoke-GuardReason $tool 'git push --force-with-lease origin HEAD:refs/heads/v1'))
    Assert 'normalize: expect lease on an unfetched branch is refused' ((Invoke-GuardReason $tool 'git push --force-with-lease=refs/heads/feat/new:abc123 origin HEAD:refs/heads/feat/new') -match '확인할 수 없')
    $toolHead = (Invoke-Git $tool @('rev-parse', 'HEAD')).Trim()
    Assert 'normalize: expect lease on a fetched branch is allowed' (-not (Invoke-GuardReason $tool "git push --force-with-lease=refs/heads/feat/x:$toolHead origin HEAD:refs/heads/feat/x"))
    Assert 'normalize: --no-force-with-lease cancels the lease' (-not (Invoke-GuardReason $tool 'git push --force-with-lease --no-force-with-lease origin HEAD:main'))
    Assert 'normalize: a later lease wins over --no-force-with-lease' ((Invoke-GuardReason $tool 'git push --no-force-with-lease --force-with-lease origin HEAD:main') -match 'release_AX')
    # Task 2 리뷰 Minor 3: 겹치는 줄임말에 강제 push 종류가 있으면 강제 push 로 읽는다.
    Assert 'normalize: ambiguous --force- is read as a force push' ((Invoke-GuardReason $tool 'git push --force- origin feat/x') -match 'force-with-lease')

    Write-Host '--- guard: rewrite ---'
    # spec 2026-12-15 「고쳐서 실행」 표대로 고친 명령을 만든다. 도구 코드 저장소에는 받아 온 feat/x 가 있고 feat/new 는 없다.
    $leaseX = 'git push --force-with-lease=refs/heads/feat/x origin feat/x:refs/heads/feat/x'
    $fixed = [ordered]@{
        'git push origin --delete feat/x' = 'git push origin --delete refs/heads/feat/x'
        'git push origin :feat/x' = 'git push origin :refs/heads/feat/x'
        'git push -f origin feat/x' = $leaseX
        'git push origin +feat/x' = $leaseX
        'git push --force origin feat/x' = $leaseX
        'git push --force-with-lease origin feat/x' = $leaseX
        'git push -f origin feat/new' = 'git push origin feat/new:refs/heads/feat/new'
        'git push --force-with-lease origin feat/new' = 'git push origin feat/new:refs/heads/feat/new'
        'git push --no-verify origin feat/x' = 'git push origin feat/x'
        "GIT_SSH_COMMAND='ssh -i k' git push -f origin feat/x" = "GIT_SSH_COMMAND='ssh -i k' $leaseX"
        'git push origin --delete feat/new' = 'git push origin --delete refs/heads/feat/new'
        'git push -d origin feat/x' = 'git push -d origin refs/heads/feat/x'
        # + 가 없는 대상은 원래 덮어쓰지 않으므로 받아 온 branch 라도 lease 를 붙이지 않는다(Task 3 리뷰 Important).
        'git push origin +feat/x feat/a' = 'git push --force-with-lease=refs/heads/feat/x origin feat/x:refs/heads/feat/x feat/a'
        'git push -fu origin feat/x' ='git push -u --force-with-lease=refs/heads/feat/x origin feat/x:refs/heads/feat/x'
        'gh pr merge 6 -sd' = 'gh pr merge 6 -s'
        'gh pr merge 6 -d' = 'gh pr merge 6'
        'gh pr merge 6 --delete-branch' = 'gh pr merge 6'
        'gh pr merge 6 --delete-branch=true' = 'gh pr merge 6'
        'gh pr close 6 --delete-branch' = 'gh pr close 6'
    }
    foreach ($c in $fixed.Keys) {
        $r = Invoke-GuardRewrite $tool $c
        Assert "rewrite: '$c' becomes '$($fixed[$c])'" ($r.Command -ceq $fixed[$c] -and $null -eq $r.Note)
        # 고친 명령을 다시 판정하면 통과하고, 다시 고칠 것이 없다(반복 없음).
        Assert "rewrite: the fixed '$($fixed[$c])' passes the guard" (-not (Invoke-GuardReason $tool $fixed[$c]))
        $again = Invoke-GuardRewrite $tool $fixed[$c]
        Assert "rewrite: the fixed '$($fixed[$c])' needs no more fixing" ($null -eq $again.Command -and $null -eq $again.Note)
    }
    foreach ($pair in @(@($tool, 'gh pr merge 6 --delete-branch=false'), @($tool, 'git push -f origin main'), @($external, 'git push -f origin feat/x'),
                        @($tool, 'git push --force-with-lease=feat/new:abc123 origin feat/new'))) {
        $r = Invoke-GuardRewrite $pair[0] $pair[1]
        Assert "rewrite: leave '$($pair[1])' in $(Split-Path -Leaf $pair[0])" ($null -eq $r.Command -and $null -eq $r.Note)
    }
    Assert 'rewrite: protected branch force push stays refused' ((Invoke-GuardReason $tool 'git push -f origin main') -match 'release_AX')
    Assert 'rewrite: expect lease on an unfetched branch stays refused' (Invoke-GuardReason $tool 'git push --force-with-lease=feat/new:abc123 origin feat/new')
    $r = Invoke-GuardRewrite $tool 'git status && git push -f origin feat/x'
    Assert 'rewrite: a chained command is not rewritten but the note has the fixed push' ($null -eq $r.Command -and [string]$r.Note -and $r.Note.Contains($leaseX))
    $r = Invoke-GuardRewrite $tool 'git push -f origin $(git branch --show-current)'
    Assert 'rewrite: a substitution is not rewritten but gets a note' ($null -eq $r.Command -and [string]$r.Note -and $r.Note.Contains('--force-with-lease'))
    $r = Invoke-GuardRewrite $tool 'git push -f origin HEAD:feat/y'
    Assert 'rewrite: a lease rewrite over another person''s commit returns that reason' ($null -eq $r.Command -and $r.Note -match '다른 사람')
    # 여섯 가지 코드 저장소에서 강제 push 와 --no-verify 를 고친 결과
    $expectByKind = @{
        'feature' = @($leaseX, 'git push origin feat/x'); 'shared-old' = @($leaseX, 'git push origin feat/x'); 'tool' = @($leaseX, 'git push origin feat/x')
        'feature-noorigin' = @('git push origin feat/x:refs/heads/feat/x', 'git push origin feat/x')
    }
    foreach ($k in 'feature', 'feature-noorigin', 'shared', 'shared-old', 'tool', 'external') {
        $rf = Invoke-GuardRewrite $guardRepos[$k] 'git push -f origin feat/x'
        $rn = Invoke-GuardRewrite $guardRepos[$k] 'git push --no-verify origin feat/x'
        if ($expectByKind.ContainsKey($k)) {
            Assert "rewrite ${k}: force push" ($rf.Command -ceq $expectByKind[$k][0] -and $null -eq $rf.Note)
            Assert "rewrite ${k}: --no-verify" ($rn.Command -ceq $expectByKind[$k][1] -and $null -eq $rn.Note)
        } elseif ($k -eq 'shared') {
            Assert 'rewrite shared: force push is refused as a direct push' ($null -eq $rf.Command -and $rf.Note -match 'saving-work')
            Assert 'rewrite shared: --no-verify is refused as a direct push' ($null -eq $rn.Command -and $rn.Note -match 'saving-work')
        } else {
            Assert 'rewrite external: force push is left alone' ($null -eq $rf.Command -and $null -eq $rf.Note)
            Assert 'rewrite external: --no-verify is left alone' ($null -eq $rn.Command -and $null -eq $rn.Note)
        }
    }
    Assert 'rewrite feature: gh pr merge -d is refused for pr-merge' ((Invoke-GuardRewrite $feature 'gh pr merge 6 -d').Note -match 'pr-merge')

    Write-Host '--- guard: hook output ---'
    # Task 1 결론(방식 B): 고친 명령은 거부하면서 안내 문구에 적는다. allow·ask 결정과 updatedInput 은 내지 않는다.
    foreach ($c in 'git push -f origin feat/x', 'git push origin --delete feat/x', 'git push --no-verify origin feat/x', 'gh pr merge 6 -d', 'git push --force-with-lease origin feat/x') {
        $o = Invoke-GuardOutput $tool $c
        Assert "output: '$c' is refused with the fixed command" ($o -and $o.permissionDecision -eq 'deny' -and $o.permissionDecisionReason -ceq ($GuardFixedText + $fixed[$c]))
        Assert "output: '$c' has no updatedInput" ($o -and -not ($o.PSObject.Properties.Name -contains 'updatedInput'))
    }
    $o = Invoke-GuardOutput $tool 'git status && git push -f origin feat/x'
    Assert 'output: a chained command is refused with the fix note' ($o -and $o.permissionDecision -eq 'deny' -and $o.permissionDecisionReason.StartsWith('이 명령은 고쳐 실행하지 못했습니다') -and $o.permissionDecisionReason.Contains($leaseX))
    $o = Invoke-GuardOutput $tool 'git push --force --tags origin'
    Assert 'output: a tag push that cannot be fixed keeps the tag reason' ($o -and $o.permissionDecisionReason -match '태그')
    Assert 'output: an outside repo force push is left alone' ($null -eq (Invoke-GuardOutput $external 'git push -f origin feat/x'))
    Assert 'output: the fixed command itself passes' ($null -eq (Invoke-GuardOutput $tool $leaseX))
    # rewrite 안에서 판단하지 못한 예외도 거부로 바뀐다.
    $raise = 'import sys; sys.path.insert(0, sys.argv[1]); import git_guard' + "`n" +
             'def fail(*a): raise RuntimeError("show-ref")' + "`n" + 'git_guard._ref_exists = fail; git_guard.main()'
    $out = Invoke-Py @('-c', $raise, $Hooks) (@{ tool_name = 'Bash'; cwd = $tool; session_id = 'kwgh-test'; tool_input = @{ command = 'git push -f origin feat/x' } } | ConvertTo-Json -Compress)
    $o = if ($out.Trim()) { ($out | ConvertFrom-Json).hookSpecificOutput } else { $null }
    Assert 'output: an error inside rewrite becomes a refusal' ($o -and $o.permissionDecision -eq 'deny' -and $o.permissionDecisionReason -match '판단하지 못해')
    # 거부 안내는 준비 작업이나 명령을 다시 쓰라는 요구를 넣지 않는다(spec 「거부 안내」).
    $reasons = Invoke-Py @('-c', 'import json, sys; sys.path.insert(0, sys.argv[1]); import git_guard as g; print(json.dumps([v for k, v in vars(g).items() if k.endswith("_REASON")]))', $Hooks) | ConvertFrom-Json
    Assert 'output: the guard has reason texts to check' ($reasons.Count -ge 10)
    foreach ($word in 'git fetch', '다시 올려', '직접 적어') {
        Assert "output: no reason text asks for '$word'" (-not ($reasons | Where-Object { $_.Contains($word) }))
    }
} finally {
    foreach ($d in $guardRepos.Values) { Remove-Item -LiteralPath $d -Recurse -Force -ErrorAction SilentlyContinue }
}

Write-Host '--- pre-push hook ---'
# 임시 bare 원격과 clone 을 만들고 훅을 설치한다. 원격에는 main, master, release_AX, feat/x, feat/y 와 태그 v1 이 있고,
# feat/y 끝에는 다른 이메일로 만든 commit 이 하나 더 있다.
function New-PrePushRepo {
    $root = Join-Path ([IO.Path]::GetTempPath()) ("kwgh-prepush-" + [guid]::NewGuid().ToString('N').Substring(0, 8))
    $remote = Join-Path $root 'remote.git'; $seed = Join-Path $root 'seed'; $clone = Join-Path $root 'clone'
    New-Item -ItemType Directory -Path $root, $seed | Out-Null
    $null = Invoke-Git $root @('init', '-q', '--bare', '-b', 'main', $remote)
    $null = Invoke-Git $seed @('init', '-q', '-b', 'main')
    foreach ($kv in @(@('user.email', 't@example.com'), @('user.name', 't'), @('core.autocrlf', 'false'))) { $null = Invoke-Git $seed (@('config') + $kv) }
    $null = Invoke-Git $seed @('commit', '-q', '--allow-empty', '-m', 'one')
    $null = Invoke-Git $seed @('commit', '-q', '--allow-empty', '-m', 'two')
    foreach ($b in 'master', 'release_AX', 'feat/x', 'feat/y', 'keep') { $null = Invoke-Git $seed @('branch', $b) }
    $null = Invoke-Git $seed @('tag', 'v1')
    $null = Invoke-Git $seed @('switch', '-q', 'feat/y')
    $null = Invoke-Git $seed @('-c', 'user.email=other@example.com', 'commit', '-q', '--allow-empty', '-m', 'by another person')
    $null = Invoke-Git $seed @('push', '-q', $remote, 'main', 'master', 'release_AX', 'feat/x', 'feat/y', 'keep', 'v1')
    $null = Invoke-Git $root @('clone', '-q', $remote, $clone)
    # bare 원격은 HEAD 가 가리키는 branch 의 삭제를 스스로 거부한다. 훅이 거부하는지 보려고 HEAD 를 keep 으로 옮긴다(최종 리뷰 지적 5).
    $null = Invoke-Git $remote @('symbolic-ref', 'HEAD', 'refs/heads/keep')
    foreach ($kv in @(@('user.email', 't@example.com'), @('user.name', 't'), @('core.autocrlf', 'false'))) { $null = Invoke-Git $clone (@('config') + $kv) }
    $null = Invoke-Py @('-c', "import sys; sys.path.insert(0, r'$Scripts'); import history_guard; history_guard.install(r'$clone')")
    return @{ Root = $root; Remote = $remote; Repo = $clone }
}
$pp = $null
try {
    $pp = New-PrePushRepo
    Assert 'pre-push: the hook is installed' ((Read-TextOrEmpty (Join-Path $pp.Repo '.git/hooks/pre-push')).Contains('kw-github pre-push'))
    function Test-Push([string[]]$a) { git -C $pp.Repo push @a 2>&1 | Out-Null; return $LASTEXITCODE -eq 0 }
    # 거부되면 훅이 낸 문장(표준 오류)을, 통과하면 빈 문자열을 돌려준다. 훅은 UTF-8 로 쓴다.
    function Get-PushRefusal([string[]]$a) {
        $psi = [Diagnostics.ProcessStartInfo]::new('git')
        foreach ($x in @('-C', $pp.Repo, 'push') + $a) { $psi.ArgumentList.Add($x) }
        $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
        $psi.StandardErrorEncoding = [Text.Encoding]::UTF8
        $p = [Diagnostics.Process]::Start($psi)
        $null = $p.StandardOutput.ReadToEnd(); $err = $p.StandardError.ReadToEnd(); $p.WaitForExit()
        if ($p.ExitCode -eq 0) { return '' }
        return $err
    }
    $hg = Read-TextOrEmpty (Join-Path $PluginDir 'scripts/history_guard.py')
    $ppHistory = [regex]::Match($hg, '(?m)^PRE_PUSH_HISTORY_REASON = "([^"]+)"').Groups[1].Value
    $ppTag = [regex]::Match($hg, '(?m)^TAG_REASON = "([^"]+)"').Groups[1].Value
    $ppOthers = [regex]::Match($hg, '(?m)^OTHERS_REASON = "([^"]+)"').Groups[1].Value
    Assert 'pre-push: reason texts found' ($ppHistory -and $ppTag -and $ppOthers)
    foreach ($case in @(@('refuse deleting main', $ppHistory, @('origin', '--delete', 'main')),
                        @('refuse deleting release_AX', $ppHistory, @('origin', '--delete', 'release_AX')),
                        @('refuse deleting a tag', $ppTag, @('origin', '--delete', 'refs/tags/v1')),
                        @('refuse deleting a tag by short name', $ppTag, @('origin', '--delete', 'v1')),
                        @('refuse overwriting a tag', $ppTag, @('--force', 'origin', 'HEAD~1:refs/tags/v1')),
                        @('refuse overwriting main', $ppHistory, @('--force', 'origin', 'HEAD~1:main')),
                        @('refuse overwriting release_AX', $ppHistory, @('--force', 'origin', 'HEAD~1:release_AX')),
                        @('refuse overwriting another person''s commit', $ppOthers, @('--force', 'origin', 'main:feat/y')))) {
        Assert "pre-push: $($case[0])" ((Get-PushRefusal $case[2]).Contains($case[1]))
    }
    Assert 'pre-push: delete a work branch'   (Test-Push @('origin', '--delete', 'feat/x'))
    Invoke-Py @('-c', "import sys; sys.path.insert(0, r'$Scripts'); import main_branch; main_branch._delete_old(r'$($pp.Repo)', 'master', None)") | Out-Null
    Assert 'pre-push: save script deletes remote master' (-not (Invoke-Git $pp.Remote @('branch', '--list', 'master')).Trim())
    Assert 'no branch-delete environment variable left' (-not (Select-String -Path (Join-Path $PluginDir 'scripts/*.py') -Pattern 'KW_GITHUB_BRANCH_DELETE|DELETE_ENV'))
} finally {
    if ($pp) { Remove-Item -LiteralPath $pp.Root -Recurse -Force -ErrorAction SilentlyContinue }
}

Write-Host '--- review page ---'
# review-page 는 올릴 commit 마다 쉬운 문장을 받아 검토 화면을 코드 저장소 밖에 만든다(spec 2026-12-01).
$work6   = Join-Path ([IO.Path]::GetTempPath()) ("kwgh-rp-" + [guid]::NewGuid().ToString('N').Substring(0, 8))
$repo6   = Join-Path $work6 ("kwgh-한글 폴더-" + [guid]::NewGuid().ToString('N').Substring(0, 8))
$views6  = Join-Path $work6 'views'
$input6  = Join-Path $work6 'input.json'
New-Item -ItemType Directory -Path $repo6, $views6 | Out-Null
function Write-ReviewInput($path, $changes, $runs = @(), $compare = $null) {
    $data = @{ summary = @('화면과 표를 만들었습니다.', '올려도 되는 상태입니다.'); changes = $changes; checks = @();
               unchecked = @(); runs = $runs; notice = $null }
    if ($compare) { $data.compare = $compare }
    [IO.File]::WriteAllText($path, ($data | ConvertTo-Json -Depth 6), [Text.UTF8Encoding]::new($false))
}
function Invoke-ReviewPage([string]$Dir, [string[]]$Extra) {
    return Invoke-Py (@((Join-Path $Scripts 'save_work.py'), 'review-page', '--repo', $Dir, '--input', $input6, '--no-open') + $Extra)
}
try {
    $null = Invoke-Git $repo6 @('init', '-q', '-b', 'main')
    foreach ($kv in @(@('user.email', 't@example.com'), @('user.name', 't'), @('core.autocrlf', 'false'))) { $null = Invoke-Git $repo6 (@('config') + $kv) }
    [IO.File]::WriteAllText((Join-Path $repo6 '.kiwoom-feature'), "name=kwgh-rp`ntitle=시험`n")
    [IO.File]::WriteAllText((Join-Path $repo6 'a.py'), "x = 1`n")
    $env:GIT_AUTHOR_DATE = $env:GIT_COMMITTER_DATE = '2026-12-01T10:05:00+09:00'
    $null = Invoke-Git $repo6 @('add', '-A'); $null = Invoke-Git $repo6 @('commit', '-q', '-m', '화면 추가')
    [IO.File]::WriteAllText((Join-Path $repo6 'b.py'), "y = 1`n")
    $env:GIT_AUTHOR_DATE = $env:GIT_COMMITTER_DATE = '2026-12-01T10:06:00+09:00'
    $null = Invoke-Git $repo6 @('add', '-A'); $null = Invoke-Git $repo6 @('commit', '-q', '-m', '표 추가')
    Remove-Item Env:GIT_AUTHOR_DATE, Env:GIT_COMMITTER_DATE
    $sha1 = (Invoke-Git $repo6 @('rev-parse', 'HEAD~1')).Trim()
    $sha2 = (Invoke-Git $repo6 @('rev-parse', 'HEAD')).Trim()
    $record6 = Join-Path $repo6 '.git/kw-review.json'

    Write-ReviewInput $input6 @{ ($sha1.Substring(0, 7)) = '화면을 새로 만들었습니다.' }
    $miss = Invoke-ReviewPage $repo6 @('--reviews-dir', $views6) | ConvertFrom-Json
    Assert 'review-page names the commit that has no sentence' ($miss.status -eq 'missing-changes' -and (@($miss.missing) -join ',') -eq $sha2.Substring(0, 7))
    Assert 'review-page makes no page and no record when a sentence is missing' (
        -not (Get-ChildItem -LiteralPath $views6 -Filter *.html) -and -not (Test-Path -LiteralPath $record6))

    $old = Join-Path $views6 'old.html'; $recent = Join-Path $views6 'recent.html'
    foreach ($f in @($old, $recent)) { [IO.File]::WriteAllText($f, 'x') }
    (Get-Item -LiteralPath $old).LastWriteTime = (Get-Date).AddDays(-31)
    (Get-Item -LiteralPath $recent).LastWriteTime = (Get-Date).AddDays(-1)
    $runs = @(@{ text = '화면을 열어 보았습니다.'; image = (Join-Path $work6 'none.png'); table = @{ columns = @('이름', '값'); rows = @(, @('가', '1')) }; omitted = $null })
    Write-ReviewInput $input6 ([ordered]@{ $sha2 = '표를 추가했습니다.'; ($sha1.Substring(0, 9)) = '화면을 새로 만들었습니다.' }) $runs @{ after = @{ none = '화면이 없는 기능입니다.' } }
    $raw = Invoke-ReviewPage $repo6 @('--reviews-dir', $views6)
    $made = $raw | ConvertFrom-Json
    Assert 'review-page prints ASCII JSON' ($raw.Trim() -and ($raw -cmatch '^[\x00-\x7F]*$'))
    Assert 'review-page creates the page' ($made.status -eq 'created' -and (Test-Path -LiteralPath $made.path))
    $page = if ($made.path) { Read-TextOrEmpty $made.path } else { "" }
    $i1 = $page.IndexOf('화면을 새로 만들었습니다.'); $i2 = $page.IndexOf('표를 추가했습니다.')
    Assert 'the page lists the sentences in save order' ($i1 -ge 0 -and $i2 -gt $i1)
    Assert 'the page has no git words' (-not ($page -imatch 'commit|branch|merge'))
    Assert 'a missing image does not stop the page' ($page.Contains('이미지를 찾지 못했습니다'))
    Assert 'a first upload is noted on the page' ($made.first_push -eq $true -and $page.Contains('회사 GitHub 에 처음 올리는 작업입니다.'))
    # 사용자 결정 2026-12-02: 처음 올리면 이전이 없으므로 Claude 가 이유를 적지 않아도 그 이유를 보인다.
    Assert 'a first upload shows why there is no before side' (
        $page.Contains('아직 이전 화면이 없습니다.') -and $page.Contains('회사 GitHub 에 처음 올리는 작업이라 이전 상태가 없습니다.'))
    $rec = Read-JsonOrNull $record6
    Assert 'the record keeps both commits of the current branch' ((@($rec.main.commits) -join ',') -eq "$sha1,$sha2")
    Assert 'reviewed is a 12 character value that matches the record' ($made.reviewed.Length -eq 12 -and $rec.main.token -eq $made.reviewed)
    Assert 'pages older than 30 days are deleted and newer ones stay' (-not (Test-Path -LiteralPath $old) -and (Test-Path -LiteralPath $recent))

    $local = Join-Path $work6 'local'
    $savedLocal = $env:LOCALAPPDATA
    try {
        $env:LOCALAPPDATA = $local
        $def = Invoke-ReviewPage $repo6 @() | ConvertFrom-Json
    } finally { $env:LOCALAPPDATA = $savedLocal }
    $expected = (Join-Path $local 'kw-github\reviews') + '\'
    Assert 'the page is saved under LOCALAPPDATA\kw-github\reviews outside the repo' (
        $def.status -eq 'created' -and $def.path.StartsWith($expected) -and -not $def.path.StartsWith($repo6) -and (Test-Path -LiteralPath $def.path))

    # 공유 저장소에서는 --feature 로 고른 기능의 작업만 화면에 나오고, 기록은 기능마다 따로 남는다.
    $repo7   = Join-Path $work6 'dash'
    $remote7 = Join-Path $work6 'dash.git'
    New-Item -ItemType Directory -Path $repo7 | Out-Null
    $null = Invoke-Git $work6 @('init', '-q', '--bare', '-b', 'main', $remote7)
    $null = Invoke-Git $repo7 @('init', '-q', '-b', 'main')
    foreach ($kv in @(@('user.email', 't@example.com'), @('user.name', 't'), @('core.autocrlf', 'false'))) { $null = Invoke-Git $repo7 (@('config') + $kv) }
    $url7 = 'https://github.com/KiwoomAX/sample-dashboard.git'
    $null = Invoke-Git $repo7 @('remote', 'add', 'origin', $url7)
    $null = Invoke-Git $repo7 @('config', "url.$($remote7.Replace('\', '/')).insteadOf", $url7)
    foreach ($rel in @('src/frontend/src/features/fund/menu.ts', 'src/backend/features/fund/router.py', 'src/frontend/src/routes.tsx')) {
        $path = Join-Path $repo7 $rel
        New-Item -ItemType Directory -Path (Split-Path -Parent $path) -Force | Out-Null
        [IO.File]::WriteAllText($path, "// $rel`n")
    }
    $null = Invoke-Git $repo7 @('add', '-A'); $null = Invoke-Git $repo7 @('commit', '-q', '-m', 'dashboard start')
    $null = Invoke-Git $repo7 @('push', '-q', '-u', 'origin', 'main')
    $null = Invoke-SaveWork $remote7 @('switch-feature', '--repo', $repo7, '--feature', 'fund', '--summary', 'list')
    [IO.File]::AppendAllText((Join-Path $repo7 'src/frontend/src/features/fund/menu.ts'), "// fund change`n")
    $null = Invoke-Git $repo7 @('add', '-A'); $null = Invoke-Git $repo7 @('commit', '-q', '-m', 'fund work')
    $fundSha = (Invoke-Git $repo7 @('rev-parse', 'HEAD')).Trim()
    $null = Invoke-SaveWork $remote7 @('switch-feature', '--repo', $repo7, '--feature', 'chart', '--summary', 'line')
    $chartFile = Join-Path $repo7 'src/frontend/src/features/chart/menu.ts'
    New-Item -ItemType Directory -Path (Split-Path -Parent $chartFile) -Force | Out-Null
    [IO.File]::WriteAllText($chartFile, "// chart`n")
    $null = Invoke-Git $repo7 @('add', '-A'); $null = Invoke-Git $repo7 @('commit', '-q', '-m', 'chart work')
    $chartSha = (Invoke-Git $repo7 @('rev-parse', 'HEAD')).Trim()
    $fundBranch = 'feat/fund-tester-list'
    Write-ReviewInput $input6 @{ $fundSha = '펀드 메뉴를 고쳤습니다.'; $chartSha = '차트 메뉴를 만들었습니다.' }
    $fund = Invoke-ReviewPage $repo7 @('--feature', 'fund', '--reviews-dir', $views6) | ConvertFrom-Json
    $fundPage = if ($fund.path) { Read-TextOrEmpty $fund.path } else { "" }
    Assert 'review-page --feature shows only that feature in a shared repo' (
        $fund.status -eq 'created' -and $fundPage.Contains('펀드 메뉴를 고쳤습니다.') -and -not $fundPage.Contains('차트 메뉴를 만들었습니다.'))
    $rec7 = Read-JsonOrNull (Join-Path $repo7 '.git/kw-review.json')
    Assert 'the record entry is named after the feature work branch' ((@($rec7.PSObject.Properties.Name) -join ',') -eq $fundBranch)
    $chart = Invoke-ReviewPage $repo7 @('--feature', 'chart', '--reviews-dir', $views6) | ConvertFrom-Json
    $rec7 = Read-JsonOrNull (Join-Path $repo7 '.git/kw-review.json')
    Assert 'a page for another feature keeps the first record' (
        $chart.status -eq 'created' -and @($rec7.PSObject.Properties.Name) -contains $fundBranch -and @($rec7.PSObject.Properties.Name).Count -eq 2)

    # 재검토 지적: 그 기능의 설명 문서(docs/<기능>.pdf·docx)는 크기 상한 안이면 upload 가 올리므로 「올리면 안 되는 파일」이 아니다.
    $null = Invoke-Git $repo7 @('switch', '-q', $fundBranch)
    New-Item -ItemType Directory -Path (Join-Path $repo7 'docs') -Force | Out-Null
    [IO.File]::WriteAllBytes((Join-Path $repo7 'docs/fund.pdf'), [byte[]](37, 80, 68, 70, 0, 1))
    [IO.File]::WriteAllBytes((Join-Path $repo7 'docs/chart.pdf'), [byte[]](37, 80, 68, 70, 0, 2))
    $bigDoc = [IO.File]::Create((Join-Path $repo7 'docs/fund.docx')); $bigDoc.SetLength(10MB + 1); $bigDoc.Close()
    $null = Invoke-Git $repo7 @('add', '-A'); $null = Invoke-Git $repo7 @('commit', '-q', '-m', 'docs')
    $docSha = (Invoke-Git $repo7 @('rev-parse', 'HEAD')).Trim()
    Write-ReviewInput $input6 @{ $fundSha = '펀드 메뉴를 고쳤습니다.'; $docSha = '설명 문서를 넣었습니다.' }
    $docs = Invoke-ReviewPage $repo7 @('--feature', 'fund', '--reviews-dir', $views6) | ConvertFrom-Json
    $docsPage = if ($docs.path) { Read-TextOrEmpty $docs.path } else { '' }
    $blockedRow = if ($docsPage -match '(?s)id="checks".*?<dt>올리면 안 되는 파일</dt><dd>(.*?)</dd>') { $Matches[1] } else { '' }
    Assert 'the feature description document under the size cap is not shown as a file not to upload' (
        $docs.status -eq 'created' -and -not $blockedRow.Contains('docs/fund.pdf') -and (@($docs.blocked) -notcontains 'docs/fund.pdf'))
    Assert 'another feature document and an oversized document are shown as files not to upload' (
        $blockedRow.Contains('docs/chart.pdf') -and $blockedRow.Contains('docs/fund.docx'))

    # 두 번째 안(plan 2026-12-02 Task 8): 「프로그램이 확인」 값은 저장 스크립트가 직접 계산하고, Claude 문장에는 붙이지 않는다.
    $repoV   = Join-Path $work6 'v2'
    $remoteV = Join-Path $work6 'v2.git'
    New-Item -ItemType Directory -Path $repoV | Out-Null
    $null = Invoke-Git $work6 @('init', '-q', '--bare', '-b', 'main', $remoteV)
    $null = Invoke-Git $repoV @('init', '-q', '-b', 'main')
    foreach ($kv in @(@('user.email', 't@example.com'), @('user.name', 't'), @('core.autocrlf', 'false'))) { $null = Invoke-Git $repoV (@('config') + $kv) }
    $urlV = 'https://github.com/KiwoomAX/kwgh-v2.git'
    $null = Invoke-Git $repoV @('remote', 'add', 'origin', $urlV)
    $null = Invoke-Git $repoV @('config', "url.$($remoteV.Replace('\', '/')).insteadOf", $urlV)
    [IO.File]::WriteAllText((Join-Path $repoV '.kiwoom-feature'), "name=kwgh-v2`ntitle=시험`nteam=fund-team`n")
    foreach ($f in @('keep.py', 'gone.py')) { [IO.File]::WriteAllText((Join-Path $repoV $f), "k = 1`n") }
    $null = Invoke-Git $repoV @('add', '-A'); $null = Invoke-Git $repoV @('commit', '-q', '-m', 'start')
    $null = Invoke-Git $repoV @('push', '-q', '-u', 'origin', 'main')
    $null = Invoke-Git $repoV @('switch', '-q', '-c', 'feat/x')
    [IO.File]::WriteAllBytes((Join-Path $repoV 'report.xlsx'), [byte[]](80, 75, 3, 4, 0, 0, 1, 2, 0, 255))
    $png = [Convert]::FromBase64String('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==')
    [IO.File]::WriteAllBytes((Join-Path $repoV 'logo.png'), $png)
    [IO.File]::WriteAllText((Join-Path $repoV 'keep.py'), "k = 2`n")
    Remove-Item -LiteralPath (Join-Path $repoV 'gone.py')
    $null = Invoke-Git $repoV @('add', '-A'); $null = Invoke-Git $repoV @('commit', '-q', '-m', 'table')
    $shaT = (Invoke-Git $repoV @('rev-parse', 'HEAD')).Trim()
    [IO.File]::WriteAllBytes((Join-Path $repoV 'logo.png'), [byte[]]($png + [byte[]](0, 1)))
    $null = Invoke-Git $repoV @('add', '-A'); $null = Invoke-Git $repoV @('commit', '-q', '-m', 'image')
    $shaI = (Invoke-Git $repoV @('rev-parse', 'HEAD')).Trim()
    [IO.File]::WriteAllText((Join-Path $repoV 'keep.py'), "k = 3`n")
    $null = Invoke-Git $repoV @('add', '-A'); $null = Invoke-Git $repoV @('commit', '-q', '-m', 'none')
    $shaN = (Invoke-Git $repoV @('rev-parse', 'HEAD')).Trim()
    $beforePng = Join-Path $work6 'before.png'; $afterPng = Join-Path $work6 'after.png'
    foreach ($f in @($beforePng, $afterPng)) { [IO.File]::WriteAllBytes($f, $png) }
    $claudeLine = '표의 전일 대비를 고쳤습니다.'
    $dataV = [ordered]@{
        conclusion = @('기준가 표를 고쳤습니다.', '올려도 되는 상태입니다.')
        # 저장 내용마다 문장 하나다. 첫 안의 객체 형식({text})도 받는다.
        changes = [ordered]@{
            $shaT = [ordered]@{ text = $claudeLine }
            $shaI = '그래프를 그렸습니다.'
            $shaN = '새 화면을 만들었습니다.'
        }
        # 사용자 결정 2026-12-02: 이전·이후는 올릴 범위 전체에 한 쌍이다.
        compare = [ordered]@{
            before = @{ table = @{ columns = @('펀드', '전일 대비'); rows = @(, @('예시 1호', '-')) } }
            after  = @{ table = @{ columns = @('펀드', '전일 대비'); rows = @(, @('예시 1호', '2.10')); changed = @(, @(0, 1)) } }
        }
        checks = @(); unchecked = @('big_notes.txt'); runs = @()
    }
    $inputV = Join-Path $work6 'input-v2.json'
    [IO.File]::WriteAllText($inputV, ($dataV | ConvertTo-Json -Depth 8), [Text.UTF8Encoding]::new($false))
    $madeV = Invoke-Py @((Join-Path $Scripts 'save_work.py'), 'review-page', '--repo', $repoV, '--input', $inputV, '--no-open', '--reviews-dir', $views6) | ConvertFrom-Json
    $pageV = if ($madeV.path) { Read-TextOrEmpty $madeV.path } else { '' }
    $programV = (([regex]::Matches($pageV, '(?s)<!--program-->(.*?)<!--/program-->')) | ForEach-Object { $_.Groups[1].Value }) -join "`n"
    Assert 'review-page v2 creates the page from object changes' ($madeV.status -eq 'created' -and $pageV.Contains($claudeLine))
    Assert 'the program facts say no secret was found' ($programV.Contains('찾지 못함') -and -not $programV.Contains('>찾음'))
    Assert 'the program facts count new, changed and deleted files' (
        $programV.Contains('새 파일 2개') -and $programV.Contains('고친 파일 1개') -and $programV.Contains('지운 파일 1개'))
    Assert 'an image file is shown as unread with its name inside the details' (
        $programV.Contains('이미지 파일 1개') -and $programV.Contains('확인 필요') -and
        $programV -match '(?s)<details><summary>자세히 보기</summary>(?:(?!</details>).)*logo\.png')
    # 검토 지적 Important 1: 내용을 읽은 파일만 「검사한 파일」로 센다. 이미지·데이터 파일은 세지 않는다.
    Assert 'only files whose content was read count as checked' ($programV.Contains('검사한 파일 1개') -and -not $programV.Contains('검사한 파일 4개'))
    # 검토 지적 Important 2: 올리기 규칙에 해당하는 데이터 파일은 읽지 못한 파일이 아니라 올리면 안 되는 파일이다.
    $conclusionV = if ($pageV -match '(?s)<section class="kw-card" id="conclusion">(.*?)</section>') { $Matches[1] } else { '' }
    Assert 'a data file is shown as not to be uploaded with a warning in the conclusion' (
        $programV.Contains('올리면 안 되는 파일') -and $programV -match '(?s)올리면 안 되는 파일.*report\.xlsx' -and
        $conclusionV -match '(?s)<!--program-->.*class="alert"[^>]*>.*?올리면 안 되는 파일' -and -not ($programV -match '(?s)<dt>확인하지 못한 파일</dt><dd>(?:(?!</dd>).)*엑셀'))
    # 검토 지적 Important 3: Claude 가 점검하지 못한 파일은 결론의 Claude 설명 쪽에 적는다.
    $claudeSideV = ($conclusionV -split '<!--program-->')[0]
    Assert 'files Claude could not check are noted on the Claude side of the conclusion' (
        $claudeSideV.Contains('Claude 가 점검하지 못한 파일 1개') -and $claudeSideV.Contains('확인 필요'))
    Assert 'a numeric cell is right aligned' ($pageV -match '<td class="num">2\.10' -or $pageV -match 'class="changed num"')
    Assert 'the upload place comes from the remote name and the team in the marker' (
        $programV.Contains('kwgh-v2') -and $programV.Contains('fund-team'))
    Assert 'a later upload is not called the first one' ($madeV.first_push -eq $false -and -not $pageV.Contains('처음 올리는 작업'))
    Assert 'before and after tables sit side by side with the changed cell marked' (
        $pageV -match '(?s)class="pair".*?이전 결과.*?예시 1호.*?이후 결과.*?바뀜.*?2\.10')
    Assert 'the page has one before and after pair for the whole upload' (([regex]::Matches($pageV, 'class="pair"')).Count -eq 1)
    # 적대 검토 지적 2: 프로그램 검사 결과 옆에 업무 데이터는 프로그램이 검사하지 않는다고 적는다.
    $scopeLine = '고객 이름·금액 같은 업무 데이터는 프로그램이 검사하지 않습니다.'
    Assert 'the program facts say business data is not checked by the program, in the conclusion and in the checks' (
        ($conclusionV -split '<!--program-->', 2)[1].Contains($scopeLine) -and
        ($(if ($pageV -match '(?s)<section class="kw-card" id="checks">(.*?)</section>') { $Matches[1] } else { '' }) -match '(?s)<!--program-->.*' + [regex]::Escape($scopeLine)))
    Assert 'Claude sentences carry no program mark' (
        $programV.Length -gt 0 -and -not $programV.Contains($claudeLine) -and -not $programV.Contains('기준가 표를 고쳤습니다.'))
    $visibleV = [regex]::Replace([regex]::Replace($pageV, '(?s)<style>.*?</style>|<[^>]+>', ' '), '&[a-z]+;', ' ')
    Assert 'the v2 page body has no git words' (-not ($visibleV -imatch '\b(commit|branch|main|push|merge)\b'))

    # 검토 지적 Important 1 재현: 확장자 없는 파일과 모르는 확장자 파일도 내용을 읽어 검사한다.
    [IO.File]::WriteAllText((Join-Path $repoV 'config'), "api_key = `"abcd1234efgh`"`n")
    [IO.File]::WriteAllText((Join-Path $repoV 'settings.conf2'), "password = `"abcd1234efgh`"`n")
    $nb = '{"cells": [{"cell_type": "code", "source": ["1+1"], "outputs": [{"output_type": "execute_result", "data": {"text/plain": ["2"]}}]}], "metadata": {}, "nbformat": 4, "nbformat_minor": 5}'
    [IO.File]::WriteAllText((Join-Path $repoV 'nb.ipynb'), $nb)
    $null = Invoke-Git $repoV @('add', '-A'); $null = Invoke-Git $repoV @('commit', '-q', '-m', 'secret')
    $shaS = (Invoke-Git $repoV @('rev-parse', 'HEAD')).Trim()
    $dataV.changes[$shaS] = '설정을 추가했습니다.'
    $dataV.compare = [ordered]@{ before = @{ none = '이번에 새로 만든 화면입니다.' }; after = @{ image = $afterPng } }
    [IO.File]::WriteAllText($inputV, ($dataV | ConvertTo-Json -Depth 8), [Text.UTF8Encoding]::new($false))
    $madeS = Invoke-Py @((Join-Path $Scripts 'save_work.py'), 'review-page', '--repo', $repoV, '--input', $inputV, '--no-open', '--reviews-dir', $views6) | ConvertFrom-Json
    $pageS = if ($madeS.path) { Read-TextOrEmpty $madeS.path } else { '' }
    $programS = (([regex]::Matches($pageS, '(?s)<!--program-->(.*?)<!--/program-->')) | ForEach-Object { $_.Groups[1].Value }) -join "`n"
    $conclusionS = if ($pageS -match '(?s)<section class="kw-card" id="conclusion">(.*?)</section>') { $Matches[1] } else { '' }
    Assert 'a secret in the upload is found and warned in the conclusion' (
        $madeS.status -eq 'created' -and $conclusionS -match '(?s)<!--program-->.*class="alert".*>찾음<' -and $programS.Contains('config') -and $programS.Contains('settings.conf2'))
    Assert 'a notebook with run results is reported by the program' ($programS.Contains('실행 결과가 남아 있습니다') -and $programS.Contains('nb.ipynb'))
    Assert 'a missing before screen shows the reason next to the inlined after image' (
        $pageS -match '(?s)class="pair">.*?아직 이전 화면이 없습니다\..*?이번에 새로 만든 화면입니다\..*?data:image/png;base64,')
} finally {
    Remove-Item Env:GIT_AUTHOR_DATE, Env:GIT_COMMITTER_DATE -ErrorAction SilentlyContinue
    Remove-Item -LiteralPath $work6 -Recurse -Force -ErrorAction SilentlyContinue
}

Write-Host '--- fold unpushed ---'
# fold-unpushed 는 올리지 않은 commit 을 하나로 합쳐, 나중에 지운 값이 이전 기록에 남지 않게 한다(plan 2026-12-02 Task 3).
$work8   = Join-Path ([IO.Path]::GetTempPath()) ("kwgh-fold-" + [guid]::NewGuid().ToString('N').Substring(0, 8))
$repo8   = Join-Path $work8 'repo'
$remote8 = Join-Path $work8 'remote.git'
$ax8     = Join-Path $work8 'ax'
$views8  = Join-Path $work8 'views'
$input8  = Join-Path $work8 'input.json'
New-Item -ItemType Directory -Path $repo8, $views8 | Out-Null
function Invoke-Fold([string]$Dir, [string[]]$Extra = @()) {
    return Invoke-Py (@((Join-Path $Scripts 'save_work.py'), 'fold-unpushed', '--repo', $Dir) + $Extra) | ConvertFrom-Json
}
function Save-Commit([string]$Dir, [string]$File, [string]$Text, [string]$Message, [string]$When) {
    [IO.File]::WriteAllText((Join-Path $Dir $File), $Text)
    $env:GIT_AUTHOR_DATE = $env:GIT_COMMITTER_DATE = $When
    try { $null = Invoke-Git $Dir @('add', '-A'); $null = Invoke-Git $Dir @('commit', '-q', '-m', $Message) }
    finally { Remove-Item Env:GIT_AUTHOR_DATE, Env:GIT_COMMITTER_DATE -ErrorAction SilentlyContinue }
}
function Get-Refs([string]$Dir) {
    return (@('main', 'feat/x', 'HEAD') | ForEach-Object { (Invoke-Git $Dir @('rev-parse', $_)).Trim() }) -join ','
}
$savedEncoding = [Console]::OutputEncoding
try {
    [Console]::OutputEncoding = [Text.UTF8Encoding]::new($false)  # git 출력의 한글을 그대로 읽는다
    $null = Invoke-Git $work8 @('init', '-q', '--bare', '-b', 'main', $remote8)
    $null = Invoke-Git $repo8 @('init', '-q', '-b', 'main')
    foreach ($kv in @(@('user.email', 't@example.com'), @('user.name', 't'), @('core.autocrlf', 'false'))) { $null = Invoke-Git $repo8 (@('config') + $kv) }
    $url8 = 'https://github.com/KiwoomAX/kwgh-fold.git'
    $null = Invoke-Git $repo8 @('remote', 'add', 'origin', $url8)
    $null = Invoke-Git $repo8 @('config', "url.$($remote8.Replace('\', '/')).insteadOf", $url8)
    [IO.File]::WriteAllText((Join-Path $repo8 '.kiwoom-feature'), "name=kwgh-fold`ntitle=시험`nissue=1`n")
    Save-Commit $repo8 'a.py' "x = 1`n" '작업 폴더 준비' '2026-12-01T09:00:00+09:00'
    $null = Invoke-Git $repo8 @('push', '-q', '-u', 'origin', 'main')
    $null = Invoke-Git $repo8 @('switch', '-q', '-c', 'feat/x')
    Save-Commit $repo8 'b.py' "y = 1`n" '화면 추가' '2026-12-01T10:05:00+09:00'
    Save-Commit $repo8 'names.py' "owner = '홍길동'`n" '홍길동 담당자 이름 추가' '2026-12-01T10:06:00+09:00'
    Save-Commit $repo8 'names.py' "owner = ''`n" '담당자 이름 지움' '2026-12-01T10:07:00+09:00'
    $oldTip = (Invoke-Git $repo8 @('rev-parse', 'HEAD')).Trim()
    [IO.File]::WriteAllText((Join-Path $repo8 'a.py'), "x = 2  # 저장하지 않은 수정`n")

    $fold = Invoke-Fold $repo8 @('--redact', '홍길동')
    Assert 'fold-unpushed folds the unpushed commits' ($fold.status -eq 'folded')
    $folded = (Invoke-Git $repo8 @('rev-parse', 'HEAD')).Trim()
    Assert 'one commit is left above GitHub main' ((Invoke-Git $repo8 @('rev-list', '--count', 'origin/main..HEAD')).Trim() -eq '1')
    Assert 'the removed value is in the old commits' ((Invoke-Git $repo8 @('log', '-p', "origin/main..$oldTip")).Contains('홍길동'))
    Assert 'the removed value is in neither the files nor the messages of the folded history' (
        -not (Invoke-Git $repo8 @('log', '-p', 'origin/main..HEAD')).Contains('홍길동'))
    Assert 'the folded commit has the tree of the old tip' (
        (Invoke-Git $repo8 @('rev-parse', 'HEAD^{tree}')).Trim() -eq (Invoke-Git $repo8 @('rev-parse', "$oldTip^{tree}")).Trim())
    Assert 'fold-unpushed keeps a change that was not committed' (
        [IO.File]::ReadAllText((Join-Path $repo8 'a.py')).Contains('저장하지 않은 수정') -and (Invoke-Git $repo8 @('status', '--porcelain')).Trim() -eq 'M a.py')
    $backups = Invoke-Git $repo8 @('for-each-ref', '--format=%(refname) %(objectname)', 'refs/kw-fold-backup/')
    Assert 'the old position is kept under refs/kw-fold-backup/' ($backups -match "(?m)^refs/kw-fold-backup/[^/ ]+/feat/x $oldTip$")

    $sentences = @('화면을 새로 만들었습니다.', '담당자 이름을 넣었습니다.', '담당자 이름을 뺐습니다.')
    $data = @{ summary = @('화면을 만들었습니다.'); changes = @{ $folded = $sentences }; checks = @(); unchecked = @(); runs = @(); notice = $null }
    [IO.File]::WriteAllText($input8, ($data | ConvertTo-Json -Depth 6), [Text.UTF8Encoding]::new($false))
    $made = Invoke-Py @((Join-Path $Scripts 'save_work.py'), 'review-page', '--repo', $repo8, '--input', $input8, '--no-open', '--reviews-dir', $views8) | ConvertFrom-Json
    $page = if ($made.path) { Read-TextOrEmpty $made.path } else { '' }
    $at = $sentences | ForEach-Object { $page.IndexOf($_) }
    Assert 'review-page shows the three sentences of the folded commit in time order' (
        $made.status -eq 'created' -and $page.Contains('아래 3번의 수정을 함께 저장했습니다.') -and $at[0] -ge 0 -and $at[1] -gt $at[0] -and $at[2] -gt $at[1])

    # GitHub main 이 앞으로 나간 상태에서 합쳐도 GitHub main 의 변경을 되돌리지 않는다.
    $null = Invoke-Git $work8 @('clone', '-q', '-c', 'core.autocrlf=false', $remote8, $ax8)
    foreach ($kv in @(@('user.email', 'ax@example.com'), @('user.name', 'ax'))) { $null = Invoke-Git $ax8 (@('config') + $kv) }
    Save-Commit $ax8 'other.py' "o = 1`n" 'AX팀 변경' '2026-12-01T11:00:00+09:00'
    $null = Invoke-Git $ax8 @('push', '-q', 'origin', 'main')
    $null = Invoke-Git $repo8 @('fetch', '-q', 'origin')
    Save-Commit $repo8 'c.py' "z = 1`n" '표 추가' '2026-12-01T12:00:00+09:00'
    $base = (Invoke-Git $repo8 @('merge-base', 'HEAD', 'origin/main')).Trim()
    $fold2 = Invoke-Fold $repo8
    $parent = (Invoke-Git $repo8 @('rev-parse', 'HEAD^')).Trim()
    Assert 'the folded commit sits on the merge-base when GitHub main moved on' ($fold2.status -eq 'folded' -and $parent -eq $base)
    Assert 'the folded commit does not undo the GitHub main change' (-not ((Invoke-Git $repo8 @('diff', '--name-only', $parent, 'HEAD')) -match 'other\.py'))
    Assert 'local main moves to GitHub main' ((Invoke-Git $repo8 @('rev-parse', 'main')).Trim() -eq (Invoke-Git $repo8 @('rev-parse', 'origin/main')).Trim())

    $before = Get-Refs $repo8
    [IO.File]::WriteAllText((Join-Path (Invoke-Git $repo8 @('rev-parse', '--absolute-git-dir')).Trim() 'MERGE_HEAD'), "$base`n")
    $merging = Invoke-Fold $repo8
    Assert 'fold-unpushed refuses during a merge and moves nothing' ($merging.status -eq 'refused' -and $merging.reason -eq 'merge-in-progress' -and (Get-Refs $repo8) -eq $before)
    Remove-Item -LiteralPath (Join-Path (Invoke-Git $repo8 @('rev-parse', '--absolute-git-dir')).Trim() 'MERGE_HEAD')

    # commit 하나뿐이어도 설명 본문(둘째 줄부터)에 가릴 글자가 있으면 다시 만든다.
    $repo10 = Join-Path $work8 'body'
    $null = Invoke-Git $work8 @('clone', '-q', '-c', 'core.autocrlf=false', $remote8, $repo10)
    foreach ($kv in @(@('user.email', 't@example.com'), @('user.name', 't'))) { $null = Invoke-Git $repo10 (@('config') + $kv) }
    $null = Invoke-Git $repo10 @('switch', '-q', '-c', 'feat/x')
    Save-Commit $repo10 'e.py' "v = 1`n" "담당자 메모 추가`n`n요청자 홍길동" '2026-12-01T12:30:00+09:00'
    $bodyFold = Invoke-Fold $repo10 @('--redact', '홍길동')
    Assert 'a single commit with the value only in its message body is refolded and the value leaves the history' (
        $bodyFold.status -eq 'folded' -and (Invoke-Git $repo10 @('rev-list', '--count', 'origin/main..HEAD')).Trim() -eq '1' -and
        -not (Invoke-Git $repo10 @('log', '-p', 'origin/main..HEAD')).Contains('홍길동'))

    $null = Invoke-Git $repo8 @('push', '-q', 'origin', 'feat/x')
    Save-Commit $repo8 'd.py' "w = 1`n" '버튼 추가' '2026-12-01T13:00:00+09:00'
    $before = Get-Refs $repo8
    $pushed = Invoke-Fold $repo8
    Assert 'fold-unpushed refuses when a commit is already on GitHub and moves nothing' (
        $pushed.status -eq 'refused' -and $pushed.reason -eq 'on-github' -and (Get-Refs $repo8) -eq $before)

    # 이 PC 가 GitHub 의 최신 상태를 모르는 채 판단하지 않도록 합치기 직전에 받아 온다.
    $null = Invoke-Git $repo10 @('push', '-q', 'origin', 'feat/x:feat/w')
    $null = Invoke-Git $repo10 @('update-ref', '-d', 'refs/remotes/origin/feat/w')
    Save-Commit $repo10 'g.py' "g = 1`n" '그래프 추가' '2026-12-01T13:30:00+09:00'
    $tip10 = (Invoke-Git $repo10 @('rev-parse', 'HEAD')).Trim()
    $stale = Invoke-Fold $repo10
    Assert 'fold-unpushed fetches before judging and refuses when GitHub already has a commit the PC did not know' (
        $stale.status -eq 'refused' -and $stale.reason -eq 'on-github' -and (Invoke-Git $repo10 @('rev-parse', 'HEAD')).Trim() -eq $tip10)
    $null = Invoke-Git $repo10 @('update-ref', '-d', 'refs/remotes/origin/feat/w')
    $null = Invoke-Git $repo10 @('remote', 'set-url', 'origin', (Join-Path $work8 'missing.git'))
    $offline = Invoke-Fold $repo10
    Assert 'fold-unpushed refuses and moves nothing when it cannot check GitHub' (
        $offline.status -eq 'refused' -and $offline.reason -eq 'fetch-failed' -and (Invoke-Git $repo10 @('rev-parse', 'HEAD')).Trim() -eq $tip10)

    # 원격이 없으면 main 과 작업 branch 를 모두 합친 commit 으로 옮긴다.
    $repo9 = Join-Path $work8 'solo'
    New-Item -ItemType Directory -Path $repo9 | Out-Null
    $null = Invoke-Git $repo9 @('init', '-q', '-b', 'main')
    foreach ($kv in @(@('user.email', 't@example.com'), @('user.name', 't'), @('core.autocrlf', 'false'))) { $null = Invoke-Git $repo9 (@('config') + $kv) }
    [IO.File]::WriteAllText((Join-Path $repo9 '.kiwoom-feature'), "name=kwgh-solo`ntitle=시험`n")
    Save-Commit $repo9 'a.py' "x = 1`n" '작업 폴더 준비' '2026-12-01T09:00:00+09:00'
    $null = Invoke-Git $repo9 @('switch', '-q', '-c', 'feat/x')
    Save-Commit $repo9 'b.py' "y = 1`n" '화면 합침 추가' '2026-12-01T10:00:00+09:00'
    # 가릴 글자가 고정 첫 줄에도 있어도 합친 commit 으로 알아볼 수 있어야 한다.
    $solo = Invoke-Fold $repo9 @('--redact', '합침')
    $refs9 = @((Get-Refs $repo9).Split(',') | Select-Object -Unique)
    Assert 'without a remote main and the work branch both move to the folded commit' (
        $solo.status -eq 'folded' -and $refs9.Count -eq 1 -and (Invoke-Git $repo9 @('rev-list', '--count', 'HEAD')).Trim() -eq '1')
    $probe9 = "import json, sys; sys.path.insert(0, sys.argv[1]); import gitcmd, review_page; " +
              "c = review_page.reviewable_commits(sys.argv[2], 'HEAD', None, gitcmd.Deadline(60)); " +
              "print(json.dumps([f['subject'] for f in c[0]['folded']]))"
    $subjects9 = @(Invoke-Py @('-c', $probe9, $Scripts, $repo9) | ConvertFrom-Json)
    Assert 'redacting a word of the fixed first line still leaves a folded commit, with only the subjects redacted' (
        $solo.message -match '2' -and ($subjects9 -join '|') -eq '작업 폴더 준비|화면 (삭제됨) 추가')
} finally {
    [Console]::OutputEncoding = $savedEncoding
    Remove-Item -LiteralPath $work8 -Recurse -Force -ErrorAction SilentlyContinue
}

Write-Host '--- reviewed check ---'
# 저장 스크립트는 검토 화면에 보인 내용과 올릴 내용이 같을 때만 올린다(spec 2026-12-01 「승인의 유효 범위」).
$work11   = Join-Path ([IO.Path]::GetTempPath()) ("kwgh-rv-" + [guid]::NewGuid().ToString('N').Substring(0, 8))
$repo11   = Join-Path $work11 'repo'
$remote11 = Join-Path $work11 'remote.git'
$ax11     = Join-Path $work11 'ax'
New-Item -ItemType Directory -Path $repo11 | Out-Null
function Get-RemoteHeads([string]$Remote) { return (Invoke-Git $Remote @('for-each-ref', '--format=%(refname:short)', 'refs/heads/')) -split "`n" }
function Invoke-Upload11([string[]]$Extra = @()) {
    return Invoke-SaveWork $remote11 (@('upload', '--repo', $repo11, '--task', '7', '--title', '올리기') + $Extra) | ConvertFrom-Json
}
try {
    $null = Invoke-Git $work11 @('init', '-q', '--bare', '-b', 'main', $remote11)
    $null = Invoke-Git $repo11 @('init', '-q', '-b', 'main')
    foreach ($kv in @(@('user.email', 't@example.com'), @('user.name', 't'), @('core.autocrlf', 'false'))) { $null = Invoke-Git $repo11 (@('config') + $kv) }
    $url11 = 'https://github.com/KiwoomAX/kwgh-rv.git'
    $null = Invoke-Git $repo11 @('remote', 'add', 'origin', $url11)
    $null = Invoke-Git $repo11 @('config', "url.$($remote11.Replace('\', '/')).insteadOf", $url11)
    [IO.File]::WriteAllText((Join-Path $repo11 '.kiwoom-feature'), "name=kwgh-rv`ntitle=시험`nissue=1`n")
    [IO.File]::WriteAllText((Join-Path $repo11 'a.py'), "x = 1`n")
    $null = Invoke-Py @((Join-Path $Scripts 'save_work.py'), 'commit', '--repo', $repo11, '--message', '작업 폴더 준비')
    $null = Invoke-Git $repo11 @('push', '-q', '-u', 'origin', 'main')
    [IO.File]::WriteAllText((Join-Path $repo11 'b.py'), "y = 1`n")
    $null = Invoke-Py @((Join-Path $Scripts 'save_work.py'), 'commit', '--repo', $repo11, '--message', '화면 추가', '--branch', 'feat/x')

    $none = Invoke-Upload11
    Assert 'upload without --reviewed stops with needs-review and pushes nothing' (
        $none.status -eq 'needs-review' -and (Get-RemoteHeads $remote11) -notcontains 'feat/x' -and $none.detail -match 'review-page')

    $rvA = Get-Reviewed $remote11 $repo11 'origin/main..HEAD'
    [IO.File]::WriteAllText((Join-Path $repo11 'c.py'), "z = 1`n")
    $null = Invoke-Py @((Join-Path $Scripts 'save_work.py'), 'commit', '--repo', $repo11, '--message', '표 추가')
    $more = Invoke-Upload11 @('--reviewed', $rvA)
    Assert 'a commit made after the review page stops upload with review-stale' ($more.status -eq 'review-stale' -and (Get-RemoteHeads $remote11) -notcontains 'feat/x')

    $rvB = Get-Reviewed $remote11 $repo11 'origin/main..HEAD'
    [IO.File]::WriteAllText((Join-Path $repo11 'd.py'), "w = 1`n")
    $left = Invoke-Upload11 @('--reviewed', $rvB)
    Assert 'a file left uncommitted after the review page stops upload with review-stale' ($left.status -eq 'review-stale' -and (Get-RemoteHeads $remote11) -notcontains 'feat/x')
    Assert 'a stopped upload leaves no upload to continue' (-not (Test-Path -LiteralPath (Join-Path $repo11 '.git/kiwoom-upload.json')))

    $rvC = Get-Reviewed $remote11 $repo11 'origin/main..HEAD'
    $fold = Invoke-Py @((Join-Path $Scripts 'save_work.py'), 'fold-unpushed', '--repo', $repo11) | ConvertFrom-Json
    $folded = Invoke-Upload11 @('--reviewed', $rvC)
    Assert 'upload after fold-unpushed passes because the files are the same as reviewed' (
        $fold.status -eq 'folded' -and $folded.status -eq 'uploaded' -and (Get-RemoteHeads $remote11) -notcontains 'feat/x' -and
        (Invoke-Git $remote11 @('ls-tree', '--name-only', 'main')) -match 'd\.py')

    # GitHub 쪽 최신 코드를 합치면서 생긴 변경과 충돌을 푼 merge 는 차이로 보지 않는다.
    $null = Invoke-Git $work11 @('clone', '-q', '-c', 'core.autocrlf=false', $remote11, $ax11)
    foreach ($kv in @(@('user.email', 'ax@example.com'), @('user.name', 'ax'))) { $null = Invoke-Git $ax11 (@('config') + $kv) }
    [IO.File]::WriteAllText((Join-Path $ax11 'a.py'), "x = 9`n")
    $null = Invoke-Git $ax11 @('add', '-A'); $null = Invoke-Git $ax11 @('commit', '-q', '-m', 'AX팀 수정')
    $null = Invoke-Git $ax11 @('push', '-q', 'origin', 'main')
    [IO.File]::WriteAllText((Join-Path $repo11 'a.py'), "x = 5`n")
    $null = Invoke-Py @((Join-Path $Scripts 'save_work.py'), 'commit', '--repo', $repo11, '--message', '값 바꿈', '--branch', 'feat/y')
    $rvD = Get-Reviewed $remote11 $repo11 'origin/main..HEAD'
    $clash = Invoke-Upload11 @('--reviewed', $rvD)
    Assert 'a reviewed upload that hits a conflict stops for the conflict' ($clash.status -eq 'failed' -and $clash.detail -match 'a\.py')
    [IO.File]::WriteAllText((Join-Path $repo11 'a.py'), "x = 5`n")
    $null = Invoke-Git $repo11 @('add', 'a.py')
    $resumed = Invoke-SaveWork $remote11 @('upload', '--repo', $repo11, '--continue') | ConvertFrom-Json
    Assert 'upload --continue after resolving the conflict uploads without a new review' ($resumed.status -eq 'uploaded')

    # 이어서 올리기도 검토한 commit 만 올린다. 충돌을 푼 뒤 검토하지 않은 commit 을 더하면 멈춘다.
    $null = Invoke-Git $ax11 @('pull', '-q', 'origin', 'main')
    [IO.File]::WriteAllText((Join-Path $ax11 'a.py'), "x = 11`n")
    $null = Invoke-Git $ax11 @('add', '-A'); $null = Invoke-Git $ax11 @('commit', '-q', '-m', 'AX팀 둘째 수정')
    $null = Invoke-Git $ax11 @('push', '-q', 'origin', 'main')
    [IO.File]::WriteAllText((Join-Path $repo11 'a.py'), "x = 6`n")
    $null = Invoke-Py @((Join-Path $Scripts 'save_work.py'), 'commit', '--repo', $repo11, '--message', '값 다시 바꿈', '--branch', 'feat/q')
    $rvQ = Get-Reviewed $remote11 $repo11 'origin/main..HEAD'
    $clashQ = Invoke-Upload11 @('--reviewed', $rvQ)
    $pushedQ = (Invoke-Git $remote11 @('rev-parse', 'feat/q')).Trim()
    [IO.File]::WriteAllText((Join-Path $repo11 'a.py'), "x = 6`n")
    $null = Invoke-Git $repo11 @('add', 'a.py')
    $null = Invoke-Git $repo11 @('commit', '-q', '--no-edit')
    [IO.File]::WriteAllText((Join-Path $repo11 'c2.py'), "c = 2`n")
    $null = Invoke-Py @((Join-Path $Scripts 'save_work.py'), 'commit', '--repo', $repo11, '--message', '검토하지 않은 표')
    $resumedQ = Invoke-SaveWork $remote11 @('upload', '--repo', $repo11, '--continue') | ConvertFrom-Json
    Assert 'upload --continue stops with review-stale when a commit was added after the review and pushes nothing new' (
        $clashQ.status -eq 'failed' -and $resumedQ.status -eq 'review-stale' -and
        -not ((Invoke-Git $remote11 @('ls-tree', '--name-only', 'main')) -match 'c2\.py') -and
        (Invoke-Git $remote11 @('rev-parse', 'feat/q')).Trim() -eq $pushedQ -and
        -not (Test-Path -LiteralPath (Join-Path $repo11 '.git/kiwoom-upload.json')))
    $null = Invoke-Git $repo11 @('switch', '-q', 'main')
    $null = & git -C $repo11 branch -q -D feat/q 2>&1  # 멈추지 않고 올라갔으면 이미 지워졌다

    # 적대 검토 지적 5: GitHub 의 코드를 들여오지 않은 합치기 commit 은 검토 대상이다. 그 내용이 검토 뒤 생기면 멈춘다.
    [IO.File]::WriteAllText((Join-Path $repo11 'm1.py'), "m = 1`n")
    $null = Invoke-Py @((Join-Path $Scripts 'save_work.py'), 'commit', '--repo', $repo11, '--message', '메뉴 추가', '--branch', 'feat/m')
    [IO.File]::WriteAllText((Join-Path $repo11 'm2.py'), "m = 2`n")
    $null = Invoke-Py @((Join-Path $Scripts 'save_work.py'), 'commit', '--repo', $repo11, '--message', '메뉴 둘째')
    $rvM = Get-Reviewed $remote11 $repo11 'origin/main..HEAD'
    # 이 PC 에만 있는 쪽(HEAD~1)을 합치면서 검토하지 않은 파일을 함께 넣은 합치기 commit 이다.
    [IO.File]::WriteAllText((Join-Path $repo11 'm3.py'), "m = 3`n")
    $null = Invoke-Git $repo11 @('add', 'm3.py')
    $treeM = (Invoke-Git $repo11 @('write-tree')).Trim()
    $mergeM = (Invoke-Git $repo11 @('commit-tree', $treeM, '-p', 'HEAD', '-p', 'HEAD~1', '-m', 'merge side')).Trim()
    $null = Invoke-Git $repo11 @('update-ref', 'HEAD', $mergeM)
    $localMerge = Invoke-Upload11 @('--reviewed', $rvM)
    Assert 'a local merge made after the review stops upload with review-stale' (
        $localMerge.status -eq 'review-stale' -and (Get-RemoteHeads $remote11) -notcontains 'feat/m' -and
        -not ((Invoke-Git $remote11 @('ls-tree', '--name-only', 'main')) -match 'm3\.py'))
    $mInput = Join-Path $work11 'merge.json'
    $mChanges = @{}
    foreach ($s in @((Invoke-Git $repo11 @('rev-list', '--no-merges', 'origin/main..HEAD')) -split "`n" | Where-Object { $_.Trim() })) { $mChanges[$s.Trim()] = '메뉴를 바꿨습니다.' }
    [IO.File]::WriteAllText($mInput, (@{ summary = @('s'); changes = $mChanges } | ConvertTo-Json -Depth 4), [Text.UTF8Encoding]::new($false))
    $mMiss = Invoke-SaveWork $remote11 @('review-page', '--repo', $repo11, '--input', $mInput, '--no-open', '--reviews-dir', (Join-Path $work11 'views')) | ConvertFrom-Json
    Assert 'review-page asks a sentence for a local merge' ($mMiss.status -eq 'missing-changes' -and (@($mMiss.missing) -join ',') -eq $mergeM.Substring(0, 7))
    $null = Invoke-Git $repo11 @('switch', '-q', 'main')
    $null = & git -C $repo11 branch -q -D feat/m 2>&1

    # 검토 요청(PR)도 GitHub 에 올리므로 같은 확인을 한다. gh 를 부르기 전에 멈춘다.
    [IO.File]::WriteAllText((Join-Path $repo11 'e.py'), "v = 1`n")
    $null = Invoke-Py @((Join-Path $Scripts 'save_work.py'), 'commit', '--repo', $repo11, '--message', '버튼 추가', '--branch', 'feat/z')
    $body11 = Join-Path $work11 'body.md'
    [IO.File]::WriteAllText($body11, "버튼을 추가했습니다.`n")
    $pr = Invoke-SaveWork $remote11 @('open-pr', '--repo', $repo11, '--title', '버튼', '--body-file', $body11) | ConvertFrom-Json
    Assert 'open-pr without --reviewed stops with needs-review and pushes nothing' ($pr.status -eq 'needs-review' -and (Get-RemoteHeads $remote11) -notcontains 'feat/z')

    # pr-start 가 남기는 상태: 원격 추적 설정 없이 PR branch 에서 만든 pr-review/1.
    $null = Invoke-Git $repo11 @('push', '-q', 'origin', 'feat/z:feat/pr')
    $null = Invoke-Git $repo11 @('fetch', '-q', 'origin')
    $null = Invoke-Git $repo11 @('switch', '-q', '-C', 'pr-review/1', '--no-track', 'origin/feat/pr')
    [IO.File]::WriteAllText((Join-Path $repo11 'f.py'), "u = 1`n")
    $null = Invoke-Py @((Join-Path $Scripts 'save_work.py'), 'commit', '--repo', $repo11, '--message', '검토 반영')
    $prHead = (Invoke-Git $remote11 @('rev-parse', 'feat/pr')).Trim()
    $push = Invoke-SaveWork $remote11 @('pr-push', '--repo', $repo11) | ConvertFrom-Json
    Assert 'pr-push without --reviewed stops with needs-review and leaves the PR branch as it was' (
        $push.status -eq 'needs-review' -and (Invoke-Git $remote11 @('rev-parse', 'feat/pr')).Trim() -eq $prHead)
    $rvE = Get-Reviewed $remote11 $repo11 'origin/feat/pr..HEAD'
    $local11 = (Invoke-Git $repo11 @('rev-parse', 'HEAD')).Trim()
    $push2 = Invoke-SaveWork $remote11 @('pr-push', '--repo', $repo11, '--reviewed', $rvE) | ConvertFrom-Json
    Assert 'pr-push with the reviewed value pushes to the PR branch' ($push2.status -eq 'pushed' -and (Invoke-Git $remote11 @('rev-parse', 'feat/pr')).Trim() -eq $local11)

    # 리뷰 branch 에 최신 main 을 합친 뒤에도 검토 화면에는 이 PC 에서 고친 commit 만 나온다.
    $null = Invoke-Git $ax11 @('pull', '-q', 'origin', 'main')
    foreach ($n in 1..3) {
        [IO.File]::WriteAllText((Join-Path $ax11 "o$n.py"), "o = $n`n")
        $null = Invoke-Git $ax11 @('add', '-A'); $null = Invoke-Git $ax11 @('commit', '-q', '-m', "다른 사람 변경 $n")
    }
    $null = Invoke-Git $ax11 @('push', '-q', 'origin', 'main')
    $null = Invoke-Git $repo11 @('fetch', '-q', 'origin')
    # pr-push 는 올린 뒤 리뷰 branch 에서 나온다. pr-start 처럼 다시 만든다.
    $null = Invoke-Git $repo11 @('switch', '-q', '-C', 'pr-review/1', '--no-track', 'origin/feat/pr')
    $null = Invoke-Git $repo11 @('merge', '-q', '--no-edit', 'origin/main')
    [IO.File]::WriteAllText((Join-Path $repo11 'g.py'), "g = 1`n")
    $null = Invoke-Py @((Join-Path $Scripts 'save_work.py'), 'commit', '--repo', $repo11, '--message', '검토 둘째 반영')
    $own11 = (Invoke-Git $repo11 @('rev-parse', 'HEAD')).Trim()
    $empty11 = Join-Path $work11 'empty.json'
    [IO.File]::WriteAllText($empty11, '{"summary": ["s"], "changes": {}}')
    $missPr = Invoke-SaveWork $remote11 @('review-page', '--repo', $repo11, '--input', $empty11, '--no-open', '--reviews-dir', (Join-Path $work11 'views')) | ConvertFrom-Json
    Assert 'review-page on a review branch after merging the latest main lists only the own commit' (
        $missPr.status -eq 'missing-changes' -and (@($missPr.missing) -join ',') -eq $own11.Substring(0, 7))
    $foldPr = Invoke-SaveWork $remote11 @('fold-unpushed', '--repo', $repo11) | ConvertFrom-Json
    Assert 'fold-unpushed on a review branch after merging the latest main refuses without saying it is on GitHub' (
        $foldPr.status -eq 'refused' -and $foldPr.reason -eq 'merged-main' -and (Invoke-Git $repo11 @('rev-parse', 'HEAD')).Trim() -eq $own11)
    $rvPr = Get-Reviewed $remote11 $repo11 'origin/feat/pr..HEAD'
    $push3 = Invoke-SaveWork $remote11 @('pr-push', '--repo', $repo11, '--reviewed', $rvPr) | ConvertFrom-Json
    Assert 'pr-push after merging the latest main passes with the review of the own commit' ($push3.status -eq 'pushed')

    # 공유 대시보드 레포에서도 기능마다 같은 확인을 한다.
    $repo12   = Join-Path $work11 'dash'
    $remote12 = Join-Path $work11 'dash.git'
    New-Item -ItemType Directory -Path $repo12 | Out-Null
    $null = Invoke-Git $work11 @('init', '-q', '--bare', '-b', 'main', $remote12)
    $null = Invoke-Git $repo12 @('init', '-q', '-b', 'main')
    foreach ($kv in @(@('user.email', 't@example.com'), @('user.name', 't'), @('core.autocrlf', 'false'))) { $null = Invoke-Git $repo12 (@('config') + $kv) }
    $url12 = 'https://github.com/KiwoomAX/sample-dashboard.git'
    $null = Invoke-Git $repo12 @('remote', 'add', 'origin', $url12)
    $null = Invoke-Git $repo12 @('config', "url.$($remote12.Replace('\', '/')).insteadOf", $url12)
    foreach ($rel in @('src/frontend/src/features/fund/menu.ts', 'src/backend/features/fund/router.py', 'src/frontend/src/routes.tsx')) {
        $path = Join-Path $repo12 $rel
        New-Item -ItemType Directory -Path (Split-Path -Parent $path) -Force | Out-Null
        [IO.File]::WriteAllText($path, "// $rel`n")
    }
    $null = Invoke-Git $repo12 @('add', '-A'); $null = Invoke-Git $repo12 @('commit', '-q', '-m', 'dashboard start')
    $null = Invoke-Git $repo12 @('push', '-q', '-u', 'origin', 'main')
    $null = Invoke-SaveWork $remote12 @('switch-feature', '--repo', $repo12, '--feature', 'fund', '--summary', 'list')
    [IO.File]::AppendAllText((Join-Path $repo12 'src/frontend/src/features/fund/menu.ts'), "// fund change`n")
    $null = Invoke-Git $repo12 @('add', '-A'); $null = Invoke-Git $repo12 @('commit', '-q', '-m', 'fund work')
    $shared = Invoke-SaveWork $remote12 @('upload', '--repo', $repo12, '--task', '7', '--title', '펀드', '--feature', 'fund') | ConvertFrom-Json
    Assert 'shared repo upload --feature without --reviewed stops with needs-review' (
        $shared.status -eq 'needs-review' -and (Get-RemoteHeads $remote12) -notcontains 'feat/fund-tester-list')

    # 검토 요청을 기다리는 branch 가 있어도 같은 기능의 새 작업 branch 를 검토하고 올릴 수 있다.
    $env:KWGH_OPEN_HEADS = 'feat/fund-tester-list'
    $sw12 = Invoke-SaveWork $remote12 @('switch-feature', '--repo', $repo12, '--feature', 'fund', '--summary', 'chart') | ConvertFrom-Json
    $routerFile = Join-Path $repo12 'src/backend/features/fund/router.py'
    [IO.File]::AppendAllText($routerFile, "# fund second`n")
    $null = Invoke-Git $repo12 @('add', '-A'); $null = Invoke-Git $repo12 @('commit', '-q', '-m', 'fund second work')
    $rvF = Get-Reviewed $remote12 $repo12 'origin/main..feat/fund-tester-chart' @('--feature', 'fund')
    $second = Invoke-SaveWork $remote12 @('upload', '--repo', $repo12, '--task', '8', '--title', '펀드 둘째', '--feature', 'fund', '--reviewed', $rvF) | ConvertFrom-Json
    Assert 'review-page and upload pick the new branch when the other branch of the feature waits for review' (
        $sw12.branch -eq 'feat/fund-tester-chart' -and $rvF.Length -eq 12 -and $second.status -eq 'uploaded' -and
        (Invoke-Git $remote12 @('log', '--format=%s', 'main')) -match 'fund second work' -and
        (Invoke-Git $remote12 @('log', '--format=%s', 'main')) -notmatch '(?m)^fund work$')

    # 첫 업로드: 검토 화면 뒤 prepare-upload 가 표식 파일에 issue 를 적고 upload 가 그 변경을 commit 해도 다시 묻지 않는다.
    function New-FirstRepo([string]$Name) {
        $dir = Join-Path $work11 $Name
        $bare = Join-Path $work11 "$Name.git"
        New-Item -ItemType Directory -Path $dir | Out-Null
        $null = Invoke-Git $work11 @('init', '-q', '--bare', '-b', 'main', $bare)
        $null = Invoke-Git $dir @('init', '-q', '-b', 'main')
        foreach ($kv in @(@('user.email', 't@example.com'), @('user.name', 't'), @('core.autocrlf', 'false'))) { $null = Invoke-Git $dir (@('config') + $kv) }
        $u = "https://github.com/KiwoomAX/$Name.git"
        $null = Invoke-Git $dir @('remote', 'add', 'origin', $u)
        $null = Invoke-Git $dir @('config', "url.$($bare.Replace('\', '/')).insteadOf", $u)
        [IO.File]::WriteAllText((Join-Path $dir '.kiwoom-feature'), "name=$Name`ntitle=시험`n")
        [IO.File]::WriteAllText((Join-Path $dir 'a.py'), "x = 1`n")
        $null = Invoke-Py @((Join-Path $Scripts 'save_work.py'), 'commit', '--repo', $dir, '--message', '작업 폴더 준비')
        return @($dir, $bare)
    }
    $first, $firstBare = New-FirstRepo 'kwgh-first'
    $rvG = Get-Reviewed $firstBare $first 'HEAD'
    $prepG = Invoke-SaveWork $firstBare @('prepare-upload', '--repo', $first) | ConvertFrom-Json
    $upG = Invoke-SaveWork $firstBare @('upload', '--repo', $first, '--task', '7', '--title', '첫 업로드', '--reviewed', $rvG) | ConvertFrom-Json
    Assert 'a first upload passes on the first try when prepare-upload only wrote the marker file' (
        $prepG.status -eq 'ready' -and (Get-Content -LiteralPath (Join-Path $first '.kiwoom-feature') -Raw) -match 'issue=5' -and
        $upG.status -eq 'uploaded' -and (Invoke-Git $firstBare @('show', 'main:.kiwoom-feature')) -match 'issue=5')

    $other, $otherBare = New-FirstRepo 'kwgh-other'
    $rvH = Get-Reviewed $otherBare $other 'HEAD'
    $null = Invoke-SaveWork $otherBare @('prepare-upload', '--repo', $other)
    [IO.File]::WriteAllText((Join-Path $other 'b.py'), "y = 1`n")
    $upH = Invoke-SaveWork $otherBare @('upload', '--repo', $other, '--task', '7', '--title', '첫 업로드', '--reviewed', $rvH) | ConvertFrom-Json
    Assert 'a marker change together with another file change stops with review-stale' (
        $upH.status -eq 'review-stale' -and -not (Get-RemoteHeads $otherBare | Where-Object { $_ }))

    # 예전 기록을 그대로 둔 폴더의 첫 업로드: 표식 파일을 처음 넣은 commit 보다 앞선 commit 은 한 줄로 묶어 한 문장만 받는다.
    $oldDir = Join-Path $work11 'kwgh-old'
    New-Item -ItemType Directory -Path $oldDir | Out-Null
    $null = Invoke-Git $oldDir @('init', '-q', '-b', 'main')
    foreach ($kv in @(@('user.email', 't@example.com'), @('user.name', 't'), @('core.autocrlf', 'false'))) { $null = Invoke-Git $oldDir (@('config') + $kv) }
    foreach ($n in 1..3) {
        [IO.File]::WriteAllText((Join-Path $oldDir "old$n.py"), "v = $n`n")
        $null = Invoke-Git $oldDir @('add', '-A'); $null = Invoke-Git $oldDir @('commit', '-q', '-m', "예전 작업 $n")
    }
    $oldTip11 = (Invoke-Git $oldDir @('rev-parse', 'HEAD')).Trim()
    [IO.File]::WriteAllText((Join-Path $oldDir '.kiwoom-feature'), "name=kwgh-old`ntitle=시험`n")
    $null = Invoke-Git $oldDir @('add', '-A'); $null = Invoke-Git $oldDir @('commit', '-q', '-m', '작업 폴더 준비')
    [IO.File]::WriteAllText((Join-Path $oldDir 'new.py'), "n = 1`n")
    $null = Invoke-Git $oldDir @('add', '-A'); $null = Invoke-Git $oldDir @('commit', '-q', '-m', '화면 추가')
    $oldIn = Join-Path $work11 'old.json'
    [IO.File]::WriteAllText($oldIn, '{"summary": ["s"], "changes": {}}')
    $oldViews = Join-Path $work11 'old-views'
    $oldMiss = Invoke-Py @((Join-Path $Scripts 'save_work.py'), 'review-page', '--repo', $oldDir, '--input', $oldIn, '--no-open', '--reviews-dir', $oldViews) | ConvertFrom-Json
    Assert 'a first upload over kept old history asks one sentence for all commits before the marker file' (
        $oldMiss.status -eq 'missing-changes' -and @($oldMiss.missing).Count -eq 3 -and @($oldMiss.missing)[0] -eq $oldTip11.Substring(0, 7))
    $rvOld = Get-Reviewed $oldDir $oldDir 'HEAD'
    $oldRecord = Read-JsonOrNull (Join-Path $oldDir '.git/kw-review.json')
    Assert 'the grouped old history is reviewed with one sentence' ($rvOld.Length -eq 12 -and @($oldRecord.main.commits).Count -eq 3)
} finally {
    Remove-Item Env:KWGH_OPEN_HEADS -ErrorAction SilentlyContinue
    Remove-Item -LiteralPath $work11 -Recurse -Force -ErrorAction SilentlyContinue
}

Write-Host '--- issue ownership ---'
# review-upload may delete issues it marks "ours", so only issues written by the current gh user count (PR #63 review).
# gh is replaced inside Python so no real GitHub call is made.
$probe = Join-Path ([IO.Path]::GetTempPath()) ("kwgh-" + [guid]::NewGuid().ToString('N').Substring(0, 8))
New-Item -ItemType Directory -Path $probe | Out-Null
try {
    $null = Invoke-Git $probe @('init', '-q', '-b', 'main')
    $null = Invoke-Git $probe @('remote', 'add', 'origin', 'https://github.com/KiwoomAX/kwgh-own.git')
    [IO.File]::WriteAllText((Join-Path $probe '.kiwoom-feature'), "name=kwgh-own`nissue=1`n")
    $harness = @'
import json, sys
sys.path.insert(0, sys.argv[1])
import gitcmd, save_work
me = sys.argv[3]
issues = [{"number": 1, "title": "[kwgh-own] mine", "body": "", "assignees": [], "author": {"login": "me"}},
          {"number": 2, "title": "[kwgh-own] teammate", "body": "", "assignees": [], "author": {"login": "teammate"}}]
def gh(*args, **kwargs):
    if args[:2] == ("api", "user"):
        return me + "\n"
    if args[:2] == ("issue", "list"):
        return json.dumps(issues)
    raise AssertionError(args)
gitcmd.gh = gh
real = gitcmd.git
gitcmd.git = lambda top, *a, **k: "" if a[:1] in (("fetch",), ("rev-parse",)) else real(top, *a, **k)
save_work._leaked = lambda *a, **k: []
r = save_work.review_upload(sys.argv[2])
print(json.dumps({str(i["number"]): i["ours"] for i in r["issues"]}))
'@
    $hf = Join-Path $probe 'harness.py'
    [IO.File]::WriteAllText($hf, $harness)
    $mine = Invoke-Py @($hf, $Scripts, $probe, 'me') | ConvertFrom-Json
    Assert 'an issue written by the current user is ours' ($mine.'1' -eq $true)
    Assert 'an issue a teammate wrote with the same prefix is not ours' ($mine.'2' -eq $false)
    $nobody = Invoke-Py @($hf, $Scripts, $probe, '') | ConvertFrom-Json
    Assert 'no issue is ours when the current user is unknown' (($nobody.'1' -eq $false) -and ($nobody.'2' -eq $false))
} finally { Remove-Item -LiteralPath $probe -Recurse -Force -ErrorAction SilentlyContinue }

Remove-Item -LiteralPath $GhHarnessFile -Force -ErrorAction SilentlyContinue
Write-Host ''
Write-Host ("PASS={0} FAIL={1}" -f $script:Pass, $script:Fail)
if ($script:Fail -gt 0) { exit 1 }
