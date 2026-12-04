"""기록을 지우거나 남의 작업을 덮어쓰는 명령, 공유 대시보드의 직접 push 를 거부한다.

명령 문자열을 먼저 보고, 살펴볼 명령이 없으면 git 을 부르지 않고 통과시킨다. 이 훅은 보안 경계가
아니다. Claude 가 실수로 위험한 명령을 실행하지 않게 하는 장치다. 로컬 브랜치 작업, merge, 직접 commit 은
거부하지 않는다. 기능 레포(1인 레포)의 직접 push 도 거부하지 않는다. 기능별 폴더 구조를 갖춘 공유 대시보드
레포에서만 직접 push 를 거부하고(사용자 결정 2026-12-05), 직접 commit 은 거기서도 허용한다.
main·master 의 이전 commit 기록을 지우는 push 와 branch·태그 삭제는 origin 이 회사 GitHub(KiwoomAX)인 모든
레포에서 거부한다. 그 밖의 branch 는 `git push --force-with-lease origin <branch 이름>` 형태로만 덮어쓸 수 있다
(사용자 결정 2026-12-02). 이 형태가 아닌 강제 push 는 모두 거부한다. 이 형태는 기능 레포에서는 통과하고,
공유 대시보드 레포에서는 다른 push 와 같이 거부한다. 이 형태라도 PC 에 같은 이름의 태그가 있거나, 지워질
commit 중 작성자 이메일이 내 이메일과 다른 commit 이 있으면 거부한다(리뷰 반영 2026-12-03). 기록 삭제·강제
push·검토 요청 merge 거부는 origin 이 회사 GitHub 가 아니어도 저장 전용 레포(기능 레포와 지원 구조의 공유
대시보드 레포)에 적용한다. gh 로 저장소를 만들거나 설정을 바꾸는 명령도 저장 전용 레포에서 거부한다.
회사 GitHub 의 ref 를 지우거나 바꾸는 gh 명령은 폴더와 무관하게 거부한다. 사람의 터미널은 pre-push 훅이
맡고, 그 훅은 기능 레포와 공유 대시보드 레포에만 설치된다.
"""
import json
import os
import re
import shlex
import sys
from pathlib import Path, PureWindowsPath

SCRIPTS = Path(__file__).resolve().parents[1] / "scripts"
sys.path.insert(0, str(SCRIPTS))

GH_WRITE_REASON = "GitHub 저장소 만들기와 설정 변경은 saving-work 로 한다."
PUSH_REASON = "공유 대시보드에는 saving-work 의 검토를 거쳐 올린다."
# 아래 두 문장은 scripts/history_guard.py 와 같다. 이 파일 맨 위에서 불러오면 불러오기 실패가 거부로 바뀌지 않는다.
HISTORY_REASON = "이전 기록을 지우는 push(업로드)는 차단됩니다. AX팀에 문의해 주세요."
OTHERS_REASON = "GitHub 의 이 branch 에 다른 사람이 만든 commit 이 있어 덮어쓰지 않습니다. 그 commit 을 합친 뒤 올려 주세요."
PR_MERGE_REASON = "검토 요청 반영은 saving-work 의 pr-merge 로 한다."
FORCE_REASON = ("main·master 가 아닌 branch 의 기록은 --force-with-lease 와 branch 이름을 글자 그대로 적어야 "
                "덮어쓸 수 있다. 예: git push --force-with-lease origin <branch>. -f 와 + 는 함께 쓰지 않는다. "
                "main·master 의 기록은 덮어쓰지 않는다.")
# 기본 branch 가 master 인 KiwoomAX 레포도 있다(리뷰 반영 2026-12-03). pre-push 훅은 main 만 지킨다. 그 훅이
# 설치되는 기능 레포는 저장 스크립트가 master 를 main 으로 옮긴 뒤 master 를 지우기 때문이다.
PROTECTED_BRANCHES = {"main", "master"}
# 덮어써도 되는 branch 이름이다. 셸이 바꾸는 $·백틱·따옴표와 * 패턴, @{-1} 같은 형태는 대상을 알 수 없어 거부한다.
SHORT_BRANCH = re.compile(r"^[A-Za-z0-9._-]+(/[A-Za-z0-9._-]+)*$")

