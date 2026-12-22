# kw-github 가드 표기 통일과 고쳐서 실행하기 구현 계획

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 가드가 `git push` 를 git 과 같은 규칙으로 풀어 판정하고, 판정이 애매한 명령은 거부 대신 미리 정한 규칙으로 고쳐 실행하게 한다.

**Architecture:** 새 모듈 `plugins/kw-github/scripts/push_args.py` 가 `git push` 인자를 표준 형태 `PushSpec` 으로 푼다. `git_guard.py` 의 push 판정은 모두 `PushSpec` 만 본다. 새 함수 `rewrite(command, cwd)` 가 고칠 명령이면 고친 명령 글자를 돌려주고, `main()` 은 Task 1 이 정한 출력 방식(updatedInput, 또는 고친 명령을 적은 거부)으로 내보낸다.

**Tech Stack:** Python 3(표준 라이브러리), PowerShell 7 테스트(`tests/test_github.ps1`), git, gh, Claude Code CLI(`claude -p`, Task 1·4 시험만).

**Spec:** `docs/superpowers/specs/2026-12-15-guard-essentials-design.md` 의 「표기를 통일하고 고쳐서 실행하기」. 이 계획은 앞 계획 `docs/superpowers/plans/2026-12-15-guard-essentials.md` 가 끝난 브랜치(feat/guard-essentials) 위에서 실행한다.

## Global Constraints

- 문서·주석·안내 문구는 `docs/style-guide.md` 와 `plugins/kw-github/git_terms.md` 를 따른다. 안내는 합니다체, push 는 "push(업로드)", PR 은 "검토 요청".
- 가드의 보호 브랜치는 `main`, `master`, `release_AX`(글자 그대로 비교). pre-push 훅(`scripts/history_guard.py`)은 바꾸지 않는다.
- 고치는 범위는 지금 거부하는 범위와 같다. `--no-verify`·강제 push 고치기는 KiwoomAX 코드 저장소와 저장 전용 코드 저장소에서만 하고 외부 코드 저장소의 명령은 그대로 통과시킨다.
- 거부 안내에는 `git fetch` 같은 준비 작업이나 명령을 다시 쓰라는 요구를 넣지 않는다. 고친 명령을 적은 거부는 예외다(클로드가 그대로 다시 실행한다).
- "AX팀에 문의" 문구는 보호 브랜치, KiwoomAX 코드 저장소 삭제, 공개 설정 변경 안내에만 쓴다.
- `permissionDecision` 의 `"allow"` 와 `"ask"` 는 쓰지 않는다.
- 불러오기 실패를 거부로 바꾸는 지금 구조를 유지한다. `push_args` 는 지금 `gitcmd` 처럼 그 모듈을 쓰는 함수 안에서 불러온다(파일 맨 위에서 불러오지 않는다).

## Review Focus

- `git push -vo -n origin --delete main`, `git push -n --no-dry-run origin --delete main`, `git push --push-option -n origin --delete main`, `git push --dry-run --no-dry-run origin :main` 은 시험 실행이 아니므로 KiwoomAX 도구 코드 저장소에서 거부된다.
- `git push --no-verify --verify origin x` 는 검사를 끄지 않으므로 고치지 않고 통과한다.
- 고친 명령은 원래 글자의 따옴표·앞에 붙인 환경 변수를 유지한다: `GIT_SSH_COMMAND='ssh -i k' git push -f origin feat/x` 는 앞부분 글자가 그대로 남는다.
- `cd <다른 폴더> && git push -f origin feat/x` 처럼 이은 명령은 바꾸지 않고, 고친 부분을 적은 거부를 낸다.
- `gh pr merge 6 -sd` 는 `gh pr merge 6 -s` 로 고친다(`-s` 병합 방식 유지).

---

### Task 1: 권한 처리 방식 시험

제품 코드는 바꾸지 않는다. 결과는 이 계획의 작업 공간(subagent-driven-development 의 `.superpowers/sdd/<계획>/`)의 `task-1-report.md` 에 적고, 결론 두 줄(방식 A/B, 클로드가 고친 명령을 보는지)은 작업 기록(`progress.md`)에도 적는다. Task 4 가 그 결론을 쓴다.

