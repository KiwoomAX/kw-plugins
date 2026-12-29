# kw-plugins

키움 AX 팀이 사내 PC에 제공하는 클로드 코드 플러그인의 마켓플레이스다.

## 무엇을 위한 플러그인인가

회사 PC의 클로드 코드를 금융회사 업무에 맞춘 작업 환경으로 만든다. 모든 직원은 **업무**(문서·데이터)를 하고,
일부 직원은 그 위에서 **도구를 만든다**(화면·코드·배포). 두 흐름은 **같은 기반**(환경 유지·사내 지침·안전장치) 위에서 실행된다.

읽는 사람은 개발자가 아닌 직원이다. 기능 코드를 만드는 직원도 git·GitHub 를 모른다고 보고 만든다. 그래서 아래를 지킨다.

1. 직원은 판단하지 않고 기본값을 따른다.
2. 쉬운 길로 안내하고, 되돌릴 수 없는 일만 거부한다. 클로드의 흔한 실수는 거부하는 대신 고쳐 실행하거나 대신 쓸 방법을 안내한다.
3. 모든 세션에 공통으로 붙는 지연을 늘리지 않는다.
4. 규칙 하나는 한 곳에만 적는다. 늘 적용할 행동 규칙은 사내 지침(`plugins/kw-control-tower/templates/claude-md-ko.md`)에만 있고,
   스킬과 훅은 사내 지침의 문단을 가리킨다.
5. 검사는 실제로 실행해 동작을 확인한다.

차단 장치는 클로드의 실수를 줄이는 장치이고 보안 경계가 아니다. 사람이 의도적으로 우회하는 것까지 거부하지 않는다.

## 층과 플러그인

플러그인은 3개 층에 4개다. 위층이 아래층을 쓰는 한 방향으로만 의존한다(도구 만들기 → 업무 → 기반).
플러그인끼리 실행 중에 파일을 가져다 쓰지 않는다. 위층이 아래층 코드를 써야 하면 위층에 복사본을 두고, 검사가 원본과 같은지 확인한다.

| 층 | 플러그인 | 목록상 지위 | 맡는 일 |
|---|---|---|---|
| 기반 | `kw-control-tower` | 설치기가 설치 | 동기화, 사내 지침 원본, 모든 PC 에 적용하는 차단 훅, 사내 인증서, 부서 플러그인 배포 안내 |
| 업무 | `kw-office` | 필수 | 문서 형식(한글·PDF·발표자료·엑셀·워드·인코딩), 업무 엑셀 이해와 전환(셀 설명·쿼리 추출·DBGateway 매크로 전환) |
| 업무 | `kw-data` | 권장 | 사내 데이터 조회와 저장: WINUS(DBGateway), fnguide 리포트 검색, 샌드박스 테이블. 사내망 PC 에서만 쓸 수 있어 권장이다 |
| 도구 만들기 | `kw-build` | 필수 | 작업 폴더 등록 → 화면 디자인 → 대시보드·엑셀 화면 → 저장·업로드 → 코드 흐름 설명 → 배포 요청 |

플러그인마다 들어 있는 스킬은 다음과 같다. 검사가 이 표를 `marketplace.json`·`plugin.json`·스킬 폴더와 대조한다.

| 플러그인 | 스킬 |
|---|---|
| `kw-control-tower` | `making-team-plugin`, `register-corp-certs` |
| `kw-office` | `common`, `converting-excel-queries`, `docx`, `explaining-excel-cell`, `extracting-excel-queries`, `hwp`, `pdf`, `pptx`, `xlsx` |
| `kw-data` | `managing-sandbox`, `searching-document`, `searching-winus` |
| `kw-build` | `building-dashboard-from-excel`, `building-kiwoom-dashboard`, `deploying-kiwoom-service`, `designing-kiwoom-frontend`, `explaining-code-flow`, `saving-work`, `starting-feature-repo` |

이전 구조의 플러그인 5개(`kw-doc-formats`, `kw-devops`, `kw-dashboard`, `kw-design`, `kw-github`)는 이번 릴리즈에 마켓플레이스 항목과
폴더를 그대로 둔다. 기존 PC 가 첫 세션에 이전 플러그인을 업데이트하다 실패하지 않게 하기 위해서다. 목록(`manifest.json`)의 폐기 항목이
새 플러그인이 모두 설치된 PC 에서만 이전 플러그인을 제거하고, 다음 릴리즈에서 폴더와 항목을 삭제한다.

