# 재건축 실행 계획 검토 기록

대상: `docs/superpowers/plans/2026-12-16-rebuild.md`(commit 6a81b10). 실행한 검토자: 설계 결함 검토자(`lens-adversarial`, 모드 design, 짝 문서 설계),
대조 검토자(`lens-grounding`, 모드 spec). 검토자를 한 번씩만 실행했다. 커버리지 공백: 검토자 원본 출력은 리더 세션 기록에만 있고 이 폴더에
따로 저장하지 않았다. 옛 검토자 비교 실행은 동시 실행 상한(4개, 단위 1·2 시니어 a 실행 중) 때문에 생략했다. 선행연구는 대상이 아니다.
지적 38건(설계 결함 24, 대조 14)을 합쳐 아래 28건으로 정리했다. 기각 0건. 리더가 직접 확인한 사실: D6 결함 위치(building-dashboard-from-excel/SKILL.md 155행,
managing-sandbox SKILL.md 33행은 이미 `--purpose` 있음), kiwoom-dev 로컬 복사본에서 이전 플러그인 이름이 나오는 파일 25개.

| 지적 | source | 위치 | 처분 | 기각 근거 |
|---|---|---|---|---|
| 6b 가 단위 5 의 gateway.py 원본 없이 시작 | adversarial | 작업 공간과 병렬, 6b | 반영(6b 는 5 병합 뒤) | - |
| 6a 가 단위 2 의 PROTECTED_BRANCHES 없이 시작 | adversarial | 단위 3, 6a | 반영(6a 는 2 병합 뒤) | - |
| D6 위치가 managing-sandbox 가 아니라 엑셀 스킬 155행 | adversarial, grounding | 단위 5 | 반영(6b 로) | - |
| D4 의 kw-github references 를 맡은 단위 없음 | adversarial, grounding | 6a | 반영 | - |
| D10 을 맡은 단위 없음 | adversarial, grounding | 전체 | 반영(7a) | - |
| session-check.ps1 의 점검 질문 13 삭제 단위 없음 | adversarial, grounding | 1, 6a | 반영(7a) | - |
| 이전 플러그인 5개가 단위 7 검사에서 실패 | adversarial, grounding | 7 | 반영(검사 대상에서 제외, 대신 b96e54f 와 같은지 확인) | - |
| 기존 검사 파일 7개의 처분 없음 | adversarial | 7 | 반영(7b) | - |
| 가짜 claude 결과를 실제 동작 확인처럼 판정 | adversarial, grounding | 1 | 반영(판단 논리만, 실제 동작은 확인하지 못함으로 분리) | - |
| 기록 보호 훅의 양보 판정이 설치 여부를 보지 않음 | adversarial | 2 | 반영(설치 기록과 활성화 둘 다) | - |
| kw-github 제거 실패 시 kw-build 와 kw-github 저장 훅이 함께 실행 | adversarial | 6a | 반영(kw-build 저장 훅도 같은 양보 처리) | - |
| 단위 2 기준이 저장 흐름 예까지 git_guard 와 비교 | adversarial | 2 | 반영(5.1 표 규칙으로 한정. 시니어 a 지시도 같음) | - |
| 실패 조건 4·5 에 기준값 없음 | adversarial | 확인할 실패 조건 | 반영(기준값 지정) | - |
| 전환 시나리오가 마지막 단위에만 | adversarial | 7 | 반영(최소 구성 플러그인으로 단위 1 에서, 실제 플러그인으로 7a 에서) | - |
| manifest ID 표기가 단위 1·7 에서 다름 | adversarial | 7 | 반영(전체 ID) | - |
| 폐기 항목별 replacedBy 값 미지정 | adversarial | 7 | 반영(표) | - |
| kiwoom-dev 를 새 플러그인 이름으로 바꾸면 어느 시점이든 일부 PC 에서 해석 안 됨 | adversarial | 8 | 반영(스킬 이름만 쓰게) | - |
| kiwoom-dev 의 이전 이름 참조가 4곳보다 넓음(25개 파일) | grounding | 통로 표, 8 | 반영 | - |
| DBGateway 통로가 엑셀 템플릿에서는 바뀌는데 「아니다」 | adversarial | 통로 표 | 반영(바뀐다, 승인 대상 추가) | - |
| requirements.txt 상대가 설치기가 아님 | grounding | 통로 표 | 반영 | - |
| dashboard-template 읽기 단계 없음 | grounding | 통로 표, 8 | 반영 | - |
| 문서 이동 범위가 이 계획·검토 기록까지 포함될 수 있음 | adversarial | 7 | 반영(2026-12-16 이전 파일만) | - |
| 결과 저장 위치 없음 | adversarial | 2, 6a, 7 | 반영(.kdev/report/) | - |
| 스킬·훅의 사내 지침 중복 문구 정리가 단위 4 에만 | adversarial, grounding | 2, 5, 6a, 6b | 반영 | - |
| 단위 7 범위가 큼 | adversarial | 7 | 반영(7a·7b 로 분할) | - |
| 병렬 근거 문장과 파일 목록 다름 | adversarial | 작업 공간과 병렬 | 반영 | - |
| 검사 파일 배치가 설계 9절과 다름 | adversarial, grounding | 여러 단위 | 반영(플러그인별 실행 파일 하나가 보조 파일을 실행) | - |
| 표현 기준(둘, 셸, 지우다) | grounding | 여러 곳 | 반영 | - |
