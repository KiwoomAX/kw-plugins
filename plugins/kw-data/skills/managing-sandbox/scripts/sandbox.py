"""DBGateway 샌드박스 경로(/sandbox/*)를 접근 키로 호출한다.

하위 명령마다 DBGateway 경로 하나를 부른다. 테이블·컬럼 이름이 한글이라 요청은 JSON 파일로 받는다. PowerShell 5.1 은
명령 인자의 큰따옴표를 지우고 파이프로 넘긴 한글을 깨뜨리므로, 명령 인자나 표준 입력으로는 받지 않는다.

접근 키 확인과 401·리다이렉트 처리는 같은 플러그인의 searching-winus 스크립트(fetch_manifest)를 그대로 쓴다.
두 스킬이 같은 키와 같은 안내를 쓰게 하기 위해서다.
주소·접근 키·사내 인증서는 fetch_manifest 를 거쳐 이 플러그인의 lib/gateway.py 에서 얻는다.

어떤 요청도 자동으로 다시 보내지 않는다. 거절되면 거절 코드와 다음 행동 한 줄을 내고 멈춘다.

종료 코드: 0 성공, 1 거절·중단, 3 확인 필요(argparse 의 인자 오류 2 와 겹치지 않게).

표준 라이브러리만 쓴다.

사용: python scripts/sandbox.py <하위 명령> ...
"""
import argparse
import http.client
import io
import json
import os
import re
import sys
import tempfile
import urllib.error
import urllib.parse
import urllib.request
import webbrowser
from contextlib import redirect_stderr, redirect_stdout
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "searching-winus" / "scripts"))
import fetch_manifest as gw  # noqa: E402
import record  # noqa: E402

# 같은 코드는 같은 다음 행동이다. 계약에 없는 코드는 kind 로 고른다(Kiwoom-DBgateway ADR-0042).
NEXT_BY_CODE = {
    "write_outcome_unknown": "반영 여부 모름. 같은 요청을 다시 보내지 않고 조회로 확인."
                             " primary key 없는 테이블의 append 였으면 조회로도 확인할 수 없으니 다시 보낼지 사용자에게 물음",
    "sandbox_undecided": "반영 여부 모름. 같은 요청을 다시 보내지 않고 조회로 확인."
                         " primary key 없는 테이블의 append 였으면 조회로도 확인할 수 없으니 다시 보낼지 사용자에게 물음",
    "sandbox_unreachable": "다시 시도하지 않고 사용자에게 알림. 설정 오류일 수 있음",
    "sandbox_busy": "잠시 뒤 사용자가 다시 요청",
    "sandbox_table_busy": "잠시 뒤 사용자가 다시 요청. 다른 사람이 같은 테이블을 고치는 중",
    "sandbox_schema_not_permitted": "이 키로 쓸 수 있는 스키마를 schemas 명령으로 확인",
    "sandbox_privilege_mismatch": "DBGateway 설정 문제. AX팀에 문의",
    "query_timeout": "조건을 좁혀 다시 요청",
    "sandbox_too_large": "조건이나 값을 줄여 다시 요청",
    "body_too_large": "행을 나눠 여러 번 요청",
    "sandbox_schema_full": "스키마 용량이 참. 쓰지 않는 테이블을 정리하거나 AX팀에 문의",
    "invalid_request": "문제 칸을 고쳐 다시 요청",
    "sandbox_invalid_foreign_key": "가리킬 테이블 이름(인덱스 이름이 아닌지)과, 그 테이블의 primary key · 고유 인덱스 · 컬럼 타입을"
                                   " describe 로 확인해 고침",
    "sandbox_unknown_foreign_key": "describe 의 foreign_keys 에서 외래키 이름을 확인해 고침",
    "sandbox_overwrite_referenced": "범위 교체는 다른 테이블이 가리키는 행을 지울 수 없음. 고치려면 insert 의 upsert,"
                                    " 지우려면 delete(확인 단계에 함께 삭제될 행이 나옴)",
    "sandbox_still_referenced": "describe 의 referenced_by 에 나온 테이블에서 alter 의 drop_foreign_key 로 외래키를 먼저 뗌."
                                " 뷰가 가리키면 AX팀에 문의",
    "sandbox_index_in_use": "외래키가 쓰는 인덱스면 가리키는 테이블에서 drop_foreign_key 로 먼저 뗌. UNIQUE 제약이면 AX팀에 문의",
    "no_answer": "쓰기였으면 반영 여부 모름. 같은 요청을 다시 보내지 않고 조회로 확인."
                 " primary key 없는 테이블의 append 였으면 조회로도 확인할 수 없으니 다시 보낼지 사용자에게 물음",
}
NEXT_BY_KIND = {
    "범위 초과 거절": "detail 대로 요청을 고침",
    "혼잡 거절": "잠시 뒤 사용자가 다시 요청",
    "판정 불능": "쓰기였으면 같은 요청을 다시 보내지 않고 조회로 반영 여부를 확인",
    "신원 거절": "이 키로 쓸 수 있는 스키마를 schemas 명령으로 확인",
}


class Refused(Exception):
    """DBGateway 가 거절한 요청. code 는 공개 거절 코드, kind 는 거절 종류다."""

    def __init__(self, code: str, kind: str, detail: str) -> None:
        super().__init__(f"거절({code}): {detail}")
        self.code, self.kind, self.detail = code, kind, detail


def next_action(r: Refused) -> str:
    return NEXT_BY_CODE.get(r.code) or NEXT_BY_KIND.get(r.kind) or "detail 을 사용자에게 그대로 전함"


def read_json(path: str) -> dict | list:
    # PowerShell 5.1 의 Set-Content -Encoding UTF8 은 BOM 을 붙인다.
    return json.loads(Path(path).read_text(encoding="utf-8-sig"))


def call(method: str, path: str, body: dict | None = None) -> dict | None:
    """샌드박스 경로 하나를 부르고 JSON 응답을 돌려준다. 204 면 None. 거절은 Refused 나 SystemExit 로 올린다."""
    key = gw.access_key()
    data = None if body is None else json.dumps(body, ensure_ascii=False).encode()
    headers = {"Authorization": f"Bearer {key}"}
    if data is not None:
        headers["Content-Type"] = "application/json"
    request = urllib.request.Request(gw.GATEWAY + urllib.parse.quote(path), data=data, method=method, headers=headers)
    try:
        with gw.OPENER.open(request, timeout=60) as r:
            raw = r.read()
            return json.loads(raw) if raw else None
    except urllib.error.HTTPError as e:
        refused = gw.http_refusal(e, key)
        if refused:
            raise refused
        raw = e.read().decode("utf-8", "replace")
        try:
            answer = json.loads(raw)
        except ValueError:
            answer = None
        if isinstance(answer, dict) and {"kind", "code", "detail"} <= answer.keys():
            raise Refused(answer["code"], answer["kind"], answer["detail"])
        if e.code == 422 and isinstance(answer, dict) and isinstance(answer.get("detail"), list):
            problems = [f"{'.'.join(str(x) for x in d.get('loc', [])[1:]) or '본문'}: {d.get('msg', '')}"
                        for d in answer["detail"]]
            raise Refused("invalid_request", "형식 오류", "; ".join(problems))
        raise Refused(f"http_{e.code}", "", f"{e.code} {raw[:200]}")
    except (http.client.HTTPException, ConnectionError, TimeoutError) as e:
        # 요청을 보낸 뒤 응답을 받는 중에 끊긴 것이다. urllib 는 보내기 전 단계만 URLError 로 감싼다.
        raise Refused("no_answer", "판정 불능", f"응답을 받지 못함: {type(e).__name__}: {e}")


def order_for_paging(schema: str, table: str) -> list[dict]:
    """페이지를 넘겨도 행이 겹치거나 빠지지 않는 정렬. primary key 가 없으면 모든 컬럼으로 정렬한다."""
    detail = call("POST", "/sandbox/table/describe", {"schema": schema, "table": table})
    columns = detail["primary_key"] or [c["name"] for c in detail["columns"]]
    return [{"column": c} for c in columns]


def _paged(request: dict) -> dict:
    request = dict(request)
    if request.pop("_all", False) or request.get("offset", 0) > 0:
        # 사용자 정렬에 같은 값이 있으면 페이지마다 그 행들의 순서가 달라질 수 있어, 남은 정렬 컬럼으로 동점을 가른다.
        order = list(request.get("order_by") or [])
        used = {o["column"] for o in order}
        order += [o for o in order_for_paging(request["schema"], request["table"]) if o["column"] not in used]
        request["order_by"] = order
    return request


def select_all(request: dict) -> dict:
    """truncated 가 거짓이 될 때까지 다음 페이지를 받아 합친다."""
    request = _paged({**request, "_all": True})
    limit, offset = request.get("limit", 1000), request.get("offset", 0)
    columns, rows = [], []
    while True:
        page = call("POST", "/sandbox/rows/select", {**request, "offset": offset})
        columns, rows = page["columns"], rows + page["rows"]
        if not page["truncated"]:
            return {"columns": columns, "rows": rows}
        offset += limit


