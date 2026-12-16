"""올리기 전 검토 화면을 만드는 review-page 명령이다.

Claude 가 commit 마다 쓴 쉬운 문장, 올릴 내용 전체의 이전·이후 한 쌍(compare), 점검 결과·실행 결과를 JSON 으로 받는다. 올릴 commit 목록과
화면의 「프로그램이 확인」 값(올라갈 파일, 비밀값 검사, 내용을 읽지 못한 파일, 노트북 실행 결과, 올라가는 곳)은 스크립트가 직접 읽는다.
문장이 빠진 commit 이 있으면 화면을 만들지 않는다. 화면은 코드 저장소 밖(%LOCALAPPDATA%\\kw-build\\reviews)에 둔다.
검토한 내용은 <git dir>/kw-review.json 에 올릴 branch 이름마다 기록하고, 그 확인값을 결과의 reviewed 로 돌려준다.
"""
import base64
import hashlib
import html
import json
import os
import re
import time
from datetime import datetime
from pathlib import Path

import gitcmd
import pr_review
import rules
import save_work
import shared_repo

RECORD = "kw-review.json"
KEEP_DAYS = 30
SHA_KEY = re.compile(r"[0-9a-f]{7,40}")
UNSAFE_NAME = re.compile(r'[<>:"/\\|?*\x00-\x1f]')
IMAGE_TYPES = {".png": "image/png", ".jpg": "image/jpeg", ".jpeg": "image/jpeg", ".gif": "image/gif",
               ".webp": "image/webp", ".svg": "image/svg+xml"}

MSG_CREATED = "검토 화면을 만들어 브라우저로 열었습니다."
MSG_CREATED_CLOSED = "검토 화면을 만들었습니다."
MSG_MISSING = "바뀐 점을 설명하는 문장이 빠진 저장 내용이 있어 검토 화면을 만들지 않았습니다."
MSG_FAILED = "검토 화면을 만들지 못했습니다. 원인을 확인해 이어서 처리합니다."
MSG_NEEDS_REVIEW = "검토 화면으로 확인을 받지 않은 작업이라 GitHub 에 올리지 않았습니다. 검토 화면을 먼저 보여 드리겠습니다."
MSG_REVIEW_STALE = "검토 화면을 보신 뒤 바뀐 내용이 있어 GitHub 에 올리지 않았습니다. 바뀐 내용으로 검토 화면을 다시 보여 드리겠습니다."
REVIEW_MESSAGES = {"needs-review": MSG_NEEDS_REVIEW, "review-stale": MSG_REVIEW_STALE}
REVIEW_DETAIL = "review-page 를 다시 실행해 검토 화면을 보여 주고 확인 질문을 하라."
MISSING_DETAIL = ("입력 JSON 의 changes 에 다음 commit 의 쉬운 문장을 넣고 다시 실행하라. 합친 commit 은 합치기 전 commit 수만큼 "
                  "문장 목록을 넣는다: {items}")


class RangeError(Exception):
    """올릴 범위를 정하지 못했을 때 올린다. 메시지가 그대로 detail 이 된다."""


def _failed(detail, message=MSG_FAILED):
    return {"status": "failed", "reason": "", "message": message, "detail": detail}


def upload_range(top, feature, deadline):
    """(올릴 branch 끝, 기준 목록) 이다. 기준에서 닿는 commit 은 뺀다. 목록이 비면 끝에서 닿는 commit 전체를 올린다."""
    number = pr_review.review_number(save_work.current_branch(top, deadline))
    if number is not None:
        # 리뷰 branch 는 원격 추적 설정 없이 만들므로 검토 요청의 branch 이름을 GitHub 에서 읽는다.
        head = pr_review._read_pr(top, number, deadline)["headRefName"]
        remote = f"refs/remotes/origin/{head}"
        if not save_work._ref_exists(top, remote, deadline):
            raise RangeError(f"GitHub 의 {head} 를 이 PC 에서 찾지 못했다. pr-start 를 다시 실행하라.")
        # sync-main 으로 최신 main 을 합치면 다른 사람이 main 에 올린 commit 도 들어온다. 그 commit 은 올릴 내용이 아니다.
        main = [save_work.REMOTE_REF] if save_work._ref_exists(top, save_work.REMOTE_REF, deadline) else []
        return "HEAD", [remote, *main]
    if shared_repo.repo_kind(top) == "shared":
        if not feature:
            raise RangeError("공유 대시보드 레포에서는 --feature 로 기능 이름을 넘겨라.")
        # upload·open-pr·switch-feature 처럼 검토 요청을 기다리는 branch 는 후보에서 뺀다.
        # record=False 라 GitHub 를 조회만 하고 branch 를 지우거나 닫힌 검토 요청 알림을 소비하지 않는다.
        pending = save_work.pending_filter(top, deadline, record=False)["excluded"]
        branch = save_work.feature_branch(top, feature, exclude=pending, deadline=deadline)
        if branch is None:
            raise RangeError(f"{feature} 기능의 작업 branch 가 없다.")
        return branch, [save_work.REMOTE_REF]
    return "HEAD", [save_work.REMOTE_REF] if save_work._ref_exists(top, save_work.REMOTE_REF, deadline) else []


def reviewable_commits(top, ref, bases, deadline):
    """ref 에서 닿고 bases 에서 닿지 않는 검토할 commit 을 오래된 순서로 돌려준다.

    GitHub 의 코드를 들여온 합치기 commit(exempt_merge)만 뺀다. 이 PC 에만 있는 쪽을 합친 합치기 commit 은
    그 자체로 검토하지 않은 내용을 실을 수 있으므로 다른 commit 처럼 문장을 받고 검토한다.

    bases 는 기준 목록이다(None 이나 하나의 이름도 받는다). 기준이 없는 첫 업로드에서 예전 기록을 그대로 둔 폴더면,
    표식 파일을 처음 넣은 commit 보다 앞선 commit 을 맨 앞의 한 항목으로 묶는다(old 에 commit 수).
    """
    bases = [bases] if isinstance(bases, str) else [base for base in bases or [] if base]
    old = [] if bases else _old_history(top, ref, deadline)
    commits = [old[0]] if old else []
    excludes = [f"^{base}" for base in bases] + [f"^{sha}" for sha in (old[1] if old else [])]
    out = gitcmd.git(top, "log", "--reverse", "--format=%H%x1f%P%x1f%cI%x1f%s%x1f%B%x1e", ref, *excludes,
                     "--", deadline=deadline)
    for record in out.split("\x1e"):
        if not record.strip():
            continue
        sha, parents, when, subject, body = record.strip("\n").split("\x1f", 4)
        parents = parents.split()
        if len(parents) > 1 and exempt_merge(top, parents, deadline):
            continue
        status = _commit_status(top, sha, deadline, parents[0] if len(parents) > 1 else None)
        commits.append({"sha": sha, "time": when, "subject": subject, "files": [path for group in status.values()
                                                                                for path in group],
                        "status": status, "folded": _folded(body)})
    return commits


def review_shas(top, ref, bases, deadline):
    """reviewable_commits 와 같은 규칙으로 고른 commit 번호 목록이다. 예전 기록 묶음은 만들지 않는다."""
    bases = [bases] if isinstance(bases, str) else [base for base in bases or [] if base]
    out = gitcmd.git(top, "log", "--format=%H %P", ref, *[f"^{base}" for base in bases], "--", deadline=deadline)
    shas = []
    for line in out.splitlines():
        if not line.strip():
            continue
        sha, *parents = line.split()
        if len(parents) > 1 and exempt_merge(top, parents, deadline):
            continue
        shas.append(sha)
    return shas


