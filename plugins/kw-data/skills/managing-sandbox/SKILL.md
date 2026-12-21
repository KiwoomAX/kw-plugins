---
name: managing-sandbox
description: AX팀 데이터베이스의 샌드박스(kw_sandbox)에 테이블을 만들거나, 데이터를 저장·수정·삭제할 때 연다. 대시보드나 업무 도구가 여러 사람과 함께 쓸 데이터를 둘 곳이 필요할 때, "샌드박스에 테이블 만들어 줘"·"이 데이터를 DB에 저장"·"우리 본부 테이블 목록"·"/sandbox 호출 코드" 같은 말이 나올 때, DBGateway 샌드박스가 거절할 때 연다. WINUS 데이터 조회는 searching-winus 가 맡는다.
---

# managing-sandbox

샌드박스는 AX팀 데이터베이스 `kw_sandbox` 안의 본부별 공간이다. 직원은 자기 본부 스키마(예: 경영전략본부는 `BS`)에 테이블을 만들고, 같은 본부 사람과 함께 행을 조회·삽입·수정·삭제한다. 팀 전용 스키마가 있는 팀은 그 스키마도 쓴다. 다른 본부의 테이블은 DBGateway 와 데이터베이스가 2번 차단한다.

이 문서는 클로드가 대화 중에 스크립트로 작업할 때의 규칙이다. 서비스 백엔드 코드에서 샌드박스를 호출할 때는 [backend.md](backend.md) 를 먼저 읽는다. 서버에는 접근 키를 넣지 않고, 화면을 쓰는 사람의 로그인 토큰을 넣는다.

알고 써야 할 점은 다음과 같다.
- 테이블의 주인은 만든 사람이 아니라 본부다. 같은 본부 사람은 누가 만든 테이블이든 삭제하고, 비우고, 이름을 바꿀 수 있다.
- 삭제한 데이터를 되돌리는 기능은 없다. 누가 무엇을 했는지는 DBGateway 의 작업 기록에만 남는다.
- 같은 스키마의 테이블끼리 외래키로 이어 둘 수 있다. 삭제 동작이 `cascade` 인 외래키는, 가리켜지는 행을 삭제하면 그 행을 가리키는 행도 함께 삭제한다.
- 평문 SQL 은 보낼 수 없다. 요청은 정해진 모양의 JSON 이고, DBGateway 가 문장을 만든다.

> 이 문서와 DBGateway 의 실제 응답이 다르면 맞춰 해석하지 말고 사용자에게 알린다.

## 접근 키

샌드박스는 searching-winus 와 같은 접근 키(환경 변수 `KIWOOM_ACCESS_KEY`)를 쓴다. 주소·접근 키·사내 인증서는 이 플러그인의 `gateway.py` 에서 얻는다([gateway.md](../../reference/gateway.md)). 키가 없거나 DBGateway 가 키를 거절하면 스크립트가 멈추고, `조치` 줄이 할 일과 읽을 문서(searching-winus 의 [access-key.md](../searching-winus/access-key.md))를 알려 준다. 클로드는 그 문서의 순서대로 발급과 등록을 안내한다.

## 명령

명령은 모두 `python "${CLAUDE_SKILL_DIR}/scripts/sandbox.py" <하위 명령>` 형태다. 요청 내용은 클로드가 Write 도구로 임시 파일에 JSON 으로 쓰고 그 경로를 전달한다. PowerShell 이 명령 안의 큰따옴표와 한글을 깨뜨리므로 명령 안에 JSON 을 적지 않는다.