**이름이 2개라서 헷갈리기 쉽다.** 코드 저장소 이름과 클로드 코드에 등록되는 마켓플레이스 이름이 다르다.
앞의 것은 어디서 내려받는지를, 뒤의 것은 어느 마켓플레이스의 플러그인인지를 나타낸다.
플러그인 ID가 `kw-office@kiwoom-ax` 처럼 뒤의 이름을 쓰므로, 그것을 바꾸면 사내 모든 PC가 다시 설치해야 한다. 그래서 이름을 바꾸지 않는다.

| 쓰는 곳 | 이름 |
|---|---|
| GitHub 코드 저장소 | `KiwoomAX/kw-plugins` |
| 클로드 코드에 등록되는 마켓플레이스 이름 | `kiwoom-ax` |
| 플러그인 ID | `<플러그인이름>@kiwoom-ax` |

## 직원이 보는 동작

**클로드 코드를 시작할 때 점검한다.** 컨트롤 타워의 세션 점검 훅이 이 PC가 목록과 다른 곳이 있는지 19가지를 확인한다. 파일을
읽고, GitHub 에서 최신 commit 번호를 읽는다. kw-plugins 는 `curl.exe`로, 허용한 다른 저장소의 마켓플레이스는 `git ls-remote`로
동시에 확인한다. 다른 곳이 하나도 없으면 아무것도 알리지 않고 종료한다.

**다른 곳이 있으면 즉시 동기화한다.** 단계는 12개이고 저마다 독립이라 하나가 실패해도 나머지는
실행된다. 마켓플레이스 등록과 업데이트, 필수 플러그인 설치와 다시 활성화와 업데이트,
더 이상 쓰지 않는 것 정리, 파이썬 라이브러리, `PYTHONUTF8`, `CLAUDE.md`의 사내 지침, 이전에
복사해 둔 스킬과 훅 연결 정리, 전역 설정의 출력 스타일(`outputStyle` 항목이 없을 때만 `"Concise"`), 전역 설정의 기본 모델(`model` 항목이
없을 때만 `"opus"`), Node.js 업데이트(winget 이 설치한 Node.js 가 목록의 `minNodeVersion` 보다 낮을 때), git 설정 파일을 하나로 모으기, 외부 마켓플레이스의
자동 업데이트 비활성화와 허용한 다른 마켓플레이스의 플러그인 업데이트이다. 점검에서 다른 곳이 나온 단계만 실행하고, 제한 시간 60초에 이르면 남은 단계를 다음 세션으로 미룬다.
같은 원인으로 실패한 단계는 그날 다시 호출하지 않는다. 동기화를 호출하는 명령을 따로 두지 않는다. 안내를 읽고 명령을 입력하는 사람이
없으면 점검이 정확해도 아무것도 바뀌지 않기 때문이다.

무엇을 바꿨는지 마지막에 요약하고, **사용자가 비활성화한 필수 플러그인을 다시 활성화했으면 그것을 따로
적는다.** 회사가 정한 것이라 다시 활성화하지만, 사용자의 결정을 뒤집은 것이므로 조용히 지나가지 않는다.

**허용한 저장소의 `release_AX` 만 자동으로 업데이트한다.** 허용한 저장소는 `manifest.json` 의 `releaseBranchRepos` 에 적는다. 외부
저장소가 침해되면 악성 코드가 정상 업데이트처럼 들어오므로, 그 밖의 마켓플레이스는 컨트롤 타워가 자동 업데이트를 비활성화한다. 다만 `officialRepos` 에 적은 Anthropic 공식 저장소는
비활성화하지 않고 클로드 코드의 자동 업데이트에 맡긴다(2026-12-29 사용자 결정). 비활성화한 마켓플레이스는 사용자가
다시 활성화해도 다음 새 세션에서 비활성화한다. 허용한 저장소라도 `release_AX` 가 없거나 등록에 다른 브랜치가 적혀 있으면 비활성화하고,
`release_AX` 를 받을 수 있게 되면 다시 활성화한다(2026-12-22 사용자 결정). 직원이 외부 플러그인을 직접 설치하거나 업데이트하는 것은 차단하지 않는다.
클로드 코드의 자동 업데이트는 켜 두어도 언제 실행될지 알 수 없어서, `release_AX` 를 받는 플러그인은 컨트롤 타워가 직접 업데이트하고 결과를 확인한다. 리쥼, 클리어, 컴팩트에서는 업데이트만 백그라운드로 확인한다. 부서 플러그인을 만드는 방법은 스킬 `making-team-plugin` 에 있다.

