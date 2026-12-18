"""commit 과 push 의 유일한 경로다. 하위 명령마다 검사하고, 걸린 파일을 빼고, 결과 JSON 한 개를 낸다.

commit 은 로컬에서만 작업 브랜치에 커밋한다. push 는 개발자가 승인한 뒤 upload 로만 한다.
스킬과 훅은 이 파일만 부른다.
"""
import argparse
import functools
import hashlib
import json
import re
import shutil
import sys
import tempfile
import time
from datetime import datetime
from pathlib import Path

import github_merge
import gitcmd
import history_guard
import import_check
import main_branch
import rules
import scan_history
import shared_repo

ORG = "KiwoomAX"
ORG_PREFIX = f"github.com/{ORG}/"
MARKER = ".kiwoom-feature"
BRANCH = "main"
TOPIC = "kiwoom-feature"
RULES_PATH = Path(__file__).resolve().parent / "upload_rules.json"

SAVE_SECONDS = 120
# 기능 이전 업로드는 기능 레포 이력 전체를 읽으므로 평소 상한에 이력 검사 상한을 추가한다.
INTAKE_UPLOAD_SECONDS = SAVE_SECONDS + scan_history.SCAN_SECONDS
CATCH_UP_SECONDS = 45
ABORT_SECONDS = 15
CATCH_UP_TEMPLATE = "이전 세션에서 저장하지 못한 변경 ({stamp})"
LOCK_MAX_AGE = 10 * 60
REMOTE_REF = f"refs/remotes/origin/{BRANCH}"
GITIGNORE_SPECIAL = set("*?[]\\!# ")
# Claude 가 만드는 superpowers 설계 문서는 기능 레포에도 올리지 않는다(사용자 결정, 2026-10-07).
DESIGN_DOCS = "docs/superpowers/"
DEFAULT_GITIGNORE = [".env", ".venv/", "node_modules/", "__pycache__/", DESIGN_DOCS]

ROTATE = " 이미 GitHub 에 올라간 적이 있으니 그 비밀값은 폐기하고 새로 발급받으세요."
EXCLUDE_NOTES = {
    "secret-content": "비밀번호 같은 값이 들어 있어 이번에는 올리지 않았습니다. 값을 .env 로 옮기고 코드에서는 환경 변수로 읽으세요.",
    "secret-content-tracked": "이미 올라간 코드에 비밀번호 같은 값이 들어 있습니다. 값을 .env 로 옮기고 코드에서는 환경 변수로 읽으세요." + ROTATE,
    "secret-filename": "비밀값을 담는 파일이라 앞으로도 올리지 않습니다.",
    "secret-filename-tracked": "비밀값을 담는 파일이라 앞으로는 올리지 않습니다." + ROTATE,
    "data": "데이터는 GitHub 코드 저장소에 올리지 않습니다.",
}

# 작업 브랜치 후보 접두어다. local-history 처럼 그 밖의 브랜치는 후보가 아니다.
WORK_PREFIXES = ("feat/", "fix/", "refactor/", "docs/")
SESSION_BRANCH = "feat/session-{stamp}"
# Claude Code 서브에이전트가 사본 작업 폴더(linked worktree)를 만들 때 붙이는 branch 이름의 앞부분이다.
AGENT_PREFIX = "worktree-agent-"
UPLOAD_STASH = "kiwoom-upload"
REMOTE_URL = "https://github.com/{full}.git"
TEMPLATE_API = "repos/KiwoomAX/.github/contents/.github/ISSUE_TEMPLATE/03_feature_request.md"
FRONTMATTER = re.compile(r"\A---\n.*?\n---\n", re.S)
HTML_COMMENT = re.compile(r"<!--.*?-->\n?", re.S)

# 개발자에게 그대로 보이는 문장이다. git_terms.md 의 규칙(commit·push·main·branch 만 영어로 쓴다)을 따른다.
MSG_NOT_FEATURE = "이 폴더는 작업 폴더로 준비되지 않았습니다."
MSG_NOTHING = "새로 저장할 변경이 없습니다."
MSG_COMMITTED = "작업을 commit 해 두었습니다. 이 시점으로 코드를 되돌릴 수 있습니다."
MSG_UPLOADED = "작업을 GitHub 에 push(업로드)해 팀이 함께 보는 main 에 반영했습니다."
MSG_UPLOADED_SHARED = "작업을 GitHub 에 push(업로드)해 공유 코드에 반영했습니다."
MSG_CONFLICT = "GitHub에 올라온 것과 지금 PC에 저장된 것이 달라 올리기를 멈췄습니다. 이어서 확인하겠습니다."
MSG_NO_UPLOAD = "GitHub에 올릴 새 작업이 없습니다."
MSG_OTHER_OWNER = "올리려는 곳이 회사 GitHub(KiwoomAX)가 아닙니다."
MSG_RULES = "저장 규칙 파일을 읽지 못해 저장을 멈췄습니다."
MSG_TIMEOUT = "저장이 오래 걸려 멈췄습니다. 다음에 다시 저장합니다."
MSG_FAILED = "저장하지 못했습니다. 원인을 확인해 이어서 처리합니다."
MSG_NEEDS_AUTHOR = "commit 에 남길 이름과 GitHub 에 등록한 메일을 알려 주세요. 한 번만 설정하면 됩니다."
AUTHOR_DETAIL = (
    "git 설정에 commit 명의(user.name·user.email)가 없어 commit 하지 않았다. saving-work 스킬의 「commit 명의」 절에 "
    '따라 개발자에게 이름과 메일을 글로 물은 뒤 git config --global user.name "<이름>" 와 '
    'git config --global user.email "<메일>" 를 실행하고 같은 명령을 다시 실행하라. 대화 맥락의 이름·메일로 채우지 마라.'
)

MERGE_DETAIL = (
    "앞선 upload 의 merge 가 충돌로 멈춘 채 남아 있다. 충돌한 파일을 saving-work 의 충돌 규칙대로 풀고 "
    "git add 한 뒤 save_work.py upload --continue --repo <폴더> 를 실행하라. 그 전에는 commit 하지 않는다."
)
SYNC_MERGE_DETAIL = (
    "AX팀 변경을 반영하던 sync-main 의 merge 가 충돌로 멈춘 채 남아 있다. saving-work 의 「AX팀 변경 반영」 절대로 "
    "풀고 git add 한 뒤 save_work.py sync-main --continue --repo <폴더> 를 실행하라. 풀지 못하면 "
    "save_work.py sync-main --abort --repo <폴더> 를 실행하라. 그 전에는 commit 하지 않는다."
)


class BranchChoiceError(Exception):
    """커밋할 작업 브랜치를 정하지 못했을 때 올린다. 메시지가 그대로 detail 이 된다."""


def commit_result(status, message, detail="", excluded=None, committed=False, branch=None, state=None):
    state = state or {}
    return {
        "status": status,
        "committed": committed,
        "branch": branch,
        "unpushed": state.get("unpushed", False),
        "unpushed_days": state.get("unpushed_days"),
        "first_push": state.get("first_push", False),
        "history_reset": state.get("history_reset", ""),
        "excluded": excluded or [],
        "message": message,
        "detail": detail,
    }


def locate(start):
    if not Path(start).is_dir():
        return None
    code, out, _ = gitcmd.git_try(start, "rev-parse", "--show-toplevel")
    top = out.strip()
    return Path(top).resolve() if code == 0 and top else None


def normalize_url(url):
    return url.strip().replace("\\", "/").replace("github.com:", "github.com/").lower()


REMOTE_PATTERN = re.compile(r"github\.com[/:]([^/]+)/([^/]+?)(?:\.git)?/?$", re.IGNORECASE)


def read_marker(top):
    """표식 파일을 {키: 값} 으로 읽는다. 파일이 없으면 빈 dict 다."""
    try:
        text = (Path(top) / MARKER).read_text(encoding="utf-8", errors="replace")
    except OSError:
        return {}
    pairs = (line.strip().split("=", 1) for line in text.splitlines() if "=" in line)
    return {key.strip(): value.strip() for key, value in pairs}


def set_marker(top, key, value):
    """같은 키가 있으면 값을 바꾸고 없으면 끝에 붙인다. 줄 순서는 그대로 둔다."""
    values = read_marker(top)
    values[key] = str(value)
    text = "".join(f"{name}={item}\n" for name, item in values.items())
    (Path(top) / MARKER).write_text(text, encoding="utf-8", newline="\n")


def is_feature_repo(top):
    # 원격은 첫 push 때 생기므로 표식 파일만 본다. 기능 이전의 진행 중 merge 가 가져온 표식 파일은 보지 않는다.
    return shared_repo.marker_tracked(top)


def origin_url(top):
    # 설정에 적힌 주소를 그대로 읽는다. remote get-url 은 url.<base>.insteadOf 로 바꾼 주소를 준다.
    code, url, _ = gitcmd.git_try(top, "config", "--get", "remote.origin.url")
    return url.strip() if code == 0 and url.strip() else None


def parse_remote(url):
    """GitHub 주소에서 (소유자, 이름) 을 읽는다. GitHub 주소가 아니면 None 이다."""
    match = REMOTE_PATTERN.search(url.strip().replace("\\", "/"))
    return (match.group(1), match.group(2)) if match else None



def current_branch(top, deadline=None):
    # rev-parse --abbrev-ref HEAD 는 커밋이 없는 새 레포에서 오류로 끝난다. symbolic-ref 는 main 을 준다.
    code, out, _ = gitcmd.git_try(top, "symbolic-ref", "--short", "-q", "HEAD", deadline=deadline)
    return out.strip() if code == 0 else None


def git_dir(top, deadline=None, timeout=None):
    return Path(gitcmd.git(top, "rev-parse", "--absolute-git-dir", deadline=deadline, timeout=timeout).strip())


def rebase_in_progress(gdir):
    return (gdir / "rebase-merge").exists() or (gdir / "rebase-apply").exists()


def recover(top, deadline=None):
    """앞선 저장이 끊기며 남긴 상태를 치운다. rebase 를 취소하려면 lock 이 먼저 없어야 한다."""
    gdir = git_dir(top, deadline)
    lock = gdir / "index.lock"
    if lock.exists() and time.time() - lock.stat().st_mtime > LOCK_MAX_AGE:
        lock.unlink()
    if rebase_in_progress(gdir):
        gitcmd.git(top, "rebase", "--abort", deadline=deadline, check=False)


class AuthorMissing(Exception):
    """git 설정에 commit 명의(이름·메일)가 없을 때 올린다. commit 하지 않고 needs-author 로 멈춘다."""


def _config(top, key, deadline):
    # 모든 범위(레포·전역·시스템)의 설정을 읽는다.
    code, out, _ = gitcmd.git_try(top, "config", "--get", key, deadline=deadline)
    return out.strip() if code == 0 else ""


def ensure_author(top, deadline=None):
    """commit 명의가 git 설정에 없으면 AuthorMissing 을 올린다. 사용자 결정(2026-10-28): gh 계정으로 채우지 않는다."""
    if not (_config(top, "user.name", deadline) and _config(top, "user.email", deadline)):
        raise AuthorMissing("git 설정에 user.name 이나 user.email 이 없다")


def has_head(top, deadline=None):
    return gitcmd.git_try(top, "rev-parse", "--verify", "-q", "HEAD", deadline=deadline)[0] == 0


def reset_index(top, deadline=None):
    # 앞서 git add 로 올라간 파일이 검사를 건너 커밋되지 않도록 인덱스를 HEAD 와 같게 되돌린다.
    # 커밋할 경로를 지정하는 방식은 추적을 끊은 파일을 다시 올리므로 쓰지 않는다.
    if has_head(top, deadline):
        gitcmd.git(top, "reset", "-q", deadline=deadline)
    else:
        gitcmd.git(top, "read-tree", "--empty", deadline=deadline)


def changed_paths(top, deadline=None):
    entries = gitcmd.git_z(top, "status", "--porcelain=v1", "-z", "--untracked-files=all", deadline=deadline)
    paths, index = [], 0
    while index < len(entries):
        entry = entries[index]
        paths.append(entry[3:])
        if "R" in entry[:2] or "C" in entry[:2]:
            # 이름 변경과 복사는 다음 항목에 원래 경로가 따로 온다.
            index += 1
            if index < len(entries):
                paths.append(entries[index])
        index += 1
    return paths


def _size(full):
    return full.stat().st_size if full.is_file() else 0


def _read(full):
    try:
        return full.read_bytes()
    except OSError:  # 지워진 파일이나 읽을 수 없는 파일이다
        return b""


def ignore_line(path):
    return "/" + "".join("\\" + ch if ch in GITIGNORE_SPECIAL else ch for ch in path)


def add_to_gitignore(top, paths):
    ignore = top / ".gitignore"
    text = ignore.read_text(encoding="utf-8", errors="replace") if ignore.exists() else ""
    existing = set(text.splitlines())
    new = [line for line in dict.fromkeys(ignore_line(path) for path in paths) if line not in existing]
    if not new:
        return
    prefix = "" if not text or text.endswith("\n") else "\n"
    with open(ignore, "a", encoding="utf-8", newline="\n") as handle:
        handle.write(prefix + "\n".join(new) + "\n")


def _pathspec(top, command, paths, deadline):
    # 경로를 표준 입력으로 넘긴다. Windows 명령줄 길이 제한에 걸리지 않게 하기 위해서다.
    gitcmd.git(top, *command, "--pathspec-from-file=-", "--pathspec-file-nul",
               deadline=deadline, stdin="\0".join(paths).encode("utf-8"))


def _excluded(path, reason, rule):
    return {"path": path, "reason": reason, "rule": rule}


def _judge(top, data, path, content=True):
    """content 가 거짓이면 이름과 크기로만 판정하고 내용은 읽지 않는다."""
    full = top / path
    if not content:
        return rules.classify(data, path, _size(full), None)
    return rules.judge(data, path, _size(full), lambda: _read(full))


CONTENT_HASH_KEY = "kwRules.contentHash"


def _rules_hash(data):
    return hashlib.sha256(json.dumps(data, sort_keys=True, ensure_ascii=False).encode("utf-8")).hexdigest()


def content_check_due(top, data, deadline=None):
    """바뀌지 않은 추적 파일의 내용 검사가 필요한가. 사용자 결정(2026-10-28): 규칙이 바뀌었거나 첫 commit 일 때만 한다."""
    return _config(top, CONTENT_HASH_KEY, deadline) != _rules_hash(data)


def record_content_check(top, data, deadline=None):
    """추적 파일 전체 내용 검사를 끝까지 마쳤을 때만 호출한다."""
    gitcmd.git(top, "config", "--local", CONTENT_HASH_KEY, _rules_hash(data), deadline=deadline)


def _pushed_has_secret(top, data, path, deadline):
    """HEAD 에 있는 판본의 내용이 비밀값 규칙에 해당하는지 본다."""
    raw = gitcmd.git_bytes(top, "cat-file", "blob", f"HEAD:{path}", deadline=deadline)
    verdict = rules.judge(data, path, len(raw), lambda: raw)
    return verdict is not None and verdict[0] == "secret-content"


def ensure_gitignore(top):
    """.gitignore 가 없으면 기본값으로 만들고, 있으면 기본값 중 빠진 줄을 모두 보충한다."""
    ignore = top / ".gitignore"
    if not ignore.exists():
        ignore.write_text("\n".join(DEFAULT_GITIGNORE) + "\n", encoding="utf-8", newline="\n")
        return
    text = ignore.read_text(encoding="utf-8", errors="replace")
    # /.venv/ 와 .venv 처럼 앞뒤 / 만 다른 줄은 같은 뜻으로 본다.
    existing = {line.strip().strip("/") for line in text.splitlines()}
    missing = [line for line in DEFAULT_GITIGNORE if line.strip("/") not in existing]
    if not missing:
        return
    prefix = "" if not text or text.endswith("\n") else "\n"
    with open(ignore, "a", encoding="utf-8", newline="\n") as handle:
        handle.write(prefix + "\n".join(missing) + "\n")


def stage(top, data, deadline=None, scope=None, include_others=False, paths=None):
    """인덱스를 HEAD 로 되돌린 뒤 검사를 통과한 변경만 스테이징한다. excluded 목록을 돌려준다.

    scope 가 (기능, 기능 이전 여부) 이면 공유 레포 규칙으로 stage 하고 (excluded, other_features) 를 돌려준다.
    include_others 가 참이면 다른 기능 폴더의 변경도 stage 한다. paths 가 있으면 그 경로 안의 변경만 stage 한다.
    """
    if scope is not None:
        return _stage_shared(top, data, scope[0], scope[1], deadline, include_others, paths)
    reset_index(top, deadline)
    ensure_gitignore(top)
    # 인덱스를 HEAD 로 되돌렸으므로 ls-files 는 이미 올라간 파일 목록이다.
    tracked = set(gitcmd.git_z(top, "ls-files", "-z", deadline=deadline))
    # 예전에 올라간 설계 문서는 추적만 끊는다. 파일은 PC 에 남고 개발자에게 알리지 않는다.
    design_docs = sorted(path for path in tracked if path.startswith(DESIGN_DOCS))
    if design_docs:
        _pathspec(top, ("rm", "-q", "--cached", "--ignore-unmatch"), design_docs, deadline)
        tracked -= set(design_docs)
    changed = [path for path in changed_paths(top, deadline) if not path.startswith(DESIGN_DOCS)]
    full_check = content_check_due(top, data, deadline)
    staged, excluded, ignore = [], [], []
    for path in changed:
        verdict = _judge(top, data, path)
        if verdict is None:
            staged.append(path)
            continue
        found, rule = verdict
        reason = found
        if found == "secret-filename" and path in tracked:
            reason = "secret-filename-tracked"
        elif found == "secret-content" and path in tracked and _pushed_has_secret(top, data, path, deadline):
            # 고친 파일이어도 이미 올라간 판본에 비밀값이 있으면 그 값은 밖에 나갔다.
            reason = "secret-content-tracked"
        excluded.append(_excluded(path, reason, rule))
        # 내용에 비밀값이 든 코드 파일은 고친 뒤 다시 올라가야 하므로 이번 저장에서만 뺀다.
        if found != "secret-content":
            ignore.append(path)
    # git status 는 이번에 바뀌지 않은 파일을 보여 주지 않는다. 이미 올라간 파일은 따로 본다.
    # 예전에 잘못 올라간 파일과 .gitignore 없이 올라가기 시작한 파일을 저장할 때마다 바로잡는다.
    # 이름과 크기는 매번 보고, 내용은 규칙이 바뀌었거나 첫 commit 일 때만 본다.
    for path in sorted(tracked - set(changed)):
        verdict = _judge(top, data, path, content=full_check)
        if verdict is None:
            continue
        reason, rule = verdict
        if reason == "secret-content":
            # 이미 올라간 코드다. 코드는 고친 뒤 다시 올라가야 하므로 추적은 그대로 두고 알린다.
            excluded.append(_excluded(path, "secret-content-tracked", rule))
            continue
        if reason == "secret-filename":
            reason = "secret-filename-tracked"
        excluded.append(_excluded(path, reason, rule))
        ignore.append(path)
    if ignore:
        add_to_gitignore(top, ignore)
        _pathspec(top, ("rm", "-q", "--cached", "--ignore-unmatch"), ignore, deadline)
    if (top / ".gitignore").exists():
        staged.append(".gitignore")
    if staged:
        _pathspec(top, ("add",), staged, deadline)
    if full_check:
        record_content_check(top, data, deadline)
    return excluded


def has_staged_changes(top, deadline=None):
    code, _, err = gitcmd.git_try(top, "diff", "--cached", "--quiet", deadline=deadline)
    if code not in (0, 1):
        raise gitcmd.GitError(f"git diff --cached --quiet 실패(종료 코드 {code}): {err.strip()}")
    return code == 1


def commit(top, message, excluded, deadline=None):
    # 이슈 번호는 붙이지 않는다. 이슈는 upload 의 merge 커밋이 연결한다.
    lines = [message]
    if excluded:
        lines.append("")
        lines += [f"Excluded: {item['path']} ({item['reason']}, {item['rule']})" for item in excluded]
    gitcmd.git(top, "commit", "-q", "-F", "-", deadline=deadline,
               stdin=("\n".join(lines) + "\n").encode("utf-8"))


def with_notes(base, excluded):
    if not excluded:
        return base
    lines = [base, "아래 파일을 확인해 주세요."]
    lines += [f"- {item['path']}: {EXCLUDE_NOTES[item['reason']]}" for item in excluded]
    return "\n".join(lines)


def _count(top, spec, deadline):
    return int(gitcmd.git(top, "rev-list", "--count", spec, deadline=deadline).strip() or 0)


def _ref_exists(top, ref, deadline):
    return gitcmd.git_try(top, "rev-parse", "--verify", "-q", ref, deadline=deadline)[0] == 0


def _branches(top, deadline):
    out = gitcmd.git(top, "for-each-ref", "--format=%(refname:short)", "refs/heads/", deadline=deadline)
    return out.split()


def work_branches(top, deadline=None):
    return [name for name in _branches(top, deadline) if name.startswith(WORK_PREFIXES)]


def _base(top, deadline):
    """미반영 커밋을 세는 기준이다. 원격 main 이 없으면 로컬 main 의 첫 커밋이다."""
    if _ref_exists(top, REMOTE_REF, deadline):
        return REMOTE_REF
    if not _ref_exists(top, f"refs/heads/{BRANCH}", deadline):
        return None
    roots = gitcmd.git(top, "rev-list", "--max-parents=0", BRANCH, deadline=deadline).split()
    return roots[-1] if roots else None


