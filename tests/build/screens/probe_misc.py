"""kw-build 화면 검사의 실행 도우미. 결과는 JSON 파일 하나로 남긴다.

    python probe_misc.py xlsx <만들 엑셀>
    python probe_misc.py rmtree <building-kiwoom-dashboard scripts 폴더> <old|new> <결과.json>
    python probe_misc.py parse <sandbox.py> <결과.json> <인자...>
    python probe_misc.py analyzer <building-dashboard-from-excel scripts 폴더> <엑셀> <결과.json>
    python probe_misc.py offline <스크립트.py> [인자...]
    python probe_misc.py imports <building-dashboard-from-excel scripts 폴더> <결과.json>
    python probe_misc.py manifest-parse <fetch_manifest.py> <결과.json> <인자...>
    python probe_misc.py manifest-selfcheck <fetch_manifest.py> <결과.json>

- rmtree: intake_common.run_checks 가 만든 임시 폴더(읽기 전용 파일 포함)를 지우는지 실행한다. old 는 파이썬 3.12 미만을
  흉내 낸다(sys.version_info 를 3.11.9 로 두고, shutil.rmtree 가 onexc 인자를 받으면 3.11 과 같은 TypeError 를 낸다).
  new 는 이 PC 의 파이썬(3.12 이상) 그대로다. 두 경우 모두 rmtree 에 넘긴 인자 이름을 기록한다.
- parse: sandbox.py 의 main() 이 만드는 인자 해석기에 인자를 넣어 해석만 한다. 해석이 끝나면 명령을 실행하기 전에 멈춘다.
- analyzer·offline: 엑셀 분석기(explaining-excel-cell)는 실행할 때 사내 공용 폴더의 출처 대응표를 읽는다. 공용 폴더에
  접속하지 않도록 같은 이름의 대체 모듈(source_rules)을 먼저 등록한다. 분석기를 찾는 경로는 바꾸지 않는다.
"""
import json
import os
import runpy
import shutil
import stat
import sys
import types


def write(path, data):
    with open(path, "w", encoding="utf-8") as f:
        json.dump(data, f, ensure_ascii=False, indent=1)


def fake_source_rules():
    fake = types.ModuleType("source_rules")
    fake.RULES_PATH = "검사용-대체"
    fake.KEYS = ("servers", "schemas", "links", "paths")
    fake.load_rules = lambda path=None: ({k: {} for k in fake.KEYS}, "읽음")
    sys.modules["source_rules"] = fake


def cmd_xlsx(path):
    import openpyxl

    wb = openpyxl.Workbook()
    ws = wb.active
    ws["A1"], ws["A2"] = 1, "=A1+1"
    wb.save(path)


def cmd_rmtree(scripts, mode, out):
    used = []
    real = shutil.rmtree

    class VersionInfo(tuple):
        major = property(lambda s: s[0])
        minor = property(lambda s: s[1])
        micro = property(lambda s: s[2])
        releaselevel = property(lambda s: s[3])
        serial = property(lambda s: s[4])

    if mode == "old":
        sys.version_info = VersionInfo((3, 11, 9, "final", 0))

    def fake_rmtree(path, *args, **kwargs):
        if "onexc" in kwargs:
            if mode == "old":
                used.append("onexc-rejected")
                raise TypeError("rmtree() got an unexpected keyword argument 'onexc'")
            used.append("onexc")
        elif "onerror" in kwargs or len(args) >= 2:
            used.append("onerror")
        else:
            used.append("none")
        return real(path, *args, **kwargs)

    shutil.rmtree = fake_rmtree
    sys.path.insert(0, scripts)
    made = []

    def leaves_read_only_file(tmp):
        p = tmp / "읽기전용.txt"
        p.write_text("x", encoding="utf-8")
        os.chmod(p, stat.S_IREAD)
        made.append(str(tmp.parent))

    result = {"mode": mode, "python": list(sys.version_info[:3]), "used": used}
    try:
        import intake_common

        result["code"] = intake_common.run_checks([leaves_read_only_file])
    except BaseException as e:  # noqa: BLE001
        result["error"] = f"{type(e).__name__}: {e}"
    result["base"] = made[0] if made else None
    result["base_left"] = bool(made) and os.path.exists(made[0])
    if result["base_left"]:  # 검사가 남긴 폴더를 지운다(읽기 전용 속성을 풀고)
        def unlock(func, p, _exc):
            os.chmod(p, stat.S_IWRITE)
            func(p)
        real(made[0], onexc=unlock) if sys.version_info >= (3, 12) else real(made[0], onerror=unlock)
    write(out, result)


