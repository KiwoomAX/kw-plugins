"""kw-build 저장 흐름(계획 2026-12-16 단위 6a)이 지킬 조건을 실행해 확인한다. 이 PC 의 설정을 바꾸지 않는다.

    python tests/build/save/test_save_flow.py

근거: 계획 docs/superpowers/plans/2026-12-16-rebuild.md 「단위 6a」「확인할 실패 조건」 2·4·5「빈틈 점검표」,
설계 2026-12-16-rebuild-design.md 5.1·5.4·6절과 13절 D4·D11, 결정 기록 .kdev/ledger/decisions.md 의 단위 2 결정.

- 훅은 hooks.json 에 등록될 형태(python "<경로>")로 실행하고 표준 입력에 훅 입력 JSON 을 넣는다.
- 비교 대상은 b96e54f 의 plugins/kw-github(git_guard.py, session_start.py)다. 임시 폴더에 풀어 실행한다.
- 모든 실행은 USERPROFILE·HOME·APPDATA·LOCALAPPDATA·CLAUDE_CONFIG_DIR·TMP 를 임시 폴더로 바꾸고, git 은 file 통로만
  쓰게 하며(GIT_ALLOW_PROTOCOL=file), PATH 에서 gh 를 뺀다. GitHub·사내 서버에 접속하지 않고, 실제 홈을 바꾸지 않는다.
- 결과는 허용(출력 없음), 거부, 고쳐 실행(거부 이유가 "이 명령은 다음처럼 고쳐 실행해야 합니다. 다시 실행해 주세요: <명령>"
  이거나 updatedInput.command) 세 가지로 읽는다. 두 훅을 함께 실행한 결과는 클로드 코드처럼 읽는다: 하나라도 그냥 거부하면
  거부, 아니면 고친 명령, 둘 다 출력이 없으면 허용.
- 임시 폴더는 끝날 때 읽기 전용 속성을 풀고 삭제한다(git 객체 파일이 읽기 전용이다).
"""
import json
import os
import re
import shutil
import stat
import subprocess
import sys
import tempfile
import unittest
import zipfile
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

REPO = Path(__file__).resolve().parents[3]
BUILD = REPO / "plugins" / "kw-build"
CONTROL_TOWER = REPO / "plugins" / "kw-control-tower"
HISTORY_HOOK = CONTROL_TOWER / "hooks" / "history-guard.py"
SAVE_GUARD = BUILD / "hooks" / "save_guard.py"
SESSION_START = BUILD / "hooks" / "session_start.py"
SESSION_END = BUILD / "hooks" / "session_end.py"
HOOKS_JSON = BUILD / "hooks" / "hooks.json"
PLUGIN_JSON = BUILD / ".claude-plugin" / "plugin.json"
SAVE_SKILLS = ("saving-work", "starting-feature-repo")
OLD_COMMIT = "b96e54f"
TEMP_PREFIX = "kwbs-flow-"
REWRITTEN_PREFIX = "이 명령은 다음처럼 고쳐 실행해야 합니다. 다시 실행해 주세요: "
OLD_PLUGIN = "kw-github@kiwoom-ax"

ALLOW, DENY, REWRITE, BROKEN = "allow", "deny", "rewrite", "broken"


class Env:
    root = None        # 이 검사의 임시 폴더
    tmp = None         # 훅 실행의 TMP
    home = None        # 설정 파일이 없는 가짜 홈
    old = None         # b96e54f 의 plugins/kw-github
    repos = {}
    cache = {}


# ---------------------------------------------------------------------------------------------------------------
# 실행 환경
# ---------------------------------------------------------------------------------------------------------------
def _path_without_gh():
    keep = []
    for part in os.environ.get("PATH", "").split(os.pathsep):
        if part and not (Path(part) / "gh.exe").is_file() and not (Path(part) / "gh").is_file():
            keep.append(part)
    return os.pathsep.join(keep)


def isolated_env(home=None):
    home = Path(home or Env.home)
    env = {k: v for k, v in os.environ.items() if not k.startswith(("CLAUDE_", "GIT_", "GH_"))}
    env.update({
        "USERPROFILE": str(home), "HOME": str(home), "CLAUDE_CONFIG_DIR": str(home / ".claude"),
        "APPDATA": str(home / "AppData" / "Roaming"), "LOCALAPPDATA": str(home / "AppData" / "Local"),
        "TMP": str(Env.tmp), "TEMP": str(Env.tmp),
        "GIT_CONFIG_NOSYSTEM": "1", "GIT_TERMINAL_PROMPT": "0", "GIT_ALLOW_PROTOCOL": "file",
        "PYTHONIOENCODING": "utf-8", "PATH": _path_without_gh(),
    })
    return env


def git(cwd, *args, check=True):
    result = subprocess.run(["git", *args], cwd=cwd, capture_output=True, text=True, encoding="utf-8",
                            env=isolated_env())
    if check and result.returncode != 0:
        raise RuntimeError(f"git {' '.join(args)} 실패: {result.stderr}")
    return result.stdout.strip()


def _force_remove(function, path, _exc):
    os.chmod(path, stat.S_IWRITE)
    function(path)


def remove_tree(path):
    """읽기 전용 속성을 풀어 가며 지운다."""
    if Path(path).exists():
        shutil.rmtree(path, onerror=_force_remove)


def make_home(name, enabled=None, installed=None):
    """가짜 홈. enabled: settings.json 의 enabledPlugins(None 이면 파일 없음).
    installed: present = kw-github 설치 기록과 설치 폴더, no-folder = 기록만, None = 기록 없음."""
    home = Path(Env.root) / f"home-{name}"
    claude = home / ".claude"
    plugins = claude / "plugins"
    plugins.mkdir(parents=True, exist_ok=True)
    (home / "AppData" / "Roaming").mkdir(parents=True, exist_ok=True)
    (home / "AppData" / "Local").mkdir(parents=True, exist_ok=True)
    if enabled is not None:
        (claude / "settings.json").write_text(json.dumps({"enabledPlugins": enabled}), encoding="utf-8")
    records = {}
    if installed is not None:
        folder = plugins / "cache" / "kiwoom-ax" / "kw-github" / "0.1.1"
        if installed == "present":
            folder.mkdir(parents=True, exist_ok=True)
            (folder / "README.md").write_text("kw-github\n", encoding="utf-8")
        records[OLD_PLUGIN] = [{"scope": "user", "installPath": str(folder), "version": "0.1.1"}]
    (plugins / "installed_plugins.json").write_text(json.dumps({"version": 2, "plugins": records}), encoding="utf-8")
    return home