SEPARATOR_CHARS = ";&|"
ASSIGNMENT = re.compile(r"^[A-Za-z_][A-Za-z0-9_]*=")
CD_WORDS = {"cd", "chdir", "pushd", "set-location", "sl", "push-location"}
GIT_VALUE_OPTS = {"-C", "-c", "--git-dir", "--work-tree", "--namespace"}
GH_API_VALUE_OPTS = {
    "-X", "--method", "-H", "--header", "-f", "--raw-field", "-F", "--field", "--input",
    "-q", "--jq", "-t", "--template", "--hostname", "--cache", "-p", "--preview",
}
GH_API_BODY_OPTS = {"-f", "--raw-field", "-F", "--field", "--input"}
WRITE_METHODS = {"PUT", "POST", "PATCH", "DELETE"}
PUSH_HISTORY_OPTS = ("--mirror", "--no-verify", "--delete", "--prune")
# 강제 push 와 함께 쓰면 태그까지 덮어쓰는 옵션이다.
PUSH_TAG_OPTS = ("--tags", "--follow-tags")
# git push 에서 값을 다음 낱말로 받는 옵션이다. 값을 원격이나 refspec 으로 읽지 않게 건너뛴다.
PUSH_VALUE_OPTS = {"-o", "--push-option", "--repo", "--receive-pack", "--exec"}
API_HOST = re.compile(r"^https?://api\.github\.com/", re.IGNORECASE)
ANY_REFS = re.compile(r"/?repos/[^/]+/[^/]+/git/refs(/|$)", re.IGNORECASE)
COMPANY_REFS = re.compile(r"/?repos/kiwoomax/[^/]+/git/refs(/|$)", re.IGNORECASE)
COMPANY_REPO = re.compile(r"/?repos/kiwoomax/[^/]+/?", re.IGNORECASE)
GRAPHQL_REF_WRITE = re.compile(r"\b(updateRefs?|deleteRef)\b")
GRAPHQL_MERGE = re.compile(r"\b(mergePullRequest|enablePullRequestAutoMerge|mergeBranch)\b")
# 레포 값의 owner 가 KiwoomAX 인가. owner/repo, github.com/..., git@github.com:... 를 모두 본다.
COMPANY_REPO_ARG = re.compile(r"(^|[/:])kiwoomax/", re.IGNORECASE)
GITHUB_URL = re.compile(r"^((https?|ssh)://)?([^@/]+@)?(www\.)?github\.com[/:]", re.IGNORECASE)
PR_MERGE_API = re.compile(r"^/?repos/([^/]+)/[^/]+/pulls/\d+/merge/?$", re.IGNORECASE)
GH_REPO_ENV = re.compile(r"GH_REPO\s*=\s*['\"]?([^'\";\s]+)", re.IGNORECASE)
# gh pr merge 와 gh pr 공통 옵션 중 값을 받는 옵션이다. 값을 레포나 하위 명령으로 읽지 않게 건너뛴다.
GH_PR_VALUE_OPTS = {"-R", "--repo", "-b", "--body", "-F", "--body-file", "-t", "--subject",
                    "--match-head-commit", "-A", "--author-email"}


def segments(command):
    """명령을 조각으로 나눈다. 따옴표 안의 ; 는 나누지 않는다."""
    text = command.replace("\r\n", "\n").replace("\n", " ; ")
    lexer = shlex.shlex(text, posix=True, punctuation_chars=SEPARATOR_CHARS)
    lexer.whitespace_split = True
    lexer.commenters = ""
    lexer.escape = ""  # Windows 경로의 역슬래시를 글자 그대로 둔다
    try:
        tokens = list(lexer)
    except ValueError:  # 따옴표가 닫히지 않았다
        tokens = re.findall(r"[;&|]+|[^\s;&|]+", text)
    parts, current = [], []
    for token in tokens:
        if token and set(token) <= set(SEPARATOR_CHARS):
            if current:
                parts.append(current)
            current = []
        else:
            current.append(token)
    if current:
        parts.append(current)
    return parts


def _strip_assignments(words):
    index = 0
    while index < len(words) and ASSIGNMENT.match(words[index]):
        index += 1
    return words[index:]


def _cd_target(words):
    if words[0].lower() not in CD_WORDS:
        return None
    targets = [word for word in words[1:] if not word.startswith("-")]
    return targets[-1] if targets else "~"


MSYS_DRIVE = re.compile(r"^/([A-Za-z])(?=/|$)")


