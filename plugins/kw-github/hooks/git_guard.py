"""기록을 지우거나 남의 작업을 덮어쓰는 명령, 공유 대시보드의 직접 push 를 거부한다.

명령 문자열을 먼저 보고, 살펴볼 명령이 없으면 git 을 부르지 않고 통과시킨다. 이 훅은 보안 경계가
아니다. Claude 가 실수로 위험한 명령을 실행하지 않게 하는 장치다. 로컬 브랜치 작업, merge, 직접 commit 은
거부하지 않는다. 기능 레포(1인 레포)의 직접 push 도 거부하지 않는다. 기능별 폴더 구조를 갖춘 공유 대시보드
레포에서만 직접 push 를 거부하고(사용자 결정 2026-12-05), 직접 commit 은 거기서도 허용한다.
main·master·release_AX 의 이전 commit 기록을 지우는 push 와 그 branch 의 삭제, 태그 삭제, 지울 대상을 명령
글자로 알 수 없는 삭제(--mirror, --prune, HEAD, refs/ 를 붙인 이름)는 origin 이 회사 GitHub(KiwoomAX)인 모든
레포에서 거부한다. 이름을 적은 다른 branch 의 삭제와 --dry-run 은 통과한다(사용자 결정 2026-12-15: 꼭 지킬 것만 막는다.
2026-11-10·11-12 결정을 대체한다). 검토 요청을
처리하며 branch 를 함께 지우는 gh pr merge·close 옵션은 폴더와 무관하게 거부한다. 그 밖의 branch 는
`git push --force-with-lease origin <branch 이름>` 형태로만 덮어쓸 수 있다(사용자 결정 2026-12-02). 이 형태가
아닌 강제 push 는 모두 거부한다. 이 형태는 기능 레포에서는 통과하고, 공유 대시보드 레포에서는 다른 push 와
같이 거부한다. 이 형태라도 PC 에 같은 이름의 태그가 있거나, 지워질 commit 중 작성자 이메일이 내 이메일과
다른 commit 이 있으면 거부한다(리뷰 반영 2026-12-03). git 은 GitHub 에 그 이름의 branch 가 없으면 같은 이름의
태그를 지우거나 덮어쓰므로, 이름을 적은 삭제와 lease push 도 PC 에 같은 이름의 태그가 있거나 PC 가 받아 온 GitHub 의
branch 가 없으면 거부한다(최종 리뷰 지적 1, 2026-12-15). 기록 삭제·강제 push 거부는 origin 이
회사 GitHub 가 아니어도 저장 전용 레포(기능 레포와 지원 구조의 공유 대시보드 레포)에 적용한다. gh 로 저장소를
만들거나 설정을 바꾸는 명령도 저장 전용 레포에서 거부한다.
검토 요청 병합은 명령이 실행되는 폴더로 판정한다. 저장 전용 레포와 git 레포가 아닌 폴더에서는 거부하고, 도구 레포와
구조를 옮기지 않은 공유 대시보드, 외부 레포에서는 통과한다. 지금 폴더와 다른 KiwoomAX 레포를 대상으로 적으면 거부한다.
pr-merge 는 저장 전용 레포만 다루므로, pr-merge 안내는 저장 전용 레포로 확인된 병합에만 하고 나머지는 그 레포 폴더에서
병합하라고 안내한다.
KiwoomAX 레포 삭제와 레포 공개 설정 변경은 폴더와 무관하게 거부한다(사용자 결정 2026-12-15).
회사 GitHub 의 ref 를 지우거나 바꾸는 gh 명령은 폴더와 무관하게 거부한다. 보호 branch 가 아닌 branch 를
이름으로 적어 지우는 refs API 요청만 통과한다. 사람의 터미널은 pre-push 훅이 맡고, 그 훅은 기능 레포와
공유 대시보드 레포에만 설치된다.
"""
import json
import os
import re
import shlex
import sys
from pathlib import Path, PureWindowsPath

SCRIPTS = Path(__file__).resolve().parents[1] / "scripts"
sys.path.insert(0, str(SCRIPTS))

GH_WRITE_REASON = "GitHub 저장소 만들기와 설정 변경은 saving-work 로 합니다."
PUSH_REASON = "공유 대시보드에는 saving-work 의 검토를 거쳐 올립니다."
# 아래 문장은 scripts/history_guard.py 와 따로 둔다. 이 파일 맨 위에서 불러오면 불러오기 실패가 거부로 바뀌지 않는다.
HISTORY_REASON = "main·master·release_AX 의 기록을 지우거나 덮어쓰는 push(업로드)는 차단됩니다. AX팀에 문의해 주세요."
UNKNOWN_TARGET_REASON = ("지우거나 덮어쓸 branch 를 알 수 없는 push(업로드)는 차단됩니다. "
                         "branch 이름을 글자 그대로 적어 주세요(예: git push origin --delete <branch>). "
                         "branch 를 받아 오지 않았으면 git fetch 로 먼저 받아 주세요.")
