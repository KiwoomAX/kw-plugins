---
name: making-team-plugin
description: 부서에서 쓸 클로드 코드 플러그인을 만들거나, 이미 만든 플러그인을 직원 PC에 배포하고 자동으로 업데이트되게 할 때 연다. "우리 본부 플러그인 만들어 줘", "플러그인 업데이트가 직원한테 전달되지 않아", "플러그인 새 버전 배포", "컨트롤 타워에 등록", "release_AX 브랜치가 뭐야" 같은 말에 쓴다. 이미 설치된 플러그인을 쓰기만 할 때는 열지 않는다.
---

# 부서 플러그인을 만들고 배포하기

플러그인을 만든 사람은 업데이트 코드를 넣지 않는다. 직원 PC의 `kw-control-tower` 가 대신 업데이트한다.
개발자에게 먼저 아래 구조를 쉬운 말로 설명하고, 그다음 준비와 배포를 돕는다.

## 어떻게 업데이트되나

1. 개발자는 평소 `main` 에서 작업한다. `main` 에 올린 내용은 직원에게 가지 않는다.
2. 배포할 때만 버전을 올리고 `release_AX` 브랜치를 그 commit 으로 옮긴다.
3. 직원이 새 세션을 열거나 리쥼, 클리어, 컴팩트를 하면 `kw-control-tower` 가 `release_AX` 를 확인하고 새 버전을 설치한다.
4. 화면에 `<플러그인>: 버전이 바뀌었습니다. 1.0.0 → 1.1.0` 이 나오고, 직원이 `/reload-plugins` 를 입력하면 적용된다.

`release_AX` 가 없으면 `kw-control-tower` 가 그 마켓플레이스의 자동 업데이트를 비활성화하고 업데이트하지 않는다. 브랜치를 만들면 다음 새 세션에서 다시 활성화한다.

## 갖춰야 하는 것

| 무엇 | 어디에 |
|---|---|
| 플러그인 목록 | 저장소의 `.claude-plugin/marketplace.json` |
| 버전(`1.0.0` 형식) | 플러그인 폴더의 `.claude-plugin/plugin.json`. 두 곳에 적으면 이 값이 우선하므로 한 곳에만 적는다 |
| 배포 브랜치 | GitHub 저장소의 `release_AX` |
| 저장소 읽기 권한 | 비공개 저장소이면 직원마다 필요하다. 권한이 없으면 업데이트되지 않고, 7일이 지나야 직원에게 알림이 나온다 |
| 저장소 위치 | GitHub 의 `KiwoomAX`. 다른 곳에 두면 외부 저장소로 보아 자동 업데이트를 비활성화한다 |
| 브랜치 보호 | `release_AX` 에 아무나 push 하지 못하게 GitHub 에서 제한한다. 이 브랜치가 바뀌면 전 직원에게 바로 배포된다 |

버전을 올리지 않고 `release_AX` 만 옮기면 이미 설치한 직원에게 가지 않는다.
세션이 시작될 때 할 작업이 있으면 그 플러그인의 세션 시작 훅에 두고, 여러 번 실행해도 결과가 같게 만든다.

## 배포

아래 명령은 직원 PC에 배포하는 명령이다. 개발자가 이번 배포를 지시했을 때만 실행하고, 실행하기 전에 올릴 버전과 commit 을 보여 준다.

```powershell
git fetch origin
git push origin <배포할 commit>:refs/heads/release_AX
```

`--force` 는 쓰지 않는다. 거절되면 `release_AX` 에 `main` 에 없는 commit 이 있거나 PR 로만 바꾸도록 보호된 것이므로 개발자와 먼저 확인한다. 보호된 저장소는 배포할 commit 의 브랜치로 `release_AX` 에 PR 을 만들어 병합한다.
되돌릴 때도 버전을 낮추지 않는다. 이전 내용을 다시 넣고 버전을 올려 배포한다.

## 직원이 처음 한 번 할 것

1. 직원이 클로드 코드에 입력한다.

   ```
   /plugin marketplace add <소유자>/<저장소>#release_AX
   /plugin install <플러그인>@<마켓플레이스>
   ```

2. 자동 업데이트를 켠다. 직접 만든 마켓플레이스는 꺼진 상태로 등록된다. `/plugin` 을 입력하고 Marketplaces 에서 그 마켓플레이스를 골라 자동 업데이트를 켠다. 켜지 않으면 `kw-control-tower` 도 업데이트하지 않는다.

이후에는 할 것이 없다. `kw-control-tower` 가 없는 PC에서는 클로드 코드의 자동 업데이트만 동작하고, 언제 업데이트될지 정해져 있지 않다.

## 업데이트가 되지 않는다고 할 때

1. 그 PC의 `~/.claude/settings.json` 의 `extraKnownMarketplaces` 를 먼저 보고, 거기 없으면 `~/.claude/plugins/known_marketplaces.json` 을 본다. `autoUpdate` 가 `true` 이고 `source.ref` 가 `release_AX` 여야 한다. 두 파일의 값이 다르면 `settings.json` 이 우선이다.
2. `git ls-remote <저장소 주소> refs/heads/release_AX` 로 권한과 브랜치를 확인한다.
3. `release_AX` 에 적힌 버전이 설치된 버전보다 높은지 본다.
4. 사용자 범위로 설치했는지 본다. 프로젝트 범위로만 설치한 플러그인은 `kw-control-tower` 가 업데이트하지 않는다.
5. `~/.claude/kw-control-tower.state` 에서 `unchecked-<마켓플레이스>` 는 GitHub 를 확인하지 못하기 시작한 날짜이고, `fails-<마켓플레이스>` 는 그날의 실패 횟수와 플러그인이다.
6. `~/.claude/kw-control-tower.sync.log` 에서 11단계의 출력을 본다.

플러그인을 목록에서 빼거나 이름을 바꾸면 이미 설치한 PC 에는 이전 플러그인이 업데이트 없이 남는다. 새 이름은 직원이 다시 설치해야 하므로 이름은 처음에 정하고 바꾸지 않는다.
