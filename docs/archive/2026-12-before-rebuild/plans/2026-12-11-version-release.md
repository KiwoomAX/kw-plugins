# 버전 릴리즈 전환 구현 계획

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 사내 PC 의 플러그인이 `release` 브랜치에서 버전이 올라갈 때만 업데이트되도록 컨트롤 타워(세션 점검 훅과 동기화)를 고친다.

**Architecture:** 세션 점검 훅은 GitHub `release` 의 최신 commit 번호, 내려받은 마켓플레이스의 commit 번호와 버전, 설치된 버전, 마켓플레이스 등록의 `ref` 를 비교해 동기화 단계 1·2 를 요청한다. 동기화 단계 1 은 등록을 `release` 로 바꾸고, 단계 2 는 버전이 다른 플러그인만 업데이트한다. 알림은 `kw-plugins : 0.1.0 → 0.2.0` 한 줄로 적는다.

**Tech Stack:** PowerShell 7(`hooks/session-check.ps1` 은 .NET 직접 호출, `scripts/sync.ps1` 은 일반 명령), git, `curl.exe`, 시험은 `tests/test_control_tower.ps1` 의 `Check`.

**Spec:** `docs/superpowers/specs/2026-12-08-version-release-design.md`

## Global Constraints

- 작업 브랜치는 `feat/version-release` 다. README·`CLAUDE.md`·PR 양식(이미 이 브랜치에 commit 됨)은 이 구현과 같은 병합으로 `main` 에 들어가야 하므로, 구현이 끝나기 전에 이 브랜치를 `main` 에 병합하지 않는다.
- 버전은 `.claude-plugin/marketplace.json` 의 플러그인 항목 6개에만 같은 값으로 적는다. 첫 값은 `0.1.0`. `plugin.json` 에는 `version` 을 적지 않는다.
- 버전 형식은 `^\d+\.\d+\.\d+$` 다. 버전 문자열은 자르지 않는다(`Substring(0, 7)` 금지).
- 화면에는 commit 번호를 적지 않는다.
- 알림 첫 줄은 그대로: `kw-control-tower: 다시 켜야 새 버전이 적용됩니다.`, `kw-control-tower: 플러그인 버전 알림`.
- 알림 둘째 줄 이하(설계 「알림 형식」 표 원문):
  - 업데이트함: `  - kw-plugins : 0.1.0 → 0.2.0`
  - 플러그인 업데이트 실패: `  - kw-plugins : 0.1.0 → 0.2.0 업데이트에 실패했습니다: kw-devops` (실패한 플러그인 이름을 쉼표로 나열) 뒤에 직접 실행할 명령
  - 마켓플레이스 업데이트 실패: `  - kw-plugins : GitHub 에 새 릴리즈가 있지만 받지 못했습니다.` 뒤에 `claude plugin marketplace update kiwoom-ax`
  - 그날 보류: 위 실패 줄 중 해당하는 줄과 `오늘 업데이트가 막혀 다시 시도하지 않았습니다. …`(session-check.ps1 774행)
- 이전 버전: 설치된 버전 중 가장 낮은 값. 하나라도 버전 형식이 아니면 `이전 버전`.
- 세션 점검 훅이 새로 읽는 파일은 내려받은 마켓플레이스의 `marketplace.json` 1개다(2026-12-08 승인). 설계 88행이 요구한 `.git\packed-refs` 읽기(Task 3)는 승인 범위 밖이라 사용자 승인을 받기 전에는 구현하지 않는다(2026-12-11 검토에서 사용자에게 올림). 그 밖의 파일·외부 프로그램을 늘리지 않는다. 훅 자체 실행 시간 200밀리초를 넘는지 구현 뒤 측정한다.
- 하루 3번 실패 보류(`updateFails`, `$heldToday`)는 그대로 두고 마켓플레이스 차이와 등록 `ref` 차이에도 적용한다.
- 문서·주석·화면 문구는 `docs/style-guide.md` 를 따른다.
- 세션 점검 훅과 동기화의 같은 이름 함수는 같은 값을 봐야 한다(기존 원칙). 이 계획은 함수를 두 파일에 각각 둔다(설계 「구현자에게 남긴 결정」).

## 설계와 다르게 정한 점

- **GitHub 에서 읽는 브랜치는 등록의 `ref` 가 아니라 `manifest.json` 의 `ref` 다.** 설계 84행은 `Get-RemoteHead` 가 등록의 `ref` 를 받는다고 적었다. 등록을 아직 바꾸지 않은 PC 에서 등록의 `ref`(없음, 즉 `main`)를 읽으면, 동기화가 등록을 `release` 로 바꾼 직후 내려받은 마켓플레이스(`release`)와 훅이 넘긴 최신 commit 번호(`main`)가 달라 마켓플레이스 업데이트 실패로 세어진다. 목표 브랜치(`release`)를 읽으면 전환 세션에서도 두 값이 같다. 다만 등록이 아직 `release` 가 아닌 PC 에서 `release` 와 폴더(`main`)를 비교하면 `main` 에 병합할 때마다 다르다고 나오므로, 훅의 마켓플레이스 차이 판정과 동기화의 GitHub 비교는 **등록이 `release` 로 확인된 마켓플레이스에만** 한다. 등록이 다른 PC 는 등록 차이(단계 1)와 등록 바꾸기 실패(`Kind='marketplace'`)로만 다룬다.
- **등록 바꾸기는 설계의 방법 2 하나만 만든다.** 설계는 시험 PC 결과로 방법 하나를 고르게 했다. 방법 1(같은 이름으로 다시 `add`)은 `known_marketplaces.json` 만 바꿀 수 있고 `settings.json` 의 `extraKnownMarketplaces` 는 고치지 않으므로, 두 등록 파일을 모두 `release` 로 맞추려면 방법 1 이 성공해도 방법 2 의 파일 수정이 필요하다. 그래서 방법 2(두 등록 파일에 `ref` 를 넣고 `marketplace update`, 업데이트가 성공했는데 폴더가 `release` 가 아니면 폴더 안에서 git 으로 옮김)만 만든다. 방법 3(`remove` 뒤 `add`)도 만들지 않는다. 시험 PC 확인 5번(Task 10)에서 방법 2 가 등록이나 폴더를 바꾸지 못하면 병합하지 않고 사용자에게 올린다.

## Review Focus

