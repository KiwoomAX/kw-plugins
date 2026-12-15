"""DBGateway 의 매니페스트에서 쿼리 후보를 찾거나 고른 쿼리의 상세를 표준 출력에 낸다.

조건 없이 실행하면 접근 키와 매니페스트의 최신 여부를 확인하고 사용법을 낸다. --table·--screen·--text·--arg 로 후보를
찾고, --detail 은 SQL 을 뺀 상세, --query 는 SQL 을 포함한 상세, --names 는 모든 쿼리의 id 와 이름을 낸다. --count·--days·
--dates·--months 로 넣을 값의 개수를 주면 쿼리마다 요청 횟수를 계산하고, 조건을 지정할 수 없거나 50회를 넘는 쿼리를 뺀다.

요청마다 환경 변수 KIWOOM_ACCESS_KEY 의 접근 키를 함께 보낸다. 키가 없거나 DBGateway 가 키를 거절하면
접근 키 화면을 알리고(Windows 에서는 브라우저로 열고) 멈춘다. 저장된 매니페스트로 넘어가지 않는다.
다만 Windows 레지스트리(HKCU\\Environment)에는 키가 있는데 이 프로그램의 환경 변수에 없거나 이전 키가 남았으면,
발급 화면 대신 창을 모두 닫고 다시 열라고 안내하고 멈춘다. 레지스트리 값은 확인에만 쓰고 요청에는 쓰지 않는다.

매니페스트는 SQL 까지 ~/.claude/cache/searching-winus/manifest.db 에 받은 키의 확인값과 함께 저장한다. DBGateway 는
사람마다 허용된 쿼리만 매니페스트에 포함하므로, 다른 키로 받은 것은 쓰지 않는다. 실행할 때마다 저장된 ETag 를 보내 최신인지
묻고, 바뀌었으면 전체를 교체한다. 받지 못하면 저장된 것을 쓰되 경고한다. 저장된 것이 없으면 멈춘다. DBGateway 는 ETag 를
최대 30분 보관하므로 방금 등록하거나 고친 쿼리는 --refresh 로 다시 받는다.

표준 라이브러리만 쓴다. 사내 SDK 는 비공개 저장소에 있어 사용자 PC 에서 설치하지 못한다.
"""
import argparse
import contextlib
import hashlib
import http.client
import json
import os
import sqlite3
import ssl
import sys
import tempfile
import time
import urllib.error
import urllib.parse
import urllib.request
import webbrowser
from collections import Counter
from dataclasses import dataclass, field
from pathlib import Path

GATEWAY = os.environ.get("QUERY_GATEWAY_URL", "https://192.7.4.221/dbgateway")
# DBGateway 를 받는 AX2 서버의 인증서. 사내 서버가 스스로 발급한 공개 인증서라 PC 가 기본으로 믿지 않으므로,
# 기본 신뢰 목록에 이 인증서를 추가해 https 주소를 확인한다. 코드 예시(SKILL.md)도 같은 값을 쓴다.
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
KEY_ENV = "KIWOOM_ACCESS_KEY"
KEY_PAGE = "https://115.71.30.60/ax/access-key"
# 발급 · 등록 순서. managing-sandbox 도 이 종료 문구를 쓰므로 어느 스킬의 문서인지 경로로 알린다.
KEY_STEPS = Path(__file__).resolve().parent.parent / "access-key.md"
# 모든 쿼리의 상세를 한 번에 주는 전체 매니페스트다(Kiwoom-DBgateway ADR-0083).
MANIFEST_PATH = "/winus/manifest"
SQL_OK = "정상"
# 한 요청사항에서 쿼리 하나를 부를 수 있는 횟수. 넘으면 잘못 고른 쿼리로 보고 후보에서 뺀다.
MAX_REQUESTS = 50
# 후보 묶음 하나에서 한 번에 내는 쿼리 수와, 후보 줄에 내는 설명의 글자 수.
PAGE, DESCRIPTION = 20, 120
DAY, MONTH = "yyyymmdd", "yyyymm"
# 쿼리마다 다른 이름으로 등록된 코드 형식. 같은 종목코드가 어떤 쿼리에는 short_code, 어떤 쿼리에는 code 다.
CODES = {"code", "short_code", "isin", "account_code"}
# 다른 OS 에서 그래픽 브라우저가 없으면 webbrowser 가 터미널 브라우저(lynx 등)를 앞에서 실행해 명령이 멈출 수 있다.
OPEN_BROWSER = sys.platform == "win32"


class SameHostRedirect(urllib.request.HTTPRedirectHandler):
    """같은 호스트 안의 리다이렉트만 따라간다. urllib 는 따라갈 때 Authorization 헤더까지 새 주소로 보내므로, 다른 호스트나
    https 에서 http 로 내려가는 주소면 따라가지 않고 그 3xx 를 오류로 남긴다."""

    def redirect_request(self, req, fp, code, msg, headers, newurl):
        old, new = urllib.parse.urlsplit(req.full_url), urllib.parse.urlsplit(newurl)
        if new.hostname != old.hostname or (old.scheme == "https" and new.scheme != "https"):
            return None
        return super().redirect_request(req, fp, code, msg, headers, newurl)


TLS = ssl.create_default_context()
TLS.load_verify_locations(cadata=AX2_CA)
OPENER = urllib.request.build_opener(urllib.request.HTTPSHandler(context=TLS), SameHostRedirect)
CONFIG_DIR = Path(os.environ.get("CLAUDE_CONFIG_DIR") or Path.home() / ".claude")
DB = CONFIG_DIR / "cache" / "searching-winus" / "manifest.db"
# 이전 버전이 남긴 복사본. 보이는 대로 지운다.
OLD_FILES = (DB.with_name("manifest_index.json"), DB.with_name("query_index.json"))
# 아래 테이블 구조를 바꾸면 올린다. 다르면 확인값을 보내지 않고 전체를 다시 받아 새 구조로 채운다.
LAYOUT = "1"
LOCK_SECONDS = 10
TABLES = {
    "meta": "name TEXT PRIMARY KEY, value TEXT",
    "query": "query_id INTEGER PRIMARY KEY, query_name TEXT, description TEXT, type TEXT, sql TEXT, raw TEXT",
    "query_table": "query_id INTEGER, table_name TEXT",
    "query_screen": "query_id INTEGER, system TEXT, screen_code TEXT, screen_name TEXT",
    "query_column": "query_id INTEGER, position INTEGER, column_name TEXT",
    "query_argument": "query_id INTEGER, position INTEGER, arg_name TEXT, kind TEXT, format TEXT, note TEXT, max_items INTEGER",
    "query_period": "query_id INTEGER, start_arg TEXT, end_arg TEXT, max_days_between INTEGER",
}
FORMAT_DIFFERS = "매니페스트 형식이 이 스킬과 다름. 플러그인을 업데이트하고, 업데이트해도 같으면 AX팀에 알림"


REOPEN = ("클로드 코드를 실행한 프로그램의 창을 모두 닫고 다시 연 뒤 새 세션에서 같은 요청"
          " (터미널이면 Windows Terminal·PowerShell 창 전부, VS Code·JetBrains·클로드 데스크톱 앱이면 그 프로그램 창 전부)."
          " 접근 키 화면을 연 브라우저는 닫지 않아도 됨")
STILL_SAME = "그래도 같으면 Windows 로그아웃 후 다시 로그인\n- 키를 다시 발급하지 않음"


def key_refused(reason: str) -> SystemExit:
    """접근 키 화면을 알리고(Windows 에서는 브라우저로 열고), 발급·설정 순서를 적은 종료를 돌려준다."""
    opened = OPEN_BROWSER and webbrowser.open(KEY_PAGE)
    page = f"접근 키 화면 {KEY_PAGE} ({'브라우저로 열림' if opened else '브라우저로 열지 못함'})"
    return SystemExit(f"{reason}\n- 조치: {page}에서 키 발급. 클로드가 {KEY_STEPS} 순서대로 환경 변수 {KEY_ENV} 등록\n"
                      f"- 설정 뒤: {REOPEN}\n- 키 원문은 대화에 붙여 넣지 않음")


def not_applied(reason: str, still_same: str = STILL_SAME) -> SystemExit:
    """키는 설정됐는데 이 프로그램에 아직 반영되지 않았을 때의 종료. 재발급이 필요하다고 오해하지 않게 발급 화면을 열지 않는다."""
    return SystemExit(f"{reason}\n- 조치: {REOPEN}\n- 같은 창에서 클로드 코드만 다시 실행하면 반영되지 않음"
                      f"\n- {still_same}")


def registry_key() -> str:
    """Windows 사용자 환경 변수 저장소(HKCU\\Environment)의 접근 키. 없거나 Windows 가 아니면 빈 문자열.

    접근 키 화면의 설정 명령이 저장하는 곳이다. 실행 중인 프로그램의 환경 변수는 시작할 때 부모에게서 복사된 것이라,
    설정 뒤 창을 다시 열지 않으면 이 값과 다르다. 반영 여부를 판단하는 데만 쓰고 요청에는 쓰지 않는다.
    """
    if sys.platform != "win32":
        return ""
    import winreg
    try:
        with winreg.OpenKey(winreg.HKEY_CURRENT_USER, "Environment") as k:
            return str(winreg.QueryValueEx(k, KEY_ENV)[0]).strip()
    except OSError:
        return ""


def access_key() -> str:
    """환경 변수의 접근 키. 없으면 DBGateway 에 묻지 않고, 저장된 매니페스트도 쓰지 않고 멈춘다."""
    key = os.environ.get(KEY_ENV, "").strip()
    if key:
        return key
    if registry_key():
        raise not_applied("접근 키는 설정됨: 이 창에는 아직 반영되지 않음")
    raise key_refused(f"접근 키 없음: 환경 변수 {KEY_ENV}")


def key_tag(key: str) -> str:
    """저장된 매니페스트가 어느 키로 받은 것인지 가리키는 확인값. 키 원문은 남기지 않는다."""
    return hashlib.sha256(key.encode()).hexdigest()[:16]


def refusal_detail(e: urllib.error.HTTPError) -> str:
    body = e.read().decode("utf-8", "replace")
    try:
        return json.loads(body).get("detail") or body
    except ValueError:
        return body


def http_refusal(e: urllib.error.HTTPError, key: str) -> SystemExit | None:
    """401·3xx 응답의 종료. 그 밖의 상태면 None 이라 호출한 쪽이 처리한다. managing-sandbox 도 이 판정을 쓴다."""
    if e.code == 401:
        registry = registry_key()
        # 재발급한 새 키가 레지스트리에 있는데 이 창에는 이전 키가 남은 상태로 본다. 다만 이 창의 키가 레지스트리가 아닌
        # 곳(클로드 코드 설정의 env 등)에서 오면 창을 다시 열어도 같으므로, 그때 재발급으로 빠져나갈 길을 함께 적는다.
        if registry and registry != key:
            return not_applied("새 접근 키가 설정됨: 이 창에는 이전 키가 남아 DBGateway 신원 거절(401)",
                               f"다시 연 뒤에도 같은 거절이면 이 창의 키는 레지스트리가 아닌 곳(클로드 코드 설정의 env 등)에서"
                               f" 오는 것: 접근 키 화면 {KEY_PAGE}에서 재발급해 그곳의 키 교체")
        return key_refused(f"DBGateway 신원 거절(401): {refusal_detail(e)}")
    if 300 <= e.code < 400:
        return SystemExit(f"다른 호스트로의 리다이렉트 거절: {e.headers.get('Location')}"
                          "\n- 접근 키를 그 주소로 보내지 않음\n- 조치: QUERY_GATEWAY_URL 확인")
    return None