ACTIVE = {OLD_PLUGIN: True, "kw-control-tower@kiwoom-ax": True}


# ---------------------------------------------------------------------------------------------------------------
# 코드 저장소
# ---------------------------------------------------------------------------------------------------------------
ORIGINS = {
    "tool": "https://github.com/KiwoomAX/kw-tool.git",
    "external": "https://github.com/someone/other.git",
    "feature": "https://github.com/KiwoomAX/sample-feature.git",
    "feature-ext": "https://github.com/someone/x.git",
    "feature-noorigin": None,
    "shared": "https://github.com/KiwoomAX/sample-dashboard.git",
    "shared-old": "https://github.com/KiwoomAX/old-dashboard.git",
}


def make_repo(kind):
    """가드 비교용 저장소. 받아 온 branch(main, feat/x, feat/a)와 태그 v1, 다른 사람의 commit 이 있는 feat/y 를 흉내 낸다."""
    path = Path(Env.root) / "repos" / kind
    path.mkdir(parents=True)
    if kind == "nonrepo":
        return path
    git(path, "init", "-q", "-b", "main")
    for key, value in (("user.email", "t@example.com"), ("user.name", "t"), ("core.autocrlf", "false")):
        git(path, "config", key, value)
    if ORIGINS[kind]:
        git(path, "remote", "add", "origin", ORIGINS[kind])
    if kind.startswith("feature"):
        (path / ".kiwoom-feature").write_text("name=sample\ntitle=t\nissue=1\n", encoding="utf-8")
    if kind == "shared":
        for rel in ("src/frontend/src/features/fund/menu.ts", "src/backend/features/fund/router.py"):
            file = path / rel
            file.parent.mkdir(parents=True, exist_ok=True)
            file.write_text(f"// {rel}\n", encoding="utf-8")
    git(path, "add", "-A")
    git(path, "commit", "-q", "--allow-empty", "-m", "first")
    for branch in ("main", "feat/x", "feat/a"):
        git(path, "update-ref", f"refs/remotes/origin/{branch}", "HEAD")
    git(path, "tag", "v1")
    other = git(path, "-c", "user.email=other@example.com", "commit-tree", "HEAD^{tree}", "-p", "HEAD", "-m", "other")
    git(path, "update-ref", "refs/remotes/origin/feat/y", other)
    return path


def make_feature_with_remote(name, identity=True, origin_owner="KiwoomAX"):
    """세션 시작 훅용 기능 코드 저장소. origin 은 GitHub 주소로 적되 insteadOf 로 로컬 bare 저장소를 보게 한다."""
    base = Path(Env.root) / "remotes" / name
    bare, repo = base / "remote.git", base / "repo"
    repo.mkdir(parents=True)
    git(base, "init", "-q", "--bare", "-b", "main", str(bare))
    git(repo, "init", "-q", "-b", "main")
    git(repo, "config", "core.autocrlf", "false")
    if identity:
        git(repo, "config", "user.email", "t@example.com")
        git(repo, "config", "user.name", "t")
    url = f"https://github.com/{origin_owner}/{name}.git"
    git(repo, "remote", "add", "origin", url)
    git(repo, "config", f"url.{bare.as_posix()}.insteadOf", url)
    (repo / ".kiwoom-feature").write_text(f"name={name}\ntitle=t\nissue=1\n", encoding="utf-8")
    (repo / "a.py").write_text("x = 1\n", encoding="utf-8")
    git(repo, "add", "-A")
    git(repo, "-c", "user.name=t", "-c", "user.email=t@example.com", "commit", "-q", "-m", "first")
    git(repo, "push", "-q", "-u", "origin", "main")
    (repo / "b.py").write_text("y = 2\n", encoding="utf-8")  # 세션 시작 훅이 commit 할 남은 변경
    return repo


# ---------------------------------------------------------------------------------------------------------------
# 훅 실행
# ---------------------------------------------------------------------------------------------------------------
def payload(cwd, command, tool_name="Bash", session_id="kwbs-test"):
    return {"session_id": session_id, "transcript_path": str(Path(Env.root) / "t.jsonl"), "cwd": str(cwd),
            "permission_mode": "default", "hook_event_name": "PreToolUse", "tool_name": tool_name,
            "tool_input": {"command": command, "description": "test", "timeout": 120000}}


def run_hook(hook, data, home=None, cwd=None, env_extra=None):
    """(종료 코드, 표준 출력, 표준 오류) 를 돌려준다. 훅 파일이 없으면 종료 코드 -1 이다."""
    if not Path(hook).is_file():
        return -1, "", f"훅 파일이 없다: {hook}"
    env = isolated_env(home)
    env.update(env_extra or {})
    result = subprocess.run(f'python "{hook}"', input=json.dumps(data, ensure_ascii=False).encode("utf-8"),
                            capture_output=True, cwd=cwd or data.get("cwd"), env=env, timeout=180)
    return (result.returncode, result.stdout.decode("utf-8", "replace").strip(),
            result.stderr.decode("utf-8", "replace").strip())


def outcome(stdout):
    if not stdout:
        return ALLOW, None
    try:
        hso = json.loads(stdout).get("hookSpecificOutput") or {}
    except ValueError:
        return BROKEN, stdout[:200]
    decision = hso.get("permissionDecision")
    if decision in ("allow", "ask"):
        return BROKEN, f"권한 설정을 우회하거나 묻는 결정: {decision}"
    if "updatedInput" in hso:
        return REWRITE, (hso["updatedInput"] or {}).get("command")
    if decision == "deny":
        reason = hso.get("permissionDecisionReason") or ""
        if reason.startswith(REWRITTEN_PREFIX):
            return REWRITE, reason[len(REWRITTEN_PREFIX):]
        return (DENY, None) if reason.strip() else (BROKEN, "거부 이유가 비어 있다")
    return BROKEN, stdout[:200]


def reason_of(stdout):
    try:
        return (json.loads(stdout).get("hookSpecificOutput") or {}).get("permissionDecisionReason") or ""
    except ValueError:
        return ""


def judge(hook, kind, command, home=None, tool_name="Bash"):
    """가드 하나의 판정. 같은 입력은 한 번만 실행한다."""
    key = (str(hook), kind, command, str(home or Env.home), tool_name)
    if key not in Env.cache:
        code, out, err = run_hook(hook, payload(Env.repos[kind], command, tool_name), home)
        Env.cache[key] = outcome(out) if code == 0 else (BROKEN, f"종료 코드 {code}: {err[-300:]}")
    return Env.cache[key]