**Node.js 업데이트는 기다리지 않는다.** 동기화는 winget 을 별도 프로그램으로 실행하고 곧바로 끝나며, 사용자는 관리자 승인 창만 승인하면
된다. 결과는 `kw-control-tower.node-update.log` 에 남고, 다음 세션에 버전을 다시 확인한다. nvm 같은 다른 도구로 설치한 Node.js 는
그 도구로 업데이트하라고 안내만 한다.

**git 설정은 사용자 폴더의 파일 하나로 모은다.** 회사 계정의 홈 폴더가 네트워크 드라이브로 지정된 PC 에서는 git 이 그 드라이브의
`.gitconfig` 를 읽고, 일부 프로그램은 `C:\Users\<이름>\.gitconfig` 를 읽는다. 로그인 연결이 한쪽에만 있으면 GitHub 로그인 창이 뜬다.
동기화는 git 이 지금 쓰는 값을 사용자 폴더의 파일로 옮기고 사용자 환경 변수 `GIT_CONFIG_GLOBAL` 이 그 파일을 가리키게 한다. git 명의가
있으면 그대로 옮기고 묻지 않는다. 고치기 전 백업은 `.gitconfig.kw.bak` 에 남기고 네트워크 드라이브의 파일은 수정하지 않는다. 이미
`GIT_CONFIG_GLOBAL` 이나 `HOME` 으로 위치를 직접 정한 PC 는 그대로 둔다(2026-12-29 사용자 결정). 되돌리려면 `GIT_CONFIG_GLOBAL` 에
네트워크 드라이브의 `.gitconfig` 경로를 적는다. 환경 변수를 삭제하면 다음 새 세션에서 다시 모은다.

**전역 CLAUDE.md 에 직접 쓴 내용은 전역 메모리로 옮긴다.** 전역 `CLAUDE.md` 에서 시작 표시 줄과 끝 표시 줄 사이의 블록과 그 안의
`@import` 줄만 남기고, 나머지 줄은 `scripts/claude-md-clean.ps1` 이 삭제한다. 삭제하기 전에 `~/.claude/kw-control-tower-backups/` 에
백업을 남기고, 삭제한 줄은 `~/.claude/global-memory/_옮길내용/` 에 저장한다. 세션 점검 훅은 아직 옮기지 않은 삭제 내용이 있으면
클로드에게 전역 메모리에 항목으로 옮기라고 지시한다. 전역 `CLAUDE.md` 를 Edit·Write·MultiEdit 로 고치려는 호출은
`hooks/claude-md-guard.ps1` 이 거부하고 전역 메모리에 저장하라고 안내한다.

**되돌릴 수 없는 일만 거부한다.** 컨트롤 타워의 차단 훅은 모든 PC 에 적용된다. 금융투자협회 홈페이지 접속(`hooks/kofia-guard.ps1`),
파이썬이 없는 PC 의 가짜 `python3` 호출(`hooks/python3-guard.ps1`), 전역 `CLAUDE.md` 수정, KiwoomAX 코드 저장소의 기록 덮어쓰기·삭제
(`hooks/history-guard.py`)를 거부하거나 안전한 형태로 고쳐 실행한다. 거부 문구는 무엇을 거부했는지와 대신 쓸 방법만 적는다.

**기능 코드는 회사 GitHub 에 남는다.** 도구를 만드는 직원이 새 기능을 시작하면 `starting-feature-repo` 가 작업 폴더를 기능 코드
저장소로 등록하고, 기능 단위가 끝나면 `saving-work` 가 묻지 않고 commit 한다. GitHub 에 올리는 일은 바뀐 내용을 검토 화면으로 보여
드리고 직원이 확인한 뒤에만 한다. `kw-build` 의 기능 저장 훅은 기능 코드 저장소와 공유 대시보드에서만 일을 하고, 그 밖의 폴더에서는
아무것도 출력하지 않고 끝난다. 저장 흐름 가드(`hooks/save_guard.py`)는 저장 전용 코드 저장소에 직접 올리는 명령을 거부하고
저장 흐름으로 안내한다.

