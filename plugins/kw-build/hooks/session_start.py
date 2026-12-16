"""기능 저장 훅. 세션을 새로 열 때 기능 코드 저장소의 남은 변경을 로컬 commit 으로 만들고 클로드에게 결과와 올리지 않은 작업
안내를 넣는다. 공유 대시보드에서는 GitHub main 을 받아오고 기능별 commit 안내를 넣는다.

기능 코드 저장소도 공유 대시보드도 아닌 폴더에서는 아무것도 출력하지 않고 끝난다(설계 2026-12-16-rebuild-design.md 5.4).
새 기능을 시작할 때 작업 폴더를 등록하라는 안내는 사내 지침이 맡는다. 이런 폴더가 대부분이라 저장 스크립트를 불러오기 전에
git 없이 폴더만 보고 끝내는 길을 둔다(_may_be_saving_repo).
commit 은 save_work.commit_work 를 같은 프로그램에서 실행해 45초 안에 끝낸다. 이 훅은 push 를 하지 않는다. push 는 개발자가
승인한 뒤 saving-work 가 한다. GitHub 로그인 기록(gh 의 hosts.yml)이 없으면 업로드할 때만 로그인을 안내하라고 클로드에게 알린다.
전환 기간에 kw-github@kiwoom-ax 가 설치·활성화되어 있으면 그 플러그인의 같은 훅이 일하므로 아무것도 하지 않는다.
"""
import json
import os
import sys
from pathlib import Path

PLUGIN_ROOT = Path(__file__).resolve().parents[1]
SCRIPTS = PLUGIN_ROOT / "scripts"
sys.path.insert(0, str(SCRIPTS))

MARKER = ".kiwoom-feature"


def _may_be_saving_repo(cwd):
    """기능 코드 저장소나 공유 대시보드일 수 있는 폴더인가. 아니라고 확실할 때만 False 다.

    위쪽 폴더 어디에도 표식 파일과 .git 이 없으면 아니다. 처음 만난 .git 이 폴더이고, 그 최상위 폴더에 표식 파일이 없고,
    git 설정 파일에 dashboard·include 글자가 없고, HEAD 에도 표식 파일이 없으면 아니다. 그 밖(.git 파일, 읽지 못한 설정,
    git 실행 실패)은 저장 스크립트로 다시 판정한다.
    """
    try:
        path = Path(cwd).resolve()
    except OSError:
        return True
    for folder in (path, *path.parents):
        if (folder / MARKER).exists():
            return True
        git = folder / ".git"
        if not git.exists():
            continue
        if not git.is_dir():
            return True  # 작업 폴더 사본이나 하위 모듈이다
        try:
            config = (git / "config").read_text(encoding="utf-8", errors="replace").lower()
        except OSError:
            return True
        if "dashboard" in config or "include" in config:
            return True
        import subprocess

        try:
            found = subprocess.run(["git", "cat-file", "-e", f"HEAD:{MARKER}"], cwd=str(folder),
                                   stdin=subprocess.DEVNULL, capture_output=True, timeout=20,
                                   creationflags=getattr(subprocess, "CREATE_NO_WINDOW", 0))
        except (OSError, subprocess.SubprocessError):
            return True
        # 128 은 HEAD 가 없는 새 코드 저장소처럼 git 이 답하지 못한 경우다. 표식 파일이 작업 폴더에 없으니 아니다.
        return found.returncode == 0
    return False


