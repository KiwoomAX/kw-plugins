(name as text) as any =>
    let
        Found = try Excel.CurrentWorkbook(){[Name = name]}[Content]
    in
        if Found[HasError] then
            error Error.Record("이름 정의 없음", name & " 이름의 셀 없음. 「설정」 시트에 그 이름의 셀이 있어야 함")
        else
            Found[Value]{0}[Column1]
