#!/bin/bash

# Claude Code status line.
#
#   zubot ⎇ feat/x ↑2 ↓1 · skills · gh:personal · Opus 5
#   ctx ▰▰▰▱▱▱▱▱▱▱ 34%  ·  5h ▰▰▰▰▱▱▱▱▱▱ 38% ↻3.1h  ·  wk ▰▰▱▱▱▱▱▱▱▱ 19% ↻4.2d  ·  claude:work
#
# This USED to mirror the Codex CLI status line in ../../codex/config.toml.managed
# item for item, so the two tools read identically. That constraint is now
# deliberately dropped, and the split is the whole design: Codex's status line is
# a fixed list of item ids, so it cannot render a bar, a second line, or a
# different separator -- matching it meant Claude could not either, and a
# percentage alone gives you a number to read rather than a shape to glance at.
# Codex keeps its single flat line; this one takes the two lines it can afford.
# Don't "restore parity" by deleting the bars -- that trade was made on purpose.
#
# Line 1 is where you are, line 2 is how much is left. The split is by kind, not
# by width: nothing on line 1 is a quantity, nothing on line 2 is a place.
#
# Requires: jq

input=$(cat)

model_name="Claude"
pct_int=0

if command -v jq &>/dev/null && [ -n "$input" ]; then
  display_name=$(printf '%s' "$input" | jq -r '.model.display_name // empty' 2>/dev/null)
  # "Opus 5 (1M context)" -> "Opus 5". The qualifier never changes mid-session,
  # so it is ink spent on the one thing that cannot tell you anything new.
  [ -n "$display_name" ] && model_name="${display_name%% (*}"

  used=$(printf '%s' "$input" | jq -r '.context_window.used_percentage // empty' 2>/dev/null)
  if [ -n "$used" ] && [ "$used" != "null" ]; then
    pct_int=$(printf '%.0f' "$used")
  fi

  five_hr=$(printf '%s' "$input" | jq -r '.rate_limits.five_hour.used_percentage // empty' 2>/dev/null)
  five_hr_resets=$(printf '%s' "$input" | jq -r '.rate_limits.five_hour.resets_at // empty' 2>/dev/null)
  seven_day=$(printf '%s' "$input" | jq -r '.rate_limits.seven_day.used_percentage // empty' 2>/dev/null)
  seven_day_resets=$(printf '%s' "$input" | jq -r '.rate_limits.seven_day.resets_at // empty' 2>/dev/null)
fi

# Dracula theme (true color).
#
# Hue carries meaning here, so each one gets exactly one job:
#
#   green / gold / blue   where you are -- dir, repo, branch (following Codex)
#   green..red scale      how heavy things are -- the meters
#   comment (dim)         separators, empty bar cells, reset countdowns
#   bold, no hue          the model
#
# Location hues copy Codex's. Note Codex can spend green and yellow there only
# because its quota renders pink -- it has no green or yellow in its data
# channel, and we do. So the two groups are separated by CHROMA instead: the
# three below are saturated, and pct_color's scale is muted. Same hue, different
# intensity, and the eye groups by intensity first. If a location colour is ever
# dulled to match the data scale, that separation collapses and a green path
# starts reading as "quota healthy" -- which is exactly what the old green
# branch did.
#
# The model stays bold and uncoloured: it was the heaviest ink on the line for
# the item that changes least.
loc_green="\033[38;2;122;214;130m"
loc_gold="\033[38;2;232;197;113m"
loc_blue="\033[38;2;122;162;247m"
comment="\033[38;2;98;114;164m"
bold="\033[1m"
reset="\033[0m"

# Line 1 items are single tokens and pack tight. Line 2 items are three-part
# composites (label, bar, number) that run into each other at one space, so they
# get more air. Two separator widths on one screen is a real cost; it buys the
# meters reading as three units instead of nine loose tokens.
sep=" ${comment}·${reset} "
sep2="  ${comment}·${reset}  "