NO_VERIFY_REASON = "검사를 끄는 --no-verify push(업로드)는 차단됩니다. --no-verify 를 빼고 다시 올려 주세요."
TAG_REASON = "GitHub 의 태그 삭제와 덮어쓰기는 차단됩니다. 태그는 지우지 않고 새 이름으로 만들어 주세요."
GRAPHQL_FILE_REASON = "파일에서 읽은 GitHub 요청 내용은 확인할 수 없어 차단됩니다. 요청 내용을 명령에 직접 적어 주세요."
OTHERS_REASON = "GitHub 의 이 branch 에 다른 사람이 만든 commit 이 있어 덮어쓰지 않습니다. 그 commit 을 합친 뒤 올려 주세요."
PR_MERGE_REASON = "이 코드 저장소의 검토 요청 병합은 saving-work 의 pr-merge 로 합니다."
MERGE_TARGET_REASON = ("병합할 코드 저장소를 이 폴더에서 판정할 수 없습니다. "
                       "그 코드 저장소 폴더에서 gh pr merge <번호> 로 병합해 주세요.")
HOOKS_PATH_REASON = "git 검사 폴더(core.hooksPath)를 바꾸는 명령은 차단됩니다."
REF_API_REASON = "GitHub 의 branch·태그를 API 로 만들거나 바꾸는 요청은 차단됩니다. branch 는 git push 로 올려 주세요."
REPO_REASON = "KiwoomAX 코드 저장소 삭제와 코드 저장소 공개 설정 변경은 차단됩니다. AX팀에 문의해 주세요."
DELETE_BRANCH_REASON = ("검토 요청을 처리할 때 branch 를 함께 지우는 옵션은 차단됩니다. "
                        "처리한 뒤 `git push origin --delete <branch>` 로 branch 이름을 적어 지워 주세요.")
FORCE_REASON = ("main·master·release_AX 가 아닌 branch 의 기록은 --force-with-lease 와 branch 이름을 글자 그대로 적어야 "
                "덮어쓸 수 있습니다. 예: git push --force-with-lease origin <branch>. -f 와 + 는 함께 쓰지 않습니다. "
                "main·master·release_AX 의 기록은 덮어쓰지 않습니다.")
