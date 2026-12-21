---
name: building-kiwoom-dashboard
description: Use when working in a Kiwoom 본부 · 팀 dashboard repo made from KiwoomAX/dashboard-template, such as starting a new 본부 dashboard, adding a feature page or sidebar menu entry, filling the alert drawer, adding a backend API, or deciding how far a dashboard page may differ from the designing-kiwoom-frontend default look. Also use when moving an existing dashboard (such as an old dash-kit HTML one) into the template, when moving a feature repo into a 본부 dashboard repo, and when reviewing such a change before it ships. Triggers on 본부 대시보드·대시보드 기능 추가·사이드바 메뉴·알림 서랍·dashboard-template·dash-kit 이전·기능 레포 이전·대시보드에 기능 옮기기·대시보드 규칙.
---

# building-kiwoom-dashboard

본부 · 팀 대시보드는 `KiwoomAX/dashboard-template` repo 를 복제해 만든다. 화면은 구획 3개로 나뉜다.

| 구획 | 누가 그리나 | 규칙 |
|---|---|---|
| 사이드바 | 셸 | 핵심 |
| 상태바(오른쪽 위) | 셸이 기본 모양을 그린다. 페이지가 직접 꾸려도 되지만 필수 구성(틀 · 제목 · 알림 종)을 남긴다 | 필수 구성만 핵심, 나머지 자유 |
| 내용 구획(오른쪽 아래) | 페이지 | 권장 |

## 핵심과 권장

**핵심**은 어기면 셸이 깨지거나 알림 서랍 같은 대시보드 공통 동작이 멈추는 규칙이라 막는다. **권장**은 기본 디자인이고
사람이 다르게 하겠다고 하면 따른다. 권장 규칙을 바꾸겠다는 말이 나오면 선택 도구로 ① 사람이 말한 지침대로 ② 기본
디자인(designing-kiwoom-frontend, 권장) ③ 직접 입력을 고르게 한다. "할 수 없습니다" 라고 말하지 않는다. 핵심 규칙을 바꾸겠다는 말이 나오면
"핵심 규칙입니다. 그래도 바꿀까요?" 라고 묻고, 무엇이 깨지는지 한 줄과 대안을 함께 보인다.

셸은 `src/frontend/src/shell/` 이다. 셸 사용법은 repo 의 코드 주석과 타입과 콘솔 경고가 알려 준다.
이 스킬은 코드가 알려 주지 않는 것만 적는다.

## 핵심: 사이드바와 상태바

- **상태바는 필수 구성만 지키면 페이지가 직접 꾸려도 된다.** 필수 구성은 상태바 틀(`header.topbar`), 화면 제목(`h1`),
  알림 종(`AlertBell`) 셋이다. 알림 종이 모든 화면에서 같은 서랍을 열어야 해서 이 셋만 남긴다. 직접 꾸릴 때는
  `DashboardLayout` 의 `statusBar` 에 요소를 전달하고, 종은 셸이 내보내는 `AlertBell` 을 쓴다. 그 밖의 경로 · 단추 ·
  기준 시각 줄은 자유롭다. 전달하지 않으면 기본 상태바가 나온다.

- **`src/frontend/src/shell/` 과 `index.html` 의 셸 스크립트를 고치지 않는다.** AX 팀은 셸을 고치면 이 폴더를
  통째로 덮어써서 내보내므로, 대시보드에서 고친 내용은 그때 사라진다. 셸에 바꿀 것이 있으면 AX 팀에 요청한다.
- **전역 CSS 에 태그 이름 규칙을 적지 않는다.** `h1 { … }` · `table { … }` · `body { … }` 같은 규칙은 사이드바와
  상태바 모양까지 바꾼다. 모양은 요소마다 Tailwind 클래스로 준다.
- **셸이 쓰는 클래스 이름을 내용 구획 CSS 에 다시 정의하지 않는다.** `.shell` · `.rail` · `.topbar` · `.side` ·
  `.nav-item` · `.content` 같은 이름이다. 겹치면 이름을 바꾼다.

