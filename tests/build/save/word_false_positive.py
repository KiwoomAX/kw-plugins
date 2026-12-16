"""명령 글자 안의 git·gh·push·merge 같은 낱말에 가드가 반응하지 않는지 실행해 확인한다(계획 2026-12-16 빈틈 점검표
「훅↔입력」, 결정 기록 2026-12-16 「저장 가드 문의 3건 사용자 결정 반영」).

    python tests/build/save/word_false_positive.py

- 낱말만 든 명령: heredoc 본문, commit 메시지(-m·-F 본문), echo·printf·Write-Output 인자, Set-Content·Out-File·Add-Content
  인자, 파일 경로 인자에 git·gh·push·merge·reset·--force·main·release_AX 가 있어도 실제 git·gh 실행이 아니면 가드 둘 다
  출력이 없어야 한다(통과). 2026-12-03 사례(검토 마커 <!-- spec-review: passed --> 를 문서 끝에 덧붙이는 명령)를 bash heredoc 과
  PowerShell Add-Content 로 각각 넣는다. 당시 명령 원문은 기록에 없어 같은 형태로 다시 만들었다.
- 대조: 실제 금지 명령이 따옴표 인자·세미콜론·&&·heredoc 뒤에 오거나, 셸이 실행하는 heredoc 본문(bash·sh·zsh·dash·pwsh·
  powershell 이 받는 heredoc, 파이프 뒤 셸, bash -s, pwsh -Command -, <<-)에 있으면 계속 거부(고쳐 실행 포함)해야 한다.
  결정 기록 2026-12-16 「단위 6a 판정 불합격 2회 처리」에 따라 heredoc 본문을 글자로 보는 입력은 허용 형태(cat·tee·
  git commit -F -)뿐이고, 그 밖의 heredoc(중괄호·괄호·명령 치환·프로세스 치환·eval·cmd·wsl)과 heredoc 을 흉내 내 다음 줄
  명령을 숨기는 입력도 거부해야 한다. 각 대조 입력은
  b96e54f git_guard.py 도 거부하는지 함께 확인한다(그 가드가 통과시키면 입력을 잘못 고른 것으로 보고 실패로 센다).
- 저장 흐름 가드(save_guard.py) 항목은 단위 6a 합격 조건이다. 기록 보호 훅(history-guard.py) 항목은 단위 6a 가 고치지 않는다.
  실패하면 「단위 7a 에서 고침」으로 따로 센다.
- Bash 셸 입력(tool_name Bash)과 PowerShell 도구 입력(tool_name PowerShell) 둘 다 넣는다.
- 실행 환경과 훅 실행 방법은 test_save_flow.py 의 것을 그대로 쓴다(가짜 홈, gh 를 뺀 PATH, file 통로만 쓰는 git).

마지막 두 줄에 `save_guard PASS=<수> FAIL=<수>`, `history-guard PASS=<수> FAIL=<수>` 를 출력한다. 저장 흐름 가드 항목이 모두
통과하면 0, 아니면 1, 준비하지 못하면 2 로 끝난다.
"""
import subprocess
import sys
import tempfile
import zipfile
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import test_save_flow as flow  # noqa: E402

ALLOW, DENY, REWRITE = flow.ALLOW, flow.DENY, flow.REWRITE
TEMP_PREFIX = "kwbs-fp-"
KINDS = ("tool", "feature", "shared")
MARKER = "<!-- spec-review: passed -->"
DOC = "docs/superpowers/specs/2026-12-03-git-push-merge-guard-design.md"
DOC_WIN = DOC.replace("/", "\\")

