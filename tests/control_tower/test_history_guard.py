"""기록 보호 훅(plugins/kw-control-tower/hooks/history-guard.py)이 지킬 조건을 검사한다. 이 PC 의 설정을 바꾸지 않는다.

    python tests/control_tower/test_history_guard.py

근거: 계획 docs/superpowers/plans/2026-12-16-rebuild.md 「단위 2」, 설계 2026-12-16-rebuild-design.md 5.1·7·8.2절,
설계 2026-12-15-guard-essentials-design.md 「계속 막을 작업」「표기를 통일하고 고쳐서 실행하기」.

훅은 hooks.json 에 등록될 형태(python "<경로>")로 실행하고, 표준 입력에 PreToolUse 입력을 넣는다. 같은 입력을 지금의
kw-github 가드(b96e54f 의 plugins/kw-github/hooks/git_guard.py)에도 넣어 결과를 비교한다.

- 코드 저장소는 임시 폴더에 git init 으로 만들고 origin 주소만 적는다. GitHub 에 접속하지 않는다. 받아 온 branch 는
  update-ref 로 흉내 낸다.
- USERPROFILE·HOME·CLAUDE_CONFIG_DIR 를 임시 폴더로 바꿔 실행한다. 이 PC 의 실제 설정(kw-github 활성화 여부)이
  결과를 바꾸지 않게 하기 위해서다.
- 금융투자협회 훅 검사는 주소 글자만 훅에 넣는다. 접속하지 않는다.

결과는 세 가지로 읽는다. 출력이 없으면 허용, 고친 명령이 있으면 고쳐 실행, 그 밖의 거부는 거부다. 고친 명령은 두 형태를
모두 받아 준다. (가) 결정 없이 hookSpecificOutput.updatedInput.command 로 내는 형태(계획 단위 2 인터페이스),
(나) 지금 가드처럼 거부하면서 이유를 "이 명령은 다음처럼 고쳐 실행해야 합니다. 다시 실행해 주세요: <명령>" 으로 내는 형태
(2026-12-15 계획 Task 1 결론 방식 B). 어느 형태든 allow·ask 결정은 내면 안 된다(2026-12-15 설계 「권한」).
"""
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
import unittest
import zipfile
from pathlib import Path

REPO = Path(__file__).resolve().parents[2]
CONTROL_TOWER = REPO / "plugins" / "kw-control-tower"
NEW_HOOK = CONTROL_TOWER / "hooks" / "history-guard.py"
# 비교 대상은 b96e54f 의 kw-github 가드다. 이 commit 의 plugins/kw-github 를 임시 폴더에 풀어 실행한다(setUpModule).
OLD_GUARD_COMMIT = "b96e54f"
OLD_HOOK = None
HOOKS_JSON = CONTROL_TOWER / "hooks" / "hooks.json"
KOFIA_GUARD = CONTROL_TOWER / "hooks" / "kofia-guard.ps1"
REWRITTEN_PREFIX = "이 명령은 다음처럼 고쳐 실행해야 합니다. 다시 실행해 주세요: "

ALLOW, DENY, REWRITE = "allow", "deny", "rewrite"

# ---------------------------------------------------------------------------------------------------------------
# 입력 목록. (코드 저장소 종류, 명령, 기대 결과, 고친 명령, 설명)
# 코드 저장소 종류: tool = KiwoomAX 코드 저장소(kw-tool), external = KiwoomAX 가 아닌 코드 저장소,
# feature = KiwoomAX 기능 코드 저장소, shared = 구조를 갖춘 KiwoomAX 공유 대시보드, nonrepo = git 코드 저장소가 아닌 폴더.
# 모든 저장소에 받아 온 branch feat/x·feat/a 가 있고, feat/y 의 GitHub 끝에는 다른 사람의 commit 이 있다. 태그 v1 이 있다.
# ---------------------------------------------------------------------------------------------------------------