# 기본 branch 가 master 인 KiwoomAX 레포도 있다(리뷰 반영 2026-12-03). pre-push 훅은 main 과 release_AX 만 지킨다. 그 훅이
# 설치되는 기능 레포는 저장 스크립트가 master 를 main 으로 옮긴 뒤 master 를 지우기 때문이다.
# release_AX 는 사내 모든 PC 가 받는 배포 branch 다(사용자 결정 2026-12-15).
PROTECTED_BRANCHES = {"main", "master", "release_AX"}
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
# 기록을 지우거나 검사를 끄는 push 옵션과, git 이 줄임말로 받아 주는 가장 짧은 길이다(--pr 은 --progress 와 겹친다).
PUSH_HISTORY_OPTS = (("--mirror", 3), ("--no-verify", 6), ("--prune", 5))
# git push 의 짧은 옵션 중 뒤의 글자를 값으로 받는 옵션이다. 그 뒤의 글자는 옵션으로 읽지 않는다.
PUSH_SHORT_VALUE = "o"
# gh pr merge·close 의 짧은 옵션 중 뒤의 글자를 값으로 받는 옵션이다.
GH_PR_SHORT_VALUE = "RbFtAc"
# gh 가 bool 옵션 값으로 false 로 읽는 글자다.
GH_FALSE_VALUES = {"0", "f", "F", "false", "FALSE", "False"}
BRANCH_DELETE_API = re.compile(r"^repos/[^/]+/[^/]+/git/refs/heads/(.+)$", re.IGNORECASE)
# 강제 push 와 함께 쓰면 태그까지 덮어쓰는 옵션이다.
PUSH_TAG_OPTS = (("--tags", 4), ("--follow-tags", 5))
# git push 에서 값을 다음 낱말로 받는 긴 옵션과, git 이 줄임말로 받아 주는 가장 짧은 길이다(git 2.53 에서 확인).
# 값을 원격이나 refspec, -n 같은 옵션으로 읽지 않게 건너뛴다. --re·--rec 는 git 이 고르지 못해 실행되지 않는다.
PUSH_VALUE_LONG = (("--push-option", 4), ("--receive-pack", 6), ("--recurse-submodules", 6), ("--exec", 3), ("--repo", 5))
# git push 의 긴 옵션 이름이다. 이 이름(과 --no- 를 붙이거나 뗀 이름)을 글자 그대로 쓰지 않은 옵션이 있으면 --dry-run 으로 보지
# 않는다. 모르는 옵션이 -n 을 값으로 가져가면 dry-run 이 아닌데 통과하기 때문이다.
PUSH_LONG_NAMES = {
    "--all", "--branches", "--mirror", "--prune", "--dry-run", "--porcelain", "--delete", "--tags", "--follow-tags",
    "--signed", "--atomic", "--push-option", "--receive-pack", "--exec", "--force-with-lease", "--force-if-includes",
    "--force", "--repo", "--set-upstream", "--thin", "--quiet", "--verbose", "--progress", "--recurse-submodules",
    "--verify", "--ipv4", "--ipv6",
}
API_HOST = re.compile(r"^https?://api\.github\.com/", re.IGNORECASE)
ANY_REFS = re.compile(r"/?repos/[^/]+/[^/]+/git/refs(/|$)", re.IGNORECASE)
COMPANY_REFS = re.compile(r"/?repos/kiwoomax/[^/]+/git/refs(/|$)", re.IGNORECASE)
COMPANY_REPO = re.compile(r"/?repos/kiwoomax/[^/]+/?", re.IGNORECASE)
GRAPHQL_REF_WRITE = re.compile(r"\b(updateRefs?|deleteRef)\b")
GRAPHQL_MERGE = re.compile(r"\b(mergePullRequest|enablePullRequestAutoMerge|mergeBranch)\b")
GRAPHQL_REPO_DELETE = re.compile(r"\bdeleteRepository\b")
GRAPHQL_REPO_UPDATE = re.compile(r"\bupdateRepository\b")
GRAPHQL_VISIBILITY = re.compile(r"\bvisibility\b", re.IGNORECASE)
GITHUB_URL = re.compile(r"^((https?|ssh)://)?([^@/]+@)?(www\.)?github\.com[/:]", re.IGNORECASE)
PR_MERGE_API = re.compile(r"^/?repos/([^/]+/[^/]+)/pulls/\d+/merge/?$", re.IGNORECASE)
# 코드 저장소 자체를 가리키는 API 경로다. 이 경로의 PATCH 가 공개 설정을 바꾸고, DELETE 가 코드 저장소를 지운다.
REPO_API = re.compile(r"^repos/[^/]+/[^/]+/?$", re.IGNORECASE)
# GITHUB_URL 을 뗀 뒤의 owner/이름 이다. 끝의 .git 과 검토 요청 주소의 /pull/<번호> 는 뗀다.
REPO_ID = re.compile(r"^([A-Za-z0-9._-]+)/([A-Za-z0-9._-]+?)(?:\.git)?(?:/pulls?/\d+(?:[/?#].*)?)?/?$")
# owner 없이 이름만 적은 코드 저장소 값이다. gh 는 로그인한 사람의 코드 저장소로 읽는다.
PLAIN_REPO_NAME = re.compile(r"^[A-Za-z0-9._-]+$")
URL_LIKE = re.compile(r"^[A-Za-z][A-Za-z0-9+.-]*://|@")
VISIBILITY_FIELDS = {"private", "visibility"}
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


def _push_parts(args):
    """git push 인자의 (옵션 목록, 위치 인자 목록) 이다. 값을 다음 낱말로 받는 옵션은 값까지 뺀다."""
    options, positional, index = [], [], 0
    while index < len(args):
        word = args[index]
        if word == "-o" or (word.startswith("--") and "=" not in word
                             and any(_long_opt(word, name, shortest) for name, shortest in PUSH_VALUE_LONG)):
            index += 2
            continue
        (options if word.startswith("-") and len(word) > 1 else positional).append(word)
        index += 1
    return options, positional


def _long_opt(word, name, shortest):
    """긴 옵션 name 이거나 git 이 받아 주는 줄임말(shortest 글자 이상)인가. --de 는 --delete 로 읽힌다."""
    stem = word.split("=", 1)[0]
    return word.startswith(name) or (len(stem) >= shortest and name.startswith(stem))


def _short_flags(word):
    """-fd 처럼 묶은 짧은 옵션의 글자들이다. 값을 받는 옵션 뒤의 글자는 값이라 뺀다."""
    if word.startswith("--") or not word.startswith("-"):
        return ""
    flags = ""
    for char in word[1:]:
        if char in PUSH_SHORT_VALUE:
            break
        flags += char
    return flags


def _has_delete_flag(options):
    return any(_long_opt(word, "--delete", 4) or "d" in _short_flags(word) for word in options)


def _is_colon_delete(spec):
    return spec.lstrip("+").startswith(":")


def _delete_targets(args):
    """git push 가 GitHub 에서 지울 이름을 적힌 그대로 모은다. 삭제가 없으면 None 이다.

    --delete·-d 가 있으면 refspec 전부가, 없으면 :<이름> 형태의 refspec 이 지울 대상이다.
    """
    options, positional = _push_parts(args)
    refspecs = positional[1:]
    if _has_delete_flag(options):
        return refspecs
    colon = [spec.lstrip("+")[1:] for spec in refspecs if _is_colon_delete(spec)]
    return colon or None


