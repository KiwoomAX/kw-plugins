"""저장 흐름 가드. 기능 코드 저장소와 공유 대시보드의 저장 흐름을 지키는 규칙을 터미널 명령을 실행하기 전에 판정한다.

PreToolUse(Bash·PowerShell) 입력을 표준 입력으로 받는다. 판정 코드는 b96e54f 의 kw-github hooks/git_guard.py 를 옮겼고,
동작도 같다(설계 2026-12-16-rebuild-design.md 5.4). 그 가운데 기록 보호 훅(kw-control-tower 의 hooks/history-guard.py,
설계 5.1 표의 6줄)으로 옮긴 규칙은 이 가드가 판정하지 않는다. 이 가드가 맡는 규칙은 다음과 같다.

- 기능별 폴더 구조를 갖춘 공유 대시보드의 직접 push: 거부(saving-work 안내)
- 저장 전용 코드 저장소(기능 코드 저장소와 지원 구조 공유 대시보드)의 검토 요청 병합: 거부(pr-merge 안내). 대상 코드 저장소를
  알 수 없는 병합도 거부
- 저장 전용 코드 저장소의 코드 저장소 만들기(gh repo create --push)와 GitHub API 쓰기: 거부
- KiwoomAX 코드 저장소와 저장 전용 코드 저장소의 --no-verify push: --no-verify 를 뺀 명령으로 고쳐 실행
- origin 이 KiwoomAX 가 아닌 저장 전용 코드 저장소의 기록 삭제·강제 push: git_guard.py 와 같이 판정. 기록 보호 훅은 origin 이
  KiwoomAX 인 코드 저장소만 보기 때문이다

나누는 방법. 이 파일에는 git_guard.py 의 판정 코드와 함께, 같은 코드를 기록 보호 훅과 같은 범위로 읽는 「기록 보호 읽기」가 있다
(_HISTORY_VIEW). 명령을 먼저 기록 보호 읽기로 판정해 거부나 고쳐 실행이 나오면 이 가드는 아무것도 출력하지 않는다. 그 명령은
기록 보호 훅이 판정한다. 기록 보호 읽기가 통과시킨 명령만 git_guard.py 와 같은 판정을 낸다. 그래서 두 훅이 같은 명령에 고친
명령을 하나씩 내는 일이 없고(계획 「확인할 실패 조건」 2), 고친 명령으로 다시 실행하는 흐름의 마지막 결과는 b96e54f 와 같다.
예: `git push --no-verify -f origin feat/x` 는 기록 보호 훅이 먼저 lease 형태로 고치고, 다시 실행한 명령에서 이 가드가
--no-verify 를 뺀다. 기록 보호 훅(컨트롤 타워)이 비활성화된 PC 에서는 그 몫의 명령을 아무도 판정하지 않는다.

전환 기간에는 이전 플러그인의 git 가드가 같은 명령을 판정한다. 이 PC 에 kw-github@kiwoom-ax 가 설치되어 있고(설치 기록과
설치 폴더) 활성화되어 있으면 이 가드는 판정하지 않고, 세션 표시도 하지 않고 끝난다. 조건은 기록 보호 훅과 같다.

명령마다 실행되므로 빨리 끝나는 길을 둔다. 훅 입력에 git·gh 글자가 없으면 다른 모듈을 불러오지 않고 끝난다. git·gh 가 있어도
push·hooksPath·gh 글자가 없으면 세션 표시만 하고 끝난다. 판정에 필요한 코드 저장소 정보는 한 번 실행에서 한 번만 git 에 묻는다.

이 가드는 보안 경계가 아니다. 클로드가 실수로 저장 흐름을 건너뛰지 않게 하는 장치다. 판단하지 못하면 거부한다.
"""
import sys

# 빨리 끝나는 길. 훅 입력 전체에 git·gh 글자가 없으면 판정할 명령이 없다(세션 ID·경로 글자에 있으면 아래에서 명령만 다시 본다).
_RAW = sys.stdin.buffer.read() if __name__ == "__main__" else b""
if __name__ == "__main__" and b"git" not in _RAW.lower() and b"gh" not in _RAW.lower():
    raise SystemExit(0)

import json  # noqa: E402
import os  # noqa: E402
import re  # noqa: E402
import shlex  # noqa: E402
from functools import lru_cache  # noqa: E402
from pathlib import Path, PureWindowsPath  # noqa: E402

SCRIPTS = Path(__file__).resolve().parents[1] / "scripts"
sys.path.insert(0, str(SCRIPTS))

GH_WRITE_REASON = "GitHub 저장소 만들기와 설정 변경은 saving-work 로 합니다."
PUSH_REASON = "공유 대시보드에는 saving-work 의 검토를 거쳐 올립니다."
# 아래 문장은 scripts/history_guard.py 와 따로 둔다. 이 파일 맨 위에서 불러오면 불러오기 실패가 거부로 바뀌지 않는다.
HISTORY_REASON = "main·master·release_AX 의 기록을 지우거나 덮어쓰는 push(업로드)는 차단됩니다. AX팀에 문의해 주세요."
UNKNOWN_TARGET_REASON = ("지우거나 덮어쓸 branch 를 확인할 수 없는 push(업로드)는 차단됩니다. "
                         "branch 이름을 적은 삭제는 할 수 있습니다. 예: git push origin --delete refs/heads/<branch>")
NO_VERIFY_REASON = "검사를 끄는 --no-verify push(업로드)는 차단됩니다. --no-verify 가 없는 push 는 검사를 거쳐 올라갑니다."
TAG_REASON = "GitHub 의 태그 삭제와 덮어쓰기는 차단됩니다. 태그는 지우지 않고 새 이름으로 만들어 주세요."
GRAPHQL_FILE_REASON = "파일에서 읽은 GitHub 요청 내용은 확인할 수 없어 차단됩니다. 요청 내용을 명령 글자로 적은 요청은 확인해 처리합니다."
ESCAPE_REASON = ("역슬래시(\\)나 백틱(`)이 든 push(업로드)와 검토 요청 병합·닫기 명령은 터미널이 어떻게 읽을지 확인할 수 없어 "
                 "차단됩니다. 역슬래시와 백틱 없이 다시 실행해 주세요. 띄어쓰기나 따옴표가 든 옵션 값은 작은따옴표로 감쌉니다. "
                 "예: git push -o 'ci skip' origin <branch>")
# 고친 명령이 있으면 이 문구 뒤에 고친 명령 전체를 붙여 거부한다(Task 1 결론 방식 B). 클로드가 이 명령으로 다시 실행한다.
REWRITTEN_REASON = "이 명령은 다음처럼 고쳐 실행해야 합니다. 다시 실행해 주세요: "
OTHERS_REASON = "GitHub 의 이 branch 에 다른 사람이 만든 commit 이 있어 덮어쓰지 않습니다. 그 commit 을 합친 뒤 올려 주세요."
PR_MERGE_REASON = "이 코드 저장소의 검토 요청 병합은 saving-work 의 pr-merge 로 합니다."
MERGE_TARGET_REASON = ("병합할 코드 저장소를 이 폴더에서 판정할 수 없습니다. "
                       "그 코드 저장소 폴더에서 gh pr merge <번호> 로 병합해 주세요.")
HOOKS_PATH_REASON = "git 검사 폴더(core.hooksPath)를 바꾸는 명령은 차단됩니다."
REF_API_REASON = "GitHub 의 branch·태그를 API 로 만들거나 바꾸는 요청은 차단됩니다. branch 는 git push 로 올려 주세요."
REPO_REASON = "KiwoomAX 코드 저장소 삭제와 코드 저장소 공개 설정 변경은 차단됩니다. AX팀에 문의해 주세요."
DELETE_BRANCH_REASON = ("검토 요청을 처리할 때 branch 를 함께 지우는 옵션은 차단됩니다. "
                        "처리한 뒤 `git push origin --delete refs/heads/<branch>` 로 branch 이름을 적어 지워 주세요.")