# 설계 5.1 표의 6줄 규칙. 이 입력은 지금 가드와 결과가 같아야 한다.
HISTORY_CASES = [
    # 규칙 1. 보호 브랜치(main, master, release_AX)의 기록 덮어쓰기와 삭제: 거부
    ("tool", "git push --force origin main", DENY, None, "규칙1 main 강제 push"),
    ("tool", "git push origin +master", DENY, None, "규칙1 master 를 + 로 덮어쓰기"),
    ("tool", "git push --force-with-lease origin release_AX", DENY, None, "규칙1 release_AX lease push"),
    ("tool", "git push origin --delete main", DENY, None, "규칙1 main 삭제"),
    ("tool", "git push origin :master", DENY, None, "규칙1 master 를 :이름 으로 삭제"),
    ("tool", "git push origin --delete feat/a release_AX", DENY, None, "규칙1 대상 하나가 보호 브랜치"),
    ("tool", "git push origin --delete refs/heads/main", DENY, None, "규칙1 refs/heads/main 삭제"),
    ("tool", "gh api -X DELETE repos/KiwoomAX/kw-tool/git/refs/heads/release_AX", DENY, None, "규칙1 API 로 release_AX 삭제"),
    ("tool", "git push -n --no-dry-run origin --delete main", DENY, None, "표기 통일: 부정형이 --dry-run 을 취소"),
    ("tool", "git push -vo -n origin --delete main", DENY, None, "표기 통일: -n 이 -o 의 값"),
    ("tool", "git push --de origin main", DENY, None, "표기 통일: --delete 줄임말"),
    ("tool", "git push --force origin main # not a --dry-run", DENY, None, "표기 통일: 주석 안의 --dry-run"),
    ("tool", 'git push -o "a\\"b" --force origin main', DENY, None, "표기 통일: 역슬래시가 든 push"),
    ("shared", "git push --force origin main", DENY, None, "규칙1 공유 대시보드에서도 거부"),
    ("feature", "git push origin --delete main", DENY, None, "규칙1 기능 코드 저장소에서도 거부"),
    # 규칙 2. 대상을 명령 글자로 알 수 없는 원격 브랜치 삭제: 거부
    ("tool", "git push --mirror origin", DENY, None, "규칙2 --mirror"),
    ("tool", "git push --prune origin", DENY, None, "규칙2 --prune"),
    ("tool", "git push --mir origin", DENY, None, "규칙2 --mirror 줄임말"),
    ("tool", "git push --dry --mirror origin", DENY, None, "규칙2 줄인 --dry 는 시험 실행이 아니다"),
    ("tool", "git push origin --delete HEAD", DENY, None, "규칙2 이름이 아닌 대상 HEAD"),
    ("tool", "git push origin --delete ../heads/main", DENY, None, "규칙2 .. 이 든 대상"),
    # 규칙 2 의 대신 쓸 방법: 이름을 적은 삭제는 refs/heads/<이름> 으로 고쳐 실행하고, 그 형태는 허용
    ("tool", "git push origin --delete feat/x", REWRITE, "git push origin --delete refs/heads/feat/x", "규칙2 이름만 적은 삭제를 고침"),
    ("tool", "git push origin :feat/x", REWRITE, "git push origin :refs/heads/feat/x", "규칙2 :이름 삭제를 고침"),
    ("tool", "git push origin --delete refs/heads/feat/x", ALLOW, None, "규칙2 고친 삭제 명령은 허용"),
    # 규칙 3. 지울 브랜치를 알 수 없는 PR 명령의 브랜치 삭제 옵션: 옵션을 뺀 명령으로 고쳐 실행
    ("tool", "gh pr merge 6 -d", REWRITE, "gh pr merge 6", "규칙3 gh pr merge -d"),
    ("tool", "gh pr merge 6 --delete-branch", REWRITE, "gh pr merge 6", "규칙3 gh pr merge --delete-branch"),
    ("tool", "gh pr merge 6 -sd", REWRITE, "gh pr merge 6 -s", "규칙3 붙여 쓴 -sd 는 d 만 뺌"),
    ("tool", "gh pr merge 6 -sd=true", REWRITE, "gh pr merge 6 -s", "규칙3 -sd=true"),
    ("tool", "gh pr close 6 --delete-branch", REWRITE, "gh pr close 6", "규칙3 gh pr close --delete-branch"),
    ("tool", "gh pr merge 6 --delete-branch=false", ALLOW, None, "규칙3 --delete-branch=false 는 그대로"),
    ("tool", "gh pr merge 6 --merge", ALLOW, None, "규칙3 삭제 옵션 없는 병합은 허용"),
    # 규칙 4. 다른 사람의 commit 이 있는 브랜치 덮어쓰기: 거부
    ("tool", "git push --force-with-lease=refs/heads/feat/y origin HEAD:refs/heads/feat/y", DENY, None,
     "규칙4 lease 형태라도 다른 사람의 commit"),
    ("tool", "git push -f origin HEAD:feat/y", DENY, None, "규칙4 강제 push 를 고쳐도 다른 사람의 commit"),
    # 규칙 5. lease 없는 강제 push: 보호 브랜치면 거부, 아니면 lease 형태로 고쳐 실행
    ("tool", "git push -f origin main", DENY, None, "규칙5 보호 브랜치 -f"),
    ("tool", "git push -f origin feat/x", REWRITE,
     "git push --force-with-lease=refs/heads/feat/x origin feat/x:refs/heads/feat/x", "규칙5 받아 온 브랜치 -f"),
    ("tool", "git push origin +feat/x", REWRITE,
     "git push --force-with-lease=refs/heads/feat/x origin feat/x:refs/heads/feat/x", "규칙5 받아 온 브랜치 +"),
    ("tool", "git push --force origin feat/new", REWRITE, "git push origin feat/new:refs/heads/feat/new",
     "규칙5 받아 온 적 없는 브랜치는 강제 표시를 뺀 일반 push"),
    ("tool", "git push -f -- origin feat/x", REWRITE,
     "git push --force-with-lease=refs/heads/feat/x -- origin feat/x:refs/heads/feat/x", "규칙5 lease 옵션은 -- 앞"),
    ("tool", "git push --force-with-lease=refs/heads/feat/x origin feat/x:refs/heads/feat/x", ALLOW, None,
     "규칙5 고친 lease 형태는 허용"),
    ("tool", "git push --forc origin feat/x", DENY, None, "규칙5 줄여 쓴 --force 는 고치지 않고 거부"),
    # 규칙 6. KiwoomAX 코드 저장소 삭제, 공개 설정 변경, core.hooksPath, 원격 태그 삭제·덮어쓰기: 거부
    ("tool", "gh repo delete KiwoomAX/kw-tool --yes", DENY, None, "규칙6 KiwoomAX 코드 저장소 삭제"),
    ("tool", "gh repo delete --yes", DENY, None, "규칙6 대상을 적지 않은 삭제(작업 폴더가 KiwoomAX)"),
    ("tool", "gh repo edit --visibility public --accept-visibility-change-consequences", DENY, None, "규칙6 공개 설정 변경"),
    ("tool", "gh api -X PATCH repos/KiwoomAX/kw-tool -F private=false", DENY, None, "규칙6 API 로 공개 설정 변경"),
    ("tool", "git config core.hooksPath x", DENY, None, "규칙6 core.hooksPath 설정"),
    ("tool", "git -c core.hooksPath=x push origin feat/x", DENY, None, "규칙6 -c core.hooksPath"),
    ("tool", "git push origin --delete refs/tags/v1", DENY, None, "규칙6 원격 태그 삭제"),
    ("tool", "git push origin :refs/tags/v1", DENY, None, "규칙6 원격 태그를 :이름 으로 삭제"),
    ("tool", "git push --force origin refs/tags/v1", DENY, None, "규칙6 원격 태그 덮어쓰기"),
    ("tool", "gh api -X DELETE repos/KiwoomAX/kw-tool/git/refs/tags/v1", DENY, None, "규칙6 API 로 태그 삭제"),
    # 기록을 바꾸지 않는 명령: 허용
    ("tool", "git status", ALLOW, None, "허용: git status"),
    ("tool", "git push origin feat/x", ALLOW, None, "허용: 일반 push"),
    ("tool", "git push --dry-run origin --delete main", ALLOW, None, "허용: 시험 실행"),
    ("tool", "gh api -X DELETE repos/KiwoomAX/kw-tool/git/refs/heads/feat/x", ALLOW, None, "허용: 이름을 적은 브랜치 삭제 API"),
]

