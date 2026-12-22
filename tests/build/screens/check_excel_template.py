"""엑셀 결과표 템플릿의 두 결함을 실제로 실행해 확인한다.

    python tests/build/screens/check_excel_template.py [템플릿 폴더]

긴급 수정 브랜치 fix/excel-template-api-base 의 b3910a0 tests/hotfix/check_excel_template.py 를 옮긴 파일이다. 바꾼 곳은
이 파일 위치(tests/hotfix → tests/build/screens, 그래서 저장소 폴더가 parents[2] → parents[3])와 검사 대상 템플릿 경로
(plugins/kw-dashboard/... → plugins/kw-build/...)이고, 검사 항목과 판정은 그대로다. 템플릿 폴더를 인자로 주면 그 폴더를 검사한다
(tests/test_build.ps1 의 -PluginDir 로 다른 폴더를 검사할 때 쓴다).

1. 화면 주소: menu.ts 와 ExcelFeaturePage.tsx 가 만드는 요청 주소를 node 로 계산해, 운영 접두어(/exec/) 아래에서
   모두 /exec/api/<기능>/... 가 되는지 본다. withBase 는 셸 basePath.ts 와 같게 '/exec' + 인자 로 흉내 낸다.
2. 게이트웨이 주소: winus.py 와 store.py 를 QUERY_GATEWAY_URL 없이·있게 각각 새 프로세스에서 불러 실제 호출 경로까지
   실행한다. 네트워크 호출은 가짜 httpx 로 바꿔 보낸 주소만 기록한다.

검사 전제: 화면은 menu.ts 가 ExcelFeaturePage 에 api 속성을 넘기는 구조를 유지하고, 요청 주소는 getJson(...) 의
첫 인자와 <a href={...}> 에 그 자리에서 적는다. 실패하면 줄마다 FAIL 과 이유를 내고 종료 코드 1 로 끝난다.
"""
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

REPO = Path(__file__).resolve().parents[3]
TPL = Path(sys.argv[1]).resolve() if len(sys.argv) > 1 else REPO / "plugins/kw-build/skills/building-dashboard-from-excel/templates"
FRONT = TPL / "frontend"
BACK = TPL / "backend"
DEFAULT_GATEWAY = "https://115.71.30.60/dbgateway"
BASE = "/exec"  # 운영 접두어 예시. 로컬(접두어 /)에서는 결함이 드러나지 않으므로 접두어를 둔다
FEATURE = "demo"
ENDPOINTS = {"dates", "tables", "table", "upload", "refetch", "export", "form"}

results = []


def check(label, ok, detail=""):
    results.append(ok)
    print(f"{'PASS' if ok else 'FAIL'}  {label}" + ("" if ok or not detail else f"\n      -> {detail}"))


# ---------- 소스 해석 도우미 ----------

def read_expr(src, i, stop):
    """src[i] 부터 괄호·문자열·템플릿 문자열을 짝 맞춰 읽고, 바깥 단계의 stop 글자 앞에서 멈춘다."""
    depth, j, out = 0, i, []
    while j < len(src):
        ch = src[j]
        if ch in "'\"":
            k = j + 1
            while src[k] != ch:
                k += 2 if src[k] == "\\" else 1
            out.append(src[j:k + 1]); j = k + 1; continue
        if ch == "`":
            k, tdepth = j + 1, 0
            while True:
                if src[k] == "\\": k += 2; continue
                if src.startswith("${", k): tdepth += 1; k += 2; continue
                if src[k] == "}" and tdepth: tdepth -= 1; k += 1; continue
                if src[k] == "`" and not tdepth: break
                k += 1
            out.append(src[j:k + 1]); j = k + 1; continue
        if depth == 0 and ch in stop:
            break
        if ch in "([{": depth += 1
        elif ch in ")]}": depth -= 1
        out.append(ch); j += 1
    return "".join(out).strip()


def url_sites(src):
    """getJson 첫 인자와 href={...} 식 목록."""
    sites = []
    for m in re.finditer(r"(?<!function )\bgetJson(?:<.*?>)?\(", src):
        sites.append(("getJson", read_expr(src, m.end(), ",)")))
    for m in re.finditer(r"\bhref=\{", src):
        sites.append(("href", read_expr(src, m.end(), "}")))
    return sites


def run_node(script, payload):
    node = shutil.which("node")
    if not node:
        return None, "node 가 없어 화면 주소를 계산하지 못함"
    with tempfile.TemporaryDirectory() as d:
        js = Path(d) / "eval.js"
        js.write_text(script, encoding="utf-8")
        p = subprocess.run([node, str(js)], input=json.dumps(payload), capture_output=True, text=True, encoding="utf-8")
    if p.returncode:
        return None, p.stderr.strip()[:500]
    return json.loads(p.stdout), ""


