# 2026-12-15 kw-github 가드 축소 설계 리뷰

대상: `docs/superpowers/specs/2026-12-15-guard-essentials-design.md`
실행한 렌즈: `lens-grounding`(spec), `lens-adversarial`(design). 렌즈를 한 번씩만 실행했다.
커버리지 공백: 없음. 렌즈 원본 JSON 은 저장하지 않았다(대화에만 있음).
옛 렌즈 비교: 실행하지 않았다. 선행연구: 실행하지 않았다(기존 가드를 줄이는 정리 작업이라 대상 아님).
지적 20건(grounding 11, adversarial 9), 중복 2쌍을 합쳐 18건. 기각 0건.

| 지적 | source | 위치 | 처분 | 기각 근거 |
|---|---|---|---|---|
| 삭제 허용 환경 변수를 지우면 main_branch 의 master 삭제가 pre-push 훅에 거부됨 | lens-grounding, lens-adversarial | 사람의 터미널 | 반영 | - |
| gh pr close --delete-branch 를 지금 거부한다고 적음(실제로는 통과) | lens-grounding | 풀어 줄 작업 표 | 반영 | - |
| merges API 를 풀면 공유 대시보드 직접 push 금지와 pr-merge 검사를 우회 | lens-grounding, lens-adversarial | 막아야 하는데 지금 통과하는 길 | 반영 | - |
| 일반 API 쓰기 행이 공유 대시보드를 정하지 않음 | lens-grounding | 풀어 줄 작업 표 | 반영(행 삭제) | - |
| GH_WRITE 거부 문구 인용 불일치 | lens-grounding | 풀어 줄 작업 표 | 반영 | - |
| HISTORY 거부 문구 인용에 '(업로드)' 누락 | lens-grounding | 왜 바꾸는가 | 반영 | - |
| 2026-12-05 설계의 판정 재확인 항목을 대체한다고 적지 않음 | lens-grounding | 이전 결정과의 관계 | 반영 | - |
| 용어 '저장소'(코드 저장소), 'Claude'(클로드), '남의'(다른 사람의), '환경변수'(환경 변수) | lens-grounding | 문서 전체 | 반영 | - |
| head 가 release_AX 인 PR 을 gh pr merge -d·gh pr close --delete-branch 로 지울 수 있음 | lens-adversarial | 막아야 하는데 지금 통과하는 길 | 반영 | - |
| -R·PR 주소·병합 API 처럼 대상이 작업 폴더와 다른 명령의 판정이 없음 | lens-adversarial | 풀어 줄 작업 표 | 반영 | - |
| 2026-12-05 설계의 실패 조건(태그 삭제, 공개 설정 변경)과 상충 | lens-adversarial | 이전 결정과의 관계 | 반영(공개 설정 변경은 계속 막음), 태그 삭제는 사용자 | - |
| --mirror·--prune·대상을 알 수 없는 --delete 처리가 없음 | lens-adversarial | 풀어 줄 작업 표 | 반영 | - |
| PR 병합 행의 '다만' 문장이 모순, release_AX 보호 이유가 병합 허용 이유와 다른 기준 | lens-adversarial | 풀어 줄 작업 표, 계속 막을 작업 표 | 반영 | - |
| --no-verify 를 저장소별로 나누는 조건은 과설계 | lens-adversarial | 풀어 줄 작업 표 | 반영(행 삭제, 지금처럼 거부) | - |
| '공유 대시보드'가 행마다 다른 대상을 가리킴 | lens-adversarial | 문서 전체 | 반영 | - |
