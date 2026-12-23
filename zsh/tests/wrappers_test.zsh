#!/usr/bin/env zsh
# The claude wrapper keeps the status line in step, forwards arguments and the
# exit status, and installs no global skills or agents.

setopt err_return nounset pipe_fail

repo_root=${0:A:h:h:h}
test_tmp=$(mktemp -d "${TMPDIR:-/tmp}/wrappers-test.XXXXXX"); test_tmp=${test_tmp:a}
trap 'command rm -rf -- "$test_tmp"' EXIT

export HOME="$test_tmp/home" XDG_STATE_HOME="$test_tmp/state" XDG_CONFIG_HOME="$test_tmp/config"
unset CODEX_HOME
mkdir -p "$HOME/.claude"
ln -s "$repo_root" "$HOME/dotfiles"

compdef() { :; }
source "$repo_root/zsh/functions.zsh"

fail() { print -u2 -- "FAIL: $1"; return 1 }

local fake_bin="$test_tmp/bin" report="$test_tmp/claude-args"
mkdir -p "$fake_bin"
print -r -- "#!/bin/sh
printf '%s\n' \"\$@\" > '$report'
exit 7" > "$fake_bin/claude"
chmod +x "$fake_bin/claude"
path=("$fake_bin" $path)

local exit_code=0
claude --agent "two words" >/dev/null 2>&1 || exit_code=$?
(( exit_code == 7 )) || fail "claude wrapper returned $exit_code, expected 7"
[[ "$(<"$report")" == $'--agent\ntwo words' ]] || fail "claude wrapper changed arguments"
[[ -L "$HOME/.claude/hooks/statusline.sh" ]] || fail "status line hook was not linked"
[[ ! -e "$HOME/.claude/skills" && ! -e "$HOME/.claude/agents" ]] || fail "wrapper created global skills or agents"
[[ ! -e "$HOME/.claude/CLAUDE.md" ]] || fail "wrapper wrote a global CLAUDE.md"

# A stale link into a retired hub is recognised as ours by the status-line sync.
mkdir -p "$HOME/.claude/hooks"
ln -s "$HOME/personal/zubot/hooks/gone.sh" "$HOME/.claude/hooks/gone.sh"
# Links into the live repo root belong to the repos there and stay.
ln -s "$HOME/workspace/zubot/hooks/live.sh" "$HOME/.claude/hooks/live.sh"
claude >/dev/null 2>&1 || true
[[ ! -L "$HOME/.claude/hooks/gone.sh" ]] || fail "stale hub hook link was kept"
[[ -L "$HOME/.claude/hooks/live.sh" ]] || fail "link into ~/workspace was removed"

# A declined Claude component still launches but performs no sync.
command rm -rf -- "$HOME/.claude" "$report"
mkdir -p "$XDG_STATE_HOME/dotfiles/disabled-sync"
touch "$XDG_STATE_HOME/dotfiles/disabled-sync/claude"
exit_code=0
claude >/dev/null 2>&1 || exit_code=$?
(( exit_code == 7 )) || fail "disabled claude wrapper returned $exit_code"
[[ ! -e "$HOME/.claude" ]] || fail "disabled claude wrapper synced"

print -- "wrapper tests passed"
