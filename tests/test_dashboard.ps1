#Requires -Version 7.0
# Contract tests for the kw-dashboard plugin.
#   pwsh -NoProfile -ExecutionPolicy Bypass -File .\tests\test_dashboard.ps1
#
# The skill guides work inside repos made from KiwoomAX/dashboard-template. The
# template's code comments, types and console warnings already teach the shell;
# the skill carries only what the code cannot say.

$ErrorActionPreference = 'Stop'
$Repo      = Split-Path -Parent $PSScriptRoot
$PluginDir = Join-Path $Repo 'plugins/kw-dashboard'
$SkillDir  = Join-Path $PluginDir 'skills/building-kiwoom-dashboard'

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

$PluginName = 'kw-dashboard'
$PluginId   = 'kw-dashboard@kiwoom-ax'

Write-Host '--- manifests ---'
$pluginJson = Read-JsonOrNull (Join-Path $PluginDir '.claude-plugin/plugin.json')
$mkt        = Read-JsonOrNull (Join-Path $Repo '.claude-plugin/marketplace.json')
$manifest   = Read-JsonOrNull (Join-Path $Repo 'plugins/kw-control-tower/manifest.json')

Assert "plugin.json name is $PluginName" ($pluginJson.name -eq $PluginName)
$entry = $null
if ($mkt -and $mkt.plugins) { $entry = @($mkt.plugins) | Where-Object { $_.name -eq $PluginName } | Select-Object -First 1 }
Assert "the marketplace ships $PluginName" ($null -ne $entry)
Assert 'the plugin source is an in-repo path' ($null -ne $entry -and $entry.source -eq './plugins/kw-dashboard')
Assert 'both descriptions are the same text' ($null -ne $pluginJson.description -and $null -ne $entry -and $pluginJson.description -eq $entry.description)
Assert 'plugin.json carries no version (commit-based auto update)' ($null -ne $pluginJson -and $null -eq $pluginJson.PSObject.Properties['version'])
Assert "the control tower suggests $PluginId" ($null -ne $manifest -and @($manifest.suggested) -contains $PluginId)

Write-Host '--- skill ---'
$md = Join-Path $SkillDir 'SKILL.md'
Assert 'SKILL.md ships' (Test-Path $md)
$text = Read-TextOrEmpty $md
$name = ([regex]::Match($text, '(?m)^name:\s*(\S+)\s*$')).Groups[1].Value
Assert 'frontmatter name matches the folder' ($name -eq 'building-kiwoom-dashboard')
$desc = ([regex]::Match($text, '(?m)^description:\s*(.+)$')).Groups[1].Value
Assert 'description says when to open the skill' ($desc -match '^Use when ')
# A plain YAML scalar ends at ": " or " #"; the rest of the description would be lost.
Assert 'description is a safe plain scalar' (-not ($desc -match ': | #'))

# A reference file that SKILL.md does not link is never opened.
$refs = @('migrating-existing-dashboard.md', 'adopting-feature-repo.md')
foreach ($ref in $refs) {
    Assert "$ref ships" (Test-Path (Join-Path $SkillDir $ref))
    Assert "SKILL.md links $ref" ($text -match [regex]::Escape("]($ref)"))
}
$refText = @($refs | ForEach-Object { Read-TextOrEmpty (Join-Path $SkillDir $_) }) -join "`n"
$allText = $text + "`n" + $refText

Assert 'no skill file points at a personal skills folder' (-not ($allText -match '~/\.claude'))
Assert 'no skill file calls python3' (-not ($allText -match '\bpython3\b'))
Assert 'skill documents carry no build-history notes' (-not ($allText -match '\b20\d\d-\d\d-\d\d\b|\(실측|실측\)|쓰던 때|섞여 있던'))

# The skill starts people from the template repo and hands deploys to the
# deploy skill. Both names must stay real.
Assert 'the skill names the template repo' ($text -match 'KiwoomAX/dashboard-template')
Assert 'the deploy skill it hands off to ships in this marketplace' (
    ($allText -match 'deploying-kiwoom-service') -and
    (Test-Path (Join-Path $Repo 'plugins/kw-devops/skills/deploying-kiwoom-service/SKILL.md')))

