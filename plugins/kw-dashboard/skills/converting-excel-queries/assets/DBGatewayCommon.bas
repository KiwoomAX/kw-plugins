Attribute VB_Name = "DBGatewayCommon"
Option Explicit

' DBGateway 등록 쿼리를 호출하고 응답을 배열로 바꾸는 공통 코드다. 어느 엑셀에서나 같으므로 고치지 않는다.
' 엑셀마다 다른 코드(조건 칸 읽기, 정렬, 표에 넣기)는 별도 모듈에 쓰고 아래 함수만 호출한다.
'   DBGatewayRows          쿼리 하나를 호출해 (행, 열) 배열로 돌려준다. 0행이면 Empty 다.
'   DBGatewayRowsByList    목록 인자의 값이 한도를 넘으면 나눠 호출하고 결과를 이어 붙인다
'   DBGatewayRowsByPeriod  기간이 한도를 넘으면 나눠 호출하고 결과를 날짜 순서대로 이어 붙인다
'   DBGatewayArg           값 하나를 받는 인자
'   DBGatewayListArg       목록을 받는 인자. 값은 쉼표로 구분한다
'   DBGatewayDate          날짜를 20260131 형식의 글자로 바꾼다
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