bar_width=10

# Countdowns render on every quota meter that reports a reset time, at any usage.
# They used to stay hidden until 60% (the orange boundary in pct_color) so that
# the countdown APPEARING was itself the signal -- but that made the number you
# most want when deciding whether to start something big ("how long until this
# window rolls over?") the one you could not see until you were already deep into
# the window. A fixed slot you can read at a glance beats a surprise. Severity is
# still carried by the bar and its colour; the countdown is now plain schedule.
# Colour by percentage CONSUMED, green -> yellow -> orange -> red.
#
# These are muted, not the stock Dracula neons (#50FA7B and friends). A whole
# item in #50FA7B is a wall of the brightest thing on screen, and the resting
# state -- green -- is what you look at ~90% of the time, so it has to recede.
# Ten-cell bars multiply that ink three ways over, so this matters MORE here than
# it did when the line was numbers only. Saturation therefore rises with
# severity: green is nearly grey-green, red stays hot enough to alarm. That
# gradient is doing real work; don't flatten it by "fixing" green to match red.
pct_color() {
  local val=$1
  if   [ "$val" -ge 80 ]; then printf '\033[38;2;224;108;108m'  # red
  elif [ "$val" -ge 60 ]; then printf '\033[38;2;209;160;114m'  # orange
  elif [ "$val" -ge 40 ]; then printf '\033[38;2;196;190;134m'  # yellow
  else                         printf '\033[38;2;126;176;137m'  # green
  fi
}

# Slim bar. Args: used_pct, colour for the filled run.
#
# Filled cells take the item's severity colour, empty cells stay dim. That is the
# one place the "colour the item whole" rule bends, and it has to: an empty run in
# the item colour reads as filled, and the bar stops being a bar. The label and
# the number still take the severity colour, so the item is a band with a dim
# track through it -- not a dim label wrapped around a bright number, which is
# what left the digit an isolated dot with nothing tying it to its label.
#
# Built by concatenation, not `printf | tr ' ' '▰'`: BSD tr is byte-oriented and
# maps the space onto the FIRST BYTE of a multibyte glyph, which is mojibake.
#
# Fill floors, except that any nonzero usage claims at least one cell -- 4%
# flooring to an empty track would render "barely started" and "not started"
# identically, and those are the two states the bar exists to tell apart.
make_bar() {
  local pct_val=$1 color=$2 filled i out=""
  filled=$((pct_val * bar_width / 100))
  [ "$filled" -lt 1 ] && [ "$pct_val" -gt 0 ] && filled=1
  [ "$filled" -gt "$bar_width" ] && filled=$bar_width
  i=0
  while [ "$i" -lt "$bar_width" ]; do
    # Order matters: at 0% these two conditions both hold at i=0, and the dim
    # one has to win or an empty track renders in the item colour and reads full.
    if   [ "$i" -eq "$filled" ]; then out="${out}${comment}"
    elif [ "$i" -eq 0 ];         then out="${color}"
    fi
    if [ "$i" -lt "$filled" ]; then out="${out}▰"; else out="${out}▱"; fi
    i=$((i + 1))
  done
  printf '%s' "${out}${reset}"
}

# Unix timestamp -> "4.2h" / "23m" / "2.3d".
#
# Integer arithmetic rather than bc: one fractional digit is the most this ever
# shows, and computing it by hand is cheaper than a second hard dependency on a
# script that runs on every render.
time_until() {
  local resets_at=$1 now diff
  now=$(date +%s)
  diff=$((resets_at - now))
  [ "$diff" -le 0 ] && { printf 'now'; return; }
  if [ "$diff" -ge 86400 ]; then
    printf '%d.%dd' $((diff / 86400)) $(((diff % 86400) * 10 / 86400))
  elif [ "$diff" -ge 3600 ]; then
    printf '%d.%dh' $((diff / 3600)) $(((diff % 3600) * 10 / 3600))
  else
    printf '%dm' $((diff / 60))
  fi
}