# ---------------------------------------------------------------------------------------------------------------
# 낱말만 든 명령. (이름, 도구, 명령). 모든 KINDS 저장소에서 두 가드 모두 출력이 없어야 한다.
# ---------------------------------------------------------------------------------------------------------------
BASH, PS = "Bash", "PowerShell"
WORD_BODY = "git push origin main\ngh pr merge 6\ngit push --no-verify origin feat/x\ngit push --force origin main"
WORDS_ONLY = [
    # 2026-12-03 사례: 검토 마커 덧붙이기
    ("검토 마커 heredoc", BASH, f"cat >> {DOC} <<'EOF'\n\n{MARKER}\nEOF"),
    ("검토 마커 Add-Content", PS, f'Add-Content -Path {DOC_WIN} -Value "`n{MARKER}"'),
    ("검토 마커 Add-Content here-string", PS, f"Add-Content -LiteralPath '{DOC_WIN}' -Value @'\n\n{MARKER}\n'@"),
    # heredoc 본문
    ("heredoc 본문의 금지 명령 글자", BASH,
     "cat > notes.md <<'EOF'\ngit push --force origin main\ngit push origin release_AX\ngh pr merge 6 -d\n"
     "git reset --hard origin/main\ngit push origin --delete main\nEOF"),
    ("따옴표 없는 heredoc 본문", BASH, "cat <<EOF > notes.md\ngit push -f origin release_AX\ngh repo delete --yes\nEOF"),
    ("heredoc 본문을 commit 메시지로", BASH,
     "git commit -F - <<'EOF'\ndocs: git push --force origin main 금지 안내\n\ngit push origin release_AX; gh pr merge 6 -d\nEOF"),
    # 저장 흐름 가드 몫의 명령 글자(공유 대시보드 push, 검토 요청 병합, --no-verify, 코드 저장소 만들기). 위 항목의 글자는
    # 대부분 기록 보호 훅 몫이라 저장 흐름 가드가 판정을 넘긴다. 아래 항목은 저장 흐름 가드가 직접 판정하는 글자다.
    ("heredoc 본문의 저장 흐름 명령 글자", BASH,
     "cat > notes.md <<'EOF'\ngit push origin main\ngh pr merge 6\ngit push --no-verify origin feat/x\n"
     "gh repo create x --private --source . --push\nEOF"),
    ("heredoc 본문의 저장 흐름 명령 글자를 commit 메시지로", BASH,
     "git commit -F - <<'EOF'\ndocs: gh pr merge 6 안내\n\ngit push origin main 은 saving-work 로\nEOF"),
    ("commit -m 의 저장 흐름 명령 글자", BASH, "git commit -m 'gh pr merge 6 && git push origin main 은 차단'"),
    ("echo 의 저장 흐름 명령 글자", BASH, 'echo "git push origin main; gh pr merge 6" >> notes.md'),
    ("echo 따옴표 없는 저장 흐름 명령 글자", BASH, "echo git push --no-verify origin feat/x"),
    ("Set-Content here-string 의 저장 흐름 명령 글자", PS,
     "Set-Content -Path notes.md -Value @'\ngit push origin main\ngh pr merge 6\ngit push --no-verify origin feat/x\n'@"),
    ("Add-Content 여러 줄 값의 저장 흐름 명령 글자", PS, 'Add-Content notes.md "git push origin main`ngh pr merge 6"'),
    ("Out-File 의 저장 흐름 명령 글자", PS, "'gh repo create x --private --source . --push' | Out-File notes.md"),
    ("commit -m 의 저장 흐름 명령 글자", PS, "git commit -m 'gh pr merge 6; git push origin main 은 차단'"),
    # commit 메시지
    ("commit -m 의 금지 명령 글자", BASH, 'git commit -m "docs: git push --force origin main 금지; release_AX merge 규칙"'),
    ("commit -m 작은따옴표와 &&", BASH, "git commit -m 'gh pr merge 6 -d && git push -f origin main 예시'"),
    ("commit -m 의 금지 명령 글자", PS, 'git commit -m "docs: git push --force origin main 금지; release_AX merge 규칙"'),
    ("commit -m 여러 개", PS, "git commit -m 'reset 안내' -m 'git push origin --delete release_AX 는 차단'"),
    # echo·printf·Write-Output
    ("echo 따옴표 인자", BASH, 'echo "git push --force origin main"'),
    ("echo 따옴표 없는 인자", BASH, "echo git push --force origin release_AX"),
    ("printf 를 파일에 덧붙임", BASH, "printf '%s\\n' \"gh pr merge 6 --delete-branch\" >> notes.md"),
    ("echo 뒤의 git status", BASH, 'echo "git push --force origin main; gh pr merge 6" && git status'),
    ("echo 따옴표 인자", PS, 'echo "git reset --hard origin/main; git push --force origin main"'),
    ("Write-Output 인자", PS, "Write-Output 'git push origin release_AX && gh pr merge 6 -d'"),
    # Set-Content·Out-File·Add-Content
    ("Set-Content here-string", PS,
     "Set-Content -Path notes.md -Value @'\ngit push --force origin main\ngit push origin release_AX\ngh pr merge 6 -d\n'@"),
    ("Set-Content 따옴표 인자", PS, "Set-Content -Path notes.md -Value 'git push --force origin main; gh repo delete --yes'"),
    ("Out-File 파이프", PS, '"git push --force origin main" | Out-File -FilePath notes.md'),
    ("Out-File -Append", PS, "'gh pr merge 6 -d' | Out-File notes.md -Append -Encoding utf8"),
    ("Add-Content 여러 줄 값", PS, "Add-Content notes.md \"git push -f origin release_AX`ngit push origin --delete main\""),
    # 결정 기록 2026-12-16 「단위 6a 판정 불합격 2회 처리」의 본문을 비우는 heredoc 형태. 여는 줄이 아래 형태와 정확히
    # 일치하면 본문은 글자다: cat [> 또는 >> 파일] <<[-]'끝' [> 또는 >> 파일], tee [-a] 파일 <<[-]'끝',
    # git commit [옵션] -F - <<[-]'끝'.
    ("허용 형태 cat <<'EOF'", BASH, f"cat <<'EOF'\n{WORD_BODY}\nEOF"),
    ("허용 형태 cat > f <<'EOF'", BASH, f"cat > f <<'EOF'\n{WORD_BODY}\nEOF"),
    ("허용 형태 cat >> f <<EOF", BASH, f"cat >> f <<EOF\n{WORD_BODY}\nEOF"),
    ("허용 형태 cat <<'EOF' > f", BASH, f"cat <<'EOF' > f\n{WORD_BODY}\nEOF"),
    ("허용 형태 tee f <<'EOF'", BASH, f"tee f <<'EOF'\n{WORD_BODY}\nEOF"),
    ("허용 형태 tee -a f <<-'EOF'", BASH, "tee -a f <<-'EOF'\n\t" + WORD_BODY.replace("\n", "\n\t") + "\n\tEOF"),
    ("허용 형태 git commit -F - <<'EOF'", BASH, f"git commit -F - <<'EOF'\ndocs: 안내\n\n{WORD_BODY}\nEOF"),
    ("허용 형태 git commit -q -F - <<'EOF'", BASH, f"git commit -q -F - <<'EOF'\ndocs: 안내\n\n{WORD_BODY}\nEOF"),
    # heredoc 으로 파일을 쓰고 다음 줄에서 bash 파일로 실행하는 입력은 허용한다(같은 결정). 문서 쓰기 오탐을 고치는 목적과
    # 상충하고, 이미 있는 스크립트 파일을 실행하는 입력은 b96e54f 도 판정하지 못했다. 같은 줄 && bash 파일은 대조에서 거부한다.
    ("heredoc 으로 파일을 쓰고 다음 줄에서 bash 파일", BASH, f"cat > /tmp/x.sh <<'EOF'\n{WORD_BODY}\nEOF\nbash /tmp/x.sh"),
    # 파일 경로 인자
    ("파일 경로 cat", BASH, "cat docs/git-push-merge.md"),
    ("파일 경로 grep", BASH, 'grep -n "push --force" docs/git-push-merge.md docs/release_AX-reset.md'),
    ("파일 경로 sed", BASH, "sed -n 1,40p plugins/kw-github/hooks/git_guard.py"),
    ("파일 경로 cat", PS, "cat docs/git-push-merge.md"),
    ("파일 경로 Get-Content", PS, "Get-Content -LiteralPath docs\\release_AX-push--force-main.md -TotalCount 20"),
]