def exempt_merge(top, parents, deadline):
    """합치기 commit 이 GitHub 의 코드를 들여온 것인가.

    첫 부모가 아닌 부모가 GitHub 쪽 이름(refs/remotes/origin/*)에서 닿으면 그렇다고 본다. sync-main, upload 의 충돌 해결,
    리뷰 branch 의 최신 main 합치기가 그렇다. 이 PC 에만 있는 쪽을 합친 commit 은 검토 대상으로 남긴다.
    """
    for parent in parents[1:]:
        code, out, _ = gitcmd.git_try(top, "for-each-ref", "--count=1", "--format=%(refname)", "--contains", parent,
                                      "refs/remotes/origin/", deadline=deadline)
        if code == 0 and out.strip():
            return True
    return False


def _commit_status(top, sha, deadline, first_parent=None):
    """commit 이 바로 앞 저장 내용(합치기 commit 은 첫 부모)과 비교해 {"new", "modified", "deleted"} 로 나눈 파일 이름이다."""
    sides = [first_parent, sha] if first_parent else [sha]
    entries = gitcmd.git_z(top, "diff-tree", "-r", "--root", "--no-commit-id", "--no-renames", "--name-status", "-z",
                           *sides, deadline=deadline)
    status = {"new": [], "modified": [], "deleted": []}
    for code, path in zip(entries[0::2], entries[1::2]):
        status[{"A": "new", "D": "deleted"}.get(code[:1], "modified")].append(path)
    return status


def _old_history(top, ref, deadline):
    """(묶은 항목, 표식 파일을 처음 넣은 commit 의 부모 목록) 이다. 그 commit 앞에 commit 이 없으면 None 이다.

    starting-feature-repo 는 예전 기록이 깨끗하면 그 위에 표식 파일을 넣는 commit 을 만든다. 그보다 앞선 commit 은
    이 플러그인을 쓰기 전의 기록이라 commit 마다 문장을 받지 않고 한 문장으로 받는다.
    """
    added = gitcmd.git(top, "log", "--reverse", "--diff-filter=A", "--format=%H", ref, "--", save_work.MARKER,
                       deadline=deadline).split()
    if not added:
        return None
    parents = gitcmd.git(top, "rev-parse", f"{added[0]}^@", deadline=deadline).split()
    if not parents:
        return None
    count = len(gitcmd.git(top, "rev-list", *parents, "--", deadline=deadline).split())
    when = gitcmd.git(top, "log", "-1", "--format=%cI", parents[0], "--", deadline=deadline).strip()
    # 예전 기록은 처음 올리는 내용이라 그 끝의 파일이 모두 새 파일이다.
    files = sorted(shared_repo.tree_blobs(top, parents[0], deadline))
    item = {"sha": parents[0], "time": when, "subject": f"이 플러그인을 쓰기 전에 저장한 commit {count}개(한 문장으로 쓴다)",
            "files": files, "status": {"new": files, "modified": [], "deleted": []}, "folded": [], "old": count}
    return item, parents


def _ref_name(top, ref, deadline):
    """검토 기록의 항목 이름이다. 올릴 branch 의 이름을 쓴다."""
    return ref if ref != "HEAD" else (save_work.current_branch(top, deadline) or "HEAD")


def check_reviewed(top, feature, token, deadline, branch=None):
    """올릴 내용이 검토 화면에 보인 내용과 같으면 None 을, 아니면 needs-review 나 review-stale 을 돌려준다.

    확인값이 기록과 같고, 지금 올릴 commit(GitHub 의 코드를 들여온 합치기 commit 은 빼고)이 모두 검토한 commit 이면
    같다고 본다. 이 PC 에만 있는 쪽을 합친 합치기 commit 은 빠지지 않으므로 검토 뒤에 생기면 멈춘다. 검토하지 않은 commit 이 있어도 올릴 branch 끝의 파일 내용(tree)이
    검토할 때와 같으면 같다고 본다. 첫 업로드에서 예전 기록을 빼고 다시 만든 commit 과 fold-unpushed 로 합친 commit 이 그렇다.
    표식 파일(.kiwoom-feature)만 다른 것도 같다고 본다. 첫 업로드에서 prepare-upload 가 표식에 issue·team-shared 를 적고
    upload 가 그 변경을 commit 하기 때문이다. 이 규칙은 commit 목록이 아니라 파일 내용으로 보므로 그 commit 이 검토에 없어도 통과한다.
    branch 를 넘기면 검토 범위의 branch 가 실제로 올릴 branch 와 다를 때 needs-review 로 멈춘다.
    """
    if not token:
        return "needs-review"
    try:
        ref, bases = upload_range(top, feature, deadline)
    except (RangeError, save_work.BranchChoiceError):
        return "needs-review"
    name = _ref_name(top, ref, deadline)
    if branch is not None and name != branch:
        return "needs-review"
    record = read_record(top, name)
    if not isinstance(record, dict) or not record.get("token"):
        return "needs-review"
    if record["token"] != token:
        return "review-stale"
    reviewed = set(record.get("commits") or [])
    if all(item["sha"] in reviewed for item in reviewable_commits(top, ref, bases, deadline)):
        return None
    tree = gitcmd.git(top, "rev-parse", f"{ref}^{{tree}}", deadline=deadline).strip()
    if tree == record.get("tree") or _marker_only(top, record.get("tree"), tree, deadline):
        return None
    return "review-stale"


def _marker_only(top, old, new, deadline):
    """두 tree 의 차이가 표식 파일 하나뿐인가. 기록에 tree 가 없거나 그 tree 를 읽지 못하면 아니라고 본다."""
    if not old:
        return False
    code, out, _ = gitcmd.git_try(top, "diff", "--name-only", "-z", old, new, deadline=deadline)
    return code == 0 and [path for path in out.split("\0") if path] == [save_work.MARKER]


def review_stop(status):
    """check_reviewed 가 멈춘 결과의 공통 항목이다."""
    return {"status": status, "reason": "", "message": REVIEW_MESSAGES[status], "detail": REVIEW_DETAIL}


def _folded(body):
    """fold-unpushed 가 만든 commit 이면 합치기 전 commit 의 [{"time", "subject"}] 를, 아니면 [] 를 돌려준다."""
    folded = []
    for line in save_work.fold_lines(body) or []:
        when, _, subject = line.partition(" ")
        if _when(when) is not None:
            folded.append({"time": when, "subject": subject})
    return folded


def read_record(top, ref_name):
    """그 branch 의 검토 기록이다. 없으면 None 이다."""
    return _read_records(save_work.git_dir(top)).get(ref_name)


def _read_records(gdir):
    try:
        data = json.loads((Path(gdir) / RECORD).read_text(encoding="utf-8"))
    except (OSError, ValueError):
        return {}
    return data if isinstance(data, dict) else {}


def _write_record(gdir, ref_name, entry):
    records = _read_records(gdir)
    records[ref_name] = entry
    (Path(gdir) / RECORD).write_text(json.dumps(records, indent=1), encoding="utf-8")


def _token(tree, shas):
    text = json.dumps({"tree": tree, "commits": shas}, sort_keys=True)
    return hashlib.sha256(text.encode("utf-8")).hexdigest()[:12]


def _texts(value):
    if isinstance(value, str):
        value = [value]
    return [str(item) for item in value or [] if str(item).strip()]


