# saving-work 재개발 — 문서(도우미 정체성·본문 분리·사내 공통 지침) 구현 계획

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** kw-github 스킬·설명·사내 공통 지침을 「코드를 만드는 비개발자 사무직 직원의 작업을 KiwoomAX 에 자연스럽게 남기는 도우미」로 고치고, `saving-work` 본문을 기본 흐름만 남겨 짧게 한다.

**Architecture:** 문장 내용은 옮기기만 하고 바꾸지 않는다. 예외는 정체성 문장, 경로 문장, `git merge` 문장, 그리고 절을 옮겨 파일이 갈라진 「위/아래 「…」」 절 참조(파일 경로를 붙인 참조로 고친다)다. 옮긴 절은 `references/` 파일로 두고 본문에서 조건이 붙은 Read 지시로 잇는다. 저장 스크립트·훅 코드는 고치지 않는다.

**Tech Stack:** Markdown, PowerShell 7 시험 스크립트.

**Spec:** `docs/superpowers/specs/2026-12-05-saving-work-redev-design.md` (내러티브 `docs/superpowers/narratives/2026-12-05-saving-work-redev.md`)

## Global Constraints

- 문구는 `docs/style-guide.md` 를 따른다(비개발자가 읽는다).
- 등록 대상은 코드(기능·앱·화면·스크립트)로 둔다(사용자 결정 2026-12-05). 문서·자동화 파일로 넓히지 않는다.
- 업로드 방식은 검토 화면 방식 그대로다. 사용자가 고정한 문장(확인 질문·선택지·한 줄 안내)은 바꾸지 않는다.
- commit 시점은 스킬이 정의한 이름 「기능 단위」를 쓴다.
- 세션 시작 훅이 이름으로 가리키는 절 「업로드 전 검토」·「남은 임시 보관」·「commit 명의」·「결과 처리」·「AX팀 변경 반영」은 `SKILL.md` 본문에 남긴다. 옮기는 절의 절 이름은 바꾸지 않는다.
- 옮긴 파일 이름은 고정: `plugins/kw-github/skills/saving-work/references/issues.md`, `.../references/pull-request.md`, `.../references/shared-dashboard.md`(코드 계획의 세션 시작 훅이 뒤 두 이름을 쓴다).
- 코드 계획과 동시에 실행된다. 이 계획은 `tests/test_github.ps1` 의 「--- skills ---」 절(168-203행)과 그 앞 「the company instructions name both kw-github skills」 단언(152-153행)만 고친다. 다른 절은 코드 계획 몫이다.
- 전체 시험 명령: `pwsh -NoProfile -ExecutionPolicy Bypass -File .\tests\test_github.ps1`(마지막 줄 `PASS=<n> FAIL=0`)과 `pwsh -NoProfile -ExecutionPolicy Bypass -File .\tests\test_control_tower.ps1`(실패 0). 이 작업 공간에서는 사본 작업 폴더 시험 2건(「a second subagent work folder commits while fix/a also has unpushed commits」, 「a subagent work folder does not take a branch another folder uses」)이 코드 계획이 고칠 때까지 FAIL 로 남는다. 그 2건만 허용하고 보고에 적는다.
- 각 Commit 단계는 그 작업에서 고친 파일을 모두 `git add` 한 뒤 `git commit` 한다.

## Review Focus

- 본문만 읽고 1인 기능 저장소의 commit → 검토 화면 → `prepare-upload` → 작업 이슈 → `upload --reviewed` → `review-upload` 가 끝나는가(작업 이슈 절은 본문에 남는다).
- 버그를 찾았을 때, 개발자가 검토 요청(PR)을 원하거나 번호를 줄 때, 공유 대시보드 레포에서 작업할 때 본문의 조건 문장이 해당 참조 파일 Read 로 이어지는가.
- 옮긴 세 파일 안의 「위/아래 「…」」 참조가 모두 실제로 그 절이 있는 파일을 가리키는가.
- 다른 문서(`kw-dashboard` 스킬, `references/*.md` 머리말, `agents/shared-repo-reviewer.md`)가 옮긴 절이나 본문에 있던 명령을 전제로 쓴 문장이 끊기지 않는가.
- 비개발자에게 하는 말에 git 용어가 새로 늘지 않는가(`git_terms.md` 기준).

