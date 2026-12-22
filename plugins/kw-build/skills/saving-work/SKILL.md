---
name: saving-work
description: git·GitHub 를 모르는 사무직 직원이 Claude Code 로 만드는 기능 레포(최상위 폴더에 .kiwoom-feature 가 있는 폴더)와 KiwoomAX 의 공유 대시보드 레포(이름이 dashboard 로 끝나는 레포)에서 기능 단위를 끝냈을 때 작업을 commit 하고, 검토 화면으로 확인받은 뒤 회사 GitHub 에 올린다. 개발자가 "저장해줘", "올려줘"라고 말할 때, 결과를 보고 기능이 끝났다고 할 때, 세션 시작 알림이 올리지 않은 작업이나 실패를 전했을 때도 쓴다.
---

# 작업 저장과 업로드

이 스킬은 git·GitHub 를 모르는 사무직 직원이 Claude Code 로 만드는 기능 레포의 작업을 회사 GitHub(KiwoomAX)에 자연스럽게 남기게 돕는다. 작업을 이 PC 에 commit 하고, 검토 화면으로 개발자가 확인한 작업만 회사 GitHub 에 push 한다. commit 과 업로드는 저장 스크립트로 한다. 저장 스크립트만 비밀값·데이터 파일을 검사하고 검토 화면 확인 여부를 확인하기 때문이다. 저장 스크립트가 처리하지 못하는 상황(사본 작업 폴더의 branch 합치기, 저장 스크립트 오류 등)에서는 git 을 직접 써도 되지만 GitHub 업로드는 언제나 검토 화면 확인 뒤 저장 스크립트로 한다.

공유 대시보드 레포(origin 이 `KiwoomAX/<이름>` 이고 이름이 `dashboard` 로 끝나는 레포)에서는 먼저 `${CLAUDE_PLUGIN_ROOT}/skills/saving-work/references/shared-dashboard.md` 를 Read 하고, 이 본문의 commit·push 절차 대신 그 문서를 따른다. 그 문서가 가리키는 본문 절은 그대로 쓴다.

개발자는 git 과 GitHub 에 익숙하지 않다고 본다. 개발자에게 하는 말은 `${CLAUDE_PLUGIN_ROOT}/git_terms.md` 를 Read 해 따른다.

아래에서 `<작업 폴더>` 는 지금 작업 중인 폴더이고, `<레포>` 는 push 절차 2단계의 `prepare-upload` 결과의 `repo` 다(예: `KiwoomAX/fund-list`). 이슈 제목의 `<name>` 은 `<레포>` 의 `/` 뒤 이름이다. 예전 방식 레포는 표식 파일에 `name` 이 없으므로 표식 파일에서 이 값을 읽지 않는다. 이슈 본문 파일은 기능 레포 밖의 임시 폴더에 쓴다. 레포 안에 쓰면 다음 commit 에 함께 들어간다.

## commit

기능 단위가 끝나면 개발자에게 묻지 않고 commit 한다. "저장해줘" 같은 요청을 기다리지 않는다. commit 은 이 PC 에만 남고 GitHub 에 올리지 않으므로 승인이 필요하지 않다. 기능 단위는 개발자가 요청한 기능 하나가 동작하는 상태가 된 때다. 화면 하나를 완성했을 때가 그 예다. 한 세션에서 여러 번 commit 해도 된다.

1. 이번에 바뀐 파일을 `${CLAUDE_PLUGIN_ROOT}/data_security_checklist.md` 의 점검표로 검토한다. 해당하는 것이 있으면 commit 하기 전에 처리한다.
   - 비밀값은 `.env` 로 옮기고 코드에서는 환경 변수로 읽게 하며, ipynb 출력 셀은 삭제한다. 묻지 않고 고친 뒤 개발자에게 한 줄로 알린다. 값이 무엇인지 개발자가 판단할 것이 없기 때문이다.
   - 업무 데이터와 개인정보는 고치기 전에 선택 창(AskUserQuestion)으로 묻는다. 창에는 어느 파일에 무엇이 있는지와 올라가면 어떻게 되는지를 적고, 찾은 값 자체는 적지 않는다. 예: "`fund_test.py` 에 실제 고객 이름처럼 보이는 값이 있습니다. 회사 GitHub 에 올라가면 다른 직원도 볼 수 있습니다." 선택지는 `지워 주세요(권장)` 와 `가짜 값이라 괜찮아요` 다. 삭제를 고르면 코드에서 뺀다. 삭제한 값이 이전 commit 에 남았는지는 「업로드 전 검토」 1단계가 올리지 않은 commit 을 다시 읽어 찾으므로, 삭제한 값을 기억해 두거나 파일에 적지 않는다. 묻고 고른 결과는 올리기 전 검토에서 화면의 「확인한 점」에 적는다.
   - 「배포할 수 없는 코드」 항목은 commit 하기 전에 고치지 않는다. 고치려면 코드를 다시 짜거나 AX팀 쿼리 승인을 기다려야 해서 작업 저장이 끊기기 때문이다. 이 항목은 commit 을 그대로 진행하고, 개발자에게 "AX팀이 배포할 수 없는 코드가 있습니다: `<파일:줄>`. 배포를 요청하기 전에 기능 코드 규칙의 방식으로 바꿔야 합니다." 라고 알린다.
2. 현재 작업 branch가 `feat/session-` 으로 시작하면 먼저 `git branch -m <새 이름>` 으로 이름을 작업 내용에 맞게 바꾼다. 세션 시작 훅이 이름을 정할 수 없어 붙인 이름이다.
3. 이번에 한 일을 한국어 한 줄로 적고 아래 명령을 실행한다. "출금요청서를 엑셀로 바꾸는 화면 추가" 처럼 쓴다.

   ```
   python "${CLAUDE_PLUGIN_ROOT}/scripts/save_work.py" commit --repo "<작업 폴더>" --message "<한 줄 설명>" --branch <종류>/<영문 요약>
   ```

   `--branch` 는 새 작업 branch가 필요할 때 쓰는 이름이고, 형식은 저장 스크립트가 검사해 틀리면 알려 준다. 이미 이어 쓸 작업 branch가 있으면 스크립트가 그 branch를 쓰고 `--branch` 는 무시한다. 첫 commit 은 `main` 에 들어간다. 서브에이전트의 사본 작업 폴더(branch 이름이 `worktree-agent-` 로 시작)에서는 그 폴더의 branch 만 이어 쓰고, 처음 commit 할 때 `--branch` 이름으로 새 작업 branch 를 만든다. 다른 작업 폴더가 쓰는 이름은 쓸 수 없으므로 서브에이전트마다 다른 이름을 준다.