CODE_RULES_PATH = PLUGIN_ROOT / "feature_code_rules.md"
GIT_TERMS_PATH = PLUGIN_ROOT / "git_terms.md"
# feature_code_rules.md 는 명령 예시 문서를 스킬 이름과 상대 경로로 가리킨다. 훅이 넣을 때는 실제 경로로 바꾼다.
LOCAL_RUN_REF = "`references/local-run.md`"
LOCAL_RUN_PATH = (PLUGIN_ROOT / "skills" / "starting-feature-repo" / "references" / "local-run.md").as_posix()
# 세션 시작 안내가 Read 하라고 가리키는 saving-work 참조 문서 폴더(실제 경로)
SAVING_REFS = (PLUGIN_ROOT / "skills" / "saving-work" / "references").as_posix()
REMINDER = (
    "이 폴더는 기능 레포다. 기능 단위가 끝날 때마다 saving-work 스킬로 commit 하라. commit 은 saving-work 로 "
    "하고, push 는 개발자가 승인한 것만 한다. 결과는 message 만 개발자에게 전한다. detail 은 Claude 가 읽고 "
    "처리한다."
)
UNPUSHED_NOTE = (
    "GitHub 에 올리지 않은 commit 이 있다. 개발자에게 아래 문장을 그대로 한 줄 알리고 묻지 마라: "
    "'회사 GitHub 에 아직 올리지 않은 작업이 있습니다. 올리고 싶으시면 '올려줘'라고 말씀해 주세요. 올리기 전에 바뀐 내용을 화면으로 보여 드립니다.' "
    "개발자가 올려 달라고 하면 saving-work 스킬의 「업로드 전 검토」 절을 따른다. 아래 first_push 와 "
    "history_reset 은 그 절에서 확인 질문을 할 때 덧붙일 문장을 정하는 값이다."
)
# 사용자 결정(2026-12-11): 올리지 않은 작업이 이 일수 이상 묵으면 한 줄 안내 대신 올릴지 묻는다.
STALE_DAYS = 3
STALE_NOTE = (
    "[kw-build] GitHub 에 올리지 않은 commit 중 가장 오래된 것이 {days}일 전에 저장됐다. 첫 답 끝에 saving-work 스킬의 "
    "「올리기 권유」 절대로 이 문장으로 물어라: '회사 GitHub 에 올려 둘까요? 올리기 전에 바뀐 내용을 화면으로 먼저 보여 드립니다.'"
)
OTHER_OWNER_NOTE = (
    "이 폴더의 origin 은 회사 GitHub(KiwoomAX) 밖이다. 확인 질문을 할 때 그 주소를 함께 알리고, 회사 GitHub 이 아닌 "
    "곳에 올려도 되는지 확인하라."
)
NEEDS_AUTHOR_NOTE = (
    "[kw-build] git 명의가 없어 commit 하지 않았다. 사내 지침의 git 명의 문단(git commit 전 명의 확인)대로 처리한 뒤 "
    "saving-work 로 commit 하라."
)
# 점검 질문 13(설계 5.1). 파일로 알 수 있는 것은 로그인한 적이 있다는 것까지다. 토큰이 만료되어도 파일은 남는다.
LOGIN_NOTE = (
    "[kw-build] GitHub 에 로그인되어 있지 않다. 플러그인 설치와 업데이트에는 로그인이 필요 없으니 로그인하라고 하지 마라. "
    "코드를 GitHub 에 올리거나 비공개 코드 저장소를 받을 때만 로그인을 안내하라. 명령은 "
    "start https://github.com/login/device; gh auth login --web --git-protocol https --skip-ssh-key --clipboard 이다. "
    "대신 실행할 때는 먼저 '열리는 브라우저 페이지에 Ctrl+V 로 코드를 붙여 넣고 승인하십시오'라고 본문에 알리고, "
    "제한 시간을 10분으로 두고 실행하라."
)


def github_logged_in():
    """gh 의 로그인 기록(%APPDATA%/GitHub CLI/hosts.yml)에 github.com 줄이 있는가. 세션 점검 훅의 점검 질문 13 과 같은 판정이다."""
    appdata = os.environ.get("APPDATA")
    if not appdata:
        return False
    try:
        text = (Path(appdata) / "GitHub CLI" / "hosts.yml").read_text(encoding="utf-8", errors="replace")
    except OSError:
        return False
    import re

    return any(re.match(r"^\s*github\.com\s*:", line) for line in text.splitlines())


INSTALL_HELP = (
    "{tool} 를 찾지 못해 이 기능 레포를 commit 하지 못했다. 개발자에게 사내 설치기 kw_install 을 다시 "
    "실행하라고 알려라. 설치한 뒤에는 saving-work 로 commit 하라."
)


def marker_above(start):
    path = Path(start).resolve()
    return any((folder / save_work.MARKER).is_file() for folder in (path, *path.parents))


def feature_top(cwd):
    top = save_work.locate(cwd)
    return top if top is not None and save_work.is_feature_repo(top) else None


