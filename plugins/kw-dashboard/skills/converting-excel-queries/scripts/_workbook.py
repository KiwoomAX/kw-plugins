"""엑셀 파일(.xlsx · .xlsm)의 칸 · 수식 · 표 · 이름 정의를 읽는다. 큰 파일도 한 번만 읽도록 XML 을 바로 읽는다."""
import posixpath
import re
import zipfile
import xml.etree.ElementTree as ET
from typing import NamedTuple

M = "{http://schemas.openxmlformats.org/spreadsheetml/2006/main}"
R = "{http://schemas.openxmlformats.org/officeDocument/2006/relationships}"
RANGE = re.compile(r"^\$?([A-Z]{1,3})?\$?(\d+)?(?::\$?([A-Z]{1,3})?\$?(\d+)?)?$", re.I)
MAX_ROW, MAX_COL = 1048576, 16384


class Cell(NamedTuple):
    col: int
    row: int
    formula: str | None   # '=' 로 시작한다
    value: object         # 저장된 값. 글자 · 숫자 · 참거짓 · None. 날짜는 엑셀이 저장한 숫자 그대로다
    error: bool


def col_number(letters):
    n = 0
    for ch in letters.upper():
        n = n * 26 + ord(ch) - 64
    return n


def col_letters(n):
    out = ""
    while n:
        n, r = divmod(n - 1, 26)
        out = chr(65 + r) + out
    return out


def bounds(ref):
    """'$A$1:B5', 'A:B', '3:7', 'C1' 을 (첫 열, 첫 행, 끝 열, 끝 행)으로. 범위가 아니면 None."""
    m = RANGE.match(ref.strip())
    if not m or not any(m.groups()):
        return None
    c1, r1, c2, r2 = m.groups()
    if ":" not in ref:
        if not (c1 and r1):
            return None
        c2, r2 = c1, r1
    return (col_number(c1) if c1 else 1, int(r1) if r1 else 1,
            col_number(c2) if c2 else MAX_COL, int(r2) if r2 else MAX_ROW)


def split_sheet(ref):
    """\"'시트 1'!A1\" 을 (시트, A1)로. 시트가 없으면 (None, ref)."""
    if "!" not in ref:
        return None, ref
    sheet, cells = ref.rsplit("!", 1)
    return sheet.strip("'").replace("''", "'"), cells


def local(tag):
    return tag.rsplit("}", 1)[-1]


class Workbook:
    def __init__(self, path):
        self.z = zipfile.ZipFile(path)
        self.parts = set(self.z.namelist())
        wb, rels = self.xml("xl/workbook.xml"), self.rels("xl/workbook.xml")
        self.sheets = [(s.get("name"), rels[s.get(R + "id")]) for s in wb.find(M + "sheets")]
        self.names = [(n.get("name"), n.get("localSheetId"), n.text or "") for n in wb.iter(M + "definedName")]
        self._strings = None

    def close(self):
        self.z.close()

    def xml(self, part):
        return ET.fromstring(self.z.read(part))

    def rels(self, part):
        d, f = posixpath.split(part)
        rel = f"{d}/_rels/{f}.rels"
        if rel not in self.parts:
            return {}
        out = {}
        for e in self.xml(rel):
            target = e.get("Target", "")
            if e.get("TargetMode") != "External":
                target = target.lstrip("/") if target.startswith("/") else posixpath.normpath(posixpath.join(d, target))
            out[e.get("Id")] = target
        return out

    def strings(self):
        if self._strings is None:
            self._strings = []
            if "xl/sharedStrings.xml" in self.parts:
                for si in self.xml("xl/sharedStrings.xml"):
                    # 한자 읽기(rPh) 안의 글자는 칸에 보이는 값이 아니다
                    runs = [si.find(M + "t")] + [r.find(M + "t") for r in si.findall(M + "r")]
                    self._strings.append("".join(t.text or "" for t in runs if t is not None))
        return self._strings

    def cells(self, part, rules=None):
        """시트의 칸을 차례로 낸다. rules 에 목록을 넘기면 유효성 검사와 조건부 서식의 (위치, 수식)을 넣는다."""
        strings, shared, row, col = self.strings(), {}, 0, 0
        sqref, pending = "", []
        with self.z.open(part) as stream:
            for event, e in ET.iterparse(stream, events=("start", "end")):
                tag = local(e.tag)
                if event == "start":
                    if tag == "row":
                        row, col = int(e.get("r") or row + 1), 0
                    elif e.get("sqref"):
                        sqref = e.get("sqref")
                    continue
                if tag == "c":
                    ref = e.get("r")
                    col = bounds(ref)[0] if ref else col + 1
                    cell = self._cell(e, col, row, strings, shared)
                    if cell:
                        yield cell
                elif tag == "row":
                    e.clear()
                elif rules is not None and tag in ("formula", "formula1", "formula2") and e.text:
                    rules.append((sqref, "=" + e.text))
                elif rules is not None and tag == "f" and e.tag != M + "f" and e.text:
                    pending.append("=" + e.text)          # 새 형식(x14)은 위치가 수식보다 뒤에 온다
                elif rules is not None and tag == "sqref" and e.text:
                    rules += [(e.text, f) for f in pending]
                    pending = []

    @staticmethod
    def _cell(e, col, row, strings, shared):
        kind, f, v = e.get("t"), e.find(M + "f"), e.find(M + "v")
        formula = None
        if f is not None:
            formula = "=" + f.text if f.text else None
            if f.get("t") == "shared":
                if formula:
                    shared[f.get("si")] = (formula, f"{col_letters(col)}{row}")
                elif f.get("si") in shared:
                    formula = _moved(*shared[f.get("si")], f"{col_letters(col)}{row}")
        text = v.text if v is not None else None
        if kind == "inlineStr":
            text = "".join(t.text or "" for t in e.iter(M + "t"))
        if text is None:
            return Cell(col, row, formula, None, False) if formula else None
        if kind == "s":
            value = strings[int(text)]
        elif kind == "b":
            value = text == "1"
        elif kind in ("str", "e", "inlineStr", "d"):
            value = text
        else:
            value = float(text)
        return Cell(col, row, formula, value, kind == "e")


def _moved(formula, origin, dest):
    """공유 수식은 첫 칸에만 글자가 있다. 나머지 칸은 위치만큼 옮긴 수식을 만든다."""
    from openpyxl.formula.translate import Translator
    return Translator(formula, origin=origin).translate_formula(dest)