## 핵심: 화면 안의 주소

운영 대시보드는 포트가 아니라 게이트웨이의 경로 `/<접두어>/` 아래에서 열린다(예: 임원실 `https://115.71.30.60/exec/`).
로컬 실행(`npm run dev`)은 접두어가 `/` 라 아래 규칙을 어겨도 동작하고, 운영에서만 실패한다. 접두어가 빠진 `/api/`·`/data/`
요청은 404 이고, 그림과 링크는 로그인 페이지를 받는다. 그래서 그림은 404 없이 깨진 채로 보인다.

- **화면이 자기 서버에 보내는 주소는 `withBase()` 로 감싼다.** `/api/…`·`/data/…` 로 시작하는 주소와 `public/` 의 파일 주소가
  대상이다. `withBase()` 는 셸의 `src/frontend/src/shell/basePath.ts` 에 있다. 예: `fetch(withBase('/api/kpi/summary'))`.
  인자는 `/` 로 시작한다. `withBase('api/x')` 는 `/execapi/x` 가 된다. `/auth/api/me`·`/auth/api/logout` 은 게이트웨이의
  주소라 감싸지 않는다.
- **CSS 의 `url()` 과 `index.html` 의 주소는 빌드가 접두어를 붙이므로 그대로 둔다.** 코드에서 주소를 직접 만들거나 비교하는
  곳은 접두어를 생각해 고친다. `window.open('/…')`, `location.pathname` 비교, CSS 속성 선택자 `[href="/mine"]` 가 그렇다.
  선택자는 `[href$="/mine"]` 처럼 끝부분으로 비교한다.
- **`'/api'` 를 상수로 두고 뒤에 이어 붙이지 않는다.** 감싸지 않은 `/api/`·`/data/` 문자열은 `npm test` 의
  `shell/basePath.test.ts` 가 파일과 줄로 알려 주는데, 이어 붙인 주소와 `fetch('api/x')` 같은 상대 주소, 그림 주소는 찾지
  못한다. 배포는 테스트를 실행하지 않는다.
- **화면 안의 이동은 react-router 의 `<Link>`·`useNavigate` 로 한다.** 라우터가 접두어를 붙인다. `<a href="/…">` 나
  `location.href = '/…'` 로 주소를 직접 적지 않는다.
- 셸에 `basePath.ts` 가 없는 대시보드는 셸이 이전 버전이다. 셸을 고치지 말고 AX 팀에 셸 업데이트를 요청한다.
  **셸만 새 버전으로 바꿔서는 동작하지 않는다.** `src/frontend/src/main.tsx` 의 라우터 `basename` 과 `src/frontend/Dockerfile` 의
  `ARG BASE_PATH`·`--base` 도 템플릿 버전과 같아야 한다. 두 파일은 대시보드에서 고쳤을 수 있으니 템플릿과 다른 줄을 먼저 확인한다.
  Dockerfile 이 인자를 받지 않으면 화면이 빈 페이지가 되고, `basename` 이 없으면 「없는 주소」 페이지가 뜬다. 둘 다 `npm test` 로는
  드러나지 않는다.

## 사이드바 카테고리와 상태바 경로

메뉴는 카테고리 › 기능 › 하위 기능 세 단계까지 둘 수 있고, 세 단계 모두 필수가 아니다. 낱개 기능만 둬도 되고,
카테고리만 써도 되고, 하위 기능은 필요한 기능에만 쓴다. 상태바 경로는 화면이 속한 단계만큼 붙는다.

| 화면의 위치 | 상태바 경로 |
|---|---|
| 낱개 기능 | `본부 › 화면 이름` |
| 카테고리 안의 기능 | `본부 › 카테고리 › 화면 이름` |
| 하위 기능 | `본부 › 카테고리 › 기능 › 화면 이름` (카테고리가 없으면 카테고리 단계는 빠진다) |

