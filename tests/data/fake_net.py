"""kw-data 검사용 가짜 네트워크. 사내 서버(DBGateway 등)에 요청을 보내지 않고, 보내려던 요청을 기록한다.

urllib(https_open·http_open)과 httpx(HTTPTransport.handle_request)를 가짜로 바꿔 주소·메서드·헤더·본문과 인증서 설정을
기록하고, 규칙 파일의 가짜 응답을 돌려준다. 소켓 연결·이름 조회·브라우저 열기·레지스트리 읽기도 막고 기록한다.

사용:
  python fake_net.py --log <기록.json> --rules <응답 규칙.json> --ax2 <AX2_CA.pem> [--probe <다른 인증서.pem>] <모드> ...
모드:
  script <파일> [인자...]                 파이썬 파일을 __main__ 으로 실행
  code <SKILL.md> <호출.json> [import 경로...]   SKILL.md 「## 코드」의 첫 python 블록을 실행한 뒤 호출 하나를 실행
  gateway <lib 폴더> <동작>               gateway.py 의 gateway_url·access_key·client·AX2_CA 를 실행해 결과 기록
"""
import argparse
import io
import json
import os
import re
import runpy
import socket
import ssl
import sys
import traceback

LIBRARY_HEADERS = {"host", "user-agent", "accept", "accept-encoding", "connection", "content-length"}
STATE = {"requests": [], "blocked": [], "browser": [], "outcome": None, "result": None}


def der_of(pem: str) -> bytes:
    return ssl.PEM_cert_to_DER_cert(pem)


def tls_of(ctx) -> dict | None:
    if ctx is None:
        return None
    ders = ctx.get_ca_certs(binary_form=True)
    marks = {OPTIONS.ax2_der, OPTIONS.probe_der}
    return {"verify_mode": ctx.verify_mode.name, "check_hostname": ctx.check_hostname,
            "trusts_ax2": OPTIONS.ax2_der in ders, "trusts_probe": OPTIONS.probe_der in ders,
            "default_store": any(d not in marks for d in ders)}


def body_of(raw) -> object:
    if raw is None or raw == b"":
        return None
    if isinstance(raw, str):
        raw = raw.encode()
    try:
        return json.loads(raw)
    except ValueError:
        return raw.decode("utf-8", "replace")


def pick(method: str, url: str) -> dict:
    """규칙 파일에서 첫 번째로 맞는 규칙의 다음 응답. 규칙의 responses 는 차례로 쓰고 마지막 것을 반복한다."""
    for rule in RULES:
        if re.search(rule.get("url", ""), url) and rule.get("method", method) == method:
            seq = rule["responses"]
            n = rule.setdefault("_used", 0)
            rule["_used"] = n + 1
            return seq[min(n, len(seq) - 1)]
    return {"status": 599, "json": {"kind": "test", "code": "no_rule", "detail": f"규칙 없음: {method} {url}"}}


def record(lib: str, method: str, url: str, headers, raw, ctx) -> dict:
    kept = {k.lower(): v for k, v in headers if k.lower() not in LIBRARY_HEADERS}
    STATE["requests"].append({"lib": lib, "method": method, "url": url, "headers": dict(sorted(kept.items())),
                              "body": body_of(raw), "tls": tls_of(ctx) if url.startswith("https") else None})
    return pick(method, url)


def payload(answer: dict) -> tuple[bytes, dict]:
    headers = dict(answer.get("headers", {}))
    if "json" in answer:
        content = json.dumps(answer["json"], ensure_ascii=False).encode()
        headers.setdefault("Content-Type", "application/json")
    else:
        content = answer.get("text", "").encode()
    return content, headers


# ── urllib ──
import http.client  # noqa: E402
import urllib.request  # noqa: E402


class FakeSock:
    def __init__(self, raw: bytes):
        self.raw = raw

    def makefile(self, *a, **k):
        return io.BytesIO(self.raw)

    def close(self):
        pass


def urllib_open(self, req):
    answer = record("urllib", req.get_method(), req.full_url, req.header_items(), req.data, getattr(self, "_context", None))
    content, headers = payload(answer)
    status = answer["status"]
    lines = [f"HTTP/1.1 {status} {http.client.responses.get(status, 'X')}"]
    lines += [f"{k}: {v}" for k, v in headers.items()]
    lines.append(f"Content-Length: {len(content)}")
    raw = ("\r\n".join(lines) + "\r\n\r\n").encode("latin-1") + content
    r = http.client.HTTPResponse(FakeSock(raw), method=req.get_method())
    r.begin()
    r.url = req.full_url
    r.msg = r.reason
    return r


urllib.request.HTTPSHandler.https_open = urllib_open
urllib.request.HTTPHandler.http_open = urllib_open

# ── httpx ──
try:
    import httpx  # noqa: E402

    def httpx_handle(self, request):
        pool = getattr(self, "_pool", None)
        answer = record("httpx", request.method, str(request.url), request.headers.multi_items(), request.read(),
                        getattr(pool, "_ssl_context", None))
        content, headers = payload(answer)
        return httpx.Response(answer["status"], headers=headers, content=content, request=request)

    httpx.HTTPTransport.handle_request = httpx_handle
except ImportError:
    httpx = None


# ── 실제 연결 차단 ──
def blocked(*a, **k):
    STATE["blocked"].append(repr(a[:2])[:200])
    raise OSError("kw-data 검사: 실제 네트워크 연결 차단")


socket.socket.connect = blocked
socket.socket.connect_ex = blocked
socket.create_connection = blocked
socket.getaddrinfo = blocked

import webbrowser  # noqa: E402


def no_browser(url, *a, **k):
    STATE["browser"].append(url)
    return False