class Unreachable(Exception):
    """매니페스트를 받지 못했다. 저장된 매니페스트로 넘어가도 되는 실패다."""


def get_manifest(key: str, etag: str | None) -> tuple[int, object | None, str | None]:
    """전체 매니페스트. 확인값 etag 가 최신이면 (304, None, None), 아니면 (200, 본문, 새 확인값). JSON 이 아닌 본문은 None.

    400·401·다른 호스트로의 리다이렉트는 DBGateway 앞에서 판정이 끝난 응답이라 저장된 매니페스트로 넘어가지 않고 멈춘다.
    """
    headers = {"Authorization": f"Bearer {key}", **({"If-None-Match": etag} if etag else {})}
    try:
        with OPENER.open(urllib.request.Request(GATEWAY + MANIFEST_PATH, headers=headers), timeout=30) as r:
            body, new = r.read(), r.headers.get("ETag")
    except urllib.error.HTTPError as e:
        if e.code == 304:  # http_refusal 은 3xx 를 다른 호스트로의 리다이렉트로 보므로 먼저 본다
            return 304, None, None
        refused = http_refusal(e, key)
        if refused:
            raise refused
        if e.code == 400:
            raise SystemExit(f"DBGateway 거절(400): {refusal_detail(e)}")
        raise Unreachable(f"HTTP {e.code}")
    except (OSError, http.client.HTTPException) as e:
        raise Unreachable(f"{type(e).__name__}: {e}")
    try:
        return 200, json.loads(body), new
    except ValueError:
        return 200, None, new


def is_texts(v: object) -> bool:
    return isinstance(v, list) and all(isinstance(x, str) for x in v)


def is_count(v: object, least: int) -> bool:
    return type(v) is int and v >= least


def is_dicts(v: object, *texts: str) -> bool:
    """texts 의 항목이 모두 문자열인 dict 의 목록."""
    return isinstance(v, list) and all(isinstance(x, dict) and all(isinstance(x.get(k), str) for k in texts) for x in v)


# 빠지거나 형식이 달라도 그 항목만 빼고 쓰는 항목.
OPTIONAL = {
    "periods": lambda v: is_dicts(v, "start", "end") and all(is_count(p.get("max_days_between"), 0) for p in v),
    "screens": lambda v: is_dicts(v, "system", "screen_code", "screen_name"),
    "problems": is_texts,
    "table_query_problems": is_texts,
    "type": lambda v: isinstance(v, str),
    "sql_analysis": lambda v: isinstance(v, str),
}
OPTIONAL_IN_ARGUMENT = {
    "format": lambda v: v is None or isinstance(v, str),
    "note": lambda v: v is None or isinstance(v, str),
    "max_items": lambda v: v is None or is_count(v, 1),
    "blocked_values": lambda v: v is None or is_texts(v),
}


def is_usable(q: object) -> bool:
    """필수 항목이 모두 맞는 쿼리인가."""
    return (isinstance(q, dict) and type(q.get("query_id")) is int and is_texts(q.get("tables"))
            and all(isinstance(q.get(k), str) for k in ("query_name", "description", "sql"))
            and is_dicts(q.get("arguments"), "name", "kind"))


def split_rows(body: object) -> tuple[list[dict], list[str]]:
    """(쓸 수 있는 쿼리, 쓸 수 없는 쿼리의 id). 같은 id 가 두 번 오면 뒤의 것은 쓸 수 없는 쿼리로 본다."""
    queries = body.get("queries") if isinstance(body, dict) else None
    rows, bad, seen = [], [], set()
    for n, q in enumerate(queries if isinstance(queries, list) else [], 1):
        if is_usable(q) and q["query_id"] not in seen:
            seen.add(q["query_id"])
            rows.append(q)
        else:
            bad.append(str(q["query_id"]) if isinstance(q, dict) and "query_id" in q else f"{n}번째")
    return rows, bad


def clean(q: dict) -> tuple[dict, list[str]]:
    """형식이 다른 선택 항목을 뺀 사본과 그 항목 이름. columns 는 유무가 테이블 쿼리를 정하므로 빼지 않고 null 로 바꾼다."""
    q, wrong = dict(q), []
    for name, ok in OPTIONAL.items():
        if name in q and not ok(q[name]):
            del q[name]
            wrong.append(name)
        elif name not in q and name != "table_query_problems":  # 승인 쿼리에는 없는 항목이다
            wrong.append(name)
    if "columns" in q and q["columns"] is not None and not is_texts(q["columns"]):
        q["columns"] = None
        wrong.append("columns")
    arguments = []
    for a in q["arguments"]:
        off = [name for name, ok in OPTIONAL_IN_ARGUMENT.items() if name in a and not ok(a[name])]
        arguments.append({k: v for k, v in a.items() if k not in off})
        wrong += off
    q["arguments"] = arguments
    return q, wrong


def store(con: sqlite3.Connection, rows: list[dict], bad: list[str], etag: str | None, tag: str) -> None:
    """모든 테이블을 다시 만들고 rows 로 채운다. 트랜잭션 하나라 실패하면 이전 내용이 남는다."""
    con.execute("BEGIN IMMEDIATE")
    try:
        for (name,) in con.execute("SELECT name FROM sqlite_master WHERE type = 'table'").fetchall():
            con.execute(f'DROP TABLE "{name}"')
        for name, columns in TABLES.items():
            con.execute(f"CREATE TABLE {name} ({columns})")

        def put(table: str, values: list[tuple]) -> None:
            if values:
                con.executemany(f"INSERT INTO {table} VALUES ({', '.join('?' * len(values[0]))})", values)

        for raw in rows:
            q, _ = clean(raw)
            i = q["query_id"]
            put("query", [(i, q["query_name"], q["description"], q.get("type"), q["sql"], json.dumps(raw, ensure_ascii=False))])
            put("query_table", [(i, name) for name in q["tables"]])
            put("query_screen", [(i, s["system"], s["screen_code"], s["screen_name"]) for s in q.get("screens", [])])
            put("query_column", [(i, n, name) for n, name in enumerate(q.get("columns") or [])])
            put("query_argument", [(i, n, a["name"], a["kind"], a.get("format"), a.get("note"), a.get("max_items"))
                                   for n, a in enumerate(q["arguments"])])
            put("query_period", [(i, p["start"], p["end"], p["max_days_between"]) for p in q.get("periods", [])])
        put("meta", [("etag", etag), ("key_tag", tag), ("layout", LAYOUT), ("checked_at", now()), ("bad", json.dumps(bad, ensure_ascii=False))])
        con.execute("COMMIT")
    except BaseException:
        if con.in_transaction:
            con.execute("ROLLBACK")
        raise


def now() -> str:
    return time.strftime("%Y-%m-%d %H:%M:%S")


def connect() -> sqlite3.Connection:
    DB.parent.mkdir(parents=True, exist_ok=True)
    return sqlite3.connect(DB, timeout=LOCK_SECONDS, isolation_level=None)


def reopen_if_damaged(con: sqlite3.Connection, e: sqlite3.Error) -> sqlite3.Connection | None:
    """손상된 파일이면 지우고 새로 연다. 손상이 아니거나 지우지 못하면 None. con 은 닫는다."""
    if getattr(e, "sqlite_errorname", "").startswith(("SQLITE_NOTADB", "SQLITE_CORRUPT")):
        return replace_damaged(con)
    con.close()
    return None


def replace_damaged(con: sqlite3.Connection) -> sqlite3.Connection | None:
    con.close()  # 열려 있으면 Windows 가 삭제를 거부한다
    try:
        DB.unlink()
        return connect()
    except (OSError, sqlite3.Error):
        return None


def open_saved(tag: str) -> tuple[sqlite3.Connection | None, dict[str, str]]:
    """(연결, 저장 정보). 파일을 쓸 수 없으면 연결이 None 이고, 이 키와 이 구조로 저장한 것이 없으면 저장 정보가 비어 있다."""
    try:
        con = connect()
    except (OSError, sqlite3.Error):
        return None, {}
    try:
        if not con.execute("SELECT 1 FROM sqlite_master WHERE name = 'meta'").fetchone():
            return con, {}
        meta = dict(con.execute("SELECT name, value FROM meta").fetchall())
        # meta 만 정상이고 다른 페이지가 손상되면 304 를 받은 뒤 읽다가 멈추고, 다음 실행도 같다. 그래서 먼저 검사한다
        if con.execute("PRAGMA quick_check(1)").fetchone() != ("ok",):
            return replace_damaged(con), {}
    except sqlite3.Error as e:
        return reopen_if_damaged(con, e), {}
    return con, meta if (meta.get("key_tag"), meta.get("layout")) == (tag, LAYOUT) else {}


def keep(con: sqlite3.Connection | None, *content) -> sqlite3.Connection:
    """받은 매니페스트를 파일에 저장한 연결. 저장하지 못하면 이번 실행에만 쓰는 메모리 연결이다."""
    for _ in range(2):  # 두 번째는 손상된 파일을 지우고 다시 저장할 때다
        if con is None:
            break
        try:
            store(con, *content)
            return con
        except sqlite3.Error as e:
            con = reopen_if_damaged(con, e)
    con = sqlite3.connect(":memory:", isolation_level=None)
    store(con, *content)
    return con


def load(key: str, refresh: bool = False, fetch=None) -> tuple[sqlite3.Connection, list[str]]:
    """(매니페스트 연결, 경고). 저장된 것이 최신인지 DBGateway 에 확인하고, 아니면 전체를 다시 받아 교체한다."""
    for old in OLD_FILES:
        with contextlib.suppress(OSError):
            old.unlink(missing_ok=True)
    tag = key_tag(key)
    con, meta = open_saved(tag)

    try:
        return refreshed(con, meta, key, tag, None if refresh else meta.get("etag"), fetch or get_manifest)
    except BaseException:
        if con is not None:
            con.close()
        raise


def refreshed(con, meta, key, tag, held, fetch) -> tuple[sqlite3.Connection, list[str]]:
    def kept(*warning: str) -> tuple[sqlite3.Connection, list[str]]:
        return con, [*warning, *bad_warning(json.loads(meta["bad"]))]

    try:
        status, body, etag = fetch(key, held)
    except Unreachable as e:
        if not meta:
            raise SystemExit(f"매니페스트를 받지 못했고 이 키로 받아 둔 것도 없음. 사내망인지 확인. {e}")
        return kept(f"DBGateway 에서 매니페스트를 받지 못해 {meta['checked_at']}에 확인한 것을 사용: {e}")
    if status == 304:
        if not meta:
            raise SystemExit("DBGateway 가 확인값 없이 물은 매니페스트에 304 로 답함. AX팀에 알림")
        with contextlib.suppress(sqlite3.Error):
            con.execute("PRAGMA busy_timeout = 0")  # 시각만 적으므로 다른 세션이 쓰는 중이면 기다리지 않는다
            con.execute("UPDATE meta SET value = ? WHERE name = 'checked_at'", (now(),))
        con.execute(f"PRAGMA busy_timeout = {int(LOCK_SECONDS * 1000)}")  # 이어지는 읽기는 다시 기다린다
        return kept()
    rows, bad = split_rows(body)
    if not rows:
        if not meta:
            raise SystemExit(FORMAT_DIFFERS)
        return kept(f"{FORMAT_DIFFERS}. 그때까지 {meta['checked_at']}에 확인한 것을 사용")
    return keep(con, rows, bad, etag, tag), bad_warning(bad)