- 일부 플러그인만 업데이트된 PC(설치된 버전이 `0.1.0` 과 commit 번호로 섞임): 이전 버전은 `이전 버전` 으로 나오고 오류로 멈추지 않아야 한다. Task 2 시험.
- `marketplace.json` 항목의 버전이 서로 다르거나 형식이 틀린 마켓플레이스: 버전 비교를 건너뛰고 업데이트를 하지 않아야 한다. Task 2·5·7 시험.
- GitHub 에 `release` 브랜치가 없거나 응답에 `refs/heads/release` 줄이 없음(전환 전, 오타): 최신 commit 번호를 `$null` 로 보고 내려받은 마켓플레이스와 비교하며 실패 횟수를 세지 않아야 한다. Task 4 시험.
- 두 등록 파일 중 `settings.json` 쪽에만 `ref` 가 없음: 단계 1 을 요청하고 동기화가 두 파일 모두 고쳐야 한다. Task 5·6 시험.
- `main` 하나만 내려받은(single-branch) 마켓플레이스 폴더: 폴더 안 git 업데이트가 `release` 를 명시해 받아 `refs/heads/release` 로 옮겨야 한다. Task 6 시험.

---

### Task 0: 시험 PC 에서 전제 확인 (구현 전, 사용자 PC 작업)

설계 「전환 전에 시험 PC 에서 확인할 것」 1·5·6번은 코드 없이 손으로 확인할 수 있고, 실패하면 Task 1-9 를 다시 써야 하므로 먼저 한다(2026-12-11 접근 검토).

- [ ] **Step 1: 확인 1번.** 임시 마켓플레이스(개인 GitHub 저장소나 로컬 폴더)에 `marketplace.json` 항목에만 `"version": "0.1.0"` 을 적은 플러그인을 설치하고 `installed_plugins.json` 의 `version`·`gitCommitSha` 를 기록한다. `version` 이 `0.1.0` 이 아니면 멈추고 사용자에게 올린다.
- [ ] **Step 2: 확인 5번.** 그 마켓플레이스 등록(`known_marketplaces.json`·`settings.json`)에 `"ref": "release"` 를 넣고 `claude plugin marketplace update <이름>` 을 실행해 폴더 `.git\HEAD` 가 `refs/heads/release` 로 옮겨지는지, 설치된 플러그인이 남아 있는지 본다. 옮겨지지 않으면 폴더 안 git 으로 옮기는 경로(Task 6)만으로 충분한지 사용자에게 올린다.
- [ ] **Step 3: 확인 6번.** 등록이 `release` 인 상태에서 `release` 에만 버전을 올린 commit 을 push 하고, 다음 세션에 클로드 코드의 자동 업데이트가 새 버전을 설치하는지 본다.
- [ ] **Step 4: 결과 기록.** 설계 문서 끝(마커 위)에 결과를 적고 commit 한다.

### Task 1: 버전과 기준값 기록

**Files:**
- Modify: `.claude-plugin/marketplace.json` (플러그인 항목 6개)
- Modify: `plugins/kw-control-tower/manifest.json` (`marketplaces` 의 `kiwoom-ax` 항목, 2행 `_comment`)
- Test: `tests/test_control_tower.ps1` (104-108행 근처)

**Interfaces:**
- Produces: `manifest.json` 의 우리 마켓플레이스 항목 `{ "name": "kiwoom-ax", "repo": "KiwoomAX/kw-plugins", "ours": true, "ref": "release" }`. 이후 Task 는 `Get-Prop $mk 'ref'` 로 읽는다.

- [ ] **Step 1: 실패하는 시험 추가.** 105행 검사 바로 뒤에 둔다. 104행 주석 「버전을 점검에 쓰지 않기로 했으므로」를 「버전은 marketplace.json 에만 적는다. plugin.json 의 값이 마켓플레이스 항목의 값보다 앞서기 때문이다」로 고친다.

```powershell
Check 'marketplace.json 의 플러그인 항목 버전은 모두 없거나 모두 같은 MAJOR.MINOR.PATCH 다' {
    $m = Get-Content (Join-Path $repo '.claude-plugin\marketplace.json') -Raw | ConvertFrom-Json
    $v = @($m.plugins | ForEach-Object { "$($_.version)" })
    $u = @($v | Select-Object -Unique)
    ($v.Count -ge 6) -and ($u.Count -eq 1) -and (($u[0] -eq '') -or ($u[0] -match '^\d+\.\d+\.\d+$'))
}
Check 'manifest.json 의 우리 마켓플레이스가 release 를 기준으로 한다' {
    $mf = Get-Content (Join-Path $plugin 'manifest.json') -Raw | ConvertFrom-Json
    (@($mf.marketplaces | Where-Object { $_.ours -eq $true -and $_.ref -eq 'release' }).Count -eq 1)
}
```

- [ ] **Step 2: 실행해 확인.** `pwsh -NoProfile -File tests\test_control_tower.ps1 2>&1 | Select-String 'marketplace.json 의 플러그인 항목|release 를 기준'` → 버전 검사는 `ok`(아직 버전이 없음), manifest 검사는 `FAIL`.
- [ ] **Step 3: 값 기록.** manifest 항목에 `"ref": "release"` 를 넣는다. `marketplace.json` 의 `"version": "0.1.0"` 은 여기서 넣지 않는다. 기능 변경과 버전 올리기를 섞지 않는 규칙에 따라 Task 10 Step 2 의 별도 commit 으로 넣는다. 시험 PC 확인·시나리오 시험은 버전을 가짜 폴더에 직접 쓰므로 이 값에 의존하지 않는다. manifest `_comment` 의 「GitHub 에 업로드하는 것이다. 각 PC에서는 다음 세션이 …」 문장을 「`release` 에 릴리즈한 뒤 각 PC 의 다음 세션에서 동기화된다」는 뜻으로 고친다.
- [ ] **Step 4: 두 검사가 `ok` 인지 확인.** Step 2 명령 → 두 줄 모두 `ok`. `claude plugin validate ./` 가 0 으로 끝나는지도 본다.
- [ ] **Step 5: Commit** `feat(kw-control-tower): manifest 에 release 기준 추가`

### Task 2: 버전 읽기와 이전 버전 표시 함수

**Files:**
- Modify: `plugins/kw-control-tower/hooks/session-check.ps1` (`Get-MarketplaceHead` 뒤)
- Modify: `plugins/kw-control-tower/scripts/sync.ps1` (`Get-MarketplaceHead` 뒤)
- Test: `tests/test_control_tower.ps1` (1043행 「같은 방식으로 ref 를 읽는다」 근처)

