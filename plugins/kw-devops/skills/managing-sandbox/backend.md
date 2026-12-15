# 서비스 백엔드에서 샌드박스 호출하기

대시보드 같은 서비스의 백엔드가 샌드박스 테이블을 읽고 쓰는 코드의 규칙과 예시다.

```
[서비스 백엔드] --화면을 쓰는 사람의 로그인 토큰 + /sandbox/*--> [DBGateway] --그 사람의 본부 권한으로 실행--> [kw_sandbox 본부 스키마]
```

## 먼저 알릴 점

서비스 백엔드는 **화면을 쓰는 사람의 로그인 토큰**으로 샌드박스를 호출한다. 클로드는 코드를 쓰기 전에 다음을 개발자에게 알린다.
- 접근 키는 각자 자기 PC 에서 자기 이름으로 부를 때만 쓰고, 서버에는 넣지 않는다. 서버에 개발자의 키를 넣으면 누가 화면을 쓰든 개발자 권한으로 처리되고 작업 기록에도 개발자로 남으며, 키를 다시 발급하거나 개발자가 부서를 옮기면 서비스가 멈춘다.
- 로그인 토큰은 사내 화면 앞의 Kiwoom-Gateway 가 그 화면의 `/api/` 요청에 `X-Auth-Access-Token` 헤더로 전달한다. 백엔드는 이 값을 `Authorization: Bearer` 로 실어 DBGateway 에 보낸다.
- 대시보드 화면의 Kiwoom-Gateway 설정은 처음에 이 헤더를 빈 값으로 전달한다. 토큰이 비어 오면 코드를 고치지 말고, 그 화면의 `/api/` 에 토큰을 전달하는 설정을 AX팀에 요청한다.
- 요청은 그 화면을 쓰는 사람의 권한으로 판정되고, DBGateway 의 작업 기록에도 그 사람으로 남는다. 그 사람에게 스키마를 쓸 역할이 없으면 DBGateway 가 거절한다(`sandbox_schema_not_permitted`). 임원실은 샌드박스를 쓸 수 없다.
- 사람이 누르지 않고 혼자 실행되는 서비스(밤마다 실행되는 집계 등)는 실어 보낼 로그인 토큰이 없다. 그런 서비스는 이 스킬로 만들지 않고 AX팀에 문의한다.

## 코드 규칙

- **서비스에 필요한 테이블과 동작만 여는 함수로 쓴다.** "리테일_월별판매 테이블에 행 덧붙이기"처럼 테이블과 동작이 정해진 함수를 둔다. 받은 요청을 그대로 `/sandbox/*` 로 전달하는 중계 코드는 쓰지 않는다. 그런 코드가 있으면 화면을 쓰는 사람이 화면에 없는 동작(테이블 지우기 등)까지 자기 권한으로 할 수 있다.
- **화면 입력을 테이블 이름이나 `where` 로 그대로 쓰지 않는다.** 화면에서 받은 값은 정해진 컬럼의 값으로만 쓴다.
- **삭제 함수는 꼭 필요할 때만 둔다.** 행을 고쳐야 하면 `upsert` 나 조건이 정해진 `update` 로 쓴다. 한 기간분을 원본에서 다시 받아 통째로 올리려면 `rows/overwrite` 를 쓰되, 범위(`where`)는 함수 안에서 정하고 `"all": true` 는 쓰지 않는다. 보내지 않은 컬럼은 비워지므로 모든 컬럼을 보낸다. 다른 테이블이 외래키로 가리키는 행이 범위에 있으면 DBGateway 가 아무것도 반영하지 않고 거절하므로(`sandbox_overwrite_referenced`), 그런 테이블은 `upsert` 로 고친다. `rows/delete` 의 응답 `cascaded` 에는 함께 삭제된 행이 테이블마다 있다.
- **로그인 토큰은 요청마다 받은 것을 그 요청에만 쓴다.** 저장해 두거나 다른 사람의 요청에 쓰지 않는다. 비어 있으면 DBGateway 를 부르지 않고 끝낸다. 그 화면의 Kiwoom-Gateway 설정이 토큰을 전달하지 않는 것이다.
- **로그인 토큰과 요청 헤더는 서비스의 로그에 남기지 않고, 화면으로 돌려보내지 않는다.** 로그인 토큰은 15분 동안 그 사람으로 DBGateway 를 부를 수 있는 값이다.
- **`write_outcome_unknown`·`sandbox_undecided` 를 받으면 같은 요청을 다시 보내지 않는다.** 반영됐는지 모르는 상태이므로 조회로 확인한다.

## 예시

