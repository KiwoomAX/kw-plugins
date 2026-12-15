"""git push 의 인자를 git 이 옵션을 읽는 규칙 그대로 한 번 풀어 표준 형태(PushSpec)로 만든다.

저장 가드(hooks/git_guard.py)는 이 표준 형태만 보고 판정한다. 표기마다 따로 고치지 않기 위해서다(spec 2026-12-15
「표기를 통일하고 고쳐서 실행하기」의 「표기 통일」). 푸는 규칙은 다음과 같다.

- 붙여 쓴 짧은 옵션은 한 글자씩 읽는다. 값을 받는 글자(-o)가 나오면 남은 글자가, 남은 글자가 없으면 다음 단어가 그 값이다.
- 긴 옵션은 git 이 받아 주는 줄임말까지 알아본다. 값을 반드시 받는 긴 옵션은 = 로 붙인 값이 없으면 다음 단어를 값으로
  가져간다. 값을 생략할 수 있는 옵션(--force-with-lease, --signed)은 = 로 붙인 값만 받는다.
- 부정형(--no-dry-run, --no-force, --verify 등)은 앞의 같은 옵션을 취소하고, 같은 옵션을 여러 번 적으면 나중 값이 이긴다.
- -- 뒤는 모두 위치 인자다.

옵션 목록과 줄임말은 git 2.53 의 `git push -h` 를 기준으로 한다. 다른 옵션과 겹치는 줄임말은 git 도 실행하지 않으므로
알아보지 못한 옵션(unknown_option)으로 본다. 다만 후보 중에 기록을 지우거나 덮어쓰거나 검사를 끄는 옵션이 있으면
그 옵션을 적은 것으로도 본다. 후보에 강제 push 종류(--force-with-lease, --force-if-includes)가 있으면 lease 가 아닌
강제 push(--force)로 본다. 판정이 모호하면 위험한 쪽으로 읽는다(spec 「표기 통일」).
"""
from dataclasses import dataclass, field
from typing import Optional

# 짧은 옵션 글자와 그 긴 옵션 이름이다. o 만 값을 받는다.
SHORT = {"v": "verbose", "q": "quiet", "d": "delete", "n": "dry-run", "f": "force", "u": "set-upstream",
         "4": "ipv4", "6": "ipv6", "o": "push-option"}
# 긴 옵션 이름과 값의 종류다. bool 은 값을 받지 않고, value 는 값을 반드시 받고, optarg 는 = 로 붙인 값만 받는다.
LONG = {
    "verbose": "bool", "quiet": "bool", "repo": "value", "all": "bool", "branches": "bool", "mirror": "bool",
    "delete": "bool", "tags": "bool", "dry-run": "bool", "porcelain": "bool", "force": "bool",
    "force-with-lease": "optarg", "force-if-includes": "bool", "recurse-submodules": "value", "thin": "bool",
    "receive-pack": "value", "exec": "value", "set-upstream": "bool", "progress": "bool", "prune": "bool",
    "no-verify": "bool", "follow-tags": "bool", "signed": "optarg", "atomic": "bool", "push-option": "value",
    "ipv4": "bool", "ipv6": "bool",
}
# 부정형(--no-<이름>)을 받지 않는 옵션이다. --no-verify 의 부정형은 --verify 다.
NO_NEGATION = {"ipv4", "ipv6"}
# --branches 는 --all 의 다른 이름이다.
ALIAS = {"branches": "all"}
# 이 줄임말 길이(-- 포함) 이상이면 다른 옵션과 겹쳐도 이 옵션으로 본다. 지금까지 가드가 써 온 길이다.
# --no-v 처럼 git 이 고르지 못하는 줄임말도 엄격한 쪽으로 읽는다. --pr 은 --progress 와 겹쳐 알아보지 못한 옵션이지만,
# 후보에 --prune 이 있어 --prune 을 적은 것으로도 본다(RISKY).
FIXED_SHORTEST = (("mirror", 3), ("no-verify", 6), ("prune", 5), ("push-option", 4), ("receive-pack", 6),
                  ("recurse-submodules", 6), ("exec", 3), ("repo", 5))
# 겹치는 줄임말의 후보에 있으면 그 옵션을 적은 것으로도 보는 옵션이다(부정형이 아닌 쪽만).
RISKY = {"force", "force-with-lease", "force-if-includes", "delete", "mirror", "prune", "no-verify"}
FORCE_KINDS = {"force", "force-with-lease", "force-if-includes"}


@dataclass
class PushSpec:
    """git push 명령의 표준 형태다.

    option_index 는 옵션 이름(-- 를 붙인 git 의 이름, 부정형은 --no-<이름> 과 --verify)마다 그 옵션이 원래 인자 목록의
    몇 번째 단어에서 왔는지와, 붙여 쓴 짧은 옵션이면 그 단어의 몇 번째 글자인지를 적는다. 값을 받는 옵션은 옵션의 위치를
    적는다. remote_index 와 refspec_index 는 원격 이름과 보낼 대상의 단어 위치다. separator_index 는 옵션의 끝을 알리는
    -- 의 단어 위치다(없으면 None). 옵션을 넣을 때는 이 위치보다 앞에 넣어야 git 이 옵션으로 읽는다.
    """
    dry_run: bool = False
    force: bool = False
    lease: list = field(default_factory=list)
    force_if_includes: bool = False
    no_verify: bool = False
    mirror: bool = False
    prune: bool = False
    all: bool = False
    tags: bool = False
    follow_tags: bool = False
    delete: bool = False
    remote: Optional[str] = None
    refspecs: list = field(default_factory=list)
    unknown_option: bool = False
    option_index: dict = field(default_factory=dict)
    remote_index: Optional[int] = None
    refspec_index: list = field(default_factory=list)
    separator_index: Optional[int] = None


