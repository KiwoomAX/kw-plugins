(name as text) as list =>
    List.RemoveMatchingItems(List.RemoveNulls(Excel.CurrentWorkbook(){[Name = name]}[Content][Column1]), {""})
