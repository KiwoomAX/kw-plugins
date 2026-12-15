# kw-github 가드 축소 구현 계획

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 가드 훅과 pre-push 훅이 보호 브랜치·다른 사람의 commit·저장 전용 코드 저장소·되돌릴 수 없는 설정만 막고, 도구 코드 저장소의 PR 병합과 원격 브랜치 삭제를 허용한다.

**Architecture:** `git_guard.py` 의 판정을 세 가지로 다시 짠다. 대상이 보호 브랜치인지, 대상을 명령 글자로 알 수 있는지, 저장 전용 코드 저장소인지다. 폴더와 무관하게 거부하던 `anywhere_reason` 에는 대상을 알 수 없는 명령, KiwoomAX 코드 저장소 삭제, 공개 설정 변경만 남긴다. PR 병합은 새 함수 `merge_targets` 가 뽑은 (폴더, 대상 코드 저장소 값)으로 판정한다. pre-push 훅은 `main`·`release_AX`·태그만 지키고 삭제 허용 환경 변수를 없앤다.

**Tech Stack:** Python 3(표준 라이브러리), PowerShell 7 테스트(`tests/test_github.ps1`, `#Requires -Version 7.0`), git, gh.

**Spec:** `docs/superpowers/specs/2026-12-15-guard-essentials-design.md`

## Global Constraints

- 문서·주석·안내 문구는 `docs/style-guide.md` 와 `plugins/kw-github/git_terms.md` 를 따른다. 화면 안내는 합니다체로 쓴다. git 용어는 영어 그대로 쓰고(branch, commit), push 는 "push(업로드)", PR 은 "검토 요청"으로 쓴다.
- 가드의 보호 브랜치는 `main`, `master`, `release_AX` 다. pre-push 훅의 보호 브랜치는 `main`, `release_AX` 다. 비교는 글자 그대로 한다(대소문자 구분).
- "AX팀에 문의" 문구는 보호 브랜치, KiwoomAX 코드 저장소 삭제, 공개 설정 변경 안내에만 쓴다.
- 태그 삭제·덮어쓰기와 `--no-verify` 는 계속 거부한다. 저장 전용 코드 저장소의 `GH_WRITE_REASON` 은 refs 삭제 API 만 빼고 그대로 둔다.
- `HISTORY_REASON`·`FORCE_REASON`·lease 검사가 적용되는 코드 저장소 범위(KiwoomAX 코드 저장소와 저장 전용 코드 저장소)는 바꾸지 않는다. 외부 코드 저장소에는 지금처럼 적용하지 않는다.
- 불러오기 실패를 거부로 바꾸는 지금 구조를 유지한다. 판정에 쓰는 모듈은 `main()` 의 try 안에서 불러온다.

## Review Focus

- 대소문자가 다른 보호 브랜치(`Main`, `RELEASE_AX`)는 GitHub 에서 다른 브랜치이므로 삭제를 허용한다. `refs/heads/main`, `heads/main` 처럼 앞부분을 붙인 대상은 거부한다.
- 한 명령에 여러 대상(`git push origin --delete feat/a main`)이 있으면 하나라도 보호 브랜치일 때 거부한다.
- `-R` 값과 PR 주소의 여러 표기(`KiwoomAX/x`, `https://github.com/KiwoomAX/x.git`, `git@github.com:KiwoomAX/x.git`, `https://github.com/KiwoomAX/x/pull/6`)는 origin 표기가 달라도 같은 코드 저장소로 판정한다.
- `cd <다른 폴더> && gh pr merge 1` 은 명령이 실행되는 폴더(지금 `_commands` 가 따라가는 폴더)로 판정한다.
- 작업 폴더가 git 코드 저장소가 아닐 때 `gh pr merge 1` 은 대상을 알 수 없으므로 거부한다.

각 항목의 테스트는 Task 1·2 의 단언에 들어 있다.

**남는 위험:** 도구 코드 저장소에서 base 가 `release_AX` 인 PR 을 병합하면 곧바로 배포된다. spec 이 병합 대상(base)을 따지지 않기로 정했으므로 이 경로는 저장소 `CLAUDE.md` 의 지시("`release_AX` 로의 push 는 사용자가 그 릴리즈를 지시했을 때만 한다")만 지킨다.

---

### Task 1: 원격 브랜치 삭제와 보호 브랜치

