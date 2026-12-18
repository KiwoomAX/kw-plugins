---
name: converting-excel-queries
description: Use when an employee wants an Excel workbook that reads a company DB directly through a DB account (ODBC query tables) to read the same data through DBGateway with a VBA macro instead. Triggers on 엑셀 매크로 전환 · 엑셀 DB 직접 접속 없애기 · 엑셀 쿼리를 DBGateway로 바꾸기 · 엑셀 조회를 매크로로 바꾸기.
disable-model-invocation: true
---

# converting-excel-queries

엑셀이 DB 계정으로 직접 받던 값을 DBGateway 조회 매크로로 받게 바꾼다. 원본은 수정하지 않고 `<원본 이름>_매크로전환.xlsm`을 같은 폴더에 만든다. 시트 구성과 수식은 그대로 두고 값을 받아 오는 방법만 바꾼다.

## 지킬 조건

- 값이 같은지 확인하지 못한 연결은 삭제하지 않는다. 전환본에 그대로 남기고 이유를 알린다.
- 업무를 알아야 정할 수 있는 내용은 사용자에게 묻고, 권장 방법을 먼저 보인다. 질문은 한 번에 하나만 한다.
- DBGateway 요청이 실패하면 다시 보내지 않는다. 응답 내용을 사용자에게 알리고 멈춘다.
- 사용자가 켠 엑셀은 종료하지 않는다. 닫아야 하면 사용자에게 요청한다.
- 접근 키, DB 계정, 비밀번호를 대화, 코드, 시트, 파일에 적지 않는다.

## 명령

PowerShell에서 실행한다. `<스킬>`은 이 SKILL.md가 있는 폴더다. 계획, 매크로, 결과 파일은 `%TEMP%\excel-convert\<엑셀 이름>\`에 만들고 최종 확인 뒤 삭제한다.

```powershell
# 탐색
uv run --system-certs --no-project --with-requirements "<스킬>\..\extracting-excel-queries\scripts\requirements.txt" python "<스킬>\scripts\inspect_usage.py" "<원본>" --out "<작업 폴더>\usage.json"
# 매크로 넣기
powershell -NoProfile -ExecutionPolicy Bypass -File "<스킬>\scripts\convert.ps1" -Action install -Plan "<작업 폴더>\plan.json"
# 시험. -Tests 를 빼면 계획의 시험을 모두 차례로 실행한다
powershell -NoProfile -ExecutionPolicy Bypass -File "<스킬>\scripts\convert.ps1" -Action test -Plan "<작업 폴더>\plan.json" -TestCopy "<작업 폴더>\same.xlsm" -Tests "같은 조건"
# 비교
uv run --system-certs --no-project --with-requirements "<스킬>\..\extracting-excel-queries\scripts\requirements.txt" python "<스킬>\scripts\compare.py" "<원본>" "<작업 폴더>\same.xlsm" --key "표 이름=열1,열2" --out "<작업 폴더>\compare.json"
# 연결 삭제. 이름이 여러 개면 | 로 구분한다
powershell -NoProfile -ExecutionPolicy Bypass -File "<스킬>\scripts\convert.ps1" -Action unlink -Plan "<작업 폴더>\plan.json" -Connections "연결 이름|다른 연결 이름"
# 보안 설정과 켜진 엑셀 확인
powershell -NoProfile -ExecutionPolicy Bypass -File "<스킬>\scripts\convert.ps1" -Action check
```

| 종료 코드 | 클로드의 행동 |
|---|---|
| 0 | 다음 단계로 진행한다 |
| 1 | 출력된 안내를 사용자에게 알리고 멈춘다 |
| 2 | 시작하기 전에 멈췄다. 출력된 이유를 해결한 뒤 다시 실행한다 |
| 3 | `convert.ps1`이면 작업이 실패했고 전환본은 그대로다. `inspect_usage.py`면 전환할 수 없는 파일이다. `compare.py`면 다른 값이 있다 |
| 4 | 시험한 매크로가 실패했다. `result-test.json`을 보고 매크로를 고친다 |
| 5 | 보안 설정을 켜도 되는지 사용자에게 승인받아야 한다(7단계) |
| 6 | 보안 설정을 원래 값으로 되돌리지 못했다. 켜진 엑셀을 모두 닫게 한 뒤 `check`로 확인하고, 아직 켜져 있으면 사용자에게 알린다 |

## 1. 시작

사용자가 첨부하거나 경로를 준 엑셀을 대상으로 한다. 없으면 엑셀을 첨부해 달라고 한다. 여러 개면 탐색은 함께 하고 전환은 하나씩 끝낸다.

같은 폴더에 `HANDOFF-<엑셀 이름>.md`가 있으면 이어서 하는 작업이다. 그 파일을 읽고 남은 연결만 4단계부터 진행한다. 이미 정한 내용은 다시 묻지 않는다.

## 2. 접근 키

엑셀은 Windows 환경 변수에서 키를 읽는다. 아래 명령으로 등록 여부만 확인하고 키 값은 출력하지 않는다.

```powershell
[string][Environment]::GetEnvironmentVariable('KIWOOM_ACCESS_KEY', 'User') -like 'kwam_*'
```

`False`거나 조회에서 401로 거절되면 `kw-devops` 플러그인의 `searching-winus` 스킬을 열고 그 `access-key.md` 순서로 등록을 돕는다. 그 스킬이 없으면 AX팀에 설치를 문의하라고 안내하고 멈춘다.

## 3. 탐색

`inspect_usage.py`로 연결마다 SQL, 조회 조건 칸, 결과 표, 결과를 참조하는 수식과 피벗을 찾는다.

- `queries`가 비어 있으면 전환할 조회가 없다고 알리고 끝낸다.
- `blocked`가 있으면 이유(열기 암호, 매크로 프로젝트 암호, 파일 형식)를 알리고 멈춘다.
- `not_converted`의 매크로 안 SQL, 파워쿼리, OLE DB 연결은 이 스킬이 바꾸지 않는다. 무엇이 남는지 종류와 위치를 알린다.
- DB 계정으로 직접 접속하는 조회는 어느 시스템의 데이터인지 구분하지 않고 모두 전환 대상으로 본다.

찾은 조회를 표로 보인다. 열은 연결 이름, 무엇을 조회하는지, 조건 칸, 결과 시트, 결과를 사용하는 곳이다.

## 4. 등록 쿼리 확인

`searching-winus`로 연결마다 SQL이 읽는 테이블을 모두 사용하는 등록 쿼리를 찾는다. 이름이나 설명만으로 정하지 않고, 엑셀에 저장된 조건(`saved_value`)으로 한 번 조회해 저장된 값과 비교한다. 조건을 바꿔 가며 여러 번 조회하지 않는다. 날짜별로 쌓이는 결과(시계열 데이터)면 저장된 값의 마지막 날짜를 끝으로 한 최근 기간만 한 번 조회해 비교한다. 기간은 쿼리 한 번에 받을 수 있는 한도 안에서 정한다.

| 판정 | 기준 | 다음 |
|---|---|---|
| 같음 | 필요한 열이 모두 있고 행과 값이 같다 | 전환한다 |
| 일부 다름 | 행은 같고 값 일부가 다르다 | 다른 값과 날짜를 보이고 이 쿼리를 사용할지 묻는다 |
| 쿼리 없음 | 필요한 열이나 조건이 없거나 행이 다르다 | 5단계 |
| 확인 불가 | 저장된 값이 0행이거나 조건을 알 수 없다 | 확인하지 못했다고 알리고, 비교할 조건을 묻는다 |

원본을 저장한 뒤 DB 값이 바뀌면 최근 날짜만 다를 수 있다. 다른 행이 최근 날짜에 모여 있는지 함께 알린다.

## 5. 쿼리 등록 요청

등록 쿼리가 없는 SQL마다 문의 초안을 작업 폴더에 쓰고, 사용자가 AX 지원 문의 화면(`https://115.71.30.60/ax/`)에 직접 올리게 한다. 문의 유형은 "데이터 조회 요청 (화면·엑셀·테이블)"이다. 초안에는 다음 내용을 적는다.