def old_guard():
    return Env.old / "hooks" / "git_guard.py"


def combine(results):
    if any(r[0] in (DENY, BROKEN) for r in results):
        return (BROKEN, None) if any(r[0] == BROKEN for r in results) else (DENY, None)
    rewrites = [r for r in results if r[0] == REWRITE]
    return rewrites[0] if rewrites else (ALLOW, None)


def new_pair(kind, command, home=None):
    return judge(HISTORY_HOOK, kind, command, home), judge(SAVE_GUARD, kind, command, home)


def executed(kind, command, hooks_of, limit=4):
    """클로드가 고친 명령으로 다시 실행하는 흐름을 따라가 실제로 실행되는 명령을 돌려준다. 거부로 끝나면 None 이다."""
    for _ in range(limit):
        result = combine(hooks_of(kind, command))
        if result[0] == ALLOW:
            return command
        if result[0] != REWRITE:
            return None if result[0] == DENY else f"<{result[0]}>"
        command = result[1]
    return "<고친 명령이 끝나지 않음>"


def old_only(kind, command):
    return [judge(old_guard(), kind, command)]


def new_both(kind, command):
    return list(new_pair(kind, command))


# ---------------------------------------------------------------------------------------------------------------
# 입력 목록. 모든 저장소 종류에 넣는다. 기대 결과는 b96e54f git_guard.py 의 결과다(동작을 바꾸지 않는다, 설계 5.4).
# ---------------------------------------------------------------------------------------------------------------
KINDS = ("tool", "external", "feature", "feature-ext", "feature-noorigin", "shared", "shared-old", "nonrepo")
COMMANDS = [
    "ls -la", "git status", "git commit -m x", "git switch -c feat/y",
    "git push origin feat/x", "git push origin main", "git push origin feat/a :feat/b",
    "git push --force origin main", "git push -f origin feat/x", "git push origin +feat/x", "git push --force origin feat/new",
    "git push --force-with-lease origin feat/x", "git push --force-with-lease=refs/heads/feat/x origin feat/x:refs/heads/feat/x",
    "git push --force-with-lease=refs/heads/feat/y origin HEAD:refs/heads/feat/y",
    "git push origin --delete feat/x", "git push origin --delete refs/heads/feat/x", "git push origin --delete main",
    "git push --mirror origin", "git push --prune origin", "git push origin --delete refs/tags/v1",
    "git push --dry-run origin --delete main", "git config core.hooksPath x",
    # 저장 흐름: --no-verify 빼기와 기록 보호 규칙이 섞인 명령
    "git push --no-verify origin feat/x", "git push --dry-run --no-verify origin feat/x", "git push --no-ver origin feat/x",
    "git push --no-verify -f origin feat/x", "git push --no-verify origin --delete feat/x", "git push --no-verify --force origin main",
    "git push --no-verify --frob origin feat/x", "git push --no-verify origin feat/x # then --verify later",
    'git push -o "a\\"b" --no-verify origin feat/x', "git status && git push -f origin feat/x",
    # 저장 흐름: 검토 요청 병합, 코드 저장소 만들기, GitHub API 쓰기
    "gh pr merge 6", "gh pr merge 6 -d", "gh pr merge 6 --merge", "gh pr close 6 --delete-branch",
    "gh pr merge 6 -R KiwoomAX/sample-feature", "gh pr merge 6 -R someone/other",
    "gh api -X PUT repos/{owner}/{repo}/pulls/6/merge", "gh repo create x --private --source . --push",
    "gh api -X POST repos/KiwoomAX/sample-feature/merges -f base=main -f head=x",
    "gh api -X PUT repos/KiwoomAX/sample-dashboard/contents/a.txt -f message=x",
    "gh api -X PATCH repos/someone/x/git/refs/heads/feat/x -f sha=x", "gh api -X POST repos/KiwoomAX/kw-tool/issues -f title=x",
    "gh api graphql --input q.json", "gh repo delete --yes",
    "gh repo edit --visibility public --accept-visibility-change-consequences",
]
# 설계 5.1 표의 6줄 규칙 입력(단위 2 검사의 입력). 기록 보호 훅만 판정하는 저장소(KiwoomAX 도구 코드 저장소, 외부)에서는
# 저장 흐름 가드가 판정하지 않는다.
HISTORY_ONLY = [
    "git push --force origin main", "git push origin +master", "git push --force-with-lease origin release_AX",
    "git push origin --delete main", "git push origin :master", "git push origin --delete feat/a release_AX",
    "git push origin --delete refs/heads/main", "gh api -X DELETE repos/KiwoomAX/kw-tool/git/refs/heads/release_AX",
    "git push -n --no-dry-run origin --delete main", "git push --de origin main", 'git push -o "a\\"b" --force origin main',
    "git push --mirror origin", "git push --prune origin", "git push origin --delete HEAD",
    "git push origin --delete feat/x", "git push origin :feat/x", "gh pr merge 6 -d", "gh pr merge 6 -sd", "gh pr close 6 --delete-branch",
    "git push --force-with-lease=refs/heads/feat/y origin HEAD:refs/heads/feat/y", "git push -f origin HEAD:feat/y",
    "git push -f origin main", "git push -f origin feat/x", "git push origin +feat/x", "git push --force origin feat/new",
    "git push -f -- origin feat/x", "git push --forc origin feat/x",
    "gh repo delete KiwoomAX/kw-tool --yes", "gh repo delete --yes",
    "gh repo edit --visibility public --accept-visibility-change-consequences",
    "gh api -X PATCH repos/KiwoomAX/kw-tool -F private=false", "git config core.hooksPath x",
    "git -c core.hooksPath=x push origin feat/x", "git push origin --delete refs/tags/v1", "git push --force origin refs/tags/v1",
    "gh api -X DELETE repos/KiwoomAX/kw-tool/git/refs/tags/v1",
]


def _all_inputs():
    return [(kind, command) for kind in KINDS for command in COMMANDS]


def _prewarm(jobs):
    with ThreadPoolExecutor(max_workers=8) as pool:
        list(pool.map(lambda job: judge(*job), jobs))


def _label(kind, command):
    return f"[{kind}] {command}"


