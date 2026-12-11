# 전역 메모리와 CLAUDE.md 원문 정리 구현 계획

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** kw-control-tower 가 전역 CLAUDE.md 의 블록 밖 원문을 지우고 클로드가 전역 메모리로 옮기게 하며, 클로드의 전역 CLAUDE.md 편집을 거부한다.

**Architecture:** 판정 함수는 `scripts/claude-md-rules.ps1` 하나에 두고 동기화·세션 점검 훅·삭제 스크립트가 불러온다. 동기화 6단계는 잠금 안에서 삭제(`claude-md-clean.ps1` 의 함수) → 수리(AX 블록, 전역 메모리 블록, 빈 목차) 순서로 실행한다. 세션 점검 훅은 판정만 하고 파일을 고치지 않으며, `Send-Hook` 에서 `_옮길내용` 폴더를 보고 클로드에게 이전 지시를 준다. 새 PreToolUse 훅이 Edit·Write·MultiEdit 를 거부한다.

**Tech Stack:** PowerShell 7(pwsh), 클로드 코드 훅(JSON 입출력), 시험은 `tests/test_control_tower.ps1` 의 `Check` 방식.

**Spec:** `docs/superpowers/specs/2026-12-11-global-memory-design.md`

## Global Constraints

- 실행 환경은 Windows 의 pwsh 7 이다. 시험은 `pwsh -File tests\test_control_tower.ps1` 로 실행한다.
- 문서·주석·화면 문구는 `docs/style-guide.md` 의 용어표를 따른다(시작 표시 줄, 끝 표시 줄, 동기화, 세션 점검 훅, 백업 등).
- 세션 점검 훅은 기록 파일 2개 외에는 파일을 고치지 않는다(시험 `훅이 아무 파일도 고치지 않는다`). 이름 바꾸기와 전역 메모리 쓰기는 클로드나 동기화가 한다.
- 세션 점검 훅에 외부 프로그램 호출이나 네트워크를 새로 넣지 않는다.
- 전역 설정 폴더는 `%USERPROFILE%\.claude` 로 고정한다(`CLAUDE_CONFIG_DIR` 미지원).
- 전역 CLAUDE.md 를 고치는 코드는 기존 잠금 폴더(`$target.lock`)와 `.gate` 폴더 안에서만 실행한다.
- 고치기 전 파일은 `~/.claude/kw-control-tower-backups/CLAUDE.md.<yyyyMMdd-HHmmss>.bak` 로 남긴다. 기존 `CLAUDE.md.bak` 도 그대로 쓴다.
- 지운 줄은 `~/.claude/global-memory/_옮길내용/<yyyyMMdd-HHmmss>.md` 에 남긴다.
- 전역 메모리 블록 문구는 정확히 아래 세 줄이다.
  ```
  # BEGIN global-memory (자동 생성 블록이므로 직접 고치지 마십시오)
  @global-memory/MEMORY.md
  # END global-memory
  ```
- 빈 목차 `MEMORY.md` 의 내용은 정확히 `# 전역 메모리 목차` 한 줄이다.
- 배포(버전 올리기, PR, 병합)는 이 계획에 넣지 않는다. kw-plugins 세션에 의뢰한다.

## Review Focus

- BOM 이 있거나 CRLF 와 LF 가 섞인 CLAUDE.md: 판정이 같고, 결과 파일은 원래 줄바꿈 방식을 따른다. 시험은 Task 1 에 둔다.
- 표시 줄 앞뒤 공백 변형(`#   BEGIN AX`, 끝에 공백): 블록으로 알아본다. 시험은 Task 1 에 둔다.
- 블록 안에 다른 `# BEGIN` 이 끼어 있는 파일: 바깥 블록을 유지하고 안쪽 줄을 블록 안 원문으로 알린다(지우지 않는다). 시험은 Task 1 에 둔다.
- 파일이 없거나 비어 있는 상태: 삭제는 아무것도 하지 않고, 수리가 두 블록을 만든다. 시험은 Task 3 에 둔다.
- 처리하지 않은 파일과 `.처리중` 파일, `.done` 파일이 섞인 `_옮길내용` 폴더: 처리하지 않은 파일과 하루가 지난 `.처리중` 파일만 나열한다. 시험은 Task 4 에 둔다.