4. 결과를 「결과 처리」 절에 따라 처리한다. 결과의 `unpushed` 가 참이면 「업로드 전 검토」 절의 「요청을 마칠 때」대로 한다. 올리기 전 확인은 개발자가 올리겠다고 할 때 그 절대로 한 번 한다.

## 결과 처리

결과 JSON 의 `message` 를 개발자에게 그대로 전한다. `detail` 은 전하지 않는다. `detail` 은 Claude 가 읽고 처리할 설명이다.

`status` 가 `needs-author` 면 「commit 명의」 절에 따라 처리한다.

`excluded` 에 든 파일은 `reason` 에 따라 처리한다.
- `secret-content` 는 코드에 비밀번호나 키 같은 값이 적힌 파일이다. 이번 commit 에서만 빠졌다. 그 값을 `.env` 파일로 옮기고 코드에서는 환경 변수로 읽게 고치자고 개발자에게 제안한다. 개발자가 동의하면 고친 뒤 다시 commit 한다. `.env` 는 올라가지 않는다.
- `secret-content-tracked` 는 이미 GitHub 에 올라간 코드에 비밀값이 든 파일이다. 위와 같이 `.env` 로 옮기자고 제안하고, 그 비밀값은 이미 밖에 나갔으므로 폐기하고 새로 발급받으라고 알린다.
- `secret-filename` 은 `.env` 나 키 파일처럼 이름만으로 비밀값 파일로 판정된 파일이다. 저장 스크립트가 이미 제외 목록에 넣었으므로 할 일이 없다.
- `secret-filename-tracked` 는 예전에 올라간 비밀값 파일이다. 저장 스크립트가 올리기를 멈췄지만 예전 기록에는 남아 있다. 그 파일의 비밀값을 폐기하고 새로 발급받으라고 알린다.
- `data` 는 데이터 파일이다. 데이터는 레포에 올리지 않는다. 저장 스크립트가 이미 제외 목록에 넣었으므로 `message` 만 전한다.

`status` 가 `failed` 면 `detail` 의 지시대로 처리한 뒤 다시 실행한다. 두 번 고쳐도 실패하면 멈추고 `message` 만 전한다.

개발자에게 물을 수 있는 것은 동작이 다른 충돌과 어느 작업을 먼저 올릴지뿐이다. 나머지는 묻지도 설명하지도 않는다. 개발자 작업 branch 를 임의로 합치거나 삭제하지 않는다. 사본 작업 폴더의 branch 를 합치는 일처럼 저장 스크립트가 처리하지 못하는 합치기만 git 으로 한다.

commit 기록은 GitHub 에 올렸는지로 나눠 다룬다. `git fetch -q origin` 뒤 `git log --oneline HEAD --not --remotes=origin` 에 나오는 commit 은 아직 GitHub 에 올리지 않은 commit 이다. 이 commit 이 이번 작업에서 잘못 만든 commit(넣지 말아야 할 파일, 빠뜨린 파일, 틀린 한 줄 설명)이라고 판단하면 개발자에게 묻지 않고 `git reset --soft <고칠 commit>~1` 로 풀어 고친 뒤 위 commit 명령으로 다시 commit 한다. 고칠 commit 뒤의 commit 도 함께 풀리므로 함께 다시 commit 한다. 고칠 commit 이 레포의 유일한 commit 이라 `~1` 이 없으면 `git commit --amend` 로 고친다. 목록에 없는 commit, 곧 GitHub 에 이미 올린 commit 은 고쳐 쓰지 않고 바로잡는 commit 을 새로 만든다. `git reset --hard` 처럼 commit 하지 않은 수정까지 버리는 명령은 쓰지 않는다.

아래 두 오류는 `detail` 이 처리 방법을 다 적지 않으므로 여기 적은 방법으로 처리한다.
- **규칙 파일 오류다.** 규칙 파일을 직접 고치지 않는다. `${CLAUDE_PLUGIN_ROOT}/skills/saving-work/references/rules-error.md` 를 Read 해 그대로 한다.
- **git 이나 gh 를 찾지 못했거나 GitHub 로그인이 필요하다.** 개발자에게 사내 설치기 `kw_install` 을 다시 실행하거나, 터미널에서 `gh auth login --web --git-protocol https --skip-ssh-key --clipboard` 를 한 번 실행하라고 안내한다.

## commit 명의

결과의 `status` 가 `needs-author` 면 `message` 를 그대로 전하고, 사내 지침의 git 명의 문단(git commit 전 명의 확인)대로 명의를 설정한 뒤 같은 명령을 다시 실행한다. 이름과 메일은 선택 창(AskUserQuestion)을 열지 않고 글로 묻는다.

## 업로드 전 검토

GitHub 에 올리기 전에 올릴 내용을 검토 화면으로 보여 드리고 한 번만 확인을 받는다. commit 마다 묻지 않는다.

**요청을 마칠 때.** 개발자가 요청한 작업을 마치고 결과를 보고할 때 GitHub 에 올리지 않은 commit 이 있으면, 검토 화면을 만들지 않고 묻지도 않는다. 결과 보고 끝에 아래 한 줄만 붙인다(사용자 결정, 2026-12-02). 요청마다 화면을 만들고 물으면 질문 횟수가 줄지 않기 때문이다.

> 작업을 마쳤습니다. 회사 GitHub 에 올리고 싶으시면 '올려줘'라고 말씀해 주세요. 올리기 전에 바뀐 내용을 화면으로 보여 드립니다.

다만 아래 「올리기 권유」의 시점이면 이 한 줄 대신 올릴지 묻는다.