- 엑셀 이름과 조회하는 내용, 사용하는 업무
- SQL과 조건마다 들어가는 값의 예
- 필요한 결과 열
- 확인한 등록 쿼리의 조회 id와 맞지 않는 이유

등록을 기다리는 동안 등록 쿼리가 있는 연결은 6단계부터 진행한다.

## 6. 사용자 결정

해당하는 항목만 묻는다.

| 상황 | 권장 방법 |
|---|---|
| 조회 조건(날짜, 펀드코드 등) 칸이 있다 | 조건을 바꾸면 자동으로 조회하고, 같은 조건으로 다시 조회할 버튼도 둔다 |
| 조건 여러 개를 차례로 바꾼다 | 마지막에 바꾸는 칸에서만 자동으로 조회한다 |
| 조건 칸이 없다 | 버튼을 눌러 조회한다 |
| 날짜별로 쌓이는 결과를 매번 전체 기간 받던 엑셀이다 | 마지막 날짜 다음 날부터 받는다. 지난 값이 나중에 수정되는 자료면 며칠을 겹쳐 다시 받을지 묻는다. 매번 전체 기간을 다시 받는 방법은 권하지 않는다. 사용자가 원하면 버튼 한 번의 요청 횟수와 걸리는 시간을 알린 뒤 따른다 |
| 켤 때마다 자동으로 조회하던 엑셀이다(`refresh_on_open`) | 조건을 바꾸거나 버튼을 누를 때 조회한다. 보기만 하는 사람은 접근 키가 없어도 된다 |
| 결과를 참조하는 곳이 없다(`in_use`가 `false`) | 시트를 직접 보는 사람이 있는지 묻는다. 없으면 연결만 삭제하고 시트와 값은 남긴다 |
| 원본에 오류가 있다(`existing_errors`) | 전환하면서 고치지 않는다. 위치와 원인을 알리고 고칠지 묻는다 |