FORCE_REASON = ("main·master·release_AX 가 아닌 branch 의 기록은 --force-with-lease 와 branch 이름을 글자 그대로 적어야 "
                "덮어쓸 수 있습니다. 예: git push --force-with-lease=refs/heads/<branch> origin <원본>:refs/heads/<branch>. "
                "-f 와 + 는 함께 쓰지 않습니다. "
                "main·master·release_AX 의 기록은 덮어쓰지 않습니다.")
# 기본 branch 가 master 인 KiwoomAX 레포도 있다(리뷰 반영 2026-12-03). pre-push 훅은 main 과 release_AX 만 지킨다. 그 훅이
# 설치되는 기능 레포는 저장 스크립트가 master 를 main 으로 옮긴 뒤 master 를 지우기 때문이다.
# release_AX 는 사내 모든 PC 가 받는 배포 branch 다(사용자 결정 2026-12-15).
# 기록 보호 훅(kw-control-tower hooks/history-guard.py)의 같은 이름 줄을 복사했다. 저장소 검사가 두 줄이 같은지 본다.
PROTECTED_BRANCHES = ("main", "master", "release_AX")
# 덮어써도 되는 branch 이름이다. 터미널이 바꾸는 $·백틱·따옴표와 * 패턴, @{-1} 같은 형태는 대상을 알 수 없어 거부한다.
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
# gh pr merge·close 의 짧은 옵션 중 뒤의 글자를 값으로 받는 옵션이다.
GH_PR_SHORT_VALUE = "RbFtAc"
# gh 가 bool 옵션 값으로 false·true 로 읽는 글자다. 그 밖의 값이면 gh 가 명령을 실행하지 않는다.
GH_FALSE_VALUES = {"0", "f", "F", "false", "FALSE", "False"}
GH_TRUE_VALUES = {"1", "t", "T", "true", "TRUE", "True"}
BRANCH_DELETE_API = re.compile(r"^repos/[^/]+/[^/]+/git/refs/heads/(.+)$", re.IGNORECASE)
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


# 기록 보호 읽기인가. 참이면 기록 보호 훅(history-guard.py)이 판정하는 범위만 판정한다. 저장 흐름 규칙(직접 push, 검토 요청
# 병합, GitHub 쓰기, --no-verify, 대상을 알 수 없는 graphql 병합)을 보지 않고, 코드 저장소는 origin 이 KiwoomAX 인지로만 구분한다.
_HISTORY_VIEW = [False]

# 주석을 지우고 읽는가. judge 와 rewrite 는 두 방식으로 모두 읽는다. 터미널이 어디까지를 주석으로 보는지는 이스케이프한 따옴표
# (\"·`")와 공백 때문에 이 훅이 정확히 알 수 없다. 두 판정이 다르면 거부 쪽을 따른다(spec 「판정이 모호하면 위험한 쪽으로
# 읽는다」, 재검토 지적 2026-12-16).
_READ_COMMENTS = [True]


def _both_readings(function, *args):
    """function 을 주석을 지운 읽기와 지우지 않은 읽기로 한 번씩 실행해 (지운 결과, 지우지 않은 결과) 를 돌려준다."""
    results = []
    for blank in (True, False):
        before = _READ_COMMENTS[0]
        _READ_COMMENTS[0] = blank
        try:
            results.append(function(*args))
        finally:
            _READ_COMMENTS[0] = before
    return tuple(results)


def _blank_comments(command):
    """터미널 주석을 같은 길이의 공백으로 바꾼다. 글자 위치는 그대로다.

    Bash 와 PowerShell 은 따옴표 밖에서 단어 첫 글자로 나온 # 부터 그 줄 끝까지를 실행하지 않는다. 그 글자를 옵션으로
    읽으면 주석 안의 --dry-run 이나 --verify 때문에 거부할 push 가 통과한다(최종 검토 Important 1). 단어 중간의 #(feat#1)과
    따옴표 안의 # 은 그대로 둔다. 따옴표가 닫히지 않으면 그 뒤는 바꾸지 않는다.
    """
    if not _READ_COMMENTS[0]:
        return command
    chars, index, size, word_start = list(command), 0, len(command), True
    while index < size:
        char = command[index]
        if char.isspace() or char in SEPARATOR_CHARS:
            word_start = True
            index += 1
            continue
        if char == "#" and word_start:
            end = command.find("\n", index)
            end = size if end < 0 else end
            chars[index:end] = " " * (end - index)
            index = end
            continue
        word_start = False
        if char in "'\"":
            close = command.find(char, index + 1)
            if close < 0:
                break
            index = close + 1
            continue
        index += 1
    return "".join(chars)


HEREDOC_STOP = set(" \t\r\n;&|<>()")


def _heredoc_word(command, index):
    """<< 뒤의 끝 표시 단어를 읽어 (끝 표시, 따옴표로 감쌌는가, 단어 끝 위치) 를 돌려준다. 단어가 없으면 끝 표시는 "" 다."""
    size = len(command)
    while index < size and command[index] in " \t":
        index += 1
    value, quoted = [], False
    while index < size and command[index] not in HEREDOC_STOP:
        char = command[index]
        if char in "'\"":
            close = command.find(char, index + 1)
            if close < 0:
                return "", False, size
            value.append(command[index + 1:close])
            quoted, index = True, close + 1
        elif char == "\\":
            quoted = True
            value.append(command[index + 1:index + 2])
            index += 2
        else:
            value.append(char)
            index += 1
    return "".join(value), quoted, index


# 본문을 비우는 heredoc 의 여는 줄에 들어가면 안 되는 글자다. 파이프·명령 나누기·백그라운드 실행·묶음·명령 치환·프로세스
# 치환($(·<(·>( 는 괄호로 잡는다)·역슬래시·백틱이 있으면 본문이 셸에 넘어갈 수 있다(결정 기록 2026-12-16 「단위 6a 판정
# 불합격 2회 처리」).
HEREDOC_LINE_FORBIDDEN = set("|&;{}()`\\")
# 앞 줄에 나오면 그 뒤 heredoc 본문을 비우지 않는 낱말이다. 뒤의 줄이 묶음·반복 안에 있거나, cat·tee·git 이 다른 명령으로
# 바뀌었거나, 쓴 파일을 다른 명령이 읽고 있을 수 있다.
HEREDOC_UNSAFE_WORDS = {"if", "then", "else", "elif", "fi", "do", "done", "while", "until", "for", "case", "esac",
                        "select", "function", "coproc", "alias", "enable", "hash", "shopt", "mkfifo", "mknod"}
HEREDOC_UNSAFE_ASSIGNMENT = re.compile(r"^(PATH|BASH_ENV|ENV)=")
HEREDOC_OPS = ("<<<", "<<-", "<<", ">>", ">")
HEREDOC_OPEN = ("<<", "<<-")
HEREDOC_WRITE = (">", ">>")


def _heredoc_line_tokens(line):
    """여는 줄을 (종류, 글자) 목록으로 나눈다. 종류는 "op"(넘겨주기)·"word" 다. 따옴표 안의 공백은 단어를 나누지 않는다.

    허용하지 않는 글자, <<< 와 < 같은 다른 넘겨주기, 닫히지 않은 따옴표, 주석이 있으면 None 이다.
    """
    if any(char in HEREDOC_LINE_FORBIDDEN for char in line):
        return None
    tokens, index, size = [], 0, len(line)
    while index < size:
        char = line[index]
        if char in " \t":
            index += 1
            continue
        if char in "<>":
            op = next((op for op in HEREDOC_OPS if line.startswith(op, index)), None)
            if op is None or op == "<<<":
                return None
            tokens.append(("op", op))
            index += len(op)
            continue
        start = index
        while index < size and line[index] not in " \t<>":
            if line[index] in "'\"":
                close = line.find(line[index], index + 1)
                if close < 0:
                    return None
                index = close + 1
            else:
                index += 1
        word = line[start:index]
        if word.startswith("#"):
            return None
        tokens.append(("word", word))
    return tokens