def _resolve(base, target):
    # Bash 도구는 Git Bash 라서 C:\work 를 /c/work 로 쓴다. 그대로 읽으면 C:\c\work 가 된다.
    target = MSYS_DRIVE.sub(lambda found: found.group(1).upper() + ":", str(target))
    return Path(base) / Path(target).expanduser()


def _program(word):
    """git.exe·Git·전체 경로의 git.exe 를 모두 git 으로 읽는다. PowerShell 의 호출 연산자 & 는 구분자로 이미 빠졌다."""
    name = PureWindowsPath(word).name.lower()
    return name[:-len(".exe")] if name.endswith(".exe") else name


def _push_target(spec):
    """refspec 이 덮어쓸 GitHub 쪽 이름이다. branch 면 refs/heads/ 를 뗀 이름, 다른 ref 면 refs/ 로 시작하는 이름이다.

    HEAD 처럼 지금 branch 에 따라 달라지는 이름은 명령만으로 알 수 없으므로 빈 문자열이다.
    """
    target = spec.lstrip("+").rsplit(":", 1)[-1]
    if target.startswith("refs/heads/"):
        target = target[len("refs/heads/"):]
    return "" if target in ("HEAD", "@") else target


def _push_reason(args):
    return _push_check(args)[0]


def _push_check(args):
    """git push 의 인자를 본다. (막을 이유, 통과시킨 lease push 의 (원격, 보낼 ref, 덮어쓸 branch) 목록) 이다.

    기록을 지우는 옵션, 삭제, main·master·태그 덮어쓰기는 HISTORY_REASON 이다. 그 밖의 강제 push 는
    `--force-with-lease origin <branch 이름>` 형태만 통과하고, 나머지는 FORCE_REASON 이다.
    """
    lease = hard = includes = tags = False
    positional, index = [], 0
    while index < len(args):
        word = args[index]
        if word in PUSH_VALUE_OPTS:
            index += 2
            continue
        if word.startswith(PUSH_HISTORY_OPTS) or word.lstrip("+").startswith(":"):
            return HISTORY_REASON, []
        if word.startswith("--force-with-lease"):
            lease = True
        elif word.startswith(("--force-if-includes", "--no-force-if-includes")):
            includes = True  # lease 를 돕는 옵션이라 혼자서는 덮어쓰지 않지만, 덮어쓰려는 뜻으로 본다
        elif word.startswith(("--force", "--no-force-with-lease")):
            hard = True  # lease 검사 없이 덮어쓴다
        elif word.startswith(PUSH_TAG_OPTS):
            tags = True
        elif word.startswith("-") and not word.startswith("--") and len(word) > 1:
            if "d" in word[1:]:
                return HISTORY_REASON, []
            hard = hard or "f" in word[1:]
        elif not word.startswith("-"):
            positional.append(word)
        index += 1
    refspecs = positional[1:]
    hard = hard or any(spec.startswith("+") for spec in refspecs)  # refspec 앞의 + 도 lease 검사를 끈다
    if not (lease or hard or includes):
        return None, []
    targets = [_push_target(spec) for spec in refspecs]
    if tags or any(target in PROTECTED_BRANCHES or target.startswith(("refs/", "heads/", "tags/"))
                   for target in targets):
        return HISTORY_REASON, []
    if lease and not hard and targets and all(SHORT_BRANCH.match(target) for target in targets):
        return None, [(positional[0], spec.split(":", 1)[0], target) for spec, target in zip(refspecs, targets)]
    return FORCE_REASON, []


def _lease_reason(top, pushes):
    """lease push 가 태그를 덮어쓰거나 남의 commit 을 지우면 그 이유다. 명령 글자만으로는 알 수 없어 git 에 묻는다."""
    import gitcmd

    me = gitcmd.git_try(top, "config", "user.email")[1].strip().lower()
    for remote, source, target in pushes:
        if gitcmd.git_try(top, "show-ref", "-q", "--verify", f"refs/tags/{target}")[0] == 0:
            return HISTORY_REASON
        # PC 가 아는 GitHub 의 끝에는 있고 보낼 commit 에는 없는 commit 이 지워진다.
        code, out, _ = gitcmd.git_try(top, "log", "--format=%ae", f"refs/remotes/{remote}/{target}",
                                      "--not", source, "--")
        if code == 0 and any(line.strip().lower() != me for line in out.splitlines()):
            return OTHERS_REASON
    return None