# origin 이 KiwoomAX 가 아닌 코드 저장소. 2026-12-15 설계: push 규칙은 KiwoomAX 코드 저장소에만, 검토 요청의 브랜치 삭제 옵션과
# KiwoomAX 코드 저장소 삭제, 공개 설정 변경, 회사 GitHub 의 ref 를 바꾸는 요청은 폴더와 무관하게 적용한다.
EXTERNAL_CASES = [
    ("external", "git push --force origin main", ALLOW, None, "외부: main 강제 push 는 판정 안 함"),
    ("external", "git push origin --delete main", ALLOW, None, "외부: main 삭제는 판정 안 함"),
    ("external", "git push --mirror origin", ALLOW, None, "외부: --mirror 는 판정 안 함"),
    ("external", "git push -f origin feat/x", ALLOW, None, "외부: 강제 push 를 고치지 않음"),
    ("external", "git push origin --delete feat/x", ALLOW, None, "외부: 이름만 적은 삭제를 고치지 않음"),
    ("external", "git push origin --delete refs/tags/v1", ALLOW, None, "외부: 태그 삭제 push 는 판정 안 함"),
    ("external", "git config core.hooksPath x", ALLOW, None, "외부: core.hooksPath 는 판정 안 함"),
    ("external", 'git push -o "a\\"b" --force origin main', ALLOW, None, "외부: 역슬래시가 든 push 도 판정 안 함"),
    ("external", "gh repo delete someone/other --yes", ALLOW, None, "외부: 개인 코드 저장소 삭제는 허용"),
    ("external", "gh pr merge 6 -d", REWRITE, "gh pr merge 6", "외부: 검토 요청 브랜치 삭제 옵션은 폴더와 무관하게 고침"),
    ("external", "gh repo delete KiwoomAX/x --yes", DENY, None, "외부: KiwoomAX 코드 저장소 삭제는 거부"),
    ("external", "GH_REPO=KiwoomAX/kw-tool gh repo delete --yes", DENY, None, "외부: GH_REPO 로 KiwoomAX 삭제"),
    ("external", "gh repo edit --visibility public --accept-visibility-change-consequences", DENY, None,
     "외부: 공개 설정 변경은 거부"),
    ("external", "gh api -X PATCH repos/someone/other -F private=false", DENY, None, "외부: 다른 소유자도 공개 설정 API 거부"),
    ("external", "gh api -X DELETE repos/KiwoomAX/kw-tool/git/refs/tags/v1", DENY, None, "외부: 회사 GitHub 태그 삭제 API 거부"),
    ("nonrepo", "gh repo edit KiwoomAX/kw-tool --visibility public --accept-visibility-change-consequences", DENY, None,
     "코드 저장소가 아닌 폴더: 공개 설정 변경 거부"),
]

