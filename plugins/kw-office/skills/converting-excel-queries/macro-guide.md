# 엑셀별 매크로 작성

조회 매크로는 엑셀마다 새로 쓴다. DBGateway 요청과 응답 읽기, 시트에 값 넣기는 공통 코드(`assets/DBGatewayCommon.bas`)가 맡고, `convert.ps1`이 전환본에 함께 넣는다. 공통 코드는 고치지 않고 아래 함수만 사용한다.

| 함수 | 하는 일 |
|---|---|
| `DBGatewayRows(조회 id, 인자, 열 이름, 열 지정)` | 쿼리를 호출해 (행, 열) 배열로 돌려준다. 0행이면 `Empty`다. `열 지정`은 테이블 쿼리일 때만 `True`다 |
| `DBGatewayRowsByList(조회 id, 나머지 인자, 목록 인자 이름, "값1,값2", 열 이름, 열 지정, 정렬)` | 목록 인자의 값이 그 쿼리의 한도보다 많으면 나눠 호출하고 결과를 이어 붙인다. 겹치는 값은 뺀다. `정렬`이 `True`면 값을 글자 순으로 정렬한 뒤 나눈다 |
| `DBGatewayRowsByPeriod(조회 id, 나머지 인자, 시작일 인자 이름, 종료일 인자 이름, 시작일, 종료일, 열 이름, 열 지정, 최근부터)` | 기간이 그 쿼리의 한도보다 길면 겹치지 않게 나눠 호출하고 결과를 날짜 순서대로 이어 붙인다. `최근부터`가 `True`면 최근 기간부터 호출한다 |
| `DBGatewayArg(이름, 값)` | 값 하나를 받는 인자 |
| `DBGatewayListArg(이름, "값1,값2")` | 목록을 받는 인자 |
| `DBGatewayDate(날짜)` | 날짜를 `20300102` 형식의 글자로 바꾼다 |
| `DBGatewayStart` | 버튼과 자동 조회가 실행하는 매크로에서 맨 처음 호출한다 |
| `DBGatewayCheckTable 표, "열1,열2", 행 수, [남길 행 수]` | 표에 값을 넣을 수 있는지 확인만 한다. 넣을 수 없으면 오류로 멈춘다 |
| `DBGatewayWriteTable 표, 배열, "열1,열2", "글자 열", [남길 행 수]` | 표의 행 수를 맞추고 값을 넣는다. 나머지 수식 열과 요약 행도 맞춘다. `남길 행 수`를 적으면 위쪽 그 행은 두고 아래에 이어 쌓는다 |
| `DBGatewayCheckRange 첫 칸, 행 수, 열 수, 이전 행 수` | 표 없이 시트에 바로 넣을 수 있는지 확인만 한다 |
| `DBGatewayWriteRange 첫 칸, 배열, "글자 열 번호", 이전 행 수` | 표 없이 시트에 바로 값을 넣는다. 결과가 줄면 남는 행을 비운다 |
| `DBGatewayFillFormula 첫 칸, 행 수, 이전 행 수` | 표 옆의 수식 열을 첫 칸의 수식으로 새 행까지 채운다 |
| `DBGatewayDoneText(문구)`, `DBGatewayFailText(오류)` | 완료 문구와 실패 문구. 풀어 둔 필터나 이미 바뀐 표를 함께 알린다 |

요청이 실패하거나 응답에 요청한 열이 없으면 공통 코드가 오류로 멈춘다. 다시 요청하는 코드를 만들지 않는다.

값을 넣는 함수는 필터를 풀고 넣은 뒤 다시 걸고, 넣은 값을 다시 읽어 받은 자료와 비교한다. 다르면 오류로 멈춘다.

## 지킬 조건