def _load_input(path):
    data = json.loads(Path(path).read_text(encoding="utf-8-sig"))
    if not isinstance(data, dict):
        raise ValueError("입력 JSON 은 객체여야 한다.")
    changes = data.get("changes") or {}
    if not isinstance(changes, dict):
        raise ValueError("입력 JSON 의 changes 는 객체여야 한다.")
    # conclusion 이 결론 문장이다. 첫 안의 summary 도 받는다.
    conclusion = _texts(data.get("conclusion"))[:2] or _texts(data.get("summary"))[:3]
    return {
        "conclusion": conclusion,
        "changes": changes,
        "checks": [item for item in data.get("checks") or [] if isinstance(item, dict)],
        "unchecked": _texts(data.get("unchecked")),
        "runs": [item for item in data.get("runs") or [] if isinstance(item, dict)],
        "notice": str(data["notice"]) if data.get("notice") else "",
        "compare": data["compare"] if isinstance(data.get("compare"), dict) else None,
    }


def _sentence(value, folded):
    """commit 의 문장이다. 합친 commit 은 folded 와 길이가 같은 목록이어야 한다. 맞지 않으면 None 이다.

    첫 안의 객체 형식({"text", ...})이면 text 만 같은 규칙으로 본다. 이전·이후 비교는 입력의 compare 한 쌍으로만 받는다
    (사용자 결정, 2026-12-02).
    """
    if isinstance(value, dict):
        return _sentence(value.get("text"), folded)
    if folded:
        if isinstance(value, list) and len(value) == len(folded) and all(
                isinstance(item, str) and item.strip() for item in value):
            return value
        return None
    return value if isinstance(value, str) and value.strip() else None


def _match(commits, changes):
    """(commit 마다 문장, 문장이 빠진 commit) 이다. changes 의 키는 commit 번호의 앞 7자리 이상이다."""
    keys = [(str(key).strip().lower(), value) for key, value in changes.items()]
    keys = [(key, value) for key, value in keys if SHA_KEY.fullmatch(key)]
    sentences, missing = {}, []
    for item in commits:
        found = None
        for key, value in keys:
            if item["sha"].startswith(key):
                found = value
        sentence = _sentence(found, item["folded"])
        if sentence is None:
            missing.append(item)
        else:
            sentences[item["sha"]] = sentence
    return sentences, missing


# ── 저장 프로그램이 직접 확인하는 사실 ──
# 화면의 「프로그램이 확인」 표시는 아래 값에만 붙인다. Claude 가 넘긴 JSON 값에는 붙이지 않는다.

FILE_KINDS = {
    "엑셀 파일": {".xlsx", ".xls", ".xlsm", ".xlsb"},
    "이미지 파일": {".png", ".jpg", ".jpeg", ".gif", ".webp", ".bmp", ".ico"},
    "PDF 파일": {".pdf"},
    "워드 파일": {".docx", ".doc"},
    "파워포인트 파일": {".pptx", ".ppt"},
    "한글 파일": {".hwp", ".hwpx"},
    "노트북 파일": {".ipynb"},
}


def _kind(path):
    suffix = Path(path).suffix.lower()
    return next((name for name, suffixes in FILE_KINDS.items() if suffix in suffixes), "그 밖의 파일")


def _text(raw):
    """파일 내용을 글자로 읽는다. NUL 이 있거나 utf-8·cp949 로 읽히지 않으면 None 이다(이진 파일)."""
    return None if b"\0" in raw else rules.decode(raw)


def _notebook_outputs(text):
    """노트북에 실행 결과가 남았으면 True, 없으면 False, 읽지 못하면 None 이다."""
    try:
        cells = json.loads(text).get("cells") if text is not None else None
    except (ValueError, AttributeError):
        return None
    if not isinstance(cells, list):
        return None
    return any(isinstance(cell, dict) and cell.get("outputs") for cell in cells)


def doc_exemption(top, feature, data, deadline):
    """upload 가 검사하지 않고 올리는 기능 설명 문서(docs/<기능>.pdf·docx, 크기 상한 안)를 고르는 함수다.

    upload 와 같은 규칙을 쓴다. 리뷰 branch 는 검토 요청 검사(save_work._is_doc_exception)처럼 어느 기능의 문서든,
    공유 대시보드의 기능 branch 는 올리기 직전 검사(save_work._branch_hits)처럼 그 기능의 문서만 뺀다.
    """
    if pr_review.review_number(save_work.current_branch(top, deadline)) is not None:
        return lambda path, size: save_work._is_doc_exception(top, path, size, data)
    if feature and shared_repo.repo_kind(top) == "shared":
        return lambda path, size: shared_repo.is_feature_doc(path, feature) and size <= save_work.rules_max_bytes(data)
    return lambda path, size: False


def program_facts(top, ref, bases, commits, deadline, feature=None):
    """올라갈 파일의 분류, 비밀값 검사, 내용을 읽지 못한 파일, 노트북 실행 결과다.

    기준(올라가 있는 쪽 끝)과 올릴 끝을 비교한다. 기준이 없는 첫 업로드는 올릴 끝의 파일이 모두 새 파일이다.
    기준이 있으면 이번에 올릴 저장 내용이 건드린 파일만 본다. 공유 코드에 다른 사람이 올린 변경을 섞지 않기 위해서다.
    비밀값 검사는 upload 가 올리기 직전에 하는 검사(save_work._branch_hits)처럼 올릴 끝의 파일 내용을 rules 규칙으로 본다.
    중간에 저장했다가 지운 내용은 보지 않는다. 이름·크기로 데이터 파일에 해당하면 blocked 에 넣는다.
    """
    head = shared_repo.tree_blobs(top, ref, deadline)
    old = shared_repo.tree_blobs(top, bases[0], deadline) if bases else {}
    touched = {path for item in commits for path in item["files"]} if bases else set(head)
    files = {"new": [], "modified": [], "deleted": []}
    for path in sorted(touched):
        if path in head and path not in old:
            files["new"].append(path)
        elif path in head and head[path] != old[path]:
            files["modified"].append(path)
        elif path in old and path not in head:
            files["deleted"].append(path)
    uploaded = files["new"] + files["modified"]
    data = rules.load(save_work.RULES_PATH)
    sizes = gitcmd.blob_sizes(top, [head[path] for path in uploaded], deadline)
    exempt = doc_exemption(top, feature, data, deadline)
    # 기능 설명 문서는 upload 가 판정 없이 올린다. 화면도 판정하지 않고, 내용은 읽지 못한 파일로 보인다.
    docs = [path for path in uploaded if head[path] in sizes and exempt(path, sizes[head[path]])]
    # 이름과 크기로 먼저 판정한다(rules.judge 와 같은 순서). 데이터 파일은 upload 가 올리지 않는 파일이다.
    named = {path: rules.classify(data, path, sizes[head[path]], None) for path in uploaded
             if head[path] in sizes and path not in docs}
    blocked = sorted(path for path, verdict in named.items() if verdict and verdict[0] == "data")
    secrets = [path for path, verdict in named.items() if verdict and verdict[0].startswith("secret")]
    reading = [path for path in uploaded if path in named and named[path] is None]
    contents = gitcmd.blob_contents(top, [head[path] for path in reading], deadline)
    # upload 의 검사는 rules.TEXT_SUFFIXES 의 파일만 내용을 읽는다. 화면은 확장자가 없거나 낯선 파일도 글자로 읽히면 읽는다.
    # 읽지 못한 파일은 검사한 파일로 세지 않고 「내용을 읽지 못한 파일」로 보인다.
    checked = list(secrets)
    unread = [path for path in uploaded if path not in named]  # 기능 설명 문서와, 하위 모듈처럼 크기를 읽지 못한 항목
    texts = {}
    for path in reading:
        text = _text(contents.get(head[path], b""))
        if text is None:
            unread.append(path)
            continue
        texts[path] = text
        checked.append(path)
        verdict = rules.classify(data, path, sizes[head[path]], text)
        if verdict and verdict[0].startswith("secret"):
            secrets.append(path)
    notebooks = [path for path in uploaded if path.lower().endswith(".ipynb") and path not in blocked]
    outputs = []
    for path in notebooks:
        result = _notebook_outputs(texts.get(path))
        if result is None:
            unread.append(path)
        elif result:
            outputs.append(path)
    return {"files": files, "checked": len(set(checked)), "secrets": sorted(set(secrets)),
            "unread": sorted(set(unread)), "blocked": blocked, "notebooks": notebooks, "outputs": outputs}


