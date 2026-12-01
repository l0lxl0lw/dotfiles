#!/usr/bin/env zsh
# hubs_sync links every active hub's skills, agents and personas into each
# tool, later hub wins, and never touches what it does not own.

setopt err_return nounset pipe_fail

repo_root=${0:A:h:h:h}
test_tmp=$(mktemp -d "${TMPDIR:-/tmp}/hubs-sync-test.XXXXXX"); test_tmp=${test_tmp:a}
trap 'command rm -rf -- "$test_tmp"' EXIT

export HOME="$test_tmp/home" XDG_CONFIG_HOME="$test_tmp/config" XDG_STATE_HOME="$test_tmp/state"
unset CODEX_HOME
# Never reach a real herdr; the herdr tests install a stub.
export HERDR_CLI_COMMAND="$test_tmp/no-herdr"
mkdir -p "$HOME" "$XDG_CONFIG_HOME/dotfiles"
ln -s "$repo_root" "$HOME/dotfiles"
hubs_file="$XDG_CONFIG_HOME/dotfiles/hubs"

compdef() { :; }
source "$repo_root/zsh/functions.zsh"
source "$repo_root/zsh/hubs.zsh"

fail() { print -u2 -- "FAIL: $1"; return 1 }
assert_link_to() {
  [[ -L "$1" ]] || fail "$1 is not a symlink"
  [[ "${1:A}" == "${2:A}" ]] || fail "$1 resolves to ${1:A}, expected ${2:A}"
}

# make_hub <path> <skill>...  creates skills/<skill>/SKILL.md for each
# (SKILLS_SUBDIR=.agents/skills builds the older layout instead)
make_hub() {
  local hub="$1" s sub="${SKILLS_SUBDIR:-skills}"; shift
  for s in "$@"; do
    mkdir -p "$hub/$sub/$s"
    print -- "---\nname: $s\ndescription: $s from ${hub:t}\n---" > "$hub/$sub/$s/SKILL.md"
  done
}
fresh() { local d="$test_tmp/$1"; rm -rf "$d"; mkdir -p "$d"; print -r -- "$d" }

test_links_each_hub_skill_once() {
  local zubot="$HOME/h1/zubot" azubot="$HOME/h1/azubot" dest
  make_hub "$zubot" honest-check; make_hub "$azubot" ds-develop
  dest=$(fresh dest1)
  hubs_sync_skills "$dest" "$zubot" "$azubot" >/dev/null
  assert_link_to "$dest/honest-check" "$zubot/skills/honest-check"
  assert_link_to "$dest/ds-develop" "$azubot/skills/ds-develop"
  (( $(ls "$dest" | wc -l) == 2 )) || fail "expected exactly two links in $dest"
}

test_later_hub_wins_and_prints_override() {
  local zubot="$HOME/h2/zubot" azubot="$HOME/h2/azubot" dest out
  make_hub "$zubot" parallel-explore; make_hub "$azubot" parallel-explore
  dest=$(fresh dest2)
  out=$(hubs_sync_skills "$dest" "$zubot" "$azubot" 2>/dev/null)
  assert_link_to "$dest/parallel-explore" "$azubot/skills/parallel-explore"
  [[ "$out" == *"override skill 'parallel-explore': $azubot/skills/parallel-explore over $zubot/skills/parallel-explore"* ]] \
    || fail "override line missing, got: $out"
}

test_skills_dir_wins_over_agents_skills() {
  local hub="$HOME/h3/azubot" dest
  make_hub "$hub" ds-develop
  SKILLS_SUBDIR=.agents/skills make_hub "$hub" old-skill
  dest=$(fresh dest3)
  hubs_sync_skills "$dest" "$hub" >/dev/null
  assert_link_to "$dest/ds-develop" "$hub/skills/ds-develop"
  (( $(ls "$dest" | wc -l) == 1 )) || fail "expected one link, got: $(ls "$dest")"
}

test_hub_without_skills_dir_falls_back_to_agents_skills() {
  local zubot="$HOME/h3b/zubot" azubot="$HOME/h3b/azubot" dest
  SKILLS_SUBDIR=.agents/skills make_hub "$zubot" honest-check
  make_hub "$azubot" ds-develop
  dest=$(fresh dest3b)
  hubs_sync_skills "$dest" "$zubot" "$azubot" >/dev/null
  assert_link_to "$dest/honest-check" "$zubot/.agents/skills/honest-check"
  assert_link_to "$dest/ds-develop" "$azubot/skills/ds-develop"
}

test_empty_hub_list_removes_only_managed_links() {
  local dest stale="$HOME/workspace/azubot/skills/old"
  dest=$(fresh dest4)
  mkdir -p "$dest/aws-cdk" "$dest/.system"
  ln -s /opt/x/foreign "$dest/foreign"
  ln -s "$stale" "$dest/old"
  hubs_sync_skills "$dest" >/dev/null
  [[ -d "$dest/aws-cdk" && -d "$dest/.system" ]] || fail "real directories were removed"
  [[ -L "$dest/foreign" ]] || fail "foreign symlink was removed"
  [[ ! -e "$dest/old" && ! -L "$dest/old" ]] || fail "stale legacy link was not removed"
}

