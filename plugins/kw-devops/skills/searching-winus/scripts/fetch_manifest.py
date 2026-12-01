"""DBGateway 에서 쿼리 목차나 고른 쿼리의 상세를 받아 표준 출력에 낸다.

인자 없이 실행하면 목차를 승인 쿼리와 테이블 쿼리 두 표로 낸다(id·이름·설명·사용 테이블, 테이블 쿼리는 종류도).
--query 뒤에 쿼리 id 를 주면 그 쿼리들의 이름·설명·사용 테이블·인자·등록된 SQL 을 내고, 테이블 쿼리면 기간과
출력 컬럼도 낸다. 목차에는 SQL 과 출력 컬럼이 없고, 둘은 고른 id 만 DBGateway 에 묻는다. 쓰지 않을 쿼리의 SQL 까지
사용자 PC 에 받지 않고, 컬럼이 수백 개인 테이블 쿼리로 목차가 길어지지 않게 하려고 나눴다.

요청마다 환경 변수 KIWOOM_ACCESS_KEY 의 접근 키를 함께 보낸다. 키가 없거나 DBGateway 가 키를 거절하면
접근 키 화면을 알리고(Windows 에서는 브라우저로 열고) 멈춘다. 오래된 목차 복사본으로 건너뛰지 않는다.
다만 Windows 레지스트리(HKCU\\Environment)에는 키가 있는데 이 프로그램의 환경 변수에 없거나 이전 키가 남았으면,
발급 화면 대신 창을 모두 닫고 다시 열라고 안내하고 멈춘다. 레지스트리 값은 확인에만 쓰고 요청에는 쓰지 않는다.

목차는 ~/.claude/cache/searching-winus/manifest_index.json 에 받은 키의 확인값과 함께 남긴다. DBGateway 는
사람마다 허용된 쿼리만 목차에 포함하므로, 키가 다른 복사본은 없는 것으로 본다. 한 시간이 지나지 않은 복사본이
있으면 DBGateway 를 부르지 않고 그것을 쓴다. 목차를 못 받았는데 복사본이 오래됐으면 오래된 것을 쓰되 첫 줄에
그렇게 적는다. 복사본이 아예 없으면 멈춘다. SQL 은 남기지 않는다.

표준 라이브러리만 쓴다. 사내 SDK 는 비공개 저장소에 있어 사용자 PC 에서 설치하지 못한다.

사용: python scripts/fetch_manifest.py [--query id ...]
"""
import argparse
import hashlib
import http.client
import json
import os
import sys
import tempfile
import time
import urllib.error
import urllib.parse
import urllib.request
import webbrowser
from pathlib import Path

TTL_SECONDS = 3600
GATEWAY = os.environ.get("QUERY_GATEWAY_URL", "http://192.7.9.45:9101")
KEY_ENV = "KIWOOM_ACCESS_KEY"
KEY_PAGE = "http://192.7.9.45:3000/#access-key"
# 발급 · 등록 순서. managing-sandbox 도 이 종료 문구를 쓰므로 어느 스킬의 문서인지 경로로 알린다.
KEY_STEPS = Path(__file__).resolve().parent.parent / "access-key.md"
# 승인 쿼리와 테이블 쿼리의 목차는 따로 있다(Kiwoom-DBgateway ADR-0054). 상세는 테이블 쿼리여도 승인 쿼리 경로가 답한다.
QUERIES_PATH = "/winus/manifest/queries"
TABLES_PATH = "/winus/manifest/tables"
MANIFEST_PATH = "/winus/manifest"
SQL_OK = "정상"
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


OPENER = urllib.request.build_opener(SameHostRedirect)
CONFIG_DIR = Path(os.environ.get("CLAUDE_CONFIG_DIR") or Path.home() / ".claude")
CACHE = CONFIG_DIR / "cache" / "searching-winus" / "manifest_index.json"
# 이전 버전이 MongoDB 에서 받아 남긴 복사본이다. 쿼리 전체의 SQL 이 들어 있어 보이는 대로 지운다.
OLD_CACHE = CACHE.with_name("query_index.json")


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
    """환경 변수의 접근 키. 없으면 DBGateway 에 묻지 않고, 목차 복사본도 내지 않고 멈춘다."""
    key = os.environ.get(KEY_ENV, "").strip()
    if key:
        return key
    if registry_key():
        raise not_applied("접근 키는 설정됨: 이 창에는 아직 반영되지 않음")
    raise key_refused(f"접근 키 없음: 환경 변수 {KEY_ENV}")