**Interfaces:**
- Produces (두 파일에 같은 이름·같은 동작으로):
  - `Get-ReleasedVersion([string]$Dir) -> [string] 또는 $null` — `$Dir\.claude-plugin\marketplace.json` 의 `plugins[].version` 이 모두 있고, 모두 같고, 버전 형식이면 그 값. 아니면(파일 없음·읽기 실패 포함) `$null`. 훅 쪽은 `Read-Json` 을 쓴다. `Read-Json` 이 읽는 파일 수를 이미 세므로 따로 `$script:Budget.Files++` 하지 않는다.
  - `Get-OldVersionText([string[]]$Versions) -> [string]` — 하나라도 버전 형식이 아니거나 비었으면 `'이전 버전'`, 아니면 `[version]` 으로 비교한 가장 낮은 값의 원래 문자열.

- [ ] **Step 1: 실패하는 시험 추가.** 기존 시험처럼 `[regex]::Match($hookSrc, '(?s)function Get-ReleasedVersion \{.*?\n\}')` 로 함수를 떼어 실행한다. 훅 쪽은 의존하는 `Join-PathText`·`Test-Exists`·`Read-Json`·`Get-Prop` 도 같은 방식으로 떼어 먼저 실행하고, `$script:Budget = @{ Files = 0; Registry = 0 }` 와 `$script:U8 = [System.Text.UTF8Encoding]::new($false)` 를 정의한다(1075-1077행이 `Get-Prop` 을 함께 떼는 방식). 동기화 쪽도 `Read-Json`·`Get-Prop` 을 함께 뗀다. 동기화 쪽도 `$syncSrc`(없으면 `$syncText` 처럼 파일을 읽어 둔다)에서 같은 방식으로 떼어 같은 기대값을 확인한다. 임시 폴더에 `.claude-plugin\marketplace.json` 을 만들어 본다.
  - `'플러그인 항목 버전이 모두 0.2.0 이면 0.2.0 을 읽는다'` → `'0.2.0'`
  - `'항목 버전이 서로 다르거나 빠졌거나 형식이 틀리면 $null 이다'` → `{0.2.0, 0.3.0}`, `{0.2.0, 없음}`, `{abc123def456, abc123def456}`, 파일 없음 모두 `$null`
  - `'이전 버전은 가장 낮은 값이고 버전 형식이 아니면 이전 버전으로 적는다'` → `('0.10.0','0.2.0')` 은 `'0.2.0'`, `('0.1.0','c875eb136526')` 은 `'이전 버전'`, `@()` 은 `'이전 버전'`
- [ ] **Step 2: 실행해 실패 확인.** 세 검사 `FAIL`(함수 없음).
- [ ] **Step 3: 두 파일에 두 함수 구현.**
- [ ] **Step 4: 세 검사 `ok` 확인.**
- [ ] **Step 5: Commit** `feat(kw-control-tower): 릴리즈된 버전 읽기와 이전 버전 표시 함수`

### Task 3: 내려받은 마켓플레이스의 commit 번호를 packed-refs 에서도 읽기

**시작 조건:** 세션 점검 훅이 `.git\packed-refs` 를 새로 읽는 데 사용자 승인이 있어야 한다(Global Constraints). 승인이 없으면 이 Task 는 동기화 쪽만 구현하고 훅 쪽은 지금처럼 ref 파일이 없으면 `$null` 을 돌려준다. 이때 질문 11 은 GitHub 를 읽은 세션에서 마켓플레이스 차이로 보고 단계 1 을 요청한다(설계 88행의 앞 문장).

**Files:**
- Modify: `plugins/kw-control-tower/hooks/session-check.ps1:203-227`
- Modify: `plugins/kw-control-tower/scripts/sync.ps1:321-341`
- Test: `tests/test_control_tower.ps1`

**Interfaces:**
- Produces: `Get-MarketplaceHead([string]$Dir)` 시그니처는 그대로. `HEAD` 가 `ref: refs/heads/<b>` 인데 그 파일이 없으면 `.git\packed-refs` 에서 `^([0-9a-f]{40}) refs/heads/<b>$` 줄을 찾아 돌려준다. 훅 쪽은 읽는 파일 수를 `$script:Budget.Files++` 로 센다.

- [ ] **Step 1: 실패하는 시험.** `'packed-refs 만 있는 내려받은 마켓플레이스에서도 commit 번호를 읽는다'` — 임시 `.git` 에 `HEAD`=`ref: refs/heads/release`, `packed-refs` 에 `# pack-refs with: peeled fully-peeled sorted`, `$shaOld refs/heads/main`, `$shaNew refs/heads/release` 를 적고 두 파일의 함수가 모두 `$shaNew` 를 돌려주는지 본다. ref 파일과 packed-refs 가 모두 있으면 ref 파일 값을 쓰는지도 같은 검사에서 본다. 1043행 검사(같은 방식으로 ref 를 읽는다)가 여전히 통과해야 한다.
- [ ] **Step 2: 실패 확인.**
- [ ] **Step 3: 두 함수 수정.**
- [ ] **Step 4: 새 검사와 1043행 검사 `ok` 확인.**
- [ ] **Step 5: Commit** `feat(kw-control-tower): packed-refs 로 옮겨진 마켓플레이스 commit 번호 읽기`

### Task 4: GitHub 의 release 브랜치 최신 commit 번호 읽기

**Files:**
- Modify: `plugins/kw-control-tower/hooks/session-check.ps1:229-264`
- Test: `tests/test_control_tower.ps1:1050-1082`, 1110-1115(가짜 curl)

**Interfaces:**
- Produces:
  - `Get-RemoteUrl($Source) -> [string] 또는 $null` — `ref` 가 있어도 주소를 만든다(`ref` 검사 삭제). 나머지 동작 그대로.
  - `Get-RemoteHead([string]$Url, [string]$Ref) -> [string] 또는 $null` — `$Ref` 가 비었으면 지금처럼 `([0-9a-f]{40}) HEAD`, 있으면 `([0-9a-f]{40}) refs/heads/<Ref>(\x00|\n|$)` 를 찾는다. 그 줄이 없으면 `$null`.

- [ ] **Step 1: 시험 수정과 추가.**
  - 1073행 검사의 이름을 `'GitHub 주소를 source 에서 만들고 ref 가 있어도 만든다'` 로 바꾸고 마지막 조건을 `(Get-RemoteUrl ([pscustomobject]@{ source = 'github'; repo = 'a/b'; ref = 'v1' })) -eq 'https://github.com/a/b.git'` 로 바꾼다.
  - `'ref 를 주면 info/refs 의 refs/heads/<ref> 줄을 읽는다'`: 1053행 형식의 응답에 `0040$shaOld refs/heads/main`, `0043$shaNew refs/heads/release` 를 두고 `Get-RemoteHead $u 'release'` 가 `$shaNew`, `Get-RemoteHead $u ''` 가 HEAD 줄 값인지 본다.
  - `'응답에 그 브랜치가 없으면 $null 이다'`: `Get-RemoteHead $u 'release'` 에 `refs/heads/release` 줄이 없는 응답 → `$null`.
  - 가짜 curl(1110행)이 `refs/heads/release` 줄을 `$env:KWCT_STUB` 값으로 내고, HEAD·`refs/heads/main` 줄은 `$env:KWCT_STUB_MAIN` 이 있으면 그 값, 없으면 `$env:KWCT_STUB` 으로 내게 고친다.