test_missing_hub_keeps_its_links() {
  local zubot="$HOME/h5/zubot" gone="$HOME/h5/gone" dest
  make_hub "$zubot" honest-check
  dest=$(fresh dest5)
  ln -s "$gone/skills/vanished" "$dest/vanished"
  print -rl -- "$zubot" "$gone" > "$hubs_file"
  hubs_sync_skills "$dest" ${(f)"$(hubs_list 2>/dev/null)"} >/dev/null
  [[ -L "$dest/vanished" ]] || fail "link into a missing hub was removed"
  assert_link_to "$dest/honest-check" "$zubot/skills/honest-check"
}


# make_hub_agents <hub> <name>...  one agents/src entry per name (fast/research),
# a tiers.json, and the committed three-way render.
make_hub_agents() {
  local hub="$1" n; shift
  mkdir -p "$hub/agents/src"
  for n in "$@"; do
    print -- "---\nname: $n\ndescription: $n from ${hub:t}\ntier: fast\naccess: research\n---\n\nBody of $n.\n" \
      > "$hub/agents/src/$n.md"
  done
  print -r -- '{"claude":{"fast":{"model":"haiku"}},"codex":{"fast":{"model":"gpt-6-luna"}},"opencode":{"fast":{"model":"openai/gpt-6-luna"}}}' \
    > "$hub/tiers.json"
  python3 -B "$repo_root/agents/render.py" --hub "$hub" >/dev/null
}
first_line() { head -n 2 -- "$1" }   # notice is line 1 (TOML) or line 2 after the fence (Markdown)

test_agents_claude_linked_with_subfolders() {
  local hub="$HOME/a1/azubot"
  make_hub_agents "$hub" ds-locator
  mkdir -p "$hub/.claude/agents/persona"
  print -- "---\nname: azubot\ndescription: persona\n---\nhand" > "$hub/.claude/agents/persona/azubot.md"
  rm -rf "$HOME/.claude"; mkdir -p "$HOME/.claude" "$HOME/.codex" "$XDG_CONFIG_HOME/opencode"
  hubs_sync_agents "$hub" >/dev/null
  assert_link_to "$HOME/.claude/agents/ds-locator.md" "$hub/.claude/agents/ds-locator.md"
  assert_link_to "$HOME/.claude/agents/persona/azubot.md" "$hub/.claude/agents/persona/azubot.md"
}

test_agents_codex_and_opencode_are_generated_copies() {
  local hub="$HOME/a2/azubot" f
  make_hub_agents "$hub" ds-locator
  rm -rf "$HOME/.claude" "$HOME/.codex" "$XDG_CONFIG_HOME/opencode"
  mkdir -p "$HOME/.claude" "$HOME/.codex" "$XDG_CONFIG_HOME/opencode"
  hubs_sync_agents "$hub" >/dev/null
  for f in "$HOME/.codex/agents/ds-locator.toml" "$XDG_CONFIG_HOME/opencode/agents/ds-locator.md"; do
    [[ -f "$f" && ! -L "$f" ]] || fail "$f is not a regular file"
    [[ "$(first_line "$f")" == *"Generated by render.py"* ]] || fail "$f lacks the render notice"
  done
  grep -q 'model = "gpt-6-luna"' "$HOME/.codex/agents/ds-locator.toml" || fail "codex model missing"
}

test_agents_machine_tiers_change_opencode_model() {
  local hub="$HOME/a3/azubot"
  make_hub_agents "$hub" ds-locator
  rm -rf "$HOME/.claude" "$HOME/.codex" "$XDG_CONFIG_HOME/opencode"
  mkdir -p "$HOME/.claude" "$HOME/.codex" "$XDG_CONFIG_HOME/opencode"
  print -r -- '{"opencode":{"fast":{"model":"openrouter/zed"}}}' > "$XDG_CONFIG_HOME/dotfiles/tiers.json"
  hubs_sync_agents "$hub" >/dev/null
  grep -q 'model: openrouter/zed' "$XDG_CONFIG_HOME/opencode/agents/ds-locator.md" || fail "machine tier not applied"
  grep -q 'model: openai/gpt-6-luna' "$hub/.opencode/agents/ds-locator.md" || fail "committed render was changed"
  rm -f "$XDG_CONFIG_HOME/dotfiles/tiers.json"
}