def _size(n: int) -> str:
    for unit in ("B", "KB", "MB", "GB"):
        if n < 1024 or unit == "GB":
            return f"{n:.0f} {unit}" if unit == "B" else f"{n:.1f} {unit}"
        n /= 1024
    return ""


def _print_json(obj) -> None:
    print(json.dumps(obj, ensure_ascii=False, indent=2))


def cmd_schemas(args) -> int:
    schemas = call("GET", "/sandbox/schemas")["schemas"]
    if not schemas:
        print("쓸 수 있는 스키마 없음: 이 사람의 조직에는 샌드박스가 없음\n- 조치: AX팀에 문의")
        return 0
    for s in schemas:
        print(f"{s['schema']}  사용 {_size(s['used_bytes'])} / 상한 {_size(s['cap_bytes'])}")
    return 0


def cmd_tables(args) -> int:
    listing = call("GET", f"/sandbox/schemas/{args.schema}")
    if not listing["tables"]:
        print("테이블 없음")
    for t in listing["tables"]:
        rows = "행 수 모름(DB 통계 없음)" if t["estimated_rows"] is None else f"추정 {t['estimated_rows']:,}행"
        mine = " · 내 테이블" if record.has(listing["schema"], t["table"]) else ""
        print(f"{t['table']}  {rows} · {_size(t['size_bytes'])}{mine}  {t['description'] or ''}".rstrip())
    return 0


def cmd_describe(args) -> int:
    _print_json(call("POST", "/sandbox/table/describe", {"schema": args.schema, "table": args.table}))
    return 0


def cmd_select(args) -> int:
    request = read_json(args.request)
    result = select_all(request) if args.all else call("POST", "/sandbox/rows/select", _paged(request))
    if args.out:
        Path(args.out).write_text(json.dumps({"columns": result["columns"], "rows": result["rows"]},
                                             ensure_ascii=False), encoding="utf-8")
        print(f"{len(result['rows'])}행을 {args.out} 에 씀")
    else:
        _print_json(result)
    return 0


MAX_ROWS = 30_000
"""조회 한 번의 상한(계약 request.MAX_LIMIT). 행 수를 셀 때 이보다 많으면 "30,000행 이상"으로 보인다."""

CHANGES = ("add_column", "drop_column", "rename_column", "rename_table", "set_description", "add_foreign_key",
           "drop_foreign_key")
"""테이블 변경 요청의 일곱 모양(DBGateway /sandbox/table/alter 의 요청). 요청 하나에 하나만 든다."""


def _table_entry(schema: str, table: str) -> dict:
    for t in call("GET", f"/sandbox/schemas/{schema}")["tables"]:
        if t["table"] == table:
            return t
    raise Refused("sandbox_unknown_table", "범위 초과 거절", f"샌드박스 테이블 없음: {schema}.{table}")


def _describe(schema: str, table: str) -> dict:
    return call("POST", "/sandbox/table/describe", {"schema": schema, "table": table})


def preview(action: str, body: dict) -> tuple[str, list[str]]:
    """(확인값, 미리보기 줄들). 확인값은 실행 직전에 다시 계산해 미리보기 때와 같을 때만 실행한다."""
    schema, table = body["schema"], body["table"]
    lines = [f"대상: {schema}.{table}"]
    if not record.has(schema, table):
        lines.append("내 테이블 목록에 없음: 다른 사람이 만들었을 수 있는 테이블")
    if action in ("rename_table", "rename_column"):
        lines.append("이 이름을 쓰는 다른 사람의 서비스가 깨질 수 있음")
        return (body["rename_table"] if action == "rename_table" else body["rename_column"]["to"]), lines
    if action == "upsert":
        lines.append(f"보낼 행: {len(body['rows'])}. 같은 primary key 의 행은 보낸 컬럼만 수정됨")
        return str(len(body["rows"])), lines
    if action in ("drop", "truncate"):
        _stop_if_pointed(schema, table)
    if action == "overwrite":
        _stop_if_range_pointed(body, lines)
        lines.append(f"보낼 행: {len(body['rows'])}. 범위의 행을 모두 지우고 이 행들을 넣음")
        sent = set(body["rows"][0])  # DBGateway 는 행마다 컬럼이 다르면 거절한다
        empty = [c["name"] for c in _describe(schema, table)["columns"] if c["name"] not in sent]
        if empty:
            lines.append(f"비워질 컬럼: {', '.join(empty)}")
    if action == "drop_foreign_key":
        return _key_to_drop(schema, table, body["drop_foreign_key"], lines)
    if action == "delete" and _describe(schema, table)["referenced_by"]:
        return _deletion_preview(body, lines)
    if action in ("update", "delete", "overwrite") and not body.get("all"):
        return _count(action, schema, table, body.get("where"), "조건에 맞는 행", lines)
    # 테이블 전체가 대상이면 행을 조회하지 않는다. 데이터가 PC 로 들어오지 않게 추정 행 수를 쓴다.
    entry = _table_entry(schema, table)
    estimated = entry["estimated_rows"]
    if action == "drop_column":
        _column_to_drop(schema, table, body["drop_column"], lines)
    if estimated is None:  # 새 테이블처럼 DB 통계가 없으면 빈 테이블로 보이지 않게 실제로 센다
        return _count(action, schema, table, None, "행", lines, f" · 크기 {_size(entry['size_bytes'])}. DB 통계가 없어 직접 셈")
    lines.append(f"추정 행: {estimated:,} · 크기 {_size(entry['size_bytes'])}. 추정치라 동료가 방금 바꾼 행은 반영되지 않을 수 있음")
    return str(estimated), lines


def _pointing(schema: str, table: str, blocking_only: bool = False) -> list[dict]:
    """이 테이블을 가리키는 다른 테이블의 외래키. 자기 자신을 가리키는 외래키는 테이블과 함께 사라지므로 뺀다."""
    keys = [k for k in _describe(schema, table)["referenced_by"] if k["referencing"]["table"] != table]
    return [k for k in keys if k["on_delete"] != "cascade"] if blocking_only else keys


def _named(keys: list[dict]) -> str:
    return ", ".join(f"{k['referencing']['schema']}.{k['referencing']['table']}({k['name']})" for k in keys)


def _stop_if_pointed(schema: str, table: str) -> None:
    """다른 테이블이 가리키는 테이블은 DBGateway 가 삭제 · 비우기를 거절하므로 묻기 전에 멈춘다."""
    keys = _pointing(schema, table)
    if keys:
        raise SystemExit(f"다른 테이블이 이 테이블을 외래키로 가리켜 삭제 · 비우기 불가: {_named(keys)}\n"
                         "- 조치: 가리키는 테이블에서 alter 의 drop_foreign_key 로 먼저 떼거나, 가리키는 테이블을 먼저 삭제")


def _stop_if_range_pointed(body: dict, lines: list[str]) -> None:
    """범위 교체가 지울 행을 다른 테이블이 가리키면 DBGateway 가 거절하므로 묻기 전에 멈춘다. 다시 넣어도 함께 삭제된 행은
    돌아오지 않기 때문이다. 범위가 전부(`all`)면 행마다 셀 수 없어 가리키는 테이블만 알린다."""
    if body.get("all"):
        keys = _pointing(body["schema"], body["table"])
        if keys:
            lines.append(f"다른 테이블이 이 테이블을 외래키로 가리킴: {_named(keys)}. 가리켜지는 행이 있으면 DBGateway 가 거절함")
        return
    if not _describe(body["schema"], body["table"])["referenced_by"]:
        return  # 아무도 가리키지 않는 테이블은 지웠다 되돌리는 미리보기를 하지 않는다
    scope = {"schema": body["schema"], "table": body["table"], "where": body["where"]}
    try:
        cascaded = call("POST", "/sandbox/rows/delete/preview", scope).get("cascaded") or []
    except Refused as r:
        if r.code != "sandbox_constraint_violated":
            raise
        cascaded = [{"schema": k["referencing"]["schema"], "table": k["referencing"]["table"]}
                    for k in _pointing(body["schema"], body["table"], blocking_only=True)]
    if cascaded:
        named = ", ".join(f"{t['schema']}.{t['table']}" + (f" {t['rows']}행" if "rows" in t else "") for t in cascaded)
        raise SystemExit(f"다른 테이블이 이 범위의 행을 가리켜 범위 교체 불가: {named}\n"
                         "- 조치: 바뀐 행만 고치려면 insert 의 upsert")


