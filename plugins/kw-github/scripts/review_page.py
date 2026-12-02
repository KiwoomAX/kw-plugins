"""올리기 전 검토 화면을 만드는 review-page 명령이다.

Claude 가 commit 마다 쓴 쉬운 문장과 점검 결과·실행 결과를 JSON 으로 받고, 올릴 commit 목록은 스크립트가 직접 읽는다.
문장이 빠진 commit 이 있으면 화면을 만들지 않는다. 화면은 코드 저장소 밖(%LOCALAPPDATA%\\kw-github\\reviews)에 둔다.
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
    """ref 에서 닿고 bases 에서 닿지 않는 합치기가 아닌 commit 을 오래된 순서로 돌려준다.

    bases 는 기준 목록이다(None 이나 하나의 이름도 받는다). 기준이 없는 첫 업로드에서 예전 기록을 그대로 둔 폴더면,
    표식 파일을 처음 넣은 commit 보다 앞선 commit 을 맨 앞의 한 항목으로 묶는다(old 에 commit 수).
    """
    bases = [bases] if isinstance(bases, str) else [base for base in bases or [] if base]
    old = [] if bases else _old_history(top, ref, deadline)
    commits = [old[0]] if old else []
    excludes = [f"^{base}" for base in bases] + [f"^{sha}" for sha in (old[1] if old else [])]
    out = gitcmd.git(top, "log", "--reverse", "--no-merges", "--format=%H%x1f%cI%x1f%s%x1f%B%x1e", ref, *excludes,
                     "--", deadline=deadline)
    for record in out.split("\x1e"):
        if not record.strip():
            continue
        sha, when, subject, body = record.strip("\n").split("\x1f", 3)
        files = gitcmd.git_z(top, "diff-tree", "-r", "--root", "--no-commit-id", "--name-only", "-z", sha,
                             deadline=deadline)
        commits.append({"sha": sha, "time": when, "subject": subject, "files": files, "folded": _folded(body)})
    return commits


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
    item = {"sha": parents[0], "time": when, "subject": f"이 플러그인을 쓰기 전에 저장한 commit {count}개(한 문장으로 쓴다)",
            "files": [], "folded": [], "old": count}
    return item, parents


def _ref_name(top, ref, deadline):
    """검토 기록의 항목 이름이다. 올릴 branch 의 이름을 쓴다."""
    return ref if ref != "HEAD" else (save_work.current_branch(top, deadline) or "HEAD")


def check_reviewed(top, feature, token, deadline, branch=None):
    """올릴 내용이 검토 화면에 보인 내용과 같으면 None 을, 아니면 needs-review 나 review-stale 을 돌려준다.

    확인값이 기록과 같고, 지금 올릴 commit(합치기 commit 은 빼고)이 모두 검토한 commit 이면 같다고 본다.
    GitHub 쪽 최신 코드를 합친 commit 은 이렇게 빠진다. 검토하지 않은 commit 이 있어도 올릴 branch 끝의 파일 내용(tree)이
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
    return {
        "summary": _texts(data.get("summary"))[:3],
        "changes": changes,
        "checks": [item for item in data.get("checks") or [] if isinstance(item, dict)],
        "unchecked": _texts(data.get("unchecked")),
        "runs": [item for item in data.get("runs") or [] if isinstance(item, dict)],
        "notice": str(data["notice"]) if data.get("notice") else "",
    }


def _sentence(value, folded):
    """commit 의 문장이다. 합친 commit 은 folded 와 길이가 같은 목록이어야 한다. 맞지 않으면 None 이다."""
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


def _files_html(files):
    if not files:
        return ""
    items = "".join(f"<li>{_e(name)}</li>" for name in files)
    return f"<details><summary>자세히 보기</summary><ul>{items}</ul></details>"


def _changes_html(commits, sentences):
    times = [item["time"] for item in commits] + [fold["time"] for item in commits for fold in item["folded"]]
    days = {moment.date() for moment in map(_when, times) if moment is not None}
    with_date = len(days) > 1
    rows = []
    for item in commits:
        sentence = sentences[item["sha"]]
        if item["folded"]:
            # 합친 묶음은 마지막으로 저장한 시간을 한 줄에 쓰고, 합치기 전 문장을 시간 순서로 아래에 적는다.
            last = item["folded"][-1]["time"]
            head = f"아래 {len(item['folded'])}번의 수정을 함께 저장했습니다."
            subs = "".join(f"<li><time>{_e(_clock(fold['time'], with_date))}</time><span>{_e(text)}</span></li>"
                           for fold, text in zip(item["folded"], sentence))
            body = (f'<div class="row"><time>{_e(_clock(last, with_date))}</time><span>{_e(head)}</span></div>'
                    f'<ul class="sub-rows">{subs}</ul>')
        else:
            body = (f'<div class="row"><time>{_e(_clock(item["time"], with_date))}</time>'
                    f'<span>{_e(sentence)}</span></div>')
        rows.append(f"<li>{body}{_files_html(item['files'])}</li>")
    return f'<ol class="changes">{"".join(rows)}</ol>'