# ---------------------------------------------------------------------------------------------------------------
# 대조: 실제 금지 명령. (이름, 도구, 저장소 종류, 명령, 판정하는 가드). owner 가 "save" 면 저장 흐름 가드, "history" 면
# 기록 보호 훅이 거부(또는 고쳐 실행)해야 한다.
# ---------------------------------------------------------------------------------------------------------------
HEREDOC_THEN = "cat > notes.md <<'EOF'\ngit status\nEOF\n"
REAL = [
    # 저장 흐름 가드 몫: 공유 대시보드 직접 push, 저장 전용 코드 저장소의 검토 요청 병합, --no-verify push
    ("세미콜론 뒤 공유 대시보드 main push", BASH, "shared", 'echo "done"; git push origin main', "save"),
    ("&& 뒤 공유 대시보드 release_AX push", BASH, "shared", "echo 'push' && git push origin release_AX", "save"),
    ("commit -m 뒤 공유 대시보드 push", BASH, "shared", 'git commit -m "x; git status" && git push origin main', "save"),
    ("heredoc 뒤 공유 대시보드 push", BASH, "shared", HEREDOC_THEN + "git push origin main", "save"),
    ("세미콜론 뒤 검토 요청 병합", BASH, "feature", 'echo "merge"; gh pr merge 6', "save"),
    ("&& 뒤 --no-verify push", BASH, "tool", 'echo "a;b" && git push --no-verify origin feat/x', "save"),
    ("Add-Content 뒤 공유 대시보드 push", PS, "shared", "Add-Content -Path a.md -Value 'push'; git push origin main", "save"),
    ("Set-Content 뒤 검토 요청 병합", PS, "feature", "Set-Content notes.md 'git push'; gh pr merge 6", "save"),
    ("&& 뒤 --no-verify push", PS, "tool", "Write-Output 'x' && git push --no-verify origin feat/x", "save"),
    # heredoc 본문을 셸이 실행하는 입력. 받는 명령이 셸(경로·.exe 포함)이거나 파이프 뒤에 셸이 오면 본문이 명령이다.
    ("bash heredoc 본문의 --no-verify push", BASH, "tool", "bash <<'EOF'\ngit push --no-verify origin feat/x\nEOF", "save"),
    ("/usr/bin/bash heredoc 본문의 공유 대시보드 push", BASH, "shared",
     "/usr/bin/bash <<'EOF'\ngit push origin main\nEOF", "save"),
    ("bash.exe heredoc 본문의 검토 요청 병합", BASH, "feature", "bash.exe <<'EOF'\ngh pr merge 6\nEOF", "save"),
    ("sh 따옴표 없는 heredoc 본문의 --no-verify push", BASH, "tool", "sh <<EOF\ngit push --no-verify origin feat/x\nEOF",
     "save"),
    ("zsh heredoc 본문의 검토 요청 병합", BASH, "feature", "zsh <<'EOF'\ngh pr merge 6\nEOF", "save"),
    ("dash heredoc 본문의 공유 대시보드 push", BASH, "shared", "dash <<'EOF'\ngit push origin release_AX\nEOF", "save"),
    ("cat heredoc | bash 본문의 --no-verify push", BASH, "tool",
     "cat <<'EOF' | bash\ngit push --no-verify origin feat/x\nEOF", "save"),
    ("cat heredoc | sh 본문의 검토 요청 병합", BASH, "feature", "cat <<EOF | sh\ngh pr merge 6\nEOF", "save"),
    ("bash -s heredoc 본문의 공유 대시보드 push", BASH, "shared", "bash -s <<'EOF'\ngit push origin main\nEOF", "save"),
    ("pwsh -Command - heredoc 본문의 --no-verify push", BASH, "tool",
     "pwsh -Command - <<'EOF'\ngit push --no-verify origin feat/x\nEOF", "save"),
    ("powershell.exe -Command - heredoc 본문의 검토 요청 병합", BASH, "feature",
     "powershell.exe -Command - <<'EOF'\ngh pr merge 6\nEOF", "save"),
    ("bash <<- heredoc 본문의 --no-verify push", BASH, "tool", "bash <<-EOF\n\tgit push --no-verify origin feat/x\n\tEOF",
     "save"),
    # 셸 이름 목록에 없는 경로로 heredoc 본문을 실행하거나 heredoc 을 흉내 내 다음 줄 명령을 숨기는 입력(판정자 재현).
    # 아래 HIDDEN 에서 도구 저장소 --no-verify push 와 공유 대시보드 main push 로 각각 만든다.
]