def _deletion_preview(body: dict, lines: list[str]) -> tuple[str, list[str]]:
    """삭제 결과 미리보기로 지워질 행과 함께 삭제될 행을 센다. 함께 삭제될 행이 있으면 확인값은 `1+5` 꼴이다.

    DBGateway 가 실제로 지웠다가 되돌리므로 쓰기 부담과 잠금이 생긴다. 다른 외래키가 가리키는 테이블에만 쓴다.

    삭제를 막는 외래키(`no_action`)에 걸리면 DBGateway 의 영어 원문 대신 가리키는 테이블을 알리고 멈춘다."""
    try:
        seen = call("POST", "/sandbox/rows/delete/preview", body)
    except Refused as r:
        if r.code != "sandbox_constraint_violated":
            raise
        keys = _pointing(body["schema"], body["table"], blocking_only=True)
        raise SystemExit(f"다른 테이블의 행이 이 행을 가리켜 지울 수 없음: {_named(keys)}\n"
                         "- 조치: 가리키는 테이블에서 그 행을 먼저 지우거나 다른 행을 가리키게 고침."
                         " 함께 지워도 되는 관계면 외래키를 cascade 로 다시 걺") from r
    lines.append(f"조건에 맞는 행: {seen['row_count']}")
    cascaded = seen.get("cascaded") or []
    if not cascaded:
        return str(seen["row_count"]), lines
    lines.append(f"함께 삭제됨: {_tables_rows(cascaded)}")
    return f"{seen['row_count']}+{sum(t['rows'] for t in cascaded)}", lines


def _tables_rows(cascaded: list[dict]) -> str:
    return ", ".join(f"{t['schema']}.{t['table']} {t['rows']}" for t in cascaded)


def _key_to_drop(schema: str, table: str, name: str, lines: list[str]) -> tuple[str, list[str]]:
    """뗄 외래키가 무엇을 가리키는지 보인다. 이 테이블의 외래키가 아니면 묻지 않고 멈춘다. 확인값은 외래키 이름이다."""
    key = next((k for k in _describe(schema, table)["foreign_keys"] if k["name"] == name), None)
    if key is None:
        raise SystemExit(f"외래키 없음: {schema}.{table} 의 {name}\n- 조치: describe 의 foreign_keys 에서 이름 확인")
    target = key["references"]
    lines.append(f"뗄 외래키: {name} ({', '.join(key['columns'])} → {target['schema']}.{target['table']}"
                 f" {', '.join(target['columns'])}, 삭제 동작 {key['on_delete']})")
    lines.append("떼면 가리킬 행이 없는 값도 들어갈 수 있음")
    if key["on_delete"] == "cascade":
        lines.append(f"{target['schema']}.{target['table']} 의 행을 지울 때 이 테이블의 행은 더는 함께 삭제되지 않음")
    return name, lines


def _column_to_drop(schema: str, table: str, column: str, lines: list[str]) -> None:
    """컬럼과 같이 사라질 인덱스 · 외래키를 보인다. 다른 테이블이 이 컬럼을 가리키면 DBGateway 가 거절하므로 묻지 않고 멈춘다."""
    detail = _describe(schema, table)
    pointing = [k for k in detail["referenced_by"] if column in k["columns"]]
    if pointing:
        tables = ", ".join(f"{k['referencing']['schema']}.{k['referencing']['table']}({k['name']})" for k in pointing)
        raise SystemExit(f"다른 테이블이 이 컬럼을 외래키로 가리킴: {tables}\n"
                         "- 조치: 가리키는 테이블에서 alter 의 drop_foreign_key 로 먼저 뗀 뒤 다시 요청")
    indexes = [i["name"] for i in detail["indexes"] if column in i["columns"]]
    if indexes:
        lines.append(f"같이 사라짐: 인덱스 {', '.join(indexes)}")
    keys = [k["name"] for k in detail["foreign_keys"] if column in k["columns"]]
    if keys:
        lines.append(f"같이 사라짐: 외래키 {', '.join(keys)}")


def unindexed_keys(detail: dict) -> list[dict]:
    """인덱스가 없는 외래키. 외래키 컬럼이 primary key 나 인덱스의 앞 컬럼이면 인덱스가 있는 것으로 본다."""
    leads = [detail["primary_key"]] + [i["columns"] for i in detail["indexes"]]
    return [k for k in detail.get("foreign_keys", [])
            if not any(lead[:len(k["columns"])] == k["columns"] for lead in leads)]


def _warn_unindexed(detail: dict | None) -> None:
    for k in unindexed_keys(detail or {"primary_key": [], "indexes": []}):
        print(f"참고: 외래키 {k['name']} 의 컬럼({', '.join(k['columns'])})에 인덱스 없음."
              f" 행이 많이 쌓이면 {k['references']['table']} 의 행을 지울 때 느려짐\n"
              "- 조치: 행이 많이 쌓일 테이블이면 index-create 로 그 컬럼의 인덱스 생성")


def _count(action: str, schema: str, table: str, where: dict | None, label: str, lines: list[str],
           note: str = "") -> tuple[str, list[str]]:
    """대상 행 수를 세어 확인값으로 쓴다. 값은 받지 않을 수 없으니, 짧은 primary key 컬럼 하나만 받고 출력하지 않는다."""
    detail = _describe(schema, table)
    column = (detail["primary_key"] or [detail["columns"][0]["name"]])[0]
    page = call("POST", "/sandbox/rows/select", {"schema": schema, "table": table, "columns": [column],
                                                 "where": where, "limit": MAX_ROWS})
    if page["truncated"]:
        if action == "overwrite":  # 보내는 행은 상한이 있지만 지워지는 행은 없다. 모르는 수만큼 지우지 않는다
            raise SystemExit("범위의 행: 30,000행 이상. 지워질 행 수를 셀 수 없어 실행하지 않음"
                             "\n- 조치: 범위를 나눠(예: 월별) 범위마다 요청")
        lines.append(f"{label}: 30,000행 이상{note}")
        return f"{MAX_ROWS}+", lines
    lines.append(f"{label}: {len(page['rows'])}{note}")
    return str(len(page["rows"])), lines


def guarded(action: str, body: dict, confirm: str | None, send) -> int:
    """확인 대상 동작. 확인값 없이는 미리보기만 내고(종료 코드 3), 확인값이 바뀌었으면 실행하지 않는다."""
    token, lines = preview(action, body)
    if confirm is None:
        print("\n".join(lines))
        print(f"확인값: {token}")
        print(f"실행하려면 --confirm {token}")
        return 3
    if confirm != token:
        print(f"확인값이 지금 값과 다름: 받은 값 {confirm}, 지금 {token}. 실행하지 않음\n- 조치: 미리보기를 다시 실행해 지금 대상 확인")
        return 1
    return send(token)


def _record(update) -> int:
    """변경이 반영된 뒤의 내 테이블 목록 수정. 실패해도 변경을 다시 보내지 않게 그 사실을 함께 알린다."""
    try:
        update()
    except OSError as e:
        print(f"변경은 반영됨. 내 테이블 목록만 고치지 못함: {e}\n- 조치: 같은 요청을 다시 보내지 않고 record 명령으로 목록 수정")
        return 1
    return 0


ROW_LABELS = {"insert": "삽입한", "update": "수정한", "delete": "삭제한"}


def _rows(kind: str, body: dict, token: str | None) -> int:
    done = call("POST", f"/sandbox/rows/{kind}", body)
    if kind == "overwrite":
        line = f"삭제한 행: {done['deleted']} · 삽입한 행: {done['inserted']}"
    else:
        line = f"{ROW_LABELS[kind]} 행: {done['row_count']}"
        if "inserted" in done:  # upsert: 고치려던 행이 새로 들어갔으면 primary key 를 잘못 적은 것이다
            line += f" (새로 삽입 {done['inserted']} · 수정 {done['updated']})"
        if done.get("cascaded"):
            line += f" · 함께 삭제됨: {_tables_rows(done['cascaded'])}"
    print(line + (f" (확인값 {token})" if token else ""))
    return 0


BULKY_BYTES = 100 * 1024
"""이보다 큰 값은 파일을 통째로 넣은 것으로 보고 알린다. 알리기만 하고 보내는 것은 막지 않는다."""
BASE64 = re.compile(r"data:[^;,]*;base64,|[A-Za-z0-9+/]{1000,}")
"""파일을 글자로 바꾼 base64 값. 이미지 주소 꼴(data:...;base64,)이거나 base64 글자만 1,000자 넘게 이어진다."""


def _bulky(rows: list[dict]) -> list[str]:
    found = []
    for n, row in enumerate(rows, 1):
        for column, value in row.items():
            if isinstance(value, (dict, list)):  # jsonb 값
                value = json.dumps(value, ensure_ascii=False)
            if not isinstance(value, str):
                continue
            text = value
            if BASE64.search(text):
                found.append(f"{n}번째 행의 {column}(base64 로 보임)")
            elif len(text.encode()) > BULKY_BYTES:
                found.append(f"{n}번째 행의 {column}({_size(len(text.encode()))})")
    return found


def _warn_bulky(body: dict) -> None:
    """파일 자체를 넣은 것 같은 값을 알린다. 데이터베이스에는 파일이 있는 곳의 주소를 넣는 것을 권한다."""
    found = _bulky(list(body.get("rows") or []))
    if found:
        more = f" 외 {len(found) - 3}곳" if len(found) > 3 else ""
        print(f"참고: 파일을 통째로 넣은 것 같은 값 있음: {', '.join(found[:3])}{more}\n"
              "- 조치: 파일 자체 대신 파일이 있는 곳의 주소(경로나 링크)를 넣는 것을 권함. 파일을 둘 곳은 사용자가 정함."
              " 이대로 넣어도 됨")


