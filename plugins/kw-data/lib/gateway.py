"""DBGateway 에 접속할 때 쓰는 주소·접근 키·사내 인증서를 한 곳에서 정한다.

searching-winus 의 fetch_manifest.py, managing-sandbox 의 sandbox.py, searching-winus SKILL.md 의 요청 코드가 이 파일을 쓴다.
사용 방법과 이유는 ../reference/gateway.md 에 있다.

표준 라이브러리만 불러온다. httpx 는 client() 를 실행할 때만 불러오므로, httpx 가 없는 PC 에서도 fetch_manifest.py 가 실행된다.
"""
import os
import ssl

URL_ENV = "QUERY_GATEWAY_URL"
# PC 에서 쓰는 사내망 주소다. 서버에 배포한 서비스는 배포 설정이 QUERY_GATEWAY_URL 을 넣어 준다.
DEFAULT_URL = "https://192.7.4.221/dbgateway"
KEY_ENV = "KIWOOM_ACCESS_KEY"
# 접근 키 발급 화면.
KEY_PAGE = "https://115.71.30.60/ax/access-key"
# DBGateway 를 받는 AX2 서버의 인증서. 사내 서버가 스스로 발급한 공개 인증서라 PC 가 기본으로 믿지 않으므로,
# 기본 신뢰 목록에 이 인증서를 추가해 https 주소를 확인한다.
# 유효기간은 발급 뒤 1년이다(인증서의 notAfter). 서버 인증서를 갱신하면 이 값도 교체해야 조회가 계속된다.
AX2_CA = """\
-----BEGIN CERTIFICATE-----
MIIDYzCCAkugAwIBAgIUZ/qbjN7nK4EfvlHisekMd+zOnfEwDQYJKoZIhvcNAQEL
BQAwHDEaMBgGA1UEAwwRYWkyLmt3YW0uaW50ZXJuYWwwHhcNMjYxMjA0MDUwMjAw
WhcNMjcxMjA0MDUwMjAwWjAcMRowGAYDVQQDDBFhaTIua3dhbS5pbnRlcm5hbDCC
ASIwDQYJKoZIhvcNAQEBBQADggEPADCCAQoCggEBAPGqS9jzkCbB5rodZicBaQrB
BI29GsKZrHoNZo2rsrE8hUFUpHalPOOKgGnq9F2HPk0p0nV091fDJoyehTVaN0eR
ZPaSNH5knqH4CTKCjqy6NOnh0kzNt+YvhZWBwXdpqeO82wii/klv6Fd5+zDMqYOA
L/Zc2yAVaLtqUTEZhP3vDfYQVZUZ8xI+AWHWxMQ1juQYEm1ANPMVTNSL7Cq5tMV1
660BfqLt/1KcbgHJ4CmNPddRn7KcCdKAXbGDGmJC+dDHxzBUFrXyPo65Zu7drr+r
iddkdwjCBJQmUpMaj3DjR8EVoBRY8p4zBwlo9DEUkW392LBqFO5nnYeNVPq8O60C
AwEAAaOBnDCBmTAdBgNVHQ4EFgQUnt7K1CV0EOaEfszDo4vcxbfF73MwHwYDVR0j
BBgwFoAUnt7K1CV0EOaEfszDo4vcxbfF73MwDwYDVR0TAQH/BAUwAwEB/zBGBgNV
HREEPzA9ghFhaTIua3dhbS5pbnRlcm5hbIIVYWkyLmtpd29vbWFtLmludGVybmFs
ggtheDItZ2F0ZXdheYcEwAcE3TANBgkqhkiG9w0BAQsFAAOCAQEAa1K7ha/fPK0v
DYblhfgE/BxziT6eLpkMo8ITY8gzWRS2HGqvpI5A1c11EpRYyRn6IOJrcK89GvlP
+t9+gHgeouVvTYNMnGj8MK5QYfcUbWcTXqSsrmnFpAT3sYiJHWQfF0mOEgD73N5X
H/GBSOjU69lf8uwf2KITIQ2y9xsC5mSqt6dTEMkUlH6zeHOahVNhLYU8gV+Ewfck
9KxVF1cEQYsLM3AYRuNN6Pvfj6zHlTcTrVgHsIMENlQSUkNjbwmwIWlSocDCN5PB
26qGMGmUl29YxPOJvS7F+3u+RGASj7/sPRZJTZO9kj5GBfuTeEQTBW2PrlBvdVhV
QZ37VLoseg==
-----END CERTIFICATE-----
"""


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
    """기본 신뢰 목록에 AX2_CA 를 추가한 인증서 확인 설정."""
    context = ssl.create_default_context()
    context.load_verify_locations(cadata=AX2_CA)
    return context


def client(timeout: float = 30):
    """AX2_CA 를 신뢰하는 httpx.Client. 리다이렉트는 따라가지 않는다(따라가면 접근 키를 다른 주소로 보낼 수 있다)."""
    import httpx

    return httpx.Client(verify=tls_context(), follow_redirects=False, timeout=timeout)
