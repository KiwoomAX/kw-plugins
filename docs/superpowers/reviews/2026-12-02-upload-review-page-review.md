# 업로드 전 검토 화면 구현 계획 검토 기록

- 대상: `docs/superpowers/plans/2026-12-02-upload-review-page.md` (짝 문서: `docs/superpowers/specs/2026-12-01-upload-review-page-design.md`)
- 실행한 렌즈: `lens-grounding`(spec), `lens-adversarial`(design). 렌즈를 한 번씩만 실행했다.
- 커버리지 공백: 없음. 옛 렌즈 비교와 선행연구는 실행하지 않았다(이미 승인된 spec 의 구현 계획).
- 지적 수: 대조 11건, 설계 결함 17건. 중복을 합쳐 19건. 기각 0건.

| 지적 | source | 위치 | 처분 | 기각 근거 |
|---|---|---|---|---|
| 고정 질문 시험 줄 번호(151행) | lens-grounding, lens-adversarial | Task 6 | 반영 | - |
| 213행 세션 시작 시험 미반영 | lens-grounding, lens-adversarial | Task 5 | 반영 | - |
| marketplace.json description | lens-grounding | Task 6 | 반영 | - |
| 리뷰 branch 허용 명령 목록 | lens-grounding | Task 2 | 반영 | - |
| 올릴 범위(공유 기능 branch, pr-push 기준) | lens-grounding, lens-adversarial | Task 2 | 반영(upload_range, branch 별 기록) | - |
| Review Focus 1 의 예전 기록 정리 주체 | lens-grounding, lens-adversarial | Review Focus | 반영 | - |
| tree 규칙을 시험하지 못함 | lens-grounding | Task 4 | 반영(fold 뒤 upload 시험) | - |
| 충돌 해결 시험 없음 | lens-grounding, lens-adversarial | Task 4 | 반영 | - |
| 첫 업로드 여부 | lens-grounding, lens-adversarial | Task 2 | 반영 | - |
| pr-edit.md 누락 | lens-grounding | Task 6 | 반영 | - |
| fold 부모가 GitHub main 변경을 되돌림 | lens-adversarial | Task 3 | 반영(merge-base) | - |
| 원격에 있는 commit 을 다시 만듦 | lens-adversarial | Task 3 | 반영(on-github 거절) | - |
| 보관·단일 트랜잭션·main 전용 commit | lens-adversarial | Task 3 | 반영 | - |
| 거절 시험이 HEAD 만 확인 | lens-adversarial | Task 3 | 반영 | - |
| commit 하지 않은 파일 거부와 --feature | lens-adversarial | Task 3 | 반영(거부 사유에서 뺌, --feature 추가) | - |
| open-pr·pr-push·공유 upload 시험 | lens-adversarial | Task 4 | 반영 | - |
| two work branches 절 | lens-adversarial | Task 4 | 반영 | - |
| 시간 순서·저장 위치 시험의 증명력 | lens-adversarial | Task 2 | 반영 | - |
| 세션 규칙과 --no-open 공개 | lens-adversarial | Task 2·5 | 반영(훅이 기록 삭제, 숨은 인자) | - |
| F 설명에 남은 값 | lens-adversarial | Task 3 | 반영(--redact) | - |
| 문자열·목록 두 형태 | lens-adversarial | Task 3 | 반영(목록만) | - |
