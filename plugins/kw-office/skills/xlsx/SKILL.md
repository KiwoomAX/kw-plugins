---
name: xlsx
description: 엑셀(.xlsx)을 읽거나 만들 때 document-skills:xlsx와 함께 반드시 연다. 셀 글자 크기를 11로 두는 규칙과, 수식 값이 필요할 때 엑셀 프로그램을 부르는 대신 무엇을 하는지가 여기 있다. **엑셀을 COM으로 부르기 전에는 증상이 보이지 않아도 반드시 연다** — 잘못 실행하면 사용자가 열어 둔 무관한 문서가 저장 확인 창도 없이 닫힐 수 있다. 엑셀로 열 CSV의 인코딩은 common에 있다.
---

# 엑셀을 만들 때

**`common` 을 함께 본다.** 파일을 열고 쓸 때의 인코딩과, 어떤 형식이 바로
읽히는지가 거기 있다.

일반적인 엑셀 다루기는 `document-skills:xlsx` 에 있다. 여기는 이 PC에서 그 기본값이 틀리거나
그 도구가 없는 자리만 적는다.

## 읽기만 하면 되는 일에 엑셀 프로그램을 실행하지 않는다

`openpyxl` 과 `pandas` 로 파일을 직접 읽으면 되고, 그러면 사용자가 쓰고 있는 엑셀에는 아무 일도
일어나지 않는다. 프로그램을 잘못 실행하면 사용자가 열어 둔 문서가 위험해진다. 왜 그런지와 어느
프로그램에 같은 위험이 있는지는 `common` 의 「오피스 프로그램을 COM 으로 실행할
때」에 있다.

| 하려는 일 | 어떻게 하나 |
|---|---|
| 값·서식·시트 구조를 읽는다 | `openpyxl` 로 파일을 직접 연다. 프로그램을 실행하지 않는다 |
| 새 파일을 만들거나 시트를 고친다 | `openpyxl` 로 쓴다. 원본을 직접 덮어쓰지 않는다 |
| 수식을 실제로 계산시켜야 한다 | 아래 COM 예제를 쓴다. 검사를 빼지 않는다 |

### 수식 값이 필요할 때

openpyxl 은 수식을 **계산하지 않는다.** 그냥 열면 `=SUM(A1:A9)` 라는 글자가 나오고,
`data_only=True` 로 열면 **엑셀이 마지막으로 저장하면서 넣어 둔 값**이 나온다. 그 파일을
엑셀로 한 번도 연 적이 없거나 내가 openpyxl 로 만든 파일이면 그 자리가 `None` 이다.

```python
from openpyxl import load_workbook

wb = load_workbook(path, data_only=True)   # 엑셀이 저장해 둔 계산 결과를 읽는다
ws = wb.active
print(ws["B10"].value)                      # None 이면 계산된 적이 없는 파일이다
```

`None` 이 나왔다고 곧바로 COM 으로 넘어가지 마라. 사용자에게 그 파일을 엑셀로 한 번 열었다
저장해 달라고 하면 값이 박힌다. 그쪽이 사용자의 다른 문서를 위험에 빠뜨리지 않는다.

### COM 을 꼭 써야 한다면

앞 절의 방법으로도 수식 값을 얻지 못해 COM 을 쓰게 되면 아래 예제를 쓴다. 사용자의 엑셀이 켜져 있어도 숨긴 엑셀을
새로 실행하므로 닫아 달라고 하지 않아도 된다. 지킬 조건과 이유는 `common` 의 「엑셀이 실행 중일 때 지킬 조건」에 있다.
검사를 빼고 일부만 옮겨 쓰지 않는다. 파이썬에서는 `Dispatch` 가 아니라 `DispatchEx` 를 쓰고 같은 조건을 지킨다.

공식 `document-skills:xlsx` 의 `recalc.py` 는 LibreOffice 로 계산한 결과를 파일에 다시 쓴다. LibreOffice 가 없는 PC 에서는
실패하고, 있는 PC 에서도 매크로와 차트가 달라질 수 있으므로 사용자의 기존 파일에 쓰지 않는다(`common` 의
「LibreOffice 를 쓸 때」).