## 세션 시작이 느려지지 않게 한 것

이것이 컨트롤 타워에서 가장 우선하는 제약이다. 세션 시작이 느려지면 점검이 아무리 유용해도 사용자가 플러그인을
비활성화하게 된다. 지킬 조건은 5가지다.

| 무엇 | 값 |
|---|---|
| 모든 세션에서 실행되는 훅 | 세션 점검 훅 1개뿐이다. 새 세션에서만 끝날 때까지 기다리고, 리쥼·클리어·컴팩트·포크에서는 백그라운드로 실행된다. `kw-build` 의 기능 저장 훅은 기능 코드 저장소와 공유 대시보드에서만 일을 한다 |
| 외부 프로그램 | 최신 commit 확인에 쓰는 `curl.exe`(2026-09-25 승인)와 `git ls-remote`(2026-12-14 승인). `claude`도 `python`도 호출하지 않는다 |
| 네트워크 | 제한 시간 2초인 `curl.exe` 요청 1개와, 동시에 실행해 모두 합쳐 5초까지 기다리는 `git ls-remote`. 훅 자체의 실행 시간에서 뺀다 |
| 읽는 것 | 설정 파일과 상태 파일과 사내 지침 복사본, 레지스트리 값 2개 |
| 훅 자체의 실행 시간 | 200밀리초를 넘으면 그 값을 기록한다. 검사는 이것을 실패가 아니라 사용자에게 확인할 사항으로 보고한다 |

훅은 `pwsh`(pwsh 7)로 등록한다. 설치기는 pwsh 7을 설치하지 못하면 아무것도 설치하지 않고 종료하므로 7이 없는 PC에는 이 훅도 없다.

## 새 사내 플러그인을 추가하려면

먼저 3개 층 중 어디에 속하는지 정한다. 기존 플러그인의 맡는 일에 들어가면 그 플러그인에 스킬을 추가하고, 새 플러그인은
층의 의존 방향(위층이 아래층을 씀)을 지킬 때만 만든다.

**이 코드 저장소 안에 둔다.** `plugins/이름/` 아래에 플러그인을 놓고 2곳에 한 줄씩 추가한다.

```jsonc
// .claude-plugin/marketplace.json (무엇을 제공하는가). description 은 plugin.json 의 description 과 같게 적는다
{ "name": "kw-infra", "source": "./plugins/kw-infra", "version": "<다른 플러그인과 같은 버전>", "description": "…" }

// plugins/kw-control-tower/manifest.json (각 PC가 그것을 갖춰야 하는가)
"required": [ "kw-infra@kiwoom-ax" ]
```

마켓플레이스는 이미 등록되어 있으므로 `marketplaces`는 수정하지 않는다. 출처가 이 코드 저장소 안의 경로라
마켓플레이스를 내려받을 때 파일이 함께 오고, 설치할 때 네트워크를 쓰지 않는다. 그리고 위 플러그인·스킬 표에 한 줄을 추가한다.

**출처를 `{ "source": "github", "repo": "소유자/저장소" }` 로 적지 마라.** 이 형식만 `https://` 같은 주소 앞부분 없이 적는 형식이라
클로드 코드가 주소를 직접 만든다. 그런데 플러그인을 설치하는 쪽은 SSH 주소를 만들기 때문에, SSH 키가 없는 사내 PC에서는
`Host key verification failed` 오류를 내고 설치가 실패한다. 코드 저장소가 공개인지는 관계없다(2026-09-06 확인).
외부 코드 저장소를 꼭 가리켜야 한다면 `{ "source": "url", "url": "https://…git" }` 처럼 **`https://`로 시작하는 완전한 주소**를 적는다.

이름이 바뀌는 플러그인은 목록의 `retiredPlugins` 에 이전 플러그인 ID 와 대체할 플러그인 ID(`replacedBy`)를 적는다. 동기화는 대체할
플러그인이 모두 설치된 PC 에서만 이전 플러그인을 제거한다.

## 변경을 릴리즈하는 법

**사내 PC는 `release_AX` 브랜치만 받는다.** 평소 작업은 `main` 에 병합하고, `main` 에 병합한 변경은
어느 PC에도 가지 않는다. 버전을 올린 변경을 PR 로 `release_AX` 에 병합할 때(릴리즈) 각 PC가 다음 세션에서 업데이트하고,
사용자가 `/reload-plugins` 를 입력하면 새 버전이 적용된다. 릴리즈는 주 1회 정도로 모아서 한다. 사용자가 업데이트 안내를 자주 받지
않게 하기 위해서다.