def build_context(result, elsewhere=False):
    if result["status"] == "not-feature-repo":
        return None
    lines = [REMINDER, f"세션 시작 commit 결과: {result['status']}",
             f"개발자에게 전할 말(message): {result['message']}"]
    if result.get("detail"):
        lines.append(f"처리할 것(detail): {result['detail']}")
    if result.get("excluded"):
        lines.append("빠진 파일(excluded): " + json.dumps(result["excluded"], ensure_ascii=False))
    if result["status"] == "failed":
        lines.append("saving-work 스킬의 「결과 처리」 절에 따라 처리하라.")
    if result["status"] == "needs-author":
        lines.append(NEEDS_AUTHOR_NOTE)
    if result.get("unpushed"):
        days = result.get("unpushed_days")
        lines.append(STALE_NOTE.format(days=days) if days is not None and days >= STALE_DAYS else UNPUSHED_NOTE)
        lines.append(f"first_push: {str(bool(result.get('first_push'))).lower()}, "
                     f"history_reset: {result.get('history_reset') or '없음'}")
        if elsewhere:
            # 사용자 결정(2026-10-20): KiwoomAX 밖으로 올리는 것은 막지 않고 한 번 확인받는다.
            lines.append(OTHER_OWNER_NOTE)
    return "\n".join(lines)


def code_rules():
    return CODE_RULES_PATH.read_text(encoding="utf-8").replace(LOCAL_RUN_REF, f"`{LOCAL_RUN_PATH}`")


def _login_line():
    return "" if github_logged_in() else LOGIN_NOTE


def _with_rules(text):
    # 기능 레포에서는 저장이 어떻게 끝나든 코드를 쓰는 동안 지킬 규칙을 함께 넣는다.
    # 개발자에게 하는 말의 git 용어 규칙(git_terms.md)도 함께 넣는다.
    terms = GIT_TERMS_PATH.read_text(encoding="utf-8")
    text = "\n".join(filter(None, [text, _login_line()]))
    return f"{text}\n\n{code_rules()}\n\n{terms}"


OTHER_SESSION_NOTE = (
    "다른 세션이 이 기능 레포에서 작업 중이라 이전 세션의 변경을 commit 하지 않았다. 그 세션이 commit 한다. "
    "이 세션도 기능 단위가 끝나면 saving-work 로 commit 하라. 개발자에게는 따로 알리지 않는다."
)


# 2026-10-27 globalbond-dashboard 의 fetch 10번 실측 최댓값 3.10초의 3배를 올림했다.
SYNC_FETCH_SECONDS = 10
SHARED_REMINDER = (
    "[kw-build] 이 폴더는 여러 개발자가 함께 쓰는 공유 대시보드 레포다. 세션 시작 때 commit 하지 않는다. 기능마다 "
    "save_work.py switch-feature 와 commit --feature <기능> 으로 commit 하고, 올리기는 saving-work 스킬로 한다."
)
SHARED_DIRTY_NOTE = (
    "[kw-build] 공유 대시보드 레포에 commit 하지 않은 변경이 있다: {groups}. 개발자와 기능을 확인하고 "
    "save_work.py switch-feature 와 commit --feature <기능> 으로 기능마다 commit 하라."
)
BEHIND_NOTE = ("[kw-build] 지금 작업 branch 가 공유 코드보다 {count}개 commit 뒤처져 있다. 작업 branch 에 main 을 "
               "자동으로 합치지 않았다.")
