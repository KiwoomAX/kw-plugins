# 플러그인 업데이트 전담 설계 검토 기록

대상: `docs/superpowers/specs/2026-12-14-plugin-updater-design.md`
실행: lens-adversarial(`design`), lens-grounding(`spec`). 렌즈를 한 번씩만 실행했다. 커버리지 공백은 없다.
지적 수: lens-adversarial 11건, lens-grounding 9건. 합쳐서 15건. 기각 0건.
선행연구: 실행하지 않았다. 이미 하던 업데이트 확인을 한 곳으로 모으는 작업이다.

| 지적 | source | 위치 | 처분 | 기각 근거 |
|---|---|---|---|---|
| 단계 전체 보류 장치와 호출별 제한 시간이 빠져 한 부서의 고장이 모두를 멈춘다 | 두 렌즈 | 「동기화 11단계」 | 반영 | - |
| 2단계가 설치와 활성화까지 해 '업데이트 확인만'과 다르다 | lens-adversarial | 「확인 시점」 | 반영 | - |
| 이미 설치한 PC의 첫 등록과 파일이 빠진 버전의 회복 방법이 없다 | lens-adversarial | 「등록 파일」 | 반영 | - |
| afterUpdate 가 실행되지 않는 조건과 실패 뒤 처리가 없다 | lens-adversarial | 「등록 파일」 | 반영 | - |
| 버전이 없는 플러그인을 맡길 자동 업데이트가 기본으로 꺼져 있다 | 두 렌즈 | 「등록 파일」 | 반영 | - |
| plugin.json 의 버전이 우선하는데 marketplace.json 만 본다 | lens-grounding | 「등록 파일」 | 반영 | - |
| 실패 알림의 이름이 kw-plugins 로 고정되어 있다 | 두 렌즈 | 「알림」 | 반영 | - |
| 백그라운드 실패가 하루 3번의 횟수를 쓴다 | lens-adversarial | 「확인 시점」 | 반영 | - |
| scripts/plugin-updates.ps1 이 무엇인지 적지 않았다 | 두 렌즈 | 「disciplined-coder」 | 반영 | - |
| 한 마켓플레이스에서 ref 가 서로 다를 때의 동작이 없다 | lens-adversarial | 「세션 점검 훅」 | 반영 | - |
| '등록 파일'이 두 대상을 가리킨다 | lens-adversarial | 「세션 점검 훅」 | 반영 | - |
| kw-control-tower 로 대표하는 사용자 결정이 적혀 있지 않다 | lens-grounding | 「알림」 | 반영 | - |
| 합의한 첫 줄을 바꾸는 범위가 적혀 있지 않다 | lens-grounding | 「알림」 | 반영 | - |
| 함께 고칠 시험과 문서의 목록이 없다 | lens-grounding | 문서 전체 | 반영 | - |
| 훅이 git 을 새로 실행하는데 사용자 승인이 없다 | 두 렌즈 | 「세션 점검 훅」 | 사용자 | - |
