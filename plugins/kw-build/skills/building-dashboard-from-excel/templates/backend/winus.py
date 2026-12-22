"""등록 쿼리를 번호로 한 번 호출한다. 실패해도 다시 호출하지 않는다.

DBGateway 주소·접근 키·사내 인증서는 같은 폴더의 gateway.py 가 정한다. gateway.py 는 데이터 스킬과 같은 원본의 복사본이라 고치지 않는다.
"""
import httpx

import gateway

TIMEOUT = 60
# 접근 키가 없을 때 gateway.access_key 가 내는 오류. 메시지는 발급 화면 주소가 든 안내라 화면에 그대로 보인다.
MissingKeyError = gateway.MissingKeyError


class WinusStopped(RuntimeError):
    """쿼리가 끝나지 않았다(시간 초과 · 혼잡 · 응답 이상). 호출한 쪽은 작업을 멈춘다."""


class WinusRefused(RuntimeError):
    """접근 키가 거절됐다. 다시 올려도 풀리지 않는다."""


def connect(timeout=TIMEOUT):
    """DBGateway 연결. WINUS 조회와 샌드박스 저장이 모두 이 함수로 연결한다.
    인증서 확인 설정은 gateway.py 의 tls_context 가 정하고, 리다이렉트는 따라가지 않는다."""
    return gateway.client(timeout)


def fetch(query_id, args, *, timeout=TIMEOUT, client=None):
    """쿼리 결과의 행 목록. 값은 모두 글자로 보낸다. 접근 키가 없으면 요청하지 않고 MissingKeyError 를 낸다."""
    headers = {"Authorization": f"Bearer {gateway.access_key()}"}
    url = f"{gateway.gateway_url().rstrip('/')}/winus/query/{query_id}"
    own = client is None
    c = client or connect(timeout)
    try:
        r = c.post(url, json={"args": args}, headers=headers)
    except httpx.HTTPError as e:
        raise WinusStopped(f"쿼리 {query_id}: 연결 오류") from e
    finally:
        if own:
            c.close()
    if r.status_code in (401, 403):
        raise WinusRefused(f"쿼리 {query_id}: 권한 없음")
    if r.status_code != 200:
        raise WinusStopped(f"쿼리 {query_id}: 응답 {r.status_code}")
    body = r.json()
    if body.get("truncated"):
        raise WinusStopped(f"쿼리 {query_id}: 결과가 잘렸습니다")
    return body["rows"]