**평소 작업.** 브랜치를 `main` 에서 만들고 PR 을 `main` 에 병합한다.

**`main` 을 써 보려면.** 개발자 PC 도 예외 없이 `release_AX` 만 자동으로 업데이트한다(2026-12-11 결정). 마켓플레이스
등록을 `main` 으로 바꾸어도 컨트롤 타워가 다음 세션에 `release_AX` 로 되돌린다. 아직 릴리즈하지 않은 코드는
그 세션에서만 불러와 쓴다: `claude --plugin-dir <코드 저장소>\plugins\<플러그인 이름>`.

**릴리즈.** 기능 변경과 릴리즈를 한 commit 에 섞지 않는다. 팀이 "이번 릴리즈는 여기까지"를 합의하면,
그때까지 `main` 에 병합된 변경을 그대로 릴리즈한다. `release_AX` 는 GitHub 보호 규칙 때문에 PR 로만 바꿀 수 있고
직접 push 는 거부된다(2026-12-22 결정). 그래서 릴리즈 브랜치 하나로 PR 을 두 번 만든다.

1. `main` 에서 `release/<새 버전>` 브랜치를 만들어 `.claude-plugin/marketplace.json` 의 버전만 올리고, 그 PR 을 `main` 에
   병합한다. 이 PR 에서 버전 외에 바뀐 파일이 있으면 릴리즈 PR 이 아니다. 기능 변경은 먼저 따로 병합한다.
   병합한 뒤에도 브랜치를 지우지 않는다.
2. 같은 브랜치로 `release_AX` 에 PR 을 만들어 병합한다. 이 병합이 배포다.

   ```powershell
   git fetch origin
   git diff --stat origin/release_AX...origin/release/<새 버전>   # 이번에 배포할 변경을 확인한다
   gh pr create --base release_AX --head release/<새 버전> --title "release: <새 버전>" --body "main 에 병합된 변경을 배포합니다."
   gh pr merge <PR 번호> --merge                                  # squash 와 rebase 는 쓰지 않는다
   ```

두 번째 PR 의 출발 브랜치로 `main` 을 쓰지 않는다. PR 을 만든 뒤 `main` 에 병합된 변경까지 함께 배포된다.
squash 나 rebase 로 병합하면 `release_AX` 의 기록이 `main` 과 달라져 다음 릴리즈 PR 에서 충돌이 날 수 있다.
`release_AX` 에만 있는 병합 commit 은 내용이 없으므로 릴리즈 뒤 `release_AX` 를 `main` 에 다시 병합하지 않는다.

- 먼저 지금 릴리즈된 버전을 확인한다: `git fetch origin` 뒤
  `git show origin/release_AX:.claude-plugin/marketplace.json`. 새 버전은 이 값보다 높게 적는다.
- 버전은 kw-plugins 전체에 하나다. `.claude-plugin/marketplace.json` 의 플러그인 항목마다 `version` 이
  있고, 모든 항목을 같은 값으로 고친다. 형식은 `MAJOR.MINOR.PATCH`(예: `0.2.0`)다.
- `plugins/*/.claude-plugin/plugin.json` 에는 `version` 을 적지 않는다. 적으면 `marketplace.json` 의 값보다
  앞서 그 플러그인만 다른 버전이 된다.
- 버전을 올리지 않은 변경을 `release_AX` 에 병합하지 않는다. 이미 설치된 PC에는 가지 않지만, 새로 설치하는
  PC는 그 변경을 같은 버전 번호로 받아 PC마다 내용이 달라진다.

**긴급 수정.** 주기를 기다릴 수 없는 수정은 `main` 의 릴리즈하지 않은 변경을 함께 내보내지 않도록 `release_AX` 에서
브랜치를 만든다. 그 브랜치에 수정 commit 과 버전만 올린 commit 을 따로 만들고, PR 로 `release_AX` 에 병합한다.
병합한 뒤 같은 브랜치로 `main` 에도 PR 을 만들어 병합해 두 브랜치의 내용을 맞춘다.

**되돌리기.** 버전을 낮추지 않는다. 이전 내용을 다시 넣고 버전을 올려 새로 릴리즈한다. 이미 릴리즈한
번호를 다른 내용으로 다시 쓰지 않는다.

