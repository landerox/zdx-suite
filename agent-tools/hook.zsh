#!/usr/bin/env zsh
# =============================================================================
# Agent tooling: scoped lifecycle adapter for Codex and Claude Code
# =============================================================================
#
# Executed by a configured client; sourcing only defines private functions.
# Never loads the ZDX runtime, user configuration, overrides, or plugins.
#

if [[ -n ${_ZDX_AGENT_HOOK_SOURCED:-} ]] \
  && (( ${+functions[_zdx_agent_hook_main]} )); then
  typeset -g +x _ZDX_AGENT_HOOK_SOURCED
  return 0 2>/dev/null || exit 0
fi

typeset -g _ZDX_AGENT_HOOK_ROOT=${${(%):-%x}:A:h:h}

_zdx_agent_hook_write() {
  emulate -L zsh
  local target=$1 value=$2 scratch
  _zdx_agent_state_dir "$_ZDX_AGENT_HOOK_ROOT" || return 1
  [[ ${target:h} == $REPLY && ! -L $target ]] || return 1
  if [[ -e $target ]]; then
    _zdx_agent_state_file_safe "$target" || return 1
  fi
  scratch=$(mktemp "$REPLY/write.XXXXXXXX") || return 1
  {
    _zdx_agent_state_file_safe "$scratch" || return 1
    chmod -- 600 "$scratch" || return 1
    print -r -- "$value" > "$scratch" || return 1
    command mv -f -- "$scratch" "$target"
  } always {
    [[ ! -f $scratch ]] || command rm -f -- "$scratch"
  }
}