---

### Task 1: saving-work 본문 분리와 정체성 문장

**Files:**
- Modify: `plugins/kw-github/skills/saving-work/SKILL.md`
- Create: `plugins/kw-github/skills/saving-work/references/issues.md`, `.../references/pull-request.md`, `.../references/shared-dashboard.md`
- Modify(가리키는 문장만): `plugins/kw-github/skills/saving-work/references/{intake,main-branch,pr-edit,rules-error,stash}.md` 3행 머리말(「「결과 처리」·「검토 요청 반영」 같은 절 이름은 `saving-work` 본문의 절이다」), `pr-edit.md` 19행, `plugins/kw-dashboard/skills/building-kiwoom-dashboard/adopting-feature-repo.md` 25행(saving-work 스킬이 `save_work.py`·`scan_history.py` 명령을 보여 준다는 문장)과 347행. 실행 때 `rg -n "검토 요청|PR 추가 수정|공유 대시보드 레포|올리기 흐름|기능 이슈에 남기는 기록|최신 main 합치기|멈춤과 안내|공용 파일 안내|공용 코드로 빼기|기능 이전 업로드|scan_history|switch-feature|check-boundary" plugins` 로 다시 확인한다.
- Test: `tests/test_github.ps1` 「--- skills ---」 절

**Interfaces:**
- Produces: 세 참조 파일 이름. `references/pull-request.md` 에 `## 검토 요청`, `### 검토 요청 반영`, `## PR 추가 수정` 제목. `references/shared-dashboard.md` 에 `## 공유 대시보드 레포`, `### 올리기 흐름` 등 하위 절 제목. `references/issues.md` 에 `## 기능 이슈에 남기는 기록`. 본문 절 목록: 소개, commit, 결과 처리, commit 명의, 업로드 전 검토, push 절차, 기본 branch 맞추기, AX팀 변경 반영, 작업 이슈, 남은 임시 보관.

- [ ] **Step 1: 시험 추가** — 「--- skills ---」 절에 단언을 추가한다.
  - `Assert 'saving-work moved the shared dashboard steps to a reference'` — `$saving` 에 `(?m)^## 공유 대시보드 레포` 가 없고, `references/shared-dashboard.md` 에 `(?m)^## 공유 대시보드 레포`·`(?m)^### 올리기 흐름` 이 있다.
  - `Assert 'saving-work moved the pull request steps to a reference'` — `$saving` 에 `(?m)^## 검토 요청\s*$` 가 없고, `references/pull-request.md` 에 `(?m)^## 검토 요청\s*$`·`(?m)^### 검토 요청 반영`·`(?m)^## PR 추가 수정` 이 있다.
  - `Assert 'saving-work moved the feature issue record to a reference'` — `references/issues.md` 에 `(?m)^## 기능 이슈에 남기는 기록` 이 있고 `$saving` 에는 없다.
  - `Assert 'saving-work points to each moved reference'` — `$saving` 에 `references/issues.md`·`references/pull-request.md`·`references/shared-dashboard.md` 가 모두 있다.
  - `Assert 'the session start hook points to reference files that ship'` — `plugins/kw-github/hooks/session_start.py` 본문에서 `references/([\w-]+\.md)` 를 모두 찾아 각 파일이 `skills/saving-work/references/` 에 있다(찾은 것이 없으면 통과. 코드 계획이 합쳐진 뒤 의미가 생긴다).
  - `Assert 'saving-work is written for office staff who do not know git'` — frontmatter `description` 에 `사내 개발자` 가 없다.
  - `Assert 'saving-work no longer says the guard refuses direct commit and push'` — `$saving` 에 `가드 훅도 그 명령을 거부한다` 가 없다.
  - 기존 본문 절 확인 `(?m)^## 작업 이슈\s*$`·`(?m)^## 남은 임시 보관\s*$` 단언은 지금도 통과하는 회귀 방지용이다(Step 2 에서 PASS 가 정상).