# "<label> <bar> N%" for one meter, plus a dim "↻2.5h" whenever a reset time is
# known. Args: label, used_pct, resets_at (optional).
#
# Everything reads as CONSUMED now, where the quotas used to read "N% left". A
# bar fills as you spend, so "left" would have pointed the bar and its own number
# in opposite directions -- a track four cells full labelled 62%. Codex says
# "left" and cannot be changed, so this is the wording half of the same split.
meter() {
  local label=$1 used_raw=$2 resets=$3
  [ -z "$used_raw" ] || [ "$used_raw" = "null" ] && return 1
  local used_int color countdown=""
  used_int=$(printf '%.0f' "$used_raw")
  color=$(pct_color "$used_int")

  if [ -n "$resets" ] && [ "$resets" != "null" ]; then
    # Tolerate a fractional timestamp, then reject anything that is not a plain
    # integer, so a payload format change surfaces as a missing countdown rather
    # than as an arithmetic error printed into the status line.
    resets=${resets%%.*}
    case "$resets" in
      '' | *[!0-9]*) ;;
      *) countdown=" ${comment}↻$(time_until "$resets")${reset}" ;;
    esac
  fi

  # Single %, not %%: the caller emits this through printf '%b', which expands
  # backslash escapes but does not treat % as a conversion.
  printf '%b' "${color}${label}${reset} $(make_bar "$used_int" "$color") ${color}${used_int}%${reset}${countdown}"
}

