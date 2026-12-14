# 공유 대시보드 레포

saving-work 스킬 본문에서 이어지는 절차다. 「결과 처리」·「push 절차」 같은 절 이름은 따로 적지 않으면 본문(`${CLAUDE_PLUGIN_ROOT}/skills/saving-work/SKILL.md`)의 절이다.

## 공유 대시보드 레포

origin 이 `KiwoomAX/<이름>` 이고 이름이 `dashboard` 로 끝나는 레포는 여러 개발자가 기능별 폴더로 나누어 함께 쓰는 공유 대시보드 레포다(`dashboard-template` 은 아니다). 표식 파일이 없어도 이 절을 따른다. 본문의 commit·push 절차 대신 아래를 쓴다. 개발자에게 하는 말은 `git_terms.md` 의 공유 대시보드 레포 표현을 쓴다.

기능 폴더는 `src/frontend/src/features/<기능>/`, `src/backend/features/<기능>/`, `docs/<기능>.pdf`·`docs/<기능>.docx` 다. 한 기능의 작업 branch 에는 그 기능 폴더만 고친다. 기능 이름은 개발자가 고치는 기능 폴더 이름이다. 모르면 묻는다.

### 결과의 `status`

- `unsupported` 면 `message` 를 전하고 멈춘다.
- `invalid-feature` 면 `message` 를 전하고, 개발자에게 받은 이름으로 다시 실행한다.
- `failed` 는 본문의 「결과 처리」 절에 따라 처리한다. `reason` 이 있으면 「기능 이전 업로드」 절에 따라 처리한다.

### 기능 전환과 사본 작업 폴더

commit 하기 전에 그 기능의 작업 branch 로 옮긴다. 없으면 만든다. 영문 요약은 `fund-chart` 처럼 소문자와 하이픈으로 쓴다.

```
python "${CLAUDE_PLUGIN_ROOT}/scripts/save_work.py" switch-feature --repo "<작업 폴더>" --feature <기능> --summary <영문 요약>
```

결과의 `new_feature` 가 참이면 공유 코드에 아직 없는 새 기능이다. 이때는 별도 기능 레포에서 개발하고 어느 정도 구현되면 대시보드에 합치기를 권장한다고 알리고, 이 대시보드에서 바로 개발할지 선택 창으로 묻는다. 별도 기능 레포를 고르면 starting-feature-repo 스킬로 새 폴더에 기능 레포를 만든다. 바로 개발하기를 고르면 기능 폴더 구조를 지켜 개발한다. kw-dashboard 의 기능 이전 절차가 실행하는 중에는 이 질문을 하지 않는다.

한 기능을 마무리하지 않았는데 다른 기능을 고치려 하면 두 기능의 수정이 섞일 수 있다고 알리고 묻는다. 지금 기능을 먼저 마무리하기를 권장하고, 함께 하려면 두 번째 기능용 사본 작업 폴더를 만든다고 알린다. 먼저 마무리하기를 고르면 지금 기능을 올린 뒤 `switch-feature` 로 옮긴다. 함께 하기를 고르면 사본 작업 폴더를 만든다.

```
python "${CLAUDE_PLUGIN_ROOT}/scripts/save_work.py" add-copy --repo "<작업 폴더>" --feature <기능> --summary <영문 요약>
```

결과의 `path` 가 사본 작업 폴더다. 그 기능의 commit 과 업로드는 그 폴더를 `--repo` 로 넘겨 실행한다. 사본 작업 폴더는 업로드나 검토 요청이 끝나면 저장 스크립트가 지운다. commit 하지 않은 변경이나 비밀값·데이터 파일이 남아 지우지 못하면 `detail` 에 남은 파일이 적힌다. 그 파일의 처리를 개발자와 정한다.

### 공유 레포에서 commit

기능 단위가 끝나면 묻지 않고 commit 한다. 본문의 「commit」 절 1단계의 점검을 먼저 한다.

```
python "${CLAUDE_PLUGIN_ROOT}/scripts/save_work.py" commit --repo "<작업 폴더>" --feature <기능> --message "<한 줄 설명>"
```

