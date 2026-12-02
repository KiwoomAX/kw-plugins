# 업로드 전 검토 화면 구현 계획

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** commit 때마다 묻던 업로드 질문을 없애고, 작업이 끝나면 검토 화면(PC 의 HTML)을 보여 준 뒤 한 번만 올리기를 권하게 한다.

**Architecture:** 화면 생성과 검토 기록은 새 모듈 `review_page.py` 가 맡고 `save_work.py` 에 `review-page`·`fold-unpushed` 명령을 추가한다. `review-page` 는 올릴 branch 마다 검토한 내용을 `<git dir>/kw-review.json` 에 기록하고 짧은 확인값을 돌려준다. `upload`·`open-pr`·`pr-push` 는 `--reviewed <확인값>` 을 받아, 올릴 내용이 검토한 내용과 같을 때만 올린다. 세션 시작 훅은 이 기록을 지워 세션이 바뀌면 다시 검토하게 한다. 질문 시점과 문구는 스킬·훅 문서가 정한다.

**Tech Stack:** Python 3 표준 라이브러리, git, gh. 시험은 `tests/test_github.ps1`(PowerShell 7).

**Spec:** `docs/superpowers/specs/2026-12-01-upload-review-page-design.md`

## Global Constraints

- 화면 문구에는 git 용어(commit, branch, main, push, merge)와 파일 경로를 쓰지 않는다. 파일 이름은 "자세히 보기"를 눌러야 보이는 칸에만 둔다.
- 확인 질문: "화면에서 바뀐 내용을 확인하셨나요?" 선택지: "확인했어요, 올려 주세요", "확인했어요, 나중에 올릴게요", "고칠 곳이 있어요".
- 업무 데이터·개인정보 질문 선택지: "지워 주세요(권장)", "가짜 값이라 괜찮아요".
- 세션 시작 안내: "회사 GitHub 에 아직 올리지 않은 작업이 있습니다. 올리고 싶으시면 '올려줘'라고 말씀해 주세요. 올리기 전에 바뀐 내용을 화면으로 보여 드립니다."
- 화면 저장 위치: `%LOCALAPPDATA%\kw-github\reviews\<날짜-시각>-<코드 저장소 폴더 이름>.html`. 30일이 지난 화면은 만들 때 삭제한다.
- 스크립트 출력은 지금처럼 ASCII JSON(`_print`)이다.
- 기능 이전(`--intake`)과 `upload --continue` 는 `--reviewed` 확인에서 뺀다.
- 이미 GitHub 에 있는 commit(원격의 어느 branch 에든 있는 commit)은 어떤 명령도 다시 만들지 않는다.
- 문서·주석·화면 문구는 `docs/style-guide.md` 와 `plugins/kw-github/git_terms.md` 를 따른다.
- 윈도우·PowerShell 에서 실행된다.

## Review Focus

- 검토 뒤 `fold-unpushed` 로 commit 이 다시 만들어져도 파일 내용이 같으면 `upload --reviewed` 가 통과해야 한다. Task 4 시험에 넣는다.
- 검토 뒤 commit 하지 않은 파일을 남긴 채 `upload` 를 실행하면 `upload` 가 그 파일을 commit 하므로 멈춰야 한다. Task 4 시험에 넣는다.
- 한글과 공백이 든 폴더 이름의 코드 저장소에서도 화면 파일 이름이 만들어져야 한다. Task 2 시험은 `kwgh-한글 폴더-` 를 쓴다.
- 화면에 넣을 이미지 파일이 없어도 화면 생성 전체가 실패하지 않고 그 칸에 "이미지를 찾지 못했습니다" 를 적어야 한다. Task 2 시험에 넣는다.
- 작업 branch 가 갈라진 뒤 GitHub main 이 앞으로 나간 상태에서 `fold-unpushed` 를 실행해도 GitHub main 의 변경을 되돌리는 commit 이 생기지 않아야 한다. Task 3 시험에 넣는다.

---

### Task 1: 검토 화면 목업과 사용자 확인

**Files:**
- Create: `docs/superpowers/mockups/2026-12-02-upload-review-page.html`

