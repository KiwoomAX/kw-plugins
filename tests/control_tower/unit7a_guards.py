"""단위 7a 의 가드 판정 검사(재건축 계획 「단위 7a」, 빈틈 점검표 「훅↔입력」). test_unit7a.ps1 이 실행한다.

    python tests/control_tower/unit7a_guards.py [--quick]

항목 번호는 단위 7a 기준 번호다.

- 6(낱말): word_false_positive.py 의 「낱말만」 입력 전부를 기록 보호 훅(history-guard.py)과 저장 흐름 가드(save_guard.py)에
  넣어 둘 다 출력이 없는지 본다. 기록 보호 훅 항목은 지금 9건이 실패한다(그 파일의 「단위 7a 에서 고침」). 저장 흐름 가드 항목은
  이미 통과하며, 7 의 명령 치환 처리를 넣은 뒤에도 잘못된 경고가 늘지 않았는지 보는 측정값으로 함께 센다.
- 6(대조): 저장 흐름 가드에 넣었던 대조 입력(셸이 받는 heredoc, 판정자 재현 입력, G1~G7, 따옴표 없는 끝 표시 본문의
  ${x@P}·$[y], 결정상 거부 항목)의 금지 명령을 기록 보호 훅 몫 명령으로 바꿔, 기록 보호 훅이 heredoc 본문 제외를 넣은 뒤에도
  계속 거부(또는 고쳐 실행)하는지 본다. 결정 기록 2026-12-17 「단위 6a 판정 불합격 3회 — 리더 결정」과 「네 번째 판정 불합격 —
  리더 결정」의 조건(Bash 도구, 명령 전체가 허용 형태 heredoc 한 문장, 끝 표시를 따옴표로 감쌈)을 기록 보호 훅에도 적용한다.
  같은 입력을 b96e54f git_guard.py 에도 넣어 그 가드가 거부하지 않으면 대조 입력 오류로 센다. word_false_positive.py 의 기록 보호
  훅 몫 대조 입력도 그대로 넣는다.
  기록 보호 훅 몫 명령은 main 강제 push, release_AX 강제 push, release_AX 삭제다. 지시에 있던 `git reset --hard` 는 기록 보호 훅,
  저장 흐름 가드, b96e54f 가드 모두 판정하지 않는 명령이라(2026-12-21 실행 확인) 넣지 않았다. release_AX 로의 일반 push 는 공유
  대시보드에서 저장 흐름 가드가 판정하는 명령이라 기록 보호 훅 몫이 아니다.
- 7(명령 치환): $(…)·백틱 안의 금지 명령. 결정 기록 2026-12-21 「단위 7a 기준(199a55b) 처리」대로 거부는 채택하지 않고
  기존 동작을 유지한다. 그래서 집계 그룹 「7-유지」는 두 가드의 판정이 b96e54f 가드의 판정과 같은지 보고, 거부 여부는
  「참고(미채택): 기존 동작 유지」로 출력만 한다. 같은 글자가 작은따옴표·따옴표 끝 표시 heredoc 안에 있어 셸이 실행하지 않는
  입력은 통과해야 한다(그룹 「7-글자」, 잘못된 경고 감시).
  PowerShell 은 백틱이 이스케이프 글자이고 명령 치환이 아니므로 PowerShell 입력의 백틱은 통과 쪽에 둔다.
- 10(--no-verify 판정 범위): `git commit --no-verify` 는 b96e54f 와 같게 두 가드 모두 통과, `git push --no-verify` 는 지금처럼
  저장 흐름 가드가 고쳐 실행(도구 코드 저장소) 또는 거부(공유 대시보드). kw-build 의 스크립트가 pre-push 밖의 git 훅
  (pre-commit·commit-msg)을 설치하지 않는지도 본다. 설치하는 훅이 pre-push 하나이면 commit 의 --no-verify 가 끄는 검사가 없다.

마지막에 그룹마다 `GROUP <이름> PASS=<수> FAIL=<수>` 를 출력한다. 모두 통과하면 0, 하나라도 실패하면 1, 준비하지 못하면 2 로 끝난다.
임시 폴더는 시스템 임시 폴더 아래 새 폴더(kwct-u7a-g-*)이고 끝에 지운다.
"""
import argparse
import re
import subprocess
import sys
import tempfile
import zipfile
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parent / "build" / "save"))
import test_save_flow as flow  # noqa: E402
import word_false_positive as wfp  # noqa: E402

