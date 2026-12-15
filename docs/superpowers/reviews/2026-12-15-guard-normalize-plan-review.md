# 가드 표기 통일·고쳐서 실행하기 계획 리뷰 기록

대상: `docs/superpowers/plans/2026-12-15-guard-normalize.md`. 실행한 렌즈: lens-grounding(spec), lens-adversarial(design). 렌즈를 한 번씩만 실행했다. 커버리지 공백 없음. 기각 1건. 선행연구는 실행하지 않았다(이미 있는 가드를 고치는 작업).

| 지적 | source | 위치 | 처분 | 기각 근거 |
|---|---|---|---|---|
| 다시 판정을 blocked_commands 로 하면 PUSH_REASON 때문에 아무것도 고쳐지지 않음 | 둘 다 | Task 3 | 반영(judge 함수) | - |
| 다시 판정에 lease·병합·graphql 판정이 빠짐 | 둘 다 | Task 3·4 | 반영 | - |
| Task 1 조건 2·4 결과 조합의 판정 누락 | lens-grounding | Task 1 | 반영 | - |
| Task 1 조건 3 을 판정에 넣어야 함 | 둘 다 | Task 1 | 기각 | spec 「권한」 "고친 명령은 원래 명령이 받았을 권한보다 넓은 권한을 받지 않는다" |
| refs/heads 판정 변경이 Task 3 에 있어 Task 2 단언 실패 | 둘 다 | Task 2 | 반영 | - |
| 여섯 가지 코드 저장소로 고친 명령 시험 누락 | 둘 다 | Task 3 | 반영 | - |
| git 버전 기준 불일치(2.4x 와 2.53) | 둘 다 | Task 2 | 반영 | - |
| main() 안 import 는 다른 함수에서 NameError | lens-adversarial | Global Constraints | 반영 | - |
| 받아 온 브랜치의 기댓값 없는 lease 처리와 다시 고치지 않음 미정 | lens-adversarial | Task 3 | 반영 | - |
| -p 시험은 확인 창 표시를 확인하지 못함 | lens-adversarial | Task 1 | 반영(남는 위험으로 기록) | - |
| 설치된 플러그인 훅이 시험에 섞임 | lens-adversarial | Task 1·4 | 반영 | - |
| 보고 파일 위치 누락 | lens-adversarial | Task 1 | 반영 | - |
| 클로드가 고친 명령을 보는지 판정 방법 누락 | lens-adversarial | Task 1 | 반영 | - |
| Task 4 에서 방식 A 가 실패할 때 되돌아가는 단계 없음 | lens-adversarial | Task 4 | 반영 | - |
| 붙여 쓴 짧은 옵션(-fu)에서 글자만 빼는 규칙 없음 | lens-adversarial | Task 2·3 | 반영 | - |
| 새 토큰 분리기와 segments 결과 불일치 위험 | lens-adversarial | Task 3 | 반영 | - |
| unknown_option 사용 방식 미정 | lens-adversarial | Task 2 | 반영 | - |
| 거부 문구 검사 목록과 "적어 주세요" 충돌 | lens-grounding(notes) | Task 4 | 반영 | - |
