Attribute VB_Name = "DBGatewayCommon"
Option Explicit

' DBGateway 등록 쿼리를 호출하고 응답을 배열로 바꾸는 공통 코드다. 어느 엑셀에서나 같으므로 고치지 않는다.
' 엑셀마다 다른 코드(조건 칸 읽기, 정렬, 표에 넣기)는 별도 모듈에 쓰고 아래 함수만 호출한다.
'   DBGatewayRows    쿼리 하나를 호출해 (행, 열) 배열로 돌려준다. 0행이면 Empty 다.
'   DBGatewayArg     값 하나를 받는 인자
'   DBGatewayListArg 목록을 받는 인자. 값은 쉼표로 구분한다
'   DBGatewayDate    날짜를 20260131 형식의 글자로 바꾼다
' 예: DBGatewayRows(12, DBGatewayListArg("codes", "001,002") & "," & DBGatewayArg("dt", "20260131"), "CODE,PRICE", False)
'
' 접근 키는 이 PC 의 환경 변수 KIWOOM_ACCESS_KEY 에서만 읽는다. 코드나 시트에 키를 적지 않는다.
' 실패하면 오류를 일으키고 다시 요청하지 않는다. 호출하는 쪽은 값을 모두 받은 뒤에만 시트를 바꾼다.

' 환경 변수 QUERY_GATEWAY_URL 이 있으면 그 주소를 쓴다.
Private Const DEFAULT_URL As String = "https://115.71.30.60/dbgateway"
' DBGateway 인증서는 회사 PC가 신뢰하는 기관에서 발급한 것이 아니라 확인하면 연결이 실패한다. 인증서 오류를 모두 무시한다.
Private Const IGNORE_CERT_ERRORS As Long = 13056
Private Const KEY_PAGE As String = "https://115.71.30.60/ax/access-key"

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
    DBGatewayRows = ParseRows(RequestReply(queryId, body), Split(columnNames, ","), queryId)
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

Private Function RequestReply(ByVal queryId As Long, ByVal body As String) As String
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
    http.Open "POST", url & "/winus/query/" & queryId, False
    http.Option(4) = IGNORE_CERT_ERRORS
    http.SetRequestHeader "Authorization", "Bearer " & accessKey
    http.SetRequestHeader "Content-Type", "application/json"
    http.Send body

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
    If http.Status <> 200 Then
        Err.Raise 1003, , "DBGateway가 조회 id " & queryId & " 요청을 거절했습니다(" & http.Status & ")." & vbLf & Left(reply, 500)
    End If
    RequestReply = reply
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