def _plain_branch(name):
    """branch 이름을 글자 그대로 적었는가. HEAD 와 refs/·heads/·tags/ 를 붙인 이름은 대상을 알 수 없다고 본다."""
    # . 과 .. 는 다른 ref 를 가리킬 수 있다(../heads/main). git 도 이런 이름의 ref 를 만들지 않는다.
    return (bool(SHORT_BRANCH.match(name)) and name != "HEAD" and not name.startswith(("refs/", "heads/", "tags/"))
            and not any(part in (".", "..") for part in name.split("/")))


def _sent_refspecs(options, positional):
    """지우지 않고 올리는 refspec 이다."""
    if _has_delete_flag(options):
        return []
    return [spec for spec in positional[1:] if not _is_colon_delete(spec)]


def _known_long(word):
    """긴 옵션을 줄이지 않고 글자 그대로 적었는가. --no- 를 붙이거나 뗀 이름도 받는다."""
    stem = word.split("=", 1)[0]
    plain = "--" + stem[len("--no-"):] if stem.startswith("--no-") else stem
    return stem in PUSH_LONG_NAMES or plain in PUSH_LONG_NAMES


def _is_dry_run(options):
    # 줄임말은 받지 않는다. 줄임말까지 받으면 거부할 push 가 통과한다. 모르는 긴 옵션이 있어도 dry-run 으로 보지 않는다.
    if any(word.startswith("--") and not _known_long(word) for word in options):
        return False
    return "--dry-run" in options or any("n" in _short_flags(word) for word in options)


def _push_sends(args):
    """push 가 GitHub 에 commit 을 올리는가. --dry-run 과 지우기만 하는 push 는 올리지 않는다."""
    options, positional = _push_parts(args)
    if _is_dry_run(options):
        return False
    return _delete_targets(args) is None or bool(_sent_refspecs(options, positional))


def _push_check(args):
    """git push 의 인자를 본다. (막을 이유, 통과시킨 lease push 의 (원격, 보낼 ref, 덮어쓸 branch) 목록) 이다.

    --no-verify 는 --dry-run 이어도 NO_VERIFY_REASON 이다. 그 밖에 --dry-run 은 아무것도 바꾸지 않아 통과한다.
    보호 branch 의 삭제와 덮어쓰기는 HISTORY_REASON, 태그는 TAG_REASON 이다. --mirror·--prune 과 대상을 알 수
    없는 삭제는 UNKNOWN_TARGET_REASON 이다.
    이름을 적은 다른 branch 의 삭제는 여기서 통과하고, main() 이 delete_pushes 로 태그·받아 온 branch 를 확인한다.
    그 밖의 강제 push 는 `--force-with-lease origin <branch 이름>`
    형태만 통과하고, 나머지는 FORCE_REASON 이다.
    """
    options, positional = _push_parts(args)
    if any(_long_opt(word, "--no-verify", 6) for word in options):
        return NO_VERIFY_REASON, []
    if _is_dry_run(options):
        return None, []
    if any(_long_opt(word, name, shortest) for word in options for name, shortest in PUSH_HISTORY_OPTS):
        return UNKNOWN_TARGET_REASON, []  # --mirror·--prune 은 지워질 branch 를 명령에서 알 수 없다
    deletes = _delete_targets(args)
    if deletes is not None and (not deletes or any(not _plain_branch(name) for name in deletes)):
        return UNKNOWN_TARGET_REASON, []
    if deletes is not None and any(name in PROTECTED_BRANCHES for name in deletes):
        return HISTORY_REASON, []
    refspecs = _sent_refspecs(options, positional)
    if deletes is not None and not refspecs:
        return None, []
    lease = hard = includes = tags = False
    for word in options:
        # 줄임말도 같은 옵션으로 본다. --f·--forc 처럼 git 이 고르지 못하는 줄임말은 lease 없는 강제 push 로 본다.
        if _long_opt(word, "--force-with-lease", 9):
            lease = True
        elif _long_opt(word, "--force-if-includes", 9) or _long_opt(word, "--no-force-if-includes", 12):
            includes = True  # lease 를 돕는 옵션이라 혼자서는 덮어쓰지 않지만, 덮어쓰려는 뜻으로 본다
        elif _long_opt(word, "--force", 3) or _long_opt(word, "--no-force-with-lease", 11):
            hard = True  # lease 검사 없이 덮어쓴다
        elif any(_long_opt(word, name, shortest) for name, shortest in PUSH_TAG_OPTS):
            tags = True
        else:
            hard = hard or "f" in _short_flags(word)
    hard = hard or any(spec.startswith("+") for spec in refspecs)  # refspec 앞의 + 도 lease 검사를 끈다
    if not (lease or hard or includes):
        return None, []
    targets = [_push_target(spec) for spec in refspecs]
    if any(target in PROTECTED_BRANCHES or target.startswith(("refs/heads/", "heads/")) for target in targets):
        return HISTORY_REASON, []
    if tags or any(target.startswith(("refs/tags/", "tags/")) for target in targets):
        return TAG_REASON, []
    if any(target.startswith("refs/") for target in targets):
        return HISTORY_REASON, []  # 그 밖의 refs/ 는 종류를 알 수 없어 거부한다
    if lease and not hard and targets and all(SHORT_BRANCH.match(target) for target in targets):
        return None, [(positional[0], spec.split(":", 1)[0], target) for spec, target in zip(refspecs, targets)]
    return FORCE_REASON, []


