# Claude Code: what dotfiles owns

| Path | Purpose |
|---|---|
| `hooks/statusline.sh` | Claude Code status line (model, branch, `gh:<profile>`, account); linked into `~/.claude/hooks/` and set as `statusLine` in `~/.claude/settings.json` |

`claude()` in `zsh/functions.zsh` keeps that in step before each launch; `deploy.sh --only claude`
installs Claude Code and initializes the settings. Skills, agents and `CLAUDE.md` come from the
repository a session starts in, not from here.
