# saving-work 재개발 내러티브 (2026-12-05)

## 목적

사용자 원문(2026-12-04): 「saving-work 는 애초에, 비개발자 사무직 인원들이 클로드 코드를 쓸때 github 에 대해서 몰라도, 작업 내용을 kiwoomAX 조직하의 레포를 등록하고 자연스럽게 원격으로 푸시하는 방식으로 관리를 유도하고자 한 목적이야.」

그래서 kw-github 의 훅·스킬·스크립트는 세 가지를 해야 한다. 비개발자가 Claude Code 로 무언가를 만들기 시작하면 작업 폴더가 KiwoomAX 저장소로 등록되고, 작업이 끝날 때마다 commit 되고, 그 commit 이 사용자가 git 이나 GitHub 를 몰라도 원격에 올라가야 한다. 「유도」이므로 이 경로가 가장 쉬운 길이어야 하고, 다른 길을 금지해서 강제하지는 않는다.

## 출발점

재개발은 사용자가 이미 고친 브랜치 `feat/upload-review-page`(0c46fc3, 원격에 없음)에서 시작한다. 사용자 원문(2026-12-05): 「직전에 푸시는 안했지만, saving work 의 푸시 하겠냐 질문이 과도하고, 제대로 업무 완료 안되고 하는게 보였음. 그래서 그걸 고치긴 했거든?」 그 브랜치는 commit 마다 하던 「올릴까요?」 질문을 없애고, 작업을 마칠 때와 세션을 시작할 때 「'올려줘'라고 말씀해 주세요」 한 줄만 알리며, 개발자가 올려 달라고 하면 업로드 전 검토 화면(PC 에서 여는 HTML)을 보여 확인받은 뒤 올린다. 설계는 `docs/superpowers/specs/2026-12-01-upload-review-page-design.md` 에 있다.

