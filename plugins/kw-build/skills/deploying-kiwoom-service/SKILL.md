---
name: deploying-kiwoom-service
description: Use when a KiwoomAX or KiwoomAM repo has to be deployed through the shared Jenkins CI/CD pipeline on the new AX server and lacks a Dockerfile, docker-compose.yml, kiwoom-deploy.yml (KiwoomAX) or Jenkinsfile (KiwoomAM), when someone asks which port a new service should use (the answer is a gateway path, not a port), or when a service's deploy, gateway path, secrets or scheduled jobs must be requested from the AX team. Triggers on 배포 붙여줘·CI/CD 태워줘·젠킨스 붙이기·파이프라인 연결·Jenkinsfile 만들어줘·kiwoom-deploy.yml 만들어줘·docker compose 만들어줘·포트 뭐 쓰지·게이트웨이 등록·새 서비스 배포.
---

# deploying-kiwoom-service

repo 하나를 공용 Jenkins 파이프라인에 태운다. **파이프라인 로직은 한 줄도 만들지 않는다** — `jenkins-shared-lib` 의
`kiwoomDeploy` 가 이미 갖고 있고, 공용 라이브러리 등록·자격증명·조직 폴더 잡도 서버에 구축돼 있다. `main` 에
배포 설정 파일(KiwoomAX 는 `kiwoom-deploy.yml`, KiwoomAM 은 `Jenkinsfile`)을 올리면 잠시 뒤 잡이 저절로 생긴다. KiwoomAX 저장소는 담당자가 새 AX 서버의 Jenkins(`https://115.71.30.60/jenkins/`, 사내 PC 에서 GitHub
로그인)에서 직접 빌드하고, 게이트웨이 경로 등록만 AX 팀에 요청한다. KiwoomAM 저장소는 빌드도 AX 팀에 요청한다.

| 만든다 | 무엇 |
|---|---|
| `Dockerfile` | 저장소에 없을 때만 만든다 |
| `docker-compose.yml` | 서비스 정의. 호스트 포트는 열지 않는다 |
| `docker-compose.jenkins.yml` | Jenkins(DooD) 전용 덮어쓰기. 바인드 마운트가 없으면 만들지 않는다 |
| `kiwoom-deploy.yml` | KiwoomAX 저장소. 배포 값 몇 줄. `Jenkinsfile` 은 만들지 않는다 |
| `Jenkinsfile` | KiwoomAM 저장소. `kiwoomDeploy(...)` 호출 몇 줄 |

## 절대 규칙

- **환경을 대신 확인해 주지 않는다.** 이 스킬은 담당자 PC 에서 실행된다. 0단계를 건너뛰고 "아마 될 것" 으로 넘어가지 않는다.
- **다른 사람의 저장소를 읽지 않는다.** 담당자는 자기 저장소 권한만 있다. 사내 인증서도 다른 저장소에서 가져오지 않고
  0단계의 번들을 쓴다.
- **도커가 없는 것을 기본으로 둔다.** 검증은 Jenkins 가 하는 것이 정상 경로다. 도커 설치를 요구하지 않는다.
- **호스트 포트를 고르지 않는다. 서버 밖에서 여는 길은 게이트웨이 경로 등록 하나다.** 새 AX 서버는 배포할 때 모든
  서비스의 호스트 포트를 삭제하고 서버 입구를 게이트웨이 하나로 둔다. 그래서 compose 에 `ports:` 를 두지 않고, 컨테이너
  포트는 화면(nginx) `80`·백엔드 `8000` 으로 둔다. 화면이든 API 든 사용자 PC 에서 호출해야 하면 「AX 팀에 요청하기」의
  게이트웨이 등록으로 `/<접두어>/` 경로를 받는다.
- **`container_name` 을 적고 빌드하는 서비스마다 healthcheck 를 둔다.** 파이프라인은 healthcheck 로 배포 성공을
  판정하고, 실패하면 직전 버전으로 되돌린다. healthcheck 가 없는 서비스는 검증 없이 통과하므로 고장 난 배포가
  그대로 남고, 빌드하는 서비스 어디에도 없으면 배포 자체가 실패로 끝난다. 예약 작업용 대기 서비스만 예외로 healthcheck 를
  끈다([compose-and-env.md](compose-and-env.md) 「예약 작업 서비스」).