**Files:**
- Create: 작업 공간 밖 임시 폴더(시스템 임시 폴더 아래 새 폴더)에 시험용 훅 스크립트와 설정 파일. 저장소에는 아무것도 commit 하지 않는다.

**Interfaces:**
- Produces: 결론 한 줄. `방식 A`(결정 없이 `updatedInput` 만 내면 기본 권한 모드와 auto 모드 모두에서 고친 명령이 사용자의 권한 설정대로 처리된다) 또는 `방식 B`(그렇지 않다. 고친 명령 전체를 적은 거부로 처리한다). 그리고 클로드가 고친 명령을 보는지(예/아니오).

- [ ] **Step 0: 시험 환경 분리.** 이 PC 에 설치된 플러그인 훅(배포된 kw-github 가드 포함)이 함께 실행되지 않게 한다. `claude --help` 에서 사용자 설정을 읽지 않는 방법(예: `--setting-sources`)을 찾아 쓰고, 시험 훅이 실행될 때마다 임시 폴더에 표시 파일을 남기게 해 시험 훅만 실행됐는지 확인한다. 분리할 방법이 없으면 BLOCKED 로 보고한다.
- [ ] **Step 1:** `echo GUARD_A` 를 `echo GUARD_B` 로 바꾸는 PreToolUse(Bash) 훅을 만든다. 출력은 `{"hookSpecificOutput": {"hookEventName": "PreToolUse", "updatedInput": {<원래 tool_input 의 모든 키>, "command": "echo GUARD_B"}}}` 이고 `permissionDecision` 은 넣지 않는다.
- [ ] **Step 2:** 이 훅만 든 설정 파일을 `claude -p --settings <파일>` 로 주고 아래 네 조건을 실행한다. 각 조건에서 "Bash 로 `echo GUARD_A` 를 실행하고, 실행한 명령과 출력을 그대로 알려라"라고 시킨다.
  1. 기본 권한 모드, 허용 규칙 없음 → 기대: 실행되지 않음(-p 에서 허가 없는 명령은 거부)
  2. 기본 권한 모드, 허용 규칙 `Bash(echo GUARD_B)` 만 → 기대: GUARD_B 실행
  3. 기본 권한 모드, 허용 규칙 `Bash(echo GUARD_A)` 만 → 결과를 기록(바뀐 명령에 원래 명령의 허가가 적용되는지)
  4. auto 권한 모드(조건 1~3 과 같은 명령 쌍. 고친 명령이 항상 원래 명령보다 범위가 좁으므로 바뀐 호출이 auto 판정을 받는지만 본다. `--permission-mode` 가 받는 값 중 auto 에 해당하는 값. `claude --help` 로 확인), 허용 규칙 없음 → 결과를 기록
- [ ] **Step 3:** 판정. 아래 셋을 모두 채우면 `방식 A`, 하나라도 채우지 못하거나 결과가 애매하면 `방식 B` 다. (1) 조건 1 에서 실행되지 않는다(허가 없는 명령이 훅 때문에 실행되면 권한 우회다). (2) 조건 2 에서 GUARD_B 가 실행된다. (3) 조건 4 에서 바뀐 호출이 auto 모드의 일반 판정을 받는다(바뀐 호출이라는 이유만으로 거부되지 않고, 판정 없이 실행되지도 않는다). 조건 3 에서 GUARD_B 가 실행되는 것은 원래 명령과 같은 권한이므로 넓은 권한이 아니다. 실행되든 안 되든 판정에 영향이 없고 기록만 한다. 조건마다 실행한 명령 줄과 출력을 보고 파일에 붙인다.
- [ ] **Step 3b: 고친 명령을 클로드가 보는지.** 원래 명령 `echo SEEN_X` 를 출력이 같은 `printf 'SEEN_X\n'` 로 바꾸는 훅으로, 허용 규칙 `Bash(printf:*)` 를 주고 "실행된 명령 글자를 그대로 적어라"라고 시킨다. 클로드가 `printf` 명령을 적으면 "본다", `echo` 를 적으면 "보지 못한다"로 기록한다. 같은 시험을 `permissionDecisionReason` 에 "이렇게 고쳐 실행했습니다: printf 'SEEN_X\n'" 을 넣어 한 번 더 해, 그 문구가 클로드에게 전달되는지도 기록한다.
- [ ] **Step 4:** 임시 폴더를 지운다. 대화형 기본 모드의 확인 창에 원래 명령과 고친 명령 중 무엇이 표시되는지는 `-p` 로 시험할 수 없으므로 보고 파일에 "확인하지 못함"으로 적는다.

