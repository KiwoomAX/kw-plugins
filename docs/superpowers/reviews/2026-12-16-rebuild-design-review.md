# 재건축 설계 검토 기록

대상: `docs/superpowers/specs/2026-12-16-rebuild-design.md`(초안). 실행한 검토자: 대조 검토자(`lens-grounding`, 모드 spec), 설계 결함 검토자(`lens-adversarial`, 모드 design).
검토자를 한 번씩만 실행했다. 커버리지 공백: 검토자 원본 출력은 리더 세션 기록에만 있고 이 폴더에 따로 저장하지 않았다. 옛 검토자 비교 실행은 동시 실행 상한(4개) 때문에 생략했다. 선행연구는 실행하지 않았다(이미 하던 작업의 재구성이라 대상이 아님).
지적 44건(대조 23, 설계 결함 21)을 합쳐 아래 27건으로 정리했다. 기각 0건.

| 지적 | source | 위치 | 처분 | 기각 근거 |
|---|---|---|---|---|
| 동기화·세션 점검 훅은 자기 설치 폴더의 manifest.json 을 읽어 「이전 동기화가 2차 목록을 읽는다」가 틀림. 두 번 릴리즈 근거가 성립하지 않음 | grounding, adversarial | 8.3 | 반영(sync.ps1 488-498행 리더 확인. 전환 순서를 다시 설계) | - |
| 2차에서 marketplace 의 이전 플러그인 항목을 지우면 이전 동기화의 업데이트 반복이 실패를 쌓음 | adversarial | 8.3 | 반영(이전 플러그인을 한 릴리즈 동안 그대로 남김) | - |
| 컨트롤 타워 업데이트 즉시 새 사내 지침이 복사되는데 kw-build 는 다음 세션에 설치되어 지침이 없는 스킬을 가리킴 | adversarial | 6, 8.3 | 반영(사내 지침은 플러그인 이름 없이 스킬 이름만 적음) | - |
| 가짜 PC 를 CLAUDE_CONFIG_DIR 로만 분리하면 동기화가 실제 사용자 폴더를 고침 | grounding, adversarial | 8.4 | 반영(USERPROFILE 도 임시 폴더로, PC 설정을 바꾸는 단계는 시험에서 제외) | - |
| 두 가드가 함께 「고쳐 실행」하면 어느 고친 명령이 적용되는지 정하지 않음 | adversarial | 8.3 | 반영(전환 기간에는 기반 훅이 kw-github 가드가 활성화된 PC 에서 판정하지 않음) | - |
| `--no-verify` 고쳐 실행 규칙의 행선지 없음, 기능 목록과 기반·kw-build 행선지 다름 | grounding, adversarial | 5.1, 5.4 | 반영(kw-build 저장 흐름 규칙으로) | - |
| 기반 훅의 저장소 구분 방법 미정, 기능 코드 저장소 개념 의존 | adversarial | 5.1 | 반영(기반은 origin 소유자와 브랜치 이름만 봄) | - |
| 기능 코드 저장소에서 자동 commit 이 세션 시작을 늦추는데 조건을 바꿔 상충을 가림 | adversarial | 5.4 | 반영(기존 사용자 결정임을 밝히고 시간 기록 검사 추가) | - |
| 기능 저장소 밖 starting-feature-repo 안내를 없애는지 미정 | adversarial | 5.4 | 반영(사내 지침 문단이 맡음을 명시) | - |
| 파이썬 훅 시간 근거 없음, README 0.55초는 pwsh 시작 시간이 아님, 명령당 가드 시간 측정 없음 | grounding, adversarial | 5.1, 9 | 반영(근거 문장 삭제, 측정 검사 추가) | - |
| deploying-kiwoom-service 가 외부망에서 동작한다는 단정이 기능 목록·SKILL.md 159행과 다름 | grounding, adversarial | 5.4 | 반영 | - |
| kw-build 의 엑셀 스킬이 kw-data 의 sandbox.py 를 실행 중 사용 | adversarial | 5, 12 | 반영(샌드박스 접속 코드 복사본과 일치 검사) | - |
| git 명의 문단 이동은 2026-12-14 결정을 뒤집음 | grounding, adversarial | 6 | 반영(사내 지침에 유지) | - |
| 가짜 python3·전역 CLAUDE.md 차단은 되돌릴 수 없는 손실이 아님 | adversarial | 7 | 반영(차단 표에 이유 열, 「되돌릴 수 없는 손실 또는 고쳐 실행하는 안내」로 구분) | - |
| 기존 폐기 항목 replacedBy 가 폐기될 kw-doc-formats@kiwoom-ax 를 가리킴 | grounding, adversarial | 8.1 | 반영 | - |
| 저장소 밖 확인이 스킬 이름만 찾음, kw_install 근거 없음 | grounding, adversarial | 13 | 반영 | - |
| 문구 검사 예외 목록이 설계 안의 다른 문구 검사와 다름 | adversarial | 9 | 반영 | - |
| 문서 이동 시 CLAUDE.md 경로 변경이 확인 대상에서 빠짐, 인용 문서 목록 틀림, 기능 목록은 폐기 권장 | grounding, adversarial | 10 | 반영(specs 는 제자리, 인용 없는 문서만 보관 폴더로) | - |
| 실패 기준이 세 곳에서 다름, 200밀리초는 README 에서 실패가 아님 | grounding, adversarial | 2, 8.4 | 반영 | - |
| kw-devops 를 비활성화해 둔 사용자에게 kw-data 가 활성화되어 설치됨 | adversarial | 8.2 | 반영(비활성화 상태를 이어 감) | - |
| 한 계획에 담기에 범위가 큼 | adversarial | 14 | 반영(계획을 단위별 절로 나누고 전환을 첫 단위로) | - |
| making-team-plugin·사내 지침 문단 6·점검 질문 13 행선지가 기능 목록과 다름, 대응표 요약 절 없음, 애매 항목 미처리 | grounding | 5, 6 | 반영(대응표 요약 절 추가) | - |
| 사내 지침 기억 관련 문단 수 5 → 실제 4 | grounding | 6 | 반영 | - |
| 방식 C 단점 「한 버전에 묶임」은 지금도 마찬가지 | grounding | 4 | 반영 | - |
| 시험 표 「새 플러그인 4개」 ↔ 8.3 「3개」 | grounding | 8.4 | 반영 | - |
| 「세션 시작 훅」 이름이 style-guide 금지 이름 | grounding | 5.4 | 반영 | - |
| 표현 기준(깔다, 못, 한글 수사, Windows, 불일치) | grounding | 여러 곳 | 반영 | - |