# Moving a feature repo into a dashboard runs on scripts the procedure calls.
# Each one carries a --check self test on throwaway git repos.
$adoptText = Read-TextOrEmpty (Join-Path $SkillDir 'adopting-feature-repo.md')
foreach ($s in @('check_central.py', 'check_feature.py', 'import_feature.py', 'resume_state.py', 'cleanup_check.py')) {
    $py = Join-Path $SkillDir "scripts/$s"
    Assert "$s ships" (Test-Path $py)
    Assert "adopting-feature-repo.md calls $s through CLAUDE_SKILL_DIR" ($adoptText -match [regex]::Escape('${CLAUDE_SKILL_DIR}/scripts/' + $s))
    $null = & python $py --check 2>&1 | Out-String
    Assert "$s --check passes" ($LASTEXITCODE -eq 0)
}
# kw-github keeps its own copy of the dashboard structure; a drift makes its boundary check reject what this skill aligned.
$sharedRepo = Join-Path $Repo 'plugins/kw-github/scripts/shared_repo.py'
if (Test-Path $sharedRepo) {
    $same = 'import sys; sys.path[:0] = sys.argv[1:3]; import intake_common as a, shared_repo as b; ' +
            'sys.exit(0 if list(a.STRUCTURE_FILES) == list(b.STRUCTURE_FILES) and (a.FE_FEATURES, a.BE_FEATURES) == (b.FRONT, b.BACK) else 1)'
    $null = & python -c $same (Join-Path $SkillDir 'scripts') (Split-Path -Parent $sharedRepo) 2>&1 | Out-String
    Assert 'kw-github shares the structure files and feature folders' ($LASTEXITCODE -eq 0)
}
# Menu entries no longer need a division sign-off; the auto-register template took that step away.
Assert 'SKILL.md no longer asks for a division sign-off on menu entries' (-not ($text -match '본부 승인'))