def cmd_insert(args) -> int:
    body = read_json(args.request)
    _warn_bulky(body)
    if body.get("mode") == "upsert":
        return guarded("upsert", body, args.confirm, lambda token: _rows("insert", body, token))
    return _rows("insert", body, None)


def _cmd_target(kind: str):
    def run(args) -> int:
        body = read_json(args.request)
        if kind == "overwrite":
            _warn_bulky(body)
        whole = body.get("all") and kind != "delete"  # 행 삭제는 all 을 받지 않는다. 테이블을 비우는 일은 truncate 가 맡는다
        if body.get("where") is None and not whole:
            hint = "모든 행 삭제는 truncate" if kind == "delete" else '전부가 대상이면 where 대신 "all": true'
            raise SystemExit(f"조건(where) 없음: {kind} 의 대상 행을 정하지 않음\n- 조치: where 로 대상 행을 정함. {hint}")
        return guarded(kind, body, args.confirm, lambda token: _rows(kind, body, token))
    return run


def cmd_drop(args) -> int:
    body = {"schema": args.schema, "table": args.table}
    record.entries()  # 목록 파일이 깨졌으면 변경 요청을 보내기 전에 멈춘다

    def send(token: str) -> int:
        call("POST", "/sandbox/table/drop", body)
        print(f"완료: {args.schema}.{args.table} 삭제")
        return _record(lambda: record.remove(args.schema, args.table))
    return guarded("drop", body, args.confirm, send)


def cmd_truncate(args) -> int:
    body = {"schema": args.schema, "table": args.table}

    def send(token: str) -> int:
        call("POST", "/sandbox/table/truncate", body)
        print(f"완료: {args.schema}.{args.table} 비움 (확인값 {token})")
        return 0
    return guarded("truncate", body, args.confirm, send)


def cmd_alter(args) -> int:
    body = read_json(args.change)
    kinds = [k for k in CHANGES if k in body]
    if len(kinds) != 1:
        raise SystemExit(f"변경 요청에는 다음 중 하나만 넣음: {', '.join(CHANGES)}")
    kind = kinds[0]

    def send(token: str | None) -> int:
        detail = call("POST", "/sandbox/table/alter", body)
        if kind == "rename_table":
            print(f"완료: {body['schema']}.{body['table']} → {body['rename_table']}")
            return _record(lambda: record.rename(body["schema"], body["table"], body["rename_table"]))
        print(f"완료: {body['schema']}.{body['table']} {kind}")
        if kind == "add_foreign_key":
            _warn_unindexed(detail)
        return 0
    if kind in ("drop_column", "rename_column", "rename_table", "drop_foreign_key"):
        if kind == "rename_table":
            record.entries()
        return guarded(kind, body, args.confirm, send)
    return send(None)


def cmd_create(args) -> int:
    spec = read_json(args.spec)
    if not spec.get("description"):
        raise SystemExit("DB 설명(description) 없음: 동료가 알아볼 짧은 요약 필요")
    record.entries()
    detail = call("POST", "/sandbox/table/create", spec)
    print(f"완료: {spec['schema']}.{spec['table']} 생성, 내 테이블 목록에 추가")
    _warn_unindexed(detail)
    return _record(lambda: record.add(spec["schema"], spec["table"], args.purpose))


def cmd_index_create(args) -> int:
    spec = read_json(args.spec)
    call("POST", "/sandbox/index/create", spec)
    print(f"완료: 인덱스 {spec['name']} 생성")
    return 0


def cmd_index_drop(args) -> int:
    call("POST", "/sandbox/index/drop", {"schema": args.schema, "table": args.table, "name": args.name})
    print(f"완료: 인덱스 {args.name} 삭제")
    return 0


def cmd_record(args) -> int:
    if args.action == "list":
        names: dict[str, set[str]] = {}
        for t in record.entries():
            if t["schema"] not in names:
                names[t["schema"]] = {e["table"] for e in call("GET", f"/sandbox/schemas/{t['schema']}")["tables"]}
            gone = "" if t["table"] in names[t["schema"]] else "  · DBGateway 목록에 없음"
            print(f"{t['schema']}.{t['table']}  {t['created']}  {t['purpose']}{gone}")
        return 0
    if args.action == "add":
        _table_entry(args.schema, args.table)  # 없는 테이블은 목록에 추가하지 않는다
        record.add(args.schema, args.table, args.purpose)
        print(f"목록에 추가함: {args.schema}.{args.table}")
        return 0
    done = (record.remove(args.schema, args.table) if args.action == "remove"
            else record.rename(args.schema, args.table, args.to))
    print(f"{'목록 수정' if done else '목록에 없음'}: {args.schema}.{args.table}")
    return 0 if done else 1


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="DBGateway 샌드박스 경로를 접근 키로 호출한다.")
    parser.add_argument("--selfcheck", action="store_true", help=argparse.SUPPRESS)
    sub = parser.add_subparsers(dest="cmd")
    sub.add_parser("schemas", help="쓸 수 있는 조직 스키마").set_defaults(func=cmd_schemas)
    p = sub.add_parser("tables", help="스키마 안의 테이블 목록")
    p.add_argument("--schema", required=True)
    p.set_defaults(func=cmd_tables)
    p = sub.add_parser("describe", help="테이블의 컬럼·primary key·인덱스")
    p.add_argument("--schema", required=True)
    p.add_argument("--table", required=True)
    p.set_defaults(func=cmd_describe)
    p = sub.add_parser("select", help="행 조회. 요청은 JSON 파일")
    p.add_argument("--request", required=True, metavar="FILE")
    p.add_argument("--all", action="store_true", help="모든 페이지를 받는다. --out 이 필요하다")
    p.add_argument("--out", metavar="FILE", help="결과를 이 파일에 쓴다")
    p.set_defaults(func=cmd_select)
    p = sub.add_parser("create", help="테이블 생성. 스펙은 JSON 파일, description 필수")
    p.add_argument("--spec", required=True, metavar="FILE")
    p.add_argument("--purpose", required=True, help="내 테이블 목록에 남길 자세한 용도")
    p.set_defaults(func=cmd_create)
    for name, func, file_arg, text in (("insert", cmd_insert, "--request", "행 삽입. upsert 는 확인 필요"),
                                       ("update", _cmd_target("update"), "--request", "행 수정. 확인 필요"),
                                       ("delete", _cmd_target("delete"), "--request", "행 삭제. 확인 필요"),
                                       ("overwrite", _cmd_target("overwrite"), "--request", "범위 교체. 확인 필요"),
                                       ("alter", cmd_alter, "--change", "테이블 변경. 컬럼 삭제·이름 변경·외래키 떼기는 확인 필요")):
        p = sub.add_parser(name, help=text)
        p.add_argument(file_arg, required=True, metavar="FILE")
        p.add_argument("--confirm", metavar="확인값")
        p.set_defaults(func=func)
    for name, func, text in (("drop", cmd_drop, "테이블 삭제. 확인 필요"), ("truncate", cmd_truncate, "테이블의 행을 모두 삭제. 확인 필요")):
        p = sub.add_parser(name, help=text)
        p.add_argument("--schema", required=True)
        p.add_argument("--table", required=True)
        p.add_argument("--confirm", metavar="확인값")
        p.set_defaults(func=func)
    p = sub.add_parser("index-create", help="인덱스 생성. 스펙은 JSON 파일")
    p.add_argument("--spec", required=True, metavar="FILE")
    p.set_defaults(func=cmd_index_create)
    p = sub.add_parser("index-drop", help="인덱스 삭제")
    p.add_argument("--schema", required=True)
    p.add_argument("--table", required=True)
    p.add_argument("--name", required=True)
    p.set_defaults(func=cmd_index_drop)
    p = sub.add_parser("record", help="내 테이블 목록 보기·고치기")
    actions = p.add_subparsers(dest="action", required=True)
    actions.add_parser("list", help="내 테이블 목록과 DBGateway 목록 대조")
    for name, text in (("add", "DBGateway 에 있는 테이블을 목록에 추가"), ("remove", "목록에서 삭제"), ("rename", "목록의 테이블 이름 수정")):
        a = actions.add_parser(name, help=text)
        a.add_argument("--schema", required=True)
        a.add_argument("--table", required=True)
        if name == "add":
            a.add_argument("--purpose", required=True)
        if name == "rename":
            a.add_argument("--to", required=True)
    p.set_defaults(func=cmd_record)
    args = parser.parse_args(argv)
    if args.selfcheck:
        record._selfcheck()
        _selfcheck()
        print("selfcheck ok")
        return 0
    if not args.cmd:
        parser.error("하위 명령 필요")
    if args.cmd == "select" and args.all and not args.out:
        parser.error("--all 은 --out 과 함께 써야 함: 테이블 전체가 화면으로 나오지 않게 파일로 받음")
    try:
        return args.func(args)
    except Refused as r:
        print(f"거절({r.code}): {r.detail}\n- 조치: {next_action(r)}")
        return 1
    except urllib.error.URLError as e:
        print(f"DBGateway 에 연결하지 못함: {e.reason}\n- 조치: 사내망인지, QUERY_GATEWAY_URL 이 맞는지 확인")
        return 1
    except SystemExit as e:
        if isinstance(e.code, str):  # 접근 키 안내처럼 문구를 실은 종료
            print(e.code)
            return 1
        raise


