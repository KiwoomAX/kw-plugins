"""엑셀의 DB 조회마다 조회 조건 칸, 결과 표, 결과를 쓰는 수식·피벗·차트를 찾아 JSON 으로 낸다.

원본은 읽기만 한다. 접속 문자열은 결과에 넣지 않고, SQL 에 든 계정과 비밀번호는 가린다.
연결 종류와 파일 상태는 같은 플러그인의 쿼리 분리 스킬(extracting-excel-queries)이 판정한다.
"""
import argparse
import json
import posixpath
import re
import sys
from collections import Counter, defaultdict
from pathlib import Path

EXTRACTOR = Path(__file__).resolve().parents[2] / "extracting-excel-queries/scripts"
sys.path.insert(0, str(EXTRACTOR))
from _workbook import M, MAX_ROW, Workbook, bounds, col_letters, split_sheet  # noqa: E402

CONVERTIBLE = "ODBC 쿼리 테이블"
# 참조하는 칸을 글자로 만들어 내는 함수. 이 함수가 조회 결과를 쓰는지는 수식만 보고 알 수 없다
DYNAMIC = re.compile(r"\b(INDIRECT|OFFSET)\(", re.I)
# 다른 엑셀 파일을 읽는 수식. 엑셀은 그 파일을 [1] 같은 번호나 파일 이름으로 적는다
OTHER_FILE = re.compile(r"\[\d+\]|\.xl\w*\]", re.I)


def overlaps(a, b):
    return a[0] <= b[2] and b[0] <= a[2] and a[1] <= b[3] and b[1] <= a[3]


def read_connections(p):
    """연결 id 마다 이름, SQL, 조회 조건 칸. 접속 문자열은 읽지 않는다."""
    from _secrets import mask
    out = {}
    if "xl/connections.xml" not in p.parts:
        return out
    for c in p.xml("xl/connections.xml"):
        db = c.find(M + "dbPr")
        params = []
        for e in c.iter(M + "parameter"):
            params.append({"cell": e.get("cell"), "fixed_value": e.get("string") or e.get("integer") or e.get("double"),
                           "auto_refresh": e.get("refreshOnChange") in ("1", "true")})
        out[c.get("id")] = {"name": c.get("name"), "type": c.get("type"),
                            "sql": mask(db.get("command") or "", set()) if db is not None else "",
                            "refresh_on_open": c.get("refreshOnLoad") in ("1", "true"), "parameters": params}
    return out


def read_table(p, part):
    """표 하나의 이름, 범위, 열 구분(받는 값인지 수식인지), 연결 id."""
    t = p.xml(part)
    qt = next((x for x in p.rels(part).values() if x.startswith("xl/queryTables/")), None)
    unbound, cid, on_open = set(), None, False
    if qt:
        q = p.xml(qt)
        cid, on_open = q.get("connectionId"), q.get("refreshOnLoad") in ("1", "true")
        unbound = {f.get("tableColumnId") for f in q.iter(M + "queryTableField") if f.get("dataBound") in ("0", "false")}
    columns = []
    for c in t.iter(M + "tableColumn"):
        f = c.find(M + "calculatedColumnFormula")
        columns.append({"name": c.get("name").replace("_x000a_", "\n"), "filled_by_query": bool(qt) and c.get("id") not in unbound,
                        "formula": None if f is None else f.text})
    state = [f"필터가 걸림: {columns[int(f.get('colId'))]['name']}" for f in t.iter(M + "filterColumn") if len(f)]
    if int(t.get("totalsRowCount") or 0):
        state.append("요약 행이 있음")
    if t.get("headerRowCount") == "0":
        state.append("머리글이 숨겨짐")
    return {"table": t.get("displayName"), "range": t.get("ref"), "connection": cid, "refresh_on_open": on_open, "columns": columns,
            "state": state}


def sheet_state(p, part):
    """값을 넣는 데 영향을 주는 시트의 상태. 시트 앞부분의 칸은 읽지 않고 설정만 찾는다."""
    if not part.startswith("xl/worksheets/"):
        return []
    text = p.z.read(part)
    state = []
    if re.search(rb'<(?:\w+:)?sheetProtection\b[^>]*\bsheet="(?:1|true)"', text):
        state.append("시트가 보호됨")
    if re.search(rb"<(?:\w+:)?filterColumn\b", text):
        state.append("시트에 필터가 걸림")
    return state