SHARED_UNPUSHED_NOTE = (
    "[kw-build] GitHub 에 올리지 않은 commit 이 있다. 개발자에게 아래 문장을 그대로 한 줄 알리고 묻지 마라: "
    "'회사 GitHub 에 아직 올리지 않은 작업이 있습니다. 올리고 싶으시면 '올려줘'라고 말씀해 주세요. 올리기 전에 바뀐 내용을 화면으로 보여 드립니다.' "
    "개발자가 올려 달라고 하면 saving-work 스킬의 「업로드 전 검토」 절을 따르고, saving-work 의 "
    f"`{SAVING_REFS}/shared-dashboard.md` 를 Read 해 「올리기 흐름」을 하라."
)
INTAKE_BRANCH_NOTE = (
    "[kw-build] 지금 branch 는 대시보드 기능 이전 중인 branch 다. saving-work 의 「업로드 전 검토」를 하지 말고, "
    "commit 하지 않은 변경도 기능별로 commit 하지 마라. building-kiwoom-dashboard 스킬의 기능 이전 절차의 「다시 실행 판정」부터 이어 가고, "
    "업로드 승인은 그 절차가 공유 코드 반영 직전에 하는 질문으로 받아라."
)
PR_BRANCH_NOTE = (
    "[kw-build] 지금 branch 는 검토 요청 #{number} 을 고치는 리뷰 branch 다. 개발자에게 지금 검토 요청 #{number} 을 고치는 "
    "중이라고 알려라. 요청이 이 검토 요청과 무관하면 save_work.py pr-leave 로 나온 뒤 진행하라. 이어서 고치면 "
    "`" + SAVING_REFS + "/pull-request.md` 를 Read 해 「PR 추가 수정」 절을 따라라."
)
STASH_NOTE = (
    "[kw-build] 끊긴 올리기가 임시 보관한 수정이 남아 있다(stash: {ref}). saving-work 의 「남은 임시 보관」 절에 "
    "따라 내용을 확인해 개발자와 정리하라."
)
STASH_UPLOAD_NOTE = "[kw-build] 끊긴 올리기의 상태도 남아 있다. 개발자에게 올리기를 이어 갈지 먼저 물어라."
UNSUPPORTED_NOTE = (
    "[kw-build] 이 공유 대시보드 레포는 아직 기능별 폴더 구조가 아니라 kw-build 가 commit 과 업로드를 하지 않는다. "
    "개발자가 올리기를 원하면 AX팀에 기능별 폴더 구조로 전환을 요청하라고 안내하라."
)
MAIN_DECISION_NOTE = (
    "[kw-build] 예전 기본 branch {old} 에 main 에 없는 commit 이 있다: {commits}. saving-work 스킬의 「기본 branch "
    "맞추기」 절에 따라 개발자에게 반영할지 버릴지 물어라."
)
MAIN_FAILED_NOTE = "[kw-build] GitHub 의 기본 branch 를 main 으로 바꾸지 못했다. {detail}"
LOCK_NOTE = ("[kw-build] 세션 시작 fetch 가 {seconds}초 안에 끝나지 않아 멈췄다. .git 아래에 lock 파일이 남아 있다: "
             "{locks}. 다른 git 명령이 실행 중이 아니면 이 파일을 지운 뒤 fetch 하라.")


# 근거 측정이 없는 설계자 판단이다. 훅 전체 90초에서 남은 변경 commit 45초와 fetch 10초를 빼고 남은 시간 안에 든다.
SYNC_MOVE_SECONDS = 20
AUTO_NOTE = (
    "[kw-build] GitHub main 에 이 PC 에 없는 변경이 있어 지금 branch 에 받아왔다. 아래 변경 목록을 요약해 개발자에게 "
    "받아온 변경을 알려라."
)
ASK_NOTE = (
    "[kw-build] GitHub main 에 지금 작업 branch 에 없는 변경(AX팀 수정 등)이 있다. 올리지 않은 작업이 있어도 "
    "반영 질문만 하라. 올릴 때 업로드가 그 변경을 함께 반영한다. 아래 변경 목록을 요약해 알린 뒤 선택 창으로 "
    "'지금 작업에 반영할까요?' 라고 물어라. 동의하면 "
    "saving-work 의 「AX팀 변경 반영」 절대로 하고, 미루면 이 세션에서 다시 묻지 마라."
)
# 근거 측정이 없는 설계자 판단이다. 안내문이 길어지지 않게 commit 과 파일을 이 개수까지만 적는다.
SYNC_LIST_LIMIT = 10
CHANGES_NOTE = (
    "[kw-build] 받아올 변경 목록이다.\n"
    "commit(작성자 · 제목): {commits}\n"
    "바뀐 파일: {files}\n"
    "요약하기 전에 git diff {base}..{tip} 로 바뀐 내용을 읽어라. 작성자는 AX팀이라고 단정하지 말고 commit 작성자 "
    "이름으로 적고, 개발자에게 무엇이 달라지는지 쉬운 말로 요약하라."
)
FF_FAILED_NOTE = "[kw-build] GitHub main 의 변경을 받아오지 못했다. 원인을 개발자에게 쉬운 말로 알려라: {detail}"