def _history_git_reason(words):
    """이전 기록을 지우거나 pre-push 훅을 끄는 git 명령이면 그 이유를 돌려준다."""
    index = 1
    while index < len(words) and words[index].startswith("-"):
        if words[index] not in GIT_VALUE_OPTS:
            index += 1
            continue
        if words[index] == "-c" and words[index + 1:index + 2] and \
                words[index + 1].lower().startswith("core.hookspath="):
            return HISTORY_REASON
        index += 2
    rest = words[index:]
    if rest[:1] == ["push"]:
        return _push_reason(rest[1:])
    if rest[:1] == ["config"]:
        values = [word for word in rest[1:] if not word.startswith("-")]
        values = values[1:] if values[:1] == ["set"] else values  # git config set <이름> <값>
        if len(values) >= 2 and values[0].lower() == "core.hookspath":
            return HISTORY_REASON
    return None


def _push_blocked_here(top):
    """직접 git push 를 거부할 레포인가. 기능별 폴더 구조를 갖춘 공유 대시보드만 거부한다."""
    import shared_repo

    return shared_repo.repo_kind(top) == "shared" and shared_repo.supported(top)


def _saving_only(top):
    """기능 레포이거나 지원 구조 공유 대시보드인가. origin 이 회사 GitHub 밖이어도 해당한다."""
    import save_work

    return save_work.is_feature_repo(top) or _push_blocked_here(top)


def _git_subcommand(words):
    """git 명령 한 조각의 (하위 명령의 위치, -C 로 준 폴더) 를 돌려준다."""
    index, workdir = 1, None
    while index < len(words) and words[index].startswith("-"):
        if words[index] in GIT_VALUE_OPTS:
            if words[index] == "-C" and index + 1 < len(words):
                workdir = words[index + 1] if workdir is None else str(Path(workdir) / words[index + 1])
            index += 2
        else:
            index += 1
    return index, workdir


def _git_reason(words):
    """git 명령 한 조각을 본다. (저장 전용 레포에서 막을 이유, -C 로 준 폴더) 를 돌려준다. commit 은 이유가 없다."""
    index, workdir = _git_subcommand(words)
    if index >= len(words):
        return None, workdir
    reason = _history_git_reason(words)
    if reason is None and words[index] == "push":
        reason = PUSH_REASON  # 기록 삭제·강제 push 가 아닌 일반 push 다. 공유 대시보드에서만 거부된다
    return reason, workdir


def _gh_api_call(words):
    """gh api 조각의 (대문자 메서드, 대상 경로) 를 돌려준다."""
    method, target, has_body, index = "", "", False, 2
    while index < len(words):
        word = words[index]
        if word.startswith("--method="):
            method = word.split("=", 1)[1]
        elif word.startswith("-X") and len(word) > 2:
            method = word[2:].lstrip("=")
        elif "=" in word and word.split("=", 1)[0] in GH_API_BODY_OPTS:
            has_body = True  # --field=type=x 와 -f=x 처럼 값을 = 로 붙인 본문 옵션이다
        elif word in GH_API_VALUE_OPTS:
            # 옵션 값을 경로로 집지 않도록 값까지 건너뛴다.
            if word in ("-X", "--method") and index + 1 < len(words):
                method = words[index + 1]
            has_body = has_body or word in GH_API_BODY_OPTS
            index += 2
            continue
        elif not word.startswith("-") and not target:
            target = word
        index += 1
    # gh api 는 -f 나 -F 로 본문을 주면 -X 가 없어도 POST 로 보낸다.
    target = re.sub(r"/{2,}", "/", re.split(r"[?#]", API_HOST.sub("", target), 1)[0])
    return (method or ("POST" if has_body else "GET")).upper(), target.lstrip("/")