test_agents_foreign_files_survive() {
  local hub="$HOME/a4/azubot"
  make_hub_agents "$hub" ds-locator
  rm -rf "$HOME/.claude" "$HOME/.codex" "$XDG_CONFIG_HOME/opencode"
  mkdir -p "$HOME/.claude/agents/vendor" "$HOME/.codex/agents" "$XDG_CONFIG_HOME/opencode/agents"
  print -r -- 'vendor' > "$HOME/.claude/agents/vendor/x.md"
  print -r -- 'name = "vendor"' > "$HOME/.codex/agents/vendor.toml"
  print -r -- 'name = "foreign"' > "$HOME/.codex/agents/ds-locator.toml"
  print -- '---\nmine\n---' > "$XDG_CONFIG_HOME/opencode/agents/mine.md"
  hubs_sync_agents "$hub" 2>/dev/null >/dev/null
  [[ "$(<"$HOME/.claude/agents/vendor/x.md")" == vendor ]] || fail "foreign claude agent removed"
  [[ "$(<"$HOME/.codex/agents/vendor.toml")" == 'name = "vendor"' ]] || fail "foreign codex role removed"
  [[ "$(<"$HOME/.codex/agents/ds-locator.toml")" == 'name = "foreign"' ]] || fail "foreign same-name role replaced"
  [[ -f "$XDG_CONFIG_HOME/opencode/agents/mine.md" ]] || fail "foreign opencode agent removed"
}

test_agents_later_hub_wins_name() {
  local zubot="$HOME/a5/zubot" azubot="$HOME/a5/azubot" out
  make_hub_agents "$zubot" locator; make_hub_agents "$azubot" locator
  rm -rf "$HOME/.claude" "$HOME/.codex" "$XDG_CONFIG_HOME/opencode"
  mkdir -p "$HOME/.claude" "$HOME/.codex" "$XDG_CONFIG_HOME/opencode"
  out=$(hubs_sync_agents "$zubot" "$azubot" 2>/dev/null)
  assert_link_to "$HOME/.claude/agents/locator.md" "$azubot/.claude/agents/locator.md"
  grep -q 'locator from azubot' "$HOME/.codex/agents/locator.toml" || fail "codex copy is not azubot's"
  grep -q 'locator from azubot' "$XDG_CONFIG_HOME/opencode/agents/locator.md" || fail "opencode copy is not azubot's"
  [[ "$out" == *"override agent 'locator.md'"* ]] || fail "override line missing: $out"
}

test_agents_unknown_codex_tier_model_warns() {
  local hub="$HOME/a6/azubot" err
  make_hub_agents "$hub" ds-locator
  rm -rf "$HOME/.claude" "$HOME/.codex" "$XDG_CONFIG_HOME/opencode"
  mkdir -p "$HOME/.claude" "$HOME/.codex" "$XDG_CONFIG_HOME/opencode"
  print -r -- '{"models": [{"slug": "gpt-6-astra"}]}' > "$HOME/.codex/models_cache.json"
  err=$(hubs_sync_agents "$hub" 2>&1 >/dev/null)
  [[ "$err" == *"gpt-6-luna"* ]] || fail "expected a warning naming gpt-6-luna, got: $err"
  rm -f "$HOME/.codex/models_cache.json"
}


BEG='<!-- >>> dotfiles hubs >>> -->'
FIN='<!-- <<< dotfiles hubs <<< -->'
make_persona() { mkdir -p "$1/persona"; print -- "$2" > "$1/persona/global.md" }
reset_homes() {
  rm -rf "$HOME/.claude" "$HOME/.codex" "$XDG_CONFIG_HOME/opencode"
  mkdir -p "$HOME/.claude" "$HOME/.codex" "$XDG_CONFIG_HOME/opencode"
}

test_instructions_writes_block_in_hub_order() {
  local zubot="$HOME/i1/zubot" azubot="$HOME/i1/azubot" f
  make_persona "$zubot" "Be warm."; make_persona "$azubot" "Inside defensestorm-eng repos, be strict."
  reset_homes
  hubs_sync_instructions "$zubot" "$azubot" >/dev/null
  for f in "$HOME/.claude/CLAUDE.md" "$HOME/.codex/AGENTS.md" "$XDG_CONFIG_HOME/opencode/AGENTS.md"; do
    [[ -f "$f" ]] || fail "$f missing"
    [[ "$(<"$f")" == *"$BEG"*"## zubot"*"Be warm."*"## azubot"*"be strict."*"$FIN"* ]] || fail "$f block wrong: $(<"$f")"
  done
}

test_instructions_preserves_text_outside_markers() {
  local zubot="$HOME/i2/zubot" f="$HOME/.claude/CLAUDE.md"
  make_persona "$zubot" "Be warm."
  reset_homes
  print -- "above\n$BEG\nold\n$FIN\nbelow" > "$f"
  hubs_sync_instructions "$zubot" >/dev/null
  [[ "$(<"$f")" == "above"*"$BEG"*"Be warm."*"$FIN"*"below" ]] || fail "surrounding text lost: $(<"$f")"
  [[ "$(<"$f")" != *"old"* ]] || fail "old block content survived"
}