- **받은 뒤에 바꾼다.** 필요한 조회를 모두 마치고 행 수까지 확인한 뒤에 시트를 바꾼다. 중간에 실패하면 이전 값이 그대로 남는다.
- **결과는 공통 함수로만 넣는다.** 결과 범위에 `Value`, `Value2`, `Formula`로 직접 넣거나 `Copy`로 붙여 넣지 않는다. 필터가 걸린 시트에서는 엑셀이 숨은 행을 건너뛰고 보이는 행에만 넣는데, 오류가 나지 않아 틀린 값이 정상처럼 보인다. 공통 함수로 넣을 수 없는 구조면 전환을 멈추고 사용자에게 구조를 알린다.
- **모두 확인한 뒤에 넣는다.** 표가 여러 개면 `DBGatewayCheckTable`이나 `DBGatewayCheckRange`로 모두 확인한 뒤에 첫 표를 바꾼다. 시트 보호나 표 아래의 다른 값 때문에 멈춰도 새 값과 이전 값이 섞이지 않는다.
- **받는 열만 바꾼다.** `inspect_usage.py` 결과에서 `filled_by_query`가 `true`인 열에만 값을 넣는다. 표 안의 수식 열은 `DBGatewayWriteTable`이 채운다. 표 옆의 수식 열(`formulas_beside`)은 `DBGatewayFillFormula`로 채우되, 다른 엑셀 파일을 읽는 수식(`other_file`)은 채우지 않고 위치를 알린다.
- **값 형식을 맞춘다.** 원본의 첫 행(`first_row`)에서 날짜와 코드가 글자(`"20300102"`)면 글자로, 숫자면 숫자로 넣는다. 글자 열을 함수에 알리지 않으면 엑셀이 숫자로 바꾸므로 오류로 멈춘다. 응답의 날짜가 글자인데 원본이 엑셀 날짜면 매크로가 숫자로 바꿔서 넣는다.
- **SQL의 조건을 빠뜨리지 않는다.** 등록 쿼리에 없는 제외 조건, 고정된 코드 목록, 정렬 순서는 매크로에서 처리한다. 코드 목록은 나중에 사용자가 추가할 수 있게 파일 첫머리의 상수로 둔다.
- **요청 한도를 지킨다.** 목록 인자의 값 개수와 기간의 한도는 쿼리마다 다르고 한 번에 5만 행까지 받는다. 열이 많으면 5만 행 이하여도 결과가 너무 커서 거절될 수 있다. 사용자가 고르는 코드 목록이나 기간이 한도를 넘을 수 있으면 `DBGatewayRowsByList`와 `DBGatewayRowsByPeriod`로 받는다. 두 함수가 DBGateway에서 그 쿼리의 한도를 읽어 나누므로 매크로에 한도 숫자를 적지 않는다. 버튼 한 번에 쿼리 하나를 50회 넘게 호출하지 않는다. 두 함수는 넘으면 보내기 전에 멈춘다. 나눠 받기는 가끔 한도를 조금 넘는 경우를 위한 것이다. 평소 쓰는 조건에서 여러 번 나눠야 받을 수 있으면 매크로를 쓰기 전에 사용자에게 알리고, searching-winus 스킬의 `over-limit.md`대로 AX팀에 한도 확장이나 쿼리 등록을 요청할지 묻는다. 시계열 데이터는 사용자가 전체 기간을 고르지 않았으면 나눠 받기로 전체 기간을 다시 받지 않고, 이어 쌓는 방법을 쓴다.
- **조건을 먼저 확인한다.** 빈칸, 없는 날짜, 시작일이 종료일보다 늦은 조건은 요청하기 전에 멈춘다.
- **이름이 겹치지 않게 한다.** VBA는 대소문자를 구분하지 않아 `toDate` 변수와 `ToDate` 함수는 같은 이름이다. 원본 모듈의 `Public` 변수는 VBA 함수보다 먼저 쓰이므로, 원본 모듈에 `Public Year` 같은 선언이 있으면 그 함수를 `VBA.Year`처럼 호출한다.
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
    DBGatewayStart
    Application.ScreenUpdating = False
    Application.EnableEvents = False
    Application.Calculation = xlCalculationManual
    message = LoadFruit()
Finish:
    If Err.Number <> 0 Then message = DBGatewayFailText(Err.Description)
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
    data = SortedRows(data, 1, 2)
    ' 표가 여러 개면 모두 받은 뒤 표마다 DBGatewayCheckTable 을 먼저 호출하고, 그다음 차례로 넣는다.
    DBGatewayWriteTable ThisWorkbook.Worksheets("결과").ListObjects("표_과일"), data, TABLE_COLUMNS, TEXT_COLUMNS
    LoadFruit = DBGatewayDoneText("과일 매출 조회 완료: " & UBound(data, 1) & "행 (" & dt & ")")