계산은 `CalculateFullRebuild()`, 오류 값은 수식 셀 중 오류인 셀만 고르는 `SpecialCells(-4123, 16)` 으로 본다. 표시
문자열로 오류를 판정하지 않는다. 열이 좁으면 숫자도 `####` 으로 보인다. 계산 결과를 파일로 남겨야 할 때만 `$out` 에
스크래치패드의 새 경로를 주고, 확장자는 원본과 같게 한다(`.xlsm` 은 `.xlsm`).

매크로를 끄고 계산하므로 VBA 사용자 정의 함수와 블룸버그 같은 추가 기능 함수는 `#NAME?` 같은 오류로 나올 수 있다.
이 오류를 파일의 오류로 보고하지 않는다. 그 셀과 그 셀을 참조하는 셀은 사용자의 엑셀에서 확인하게 한다.

```powershell
$ErrorActionPreference = 'Stop'   # 확인하다가 오류가 나면 다음 줄로 넘어가지 않고 멈춘다
# 새로 실행된 엑셀인지 확인한다. 아니면 사용자의 엑셀일 수 있으므로 아무것도 하지 않고 멈춘다.
$before = @(Get-Process EXCEL -ErrorAction SilentlyContinue | ForEach-Object Id)
$excel = New-Object -ComObject Excel.Application
$ours = @(Get-Process EXCEL -ErrorAction SilentlyContinue | ForEach-Object Id | Where-Object { $before -notcontains $_ })
if ($ours.Count -ne 1 -or $excel.Workbooks.Count -ne 0) {
    [void][Runtime.InteropServices.Marshal]::ReleaseComObject($excel)   # Quit 하지 않는다
    throw "새 엑셀인지 확인하지 못했습니다. 잠시 뒤 다시 실행하고, 되풀이되면 사용자에게 엑셀을 저장하고 닫아 달라고 요청하십시오."
}

$wb = $null; $links = $null
try {
    $links = $excel.AskToUpdateLinks      # 엑셀이 끝난 뒤에도 남는 설정이라 되돌린다
    $excel.Visible = $false
    $excel.DisplayAlerts = $false
    if ($null -ne $links) { $excel.AskToUpdateLinks = $false }
    $excel.EnableEvents = $false
    $excel.AutomationSecurity = 3         # 매크로를 실행하지 않는다
    $wb = $excel.Workbooks.Open($path, 0, $true)   # 연결 업데이트 없이, 읽기 전용
    $excel.CalculateFullRebuild()
    foreach ($s in $wb.Worksheets) {
        # 보호된 시트는 오류 셀을 고르지 못한다. 통과로 보지 않고 확인하지 못했다고 알린다.
        if ($s.ProtectContents) { "확인 못 함(보호된 시트): $($s.Name)"; continue }
        # -4123 은 수식 셀, 16 은 오류 값이다. 해당 셀이 없으면 예외가 난다.
        try { $e = $s.UsedRange.SpecialCells(-4123, 16) } catch { $e = $null }
        if ($e) { "오류: $($s.Name)!$($e.Address(0,0))" }
    }
    if ($out) {
        # DisplayAlerts 가 꺼져 있어 이미 있는 파일을 묻지 않고 덮어쓰므로 먼저 확인한다.
        if (Test-Path -LiteralPath $out) { throw "이미 있는 파일입니다: $out" }
        $wb.SaveAs($out)
    }
} finally {
    if ($wb) { try { $wb.Close($false) } catch { "직접 연 문서를 닫지 못함: $($_.Exception.Message)" } }
    if ($null -ne $links) { try { $excel.AskToUpdateLinks = $links } catch { "연결 업데이트 설정을 되돌리지 못함" } }
    # 문서 수를 실제로 읽어 0일 때만 종료한다. 읽지 못한 것을 0으로 보지 않는다.
    $left = $null; $quit = $false
    try { $left = $excel.Workbooks.Count } catch { }
    if ($null -ne $left -and $left -eq 0) {
        # 수를 읽은 직후 사용자가 문서를 열 수도 있다. 알림을 켜 두면 저장할지 묻는다.
        try { $excel.DisplayAlerts = $true; $excel.Quit(); $quit = $true } catch { }
    }
    if (-not $quit) {
        # 숨긴 채 연결을 놓으면 엑셀이 문서와 함께 종료될 수 있다. UserControl 을 켜서 사용자에게 넘긴다.
        # 사용자가 셀을 입력하는 중이면 엑셀이 거절하므로 잠시 되풀이한다.
        $shown = $false
        foreach ($n in 1..30) {
            try {
                $excel.DisplayAlerts = $true; $excel.EnableEvents = $true
                $excel.Visible = $true; $excel.UserControl = $true
                $shown = $true; break
            } catch { Start-Sleep -Seconds 1 }
        }
        "작업용 엑셀(프로세스 번호 $($ours[0]))에 다른 문서가 있거나, 문서 수를 읽지 못했거나, 종료 요청이 거절돼 종료하지 않음. 화면에 표시됨: $shown. 사용자에게 알린다."
        if (-not $shown) { "방금 연 문서가 화면에 없으면 다시 열어 저장 상태를 확인하라고 사용자에게 알린다." }
    }
    $e = $null; $s = $null; $wb = $null
    [void][Runtime.InteropServices.Marshal]::ReleaseComObject($excel); $excel = $null
    [GC]::Collect(); [GC]::WaitForPendingFinalizers()
    if ($quit) {
        # 강제로 종료하지 않고, 남아 있으면 알린다.
        Wait-Process -Id $ours[0] -Timeout 15 -ErrorAction SilentlyContinue
        if (Get-Process -Id $ours[0] -ErrorAction SilentlyContinue) { "작업용 엑셀(프로세스 번호 $($ours[0]))이 아직 끝나지 않음. 사용자에게 알린다." }
    }
}
```