test_instructions_replaces_managed_symlink_keeps_foreign_file() {
  local zubot="$HOME/i3/zubot" err
  make_persona "$zubot" "Be warm."
  reset_homes
  ln -s "$HOME/dotfiles/ai/codex/AGENTS.md" "$HOME/.codex/AGENTS.md"
  print -r -- "hand written, no markers" > "$HOME/.claude/CLAUDE.md"
  err=$(hubs_sync_instructions "$zubot" 2>&1 >/dev/null)
  [[ -f "$HOME/.codex/AGENTS.md" && ! -L "$HOME/.codex/AGENTS.md" ]] || fail "managed symlink not replaced by a file"
  [[ "$(<"$HOME/.codex/AGENTS.md")" == *"Be warm."* ]] || fail "codex AGENTS.md lacks the block"
  [[ "$(<"$HOME/.claude/CLAUDE.md")" == "hand written, no markers" ]] || fail "foreign CLAUDE.md was changed"
  [[ "$err" == *CLAUDE.md* ]] || fail "expected a warning naming CLAUDE.md, got: $err"
}

test_instructions_no_write_when_unchanged() {
  local zubot="$HOME/i4/zubot" f="$HOME/.claude/CLAUDE.md" before after
  make_persona "$zubot" "Be warm."
  reset_homes
  hubs_sync_instructions "$zubot" >/dev/null
  before=$(stat -f %m "$f"); sleep 1
  hubs_sync_instructions "$zubot" >/dev/null
  after=$(stat -f %m "$f")
  [[ "$before" == "$after" ]] || fail "file rewritten although unchanged"
}

test_instructions_hub_without_persona_is_skipped() {
  local zubot="$HOME/i5/zubot" bare="$HOME/i5/bare"
  make_persona "$zubot" "Be warm."; mkdir -p "$bare"
  reset_homes
  hubs_sync_instructions "$zubot" "$bare" >/dev/null
  [[ "$(<"$HOME/.claude/CLAUDE.md")" != *"## bare"* ]] || fail "hub without persona produced a heading"
}


# A full hub with one skill, one rendered agent and a persona.
make_full_hub() {
  make_hub "$1" "$2"; make_hub_agents "$1" "$3"; make_persona "$1" "Persona of ${1:t}."
}

test_sync_dry_run_writes_nothing_and_lists_plan() {
  local zubot="$HOME/s1/zubot" out
  make_full_hub "$zubot" honest-check locator
  reset_homes
  print -rl -- "$zubot" > "$hubs_file"
  out=$(hubs_sync --dry-run 2>&1)
  [[ -z "$(ls -A "$HOME/.claude")" && -z "$(ls -A "$HOME/.codex")" ]] || fail "dry run wrote: $(ls -A "$HOME/.claude" "$HOME/.codex")"
  [[ "$out" == *"link"*"honest-check"* && "$out" == *"copy"*"locator.toml"* && "$out" == *"CLAUDE.md"* ]] \
    || fail "dry run plan incomplete: $out"
}

test_sync_hubs_flag_limits_to_named_hubs() {
  local zubot="$HOME/s2/zubot" azubot="$HOME/s2/azubot"
  make_full_hub "$zubot" honest-check locator; make_full_hub "$azubot" ds-develop ds-locator
  reset_homes
  print -rl -- "$zubot" "$azubot" > "$hubs_file"
  hubs_sync --hubs "$azubot" >/dev/null 2>&1
  [[ -L "$HOME/.claude/skills/ds-develop" && ! -e "$HOME/.claude/skills/honest-check" ]] || fail "--hubs did not limit hubs"
  [[ "$(<"$HOME/.claude/CLAUDE.md")" != *"## zubot"* ]] || fail "--hubs leaked zubot persona"
}

test_sync_codex_home_flag_targets_other_home() {
  local azubot="$HOME/s3/azubot" other="$HOME/s3/codex-home"
  make_full_hub "$azubot" ds-develop ds-locator
  reset_homes
  print -rl -- "$azubot" > "$hubs_file"
  hubs_sync --tool codex --codex-home "$other" >/dev/null 2>&1
  [[ -L "$other/skills/ds-develop" && -f "$other/agents/ds-locator.toml" && -f "$other/AGENTS.md" ]] || fail "codex home not populated: $(ls -R "$other" 2>&1)"
  [[ -z "$(ls -A "$HOME/.codex")" ]] || fail "~/.codex was touched: $(ls -A "$HOME/.codex")"
}

test_sync_tool_flag_limits_tools() {
  local zubot="$HOME/s4/zubot"
  make_full_hub "$zubot" honest-check locator
  reset_homes
  print -rl -- "$zubot" > "$hubs_file"
  hubs_sync --tool opencode >/dev/null 2>&1
  [[ -L "$XDG_CONFIG_HOME/opencode/skills/honest-check" && -f "$XDG_CONFIG_HOME/opencode/agents/locator.md" ]] || fail "opencode not synced"
  [[ -z "$(ls -A "$HOME/.claude")" && -z "$(ls -A "$HOME/.codex")" ]] || fail "other tools were touched"
}