결과의 `other_features` 에 다른 기능이 있으면 그 기능의 변경은 commit 되지 않았다. `switch-feature` 로 그 기능으로 옮겨 따로 commit 한다. 기능별로 따로 올리기를 권한다. 개발자가 그 수정을 함께 올리기로 정했으면 같은 명령에 `--include-others` 를 붙여 다시 commit 한다. 검토 요청을 기다리는 branch 에 commit 하려 하면 `failed` 다. `switch-feature` 로 새 작업 branch 를 만든다.

결과를 보고할 때는 본문 「업로드 전 검토」의 「요청을 마칠 때」와 「올리기 권유」를 그대로 따른다. 개발자가 올리기로 하면 아래 「올리기 흐름」을 한다.

Claude 가 리뷰 결과로 고친 파일은 고친 파일만 `--paths` 로 지정해 commit 한다. 개발자가 다른 기능 폴더에서 아직 끝내지 않은 작업을 commit 에 넣지 않기 위해서다.

```
python "${CLAUDE_PLUGIN_ROOT}/scripts/save_work.py" commit --repo "<작업 폴더>" --feature <기능> --include-others --message "<한 줄 설명>" --paths <경로> <경로>
```

### 올리기 흐름

「업로드 전 검토」의 시작 시점이 되면 올리지 않은 commit 이 있는 기능마다 아래를 차례로 한다. 1~6단계는 검토 화면을 만들기 전에 한다. 화면에 셀프 리뷰 결과까지 보여야 개발자가 검토가 끝났는지 확인할 수 있기 때문이다. 셀프 리뷰가 점검표 검토를 하므로 「업로드 전 검토」 1단계는 따로 하지 않는다. 승인 규칙은 「업로드 전 검토」 절과 같다. Claude 가 최신 공유 코드를 합친 상태에서 기존 동작이 깨지지 않는지 확인하고 직접 반영한다. 기능 이전은 아래 「기능 이전 업로드」 절과 kw-dashboard 의 기능 이전 절차를 따른다.

1. 남은 변경을 기능별로 commit 한다. 이 단계 뒤에는 commit 하지 않은 변경이 없다.
2. 작업 이슈 제목을 `[<기능>] <이번에 한 일을 쉬운 말로 한 줄>` 로 정한다.
3. 그 기능의 작업 branch 로 옮긴 뒤 최신 GitHub main 을 합친다. 아래 「최신 main 합치기」 절에 따라 한다.

   ```
   python "${CLAUDE_PLUGIN_ROOT}/scripts/save_work.py" switch-feature --repo "<작업 폴더>" --feature <기능>
   python "${CLAUDE_PLUGIN_ROOT}/scripts/save_work.py" sync-main --repo "<작업 폴더>"
   ```

4. 경계와 import 를 확인한다.

   ```
   python "${CLAUDE_PLUGIN_ROOT}/scripts/save_work.py" check-boundary --repo "<작업 폴더>" --feature <기능>
   python "${CLAUDE_PLUGIN_ROOT}/scripts/save_work.py" check-imports --repo "<작업 폴더>"
   ```

   `check-boundary` 가 `unsupported`·`invalid-feature`·`failed` 면 여기서 멈춘다. `deploy` 는 고친 배포 설정 파일 목록이고 5단계 셀프 리뷰어가 확인한다. `outside_files` 는 기능 폴더 밖에서 바뀐 파일 전체이고 8단계 안내에 쓴다. `check-imports` 가 `broken` 이면 `broken_imports` 의 파일과 이름이 없어졌다는 뜻이다. Claude 가 먼저 고쳐 `--paths` 로 commit 하고 이 단계를 다시 한다. `check-imports` 가 `failed` 면 「결과 처리」 절의 「그 밖의 오류」대로 한다.
