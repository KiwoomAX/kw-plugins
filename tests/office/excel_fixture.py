"""엑셀 스킬 검사에 쓰는 입력 엑셀을 임시 폴더에 만들고, 결과 엑셀을 읽어 JSON 으로 보인다.

  python excel_fixture.py make <폴더>        book.xlsx(수식) 와 conn.xlsx(외부 연결) 를 만든다
  python excel_fixture.py rows <index.xlsx>  2행부터 모든 행을 JSON 목록으로 출력한다

엑셀 파일은 저장소에 넣지 않는다. 검사가 실행될 때마다 openpyxl 로 새로 만든다.
openpyxl 은 연결 정보를 쓰지 못해서, 저장한 파일에 connections.xml 과 외부 통합문서 링크를 덧붙인다.
"""
import json
import pathlib
import sys
import zipfile

import openpyxl

# 출처 분류가 WINUS 로 정해지려면 접속 대상(TESTSRV)이 검사용 출처 대응표에 있어야 한다(rules.json).
SECRET = "tiger9secret"
CONNECTIONS = (
    '<connections xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">'
    '<connection id="1" name="testsrv_Query" type="1" refreshOnLoad="1">'
    f'<dbPr connection="DSN=x;DBQ=TESTSRV;UID=scott;PWD={SECRET};" command="select a from SCHEMA_A.T"/>'
    '</connection></connections>'
)
EXTERNAL_LINK = "<externalLink><externalBook/></externalLink>"
EXTERNAL_RELS = '<Relationships><Relationship Target="file:///C:/other/source.xlsx"/></Relationships>'


def _add_parts(path: pathlib.Path) -> None:
    with zipfile.ZipFile(path, "a") as z:
        z.writestr("xl/connections.xml", CONNECTIONS)
        z.writestr("xl/externalLinks/externalLink1.xml", EXTERNAL_LINK)
        z.writestr("xl/externalLinks/_rels/externalLink1.xml.rels", EXTERNAL_RELS)


def make(folder: pathlib.Path) -> None:
    folder.mkdir(parents=True, exist_ok=True)
    wb = openpyxl.Workbook()
    ws = wb.active
    ws.title = "원천"
    ws["A1"] = "금액"
    for i, v in enumerate([10, 20, 30], 2):
        ws.cell(i, 1, v)
    r = wb.create_sheet("결과")
    r["A1"], r["B1"] = "합계", "두배"
    r["A2"], r["B2"] = "=SUM(원천!A2:A4)", "=A2*2"
    wb.save(folder / "book.xlsx")
    _add_parts(folder / "book.xlsx")

    wb = openpyxl.Workbook()
    wb.active["A1"] = "값"
    wb.save(folder / "conn.xlsx")
    _add_parts(folder / "conn.xlsx")

    # 수식이 하나도 없는 엑셀(설명기의 「계산 규칙 없음」 확인용)
    wb = openpyxl.Workbook()
    wb.active["A1"] = 1
    wb.save(folder / "plain.xlsx")


def rows(path: pathlib.Path) -> None:
    ws = openpyxl.load_workbook(path).active
    data = [["" if v is None else str(v) for v in row] for row in ws.iter_rows(min_row=2, values_only=True)]
    sys.stdout.reconfigure(encoding="utf-8")
    print(json.dumps(data, ensure_ascii=False))


if __name__ == "__main__":
    cmd, arg = sys.argv[1], pathlib.Path(sys.argv[2])
    {"make": make, "rows": rows}[cmd](arg)
