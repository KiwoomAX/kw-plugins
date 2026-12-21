# 엑셀별 매크로 작성

조회 매크로는 엑셀마다 새로 쓴다. DBGateway 요청과 응답 읽기는 공통 코드(`assets/DBGatewayCommon.bas`)가 맡고, `convert.ps1`이 전환본에 함께 넣는다. 공통 코드는 고치지 않고 아래 함수만 사용한다.

| 함수 | 하는 일 |
|---|---|
| `DBGatewayRows(조회 id, 인자, 열 이름, 열 지정)` | 쿼리를 호출해 (행, 열) 배열로 돌려준다. 0행이면 `Empty`다. `열 지정`은 테이블 쿼리일 때만 `True`다 |
| `DBGatewayRowsByList(조회 id, 나머지 인자, 목록 인자 이름, "값1,값2", 열 이름, 열 지정, 정렬)` | 목록 인자의 값이 그 쿼리의 한도보다 많으면 나눠 호출하고 결과를 이어 붙인다. 겹치는 값은 뺀다. `정렬`이 `True`면 값을 글자 순으로 정렬한 뒤 나눈다 |
| `DBGatewayRowsByPeriod(조회 id, 나머지 인자, 시작일 인자 이름, 종료일 인자 이름, 시작일, 종료일, 열 이름, 열 지정, 최근부터)` | 기간이 그 쿼리의 한도보다 길면 겹치지 않게 나눠 호출하고 결과를 날짜 순서대로 이어 붙인다. `최근부터`가 `True`면 최근 기간부터 부른다 |
| `DBGatewayArg(이름, 값)` | 값 하나를 받는 인자 |
| `DBGatewayListArg(이름, "값1,값2")` | 목록을 받는 인자 |
| `DBGatewayDate(날짜)` | 날짜를 `20300102` 형식의 글자로 바꾼다 |

요청이 실패하거나 응답에 요청한 열이 없으면 공통 코드가 오류로 멈춘다. 다시 요청하는 코드를 만들지 않는다.

## 지킬 조건

- **받은 뒤에 바꾼다.** 필요한 조회를 모두 마치고 행 수까지 확인한 뒤에 시트를 바꾼다. 중간에 실패하면 이전 값이 그대로 남는다.
- **받는 열만 바꾼다.** `inspect_usage.py` 결과에서 `filled_by_query`가 `true`인 열에만 값을 넣는다. 수식 열은 첫 행의 수식을 새 행까지 채운다. 표 옆의 수식 열(`formulas_beside`)도 새 행까지 채우되, 다른 엑셀 파일을 읽는 수식(`other_file`)은 채우지 않고 위치를 알린다.
- **값 형식을 맞춘다.** 원본의 첫 행(`first_row`)에서 날짜와 코드가 글자(`"20300102"`)면 글자로, 숫자면 숫자로 넣는다. 글자 열은 값을 넣기 전에 표시 형식을 `@`로 바꾼다. 바꾸지 않으면 엑셀이 숫자로 바꿔 `VLOOKUP`이 값을 찾지 못한다.
- **SQL의 조건을 빠뜨리지 않는다.** 등록 쿼리에 없는 제외 조건, 고정된 코드 목록, 정렬 순서는 매크로에서 처리한다. 코드 목록은 나중에 사용자가 추가할 수 있게 파일 첫머리의 상수로 둔다.
- **요청 한도를 지킨다.** 목록 인자의 값 개수와 기간의 한도는 쿼리마다 다르고 한 번에 3만 행까지 받는다. 사용자가 고르는 코드 목록이나 기간이 한도를 넘을 수 있으면 `DBGatewayRowsByList`와 `DBGatewayRowsByPeriod`로 받는다. 두 함수가 DBGateway에서 그 쿼리의 한도를 읽어 나누므로 매크로에 한도 숫자를 적지 않는다. 버튼 한 번에 쿼리 하나를 50회 넘게 호출하지 않는다. 두 함수는 넘으면 보내기 전에 멈춘다. 나눠 받기는 가끔 한도를 조금 넘는 경우를 위한 것이다. 평소 쓰는 조건에서 여러 번 나눠야 받을 수 있으면 매크로를 쓰기 전에 사용자에게 알리고, searching-winus 스킬의 `over-limit.md`대로 AX팀에 한도 확장이나 쿼리 등록을 요청할지 묻는다. 시계열 데이터는 사용자가 전체 기간을 고르지 않았으면 나눠 받기로 전체 기간을 다시 받지 않고, 이어 쌓는 방법을 쓴다.
- **조건을 먼저 확인한다.** 빈칸, 없는 날짜, 시작일이 종료일보다 늦은 조건은 요청하기 전에 멈춘다.
- **이름이 겹치지 않게 한다.** VBA는 대소문자를 구분하지 않아 `toDate` 변수와 `ToDate` 함수는 같은 이름이다. 원본 모듈의 `Public` 변수는 VBA 함수보다 먼저 쓰이므로, 원본 모듈에 `Public Year` 같은 선언이 있으면 그 함수를 `VBA.Year`처럼 부른다.
- **알림 창은 한 줄로 쓴다.** `If Application.Visible Then MsgBox ...` 형식만 쓴다. 시험할 때는 엑셀이 화면에 보이지 않아 창을 닫을 수 없다.
- **접근 키를 적지 않는다.** 키는 공통 코드가 환경 변수에서 읽는다.