**올리기 권유.** 아래 두 시점에는 결과 보고 끝에 한 문장으로 올릴지 묻는다(사용자 결정, 2026-12-11). 작업이 이 PC 에만 오래 남지 않게 가볍게 권하는 질문이다. 선택 창(AskUserQuestion)은 열지 않는다.
- 개발자가 요청한 기능을 모두 만들고 테스트나 실행으로 동작을 확인했을 때. 기능 이슈가 있으면 그 본문의 요구사항도 모두 구현됐는지 함께 확인한다. 기능 이슈가 없는 첫 업로드 전이나 공유 대시보드 레포에서는 개발자가 요청한 내용으로 판단한다. 중간 저장이나 일부만 끝났을 때는 묻지 않고 위의 한 줄만 붙인다.
- 세션 시작 알림이 올리지 않은 작업이 며칠 묵었다고 할 때. 첫 답 끝에 묻는다.

> 회사 GitHub 에 올려 둘까요? 올리기 전에 바뀐 내용을 화면으로 먼저 보여 드립니다.

개발자가 그렇다고 답하면 아래 「시작 시점」의 요청으로 보고 검토를 시작한다. 이 답도 올리라는 승인이 아니다. 아니라고 하거나 답하지 않고 다른 요청을 하면 그대로 이어 간다.

**시작 시점.** GitHub 에 올리지 않은 commit 이 있고 개발자가 "올려줘", "끝났어", "검토해 줘" 처럼 올리기나 검토를 요청하거나 「올리기 권유」에 그렇다고 답할 때만 시작한다. 이 말은 올리라는 승인이 아니라 검토를 시작하라는 요청이다.

세션 시작 알림이 올리지 않은 commit 이 있다고 하면 알림이 정한 대로 한 줄 안내나 「올리기 권유」를 한다. 세션이 바뀌면 지난 검토 기록은 삭제되므로 다시 검토한다.

공유 대시보드 레포에서는 `references/shared-dashboard.md` 의 「올리기 흐름」을 따른다. 기능 레포에서는 아래를 차례로 한다.

1. **점검.** 아직 올리지 않은 commit 전체를 `${CLAUDE_PLUGIN_ROOT}/data_security_checklist.md` 의 점검표로 검토한다. 마지막 파일 상태만이 아니라 각 commit 에서 바뀐 내용과 commit 설명을 `git log -p origin/main..HEAD` 로 본다. 중간 commit 에만 남은 값도 GitHub 에 함께 올라가기 때문이다. `origin/main` 이 없는 첫 업로드면 `git log -p HEAD` 로 올라갈 기록 전체를 본다. 세션이 바뀐 뒤 다시 올릴 때에도 이 단계에서 다시 찾는다. 앞선 세션에서 무엇을 삭제했는지 기억에 기대지 않는다.
   - 마지막 파일에 남은 값은 「commit」 1단계와 같이 처리하고 commit 한다.
   - 마지막 파일에는 없고 이전 commit 이나 commit 설명에만 남은 값도 선택 창으로 묻는다. 예: "이전에 저장한 내용에 실제 고객 이름처럼 보이는 값이 남아 있습니다. 지금 파일에는 없지만 그대로 올리면 회사 GitHub 의 이전 기록에서 다른 직원도 볼 수 있습니다." 선택지는 `지워 주세요(권장)` 와 `가짜 값이라 괜찮아요` 다. 삭제를 고르면 2단계를 한다.
   - 찾은 값 자체는 대화, 선택 창, 파일 어디에도 적지 않는다. 2단계의 `--redact` 에만 전달한다.
   - 파일이 많아 다 보지 못하면 보지 못한 파일을 입력 JSON 의 `unchecked` 에 적고, 요약에 다 점검했다고 쓰지 않는다.
2. **이전 기록 정리.** 1단계에서 삭제하기로 한 값이 올리지 않은 이전 commit 이나 commit 설명에 남아 있으면, 삭제한 변경을 commit 한 뒤 아래를 실행해 올리지 않은 commit 을 하나로 합친다. 1단계에서 이번에 찾은 값 중 commit 설명에 남은 값을 값마다 `--redact` 로 전달한다. 합친 commit 의 설명에서 `(삭제됨)` 으로 바뀐다.

   ```
   python "${CLAUDE_PLUGIN_ROOT}/scripts/save_work.py" fold-unpushed --repo "<작업 폴더>" --redact "<지운 값>" "<지운 값>"
   ```

   - `folded`·`nothing`: 이어 간다. `folded` 면 합친 사실을 검토 화면의 「확인한 점」에 적는다.
   - `refused` 이고 `reason` 이 `on-github`: 이미 GitHub 에 올라간 commit 에 값이 있어 합치기로 지울 수 없다. 그 사실을 입력 JSON 의 `notice` 에 적고, 확인 질문 전에 AX팀에 문의하라고 안내한다.
   - `refused` 이고 `reason` 이 `merged-main`: 리뷰 branch 에 최신 main 을 합친 뒤라 합치면 다른 사람이 올린 내용까지 섞인다. 아무것도 바뀌지 않았고, 삭제한 값은 아직 GitHub 에 올라가지 않은 이전 commit 에 남아 있다. 입력 JSON 의 `notice` 에 "삭제한 값이 이전 저장 기록에 남아 있어, 올리면 그 기록도 함께 올라갑니다." 처럼 쉬운 말로 적고, 확인 질문에서 개발자가 올릴지 고르게 한다. AX팀 문의는 안내하지 않는다.
   - 그 밖의 `refused`(`merge-in-progress`·`detached`·`main-only`·`fetch-failed`)와 `failed`: `detail` 대로 처리한 뒤 다시 실행한다. `fetch-failed` 는 GitHub 를 확인하지 못한 것이라 잠시 뒤 한 번만 다시 실행한다. 처리하지 못하면 「결과 처리」 절대로 한다.