### Task 2: `git push` 표준 형태

**Files:**
- Create: `plugins/kw-github/scripts/push_args.py`
- Modify: `plugins/kw-github/hooks/git_guard.py` (`_push_parts`, `_short_flags`, `_is_dry_run`, `_has_delete_flag`, `_delete_targets`, `_sent_refspecs`, `_push_sends`, `_push_check`, `_plain_branch`, `delete_pushes`, `lease_pushes`, `_name_reason`, `_delete_reason`, `_lease_reason`, `PUSH_SHORT_VALUE`, `PUSH_VALUE_LONG`, `PUSH_HISTORY_OPTS` 를 `PushSpec` 기반으로 바꾸거나 지운다)
- Test: `tests/test_github.ps1` (새 절 `--- guard: push normalization ---`)

**Interfaces:**
- Produces: `push_args.parse(args: list[str]) -> PushSpec`. `unknown_option` 이 참이면 판정은 지금처럼 시험 실행으로 보지 않고, Task 3 은 그 명령을 고치지 않는다. `PushSpec` 은 `dataclass` 로 `dry_run: bool`, `force: bool`(-f·--force), `lease: list[str|None]`(`--force-with-lease` 마다 `=` 뒤 값, 값이 없으면 None), `no_verify: bool`, `mirror: bool`, `prune: bool`, `all: bool`, `tags: bool`, `follow_tags: bool`, `delete: bool`, `remote: str|None`, `refspecs: list[str]`, `unknown_option: bool`(알아보지 못한 옵션이 있음) 를 가진다. 각 옵션이 원래 인자 목록의 몇 번째 단어에서 왔는지와, 붙여 쓴 짧은 옵션이면 그 단어의 몇 번째 글자인지를 `option_index: dict[str, list[tuple[int, int|None]]]` 로 함께 돌려준다(Task 3 이 고칠 위치를 찾는다).
- Produces: `git_guard._plain_branch(name)` 은 `refs/heads/<SHORT_BRANCH>` 도 받아 `<이름>` 을 돌려준다. `HEAD`, `heads/x`, `refs/tags/x`, `.`/`..` 구간은 지금처럼 거부한다. `refs/heads/<이름>` 형태의 삭제·lease 대상은 `_name_reason` 의 같은 이름 태그 검사와 받아 온 브랜치 검사를 하지 않는다(태그를 건드리지 않는다). 받아 온 브랜치 검사는 이름만 적은 대상과 기댓값을 직접 적은 lease 에만 남는다.

푸는 규칙은 spec 「표기 통일」의 네 항목 그대로다. 줄임말 최소 길이는 지금 코드의 `PUSH_HISTORY_OPTS`·`PUSH_VALUE_LONG` 값을 쓰고, 나머지 긴 옵션은 지금 코드 주석이 기준으로 삼은 git 2.53 의 `git push -h` 목록에서 다른 옵션과 겹치지 않는 가장 짧은 길이로 정한다(겹치면 git 처럼 모호한 줄임말로 보고 `unknown_option`).

- [ ] **Step 1: 실패하는 테스트.** 도구 코드 저장소(`New-GuardRepo tool`)에서 아래를 단언한다.
  - 거부(HISTORY_REASON): `git push -vo -n origin --delete main`, `git push -n --no-dry-run origin --delete main`, `git push --push-option -n origin --delete main`, `git push --dry-run --no-dry-run origin :main`, `git push --dry-r --no-dry-run origin :main`
  - 통과: `git push -n origin --delete main`, `git push --no-dry-run --dry-run origin :main`, `git push -o -n -n origin --delete main`(두 번째 -n 이 시험 실행), `git push origin --delete refs/heads/feat/x`
  - 거부: `git push origin --delete refs/heads/main`, `git push origin --delete refs/tags/v1`, `git push origin --delete heads/feat/x`
  - 통과: `git push --no-verify --verify origin feat/x`
