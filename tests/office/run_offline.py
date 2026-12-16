"""엑셀 스킬 스크립트를 사내 공용 폴더에 접속하지 않고 실행한다.

  python run_offline.py <대응표 JSON> <스크립트.py> [스크립트 인자...]

두 엑셀 스킬은 실행할 때마다 사내 공용 폴더의 출처 대응표(source_rules.json)를 읽는다.
검사는 공용 폴더에 접속하지 않으려고, 같은 이름의 대체 모듈(source_rules)을 먼저 등록해 두고
검사 폴더의 대응표 JSON 을 읽게 한다. 스크립트 자체는 명령줄에서 실행할 때와 같이 실행된다.
대체 모듈은 파이썬 경로를 고치지 않으므로, 설명기가 쿼리 분리 스킬 폴더를 찾는 상대 경로는 그대로 확인된다.
"""
import json
import pathlib
import runpy
import sys
import types

KEYS = ("servers", "schemas", "links", "paths")


def main() -> None:
    rules_path, script, *args = sys.argv[1:]
    data = json.loads(pathlib.Path(rules_path).read_text(encoding="utf-8"))

    def load_rules(path=rules_path):
        return {k: {str(n).upper(): str(v).upper() for n, v in data.get(k, {}).items()} for k in KEYS}, "읽음"

    fake = types.ModuleType("source_rules")
    fake.RULES_PATH = rules_path
    fake.KEYS = KEYS
    fake.load_rules = load_rules
    sys.modules["source_rules"] = fake

    script = str(pathlib.Path(script).resolve())
    sys.argv = [script, *args]
    sys.path.insert(0, str(pathlib.Path(script).parent))
    runpy.run_path(script, run_name="__main__")


if __name__ == "__main__":
    main()