def _ref_exists(top, ref):
    """PC 에 ref 가 있는가. git 이 있다·없다로 답하지 못하면 판단하지 못한 것으로 보고 예외를 낸다(거부로 바뀐다)."""
    import gitcmd

    code, _, err = gitcmd.git_try(top, "show-ref", "-q", "--verify", ref)
    if code not in (0, 1):
        raise RuntimeError(f"git show-ref {ref} 실패({code}): {err!r}")
    return code == 0


def _name_reason(top, remote, name):
    """이름만 적은 삭제·덮어쓰기 대상의 이유다.

    git 은 GitHub 에 그 이름의 branch 가 없으면 같은 이름의 태그를 고른다. PC 에 같은 이름의 태그가 있으면 TAG_REASON,
    PC 가 받아 온 GitHub 의 branch 가 없으면 대상을 알 수 없어 UNKNOWN_TARGET_REASON 이다(최종 리뷰 지적 1).
    """
    if _ref_exists(top, f"refs/tags/{name}"):
        return TAG_REASON
    if not _plain_branch(remote) or not _ref_exists(top, f"refs/remotes/{remote}/{name}"):
        return UNKNOWN_TARGET_REASON
    return None


def _delete_reason(top, deletes):
    """이름을 적은 branch 삭제마다 _name_reason 으로 본다."""
    for remote, names in deletes:
        for name in names:
            reason = _name_reason(top, remote, name)
            if reason:
                return reason
    return None


def _lease_reason(top, pushes):
    """lease push 가 태그를 덮어쓰거나, 받아 오지 않은 대상이거나, 남의 commit 을 지우면 그 이유다. 명령 글자만으로는
    알 수 없어 git 에 묻는다."""
    import gitcmd

    me = gitcmd.git_try(top, "config", "user.email")[1].strip().lower()
    for remote, source, target in pushes:
        reason = _name_reason(top, remote, target)
        if reason:
            return reason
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
            return HOOKS_PATH_REASON
        index += 2
    rest = words[index:]
    if rest[:1] == ["push"]:
        return _push_reason(rest[1:])
    if rest[:1] == ["config"]:
        values = [word for word in rest[1:] if not word.startswith("-")]
        values = values[1:] if values[:1] == ["set"] else values  # git config set <이름> <값>
        if len(values) >= 2 and values[0].lower() == "core.hookspath":
            return HOOKS_PATH_REASON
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
    if reason is None and words[index] == "push" and _push_sends(words[index + 1:]):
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
    """gh 명령 한 조각을 본다. 저장 전용 레포에서 막을 이유를 돌려준다.

    REPO_REASON 은 예외로 작업 폴더의 origin 이 KiwoomAX 일 때 거부된다. 검토 요청 병합은 merge_targets 가 본다.
    """
    if words[1:3] == ["repo", "create"]:
        return GH_WRITE_REASON if "--push" in words else None
    if len(words) < 2 or words[1] != "api":
        return None
    method, target = _gh_api_call(words)
    if method not in WRITE_METHODS or PR_MERGE_API.match(target):
        return None
    if ANY_REFS.match(target):
        return None if _branch_delete_api(method, target) else _ref_write_reason(target)
    if method == "DELETE" and REPO_API.match(target) and "{" in target:
        return REPO_REASON  # {owner} 를 쓰면 지금 폴더의 코드 저장소를 지운다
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
    """gh pr merge 조각이면 적은 대상 값 목록(-R/--repo 값과 검토 요청 주소)을, 아니면 None 을 돌려준다."""
    positional, repos = _gh_pr_parts(words)
    if positional[:2] != ["pr", "merge"]:
        return None
    # 번호 대신 검토 요청 주소를 적었다. GitHub 가 아닌 주소도 대상 값으로 모아, 읽지 못하는 값으로 거부한다.
    return repos + [word for word in positional[2:] if GITHUB_URL.match(word) or URL_LIKE.search(word)]


def _merge_values(words):
    """검토 요청 병합 조각이면 적은 대상 값 목록(적지 않았으면 빈 목록)을, 아니면 None 을 돌려준다."""
    if _program(words[0]) != "gh":
        return None
    values = _pr_merge_repo(words)
    if values is not None or words[1:2] != ["api"]:
        return values
    method, target = _gh_api_call(words)
    found = PR_MERGE_API.match(target) if method in WRITE_METHODS else None
    if not found:
        return None
    return [] if found.group(1) == "{owner}/{repo}" else [found.group(1)]


def _repo_id(value):
    """owner/name, https·ssh 주소, 검토 요청 주소를 소문자 (owner, name) 으로 바꾼다. 못 바꾸면 None 이다."""
    found = REPO_ID.match(GITHUB_URL.sub("", value.strip(), count=1))
    return (found.group(1).lower(), found.group(2).lower()) if found else None


