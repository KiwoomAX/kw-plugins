# saving-work 재개발 — 코드(사본 작업 폴더 commit·가드 해제) 구현 계획

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 사본 작업 폴더(git worktree) 둘 이상에서 저장 스크립트 commit 이 각자 성공하고, Claude 훅이 1인 기능 레포의 직접 `git commit`·`git push` 와 공유 대시보드의 직접 `git commit` 을 거부하지 않게 한다(기록 손실·회사 밖 공개·공유 대시보드 직접 push 차단은 유지).

**Architecture:** `save_work.py` 의 작업 branch 선택만 고치고, `git_guard.py` 에서 commit·push 를 `SAVE_REASON` 으로 거부하던 판정을 레포 종류별 판정으로 바꾸며, `session_start.py` 의 절 위치 문장을 새 참조 문서 경로로 바꾼다. 시험은 `tests/test_github.ps1` 에 추가·수정한다.

**Tech Stack:** Python 3(표준 라이브러리), git, PowerShell 7 시험 스크립트.

**Spec:** `docs/superpowers/specs/2026-12-05-saving-work-redev-design.md` (내러티브 `docs/superpowers/narratives/2026-12-05-saving-work-redev.md`)

## Global Constraints

- Windows PowerShell 5·7 에서 실행되는 전제(저장소 `CLAUDE.md`). 훅 명령은 `python`(not `python3`).
- 코드 주석과 사용자에게 보이는 문구는 `docs/style-guide.md` 를 따른다(비개발자가 읽는다).
- 저장 스크립트 결과 형식(`status`·`message`·`detail`, ASCII JSON)은 바꾸지 않는다.
- 시험에 실제 토큰을 넣지 않는다.
- 작업은 시니어 자기 작업 공간의 branch 에서만 한다. `feat/upload-review-page`·`main` 과 다른 `.worktrees` 브랜치는 건드리지 않는다.
- 공유 대시보드(지원 구조)에서 직접 `git push` 는 거부를 유지한다(사용자 결정 2026-12-05).
- 문서 계획과 동시에 실행된다. 이 계획은 `tests/test_github.ps1` 의 「--- guard ---」, 「--- shared dashboard repo ---」, 「--- subagent work folders ---」 절만 고친다(「--- skills ---」 절은 문서 계획 몫).
- 전체 시험 명령: `pwsh -NoProfile -ExecutionPolicy Bypass -File .\tests\test_github.ps1` — 마지막 줄 `PASS=<n> FAIL=0`.
- 각 Commit 단계는 그 작업에서 고친 파일을 모두 `git add` 한 뒤 `git commit` 한다.

## Review Focus

- 주 작업 폴더(사본이 아닌 폴더)에서 올리지 않은 작업 branch 가 여럿일 때 지금처럼 `failed`(기존 시험 「the main work folder still stops when several work branches have unpushed commits」 유지).
- 사본 작업 폴더가 이미 작업 branch 에 있으면 `--branch` 를 무시하고 그 branch 에 commit(기존 시험 「a later commit in that folder stays on its own work branch」 유지).
- 1인 기능 레포에서 lease 형태 강제 push(`git push --force-with-lease origin <branch>`)는 통과하고, lease 가 아닌 main 외 branch 강제 push 는 `FORCE_REASON` 으로 거부(Task 2 시험).
- origin 이 KiwoomAX 밖인 기능 레포에서도 기록 삭제 push, 남의 commit 덮어쓰기 검사, `gh pr merge` 거부가 유지(Task 2 시험).
- 공유 대시보드 직접 push 는 강제·일반 모두 거부(Task 2 시험).

---

### Task 1: 사본 작업 폴더 commit

**Files:**
- Modify: `plugins/kw-github/scripts/save_work.py`(작업 branch 선택. 이 작업 브랜치의 commit `309a28e` 가 `fix/save-work-linked-worktree` 의 05368fd 를 cherry-pick 한 같은 변경이다: `git show 309a28e -- plugins/kw-github/scripts/save_work.py`)
- Test: `tests/test_github.ps1` 「--- subagent work folders ---」 절

**Interfaces:**
- Produces: 명령 형식 변화 없음.

