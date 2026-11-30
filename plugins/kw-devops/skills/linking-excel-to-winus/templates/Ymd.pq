(x as any) as text =>
    let
        Digits =
            if x is text then Text.Select(x, {"0".."9"})
            else if x is number then Text.From(x)
            else Date.ToText(Date.From(x), "yyyyMMdd")
    in
        if Text.Length(Digits) = 8 then Digits
        else error Error.Record("날짜 형식 오류", Text.From(x) & " 을 yyyymmdd 8자리로 바꿀 수 없음")
