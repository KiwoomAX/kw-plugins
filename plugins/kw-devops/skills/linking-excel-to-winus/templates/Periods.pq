(fromDate as date, toDate as date, maxDays as number) as list =>
    List.Generate(
        () => fromDate,
        each _ <= toDate,
        each Date.AddDays(_, maxDays + 1),
        each [from = Ymd(_), to = Ymd(List.Min({Date.AddDays(_, maxDays), toDate}))])