def _table_html(columns, rows):
    head = "".join(f"<th>{_e(name)}</th>" for name in columns)
    body = "".join("<tr>" + "".join(f"<td>{_e(cell)}</td>" for cell in row) + "</tr>"
                   for row in rows if isinstance(row, list))
    thead = f"<thead><tr>{head}</tr></thead>" if head else ""
    return f'<div class="table-box"><table>{thead}<tbody>{body}</tbody></table></div>'


def _checks_html(checks, unchecked):
    parts = []
    if checks:
        rows = [[item.get("found", ""), item.get("choice", ""), item.get("result", "")] for item in checks]
        parts.append(_table_html(["있었던 것", "고르신 것", "처리"], rows))
    else:
        parts.append("<p>따로 확인해 주실 내용은 없었습니다.</p>")
    if unchecked:
        parts.append(f'<p class="gap">점검하지 못한 파일이 {len(unchecked)}개 있습니다.</p>{_files_html(unchecked)}')
    else:
        parts.append('<p class="gap">점검하지 못한 파일은 없습니다.</p>')
    return "".join(parts)


def _image_html(path):
    try:
        full = Path(path)
        data = full.read_bytes()
    except (OSError, ValueError):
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


NOTICE_ICON = ('<svg width="14" height="14" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.7" '
               'stroke-linecap="round" stroke-linejoin="round"><path d="m21.73 18-8-14a2 2 0 0 0-3.48 0l-8 14A2 2 0 0 0 '
               '4 21h16a2 2 0 0 0 1.73-3"/><path d="M12 9v4"/><path d="M12 17h.01"/></svg>')

# 색과 간격은 kw-design 토큰 중 이 화면이 쓰는 값만 옮겼다. 낮과 밤은 OS 설정을 따른다.
STYLE = """
:root {
  --bg-app: #FFFFFF; --bg-surface: #FFFFFF; --bg-sunken: #F4F6FA;
  --text-primary: #1A1A1A; --text-secondary: #5D5D5D; --text-tertiary: #6E6E6E; --link: #2A5FA0;
  --border-light: #E5E5E5; --border-medium: #D1D1D1; --warn: #E98B33; --warn-text: #F26A00;
  --radius-md: 10px; --radius-full: 9999px; --table-radius: 12px; --w-bold: 700;
  --sp-xs: 4px; --sp-sm: 8px; --sp-md: 16px; --sp-lg: 24px; --sp-12: 12px; --sp-20: 20px;
  --fs-metric: 17px; --fs-body: 14px; --fs-sub: 13px; --fs-label: 12px; --lead-relaxed: 1.6;
}
@media (prefers-color-scheme: dark) {
  :root {
    --bg-app: #0F1013; --bg-surface: #16181C; --bg-sunken: #282C35;
    --text-primary: #F2F4F7; --text-secondary: #A8B0BC; --text-tertiary: #98A0AC; --link: #6FB0FF;
    --border-light: #2A2E35; --border-medium: #3A414A; --warn: #E08A4E; --warn-text: #FF9A4D;
  }
}
*, *::before, *::after { box-sizing: border-box; }
body { margin: 0; background: var(--bg-app); color: var(--text-primary); font-family: 'Malgun Gothic', '맑은 고딕', sans-serif;
  font-size: 14px; line-height: var(--lead-relaxed); font-variant-numeric: tabular-nums; }
html { scrollbar-color: var(--border-medium) var(--bg-app); scrollbar-width: thin; }
.kw-card { padding: var(--sp-20); margin-bottom: var(--sp-md); border: 1px solid var(--border-light); border-radius: var(--radius-md);
  background: var(--bg-surface); }
.kw-card__title { margin: 0 0 var(--sp-12); font-size: var(--fs-body); font-weight: var(--w-bold); }
.content { max-width: 760px; margin-inline: auto; padding: var(--sp-lg) var(--sp-md) 64px; }
.content .page-title { margin: 0; font-size: var(--fs-metric); font-weight: var(--w-bold); }
.content .page-sub { margin: var(--sp-xs) 0 var(--sp-md); font-size: var(--fs-sub); color: var(--text-secondary); }
.content p { margin: 0; font-size: var(--fs-body); }
.content .lines p + p { margin-top: var(--sp-xs); }
.content .gap { margin-top: var(--sp-12); }
.content .first-upload { margin-top: var(--sp-12); padding-top: var(--sp-12); border-top: 1px solid var(--border-light); color: var(--text-secondary); }
.content .notice { display: inline-flex; align-items: center; gap: var(--sp-sm); margin-bottom: var(--sp-md); font-size: var(--fs-body); font-weight: var(--w-bold); color: var(--warn-text); }
.content .notice svg { color: var(--warn); flex: none; }
.content ol.changes { list-style: none; margin: 0; padding: 0; }
.content ol.changes > li { padding: var(--sp-12) 0; border-bottom: 1px solid var(--border-light); }
.content ol.changes > li:first-child { padding-top: 0; }
.content ol.changes > li:last-child { border-bottom: 0; padding-bottom: 0; }
.content .row { display: flex; gap: var(--sp-12); font-size: var(--fs-body); }
.content .row time { flex: none; min-width: 44px; color: var(--text-secondary); }
.content .sub-rows { margin: var(--sp-xs) 0 0 56px; padding: 0; list-style: none; }
.content .sub-rows li { display: flex; gap: var(--sp-12); font-size: var(--fs-sub); color: var(--text-secondary); padding: 2px 0; }
.content .sub-rows time { flex: none; min-width: 44px; }
.content details { margin: var(--sp-xs) 0 0 56px; font-size: var(--fs-sub); }
.content .kw-card > details { margin-left: 0; }
.content summary { display: inline-block; cursor: pointer; color: var(--link); text-decoration: underline; text-underline-offset: 3px; }
.content details ul { margin: var(--sp-xs) 0 0; padding-left: var(--sp-md); color: var(--text-secondary); }
.content .table-box { margin: var(--sp-sm) 0; padding: var(--sp-xs) var(--sp-md); border: 1px solid var(--border-light); border-radius: var(--table-radius); background: var(--bg-surface); overflow-x: auto; }
.content table { width: 100%; border-collapse: separate; border-spacing: 0; }
.content th { text-align: left; font-size: var(--fs-label); font-weight: var(--w-bold); padding: 8px 12px; color: var(--text-secondary); background: var(--bg-surface); border-bottom: 1px solid var(--border-medium); }
.content td { font-size: var(--fs-body); padding: 10px 12px; border-bottom: 1px solid var(--border-light); }
.content tr:last-child td { border-bottom: 0; }
.content .run + .run { margin-top: var(--sp-md); }
.content .capture { margin: var(--sp-12) 0; }
.content .capture img { display: block; max-width: 100%; border: 1px solid var(--border-light); border-radius: var(--radius-md); }
.content .capture-box { display: flex; align-items: center; justify-content: center; height: 220px; border: 1px solid var(--border-light); border-radius: var(--radius-md); background: var(--bg-sunken); color: var(--text-tertiary); font-size: var(--fs-sub); }
.content .table-note { margin: var(--sp-sm) 0; font-size: var(--fs-label); color: var(--text-secondary); }
"""