def destination(top):
    """올라가는 곳이다. 코드에서 확인한 사실만 적고, 모르는 값은 모른다고 적는다.

    기능 저장소는 prepare-upload 가 비공개(--private)로 만든다. 이미 있는 저장소의 공개 설정은 GitHub 에 묻지 않으므로
    확인하지 않았다고 적는다. 읽을 수 있는 팀은 표식 파일의 team 이다(prepare-upload 가 읽기 권한만 준다).
    """
    parsed = save_work.parse_remote(save_work.origin_url(top) or "")
    if shared_repo.repo_kind(top) == "shared":
        name = parsed[1] if parsed else "(이름을 확인하지 못했습니다)"
        return {"place": f"회사 GitHub 의 공유 대시보드 코드 저장소 {name}", "other": False,
                "who": "이 대시보드를 함께 쓰는 개발자가 읽을 수 있습니다.",
                "outside": "공개 설정은 이 화면을 만들 때 확인하지 않았습니다.", "outside_warn": True}
    marker = save_work.read_marker(top)
    team = marker.get("team")
    # 팀의 한글 이름은 코드에 없어 표식의 영문 이름을 그대로 보인다.
    if not team:
        who = "아직 정해지지 않았습니다."
    elif marker.get("team-shared"):
        who = f"{team} 팀(영문 팀 이름)이 읽을 수 있습니다. 고칠 수는 없습니다."
    else:
        who = f"올릴 때 {team} 팀(영문 팀 이름)에 읽기 권한을 줍니다. 고칠 권한은 주지 않습니다."
    if parsed:
        owner, name = parsed
        company = owner.lower() == save_work.ORG.lower()
        place = f"회사 GitHub 의 코드 저장소 {name}" if company else f"회사 GitHub 가 아닌 곳의 코드 저장소 {owner}/{name}"
        return {"place": place, "other": not company, "who": who, "outside_warn": True,
                "outside": "저장 프로그램은 코드 저장소를 비공개로 만듭니다. 지금 공개 설정은 이 화면을 만들 때 확인하지 않았습니다."}
    if marker.get("name"):
        return {"place": f"회사 GitHub 에 새로 만들 비공개 코드 저장소 {marker['name']}", "other": False, "who": who,
                "outside": "비공개로 만들어 회사 밖에서는 볼 수 없습니다."}
    return {"place": "아직 정해지지 않았습니다.", "other": False, "who": who, "outside": "아직 정해지지 않았습니다."}


def _when(text):
    try:
        return datetime.fromisoformat(text.replace("Z", "+00:00"))
    except ValueError:
        return None


def _clock(text, with_date):
    moment = _when(text)
    if moment is None:
        return ""
    return f"{moment.month}/{moment.day} {moment:%H:%M}" if with_date else f"{moment:%H:%M}"


def _e(text):
    return html.escape(str(text), quote=True)


# ── 화면 조각 ──

BADGE_PROGRAM = '<span class="badge badge--program">프로그램이 확인</span>'
BADGE_CLAUDE = '<span class="badge badge--claude">Claude 설명</span>'
BADGE_WARN = '<span class="badge badge--warn">확인 필요</span>'
PROGRAM_NOTE = "Claude 가 아니라 저장 프로그램이 파일을 직접 읽어 확인한 내용입니다."
# 적대 검토 지적 2: 프로그램 검사가 업무 데이터까지 본다고 읽히지 않도록 검사 결과 옆에 늘 붙인다.
PROGRAM_SCOPE = "고객 이름·금액 같은 업무 데이터는 프로그램이 검사하지 않습니다."
PROGRAM_SCOPE_CONCLUSION = PROGRAM_SCOPE + " Claude 가 확인한 내용은 「확인한 점」에 있습니다."
PROGRAM_SCOPE_CHECKS = PROGRAM_SCOPE + " Claude 가 확인한 내용은 아래 「Claude 설명」에 있습니다."


def _program(body):
    """「프로그램이 확인」 구획을 주석으로 감싼다. 시험이 이 구획에 Claude 문장이 없는지 본다."""
    return f"<!--program-->{body}<!--/program-->"


def _card(key, title, body, badge=""):
    return (f'<section class="kw-card" id="{key}"><div class="kw-card__head"><h2 class="kw-card__title">{_e(title)}</h2>'
            f'{badge}</div>{body}</section>')


def _counts(files):
    parts = [f"{label} {len(files[key])}개" for key, label in (("new", "새 파일"), ("modified", "고친 파일"),
                                                                 ("deleted", "지운 파일")) if files[key]]
    if not parts:
        return "없음"
    return "".join(f'<span class="nowrap">{_e(part)}{"," if index < len(parts) - 1 else ""}</span>'
                   for index, part in enumerate(parts))


def _kinds(paths):
    counts = {}
    for path in paths:
        counts[_kind(path)] = counts.get(_kind(path), 0) + 1
    return ", ".join(f"{name} {count}개" for name, count in counts.items())


def _names(paths):
    return ", ".join(_e(path) for path in paths) or "-"


def _file_groups(files):
    """자세히 보기 안의 새 파일 / 고친 파일 / 지운 파일 목록이다. 파일 이름은 여기에만 둔다."""
    if not any(files.values()):
        return ""
    rows = "".join(f"<dt>{label}</dt><dd>{_names(files[key])}</dd>"
                   for key, label in (("new", "새 파일"), ("modified", "고친 파일"), ("deleted", "지운 파일")))
    return f'<details><summary>자세히 보기</summary><dl class="file-groups">{rows}</dl></details>'


def _file_list(paths):
    if not paths:
        return ""
    return f'<details><summary>자세히 보기</summary><p class="file-list">{_names(paths)}</p></details>'