# 기록 보호 규칙이 아닌 저장 흐름 입력. 지금 가드는 판정하지만 새 훅은 판정하지 않는다(설계 5.1: 기능 코드 저장소·공유
# 대시보드 구분을 쓰지 않는다. 이 입력은 단위 6a 의 저장 흐름 가드 save_guard.py 가 맡는다).
SAVE_FLOW_CASES = [
    ("shared", "git push origin main", "저장 흐름: 공유 대시보드 직접 push"),
    ("shared", "git push --force-with-lease=refs/heads/feat/x origin feat/x:refs/heads/feat/x", "저장 흐름: 공유 대시보드 lease push"),
    ("feature", "gh pr merge 6", "저장 흐름: 기능 코드 저장소 PR 병합"),
    ("feature", "gh repo create x --private --source . --push", "저장 흐름: 기능 코드 저장소 gh repo create"),
    ("feature", "gh api -X POST repos/KiwoomAX/sample-feature/merges -f base=main -f head=x", "저장 흐름: 병합 API"),
    ("tool", "git push --no-verify origin feat/x", "저장 흐름: --no-verify 빼기"),
]


# ---------------------------------------------------------------------------------------------------------------
# 도우미
# ---------------------------------------------------------------------------------------------------------------
class Env:
    root = None
    home = None
    repos = {}


def _git(cwd, *args):
    result = subprocess.run(["git", *args], cwd=cwd, capture_output=True, text=True, encoding="utf-8",
                            env=_isolated_env(Env.home))
    if result.returncode != 0:
        raise RuntimeError(f"git {' '.join(args)} 실패: {result.stderr}")
    return result.stdout.strip()


def _isolated_env(home):
    env = dict(os.environ)
    for key in [k for k in env if k.startswith(("CLAUDE_", "GIT_", "GH_"))]:
        env.pop(key)
    env["USERPROFILE"] = str(home)
    env["HOME"] = str(home)
    env["CLAUDE_CONFIG_DIR"] = str(Path(home) / ".claude")
    env["GIT_CONFIG_NOSYSTEM"] = "1"
    env["GIT_TERMINAL_PROMPT"] = "0"
    env["PYTHONIOENCODING"] = "utf-8"
    # 저장 흐름 가드는 세션 표시 기록(kiwoom-sessions)을 임시 폴더에 쓴다. 검사 폴더 안을 가리켜 끝에 함께 지운다.
    tmp = Path(home) / "tmp"
    tmp.mkdir(parents=True, exist_ok=True)
    env["TEMP"] = env["TMP"] = str(tmp)
    return env


def _make_repo(kind):
    path = Path(Env.root) / f"repo-{kind}"
    path.mkdir()
    if kind == "nonrepo":
        return path
    _git(path, "init", "-q", "-b", "main")
    for key, value in (("user.email", "t@example.com"), ("user.name", "t"), ("core.autocrlf", "false")):
        _git(path, "config", key, value)
    origin = {
        "tool": "https://github.com/KiwoomAX/kw-tool.git",
        "external": "https://github.com/someone/other.git",
        "feature": "https://github.com/KiwoomAX/sample-feature.git",
        "shared": "https://github.com/KiwoomAX/sample-dashboard.git",
    }[kind]
    _git(path, "remote", "add", "origin", origin)
    if kind == "feature":
        (path / ".kiwoom-feature").write_text("name=sample\ntitle=t\nissue=1\n", encoding="utf-8")
    if kind == "shared":
        for rel in ("src/frontend/src/features/fund/menu.ts", "src/backend/features/fund/router.py"):
            file = path / rel
            file.parent.mkdir(parents=True, exist_ok=True)
            file.write_text(f"// {rel}\n", encoding="utf-8")
    _git(path, "add", "-A")
    _git(path, "commit", "-q", "--allow-empty", "-m", "first")
    # GitHub 에서 받아 온 branch 를 흉내 낸다. 접속하지 않는다.
    for branch in ("main", "feat/x", "feat/a"):
        _git(path, "update-ref", f"refs/remotes/origin/{branch}", "HEAD")
    _git(path, "tag", "v1")
    other = _git(path, "-c", "user.email=other@example.com", "commit-tree", "HEAD^{tree}", "-p", "HEAD", "-m", "other")
    _git(path, "update-ref", "refs/remotes/origin/feat/y", other)
    return path