- **빌드하는 서비스에는 `image:` 를 적지 않는다.** 파이프라인이 `<서버 레지스트리>/<저장소>/<서비스>:<커밋>` 이름을
  붙여 서버 레지스트리에 올리고, 되돌릴 때 그 커밋 태그를 쓴다. 적어도 덮어쓴다. 공개 이미지를 받아 쓰는
  서비스(`rabbitmq` 같은 것)만 `image:` 를 둔다.
- **`main` 에 올린다.** 조직 폴더가 `main` 만 발견한다.
- **push 가 거부되면 새 저장소를 만들어 우회하지 않는다.** 권한 오류(403)면 멈추고, 담당자에게 저장소 관리자에게
  쓰기 권한을 요청하라고 알린다. 같은 코드의 저장소가 둘이 되면 두 Jenkins 잡이 같은 컨테이너를 서로 삭제한다.
- **KiwoomAM 의 Jenkinsfile 에 파이프라인 로직을 복제하지 않는다.** stage 가 필요하면 그것은 shared-lib 에 넣을 변경이다.
- **`.env` 와 `certs/` 를 커밋하지 않는다.** 파이프라인이 자격증명에서 빌드마다 복원한다.
- **비밀을 이미지에 넣지 않는다.** `.env`·`kiwoom.pem`·서비스 계정 JSON 을 `COPY` 하지 않는다. 키 종류별 통로는
  [secrets.md](secrets.md) 에 있다.
- **값이 든 파일(`.env`·`.env.local` 같은 것)을 열지 않는다.** 열면 비밀 값이 대화 기록에 남는다.
- **담당자의 답을 기다리는 곳은 셋뿐이다.** 1단계에서 remote 가 없어 저장소를 정할 때(github-repo.md 가 정한
  질문), 3단계에서 compose 를 쓰기 전, 6단계에서 스케줄을 찾았을 때다. 컨테이너 포트와 Dockerfile 은 묻지 않고 정한 뒤 알린다.

## 절차

### 0. 사전 점검

```powershell
docker version --format '{{.Server.Version}}'
```

도커 유무를 출력한다. 도커가 없거나 꺼져 있으면 오류가 나는데, 진행을 멈출 오류가 아니다.

**4단계의 빠른 길을 쓸 수 있는지 여기서 정해 알린다.** 도커가 있고, `kw_install` 설치기가 사용자 환경변수
`SSL_CERT_FILE` 에 경로를 적어 둔 사내 인증서 번들이 있을 때만이다. 둘 중 하나라도 없으면 검증은 Jenkins 하나뿐이라고
알리고 뒤에서 말을 바꾸지 않는다.

```powershell
$bundle = [Environment]::GetEnvironmentVariable('SSL_CERT_FILE', 'User'); $bundle; if ($bundle) { Test-Path $bundle }
```

### 1. 조사

**가장 먼저 이 폴더가 어느 GitHub 저장소인지 정한다.**

```powershell
git remote get-url origin
```

주소가 나오면 그 저장소에 push 한다 — 새 저장소를 만들지 않는다. 주소가 없거나 `.git` 이 없으면
[github-repo.md](github-repo.md) 대로 조직에 같은 코드의 저장소가 있는지 찾아 붙이거나 새로 만든다. 저장소가
정해지기 전에는 아래로 넘어가지 않는다.

**이미 배포된 서비스인지 먼저 본다.** compose 에 적힌 `container_name` 을 찾는다.

```powershell
Get-ChildItem -Recurse -File -Filter '*compose*.y*ml' | Where-Object FullName -notmatch '[\\/]node_modules[\\/]' |
    Select-String '^\s*container_name:\s*(\S+)' | ForEach-Object { $_.Matches[0].Groups[1].Value }
```

이름이 나오고 담당자가 이미 서버에서 쓰고 있는 서비스라고 하면 이미 실행 중인 서비스다. 3단계에서 compose-and-env.md 의
「이미 실행 중인 서비스를 이어받을 때」를 따른다.

그다음 저장소에서 일곱을 확인해 담당자에게 보여 준다.

