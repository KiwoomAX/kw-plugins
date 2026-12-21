# saving-work 재개발 설계

> 2026-12-16 재건축 설계(`2026-12-16-rebuild-design.md`)로 바뀐 내용이 있다.

목적·출발점·차이 목록은 내러티브 `docs/superpowers/narratives/2026-12-05-saving-work-redev.md` 에 있다. 이 문서는 구간별로 무엇을 어떻게 바꾸는지만 적는다.

## 의도

비개발자 사무직 직원이 Claude Code 로 코드(기능·앱·화면·스크립트)를 만들면, git 과 GitHub 를 몰라도 작업이 KiwoomAX 저장소에 등록되고 commit 되고 검토 화면 확인 뒤 올라가게 유도한다. 유도이므로 다른 경로를 금지하지 않는다(사용자 기준: 저장 스크립트가 모든 시나리오를 처리하지 못하면 거부하지 않는다).

## 목표·비목표·실패로 보는 결과

목표
- 직접 `git commit`·`git push` 가 Claude 훅에 거부되지 않는다.
- 사본 작업 폴더(git worktree, 스킬이 쓰는 이름) 둘 이상에서 저장 스크립트 commit 이 각자 성공한다.
- 스킬·설명·사내 공통 지침이 비개발자 사무직을 대상으로, 저장 스크립트를 권장 경로로 안내한다.
- `saving-work` 스킬 본문만 읽어도 기본 흐름(등록 → commit → 검토 화면 → 업로드)을 따를 수 있다.

비목표
- 등록 대상 확장(문서·자동화 파일). 사용자가 코드로 두기로 했다(2026-12-05).
- 업로드 시점 변경. 검토 화면 방식(출발점 브랜치)을 유지한다.
- 저장 스크립트 명령·결과 형식 변경(작업 공간 수정 제외), 공유 대시보드·검토 요청·기능 이전 동작 변경.
- 직접 commit 에도 비밀값 검사를 거는 장치(git `pre-commit` 훅 등).

실패로 보는 결과
- 기록을 지우는 push, 남의 commit 덮어쓰기, 태그 삭제, `gh pr merge` 가 거부되지 않게 되는 것.
- 스킬이 비개발자에게 git 용어를 쓰게 하거나, 기본 흐름 단계가 참조 문서로 빠져 Claude 가 업로드 전 검토를 생략하는 것.
- 기존 시험(`tests/test_github.ps1`)이 깨지는 것. 다만 이번 설계로 뜻이 바뀌는 단언(직접 push 거부 시험 등)은 새 동작에 맞게 고친다.
- 회사 밖 계정에 레포를 만들어 올리거나 레포 공개 설정을 바꾸는 요청이 거부되지 않게 되는 것.

감수하는 손실(사용자가 2026-12-05 질문 2번의 대가로 받아들임)
- 직접 `git commit` 은 commit 때의 비밀값·데이터 검사를 생략한다.
- 직접 `git push` 는 검토 화면 확인(`--reviewed`)을 생략한다. 이를 금지하는 장치는 스킬 문장뿐이다.

## 방법 비교

| 방법 | 내용 | 판단 |
|---|---|---|
| 거부 해제 + 권장 경로 안내(채택) | Claude 훅의 직접 commit·push 거부를 없애고 기록 손실 차단만 남긴다. 스킬은 저장 스크립트를 권장한다. | 사용자 기준에 맞는다. 직접 commit 의 검사 생략은 감수한다. |
| 거부 유지 + 저장 스크립트 보강 | 작업 공간·합치기·실패 대체 경로를 모두 저장 스크립트에 넣는다. | 시나리오를 모두 덮었다고 확인할 방법이 없어 사용자 기준을 만족시킬 수 없다. |
| 거부를 경고로 바꾸기 | 거부 대신 안내 문장만 낸다. | Claude Code 훅의 경고는 실행을 멈추지 않으면서 세션마다 같은 문장을 반복해 읽게 한다. 이득이 적어 기각(세션 판단). |

## 구간별 설계

### worktree — 별도 작업 공간 commit

- 출발점 브랜치에 05368fd 를 가져온 뒤 `tests/test_github.ps1` 의 subagent work folders 시험 2건이 실패한다: 「a second subagent work folder commits while fix/a also has unpushed commits」, 「a subagent work folder does not take a branch another folder uses」. 원인을 찾아 `save_work.py` 의 작업 브랜치 선택을 고친다.
- 계약: 연결된 작업 공간에서는 그 작업 공간의 현재 브랜치(또는 새 작업 브랜치)만 후보로 삼고, 다른 작업 공간이 쓰는 브랜치로 옮기지 않는다. 주 작업 폴더의 동작은 바꾸지 않는다.

### guard — 직접 commit·push 거부 해제

