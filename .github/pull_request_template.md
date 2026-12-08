<!--
kw-plugins 는 main 에 병합하면 사내 모든 PC가 받습니다.
절차는 README 「변경을 릴리즈하는 법」에 있습니다.
-->

## 바꾼 내용

## 확인

- [ ] 대상 브랜치가 맞다. 평소 작업은 `develop`, 릴리즈와 긴급 수정만 `main`
- [ ] `main` 대상이면 `.claude-plugin/marketplace.json` 의 플러그인 항목 전부의 `version` 을 같은 값으로 올렸다
- [ ] `plugins/*/.claude-plugin/plugin.json` 에 `version` 을 적지 않았다
- [ ] `tests\` 의 검사를 모두 실행했다