def render(label, data, commits, sentences, first_push):
    """검토 화면 HTML 이다. JSON 에서 받은 글자는 모두 escape 한다."""
    notice = (f'<div class="notice">{NOTICE_ICON}<span>{_e(data["notice"])}</span></div>'
              if data["notice"] else "")
    summary = "".join(f"<p>{_e(line)}</p>" for line in data["summary"])
    first = '<p class="first-upload">회사 GitHub 에 처음 올리는 작업입니다.</p>' if first_push else ""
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
<p class="page-sub">{_e(label)} 작업을 회사 GitHub 에 올리기 전에 확인해 주세요.</p>
{notice}
<section class="kw-card"><h2 class="kw-card__title">요약</h2><div class="lines">{summary}</div>{first}</section>
<section class="kw-card"><h2 class="kw-card__title">바뀐 점</h2>{_changes_html(commits, sentences)}</section>
<section class="kw-card"><h2 class="kw-card__title">확인한 점</h2>{_checks_html(data["checks"], data["unchecked"])}</section>
<section class="kw-card"><h2 class="kw-card__title">실행해 본 결과</h2>{_runs_html(data["runs"])}</section>
</div>
</body>
</html>
"""


def default_dir():
    base = os.environ.get("LOCALAPPDATA") or str(Path.home() / "AppData" / "Local")
    return Path(base) / "kw-github" / "reviews"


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
    page = render(_label(top, feature), data, commits, sentences, first_push)
    directory = Path(reviews_dir) if reviews_dir else default_dir()
    directory.mkdir(parents=True, exist_ok=True)
    _remove_old(directory)
    path = _save(directory, top.name, page)
    _write_record(save_work.git_dir(top, deadline), _ref_name(top, ref, deadline),
                  {"token": token, "tree": tree, "commits": shas, "created": datetime.now().isoformat(timespec="seconds")})
    note = _open(path) if open_browser else ""
    message = MSG_CREATED if open_browser and not note else MSG_CREATED_CLOSED
    return {"status": "created", "path": str(path), "reviewed": token, "first_push": first_push,
            "message": message, "detail": note}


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
