"""전환 기간 처리. 이전 플러그인 kw-github 가 이 PC 에 설치되고 활성화되어 있는지 본다.

kw-github 와 kw-build 는 같은 훅(세션 시작 저장, 세션 끝 표시 정리, 터미널 명령 가드)을 가진다. 둘이 함께 실행되면 같은 명령에
고친 명령이 2개 나오거나 세션 시작 저장이 두 번 실행된다. 그래서 kw-github 가 설치·활성화되어 있으면 kw-build 의 훅은 아무것도
하지 않고 끝난다. 조건은 기록 보호 훅(kw-control-tower 의 hooks/history-guard.py 의 old_guard_active)과 같다.
"""
import json
import os
from pathlib import Path

# 전환 기간에 kw-build 의 훅 대신 일하는 이전 플러그인이다.
OLD_PLUGIN = "kw-github@kiwoom-ax"


def _read_json(path):
    try:
        with open(path, encoding="utf-8-sig") as handle:
            return json.load(handle)
    except (OSError, ValueError):
        return None


def kw_github_active():
    """이 PC 에 kw-github 가 설치되고 활성화되어 있는가.

    USERPROFILE 아래 .claude/plugins/installed_plugins.json 에 설치 기록이 있고 그 설치 폴더가 있어야 하며,
    .claude/settings.json 의 enabledPlugins 값이 true 여야 한다. 제거한 뒤 enabledPlugins 에 true 만 남은 상태는
    kw-github 의 훅이 실행되지 않으므로 kw-build 가 일한다.
    """
    home = os.environ.get("USERPROFILE") or os.path.expanduser("~")
    claude = Path(home) / ".claude"
    settings = _read_json(claude / "settings.json")
    enabled = settings.get("enabledPlugins") if isinstance(settings, dict) else None
    if not isinstance(enabled, dict) or enabled.get(OLD_PLUGIN) is not True:
        return False
    installed = _read_json(claude / "plugins" / "installed_plugins.json")
    plugins = installed.get("plugins") if isinstance(installed, dict) else None
    records = plugins.get(OLD_PLUGIN) if isinstance(plugins, dict) else None
    if isinstance(records, dict):
        records = [records]
    for record in records if isinstance(records, list) else []:
        folder = record.get("installPath") if isinstance(record, dict) else None
        if folder and Path(folder).is_dir():
            return True
    return False