사이드바와 상태바에서 카테고리나 기능 이름을 누르면 그 안에서 처음 열리는 화면으로 간다. 하위 기능을 가진 기능은
자기 화면이 없고 하위 기능이 화면이다. 열리는 화면이 없으면 누르지 못하는 이름표로만 보인다.
하위 기능은 기능 폴더의 `menu.ts` 에 `parent` 로 적는다. 같은 카테고리 안에서 `parent` 가 같은 기능끼리 그 이름의 기능
아래에 하위 기능으로 묶인다. 대표 기능(`path: '/'`)은 `parent` 를 적어도 낱개로 둔다.

`parent` 와 `marker` 는 `shell/` 이 아니라 `src/frontend/src/feature-menu.ts` 가 읽는다. 이미 만든 대시보드는 `shell/` 만
새 버전으로 바꿔서는 두 칸이 동작하지 않고, `menu.ts` 에 적으면 타입 오류가 난다. `feature-menu.ts` 도 템플릿의 새 버전으로
바꿔야 한다. 이 파일은 셸 파일이 아니라 대시보드에서 고쳤을 수 있으므로, 바꾸기 전에 템플릿과 다른 줄이 있는지 확인한다.

## 새 대시보드 시작

**repo 를 만들기 전에 이미 있는지 찾는다.** 담당자 PC 의 폴더를 먼저 보고, 없으면 조직을 본다. 찾지 않고
만들면 같은 본부의 대시보드가 2개가 된다. 그러면 조직 폴더가 같은 `Jenkinsfile` 로 Jenkins 잡을 2개 만들고,
두 잡이 같은 이름의 컨테이너를 서로 삭제한다.

1. **폴더 확인.** 담당자에게 이 본부의 대시보드를 만들던 폴더가 PC 에 있는지 묻는다. 있으면 그 폴더로 옮겨
   거기서 이어서 작업한다. 새로 받지 않는다. 그 폴더에 무엇이 있는지에 따라 갈 곳이 다르다.

   | 폴더에 있는 것 | 어디로 간다 |
   |---|---|
   | `src/frontend/src/shell/` 이 있다 | 템플릿으로 만든 대시보드다. 「조직 이름 적기」로 간다 |
   | `src/frontend/src/shell/` 이 없다 | 이전 대시보드다. 「이미 만든 대시보드를 옮길 때」로 간다 |

   폴더가 없다고 하면 「조직 repo 찾기」로 간다.

2. **조직 repo 찾기.** 조직의 repo 이름을 받아 이 본부의 대시보드가 있는지 본다. 대소문자와 `-`·`_` 차이는 무시한다.
   `Executive_dashboard` 와 `executive-dashboard` 는 같은 후보다.

   ```powershell
   gh repo list KiwoomAX --limit 1000 --json name,url,pushedAt
   ```

   `gh` 가 로그인 오류를 내면 멈추고 담당자에게 `gh auth login` 을 직접 실행하라고 알린다. **목록을 보지 못한
   채로 새 repo 를 만들지 않는다.**

3. **찾은 repo 확인.** 찾은 repo 가 있으면 주소와 마지막 push 시각을 보여 주고 「이 본부의 대시보드가
   맞습니까」라고 묻는다. 맞다고 하면 받아서 그 폴더에서 이어서 작업한다. 받은 폴더에 `src/frontend/src/shell/`
   이 있으면 「조직 이름 적기」로 가고, 없으면 이전 대시보드이므로 「이미 만든 대시보드를 옮길 때」로 간다.

   ```powershell
   gh repo clone KiwoomAX/<찾은 이름>
   ```

   **운영 중인 대시보드가 목록에 없으면 받지 못한다.** 이 본부 대시보드가 `https://115.71.30.60/<접두어>/` 로 이미 열리는데
   `gh repo list` 에 보이지 않으면 담당자에게 볼 권한이 없는 것이다. 「GitHub 코드 저장소는 있으나 볼 권한이 없다」고 알리고
   AX 팀에 권한을 요청하라고 한 뒤 멈춘다. 새로 만들지 않는다.

   **담당자가 모른다고 하면 만들지 않고 멈춘다.** 이 본부의 대시보드를 전에 만든 사람에게 GitHub 코드 저장소 주소를
   물어보라고 알린다. 확신 없이 만들면 둘이 된다.

   없으면 아래로 간다. 이름을 `<본부 영문 이름>-dashboard` 로 제안해 확인받은 뒤 만들고 바로 받는다. 이름은
   소문자와 하이픈으로 짓는다. **이름을 혼자 정하지 않는다.**

   ```powershell
   gh repo create KiwoomAX/<본부 영문 이름>-dashboard --template KiwoomAX/dashboard-template --private --clone
   ```