5. 셀프 리뷰를 한다. 공유 코드에 반영하기 전에 다른 기능에 영향이 없는지 검토한다고 개발자에게 알린다. 기능이 둘 이상이면 어느 기능을 검토하는지도 알린다. 그다음 `shared-repo-reviewer` 서브에이전트를 실행하고 결과를 기다린다. 셀프 리뷰어는 지금 branch 의 누적 변경과 올리지 않은 commit 마다의 변경을 읽으므로 그 기능의 3단계 뒤에 그 기능만 검토하게 한다. 넘기는 값은 레포 경로, 기능 이름, 4단계의 `check-boundary`·`check-imports` 결과 JSON, 개발자 요청 한 줄, 기능 이전 여부다.
   - 셀프 리뷰어가 끝나지 않거나 JSON 을 돌려주지 않으면 검토를 끝내지 못해 반영하지 않았고 잠시 뒤 다시 올려 달라고 알리고 멈춘다.
   - `findings` 가 없으면 검토를 마쳐 반영한다고 알리고 7단계로 간다.
   - `findings` 가 있으면 반영하기 전에 확인할 점이 몇 개인지 알린다. 지적마다 무엇이 문제인지와 처리를 한 줄로 적고 6단계로 간다. 업무 데이터·개인정보 지적은 「commit」 1단계와 같이 선택 창으로 묻는다. 이전 commit 에만 남은 값(지적의 `history` 가 참)은 「업로드 전 검토」 1단계의 이전 기록 문구로 묻는다. 그 밖의 지적은 개발자에게 처리 방법을 묻지 않는다.
6. 리뷰 결과를 처리한다. 아래 「리뷰 결과 처리」 절에 따라 한다. 고친 것이 있으면 4단계부터 한 번 다시 한다. 다시 한 뒤에도 고칠 지적이 남으면 「멈춤과 안내」대로 한다.
7. 검토 화면을 보여 드리고 확인을 받은 뒤 올린다. 먼저 「업로드 전 검토」 2~5단계를 한다. `fold-unpushed` 와 `review-page` 에는 `--feature <기능>` 을 붙인다. 여러 기능을 올리면 기능마다 화면을 따로 만든다. 화면에는 셀프 리뷰 결과, Claude 가 고치거나 되돌린 내용, 다른 기능도 함께 쓰는 파일을 고친 사실을 쉬운 문장으로 적는다. 확인 질문에서 "확인했어요, 올려 주세요" 를 고르면 아래처럼 올린다. "고칠 곳이 있어요" 면 고쳐 commit 한 뒤 4단계부터 다시 한다. "확인했어요, 나중에 올릴게요" 면 올리지 않는다. 이번에 한 합치기와 셀프 리뷰는 다음에 올릴 때 다시 한다. 그사이 공유 코드가 바뀌기 때문이다. 합치기로 생긴 commit 은 작업 branch 에만 남아 다른 사람에게 영향이 없다.

   올릴 때는 본문의 「작업 이슈」 절에 따라 작업 이슈를 정해 번호를 넘긴다. 공유 레포에서는 `prepare-upload` 를 실행하지 않으므로 그 절의 값을 이렇게 바꿔 쓴다. `<레포>` 는 `git remote get-url origin` 의 `KiwoomAX/<이름>` 이고, 제목 앞머리는 `[<기능>] ` 이고, commit 목록은 4단계 `check-boundary` 결과의 `commits` 다. 본문에 `기능 이슈:` 줄은 쓰지 않는다. 공유 레포에는 기능 이슈가 없다.

   ```
   python "${CLAUDE_PLUGIN_ROOT}/scripts/save_work.py" upload --repo "<작업 폴더>" --feature <기능> --task <작업 이슈 번호> --title "[<기능>] <한 줄>" --reviewed <확인값>
   ```

   저장 스크립트는 올리기 전에 작업 branch 가 최신 GitHub main 을 포함하는지와 import 가 깨지지 않았는지 다시 확인한다.
   - `main-moved` 면 `message` 를 전하고 3단계부터 한 번 다시 한다. 올리는 사이 다른 개발자가 공유 코드를 바꿨거나 GitHub 가 충돌(409)로 거부했다는 뜻이다. 저장 스크립트는 이 PC 에서 합치지 않았고 GitHub 의 작업 branch 는 남겨 두었다. 다시 한 뒤에도 `main-moved` 면 「멈춤과 안내」대로 한다.
   - `broken-import` 면 4단계의 `check-imports` 가 `broken` 일 때와 같이 고친 뒤 4단계부터 다시 한다.
   - GitHub 가 반영하지 못했으면 `message` 를 전한다. 잠시 뒤 `upload --continue` 로 이어 간다. 그사이 새로 commit 했으면 `review-stale` 로 멈추므로 「승인 규칙」대로 한다.