_zdx_agent_hook_prune() {
  emulate -L zsh
  local state_dir=$1 file
  local -a snapshots=("$state_dir"/before-*(N.om))
  # Only transient correlation digests are bounded here; evidence is retained.
  while (( ${#snapshots} >= 256 )); do
    file=${snapshots[-1]}
    _zdx_agent_state_file_safe "$file" || return 1
    command rm -f -- "$file" || return 1
    snapshots[-1]=()
  done
}

_zdx_agent_hook_main() {
  emulate -L zsh
  setopt local_options pipe_fail
  local client=${1:-} payload event cwd tool token before after state_file
  local LC_ALL=C session="" pending=pending
  [[ $client == codex || $client == claude ]] || return 2
  (( $+commands[jq] && $+commands[git] )) || return 2
  payload=$(head -c 1048577) || return 2
  (( ${#payload} <= 1048576 )) || return 2
  print -r -- "$payload" | jq -es 'length == 1 and (.[0] | type == "object" and (.cwd | type == "string"))' \
    >/dev/null || return 2
  cwd=$(print -r -- "$payload" | jq -r .cwd) || return 2
  [[ $cwd == /* ]] || return 2
  cwd=${cwd:A}
  if [[ $cwd != $_ZDX_AGENT_HOOK_ROOT && $cwd != $_ZDX_AGENT_HOOK_ROOT/* ]]; then
    print -r -- '{}'
    return 0
  fi
  builtin source "$_ZDX_AGENT_HOOK_ROOT/agent-tools/hooks/checks.zsh" || return 2
  builtin source "$_ZDX_AGENT_HOOK_ROOT/agent-tools/hooks/policy.zsh" || return 2
  event=$(print -r -- "$payload" | jq -r '.hook_event_name // ""')
  tool=$(print -r -- "$payload" | jq -r '.tool_name // ""')
  if [[ $event == (PreToolUse|PostToolUse|Stop) ]]; then
    session=$(print -r -- "$payload" | jq -er '.session_id | select(type == "string" and length > 0 and length < 512)') || session=''
    if [[ -n $session ]]; then
      session=$(printf '%s\0%s' "$client" "$session" | _zdx_agent_git "$_ZDX_AGENT_HOOK_ROOT" hash-object --stdin) || return 2
      pending=pending-$session
    fi
  fi
  case $event in
    SessionStart)
      jq -cn --arg text 'ZDX repository: use the scoped skills and docs/ contracts. After edits, run just agent-check to execute just check and record current validation evidence. Hooks never authorize Git writes or host mutations.' \
        '{hookSpecificOutput:{hookEventName:"SessionStart",additionalContext:$text}}'
      ;;
    PreToolUse|PostToolUse)
      # Correlate concurrent calls by a digest, never persist their input or ID.
      token=$(print -r -- "$payload" | jq -er '.tool_use_id | select(type == "string" and length > 0 and length < 512)') || token=''
      # Typed inspections cannot edit the tree. A shell or opaque MCP call
      # still needs a before/after check, even when its name looks read-only.
      case $tool in
        Read|Glob|Grep|mcp__codex_tui__list_threads|mcp__codex_tui__read_thread)
          if [[ $event == PostToolUse ]]; then
            print -r -- '{}'
            return 0
          fi
          token='' ;;
      esac
      if [[ -n $token ]]; then
        token=$(printf '%s\0%s' "$pending" "$token" | _zdx_agent_git "$_ZDX_AGENT_HOOK_ROOT" hash-object --stdin) || return 2
        _zdx_agent_state_dir "$_ZDX_AGENT_HOOK_ROOT" || return 2
        state_file=$REPLY/before-$token
      fi
      if [[ $event == PreToolUse ]]; then
        if [[ -n $token ]]; then
          # Only a new snapshot needs room. A completing call reads its own.
          _zdx_agent_hook_prune "${state_file:h}" || return 2
          _zdx_agent_fingerprint "$_ZDX_AGENT_HOOK_ROOT" || return 2
          _zdx_agent_hook_write "$state_file" "$REPLY" || return 2
        fi
        _zdx_agent_policy "$_ZDX_AGENT_HOOK_ROOT" "$payload" || return 2
        if [[ $client == codex ]]; then
          # Codex supports allow/deny, but not Claude's native ask decision.
          # Keep authorization with its existing permissions rather than deny
          # a user-authorized action or manufacture an authorization grant.
          print -r -- "$REPLY" | jq -c '
            if .hookSpecificOutput.permissionDecision == "ask" then
              .hookSpecificOutput.additionalContext +=
                (" Authorization review: " + .hookSpecificOutput.permissionDecisionReason) |
              del(.hookSpecificOutput.permissionDecision,
                  .hookSpecificOutput.permissionDecisionReason)
            else . end'
        else
          print -r -- "${REPLY:-\{\}}"
        fi
        return 0
      fi
      _zdx_agent_fingerprint "$_ZDX_AGENT_HOOK_ROOT" || return 2
      after=$REPLY
      if [[ -n $token && -f $state_file ]]; then
        _zdx_agent_state_file_safe "$state_file" || return 2
        before=$(<"$state_file")
        command rm -f -- "$state_file" || return 2
      else
        # A call without a usable ID has no snapshot, and later calls can evict
        # one, so its absence proves nothing.
        before=unknown
      fi
      if [[ $before != $after ]]; then
        _zdx_agent_state_dir "$_ZDX_AGENT_HOOK_ROOT" || return 2
        _zdx_agent_hook_write "$REPLY/$pending" "$after" || return 2
        if ! _zdx_agent_quick_check "$_ZDX_AGENT_HOOK_ROOT" >&2; then
          jq -cn '{hookSpecificOutput:{hookEventName:"PostToolUse",additionalContext:"ZDX focused checks failed. Inspect stderr and fix the affected files before running just agent-check."}}'
          return 0
        fi
      fi
      print -r -- '{}'
      ;;
    Stop)
      # A single continuation avoids trapping read-only or externally blocked work.
      if [[ $(print -r -- "$payload" | jq -r '.stop_hook_active // false') == true ]]; then
        print -r -- '{}'
        return 0
      fi
      _zdx_agent_state_dir "$_ZDX_AGENT_HOOK_ROOT" || return 2
      if [[ -f $REPLY/$pending ]] && ! _zdx_agent_gate_current "$_ZDX_AGENT_HOOK_ROOT"; then
        jq -cn '{decision:"block",reason:"ZDX files changed without current successful validation. Run just agent-check; it runs the required just check and records the content fingerprint. If an external prerequisite blocks validation, report that limitation without claiming the checks passed."}'
      else
        print -r -- '{}'
      fi
      ;;
    *) print -r -- '{}' ;;
  esac
}

typeset -g _ZDX_AGENT_HOOK_SOURCED=1
typeset -g +x _ZDX_AGENT_HOOK_SOURCED _ZDX_AGENT_HOOK_ROOT
if [[ ${ZSH_EVAL_CONTEXT:-} != *:file ]]; then
  _zdx_agent_hook_main "$@"
  exit $?
fi
