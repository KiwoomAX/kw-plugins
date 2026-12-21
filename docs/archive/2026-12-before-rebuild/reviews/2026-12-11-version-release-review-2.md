# 버전 릴리즈 전환 구현 계획 검토 (2026-12-11, 두 번째 차수)

대상: `docs/superpowers/plans/2026-12-11-version-release.md` (짝 문서: `docs/superpowers/specs/2026-12-08-version-release-design.md`)

실행한 렌즈: `lens-adversarial`(design), `lens-grounding`(spec). 렌즈를 한 번씩만 실행했다. 커버리지 공백은 없다. 옛 렌즈 비교는 실행하지 않았다. 선행연구는 실행하지 않았다(이미 정한 설계를 구현하는 plan 이다). 렌즈 원본은 같은 이름 폴더에 있다. `lens-grounding-1.json` 의 notes 는 원문 일부를 줄여 옮겼다.

지적: lens-adversarial 12건, lens-grounding 3건. 겹친 2건(보류 중 등록 차이 침묵, style-guide 정의)을 합쳐 13건. 기각 1건, 사용자에게 올린 지적 1건.

| 지적 | source | 위치 | 처분 | 기각 근거 |
|---|---|---|---|---|
| main 병합 뒤 release 를 만들면 그사이 PC 가 없는 브랜치로 등록을 바꾼다 | lens-adversarial | Task 10 Step 2 | 반영 | - |
| 그날 보류이고 등록 차이만 있으면 아무 알림도 없다 | lens-adversarial, lens-grounding | Task 5 판정 4 | 반영 | - |
| 등록이 바뀌지 않은 PC 에서 release 와 폴더(main)를 비교하면 main 병합마다 실패로 세어진다 | lens-adversarial | 설계와 다르게 정한 점 첫 항목 | 반영 | - |
| 방법 1·2 를 모두 만드는 과설계, add 는 settings.json 을 고치지 않는다 | lens-adversarial | 설계와 다르게 정한 점 둘째 항목, Task 6 | 반영 | - |
| 폴더 안 git 업데이트 전 남은 시간 부족이 등록 실패로 세어진다 | lens-adversarial | Task 6 처리 순서 3 | 반영 | - |
| 사용 중이 아닌 실패에도 폴더 안 git 업데이트를 해 1680행 검사와 충돌 | lens-adversarial | Task 6 처리 순서 3 | 반영 | - |
| checkout 에 강제 옵션이 없어 직접 수정이 있으면 거부된다 | lens-adversarial | Task 6 Update-CloneInPlace | 반영 | - |
| 등록 ref 판정의 위치(기존 continue 앞뒤)가 정해지지 않았다 | lens-adversarial | Task 5 판정 1·2 | 반영 | - |
| 마켓플레이스 실패에 Fail 호출과 종료 코드 시험이 없다 | lens-adversarial | Task 7 동작 3 | 반영 | - |
| 훅 함수를 떼어 실행하는 시험에 의존 함수·변수가 빠졌다 | lens-adversarial | Task 2·3 Step 1 | 반영 | - |
| style-guide 40행 정의가 spec 의 「낮다」와 다르다 | lens-adversarial, lens-grounding | Task 9 Step 1 | 반영 | - |
| 작업 브랜치가 feat/version-release 가 아닐 수 있다 | lens-adversarial | Global Constraints 첫 항목 | 기각 | 같은 세션의 `git branch --show-current` 출력이 `feat/version-release`, `git log` 첫 줄이 `26fd3a0`(세션 시작 스냅숏은 다른 워크트리 기준) |
| 훅이 packed-refs 를 새로 읽는 것은 2026-12-08 승인 범위 밖이다 | lens-grounding | Global Constraints, Task 3 | 사용자 | - |

lens-grounding notes 의 「Read-Json 이 이미 읽는 파일 수를 세므로 2번 센다」도 Task 2 Interfaces 에 반영했다.
