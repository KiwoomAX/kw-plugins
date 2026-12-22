"""DBGateway 응답을 시험에 다시 쓰게 저장한다. DBGateway 에 요청하지 않는다.

convert.ps1 test -Replies <폴더> 로 시험하면 매크로가 요청 대신 이 폴더의 응답을 읽는다. 매크로가 만드는 요청 내용과
글자까지 같아야 하므로 --args 에는 매크로가 인자를 붙이는 순서대로 적는다.
응답에 업무 데이터가 들어 있으므로 작업 폴더에만 저장하고, 전환이 끝나면 함께 삭제한다.
"""
import argparse
import json
import re
import sys
from pathlib import Path


def as_text(value):
    """매크로는 인자 값을 모두 글자로 보낸다."""
    if isinstance(value, list):
        return [as_text(v) for v in value]
    if isinstance(value, bool) or value is None or isinstance(value, dict):
        raise SystemExit(f"인자 값은 글자, 숫자, 목록만 쓸 수 있음: {value!r}")
    return str(value)


def request_text(args, columns=None):
    """DBGatewayCommon.bas 의 DBGatewayRows 가 만드는 요청 내용과 같은 글자."""
    body = {"args": {k: as_text(v) for k, v in args.items()}}
    if columns:
        body["columns"] = columns
    text = json.dumps(body, separators=(",", ":"))
    return re.sub(r"\\u[0-9a-f]{4}", lambda m: "\\u" + m[0][2:].upper(), text)


def main(argv):
    ap = argparse.ArgumentParser(prog="save_reply.py")
    ap.add_argument("--id", required=True, type=int, help="조회 id")
    ap.add_argument("--args", required=True, help="요청한 args 를 JSON 으로 저장한 파일")
    ap.add_argument("--columns", help="테이블 쿼리에서 고른 열. 쉼표로 구분한다")
    ap.add_argument("--reply", required=True, help="DBGateway 응답 본문을 저장한 JSON 파일")
    ap.add_argument("--out", required=True, help="저장할 폴더")
    a = ap.parse_args(argv)
    sys.stdout.reconfigure(encoding="utf-8")
    args = json.loads(Path(a.args).read_text(encoding="utf-8-sig"))
    reply = json.loads(Path(a.reply).read_text(encoding="utf-8-sig"))
    if not isinstance(args, dict):
        raise SystemExit("--args 파일은 {이름: 값} 형식이어야 함")
    if not isinstance(reply, dict) or not isinstance(reply.get("rows"), list):
        raise SystemExit("응답에 rows 없음. 거절된 응답은 저장하지 않음")
    out = Path(a.out)
    out.mkdir(parents=True, exist_ok=True)
    body = request_text(args, a.columns.split(",") if a.columns else None)
    n = 1
    while (request := out / f"{a.id}-{n}.request.txt").exists() and request.read_text(encoding="utf-8") != body:
        n += 1
    (out / f"{a.id}-{n}.reply.json").write_text(json.dumps(reply, ensure_ascii=False), encoding="utf-8")
    request.write_text(body, encoding="utf-8")
    print(f"저장: {request.name} {len(reply['rows'])}행")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