Write-Host '--- explaining-code-flow ---'
# The flow skill runs a repo on this PC, captures its screens and renders a guide
# page. Its three scripts each carry a --check self test.
$FlowDir  = Join-Path $PluginDir 'skills/explaining-code-flow'
$flowMd   = Join-Path $FlowDir 'SKILL.md'
$flowText = Read-TextOrEmpty $flowMd
Assert 'explaining-code-flow SKILL.md ships' (Test-Path $flowMd)
Assert 'its frontmatter name matches the folder' (([regex]::Match($flowText, '(?m)^name:\s*(\S+)\s*$')).Groups[1].Value -eq 'explaining-code-flow')
$flowDesc = ([regex]::Match($flowText, '(?m)^description:\s*(.+)$')).Groups[1].Value
Assert 'its description says when to open the skill' ($flowDesc -match '^Use when ')
Assert 'its description is a safe plain scalar' (-not ($flowDesc -match ': | #'))
foreach ($ref in @('analysis-prompt.md', 'tips-prompt.md', 'areas-prompt.md')) {
    Assert "$ref ships" (Test-Path (Join-Path $FlowDir $ref))
    Assert "SKILL.md links $ref" ($flowText -match [regex]::Escape("]($ref)"))
}
foreach ($s in @('render.py', 'run_repo.py', 'capture.py', 'draw_boxes.py')) {
    $py = Join-Path $FlowDir "scripts/$s"
    Assert "$s ships" (Test-Path $py)
    Assert "SKILL.md calls $s through CLAUDE_SKILL_DIR" ($flowText -match [regex]::Escape('${CLAUDE_SKILL_DIR}/scripts/' + $s))
    $null = & python $py --check 2>&1 | Out-String
    Assert "$s --check passes" ($LASTEXITCODE -eq 0)
}
Assert 'movie_template.html ships' (Test-Path (Join-Path $FlowDir 'scripts/movie_template.html'))
Assert 'manual_template.html ships' (Test-Path (Join-Path $FlowDir 'scripts/manual_template.html'))
Assert 'SKILL.md renders both pages into the output folder' ($flowText -match [regex]::Escape('render.py" <레포>/docs/code-flow/flow.json --out-dir <레포>/docs/code-flow'))
Assert 'the flow skill matches items against scenes and tips' ($flowText -match '\| 설명 대조 검토 \|')
Assert 'the flow skill checks each scene against its captures' ($flowText -match '\| 장면 · 화면 대조 \|')
Assert 'the merge table carries step frames' ($flowText -match [regex]::Escape('scenes.<id>.frames'))
$analysisText = Get-Content -Raw -Encoding UTF8 (Join-Path $FlowDir 'analysis-prompt.md')
Assert 'analysis links flow actions to capture steps' ($analysisText -match '`step`')
Assert 'analysis picks the whole result range as the end target' ($analysisText -match '범위 전체')
Assert 'its description names the user manual' ($flowDesc -match '사용자 설명서')
Assert 'the plugin description names the user manual' ($pluginJson.description -match '사용자 설명서')
$flowAll = (Get-ChildItem $FlowDir -Filter *.md | ForEach-Object { [IO.File]::ReadAllText($_.FullName) }) -join "`n"
Assert 'no flow skill file calls python3' (-not ($flowAll -match '\bpython3\b'))
Assert 'no flow skill file points at a personal skills folder' (-not ($flowAll -match '~/\.claude'))
Assert 'flow skill documents carry no build-history dates' (-not ($flowAll -match '\b20\d\d-\d\d-\d\d\b'))
$flowPy = (Get-ChildItem (Join-Path $FlowDir 'scripts') -Filter *.py | ForEach-Object { [IO.File]::ReadAllText($_.FullName) }) -join "`n"
Assert 'no user-facing script message says Docker' (-not ($flowPy -match '(RepoError|print)\(f?"[^"]*[Dd]ocker'))
Assert 'the plugin description names the flow skill' ($pluginJson.description -match 'explaining-code-flow')
$tipsText = Read-TextOrEmpty (Join-Path $FlowDir 'tips-prompt.md')
Assert 'tips are graded core or ref' ($tipsText -match '`core`' -and $tipsText -match '`ref`')
Assert 'tips carry no fixed count per scene' (-not ($tipsText -match '\d개 (안팎|이하)'))
Assert 'the flow skill reviews the feature order' ($flowText -match '\| 순서 검토 \|')
Assert 'the flow skill reviews the tips' ($flowText -match '\| 알아 둘 점 검토 \|')
$tpl = Read-TextOrEmpty (Join-Path $FlowDir 'scripts/movie_template.html')
Assert 'the template shows chatbot features as in development' ($tpl -match '챗봇 기능 안내는 개발 중입니다')

Write-Host '--- explaining-excel-cell ---'
# The explainer runs its own scripts with uv; every file SKILL.md runs must ship.
$ExDir  = Join-Path $PluginDir 'skills/explaining-excel-cell'
$exText = Read-TextOrEmpty (Join-Path $ExDir 'SKILL.md')
Assert 'explainer SKILL.md ships' ($exText -ne '')
Assert 'explainer frontmatter name matches the folder' (([regex]::Match($exText, '(?m)^name:\s*(\S+)\s*$')).Groups[1].Value -eq 'explaining-excel-cell')
$exDesc = ([regex]::Match($exText, '(?m)^description:\s*(.+)$')).Groups[1].Value
Assert 'explainer description says when to open the skill' ($exDesc -match '^Use when ')
Assert 'explainer description is a safe plain scalar' (-not ($exDesc -match ': | #'))
# Claude does not open the explainer on its own; a person runs it as a slash command.
Assert 'explainer opens only as a slash command' ($exText -match '(?m)^disable-model-invocation:\s*true\s*$')
foreach ($f in @('scripts/explain_cell.py', 'scripts/formula_segments.py', 'scripts/query_sources.py',
                 'scripts/trace_cells.py', 'scripts/capture_views.py', 'scripts/tables.py', 'scripts/plain_text.py', 'scripts/sources.py',
                 'scripts/checks.py', 'scripts/facts.py', 'scripts/requirements.txt', 'assets/explain_view.html', 'assets/three_stage_view.html')) {
    Assert "explainer ships $f" (Test-Path (Join-Path $ExDir $f))
}
Assert 'explainer runs scripts through uv, not python3' (($exText -match 'uv run') -and -not ($exText -match '\bpython3\b'))
Assert 'explainer carries no build-history notes' (-not ($exText -match '\b20\d\d-\d\d-\d\d\b|~/\.claude'))
Assert 'the plugin description names the explainer' ($pluginJson.description -match 'explaining-excel-cell')
Assert 'explainer ships scripts/definitions.py' (Test-Path (Join-Path $ExDir 'scripts/definitions.py'))
Assert 'the explainer documents the facts run' ($exText -match '--facts')
foreach ($page in @('explain_view.html', 'three_stage_view.html')) {
    $view = Read-TextOrEmpty (Join-Path $ExDir "assets/$page")
    Assert "$page has the day and night buttons" (($view -match 'aria-label="낮"') -and ($view -match 'aria-label="밤"'))
}
foreach ($k in @('settings', 'refresh_unit', 'allow_today', 'definitions', '--replace', '표 밖 셀', '소계')) {
    Assert "explainer SKILL.md explains $k" ($exText -match $k)
}