3. **동작 확인.** 기능을 실행해 결과를 확인한다. 화면이 있는 기능이면 이 세션에서 쓸 수 있는 브라우저 도구로 화면을 캡처한다. 쓸 수 있는 도구가 없으면 캡처하지 않고 그 이유를 적는다. 화면이나 결과 표에 업무 데이터가 보이면 캡처와 표를 넣지 않고 넣지 않은 이유를 적는다. 캡처 파일은 기능 레포 밖의 임시 폴더에 저장한다.

   화면이나 결과 표가 바뀌었으면 올릴 내용 전체의 이전·이후를 한 쌍만 만든다(사용자 결정, 2026-12-02). commit 마다 이전 버전을 꺼내지 않는다. 이후는 지금 작업 폴더의 상태다. 이전은 이미 GitHub 에 있는 상태(기능 레포와 공유 대시보드 레포는 `origin/main`, 리뷰 branch 는 `origin/<검토 요청의 branch>`)다. 처음 올리는 작업은 이전이 없으므로 꺼내지 않는다. 이전 상태를 시스템 임시 폴더에 한 번만 꺼내 실행한다. 기능 레포 안에 꺼내면 다음 commit 에 들어간다.

   ```
   git -C "<작업 폴더>" worktree add --detach "<시스템 임시 폴더>\kw-before" <이전 상태>
   ```

   꺼낸 폴더에서 같은 방법으로 실행해 캡처하고, 실행한 서버는 끝나면 멈춘다. 캡처가 끝나면 `git -C "<작업 폴더>" worktree remove --force "<꺼낸 폴더>"` 로 삭제한다. 실행하지 못하면(새로 만든 화면, 실행에 필요한 설정이 없음 등) 캡처하지 않고 그 이유를 한 문장으로 적어 `"none"` 으로 전달한다. 계산이 바뀌었으면 같은 입력으로 두 상태의 결과 표 앞 몇 줄을 만들고, 값이 바뀐 칸을 `changed` 에 적는다. 화면이나 결과에 보이는 변화가 없으면 그렇다고 `compare` 의 `note` 에 적는다.
4. **검토 화면.** 입력 JSON 을 기능 레포 밖의 임시 폴더에 UTF-8 로 쓰고 아래를 실행한다. 공유 대시보드 레포에서는 `--feature <기능>` 을 붙인다. `review-page` 와 그 뒤의 `upload`·`open-pr`·`pr-push` 는 같은 `--repo` 폴더로 실행한다. 검토 기록은 그 폴더의 git 폴더에 남아서 사본 작업 폴더나 다른 폴더로 실행하면 검토하지 않은 것으로 본다.

   ```
   python "${CLAUDE_PLUGIN_ROOT}/scripts/save_work.py" review-page --repo "<작업 폴더>" --input "<입력 JSON>"
   ```

   입력 JSON 의 형식은 아래와 같다. 올릴 commit 은 `git log --reverse --no-merges --format="%h %s" <범위>` 로 확인한다. `<범위>` 는 기능 레포면 `origin/main..HEAD`(첫 업로드면 `HEAD`), 공유 대시보드 레포면 `origin/main..<그 기능의 작업 branch>`, 리뷰 branch(`pr-review/<번호>`)면 `HEAD ^origin/<검토 요청의 branch> ^origin/main` 이다. 목록이 헷갈리면 `changes` 를 비운 채 `review-page` 를 먼저 실행한다. 결과의 `missing-changes` 가 문장이 필요한 commit 을 빠짐없이 알려 준다. 예전 기록을 그대로 둔 폴더의 첫 업로드면 표식 파일을 처음 넣은 commit 보다 앞선 commit 은 한 항목으로 묶여 나오므로 그 항목에 한 문장만 쓴다.

   ```json
   {
     "conclusion": ["<무엇을 만들었는지>", "<올려도 되는 상태인지와 확인해 주실 점>"],
     "changes": {"<commit 번호 앞 7자리>": "<바뀐 점 한 문장>",
                 "<합친 commit 번호>": ["<합치기 전 첫 commit 의 바뀐 점>", "<둘째 commit 의 바뀐 점>"]},
     "compare": {"before": {"image": "<이전 캡처 파일 경로>"},
                 "after": {"image": "<이후 캡처 파일 경로>"}},
     "checks": [{"found": "<있었던 것>", "choice": "<개발자가 고른 것>", "result": "<처리한 결과>"}],
     "unchecked": ["<점검하지 못한 파일>"],
     "runs": [{"text": "<실행한 내용과 결과>", "image": "<캡처 파일 경로>",
               "table": {"columns": ["<열>"], "rows": [["<값>"]]}, "omitted": "<캡처나 표를 넣지 않은 이유>"}],
     "notice": "<화면 맨 위에 알릴 내용. 없으면 뺀다>"
   }
   ```

   - `conclusion` 은 두 줄까지 쓴다. 첫 안의 `summary`(세 줄까지)도 받지만 새로 쓸 때는 `conclusion` 을 쓴다. `changes` 는 commit 마다 쉬운 문장 하나를 쓴다. 합친 commit 은 설명의 셋째 줄부터 적힌 합치기 전 commit 마다 한 문장씩, 같은 순서의 목록으로 쓴다. 이 PC 에서 다른 작업을 합친 합치기 commit 도 문장이 필요하다. GitHub 의 코드를 들여온 합치기 commit 은 목록에 나오지 않는다.
   - `compare` 는 올릴 내용 전체의 이전·이후 한 쌍이다. `before`·`after` 는 `image`(캡처 파일 경로), `table`(`columns`·`rows`, 이후 표에는 바뀐 칸의 `[행, 열]` 목록 `changed`, 행과 열은 0부터 센다), `none`(캡처하지 못한 이유) 중 하나다. 보이는 변화가 없으면 `before`·`after` 대신 `note` 에 그 이유를 쓴다. 처음 올리는 작업이면 `before` 를 빼도 화면에 「아직 이전 화면이 없습니다」와 그 이유가 나온다.
   - 올라갈 파일 수, 비밀번호·접근 키 검사(올라갈 파일의 마지막 내용), 내용을 읽지 못한 파일(이미지처럼 글자로 읽히지 않는 파일), 올리지 말아야 할 파일(데이터 파일·너무 큰 파일), 노트북 실행 결과, 올라가는 곳, 처음 올리는지는 저장 스크립트가 직접 계산해 「프로그램이 확인」 표시와 함께 보인다. JSON 에 넣지 않는다. Claude 가 전달한 값에는 「Claude 설명」 표시가 붙는다. `unchecked` 는 Claude 가 점검하지 못한 파일 중 프로그램이 찾지 못한 파일만 따로 적힌다.
   - 화면을 읽는 사람은 개발을 모르는 사무직 직원이다. 문장에는 git 용어(commit, branch, main, push, merge)와 파일 경로를 쓰지 않고 "저장한 내용", "회사 GitHub 에 올리기" 처럼 쓴다. 한 줄에 한 문장을 업무 메일에 쓰는 말로 쓴다. "지적", "점검표 항목" 대신 "고객 이름이 코드에 적혀 있었습니다. 삭제했습니다." 처럼 무엇이 있었고 어떻게 했는지를 쓴다. commit 설명을 그대로 옮기지 않는다.
   - 찾은 값 자체(고객 이름, 금액)는 적지 않고 "고객 이름 2건" 처럼 종류와 개수만 적는다.

   결과의 `status` 에 따라 아래처럼 한다.
   - `created`: `message` 를 전한다. `reviewed` 를 확인값으로 기억해 둔다. `detail` 이 있으면 브라우저를 열지 못한 것이므로 `path` 의 파일을 열어 보시라고 알린다.
     - 결과의 `blocked` 에 파일이 있으면 화면의 `올리면 안 되는 파일` 항목(엑셀·PDF 같은 데이터 파일, 너무 큰 파일)이다. 확인 질문을 하지 않는다. "회사 GitHub 에 올릴 수 없는 파일이 저장 내용에 들어 있어 빼고 다시 저장하겠습니다." 라고 알리고 `commit` 을 실행한다. 기능 레포에서는 저장 스크립트가 이미 저장된 그 파일을 저장 내용에서 빼고 `.gitignore` 에 적는다. 공유 대시보드 레포에서는 그 기능 폴더 안의 파일만 빼고 이 PC 의 제외 목록(`.git/info/exclude`)에 적는다. 기능 폴더 밖의 파일은 빼지 않는다. 그때는 그 파일 이름을 개발자에게 알리고 올리지 않은 채 멈춘다. upload 도 그 파일이 있으면 올리지 않는다. 파일은 PC 에 남는다. 그 파일이 아직 올리지 않은 이전 commit 에 들어 있으면 2단계의 `fold-unpushed` 를 실행해 이전 기록에서도 뺀다. 그다음 `review-page` 를 다시 실행한다. 공유 대시보드의 기능 설명 문서(`docs/<기능>.pdf`·`.docx`, 크기 상한 안)는 올릴 수 있는 파일이라 `blocked` 에 나오지 않는다.
     - 결과의 `secrets` 에 파일이 있으면 화면의 비밀번호·접근 키 경고다. 확인 질문을 하지 않는다. 「commit」 1단계대로 값을 `.env` 로 옮겨 commit 하고, 2단계를 한 뒤 `review-page` 를 다시 실행한다.
   - `missing-changes`: 개발자에게 전하지 않는다. `missing` 의 commit 마다 `changes` 에 문장을 넣고 다시 실행한다.
   - `failed`: 「결과 처리」 절대로 한다.
