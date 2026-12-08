# 버전 릴리즈 전환 설계 검토 기록

대상: `docs/superpowers/specs/2026-12-08-version-release-design.md`

실행한 검토자: lens-adversarial(design), lens-grounding(spec). 검토자를 한 번씩만 실행했다. 커버리지 공백은 없다. 선행연구는 실행하지 않았다. 이미 운영 중인 업데이트 장치를 클로드 코드의 공식 버전 방식으로 바꾸는 작업이라 새 시도가 아니다. 검토자 원본 출력은 대화에만 있고 파일로 저장하지 않았다.

그 전에 같은 제안의 초안(대화용 메모)을 lens-adversarial 로 한 번 검토했고, 13건 중 사용자가 2026-12-08 에 직접 답한 항목(전환 때 남는 PC, 버전 올리기를 잊은 변경, 플러그인 사이 의존, 되돌리기, 보호 없는 main, 읽는 파일 증가, 하루 한 번 제한, develop 브랜치)은 이번 검토에서 다시 다루지 않았다.

지적 수: lens-adversarial 7건, lens-grounding 9건. 기각 0건.

| 지적 | source | 위치 | 처분 | 기각 근거 |
|---|---|---|---|---|
| 마켓플레이스 차이 요청에 그날 보류가 적용되는지 정하지 않음, 보류 알림에 늦은 대상이 안 나옴 | lens-adversarial | 세션 점검 훅 절 | 반영 | - |
| 마켓플레이스 업데이트 실패가 updateFails 에 세어지는지 정하지 않음 | lens-adversarial | 동기화 절, 구현자에게 남긴 결정 | 반영 | - |
| 보류 알림의 → 오른쪽은 commit 번호라 「자르지 않는다」가 40자를 출력함, 534행 누락 | lens-adversarial, lens-grounding | 보류 알림 문단 | 반영 | - |
| 내려받은 마켓플레이스 commit 번호를 읽지 못할 때(packed-refs) 처리 없음 | lens-adversarial | 세션 점검 훅·동기화 절 | 반영 | - |
| 긴급 수정 절차에 버전 규칙 없음 | lens-adversarial | 릴리즈 운영 | 반영 | - |
| 고칠 시험 범위 누락(1090, 1157-1211, 1525, 1577-1580행) | lens-adversarial | 함께 고칠 파일 | 반영 | - |
| 「최신 버전」이 commit 번호와 version 을 함께 가리킴, 용어표 40·41행 누락 | lens-adversarial, lens-grounding | 본문 전반, style-guide 행 | 반영 | - |
| 지금 코드가 0.1.0 에서 오류로 멈춘다는 단정은 틀림(지금은 gitCommitSha 를 자름) | lens-grounding | 동기화 알림 문단 | 반영 | - |
| 이전 설계 284행이 수정 목록에서 빠짐 | lens-grounding | 함께 고칠 파일 | 반영 | - |
| 「릴리즈」「commit 번호」 용어 추가 계획 없음 | lens-grounding | style-guide 행 | 반영 | - |
| 「저장소」 단독 사용 | lens-grounding | 여러 곳 | 반영 | - |
| 「옛」 사용 | lens-grounding | 전환 절 | 반영 | - |
| 개수를 고유어 수사로 씀 | lens-grounding | 여러 곳 | 반영 | - |
| 읽는 파일 추가를 사용자가 승인했다는 근거가 원문에 없음 | lens-grounding | 세션 점검 훅 절 | 반영(사용자가 한 말을 그대로 적고, 그 답을 승인으로 받았다고 고쳐 씀) | - |