def _names():
    """(적을 수 있는 이름, 옵션 이름, 부정형인가) 목록이다."""
    found = []
    for name in LONG:
        option = ALIAS.get(name, name)
        found.append((name, option, False))
        if name == "no-verify":
            found.append(("verify", option, True))
        elif name not in NO_NEGATION:
            found.append(("no-" + name, option, True))
    return found


NAMES = _names()


def resolve(stem):
    """-- 를 뗀 긴 옵션 이름을 (옵션 이름, 부정형인가, 줄임말인가, 위험 옵션 후보) 로 읽는다.

    알아보지 못하면 옵션 이름이 None 이다. 위험 옵션 후보는 겹치는 줄임말일 때 후보 중 RISKY 에 든 옵션 이름이다.
    """
    for written, option, negated in NAMES:
        if stem == written:
            return option, negated, False, set()
    for name, shortest in FIXED_SHORTEST:
        if len(stem) + 2 >= shortest and name.startswith(stem):
            return name, False, True, set()
    candidates = {(option, negated) for written, option, negated in NAMES if written.startswith(stem)}
    if len(candidates) == 1:
        option, negated = candidates.pop()
        return option, negated, True, set()
    return None, False, False, {option for option, negated in candidates if not negated and option in RISKY}


def _set(spec, option, on, value=None):
    """옵션 하나를 표준 형태에 반영한다. 나중에 적은 값이 이긴다."""
    if option == "dry-run":
        spec.dry_run = on
    elif option == "force":
        spec.force = on
    elif option == "force-with-lease":
        if on:
            spec.lease.append(value)
        else:
            spec.lease.clear()
    elif option == "force-if-includes":
        spec.force_if_includes = on
    elif option == "no-verify":
        spec.no_verify = on
    elif option == "follow-tags":
        spec.follow_tags = on
    elif option in ("mirror", "prune", "all", "tags", "delete"):
        setattr(spec, option, on)


def _note(spec, key, place):
    spec.option_index.setdefault(key, []).append(place)


def parse(args):
    """git push 뒤의 인자 목록을 PushSpec 으로 푼다."""
    spec = PushSpec()
    positional = []
    index = 0
    while index < len(args):
        word = args[index]
        if word == "--":
            spec.separator_index = index
            positional += [(i, args[i]) for i in range(index + 1, len(args))]
            break
        if word.startswith("--"):
            stem, has_value, value = word[2:].partition("=")
            option, negated, abbreviated, risky = resolve(stem)
            if option is None:
                spec.unknown_option = True
                if risky & FORCE_KINDS:
                    risky = risky | {"force"}  # 가장 위험한 강제 push 로 읽는다. lease 로 읽으면 lease push 로 통과한다
                for name in risky:
                    _set(spec, name, True)
                    _note(spec, "--" + name, (index, None))
                index += 1
                continue
            kind = LONG[option]
            key = "--" + ("verify" if negated and option == "no-verify" else ("no-" if negated else "") + option)
            _note(spec, key, (index, None))
            if option == "dry-run" and abbreviated and not negated:
                # 줄인 --dry-run 은 시험 실행으로 보지 않는다. 시험 실행으로 잘못 보면 거부할 push 가 통과한다.
                spec.unknown_option = True
                index += 1
                continue
            if negated or kind == "bool":
                if has_value:
                    spec.unknown_option = True  # git 은 값을 받지 않는 옵션에 값을 주면 실행하지 않는다
                _set(spec, option, not negated)
            elif kind == "optarg":
                _set(spec, option, True, value if has_value else None)
            else:
                if not has_value:
                    index += 1
                    if index >= len(args):
                        spec.unknown_option = True  # 값이 없으면 git 이 실행하지 않는다
                _set(spec, option, True)
            index += 1
            continue
        if word.startswith("-") and len(word) > 1:
            for place, char in enumerate(word[1:], start=1):
                option = SHORT.get(char)
                if option is None:
                    spec.unknown_option = True
                    break
                _note(spec, "--" + option, (index, place))
                if option == "push-option":
                    if place == len(word) - 1:
                        index += 1  # 남은 글자가 없으면 다음 단어가 값이다
                        if index >= len(args):
                            spec.unknown_option = True
                    break
                _set(spec, option, True)
            index += 1
            continue
        positional.append((index, word))
        index += 1
    if positional:
        spec.remote_index, spec.remote = positional[0]
        spec.refspec_index = [i for i, _ in positional[1:]]
        spec.refspecs = [w for _, w in positional[1:]]
    return spec