webbrowser.open = no_browser
webbrowser.open_new = no_browser
webbrowser.open_new_tab = no_browser

if sys.platform == "win32":
    import winreg  # noqa: E402

    def no_registry(*a, **k):
        raise OSError("kw-data 검사: 레지스트리 읽기 차단")

    winreg.OpenKey = no_registry
    winreg.OpenKeyEx = no_registry


class SetupError(Exception):
    """검사 대상 파일이나 코드 블록이 없다. 대상 코드의 동작이 아니라 준비 단계의 실패다."""


def code_block(skill_md: str) -> str:
    text = open(skill_md, encoding="utf-8").read()
    section = re.search(r"(?ms)^## 코드\s*$(.*?)(?=^## |\Z)", text)
    if not section:
        raise SetupError(f"「## 코드」 절 없음: {skill_md}")
    block = re.search(r"(?s)```python\n(.*?)```", section.group(1))
    if not block:
        raise SetupError(f"「## 코드」 절에 python 블록 없음: {skill_md}")
    # 이전 코드는 AX2_CA 값을 옮겨 적으라는 자리 표시를 둔다. 그 자리에 실제 값을 넣는다.
    return re.sub(r'"""<[^>"]*AX2_CA[^>"]*>"""', lambda m: '"""' + OPTIONS.ax2_pem + '"""', block.group(1))


def run_code(skill_md: str, call_file: str, paths: list[str]) -> None:
    for p in reversed(paths):
        sys.path.insert(0, p)
    call = json.load(open(call_file, encoding="utf-8"))
    space: dict = {"__name__": "kw_data_code"}
    if not os.path.exists(skill_md):
        raise SetupError(f"파일 없음: {skill_md}")
    exec(compile(code_block(skill_md), skill_md + "#code", "exec"), space)
    if call["fn"] not in space:
        raise SetupError(f"코드 블록에 {call['fn']} 없음")
    fn = space[call["fn"]]
    try:
        result = fn(*call.get("args", []), **call.get("kwargs", {}))
        STATE["result"] = {"keys": sorted(result) if isinstance(result, dict) else None,
                           "count": len(result) if isinstance(result, list) else None}
    except BaseException as e:
        STATE["result"] = {"error": type(e).__name__, "sent": getattr(e, "sent", None),
                           "received": len(getattr(e, "received", []) or [])}
        raise


def run_gateway(lib: str, action: str) -> None:
    sys.path.insert(0, lib)
    import gateway  # noqa: E402
    if action == "url":
        STATE["result"] = {"value": gateway.gateway_url()}
    elif action == "key":
        try:
            STATE["result"] = {"value": gateway.access_key()}
        except Exception as e:
            STATE["result"] = {"error": type(e).__name__, "message": str(e),
                               "is_missing_key_error": isinstance(e, getattr(gateway, "MissingKeyError", ()))}
    elif action == "client":
        c = gateway.client()
        pool = getattr(getattr(c, "_transport", None), "_pool", None)
        STATE["result"] = {"is_httpx_client": httpx is not None and isinstance(c, httpx.Client),
                           "follow_redirects": getattr(c, "follow_redirects", None),
                           "tls": tls_of(getattr(pool, "_ssl_context", None))}
    elif action == "ax2":
        STATE["result"] = {"same_as_b96e54f": gateway.AX2_CA == OPTIONS.ax2_pem}


def main() -> None:
    global OPTIONS, RULES
    p = argparse.ArgumentParser()
    p.add_argument("--log", required=True)
    p.add_argument("--rules", required=True)
    p.add_argument("--ax2", required=True)
    p.add_argument("--probe", required=True)
    p.add_argument("mode")
    p.add_argument("rest", nargs=argparse.REMAINDER)
    OPTIONS = p.parse_args()
    OPTIONS.ax2_pem = open(OPTIONS.ax2, encoding="utf-8").read()
    OPTIONS.ax2_der = der_of(OPTIONS.ax2_pem)
    OPTIONS.probe_der = der_of(open(OPTIONS.probe, encoding="utf-8").read())
    RULES = json.load(open(OPTIONS.rules, encoding="utf-8"))
    code = 0
    try:
        if OPTIONS.mode == "script":
            if not os.path.exists(OPTIONS.rest[0]):
                raise SetupError(f"파일 없음: {OPTIONS.rest[0]}")
            sys.argv = OPTIONS.rest
            runpy.run_path(OPTIONS.rest[0], run_name="__main__")
        elif OPTIONS.mode == "code":
            run_code(OPTIONS.rest[0], OPTIONS.rest[1], OPTIONS.rest[2:])
        elif OPTIONS.mode == "gateway":
            run_gateway(OPTIONS.rest[0], OPTIONS.rest[1])
        else:
            raise SystemExit(f"모르는 모드: {OPTIONS.mode}")
        STATE["outcome"] = "ok"
    except SystemExit as e:
        code = e.code if isinstance(e.code, int) else (0 if e.code is None else 1)
        STATE["outcome"] = "ok" if code == 0 else "stopped"
        if isinstance(e.code, str):
            print(e.code, file=sys.stderr)
    except SetupError as e:
        code = 1
        STATE["outcome"] = "setup_error"
        STATE["setup_error"] = str(e)
    except BaseException as e:
        code = 1
        STATE["outcome"] = "stopped"
        STATE["error"] = f"{type(e).__name__}: {e}"
        traceback.print_exc()
    STATE["exit"] = code
    with open(OPTIONS.log, "w", encoding="utf-8") as f:
        json.dump(STATE, f, ensure_ascii=False, indent=1, sort_keys=True)
    sys.stdout.flush()
    os._exit(code)


if __name__ == "__main__":
    main()