| 확인할 것 | 어디서 | 쓰는 곳 |
|---|---|---|
| Dockerfile 과 컨테이너 내부 포트 | `EXPOSE`·`CMD` | `healthcheck.test` 주소의 포트. 2단계에서 정한다 |
| 헬스 엔드포인트 | 앱 라우터(`/`·`/health`) | `healthcheck.test` |
| 소속 조직 | GitHub remote | `envCredIds` 의 조직 자격증명(KiwoomAX 는 `env-ax`, KiwoomAM 은 `env-am`) |
| 런타임에 읽는 호스트 파일 | 코드가 여는 절대경로 | Jenkins 덮어쓰기 |
| `COPY` 하는 경로가 `.gitignore` 에 있는가 | `.gitignore` 와 `COPY` 대조 | 있으면 Jenkins 빌드가 거기서 중단된다. 3단계에서 멀티스테이지로 바꾼다 |
| 바인드 마운트가 각각 무엇인가 | `volumes:` 한 줄씩 | 설정·코드·자료마다 처리가 다르다 |
| Dockerfile 이 비밀을 넣거나 TLS 검증을 끄는가 | `COPY` 의 `.env`·`*.pem`·키 JSON, `sslVerify false`·URL 에 박힌 토큰 | 3단계에서 secrets.md 대로 고친다 |

**Dockerfile 이 없으면** `package.json`·`pyproject.toml`·`requirements.txt`·`go.mod` 로 스택을 보고 **묻지 않고
만든다.** `EXPOSE` 와 `CMD` 를 반드시 적는다. 스택을 알아볼 수 없으면 멈추고 알린다. 빌드는 어차피 Jenkins 가
하므로 틀린 짐작은 4단계에서 드러난다.

### 2. 컨테이너 포트 — 호스트 포트는 정하지 않는다

**컨테이너 포트는 화면(nginx) `80`, 백엔드 `8000` 으로 둔다.** 새로 만드는 Dockerfile 은 이 값으로 `EXPOSE`·`CMD` 를
쓴다. 이미 있는 앱이 다른 포트로 듣고 있으면 앱을 고치지 않고 그 포트를 healthcheck 에 적는다. 같은 compose 안의 서비스끼리는
`http://<서비스 이름>:<컨테이너 포트>` 로 호출한다. 새 AX 서버는 배포할 때 컨테이너 이름을 바꾸므로, 다른 저장소의 `container_name` 을
주소에 적지 않는다.

**`ports:` 는 쓰지 않는다.** 이미 있는 compose 에 `ports:` 가 있으면 3단계에서 삭제한다. 새 AX 서버 배포는 어차피 이 설정을
비우므로, 남겨 두면 포트로 열린다는 오해만 남는다.

### 3. 파일 작성

**compose 를 쓰기 전에 한 번 멈추고 담당자에게 아래를 확인받는다.** 대시보드도 사용자 PC 에서 호출할 API 도 아니면 마지막 항목은 묻지 않는다.

- 코드가 읽는 키 목록과 그중 어느 것이 비밀인지
- 값이 든 파일이 무엇인지 — 파일 이름만 보고 열지 않는다
- 대시보드(`dashboard-template` 으로 만든 저장소 — `src/frontend/src/shell/` 이 있다)이거나 사용자 PC 에서 호출할 API 면 주소 접두어 — 영문 소문자 한 단어. 운영 대시보드는 포트가 아니라 게이트웨이의
  `/<접두어>/` 경로로 열린다. `auth`·`assets`·`images`·`fonts`·`api`·`data` 는 쓰지 못한다

답을 받으면 차례로 한다.

1. 비밀 키가 있으면 「AX 팀에 요청하기」대로 환경변수 등록을 안내한다. 키 파일(서비스 계정 JSON 같은 것)이 있으면
   안내하기 전에 [secrets.md](secrets.md) 의 base64 명령으로 `.env` 에 `<이름>_B64` 줄을 먼저 만든다.
2. [compose-and-env.md](compose-and-env.md) 와 [secrets.md](secrets.md) 를 끝까지 읽고 `docker-compose.yml` 과,
   필요하면 덮어쓰기 파일과 Dockerfile 수정을 쓴다.
3. [jenkinsfile.md](jenkinsfile.md) 대로 KiwoomAX 는 `kiwoom-deploy.yml` 을, KiwoomAM 은 `Jenkinsfile` 을 쓴다.
   대시보드면 화면 서비스를 `gatewayServices` 에 적고, compose 의 화면 서비스 `build` 에 `args: { BASE_PATH: /<접두어>/ }` 를 적는다.
   화면 코드가 이 접두어로 요청하게 하는 규칙은 `building-kiwoom-dashboard` 스킬의 「핵심: 화면 안의 주소」에 있다.
   대시보드면 두 가지를 더 확인한다.
   - 화면 Dockerfile 이 `ARG BASE_PATH` 를 받아 빌드에 `--base` 로 전달하는지 본다(템플릿 `src/frontend/Dockerfile` 형식).
     받지 않으면 인자가 효과 없이 지나가 화면이 빈 페이지가 된다.
   - push 전에 `src/frontend` 에서 `npm test` 를 실행한다. 헬스 검사는 접두어 없이 호출하므로 4단계가 `Finished: SUCCESS`
     여도 화면 주소 오류는 드러나지 않는다.