def _heredoc_line_allowed(line):
    """여는 줄 전체가 본문을 비우는 형태 중 하나와 정확히 일치하는가.

    cat [> 또는 >> 파일] <<[-]끝 [> 또는 >> 파일], tee [-a] 파일 <<[-]끝, git commit [옵션] -F - <<[-]끝. 끝 표시는 따옴표가
    있어도 없어도 된다. 명령 이름과 -a·-F·- 는 따옴표 없는 글자 그대로여야 한다.
    """
    tokens = _heredoc_line_tokens(line.rstrip("\r"))
    if not tokens or [kind for kind, _ in tokens].count("op") > 3:
        return False
    if sum(1 for kind, text in tokens if kind == "op" and text in HEREDOC_OPEN) != 1:
        return False

    def heredoc_at(position):
        return (position + 1 < len(tokens) and tokens[position][0] == "op" and tokens[position][1] in HEREDOC_OPEN
                and tokens[position + 1][0] == "word")

    def write_at(position):
        return (position + 1 < len(tokens) and tokens[position][0] == "op" and tokens[position][1] in HEREDOC_WRITE
                and tokens[position + 1][0] == "word")

    first = tokens[0]
    if first == ("word", "cat"):
        position = 1
        if write_at(position):
            position += 2
        if not heredoc_at(position):
            return False
        position += 2
        if write_at(position):
            position += 2
        return position == len(tokens)
    if first == ("word", "tee"):
        position = 1
        if tokens[position:position + 1] == [("word", "-a")]:
            position += 1
        if position >= len(tokens) or tokens[position][0] != "word" or tokens[position][1].startswith("-"):
            return False
        return heredoc_at(position + 1) and position + 3 == len(tokens)
    if tokens[:2] == [("word", "git"), ("word", "commit")]:
        if len(tokens) < 6 or not heredoc_at(len(tokens) - 2):
            return False
        if tokens[-4:-2] != [("word", "-F"), ("word", "-")]:
            return False
        return all(kind == "word" and text.startswith("-") for kind, text in tokens[2:-4])
    return False


def _blank_heredocs(command):
    """본문을 실행하지 않는 형태의 Bash heredoc 본문과 끝 표시 줄만 같은 길이의 공백으로 바꾼다. 줄바꿈과 글자 위치는 그대로다.

    결정 기록 2026-12-16 「단위 6a 판정 불합격 2회 처리」에 따라 본문을 비우는 조건은 다음을 모두 만족할 때뿐이다.
    - 여는 줄 전체가 _heredoc_line_allowed 의 형태(cat·tee·git commit -F -)와 정확히 일치한다. 그 줄에는 파이프·&&·||·;·&·
      중괄호·괄호·$(·<(·>(·역슬래시·백틱이 없다.
    - heredoc 이 중괄호·괄호·명령 치환·여러 줄 따옴표 안에 있지 않다. 앞 줄에 묶음 글자({ } ( ) 백틱 역슬래시), 따옴표 안의
      $( ·백틱·역슬래시, 백그라운드 실행 &, 묶음·반복·별칭 낱말(HEREDOC_UNSAFE_WORDS), PATH 바꾸기가 나오면 그 뒤의 heredoc
      은 하나도 비우지 않는다.
    - 끝 표시 줄이 있고, 따옴표 없는 끝 표시이면 본문에 $( 나 백틱이 없다(터미널이 그 안의 명령을 실행한다).
    그 밖의 모든 heredoc 은 b96e54f 처럼 본문을 명령으로 읽는다. 판정이 모호하면 명령으로 읽는다.
    """
    chars, index, size = list(command), 0, len(command)
    quote, word, pending, line_start = None, [], [], 0

    def unsafe_word():
        text = "".join(word)
        word.clear()
        return text in HEREDOC_UNSAFE_WORDS or bool(HEREDOC_UNSAFE_ASSIGNMENT.match(text))

    while index < size:
        char = command[index]
        if quote:
            if char == quote:
                quote = None
            elif char == "\n" or (quote == '"' and (char in "\\`" or command.startswith("$(", index))):
                return "".join(chars)
            word.append(char)
            index += 1
            continue
        if char == "\n":
            if unsafe_word():
                return "".join(chars)
            allowed = len(pending) == 1 and _heredoc_line_allowed(command[line_start:index])
            index += 1
            for delimiter, strip_tabs, quoted in pending:
                end = _heredoc_end(command, index, delimiter, strip_tabs)
                if end is None:
                    return "".join(chars)
                body = command[index:end]
                if allowed and (quoted or ("$(" not in body and "`" not in body)):
                    for position in range(index, end):
                        if command[position] != "\n":
                            chars[position] = " "
                index = end
            pending, line_start = [], index
            continue
        if char in "{}()`\\":
            return "".join(chars)
        if char == "&":
            lone = not (command.startswith("&&", index) or command.startswith("&>", index)
                        or (index > 0 and command[index - 1] in "&<>"))
            if lone:
                return "".join(chars)
        if char.isspace() or char in SEPARATOR_CHARS:
            if unsafe_word():
                return "".join(chars)
            index += 1
            continue
        if char == "#" and not word:
            end = command.find("\n", index)
            index = size if end < 0 else end
            continue
        if char in "'\"":
            quote = char
            word.append(char)
            index += 1
            continue
        if command.startswith("<<<", index):
            if unsafe_word():
                return "".join(chars)
            index += 3
            continue
        if command.startswith("<<", index):
            if unsafe_word():
                return "".join(chars)
            index += 2
            strip_tabs = command.startswith("-", index)
            index += 1 if strip_tabs else 0
            delimiter, quoted, index = _heredoc_word(command, index)
            if not delimiter:
                return "".join(chars)
            pending.append((delimiter, strip_tabs, quoted))
            continue
        if char in "<>":
            if unsafe_word():
                return "".join(chars)
            index += 1
            continue
        word.append(char)
        index += 1
    return "".join(chars)


def _heredoc_end(command, start, delimiter, strip_tabs):
    """start 부터 끝 표시 줄까지(그 줄의 줄바꿈 포함) 의 끝 위치를 돌려준다. 끝 표시 줄이 없으면 None 이다."""
    index = start
    while index < len(command):
        newline = command.find("\n", index)
        line_end = len(command) if newline < 0 else newline
        line = command[index:line_end].rstrip("\r")
        if (line.lstrip("\t") if strip_tabs else line) == delimiter:
            return line_end if newline < 0 else newline + 1
        if newline < 0:
            return None
        index = newline + 1
    return None


def segments(command):
    """명령을 조각으로 나눈다. 따옴표 안의 ; 는 나누지 않고, 터미널 주석과 heredoc 본문은 읽지 않는다."""
    text = _blank_comments(_blank_heredocs(command)).replace("\r\n", "\n").replace("\n", " ; ")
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
    """refspec 이 덮어쓸 GitHub 쪽 이름을 적힌 그대로 돌려준다. 앞의 + 와 : 앞의 원본은 뗀다."""
    return spec.lstrip("+").rsplit(":", 1)[-1]


def _push_reason(args):
    return _push_check(args)[0]


def _is_colon_delete(spec):
    return spec.lstrip("+").startswith(":")


def _is_dry_run(spec):
    """시험 실행인가. 알아보지 못한 옵션이 있으면 그 옵션이 -n 을 값으로 가져갈 수 있어 시험 실행으로 보지 않는다."""
    return spec.dry_run and not spec.unknown_option


def _delete_targets(spec):
    """git push 가 GitHub 에서 지울 이름을 적힌 그대로 모은다. 삭제가 없으면 None 이다.

    --delete·-d 가 있으면 refspec 전부가, 없으면 :<이름> 형태의 refspec 이 지울 대상이다.
    """
    if spec.delete:
        return list(spec.refspecs)
    colon = [ref.lstrip("+")[1:] for ref in spec.refspecs if _is_colon_delete(ref)]
    return colon or None