Write-Host '--- building-dashboard-from-excel ---'
$BxDir  = Join-Path $PluginDir 'skills/building-dashboard-from-excel'
$bxText = Read-TextOrEmpty (Join-Path $BxDir 'SKILL.md')
Assert 'excel dashboard SKILL.md ships' ($bxText -ne '')
Assert 'excel dashboard frontmatter name matches the folder' (([regex]::Match($bxText, '(?m)^name:\s*(\S+)\s*$')).Groups[1].Value -eq 'building-dashboard-from-excel')
$bxDesc = ([regex]::Match($bxText, '(?m)^description:\s*(.+)$')).Groups[1].Value
Assert 'excel dashboard description says when to open the skill' ($bxDesc -match '^Use when ')
Assert 'excel dashboard description is a safe plain scalar' (-not ($bxDesc -match ': | #'))
Assert 'excel dashboard ships requirements.txt' (Test-Path (Join-Path $BxDir 'scripts/requirements.txt'))
Assert 'the excel dashboard template draws no summary rows' (-not (Test-Path (Join-Path $BxDir 'templates/frontend/summary.ts')) -and -not ((Get-Content -Raw (Join-Path $BxDir 'templates/frontend/ExcelFeaturePage.tsx')) -match 'ummar'))
Assert 'the excel dashboard template has no summary formula module' (-not (Test-Path (Join-Path $BxDir 'templates/backend/summary_expr.py')))
foreach ($k in @('출처 설명', '표 정의', '등록 요청', 'query_requests.md', '응용화면', '구조 변경', '로그인 토큰', 'table_plan.json')) {
    Assert "excel dashboard SKILL.md explains $k" ($bxText -match $k)
}
$bxReadme = Read-TextOrEmpty (Join-Path $BxDir 'templates/README.md')
$bxCalc   = Read-TextOrEmpty (Join-Path $BxDir 'calc-guide.md')
# The flow reviews the result tables in Excel before anything is stored in the sandbox; the wording comes from the design.
foreach ($k in @('작업할 엑셀의 실제 업데이트 프로세스를 설명해 주시면 분석에 도움이 됩니다', '--facts', 'table_plan.py check', '이렇게 저장할까요',
                 'HANDOFF-', '등록 뒤에 이어서 하기를 권장합니다', '새 구조를 임시로 만들어 계산 결과를 엑셀에 저장했습니다', '샌드박스(AX DB)에 저장할까요?')) {
    Assert "excel dashboard SKILL.md says $k" ($bxText.Contains($k))
}
foreach ($k in @('영문 이름을 정해 주세요', 'PC 저장', '화면 코드는 고치지 않는다')) {
    Assert "excel dashboard SKILL.md no longer says $k" (-not $bxText.Contains($k))
}
Assert 'the excel dashboard template README lets developers change copied code' (-not $bxReadme.Contains('복사한 코드를 고치지 않는다'))
Assert 'the excel dashboard template README keeps the module name limit' ($bxReadme.Contains('모듈 이름이 같아서'))
Assert 'the calc guide returns statistics tables' ($bxCalc.Contains('통계 표') -and -not $bxCalc.Contains('summaries'))
Assert 'excel dashboard runs scripts through uv, not python3' (($bxText -match 'uv run') -and -not ($bxText -match '\bpython3\b'))
Assert 'the plugin description names the excel dashboard skill' ($pluginJson.description -match 'building-dashboard-from-excel')