- [ ] **Step 1:** `kw-design:designing-kiwoom-frontend` 스킬을 열고, 그 스킬의 목업 템플릿으로 spec 「검토 화면」의 네 칸(요약, 바뀐 점, 확인한 점, 실행해 본 결과)을 만든다. 예시 값은 가짜로 쓴다(펀드 목록 화면, 고객 이름 2건 삭제, 캡처 1장 자리, 표 3줄, 처음 올리는 작업 안내 한 줄).
- [ ] **Step 2:** 목업을 브라우저로 열어 사용자에게 보이고 수정 의견을 받는다. **사용자가 승인하기 전에는 Task 2 의 HTML 양식을 쓰지 않는다.**
- [ ] **Step 3:** 승인된 목업을 commit 한다(`docs: 업로드 전 검토 화면 목업 추가`).

### Task 2: `review-page` 명령

**Files:**
- Create: `plugins/kw-github/scripts/review_page.py`
- Modify: `plugins/kw-github/scripts/save_work.py` (`main()` 에 하위 명령)
- Modify: `plugins/kw-github/scripts/pr_review.py` (`ALLOWED_COMMANDS` 에 `review-page`·`fold-unpushed` 추가)
- Test: `tests/test_github.ps1` (새 절 `--- review page ---`)

**Interfaces:**
- Produces: `review_page.upload_range(top: Path, feature: str | None, deadline) -> tuple[str, str | None]` — 올릴 branch 끝(ref)과 기준(base). 리뷰 branch(`pr-review/<번호>`)면 (HEAD, 그 검토 요청 branch 의 원격 끝). 공유 저장소면 (`feature_branch(feature)`, `origin/main`). 그 밖에는 (HEAD, `origin/main`, 없으면 None).
- Produces: `review_page.reviewable_commits(top: Path, ref: str, base: str | None, deadline) -> list[dict]` — `base..ref` 의 합치기가 아닌 commit, 오래된 순서. 항목 `{"sha", "time", "subject", "files", "folded": [{"time", "subject"}] }`. `folded` 는 Task 3 의 합친 commit 일 때만 채운다.
- Produces: `review_page.build(repo: str, input_path: str, feature: str | None = None, open_browser: bool = True, reviews_dir: Path | None = None) -> dict`
  - 성공: `{"status": "created", "path", "reviewed": "<12자리>", "first_push": bool, "message", "detail": ""}`. `first_push` 가 참이면 화면 요약 칸 아래에 "회사 GitHub 에 처음 올리는 작업입니다." 를 적는다.
  - 문장이 빠진 commit: `{"status": "missing-changes", "missing": ["<7자리>"], "message", "detail"}`. 파일과 기록을 만들지 않는다.
  - 그 밖의 오류는 `failed`.
- Produces: `review_page.read_record(top: Path, ref_name: str) -> dict | None`. 기록 파일 `<git dir>/kw-review.json` 은 `{"<branch 이름>": {"token", "tree", "commits": [sha], "created"}}` 이다. 기능마다 화면을 만들어도 서로 덮어쓰지 않는다.
- 입력 JSON:

```json
{"summary": ["1~3줄"],
 "changes": {"<sha 7자리 이상>": "쉬운 문장", "<합친 commit sha>": ["합친 commit 마다 쉬운 문장"]},
 "checks": [{"found": "...", "choice": "...", "result": "..."}],
 "unchecked": ["<파일>"],
 "runs": [{"text": "...", "image": "<경로 또는 null>", "table": {"columns": [], "rows": [[]]}, "omitted": "<이유 또는 null>"}],
 "notice": "<화면 맨 위 경고 또는 null>"}
```

  합친 commit 의 값은 목록이어야 하고 길이가 `folded` 와 같아야 한다. 아니면 `missing-changes` 에 그 sha 를 넣는다.
- CLI: `save_work.py review-page --repo <폴더> [--feature <기능>] --input <JSON>`. `--no-open` 과 `--reviews-dir` 는 `help=argparse.SUPPRESS` 인 시험용 인자다.