End Function

' 20300102 형식의 글자나 숫자를 확인해 글자로 돌려준다.
Private Function ReadDate(ByVal v As Variant, ByVal label As String) As String
    Dim s As String
    If Not IsError(v) Then s = Trim(CStr(v))
    If Not s Like "########" Then Err.Raise 1001, , label & "을 20300102 형식으로 입력해 주세요."
    If DBGatewayDate(DateSerial(CInt(Left(s, 4)), CInt(Mid(s, 5, 2)), CInt(Right(s, 2)))) <> s Then Err.Raise 1001, , label & "에 없는 날짜가 있습니다: " & s
    ReadDate = s
End Function

' 두 열의 값 순으로 정렬한 배열. 글자 순으로 비교하므로 자릿수가 다른 숫자 열에는 쓰지 않는다.
Private Function SortedRows(ByRef data As Variant, ByVal firstCol As Long, ByVal secondCol As Long) As Variant
    Dim keys As Variant, idx As Variant, out As Variant
    Dim total As Long, gap As Long, i As Long, j As Long, t As Long, c As Long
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
    ReDim out(1 To total, 1 To UBound(data, 2))
    For i = 1 To total
        For c = 1 To UBound(data, 2)
            out(i, c) = data(idx(i), c)
        Next
    Next
    SortedRows = out
End Function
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
| 한 조회의 결과로 다음 조회의 조건이 정해진다 | 앞 결과를 넣고 조건 칸을 계산한 뒤 다음 조회를 한다. 다음 조회가 실패하면 앞 결과만 바뀐 상태가 된다. 어느 표가 바뀌었는지는 `DBGatewayFailText`가 알린다 |
| 피벗이 결과를 사용한다 | 값을 넣고 계산한 뒤 그 피벗의 `PivotCache.Refresh`를 실행한다 |
| 표가 없이 시트에 바로 받는다 | `DBGatewayWriteRange`로 넣는다. 값 열 사이에 수식 열이 있으면 이어진 값 열끼리 배열을 나눠 여러 번 호출한다 |
| 결과 시트에 필터가 걸려 있다 | 공통 함수가 풀었다가 다시 건다. 색 필터, 상위 10개 필터, 날짜 묶음 필터, 고급 필터는 다시 걸 수 없어 풀어 두고 완료 문구로 알린다 |
| 여러 행에 이어 쌓는다 | 표의 마지막 날짜 다음 날(겹쳐 받기로 정했으면 그 일수만큼 앞 날짜)부터 기준일까지만 받는다. `DBGatewayWriteTable`의 `남길 행 수`에 새로 받는 첫 날짜보다 앞선 행 수를 적으면 겹친 행은 바뀌고 새 행은 아래에 추가된다. 표가 날짜 오름차순일 때만 쓴다 |
| 결과를 다른 시트의 정해진 행 수만큼 읽는다 | 결과가 그 행 수를 넘으면 빠진 행 수를 완료 문구에 적는다 |
| 코드 목록이 시트 칸에 있어 사용자가 늘릴 수 있다 | `DBGatewayRowsByList`로 받는다. 등록 SQL의 `ORDER BY`가 그 목록의 열로 시작하면 `정렬`을 `True`로 해야 이어 붙인 결과가 한 번에 받은 결과와 같은 순서가 된다. 다른 열로 먼저 정렬하면 받은 뒤 매크로가 원본 SQL의 순서로 정렬한다 |
| 사용자가 긴 기간을 고를 수 있다 | `DBGatewayRowsByPeriod`로 받는다. 등록 SQL이 날짜 내림차순이면 `최근부터`를 `True`로 한다. 날짜보다 다른 열로 먼저 정렬하면 받은 뒤 매크로가 정렬한다 |

코드 목록을 나눠 받는 예는 다음과 같다. 펀드 목록 칸의 값이 몇 개든 한 번에 받은 것처럼 이어 붙인다.

```vba
' 등록 SQL 이 펀드코드, 셀분류코드 순으로 정렬하므로 펀드코드를 정렬한 뒤 나눈다.
data = DBGatewayRowsByList(QUERY_ID, DBGatewayArg("dt", dt), "fund_ids", ThisWorkbook.Worksheets("조건").Range("B2").Value2, REPLY_COLUMNS, False, True)
```
