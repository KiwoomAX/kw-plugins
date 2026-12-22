#Requires -Version 7.0
# 저장소 전체 검사(재건축 계획 2026-12-16 단위 7b 「문서·검사 정리」의 완료 기준 중 플러그인 하나에 속하지 않는 항목).
#   pwsh -NoProfile -ExecutionPolicy Bypass -File .\tests\test_repo.ps1 [-Quick]
#
# 항목 번호는 단위 7b 기준 번호다. tests/run_all.ps1 이 이 파일을 실행하고, 7·9·14 와 8 의 실행 부분(실제 claude·레지스트리 쓰기가
# 기본 실행에서 빠지는지, test_migration 연결)은 run_all.ps1 이 확인한다.
#   1  문서·구성 일치: README 의 플러그인·스킬 표를 marketplace.json·plugin.json·스킬 폴더(새 플러그인 4개)에서 다시 만들어 비교,
#      새 플러그인 4개의 marketplace 설명 = plugin.json 설명, 문서에 적힌 경로가 있음, CLAUDE.md 의 pwsh 7 표기,
#      docs/style-guide.md 에 git 용어표(plugins/kw-build/git_terms.md)를 합침.
#   2  중복 확인: 사내 지침 규칙별 대표 문구가 허용 파일 밖에 없음(tests/repo/rules.json 「duplicate」), 작업 내부 이름 금지.
#   3  이전 플러그인 이름 금지(새 플러그인 4개, 예외는 rules.json 「old_names」).
#   4  「이 플러그인의 ○○ 스킬」: 새 플러그인 스킬 이름과 이 PC 의 다른 마켓플레이스 스킬 이름의 겹침 표, 겹치는 이름을 이름만으로
#      가리키는 줄 0.
#   5  이전 플러그인 5개 폴더가 fb6cb1e 와 같음.
#   6  복사본 일치(git 저장 내용 해시): PROTECTED_BRANCHES, gateway.py, 엑셀 스킬 copies/ 전체, heredoc 처리 함수.
#   8  검사 정리: 이전 검사 파일 5개 삭제, test_control_tower·test_plugin_updates 의 문구 검사 항목, 옮긴·버린 항목 목록
#      (tests/moved_items.json), 실제 claude·레지스트리 항목을 켜는 인자.
#   10 옛 문서 이동(docs/archive/2026-12-before-rebuild/), 설계 문서 검토 훅이 보관 폴더에서 작동하지 않음(이 PC 에 설치된
#      disciplined-coder 훅을 입력 JSON 으로 실행), 저장소 검사의 제외 목록.
#   11 문구 정리: 새 플러그인 4개 문서의 style-guide 금지 표현, history-guard.py 의 push(업로드) 표기, query_link.py 머리 설명,
#      엑셀 스킬 9단계 「접속하지 않는 단계」 목록, 설계 8.3 시나리오 5 문구.
#   12 저장소 밖 목록(읽기만, 집계하지 않음): 사용자 설정 허용 규칙의 이전 경로, 전역 메모리의 이전 플러그인 이름.
#      집계: 스킬 안내 명령의 ${CLAUDE_PLUGIN_ROOT}·${CLAUDE_SKILL_DIR} 경로가 새 플러그인 안에 있음.
#   13 tests/test_real_claude.ps1 의 사전 승인 조건을 가짜 claude 와 가짜 홈으로 실행해 확인(실제 claude 를 실행하지 않는다).
#
# 이 PC 의 ~/.claude 아래(설치된 플러그인, 사용자 설정, 전역 메모리)는 읽기만 한다. 네트워크·사내 서버·실제 claude 에 닿지 않는다.
# 임시 폴더는 시스템 임시 폴더 아래 kw-repo-test-* 하나이고 끝에 지운다.
#
# -OldBase   이전 플러그인 폴더가 그대로여야 하는 commit(기본 fb6cb1e)
# -DocsBase  옛 문서 이동 전 commit(기본 74ed07c, 단위 7b 작업 공간을 만든 commit)
# -RealHome  읽기만 할 사용자 폴더(기본 이 PC 의 사용자 폴더)
param(
    [string]$OldBase = 'fb6cb1e',
    [string]$DocsBase = '74ed07c',
    [string]$RealHome = [Environment]::GetFolderPath('UserProfile'),
    [switch]$Quick
)

$ErrorActionPreference = 'Stop'
$Repo = Split-Path -Parent $PSScriptRoot
$Helpers = Join-Path $PSScriptRoot 'repo'
$Rules = Get-Content -LiteralPath (Join-Path $Helpers 'rules.json') -Raw -Encoding utf8 | ConvertFrom-Json
$Python = (Get-Command python -ErrorAction Stop).Source
$savedOutEnc = [Console]::OutputEncoding
[Console]::OutputEncoding = [Text.UTF8Encoding]::new($false)
$Utf8 = [Text.UTF8Encoding]::new($false)

$NewPlugins = @('kw-control-tower', 'kw-office', 'kw-data', 'kw-build')
$OldPlugins = @('kw-doc-formats', 'kw-dashboard', 'kw-devops', 'kw-design', 'kw-github')
$RepoDocs   = @('README.md', 'CLAUDE.md', 'docs/style-guide.md')
# 저장소 검사(2·3·4·11·12)의 제외 목록. 보관 문서와 설계 기록, 검사 파일, 다음 릴리즈에 삭제할 이전 플러그인은 검사 대상이 아니다.
$Excluded   = @('docs/archive/', 'docs/superpowers/', 'tests/') + @($OldPlugins | ForEach-Object { "plugins/$_/" })
$TextExt    = @('.md', '.py', '.ps1', '.psm1', '.json', '.txt', '.html', '.htm', '.yml', '.yaml', '.ts', '.tsx', '.js', '.mjs', '.css', '.sh', '.toml', '.cfg', '.ini', '.sql')

