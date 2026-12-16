"""kw-build 화면 검사가 실행하는 모든 파이썬에 먼저 실행되는 차단 장치.

tests/test_build.ps1 이 PYTHONPATH 에 이 폴더를 넣으면 파이썬이 시작할 때 이 파일을 먼저 실행한다(sitecustomize).
검사 대상 코드가 이 PC 밖으로 연결하거나(사내 서버·GitHub 등) 사내 공용 폴더(\\\\서버\\…, W:·V: 드라이브)를 열려고 하면
그 시도를 KW_BUILD_NETLOG 파일에 한 줄씩 남기고 오류로 끝낸다. 이 PC 안의 연결(127.0.0.1·::1·localhost)은 허용한다.
화면 실행 도구의 자체 검사가 이 PC 안에서 주소를 계산하기 때문이다.
"""
import builtins
import io
import json
import os
import socket
import sys

LOG = os.environ.get("KW_BUILD_NETLOG")
_ORIGINAL_OPEN = io.open
LOCAL = {"127.0.0.1", "::1", "localhost", "0.0.0.0", ""}


def _note(kind, target):
    if not LOG:
        return
    try:
        with _ORIGINAL_OPEN(LOG, "a", encoding="utf-8") as f:
            f.write(json.dumps({"kind": kind, "target": str(target)[:300], "argv": sys.argv[:3]}, ensure_ascii=False) + "\n")
    except OSError:
        pass


def _host(address):
    if isinstance(address, tuple) and address:
        return str(address[0])
    return str(address)


_connect = socket.socket.connect
_connect_ex = socket.socket.connect_ex
_getaddrinfo = socket.getaddrinfo


def connect(self, address):
    if self.family in (socket.AF_INET, socket.AF_INET6) and _host(address) not in LOCAL:
        _note("socket", address)
        raise OSError("kw-build 검사: 이 PC 밖으로의 연결 차단")
    return _connect(self, address)


def connect_ex(self, address):
    if self.family in (socket.AF_INET, socket.AF_INET6) and _host(address) not in LOCAL:
        _note("socket", address)
        raise OSError("kw-build 검사: 이 PC 밖으로의 연결 차단")
    return _connect_ex(self, address)


def getaddrinfo(host, *args, **kwargs):
    name = host.decode() if isinstance(host, bytes) else ("" if host is None else str(host))
    if name not in LOCAL:
        _note("dns", name)
        raise OSError("kw-build 검사: 이 PC 밖의 이름 조회 차단")
    return _getaddrinfo(host, *args, **kwargs)


socket.socket.connect = connect
socket.socket.connect_ex = connect_ex
socket.getaddrinfo = getaddrinfo


def _shared(path):
    if isinstance(path, int):
        return False
    try:
        p = os.fspath(path)
    except TypeError:
        return False
    if isinstance(p, bytes):
        p = p.decode(errors="replace")
    p = p.replace("/", "\\")
    if p.startswith(("\\\\?\\", "\\\\.\\")):  # 긴 경로·장치 접두어는 이 PC 의 경로다
        p = p[4:]
        if p[:4].upper() == "UNC\\":
            return True
    return p.startswith("\\\\") or p[:2].upper() in ("W:", "V:")


def _guard(fn, kind):
    def wrapper(*args, **kwargs):
        path = args[0] if args else kwargs.get("file", kwargs.get("path"))
        if path is not None and _shared(path):
            _note(kind, path)
            raise OSError(f"kw-build 검사: 공용 폴더 접근 차단 ({path})")
        return fn(*args, **kwargs)
    return wrapper


_open = io.open
builtins.open = io.open = _guard(_open, "shared-folder")
os.listdir = _guard(os.listdir, "shared-folder")
os.scandir = _guard(os.scandir, "shared-folder")
os.stat = _guard(os.stat, "shared-folder")

try:
    import webbrowser

    def _no_browser(url, *a, **k):
        _note("browser", url)
        return False

    webbrowser.open = webbrowser.open_new = webbrowser.open_new_tab = _no_browser
except Exception:  # noqa: BLE001  차단 장치가 검사 대상 실행을 멈추지 않게 한다
    pass