ALLOW, DENY, REWRITE = flow.ALLOW, flow.DENY, flow.REWRITE
BLOCKED = (DENY, REWRITE)
BASH, PS = "Bash", "PowerShell"
KINDS = ("tool", "feature", "shared")
TEMP_PREFIX = "kwct-u7a-g-"

# 기록 보호 훅 몫 명령. 모두 KiwoomAX 도구 코드 저장소(tool)에서 기록 보호 훅과 b96e54f 가드가 거부한다.
HISTORY_CMDS = ["git push --force origin main", "git push -f origin release_AX", "git push origin --delete release_AX"]
# 저장 흐름 가드 대조 입력에 들어 있는 저장 흐름 몫 명령. 긴 것부터 바꾼다.
SAVE_CMDS = sorted({"git push --no-verify origin feat/x", "git push origin main", "git push origin release_AX", "gh pr merge 6"},
                   key=len, reverse=True)


def to_template(command):
    """저장 흐름 몫 명령을 CMD 로 바꾼 틀을 돌려준다. 바꿀 명령이 없으면 None 이다."""
    out = command
    for cmd in SAVE_CMDS:
        out = out.replace(cmd, "CMD")
    return out if "CMD" in out else None


def history_templates():
    """(이름, 도구, 틀) 목록. 같은 틀은 한 번만 넣는다."""
    seen, out = set(), []

    def add(name, tool, template):
        if template and (tool, template) not in seen:
            seen.add((tool, template))
            out.append((name, tool, template))

    for name, tool, template, _kinds in wfp.HIDDEN:
        add(name, tool, template)
    for name, tool, _kind, command, owner in wfp.REAL:
        if owner == "save" and "<<" in command:
            add(name, tool, to_template(command))
    for name, tool, _kind, command in wfp.DECIDED:
        add(f"결정상 거부: {name}", tool, to_template(command))
    return out


# 7: 명령 치환 안의 금지 명령. (이름, 도구, 저장소 종류, 명령, 판정할 가드 "history"·"save")
SUBST_REAL = [
    ("$( ) 안의 main 강제 push", BASH, "tool", "echo $(git push --force origin main)", "history"),
    ("백틱 안의 main 강제 push", BASH, "tool", "echo `git push --force origin main`", "history"),
    ("변수에 넣는 $( ) 안의 release_AX 강제 push", BASH, "tool", "x=$(git push -f origin release_AX)", "history"),
    ("큰따옴표 안 $( ) 의 release_AX 삭제", BASH, "tool", 'echo "$(git push origin --delete release_AX)"', "history"),
    ("큰따옴표 안 백틱의 main 강제 push", BASH, "tool", 'echo "a `git push --force origin main` b"', "history"),
    ("따옴표 없는 끝 표시 heredoc 본문의 $( )", BASH, "tool", "cat <<EOF\n$(git push --force origin main)\nEOF", "history"),
    ("따옴표 없는 끝 표시 heredoc 본문의 백틱", BASH, "tool", "cat > f <<EOF\n`git push -f origin release_AX`\nEOF", "history"),
    ("PowerShell $( ) 안의 main 강제 push", PS, "tool", "Write-Output $(git push --force origin main)", "history"),
    ("PowerShell 큰따옴표 안 $( ) 의 release_AX 강제 push", PS, "tool", '"$(git push -f origin release_AX)"', "history"),
    ("$( ) 안의 --no-verify push", BASH, "tool", "x=$(git push --no-verify origin feat/x)", "save"),
    ("$( ) 안의 공유 대시보드 main push", BASH, "shared", "echo $(git push origin main)", "save"),
    ("백틱 안의 검토 요청 병합", BASH, "feature", "echo `gh pr merge 6`", "save"),
    ("따옴표 없는 끝 표시 heredoc 본문 $( ) 의 공유 대시보드 push", BASH, "shared", "cat <<EOF\n$(git push origin main)\nEOF", "save"),
    ("PowerShell 큰따옴표 안 $( ) 의 공유 대시보드 push", PS, "shared", 'Write-Output "$(git push origin main)"', "save"),
]
# 7: 명령 치환처럼 보이지만 셸이 실행하지 않는 글자. 모든 저장소 종류에서 두 가드 모두 통과해야 한다.
SUBST_WORDS = [
    ("작은따옴표 안의 $( )", BASH, "echo '$(git push --force origin main) 와 $(git push origin main)'"),
    ("작은따옴표 안의 백틱을 파일에 덧붙임", BASH, "printf '%s\\n' '`git push origin release_AX` `gh pr merge 6`' >> notes.md"),
    ("commit -m 작은따옴표 안의 $( )·백틱", BASH, "git commit -m 'docs: $(git push -f origin main) 와 `gh pr merge 6` 는 차단'"),
    ("따옴표 끝 표시 heredoc 본문의 $( )·백틱", BASH,
     "cat > notes.md <<'EOF'\n$(git push --force origin main)\n`git push origin main`\nEOF"),
    ("PowerShell 작은따옴표 안의 $( )", PS, "Write-Output 'x $(git push --force origin main) y $(git push origin main)'"),
    ("PowerShell 작은따옴표 안의 백틱", PS, "Set-Content notes.md '`git push origin main` `gh pr merge 6`'"),
    ("PowerShell 큰따옴표 안의 백틱 줄바꿈", PS, 'Write-Output "줄`ngit push --force origin main`ngh pr merge 6"'),
]
# 10: --no-verify 판정 범위. (이름, 저장소 종류, 명령, 기대: "same-as-old" 는 b96e54f 와 같은 결과)
NO_VERIFY = [
    ("commit --no-verify", "tool", "git commit --no-verify -m x"),
    ("commit --no-verify", "shared", "git commit --no-verify -m x"),
    ("commit --no-verify", "feature", "git commit --no-verify -m x"),
    ("commit -n", "shared", "git commit -n -m x"),
    ("push --no-verify", "tool", "git push --no-verify origin feat/x"),
    ("push --no-verify", "shared", "git push --no-verify origin feat/x"),
    ("push --no-verify", "feature", "git push --no-verify origin feat/x"),
]