```
python "${CLAUDE_SKILL_DIR}/scripts/sandbox.py" schemas
python "${CLAUDE_SKILL_DIR}/scripts/sandbox.py" tables --schema <스키마>
python "${CLAUDE_SKILL_DIR}/scripts/sandbox.py" describe --schema <스키마> --table <테이블>
python "${CLAUDE_SKILL_DIR}/scripts/sandbox.py" select --request <파일> [--all --out <결과 파일>]
python "${CLAUDE_SKILL_DIR}/scripts/sandbox.py" create --spec <파일> --purpose "<자세한 용도>"
python "${CLAUDE_SKILL_DIR}/scripts/sandbox.py" insert --request <파일> [--confirm <확인값>]
python "${CLAUDE_SKILL_DIR}/scripts/sandbox.py" update --request <파일> [--confirm <확인값>]
python "${CLAUDE_SKILL_DIR}/scripts/sandbox.py" delete --request <파일> [--confirm <확인값>]
python "${CLAUDE_SKILL_DIR}/scripts/sandbox.py" overwrite --request <파일> [--confirm <확인값>]
python "${CLAUDE_SKILL_DIR}/scripts/sandbox.py" alter --change <파일> [--confirm <확인값>]
python "${CLAUDE_SKILL_DIR}/scripts/sandbox.py" drop --schema <스키마> --table <테이블> [--confirm <확인값>]
python "${CLAUDE_SKILL_DIR}/scripts/sandbox.py" truncate --schema <스키마> --table <테이블> [--confirm <확인값>]
python "${CLAUDE_SKILL_DIR}/scripts/sandbox.py" index-create --spec <파일>
python "${CLAUDE_SKILL_DIR}/scripts/sandbox.py" index-drop --schema <스키마> --table <테이블> --name <인덱스>
python "${CLAUDE_SKILL_DIR}/scripts/sandbox.py" record list
python "${CLAUDE_SKILL_DIR}/scripts/sandbox.py" record add --schema <스키마> --table <테이블> --purpose "<용도>"
python "${CLAUDE_SKILL_DIR}/scripts/sandbox.py" record remove --schema <스키마> --table <테이블>
python "${CLAUDE_SKILL_DIR}/scripts/sandbox.py" record rename --schema <스키마> --table <테이블> --to <새 이름>
```

- `schemas` 는 쓸 수 있는 스키마와 사용량·상한을 낸다. "쓸 수 있는 스키마 없음"이면 그 사람의 조직에 샌드박스가 없으니 AX팀에 문의하라고 알린다.
- `tables` 는 테이블마다 추정 행 수·크기·설명을 내고, 내 테이블 목록에 있는 테이블에는 "내 테이블"을 붙인다.
- `describe` 는 컬럼·primary key·인덱스와, 이 테이블이 가리키는 외래키(`foreign_keys`)·이 테이블을 가리키는 외래키(`referenced_by`)를 낸다.
- `select` 한 번은 기본 1,000행, 최대 30,000행이다. 더 많으면 `--all --out <결과 파일>` 로 모든 페이지를 파일에 받는다.
- `upsert` 는 새로 삽입한 행 수와 수정한 행 수를 따로 낸다. 고치기만 하려 했는데 새로 삽입한 행이 있으면 primary key 를 잘못 적은 것이니 사용자에게 알린다.
- `overwrite`(범위 교체)는 `where` 범위(전부면 `"all": true`)의 행을 모두 삭제하고 보낸 행을 넣는다. 그 범위의 행 전부를 다시 올릴 때 쓰고(예: 한 달분을 원본에서 다시 받기), 일부만 고치려면 `upsert` 를 쓴다. 보내지 않은 컬럼은 비워진다. 다른 테이블이 가리키는 행이 범위에 있으면 범위 교체할 수 없다.
- `delete` 는 `where` 가 반드시 있어야 하고, 모든 행 삭제는 `truncate` 로 한다. `truncate` 는 테이블 모양은 두고 행만 모두 삭제한다.
- 종료 코드는 0 성공, 1 거절·중단, 2 명령 형식 오류, 3 확인 필요다.

JSON 파일의 모양은 다음과 같다. `//` 줄은 설명이라 파일에 넣지 않는다. `where` 의 연산자는 `=`·`!=`·`>`·`>=`·`<`·`<=`·`between`·`in`·`like` 다.