---

### Task 1: 판정 함수

**Files:**
- Create: `plugins/kw-control-tower/scripts/claude-md-rules.ps1`
- Test: `tests/test_control_tower.ps1` (새 절 `CLAUDE.md 판정`)

**Interfaces:**
- Produces:
  - `Get-ClaudeMdVerdict([string]$Text) -> [pscustomobject]` 속성: `Kept`([string], 남길 내용. 원래 줄바꿈 방식, 블록 사이 빈 줄은 하나), `Removed`([string[]], 지울 줄. 빈 줄 제외), `LooseImports`([string[]], 블록 밖 `@import` 줄), `DirtyBlocks`([string[]], 안에 원문이 있는 블록 이름), `NewLine`([string], "`r`n" 또는 "`n")
  - `Get-GlobalMemoryBlock() -> [string]` (Global Constraints 의 세 줄, "`n" 으로 연결)
  - `Get-PendingMoves([string]$Dir, [datetime]$Now) -> [string[]]` 처리할 `_옮길내용` 파일의 전체 경로. 대상은 이름이 `^\d{8}-\d{6}\.md$` 인 파일과, 이름이 `.처리중` 으로 끝나고 수정 시각이 `$Now` 보다 1일 넘게 이전인 파일. 폴더가 없으면 빈 배열. 파일을 고치지 않는다.
- 판정 규칙: 시작 표시 줄 `^\s*#\s*BEGIN\s+(\S+)`, 끝 표시 줄 `^\s*#\s*END\s+(\S+)`, 이름은 첫 단어. `@import` 줄은 `^\s*@\S+`. 짝 없는 표시 줄은 `Removed`. BOM 은 판정 전에 뗀다.

- [ ] **Step 1: 실패하는 시험 작성** — 새 절에서 `. (Join-Path $plugin 'scripts\claude-md-rules.ps1')` 후:
  - `Check '블록 밖 원문을 지울 줄로 고른다'`: 입력 `"# BEGIN AX 설치 (x)`n@kw-ax/claude-md-ko.md`n# END AX 설치`n`n# 메모`n내용`n"` → `Removed` 가 `@('# 메모','내용')`, `Kept` 에 `@kw-ax/claude-md-ko.md` 포함, `내용` 미포함.
  - `Check '블록 밖 @import 줄은 남기고 알린다'`: `"@notes/a.md`n본문`n"` → `Removed` 가 `@('본문')`, `LooseImports` 가 `@('@notes/a.md')`.
  - `Check '블록 안 원문은 남기고 블록 이름을 알린다'`: `"# BEGIN foo (x)`n@a.md`n원문`n# END foo`n"` → `Removed.Count -eq 0`, `DirtyBlocks` 가 `@('foo')`.
  - `Check '짝 없는 시작 표시 줄은 지우고 뒤 @import 는 남긴다'`: `"# BEGIN AX 설치`n@kw-ax/claude-md-ko.md`n"` → `Removed` 가 `@('# BEGIN AX 설치')`, `LooseImports` 에 `@kw-ax/claude-md-ko.md`.
  - `Check '짝 없는 끝 표시 줄은 지운다'`: `"# END foo`n"` → `Removed` 가 `@('# END foo')`.
  - `Check '공백 변형 표시 줄도 블록으로 본다'`: `"#   BEGIN disciplined-coder (managed — do not edit)  `n@x.md`n#END disciplined-coder (managed — do not edit)`n"` → `Removed.Count -eq 0`.
  - `Check '블록 안에 낀 시작 표시 줄은 블록 안 원문이다'`: `"# BEGIN a`n# BEGIN b`n@x.md`n# END b`n# END a`n"` → `Removed.Count -eq 0`, `DirtyBlocks -contains 'a'`.
  - `Check 'CRLF 와 BOM 이 있어도 판정이 같고 CRLF 를 유지한다'`: BOM + CRLF 입력의 `Removed` 가 LF 입력과 같고 `NewLine -eq "`r`n"`, `Kept` 에 "`r`n" 포함·단독 "`n" 없음.
  - `Check '다시 판정해도 Kept 가 같다'`: 임의 입력의 `Kept` 를 다시 판정한 `Kept` 와 같고 `Removed.Count -eq 0`.
  - `Check '전역 메모리 블록 문구'`: `Get-GlobalMemoryBlock` 이 세 줄과 같다.
  - `Check '처리할 파일: 시각 이름 파일과 하루 지난 .처리중 만 고른다'`: 임시 폴더에 `20261211-090000.md`, `20261210-090000.md.처리중`(수정 시각 2일 전), `20261211-100000.md.처리중`(지금), `20261209-090000.md.done`, `메모.md` → 결과가 앞의 두 파일.