def key_tag(key: str) -> str:
    """목차 복사본이 어느 키로 받은 것인지 가리키는 확인값. 키 원문은 남기지 않는다."""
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
            raise SystemExit(f"DBGateway 가 거절했다: {refusal_detail(e)}")
        raise Unreachable(f"HTTP {e.code}")
    except (OSError, http.client.HTTPException) as e:
        raise Unreachable(f"{type(e).__name__}: {e}")
    try:
        return 200, json.loads(body), new
    except ValueError:
        return 200, None, new


def get(path: str) -> dict:
    """DBGateway GET. 400·401·3xx 는 DBGateway 앞에서 판정이 끝난 응답이라 오래된 복사본으로 건너뛰지 않고 멈춘다."""
    key = access_key()
    request = urllib.request.Request(GATEWAY + path, headers={"Authorization": f"Bearer {key}"})
    try:
        with OPENER.open(request, timeout=30) as r:
            return json.load(r)
    except urllib.error.HTTPError as e:
        refused = http_refusal(e, key)
        if refused:
            raise refused
        if e.code != 400:
            raise
        raise SystemExit(f"DBGateway 가 거절했다: {refusal_detail(e)}")


def fetch_index() -> dict[str, list[dict]]:
    """두 목차. 한쪽만 받으면 다른 쪽 쿼리가 없는 것처럼 보이므로 둘 다 받아야 성공이다."""
    index = {"queries": get(QUERIES_PATH)["queries"], "tables": get(TABLES_PATH)["queries"]}
    if not (index["queries"] or index["tables"]):
        raise ValueError("DBGateway 목차가 비어 있다")
    return index


def cache_age() -> float | None:
    """복사본을 받은 지 몇 초 지났는가. 복사본이 없으면 None."""
    try:
        return time.time() - CACHE.stat().st_mtime
    except FileNotFoundError:
        return None


def read_cache(tag: str) -> dict[str, list[dict]] | None:
    """이 키(확인값 tag)로 받은 복사본의 두 목차. 다른 키로 받았거나 이전 형식(키가 없음, 테이블 목차가 없음)이면 None."""
    try:
        saved = json.loads(CACHE.read_text(encoding="utf-8"))
    except (FileNotFoundError, ValueError):
        return None
    if not (isinstance(saved, dict) and saved.get("key") == tag and "tables" in saved):
        return None
    return {"queries": saved["queries"], "tables": saved["tables"]}


def manifest(key: str, fetch=fetch_index) -> tuple[dict[str, list[dict]], str | None]:
    """(두 목차, 경고). 경고가 있으면 오래된 복사본을 낸 것이다. key 는 접근 키이고 확인값만 복사본에 남긴다."""
    OLD_CACHE.unlink(missing_ok=True)
    tag = key_tag(key)
    age = cache_age()
    cached = read_cache(tag) if age is not None else None
    if cached is not None and age < TTL_SECONDS:
        return cached, None
    try:
        index = fetch()
    except Exception as e:
        detail = f"{type(e).__name__}: {e}"
        if cached is None:
            raise SystemExit(f"쿼리 목차를 받지 못했고 이 키로 받은 복사본도 없다. 사내망인지 확인한다. {detail}")
        return cached, f"DBGateway 에서 목차를 받지 못해 {age / 3600:.1f}시간 지난 복사본을 쓴다: {detail}"
    CACHE.parent.mkdir(parents=True, exist_ok=True)
    # 다른 세션이 반쯤 쓴 복사본을 읽지 않도록 임시 파일에 쓴 뒤 바꿔 끼운다. Windows 에서는 그 순간
    # 다른 세션이 복사본을 열고 있으면 교체가 거부되는데, 복사본은 다음 실행에 다시 받으면 되므로 건너뛴다.
    tmp = CACHE.with_name(f"{CACHE.name}.{os.getpid()}.tmp")
    tmp.write_text(json.dumps({"key": tag, **index}, ensure_ascii=False), encoding="utf-8")
    try:
        os.replace(tmp, CACHE)
    except OSError:
        tmp.unlink(missing_ok=True)
    return index, None