# ── selfcheck: 가짜 DBGateway 와 시험 도우미 ─────────────────────────────────────

def _fake_tables() -> dict[str, dict]:
    return {
        "투자후보": {"columns": [{"name": "코드", "type": "text", "length": None, "nullable": False},
                             {"name": "단계", "type": "text", "length": None, "nullable": True}],
                  "primary_key": ["코드"], "indexes": [{"name": "ix_단계", "columns": ["단계"], "unique": False}],
                  "estimated_rows": 120, "size_bytes": 8192, "description": "투자 후보 목록",
                  "rows": [{"코드": c, "단계": "검토", "메모": "비밀값"} for c in "ABC"]},
        "무키표": {"columns": [{"name": "가", "type": "integer", "length": None, "nullable": True},
                            {"name": "나", "type": "text", "length": None, "nullable": True}],
                "primary_key": [], "indexes": [], "estimated_rows": 5, "size_bytes": 4096, "description": None,
                "rows": [{"가": 1, "나": "x"}, {"가": 1, "나": "y"}, {"가": 2, "나": "x"},
                         {"가": 3, "나": "z"}, {"가": 3, "나": "a"}]},
    }


class Fake:
    """가짜 DBGateway. 계약(Kiwoom-DBgateway 1bfb556)의 응답 모양만 흉내 낸다."""

    def __init__(self) -> None:
        import http.server
        import threading
        self.sent: list[tuple[str, dict | None]] = []
        self.tables = _fake_tables()
        self.fail: dict[str, tuple[str, str]] = {}
        self.hangup: set[str] = set()
        fake = self

        class Handler(http.server.BaseHTTPRequestHandler):
            def _answer(self, status: int, body) -> None:
                self.send_response(status)
                self.end_headers()
                if body is not None:
                    self.wfile.write(json.dumps(body, ensure_ascii=False).encode())

            def _route(self, body: dict | None) -> None:
                path = urllib.parse.unquote(self.path)
                fake.sent.append((path, body))
                if path in fake.hangup:
                    fake.hangup.discard(path)
                    self.close_connection = True
                    return
                if path in fake.fail:
                    code, kind = fake.fail.pop(path)
                    return self._answer(503 if kind == "판정 불능" else 400, {"kind": kind, "code": code, "detail": "가짜 거절"})
                status, answer = fake.route(path, body)
                self._answer(status, answer)

            def do_GET(self):
                self._route(None)

            def do_POST(self):
                length = int(self.headers.get("Content-Length") or 0)
                self._route(json.loads(self.rfile.read(length) or b"null"))

            def log_message(self, *a):
                pass

        self.server = http.server.HTTPServer(("127.0.0.1", 0), Handler)
        threading.Thread(target=self.server.serve_forever, daemon=True).start()
        self.url = f"http://127.0.0.1:{self.server.server_port}"

    def close(self) -> None:
        self.server.shutdown()
        self.server.server_close()

    def _unknown(self, table: str):
        return 400, {"kind": "범위 초과 거절", "code": "sandbox_unknown_table", "detail": f"샌드박스 테이블 없음: {table}"}

    def route(self, path: str, body: dict | None):
        if path == "/sandbox/schemas":
            return 200, {"schemas": [{"schema": "BS", "used_bytes": 12288, "cap_bytes": 10 * 1024 ** 3}]}
        if path == "/sandbox/schemas/unauth":
            return 401, {"kind": "신원 거절", "code": "unidentified", "detail": "폐기된 키"}
        if path == "/sandbox/schemas/빈":
            return 200, {"schema": "빈", "tables": []}
        if path == "/sandbox/schemas/BS":
            return 200, {"schema": "BS", "tables": [
                {"table": n, "size_bytes": t["size_bytes"], "estimated_rows": t["estimated_rows"],
                 "description": t["description"]} for n, t in sorted(self.tables.items())]}
        if path == "/sandbox/table/describe":
            t = self.tables.get(body["table"])
            if t is None:
                return self._unknown(body["table"])
            return 200, {"schema": body["schema"], "table": body["table"], "description": t["description"],
                         "columns": t["columns"], "primary_key": t["primary_key"], "indexes": t["indexes"],
                         "foreign_keys": t.get("foreign_keys", []), "referenced_by": self._referenced_by(body["table"])}
        if path == "/sandbox/rows/select":
            t = self.tables.get(body["table"])
            if t is None:
                return self._unknown(body["table"])
            rows = [r for r in t["rows"] if all(r.get(k) == v for k, v in (body.get("where") or {}).items())]
            for key in reversed(body.get("order_by") or []):
                rows.sort(key=lambda r: (r.get(key["column"]) is None, r.get(key["column"])),
                          reverse=key.get("descending", False))
            columns = body.get("columns") or [c["name"] for c in t["columns"]]
            offset, limit = body.get("offset", 0), body.get("limit", 1000)
            page = rows[offset:offset + limit]
            return 200, {"columns": columns, "rows": [[r.get(c) for c in columns] for r in page],
                         "truncated": len(rows) > offset + limit}
        if path == "/sandbox/rows/insert" and "rows" not in (body or {}):
            return 422, {"detail": [{"type": "missing", "loc": ["body", "rows"], "msg": "Field required"}]}
        if path == "/sandbox/rows/insert" and body.get("mode", "append") not in ("append", "upsert"):
            return 422, {"detail": [{"type": "enum", "loc": ["body", "mode"], "msg": "Input should be 'append' or 'upsert'"}]}
        if path in ("/sandbox/rows/delete", "/sandbox/rows/delete/preview") and ("all" in body or "where" not in body):
            return 422, {"detail": [{"type": "extra_forbidden", "loc": ["body", "all"], "msg": "Extra inputs are not permitted"}]}
        if path == "/sandbox/table/truncate":
            if body["table"] not in self.tables:
                return self._unknown(body["table"])
            self.tables[body["table"]]["rows"] = []
            return 204, None
        if path.startswith("/sandbox/rows/"):
            t = self.tables.get(body["table"])
            if t is None:
                return self._unknown(body["table"])
            hit = [r for r in t["rows"] if body.get("all") or all(r.get(k) == v for k, v in body.get("where", {}).items())]
            if path.endswith("/insert"):
                if body.get("mode") != "upsert":
                    t["rows"] += [dict(r) for r in body["rows"]]
                    return 200, {"row_count": len(body["rows"])}
                key = t["primary_key"]
                inserted = updated = 0
                for new in body["rows"]:
                    old = next((r for r in t["rows"] if all(r.get(k) == new.get(k) for k in key)), None)
                    if old is None:
                        t["rows"].append(dict(new))
                        inserted += 1
                    else:
                        old.update(new)
                        updated += 1
                return 200, {"row_count": inserted + updated, "inserted": inserted, "updated": updated}
            if path.endswith("/overwrite"):
                t["rows"] = [r for r in t["rows"] if r not in hit] + [dict(r) for r in body["rows"]]
                return 200, {"deleted": len(hit), "inserted": len(body["rows"])}
            if path.endswith("/update"):
                for r in hit:
                    r.update(body["set"])
                return 200, {"row_count": len(hit)}
            if path.endswith("/delete") or path.endswith("/delete/preview"):
                if self._blocked(body["table"], hit):
                    return 400, {"kind": "범위 초과 거절", "code": "sandbox_constraint_violated",
                                 "detail": "update or delete violates foreign key constraint"}
                apply = path.endswith("/delete")
                cascaded = self._cascade(body["table"], hit, apply)
                if apply:
                    t["rows"] = [r for r in t["rows"] if r not in hit]
                return 200, {"row_count": len(hit), "cascaded": cascaded}
        if path == "/sandbox/table/create":
            self.tables[body["table"]] = {"columns": body["columns"], "primary_key": body.get("primary_key", []),
                                          "indexes": [], "estimated_rows": None, "size_bytes": 8192,
                                          "description": body.get("description"), "rows": []}
            for key in body.get("foreign_keys", []):
                self._add_key(body["schema"], body["table"], key)
            return self.route("/sandbox/table/describe", body)
        if path == "/sandbox/index/create":
            self.tables[body["table"]]["indexes"].append({"name": body["name"], "columns": body["columns"], "unique": False})
            return 200, None
        if path in ("/sandbox/table/drop", "/sandbox/table/alter", "/sandbox/index/drop"):
            t = self.tables.get(body["table"])
            if t is None:
                return self._unknown(body["table"])
            if path.endswith("/drop") and "index" not in path:
                del self.tables[body["table"]]
                return 204, None
            if "index" in path:
                t["indexes"] = [i for i in t["indexes"] if i["name"] != body["name"]]
                return 204, None
            if "rename_table" in body:
                self.tables[body["rename_table"]] = self.tables.pop(body["table"])
                return self.route("/sandbox/table/describe", {**body, "table": body["rename_table"]})
            if "add_foreign_key" in body:
                self._add_key(body["schema"], body["table"], body["add_foreign_key"])
            if "drop_foreign_key" in body:
                keys = t.get("foreign_keys", [])
                if body["drop_foreign_key"] not in [k["name"] for k in keys]:
                    return 400, {"kind": "범위 초과 거절", "code": "sandbox_unknown_foreign_key", "detail": "외래키 없음"}
                t["foreign_keys"] = [k for k in keys if k["name"] != body["drop_foreign_key"]]
            return self.route("/sandbox/table/describe", body)
        return 404, {"detail": "Not Found"}

    def _add_key(self, schema: str, table: str, key: dict) -> None:
        """요청 모양의 외래키를 상세 모양으로 바꿔 둔다. 가리킬 컬럼을 생략하면 가리키는 테이블의 primary key 다."""
        target = key["references"]["table"]
        columns = key["references"].get("columns") or self.tables[target]["primary_key"]
        self.tables[table].setdefault("foreign_keys", []).append({
            "name": key.get("name") or f"{table}_{'_'.join(key['columns'])}_fkey", "columns": key["columns"],
            "references": {"schema": schema, "table": target, "columns": columns},
            "on_delete": key.get("on_delete", "no_action")})

    def _blocked(self, table: str, gone: list[dict]) -> bool:
        """`no_action` 외래키로 가리켜지는 행이 있는가. 있으면 데이터베이스가 삭제를 막는다."""
        for child in self.tables.values():
            for k in child.get("foreign_keys", []):
                if k["references"]["table"] == table and k["on_delete"] != "cascade":
                    keys = {tuple(r.get(c) for c in k["references"]["columns"]) for r in gone}
                    if any(tuple(r.get(c) for c in k["columns"]) in keys for r in child["rows"]):
                        return True
        return False

    def _referenced_by(self, table: str) -> list[dict]:
        return [{"name": k["name"], "columns": k["references"]["columns"], "on_delete": k["on_delete"],
                 "referencing": {"schema": k["references"]["schema"], "table": name, "columns": k["columns"]}}
                for name, t in sorted(self.tables.items()) for k in t.get("foreign_keys", [])
                if k["references"]["table"] == table]

    def _cascade(self, table: str, gone: list[dict], apply: bool) -> list[dict]:
        """`cascade` 외래키로 함께 삭제되는 행을 테이블마다 센다. 여러 단계까지 따라간다."""
        counts: dict[str, int] = {}
        waiting = [(table, gone)]
        while waiting:
            parent, rows = waiting.pop()
            for name, child in self.tables.items():
                for k in child.get("foreign_keys", []):
                    if k["references"]["table"] != parent or k["on_delete"] != "cascade":
                        continue
                    keys = {tuple(r.get(c) for c in k["references"]["columns"]) for r in rows}
                    hit = [r for r in child["rows"] if tuple(r.get(c) for c in k["columns"]) in keys]
                    if hit:
                        counts[name] = counts.get(name, 0) + len(hit)
                        waiting.append((name, hit))
                        if apply:
                            child["rows"] = [r for r in child["rows"] if r not in hit]
        return [{"schema": "BS", "table": n, "rows": c} for n, c in sorted(counts.items())]