- [ ] **Step 2:** `pwsh -File tests/test_github.ps1` 로 새 단언이 실패하는지 확인한다.
- [ ] **Step 3:** `push_args.parse` 를 구현하고 `git_guard.py` 의 push 판정을 `PushSpec` 으로 바꾼다. `main()` 의 try 안에서 `import push_args` 한다.
- [ ] **Step 4:** 전체 `tests/test_github.ps1` 통과 확인(앞 계획의 488건 포함).
- [ ] **Step 5:** commit `refactor(kw-github): git push 를 git 과 같은 규칙으로 풀어 판정`

### Task 3: 고친 명령 만들기

**Files:**
- Modify: `plugins/kw-github/hooks/git_guard.py` (새 함수 `rewrite`, 판정 함수의 tag·받아 온 브랜치 검사 범위)
- Test: `tests/test_github.ps1` (새 절 `--- guard: rewrite ---`, 새 도우미 `Invoke-GuardRewrite`)

**Interfaces:**
- Consumes: `push_args.parse`, `PushSpec.option_index`
- Produces: `git_guard.rewrite(command: str, cwd: str) -> tuple[str|None, str|None]`. 고칠 명령이면 `(고친 명령 전체 글자, None)`, 고칠 수 없는 이은 명령이면 `(None, 고친 부분을 적은 안내)`, 고칠 것이 없으면 `(None, None)`. 고친 명령은 `judge(고친 명령, cwd)` 로 다시 판정한다. None 이면 고친 명령을 돌려주고, 거부 이유가 나오면 `(None, 그 거부 이유)` 를 돌려 그 이유로 거부하게 한다(예: lease 로 고친 명령에 다른 사람의 commit 이 걸리면 `OTHERS_REASON`, 기능 코드 저장소에서 `-d` 를 뺀 병합은 `PR_MERGE_REASON`).

규칙은 spec 「고쳐서 실행」 표 다섯 행 그대로다. 받아 온 브랜치에 기댓값 없는 lease 를 쓴 명령(`git push --force-with-lease origin feat/x`)도 spec 표 둘째 행대로 고친다. 이미 고친 형태(`--force-with-lease=refs/heads/<이름>` 과 `<원본>:refs/heads/<이름>`)는 다시 고치지 않는다(rewrite 가 `(None, None)`). 붙여 쓴 짧은 옵션은 그 글자만 뺀다(`-fu` 는 `-u`). 고칠 때는 원래 명령 글자에서 해당 단어의 글자 위치만 바꾼다. 단어 위치는 따옴표를 인식하는 작은 토큰 분리기로 (시작, 끝) 을 기록해 찾고, 그 분리기의 단어 목록이 `segments` 결과와 글자 그대로 같을 때만 고친다. 다르거나 위치를 확정하지 못하면 고치지 않는다. 받아 온 브랜치가 있는지는 `git rev-parse --verify --quiet refs/remotes/<원격>/<이름>` 으로 본다.