def cell(text: str) -> str:
    return text.replace("|", "\\|").replace("\n", " ")


def screens(q: dict) -> str:
    """쿼리가 쓰이는 화면. DBGateway 가 화면 표를 싣기 전의 응답에는 칸이 없다."""
    return ", ".join(f"{sc['system']} {sc['screen_code']} {sc['screen_name']}" for sc in q.get("screens") or [])


def render_index(index: dict[str, list[dict]]) -> str:
    tables = index["tables"]
    # DBGateway 는 스킬이 테이블 목차를 읽기 전까지 WFS 테이블 쿼리를 승인 쿼리 목차에도 싣는다. 한 번만 보이게 뺀다.
    table_ids = {q["query_id"] for q in tables}
    queries = [q for q in index["queries"] if q["query_id"] not in table_ids]
    lines = ["# DBGateway 쿼리 목차", "", "## 승인 쿼리", "", "| id | 이름 | 화면 | 설명 | 사용 테이블 |", "|---|---|---|---|---|"]
    lines += [f"| {q['query_id']} | {cell(q['query_name'])} | {cell(screens(q))} | {cell(q['description'])}"
              f" | {cell(', '.join(q['tables']))} |" for q in queries] or ["| (없음) | | | | |"]
    lines += ["", "## 테이블 쿼리", "", "| id | 이름 | 종류 | 화면 | 설명 | 사용 테이블 |", "|---|---|---|---|---|---|"]
    lines += [f"| {q['query_id']} | {cell(q['query_name'])} | {q['type']} | {cell(screens(q))} | {cell(q['description'])}"
              f" | {cell(', '.join(q['tables']))} |" for q in tables] or ["| (없음) | | | | | |"]
    return "\n".join(lines)


def render_argument(a: dict) -> str:
    """인자 하나. 형식과 설명은 DBGateway 가 인자 표에 적힌 인자에만, 보낼 수 없는 값은 펀드·사번 같은 인자에만 싣는다."""
    parts = [a["kind"], *([f"최대 {a['max_items']}개"] if a.get("max_items") else []),
             *([f"형식 {a['format']}"] if a.get("format") else [])]
    blocked = "·".join(f"`{v}`" for v in a.get("blocked_values", []))
    tail = [*([a["note"]] if a.get("note") else []), *([f"{blocked}(전체) 보낼 수 없음"] if blocked else [])]
    return f"`{a['name']}`({', '.join(parts)})" + (f": {'. '.join(tail)}" if tail else "")


def render_detail(q: dict) -> str:
    lines = [f"## id {q['query_id']} · {q['query_name']}", "", f"- 설명: {q['description']}",
             f"- 사용 테이블: {', '.join(q['tables'])}"]
    if screens(q):
        lines.append(f"- 화면: {screens(q)}")
    # 테이블 쿼리의 상세에만 종류가 있다.
    if "type" in q:
        lines.append(f"- 종류: 테이블 쿼리({q['type']})")
    # 설명이 붙으면 인자마다 한 줄로 낸다. 설명이 쉼표를 품어 한 줄로 이으면 인자 경계가 흐려진다.
    if any(a.get("note") or a.get("blocked_values") for a in q["arguments"]):
        lines += ["- 인자:", *(f"  - {render_argument(a)}" for a in q["arguments"])]
    else:
        lines.append(f"- 인자: {', '.join(render_argument(a) for a in q['arguments']) or '없음'}")
    lines += [f"- 기간: `{p['start']}`~`{p['end']}`, 종료일 − 시작일 최대 {p['max_days_between']}일"
              for p in q.get("periods", [])]
    if "type" in q:
        columns = q.get("columns")
        lines.append(f"- 출력 컬럼: {', '.join(columns)}" if columns else "- 출력 컬럼: 알 수 없음(SQL 이 `*`)")
    if q["sql_analysis"] != SQL_OK:
        lines.append(f"- SQL 해석: {q['sql_analysis']}")
    problems = [*q["problems"], *q.get("table_query_problems", [])]
    if problems:
        lines.append(f"- 부를 수 없음: {' / '.join(problems)}")
    return "\n".join(lines + ["- 등록된 SQL:", "", "```sql", q["sql"], "```", ""])