EVAL_JS = r"""
const input = JSON.parse(require('fs').readFileSync(0, 'utf8'));
const withBase = (p) => input.base + p;  // 셸 basePath.ts 와 같다: withBase('api/x') 는 '/execapi/x'
const ev = (expr, vars) => {
  const names = ['withBase', 'encodeURIComponent', ...Object.keys(vars)];
  return Function(...names, `return (${expr});`)(withBase, encodeURIComponent, ...Object.values(vars));
};
const out = {};
try { out.api = ev(input.apiExpr, {}); } catch (e) { out.apiError = String(e); }
out.sites = input.sites.map(([kind, expr]) => {
  try {
    const vars = { api: out.api, date: '2026-01-02', day: '2026-01-02', name: 't1' };
    let url = ev(expr, vars);
    if (kind === 'getJson') url = ev(input.fetchArg, { ...vars, url });  // getJson 안의 fetch(...) 가 바꾸는 주소까지 계산
    return { kind, expr, url };
  } catch (e) { return { kind, expr, error: String(e) }; }
});
process.stdout.write(JSON.stringify(out));
"""


def unwrapped_api_literals(src):
    """withBase( 바로 안이 아닌 '/api…'·'/data…' 문자열 시작 위치(줄 번호)."""
    bad = []
    for m in re.finditer(r"""['"`]/(?:api|data)\b""", src):
        before = src[:m.start()].rstrip()
        if not before.endswith("withBase("):
            bad.append(src.count("\n", 0, m.start()) + 1)
    return bad


IMPORT_RE = re.compile(r"""import\s*\{[^}]*\bwithBase\b[^}]*\}\s*from\s*['"]\.\./\.\./shell/basePath(?:\.ts)?['"]""")


def check_frontend():
    print("--- 화면 주소 (운영 접두어 /exec/ 기준) ---")
    menu = (FRONT / "menu.ts").read_text(encoding="utf-8")
    page = (FRONT / "ExcelFeaturePage.tsx").read_text(encoding="utf-8")

    m = re.search(r"\bapi\s*:\s*", menu)
    api_expr = read_expr(menu, m.end(), ",}").replace("<기능>", FEATURE) if m else None
    check("F1 menu.ts 가 ExcelFeaturePage 에 api 속성을 넘긴다", api_expr is not None, "menu.ts 에서 api: 를 찾지 못함")

    fm = re.search(r"\bawait\s+fetch\(", page)
    fetch_arg = read_expr(page, fm.end(), ",)") if fm else "url"
    sites = url_sites(page)
    got, err = run_node(EVAL_JS, {"base": BASE, "apiExpr": api_expr or "undefined", "fetchArg": fetch_arg, "sites": sites})
    if got is None:
        check("F2 node 로 요청 주소를 계산한다", False, err)
        return
    check("F2 node 로 요청 주소를 계산한다", "apiError" not in got and all("error" not in s for s in got["sites"]),
          "; ".join([got.get("apiError", "")] + [f"{s['expr']}: {s['error']}" for s in got["sites"] if "error" in s]).strip("; "))

    prefix = f"{BASE}/api/{FEATURE}/"
    wrong = [f"{s['kind']} {s['expr']} => {s.get('url')}" for s in got["sites"] if not str(s.get("url", "")).startswith(prefix)]
    check(f"F3 화면의 모든 요청 주소({len(got['sites'])}곳)가 {prefix} 로 시작한다", bool(got["sites"]) and not wrong,
          "\n      -> ".join(wrong) or "요청 주소를 하나도 찾지 못함")

    double = [s["url"] for s in got["sites"] if str(s.get("url", "")).startswith(BASE + BASE)]
    check("F4 접두어가 두 번 붙은 주소가 없다", not double, ", ".join(double))

    reached = {str(s.get("url", ""))[len(prefix):].split("?")[0] for s in got["sites"] if str(s.get("url", "")).startswith(prefix)}
    check(f"F5 API 일곱 곳({', '.join(sorted(ENDPOINTS))})이 모두 접두어 아래로 간다", ENDPOINTS <= reached,
          f"빠진 곳: {sorted(ENDPOINTS - reached)}")

    for fname, src in (("menu.ts", menu), ("ExcelFeaturePage.tsx", page)):
        bad = unwrapped_api_literals(src)
        check(f"F6 {fname} 에 withBase 로 감싸지 않은 '/api'·'/data' 문자열이 없다", not bad, f"줄 {bad}")
        if re.search(r"\bwithBase\(", src):
            check(f"F7 {fname} 가 withBase 를 셸의 ../../shell/basePath 에서 가져온다", bool(IMPORT_RE.search(src)),
                  "import { withBase } from '../../shell/basePath' 가 없음")


# ---------- 게이트웨이 주소 ----------

