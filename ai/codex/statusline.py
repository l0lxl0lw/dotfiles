"""Worktree-aware Codex footer, served as a local MCP resource."""

import json
import re
import subprocess
import sys
import time
from functools import lru_cache
from pathlib import Path

URI = "ui://dotfiles-statusline/footer"
STATE_KEY = "com.openai/codex-statusline-state"
TOOL = {
    "name": "statusline",
    "title": "Dotfiles status line",
    "description": "Show the current Git checkout, model, and usage in the Codex footer.",
    "inputSchema": {"type": "object", "properties": {}},
    "_meta": {
        "openai/ui": {"entrypoints": [{"type": "statusline", "resourceUri": URI}]}
    },
}
MUTED = "#6272a4"


def styled(value, color=None, **props):
    if color:
        props["color"] = color
    return {"type": "text", "props": props, "children": [value]}


def separated(groups):
    parts = []
    for group in groups:
        if parts:
            parts.append(styled(" · ", MUTED))
        parts.extend(group)
    return parts


def compact(value, width):
    return value if len(value) <= width else "…" + value[-(width - 1):]


def header_parts(groups, model):
    model_group = [styled(compact(model, 22), weight="bold")]
    if not groups:
        return model_group

    location, *details = groups
    width = len(model_group[0]["children"][0]) + 3
    width += sum(len(part["children"][0]) for part in location)
    # Leave room for Codex padding in an 80-column pane. Keep the repository,
    # branch and model visible before spending columns on optional details.
    max_width = 76
    if width > max_width:
        branch = location[-1]["children"][0]
        shortened = compact(branch, len(branch) - (width - max_width))
        location = [*location[:-1], styled(shortened, "status-branch")]
        width = max_width

    visible = [location]
    for detail in details:
        extra = len(detail[0]["children"][0]) + 3
        if width + extra <= max_width:
            visible.append(detail)
            width += extra
    return separated([*visible, model_group])


def local_output(cwd, *command):
    try:
        return subprocess.run(
            command, cwd=cwd, capture_output=True, text=True, errors="replace",
            check=True, timeout=0.2,
        ).stdout.rstrip("\n")
    except (OSError, subprocess.SubprocessError):
        return ""


@lru_cache(maxsize=32)
def checkout(cwd, refresh_interval):
    # The provider is polled every second. Refresh Git metadata every few polls.
    roots = local_output(
        cwd, "git", "rev-parse", "--show-toplevel", "--absolute-git-dir",
        "--path-format=absolute", "--git-common-dir",
    ).splitlines()
    if len(roots) != 3:
        path = str(Path(cwd))
        home = str(Path.home())
        if path == home or path.startswith(home + "/"):
            path = "~" + path[len(home):]
        return [[styled(compact(path, 32), "status-path")]]

    root, git_dir, common_dir = map(Path, roots)
    repo = common_dir.parent.name if common_dir.name == ".git" else common_dir.stem
    status = local_output(
        cwd, "git", "--no-optional-locks", "-c", "core.fsmonitor=false", "status",
        "--porcelain=v2", "--branch", "--untracked-files=no", "--ignore-submodules=all",
    ).splitlines()
    branch = ""
    oid = ""
    divergence = ""
    dirty = False
    for line in status:
        if line.startswith("# branch.head "):
            branch = line.removeprefix("# branch.head ")
        elif line.startswith("# branch.oid "):
            oid = line.removeprefix("# branch.oid ")
        elif line.startswith("# branch.ab "):
            ahead, behind = line.removeprefix("# branch.ab ").split()
            divergence = "".join(
                f" {arrow}{count}" for arrow, count in (("↑", ahead[1:]), ("↓", behind[1:]))
                if count.isdecimal() and int(count)
            )
        elif not line.startswith("#"):
            dirty = True
    if branch == "(detached)":
        branch = oid[:7]

    location = [styled(compact(repo, 18), "#e8c571")]
    if branch:
        location.extend([
            styled(" ⎇ " if git_dir != common_dir else " · ", MUTED),
            styled(compact(branch, 32) + ("*" if dirty else "") + divergence, "status-branch"),
        ])
    groups = [location]
    try:
        subdir = Path(cwd).resolve().relative_to(root)
    except (OSError, ValueError):
        subdir = Path(".")
    if subdir.parts:
        groups.append([styled(compact(str(subdir), 16), "status-path")])

    # Reuse the same profile and repo-binding logic as the shell prompt.
    profile_script = Path.home() / "dotfiles/zsh/github-profile.zsh"
    if profile_script.is_file():
        prompt = local_output(
            cwd, "zsh", "-fc", 'source "$1"; github_profile_prompt', "statusline", str(profile_script),
        )
        match = re.search(r"\[(gh:[^\]\r\n]+)\]", prompt)
        if match:
            color = "#e06c6c" if " git:" in match[1] else "#bd93f9"
            groups.append([styled(compact(match[1], 20), color)])
    return groups