def _company_or_unknown(value):
    """코드 저장소 값이 KiwoomAX 를 가리키거나, 무엇을 가리키는지 읽지 못하는 값인가."""
    found = _repo_id(value)
    return found[0] == "kiwoomax" if found else not PLAIN_REPO_NAME.match(value)


def _assigned_repos(prefix):
    """명령 앞에 붙인 GH_REPO=<값> 의 값들이다."""
    return [word.split("=", 1)[1] for word in prefix if word.split("=", 1)[0] == "GH_REPO"]


def _repo_delete_target(words):
    """gh repo delete 조각이면 적은 대상(적지 않았으면 빈 문자열)을, 아니면 None 을 돌려준다."""
    if words[1:3] != ["repo", "delete"]:
        return None
    targets = [word for word in words[3:] if not word.startswith("-")]
    return targets[0] if targets else ""


def _api_bodies(words):
    """gh api 조각의 본문 옵션마다 (옵션, 값) 을 돌려준다. 다른 옵션의 값은 본문으로 읽지 않는다."""
    index = 2
    while index < len(words):
        word = words[index]
        if word.startswith("--") and word.split("=", 1)[0] in GH_API_BODY_OPTS and "=" in word:
            yield tuple(word.split("=", 1))  # --field=private=false 처럼 값을 = 로 붙였다
        elif word in GH_API_BODY_OPTS:
            yield word, words[index + 1] if index + 1 < len(words) else ""
            index += 1
        elif word[:2] in ("-f", "-F") and len(word) > 2:
            yield word[:2], word[3:] if word[2] == "=" else word[2:]  # -Fprivate=false 처럼 값을 붙였다
        elif word in GH_API_VALUE_OPTS:
            index += 1
        index += 1


def _changes_visibility(words):
    """gh api 조각의 본문이 private·visibility 를 바꾸거나, 본문을 --input 파일로 주어 내용을 알 수 없는가."""
    return any(option == "--input" or value.split("=", 1)[0].split("[", 1)[0].strip().lower() in VISIBILITY_FIELDS
               for option, value in _api_bodies(words))


def _graphql_from_file(words):
    """gh api graphql 조각이 본문을 파일에서 읽어(--input, -F 이름=@파일) 명령 글자로 내용을 볼 수 없는가."""
    if words[1:2] != ["api"] or _gh_api_call(words)[1] != "graphql":
        return False
    return any(option == "--input" or (option in ("-F", "--field") and value.split("=", 1)[-1].startswith("@"))
               for option, value in _api_bodies(words))


def _ref_write_reason(target):
    """거부하는 refs API 요청의 이유다. 태그면 TAG_REASON, main·master·release_AX 면 HISTORY_REASON, 그 밖에는
    REF_API_REASON 이다."""
    if re.search(r"/git/refs/tags/", target, re.IGNORECASE):
        return TAG_REASON
    found = BRANCH_DELETE_API.match(target)
    return HISTORY_REASON if found and found.group(1) in PROTECTED_BRANCHES else REF_API_REASON


def _branch_delete_api(method, target):
    """보호 branch 가 아닌 branch 를 이름으로 적어 지우는 refs API 요청인가."""
    found = BRANCH_DELETE_API.match(target) if method == "DELETE" else None
    return bool(found) and _plain_branch(found.group(1)) and found.group(1) not in PROTECTED_BRANCHES


def _pr_deletes_branch(words):
    """gh pr merge·close 에 branch 를 함께 지우는 옵션(--delete-branch, -d)이 있는가."""
    positional, _ = _gh_pr_parts(words)
    if positional[:2] not in (["pr", "merge"], ["pr", "close"]):
        return False
    index = 1
    while index < len(words):
        word = words[index]
        if word in GH_PR_VALUE_OPTS:
            index += 2
            continue
        if word == "--delete-branch":
            return True
        if word.startswith("--delete-branch="):
            # gh 는 false 로 읽는 값만 지우지 않는다. 그 밖의 값은 지우거나 읽지 못하므로 거부한다.
            if word.split("=", 1)[1] not in GH_FALSE_VALUES:
                return True
        if word.startswith("-") and not word.startswith("--"):
            for char in word[1:]:
                if char == "d":
                    return True
                if char in GH_PR_SHORT_VALUE:
                    break
        index += 1
    return False


