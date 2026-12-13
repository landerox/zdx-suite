#!/usr/bin/env bats
# shellcheck disable=SC2016

setup() {
  load test_helper
}

teardown() {
  cleanup_sandbox
}

policy() {
  local tool_name=$1 command_text=$2
  local payload
  payload=$(jq -cn --arg tool "$tool_name" --arg command "$command_text" \
    '{tool_name:$tool,tool_input:{command:$command}}')
  run zsh -f -c '
    emulate -R zsh
    source "$1/agent-tools/hooks/policy.zsh"
    _zdx_agent_policy "$1" "$2" || exit $?
    print -r -- "$REPLY"
  ' _ "$TEST_SUITE_ROOT" "$payload"
}

@test "agent policy: sourcing twice is silent and preserves shell options" {
  run zsh -f -c '
    emulate -R zsh
    setopt NO_NOMATCH
    source "$1/agent-tools/hooks/policy.zsh"
    source "$1/agent-tools/hooks/policy.zsh"
    [[ -o NO_NOMATCH ]]
  ' _ "$TEST_SUITE_ROOT"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "agent policy: read commands and mutation words used as search data do not ask" {
  local command_text
  for command_text in 'git status --short' 'rg "git commit" docs/' \
    'printf "%s\n" "sudo git push"' 'gh pr diff 1' 'gh pr create --help' \
    'git commit --help' 'git add --dry-run .' 'sys-info --json' 'sys-menu sys-health' \
    'dev-menu dev-check-health' 'zdx sys clean-system --dry-run'; do
    policy Bash "$command_text"
    [ "$status" -eq 0 ]
    printf '%s\n' "$output" | jq -e \
      '.hookSpecificOutput | has("permissionDecision") | not' >/dev/null
  done
}

@test "agent policy: Git mutations are recognized through common wrappers and positions" {
  local command_text
  for command_text in 'git add .' 'command git -C /tmp commit -s -S' \
    'command -- git push' 'timeout -k 2s 10s git commit -s -S' \
    'env -i GIT_EDITOR=true git push origin HEAD' \
    'git status && git push' 'git diff; git commit -m example' \
    "zsh -fc 'emulate -R zsh; git push origin HEAD'"; do
    policy Bash "$command_text"
    [ "$status" -eq 0 ]
    printf '%s\n' "$output" | jq -e \
      '.hookSpecificOutput.permissionDecision == "ask"' >/dev/null
  done
}

@test "agent policy: privileged and product mutations ask without running anything" {
  local command_text
  for command_text in 'sudo -v' 'zdx sys update-system --yes' \
    'sys-menu clean-journal' 'dev-clean-all --yes' 'clean-system' \
    'update-omz' 'zdx dev dev-update-actions --yes' \
    'gh api -X DELETE repos/example/repo' \
    'gh api --method=DELETE repos/example/repo' 'gh api repos/example/repo -fkey=value'; do
    policy Bash "$command_text"
    [ "$status" -eq 0 ]
    printf '%s\n' "$output" | jq -e \
      '.hookSpecificOutput.permissionDecision == "ask"' >/dev/null
  done
}

@test "agent policy: structured remote writes ask while structured reads remain passive" {
  policy mcp__github__create_commit ''
  [ "$status" -eq 0 ]
  printf '%s\n' "$output" | jq -e \
    '.hookSpecificOutput.permissionDecision == "ask"' >/dev/null
  policy mcp__codex_apps__github_fetch_pr ''
  [ "$status" -eq 0 ]
  printf '%s\n' "$output" | jq -e \
    '.hookSpecificOutput | has("permissionDecision") | not' >/dev/null
}

@test "agent policy: context maps patch data to suite and normative documents" {
  local payload
  payload=$(jq -cn '{tool_name:"apply_patch",tool_input:{patch:"*** Update File: functions/sys/sys-update.zsh\n*** Update File: test/sys_update_trust.bats"}}')
  run zsh -f -c '
    emulate -R zsh
    source "$1/agent-tools/hooks/policy.zsh"
    _zdx_agent_context "$1" "$2"
    print -r -- "$REPLY"
  ' _ "$TEST_SUITE_ROOT" "$payload"
  [ "$status" -eq 0 ]
  [[ "$output" == *docs/sys-menu.md* ]]
  [[ "$output" == *docs/testing.md* ]]
  [[ "$output" == *docs/headers.md* ]]
}

@test "agent policy: shell syntax in tool data cannot execute during inspection" {
  local marker="$TEST_TEMP_DIR/unexpected"
  policy Bash "printf '%s' '\$(touch $marker)'; git status"
  [ "$status" -eq 0 ]
  [ ! -e "$marker" ]
  printf '%s\n' "$output" | jq -e \
    '.hookSpecificOutput | has("permissionDecision") | not' >/dev/null
}

@test "agent policy: invalid payload is refused without stdout protocol fragments" {
  run zsh -f -c '
    emulate -R zsh
    source "$1/agent-tools/hooks/policy.zsh"
    _zdx_agent_policy "$1" "{}"
  ' _ "$TEST_SUITE_ROOT"
  [ "$status" -eq 2 ]
  [ -z "$output" ]
}
