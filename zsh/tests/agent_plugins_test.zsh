#!/usr/bin/env zsh
# agent_plugins_sync registers each plugin in the list with Claude Code and
# Codex when their settings lack it, from a temp HOME with stub CLIs, and never
# fails or blocks a launch.

setopt err_return nounset pipe_fail

repo_root=${0:A:h:h:h}
test_tmp=$(mktemp -d "${TMPDIR:-/tmp}/agent-plugins-test.XXXXXX"); test_tmp=${test_tmp:a}
trap 'command rm -rf -- "$test_tmp"' EXIT

export HOME="$test_tmp/home" XDG_CONFIG_HOME="$test_tmp/config" XDG_STATE_HOME="$test_tmp/state"
unset CODEX_HOME CLAUDE_CONFIG_DIR AGENT_PLUGINS_ROOT
export AGENT_PLUGINS_FILE="$test_tmp/plugins.list"
print -r -- "# name  url  id  agents  ref

TokenEconomizer  https://example.invalid/te.git  tokeneconomizer@tokeneconomizer  claude,codex
only-claude      https://example.invalid/oc.git  oc@oc-market                     claude  v1.2  # pinned
broken-line      https://example.invalid/x.git   no-marketplace                   claude" > "$AGENT_PLUGINS_FILE"
stub_bin="$test_tmp/bin" calls="$test_tmp/calls"
mkdir -p "$HOME" "$stub_bin"
ln -s "$repo_root" "$HOME/dotfiles"
path=("$stub_bin" $path)

compdef() { :; }
source "$repo_root/zsh/functions.zsh"

fail() { print -u2 -- "FAIL: $1"; return 1 }
repos="$HOME/personal/repos"
te=tokeneconomizer@tokeneconomizer

# Stub CLIs: log each call and record the plugin the way the real CLIs do (the
# marketplace name is the clone's basename in these fixtures, except oc-market).
# STUB_FAIL=1 fails.
stub() {
  print -r -- "#!/bin/zsh
print -r -- \"$1 \$*\" >> \"$calls\"
[[ -z \"\${STUB_FAIL:-}\" ]] || { print -u2 boom; exit 1; }
mkt() { case \"\${1:t}\" in TokenEconomizer) print tokeneconomizer;; only-claude) print oc-market;; esac }
$2" > "$stub_bin/$1"
  chmod +x "$stub_bin/$1"
}
stub claude '
s="$HOME/.claude/settings.json"; [[ -f "$s" ]] || print "{}" > "$s"
case "$1 $2 $3" in
  "plugin marketplace add") jq --arg m "$(mkt "$4")" --arg p "$4" ".extraKnownMarketplaces[\$m] = {source: {source: \"directory\", path: \$p}}" "$s" > "$s.tmp";;
  "plugin install "*) jq --arg id "$3" ".enabledPlugins[\$id] = true" "$s" > "$s.tmp";;
  *) print "claude launched"; exit 0;;
esac
mv "$s.tmp" "$s"'
stub codex '
c="${CODEX_HOME:-$HOME/.codex}/config.toml"
case "$1 $2 $3" in
  "plugin marketplace add") print "[marketplaces.$(mkt "$4")]\nsource_type = \"local\"\nsource = \"$4\"\n" >> "$c";;
  "plugin add "*) print "[plugins.\"$3\"]\nenabled = true\n" >> "$c";;
  *) print "codex launched";;
esac'

# reset [no-clone]: fresh tool dirs and call log; clones present unless asked.
reset() {
  command rm -rf -- "$HOME/.claude" "$HOME/.codex" "$test_tmp/alt" "$repos" "$XDG_STATE_HOME" "$calls"
  mkdir -p "$HOME/.claude" "$HOME/.codex"
  : > "$calls"
  [[ "${1:-}" == no-clone ]] || mkdir -p "$repos/TokenEconomizer" "$repos/only-claude"
}

test_list_is_parsed_and_bad_lines_skipped() {
  local out
  out=$(agent_plugins_sync --entries)
  [[ "$out" == "TokenEconomizer"$'\t'"https://example.invalid/te.git"$'\t'"$te"$'\t'"claude,codex"$'\t'"-"$'\n'"only-claude"$'\t'"https://example.invalid/oc.git"$'\t'"oc@oc-market"$'\t'"claude"$'\t'"v1.2" ]] \
    || fail "unexpected entries: $out"
}

test_registers_each_plugin_with_its_agents_once() {
  reset
  local out
  out=$(agent_plugins_sync 2>&1)
  [[ "$out" == "agent-plugins: registered $te with claude"$'\n'"agent-plugins: registered $te with codex"$'\n'"agent-plugins: registered oc@oc-market with claude" ]] \
    || fail "expected one line per plugin and tool, got: $out"
  [[ "$(<"$calls")" == "claude plugin marketplace add $repos/TokenEconomizer"$'\n'"claude plugin install $te"$'\n'"codex plugin marketplace add $repos/TokenEconomizer"$'\n'"codex plugin add $te"$'\n'"claude plugin marketplace add $repos/only-claude"$'\n'"claude plugin install oc@oc-market" ]] \
    || fail "unexpected CLI calls: $(<"$calls")"
  : > "$calls"
  out=$(agent_plugins_sync 2>&1)
  [[ -z "$out" && ! -s "$calls" ]] || fail "second run was not a no-op: $out / $(<"$calls")"
}