5. **확인 질문.** AskUserQuestion 선택 창으로 한 번 묻는다. 질문과 선택지는 아래 문장을 그대로 쓴다.

   > 화면에서 바뀐 내용을 확인하셨나요?

   선택지는 "확인했어요, 올려 주세요", "확인했어요, 나중에 올릴게요", "고칠 곳이 있어요" 다.

   덧붙일 내용이 있으면 질문에 붙인다.
   - `review-page` 결과의 `first_push` 가 참이고 `history_reset`(commit 결과나 세션 시작 알림의 값)이 `hit` 이나 `timeout` 이면, 예전 기록은 빼고 지금 파일만 올린다는 사실과 그 이유를 붙인다. 이유는 `hit` 이면 예전 기록에 올리지 말아야 할 파일이 있었다는 것이고, `timeout` 이면 예전 기록을 끝까지 확인하지 못했다는 것이다.
   - 세션 시작 알림이 올리려는 곳이 회사 GitHub(KiwoomAX) 밖이라고 하면 그 주소를 붙이고, 회사 GitHub 이 아닌 곳에 올려도 되는지 함께 확인한다.
   - 올릴 작업에 「배포할 수 없는 코드」가 남아 있으면 올릴 수는 있지만 배포를 요청하기 전에 바꿔야 한다고 붙인다. 이 항목 때문에 업로드를 멈추지 않는다.

   이 질문에서 기능을 마무리할지는 묻지 않는다. 끝난 것으로 보이는 기능 이슈는 「push 절차」 6단계의 업로드 뒤 점검에서 묻는다(사용자 결정, 2026-11-16).
6. **답에 따른 처리.**
   - "확인했어요, 올려 주세요": push 승인이다. 아래 「push 절차」를 하고, 4단계의 `upload` 에 `--reviewed <확인값>` 을 전달한다.
   - "확인했어요, 나중에 올릴게요": 올리지 않는다. 개발자가 다시 올려 달라고 할 때 1단계부터 한다.
   - "고칠 곳이 있어요": 개발자의 말을 듣고 고쳐 commit 한 뒤 1단계부터 다시 한다.