def _lock_note(top):
    """fetch 가 제한 시간을 넘겼을 때 남아 있는 git lock 파일을 알리는 문장 목록이다. git 이 lock 을 두는 위치만 본다."""
    own, common = save_work._git_dirs(top)
    fixed = [own / "index.lock", own / "HEAD.lock", common / "packed-refs.lock", common / "shallow.lock",
             common / "config.lock", common / "objects" / "info" / "commit-graph.lock"]
    candidates = fixed + list((common / "refs").rglob("*.lock"))
    locks = sorted(str(path) for path in candidates if path.exists())
    return [LOCK_NOTE.format(seconds=SYNC_FETCH_SECONDS, locks=", ".join(locks))] if locks else []


def _capped(items, unit):
    shown = ", ".join(items[:SYNC_LIST_LIMIT])
    return f"{shown} 외 {len(items) - SYNC_LIST_LIMIT}{unit}" if len(items) > SYNC_LIST_LIMIT else shown


def _changes_note(top, deadline):
    """HEAD 에 없고 GitHub main 에 있는 변경의 목록 안내다. fast-forward 하기 전에 만든다."""
    base = gitcmd.git(top, "merge-base", "HEAD", save_work.REMOTE_REF, deadline=deadline).strip()
    tip = gitcmd.git(top, "rev-parse", save_work.REMOTE_REF, deadline=deadline).strip()
    commits = gitcmd.git(top, "log", "--format=%an · %s", f"HEAD..{tip}", deadline=deadline).splitlines()
    files = gitcmd.git_z(top, "diff", "--name-only", "-z", base, tip, deadline=deadline)
    return CHANGES_NOTE.format(commits=_capped(commits, "건"), files=_capped(files, "개"), base=base, tip=tip)


def _tracked_dirty(top, deadline):
    return bool(gitcmd.git(top, "status", "--porcelain", "--untracked-files=no", deadline=deadline).strip())


def sync_feature(top, source, elsewhere):
    """기능 레포의 세션 시작 동기화다. Claude 에게 넣을 알림 문장 목록을 돌려준다.

    AX팀이 GitHub 에서 고친 코드를 개발자가 따로 요청하지 않아도 새 세션에서 받아오게 한다. 올리지 않은 commit 과
    commit 하지 않은 수정이 없으면 충돌이 생길 수 없으므로 묻지 않고 fast-forward 한다. 그 밖에는 Claude 가
    개발자에게 묻고 sync-main 이 반영한다. 대화 재개에서는 받아오지 않는다. 재개한 Claude 는 앞서 읽은 파일 내용을
    기준으로 일하므로, 그사이 파일이 바뀌면 옛 내용으로 고치게 된다. main 이 GitHub main 과 갈라졌으면 묻지 않는다.
    sync-main 은 main 에서 merge 하지 않으므로 반영 질문이 늘 실패로 끝나기 때문이다.
    """
    if source != "startup" or elsewhere:
        return []
    try:
        gdir = save_work.git_dir(top)
        if (gdir / "MERGE_HEAD").exists() or (gdir / save_work.UPLOAD_STATE).exists():
            return []
        save_work.check_head(top)
        gitcmd.git(top, "fetch", "-q", "origin", deadline=gitcmd.Deadline(SYNC_FETCH_SECONDS))
    except gitcmd.CommandTimeout:
        return _lock_note(top)
    except (gitcmd.GitError, save_work.BranchChoiceError):
        return []  # fetch 가 실패해도 세션 시작을 이어 간다
    deadline = gitcmd.Deadline(SYNC_MOVE_SECONDS)
    try:
        if not save_work._ref_exists(top, save_work.REMOTE_REF, deadline):
            return []  # 첫 push 전이다
        save_work.align_main(top, deadline)
        if not save_work._count(top, f"HEAD..{save_work.REMOTE_REF}", deadline):
            return []
        behind_only = save_work._is_ancestor(top, "HEAD", save_work.REMOTE_REF, deadline)
        if not behind_only and save_work.current_branch(top, deadline) == save_work.BRANCH:
            return []  # sync-main 은 main 에서 merge 하지 않으므로 반영 질문이 늘 실패로 끝난다
        changes = _changes_note(top, deadline)
        if behind_only and not _tracked_dirty(top, deadline):
            gitcmd.git(top, "merge", "-q", "--ff-only", save_work.REMOTE_REF, deadline=deadline)
            return [AUTO_NOTE, changes]
        return [ASK_NOTE, changes]
    except (gitcmd.GitError, gitcmd.CommandTimeout) as exc:
        return [FF_FAILED_NOTE.format(detail=exc)]