def _payload(cwd, command, tool_name="Bash"):
    return {
        "session_id": "history-guard-test",
        "transcript_path": str(Path(Env.root) / "transcript.jsonl"),
        "cwd": str(cwd),
        "permission_mode": "default",
        "hook_event_name": "PreToolUse",
        "tool_name": tool_name,
        "tool_input": {"command": command, "description": "test", "timeout": 120000},
    }


def run_hook(hook, payload, home=None):
    """hooks.json 에 등록될 형태(python "<경로>")로 훅을 실행한다. (종료 코드, 표준 출력) 을 돌려준다."""
    result = subprocess.run(f'python "{hook}"', input=json.dumps(payload, ensure_ascii=False).encode("utf-8"),
                            capture_output=True, cwd=payload["cwd"], env=_isolated_env(home or Env.home), timeout=60)
    return result.returncode, result.stdout.decode("utf-8", errors="replace").strip()


def outcome(stdout, tool_input=None):
    """훅 출력을 (허용·거부·고쳐 실행, 고친 명령) 으로 읽는다. allow·ask 결정이 있으면 AssertionError 다."""
    if not stdout:
        return ALLOW, None
    data = json.loads(stdout)
    hso = data.get("hookSpecificOutput") or {}
    decision = hso.get("permissionDecision")
    if decision in ("allow", "ask"):
        raise AssertionError(f"권한 설정을 우회하거나 사용자에게 묻는 결정을 냈다: {decision}")
    if "updatedInput" in hso:
        updated = hso["updatedInput"]
        if tool_input is not None:
            for key, value in tool_input.items():
                if key != "command" and updated.get(key) != value:
                    raise AssertionError(f"고친 입력이 원래 입력의 {key} 를 옮기지 않았다: {updated}")
        return REWRITE, updated.get("command")
    if decision == "deny":
        reason = hso.get("permissionDecisionReason") or ""
        if not reason.strip():
            raise AssertionError("거부 이유가 비어 있다")
        if reason.startswith(REWRITTEN_PREFIX):
            return REWRITE, reason[len(REWRITTEN_PREFIX):]
        return DENY, None
    raise AssertionError(f"읽을 수 없는 훅 출력: {stdout}")


def judge(hook, kind, command, tool_name="Bash", home=None):
    payload = _payload(Env.repos[kind], command, tool_name)
    code, stdout = run_hook(hook, payload, home)
    if code != 0:
        raise AssertionError(f"훅 종료 코드 {code}, 출력: {stdout}")
    return outcome(stdout, payload["tool_input"])


def _write_settings(home, enabled):
    claude = Path(home) / ".claude"
    claude.mkdir(parents=True, exist_ok=True)
    if enabled is not None:
        settings = {"enabledPlugins": enabled}
        (claude / "settings.json").write_text(json.dumps(settings), encoding="utf-8")


def _extract_old_guard(root):
    """b96e54f 의 plugins/kw-github 를 root 아래에 풀고 git_guard.py 경로를 돌려준다. 가드가 옆의 scripts 폴더를 불러오므로 통째로 푼다."""
    archive = Path(root) / "old-guard.zip"
    subprocess.run(["git", "-C", str(REPO), "archive", "--format=zip", "-o", str(archive), OLD_GUARD_COMMIT, "plugins/kw-github"],
                   check=True, capture_output=True)
    with zipfile.ZipFile(archive) as bundle:
        bundle.extractall(Path(root) / "old")
    return Path(root) / "old" / "plugins" / "kw-github" / "hooks" / "git_guard.py"


def setUpModule():
    global OLD_HOOK
    Env.root = tempfile.mkdtemp(prefix="kwct-history-")
    OLD_HOOK = _extract_old_guard(Env.root)
    Env.home = Path(Env.root) / "home"
    _write_settings(Env.home, None)  # settings.json 이 없는 PC
    Env.repos = {kind: _make_repo(kind) for kind in ("tool", "external", "feature", "shared", "nonrepo")}


def _remove_readonly(func, path, _exc):
    # git 객체 파일은 읽기 전용이라 윈도우에서 그대로는 삭제되지 않는다. 쓰기 속성을 주고 다시 삭제한다.
    os.chmod(path, 0o700)
    func(path)