- [ ] **Step 2: 실행해 실패 확인** — `pwsh -File tests\test_control_tower.ps1` → 새 절 `FAIL`(파일 없음).
- [ ] **Step 3: `claude-md-rules.ps1` 에 두 함수 구현.** 줄 단위 상태 기계 하나(열린 블록 이름, 블록 버퍼). 파일 맨 위 주석에 동기화·세션 점검 훅·삭제 스크립트가 함께 쓴다고 적는다.
- [ ] **Step 4: 실행해 통과 확인** — 새 절 모두 `ok`.
- [ ] **Step 5: Commit** — `git commit -m "feat(kw-control-tower): CLAUDE.md 블록 판정 함수"`

### Task 2: 삭제 스크립트

**Files:**
- Create: `plugins/kw-control-tower/scripts/claude-md-clean.ps1`
- Test: `tests/test_control_tower.ps1` (새 절 `CLAUDE.md 삭제 스크립트`)

**Interfaces:**
- Consumes: `Get-ClaudeMdVerdict` (Task 1). 스크립트 맨 위에서 같은 폴더의 `claude-md-rules.ps1` 을 dot-source 한다.
- Produces: `Invoke-ClaudeMdClean -Target <string> -BackupDir <string> -MoveDir <string> [-WhatIfOnly] -> [string[]]` (결과 줄). 잠금은 잡지 않는다(호출하는 쪽이 잡는다). 단독 실행(`pwsh -File claude-md-clean.ps1`)은 `%USERPROFILE%\.claude` 기준 미리보기만 하고, `-Apply` 를 줄 때만 쓴다.
- 결과 줄 문구(정확히):
  - 지운 줄이 있을 때: `전역 CLAUDE.md 에서 직접 쓴 내용 {N}줄을 지웠습니다. 클로드가 전역 메모리로 옮깁니다. 지운 내용: {옮길내용 파일 경로}` (설계 문서의 사용자 화면 문구. 동기화 결과 줄로 세션 점검 훅이 화면에 낸다)
  - `LooseImports` 마다: `CLAUDE.md 의 표시 줄 없는 @import 줄은 그대로 두었습니다: {줄}`
  - `DirtyBlocks` 마다: `CLAUDE.md 의 {이름} 블록 안에 원문이 있어 그대로 두었습니다. 그 플러그인에서 고칠 문제입니다.`
- `_옮길내용` 파일 첫 줄: `<!-- {Target} 에서 {yyyy-MM-dd HH:mm:ss} 에 지운 원문 -->`, 그 뒤 빈 줄, 지운 줄들.

- [ ] **Step 1: 실패하는 시험 작성** — 가짜 홈 폴더에 CLAUDE.md 를 만들고 함수를 직접 호출:
  - `Check '삭제: 원문을 지우고 옮길내용과 시각 백업에 남긴다'`: 실행 뒤 대상에 원문 없음, `MoveDir` 에 `*.md` 1개이고 원문 포함, `BackupDir` 에 `CLAUDE.md.*.bak` 1개이고 원래 내용과 같음, 결과 줄이 `직접 쓴 내용 2줄을 지웠습니다` 를 포함.
  - `Check '삭제: 다른 플러그인 블록은 그대로다'`: disciplined-coder 블록(@import 2줄)과 credit-report 블록이 실행 뒤 글자 그대로 있다.
  - `Check '삭제: 지울 것이 없으면 파일·백업·옮길내용을 만들지 않는다'`: 블록만 있는 파일의 수정 시각이 그대로, 두 폴더가 비어 있다.
  - `Check '삭제: 미리보기는 아무것도 바꾸지 않는다'`: `-WhatIfOnly` 로 실행 뒤 파일 해시가 같고 두 폴더가 비어 있다.
  - `Check '삭제: 단독 실행은 -Apply 없이 쓰지 않는다'`: `USERPROFILE` 을 가짜 홈으로 두고 `pwsh -File claude-md-clean.ps1` 실행 뒤 파일 해시가 같다.
