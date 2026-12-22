# DBGateway 주소·접근 키·사내 인증서

searching-winus 와 managing-sandbox 는 DBGateway 에 접속할 때 같은 주소·접근 키·사내 인증서를 쓴다. 이 값과 처리 방법은
이 플러그인의 `lib/gateway.py` 한 곳에서 정하고, 두 스킬의 스크립트(`fetch_manifest.py`, `sandbox.py`)와 searching-winus
SKILL.md 「코드」의 요청 코드는 이 파일에서 값을 얻는다. 스킬 문서나 코드에 주소·인증서 값을 따로 적지 않는다.

## gateway.py 가 정하는 값

| 이름 | 내용 |
|---|---|
| `gateway_url()` | DBGateway 주소. 환경 변수 `QUERY_GATEWAY_URL` 이 있으면 그 값, 없으면 사내망 기본 주소 `https://115.71.30.60/dbgateway`(AX1 서버) 다. 서버에 배포한 서비스는 배포 설정이 `QUERY_GATEWAY_URL` 을 넣어 준다 |
| `access_key()` | 환경 변수 `KIWOOM_ACCESS_KEY` 의 접근 키에서 앞뒤 공백·줄바꿈을 제거한 값. 비어 있으면 `MissingKeyError` 오류로 멈추고, 메시지가 발급 화면 주소(`KEY_PAGE`)를 알린다 |
| `client()` | `tls_context()` 로 연결하는 `httpx.Client`. 리다이렉트를 따라가지 않는다. 따라가면 접근 키가 다른 주소로 갈 수 있다 |
| `tls_context()` | `gateway_url()` 주소에 쓸 인증서 확인 설정. AX1 주소에서만 확인을 끄고(임시), 다른 https 주소는 기본 확인을 쓴다. `httpx` 없이 표준 라이브러리로 접속하는 스크립트와 `httpx.AsyncClient(verify=tls_context())` 에 쓴다 |

## AX1 주소에서 인증서 확인을 끄는 이유(임시)

사내 SSL 검사 장비가 AX1 서버 인증서를 다시 서명하고 그 발급 인증서를 보내지 않아 PC 에서 인증서를 확인할 수 없다.
그래서 검사 장비에 AX1 인증서 신뢰 등록이 끝날 때까지 `tls_context()` 가 AX1 주소에서만 인증서 확인을 끈다. 다른 주소의
확인은 끄지 않는다. 등록이 끝나면 `tls_context()` 의 AX1 분기를 삭제해 확인을 켠다.

## 접근 키

접근 키는 `kwam_` 으로 시작하는 개인 키이고, 이 PC 의 환경 변수 `KIWOOM_ACCESS_KEY` 에만 둔다. 요청마다
`Authorization: Bearer <접근 키>` 헤더로 보낸다. 키 원문은 대화·코드·문서·설정 파일에 적지 않는다.
키가 없거나 거절될 때의 발급·등록 순서는 [access-key.md](../skills/searching-winus/access-key.md) 에 있다.

서비스 백엔드가 샌드박스를 호출할 때는 접근 키가 아니라 화면을 쓰는 사람의 로그인 토큰을 보낸다
([backend.md](../skills/managing-sandbox/backend.md)).

## 대화 중 임시 스크립트에서 쓸 때

searching-winus 의 바로 조회 스크립트는 첫머리에서 이 플러그인의 `lib` 폴더를 import 경로에 둔 뒤
`from gateway import ...` 로 불러온다. 경로는 searching-winus SKILL.md 「코드」 블록 아래에 적혀 있다.

## 사용자 코드에 넣을 때

사용자의 코드 저장소(스크립트·서비스·예약 작업)는 이 플러그인 폴더를 import 경로로 쓰지 않는다. 플러그인을 업데이트하면
폴더 위치가 바뀌고, 서버에는 플러그인이 없기 때문이다. 대신 `lib/gateway.py` 를 그 코드 저장소의 코드 옆에 복사하고
`from gateway import ...` 로 불러온다. 복사본에는 주소 기본값과 인증서 확인 설정이 함께 포함되므로, 원본을 고치면
복사본도 새 `gateway.py` 로 교체한다.