test_sync_silent_on_second_run() {
  local zubot="$HOME/s5/zubot" out
  make_full_hub "$zubot" honest-check locator
  reset_homes
  print -rl -- "$zubot" > "$hubs_file"
  hubs_sync >/dev/null 2>&1
  out=$(hubs_sync 2>&1)
  [[ -z "$out" ]] || fail "second run was not silent: $out"
}

test_sync_disabled_tool_is_skipped() {
  local zubot="$HOME/s6/zubot"
  make_full_hub "$zubot" honest-check locator
  reset_homes
  print -rl -- "$zubot" > "$hubs_file"
  mkdir -p "$XDG_STATE_HOME/dotfiles/disabled-sync"; touch "$XDG_STATE_HOME/dotfiles/disabled-sync/codex"
  hubs_sync >/dev/null 2>&1
  rm -f "$XDG_STATE_HOME/dotfiles/disabled-sync/codex"
  [[ -L "$HOME/.claude/skills/honest-check" && -z "$(ls -A "$HOME/.codex")" ]] || fail "disabled codex was synced"
}


# Final-review fixes.
test_fix_missing_hub_keeps_links_after_being_synced() {
  local zubot="$HOME/f1/zubot" azubot="$HOME/f1/azubot"
  make_full_hub "$zubot" honest-check locator; make_full_hub "$azubot" ds-develop ds-locator
  reset_homes
  print -rl -- "$zubot" "$azubot" > "$hubs_file"
  hubs_sync >/dev/null 2>&1
  mv "$azubot" "$azubot.moved"
  hubs_sync --tool claude >/dev/null 2>&1
  [[ -L "$HOME/.claude/skills/ds-develop" ]] || fail "links into a listed-but-missing hub were removed"
  mv "$azubot.moved" "$azubot"
}

test_fix_dropped_hub_is_cleaned_up() {
  local zubot="$HOME/f2/zubot" azubot="$HOME/f2/azubot"
  make_full_hub "$zubot" honest-check locator; make_full_hub "$azubot" ds-develop ds-locator
  reset_homes
  print -rl -- "$zubot" "$azubot" > "$hubs_file"
  hubs_sync >/dev/null 2>&1
  print -rl -- "$zubot" > "$hubs_file"
  hubs_sync >/dev/null 2>&1
  [[ ! -L "$HOME/.claude/skills/ds-develop" && ! -e "$HOME/.codex/agents/ds-locator.toml" ]] || fail "dropped hub's links survived"
  [[ -L "$HOME/.claude/skills/honest-check" ]] || fail "remaining hub lost its links"
}

test_fix_render_failure_keeps_previous_copies() {
  local azubot="$HOME/f3/azubot" err
  make_full_hub "$azubot" ds-develop ds-locator
  reset_homes
  print -rl -- "$azubot" > "$hubs_file"
  hubs_sync >/dev/null 2>&1
  print -- "---\nname: ds-locator\ndescription: x\ntier: bogus\naccess: research\n---\n\nB.\n" > "$azubot/agents/src/ds-locator.md"
  err=$(hubs_sync 2>&1 >/dev/null)
  [[ -f "$HOME/.codex/agents/ds-locator.toml" && -f "$XDG_CONFIG_HOME/opencode/agents/ds-locator.md" ]] || fail "render failure removed previous copies"
  [[ "$err" == *"render failed"* ]] || fail "render failure not reported: $err"
}

test_fix_empty_persona_leaves_managed_symlink_alone() {
  local zubot="$HOME/f4/zubot" out
  make_hub "$zubot" honest-check          # no persona
  reset_homes
  mkdir -p "$HOME/dotfiles/ai/codex"
  ln -s "$HOME/dotfiles/ai/codex/AGENTS.md" "$HOME/.codex/AGENTS.md"
  print -rl -- "$zubot" > "$hubs_file"
  out=$(hubs_sync --dry-run 2>&1)
  [[ "$out" != *"AGENTS.md"* ]] || fail "dry run promised to touch AGENTS.md: $out"
  hubs_sync >/dev/null 2>&1
  [[ -L "$HOME/.codex/AGENTS.md" ]] || fail "managed symlink removed although no persona exists"
}

test_fix_absent_hubs_file_removes_nothing() {
  local zubot="$HOME/f5/zubot" err
  make_full_hub "$zubot" honest-check locator
  reset_homes
  print -rl -- "$zubot" > "$hubs_file"
  hubs_sync >/dev/null 2>&1
  rm -f "$hubs_file"
  err=$(hubs_sync 2>&1 >/dev/null)
  [[ -L "$HOME/.claude/skills/honest-check" ]] || fail "absent hubs file removed links"
  [[ -z "$err" ]] || fail "launch-time sync should stay silent without a hubs file: $err"
  err=$(hubs_sync --dry-run 2>&1 >/dev/null)
  [[ "$err" == *"no hubs file"* ]] || fail "absent hubs file not reported by --dry-run: $err"
  : > "$hubs_file"
  hubs_sync >/dev/null 2>&1
  [[ ! -L "$HOME/.claude/skills/honest-check" ]] || fail "empty hubs file did not remove links"
}