- [ ] **Step 2: 실행해 실패 확인.**
- [ ] **Step 3: 구현.** 쓰기는 `[System.IO.File]::WriteAllText(..., UTF8 BOM 없음)`. 쓴 뒤 다시 판정해 `Removed.Count -ne 0` 이면 백업 경로를 적은 예외를 던진다.
- [ ] **Step 4: 실행해 통과 확인.**
- [ ] **Step 5: Commit** — `feat(kw-control-tower): CLAUDE.md 블록 밖 원문 삭제 스크립트`

### Task 3: 동기화 6단계(삭제 → 수리)

**Files:**
- Modify: `plugins/kw-control-tower/scripts/sync.ps1` (6단계 758~916행, 결과 줄 903행, 863행 문구)
- Test: `tests/test_control_tower.ps1` (`CLAUDE.md 단계` 절 수정, `Invoke-SyncScenario` 를 쓰는 시나리오 추가)

**Interfaces:**
- Consumes: `Invoke-ClaudeMdClean`(Task 2), `Get-GlobalMemoryBlock`(Task 1). sync.ps1 위쪽에서 `claude-md-clean.ps1` 을 dot-source 한다(단독 실행 분기는 dot-source 때 실행되지 않게 `$MyInvocation.InvocationName -ne '.'` 로 막는다).
- 순서: 잠금 획득 → `Invoke-ClaudeMdClean` (결과 줄은 `Note`) → 파일 다시 읽기 → 기존 AX 블록 맞추기 → 같은 방식으로 전역 메모리 블록 맞추기(블록 수 확인, 쓰기 전후 확인, 없으면 끝에 붙임) → `global-memory\MEMORY.md` 가 없으면 빈 목차 생성 → 잠금 해제.
- 짝 없는 `# BEGIN AX` 로 throw 하던 분기는 삭제 뒤에는 생기지 않으므로 지운다. 결과 줄 `시작 표시 줄과 끝 표시 줄 바깥은 수정하지 않았습니다` 는 `블록 밖 원문은 삭제 단계에서 정리했습니다` 로 바꾼다.

- [ ] **Step 1: 시험 수정·추가**
  - 기존 `Check '시작 표시 줄과 끝 표시 줄 바깥은 수정하지 않는다'` 를 `Check '6단계는 삭제를 먼저 실행한다'` 로 바꾼다: `$syncSrc` 에서 `Invoke-ClaudeMdClean` 위치가 AX 블록 정규식(`^#\s*BEGIN AX\b`) 첫 사용보다 앞.
  - `Check '짝 없는 BEGIN AX 로 실패하지 않는다'`: `$syncSrc -notmatch "END 가 없는 '# BEGIN AX'"`.
  - 시나리오 `Check '6단계: 원문을 지우고 AX 블록과 전역 메모리 블록을 하나씩 둔다'`: 가짜 홈 CLAUDE.md = 원문 3줄 + disciplined-coder 블록 → `-Steps '6'` 실행 → 원문 없음, `# BEGIN AX` 1개, `# BEGIN global-memory` 1개, disciplined-coder 블록 그대로, `global-memory\MEMORY.md` 내용이 `# 전역 메모리 목차`.
  - `Check '6단계: CLAUDE.md 가 없어도 두 블록을 만든다'`.
  - `Check '6단계: 목차가 있으면 고치지 않는다'`: 미리 쓴 목차의 해시가 그대로.
  - `Check '6단계: 다시 실행하면 파일이 바뀌지 않는다'`: 두 번째 실행 뒤 CLAUDE.md 해시가 같다.