- [ ] **Step 1: 실패하는 시험을 쓴다.** `kwgh-한글 폴더-` 임시 폴더에 기능 코드 저장소를 만들고 commit 2개(`화면 추가`, `표 추가`)를 만든다. 둘째 commit 은 `GIT_COMMITTER_DATE`·`GIT_AUTHOR_DATE` 를 1분 뒤로 준다.
  - `changes` 에 첫 commit 만 넣으면 `missing-changes`, `missing` 에 둘째 commit 7자리, `--reviews-dir` 에 html 이 없고 `kw-review.json` 도 없다.
  - `changes` 를 둘째, 첫째 순서로 넣으면 `created` 이고, 본문에서 첫 문장이 둘째 문장보다 앞에 나온다.
  - 본문에 `commit`·`branch`·`merge` 단어가 없다.
  - `kw-review.json` 의 현재 branch 항목 `commits` 가 두 sha 이고 `reviewed` 가 12자리다.
  - `runs[0].image` 가 없는 경로여도 `created` 이고 본문에 "이미지를 찾지 못했습니다" 가 있다.
  - `--reviews-dir` 에 수정 시각이 31일 전인 `old.html` 은 실행 뒤 사라지고 1일 전 파일은 남는다.
  - `--reviews-dir` 없이 `LOCALAPPDATA` 환경 변수를 임시 폴더로 바꿔 실행하면 `path` 가 `<임시 폴더>\kw-github\reviews\` 아래이고 코드 저장소 폴더 밖이다.
  - 공유 저장소 시험 저장소(기존 `check-boundary` 절의 구성)에서 `fund`·`chart` 두 기능 branch 에 commit 을 하나씩 두고, HEAD 가 `chart` branch 일 때 `--feature fund` 로 실행하면 화면에 `fund` commit 만 나오고 기록 항목 이름이 `fund` 의 branch 다. 이어서 `--feature chart` 로 실행해도 `fund` 항목이 남는다.
  - 출력이 ASCII JSON 이다.
- [ ] **Step 2:** `pwsh -NoProfile -File .\tests\test_github.ps1` 를 실행해 새 시험이 FAIL 인지 확인한다.
- [ ] **Step 3:** 구현한다. HTML 양식은 Task 1 에서 승인된 목업을 따르고, 이미지는 base64 로 넣는다. 확인값은 기록 항목(tree, commits)의 sha256 앞 12자리다. 기본 저장 위치는 `%LOCALAPPDATA%\kw-github\reviews`, 열기는 `os.startfile`.
- [ ] **Step 4:** 시험을 다시 실행해 PASS 를 확인한다.
- [ ] **Step 5:** commit 한다(`feat(kw-github): 업로드 전 검토 화면을 만드는 review-page 명령 추가`).

### Task 3: `fold-unpushed` 명령

**Files:**
- Modify: `plugins/kw-github/scripts/save_work.py` (`fold_unpushed` 함수와 하위 명령)
- Modify: `plugins/kw-github/scripts/review_page.py` (`reviewable_commits` 가 합친 commit 의 `folded` 를 읽음)
- Test: `tests/test_github.ps1` (새 절 `--- fold unpushed ---`)

**Interfaces:**
- Consumes: `review_page.upload_range(top, feature, deadline)`
- Produces: `save_work.fold_unpushed(repo: str, feature: str | None = None, redact: list[str] = ()) -> dict`. `status` 는 `folded`·`nothing`·`refused`·`failed`. `refused` 의 `reason` 은 `merge-in-progress`·`detached`·`on-github`·`main-only` 중 하나다.
- CLI: `save_work.py fold-unpushed --repo <폴더> [--feature <기능>] [--redact <글자> ...]`
- 동작:
  - 대상 branch 는 `upload_range` 의 ref 다. 기준은 `merge-base(ref, origin/main)`(원격이 없으면 없음)이다. GitHub main 이 앞으로 나가 있어도 그 변경을 되돌리지 않기 위해서다.
  - 기준..ref 의 commit 중 하나라도 원격의 어느 branch 에 있으면 `refused`/`on-github`. 진행 중인 merge 가 있으면 `merge-in-progress`, HEAD 가 분리되어 있으면 `detached`, 로컬 main 에 대상 branch 에 없는 commit 이 있으면 `main-only`. 거절할 때는 어떤 ref 도 바꾸지 않는다.
  - commit 하지 않은 파일은 거절 사유가 아니다. 작업 폴더와 index 를 건드리지 않기 때문이다(F 의 tree 가 ref 의 tree 와 같다).
  - 합친 commit F: tree 는 ref 의 tree, 부모는 기준. 설명 첫 줄은 "올리기 전에 저장 기록을 하나로 합침", 다음 줄부터 합친 commit 마다 `<시간> <원래 첫 줄>` 이다. `--redact` 로 받은 글자는 설명에서 "(삭제됨)" 으로 바꾼다.
  - ref 이동은 `git update-ref --stdin` 한 번으로 한다. 옮기기 전 위치는 `refs/kw-fold-backup/<날짜-시각>/<branch>` 에 남긴다. 기능 저장소에서 원격이 있으면 대상 branch 를 F 로, 로컬 main 을 `origin/main` 으로 옮긴다. 원격이 없으면 로컬 main 과 대상 branch 를 모두 F 로 옮긴다. 공유 저장소에서는 로컬 main 을 건드리지 않는다.

- [ ] **Step 1: 실패하는 시험을 쓴다.**
  - 원격이 있는 저장소에서 commit 3개(둘째 commit 의 파일과 설명에 `홍길동`, 셋째에서 파일의 값을 지움) 뒤 `fold-unpushed --redact 홍길동` 결과가 `folded`, `git log origin/main..HEAD` 가 1개, `git log -p origin/main..HEAD` 에 `홍길동` 이 없고, 작업 폴더 파일은 그대로이며, `refs/kw-fold-backup/` 아래에 예전 위치가 있다.
  - 이어서 `review-page` 에 합친 commit 의 문장 목록 3개를 넣으면 화면에 세 문장이 시간 순서로 나온다.
  - 원격 main 에 다른 파일 `other.py` 를 올린 뒤 fetch 하고(작업 branch 는 합치지 않은 상태) `fold-unpushed` 하면, F 의 부모가 merge-base 이고 `git diff <F 부모> F` 에 `other.py` 가 없다.
  - 원격이 없는 저장소에서 실행하면 main 과 작업 branch 가 모두 F 다.
  - 작업 branch 를 원격에 따로 push 해 둔 뒤 실행하면 `refused`/`on-github` 이고 main·작업 branch·HEAD 가 모두 그대로다.
  - `.git/MERGE_HEAD` 가 있으면 `refused`/`merge-in-progress` 이고 main·작업 branch·HEAD 가 모두 그대로다.
  - commit 하지 않은 파일이 있어도 `folded` 이고 그 파일의 수정이 남아 있다.
- [ ] **Step 2:** 시험을 실행해 FAIL 을 확인한다.
- [ ] **Step 3:** `git commit-tree` 와 `git update-ref --stdin` 으로 구현한다.
- [ ] **Step 4:** 시험을 실행해 PASS 를 확인한다.
- [ ] **Step 5:** commit 한다(`feat(kw-github): 지운 값이 이전 기록에 남지 않게 올리기 전 commit 을 합치는 fold-unpushed 추가`).

### Task 4: 올리기 전 `--reviewed` 확인

**Files:**
- Modify: `plugins/kw-github/scripts/save_work.py` (`upload`, `_upload`, `_upload_shared`, `open_pr`, `main()`)
- Modify: `plugins/kw-github/scripts/pr_review.py` (`pr_push`, `_pr_push`)
- Modify: `tests/test_github.ps1` (기존 `commit and upload against a local remote` 절과 `two work branches` 절의 `upload` 앞에 `review-page --no-open` 과 `--reviewed` 추가, 새 절 `--- reviewed check ---`)

**Interfaces:**
- Consumes: `review_page.upload_range`, `review_page.reviewable_commits`, `review_page.read_record`
- Produces: `review_page.check_reviewed(top: Path, feature: str | None, token: str | None, deadline) -> str | None`. 통과면 None, 아니면 `"needs-review"`(인자나 기록 없음) 또는 `"review-stale"`. 통과 조건: 올릴 branch 의 기록 항목 token 이 같고, (지금 합치기가 아닌 올릴 commit 이 모두 기록의 commits 안에 있거나, 올릴 branch 끝의 tree 가 기록의 tree 와 같다).
- 세 명령에 `--reviewed` 인자를 추가한다. 확인은 첫 push 바로 앞에서 한다(`upload` 가 남은 변경을 commit 한 뒤). 실패하면 push 하지 않고 `status` 를 위 값으로, `detail` 을 "review-page 를 다시 실행해 검토 화면을 보여 주고 확인 질문을 하라." 로 돌려준다.

- [ ] **Step 1: 실패하는 시험을 쓴다.**
  - `--reviewed` 없이 `upload` 하면 `needs-review` 이고 원격에 branch 가 없다.
  - `review-page` 뒤 commit 을 하나 더 하고 `upload --reviewed <값>` 하면 `review-stale`.
  - `review-page` 뒤 commit 하지 않은 파일을 두고 `upload --reviewed <값>` 하면 `review-stale`.
  - `review-page` 뒤 `fold-unpushed` 를 실행하고 `upload --reviewed <값>` 하면 `uploaded`(tree 같음 규칙).
  - 충돌: 원격 main 과 작업 branch 가 `a.py` 의 같은 줄을 다르게 고친 상태에서 `review-page`, `upload --reviewed <값>` 이 충돌로 멈추면, 충돌을 풀고 `git add` 한 뒤 `upload --continue` 가 `uploaded`.
  - 기능 저장소에서 `open-pr` 을 `--reviewed` 없이 실행하면 `needs-review` 이고 원격에 branch 가 없다(gh 를 부르기 전에 멈춘다).
  - 공유 저장소에서 `upload --feature fund` 를 `--reviewed` 없이 실행하면 `needs-review`.
  - 리뷰 branch: `pr_start` 가 남기는 상태(branch 이름 `pr-review/1` 과 그 함수가 쓰는 branch 설정)를 시험 저장소에 만들고 `pr-push` 를 `--reviewed` 없이 실행하면 `needs-review` 이고 원격의 PR branch 가 그대로다.
  - 기존 두 절은 `review-page --no-open` 과 `--reviewed` 를 넣어 계속 PASS.
- [ ] **Step 2:** 시험을 실행해 FAIL 을 확인한다.
- [ ] **Step 3:** 구현한다. `--intake` 와 `--continue` 실행은 확인하지 않는다.
- [ ] **Step 4:** 시험 전체를 실행해 PASS 를 확인한다.
- [ ] **Step 5:** commit 한다(`feat(kw-github): 검토 화면을 거치지 않은 업로드를 저장 스크립트가 멈춤`).

### Task 5: 세션 시작 훅

**Files:**
- Modify: `plugins/kw-github/hooks/session_start.py` (`UNPUSHED_NOTE`, `SHARED_UNPUSHED_NOTE`, `OTHER_OWNER_NOTE`, `ASK_NOTE`, `INTAKE_BRANCH_NOTE`, 시작 때 `<git dir>/kw-review.json` 삭제)
- Modify: `tests/test_github.ps1:213` (기존 "asks before uploading" 시험 교체)

- [ ] **Step 1: 실패하는 시험을 쓴다.** 213행 시험을 바꾼다: 세션 시작 context 에 「push 질문」이 없고 Global Constraints 의 세션 시작 안내 문장이 있다. 추가: `session_start.py` 의 안내 상수 어디에도 「push 질문」이 없다. 기능 저장소에 `kw-review.json` 을 둔 뒤 훅을 실행하면 그 파일이 없어진다.
- [ ] **Step 2:** 시험을 실행해 FAIL 을 확인한다.
- [ ] **Step 3:** 고친다. 두 올리지 않은 작업 안내는 "개발자에게 아래 문장을 그대로 한 줄 알리고 묻지 마라" 와 그 문장으로 바꾼다. 첫 업로드·예전 기록 정리(`first_push`·`history_reset`) 설명은 "확인 질문을 할 때 덧붙여라" 로 옮긴다. `OTHER_OWNER_NOTE` 는 "확인 질문을 할 때 그 주소를 함께 알려라" 로, `ASK_NOTE` 는 "올리지 않은 작업이 있어도 반영 질문만 하라. 올릴 때 업로드가 그 변경을 함께 반영한다" 로, `INTAKE_BRANCH_NOTE` 는 「push 질문」을 「업로드 전 검토」로 바꾼다.
- [ ] **Step 4:** 시험을 실행해 PASS 를 확인한다.
- [ ] **Step 5:** commit 한다(`feat(kw-github): 세션 시작 때 업로드 질문 대신 한 줄 안내`).

### Task 6: 스킬과 셀프 리뷰어 문서

**Files:**
- Modify: `plugins/kw-github/skills/saving-work/SKILL.md`
- Modify: `plugins/kw-github/skills/saving-work/references/intake.md:5`
- Modify: `plugins/kw-github/skills/saving-work/references/pr-edit.md` ("검토 요청 #N 에 올릴까요?" 질문)
- Modify: `plugins/kw-github/skills/starting-feature-repo/SKILL.md:88-90`
- Modify: `plugins/kw-github/agents/shared-repo-reviewer.md`
- Modify: `plugins/kw-dashboard/skills/building-kiwoom-dashboard/adopting-feature-repo.md:47`
- Modify: `plugins/kw-github/.claude-plugin/plugin.json` 와 `.claude-plugin/marketplace.json` 의 kw-github description(같은 글로)
- Modify: `plugins/kw-github/git_terms.md` (필요할 때만)
- Test: `tests/test_github.ps1:151` (고정 질문 시험 교체)

- [ ] **Step 1: 실패하는 시험을 쓴다.** 151행 시험을 아래로 바꾼다.
  - saving-work 에 확인 질문과 세 선택지가 그대로 있다.
  - saving-work 에 예전 질문 "지금까지 작업을 GitHub에 올릴까요?" 가 없다.
  - kw-github·kw-dashboard 스킬과 references 어디에도 「push 질문」이 없다.
  - saving-work 가 `review-page`, `fold-unpushed`, `--reviewed` 를 부른다.
- [ ] **Step 2:** 시험을 실행해 FAIL 을 확인한다.
- [ ] **Step 3:** 문서를 고친다. saving-work 의 구성은 spec 「흐름」 절을 옮긴다.
  - frontmatter description: "개발자가 승인하면" 을 "검토 화면으로 확인받은 뒤" 로.
  - 「commit」 1단계: 비밀값·ipynb 는 지금처럼, 업무 데이터·개인정보는 선택 창으로 묻는다. 4단계: `unpushed` 여도 묻지 않는다.
  - 「push 질문」 절을 「업로드 전 검토」 절로 바꾼다. 담을 내용: 검토 시작 시점, 점검(올리지 않은 commit 전체의 바뀐 내용과 commit 설명), 이전 기록 정리(`fold-unpushed`, 설명에 남은 값은 `--redact`, `refused`/`on-github` 이면 `notice` 에 적고 AX팀 문의 안내), 동작 확인(세션의 브라우저 도구, 없으면 이유), `review-page` 입력 JSON 작성 규칙(찾은 값 대신 종류와 개수, 업무 데이터가 보이는 캡처·표 제외), 확인 질문과 덧붙일 내용(`first_push`·`history_reset`·회사 밖 주소), 승인 규칙(`--reviewed` 를 `upload`·`open-pr`·`pr-push` 에 넘긴다, `needs-review`·`review-stale` 이면 화면을 다시 만든다, "올려줘" 는 검토 시작 요청).
  - 「검토 요청」 절: `open-pr` 앞에 「업로드 전 검토」.
  - 「공유 대시보드 레포」 「올리기 흐름」: 1~6단계를 검토 화면 앞으로 옮기고, 승인 규칙 문장을 「업로드 전 검토」 로, 5단계의 "처리 방법을 묻지 않는다" 를 업무 데이터·개인정보 지적은 선택 창으로 묻는다로 바꾼다. 7단계 업로드에 `--reviewed`, "나중에" 의 비용 문장, 기능마다 `review-page --feature`.
  - pr-edit.md: "검토 요청 #N 에 올릴까요?" 질문 대신 「업로드 전 검토」를 하고 `pr-push --reviewed`.
  - shared-repo-reviewer: 업무 데이터·개인정보 지적은 직접 고치지 말고 `findings` 로 돌려준다.
  - starting-feature-repo 8·9단계: "작업이 끝나면 바뀐 내용을 화면으로 보여 드리고 올릴지 여쭙겠다" 로, 9단계의 「push 질문」 문장 삭제.
  - intake.md·adopting-feature-repo.md: 절 이름과 "업로드 질문" 표현만 고친다.
- [ ] **Step 4:** 시험 전체를 실행해 PASS 를 확인한다.
- [ ] **Step 5:** commit 한다(`feat(kw-github): 업로드 질문을 업로드 전 검토 화면으로 바꿈`).

### Task 7: 전체 확인

- [ ] **Step 1:** `pwsh -NoProfile -File .\tests\test_github.ps1` 와 `pwsh -NoProfile -File .\tests\test_dashboard.ps1` 를 실행해 FAIL 이 0 인지 확인한다.
- [ ] **Step 2:** 임시 기능 코드 저장소에서 `commit` → `review-page`(실제 열기) → `upload --reviewed` 를 손으로 실행해 브라우저에 화면이 열리고 문구가 Global Constraints 를 지키는지 본다. 확인한 화면 캡처를 사용자에게 보인다.

이 계획은 2026-12-02 검토(대조, 설계 결함)의 지적을 반영했다. 반영으로 `fold-unpushed` 와 확인 범위의 계약이 바뀌었지만, 남은 지적이 없어 다시 검토하지 않았다.

<!-- spec-review: passed -->
