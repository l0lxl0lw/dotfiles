# ---------------------------------------------------------------------------
# External agent plugins (ai/agent-plugins.list), each served to Claude Code and
# Codex from one local clone at ~/personal/repos/<name>. Each tool registers the
# clone as a local marketplace and records it in its own settings:
#
#   Claude  ~/.claude/settings.json   extraKnownMarketplaces.<marketplace>,
#                                     enabledPlugins["<plugin>@<marketplace>"]
#   Codex   $CODEX_HOME/config.toml   [marketplaces.<marketplace>],
#                                     [plugins."<plugin>@<marketplace>"]
#
# deploy.sh --only agent-plugins clones and registers them; the claude() and
# codex() wrappers call agent_plugins_sync to re-register one after a wiped
# ~/.claude or ~/.codex. The launch check only reads those files: listing
# plugins through the CLIs is too slow to run on every launch.
#
# A plugin the user disabled (key present, set false) counts as registered and
# is left alone. Declining the installer component writes the usual
# disabled-sync marker, which turns the launch check off.
#
# AGENT_PLUGINS_FILE and AGENT_PLUGINS_ROOT override the list and the clone
# parent (tests).
# ---------------------------------------------------------------------------

_ap_clone() { print -r -- "${AGENT_PLUGINS_ROOT:-$HOME/personal/repos}/$1" }
_ap_claude_dir() { print -r -- "${CLAUDE_CONFIG_DIR:-$HOME/.claude}" }
_ap_codex_dir() { print -r -- "${CODEX_HOME:-$HOME/.codex}" }

# The list file's path is resolved when this file is sourced: %x is only this
# file's name at that moment, not inside a later call.
typeset -g _AP_DEFAULT_LIST="${${(%):-%x}:A:h:h}/ai/agent-plugins.list"
_ap_list() { print -r -- "${AGENT_PLUGINS_FILE:-$_AP_DEFAULT_LIST}" }

# _ap_entries: "name<TAB>url<TAB>id<TAB>agents<TAB>ref" per list entry.
_ap_entries() {
  emulate -L zsh
  local file line name url id agents ref
  file=$(_ap_list)
  [[ -f "$file" ]] || return 0
  while IFS= read -r line || [[ -n "$line" ]]; do
    line="${line%%\#*}"
    read -r name url id agents ref <<< "$line"
    [[ -n "$name" && -n "$url" && "$id" == ?*@?* && -n "$agents" ]] || continue
    print -r -- "$name"$'\t'"$url"$'\t'"$id"$'\t'"$agents"$'\t'"${ref:--}"
  done < "$file"
}

# _ap_settings_file <tool>: the file the tool records plugins in.
_ap_settings_file() {
  case "$1" in
    claude) print -r -- "$(_ap_claude_dir)/settings.json";;
    codex) print -r -- "$(_ap_codex_dir)/config.toml";;
  esac
}

# _ap_missing <tool> <plugin@marketplace>: print what the tool lacks
# ("marketplace", "plugin"), one per line; nothing when it is registered.
_ap_missing() {
  emulate -L zsh
  local tool="$1" id="$2" mkt="${2#*@}" file have
  file=$(_ap_settings_file "$tool")
  if [[ ! -f "$file" ]]; then print -l marketplace plugin; return 0; fi
  case "$tool" in
    claude)
      if (( $+commands[jq] )); then
        # Unreadable JSON: report nothing rather than let a CLI rewrite it.
        have=$(jq -r --arg m "$mkt" --arg id "$id" '
          [ (.extraKnownMarketplaces // {} | has($m)),
            (.enabledPlugins // {} | has($id)) ] | @tsv' "$file" 2>/dev/null) || return 0
        [[ "${have%%$'\t'*}" == true ]] || print marketplace
        [[ "${have##*$'\t'}" == true ]] || print plugin
      else
        command grep -qF "\"$mkt\"" "$file" || print marketplace
        command grep -qF "\"$id\"" "$file" || print plugin
      fi;;
    codex)
      command grep -qxF "[marketplaces.$mkt]" "$file" || \
        command grep -qxF "[marketplaces.\"$mkt\"]" "$file" || print marketplace
      command grep -qxF "[plugins.\"$id\"]" "$file" || print plugin;;
  esac
}

# _ap_installed <tool>: the CLI is on PATH and its config directory exists.
# A missing directory means the tool is not set up here; it is never created.
_ap_installed() {
  (( $+commands[$1] )) || return 1
  case "$1" in
    claude) [[ -d "$(_ap_claude_dir)" ]];;
    codex) [[ -d "$(_ap_codex_dir)" ]];;
    *) return 1;;
  esac
}