def bad_warning(bad: list[str]) -> list[str]:
    return [f"형식이 달라 읽지 못한 쿼리 {len(bad)}건: {', '.join(bad)}. 없는 쿼리로 보지 않음"] if bad else []


def items(con: sqlite3.Connection) -> tuple[list[dict], list[str]]:
    """(쿼리 항목, 경고). 형식이 다른 선택 항목은 빼고, 어느 항목이 몇 건인지 알린다."""
    rows, wrong = [], {}
    for (raw,) in con.execute("SELECT raw FROM query ORDER BY query_id"):
        q, names = clean(json.loads(raw))
        rows.append(q)
        for name in set(names):
            wrong.setdefault(name, []).append(q["query_id"])
    found = ", ".join(f"{name} {len(ids)}건" for name, ids in sorted(wrong.items()))
    return rows, [f"형식이 다른 항목을 빼고 읽음: {found}"] if found else []


@dataclass(frozen=True)
class Sizes:
    """사용자가 넣을 값의 개수. counts 는 형식별 개수, days 는 이어진 일수, dates 는 날짜 개수, months 는 월 개수다."""
    counts: dict[str, int] = field(default_factory=dict)
    days: int | None = None
    dates: int | None = None
    months: int | None = None


@dataclass(frozen=True)
class Verdict:
    """kind: ok, calc(계산 필요), where(where 확인), no_arg(인자 없음), over(50회 초과), blocked(호출 불가)."""
    kind: str
    requests: int | None
    note: str = ""


FITS = ("ok", "where", "calc")


def is_table(q: dict) -> bool:
    """테이블 쿼리인가. 종류(type)는 승인 쿼리에도 있으므로 출력 컬럼 항목의 유무로 본다."""
    return "columns" in q