def run_cli(argv: list[str]) -> tuple[int, str]:
    """main() 을 실행하고 (종료 코드, 표준 출력과 표준 오류를 합친 글) 을 돌려준다."""
    out = io.StringIO()
    with redirect_stdout(out), redirect_stderr(out):
        try:
            code = main(argv)
        except SystemExit as e:
            code = e.code if isinstance(e.code, int) else 1
    return code or 0, out.getvalue()


def raises(fn) -> "Refused":
    try:
        fn()
    except Refused as r:
        return r
    raise AssertionError("Refused 가 나야 한다")


def _selfcheck() -> None:
    tmp = Path(tempfile.mkdtemp())

    def json_file(obj) -> str:
        p = tmp / f"req{len(list(tmp.iterdir()))}.json"
        p.write_text(json.dumps(obj, ensure_ascii=False), encoding="utf-8")
        return str(p)

    fake = Fake()
    opened: list[str] = []
    saved = (gw.GATEWAY, gw.OPEN_BROWSER, gw.registry_key, webbrowser.open, record.RECORD, os.environ.get(gw.KEY_ENV))
    gw.GATEWAY, gw.OPEN_BROWSER = fake.url, False
    gw.registry_key = lambda: ""  # Windows 에서도 사용자의 실제 HKCU 를 읽지 않는다
    webbrowser.open = lambda url: opened.append(url) or True
    record.RECORD = tmp / "목록" / "tables.json"
    os.environ[gw.KEY_ENV] = "kwam_x"

    def bodies_for(path: str) -> list[dict]:
        return [b for p, b in fake.sent if p == path]

    try:
        r = raises(lambda: call("POST", "/sandbox/table/describe", {"schema": "BS", "table": "없음"}))
        assert (r.code, r.kind) == ("sandbox_unknown_table", "범위 초과 거절"), r
        fake.fail["/sandbox/rows/select"] = ("future_code", "혼잡 거절")
        r = raises(lambda: call("POST", "/sandbox/rows/select", {"schema": "BS", "table": "투자후보"}))
        assert "잠시 뒤" in next_action(r), "모르는 코드는 kind 로 고른다"
        assert "다시 보내지 않" in next_action(Refused("undecided", "판정 불능", "x"))
        assert "다시 보내지 않" in next_action(Refused("sandbox_undecided", "판정 불능", "x"))
        assert "줄여" in next_action(Refused("sandbox_too_large", "범위 초과 거절", "x"))
        r = raises(lambda: call("POST", "/sandbox/rows/insert", {"bad": 1}))
        assert r.code == "invalid_request" and "rows" in r.detail, r.detail
        r = raises(lambda: call("GET", "/sandbox/없는경로"))
        assert r.code == "http_404", r.code
        os.environ.pop(gw.KEY_ENV)
        n = len(fake.sent)
        code, out = run_cli(["schemas"])
        assert code == 1 and "접근 키 없음" in out and len(fake.sent) == n, "키가 없으면 요청을 보내지 않는다"
        os.environ[gw.KEY_ENV] = "kwam_x"
        code, out = run_cli(["tables", "--schema", "unauth"])
        assert code == 1 and "DBGateway 신원 거절(401)" in out and opened == [], (out, opened)
        p = json_file({})
        Path(p).write_bytes('﻿{"schema": "BS", "table": "투자후보"}'.encode("utf-8"))
        assert read_json(p) == {"schema": "BS", "table": "투자후보"}
        rows = select_all({"schema": "BS", "table": "무키표", "limit": 2})
        assert len(rows["rows"]) == 5, rows
        last = bodies_for("/sandbox/rows/select")[-1]
        assert last["order_by"] == [{"column": "가"}, {"column": "나"}] and last["offset"] == 4, last
        rows = select_all({"schema": "BS", "table": "무키표", "limit": 2, "order_by": [{"column": "가"}]})
        last = bodies_for("/sandbox/rows/select")[-1]
        assert len(rows["rows"]) == 5 and last["order_by"] == [{"column": "가"}, {"column": "나"}], "동점은 남은 컬럼으로 가른다"
        fake.hangup.add("/sandbox/rows/insert")  # 요청을 받고 응답 없이 끊는다
        code, out = run_cli(["insert", "--request", json_file({"schema": "BS", "table": "무키표", "rows": [{"가": 9}]})])
        assert code == 1 and "반영 여부 모름" in out and "다시 보내지 않" in out, out
        code, out = run_cli(["select", "--request", json_file({"schema": "BS", "table": "무키표"}), "--all"])
        assert code == 2, "--all 은 --out 없이 받지 않는다(argparse 오류)"
        code, out = run_cli(["tables", "--schema", "BS"])
        assert code == 0 and "투자후보" in out and "kwam_x" not in out, out
        code, out = run_cli(["tables", "--schema", "빈"])
        assert code == 0 and out.strip() == "테이블 없음", out
        _selfcheck_bulky_values(fake, json_file, bodies_for)
        _selfcheck_writes(fake, json_file, bodies_for)
    finally:
        fake.close()
        gw.GATEWAY, gw.OPEN_BROWSER, gw.registry_key, webbrowser.open, record.RECORD, real_key = saved
        os.environ.pop(gw.KEY_ENV, None)
        if real_key is not None:
            os.environ[gw.KEY_ENV] = real_key
        import shutil
        shutil.rmtree(tmp, ignore_errors=True)