**Files:**
- Modify: `plugins/kw-github/hooks/git_guard.py` (`PROTECTED_BRANCHES`, `PUSH_HISTORY_OPTS`, `_push_check`, `_git_reason`, `_gh_reason`·`_gh_anywhere` 의 refs API 와 `gh pr` 부분, docstring)
- Test: `tests/test_github.ps1` (새 절 `--- guard: protected branches and branch deletion ---`)

**Interfaces:**
- Produces: `PROTECTED_BRANCHES = {"main", "master", "release_AX"}`.
- Produces: `_delete_targets(args: list[str]) -> list[str] | None`. git push 인자에서 삭제 대상을 적힌 그대로 모은다(`--delete`·`-d`·짧은 옵션 묶음 안의 `d` 뒤의 refspec 전부, `:<이름>` refspec). push 에 삭제가 없으면 `None` 을 돌려준다.
- Produces: `_plain_branch(name: str) -> bool`. `SHORT_BRANCH` 에 맞고, `HEAD` 가 아니고, `refs/`·`heads/`·`tags/` 로 시작하지 않으면 True.
- Produces (테스트): `New-GuardRepo([string]$Kind) -> string`(폴더 경로)과 `Invoke-GuardReason([string]$Cwd, [string]$Command) -> string`. 후자는 가드 출력을 `ConvertFrom-Json` 으로 풀어 `hookSpecificOutput.permissionDecisionReason` 을 돌려주고, 통과면 빈 문자열을 돌려준다. 한국어 안내는 `\uXXXX` 로 나오므로 문구 확인은 반드시 이 함수로 한다.

- [ ] **Step 1: 테스트 도우미를 쓴다.** `New-GuardRepo` 는 임시 폴더에 `git init` 하고 kind 에 따라 origin 을 둔다. `feature` 는 `https://github.com/KiwoomAX/sample-feature.git`, `feature-noorigin` 은 origin 없음이다. `shared` 와 `shared-old` 는 `https://github.com/KiwoomAX/sample-dashboard.git`, `tool` 은 `https://github.com/KiwoomAX/kw-tool.git`, `external` 은 `https://github.com/someone/other.git` 다. 두 feature 는 `.kiwoom-feature` 를 commit 한다. `shared` 는 `src/frontend/src/features/fund/menu.ts`, `src/backend/features/fund/router.py` 를 commit 하고, `shared-old` 는 빈 commit 을 만든다. 둘 다 `git update-ref refs/remotes/origin/main HEAD` 한다. 여섯 폴더는 절 끝에서 지운다.

- [ ] **Step 2: 실패하는 테스트를 쓴다.** 문자열 안의 변수는 `${k}` 로 쓴다(`"$k:"` 는 PowerShell 구문 오류다).

```powershell
foreach ($k in 'feature','feature-noorigin','shared','shared-old','tool') {
  $d = $guardRepos[$k]
  Assert "${k}: delete a named work branch" (-not (Invoke-GuardReason $d 'git push origin --delete feat/x'))
  Assert "${k}: delete with colon refspec"   (-not (Invoke-GuardReason $d 'git push origin :feat/x'))
  Assert "${k}: delete with -d"              (-not (Invoke-GuardReason $d 'git push -d origin feat/x'))
  Assert "${k}: delete Main (case differs)"  (-not (Invoke-GuardReason $d 'git push origin --delete Main'))
  foreach ($p in 'main','master','release_AX','refs/heads/main','heads/release_AX','HEAD','refs/tags/v1','tags/v1') {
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
foreach ($k in 'feature','shared','tool') {
  $d = $guardRepos[$k]; $r = (Invoke-Git $d @('remote','get-url','origin')) -replace '^https://github.com/','' -replace '\.git$',''
  Assert "${k}: refs delete API on a work branch" (-not (Invoke-GuardReason $d "gh api -X DELETE repos/$r/git/refs/heads/feat/x"))
  Assert "${k}: refuse refs delete API on release_AX" (Invoke-GuardReason $d "gh api -X DELETE repos/$r/git/refs/heads/release_AX")
}
foreach ($cmd in 'gh pr merge 1 -d','gh pr merge 1 -sd','gh pr merge 1 --delete-branch=true','gh pr close 1 --delete-branch','gh pr close 1 -d') {
  Assert "tool: refuse '$cmd'" (Invoke-GuardReason $guardRepos['tool'] $cmd)
}
Assert 'tool: refuse graphql deleteRef' (Invoke-GuardReason $guardRepos['tool'] "gh api graphql -f query='mutation{deleteRef(input:{refId:\"x\"}){clientMutationId}}'")
Assert 'shared: mixed push with a delete is still a direct push' ((Invoke-GuardReason $guardRepos['shared'] 'git push origin feat/a :feat/b') -match 'saving-work')
Assert 'external: lease push on main stays allowed' (-not (Invoke-GuardReason $guardRepos['external'] 'git push --force-with-lease origin main'))
```