# ---------------------------------------------------------------------------------------------------------------
def setUpModule():
    Env.root = Path(tempfile.mkdtemp(prefix=TEMP_PREFIX))
    Env.tmp = Env.root / "tmp"
    Env.tmp.mkdir()
    Env.home = make_home("plain")
    archive = Env.root / "old.zip"
    subprocess.run(["git", "-C", str(REPO), "archive", "--format=zip", "-o", str(archive), OLD_COMMIT, "plugins/kw-github"],
                   check=True, capture_output=True)
    with zipfile.ZipFile(archive) as bundle:
        bundle.extractall(Env.root / "old")
    Env.old = Env.root / "old" / "plugins" / "kw-github"
    Env.repos = {kind: make_repo(kind) for kind in KINDS}
    jobs = []
    for kind, command in _all_inputs():
        jobs += [(old_guard(), kind, command), (HISTORY_HOOK, kind, command), (SAVE_GUARD, kind, command)]
    for kind in ("tool", "external", "nonrepo"):
        jobs += [(SAVE_GUARD, kind, command) for command in HISTORY_ONLY]
    _prewarm(jobs)


def tearDownModule():
    remove_tree(Env.root)


# ---------------------------------------------------------------------------------------------------------------
# 1. 저장 흐름 가드와 b96e54f git_guard.py 비교
# ---------------------------------------------------------------------------------------------------------------
class T1SaveGuardMatchesOldGuard(unittest.TestCase):
    def test_save_guard_exists(self):
        self.assertTrue(SAVE_GUARD.is_file(), f"저장 흐름 가드가 없다: {SAVE_GUARD}")

    def test_save_flow_inputs_same_as_old_guard(self):
        """기록 보호 훅이 판정하지 않는 입력(저장 흐름 규칙)은 저장 흐름 가드 혼자 b96e54f 가드와 결과가 같다."""
        for kind, command in _all_inputs():
            if judge(HISTORY_HOOK, kind, command)[0] != ALLOW:
                continue
            with self.subTest(_label(kind, command)):
                self.assertEqual(judge(SAVE_GUARD, kind, command), judge(old_guard(), kind, command))

    def test_history_rules_not_judged(self):
        """설계 5.1 의 6줄 규칙 입력은 기록 보호 훅 몫이다. 저장 전용이 아닌 폴더에서 저장 흐름 가드는 판정하지 않는다."""
        for kind in ("tool", "external", "nonrepo"):
            for command in HISTORY_ONLY:
                with self.subTest(_label(kind, command)):
                    self.assertEqual(judge(SAVE_GUARD, kind, command), (ALLOW, None))

    def test_powershell_tool(self):
        for kind, command in (("shared", "git push origin main"), ("tool", "git push --no-verify origin feat/x"), ("tool", "git status")):
            with self.subTest(_label(kind, command)):
                self.assertEqual(judge(SAVE_GUARD, kind, command, tool_name="PowerShell"),
                                 judge(old_guard(), kind, command, tool_name="PowerShell"))

    def test_marks_session_like_old_guard(self):
        """명령마다 이 세션이 작업 중이라고 표시한다(세션 시작 저장이 다른 세션의 미완성 코드를 commit 하지 않게 하는 근거)."""
        for hook, session in ((old_guard(), "kwbs-mark-old"), (SAVE_GUARD, "kwbs-mark-new")):
            with self.subTest(str(hook)):
                run_hook(hook, payload(Env.repos["feature"], "git status", session_id=session))
                self.assertTrue((Env.repos["feature"] / ".git" / "kiwoom-sessions" / session).is_file())

    def test_error_becomes_refusal(self):
        """판단하지 못하면 거부한다. git 실행이 예외를 내도록 바꾼 뒤 가드를 실행한다."""
        self.assertTrue(SAVE_GUARD.is_file(), "저장 흐름 가드가 없다")
        code = ("import runpy, subprocess, sys\n"
                "def fail(*a, **k): raise RuntimeError('kwbs probe')\n"
                "subprocess.run = fail; subprocess.Popen = fail\n"
                "sys.argv = [sys.argv[1]]\n"
                "runpy.run_path(sys.argv[0], run_name='__main__')\n")
        data = payload(Env.repos["tool"], "git push --no-verify origin feat/x")
        result = subprocess.run([sys.executable, "-c", code, str(SAVE_GUARD)], input=json.dumps(data).encode("utf-8"),
                                capture_output=True, cwd=data["cwd"], env=isolated_env(), timeout=60)
        out = result.stdout.decode("utf-8", "replace").strip()
        self.assertEqual(outcome(out)[0], DENY, out)
        self.assertIn("판단하지 못해", reason_of(out))


# ---------------------------------------------------------------------------------------------------------------
# 2. 기록 보호 훅과 함께 실행(실패 조건 2)
# ---------------------------------------------------------------------------------------------------------------
class T2TogetherWithHistoryGuard(unittest.TestCase):
    def test_never_two_rewrites(self):
        """같은 명령에 두 훅이 모두 고친 명령을 내지 않는다."""
        for kind, command in _all_inputs():
            with self.subTest(_label(kind, command)):
                pair = new_pair(kind, command)
                self.assertLessEqual(sum(1 for r in pair if r[0] == REWRITE), 1, pair)
                self.assertNotIn(BROKEN, [r[0] for r in pair], pair)

    def test_first_result_same_as_old_guard(self):
        """두 훅을 함께 실행한 첫 결과가 b96e54f 가드와 같다. 기록 보호 훅(단위 2, 이 단위가 고치지 않음) 혼자의 결과가
        이미 다른 입력은 아래 실행 결과 비교로만 본다."""
        for kind, command in _all_inputs():
            history, _ = new_pair(kind, command)
            old = judge(old_guard(), kind, command)
            if history[0] != ALLOW and history != old:
                continue
            with self.subTest(_label(kind, command)):
                self.assertEqual(combine(new_pair(kind, command)), old)

    def test_finally_executed_command_same_as_old_guard(self):
        """고친 명령으로 다시 실행하는 흐름을 끝까지 따라가면 실제로 실행되는 명령(또는 거부)이 b96e54f 와 같다."""
        for kind, command in _all_inputs():
            with self.subTest(_label(kind, command)):
                self.assertEqual(executed(kind, command, new_both), executed(kind, command, old_only))