## 예제

조건 시트 `B1`의 날짜로 매출을 받아 결과 시트의 표에 넣는 매크로다. 이름과 조회 id는 지어낸 것이다.

```vba
Option Explicit

' 과일 매출(등록 쿼리 12)을 받아 표_과일에 넣는다.
Private Const QUERY_ID As Long = 12
' 새 과일을 추가할 때는 여기에 코드를 넣는다.
Private Const FRUIT_CODES As String = "A01,B02"
' 응답의 열과, 값을 넣을 표의 열. 순서가 같아야 한다.
Private Const REPLY_COLUMNS As String = "SALE_DT,FRUIT_CD,AMT,SHOP"
Private Const TABLE_COLUMNS As String = "날짜,코드,금액,가게"
Private Const TEXT_COLUMNS As String = "날짜,코드,가게"

' 버튼과 자동 조회가 실행하는 매크로
Public Sub UpdateFruit()
    Dim oldCalc As Long
    Dim message As String
    oldCalc = Application.Calculation
    On Error GoTo Finish
    Application.ScreenUpdating = False
    Application.EnableEvents = False
    Application.Calculation = xlCalculationManual
    message = LoadFruit()
Finish:
    If Err.Number <> 0 Then message = "조회 실패: " & Err.Description & " 이전 값을 그대로 두었습니다."
    On Error Resume Next
    Application.Calculation = oldCalc
    Application.EnableEvents = True
    Application.ScreenUpdating = True
    Application.StatusBar = Replace(message, vbLf, " ")
    If Left(message, 5) = "조회 실패" Then
        If Application.Visible Then MsgBox message, vbExclamation, "과일 매출"
    End If
End Sub

Private Function LoadFruit() As String
    Dim dt As String
    Dim data As Variant
    dt = ReadDate(ThisWorkbook.Worksheets("조건").Range("B1").Value2, "조건 시트의 기준일(B1)")
    Application.StatusBar = "과일 매출 조회 중: " & dt
    data = DBGatewayRows(QUERY_ID, DBGatewayArg("base_dt", dt) & "," & DBGatewayListArg("codes", FRUIT_CODES), REPLY_COLUMNS, False)
    If IsEmpty(data) Then Err.Raise 1001, , dt & " 매출 자료가 없습니다."
    WriteTable ThisWorkbook.Worksheets("결과").ListObjects("표_과일"), data, SortedOrder(data, 1, 2)
    LoadFruit = "과일 매출 조회 완료: " & UBound(data, 1) & "행 (" & dt & ")"
End Function

' 20300102 형식의 글자나 숫자를 확인해 글자로 돌려준다.
Private Function ReadDate(ByVal v As Variant, ByVal label As String) As String
    Dim s As String
    If Not IsError(v) Then s = Trim(CStr(v))
    If Not s Like "########" Then Err.Raise 1001, , label & "을 20300102 형식으로 입력해 주세요."
    If DBGatewayDate(DateSerial(CInt(Left(s, 4)), CInt(Mid(s, 5, 2)), CInt(Right(s, 2)))) <> s Then Err.Raise 1001, , label & "에 없는 날짜가 있습니다: " & s
    ReadDate = s
End Function

' 두 열의 값 순으로 정렬한 행 번호. 글자 순으로 비교하므로 자릿수가 다른 숫자 열에는 쓰지 않는다.
Private Function SortedOrder(ByRef data As Variant, ByVal firstCol As Long, ByVal secondCol As Long) As Variant
    Dim keys As Variant, idx As Variant
    Dim total As Long, gap As Long, i As Long, j As Long, t As Long
    total = UBound(data, 1)
    ReDim keys(1 To total)
    ReDim idx(1 To total)
    For i = 1 To total
        keys(i) = data(i, firstCol) & "|" & data(i, secondCol)
        idx(i) = i
    Next
    gap = total \ 2
    Do While gap > 0
        For i = gap + 1 To total
            t = idx(i)
            j = i
            Do While j > gap
                If keys(idx(j - gap)) <= keys(t) Then Exit Do
                idx(j) = idx(j - gap)
                j = j - gap
            Loop
            idx(j) = t
        Next
        gap = gap \ 2
    Loop
    SortedOrder = idx
End Function

' 받는 열만 바꾸고 수식 열은 새 행까지 채운다. 시트의 행을 삽입하거나 삭제하지 않는다.
Private Sub WriteTable(ByVal tbl As ListObject, ByRef data As Variant, ByVal order As Variant)
    Dim names As Variant, out As Variant
    Dim col As ListColumn
    Dim body As Range
    Dim total As Long, oldCount As Long, c As Long, r As Long
    names = Split(TABLE_COLUMNS, ",")
    total = UBound(data, 1)
    oldCount = tbl.ListRows.Count
    If total > oldCount Then
        If Application.WorksheetFunction.CountA(tbl.HeaderRowRange.Offset(oldCount + 1).Resize(total - oldCount)) > 0 Then Err.Raise 1001, , "표 아래에 다른 값이 있어 " & total & "행을 넣을 수 없습니다."
    End If
    If total <> oldCount Then
        tbl.Resize tbl.HeaderRowRange.Resize(total + 1)
        If total < oldCount Then tbl.HeaderRowRange.Offset(total + 1).Resize(oldCount - total).ClearContents
    End If
    For c = 0 To UBound(names)
        ReDim out(1 To total, 1 To 1)
        For r = 1 To total
            out(r, 1) = data(order(r), c + 1)
        Next
        Set body = tbl.ListColumns(names(c)).DataBodyRange
        If InStr("," & TEXT_COLUMNS & ",", "," & names(c) & ",") > 0 Then body.NumberFormat = "@"
        body.Value2 = out
    Next
    For Each col In tbl.ListColumns
        Set body = col.DataBodyRange
        If body.Cells(1, 1).HasFormula Then body.Formula = body.Cells(1, 1).Formula
    Next
End Sub
```