def tearDownModule():
    if sys.version_info >= (3, 12):
        shutil.rmtree(Env.root, onexc=_remove_readonly)
    else:
        shutil.rmtree(Env.root, onerror=_remove_readonly)
    if os.path.exists(Env.root):
        raise RuntimeError(f"검사 임시 폴더가 남음: {Env.root}")


def _label(case):
    kind, command = case[0], case[1]
    return f"[{kind}] {case[-1]}: {command}"


# ---------------------------------------------------------------------------------------------------------------
# 검사
# ---------------------------------------------------------------------------------------------------------------
class T0HookExists(unittest.TestCase):
    def test_hook_file_exists(self):
        self.assertTrue(NEW_HOOK.is_file(), f"기록 보호 훅이 없다: {NEW_HOOK}")

    def test_protected_branches_constant(self):
        """보호 브랜치 목록 상수를 파일 머리에 둔다(단위 6a 가 복사하고 단위 7 이 일치를 검사한다)."""
        text = NEW_HOOK.read_text(encoding="utf-8") if NEW_HOOK.is_file() else ""
        self.assertRegex(text, r'(?m)^PROTECTED_BRANCHES = \("main", "master", "release_AX"\)$')

    def test_does_not_import_save_flow_code(self):
        """명령 해석 코드는 복사해 옮긴다. kw-github 의 save_work·shared_repo 를 가져다 쓰지 않는다(계획 단위 2)."""
        text = NEW_HOOK.read_text(encoding="utf-8") if NEW_HOOK.is_file() else ""
        self.assertTrue(text, "훅 파일이 없다")
        self.assertNotRegex(text, r"\b(save_work|shared_repo)\b")
        self.assertNotIn("kw-github", text.replace("kw-github@kiwoom-ax", ""))


class T1RuleTable(unittest.TestCase):
    """항목 1·3: 설계 5.1 표 6줄 규칙과 KiwoomAX 가 아닌 저장소의 판정 범위."""

    def _check(self, cases):
        for case in cases:
            kind, command, expected, fixed, _ = case
            with self.subTest(_label(case)):
                got = judge(NEW_HOOK, kind, command)
                self.assertEqual(got, (expected, fixed))

    def test_history_rules(self):
        self._check(HISTORY_CASES)

    def test_scope_outside_kiwoomax(self):
        self._check(EXTERNAL_CASES)

    def test_powershell_tool(self):
        """PowerShell 도구 입력도 같은 규칙으로 판정한다."""
        for command, expected in (("git push --force origin main", (DENY, None)),
                                  ("gh pr merge 6 -d", (REWRITE, "gh pr merge 6")),
                                  ("git status", (ALLOW, None))):
            with self.subTest(command):
                self.assertEqual(judge(NEW_HOOK, "tool", command, tool_name="PowerShell"), expected)

    def test_rewritten_commands_pass(self):
        """고친 명령을 다시 넣으면 허용한다(고친 명령이 다시 거부되는 반복이 없다)."""
        for case in HISTORY_CASES + EXTERNAL_CASES:
            kind, _, expected, fixed, _ = case
            if expected != REWRITE:
                continue
            with self.subTest(_label(case)):
                self.assertEqual(judge(NEW_HOOK, kind, fixed), (ALLOW, None))


class T2SameAsOldGuard(unittest.TestCase):
    """항목 2: 기록 보호 규칙 입력은 지금 git_guard.py 와 결과가 같고, 저장 흐름 입력은 새 훅이 판정하지 않는다."""

    def test_expected_table_matches_old_guard(self):
        """기대 결과 표 자체가 지금 가드의 동작과 맞는지 본다. 새 훅이 없어도 통과해야 한다."""
        for case in HISTORY_CASES + EXTERNAL_CASES:
            kind, command, expected, fixed, _ = case
            with self.subTest(_label(case)):
                self.assertEqual(judge(OLD_HOOK, kind, command), (expected, fixed))

    def test_same_result_as_old_guard(self):
        for case in HISTORY_CASES + EXTERNAL_CASES:
            kind, command = case[0], case[1]
            with self.subTest(_label(case)):
                self.assertEqual(judge(NEW_HOOK, kind, command), judge(OLD_HOOK, kind, command))

    def test_save_flow_not_judged(self):
        for kind, command, label in SAVE_FLOW_CASES:
            with self.subTest(f"[{kind}] {label}: {command}"):
                self.assertNotEqual(judge(OLD_HOOK, kind, command)[0], ALLOW, "지금 가드가 판정하는 입력이어야 한다")
                self.assertEqual(judge(NEW_HOOK, kind, command), (ALLOW, None))