def cmd_parse(sandbox, out, argv):
    import argparse

    sys.path.insert(0, os.path.dirname(os.path.abspath(sandbox)))
    import importlib.util

    spec = importlib.util.spec_from_file_location("sandbox_under_test", sandbox)
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)

    class Parsed(Exception):
        pass

    real = argparse.ArgumentParser.parse_args
    seen = {}

    def parse_only(self, args=None, namespace=None):
        ns = real(self, args, namespace)
        seen.update({k: v for k, v in vars(ns).items() if isinstance(v, (str, int, bool, type(None), list))})
        raise Parsed()

    argparse.ArgumentParser.parse_args = parse_only
    result = {"argv": argv}
    import contextlib
    import io

    err = io.StringIO()
    try:
        with contextlib.redirect_stderr(err):
            mod.main(argv)
        result["parsed"] = False
        result["note"] = "인자 해석 전에 끝남"
    except Parsed:
        result["parsed"] = True
        result["args"] = seen
    except SystemExit as e:
        result["parsed"] = False
        result["exit"] = e.code
        result["stderr"] = err.getvalue()[-500:]
    write(out, result)


def cmd_analyzer(scripts, xlsx, out):
    fake_source_rules()
    sys.path.insert(0, scripts)
    result = {}
    try:
        import initial_load

        book = initial_load.open_book(xlsx)
        result["book"] = type(book).__name__
        result["sheets"] = list(getattr(book, "cells", {}) or {})
        mod = sys.modules.get("explain_cell")
        result["explain_cell"] = getattr(mod, "__file__", None)
    except BaseException as e:  # noqa: BLE001
        result["error"] = f"{type(e).__name__}: {e}"
    write(out, result)


def cmd_offline(script, args):
    fake_source_rules()
    script = os.path.abspath(script)
    sys.argv = [script, *args]
    sys.path.insert(0, os.path.dirname(script))
    runpy.run_path(script, run_name="__main__")


def cmd_imports(scripts, out):
    sys.path.insert(0, scripts)
    result = {"ok": [], "errors": {}}
    for name in ("review_run", "colmap", "initial_load", "query_link", "table_plan", "verify_calc", "store", "winus", "upload"):
        try:
            __import__(name)
            result["ok"].append(name)
        except BaseException as e:  # noqa: BLE001
            result["errors"][name] = f"{type(e).__name__}: {e}"
    write(out, result)


def load_manifest(script):
    """fetch_manifest.py 를 그 위치에서 모듈로 불러온다. 레지스트리에 쓰는 함수는 기록하고 오류로 바꾼다."""
    import importlib.util

    writes = []
    if sys.platform == "win32":
        import winreg

        def denied(name):
            def call(*a, **k):
                writes.append(name)
                raise OSError("kw-build 검사: 레지스트리 쓰기 차단")
            return call

        for name in ("SetValueEx", "SetValue", "DeleteValue", "DeleteKey", "CreateKey", "CreateKeyEx"):
            setattr(winreg, name, denied(name))
    script = os.path.abspath(script)
    spec = importlib.util.spec_from_file_location("fetch_manifest_under_test", script)
    mod = importlib.util.module_from_spec(spec)
    sys.modules[spec.name] = mod
    spec.loader.exec_module(mod)
    return mod, writes


