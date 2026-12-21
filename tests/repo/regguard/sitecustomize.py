"""tests/run_all.ps1 이 실행하는 검사의 파이썬 프로그램에서 레지스트리 쓰기를 차단하고 기록한다.

run_all 은 이 폴더를 PYTHONPATH 맨 앞에 두고, 기록 파일 경로를 KW_RUNALL_REGLOG 에 넣는다. 파이썬은 시작할 때 이 파일을
불러오므로(sitecustomize), 검사가 실행한 스크립트가 winreg 로 값을 만들거나 바꾸거나 지우려 하면 PermissionError 로 멈추고
기록 파일에 한 줄을 남긴다. 레지스트리 읽기는 그대로 둔다. 검사가 PYTHONPATH 를 바꿔 다른 sitecustomize 를 쓰면 이 파일은
불러와지지 않는다(그 검사는 run_all 이 실행 전후 HKCU\\Environment 값을 비교해 확인한다).
"""
import os
import sys

_LOG = os.environ.get("KW_RUNALL_REGLOG", "")

if _LOG and sys.platform == "win32":
    try:
        import winreg as _w

        # KEY_WRITE 는 읽기 권한과 겹치는 비트(READ_CONTROL)를 포함하므로 쓰지 않고, 값·하위 키를 만드는 비트만 본다.
        _WRITE_ACCESS = _w.KEY_SET_VALUE | _w.KEY_CREATE_SUB_KEY | getattr(_w, "KEY_CREATE_LINK", 0x20)

        def _record(what):
            try:
                with open(_LOG, "a", encoding="utf-8") as f:
                    f.write(f"{what}\t{' '.join(sys.argv)[:300]}\n")
            except OSError:
                pass

        def _deny(name):
            def blocked(*args, **kwargs):
                _record(name)
                raise PermissionError(f"run_all: 검사 중 레지스트리 쓰기 차단({name})")
            return blocked

        _open, _open_ex = _w.OpenKey, _w.OpenKeyEx

        def _guarded(real, name):
            def opener(key, sub_key, reserved=0, access=_w.KEY_READ):
                if access & _WRITE_ACCESS:
                    _record(f"{name}(쓰기 권한)")
                    raise PermissionError(f"run_all: 검사 중 레지스트리 쓰기 차단({name})")
                return real(key, sub_key, reserved, access)
            return opener

        _w.OpenKey = _guarded(_open, "OpenKey")
        _w.OpenKeyEx = _guarded(_open_ex, "OpenKeyEx")
        for _n in ("SetValue", "SetValueEx", "DeleteValue", "DeleteKey", "DeleteKeyEx", "CreateKey", "CreateKeyEx"):
            if hasattr(_w, _n):
                setattr(_w, _n, _deny(_n))
    except Exception:  # 이 파일의 오류가 검사 자체를 멈추게 하지 않는다
        pass
