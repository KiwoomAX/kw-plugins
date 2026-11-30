"""엑셀 COM 확인(excel_com_check.ps1)이 부르는 가짜 DBGateway. 원본에 닿지 않고, 받은 요청을 한 줄씩 기록한다.

실행: python fake_dbgateway.py <포트> <요청 기록 파일>
"""

import json
import re
import sys
from datetime import date, timedelta
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

FAKE_KEY = "kwam_fakefakefakefakefakefakefakefakefakefakefake"


def weekdays(from_dt: str, to_dt: str) -> list[str]:
    """from_dt 부터 to_dt 까지의 평일(yyyymmdd)."""
    day = date(int(from_dt[:4]), int(from_dt[4:6]), int(from_dt[6:]))
    end = date(int(to_dt[:4]), int(to_dt[4:6]), int(to_dt[6:]))
    out = []
    while day <= end:
        if day.weekday() < 5:
            out.append(day.strftime("%Y%m%d"))
        day += timedelta(days=1)
    return out


def answer(query_id: int, args: dict) -> tuple[int, dict]:
    """쿼리 id 별 정해진 답. 7 기준일 · 5 기준일을 인자로 받는 잇기 · 450 시계열 · 451 펀드 정보 · 999 거절."""
    if query_id == 7:
        return 200, {"columns": ["기준일"], "rows": [{"기준일": "20261126"}]}
    if query_id == 5:
        return 200, {"columns": ["받은기준일"], "rows": [{"받은기준일": args.get("d0")}]}
    if query_id == 450:
        rows = [{"일자": d, "펀드코드": f, "종가": 100.5} for d in weekdays(args["from_dt"], args["to_dt"]) for f in args["fund_code"]]
        return 200, {"columns": ["일자", "펀드코드", "종가"], "rows": rows}
    if query_id == 451:
        return 200, {"columns": ["펀드코드", "펀드명"], "rows": [{"펀드코드": "0101", "펀드명": "가"}, {"펀드코드": "0102", "펀드명": "나"}]}
    if query_id == 999:
        return 400, {"kind": "범위 초과 거절", "code": "period_too_long", "detail": "기간 최대 31일 초과. 31일 이하로 나눠 질의"}
    return 400, {"kind": "범위 초과 거절", "code": "unknown_query", "detail": f"쿼리 {query_id} 없음"}


class Handler(BaseHTTPRequestHandler):
    log_path: Path

    def do_POST(self) -> None:
        match = re.fullmatch(r"/winus/query/(\d+)", self.path)
        body = json.loads(self.rfile.read(int(self.headers.get("Content-Length", 0))) or b"{}")
        with self.log_path.open("a", encoding="utf-8") as f:
            f.write(json.dumps({"path": self.path, "content_type": self.headers.get("Content-Type"),
                                "key_ok": self.headers.get("Authorization") == f"Bearer {FAKE_KEY}", "body": body},
                               ensure_ascii=False) + "\n")
        if not match:
            status, payload = 404, {"detail": "Not Found"}
        elif self.headers.get("Authorization") != f"Bearer {FAKE_KEY}":
            status, payload = 401, {"kind": "신원 거절", "code": "unidentified", "detail": "접근 키 확인 실패"}
        else:
            status, payload = answer(int(match.group(1)), body.get("args", {}))
            if status == 200:
                payload = {"query_id": int(match.group(1)), "query_name": "가짜", **payload, "truncated": False,
                           "cached": False, "source": {}}
        data = json.dumps(payload, ensure_ascii=False).encode("utf-8")
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def log_message(self, format: str, *args: object) -> None:
        """요청마다 표준 오류에 쓰지 않는다. 요청은 기록 파일에 남는다."""


if __name__ == "__main__":
    Handler.log_path = Path(sys.argv[2])
    ThreadingHTTPServer(("127.0.0.1", int(sys.argv[1])), Handler).serve_forever()