def cmd_manifest_parse(script, out, argv):
    """fetch_manifest.parser() 에 인자를 넣어 해석만 한다(요청을 보내지 않는다)."""
    import contextlib
    import io

    result = {"argv": argv}
    err = io.StringIO()
    try:
        mod, _ = load_manifest(script)
        with contextlib.redirect_stderr(err):
            ns = mod.parser().parse_args(argv)
        result["parsed"] = True
        result["args"] = {k: v for k, v in vars(ns).items() if isinstance(v, (str, int, bool, type(None), list))}
    except SystemExit as e:
        result["parsed"] = False
        result["exit"] = e.code
        result["stderr"] = err.getvalue()[-500:]
    except BaseException as e:  # noqa: BLE001
        result["parsed"] = False
        result["error"] = f"{type(e).__name__}: {e}"
    write(out, result)


def cmd_manifest_selfcheck(script, out):
    """fetch_manifest.py 의 자체 점검(--selfcheck)을 그 위치에서 실행한다.

    실제 레지스트리(HKCU\\Environment)에 값을 만들었다 지우는 _selfcheck_registry 만 빼고 실행한다.
    나머지 점검은 스크립트의 _isolated() 가 설정 폴더·접근 키·브라우저를 임시 값으로 바꾸고 이 PC 안의 가짜 서버만 쓴다.
    """
    import faulthandler
    import traceback

    import gc
    import tempfile

    faulthandler.dump_traceback_later(180, exit=True)
    # 원본 _isolated() 는 임시 폴더를 rmtree(ignore_errors=True) 로 지우는데, Windows 에서는 아직 열린 sqlite 파일 때문에
    # manifest.db 가 남는다(원본 스크립트의 동작). 검사 임시 폴더를 어지럽히지 않게 이 실행만의 폴더를 쓰고 끝에 지운다.
    own = tempfile.mkdtemp(prefix="manifest-selfcheck-")
    tempfile.tempdir = own
    result = {}
    try:
        mod, writes = load_manifest(script)
        result["gateway_file"] = getattr(sys.modules.get("gateway"), "__file__", None)
        from pathlib import Path

        docs = {k: str(v) for k, v in vars(mod).items() if isinstance(v, Path) and v.suffix == ".md"}
        result["docs"] = {k: {"path": v, "is_file": os.path.isfile(v)} for k, v in docs.items()}
        skipped = []
        mod._selfcheck_registry = lambda: skipped.append("_selfcheck_registry")
        mod._selfcheck()
        result["ok"] = True
        result["skipped"] = skipped
        result["registry_writes"] = writes
    except BaseException as e:  # noqa: BLE001
        result["ok"] = False
        result["error"] = f"{type(e).__name__}: {e}"
        result["trace"] = traceback.format_exc()[-1500:]
    tempfile.tempdir = None
    gc.collect()
    result["left_by_selfcheck"] = sorted(os.path.relpath(os.path.join(r, f), own) for r, _, fs in os.walk(own) for f in fs)
    shutil.rmtree(own, ignore_errors=True)
    write(out, result)


if __name__ == "__main__":
    cmd, *rest = sys.argv[1:]
    if cmd == "xlsx":
        cmd_xlsx(rest[0])
    elif cmd == "rmtree":
        cmd_rmtree(rest[0], rest[1], rest[2])
    elif cmd == "parse":
        cmd_parse(rest[0], rest[1], rest[2:])
    elif cmd == "analyzer":
        cmd_analyzer(rest[0], rest[1], rest[2])
    elif cmd == "offline":
        cmd_offline(rest[0], rest[1:])
    elif cmd == "imports":
        cmd_imports(rest[0], rest[1])
    elif cmd == "manifest-parse":
        cmd_manifest_parse(rest[0], rest[1], rest[2:])
    elif cmd == "manifest-selfcheck":
        cmd_manifest_selfcheck(rest[0], rest[1])
    else:
        raise SystemExit(f"모르는 명령: {cmd}")