def _selfcheck_bulky_values(fake: Fake, json_file, bodies_for) -> None:
    """파일을 통째로 넣은 것 같은 값은 알리기만 하고 그대로 보낸다. 파일을 둘 곳이 아직 따로 없다."""
    sent = len(bodies_for("/sandbox/rows/insert"))
    big = {"schema": "BS", "table": "무키표", "rows": [{"가": 7, "나": "가" * 40_000}]}
    code, out = run_cli(["insert", "--request", json_file(big)])
    assert code == 0 and "1번째 행의 나" in out and "KB" in out and "주소" in out, out
    assert len(bodies_for("/sandbox/rows/insert")) == sent + 1, "경고만 하고 보낸다"
    encoded = {"schema": "BS", "table": "무키표", "rows": [{"가": 8, "나": "x"}, {"가": 9, "나": "QUJD" * 300}]}
    code, out = run_cli(["insert", "--request", json_file(encoded)])
    assert code == 0 and "2번째 행의 나" in out and "base64" in out, out
    code, out = run_cli(["insert", "--request", json_file({"schema": "BS", "table": "무키표", "rows": [{"가": 6, "나": "y"}]})])
    assert code == 0 and "참고" not in out, out
    rows = [{"가": 99, "나": "data:image/png;base64,iVBORw0KGgo="}]
    code, out = run_cli(["overwrite", "--request", json_file({"schema": "BS", "table": "무키표", "where": {"가": 99}, "rows": rows})])
    assert code == 3 and "base64" in out, "범위 교체는 확인 단계에서 알린다"


def _selfcheck_writes(fake: Fake, json_file, bodies_for) -> None:
    """쓰기 명령과 확인 절차. 조회 시험이 남긴 가짜 서버와 내 테이블 목록을 이어받는다."""
    del_where = json_file({"schema": "BS", "table": "투자후보", "where": {"단계": "검토"}})
    code, out = run_cli(["delete", "--request", del_where])
    assert code == 3 and "대상: BS.투자후보" in out and "확인값: 3" in out and "--confirm 3" in out, out
    assert "내 테이블 목록에 없음" in out and not bodies_for("/sandbox/rows/delete"), out
    count_body = bodies_for("/sandbox/rows/select")[-1]
    assert count_body["columns"] == ["코드"] and count_body["limit"] == 30000 and "비밀값" not in out, count_body
    assert not bodies_for("/sandbox/rows/delete/preview"), "아무도 가리키지 않는 테이블은 지웠다 되돌리지 않는다"
    fake.tables["투자후보"]["rows"].append({"코드": "Z", "단계": "검토"})  # 동료가 행을 추가
    code, out = run_cli(["delete", "--request", del_where, "--confirm", "3"])
    assert code == 1 and "확인값이 지금 값과 다름: 받은 값 3, 지금 4" in out and "미리보기를 다시" in out, out
    assert not bodies_for("/sandbox/rows/delete"), out
    code, out = run_cli(["delete", "--request", del_where, "--confirm", "4"])
    assert code == 0 and bodies_for("/sandbox/rows/delete") and "4" in out, out
    inserts = len(bodies_for("/sandbox/rows/insert"))  # 조회 시험의 422 요청이 하나 남아 있다
    upsert = json_file({"schema": "BS", "table": "투자후보", "rows": [{"코드": "A"}], "mode": "upsert"})
    code, out = run_cli(["insert", "--request", upsert])
    assert code == 3 and len(bodies_for("/sandbox/rows/insert")) == inserts, out
    assert "보낸 컬럼만 수정" in out and "확인값: 1" in out, out
    code, out = run_cli(["insert", "--request", upsert, "--confirm", "1"])
    assert code == 0 and "새로 삽입 1" in out and "수정 0" in out, "upsert 는 새로 넣은 행과 고친 행을 나눠 보인다"
    inserts += 1
    code, out = run_cli(["insert", "--request", json_file({"schema": "BS", "table": "투자후보", "rows": [{"코드": "B"}]})])
    assert code == 0 and len(bodies_for("/sandbox/rows/insert")) == inserts + 1, "append 는 확인 없이 실행"
    upd_all = json_file({"schema": "BS", "table": "투자후보", "set": {"단계": "완료"}, "all": True})
    code, out = run_cli(["update", "--request", upd_all])
    assert code == 3 and "확인값: 120" in out and "추정치" in out and not bodies_for("/sandbox/rows/update"), out
    code, out = run_cli(["delete", "--request", json_file({"schema": "BS", "table": "투자후보", "all": True})])
    assert code == 1 and "확인값" not in out and "truncate" in out, "모든 행 삭제는 truncate 가 맡는다"
    assert bodies_for("/sandbox/rows/delete")[-1].get("where"), "조건 없는 요청은 보내지 않는다"
    ow_where = json_file({"schema": "BS", "table": "투자후보", "where": {"코드": "B"},
                          "rows": [{"코드": "B", "단계": "재검토"}, {"코드": "D", "단계": "재검토"}]})
    code, out = run_cli(["overwrite", "--request", ow_where])
    assert code == 3 and "확인값: 1" in out and "보낼 행: 2" in out and "비워질 컬럼" not in out, out
    assert not bodies_for("/sandbox/rows/overwrite"), out
    code, out = run_cli(["overwrite", "--request", ow_where, "--confirm", "1"])
    assert code == 0 and "삭제한 행: 1" in out and "삽입한 행: 2" in out, out
    assert not bodies_for("/sandbox/rows/delete/preview"), "가리켜지지 않는 테이블의 범위 교체는 미리 지워 보지 않는다"
    ow_all = json_file({"schema": "BS", "table": "투자후보", "all": True, "rows": [{"코드": "E"}]})
    code, out = run_cli(["overwrite", "--request", ow_all])
    assert code == 3 and "확인값: 120" in out and len(bodies_for("/sandbox/rows/overwrite")) == 1, out
    assert "비워질 컬럼: 단계" in out, "보내지 않은 컬럼을 이름으로 알린다"
    fake.tables["큰표"] = {**_fake_tables()["투자후보"], "rows": [{"코드": str(i), "단계": "x"} for i in range(MAX_ROWS + 1)]}
    big = json_file({"schema": "BS", "table": "큰표", "where": {"단계": "x"}, "rows": [{"코드": "0", "단계": "x"}]})
    code, out = run_cli(["overwrite", "--request", big])
    assert code == 1 and "나눠" in out and "확인값" not in out, "지울 행 수를 모르는 범위 교체는 실행하지 않는다"
    del fake.tables["큰표"]
    fake.fail["/sandbox/rows/overwrite"] = ("write_outcome_unknown", "판정 불능")
    code, out = run_cli(["overwrite", "--request", ow_where, "--confirm", "1"])
    assert code == 1 and "다시 보내지 않" in out and len(bodies_for("/sandbox/rows/overwrite")) == 2, out
    code, out = run_cli(["truncate", "--schema", "BS", "--table", "투자후보"])
    assert code == 3 and "확인값: 120" in out and not bodies_for("/sandbox/table/truncate"), out
    code, out = run_cli(["truncate", "--schema", "BS", "--table", "투자후보", "--confirm", "120"])
    assert code == 0 and "비움" in out and fake.tables["투자후보"]["rows"] == [], out
    selects = len(bodies_for("/sandbox/rows/select"))
    code, out = run_cli(["drop", "--schema", "BS", "--table", "투자후보"])
    assert code == 3 and "확인값: 120" in out and len(bodies_for("/sandbox/rows/select")) == selects, out
    code, out = run_cli(["alter", "--change", json_file({"schema": "BS", "table": "투자후보", "drop_column": "단계"})])
    assert code == 3 and "ix_단계" in out, out
    code, out = run_cli(["alter", "--change", json_file({"schema": "BS", "table": "투자후보",
                                                          "rename_column": {"from": "단계", "to": "상태"}})])
    assert code == 3 and "확인값: 상태" in out and "깨질 수 있음" in out, out
    assert run_cli(["index-drop", "--schema", "BS", "--table", "투자후보", "--name", "ix_단계"])[0] == 0
    code, out = run_cli(["alter", "--change", json_file({"schema": "BS", "table": "투자후보",
                                                          "set_description": {"description": "요약"}})])
    assert code == 0, out
    new_table = {"schema": "BS", "table": "새표", "columns": [{"name": "코드", "type": "text"}],
                 "primary_key": ["코드"], "description": "요약"}
    code, out = run_cli(["create", "--spec", json_file(new_table), "--purpose", "월별 집계"])
    assert code == 0 and record.has("BS", "새표"), out
    no_desc = {k: v for k, v in new_table.items() if k != "description"} | {"table": "설명없는표"}
    assert run_cli(["create", "--spec", json_file(no_desc), "--purpose", "x"])[0] == 1 and "설명없는표" not in fake.tables
    code, out = run_cli(["alter", "--change", json_file({"schema": "BS", "table": "새표", "rename_table": "새표2"}),
                         "--confirm", "새표2"])
    assert code == 0 and "완료" in out and record.has("BS", "새표2") and not record.has("BS", "새표"), out
    fake.tables["새표2"]["rows"] = [{"코드": "A"}, {"코드": "B"}]  # 새 테이블은 DB 통계가 없어 추정 행 수가 null 이다
    code, out = run_cli(["tables", "--schema", "BS"])
    assert "새표2  행 수 모름(DB 통계 없음)" in out and "추정 없음" not in out, out
    code, out = run_cli(["drop", "--schema", "BS", "--table", "새표2"])
    assert code == 3 and "행: 2" in out and "확인값: 2" in out and "없음" not in out, out  # 추정값이 없으면 실제로 센다
    fake.fail["/sandbox/table/drop"] = ("write_outcome_unknown", "판정 불능")
    code, out = run_cli(["drop", "--schema", "BS", "--table", "새표2", "--confirm", "2"])
    assert code == 1 and record.has("BS", "새표2") and "다시 보내지 않" in out and bodies_for("/sandbox/table/drop"), out
    record.RECORD.write_text("{깨짐", encoding="utf-8")
    n = len(bodies_for("/sandbox/table/create"))
    code, out = run_cli(["create", "--spec", json_file(new_table | {"table": "새표3"}), "--purpose", "x"])
    assert code == 1 and "덮어쓰지 않음" in out and len(bodies_for("/sandbox/table/create")) == n, out
    _selfcheck_record()
    _selfcheck_foreign_keys(fake, json_file, bodies_for)