- [ ] **Step 2: 실패 확인** — 전체 시험. 기대 FAIL: moved 세 단언, points 단언, office staff 단언, guard 문장 단언. 「the session start hook points to reference files that ship」 은 PASS.
- [ ] **Step 3: 옮기기** — 「기능 이슈에 남기는 기록」 → `issues.md`, 「검토 요청」(「검토 요청 반영」 포함)·「PR 추가 수정」 → `pull-request.md`, 「공유 대시보드 레포」 전체(하위 절 포함) → `shared-dashboard.md`. 각 파일 첫 줄은 `# <주제>` 와 「saving-work 스킬 본문에서 이어지는 절차다. 「결과 처리」·「push 절차」 같은 절 이름은 따로 적지 않으면 본문(`${CLAUDE_PLUGIN_ROOT}/skills/saving-work/SKILL.md`)의 절이다」 한 줄.
- [ ] **Step 4: 갈라진 참조 고치기** — 옮긴 세 파일과 본문에서 「위/아래 「…」」로 다른 파일에 간 절을 가리키는 문장을 「`references/<파일>` 의 「…」」 또는 「본문의 「…」」로 고친다. 2026-12-05 확인한 곳: 「검토 요청」의 「아래 「공용 코드로 빼기」」·「아래 「올리기 흐름」 3~6단계」, 「검토 요청 반영」의 「아래 「공용 파일 안내」」·「아래 「멈춤과 안내」」(→ shared-dashboard.md), 「공용 코드로 빼기」의 「위 「검토 요청」 절」(→ pull-request.md), shared-dashboard.md 안의 「위 「결과 처리」 절」·「위 「작업 이슈」 절」·「위 「push 절차」 6단계」·「위 「AX팀 변경 반영」 절」(→ 본문). 같은 파일 안의 참조는 그대로 둔다.
- [ ] **Step 5: 본문의 Read 조건 문장** — 본문에 넣는다: (a) 소개 단락 뒤: 「공유 대시보드 레포(origin 이 `KiwoomAX/<이름>` 이고 이름이 `dashboard` 로 끝나는 레포)에서는 이 본문 대신 먼저 `${CLAUDE_PLUGIN_ROOT}/skills/saving-work/references/shared-dashboard.md` 를 Read 해 따른다.」 (b) 「push 절차」 끝 또는 「작업 이슈」 절 끝: 「버그를 찾았거나 측정 결과·설명한 주제를 기능 이슈에 남길 때는 `references/issues.md` 를 Read 해 따른다.」 (c) 「push 절차」 끝: 「개발자가 검토 요청(PR)을 원하거나 검토 요청 번호·주소를 주며 수정이나 반영을 요청하면 `references/pull-request.md` 를 Read 해 따른다.」 경로는 모두 `${CLAUDE_PLUGIN_ROOT}/skills/saving-work/references/<파일>` 형태로 쓴다.
- [ ] **Step 6: 문장 세 가지 고치기** — (a) frontmatter `description` 과 첫 단락의 대상: 「사내 개발자용 기능 레포」 → 「git·GitHub 를 모르는 사무직 직원이 Claude Code 로 만드는 기능 레포」. 목적 한 줄 「작업을 회사 GitHub(KiwoomAX)에 자연스럽게 남기게 돕는다」를 첫 단락에 넣는다. (b) 8행 경로 문장 → spec 「docs」 절의 새 경로 문장 그대로. (c) 「결과 처리」 절의 「branch 를 `git merge` 로 합치거나 지우지 않는다.」 → spec 의 바뀐 문장 그대로.
- [ ] **Step 7: 다른 파일의 가리키는 문장** — Files 의 목록대로 고친다. references 머리말은 「「결과 처리」 같은 절 이름은 `saving-work` 본문의 절이고, 「검토 요청 반영」은 `references/pull-request.md` 의 절이다」로. `adopting-feature-repo.md` 25행은 「saving-work 스킬과 그 `references/shared-dashboard.md`」를 열라고 고친다. 347행은 내용을 보고 새 위치를 적는다. `plugins/kw-github/hooks/session_start.py` 는 코드 계획 몫이므로 고치지 않는다.
- [ ] **Step 8: 전체 시험** — Global Constraints 의 기대.
- [ ] **Step 9: Commit** — 고친 파일 전부 `git add` 후 `git commit -m "docs(kw-github): saving-work 를 기본 흐름 중심으로 줄이고 개발자용 절차를 참조 문서로 옮김"`.