def _move_main(top, session_id):
    """spec 「세션 시작 동기화」 3단계다. 조건을 모두 만족할 때만 PC 의 main 을 origin/main 으로 옮긴다."""
    old = gitcmd.git_try(top, "rev-parse", "--verify", "-q", "refs/heads/main")[1].strip()
    new = gitcmd.git(top, "rev-parse", save_work.REMOTE_REF).strip()
    if not old or old == new or shared_repo.worktree_paths(top):
        return
    if gitcmd.git_try(top, "merge-base", "--is-ancestor", old, new)[0] != 0:
        return
    if not save_work._main_free(top, None):
        return
    if session_id and session_mark.others_active(top, session_id):
        return
    if save_work.current_branch(top) == save_work.BRANCH:
        gitcmd.git(top, "merge", "-q", "--ff-only", save_work.REMOTE_REF)
    else:
        gitcmd.git(top, "update-ref", "refs/heads/main", new, old)


def _main_notes(top, session_id=None, deadline=None):
    """기본 branch 를 main 으로 맞춘다(spec 「기본 branch 를 main 으로 맞추기」). 지원 구조 판정보다 먼저 한다.

    이미 main 으로 맞춘 레포는 GitHub 를 부르지 않는다. 다른 세션이 같은 폴더에서 작업 중이면 그 세션의
    branch 를 바꾸지 않도록 _move_main 과 같은 조건으로 건너뛴다.
    """
    if session_id and session_mark.others_active(top, session_id):
        return []
    try:
        if main_branch.settled(top, deadline):
            return []
        fixed = main_branch.normalize(top, save_work._full_name(top), deadline)
    except save_work.GH_ERRORS:
        return []  # 다음 세션에 다시 맞춘다
    if fixed["status"] == "needs-decision":
        return [MAIN_DECISION_NOTE.format(old=fixed["old_branch"], commits=", ".join(fixed["commits"]))]
    if fixed["status"] == "failed":
        return [MAIN_FAILED_NOTE.format(detail=fixed["detail"])]
    return []


def sync_shared(top, session_id=None):
    """세션 시작 동기화다. Claude 에게 넣을 알림 문장 목록을 돌려준다."""
    notes = []
    try:
        # fetch 와 기본 branch 맞추기가 한 제한 시간을 함께 쓴다. 세션 시작의 최대 대기 시간이 늘지 않게 하기 위해서다.
        deadline = gitcmd.Deadline(SYNC_FETCH_SECONDS)
        gitcmd.git(top, "fetch", "-q", "origin", deadline=deadline)
        notes += _main_notes(top, session_id, deadline)
        _move_main(top, session_id)
    except gitcmd.CommandTimeout:
        notes += _lock_note(top)
    except gitcmd.GitError:
        pass  # fetch 가 실패해도 세션 시작을 이어 간다
    current = save_work.current_branch(top)
    if current and current.startswith(save_work.WORK_PREFIXES) and save_work._ref_exists(top, save_work.REMOTE_REF,
                                                                                       None):
        count = save_work._count(top, f"HEAD..{save_work.REMOTE_REF}", None)
        if count:
            notes.append(BEHIND_NOTE.format(count=count))
    return notes


def _dirty_groups(top):
    counts = {}
    for path in shared_repo.worktree_paths(top):
        group = shared_repo.feature_of(path) or "공용"
        counts[group] = counts.get(group, 0) + 1
    order = sorted(name for name in counts if name != "공용") + (["공용"] if "공용" in counts else [])
    return ", ".join(f"{name} {counts[name]}개" for name in order)