- [ ] **Step 1: 실패 재현** — 전체 시험 실행. 기대: `FAIL  a second subagent work folder commits while fix/a also has unpushed commits`, `FAIL  a subagent work folder does not take a branch another folder uses` 두 줄(2026-12-05 실측 PASS=164 FAIL=2).
- [ ] **Step 2: 원인 확인** — 두 시험의 `$cb6`·`$cc` 결과 JSON(`status`·`detail`)을 출력해 어느 판정이 막는지 찾는다. 출발점 브랜치(`feat/upload-review-page`)가 05368fd 와 따로 바꾼 `save_work.py` 코드(검토 기록·`--reviewed`·`fold-unpushed` 관련)와 겹치는 곳을 먼저 본다.
- [ ] **Step 3: 고친다** — 사본 폴더의 규칙(기존 시험이 정한 그대로): (a) 사본 폴더가 이미 작업 branch(`feat/`·`fix/`·`refactor/`·`docs/` 등 저장 스크립트가 쓰는 접두)에 있으면 `--branch` 를 무시하고 그 branch 에 commit 한다. (b) 사본 폴더가 `worktree-agent-` 로 시작하는 branch 에 있으면 `--branch` 이름으로 새 작업 branch 를 만들어 옮긴다. (c) (b)에서 `--branch` 이름을 다른 폴더가 체크아웃해 쓰고 있으면 옮기지 않고 `failed` 와 이유를 `detail` 에 낸다. 다른 폴더의 올리지 않은 작업 branch 는 이 폴더의 후보에서 뺀다. 주 작업 폴더 동작은 바꾸지 않는다.
- [ ] **Step 4: 전체 시험** — 기대: `PASS=<n> FAIL=0`.
- [ ] **Step 5: Commit** — `git add plugins/kw-github/scripts/save_work.py tests/test_github.ps1` 후 `git commit -m "fix(kw-github): 사본 작업 폴더 둘 이상에서 각자 commit"`.

### Task 2: 직접 commit·push 거부 해제

**Files:**
- Modify: `plugins/kw-github/hooks/git_guard.py`(모듈 설명, 이유 상수, `_git_reason` 231-237행, `_gh_reason` 266-287행, `main()` 427-475행)
- Test: `tests/test_github.ps1` 「--- guard ---」 절(253-257행), 「--- shared dashboard repo ---」 절(try 블록 461-489행)

**Interfaces:**
- Produces(이름 고정):
  - `SAVE_REASON` 삭제.
  - `GH_WRITE_REASON = "GitHub 저장소 만들기와 설정 변경은 saving-work 로 한다."` — `_gh_reason` 의 `--push`(275행)·`repos` 쓰기(286행)가 내던 이유를 이 상수로 바꾼다. 거부 범위는 지금과 같다: 저장 전용 레포(`saving_only`)에서만 거부.
  - `PUSH_REASON = "공유 대시보드에는 saving-work 의 검토를 거쳐 올린다."` — `_git_reason` 이 강제가 아닌 `git push` 에 내는 이유. `main()` 은 이 이유를 지원 구조 공유 대시보드(`_push_blocked_here(top)` 참)에서만 거부하고 다른 레포에서는 통과시킨다.
  - `_push_blocked_here(top) -> bool`: `shared_repo.repo_kind(top) == "shared" and shared_repo.supported(top)`.
  - `git commit` 은 이유를 내지 않는다.

- [ ] **Step 1: 시험을 새 동작으로 쓴다**(`$repoDir` 는 「--- guard ---」 절의 기능 레포, origin KiwoomAX).
  - 기존 `Assert 'the guard denies a direct git push in a feature folder'` 를 `Assert 'the guard lets a direct git push through in a feature folder'`(`git push origin main` → 출력 비어 있음)로 바꾼다.
  - `Assert 'the guard lets a direct git commit through in a feature folder'` — `git commit -m x` → 출력 비어 있음.
  - `Assert 'the guard lets a lease push through in a feature folder'` — `git push --force-with-lease origin feat/y` → 출력 비어 있음(원격에 feat/y 가 없으면 `_lease_reason` 이 남의 commit 없음으로 본다. 실패하면 원격에 있는 branch 이름으로 바꾼다).
  - `Assert 'the guard denies a non-lease force push of a work branch in a feature folder'` — `git push --force origin feat/y` → `"deny"` 이고 출력에 `--force-with-lease` 가 들어 있다(FORCE_REASON 문구).
  - `Assert 'the guard still denies a history-erasing push in a feature folder'` — `git push --force origin main` → `"deny"`.
  - `Assert 'the guard still denies gh pr merge in a feature folder'` — `gh pr merge 1` → `"deny"`.
  - `Assert 'the guard still denies gh repo create --push in a feature folder'` — `gh repo create x --private --source . --push` → `"deny"`.
  - 새 임시 폴더에 `git init -b main`, `.kiwoom-feature`, origin `https://github.com/someone/x.git` 를 둔 기능 레포에서: `git push --force origin main` → `"deny"`, `gh pr merge 1` → `"deny"`, `git push origin main` → 출력 비어 있음.
  - 「--- shared dashboard repo ---」 try 블록 안(`$repo3`): `Assert 'the guard still denies a direct git push in a shared dashboard repo'`(`git push origin main` → `"deny"`), `Assert 'the guard denies a lease push in a shared dashboard repo'`(`git push --force-with-lease origin feat/fund-tester-list` → `"deny"`), `Assert 'the guard lets a direct git commit through in a shared dashboard repo'`(`git commit -m x` → 출력 비어 있음).