def _conclusion_html(data, facts, first_push):
    lines = "".join(f"<p>{_e(line)}</p>" for line in data["conclusion"])
    if data["unchecked"]:
        count = len(data["unchecked"])
        lines += (f'<p class="unread">{_e(f"Claude 가 점검하지 못한 파일 {count}개")}'
                  f'{BADGE_WARN}</p>')
    verdict = f'<div class="verdict">{BADGE_CLAUDE}<div class="lines">{lines}</div></div>' if lines else ""
    alert = ""
    if facts["secrets"]:
        alert += (f'<p class="alert">{NOTICE_ICON}<span>비밀번호나 접근 키로 보이는 값이 있습니다. '
                  f'올리기 전에 지워야 합니다.</span></p>')
    if facts["blocked"]:
        alert += (f'<p class="alert">{NOTICE_ICON}<span>올리면 안 되는 파일이 {len(facts["blocked"])}개 있습니다. '
                  f'엑셀·PDF 같은 데이터 파일이나 너무 큰 파일은 회사 GitHub 에 올리지 않습니다. 빼고 다시 저장해야 합니다.</span></p>')
    # 검사 범위는 올라갈 파일의 마지막 내용이다. 중간에 저장했다가 지운 내용은 보지 않는다.
    secret = (f'<span class="nowrap">찾음</span>{BADGE_WARN}' if facts["secrets"] else
              "올라갈 파일의 최종 내용에서 찾지 못함")
    unread = f'<span class="nowrap">{len(facts["unread"])}개</span>{BADGE_WARN}' if facts["unread"] else "없음"
    blocked = f'<span class="nowrap">{len(facts["blocked"])}개</span>{BADGE_WARN}' if facts["blocked"] else "없음"
    first = "회사 GitHub 에 처음 올리는 작업입니다." if first_push else "전에 올린 작업에 이어서 올립니다."
    grid = (f'<dl class="facts">'
            f'<div class="fact"><dt>비밀번호 · 접근 키 검사</dt><dd>{secret}</dd></div>'
            f'<div class="fact"><dt>올라갈 파일</dt><dd>{_counts(facts["files"])}</dd></div>'
            f'<div class="fact"><dt>내용을 읽지 못한 파일</dt><dd>{unread}</dd></div>'
            f'<div class="fact"><dt>올리면 안 되는 파일</dt><dd>{blocked}</dd></div>'
            f'<div class="fact"><dt>올리는 횟수</dt><dd>{_e(first)}</dd></div></dl>')
    head = f'<div class="facts-head">{BADGE_PROGRAM}<span class="note">{PROGRAM_NOTE}</span></div>'
    scope = f'<p class="scope-note">{_e(PROGRAM_SCOPE_CONCLUSION)}</p>'
    return _card("conclusion", "결론", verdict + _program(head + alert + grid + scope + _file_groups(facts["files"])))


def _destination_html(place):
    where = _e(place["place"]) + (f" {BADGE_WARN}" if place["other"] else "")
    body = (f'<dl class="kv"><dt>올라가는 곳</dt><dd>{where}</dd><dt>볼 수 있는 사람</dt><dd>{_e(place["who"])}</dd>'
            f'<dt>회사 밖</dt><dd>{_e(place["outside"])}{f" {BADGE_WARN}" if place.get("outside_warn") else ""}</dd></dl>')
    return _card("where", "올라가는 곳", _program(body), BADGE_PROGRAM)


NUMBER = re.compile(r"[\s0-9,.%+\-▲▼]+")


def _cell_class(cell, changed):
    """숫자로만 된 칸은 오른쪽으로 맞추고, ▲·▼ 로 시작하면 등락 색을 준다."""
    text = str(cell).strip()
    names = ["changed"] if changed else []
    if text and NUMBER.fullmatch(text):
        names.append("num")
        if text.startswith("▲"):
            names.append("rise")
        elif text.startswith("▼"):
            names.append("fall")
    return f' class="{" ".join(names)}"' if names else ""


def _table_html(columns, rows, changed=()):
    rows = [row for row in rows if isinstance(row, list)]
    numeric = {c for c in range(len(columns))
               if any(c < len(row) for row in rows)
               and all(c >= len(row) or NUMBER.fullmatch(str(row[c]).strip() or "x") for row in rows)}
    head = "".join((f'<th class="num">{_e(name)}</th>' if c in numeric else f"<th>{_e(name)}</th>")
                   for c, name in enumerate(columns))
    body = []
    for r, row in enumerate(rows):
        cells = []
        for c, cell in enumerate(row):
            mark = (r, c) in changed
            badge = '<span class="badge badge--changed">바뀜</span>' if mark else ""
            value = f"<b>{_e(cell)}</b>" if mark else _e(cell)
            cells.append(f"<td{_cell_class(cell, mark)}>{badge}{value}</td>")
        body.append("<tr>" + "".join(cells) + "</tr>")
    thead = f"<thead><tr>{head}</tr></thead>" if head else ""
    return f'<div class="table-box"><table>{thead}<tbody>{"".join(body)}</tbody></table></div>'


def _changed_cells(table):
    cells = set()
    for pair in table.get("changed") or []:
        if isinstance(pair, list) and len(pair) == 2 and all(isinstance(n, int) for n in pair):
            cells.add((pair[0], pair[1]))
    return cells


def _side_html(side, after):
    """이전이나 이후 한 칸이다. side 는 {"image"}·{"table"}·{"none"} 중 하나다. 없으면 빈 칸과 이유를 적는다."""
    side = side if isinstance(side, dict) else {}
    table = side.get("table")
    if isinstance(table, dict) and (table.get("columns") or table.get("rows")):
        label = "이후 결과" if after else "이전 결과"
        changed = _changed_cells(table) if after else set()
        return (f'<div><div class="pair-label">{label}</div>'
                f'{_table_html(table.get("columns") or [], table.get("rows") or [], changed)}</div>'), bool(changed)
    label = "이후" if after else "이전"
    if side.get("image"):
        return f'<div><div class="pair-label">{label}</div>{_image_html(side["image"])}</div>', False
    empty = "이후 화면이 없습니다." if after else "아직 이전 화면이 없습니다."
    why = f'<span class="why">{_e(side["none"])}</span>' if side.get("none") else ""
    return (f'<div><div class="pair-label">{label}</div><div class="capture-box capture-box--empty">'
            f'<span>{empty}</span>{why}</div></div>'), False


COMPARE_LEAD = "지금 회사 GitHub 에 있는 상태(이전)와 이번에 올릴 상태(이후)를 나란히 보여 드립니다."
FIRST_NO_BEFORE = "회사 GitHub 에 처음 올리는 작업이라 이전 상태가 없습니다."


def _compare_html(compare, first_push):
    """올릴 범위 전체의 이전·이후 한 쌍이다(사용자 결정, 2026-12-02). compare 가 없으면 빈 글자다.

    compare 는 {"before", "after"} 나 {"note"} 다. 처음 올리면 이전이 없으므로 이유를 적지 않았어도 그 이유를 보인다.
    """
    if not isinstance(compare, dict):
        return ""
    parts = []
    if isinstance(compare.get("before"), dict) or isinstance(compare.get("after"), dict):
        before = compare.get("before") if isinstance(compare.get("before"), dict) else {}
        if first_push and not before.get("none") and not before.get("image") and not before.get("table"):
            before = {"none": FIRST_NO_BEFORE}
        before_html, _ = _side_html(before, False)
        after_html, marked = _side_html(compare.get("after"), True)
        parts.append(f'<p class="no-visual">{_e(COMPARE_LEAD)}</p><div class="pair">{before_html}{after_html}</div>')
        if marked:
            parts.append('<p class="legend">「바뀜」 표시가 붙은 칸이 바뀐 값입니다.</p>')
    if compare.get("note"):
        parts.append(f'<p class="no-visual">{_e(compare["note"])}</p>')
    return f'<div class="compare">{"".join(parts)}</div>' if parts else ""


def _changes_html(commits, sentences, compare=None, first_push=False):
    times = [item["time"] for item in commits] + [fold["time"] for item in commits for fold in item["folded"]]
    days = {moment.date() for moment in map(_when, times) if moment is not None}
    with_date = len(days) > 1
    rows = []
    for item in commits:
        sentence = sentences[item["sha"]]
        subs = ""
        if item["folded"]:
            # 합친 묶음은 마지막으로 저장한 시간을 한 줄에 쓰고, 합치기 전 문장을 시간 순서로 아래에 적는다.
            when = item["folded"][-1]["time"]
            text = f"아래 {len(item['folded'])}번의 수정을 함께 저장했습니다."
            subs = "".join(f"<li><time>{_e(_clock(fold['time'], with_date))}</time><span>{_e(line)}</span></li>"
                           for fold, line in zip(item["folded"], sentence))
            subs = f'<ul class="sub-rows">{subs}</ul>'
        else:
            when, text = item["time"], sentence
        head = f'<div class="row"><time>{_e(_clock(when, with_date))}</time><span>{_e(text)}</span></div>'
        indent = subs + _file_groups(item["status"])
        rows.append(f'<li>{head}<div class="indent">{indent}</div></li>')
    return _compare_html(compare, first_push) + f'<ol class="changes">{"".join(rows)}</ol>'