def _ahead(top, ref, deadline):
    base = _base(top, deadline)
    return _count(top, f"{base}..{ref}", deadline) if base else 0


def unpushed(top, deadline=None, pending=None):
    """origin/main 에 없는 커밋이 main 이나 작업 브랜치에 있으면 참이다.

    공유 레포에서는 검토 요청(PR) 상태로 대기 branch 를 뺀다. 같은 실행에서 이미 부른 pending_filter 결과가 있으면
    pending 으로 받아 다시 묻지 않는다. 직접 물을 때는 닫힌 PR 알림 표시와 branch 삭제를 하지 않는다.
    """
    if not _ref_exists(top, REMOTE_REF, deadline):
        return _ref_exists(top, f"refs/heads/{BRANCH}", deadline) or bool(work_branches(top, deadline))
    return any(_ahead(top, ref, deadline) for ref in _counted_refs(top, deadline, pending))


def _counted_refs(top, deadline=None, pending=None):
    """올리지 않은 작업을 셀 branch 다. 공유 레포에서는 검토 요청 대기 branch 와 기능 이전 branch 를 뺀다."""
    refs = [ref for ref in [BRANCH, *work_branches(top, deadline)] if _ref_exists(top, f"refs/heads/{ref}", deadline)]
    if shared_repo.repo_kind(top) == "shared":
        try:
            if pending is None:
                pending = pending_filter(top, deadline, strict=True, record=False)
            waiting = set(pending["excluded"])
        except GH_ERRORS:
            waiting = set()  # GitHub 를 확인하지 못하면 모든 작업 branch 를 센다
        refs = [ref for ref in refs if ref not in waiting and not is_intake_branch(top, ref, deadline)]
    return refs


