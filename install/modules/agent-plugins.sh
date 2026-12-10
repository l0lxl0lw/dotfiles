# External agent plugins listed in ai/agent-plugins.list: clone each to
# ~/personal/repos/<name> (the agents install from there), check out its pinned
# ref if it has one, then register it with Claude Code and Codex where each is
# installed. The registration logic lives in zsh/agent-plugins.zsh, which the
# claude() and codex() wrappers also run to put a plugin back after a wiped
# config directory.
ap_sync() {
  DOTFILES_INSTALL=1 DOTFILES_INSTALL_ROOT="$ROOT" \
    zsh -f "$ROOT/install/ai-sync.zsh" agent-plugins "$@"
}

# ap_pin DESTINATION REF: leave the clone detached at REF (tag, branch or full
# commit SHA). Fetches the ref, then moves only when HEAD is elsewhere; a dirty
# clone is preserved.
ap_pin() {
  local dst="$1" ref="$2" want head
  if (( DRY_RUN )); then say "Would check out $ref in $dst"; return 0; fi
  head=$(git -C "$dst" rev-parse HEAD)
  want=$(git -C "$dst" rev-parse -q --verify "$ref^{commit}" 2>/dev/null || true)
  [[ "$want" != "$head" ]] || return 0
  [[ -z "$(git -C "$dst" status --porcelain)" ]] || { say "Dirty repository, not moved to $ref: $dst"; return 2; }
  # Called from an || list, where errexit is off: check each step.
  run git -C "$dst" fetch --depth 1 origin "$ref" || return 1
  # A fetched tag or branch has no local ref, so compare the fetched commit.
  [[ "$(git -C "$dst" rev-parse FETCH_HEAD)" != "$head" ]] || return 0
  run git -C "$dst" -c advice.detachedHead=false checkout --detach FETCH_HEAD || return 1
}

install_component() {
  local root="${AGENT_PLUGINS_ROOT:-$HOME/personal/repos}" list="${AGENT_PLUGINS_FILE:-$ROOT/ai/agent-plugins.list}"
  local status=0 rc name url id agents ref tool file needs
  command -v git >/dev/null 2>&1 || { say 'git is missing; install Command Line Tools first.'; return 2; }
  command -v zsh >/dev/null 2>&1 || { say 'zsh is missing.'; return 2; }
  [[ -f "$list" ]] || { say "No plugin list at $list."; return 2; }

  # Lines come from the zsh parser so both sides read the list the same way.
  while IFS=$'\t' read -r name url id agents ref <&3; do
    rc=0
    if [[ "$ref" == - ]]; then
      clone_plugin "$url" "$root/$name" || rc=$?
    else
      # A pinned clone is detached, so clone_plugin's update pull does not apply.
      MODE=install clone_plugin "$url" "$root/$name" || rc=$?
      if (( rc == 0 )) && [[ -d "$root/$name/.git" ]]; then ap_pin "$root/$name" "$ref" || rc=$?
      elif (( rc == 0 && DRY_RUN )); then say "Would check out $ref in $root/$name"; fi
    fi
    case "$rc" in
      0) ;;
      2) say "$name: clone left as it is; not registered from here."; (( status )) || status=2;;
      130) return 130;;
      *) say "$name: clone failed ($rc)."; status=1;;
    esac
  done 3< <(AGENT_PLUGINS_FILE="$list" ap_sync --entries)

  # Reading the settings files is safe in a dry run; only the CLIs write.
  needs=$(AGENT_PLUGINS_FILE="$list" ap_sync --needs)
  if [[ -z "$needs" ]]; then
    say 'Agent plugins: already registered with every installed agent (or none is installed).'
    return "$status"
  fi
  # fd 3 keeps stdin free for approve_change's prompt.
  while IFS=$'\t' read -r tool file <&3; do
    if (( DRY_RUN )); then
      AGENT_PLUGINS_FILE="$list" ap_sync --dry-run --tool "$tool"
      continue
    fi
    # approve_change returns 2 to skip; anything else (130 cancel) is fatal.
    rc=0; approve_change "$file" || rc=$?
    if (( rc == 2 )); then (( status )) || status=2; continue; elif (( rc )); then return "$rc"; fi
    AGENT_PLUGINS_FILE="$list" ap_sync --verbose --tool "$tool"
    if [[ -n "$(AGENT_PLUGINS_FILE="$list" ap_sync --needs --tool "$tool")" ]]; then
      say "Agent plugins: $tool registration incomplete; see the output above."
      status=1
    fi
  done 3<<< "$needs"
  if (( ! DRY_RUN )) && [[ "$needs" == codex* || "$needs" == *$'\n'codex* ]]; then
    say 'Agent plugins: in a fresh Codex session, approve any plugin hooks once through /hooks.'
  fi
  return "$status"
}