4. `.gitignore` 에 `.env` 와 `/certs/` 를 넣는다. `/` 를 빼면 `docker/certs/` 같은 다른 폴더까지 가려진다.

### 4. 검증 — 실행해 보지 않고 됐다고 하지 않는다

**0단계에서 빠른 길을 쓸 수 있다고 정했으면** 먼저 [local-verify.md](local-verify.md) 대로 이 PC 에서 빌드와 헬스
검사를 한다. 그다음 기본 길로 간다.

**기본 길은 Jenkins 다.** 담당자는 push 하고 새 AX 서버의 Jenkins 에서 직접 빌드한다. 이 길에서는 push 가 검증보다
먼저 온다.

1. `main` 에 push 한다.
2. 새 AX 서버의 Jenkins 에 GitHub 으로 로그인해 `Kiwoom-AX1` » `Services` » `<저장소>` » `main` 잡을 열고 「지금 빌드」를
   누른다. `Services` 는 KiwoomAX 저장소의 배포 잡이 모이는 조직 폴더다. 잡은 배포 설정 파일을
   올리고 잠시 뒤에 생긴다. 보이지 않으면 GitHub 저장소 쓰기 권한이 있는지 본다.
   권한은 잠시 뒤 Jenkins 에 옮겨진다. **처음 배포하는 저장소는 AX 팀이 새 AX 서버 Jenkins 의 조회 대상에 저장소를
   추가해야 잡이 생긴다.** 첫 push 전에 「AX 팀에 요청하기」의 배포 요청으로 저장소 등록을 요청한다. KiwoomAM 저장소는 이 단계 대신 「AX 팀에 요청하기」의 배포 요청으로 빌드를 요청한다.
3. **빌드의 콘솔 출력 끝을 읽는다.** `Finished: SUCCESS` 가 아니면 실패한 줄을 [jenkins-logs.md](jenkins-logs.md) 에서
   찾아 고치고, 다시 push 한 뒤 다시 빌드한다.
4. 게이트웨이 경로(대시보드, 사용자 PC 에서 부를 API)가 필요하면 빌드가 성공한 뒤 「AX 팀에 요청하기」의 배포 요청을
   안내한다.

처음 올리는 서비스는 실패해도 다른 사람의 서비스를 내리지 않는다. 이미 실행 중인 서비스는 「이미 실행 중인 서비스를 이어받을 때」를
마친 뒤에 빌드한다.

### 5. 알리기

**서버 밖에서 여는 서비스는 게이트웨이 경로로 열린다.** 게이트웨이가 `/<접두어>/` 로 받아 컨테이너로 전달한다.
경로 등록과 접근 권한(누가 보는지)은 빌드가 성공한 뒤 보내는 배포 요청으로 AX 팀이 처리한다. 등록 전에는 열리지
않는다. 등록 완료 답변을 받으면 새 AX 서버의 `/<접두어>/` 를 열어 화면과 데이터가 뜨는지 확인한 다음 완료로 알린다.
이 주소는 사내망에서만 열린다. 외부망 PC 이면 열어 보지 않고, 담당자에게 사내망 PC 에서 열어 확인하라고 안내한 뒤 확인 결과를 받아 완료로 알린다.

**임시 서버에서 운영하던 대시보드를 이어받으면** 배포 요청에 기존 주소를 함께 적는다. AX 팀이 기존 권한을 새 경로로
옮기고, 기존 주소로 온 사람을 새 주소로 보낸다.

**push 한 변경은 그날 자정 정기 빌드가 배포한다고 알린다.** 바로 반영하려면 push 한 뒤 Jenkins 에서 직접 빌드한다.
KiwoomAM 저장소는 같은 문의에 빌드를 다시 요청한다.

### 6. 스케줄 — 배포를 마친 뒤에

**5단계를 마칠 때까지 스케줄을 꺼내지 않는다.** 앞에서 흔적을 보았어도 3단계 질문에 끼워 묻지 않는다.