4. **조직 이름 적기.** `src/frontend/src/dashboard.config.ts` 의 `org` 를 조직도에 적힌 이름 그대로 적는다. 이름이 「본부」로 끝나면
   사이드바 무리 이름이 「본부 기능」이 되고, 「팀」으로 끝나면 「팀 기능」이 된다.
5. **다른 본부 목록.** `others` 에는 실제로 화면이 있는 다른 본부 대시보드만 적는다. 비어 있으면 본부 전환 목록을 달지 않는다.
6. **로컬에서 실행.** 백엔드와 화면을 실행하고 `http://localhost:3000` 을 연다. 백엔드가 8000번에서 답하고,
   화면 쪽이 `/api` 로 시작하는 요청을 그리로 전달한다. PowerShell 창을 2개 열어 아래 블록 2개를 하나씩 실행한다.
   설치는 처음 한 번만 하면 되고, 그다음부터는 첫 블록의 마지막 줄과 `cd src/frontend; npm run dev` 만 실행한다.

   ```powershell
   python -m venv .venv
   .venv\Scripts\python -m pip install fastapi "uvicorn[standard]"
   .venv\Scripts\python -m uvicorn src.backend.main:app --reload
   ```

   ```powershell
   cd src/frontend; npm install; npm run dev
   ```

   설치할 목록은 `pyproject.toml` 의 `dependencies` 에 적혀 있다. 그 목록이 늘면 늘어난 것도 함께 설치한다.
7. **서버 배포.** 서버 배포는 `deploying-kiwoom-service` 스킬로 한다. 대시보드는 게이트웨이의 `/<접두어>/` 로 열고, 빌드와 경로 등록은 그 스킬의 배포 요청으로 AX 팀에 맡긴다.
   접두어(영문 소문자 한 단어)를 담당자와 정해 compose 의 화면 서비스 `build.args.BASE_PATH` 에 `/<접두어>/` 로 적고,
   배포 설정의 `gatewayServices` 에 화면 서비스를 적는다. 게이트웨이 경로 등록과 접근 권한은 AX 팀에 요청한다(「사람이 지키는 것」).
   `auth`·`assets`·`images`·`fonts`·`api`·`data` 는 접두어로 쓰지 못하고, 이미 쓰는 접두어는 AX 팀에 확인한다.
   compose 로 실행한 화면은 접두어가 붙어 게이트웨이 없이 열리지 않으므로, 로컬 화면 확인은 6단계의 `npm run dev` 로 한다.
   **이미 포트로 운영 중인 대시보드는 `BASE_PATH` 변경을 AX 팀의 게이트웨이 전환과 같은 날 반영한다.** 먼저 배포하면
   게이트웨이 경로가 열릴 때까지 기존 주소가 빈 화면이 된다.

## 기능 붙이기

기능 하나는 기능 폴더 두 곳이다. 템플릿이 두 폴더를 찾아 사이드바 메뉴와 백엔드 라우터를 저절로 붙이므로
`routes.tsx` 와 `main.py` 는 고치지 않는다.