### 열려 있는 파일을 덮어쓰지 마라

사용자가 엑셀로 열어 둔 파일을 openpyxl 로 덮어쓰면 엑셀이 그 충격을 견디지 못하고 중단된다.
내 컴퓨터 디스크라면 윈도가 "다른 프로그램이 쓰는 중"이라며 막아 주지만, **`\\cifs\...` 같은
네트워크 공유는 잠금이 헐거워서 막아 주지 않는다.** 사내 파일은 대개 공유 드라이브에 있으므로
이 보호막이 없다고 보는 편이 맞다.

열려 있는지는 잠금 파일로 안다. 엑셀은 문서를 열면 같은 폴더에 `~$` 를 붙인 숨김 파일을 만든다.

```python
import os

lock = os.path.join(os.path.dirname(path), "~$" + os.path.basename(path))
if os.path.exists(lock):
    raise SystemExit("이 파일은 지금 열려 있다. 사용자에게 닫아 달라고 알린다.")
```

결과물은 원본을 직접 고치지 말고 **스크래치패드에 새 파일로 만들어 보여 준 뒤 옮긴다.**
원본이 열려 있어도 사고가 없고, 결과가 잘못돼도 되돌릴 수 있다.

## 엑셀을 만들 때 항상 지킬 것

셀 글자 크기는 **11**로 둔다. 엑셀의 기본값이 11이고, `openpyxl`이 새로 만드는 통합 문서의
`Normal` 스타일도 11이다. 셀마다 크기를 따로 지정하지 않는다. 지정해야 하는 자리가 있어도
11로 적는다. 머리글을 돋보이게 하려면 크기가 아니라 굵기와 채우기 색으로 한다. 글꼴 이름은
이 규칙이 다루지 않는다.

```python
from openpyxl.styles import Font
ws["A1"].font = Font(bold=True)             # 크기를 적지 않는다. 11을 물려받는다
ws["A1"].font = Font(size=11, bold=True)    # 적어야 한다면 11이다
```
