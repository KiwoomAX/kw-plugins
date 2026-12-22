"""원본과 전환본의 값 · 수식 · 오류를 비교해 다른 곳만 알린다. 두 파일 모두 읽기만 한다.

조회 결과 표는 --key 로 준 열이 같은 행끼리 비교한다. 나머지 칸은 같은 위치끼리 비교한다.
"""
import argparse
import json
import sys
from collections import defaultdict
from pathlib import Path

from _workbook import M, Workbook, bounds, col_letters

LIMIT = 20   # 종류마다 결과에 적는 예의 수


def read_tables(wb):
    """표 이름 → (시트, 범위, 열 이름 목록)."""
    out = {}
    for sheet, part in wb.sheets:
        for target in wb.rels(part).values():
            if target.startswith("xl/tables/"):
                t = wb.xml(target)
                out[t.get("displayName")] = (sheet, bounds(t.get("ref")), [c.get("name") for c in t.iter(M + "tableColumn")])
    return out


def same(a, b):
    """숫자는 계산 오차(상대 1e-9)까지 같다고 본다. 글자 "1" 과 숫자 1 은 다르다."""
    if type(a) is float and type(b) is float:
        return abs(a - b) <= 1e-9 * max(1.0, abs(a), abs(b))
    return type(a) is type(b) and a == b


def kind(v):
    return "빈칸" if v is None else "글자" if isinstance(v, str) else "참거짓" if isinstance(v, bool) else "숫자"


class Report:
    def __init__(self):
        self.groups = {}

    def add(self, where, what, example):
        g = self.groups.setdefault((where, what), {"where": where, "what": what, "count": 0, "examples": []})
        g["count"] += 1
        if len(g["examples"]) < LIMIT:
            g["examples"].append(example)


def grid(wb, part):
    return {(c.row, c.col): c for c in wb.cells(part)}


def table_rows(cells, area, names, key):
    """행을 구분하는 열의 값 → {열 이름: 칸}. 같은 값이 여러 행이면 나온 차례로 짝을 짓는다."""
    c1, r1, _c2, r2 = area
    rows, order = {}, []
    seen = defaultdict(int)
    for r in range(r1 + 1, r2 + 1):
        row = {n: cells.get((r, c1 + i)) for i, n in enumerate(names)}
        k = tuple(row[n].value if row[n] else None for n in key)
        if all(v is None for v in k):
            continue
        seen[k] += 1
        rows[(k, seen[k])] = row
        order.append((k, seen[k]))
    return rows, order


def compare_table(report, name, old, new, key):
    (oc, oa, names), (nc, na, new_names) = old, new
    if names != new_names:
        report.add(name, "표의 열이 다름", {"원본": names, "전환본": new_names})
        return {"table": name, "original_rows": oa[3] - oa[1], "converted_rows": na[3] - na[1], "matched": 0}
    a, a_order = table_rows(oc, oa, names, key)
    b, b_order = table_rows(nc, na, names, key)
    for k in a_order:
        if k not in b:
            report.add(name, "전환본에 없는 행", list(k[0]))
    for k in b_order:
        if k not in a:
            report.add(name, "전환본에만 있는 행", list(k[0]))
    both = [k for k in a_order if k in b]
    if both != [k for k in b_order if k in a]:
        report.add(name, "행 순서가 다름", "행을 구분하는 값은 같지만 놓인 순서가 다름")
    for k in both:
        for n in names:
            compare_cell(report, f"{name} [{n}]", a[k][n], b[k][n], list(k[0]), formula_moves=True)
    return {"table": name, "original_rows": len(a), "converted_rows": len(b), "matched": len(both)}


def compare_cell(report, where, old, new, at, formula_moves=False):
    ov, nv = old.value if old else None, new.value if new else None
    of, nf = old.formula if old else None, new.formula if new else None
    if (of is None) != (nf is None) or (of != nf and not formula_moves):
        report.add(where, "수식이 다름", {"위치": at, "원본": of, "전환본": nf})
    if new and new.error and not (old and old.error):
        report.add(where, "새로 생긴 오류", {"위치": at, "원본": ov, "전환본": nv})
    elif not same(ov, nv) and not (ov in (None, "") and nv in (None, "")):
        what = "값이 다름" if kind(ov) == kind(nv) else f"값 형식이 다름({kind(ov)} → {kind(nv)})"
        report.add(where, what, {"위치": at, "원본": ov, "전환본": nv})


def compare(original, converted, keys, skip=()):
    a, b = Workbook(original), Workbook(converted)
    report, tables = Report(), []
    ta, tb, b_parts = read_tables(a), read_tables(b), dict(b.sheets)
    missing = [t for t in keys if t not in ta or t not in tb]
    if missing:
        raise SystemExit(f"표를 찾지 못함: {', '.join(missing)}. 있는 표: {', '.join(ta)}")
    for t, key in keys.items():
        unknown = [k for k in key if k not in ta[t][2]]
        if unknown:
            raise SystemExit(f"표 {t} 에 없는 열: {', '.join(unknown)}. 있는 열: {', '.join(ta[t][2])}")
    for sheet, part in a.sheets:
        if sheet not in b_parts:
            report.add(sheet, "전환본에 없는 시트", sheet)
            continue
        if not part.startswith("xl/worksheets/") or sheet in skip:
            continue
        old, new = grid(a, part), grid(b, b_parts[sheet])
        inside = []
        for t, key in keys.items():
            if ta[t][0] == sheet:
                tables.append(compare_table(report, t, (old, *ta[t][1:]), (new, *tb[t][1:]), key))
                inside += [ta[t][1], tb[t][1]]
        for r, c in sorted(old.keys() | new.keys()):
            if not any(x[0] <= c <= x[2] and x[1] < r <= x[3] for x in inside):
                compare_cell(report, f"{sheet} {col_letters(c)}열", old.get((r, c)), new.get((r, c)), f"{col_letters(c)}{r}")
    added = [s for s, _ in b.sheets if s not in dict(a.sheets)]
    a.close()
    b.close()
    return {"same": not report.groups, "tables": tables, "skipped_sheets": list(skip), "added_sheets": added, "differences": list(report.groups.values())}


def main(argv):
    ap = argparse.ArgumentParser(prog="compare.py")
    ap.add_argument("original")
    ap.add_argument("converted")
    ap.add_argument("--key", action="append", default=[], metavar="표=열1,열2", help="조회 결과 표와, 행을 구분하는 열")
    ap.add_argument("--skip", action="append", default=[], metavar="시트", help="비교하지 않을 시트")
    ap.add_argument("--out", required=True, help="결과 JSON 경로")
    args = ap.parse_args(argv)
    sys.stdout.reconfigure(encoding="utf-8")
    keys = {}
    for item in args.key:
        table, _, columns = item.partition("=")
        if not columns:
            ap.error(f"--key 형식은 표=열1,열2 다: {item}")
        keys[table] = columns.split(",")
    result = compare(args.original, args.converted, keys, args.skip)
    Path(args.out).write_text(json.dumps(result, ensure_ascii=False, indent=2), encoding="utf-8")
    for t in result["tables"]:
        print(f"{t['table']}\t원본 {t['original_rows']}행\t전환본 {t['converted_rows']}행\t짝을 찾은 행 {t['matched']}")
    for d in result["differences"]:
        print(f"{d['where']}\t{d['what']}\t{d['count']}건\t예: {json.dumps(d['examples'][0], ensure_ascii=False)}")
    print("다른 곳 없음" if result["same"] else f"다른 종류 {len(result['differences'])}개. 자세한 예: {args.out}")
    return 0 if result["same"] else 3


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
