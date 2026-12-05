# saving-work 재개발 설계 리뷰 (2026-12-05)

대상: `docs/superpowers/specs/2026-12-05-saving-work-redev-design.md`

- 실행한 렌즈: `lens-grounding`(spec), `lens-adversarial`(design). 렌즈를 한 번씩만 실행했다.
- 커버리지 공백: 없음. 두 렌즈 모두 기준 파일을 열었다.
- 옛 렌즈 비교: 실행하지 않았다(이 저장소에서 옛 렌즈 비교 기록 누적 여부를 확인하지 않았고, 시간 대비 이득이 적다고 판단).
- 선행연구: 실행하지 않았다. 이미 있는 플러그인의 동작을 정리하는 작업이라 새 시도가 아니다.
- 별도 점검: MCP 점검 칸 확인에서 비밀값·오류 처리 칸 보완 필요(반영).
- 지적 수: grounding 2, adversarial 8. 기각 1.

| 지적 | source | 위치 | 처분 | 기각 근거 |
|---|---|---|---|---|
| 「남은 임시 보관」 절이 남길·옮길 목록에 없음 | lens-grounding | docs 본문 분리 | 반영 | - |
| 세션 시작 훅이 옮길 절(「PR 추가 수정」, 공유 대시보드 「올리기 흐름」)을 이름으로 가리키는데 고칠 구간 없음 | lens-grounding | docs 본문 분리 / guard | 반영 | - |
| 미처리 시나리오는 commit 뿐인데 push 거부까지 해제 | lens-adversarial | guard 첫 항목 | 기각 | 사용자 원문 2026-12-05: 질문 2번 「직접 git commit·push 거부를 없앰 … 대가: 직접 push 하면 검토 화면을 거치지 않으므로」에 「아냐 그래도 등록 대상은 코드로 하자」로 3번만 고침 |
| 직접 git push 는 검토 화면 확인 없이 올라감 | lens-adversarial | guard 둘째, docs 경로 문장 | 반영 | - (사용자가 감수한 대가이므로 설계를 바꾸지 않고 「감수하는 손실」로 명시) |
| 공유 대시보드 직접 push 가 셀프 리뷰·import 확인을 우회 | lens-adversarial | guard 둘째 끝 문장, 비목표 | 사용자 | - |
| gh repo create --push, gh api repos 쓰기 해제가 회사 밖 공개를 허용 | lens-adversarial | guard 첫 항목 | 반영 | - |
| 작업 이슈 절을 옮기면 본문만으로 업로드가 끝나지 않음 | lens-adversarial | docs 본문 분리 | 반영 | - |
| git merge 금지 문장이 새 경로 문장과 반대로 남음 | lens-adversarial | docs 경로 문장 | 반영 | - |
| 직접 push 거부 기존 시험 단언을 뒤집는 작업 없음 | lens-adversarial | guard 시험 | 반영 | - |
| 작업 공간 용어가 스킬(사본 작업 폴더)과 다름 | lens-adversarial | 목표, worktree | 반영 | - |
| (grounding notes) origin 이 KiwoomAX 밖인 기능 레포의 기록 삭제 거부가 사라질 수 있음 | lens-grounding | guard 둘째 | 반영 | - |
| (grounding notes) git_guard.py 모듈 설명이 거부를 전제 | lens-grounding | guard | 반영 | - |
