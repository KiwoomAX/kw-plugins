"""엑셀 템플릿 백엔드(winus.py·store.py)를 가짜 httpx 로 실행해, 만든 연결과 보낸 요청을 JSON 으로 남긴다.

    python probe_backend.py <백엔드 폴더> <winus|store> <결과.json> [--sentinel] [--kwdata-lib <kw-data lib 폴더>]

- httpx 의 Client·post·get·request 를 가짜로 바꾼다. 실제 요청은 나가지 않는다.
- 연결을 만든 자리(호출한 템플릿 파일:줄. gateway.py 복사본 안의 틀은 건너뛴다), 인증서 관련 인자(verify·cert·trust_env·transport·mounts),
  인증서 확인 설정(verify 가 SSLContext 이면 확인 방식·호스트 이름 확인·AX2_CA 신뢰·기본 신뢰 목록 포함 여부)과 리다이렉트 설정을 기록한다.
- --sentinel: 템플릿의 gateway.py 복사본에서 gateway_url()·access_key() 를 표시 값을 돌려주게 바꾼 뒤 winus·store 를 불러,
  템플릿이 주소와 키를 그 두 함수로 얻는지 본다.
- gateway.py 복사본의 client()·tls_context() 를 실행하면 기록한다.
- --kwdata-lib: 같은 환경에서 kw-data 원본 gateway.py 의 gateway_url()·access_key() 결과(또는 오류 문구)와 client() 가 만드는
  연결의 인증서·리다이렉트 설정을 함께 남긴다. AX2_CA 신뢰 여부도 원본의 AX2_CA 값으로 판정한다.
"""
import importlib.util
import json
import os
import ssl
import sys
import traceback

backend, mode, out_path, *rest = sys.argv[1:]
sentinel = "--sentinel" in rest
kwdata_lib = rest[rest.index("--kwdata-lib") + 1] if "--kwdata-lib" in rest else None
backend = os.path.abspath(backend)
sys.path.insert(0, backend)

import httpx  # noqa: E402

KWDATA = None
AX2_DER = None
if kwdata_lib:
    # 원본 gateway.py. 템플릿 복사본(gateway)과 이름이 겹치지 않게 파일에서 바로 불러온다.
    _spec = importlib.util.spec_from_file_location("kwdata_gateway", os.path.join(kwdata_lib, "gateway.py"))
    KWDATA = importlib.util.module_from_spec(_spec)
    _spec.loader.exec_module(KWDATA)
    AX2_DER = ssl.PEM_cert_to_DER_cert(KWDATA.AX2_CA)

CERT_KEYS = ("verify", "cert", "trust_env", "transport", "mounts")
STATE = {"clients": [], "requests": [], "tls_calls": [], "error": None, "kwdata": None}


def site():
    """httpx 를 호출한 검사 대상 코드의 파일:줄. 이 파일의 틀은 건너뛴다."""
    f = sys._getframe(2)
    skip = {os.path.abspath(__file__), os.path.join(backend, "gateway.py"), os.path.abspath(os.path.join(kwdata_lib or "", "gateway.py"))}
    while f and os.path.abspath(f.f_code.co_filename) in skip:
        f = f.f_back
    return f"{os.path.basename(f.f_code.co_filename)}:{f.f_lineno}" if f else "?"


def cert_of(kw):
    out = {}
    for k in CERT_KEYS:
        if k in kw:
            v = kw[k]
            out[k] = v if isinstance(v, (bool, str, type(None))) else type(v).__name__
    return out


def tls_of(kw):
    """인증서 확인과 리다이렉트 설정. httpx 의 기본값은 verify=True(기본 신뢰 목록), follow_redirects=False 다."""
    v = kw.get("verify", True)
    if isinstance(v, ssl.SSLContext):
        ders = v.get_ca_certs(binary_form=True)
        out = {"kind": "context", "verify_mode": v.verify_mode.name, "check_hostname": v.check_hostname,
               "trusts_ax2": AX2_DER in ders if AX2_DER else None,
               "default_store": any(d != AX2_DER for d in ders)}
    elif v is True:
        out = {"kind": "default"}
    elif v is False:
        out = {"kind": "off"}
    else:
        out = {"kind": type(v).__name__}
    out["follow_redirects"] = bool(kw.get("follow_redirects", False))
    return out