**승인 규칙.** 승인은 확인 질문에서 "확인했어요, 올려 주세요" 를 고른 것뿐이다. 개발자가 먼저 한 "올려줘" 는 검토를 시작하라는 요청이다. 승인은 검토 화면에 보인 내용에만 유효하다. `upload`·`open-pr`·`pr-push` 에는 언제나 `--reviewed <확인값>` 을 전달한다. 저장 스크립트는 올릴 내용이 검토한 내용과 다르면 올리지 않고 `needs-review`(검토 기록 없음)나 `review-stale`(검토 뒤 바뀜)을 낸다. 그러면 `message` 를 전하고 `review-page` 를 다시 실행해 화면을 보여 드린 뒤 확인 질문을 다시 한다. GitHub 의 코드를 들여온 합치기 commit 은 차이로 보지 않지만, 이 PC 에서 다른 작업을 합친 합치기 commit 은 검토하지 않은 내용이라 멈춘다. 이 확인은 검토 화면을 만든 내용만 올라가게 할 뿐이고, 확인 질문의 답은 저장 스크립트가 확인하지 못한다. 그래서 확인 질문 없이 `--reviewed` 를 전달하지 않는다. 충돌 해결이나 로그인 때문에 멈췄다 이어 가는 `upload --continue` 는 다시 묻지 않는다. 다만 멈춘 뒤 새로 commit 한 내용이 있으면 `upload --continue` 도 `review-stale` 로 멈춘다. 그때는 위와 같이 검토 화면부터 다시 하고, 승인되면 `--continue` 가 아니라 `--task`·`--title`·`--reviewed` 로 다시 올린다. 승인 없이 `prepare-upload`·`upload`·`open-pr`·`pr-push` 를 실행하지 않는다.

## push 절차

「업로드 전 검토」에서 승인되면 아래를 차례로 한다. `<확인값>` 은 `review-page` 결과의 `reviewed` 다.

1. `gh auth token` 으로 로그인을 확인한다. 로그인되어 있지 않으면 위의 로그인 안내를 하고, 개발자가 로그인하면 이어 간다.
2. 원격 레포와 기능 이슈를 맞춘다. 표식 파일에 `issue=` 줄이 없으면 이번에 기능 이슈가 새로 생긴다. 그때는 먼저 기능 요청 템플릿을 받아 각 `##` 절을 이 기능의 내용으로 채운다. 템플릿의 frontmatter(`---` 블록)와 안내 주석(`<!-- -->`)은 삭제한다. 채운 본문은 기능 레포 밖의 임시 폴더에 파일로 쓰고 `--body-file` 로 전달한다. 빈 절로 이슈를 만들지 않는다.

   ```
   gh api -H "Accept: application/vnd.github.raw" repos/KiwoomAX/.github/contents/.github/ISSUE_TEMPLATE/03_feature_request.md
   python "${CLAUDE_PLUGIN_ROOT}/scripts/save_work.py" prepare-upload --repo "<작업 폴더>" --body-file "<본문 파일>"
   ```

   표식 파일에 `issue=` 줄이 있으면 `--body-file` 없이 실행한다.

   `team_shared` 가 거짓이면 저장 스크립트가 이미 한 번 다시 시도했고, 다음 업로드 준비 때도 다시 시도한다. 개발자에게 "`<repo>` 를 `<team>` 팀이 볼 수 있게 설정하지 못했습니다. 이유: `<이유>`. 다음에 올릴 때 다시 시도합니다. 계속되면 이 문장을 AX팀에 그대로 전해 주세요." 라고 알린다. `<이유>` 는 `team_reason` 에 따라 정한다. `no-team` 이면 "GitHub 에서 그 팀을 찾지 못함(팀 이름이 틀렸거나 이 계정이 그 팀을 볼 수 없음)", `no-permission` 이면 "이 GitHub 계정에 팀 공유를 설정할 권한이 없음", `timeout` 이면 "GitHub 가 제한 시간 안에 응답하지 않음", `failed` 면 "GitHub 오류: `<team_error>`" 다. 같은 이름의 레포가 이미 있어 `failed` 면 개발자에게 "같은 이름의 GitHub 코드 저장소가 이미 있어 이 이름은 쓸 수 없습니다." 라고 알리고, 다른 이름을 정해 표식 파일의 `name` 을 고친 뒤 다시 실행한다. 결과의 `feature_issue` 가 기능 이슈 번호다.

   `status` 가 `main-branch` 면 아래 「기본 branch 맞추기」 절에 따라 처리한 뒤 `prepare-upload` 를 다시 실행한다.

   `status` 가 `other-owner` 면 올리려는 곳이 회사 GitHub(KiwoomAX)가 아니다. `detail` 대로 묻고, 동의하면 `prepare-upload` 와 4단계의 `upload` 에 모두 `--allow-other-owner` 를 붙인다. 이 동의는 그 push 한 번에만 유효하다. 동의하지 않으면 올리지 않고 멈춘다. `upload` 가 `other-owner` 를 내도 같은 방법으로 묻는다.

3. 작업 이슈를 정한다. 「작업 이슈」 절에 따라 한다.
4. 올린다. 고친 버그의 번호와, 개발자가 기능이 끝났다고 했으면 기능 이슈 번호를 번호마다 `--close <번호>` 로 전달한다.

   ```
   python "${CLAUDE_PLUGIN_ROOT}/scripts/save_work.py" upload --repo "<작업 폴더>" --task <작업 이슈 번호> --title "<작업 이슈 제목>" --reviewed <확인값>
   ```

   GitHub 가 `main` 에 반영하지 못했으면 잠시 뒤 `upload --continue` 로 이어 간다. 그사이 새로 commit 했으면 `review-stale` 로 멈추므로 「승인 규칙」대로 한다. 결과를 「결과 처리」 절에 따라 처리한다. `status` 가 `nothing` 이면 올릴 commit 이 없다는 뜻이다. 이때 개발자가 기능이 끝났다고 했으면 `gh issue close <기능 이슈 번호> -R <레포>` 로 닫는다.

5. `upload` 가 충돌로 멈추면 충돌한 파일을 연다. 두 곳에서 같은 줄을 다르게 고쳤다. 양쪽의 동작이 같고 줄바꿈·공백·표기만 다르면 개발자에게 묻지 않고 푼다. 양쪽의 동작이 다를 때만 묻는다. 질문에는 "GitHub에 올라온 것"과 "지금 PC에 저장된 것"이라는 표현을 쓴다. 두 쪽이 각각 어떻게 동작하는지 A 와 B 로 적고, 차이가 의도한 변경인지와 어느 쪽으로 갈지를 고르게 한다. 고친 뒤 `git add <파일>` 을 하고 아래를 실행한다. 이어서 하는 업로드는 다시 승인받지 않는다.

   ```
   python "${CLAUDE_PLUGIN_ROOT}/scripts/save_work.py" upload --repo "<작업 폴더>" --continue
   ```

   공유 대시보드 레포의 충돌은 이 단계를 쓰지 않고 `references/shared-dashboard.md` 의 「최신 main 합치기」 절을 따른다.

