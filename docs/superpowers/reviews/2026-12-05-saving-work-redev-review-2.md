# saving-work 재개발 구현 계획 리뷰 (2026-12-05, 두 번째 차수)

대상: `docs/superpowers/plans/2026-12-05-saving-work-redev-code.md`(코드 계획), `docs/superpowers/plans/2026-12-05-saving-work-redev-docs.md`(문서 계획)

- 실행한 렌즈: 대상마다 `lens-grounding`(spec)·`lens-adversarial`(design) 한 번씩. 렌즈를 한 번씩만 실행했다. 원본 요지는 같은 이름 폴더의 json.
- 커버리지 공백: 없음. 모든 렌즈가 기준 파일을 열었다. 시험·git 명령은 렌즈가 실행하지 못했다(메인 세션이 2026-12-05 에 PASS=164 FAIL=2 실측, 309a28e 는 05368fd 를 cherry-pick 한 commit).
- 옛 렌즈 비교·선행연구: 실행하지 않았다(첫 차수 기록과 같은 이유).
- 지적 수: 코드 grounding 4, 코드 adversarial 10, 문서 grounding 5, 문서 adversarial 7. 겹침을 합쳐 처분했다. 기각 0.

| 지적 | source | 위치 | 처분 | 기각 근거 |
|---|---|---|---|---|
| 일반 push 가 found 에 들어가지 않아 공유 대시보드 push 거부가 실행되지 않음 | 코드 grounding·adversarial | 코드 Task 2 Step 3 | 반영(PUSH_REASON 을 `_git_reason` 이 내고 main 이 레포별 판정) | - |
| GH_WRITE_REASON 범위를 KiwoomAX 전체로 넓힘 | 코드 grounding·adversarial | 코드 Task 2 Step 3 | 반영(saving_only 에서만) | - |
| 회사 밖 origin 레포의 gh pr merge 단언 없음 | 코드 grounding | 코드 Task 2 Step 1 | 반영 | - |
| FORCE_REASON·lease 통과를 확인하는 단언 없음 | 코드 grounding·adversarial | 코드 Task 2 Step 1 | 반영 | - |
| 회사 밖 origin 기능 레포의 lease push 가 남의 commit 검사를 받지 않음 | 코드 adversarial | 코드 Task 2(leases 반복) | 반영(저장 전용 레포도 검사) | - |
| spec 오류 처리와 기존 시험이 다른 branch 규칙 | 코드 adversarial | 코드 Task 1 Step 3 | 반영(spec 을 기존 시험 동작으로 고침) | - |
| 사본 폴더에서 --branch 를 언제 무시하는지 모호 | 코드 adversarial | 코드 Task 1 Step 3 | 반영 | - |
| 05368fd·309a28e 두 해시 | 코드 adversarial | 코드 Task 1 Files | 반영(같은 변경이라고 적음) | - |
| Task 2·3 Commit 에 git add 없음 | 코드 adversarial | 코드 Task 2·3 | 반영 | - |
| 세션 시작 안내가 가리키는 파일 존재 시험 없음, 경로 형식 | 코드·문서 adversarial | 코드 Task 3 / 문서 Task 1 | 반영(문서 계획에 단언, `${CLAUDE_PLUGIN_ROOT}` 경로) | - |
| 두 계획이 test_github.ps1 을 함께 고침, spec 소유 규칙과 상충 | 코드·문서 adversarial | 문서 Task 1 | 반영(spec 에 절별 소유 규칙) | - |
| 이미 통과하는 단언을 FAIL 로 기대 | 문서 grounding | 문서 Task 1 Step 2 | 반영 | - |
| issues.md·pull-request.md 를 가리킬 본문 위치 없음, Read 조건 없음 | 문서 grounding·adversarial | 문서 Task 1 Step 3 | 반영(조건 문장 Step 5) | - |
| git_terms.md 에 「사내 개발자」 없음 | 문서 grounding·adversarial | 문서 Task 2 | 반영(바꾸지 않음) | - |
| json description 문구가 계획과 다름, 두 description 같아야 함 | 문서 grounding·adversarial | 문서 Task 2 | 반영 | - |
| 옮긴 파일 사이 「위/아래 「…」」 참조 끊김 | 문서 adversarial | 문서 Task 1 | 반영(Step 4) | - |
| 검색어가 하위 절·명령 의존(adopting-feature-repo.md 25행)을 놓침 | 문서 adversarial | 문서 Task 1 Files | 반영 | - |
| pull-request.md·issues.md 절 제목 단언 없음 | 문서 adversarial | 문서 Task 1 Step 1 | 반영 | - |
| 「작업 단위」와 「기능 단위」 이름 상충 | 문서 adversarial | 문서 Task 3, spec tower | 반영 | - |

다시 리뷰: 반영은 시험 단언 추가, 문장 위치·이름 확정, 판정 전달 방식 명시이고 spec 의 동작·계약은 사본 작업 폴더 규칙을 기존 시험 동작에 맞춘 것뿐이라 다시 리뷰하지 않는다. 실행 중 시니어의 계획 전체 검토가 남은 불일치를 본다.