1. 화면은 `src/frontend/src/features/<기능 이름>/` 에 둔다. 페이지 컴포넌트의 내용을 `DashboardLayout` 으로 감싸고,
   상태바에 보일 값은 이 컴포넌트의 props 로만 전달한다(아래 「상태바 값」). 화면 컴포넌트에서 `fetch` 를 직접
   호출하지 않는다. 데이터 호출은 같은 기능 폴더의 별도 파일에 두고(주소는 `withBase('/api/<기능 이름>/…')`, 위 「핵심: 화면 안의 주소」),
   화면은 값과 상태를 props 로 받는다. 그래야
   디자인을 바꿔도 데이터 호출 코드는 그대로다.
2. 같은 폴더의 `menu.ts` 에 메뉴 항목을 적는다. `name` 은 메뉴 이름, `page` 는 페이지 컴포넌트, `cat` 은 카테고리,
   `path` 는 주소다. `path` 를 비우면 `/<기능 이름>` 이 된다. `parent` 는 하위 기능이 될 때 묶을 기능 이름이다. `marker` 는 사이드바 이름 오른쪽에 붙일 숫자나
   짧은 글자다. 적었을 때만 붙고, 숫자는 처리할 건이 쌓인 메뉴에만 붙인다. "New" 같은 글자는 그대로 쓴다. 메뉴 순서를 정하는 칸은 없다. 템플릿의 `buildMenu`
   가 순서를 정한다. `manualMenu` 의 낱개 항목이 적은 순서대로 먼저 오고, 카테고리 없는 기능이 폴더 이름순으로
   그 뒤에 온다. 카테고리 있는 기능은 같은 이름의 카테고리 안에 폴더 이름순으로 들어가고, 새 카테고리는 맨 뒤에
   붙는다.
3. **대표 기능 하나는 `path: '/'` 로 둔다.** 그 기능이 대시보드의 첫 화면이 되고, 카테고리 없는 기능 중 맨 앞에
   온다. 첫 화면 기능에는 카테고리를 두지 않는다. 카테고리에 들면 사이드바 맨 앞에 오지 않는다.
4. **화면이 아직 없는 기능은 메뉴에 둘지 사람에게 묻는다.** 두겠다고 답하면 `menu.ts` 를 만든다. 답하지 않았거나
   두지 않겠다고 답하면 화면이 생길 때 `menu.ts` 를 만든다. 잠긴 메뉴(`locked: true`)는 `menu.ts` 에 쓸 수 없고
   `manualMenu` 에만 적는다. 화면이 있는데 권한이 없는 기능에만 쓴다. 툴팁이 「접근 권한이 없습니다」라서 화면이
   없는 기능에 쓰면 뜻이 틀린다.
5. 기능 이름은 한글 13자 안쪽을 권장한다. 넘으면 2줄로 접혀 그 줄만 키가 커진다.
6. 백엔드 API 는 `src/backend/features/<기능 이름>/router.py` 에 FastAPI `APIRouter` 를 `router` 라는 이름으로 둔다.
   그러면 `/api/<기능 이름>` 아래에 붙는다. 기능 폴더 이름은 영문 소문자와 하이픈으로 짓고(`kpi` → `/api/kpi`),
   알림 서랍은 `/api/alerts` 를 쓴다. nginx 가 `/api/` 로 시작하는 요청만 백엔드로 전달한다. 다른 서버의 키나
   토큰이 필요한 호출은 브라우저에서 하지 않고 백엔드가 한다.
7. 기능 시험은 `src/backend/features/<기능 이름>/tests/` 에 둔다. 기능 폴더 이름에 하이픈이 들 수 있어 import
   문을 쓸 수 없으므로 `importlib.import_module("src.backend.features.<기능 이름>.<모듈>")` 로 들여온다.
8. 기능 폴더가 없는 메뉴 항목만 `routes.tsx` 의 `manualMenu` 에 직접 적는다.

## 상태바 값