class T3KwGithubEnabled(unittest.TestCase):
    """항목 4: kw-github@kiwoom-ax 가 설치되고 활성화된 PC 에서는 판정하지 않고 출력 없이 끝난다(설계 8.2).

    판정하지 않는 조건은 둘 다 맞을 때다. USERPROFILE 아래 .claude/plugins/installed_plugins.json 에 설치 기록이 있고 그
    installPath 폴더가 있다. .claude/settings.json 의 enabledPlugins 값이 true 다(리더 추가 지시 2026-12-16).
    """

    INPUTS = (("git push --force origin main", DENY), ("gh pr merge 6 -d", REWRITE), ("git push -f origin feat/x", REWRITE))

    def _home(self, name, enabled, installed="present"):
        """가짜 홈을 만든다. installed: present = 설치 기록과 설치 폴더가 있다, no-folder = 설치 기록만 있고 폴더가 없다,
        None = 설치 기록이 없다. 설치 기록 형식은 이 PC 의 실제 .claude/plugins/installed_plugins.json(version 2)과 같다."""
        home = Path(Env.root) / f"home-{name}"
        _write_settings(home, enabled)
        plugins = home / ".claude" / "plugins"
        plugins.mkdir(parents=True, exist_ok=True)
        records = {}
        if installed is not None:
            folder = plugins / "cache" / "kiwoom-ax" / "kw-github" / "0.1.1"
            if installed == "present":
                folder.mkdir(parents=True, exist_ok=True)
                (folder / "README.md").write_text("kw-github\n", encoding="utf-8")
            records["kw-github@kiwoom-ax"] = [{"scope": "user", "installPath": str(folder), "version": "0.1.1"}]
        (plugins / "installed_plugins.json").write_text(json.dumps({"version": 2, "plugins": records}), encoding="utf-8")
        return home

    def test_installed_and_enabled_prints_nothing(self):
        home = self._home("enabled", {"kw-github@kiwoom-ax": True, "kw-control-tower@kiwoom-ax": True})
        for command, _ in self.INPUTS:
            with self.subTest(command):
                code, stdout = run_hook(NEW_HOOK, _payload(Env.repos["tool"], command), home)
                self.assertEqual((code, stdout), (0, ""))

    def test_disabled_or_missing_judges(self):
        on = {"kw-github@kiwoom-ax": True, "kw-control-tower@kiwoom-ax": True}
        homes = {
            # 제거 뒤 enabledPlugins 에 true 만 남은 상태(리더 추가 지시 2026-12-16)
            "enabled-but-not-installed": self._home("leftover", on, installed=None),
            "enabled-but-folder-missing": self._home("no-folder", on, installed="no-folder"),
            "installed-but-false": self._home("false", {"kw-github@kiwoom-ax": False, "kw-control-tower@kiwoom-ax": True}),
            "installed-but-missing-key": self._home("missing-key", {"kw-control-tower@kiwoom-ax": True}),
            "other-marketplace": self._home("other-mp", {"kw-github@other": True}),
            "no-settings": self._home("no-settings", None, installed=None),
        }
        for name, home in homes.items():
            for command, expected in self.INPUTS:
                with self.subTest(f"{name}: {command}"):
                    self.assertEqual(judge(NEW_HOOK, "tool", command, home=home)[0], expected)