def batches(values: int, most: int) -> int:
    return -(-values // most)


def judge(q: dict, sizes: Sizes) -> Verdict:
    """이 쿼리를 부를 수 있는지와, 부르면 몇 번 요청해야 하는지."""
    problems = [*q.get("problems", []), *q.get("table_query_problems", [])]
    if q.get("sql_analysis", SQL_OK) != SQL_OK:
        problems.insert(0, f"SQL 해석: {q['sql_analysis']}")
    if problems:
        return Verdict("blocked", None, " / ".join(problems))
    if any(not a.get("format") for a in q["arguments"]):
        return Verdict("calc", None, "형식 없는 인자")
    if "periods" not in q:
        return Verdict("calc", None, "기간 정보 없음")
    periods = q["periods"]
    ends = {p[k] for p in periods for k in ("start", "end")}
    rest = [a for a in q["arguments"] if a["name"] not in ends]
    formats = Counter(a["format"] for a in rest)
    days = sizes.dates or sizes.days
    dated = bool(periods or formats[DAY] or formats[MONTH])
    # 형식 이름만 다르고 같은 값일 수 있는 인자. 이름이 정확히 같은 인자가 있으면 그 인자에만 넣는다
    similar = [a for a in rest if a["format"] in CODES and a["format"] not in sizes.counts]
    other = [f for f in sizes.counts if not formats[f] and f in CODES][:len(similar)]
    missing = [f for f in sizes.counts if not formats[f] and f not in other]
    if days and not dated:
        missing.append("날짜")
    if sizes.months and not dated:
        missing.append("월")
    if missing and not is_table(q):
        return Verdict("no_arg", None, ", ".join(missing))
    # 자동으로 정할 수 없는 조합
    if other and len(similar) > 1:
        return Verdict("calc", None, f"{'·'.join(other)} 값을 {'·'.join(a['name'] for a in similar)} 중 어느 인자에 넣을지 설명 확인")
    # 비교 날짜처럼 역할이 다른 날짜 인자들. 한 번에 함께 채우는지, 기준일마다 다시 호출하는지는 요청에 따라 다르다
    dates = [a for a in rest if a["format"] == DAY]
    together = bool(days) and not periods and len(dates) > 1 and all(a["kind"] == "스칼라" for a in dates)
    given = {*sizes.counts, *([DAY] if days else []), *([MONTH] if sizes.months else [])}
    if any(formats[f] > 1 for f in given if not (together and f == DAY)):
        return Verdict("calc", None, "같은 형식의 인자가 여럿")
    if days and (len(periods) > 1 or (periods and formats[DAY])):
        return Verdict("calc", None, "기간과 날짜 인자가 여럿")
    if (periods and days and not sizes.days) or ((periods or formats[DAY]) and sizes.months and not days):
        return Verdict("calc", None, "기간의 일수 미지정")
    if formats[MONTH] and days and not sizes.months:
        return Verdict("calc", None, "월 개수 미지정")
    requests, unset, extra = 1, [], 1
    for period in periods:
        ranges = batches(sizes.days or 1, period["max_days_between"] + 1)
        # 떨어진 날짜면 날짜마다 하나씩 받는 것이 더 적을 수 있다
        requests *= min(ranges, sizes.dates) if sizes.dates else ranges
    if periods and not sizes.days:
        unset.append("기간")
    for a in rest:
        values = {DAY: 1 if together else days, MONTH: sizes.months}.get(a["format"], sizes.counts.get(a["format"]))
        borrowed = bool(other) and a is similar[0]
        if borrowed:
            values = sizes.counts[other[0]]
        if not values and a["format"] not in unset:
            unset.append(a["format"])
        if a["kind"] not in ("스칼라", "목록") or (a["kind"] == "목록" and not a.get("max_items")):
            return Verdict("calc", None, f"{a['name']} 의 상한이나 종류를 알 수 없음")
        times = batches(values or 1, a["max_items"]) if a["kind"] == "목록" else values or 1
        if borrowed:
            extra = times
        else:
            requests *= times
    notes = [*(f"{f} 조건은 where 확인" for f in missing), *(f"{f} 개수 미지정" for f in unset)]
    if requests > MAX_REQUESTS:
        return Verdict("over", requests, ", ".join(notes))
    requests *= extra
    if other:
        notes.append(f"{other[0]} 값을 `{similar[0]['name']}`(형식 {similar[0]['format']})에 넣으면 {requests}회, 같은 값인지 설명 확인")
    if together:
        notes.append(f"날짜 인자 {'·'.join(a['name'] for a in dates)}을 한 번에 채우면 {requests}회, 기준일마다 호출하면 {requests * days}회")
    note = ", ".join(notes)
    if requests * (days if together else 1) > MAX_REQUESTS:
        return Verdict("calc", None, note)
    return Verdict("where" if missing else "ok", requests, note)


@dataclass
class Group:
    """검색 결과 묶음. hits 는 후보, excluded 는 사유가 있어 뺀 쿼리다."""
    title: str
    hits: list[tuple[dict, Verdict]]
    excluded: list[tuple[dict, Verdict]]


# 자연어 검색 대상. 앞에 있을수록 뜻이 가까운 것으로 본다. SQL 본문은 대상이 아니다.
TEXT_SOURCES = (
    "SELECT query_id FROM query WHERE instr(upper(query_name), :w)",
    "SELECT query_id FROM query_screen WHERE instr(upper(screen_name), :w)",
    "SELECT query_id FROM query WHERE instr(upper(description), :w)",
    """SELECT query_id FROM query_table WHERE instr(upper(table_name), :w)
       UNION SELECT query_id FROM query_column WHERE instr(upper(column_name), :w)
       UNION SELECT query_id FROM query_argument WHERE instr(upper(arg_name), :w) OR instr(upper(note), :w)""",
)


def ids(con: sqlite3.Connection, sql: str, word: str) -> set[int]:
    # instr 은 글자 그대로 찾는다. LIKE 는 % 와 _ 를 특별하게 다룬다
    return {i for (i,) in con.execute(sql, {"w": word.upper()})}


def text_ranks(con: sqlite3.Connection, texts: list[str]) -> dict[int, tuple]:
    """검색어가 하나라도 맞은 쿼리의 순위. 맞은 검색어가 많은 순, 그다음 TEXT_SOURCES 순."""
    best: dict[int, list[int]] = {}
    for word in dict.fromkeys(texts):
        hits: dict[int, int] = {}
        for level, sql in enumerate(TEXT_SOURCES):
            for i in ids(con, sql, word):
                hits.setdefault(i, level)
        for i, level in hits.items():
            best.setdefault(i, []).append(level)
    return {i: (-len(levels), min(levels)) for i, levels in best.items()}


def screen_ranks(con: sqlite3.Connection, screen: str) -> dict[int, tuple]:
    """화면이 등록된 쿼리가 먼저, 화면이 없는 쿼리 중 설명에 그 말이 있는 쿼리가 다음.
    띄어쓰기와 낱말 순서는 보지 않는다. 낱말이 모두 화면 하나(또는 설명)에 들어 있으면 찾는다."""
    words = {f"w{n}": w.upper() for n, w in enumerate(screen.split())}

    def matching(sql: str, text: str) -> set[int]:
        found = " AND ".join(f"instr(replace({text}, ' ', ''), :{k})" for k in words)
        return {i for (i,) in con.execute(sql.format(found), words)} if words else set()

    described = matching("SELECT query_id FROM query WHERE {}"
                         " AND query_id NOT IN (SELECT query_id FROM query_screen)", "upper(description)")
    listed = matching("SELECT query_id FROM query_screen WHERE {}", "upper(system || '|' || screen_code || '|' || screen_name)")
    return {**{i: (1,) for i in described}, **{i: (0,) for i in listed}}


def same_table(asked: str, name: str) -> bool:
    """asked 와 name 은 대문자. 스키마나 DB 링크를 빼고 물으면 그것을 빼고 비교한다."""
    if "@" not in asked:
        name = name.split("@")[0]
    if "." not in asked.split("@")[0]:
        name = name.rpartition(".")[2] if "@" not in name else name.split("@")[0].rpartition(".")[2] + "@" + name.split("@")[1]
    return asked == name


def search(con: sqlite3.Connection, sizes: Sizes, tables: list[str] = (), screen: str = "", texts: list[str] = (),
           args: list[str] = ()) -> list[Group]:
    """조건을 모두 만족하는 쿼리. 테이블을 주면 모두 쓰는 쿼리와, 일부를 쓰는 쿼리를 테이블마다 나눈다."""
    rows = {q["query_id"]: q for q in items(con)[0]}
    ranks = {i: () for i in rows}
    for found in ([screen_ranks(con, screen)] if screen else []) + ([text_ranks(con, texts)] if texts else []):
        ranks = {i: rank + found[i] for i, rank in ranks.items() if i in found}
    verdicts = {}
    for i in list(ranks):
        q, verdict = rows[i], judge(rows[i], sizes)
        names = {x for a in q["arguments"] for x in (a["name"], a.get("format") or "")}
        names = {x.upper() for x in names | (CODES if any(a.get("format") in CODES for a in q["arguments"]) else set())}
        lacking = [a for a in args if a.upper() not in names]
        if lacking and not is_table(q):
            del ranks[i]
            continue
        if lacking and verdict.kind == "ok":
            notes = [f"{a} 조건은 where 확인" for a in lacking] + ([verdict.note] if verdict.note else [])
            verdict = Verdict("where", verdict.requests, ", ".join(notes))
        verdicts[i] = verdict

    def group(title: str, chosen: dict[int, tuple]) -> Group:
        def order(i: int) -> tuple:
            v = verdicts[i]
            return chosen[i], v.requests is None, v.requests or 0, i
        pairs = [(rows[i], verdicts[i]) for i in sorted(chosen, key=order)]
        return Group(title, [p for p in pairs if p[1].kind in FITS], [p for p in pairs if p[1].kind not in FITS])

    asked = list(dict.fromkeys(name.upper() for name in tables))
    if not asked:
        return [group("후보", ranks)]
    used = {i: [name.upper() for name in rows[i]["tables"]] for i in ranks}
    covers = {i: {a for a in asked if any(same_table(a, n) for n in used[i])} for i in ranks}

    def ranked(chosen: list[int]) -> dict[int, tuple]:
        return {i: (len(asked) - len(covers[i]), sum(not any(same_table(a, n) for a in asked) for n in used[i]), *ranks[i]) for i in chosen}

    groups = [group("전체 포함", ranked([i for i in ranks if len(covers[i]) == len(asked)]))]
    if len(asked) > 1:
        groups += [group(a, ranked([i for i in ranks if a in covers[i] and len(covers[i]) < len(asked)])) for a in asked]
    return groups


def parse_counts(texts: list[str], known: set[str]) -> dict[str, int]:
    """--count 값. known 은 매니페스트에 쓰인 형식 이름이다. 없는 형식을 받으면 모든 쿼리가 인자 없음이 되므로 멈춘다."""
    counts = {}
    for text in texts:
        name, _, number = text.partition("=")
        if name in (DAY, MONTH):
            raise SystemExit(f"--count {text}: 날짜는 --days·--dates, 월은 --months 로 지정")
        if name not in known:
            raise SystemExit(f"--count {text}: 없는 형식. 쓸 수 있는 형식: {', '.join(sorted(known - {DAY, MONTH}))}")
        if not number.isdecimal() or int(number) < 1:
            raise SystemExit(f"--count {text}: 개수는 1 이상의 정수. 예: {name}=100")
        counts[name] = int(number)
    return counts


def screens(q: dict) -> str:
    """쿼리가 쓰이는 화면. DBGateway 가 화면 표를 싣기 전의 응답에는 칸이 없다."""
    return ", ".join(f"{sc['system']} {sc['screen_code']} {sc['screen_name']}" for sc in q.get("screens") or [])


def render_argument(a: dict) -> str:
    """인자 하나. 형식과 설명은 DBGateway 가 인자 표에 적힌 인자에만, 보낼 수 없는 값은 펀드·사번 같은 인자에만 싣는다."""
    parts = [a["kind"], *([f"최대 {a['max_items']}개"] if a.get("max_items") else []),
             *([f"형식 {a['format']}"] if a.get("format") else [])]
    blocked = "·".join(f"`{v}`" for v in a.get("blocked_values") or [])
    tail = [*([a["note"]] if a.get("note") else []), *([f"{blocked}(전체) 보낼 수 없음"] if blocked else [])]
    return f"`{a['name']}`({', '.join(parts)})" + (f": {'. '.join(tail)}" if tail else "")


def said(v: Verdict) -> str:
    """판정을 사용자에게 보일 말로."""
    if v.kind == "blocked":
        return f"호출 불가: {v.note}"
    if v.kind == "no_arg":
        return f"인자 없음: {v.note}"
    head = {"calc": "계산 필요", "where": f"where 확인 {v.requests}회"}.get(v.kind, f"{v.requests}회")
    return head + (f" ({v.note})" if v.note else "")


def kind_of(q: dict) -> str:
    return "테이블" if is_table(q) else "승인"


def render_groups(groups: list[Group], start: int) -> str:
    lines = []
    for g in groups:
        total, page = len(g.hits), g.hits[start - 1:start - 1 + PAGE]
        if page:
            last = start + len(page) - 1
            more = f". 이어 보기: --from {last + 1}" if last < total else ""
            lines += [f"## {g.title}: {total}건 중 {start}~{last}{more}", ""]
        else:
            lines += [f"## {g.title}: " + (f"{total}건, 더 없음" if total else "후보 없음" if start == 1 else "더 없음"), ""]
        for q, v in page:
            text = q["description"].replace("\n", " ")
            arguments = ", ".join(render_argument({k: a[k] for k in ("name", "kind", "format", "max_items") if k in a}) for a in q["arguments"])
            lines += [f"- **{q['query_id']} {q['query_name']}** · {kind_of(q)} · {said(v)}",
                      *([f"  - 화면: {screens(q)}"] if screens(q) else []),
                      f"  - 테이블: {', '.join(q['tables'])}", f"  - 인자: {arguments or '없음'}",
                      f"  - 설명: {text[:DESCRIPTION]}{'…' if len(text) > DESCRIPTION else ''}"]
        if g.excluded and start == 1:
            lines += ["", f"제외 {len(g.excluded)}건", ""]
            lines += [f"- {q['query_id']} {q['query_name']}: {said(v)}" for q, v in g.excluded[:PAGE]]
            if len(g.excluded) > PAGE:  # 넓은 검색이면 수백 줄이 되어 대화 맥락을 차지한다
                lines.append(f"- 외 {len(g.excluded) - PAGE}건: 사유는 --detail 로 확인")
        lines.append("")
    return "\n".join(lines)


def render_detail(q: dict, sizes: Sizes, with_sql: bool) -> str:
    lines = [f"## id {q['query_id']} · {q['query_name']}", "", f"- 설명: {q['description']}",
             f"- 사용 테이블: {', '.join(q['tables'])}"]
    if screens(q):
        lines.append(f"- 화면: {screens(q)}")
    if is_table(q):
        lines.append("- 종류: 테이블 쿼리" + (f"({q['type']})" if q.get("type") else ""))
    # 설명이 붙으면 인자마다 한 줄로 낸다. 설명이 쉼표를 품어 한 줄로 이으면 인자 경계가 흐려진다.
    if any(a.get("note") or a.get("blocked_values") for a in q["arguments"]):
        lines += ["- 인자:", *(f"  - {render_argument(a)}" for a in q["arguments"])]
    else:
        lines.append(f"- 인자: {', '.join(render_argument(a) for a in q['arguments']) or '없음'}")
    lines += [f"- 기간: `{p['start']}`~`{p['end']}`, 종료일 − 시작일 최대 {p['max_days_between']}일"
              for p in q.get("periods", [])]
    if is_table(q):
        lines.append(f"- 출력 컬럼: {', '.join(q['columns'])}" if q["columns"] else "- 출력 컬럼: 알 수 없음(SQL 이 `*`)")
    verdict = judge(q, sizes)
    over = f". {MAX_REQUESTS}회 초과: 보내지 않음" if verdict.kind == "over" else ""
    lines.append(f"- 요청 횟수: {said(verdict)}{over}")
    if q.get("sql_analysis", SQL_OK) != SQL_OK:
        lines.append(f"- SQL 해석: {q['sql_analysis']}")
    problems = [*q.get("problems", []), *q.get("table_query_problems", [])]
    if problems:
        lines.append(f"- 호출 불가 사유: {' / '.join(problems)}")
    return "\n".join(lines + (["- 등록된 SQL:", "", "```sql", q["sql"], "```", ""] if with_sql else [""]))


def render_names(rows: list[dict]) -> str:
    return "\n".join(f"{q['query_id']} {q['query_name']}" for q in rows)


@contextlib.contextmanager
def _isolated():
    """시험이 사용자의 설정 폴더·접근 키·레지스트리·브라우저·DBGateway 에 닿지 않게 임시 값으로 바꾸고 끝나면 되돌린다."""
    import shutil
    global DB, OLD_FILES, GATEWAY, OPEN_BROWSER, registry_key, LOCK_SECONDS, get_manifest
    saved = DB, OLD_FILES, GATEWAY, OPEN_BROWSER, registry_key, LOCK_SECONDS, get_manifest
    opener, key = webbrowser.open, os.environ.get(KEY_ENV)
    folder = Path(tempfile.mkdtemp())
    DB = folder / "cache" / "manifest.db"
    OLD_FILES = tuple(DB.with_name(f.name) for f in saved[1])
    GATEWAY, OPEN_BROWSER, registry_key = "http://127.0.0.1:9", False, lambda: ""
    webbrowser.open = lambda url: True
    os.environ[KEY_ENV] = "kwam_x"
    try:
        yield folder
    finally:
        DB, OLD_FILES, GATEWAY, OPEN_BROWSER, registry_key, LOCK_SECONDS, get_manifest = saved
        webbrowser.open = opener
        os.environ.pop(KEY_ENV, None)
        if key is not None:
            os.environ[KEY_ENV] = key
        shutil.rmtree(folder, ignore_errors=True)


def _selfcheck() -> None:
    _selfcheck_registry()
    for check in (_selfcheck_detail, _selfcheck_key_and_http, _selfcheck_store, _selfcheck_judge, _selfcheck_search,
                  _selfcheck_main):
        with _isolated():
            check()


def _row(i: int, **more) -> dict:
    """정상 응답의 승인 쿼리 하나."""
    return {"query_id": i, "query_name": f"q{i}", "description": "설명", "sql": "SELECT 1 FROM T", "tables": ["S.T"],
            "screens": [], "type": "FSP", "sql_analysis": SQL_OK, "problems": [], "periods": [],
            "arguments": [{"name": "dt", "kind": "스칼라", "format": "yyyymmdd"}], **more}


def _stops(call, *said: str) -> str:
    try:
        call()
    except SystemExit as e:
        assert all(s in str(e) for s in said), e
        return str(e)
    raise AssertionError(f"멈춰야 한다: {said}")


def _selfcheck_store() -> None:
    """받기·저장·형식 변경. 가짜 fetch 가 받은 확인값을 asked 에 남긴다."""
    import threading
    global LOCK_SECONDS, DB
    asked: list = []

    def fetch(rows, etag='"a1"'):
        def call(key, held):
            asked.append(held)
            if held is not None and held == etag:
                return 304, None, None
            return 200, {"queries": rows} if isinstance(rows, list) else rows, etag
        return call

    def down(key, held):
        asked.append(held)
        raise Unreachable("끊김")

    def refused(key, held):
        raise SystemExit("DBGateway 거절(400): x")

    def got(key, how, **more):
        con, warnings = load(key, fetch=how, **more)
        rows, more_warnings = items(con)
        con.close()
        return rows, warnings + more_warnings

    def fresh():
        DB.unlink(missing_ok=True)
        asked.clear()

    two = [_row(1), _row(2)]
    other = [_row(3)]
    # 처음 받기
    DB.parent.mkdir(parents=True)
    for old in OLD_FILES:
        old.write_text("{}", encoding="utf-8")
    assert got("kwam_a", fetch(two)) == (two, []) and asked == [None], asked
    assert not any(old.exists() for old in OLD_FILES), "이전 복사본은 지운다"
    assert b"kwam_a" not in DB.read_bytes(), "키 원문은 남기지 않는다"
    # 304 면 저장된 것을 쓰고 확인 시각을 바꾼다
    with contextlib.closing(sqlite3.connect(DB, isolation_level=None)) as raw:
        raw.execute("UPDATE meta SET value = '옛날' WHERE name = 'checked_at'")
    assert got("kwam_a", fetch(other)) == (two, []) and asked[-1] == '"a1"', asked
    assert "옛날" not in got("kwam_a", down)[1][0], "304 를 받은 시각으로 바뀐다"
    with contextlib.closing(sqlite3.connect(DB, isolation_level=None)) as lock:
        lock.execute("BEGIN IMMEDIATE")  # 읽기는 되고 쓰기는 안 되는 잠금
        assert got("kwam_a", fetch(other)) == (two, []), "시각을 쓰지 못해도 쓴다"
        lock.execute("ROLLBACK")
    assert got("kwam_a", fetch(other, '"a2"'), refresh=True) == (other, []) and asked[-1] is None, asked
    # 받지 못하면 같은 키로 받은 것을 쓰고 알린다. 거절이면 멈춘다
    rows, warnings = got("kwam_a", down)
    assert rows == other and "끊김" in warnings[0], warnings
    _stops(lambda: load("kwam_a", fetch=refused), "거절")
    _stops(lambda: load("kwam_b", fetch=down), "끊김")
    # 다른 키
    assert got("kwam_b", fetch(two)) == (two, []) and asked[-1] is None, asked
    _stops(lambda: load("kwam_a", fetch=fetch("형식 다름")), "플러그인을 업데이트")
    # 다른 layout: 열이 다른 테이블이 있어도 새 구조로 다시 만든다
    for broken in (down, fetch(None)):
        with contextlib.closing(sqlite3.connect(DB, isolation_level=None)) as raw:
            raw.execute("DROP TABLE query")
            raw.execute("CREATE TABLE query (x)")
            raw.execute("UPDATE meta SET value = '0' WHERE name = 'layout'")
        _stops(lambda: load("kwam_b", fetch=broken))
    assert got("kwam_b", fetch(two)) == (two, []) and asked[-1] is None, asked
    assert got("kwam_b", fetch(two)) == (two, []) and asked[-1] == '"a1"', "다음 실행은 확인값을 보낸다"
    # 새 항목은 남는다
    fresh()
    added = [_row(1, owner_team="x")]
    assert got("k", fetch(added)) == (added, [])
    # 선택 항목의 형식이 다르면 그것만 빼고 알린다. 다음 304 에서도 알린다
    arg = {"name": "f", "kind": "목록", "format": "fund_code", "note": "n", "max_items": 30, "blocked_values": ["0"]}
    for name, bad in (("periods", "x"), ("periods", [{"start": "a", "end": "b"}]), ("periods", [{"start": "a", "end": "b", "max_days_between": "1"}]),
                      ("screens", [{"system": "FAS"}]), ("problems", "x"), ("sql_analysis", 1), ("type", None), ("table_query_problems", "x")):
        fresh()
        for _ in range(2):
            rows, warnings = got("k", fetch([_row(1, **{name: bad}), _row(2)]))
            assert len(rows) == 2 and name not in rows[0] and len(warnings) == 1 and name in warnings[0], (name, rows, warnings)
        assert asked == [None, '"a1"'], asked
    for name in ("periods", "screens", "problems", "sql_analysis", "type"):
        fresh()
        less = _row(1)
        del less[name]
        assert name in got("k", fetch([less]))[1][0], "정상 응답에 항상 있는 항목이 빠지면 알린다"
    for name, bad in (("format", 1), ("note", []), ("max_items", "30"), ("max_items", 0), ("max_items", True), ("blocked_values", "0")):
        fresh()
        rows, warnings = got("k", fetch([_row(1, arguments=[{**arg, name: bad}])]))
        assert rows[0]["arguments"] == [{k: v for k, v in arg.items() if k != name}] and name in warnings[0], (name, rows, warnings)
    # columns: 없음은 승인 쿼리, null 은 컬럼을 모르는 테이블 쿼리
    fresh()
    tables = [_row(1), _row(2, columns=None, table_query_problems=[]), _row(3, columns=["A"], table_query_problems=[])]
    assert got("k", fetch(tables)) == (tables, [])
    fresh()
    rows, warnings = got("k", fetch([_row(1, columns="A")]))
    assert rows[0]["columns"] is None and "columns" in warnings[0], (rows, warnings)
    # 필수 항목이 일부만 다르면 나머지를 쓰고 매번 알린다
    no_sql = _row(8)
    del no_sql["sql"]
    for bad, named in ((no_sql, "8"), (_row(8, arguments=[{"name": "a"}]), "8"), (_row(8, arguments={}), "8"), (_row(8, tables=[1]), "8"),
                       (_row(1), "1"), ({**_row(0), "query_id": "x"}, "x"), ({**_row(0), "query_id": True}, "True"), ("x", "3번째")):
        fresh()
        for _ in range(2):
            rows, warnings = got("k", fetch([*two, bad]))
            assert rows == two and len(warnings) == 1 and "1건" in warnings[0] and named in warnings[0], (bad, rows, warnings)
        assert asked == [None, '"a1"'], asked
    # 모두 다르면 이전 것을 쓴다
    fresh()
    _stops(lambda: load("k", fetch=fetch([no_sql])), "플러그인을 업데이트")
    got("k", fetch(two))
    for body in ([no_sql], [], {"items": two}, None):
        rows, warnings = got("k", fetch(body, '"b"'))
        assert rows == two and "플러그인을 업데이트" in warnings[0], (body, warnings)
        assert got("k", fetch(other))[0] == two and asked[-1] == '"a1"', "이전 확인값을 지킨다"
    # 교체 도중 실패하면 이번 실행은 새 것, 파일은 이전 것
    saved_clean, calls = clean, []

    def failing(q):
        calls.append(1)
        if len(calls) == 2:
            raise sqlite3.OperationalError("disk I/O error")
        return saved_clean(q)
    globals()["clean"] = failing
    try:
        con, warnings = load("k", fetch=fetch([_row(5), _row(6)], '"c"'))
    finally:
        globals()["clean"] = saved_clean
    assert [q["query_id"] for q in items(con)[0]] == [5, 6] and warnings == []
    con.close()
    assert got("k", fetch(other)) == (two, []) and asked[-1] == '"a1"', asked
    # 손상된 파일은 지우고 복구한다. 지우지 못해도 결과를 낸다
    DB.write_bytes(b"x" * 4096)
    assert got("k", fetch(two)) == (two, []) and asked[-1] is None
    assert got("k", fetch(two)) == (two, []) and asked[-1] == '"a1"', "파일이 복구된다"
    DB.write_bytes(b"x" * 4096)
    unlink = Path.unlink

    def denied(self, *a, **k):
        if self == DB:
            raise PermissionError("사용 중")
        return unlink(self, *a, **k)
    Path.unlink = denied
    try:
        assert got("k", fetch(two)) == (two, [])
    finally:
        Path.unlink = unlink
    # 다른 세션이 잠그고 있으면 이번 실행은 받은 것을 쓴다
    fresh()
    got("k", fetch(two))
    LOCK_SECONDS = 0.2
    with contextlib.closing(sqlite3.connect(DB, isolation_level=None)) as lock:
        lock.execute("BEGIN EXCLUSIVE")
        assert got("k", fetch(other)) == (other, []) and asked[-1] is None, asked
        lock.execute("ROLLBACK")
    # 304 를 받은 뒤 다른 세션이 잠깐 잠가도 기다렸다 읽는다
    LOCK_SECONDS = 10
    fresh()
    got("k", fetch(two))
    con, _ = load("k", fetch=fetch(two))
    lock = sqlite3.connect(DB, isolation_level=None, check_same_thread=False)
    lock.execute("BEGIN EXCLUSIVE")
    release = threading.Timer(0.3, lambda: lock.execute("ROLLBACK"))
    release.start()
    assert items(con) == (two, [])
    release.join()
    lock.close()
    con.close()
    # 일부 페이지만 손상돼도 다시 받아 복구한다
    fresh()
    many = [_row(i, description="가" * 500) for i in range(1, 300)]
    got("k", fetch(many))
    data = bytearray(DB.read_bytes())
    data[len(data) // 2:len(data) // 2 + 4096] = b"\xff" * 4096
    DB.write_bytes(bytes(data))
    assert got("k", fetch(many)) == (many, []) and asked[-1] is None, asked
    assert got("k", fetch(many)) == (many, []) and asked[-1] == '"a1"', asked
    # 폴더를 만들 수 없으면 이번 실행은 받은 것을 쓴다
    here, DB = DB, DB.parent / "manifest.db" / "x" / "manifest.db"
    assert got("k", fetch(other)) == (other, [])
    DB = here
    # 두 세션이 동시에 처음 만든다
    LOCK_SECONDS = 10
    for _ in range(5):
        fresh()
        results: list = []
        threads = [threading.Thread(target=lambda: results.append(got("k", fetch(two)))) for _ in range(2)]
        for thread in threads:
            thread.start()
        for thread in threads:
            thread.join()
        assert results == [(two, [])] * 2, results


def _selfcheck_judge() -> None:
    def arg(kind, fmt, most=None):
        return {"name": f"a_{fmt}", "kind": kind, "format": fmt, **({"max_items": most} if most else {})}

    def q(*arguments, period=None, **more):
        periods = [] if period is None else [{"start": "from_dt", "end": "to_dt", "max_days_between": period}]
        ends = [] if period is None else [{"name": n, "kind": "스칼라", "format": "yyyymmdd"} for n in ("from_dt", "to_dt")]
        return _row(1, arguments=[*arguments, *ends], periods=periods, **more)

    def says(query, kind, requests, note="", days=None, dates=None, months=None, **counts):
        v = judge(query, Sizes(counts, days, dates, months))
        assert (v.kind, v.requests) == (kind, requests) and note in v.note, (v, kind, requests, query)

    one, many = "스칼라", "목록"
    funds, fund, day, month = arg(many, "fund_code", 30), arg(one, "fund_code"), arg(one, "yyyymmdd"), arg(one, "yyyymm")
    table = {"columns": ["A"], "table_query_problems": []}
    says(q(funds), "ok", 4, fund_code=100)
    says(q(funds), "ok", 50, fund_code=1500)
    says(q(funds), "over", 51, fund_code=1501)
    says(q(fund), "over", 100, fund_code=100)
    says(q(day, funds), "ok", 20, fund_code=100, days=5)
    says(q(day, funds), "over", 124, fund_code=100, days=31)
    says(q(funds, period=31), "ok", 4, fund_code=100, days=31)
    says(q(period=31), "ok", 1, days=32)
    says(q(period=31), "ok", 2, days=33)
    says(q(period=0), "ok", 31, days=31)
    says(q(day), "ok", 3, dates=3, days=31)
    says(q(arg(many, "yyyymmdd", 30)), "ok", 2, dates=60)
    says(q(month), "ok", 3, months=3)
    says(q(month), "calc", None, days=90)
    says(q(day), "calc", None, months=3)
    says(q(period=31), "calc", None, months=3)
    says(q(period=31), "calc", None, dates=5)
    says(q(period=31), "ok", 1, dates=5, days=20)
    says(q(period=0), "ok", 12, dates=12, days=365)
    says(q(period=6), "ok", 12, dates=12, days=365)
    says(q(period=100), "ok", 4, dates=12, days=365)
    says(q(day, period=31), "calc", None, days=31)
    # 역할이 다른 날짜 인자가 여럿이면 한 번에 채우는 횟수를 내고, 날짜마다 부르는 횟수를 함께 알린다
    d1, d2 = {**day, "name": "d1"}, {**day, "name": "d2"}
    says(q(d1, d2), "ok", 1, "d1·d2", dates=1)
    says(q(d1, d2), "ok", 1, "기준일마다 호출하면 2회", dates=2)
    says(q(d1, d2), "ok", 1, "기준일마다 호출하면 5회", days=5)
    says(q(d1, d2), "calc", None, "기준일마다 호출하면 60회", days=60)
    says(q(d1, d2, fund), "calc", None, "한 번에 채우면 20회, 기준일마다 호출하면 100회", days=5, fund_code=20)
    says(q(d1, d2, fund), "over", 60, fund_code=60, days=2)
    says(q(d1, arg(many, DAY, 30)), "calc", None, dates=5)
    says(q(d1, d2, period=31), "calc", None, days=5)
    # 종목 같은 코드는 쿼리마다 형식 이름이 달라, 같은 값일 수 있으면 빼지 않는다
    short, code, isin = arg(many, "short_code", 30), arg(many, "code", 100), arg(many, "isin", 30)
    says(q(short), "ok", 2, "code 값을 `a_short_code`(형식 short_code)에", code=45)
    says(q(code), "ok", 1, "short_code 값을 `a_code`(형식 code)에", short_code=45)
    says(q(short, isin), "ok", 2, short_code=45)
    says(q(short, code), "ok", 2, short_code=45, code=3)
    says(q(short, isin), "calc", None, "a_short_code·a_isin", code=45)
    says(q(arg(one, "code")), "calc", None, "100회", isin=100)
    says(q(short), "no_arg", None, "code", short_code=2, code=2)
    says(q(code), "no_arg", None, "fund_code", fund_code=2)
    says(q(funds), "no_arg", None, "code", code=2)
    says(q(code, **table), "ok", 1, "short_code 값을", short_code=2)
    says(q(code, problems=["문제"]), "blocked", None, short_code=2)
    says(q(code, fund), "over", 60, fund_code=60, short_code=2)
    says(q(fund, {**fund, "name": "f2"}), "calc", None, fund_code=10)
    says(q(arg(one, "code"), {**arg(one, "code"), "name": "c2"}, fund), "ok", 10, fund_code=10)
    says(q({"name": "x", "kind": one}), "calc", None, fund_code=10)
    says(q({"name": "x", "kind": one}, fund), "calc", None, days=3)
    says(q(arg(many, "fund_code")), "calc", None, fund_code=10)
    says(q(arg("새 종류", "fund_code")), "calc", None, fund_code=10)
    no_periods = q(fund)
    del no_periods["periods"]
    says(no_periods, "calc", None, fund_code=10)
    says(q(day), "no_arg", None, "fund_code", fund_code=10)
    says(q(fund), "no_arg", None, "날짜", days=5)
    says(q(fund), "no_arg", None, "월", months=5)
    says(q(**table), "where", 1, "fund_code", fund_code=10)
    says(q(day, **table), "over", 60, fund_code=10, days=60)
    says(q(funds), "ok", 1, "fund_code 개수 미지정")
    says(q(fund, columns=None), "where", 5, "날짜", fund_code=5, days=3)
    assert not is_table(q(type="FSP")) and is_table(q(columns=None)) and is_table(q(**table))
    says(q(sql_analysis="구문 분석 실패"), "blocked", None, "구문 분석 실패", days=1)
    says(q(problems=["개수 조건이 둘"]), "blocked", None, "개수 조건이 둘")
    says(q(**{**table, "table_query_problems": ["폭 조건 없음"]}), "blocked", None, "폭 조건 없음")
    no_analysis = q(fund)
    del no_analysis["sql_analysis"]
    says(no_analysis, "ok", 2, fund_code=2)
    known = {"fund_code", "code", "yyyymmdd"}
    assert parse_counts(["fund_code=100", "code=2"], known) == {"fund_code": 100, "code": 2}
    for bad, said in (("fund=100", "fund_code"), ("fund_code=0", "fund_code=0"), ("fund_code=x", "fund_code=x"), ("fund_code", "fund_code"),
                      ("yyyymmdd=3", "--days"), ("yyyymm=3", "--months")):
        _stops(lambda: parse_counts([bad], known), said)


def _selfcheck_search() -> None:
    con = sqlite3.connect(":memory:", isolation_level=None)

    def use(*rows):
        store(con, list(rows), [], None, "t")

    def found(sizes=Sizes(), **how):
        return {g.title: [q["query_id"] for q, _ in g.hits] for g in search(con, sizes, **how)}

    def out(sizes=Sizes(), **how):
        return {q["query_id"]: v.kind for g in search(con, sizes, **how) for q, v in g.excluded}

    funds = {"name": "funds", "kind": "목록", "format": "fund_code", "max_items": 30}
    fund = {"name": "t_fund", "kind": "스칼라", "format": "fund_code"}
    fas = {"system": "FAS", "screen_code": "8270", "screen_name": "자금현황"}
    winus = {"system": "WINUS", "screen_code": "FS852001", "screen_name": "통합가계산명세부"}
    # 테이블
    use(_row(1, tables=["S.A", "S.B", "S.X", "S.Y"]), _row(2, tables=["S.A", "S.B"]), _row(3, tables=["S.A", "S.Z"]),
        _row(4, tables=["S.A"]), _row(5, tables=["S.B@LINK"]), _row(6, tables=["S.AB"]), _row(7, tables=["T.A@LINK"]))
    assert found(tables=["s.a", "S.B"]) == {"전체 포함": [2, 1], "S.A": [4, 3], "S.B": [5]}, found(tables=["s.a", "S.B"])
    assert found(tables=["A"]) == {"전체 포함": [4, 7, 2, 3, 1]}, found(tables=["A"])
    assert found(tables=["S.B@link"]) == {"전체 포함": [5]}
    assert found(tables=["T.A"]) == {"전체 포함": [7]}, "스키마를 적고 DB 링크를 빼도 찾는다"
    assert found(tables=["S.A", "S.A"]) == {"전체 포함": [4, 2, 3, 1]}, "같은 테이블은 하나로 본다"
    use(_row(1, tables=["S.A", "S.B", "S.C"]), _row(2, tables=["S.A", "S.B", "S.X"]), _row(3, tables=["S.A"]), _row(4, tables=["S.C", "S.A"]),
        _row(5, tables=["S.C"]))
    assert found(tables=["S.A", "S.B", "S.C"]) == {"전체 포함": [1], "S.A": [4, 2, 3], "S.B": [2], "S.C": [4, 5]}, found(tables=["S.A", "S.B", "S.C"])
    # 같은 순위면 횟수가 적은 순, 계산 필요는 뒤, 같으면 id 순
    use(_row(9, arguments=[funds]), _row(2, arguments=[fund]), _row(3, arguments=[fund]), _row(1, arguments=[{"name": "x", "kind": "스칼라"}]))
    assert found(Sizes({"fund_code": 10}), tables=["S.T"]) == {"전체 포함": [9, 2, 3, 1]}
    # 화면
    use(_row(1, description="자금현황 화면"), _row(2, screens=[fas]), _row(3, screens=[winus], description="자금현황 8270"),
        _row(4, description="8270 화면"), _row(5, screens=[winus, fas]))
    assert found(screen="8270") == {"후보": [2, 5, 4]} and found(screen="자금현황") == {"후보": [2, 5, 1]}
    assert found(screen="fs852001") == {"후보": [3, 5]} and found(screen="통합가계산") == {"후보": [3, 5]}
    assert found(screen="FAS 8270") == {"후보": [2, 5]}, "시스템과 화면번호를 함께 적어도 찾는다"
    assert found(screen="자금 현황") == {"후보": [2, 5, 1]} and found(screen="자금현황 8270") == {"후보": [2, 5]}, "띄어쓰기와 순서는 보지 않는다"
    use(_row(1, screens=[{**fas, "screen_name": "자금 현황"}]), _row(2, screens=[fas, winus]), _row(3, description="통합 가계산 8270"))
    assert found(screen="자금현황") == {"후보": [1, 2]}, "화면 이름에 띄어쓰기가 있어도 찾는다"
    assert found(screen="8270 통합가계산") == {"후보": [3]}, "낱말이 화면 하나에 모두 있어야 찾는다"
    # 자연어
    use(_row(1, query_name="ETF 순자산"), _row(2, description="순자산 합계"), _row(3, query_name="순자산"), _row(4, screens=[{**fas, "screen_name": "순자산현황"}]),
        _row(5, tables=["S.순자산"]), _row(6, columns=["순자산"]), _row(7, arguments=[{**fund, "note": "순자산 기준"}]),
        _row(8, sql="SELECT 순자산 FROM T"), _row(9, description="ETF 100% a_b"), _row(10, description="100 aXb"))
    assert found(texts=["순자산", "ETF"]) == {"후보": [1, 3, 4, 2, 9, 5, 6, 7]}, found(texts=["순자산", "ETF"])
    assert found(texts=["etf"]) == {"후보": [1, 9]} and found(texts=["100%"]) == {"후보": [9]} and found(texts=["a_b"]) == {"후보": [9]}
    assert found(texts=["없는말"]) == {"후보": []}
    # 인자
    use(_row(1, arguments=[funds]), _row(2, arguments=[fund]), _row(3), _row(4, columns=["A"], arguments=[]))
    assert found(args=["FUND_CODE"]) == {"후보": [1, 2, 4]} and found(args=["t_fund"]) == {"후보": [2, 4]}
    assert {q["query_id"]: v.kind for q, v in search(con, Sizes(), args=["fund_code"])[0].hits}[4] == "where"
    use(_row(1, arguments=[{**funds, "format": "short_code"}]), _row(2, arguments=[{**funds, "format": "code"}]), _row(3, arguments=[funds]))
    assert found(args=["short_code"]) == {"후보": [1, 2]} and found(args=["code"]) == {"후보": [1, 2]}, "같은 값일 수 있는 형식도 찾는다"
    # 여러 조건은 모두 만족해야 한다
    use(_row(1, screens=[fas], description="순자산"), _row(2, screens=[fas]), _row(3, description="순자산"))
    assert found(screen="8270", texts=["순자산"]) == {"후보": [1]}
    assert found(tables=["S.T"], texts=["순자산"]) == {"전체 포함": [1, 3]}
    # 제외
    use(_row(1, arguments=[fund]), _row(2), _row(3, arguments=[funds], problems=["문제"]), _row(4, arguments=[funds]))
    size = Sizes({"fund_code": 100})
    assert found(size, tables=["S.T"]) == {"전체 포함": [4]} and out(size, tables=["S.T"]) == {1: "over", 2: "no_arg", 3: "blocked"}
    many = Group("후보", [], [({"query_id": i, "query_name": "q"}, Verdict("no_arg", None, "x")) for i in range(1, PAGE + 3)])
    shown = render_groups([many], 1)
    assert f"제외 {PAGE + 2}건" in shown and f"- {PAGE} q:" in shown and f"- {PAGE + 1} q:" not in shown and "외 2건" in shown, shown
    con.close()


def _selfcheck_detail() -> None:
    fs = {"system": "WINUS", "screen_code": "FS852001", "screen_name": "펀드별수익률"}

    def shown(q, with_sql=True, sizes=Sizes()):
        return render_detail(q, sizes, with_sql)

    plain = _row(7, query_name="기준일", sql="SELECT 1 FROM T", arguments=[
        {"name": "오늘", "kind": "스칼라", "format": "yyyymmdd"}, {"name": "codes", "kind": "목록", "max_items": 30, "format": "code"}])
    d = shown(plain)
    assert "## id 7 · 기준일" in d and "- 인자: `오늘`(스칼라, 형식 yyyymmdd), `codes`(목록, 최대 30개, 형식 code)" in d, d
    assert "```sql\nSELECT 1 FROM T\n```" in d, d
    assert not any(w in d for w in ("SQL 해석", "호출 불가 사유", "테이블 쿼리", "출력 컬럼", "기간:", "화면")), d
    assert "SELECT" not in shown(plain, with_sql=False)
    assert "- 인자: 없음" in shown({**plain, "arguments": []})
    d = shown({**plain, "sql_analysis": "구문 분석 실패", "problems": ["개수 조건이 둘"]})
    assert "- SQL 해석: 구문 분석 실패" in d and "- 호출 불가 사유: 개수 조건이 둘" in d and "- 요청 횟수: 호출 불가" in d, d
    table = {**plain, "type": "WINUS", "columns": ["펀드코드", "평가금액"], "table_query_problems": ["폭 조건 없음"],
             "periods": [{"start": "from_dt", "end": "to_dt", "max_days_between": 31}]}
    d = shown(table)
    assert "- 종류: 테이블 쿼리(WINUS)" in d and "- 출력 컬럼: 펀드코드, 평가금액" in d, d
    assert "- 기간: `from_dt`~`to_dt`, 종료일 − 시작일 최대 31일" in d and "- 호출 불가 사유: 폭 조건 없음" in d, d
    assert "- 출력 컬럼: 알 수 없음" in shown({**table, "columns": None})
    bare = {k: v for k, v in table.items() if k not in ("type", "periods", "problems", "sql_analysis", "screens", "table_query_problems")}
    assert "- 종류: 테이블 쿼리\n" in shown(bare), "빠진 항목은 줄을 생략한다"
    # 인자 표에 적힌 인자는 형식과 설명이 붙는다. 설명이 있으면 인자마다 한 줄로 낸다
    noted = {**plain, "screens": [fs], "arguments": [
        {"name": "오늘", "kind": "스칼라", "format": "yyyymmdd"},
        {"name": "codes", "kind": "목록", "max_items": 30, "format": "code", "note": "내부코드, 3자리"}]}
    d = shown(noted)
    assert "- 화면: WINUS FS852001 펀드별수익률" in d, d
    assert "- 인자:\n  - `오늘`(스칼라, 형식 yyyymmdd)\n  - `codes`(목록, 최대 30개, 형식 code): 내부코드, 3자리" in d, d
    # 전체를 뜻하는 값은 DBGateway 가 거절하므로 인자 줄에 알린다. 설명이 없어도 인자마다 한 줄로 낸다
    blocked = {**plain, "arguments": [
        {"name": "t_fund", "kind": "스칼라", "format": "fund_code", "blocked_values": ["0000"]},
        {"name": "sabun", "kind": "스칼라", "format": "emp_id", "note": "사번", "blocked_values": ["00000", "Y"]}]}
    d = shown(blocked, sizes=Sizes({"fund_code": 60}))
    assert "- 인자:\n  - `t_fund`(스칼라, 형식 fund_code): `0000`(전체) 보낼 수 없음\n" in d, d
    assert "  - `sabun`(스칼라, 형식 emp_id): 사번. `00000`·`Y`(전체) 보낼 수 없음" in d, d
    assert "- 요청 횟수: 60회 (emp_id 개수 미지정). 50회 초과: 보내지 않음" in d, d


def _selfcheck_main() -> None:
    import io
    global get_manifest
    asked: list = []
    funds = {"name": "fund_ids", "kind": "목록", "format": "fund_code", "max_items": 30}
    day = {"name": "dt", "kind": "스칼라", "format": "yyyymmdd"}
    long = "가" * 130
    rows = [*(_row(i, query_name=f"이름{i}", description=long + "순자산", tables=["S.A"], sql="SELECT 비밀") for i in range(1, 26)),
            _row(30, tables=["S.B"], arguments=[{"name": "x", "kind": "스칼라"}]), _row(188, tables=["S.C"], arguments=[day, funds]),
            _row(199, tables=["S.C"], problems=["개수 조건이 둘"]),
            _row(168, tables=["S.C"], columns=["FUND_ID"], table_query_problems=[], arguments=[])]
    reply = {"rows": rows}

    def fake(key, etag):
        asked.append(etag)
        return (304, None, None) if etag else (200, {"queries": reply["rows"]}, '"a"')

    def run(*argv, code=0):
        out, err, real = *(io.TextIOWrapper(io.BytesIO(), encoding="utf-8") for _ in range(2)), (sys.argv, sys.stdout, sys.stderr)
        sys.argv, sys.stdout, sys.stderr = ["fetch_manifest.py", *argv], out, err
        ended = 0
        try:
            main()
        except SystemExit as e:
            ended = e.code
        finally:
            sys.argv, sys.stdout, sys.stderr = real
        text = []
        for stream in (out, err):
            stream.flush()
            text.append(stream.buffer.getvalue().decode("utf-8").replace("\r\n", "\n"))
        assert ended == code or (code == "멈춤" and isinstance(ended, str)), (argv, ended, text)
        return (ended if code == "멈춤" else text[0]), text[1]

    get_manifest = fake
    # 조건 없는 실행은 키와 최신 여부를 확인한다
    key = os.environ.pop(KEY_ENV)
    assert "접근 키 없음" in run(code="멈춤")[0] and asked == [], "키가 없으면 요청하지 않는다"
    os.environ[KEY_ENV] = key
    out, _ = run()
    assert f"매니페스트 확인됨: 쿼리 {len(rows)}건" in out and "--table" in out and "이름1" not in out and asked == [None], (out, asked)
    run()
    run("--refresh")
    assert asked == [None, '"a"', None], asked
    # 후보
    out, _ = run("--table", "S.A")
    assert "25건 중 1~20" in out and "--from 21" in out and "이름20" in out and "이름21" not in out, out
    assert long[:120] + "…" in out and long[:121] not in out and "비밀" not in out and "승인" in out and "S.A" in out, out
    out, _ = run("--table", "S.A", "--from", "21")
    assert "25건 중 21~25" in out and "이름25" in out and "이름20" not in out, out
    assert "더 없음" in run("--table", "S.A", "--from", "26")[0]
    out, _ = run("--table", "S.A", "S.C", "--from", "21")
    assert out.count("더 없음") == 2 and "25건 중 21~25" in out and "제외" not in out, out
    # 횟수와 제외 사유
    sized = ("--count", "fund_code=100", "--days", "31")
    out, _ = run("--table", "S.C", *sized)
    assert "where 확인 1회" in out and "제외 2건" in out and "188" in out and "124회" in out and "199" in out and "개수 조건이 둘" in out, out
    assert "인자 없음: fund_code" in run("--table", "S.A", *sized)[0] and "계산 필요" in run("--table", "S.B", *sized)[0]
    assert "20회" in run("--table", "S.C", "--count", "fund_code=100", "--days", "5")[0]
    assert "fund_code 개수 미지정" in run("--table", "S.C")[0]
    assert "후보 없음" in run("--text", "없는말")[0]
    assert "25건" in run("--text", "순자산")[0] and "2건 중" in run("--arg", "fund_ids", "--screen", "설명")[0]
    # 상세와 이름
    out, _ = run("--query", "188", *sized)
    assert "124회. 50회 초과: 보내지 않음" in out and "```sql" in out and "테이블 쿼리" not in out, out
    out, _ = run("--detail", "1")
    assert long + "순자산" in out and "비밀" not in out, out
    out, err = run("--query", "999", "1", code=1)
    assert "999: 없거나 허용되지 않은 쿼리" in out and "## id 1 ·" in out, out
    out, _ = run("--names")
    assert out.splitlines()[0] == "1 이름1" and len(out.splitlines()) == len(rows), out
    # 같은 옵션을 반복해도 앞의 값을 잃지 않는다
    assert "## id 1 ·" in run("--detail", "1", "--detail", "2")[0] and "S.A" in run("--table", "S.A", "--table", "S.C")[0].split("## ")[2]
    assert "fund_code=x" in run("--table", "S.C", "--count", "fund_code=x", "--count", "fund_code=1", code="멈춤")[0], "반복한 --count 를 모두 본다"
    # 잘못된 실행
    for argv in (("--query", "1", "--text", "x"), ("--names", "--detail", "1"), ("--days", "0", "--text", "x"), ("--from", "0", "--text", "x"),
                 ("--days", "3")):
        run(*argv, code=2)
    assert "fund_code" in run("--text", "x", "--count", "fund=1", code="멈춤")[0]
    # 경고는 표준 출력 첫 줄과 표준 오류에 낸다
    broken = _row(40)
    del broken["sql"]
    reply["rows"] = [*rows, broken]
    out, err = run("--names", "--refresh")
    assert out.startswith("> **경고: 형식이 달라 읽지 못한 쿼리 1건: 40") and "경고: " in err, (out[:200], err)


def _selfcheck_registry() -> None:
    """실제 winreg 경로. 쓰지 않는 이름으로 값을 잠깐 만들었다 지우므로 사용자의 접근 키는 건드리지 않는다."""
    global KEY_ENV
    if sys.platform != "win32":
        return
    import winreg
    saved_name, KEY_ENV = KEY_ENV, "KW_SEARCHING_WINUS_SELFCHECK"
    try:
        assert registry_key() == "", "값이 없으면 OSError 를 삼키고 빈 문자열"
        with winreg.OpenKey(winreg.HKEY_CURRENT_USER, "Environment", 0, winreg.KEY_SET_VALUE) as k:
            winreg.SetValueEx(k, KEY_ENV, 0, winreg.REG_SZ, " kwam_probe \n")
        assert registry_key() == "kwam_probe", "앞뒤 공백·줄바꿈을 지운 값"
    finally:
        with winreg.OpenKey(winreg.HKEY_CURRENT_USER, "Environment", 0, winreg.KEY_SET_VALUE) as k:
            try:
                winreg.DeleteValue(k, KEY_ENV)
            except OSError:
                pass
        KEY_ENV = saved_name


def _selfcheck_key_and_http() -> None:
    """접근 키와 DBGateway 응답 처리. 실제 브라우저가 열리지 않게 webbrowser.open 을 바꾸고, 가짜 서버로 응답을 만든다."""
    import http.server
    import threading
    global GATEWAY, OPEN_BROWSER, registry_key
    opened, paths = [], []
    webbrowser.open = lambda url: opened.append(url) or True
    registry = {"key": ""}  # 레지스트리 대신 쓴다. Windows 에서 실행해도 사용자의 실제 레지스트리를 읽지 않는다
    registry_key = lambda: registry["key"]  # noqa: E731

    # 다음 요청에 낼 응답. seen 은 받은 If-None-Match 다
    reply = {"status": 200, "body": b"", "to": "", "cut": False}
    seen = []
    ok_body = json.dumps({"queries": [{"query_id": 9}]}).encode()

    class Gateway(http.server.BaseHTTPRequestHandler):
        def do_GET(self):
            paths.append(self.path)
            seen.append(self.headers.get("If-None-Match"))
            if reply["to"] and self.path == MANIFEST_PATH:
                self.send_response(302)
                self.send_header("Location", reply["to"].replace("PORT", str(self.server.server_address[1])))
                self.end_headers()
                return
            if reply["status"] == 200 and seen[-1] == '"a1"':
                self.send_response(304)
                self.end_headers()
                return
            body = reply["body"] if reply["status"] == 200 else \
                json.dumps({"kind": "신원 거절", "code": "unidentified", "detail": "폐기된 키"}, ensure_ascii=False).encode()
            self.send_response(reply["status"])
            self.send_header("ETag", '"a1"')
            self.send_header("Content-Length", str(len(body) + (100 if reply["cut"] else 0)))
            self.end_headers()
            self.wfile.write(body)

        def log_message(self, *a):
            pass

    server = http.server.HTTPServer(("127.0.0.1", 0), Gateway)
    threading.Thread(target=server.serve_forever, daemon=True).start()
    GATEWAY = f"http://127.0.0.1:{server.server_port}"

    def raises(kind, call):
        try:
            call()
        except kind:
            return
        raise AssertionError(f"{kind.__name__} 이 나야 한다")

    ask = lambda etag=None: get_manifest("kwam_x", etag)  # noqa: E731

    try:
        reply["body"] = ok_body
        # 키가 없으면 DBGateway 를 부르지 않고 화면을 알린다. 열었는지는 문구로 구분한다
        os.environ.pop(KEY_ENV, None)
        OPEN_BROWSER = True
        _stops(access_key, f"접근 키 없음: 환경 변수 {KEY_ENV}", "브라우저로 열림", str(KEY_STEPS))
        assert KEY_STEPS.is_file(), f"안내가 가리키는 순서 문서가 스킬에 없음: {KEY_STEPS}"
        assert opened == [KEY_PAGE] and paths == [], (opened, paths)
        OPEN_BROWSER = False
        _stops(access_key, "브라우저로 열지 못함", KEY_PAGE)
        assert opened == [KEY_PAGE], opened
        # 레지스트리에는 있는데 이 창에 없으면 발급 화면을 열지 않고 창을 다시 열라고 한다
        OPEN_BROWSER = True
        registry["key"] = "kwam_new"
        msg = _stops(access_key, "접근 키는 설정됨: 이 창에는 아직 반영되지 않음", "창을 모두 닫고", "키를 다시 발급하지 않음")
        assert "kwam_new" not in msg and opened == [KEY_PAGE] and paths == [], (msg, opened, paths)
        OPEN_BROWSER = False
        registry["key"] = ""
        os.environ[KEY_ENV] = " kwam_x\n"
        # 최신이면 본문 없이 304, 아니면 본문과 ETag
        assert ask() == (200, {"queries": [{"query_id": 9}]}, '"a1"') and seen[-1] is None, seen
        assert ask('"a1"') == (304, None, None) and seen[-1] == '"a1"', seen
        reply["body"] = b"<html>"
        assert ask() == (200, None, '"a1"'), "JSON 이 아니면 형식이 다른 것으로 본다"
        reply["body"] = ok_body
        # 같은 호스트의 리다이렉트는 따라가고, 다른 호스트로는 접근 키를 보내지 않는다
        paths.clear()
        reply["to"] = "/moved"
        assert ask()[0] == 200 and paths == [MANIFEST_PATH, "/moved"], paths
        reply["to"] = "http://localhost:PORT/stolen"
        _stops(ask, "다른 호스트로의 리다이렉트 거절", "/stolen")
        assert "/stolen" not in paths, paths
        reply["to"] = ""
        reply["status"] = 400
        _stops(ask, "DBGateway 거절(400): 폐기된 키")
        # 401 은 DBGateway 의 사유를 올린다
        reply["status"] = 401
        _stops(ask, "DBGateway 신원 거절(401): 폐기된 키")
        # 401 인데 레지스트리에 다른(재발급한) 키가 있으면 이 창에 이전 키가 남은 것으로 보고 발급 화면을 열지 않는다
        OPEN_BROWSER = True
        registry["key"] = "kwam_new"
        msg = _stops(ask, "새 접근 키가 설정됨", "창을 모두 닫고", f"{KEY_PAGE}에서 재발급")
        assert "키를 다시 발급하지 않음" not in msg and opened == [KEY_PAGE], (msg, opened)
        registry["key"] = "kwam_x"  # 같은 키가 거절되면 키 자체의 문제다
        _stops(ask, "DBGateway 신원 거절(401): 폐기된 키", "브라우저로 열림")
        assert opened == [KEY_PAGE, KEY_PAGE], opened
        OPEN_BROWSER = False
        registry["key"] = ""
        # 그 밖의 상태와 끊긴 연결은 저장된 매니페스트로 넘어갈 수 있다
        for status in (403, 404, 429, 500, 503):
            reply["status"] = status
            raises(Unreachable, ask)
        reply.update(status=200, cut=True)
        raises(Unreachable, ask)
        reply["cut"] = False
        here, GATEWAY = GATEWAY, "http://127.0.0.1:9"
        raises(Unreachable, ask)
        GATEWAY = here
        import io
        plain = urllib.error.HTTPError(GATEWAY, 500, "x", {}, io.BytesIO(b"{}"))
        assert http_refusal(plain, "kwam_x") is None, "401·3xx 밖의 상태는 호출한 쪽이 처리한다"
    finally:
        server.shutdown()
        server.server_close()


def at_least_one(text: str) -> int:
    if not text.isdecimal() or int(text) < 1:
        raise argparse.ArgumentTypeError(f"1 이상의 정수가 아님: {text}")
    return int(text)


def parser() -> argparse.ArgumentParser:
    p = argparse.ArgumentParser(description="DBGateway 매니페스트에서 쿼리 후보를 찾거나 고른 쿼리의 상세를 낸다.")
    p.add_argument("--table", nargs="+", action="extend", default=[], metavar="이름", help="이 테이블·뷰·함수를 쓰는 쿼리")
    p.add_argument("--screen", nargs="+", action="extend", default=[], metavar="화면", help="화면번호나 화면명의 일부. 띄어쓰기와 순서는 보지 않는다")
    p.add_argument("--text", nargs="+", action="extend", default=[], metavar="검색어", help="이름·설명·화면명·테이블·컬럼·인자에서 찾을 말")
    p.add_argument("--arg", nargs="+", action="extend", default=[], metavar="인자", help="이 인자 이름이나 형식을 받는 쿼리")
    p.add_argument("--detail", nargs="+", action="extend", type=int, default=[], metavar="id", help="SQL 을 뺀 상세")
    p.add_argument("--query", nargs="+", action="extend", type=int, default=[], metavar="id", help="SQL 을 포함한 상세")
    p.add_argument("--names", action="store_true", help="모든 쿼리의 id 와 이름")
    p.add_argument("--count", nargs="+", action="extend", default=[], metavar="형식=개수", help="넣을 값의 개수. 예: fund_code=100")
    p.add_argument("--days", type=at_least_one, metavar="N", help="이어진 기간의 일수")
    p.add_argument("--dates", type=at_least_one, metavar="N", help="날짜의 개수")
    p.add_argument("--months", type=at_least_one, metavar="N", help="월의 개수")
    p.add_argument("--from", dest="start", type=at_least_one, default=1, metavar="N", help="N번째 후보부터")
    p.add_argument("--refresh", action="store_true", help="매니페스트 전체를 다시 받는다")
    p.add_argument("--selfcheck", action="store_true", help=argparse.SUPPRESS)
    return p


def main() -> None:
    # Windows 에서 출력이 파이프로 나가면 파이썬은 CP949 로 쓰고, 설명의 '−' 같은 문자에서 멈춘다.
    # --help 와 인자 오류도 이 설정을 거치도록 인자를 해석하기 전에 둔다.
    sys.stdout.reconfigure(encoding="utf-8")
    sys.stderr.reconfigure(encoding="utf-8")
    options = parser()
    args = options.parse_args()
    if args.selfcheck:
        _selfcheck()
        print("selfcheck ok")
        return
    searching = bool(args.table or args.screen or args.text or args.arg)
    chosen = args.detail or args.query
    if sum(map(bool, (searching, args.detail, args.query, args.names))) > 1:
        options.error("검색 옵션, --detail, --query, --names 는 하나씩만 쓴다")
    sized = bool(args.count or args.days or args.dates or args.months)
    if sized and not (searching or chosen):
        options.error("개수 옵션은 검색 옵션이나 --detail·--query 와 함께 쓴다")
    con, warnings = load(access_key(), args.refresh)
    rows, more = items(con)
    for warning in [*warnings, *more]:
        print(f"경고: {warning}", file=sys.stderr)
        print(f"> **경고: {warning}**\n")
    known = {f for (f,) in con.execute("SELECT DISTINCT format FROM query_argument WHERE format IS NOT NULL")}
    sizes = Sizes(parse_counts(args.count, known), args.days, args.dates, args.months)
    absent = []
    if searching:
        print(render_groups(search(con, sizes, args.table, " ".join(args.screen), args.text, args.arg), args.start))
    elif chosen:
        found = {q["query_id"]: q for q in rows}
        absent = [i for i in chosen if i not in found]
        for i in chosen:
            print(f"## id {i}: 없거나 허용되지 않은 쿼리\n" if i in absent else render_detail(found[i], sizes, bool(args.query)))
    elif args.names:
        print(render_names(rows))
    else:
        print(f"매니페스트 확인됨: 쿼리 {len(rows)}건\n\n{options.format_help()}")
    con.close()
    if absent:
        raise SystemExit(1)


if __name__ == "__main__":
    main()