def read_results(p):
    """조회 결과가 있는 곳 전부. 표로 받는 것과, 표 없이 시트에 바로 받는 것을 함께 찾는다."""
    results = []
    for index, (sheet, part) in enumerate(p.sheets):
        first = len(results)
        for target in p.rels(part).values():
            if target.startswith("xl/tables/"):
                t = read_table(p, target)
                if t["connection"]:
                    results.append({"sheet": sheet, **t})
            elif target.startswith("xl/queryTables/"):
                q = p.xml(target)
                name = (q.get("name") or "").replace(" ", "_")
                ref = next((split_sheet(v)[1].replace("$", "") for n, local, v in p.names
                            if n == name and local == str(index)), None)
                results.append({"sheet": sheet, "table": None, "range": ref, "connection": q.get("connectionId"),
                                "refresh_on_open": q.get("refreshOnLoad") in ("1", "true"), "columns": [], "state": []})
        if len(results) > first:
            state = sheet_state(p, part)
            for r in results[first:]:
                r["state"] += state
    return results


def target_area(result):
    """결과가 늘어날 수 있으므로 표의 아래쪽은 시트 끝까지로 본다."""
    b = bounds(result["range"]) if result["range"] else None
    return (b[0], b[1], b[2], MAX_ROW) if b else None


def operands(formula):
    from openpyxl.formula import Tokenizer
    try:
        return [t.value for t in Tokenizer(formula).items if t.type == "OPERAND" and t.subtype == "RANGE"]
    except Exception:  # 토큰으로 나누지 못한 수식은 글자로만 찾는다
        return re.findall(r"(?:'[^']+'|[\w.가-힣]+)!\$?[A-Z]{1,3}\$?\d+(?::\$?[A-Z]{1,3}\$?\d+)?", formula)


class Matcher:
    """수식 하나가 어느 조회 결과를 읽는지 판정한다."""

    def __init__(self, results, names):
        self.results = results
        self.areas = [target_area(r) for r in results]
        self.alias = defaultdict(set)
        # 이름 정의가 다른 이름을 가리킬 수 있어 더 늘지 않을 때까지 반복한다
        while True:
            before = sum(map(len, self.alias.values()))
            for name, _local, text in names:
                self.alias[name] |= self.hits("=" + text, None)
            if sum(map(len, self.alias.values())) == before:
                break
        self.words = {r["table"] for r in results if r["table"]} | {r["sheet"] for r in results} | {n for n, v in self.alias.items() if v}

    def hits(self, formula, sheet):
        found = set()
        for op in operands(formula):
            head = op.split("[", 1)[0]
            owner, cells = split_sheet(op)
            found |= self.alias.get(cells, set())
            b = bounds(cells) if "[" not in op else None
            for i, r in enumerate(self.results):
                if r["table"] and head == r["table"]:
                    found.add(i)
                elif b and self.areas[i] and (owner or sheet) == r["sheet"] and overlaps(b, self.areas[i]):
                    found.add(i)
        return found

    def maybe(self, formula, sheet):
        return any(r["sheet"] == sheet for r in self.results) or any(w in formula for w in self.words)