def _selfcheck() -> None:
    import shutil
    global CACHE, OLD_CACHE
    # 사용자의 실제 복사본과 섞이지 않게 빈 임시 폴더를 쓴다.
    saved = CACHE, OLD_CACHE
    CACHE = Path(tempfile.mkdtemp()) / "manifest_index.json"
    OLD_CACHE = CACHE.with_name("query_index.json")
    boom = lambda: (_ for _ in ()).throw(RuntimeError("끊김"))
    wfs = {"query_id": 3, "query_name": "다", "description": "셋", "tables": ["T_D"]}
    new = {"queries": [{"query_id": 1, "query_name": "가", "description": "설명 | 하나", "tables": ["T_A", "T_B"]}, wfs],
           "tables": [{**wfs, "type": "WFS", "columns": ["C1"]}]}
    other = {"queries": [{"query_id": 2, "query_name": "나", "description": "둘", "tables": ["T_C"]}], "tables": []}
    try:
        OLD_CACHE.write_text("{}", encoding="utf-8")
        assert manifest("kwam_a", lambda: new) == (new, None), "복사본이 없으면 받아서 낸다"
        assert not OLD_CACHE.exists(), "이전 복사본은 지운다"
        assert "kwam_a" not in CACHE.read_text(encoding="utf-8"), "키 원문은 복사본에 남기지 않는다"
        assert manifest("kwam_a", lambda: other) == (new, None), "같은 키의 복사본이 한 시간 안이면 받지 않는다"
        assert manifest("kwam_b", lambda: other) == (other, None), "다른 키로 받은 복사본은 다시 받는다"
        os.utime(CACHE, (0, 0))
        assert manifest("kwam_b", lambda: new) == (new, None), "복사본이 오래되면 다시 받는다"
        os.utime(CACHE, (0, 0))
        index, warning = manifest("kwam_b", boom)
        assert (index, bool(warning)) == (new, True), "못 받으면 오래된 복사본을 내고 알린다"
        try:
            manifest("kwam_c", boom)
        except SystemExit:
            pass
        else:
            raise AssertionError("다른 키로 받은 복사본은 못 받았을 때도 내지 않는다")
        CACHE.write_text(json.dumps(new["queries"]), encoding="utf-8")  # 키를 남기지 않은 이전 형식
        assert manifest("kwam_b", lambda: other) == (other, None), "이전 형식의 복사본은 다시 받는다"
        # 테이블 목차를 남기지 않은 이전 형식
        CACHE.write_text(json.dumps({"key": key_tag("kwam_b"), "queries": new["queries"]}), encoding="utf-8")
        assert manifest("kwam_b", lambda: other) == (other, None), "테이블 목차가 없는 복사본은 다시 받는다"
        os.utime(CACHE, (0, 0))
        try:
            manifest("kwam_b", lambda: (_ for _ in ()).throw(SystemExit("DBGateway 가 거절했다: x")))
        except SystemExit as e:
            assert "거절" in str(e), e
        else:
            raise AssertionError("DBGateway 가 거절하면 오래된 복사본으로 건너뛰지 않는다")
        CACHE.unlink()
        try:
            manifest("kwam_b", boom)
        except SystemExit:
            pass
        else:
            raise AssertionError("복사본이 없는데 못 받으면 멈춘다")
        out = render_index(new)
        assert "| 1 | 가 |  | 설명 \\| 하나 | T_A, T_B |" in out, out
        assert out.count("| 3 | 다 |") == 1 and "| 3 | 다 | WFS |  | 셋 | T_D |" in out, "두 목차에 다 있는 쿼리는 테이블 쿼리 표에만 낸다"
        assert "C1" not in out, "출력 컬럼은 목차에 내지 않는다"
        assert "| (없음) | | | | | |" in render_index(other), "테이블 쿼리가 없으면 (없음)"
        # 화면은 화면 표에서 온 칸이다. 화면 번호 · 이름으로 쿼리를 찾을 때 설명 문장 대신 이 칸을 본다
        fs = {"system": "WINUS", "screen_code": "FS852001", "screen_name": "펀드별수익률"}
        fas = {"system": "FAS", "screen_code": "8270", "screen_name": "자금현황"}
        shown = render_index({"queries": [{**new["queries"][0], "screens": [fs, fas]}], "tables": [{**wfs, "type": "WFS",
                              "columns": ["C1"], "screens": [fas]}]})
        assert "| 1 | 가 | WINUS FS852001 펀드별수익률, FAS 8270 자금현황 | 설명 \\| 하나 | T_A, T_B |" in shown, shown
        assert "| 3 | 다 | WFS | FAS 8270 자금현황 | 셋 | T_D |" in shown, shown
        plain = {"query_id": 7, "query_name": "기준일", "description": "d", "tables": ["T"], "sql": "SELECT 1 FROM T",
                 "sql_analysis": SQL_OK, "problems": [],
                 "arguments": [{"name": "오늘", "kind": "스칼라"}, {"name": "codes", "kind": "목록", "max_items": 30}]}
        d = render_detail(plain)
        assert "## id 7 · 기준일" in d and "- 인자: `오늘`(스칼라), `codes`(목록, 최대 30개)" in d, d
        assert "```sql\nSELECT 1 FROM T\n```" in d, d
        assert not any(w in d for w in ("SQL 해석", "부를 수 없음", "종류", "출력 컬럼", "기간")), d
        assert "- 인자: 없음" in render_detail({**plain, "arguments": []})
        d = render_detail({**plain, "sql_analysis": "구문 분석 실패", "problems": ["개수 조건이 둘"]})
        assert "- SQL 해석: 구문 분석 실패" in d and "- 부를 수 없음: 개수 조건이 둘" in d, d
        table = {**plain, "type": "WINUS", "columns": ["펀드코드", "평가금액"], "table_query_problems": ["폭 조건 없음"],
                 "periods": [{"start": "from_dt", "end": "to_dt", "max_days_between": 31}]}
        d = render_detail(table)
        assert "- 종류: 테이블 쿼리(WINUS)" in d and "- 출력 컬럼: 펀드코드, 평가금액" in d, d
        assert "- 기간: `from_dt`~`to_dt`, 종료일 − 시작일 최대 31일" in d and "- 부를 수 없음: 폭 조건 없음" in d, d
        assert "- 출력 컬럼: 알 수 없음" in render_detail({**table, "columns": None})
        # 인자 표에 적힌 인자는 형식과 설명이 붙는다. 설명이 있으면 인자마다 한 줄로 낸다
        noted = {**plain, "screens": [fs], "arguments": [
            {"name": "오늘", "kind": "스칼라", "format": "yyyymmdd"},
            {"name": "codes", "kind": "목록", "max_items": 30, "format": "code", "note": "내부코드, 3자리"}]}
        d = render_detail(noted)
        assert "- 화면: WINUS FS852001 펀드별수익률" in d, d
        assert "- 인자:\n  - `오늘`(스칼라, 형식 yyyymmdd)\n  - `codes`(목록, 최대 30개, 형식 code): 내부코드, 3자리" in d, d
        d = render_detail({**plain, "arguments": [{"name": "오늘", "kind": "스칼라", "format": "yyyymmdd"}]})
        assert "- 인자: `오늘`(스칼라, 형식 yyyymmdd)" in d and "- 화면" not in d, d
        # 전체를 뜻하는 값은 DBGateway 가 거절하므로 인자 줄에 알린다. 설명이 없어도 인자마다 한 줄로 낸다
        blocked = {**plain, "arguments": [
            {"name": "t_fund", "kind": "스칼라", "format": "fund_code", "blocked_values": ["0000"]},
            {"name": "sabun", "kind": "스칼라", "note": "사번", "blocked_values": ["00000", "Y"]}]}
        d = render_detail(blocked)
        assert "- 인자:\n  - `t_fund`(스칼라, 형식 fund_code): `0000`(전체) 보낼 수 없음\n" in d, d
        assert "  - `sabun`(스칼라): 사번. `00000`·`Y`(전체) 보낼 수 없음" in d, d
        _selfcheck_registry()
        _selfcheck_key_and_http()
    finally:
        shutil.rmtree(CACHE.parent, ignore_errors=True)
        CACHE, OLD_CACHE = saved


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
    saved = GATEWAY, OPEN_BROWSER, webbrowser.open, registry_key, os.environ.get(KEY_ENV)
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

    def stops(call, *said):
        try:
            call()
        except SystemExit as e:
            assert all(s in str(e) for s in said), e
            return str(e)
        raise AssertionError(f"멈춰야 한다: {said}")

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
        stops(access_key, f"접근 키 없음: 환경 변수 {KEY_ENV}", "브라우저로 열림", str(KEY_STEPS))
        assert KEY_STEPS.is_file(), f"안내가 가리키는 순서 문서가 스킬에 없음: {KEY_STEPS}"
        assert opened == [KEY_PAGE] and paths == [], (opened, paths)
        OPEN_BROWSER = False
        stops(access_key, "브라우저로 열지 못함", KEY_PAGE)
        assert opened == [KEY_PAGE], opened
        # 레지스트리에는 있는데 이 창에 없으면 발급 화면을 열지 않고 창을 다시 열라고 한다
        OPEN_BROWSER = True
        registry["key"] = "kwam_new"
        msg = stops(access_key, "접근 키는 설정됨: 이 창에는 아직 반영되지 않음", "창을 모두 닫고", "키를 다시 발급하지 않음")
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
        stops(ask, "다른 호스트로의 리다이렉트 거절", "/stolen")
        assert "/stolen" not in paths, paths
        reply["to"] = ""
        reply["status"] = 400
        stops(ask, "DBGateway 가 거절했다: 폐기된 키")
        # 401 은 DBGateway 의 사유를 올린다
        reply["status"] = 401
        stops(ask, "DBGateway 신원 거절(401): 폐기된 키")
        # 401 인데 레지스트리에 다른(재발급한) 키가 있으면 이 창에 이전 키가 남은 것으로 보고 발급 화면을 열지 않는다
        OPEN_BROWSER = True
        registry["key"] = "kwam_new"
        msg = stops(ask, "새 접근 키가 설정됨", "창을 모두 닫고", f"{KEY_PAGE}에서 재발급")
        assert "키를 다시 발급하지 않음" not in msg and opened == [KEY_PAGE], (msg, opened)
        registry["key"] = "kwam_x"  # 같은 키가 거절되면 키 자체의 문제다
        stops(ask, "DBGateway 신원 거절(401): 폐기된 키", "브라우저로 열림")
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
        CACHE.write_text(json.dumps({"key": key_tag("kwam_x"), "queries": [{"query_id": 1}]}), encoding="utf-8")
        os.utime(CACHE, (0, 0))
        reply["status"] = 401
        stops(lambda: manifest("kwam_x", ask), "신원 거절(401)")
        import io
        plain = urllib.error.HTTPError(GATEWAY, 500, "x", {}, io.BytesIO(b"{}"))
        assert http_refusal(plain, "kwam_x") is None, "401·3xx 밖의 상태는 호출한 쪽이 처리한다"
    finally:
        server.shutdown()
        server.server_close()
        GATEWAY, OPEN_BROWSER, webbrowser.open, registry_key, real_key = saved
        os.environ.pop(KEY_ENV, None)
        if real_key is not None:
            os.environ[KEY_ENV] = real_key