6. **업로드 뒤 점검.** `upload` 가 `uploaded` 로 끝나면 아래를 실행해 결과를 차례로 처리한다.

   ```
   python "${CLAUDE_PLUGIN_ROOT}/scripts/save_work.py" review-upload --repo "<작업 폴더>"
   ```

   - `uploaded` 가 거짓이면 이번 업로드가 GitHub 의 `main` 에 없다. 다른 PC 에서 올린 작업이 있다는 뜻이므로 개발자에게 알린다.
   - `leaked` 에 파일이 있으면 GitHub 의 `main`에 올라가지 말아야 할 파일이 이미 올라가 있다. 파일과 `reason` 을 개발자에게 알리고, 비밀값이면 폐기하고 새로 발급받으라고 안내한다. 삭제는 개발자의 동의를 받은 뒤 commit 과 업로드로 한다.
   - 작업 이슈와 Bug 이슈는 개발자에게 말하지도 묻지도 않는다(사용자 결정, 2026-10-21). 기능 이슈만 아래대로 묻는다(사용자 결정, 2026-11-16). `issues` 중 `ours` 가 참인 이슈만 Claude 가 정리하고, `ours` 가 거짓인 이슈는 다른 사람이 만든 이슈이므로 수정하지 않고 알리지 않는다.
   - `ours` 인 이슈 중 본문이 양식뿐이거나(`template_only`) 이번 merge 까지 올라간 commit 이 본문의 commit 목록에 빠진 이슈는, 이 기능과 이번 작업에서 아는 내용과 `git log` 의 commit 으로 본문을 채워 `gh issue edit <번호> -R <레포> --body-file "<본문 파일>"` 로 고친다. 모르는 절은 "확인 필요" 로 적는다. 어느 commit 과도 이어지지 않은 빈 이슈는 삭제하지 않는다. 하나는 다음 작업 이슈로 다시 쓰게 남기고, 그보다 많으면 `gh issue close <번호> -R <레포> --reason "not planned"` 로 닫는다. 닫은 이슈는 다시 열 수 있다. 담당자가 없으면(`no_assignee`) `gh issue edit <번호> -R <레포> --add-assignee '@me'` 로 지정한다.
   - `feature` 와 `assigned_to_me` 가 참인 이슈는 지금 계정이 담당한 기능 이슈다. 이번 업로드까지의 commit 으로 기능 이슈 본문의 요구사항이 모두 끝난 것으로 보이면, 그렇게 본 근거를 적어 선택 창으로 기능 이슈를 닫을지 묻는다. 닫기를 고르면 `gh issue close <번호> -R <레포>` 로 닫고 기능을 마무리했다고 알린다. 아직 남았다고 하면 이 세션에서는 다시 묻지 않는다. 끝난 것으로 보이지 않으면 묻지 않고 그대로 둔다.
   - 그 밖에 열려 있는 `ours` 작업 이슈와 Bug 이슈는 Claude 가 판단한다. 이번 업로드까지의 commit 으로 끝난 일이면 `gh issue close <번호> -R <레포>` 로 닫고, 아직 남은 일이면 그대로 둔다.

   점검 결과는 `leaked` 가 있거나 `uploaded` 가 거짓일 때와 기능 이슈를 닫을지 물을 때만 개발자에게 알린다. 작업 이슈와 Bug 이슈를 정리한 일은 알리지 않는다.

개발자가 검토 요청(PR)을 원하거나 검토 요청 번호·주소를 주며 수정이나 반영을 요청하면 `${CLAUDE_PLUGIN_ROOT}/skills/saving-work/references/pull-request.md` 를 Read 해 따른다.

개발자가 기능이 끝났다고 하면 4단계에서 기능 이슈 번호를 `--close` 로 전달한다. 중단하겠다고 하면 `--close` 는 완료로 닫히므로 쓰지 않고, 남은 작업을 올린 뒤 `gh issue close <기능 이슈 번호> -R <레포> --reason "not planned" --comment "<중단 사유>"` 로 닫는다.

## 기본 branch 맞추기

회사 레포의 기본 branch 는 `main` 이다(사용자 결정, 2026-10-28). 저장 스크립트가 개발자에게 묻지 않고 맞춘다. 기능 레포에서는 `commit` 이 이 PC 의 `master` 를 `main` 으로 바꾸고, `prepare-upload` 가 GitHub 의 기본 branch 까지 바꾼다. 공유 대시보드 레포에서는 세션 시작 훅이 맞춘다.

결과가 `needs-decision`·`conflict`·`failed` 면 `${CLAUDE_PLUGIN_ROOT}/skills/saving-work/references/main-branch.md` 를 Read 해 처리한다. 예전 branch 의 작업을 버리는 일은 개발자가 버리기를 고른 때만 한다. 되살릴 수 없기 때문이다.

## AX팀 변경 반영

기능 레포에서 세션 시작 훅은 GitHub main 을 받아온다. 올리지 않은 commit 이 없으면 훅이 묻지 않고 지금 branch 를 GitHub main 으로 옮긴다. 올리지 않은 commit 이 있으면 훅은 개발자에게 반영할지 물으라고 Claude 에게 알린다.

개발자가 동의하면 Claude 는 아래 명령을 실행한다. 공유 대시보드 레포에서는 `references/shared-dashboard.md` 의 「최신 main 합치기」 절에 따라 쓴다.

```
python "${CLAUDE_PLUGIN_ROOT}/scripts/save_work.py" sync-main --repo "<작업 폴더>"
```

결과의 `status` 에 따라 아래처럼 한다. `message` 는 개발자에게 그대로 전한다.