# --- herdr -------------------------------------------------------------------

# A herdr stand-in: plugins live in $HERDR_STUB/plugins (id<TAB>root), calls are
# logged to $HERDR_STUB/log, unlink fails while $HERDR_STUB/down exists, and
# config check fails when config.toml contains BAD.
herdr_stub() {
  export HERDR_STUB="$test_tmp/herdr-stub" HERDR_CLI_COMMAND="$test_tmp/herdr-stub/herdr"
  rm -rf "$HERDR_STUB"; mkdir -p "$HERDR_STUB"; : > "$HERDR_STUB/plugins"
  cat > "$HERDR_CLI_COMMAND" <<'STUB'
#!/usr/bin/env python3
import json, os, re, sys
d = os.environ["HERDR_STUB"]; a = sys.argv[1:]
open(d + "/log", "a").write(" ".join(a) + "\n")
rows = [l.rstrip("\n").split("\t") for l in open(d + "/plugins") if l.strip()]
def save(rs): open(d + "/plugins", "w").write("".join(i + "\t" + r + "\n" for i, r in rs))
if a[:2] == ["plugin", "list"]:
    print(json.dumps({"result": {"plugins": [{"plugin_id": i, "plugin_root": r, "source": {"kind": "local"}} for i, r in rows]}}))
elif a[:2] == ["plugin", "link"]:
    pid = re.search(r'^id = "([^"]+)"', open(a[2] + "/herdr-plugin.toml").read(), re.M).group(1)
    save([x for x in rows if x[0] != pid] + [[pid, os.path.realpath(a[2])]])
elif a[:2] == ["plugin", "unlink"]:
    if os.path.exists(d + "/down"): sys.exit(1)
    save([x for x in rows if x[0] != a[2]])
elif a[:2] == ["config", "check"]:
    conf = os.path.join(os.environ["XDG_CONFIG_HOME"], "herdr", "config.toml")
    sys.exit(1 if "BAD" in open(conf).read() else 0)
STUB
  chmod +x "$HERDR_CLI_COMMAND"
}
herdr_conf() { print -r -- "$XDG_CONFIG_HOME/herdr/config.toml" }
# make_herdr_plugin <hub> <folder> [<id>]
make_herdr_plugin() {
  mkdir -p "$1/herdr/plugins/$2"
  print -r -- "id = \"${3:-$2}\"" > "$1/herdr/plugins/$2/herdr-plugin.toml"
}
# make_herdr_keys <hub> <key>
make_herdr_keys() {
  mkdir -p "$1/herdr"
  print -r -- "[[keys.command]]
key = \"$2\"
type = \"plugin_action\"
command = \"x.y\"" > "$1/herdr/keys.toml"
}

test_herdr_links_plugins_and_writes_keys() {
  local zubot="$HOME/r1/zubot" out
  herdr_stub; rm -rf "$XDG_CONFIG_HOME/herdr"
  make_herdr_plugin "$zubot" zz.tools; make_herdr_keys "$zubot" "prefix+l"
  out=$(hubs_sync --hubs "$zubot" --tool herdr 2>&1)
  command grep -q "^zz.tools	${zubot:A}/herdr/plugins/zz.tools$" "$HERDR_STUB/plugins" || fail "plugin not linked: $(<"$HERDR_STUB/plugins")"
  command grep -q 'key = "prefix+l"' "$(herdr_conf)" || fail "keys block missing"
  command grep -q '^# >>> dotfiles hubs >>>$' "$(herdr_conf)" || fail "keys block has no markers"
  command grep -q '^server reload-config$' "$HERDR_STUB/log" || fail "config not reloaded"
  [[ "$out" == *"2 linked"* ]] || fail "expected plugin and keys counted, got: $out"
  out=$(hubs_sync --hubs "$zubot" --tool herdr 2>&1)
  [[ -z "$out" ]] || fail "second sync should be silent: $out"
  (( $(command grep -c '^plugin link' "$HERDR_STUB/log") == 2 )) || fail "second sync did not relink to refresh the manifest"
}

test_herdr_keeps_user_config_around_block() {
  local zubot="$HOME/r2/zubot" conf
  herdr_stub; conf=$(herdr_conf); mkdir -p "${conf:h}"
  print -r -- "theme = \"mine\"
# >>> dotfiles hubs >>>
# <<< dotfiles hubs <<<
[ui]
x = 1" > "$conf"
  make_herdr_keys "$zubot" "prefix+k"
  hubs_sync --hubs "$zubot" --tool herdr >/dev/null 2>&1
  command grep -q '^theme = "mine"$' "$conf" && command grep -q '^x = 1$' "$conf" || fail "user config lost: $(<"$conf")"
  command grep -q 'prefix+k' "$conf" || fail "keys not written between markers"
}