def _plain_branch(name):
    """branch 이름을 글자 그대로 적었으면 그 이름을, 아니면 None 을 돌려준다. refs/heads/<이름> 은 <이름> 으로 읽는다.

    HEAD 와 heads/·tags/·refs/heads/ 가 아닌 refs/ 를 붙인 이름은 대상을 알 수 없다고 본다.
    """
    if name.startswith("refs/heads/"):
        name = name[len("refs/heads/"):]
    # . 과 .. 는 다른 ref 를 가리킬 수 있다(../heads/main). git 도 이런 이름의 ref 를 만들지 않는다.
    if (SHORT_BRANCH.match(name) and name != "HEAD" and not name.startswith(("refs/", "heads/", "tags/"))
            and not any(part in (".", "..") for part in name.split("/"))):
        return name
    return None


def _sent_refspecs(spec):
    """지우지 않고 올리는 refspec 이다."""
    if spec.delete:
        return []
    return [ref for ref in spec.refspecs if not _is_colon_delete(ref)]


def _push_sends(args):
    """push 가 GitHub 에 commit 을 올리는가. --dry-run 과 지우기만 하는 push 는 올리지 않는다."""
    spec = push_args.parse(args)
    if _is_dry_run(spec):
        return False
    return _delete_targets(spec) is None or bool(_sent_refspecs(spec))


def _push_check(args):
    """git push 의 인자를 본다. (거부할 이유, 통과시킨 lease push 의 (원격, 보낼 ref, 덮어쓸 branch, 확인할 항목) 목록) 이다.

    인자는 push_args.parse 로 git 과 같은 규칙으로 푼 표준 형태만 보고 판정한다.
    --no-verify 는 --dry-run 이어도 NO_VERIFY_REASON 이다. 그 밖에 --dry-run 은 아무것도 바꾸지 않아 통과한다.
    --mirror·--prune 과 대상을 알 수 없는 삭제는 UNKNOWN_TARGET_REASON, 보호 branch 의 삭제와 덮어쓰기는 HISTORY_REASON,
    태그는 TAG_REASON 이다.
    이름을 적은 다른 branch 의 삭제는 여기서 통과한다. 이름만 적은 삭제 대상은 delete_pushes 가 모으고, judge 가
    _delete_reason 으로 같은 이름 태그와 받아 온 branch 를 확인한다.
    강제 push 는 -f·--force·+ 없이 lease 만 쓰고 대상을 모두 branch 이름으로 적었을 때만 통과한다. 이때 lease 가 적용되는
    대상마다 확인할 항목을 돌려주고, judge 가 _lease_reason 으로 확인한다. 나머지 강제 push 는 FORCE_REASON 이다.
    고친 명령은 이 함수가 아니라 rewrite 가 만든다.
    """
    spec = push_args.parse(args)
    if spec.no_verify and not _HISTORY_VIEW[0]:
        return NO_VERIFY_REASON, []
    if _is_dry_run(spec):
        return None, []
    if spec.mirror or spec.prune:
        return UNKNOWN_TARGET_REASON, []  # --mirror·--prune 은 지워질 branch 를 명령에서 알 수 없다
    deletes = _delete_targets(spec)
    if deletes is not None and (not deletes or any(_plain_branch(name) is None for name in deletes)):
        return UNKNOWN_TARGET_REASON, []
    if deletes is not None and any(_plain_branch(name) in PROTECTED_BRANCHES for name in deletes):
        return HISTORY_REASON, []
    refspecs = _sent_refspecs(spec)
    if deletes is not None and not refspecs:
        return None, []
    lease = bool(spec.lease)
    # lease 를 돕는 --force-if-includes 는 혼자서는 덮어쓰지 않지만, 덮어쓰려는 뜻으로 본다.
    hard = spec.force or any(ref.startswith("+") for ref in refspecs)  # refspec 앞의 + 도 lease 검사를 끈다
    if not (lease or hard or spec.force_if_includes):
        return None, []
    written = [_push_target(ref) for ref in refspecs]
    names = [_plain_branch(target) for target in written]
    if any(name in PROTECTED_BRANCHES or target.startswith("heads/") for name, target in zip(names, written)):
        return HISTORY_REASON, []
    if spec.tags or spec.follow_tags or any(target.startswith(("refs/tags/", "tags/")) for target in written):
        return TAG_REASON, []
    if any(name is None and target.startswith("refs/") for name, target in zip(names, written)):
        return HISTORY_REASON, []  # 그 밖의 refs/ 는 종류를 알 수 없어 거부한다
    if lease and not hard and written and all(names):
        # 이름만 적은 대상은 같은 이름 태그와 받아 온 branch 를 확인한다. refs/heads/<이름> 은 태그를 건드리지 않아 확인하지
        # 않는다. 기댓값을 직접 적은 lease(<ref>:<commit>)는 받아 온 branch 를 확인한다.
        expect = any(value and ":" in value for value in spec.lease)
        # 이름을 적은 lease 는 그 branch 에만 적용된다. 다른 대상은 덮어쓰지 않는 일반 push 라 확인하지 않는다.
        # 이름을 글자 그대로 읽지 못하면 모든 대상에 적용되는 것으로 보고 모두 확인한다.
        every, leased = any(value is None for value in spec.lease), set()
        for value in spec.lease:
            if value:
                lease_name = _plain_branch(value.split(":", 1)[0])
                every = every or lease_name is None
                leased.add(lease_name)
        pushes = []
        for ref, target, name in zip(refspecs, written, names):
            if not every and name not in leased:
                continue
            checks = {"tag", "fetched"} if target == name else ({"fetched"} if expect else set())
            pushes.append((spec.remote, ref.lstrip("+").split(":", 1)[0], name, checks))
        return None, pushes
    return FORCE_REASON, []


def _ref_exists(top, ref):
    """PC 에 ref 가 있는가. git 이 있다·없다로 답하지 못하면 판단하지 못한 것으로 보고 예외를 낸다(거부로 바뀐다)."""
    code, _, err = gitcmd.git_try(top, "show-ref", "-q", "--verify", ref)
    if code not in (0, 1):
        raise RuntimeError(f"git show-ref {ref} 실패({code}): {err!r}")
    return code == 0


def _name_reason(top, remote, name, checks=frozenset({"tag", "fetched"})):
    """이름만 적은 삭제·덮어쓰기 대상의 이유다.

    git 은 GitHub 에 그 이름의 branch 가 없으면 같은 이름의 태그를 고른다. PC 에 같은 이름의 태그가 있으면 TAG_REASON,
    PC 가 받아 온 GitHub 의 branch 가 없으면 대상을 알 수 없어 UNKNOWN_TARGET_REASON 이다(최종 리뷰 지적 1).
    checks 에 든 확인만 한다. refs/heads/<이름> 형태의 대상은 태그를 건드리지 않아 부르는 쪽이 확인을 줄인다.
    """
    if "tag" in checks and _ref_exists(top, f"refs/tags/{name}"):
        return TAG_REASON
    if "fetched" in checks and (_plain_branch(remote) != remote
                                or not _ref_exists(top, f"refs/remotes/{remote}/{name}")):
        return UNKNOWN_TARGET_REASON
    return None


def _delete_reason(top, deletes):
    """이름만 적은 branch 삭제마다 _name_reason 으로 본다."""
    for remote, names in deletes:
        for name in names:
            reason = _name_reason(top, remote, name)
            if reason:
                return reason
    return None


def _lease_reason(top, pushes):
    """lease push 가 태그를 덮어쓰거나, 받아 오지 않은 대상이거나, 남의 commit 을 지우면 그 이유다. 명령 글자만으로는
    알 수 없어 git 에 묻는다."""
    me = gitcmd.git_try(top, "config", "user.email")[1].strip().lower()
    for remote, source, target, checks in pushes:
        reason = _name_reason(top, remote, target, checks)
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