def _unpushed_quietly(top):
    """세션 시작의 올리지 않은 작업 안내를 정한다. 안내가 없으면 None 이다.

    GitHub 확인(PR 상태)만 fetch 와 같은 상한 안에서 한다.
    """
    try:
        pending = save_work.pending_filter(top, gitcmd.Deadline(SYNC_FETCH_SECONDS), strict=True, record=False)
    except save_work.GH_ERRORS:
        pending = {"excluded": []}  # GitHub 를 확인하지 못하면 모든 작업 branch 를 센다
    try:
        if not save_work.unpushed(top, pending=pending):
            return None
        days = save_work.unpushed_days(top, pending=pending)
    except save_work.GH_ERRORS:
        return None  # 다음 commit 결과가 다시 알린다
    if days is not None and days >= STALE_DAYS:
        branches = ", ".join(ref for ref in save_work._counted_refs(top, pending=pending)
                               if save_work._ahead(top, ref, None))
        return STALE_NOTE.format(days=days) + (
            f" 올리지 않은 작업 branch 는 {branches} 이다. 묻기 전에 어느 기능의 작업인지 한 줄로 알려라."
            f" 개발자가 올리기를 고르면 `{SAVING_REFS}/shared-dashboard.md` 를 Read 해 「올리기 흐름」을 하라.")
    return SHARED_UNPUSHED_NOTE


def _forget_review(top, session_id=None):
    """지난 세션의 업로드 전 검토 기록(<git 폴더>/kw-review.json)을 지운다. 없거나 지울 수 없어도 훅은 계속한다.

    새로 시작한 세션(startup)에서만 부른다. 이어서 연 세션(resume)은 같은 대화라 그 대화에서 받은 검토가 유효하다.
    같은 폴더에서 다른 세션이 작업 중이면 지우지 않는다. 그 세션이 방금 받은 승인이 needs-review 로 멈추기 때문이다.
    이 세션 표시(session_mark.touch)보다 먼저 불러야 한다.
    """
    try:
        if session_id and session_mark.others_active(top, session_id):
            return
        (save_work.git_dir(top) / "kw-review.json").unlink(missing_ok=True)
    except Exception:  # noqa: BLE001 — 기록 삭제는 부가 단계다. 세션 시작 안내를 잃지 않는다
        pass


def shared_context(top, session_id=None, source="startup"):
    if source == "startup":
        _forget_review(top, session_id)
    # 다른 세션 확인(sync_shared)을 이 세션 표시보다 먼저 한다.
    notes = sync_shared(top, session_id)
    if session_id:
        session_mark.touch(top, session_id)
    current = save_work.current_branch(top)
    number = pr_review.review_number(current)
    if number is not None:
        notes.append(PR_BRANCH_NOTE.format(number=number))
    elif current and save_work.is_intake_branch(top, current):
        # 기능 이전 중에는 이전 절차만 commit·업로드하므로 기능별 commit 안내를 넣지 않는다.
        notes.append(INTAKE_BRANCH_NOTE)
    # 지원 구조가 아니면 경로를 기능별로 묶을 기준이 없고, commit 도 하지 않는다.
    elif not shared_repo.supported(top):
        notes.insert(0, UNSUPPORTED_NOTE)
    else:
        notes.insert(0, SHARED_REMINDER)
        groups = _dirty_groups(top)
        if groups:
            notes.append(SHARED_DIRTY_NOTE.format(groups=groups))
        note = _unpushed_quietly(top)
        if note:
            notes.append(note)
    notes.append(_login_line())
    # 기능 코드 규칙은 기능 레포 구조를 정하므로 넣지 않는다. 개발자에게 하는 말의 git 용어 규칙만 넣는다.
    return "\n".join(filter(None, notes)) + "\n\n" + GIT_TERMS_PATH.read_text(encoding="utf-8")


def history_guard_note(cwd):
    """기록 삭제 차단 훅을 설치하고, 설치하지 못하면 안내 문장을 돌려준다. git 이 없는 상황은 아래 안내가 맡는다."""
    try:
        top = save_work.locate(cwd)
        if top is None or not (save_work.is_feature_repo(top) or shared_repo.repo_kind(top) == "shared"):
            return ""
        return "" if history_guard.install(top) else history_guard.INSTALL_FAILED_NOTE
    except Exception:  # noqa: BLE001 — 설치는 부가 단계다. 세션 시작 안내를 잃지 않는다
        return ""