- [ ] **Step 3: Run** `pwsh -NoProfile -File tests/test_github.ps1` **— 새 단언들이 FAIL 하고, 구문 오류는 없다.**

- [ ] **Step 4: `git_guard.py` 를 고친다.**
  - `PUSH_HISTORY_OPTS` 에서 `--delete` 를 뺀다(`--mirror`, `--no-verify`, `--prune` 은 남긴다).
  - `_push_check` 는 `_delete_targets` 가 목록을 돌려주면, 목록이 비었거나 대상 하나라도 `_plain_branch` 가 아니거나 보호 브랜치면 `HISTORY_REASON` 을 돌려준다. 삭제가 아닌 refspec 은 지금 규칙대로 판정한다.
  - `--dry-run` 이 있으면 `_git_reason` 은 그 push 에 이유를 주지 않는다(`PUSH_REASON` 포함). 단, `--no-verify` 는 dry-run 이어도 `HISTORY_REASON` 이다.
  - 구조를 갖춘 공유 대시보드에서 refspec 이 모두 삭제인 push 는 `PUSH_REASON` 을 주지 않는다. 삭제와 일반 refspec 을 섞은 push 는 지금처럼 `PUSH_REASON` 을 준다.
  - refs API(`ANY_REFS`, `COMPANY_REFS`)는 `DELETE repos/<o>/<r>/git/refs/heads/<name>` 이고 `_plain_branch(name)` 이며 보호 브랜치가 아니면 이유를 주지 않는다. 이 요청은 `GH_WRITE_REASON` 에서도 뺀다. 나머지 refs 쓰기는 지금처럼 `HISTORY_REASON` 이다. graphql `updateRef`·`deleteRef` 는 지금처럼 거부한다.
  - `gh pr merge`·`gh pr close` 에 `--delete-branch`(`=값` 포함)나, `-` 하나로 시작하고 `d` 를 포함하는 짧은 옵션 묶음이 있으면 폴더와 무관하게 새 이유 `DELETE_BRANCH_REASON` 으로 거부한다. 문구: "검토 요청을 처리할 때 branch 를 함께 지우는 옵션은 차단됩니다. 처리한 뒤 `git push origin --delete <branch>` 로 branch 이름을 적어 지워 주세요."
  - `HISTORY_REASON` 이 적용되는 코드 저장소 범위(`main()` 483행 조건)는 바꾸지 않는다.

- [ ] **Step 5: Run** `pwsh -NoProfile -File tests/test_github.ps1` **— 전부 PASS.** 기존 단언 중 바뀐 규칙과 반대되는 것(예: 기능 코드 저장소에서 모든 삭제를 거부한다는 단언)은 spec 표대로 고친다.

- [ ] **Step 6: Commit** `feat(kw-github): 보호 브랜치가 아닌 원격 branch 삭제를 허용하고 release_AX 를 보호`

### Task 2: PR 병합, 코드 저장소 삭제, 공개 설정 변경

**Files:**
- Modify: `plugins/kw-github/hooks/git_guard.py` (`anywhere_reason`, `_gh_anywhere`, `_gh_reason`, `_pr_merge_repo`, `main`)
- Test: `tests/test_github.ps1` (새 절 `--- guard: pr merge and repo settings ---`)

**Interfaces:**
- Consumes: Task 1 의 `New-GuardRepo`, `Invoke-GuardReason`, `$guardRepos`.
- Produces: `merge_targets(command: str, cwd: str) -> list[tuple[str, str | None]]`. `lease_pushes` 와 같은 방식으로 명령을 나눠, PR 병합(`gh pr merge`, `PUT repos/<o>/<r>/pulls/N/merge`)마다 (실행 폴더, 대상 코드 저장소 값)을 돌려준다. 대상 값은 `-R`/`--repo` 값, PR 주소, API 경로의 `<o>/<r>`, `GH_REPO` 순서로 찾고, 없거나 `{owner}/{repo}` 이면 None 이다.
- Produces: `_repo_id(value: str) -> tuple[str, str] | None`. `owner/name`, https URL, ssh URL, PR 주소를 소문자 (owner, name) 으로 바꾸고, 못 바꾸면 None 이다.
- Produces: `REPO_REASON = "KiwoomAX 코드 저장소 삭제와 코드 저장소 공개 설정 변경은 차단됩니다. AX팀에 문의해 주세요."`