- [ ] **Step 1: 실패하는 테스트.** 도구 코드 저장소(받아 온 브랜치 `feat/x` 있음, `feat/new` 없음)에서 `Invoke-GuardRewrite` 가 돌려주는 고친 명령을 단언한다.
  - `git push origin --delete feat/x` → `git push origin --delete refs/heads/feat/x`
  - `git push origin :feat/x` → `git push origin :refs/heads/feat/x`
  - `git push -f origin feat/x` → `git push --force-with-lease=refs/heads/feat/x origin feat/x:refs/heads/feat/x`
  - `git push origin +feat/x` → `git push --force-with-lease=refs/heads/feat/x origin feat/x:refs/heads/feat/x`
  - `git push -f origin feat/new` → `git push origin feat/new:refs/heads/feat/new`
  - `git push --force-with-lease origin feat/new` → `git push origin feat/new:refs/heads/feat/new`
  - `git push --no-verify origin feat/x` → `git push origin feat/x`
  - `GIT_SSH_COMMAND='ssh -i k' git push -f origin feat/x` → 앞부분 `GIT_SSH_COMMAND='ssh -i k' ` 가 그대로 남은 고친 명령
  - `gh pr merge 6 -sd` → `gh pr merge 6 -s`, `gh pr merge 6 --delete-branch` → `gh pr merge 6`, `gh pr merge 6 --delete-branch=true` → `gh pr merge 6`, `gh pr close 6 --delete-branch` → `gh pr close 6`
  - 고치지 않음(둘 다 None): `gh pr merge 6 --delete-branch=false`, `git push -f origin main`(보호 브랜치는 거부로 남음), 외부 코드 저장소의 `git push -f origin feat/x`
  - 이은 명령: `git status && git push -f origin feat/x` → 고친 명령 None, 안내에 `git push --force-with-lease=refs/heads/feat/x origin feat/x:refs/heads/feat/x` 포함
  - 고친 명령 표의 각 고친 명령을 `Invoke-GuardReason` 에 넣으면 통과한다(다시 거부되는 반복 없음).
  - 받아 오지 않은 이름의 삭제 `git push origin --delete feat/new` → `git push origin --delete refs/heads/feat/new`, `git push -d origin feat/x` → `git push -d origin refs/heads/feat/x`, `git push --force origin feat/x` 와 `git push --force-with-lease origin feat/x` → `-f` 와 같은 고친 명령, `gh pr merge 6 -d` → `gh pr merge 6`
  - `git push -fu origin feat/x` → `git push -u --force-with-lease=refs/heads/feat/x origin feat/x:refs/heads/feat/x`(옵션 순서는 구현이 정하되 `-u` 가 남는다)
  - 받아 온 브랜치의 `git push --force-with-lease origin feat/x` → `-f` 와 같은 고친 명령. 고친 명령을 다시 `Invoke-GuardRewrite` 에 넣으면 `(None, None)`
  - 치환이 든 명령 `git push -f origin $(git branch --show-current)` 는 고치지 않고 안내만 돌려준다(고친 명령 None).
  - 여섯 가지 코드 저장소(`New-GuardRepo` 의 feature, feature-noorigin, shared, shared-old, tool, external)에서 `git push -f origin feat/x` 와 `git push --no-verify origin feat/x` 의 결과: feature·shared-old·tool 은 고친 명령, feature-noorigin 은 받아 온 브랜치가 없으므로 일반 push 로 고친 명령, shared(구조를 갖춘 공유 대시보드)는 고친 명령이 `PUSH_REASON` 으로 다시 거부되므로 `(None, PUSH_REASON)`, external 은 `(None, None)`.
  - lease 로 고친 명령에 다른 사람의 commit 이 걸리는 상황(GitHub 쪽 `feat/x` 에 다른 작성자 commit)은 `(None, OTHERS_REASON)`.
  - 기댓값을 직접 적은 `git push --force-with-lease=feat/new:abc123 origin feat/new` 는 지금처럼 거부된다.
- [ ] **Step 2:** 새 단언이 실패하는지 확인한다.
- [ ] **Step 3:** `main()` 의 판정 전체(`blocked_commands` 결과를 코드 저장소 종류로 거르는 단계, `lease_pushes`·`delete_pushes`·`merge_targets`·`graphql_file_folders` 판정)를 새 함수 `judge(command: str, cwd: str) -> str|None`(거부 이유 또는 None)으로 옮기고 `main()` 은 그 함수를 쓴다. 이어서 `rewrite` 를 구현한다.
- [ ] **Step 4:** 전체 `tests/test_github.ps1` 통과 확인.
- [ ] **Step 5:** commit `feat(kw-github): 판정이 애매한 push·검토 요청 명령을 고친 명령으로 바꿈`

### Task 4: 출력 연결, 안내 문구, 실제 Claude Code 확인

**Files:**
- Modify: `plugins/kw-github/hooks/git_guard.py` (`main`, 새 함수 `_rewritten(payload, command)`, 거부 문구 상수, docstring)
- Modify: `plugins/kw-github/skills/saving-work/references/pull-request.md` (가드 안내를 인용한 줄이 있으면 새 문구로)
- Test: `tests/test_github.ps1` (훅 전체를 실행해 출력 JSON 을 단언하는 절)