def _gh_anywhere(words):
    if _pr_deletes_branch(words):
        return DELETE_BRANCH_REASON  # head 가 release_AX 인 검토 요청이면 배포 branch 가 지워진다
    delete = _repo_delete_target(words)
    if delete:
        return REPO_REASON if _company_or_unknown(delete) else None
    if words[1:3] == ["repo", "edit"] and any(
            word == "--visibility" or word.startswith("--visibility=") for word in words[3:]):
        return REPO_REASON  # 공개 설정 변경은 소유자와 관계없이 거부한다
    if len(words) < 2 or words[1] != "api":
        return None
    method, target = _gh_api_call(words)
    if method == "PATCH" and REPO_API.match(target) and _changes_visibility(words):
        return REPO_REASON
    if target == "graphql":
        text = " ".join(words)
        # graphql 은 소유자를 믿을 만하게 읽을 수 없다. 코드 저장소 삭제는 폴더와 무관하게, 공개 설정 변경은
        # 소유자와 무관하게 거부한다.
        if GRAPHQL_REPO_DELETE.search(text) or (GRAPHQL_REPO_UPDATE.search(text) and GRAPHQL_VISIBILITY.search(text)):
            return REPO_REASON
        if GRAPHQL_MERGE.search(" ".join(words)):
            return MERGE_TARGET_REASON  # graphql 은 대상 레포를 알 수 없어 폴더와 무관하게 거부한다
        if GRAPHQL_REF_WRITE.search(text):
            return TAG_REASON if "refs/tags" in text and "refs/heads" not in text else HISTORY_REASON
        return None
    if method in WRITE_METHODS and COMPANY_REFS.match(target):
        return None if _branch_delete_api(method, target) else _ref_write_reason(target)
    return REPO_REASON if method == "DELETE" and COMPANY_REPO.fullmatch(target) else None


def anywhere_reason(command):
    """셸의 현재 폴더와 무관하게 막을 이유를 돌려준다. git 을 부르지 않는다."""
    env_repos = GH_REPO_ENV.findall(command)
    for prefix, words, _ in _located(command, "."):
        if _program(words[0]) != "gh":
            continue
        reason = _gh_anywhere(words)
        # 대상을 적지 않은 gh repo delete 는 GH_REPO 의 코드 저장소를 지운다. 없으면 blocked_commands 가 폴더로 본다.
        if not reason and _repo_delete_target(words) == "" and any(
                _company_or_unknown(value) for value in (_assigned_repos(prefix) or env_repos)):
            reason = REPO_REASON
        if reason:
            return reason
    return None


def _located(command, cwd):
    """명령 조각마다 (앞에 붙인 환경변수 지정, 낱말, 실행되는 폴더) 를 돌려준다. cd 로 바뀌는 폴더를 따라간다."""
    here = Path(cwd)
    for words in segments(command):
        stripped = _strip_assignments(words)
        if not stripped:
            continue
        target = _cd_target(stripped)
        if target is not None:
            here = _resolve(here, target)
            continue
        yield words[:len(words) - len(stripped)], stripped, here


def _commands(command, cwd):
    """명령 조각마다 (낱말, 실행되는 폴더) 를 돌려준다."""
    for _, words, here in _located(command, cwd):
        yield words, here


def merge_targets(command, cwd):
    """검토 요청 병합마다 (실행되는 폴더, 대상 코드 저장소 값) 을 돌려준다. 값을 적지 않았으면 None 이다.

    대상 값은 -R/--repo 값, 검토 요청 주소, API 경로의 <owner>/<이름>, GH_REPO 순서로 찾는다. 명령 앞에 붙이지 않은
    GH_REPO 는 그 병합에 적용되는지 글자만으로 알 수 없어, 그 값들과 함께 None(작업 폴더의 코드 저장소)도 판정한다.
    """
    found = []
    env_repos = GH_REPO_ENV.findall(command)
    for prefix, words, here in _located(command, cwd):
        values = _merge_values(words)
        if values is None:
            continue
        if not values:
            values = _assigned_repos(prefix) or [*env_repos, None]
        found += [(str(here), value) for value in values]
    return found


def graphql_file_folders(command, cwd):
    """본문을 파일에서 읽는 gh api graphql 마다 실행되는 폴더를 돌려준다."""
    return [str(here) for words, here in _commands(command, cwd)
            if _program(words[0]) == "gh" and _graphql_from_file(words)]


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


def delete_pushes(command, cwd):
    """통과시킬 branch 삭제마다 (실행되는 폴더, [(원격, 지울 이름 목록)]) 을 돌려준다. 원격을 적지 않았으면 origin 이다."""
    found = []
    for words, here in _commands(command, cwd):
        if _program(words[0]) != "git":
            continue
        index, workdir = _git_subcommand(words)
        if words[index:index + 1] != ["push"]:
            continue
        args = words[index + 1:]
        options, positional = _push_parts(args)
        if _push_check(args)[0] or _is_dry_run(options):
            continue  # 거부할 push 는 blocked_commands 가, dry-run 은 아무것도 지우지 않는다
        deletes = _delete_targets(args)
        if deletes:
            remote = positional[0] if positional else "origin"
            found.append((_resolve(here, workdir) if workdir else here, [(remote, deletes)]))
    return found