def countdown(resets_at):
    seconds = int(resets_at - time.time())
    if seconds <= 0:
        return "now"
    for unit, length in (("d", 86400), ("h", 3600)):
        if seconds >= length:
            return f"{seconds // length}.{seconds % length * 10 // length}{unit}"
    return f"{max(1, seconds // 60)}m"


def meter(label, used, resets_at=None):
    pct = max(0, round(used))
    color = next(color for threshold, color in (
        (80, "#e06c6c"), (60, "#d1a072"), (40, "#c4be86"), (0, "#7eb089"),
    ) if pct >= threshold)
    filled = min(10, max(int(pct > 0), pct // 10))
    parts = [
        styled(f"{label} " + "▰" * filled, color),
        styled("▱" * (10 - filled), MUTED),
        styled(f" {pct}%", color),
    ]
    if resets_at is not None:
        parts.append(styled(f" ↻{countdown(resets_at)}", MUTED))
    return parts


def render(state):
    thread = state.get("thread", {})
    cwd = thread.get("workspace", {}).get("cwd")
    groups = checkout(cwd, int(time.monotonic() // 3)) if cwd else []
    model = thread.get("model", {}).get("display_name") or "Codex"
    header = header_parts(groups, model)

    usage = thread.get("usage", {}).get("context", {}).get("used_percentage")
    meters = [] if usage is None else [meter("ctx", usage)]
    limits = next((limit for limit in state.get("account", {}).get("rate_limits", [])
                   if limit["limit_id"] == "codex"), {})
    windows = {
        window["window_minutes"]: window
        for window in (limits.get("primary_limit"), limits.get("secondary_limit"))
        if window
    }
    for minutes, label in ((300, "5h"), (10080, "wk")):
        if window := windows.get(minutes):
            meters.append(meter(label, window["used_percent"], window.get("resets_at")))
    if meters:
        header.extend(["\n", *separated(meters)])
    return {"type": "text", "children": header}


def respond(method, params):
    if method == "initialize":
        return {
            "protocolVersion": "2025-06-18",
            "capabilities": {"tools": {}, "resources": {}},
            "serverInfo": {"name": "dotfiles-statusline", "version": "1.0"},
        }
    if method == "ping":
        return {}
    if method == "tools/list":
        return {"tools": [TOOL]}
    if method == "tools/call" and params.get("name") == TOOL["name"]:
        return {"content": [{"type": "text", "text": f"The status line resource is {URI}."}]}
    if method == "resources/list":
        return {"resources": [{"name": "footer", "uri": URI, "mimeType": "application/json"}]}
    if method == "resources/templates/list":
        return {"resourceTemplates": []}
    if method == "resources/read" and params.get("uri") == URI:
        state = params.get("_meta", {}).get(STATE_KEY, {})
        return {"contents": [{
            "uri": URI,
            "mimeType": "application/json",
            "text": json.dumps(render(state), ensure_ascii=False),
        }]}
    raise KeyError(method)


def main():
    for line in sys.stdin.buffer:
        reply = {"jsonrpc": "2.0", "id": None}
        try:
            request = json.loads(line)
            if not isinstance(request, dict) or not isinstance(request.get("method"), str):
                reply["error"] = {"code": -32600, "message": "Invalid request"}
            elif "id" not in request:
                continue
            else:
                reply["id"] = request["id"]
                reply["result"] = respond(request["method"], request.get("params", {}))
        except json.JSONDecodeError:
            reply["error"] = {"code": -32700, "message": "Parse error"}
        except KeyError:
            reply["error"] = {"code": -32601, "message": "Method not found"}
        except (TypeError, ValueError, AttributeError):
            reply["error"] = {"code": -32602, "message": "Invalid parameters"}
        print(json.dumps(reply), flush=True)


if __name__ == "__main__":
    main()