- [ ] **Step 1: 실패하는 테스트를 쓴다.**

```powershell
$tool = $guardRepos['tool']; $feature = $guardRepos['feature']; $shared = $guardRepos['shared']; $external = $guardRepos['external']
foreach ($k in 'tool','shared-old') {
  $d = $guardRepos[$k]; $r = (Invoke-Git $d @('remote','get-url','origin')) -replace '^https://github.com/','' -replace '\.git$',''
  foreach ($cmd in "gh pr merge 6 --merge", "gh pr merge 6 -R $r", "gh pr merge 6 -R https://github.com/$r.git", "gh pr merge 6 -R git@github.com:$r.git",
                   "gh pr merge https://github.com/$r/pull/6", "GH_REPO=$r gh pr merge 6", "gh api -X PUT repos/$r/pulls/6/merge", 'gh api -X PUT repos/{owner}/{repo}/pulls/6/merge') {
    Assert "${k}: allow '$cmd'" (-not (Invoke-GuardReason $d $cmd))
  }
}
foreach ($k in 'feature','feature-noorigin','shared') {
  Assert "${k}: gh pr merge points to pr-merge" ((Invoke-GuardReason $guardRepos[$k] 'gh pr merge 6') -match 'pr-merge')
  Assert "${k}: {owner} merge API points to pr-merge" ((Invoke-GuardReason $guardRepos[$k] 'gh api -X PUT repos/{owner}/{repo}/pulls/6/merge') -match 'pr-merge')
}
Assert 'tool: refuse -R another KiwoomAX repo'   (Invoke-GuardReason $tool 'gh pr merge 6 -R KiwoomAX/sample-feature')
Assert 'tool: refuse GH_REPO another KiwoomAX repo' (Invoke-GuardReason $tool 'GH_REPO=KiwoomAX/other gh pr merge 6')
Assert 'tool: refuse graphql mergePullRequest' (Invoke-GuardReason $tool "gh api graphql -f query='mutation{mergePullRequest(input:{pullRequestId:\"x\"}){clientMutationId}}'")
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
```

- [ ] **Step 2: Run** `pwsh -NoProfile -File tests/test_github.ps1` **— 새 단언들이 FAIL.**

- [ ] **Step 3: `git_guard.py` 를 고친다.**
  - `anywhere_reason` 은 폴더와 무관한 것만 판정한다. graphql 병합·ref 쓰기, Task 1 의 `DELETE_BRANCH_REASON` 이 여기에 든다. 대상이 KiwoomAX 인 코드 저장소 삭제(`gh repo delete` 의 인자, 인자가 없으면 `GH_REPO`, `DELETE repos/KiwoomAX/<r>`)는 `REPO_REASON` 이다. 공개 설정 변경도 소유자와 관계없이 `REPO_REASON` 이다. 대상은 `gh repo edit` 의 `--visibility` 와, 경로가 정확히 `repos/<o>/<r>` 인 PATCH 중 `private`·`visibility` 필드나 `--input` 이 있는 요청이다. `GH_REPO` 로 PR 병합을 거부하던 줄(지금 367행)은 지운다.
  - `main()` 은 `merge_targets` 의 각 항목을 판정한다. 대상 값이 있고 `_repo_id` 가 작업 폴더 origin 의 `_repo_id` 와 다른 경우, owner 가 `kiwoomax` 면 거부하고 아니면 통과한다. 대상 값이 None 이거나 origin 과 같으면 작업 폴더 종류로 판정한다. 저장 전용 코드 저장소면 `PR_MERGE_REASON` 이다. 도구 코드 저장소, 구조를 옮기지 않은 공유 대시보드, 외부 코드 저장소면 통과한다. git 코드 저장소가 아니면 `PR_MERGE_REASON` 으로 거부한다. `blocked_commands` 는 PR 병합을 더는 돌려주지 않는다.
  - 대상을 적지 않은 `gh repo delete` 는 `GH_REPO` 도 없으면 작업 폴더가 KiwoomAX 일 때 `REPO_REASON` 으로 거부한다.
  - 저장 전용 코드 저장소의 `GH_WRITE_REASON`(병합 API 이외의 쓰기, merges·contents API 포함)은 그대로 둔다.

