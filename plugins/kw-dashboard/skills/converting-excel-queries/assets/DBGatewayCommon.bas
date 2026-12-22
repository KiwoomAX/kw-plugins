Attribute VB_Name = "DBGatewayCommon"
Option Explicit

' DBGateway 등록 쿼리를 호출해 응답을 배열로 바꾸고, 그 배열을 시트에 넣는 공통 코드다. 어느 엑셀에서나 같으므로 고치지 않는다.
' 엑셀마다 다른 코드(조건 칸 읽기, 값 가공, 정렬, 어느 표의 어느 열에 넣을지)는 별도 모듈에 쓰고 아래 함수만 호출한다.
'   DBGatewayRows          쿼리 하나를 호출해 (행, 열) 배열로 돌려준다. 0행이면 Empty 다.
'   DBGatewayRowsByList    목록 인자의 값이 한도를 넘으면 나눠 호출하고 결과를 이어 붙인다
'   DBGatewayRowsByPeriod  기간이 한도를 넘으면 나눠 호출하고 결과를 날짜 순서대로 이어 붙인다
'   DBGatewayArg           값 하나를 받는 인자
'   DBGatewayListArg       목록을 받는 인자. 값은 쉼표로 구분한다
'   DBGatewayDate          날짜를 20260131 형식의 글자로 바꾼다
'   DBGatewayStart         버튼과 자동 조회 매크로가 맨 처음 부른다. 바뀐 표의 기록을 비운다
'   DBGatewayCheckTable    표에 값을 넣을 수 있는지 확인만 한다. 표가 여러 개면 모두 확인한 뒤에 넣는다
'   DBGatewayWriteTable    엑셀 표에 값을 넣고, 다시 읽어 받은 값과 같은지 확인한다
'   DBGatewayCheckRange    표 없이 시트에 바로 넣을 수 있는지 확인만 한다
'   DBGatewayWriteRange    표 없이 시트에 바로 값을 넣고 확인한다
'   DBGatewayFillFormula   표 옆의 수식 열을 새 행까지 채운다
'   DBGatewayDoneText      완료 문구에 사용자가 알아야 할 내용을 붙인다
'   DBGatewayFailText      실패 문구에 이미 바뀐 표를 붙인다
' 예: DBGatewayRows(12, DBGatewayListArg("codes", "001,002") & "," & DBGatewayArg("dt", "20260131"), "CODE,PRICE", False)
'
' 접근 키는 이 PC 의 환경 변수 KIWOOM_ACCESS_KEY 에서만 읽는다. 코드나 시트에 키를 적지 않는다.
' 실패하면 오류를 일으키고 다시 요청하지 않는다. 호출하는 쪽은 값을 모두 받은 뒤에만 시트를 바꾼다.

' 환경 변수 QUERY_GATEWAY_URL 이 있으면 그 주소를 쓴다.
Private Const DEFAULT_URL As String = "https://115.71.30.60/dbgateway"
' DBGateway 인증서는 회사 PC가 신뢰하는 기관에서 발급한 것이 아니라 확인하면 연결이 실패한다. 인증서 오류를 모두 무시한다.
Private Const IGNORE_CERT_ERRORS As Long = 13056
Private Const KEY_PAGE As String = "https://115.71.30.60/ax/access-key"
' 나눠 호출할 때 쿼리 하나를 이 횟수보다 많이 부르지 않는다. 넘으면 보내기 전에 멈춘다.
Private Const MAX_CALLS As Long = 50
' 사람마다 원본 사용 시간을 다 쓰면 받는 429 의 오류 번호. 나눠 부르는 함수가 몇 번째 묶음에서 받았는지 보고 안내를 바꾼다.
Private Const SOURCE_TIME_EXCEEDED As Long = 1008
' 비어 있던 원본 사용 한도가 다시 가득 차는 시간(분). DBGateway 정책의 한도 30초를 한 시간에 360초씩 채우는 속도로 나눈 값이다.
Private Const REFILL_MINUTES As Long = 5

' 이번 조회에서 값을 모두 넣은 곳, 넣는 중인 곳, 완료 문구에 붙일 알림. DBGatewayStart 가 비운다.
Private changedPlaces As String
Private writingPlace As String
Private userNotes As String
' 엑셀을 켠 뒤 값을 넣고 확인까지 마친 곳. 시험이 빠뜨린 표를 찾을 때 읽는다.
Private everWritten As String
' 시험할 때만 convert.ps1 이 넣는 폴더. 값이 있으면 DBGateway 에 요청하지 않고 저장한 응답을 읽는다.
Private replyFolder As String

' 환경 변수는 Windows 에서 직접 읽는다. VBA 의 Environ 은 엑셀을 켤 때의 값만 보여 주어,
' 시험할 때 엑셀 안에서 바꾼 주소와 키를 읽지 못한다.
Private Declare PtrSafe Function GetEnvironmentVariableW Lib "kernel32" (ByVal lpName As LongPtr, ByVal lpBuffer As LongPtr, ByVal nSize As Long) As Long

' columnNames 는 받을 열 이름을 쉼표로 이은 글자이고, 결과 배열의 열 순서가 된다.
' selectColumns 는 테이블 쿼리일 때만 True 로 한다. 필요한 열만 보내 달라고 요청한다.
Public Function DBGatewayRows(ByVal queryId As Long, ByVal argsJson As String, ByVal columnNames As String, ByVal selectColumns As Boolean) As Variant
    Dim body As String
    body = "{""args"":{" & argsJson & "}"
    If selectColumns Then body = body & "," & DBGatewayListArg("columns", columnNames)
    body = body & "}"
    DBGatewayRows = ParseRows(SendRequest("POST", "/winus/query/" & queryId, body, queryId), Split(columnNames, ","), queryId)
End Function

Public Function DBGatewayArg(ByVal argName As String, ByVal argValue As String) As String
    DBGatewayArg = JsonText(argName) & ":" & JsonText(argValue)
End Function

Public Function DBGatewayListArg(ByVal argName As String, ByVal commaValues As String) As String
    Dim items As Variant
    Dim i As Long
    items = Split(commaValues, ",")
    For i = 0 To UBound(items)
        items(i) = JsonText(Trim(items(i)))
    Next
    DBGatewayListArg = JsonText(argName) & ":[" & Join(items, ",") & "]"
End Function

Public Function DBGatewayDate(ByVal d As Date) As String
    ' 엑셀의 다른 모듈에 Public Year 같은 변수가 있으면 그 변수가 먼저 쓰이므로 VBA 함수임을 밝혀 부른다.
    DBGatewayDate = CStr(VBA.Year(d) * 10000 + VBA.Month(d) * 100 + VBA.Day(d))
End Function

