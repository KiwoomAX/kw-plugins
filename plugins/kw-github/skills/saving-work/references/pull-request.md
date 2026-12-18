# 검토 요청과 추가 수정

saving-work 스킬 본문에서 이어지는 절차다. 「결과 처리」·「push 절차」 같은 절 이름은 따로 적지 않으면 본문(`${CLAUDE_PLUGIN_ROOT}/skills/saving-work/SKILL.md`)의 절이다.

## 검토 요청

검토 요청(PR)은 개발자가 원할 때와 `references/shared-dashboard.md` 의 「공용 코드로 빼기」에서 올린다. 공유 레포와 기능 레포에 함께 쓴다.

검토 요청을 열 때도 작업 branch 를 GitHub 에 올리므로 `open-pr` 앞에 「업로드 전 검토」를 한다. 공유 레포에서는 `references/shared-dashboard.md` 의 「올리기 흐름」 3~6단계를 마친 뒤 그 절의 7단계처럼 검토 화면과 확인 질문을 한다. 확인 질문에서 "확인했어요, 올려 주세요" 를 고르면 연다.

먼저 PR 양식을 받아 각 절을 채운 본문을 레포 밖 임시 폴더에 파일로 쓴다. 양식의 안내 주석(`<!-- -->`)은 지운다.

```
gh api -H "Accept: application/vnd.github.raw" repos/KiwoomAX/.github/contents/.github/PULL_REQUEST_TEMPLATE.md
python "${CLAUDE_PLUGIN_ROOT}/scripts/save_work.py" open-pr --repo "<작업 폴더>" --feature <기능> --title "[<기능>] <한 줄>" --body-file "<본문 파일>" --reviewed <확인값>
```

기능 레포에서는 `--feature` 없이 지금 작업 branch 로 연다. 첫 업로드 전에는 쓰지 않는다. `other-owner` 면 `detail` 대로 묻고, 동의하면 `--allow-other-owner` 를 붙여 다시 실행한다.

저장 스크립트는 공유 레포의 진행 중인 merge 를 취소하고, 비밀값·데이터 파일을 검사하고, 작업 branch 를 push 한 뒤 PR 을 만든다. 결과가 `pr-opened` 면 `message` 를 전한다. 개발자가 다른 사람의 확인을 기다리겠다고 했으면 대신 "검토 요청을 올렸습니다. 반영을 원하시면 말씀해 주세요." 라고 알린다. `open-pr` 은 main 에 merge 하지 않는다. 기능 레포에서는 main 으로 옮기고 PC 의 작업 branch 를 지운다. commit 은 GitHub 에 남아 있다.

이어서 결과의 `url` 끝 숫자를 번호로 아래 「검토 요청 반영」 절에 따라 반영한다. 개발자가 다른 사람의 확인을 기다리겠다고 하면 반영하지 않고, 개발자가 반영을 요청할 때 반영한다.

`switch-feature`·`commit`·`upload` 결과의 `closed_prs` 에 branch 가 있으면 그 검토 요청이 반영되지 않고 닫혔다. 개발자에게 "검토 요청이 반영되지 않고 닫혔습니다. AX팀에 문의해 주세요." 라고 알린다. 같은 branch 는 한 번만 알린다.

### 검토 요청 반영

```
python "${CLAUDE_PLUGIN_ROOT}/scripts/save_work.py" pr-merge --repo "<작업 폴더>" --number <번호> --task <작업 이슈 번호>
```

`--task` 는 「작업 이슈」 절에 따라 정한 작업 이슈 번호이고, 닫을 이슈가 더 있으면 번호마다 `--close <번호>` 를 넘긴다. 저장 스크립트는 검토 요청이 열려 있는지, 작성자가 지금 GitHub 계정이거나 지금 계정이 AX팀(`ax` 팀) 구성원인지, PC 에 올리지 않은 commit 이 없는지, 최신 GitHub main 을 포함하는지, 공유 레포이면 import 가 깨지지 않았는지를 차례로 확인한 뒤 GitHub 에서 merge 한다. 이 코드 저장소에서는 `gh pr merge` 를 저장 가드가 거부하므로 쓰지 않는다. 결과의 `status` 에 따라 아래처럼 한다.