class Resp:
    status_code = 200
    headers = {}
    text = "{}"

    def json(self):
        return {"rows": [{"a": "1"}], "truncated": False}

    def raise_for_status(self):
        pass


def join(base, path):
    return str(path) if not base else str(base).rstrip("/") + "/" + str(path).lstrip("/")


class Client:
    def __init__(self, base_url="", **kw):
        self.base, self.kw = base_url, kw
        self.id = len(STATE["clients"])
        STATE["clients"].append({"site": site(), "keys": sorted(["base_url", *kw]) if base_url else sorted(kw), "cert": cert_of(kw),
                                 "tls": tls_of(kw)})

    def __enter__(self):
        return self

    def __exit__(self, *a):
        pass

    def close(self):
        pass

    def request(self, method, path, **kw):
        STATE["requests"].append({"via": f"client{self.id}", "method": method, "url": join(self.base, path),
                                  "headers": {**dict(self.kw.get("headers") or {}), **dict(kw.get("headers") or {})},
                                  "cert": {**self.kw_cert(), **cert_of(kw)}, "tls": tls_of({**self.kw, **kw})})
        return Resp()

    def kw_cert(self):
        return cert_of(self.kw)

    def post(self, path, **kw):
        return self.request("POST", path, **kw)

    def get(self, path, **kw):
        return self.request("GET", path, **kw)


def top(method):
    def call(url, **kw):
        STATE["clients"].append({"site": site(), "keys": sorted(kw), "cert": cert_of(kw), "tls": tls_of(kw)})
        STATE["requests"].append({"via": "top", "method": method, "url": str(url), "headers": dict(kw.get("headers") or {}),
                                  "cert": cert_of(kw), "tls": tls_of(kw)})
        return Resp()
    return call


httpx.Client = Client
httpx.post, httpx.get = top("POST"), top("GET")
httpx.request = lambda method, url, **kw: top(method)(url, **kw)
for name in ("put", "patch", "delete", "stream", "AsyncClient"):
    if hasattr(httpx, name):
        setattr(httpx, name, (lambda n: (lambda *a, **k: (_ for _ in ()).throw(RuntimeError(f"httpx.{n} 사용")))(name)))

try:
    if os.path.exists(os.path.join(backend, "gateway.py")):
        import gateway  # noqa: E402  템플릿의 복사본

        for fn in ("client", "tls_context"):
            if hasattr(gateway, fn):
                real = getattr(gateway, fn)
                setattr(gateway, fn, (lambda n, r: (lambda *a, **k: (STATE["tls_calls"].append(n), r(*a, **k))[1]))(fn, real))
        if sentinel:
            gateway.gateway_url = lambda: "http://sentinel.invalid/gw"
            gateway.access_key = lambda: "sentinel-key"
    if mode == "winus":
        import winus  # noqa: E402
        winus.fetch(7, {"d": "2026-01-02"})
    else:
        import store  # noqa: E402
        store.SandboxClient("tok").post("select", {"x": 1})
except BaseException as e:  # noqa: BLE001
    STATE["error"] = {"type": type(e).__name__, "module": type(e).__module__, "message": str(e),
                      "trace": traceback.format_exc(limit=4)[-800:]}

if KWDATA:
    # 같은 환경에서 원본 gateway.py 가 내는 값
    g = KWDATA
    k = {"url": g.gateway_url()}
    n = len(STATE["clients"])
    try:
        g.client()
        k["client"] = STATE["clients"][n] if len(STATE["clients"]) > n else None
    except Exception as e:  # noqa: BLE001
        k["client_error"] = f"{type(e).__name__}: {e}"
    del STATE["clients"][n:]
    try:
        k["key"] = g.access_key()
    except Exception as e:  # noqa: BLE001
        k["key_error"] = {"type": type(e).__name__, "message": str(e)}
    STATE["kwdata"] = k

with open(out_path, "w", encoding="utf-8") as f:
    json.dump(STATE, f, ensure_ascii=False, indent=1)