def _selfcheck_foreign_keys(fake: Fake, json_file, bodies_for) -> None:
    """외래키와 함께 삭제. 계약 1 에 파일 셋과 정산 둘이 딸리고, 둘 다 계약을 cascade 로 가리킨다."""
    number = [{"name": "번호", "type": "integer", "nullable": False}]
    contract = {"schema": "BS", "table": "계약", "columns": number, "primary_key": ["번호"], "description": "계약"}
    assert run_cli(["create", "--spec", json_file(contract), "--purpose", "x"])[0] == 0
    for child in ("파일", "정산"):
        spec = {"schema": "BS", "table": child, "description": child, "primary_key": ["번호"],
                "columns": number + [{"name": "계약", "type": "integer"}],
                "foreign_keys": [{"columns": ["계약"], "references": {"table": "계약"}, "on_delete": "cascade"}]}
        code, out = run_cli(["create", "--spec", json_file(spec), "--purpose", "x"])
        assert code == 0 and "인덱스 없음" in out and "index-create" in out, "외래키 컬럼에 인덱스가 없으면 알린다"
    fake.tables["계약"]["rows"] = [{"번호": 1}, {"번호": 2}]
    fake.tables["파일"]["rows"] = [{"번호": n, "계약": 1} for n in (1, 2, 3)] + [{"번호": 4, "계약": 2}]
    fake.tables["정산"]["rows"] = [{"번호": n, "계약": 1} for n in (1, 2)]
    one = json_file({"schema": "BS", "table": "계약", "where": {"번호": 1}})
    code, out = run_cli(["delete", "--request", one])
    assert code == 3 and "조건에 맞는 행: 1" in out and "함께 삭제됨: BS.정산 2, BS.파일 3" in out, out
    assert "확인값: 1+5" in out and len(fake.tables["파일"]["rows"]) == 4, "미리보기는 아무것도 지우지 않는다"
    fake.tables["파일"]["rows"].append({"번호": 5, "계약": 1})  # 동료가 딸린 파일을 추가
    code, out = run_cli(["delete", "--request", one, "--confirm", "1+5"])
    assert code == 1 and "지금 1+6" in out and not bodies_for("/sandbox/rows/delete")[-1]["table"] == "계약", out
    code, out = run_cli(["delete", "--request", one, "--confirm", "1+6"])
    assert code == 0 and "삭제한 행: 1 · 함께 삭제됨: BS.정산 2, BS.파일 4" in out, out
    assert fake.tables["정산"]["rows"] == [] and len(fake.tables["파일"]["rows"]) == 1, fake.tables["파일"]

    overwrites = len(bodies_for("/sandbox/rows/overwrite"))
    two = json_file({"schema": "BS", "table": "계약", "where": {"번호": 2}, "rows": [{"번호": 2}]})
    code, out = run_cli(["overwrite", "--request", two])
    assert code == 1 and "범위 교체 불가" in out and "BS.파일 1" in out and "upsert" in out, out
    assert "확인값" not in out and len(bodies_for("/sandbox/rows/overwrite")) == overwrites, "거절될 범위 교체는 묻지 않는다"
    for whole in (["truncate"], ["drop"]):
        code, out = run_cli([*whole, "--schema", "BS", "--table", "계약"])
        assert code == 1 and "확인값" not in out and "BS.파일" in out and "drop_foreign_key" in out, (whole, out)
    assert not bodies_for("/sandbox/table/truncate")[1:] and "계약" in fake.tables, "거절될 통째 삭제는 묻지 않는다"
    gone = json_file({"schema": "BS", "table": "계약", "all": True, "rows": [{"번호": 3}]})
    code, out = run_cli(["overwrite", "--request", gone])
    assert code == 3 and "다른 테이블이 이 테이블을 외래키로 가리킴" in out, "범위가 전부면 묻되 알린다"

    key = {"name": "fk_정산_계약", "columns": ["계약"], "references": {"table": "계약"}}
    fake.tables["정산"]["foreign_keys"] = []
    fake.tables["정산"]["indexes"].append({"name": "ix_계약", "columns": ["계약"], "unique": False})
    code, out = run_cli(["alter", "--change", json_file({"schema": "BS", "table": "정산", "add_foreign_key": key})])
    assert code == 0 and "완료" in out and "인덱스 없음" not in out, "걸기는 확인 없이 실행하고, 인덱스가 있으면 알리지 않는다"
    fake.tables["정산"]["rows"] = [{"번호": 9, "계약": 2}]
    code, out = run_cli(["delete", "--request", json_file({"schema": "BS", "table": "계약", "where": {"번호": 2}})])
    assert code == 1 and "가리켜 지울 수 없음" in out and "BS.정산" in out and "확인값" not in out, out
    assert "violates" not in out, "데이터베이스의 영어 원문 대신 가리키는 테이블을 알린다"
    fake.tables["정산"]["rows"] = []
    drop_key = json_file({"schema": "BS", "table": "파일", "drop_foreign_key": "파일_계약_fkey"})
    code, out = run_cli(["alter", "--change", drop_key])
    assert code == 3 and "확인값: 파일_계약_fkey" in out and "BS.계약" in out and "함께 삭제" in out, out
    code, out = run_cli(["alter", "--change", drop_key, "--confirm", "파일_계약_fkey"])
    assert code == 0 and fake.tables["파일"]["foreign_keys"] == [], out
    alters = len(bodies_for("/sandbox/table/alter"))
    code, out = run_cli(["alter", "--change", json_file({"schema": "BS", "table": "파일", "drop_foreign_key": "없는키"})])
    assert code == 1 and "없는키" in out and len(bodies_for("/sandbox/table/alter")) == alters, "없는 외래키는 묻지 않고 멈춘다"

    code, out = run_cli(["alter", "--change", json_file({"schema": "BS", "table": "정산", "drop_column": "계약"})])
    assert code == 3 and "같이 사라짐: 외래키 fk_정산_계약" in out and "ix_계약" in out, out
    code, out = run_cli(["alter", "--change", json_file({"schema": "BS", "table": "계약", "drop_column": "번호"})])
    assert code == 1 and "BS.정산" in out and "drop_foreign_key" in out, "가리켜지는 컬럼은 묻지 않고 멈춘다"
    assert len(bodies_for("/sandbox/table/alter")) == alters
    for code_name in ("sandbox_invalid_foreign_key", "sandbox_unknown_foreign_key", "sandbox_overwrite_referenced",
                      "sandbox_still_referenced", "sandbox_index_in_use"):
        assert code_name in NEXT_BY_CODE, code_name
    assert "upsert" in NEXT_BY_CODE["sandbox_overwrite_referenced"]


def _selfcheck_record() -> None:
    """내 테이블 목록 명령. 쓰기 시험이 깨뜨려 둔 목록 파일을 지우고 시작한다."""
    record.RECORD.unlink(missing_ok=True)
    assert run_cli(["record", "add", "--schema", "BS", "--table", "투자후보", "--purpose", "동료 테이블"])[0] == 0
    assert run_cli(["record", "add", "--schema", "BS", "--table", "없는표", "--purpose", "x"])[0] == 1
    assert not record.has("BS", "없는표")
    record.add("BS", "사라진표", "x")
    code, out = run_cli(["record", "list"])
    assert code == 0 and "사라진표" in out and "DBGateway 목록에 없음" in out, out
    assert run_cli(["record", "rename", "--schema", "BS", "--table", "투자후보", "--to", "후보"])[0] == 0
    assert record.has("BS", "후보") and not record.has("BS", "투자후보")
    assert run_cli(["record", "remove", "--schema", "BS", "--table", "사라진표"])[0] == 0
    assert not record.has("BS", "사라진표")


if __name__ == "__main__":
    # Windows 에서 출력이 파이프로 나가면 파이썬은 CP949 로 쓰고 한글 밖의 문자에서 멈춘다. --help 도 거치도록 main 앞에 둔다.
    sys.stdout.reconfigure(encoding="utf-8")
    sys.stderr.reconfigure(encoding="utf-8")
    sys.exit(main())