def stash_note(cwd):
    """끊긴 upload 가 남긴 stash 를 알리는 문장이다. merge 충돌을 푸는 중이면 그 흐름이 되돌리므로 알리지 않는다."""
    try:
        top = save_work.locate(cwd)
        if top is None or not (save_work.is_feature_repo(top) or shared_repo.repo_kind(top) == "shared"):
            return ""
        gdir = save_work.git_dir(top)
        ref = None if (gdir / "MERGE_HEAD").exists() else save_work.upload_stash_ref(top)
        if ref is None:
            return ""
        stopped = (gdir / save_work.UPLOAD_STATE).exists()
        return "\n".join(filter(None, [STASH_NOTE.format(ref=ref), STASH_UPLOAD_NOTE if stopped else ""]))
    except Exception:  # noqa: BLE001 — 안내는 부가 단계다. 세션 시작 안내를 잃지 않는다
        return ""


def context_for(cwd, session_id=None, source="startup"):
    note = history_guard_note(cwd)
    context = _context_for(cwd, session_id, source)
    # 기능 레포의 세션 시작 commit 이 stash 를 되돌릴 수 있으므로 그 뒤에 본다.
    return "\n".join(filter(None, [note, context, stash_note(cwd)])) or None


def _context_for(cwd, session_id=None, source="startup"):
    try:
        top = save_work.locate(cwd)
        if top is not None and shared_repo.repo_kind(top) == "shared":
            return shared_context(top, session_id, source)
        top = feature_top(cwd)
    except gitcmd.ToolMissing:
        return _with_rules(INSTALL_HELP.format(tool="git")) if marker_above(cwd) else None
    if top is None:
        return None  # 기능 코드 저장소도 공유 대시보드도 아니다
    if source == "startup":
        _forget_review(top, session_id)
    if session_id:
        # 다른 세션이 작업 중이면 그 세션의 미완성 코드를 commit 하지 않도록 저장을 건너뛴다.
        busy = session_mark.others_active(top, session_id)
        session_mark.touch(top, session_id)
        if busy:
            return _with_rules(OTHER_SESSION_NOTE)
    owner = save_work.origin_owner(top) if save_work.origin_url(top) else save_work.ORG
    elsewhere = (owner or "").lower() != save_work.ORG.lower()
    context = build_context(save_work.commit_work(top, None, catch_up=True), elsewhere)
    # 남은 변경을 commit 한 뒤 동기화한다. 그래야 받아온 변경과 개발자의 수정이 작업 트리에서 섞이지 않는다.
    try:
        notes = sync_feature(top, source, elsewhere)
    except Exception as exc:  # noqa: BLE001 — 동기화는 부가 단계다. 앞서 만든 commit 알림을 버리지 않는다
        notes = [FF_FAILED_NOTE.format(detail=f"{exc.__class__.__name__}: {exc}")]
    number = pr_review.review_number(save_work.current_branch(top))
    pr_note = PR_BRANCH_NOTE.format(number=number) if number is not None else ""
    context = "\n".join(filter(None, [context, *notes, pr_note]))
    return _with_rules(context) if context else None


def _load():
    """저장 스크립트를 불러온다. 기능 코드 저장소나 공유 대시보드일 수 있는 폴더에서만 불러온다."""
    global gitcmd, history_guard, pr_review, main_branch, save_work, session_mark, shared_repo
    import gitcmd
    import history_guard
    import main_branch
    import pr_review
    import save_work
    import session_mark
    import shared_repo


def main():
    try:
        payload = json.loads(sys.stdin.buffer.read().decode("utf-8") or "{}")
        import transition

        if transition.kw_github_active():
            return  # 전환 기간: kw-github 의 기능 저장 훅이 일한다
        cwd = payload.get("cwd") or os.getcwd()
        if not _may_be_saving_repo(cwd):
            return
        _load()
        context = context_for(cwd, payload.get("session_id"), payload.get("source") or "startup")
    except Exception as exc:  # noqa: BLE001 — 훅이 죽으면 저장 알림도 사라진다
        context = (f"세션 시작 훅이 실패했다: {exc.__class__.__name__}: {exc}. "
                   "이 폴더가 기능 레포면 saving-work 로 commit 하라.")
    if context:
        # ensure_ascii 를 켠 채 내보낸다. 한국어 Windows 의 cp949 표준 출력에서도 글자가 깨지지 않는다.
        print(json.dumps({
            "hookSpecificOutput": {"hookEventName": "SessionStart", "additionalContext": context}
        }))


if __name__ == "__main__":
    main()
