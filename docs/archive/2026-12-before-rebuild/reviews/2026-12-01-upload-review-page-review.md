# 업로드 전 검토 화면 설계 검토 기록

- 대상: `docs/superpowers/specs/2026-12-01-upload-review-page-design.md`
- 실행한 렌즈: `lens-grounding`(spec), `lens-adversarial`(design). 렌즈를 한 번씩만 실행했다.
- 커버리지 공백: 없음.
- 옛 렌즈 비교: 실행하지 않았다.
- 선행연구: 실행하지 않았다. 이미 하던 업로드 질문을 다른 방식으로 바꾸는 작업이다.
- 지적 수: 대조 8건, 설계 결함 16건. 중복을 합쳐 17건. 기각 0건.

| 지적 | source | 위치 | 처분 | 기각 근거 |
|---|---|---|---|---|
| 고친 값이 이전 commit 에 남아 함께 올라가고, 중간 commit 의 값은 점검하지 못함 | lens-adversarial | 1인 흐름 4단계 | 반영(올리지 않은 commit 전체 점검, 이전 기록 정리) | - |
| commit 1단계가 묻지 않고 고침 | lens-grounding, lens-adversarial | 바꿀 파일 | 반영(업무 데이터·개인정보는 선택 창) | - |
| 셀프 리뷰어가 security 를 직접 고침, 5단계 "묻지 않는다" | lens-grounding, lens-adversarial | 공유 흐름 | 반영 | - |
| 충돌 해결 merge commit 과 승인 유효 범위 모순 | lens-grounding, lens-adversarial | 승인의 유효 범위 | 반영(내용 확인값, 합치기 변경 제외) | - |
| commit 설명이 쉬운 한국어 한 줄이 아님 | lens-grounding, lens-adversarial | 검토 화면 바뀐 점 | 반영(commit 마다 Claude 문장, 빠지면 실패) | - |
| 「push 질문」을 가리키는 다른 파일 | lens-grounding, lens-adversarial | 바꿀 파일 | 반영 | - |
| 훅의 ASK_NOTE·OTHER_OWNER_NOTE·INTAKE_BRANCH_NOTE | lens-grounding, lens-adversarial | 바꿀 파일 | 반영 | - |
| 질문·선택지 문장이 두 곳에서 다름 | lens-grounding, lens-adversarial | 7단계, 화면 문구 기준 | 반영(한 곳으로 통일) | - |
| 요약 예시가 금지한 말 사용 | lens-grounding, lens-adversarial | 검토 화면 요약 | 반영 | - |
| 기능 완료 정의 없음, 업로드가 미뤄짐 | lens-adversarial | 1인 흐름 3단계 | 반영(검토 시작 시점 절, 세션 시작 안내 문구) | - |
| 검토 요청(PR) 경로는 점검 없이 올라감 | lens-adversarial | 비목표 | 반영(open-pr·pr-push 앞에도 검토) | - |
| "올려줘"를 승인으로 보면 검토 없이 올라감 | lens-adversarial | 승인 규칙 | 반영(스크립트가 --reviewed 확인) | - |
| 결과 표·지적 문구의 업무 데이터, 보관 기한 없음 | lens-adversarial | 동작 확인, 저장 위치 | 반영(값 대신 종류와 개수, 30일 삭제) | - |
| 이전 검토 목록은 과설계 | lens-adversarial | 목표, 검토 화면 5 | 반영(삭제, 비목표로 이동) | - |
| 화면 캡처 수단 미정 | lens-adversarial | 동작 확인 | 반영(세션의 브라우저 도구, 없으면 이유 기재) | - |
| 승인 전 합치기·셀프 리뷰의 비용 | lens-adversarial | 공유 흐름 | 반영(비용 감수를 문서에 명시) | - |
| 일부만 점검하고 다 점검한 것처럼 보임 | lens-adversarial | 1인 흐름 4단계 | 반영(못 본 파일 기재) | - |
