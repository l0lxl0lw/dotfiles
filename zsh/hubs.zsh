# ---------------------------------------------------------------------------
# Hubs: the repositories whose skills, agents, personas and shell config this
# machine loads. The list is machine-local, never tracked:
#
#   ${XDG_CONFIG_HOME:-~/.config}/dotfiles/hubs    one path per line, ~ allowed,
#                                                  # comments and blank lines ignored
#
# A work machine lists a personal hub and a work hub; a personal machine lists
# one. Later lines win a name collision. HUBS_FILE overrides the location.
# ---------------------------------------------------------------------------

# Roots that earlier versions of this repo linked out of. Kept so stale links
# on an upgraded machine are recognized as ours and cleaned up, not orphaned.
typeset -ga _HUBS_LEGACY_ROOTS=(
  "$HOME/dotfiles" "$HOME/dotfiles-private" "$HOME/workspace/claude-config" "$HOME/workspace/azubot"
)

# The dotfiles checkout this file belongs to; the renderer lives beside it.
typeset -g _HUBS_DOTFILES="${${(%):-%x}:A:h:h}"
typeset -gi _HUBS_DRY=0            # set by hubs_sync --dry-run
typeset -ga _HUBS_TOOLS=()         # set by hubs_sync --tool; empty means every tool present