### Task 2: 다른 kw-github 설명 문서

**Files:**
- Modify: `plugins/kw-github/skills/starting-feature-repo/SKILL.md`(frontmatter `description` 의 「사내 개발자가」), `plugins/kw-github/.claude-plugin/plugin.json`(`description`), `.claude-plugin/marketplace.json`(kw-github 항목의 `description` 만)
- 바꾸지 않음: `plugins/kw-github/git_terms.md`(「사내 개발자」 표현이 없고 대상 표현 「개발을 모르는 금융·경제 전문가」는 사용자 결정 2026-11-16 이다).

- [ ] **Step 1:** `starting-feature-repo` description 의 「사내 개발자가」 → 「git·GitHub 를 모르는 사무직 직원이」. 두 json 의 description 은 같은 글로 고친다(시험 「both descriptions are the same text」): 앞머리 「사내 개발자가 git 을 몰라도」 → 「git·GitHub 를 모르는 사무직 직원이 Claude Code 로 만든」 식으로 대상만 바꾸고, push 문장 「바뀐 내용을 검토 화면으로 보여 드리고 개발자가 확인한 작업만 한다」는 그대로 둔다.
- [ ] **Step 2:** `python -c "import json;json.load(open('.claude-plugin/marketplace.json',encoding='utf-8'));json.load(open('plugins/kw-github/.claude-plugin/plugin.json',encoding='utf-8'))"` — 출력 없음.
- [ ] **Step 3: 전체 시험** — Global Constraints 의 기대.
- [ ] **Step 4: Commit** — 고친 파일 전부 `git add` 후 `git commit -m "docs(kw-github): 플러그인 설명의 대상을 사무직 직원으로 맞춤"`.

### Task 3: 사내 공통 지침 원본

**Files:**
- Modify: `plugins/kw-control-tower/templates/claude-md-ko.md`(「회사 기능·앱·화면·스크립트 코드를 …」 문단 하나)
- Test: `tests/test_github.ps1` 152-153행, `tests/test_control_tower.ps1`

- [ ] **Step 1:** 그 문단을 아래 뜻으로 고친다: 사용자는 git·GitHub 를 모를 수 있다. 회사 기능·앱·화면·스크립트 코드를 새로 만들거나 고칠 때는 코드를 쓰기 전에 `kw-github:starting-feature-repo` 로 작업 폴더를 등록하고, 기능 단위가 끝나면 `kw-github:saving-work` 로 묻지 않고 commit 한다. GitHub 업로드는 사용자가 올려 달라고 할 때 검토 화면으로 확인받은 뒤 한다. 두 스킬 이름은 그대로 둔다. 「이미 다른 코드 저장소에서 …」 문단은 그대로 둔다.
- [ ] **Step 2: 시험** — 두 시험 스크립트 실행. 기대: `test_control_tower.ps1` 실패 0, `test_github.ps1` 의 「the company instructions name both kw-github skills」 PASS.
- [ ] **Step 3: Commit** — `git add plugins/kw-control-tower/templates/claude-md-ko.md` 후 `git commit -m "docs(kw-control-tower): 사내 공통 지침의 kw-github 안내를 검토 화면 업로드에 맞춤"`.

<!-- spec-review: passed -->
