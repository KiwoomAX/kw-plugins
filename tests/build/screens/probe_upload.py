"""엑셀 템플릿 백엔드의 업로드 흐름(upload.fetch_winus 와 그것을 쓰는 화면 API)을 접근 키 없이 실행해 응답을 JSON 으로 남긴다.

    python probe_upload.py <백엔드 폴더> <결과.json> <저장 폴더> --kwdata-lib <kw-data lib 폴더>

- httpx 의 Client·post·get·request 를 가짜로 바꿔 보낸 요청만 기록한다. 실제 요청은 나가지 않는다.
- 화면 API 는 api.make_router 가 만든 경로의 함수를 이 프로세스에서 직접 부르고, 응답 상태 코드는 fastapi 와 같게 정한다
  (돌려준 값은 200, HTTPException 은 그 상태 코드와 detail, 그 밖의 오류는 500). 검사 PC 에 python-multipart 가 없어도
  경로를 만들 수 있게 fastapi 의 설치 확인 함수만 바꾼다(양식 파일은 함수에 바로 넘기므로 쓰지 않는다).
- 저장소는 템플릿의 file_client.FileClient(PC 폴더의 JSON 파일)를 쓴다. 샌드박스에 요청하지 않는다.
- 검사용 설계(table_plan)는 WINUS 표 하나와 업로드 이력 표만 둔다. 수기 입력 표와 계산 표가 없어 양식 검사와 계산은 바로 통과한다.
- 기록하는 실행:
  direct    키 없이 upload.fetch_winus 를 직접 부른 결과(돌려준 값 또는 낸 오류)
  upload    키 없이 POST /upload(입력 양식은 GET /form 이 만든 파일)
  refetch   키 없이 POST /refetch
  upload_key·refetch_key  키를 두고 같은 흐름을 새 저장 폴더에서 실행(키 없음 실행이 WINUS 조회 단계까지 가는 흐름인지 대조)
- --kwdata-lib: 같은 환경에서 kw-data 원본 gateway.access_key() 가 내는 오류 문구와 발급 화면 주소(KEY_PAGE)를 함께 남긴다.
"""
import importlib.util
import json
import os
import sys
import traceback

backend, out_path, state_dir, *rest = sys.argv[1:]
kwdata_lib = rest[rest.index("--kwdata-lib") + 1] if "--kwdata-lib" in rest else None
backend = os.path.abspath(backend)
sys.path.insert(0, backend)

import io  # noqa: E402

import fastapi.dependencies.utils  # noqa: E402
import httpx  # noqa: E402
from fastapi import HTTPException  # noqa: E402
from starlette.requests import Request  # noqa: E402
from starlette.responses import Response  # noqa: E402

fastapi.dependencies.utils.ensure_multipart_is_installed = lambda: None

STATE = {"kwdata": None, "runs": {}, "error": None}
REQUESTS = []


class Resp:
    status_code = 200
    headers = {}
    text = "{}"

    def json(self):
        return {"rows": [{"a": "1"}], "truncated": False}

    def raise_for_status(self):
        pass


class Client:
    def __init__(self, base_url="", **kw):
        self.base = base_url

    def __enter__(self):
        return self

    def __exit__(self, *a):
        pass

    def close(self):
        pass

    def request(self, method, path, **kw):
        REQUESTS.append(f"{method} {self.base}{path}")
        return Resp()

    def post(self, path, **kw):
        return self.request("POST", path, **kw)

    def get(self, path, **kw):
        return self.request("GET", path, **kw)


def top(method):
    def call(url, **kw):
        REQUESTS.append(f"{method} {url}")
        return Resp()
    return call


httpx.Client = Client
httpx.post, httpx.get = top("POST"), top("GET")
httpx.request = lambda method, url, **kw: top(method)(url, **kw)

DATE = "2026-01-02"
TS = "timestamptz"
PLAN = {
    "excel": "probe",
    "settings": {"date_input": "기준일", "refresh_unit": "일", "allow_today": False},
    "schema": "probe_schema",
    "tables": [
        {"name": "probe__raw__w", "stage": "raw_winus", "description": "검사용 WINUS 표", "editable": False,
         "query_id": 7, "query_args": {"d": "{base_date}"}, "waiting_query": False, "primary_key": [],
         "columns": [{"name": "a", "type": "text"}, {"name": "base_date", "type": "date"},
                     {"name": "base_time", "type": TS}, {"name": "loaded_at", "type": TS}]},
        {"name": "excel_upload", "stage": "common", "description": "엑셀 업로드 이력", "editable": False, "waiting_query": False,
         "primary_key": ["upload_id"],
         "columns": [{"name": n, "type": t} for n, t in (("upload_id", "text"), ("excel", "text"), ("base_date", "date"), ("base_time", TS),
                                                         ("status", "text"), ("kind", "text"), ("uploaded_by", "text"),
                                                         ("started_at", TS), ("finished_at", TS))]},
    ],
}