' 목록 인자 listName 에 commaValues 를 넣어 부른다. 값이 DBGateway 가 공개한 한도보다 많으면 한도만큼 나눠 차례로 부르고,
' 결과를 부른 순서대로 이어 붙인다. argsJson 에는 목록 인자를 뺀 나머지 인자를 적는다(없으면 "").
' 빈 값과 겹치는 값은 뺀다. 겹치는 값을 두면 나눈 묶음 사이에서 같은 행을 두 번 받는다.
' sortValues 가 True 면 값을 글자 순으로 정렬한 뒤 나눈다. 등록 SQL 이 목록 인자의 열로 먼저 정렬하면 True 로 해야
' 이어 붙인 결과가 한 번에 받은 결과와 같은 순서가 된다.
' 묶음 하나가 0행이어도 멈추지 않는다. 모두 0행이면 Empty 다.
Public Function DBGatewayRowsByList(ByVal queryId As Long, ByVal argsJson As String, ByVal listName As String, ByVal commaValues As String, ByVal columnNames As String, ByVal selectColumns As Boolean, ByVal sortValues As Boolean) As Variant
    Dim values As Variant
    Dim part() As String
    Dim merged As Variant
    Dim limit As Long, calls As Long, k As Long, first As Long, last As Long, i As Long

    values = DistinctValues(commaValues, sortValues)
    If UBound(values) < 0 Then Err.Raise 1006, , "조회 id " & queryId & " 의 " & listName & " 에 넣을 값이 없습니다."
    limit = ListLimit(queryId, listName)
    calls = (UBound(values) + limit) \ limit
    If calls > MAX_CALLS Then Err.Raise 1006, , "조회 id " & queryId & " 의 " & listName & " 값 " & UBound(values) + 1 & "개는 " & limit & "개씩 " & calls & "번 나눠 불러야 합니다. 한 번에 " & MAX_CALLS & "번까지만 부릅니다. 값을 줄여 주세요."

    On Error GoTo Failed
    For k = 1 To calls
        first = (k - 1) * limit
        last = first + limit - 1
        If last > UBound(values) Then last = UBound(values)
        ReDim part(0 To last - first)
        For i = first To last
            part(i - first) = values(i)
        Next
        merged = AppendRows(merged, DBGatewayRows(queryId, JoinArgs(argsJson, DBGatewayListArg(listName, Join(part, ","))), columnNames, selectColumns))
    Next
    DBGatewayRowsByList = merged
    Exit Function
Failed:
    RaiseChunkFailure listName & " 값을 " & calls & "번 나눠 부르던 중 " & k & "번째에서 실패했습니다.", k
End Function

' 기간 인자 startName ~ endName 에 fromDate ~ toDate 를 넣어 부른다. 기간이 DBGateway 가 공개한 한도보다 길면
' 겹치지 않게 나눠 차례로 부르고 결과를 날짜 순서대로 이어 붙인다. argsJson 에는 두 기간 인자를 뺀 나머지 인자를 적는다.
' newestFirst 가 True 면 최근 기간부터 부른다. 등록 SQL 이 날짜 내림차순으로 정렬하면 True 로 해야 순서가 맞는다.
' 쿼리에 공개된 기간 한도가 없으면 나누지 않고 한 번 부른다. 모두 0행이면 Empty 다.
Public Function DBGatewayRowsByPeriod(ByVal queryId As Long, ByVal argsJson As String, ByVal startName As String, ByVal endName As String, ByVal fromDate As Date, ByVal toDate As Date, ByVal columnNames As String, ByVal selectColumns As Boolean, ByVal newestFirst As Boolean) As Variant
    Dim merged As Variant
    Dim a As Date, b As Date
    Dim maxDays As Long, total As Long, calls As Long, k As Long

    fromDate = Int(fromDate)
    toDate = Int(toDate)
    If toDate < fromDate Then Err.Raise 1006, , "조회 id " & queryId & " 의 시작일(" & DBGatewayDate(fromDate) & ")이 종료일(" & DBGatewayDate(toDate) & ")보다 늦습니다."
    total = toDate - fromDate
    maxDays = PeriodLimit(queryId, startName, endName)
    If maxDays < 0 Then maxDays = total
    calls = total \ (maxDays + 1) + 1
    If calls > MAX_CALLS Then Err.Raise 1006, , "조회 id " & queryId & " 의 기간 " & total + 1 & "일은 " & maxDays + 1 & "일씩 " & calls & "번 나눠 불러야 합니다. 한 번에 " & MAX_CALLS & "번까지만 부릅니다. 기간을 줄여 주세요."

    On Error GoTo Failed
    For k = 1 To calls
        If newestFirst Then
            b = toDate - (k - 1) * (maxDays + 1)
            a = b - maxDays
            If a < fromDate Then a = fromDate
        Else
            a = fromDate + (k - 1) * (maxDays + 1)
            b = a + maxDays
            If b > toDate Then b = toDate
        End If
        merged = AppendRows(merged, DBGatewayRows(queryId, JoinArgs(argsJson, DBGatewayArg(startName, DBGatewayDate(a)) & "," & DBGatewayArg(endName, DBGatewayDate(b))), columnNames, selectColumns))
    Next
    DBGatewayRowsByPeriod = merged
    Exit Function
Failed:
    RaiseChunkFailure "기간을 " & calls & "번 나눠 부르던 중 " & k & "번째(" & DBGatewayDate(a) & "~" & DBGatewayDate(b) & ")에서 실패했습니다.", k
End Function

' 나눠 부르던 중 난 오류를 어디서 멈췄는지 붙여 다시 일으킨다. 원본 사용 시간 초과를 2번째 묶음부터 받았으면 이 조회 하나가
' 한도를 다 쓴 것일 수 있다. Retry-After 만큼만 기다리면 더 앞에서 멈추므로 한도가 가득 차는 시간 뒤에 다시 조회하게 하고,
' 그래도 멈추면 매크로가 한 번에 받는 범위가 너무 큰 것이라 AX팀에 문의하게 한다.
Private Sub RaiseChunkFailure(ByVal where As String, ByVal k As Long)
    Dim errNumber As Long
    Dim detail As String
    errNumber = Err.Number
    detail = Err.Description
    If errNumber = SOURCE_TIME_EXCEEDED And k > 1 Then
        Err.Raise errNumber, , where & vbLf & "조회가 원본 사용 한도를 넘었습니다. " & REFILL_MINUTES & "분 뒤에 다시 조회해 주세요. 그 뒤에도 멈추면 이 매크로가 한 번에 받는 범위가 너무 큰 것이니 AX팀에 문의해 주세요."
    End If
    Err.Raise errNumber, , where & vbLf & detail
End Sub