```json
// create --spec
{"schema": "BS", "table": "리테일_월별판매", "description": "리테일 대시보드 월별 판매 집계",
 "columns": [{"name": "기준월", "type": "varchar", "length": 6, "nullable": false},
             {"name": "상품코드", "type": "varchar", "length": 20, "nullable": false},
             {"name": "판매금액", "type": "numeric"}],
 "primary_key": ["기준월", "상품코드"]}

// create --spec 에 외래키를 넣을 때 더하는 항목 (같은 스키마의 테이블만. 가리킬 컬럼을 생략하면 그 테이블의 primary key)
 "foreign_keys": [{"columns": ["기준월", "상품코드"], "references": {"table": "리테일_월별판매"}, "on_delete": "cascade"}]

// select --request
{"schema": "BS", "table": "리테일_월별판매", "columns": ["상품코드", "판매금액"],
 "where": {"기준월": {">=": "202601"}}, "order_by": [{"column": "판매금액", "descending": true}], "limit": 100}

// insert --request (mode: append 덧붙이기 · upsert 같은 primary key 는 보낸 컬럼만 덮어쓰기)
{"schema": "BS", "table": "리테일_월별판매", "mode": "append",
 "rows": [{"기준월": "202609", "상품코드": "A001", "판매금액": "1250000"}]}

// update --request (전부가 대상이면 where 대신 "all": true)
{"schema": "BS", "table": "리테일_월별판매", "where": {"상품코드": "A001"}, "set": {"판매금액": "1300000"}}

// delete --request (where 필수)
{"schema": "BS", "table": "리테일_월별판매", "where": {"기준월": "202609"}}

// overwrite --request (전부가 대상이면 where 대신 "all": true)
{"schema": "BS", "table": "리테일_월별판매", "where": {"기준월": "202609"},
 "rows": [{"기준월": "202609", "상품코드": "A001", "판매금액": "1250000"}]}

// alter --change (아래 7가지 중 하나만)
{"schema": "BS", "table": "리테일_월별판매", "add_column": {"name": "비고", "type": "text"}}
{"schema": "BS", "table": "리테일_월별판매", "drop_column": "비고"}
{"schema": "BS", "table": "리테일_월별판매", "rename_column": {"from": "비고", "to": "메모"}}
{"schema": "BS", "table": "리테일_월별판매", "rename_table": "리테일_판매"}
{"schema": "BS", "table": "리테일_월별판매", "set_description": {"description": "월별 판매 집계"}}
{"schema": "BS", "table": "리테일_판매파일", "add_foreign_key": {"name": "fk_판매", "columns": ["기준월", "상품코드"],
 "references": {"table": "리테일_월별판매"}, "on_delete": "cascade"}}
{"schema": "BS", "table": "리테일_판매파일", "drop_foreign_key": "fk_판매"}

// index-create --spec
{"schema": "BS", "table": "리테일_월별판매", "name": "ix_상품코드", "columns": ["상품코드"]}
```

컬럼 타입은 `text`·`varchar`(`length` 필수)·`integer`·`bigint`·`numeric`·`boolean`·`date`·`timestamptz`·`jsonb`·`uuid` 다. 이름은 한글·영문·숫자·`_` 만 쓰고 숫자로 시작하지 않는다. 소수와 날짜는 조회 결과에 문자열로 온다. 한 칸에 여러 값을 넣는 목록 타입은 없다(목록을 담는 방법은 modeling.md).

외래키는 이렇게 고른다.
- 삭제 동작은 `no_action`(기본값)과 `cascade` 2가지다. 실수로 삭제하는 것을 막으려면 `no_action` 을 쓴다. 가리키는 행이 남아 있으면 가리켜지는 행을 삭제할 수 없다. 가리키는 행이 가리켜지는 행 없이는 뜻이 없으면(예: 계약과 그 계약의 첨부 파일 기록) `cascade` 를 쓴다.
- 걸기는 다시 뗄 수 있어 확인 없이 실행한다. 이미 있는 행에 가리킬 행이 없는 값이 있으면 DBGateway 가 거절한다.
- 스크립트가 "인덱스 없음"을 알리면, 행이 많이 쌓일 테이블일 때만 `index-create` 로 그 컬럼의 인덱스를 만든다.

## 작업 순서

1. **스키마를 확인한다.** `schemas` 로 쓸 수 있는 스키마를 본다.
2. **내 테이블 목록과 대조한다.** 목록에 있는 테이블을 쓰기 전에 `record list` 를 실행한다. "DBGateway 목록에 없음"이 붙은 테이블은 동료가 삭제했거나 이름을 바꾼 것이다. 사용자에게 알리고 목록에서 삭제할지 묻는다. 새 이름의 테이블로 옮기는 일은 짐작하지 않고 사용자가 정한다.
3. **테이블을 만든다.** 먼저 [modeling.md](modeling.md) 를 읽고, 설계안을 보여 사용자 확인을 받은 뒤 만든다. `description` 에는 같은 본부 동료가 테이블 목록에서 알아볼 짧은 요약(1,000자 이하)을, `--purpose` 에는 사용자가 나중에 알아볼 자세한 용도를 쓴다. `--purpose` 는 내 테이블 목록에만 남는다.
4. **행을 넣고 읽는다.** `insert`(append)와 `select` 는 바로 실행한다. "파일을 통째로 넣은 것 같은 값 있음"이 나오면 사용자에게 전하고, 다음부터 파일이 있는 곳의 주소를 넣을지 묻는다. 요청은 이미 반영됐다.
5. **나머지 쓰기와 구조 변경은 「확인 절차」를 따른다.**

## 확인 절차

