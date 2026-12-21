# 가드 설계서 「표기를 통일하고 고쳐서 실행하기」 리뷰 기록

대상: `docs/superpowers/specs/2026-12-15-guard-essentials-design.md` 의 새 절과 그에 맞춰 바꾼 목표·하지 않는 것·계속 막을 작업 세 행·완료 기준.
실행한 렌즈: lens-grounding(spec), lens-adversarial(design). 렌즈를 한 번씩만 실행했다. 커버리지 공백 없음. 기각 0건.
선행연구: 실행하지 않았다. 이미 있는 가드의 판정 방식을 정리하는 작업이고, 핵심 사실(updatedInput, git 의 refs/heads 삭제·lease 동작)은 문서와 실제 git 으로 확인했다.

| 지적 | source | 위치 | 처분 | 기각 근거 |
|---|---|---|---|---|
| --no-verify 범위를 "모든 코드 저장소"로 잘못 적음 | lens-grounding | 하지 않는 것 | 반영 | - |
| 고친 refs/heads 형태를 다시 판정하면 지금 규칙이 거부함 | lens-grounding, lens-adversarial | 고쳐서 실행 | 반영 | - |
| 거부 안내 규칙이 계속 막을 작업 표의 대신 쓸 방법과 상충 | lens-grounding | 계속 거부 | 반영 | - |
| 계속 거부 목록과 계속 막을 작업 표의 구성원 불일치 | lens-grounding, lens-adversarial | 계속 거부 | 반영 | - |
| 이은 명령은 지금 규칙대로 두면 fetch·다시 쓰기 요구가 남음 | lens-grounding | 고쳐서 실행 | 반영 | - |
| 표준 형태에 --tags·--follow-tags·원격 이름 누락 | lens-grounding | 표기 통일 | 반영 | - |
| --force-if-includes·--no-force-with-lease·lease+--tags 처리 누락 | lens-grounding | 고친 명령 표 | 반영 | - |
| 완료 기준 "위 세 표"가 어느 표인지 불명 | lens-grounding, lens-adversarial | 완료 기준 | 반영 | - |
| 완료 기준에 권한 우회 확인 누락 | lens-grounding, lens-adversarial | 완료 기준 | 반영 | - |
| 낱말·셸·Claude 표기 | lens-grounding | 새 절 | 반영 | - |
| 부정형과 나중 값 규칙 누락(-n --no-dry-run 우회) | lens-adversarial | 표기 통일 | 반영 | - |
| 값을 반드시 받는 긴 옵션과 생략 가능 옵션 구분 누락 | lens-adversarial | 표기 통일 | 반영 | - |
| 빈 기댓값 lease 행은 fetch 요구를 없애지 못함 | lens-adversarial | 고친 명령 표 | 반영(일반 push 로 고침) | - |
| 받아 온 브랜치 없는 lease 완화 범위 미한정 | lens-adversarial | 고친 명령 표 | 반영 | - |
| refs/heads 로 고친 삭제에 태그 거부를 남길 이유 없음 | lens-adversarial | 고쳐서 실행 | 반영 | - |
| plan 에 새 절 작업 없음, --no-verify 서술 충돌 | lens-adversarial | plan | 반영(새 plan 작성) | - |
| 고치는 코드 저장소 범위 미정 | lens-adversarial | 고쳐서 실행 | 반영 | - |
| updatedInput 이 입력 전체를 바꿈, 따옴표·환경 변수 보존 | lens-adversarial | 고쳐서 실행 | 반영 | - |
| 권한 모드별 시험과 ask 미사용 명시 | lens-adversarial | 권한 | 반영 | - |
| gh 브랜치 삭제 옵션 빼는 방법(-sd, =true) 미정 | lens-adversarial | 고친 명령 표 | 반영 | - |