- [ ] **Step 2: 실행해 실패 확인.**
- [ ] **Step 3: 구현.**
- [ ] **Step 4: 실행해 통과 확인.** 기존 `CLAUDE.md 단계` 시험이 모두 `ok` 인지도 본다.
- [ ] **Step 5: Commit** — `feat(kw-control-tower): 동기화 6단계에 원문 삭제와 전역 메모리 블록 추가`

### Task 4: 세션 점검 훅

**Files:**
- Modify: `plugins/kw-control-tower/hooks/session-check.ps1` (질문 8 근처 403~446행, `Send-Hook` 742~765행)
- Test: `tests/test_control_tower.ps1` (`Invoke-SendHook` 과 `Invoke-Scenario` 를 쓰는 시험 추가)

**Interfaces:**
- Consumes: `Get-ClaudeMdVerdict`, `Get-GlobalMemoryBlock` (훅 위쪽에서 `..\scripts\claude-md-rules.ps1` dot-source, `$script:Budget.Files += 1`).
- 점검(질문 8 뒤에 추가, 모두 `Add-Note 6`):
  - `Removed.Count -gt 0` → `CLAUDE.md 에 블록 밖 원문이 있습니다.`
  - 전역 메모리 블록이 없거나 2개 이상 → `CLAUDE.md 에 전역 메모리 블록이 없거나 여러 개입니다.`
  - `global-memory\MEMORY.md` 없음 → `전역 메모리 목차가 없습니다.`
- `Send-Hook` 첫머리에서 `Get-PendingMoves $moveDir (Get-Date)` 를 호출한다(`$moveDir` 는 훅 위쪽에서 `%USERPROFILE%\.claude\global-memory\_옮길내용` 으로 정한다). 결과가 있으면 `$ctx` 에 아래 지시를 추가하고(빈 `$say`·`$quietRules` 여도 출력), `$say` 에는 넣지 않는다. 지시 문구는 설계 문서 「세션 점검 훅」 절의 인용문 그대로, `<파일 경로>` 자리에 경로를 쉼표로 나열한다.
- 일찍 끝나는 경로(784행, 808행, 819행)는 모두 `Send-Hook` 을 거치므로 따로 고치지 않는다. `Send-Hook` 첫 줄의 조기 반환 조건에 이전 지시가 없을 때만 반환하도록 조건을 추가한다.

- [ ] **Step 1: 시험 작성**
  - `Check '세션 점검: 블록 밖 원문이 있으면 6단계를 실행한다'` (`Invoke-Scenario` 로 원문 있는 CLAUDE.md, 출력에 `직접 쓴 내용` 과 `지웠습니다` 포함).
  - `Check '세션 점검: 목차만 지운 상태에서도 6단계를 실행한다'`.
  - `Check '이전 지시: 화면 알림이 없어도 나간다'`: `Invoke-SendHook` 이 `claude-md-rules.ps1` 을 dot-source 하고 `$moveDir` 를 임시 폴더로 둔 뒤 `20261211-090000.md` 만 둔 상태 → `additionalContext` 에 `.처리중` 과 파일 경로 포함, `systemMessage` 없음.
  - 기존 `Check '훅이 아무 파일도 고치지 않는다'` 가 계속 `ok`.
- [ ] **Step 2: 실행해 실패 확인.**
- [ ] **Step 3: 구현.**
- [ ] **Step 4: 실행해 통과 확인.**
- [ ] **Step 5: Commit** — `feat(kw-control-tower): 세션 점검 훅이 원문과 이전 지시를 다룬다`

### Task 5: 쓰기 거부 훅

**Files:**
- Create: `plugins/kw-control-tower/hooks/claude-md-guard.ps1`
- Modify: `plugins/kw-control-tower/hooks/hooks.json` (PreToolUse 에 matcher `Edit|Write|MultiEdit` 항목 추가, timeout 10)
- Test: `tests/test_control_tower.ps1` (새 절 `CLAUDE.md 쓰기 거부 훅`, `Invoke-KofiaGuard` 와 같은 모양의 `Invoke-ClaudeMdGuard`)