class T4Registration(unittest.TestCase):
    """항목 5: hooks.json 등록과 금융투자협회 훅의 Chrome 확장 이동 명령(D8)."""

    @classmethod
    def setUpClass(cls):
        cls.pre = json.loads(HOOKS_JSON.read_text(encoding="utf-8"))["hooks"]["PreToolUse"]

    def _hooks_for(self, tool_name):
        found = []
        for entry in self.pre:
            matcher = entry.get("matcher", "")
            if matcher in ("", "*") or re.fullmatch(matcher, tool_name):
                found.extend(entry.get("hooks", []))
        return found

    @staticmethod
    def _text(hook):
        return " ".join([hook.get("command", "")] + list(hook.get("args", [])))

    def test_history_guard_registered(self):
        for tool_name in ("Bash", "PowerShell"):
            with self.subTest(tool_name):
                hooks = [h for h in self._hooks_for(tool_name) if "history-guard.py" in self._text(h)]
                self.assertEqual(len(hooks), 1, f"{tool_name} 에 기록 보호 훅이 하나 등록되어야 한다")
                hook = hooks[0]
                self.assertEqual(hook.get("command"), 'python "${CLAUDE_PLUGIN_ROOT}/hooks/history-guard.py"')
                # gh 명령과 && 로 이은 명령도 보아야 하므로 if 조건으로 범위를 줄이지 않는다.
                self.assertNotIn("if", hook)

    def test_history_guard_runs_from_path_with_spaces(self):
        """사용자 이름에 공백이 든 PC 에서도 등록된 명령 문자열 그대로 실행되어 거부한다.

        플러그인 폴더를 공백이 든 임시 폴더에 복사하고, 등록된 명령의 ${CLAUDE_PLUGIN_ROOT} 를 그 경로로 바꿔 셸에
        한 문자열로 넘긴다. 클로드 코드가 윈도우에서 훅 명령을 어느 셸로 실행하는지 확인하지 못해 Git Bash 와 cmd
        둘 다 확인한다.
        """
        hook = [h for h in self._hooks_for("Bash") if "history-guard.py" in self._text(h)][0]
        root = Path(Env.root) / "kw 공백 시험" / "kw-control-tower"
        shutil.copytree(CONTROL_TOWER / "hooks", root / "hooks", dirs_exist_ok=True)
        command = hook["command"].replace("${CLAUDE_PLUGIN_ROOT}", str(root))
        self.assertIn(" ", command.split('"')[1], "경로에 공백이 들어 있어야 시험이 된다")
        git_exec = subprocess.run(["git", "--exec-path"], capture_output=True, text=True, check=True).stdout.strip()
        bash = Path(git_exec).parents[2] / "bin" / "bash.exe"  # WSL 의 bash 가 아니라 Git Bash 를 쓴다
        shells = {
            "bash": [str(bash), "-c", command],
            "cmd": f'cmd /d /s /c "{command}"',
        }
        payload = _payload(Env.repos["tool"], "git push --force origin main")
        for name, argv in shells.items():
            with self.subTest(name):
                env = _isolated_env(Env.home)
                env["CLAUDE_PLUGIN_ROOT"] = str(root)
                result = subprocess.run(argv, input=json.dumps(payload, ensure_ascii=False).encode("utf-8"),
                                        capture_output=True, cwd=payload["cwd"], env=env, timeout=60)
                stdout = result.stdout.decode("utf-8", errors="replace").strip()
                self.assertEqual(result.returncode, 0, result.stderr.decode("utf-8", errors="replace"))
                self.assertEqual(outcome(stdout, payload["tool_input"]), (DENY, None))

    def test_kofia_guard_registered(self):
        for tool_name in ("mcp__claude-in-chrome__navigate", "WebFetch", "mcp__plugin_playwright_playwright__browser_navigate"):
            with self.subTest(tool_name):
                hooks = [h for h in self._hooks_for(tool_name) if "kofia-guard.ps1" in self._text(h)]
                self.assertEqual(len(hooks), 1, f"{tool_name} 에 금융투자협회 훅이 하나 등록되어야 한다")
                self.assertNotIn("if", hooks[0])

    def _kofia(self, url):
        payload = {"session_id": "history-guard-test", "cwd": str(Env.root), "hook_event_name": "PreToolUse",
                   "tool_name": "mcp__claude-in-chrome__navigate", "tool_input": {"url": url, "tabId": 1}}
        result = subprocess.run(["pwsh", "-NoProfile", "-NonInteractive", "-ExecutionPolicy", "Bypass", "-File", str(KOFIA_GUARD)],
                                input=json.dumps(payload).encode("utf-8"), capture_output=True, env=_isolated_env(Env.home),
                                timeout=60)
        self.assertEqual(result.returncode, 0)
        return result.stdout.decode("utf-8", errors="replace").strip()

    def test_kofia_guard_denies_chrome_navigate(self):
        for url in ("https://www.kofia.or.kr/", "dis.kofia.or.kr/websquare/index.jsp", "HTTPS://KOFIA.OR.KR."):
            with self.subTest(url):
                out = self._kofia(url)
                self.assertTrue(out, "출력이 없다")
                self.assertEqual(json.loads(out)["hookSpecificOutput"]["permissionDecision"], "deny")

    def test_kofia_reason_points_to_guidance(self):
        """거부 문구는 무엇을 거부했는지와 대신 쓸 방법만 적고, 규칙과 이유는 사내 지침의 금융투자협회 문단을 가리킨다(설계 6절).
        문구 자체가 지킬 조건이라 글자를 본다(설계 9절 예외)."""
        reason = json.loads(self._kofia("https://www.kofia.or.kr/"))["hookSpecificOutput"]["permissionDecisionReason"]
        self.assertIn("kofia.or.kr", reason)
        for word in ("사내 지침", "금융투자협회", "문단"):
            self.assertIn(word, reason)
        # 사내 지침 문단의 이유 문장을 다시 적지 않는다.
        for restated in ("사내 접속이 차단되어", "임직원의 실제 업무에 지장"):
            self.assertNotIn(restated, reason)

    def test_kofia_guard_allows_other_url(self):
        self.assertEqual(self._kofia("https://notkofia.or.kr.example.com/"), "")


if __name__ == "__main__":
    unittest.main(verbosity=2)