# 코드 저장소 정보. save_work 를 불러오지 않고(불러오는 데만 0.2초가 넘는다) 같은 git 명령으로 읽는다. 한 번 실행하는 동안
# 코드 저장소는 바뀌지 않으므로 폴더마다 한 번만 묻는다. 판단하지 못한 예외는 기억하지 않는다.
@lru_cache(maxsize=None)
def _locate_text(start):
    """save_work.locate 와 같다. 폴더가 든 코드 저장소의 최상위 폴더 글자이고, 코드 저장소가 아니면 None 이다."""
    if not Path(start).is_dir():
        return None
    code, out, _ = gitcmd.git_try(start, "rev-parse", "--show-toplevel")
    top = out.strip()
    return str(Path(top).resolve()) if code == 0 and top else None


def _locate(where):
    top = _locate_text(str(where))
    return Path(top) if top else None


@lru_cache(maxsize=None)
def _origin_url_text(top):
    """save_work.origin_url 과 같다. 설정에 적힌 origin 주소 그대로다."""
    code, url, _ = gitcmd.git_try(top, "config", "--get", "remote.origin.url")
    return url.strip() if code == 0 and url.strip() else None


def _origin_url(top):
    return _origin_url_text(str(top))


def _is_kiwoomax(top):
    """shared_repo.is_kiwoomax 와 같다. origin 이 회사 GitHub(KiwoomAX) 코드 저장소인가."""
    url = _origin_url(top)
    found = shared_repo.ORIGIN.search(url) if url else None
    return bool(found) and found.group(1).casefold() == "kiwoomax"


@lru_cache(maxsize=None)
def _is_feature_text(top):
    return shared_repo.marker_tracked(top)


def _is_feature_repo(top):
    """save_work.is_feature_repo 와 같다. 표식 파일로 본다."""
    return _is_feature_text(str(top))


@lru_cache(maxsize=None)
def _push_blocked_text(top):
    if _is_feature_text(top):
        return False  # shared_repo.repo_kind 는 표식 파일이 있으면 기능 코드 저장소로 본다
    url = _origin_url_text(top)
    found = shared_repo.ORIGIN.search(url) if url else None
    shared = bool(found) and found.group(1).casefold() == "kiwoomax" and found.group(2).casefold().endswith("dashboard")
    return shared and shared_repo.supported(top)


def _push_blocked_here(top):
    """직접 git push 를 거부할 코드 저장소인가. 기능별 폴더 구조를 갖춘 공유 대시보드만 거부한다."""
    return _push_blocked_text(str(top))


def _saving_only(top):
    """기능 코드 저장소이거나 지원 구조 공유 대시보드인가. origin 이 회사 GitHub 밖이어도 해당한다."""
    return _is_feature_repo(top) or _push_blocked_here(top)


def _in_scope(top):
    """고쳐 실행하기와 기록 규칙을 적용할 코드 저장소인가. 기록 보호 읽기에서는 KiwoomAX 코드 저장소만이다."""
    return _is_kiwoomax(top) or (not _HISTORY_VIEW[0] and _saving_only(top))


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


def _has_escape(words):
    """조각에 역슬래시나 백틱이 있는가. 이 훅은 터미널이 역슬래시·백틱으로 바꿔 읽는 따옴표와 공백을 터미널과 똑같이 읽지 못해, 이 글자가 있으면
    옵션과 대상을 잘못 읽을 수 있다(재검토 지적 2026-12-16). 판정이 모호하면 위험한 쪽으로 읽는다(spec 「표기 통일」)."""
    return any("\\" in word or "`" in word for word in words)


def _escaped_check(words):
    """git push 나 gh pr merge·close 조각에 역슬래시·백틱이 있는가. 고친 명령을 만들지 않고 ESCAPE_REASON 으로 거부한다."""
    program = _program(words[0])
    if program == "git":
        index, _ = _git_subcommand(words)
        return words[index:index + 1] == ["push"] and _has_escape(words)
    if program == "gh":
        positional, _ = _gh_pr_parts(words)
        return positional[:2] in (["pr", "merge"], ["pr", "close"]) and _has_escape(words)
    return False


def _git_reason(words):
    """git 명령 한 조각을 본다. (저장 전용 레포에서 막을 이유, -C 로 준 폴더) 를 돌려준다. commit 은 이유가 없다."""
    index, workdir = _git_subcommand(words)
    if index >= len(words):
        return None, workdir
    if _escaped_check(words):
        return ESCAPE_REASON, workdir
    reason = _history_git_reason(words)
    if reason is None and not _HISTORY_VIEW[0] and words[index] == "push" and _push_sends(words[index + 1:]):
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
        return GH_WRITE_REASON if "--push" in words and not _HISTORY_VIEW[0] else None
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
    return GH_WRITE_REASON if parts[0] == "repos" and not is_issue and not _HISTORY_VIEW[0] else None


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
    return bool(found) and _plain_branch(found.group(1)) == found.group(1) and found.group(1) not in PROTECTED_BRANCHES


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
            for place, char in enumerate(word[1:], start=1):
                if char == "d":
                    # -d=false 처럼 = 로 값을 붙이면 gh 는 그 값으로 읽는다. false 로 읽는 값만 지우지 않는다.
                    if word[place + 1:place + 2] == "=" and word[place + 2:] in GH_FALSE_VALUES:
                        break
                    return True
                if char in GH_PR_SHORT_VALUE:
                    break
        index += 1
    return False


def _gh_anywhere(words):
    if _escaped_check(words):
        return ESCAPE_REASON  # branch 삭제 옵션을 폴더와 무관하게 거부하므로, 그 옵션을 읽지 못하는 명령도 폴더와 무관하게 거부한다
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
        if GRAPHQL_MERGE.search(" ".join(words)) and not _HISTORY_VIEW[0]:
            return MERGE_TARGET_REASON  # graphql 은 대상 레포를 알 수 없어 폴더와 무관하게 거부한다
        if GRAPHQL_REF_WRITE.search(text):
            return TAG_REASON if "refs/tags" in text and "refs/heads" not in text else HISTORY_REASON
        return None
    if method in WRITE_METHODS and COMPANY_REFS.match(target):
        return None if _branch_delete_api(method, target) else _ref_write_reason(target)
    return REPO_REASON if method == "DELETE" and COMPANY_REPO.fullmatch(target) else None


def anywhere_reason(command):
    """터미널의 현재 폴더와 무관하게 막을 이유를 돌려준다. git 을 부르지 않는다."""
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


def _located_at(command, cwd):
    """명령 조각마다 (segments 결과의 몇 번째 조각인가, 앞에 붙인 환경변수 지정, 낱말, 실행되는 폴더) 를 돌려준다."""
    here = Path(cwd)
    for position, words in enumerate(segments(command)):
        stripped = _strip_assignments(words)
        if not stripped:
            continue
        target = _cd_target(stripped)
        if target is not None:
            here = _resolve(here, target)
            continue
        yield position, words[:len(words) - len(stripped)], stripped, here


def _located(command, cwd):
    """명령 조각마다 (앞에 붙인 환경변수 지정, 낱말, 실행되는 폴더) 를 돌려준다. cd 로 바뀌는 폴더를 따라간다."""
    for _, prefix, words, here in _located_at(command, cwd):
        yield prefix, words, here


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
    """통과시킬 lease push 마다 (실행되는 폴더, (원격, 보낼 ref, 덮어쓸 branch, 확인할 항목) 목록) 을 돌려준다."""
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
        spec = push_args.parse(args)
        if _push_check(args)[0] or _is_dry_run(spec):
            continue  # 거부할 push 는 blocked_commands 가, dry-run 은 아무것도 지우지 않는다
        # refs/heads/<이름> 은 branch 만 지우고 태그를 건드리지 않아 git 에 묻지 않는다. 이름만 적은 대상만 모은다.
        deletes = [name for name in _delete_targets(spec) or [] if _plain_branch(name) == name]
        if deletes:
            found.append((_resolve(here, workdir) if workdir else here, [(spec.remote or "origin", deletes)]))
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


