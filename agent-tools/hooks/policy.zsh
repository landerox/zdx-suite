#!/usr/bin/env zsh
# =============================================================================
# Agent Policy: document routing and native permission-review hints
# =============================================================================
#
# Loaded by the development hook dispatcher before tool-use events.
# Safe to re-source; defines functions only and never executes tool input.
# This lexical backstop does not inspect scripts, aliases, or remote behavior.
# Client permissions and sandboxing remain the execution boundary.
#

if [[ -n "${_ZDX_AGENT_POLICY_SOURCED:-}" ]] \
  && (( ${+functions[_zdx_agent_policy]} )); then
  typeset -g +x _ZDX_AGENT_POLICY_SOURCED
  return 0 2>/dev/null || exit 0
fi

# REPLY: relevant repository documents, selected from tool input as plain data.
_zdx_agent_context() {
  emulate -L zsh
  local repo_root="$1" payload="$2" input_text suite_name
  local -a documents=(AGENTS.md docs/development.md)
  input_text=$(print -r -- "$payload" | command jq -er '
    (.tool_input // .arguments // {}) | if type == "object" then
      [.. | strings] | join("\n") else tostring end') || return 2
  for suite_name in sys dev; do
    if [[ "$input_text" == *"functions/${suite_name}"* \
      || "$input_text" == *"_${suite_name}-menu"* \
      || "$input_text" == *"${suite_name}-menu"* \
      || "$input_text" == *"test/${suite_name}"* ]]; then
      documents+=("docs/${suite_name}-menu.md" docs/suites.md)
    fi
  done
  [[ "$input_text" == *test/* || "$input_text" == *bats* ]] \
    && documents+=(docs/testing.md)
  [[ "$input_text" == *menu* || "$input_text" == *fzf* ]] \
    && documents+=(docs/menu-spec.md docs/output-spec.md)
  [[ "$input_text" == *functions* || "$input_text" == *.zsh* ]] \
    && documents+=(docs/headers.md docs/output-spec.md)
  [[ "$input_text" == *install* ]] && documents+=(docs/installation.md)
  [[ "$input_text" == *agent-tools* ]] && documents+=(docs/agent-tools.md)
  [[ "$input_text" == *sudo* || "$input_text" == *security* \
    || "$input_text" == *.github/* ]] && documents+=(docs/security-assessment.md)
  local -a existing=()
  for input_text in "${(@u)documents}"; do
    [[ -f "$repo_root/$input_text" ]] && existing+=("$input_text")
  done
  REPLY="Repository contracts for this tool: ${(j:, :)existing}. Read the applicable sections before changing behavior; docs/ remains the source of truth."
  return 0
}

# True when one direct product command needs explicit mutation review.
# Risk metadata comes from the frozen fixtures rather than a second inventory.
_zdx_agent_product_mutates() {
  emulate -L zsh
  local repo_root="$1" command_name="$2" row fixture risk
  shift 2
  local -a command_args=("$@") columns=()
  (( ${command_args[(Ie)--help]} || ${command_args[(Ie)-h]} \
    || ${command_args[(Ie)--dry-run]} )) && return 1
  for fixture in "$repo_root"/test/fixtures/*-public-commands.tsv(N); do
    while IFS= read -r row; do
      [[ -z "$row" || "$row" == \#* ]] && continue
      columns=("${(@ps:\t:)row}")
      [[ "${columns[1]:-}" == "$command_name" ]] || continue
      risk="${columns[3]:-}"
      [[ "$risk" == mutating || "$risk" == destructive || "$risk" == privileged \
        || "$risk" == remote-code ]] && return 0
      return 1
    done < "$fixture"
  done
  return 1
}

# REPLY: reason for review, or empty for an unrecognized/passive invocation.
# This intentionally parses command positions, not arbitrary matching words.
_zdx_agent_command_review() {
  emulate -L zsh
  local repo_root="$1" command_text="$2" depth="${3:-0}" word program argument
  local -a words=() segment=()
  REPLY=''
  (( depth < 5 )) || return 0
  words=("${(@z)command_text}")
  words+=(';')
  for word in "${words[@]}"; do
    case "$word" in
      ';'|'&&'|'||'|'|'|'&'|$'\n')
        (( ${#segment} )) || continue
        _zdx_agent_segment_review "$repo_root" "$depth" "${segment[@]}"
        [[ -n "$REPLY" ]] && return 0
        segment=()
        ;;
      *) segment+=("${(Q)word}") ;;
    esac
  done
  return 0
}

_zdx_agent_segment_review() {
  emulate -L zsh
  local repo_root="$1" depth="$2" program argument
  shift 2
  local -a args=("$@")
  REPLY=''
  while (( ${#args} )); do
    program="${args[1]:t}"
    args[1]=()
    case "$program" in
      *=*|command|builtin|exec|nohup|then|do|else|'!'|'{'|'('|--)
        continue
        ;;
      env)
        while (( ${#args} )); do
          case "${args[1]}" in
            -u|--unset|-C|--chdir) args[1,2]=() ;;
            -*|*=*) args[1]=() ;;
            *) break ;;
          esac
        done
        continue
        ;;
      timeout|gtimeout)
        while (( ${#args} )); do
          case "${args[1]}" in
            -k|--kill-after|-s|--signal) args[1,2]=() ;;
            -*) args[1]=() ;;
            *) args[1]=(); break ;;
          esac
        done
        continue
        ;;
      sudo|doas)
        [[ "${args[1]:-}" == --help || "${args[1]:-}" == -h ]] && return 0
        REPLY='This tool requests elevated privileges. Review its exact target, least-privilege plan, and current user authorization.'
        return 0
        ;;
      sh|bash|zsh|dash|ksh)
        while (( ${#args} )); do
          argument="${args[1]}"
          args[1]=()
          if [[ "$argument" == -*c* && ${#args} -gt 0 ]]; then
            _zdx_agent_command_review "$repo_root" "${args[1]}" "$(( depth + 1 ))"
            return 0
          fi
          [[ "$argument" == -* ]] || break
        done
        return 0
        ;;
      git)
        while (( ${#args} )); do
          case "${args[1]}" in
            -C|-c|--git-dir|--work-tree|--namespace|--config-env) args[1,2]=() ;;
            --help|--version) return 0 ;;
            -*) args[1]=() ;;
            *) break ;;
          esac
        done
        (( ${args[(Ie)--help]} || ${args[(Ie)-h]} || ${args[(Ie)--dry-run]} )) && return 0
        case "${args[1]:-}" in
          add|commit|push)
            REPLY='AGENTS.md requires an explicit user request before git add, commit, or push. Confirm that request through the native permission review; preserve signing and DCO requirements.'
            ;;
          reset|clean|rebase|restore|checkout|switch|merge)
            REPLY='This Git operation can change working-tree or history state. Review the exact target and current user authorization.'
            ;;
        esac
        return 0
        ;;
      gh)
        (( ${args[(Ie)--help]} || ${args[(Ie)-h]} )) && return 0
        if [[ "${args[1]:-}" == api ]]; then
          for argument in "${args[@]}"; do
            case "$argument" in
              POST|PUT|PATCH|DELETE|-XPOST|-XPUT|-XPATCH|-XDELETE|\
              --method=POST|--method=PUT|--method=PATCH|--method=DELETE|\
              -f*|-F*|--field*|--raw-field*|--input*)
                REPLY='This GitHub API call can write remote state. Review the exact endpoint and current user authorization.'
                return 0
                ;;
            esac
          done
        elif [[ "${args[1]:-}" == pr || "${args[1]:-}" == release \
          || "${args[1]:-}" == repo || "${args[1]:-}" == issue ]]; then
          case "${args[2]:-}" in
            create|merge|edit|delete|close|reopen|comment|upload)
              REPLY='This GitHub command can write remote state. Review its target and current user authorization; PR descriptions belong in .tmp/*.txt.'
              ;;
          esac
        fi
        return 0
        ;;
      zdx)
        [[ "${args[1]:-}" == (sys|dev) ]] && args[1]=()
        (( ${#args} )) || return 0
        program="${args[1]}"
        args[1]=()
        ;;
      *-menu)
        (( ${#args} )) || return 0
        program="${args[1]}"
        args[1]=()
        ;;
    esac
    if _zdx_agent_product_mutates "$repo_root" "$program" "${args[@]}"; then
      REPLY='This ZDX workflow can mutate state. Review its exact plan and current user authorization; --yes only bypasses the documented prompt.'
    fi
    return 0
  done
  return 0
}

# REPLY: compact PreToolUse response; callers print it as protocol data.
_zdx_agent_policy() {
  emulate -L zsh
  local repo_root="$1" payload="$2" tool_name command_text context reason=''
  tool_name=$(print -r -- "$payload" | command jq -er '.tool_name // .tool // ""') || return 2
  [[ -n "$tool_name" ]] || return 2
  _zdx_agent_context "$repo_root" "$payload" || return $?
  context="$REPLY"
  command_text=$(print -r -- "$payload" | command jq -r '
    (.tool_input // .arguments // {}) | if type == "object" then
      (.command // .cmd // "") | if type == "string" then . else "" end
    else "" end') || return 2
  if [[ -n "$command_text" ]]; then
    _zdx_agent_command_review "$repo_root" "$command_text" || return $?
    reason="$REPLY"
  fi
  case "$tool_name" in
    mcp__*__*create_commit*|mcp__*__*push_files*|mcp__*__*create_branch*|\
    mcp__*__*create_pull_request*|mcp__*__*merge_pull_request*|\
    mcp__*__*create_release*|mcp__*__*delete_file*|mcp__*__*update_file*|\
    mcp__*__*create_file*|mcp__*__*add_comment*|mcp__*__*add_review*)
      reason='This structured tool can write remote repository state. Confirm the exact target and current user authorization; local Git hooks do not cover remote API writes.'
      ;;
  esac
  REPLY=$(command jq -cn --arg context "$context" --arg reason "$reason" '
    {hookSpecificOutput: ({hookEventName:"PreToolUse",additionalContext:$context}
      + if $reason == "" then {} else
        {permissionDecision:"ask",permissionDecisionReason:$reason} end)}') || return 1
  return 0
}

typeset -g _ZDX_AGENT_POLICY_SOURCED=1
typeset -g +x _ZDX_AGENT_POLICY_SOURCED