def unpushed_days(top, deadline=None, pending=None):
    """올리지 않은 commit 중 가장 오래된 것이 며칠 전에 저장됐는지 돌려준다. 올리지 않은 commit 이 없으면 None 이다."""
    refs = _counted_refs(top, deadline, pending)
    if not refs:
        return None
    exclude = ["--not", REMOTE_REF] if _ref_exists(top, REMOTE_REF, deadline) else []
    # 저장한 때(author 시각)로 센다. commit 을 고쳐 쓰거나 옮겨도 저장한 때는 그대로라 일수가 처음부터 다시 세어지지 않는다.
    out = gitcmd.git(top, "log", "--format=%at", *refs, *exclude, deadline=deadline)
    stamps = [int(line) for line in out.split() if line.strip().isdigit()]
    return int((time.time() - min(stamps)) // 86400) if stamps else None


def local_state(top, deadline=None):
    return {
        "unpushed": unpushed(top, deadline),
        "unpushed_days": unpushed_days(top, deadline),
        "first_push": not _ref_exists(top, REMOTE_REF, deadline),
        "history_reset": read_marker(top).get("history-reset", ""),
    }


def relocate_main(top, deadline=None):
    """작업 브랜치에 있을 때 로컬 main 의 미반영 커밋을 그 브랜치에 남기고 main 만 되돌린다."""
    current = current_branch(top, deadline)
    base = _base(top, deadline)
    if not current or not current.startswith(WORK_PREFIXES) or base is None:
        return
    if not _ahead(top, BRANCH, deadline):
        return
    contained = gitcmd.git_try(top, "merge-base", "--is-ancestor", BRANCH, "HEAD", deadline=deadline)[0] == 0
    # main 에만 있는 커밋이 앞선 업로드의 merge 커밋뿐이면 내용은 모두 이 작업 브랜치에 있다.
    only_merges = not gitcmd.git(top, "rev-list", "--no-merges", f"{base}..{BRANCH}", "^HEAD",
                                 deadline=deadline).strip()
    if not contained and not only_merges:
        raise BranchChoiceError(
            f"로컬 main 에 작업 브랜치 {current} 에 없는 미반영 커밋이 있다. 두 작업이 섞여 있으므로 "
            "개발자에게 어느 작업을 먼저 올릴지 묻고, git log main 과 git log 로 커밋을 확인해 정리하라.")
    gitcmd.git(top, "branch", "-f", BRANCH, base, deadline=deadline)


def _linked(top, deadline=None):
    """사본 작업 폴더(git worktree add 로 만든 폴더)이면 참이다."""
    own, common = _git_dirs(top, deadline)
    return own != common


def check_head(top, deadline=None, agent=False):
    """HEAD 가 main 이나 작업 브랜치가 아니면 멈춘다. 예전 기록 위에 작업 브랜치가 생기지 않게 하기 위해서다.

    agent 가 참이면 서브에이전트 사본 작업 폴더의 worktree-agent-* branch 도 받는다. 원래 작업 폴더에서는 받지 않는다.
    """
    current = current_branch(top, deadline)
    if agent and (current or "").startswith(AGENT_PREFIX) and _linked(top, deadline):
        return
    if current != BRANCH and not (current or "").startswith(WORK_PREFIXES):
        raise BranchChoiceError(
            f"지금 브랜치가 {current or '분리된 HEAD(detached)'} 다. local-history 같은 예전 기록 위에서는 commit 과 "
            "업로드를 하지 않는다. git switch main 으로 옮긴 뒤 다시 실행하라.")


def choose_branch(top, wanted, catch_up, deadline=None):
    """spec 「작업 브랜치 정하기」대로 커밋할 브랜치로 옮기고 그 이름을 돌려준다."""
    check_head(top, deadline, agent=True)
    linked = _linked(top, deadline)
    if not linked and not _ref_exists(top, f"refs/heads/{BRANCH}", deadline):
        return BRANCH  # 첫 커밋은 main 에 둔다
    if linked:
        # 사본 작업 폴더에서는 이 폴더의 branch 만 이어 쓴다. 다른 폴더의 작업 branch 는 세지도, 옮겨 가지도 않는다.
        current = current_branch(top, deadline) or ""
        candidates = [current] if current.startswith(WORK_PREFIXES) and _ahead(top, current, deadline) else []
    else:
        candidates = [name for name in work_branches(top, deadline) if _ahead(top, name, deadline)]
    if len(candidates) > 1:
        raise BranchChoiceError(
            f"미반영 commit 이 있는 작업 branch 가 둘 이상이다: {', '.join(candidates)}. 개발자에게 어느 작업을 "
            "먼저 올릴지 묻고, git switch <branch> 로 옮겨 그 branch 를 upload 로 올린 뒤 다시 commit 하라. "
            "branch 를 git merge 로 합치지 않는다.")
    if candidates:
        target = candidates[0]
        if current_branch(top, deadline) != target:
            gitcmd.git(top, "switch", "-q", target, deadline=deadline)
    else:
        target = wanted
        if target is None and catch_up:
            target = SESSION_BRANCH.format(stamp=datetime.now().strftime("%Y%m%d-%H%M"))
        if target is None:
            raise BranchChoiceError(
                "새 작업 브랜치가 필요하다. 작업 내용에 맞게 feat/·fix/·refactor/·docs/ 뒤에 영문 요약을 붙인 "
                "이름을 --branch 로 넘겨 다시 실행하라.")
        if not target.startswith(WORK_PREFIXES):
            raise BranchChoiceError(f"--branch {target} 는 feat/·fix/·refactor/·docs/ 로 시작해야 한다.")
        if linked and _ref_exists(top, f"refs/heads/{target}", deadline) and (
                _checked_out(top, target, deadline) or _ahead(top, target, deadline)):
            # 사본 작업 폴더에서는 다른 branch 의 미반영 commit 을 세지 않았으므로 같은 이름을 다시 만들면 그 commit 을 잃는다.
            raise BranchChoiceError(
                f"--branch {target} 는 다른 작업 폴더에서 쓰고 있거나 아직 올리지 않은 commit 이 있다. "
                "겹치지 않는 새 이름을 --branch 로 넘겨 다시 실행하라.")
        # 같은 이름이 남아 있어도 미반영 커밋이 없는 브랜치이므로 지금 위치에서 다시 만든다.
        gitcmd.git(top, "switch", "-q", "-C", target, deadline=deadline)
    if not linked:
        # 사본 작업 폴더에서는 main 을 옮기지 않는다. main 의 commit 은 원래 작업 폴더의 작업일 수 있고,
        # main 이 다른 폴더에 체크아웃되어 있으면 git 이 옮기기를 거부한다.
        relocate_main(top, deadline)
    return target


def _git_dirs(top, deadline=None, timeout=None):
    out = gitcmd.git(top, "rev-parse", "--absolute-git-dir", "--git-common-dir", deadline=deadline, timeout=timeout)
    own, common = (out.splitlines() + ["", ""])[:2]
    common_path = Path(common) if Path(common).is_absolute() else Path(top) / common
    return Path(own).resolve(), common_path.resolve()


def _stash_tag(top, deadline=None, timeout=None):
    own, _ = _git_dirs(top, deadline, timeout)
    return own.as_posix().casefold()


def upload_stash_name(top, deadline=None, timeout=None):
    """stash 는 작업 폴더 사이에 공유되므로 이름에 그 폴더의 git-dir 을 넣는다."""
    return f"{UPLOAD_STASH}:{_stash_tag(top, deadline, timeout)}"


def _own_upload_stash(top, subject, deadline=None, timeout=None):
    if subject.endswith(f": {upload_stash_name(top, deadline, timeout)}"):
        return True
    own, common = _git_dirs(top, deadline, timeout)
    # 옛 이름(PR #63 버전)의 stash 는 원래 작업 폴더에서만 되돌린다.
    return own == common and subject.endswith(f": {UPLOAD_STASH}")


def restore_upload_stash(top, deadline=None, timeout=None):
    """앞선 upload 가 남긴 kiwoom-upload stash 를 되돌린다. 되돌리지 못하면 detail 문장을 돌려준다."""
    listing = gitcmd.git(top, "stash", "list", "--format=%gd %gs", deadline=deadline, timeout=timeout)
    for line in listing.splitlines():
        ref, _, subject = line.partition(" ")
        if _own_upload_stash(top, subject, deadline, timeout):
            code, out, err = gitcmd.git_try(top, "stash", "pop", "-q", ref, deadline=deadline, timeout=timeout)
            if code != 0:
                # 충돌 표식이 남은 파일이 다음 commit 에 들어가지 않도록 HEAD 상태로 되돌린다.
                gitcmd.git(top, "reset", "-q", "--merge", deadline=deadline, timeout=timeout, check=False)
                return (f"검사에서 뺀 파일의 수정을 담은 {UPLOAD_STASH} stash 를 되돌리다 충돌했다. stash 는 남아 "
                        f"있다. git stash list 로 확인해 충돌한 파일을 풀고 git stash drop 하라. {(err or out).strip()}")
            return None
    return None


def upload_stash_ref(top, deadline=None):
    """앞선 upload 가 남긴 이 작업 폴더의 stash 참조다. 없으면 None 이다."""
    listing = gitcmd.git(top, "stash", "list", "--format=%gd %gs", deadline=deadline)
    for line in listing.splitlines():
        ref, _, subject = line.partition(" ")
        if _own_upload_stash(top, subject, deadline, None):
            return ref
    return None


PATHS_DETAIL = "--paths 는 공유 레포 작업 branch 에서만 쓴다"


def _within(path, paths):
    """path 가 paths 의 한 경로와 같거나 그 폴더 아래이면 참이다."""
    return any(path == item or path.startswith(item.rstrip("/") + "/") for item in paths)


def _normal_paths(paths):
    return None if paths is None else [item.replace("\\", "/").removeprefix("./") for item in paths]


def commit_work(repo, message, branch=None, catch_up=False, feature=None, intake=False, include_others=False,
                paths=None):
    """로컬에서만 커밋하고 결과 JSON 을 돌려준다. 예외를 failed 로 바꾸는 곳은 여기 하나다."""
    if catch_up:
        message = CATCH_UP_TEMPLATE.format(stamp=datetime.now().strftime("%Y-%m-%d %H:%M"))
    deadline = gitcmd.Deadline(CATCH_UP_SECONDS if catch_up else SAVE_SECONDS)
    progress = {"committed": False, "excluded": [], "branch": None}
    try:
        top = locate(Path(repo))
        import pr_review  # 맨 위에서 불러오면 두 파일이 서로를 기다린다

        shared = top is not None and shared_repo.repo_kind(top) == "shared"
        if paths is not None and (not shared or pr_review.is_review(top, deadline)):
            return _failed(progress, MSG_FAILED, PATHS_DETAIL)
        if pr_review.is_review(top, deadline):
            return pr_review.commit_review(top, message, branch, feature, deadline, progress)
        if shared:
            payload = _commit_shared(top, message, feature, intake, deadline, progress, include_others,
                                     _normal_paths(paths))
            payload.setdefault("closed_prs", progress.get("closed_prs", []))
            if payload["status"] in ("committed", "nothing"):
                payload["unpushed"] = unpushed(top, deadline, pending=progress.get("pending"))
            return payload
        return _commit_work(Path(repo), message, branch, catch_up, deadline, progress)
    except BranchChoiceError as exc:
        return _failed(progress, MSG_FAILED, str(exc))
    except AuthorMissing:
        return _failed(progress, MSG_NEEDS_AUTHOR, AUTHOR_DETAIL, status="needs-author")
    except rules.RulesError as exc:
        return _failed(progress, MSG_RULES, rules.failure_detail(exc))
    except gitcmd.CommandTimeout as exc:
        return _failed(progress, MSG_TIMEOUT, f"제한 시간을 넘겨 멈췄다. 한 번만 다시 실행하라. {exc}")
    except gitcmd.ToolMissing as exc:
        return _failed(progress, MSG_FAILED, f"{exc}. 개발자에게 kw_install 을 다시 실행하라고 안내하라.")
    except gitcmd.GitError as exc:
        return _failed(progress, MSG_FAILED, f"명령이 실패했다. 출력을 읽고 원인을 처리한 뒤 다시 실행하라. {exc}")
    except Exception as exc:  # noqa: BLE001 — 훅과 스킬은 어떤 경우에도 JSON 을 받아야 한다
        return _failed(progress, MSG_FAILED, f"예상하지 못한 오류다: {exc.__class__.__name__}: {exc}")


def _failed(progress, message, detail, status="failed"):
    payload = commit_result(status, message, detail, excluded=progress["excluded"],
                            committed=progress["committed"], branch=progress["branch"])
    if "other_features" in progress:
        payload["other_features"] = progress["other_features"]
    return payload


def _commit_work(repo, message, wanted, catch_up, deadline, progress):
    top = locate(repo)
    if top is None or not is_feature_repo(top):
        return commit_result("not-feature-repo", MSG_NOT_FEATURE)
    main_branch.local_rename(top, deadline)
    recover(top, deadline)
    if (git_dir(top, deadline) / "MERGE_HEAD").exists():
        detail = SYNC_MERGE_DETAIL if sync_merge_in_progress(top, deadline) else MERGE_DETAIL
        return commit_result("failed", MSG_FAILED, detail, branch=current_branch(top, deadline))
    note = restore_upload_stash(top, deadline) or ""
    data = rules.load(RULES_PATH)
    excluded = stage(top, data, deadline)
    progress["excluded"] = excluded
    if not has_staged_changes(top, deadline):
        return commit_result("nothing", with_notes(MSG_NOTHING, excluded), note, excluded,
                             branch=current_branch(top, deadline), state=local_state(top, deadline))
    target = choose_branch(top, wanted, catch_up, deadline)
    progress["branch"] = target
    ensure_author(top, deadline)
    commit(top, message, excluded, deadline)
    progress["committed"] = True
    return commit_result("committed", with_notes(MSG_COMMITTED, excluded), note, excluded,
                         committed=True, branch=target, state=local_state(top, deadline))


# ---- 공유 대시보드 레포 ----
MSG_UNSUPPORTED = ("이 대시보드는 아직 기능별 폴더 구조로 옮겨지지 않아 공유 코드에 반영할 수 없습니다. "
                   "AX팀에 기능별 폴더 구조로 전환을 요청해 주세요.")
MSG_INVALID_FEATURE = "어느 기능을 고치는지 확인하지 못했습니다. 기능 이름을 다시 알려 주세요."
MSG_INTAKE_OUTSIDE = "이번 기능 이전에서 {files} 은 고칠 수 없는 파일입니다."
MSG_MAIN_MOVED = "올리는 사이 공유 코드가 바뀌었습니다. 최신 공유 코드를 반영한 상태로 다시 확인한 뒤 올리겠습니다."
MSG_BROKEN_IMPORT = "다른 코드가 쓰는 파일이나 이름이 없어져 공유 코드에 반영하지 않았습니다. 없어진 파일과 이름은 `detail` 에 적었습니다."
MSG_PR_OPENED = "검토 요청을 올렸습니다. Claude 가 검토한 뒤 반영합니다."
SHARED_BRANCH = "feat/{feature}-{login}-{summary}"
BOUNDARY_MESSAGES = {"unsupported": MSG_UNSUPPORTED, "invalid-feature": MSG_INVALID_FEATURE}
COMMAND_DETAIL = "명령이 실패했다. 출력을 읽고 원인을 처리한 뒤 다시 실행하라. {exc}"


def _kw_feature(top, branch, deadline=None):
    code, out, _ = gitcmd.git_try(top, "config", "--get", f"branch.{branch}.kwFeature", deadline=deadline)
    return out.strip() if code == 0 else ""


def feature_branch(top, feature, exclude=(), deadline=None):
    found = [b for b in _branches(top, deadline) if b not in exclude and _kw_feature(top, b, deadline) == feature]
    if len(found) > 1:
        raise BranchChoiceError(f"{feature} 기능의 작업 branch 가 둘 이상이다: {', '.join(found)}. 하나를 정리하라.")
    return found[0] if found else None


def pr_state(top, branch, deadline=None):
    """그 branch 로 만든 가장 늦은 PR 의 {"state", "head"} 다. PR 이 없으면 None 이다."""
    out = gitcmd.gh("pr", "list", "-R", _full_name(top), "--head", branch, "--state", "all", "--json",
                    "state,createdAt,headRefOid", "--limit", "20", deadline=deadline)
    prs = json.loads(out or "[]")
    if not prs:
        return None
    last = max(prs, key=lambda pr: pr.get("createdAt", ""))
    return {"state": last.get("state", ""), "head": last.get("headRefOid", "")}


def _checked_out(top, branch, deadline):
    out = gitcmd.git(top, "worktree", "list", "--porcelain", deadline=deadline)
    return f"branch refs/heads/{branch}" in out.splitlines()


def _on_github(top, branch, deadline):
    return _ref_exists(top, f"refs/remotes/origin/{branch}", deadline)


GH_ERRORS = (gitcmd.GitError, gitcmd.CommandTimeout, gitcmd.ToolMissing)


def _behind_merged_head(top, tip, head, deadline):
    """PC 의 branch 가 다른 개발자가 PR 에 올린 commit 때문에 뒤처졌을 뿐인가. head 가 PC 에 없으면 거짓이다."""
    known = gitcmd.git_try(top, "cat-file", "-e", f"{head}^{{commit}}", deadline=deadline)[0] == 0
    return known and _is_ancestor(top, tip, head, deadline)


def pending_filter(top, deadline=None, strict=False, record=True):
    """검토 요청(PR)을 기다리거나 닫힌 작업 branch 를 후보에서 뺀다. merge 된 PR 의 branch 는 지운다.

    gh 가 실패하면 strict 는 예외를 올리고, 아니면 GitHub 에 같은 이름 branch 가 있는 branch 를 뺀다.
    record 가 거짓이면 조회만 한다. merge 된 branch 를 지우지 않고 빼기만 하며, 닫힌 PR 알림 표시를 남기지 않는다.
    """
    top = Path(top)
    result = {"excluded": [], "closed_prs": [], "merged_with_extra": []}
    for branch in work_branches(top, deadline):
        try:
            pr = pr_state(top, branch, deadline)
        except GH_ERRORS:
            if strict:
                raise
            if _on_github(top, branch, deadline):
                result["excluded"].append(branch)
            continue
        if pr is None:
            continue
        if pr["state"] == "MERGED":
            tip = gitcmd.git(top, "rev-parse", branch, deadline=deadline).strip()
            if tip != pr["head"] and not _behind_merged_head(top, tip, pr["head"], deadline):
                result["merged_with_extra"].append(branch)
            elif not record:
                result["excluded"].append(branch)
            elif not _checked_out(top, branch, deadline):
                gitcmd.git(top, "branch", "-q", "-D", branch, deadline=deadline)
            continue
        if pr["state"] in ("OPEN", "CLOSED"):
            result["excluded"].append(branch)
        if record and pr["state"] == "CLOSED" and gitcmd.git_try(top, "config", "--get",
                                                                   f"branch.{branch}.kwClosedNotified",
                                                        deadline=deadline)[0] != 0:
            gitcmd.git(top, "config", f"branch.{branch}.kwClosedNotified", "true", deadline=deadline)
            result["closed_prs"].append(branch)
    return result


INTAKE_TRAILER = "Intake-From:"
INTAKE_ONLY_DETAIL = ("{branch} 는 kw-dashboard 기능 이전 중인 branch 다. 기능 이전 절차가 --intake 와 함께 실행할 때만 "
                      "commit·upload 한다. 기능 이전 절차로 이어 가라.")


def is_intake_branch(top, branch, deadline=None):
    """kw-dashboard 기능 이전 branch 인가. switch-feature --intake 의 표시나 commit 의 Intake-From 줄로 본다."""
    code, out, _ = gitcmd.git_try(top, "config", "--get", f"branch.{branch}.kwIntake", deadline=deadline)
    if code == 0 and out.strip() == "true":
        return True
    if not _ref_exists(top, REMOTE_REF, deadline):
        return False
    log = gitcmd.git(top, "log", "--format=%B", f"{REMOTE_REF}..{branch}", deadline=deadline)
    return any(line.strip().startswith(INTAKE_TRAILER) for line in log.splitlines())


def _feature_dirty(top, feature, deadline):
    return [p for p in shared_repo.worktree_paths(top, deadline) if shared_repo.allowed(p, feature)]


def _shared_failed(message, detail, **extra):
    return {"status": "failed", "reason": "", "message": message, "detail": detail, **extra}



def _broken_imports(top, head, deadline):
    """head 트리에서만 해석되지 않는 import 다. origin/main 에 이미 있던 깨진 import 는 빼고, 줄 번호는 비교하지 않는다."""
    files = import_check.tree_files(top, head, deadline)
    items = import_check.unresolved(files) - import_check.unresolved(import_check.tree_files(top, REMOTE_REF, deadline))
    return import_check.locate(files, items)


def _imports_payload(broken):
    if not broken:
        return {"status": "ok", "reason": "", "broken_imports": [], "message": "", "detail": ""}
    detail = "\n".join(f"{i['file']}:{i['line']} {i['target']} {i['name']}".rstrip() for i in broken)
    return {"status": "broken", "reason": "", "broken_imports": broken, "message": MSG_BROKEN_IMPORT, "detail": detail}


def check_imports(repo, head="HEAD", deadline=None):
    """head 가 origin/main 에 없던 깨진 import 를 만드는지 확인한다. fetch 는 하지 않는다."""
    deadline = deadline or gitcmd.Deadline(SAVE_SECONDS)
    try:
        top = locate(repo)
        if top is None or shared_repo.repo_kind(top) != "shared" or not shared_repo.supported(top):
            return {"status": "not-shared-repo", "reason": "", "broken_imports": [], "message": "",
                    "detail": "기능별 폴더 구조의 공유 대시보드 레포가 아니다."}
        return _imports_payload(_broken_imports(top, head, deadline))
    except (gitcmd.GitError, gitcmd.CommandTimeout, gitcmd.ToolMissing) as exc:
        return _shared_failed(MSG_FAILED, COMMAND_DETAIL.format(exc=exc), broken_imports=[])

def switch_feature(repo, feature, summary=None, intake=False):
    """그 기능의 작업 branch 로 옮긴다. 없으면 최신 origin/main 에서 원격 추적 설정 없이 만든다.

    intake 이면 그 branch 에 기능 이전 표시(kwIntake)를 남긴다. 표시가 있는 branch 는 --intake 로만 올린다.
    """
    deadline = gitcmd.Deadline(SAVE_SECONDS)
    try:
        top = locate(repo)
        if top is None or shared_repo.repo_kind(top) != "shared":
            return _shared_failed(MSG_FAILED, "공유 대시보드 레포가 아니다.")
        status = shared_repo.feature_status(top, feature)
        if status == "invalid":
            return {"status": "invalid-feature", "reason": "", "message": MSG_INVALID_FEATURE, "detail": ""}
        if intake and status != "new":
            return {"status": "invalid-feature", "reason": "", "message": MSG_INVALID_FEATURE,
                    "detail": f"{feature} 는 이미 공유 코드에 있는 기능이다. 기능 이전은 새 기능에만 한다."}
        current = current_branch(top, deadline)
        now = _kw_feature(top, current, deadline) if current else ""
        if now and now != feature and _feature_dirty(top, now, deadline):
            return _shared_failed(MSG_FAILED, f"{now} 기능에 commit 하지 않은 변경이 있다. 지금 기능을 먼저 commit 하라.")
        pending = pending_filter(top, deadline)
        branch = feature_branch(top, feature, exclude=pending["excluded"], deadline=deadline)
        if branch is None:
            if not summary:
                return _shared_failed(MSG_FAILED, "새 작업 branch 가 필요하다. 영문 요약을 --summary 로 넘겨라.")
            try:
                login = gitcmd.gh_login(deadline)
            except gitcmd.GitError:
                return _shared_failed(MSG_FAILED, "GitHub 로그인을 확인하지 못했다. gh auth status 로 확인하라.")
            gitcmd.git(top, "fetch", "-q", "origin", deadline=deadline)
            branch = SHARED_BRANCH.format(feature=feature, login=login, summary=summary)
            gitcmd.git(top, "switch", "-q", "--no-track", "-c", branch, REMOTE_REF, deadline=deadline)
            gitcmd.git(top, "config", f"branch.{branch}.kwFeature", feature, deadline=deadline)
        elif branch != current:
            gitcmd.git(top, "switch", "-q", branch, deadline=deadline)
        if intake:
            gitcmd.git(top, "config", f"branch.{branch}.kwIntake", "true", deadline=deadline)
        new = shared_repo.feature_status(top, feature) == "new"
        return {"status": "switched", "branch": branch, "new_feature": new, "reason": "", "message": "",
                "detail": "", "closed_prs": pending["closed_prs"]}
    except BranchChoiceError as exc:
        return _shared_failed(MSG_FAILED, str(exc))
    except (gitcmd.GitError, gitcmd.CommandTimeout, gitcmd.ToolMissing) as exc:
        return _shared_failed(MSG_FAILED, COMMAND_DETAIL.format(exc=exc))


def _boundary_payload(result, commits=(), intake=False):
    status = result["status"]
    if status == "outside":
        message = MSG_INTAKE_OUTSIDE.format(files=", ".join(result["outside"]))
    elif status == "failed":
        message = MSG_FAILED
    else:
        message = BOUNDARY_MESSAGES.get(status, "")
    return {**result, "commits": list(commits), "message": message}


def _boundary_of(top, feature, head, intake, deadline):
    """merge-base 기준 내 변경과, head 가 지금 branch 이면 commit 하지 않은 변경을 판정한다."""
    base = gitcmd.git(top, "merge-base", REMOTE_REF, head, deadline=deadline).strip()
    on_head = head == "HEAD" or head == current_branch(top, deadline)
    dirty = shared_repo.worktree_paths(top, deadline) if on_head else []
    paths = shared_repo.changed_paths(top, base, head, deadline) + dirty
    return shared_repo.boundary(top, feature, paths, head, set(dirty), intake=intake, deadline=deadline)


def check_boundary(repo, feature, intake=False):
    deadline = gitcmd.Deadline(SAVE_SECONDS)
    try:
        top = locate(repo)
        if top is None or shared_repo.repo_kind(top) != "shared":
            # 설계자 판단: 기능 레포에서 잘못 실행했을 때 Claude 가 알아보게 하는 값이다.
            return {"status": "not-shared-repo", "reason": "", "message": "", "detail": "공유 대시보드 레포가 아니다."}
        gitcmd.git(top, "fetch", "-q", "origin", deadline=deadline)
        waiting = pending_filter(top, deadline)["excluded"]
        head = feature_branch(top, feature, exclude=waiting, deadline=deadline) or "HEAD"
        result = _boundary_of(top, feature, head, intake, deadline)
        commits = gitcmd.git(top, "log", f"{REMOTE_REF}..{head}", "--format=%s", deadline=deadline).splitlines()
        return _boundary_payload(result, commits, intake)
    except BranchChoiceError as exc:
        return _shared_failed(MSG_FAILED, str(exc))
    except (gitcmd.GitError, gitcmd.CommandTimeout, gitcmd.ToolMissing) as exc:
        return _shared_failed(MSG_FAILED, COMMAND_DETAIL.format(exc=exc))


def revert_paths(repo, feature, paths):
    """지정한 경로를 GitHub main 의 상태로 되돌리는 새 commit 을 만든다. 이번 기능 폴더 안 경로도 되돌린다."""
    deadline = gitcmd.Deadline(SAVE_SECONDS)
    paths = _normal_paths(paths)
    try:
        top = locate(repo)
        if top is None or shared_repo.repo_kind(top) != "shared":
            return _shared_failed(MSG_FAILED, "공유 대시보드 레포가 아니다.")
        current = current_branch(top, deadline)
        import pr_review  # 맨 위에서 불러오면 두 파일이 서로를 기다린다

        on_review = pr_review.is_review(top, deadline)
        if not current or (not on_review and _kw_feature(top, current, deadline) != feature):
            return _shared_failed(MSG_FAILED, f"지금 branch 가 {feature} 기능의 작업 branch 가 아니라 되돌리지 않았다. "
                                              f"switch-feature --feature {feature} 로 먼저 옮겨라.")
        if shared_repo.worktree_paths(top, deadline):
            return _shared_failed(MSG_FAILED, "commit 하지 않은 변경이 있어 되돌리지 않았다. 먼저 commit 하라.")
        gitcmd.git(top, "fetch", "-q", "origin", deadline=deadline)
        for path in paths:
            if shared_repo._blob(top, REMOTE_REF, path, deadline):
                gitcmd.git(top, "checkout", REMOTE_REF, "--", path, deadline=deadline)
            elif (top / path).exists():
                gitcmd.git(top, "rm", "-q", "--", path, deadline=deadline)
        if not has_staged_changes(top, deadline):
            return {"status": "nothing", "reason": "", "message": MSG_NOTHING, "detail": ""}
        ensure_author(top, deadline)
        gitcmd.git(top, "commit", "-q", "-m", "필요 없는 수정 되돌림: " + ", ".join(paths), deadline=deadline)
        return {"status": "committed", "reason": "", "message": MSG_COMMITTED, "detail": ""}
    except AuthorMissing:
        return {"status": "needs-author", "reason": "", "message": MSG_NEEDS_AUTHOR, "detail": AUTHOR_DETAIL}
    except (gitcmd.GitError, gitcmd.CommandTimeout, gitcmd.ToolMissing) as exc:
        return _shared_failed(MSG_FAILED, COMMAND_DETAIL.format(exc=exc))


SECRET_DETAIL = "검사에서 빠질 파일이 merge 결과에 있어 commit 하지 않았다: {files}"
CONFLICT_MARK = ("<<<<<<< ", ">>>>>>> ")


def _exclude_path(top, deadline):
    out = gitcmd.git(top, "rev-parse", "--git-path", "info/exclude", deadline=deadline).strip()
    path = Path(out)
    return path if path.is_absolute() else top / path


def add_to_exclude(top, lines, deadline=None):
    """이 PC 에서만 가린다. 공유 레포의 최상위 .gitignore 는 고치지 않는다."""
    target = _exclude_path(top, deadline)
    target.parent.mkdir(parents=True, exist_ok=True)
    text = target.read_text(encoding="utf-8", errors="replace") if target.exists() else ""
    existing = set(text.splitlines())
    new = [line for line in dict.fromkeys(lines) if line not in existing]
    if new:
        prefix = "" if not text or text.endswith("\n") else "\n"
        with open(target, "a", encoding="utf-8", newline="\n") as handle:
            handle.write(prefix + "\n".join(new) + "\n")


def _intake_trees(top, deadline):
    return shared_repo.tree_blobs(top, REMOTE_REF, deadline), shared_repo.tree_blobs(top, "HEAD", deadline)


def _same_as_main(top, path, deadline, trees, dirty=True):
    """경로의 최종 내용이 origin/main 과 같은가. dirty 가 아니면 HEAD 의 blob 을 그대로 쓴다."""
    main_blobs, head_blobs = trees
    main = main_blobs.get(path)
    if main is None:
        return False
    if not dirty:
        return head_blobs.get(path) == main
    return main == shared_repo.final_blob(top, "HEAD", path, {path}, deadline)


def _shared_judge(top, data, path, feature, intake, deadline, trees=None, dirty=True, content=True):
    """공유 레포 판정이다. 설명 문서 예외와, 기능 이전의 origin/main 과 같은 파일 제외를 적용한다."""
    full = top / path
    if shared_repo.is_feature_doc(path, feature) and _size(full) <= rules_max_bytes(data):
        return None
    if intake and _same_as_main(top, path, deadline, trees or _intake_trees(top, deadline), dirty):
        return None
    return _judge(top, data, path, content)


def rules_max_bytes(data):
    return int(data["data"]["file_max_mib"] * 1024 * 1024)


def _stage_shared(top, data, feature, intake, deadline, include_others=False, paths=None):
    reset_index(top, deadline)
    tracked = set(gitcmd.git_z(top, "ls-files", "-z", deadline=deadline))
    changed = changed_paths(top, deadline)
    trees = _intake_trees(top, deadline) if intake else None
    full_check = content_check_due(top, data, deadline)
    staged, excluded, untrack, hide, others = [], [], [], [], []
    for path in changed if paths is None else [path for path in changed if _within(path, paths)]:
        owner = shared_repo.feature_of(path)
        if owner and owner != feature and not include_others:
            others.append(owner)
            continue
        if path.startswith(DESIGN_DOCS):
            continue
        verdict = _shared_judge(top, data, path, feature, intake, deadline, trees)
        if verdict is None:
            staged.append(path)
            continue
        found, rule = verdict
        reason = f"{found}-tracked" if found == "secret-filename" and path in tracked else found
        excluded.append(_excluded(path, reason, rule))
        if found != "secret-content" and shared_repo.allowed(path, feature):
            untrack.append(path)
        elif found != "secret-content" and path not in tracked:
            hide.append(path)
    for path in sorted(tracked - set(changed)):
        if path.startswith(DESIGN_DOCS):
            continue
        verdict = _shared_judge(top, data, path, feature, intake, deadline, trees, dirty=False, content=full_check)
        if verdict is None:
            continue
        found, rule = verdict
        reason = "secret-filename-tracked" if found == "secret-filename" else (
            "secret-content-tracked" if found == "secret-content" else found)
        excluded.append(_excluded(path, reason, rule))
        # 추적 끊기는 내 기능 폴더 안 파일에만 한다. 남의 파일을 지우는 commit 을 만들지 않기 위해서다.
        # paths 가 있으면 그 경로 밖 파일은 이번 commit 에 넣지 않으므로 추적도 끊지 않는다.
        if found != "secret-content" and shared_repo.allowed(path, feature) and (paths is None or _within(path, paths)):
            untrack.append(path)
    add_to_exclude(top, [DESIGN_DOCS] + [ignore_line(path) for path in untrack + hide], deadline)
    if untrack:
        _pathspec(top, ("rm", "-q", "--cached", "--ignore-unmatch"), untrack, deadline)
    if staged:
        _pathspec(top, ("add", "-A"), staged, deadline)
    if full_check:
        record_content_check(top, data, deadline)
    return excluded, sorted(set(others))


def _shared_commit_result(status, message, detail="", excluded=None, committed=False, branch=None, others=()):
    payload = commit_result(status, message, detail, excluded, committed, branch)
    payload["other_features"] = list(others)
    return payload


def _commit_shared(top, message, feature, intake, deadline, progress, include_others=False, paths=None):
    progress["other_features"] = []
    branch = current_branch(top, deadline)
    if not shared_repo.supported(top):
        return _shared_commit_result("unsupported", MSG_UNSUPPORTED, branch=branch)
    status = shared_repo.feature_status(top, feature) if feature else "invalid"
    if status == "invalid" or (intake and status != "new"):
        return _shared_commit_result("invalid-feature", MSG_INVALID_FEATURE, branch=branch)
    pending = progress["pending"] = pending_filter(top, deadline)
    progress["closed_prs"] = pending["closed_prs"]
    if branch in pending["excluded"]:
        return _shared_commit_result("failed", MSG_FAILED,
                                     f"{branch} 는 검토 요청(PR)이 열려 있거나 닫힌 branch 다. "
                                     f"switch-feature --feature {feature} --summary <영문 요약> 으로 새 작업 branch 를 "
                                     "만들어 commit 하라.", branch=branch)
    if not branch or _kw_feature(top, branch, deadline) != feature:
        return _shared_commit_result("failed", MSG_FAILED,
                                     f"지금 branch 가 {feature} 기능의 작업 branch 가 아니다. "
                                     f"switch-feature --feature {feature} 로 먼저 옮겨라.", branch=branch)
    progress["branch"] = branch
    if not intake and is_intake_branch(top, branch, deadline):
        return _shared_commit_result("failed", MSG_FAILED, INTAKE_ONLY_DETAIL.format(branch=branch), branch=branch)
    data = rules.load(RULES_PATH)
    recover(top, deadline)
    if (git_dir(top, deadline) / "MERGE_HEAD").exists():
        if not intake:
            return _shared_commit_result("failed", MSG_FAILED, MERGE_DETAIL, branch=branch)
        return _commit_intake_merge(top, message, feature, data, deadline, progress)
    # 앞선 업로드가 끊기며 남긴 이 작업 폴더의 stash 를 먼저 되돌린다.
    restored = restore_upload_stash(top, deadline)
    if restored:
        return _shared_commit_result("failed", MSG_FAILED, restored, branch=branch)
    excluded, others = stage(top, data, deadline, scope=(feature, intake), include_others=include_others, paths=paths)
    progress["excluded"], progress["other_features"] = excluded, others
    if not has_staged_changes(top, deadline):
        return _shared_commit_result("nothing", with_notes(MSG_NOTHING, excluded), "", excluded, branch=branch,
                                     others=others)
    ensure_author(top, deadline)
    commit(top, message, excluded, deadline)
    progress["committed"] = True
    return _shared_commit_result("committed", with_notes(MSG_COMMITTED, excluded), "", excluded, True, branch,
                                 others)


def _marked(raw):
    return any(line.startswith(CONFLICT_MARK) for line in raw.decode("utf-8", "replace").splitlines())


def _has_conflict_mark(full):
    try:
        return _marked(full.read_bytes())
    except OSError:
        return False


def _merge_resolved(top, deadline):
    """진행 중 merge 가 HEAD 에서 바꾸었고 MERGE_HEAD 와도 내용이 다른 파일의 (경로, 인덱스 내용) 목록이다.

    양쪽을 합치거나 충돌을 풀며 고친 파일만 남는다. 상대편 내용을 그대로 받은 파일과 이쪽에만 있던 변경은 빠진다.
    commit 되는 내용을 보도록 작업 트리가 아니라 인덱스를 읽는다.
    """
    def changed(ref):
        return set(gitcmd.git_z(top, "diff", "--cached", "--name-only", "-z", "--diff-filter=d", ref,
                                deadline=deadline))

    paths = changed("HEAD") & changed("MERGE_HEAD")
    if not paths:
        return []
    blobs = {}
    for entry in gitcmd.git_z(top, "ls-files", "--stage", "-z", deadline=deadline):
        meta, _, path = entry.partition("\t")
        if path in paths:
            blobs[path] = meta.split()[1]
    contents = gitcmd.blob_contents(top, blobs.values(), deadline)
    return [(path, contents.get(blob, b"")) for path, blob in sorted(blobs.items())]


def _conflict_marked(resolved):
    return [path for path, raw in resolved if _marked(raw)]


def _commit_intake_merge(top, message, feature, data, deadline, progress):
    """기능 이전의 진행 중 merge 를 검사한 뒤 부모가 둘인 commit 으로 끝낸다. index 를 되돌리지 않는다."""
    branch = progress["branch"]
    unmerged = _unmerged(top, deadline)
    if unmerged:
        return _shared_commit_result("failed", MSG_FAILED,
                                     f"아직 풀지 않은 충돌이 있다: {', '.join(unmerged)}", branch=branch)
    notes = []
    if (top / MARKER).exists() or MARKER in gitcmd.git_z(top, "ls-files", "-z", deadline=deadline):
        gitcmd.git(top, "rm", "-q", "-f", "--cached", "--ignore-unmatch", "--", MARKER, deadline=deadline)
        (top / MARKER).unlink(missing_ok=True)
        notes.append(f"기능 레포의 표식 파일 {MARKER} 를 지웠다.")
    paths = changed_paths(top, deadline)
    marked = [p for p in paths if (top / p).is_file() and _has_conflict_mark(top / p)]
    if marked:
        return _shared_commit_result("failed", MSG_FAILED,
                                     f"충돌 표시 줄이 남은 파일이 있다: {', '.join(marked)}", branch=branch)
    result = shared_repo.boundary(top, feature, paths, "HEAD", set(paths), intake=True, deadline=deadline)
    if result["status"] != "inside":
        payload = _shared_commit_result(result["status"] if result["status"] != "outside" else "failed",
                                        _boundary_payload(result, intake=True)["message"] or MSG_FAILED,
                                        f"기능 이전 merge 결과가 경계 검사를 통과하지 못했다: {result}", branch=branch)
        payload["outside"] = result["outside"]
        payload["reason"] = result["reason"]
        return payload
    found, trees = [], _intake_trees(top, deadline)
    for path in paths:
        if not (top / path).is_file():
            continue
        verdict = _shared_judge(top, data, path, feature, True, deadline, trees)
        if verdict is not None:
            found.append(_excluded(path, *verdict))
    if found:
        progress["excluded"] = found
        return _shared_commit_result("failed", MSG_FAILED,
                                     SECRET_DETAIL.format(files=", ".join(item["path"] for item in found)), found,
                                     branch=branch)
    _pathspec(top, ("add", "-A"), paths, deadline)
    ensure_author(top, deadline)
    gitcmd.git(top, "commit", "-q", "-F", "-", deadline=deadline, stdin=(message + "\n").encode("utf-8"))
    progress["committed"] = True
    return _shared_commit_result("committed", MSG_COMMITTED, " ".join(notes), [], True, branch)


class UploadStop(Exception):
    """업로드 준비나 업로드를 멈춰야 할 때 올린다. 메시지가 그대로 detail 이 된다."""


def origin_owner(top):
    url = origin_url(top)
    parsed = parse_remote(url) if url else None
    return parsed[0] if parsed else None


def remote_description(full, deadline=None):
    out = gitcmd.gh("repo", "view", full, "--json", "description", "--jq", ".description",
                    deadline=deadline)
    return out.strip()


def _create_remote(top, name, title, deadline):
    full = f"{ORG}/{name}"
    try:
        gitcmd.gh("repo", "create", full, "--private", "--description", title, deadline=deadline)
    except gitcmd.GitError as exc:
        # 볼 권한이 없는 같은 이름의 레포가 있을 수 있으므로, 이미 있는 레포를 이 폴더의 원격으로 쓰지 않는다.
        raise UploadStop(
            f"GitHub 코드 저장소를 만들지 못했다. 이름이 겹치면 다른 이름을 정해 표식 파일의 name 을 고친 뒤 "
            f"prepare-upload 를 다시 실행하라. {exc}") from exc
    gitcmd.git(top, "remote", "add", "origin", REMOTE_URL.format(full=full), deadline=deadline)


def _issue_body(title, deadline):
    code, out, _ = gitcmd.gh_try("api", "-H", "Accept: application/vnd.github.raw", TEMPLATE_API, deadline=deadline)
    if code != 0 or not out.strip():
        return title + "\n"
    template = HTML_COMMENT.sub("", FRONTMATTER.sub("", out.replace("\r\n", "\n")))
    return f"{title}\n\n{template.strip()}\n"


def _feature_issue(top, full, name, title, deadline, body_file=None):
    known = read_marker(top).get("issue")
    if known:
        return int(known)
    wanted = f"[{name}] {title}"
    found = json.loads(gitcmd.gh("issue", "list", "-R", full, "--state", "open", "--search", f"{wanted} in:title",
                                 "--json", "number,title", "--limit", "100", deadline=deadline) or "[]")
    numbers = [item["number"] for item in found if item.get("title") == wanted]
    if numbers:
        number = numbers[0]
    else:
        folder = Path(tempfile.mkdtemp(prefix="kiwoom-issue-"))  # 레포 밖에 쓴다
        try:
            body = folder / "body.md"
            # Claude 가 템플릿의 절을 채운 본문을 넘기면 그대로 쓴다. 없으면 빈 템플릿을 붙인다.
            text = Path(body_file).read_text(encoding="utf-8") if body_file else _issue_body(title, deadline)
            body.write_text(text, encoding="utf-8", newline="\n")
            url = gitcmd.gh("issue", "create", "-R", full, "--title", wanted, "--body-file", str(body),
                            "--assignee", "@me", deadline=deadline)
        finally:
            shutil.rmtree(folder, ignore_errors=True)
        number = int(url.strip().rstrip("/").rsplit("/", 1)[-1])
        gitcmd.gh_try("api", "-X", "PATCH", f"repos/{full}/issues/{number}", "-f", "type=Feature", deadline=deadline)
    set_marker(top, "issue", number)
    return number


OTHER_OWNER_DETAIL = (
    "origin 의 push 주소({url})가 KiwoomAX 레포가 아니다. 개발자에게 '올리려는 곳이 회사 GitHub(KiwoomAX)가 아닙니다. "
    "{url} 에 올려도 될까요?' 라고 묻고, 동의하면 같은 명령에 --allow-other-owner 를 붙여 다시 실행하라."
)


def other_owner_url(top, deadline=None):
    """origin 의 push 주소 중 KiwoomAX 레포가 아닌 주소를 돌려준다. 모두 KiwoomAX 면 None 이다."""
    code, out, _ = gitcmd.git_try(top, "config", "--get-all", "remote.origin.pushurl", deadline=deadline)
    urls = out.split() if code == 0 and out.strip() else [origin_url(top)]
    for url in urls:
        parsed = parse_remote(url) if url else None
        if parsed is None or parsed[0].lower() != ORG.lower():
            return url
    return None


def prepare_upload(repo, allow_other_owner=False, body_file=None):
    """원격 레포·topic·팀 권한·기능 이슈를 맞춘다. 예외를 failed 로 바꾸는 곳은 여기 하나다."""
    deadline = gitcmd.Deadline(SAVE_SECONDS)
    try:
        return _prepare_upload(Path(repo), deadline, allow_other_owner, body_file)
    except UploadStop as exc:
        return _ready_result("failed", MSG_FAILED, str(exc))
    except gitcmd.CommandTimeout as exc:
        return _ready_result("failed", MSG_TIMEOUT, f"제한 시간을 넘겨 멈췄다. 한 번만 다시 실행하라. {exc}")
    except gitcmd.ToolMissing as exc:
        return _ready_result("failed", MSG_FAILED, f"{exc}. 개발자에게 kw_install 을 다시 실행하라고 안내하라.")
    except gitcmd.GitError as exc:
        return _ready_result("failed", MSG_FAILED, f"명령이 실패했다. 출력을 읽고 원인을 처리한 뒤 다시 실행하라. {exc}")
    except Exception as exc:  # noqa: BLE001 — 스킬은 어떤 경우에도 JSON 을 받아야 한다
        return _ready_result("failed", MSG_FAILED, f"예상하지 못한 오류다: {exc.__class__.__name__}: {exc}")


def upload_target(top, deadline=None):
    """upload 가 올릴 작업 branch 이름을 돌려준다. 저장소를 바꾸지 않는다.

    지금 작업 branch 에 있으면 그 branch 다. 아니면 미반영 commit 이 있는 작업 branch 이고, 그런 branch 가
    둘 이상이면 그 목록을 담은 UploadStop 을 올린다. 없으면 None 이다(main 의 commit 만 올린다).
    """
    current = current_branch(top, deadline)
    if current and current.startswith(WORK_PREFIXES):
        return current
    candidates = [name for name in work_branches(top, deadline) if _ahead(top, name, deadline)]
    if len(candidates) > 1:
        raise UploadStop(f"미반영 commit 이 있는 작업 branch 가 둘 이상이다: {', '.join(candidates)}. "
                         "개발자에게 어느 작업을 먼저 올릴지 묻고 git switch <branch> 로 옮긴 뒤 다시 실행하라.")
    return candidates[0] if candidates else None


def unpushed_commits(top, deadline=None):
    """이번 upload 가 올릴 commit 을 "<짧은 번호> <제목>" 줄로 돌려준다. 작업 이슈 본문에 쓴다.

    main 과 upload_target 의 branch 만 본다. 다른 작업 branch 의 commit 은 이번에 올라가지 않기 때문이다.
    """
    target = upload_target(top, deadline)
    refs = [ref for ref in [BRANCH, target] if ref and _ref_exists(top, f"refs/heads/{ref}", deadline)]
    if not refs:
        return []
    exclude = ["--not", REMOTE_REF] if _ref_exists(top, REMOTE_REF, deadline) else []
    out = gitcmd.git(top, "log", "--format=%h %s", *refs, *exclude, deadline=deadline)
    return [line for line in out.splitlines() if line.strip()]


MSG_MAIN_NO_PERMISSION = ("{name} 의 기본 branch 가 {old} 로 되어 있습니다. 이 GitHub 계정({account})에는 이 설정을 "
                          "바꿀 관리자 권한이 없습니다. AX팀에 이 코드 저장소의 기본 branch 를 main 으로 바꿔 달라고 "
                          "요청해 주세요.")
MSG_MAIN_CONFLICT = "예전 기본 branch 의 작업을 main 에 자동으로 반영하지 못했습니다."
MSG_MAIN_DECISION = "예전 기본 branch 에 main 에 없는 작업이 있어 반영할지 정해야 합니다."
# failed 는 no-permission 뿐이며, 그 문장은 레포와 계정을 넣어 만든다.
MAIN_BRANCH_MESSAGES = {"conflict": MSG_MAIN_CONFLICT, "needs-decision": MSG_MAIN_DECISION}


def normalize_main(repo, merge_old=None, discard_old=None):
    """기본 branch 를 main 으로 맞춘다. 옛 branch 를 반영하거나 버리는 일은 개발자가 정한 뒤에만 한다."""
    deadline = gitcmd.Deadline(SAVE_SECONDS)
    try:
        top = locate(Path(repo))
        if top is None:
            return {"status": "failed", "old_branch": None, "commits": [], "reason": "", "detail": "git 폴더가 아니다."}
        full = _full_name(top) if origin_url(top) else None
        if discard_old:
            return main_branch.discard_old(top, discard_old, deadline)
        if merge_old:
            return main_branch.merge_old(top, full, merge_old, deadline)
        return main_branch.normalize(top, full, deadline)
    except (gitcmd.GitError, gitcmd.CommandTimeout, gitcmd.ToolMissing) as exc:
        return {"status": "failed", "old_branch": merge_old or discard_old, "commits": [], "reason": "",
                "detail": COMMAND_DETAIL.format(exc=exc)}


# 팀 공유를 다시 시도하기 전에 기다리는 시간이다. 일시 장애가 지나갈 여유를 둔다.
TEAM_RETRY_SECONDS = 2


def _share_with_team(top, full, team, deadline):
    """팀에 읽기 권한을 준다. 성공하면 표식에 team-shared 를 적고 None, 실패하면 (이유, GitHub 오류 원문) 이다.

    이유는 no-team(404)·no-permission(403)·timeout·failed(그 밖의 GitHub 오류)다. 시간 초과와 그 밖의 오류는
    잠시 기다려 한 번 다시 시도한다.
    """
    reason, error = "failed", ""
    for attempt in range(2):
        if attempt:
            time.sleep(TEAM_RETRY_SECONDS)
        try:
            code, _out, err = gitcmd.gh_try("api", "-X", "PUT", f"orgs/{ORG}/teams/{team}/repos/{full}",
                                            "-f", "permission=pull", deadline=deadline)
        except gitcmd.CommandTimeout:
            reason, error = "timeout", ""
            continue
        if code == 0:
            set_marker(top, "team-shared", "yes")
            return None
        error = err.strip().splitlines()[-1] if err.strip() else ""
        if "HTTP 404" in err:
            return "no-team", error
        if "HTTP 403" in err:
            return "no-permission", error
        reason = "failed"
    return reason, error


def _team_result(result, marker, failure):
    if failure:
        result.update(team_shared=False, team=marker["team"], team_reason=failure[0], team_error=failure[1])
    elif marker.get("team"):
        result["team_shared"] = True
    return result


def _ready_result(status, message, detail="", repo=None, feature_issue=None, team_shared=None):
    return {"status": status, "repo": repo, "feature_issue": feature_issue, "team_shared": team_shared,
            "excluded": [], "message": message, "detail": detail}


def _prepare_upload(repo, deadline, allow_other_owner, body_file=None):
    top = locate(repo)
    if top is None or not is_feature_repo(top):
        return _ready_result("failed", MSG_NOT_FEATURE, "표식 파일이 없는 폴더다. starting-feature-repo 로 준비하라.")
    marker = read_marker(top)
    url = origin_url(top)
    if url:
        # 원격이 있으면 실제로 올라갈 곳은 origin 이다. 표식의 name 보다 주소의 이름을 쓴다.
        parsed = parse_remote(url)
        if parsed is None:
            raise UploadStop(f"origin 주소({url})에서 GitHub 레포 이름을 읽지 못했다.")
        owner, name = parsed
        other = other_owner_url(top, deadline)
        if other and not allow_other_owner:
            return _ready_result("other-owner", MSG_OTHER_OWNER, OTHER_OWNER_DETAIL.format(url=other))
        fixed = main_branch.normalize(top, f"{owner}/{name}", deadline)
        if fixed["status"] not in ("ok", "normalized"):
            message = MAIN_BRANCH_MESSAGES.get(fixed["status"], "")
            if fixed["reason"] == "no-permission":
                message = MSG_MAIN_NO_PERMISSION.format(name=f"{owner}/{name}", old=fixed["old_branch"],
                                                        account=fixed["account"])
            return {**_ready_result("main-branch", message, fixed["detail"], repo=f"{owner}/{name}"),
                    "main_branch": fixed}
    elif not marker.get("name"):
        raise UploadStop("표식 파일에 name 이 없다. 영문 레포 이름을 정해 name=<이름> 줄을 넣고 다시 실행하라.")
    else:
        owner, name = ORG, marker["name"]
        _create_remote(top, name, marker.get("title") or name, deadline)
    full = f"{owner}/{name}"
    company = owner.lower() == ORG.lower()
    # 팀 공유는 성공해 표식에 team-shared 가 적힐 때까지 업로드 준비마다 다시 시도한다.
    share = company and marker.get("team") and not marker.get("team-shared")
    issue = marker.get("issue")
    if company and not issue:
        # topic 은 회사 레포에만 단다. 기능 이슈까지 마친 레포는 그때 이미 달았다.
        gitcmd.gh("repo", "edit", full, "--add-topic", TOPIC, deadline=deadline)
    failure = _share_with_team(top, full, marker["team"], deadline) if share else None
    if issue:
        number = int(issue)
    else:
        title = marker.get("title") or remote_description(full, deadline) or name
        number = _feature_issue(top, full, name, title, deadline, body_file)
    result = dict(_ready_result("ready", "", repo=full, feature_issue=number),
                  commits=unpushed_commits(top, deadline))
    return _team_result(result, marker, failure) if (share or marker.get("team-shared")) else result


UPLOAD_STATE = "kiwoom-upload.json"
CONFLICT_DETAIL = (
    "GitHub 공유 코드와 작업 브랜치의 같은 줄이 겹쳐 merge 를 멈췄다. 충돌한 파일: {files}. 양쪽 동작이 같고 "
    "줄바꿈·공백·표기만 다르면 묻지 말고 풀어라. 동작이 다를 때만 개발자에게 'GitHub에 올라온 것'과 "
    "'지금 PC에 저장된 것'을 A 와 B 로 적어 묻는다. 풀고 git add 한 뒤 save_work.py upload --continue --repo <폴더> "
    "를 실행하라. 검사에서 뺀 파일의 수정은 kiwoom-upload stash 에 있고 --continue 가 끝날 때 되돌린다."
)


def _state_path(top, deadline=None):
    return git_dir(top, deadline) / UPLOAD_STATE


def _merge_message(top, state):
    lines = [state["title"], "", f"closes #{state['task']}"]
    lines += [f"closes #{number}" for number in state.get("close", [])]
    issue = read_marker(top).get("issue")
    # 닫는 기능 이슈는 closes 줄이 이미 연결한다.
    if issue and int(issue) not in state.get("close", []):
        lines.append(f"#{issue}")
    return "\n".join(lines) + "\n"


def _unmerged(top, deadline):
    return gitcmd.git_z(top, "diff", "--name-only", "-z", "--diff-filter=U", deadline=deadline)


def _work_branch_for_upload(top, deadline):
    """올릴 작업 브랜치로 옮기고 이름을 돌려준다. 원격 main 만 비어 있고 작업 브랜치가 없으면 None 이다."""
    try:
        check_head(top, deadline)
    except BranchChoiceError as exc:
        raise UploadStop(str(exc)) from exc
    # 다른 작업 branch 에 미반영 commit 이 있어도 upload_target 하나만 올린다. 나머지는 다음 업로드가 올린다.
    target = upload_target(top, deadline)
    if target:
        if current_branch(top, deadline) != target:
            gitcmd.git(top, "switch", "-q", target, deadline=deadline)
        relocate_main(top, deadline)
        return target
    if not _ref_exists(top, REMOTE_REF, deadline):
        return None  # 첫 push 이고 main 만 있다
    # 이전 방식에서 push 하지 못한 main 의 커밋이나 main 위의 변경을 작업 브랜치로 옮긴다.
    name = SESSION_BRANCH.format(stamp=datetime.now().strftime("%Y%m%d-%H%M"))
    gitcmd.git(top, "switch", "-q", "-C", name, deadline=deadline)
    relocate_main(top, deadline)
    return name


def _stash_leftovers(top, deadline, progress):
    """검사에서 빠져 커밋되지 않은 수정을 치운다. 브랜치를 오가는 동안 작업 트리를 비워 두기 위해서다."""
    if gitcmd.git(top, "status", "--porcelain", "--untracked-files=all", deadline=deadline).strip():
        # gitcmd 가 거는 GIT_LITERAL_PATHSPECS=1 아래에서는 stash -u 가 추적되지 않는 파일을 stash 에 넣고도
        # 작업 트리에서 지우지 않는다(2026-10-20 이 PC 에서 재현). 이 호출에서만 끈다.
        gitcmd.git(top, "--no-literal-pathspecs", "stash", "push", "-q", "-u", "-m", upload_stash_name(top, deadline),
                   deadline=deadline)
        progress["stashed"] = True


MSG_NOT_MERGED_FEATURE = ("작업을 GitHub 에 push(업로드)했지만 팀이 함께 보는 main 에 반영하지 못했습니다. "
                          "잠시 뒤 다시 올려 주세요. 계속되면 AX팀에 문의해 주세요.")
MSG_NOT_MERGED_SHARED = ("작업을 GitHub 에 push(업로드)했지만 공유 코드에 반영하지 못했습니다. "
                         "잠시 뒤 다시 올려 주세요. 계속되면 AX팀에 문의해 주세요.")
LAST_UPLOAD = "kwUpload.{key}.sha"


def _not_merged(top, progress):
    return MSG_NOT_MERGED_SHARED if progress.get("shared") else MSG_NOT_MERGED_FEATURE


def _contains(top, ref, deadline):
    return gitcmd.git_try(top, "merge-base", "--is-ancestor", ref, REMOTE_REF, deadline=deadline)[0] == 0


def _remote_tip(top, branch, deadline):
    code, out, _ = gitcmd.git_try(top, "ls-remote", "origin", f"refs/heads/{branch}", deadline=deadline)
    return out.split()[0] if code == 0 and out.strip() else None


def _save_state(top, state, deadline):
    _state_path(top, deadline).write_text(json.dumps(state), encoding="utf-8")


def _push_branch(top, branch, state, deadline, progress):
    """2단계다. 원격 추적 설정 없이, force 없이 push 하고 push 한 SHA 를 기록한다."""
    code, out, err = gitcmd.git_try(top, "push", "-q", "origin", branch, deadline=deadline)
    if code != 0:
        text = (err or out).strip()
        if "non-fast-forward" in text or "(fetch first)" in text:
            raise UploadStop(f"GitHub 에 같은 이름의 다른 {branch} 가 있어 push 가 거부되었다. 새 영문 요약으로 "
                             f"branch 를 만들어 다시 올려라. {text}")
        raise UploadStop(f"{branch} 를 push 하지 못했다. 아래 git 출력으로 원인(로그인·네트워크·권한·보호 규칙)을 "
                         f"확인해 고친 뒤 upload --continue 로 이어 가라. 새 branch 는 만들지 마라. {text}")
    state["pushed_sha"] = gitcmd.git(top, "rev-parse", branch, deadline=deadline).strip()
    _save_state(top, state, deadline)
    progress["pushed"] = True


def _precheck(top, branch, state, deadline, progress=None):
    """1단계 검사다. 통과하면 None, 실패하면 그대로 돌려줄 결과다. 공유 레포는 경계 검사를 더 한다.

    공유 레포 비이전 올리기는 최신 main 포함 여부와 import 를 먼저 확인한다. 이 두 멈춤은 상태 파일을 지운다.
    """
    progress = progress or {}
    feature = state.get("feature")
    leaked = _branch_hits(top, branch, feature, state.get("intake", False), deadline)
    if leaked:
        return {"status": "failed", "message": MSG_FAILED, "outside": [],
                "reason": "history-hits" if state.get("intake") else "",
                "detail": f"올릴 commit 에 비밀값·데이터 파일이 있어 push 하지 않았다: {', '.join(leaked)}. 그 파일을 "
                          "고치는 commit 을 저장 스크립트로 만든 뒤 다시 올려라."}
    intake = state.get("intake", False)
    if feature and not intake:
        stop = _shared_freshness(top, branch, deadline)
        if stop is not None:
            _state_path(top, deadline).unlink(missing_ok=True)
            return stop
    if not feature:
        return None
    result = _boundary_of(top, feature, branch, intake, deadline)
    if result["status"] == "inside":
        return _history_hits(top, branch, feature, deadline) if intake else None
    payload = _boundary_payload(result, intake=intake)
    stop = {"status": result["status"], "message": payload["message"], "outside": result["outside"],
            "reason": result.get("reason", ""), "detail": f"기능 폴더 경계 검사를 통과하지 못해 merge 하지 않았다: {result}"}
    return stop


def _main_moved(detail):
    return {"status": "main-moved", "message": MSG_MAIN_MOVED, "outside": [], "reason": "", "detail": detail}


def _shared_freshness(top, branch, deadline):
    """작업 branch 가 최신 GitHub main 을 포함하고 다른 코드가 쓰는 파일·이름이 남아 있는지 본다. 통과하면 None 이다."""
    gitcmd.git(top, "fetch", "-q", "origin", deadline=deadline)
    if not _is_ancestor(top, REMOTE_REF, branch, deadline):
        return _main_moved("작업 branch 가 최신 GitHub main 을 포함하지 않아 push 하지 않았다. sync-main 부터 다시 하라.")
    found = check_imports(top, branch, deadline)
    if found["status"] == "broken":
        return {"status": "broken-import", "message": MSG_BROKEN_IMPORT, "outside": [], "reason": "",
                "broken_imports": found["broken_imports"], "detail": found["detail"]}
    if found["status"] != "ok":
        return {"status": "failed", "message": MSG_FAILED, "outside": [], "reason": "", "detail": found["detail"]}
    return None


def _branch_hits(top, branch, feature, intake, deadline):
    """merge-base 기준 내 변경의 최종 내용에 비밀값·데이터 파일 검사를 한다. 지워진 파일은 보지 않는다."""
    data = rules.load(RULES_PATH)
    base = gitcmd.git(top, "merge-base", REMOTE_REF, branch, deadline=deadline).strip()
    found = []
    head_blobs = shared_repo.tree_blobs(top, branch, deadline)
    main_blobs = shared_repo.tree_blobs(top, REMOTE_REF, deadline) if intake else {}
    for path in shared_repo.changed_paths(top, base, branch, deadline):
        blob = head_blobs.get(path)
        if blob is None:
            continue
        if intake and blob == main_blobs.get(path):
            continue
        raw = gitcmd.git_bytes(top, "cat-file", "blob", blob, deadline=deadline)
        if feature and shared_repo.is_feature_doc(path, feature) and len(raw) <= rules_max_bytes(data):
            continue
        if rules.judge(data, path, len(raw), lambda raw=raw: raw) is not None:
            found.append(path)
    return found


def _is_doc_exception(top, path, size, data):
    """공유 레포의 docs/<기능>.pdf·.docx 는 크기 상한 안에서 어느 기능이든 올릴 수 있다."""
    return (shared_repo.repo_kind(top) == "shared" and shared_repo.any_feature_doc(path)
            and size <= rules_max_bytes(data))


def pr_content_hits(top, base_ref, head, deadline):
    """base_ref 에서 갈라진 뒤 바뀐 파일의 최종 내용을 검사한다. origin/main 과 같은 파일은 보지 않는다."""
    data = rules.load(RULES_PATH)
    base = gitcmd.git(top, "merge-base", base_ref, head, deadline=deadline).strip()
    head_blobs = shared_repo.tree_blobs(top, head, deadline)
    main_blobs = shared_repo.tree_blobs(top, REMOTE_REF, deadline)
    found = []
    for path in shared_repo.changed_paths(top, base, head, deadline):
        blob = head_blobs.get(path)
        if blob is None or blob == main_blobs.get(path):
            continue
        raw = gitcmd.git_bytes(top, "cat-file", "blob", blob, deadline=deadline)
        if _is_doc_exception(top, path, len(raw), data):
            continue
        if rules.judge(data, path, len(raw), lambda raw=raw: raw) is not None:
            found.append(path)
    return found


def pr_file_verdict(top, data, path, deadline, trees):
    """작업 폴더 파일에 pr_content_hits 와 같은 판정을 한다. 통과하면 None, 아니면 (규칙 종류, 규칙) 이다.

    지운 파일은 올라가는 내용이 없으므로 통과한다. 리뷰에서 데이터 파일을 빼 달라는 수정이 여기에 해당한다.
    """
    if not (top / path).exists():
        return None
    if _is_doc_exception(top, path, _size(top / path), data) or _same_as_main(top, path, deadline, trees):
        return None
    return _judge(top, data, path)


def _history_hits(top, branch, feature, deadline):
    """기능 이전 branch 에만 있는 commit 전체를 검사한다. 기능 레포 중간 commit 의 비밀값을 잡기 위해서다."""
    commits = gitcmd.git(top, "rev-list", f"{REMOTE_REF}..{branch}", deadline=deadline).split()
    hits = scan_history.scan(top, rules.load(RULES_PATH), deadline, commits=commits, skip_ref=REMOTE_REF,
                             doc_feature=feature)
    if not hits:
        return None
    files = ", ".join(sorted({f"{hit['path']}({hit['commit']})" for hit in hits}))
    return {"status": "failed", "message": MSG_FAILED, "outside": [], "reason": "history-hits",
            "detail": f"기능 이전 이력에 올리면 안 되는 파일이 있어 push 하지 않았다: {files}"}


def _stopped(stop, progress):
    """_precheck 가 돌려준 결과에 upload 공통 칸을 채운다."""
    extra = {key: stop[key] for key in ("deploy", "command", "broken_imports") if key in stop}
    return {**_upload_result(stop["status"], stop["message"], stop["detail"], progress),
            "outside": stop["outside"], "reason": stop["reason"], **extra}


def _ask_github(top, full, branch, state, deadline, progress):
    """3단계다. 'merged'·'conflict'·결과 dict 중 하나를 돌려준다."""
    code, message = github_merge.merge(full, state["pushed_sha"], _merge_message(top, state), deadline)
    if code in (201, 204):
        return "merged"
    if code == 409:
        return "conflict"
    gitcmd.git(top, "fetch", "-q", "origin", deadline=deadline)
    if _contains(top, state["pushed_sha"], deadline):
        return "merged"  # 시간 초과여도 GitHub 쪽 merge 는 끝났을 수 있다
    return _upload_result("failed", _not_merged(top, progress),
                          f"GitHub merge 응답 {code if code is not None else '시간 초과'}: {message}. 원격 {branch} 는 "
                          "남겨 두었다. 잠시 뒤 upload --continue --repo <폴더> 로 이어 가라.", progress)


def _pc_merge(top, branch, state, deadline, progress):
    """4단계 앞부분이다. GitHub 가 409 를 낸 main 과 같은 main 을 작업 branch 에 합친다."""
    gitcmd.git(top, "fetch", "-q", "origin", deadline=deadline)
    if current_branch(top, deadline) != branch:
        gitcmd.git(top, "switch", "-q", branch, deadline=deadline)
    ensure_author(top, deadline)
    progress["merge_started"] = True
    code, out, err = gitcmd.git_try(top, "merge", "--no-edit", REMOTE_REF, deadline=deadline)
    if code != 0:
        files = _unmerged(top, deadline)
        if files:
            return _upload_result("failed", MSG_CONFLICT, CONFLICT_DETAIL.format(files=", ".join(files)), progress)
        raise gitcmd.GitError(f"git merge 실패: {(err or out).strip()}")
    progress["merge_started"] = False
    return None


def _after_pc_merge(top, full, branch, state, deadline, progress):
    """4단계 뒷부분이다. 다시 검사하고 push 한 뒤 3단계를 한 번 다시 한다."""
    stop = _precheck(top, branch, state, deadline, progress)
    if stop is not None:
        if not state.get("feature") or state.get("intake"):
            github_merge.delete_remote(top, branch, state.get("pushed_sha") or "", deadline)
        return _stopped(stop, progress)
    _push_branch(top, branch, state, deadline, progress)
    answer = _ask_github(top, full, branch, state, deadline, progress)
    if answer == "merged":
        return _cleanup(top, branch, state, deadline, progress)
    if answer == "conflict":
        return _upload_result("failed", _not_merged(top, progress),
                              "PC 에서 합친 뒤에도 GitHub 가 다시 충돌(409)로 거부했다. 그사이 다른 개발자가 또 "
                              "반영했을 수 있다. 잠시 뒤 upload --continue --repo <폴더> 로 이어 가라.", progress)
    return answer


def _github_merge(top, full, branch, state, deadline, progress):
    """spec 「GitHub 에서 merge」 1~5단계다."""
    stop = _precheck(top, branch, state, deadline, progress)
    if stop is not None:
        return _stopped(stop, progress)
    _push_branch(top, branch, state, deadline, progress)
    answer = _ask_github(top, full, branch, state, deadline, progress)
    if answer == "merged":
        return _cleanup(top, branch, state, deadline, progress)
    if answer == "conflict":
        return _on_conflict(top, full, branch, state, deadline, progress)
    return answer


def _on_conflict(top, full, branch, state, deadline, progress):
    """4단계다. 공유 레포는 PC 에서 합치지 않고 멈춘다. 기능 이전은 이전 절차가, 그 밖은 sync-main 이 최신 main 부터 다시 한다.

    원격 branch 는 남긴다. 세션이 끊겨도 이전 절차의 다시 실행 판정이 업로드한 작업으로 알아보게 하기 위해서다.
    공유 레포 비이전은 다음 upload 가 같은 branch 를 다시 push 한다. 이때 상태 파일은 지운다.
    """
    if state.get("intake"):
        return {**_upload_result("failed", MSG_NOT_MERGED_SHARED,
                                 f"기능 이전 중 GitHub 가 충돌(409)로 거부했다. PC 에서 합치지 않았고 원격 {branch} 는 "
                                 "남겨 두었다. 기능 이전 절차의 업로드 단계를 처음(최신 main 합치기)부터 다시 하라.",
                                 progress), "reason": "intake-conflict"}
    if state.get("feature"):
        _state_path(top, deadline).unlink(missing_ok=True)
        return _stopped(_main_moved(f"GitHub 가 충돌(409)로 거부했다. PC 에서 합치지 않았고 원격 {branch} 는 남겨 두었다. "
                                    "sync-main 부터 다시 하라."), progress)
    stopped = _pc_merge(top, branch, state, deadline, progress)
    if stopped is not None:
        return stopped
    return _after_pc_merge(top, full, branch, state, deadline, progress)


def _main_free(top, deadline):
    """main 이 다른 작업 폴더에 체크아웃되어 있지 않은가."""
    out = gitcmd.git(top, "worktree", "list", "--porcelain", deadline=deadline)
    own = str(Path(top).resolve()).casefold()
    folder = None
    for line in out.splitlines():
        if line.startswith("worktree "):
            folder = str(Path(line[len("worktree "):]).resolve()).casefold()
        elif line == f"branch refs/heads/{BRANCH}" and folder != own:
            return False
    return True


def _move_head(top, deadline):
    """5단계 HEAD 이동이다. 옮기지 못한 사정은 detail 문장으로 돌려준다."""
    own, common = _git_dirs(top, deadline)
    has_main = _ref_exists(top, f"refs/heads/{BRANCH}", deadline)
    ff = not has_main or gitcmd.git_try(top, "merge-base", "--is-ancestor", BRANCH, REMOTE_REF,
                                        deadline=deadline)[0] == 0
    if own == common and ff and _main_free(top, deadline):
        if has_main:
            gitcmd.git(top, "switch", "-q", BRANCH, deadline=deadline)
            gitcmd.git(top, "merge", "-q", "--ff-only", REMOTE_REF, deadline=deadline)
        else:
            gitcmd.git(top, "switch", "-q", "-c", BRANCH, REMOTE_REF, deadline=deadline)
        return ""
    gitcmd.git(top, "switch", "-q", "--detach", REMOTE_REF, deadline=deadline)
    if own != common:
        return ""
    return "PC 의 main 을 GitHub main 으로 맞추지 못해 HEAD 를 GitHub main 에 떼어 두었다(main 은 그대로다)."


def _cleanup(top, branch, state, deadline, progress):
    """5단계다. 원격 branch 삭제, fetch, HEAD 이동, 로컬 branch 삭제 차례다."""
    notes = []
    sha = state.get("pushed_sha") or gitcmd.git(top, "rev-parse", branch, deadline=deadline).strip()
    gitcmd.git(top, "fetch", "-q", "origin", deadline=deadline)
    if not _contains(top, sha, deadline):
        raise UploadStop(f"GitHub 가 merge 했다고 답했지만 GitHub main 에 {branch} 가 보이지 않는다. 작업 branch 는 "
                         "지우지 않았다. upload --continue --repo <폴더> 로 다시 실행하라.")
    if not github_merge.delete_remote(top, branch, sha, deadline) and _remote_tip(top, branch, deadline):
        notes.append(f"GitHub 의 {branch} 를 지우지 못했다(그사이 다른 commit 이 올라왔을 수 있다).")
    gitcmd.git(top, "fetch", "-q", "--prune", "origin", deadline=deadline)
    note = _move_head(top, deadline)
    if note:
        notes.append(note)
    if _ref_exists(top, f"refs/heads/{branch}", deadline) and _contains(top, branch, deadline):
        if gitcmd.git_try(top, "branch", "-q", "-D", branch, deadline=deadline)[0] != 0:
            notes.append(f"이 PC 의 {branch} 를 지우지 못했다.")
    key = state.get("feature") or "_feature"
    gitcmd.git(top, "config", "--local", LAST_UPLOAD.format(key=key), sha, deadline=deadline)
    _state_path(top, deadline).unlink(missing_ok=True)
    progress["pushed"] = True
    done = MSG_UPLOADED_SHARED if state.get("feature") else MSG_UPLOADED
    return _upload_result("uploaded", with_notes(done, progress["excluded"]), " ".join(notes), progress)


def _abort_legacy_main_merge(top, deadline, progress):
    """PR #63 버전이 PC 의 main 위에 남긴 진행 중 merge 를 취소한다."""
    if current_branch(top, deadline) == BRANCH and (git_dir(top, deadline) / "MERGE_HEAD").exists():
        gitcmd.git(top, "merge", "--abort", deadline=deadline)
        progress["note"] = " ".join(filter(None, [progress.get("note"),
                                                  "이전 버전이 PC 의 main 에 남긴 merge 를 취소했다. 그 merge 에서 푼 "
                                                  "충돌 해결은 남지 않았을 수 있다."]))


def _resume(top, full, state, deadline, progress):
    """--continue 판정이다. spec 차례대로 이어 갈 지점을 정한다."""
    branch = progress["branch"] = state.get("branch")
    if branch and not _ref_exists(top, f"refs/heads/{branch}", deadline) and state.get("pushed_sha"):
        gitcmd.git(top, "fetch", "-q", "origin", deadline=deadline)
        if _contains(top, state["pushed_sha"], deadline):
            return _cleanup(top, branch, state, deadline, progress)  # 정리 도중 끊긴 업로드다
    if not branch or not _ref_exists(top, f"refs/heads/{branch}", deadline):
        raise UploadStop("이어서 올릴 작업 브랜치를 알 수 없다. upload --task --title 로 처음부터 다시 실행하라.")
    gitcmd.git(top, "fetch", "-q", "origin", deadline=deadline)
    _abort_legacy_main_merge(top, deadline, progress)
    if _contains(top, branch, deadline):
        return _cleanup(top, branch, state, deadline, progress)
    if current_branch(top, deadline) == branch and (git_dir(top, deadline) / "MERGE_HEAD").exists():
        if state.get("intake"):
            raise UploadStop("기능 이전 branch 에 진행 중인 merge 가 있다. 이어 하기는 이 merge 를 commit 하지 않는다. "
                             "commit --intake 로 merge 를 끝낸 뒤 upload --continue 로 다시 실행하라.")
        files = _unmerged(top, deadline)
        if files:
            raise UploadStop(f"아직 풀리지 않은 충돌이 있다: {', '.join(files)}. 풀고 git add 한 뒤 다시 실행하라.")
        marked = _conflict_marked(_merge_resolved(top, deadline))
        if marked:
            raise UploadStop(f"충돌 표시 줄이 남은 파일이 있다: {', '.join(marked)}. 풀고 git add 한 뒤 다시 실행하라.")
        ensure_author(top, deadline)
        gitcmd.git(top, "commit", "-q", "--no-edit", deadline=deadline)
        stop = _resume_unreviewed(top, branch, state, deadline)
        if stop is not None:
            return _review_stopped(top, stop, deadline, progress)
        return _after_pc_merge(top, full, branch, state, deadline, progress)
    if current_branch(top, deadline) != branch:
        gitcmd.git(top, "switch", "-q", branch, deadline=deadline)
    # 멈춘 뒤 새로 저장한 commit 이 검토 없이 함께 올라가지 않게 한다.
    stop = _resume_unreviewed(top, branch, state, deadline)
    if stop is not None:
        return _review_stopped(top, stop, deadline, progress)
    local = gitcmd.git(top, "rev-parse", branch, deadline=deadline).strip()
    if _remote_tip(top, branch, deadline) == local:
        state["pushed_sha"] = local
        # 기능 폴더 밖 수정의 동의는 실행마다 받으므로 push 뒤 이어 갈 때도 경계를 다시 본다.
        stop = _precheck(top, branch, state, deadline, progress)
        if stop is not None:
            return _stopped(stop, progress)
        answer = _ask_github(top, full, branch, state, deadline, progress)
        if answer == "merged":
            return _cleanup(top, branch, state, deadline, progress)
        if answer == "conflict":
            return _on_conflict(top, full, branch, state, deadline, progress)
        return answer
    return _github_merge(top, full, branch, state, deadline, progress)


def upload(repo, task=None, title=None, close=(), resume=False, allow_other_owner=False, feature=None,
           intake=False, reviewed=None):
    """승인받은 작업을 GitHub 공유 코드에 올린다. 예외를 failed 로 바꾸는 곳은 여기 하나다.

    reviewed 는 review-page 가 돌려준 확인값이다. 기능 이전(intake)은 확인하지 않는다. --continue 는 확인값 대신
    첫 실행이 확인을 통과할 때 상태 파일에 적어 둔 commit 목록과 대조한다.
    """
    deadline = gitcmd.Deadline(INTAKE_UPLOAD_SECONDS if intake else SAVE_SECONDS)
    progress = {"top": None, "stashed": False, "merge_started": False, "pushed": False, "excluded": []}
    try:
        top = locate(Path(repo))
        if top is not None and shared_repo.repo_kind(top) == "shared":
            progress["shared"] = True
            payload = _upload_shared(top, task, title, list(close), resume, feature, intake, deadline, progress,
                                     reviewed)
        else:
            payload = _upload(Path(repo), task, title, list(close), resume, deadline, progress, allow_other_owner,
                              reviewed)
    except UploadStop as exc:
        payload = _upload_result("failed", MSG_FAILED, str(exc), progress)
    except AuthorMissing:
        payload = _upload_result("needs-author", MSG_NEEDS_AUTHOR, AUTHOR_DETAIL, progress)
    except rules.RulesError as exc:
        payload = _upload_result("failed", MSG_RULES, rules.failure_detail(exc), progress)
    except gitcmd.CommandTimeout as exc:
        payload = _upload_result("failed", MSG_TIMEOUT, f"제한 시간을 넘겨 멈췄다. 한 번만 다시 실행하라. {exc}",
                                 progress)
        _abort_own_merge(progress)
    except gitcmd.ToolMissing as exc:
        payload = _upload_result("failed", MSG_FAILED, f"{exc}. 개발자에게 kw_install 을 다시 실행하라고 안내하라.",
                                 progress)
    except gitcmd.GitError as exc:
        payload = _upload_result("failed", MSG_FAILED,
                                 f"명령이 실패했다. 출력을 읽고 원인을 처리한 뒤 다시 실행하라. {exc}", progress)
    except Exception as exc:  # noqa: BLE001 — 스킬은 어떤 경우에도 JSON 을 받아야 한다
        payload = _upload_result("failed", MSG_FAILED, f"예상하지 못한 오류다: {exc.__class__.__name__}: {exc}",
                                 progress)
    note = " ".join(filter(None, [progress.get("note"), _restore_after_upload(progress, payload["status"] == "uploaded")]))
    if note:
        payload["detail"] = f"{payload['detail']} {note}".strip()
    if progress.get("shared"):
        payload.setdefault("reason", "")
        payload.setdefault("closed_prs", progress.get("closed_prs", []))
    if payload["status"] == "uploaded" and progress["top"] is not None:
        copy_note = _remove_copy_note(progress["top"])
        if copy_note:
            payload["detail"] = f"{payload['detail']} {copy_note}".strip()
    return payload


def _upload_result(status, message, detail, progress):
    return {"status": status, "pushed": progress["pushed"], "excluded": progress["excluded"],
            "message": message, "detail": detail}


def _abort_own_merge(progress):
    """시간 초과 때 이번 실행이 시작한 merge 만 취소한다. --continue 가 이어받은 merge 는 개발자의 해결이 담겨 있다."""
    top = progress["top"]
    if top is None or not progress["merge_started"]:
        return
    try:
        if (git_dir(top, timeout=ABORT_SECONDS) / "MERGE_HEAD").exists():
            gitcmd.git(top, "merge", "--abort", timeout=ABORT_SECONDS, check=False)
    except Exception:  # noqa: BLE001 — 취소하지 못하면 다음 commit 이 merge 중이라고 알린다
        pass


def _restore_after_upload(progress, uploaded):
    """치운 수정을 되돌린다. merge 가 진행 중이면 그 수정이 merge 에 섞이지 않도록 stash 에 남긴다."""
    top = progress["top"]
    if top is None or not progress["stashed"]:
        return ""
    try:
        if (git_dir(top, timeout=ABORT_SECONDS) / "MERGE_HEAD").exists():
            return ""
        branch = progress.get("branch")
        if not uploaded and branch and current_branch(top) != branch and _ref_exists(top, f"refs/heads/{branch}",
                                                                                         None):
            # 중간에 멈추면 main 에는 작업 브랜치의 파일이 없을 수 있다. stash 를 만든 작업 브랜치로 돌아가 되돌린다.
            gitcmd.git(top, "switch", "-q", branch, timeout=ABORT_SECONDS)
        return restore_upload_stash(top, timeout=ABORT_SECONDS) or ""
    except Exception as exc:  # noqa: BLE001
        return f"{UPLOAD_STASH} stash 를 되돌리지 못했다. git stash list 로 확인하라. {exc}"


def unreviewed(top, feature, reviewed, deadline, branch=None):
    """올릴 내용이 검토 화면에 보인 내용과 다르면 멈출 결과를, 같으면 None 을 돌려준다. 첫 push 바로 앞에서 실행한다."""
    import review_page  # 맨 위에서 불러오면 두 파일이 서로를 기다린다

    status = review_page.check_reviewed(top, feature, reviewed, deadline, branch=branch)
    return None if status is None else review_page.review_stop(status)


def _review_snapshot(top, branch, deadline):
    """검토 확인을 통과한 지금 올릴 commit 과 branch 끝의 파일 내용(tree)이다.

    GitHub 의 코드를 들여온 합치기 commit 만 뺀다(review_page.reviewable_commits 와 같은 규칙).
    상태 파일에 적어 두고 upload --continue 가 push 하기 전에 대조한다.
    """
    import review_page  # 맨 위에서 불러오면 두 파일이 서로를 기다린다

    main = [REMOTE_REF] if _ref_exists(top, REMOTE_REF, deadline) else []
    return {"commits": review_page.review_shas(top, branch, main, deadline),
            "tree": gitcmd.git(top, "rev-parse", f"{branch}^{{tree}}", deadline=deadline).strip()}


def _resume_unreviewed(top, branch, state, deadline):
    """upload --continue 가 올릴 내용이 검토 확인을 통과한 때와 같은지 본다. 같으면 None, 다르면 멈출 결과다.

    지금 올릴 commit 이 모두 그때 올릴 commit 이면 같다. GitHub 최신 코드를 합치거나 충돌을 풀며 생긴 합치기 commit
    (GitHub 쪽 이름에서 닿는 부모가 있는 합치기 commit)과 GitHub main 에 이미 있는 commit 은 범위에서 빠진다. 파일 내용이 그때와 같거나 표식 파일만 다른 것도 같다고 본다
    (check_reviewed 와 같은 규칙). 기능 이전은 이전 절차의 확인 질문으로 승인을 받으므로 보지 않는다.
    """
    import review_page  # 맨 위에서 불러오면 두 파일이 서로를 기다린다

    if state.get("intake"):
        return None
    snapshot = state.get("reviewed")
    if not isinstance(snapshot, dict):
        return review_page.review_stop("needs-review")
    now = _review_snapshot(top, branch, deadline)
    if set(now["commits"]) <= set(snapshot.get("commits") or []):
        return None
    if now["tree"] == snapshot.get("tree") or review_page._marker_only(top, snapshot.get("tree"), now["tree"], deadline):
        return None
    return review_page.review_stop("review-stale")


def _review_stopped(top, stop, deadline, progress):
    """upload 가 검토 확인에서 멈춘 결과다. 이어서 할 업로드가 아니므로 상태 파일을 지운다."""
    _state_path(top, deadline).unlink(missing_ok=True)
    return _upload_result(stop["status"], stop["message"], stop["detail"], progress)


def _full_name(top):
    owner, name = parse_remote(origin_url(top) or "") or ("", "")
    return f"{owner}/{name}"


def _upload(repo, task, title, close, resume, deadline, progress, allow_other_owner, reviewed=None):
    top = locate(repo)
    if top is None or not is_feature_repo(top):
        return _upload_result("failed", MSG_NOT_FEATURE, "표식 파일이 없는 폴더다.", progress)
    progress["top"] = top
    if not origin_url(top):
        raise UploadStop("origin 이 없다. prepare-upload 를 먼저 실행하라.")
    other = other_owner_url(top, deadline)
    if other and not allow_other_owner:
        return _upload_result("other-owner", MSG_OTHER_OWNER, OTHER_OWNER_DETAIL.format(url=other), progress)
    full = _full_name(top)
    state_path = _state_path(top, deadline)
    if resume:
        if not state_path.exists():
            raise UploadStop("이어서 할 업로드가 없다. upload --task --title 로 다시 실행하라.")
        state = json.loads(state_path.read_text(encoding="utf-8"))
        progress["stashed"] = True  # 첫 실행이 남긴 stash 가 있으면 끝날 때 되돌린다
        return _resume(top, full, state, deadline, progress)
    if task is None or not title:
        raise UploadStop("--task 와 --title 이 필요하다.")
    gitcmd.git(top, "fetch", "-q", "origin", deadline=deadline, check=False)
    _abort_legacy_main_merge(top, deadline, progress)
    if sync_merge_in_progress(top, deadline):
        raise UploadStop(SYNC_MERGE_DETAIL)
    if (git_dir(top, deadline) / "MERGE_HEAD").exists():
        raise UploadStop("앞선 merge 가 진행 중이다. 풀고 git add 한 뒤 upload --continue 를 실행하라.")
    state = {"task": task, "title": title, "close": close}
    _save_state(top, state, deadline)
    recover(top, deadline)
    restored = restore_upload_stash(top, deadline) or ""
    progress["note"] = " ".join(filter(None, [progress.get("note"), restored]))
    data = rules.load(RULES_PATH)
    excluded = stage(top, data, deadline)
    progress["excluded"] = excluded
    staged = has_staged_changes(top, deadline)
    branch = _work_branch_for_upload(top, deadline) if (staged or unpushed(top, deadline)) else None
    if staged:
        ensure_author(top, deadline)
        commit(top, title, excluded, deadline)
    if not unpushed(top, deadline):
        state_path.unlink()
        return _upload_result("nothing", with_notes(MSG_NO_UPLOAD, excluded), "", progress)
    # 남은 변경을 commit 한 뒤에 확인한다. 그 commit 도 함께 올라가기 때문이다.
    stop = unreviewed(top, None, reviewed, deadline)
    if stop is not None:
        return _review_stopped(top, stop, deadline, progress)
    state["reviewed"] = _review_snapshot(top, branch or "HEAD", deadline)
    _stash_leftovers(top, deadline, progress)
    state["branch"] = progress["branch"] = branch
    _save_state(top, state, deadline)
    if not _ref_exists(top, REMOTE_REF, deadline):
        # 빈 레포에 다른 브랜치를 먼저 올리면 GitHub 가 그 브랜치를 기본 브랜치로 정한다.
        gitcmd.git(top, "push", "-q", "-u", "origin", BRANCH, deadline=deadline)
        gitcmd.git(top, "fetch", "-q", "origin", deadline=deadline)
        progress["pushed"] = True
    if branch is None:
        state_path.unlink()
        return _upload_result("uploaded", with_notes(MSG_UPLOADED, excluded), "", progress)
    return _github_merge(top, full, branch, state, deadline, progress)


def _upload_shared(top, task, title, close, resume, feature, intake, deadline, progress, reviewed=None):
    """공유 레포 upload 다. 그 기능의 작업 branch 를 「GitHub 에서 merge」로 올린다."""
    progress["top"] = top
    full = _full_name(top)
    state_path = _state_path(top, deadline)
    if resume:
        if not state_path.exists():
            raise UploadStop("이어서 할 업로드가 없다. upload --task --title --feature 로 다시 실행하라.")
        state = json.loads(state_path.read_text(encoding="utf-8"))
        state["feature"] = state.get("feature") or _kw_feature(top, state.get("branch") or "", deadline)
        if state.get("intake"):
            deadline.seconds = INTAKE_UPLOAD_SECONDS
        progress["stashed"] = True  # 첫 실행이 남긴 stash 가 있으면 끝날 때 되돌린다
        return _resume(top, full, state, deadline, progress)
    if task is None or not title:
        raise UploadStop("--task 와 --title 이 필요하다.")
    gitcmd.git(top, "fetch", "-q", "origin", deadline=deadline, check=False)
    if not shared_repo.supported(top):
        return _upload_result("unsupported", MSG_UNSUPPORTED, "", progress)
    status = shared_repo.feature_status(top, feature) if feature else "invalid"
    if status == "invalid" or (intake and status != "new"):
        return _upload_result("invalid-feature", MSG_INVALID_FEATURE, "", progress)
    if (git_dir(top, deadline) / "MERGE_HEAD").exists():
        raise UploadStop("앞선 merge 가 진행 중이다. 풀고 git add 한 뒤 upload --continue 를 실행하라.")
    pending = pending_filter(top, deadline)
    progress["closed_prs"] = pending["closed_prs"]
    try:
        branch = feature_branch(top, feature, exclude=pending["excluded"], deadline=deadline)
    except BranchChoiceError as exc:
        raise UploadStop(str(exc)) from exc
    if branch and not intake and is_intake_branch(top, branch, deadline):
        raise UploadStop(INTAKE_ONLY_DETAIL.format(branch=branch))
    current = current_branch(top, deadline)
    # 검토 요청 대기 branch 에는 commit 하지 않는다.
    now = _kw_feature(top, current, deadline) if current and current not in pending["excluded"] else ""
    state = {"task": task, "title": title, "close": close, "feature": feature, "intake": intake}
    recover(top, deadline)
    restored = restore_upload_stash(top, deadline) or ""
    progress["note"] = " ".join(filter(None, [progress.get("note"), restored]))
    if now == feature:
        excluded, _ = stage(top, rules.load(RULES_PATH), deadline, scope=(feature, intake))
        progress["excluded"] = excluded
        if has_staged_changes(top, deadline):
            ensure_author(top, deadline)
            commit(top, title, excluded, deadline)
    elif now:
        left = [p for p in shared_repo.worktree_paths(top, deadline)
                if shared_repo.allowed(p, now) or shared_repo.feature_of(p) is None]
        if left:
            raise UploadStop(f"{now} 기능에 commit 하지 않은 변경이 있다: {', '.join(left)}. 그 기능을 먼저 commit 하라.")
    if branch is None:
        raise UploadStop(f"{feature} 기능의 작업 branch 가 없어 올릴 commit 이 없다.")
    if not _count(top, f"{REMOTE_REF}..{branch}", deadline):
        return _upload_result("nothing", with_notes(MSG_NO_UPLOAD, progress["excluded"]), "", progress)
    # 기능 이전은 이전 절차의 확인 질문으로 승인을 받으므로 확인하지 않는다.
    stop = None if intake else unreviewed(top, feature, reviewed, deadline, branch=branch)
    if stop is not None:
        return _review_stopped(top, stop, deadline, progress)
    if not intake:
        state["reviewed"] = _review_snapshot(top, branch, deadline)
    _stash_leftovers(top, deadline, progress)
    if current_branch(top, deadline) != branch:
        gitcmd.git(top, "switch", "-q", branch, deadline=deadline)
    state["branch"] = progress["branch"] = branch
    _save_state(top, state, deadline)
    return _github_merge(top, full, branch, state, deadline, progress)


def _main_worktree(top, deadline):
    out = gitcmd.git(top, "worktree", "list", "--porcelain", deadline=deadline)
    first = next(line for line in out.splitlines() if line.startswith("worktree "))
    return Path(first[len("worktree "):])


# 패키지 설치가 만드는 폴더다. 안의 파일은 다시 설치하면 생기므로 정리 판정에서 뺀다.
DEPENDENCY_DIRS = ("node_modules", ".venv", "venv", "__pycache__", ".pytest_cache")


def _ignored(top, deadline):
    out = gitcmd.git_z(top, "status", "--porcelain", "-z", "--ignored", "--untracked-files=all", deadline=deadline)
    return [entry[3:] for entry in out if entry.startswith("!! ")]


def _dependency(path):
    return any(part in DEPENDENCY_DIRS for part in path.split("/")[:-1])


def remove_copy(top, deadline=None):
    """사본 작업 폴더를 정리하고 detail 에 붙일 문장을 돌려준다. 원래 작업 폴더이면 빈 문자열이다."""
    top = Path(top)
    own, common = _git_dirs(top, deadline)
    if own == common:
        return ""
    left = shared_repo.worktree_paths(top, deadline)
    if left:
        return f"사본 작업 폴더 {top} 에 commit 하지 않은 변경이 있어 지우지 않았다: {', '.join(left)}"
    listing = gitcmd.git(top, "stash", "list", "--format=%gs", deadline=deadline)
    if any(line.endswith(f": {upload_stash_name(top, deadline)}") for line in listing.splitlines()):
        return f"사본 작업 폴더 {top} 가 남긴 {UPLOAD_STASH} stash 가 있어 지우지 않았다. git stash list 로 확인하라."
    data = rules.load(RULES_PATH)
    ignored = _ignored(top, deadline)
    risky = [path for path in ignored if not _dependency(path) and (top / path).is_file()
             and _judge(top, data, path) is not None]
    if risky:
        return f"사본 작업 폴더 {top} 에 비밀값·데이터 파일이 남아 지우지 않았다: {', '.join(risky)}"
    original = _main_worktree(top, deadline)
    code, out, err = gitcmd.git_try(original, "worktree", "remove", str(top), deadline=deadline)
    if code != 0:
        return f"사본 작업 폴더 {top} 를 지우지 못해 폴더가 남아 있다: {(err or out).strip()}"
    gitcmd.git(original, "worktree", "prune", deadline=deadline)
    return f"사본 작업 폴더를 지우며 무시된 파일 {len(ignored)}개도 함께 지웠다." if ignored else ""


def _remove_copy_note(top):
    try:
        return remove_copy(top, gitcmd.Deadline(ABORT_SECONDS * 4))
    except Exception as exc:  # noqa: BLE001 — 정리 실패가 업로드 결과를 바꾸지 않게 한다
        return f"사본 작업 폴더를 정리하지 못했다: {exc}"


def add_copy(repo, feature, summary):
    """원래 작업 폴더 옆에 <레포 폴더 이름>-<기능> 사본 작업 폴더를 만들고 그 기능 branch 를 체크아웃한다."""
    deadline = gitcmd.Deadline(SAVE_SECONDS)
    try:
        top = locate(Path(repo))
        if top is None or shared_repo.repo_kind(top) != "shared":
            return _shared_failed(MSG_FAILED, "공유 대시보드 레포가 아니다.")
        if shared_repo.feature_status(top, feature) == "invalid":
            return {"status": "invalid-feature", "reason": "", "message": MSG_INVALID_FEATURE, "detail": ""}
        original = _main_worktree(top, deadline)
        path = original.parent / f"{original.name}-{feature}"
        if path.exists():
            return _shared_failed(MSG_FAILED, f"{path} 가 이미 있다. 그 폴더에서 이어서 작업하라.")
        gitcmd.git(top, "fetch", "-q", "origin", deadline=deadline)
        branch = feature_branch(top, feature, exclude=pending_filter(top, deadline)["excluded"], deadline=deadline)
        if branch:
            gitcmd.git(top, "worktree", "add", "-q", str(path), branch, deadline=deadline)
        else:
            branch = SHARED_BRANCH.format(feature=feature, login=gitcmd.gh_login(deadline), summary=summary)
            gitcmd.git(top, "worktree", "add", "-q", "--no-track", "-b", branch, str(path), REMOTE_REF,
                       deadline=deadline)
            gitcmd.git(top, "config", f"branch.{branch}.kwFeature", feature, deadline=deadline)
        return {"status": "created", "path": str(path), "branch": branch, "reason": "", "message": "",
                "detail": ""}
    except BranchChoiceError as exc:
        return _shared_failed(MSG_FAILED, str(exc))
    except (gitcmd.GitError, gitcmd.CommandTimeout, gitcmd.ToolMissing) as exc:
        return _shared_failed(MSG_FAILED, COMMAND_DETAIL.format(exc=exc))


def plain_changes(top, data, deadline):
    """남은 변경 중 규칙 해당 파일과 설계 문서를 뺀 경로다. 이 변경이 있으면 먼저 commit 해야 한다."""
    trees = _intake_trees(top, deadline)
    return [path for path in changed_paths(top, deadline)
            if not path.startswith(DESIGN_DOCS) and pr_file_verdict(top, data, path, deadline, trees) is None]


def _enter_shared_pr_branch(top, branch, deadline, notes):
    """공유 레포에서 PR 로 올릴 기능 branch 로 옮긴다. 검사를 통과한 뒤에만 실행한다."""
    if (git_dir(top, deadline) / "MERGE_HEAD").exists():
        # 풀지 못한 충돌은 PR 에서 AX팀이 푼다.
        gitcmd.git(top, "merge", "--abort", deadline=deadline)
        notes.append("진행 중이던 merge 를 취소했다.")
    if current_branch(top, deadline) != branch:
        gitcmd.git(top, "switch", "-q", branch, deadline=deadline)


def _drop_upload_state(top, branch, deadline):
    """이번 PR branch 의 끊긴 upload 상태만 지운다. 다른 기능의 상태는 그 upload 를 이어 가도록 남긴다."""
    path = _state_path(top, deadline)
    try:
        owner = json.loads(path.read_text(encoding="utf-8")).get("branch")
    except (OSError, ValueError, AttributeError):
        return
    if owner == branch:
        path.unlink(missing_ok=True)


def _feature_pr_stop(top, allow_other_owner, deadline):
    """기능 레포에서 PR 을 열 수 없으면 그 결과를, 열 수 있으면 None 을 돌려준다."""
    branch = current_branch(top, deadline) or ""
    if not branch.startswith(WORK_PREFIXES):
        return _shared_failed(MSG_FAILED, f"지금 branch({branch or 'HEAD'})가 작업 branch 가 아니라 검토 요청을 올리지 않았다.")
    if not _ref_exists(top, REMOTE_REF, deadline):
        return _shared_failed(MSG_FAILED, "GitHub 에 main 이 없다. 첫 업로드를 먼저 하라.")
    if plain_changes(top, rules.load(RULES_PATH), deadline):
        return _shared_failed(MSG_FAILED, "commit 하지 않은 변경이 있다. 먼저 commit 하라.")
    url = None if allow_other_owner else other_owner_url(top, deadline)
    if url:
        return {"status": "other-owner", "reason": "", "message": MSG_OTHER_OWNER,
                "detail": OTHER_OWNER_DETAIL.format(url=url)}
    return None


def _after_shared_pr(top, branch, deadline, notes):
    # 같은 기능의 다음 수정이 PR branch 에 쌓이지 않게 한다.
    code, out, err = gitcmd.git_try(top, "switch", "-q", "--detach", REMOTE_REF, deadline=deadline)
    if code != 0:
        notes.append(f"HEAD 를 GitHub main 으로 떼어 두지 못해 {branch} 에 남아 있다. 다음 수정 전에 "
                     f"switch-feature 로 새 작업 branch 를 만들어라. {(err or out).strip()}")


def _after_feature_pr(top, branch, deadline, notes):
    # 이 branch 가 남으면 다음 작업이 PR branch 에 쌓이거나 upload 가 main 에 merge 한다. commit 은 GitHub 에 있다.
    code, out, err = gitcmd.git_try(top, "switch", "-q", BRANCH, deadline=deadline)
    if code == 0:
        code, out, err = gitcmd.git_try(top, "branch", "-q", "-D", branch, deadline=deadline)
    if code != 0:
        notes.append(f"main 으로 옮겨 {branch} 를 지우지 못했다. 다음 작업 전에 처리하라. {(err or out).strip()}")


def open_pr(repo, feature, title, body_file, allow_other_owner=False, reviewed=None):
    """개발자가 요청한 작업을 검토 요청(PR)으로 올린다. main 에는 merge 하지 않는다.

    reviewed 는 review-page 가 돌려준 확인값이다. 검토한 내용과 다르면 push 하지 않는다.
    """
    deadline = gitcmd.Deadline(SAVE_SECONDS)
    try:
        top = locate(Path(repo))
        shared = top is not None and shared_repo.repo_kind(top) == "shared"
        if top is None or not (shared or is_feature_repo(top)):
            return _shared_failed(MSG_FAILED, "공유 대시보드 레포나 기능 레포가 아니다.")
        notes = []
        if shared:
            if not feature:
                return _shared_failed(MSG_FAILED, "공유 대시보드 레포에서는 --feature 가 필요하다.")
            branch = feature_branch(top, feature, exclude=pending_filter(top, deadline)["excluded"],
                                    deadline=deadline)
            if branch is None:
                return _shared_failed(MSG_FAILED, f"{feature} 기능의 작업 branch 가 없어 검토 요청을 올리지 않았다.")
        else:
            stop = _feature_pr_stop(top, allow_other_owner, deadline)
            if stop is not None:
                return stop
            branch = current_branch(top, deadline)
        hits = pr_content_hits(top, REMOTE_REF, branch, deadline)
        if hits:
            return _shared_failed(MSG_FAILED, f"올릴 commit 에 비밀값·데이터 파일이 있어 push 하지 않았다: {', '.join(hits)}. "
                                              "그 파일을 고치는 commit 을 저장 스크립트로 만든 뒤 다시 실행하라.")
        stop = unreviewed(top, feature if shared else None, reviewed, deadline, branch=branch)
        if stop is not None:
            return stop
        if shared:
            _enter_shared_pr_branch(top, branch, deadline, notes)
        gitcmd.git(top, "push", "-q", "origin", branch, deadline=deadline)
        out = gitcmd.gh("pr", "create", "-R", _full_name(top), "--base", BRANCH, "--head", branch, "--title", title,
                        "--body-file", str(body_file), "--assignee", "@me", deadline=deadline)
        url = (out.strip().splitlines() or [""])[-1]
        # PR 은 이미 열렸으므로 아래 단계가 실패해도 결과는 pr-opened 로 두고 detail 에 적는다.
        _drop_upload_state(top, branch, deadline)
        gitcmd.git_try(top, "fetch", "-q", "origin", deadline=deadline)
        (_after_shared_pr if shared else _after_feature_pr)(top, branch, deadline, notes)
        restored = restore_upload_stash(top, deadline)
        if restored:
            notes.append(restored)
        notes.append(_remove_copy_note(top))
        return {"status": "pr-opened", "url": url, "reason": "", "message": MSG_PR_OPENED,
                "detail": " ".join(filter(None, notes))}
    except BranchChoiceError as exc:
        return _shared_failed(MSG_FAILED, str(exc))
    except rules.RulesError as exc:
        return _shared_failed(MSG_RULES, rules.failure_detail(exc))
    except (gitcmd.GitError, gitcmd.CommandTimeout, gitcmd.ToolMissing) as exc:
        return _shared_failed(MSG_FAILED, COMMAND_DETAIL.format(exc=exc))


BULLET = re.compile(r"^[-*]\s*(\[[ xX]?\]\s*)?")


def template_only(title, body):
    """본문에 제목과 양식(절 제목, 빈 항목, 안내 주석) 말고 적힌 내용이 없으면 참이다."""
    plain = title.split("] ", 1)[-1].strip()
    for line in HTML_COMMENT.sub("", body or "").splitlines():
        text = line.strip()
        if not text or text.startswith("#") or text == plain:
            continue
        if BULLET.sub("", text).strip():
            return False
    return True


def _leaked(top, data, deadline, keep=None):
    """GitHub 공유 코드에 올라간 파일 중 업로드 규칙에 해당하는 파일이다. keep 이 있으면 그 경로만 본다."""
    entries = []
    for entry in gitcmd.git_z(top, "ls-tree", "-r", "-z", "--format=%(objectname) %(path)", REMOTE_REF,
                              deadline=deadline):
        blob, path = entry.split(" ", 1)
        if keep is None or keep(path):
            entries.append((blob, path))
    judged = scan_history.judge_blobs(top, data, entries, deadline)
    return [_excluded(path, verdict[0], verdict[1]) for _, path, _, verdict in sorted(judged, key=lambda item: item[1])
            if verdict is not None]


def _contains_config(top, key, deadline):
    """git config 에 적힌 마지막 업로드 SHA 가 GitHub main 에 들어 있는가."""
    code, out, _ = gitcmd.git_try(top, "config", "--get", key, deadline=deadline)
    return code == 0 and bool(out.strip()) and _contains(top, out.strip(), deadline)


def _copies(top, deadline):
    out = gitcmd.git(top, "worktree", "list", "--porcelain", deadline=deadline)
    folders = [line[len("worktree "):] for line in out.splitlines() if line.startswith("worktree ")]
    return folders[1:]  # 첫 줄은 원래 작업 폴더다


def review_upload(repo, feature=None, intake=False):
    """업로드 뒤 점검에 쓸 사실을 모은다. 판단과 처리는 saving-work 스킬의 Claude 가 한다.

    공유 레포에서는 그 기능의 허용 경로와 [<기능>] 이슈만 본다. intake 이면 이전 허용 파일과 구조 파일도 본다.
    """
    deadline = gitcmd.Deadline(SAVE_SECONDS)
    payload = {"status": "failed", "uploaded": False, "leaked": [], "issues": [], "copies": [], "message": MSG_FAILED,
               "detail": ""}
    try:
        top = locate(Path(repo))
        shared = top is not None and shared_repo.repo_kind(top) == "shared"
        if shared and shared_repo.feature_status(top, feature or "") == "invalid":
            payload.update(message=MSG_INVALID_FEATURE, detail="--feature 가 없거나 기능 이름으로 쓸 수 없다.")
            return payload
        if top is None or not (shared or is_feature_repo(top)):
            payload.update(message=MSG_NOT_FEATURE, detail="표식 파일이 없는 폴더다.")
            return payload
        parsed = parse_remote(origin_url(top) or "")
        if parsed is None:
            payload["detail"] = "origin 주소에서 GitHub 레포 이름을 읽지 못했다."
            return payload
        gitcmd.git(top, "fetch", "-q", "origin", deadline=deadline)
        if shared:
            uploaded = _contains_config(top, LAST_UPLOAD.format(key=feature), deadline)
            prefix, issue = f"[{feature}] ", None
            extra = set(shared_repo.INTAKE_FILES) | set(shared_repo.STRUCTURE_FILES) if intake else set()
            keep = lambda path: shared_repo.allowed(path, feature) or path in extra  # noqa: E731
        else:
            local = gitcmd.git_try(top, "rev-parse", BRANCH, deadline=deadline)[1].strip()
            remote = gitcmd.git(top, "rev-parse", REMOTE_REF, deadline=deadline).strip()
            # 업로드 5단계가 PC 의 main 을 옮기지 못했으면 마지막 업로드 SHA 로 본다.
            uploaded = local == remote or _contains_config(top, LAST_UPLOAD.format(key="_feature"), deadline)
            prefix, issue, keep = f"[{parsed[1]}] ", read_marker(top).get("issue"), None
        me = gitcmd.gh("api", "user", "--jq", ".login", deadline=deadline).strip()  # 비어 있으면 내 이슈가 없다
        listed = json.loads(gitcmd.gh("issue", "list", "-R", "/".join(parsed), "--state", "open", "--json",
                                      "number,title,body,assignees,author", "--limit", "100", deadline=deadline) or "[]")
        payload.update(
            status="ok", message="",
            uploaded=uploaded,
            leaked=_leaked(top, rules.load(RULES_PATH), deadline, keep),
            copies=_copies(top, deadline),
            # ours: 플러그인이 만든 이슈다. 제목이 "[<레포 이름>] "(공유 레포는 "[<기능>] ")으로 시작하고 작성자가
            # 지금 gh 사용자다. 같은 접두어로 팀원이 만든 이슈를 지우거나 닫지 않기 위해서다.
            issues=[{"number": item["number"], "title": item["title"], "feature": str(item["number"]) == issue,
                     "ours": bool(me) and item["title"].startswith(prefix)
                             and (item.get("author") or {}).get("login") == me,
                     "template_only": template_only(item["title"], item.get("body")),
                     "no_assignee": not item.get("assignees"),
                     # 끝난 기능 이슈를 닫을지 묻는 대상이다(사용자 결정, 2026-11-16).
                     "assigned_to_me": bool(me) and any(a.get("login") == me for a in item.get("assignees") or [])}
                    for item in listed],
        )
    except Exception as exc:  # noqa: BLE001 — 스킬은 어떤 경우에도 JSON 을 받아야 한다
        payload["detail"] = f"점검하지 못했다: {exc.__class__.__name__}: {exc}"
    return payload


# ---- AX팀 변경 반영(기능 레포) ----
MSG_SYNCED = "AX팀 등이 GitHub 에 올린 변경을 지금 작업에 반영했습니다."
MSG_SYNC_NOTHING = "새로 반영할 변경이 없습니다."
MSG_SYNC_CONFLICT = "AX팀이 고친 코드와 지금 작업이 같은 줄을 고쳤습니다. 어느 쪽을 남길지 정리해 보겠습니다."
MSG_SYNC_ABORTED = ("AX팀이 고친 코드를 반영하다 같은 줄이 겹쳐 반영을 취소했습니다. 작업은 그대로 있습니다. "
                    "AX팀에 문의해 주세요.")
MSG_SYNC_FAILED = "AX팀이 고친 코드를 반영하지 못했습니다."
SYNC_CONFLICT_DETAIL = (
    "GitHub main 과 작업 branch 의 같은 줄이 겹쳐 merge 를 멈췄다. 충돌한 파일: {files}. saving-work 의 "
    "「AX팀 변경 반영」 절대로 풀고 git add 한 뒤 save_work.py sync-main --continue --repo <폴더> 를 실행하라. "
    "풀지 못하면 sync-main --abort 를 실행하라."
)


SYNC_STATE = "kiwoom-sync"


def sync_merge_in_progress(top, deadline=None):
    """진행 중 merge 가 sync-main 이 시작한 merge 인가. sync-main 은 merge 를 시작할 때 표식 파일을 남긴다."""
    gdir = git_dir(top, deadline)
    return (gdir / "MERGE_HEAD").exists() and (gdir / SYNC_STATE).exists()


def _is_ancestor(top, older, newer, deadline):
    return gitcmd.git_try(top, "merge-base", "--is-ancestor", older, newer, deadline=deadline)[0] == 0


def align_main(top, deadline=None):
    """HEAD 가 main 이 아닐 때 뒤처진 PC 의 main 을 GitHub main 으로 옮긴다. 다른 작업 폴더의 main 은 건드리지 않는다."""
    if current_branch(top, deadline) == BRANCH or not _ref_exists(top, REMOTE_REF, deadline):
        return
    code, out, _ = gitcmd.git_try(top, "rev-parse", "--verify", "-q", f"refs/heads/{BRANCH}", deadline=deadline)
    old, new = out.strip(), gitcmd.git(top, "rev-parse", REMOTE_REF, deadline=deadline).strip()
    if code != 0 or old == new or not _is_ancestor(top, old, new, deadline) or not _main_free(top, deadline):
        return
    gitcmd.git(top, "update-ref", f"refs/heads/{BRANCH}", new, old, deadline=deadline)


def _sync_result(status, message, detail=""):
    return {"status": status, "message": message, "detail": detail.strip()}


def _sync_done(top, deadline):
    (git_dir(top, deadline) / SYNC_STATE).unlink(missing_ok=True)
    restored = restore_upload_stash(top, deadline) or ""
    align_main(top, deadline)
    return _sync_result("updated", MSG_SYNCED, restored)


def _sync_failed(top, deadline, detail):
    (git_dir(top, deadline) / SYNC_STATE).unlink(missing_ok=True)
    restored = restore_upload_stash(top, deadline) or ""
    return _sync_result("failed", MSG_SYNC_FAILED, f"{detail} {restored}")


def _sync_rollback(progress):
    """stash 뒤 예외로 멈춘 sync-main 을 되돌린다. 시작한 merge 를 취소하고 치워 둔 수정을 작업 폴더로 돌려놓는다."""
    top = progress["top"]
    if top is None or not progress["stashed"]:
        return ""
    try:
        gdir = git_dir(top, timeout=ABORT_SECONDS)
        if (gdir / "MERGE_HEAD").exists():
            gitcmd.git(top, "merge", "--abort", timeout=ABORT_SECONDS, check=False)
        (gdir / SYNC_STATE).unlink(missing_ok=True)
        return restore_upload_stash(top, timeout=ABORT_SECONDS) or ""
    except Exception as exc:  # noqa: BLE001
        return f"{UPLOAD_STASH} stash 를 되돌리지 못했다. git stash list 로 확인하라. {exc}"


def _sync_start(top, deadline, progress, shared=False):
    gdir = git_dir(top, deadline)
    if shared and not (gdir / "MERGE_HEAD").exists():
        # 멈춘 upload 가 남긴 이 branch 의 상태다. 공유 레포는 3단계부터 다시 하므로 지운다.
        _drop_upload_state(top, current_branch(top, deadline), deadline)
    if (gdir / "MERGE_HEAD").exists() or (gdir / UPLOAD_STATE).exists():
        return _sync_result("failed", MSG_SYNC_FAILED, "진행 중인 merge 나 업로드가 있다. 그 작업을 먼저 끝내라.")
    (gdir / SYNC_STATE).unlink(missing_ok=True)  # 앞선 merge 를 git 으로 직접 끝냈으면 표식만 남는다
    import pr_review  # 맨 위에서 불러오면 두 파일이 서로를 기다린다

    if not shared and pr_review.review_number(current_branch(top, deadline)) is None:
        check_head(top, deadline)  # 공유 레포의 branch 는 sync_main 이 _shared_sync_refusal 로 먼저 본다
    gitcmd.git(top, "fetch", "-q", "origin", deadline=deadline)
    if not _ref_exists(top, REMOTE_REF, deadline) or _is_ancestor(top, REMOTE_REF, "HEAD", deadline):
        return _sync_result("nothing", MSG_SYNC_NOTHING)
    fast_forward = _is_ancestor(top, "HEAD", REMOTE_REF, deadline)
    if not fast_forward and current_branch(top, deadline) == BRANCH:
        return _sync_result("failed", MSG_SYNC_FAILED,
                            "PC 의 main 에 GitHub 에 없는 commit 이 있다. main 에서는 merge 하지 않는다.")
    # 검사에서 빠져 commit 되지 않은 수정을 merge 동안 치워 둔다. upload 와 같은 stash 다.
    _stash_leftovers(top, deadline, progress)
    if fast_forward:
        code, out, err = gitcmd.git_try(top, "merge", "-q", "--ff-only", REMOTE_REF, deadline=deadline)
        if code != 0:
            return _sync_failed(top, deadline, f"fast-forward 하지 못했다. {(err or out).strip()}")
        return _sync_done(top, deadline)
    ensure_author(top, deadline)
    (gdir / SYNC_STATE).write_text("", encoding="utf-8")
    code, out, err = gitcmd.git_try(top, "merge", "--no-edit", REMOTE_REF, deadline=deadline)
    if code == 0:
        return _sync_done(top, deadline)
    files = _unmerged(top, deadline)
    if files:
        # 치워 둔 수정은 --continue 나 --abort 가 끝날 때 되돌린다.
        progress["stashed"] = False
        return _sync_result("conflict", MSG_SYNC_CONFLICT, SYNC_CONFLICT_DETAIL.format(files=", ".join(files)))
    if (gdir / "MERGE_HEAD").exists():
        gitcmd.git(top, "merge", "--abort", deadline=deadline, check=False)
    return _sync_failed(top, deadline, f"git merge 실패: {(err or out).strip()}")


def _sync_continue(top, deadline, shared=False):
    if not sync_merge_in_progress(top, deadline):
        return _sync_result("failed", MSG_SYNC_FAILED, "이어서 끝낼 sync-main 의 merge 가 없다.")
    files = _unmerged(top, deadline)
    if files:
        return _sync_result("conflict", MSG_SYNC_CONFLICT, SYNC_CONFLICT_DETAIL.format(files=", ".join(files)))
    resolved = _merge_resolved(top, deadline)
    marked = _conflict_marked(resolved)
    if marked:
        return _sync_result("conflict", MSG_SYNC_CONFLICT,
                            f"충돌 표시 줄이 남은 파일이 있다: {', '.join(marked)}. 풀고 git add 한 뒤 다시 실행하라.")
    data = rules.load(RULES_PATH)
    feature = _kw_feature(top, current_branch(top, deadline), deadline) if shared else ""

    def judged(path, raw):
        # 공유 레포는 _shared_judge 와 같이 이번 기능의 설명 문서를 뺀다. commit 될 인덱스 내용으로 본다.
        if shared and shared_repo.is_feature_doc(path, feature) and len(raw) <= rules_max_bytes(data):
            return None
        return rules.judge(data, path, len(raw), lambda: raw)

    found = [path for path, raw in resolved if judged(path, raw) is not None]
    if found:
        return _sync_result("failed", MSG_SYNC_FAILED,
                            f"검사에서 빠질 파일이 merge 결과에 있어 commit 하지 않았다: {', '.join(found)}. 비밀값과 "
                            "데이터를 코드에서 빼고 git add 한 뒤 sync-main --continue 를 다시 실행하라.")
    ensure_author(top, deadline)
    gitcmd.git(top, "commit", "-q", "--no-edit", deadline=deadline)
    return _sync_done(top, deadline)


def _sync_abort(top, deadline):
    if not sync_merge_in_progress(top, deadline):
        return _sync_result("failed", MSG_SYNC_FAILED, "취소할 sync-main 의 merge 가 없다.")
    gitcmd.git(top, "merge", "--abort", deadline=deadline)
    (git_dir(top, deadline) / SYNC_STATE).unlink(missing_ok=True)
    restored = restore_upload_stash(top, deadline) or ""
    return _sync_result("aborted", MSG_SYNC_ABORTED, restored)


def _shared_sync_refusal(top, deadline):
    """공유 레포에서 sync-main 을 쓸 수 없는 branch 이면 그 이유를, 쓸 수 있으면 "" 를 돌려준다."""
    if not shared_repo.supported(top):
        return "지원하지 않는 공유 레포 구조라 sync-main 을 쓰지 않는다."
    current = current_branch(top, deadline)
    if not current:
        return "분리된 HEAD(detached)에서는 sync-main 을 쓰지 않는다. 작업 branch 로 옮겨라."
    if current == BRANCH:
        return "공유 레포의 main 에서는 sync-main 을 쓰지 않는다. switch-feature 로 작업 branch 로 옮겨라."
    if is_intake_branch(top, current, deadline):
        return "기능 이전 branch 에서는 sync-main 을 쓰지 않는다. 기능 이전 절차를 따르라."
    return ""


def sync_main(repo, mode=None):
    """기능 레포나 공유 레포의 작업·리뷰 branch 에 GitHub main 을 반영한다. mode 는 None·'continue'·'abort' 다. 예외는 failed 로 바꾼다."""
    deadline = gitcmd.Deadline(SAVE_SECONDS)
    progress = {"top": None, "stashed": False}
    try:
        top = progress["top"] = locate(Path(repo))
        shared = top is not None and shared_repo.repo_kind(top) == "shared"
        if top is None or not (shared or is_feature_repo(top)):
            return _sync_result("failed", MSG_NOT_FEATURE, "기능 레포나 공유 레포가 아니다.")
        refusal = _shared_sync_refusal(top, deadline) if shared else ""
        if refusal:
            return _sync_result("failed", MSG_SYNC_FAILED, refusal)
        if mode == "continue":
            return _sync_continue(top, deadline, shared)
        if mode == "abort":
            return _sync_abort(top, deadline)
        return _sync_start(top, deadline, progress, shared)
    except BranchChoiceError as exc:
        result = _sync_result("failed", MSG_SYNC_FAILED, str(exc))
    except AuthorMissing:
        result = _sync_result("failed", MSG_NEEDS_AUTHOR, AUTHOR_DETAIL)
    except rules.RulesError as exc:
        result = _sync_result("failed", MSG_RULES, rules.failure_detail(exc))
    except gitcmd.CommandTimeout as exc:
        result = _sync_result("failed", MSG_SYNC_FAILED, f"제한 시간을 넘겨 멈췄다. 한 번만 다시 실행하라. {exc}")
    except gitcmd.GitError as exc:
        result = _sync_result("failed", MSG_SYNC_FAILED, COMMAND_DETAIL.format(exc=exc))
    except Exception as exc:  # noqa: BLE001 — 스킬은 어떤 경우에도 JSON 을 받아야 한다
        result = _sync_result("failed", MSG_SYNC_FAILED, f"예상하지 못한 오류다: {exc.__class__.__name__}: {exc}")
    restored = _sync_rollback(progress)
    if restored:
        result["detail"] = f"{result['detail']} {restored}"
    return result


def ensure_history_guard(repo):
    """기능 레포와 공유 레포에 기록 삭제 차단 훅을 설치한다. 실패해도 명령은 이어 간다."""
    try:
        top = locate(Path(repo))
        if top is None or not (is_feature_repo(top) or shared_repo.repo_kind(top) == "shared"):
            return
        installed = history_guard.install(top)
    except Exception:  # noqa: BLE001 — 설치는 부가 단계다
        installed = False
    if not installed:
        print(history_guard.INSTALL_FAILED_NOTE, file=sys.stderr)


# 합친 commit 설명의 첫 줄이다. review_page 가 이 줄로 합친 commit 을 알아본다.
FOLD_SUBJECT = "올리기 전에 저장 기록을 하나로 합침"
FOLD_REDACTED = "(삭제됨)"
FOLD_BACKUP = "refs/kw-fold-backup"
MSG_FOLDED = "아직 올리지 않은 commit {count}개를 하나로 합쳤습니다. 중간에 지운 값은 이전 저장 기록에도 남지 않습니다."
MSG_FOLD_NOTHING = "하나로 합칠 저장 기록이 없습니다."
MSG_FOLD_FAILED = "저장 기록을 합치지 못했습니다. 원인을 확인해 이어서 처리합니다."
MSG_FOLD_REFUSED = {
    "merge-in-progress": "앞서 하던 반영이 끝나지 않아 저장 기록을 합치지 않았습니다.",
    "detached": "지금 작업 중인 branch 가 없어 저장 기록을 합치지 않았습니다.",
    "on-github": "이미 GitHub 에 올라간 commit 이 있어 저장 기록을 합치지 않았습니다.",
    "main-only": ("지금 작업과 따로 이 PC 에만 저장해 둔 작업이 있습니다. 합치면 그 작업을 잃을 수 있어 저장 기록을 "
                  "합치지 않았습니다."),
    "merged-main": ("검토 요청 작업에 팀이 함께 보는 main 의 최신 코드를 반영해 두었습니다. 합치면 다른 사람이 올린 내용까지 "
                    "이 작업에 섞이므로 저장 기록을 합치지 않았습니다."),
    "fetch-failed": "GitHub 에 이미 올라간 내용을 확인하지 못해 저장 기록을 합치지 않았습니다.",
}
FOLD_REFUSED_DETAIL = {
    "merge-in-progress": "MERGE_HEAD 가 있다. 진행 중인 merge 를 끝내거나 취소한 뒤 다시 실행하라.",
    "detached": "HEAD 가 분리되어 있다(detached). 작업 branch 로 옮긴 뒤 다시 실행하라.",
    "on-github": "합칠 범위의 commit 중 원격 branch 에 이미 있는 commit 이 있다: {shas}. 이미 올린 commit 은 다시 만들지 않는다.",
    "main-only": "로컬 main 에만 있는 commit 이 있다: {shas}. 합치면 main 을 옮기며 이 commit 을 잃으므로 합치지 않았다.",
    "merged-main": ("리뷰 branch 의 합칠 범위에 merge commit 이 있다: {shas}. 합치면 최신 main 의 변경이 내 commit 으로 섞이므로 "
                    "아무것도 옮기지 않았다."),
    "fetch-failed": "합치기 전에 GitHub 의 최신 상태를 받아 오지 못해 아무것도 옮기지 않았다. 잠시 뒤 한 번만 다시 실행하라. {why}",
}


def fold_lines(message):
    """합친 commit 의 설명이면 둘째 줄부터의 '<시간> <원래 첫 줄>' 목록을, 아니면 None 을 돌려준다."""
    lines = message.splitlines()
    if not lines or lines[0].strip() != FOLD_SUBJECT:
        return None
    return [line.strip() for line in lines[1:] if line.strip()]


def _fold_result(status, message, detail="", reason="", **extra):
    return {"status": status, "reason": reason, "message": message, "detail": detail, **extra}


def _fold_refused(reason, shas=(), why=""):
    detail = FOLD_REFUSED_DETAIL[reason].format(shas=", ".join(sha[:7] for sha in shas), why=why).strip()
    return _fold_result("refused", MSG_FOLD_REFUSED[reason], detail, reason)


def _rev_list(top, *args, deadline):
    return gitcmd.git(top, "rev-list", *args, deadline=deadline).split()


def _redact(text, redact):
    for word in redact:
        if word:
            text = text.replace(word, FOLD_REDACTED)
    return text


def _fold_message(top, spec, redact, deadline):
    """(합친 commit 의 설명, 줄 수, 가린 글자가 있었는지) 다. 앞서 합친 commit 은 그 안의 목록을 그대로 이어 쓴다.

    가리기는 원래 첫 줄에만 적용한다. 고정 첫 줄과 시간까지 바꾸면 review_page 가 합친 commit 으로 알아보지 못한다.
    """
    out = gitcmd.git(top, "log", "--reverse", "--no-merges", "--format=%cI%x1f%B%x1e", spec, "--", deadline=deadline)
    entries = []
    for record in out.split("\x1e"):
        if not record.strip():
            continue
        when, body = record.strip("\n").split("\x1f", 1)
        earlier = fold_lines(body)
        if earlier is None:
            entries.append((when, body.splitlines()[0].strip() if body.strip() else ""))
        else:
            entries += [tuple(line.split(" ", 1)) if " " in line else (line, "") for line in earlier]
    lines = [f"{when} {_redact(subject, redact)}" for when, subject in entries]
    # 합친 설명에는 둘째 줄부터의 본문이 없으므로, 범위 안 어느 commit 의 설명 전체(합치기 commit 포함)에든 가릴 글자가
    # 있으면 다시 만들어야 그 값이 이력에서 빠진다.
    words = [word for word in redact if word]
    full = gitcmd.git(top, "log", "--format=%B", spec, "--", deadline=deadline) if words else ""
    changed = any(word in full for word in words)
    return "\n".join([FOLD_SUBJECT, "", *lines]) + "\n", len(lines), changed


def _fold_moves(top, branch, tip, review, deadline):
    """(옮길 ref, 옮기기 전 위치, 옮길 곳) 목록과 main 에만 있는 commit 목록이다. 옮길 곳 None 은 합친 commit 이다."""
    moves = [(f"refs/heads/{branch}", tip, None)]
    main_ref = f"refs/heads/{BRANCH}"
    if review or shared_repo.repo_kind(top) == "shared" or branch == BRANCH or not _ref_exists(top, main_ref, deadline):
        return moves, []  # 공유 저장소와 리뷰 branch 에서는 로컬 main 을 건드리지 않는다
    main_tip = gitcmd.git(top, "rev-parse", main_ref, deadline=deadline).strip()
    remote = _ref_exists(top, REMOTE_REF, deadline)
    only_main = _rev_list(top, main_tip, f"^{tip}", *([f"^{REMOTE_REF}"] if remote else []), deadline=deadline)
    if only_main:
        return moves, only_main
    target = gitcmd.git(top, "rev-parse", REMOTE_REF, deadline=deadline).strip() if remote else None
    return moves + [(main_ref, main_tip, target)], []


def _fold(top, feature, redact, deadline):
    import pr_review  # 맨 위에서 불러오면 두 파일이 서로를 기다린다
    import review_page

    if (git_dir(top, deadline) / "MERGE_HEAD").exists():
        return _fold_refused("merge-in-progress")
    current = current_branch(top, deadline)
    if current is None:
        return _fold_refused("detached")
    if origin_url(top):
        # 이미 GitHub 에 올라간 commit 을 다시 만들지 않도록, 판단 직전에 GitHub 의 최신 상태를 받아 온다.
        try:
            code, out, err = gitcmd.git_try(top, "fetch", "-q", "origin", deadline=deadline)
        except gitcmd.CommandTimeout as exc:
            code, out, err = 1, "", str(exc)
        if code != 0:
            return _fold_refused("fetch-failed", why=(err or out).strip())
    ref, bases = review_page.upload_range(top, feature, deadline)
    branch = current if ref == "HEAD" else ref
    tip = gitcmd.git(top, "rev-parse", f"refs/heads/{branch}", deadline=deadline).strip()
    review = pr_review.review_number(branch) is not None
    # GitHub main 이 앞으로 나가 있어도 그 변경을 되돌리지 않도록 갈라진 지점을 기준으로 쓴다. 리뷰 branch 는 검토 요청의
    # branch 가 첫 기준이다.
    base = gitcmd.git(top, "merge-base", tip, bases[0], deadline=deadline).strip() if bases else None
    spec = f"{base}..{tip}" if base else tip
    merges = _rev_list(top, "--merges", spec, deadline=deadline) if review else []
    if merges:
        return _fold_refused("merged-main", merges)
    commits = _rev_list(top, spec, deadline=deadline)
    unpushed_commits = set(_rev_list(top, spec, "--not", "--remotes", deadline=deadline))
    on_github = [sha for sha in commits if sha not in unpushed_commits]
    if on_github:
        return _fold_refused("on-github", on_github)
    moves, only_main = _fold_moves(top, branch, tip, review, deadline)
    if only_main:
        return _fold_refused("main-only", only_main)
    message, count, changed = _fold_message(top, spec, redact, deadline)
    # 합치기(merge) commit 은 세지 않는다. 한 개뿐이면 가릴 글자가 있을 때만 다시 만든다.
    if count == 0 or (count == 1 and not changed):
        return _fold_result("nothing", MSG_FOLD_NOTHING)
    ensure_author(top, deadline)
    author = gitcmd.git(top, "log", "-1", "--no-merges", "--format=%an%x1f%ae%x1f%aI", tip, deadline=deadline)
    name, email, when = author.strip().split("\x1f") if author.strip() else ("", "", "")
    env = {"GIT_AUTHOR_NAME": name, "GIT_AUTHOR_EMAIL": email, "GIT_AUTHOR_DATE": when} if name else None
    tree = gitcmd.git(top, "rev-parse", f"{tip}^{{tree}}", deadline=deadline).strip()
    parents = ["-p", base] if base else []
    folded = gitcmd.git(top, "commit-tree", tree, *parents, "-F", "-", deadline=deadline,
                        stdin=message.encode("utf-8"), env=env).strip()
    # 작업 폴더와 index 는 건드리지 않는다. 합친 commit 의 tree 가 옮기기 전과 같다.
    stamp = datetime.now().strftime("%Y%m%d-%H%M%S")
    lines, backups = [], []
    for name_ref, old, target in moves:
        new = target or folded
        if new == old:
            continue
        backup = f"{FOLD_BACKUP}/{stamp}/{name_ref[len('refs/heads/'):]}"
        lines += [f"create {backup} {old}", f"update {name_ref} {new} {old}"]
        backups.append(backup)
    # 한 번에 옮긴다. 확인한 뒤 어느 ref 든 바뀌었으면 아무 ref 도 옮기지 않는다.
    gitcmd.git(top, "update-ref", "--stdin", deadline=deadline, stdin=("\n".join(lines) + "\n").encode("utf-8"))
    return _fold_result("folded", MSG_FOLDED.format(count=count), commit=folded, branch=branch, backups=backups)


def fold_unpushed(repo, feature=None, redact=()):
    """아직 올리지 않은 commit 을 하나로 합친다. 이미 원격에 있는 commit 은 다시 만들지 않는다."""
    deadline = gitcmd.Deadline(SAVE_SECONDS)
    try:
        top = locate(Path(repo))
        if top is None or not (is_feature_repo(top) or shared_repo.repo_kind(top) == "shared"):
            return _fold_result("failed", MSG_NOT_FEATURE, "기능 레포나 공유 레포가 아니다.")
        return _fold(top, feature, list(redact or ()), deadline)
    except AuthorMissing:
        return _fold_result("failed", MSG_NEEDS_AUTHOR, AUTHOR_DETAIL)
    except BranchChoiceError as exc:
        return _fold_result("failed", MSG_FOLD_FAILED, str(exc))
    except gitcmd.CommandTimeout as exc:
        return _fold_result("failed", MSG_FOLD_FAILED, f"제한 시간을 넘겨 멈췄다. 한 번만 다시 실행하라. {exc}")
    except Exception as exc:  # noqa: BLE001 — 스킬은 어떤 경우에도 JSON 을 받아야 한다
        return _fold_result("failed", MSG_FOLD_FAILED, COMMAND_DETAIL.format(exc=exc))


def _print(payload):
    # ASCII 로만 내보낸다. cp949 로 설정된 PowerShell 이 출력을 담아도 한글이 깨지지 않는다.
    print(json.dumps(payload))
    return 1 if payload["status"] == "failed" else 0


def _cli_check_imports(repo):
    try:
        top = locate(repo)
        code, err = 0, ""
        if top is not None:
            code, _, err = gitcmd.git_try(top, "fetch", "-q", "origin", deadline=gitcmd.Deadline(SAVE_SECONDS))
    except (gitcmd.ToolMissing, gitcmd.CommandTimeout) as exc:
        return _shared_failed(MSG_FAILED, COMMAND_DETAIL.format(exc=exc), broken_imports=[])
    if top is not None:
        if code != 0:
            return _shared_failed(MSG_FAILED, f"GitHub 에서 최신 공유 코드를 받지 못했다: {err.strip()}", broken_imports=[])
    return check_imports(repo)


def main(argv=None):
    sys.stdout.reconfigure(encoding="utf-8")
    # 축약 인자를 받지 않는다. git_guard 는 --allow-outside 를 전체 이름으로만 알아본다.
    parser = argparse.ArgumentParser(description="기능 레포의 작업을 검사해 commit 하고, 승인받은 작업을 push 한다.",
                                     allow_abbrev=False)
    sub = parser.add_subparsers(dest="command", required=True,
                                parser_class=functools.partial(argparse.ArgumentParser, allow_abbrev=False))
    commit_cmd = sub.add_parser("commit", help="로컬에서만 작업 브랜치에 커밋한다")
    commit_cmd.add_argument("--repo", required=True)
    mode = commit_cmd.add_mutually_exclusive_group(required=True)
    mode.add_argument("--message")
    mode.add_argument("--catch-up", action="store_true")
    commit_cmd.add_argument("--branch")
    commit_cmd.add_argument("--feature", help="공유 대시보드 레포에서 고친 기능 이름")
    commit_cmd.add_argument("--intake", action="store_true", help="kw-dashboard 기능 이전 업로드")
    commit_cmd.add_argument("--include-others", action="store_true", help="다른 기능 폴더의 변경도 commit 한다")
    commit_cmd.add_argument("--paths", nargs="+", help="공유 레포에서 이 경로 안의 변경만 commit 한다")
    prepare_cmd = sub.add_parser("prepare-upload", help="원격 레포와 기능 이슈를 맞춘다")
    prepare_cmd.add_argument("--repo", required=True)
    prepare_cmd.add_argument("--allow-other-owner", action="store_true")
    prepare_cmd.add_argument("--body-file")
    upload_cmd = sub.add_parser("upload", help="승인받은 작업을 GitHub 공유 코드에 올린다")
    upload_cmd.add_argument("--repo", required=True)
    upload_cmd.add_argument("--continue", dest="resume", action="store_true")
    upload_cmd.add_argument("--task", type=int)
    upload_cmd.add_argument("--title")
    upload_cmd.add_argument("--close", type=int, action="append", default=[])
    upload_cmd.add_argument("--allow-other-owner", action="store_true")
    upload_cmd.add_argument("--feature", help="공유 대시보드 레포에서 올릴 기능 이름")
    upload_cmd.add_argument("--intake", action="store_true", help="kw-dashboard 기능 이전 업로드")
    upload_cmd.add_argument("--reviewed", help="review-page 가 돌려준 확인값")
    review_cmd = sub.add_parser("review-upload", help="업로드 뒤 점검에 쓸 사실을 모은다")
    review_cmd.add_argument("--repo", required=True)
    review_cmd.add_argument("--feature", help="공유 대시보드 레포에서 올린 기능 이름")
    review_cmd.add_argument("--intake", action="store_true", help="kw-dashboard 기능 이전 업로드")
    imports_cmd = sub.add_parser("check-imports", help="공유 대시보드 레포에서 다른 코드가 쓰는 파일·이름이 없어졌는지 확인한다")
    imports_cmd.add_argument("--repo", required=True)
    boundary_cmd = sub.add_parser("check-boundary", help="공유 대시보드 레포에서 기능 폴더 경계를 검사한다")
    boundary_cmd.add_argument("--repo", required=True)
    boundary_cmd.add_argument("--feature", required=True)
    boundary_cmd.add_argument("--intake", action="store_true", help="kw-dashboard 기능 이전 업로드")
    switch_cmd = sub.add_parser("switch-feature", help="그 기능의 작업 branch 로 옮긴다")
    switch_cmd.add_argument("--repo", required=True)
    switch_cmd.add_argument("--feature", required=True)
    switch_cmd.add_argument("--summary")
    switch_cmd.add_argument("--intake", action="store_true", help="kw-dashboard 기능 이전 branch 로 표시한다")
    revert_cmd = sub.add_parser("revert-paths", help="지정한 경로의 수정을 GitHub main 상태로 되돌린다")
    revert_cmd.add_argument("--repo", required=True)
    revert_cmd.add_argument("--feature", required=True)
    revert_cmd.add_argument("--paths", nargs="+", required=True)
    pr_cmd = sub.add_parser("open-pr", help="검토 요청(PR)을 올린다")
    pr_cmd.add_argument("--repo", required=True)
    pr_cmd.add_argument("--feature", help="공유 대시보드 레포에서 올릴 기능 이름")
    pr_cmd.add_argument("--title", required=True)
    pr_cmd.add_argument("--body-file", required=True)
    pr_cmd.add_argument("--allow-other-owner", action="store_true")
    pr_cmd.add_argument("--reviewed", help="review-page 가 돌려준 확인값")
    start_cmd = sub.add_parser("pr-start", help="열린 검토 요청의 branch 를 받아 옮긴다")
    start_cmd.add_argument("--repo", required=True)
    start_cmd.add_argument("--number", type=int, required=True)
    push_cmd = sub.add_parser("pr-push", help="리뷰 branch 의 commit 을 검토 요청에 올린다")
    push_cmd.add_argument("--allow-other-owner", action="store_true")
    push_cmd.add_argument("--repo", required=True)
    push_cmd.add_argument("--reviewed", help="review-page 가 돌려준 확인값")
    merge_cmd = sub.add_parser("pr-merge", help="열린 검토 요청을 확인한 뒤 반영한다")
    merge_cmd.add_argument("--repo", required=True)
    merge_cmd.add_argument("--number", type=int, required=True)
    merge_cmd.add_argument("--task", type=int)
    merge_cmd.add_argument("--close", type=int, action="append", default=[])
    leave_cmd = sub.add_parser("pr-leave", help="리뷰 branch 를 떠난다")
    leave_cmd.add_argument("--repo", required=True)
    leave_cmd.add_argument("--discard", action="store_true", help="올리지 못한 commit 까지 지운다")
    leave_cmd.add_argument("--number", type=int)
    main_cmd = sub.add_parser("normalize-main", help="기본 branch 를 main 으로 맞춘다")
    main_cmd.add_argument("--repo", required=True)
    choice = main_cmd.add_mutually_exclusive_group()
    choice.add_argument("--merge-old", metavar="BRANCH", help="개발자가 반영하기로 한 옛 기본 branch")
    choice.add_argument("--discard-old", metavar="BRANCH", help="개발자가 버리기로 한 옛 기본 branch")
    copy_cmd = sub.add_parser("add-copy", help="두 번째 기능용 사본 작업 폴더를 만든다")
    copy_cmd.add_argument("--repo", required=True)
    copy_cmd.add_argument("--feature", required=True)
    copy_cmd.add_argument("--summary", required=True)
    sync_cmd = sub.add_parser("sync-main", help="AX팀 등이 GitHub main 에 올린 변경을 지금 작업에 반영한다")
    sync_cmd.add_argument("--repo", required=True)
    sync_mode = sync_cmd.add_mutually_exclusive_group()
    sync_mode.add_argument("--continue", dest="sync_mode", action="store_const", const="continue")
    sync_mode.add_argument("--abort", dest="sync_mode", action="store_const", const="abort")
    page_cmd = sub.add_parser("review-page", help="올리기 전 검토 화면을 만들어 브라우저로 연다")
    page_cmd.add_argument("--repo", required=True)
    page_cmd.add_argument("--feature", help="공유 대시보드 레포에서 올릴 기능 이름")
    page_cmd.add_argument("--input", required=True, help="Claude 가 쓴 화면 내용 JSON 파일")
    page_cmd.add_argument("--no-open", action="store_true", help=argparse.SUPPRESS)
    page_cmd.add_argument("--reviews-dir", help=argparse.SUPPRESS)
    fold_cmd = sub.add_parser("fold-unpushed", help="아직 올리지 않은 commit 을 하나로 합친다")
    fold_cmd.add_argument("--repo", required=True)
    fold_cmd.add_argument("--feature", help="공유 대시보드 레포에서 합칠 기능 이름")
    fold_cmd.add_argument("--redact", nargs="+", default=[], help="합친 commit 설명에서 (삭제됨) 으로 바꿀 글자")
    args = parser.parse_args(argv)
    ensure_history_guard(args.repo)
    import pr_review  # 맨 위에서 불러오면 두 파일이 서로를 기다린다

    refused = pr_review.refuse_on_review(args.repo, args.command)
    if refused is not None:
        return _print(refused)
    if args.command == "pr-start":
        return _print(pr_review.pr_start(args.repo, args.number))
    if args.command == "pr-push":
        return _print(pr_review.pr_push(args.repo, allow_other_owner=args.allow_other_owner, reviewed=args.reviewed))
    if args.command == "pr-merge":
        return _print(pr_review.pr_merge(args.repo, args.number, task=args.task, close=tuple(args.close)))
    if args.command == "pr-leave":
        return _print(pr_review.pr_leave(args.repo, discard=args.discard, number=args.number))
    if args.command == "review-page":
        import review_page

        return _print(review_page.build(args.repo, args.input, feature=args.feature, open_browser=not args.no_open,
                                        reviews_dir=args.reviews_dir))
    if args.command == "fold-unpushed":
        return _print(fold_unpushed(args.repo, feature=args.feature, redact=args.redact))
    if args.command == "sync-main":
        return _print(sync_main(args.repo, mode=args.sync_mode))
    if args.command == "normalize-main":
        return _print(normalize_main(args.repo, merge_old=args.merge_old, discard_old=args.discard_old))
    if args.command == "open-pr":
        return _print(open_pr(args.repo, args.feature, args.title, args.body_file,
                              allow_other_owner=args.allow_other_owner, reviewed=args.reviewed))
    if args.command == "add-copy":
        return _print(add_copy(args.repo, args.feature, args.summary))
    if args.command == "check-imports":
        return _print(_cli_check_imports(args.repo))
    if args.command == "check-boundary":
        return _print(check_boundary(args.repo, args.feature, intake=args.intake))
    if args.command == "switch-feature":
        return _print(switch_feature(args.repo, args.feature, summary=args.summary, intake=args.intake))
    if args.command == "revert-paths":
        return _print(revert_paths(args.repo, args.feature, args.paths))
    if args.command == "review-upload":
        return _print(review_upload(args.repo, feature=args.feature, intake=args.intake))
    if args.command == "upload":
        return _print(upload(args.repo, task=args.task, title=args.title, close=args.close, resume=args.resume,
                             allow_other_owner=args.allow_other_owner, feature=args.feature, intake=args.intake,
                             reviewed=args.reviewed))
    if args.command == "commit":
        return _print(commit_work(args.repo, args.message, branch=args.branch, catch_up=args.catch_up,
                                  feature=args.feature, intake=args.intake, include_others=args.include_others,
                                  paths=args.paths))
    if args.command == "prepare-upload":
        return _print(prepare_upload(args.repo, allow_other_owner=args.allow_other_owner, body_file=args.body_file))
    return 2


if __name__ == "__main__":
    # pr_review 가 쓰는 save_work 와 같은 모듈로 실행한다. 아니면 예외 클래스가 둘이 되어 받지 못한다.
    import save_work

    raise SystemExit(save_work.main())