def blocked_commands(command, cwd):
    """레포에 따라 막을 수 있는 명령마다 (이유, 그 명령이 실행되는 폴더) 를 돌려준다. git 을 부르지 않는다.

    PUSH_REASON 은 공유 대시보드에서만, GH_WRITE_REASON 은 저장 전용 레포에서만, REPO_REASON 은 회사 GitHub 레포에서만,
    나머지는 회사 GitHub 레포나 저장 전용 레포에서 거부된다. 어느 레포인지는 main() 이 판정한다. 검토 요청 병합은
    merge_targets 가 따로 돌려준다.
    """
    found = []
    for prefix, words, here in _located(command, cwd):
        program = _program(words[0])
        if program == "git":
            reason, workdir = _git_reason(words)
            where = _resolve(here, workdir) if workdir else here
        elif program == "gh":
            reason, where = _gh_reason(words), here
            if reason is None and _repo_delete_target(words) == "" and not _assigned_repos(prefix):
                reason = REPO_REASON  # 대상을 적지 않으면 지금 폴더의 코드 저장소를 지운다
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


def _origin_id(top):
    import save_work

    url = save_work.origin_url(top)
    return _repo_id(url) if url else None


def _merge_reason(where, value):
    """검토 요청 병합 하나를 판정한다. 대상이 작업 폴더 origin 과 다르면 owner 로, 같거나 없으면 폴더 종류로 본다."""
    import gitcmd
    import save_work

    try:
        top = save_work.locate(where)
    except gitcmd.ToolMissing:
        top = None  # git 이 없어도 gh 는 -R 값으로 병합할 수 있다. 폴더를 모르는 것으로 본다
    if value is not None:
        target = _repo_id(value)
        if target is None:
            return MERGE_TARGET_REASON  # 대상을 읽지 못하면 거부한다
        if target != (_origin_id(top) if top else None):
            return MERGE_TARGET_REASON if target[0] == "kiwoomax" else None
    if top is None:
        return MERGE_TARGET_REASON  # 어느 코드 저장소를 병합하는지 알 수 없다
    # pr-merge 는 저장 전용 코드 저장소만 다룬다. 그 코드 저장소로 확인됐을 때만 pr-merge 를 안내한다.
    return PR_MERGE_REASON if _saving_only(top) else None


def _graphql_file_reason(where):
    """파일로 준 graphql 본문은 내용을 볼 수 없다. 작업 폴더 origin 이 KiwoomAX 이거나 알 수 없으면 거부한다."""
    import gitcmd
    import save_work

    try:
        top = save_work.locate(where)
    except gitcmd.ToolMissing:
        top = None
    origin = _origin_id(top) if top else None
    return GRAPHQL_FILE_REASON if origin is None or origin[0] == "kiwoomax" else None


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
        cwd = payload.get("cwd") or os.getcwd()
        # 검토 요청 병합은 작업 폴더의 종류로 판정한다. 도구 코드 저장소에서는 통과한다(사용자 결정 2026-12-15).
        for where, value in merge_targets(command, cwd):
            reason = _merge_reason(where, value)
            if reason:
                _deny(reason)
                return 0
        for where in graphql_file_folders(command, cwd):
            reason = _graphql_file_reason(where)
            if reason:
                _deny(reason)
                return 0
        found = blocked_commands(command, cwd)
        leases = lease_pushes(command, cwd)
        deletes = delete_pushes(command, cwd)
        if not found and not leases and not deletes:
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
            # 기록 삭제는 KiwoomAX 의 모든 레포에서 막는다(사용자 결정 2026-11-10).
            # 기능 레포의 직접 commit·push 는 막지 않고, 공유 대시보드의 직접 push 는 막는다(사용자 결정 2026-12-05).
            if reason in (PUSH_REASON, REPO_REASON):
                if (_push_blocked_here(top) if reason == PUSH_REASON else shared_repo.is_kiwoomax(top)):
                    _deny(reason)
                    return 0
                continue
            if ((reason in (HISTORY_REASON, UNKNOWN_TARGET_REASON, NO_VERIFY_REASON, TAG_REASON, FORCE_REASON,
                            HOOKS_PATH_REASON, REF_API_REASON)
                     and shared_repo.is_kiwoomax(top))
                    or _saving_only(top)):
                _deny(reason)
                return 0
        # 이름을 적은 삭제와 lease push 는 lease 검사와 같은 범위(KiwoomAX 와 저장 전용 코드 저장소)에서 git 에 묻는다.
        for where, pushes, check in ([(w, p, _delete_reason) for w, p in deletes]
                                     + [(w, p, _lease_reason) for w, p in leases]):
            try:
                top = save_work.locate(where)
            except gitcmd.ToolMissing:
                return 0
            if top is None or not (shared_repo.is_kiwoomax(top) or _saving_only(top)):
                continue
            reason = check(top, pushes)
            if reason:
                _deny(reason)
                return 0
    except Exception as exc:  # noqa: BLE001 — 판단하지 못하면 통과시키지 않는다
        _deny(f"저장 가드가 판단하지 못해 막았습니다: {exc.__class__.__name__}: {exc}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