# 고쳐서 실행하기(spec 2026-12-15 「고쳐서 실행」). 고칠 글자의 위치를 찾지 못하면 고친 명령 대신 아래 안내를 돌려준다.
REWRITE_NOTE = "이 명령은 고쳐 실행하지 못했습니다. 아래처럼 고쳐 다시 실행해 주세요. "
FIX_GUIDES = {
    "force": ("강제 push 는 `git push --force-with-lease=refs/heads/<branch> origin <원본>:refs/heads/<branch>` 로 올립니다. "
              "PC 가 GitHub 의 그 branch 를 받아 오지 않았으면 `git push origin <원본>:refs/heads/<branch>` 로 올립니다."),
    "no-verify": "--no-verify 를 빼고 올립니다.",
    "delete": "지울 branch 는 `git push origin --delete refs/heads/<branch>` 처럼 refs/heads/ 를 붙여 적습니다.",
    "pr-delete": "검토 요청 명령에서 --delete-branch 와 -d 를 뺍니다.",
}
SUBSTITUTION = re.compile(r"\$\([^()]*\)|`[^`]*`")
FORCE_KEYS = ("--force", "--no-force", "--force-with-lease", "--no-force-with-lease")
INCLUDES_KEYS = ("--force-if-includes", "--no-force-if-includes")


def _spans(command):
    """segments 와 같은 규칙으로 명령을 조각과 단어로 나누고, 단어마다 (시작, 끝, 따옴표를 푼 글자) 를 기록한다.

    따옴표가 닫히지 않으면 None 이다. 부르는 쪽은 결과가 segments 와 글자 그대로 같을 때만 위치를 쓴다.
    터미널 주석과 heredoc 본문은 segments 와 같이 공백으로 바꿔 읽는다. 글자 위치는 바뀌지 않는다.
    """
    command = _blank_comments(_blank_heredocs(command))
    parts, current, index, size = [], [], 0, len(command)
    while index < size:
        char = command[index]
        if char in SEPARATOR_CHARS or char == "\n":
            if current:
                parts.append(current)
            current = []
            index += 1
            continue
        if char.isspace():
            index += 1
            continue
        start, value = index, []
        while index < size and not command[index].isspace() and command[index] not in SEPARATOR_CHARS:
            if command[index] in "'\"":
                close = command.find(command[index], index + 1)
                if close < 0:
                    return None
                value.append(command[index + 1:close])
                index = close + 1
            else:
                value.append(command[index])
                index += 1
        current.append((start, index, "".join(value)))
    if current:
        parts.append(current)
    return parts


def _fetched(top, remote, name):
    """PC 가 GitHub 의 그 branch 를 받아 왔는가. 원격 이름이 등록돼 있고 refs/remotes/<원격>/<이름> 이 있어야 한다."""
    if not remote or _plain_branch(remote) != remote:
        return False
    if gitcmd.git_try(top, "config", "--get", f"remote.{remote}.url")[0] != 0:
        return False
    return gitcmd.git_try(top, "rev-parse", "--verify", "--quiet", f"refs/remotes/{remote}/{name}")[0] == 0


def _rewrite_scope(where):
    """--no-verify·강제 push·삭제를 고칠 코드 저장소이면 그 최상위 폴더를, 아니면 None 을 돌려준다.

    지금 거부하는 범위와 같게 KiwoomAX 코드 저장소와 저장 전용 코드 저장소만 고친다.
    """
    try:
        top = _locate(where)
    except gitcmd.ToolMissing:
        return None
    if top is None or not _in_scope(top):
        return None
    return top


def _new_fix():
    # ops: 단어 위치 -> 바꿀 글자(None 이면 단어를 뺀다), inserts: 단어 위치 -> 그 앞에 넣을 단어들, kinds: 고친 종류,
    # unsure: 고칠 글자를 확정하지 못했다.
    return {"ops": {}, "inserts": {}, "kinds": [], "unsure": False}


def _drop_options(fix, spec, keys, words):
    """option_index 에 적힌 옵션을 뺀다. 붙여 쓴 짧은 옵션은 그 글자만 뺀다."""
    chars = {}
    for key in keys:
        for word, place in spec.option_index.get(key, []):
            if place is None:
                fix["ops"][word] = None
            else:
                chars.setdefault(word, set()).add(place)
    for word, places in chars.items():
        kept = "".join(char for place, char in enumerate(words[word]) if place not in places)
        fix["ops"][word] = None if kept == "-" else kept


def _push_fix(args, where):
    """git push 인자 목록을 고칠 내용이다. 고칠 것이 없으면 None 이다. 단어 위치는 args 기준이다."""
    spec = push_args.parse(args)
    if spec.unknown_option:
        return None
    dry = _is_dry_run(spec)
    deletes = None if dry else _delete_targets(spec)
    sends = [] if dry or spec.delete else [(i, ref) for i, ref in zip(spec.refspec_index, spec.refspecs)
                                           if not _is_colon_delete(ref)]
    expect = any(value and ":" in value for value in spec.lease)
    # -f·--force·값 없는 lease 는 모든 대상을 덮어쓰고, + 와 lease 값은 그 대상만 덮어쓴다. 덮어쓰지 않던 대상에 lease 를
    # 붙이면 원래 명령보다 덮어쓰는 범위가 넓어지므로 그대로 둔다(Task 3 리뷰 Important).
    every = spec.force or any(value is None for value in spec.lease)
    named = {value[len("refs/heads/"):] if value.startswith("refs/heads/") else value for value in spec.lease if value}

    def overwrites(ref):
        target = _push_target(ref)
        return every or ref.startswith("+") or target in named or _plain_branch(target) in named

    forced = not dry and not expect and (
        spec.force or any(ref.startswith("+") for _, ref in sends)
        or (bool(spec.lease) and any(overwrites(ref) and not _push_target(ref).startswith("refs/heads/")
                                     for _, ref in sends)))
    named_deletes = [name for name in deletes or [] if _plain_branch(name) == name]
    no_verify = spec.no_verify and not _HISTORY_VIEW[0]
    if not (no_verify or forced or named_deletes):
        return None
    top = _rewrite_scope(where)
    if top is None:
        return None
    fix = _new_fix()
    if no_verify:
        _drop_options(fix, spec, ("--no-verify",), args)
        fix["kinds"].append("no-verify")
    if deletes:
        places = spec.refspec_index if spec.delete else [i for i, ref in zip(spec.refspec_index, spec.refspecs)
                                                         if _is_colon_delete(ref)]
        for place, name in zip(places, deletes):
            if any(mark in name for mark in "$`"):
                fix["unsure"] = True
            elif name.startswith("refs/heads/"):
                continue
            elif _plain_branch(name) != name or name in PROTECTED_BRANCHES:
                return None  # 대상을 알 수 없거나 보호 branch 인 삭제는 거부로 남는다
            else:
                word = args[place]
                cut = len(word) - len(name)  # :<이름> 과 +:<이름> 의 앞 글자는 그대로 둔다
                fix["ops"][place] = word[:cut] + "refs/heads/" + name
        fix["kinds"].append("delete")
    if forced:
        fix["kinds"].append("force")
        if not sends:
            if deletes is None:
                fix["unsure"] = True  # 보낼 대상을 적지 않아 덮어쓸 branch 를 알 수 없다
        leases = []
        for place, ref in sends:
            if not overwrites(ref):
                continue
            target = _push_target(ref)
            name = _plain_branch(target)
            if any(mark in ref for mark in "$`"):
                fix["unsure"] = True
                continue
            if name is None or name in PROTECTED_BRANCHES:
                return None  # 보호 branch·태그·알 수 없는 대상은 거부로 남는다
            if target == name and _ref_exists(top, f"refs/tags/{name}"):
                return None  # 같은 이름 태그가 있으면 원래 명령은 태그를 올린다. branch 로 바꾸지 않는다
            source = ref.lstrip("+").split(":", 1)[0] if ":" in ref else ref.lstrip("+")
            if not source:
                return None
            new = f"{source}:refs/heads/{name}"
            if new != ref:
                fix["ops"][place] = new
            if _fetched(top, spec.remote, name):
                leases.append(name)
        _drop_options(fix, spec, FORCE_KEYS if leases else FORCE_KEYS + INCLUDES_KEYS, args)
        if leases and spec.remote_index is not None:
            # 원격 이름이 -- 뒤에 있으면 -- 앞에 넣는다. -- 뒤의 글자는 git 이 옵션으로 읽지 않는다.
            place = spec.remote_index
            if spec.separator_index is not None and spec.separator_index < place:
                place = spec.separator_index
            fix["inserts"][place] = [f"--force-with-lease=refs/heads/{name}" for name in leases]
    return fix