작업 브랜치 `feat/redev-saving-work` 는 아래 순서로 만들었다. 작업 폴더는 `D:/projects/kw-plugins/.claude/worktrees/redev-saving-work` 다.
1. `feat/upload-review-page`(0c46fc3)에서 시작했다.
2. 별도 작업 공간 commit 수정 05368fd(`fix/save-work-linked-worktree`)를 cherry-pick 했다.
3. `origin/main`(551471c)을 합쳤다. 검토 화면 브랜치가 갈라진 뒤 `main` 에 들어간 강제 push 완화(PR #131)와 searching-winus 변경이 들어왔고 충돌은 없었다.

`feat/upload-review-page` 원본 브랜치와 main 작업 폴더는 고치지 않는다. 업로드 때 그 브랜치의 commit 은 이 작업 브랜치에 포함된 채 함께 올라간다.

## 지금 구현과 원래 의도의 차이

출발점 브랜치 기준으로 확인했다.

1. **대상이 개발자다.** 두 스킬 설명(`saving-work`, `starting-feature-repo`)과 `plugin.json`·`marketplace.json` 의 kw-github 설명이 「사내 개발자」를 대상으로 적혀 있다. 세션 시작 안내(`hooks/session_start.py` 의 `START_NOTE`)와 사내 공통 지침 원본(`plugins/kw-control-tower/templates/claude-md-ko.md`, 각 PC 의 `~/.claude/kw-ax/claude-md-ko.md` 로 복사됨)도 「개발자」·「회사 기능」 표현을 쓴다. 등록 대상(기능·앱·화면·스크립트 코드)은 그대로 둔다.
2. **유도가 아니라 강제다.** Claude 훅(`hooks/git_guard.py`)이 기능 레포와 공유 대시보드 레포에서 직접 `git commit`·`git push` 와 `gh` 의 push 를 거부한다. 사용자 기준(「saving-work 가 모든 시나리오를 처리할 수 있으면 막아도 되고, 그렇지 않다면, 막지는 말아야」)에 따르면 거부할 수 없다. 저장 스크립트가 처리하지 못하는 시나리오가 확인됐기 때문이다.
   - 별도 작업 공간(git worktree) 두 곳 이상: 둘째 작업 공간의 commit 이 다른 작업 공간의 브랜치로 옮기다 「already used by worktree」로 실패한다(2026-12-04 재현). 수정 commit 은 가져왔고 시험으로 확인해야 한다.
   - 브랜치 합치기: 스킬이 `git merge` 로 합치지 말라고 안내하고 저장 스크립트에 합치기 명령이 없다.
   - 저장 스크립트가 실패하거나 시간을 넘길 때 다른 commit 경로가 없다.
3. **기본 흐름이 개발자 문서에 묻혀 있다.** `skills/saving-work/SKILL.md` 는 451줄이고, 비개발자 기본 흐름(등록 → commit → 검토 화면 → 업로드) 사이에 작업 이슈·기능 이슈·검토 요청(PR)·공유 대시보드 절차가 섞여 있다. Claude 가 매 세션 이 문서 전체를 읽어야 기본 흐름을 따른다.
4. **업로드는 요청할 때만 일어난다.** 출발점 브랜치에서 업로드는 개발자가 「올려줘」라고 말할 때만 시작한다. 말하지 않으면 작업은 PC 에만 남고, 작업 끝·세션 시작의 한 줄 안내가 유일한 유도 장치다. 사용자가 질문이 과하다고 보고 고친 결과이므로 이번 재개발에서는 이 방식을 유지하는 안을 권한다(확인 질문에 포함).

## 재개발 방향

saving-work 를 **비개발자의 작업을 KiwoomAX 저장소에 자연스럽게 남기는 도우미**로 다시 정의한다.

- 등록: 비개발자가 코드(기능·앱·화면·스크립트)를 만들기 시작하면 세션 시작 안내와 사내 공통 지침이 작업 폴더 등록을 먼저 하게 한다. 등록 대상은 지금처럼 코드로 둔다(사용자 원문, 2026-12-05: 「아냐 그래도 등록 대상은 코드로 하자」). 데이터 파일·비밀값은 지금처럼 저장 스크립트가 빼고 올린다.
- commit: 지금처럼 작업 단위가 끝나면 묻지 않고 한다.
- 업로드: 출발점 브랜치의 방식(한 줄 안내, 요청 시 검토 화면, 확인 뒤 업로드)을 유지한다.
- 강제 해제: 직접 `git commit`·`git push` 거부를 없애고, 회사 저장소의 기록을 지우는 push·남의 commit 덮어쓰기·태그 삭제 차단과 `gh pr merge` 판정은 남긴다. 저장 스크립트는 권장 경로로 안내한다.
- 기본 흐름 분리: 스킬 본문은 비개발자 기본 흐름만 짧게 두고, 이슈·검토 요청·공유 대시보드 절차는 참조 문서로 옮긴다. 공유 대시보드와 검토 요청의 동작 자체는 바꾸지 않는다.

## 제약과 감수하는 손실

- 직접 commit 하면 commit 때의 비밀값·데이터 검사를 생략하게 된다. 이 손실은 감수한다. 업로드 전 검사(검토 화면 점검, `upload` 의 검사, pre-push 훅)는 그대로 둔다. 다만 저장 스크립트가 아닌 `git push` 로 올리면 검토 화면도 생략되므로, 스킬과 안내는 업로드를 언제나 저장 스크립트로 하라고 적는다.
- 플러그인 파일에 버전 번호가 없다. 바뀐 동작은 이 저장소 `main` 에 병합된 뒤 각 PC 의 플러그인이 갱신될 때 적용된다.
- `feat/upload-review-page` 원본 브랜치와 `.worktrees` 의 다른 브랜치에는 손대지 않는다.
- kiwoom-dev MCP 의 대시보드 안내(`kdev/modules/dashboard/content/playbook.md`, `phases.py`)는 다른 세션 몫이라 고치지 않고, 바뀌어야 할 문장 목록만 최종 보고에 적는다.
- Windows PowerShell 5·7 에서 실행되는 전제를 지킨다(저장소 `CLAUDE.md`).

## 우선순위

별도 작업 공간 commit 과 강제 해제가 MCP 흐름의 작업을 직접 가로막으므로 먼저 한다. 문서와 사내 공통 지침은 동작이 정해진 뒤 맞춘다. 마지막에 메인 세션이 전체 시험과 업로드를 한다.

## 구간

- **worktree**(B): 저장 스크립트가 연결된 작업 공간에서 자기 브랜치만 후보로 삼아, 작업 공간 둘 이상이 각자 commit 한다. 가져온 수정 commit 을 시험으로 확인하고 부족하면 고친다. 파일: `plugins/kw-github/scripts/save_work.py`, `tests/test_github.ps1#작업 공간`.
- **guard**(B): Claude 훅에서 직접 commit·push 거부를 없애고 기록 삭제·덮어쓰기·태그 삭제 차단과 `gh pr merge` 판정은 남긴다. 세션 시작 훅이 거부를 전제로 한 문장이 있으면 함께 고친다. 파일: `plugins/kw-github/hooks/git_guard.py`, `plugins/kw-github/hooks/session_start.py`, `tests/test_github.ps1#가드`.
- **docs**(C): 스킬·설명·용어 문서를 도우미 정체성(대상 비개발자 사무직, 목적 KiwoomAX 등록과 자연스러운 업로드)에 맞추고, 직접 commit·push 거부 문장을 권장 경로 문장으로 바꾸고, 개발자용 절차를 참조 문서로 옮긴다. 파일: `plugins/kw-github/skills/saving-work/SKILL.md`, `plugins/kw-github/skills/saving-work/references/*`, `plugins/kw-github/skills/starting-feature-repo/SKILL.md`, `plugins/kw-github/git_terms.md`, `plugins/kw-github/.claude-plugin/plugin.json`, `.claude-plugin/marketplace.json#kw-github 설명`.
- **tower**(C): 사내 공통 지침 원본의 kw-github 문장을 새 정체성(비개발자 대상, 코드 등록, 묻지 않는 commit, 검토 화면 확인 뒤 업로드)에 맞춘다. 파일: `plugins/kw-control-tower/templates/claude-md-ko.md`.
- **integrate**(C, 메인 세션): 구간 결과를 이 작업 브랜치에 모으고 `tests/test_github.ps1`·`tests/test_control_tower.ps1` 전체 실행, 업로드(PR). 병합은 사용자가 한다. 파일: 없음(구간 결과 합치기의 충돌 해결만).