- `updated`·`nothing`: `message` 만 전한다.
- `conflict`: AX팀이 고친 코드와 지금 작업이 같은 줄을 고쳤다. 충돌한 파일은 `detail` 에 있다. 양쪽 동작이 같고 줄바꿈·공백·표기만 다르면 묻지 말고 풀어라. 동작이 다르면 개발자에게 'AX팀이 고친 코드' 와 '지금 PC 에 저장된 코드' 를 A 와 B 로 적어 묻는다. 풀고 `git add` 한 뒤 같은 명령에 `--continue` 를 붙여 실행한다. 묻지 않고 푼 파일 이름은 결과 보고에 적는다.
- `--continue` 결과가 다시 `conflict` 이면 `detail` 의 파일을 마저 푼다. `failed` 이고 `detail` 에 검사에서 빠질 파일이 있으면 그 파일에서 비밀값과 데이터를 빼고 다시 `--continue` 한다.
- 풀지 못하거나 개발자가 고르지 못하면 같은 명령에 `--abort` 를 붙여 실행하고 `message` 를 전한다. `message` 는 AX팀 문의를 안내한다.
- 그 밖의 `failed`: 「결과 처리」 절의 「그 밖의 오류」대로 한다.

## 작업 이슈

push 한 번마다 작업 이슈 하나를 정한다. 무엇을 언제 올렸는지 이슈 목록으로 남기기 위해서다. 제목은 `[<name>] <이번에 한 일을 쉬운 말로 한 줄>` 이다. 본문에는 `기능 이슈: #<기능 이슈 번호>` 와, 올릴 commit 목록을 적는다. commit 목록은 `prepare-upload` 결과의 `commits` 를 그대로 쓴다. 첫 push 에는 `origin/main` 이 없어 `git log` 로 직접 계산할 수 없기 때문이다.

열린 `Task` 이슈 중 이번 `commits` 를 모두 포함한 이슈(앞선 push 가 끊긴 상황)나 제목이 `[<name>] ` 으로 시작하는 빈 이슈가 있으면 새로 만들지 않고 `gh issue edit <번호> -R <레포> --title "<제목>" --body-file "<본문 파일>" --add-assignee '@me'` 로 다시 쓴다. 없으면 새로 만든다. 어느 쪽이든 Type 을 `Task` 로 정한다.

```
gh issue create -R <레포> --title "[<name>] <한 줄>" --body-file "<본문 파일>" --assignee '@me'
gh api -X PATCH repos/<레포>/issues/<새 번호> -f type=Task
```

`gh issue create` 가 출력한 주소의 끝 숫자가 새 번호다. 이 번호를 `upload` 의 `--task` 로 전달한다.

버그를 찾았거나 측정 결과·설명한 주제를 기능 이슈에 남길 때는 `${CLAUDE_PLUGIN_ROOT}/skills/saving-work/references/issues.md` 를 Read 해 따른다.

## 남은 임시 보관

세션 시작 안내나 `pr-push`·`pr-leave` 의 `detail` 이 남은 stash 를 알리면 `${CLAUDE_PLUGIN_ROOT}/skills/saving-work/references/stash.md` 를 Read 해 따른다. 끊긴 올리기가 보관해 둔 개발자의 수정이다. 되살릴 수 없으므로 개발자가 버리기를 고르지 않으면 `git stash drop` 을 실행하지 않는다.

## 보조 문서의 명령

`references/` 아래 보조 문서의 명령에 적힌 `<스크립트 폴더>` 는 `${CLAUDE_PLUGIN_ROOT}/scripts` 다. 보조 문서에서는 이 경로가 바뀌지 않으므로 여기 적는다. 보조 문서가 쓰는 명령은 아래와 같다. 인자는 각 보조 문서가 정한 대로 준다.

```
python "${CLAUDE_PLUGIN_ROOT}/scripts/save_work.py" normalize-main --repo "<작업 폴더>"
python "${CLAUDE_PLUGIN_ROOT}/scripts/save_work.py" pr-start --repo "<작업 폴더>" --number <번호>
python "${CLAUDE_PLUGIN_ROOT}/scripts/save_work.py" pr-push --repo "<작업 폴더>" --reviewed <확인값>
python "${CLAUDE_PLUGIN_ROOT}/scripts/save_work.py" pr-leave --repo "<작업 폴더>"
python "${CLAUDE_PLUGIN_ROOT}/scripts/save_work.py" open-pr --repo "<작업 폴더>" --feature <기능> --title "[<기능>] <한 줄>" --body-file "<본문 파일>" --reviewed <확인값>
python "${CLAUDE_PLUGIN_ROOT}/scripts/save_work.py" pr-merge --repo "<작업 폴더>" --number <번호> --task <작업 이슈 번호>
python "${CLAUDE_PLUGIN_ROOT}/scripts/save_work.py" switch-feature --repo "<작업 폴더>" --feature <기능> --summary <영문 요약>
python "${CLAUDE_PLUGIN_ROOT}/scripts/save_work.py" add-copy --repo "<작업 폴더>" --feature <기능> --summary <영문 요약>
python "${CLAUDE_PLUGIN_ROOT}/scripts/save_work.py" commit --repo "<작업 폴더>" --feature <기능> --message "<한 줄 설명>"
python "${CLAUDE_PLUGIN_ROOT}/scripts/save_work.py" sync-main --repo "<작업 폴더>"
python "${CLAUDE_PLUGIN_ROOT}/scripts/save_work.py" check-boundary --repo "<작업 폴더>" --feature <기능>
python "${CLAUDE_PLUGIN_ROOT}/scripts/save_work.py" check-imports --repo "<작업 폴더>"
python "${CLAUDE_PLUGIN_ROOT}/scripts/save_work.py" upload --repo "<작업 폴더>" --feature <기능> --task <작업 이슈 번호> --title "[<기능>] <한 줄>" --reviewed <확인값>
python "${CLAUDE_PLUGIN_ROOT}/scripts/save_work.py" review-upload --repo "<작업 폴더>" --feature <기능>
python "${CLAUDE_PLUGIN_ROOT}/scripts/save_work.py" revert-paths --repo "<작업 폴더>" --feature <기능> --paths <경로> <경로>
python "${CLAUDE_PLUGIN_ROOT}/scripts/scan_history.py" --repo "<폴더>" --ref <branch>
```