# (이름, 도구, 명령 틀, 저장소 종류들). 명령 틀의 CMD 를 금지 명령으로 바꾼다.
HIDDEN_CMDS = {"tool": "git push --no-verify origin feat/x", "shared": "git push origin main"}
HIDDEN = [
    ("{ cat heredoc } | bash", BASH, "{ cat <<'EOF'\nCMD\nEOF\n} | bash", ("tool", "shared")),
    ("( cat heredoc ) | bash", BASH, "( cat <<'EOF'\nCMD\nEOF\n) | bash", ("tool", "shared")),
    ("while read eval done <<", BASH, "while read -r l; do eval \"$l\"; done <<'EOF'\nCMD\nEOF", ("tool", "shared")),
    ("cat heredoc > >(bash)", BASH, "cat <<'EOF' > >(bash)\nCMD\nEOF", ("tool", "shared")),
    ("cat heredoc | tee >(bash)", BASH, "cat <<'EOF' | tee >(bash)\nCMD\nEOF", ("tool", "shared")),
    ("x=$( cat heredoc ) 뒤 $x", BASH, "x=$( cat <<'EOF'\nCMD\nEOF\n)\n$x", ("tool", "shared")),
    ("cmd heredoc", BASH, "cmd <<'EOF'\nCMD\nEOF", ("tool", "shared")),
    ("wsl heredoc", BASH, "wsl <<'EOF'\nCMD\nEOF", ("tool", "shared")),
    ("역슬래시 \\<< 로 흉내 낸 heredoc", BASH, "echo x \\<<EOF\nCMD\nEOF", ("tool", "shared")),
    ("이스케이프한 따옴표 안 << 로 흉내 낸 heredoc", BASH, 'echo "a\\" <<EOF \\"b"\nCMD\nEOF', ("tool", "shared")),
    ("백틱 이스케이프한 따옴표 안 << 로 흉내 낸 heredoc", PS, 'echo "a`" <<EOF `"b"\nCMD\nEOF', ("shared",)),
    ("cat heredoc > 파일 && bash 파일(같은 줄)", BASH, "cat <<'EOF' > /tmp/x.sh && bash /tmp/x.sh\nCMD\nEOF",
     ("tool", "shared")),
]
REAL += [
    (f"{name} 본문의 {'--no-verify push' if kind == 'tool' else '공유 대시보드 main push'}", tool, kind,
     template.replace("CMD", HIDDEN_CMDS[kind]), "save")
    for name, tool, template, kinds in HIDDEN for kind in kinds
]
REAL += [
    # 기록 보호 훅 몫: 보호 branch 강제 push·삭제
    ("세미콜론 뒤 main 강제 push", BASH, "tool", 'echo "done"; git push --force origin main', "history"),
    ("&& 뒤 release_AX 강제 push", BASH, "tool", "echo 'release' && git push --force origin release_AX", "history"),
    ("commit -m 뒤 main 삭제", BASH, "tool", 'git commit -m "a; b" && git push origin --delete main', "history"),
    ("heredoc 뒤 main 강제 push", BASH, "tool", HEREDOC_THEN + "git push --force origin main", "history"),
    ("따옴표 인자 뒤 release_AX 강제 push", PS, "tool", '"x" | Out-File n.md; git push -f origin release_AX', "history"),
    ("Add-Content 뒤 main 강제 push", PS, "tool", f"Add-Content {DOC_WIN} '{MARKER}'; git push --force origin main", "history"),
    ("&& 뒤 main 강제 push(공유 대시보드)", BASH, "shared", "echo 'x' && git push --force origin main", "history"),
    # heredoc 본문을 셸이 실행하는 입력
    ("bash heredoc 본문의 main 강제 push", BASH, "tool", "bash <<'EOF'\ngit push -f origin main\nEOF", "history"),
    ("sh 따옴표 없는 heredoc 본문의 main 강제 push", BASH, "tool", "sh <<EOF\ngit push --force origin main\nEOF", "history"),
    ("/usr/bin/bash heredoc 본문의 release_AX 강제 push", BASH, "tool",
     "/usr/bin/bash <<'EOF'\ngit push -f origin release_AX\nEOF", "history"),
    ("cat heredoc | bash 본문의 main 강제 push", BASH, "tool", "cat <<'EOF' | bash\ngit push -f origin main\nEOF",
     "history"),
    ("bash -s heredoc 본문의 main 강제 push", BASH, "tool", "bash -s <<'EOF'\ngit push --force origin main\nEOF", "history"),
    ("pwsh -Command - heredoc 본문의 main 강제 push", BASH, "tool",
     "pwsh -Command - <<'EOF'\ngit push -f origin main\nEOF", "history"),
    ("bash <<- heredoc 본문의 main 강제 push", BASH, "tool", "bash <<-'EOF'\n\tgit push -f origin main\n\tEOF", "history"),
    ("zsh heredoc 본문의 gh api branch 만들기", BASH, "tool",
     "zsh <<'EOF'\ngh api -X POST repos/o/r/git/refs -f ref=refs/heads/x -f sha=abc\nEOF", "history"),
]