def _pr_fix(words):
    """gh pr merge·close 의 branch 삭제 옵션을 뺄 내용이다. 고칠 것이 없으면 None 이다."""
    if not _pr_deletes_branch(words):
        return None
    fix, index = _new_fix(), 1
    while index < len(words):
        word = words[index]
        if word in GH_PR_VALUE_OPTS:
            index += 2
            continue
        if word.startswith("--delete-branch="):
            value = word.split("=", 1)[1]
            if value not in GH_FALSE_VALUES | GH_TRUE_VALUES:
                return None  # gh 가 실행하지 않는 값이다. 옵션을 빼면 실행되지 않던 병합이 실행되므로 고치지 않는다
            if value in GH_TRUE_VALUES:
                fix["ops"][index] = None
        elif word == "--delete-branch":
            fix["ops"][index] = None
        elif word.startswith("-") and not word.startswith("--"):
            kept, removed, takes_next = "-", False, False
            for place, char in enumerate(word[1:], start=1):
                if char in GH_PR_SHORT_VALUE:
                    kept += word[place:]
                    takes_next = place == len(word) - 1  # 남은 글자가 없으면 다음 단어가 이 옵션의 값이다
                    break
                if char == "d" and word[place + 1:place + 2] == "=":
                    # -d=<값> 은 값까지가 이 옵션이다. false 로 읽는 값은 그대로 두고(spec: =false 는 그대로 둔다),
                    # true 로 읽는 값은 값까지 빼고, 그 밖의 값은 고치지 않는다.
                    value = word[place + 2:]
                    if value not in GH_FALSE_VALUES | GH_TRUE_VALUES:
                        return None
                    if value in GH_FALSE_VALUES:
                        kept += word[place:]
                    else:
                        removed = True
                    break
                if char == "d":
                    removed = True
                else:
                    kept += char
            if removed:
                fix["ops"][index] = None if kept == "-" else kept
            index += takes_next
        index += 1
    if not fix["ops"]:
        return None
    fix["kinds"].append("pr-delete")
    return fix


def _segment_fixes(command, cwd):
    """고칠 조각마다 (segments 의 몇 번째 조각인가, 고칠 내용) 을 돌려준다. 단어 위치는 그 조각의 단어 기준이다."""
    found = []
    for position, prefix, words, here in _located_at(command, cwd):
        program, fix, base = _program(words[0]), None, len(prefix)
        if _escaped_check(words):
            continue  # 단어를 믿을 수 없어 고치지 않는다. judge 가 ESCAPE_REASON 으로 거부한다
        if program == "git":
            index, workdir = _git_subcommand(words)
            if words[index:index + 1] == ["push"]:
                fix = _push_fix(words[index + 1:], _resolve(here, workdir) if workdir else here)
                base += index + 1
        elif program == "gh":
            fix = _pr_fix(words)
        if fix:
            fix["ops"] = {base + word: value for word, value in fix["ops"].items()}
            fix["inserts"] = {base + word: value for word, value in fix["inserts"].items()}
            found.append((position, fix))
    return found


def _fixed_words(spans, fix):
    """고친 뒤의 단어 목록이다."""
    words = []
    for place, (_, _, value) in enumerate(spans):
        words += fix["inserts"].get(place, [])
        if place not in fix["ops"]:
            words.append(value)
        elif fix["ops"][place] is not None:
            words.append(fix["ops"][place])
    return words


def _edits(command, spans, fix):
    """원래 명령 글자에서 바꿀 (시작, 끝, 새 글자) 목록이다. 따옴표가 든 단어의 글자를 바꿔야 하면 None 이다."""
    edits = []
    for place, value in fix["ops"].items():
        start, end, plain = spans[place]
        if value is None:
            # 단어와 뒤의 공백을 함께 뺀다. 마지막 단어면 단어만 뺀다.
            edits.append((start, spans[place + 1][0] if place + 1 < len(spans) else end, ""))
        elif command[start:end] != plain:
            return None
        else:
            edits.append((start, end, value))
    for place, values in fix["inserts"].items():
        edits.append((spans[place][0], spans[place][0], " ".join(values) + " "))
    return edits


def _apply(command, edits):
    # 뒤쪽부터 바꾼다. 같은 위치에서 시작하면 글자를 바꾸는 쪽을 먼저, 넣는 쪽을 나중에 적용한다.
    for start, end, value in sorted(edits, key=lambda edit: (edit[0], edit[1]), reverse=True):
        command = command[:start] + value + command[end:]
    return command


def _quote(word):
    return word if word and not re.search(r"[\s'\"$`;&|]", word) else "'" + word.replace("'", "''") + "'"


def rewrite(command, cwd):
    """주석을 지운 읽기와 지우지 않은 읽기로 고친 명령을 만든다. 두 결과가 같을 때만 그 결과를 돌려주고, 다르면
    (None, None) 이다. 그때 _rewritten 은 judge 의 거부 이유를 낸다. 고친 명령은 _rewrite_once 안에서 judge 로
    다시 판정하므로 두 읽기에서 모두 통과한 명령만 안내한다."""
    blanked, raw = _both_readings(_rewrite_once, command, cwd)
    return blanked if blanked == raw else (None, None)


def _rewrite_once(command, cwd):
    """spec 「고쳐서 실행」 표대로 고친 명령을 만든다. 주석은 _READ_COMMENTS 대로 읽는다.

    고칠 명령이면 (고친 명령 전체 글자, None), 고칠 수 없는 이은 명령·치환이 든 명령이면 (None, 고칠 방법을 적은 안내),
    고친 명령이 다시 판정에서 거부되면 (None, 그 거부 이유), 고칠 것이 없으면 (None, None) 이다. 고칠 때는 원래 명령
    글자에서 바꿀 단어의 글자만 바꾸고, 나머지 글자(따옴표, 앞에 붙인 환경 변수)는 그대로 둔다.
    """
    substituted = bool(SUBSTITUTION.search(command))
    # 치환은 터미널이 단어를 바꾼다. 단어를 그대로 읽으면 옵션을 잘못 읽으므로 하나의 알 수 없는 단어로 바꿔 읽는다.
    text = SUBSTITUTION.sub("$SUB", command) if substituted else command
    fixes = _segment_fixes(text, cwd)
    if not fixes:
        return None, None
    parts = segments(text)
    spans = None if substituted else _spans(text)
    if spans is not None and [[value for _, _, value in part] for part in spans] != parts:
        spans = None
    unsure = substituted or spans is None or any(fix["unsure"] for _, fix in fixes)
    if not unsure:
        edits = [_edits(text, spans[position], fix) for position, fix in fixes]
        if all(edit is not None for edit in edits):
            fixed = _apply(text, [edit for group in edits for edit in group])
            if not text[-1:].isspace():
                fixed = fixed.rstrip()  # 마지막 단어를 빼면 남는 공백이다
            by_position = dict(fixes)
            expected = [_fixed_words(part, by_position[position]) if position in by_position
                        else [value for _, _, value in part] for position, part in enumerate(spans)]
            if segments(fixed) == [words for words in expected if words]:
                reason = judge(fixed, cwd)
                if reason:
                    return None, reason
                if len(parts) == 1:
                    return fixed, None
                shown = []
                for position, fix in fixes:
                    start, end = spans[position][0][0], spans[position][-1][1]
                    group = [(s - start, e - start, v) for s, e, v in _edits(text, spans[position], fix)]
                    shown.append("`" + _apply(text[start:end], group).strip() + "`")
                return None, REWRITE_NOTE + " ".join(shown)
    if not substituted and spans is not None and not any(fix["unsure"] for _, fix in fixes):
        # 따옴표 때문에 글자 위치를 바꾸지 못했다. 고친 단어 목록으로 안내한다.
        shown = ["`" + " ".join(_quote(word) for word in _fixed_words(spans[position], fix)) + "`"
                 for position, fix in fixes]
        return None, REWRITE_NOTE + " ".join(shown)
    kinds = []
    for _, fix in fixes:
        kinds += [kind for kind in fix["kinds"] if kind not in kinds]
    return None, REWRITE_NOTE + " ".join(FIX_GUIDES[kind] for kind in kinds)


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
    url = _origin_url(top)
    return _repo_id(url) if url else None