테이블 삭제·비우기, `upsert`, 범위 교체, 행 수정·삭제, 컬럼 삭제, 테이블·컬럼 이름 변경, 외래키 떼기는 확인을 받는다. 데이터를 되돌릴 수 없게 삭제하거나, 그 테이블을 쓰는 다른 사람의 서비스를 깨뜨릴 수 있기 때문이다. 스크립트는 `--confirm` 없이 실행되면 변경 요청을 보내지 않고 미리보기와 확인값을 출력한 뒤 종료 코드 3 으로 멈춘다.

```
대상: BS.계약
내 테이블 목록에 없음: 다른 사람이 만들었을 수 있는 테이블
조건에 맞는 행: 1
함께 삭제됨: BS.정산 2, BS.파일 3
확인값: 1+5
실행하려면 --confirm 1+5
```

1. 클로드는 미리보기를 그대로 보이고 AskUserQuestion 으로 실행할지 묻는다. "내 테이블 목록에 없음"이나 "함께 삭제됨" 줄이 있으면 그 사실을 질문 머리에 적는다.
2. 사용자가 실행을 고른 때에만 출력의 `실행하려면` 줄대로 다시 실행한다. 클로드가 스스로 확인값을 붙이지 않는다.
3. 그사이 대상이 바뀌어 "확인값이 지금 값과 다름"으로 멈추면 1번부터 다시 한다.

- 다른 테이블이 외래키로 가리키는 테이블의 행 삭제는 삭제 결과 미리보기로 센다. DBGateway 가 실제로 삭제한 뒤 되돌려 세므로 아무것도 바뀌지 않지만, 그동안 그 행들의 다른 쓰기는 기다린다. 아무도 가리키지 않는 테이블은 조회로 센다.
- 테이블 전체가 대상인 동작의 행 수는 통계의 추정치라, 동료가 방금 바꾼 행은 빠질 수 있다.
- DBGateway 가 거절할 요청(다른 테이블이 가리키는 행·테이블·컬럼을 삭제하거나 범위 교체하는 요청)은 묻지 않고 멈추고 이유를 알린다.
- 인덱스 만들기·삭제, 설명 변경, 외래키 걸기는 다시 할 수 있어 확인 없이 실행한다. primary key 에 포함된 컬럼은 지울 수 없다.

**확인 대상 동작은 이 스크립트로만 실행한다.** 스크립트가 실패하거나 원하는 동작이 없으면 즉석 코드나 서비스 코드로 DBGateway 를 직접 호출하지 않고 사용자에게 알린다.

## 내 테이블 목록

DBGateway 는 누가 테이블을 만들었는지 모른다. 그래서 스크립트는 이 PC 에서 만든 테이블을 클로드 설정 폴더의 `managing-sandbox/tables.json` 에 적어 둔다(스키마·테이블 이름·자세한 용도·만든 날짜).

- 스크립트는 요청이 성공했을 때만 목록을 고친다. 테이블을 만들면 추가하고, 이름을 바꾸면 수정하고, 테이블을 삭제하면 목록에서도 삭제한다.
- 다른 PC 나 서비스로 만든 테이블은 사용자가 원하면 `record add` 로 추가한다. DBGateway 에 있는 테이블만 추가된다.
- 결과를 모른다는 거절이나 "변경은 반영됨. 내 테이블 목록만 고치지 못함"이 나오면, `tables`·`describe` 로 반영 여부를 확인하고 `record` 명령으로 목록을 고친다. 같은 요청을 다시 보내지 않는다.
- 목록 파일을 읽지 못하면 스크립트는 파일을 덮어쓰지 않으려고 `tables`, 테이블 만들기, 확인이 필요한 모든 동작을 멈춘다. 클로드는 그 사실을 사용자에게 알린다.

## 실패

거절되면 스크립트는 `거절(<코드>): <사유>` 와 `- 조치: <다음 행동>` 을 출력하고 종료 코드 1 로 멈춘다. 어떤 요청도 자동으로 다시 보내지 않는다. 클로드는 `조치` 줄을 그대로 전하고 따른다. 아래는 `조치` 줄에 더해 지킬 것이다.

- **반영 여부를 모를 때**(`write_outcome_unknown`·`sandbox_undecided`·`no_answer`): 범위 교체를 다시 실행해야 하면 직전의 `--confirm` 명령을 쓰지 않고 미리보기부터 다시 보인다. 그사이 동료가 그 범위에 쓴 행도 삭제될 수 있기 때문이다.
- **`http_404`:** 연결한 DBGateway 에 샌드박스 경로가 없다. 사용자에게 알린다.