PROBE = r"""
import json, sys
sys.path.insert(0, sys.argv[1])
import httpx

calls = []

class Resp:
    status_code = 200
    headers = {}
    text = "{}"
    def json(self): return {"rows": [{"a": "1"}], "truncated": False}
    def raise_for_status(self): pass

def join(base, path):
    return str(path) if not base else str(base).rstrip("/") + "/" + str(path).lstrip("/")

class Client:
    def __init__(self, base_url="", **kw): self.base, self.kw = base_url, kw
    def __enter__(self): return self
    def __exit__(self, *a): pass
    def close(self): pass
    def request(self, method, path, **kw):
        calls.append({"url": join(self.base, path), "headers": {**dict(self.kw.get("headers") or {}), **dict(kw.get("headers") or {})}})
        return Resp()
    def post(self, path, **kw): return self.request("POST", path, **kw)
    def get(self, path, **kw): return self.request("GET", path, **kw)

def top(method):
    return lambda url, **kw: (calls.append({"url": str(url), "headers": dict(kw.get("headers") or {})}), Resp())[1]

httpx.Client = Client
httpx.post, httpx.get, httpx.request = top("POST"), top("GET"), (lambda method, url, **kw: top(method)(url, **kw))

out = {}
try:
    if sys.argv[2] == "winus":
        import winus
        winus.fetch(7, {"d": "2026-01-02"})
    else:
        import store
        c = store.SandboxClient("tok") if sys.argv[2] == "store" else store.SandboxClient("tok", url="http://explicit.example/gw")
        c.post("select", {"x": 1})
except Exception as e:
    out["error"] = f"{type(e).__name__}: {e}"
out["calls"] = calls
print(json.dumps(out))
"""


def probe(module, gateway):
    env = {k: v for k, v in os.environ.items() if k not in ("QUERY_GATEWAY_URL", "KIWOOM_ACCESS_KEY")}
    env["KIWOOM_ACCESS_KEY"] = " key-123\n"
    env["PYTHONIOENCODING"] = "utf-8"
    if gateway is not None:
        env["QUERY_GATEWAY_URL"] = gateway
    with tempfile.TemporaryDirectory() as d:
        p = subprocess.run([sys.executable, "-c", PROBE, str(BACK), module], capture_output=True, text=True,
                           encoding="utf-8", env=env, cwd=d)
    if p.returncode:
        return {"error": p.stderr.strip()[-500:], "calls": []}
    return json.loads(p.stdout.strip().splitlines()[-1])


def expect(label, got, url, header):
    calls = got["calls"]
    detail = got.get("error") or f"보낸 주소 {[c['url'] for c in calls]}"
    ok = not got.get("error") and len(calls) == 1 and calls[0]["url"] == url
    check(label, ok, f"{detail} (기대 {url})")
    if ok:
        h = calls[0]["headers"].get("Authorization")
        check(f"{label} - 인증 헤더 유지", h == header, f"Authorization={h!r} (기대 {header!r})")


def check_backend():
    print("--- 게이트웨이 주소 ---")
    other = "http://gw.example/dbg"
    expect("B1 winus.fetch: QUERY_GATEWAY_URL 없이 오류 없이 기본 주소로 보낸다", probe("winus", None),
           f"{DEFAULT_GATEWAY}/winus/query/7", "Bearer key-123")
    expect("B2 winus.fetch: QUERY_GATEWAY_URL 이 있으면 그 주소로 보낸다", probe("winus", other),
           f"{other}/winus/query/7", "Bearer key-123")
    expect("B3 SandboxClient: QUERY_GATEWAY_URL 없이 오류 없이 기본 주소로 보낸다", probe("store", None),
           f"{DEFAULT_GATEWAY}/sandbox/select", "Bearer tok")
    expect("B4 SandboxClient: QUERY_GATEWAY_URL 이 있으면 그 주소로 보낸다", probe("store", other),
           f"{other}/sandbox/select", "Bearer tok")
    expect("B5 SandboxClient: url 인자를 주면 환경 변수보다 그 값을 쓴다", probe("store_url", other),
           "http://explicit.example/gw/sandbox/select", "Bearer tok")

    bad = []
    for f in sorted(BACK.glob("*.py")):
        for n, line in enumerate(f.read_text(encoding="utf-8").splitlines(), 1):
            if re.search(r"""environ\[\s*['"]QUERY_GATEWAY_URL['"]\s*\]""", line):
                bad.append(f"{f.name}:{n}")
    check("B6 templates/backend 의 어느 파일도 QUERY_GATEWAY_URL 을 os.environ[...] 로 읽지 않는다", not bad, ", ".join(bad))


if __name__ == "__main__":
    check_frontend()
    check_backend()
    print(f"\n{results.count(True)} passed, {results.count(False)} failed")
    sys.exit(0 if all(results) else 1)