| 값 | 언제 주나 |
|---|---|
| `title` | 늘 준다. 메뉴 이름과 같게 둔다 |
| `asof` | 데이터를 받은 뒤, 그 데이터가 언제 기준인지(배치가 만든 시각 등)를 문구로 준다(「2026.08.26 08:40 기준 데이터」). 요소마다 기준 시각이 달라 한 시각으로 말할 수 없으면 `"-"` 를 주고, 각 요소(카드 머리 등)에 자기 시각을 적는다. 시각이 뜻이 없는 화면은 주지 않는다 |
| `cycle` | 갱신 주기 문구(「매일 자정 자동 갱신」). 기준 시각 앞 시계의 툴팁이 된다 |
| `refresh` | **하루 안에 값이 바뀌는 화면에만** 새로고침 함수를 준다. 하루 한 번 갱신되는 화면에 달면 눌러도 값이 그대로라 고장으로 읽힌다 |
| `actions` | 화면 고유 단추. 이름과 lucide 아이콘과 실행할 함수만 전달한다. 모양은 셸이 정한다 |

## 알림 서랍

알림은 대시보드 전체 기능이다. 모든 페이지의 종이 같은 서랍을 연다. 서랍 안의 내용은
`src/frontend/src/alerts.tsx` 한 곳에 적고, 종의 건수 배지는 그 파일에서 `useAlertCount(건수)` 로 알린다.
페이지마다 알림을 따로 만들지 않는다. 서랍 안에도 `designing-kiwoom-frontend` 의 색과 글자 크기를 쓴다.
서랍의 기본 글자는 13px 다.

## 사람이 지키는 것

- 권한 설정과 게이트웨이 경로(`/<접두어>/`) 등록은 배포하기 전에 AX 팀에 요청한다. 누가 어느 대시보드와 기능을 보는지는 AX 팀이 정한다.
- 메뉴에 붙인 기능마다 설명 문서를 repo 의 `docs/` 에 둔다. 형식은 PDF 나 Word 이고 PDF 를 권장한다. 파일
  이름은 API 와 같은 기능 이름으로 짓는다(`/api/kpi` → `docs/kpi.pdf`). 화면 목적 · 데이터 출처와 갱신 주기 ·
  지표 정의(계산식) · 문의처를 적는다. 화면을 고치면 문서도 고친다.
- 설명 문서는 사람이 쓴다. 에이전트는 데이터 출처나 문의처를 지어내지 않고, 문서가 없으면 없다고 알린다.

## 권장: 내용 구획

내용 구획의 색 · 글자 크기 · 아이콘 · 배치 · 쓰지 않는 장식과 목업 만드는 법은 이 플러그인의
`designing-kiwoom-frontend` 스킬이 정한다. 그 스킬을 언제 읽는지는 사내 지침의 사내 웹 화면 문단을 따른다.

- 대시보드에서는 그 기본 디자인을 따르기를 권장한다. 바꾸고 싶다는 말이 나오면 이 문서 앞쪽 「핵심과 권장」 방식으로 선택지를 보이고 사람이 정하게 한다.
- **새로 만드는 화면**에 적용한다. 이미 만든 대시보드에서 옮겨 온 화면은 이전 모양대로 두고 옮기는 동안
  고치지 않는다. 이전 화면이 왼쪽 정렬이었으면 `DashboardLayout` 에 `contentAlign="left"` 를 전달해 이전 위치를 유지한다.
- 셸이 내용 구획의 폭을 정하고, 제안값으로 중앙에 둔다. 정렬은 페이지마다 자유롭게 정하고 사람에게 이유를
  확인하지 않는다. 구획 위치는 `DashboardLayout` 에 `contentAlign="left"` 나 `"right"` 를 전달해 바꾼다.
- 목업은 그 스킬의 대시보드 목업 템플릿으로 만들거나, 이 repo 를 실행해 보인다. 사이드바와 상태바를 HTML 로
  손수 그리지 않는다.

## 기능 레포를 대시보드로 옮길 때

개발자가 따로 만든 기능 레포(최상위에 `.kiwoom-feature` 표식이 있는 레포)를 본부 대시보드에 붙이려 하면, 또는 그 기능으로 대시보드를 처음
만들려 하면 [adopting-feature-repo.md](adopting-feature-repo.md) 를 끝까지 읽고 옮긴다. 기능 레포 하나를 한 번
옮기고, 옮긴 뒤에는 대시보드 쪽 코드가 기준이 되며 기능 레포는 정리한다.