def read_cells(p, matcher, results, wanted):
    """모든 칸을 한 번 읽어 결과를 쓰는 수식, 기존 오류, 필요한 칸의 저장된 값을 함께 모은다."""
    usage = [defaultdict(lambda: {"count": 0, "example_cell": "", "example": ""}) for _ in results]
    beside = [defaultdict(dict) for _ in results]
    others, dynamic, errors, saved = [[] for _ in results], Counter(), defaultdict(list), {}
    typed = [Counter() for _ in results]   # 수식 열에 값을 직접 넣은 칸 수
    for sheet, part in p.sheets:
        if not part.startswith("xl/worksheets/"):
            continue
        inside = [(i, bounds(r["range"])) for i, r in enumerate(results) if r["sheet"] == sheet and r["range"]]
        rules = []
        for c in p.cells(part, rules):
            at = f"{col_letters(c.col)}{c.row}"
            if (sheet, at) in wanted:
                saved[(sheet, at)] = c.value
            if not c.formula and c.value not in (None, ""):
                for i, b in inside:
                    if b and b[0] <= c.col <= b[2] and b[1] < c.row <= b[3]:
                        columns = results[i]["columns"]
                        if columns and columns[c.col - b[0]]["formula"] and not columns[c.col - b[0]]["filled_by_query"]:
                            typed[i][columns[c.col - b[0]]["name"]] += 1
            if c.error:
                errors[(sheet, col_letters(c.col), c.value)].append(at)
            if not c.formula:
                continue
            for i, b in inside:
                if b and c.row in (b[1] + 1, b[3]) and not b[0] <= c.col <= b[2]:
                    beside[i][c.col][c.row] = c.formula
            if DYNAMIC.search(c.formula):
                dynamic[sheet] += 1
            if not matcher.maybe(c.formula, sheet):
                continue
            own = {i for i, b in inside if b and overlaps((c.col, c.row, c.col, c.row), b)}  # 표 안의 수식 열은 columns 에 따로 있다
            for i in matcher.hits(c.formula, sheet) - own:
                u = usage[i][(sheet, col_letters(c.col))]
                u["count"] += 1
                if u["count"] == 1:
                    u["example_cell"], u["example"] = at, c.formula[:200]
        for where, f in rules:
            for i in matcher.hits(f, sheet):
                others[i].append(f"{sheet} {where} 유효성 검사 또는 조건부 서식")
    for part in sorted(p.parts):
        if re.match(r"^xl/pivotCache/pivotCacheDefinition\d+\.xml$", part):
            s = next(p.xml(part).iter(M + "worksheetSource"), None)
            if s is not None:
                source = s.get("name") or f"'{s.get('sheet')}'!{s.get('ref')}"
                for i in matcher.hits("=" + source, None):
                    others[i].append(f"피벗 {', '.join(pivot_places(p, part)) or source}")
        elif re.match(r"^xl/charts/chart\d+\.xml$", part):
            refs = {e.text for e in p.xml(part).iter() if e.tag.endswith("}f") and e.text}
            for i in set().union(*(matcher.hits("=" + f, None) for f in refs)):
                others[i].append(f"차트 {posixpath.basename(part)}")
    for i, r in enumerate(results):
        r["used_by_formulas"] = [{"sheet": s, "column": c, **u} for (s, c), u in usage[i].items()]
        r["used_by_others"] = sorted(set(others[i]))
        r["state"] += [f"수식 열에 직접 넣은 값이 있음: {name} {n}칸" for name, n in typed[i].items()]
        r["in_use"] = bool(r["used_by_formulas"] or r["used_by_others"])
        r["formulas_beside"] = formulas_beside(beside[i], bounds(r["range"])) if r["range"] else []
    return dynamic, errors, saved


def formulas_beside(found, b):
    """표에 바로 붙어 있고 첫 행과 마지막 행에 모두 수식이 있는 열. 원본 연결이 새 행까지 채워 주던 열이다."""
    rows = {b[1] + 1, b[3]}
    full = {col for col, f in found.items() if rows <= f.keys()}
    cols, col = [], b[0] - 1
    while col in full:
        cols.insert(0, col)
        col -= 1
    col = b[2] + 1
    while col in full:
        cols.append(col)
        col += 1
    return [{"column": col_letters(c), "formula": found[c][b[1] + 1][:200], "other_file": bool(OTHER_FILE.search(found[c][b[1] + 1]))}
            for c in cols]


def pivot_places(p, cache):
    """피벗 캐시를 쓰는 피벗이 있는 시트 이름."""
    out = []
    for sheet, part in p.sheets:
        for target in p.rels(part).values():
            if target.startswith("xl/pivotTables/") and cache in p.rels(target).values():
                out.append(sheet)
    return out


def wanted_cells(connections, results):
    """저장된 값이 필요한 칸: 조회 조건 칸과 결과의 첫 행."""
    out = set()
    for c in connections.values():
        for param in c["parameters"]:
            sheet, cell = split_sheet(param["cell"] or "")
            out.add((sheet, cell.replace("$", "")))
    for r in results:
        b = bounds(r["range"]) if r["range"] else None
        if b:
            out |= {(r["sheet"], f"{col_letters(c)}{b[1] + 1}") for c in range(b[0], b[2] + 1)}
    return out