8. `uploaded` 로 끝나면 아래 「공용 파일 안내」대로 알리고 업로드 뒤 점검을 한다.

   ```
   python "${CLAUDE_PLUGIN_ROOT}/scripts/save_work.py" review-upload --repo "<작업 폴더>" --feature <기능>
   ```

   본문의 「push 절차」 6단계와 같이 처리한다. 다만 `uploaded` 가 거짓이면 그 기능의 마지막 업로드가 공유 코드에 없다는 뜻이다. `leaked` 는 그 기능 폴더 안 파일만 포함한다. `ours` 는 제목이 `[<기능>] ` 으로 시작하는 내 이슈다. `copies` 에 사본 작업 폴더가 남아 있으면 `detail` 의 남은 파일을 보고 개발자와 처리를 정한다.

### 최신 main 합치기

공유 레포의 작업 branch 와 리뷰 branch 에서 `sync-main` 을 쓴다. 기능 이전 branch 와 main 에서는 `failed` 다. 결과의 `status` 는 본문의 「AX팀 변경 반영」 절과 같다. `nothing` 은 합칠 변경이 없었다는 뜻이고 `updated` 는 합쳤다는 뜻이다.

`conflict` 면 Claude 는 양쪽 변경의 뜻을 모두 살리는 방향으로 푼다. 공유 레포에서는 개발자에게 A/B 로 묻지 않는다. 풀고 `git add` 한 뒤 `sync-main --repo "<작업 폴더>" --continue` 를 실행한다. 양쪽이 같은 동작을 서로 다르게 바꿔서 양쪽 뜻을 함께 살릴 수 없으면 `sync-main --repo "<작업 폴더>" --abort` 로 합치기를 취소하고 「멈춤과 안내」의 해결하지 못한 큰 문제로 간다. 공유 레포에서는 `sync-main` 결과의 `message` 를 전하지 않고 「멈춤과 안내」 문장만 쓴다.

### 리뷰 결과 처리

- `unneeded`: 필요 없는 수정은 개발자에게 묻지 않고 commit 으로 되돌리고, 8단계에서 알린다. 파일의 수정이 모두 필요 없으면 아래를 실행한다. 지정한 파일을 공유 코드의 상태로 되돌리는 commit 이 생기고, 공유 코드에 없던 파일은 지워진다. 이번 기능 폴더 안 파일도 되돌린다.

  ```
  python "${CLAUDE_PLUGIN_ROOT}/scripts/save_work.py" revert-paths --repo "<작업 폴더>" --feature <기능> --paths <경로> <경로>
  ```

  필요한 수정이 섞여 있으면 그 줄만 `origin/main` 의 내용으로 고쳐 「공유 레포에서 commit」의 `--paths` commit 으로 남긴다.
- `breaking`·`broken`·`structure`: 셀프 리뷰어가 고치지 못한 지적은 Claude 가 고칠 수 있으면 고친다. 이번 기능 폴더 밖과 다른 기능 폴더도 고칠 수 있다. 다른 기능 폴더는 그 기능의 동작을 바꾸지 않는 수정(바뀐 이름·경로 따라가기)만 한다. 고친 파일은 `--paths` 로 commit 한다.
- `security`: 업무 데이터·개인정보는 선택 창의 답대로 지우거나 그대로 둔다. 지우기로 한 값이 올리지 않은 이전 commit 이나 commit 설명에 남아 있으면 7단계에서 「업로드 전 검토」 2단계의 이전 기록 정리를 한다. `--redact` 에 넘길 값은 Claude 가 그 commit 을 다시 읽어 찾는다. 셀프 리뷰어는 값 자체를 돌려주지 않는다. 그 밖의 항목은 셀프 리뷰어가 고치지 못했으면 Claude 가 고친다. 고치지 못하면 「멈춤과 안내」대로 한다.

### 멈춤과 안내

아래 조건이면 올리지 않고 멈춘다. 멈춘 작업은 작업 branch 에 남는다. 개발자가 다른 개발자와 정한 뒤 다시 올리면 1단계부터 한다.