- [ ] **Step 4: Run** `pwsh -NoProfile -File tests/test_github.ps1` **— 전부 PASS.**

- [ ] **Step 5: Commit** `feat(kw-github): 도구 코드 저장소의 검토 요청 병합을 허용하고 판정을 작업 폴더 기준으로 바꿈`

### Task 3: pre-push 훅과 삭제 허용 환경 변수

**Files:**
- Modify: `plugins/kw-github/scripts/history_guard.py` (`HOOK_TEXT`, `TAG_REASON`, `DELETE_ENV` 삭제), `plugins/kw-github/scripts/github_merge.py:39-44`, `plugins/kw-github/scripts/main_branch.py:140-141`
- Test: `tests/test_github.ps1` (새 절 `--- pre-push hook ---`)

**Interfaces:**
- Consumes: `history_guard.install(top, deadline=None)`(이름 유지), `main_branch._delete_old(top, old, deadline)`.
- Produces (테스트): `New-PrePushRepo -> @{ Remote = <bare 경로>; Repo = <clone 경로> }`. 임시 bare 원격에 `main`, `master`, `release_AX`, `feat/x`, `feat/y` branch 와 태그 `v1` 을 올린다. `feat/y` 에는 다른 이메일로 만든 commit 을 하나 더 올린다. 그다음 clone 하고 `python -c "import sys; sys.path.insert(0, r'<scripts>'); import history_guard; history_guard.install(r'<clone>')"` 로 훅을 설치한다.

- [ ] **Step 1: 실패하는 테스트를 쓴다.** 환경 변수 `KW_GITHUB_BRANCH_DELETE` 없이 실행한다.

```powershell
$pp = New-PrePushRepo
function Test-Push([string[]]$a) { git -C $pp.Repo push @a 2>&1 | Out-Null; return $LASTEXITCODE -eq 0 }
Assert 'pre-push: delete a work branch'   (Test-Push @('origin','--delete','feat/x'))
Assert 'pre-push: refuse deleting main'    (-not (Test-Push @('origin','--delete','main')))
Assert 'pre-push: refuse deleting release_AX' (-not (Test-Push @('origin','--delete','release_AX')))
Assert 'pre-push: refuse deleting a tag'   (-not (Test-Push @('origin','--delete','refs/tags/v1')))
Assert 'pre-push: refuse overwriting main' (-not (Test-Push @('--force','origin','HEAD~1:main')))
Assert 'pre-push: refuse overwriting another person''s commit' (-not (Test-Push @('--force','origin','main:feat/y')))
Invoke-Py @('-c', "import sys; sys.path.insert(0, r'$Scripts'); import main_branch; main_branch._delete_old(r'$($pp.Repo)', 'master', None)")
Assert 'pre-push: save script deletes remote master' (-not (Invoke-Git $pp.Remote @('branch','--list','master')).Trim())
Assert 'no branch-delete environment variable left' (-not (Select-String -Path (Join-Path $PluginDir 'scripts/*.py') -Pattern 'KW_GITHUB_BRANCH_DELETE|DELETE_ENV'))
```

- [ ] **Step 2: Run** `pwsh -NoProfile -File tests/test_github.ps1` **— 새 단언들이 FAIL**(master 삭제와 환경 변수 단언).

- [ ] **Step 3: 고친다.** `HOOK_TEXT` 의 branch 삭제 분기를 `refs/heads/main` 이나 `refs/heads/release_AX` 일 때만 거부하도록 바꾸고, 덮어쓰기 분기의 `main` 비교에 `release_AX` 를 추가한다. 이 훅이 쓰는 거부 문구는 `PRE_PUSH_HISTORY_REASON = "main·release_AX 의 기록을 지우거나 덮어쓰는 push(업로드)는 차단됩니다. AX팀에 문의해 주세요."` 로 따로 둔다(master 를 적지 않는다). `TAG_REASON` 은 "GitHub 의 태그 삭제와 덮어쓰기는 차단됩니다. 태그는 지우지 않고 새 이름으로 만들어 주세요." 로 바꾼다. `DELETE_ENV` 와 두 호출의 `env=` 인자를 지운다. 이미 설치된 훅은 저장 스크립트가 명령마다 다시 설치하므로(`save_work.ensure_history_guard`) 별도 전환 코드는 쓰지 않는다.