test_herdr_rejected_keys_restore_config() {
  local zubot="$HOME/r3/zubot" conf err before
  herdr_stub; conf=$(herdr_conf); mkdir -p "${conf:h}"
  print -r -- "theme = \"mine\"
# >>> dotfiles hubs >>>
# <<< dotfiles hubs <<<" > "$conf"
  before=$(<"$conf")
  make_herdr_keys "$zubot" "BAD"
  err=$(hubs_sync --hubs "$zubot" --tool herdr 2>&1 >/dev/null)
  [[ "$(<"$conf")" == "$before" ]] || fail "rejected keys left in config: $(<"$conf")"
  [[ "$err" == *"herdr rejects the hub keys"* ]] || fail "rejection not reported: $err"
  ! command grep -q 'reload-config' "$HERDR_STUB/log" || fail "reloaded a rejected config"
}

test_herdr_later_hub_wins_folder_name() {
  local zubot="$HOME/r4/zubot" azubot="$HOME/r4/azubot" out
  herdr_stub
  make_herdr_plugin "$zubot" tools zz.tools; make_herdr_plugin "$azubot" tools az.tools
  out=$(hubs_sync --hubs "$zubot,$azubot" --tool herdr 2>&1)
  [[ "$out" == *"override herdr plugin 'tools'"* ]] || fail "override not printed: $out"
  command grep -q "^az.tools	" "$HERDR_STUB/plugins" || fail "later hub's plugin not linked"
  ! command grep -q "^zz.tools	" "$HERDR_STUB/plugins" || fail "earlier hub's plugin linked too"
}

test_herdr_unlinks_removed_hub_plugin_only() {
  local zubot="$HOME/r5/zubot" foreign="$HOME/r5/elsewhere/herdr/plugins/mine" err
  herdr_stub
  make_herdr_plugin "$zubot" zz.a; make_herdr_plugin "$zubot" zz.b
  mkdir -p "$foreign"; print -r -- 'id = "my.own"' > "$foreign/herdr-plugin.toml"
  "$HERDR_CLI_COMMAND" plugin link "$foreign"
  hubs_sync --hubs "$zubot" --tool herdr >/dev/null 2>&1
  command mv "$zubot/herdr/plugins/zz.b" "$HOME/r5/zz.b.gone"
  touch "$HERDR_STUB/down"
  err=$(hubs_sync --hubs "$zubot" --tool herdr 2>&1 >/dev/null)
  [[ "$err" == *"could not unlink herdr plugin zz.b"* ]] || fail "server-down unlink not reported: $err"
  command grep -q "^zz.b	" "$HERDR_STUB/plugins" || fail "plugin vanished although unlink failed"
  rm -f "$HERDR_STUB/down"
  hubs_sync --hubs "$zubot" --tool herdr >/dev/null 2>&1
  ! command grep -q "^zz.b	" "$HERDR_STUB/plugins" || fail "removed hub plugin still linked"
  command grep -q "^zz.a	" "$HERDR_STUB/plugins" || fail "remaining hub plugin unlinked"
  command grep -q "^my.own	" "$HERDR_STUB/plugins" || fail "plugin outside the hubs was unlinked"
}

test_herdr_other_tools_and_missing_binary_leave_it_alone() {
  local zubot="$HOME/r6/zubot"
  herdr_stub
  make_herdr_plugin "$zubot" zz.tools; make_herdr_keys "$zubot" "prefix+l"
  hubs_sync --hubs "$zubot" --tool claude >/dev/null 2>&1
  [[ ! -s "$HERDR_STUB/log" ]] || fail "--tool claude called herdr: $(<"$HERDR_STUB/log")"
  export HERDR_CLI_COMMAND="$test_tmp/no-herdr"; rm -rf "$XDG_CONFIG_HOME/herdr"
  hubs_sync --hubs "$zubot" --tool herdr >/dev/null 2>&1
  [[ ! -e "$(herdr_conf)" ]] || fail "wrote herdr config without herdr installed"
}

# --- Herdr app (keys.json) -------------------------------------------------------

app_keys() { print -r -- "$XDG_CONFIG_HOME/herdr-app/keys.json" }
# fresh_app_keys: the app's own keys.json, with one key the person uses.
fresh_app_keys() {
  rm -rf "$XDG_CONFIG_HOME/herdr-app" "$XDG_STATE_HOME/dotfiles/herdr-app-keys."*(N)
  mkdir -p "$XDG_CONFIG_HOME/herdr-app"
  print -r -- '{"global": {"cmd-t": "tab.new", "cmd-alt-u": "app.mine"}, "terminal": {"cmd-c": "terminal.copy"}}' > "$(app_keys)"
}
# make_app_keys <hub> <json>
make_app_keys() { mkdir -p "$1/herdr-app"; print -r -- "$2" > "$1/herdr-app/keys.json" }
# app_key <section> <key>: the binding as compact JSON, or "null".
app_key() { python3 -I -c 'import json,sys; print(json.dumps(json.load(open(sys.argv[1])).get(sys.argv[2], {}).get(sys.argv[3]), separators=(",", ":")))' "$(app_keys)" "$1" "$2" }