- [ ] **Step 2: 실패 확인.**
- [ ] **Step 3: 두 함수 수정.** 머리 주석의 「기본 브랜치」를 「지정한 브랜치(없으면 기본 브랜치)」로 고친다.
- [ ] **Step 4: 검사 `ok` 확인.**
- [ ] **Step 5: Commit** `feat(kw-control-tower): ref 를 지정한 마켓플레이스도 GitHub 최신 commit 을 읽는다`

### Task 5: 세션 점검 훅 질문 11 을 버전 기준으로

**Files:**
- Modify: `plugins/kw-control-tower/hooks/session-check.ps1:480-544` (질문 11), 7-8행 머리 주석
- Test: `tests/test_control_tower.ps1:1137-1240` (`Invoke-Scenario` 와 질문 11 검사)

**Interfaces:**
- Consumes: Task 1 의 manifest `ref`, Task 2 `Get-ReleasedVersion`·`Get-OldVersionText`, Task 3 `Get-MarketplaceHead`, Task 4 `Get-RemoteUrl`·`Get-RemoteHead $url $wantRef`.
- Produces: 동기화에 넘기는 `KWCT_REMOTE_HEAD` 형식 그대로(`kiwoom-ax=<release 최신 commit 번호>`). `Add-Note` 문구:
  - 버전이 다른 플러그인이 있으면 단계 1·2(마켓플레이스 차이가 있을 때) 또는 2: `설치된 플러그인이 릴리즈된 버전이 아닙니다: <플러그인 ID 목록>`
  - 마켓플레이스 차이만 있으면 단계 1·2: `내려받은 마켓플레이스가 GitHub 의 release 와 다릅니다.`
  - 등록 `ref` 차이가 있으면 단계 1: `마켓플레이스 등록이 release 를 받지 않습니다: kiwoom-ax`

질문 11 의 판정(설계 「세션 점검 훅」 원문 기준):

1. `$wantRef = Get-Prop $mk 'ref'`. 존재하는 등록(`$m.Known`, `$m.Settings`) 각각의 `source.ref` 가 `$wantRef` 와 다르면 등록 차이. 등록이 없는 파일은 질문 5 가 다루므로 여기서 보지 않는다. 이 판정은 반복문의 기존 `continue`(500행 `$installedOf` 없음, 515행 `$target` 없음)보다 앞에 둔다. 디스크만 보므로 사내망 밖이나 폴더를 읽지 못하는 PC 에서도 판정해야 한다. 515행의 `$target` 과 그 `continue` 는 더 쓰지 않으므로 지운다.
2. 등록 차이가 없을 때만 `$remote = Get-RemoteHead (Get-RemoteUrl $src) $wantRef`, `$head = Get-MarketplaceHead <폴더>` 를 비교한다. `$remote` 가 있고 `$head` 가 없거나 서로 앞부분이 맞지 않으면 마켓플레이스 차이. 등록 차이가 있으면 GitHub 를 읽지 않고 `$remoteOf` 에도 넣지 않는다(「설계와 다르게 정한 점」).
3. `$released = Get-ReleasedVersion <폴더>`. `$released` 가 있으면 `@kiwoom-ax` 설치 플러그인의 `version` 이 `$released` 와 다른 것을 모은다. `$released` 가 `$null` 이면 이 비교를 하지 않는다. `gitCommitSha` 는 보지 않는다.
4. `$heldToday` 이면 1-3 의 어느 차이도 `Add-Note` 하지 않는다. 버전 차이가 있으면 `$heldSay` 에 `  - kw-plugins : <Get-OldVersionText 설치 버전들> → <$released> 업데이트에 실패했습니다: <플러그인 이름(@ 앞) 쉼표 나열>` 과 지금 명령 줄(533-537행 형식), 마켓플레이스 차이만 있으면 `  - kw-plugins : GitHub 에 새 릴리즈가 있지만 받지 못했습니다.` 와 `claude plugin marketplace update kiwoom-ax` 를 넣는다. 등록 차이가 있으면 등록 바꾸기 실패(`Kind='marketplace'`)로 보류된 것이므로 마켓플레이스 차이와 같은 두 줄을 넣는다. 같은 줄은 한 번만 넣는다.

