// 날짜별로 쌓이는 데이터를 이어 받는 틀. 꺾쇠 두 겹으로 감싼 자리를 모두 채운다.
// 시트에 불러 둔 자기 결과 표를 읽고, 그 표에 없는 날짜만 받아 붙인다. 시작일을 앞당기면 앞쪽 기간만 더 받는다.
let
    QueryId = <<쿼리 id>>,
    // 상세 기간 줄의 최대 일수. 기간을 이 일수 이하로 나눠 부른다.
    MaxDays = <<상세 기간 줄의 최대 일수>>,
    // 결과에서 날짜가 든 열. 등록된 SQL의 열 별칭으로 확인한다.
    DateColumn = "<<결과에서 날짜가 든 열>>",
    // 요청의 "언제부터". 요청에 없으면 묻는다.
    StartDate = <<#date(2024, 1, 1) 처럼 요청의 시작일>>,
    EndDate = <<지금까지면 DateTime.Date(DateTime.LocalNow()), 고정 날짜까지면 #date(…)>>,
    // 이미 받은 날 중 다시 받아 덮어쓸 최근 날 수. 정하는 법은 query-files.md 「원본 부하」.
    Overlap = <<다시 받을 지난 날 수>>,
    // 스크립트가 쿼리 이름으로 표를 만들므로 쿼리 이름과 같게 둔다.
    TableName = "<<이 쿼리 이름>>",
    Fetch = (fromDate as date, toDate as date) as table =>
        Table.Combine(List.Transform(Periods(fromDate, toDate, MaxDays),
            each Gateway(QueryId, [<<기간 인자 밖의 인자>>, from_dt = _[from], to_dt = _[to]]))),
    YmdToDate = (t as text) as date =>
        #date(Number.From(Text.Start(t, 4)), Number.From(Text.Middle(t, 4, 2)), Number.From(Text.End(t, 2))),
    Old = try Excel.CurrentWorkbook(){[Name = TableName]}[Content] otherwise null,
    // 표로 불러오기 직전의 빈 표에는 결과 열이 없다. 결과 열과 날짜가 있는 행이 있어야 쌓인 표로 본다.
    HasOld = Old <> null and Table.HasColumns(Old, DateColumn)
        and not Table.IsEmpty(Table.SelectRows(Old, each Record.Field(_, DateColumn) <> null)),
    Dates = if HasOld then List.Transform(Table.Column(Old, DateColumn), Text.From) else {},
    FirstDate = if HasOld then YmdToDate(List.Min(Dates)) else null,
    NewFrom = if HasOld then Date.AddDays(YmdToDate(List.Max(Dates)), 1 - Overlap) else StartDate,
    Earlier = if HasOld and StartDate < FirstDate then {Fetch(StartDate, Date.AddDays(FirstDate, -1))} else {},
    Later = if NewFrom <= EndDate then {Fetch(NewFrom, EndDate)} else {},
    Kept = if HasOld then {Table.SelectRows(Old, each Text.From(Record.Field(_, DateColumn)) < Ymd(NewFrom))} else {},
    Result = if List.IsEmpty(Earlier) and List.IsEmpty(Later) then Old else Table.Combine(Earlier & Kept & Later)
in
    Result