def _checks_html(data, facts):
    scope = "중간에 저장했다가 지운 내용과 내용을 읽지 못한 파일은 이 검사에 들어가지 않습니다."
    if facts["secrets"]:
        found = f"검사한 파일 {facts['checked']}개 중 {len(facts['secrets'])}개에서 찾았습니다."
        secret = (f'<span class="unread">{_e(found)}'
                  f'{BADGE_WARN}</span>올리기 전에 지워야 합니다.{_file_list(facts["secrets"])}')
    elif facts["checked"]:
        secret = _e(f"검사한 파일 {facts['checked']}개의 최종 내용에서 찾지 못했습니다. {scope}")
    else:
        secret = "내용을 읽어 검사한 파일이 없습니다."
    if facts["blocked"]:
        blocked = (f'<span class="unread"><span class="nowrap">{_e(_kinds(facts["blocked"]))}</span>{BADGE_WARN}</span>'
                   f'데이터 파일이나 너무 큰 파일이라 회사 GitHub 에 올리지 않는 파일입니다. 빼고 다시 저장해야 합니다.'
                   f'{_file_list(facts["blocked"])}')
    else:
        blocked = "없습니다."
    if not facts["notebooks"]:
        notebook = "노트북 파일이 없어 지울 실행 결과도 없습니다."
    elif facts["outputs"]:
        left = f"노트북 파일 {len(facts['outputs'])}개에 실행 결과가 남아 있습니다."
        notebook = (f'<span class="unread">{_e(left)}'
                    f'{BADGE_WARN}</span>{_file_list(facts["outputs"])}')
    else:
        notebook = _e(f"노트북 파일 {len(facts['notebooks'])}개에 실행 결과가 남아 있지 않습니다.")
    if facts["unread"]:
        unread = (f'<span class="unread"><span class="nowrap">{_e(_kinds(facts["unread"]))}</span>{BADGE_WARN}</span>'
                  f'이 파일은 프로그램이 내용을 읽지 못합니다. 직접 열어 고객 정보가 없는지 확인해 주세요.'
                  f'{_file_list(facts["unread"])}')
    else:
        unread = "없습니다."
    program = (f'<div class="check-group"><div class="group-head">{BADGE_PROGRAM}</div>'
               + _program(f'<dl class="kv"><dt>비밀번호 · 접근 키</dt><dd>{secret}</dd>'
                          f'<dt>고객 이름 · 금액</dt><dd>{_e(PROGRAM_SCOPE_CHECKS)}</dd>'
                          f'<dt>노트북 실행 결과</dt><dd>{notebook}</dd>'
                          f'<dt>확인하지 못한 파일</dt><dd>{unread}</dd>'
                          f'<dt>올리면 안 되는 파일</dt><dd>{blocked}</dd></dl>') + "</div>")
    if data["checks"]:
        rows = [[item.get("found", ""), item.get("choice", ""), item.get("result", "")] for item in data["checks"]]
        claude = _table_html(["있었던 값", "고르신 처리", "결과"], rows)
    else:
        claude = "<p>따로 확인해 주실 내용은 없었습니다.</p>"
    # Claude 가 점검하지 못했다고 넘긴 파일 중 프로그램이 이미 찾은 파일은 한 번만 적는다.
    extra = [name for name in data["unchecked"] if name not in facts["unread"]]
    if extra:
        claude += (f'<p class="gap unread">{_e(f"Claude 가 점검하지 못한 파일이 {len(extra)}개 있습니다.")}{BADGE_WARN}</p>'
                   f'{_file_list(extra)}')
    return program + f'<div class="check-group"><div class="group-head">{BADGE_CLAUDE}</div>{claude}</div>'


def _image_html(path):
    try:
        full = Path(path)
        data = full.read_bytes()
    except (OSError, ValueError, TypeError):
        return '<div class="capture"><div class="capture-box">이미지를 찾지 못했습니다.</div></div>'
    kind = IMAGE_TYPES.get(full.suffix.lower(), "image/png")
    encoded = base64.b64encode(data).decode("ascii")
    return f'<div class="capture"><img src="data:{kind};base64,{encoded}" alt="실행 화면"></div>'


def _runs_html(runs):
    if not runs:
        return "<p>실행해 본 결과가 없습니다.</p>"
    parts = []
    for run in runs:
        piece = []
        if run.get("text"):
            piece.append(f"<p>{_e(run['text'])}</p>")
        if run.get("image"):
            piece.append(_image_html(run["image"]))
        table = run.get("table")
        if isinstance(table, dict) and (table.get("columns") or table.get("rows")):
            piece.append(_table_html(table.get("columns") or [], table.get("rows") or []))
        if run.get("omitted"):
            piece.append(f'<p class="table-note">{_e(run["omitted"])}</p>')
        parts.append(f'<div class="run">{"".join(piece)}</div>')
    return "".join(parts)


NEXT_STEPS = (
    "<p>확인하셨으면 대화창으로 돌아가 아래 답 3가지 중 하나로 답해 주세요.</p><ul class=\"answers\">"
    "<li><b>「확인했어요, 올려 주세요」</b><span>지금 회사 GitHub 에 올립니다.</span></li>"
    "<li><b>「확인했어요, 나중에 올릴게요」</b><span>올리지 않고 이 PC 에만 저장해 둡니다.</span></li>"
    "<li><b>「고칠 곳이 있어요」</b><span>고칠 곳을 대화창에 적어 주시면 고친 뒤 이 화면을 다시 보여 드립니다.</span></li></ul>"
)

NOTICE_ICON = ('<svg width="14" height="14" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.7" '
               'stroke-linecap="round" stroke-linejoin="round"><path d="m21.73 18-8-14a2 2 0 0 0-3.48 0l-8 14A2 2 0 0 0 '
               '4 21h16a2 2 0 0 0 1.73-3"/><path d="M12 9v4"/><path d="M12 17h.01"/></svg>')