# _ap_register <tool> <clone> <plugin@marketplace> <missing...>: add the
# marketplace and/or install the plugin through the tool's own CLI. `command`
# skips the wrappers, which call back into this file.
_ap_register() {
  emulate -L zsh
  local tool="$1" clone="$2" id="$3"; shift 3
  if (( ${@[(Ie)marketplace]} )); then
    command "$tool" plugin marketplace add "$clone" </dev/null || return 1
  fi
  if (( ${@[(Ie)plugin]} )); then
    case "$tool" in
      claude) command claude plugin install "$id" </dev/null || return 1;;
      codex) command codex plugin add "$id" </dev/null || return 1;;
    esac
  fi
}

# agent_plugins_sync [--dry-run] [--needs] [--verbose] [--tool claude|codex]...
# agent_plugins_sync --entries
# Register each listed plugin with each selected, installed tool that lacks it.
#   --dry-run  say what would be registered (also when _HUBS_DRY=1)
#   --needs    print "<tool>\t<settings file>" once per tool that lacks any; change nothing
#   --verbose  show the CLIs' own output (the installer); launches print one line per plugin
#   --entries  print the parsed list ("name url id agents ref", tab-separated) for the installer
# Returns 0 unless the arguments are wrong: a launch must never fail on it.
agent_plugins_sync() {
  emulate -L zsh
  local dry=${_HUBS_DRY:-0} needs=0 verbose=0 tool line name url id agents ref clone rc
  local -a tools missing no_clone needed
  while (( $# )); do
    case "$1" in
      --dry-run) dry=1;;
      --needs) needs=1;;
      --verbose) verbose=1;;
      --entries) _ap_entries; return 0;;
      --tool) [[ "${2:-}" == (claude|codex) ]] || { echo "agent_plugins_sync: --tool claude|codex" >&2; return 2 }
              tools+=("$2"); shift;;
      *) echo "usage: agent_plugins_sync [--dry-run] [--needs] [--verbose] [--tool claude|codex]..." >&2; return 2;;
    esac
    shift
  done
  (( ${#tools} )) || tools=(claude codex)
  _agentcfg_enabled agent-plugins || return 0

  for line in ${(f)"$(_ap_entries)"}; do
    IFS=$'\t' read -r name url id agents ref <<< "$line"
    clone=$(_ap_clone "$name")
    for tool in $tools; do
      [[ ",$agents," == *",$tool,"* ]] || continue
      _ap_installed "$tool" || continue
      missing=(${(f)"$(_ap_missing "$tool" "$id")"})
      (( ${#missing} )) || continue
      if (( needs )); then
        (( ${needed[(Ie)$tool]} )) || { needed+=("$tool"); print -r -- "$tool"$'\t'"$(_ap_settings_file "$tool")" }
        continue
      fi
      if (( dry )); then
        echo "would register $id ($missing) with $tool"; continue
      fi
      if [[ ! -d "$clone" ]]; then
        (( ${no_clone[(Ie)$name]} )) || no_clone+=("$name")
        continue
      fi
      if (( verbose )); then
        _ap_register "$tool" "$clone" "$id" $missing; rc=$?
      else
        _ap_register "$tool" "$clone" "$id" $missing >/dev/null 2>&1; rc=$?
      fi
      if (( rc == 0 )); then
        echo "agent-plugins: registered $id with $tool"
      else
        echo "agent-plugins: could not register $id with $tool; run ~/dotfiles/deploy.sh --only agent-plugins" >&2
      fi
    done
  done
  (( ${#no_clone} )) && \
    echo "agent-plugins: no clone of ${(j:, :)no_clone} in ${AGENT_PLUGINS_ROOT:-$HOME/personal/repos}; run ~/dotfiles/deploy.sh --only agent-plugins" >&2
  return 0
}