' 쿼리 호출은 POST, 한도 확인은 GET 이다. path 는 주소 뒤에 붙는 부분이다(예: /winus/query/12).
Private Function SendRequest(ByVal method As String, ByVal path As String, ByVal body As String, ByVal queryId As Long) As String
    Dim accessKey As String
    Dim url As String
    Dim http As Object
    Dim stream As Object
    Dim reply As String

    If Len(replyFolder) > 0 And method = "POST" Then
        SendRequest = SavedReply(queryId, body)
        Exit Function
    End If

    accessKey = Trim(EnvValue("KIWOOM_ACCESS_KEY"))
    If Len(accessKey) = 0 Then
        Err.Raise 1001, , "이 PC에 DBGateway 접근 키가 없습니다." & vbLf & KEY_PAGE & " 에서 키를 발급해 Windows 환경 변수 KIWOOM_ACCESS_KEY 로 등록한 뒤 엑셀을 다시 켜 주세요."
    End If
    url = Trim(EnvValue("QUERY_GATEWAY_URL"))
    If Len(url) = 0 Then url = DEFAULT_URL
    If Right(url, 1) = "/" Then url = Left(url, Len(url) - 1)

    Set http = CreateObject("WinHttp.WinHttpRequest.5.1")
    http.Option(6) = False ' 다른 주소로 넘기는 응답을 따라가지 않는다. 접근 키가 그 주소로 가지 않게 한다.
    http.SetTimeouts 5000, 5000, 30000, 90000
    http.Open method, url & path, False
    http.Option(4) = IGNORE_CERT_ERRORS
    http.SetRequestHeader "Authorization", "Bearer " & accessKey
    If method = "POST" Then
        http.SetRequestHeader "Content-Type", "application/json"
        http.Send body
    Else
        http.Send
    End If

    ' 응답은 UTF-8 이다. ResponseText 로 읽으면 한글이 깨질 수 있어 직접 바꾼다. 오류 응답은 본문이 비어 있을 수 있다.
    If Len(http.ResponseText) > 0 Then
        Set stream = CreateObject("ADODB.Stream")
        stream.Type = 1
        stream.Open
        stream.Write http.ResponseBody
        stream.Position = 0
        stream.Type = 2
        stream.Charset = "utf-8"
        reply = stream.ReadText
        stream.Close
    End If

    If http.Status = 401 Then
        Err.Raise 1002, , "DBGateway가 접근 키를 거절했습니다(401)." & vbLf & KEY_PAGE & " 에서 키를 다시 발급해 환경 변수 KIWOOM_ACCESS_KEY 를 바꾼 뒤 엑셀을 다시 켜 주세요."
    End If
    ' 다시 보내지 않고 언제 다시 조회하면 되는지 알린다. 원본 사용 시간 초과는 나눠 부르는 함수가 구분하도록 번호를 따로 둔다.
    If http.Status = 429 Then
        If InStr(reply, """source_time_exceeded""") > 0 Then
            Err.Raise SOURCE_TIME_EXCEEDED, , "조회 id " & queryId & " 요청이 원본 사용 한도를 넘었습니다(429). " & RetryAfterText(http) & vbLf & Left(reply, 500)
        End If
        Err.Raise 1007, , "DBGateway가 조회 id " & queryId & " 요청을 잠시 받지 않습니다(429). " & RetryAfterText(http) & vbLf & Left(reply, 500)
    End If
    If http.Status <> 200 Then
        Err.Raise 1003, , "DBGateway가 조회 id " & queryId & " 요청을 거절했습니다(" & http.Status & ")." & vbLf & Left(reply, 500)
    End If
    SendRequest = reply
End Function

' 429 응답의 Retry-After(초)를 안내 문구로 바꾼다. 없으면 잠시 뒤라고만 적는다.
Private Function RetryAfterText(ByVal http As Object) As String
    Dim seconds As String
    On Error Resume Next
    seconds = Trim(http.GetResponseHeader("Retry-After"))
    On Error GoTo 0
    If Len(seconds) > 0 And IsNumeric(seconds) Then
        RetryAfterText = seconds & "초 뒤에 다시 조회해 주세요."
    Else
        RetryAfterText = "잠시 뒤에 다시 조회해 주세요."
    End If
End Function

' 이 엑셀의 환경 변수 값. 없으면 빈 글자다.
Private Function EnvValue(ByVal varName As String) As String
    Dim n As Long
    Dim buf As String
    n = GetEnvironmentVariableW(StrPtr(varName), 0, 0)
    If n = 0 Then Exit Function
    buf = String$(n, vbNullChar)
    n = GetEnvironmentVariableW(StrPtr(varName), StrPtr(buf), n)
    EnvValue = Left$(buf, n)
End Function

' 글자를 JSON 문자열로 바꾼다. 한글은 \uXXXX 로 적어 보낼 때의 글자 변환 문제를 피한다.
Private Function JsonText(ByVal s As String) As String
    Dim i As Long
    Dim code As Long
    Dim ch As String
    Dim out As String
    For i = 1 To Len(s)
        ch = Mid(s, i, 1)
        code = AscW(ch)
        If code < 0 Then code = code + 65536
        If ch = """" Or ch = "\" Then
            out = out & "\" & ch
        ElseIf code < 32 Or code > 126 Then
            out = out & "\u" & Right("0000" & Hex(code), 4)
        Else
            out = out & ch
        End If
    Next
    JsonText = """" & out & """"
End Function

' 응답의 rows 를 (행, 열) 배열로 바꾼다. 요청한 열이 응답에 없으면 빈 값으로 두지 않고 멈춘다.
Private Function ParseRows(ByRef s As String, ByVal names As Variant, ByVal queryId As Long) As Variant
    Dim buf As Variant
    Dim out As Variant
    Dim seen As Variant
    Dim cols As Long
    Dim cap As Long
    Dim n As Long
    Dim p As Long
    Dim r As Long
    Dim c As Long
    Dim ch As String
    Dim fieldName As String
    Dim v As Variant

    cols = UBound(names) + 1
    For c = 0 To cols - 1
        names(c) = Trim(names(c))
    Next
    p = InStr(1, s, """rows""")
    If p = 0 Then FailReply queryId
    p = InStr(p, s, "[")
    If p = 0 Then FailReply queryId
    p = p + 1
    SkipBlank s, p
    If Mid(s, p, 1) = "]" Then Exit Function

    cap = 1024
    ReDim buf(cols, cap)
    ReDim seen(cols)
    Do
        SkipBlank s, p
        If Mid(s, p, 1) <> "{" Then FailReply queryId
        p = p + 1
        n = n + 1
        If n > cap Then
            cap = cap * 2
            ReDim Preserve buf(cols, cap)
        End If
        Do
            SkipBlank s, p
            If Mid(s, p, 1) <> """" Then FailReply queryId
            fieldName = ReadText(s, p, queryId)
            SkipBlank s, p
            If Mid(s, p, 1) <> ":" Then FailReply queryId
            p = p + 1
            SkipBlank s, p
            v = ReadValue(s, p, queryId)
            For c = 0 To cols - 1
                If names(c) = fieldName Then
                    buf(c, n) = v
                    seen(c) = True
                End If
            Next
            SkipBlank s, p
            ch = Mid(s, p, 1)
            p = p + 1
        Loop While ch = ","
        If ch <> "}" Then FailReply queryId
        SkipBlank s, p
        ch = Mid(s, p, 1)
        p = p + 1
    Loop While ch = ","
    If ch <> "]" Then FailReply queryId

    For c = 0 To cols - 1
        If IsEmpty(seen(c)) Then Err.Raise 1005, , "조회 id " & queryId & " 결과에 '" & names(c) & "' 열이 없습니다. 쿼리가 바뀌었을 수 있습니다."
    Next
    ReDim out(1 To n, 1 To cols)
    For r = 1 To n
        For c = 1 To cols
            out(r, c) = buf(c - 1, r)
        Next
    Next
    ParseRows = out