# 색·글자 크기·간격은 designing-kiwoom-frontend 스킬의 토큰 중 이 화면이 쓰는 값만 옮겼다(목업 docs/superpowers/mockups/2026-12-02-upload-review-page-v2.html).
# 낮과 밤은 OS 설정을 따른다. 「확인 필요」 글자는 새 색을 만들지 않고 낮 --warn-ink, 밤 --warn-text 를 쓴다.
# 밤의 --warn-ink(#3D2000)는 어두운 면 위에서 읽히지 않기 때문이다.
STYLE = """
:root {
  --bg-app: #FFFFFF; --bg-surface: #FFFFFF; --bg-sunken: #F4F6FA;
  --text-primary: #1A1A1A; --text-secondary: #5D5D5D; --text-tertiary: #6E6E6E; --link: #2A5FA0;
  --border-light: #E5E5E5; --border-medium: #D1D1D1;
  --accent: #3F5A80; --accent-weak: #E8EBF0;
  --warn: #E98B33; --warn-weak: #FCEFE2; --warn-ink: #4F2800; --warn-text: #F26A00;
  --rise: #E5202B; --fall: #2A5FA0;
  --radius-sm: 6px; --radius-md: 10px; --w-bold: 700;
  --sp-xs: 4px; --sp-sm: 8px; --sp-md: 16px; --sp-lg: 24px; --sp-12: 12px; --sp-20: 20px;
  --fs-metric: 17px; --fs-body: 14px; --fs-sub: 13px; --fs-label: 12px; --fs-badge: 11px; --lead-relaxed: 1.6;
}
@media (prefers-color-scheme: dark) {
  :root {
    --bg-app: #0F1013; --bg-surface: #16181C; --bg-sunken: #282C35;
    --text-primary: #F2F4F7; --text-secondary: #A8B0BC; --text-tertiary: #98A0AC; --link: #6FB0FF;
    --border-light: #2A2E35; --border-medium: #3A414A;
    --accent: #7FA3D6; --accent-weak: #232932;
    --warn: #E08A4E; --warn-weak: #2E2622; --warn-ink: #3D2000; --warn-text: #FF9A4D;
    --rise: #FF5A50; --fall: #6FB0FF;
  }
}
*, *::before, *::after { box-sizing: border-box; }
body { margin: 0; background: var(--bg-app); color: var(--text-primary); font-family: 'Malgun Gothic', '맑은 고딕', sans-serif;
  font-size: 14px; line-height: var(--lead-relaxed); font-variant-numeric: tabular-nums; }
html { scrollbar-color: var(--border-medium) var(--bg-app); scrollbar-width: thin; }
.content { max-width: 880px; margin-inline: auto; padding: var(--sp-lg) var(--sp-md) 64px; word-break: keep-all; overflow-wrap: break-word; }
.content .page-title { margin: 0; font-size: var(--fs-metric); font-weight: var(--w-bold); }
.content .page-sub { margin: var(--sp-xs) 0 var(--sp-md); font-size: var(--fs-sub); color: var(--text-secondary); }
.content .kw-card { margin-bottom: var(--sp-md); padding: var(--sp-20); border: 1px solid var(--border-light); border-radius: var(--radius-md); background: var(--bg-surface); }
.content .kw-card__head { display: flex; align-items: center; gap: var(--sp-sm); margin-bottom: var(--sp-12); }
.content .kw-card__title { margin: 0; font-size: var(--fs-body); font-weight: var(--w-bold); }
.content p { margin: 0; font-size: var(--fs-body); }
.content .nowrap { white-space: nowrap; }
.content .gap { margin-top: var(--sp-12); }
.content .badge { display: inline-flex; align-items: center; height: 20px; padding: 0 var(--sp-sm); border-radius: var(--radius-sm); font-size: var(--fs-badge); font-weight: var(--w-bold); white-space: nowrap; flex: none; }
.content .badge--program, .content .badge--changed { background: var(--accent-weak); color: var(--accent); }
.content .badge--claude { background: var(--bg-sunken); color: var(--text-secondary); }
.content .badge--warn { background: var(--warn-weak); color: var(--warn-ink); }
@media (prefers-color-scheme: dark) { .content .badge--warn, .content .alert { color: var(--warn-text); } }
.content .alert { display: flex; align-items: center; gap: var(--sp-sm); margin: 0 0 var(--sp-md); padding: var(--sp-sm) var(--sp-12); border-radius: var(--radius-sm); background: var(--warn-weak); color: var(--warn-ink); font-weight: var(--w-bold); }
.content .alert svg { flex: none; color: var(--warn); }
.content .verdict { display: flex; align-items: baseline; gap: var(--sp-sm); }
.content .lines p + p { margin-top: var(--sp-xs); }
.content .facts-head { display: flex; align-items: center; gap: var(--sp-sm); margin: 0 0 var(--sp-sm); }
.content .verdict + .facts-head { margin-top: var(--sp-md); padding-top: var(--sp-md); border-top: 1px solid var(--border-light); }
.content .facts-head .note { font-size: var(--fs-label); color: var(--text-secondary); }
.content .facts { display: grid; grid-template-columns: repeat(auto-fit, minmax(184px, 1fr)); gap: var(--sp-sm); margin: 0; }
.content .fact { padding: var(--sp-12) var(--sp-md); border-radius: var(--radius-sm); background: var(--bg-sunken); }
.content .fact dt { font-size: var(--fs-label); color: var(--text-secondary); white-space: nowrap; }
.content .fact dd { display: flex; flex-wrap: wrap; align-items: center; gap: var(--sp-xs) var(--sp-sm); margin: var(--sp-xs) 0 0; font-size: var(--fs-body); font-weight: var(--w-bold); }
.content .kv { display: grid; grid-template-columns: max-content 1fr; gap: var(--sp-sm) var(--sp-md); margin: 0; font-size: var(--fs-body); }
.content .kv dt { color: var(--text-secondary); white-space: nowrap; }
.content .kv dd { margin: 0; }
.content .unread { display: flex; align-items: center; gap: var(--sp-sm); flex-wrap: wrap; }
.content ol.changes { list-style: none; margin: 0; padding: 0; }
.content ol.changes > li { padding: var(--sp-md) 0; border-bottom: 1px solid var(--border-light); }
.content ol.changes > li:first-child { padding-top: 0; }
.content ol.changes > li:last-child { border-bottom: 0; padding-bottom: 0; }
.content .row { display: flex; gap: var(--sp-12); align-items: baseline; font-size: var(--fs-body); }
.content .row time { flex: none; width: 44px; color: var(--text-secondary); }
.content .indent { margin-left: 56px; }
.content .sub-rows { margin: var(--sp-xs) 0 0; padding: 0; list-style: none; }
.content .sub-rows li { display: flex; gap: var(--sp-12); font-size: var(--fs-sub); color: var(--text-secondary); padding-top: var(--sp-xs); }
.content .sub-rows time { flex: none; width: 44px; }
.content .pair { display: grid; grid-template-columns: minmax(0, 1fr) minmax(0, 1fr); gap: var(--sp-md); margin-top: var(--sp-12); }
.content .pair-label { margin-bottom: var(--sp-xs); font-size: var(--fs-label); font-weight: var(--w-bold); color: var(--text-secondary); }
.content .pair .capture { margin: 0; }
.content .capture-box { display: flex; flex-direction: column; align-items: center; justify-content: center; gap: var(--sp-xs); height: 168px; padding: var(--sp-md); border-radius: var(--radius-md); background: var(--bg-sunken); color: var(--text-secondary); font-size: var(--fs-sub); text-align: center; }
.content .capture-box--empty { background: transparent; border: 1px dashed var(--border-medium); }
.content .capture-box .why { font-size: var(--fs-label); }
.content .run .capture-box { height: 220px; }
.content .no-visual { margin-top: var(--sp-sm); font-size: var(--fs-sub); color: var(--text-secondary); }
.content .scope-note { margin-top: var(--sp-sm); font-size: var(--fs-sub); color: var(--text-secondary); }
.content .compare { margin-bottom: var(--sp-md); padding-bottom: var(--sp-md); border-bottom: 1px solid var(--border-light); }
.content .legend { margin-top: var(--sp-sm); font-size: var(--fs-label); color: var(--text-secondary); }
.content details { margin-top: var(--sp-sm); font-size: var(--fs-sub); }
.content summary { display: inline-block; cursor: pointer; color: var(--link); text-decoration: underline; text-underline-offset: 3px; }
.content .file-groups { display: grid; grid-template-columns: max-content 1fr; gap: var(--sp-xs) var(--sp-md); margin: var(--sp-sm) 0 0; }
.content .file-groups dt { white-space: nowrap; color: var(--text-secondary); }
.content .file-groups dd { margin: 0; }
.content .file-list { margin-top: var(--sp-xs); font-size: var(--fs-sub); color: var(--text-secondary); }
.content .table-box { overflow-x: auto; }
.content table { width: 100%; border-collapse: separate; border-spacing: 0; }
.content th { text-align: left; font-size: var(--fs-label); font-weight: var(--w-bold); padding: var(--sp-sm) var(--sp-12); color: var(--text-secondary); border-bottom: 1px solid var(--border-medium); white-space: nowrap; }
.content td { font-size: var(--fs-body); padding: var(--sp-sm) var(--sp-12); border-bottom: 1px solid var(--border-light); }
.content tr:last-child td { border-bottom: 0; }
.content td.changed .badge { margin-right: var(--sp-sm); }
.content th.num, .content td.num { text-align: right; white-space: nowrap; }
.content td.rise { color: var(--rise); }
.content td.fall { color: var(--fall); }
.content .check-group + .check-group { margin-top: var(--sp-md); padding-top: var(--sp-md); border-top: 1px solid var(--border-light); }
.content .group-head { margin-bottom: var(--sp-sm); }
.content .run + .run { margin-top: var(--sp-md); }
.content .capture { margin: var(--sp-12) 0; }
.content .capture img { display: block; max-width: 100%; border: 1px solid var(--border-light); border-radius: var(--radius-md); }
.content .table-note { margin: var(--sp-md) 0 var(--sp-xs); font-size: var(--fs-label); color: var(--text-secondary); }
.content .answers { margin: var(--sp-12) 0 0; padding: 0; list-style: none; }
.content .answers li { display: flex; flex-wrap: wrap; align-items: baseline; gap: var(--sp-xs) var(--sp-sm); padding: var(--sp-xs) 0; }
.content .answers b { font-size: var(--fs-body); white-space: nowrap; }
.content .answers span { font-size: var(--fs-sub); color: var(--text-secondary); }
"""


