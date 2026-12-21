# git 명의 점검 제거 설계 검토 기록

대상은 `docs/superpowers/specs/2026-12-14-git-identity-removal-design.md` 다.

실행한 렌즈: `lens-adversarial`(design) 지적 4건, `lens-grounding`(spec) 지적 6건. 렌즈를 한 번씩만 실행했다. 커버리지 공백은 없다. 옛 렌즈 비교는 실행하지 않았다(이 저장소의 앞선 기록과 같다). 선행연구는 기존 기능을 줄이는 설계라 실행하지 않았다. 기각은 0건이다. 겹친 지적을 합쳐 9건이다.

| 지적 | source | 위치 | 처분 | 기각 근거 |
|---|---|---|---|---|
| 질문 14 를 통째로 지우면 로그인 안내가 쓰는 `$browserHint` 도 사라진다 | lens-adversarial | 설계 1번 | 반영 | - |
| 승인 기록이 남은 PC 를 검사하라는 기준과 테스트에 `approvedEmail` 을 남기지 말라는 기준이 상충한다 | lens-adversarial, lens-grounding | 완료 기준 | 반영 | - |
| `kw-github` 는 GitHub 에 등록한 메일이라고 묻지 않는다 | lens-adversarial | 설계 5번 | 반영 | - |
| 다른 사람 메일이 저장된 PC 에서는 강제 push 검사도 틀린다 | lens-adversarial | 남는 한계 | 반영 | - |
| 질문 번호와 개수를 고정한 검사 2개와 인용한 문서가 바뀐다 | lens-grounding | 설계 1번 | 반영 | - |
| `kw-github` 의 예전 기본 branch 합치기는 명의를 확인하지 않는다 | lens-grounding | 설계 5번 | 반영 | - |
| 실험 조건에 `HOME` 없음이 빠졌다 | lens-grounding | 확인한 사실 | 반영 | - |
| 보호 규칙에 관한 이전 사용자 결정이 바뀐다고 밝히지 않았다 | lens-grounding | 머리말 | 반영 | - |
| 컨트롤 타워 설계에서 고칠 다른 곳이 대체 범위에 빠졌다 | lens-grounding | 머리말 | 반영 | - |

반영은 문구와 범위를 바로잡은 것이고 설계 방향은 바뀌지 않아 다시 검토하지 않았다.

렌즈 원본 JSON 은 저장하지 못했다. 에이전트 출력 파일이 비어 있었다. 지적 내용은 위 표로만 남는다.