# ---------------------------------------------------------------------------------------------------------------
# 3. 전환 기간: kw-github 가 설치·활성화된 PC 에서는 판정하지 않고 아무것도 하지 않는다
# ---------------------------------------------------------------------------------------------------------------
class T3KwGithubActive(unittest.TestCase):
    INPUTS = (("shared", "git push origin main", DENY), ("tool", "git push --no-verify origin feat/x", REWRITE),
              ("feature", "gh pr merge 6", DENY))

    def test_guards_silent_when_kw_github_active(self):
        home = make_home("active", ACTIVE, "present")
        for kind, command, _ in self.INPUTS:
            with self.subTest(_label(kind, command)):
                code, out, err = run_hook(SAVE_GUARD, payload(Env.repos[kind], command, session_id="kwbs-active"), home)
                self.assertEqual((code, out), (0, ""), err)
                self.assertEqual(run_hook(HISTORY_HOOK, payload(Env.repos[kind], command), home)[:2], (0, ""))
        self.assertFalse((Env.repos["feature"] / ".git" / "kiwoom-sessions" / "kwbs-active").exists(),
                         "판정하지 않을 때는 세션 표시도 하지 않는다")

    def test_only_old_guard_judges_on_old_and_new_pc(self):
        """kw-github 와 새 플러그인이 함께 활성화된 PC: 세 가드를 함께 실행해도 판정은 kw-github 가드 하나다."""
        home = make_home("active-three", ACTIVE, "present")
        for kind, command in (("tool", "git push -f origin feat/x"), ("tool", "git push --no-verify origin feat/x"),
                              ("tool", "gh pr merge 6 -d"), ("feature", "git push --no-verify -f origin feat/x"),
                              ("shared", "git push --force origin main")):
            with self.subTest(_label(kind, command)):
                results = [judge(hook, kind, command, home) for hook in (old_guard(), HISTORY_HOOK, SAVE_GUARD)]
                self.assertEqual(sum(1 for r in results if r[0] != ALLOW), 1, results)
                self.assertNotEqual(results[0][0], ALLOW)

    def test_judges_when_not_installed_and_enabled(self):
        states = {
            "enabled-not-installed": make_home("leftover", ACTIVE, None),
            "enabled-folder-missing": make_home("no-folder", ACTIVE, "no-folder"),
            "installed-but-false": make_home("false", {OLD_PLUGIN: False}, "present"),
            "installed-key-missing": make_home("missing-key", {"kw-control-tower@kiwoom-ax": True}, "present"),
            "other-marketplace": make_home("other-mp", {"kw-github@other": True}, "present"),
            "no-settings": make_home("none", None, None),
        }
        for name, home in states.items():
            for kind, command, expected in self.INPUTS:
                with self.subTest(f"{name}: {_label(kind, command)}"):
                    self.assertEqual(judge(SAVE_GUARD, kind, command, home)[0], expected)

    def test_session_hooks_do_nothing_when_active(self):
        home = make_home("active-session", ACTIVE, "present")
        repo = make_feature_with_remote("kwbs-active-start")
        head = git(repo, "rev-parse", "HEAD")
        code, out, err = run_hook(SESSION_START, {"cwd": str(repo), "session_id": "kwbs-s1", "source": "startup",
                                                  "hook_event_name": "SessionStart"}, home)
        self.assertEqual((code, out), (0, ""), err)
        self.assertEqual(git(repo, "rev-parse", "HEAD"), head, "남은 변경을 commit 하지 않는다")
        self.assertFalse((repo / ".git" / "hooks" / "pre-push").exists(), "pre-push 훅을 설치하지 않는다")
        self.assertFalse((repo / ".git" / "kiwoom-sessions" / "kwbs-s1").exists(), "세션 표시를 하지 않는다")
        marks = repo / ".git" / "kiwoom-sessions"
        marks.mkdir(exist_ok=True)
        (marks / "kwbs-s2").write_text("0", encoding="utf-8")
        code, out, err = run_hook(SESSION_END, {"cwd": str(repo), "session_id": "kwbs-s2", "hook_event_name": "SessionEnd"}, home)
        self.assertEqual((code, out), (0, ""), err)
        self.assertTrue((marks / "kwbs-s2").exists(), "kw-github 의 세션 끝 훅 몫이다")
        # kw-github 가 없는 PC 에서는 세션 끝 훅이 표시를 지운다(같은 훅이 실제로 일하는지 대조).
        run_hook(SESSION_END, {"cwd": str(repo), "session_id": "kwbs-s2", "hook_event_name": "SessionEnd"})
        self.assertFalse((marks / "kwbs-s2").exists())

    def test_project_settings_same_limit_as_history_guard(self):
        """프로젝트 설정(.claude/settings.json·settings.local.json)의 enabledPlugins 로 kw-github 를 켜거나 끈 상태에서
        저장 흐름 가드가 판정하는지가 기록 보호 훅과 같다(단위 2 판정 지적: 계획 범위의 한계로 기록, 같은 한계인지 확인).
        결과는 표준 출력에 적는다."""
        tool = Env.repos["tool"]
        project = tool / ".claude"
        states = [
            ("사용자 설치·활성, 프로젝트 settings.json false", make_home("p1", ACTIVE, "present"), "settings.json", False),
            ("사용자 설치·활성, 프로젝트 settings.local.json false", make_home("p2", ACTIVE, "present"), "settings.local.json", False),
            ("사용자 설치·키 없음, 프로젝트 settings.json true", make_home("p3", {"kw-control-tower@kiwoom-ax": True}, "present"),
             "settings.json", True),
            ("사용자 설치·false, 프로젝트 settings.local.json true", make_home("p4", {OLD_PLUGIN: False}, "present"),
             "settings.local.json", True),
        ]
        lines = []
        try:
            for name, home, file, value in states:
                remove_tree(project)
                project.mkdir()
                (project / file).write_text(json.dumps({"enabledPlugins": {OLD_PLUGIN: value}}), encoding="utf-8")
                history = run_hook(HISTORY_HOOK, payload(tool, "git push --force origin main"), home)[1] != ""
                save = run_hook(SAVE_GUARD, payload(tool, "git push --no-verify origin feat/x"), home)[1] != ""
                lines.append(f"  {name}: 기록 보호 훅 {'판정' if history else '판정 안 함'}, "
                             f"저장 흐름 가드 {'판정' if save else '판정 안 함'}")
                with self.subTest(name):
                    self.assertEqual(save, history)
        finally:
            remove_tree(project)
            print("\n[프로젝트 설정 상태별 판정]\n" + "\n".join(lines))


