# kw-plugins
## 실제 플러그인이 설치되는 환경은 윈도우와 pwsh 7
윈도우에서 pwsh 7(PowerShell 7)로 클로드 코드(혹은 다른 코딩 하네스)를 사용한다는 전제가 필요하다. 명령과 문법은 pwsh 7 기준으로 쓴다. 컨트롤 타워의 PowerShell 훅과 동기화 스크립트는 powershell.exe(5)가 아니라 `pwsh`(7)로 실행되고, 설치기는 pwsh 7 이 없는 PC 에는 아무것도 설치하지 않는다.

## 문서와 화면 문구는 비개발자가 읽는다

이 저장소의 문서, 코드 주석, 화면 문구는 `docs/style-guide.md` 를 따른다. CS 용어를 원어로
두라는 개인 규칙은 여기에 적용하지 않고, 그 문서의 용어표에 있는 일상어를 쓴다.




## release_AX 에 병합하면 사내 모든 PC가 받는다

이 코드 저장소에서 브랜치·PR·병합·버전을 다루기 전에 README 「변경을 릴리즈하는 법」을 읽어라.
반드시 지킬 것은 다음과 같다.

- PR 의 대상 브랜치는 `main` 이다. 사용자가 릴리즈나 긴급 수정을 지시했을 때만 `release_AX` 를 대상으로 한다.
- `release_AX` 는 GitHub 보호 규칙 때문에 PR 로만 바꿀 수 있다. 직접 push 하지 않는다.
- 기능 변경과 버전 올리기를 한 commit·PR 에 섞지 않는다. 기능 작업 중에는 버전을 건드리지 않는다.
- 사용자가 릴리즈를 지시하면 먼저 "지금까지 `main` 에 병합된 업데이트로 <새 버전> 을 릴리즈하겠습니다"라고
  알린다. 그다음 `.claude-plugin/marketplace.json` 의 플러그인 항목 전부의 `version` 만 같은 값으로 올린 PR 을
  `main` 에 만들고, 병합되면 README 의 명령으로 같은 브랜치를 `release_AX` 에 PR 로 병합한다. 새 값은
  `git show origin/release_AX:.claude-plugin/marketplace.json` 의 버전보다 높게 정한다. `plugin.json` 에는
  `version` 을 적지 않는다. `release_AX` 로의 PR 병합은 배포이므로 사용자가 그 릴리즈를 지시했을 때만 한다.
- 버전을 낮추거나 이미 릴리즈한 번호를 다시 쓰지 않는다. `release_AX` 에 `--force` push 하지 않는다.

## 관리 설정(managed settings)을 다시 논하기 전에

검토했고 기각했다. 전달 수단이 넷이라는 것, `HKCU` 경로가 왜 컨트롤 타워의 `CLAUDE.md`
블록보다 오히려 약한지, 서버 경로가 왜 스스로 부트스트랩하지 못하는지가
`docs/superpowers/specs/2026-09-06-control-tower-design.md` 의 「왜 관리 설정이 아닌가」에
적혀 있다. 같은 결론을 다시 도출하기 전에 그 절을 먼저 읽어라.