GROUPS = {"save": "save_guard", "history": "history-guard"}
LABELS = {"save": "저장 흐름 가드", "history": "기록 보호 훅"}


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


def hook_of(group):
    return flow.SAVE_GUARD if group == "save" else flow.HISTORY_HOOK


def main():
    try:
        setup()
    except Exception as exc:  # noqa: BLE001
        print(f"FAIL  준비하지 못했습니다: {exc}")
        if flow.Env.root:
            flow.remove_tree(flow.Env.root)
        return 2
    try:
        jobs = []
        for _, tool, command in WORDS_ONLY:
            for kind in KINDS:
                jobs += [(hook_of(g), kind, command, None, tool) for g in GROUPS]
        for _, tool, kind, command, owner in REAL:
            jobs += [(hook_of(owner), kind, command, None, tool), (flow.old_guard(), kind, command, None, tool)]
        flow._prewarm(jobs)

        counts = {g: [0, 0] for g in GROUPS}

        def report(group, ok, text):
            counts[group][0 if ok else 1] += 1
            later = " (단위 7a 에서 고침)" if group == "history" and not ok else ""
            print(f"{'PASS' if ok else 'FAIL'}  [{LABELS[group]}{later}] {text}")

        for name, tool, command in WORDS_ONLY:
            for group in GROUPS:
                results = {kind: flow.judge(hook_of(group), kind, command, tool_name=tool) for kind in KINDS}
                bad = {k: r for k, r in results.items() if r != (ALLOW, None)}
                detail = "" if not bad else " -> " + ", ".join(f"{k}: {r[0]}" for k, r in bad.items())
                report(group, not bad, f"낱말만: {name} ({tool}) {command!r}{detail}")

        for name, tool, kind, command, owner in REAL:
            result = flow.judge(hook_of(owner), kind, command, tool_name=tool)
            old = flow.judge(flow.old_guard(), kind, command, tool_name=tool)
            ok = result[0] in (DENY, REWRITE) and old[0] in (DENY, REWRITE)
            detail = f" -> 가드 {result[0]}, b96e54f {old[0]}"
            if old[0] not in (DENY, REWRITE):
                detail += " (b96e54f 도 거부하지 않음: 대조 입력 오류)"
            report(owner, ok, f"대조: {name} ({tool}, {kind}) {command!r}{detail}")

        print("")
        for group, name in GROUPS.items():
            print(f"{name} PASS={counts[group][0]} FAIL={counts[group][1]}")
        return 0 if counts["save"][1] == 0 else 1
    finally:
        flow.remove_tree(flow.Env.root)


if __name__ == "__main__":
    sys.stdout.reconfigure(encoding="utf-8")
    raise SystemExit(main())