- [ ] **Step 4: Run** `pwsh -NoProfile -File tests/test_github.ps1` **— 전부 PASS.**

- [ ] **Step 5: Commit** `feat(kw-github): pre-push 훅이 main·release_AX·태그만 지키고 삭제 허용 환경 변수를 없앰`

### Task 4: 안내 문구와 문서

**Files:**
- Modify: `plugins/kw-github/hooks/git_guard.py` (docstring, `HISTORY_REASON`), `plugins/kw-github/skills/saving-work/SKILL.md` 와 `references/pull-request.md` 중 가드 설명이 있는 곳, `README.md` 의 kw-github 가드 설명(있으면)
- Test: `tests/test_github.ps1`

**Interfaces:**
- Consumes: Task 1 의 `Invoke-GuardReason`, Task 2 의 `REPO_REASON`, Task 3 의 `PRE_PUSH_HISTORY_REASON`.

- [ ] **Step 1: 실패하는 테스트를 쓴다.**

```powershell
$g = Read-TextOrEmpty (Join-Path $Hooks 'git_guard.py'); $h = Read-TextOrEmpty (Join-Path $PluginDir 'scripts/history_guard.py')
Assert 'the guard docstring names release_AX as protected' ($g -match 'release_AX')
Assert 'protected-branch reason names release_AX' ((Invoke-GuardReason $guardRepos['tool'] 'git push origin --delete main') -match 'release_AX')
Assert 'unknown-target reason asks for a branch name' ((Invoke-GuardReason $guardRepos['tool'] 'git push origin --delete HEAD') -match 'branch 이름')
Assert 'repo delete reason does not talk about branches' (-not ((Invoke-GuardReason $guardRepos['external'] 'gh repo delete KiwoomAX/x --yes') -match 'branch'))
$m = [regex]::Match($h, 'PRE_PUSH_HISTORY_REASON = "([^"]+)"')
Assert 'pre-push reason found and does not name master' ($m.Success -and -not $m.Groups[1].Value.Contains('master'))
Assert 'AX team contact only in the three allowed reasons' (-not ([regex]::Matches($g + $h, '"[^"]*AX팀에 문의[^"]*"') | Where-Object { $_.Value -notmatch 'main|release_AX|코드 저장소' }))
```

- [ ] **Step 2: Run — FAIL.**

- [ ] **Step 3: 고친다.** `HISTORY_REASON` 을 두 경우로 나눈다. 보호 브랜치에는 "main·master·release_AX 의 기록을 지우거나 덮어쓰는 push(업로드)는 차단됩니다. AX팀에 문의해 주세요." 를 쓴다. 대상을 알 수 없는 삭제(`--mirror`, `--prune`, `HEAD`, 앞부분을 붙인 이름)에는 새 `UNKNOWN_TARGET_REASON = "지울 branch 를 명령에서 알 수 없는 push(업로드)는 차단됩니다. branch 이름을 적어 git push origin --delete <branch> 로 지워 주세요."` 를 쓴다. docstring 을 spec 의 「계속 막을 작업」·「풀어 줄 작업」 표와 맞추고, 결정 기록에 "2026-12-15 사용자 결정: 꼭 지킬 것만 막는다(2026-11-10·11-12 결정 대체)"를 추가한다. `saving-work` 문서에서 가드가 모든 병합·삭제를 막는다는 설명을 바뀐 규칙으로 고친다(`grep -rn "가드\|gh pr merge\|삭제" plugins/kw-github/skills/saving-work` 로 찾는다).

- [ ] **Step 4: 전체 테스트를 실행한다.** `foreach ($t in Get-ChildItem tests/test_*.ps1) { pwsh -NoProfile -File $t.FullName }` 결과 모든 파일에 실패가 없다. `claude plugin validate .` 가 통과한다(버전 경고는 정상).

- [ ] **Step 5: Commit** `docs(kw-github): 가드 설명과 안내 문구를 바뀐 규칙에 맞춤`

리뷰 반영 뒤 다시 리뷰하지 않는다. 반영한 지적은 판정 규칙을 spec 표에 맞추거나 테스트 형식을 바로잡은 것이고, spec 을 바꾸는 지적은 없었다.
<!-- spec-review: passed -->