test_only_the_missing_half_is_registered() {
  reset
  print -r -- '{"extraKnownMarketplaces":{"tokeneconomizer":{}},"enabledPlugins":{"oc@oc-market":true}}' > "$HOME/.claude/settings.json"
  agent_plugins_sync --tool claude >/dev/null
  [[ "$(<"$calls")" == "claude plugin install $te"$'\n'"claude plugin marketplace add $repos/only-claude" ]] \
    || fail "expected only the missing halves, got: $(<"$calls")"
}

test_user_disabled_plugin_is_left_alone() {
  reset
  print -r -- '{"extraKnownMarketplaces":{"tokeneconomizer":{},"oc-market":{}},"enabledPlugins":{"tokeneconomizer@tokeneconomizer":false,"oc@oc-market":false}}' > "$HOME/.claude/settings.json"
  print -r -- $'[marketplaces.tokeneconomizer]\n[plugins."tokeneconomizer@tokeneconomizer"]\nenabled = false' > "$HOME/.codex/config.toml"
  agent_plugins_sync >/dev/null 2>&1
  [[ ! -s "$calls" ]] || fail "disabled plugin was re-registered: $(<"$calls")"
}

test_missing_clones_print_one_hint_and_succeed() {
  reset no-clone
  local err rc=0
  err=$(agent_plugins_sync 2>&1 >/dev/null) || rc=$?
  (( rc == 0 )) || fail "returned $rc"
  [[ "$err" == "agent-plugins: no clone of TokenEconomizer, only-claude in $repos; run ~/dotfiles/deploy.sh --only agent-plugins" ]] \
    || fail "expected exactly one hint line, got: $err"
  [[ ! -s "$calls" ]] || fail "CLI called without a clone"
}

test_cli_failure_is_reported_not_fatal() {
  reset
  local err rc=0
  err=$(STUB_FAIL=1 agent_plugins_sync --tool codex 2>&1 >/dev/null) || rc=$?
  (( rc == 0 )) || fail "returned $rc"
  [[ "$err" == *"could not register $te with codex"* && "$err" != *boom* ]] || fail "unexpected stderr: $err"
}

test_uninstalled_tool_is_skipped() {
  reset
  command rm -rf -- "$HOME/.codex"
  agent_plugins_sync >/dev/null
  [[ "$(<"$calls")" != *codex* ]] || fail "codex registered without ~/.codex"
  [[ ! -e "$HOME/.codex" ]] || fail "created ~/.codex"
}

test_codex_home_respected() {
  reset
  export CODEX_HOME="$test_tmp/alt"
  mkdir -p "$CODEX_HOME"
  agent_plugins_sync --tool codex >/dev/null
  local rc=0
  command grep -qxF "[plugins.\"$te\"]" "$CODEX_HOME/config.toml" || rc=1
  [[ ! -e "$HOME/.codex/config.toml" ]] || rc=1
  unset CODEX_HOME
  (( rc == 0 )) || fail "CODEX_HOME not respected"
}

test_dry_run_and_needs_change_nothing() {
  reset no-clone
  local out
  out=$(_HUBS_DRY=1 agent_plugins_sync 2>&1)
  [[ "$out" == *"would register $te (marketplace plugin) with claude"* && "$out" == *"would register oc@oc-market (marketplace plugin) with claude"* ]] \
    || fail "dry-run narration: $out"
  out=$(agent_plugins_sync --dry-run --tool codex 2>&1)
  [[ "$out" == "would register $te (marketplace plugin) with codex" ]] || fail "--dry-run narration: $out"
  out=$(agent_plugins_sync --needs)
  [[ "$out" == "claude"$'\t'"$HOME/.claude/settings.json"$'\n'"codex"$'\t'"$HOME/.codex/config.toml" ]] || fail "--needs: $out"
  [[ ! -s "$calls" ]] || fail "dry-run or --needs called a CLI: $(<"$calls")"
}

test_opt_out_marker_disables_it() {
  reset
  mkdir -p "$XDG_STATE_HOME/dotfiles/disabled-sync"
  touch "$XDG_STATE_HOME/dotfiles/disabled-sync/agent-plugins"
  [[ -z "$(agent_plugins_sync 2>&1)" && ! -s "$calls" ]] || fail "opt-out marker ignored"
}

test_without_jq_falls_back_to_grep() {
  reset
  local tools="$test_tmp/nojq" t out
  mkdir -p "$tools"
  for t in grep; do ln -sf "$(whence -p $t)" "$tools/$t"; done
  print -r -- '{"enabledPlugins":{"tokeneconomizer@tokeneconomizer":true}}' > "$HOME/.claude/settings.json"
  out=$(path=("$tools"); _ap_missing claude "$te")
  [[ "$out" == marketplace ]] || fail "grep fallback reported: $out"
}

test_wrappers_heal_then_launch() {
  reset
  local out
  out=$(claude --version 2>&1)
  [[ "$out" == *"registered $te with claude"*"registered oc@oc-market with claude"*"claude launched" ]] || fail "claude wrapper: $out"
  out=$(codex --version 2>&1)
  [[ "$out" == *"registered $te with codex"*"codex launched" && "$out" != *oc@* ]] || fail "codex wrapper: $out"
  reset no-clone
  out=$(claude --version 2>&1)
  [[ "$out" == *"no clone of"*"claude launched" ]] || fail "launch blocked without clone: $out"
}

for t in ${(ok)functions[(I)test_*]}; do
  $t || exit 1
done
print "agent_plugins_test: ok"
