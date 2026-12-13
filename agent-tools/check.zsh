#!/usr/bin/env zsh
# =============================================================================
# Agent tooling: complete quality gate with content-bound evidence
# =============================================================================
#
# Executed by just agent-check; sourcing only defines the private entrypoint.
#

if [[ -n ${_ZDX_AGENT_CHECK_SOURCED:-} ]]; then
  return 0 2>/dev/null || exit 0
fi
typeset -g +x _ZDX_AGENT_CHECK_ROOT=${${(%):-%x}:A:h:h}

_zdx_agent_check_main() {
  emulate -L zsh
  (( $# == 0 )) || { print -ru2 -- 'Usage: just agent-check'; return 2; }
  builtin source "$_ZDX_AGENT_CHECK_ROOT/agent-tools/hooks/checks.zsh" || return 1
  _zdx_agent_gate "$_ZDX_AGENT_CHECK_ROOT"
}

typeset -g +x _ZDX_AGENT_CHECK_SOURCED=1
if [[ ${ZSH_EVAL_CONTEXT:-} != *:file ]]; then
  _zdx_agent_check_main "$@"
  exit $?
fi