Write-Host '--- extracting-excel-queries ---'
# The query extractor ships every script SKILL.md runs, and not the macro rebuild tool.
$QxDir  = Join-Path $PluginDir 'skills/extracting-excel-queries'
$qxText = Read-TextOrEmpty (Join-Path $QxDir 'SKILL.md')
Assert 'extractor SKILL.md ships' ($qxText -ne '')
Assert 'extractor frontmatter name matches the folder' (([regex]::Match($qxText, '(?m)^name:\s*(\S+)\s*$')).Groups[1].Value -eq 'extracting-excel-queries')
$qxDesc = ([regex]::Match($qxText, '(?m)^description:\s*(.+)$')).Groups[1].Value
Assert 'extractor description says when to open the skill' ($qxDesc -match '^Use when ')
Assert 'extractor description is a safe plain scalar' (-not ($qxDesc -match ': | #'))
Assert 'extractor opens only as a slash command' ($qxText -match '(?m)^disable-model-invocation:\s*true\s*$')
foreach ($f in @('scripts/extract_queries.py', 'scripts/source_rules.py', 'scripts/_classify.py', 'scripts/_index.py',
                 'scripts/_model.py', 'scripts/_mquery.py', 'scripts/_ooxml.py', 'scripts/_secrets.py', 'scripts/_vba.py',
                 'scripts/_vba_scan.py', 'scripts/_vba_sql.py', 'scripts/_xls.py', 'scripts/requirements.txt')) {
    Assert "extractor ships $f" (Test-Path (Join-Path $QxDir $f))
}
Assert 'extractor does not ship the macro rebuild tool' (-not (Test-Path (Join-Path $QxDir 'scripts/rebuild_unlocked.py')) -and -not (Test-Path (Join-Path $QxDir 'scripts/rebuild.ps1')))
Assert 'extractor runs scripts through uv, not python3' (($qxText -match 'uv run') -and -not ($qxText -match '\bpython3\b'))
Assert 'the plugin description names the extractor' ($pluginJson.description -match 'extracting-excel-queries')

