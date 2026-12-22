"""DBGateway 에 접속할 때 쓰는 주소·접근 키·사내 인증서를 한 곳에서 정한다.

원본은 kw-data 플러그인의 lib/gateway.py 이고, 사용 방법과 이유는 그 플러그인의 reference/gateway.md 에 있다.
복사본은 원본과 같게 유지한다.

표준 라이브러리만 불러온다. httpx 는 client() 를 실행할 때만 불러오므로, httpx 가 없는 PC 에서도 fetch_manifest.py 가 실행된다.
"""
import os
import ssl
import urllib.parse

URL_ENV = "QUERY_GATEWAY_URL"
# PC 에서 쓰는 사내망 주소다. 서버에 배포한 서비스는 배포 설정이 QUERY_GATEWAY_URL 을 넣어 준다.
AX1_HOST = "115.71.30.60"
DEFAULT_URL = f"https://{AX1_HOST}/dbgateway"
KEY_ENV = "KIWOOM_ACCESS_KEY"
# 접근 키 발급 화면.
KEY_PAGE = "https://115.71.30.60/ax/access-key"


class MissingKeyError(Exception):
    """환경 변수에 접근 키가 없다. 메시지는 사용자에게 그대로 전하는 발급 안내다."""


def gateway_url() -> str:
    """DBGateway 주소. 환경 변수 QUERY_GATEWAY_URL 이 있으면 그 값, 없으면 사내망 기본 주소."""
    return os.environ.get(URL_ENV, DEFAULT_URL)


def access_key() -> str:
    """환경 변수 KIWOOM_ACCESS_KEY 의 접근 키. 앞뒤 공백·줄바꿈이 섞이면 헤더가 깨지므로 제거한다. 없으면 MissingKeyError."""
    key = os.environ.get(KEY_ENV, "").strip()
    if not key:
        raise MissingKeyError(f"접근 키 없음: 환경 변수 {KEY_ENV}. 설정했으면 창을 모두 닫고 다시 열기, 아니면 {KEY_PAGE} 에서 발급해 설정")
    return key


def tls_context() -> ssl.SSLContext:
    """DBGateway 주소에 쓸 인증서 확인 설정.

    임시: 사내 SSL 검사 장비가 AX1 서버 인증서를 다시 서명하고 그 발급 인증서를 보내지 않아 PC 에서 확인할 수 없다.
    검사 장비에 AX1 인증서 신뢰 등록이 끝날 때까지 AX1 주소에서만 확인을 끈다. 등록이 끝나면 AX1 분기를 삭제한다.
    """
    context = ssl.create_default_context()
    if urllib.parse.urlsplit(gateway_url()).hostname == AX1_HOST:
        context.check_hostname = False
        context.verify_mode = ssl.CERT_NONE
    return context


def client(timeout: float = 30):
    """tls_context() 로 연결하는 httpx.Client. 리다이렉트는 따라가지 않는다(따라가면 접근 키를 다른 주소로 보낼 수 있다)."""
    import httpx

    return httpx.Client(verify=tls_context(), follow_redirects=False, timeout=timeout)