- `hooks/git_guard.py` 에서 `SAVE_REASON` 을 내는 판정 중 `git commit`·`git push`(236행 부근)와 저장 전용 레포에서 강제 push 를 `SAVE_REASON` 으로 바꾸는 처리(456행 부근)를 없앤다. 강제 push 는 KiwoomAX 레포와 같은 `FORCE_REASON`·lease 규칙을 받는다.
- 남기는 판정: `gh repo create --push`, `gh api repos/...` 쓰기(이슈 제외). 회사 밖 계정에 레포를 만들어 올리거나 공개 설정을 바꾸는 요청은 되돌릴 수 없어 저장 스크립트의 회사 밖 업로드 동의(`other-owner`) 절차로만 한다. 거부 문구는 「GitHub 저장소 만들기와 설정 변경은 saving-work 로 한다.」처럼 commit·push 를 말하지 않게 바꾼다.
- 남기는 판정: `HISTORY_REASON`(기록 삭제·main/master·태그 덮어쓰기·ref 삭제), `OTHERS_REASON`(남의 commit 덮어쓰기), `FORCE_REASON`(lease 형태가 아닌 강제 push), `PR_MERGE_REASON`(`gh pr merge`·merge API). 지금처럼 KiwoomAX 레포와 저장 전용 레포(기능 레포·지원 구조 공유 대시보드, origin 이 KiwoomAX 밖이어도)에 적용한다.
- 지원 구조 공유 대시보드 레포에서는 직접 `git push` 거부를 유지하고 직접 commit 만 허용한다(사용자 결정 2026-12-05, 원문 「권장안대로」). 직접 push 가 셀프 리뷰·import 확인·검토 화면을 거치지 않고 공유 main 에 반영되어 다른 사람의 기능을 깨뜨릴 수 있기 때문이다. 이 판정은 함수 하나에 둔다.
- 모듈 설명(파일 첫 docstring)을 새 판정에 맞게 고친다.
- `hooks/session_start.py`: 거부를 전제로 한 문장은 없다(근거 대조 확인). 대신 docs 구간이 옮기는 절을 이름으로 가리키는 문장(`SHARED_UNPUSHED_NOTE` 의 「공유 대시보드 레포」의 「올리기 흐름」, `PR_BRANCH_NOTE` 의 「PR 추가 수정」)을 새 위치로 고친다. 새 위치: 공유 대시보드 절은 `skills/saving-work/references/shared-dashboard.md`, 검토 요청 절은 `skills/saving-work/references/pull-request.md`. 절 이름은 그대로 둔다.
- 시험: 기능 레포에서 `git commit`·`git push` 통과(기존 단언 「the guard denies a direct git push in a feature folder」는 통과로 뒤집는다), 기록 삭제 push 거부 유지, `gh pr merge` 거부 유지, `gh repo create --push` 거부 유지, 공유 대시보드 직접 push 는 결정대로.

### docs — 도우미 정체성 문서

- 대상 표현: 「사내 개발자」 → 「코드를 만드는 사무직 직원(git·GitHub 를 모름)」. 스킬 안 「개발자」 호칭은 그대로 두어도 되지만, 설명(description)과 첫 단락은 바꾼다.
- 경로 문장: 「commit 과 push 는 언제나 save_work.py 로 한다 … 가드 훅도 거부한다」 → 「commit 과 업로드는 저장 스크립트로 한다. 저장 스크립트만 비밀값·데이터 파일을 검사하고 검토 화면 확인 여부를 확인하기 때문이다. 저장 스크립트가 처리하지 못하는 상황(사본 작업 폴더의 branch 합치기, 저장 스크립트 오류 등)에서는 git 을 직접 써도 되지만 GitHub 업로드는 언제나 검토 화면 확인 뒤 저장 스크립트로 한다.」 `gh pr merge` 를 저장 가드가 거부한다는 문장은 사실이므로 둔다.
- 「결과 처리」 절의 「branch 를 `git merge` 로 합치거나 지우지 않는다」는 「개발자 작업 branch 를 임의로 합치거나 지우지 않는다. 사본 작업 폴더의 branch 를 합치는 일처럼 저장 스크립트가 처리하지 못하는 합치기만 git 으로 한다」로 바꾼다.
- 본문 분리: `SKILL.md` 에 남길 절은 소개, commit, 결과 처리, commit 명의, 업로드 전 검토, push 절차, 기본 branch 맞추기, AX팀 변경 반영, 작업 이슈(push 절차 3·4단계가 필요로 함), 남은 임시 보관(세션 시작 훅이 가리킴). 옮길 절은 기능 이슈에 남기는 기록(→ `references/issues.md`), 검토 요청·검토 요청 반영·PR 추가 수정(→ `references/pull-request.md`, 기존 `references/pr-edit.md` 는 그대로 두고 새 파일에서 가리킴), 공유 대시보드 레포 전체(→ `references/shared-dashboard.md`). 세션 시작 훅이 가리키는 절 이름은 바꾸지 않는다(새 위치는 guard 구간이 훅 문장에 반영). 남는 본문에서 옮긴 절을 가리키는 곳은 「`${CLAUDE_PLUGIN_ROOT}/skills/saving-work/references/<파일>` 를 Read 해 따른다」로 잇는다. 공유 대시보드 레포에서 작업할 때는 본문 첫머리에서 그 참조 문서를 먼저 읽게 한다.
- 문장 내용은 옮기기만 하고 바꾸지 않는다(정체성 문장, 경로 문장, `git merge` 문장, 절을 옮겨 파일이 갈라진 「위/아래 「…」」 참조 제외). 옮긴 절은 본문의 조건 문장(버그·이슈 기록, 검토 요청, 공유 대시보드)에서 Read 로 잇는다. `tests/test_github.ps1` 은 구간마다 고칠 절을 나눠 소유한다: docs 는 「--- skills ---」 절, guard 는 「--- guard ---」·「--- shared dashboard repo ---」 절, worktree 는 「--- subagent work folders ---」 절.
- `starting-feature-repo/SKILL.md`·`git_terms.md`·`plugin.json`·`marketplace.json` 의 kw-github 설명도 대상 표현을 맞춘다. 저장소 `docs/style-guide.md` 를 따른다.

