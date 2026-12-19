# Codex: what dotfiles owns

| Path | Purpose |
|---|---|
| `config.toml.managed` | Settings that must live inside `~/.codex/config.toml` (status line and friends), spliced in between `# >>> dotfiles managed >>>` markers and re-applied on each launch |

`codex()` in `zsh/functions.zsh` splices the managed block and stages the current repository's
`.claude/skills` for the session. `deploy.sh --only codex` installs Codex and initializes the
block. `CODEX_HOME`, when set, replaces `~/.codex` throughout.
