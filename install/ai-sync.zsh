#!/usr/bin/env zsh
# Apply one tool's tracked settings without interactive startup files or
# completion setup. Exit 2 when a collision was skipped so the installer can say so.
source "$DOTFILES_INSTALL_ROOT/zsh/functions.zsh"
case "$1" in
  claude) claude_merge_config || exit $?;;
  codex) codex_merge_config || exit $?;;
  grok) grok_merge_config || exit $?;;
  agent-plugins) shift; agent_plugins_sync "$@"; exit $?;;
  *) echo "ai-sync: unknown tool $1" >&2; exit 1;;
esac
(( _AGENTCFG_SKIPPED == 0 )) || exit 2