def _gh_reason(words):
    """gh 명령 한 조각을 본다. 저장 전용 레포에서 막을 이유를 돌려준다."""
    if _pr_merge_repo(words) == "":
        return PR_MERGE_REASON  # 레포를 적지 않으면 지금 폴더의 레포를 merge 한다
    if len(words) > 1 and words[1] == "api":
        method, target = _gh_api_call(words)
        if method in WRITE_METHODS and PR_MERGE_API.match(target):
            return PR_MERGE_REASON  # {owner} 를 쓰면 지금 폴더의 레포를 merge 한다
    if words[1:3] == ["repo", "create"]:
        return GH_WRITE_REASON if "--push" in words else None
    if len(words) < 2 or words[1] != "api":
        return None
    method, target = _gh_api_call(words)
    if method not in WRITE_METHODS:
        return None
    if ANY_REFS.match(target):
        return HISTORY_REASON
    parts = target.lstrip("/").split("/")
    # 이슈 요청은 코드를 올리지 않는다. 작업 이슈와 기능 이슈의 Issue Type 설정이 이 요청을 쓴다.
    is_issue = parts[0] == "repos" and len(parts) > 3 and parts[3] == "issues"
    return GH_WRITE_REASON if parts[0] == "repos" and not is_issue else None


def _gh_pr_parts(words):
    """gh 조각의 (위치 인자, -R/--repo 값 목록) 이다. 옵션 값은 위치 인자에서 뺀다."""
    positional, repos, index = [], [], 1
    while index < len(words):
        word = words[index]
        if word in GH_PR_VALUE_OPTS:
            if word in ("-R", "--repo") and index + 1 < len(words):
                repos.append(words[index + 1])
            index += 2
            continue
        if word.startswith("--repo="):
            repos.append(word[len("--repo="):])
        elif word.startswith("-R") and len(word) > 2:
            repos.append(word[2:].lstrip("="))
        elif not word.startswith("-"):
            positional.append(word)
        index += 1
    return positional, repos


def _pr_merge_repo(words):
    """gh pr merge 조각이면 레포 값(회사 레포가 하나라도 있으면 그 값, 없으면 빈 문자열)을, 아니면 None 을 돌려준다."""
    positional, repos = _gh_pr_parts(words)
    if positional[:2] != ["pr", "merge"]:
        return None
    repos += [word for word in positional[2:] if GITHUB_URL.match(word)]  # 레포 대신 검토 요청 주소를 적었다
    company = [repo for repo in repos if COMPANY_REPO_ARG.search(GITHUB_URL.sub("", repo) or repo)]
    if company:
        return company[0]
    return repos[0] if repos else ""


def _gh_anywhere(words):
    repo = _pr_merge_repo(words)
    if repo and COMPANY_REPO_ARG.search(GITHUB_URL.sub("", repo) or repo):
        return PR_MERGE_REASON
    if words[1:3] == ["repo", "delete"]:
        return HISTORY_REASON
    if len(words) < 2 or words[1] != "api":
        return None
    method, target = _gh_api_call(words)
    merge = PR_MERGE_API.match(target)
    if method in WRITE_METHODS and merge and merge.group(1).lower() == "kiwoomax":
        return PR_MERGE_REASON
    if target == "graphql":
        if GRAPHQL_MERGE.search(" ".join(words)):
            return PR_MERGE_REASON  # graphql 은 대상 레포를 알 수 없어 폴더와 무관하게 거부한다
        return HISTORY_REASON if GRAPHQL_REF_WRITE.search(" ".join(words)) else None
    if method in WRITE_METHODS and COMPANY_REFS.match(target):
        return HISTORY_REASON
    return HISTORY_REASON if method == "DELETE" and COMPANY_REPO.fullmatch(target) else None


def anywhere_reason(command):
    """셸의 현재 폴더와 무관하게 막을 이유를 돌려준다. git 을 부르지 않는다."""
    env_repo = [value for value in GH_REPO_ENV.findall(command) if COMPANY_REPO_ARG.search(value)]
    for words in segments(command):
        words = _strip_assignments(words)
        if env_repo and words and _program(words[0]) == "gh" and _pr_merge_repo(words) == "":
            return PR_MERGE_REASON  # GH_REPO 환경변수로 회사 레포를 지정했다
        reason = _gh_anywhere(words) if words and _program(words[0]) == "gh" else None
        if reason:
            return reason
    return None


def _commands(command, cwd):
    """명령 조각마다 (낱말, 실행되는 폴더) 를 돌려준다. cd 로 바뀌는 폴더를 따라간다."""
    here = Path(cwd)
    for words in segments(command):
        words = _strip_assignments(words)
        if not words:
            continue
        target = _cd_target(words)
        if target is not None:
            here = _resolve(here, target)
            continue
        yield words, here


