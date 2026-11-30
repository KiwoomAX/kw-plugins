(id as number, args as record, optional options as nullable record) as table =>
let
    GatewayUrl = "{{GATEWAY_URL}}",
    KeyPage = "http://192.7.9.45:3000/#access-key",
    // 키를 파일에 두기로 했으면 접근키파일 셀에 그 경로가 있다. 없으면 접근키 셀을 읽는다.
    KeyFile = try Cell("접근키파일") otherwise null,
    FromFile = try Text.FromBinary(File.Contents(Text.From(KeyFile)), TextEncoding.Utf8),
    RawKey =
        if KeyFile = null then Cell("접근키")
        else if FromFile[HasError] then
            error Error.Record("키 파일 없음", Text.From(KeyFile) & " 을 읽지 못함. 키 파일은 키 주인의 PC 에만 있음. 자기 키로 쓰려면 클로드에게 다시 설치를 요청")
        else FromFile[Value],
    Key =
        if RawKey = null or Text.Trim(Text.From(RawKey)) = "" then
            error Error.Record("접근 키 없음", "접근키 셀이나 키 파일이 비어 있음. " & KeyPage & " 에서 발급한 키를 접근키 셀에 붙여 넣거나 클로드에게 다시 설치를 요청")
        else
            Text.Trim(Text.From(RawKey)),
    Body = Record.Combine({[args = args], if options = null then [] else options}),
    Response = Web.Contents(GatewayUrl, [
        RelativePath = "winus/query/" & Text.From(id),
        Headers = [Authorization = "Bearer " & Key, #"Content-Type" = "application/json"],
        Content = Json.FromValue(Body),
        Timeout = #duration(0, 0, 2, 0),
        // 이 목록이 없으면 거절 응답의 본문이 버려져 「웹 요청 실패」만 보인다.
        ManualStatusHandling = {400, 401, 404, 405, 422, 429, 500, 502, 503, 504}
    ]),
    Meta = Value.Metadata(Response),
    Status = Meta[Response.Status],
    Parsed = try Json.Document(Response, TextEncoding.Utf8) otherwise null,
    Columns = List.Transform(Parsed[columns], Text.From),
    Rows = Parsed[rows],
    Code = if Parsed is record then Record.FieldOrDefault(Parsed, "code", null) else null,
    RawDetail = if Parsed is record then Record.FieldOrDefault(Parsed, "detail", null) else null,
    Detail =
        if RawDetail is list then
            Text.Combine(List.Transform(RawDetail, each Text.Combine(List.Transform(_[loc], Text.From), ".") & ": " & _[msg]), "; ")
        else if RawDetail = null then "응답 본문 없음"
        else Text.From(RawDetail),
    RetryAfter = Record.FieldOrDefault(Record.FieldOrDefault(Meta, "Headers", []), "Retry-After", null),
    Hint =
        if Status = 401 then " / 접근 키(접근키 셀이나 키 파일)를 확인하고, 그래도 거절되면 " & KeyPage & " 에서 재발급"
        else if Status = 422 then " / 인자 값을 Ymd·FundCode·Text.From 으로 텍스트로 바꿔 보내기"
        else if RetryAfter <> null then " / " & RetryAfter & "초 뒤 다시 새로 고침"
        else "",
    Reason = "DBGateway 쿼리 " & Text.From(id) & " 거절(" & Text.From(Status) & (if Code = null then "" else ", " & Code) & ")",
    Result =
        if Status <> 200 then error Error.Record(Reason, Detail & Hint)
        else if List.IsEmpty(Rows) then #table(Columns, {})
        else Table.FromRecords(Rows, Columns, MissingField.UseNull)
in
    Result