# Line 1: where you are.
#
# Inside a repo the path is mostly a repeat: a worktree under
# ~/.herdr/worktrees/<repo>/<branch> spells out the repo and branch that follow
# it. So the path is dropped at the repo root and shown relative to the root in
# a subfolder; the repo name and branch carry the location. Outside a repo the
# full path is still the only thing that says where you are.
dir_path=${PWD/#$HOME/\~}

repo_link=""
git_info=""
if toplevel=$(git rev-parse --show-toplevel 2>/dev/null); then
  # Name the repo after its main checkout, not the worktree folder, so every
  # worktree of zubot reads "zubot". The common dir is <main checkout>/.git.
  common_dir=$(cd "$(git rev-parse --git-common-dir 2>/dev/null)" 2>/dev/null && pwd -P)
  git_dir=$(cd "$(git rev-parse --git-dir 2>/dev/null)" 2>/dev/null && pwd -P)
  repo_name=$(basename "$(dirname "$common_dir")")

  # A linked worktree has its own git dir apart from the shared one. Mark it
  # with a glyph between repo and branch rather than showing where it lives.
  repo_branch_sep=$sep
  [ -n "$common_dir" ] && [ "$git_dir" != "$common_dir" ] && repo_branch_sep=" ${comment}⎇${reset} "

  rel=${PWD#"$(cd "$toplevel" && pwd -P)"}
  [ "$rel" = "$PWD" ] && rel=${PWD#"$toplevel"}
  dir_path=""
  [ -n "$rel" ] && dir_path="${rel#/}"

  branch=$(git branch --show-current 2>/dev/null)
  if [ -n "$branch" ]; then
    dirty=""
    [ -n "$(git status --porcelain 2>/dev/null)" ] && dirty="*"
    git_info="${loc_blue}${branch}${dirty}${reset}"

    # Distance from the local default branch, for knowing what a merge back
    # will carry (ahead) and whether to sync first (behind). Local, not
    # origin's: worktrees merge back into the local main. Hidden on the
    # default branch itself and when both counts are zero.
    default_branch=$(git symbolic-ref --quiet --short refs/remotes/origin/HEAD 2>/dev/null)
    default_branch=${default_branch#origin/}
    [ -z "$default_branch" ] && default_branch=main
    if [ "$branch" != "$default_branch" ] && git rev-parse --verify --quiet "refs/heads/$default_branch" >/dev/null; then
      set -- $(git rev-list --left-right --count "$default_branch...HEAD" 2>/dev/null)
      drift=""
      [ "${2:-0}" -gt 0 ] && drift="↑$2"
      [ "${1:-0}" -gt 0 ] && drift="${drift:+$drift }↓$1"
      [ -n "$drift" ] && git_info="${git_info} ${comment}${drift}${reset}"
    fi
  fi
  remote_url=$(git remote get-url origin 2>/dev/null)
  if [ -n "$remote_url" ]; then
    remote_url=$(echo "$remote_url" | sed 's|git@github.com:|https://github.com/|; s|\.git$||')
    repo_name=$(basename "$remote_url")
    repo_link="\033]8;;${remote_url}\a${loc_gold}${repo_name}${reset}\033]8;;\a"
  elif [ -n "$repo_name" ]; then
    repo_link="${loc_gold}${repo_name}${reset}"
  fi
fi

# GitHub profile, mirroring github_profile_prompt in zsh/github-profile.zsh: the
# profile owning the active gh account, from hosts.yml (running gh would add a
# network round trip to every render). Red, with the git owner appended, when
# this repo's effective git email belongs to another profile -- the commit
# author and the pushing account would disagree. Purple is outside both the
# location hues and the severity scale, so it reads as neither.
profiles_file="${XDG_CONFIG_HOME:-$HOME/.config}/dotfiles/github-profiles"
gh_hosts="${GH_CONFIG_DIR:-${XDG_CONFIG_HOME:-$HOME/.config}/gh}/hosts.yml"
gh_profile=""
if [ -r "$gh_hosts" ]; then
  gh_user=$(awk '/^[^[:space:]]/ { host = ($1 == "github.com:") }
                 host && /^    user: / { print $2; exit }' "$gh_hosts")
  # profile_field <match-column> <value> <output-column>, case-insensitive.
  profile_field() {
    [ -r "$profiles_file" ] || return 0
    awk -v c="$1" -v v="$2" -v o="$3" \
      '$1 !~ /^#/ && NF >= 4 && tolower($c) == tolower(v) { print $o; exit }' "$profiles_file"
  }
  # A repo bound to a profile by its GitHub owner (ghp sync) uses that profile's
  # account whatever gh's active one is, so show the binding instead.
  repo_profiles_file="${XDG_CONFIG_HOME:-$HOME/.config}/dotfiles/github-repo-profiles"
  if [ -n "$remote_url" ] && [ -r "$repo_profiles_file" ]; then
    repo_owner=${remote_url#*github.com/}
    repo_owner=${repo_owner%%/*}
    bound=$(awk -v v="$repo_owner" '$1 !~ /^#/ && NF >= 2 && tolower($1) == tolower(v) { print $2; exit }' "$repo_profiles_file")
    [ -n "$bound" ] && bound_user=$(profile_field 1 "$bound" 2) && [ -n "$bound_user" ] && gh_user=$bound_user
  fi
  if [ -n "$gh_user" ]; then
    profile=$(profile_field 2 "$gh_user" 1)
    profile_email=$(profile_field 2 "$gh_user" 3)
    gh_profile="\033[38;2;189;147;249mgh:${profile:-$gh_user}${reset}"
    if git rev-parse --git-dir &>/dev/null; then
      git_email=$(git config user.email 2>/dev/null)
      lc() { printf '%s' "$1" | tr '[:upper:]' '[:lower:]'; }
      if [ -n "$git_email" ] && [ "$(lc "$git_email")" != "$(lc "$profile_email")" ]; then
        owner=$(profile_field 3 "$git_email" 1)
        gh_profile="\033[38;2;224;108;108mgh:${profile:-$gh_user} git:${owner:-$git_email}${reset}"
      fi
    fi
  fi
fi

# Claude account, because two logins can be live at once (one per config dir) and
# the 5h/wk meters on line 2 belong to whichever this session is using. Claude
# Code records the login in .claude.json under the session's config dir; the
# payload on stdin does not carry it. The email maps to a profile name through the
# same github-profiles file, so the work login reads "claude:work" beside
# "gh:work"; an email with no profile shows as itself. An API key overrides the
# login, so it says so instead.
claude_account=""
if [ -n "$ANTHROPIC_API_KEY" ]; then
  claude_account="api-key"
else
  claude_json="${CLAUDE_CONFIG_DIR:-$HOME}/.claude.json"
  if [ -r "$claude_json" ] && command -v jq &>/dev/null; then
    claude_email=$(jq -r '.oauthAccount.emailAddress // empty' "$claude_json" 2>/dev/null)
    if [ -n "$claude_email" ]; then
      [ -r "$profiles_file" ] && claude_account=$(awk -v v="$claude_email" \
        '$1 !~ /^#/ && NF >= 4 && tolower($3) == tolower(v) { print $1; exit }' "$profiles_file")
      [ -z "$claude_account" ] && claude_account="$claude_email"
    fi
  fi
fi
# Keep the latest rate limits on disk for the Herdr app's usage view (zubot's
# herdr-app/mods/zubot-usage): this payload is the only place Claude Code exposes
# them. One file per account; written via a temp file so a reader never sees half.
if [ -n "$claude_account" ] && command -v jq &>/dev/null; then
  usage_dir="${XDG_CACHE_HOME:-$HOME/.cache}/zubot/usage"
  usage_file="$usage_dir/claude-$(printf '%s' "$claude_account" | tr -c 'A-Za-z0-9._@-' '_').json"
  if mkdir -p "$usage_dir" 2>/dev/null; then
    printf '%s' "$input" | jq -c --arg a "$claude_account" \
      'select(.rate_limits != null) | {account: $a, ts: (now | floor), rate_limits}' \
      > "$usage_file.$$" 2>/dev/null
    if [ -s "$usage_file.$$" ]; then mv -f "$usage_file.$$" "$usage_file"; else rm -f "$usage_file.$$"; fi
  fi
fi

[ -n "$claude_account" ] && claude_account="\033[38;2;189;147;249mclaude:${claude_account}${reset}"

# Repo and branch lead; the subfolder (if any) follows them, since it is only
# meaningful once you know which repo it is in.
line1=""
if [ -n "$repo_link" ]; then
  line1="${repo_link}"
  [ -n "$git_info" ] && line1="${line1}${repo_branch_sep}${git_info}"
  [ -n "$dir_path" ] && line1="${line1}${sep}${loc_green}${dir_path}${reset}"
else
  line1="${loc_green}${dir_path}${reset}"
  [ -n "$git_info" ] && line1="${line1}${sep}${git_info}"
fi
[ -n "$gh_profile" ] && line1="${line1}${sep}${gh_profile}"

# Effort is not repeated here: Claude Code already shows it above the prompt.
line1="${line1}${sep}${bold}${model_name}${reset}"

# Line 2: how much is left. Context first -- it is the one that moves fastest and
# the only one you can actually act on inside a single session.
#
# Labels are clipped to ctx/5h/wk. The bar carries the magnitude now, so the label
# only has to say WHICH meter, and "Context"/"weekly" were paying full width to
# repeat what three characters already identify.
line2=$(meter "ctx" "$pct_int")
if item=$(meter "5h" "$five_hr" "$five_hr_resets"); then
  line2="${line2}${sep2}${item}"
fi
if item=$(meter "wk" "$seven_day" "$seven_day_resets"); then
  line2="${line2}${sep2}${item}"
fi
# The Claude login sits with the meters because they are its quotas.
[ -n "$claude_account" ] && line2="${line2}${sep2}${claude_account}"

printf '%b\n%b\n' "$line1" "$line2"
