# Dotfiles

Interactive macOS setup for Zsh, Vim, tmux, Spacemacs, and AI CLI integrations.
The installer offers each component separately and asks before installing missing
applications or replacing conflicting configuration.

## Fresh Mac

Install Apple's Command Line Tools if Git is not available:

```sh
xcode-select --install
# Finish Apple's installation dialog before continuing.
git clone https://github.com/l0lxl0lw/dotfiles.git ~/dotfiles
~/dotfiles/deploy.sh --dry-run
~/dotfiles/deploy.sh
```

Run as your normal user, not with `sudo`. Homebrew requests its own privileges if
needed. Both Apple Silicon and Intel Homebrew locations are recognized. Homebrew
and upstream applications determine which macOS releases they support; package
installation failures are reported rather than treated as success.

**Keep the clone at `~/dotfiles`.** Runtime hooks and documentation use that path;
the installer rejects other locations instead of producing broken integrations.
Git must be available to clone the repository. Bash, Zsh and curl ship with macOS;
Python and Node are not needed to start the wizard. Linux is not supported by it.

### What the wizard offers

| Component | Installation / configuration |
|---|---|
| `zsh` | Links `.zshrc` (respects `ZDOTDIR`), installs autosuggestions; does not change your login shell |
| `vim` | Links `.vimrc`; uses built-in features, without unused Pathogen downloads |
| `tmux` | Offers tmux; links config and installs TPM, sensible and yank |
| `emacs` | Offers Emacs and Spacemacs; copies a writable starter `.spacemacs`; first launch downloads Spacemacs packages |
| `claude` | Offers Homebrew `claude-code` and jq; initializes status-line settings |
| `codex` | Offers Homebrew `codex`; initializes managed settings; respects `CODEX_HOME` |
| `opencode` | Offers Homebrew `opencode` |
| `orca` | Lets Orca install its hooks and bundled skills for the agents it detects |
| `grok` | Configures an existing Grok CLI, respecting `GROK_HOME`; missing CLI is reported for manual installation because no verified package is registered |
| `private-config` | Optionally clones a user-supplied private Git URL into `~/dotfiles-private` |
| `agent-plugins` | Clones each plugin in `ai/agent-plugins.list` to `~/personal/repos/<name>` and registers it with Claude Code and Codex; see [Agent plugins](#agent-plugins) |

Homebrew is offered only when a missing selected dependency needs it. Existing
executables are reused. Declining a dependency skips the component. Ordinary
setup does not upgrade installed applications.

Setup does not transfer credentials. Launch selected assistants to sign in;
use `gh auth login` for GitHub workflows. Codex memory hooks require native
review/trust through `/hooks` in a fresh session.

## Select, inspect, update

```sh
./deploy.sh --only claude,codex,opencode,orca
./deploy.sh --dry-run              # no downloads, writes, or prompts
./deploy.sh --doctor               # read-only executable/link inventory
git pull --ff-only                 # explicit repository update; resolve local conflicts yourself
./deploy.sh --update --only zsh,tmux,claude,codex
```

`--update` offers upgrades for selected Homebrew-managed applications and
fast-forward pulls for selected plugin repositories. Foreign repositories,
symlinked plugin locations and dirty plugin checkouts are preserved and reported.
Non-Homebrew application installations keep their native update mechanism.
Private repositories and dotfiles itself are not pulled by this command.

Shell startup performs **no downloads, application installation, repository pulls,
or AI synchronization**. It loads tracked `zsh/*.zsh`. Missing autosuggestions and
AWS completion are safe.

## Skills and context live with each project

This repository installs no global skills, agents or instructions. A session gets
the skills and context of the repository it starts in (`.claude/skills`,
`CLAUDE.md`, `AGENTS.md`); each bot keeps its own in its repo under `~/workspace`.
Plugins and Orca's bundled skills are managed by those tools.

The `claude()` and `codex()` shell wrappers only keep tracked settings in step:
the Claude status line (`ai/claude/hooks`, pointed at from `settings.json`) and
the Codex settings block (`ai/codex/config.toml.managed`). `codex()` also exposes
the current repository's `.claude/skills` to Codex for that session. Both also
re-register missing [agent plugins](#agent-plugins). Grok keeps
its own sync and SessionStart hook. Synchronization preserves foreign files; use
the installer to review collisions.

Declining an AI component disables its automatic catalog sync using a small marker
under `${XDG_STATE_HOME:-$HOME/.local/state}/dotfiles/disabled-sync/`. A successful
`--only TOOL` setup reenables it. Components excluded by `--only` are unchanged.
Existing linked resources remain installed; skipping is not an uninstall.

## Agent plugins

External Claude Code and Codex plugins are listed in
[ai/agent-plugins.list](ai/agent-plugins.list), one per line: a name, the Git
URL, the `plugin@marketplace` id, the agents (`claude`, `codex` or both) and an
optional ref. Each one lives in its own clone at `~/personal/repos/<name>`, which
both agents register as a local marketplace, so the clone has to stay there.
Adding a plugin is one line; run `./deploy.sh --only agent-plugins` afterwards.

`./deploy.sh --only agent-plugins` clones missing plugins, checks out a pinned
ref (a tag, branch or full commit SHA, left detached), and registers each plugin
with every listed agent that is installed (CLI on `PATH` and its config directory
present), asking before it changes `~/.claude/settings.json` or
`$CODEX_HOME/config.toml`. A rerun with everything registered changes nothing.
`--update` pulls unpinned clones and re-fetches pinned refs.

The `claude` and `codex` wrappers check on every launch, by reading those two
files, that each listed plugin is still registered. One that went missing, after
a wiped `~/.claude` or `~/.codex`, is registered again with one line of output;
a plugin with no clone yet produces one hint line pointing at `deploy.sh`. The
check never stops the launch. A plugin you disabled in the agent stays disabled.
Declining the `agent-plugins` component turns the launch check off.

Both agents copy a plugin into their own cache when it is installed, at whatever
commit the clone has checked out. Moving the clone to a new ref or pulling it
does not update an installed plugin; reinstall it in each agent. Codex will not run
a plugin's hooks until they are reviewed; approve them through `/hooks` in a
fresh session, and again when a plugin's hooks change.

## GitHub profiles

`ghp <profile>` switches the active `gh` account, the global git author and git's
HTTPS credentials (routed through `gh`) together; `ghp` shows the active profile and
`ghp list` the configured ones. Profiles are machine-local, outside the repo, in
`~/.config/dotfiles/github-profiles` — see [zsh/github-profile.zsh](zsh/github-profile.zsh)
for the format. Log in each account once with `gh auth login`. The shell prompt and
the Claude status line show `gh:<profile>`, in red with the owning profile when the
current repo's git email belongs to a different one.

## Conflicts and backups

Already-correct links are left alone. Before a conflicting file, directory or
symlink changes, choose:

- **Back up first** (Enter): preserve the original, then apply the change.
- **Skip**: leave that target unchanged; the summary reports action needed.
- **No backup**: explicitly authorize replacement without saving the original.
- **Cancel**: stop the wizard.

Backups preserve symlinks, including dangling links, without copying their targets.
They live in `${XDG_STATE_HOME:-$HOME/.local/state}/dotfiles/backups/<ID>/` with a
`manifest.tsv` mapping originals to destinations. Each backup directory is private
to the user; names are unique and previous backups are never reused. A run may
produce multiple IDs as components and individual AI resources are processed.

```sh
./deploy.sh --restore BACKUP_ID
```

Restore asks per item and backs up the current destination first, so later edits
are preserved. It restores recorded configuration only; it does not uninstall
packages, delete newly created files, or undo external installer effects. The
installer is resumable rather than an all-or-nothing transaction. Stop concurrent
configuration editing while deploying/restoring.

Settings JSON/TOML is merged using each tool's existing adapter. Invalid Codex
candidates are rejected by its CLI parser; an existing unrelated `[tui]` table
may require manual reconciliation. Settings symlinks and symlinked parent
directories require manual reconciliation rather than writes through them.


All mutating setup is interactive; there is no blanket `--yes` switch. EOF does
not authorize replacement. Failed components produce a nonzero final status;
declined components and unresolved collisions appear as “skipped / action needed”.
Review the summary, fix a failed component, and rerun with `--only`.

## Layout and adding integrations

| Path | Purpose |
|---|---|
| `install/` | Wizard helpers and auto-discovered component modules; [extension contract](install/README.md) |
| `zsh/` | Shell startup, functions, aliases and optional completions |
| `vim/`, `tmux/`, `emacs/` | Editor/multiplexer settings |
| `ai/claude/hooks/`, `ai/codex/config.toml.managed` | Status line and the Codex settings block the wrappers apply |
| `ai/agent-plugins.list` | External agent plugins the `agent-plugins` component and the launch wrappers keep registered |
| `ai/grok/` | Grok resources (Grok support is slated for removal) |

To add an application, add `install/modules/<name>.sh` implementing
`install_component`, store its configuration beside the other tools, and use the
shared dependency/link/backup helpers. The wizard discovers the module without
dispatcher edits. Keep authentication and machine-specific data out of Git.

The `private-config` component clones an optional private repository to
`~/dotfiles-private`; nothing loads it automatically.

## Verification

```sh
PYTHONDONTWRITEBYTECODE=1 python3 -m unittest discover -s tests -p '*test.py' -v
zsh zsh/tests/codex_repo_skills_test.zsh
zsh zsh/tests/wrappers_test.zsh
zsh zsh/tests/agent_plugins_test.zsh
```

Installer tests use temporary homes, paths containing spaces and stubbed package
installers. They cover fresh setup, reruns, backups/restoration, missing tools,
failures, skipped collisions, startup without optional tools and memory client
selection. Real Homebrew installations, upstream authentication and clean Intel/
Apple Silicon acceptance still need testing on those machines.