조건 칸을 바꾸면 자동으로 조회하게 하는 시트 코드는 다음과 같다.

```vba
Private Sub Worksheet_Change(ByVal Target As Range)
    If Intersect(Target, Me.Range("B1")) Is Nothing Then Exit Sub
    UpdateFruit
End Sub
```

## 예제와 다른 구조

| 구조 | 방법 |
|---|---|
| 조건 칸이 수식이다 | 수식 칸은 값이 바뀌어도 `Worksheet_Change`가 실행되지 않는다. 그 수식이 참조하는 칸 중 사용자가 입력하는 칸에 자동 조회를 넣고, 조회하기 전에 조건 칸을 `Calculate`로 계산한다 |
| 한 조회의 결과로 다음 조회의 조건이 정해진다 | 앞 결과를 넣고 조건 칸을 계산한 뒤 다음 조회를 한다. 다음 조회가 실패하면 앞 결과만 바뀐 상태가 되므로, 실패 문구에 어느 표가 바뀌었는지 적는다 |
| 피벗이 결과를 사용한다 | 값을 넣고 계산한 뒤 그 피벗의 `PivotCache.Refresh`를 실행한다 |
| 표가 없이 시트에 바로 받는다 | 결과 범위의 값 열에 같은 방법으로 넣고, 줄어든 행은 값만 비운다 |
| 여러 행에 이어 쌓는다 | 표의 마지막 날짜 다음 날(겹쳐 받기로 정했으면 그 일수만큼 앞 날짜)부터 기준일까지만 받는다. 겹친 행은 바꾸고 새 행은 아래에 추가한다 |
| 결과를 다른 시트의 정해진 행 수만큼 읽는다 | 결과가 그 행 수를 넘으면 빠진 행 수를 완료 문구에 적는다 |
| 코드 목록이 시트 칸에 있어 사용자가 늘릴 수 있다 | `DBGatewayRowsByList`로 받는다. 등록 SQL의 `ORDER BY`가 그 목록의 열로 시작하면 `정렬`을 `True`로 해야 이어 붙인 결과가 한 번에 받은 결과와 같은 순서가 된다. 다른 열로 먼저 정렬하면 받은 뒤 매크로가 원본 SQL의 순서로 정렬한다 |
| 사용자가 긴 기간을 고를 수 있다 | `DBGatewayRowsByPeriod`로 받는다. 등록 SQL이 날짜 내림차순이면 `최근부터`를 `True`로 한다. 날짜보다 다른 열로 먼저 정렬하면 받은 뒤 매크로가 정렬한다 |

코드 목록을 나눠 받는 예는 다음과 같다. 펀드 목록 칸의 값이 몇 개든 한 번에 받은 것처럼 이어 붙인다.

```vba
' 등록 SQL 이 펀드코드, 셀분류코드 순으로 정렬하므로 펀드코드를 정렬한 뒤 나눈다.
data = DBGatewayRowsByList(QUERY_ID, DBGatewayArg("dt", dt), "fund_ids", ThisWorkbook.Worksheets("조건").Range("B2").Value2, REPLY_COLUMNS, False, True)
```