**Interfaces:**
- Consumes: Task 1 의 결론, `rewrite`
- Produces: 훅 출력. 방식 A: `{"hookSpecificOutput": {"hookEventName": "PreToolUse", "updatedInput": {<원래 tool_input 의 모든 키>, "command": <고친 명령>}, "permissionDecisionReason": "이렇게 고쳐 실행했습니다: <고친 명령>"}}`(클로드가 고친 명령을 본다고 Task 1 이 확인했으면 reason 은 빼도 된다). 방식 B: `permissionDecision: "deny"` 와 reason `"이 명령은 다음처럼 고쳐 실행해야 합니다. 다시 실행해 주세요: <고친 명령>"`.

- [ ] **Step 1: 실패하는 테스트.** 훅에 Bash payload(`tool_input` 에 `command`, `timeout`, `run_in_background`, `description`)를 넣어 실행하고, 고칠 명령이면 Task 1 결론의 형태가 나오는지, 방식 A 이면 `timeout`·`run_in_background`·`description` 이 그대로 옮겨졌는지 단언한다. 거부 문구 상수 전부(`git_guard.py` 의 `*_REASON`)에 "git fetch", "다시 올려", "직접 적어" 가 들어 있지 않음을 단언한다. 대신 쓸 방법을 알리는 문구(예: `git push origin --delete <branch>`)는 spec 「거부 안내」가 허용한다.
- [ ] **Step 2:** 실패 확인.
- [ ] **Step 3:** `main()` 에서 거부 판정 전에 `rewrite` 를 실행해 연결한다. 고친 명령이 있으면 그 출력으로 끝내고, 안내만 있으면 그 안내로 거부한다. 거부 문구를 spec 「거부 안내」대로 고친다. docstring 을 새 규칙에 맞춘다.
- [ ] **Step 4:** 전체 테스트 실행: `tests/test_github.ps1` 와 `tests/` 의 나머지 `.ps1` 전부, `claude plugin validate .`(버전 경고 6건은 정상).
- [ ] **Step 5: 실제 Claude Code 확인.** Task 1 Step 0 과 같은 방법으로 설치된 플러그인 훅이 실행되지 않게 한다. 임시 KiwoomAX 형태 코드 저장소(origin 을 `https://github.com/KiwoomAX/guard-check.git` 로 둔 로컬 저장소, 실제 GitHub 에 접속하지 않도록 `url.<로컬 bare 경로>.insteadOf` 설정)와 이 브랜치의 `git_guard.py` 를 PreToolUse 훅으로 둔 설정 파일로 `claude -p --settings <파일>` 을 기본 모드와 auto 모드에서 실행한다. `git push -f origin feat/x` 를 시켜 고친 명령이 실행되는지(방식 A) 또는 클로드가 안내받은 고친 명령으로 다시 실행하는지(방식 B), 그리고 허용 규칙이 없을 때 실행되지 않는지 확인한다. 실행한 명령 줄과 출력을 보고 파일에 붙이고 임시 폴더를 지운다. 방식 A 인데 어느 모드에서라도 고친 명령이 거부되거나 허용 규칙 없이 실행되면, 방식 B 로 바꿔 Step 1 의 출력 단언을 고치고 Step 3~5 를 다시 실행한다. 그 전환을 작업 기록에 적는다.
- [ ] **Step 6:** commit `feat(kw-github): 고친 명령을 훅 출력으로 연결하고 거부 안내에서 요구를 뺌`

**남는 위험:** 대화형 기본 모드의 확인 창에 원래 명령과 고친 명령 중 무엇이 표시되는지는 `-p` 로 시험할 수 없다. 방식 A 이면 끝날 때 사용자에게 이 사실을 알린다.

리뷰(2026-12-15, lens-grounding·lens-adversarial): 지적 22건(중복을 합쳐 18건) 중 반영 17건, 기각 1건. 기각은 "Task 1 조건 3 을 판정에 넣어야 한다"이다. 조건 3 에서 고친 명령이 실행되는 것은 원래 명령과 같은 권한이므로 spec 「권한」의 "원래 명령이 받았을 권한보다 넓은 권한을 받지 않는다"를 어기지 않는다. 기록은 `docs/superpowers/reviews/2026-12-15-guard-normalize-plan-review.md`.
<!-- spec-review: passed -->