**Interfaces:**
- 입력: 표준입력 JSON(`tool_name`, `tool_input.file_path`, `cwd`). 출력: 거부할 때만 `kofia-guard.ps1` 과 같은 형식의 `permissionDecision: deny` JSON, 사유는 설계 문서 「쓰기 거부 훅」 인용문 그대로. 입력을 읽지 못하면 아무것도 내지 않는다(거부하지 않는다).
- 경로 비교: 상대 경로는 `cwd` 기준으로 풀고 `[System.IO.Path]::GetFullPath` 뒤 대소문자 무시 비교. 대상은 `$env:USERPROFILE\.claude\CLAUDE.md` 하나.

- [ ] **Step 1: 시험 작성**
  - `Check '거부: Edit 로 전역 CLAUDE.md'` → `deny`.
  - `Check '거부: Write 로 슬래시·대문자가 다른 전역 CLAUDE.md'` (`C:/USERS/.../.CLAUDE/claude.md` 모양) → `deny`.
  - `Check '거부: cwd 가 .claude 일 때 상대 경로 CLAUDE.md'` → `deny`.
  - `Check '허용: 프로젝트 CLAUDE.md'`, `Check '허용: 전역 메모리 폴더 파일'`, `Check '허용: 깨진 입력'` → 출력에 `deny` 없음.
  - `Check 'hooks.json 이 Edit|Write|MultiEdit 에 거부 훅을 연결한다'`.
- [ ] **Step 2: 실행해 실패 확인.**
- [ ] **Step 3: 구현.**
- [ ] **Step 4: 실행해 통과 확인.**
- [ ] **Step 5: Commit** — `feat(kw-control-tower): 전역 CLAUDE.md 편집 거부 훅`

### Task 6: 사내 지침과 문서

**Files:**
- Modify: `plugins/kw-control-tower/templates/claude-md-ko.md` (끝에 문단 추가)
- Modify: `README.md` (「컨트롤 타워가 하는 일」)
- Modify: `docs/style-guide.md` (용어표에 "전역 메모리", "블록 밖 원문", "삭제 스크립트")
- Test: `tests/test_control_tower.ps1` (`문서와 코드를 대조한다` 절)

- [ ] **Step 1: 시험 작성**
  - `Check '사내 지침이 기억 요청 절차를 적는다'`: 템플릿에 `global-memory`, `프로젝트 메모리`, `기억해 두겠습니다`, `전역 메모리에 기억해 두겠습니다` 가 모두 있다.
  - `Check '용어표에 전역 메모리 용어가 있다'`: style-guide 에 세 용어가 있다.
  - `Check 'README 가 삭제와 쓰기 거부를 적는다'`: README 에 `claude-md-clean.ps1`, `claude-md-guard.ps1` 이 있다.
- [ ] **Step 2: 실행해 실패 확인.**
- [ ] **Step 3: 작성.** 사내 지침 문단은 설계 문서 「사내 지침 추가」 절의 다섯 항목을 문장으로 쓴다. 목차 줄 예시는 설계 문서의 `자료 찾기 순서` 예를 쓴다. 모든 직원 세션에 실리므로 10줄 안으로 쓴다.
- [ ] **Step 4: 실행해 통과 확인.** 전체 시험(`pwsh -File tests\test_control_tower.ps1`)이 FAIL 0 이어야 한다.
- [ ] **Step 5: Commit** — `docs(kw-control-tower): 전역 메모리 절차를 사내 지침과 문서에 적음`

### Task 7: 이 PC 에서 첫 실행 확인(수동)

- [ ] **Step 1:** 이 작업 폴더의 플러그인으로 동기화 6단계를 미리보기로 실행한다: `pwsh -NoProfile -File plugins\kw-control-tower\scripts\sync.ps1 -WhatIfOnly -Steps 6`. 지울 줄이 설계 문서 「이 PC 에서 기대하는 첫 실행 결과」의 5개 절인지 본다.
- [ ] **Step 2:** 실제 적용은 배포 뒤 세션 시작으로 한다(이 계획에서 실행하지 않는다). 적용 뒤 클로드가 보인 이전 표를 설계 문서의 기대 처리 표와 대조한다.