- [ ] **Step 1: 시나리오 준비 고치기.** `Invoke-Scenario` 에 `-Released [string]`(내려받은 폴더 `.claude-plugin\marketplace.json` 에 그 버전으로 항목 2개를 쓴다), `-SettingsSource [hashtable]`(주면 `settings.json` 의 `extraKnownMarketplaces.kiwoom-ax.source` 로 쓴다), `-RemoteMain [string]`(→ `KWCT_STUB_MAIN`)을 추가한다. `-Source` 기본값에 `ref = 'release'` 를 넣고, `-Clone` 이 `HEAD` 를 `ref: refs/heads/release` 로, commit 번호를 `refs\heads\release` 에 쓰게 한다. `-Version` 은 설치된 버전 그대로 쓴다.
- [ ] **Step 2: 기존 검사를 새 기준으로 바꾸고 추가.** `$late = '설치된 플러그인이 릴리즈된 버전이 아닙니다'`, `$mkLate = '내려받은 마켓플레이스가 GitHub 의 release 와 다릅니다'`, `$refLate = '마켓플레이스 등록이 release 를 받지 않습니다'`.
  - 1192 → `'릴리즈된 버전과 설치된 버전이 다르면 알린다'`: `-Installed $shaOld -Version '0.1.0' -Released '0.2.0' -Clone $shaNew -Remote $shaNew` → `$late` 있음.
  - 1195 → `'버전이 같으면 commit 번호가 달라도 업데이트하지 않는다'`: `-Installed $shaOld -Version '0.2.0' -Released '0.2.0' -Clone $shaNew -Remote $shaNew` → `$late`·`$mkLate` 모두 없음.
  - 1198 → `'GitHub 를 읽지 못하면 내려받은 마켓플레이스의 버전과 비교하고 마켓플레이스 차이로 보지 않는다'`: `-Remote 'fail'` 로 `-Released '0.2.0'`/`-Version '0.1.0'` 은 `$late` 있음, `-Version '0.2.0'` 은 `$late`·`$mkLate` 없음.
  - 1202 → `'마켓플레이스만 다르면 단계 1·2 를 요청하고 버전 알림은 내지 않는다'`: `-Version '0.1.0' -Released '0.1.0' -Clone $shaOld -Remote $shaNew` → `$mkLate` 있음, `$late`·`'플러그인 버전 알림'` 없음.
  - `'release 줄을 읽는다'`: `-Remote $shaNew -RemoteMain $shaOld -Clone $shaNew -Released '0.1.0' -Version '0.1.0'` → `$mkLate` 없음.
  - `'릴리즈된 버전을 읽지 못하면 버전 비교를 하지 않는다'`: `-Released` 없이 `-Version '0.1.0' -Clone $shaNew -Remote $shaNew` → `$late` 없음.
  - `'두 등록 파일 중 하나라도 ref 가 release 가 아니면 단계 1 을 요청한다'`: `-Source @{ source='github'; repo='KiwoomAX/kw-plugins' }` → `$refLate` 있음, `-SettingsSource @{ source='github'; repo='KiwoomAX/kw-plugins' }`(known 은 기본 release) → `$refLate` 있음, 둘 다 `ref='release'` → `$refLate` 없음.
  - 1208 → `'그날 3번 실패했으면 동기화를 호출하지 않고 버전 한 줄과 명령을 알린다'`: `-Version '0.1.0' -Released '0.2.0' -Clone $shaNew -Remote $shaNew -State "updateFails=$today;3"` → `'(?m)^kw-control-tower: 플러그인 버전 알림'`, `'오늘 업데이트가 막혀'`, `'kw-plugins : 0\.1\.0 → 0\.2\.0 업데이트에 실패했습니다: kw-control-tower'`, `'(?m)^\s+claude plugin update kw-control-tower@kiwoom-ax'` 있음, `$late` 와 `$shaOld.Substring(0,7)` 없음.
  - `'그날 보류이면 마켓플레이스 차이와 등록 차이도 요청하지 않는다'`: 보류 상태에서 마켓플레이스만 다른 시나리오 → `'GitHub 에 새 릴리즈가 있지만 받지 못했습니다'` 있음, `$mkLate` 없음. 보류 상태에서 등록 `ref` 없음 → `$refLate` 없음, `'오늘 업데이트가 막혀'` 와 `'GitHub 에 새 릴리즈가 있지만 받지 못했습니다'` 있음.
  - `'등록이 release 가 아니면 GitHub 와 폴더를 비교하지 않는다'`: `-Source @{ source='github'; repo='KiwoomAX/kw-plugins' } -Clone $shaOld -Remote $shaNew` → `$refLate` 있음, `$mkLate` 없음.
  - `'폴더를 읽지 못하고 GitHub 도 읽지 못해도 등록 차이는 판정한다'`: `-Source` ref 없음, `-Clone` 없음, `-Remote 'fail'` → `$refLate` 있음.
  - 1213, 1226, 1229 의 `-Installed $shaOld -Remote $shaNew` 를 `-Version '0.1.0' -Released '0.2.0' -Clone $shaNew -Remote $shaNew` 로 바꾼다. 1220·1223·1237 처럼 업데이트가 없어야 하는 시나리오에는 `-Version '0.1.0' -Released '0.1.0' -Clone $shaNew` 를 준다.
- [ ] **Step 3: 실패 확인.** 새 검사와 바꾼 검사가 `FAIL`.
- [ ] **Step 4: 질문 11 구현.** 머리 주석(480-492행)과 7-8행의 「최신 버전」을 「최신 commit 확인」 용어로 고친다. 보류 줄에서 `Substring` 을 쓰지 않는다.
- [ ] **Step 5: 질문 11 관련 검사 모두 `ok`, 나머지 세션 점검 검사가 그대로 통과하는지 확인.** 전체 시험의 마지막 줄이 `통과 N 건, 실패 없음` 이어야 한다(Task 6-8 의 동기화 검사가 아직 옛 기준이면 그 검사만 남겨 다음 Task 에서 고친다).
- [ ] **Step 6: 훅 실행 시간 측정.** 가짜 홈 시나리오 하나를 `-Released` 포함으로 5번 실행해 `kw-control-tower.slow` 가 생기는지 본다. 생기면 값과 `files=` 를 보고에 적는다(실패로 보지 않고 사용자에게 알린다).
- [ ] **Step 7: Commit** `feat(kw-control-tower): 세션 점검이 release 최신 commit·버전·등록 ref 로 업데이트를 요청`

### Task 6: 동기화 단계 1 — 등록을 release 로 바꾸기

**Files:**
- Modify: `plugins/kw-control-tower/scripts/sync.ps1:259-280`(`Update-CloneInPlace`), `432-503`(단계 1)
- Test: `tests/test_control_tower.ps1:1514-1545`(가짜 claude), `1558-1632`(`Invoke-SyncScenario`)

**Interfaces:**
- Consumes: Task 1 manifest `ref`, Task 3 `Get-MarketplaceHead`.
- Produces:
  - `Update-CloneInPlace([string]$Name, [string]$Ref) -> bool` — `$Ref` 가 있으면 `fetch -q --depth 1 origin "+refs/heads/${Ref}:refs/remotes/origin/${Ref}"` 뒤 `origin/$Ref` 의 `marketplace.json` 을 확인하고 `checkout -q -f -B $Ref origin/$Ref` 로 옮긴다(`.git/HEAD` 가 `ref: refs/heads/$Ref`). `-f` 는 폴더 안 직접 수정을 덮어쓰는 지금 `reset --hard` 와 같은 결정(2026-10-12 사용자 결정)을 따른다. `$Ref` 가 비면 지금처럼 `@{u}`. 실패 시 되돌리기는 지금처럼 `$old` 로.
  - `Test-MarketplaceRef([string]$Name, [string]$Ref) -> bool` — `settings.json`·`known_marketplaces.json` 에 있는 `$Name` 등록의 `source.ref` 가 모두 `$Ref` 이고, 내려받은 폴더 `.git\HEAD` 가 `ref: refs/heads/$Ref` 이면 참.
  - `$script:RefFailed`(bool) — 등록 바꾸기 확인에 실패하면 참. Task 7 의 실패 횟수 계산이 쓴다.
  - 단계 1 의 등록이 없는 PC: `Invoke-Claude @('plugin','marketplace','add', "$repo#$ref")`(우리 마켓플레이스이고 `ref` 가 있을 때만 `#`).

단계 1 의 우리 마켓플레이스 처리 순서(자동 업데이트 활성화 뒤, 기존 `marketplace update` 자리):