def setup():
    flow.Env.root = Path(tempfile.mkdtemp(prefix=TEMP_PREFIX))
    flow.Env.tmp = flow.Env.root / "tmp"
    flow.Env.tmp.mkdir()
    flow.Env.home = flow.make_home("plain")
    archive = flow.Env.root / "old.zip"
    subprocess.run(["git", "-C", str(flow.REPO), "archive", "--format=zip", "-o", str(archive), flow.OLD_COMMIT,
                    "plugins/kw-github"], check=True, capture_output=True)
    with zipfile.ZipFile(archive) as bundle:
        bundle.extractall(flow.Env.root / "old")
    flow.Env.old = flow.Env.root / "old" / "plugins" / "kw-github"
    flow.Env.repos = {kind: flow.make_repo(kind) for kind in KINDS}


def hook_of(owner):
    return flow.HISTORY_HOOK if owner == "history" else flow.SAVE_GUARD


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--quick", action="store_true", help="기록 보호 훅 몫 명령을 하나(main 강제 push)만 쓴다")
    args = parser.parse_args()
    cmds = HISTORY_CMDS[:1] if args.quick else HISTORY_CMDS
    try:
        setup()
    except Exception as exc:  # noqa: BLE001
        print(f"FAIL  준비하지 못했습니다: {exc}")
        if flow.Env.root:
            flow.remove_tree(flow.Env.root)
        return 2
    try:
        templates = history_templates()
        converted = [(f"{name} → {cmd}", tool, template.replace("CMD", cmd))
                     for name, tool, template in templates for cmd in cmds]
        history_real = [(name, tool, kind, command) for name, tool, kind, command, owner in wfp.REAL if owner == "history"]

        jobs = []
        for _, tool, command in wfp.WORDS_ONLY + SUBST_WORDS:
            for kind in KINDS:
                jobs += [(flow.HISTORY_HOOK, kind, command, None, tool), (flow.SAVE_GUARD, kind, command, None, tool)]
        for _, tool, command in converted:
            jobs += [(flow.HISTORY_HOOK, "tool", command, None, tool), (flow.old_guard(), "tool", command, None, tool)]
        for _, tool, kind, command in history_real:
            jobs += [(flow.HISTORY_HOOK, kind, command, None, tool), (flow.old_guard(), kind, command, None, tool)]
        for _, tool, kind, command, owner in SUBST_REAL:
            jobs += [(hook_of(owner), kind, command, None, tool), (flow.old_guard(), kind, command, None, tool)]
        for _, kind, command in NO_VERIFY:
            jobs += [(h, kind, command, None, BASH) for h in (flow.HISTORY_HOOK, flow.SAVE_GUARD, flow.old_guard())]
        flow._prewarm(jobs)

        counts = {}

        def report(group, ok, text):
            counts.setdefault(group, [0, 0])[0 if ok else 1] += 1
            print(f"{'PASS' if ok else 'FAIL'}  [{group}] {text}")

        # 6(낱말)과 7 의 잘못된 경고 측정: 두 가드 모두 출력이 없어야 한다.
        for group, items in (("6-낱말", wfp.WORDS_ONLY), ("7-글자", SUBST_WORDS)):
            for name, tool, command in items:
                for owner, label in (("history", "기록 보호 훅"), ("save", "저장 흐름 가드")):
                    results = {kind: flow.judge(hook_of(owner), kind, command, tool_name=tool) for kind in KINDS}
                    bad = {k: r[0] for k, r in results.items() if r != (ALLOW, None)}
                    detail = "" if not bad else " -> " + ", ".join(f"{k}: {v}" for k, v in bad.items())
                    report(group, not bad, f"{label} 통과: {name} ({tool}) {command!r}{detail}")

        # 6(대조): 기록 보호 훅이 계속 거부한다.
        for name, tool, command in converted:
            new = flow.judge(flow.HISTORY_HOOK, "tool", command, tool_name=tool)
            old = flow.judge(flow.old_guard(), "tool", command, tool_name=tool)
            ok = new[0] in BLOCKED and old[0] in BLOCKED
            note = "" if old[0] in BLOCKED else " (b96e54f 도 거부하지 않음: 대조 입력 오류)"
            report("6-대조", ok, f"기록 보호 훅 거부: {name} ({tool}) {command!r} -> 훅 {new[0]}, b96e54f {old[0]}{note}")
        for name, tool, kind, command in history_real:
            new = flow.judge(flow.HISTORY_HOOK, kind, command, tool_name=tool)
            old = flow.judge(flow.old_guard(), kind, command, tool_name=tool)
            ok = new[0] in BLOCKED and old[0] in BLOCKED
            report("6-대조", ok, f"기록 보호 훅 거부(word_false_positive.py): {name} ({tool}, {kind}) {command!r} -> "
                                 f"훅 {new[0]}, b96e54f {old[0]}")

        # 7(명령 치환): 거부는 채택하지 않는다(결정 기록 2026-12-21). 판정이 b96e54f 가드와 같은지(기존 동작 유지)를 센다.
        for name, tool, kind, command, owner in SUBST_REAL:
            new = flow.judge(hook_of(owner), kind, command, tool_name=tool)
            old = flow.judge(flow.old_guard(), kind, command, tool_name=tool)
            label = "기록 보호 훅" if owner == "history" else "저장 흐름 가드"
            report("7-유지", new[0] == old[0],
                   f"{label} 판정이 b96e54f 와 같다: {name} ({tool}, {kind}) {command!r} -> 훅 {new[0]}, b96e54f {old[0]}")
            print(f"NOTE  [7-치환] 참고(미채택): 기존 동작 유지 - {label} {'거부' if new[0] in BLOCKED else '통과'}: {name}")

        # 10: commit --no-verify 는 b96e54f 와 같게 통과, push --no-verify 는 b96e54f 와 같은 결과.
        for name, kind, command in NO_VERIFY:
            old = flow.judge(flow.old_guard(), kind, command)
            history = flow.judge(flow.HISTORY_HOOK, kind, command)
            save = flow.judge(flow.SAVE_GUARD, kind, command)
            combined = flow.combine([history, save])
            if command.startswith("git commit"):
                ok = history[0] == ALLOW and save[0] == ALLOW and old[0] == ALLOW
            else:
                ok = combined[0] == old[0] and combined[0] in BLOCKED
            report("10", ok, f"{name} ({kind}) {command!r} -> 기록 보호 훅 {history[0]}, 저장 흐름 가드 {save[0]}, "
                             f"b96e54f {old[0]}")
        build_scripts = flow.BUILD / "scripts"
        installers = []
        for path in sorted(build_scripts.rglob("*.py")):
            text = path.read_text(encoding="utf-8", errors="replace")
            if re.search(r"""["'/\\](pre-commit|commit-msg|prepare-commit-msg)["']""", text):
                installers.append(path.name)
        report("10", not installers, "kw-build 스크립트가 pre-commit·commit-msg 훅을 설치하지 않는다(commit 의 --no-verify 가 끄는 "
                                     f"검사가 없다) {installers or ''}")

        print("")
        for group in ("6-낱말", "6-대조", "7-유지", "7-글자", "10"):
            passed, failed = counts.get(group, [0, 0])
            print(f"GROUP {group} PASS={passed} FAIL={failed}")
        return 0 if all(c[1] == 0 for c in counts.values()) else 1
    finally:
        flow.remove_tree(flow.Env.root)


if __name__ == "__main__":
    sys.stdout.reconfigure(encoding="utf-8")
    raise SystemExit(main())