searching-winus 의 코드 예시처럼 `httpx` 를 쓴다. 서비스의 의존성 파일(`pyproject.toml` 의 `dependencies`)에 `httpx` 를 추가한다.

```python
import os
import ssl

import httpx
from fastapi import APIRouter, Header, HTTPException

# 서버에 배포하면 배포 설정이 QUERY_GATEWAY_URL 을 넣어 준다. 기본값은 PC 에서 개발할 때 쓰는 주소다.
GATEWAY_URL = os.environ.get("QUERY_GATEWAY_URL", "https://192.7.4.221/dbgateway")
# 사내 서버 인증서를 기본 신뢰 목록에 더한다. 값은 searching-winus 의 scripts/fetch_manifest.py 의 AX2_CA 를 옮겨 적는다.
AX2_CA = """<searching-winus 의 scripts/fetch_manifest.py 의 AX2_CA 값>"""
TLS = ssl.create_default_context()
TLS.load_verify_locations(cadata=AX2_CA)

router = APIRouter()

SCHEMA, TABLE = "BS", "리테일_월별판매"


class SandboxRefused(Exception):
    def __init__(self, code: str, detail: str) -> None:
        super().__init__(f"{code}: {detail}")
        self.code = code


def _login_token(x_auth_access_token: str | None) -> str:
    """Kiwoom-Gateway 가 전달한, 화면을 쓰는 사람의 로그인 토큰."""
    if not x_auth_access_token:
        # 사용자가 고칠 수 있는 일이 아니다. 그 화면의 /api/ 에 토큰을 전달하는 Kiwoom-Gateway 설정이 필요하다.
        raise HTTPException(status_code=503, detail="로그인 토큰을 받지 못함: Kiwoom-Gateway 설정 확인 필요")
    return x_auth_access_token


def _post(path: str, body: dict, token: str) -> dict | None:
    """샌드박스 경로 하나를 부른다. 테이블 삭제처럼 응답 본문이 없는 경로(204)는 None 이다."""
    r = httpx.post(f"{GATEWAY_URL}/sandbox/{path}", json=body,
                   headers={"Authorization": f"Bearer {token}"}, timeout=30, verify=TLS)
    if r.is_success:
        return r.json() if r.content else None
    try:
        refusal = r.json()
    except ValueError:
        r.raise_for_status()
        raise
    if refusal.get("code") in ("write_outcome_unknown", "sandbox_undecided"):
        # 반영 여부를 모른다. 다시 보내면 같은 행이 두 번 들어갈 수 있다.
        raise SandboxRefused(refusal["code"], "반영 여부 모름: 다시 보내지 말고 조회로 확인")
    raise SandboxRefused(refusal.get("code", f"http_{r.status_code}"), str(refusal.get("detail")))


def add_monthly_sales(rows: list[dict], token: str) -> int:
    """리테일_월별판매 테이블에 행을 덧붙인다. 이 서비스가 여는 쓰기는 이 함수 하나다."""
    return _post("rows/insert", {"schema": SCHEMA, "table": TABLE, "rows": rows, "mode": "append"}, token)["row_count"]


def monthly_sales(since: str, token: str) -> list[dict]:
    """since(YYYYMM) 이후의 월별 판매. 결과의 소수와 날짜는 문자열이다."""
    page = _post("rows/select", {"schema": SCHEMA, "table": TABLE,
                                 "where": {"기준월": {">=": since}},
                                 "order_by": [{"column": "기준월"}, {"column": "상품코드"}], "limit": 1000}, token)
    return [dict(zip(page["columns"], row)) for row in page["rows"]]


@router.get("/monthly-sales")
def get_monthly_sales(since: str, x_auth_access_token: str | None = Header(default=None)) -> list[dict]:
    """화면이 부르는 경로. 헤더 X-Auth-Access-Token 을 받아 그 사람의 권한으로 조회한다."""
    return monthly_sales(since, _login_token(x_auth_access_token))
```

- `async def` 안에서는 `httpx.AsyncClient(verify=TLS)` 를 쓰고 앱이 끝날 때 닫는다. `verify=TLS` 가 없으면 사내 서버 인증서를 믿지 않아 연결이 실패한다. 동기 호출은 이벤트 루프를 차단한다.
- 결과가 1,000행을 넘으면 응답의 `truncated` 가 참이다. 그때는 `order_by` 를 그대로 두고 `offset` 을 늘려 다음 페이지를 받는다. `order_by` 에는 primary key 컬럼을 끝에 넣어 행의 순서가 하나로 정해지게 한다. 같은 값이 있는 컬럼으로만 정렬하면 페이지 사이에 행이 겹치거나 빠진다.
- 테이블의 컬럼과 primary key 는 `POST /sandbox/table/describe` 로 확인한다.
