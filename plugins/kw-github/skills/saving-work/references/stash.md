# 남은 임시 보관

이 파일은 `saving-work` 스킬의 참고 파일이다. 본문이 이 파일을 읽으라고 한 상황에서만 읽는다. 「결과 처리」 같은 절 이름은 `saving-work` 본문의 절이고, 「검토 요청 반영」은 `references/pull-request.md` 의 절이다.

세션 시작 안내나 `pr-push`·`pr-leave` 의 `detail` 이 남은 stash 를 알리면 이 절을 따른다. 끊긴 올리기가 보관해 둔 개발자의 수정이다.

리뷰 branch 에서는 정리하지 않는다. PR 작업을 끝내고 `pr-push` 나 `pr-leave` 로 나온 뒤에 정리한다. 이 정리만을 위해 `pr-leave` 를 실행하지 않는다.

안내가 올리기를 이어 갈지 물으라고 하면 먼저 묻는다. 이어 가면 `upload --continue` 가 stash 를 되돌리므로 이 절을 끝낸다.

안내에 적힌 stash 만 다룬다. 다른 작업 폴더의 stash 가 함께 보일 수 있기 때문이다. PowerShell 은 `@{}` 를 해석하므로 `'stash@{0}'` 처럼 작은따옴표로 감싼다. `git stash show --include-untracked -p '<stash>'` 로 내용을 읽고, 어떤 파일이 어떻게 바뀌었는지 쉬운 말로 알린 뒤 선택 창으로 "앞선 올리기에서 임시 보관한 수정이 남아 있습니다. 어떻게 할까요?" 라고 묻는다. 선택지는 작업 폴더로 되돌리기, 버리기다.

- 되돌리기를 고르면 `git stash pop '<stash>'` 를 실행한다. 성공하면 stash 는 없어진다. 실패하면 stash 는 남는다. 원인을 처리하고, 위에서 읽은 내용이 작업 폴더에 모두 있는지 확인한 뒤에만 `git stash drop '<stash>'` 한다.
- 버리기를 고르면 `git stash drop '<stash>'` 를 실행한다. 되살릴 수 없으므로 개발자가 고르지 않으면 실행하지 않는다.
