"""main·release_AX 의 기록을 지우거나 덮어쓰는 push 와 태그 삭제·덮어쓰기를 PC 에서 거부하는 pre-push 훅을 설치한다.

그 밖의 branch 는 지우거나 덮어쓸 수 있다(사용자 결정 2026-12-02, 2026-12-15). 다만 GitHub 의 끝 commit 을 PC 가 모르면
fetch first 로 거부해, 본 적 없는 commit 을 지우지 않게 한다. fetch 로 받은 commit 이라도 작성자 이메일이 내
이메일과 다른 commit 이 지워지면 거부한다(리뷰 반영 2026-12-03). 사람의 실수를 줄이는 장치다. 서버 쪽 branch
보호를 대신하지 못한다. 이 파일은 gitcmd 만 불러온다.
"""
from pathlib import Path

import gitcmd

# (fetch first) 는 저장 스크립트가 원격 변경을 알아보는 기존 판별 문구다.
FETCH_FIRST_REASON = "GitHub 에 PC 에 없는 commit 이 있습니다 (fetch first). 최신 내용을 받은 뒤 다시 올려 주세요."
OTHERS_REASON = "GitHub 의 이 branch 에 다른 사람이 만든 commit 이 있어 덮어쓰지 않습니다. 그 commit 을 합친 뒤 올려 주세요."
TAG_REASON = "GitHub 의 태그 삭제와 덮어쓰기는 차단됩니다. 태그는 지우지 않고 새 이름으로 만들어 주세요."
# 이 훅은 main·release_AX 만 지킨다. master 는 main 으로 옮긴 뒤 저장 스크립트가 지우므로 적지 않는다.
PRE_PUSH_HISTORY_REASON = "main·release_AX 의 기록을 지우거나 덮어쓰는 push(업로드)는 차단됩니다. AX팀에 문의해 주세요."
INSTALL_FAILED_NOTE = "이 코드 저장소에는 main·release_AX 의 기록 삭제 차단을 설치하지 못했습니다. AX팀에 문의해 주세요."
# kw-github 가 설치한 훅과 같은 표시를 쓴다. 표시가 같아야 두 플러그인이 서로의 훅을 자기 훅으로 알아보고 고쳐 쓴다
# (다른 표시면 상대 훅을 pre-push.kw-original 로 옮겨 두 훅이 함께 실행된다).
HOOK_MARK = b"# kw-github pre-push"
ORIGINAL_NAME = "pre-push.kw-original"

HOOK_TEXT = f"""#!/bin/sh
{HOOK_MARK.decode()}
input=$(cat)

refuse() {{
    printf '%s\\n' "$1" >&2
    exit 1
}}

while read -r local_ref local_sha remote_ref remote_sha; do
    case "$remote_ref" in
        refs/heads/*) ;;
        refs/tags/*)
            case "$local_sha" in
                *[!0]*)
                    case "$remote_sha" in
                        *[!0]*) [ "$remote_sha" = "$local_sha" ] || refuse "{TAG_REASON}" ;;
                    esac
                    continue
                    ;;
                *) refuse "{TAG_REASON}" ;;
            esac
            ;;
        *) continue ;;
    esac
    case "$local_sha" in
        *[!0]*) ;;
        *)
            case "$remote_ref" in
                refs/heads/main|refs/heads/release_AX) refuse "{PRE_PUSH_HISTORY_REASON}" ;;
            esac
            continue
            ;;
    esac
    case "$remote_sha" in
        *[!0]*) ;;
        *) continue ;;
    esac
    git cat-file -e "$remote_sha^{{commit}}" 2>/dev/null || refuse "{FETCH_FIRST_REASON}"
    if ! git merge-base --is-ancestor "$remote_sha" "$local_sha"; then
        case "$remote_ref" in
            refs/heads/main|refs/heads/release_AX) refuse "{PRE_PUSH_HISTORY_REASON}" ;;
        esac
        me=$(git config user.email | tr 'A-Z' 'a-z')
        git log --format=%ae "$remote_sha" --not "$local_sha" -- | tr 'A-Z' 'a-z' | grep -qvxF "$me" &&
            refuse "{OTHERS_REASON}"
    fi
done <<KW_INPUT
$input
KW_INPUT

original="$(dirname "$0")/{ORIGINAL_NAME}"
if [ -f "$original" ]; then
    {{ [ -z "$input" ] || printf '%s\\n' "$input"; }} | "$original" "$@"
    exit $?
fi
exit 0
"""


def _write(hooks):
    """훅 폴더에 훅을 쓴다. 표시 없는 기존 훅은 옮겨 둔다. 쓰지 못할 상태면 False 다."""
    hook, original = hooks / "pre-push", hooks / ORIGINAL_NAME
    wanted = HOOK_TEXT.encode("utf-8")  # bytes 로 써야 Windows 에서도 줄바꿈이 LF 로 남는다
    if hook.exists():
        current = hook.read_bytes()
        if current == wanted:
            return True
        if HOOK_MARK not in current:
            if original.exists():
                return False
            hook.replace(original)
    hooks.mkdir(parents=True, exist_ok=True)
    hook.write_bytes(wanted)
    hook.chmod(0o755)
    return True


def install(top, deadline=None):
    """훅을 설치한다. 설치했거나 이미 있으면 True, 설치하지 못하면 False 다. 예외를 올리지 않는다."""
    try:
        if gitcmd.git_try(top, "config", "--get", "core.hooksPath", deadline=deadline)[0] == 0:
            return False
        out = gitcmd.git(top, "rev-parse", "--git-path", "hooks", deadline=deadline)
        return _write(Path(top) / out.strip())
    except (OSError, gitcmd.GitError, gitcmd.CommandTimeout, gitcmd.ToolMissing):
        return False