- `merged`: `message` 를 전한다. 공유 레포의 작업 branch 에서 올렸으면 `references/shared-dashboard.md` 의 「공용 파일 안내」대로 알린다. 리뷰 branch 에서 반영했으면 `check-boundary` 결과가 없으므로 「공용 파일 안내」는 하지 않는다.
- `not-allowed`: 다른 사람이 연 검토 요청이다. 고친 것이 있으면 「업로드 전 검토」를 한 뒤 `pr-push --reviewed <확인값>` 으로 올리고 `message` 를 전한다.
- `head-moved`: PC 에 검토 요청에 올리지 않은 commit 이 있다. 「업로드 전 검토」를 한 뒤 `pr-push --reviewed <확인값>` 으로 올리고 `pr-merge` 를 다시 실행한다.
- `main-moved`: 검토 요청이 최신 GitHub main 을 포함하지 않는다. `${CLAUDE_PLUGIN_ROOT}/skills/saving-work/references/pr-edit.md` 대로 `pr-start` 로 옮겨 `references/shared-dashboard.md` 의 「올리기 흐름」 3~6단계를 한 뒤 `pr-push` 와 `pr-merge` 를 실행한다. 다시 한 뒤에도 `main-moved` 면 그 파일의 「멈춤과 안내」대로 한다.
- `broken-import`: 다른 코드가 쓰는 파일이나 이름이 없어졌다. `pr-start` 로 옮겨 고친 뒤 `pr-push` 와 `pr-merge` 를 실행한다. 고치지 못하면 `references/shared-dashboard.md` 의 「멈춤과 안내」대로 한다.
- `secret-found`: 검토 요청에 비밀값이나 데이터 파일이 있다. `message` 를 전하고 끝낸다. 파일 이름은 `detail` 에 있다.
- `not-open` 과 그 밖의 `failed`: `message` 를 전하고 끝낸다.

리뷰 branch 에서 `merged` 가 아닌 결과로 끝내면 `pr-leave` 를 실행해 리뷰 branch 에서 나온다. 개발자의 다음 저장이 남의 검토 요청에 섞이지 않게 하기 위해서다. `pr-leave` 결과의 `unpushed` 는 `${CLAUDE_PLUGIN_ROOT}/skills/saving-work/references/pr-edit.md` 대로 처리한다.

## PR 추가 수정

개발자가 검토 요청의 번호나 주소를 주며 수정이나 반영을 요청할 때와, 「검토 요청 반영」이 `pr-start` 로 옮기라고 할 때 `${CLAUDE_PLUGIN_ROOT}/skills/saving-work/references/pr-edit.md` 를 Read 해 따른다. 명령은 `pr-start`(검토 요청을 PC 의 리뷰 branch 로 가져오기), `pr-push`(고친 것을 검토 요청에 올리기), `pr-leave`(리뷰 branch 에서 나오기)다. `pr-push` 도 GitHub 에 올리므로 그 앞에 언제나 「업로드 전 검토」를 하고 `--reviewed <확인값>` 을 넘긴다. 올리지 못한 수정을 지우는 `pr-leave --discard` 는 개발자가 지우기를 고른 때만 실행한다.

push 결과에 "main·release_AX 의 기록을 지우거나 덮어쓰는 push(업로드)는 차단됩니다. AX팀에 문의해 주세요." 나 "GitHub 의 태그 삭제와 덮어쓰기는 차단됩니다. 태그는 지우지 않고 새 이름으로 만들어 주세요." 가 나오면 다시 시도하지 말고 그 문장을 전한다.