def render(label, data, commits, sentences, first_push, facts, place):
    """검토 화면 HTML 이다. JSON 에서 받은 글자는 모두 escape 한다."""
    notice = (f'<p class="alert">{NOTICE_ICON}<span>{_e(data["notice"])}</span></p>' if data["notice"] else "")
    return f"""<!doctype html>
<html lang="ko">
<head>
<meta charset="UTF-8">
<meta name="viewport" content="width=device-width, initial-scale=1.0">
<title>올리기 전 검토</title>
<style>{STYLE}</style>
</head>
<body>
<div class="content">
<h1 class="page-title">올리기 전 검토</h1>
<p class="page-sub">{_e(label)} 작업을 회사 GitHub 에 올리기 전에 확인해 주세요. 위에서 아래로 읽으시면 됩니다.</p>
{notice}
{_conclusion_html(data, facts, first_push)}
{_destination_html(place)}
{_card("changes", "바뀐 점", _changes_html(commits, sentences, data["compare"], first_push), BADGE_CLAUDE)}
{_card("checks", "확인한 점", _checks_html(data, facts))}
{_card("run", "실행해 본 결과", _runs_html(data["runs"]), BADGE_CLAUDE)}
{_card("next", "다음 단계", NEXT_STEPS)}
</div>
</body>
</html>
"""


def default_dir():
    base = os.environ.get("LOCALAPPDATA") or str(Path.home() / "AppData" / "Local")
    return Path(base) / "kw-build" / "reviews"


def _remove_old(directory):
    """만든 지 30일이 지난 화면을 지운다(근거 없는 가정: 올린 뒤 다시 볼 일이 드물다)."""
    limit = time.time() - KEEP_DAYS * 86400
    for page in directory.glob("*.html"):
        try:
            if page.stat().st_mtime < limit:
                page.unlink()
        except OSError:
            pass


def _save(directory, folder, page):
    stem = f"{datetime.now():%Y%m%d-%H%M%S}-{UNSAFE_NAME.sub('_', folder) or 'repo'}"
    path, number = directory / f"{stem}.html", 2
    while path.exists():
        path, number = directory / f"{stem}-{number}.html", number + 1
    path.write_text(page, encoding="utf-8")
    return path


def _open(path):
    try:
        os.startfile(str(path))  # 윈도우 기본 브라우저로 연다. 연 브라우저는 닫지 않는다.
        return ""
    except (AttributeError, OSError) as exc:
        return f"검토 화면을 브라우저로 열지 못했다. 개발자에게 파일 위치를 알려라: {path} ({exc})"


def _label(top, feature):
    if shared_repo.repo_kind(top) == "shared" and feature:
        return f"{feature} 기능"
    return save_work.read_marker(top).get("title") or top.name


def _build(repo, input_path, feature, open_browser, reviews_dir, deadline):
    top = save_work.locate(Path(repo))
    if top is None or not (save_work.is_feature_repo(top) or shared_repo.repo_kind(top) == "shared"):
        return _failed("기능 레포나 공유 대시보드 레포가 아니다.", save_work.MSG_NOT_FEATURE)
    try:
        data = _load_input(input_path)
    except (OSError, ValueError) as exc:
        return _failed(f"입력 JSON 을 읽지 못했다: {exc}")
    ref, bases = upload_range(top, feature, deadline)
    commits = reviewable_commits(top, ref, bases, deadline)
    if not commits:
        return _failed("올릴 commit 이 없다.", save_work.MSG_NO_UPLOAD)
    sentences, missing = _match(commits, data["changes"])
    if missing:
        items = ", ".join(f"{item['sha'][:7]}({item['subject']})" for item in missing)
        return {"status": "missing-changes", "missing": [item["sha"][:7] for item in missing],
                "message": MSG_MISSING, "detail": MISSING_DETAIL.format(items=items)}
    first_push = not save_work._ref_exists(top, save_work.REMOTE_REF, deadline)
    tree = gitcmd.git(top, "rev-parse", f"{ref}^{{tree}}", deadline=deadline).strip()
    shas = [item["sha"] for item in commits]
    token = _token(tree, shas)
    try:
        facts = program_facts(top, ref, bases, commits, deadline, feature)
    except rules.RulesError as exc:
        return _failed(rules.failure_detail(exc), save_work.MSG_RULES)
    page = render(_label(top, feature), data, commits, sentences, first_push, facts, destination(top))
    directory = Path(reviews_dir) if reviews_dir else default_dir()
    directory.mkdir(parents=True, exist_ok=True)
    _remove_old(directory)
    path = _save(directory, top.name, page)
    _write_record(save_work.git_dir(top, deadline), _ref_name(top, ref, deadline),
                  {"token": token, "tree": tree, "commits": shas, "created": datetime.now().isoformat(timespec="seconds")})
    note = _open(path) if open_browser else ""
    message = MSG_CREATED if open_browser and not note else MSG_CREATED_CLOSED
    return {"status": "created", "path": str(path), "reviewed": token, "first_push": first_push,
            "secrets": facts["secrets"], "blocked": facts["blocked"], "message": message, "detail": note}


def build(repo, input_path, feature=None, open_browser=True, reviews_dir=None):
    """검토 화면을 만들고 기록을 남긴다. 결과의 reviewed 는 upload 등에 --reviewed 로 넘긴다."""
    deadline = gitcmd.Deadline(save_work.SAVE_SECONDS)
    try:
        return _build(repo, input_path, feature, open_browser, reviews_dir, deadline)
    except (RangeError, save_work.BranchChoiceError) as exc:
        return _failed(str(exc))
    except (*save_work.GH_ERRORS, KeyError, ValueError) as exc:
        return _failed(save_work.COMMAND_DETAIL.format(exc=exc))
    except OSError as exc:
        return _failed(f"검토 화면이나 기록 파일을 쓰지 못했다: {exc}")