### tower — 사내 공통 지침

- `plugins/kw-control-tower/templates/claude-md-ko.md` 의 kw-github 문단을 바꾼다: 코드를 새로 만들거나 고칠 때 `starting-feature-repo` 로 작업 폴더를 등록하고, 기능 단위마다 `saving-work` 로 묻지 않고 commit 하고, 업로드는 사용자가 올려 달라고 할 때 검토 화면으로 확인받은 뒤 한다.
- 이미 다른 저장소에서 작업 중일 때의 문단은 유지한다.

### integrate — 메인 세션

- 구간 브랜치를 `feat/redev-saving-work` 에 합치고 `tests/test_github.ps1`·`tests/test_control_tower.ps1` 전체를 실행한다.
- push·PR 은 사용자 승인 뒤, 병합은 사용자가 한다.

## 공통 사항

- 비밀값: 시험에 실제 토큰을 넣지 않는다. 가짜 값은 실행 때 만든다. 직접 commit·push 는 commit 때 검사를 생략하므로(감수하는 손실), 업로드 전 검사(검토 화면 점검, `upload` 검사, pre-push 훅)는 그대로 두고 스킬은 업로드를 저장 스크립트로 하라고 적는다. 직접 commit 한 내용도 업로드 때 검사되는지는 기존 시험 「a secret in the upload is found and warned in the conclusion」(검토 화면 점검)과 `upload` 검사 시험이 그대로 통과하는지로 확인한다.
- 권한·승인: 저장소 밖으로 나가는 행동은 integrate 의 push·PR 뿐이고 사용자 승인을 받는다.
- 오류 처리: Claude 훅은 판단하지 못하면 거부하는 지금 규칙(`저장 가드가 판단하지 못해 막았다`)을 유지한다. 사본 작업 폴더 수정 뒤에도 저장 스크립트는 기존 결과 형식(`status`·`message`·`detail`)만 쓴다. 사본 작업 폴더가 이미 작업 branch 에 있으면 `--branch` 를 무시하고 그 branch 에 commit 하고, `worktree-agent-` branch 에 있으면 `--branch` 이름으로 새 작업 branch 를 만든다. 그 이름을 다른 폴더가 쓰고 있으면 `failed` 와 이유를 `detail` 에 낸다(기존 시험이 정한 동작).
- 성능·자원: commit·일반 push 판정에서 git 실행이 줄어든다. 늘어나는 곳은 origin 이 KiwoomAX 밖인 저장 전용 레포의 lease push(남의 commit 검사로 로컬 git 몇 번)와 push 마다 공유 대시보드 여부 확인(`shared_repo.repo_kind`·`supported`, 지금도 저장 전용 판정에 쓰는 호출)이다. 지금도 같은 레포 판정을 하므로 감수한다.
- 되돌리기: 모든 변경은 이 작업 브랜치의 commit 이고 병합 전까지 사내 PC 에 영향이 없다.
- 사용자 결정 아닌 제약: Windows PowerShell 5·7 전제(저장소 `CLAUDE.md`), 저장소 문구 규칙(`docs/style-guide.md`), 플러그인 버전 번호 없음(`plugin.json`), 시니어 2명·시니어당 워커 1명(MCP 기본값).

## 빌더에게 맡기는 판단

- 작업 공간 실패 2건의 원인과 고치는 방법.

리뷰 기록은 `docs/superpowers/reviews/2026-12-05-saving-work-redev-review.md` 에 있다. 반영한 지적은 범위를 줄이거나(회사 밖 레포 생성 거부 유지) 문장·절 위치를 정한 것이라 설계를 다시 틀리게 만들 지적이 남지 않아, 다시 리뷰하지 않는다. 공유 대시보드 직접 push 는 사용자가 거부 유지로 정했다(2026-12-05).

<!-- spec-review: passed -->