1. `Test-MarketplaceRef` 가 참이면 지금처럼 `marketplace update` → 사용 중이면 `Update-CloneInPlace $name $ref`.
2. 거짓이면 존재하는 두 등록의 `source` 에 `ref` 를 넣어 `Save-Json` 하고(`autoUpdate` 를 고치는 467-480행과 같은 방식) `marketplace update` 를 실행한다(설계 방법 2). 업데이트가 성공했는데 폴더 `HEAD` 가 아직 `$ref` 가 아니거나, 사용 중이라 실패했으면 `Update-CloneInPlace $name $ref` 로 옮긴다. 다른 이유로 실패했으면 폴더 안 git 업데이트를 하지 않는다(기존 1679-1680행 검사 「폴더가 사용 중이어서가 아닌 실패에는 git 으로 업데이트하지 않는다」를 지킨다).
3. `Update-CloneInPlace` 를 실행해야 하는데 남은 시간이 30초 미만이면 실행하지 않고 `[void]$script:Deferred.Add(1)` 로 다음 세션에 미룬다. 이때는 등록 바꾸기 실패로 세지 않는다.
4. 미루지 않았고 마지막 `Test-MarketplaceRef` 가 거짓이면 `Fail '1' "마켓플레이스 등록을 release 로 바꾸지 못했습니다: $name" -NoStuck`, `$script:RefFailed = $true`, `$script:UpdateFailed` 에 `@{ Kind = 'marketplace'; Mk = $name }` 추가. 참이면 `Note "마켓플레이스 등록을 release 로 바꿨습니다: $name"`.

- [ ] **Step 1: 가짜 claude 와 시나리오 고치기.** 가짜 `marketplace update` 는 폴더 `HEAD` 가 가리키는 ref 파일에 `$env:STUB_NEW` 를 쓰고, `.claude-plugin\marketplace.json` 에 `$env:STUB_VER_NEW` 버전 항목을 쓴다. `STUB_UPDATE_SWITCH=yes` 이면 `known_marketplaces.json` 의 `ref` 를 보고 폴더 `HEAD` 를 그 브랜치로 바꾼다. 가짜 `marketplace add` 는 호출을 기록한다. `Invoke-SyncScenario` 에 `-Ref [string]`(두 등록 파일의 기존 ref, 기본 `'release'`), `-SettingsRef [string]`(settings 쪽만 다른 값), `-NoRegistration`, `-UpdateSwitch`, `-NoRemote` 를 추가하고, 기본 등록을 `settings.json` 과 `known_marketplaces.json` 두 곳에 `ref='release'` 로 쓴다. 폴더 `HEAD` 는 `-Ref` 값의 브랜치를 가리킨다(빈 값이면 `main`).
- [ ] **Step 2: 실패하는 시험.**
  - `'등록이 release 가 아니면 두 등록 파일을 고쳐 release 로 바꾸고 플러그인을 제거하지 않는다'`: `-Ref '' -UpdateSwitch -Steps '1'` → 두 파일 `ref` 가 `release`, 폴더 `HEAD` 가 `ref: refs/heads/release`, `Out` 에 `'마켓플레이스 등록을 release 로 바꿨습니다'`, `Calls` 에 `marketplace remove`·`plugin uninstall` 없음. `Invoke-SyncScenario` 가 돌려주는 값에 `Known`·`Settings`(두 파일 원문)와 `Head`(폴더 `HEAD` 원문)를 추가해 확인한다.
  - `'settings.json 쪽만 ref 가 없어도 고친다'`: `-SettingsRef '' -Steps '1'`(known 은 `release`) → 두 파일 `release`.
  - `'등록 바꾸기에 실패하면 마켓플레이스 실패로 적는다'`: `-Ref ''`(`-UpdateSwitch` 없음, 폴더 git 아님) → `Out` 에 `'마켓플레이스 등록을 release 로 바꾸지 못했습니다'`, 종료 코드 1.
  - `'남은 시간이 모자라면 등록 바꾸기를 미루고 실패로 세지 않는다'`: `-Ref '' -Mk 'inuse' -RealClone 'ok' -Budget 40 -Sleep 15 -Steps '1'` → `Out` 에 `'다음 세션으로 미뤘습니다'`, `'바꾸지 못했습니다'` 없음.
  - `'등록이 없는 PC 는 <repo>#release 로 등록한다'`: `-NoRegistration -Steps '1'` → `Calls` 에 `marketplace add KiwoomAX/kw-plugins#release`.
  - `'사용 중인 폴더를 git 으로 업데이트하면 origin/release 로 옮긴다'`: `-Mk 'inuse' -Steps '1' -RealClone 'ok'` 에서 원본에 `release` 브랜치(두 번째 commit)를 만들고 폴더는 `git clone --single-branch --branch main` 으로 받는다 → `Clone` 이 원본 `release` 의 commit 번호, 폴더 `HEAD` 가 `ref: refs/heads/release`. 1671·1675·1680행의 기존 RealClone 검사가 그대로 통과해야 한다(원본의 두 번째 commit 을 `release` 에 둔다. 1680행 시나리오 `-Mk 'fail'` 은 등록이 `release` 이고 사용 중이 아닌 실패라 폴더 안 git 업데이트를 하지 않는다).
- [ ] **Step 3: 실패 확인.**
- [ ] **Step 4: 구현.** `Update-CloneInPlace` 머리 주석에 `ref` 를 지정하면 그 브랜치로 옮긴다고 적는다. 단계 1 제목 문구(433행)의 「최신 버전」을 「release 의 최신 commit」 뜻으로 고친다.
- [ ] **Step 5: 새 검사와 기존 단계 1 검사 `ok` 확인.**
- [ ] **Step 6: Commit** `feat(kw-control-tower): 동기화 단계 1 이 마켓플레이스 등록을 release 로 바꾼다`

### Task 7: 동기화 단계 2 — 버전으로 업데이트 대상 고르기와 실패 기록

**Files:**
- Modify: `plugins/kw-control-tower/scripts/sync.ps1:571-637`(업데이트와 GitHub 비교), `1080-1095`(실패 횟수)
- Test: `tests/test_control_tower.ps1:1528-1543`(가짜 install·update), 1569·1623 및 동기화 업데이트 검사들

**Interfaces:**
- Consumes: Task 2 `Get-ReleasedVersion`, Task 6 `$script:RefFailed`·`UpdateFailed` 의 `Kind`.
- Produces: `$script:UpdateFailed` 항목 `@{ Kind = 'plugin'; Id; Mk; Old = <설치 버전>; Target = <릴리즈된 버전> }` 또는 `@{ Kind = 'marketplace'; Mk }`. `$script:Moved` 항목 `@{ Id; Old = <설치 버전>; New = <릴리즈된 버전> }`.

동작:

1. `$released = Get-ReleasedVersion <폴더>`. `$null` 이면 업데이트 반복을 건너뛴다.
2. `@kiwoom-ax` 설치 플러그인 중 `version -ne $released` 인 것만 `claude plugin update`. 성공 뒤 `installed_plugins.json` 을 다시 읽어 그 플러그인의 `version` 이 `$released` 가 아니면 `Kind='plugin'` 실패(`Fail '2' … -Covered`).
3. `KWCT_REMOTE_HEAD` 에 있는 우리 마켓플레이스마다(훅은 등록이 `release` 로 확인된 마켓플레이스만 넣는다), `Get-MarketplaceHead` 값이 없거나 그 commit 번호와 앞부분이 맞지 않으면 `Kind='marketplace'` 실패로 적고 지금처럼 `Fail '2' "마켓플레이스를 GitHub 의 release 로 업데이트하지 못했습니다: $mkName" -Covered` 를 호출한다(종료 코드 1, 설치기 「완료하지 못한 것」). 같은 `Mk` 로 이미 있으면 추가하지 않는다. 설치된 플러그인의 `gitCommitSha` 는 보지 않는다. `stuck-$mkName` 삭제는 유지.
4. 1084행 `$askedUpdate` 를 `(("$env:KWCT_REMOTE_HEAD" -and ((-not $script:StepsGiven) -or ($script:Want -contains 2))) -or $script:RefFailed)` 로 바꾼다. `$updated` 조건은 그대로(`UpdateFailed` 가 비어야 함).

- [ ] **Step 1: 가짜 프로그램과 시나리오 고치기.** 가짜 `install`·`update` 는 `version = $env:STUB_VER_NEW` 를 쓰고 `STUB_UP_PARTIAL` 에 적힌 ID 는 실패한다. `Invoke-SyncScenario` 의 설치 기록(1569행)을 `version = '0.1.0'` 으로, 폴더의 `marketplace.json` 을 `0.1.0` 으로 두고, 가짜 업데이트가 `0.2.0`(`STUB_VER_NEW`)으로 바꾼다. 돌려주는 값 `Sha` 를 `Ver`(kw-control-tower 의 `version`)로 바꾸고 이를 쓰는 검사(1635행 등)를 `$r.Ver -eq '0.2.0'` 으로 고친다. `-Released [string]`(폴더 `marketplace.json` 버전 직접 지정)과 `-UpPartial [string]` 을 추가한다.
- [ ] **Step 2: 실패하는 시험.**
  - `'업데이트에 성공하면 설치된 버전이 릴리즈된 버전이 된다'`: 기본 → `$r.Ver -eq '0.2.0'`.
  - `'버전이 같으면 commit 번호가 달라도 업데이트하지 않는다'`: 설치 `0.2.0`, 폴더 `0.2.0`, `-CloneCurrent` 아님 → `Calls` 에 `plugin update` 없음. (`-Steps '2'` 로 실행해 폴더 버전이 바뀌지 않게 한다.)
  - `'릴리즈된 버전을 읽지 못하면 업데이트하지 않는다'`: `-Released 'mixed'`(항목 버전이 서로 다름) `-Steps '2'` → `plugin update` 없음.
  - `'마켓플레이스 업데이트 실패가 updateFails 에 세어지고 종료 코드가 1 이다'`: `-Mk 'fail'` → `State` 에 `updateFails=<오늘>;1`, `Code` 가 1. 기존 1684행 검사(내려받은 마켓플레이스가 이전 commit 이면 0 이 아닌 코드)도 통과해야 한다.
  - `'등록 바꾸기 실패는 KWCT_REMOTE_HEAD 가 없어도 updateFails 에 세어진다'`: Task 6 실패 시나리오에 `KWCT_REMOTE_HEAD` 를 비워 실행(시나리오에 `-NoRemote` 추가) → `updateFails=<오늘>;1`.
  - `'일부 플러그인만 실패하면 그 플러그인만 실패로 적는다'`: `-UpPartial 'kw-devops@kiwoom-ax'` → `Out` 에 `업데이트에 실패했습니다: kw-devops` 있고 다른 이름 없음(문구 확인은 Task 8 형식, 여기서는 `UpdateFailed` 를 반영한 출력만 본다).
- [ ] **Step 3: 실패 확인.**
- [ ] **Step 4: 구현.** 571-573·601-603행 주석을 버전 기준으로 고친다.
- [ ] **Step 5: 검사 `ok` 확인** (알림 문구를 보는 검사는 Task 8 까지 실패해도 된다. 그 목록을 Task 8 에 넘긴다).
- [ ] **Step 6: Commit** `feat(kw-control-tower): 동기화가 버전으로 업데이트 대상을 고르고 마켓플레이스 실패를 센다`

### Task 8: 알림을 kw-plugins 버전 한 줄로

**Files:**
- Modify: `plugins/kw-control-tower/scripts/sync.ps1:1119-1162`
- Test: `tests/test_control_tower.ps1:1086-1091` 및 알림 문구 검사들

**Interfaces:**
- Consumes: Task 2 `Get-OldVersionText`, Task 7 의 `Moved`·`UpdateFailed`.

출력(Global Constraints 의 알림 형식 그대로):

- 재시작 안내: `Moved` 가 있으면 `  - kw-plugins : <Get-OldVersionText Moved.Old> → <Moved 의 New>` 한 줄.
- 실패 알림: 첫 줄 뒤의 `  업데이트에 실패했습니다.` 줄을 없애고, `Kind='plugin'` 이 있으면 `  - kw-plugins : <Get-OldVersionText 그 Old 들> → <Target> 업데이트에 실패했습니다: <@ 앞 이름 쉼표 나열>`, `Kind='marketplace'` 가 있으면 `  - kw-plugins : GitHub 에 새 릴리즈가 있지만 받지 못했습니다.`. 이어서 지금처럼 `  지금 업데이트하려면 아래를 실행해 주십시오.`, 마켓플레이스마다 `claude plugin marketplace update <Mk>`, `Kind='plugin'` 마다 `claude plugin update <Id>`, 재시도 안내 줄.

