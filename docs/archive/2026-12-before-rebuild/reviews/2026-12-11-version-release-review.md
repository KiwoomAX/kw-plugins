# 버전 릴리즈 전환 설계 검토 기록 (release 브랜치 방식)

대상: `docs/superpowers/specs/2026-12-08-version-release-design.md` (2026-12-11 에 `develop` 방식에서 `release` 방식으로 바꾼 판)

실행한 검토자: lens-adversarial(design), lens-grounding(spec). 검토자를 한 번씩만 실행했다. 커버리지 공백은 없다. 옛 렌즈 비교는 하지 않았다. 선행연구는 실행하지 않았다. Claude Code 공식 문서가 정한 브랜치 고정 마켓플레이스(`owner/repo#ref`)를 쓰는 작업이라 새 시도가 아니며, 문서에 없는 동작은 시험 PC 확인 항목으로 두었다. 검토자 원본 출력은 같은 이름의 폴더에 있다.

지적 수: lens-adversarial 8건, lens-grounding 7건. 겹친 3건을 합쳐 12건. 기각 0건.

| 지적 | source | 위치 | 처분 | 기각 근거 |
|---|---|---|---|---|
| 사용 중인 마켓플레이스 폴더는 `Update-CloneInPlace` 가 `@{u}` 로 되돌려 등록이 release 여도 폴더가 main 을 따라감. 확인도 등록 파일만 봄 | lens-adversarial | 마켓플레이스 등록 바꾸기, 바꾸지 않는 것 | 반영 | - |
| `settings.json` 의 `extraKnownMarketplaces` 등록을 바꾸지 않음 | lens-adversarial, lens-grounding | 마켓플레이스 등록 바꾸기 | 반영 | - |
| 등록이 없는 PC 를 새로 등록하는 경로가 `manifest.json` 의 repo 로 main 을 받음. 기준값 위치 없음 | lens-adversarial, lens-grounding | 함께 고칠 파일 | 반영 | - |
| 등록 차이 요청이 그날 보류 조건에 없음 | lens-adversarial | 세션 점검 훅 보류 조건 | 반영 | - |
| 등록 바꾸기 실패의 하루 3번 상한이 `KWCT_REMOTE_HEAD` 조건과 충돌 | lens-adversarial | 등록 바꾸기 확인, 보류 조건 | 반영 | - |
| 전환 뒤 main 병합 중지는 세션을 열지 않은 PC 를 못 거르는 과설계 | lens-adversarial | 전환 | 반영 | - |
| setup.ps1 2373행은 변수를 쓰고 값은 304행 | lens-adversarial, lens-grounding | 전환, 이 코드 저장소 밖의 작업 | 반영 | - |
| README·CLAUDE.md·PR 양식이 전환 릴리즈보다 먼저 main 에 들어가면 잘못 안내 | lens-adversarial | 함께 고칠 파일, 전환 | 반영 | - |
| 그날 보류 안내 문구가 session-check 의 실제 문구와 다름 | lens-grounding | 알림 형식 | 반영 | - |
| 시험 1532행은 update 가 아니라 install 가짜 명령 | lens-grounding | 시험 변경 | 반영 | - |
| 이전 설계 250·282행(ref 지정 마켓플레이스 비교 제외)이 수정 목록에 없음 | lens-grounding | 함께 고칠 파일 | 반영 | - |
| README 57·85행과 session-check 머리 주석의 「최신 버전」 용어가 수정 목록에 없음 | lens-grounding | 용어, 함께 고칠 파일 | 반영 | - |
