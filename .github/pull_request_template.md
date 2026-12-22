<!--
kw-plugins 는 release_AX 브랜치에 PR 이 병합되면 사내 모든 PC가 받습니다.
절차는 README 「변경을 릴리즈하는 법」에 있습니다.
-->

## 바꾼 내용

## 확인

- [ ] 대상 브랜치가 맞다. 평소 작업과 버전을 올리는 PR 은 `main`, 배포하는 PR 과 긴급 수정은 `release_AX`
- [ ] 기능 변경과 버전 올리기를 한 PR 에 섞지 않았다. 릴리즈 PR 이면 `.claude-plugin/marketplace.json` 의 `version` 외에 바꾼 파일이 없고, 플러그인 항목 전부를 지금 `release_AX` 의 버전보다 높은 같은 값으로 올렸다
- [ ] `plugins/*/.claude-plugin/plugin.json` 에 `version` 을 적지 않았다
- [ ] `tests\` 의 검사를 모두 실행했다
