"""tests/test_repo.ps1 이 쓰는 코드 읽기 도우미. 파이썬 파일을 실행하지 않고 구문 트리로 읽어 값을 JSON 으로 출력한다.

    python code_facts.py constant <파일> <이름>              모듈 수준 상수 값(문자열·튜플·집합 등)
    python code_facts.py same-funcs <파일A> <파일B> <함수>...   두 파일의 같은 이름 함수가 같은 코드인지(설명 문자열·주석 제외)와
                                                            그 함수가 쓰는 모듈 수준 상수가 같은 값인지
    python code_facts.py reasons <파일>                     이름이 _REASON 으로 끝나는 모듈 수준 문자열 상수 전부
    python code_facts.py docstring <파일>                   모듈 머리 설명
"""
import ast
import json
import sys


def load(path):
    with open(path, encoding="utf-8") as f:
        return ast.parse(f.read(), filename=path)


def module_assigns(tree):
    out = {}
    for node in tree.body:
        if isinstance(node, ast.Assign):
            for t in node.targets:
                if isinstance(t, ast.Name):
                    out[t.id] = node.value
        elif isinstance(node, ast.AnnAssign) and isinstance(node.target, ast.Name) and node.value is not None:
            out[node.target.id] = node.value
    return out


def value_of(node):
    try:
        v = ast.literal_eval(node)
    except Exception:
        return {"unevaluated": ast.dump(node)}
    if isinstance(v, (set, frozenset)):
        return {"set": sorted(v)}
    if isinstance(v, tuple):
        return {"tuple": list(v)}
    return v


def strip_docstrings(node):
    for n in ast.walk(node):
        if isinstance(n, (ast.FunctionDef, ast.AsyncFunctionDef, ast.ClassDef, ast.Module)):
            body = getattr(n, "body", None)
            if body and isinstance(body[0], ast.Expr) and isinstance(getattr(body[0], "value", None), ast.Constant) \
                    and isinstance(body[0].value.value, str):
                n.body = body[1:] or [ast.Pass()]
    return node


def functions(tree):
    return {n.name: n for n in tree.body if isinstance(n, (ast.FunctionDef, ast.AsyncFunctionDef))}


def cmd_constant(path, name):
    a = module_assigns(load(path))
    print(json.dumps({"found": name in a, "value": value_of(a[name]) if name in a else None}, ensure_ascii=False))


def cmd_same_funcs(path_a, path_b, names):
    ta, tb = load(path_a), load(path_b)
    fa, fb = functions(ta), functions(tb)
    ca, cb = module_assigns(ta), module_assigns(tb)
    result = {}
    for name in names:
        if name not in fa or name not in fb:
            result[name] = {"same": False, "why": f"함수 없음: {'A' if name not in fa else 'B'}"}
            continue
        da = ast.dump(strip_docstrings(fa[name]), include_attributes=False)
        db = ast.dump(strip_docstrings(fb[name]), include_attributes=False)
        used = sorted({n.id for n in ast.walk(fa[name]) if isinstance(n, ast.Name) and n.id in ca and n.id not in fa})
        diff_consts = [c for c in used if c not in cb or ast.dump(ca[c]) != ast.dump(cb[c])]
        result[name] = {"same": da == db and not diff_consts, "code_same": da == db, "constants": used, "constants_diff": diff_consts}
    print(json.dumps(result, ensure_ascii=False))


def cmd_reasons(path):
    a = module_assigns(load(path))
    out = {}
    for k, v in a.items():
        if k.endswith("_REASON"):
            val = value_of(v)
            if isinstance(val, str):
                out[k] = val
    print(json.dumps(out, ensure_ascii=False))


def cmd_docstring(path):
    print(json.dumps({"docstring": ast.get_docstring(load(path)) or ""}, ensure_ascii=False))


if __name__ == "__main__":
    sys.stdout.reconfigure(encoding="utf-8")
    cmd, rest = sys.argv[1], sys.argv[2:]
    if cmd == "constant":
        cmd_constant(rest[0], rest[1])
    elif cmd == "same-funcs":
        cmd_same_funcs(rest[0], rest[1], rest[2:])
    elif cmd == "reasons":
        cmd_reasons(rest[0])
    elif cmd == "docstring":
        cmd_docstring(rest[0])
    else:
        sys.exit(f"알 수 없는 명령: {cmd}")