def lease_pushes(command, cwd):
    """통과시킬 lease push 마다 (실행되는 폴더, (원격, 보낼 ref, 덮어쓸 branch) 목록) 을 돌려준다."""
    found = []
    for words, here in _commands(command, cwd):
        if _program(words[0]) != "git":
            continue
        index, workdir = _git_subcommand(words)
        if words[index:index + 1] != ["push"]:
            continue
        pushes = _push_check(words[index + 1:])[1]
        if pushes:
            found.append((_resolve(here, workdir) if workdir else here, pushes))
    return found


def blocked_commands(command, cwd):
    """레포에 따라 막을 수 있는 명령마다 (이유, 그 명령이 실행되는 폴더) 를 돌려준다. git 을 부르지 않는다.

    PUSH_REASON 은 공유 대시보드에서만, GH_WRITE_REASON 은 저장 전용 레포에서만, 나머지는 회사 GitHub 레포나
    저장 전용 레포에서 거부된다. 어느 레포인지는 main() 이 판정한다.
    """
    found = []
    for words, here in _commands(command, cwd):
        program = _program(words[0])
        if program == "git":
            reason, workdir = _git_reason(words)
            where = _resolve(here, workdir) if workdir else here
        elif program == "gh":
            reason, where = _gh_reason(words), here
        else:
            continue
        if reason:
            found.append((reason, where))
    return found


def blocked(command):
    found = blocked_commands(command, ".")
    return found[0][0] if found else None


def _deny(reason):
    # ensure_ascii 를 켠 채 내보낸다. 한국어 Windows 의 cp949 표준 출력에서도 글자가 깨지지 않는다.
    print(json.dumps({
        "hookSpecificOutput": {
            "hookEventName": "PreToolUse",
            "permissionDecision": "deny",
            "permissionDecisionReason": reason,
        }
    }))


def _mark_session(payload):
    """셸 명령마다 이 세션이 작업 중이라고 표시한다. 실패해도 판정에는 영향을 주지 않는다."""
    try:
        import session_mark

        session_mark.touch(payload.get("cwd") or os.getcwd(), payload.get("session_id"))
    except Exception:  # noqa: BLE001 — 표시는 보조 정보다
        pass


def main():
    try:
        payload = json.loads(sys.stdin.buffer.read().decode("utf-8") or "{}")
        command = (payload.get("tool_input") or {}).get("command") or ""
        _mark_session(payload)
        anywhere = anywhere_reason(command)
        if anywhere:
            _deny(anywhere)
            return 0
        found = blocked_commands(command, payload.get("cwd") or os.getcwd())
        leases = lease_pushes(command, payload.get("cwd") or os.getcwd())
        if not found and not leases:
            return 0
        import gitcmd
        import save_work
        import shared_repo

        for reason, where in found:
            try:
                top = save_work.locate(where)
            except gitcmd.ToolMissing:
                return 0  # git 이 없으면 막으려던 명령도 실행되지 않는다
            if top is None:
                continue  # 레포가 아닌 폴더에서는 git push 가 실행되지 않는다
            # 지원 구조가 아닌 대시보드의 일반 push 는 막지 않는다(사용자 결정 2026-10-21). 기록 삭제만 막는다.
            # 기록 삭제는 KiwoomAX 의 모든 레포에서 막는다(사용자 결정 2026-11-10). 검토 요청 merge 도 같다(2026-11-12).
            # 기능 레포의 직접 commit·push 는 막지 않고, 공유 대시보드의 직접 push 는 막는다(사용자 결정 2026-12-05).
            if reason == PUSH_REASON:
                if _push_blocked_here(top):
                    _deny(reason)
                    return 0
                continue
            if ((reason in (HISTORY_REASON, FORCE_REASON, PR_MERGE_REASON) and shared_repo.is_kiwoomax(top))
                    or _saving_only(top)):
                _deny(reason)
                return 0
        for where, pushes in leases:
            try:
                top = save_work.locate(where)
            except gitcmd.ToolMissing:
                return 0
            if top is None or not (shared_repo.is_kiwoomax(top) or _saving_only(top)):
                continue
            reason = _lease_reason(top, pushes)
            if reason:
                _deny(reason)
                return 0
    except Exception as exc:  # noqa: BLE001 — 판단하지 못하면 통과시키지 않는다
        _deny(f"저장 가드가 판단하지 못해 막았다: {exc.__class__.__name__}: {exc}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