`notes`에 `INDIRECT`나 `OFFSET`이 있으면 참조하는 곳을 모두 찾지 못했을 수 있다. 이때는 `in_use`가 `false`여도 참조가 없다고 단정하지 않는다.

## 7. 전환

1. [macro-guide.md](macro-guide.md)를 읽고 매크로를 쓴다. 파일은 UTF-8로 저장한다.
2. 계획 파일 `plan.json`을 쓴다. 경로와 이름은 예다.

   ```json
   {
     "source": "C:\\업무\\과일 매출.xlsx",
     "output": "C:\\업무\\과일 매출_매크로전환.xlsm",
     "modules": [{ "name": "FruitSales", "file": "FruitSales.bas" }],
     "sheet_events": [{ "sheet": "조건", "file": "condition-sheet.txt" }],
     "buttons": [{ "sheet": "조건", "cell": "D1", "name": "btnUpdateFruit", "caption": "매출 조회", "macro": "UpdateFruit" }],
     "tests": [
       { "name": "같은 조건", "run": "UpdateFruit" },
       { "name": "다른 날짜", "set": [{ "sheet": "조건", "cell": "B1", "value": "20300103" }] },
       { "name": "없는 날짜", "set": [{ "sheet": "조건", "cell": "B1", "value": "20301399" }], "expect_failure": true }
     ]
   }
   ```

3. 보안 설정을 승인받는다. 매크로를 넣으려면 엑셀의 "VBA 프로젝트 개체 모델에 안전하게 액세스"를 잠시 켜야 한다고 알리고, 승인하면 `install`에 `-AllowVbaAccess`를 붙인다. 스크립트가 끝나면서 원래 값으로 되돌린다.
4. `install`을 실행한다. 여러 번 실행하면 같은 이름의 매크로와 버튼을 바꿔 넣는다.
5. `test`를 "같은 조건"만으로 실행하고 `compare.py`로 원본과 비교한다. `--key`에는 조회 결과 표마다 행을 구분하는 열을 적는다.
6. `test`를 다른 조건과 잘못된 조건으로 실행한다. 시험 사본은 5번과 다른 이름으로 만든다. 다른 조건은 연결마다 하나만 하고, 시계열 데이터면 기준일을 며칠만 뒤로 옮겨 적은 행만 받게 한다. 잘못된 조건은 요청하기 전에 멈추는 조건(빈칸, 없는 날짜)으로만 하고, 이전 값이 남는지 확인한다. 자동 조회가 걸린 칸에 값을 넣는 시험에는 `run`을 함께 적지 않는다.
7. 값이 같은 연결을 `unlink`로 삭제한다. 사용자가 사용하기로 한 "일부 다름" 연결도 삭제한다.

비교 결과는 다음과 같이 본다.

- **값 형식이 다름:** 매크로를 고친다. 날짜나 코드가 글자에서 숫자로 바뀌면 다른 수식이 값을 찾지 못한다.
- **행 순서가 다름:** 원본 SQL의 정렬 순서로 고친다.
- **새로 생긴 오류:** 블룸버그 같은 추가 기능 함수는 스크립트가 켠 엑셀에서 계산되지 않아 오류로 보인다. 그 함수를 쓰는 칸과 그 칸을 참조하는 칸은 사용자가 평소 쓰는 엑셀에서 확인하게 한다. 나머지는 매크로를 고친다.
- **오늘 날짜로 계산하는 수식:** `TODAY` 같은 함수 때문에 다른 값은 전환과 관계없다.

## 8. 등록을 기다리는 연결이 있을 때

전환본과 같은 폴더에 `HANDOFF-<엑셀 이름>.md`를 만들고, 등록이 끝나면 같은 엑셀로 이 스킬을 다시 실행하라고 알린다. 파일에는 아래 항목만 적는다.

- 원본과 전환본의 이름
- 연결마다 상태(전환 완료, 등록 대기, 확인 불가)와 조회 id
- 사용자가 결정한 내용
- 남은 작업과 올린 문의의 제목

모든 연결을 끝내면 이 파일을 삭제한다.

## 9. 최종 확인

사용자에게 전환본을 켜서 확인해 달라고 하고 아래 내용을 알린다.

- 전환한 조회와 조회 id, 남은 연결
- 원본과 다른 값과 이유
- 새로 생긴 버튼과 자동으로 조회되는 칸
- 처음 켤 때 "콘텐츠 사용"을 눌러야 매크로가 실행된다는 점
- 조회하는 사람은 각자 접근 키가 필요하고, 보기만 하는 사람은 필요 없다는 점
- 이 엑셀을 참조하는 다른 파일이 있으면 이름과 형식이 바뀌었으므로 연결을 다시 설정해야 한다는 점

사용자가 확인하면 작업 폴더를 삭제한다. `convert.ps1 -Action check`로 보안 설정이 꺼져 있는지도 확인한다. 작업 전부터 켜져 있었다면 그대로 둔다.