test_herdr_app_merges_keys_and_converges() {
  local zubot="$HOME/a1/zubot" out
  fresh_app_keys
  make_app_keys "$zubot" '{"global": {"cmd-alt-c": {"command": "tab.new", "args": {"argv": ["claude"]}}}}'
  out=$(hubs_sync --hubs "$zubot" --tool herdr-app 2>&1)
  [[ "$(app_key global cmd-alt-c)" == '{"command":"tab.new","args":{"argv":["claude"]}}' ]] || fail "key not merged: $(<"$(app_keys)")"
  [[ "$(app_key global cmd-t)" == '"tab.new"' && "$(app_key terminal cmd-c)" == '"terminal.copy"' ]] || fail "existing keys lost"
  [[ "$out" == *"1 linked"* ]] || fail "merge not counted: $out"
  out=$(hubs_sync --hubs "$zubot" --tool herdr-app 2>&1)
  [[ -z "$out" ]] || fail "second sync should be silent: $out"
  # A stale stamp still converges without rewriting.
  rm -f "$XDG_STATE_HOME/dotfiles/herdr-app-keys.stamp"
  out=$(hubs_sync --hubs "$zubot" --tool herdr-app 2>&1)
  [[ -z "$out" ]] || fail "re-merge without stamp should be silent: $out"
}

test_herdr_app_removes_dropped_key_but_not_rebound_one() {
  local zubot="$HOME/a2/zubot"
  fresh_app_keys
  make_app_keys "$zubot" '{"global": {"cmd-alt-c": "agent.next", "cmd-alt-x": "agent.prev"}}'
  hubs_sync --hubs "$zubot" --tool herdr-app >/dev/null 2>&1
  # The person rebinds one by hand; then the hub drops both.
  python3 -I -c 'import json,sys; p=sys.argv[1]; k=json.load(open(p)); k["global"]["cmd-alt-x"]="app.theirs"; json.dump(k, open(p,"w"))' "$(app_keys)"
  make_app_keys "$zubot" '{}'
  hubs_sync --hubs "$zubot" --tool herdr-app >/dev/null 2>&1
  [[ "$(app_key global cmd-alt-c)" == null ]] || fail "dropped hub key still bound"
  [[ "$(app_key global cmd-alt-x)" == '"app.theirs"' ]] || fail "hand rebinding removed"
}

test_herdr_app_skips_key_the_person_uses_and_later_hub_wins() {
  local zubot="$HOME/a3/zubot" azubot="$HOME/a3/azubot" out err
  fresh_app_keys
  make_app_keys "$zubot" '{"global": {"cmd-alt-u": "agent.next", "cmd-alt-c": "agent.next"}}'
  make_app_keys "$azubot" '{"global": {"cmd-alt-c": "agent.prev"}}'
  out=$(hubs_sync --hubs "$zubot,$azubot" --tool herdr-app 2>"$test_tmp/err"); err=$(<"$test_tmp/err")
  [[ "$(app_key global cmd-alt-u)" == '"app.mine"' ]] || fail "replaced the person's own key"
  [[ "$err" == *"cmd-alt-u is already bound"* ]] || fail "conflict not reported: $err"
  [[ "$(app_key global cmd-alt-c)" == '"agent.prev"' ]] || fail "later hub did not win"
  [[ "$out" == *"override herdr-app key 'global/cmd-alt-c'"* ]] || fail "override not printed: $out"
}

test_herdr_app_leaves_missing_or_invalid_file_and_other_tools() {
  local zubot="$HOME/a4/zubot" before err
  rm -rf "$XDG_CONFIG_HOME/herdr-app"; mkdir -p "$XDG_CONFIG_HOME/herdr-app"
  make_app_keys "$zubot" '{"global": {"cmd-alt-c": "agent.next"}}'
  hubs_sync --hubs "$zubot" --tool herdr-app >/dev/null 2>&1
  [[ ! -e "$(app_keys)" ]] || fail "created keys.json before the app did"
  print -r -- '{not json' > "$(app_keys)"; before=$(<"$(app_keys)")
  err=$(hubs_sync --hubs "$zubot" --tool herdr-app 2>&1 >/dev/null)
  [[ "$(<"$(app_keys)")" == "$before" ]] || fail "rewrote an invalid keys.json"
  [[ "$err" == *"not valid JSON"* ]] || fail "invalid file not reported: $err"
  fresh_app_keys; before=$(<"$(app_keys)")
  hubs_sync --hubs "$zubot" --tool herdr >/dev/null 2>&1
  [[ "$(<"$(app_keys)")" == "$before" ]] || fail "--tool herdr touched the app's keys"
  hubs_sync --hubs "$zubot" --dry-run --tool herdr-app >/dev/null 2>&1
  [[ "$(<"$(app_keys)")" == "$before" ]] || fail "--dry-run wrote keys.json"
}

for t in ${(ok)functions[(I)test_*]}; do
  $t || exit 1
done
print "hubs_sync_test: ok"