# _hubs_tool_on <tool> <dir>: selected (or no selection), enabled, and installed.
_hubs_tool_on() {
  (( ${#_HUBS_TOOLS} == 0 || ${_HUBS_TOOLS[(Ie)$1]} )) || return 1
  _agentcfg_enabled "$1" || return 1
  [[ -d "$2" ]]
}

_hubs_file() { print -r -- "${HUBS_FILE:-${XDG_CONFIG_HOME:-$HOME/.config}/dotfiles/hubs}" }

# _hubs_listed [--missing]: every path in the hubs file, absolute, once, in
# file order; with --missing only the ones that do not exist.
_hubs_listed() {
  emulate -L zsh
  local file line path only_missing=0
  local -a seen
  [[ "${1:-}" == --missing ]] && only_missing=1
  file=$(_hubs_file)
  [[ -f "$file" ]] || return 0
  while IFS= read -r line || [[ -n "$line" ]]; do
    line="${line%%\#*}"; line="${line## }"; line="${line%% }"
    [[ -n "$line" ]] || continue
    path="$line"
    [[ "$path" == '~' || "$path" == '~/'* ]] && path="$HOME${path#\~}"
    path="${path:a}"                    # absolute, no trailing slash
    (( ${seen[(Ie)$path]} )) && continue
    seen+=("$path")
    if (( only_missing )); then
      [[ -d "$path" ]] || print -r -- "$path"
    else
      print -r -- "$path"
    fi
  done < "$file"
}

# Print each active hub as an absolute path, in file order, once. A listed
# path that does not exist is reported and skipped; its links are left alone
# by the sync, so a mistyped or mid-move line never deletes anything.
hubs_list() {
  emulate -L zsh
  local path file
  file=$(_hubs_file)
  for path in ${(f)"$(_hubs_listed)"}; do
    if [[ -d "$path" ]]; then
      print -r -- "$path"
    else
      print -u2 -r -- "hubs: $path listed in $file does not exist, skipping"
    fi
  done
}

# Hubs this machine has ever linked, so a hub dropped from the list still has
# its links recognised as ours and cleaned up rather than orphaned.
_hubs_seen_file() { print -r -- "${XDG_STATE_HOME:-$HOME/.local/state}/dotfiles/hubs-seen" }
_hubs_remember() {
  local file seen hub
  file=$(_hubs_seen_file)
  mkdir -p "${file:h}"
  [[ -f "$file" ]] && seen=$(<"$file") || seen=""
  for hub in "$@"; do
    [[ "$seen" == *"$hub"* ]] && (( ${${(f)seen}[(Ie)$hub]} )) && continue
    print -r -- "$hub" >> "$file"
  done
}

# Active hubs first, then hubs seen before that are not listed-but-missing
# now (those keep their links), this checkout and the legacy roots:
# everything a managed link may point into. hubs_sync caches the result in
# _HUBS_ROOTS for the run, since _agentcfg_is_managed asks per link.
typeset -ga _HUBS_ROOTS=()
_hubs_roots() {
  if (( ${#_HUBS_ROOTS} )); then print -rl -- "${_HUBS_ROOTS[@]}"; return 0; fi
  local file hub
  local -a missing
  missing=(${(f)"$(_hubs_listed --missing)"})
  hubs_list 2>/dev/null
  file=$(_hubs_seen_file)
  if [[ -f "$file" ]]; then
    for hub in ${(f)"$(<"$file")"}; do
      (( ${missing[(Ie)$hub]} )) || print -r -- "$hub"
    done
  fi
  print -rl -- "$_HUBS_DOTFILES" $_HUBS_LEGACY_ROOTS
}

# hubs_sync_skills <dest-skills-dir> <hub>...
# Link each hub's skills/<name> into the destination. Hub skills live in a
# plain skills/ folder that no tool scans as a project folder, so starting
# Claude or Codex inside a hub lists each skill once, from these links.
# A hub without skills/ still falls back to the older .agents/skills layout.
hubs_sync_skills() {
  emulate -L zsh
  setopt extended_glob
  local dst="$1" hub
  shift
  local -a srcs
  for hub in "$@"; do
    if [[ -d "$hub/skills" ]]; then
      srcs+=("$hub/skills")
    else
      srcs+=("$hub/.agents/skills")
    fi
  done
  _agentcfg_sync_skill_sources "$dst" "${srcs[@]}"
}

# _hubs_link_tree <dest-dir> <subpath> <hub>...
# Symlink every <hub>/<subpath>/**/*.md into <dest-dir>, keeping subfolders.
# A later hub wins a relative name and the override is printed. Managed
# links the hubs no longer provide are removed; empty category dirs pruned.
_hubs_link_tree() {
  local dst="$1" sub="$2" hub f key
  shift 2
  local -A want
  local -a emptied
  for hub in "$@"; do
    [[ -d "$hub/$sub" ]] || continue
    for f in "$hub/$sub"/**/*.md(N-.); do
      key="${f#"$hub/$sub"/}"
      (( ${+want[$key]} )) && echo "override agent '$key': $f over ${want[$key]}"
      want[$key]="$f"
    done
  done
  (( ${_HUBS_DRY:-0} )) || mkdir -p "$dst"
  for f in "$dst"/**/*(N@); do
    _agentcfg_is_managed "$f" || continue
    (( ${+want[${f#"$dst"/}]} )) && continue
    _hubs_rm "$f"
  done
  for key in ${(ko)want}; do
    (( ${_HUBS_DRY:-0} )) || mkdir -p "$dst/${key:h}"
    _agentcfg_link "${want[$key]}" "$dst/$key" "agent '$key'"
  done
  emptied=( "$dst"/**/*(N/) )
  for f in "${(Oa)emptied[@]}"; do rmdir "$f" 2>/dev/null; done
}

# hubs_sync_agents <hub>...
# Claude: symlinks to each hub's committed .claude/agents (Claude-only agents
# included). Codex and OpenCode: rendered per hub with the machine tiers
# overlay, then copied in, later hub wins.
hubs_sync_agents() {
  emulate -L zsh
  setopt extended_glob
  local claude_dir="$HOME/.claude" codex_dir="${CODEX_HOME:-$HOME/.codex}"
  local opencode_dir="${XDG_CONFIG_HOME:-$HOME/.config}/opencode"
  local overlay="${XDG_CONFIG_HOME:-$HOME/.config}/dotfiles/tiers.json"
  local hub stage i=0
  local -a codex_srcs opencode_srcs tiers_args
  [[ -f "$overlay" ]] && tiers_args=(--tiers "$overlay")

  _hubs_tool_on claude "$claude_dir" && _hubs_link_tree "$claude_dir/agents" .claude/agents "$@"

  stage=$(mktemp -d "${TMPDIR:-/tmp}/hubs-agents.XXXXXX") || return 1
  {
    local failed=0 want_render=0
    _hubs_tool_on codex "$codex_dir" && want_render=1
    _hubs_tool_on opencode "$opencode_dir" && want_render=1
    for hub in "$@"; do
      (( want_render )) || break
      [[ -d "$hub/agents/src" ]] || continue
      (( i++ ))
      if ! python3 -B "$_HUBS_DOTFILES/agents/render.py" --hub "$hub" "${tiers_args[@]}" \
          --codex-out "$stage/codex/$i" --opencode-out "$stage/opencode/$i" >/dev/null; then
        echo "hubs_sync: render failed for $hub; its Codex and OpenCode agents are left as they were" >&2
        failed=1
      fi
      codex_srcs+=("$stage/codex/$i"); opencode_srcs+=("$stage/opencode/$i")
    done
    if (( failed )); then
      (( _AGENTCFG_SKIPPED++ ))
    elif _hubs_tool_on codex "$codex_dir"; then
      _hubs_copy_generated "$codex_dir/agents" '*.toml' "${codex_srcs[@]}"
      _hubs_warn_unknown_codex_models "$codex_dir" "$@"
    fi
    (( failed )) || { _hubs_tool_on opencode "$opencode_dir" && _hubs_copy_generated "$opencode_dir/agents" '*.md' "${opencode_srcs[@]}" }
    true
  } always {
    command rm -rf -- "$stage"
  }
  return 0
}

# _hubs_splice_block <file> <begin-marker> <end-marker> <body>
# Replace (or append) the marked block, keeping everything around it. Only
# writes when the block differs. A managed symlink becomes a regular file; a
# foreign regular file without markers is left alone with a warning.
_hubs_splice_block() {
  local file="$1" beg="$2" fin="$3" body="$4" current tmp
  if [[ -L "$file" ]]; then
    if _agentcfg_is_managed "$file"; then
      if (( _HUBS_DRY )); then echo "would replace managed symlink $file with a file"; (( _AGENTCFG_LINKED++ )); return 0; fi
      rm -f -- "$file"
    else
      echo "hubs_sync: $file is a symlink owned by something else, leaving it" >&2
      (( _AGENTCFG_SKIPPED++ )); return 1
    fi
  fi
  if [[ -s "$file" ]] && ! command grep -qF -- "$beg" "$file"; then
    echo "hubs_sync: $file has content but no hubs markers, leaving it" >&2
    (( _AGENTCFG_SKIPPED++ )); return 1
  fi
  current=$([[ -f "$file" ]] && awk -v b="$beg" -v e="$fin" 'index($0,b){f=1;next} index($0,e){f=0;next} f' "$file")
  [[ "$current" == "$body" ]] && return 0
  if (( _HUBS_DRY )); then echo "would write the hubs block in $file"; (( _AGENTCFG_LINKED++ )); return 0; fi
  mkdir -p "${file:h}"
  local pre="" post=""
  if [[ -f "$file" ]]; then
    pre=$(awk -v b="$beg" 'index($0,b){exit} {print}' "$file")
    post=$(awk -v e="$fin" 'f{print} index($0,e){f=1}' "$file")
  fi
  tmp=$(mktemp "${file}.XXXXXX") || return 1
  {
    [[ -n "$pre" ]] && print -r -- "$pre"
    print -r -- "$beg"; print -r -- "$body"; print -r -- "$fin"
    [[ -n "$post" ]] && print -r -- "$post"
    true
  } > "$tmp" && mv -f "$tmp" "$file" && (( _AGENTCFG_LINKED++ )) || { rm -f -- "$tmp"; return 1 }
  return 0
}

# hubs_sync_instructions <hub>...
# One managed block in each tool's global instruction file, built from every
# hub's persona/global.md in hub order under a "## <hub>" heading.
hubs_sync_instructions() {
  emulate -L zsh
  setopt extended_glob
  local beg='<!-- >>> dotfiles hubs >>> -->' fin='<!-- <<< dotfiles hubs <<< -->'
  local hub body="" file
  local -a files
  for hub in "$@"; do
    [[ -f "$hub/persona/global.md" ]] || continue
    body+="## ${hub:t}"$'\n\n'"$(<"$hub/persona/global.md")"$'\n\n'
  done
  body="${body%%$'\n'##}"
  # No hub contributes a persona: do not create instruction files for an empty
  # block, but keep an existing block in step (emptied).
  local create=1; [[ -n "$body" ]] || create=0
  _hubs_tool_on claude "$HOME/.claude" && files+=("$HOME/.claude/CLAUDE.md")
  _hubs_tool_on codex "${CODEX_HOME:-$HOME/.codex}" && files+=("${CODEX_HOME:-$HOME/.codex}/AGENTS.md")
  _hubs_tool_on opencode "${XDG_CONFIG_HOME:-$HOME/.config}/opencode" && files+=("${XDG_CONFIG_HOME:-$HOME/.config}/opencode/AGENTS.md")
  for file in "${files[@]}"; do
    # Nothing to say: only empty an existing regular file's block; never
    # create a file or replace a symlink for an empty block.
    (( create )) || [[ -f "$file" && ! -L "$file" ]] || continue
    _hubs_splice_block "$file" "$beg" "$fin" "$body" || true
  done
  return 0
}

# The herdr binary, or nothing when it is not installed. HERDR_CLI_COMMAND
# overrides; `whence -p` skips the herdr() wrapper in functions.zsh.
_hubs_herdr_cli() {
  local herdr="${HERDR_CLI_COMMAND:-}"
  [[ -n "$herdr" ]] || herdr=$(whence -p herdr 2>/dev/null) || return 1
  [[ -x "$herdr" ]] && print -r -- "$herdr"
}

# _hubs_herdr_local_plugins <herdr>: "<id>\t<root>" for each linked (local)
# plugin herdr knows about.
_hubs_herdr_local_plugins() {
  "$1" plugin list --json 2>/dev/null | python3 -I -c '
import json, sys
try:
    plugins = json.load(sys.stdin)["result"]["plugins"]
except Exception:
    sys.exit(0)
for p in plugins:
    if p.get("source", {}).get("kind") == "local":
        print(p["plugin_id"] + "\t" + p["plugin_root"])
'
}

# hubs_sync_herdr <hub>...
# Link every hub's herdr/plugins/<name>/ into herdr and write every hub's
# herdr/keys.toml as one managed block in herdr's config.toml. A later hub wins
# a plugin folder name. Linking again refreshes herdr's copy of the manifest,
# so every run relinks; only new links are counted. Hub plugins that are gone
# are unlinked, which needs a running herdr server; without one they are
# reported and left for the next sync.
hubs_sync_herdr() {
  emulate -L zsh
  setopt extended_glob
  local herdr hub dir key id root conf before after body=""
  local beg='# >>> dotfiles hubs >>>' fin='# <<< dotfiles hubs <<<'
  herdr=$(_hubs_herdr_cli) || return 0
  local -A want current
  for hub in "$@"; do
    for dir in "$hub"/herdr/plugins/*(N/); do
      [[ -f "$dir/herdr-plugin.toml" ]] || continue
      key="${dir:t}"; dir="${dir:A}"
      (( ${+want[$key]} )) && echo "override herdr plugin '$key': $dir over ${want[$key]}"
      want[$key]="$dir"
    done
  done
  local line
  for line in ${(f)"$(_hubs_herdr_local_plugins "$herdr")"}; do
    [[ "$line" == *$'\t'* ]] || continue
    current[${line#*$'\t'}]="${line%%$'\t'*}"
  done
  for key in ${(ko)want}; do
    dir="${want[$key]}"
    if (( _HUBS_DRY )); then
      (( ${+current[$dir]} )) || { echo "would link herdr plugin $dir"; (( _AGENTCFG_LINKED++ )) }
      continue
    fi
    if "$herdr" plugin link "$dir" >/dev/null 2>&1; then
      (( ${+current[$dir]} )) || (( _AGENTCFG_LINKED++ ))
    else
      echo "hubs_sync: herdr plugin link failed for $dir; run 'herdr plugin link $dir' to see why" >&2
      (( _AGENTCFG_SKIPPED++ ))
    fi
  done
  # A plugin herdr linked from some hub's herdr/plugins/ that the hubs no longer provide.
  local -a wanted_dirs=("${(@v)want}")
  for root id in "${(@kv)current}"; do
    [[ "$root" == */herdr/plugins/* ]] || continue
    (( ${wanted_dirs[(Ie)$root]} )) && continue
    _hubs_under_root "$root" || continue
    if (( _HUBS_DRY )); then echo "would unlink herdr plugin $id"; (( _AGENTCFG_REMOVED++ )); continue; fi
    if "$herdr" plugin unlink "$id" >/dev/null 2>&1; then
      (( _AGENTCFG_REMOVED++ ))
    else
      echo "hubs_sync: could not unlink herdr plugin $id (is the herdr server running?); the next sync retries" >&2
    fi
  done

  for hub in "$@"; do
    [[ -f "$hub/herdr/keys.toml" ]] || continue
    body+="# ${hub:t}"$'\n'"$(<"$hub/herdr/keys.toml")"$'\n\n'
  done
  body="${body%%$'\n'##}"
  conf="${XDG_CONFIG_HOME:-$HOME/.config}/herdr/config.toml"
  [[ -n "$body" || ( -f "$conf" && ! -L "$conf" ) ]] || return 0
  local had=0; before=""; after=""
  [[ -f "$conf" ]] && { had=1; before=$(<"$conf") }
  # Its status is unreliable (a first write can return 1); compare instead.
  _hubs_splice_block "$conf" "$beg" "$fin" "$body" || true
  [[ -f "$conf" ]] && after=$(<"$conf")
  [[ "$before" != "$after" ]] || return 0
  # Keys herdr rejects would make it fall back to default keys; put the file back.
  if ! "$herdr" config check >/dev/null 2>&1; then
    if (( had )); then print -r -- "$before" > "$conf"; else command rm -f -- "$conf"; fi
    echo "hubs_sync: herdr rejects the hub keys (herdr/keys.toml); $conf left as it was" >&2
    (( _AGENTCFG_SKIPPED++ ))
    return 0
  fi
  "$herdr" server reload-config >/dev/null 2>&1 || true
  return 0
}

# _hubs_herdr_app_stamp <file>...: each file's path and contents (all small),
# so an unchanged set of inputs can skip the merge. Whole-second mtimes would
# miss two edits in the same second.
_hubs_herdr_app_stamp() {
  local f
  for f in "$@"; do
    print -r -- "== $f"
    [[ -f "$f" ]] && print -r -- "$(<"$f")"
  done
}

# hubs_sync_herdr_app <hub>...
# Merge every hub's herdr-app/keys.json into the Herdr app's keys.json, which
# the app reloads live. herdr_app_keys.py does the merge and remembers which
# keys it wrote. The agent wrappers run this on every launch, so a stamp of the
# inputs skips the merge (a python3 start) when nothing changed.
hubs_sync_herdr_app() {
  emulate -L zsh
  local dir="${XDG_CONFIG_HOME:-$HOME/.config}/herdr-app" hub out line
  local state_dir="${XDG_STATE_HOME:-$HOME/.local/state}/dotfiles"
  local state="$state_dir/herdr-app-keys.json" stamp_file="$state_dir/herdr-app-keys.stamp"
  local -a files counts flags
  # The app writes its default keys.json on first start; never create a partial one.
  [[ -f "$dir/keys.json" ]] || return 0
  for hub in "$@"; do
    [[ -f "$hub/herdr-app/keys.json" ]] && files+=("$hub/herdr-app/keys.json")
  done
  (( ${#files} )) || [[ -f "$state" ]] || return 0
  if (( _HUBS_DRY )); then
    flags=(--dry-run)
  elif [[ -f "$stamp_file" && "$(<"$stamp_file")" == "$(_hubs_herdr_app_stamp "$dir/keys.json" "${files[@]}")" ]]; then
    return 0
  fi
  out=$(python3 -I "$_HUBS_DOTFILES/zsh/herdr_app_keys.py" "${flags[@]}" "$dir/keys.json" "$state" "${files[@]}") \
    || { echo "hubs_sync: herdr-app key merge failed; $dir/keys.json left as it was" >&2; (( _AGENTCFG_SKIPPED++ )); return 0 }
  for line in ${(f)out}; do
    if [[ "$line" == counts\ * ]]; then
      counts=(${=line#counts })
      (( _AGENTCFG_LINKED += counts[1], _AGENTCFG_REMOVED += counts[2], _AGENTCFG_SKIPPED += counts[3] ))
    else
      print -r -- "$line"
    fi
  done
  (( _HUBS_DRY )) && return 0
  mkdir -p "$state_dir" && _hubs_herdr_app_stamp "$dir/keys.json" "${files[@]}" > "$stamp_file"
  return 0
}

# _hubs_under_root <path>: true when the path lies in a hub or former root.
_hubs_under_root() {
  local root
  for root in "${(@f)$(_hubs_roots)}"; do
    [[ "$1" == "$root"/* || "$1" == "${root:A}"/* ]] && return 0
  done
  return 1
}

# hubs_doctor: the hubs file, each hub's state and render drift, per-tool
# counts of hub links and generated copies, and Orca's hook status.
hubs_doctor() {
  emulate -L zsh
  setopt extended_glob
  local file hub line tool dir n_links n_copies f orca
  file=$(_hubs_file)
  print -r -- "hubs file: $file$([[ -f "$file" ]] || print -r -- ' (absent)')"
  if [[ -f "$file" ]]; then
    for hub in ${(f)"$(_hubs_listed)"}; do
      if [[ ! -d "$hub" ]]; then print -r -- "  $hub: missing"; continue; fi
      if [[ -d "$hub/agents/src" ]] && ! python3 -B "$_HUBS_DOTFILES/agents/render.py" --hub "$hub" --check >/dev/null 2>&1; then
        print -r -- "  $hub: render drift (run agents/render.py --hub $hub)"
      else
        print -r -- "  $hub: ok"
      fi
    done
  fi
  for tool dir in claude "$HOME/.claude" codex "${CODEX_HOME:-$HOME/.codex}" opencode "${XDG_CONFIG_HOME:-$HOME/.config}/opencode"; do
    [[ -d "$dir" ]] || { print -r -- "  $tool: not installed"; continue }
    n_links=0; n_copies=0
    for f in "$dir"/skills/*(N@) "$dir"/agents/**/*(N@); do _agentcfg_is_managed "$f" && (( n_links++ )); done
    for f in "$dir"/agents/*(N-.); do _hubs_is_generated "$f" && (( n_copies++ )); done
    print -r -- "  $tool: $n_links hub links, $n_copies generated agents$([[ -d "$dir/skills/orca-cli" ]] && print -r -- ', orca-cli present')"
  done
  if [[ -n "${ORCA_CLI_COMMAND:-}" ]]; then orca="$ORCA_CLI_COMMAND"
  elif ! orca=$(command -v orca 2>/dev/null); then orca=/Applications/Orca.app/Contents/Resources/bin/orca; fi
  if [[ -x "$orca" ]]; then
    print -r -- "  orca hooks:"
    "$orca" agent hooks status 2>/dev/null | command grep -E '^(claude|codex|opencode):' | sed 's/^/    /'
  else
    print -r -- "  orca: not installed"
  fi
  return 0
}

# hubs_sync [--dry-run] [--hubs PATH,PATH] [--codex-home DIR] [--tool claude|codex|opencode|herdr|herdr-app]...
# Give every selected tool the active hubs' skills, agents and persona block,
# plus the tool-specific extras. Silent when nothing changes.
hubs_sync() {
  emulate -L zsh
  setopt extended_glob
  local -a hubs tools
  local arg dry=0 codex_home=""
  while (( $# )); do
    arg="$1"; shift
    case "$arg" in
      --dry-run) dry=1;;
      --hubs) for arg in ${(s:,:)1}; do
                [[ "$arg" == '~' || "$arg" == '~/'* ]] && arg="$HOME${arg#\~}"
                hubs+=("${arg:a}")
              done; shift;;
      --codex-home) codex_home="$1"; shift;;
      --tool) tools+=("$1"); shift;;
      *) echo "usage: hubs_sync [--dry-run] [--hubs PATH,PATH] [--codex-home DIR] [--tool claude|codex|opencode|herdr|herdr-app]..." >&2
         return 2;;
    esac
  done
  # No hubs file means not configured yet: link and remove nothing, keep the
  # tool-specific extras (statusline, managed config block) in step, and say so.
  local configured=1
  if (( ! ${#hubs} )); then
    if [[ ! -f "$(_hubs_file)" ]]; then
      configured=0
      # Say so from the installer and --dry-run; tool launches stay silent and
      # `deploy.sh --doctor` reports the absent file.
      if [[ "${DOTFILES_INSTALL:-}" == 1 ]] || (( dry )); then
        echo "hubs_sync: no hubs file at $(_hubs_file); hub links left as they are. Create it with one hub path per line." >&2
      fi
    else
      hubs=(${(f)"$(hubs_list)"})
    fi
  fi
  _HUBS_DRY=$dry; _HUBS_TOOLS=("${tools[@]}")
  (( dry )) || _hubs_remember "${hubs[@]}"
  _HUBS_ROOTS=(); _HUBS_ROOTS=(${(f)"$(_hubs_roots)"})
  local -x CODEX_HOME="${codex_home:-${CODEX_HOME:-$HOME/.codex}}"
  [[ -n "$codex_home" && ! ${_HUBS_DRY:-0} -eq 1 ]] && mkdir -p "$codex_home"
  local claude_dir="$HOME/.claude" codex_dir="$CODEX_HOME"
  local opencode_dir="${XDG_CONFIG_HOME:-$HOME/.config}/opencode"
  _agentcfg_reset

  if (( configured )); then
    _hubs_tool_on claude "$claude_dir" && hubs_sync_skills "$claude_dir/skills" "${hubs[@]}"
    _hubs_tool_on codex "$codex_dir" && hubs_sync_skills "$codex_dir/skills" "${hubs[@]}"
    _hubs_tool_on opencode "$opencode_dir" && hubs_sync_skills "$opencode_dir/skills" "${hubs[@]}"
    hubs_sync_agents "${hubs[@]}"
    hubs_sync_instructions "${hubs[@]}"
    # herdr has no config dir until it first runs, so gate on the binary.
    _hubs_tool_on herdr "$HOME" && hubs_sync_herdr "${hubs[@]}"
    # The Herdr app is a GUI with no wrapper; the agent wrappers ask for it too.
    _hubs_tool_on herdr-app "${XDG_CONFIG_HOME:-$HOME/.config}/herdr-app" && hubs_sync_herdr_app "${hubs[@]}"
  fi
  _hubs_tool_on claude "$claude_dir" && _hubs_claude_settings "$claude_dir"
  _hubs_tool_on codex "$codex_dir" && _hubs_codex_config "$codex_dir"

  _HUBS_DRY=0; _HUBS_TOOLS=(); _HUBS_ROOTS=()
  _agentcfg_report hubs_sync
}