# ---------------------------------------------------------------------------------------------------------------
# 4. 기능 저장 훅(session_start.py)
# ---------------------------------------------------------------------------------------------------------------
def start(cwd, home=None, source="startup", session="kwbs-start"):
    return run_hook(SESSION_START, {"cwd": str(cwd), "session_id": session, "source": source,
                                    "hook_event_name": "SessionStart"}, home)


def context_of(out):
    try:
        return json.loads(out)["hookSpecificOutput"]["additionalContext"]
    except (ValueError, KeyError, TypeError):
        return ""


class T4SessionStart(unittest.TestCase):
    def test_no_output_outside_feature_and_shared_repos(self):
        """실패 조건 4: 기능 코드 저장소도 공유 대시보드도 아닌 폴더에서는 아무것도 출력하지 않는다."""
        local_only = Path(Env.root) / "repos" / "local-only"
        local_only.mkdir()
        git(local_only, "init", "-q", "-b", "main")
        folders = {"git 이 아닌 폴더": Env.repos["nonrepo"], "원격 없는 git 폴더": local_only,
                   "회사 밖 원격 폴더": Env.repos["external"], "KiwoomAX 도구 코드 저장소": Env.repos["tool"]}
        for name, folder in folders.items():
            for source in ("startup", "resume"):
                with self.subTest(f"{name} {source}"):
                    self.assertEqual(start(folder, source=source)[:2], (0, ""))

    def test_github_login_hint_only_in_feature_repo(self):
        """점검 질문 13: GitHub 로그인 기록(%APPDATA%\\GitHub CLI\\hosts.yml 의 github.com)이 없으면 기능 코드 저장소 안내에
        로그인 안내를 넣는다(업로드할 때만 안내). 기록이 있으면 넣지 않는다."""
        out_home = make_home("no-login")
        repo = make_feature_with_remote("kwbs-login-a")
        code, out, err = start(repo, out_home)
        self.assertEqual(code, 0, err)
        context = context_of(out)
        self.assertIn("gh auth login", context)
        self.assertRegex(context, "올리")  # 업로드할 때만 안내한다
        in_home = make_home("login")
        hosts = in_home / "AppData" / "Roaming" / "GitHub CLI"
        hosts.mkdir(parents=True)
        (hosts / "hosts.yml").write_text("github.com:\n    git_protocol: https\n    user: tester\n", encoding="utf-8")
        repo2 = make_feature_with_remote("kwbs-login-b")
        code, out, err = start(repo2, in_home)
        self.assertEqual(code, 0, err)
        self.assertTrue(context_of(out), "기능 코드 저장소에서는 안내가 있어야 한다")
        self.assertNotIn("gh auth login", context_of(out))
        self.assertEqual(start(Env.repos["nonrepo"], out_home)[:2], (0, ""))

    def test_identity_notice_points_to_guidance(self):
        """commit 명의가 없으면 commit 하지 않고, 안내는 사내 지침의 git 명의 문단을 가리킨다(설계 6절)."""
        repo = make_feature_with_remote("kwbs-identity", identity=False)
        head = git(repo, "rev-parse", "HEAD")
        code, out, err = start(repo, make_home("identity"))
        self.assertEqual(code, 0, err)
        context = context_of(out)
        self.assertEqual(git(repo, "rev-parse", "HEAD"), head)
        self.assertIn("needs-author", context)
        self.assertIn("사내 지침", context)
        self.assertNotIn("「commit 명의」", context)
        self.assertNotRegex(context, r"git config (--global )?user\.name")
        self.assertNotRegex(context, r"대화 맥락[^\n]{0,20}(이름|메일)")

    def test_feature_context_has_no_path_variables(self):
        """훅이 넣는 안내는 클로드 코드가 경로 변수를 바꿔 주지 않는다(D4 와 같은 결함)."""
        repo = make_feature_with_remote("kwbs-pathvar")
        code, out, err = start(repo)
        self.assertEqual(code, 0, err)
        context = context_of(out)
        self.assertTrue(context)
        self.assertNotRegex(context, r"\$\{?CLAUDE_(PLUGIN_ROOT|SKILL_DIR)")

    def test_pre_push_hook_from_kw_github_is_accepted(self):
        """kw-github 가 설치해 둔 pre-push 훅이 있는 기능 코드 저장소에서 새 세션 시작 훅이 설치 실패를 알리지 않는다."""
        repo = make_feature_with_remote("kwbs-old-hook")
        code = "import sys; sys.path.insert(0, sys.argv[1]); import history_guard; print(history_guard.install(sys.argv[2]))"
        subprocess.run([sys.executable, "-c", code, str(Env.old / "scripts"), str(repo)], check=True,
                       capture_output=True, env=isolated_env())
        old_hook = (repo / ".git" / "hooks" / "pre-push").read_bytes()
        self.assertIn(b"kw-github pre-push", old_hook)
        code, out, err = start(repo)
        self.assertEqual(code, 0, err)
        notice = ""
        sys.path.insert(0, str(BUILD / "scripts"))
        try:
            import history_guard as new_history_guard  # noqa: E402
            notice = new_history_guard.INSTALL_FAILED_NOTE
        finally:
            sys.path.pop(0)
            sys.modules.pop("history_guard", None)
            sys.modules.pop("gitcmd", None)
        self.assertTrue(notice)
        self.assertNotIn(notice, context_of(out))
        self.assertTrue((repo / ".git" / "hooks" / "pre-push").is_file())


# ---------------------------------------------------------------------------------------------------------------
# 5. D11: 검토 요청 병합 뒤 정리가 보호 branch 를 지우지 않는다
# ---------------------------------------------------------------------------------------------------------------
def _protected_from_history_guard():
    text = HISTORY_HOOK.read_text(encoding="utf-8")
    match = re.search(r"(?m)^PROTECTED_BRANCHES = (.+)$", text)
    return set(eval(match.group(1))) if match else None  # noqa: S307 — 저장소 안의 상수 한 줄