- [ ] **Step 1: 시험 수정과 추가.**
  - 1086 검사의 마지막 조건을 `($syncCode -notmatch 'Substring\(0, 7\)')` 와 `($syncCode -match "kw-plugins : ")` 로 바꾸고, `($hookCode -notmatch 'Substring\(0, 7\)')` 를 추가한다.
  - `'재시작 안내가 kw-plugins 버전 한 줄로 나오고 commit 번호가 없다'`: 기본 시나리오 `-Brief` → `Out` 에 `(?m)^  - kw-plugins : 0\.1\.0 → 0\.2\.0$` 정확히 1줄, `$shaOld.Substring(0,7)`·`$shaNew.Substring(0,7)` 없음.
  - `'전환 전 commit 번호에서 올라가면 이전 버전으로 적는다'`: 설치 버전을 `$shaOld.Substring(0,12)` 로 둔 시나리오(`-OldVersion` 매개변수 추가) → `kw-plugins : 이전 버전 → 0\.2\.0`.
  - `'플러그인 업데이트 실패 알림이 버전 한 줄과 명령으로 나온다'`: `-Up 'fail' -Brief` → `'kw-plugins : 0\.1\.0 → 0\.2\.0 업데이트에 실패했습니다: '` 있음, `'(?m)^\s+claude plugin update kw-control-tower@kiwoom-ax'` 있음, 오류 문구(`Exception`·`Substring`) 없음.
  - `'마켓플레이스 업데이트 실패 알림'`: `-Mk 'fail' -Brief` → `'GitHub 에 새 릴리즈가 있지만 받지 못했습니다'` 와 `'(?m)^\s+claude plugin marketplace update kiwoom-ax'` 있음.
  - Task 7 Step 5 에서 넘긴 검사를 새 문구로 고친다.
- [ ] **Step 2: 실패 확인.**
- [ ] **Step 3: 구현.** 1119-1121·1146-1147행 주석의 「버전 번호(7자리)」를 kw-plugins 버전으로 고친다.
- [ ] **Step 4: 전체 시험 실행.** `pwsh -NoProfile -File tests\test_control_tower.ps1` → 마지막 줄 `통과 N 건, 실패 없음`. 이 시험은 수 분 걸린다.
- [ ] **Step 5: Commit** `feat(kw-control-tower): 업데이트 알림을 kw-plugins 버전 한 줄로`

### Task 9: 용어와 이전 설계 문서 표시

**Files:**
- Modify: `docs/style-guide.md:39-41,79`
- Modify: `README.md:57,85`
- Modify: `docs/superpowers/specs/2026-09-06-control-tower-design.md:159,250,278,282,284,339,375-377`

- [ ] **Step 1: style-guide 용어표.** 「버전」(79행)을 「kw-plugins 의 버전. `marketplace.json` 에 적은 `MAJOR.MINOR.PATCH` 값(예: 0.1.0)」, 「최신 버전 확인」(41행)을 「최신 commit 확인: 세션 점검 훅이 `curl.exe` 로 GitHub 의 `release` 브랜치 최신 commit 번호만 읽는 일」, 「최신 버전이 아니다」(40행)를 「설치된 버전이 릴리즈된 버전보다 낮다」로 고치고(설계 「함께 고칠 파일」 원문. 코드는 다르면 업데이트하지만, 버전을 낮추지 않는 규칙이라 다른 상황은 낮은 상황뿐이다), 「commit 번호」(commit 을 가리키는 40자 값, 화면에 적지 않음)와 「릴리즈」(버전을 올린 변경을 `release` 에 병합하는 일)를 추가한다. 39행 「업데이트」의 「최신 버전으로」를 「릴리즈된 버전으로」로 고친다.
- [ ] **Step 2: README 57·85행** 의 「최신 버전」을 「최신 commit 확인」 용어로 고친다.
- [ ] **Step 3: 이전 설계 문서** 의 해당 행 끝에 `(2026-12-11 버전 릴리즈 전환으로 바뀌었다: 2026-12-08-version-release-design.md)` 한 줄을 붙인다. 본문은 고치지 않는다.
- [ ] **Step 4: 남은 용어 검색.** `Select-String -Path plugins\kw-control-tower\hooks\*.ps1,plugins\kw-control-tower\scripts\sync.ps1 -Pattern '최신 버전'` → 결과마다 새 용어로 바꿨거나, GitHub 최신 commit 을 뜻하지 않는 문장이라 둔 이유를 commit 메시지에 적는다. 전체 시험을 다시 실행해 실패 없음 확인(문구를 대조하는 검사가 있다).
- [ ] **Step 5: Commit** `docs(kw-control-tower): 버전·최신 commit 확인·릴리즈 용어 정리`

### Task 10: 병합 전 확인과 이 코드 저장소 밖의 작업 (사용자 지시 필요)

이 Task 의 단계는 GitHub·다른 코드 저장소·다른 PC 를 바꾸므로 단계마다 사용자 지시를 받은 뒤 한다.

- [ ] **Step 1: 시험 PC 확인.** Task 0 에서 하지 않은 설계 「전환 전에 시험 PC 에서 확인할 것」 2-4번을 구현한 코드로 시험 PC 에서 하고 결과를 이 브랜치의 설계 문서 끝에 적는다. Task 0 의 5번 결과와 구현이 맞는지 다시 본다. 5번은 Task 6 이 만든 방법 2(등록 파일에 `ref` 를 넣고 `marketplace update`)가 실제 클로드 코드에서 두 등록 파일·폴더를 `release` 로 옮기고 플러그인을 제거하지 않는지 본다. 그러지 않으면 병합하지 않고 사용자에게 올린다. 4번에서 폴더에 `.git` 이 없는 형식(`.gcs-sha`)이면 `Test-MarketplaceRef` 의 `HEAD` 확인을 어떻게 할지 사용자에게 올린다.
- [ ] **Step 2: 전환 릴리즈.** 이 브랜치의 마지막 commit 으로 `.claude-plugin/marketplace.json` 의 6개 항목에 `"version": "0.1.0"` 만 넣는 commit 을 만든다(`chore: kw-plugins 0.1.0 릴리즈`, 다른 파일 없음). 순서가 중요하다. 먼저 그 마지막 commit 에서 GitHub 에 `release` 브랜치를 만들고, 그다음 PR 을 `main` 에 병합한다(README·`CLAUDE.md`·PR 양식이 같은 병합에 들어 있는지 확인). 병합을 먼저 하면 그사이 새 코드를 받은 PC 가 아직 없는 `release` 로 등록을 바꾸려다 실패한다. 병합 commit 이 `release` 와 다른 commit 이어도 두 쪽의 버전이 `0.1.0` 으로 같아 플러그인은 다시 업데이트되지 않는다.
- [ ] **Step 3: 설치기.** `KiwoomAX/kw_install` 의 `setup.ps1` 304행 `$script:TowerRepo` 를 `'KiwoomAX/kw-plugins#release'` 로 바꾸고, 2349행 안내 문구와 301행 주석, 1450-1452행 주석(설치 폴더 이름이 commit 번호라는 설명)을 맞춘다. 그 코드 저장소의 절차를 따른다.

<!-- spec-review: escalated -->