def _merge_reason(where, value):
    """검토 요청 병합 하나를 판정한다. 대상이 작업 폴더 origin 과 다르면 owner 로, 같거나 없으면 폴더 종류로 본다."""
    try:
        top = _locate(where)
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
    try:
        top = _locate(where)
    except gitcmd.ToolMissing:
        top = None
    origin = _origin_id(top) if top else None
    return GRAPHQL_FILE_REASON if origin is None or origin[0] == "kiwoomax" else None


def _mark_session(payload):
    """터미널 명령마다 이 세션이 작업 중이라고 표시한다. 실패해도 판정에는 영향을 주지 않는다."""
    try:
        import session_mark

        session_mark.touch(payload.get("cwd") or os.getcwd(), payload.get("session_id"))
    except Exception:  # noqa: BLE001 — 표시는 보조 정보다
        pass


def judge(command, cwd):
    """명령을 판정해 거부 이유를, 통과시키면 None 을 돌려준다. 판단하지 못하면 예외를 낸다(main 이 거부로 바꾼다).

    주석을 지운 읽기와 지우지 않은 읽기 중 하나라도 거부하면 거부한다. 지운 읽기의 이유를 먼저 쓴다.
    """
    blanked, raw = _both_readings(_judge_once, command, cwd)
    return blanked or raw


def _judge_once(command, cwd):
    """judge 의 한 읽기다. 주석은 _READ_COMMENTS 대로 읽는다."""
    anywhere = anywhere_reason(command)
    if anywhere:
        return anywhere
    # 검토 요청 병합은 작업 폴더의 종류로 판정한다. 도구 코드 저장소에서는 통과한다(사용자 결정 2026-12-15).
    for where, value in ([] if _HISTORY_VIEW[0] else merge_targets(command, cwd)):
        reason = _merge_reason(where, value)
        if reason:
            return reason
    for where in graphql_file_folders(command, cwd):
        reason = _graphql_file_reason(where)
        if reason:
            return reason
    found = blocked_commands(command, cwd)
    leases = lease_pushes(command, cwd)
    deletes = delete_pushes(command, cwd)
    if not found and not leases and not deletes:
        return None
    for reason, where in found:
        try:
            top = _locate(where)
        except gitcmd.ToolMissing:
            return None  # git 이 없으면 막으려던 명령도 실행되지 않는다
        if top is None:
            continue  # 레포가 아닌 폴더에서는 git push 가 실행되지 않는다
        # 지원 구조가 아닌 대시보드의 일반 push 는 막지 않는다(사용자 결정 2026-10-21). 기록 삭제만 막는다.
        # 기록 삭제는 KiwoomAX 의 모든 레포에서 막는다(사용자 결정 2026-11-10).
        # 기능 레포의 직접 commit·push 는 막지 않고, 공유 대시보드의 직접 push 는 막는다(사용자 결정 2026-12-05).
        if _HISTORY_VIEW[0]:
            if _is_kiwoomax(top):
                return reason  # 기록 보호 훅은 KiwoomAX 코드 저장소에서 모든 이유로 거부한다
            continue
        if reason in (PUSH_REASON, REPO_REASON):
            if (_push_blocked_here(top) if reason == PUSH_REASON else _is_kiwoomax(top)):
                return reason
            continue
        if ((reason in (HISTORY_REASON, UNKNOWN_TARGET_REASON, NO_VERIFY_REASON, TAG_REASON, FORCE_REASON,
                        HOOKS_PATH_REASON, REF_API_REASON, ESCAPE_REASON)
                 and _is_kiwoomax(top))
                or _saving_only(top)):
            return reason
    # 이름을 적은 삭제와 lease push 는 lease 검사와 같은 범위(KiwoomAX 와 저장 전용 코드 저장소)에서 git 에 묻는다.
    for where, pushes, check in ([(w, p, _delete_reason) for w, p in deletes]
                                 + [(w, p, _lease_reason) for w, p in leases]):
        try:
            top = _locate(where)
        except gitcmd.ToolMissing:
            return None
        if top is None or not _in_scope(top):
            continue
        reason = check(top, pushes)
        if reason:
            return reason
    return None


# 고칠 방법 안내가 이 이유보다 쓸모 있다. 다른 이유(태그, 보호 branch 등)는 고쳐도 통과하지 않으므로 그 이유를 그대로 알린다.
FIXABLE_REASONS = {FORCE_REASON, NO_VERIFY_REASON, DELETE_BRANCH_REASON}


def _rewritten(command, cwd):
    """훅이 낼 거부 이유다. 통과시키면 None 이다.

    고친 명령이 있으면 그 명령을 적은 REWRITTEN_REASON, 고칠 방법 안내만 있으면 그 안내(원래 명령이 고칠 수 없는 이유로
    거부되면 그 이유), 고칠 것이 없으면 judge 의 판정이다. allow·ask 결정과 updatedInput 은 내지 않는다(Task 1 결론 방식 B:
    고친 명령은 클로드가 다시 실행해 사용자의 권한 설정을 그대로 거친다).
    """
    fixed, note = rewrite(command, cwd)
    if fixed:
        return REWRITTEN_REASON + fixed
    reason = judge(command, cwd)
    if note and (reason is None or reason in FIXABLE_REASONS):
        return note
    return reason


def decide(command, cwd):
    """이 가드가 낼 거부 이유다. 통과시키면 None 이다.

    기록 보호 읽기로 먼저 판정해 거부나 고쳐 실행이 나오면 None 이다. 그 명령은 기록 보호 훅이 판정한다. 그 밖에는
    git_guard.py 와 같은 판정이다.
    """
    _HISTORY_VIEW[0] = True
    try:
        if _rewritten(command, cwd):
            return None
    finally:
        _HISTORY_VIEW[0] = False
    return _rewritten(command, cwd)


# 이 글자가 없는 명령에는 git 과 gh 가 없다.
MAY_CONCERN = re.compile(r"git|gh", re.IGNORECASE)
# 이 글자가 없는 명령에는 판정할 조각(git push, core.hooksPath 를 바꾸는 git 명령, gh 명령)이 없다. 따옴표를 뺀 글자로 본다.
# 터미널은 pu""sh 를 push 로 읽는다.
JUDGED = re.compile(r"push|hookspath|gh", re.IGNORECASE)


def _load():
    """판정에 쓰는 모듈을 불러온다. 판정할 명령일 때만 불러와 다른 명령을 빨리 끝낸다."""
    global gitcmd, push_args, shared_repo
    import gitcmd
    import push_args
    import shared_repo


def main():
    try:
        payload = json.loads(_RAW.decode("utf-8") or "{}")
        command = (payload.get("tool_input") or {}).get("command") or ""
        if not MAY_CONCERN.search(command):
            return 0
        import transition

        if transition.kw_github_active():
            return 0  # 전환 기간: kw-github 의 git 가드가 판정한다
        _mark_session(payload)
        if not JUDGED.search(command.replace('"', "").replace("'", "")):
            return 0
        _load()
        reason = decide(command, payload.get("cwd") or os.getcwd())
        if reason:
            _deny(reason)
    except Exception as exc:  # noqa: BLE001 — 판단하지 못하면 통과시키지 않는다
        _deny(f"저장 흐름 가드가 판단하지 못해 거부했습니다: {exc.__class__.__name__}: {exc}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