**왜 이렇게 하는지**는 `docs/superpowers/specs/2026-12-08-version-release-design.md` 에 있다.

## 이 코드 저장소에 있는 것

| 경로 | 무엇 |
|---|---|
| `.claude-plugin/marketplace.json` | 마켓플레이스 `kiwoom-ax` 정의. 플러그인 항목의 설명은 각 `plugin.json` 의 설명과 같다 |
| `plugins/kw-control-tower/manifest.json` | **목록.** 필수·권장 플러그인과 폐기할 플러그인을 적는다 |
| `plugins/kw-control-tower/scripts/sync.ps1` | PC를 목록에 맞게 고치는 동기화 스크립트. 세션 점검 훅과 설치기가 호출한다 |
| `plugins/kw-control-tower/scripts/plugin-updates.ps1` | 업데이트할 다른 마켓플레이스를 고르는 함수 |
| `plugins/kw-control-tower/hooks/` | 세션 점검 훅, 도커 인증서 안내, 차단 훅(금융투자협회, 가짜 `python3`, 전역 `CLAUDE.md`, git 기록 보호) |
| `plugins/kw-control-tower/templates/claude-md-ko.md` | 사내 지침 원본. 동기화가 각 PC 의 `~/.claude/kw-ax/` 로 복사한다 |
| `plugins/kw-office/skills/` | 문서 형식 스킬 6개와 업무 엑셀 스킬 3개 |
| `plugins/kw-data/skills/` | 사내 데이터 스킬 3개 |
| `plugins/kw-data/lib/gateway.py` | DBGateway 주소·접근 키·사내 인증서 처리를 한 곳에서 정하는 공통 코드 |
| `plugins/kw-build/skills/` | 도구 만들기 스킬 7개 |
| `plugins/kw-build/hooks/` | 기능 저장 훅, 세션 끝 훅, 저장 흐름 가드 |
| `plugins/kw-build/scripts/` | 작업 폴더 등록·저장·업로드 검토 화면 스크립트 |
| `plugins/kw-doc-formats/` 등 이전 플러그인 5개 | 전환 기간에만 두는 이전 구조. 고치지 않는다 |
| `tests/run_all.ps1` | 모든 검사를 차례로 실행하고 결과를 모은다 |
| `tests/test_repo.ps1` | 저장소 전체 검사(문서와 구성 일치, 규칙 중복, 복사본 일치, 문서 표현) |
| `tests/test_control_tower.ps1`, `tests/test_office.ps1`, `tests/test_data.ps1`, `tests/test_build.ps1` | 플러그인별 검사. 보조 검사는 `tests/<플러그인>/` 아래에 둔다 |
| `tests/test_plugin_updates.ps1` | 다른 마켓플레이스의 업데이트를 가짜 PC에서 실행해 확인하는 검사 |
| `tests/test_real_claude.ps1` | 실제 클로드 코드로 플러그인을 불러와 확인하는 검사. 승인을 받고 `-Run` 으로만 실행한다 |
| `docs/style-guide.md` | 문서, 주석, 화면 문구의 용어와 표현 기준 |
| `docs/superpowers/specs/` | 설계 문서. 왜 그렇게 만들었는지 |
| `docs/archive/2026-12-before-rebuild/` | 2026-12-16 재건축 이전의 계획·검토 기록 |

## 손으로 고칠 때 지킬 것

**PowerShell 파일에 BOM을 붙이지 않는다.** pwsh 7은 BOM 없이도 UTF-8로 읽는다. BOM이 없으면 5.1로 실행했을 때
한국어가 조용히 깨지는 대신 문법 오류로 중단되어, 잘못 호출했다는 사실이 그 줄에서 드러난다.

**마크다운을 읽는 코드에는 `-Encoding UTF8`을 적는다.** 마크다운에는 BOM이 없어서 이것을 빼면 한국어가 깨진 채로 비교된다.

**`powershell.exe`를 호출하지 않는다.** 훅도 동기화도 `pwsh`로만 실행된다.

**고친 뒤에는 전체 검사를 실행한다.** 실제 클로드 코드와 레지스트리를 쓰는 항목은 기본 실행에서 빠진다.

```powershell
pwsh -NoProfile -ExecutionPolicy Bypass -File tests\run_all.ps1
```