Write-Host '--- converting-excel-queries ---'
# The converter ships every script SKILL.md runs, and the shared macro never stores a key.
$CxDir  = Join-Path $PluginDir 'skills/converting-excel-queries'
$cxText = Read-TextOrEmpty (Join-Path $CxDir 'SKILL.md')
Assert 'converter SKILL.md ships' ($cxText -ne '')
Assert 'converter frontmatter name matches the folder' (([regex]::Match($cxText, '(?m)^name:\s*(\S+)\s*$')).Groups[1].Value -eq 'converting-excel-queries')
$cxDesc = ([regex]::Match($cxText, '(?m)^description:\s*(.+)$')).Groups[1].Value
Assert 'converter description says when to open the skill' ($cxDesc -match '^Use when ')
Assert 'converter description is a safe plain scalar' (-not ($cxDesc -match ': | #'))
Assert 'converter opens only as a slash command' ($cxText -match '(?m)^disable-model-invocation:\s*true\s*$')
foreach ($f in @('macro-guide.md', 'assets/DBGatewayCommon.bas', 'scripts/_workbook.py', 'scripts/inspect_usage.py', 'scripts/compare.py', 'scripts/convert.ps1', 'scripts/save_reply.py')) {
    Assert "converter ships $f" (Test-Path (Join-Path $CxDir $f))
}
$cxMacro = Read-TextOrEmpty (Join-Path $CxDir 'assets/DBGatewayCommon.bas')
Assert 'converter macro reads the key from the environment only' (($cxMacro -match 'EnvValue\("KIWOOM_ACCESS_KEY"\)') -and -not ($cxMacro -match 'kwam_'))
# Environ only sees values from when Excel started, so a test cannot point the macro at a fake gateway.
Assert 'converter macro reads the environment through Windows, not Environ' (($cxMacro -match 'GetEnvironmentVariableW') -and -not ($cxMacro -match '(?m)^[^'']*\bEnviron\$?\('))
# A workbook module may declare Public Year or Month, which would shadow the VBA function.
Assert 'converter macro calls date functions through VBA' (($cxMacro -match 'VBA\.Year\(') -and -not ($cxMacro -match '(?m)^[^'']*(?<![\w.])(Year|Month|Day)\('))
# The AX gateway certificate is not trusted by company PCs, so the macro skips the check for that address.
Assert 'converter macro calls the AX gateway and skips its untrusted certificate' (($cxMacro -match 'DEFAULT_URL As String = "https://115\.71\.30\.60/dbgateway"') -and ($cxMacro -match 'IGNORE_CERT_ERRORS As Long = 13056') -and ($cxMacro -match 'http\.Option\(4\) = IGNORE_CERT_ERRORS'))
Assert 'converter macro does not follow redirects with the key' ($cxMacro -match 'Option\(6\) = False')
# Each workbook macro would otherwise write its own splitting code, and a hard-coded 30 stops following the gateway.
Assert 'converter macro splits lists and periods over the limit' (($cxMacro -match 'Public Function DBGatewayRowsByList\(') -and ($cxMacro -match 'Public Function DBGatewayRowsByPeriod\('))
Assert 'converter macro reads split limits from the gateway, not a constant' (($cxMacro -match '/winus/manifest/queries/') -and ($cxMacro -match '"max_items"') -and ($cxMacro -match '"max_days_between"'))
Assert 'converter macro stops before calling one query more than 50 times' ($cxMacro -match 'MAX_CALLS As Long = 50')
Assert 'converter macro tells source-time refusals after the first chunk apart' (($cxMacro -match '"""source_time_exceeded"""') -and ($cxMacro -match 'SOURCE_TIME_EXCEEDED And k > 1'))
# Excel writes only to visible rows on a filtered sheet, so a write must clear filters first and read the values back.
Assert 'converter macro clears filters before writing and restores them' (($cxMacro -match 'Private Sub ClearFilters\(') -and ($cxMacro -match '(?s)ClearFilters tbl\.Parent, filters.*?WriteColumn .*?RestoreFilters filters'))
Assert 'converter macro reads written values back' ($cxMacro -match '(?s)area\.Value2 = sent\s+back = ColumnValues\(area, False\).*?SameValue\(')
$cxConvert = Read-TextOrEmpty (Join-Path $CxDir 'scripts/convert.ps1')
Assert 'converter keeps connections until every table was written in a test' (($cxConvert -match "'tables'") -and ($cxConvert -match 'Get-TablesNotTested \$p'))
# Saved replies are a test-only switch. An environment variable could turn it on for an employee by accident.
Assert 'converter macro uses saved replies only when the test turns them on' (($cxMacro -match 'Public Sub DBGatewayUseReplies\(') -and -not ($cxMacro -match 'replyFolder = EnvValue'))
$cxGuide = Read-TextOrEmpty (Join-Path $CxDir 'macro-guide.md')
Assert 'macro guide writes results only through the shared functions' (($cxGuide -match 'DBGatewayWriteTable') -and ($cxGuide -match 'DBGatewayFailText') -and -not ($cxGuide -match '(?m)^\s*[^\s|`-].*\.(Value2|Formula) = '))
Assert 'macro guide tells when to use the split functions' (($cxGuide -match 'DBGatewayRowsByList') -and ($cxGuide -match 'DBGatewayRowsByPeriod'))
$cxPs = [IO.File]::ReadAllBytes((Join-Path $CxDir 'scripts/convert.ps1'))
Assert 'convert.ps1 keeps its BOM for Windows PowerShell 5' ($cxPs[0] -eq 0xEF -and $cxPs[1] -eq 0xBB -and $cxPs[2] -eq 0xBF)
Assert 'the plugin description names the converter' ($pluginJson.description -match 'converting-excel-queries')

# 마켓플레이스 전체 검증은 tests/test_control_tower.ps1 이 한 번 실행한다.

Write-Host ''
Write-Host ("PASS={0} FAIL={1}" -f $script:Pass, $script:Fail)
if ($script:Fail -ne 0) { exit 1 }
