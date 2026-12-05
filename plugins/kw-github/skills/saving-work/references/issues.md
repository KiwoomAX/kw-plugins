# 기능 이슈에 남기는 기록

saving-work 스킬 본문에서 이어지는 절차다. 「결과 처리」·「push 절차」 같은 절 이름은 따로 적지 않으면 본문(`${CLAUDE_PLUGIN_ROOT}/skills/saving-work/SKILL.md`)의 절이다.

## 기능 이슈에 남기는 기록

기능 레포에는 그 기능을 대표하는 기능 이슈가 하나 있고, 번호는 `.kiwoom-feature` 의 `issue=` 줄에 있다. 첫 push 때 `prepare-upload` 가 만들고 적는다. merge commit에 `#<기능 이슈 번호>` 줄이 붙으므로 올린 작업은 이슈 화면에 저절로 나타난다. 이슈 기록은 개발자에게 묻지 않고 Claude 가 남긴다. 기능 이슈 번호가 아직 없으면 기록을 생략한다.

버그를 찾으면 Bug 이슈를 따로 만들고 본문 끝에 `기능 이슈: #<기능 이슈 번호>` 를 적어 연결한다. 고친 버그는 그 버그를 올리는 `upload` 의 `--close` 로 닫는다. 측정한 결과와 개발자에게 설명한 주제는 기능 이슈에 댓글로 남긴다. 개발자 본인과 조직 멤버가 읽으므로 사람을 평가하는 표현은 쓰지 않는다.

```
gh issue create -R <레포> --title "[<name>] <버그를 쉬운 말로 한 줄>" --body-file "<본문 파일>" --assignee '@me'
gh api -X PATCH repos/<레포>/issues/<새 번호> -f type=Bug
gh issue comment <기능 이슈 번호> -R <레포> --body-file "<본문 파일>"
```

이슈는 `upload` 의 `--task` 와 `--close` 로만 닫고, commit 메시지에 닫기 키워드를 직접 쓰지 않는다.