$script:Pass = 0
$script:Fail = 0
function Assert($label, $cond, $detail = '') {
    if ($cond) { $script:Pass++; Write-Host "PASS  $label" -ForegroundColor Green }
    else {
        $script:Fail++; Write-Host "FAIL  $label" -ForegroundColor Red
        if ($detail) { Write-Host ("      " + (($detail -split "`n") -join "`n      ")) -ForegroundColor DarkGray }
    }
}
function Note($text) { Write-Host "참고  $text" -ForegroundColor Yellow }
$script:Clock = [Diagnostics.Stopwatch]::StartNew()
function Section($text) { Write-Host ''; Write-Host ("=== {0} === ({1:N0}초)" -f $text, $script:Clock.Elapsed.TotalSeconds) }
function Show($list, $n = 15) { $a = @($list); if (-not $a) { return '' }; (($a | Select-Object -First $n) -join "`n") + $(if ($a.Count -gt $n) { "`n… 외 $($a.Count - $n)건" } else { '' }) }
function Full($rel) { Join-Path $Repo ($rel -replace '/', '\') }
$script:TextCache = @{}
function Read-Text($rel) {
    if ($script:TextCache.ContainsKey($rel)) { return $script:TextCache[$rel] }
    $p = Full $rel; $t = if (Test-Path -LiteralPath $p -PathType Leaf) { [IO.File]::ReadAllText($p) } else { '' }
    $script:TextCache[$rel] = $t; return $t
}
function Invoke-Git { & git -C $Repo @args }
function Invoke-PyJson([string[]]$PyArgs) {
    $prev = $env:PYTHONIOENCODING; $env:PYTHONIOENCODING = 'utf-8'
    try { $out = (& $Python (Join-Path $Helpers 'code_facts.py') @PyArgs 2>&1 | ForEach-Object { "$_" }) -join "`n" } finally { $env:PYTHONIOENCODING = $prev }
    try { return ($out | ConvertFrom-Json) } catch { return [pscustomobject]@{ error = $out } }
}
# 저장소 안 파일 목록(commit 한 파일과 commit 하지 않은 새 파일, .gitignore 제외). 경로는 / 로 적는다.
function Get-RepoFiles([string[]]$Paths) {
    @(Invoke-Git ls-files -co --exclude-standard -- @Paths 2>$null | Where-Object { $_ -and (Test-Path -LiteralPath (Full $_) -PathType Leaf) } | Sort-Object -Unique)
}
function Test-Excluded($rel) { foreach ($e in $Excluded) { if ($rel.StartsWith($e, [StringComparison]::OrdinalIgnoreCase)) { return $true } }; return $false }
function Is-Text($rel) { $TextExt -contains [IO.Path]::GetExtension($rel).ToLowerInvariant() }
# 문서 줄에서 코드 묶음(```)과 `…` 안을 빼고 돌려준다. 돌려주는 값: @{ N = 줄 번호; Text = 남은 글 }
function Get-ProseLines($rel) {
    $inFence = $false; $n = 0
    foreach ($line in ((Read-Text $rel) -split "`r?`n")) {
        $n++
        if ($line -match '^\s*(```|~~~)') { $inFence = -not $inFence; continue }
        if ($inFence) { continue }
        [pscustomobject]@{ N = $n; Text = ($line -replace '`[^`]*`', '``'); Raw = $line }
    }
}
function Get-SkillName($skillMd) {
    $t = [IO.File]::ReadAllText($skillMd)
    $m = [regex]::Match($t, '(?ms)\A---\s*\r?\n(.*?)\r?\n---')
    if ($m.Success) { $n = [regex]::Match($m.Groups[1].Value, '(?m)^name:\s*(.+?)\s*$'); if ($n.Success) { return $n.Groups[1].Value.Trim('"', "'") } }
    return $null
}

$Work = Join-Path ([IO.Path]::GetTempPath()) ('kw-repo-test-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
New-Item -ItemType Directory -Path $Work | Out-Null

# 검사 대상 파일: 새 플러그인 4개와 저장소 문서(제외 목록 밖)
$NewFiles  = Get-RepoFiles @($NewPlugins | ForEach-Object { "plugins/$_" })
$ScanFiles = @(@($NewFiles) + @($RepoDocs | Where-Object { Test-Path -LiteralPath (Full $_) }) | Where-Object { -not (Test-Excluded $_) -and (Is-Text $_) } | Sort-Object -Unique)
$NewMd     = @($NewFiles | Where-Object { $_ -like '*.md' })

try {
    # ══ 1. 문서·구성 일치 ══
    Section '1. 문서·구성 일치'
    $mk = Get-Content -LiteralPath (Full '.claude-plugin/marketplace.json') -Raw -Encoding utf8 | ConvertFrom-Json
    $expected = [ordered]@{}
    foreach ($p in $NewPlugins) {
        $entry = @($mk.plugins | Where-Object { $_.name -eq $p }) | Select-Object -First 1
        $src = if ($entry) { ($entry.source -replace '^\./', '') } else { "plugins/$p" }
        $pjPath = Full "$src/.claude-plugin/plugin.json"
        $pj = if (Test-Path -LiteralPath $pjPath) { Get-Content -LiteralPath $pjPath -Raw -Encoding utf8 | ConvertFrom-Json } else { $null }
        Assert "$p : marketplace 항목이 있고 source 폴더의 plugin.json 이름이 같음" ($entry -and $pj -and $pj.name -eq $p) "source=$src, plugin.json name=$($pj.name)"
        Assert "$p : marketplace 설명 = plugin.json 설명" ($entry -and $pj -and $entry.description -eq $pj.description) ("marketplace: $($entry.description)`nplugin.json: $($pj.description)")
        $skills = @(Get-ChildItem -LiteralPath (Full "$src/skills") -Directory -ErrorAction SilentlyContinue | Where-Object { Test-Path -LiteralPath (Join-Path $_.FullName 'SKILL.md') })
        $badName = @($skills | Where-Object { (Get-SkillName (Join-Path $_.FullName 'SKILL.md')) -ne $_.Name } | ForEach-Object { $_.Name })
        Assert "$p : 스킬 폴더 이름 = SKILL.md 의 name" ($badName.Count -eq 0) (Show $badName)
        $expected[$p] = @($skills.Name | Sort-Object)
    }
    # README 표: 머리 줄이 「| 플러그인 | 스킬 |」 로 시작하는 표. 각 줄 첫 칸의 `이름` 이 플러그인, 둘째 칸의 `이름` 들이 스킬이다.
    $readme = (Read-Text 'README.md') -split "`r?`n"
    $hi = -1; for ($i = 0; $i -lt $readme.Count; $i++) { if ($readme[$i] -match '^\|\s*플러그인\s*\|\s*스킬\s*\|') { $hi = $i; break } }
    $table = [ordered]@{}
    if ($hi -ge 0) {
        for ($i = $hi + 1; $i -lt $readme.Count -and $readme[$i] -match '^\|'; $i++) {
            if ($readme[$i] -match '^\|[\s:|-]+\|?\s*$') { continue }
            $cells = $readme[$i].Trim().Trim('|') -split '\|'
            $pn = [regex]::Match($cells[0], '`([^`]+)`').Groups[1].Value
            if ($pn) { $table[$pn] = @([regex]::Matches($cells[1], '`([^`]+)`') | ForEach-Object { $_.Groups[1].Value } | Sort-Object) }
        }
    }
    Assert 'README 에 「| 플러그인 | 스킬 |」 표가 있음' ($hi -ge 0)
    Assert "README 표의 플러그인이 새 플러그인 4개와 같음(표: $(@($table.Keys) -join ', '))" ((@($table.Keys | Sort-Object) -join ',') -eq (@($NewPlugins | Sort-Object) -join ','))
    foreach ($p in $NewPlugins) {
        $got = if ($table.Contains($p)) { $table[$p] -join ', ' } else { '(줄 없음)' }
        Assert "README 표 $p 의 스킬이 스킬 폴더와 같음" ($table.Contains($p) -and ($table[$p] -join ',') -eq ($expected[$p] -join ',')) ("README: $got`n폴더:   $($expected[$p] -join ', ')")
    }

    # 문서에 적힌 경로: 저장소 문서의 `경로`(/ 가 있고 확장자로 끝나거나 / 로 끝남)와 새 플러그인·저장소 문서의 상대 링크
    $missing = [Collections.Generic.List[string]]::new()
    $roots = @($Repo) + @($NewPlugins | ForEach-Object { Full "plugins/$_" })
    foreach ($d in $RepoDocs) {
        foreach ($pl in (Get-ProseLines $d)) {
            foreach ($m in [regex]::Matches($pl.Raw, '`([^`\s]+)`')) {
                $t = $m.Groups[1].Value
                if ($t -notmatch '^(\./)?(plugins|docs|tests|\.claude-plugin|scripts|hooks|skills|templates|lib|reference|agents)/' -or $t -match '[<>*{}\p{IsHangulSyllables}]' -or $t -notmatch '(\.[A-Za-z0-9]{1,5}|/)$') { continue }
                $docDir = Split-Path -Parent (Full $d)
                $ok = @(@($roots) + @($docDir) | Where-Object { Test-Path -LiteralPath (Join-Path $_ ($t -replace '/', '\')) }).Count -gt 0
                if (-not $ok) { $missing.Add("${d}:$($pl.N): $t") }
            }
        }
    }
    foreach ($f in @($RepoDocs + $NewMd | Where-Object { Test-Path -LiteralPath (Full $_) } | Sort-Object -Unique)) {
        foreach ($pl in (Get-ProseLines $f)) {
            foreach ($m in [regex]::Matches($pl.Text, '\]\(([^)\s]+)\)')) {
                $t = $m.Groups[1].Value
                if ($t -match '^(https?:|mailto:|#)' -or $t -match '[<>{}$]') { continue }
                $t = [uri]::UnescapeDataString(($t -split '#')[0])
                if (-not $t) { continue }
                if (-not (Test-Path -LiteralPath (Join-Path (Split-Path -Parent (Full $f)) ($t -replace '/', '\')))) { $missing.Add("${f}:$($pl.N): ($t)") }
            }
        }
    }
    Assert "문서에 적힌 경로·상대 링크가 모두 있음($($missing.Count)건 없음)" ($missing.Count -eq 0) (Show $missing 25)

    $claudeMd = Read-Text 'CLAUDE.md'
    Assert 'CLAUDE.md 가 「Powershell (5 or 7)」 대신 pwsh 7 을 적음' ($claudeMd -ne '' -and $claudeMd -notmatch '(?i)powershell\s*\(\s*5\s*or\s*7\s*\)' -and $claudeMd -match '(?i)(pwsh|powershell)\s*7')
    $style = Read-Text 'docs/style-guide.md'
    $terms = @([regex]::Matches((Read-Text 'plugins/kw-build/git_terms.md'), '(?m)^\|\s*([^|]+?)\s*\|') | ForEach-Object { $_.Groups[1].Value } | Where-Object { $_ -notmatch '^(git 용어|-+)$' })
    $absent = @($terms | Where-Object { $style -notmatch ("(?m)^\|[^\r\n]*(?<![\w.])" + [regex]::Escape($_) + "(?![\w])[^\r\n]*\|") })
    Assert "style-guide.md 의 표에 git 용어표의 용어 $($terms.Count)개가 모두 있음" ($terms.Count -ge 8 -and $absent.Count -eq 0) ("없는 용어: " + ($absent -join ', '))
    Assert 'style-guide.md 가 git 용어를 plugins/kw-github/git_terms.md 에 맡기지 않음' ($style -ne '' -and $style -notmatch 'plugins/kw-github/git_terms\.md')

    # ══ 2. 중복 확인 ══
    Section '2. 중복 확인'
    foreach ($r in $Rules.duplicate) {
        $allowed = @($r.allowed)
        $targets = @($ScanFiles | Where-Object { $allowed -notcontains $_ })
        $hits = @()
        if ($r.pattern) {
            $hits = @($targets | Where-Object { (Read-Text $_) -match $r.pattern })
        } elseif ($r.kinds) {
            $hits = @($targets | Where-Object { $t = Read-Text $_; @($r.kinds | Where-Object { $t.Contains($_) }).Count -ge $r.min })
        } elseif ($r.line_pattern) {
            $hits = @(foreach ($f in $targets) { $n = 0; foreach ($line in ((Read-Text $f) -split "`n")) { $n++; if ($line -match $r.line_pattern -and $line -notmatch $r.unless) { "${f}:$n" } } })
        }
        Assert "사내 지침 「$($r.rule)」 대표 문구가 허용 파일 밖에 없음" ($ScanFiles.Count -gt 0 -and $hits.Count -eq 0) (Show $hits)
    }
    $internal = @(foreach ($f in $ScanFiles) {
            $n = 0
            foreach ($line in ((Read-Text $f) -split "`n")) { $n++; foreach ($p in $Rules.internal_names) { if ($line -match $p) { "${f}:${n}: $($Matches[0])"; break } } }
        })
    Assert "작업 내부 이름(Task 번호·리뷰 지적·단위 번호·시니어·판정자·빈틈 사례·.kdev)이 없음($($internal.Count)줄)" ($internal.Count -eq 0) (Show $internal)

    # ══ 3. 이전 플러그인 이름 금지 ══
    Section '3. 이전 플러그인 이름 금지'
    $on = $Rules.old_names
    $wholeOk = @($on.whole_files | ForEach-Object { $_.file })
    $oldHits = @(foreach ($f in ($NewFiles | Where-Object { $on.extensions -contains [IO.Path]::GetExtension($_).ToLowerInvariant() -and $wholeOk -notcontains $_ })) {
            $n = 0
            foreach ($line in ((Read-Text $f) -split "`n")) {
                $n++
                if ($line -notmatch $on.pattern) { continue }
                $ok = @($on.lines | Where-Object { $f -match $_.files -and $line -match $_.pattern }).Count -gt 0
                if (-not $ok) { "${f}:${n}: $($line.Trim().Substring(0, [Math]::Min(110, $line.Trim().Length)))" }
            }
        })
    Write-Host "예외: 파일 전체 $($wholeOk -join ', '); 줄 $(@($on.lines | ForEach-Object { $_.why }) -join ' / ')"
    Assert "새 플러그인 4개의 .md·.py·.ps1·.json 에 이전 플러그인 이름이 예외 밖에 없음($($oldHits.Count)줄)" ($NewFiles.Count -gt 0 -and $oldHits.Count -eq 0) (Show $oldHits 25)

    # ══ 4. 같은 이름 스킬 ══
    Section '4. 「이 플러그인의 ○○ 스킬」'
    $mine = [ordered]@{}; foreach ($p in $NewPlugins) { foreach ($s in $expected[$p]) { $mine[$s] = $p } }
    $plugRoot = Join-Path $RealHome '.claude\plugins'
    $others = @{}
    # 공식 document-skills 의 이름은 이 PC 에 없어도 넣는다(필수 목록에 있어 모든 PC 에 설치된다).
    foreach ($s in 'pdf', 'pptx', 'xlsx', 'docx') { $others[$s] = 'document-skills@anthropic-agent-skills(필수 목록)' }
    foreach ($base in @((Join-Path $plugRoot 'marketplaces'), (Join-Path $plugRoot 'cache'))) {
        if (-not (Test-Path -LiteralPath $base)) { continue }
        foreach ($mkDir in (Get-ChildItem -LiteralPath $base -Directory | Where-Object { $_.Name -notin @('kiwoom-ax', 'kw-doc-formats') })) {
            # skills 폴더 바로 아래의 <스킬>/SKILL.md 만 본다. node_modules·.git 은 들어가지 않는다(깊이 7까지).
            $stack = [Collections.Generic.Stack[object]]::new(); $stack.Push(@($mkDir.FullName, 0))
            while ($stack.Count) {
                $cur = $stack.Pop(); $dir = $cur[0]; $depth = $cur[1]
                $subs = @(try { [IO.Directory]::GetDirectories($dir) } catch { @() })
                foreach ($sd in $subs) {
                    $leaf = [IO.Path]::GetFileName($sd)
                    if ($leaf -in @('node_modules', '.git', '__pycache__', '.venv')) { continue }
                    if ($leaf -eq 'skills') {
                        foreach ($s in @(try { [IO.Directory]::GetDirectories($sd) } catch { @() })) {
                            $sm = Join-Path $s 'SKILL.md'
                            if (-not [IO.File]::Exists($sm)) { continue }
                            $nm = Get-SkillName $sm; if (-not $nm) { $nm = [IO.Path]::GetFileName($s) }
                            if (-not $others.ContainsKey($nm)) { $others[$nm] = $mkDir.Name }
                        }
                    } elseif ($depth -lt 7) { $stack.Push(@($sd, $depth + 1)) }
                }
            }
        }
    }
    $overlap = @($mine.Keys | Where-Object { $others.ContainsKey($_) } | Sort-Object)
    Write-Host "이 PC 의 다른 마켓플레이스 스킬 이름 $($others.Count)개(읽기만: $plugRoot, kiwoom-ax·kw-doc-formats 제외)"
    Write-Host '겹침 표(새 플러그인 스킬 | 같은 이름이 있는 곳):'
    foreach ($s in $overlap) { Write-Host "  $($mine[$s]):$s | $($others[$s])" }
    $bare = [Collections.Generic.List[string]]::new()
    if ($overlap) {
        $alt = ($overlap | ForEach-Object { [regex]::Escape($_) }) -join '|'
        $re = "``($alt)``|(?<![\w:./``-])($alt)\s*스킬"
        foreach ($f in ($NewMd | Where-Object { -not (Test-Excluded $_) })) {
            $n = 0
            foreach ($line in ((Read-Text $f) -split "`r?`n")) {
                $n++
                if ($line -match '^name:\s') { continue }
                foreach ($m in [regex]::Matches($line, $re)) {
                    $pre = $line.Substring(0, $m.Index)
                    $sentence = ($pre -split '(?<=[.!?。])\s')[-1]
                    if ($sentence -match '이 플러그인의' -or $pre -match 'npm\s*$') { continue }
                    $bare.Add("${f}:${n}: $($m.Value)")
                }
            }
        }
    }
    Assert "겹치는 스킬 이름($($overlap -join ', '))을 이름만으로 가리키는 줄이 없음($($bare.Count)건)" ($overlap.Count -gt 0 -and $bare.Count -eq 0) (Show $bare)

    # ══ 5. 이전 플러그인 폴더 ══
    Section "5. 이전 플러그인 5개 폴더가 $OldBase 와 같음"
    foreach ($p in $OldPlugins) {
        Invoke-Git diff --quiet $OldBase -- "plugins/$p" 2>$null; $same = ($LASTEXITCODE -eq 0)
        $extra = Invoke-Git status --porcelain --untracked-files=all -- "plugins/$p"
        Assert "plugins/$p 가 $OldBase 와 같음" ($same -and -not $extra) ($extra -join "`n")
    }

    # ══ 6. 복사본 일치 ══
    Section '6. 복사본 일치'
    function Get-BlobHash($rel) { if (Test-Path -LiteralPath (Full $rel) -PathType Leaf) { (Invoke-Git hash-object -- $rel).Trim() } else { '' } }
    $pbFiles = @('plugins/kw-control-tower/hooks/history-guard.py', 'plugins/kw-build/hooks/save_guard.py', 'plugins/kw-build/scripts/pr_review.py')
    $pb = @($pbFiles | ForEach-Object { $v = Invoke-PyJson @('constant', (Full $_), 'PROTECTED_BRANCHES'); [pscustomobject]@{ F = $_; V = ($v.value | ConvertTo-Json -Compress -Depth 3) } })
    Assert 'PROTECTED_BRANCHES 가 기록 보호 훅·저장 흐름 가드·pr_review.py 에서 같은 값("main","master","release_AX")' (
        @($pb | Where-Object { $_.V -ne '{"tuple":["main","master","release_AX"]}' }).Count -eq 0) (($pb | ForEach-Object { "$($_.F): $($_.V)" }) -join "`n")
    $gw = @('plugins/kw-data/lib/gateway.py', 'plugins/kw-build/skills/building-dashboard-from-excel/templates/backend/gateway.py', 'plugins/kw-build/skills/building-dashboard-from-excel/copies/lib/gateway.py')
    $gwh = @($gw | ForEach-Object { Get-BlobHash $_ })
    Assert 'gateway.py 가 kw-data 원본·엑셀 템플릿·copies 에서 같은 내용(git 저장 내용 해시)' ($gwh[0] -and @($gwh | Sort-Object -Unique).Count -eq 1) (($gw | ForEach-Object -Begin { $i = 0 } { "$_ $($gwh[$i])"; $i++ }) -join "`n")
    $copiesRoot = 'plugins/kw-build/skills/building-dashboard-from-excel/copies/'
    $copyBad = [Collections.Generic.List[string]]::new()
    $copyFiles = @(Get-RepoFiles @($copiesRoot))
    foreach ($c in $copyFiles) {
        $rel = $c.Substring($copiesRoot.Length)
        $origin = if ($rel -match '^(lib|reference)/') { "plugins/kw-data/$rel" }
                  elseif ($rel -match '^skills/') { @("plugins/kw-office/$rel", "plugins/kw-data/$rel") | Where-Object { Test-Path -LiteralPath (Full $_) } | Select-Object -First 1 }
                  else { $null }
        if (-not $origin -or -not (Test-Path -LiteralPath (Full $origin))) { $copyBad.Add("$rel : 원본 없음"); continue }
        if ((Get-BlobHash $c) -ne (Get-BlobHash $origin)) { $copyBad.Add("$rel ≠ $origin") }
    }
    Assert "엑셀 스킬 copies/ 의 파일 $($copyFiles.Count)개가 kw-office·kw-data 원본과 같음" ($copyFiles.Count -gt 0 -and $copyBad.Count -eq 0) (Show $copyBad)
    $hd = Invoke-PyJson @('same-funcs', (Full 'plugins/kw-control-tower/hooks/history-guard.py'), (Full 'plugins/kw-build/hooks/save_guard.py'), '_heredoc_line_tokens', '_heredoc_open', '_blank_heredocs')
    $hdBad = @($hd.PSObject.Properties | Where-Object { -not $_.Value.same } | ForEach-Object { "$($_.Name): $($_.Value | ConvertTo-Json -Compress)" })
    Assert 'heredoc 처리 함수(_heredoc_line_tokens·_heredoc_open·_blank_heredocs)와 쓰는 상수가 기록 보호 훅과 저장 흐름 가드에서 같음' (-not $hd.error -and @($hd.PSObject.Properties).Count -eq 3 -and $hdBad.Count -eq 0) ("$($hd.error)" + (Show $hdBad))

    # ══ 8. 검사 정리(파일·인자·목록) ══
    Section '8. 검사 정리'
    $oldTests = @('tests/test_doc_formats.ps1', 'tests/test_dashboard.ps1', 'tests/test_design.ps1', 'tests/test_devops.ps1', 'tests/test_github.ps1')
    $still = @($oldTests | Where-Object { Test-Path -LiteralPath (Full $_) })
    Assert '이전 검사 파일 5개(test_doc_formats·test_dashboard·test_design·test_devops·test_github)가 삭제됨' ($still.Count -eq 0) ($still -join ', ')

    # 문구 검사 항목 찾기: Check '<이름>' { … } 의 본문이 플러그인 소스 파일을 읽어 글자를 대조하기만 하고 아무것도 실행하지 않으면
    # 문구 검사로 본다. 설계 9절의 예외(사내 지침 중복, 표현 기준, 작업 내부 이름, 경로 변수, 문서에 적힌 경로)는 이름으로 뺀다.
    $readOnly = @('Get-Content', 'Test-Path', 'Select-String', 'Join-Path', 'Split-Path', 'Where-Object', 'ForEach-Object', 'Select-Object', 'Sort-Object',
                  'Measure-Object', 'ConvertFrom-Json', 'Get-Item', 'Get-ChildItem', 'Resolve-Path', 'Out-String', 'Write-Host', '?', '%', 'where', 'foreach', 'select', 'gc', 'cat')
    $exceptName = '사내 지침|다시 쓰지 않는 말|금지 표현|내부 이름|경로 변수|문서에 적힌 경로'
    foreach ($tf in @('tests/test_control_tower.ps1', 'tests/test_plugin_updates.ps1')) {
        if (-not (Test-Path -LiteralPath (Full $tf))) { Assert "$tf 가 있음" $false; continue }
        $tokens = $null; $errs = $null
        $ast = [Management.Automation.Language.Parser]::ParseFile((Full $tf), [ref]$tokens, [ref]$errs)
        # 플러그인 경로를 가리키는 변수와 그 파일의 글을 담은 변수
        $srcPathVars = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        $srcTextVars = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        foreach ($v in 'plugin', 'repo') { [void]$srcPathVars.Add($v) }
        $assigns = @($ast.FindAll({ param($n) $n -is [Management.Automation.Language.AssignmentStatementAst] -and $n.Left -is [Management.Automation.Language.VariableExpressionAst] }, $true))
        for ($round = 0; $round -lt 3; $round++) {
            foreach ($a in $assigns) {
                $name = $a.Left.VariablePath.UserPath; $rhs = $a.Right.Extent.Text
                $usesSrc = ($rhs -match "plugins[\\/]") -or @($srcPathVars | Where-Object { $rhs -match ('\$' + [regex]::Escape($_) + '\b') }).Count -gt 0
                $reads = $rhs -match '(Get-Content|ReadAllText|ReadAllLines|Select-String)'
                if ($usesSrc -and $reads -and $rhs -notmatch 'ConvertFrom-Json|(Get-Content|ReadAllText)[^|;]*\.json\b') { [void]$srcTextVars.Add($name) }
                elseif ($usesSrc -and $rhs -match '(Join-Path|\$\w+\s*\\|"\$)' -and -not $reads -and $rhs -notmatch '(&|Invoke-|Start-Process)') { [void]$srcPathVars.Add($name) }
            }
        }
        $phrase = @()
        $checks = @($ast.FindAll({ param($n) $n -is [Management.Automation.Language.CommandAst] -and $n.GetCommandName() -eq 'Check' }, $true))
        foreach ($c in $checks) {
            $els = $c.CommandElements
            $nameEl = @($els | Select-Object -Skip 1 | Where-Object { $_ -is [Management.Automation.Language.StringConstantExpressionAst] -or $_ -is [Management.Automation.Language.ExpandableStringExpressionAst] }) | Select-Object -First 1
            $body = @($els | Where-Object { $_ -is [Management.Automation.Language.ScriptBlockExpressionAst] }) | Select-Object -First 1
            if (-not $nameEl -or -not $body) { continue }
            $cname = $nameEl.Value
            if ($cname -match $exceptName) { continue }
            $cmds = @($body.FindAll({ param($n) $n -is [Management.Automation.Language.CommandAst] }, $true))
            $runs = @($cmds | Where-Object { $_.InvocationOperator -ne 'Unknown' -or ($readOnly -notcontains $_.GetCommandName()) })
            if ($runs.Count -gt 0) { continue }
            $text = $body.Extent.Text
            if ($text -match 'ConvertFrom-Json|(Get-Content|ReadAllText)[^|;]*\.json\b') { continue }   # JSON 값을 읽어 보는 검사는 구성 검사로 본다
            $readsSrc = ($text -match '(Get-Content|ReadAllText|ReadAllLines|Select-String)' -and (($text -match "plugins[\\/]") -or @($srcPathVars | Where-Object { $text -match ('\$' + [regex]::Escape($_) + '\b') }).Count -gt 0)) -or
                        (@($srcTextVars | Where-Object { $text -match ('\$' + [regex]::Escape($_) + '\b') }).Count -gt 0)
            if ($readsSrc -and $text -match '(-match|-notmatch|-like|-notlike|\.Contains\(|\.IndexOf\(|-eq\s*''|Select-String)') { $phrase += "$($c.Extent.StartLineNumber)행 $cname" }
        }
        Assert "$tf 에 문구 검사 항목(소스 파일을 읽어 글자만 대조하는 Check)이 없음($($phrase.Count)건)" ($phrase.Count -eq 0) (Show $phrase 40)
    }

    # 옮긴·버린 항목 목록. 형식: { "<원래 검사 파일>": { "moved": [ { "item": "...", "to": "tests/..." } ], "dropped": [ { "item": "...", "reason": "..." } ] } }
    $miPath = Full 'tests/moved_items.json'
    $mi = $null; try { if (Test-Path -LiteralPath $miPath) { $mi = Get-Content -LiteralPath $miPath -Raw -Encoding utf8 | ConvertFrom-Json } } catch {}
    Assert 'tests/moved_items.json(옮긴·버린 항목 목록)이 있고 JSON 으로 읽힘' ($null -ne $mi)
    foreach ($k in @($oldTests + @('tests/test_control_tower.ps1', 'tests/test_plugin_updates.ps1'))) {
        $e = if ($mi) { $mi.$k } else { $null }
        $moved = @($e.moved | Where-Object { $_ }); $dropped = @($e.dropped | Where-Object { $_ })
        $badTo = @($moved | Where-Object { -not $_.item -or -not $_.to -or -not (Test-Path -LiteralPath (Full $_.to)) } | ForEach-Object { "$($_.item) → $($_.to)" })
        $badWhy = @($dropped | Where-Object { -not $_.item -or -not $_.reason } | ForEach-Object { "$($_.item)" })
        Assert "옮긴·버린 항목 목록에 $k 가 있고, 옮긴 곳이 있는 파일이며 버린 항목마다 이유가 있음(옮김 $($moved.Count), 버림 $($dropped.Count))" (
            $null -ne $e -and ($moved.Count + $dropped.Count) -gt 0 -and $badTo.Count -eq 0 -and $badWhy.Count -eq 0) (Show (@($badTo) + @($badWhy)))
    }

    # 실제 claude·레지스트리 쓰기 항목을 켜는 인자, 보고서 경로·빠른 모드 인자. 인자 이름은 스크립트의 param 블록에서 읽는다(실행하지 않음).
    function Get-ParamNames($rel) {
        $t = $null; $e = $null
        if (-not (Test-Path -LiteralPath (Full $rel))) { return @() }
        $a = [Management.Automation.Language.Parser]::ParseFile((Full $rel), [ref]$t, [ref]$e)
        if ($a.ParamBlock) { @($a.ParamBlock.Parameters | ForEach-Object { $_.Name.VariablePath.UserPath }) } else { @() }
    }
    $want = [ordered]@{
        'tests/test_office.ps1'        = @('RealClaude')
        'tests/test_control_tower.ps1' = @('RealClaude', 'ReportDir', 'Quick')
        'tests/test_data.ps1'          = @('RegistrySelfcheck')
        'tests/test_build.ps1'         = @('ReportDir', 'Quick', 'HotfixOut')
        'tests/test_real_claude.ps1'   = @('Run', 'ClaudeExe', 'RealHome', 'ReportPath')
    }
    foreach ($k in $want.Keys) {
        $have = Get-ParamNames $k
        $lack = @($want[$k] | Where-Object { $have -notcontains $_ })
        Assert "$k 의 인자 $($want[$k] -join '·') 가 있음" ($lack.Count -eq 0) ("없음: " + ($lack -join ', '))
    }

    # ══ 10. 옛 문서 이동 ══
    Section '10. 옛 문서 이동'
    $arch = 'docs/archive/2026-12-before-rebuild'
    $baseList = @(Invoke-Git ls-tree -r --name-only $DocsBase -- docs/superpowers/plans docs/superpowers/reviews docs/superpowers/narratives docs/superpowers/mockups)
    $toMove = @(); $toStay = @()
    foreach ($b in $baseList) {
        $m = [regex]::Match($b, '^docs/superpowers/(plans|reviews|narratives|mockups)/(.+)$'); if (-not $m.Success) { continue }
        $sub = $m.Groups[1].Value; $rest = $m.Groups[2].Value
        $date = [regex]::Match($rest, '^(\d{4}-\d{2}-\d{2})').Groups[1].Value
        $old = if ($sub -eq 'mockups') { $rest -eq '2026-12-02-upload-review-page.html' } else { $date -and $date -lt '2026-12-16' }
        if ($old) { $toMove += [pscustomobject]@{ From = $b; To = "$arch/$sub/$rest" } } else { $toStay += $b }
    }
    $mvBad = @(foreach ($x in $toMove) {
            if (Test-Path -LiteralPath (Full $x.From)) { "남아 있음: $($x.From)"; continue }
            if (-not (Test-Path -LiteralPath (Full $x.To))) { "보관 폴더에 없음: $($x.To)"; continue }
            $was = (Invoke-Git rev-parse "${DocsBase}:$($x.From)").Trim()
            if ((Get-BlobHash $x.To) -ne $was) { "내용이 바뀜: $($x.To)" }
        })
    Assert "2026-12-16 이전 plans·reviews·narratives 와 목업 v1 ($($toMove.Count)개)이 내용 그대로 $arch/ 로 옮겨짐" ($toMove.Count -gt 0 -and $mvBad.Count -eq 0) (Show $mvBad)
    $stayBad = @($toStay | Where-Object { -not (Test-Path -LiteralPath (Full $_)) })
    Assert "2026-12-16 파일과 목업 v2 ($($toStay.Count)개)는 제자리에 있음" ($toStay.Count -gt 0 -and $stayBad.Count -eq 0) (Show $stayBad)
    $leftOld = @(Get-RepoFiles @('docs/superpowers/plans', 'docs/superpowers/reviews', 'docs/superpowers/narratives') | Where-Object { $_ -match '/(\d{4}-\d{2}-\d{2})' -and $Matches[1] -lt '2026-12-16' })
    Assert 'docs/superpowers/{plans,reviews,narratives} 에 2026-12-16 이전 파일이 없음' ($leftOld.Count -eq 0) (Show $leftOld)

    # 설계 문서 검토 훅: 이 PC 에 설치된 disciplined-coder 의 spec_review_posttooluse.sh 를 읽기만 하고 입력 JSON 으로 실행한다.
    $ipPath = Join-Path $RealHome '.claude\plugins\installed_plugins.json'
    $dcRoot = $null
    try { $dcRoot = @((Get-Content -LiteralPath $ipPath -Raw -Encoding utf8 | ConvertFrom-Json).plugins.'disciplined-coder@chshin-tools')[0].installPath } catch {}
    $hook = if ($dcRoot) { Join-Path $dcRoot 'hooks\spec_review_posttooluse.sh' } else { '' }
    $bash = Join-Path (Split-Path -Parent (Split-Path -Parent (Get-Command git).Source)) 'bin\bash.exe'
    if (-not $hook -or -not (Test-Path -LiteralPath $hook) -or -not (Test-Path -LiteralPath $bash)) {
        Note "설계 문서 검토 훅 실행 확인하지 못함(훅 $hook, bash $bash 중 없는 것이 있음)"
        Assert '설계 문서 검토 훅을 찾음(이 PC 에 disciplined-coder 설치)' $false
    } else {
        function Invoke-SpecHook($abs) {
            $json = '{"hook_event_name":"PostToolUse","tool_name":"Write","tool_input":{"file_path":"' + ($abs -replace '\\', '/') + '","content":"x"}}'
            $psi = [Diagnostics.ProcessStartInfo]::new($bash)
            $psi.ArgumentList.Add(($hook -replace '\\', '/')); $psi.RedirectStandardInput = $true; $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
            $psi.UseShellExecute = $false; $psi.StandardOutputEncoding = $Utf8; $psi.Environment['CLAUDE_PROJECT_DIR'] = $Repo; $psi.WorkingDirectory = $Repo
            $pr = [Diagnostics.Process]::Start($psi)
            $pr.StandardInput.Write($json); $pr.StandardInput.Close()
            $o = $pr.StandardOutput.ReadToEnd(); $null = $pr.StandardError.ReadToEnd()
            if (-not $pr.WaitForExit(30000)) { $pr.Kill($true); return '(제한 시간 초과)' }
            return $o.Trim()
        }
        $control = Invoke-SpecHook (Join-Path $Repo 'docs\superpowers\plans\zz-test-repo-control.md')
        Assert "대조: 설계 문서 검토 훅이 docs/superpowers/plans 의 마커 없는 문서에는 검토 지시를 냄(훅 $hook)" ($control -match 'spec/plan')
        $archMd = @(Get-RepoFiles @($arch) | Where-Object { $_ -like '*.md' })
        $fired = @($archMd | Where-Object { (Invoke-SpecHook (Full $_)) -ne '' })
        Assert "보관 폴더의 문서 $($archMd.Count)개에서 설계 문서 검토 훅이 작동하지 않음" ($archMd.Count -gt 0 -and $fired.Count -eq 0) (Show $fired)
    }
    Write-Host "저장소 검사(2·3·4·11·12)의 제외 목록: $($Excluded -join ', ')"
    $inArchive = @(Get-RepoFiles @($arch)).Count
    $scannedBad = @($ScanFiles | Where-Object { $_ -like 'docs/archive/*' -or $_ -like 'docs/superpowers/*' })
    Assert "저장소 검사 대상에 보관 폴더·설계 기록 파일이 없음(보관 폴더 파일 $inArchive 개는 제외 목록으로 빠짐)" ($inArchive -gt 0 -and $scannedBad.Count -eq 0) (Show $scannedBad)

    # ══ 11. 문구 정리 ══
    Section '11. 문구 정리'
    $styleTargets = @($NewMd | Where-Object { $_ -notlike '*/copies/*' })
    foreach ($rn in $Rules.style.rules.PSObject.Properties.Name) {
        $rv = $Rules.style.rules.$rn; $re = if ($rv -is [string]) { $rv } else { $rv.pattern }; $unless = if ($rv -is [string]) { $null } else { $rv.unless }
        $hits = @(foreach ($f in $styleTargets) { foreach ($pl in (Get-ProseLines $f)) { if ($pl.Text -match $re -and -not ($unless -and $pl.Text -match $unless)) { "${f}:$($pl.N): $($Matches[0])" } } })
        Assert "새 플러그인 4개 문서에 style-guide 금지 표현 「$rn」 이 없음($($hits.Count)줄)" ($styleTargets.Count -gt 0 -and $hits.Count -eq 0) (Show $hits 10)
    }
    $na = $Rules.style.never_again
    $naFiles = @($ScanFiles | Where-Object { $f = $_; @($na.scope | Where-Object { $f.StartsWith($_) }).Count -gt 0 })
    $naHits = @(foreach ($f in $naFiles) { $n = 0; foreach ($line in ((Read-Text $f) -split "`n")) { $n++; if ($line -match $na.pattern) { "${f}:${n}: $($Matches[0])" } } })
    Assert "컨트롤 타워 파일·README 에 「다시 쓰지 않는 말」이 없음($($naHits.Count)줄)" ($naFiles.Count -gt 0 -and $naHits.Count -eq 0) (Show $naHits 10)

    $reasons = Invoke-PyJson @('reasons', (Full 'plugins/kw-control-tower/hooks/history-guard.py'))
    $pushBad = @(foreach ($p in $reasons.PSObject.Properties) {
            $t = ($p.Value -replace '예:.*$', '') -replace '`[^`]*`', ''
            if ($t -match '(?<![\w-])push(?!\(업로드\))(?![\w-])') { "$($p.Name): $($p.Value)" }
        })
    Assert "history-guard.py 의 거부 문구(_REASON $(@($reasons.PSObject.Properties).Count)개)가 push 를 push(업로드)로 적음(예시 명령 제외)" (-not $reasons.error -and @($reasons.PSObject.Properties).Count -gt 0 -and $pushBad.Count -eq 0) ("$($reasons.error)" + (Show $pushBad))

    $ql = Invoke-PyJson @('docstring', (Full 'plugins/kw-build/skills/building-dashboard-from-excel/scripts/query_link.py'))
    Assert 'query_link.py 머리 설명이 응답을 searching-winus 로 받는다고 하지 않고 copies 의 fetch_manifest.py 를 가리킴' (
        $ql.docstring -and $ql.docstring -notmatch 'searching-winus' -and $ql.docstring -match 'copies|fetch_manifest') ($ql.docstring -split "`n" | Select-String 'response|searching|fetch' | Out-String)

    $xl = Read-Text 'plugins/kw-build/skills/building-dashboard-from-excel/SKILL.md'
    $sec9 = [regex]::Match($xl, '(?ms)^###\s*9\..*?(?=^###\s)').Value
    $sent = [regex]::Match($sec9, '[^.\n]*접속하지 않는 단계[^.\n]*').Value
    $nums = [Collections.Generic.HashSet[int]]::new()
    foreach ($m in [regex]::Matches($sent, '(\d+)\s*~\s*(\d+)\s*단계')) { for ($k = [int]$m.Groups[1].Value; $k -le [int]$m.Groups[2].Value; $k++) { [void]$nums.Add($k) } }
    foreach ($m in [regex]::Matches(($sent -replace '\d+\s*~\s*\d+\s*단계', ''), '(\d+)\s*단계')) { [void]$nums.Add([int]$m.Groups[1].Value) }
    $needS = @(0, 1, 2, 3, 4, 7, 10, 12); $forbid = @(5, 8, 9, 11)
    Assert "엑셀 스킬 9단계 「접속하지 않는 단계」 목록이 0~4·7·10·12단계를 포함하고 5·8·9·11단계를 포함하지 않음(읽은 단계: $(@($nums | Sort-Object) -join ','))" (
        @($needS | Where-Object { -not $nums.Contains($_) }).Count -eq 0 -and @($forbid | Where-Object { $nums.Contains($_) }).Count -eq 0) $sent

    $design = Read-Text 'docs/superpowers/specs/2026-12-16-rebuild-design.md'
    $row5 = [regex]::Match($design, '(?m)^\|\s*`kw-design`\s*을 비활성화[^\r\n]*').Value
    $exp5 = Read-Text 'tests/control_tower/test_migration_real.ps1'
    Assert '설계 8.3 시나리오 5(kw-design 비활성화 PC) 기대값이 시험 기대값 「알림 없음」과 같음' ($row5 -match '알림 없음' -and $exp5 -match '알림 없음') "설계: $row5"

    # ══ 12. 저장소 밖 목록과 스킬 안내 명령 경로 ══
    Section '12. 저장소 밖 목록(읽기만, 집계하지 않음)'
    $oldPathRe = 'kw-(github|devops|dashboard|design|doc-formats)[\\/]'
    foreach ($sf in @('settings.json', 'settings.local.json')) {
        $sp = Join-Path $RealHome ".claude\$sf"
        if (-not (Test-Path -LiteralPath $sp)) { Write-Host "  $sp 없음"; continue }
        $allow = @(); try { $allow = @((Get-Content -LiteralPath $sp -Raw -Encoding utf8 | ConvertFrom-Json).permissions.allow) } catch { Write-Host "  $sp 형식 오류" }
        $oldRules = @($allow | Where-Object { $_ -match $oldPathRe })
        Write-Host "  $sp 의 허용 규칙 $($allow.Count)개 중 이전 플러그인 경로를 쓰는 규칙 $($oldRules.Count)개"
        foreach ($r in $oldRules) { Write-Host "    - $r" }
    }
    $gm = Join-Path $RealHome '.claude\global-memory'
    $gmHits = @(if (Test-Path -LiteralPath $gm) { Get-ChildItem -LiteralPath $gm -Recurse -File -Filter '*.md' | ForEach-Object { $f = $_; Select-String -LiteralPath $f.FullName -Pattern $Rules.old_names.pattern -Encoding utf8 | ForEach-Object { "$($f.FullName.Substring($gm.Length + 1)):$($_.LineNumber): $($_.Line.Trim().Substring(0, [Math]::Min(120, $_.Line.Trim().Length)))" } } })
    Write-Host "  전역 메모리($gm)에서 이전 플러그인 이름이 나오는 줄 $($gmHits.Count)개"
    foreach ($h in $gmHits) { Write-Host "    - $h" }

    Section '12. 스킬 안내 명령 경로(집계)'
    $cmdBad = [Collections.Generic.List[string]]::new(); $cmdCount = 0
    foreach ($f in ($NewFiles | Where-Object { $_ -match '\.(md|py)$' })) {
        $pluginRoot = Full (($f -split '/')[0..1] -join '/')
        $skillM = [regex]::Match($f, '^(plugins/[^/]+/skills/[^/]+)/'); $skillRoot = if ($skillM.Success) { Full $skillM.Groups[1].Value } else { $null }
        $n = 0
        foreach ($line in ((Read-Text $f) -split "`r?`n")) {
            $n++
            if ($line -match "(plugins[\\/])?$oldPathRe(scripts|skills|hooks|lib)") { $cmdBad.Add("${f}:${n}: 이전 플러그인 경로 $($Matches[0])") }
            foreach ($m in [regex]::Matches($line, '\$\{?(CLAUDE_PLUGIN_ROOT|CLAUDE_SKILL_DIR)\}?[\\/]([^\s`"''\)\]<>*|,;]+)')) {
                $base = if ($m.Groups[1].Value -eq 'CLAUDE_PLUGIN_ROOT') { $pluginRoot } else { $skillRoot }
                $rel = $m.Groups[2].Value.TrimEnd('.', ':', '。')
                if (-not $base -or $rel -match '[{}$]') { continue }
                $cmdCount++
                if (-not (Test-Path -LiteralPath (Join-Path $base ($rel -replace '/', '\')))) { $cmdBad.Add("${f}:${n}: $($m.Groups[1].Value)/$rel 없음") }
            }
        }
    }
    Assert "새 플러그인 문서·코드의 경로 변수 경로 $cmdCount 개가 그 플러그인 안에 있고 이전 플러그인 경로를 쓰지 않음" ($cmdCount -gt 0 -and $cmdBad.Count -eq 0) (Show $cmdBad)

    # ══ 13. 실제 claude 확인 검사의 사전 승인 조건(가짜 claude·가짜 홈으로 실행) ══
    Section '13. tests/test_real_claude.ps1 사전 승인 조건'
    $rc = Full 'tests/test_real_claude.ps1'
    if (-not (Test-Path -LiteralPath $rc)) { Assert 'tests/test_real_claude.ps1 이 있음' $false }
    else {
        $fakeHome = Join-Path $Work 'fake home'
        New-Item -ItemType Directory -Force -Path (Join-Path $fakeHome '.claude\plugins') | Out-Null
        foreach ($f in '.claude\settings.json', '.claude\plugins\known_marketplaces.json', '.claude\plugins\installed_plugins.json') { [IO.File]::WriteAllText((Join-Path $fakeHome $f), '{}', $Utf8) }
        [IO.File]::WriteAllText((Join-Path $fakeHome '.claude.json'), '{}', $Utf8)
        $log = Join-Path $Work 'fake-claude.log'
        # 가짜 claude: 인자와 CLAUDE_CONFIG_DIR 를 기록하고 그럴듯한 출력을 낸다. FAKE_CLAUDE_TAMPER 가 있으면 가짜 홈의 settings.json 을 바꾼다.
        $fake = Join-Path $Work 'claude.ps1'
        [IO.File]::WriteAllText($fake, @'
$line = "CFG=$env:CLAUDE_CONFIG_DIR`tARGS=$($args -join ' ')"
Add-Content -LiteralPath $env:FAKE_CLAUDE_LOG -Value $line -Encoding utf8
if ($env:FAKE_CLAUDE_TAMPER) { Set-Content -LiteralPath $env:FAKE_CLAUDE_TAMPER -Value '{"changed":true}' }
if ($args -contains 'validate') { '{"success":true,"manifest":{"errors":[]},"provides":{"skills":[],"hooks":[]}}'; exit 0 }
if ($args -contains 'details') { 'Source: x@inline'; 'Skills (1)  a'; 'Hooks (1)  SessionStart'; exit 0 }
'ROOT=C:/x'; exit 0
'@, [Text.UTF8Encoding]::new($true))
        function Invoke-Rc([string[]]$RcArgs, [hashtable]$Env) {
            $psi = [Diagnostics.ProcessStartInfo]::new((Get-Process -Id $PID).Path)
            foreach ($a in @('-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'Bypass', '-File', $rc) + $RcArgs) { $psi.ArgumentList.Add($a) }
            $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true; $psi.UseShellExecute = $false
            $psi.StandardOutputEncoding = $Utf8; $psi.StandardErrorEncoding = $Utf8
            foreach ($k in $Env.Keys) { $psi.Environment[$k] = $Env[$k] }
            $pr = [Diagnostics.Process]::Start($psi)
            $o = $pr.StandardOutput.ReadToEndAsync(); $e = $pr.StandardError.ReadToEndAsync()
            if (-not $pr.WaitForExit(300000)) { $pr.Kill($true); return [pscustomobject]@{ Code = -1; Out = '(제한 시간 초과)' } }
            return [pscustomobject]@{ Code = $pr.ExitCode; Out = ($o.Result + $e.Result) }
        }
        $common = @('-ClaudeExe', $fake, '-RealHome', $fakeHome)
        $hashBefore = @(Get-ChildItem -LiteralPath $fakeHome -Recurse -File | ForEach-Object { (Get-FileHash -LiteralPath $_.FullName).Hash })
        $r0 = Invoke-Rc ($common + @('-ReportPath', (Join-Path $Work 'r0.md'))) @{ FAKE_CLAUDE_LOG = $log }
        $calls0 = @(if (Test-Path $log) { Get-Content -LiteralPath $log })
        Assert '-Run 없이 실행하면 claude 를 실행하지 않고 실행할 목록만 출력(종료 코드 0)' ($r0.Code -eq 0 -and $calls0.Count -eq 0 -and $r0.Out -match '실행하지 않음') ("종료 $($r0.Code), 호출 $($calls0.Count)`n" + ($r0.Out.Trim() -split "`n" | Select-Object -Last 5 | Out-String))
        $rep1 = Join-Path $Work 'r1.md'
        $r1 = Invoke-Rc ($common + @('-Run', '-ReportPath', $rep1)) @{ FAKE_CLAUDE_LOG = $log }
        $calls1 = @(if (Test-Path $log) { Get-Content -LiteralPath $log })
        $cfgs = @($calls1 | ForEach-Object { [regex]::Match($_, '^CFG=([^\t]*)').Groups[1].Value } | Sort-Object -Unique)
        $tmpRoot = [IO.Path]::GetFullPath([IO.Path]::GetTempPath())
        $cfgOk = $cfgs.Count -ge 1 -and @($cfgs | Where-Object { -not $_ -or -not $_.StartsWith($tmpRoot, [StringComparison]::OrdinalIgnoreCase) -or $_.StartsWith($fakeHome, [StringComparison]::OrdinalIgnoreCase) }).Count -eq 0
        $forbidden = @($calls1 | Where-Object { $_ -match 'ARGS=.*\b(install|uninstall|enable|disable|update|marketplace add|marketplace remove|sync)\b' })
        $hashAfter = @(Get-ChildItem -LiteralPath $fakeHome -Recurse -File | ForEach-Object { (Get-FileHash -LiteralPath $_.FullName).Hash })
        Assert "-Run: 모든 claude 실행($($calls1.Count)회)이 시스템 임시 폴더 아래 CLAUDE_CONFIG_DIR 로만 실행됨" ($calls1.Count -ge 5 -and $cfgOk) (($cfgs -join "`n") + "`n" + ($r1.Out.Trim() -split "`n" | Select-Object -Last 8 | Out-String))
        Assert '-Run: 설치·제거·활성화·비활성화·업데이트·마켓플레이스 등록·동기화 명령을 실행하지 않음' ($calls1.Count -gt 0 -and $forbidden.Count -eq 0) (Show $forbidden)
        Assert '-Run: 플러그인 4개의 plugin details·plugin validate 와 에이전트 경로 변수 확인을 실행함' (
            @('kw-control-tower', 'kw-office', 'kw-data', 'kw-build' | Where-Object { $p = $_; -not ($calls1 | Where-Object { $_ -match 'details' -and $_ -match [regex]::Escape($p) }) }).Count -eq 0 -and
            @($calls1 | Where-Object { $_ -match 'validate' }).Count -ge 4 -and @($calls1 | Where-Object { $_ -match '(-p|--print)\b' }).Count -ge 1) (($calls1 | ForEach-Object { ($_ -split "`t")[1] }) -join "`n")
        Assert '-Run: 가짜 홈의 설정 파일이 바뀌지 않았고 보고서를 씀' ((($hashBefore -join ',') -eq ($hashAfter -join ',')) -and (Test-Path -LiteralPath $rep1))
        Remove-Item -LiteralPath $log -ErrorAction SilentlyContinue
        $r2 = Invoke-Rc ($common + @('-Run', '-ReportPath', (Join-Path $Work 'r2.md'))) @{ FAKE_CLAUDE_LOG = $log; FAKE_CLAUDE_TAMPER = (Join-Path $fakeHome '.claude\settings.json') }
        $calls2 = @(if (Test-Path $log) { Get-Content -LiteralPath $log })
        Assert '-Run: claude 실행 뒤 실제 홈의 settings.json 확인값이 바뀌면 즉시 중단하고 기록함(실행 1회, 종료 코드 0 아님)' ($r2.Code -ne 0 -and $calls2.Count -eq 1 -and $r2.Out -match '중단') ("종료 $($r2.Code), 호출 $($calls2.Count)`n" + ($r2.Out.Trim() -split "`n" | Select-Object -Last 5 | Out-String))
    }
}
finally {
    [Console]::OutputEncoding = $savedOutEnc
    if (Test-Path -LiteralPath $Work) {
        Get-ChildItem -LiteralPath $Work -Recurse -Force -File -ErrorAction SilentlyContinue | ForEach-Object { if ($_.IsReadOnly) { $_.IsReadOnly = $false } }
        Remove-Item -LiteralPath $Work -Recurse -Force -ErrorAction SilentlyContinue
    }
}

Write-Host ''
Write-Host ("PASS={0} FAIL={1}" -f $script:Pass, $script:Fail)
if ($script:Fail -ne 0) { exit 1 }