class T5MergeCleanup(unittest.TestCase):
    def test_protected_branches_same_as_history_guard(self):
        expected = _protected_from_history_guard()
        self.assertEqual(expected, {"main", "master", "release_AX"})
        found = []
        for file in BUILD.rglob("*.py"):
            for match in re.finditer(r"(?m)^PROTECTED_BRANCHES\s*=\s*(.+)$", file.read_text(encoding="utf-8")):
                found.append((file.relative_to(BUILD).as_posix(), set(eval(match.group(1)))))  # noqa: S307
        self.assertTrue(found, "kw-build 에 PROTECTED_BRANCHES 복사본이 없다")
        for name, value in found:
            with self.subTest(name):
                self.assertEqual(value, expected)

    def test_merge_cleanup_keeps_protected_remote_branches(self):
        base = Path(Env.root) / "d11"
        bare, seed, clone = base / "remote.git", base / "seed", base / "clone"
        seed.mkdir(parents=True)
        git(base, "init", "-q", "--bare", "-b", "main", str(bare))
        git(seed, "init", "-q", "-b", "main")
        git(seed, "config", "user.email", "t@example.com")
        git(seed, "config", "user.name", "t")
        git(seed, "commit", "-q", "--allow-empty", "-m", "one")
        for branch in ("master", "release_AX", "feat/x", "keep"):
            git(seed, "branch", branch)
        git(seed, "push", "-q", str(bare), "main", "master", "release_AX", "feat/x", "keep")
        git(bare, "symbolic-ref", "HEAD", "refs/heads/keep")  # bare 저장소가 HEAD branch 삭제를 스스로 거부하지 않게
        git(base, "clone", "-q", str(bare), str(clone))
        git(clone, "config", "user.email", "t@example.com")
        git(clone, "config", "user.name", "t")
        git(clone, "switch", "-q", "-c", "feat/z")
        code = ("import json, sys; sys.path.insert(0, sys.argv[1]); import pr_review\n"
                "print(json.dumps(pr_review._merge_cleanup(sys.argv[2], 6, sys.argv[3], sys.argv[4], False, None)))")
        scripts = BUILD / "scripts"
        self.assertTrue((scripts / "pr_review.py").is_file(), "kw-build 에 pr_review.py 가 없다")
        for head in ("release_AX", "master", "main", "feat/x"):
            sha = git(bare, "rev-parse", f"refs/heads/{head}")
            result = subprocess.run([sys.executable, "-c", code, str(scripts), str(clone), head, sha], capture_output=True,
                                    env=isolated_env(), timeout=120)
            with self.subTest(head):
                self.assertEqual(result.returncode, 0, result.stderr.decode("utf-8", "replace"))
                remains = git(bare, "rev-parse", "--verify", "-q", f"refs/heads/{head}", check=False) != ""
                self.assertEqual(remains, head != "feat/x", "보호 branch 는 남고, 작업 branch 는 지워진다")


# ---------------------------------------------------------------------------------------------------------------
# 6. D4: 보조 문서에 경로 변수가 없고, 옮긴 명령이 SKILL.md 에 있다
# ---------------------------------------------------------------------------------------------------------------
OLD_COMMAND = re.compile(r'\$\{CLAUDE_PLUGIN_ROOT\}/scripts/([\w.]+\.py)"\s+(\S+)')


class T6SkillDocs(unittest.TestCase):
    def test_no_path_variables_in_auxiliary_docs(self):
        for skill in SAVE_SKILLS:
            folder = BUILD / "skills" / skill
            with self.subTest(skill):
                self.assertTrue((folder / "SKILL.md").is_file(), f"{skill}/SKILL.md 가 없다")
                for file in folder.rglob("*.md"):
                    if file.name == "SKILL.md":
                        continue
                    self.assertNotRegex(file.read_text(encoding="utf-8"), r"CLAUDE_(PLUGIN_ROOT|SKILL_DIR)",
                                        file.relative_to(BUILD).as_posix())

    def test_moved_commands_are_in_skill_md(self):
        """b96e54f 보조 문서에 있던 스크립트 명령(스크립트와 첫 인자)이 같은 스킬의 SKILL.md 본문에 있다."""
        for skill in SAVE_SKILLS:
            old_refs = Env.old / "skills" / skill / "references"
            wanted = set()
            for file in old_refs.glob("*.md"):
                wanted |= set(OLD_COMMAND.findall(file.read_text(encoding="utf-8")))
            body = (BUILD / "skills" / skill / "SKILL.md")
            text = body.read_text(encoding="utf-8") if body.is_file() else ""
            for script, first in sorted(wanted):
                with self.subTest(f"{skill}: {script} {first}"):
                    self.assertIn(f'${{CLAUDE_PLUGIN_ROOT}}/scripts/{script}" {first}', text)

    def test_paths_in_skill_md_exist(self):
        for skill in SAVE_SKILLS:
            folder = BUILD / "skills" / skill
            text = (folder / "SKILL.md").read_text(encoding="utf-8") if (folder / "SKILL.md").is_file() else ""
            with self.subTest(f"{skill} SKILL.md"):
                self.assertTrue(text)
            for rel in set(re.findall(r"\$\{CLAUDE_PLUGIN_ROOT\}/([^\"\s`)]+)", text)):
                with self.subTest(f"{skill}: ${{CLAUDE_PLUGIN_ROOT}}/{rel}"):
                    self.assertTrue((BUILD / rel).exists())
            for rel in set(re.findall(r"\$\{CLAUDE_SKILL_DIR\}/([^\"\s`)]+)", text)):
                with self.subTest(f"{skill}: ${{CLAUDE_SKILL_DIR}}/{rel}"):
                    self.assertTrue((folder / rel).exists())
            for rel in set(re.findall(r"(?<![\w/}])(references/[\w.-]+\.md)", text)):
                with self.subTest(f"{skill}: {rel}"):
                    self.assertTrue((folder / rel).is_file())


# ---------------------------------------------------------------------------------------------------------------
# 7. 문구 정리: 사내 지침 규칙을 다시 적지 않고, 플러그인 이름을 붙여 스킬을 가리키지 않는다
# ---------------------------------------------------------------------------------------------------------------
PHRASES = {
    "금융투자협회 주소 kofia.or.kr": r"kofia\.or\.kr",
    "AX 문의 화면 115.71.30.60/ax(접근 키 화면 제외)": r"115\.71\.30\.60/ax(?!/access-key)",
    "git 명의: git config user.name": r"git config (--global )?user\.name",
    "git 명의: 대화 맥락의 이름·메일": r"대화 맥락[^\n]{0,20}(이름|메일)",
    "AX 문의 유형": r"데이터 조회 요청|환경변수\(env\) 등록|기능 검토 문의|튜토리얼 신청",
    "AX 문의 초안 절차": r"문의 초안",
    "디자인 스킬 먼저 읽기": r"화면 초안을 그리기 전|designing-kiwoom-frontend[^\n]{0,30}먼저|먼저[^\n]{0,30}designing-kiwoom-frontend",
    "전역 메모리": r"global-memory|전역 메모리",
}


