# 2026-12-15 kw-github 가드 축소 구현 계획 리뷰

대상: `docs/superpowers/plans/2026-12-15-guard-essentials.md`
실행한 렌즈: `lens-grounding`(spec), `lens-adversarial`(design). 렌즈를 한 번씩만 실행했다.
커버리지 공백: 없음. 렌즈 원본 JSON 은 저장하지 않았다(대화에만 있음).
옛 렌즈 비교와 선행연구: 실행하지 않았다(기존 가드를 줄이는 정리 작업).
지적 30건(grounding 13, adversarial 17), 중복을 합쳐 22건. 기각 0건.

| 지적 | source | 위치 | 처분 | 기각 근거 |
|---|---|---|---|---|
| 설치 함수 이름 `ensure` 는 없음(`install`) | lens-grounding, lens-adversarial | Task 3 | 반영 | - |
| `HEAD`·`refs/tags/v1` 은 SHORT_BRANCH 에 맞아 규칙대로면 통과 | lens-grounding | Task 1 Step 4 | 반영 | - |
| `heads/main`·`tags/v1` 접미사 표기로 보호 브랜치·태그 삭제 우회 | lens-adversarial | Task 1 Step 4 | 반영 | - |
| 저장 전용 코드 저장소의 refs 삭제 API 가 GH_WRITE 로 계속 거부 | lens-grounding, lens-adversarial | Task 1 Step 4 | 반영 | - |
| 공개 설정 변경에 spec 에 없는 KiwoomAX 조건, 대상 없는 형태·`--input` 판정 없음 | lens-grounding, lens-adversarial | Task 2 Step 3 | 반영 | - |
| ensure_ascii 출력이라 한국어 `-match` 단언이 항상 참 | lens-grounding | Task 4 Step 1 | 반영 | - |
| 재사용할 pre-push 테스트 도우미가 없음 | lens-grounding, lens-adversarial | Task 3 Step 1 | 반영 | - |
| OTHERS·core.hooksPath·태그 덮어쓰기 행 테스트 없음 | lens-grounding, lens-adversarial | Task 1·3 | 반영 | - |
| Review Focus 의 대소문자·URL 표기 테스트 없음 | lens-grounding, lens-adversarial | Review Focus | 반영 | - |
| 불러오기 실패 구조 설명이 반대로 적힘 | lens-grounding | Global Constraints | 반영 | - |
| pre-push 문구 예시에 master 가 보호 대상으로 나옴 | lens-grounding | Task 4 | 반영 | - |
| TAG_REASON 의 'AX팀에 문의'가 남음 | lens-grounding, lens-adversarial | Task 3·4 | 반영 | - |
| 안내 문구 예시가 git 용어표·합니다체와 다름 | lens-grounding | Task 1·4 | 반영 | - |
| Step 3 참조가 Step 4 를 가리켜야 함 | lens-grounding | Task 1 Step 2 | 반영 | - |
| PowerShell `"$k:"` 구문 오류 | lens-adversarial | Task 1·2 | 반영 | - |
| `_delete_targets` 반환값에 '삭제 아님' 값과 섞은 push 처리가 없음 | lens-adversarial | Task 1 Interfaces | 반영 | - |
| 공유 대시보드에서 dry-run 이 PUSH_REASON 으로 계속 거부 | lens-adversarial | Task 1 Step 4 | 반영 | - |
| HISTORY_REASON 을 모든 코드 저장소에서 거부하면 외부 코드 저장소 차단이 새로 생김 | lens-adversarial | Task 1 Step 4 | 반영(지금 적용 범위 유지) | - |
| gh 짧은 옵션 묶음(`-sd`)·`--delete-branch=true` 우회 | lens-adversarial | Task 1 Step 4 | 반영 | - |
| GH_REPO 로 KiwoomAX 저장소를 지정한 삭제·병합 처리 없음 | lens-adversarial | Task 2 Step 3 | 반영 | - |
| `_same_repo` 에 대상 값을 넘길 구조와 `{owner}/{repo}` 처리 없음 | lens-adversarial | Task 2 | 반영 | - |
| 저장소 삭제 거부에 브랜치 안내가 나감 | lens-adversarial | Task 2·4 | 반영 | - |
| 안내 문구 공유 단언이 일치 실패 때 항상 참 | lens-adversarial | Task 4 Step 1 | 반영(단언 교체) | - |
| 기존 master→main 테스트는 origin 이 없어 훅을 거치지 않음 | lens-adversarial | Task 3 Step 1 | 반영 | - |
| base 가 release_AX 인 PR 병합을 막는 장치가 CLAUDE.md 뿐 | lens-adversarial | Task 2 | 반영(남는 위험으로 계획에 기록. spec 결정 「풀어 줄 작업」 병합 행) | - |