- 해결하지 못한 큰 문제(충돌을 풀지 못했거나 `breaking`·`broken` 을 고치지 못함)와 import 확인 실패(Claude 가 고친 뒤에도 `broken_imports` 가 남음): "이대로 반영하면 `<기능>` 의 `<동작>` 이 깨집니다. 깨지는 코드를 작성한 `<이름>` 님과 이야기해 보셔야 합니다." 라고 알린다. import 확인 실패면 `<동작>` 은 깨진 import 의 파일과 이름이다.
- 템플릿 구조 훼손(`structure` 를 되돌리거나 고치지 못함): "대시보드의 기본 구조(`<파일>`)를 바꾸는 수정이 있어 반영하지 않았습니다. 이 수정이 필요하면 AX팀에 문의해 주세요." 라고 알린다.
- 보안 점검표 위반(`security` 를 고치지 못했거나 저장 검사가 거부함): 본문의 「결과 처리」 절의 저장 검사 안내와 같다.
- 다시 한 뒤에도 남은 지적: 남은 지적의 조건에 맞는 위 안내를 한다.
- 다시 한 뒤에도 `main-moved`: "공유 코드가 계속 바뀌고 있어 반영하지 못했습니다. 잠시 뒤 다시 올려 주세요." 라고 알린다.

`<이름>` 은 깨지는 코드 줄을 `origin/main` 에서 마지막으로 고친 사람이다. 그 사람이 AX팀원이어도 그대로 쓴다. `git blame origin/main -L <줄>,<줄> -- <파일>` 로 그 줄의 commit 을 찾는다. 그 commit 이 merge commit 이면 충돌을 푼 줄이므로 `git log origin/main --no-merges -1 --format=%an -L <줄>,<줄>:<파일>` 의 작성자를 쓴다.

### 공용 파일 안내

올린 뒤 이번 기능 폴더 밖에서 바뀐 파일을 알린다. 파일 목록은 4단계 `check-boundary` 결과의 `outside_files` 다. 파일마다 다른 기능도 함께 쓰는 파일이고 Claude 가 기존 동작을 깨지 않는 것을 확인해 함께 반영했다고 알린다. 다른 기능의 코드를 고쳤으면 어느 기능의 어느 파일을 어떻게 고쳤는지, 6단계에서 되돌린 수정이 있으면 무엇을 왜 되돌렸는지도 알린다.

### 공용 코드로 빼기

여러 기능에 같은 동작이 반복되는 코드를 발견하면 Claude 가 판단해 공용 코드로 빼자고 제안한다. 개발자가 동의하면 kw-dashboard 의 `building-kiwoom-dashboard` 스킬이 정한 공용 폴더에 넣는다. `shell/` 은 대시보드 틀 코드이므로 넣지 않는다. 다른 기능의 코드까지 바뀌므로 commit 에 `--include-others` 를 쓴다. 그다음 「올리기 흐름」 3~6단계를 마치고 `references/pull-request.md` 의 「검토 요청」 절에 따라 `open-pr` 로 연 뒤 이어서 `pr-merge` 를 실행한다.

### 기능 폴더 밖 수정

기능 이전이 아니면 기능 폴더 밖 파일이나 배포 설정 파일을 고쳐도 멈추지 않는다. Claude 가 「올리기 흐름」 4~6단계로 확인하고 함께 올린 뒤 「공용 파일 안내」대로 알린다.

- 기능 이전에서 공유 코드에 없던 새 파일이고 이 기능만 그 파일을 쓰면, 그 파일을 기능 폴더로 옮기는 안을 먼저 권한다. 동의하면 옮기고 import 를 고쳐 commit 한다.
- 기능 이전에서 셀프 리뷰어가 낸 `outside` 지적은 kw-dashboard 기능 이전 절차의 처분대로 한다.

### 기능 이전 업로드

kw-dashboard 의 기능 이전 절차가 기능 레포를 대시보드로 옮길 때는 `${CLAUDE_PLUGIN_ROOT}/skills/saving-work/references/intake.md` 를 Read 해 따른다. 명령마다 `--intake` 를 넘기고, 승인 없이 `upload --intake` 를 실행하지 않는다.

기능 이전 절차가 기능 레포의 예전 commit 을 검사할 때는 아래 명령을 쓴다. `<branch>` 는 검사할 기능 레포 branch 다.

```
python "${CLAUDE_PLUGIN_ROOT}/scripts/scan_history.py" --repo "<폴더>" --ref <branch>
```