def save_flow_files():
    """kw-build 저장 흐름 파일. 단위 6b 의 스킬 폴더는 뺀다."""
    files = []
    for part in (".claude-plugin", "hooks", "scripts", "agents", *(f"skills/{s}" for s in SAVE_SKILLS)):
        folder = BUILD / part
        if folder.is_dir():
            files += [f for f in folder.rglob("*") if f.is_file() and f.suffix in (".md", ".py", ".json", ".txt", ".yml")]
    files += [f for f in BUILD.glob("*.md") if f.is_file()]
    return files


class T7Wording(unittest.TestCase):
    def test_guidance_rules_not_restated(self):
        files = save_flow_files()
        self.assertTrue(files, "kw-build 저장 흐름 파일이 없다")
        for name, pattern in PHRASES.items():
            hits = [f.relative_to(BUILD).as_posix() for f in files if re.search(pattern, f.read_text(encoding="utf-8"))]
            with self.subTest(name):
                self.assertEqual(hits, [])

    def test_no_plugin_qualified_skill_names(self):
        files = save_flow_files()
        self.assertTrue(files, "kw-build 저장 흐름 파일이 없다")
        hits = [f.relative_to(BUILD).as_posix() for f in files
                if re.search(r"\bkw-[a-z0-9-]+:[a-z][a-z0-9-]+", f.read_text(encoding="utf-8"))]
        self.assertEqual(hits, [])


# ---------------------------------------------------------------------------------------------------------------
# 8. plugin.json 과 hooks.json, 공백 경로 실행
# ---------------------------------------------------------------------------------------------------------------
HOOK_FILES = {"SessionStart": "session_start.py", "PreToolUse": "save_guard.py", "SessionEnd": "session_end.py"}


def _registered(event):
    data = json.loads(HOOKS_JSON.read_text(encoding="utf-8")) if HOOKS_JSON.is_file() else {}
    return (data.get("hooks") or {}).get(event) or []


class T8Registration(unittest.TestCase):
    def test_plugin_json(self):
        self.assertTrue(PLUGIN_JSON.is_file())
        data = json.loads(PLUGIN_JSON.read_text(encoding="utf-8"))
        self.assertEqual(data.get("name"), "kw-build")
        self.assertNotIn("version", data)
        self.assertTrue((data.get("description") or "").strip())

    def _hook(self, event, sample):
        entries = [e for e in _registered(event) if re.fullmatch(e.get("matcher", ".*") or ".*", sample)]
        hooks = [h for e in entries for h in e.get("hooks", []) if HOOK_FILES[event] in h.get("command", "")]
        return hooks

    def test_hooks_registered(self):
        for event, sample in (("SessionStart", "startup"), ("SessionStart", "resume"), ("PreToolUse", "Bash"),
                              ("PreToolUse", "PowerShell"), ("SessionEnd", "other")):
            with self.subTest(f"{event} {sample}"):
                hooks = self._hook(event, sample)
                self.assertEqual(len(hooks), 1)
                self.assertEqual(hooks[0]["command"], f'python "${{CLAUDE_PLUGIN_ROOT}}/hooks/{HOOK_FILES[event]}"')
                self.assertNotIn("if", hooks[0])
                self.assertTrue((BUILD / "hooks" / HOOK_FILES[event]).is_file())

    def test_hooks_run_from_path_with_spaces(self):
        """사용자 이름에 공백이 든 PC: 플러그인을 공백 든 경로에 복사하고 등록된 명령 문자열을 Git Bash 와 cmd 에 그대로 넘긴다."""
        self.assertTrue(BUILD.is_dir(), "kw-build 가 없다")
        root = Path(Env.root) / "kw 공백 시험" / "kw-build"
        shutil.copytree(BUILD, root, dirs_exist_ok=True)
        git_exec = subprocess.run(["git", "--exec-path"], capture_output=True, text=True, check=True).stdout.strip()
        bash = Path(git_exec).parents[2] / "bin" / "bash.exe"
        feature = make_feature_with_remote("kwbs-space")
        cases = {
            "PreToolUse": (payload(Env.repos["shared"], "git push origin main"), lambda out: outcome(out)[0] == DENY),
            "SessionStart": ({"cwd": str(feature), "session_id": "kwbs-space", "source": "startup",
                              "hook_event_name": "SessionStart"}, lambda out: bool(context_of(out))),
            "SessionEnd": ({"cwd": str(feature), "session_id": "kwbs-space", "hook_event_name": "SessionEnd"},
                           lambda out: out == ""),
        }
        for event, (data, ok) in cases.items():
            hooks = [h for e in _registered(event) for h in e.get("hooks", []) if HOOK_FILES[event] in h.get("command", "")]
            with self.subTest(f"{event} 등록"):
                self.assertTrue(hooks)
            if not hooks:
                continue
            command = hooks[0]["command"].replace("${CLAUDE_PLUGIN_ROOT}", str(root))
            for shell, argv in (("bash", [str(bash), "-c", command]), ("cmd", f'cmd /d /s /c "{command}"')):
                with self.subTest(f"{event} {shell}"):
                    env = isolated_env()
                    env["CLAUDE_PLUGIN_ROOT"] = str(root)
                    result = subprocess.run(argv, input=json.dumps(data, ensure_ascii=False).encode("utf-8"),
                                            capture_output=True, cwd=data["cwd"], env=env, timeout=120)
                    out = result.stdout.decode("utf-8", "replace").strip()
                    self.assertEqual(result.returncode, 0, result.stderr.decode("utf-8", "replace"))
                    self.assertTrue(ok(out), out[:300])


# ---------------------------------------------------------------------------------------------------------------
# 9. 이전 플러그인 폴더
# ---------------------------------------------------------------------------------------------------------------
class T9OldPluginUntouched(unittest.TestCase):
    def test_kw_github_same_as_b96e54f(self):
        diff = subprocess.run(["git", "-C", str(REPO), "diff", "--quiet", OLD_COMMIT, "--", "plugins/kw-github"])
        extra = subprocess.run(["git", "-C", str(REPO), "status", "--porcelain", "--untracked-files=all", "--", "plugins/kw-github"],
                               capture_output=True, text=True).stdout.strip()
        self.assertEqual((diff.returncode, extra), (0, ""))


if __name__ == "__main__":
    unittest.main(verbosity=2)