class Upload:
    """fastapi UploadFile 대신 넘기는 값. 업로드 경로는 file.file.read() 만 쓴다."""

    def __init__(self, data):
        self.file = io.BytesIO(data)
        self.filename = "form.xlsx"


def respond(fn):
    """경로 함수를 부르고 fastapi 가 돌려줄 상태 코드와 응답 내용을 정한다."""
    try:
        got = fn()
    except HTTPException as e:
        return {"status_code": e.status_code, "body": {"detail": e.detail}}
    except Exception as e:  # noqa: BLE001  fastapi 는 처리하지 않은 오류를 500 으로 돌려준다
        return {"status_code": 500, "body": None, "exception": f"{type(e).__name__}: {e}", "module": type(e).__module__,
                "trace": traceback.format_exc(limit=4)[-800:]}
    if isinstance(got, Response):
        try:
            body = json.loads(got.body)
        except ValueError:
            body = f"<{len(got.body)} bytes>"
        return {"status_code": got.status_code, "body": body, "raw": got.body if isinstance(got.body, bytes) else None}
    return {"status_code": 200, "body": got}


def call_api(name, folder, path):
    """화면 API 하나(upload·refetch)를 부르고 상태 코드·응답·보낸 요청을 남긴다."""
    import api
    import file_client
    import store
    import winus

    os.makedirs(folder, exist_ok=True)

    def store_for(request):
        return store.Store(file_client.FileClient(folder, PLAN), PLAN["schema"], PLAN)

    rec = {}
    before = len(REQUESTS)
    try:
        router = api.make_router(PLAN, store_for, winus, lambda tables, day: {}, lambda request: "검사")
        ep = {r.path: r.endpoint for r in router.routes}
        req = Request({"type": "http", "method": "POST", "path": f"/api/probe{path}", "headers": [], "query_string": b""})
        if path == "/upload":
            form = respond(lambda: ep["/form"](request=req, date=DATE))
            data = form.pop("raw", None)
            if form["status_code"] != 200 or not data:
                raise RuntimeError(f"입력 양식을 만들지 못함: {form}")
            rec = respond(lambda: ep["/upload"](request=req, file=Upload(data), date=DATE, confirm=False))
        else:
            rec = respond(lambda: ep["/refetch"](request=req, date=DATE))
        rec.pop("raw", None)
    except BaseException as e:  # noqa: BLE001
        rec = {"probe_error": f"{type(e).__name__}: {e}", "trace": traceback.format_exc(limit=4)[-800:]}
    rec["requests"] = REQUESTS[before:]
    STATE["runs"][name] = rec


os.environ.pop("KIWOOM_ACCESS_KEY", None)
if kwdata_lib:
    spec = importlib.util.spec_from_file_location("kwdata_gateway", os.path.join(kwdata_lib, "gateway.py"))
    g = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(g)
    k = {"key_page": getattr(g, "KEY_PAGE", None)}
    try:
        g.access_key()
        k["key_error"] = None
    except Exception as e:  # noqa: BLE001
        k["key_error"] = {"type": type(e).__name__, "message": str(e)}
    STATE["kwdata"] = k

try:
    import upload
    import winus

    before = len(REQUESTS)
    try:
        rows, failed = upload.fetch_winus(PLAN, winus, DATE, {})
        STATE["runs"]["direct"] = {"rows": rows, "failed": failed}
    except BaseException as e:  # noqa: BLE001
        STATE["runs"]["direct"] = {"exception": f"{type(e).__name__}: {e}", "module": type(e).__module__}
    STATE["runs"]["direct"]["requests"] = REQUESTS[before:]

    call_api("upload", os.path.join(state_dir, "nokey-upload"), "/upload")
    call_api("refetch", os.path.join(state_dir, "nokey-refetch"), "/refetch")
    os.environ["KIWOOM_ACCESS_KEY"] = "key-123"
    os.environ["QUERY_GATEWAY_URL"] = "http://sentinel.invalid/gw"  # 가짜 httpx 가 받는다. 기본 주소를 쓰는 코드도 같은 경로로 요청한다
    call_api("upload_key", os.path.join(state_dir, "key-upload"), "/upload")
    call_api("refetch_key", os.path.join(state_dir, "key-refetch"), "/refetch")
    os.environ.pop("KIWOOM_ACCESS_KEY", None)
    os.environ.pop("QUERY_GATEWAY_URL", None)
except BaseException as e:  # noqa: BLE001
    STATE["error"] = {"type": type(e).__name__, "message": str(e), "trace": traceback.format_exc(limit=4)[-800:]}

with open(out_path, "w", encoding="utf-8") as f:
    json.dump(STATE, f, ensure_ascii=False, indent=1)