- [ ] **Step 2: 실패 확인** — 전체 시험. 기대 FAIL: feature 의 push·commit·lease 통과 단언, 회사 밖 origin 레포의 `git push origin main` 통과 단언은 지금도 통과할 수 있으니 결과를 적는다, shared commit 통과 단언.
- [ ] **Step 3: 구현** — (a) `_git_reason`: `commit` 은 None. `push` 는 `_push_reason` 이 이유를 내면 그 이유, 아니면 `PUSH_REASON`. (b) `main()` 의 found 반복: `saving_only` 계산은 그대로. `reason == PUSH_REASON` 이면 `_push_blocked_here(top)` 일 때만 거부하고 아니면 다음 명령으로. 공유 대시보드(`_push_blocked_here` 참)에서는 `FORCE_REASON`·lease 를 포함한 모든 push 이유를 거부한다. `FORCE_REASON` 을 `SAVE_REASON` 으로 바꾸던 455-456행은 지운다. 나머지 이유(`HISTORY_REASON`·`FORCE_REASON`·`PR_MERGE_REASON`)는 지금처럼 KiwoomAX 레포 또는 `saving_only` 에서 거부, `GH_WRITE_REASON` 은 `saving_only` 에서만 거부. (c) leases 반복(461-471행): `is_kiwoomax(top)` 가 아니어도 저장 전용 레포(기능 레포·지원 구조 공유 대시보드)면 `_lease_reason` 을 검사한다. 공유 대시보드의 lease push 는 (b)에서 이미 거부된다. (d) 모듈 설명(1-20행 부근)과 `blocked_commands` 설명을 새 판정에 맞게 고친다.
- [ ] **Step 4: 전체 시험** — 기대: `PASS=<n> FAIL=0`.
- [ ] **Step 5: Commit** — `git add plugins/kw-github/hooks/git_guard.py tests/test_github.ps1` 후 `git commit -m "feat(kw-github): 1인 기능 레포의 직접 commit·push 를 저장 가드가 거부하지 않음"`.

### Task 3: 세션 시작 안내의 절 위치

**Files:**
- Modify: `plugins/kw-github/hooks/session_start.py`(`SHARED_UNPUSHED_NOTE` 136행, `PR_BRANCH_NOTE` 147행)

**Interfaces:**
- Consumes: 문서 계획이 만드는 파일 `plugins/kw-github/skills/saving-work/references/shared-dashboard.md`(「공유 대시보드 레포」 절과 하위 「올리기 흐름」 절), `plugins/kw-github/skills/saving-work/references/pull-request.md`(「PR 추가 수정」 절). 절 이름은 그대로다. 두 파일이 있는지는 메인 세션이 합친 뒤 문서 계획의 시험(「--- skills ---」 절, session_start 가 가리키는 파일 존재 단언)으로 확인한다.

- [ ] **Step 1:** `SHARED_UNPUSHED_NOTE` 의 「「공유 대시보드 레포」의 「올리기 흐름」을 하라」를 「saving-work 의 `${CLAUDE_PLUGIN_ROOT}/skills/saving-work/references/shared-dashboard.md` 를 Read 해 「올리기 흐름」을 하라」로, `PR_BRANCH_NOTE` 의 「saving-work 의 「PR 추가 수정」 절을 따라라」를 「`${CLAUDE_PLUGIN_ROOT}/skills/saving-work/references/pull-request.md` 를 Read 해 「PR 추가 수정」 절을 따라라」로 바꾼다. 훅 안에서 `${CLAUDE_PLUGIN_ROOT}` 를 실제 경로로 바꿔 넣는 기존 방식이 있으면 그 방식을 쓴다(없으면 문자 그대로 둔다. Claude 가 스킬 경로로 읽는다).
- [ ] **Step 2: 전체 시험** — 기대: `PASS=<n> FAIL=0`.
- [ ] **Step 3: Commit** — `git add plugins/kw-github/hooks/session_start.py` 후 `git commit -m "fix(kw-github): 세션 시작 안내가 옮긴 참조 문서를 가리킴"`.

<!-- spec-review: passed -->