| 흔적 | 요청 종류 |
|---|---|
| compose 에서 배포 설정이 띄우지 않는 서비스 — `services`(기본값 `backend`)에 없는 것 | 컨테이너 실행형 |
| `vercel.json` 의 `crons`, 스케줄러가 호출하는 `/api/cron/…` 같은 라우트 | 주소 호출형 |

**찾은 것이 없으면 「스케줄로 실행되는 작업이 없다」고만 알리고 끝낸다.** 있으면 서버에서 실행할지, 실행 주기와 예상
실행 시간을 담당자에게 묻는다. Vercel 같은 다른 곳에서도 실행되고 있으면 어느 쪽에 둘지 함께 묻는다. 실행하겠다고 한
것마다 「AX 팀에 요청하기」대로 스케줄 등록을 안내한다. 예약 작업은 배포가 띄운 컨테이너 안에서 명령을 실행하므로,
컨테이너 실행형은 먼저 [compose-and-env.md](compose-and-env.md) 의 「예약 작업 서비스」대로 그 서비스를 배포에 넣는다.

## AX 팀에 요청하기

**담당자는 Jenkins 자격증명과 서버를 볼 수 없으므로 등록과 정리는 AX 팀에 요청한다.** 이 스킬과 하위 문서가 AX 팀에
요청·전달·문의하라고 하면 사내 지침의 AX 문의 문단대로 AX 지원 문의 화면으로 안내한다. 하위 문서가 답을
받은 뒤에 진행하라고 한 곳(이미 실행 중인 서비스의 마운트 경로, 4단계의 빌드 결과)이 아니면 안내한 뒤 답변을 기다리지 않고 배포 절차를 이어 간다.

| 요청 | 언제 | 어떻게 |
|---|---|---|
| 환경변수 등록 | 3단계 확인 직후. 비밀 키가 없으면 하지 않는다. 스케줄 주소나 스케줄 작업만 쓰는 키도 이때 함께 올린다. 6단계에서 3단계 때 `.env` 에 없던 키가 새로 생기면 그 키만 남긴 파일로 한 번 더 | 「환경변수(env) 등록」 유형. 등록은 이미 등록된 키에 더해지고 기존 키를 삭제하지 않는다. 파일 키는 [secrets.md](secrets.md) 의 base64 명령으로 `<이름>_B64` 줄을 먼저 만들고, 담당자가 값이 든 `.env` 파일을 양식에 올린다. 값은 문의 글에 적지 않는다. 양식은 올린 파일의 키를 모두 읽고 파일을 다시 올리면 적어 둔 용도를 삭제하므로, 등록하지 않을 키를 삭제한 파일을 먼저 올린 뒤 용도를 적게 한다. 양식의 저장소 이름 칸에는 이 저장소의 GitHub 이름을 적는다. 담당자가 초안을 원하면 키마다 용도도 적어 주고, 스케줄만 쓰는 키에는 「스케줄용」이라고 표시한다 |
| 스케줄 등록 | 6단계에서 실행하겠다고 한 스케줄마다 한 건 | 「제공 인프라」 유형. 안내하기 전에 [ax-requests.md](ax-requests.md) 를 읽는다. 준비할 것과 초안의 제목·내용이 거기 있다. 담당자가 초안을 원하면 그 양식대로 적어 준다 |
| 배포 | KiwoomAX 는 4단계에서 빌드가 성공한 뒤 게이트웨이 경로가 필요할 때만 한 건. KiwoomAM 은 `main` 에 push 한 뒤 한 건, 다시 push 할 때마다 같은 문의에 다시 요청 | 「제공 인프라」 유형. 안내하기 전에 [ax-requests.md](ax-requests.md) 를 읽는다 |
| 게이트웨이 등록 | 대시보드이거나 사용자 PC 에서 호출할 API 면 배포 요청에 함께 적는다 | 「제공 인프라」 유형. 배포 요청과 한 문의로 보낸다. 적을 항목은 [ax-requests.md](ax-requests.md) 에 있다 |
| 그 밖의 등록·정리 | 호스트 폴더 경로 등록, 컨테이너 정리, 마운트 경로 확인처럼 각 절이 요청하라고 할 때 | 「제공 인프라」 유형 |

## 증상으로 찾을 때

배포 뒤에 사용자가 증상을 말하면 [jenkins-logs.md](jenkins-logs.md) 의 「함정」 표에서 찾는다.