def fill_saved(connections, results, saved):
    for c in connections.values():
        for param in c["parameters"]:
            sheet, cell = split_sheet(param["cell"] or "")
            param["saved_value"] = saved.get((sheet, cell.replace("$", "")))
    for r in results:
        b = bounds(r["range"]) if r["range"] else None
        if b:
            r["saved_rows"] = b[3] - b[1]
            r["first_row"] = [saved.get((r["sheet"], f"{col_letters(c)}{b[1] + 1}")) for c in range(b[0], b[2] + 1)]


def inspect(path):
    from _model import READ_FAILURE_KINDS
    from extract_queries import scan_file
    path = Path(path)
    found = scan_file(path)
    blocked = [c.kind for c in found if c.kind in READ_FAILURE_KINDS]
    if any("VBA 프로젝트 암호" in c.notes for c in found):
        blocked.append("매크로 프로젝트 암호")
    out = {"file": str(path), "blocked": sorted(set(blocked)), "queries": [], "not_converted": [], "existing_errors": [], "notes": []}
    # 옮기지 않는 연결은 종류와 위치만 알린다
    out["not_converted"] = [{"kind": c.kind, "location": c.location, "notes": c.notes}
                            for c in found if c.kind != CONVERTIBLE and c.kind not in READ_FAILURE_KINDS]
    if path.suffix.lower() not in (".xlsx", ".xlsm"):
        out["blocked"].append("전환하지 않는 파일 형식")
    if out["blocked"]:
        return out
    p = Workbook(path)
    connections = read_connections(p)
    results = read_results(p)
    if connections:
        dynamic, errors, saved = read_cells(p, Matcher(results, p.names), results, wanted_cells(connections, results))
        fill_saved(connections, results, saved)
        out["existing_errors"] = [{"sheet": s, "column": c, "error": e, "count": len(v), "example_cell": v[0]}
                                  for (s, c, e), v in errors.items()]
        if dynamic:
            out["notes"].append("참조하는 칸을 글자로 만드는 함수(INDIRECT, OFFSET)가 있어 조회 결과를 쓰는 수식이 빠졌을 수 있음: "
                                + ", ".join(f"{s} {n}개" for s, n in dynamic.items()))
    by_connection = defaultdict(list)
    for r in results:
        by_connection[r.pop("connection")].append(r)
    for cid, c in connections.items():
        if c.pop("type") != "1":
            continue
        c["refresh_on_open"] = c["refresh_on_open"] or any(r["refresh_on_open"] for r in by_connection[cid])
        for r in by_connection[cid]:
            r.pop("refresh_on_open")
        out["queries"].append({**c, "results": by_connection[cid]})
    p.close()
    return out


def main(argv):
    try:
        import olefile  # noqa: F401
        import openpyxl  # noqa: F401
    except ImportError:
        print("파이썬 라이브러리가 없다. SKILL.md 의 실행 명령으로 실행한다.")
        return 1
    ap = argparse.ArgumentParser(prog="inspect_usage.py")
    ap.add_argument("workbook")
    ap.add_argument("--out", required=True, help="결과 JSON 경로")
    args = ap.parse_args(argv)
    result = inspect(args.workbook)
    Path(args.out).write_text(json.dumps(result, ensure_ascii=False, indent=2, default=str), encoding="utf-8")
    sys.stdout.reconfigure(encoding="utf-8")
    if result["blocked"]:
        print("전환할 수 없음: " + ", ".join(result["blocked"]))
    for q in result["queries"]:
        where = "; ".join(f"{r['sheet']} {r['table'] or ''} {r.get('saved_rows', 0)}행 {'사용 중' if r['in_use'] else '참조 없음'}"
                          + (f" 표 옆 수식 {len(r['formulas_beside'])}열" if r.get("formulas_beside") else "") for r in q["results"])
        print(f"{q['name']}\t조건 {len(q['parameters'])}개\t{where or '결과 시트 없음'}")
        for r in q["results"]:
            if r["state"]:
                print(f"  {r['sheet']} {r['table'] or ''} 확인할 상태: {'; '.join(r['state'])}")
    print(f"전환하지 않는 연결 {len(result['not_converted'])}개, 기존 오류 {sum(e['count'] for e in result['existing_errors'])}칸")
    print(f"결과: {args.out}")
    return 3 if result["blocked"] else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