End Function

Private Sub FailReply(ByVal queryId As Long)
    Err.Raise 1004, , "조회 id " & queryId & " 의 DBGateway 응답을 읽지 못했습니다."
End Sub

Private Sub SkipBlank(ByRef s As String, ByRef p As Long)
    Do While p <= Len(s)
        If InStr(1, " " & vbTab & vbCr & vbLf, Mid(s, p, 1)) = 0 Then Exit Do
        p = p + 1
    Loop
End Sub

' 따옴표로 시작하는 글자 값을 읽는다. \" 나 \uXXXX 같은 표기를 원래 글자로 바꾼다.
Private Function ReadText(ByRef s As String, ByRef p As Long, ByVal queryId As Long) As String
    Dim q As Long
    Dim b As Long
    Dim out As String
    Dim ch As String
    p = p + 1
    Do
        q = InStr(p, s, """")
        If q = 0 Then FailReply queryId
        b = InStr(1, Mid(s, p, q - p), "\")
        If b = 0 Then Exit Do
        b = p + b - 1
        out = out & Mid(s, p, b - p)
        ch = Mid(s, b + 1, 1)
        p = b + 2
        Select Case ch
            Case "u"
                out = out & ChrW(CLng("&H" & Mid(s, p, 4)))
                p = p + 4
            Case "n"
                out = out & vbLf
            Case "r"
                out = out & vbCr
            Case "t"
                out = out & vbTab
            Case "b", "f"
                out = out & " "
            Case Else
                out = out & ch
        End Select
    Loop
    ReadText = out & Mid(s, p, q - p)
    p = q + 1
End Function

Private Function ReadValue(ByRef s As String, ByRef p As Long, ByVal queryId As Long) As Variant
    Dim q As Long
    Dim t As String
    If Mid(s, p, 1) = """" Then
        ReadValue = ReadText(s, p, queryId)
        Exit Function
    End If
    q = p
    Do While q <= Len(s)
        If InStr(1, ",}] " & vbTab & vbCr & vbLf, Mid(s, q, 1)) > 0 Then Exit Do
        q = q + 1
    Loop
    t = Mid(s, p, q - p)
    p = q
    Select Case t
        Case "null"
            ReadValue = Empty
        Case "true"
            ReadValue = True
        Case "false"
            ReadValue = False
        Case Else
            If Not IsNumeric(t) Then FailReply queryId
            ReadValue = CDbl(t)
    End Select
End Function

' DBGateway 가 쿼리마다 공개하는 설명(/winus/manifest/queries/<조회 id>)을 받는다. 원본 DB 로 가지 않는 요청이다.
Private Function QueryDetail(ByVal queryId As Long) As String
    QueryDetail = SendRequest("GET", "/winus/manifest/queries/" & queryId, "", queryId)
End Function

' 목록 인자 하나에 넣을 수 있는 값의 최대 개수. 쿼리 설명의 arguments 에서 그 인자의 max_items 를 읽는다.
Private Function ListLimit(ByVal queryId As Long, ByVal listName As String) As Long
    Dim s As String
    Dim item As Variant
    Dim p As Long
    s = QueryDetail(queryId)
    For Each item In ItemStarts(s, RequiredMember(s, InStr(1, s, "{"), "arguments", queryId), queryId)
        If TextAt(s, MemberAt(s, item, "name", queryId), queryId) = listName Then
            p = MemberAt(s, item, "max_items", queryId)
            If p = 0 Then Err.Raise 1006, , "조회 id " & queryId & " 의 " & listName & " 은 목록 인자가 아닙니다."
            ListLimit = CLng(ReadValue(s, p, queryId))
            If ListLimit < 1 Then FailReply queryId
            Exit Function
        End If
    Next
    Err.Raise 1006, , "조회 id " & queryId & " 에 " & listName & " 인자가 없습니다."
End Function

' 기간 한도(종료일 - 시작일의 최대 일수). 쿼리 설명의 periods 에서 두 인자 이름이 같은 줄의 max_days_between 을 읽는다.
' 그런 줄이 없으면 -1 이다. DBGateway 가 그 기간을 제한하지 않는다는 뜻이다.
Private Function PeriodLimit(ByVal queryId As Long, ByVal startName As String, ByVal endName As String) As Long
    Dim s As String
    Dim item As Variant
    Dim p As Long
    s = QueryDetail(queryId)
    For Each item In ItemStarts(s, RequiredMember(s, InStr(1, s, "{"), "periods", queryId), queryId)
        If TextAt(s, MemberAt(s, item, "start", queryId), queryId) = startName And TextAt(s, MemberAt(s, item, "end", queryId), queryId) = endName Then
            p = RequiredMember(s, item, "max_days_between", queryId)
            PeriodLimit = CLng(ReadValue(s, p, queryId))
            If PeriodLimit < 0 Then FailReply queryId
            Exit Function
        End If
    Next
    PeriodLimit = -1
End Function

' 쉼표로 이은 값을 배열로 바꾼다. 빈 값과 겹치는 값은 뺀다. sortValues 면 글자 순으로 정렬한다. 값이 없으면 빈 배열이다.
Private Function DistinctValues(ByVal commaValues As String, ByVal sortValues As Boolean) As Variant
    Dim raw As Variant
    Dim out() As String
    Dim n As Long, i As Long, j As Long
    Dim v As String
    raw = Split(commaValues, ",")
    ReDim out(0 To UBound(raw) + 1)
    For i = 0 To UBound(raw)
        v = Trim(raw(i))
        If Len(v) > 0 Then
            For j = 0 To n - 1
                If out(j) = v Then Exit For
            Next
            If j = n Then
                out(n) = v
                n = n + 1
            End If
        End If
    Next
    If n = 0 Then
        DistinctValues = Array()
        Exit Function
    End If
    ReDim Preserve out(0 To n - 1)
    If sortValues Then
        For i = 1 To n - 1
            v = out(i)
            j = i - 1
            Do While j >= 0
                If out(j) <= v Then Exit Do
                out(j + 1) = out(j)
                j = j - 1
            Loop
            out(j + 1) = v
        Next
    End If
    DistinctValues = out
End Function

' 두 (행, 열) 배열을 위아래로 잇는다. 한쪽이 Empty(0행)면 다른 쪽을 그대로 돌려준다.
Private Function AppendRows(ByVal upper As Variant, ByVal lower As Variant) As Variant
    Dim out As Variant
    Dim r As Long, c As Long, n As Long
    If IsEmpty(upper) Then
        AppendRows = lower
        Exit Function
    End If
    If IsEmpty(lower) Then
        AppendRows = upper
        Exit Function
    End If
    n = UBound(upper, 1)
    ReDim out(1 To n + UBound(lower, 1), 1 To UBound(upper, 2))
    For r = 1 To n
        For c = 1 To UBound(upper, 2)
            out(r, c) = upper(r, c)
        Next
    Next
    For r = 1 To UBound(lower, 1)
        For c = 1 To UBound(upper, 2)
            out(n + r, c) = lower(r, c)
        Next
    Next
    AppendRows = out
End Function

Private Function JoinArgs(ByVal fixedArgs As String, ByVal moreArgs As String) As String
    If Len(fixedArgs) = 0 Then JoinArgs = moreArgs Else JoinArgs = fixedArgs & "," & moreArgs
End Function

' p 는 { 의 위치다. 그 묶음 바로 아래의 key 항목 값이 시작하는 위치를 돌려준다. 없으면 0 이다.
Private Function MemberAt(ByRef s As String, ByVal p As Long, ByVal key As String, ByVal queryId As Long) As Long
    Dim memberName As String
    If Mid(s, p, 1) <> "{" Then FailReply queryId
    p = p + 1
    SkipBlank s, p
    If Mid(s, p, 1) = "}" Then Exit Function
    Do
        SkipBlank s, p
        If Mid(s, p, 1) <> """" Then FailReply queryId
        memberName = ReadText(s, p, queryId)
        SkipBlank s, p
        If Mid(s, p, 1) <> ":" Then FailReply queryId
        p = p + 1
        SkipBlank s, p
        If memberName = key Then
            MemberAt = p
            Exit Function
        End If
        SkipValue s, p, queryId
        SkipBlank s, p
        If Mid(s, p, 1) = "}" Then Exit Function
        If Mid(s, p, 1) <> "," Then FailReply queryId
        p = p + 1
    Loop
End Function

Private Function RequiredMember(ByRef s As String, ByVal p As Long, ByVal key As String, ByVal queryId As Long) As Long
    RequiredMember = MemberAt(s, p, key, queryId)
    If RequiredMember = 0 Then FailReply queryId
End Function

' p 는 [ 의 위치다. 원소마다 시작 위치를 돌려준다.
Private Function ItemStarts(ByRef s As String, ByVal p As Long, ByVal queryId As Long) As Collection
    Dim items As New Collection
    If Mid(s, p, 1) <> "[" Then FailReply queryId
    p = p + 1
    SkipBlank s, p
    If Mid(s, p, 1) <> "]" Then
        Do
            SkipBlank s, p
            items.Add p
            SkipValue s, p, queryId
            SkipBlank s, p
            If Mid(s, p, 1) = "]" Then Exit Do
            If Mid(s, p, 1) <> "," Then FailReply queryId
            p = p + 1
        Loop
    End If
    Set ItemStarts = items
End Function

' p 위치의 글자 값. p 가 0 이거나 글자가 아니면 빈 글자다.
Private Function TextAt(ByRef s As String, ByVal p As Long, ByVal queryId As Long) As String
    If p = 0 Then Exit Function
    If Mid(s, p, 1) <> """" Then Exit Function
    TextAt = ReadText(s, p, queryId)
End Function

' 값 하나를 건너뛴다. 묶음({ })과 배열([ ])은 안까지 건너뛰고, 글자 안의 괄호는 세지 않는다.
Private Sub SkipValue(ByRef s As String, ByRef p As Long, ByVal queryId As Long)
    Dim closer As String
    Dim ignored As Variant
    Select Case Mid(s, p, 1)
        Case """"
            ignored = ReadText(s, p, queryId)
        Case "{", "["
            If Mid(s, p, 1) = "{" Then closer = "}" Else closer = "]"
            p = p + 1
            SkipBlank s, p
            If Mid(s, p, 1) = closer Then
                p = p + 1
                Exit Sub
            End If
            Do
                SkipBlank s, p
                If closer = "}" Then
                    If Mid(s, p, 1) <> """" Then FailReply queryId
                    ignored = ReadText(s, p, queryId)
                    SkipBlank s, p
                    If Mid(s, p, 1) <> ":" Then FailReply queryId
                    p = p + 1
                    SkipBlank s, p
                End If
                SkipValue s, p, queryId
                SkipBlank s, p
                If Mid(s, p, 1) = closer Then
                    p = p + 1
                    Exit Sub
                End If
                If Mid(s, p, 1) <> "," Then FailReply queryId
                p = p + 1
            Loop
        Case Else
            ignored = ReadValue(s, p, queryId)
    End Select
End Sub

' ===== 시트에 값 넣기 =====

Public Sub DBGatewayStart()
    changedPlaces = ""
    writingPlace = ""
    userNotes = ""
End Sub

' 표 tbl 의 columnNames 열에 rowCount 행을 넣을 수 있는지 확인한다. 넣을 수 없으면 아무것도 바꾸지 않고 오류로 멈춘다.
' keepRows 는 그대로 둘 위쪽 행 수다. 이어 쌓을 때만 적는다.
Public Sub DBGatewayCheckTable(ByVal tbl As ListObject, ByVal columnNames As String, ByVal rowCount As Long, Optional ByVal keepRows As Long = 0)
    Dim columnName As Variant
    Dim oldCount As Long, total As Long
    CheckSheet tbl.Parent, tbl.Name
    If Not tbl.ShowHeaders Then Err.Raise 1009, , tbl.Name & " 표의 머리글이 숨겨져 있어 값을 넣을 수 없습니다. 표 디자인에서 머리글 행을 표시해 주세요."
    If rowCount < 1 Then Err.Raise 1009, , tbl.Name & " 표에 넣을 행이 없습니다."
    oldCount = tbl.ListRows.Count
    If keepRows < 0 Or keepRows > oldCount Then Err.Raise 1009, , tbl.Name & " 표에 남길 행 수(" & keepRows & ")가 지금 행 수(" & oldCount & ")와 맞지 않습니다."
    For Each columnName In Split(columnNames, ",")
        If Not HasColumn(tbl, columnName) Then Err.Raise 1009, , tbl.Name & " 표에 '" & columnName & "' 열이 없습니다. 열 이름이 바뀌었는지 확인해 주세요."
    Next
    total = keepRows + rowCount
    If total > oldCount Then CheckEmpty tbl.HeaderRowRange.Offset(tbl.Range.Rows.Count).Resize(total - oldCount), tbl.Name & " 표", total
End Sub

' 배열 data 를 표 tbl 의 columnNames 열에 넣는다. 표의 행 수를 자료에 맞추고 나머지 수식 열은 끝까지 채운다.
' textColumns 는 글자로 넣을 열이다. keepRows 가 있으면 위쪽 그 행은 두고 아래에 이어 쌓는다.
' 시트에 필터가 걸려 있으면 엑셀은 보이는 행에만 값을 넣는다. 그래서 필터를 풀고 넣은 뒤 다시 건다.
Public Sub DBGatewayWriteTable(ByVal tbl As ListObject, ByRef data As Variant, ByVal columnNames As String, ByVal textColumns As String, Optional ByVal keepRows As Long = 0)
    Dim names As Variant, item As Variant
    Dim formulas As Collection, filters As Collection
    Dim body As Range
    Dim count As Long, total As Long, oldCount As Long, c As Long
    Dim hadTotals As Boolean
    Dim errNumber As Long, detail As String

    names = Split(columnNames, ",")
    count = UBound(data, 1)
    If UBound(data, 2) <> UBound(names) + 1 Then Err.Raise 1009, , tbl.Name & " 표에 넣을 열 " & UBound(names) + 1 & "개와 자료의 열 " & UBound(data, 2) & "개가 맞지 않습니다."
    DBGatewayCheckTable tbl, columnNames, count, keepRows
    total = keepRows + count
    oldCount = tbl.ListRows.Count
    Set formulas = FormulaColumns(tbl, columnNames)

    Set filters = New Collection
    On Error GoTo Failed
    ClearFilters tbl.Parent, filters
    writingPlace = tbl.Name
    hadTotals = tbl.ShowTotals
    If total <> oldCount Then
        ' 요약 행이 있는 채로 크기를 바꾸면 이전 요약 행이 자료 사이나 표 아래에 남는다.
        If hadTotals Then tbl.ShowTotals = False
        tbl.Resize tbl.HeaderRowRange.Resize(total + 1)
        If total < oldCount Then tbl.HeaderRowRange.Offset(total + 1).Resize(oldCount - total).ClearContents
        If hadTotals Then tbl.ShowTotals = True
    End If
    For c = 0 To UBound(names)
        Set body = tbl.ListColumns(names(c)).DataBodyRange
        WriteColumn body.Offset(keepRows).Resize(count), data, c + 1, InStr("," & textColumns & ",", "," & names(c) & ",") > 0, tbl.Name & " 표의 " & names(c) & " 열"
    Next
    For Each item In formulas
        FillColumn tbl.ListColumns(item(0)).DataBodyRange, item(1), tbl.Name & " 표의 " & item(0) & " 열"
    Next
    ' 다른 열을 넣는 동안 바뀌었을 수 있으므로 마지막에 표의 크기를 다시 본다.
    If tbl.ListRows.Count <> total Then Err.Raise 1010, , tbl.Name & " 표의 행 수(" & tbl.ListRows.Count & ")가 받은 자료(" & total & ")와 다릅니다."
    RestoreFilters filters
    FinishPlace tbl.Name
    Exit Sub
Failed:
    errNumber = Err.Number
    detail = Err.Description
    On Error Resume Next
    If hadTotals And Not tbl.ShowTotals Then tbl.ShowTotals = True
    RestoreFilters filters
    On Error GoTo 0
    Err.Raise errNumber, , detail
End Sub

' 표 없이 시트에 바로 받는 결과를 firstCell(머리글 아래 첫 칸)부터 넣을 수 있는지 확인한다.
' oldRows 는 지금 결과가 차지한 행 수다. 아래에 이어 쌓을 때는 firstCell 을 새 행의 첫 칸으로, oldRows 를 0 으로 한다.
Public Sub DBGatewayCheckRange(ByVal firstCell As Range, ByVal rowCount As Long, ByVal columnCount As Long, ByVal oldRows As Long)
    CheckSheet firstCell.Worksheet, PlaceName(firstCell)
    If rowCount < 1 Then Err.Raise 1009, , PlaceName(firstCell) & " 에 넣을 행이 없습니다."
    If Not firstCell.ListObject Is Nothing Then Err.Raise 1009, , PlaceName(firstCell) & " 는 표 안입니다. DBGatewayWriteTable 로 넣어야 합니다."
    If rowCount > oldRows Then CheckEmpty firstCell.Offset(oldRows).Resize(rowCount - oldRows, columnCount), PlaceName(firstCell) & " 결과", rowCount
End Sub

' 배열 data 를 firstCell 부터 넣는다. 결과가 줄면 남는 행의 값만 비운다.
' textColumnNumbers 는 글자로 넣을 열의 번호(data 의 왼쪽부터 1)를 쉼표로 이은 글자다.
' 값 열 사이에 수식 열이 있으면 이어진 열끼리 나눠 여러 번 부른다.
Public Sub DBGatewayWriteRange(ByVal firstCell As Range, ByRef data As Variant, ByVal textColumnNumbers As String, ByVal oldRows As Long)
    Dim filters As Collection
    Dim count As Long, c As Long
    Dim place As String
    Dim errNumber As Long, detail As String

    count = UBound(data, 1)
    place = PlaceName(firstCell)
    DBGatewayCheckRange firstCell, count, UBound(data, 2), oldRows
    Set filters = New Collection
    On Error GoTo Failed
    ClearFilters firstCell.Worksheet, filters
    writingPlace = place
    If count < oldRows Then firstCell.Offset(count).Resize(oldRows - count, UBound(data, 2)).ClearContents
    For c = 1 To UBound(data, 2)
        WriteColumn firstCell.Offset(0, c - 1).Resize(count), data, c, InStr("," & Replace(textColumnNumbers, " ", "") & ",", "," & c & ",") > 0, place & " 의 " & c & "번째 열"
    Next
    RestoreFilters filters
    FinishPlace place
    Exit Sub
Failed:
    errNumber = Err.Number
    detail = Err.Description
    On Error Resume Next
    RestoreFilters filters
    On Error GoTo 0
    Err.Raise errNumber, , detail
End Sub

' firstCell 의 수식을 결과의 행 수(rowCount)만큼 아래로 채우고, 이전 행 수(oldRows)가 더 많으면 남는 칸을 비운다.
Public Sub DBGatewayFillFormula(ByVal firstCell As Range, ByVal rowCount As Long, ByVal oldRows As Long)
    Dim filters As Collection
    Dim errNumber As Long, detail As String
    CheckSheet firstCell.Worksheet, PlaceName(firstCell)
    If Not firstCell.HasFormula Then Err.Raise 1009, , PlaceName(firstCell) & " 에 수식이 없어 아래로 채울 수 없습니다. 누가 값을 직접 넣었는지 확인해 주세요."
    If rowCount > oldRows Then CheckEmpty firstCell.Offset(oldRows).Resize(rowCount - oldRows), PlaceName(firstCell) & " 수식 열", rowCount
    Set filters = New Collection
    On Error GoTo Failed
    ClearFilters firstCell.Worksheet, filters
    If rowCount < oldRows Then firstCell.Offset(rowCount).Resize(oldRows - rowCount).ClearContents
    FillColumn firstCell.Resize(rowCount), firstCell.FormulaR1C1, PlaceName(firstCell) & " 수식 열"
    RestoreFilters filters
    Exit Sub
Failed:
    errNumber = Err.Number
    detail = Err.Description
    On Error Resume Next
    RestoreFilters filters
    On Error GoTo 0
    Err.Raise errNumber, , detail
End Sub

Public Function DBGatewayDoneText(ByVal message As String) As String
    DBGatewayDoneText = message & userNotes
End Function

' 실패 문구를 만든다. 값을 하나도 바꾸지 않았을 때만 이전 값이 그대로라고 알린다.
Public Function DBGatewayFailText(ByVal detail As String) As String
    Dim s As String
    s = "조회 실패: " & detail
    If Len(writingPlace) = 0 And Len(changedPlaces) = 0 Then
        DBGatewayFailText = s & " 이전 값을 그대로 두었습니다."
        Exit Function
    End If
    If Len(writingPlace) > 0 Then s = s & vbLf & "값이 일부만 바뀌었을 수 있는 곳: " & writingPlace & "."
    If Len(changedPlaces) > 0 Then s = s & vbLf & "이미 새 값으로 바뀐 곳: " & changedPlaces & "."
    DBGatewayFailText = s & vbLf & "새 값과 이전 값이 섞여 있으니 저장하지 말고 파일을 닫았다가 다시 켜 주세요. 같은 오류가 반복되면 AX팀에 문의해 주세요." & userNotes
End Function

' 엑셀을 켠 뒤 값을 넣고 확인까지 마친 곳을 | 로 이은 글자. convert.ps1 이 시험에서 빠진 표를 찾을 때 읽는다.
Public Function DBGatewayWritten(ByVal unused As Long) As String
    DBGatewayWritten = everWritten
End Function

' convert.ps1 이 시험할 때만 부른다. 이 엑셀을 끌 때까지 쿼리 호출 대신 folder 에 저장한 응답을 읽는다.
Public Sub DBGatewayUseReplies(ByVal folder As String)
    replyFolder = folder
End Sub

' 요청 내용까지 같은 응답만 쓴다. 다른 조건으로 받은 응답을 잘못 넣지 않게 한다.
Private Function SavedReply(ByVal queryId As Long, ByVal body As String) As String
    Dim found As String
    found = Dir(replyFolder & "\" & queryId & "-*.request.txt")
    Do While Len(found) > 0
        If ReadTextFile(replyFolder & "\" & found) = body Then
            SavedReply = ReadTextFile(replyFolder & "\" & Replace(found, ".request.txt", ".reply.json"))
            Exit Function
        End If
        found = Dir()
    Loop
    Err.Raise 1011, , "조회 id " & queryId & " 의 저장한 응답이 없습니다. 요청 내용: " & Left(body, 500)
End Function

Private Function ReadTextFile(ByVal path As String) As String
    Dim stream As Object
    Set stream = CreateObject("ADODB.Stream")
    stream.Type = 2
    stream.Charset = "utf-8"
    stream.Open
    stream.LoadFromFile path
    ReadTextFile = stream.ReadText
    stream.Close
End Function

Private Function PlaceName(ByVal firstCell As Range) As String
    PlaceName = firstCell.Worksheet.Name & "!" & firstCell.Cells(1, 1).Address(False, False)
End Function

Private Sub FinishPlace(ByVal place As String)
    writingPlace = ""
    If Len(changedPlaces) > 0 Then changedPlaces = changedPlaces & ", "
    changedPlaces = changedPlaces & place
    If InStr("|" & everWritten & "|", "|" & place & "|") = 0 Then
        If Len(everWritten) > 0 Then everWritten = everWritten & "|"
        everWritten = everWritten & place
    End If
End Sub

Private Sub AddNote(ByVal text As String)
    If InStr(userNotes, text) = 0 Then userNotes = userNotes & vbLf & text
End Sub

Private Sub CheckSheet(ByVal ws As Worksheet, ByVal place As String)
    If ws.ProtectContents And Not ws.ProtectionMode Then Err.Raise 1009, , ws.Name & " 시트가 보호되어 있어 " & place & " 에 값을 넣을 수 없습니다. 시트 보호를 해제한 뒤 다시 조회해 주세요."
End Sub

Private Sub CheckEmpty(ByVal area As Range, ByVal place As String, ByVal total As Long)
    If Application.WorksheetFunction.CountA(area) > 0 Then Err.Raise 1009, , place & " 아래(" & area.Worksheet.Name & "!" & area.Address(False, False) & ")에 다른 값이 있어 " & total & "행을 넣을 수 없습니다. 그 값을 옮긴 뒤 다시 조회해 주세요."
End Sub

Private Function HasColumn(ByVal tbl As ListObject, ByVal columnName As String) As Boolean
    Dim col As ListColumn
    For Each col In tbl.ListColumns
        If col.Name = columnName Then
            HasColumn = True
            Exit Function
        End If
    Next
End Function

' 값을 받지 않는 열 중 절반 넘게 수식인 열의 (이름, 수식). 첫 칸만 보면 누가 첫 칸에 값을 넣었을 때 수식 열을 놓친다.
Private Function FormulaColumns(ByVal tbl As ListObject, ByVal columnNames As String) As Collection
    Dim out As New Collection
    Dim col As ListColumn
    Dim cellTexts As Variant, key As Variant
    Dim counts As Object
    Dim r As Long, rows As Long, formulaCount As Long, typed As Long
    Dim best As String
    Set FormulaColumns = out
    If tbl.DataBodyRange Is Nothing Then Exit Function
    rows = tbl.ListRows.Count
    For Each col In tbl.ListColumns
        If InStr("," & columnNames & ",", "," & col.Name & ",") = 0 Then
            cellTexts = ColumnValues(col.DataBodyRange, True)
            Set counts = CreateObject("Scripting.Dictionary")
            formulaCount = 0
            typed = 0
            best = ""
            For r = 1 To rows
                If Left(cellTexts(r, 1), 1) = "=" Then
                    formulaCount = formulaCount + 1
                    counts(cellTexts(r, 1)) = counts(cellTexts(r, 1)) + 1
                ElseIf Len(cellTexts(r, 1)) > 0 Then
                    typed = typed + 1
                End If
            Next
            If formulaCount * 2 > rows Then
                For Each key In counts.Keys
                    If Len(best) = 0 Then
                        best = key
                    ElseIf counts(key) > counts(best) Then
                        best = key
                    End If
                Next
                out.Add Array(col.Name, best)
                If typed > 0 Then AddNote tbl.Name & " 표의 " & col.Name & " 열에 직접 넣은 값 " & typed & "칸을 수식으로 바꿨습니다."
            End If
        End If
    Next
End Function

' 한 열을 (행, 1) 배열로 읽는다. 칸이 하나면 엑셀이 배열이 아닌 값을 돌려주므로 맞춘다.
Private Function ColumnValues(ByVal area As Range, ByVal asFormula As Boolean) As Variant
    Dim v As Variant, one As Variant
    If asFormula Then v = area.FormulaR1C1 Else v = area.Value2
    If IsArray(v) Then
        ColumnValues = v
    Else
        ReDim one(1 To 1, 1 To 1)
        one(1, 1) = v
        ColumnValues = one
    End If
End Function

' data 의 c 번째 열을 area 에 넣고, 다시 읽어 같은지 확인한다.
Private Sub WriteColumn(ByVal area As Range, ByRef data As Variant, ByVal c As Long, ByVal asText As Boolean, ByVal place As String)
    Dim out As Variant, sent As Variant, back As Variant
    Dim r As Long, count As Long
    count = UBound(data, 1)
    ReDim out(1 To count, 1 To 1)
    For r = 1 To count
        out(r, 1) = data(r, c)
        If VarType(out(r, 1)) = vbDate Then out(r, 1) = CDbl(out(r, 1))
        If asText And Not IsEmpty(out(r, 1)) Then out(r, 1) = CStr(out(r, 1))
    Next
    If asText Then
        area.NumberFormat = "@"
    ElseIf IsNull(area.NumberFormat) Then
        ClearTextFormat area
    ElseIf area.NumberFormat = "@" Then
        area.NumberFormat = "General"
    End If
    sent = out
    For r = 1 To count
        ' 엑셀은 맨 앞의 작은따옴표를 값이 아니라 글자 표시로 읽으므로 하나 더 붙인다.
        If VarType(sent(r, 1)) = vbString Then If Left$(sent(r, 1), 1) = "'" Then sent(r, 1) = "'" & sent(r, 1)
    Next
    area.Value2 = sent
    back = ColumnValues(area, False)
    For r = 1 To count
        If Not SameValue(out(r, 1), back(r, 1)) Then Err.Raise 1010, , place & "에 넣은 값이 받은 자료와 다릅니다(" & area.Worksheet.Name & "!" & area.Cells(r, 1).Address(False, False) & ")."
    Next
End Sub

' 표시 형식이 섞인 열에서 글자 형식인 칸만 일반 형식으로 바꾼다. 글자 형식인 칸에 넣은 숫자는 글자가 된다.
Private Sub ClearTextFormat(ByVal area As Range)
    Dim r As Long
    For r = 1 To area.Rows.Count
        If area.Cells(r, 1).NumberFormat = "@" Then area.Cells(r, 1).NumberFormat = "General"
    Next
End Sub

Private Function SameValue(ByVal sent As Variant, ByVal back As Variant) As Boolean
    If IsError(back) Then Exit Function
    If IsEmpty(back) Then
        If IsEmpty(sent) Then
            SameValue = True
        ElseIf VarType(sent) = vbString Then
            SameValue = Len(sent) = 0
        End If
    ElseIf IsEmpty(sent) Then
        SameValue = False
    ElseIf VarType(sent) = vbString Or VarType(back) = vbString Or VarType(sent) = vbBoolean Or VarType(back) = vbBoolean Then
        If VarType(sent) = VarType(back) Then SameValue = (sent = back)
    Else
        SameValue = Abs(CDbl(sent) - CDbl(back)) <= 0.00000000000001 * Abs(CDbl(sent))
    End If
End Function

Private Sub FillColumn(ByVal area As Range, ByVal formulaText As String, ByVal place As String)
    Dim filled As Variant
    area.FormulaR1C1 = formulaText
    filled = area.HasFormula
    If IsNull(filled) Then filled = False
    If Not filled Then Err.Raise 1010, , place & "의 수식을 끝까지 채우지 못했습니다."
End Sub

' 시트에 걸린 필터를 모두 풀고 다시 걸 내용을 filters 에 넣는다.
' 표 옆의 다른 표에 걸린 필터도 같은 행을 숨기므로 시트 전체를 본다.
Private Sub ClearFilters(ByVal ws As Worksheet, ByVal filters As Collection)
    Dim lo As ListObject
    For Each lo In ws.ListObjects
        If lo.ShowAutoFilter Then ClearFilter lo, lo.AutoFilter, filters, lo.Name & " 표"
    Next
    If ws.AutoFilterMode Then ClearFilter ws, ws.AutoFilter, filters, ws.Name & " 시트"
    ' 고급 필터는 조건을 읽을 수 없어 풀기만 한다.
    If ws.FilterMode Then
        ClearAdvancedFilter ws
        AddNote ws.Name & " 시트의 고급 필터를 풀었습니다. 필요하면 다시 걸어 주세요."
    End If
End Sub

' 선택한 칸이 표 안에 있으면 ShowAllData 가 실패한다. 그때는 표 밖의 마지막 열을 잠시 선택하고 원래 화면으로 되돌린다.
Private Sub ClearAdvancedFilter(ByVal ws As Worksheet)
    Dim oldSheet As Object, oldSelection As Object
    Dim oldRow As Long, oldColumn As Long
    On Error Resume Next
    ws.ShowAllData
    If ws.FilterMode Then
        Set oldSheet = ws.Parent.ActiveSheet
        ws.Activate
        Set oldSelection = Selection
        oldRow = ActiveWindow.ScrollRow
        oldColumn = ActiveWindow.ScrollColumn
        ws.Cells(1, ws.Columns.Count).Select
        ws.ShowAllData
        oldSelection.Select
        ActiveWindow.ScrollRow = oldRow
        ActiveWindow.ScrollColumn = oldColumn
        oldSheet.Activate
    End If
    On Error GoTo 0
    If ws.FilterMode Then Err.Raise 1009, , ws.Name & " 시트의 필터를 풀지 못해 값을 넣지 않았습니다. 데이터 탭의 지우기로 필터를 푼 뒤 다시 조회해 주세요."
End Sub

Private Sub ClearFilter(ByVal owner As Object, ByVal af As Excel.AutoFilter, ByVal filters As Collection, ByVal place As String)
    Dim i As Long
    Dim criteria As Variant
    If af Is Nothing Then Exit Sub
    If Not af.FilterMode Then Exit Sub
    For i = 1 To af.Filters.Count
        If af.Filters(i).On Then
            criteria = FilterCriteria(af.Filters(i))
            If IsEmpty(criteria) Then
                AddNote place & "의 " & af.Range.Cells(1, i).Text & " 필터를 풀었습니다. 다시 걸 수 없는 종류라 필요하면 직접 걸어 주세요."
            Else
                filters.Add Array(owner, i, criteria(0), criteria(1), criteria(2), place)
            End If
        End If
    Next
    af.ShowAllData
End Sub

' 다시 걸 수 있는 필터면 (조건 1, 종류, 조건 2), 아니면 Empty 다. 색, 상위 10개, 날짜 묶음 필터는 조건을 온전히 읽을 수 없다.
Private Function FilterCriteria(ByVal f As Excel.Filter) As Variant
    Dim kind As Long
    Dim first As Variant, second As Variant
    On Error Resume Next
    kind = f.Operator
    Err.Clear
    Select Case kind
        Case 0, xlFilterDynamic
            first = f.Criteria1
            If Err.Number <> 0 Then Exit Function
        Case xlAnd, xlOr
            first = f.Criteria1
            second = f.Criteria2
            If Err.Number <> 0 Then Exit Function
        Case xlFilterValues
            first = f.Criteria1
            If Err.Number <> 0 Then Exit Function
            second = f.Criteria2
            If Err.Number = 0 And Not IsEmpty(second) Then Exit Function
            second = Empty
        Case Else
            Exit Function
    End Select
    If IsEmpty(first) Then Exit Function
    FilterCriteria = Array(first, kind, second)
End Function

Private Sub RestoreFilters(ByVal filters As Collection)
    Dim item As Variant
    Dim area As Range
    For Each item In filters
        On Error Resume Next
        If TypeOf item(0) Is ListObject Then Set area = item(0).Range Else Set area = item(0).AutoFilter.Range
        If item(3) = 0 Then
            area.AutoFilter item(1), item(2)
        ElseIf IsEmpty(item(4)) Then
            area.AutoFilter item(1), item(2), item(3)
        Else
            area.AutoFilter item(1), item(2), item(3), item(4)
        End If
        If Err.Number <> 0 Then AddNote item(5) & "의 필터를 다시 걸지 못했습니다. 필요하면 직접 걸어 주세요."
        On Error GoTo 0
    Next
End Sub