def main() -> None:
    # Windows 에서 출력이 파이프로 나가면 파이썬은 CP949 로 쓰고, 목차의 '—'·'−' 에서 멈춘다.
    # --help 와 인자 오류도 이 설정을 거치도록 인자를 해석하기 전에 둔다.
    sys.stdout.reconfigure(encoding="utf-8")
    sys.stderr.reconfigure(encoding="utf-8")
    parser = argparse.ArgumentParser(description="DBGateway 의 쿼리 목차나 고른 쿼리의 상세를 낸다.")
    parser.add_argument("--query", nargs="+", type=int, default=[], metavar="id",
                        help="이 쿼리들의 이름·설명·사용 테이블·인자·등록된 SQL 을 낸다")
    parser.add_argument("--selfcheck", action="store_true", help=argparse.SUPPRESS)
    args = parser.parse_args()
    if args.selfcheck:
        _selfcheck()
        print("selfcheck ok")
        return
    key = access_key()  # 목차 복사본을 내는 경로도 키가 없으면 멈추게 요청보다 먼저 확인한다
    if args.query:
        print("\n".join(render_detail(get(f"{QUERIES_PATH}/{i}")) for i in args.query))
        return
    index, warning = manifest(key)
    if warning:
        print(f"경고: {warning}", file=sys.stderr)
        print(f"> **경고: {warning}**\n")
    print(render_index(index))


if __name__ == "__main__":
    main()