그 절차가 실행하는 이 스킬의 스크립트는 아래 경로로 실행한다. [adopting-feature-repo.md](adopting-feature-repo.md) 는 이 경로의 스킬 폴더를 `<스킬 폴더>` 로 줄여 적고 인자만 보인다. 스크립트는 JSON 하나를 내고, PowerShell 에서는 명령마다 앞에 `[Console]::OutputEncoding = [Text.Encoding]::UTF8;` 을 붙인다.

```powershell
python "${CLAUDE_SKILL_DIR}/scripts/resume_state.py" <인자>
python "${CLAUDE_SKILL_DIR}/scripts/check_central.py" <인자>
python "${CLAUDE_SKILL_DIR}/scripts/check_feature.py" <인자>
python "${CLAUDE_SKILL_DIR}/scripts/import_feature.py" <인자>
python "${CLAUDE_SKILL_DIR}/scripts/cleanup_check.py" <인자>
```

## 이미 만든 대시보드를 옮길 때

[migrating-existing-dashboard.md](migrating-existing-dashboard.md) 를 끝까지 읽고 옮긴다. 이전 값을 템플릿의 어디로
옮기는지와, 옮기다 끊기는 연결을 어떻게 잇는지가 그 파일에 있다.

옮길 때는 이전 대시보드가 이 스킬의 권장 규칙보다 앞선다. 기능 이름과 카테고리와 화면 안의 모양은 이전 것 그대로
옮기고, 규칙과 상충하면 고치지 말고 사람에게 묻는다. 승인은 2번 받는다. 옮기기 시작하기 전에 주요 변경점을
목업으로 보여 주고 한 번, 옮기기가 끝난 뒤 공용 디자인을 적용할지 실제 화면 2개로 보여 주고 한 번이다.
화면을 두고 물을 때는 `designing-kiwoom-frontend` 의 「화면을 두고 물을 때」를 따른다.

## 내보내기 전 확인

브라우저 확인은 「새 대시보드 시작」의 「로컬에서 실행」대로 실행한 뒤 `http://localhost:3000` 에서 한다. 이 PC 에서 3000번을 다른
프로그램이 쓰고 있으면 화면 쪽이 3001번으로 올라가므로 콘솔에 출력된 주소를 그대로 연다.
확인이 끝나면 사람이 볼 수 있게 그 주소를 브라우저로 열어 주고, 낮과 밤을 모두 보였는지 함께 적는다.

- [ ] `src/frontend` 에서 `npm test`(타입 검사와 테스트)가 통과한다. 화면 코드의 `/api/`·`/data/` 주소가 모두 `withBase()` 를 거친다는 검사(`shell/basePath.test.ts`)도 여기 포함된다
- [ ] 브라우저 개발자 도구의 Console 탭에 `[shell]` 경고와 오류가 없다
- [ ] `git diff --stat -- src/frontend/src/shell src/frontend/index.html` 이 비어 있다
- [ ] 낮과 밤에서 모두 보인다. 사이드바를 편 채 알림 서랍을 연 상태에서도 내용 구획이 깨지지 않는다
- [ ] 새로 만든 화면의 글자 크기가 `designing-kiwoom-frontend` 크기 표 안의 값이고, 색은 토큰 이름이다. 공용 디자인 적용을 승인받지 않았다면 옮겨 온 화면은 이전 모양 그대로다
- [ ] 새로 만든 화면에 `designing-kiwoom-frontend` 「쓰지 않는 장식」 의 장식이 없다. 사람이 요청한 장식은 예외다
- [ ] 화면이 없는 기능은 사람이 두겠다고 답한 것만 `menu.ts` 가 있고, 대표 기능 하나의 `menu.ts` 가 `path: '/'` 다
- [ ] `docs/` 에 새 기능의 설명 문서가 있다. 없으면 사람에게 알린다
