#!/usr/bin/env bats
# shellcheck disable=SC2016
#
# Exercise client registration and the lifecycle adapter only in private copies.

setup() {
  load test_helper
  export AGENT_ROOT="$TEST_TEMP_DIR/repo"
  export AGENT_CALLS="$TEST_TEMP_DIR/agent-calls"
  export AGENT_PAYLOAD="$TEST_TEMP_DIR/hook-input.json"
  export AGENT_RESPONSE="$TEST_TEMP_DIR/hook-output.json"
  export AGENT_DIAGNOSTIC="$TEST_TEMP_DIR/hook-stderr"
  mkdir -m 700 "$AGENT_ROOT"
  cp -R "$TEST_SUITE_ROOT/agent-tools" "$AGENT_ROOT/agent-tools"
  git -C "$AGENT_ROOT" init -q
  printf '.tmp/\n.claude/\n' > "$AGENT_ROOT/.gitignore"
  printf 'print -r -- original\n' > "$AGENT_ROOT/example.zsh"
  git -C "$AGENT_ROOT" add -- .gitignore example.zsh agent-tools
  git -C "$AGENT_ROOT" -c user.name=Test -c user.email=test@example.invalid commit -qm base
  : > "$AGENT_CALLS"
  cat > "$TEST_MOCK_BIN/just" <<SH
#!$BASH
printf '%s\\n' "\$*" >> "\$AGENT_CALLS"
exit "\${AGENT_JUST_STATUS:-0}"
SH
  chmod +x "$TEST_MOCK_BIN/just"
}

teardown() {
  cleanup_sandbox
}

agent_payload() {
  local event=$1 tool=${2:-Write} token=${3:-} active=${4:-false}
  jq -cn --arg cwd "$AGENT_ROOT" --arg event "$event" --arg tool "$tool" \
    --arg session "${AGENT_SESSION:-}" --arg token "$token" --arg file "$AGENT_ROOT/example.zsh" --argjson active "$active" \
    '{cwd:$cwd,session_id:$session,hook_event_name:$event,tool_name:$tool,tool_use_id:$token,
      stop_hook_active:$active,tool_input:{file_path:$file}}' > "$AGENT_PAYLOAD"
}

agent_hook() {
  zsh -f "$AGENT_ROOT/agent-tools/hook.zsh" "${1:-codex}" \
    < "$AGENT_PAYLOAD" > "$AGENT_RESPONSE" 2> "$AGENT_DIAGNOSTIC"
}

agent_concurrent_jq() {
  export AGENT_REAL_JQ
  AGENT_REAL_JQ=$(command -v jq)
  export AGENT_CONCURRENT_TARGET="$HOME/.codex/hooks.json"
  export AGENT_CONCURRENT_MARKER="$TEST_TEMP_DIR/concurrent-jq-ran"
  printf '#!%s\n' "$BASH" > "$TEST_MOCK_BIN/jq"
  cat >> "$TEST_MOCK_BIN/jq" <<'SH'
for argument in "$@"; do
  if [[ "$argument" == *'reduce ["SessionStart"'* && ! -e "$AGENT_CONCURRENT_MARKER" ]]; then
    printf '{"concurrent":true}\n' > "$AGENT_CONCURRENT_TARGET"
    : > "$AGENT_CONCURRENT_MARKER"
    break
  fi
done
exec "$AGENT_REAL_JQ" "$@"
SH
  chmod +x "$TEST_MOCK_BIN/jq"
}

@test "agent tools: sourcing entrypoints twice is silent and creates no setup state" {
  run zsh -f -c '
    emulate -R zsh
    for script in hook install check; do
      source "$AGENT_ROOT/agent-tools/$script.zsh" || exit 1
      source "$AGENT_ROOT/agent-tools/$script.zsh" || exit 1
    done
    [[ ! -e "$AGENT_ROOT/.tmp" && ! -e "$AGENT_ROOT/.claude" && ! -e "$HOME/.codex" ]]
  '
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  [ ! -s "$AGENT_CALLS" ]
}

@test "agent tools: inherited load guards skip neither an entrypoint nor its helpers" {
  export _ZDX_AGENT_CHECK_SOURCED=1 _ZDX_AGENT_HOOK_SOURCED=1 _ZDX_AGENT_INSTALL_SOURCED=1
  export _ZDX_AGENT_CHECKS_SOURCED=1 _ZDX_AGENT_POLICY_SOURCED=1
  run -2 zsh -f "$AGENT_ROOT/agent-tools/check.zsh" extra
  run -0 zsh -f "$AGENT_ROOT/agent-tools/check.zsh"
  [ "$(cat "$AGENT_CALLS")" = check ]
  [ -f "$AGENT_ROOT/.tmp/agent-tools/gate.json" ]
  run -0 zsh -f "$AGENT_ROOT/agent-tools/install.zsh" --dry-run
  [[ "$output" == *"link the five repository skills"* ]]
  agent_payload PreToolUse Write
  run -0 agent_hook claude
  run -0 jq -e '.hookSpecificOutput.hookEventName == "PreToolUse"' "$AGENT_RESPONSE"
}

@test "agent tools: loading under ALL_EXPORT exports no guard or repository root" {
  run -0 zsh -f -c '
    emulate -R zsh
    setopt all_export
    scripts=(hook install check hooks/checks hooks/policy)
    for pass in first second; do
      for script in $scripts; do
        source "$AGENT_ROOT/agent-tools/$script.zsh" || exit 1
      done
      for name in ${(ok)parameters[(I)_ZDX_AGENT_*]}; do
        [[ "${parameters[$name]}" == *export* ]] && print -r -- "$pass: $name"
      done
      # A guard exported by hand is reset by the next load.
      export ${(k)parameters[(I)_ZDX_AGENT_*_SOURCED]}
    done
    exit 0
  '
  [ -z "$output" ]
}

@test "agent tools: every section a skill names exists in a document it links" {
  local skill document section headings="$TEST_TEMP_DIR/headings" checked=0
  for skill in "$AGENT_ROOT"/agent-tools/skills/*/SKILL.md; do
    : > "$headings"
    while IFS= read -r document; do
      document="$TEST_SUITE_ROOT/${document#*../../../}"
      [ -f "$document" ]
      sed -n 's/^##* //p' "$document" >> "$headings"
    done < <(grep -oE '\]\([^)#]+\.md' "$skill")
    while IFS= read -r section; do
      grep -Fxq -- "$section" "$headings" || {
        printf '%s names a missing section: %s\n' "${skill#"$AGENT_ROOT/"}" "$section"
        return 1
      }
      checked=$((checked + 1))
    done < <(tr '\n' ' ' < "$skill" | grep -oE '[*][*][^*]+[*][*]' | sed 's/[*]//g; s/  */ /g')
  done
  [ "$checked" -gt 0 ]
}

@test "agent tools: installer dry run previews without publishing directories or files" {
  run zsh -f "$AGENT_ROOT/agent-tools/install.zsh" --dry-run
  [ "$status" -eq 0 ]
  [[ "$output" == *"link the five repository skills"* ]]
  [ ! -e "$HOME/.codex" ]
  [ ! -e "$AGENT_ROOT/.claude" ]
  [ ! -e "$AGENT_ROOT/.tmp" ]
}

@test "agent tools: setup preserves existing hooks and permissions and repeats idempotently" {
  mkdir -m 700 "$HOME/.codex" "$AGENT_ROOT/.claude"
  printf '{"hooks":{"SessionStart":[{"hooks":[{"type":"command","command":"preserve-me"}]}]}}\n' \
    > "$HOME/.codex/hooks.json"
  printf '{"permissions":{"allow":["Read"]},"hooks":{"Stop":[{"hooks":[{"type":"command","command":"preserve-stop"}]}]}}\n' \
    > "$AGENT_ROOT/.claude/settings.local.json"
  run zsh -f "$AGENT_ROOT/agent-tools/install.zsh" --yes
  [ "$status" -eq 0 ]
  run jq -e '.permissions.allow == ["Read"] and
    any(.hooks.Stop[].hooks[]; .command == "preserve-stop")' \
    "$AGENT_ROOT/.claude/settings.local.json"
  [ "$status" -eq 0 ]
  run jq -e 'any(.hooks.SessionStart[].hooks[]; .command == "preserve-me") and
    (.hooks.PreToolUse | length) == 1 and (.hooks.PostToolUse | length) == 1' \
    "$HOME/.codex/hooks.json"
  [ "$status" -eq 0 ]
  local before_codex before_claude skill
  before_codex=$(sha256_file "$HOME/.codex/hooks.json")
  before_claude=$(sha256_file "$AGENT_ROOT/.claude/settings.local.json")
  for skill in "$AGENT_ROOT"/agent-tools/skills/*; do
    [ -L "$HOME/.codex/skills/${skill##*/}" ]
    [ -L "$AGENT_ROOT/.claude/skills/${skill##*/}" ]
  done
  [ "$(file_mode "$HOME/.codex/hooks.json")" = 600 ]
  run zsh -f "$AGENT_ROOT/agent-tools/install.zsh" --yes
  [ "$status" -eq 0 ]
  [ "$(sha256_file "$HOME/.codex/hooks.json")" = "$before_codex" ]
  [ "$(sha256_file "$AGENT_ROOT/.claude/settings.local.json")" = "$before_claude" ]
}

@test "agent tools: reinstall preserves unrelated commands sharing an installed hook group" {
  run zsh -f "$AGENT_ROOT/agent-tools/install.zsh" --yes
  [ "$status" -eq 0 ]
  jq '.hooks.PreToolUse[0].hooks += [{type:"command",command:"keep-shared-command"}] |
    .hooks.PreToolUse[0].custom_option = "keep-group-option"' \
    "$HOME/.codex/hooks.json" > "$TEST_TEMP_DIR/mixed.json"
  cat "$TEST_TEMP_DIR/mixed.json" > "$HOME/.codex/hooks.json"
  run zsh -f "$AGENT_ROOT/agent-tools/install.zsh" --yes
  [ "$status" -eq 0 ]
  run jq -e 'any(.hooks.PreToolUse[];
    .custom_option == "keep-group-option" and any(.hooks[]; .command == "keep-shared-command")) and
    ([.hooks.PreToolUse[].hooks[] | select(.command | contains("/agent-tools/hook.zsh"))] | length) == 1' \
    "$HOME/.codex/hooks.json"
  [ "$status" -eq 0 ]
}

@test "agent tools: unrelated skill is preserved and prevents partial setup" {
  mkdir -m 700 "$HOME/.codex"
  mkdir -m 700 "$HOME/.codex/skills"
  mkdir -m 700 "$HOME/.codex/skills/zdx-contract-change"
  printf 'keep\n' > "$HOME/.codex/skills/zdx-contract-change/marker"
  run zsh -f "$AGENT_ROOT/agent-tools/install.zsh" --yes
  [ "$status" -eq 1 ]
  [[ "$output" == *"unrelated existing skill preserved"* ]]
  [ "$(cat "$HOME/.codex/skills/zdx-contract-change/marker")" = keep ]
  [ ! -L "$HOME/.codex/skills/zdx-contract-change" ]
  [ ! -e "$HOME/.codex/hooks.json" ]
  [ ! -e "$AGENT_ROOT/.claude" ]
}

@test "agent tools: linked settings are refused without changing their destination" {
  mkdir -m 700 "$AGENT_ROOT/.claude"
  printf '{"retained":true}\n' > "$TEST_TEMP_DIR/external-settings.json"
  ln -s "$TEST_TEMP_DIR/external-settings.json" "$AGENT_ROOT/.claude/settings.local.json"
  local before
  before=$(sha256_file "$TEST_TEMP_DIR/external-settings.json")
  run zsh -f "$AGENT_ROOT/agent-tools/install.zsh" --yes
  [ "$status" -eq 1 ]
  [ -L "$AGENT_ROOT/.claude/settings.local.json" ]
  [ "$(sha256_file "$TEST_TEMP_DIR/external-settings.json")" = "$before" ]
  [ ! -e "$HOME/.codex" ]
}

@test "agent tools: input that is not exactly one JSON document is refused" {
  local settings="$AGENT_ROOT/.claude/settings.local.json" content
  mkdir -m 700 "$AGENT_ROOT/.claude"
  for content in '{"kept":1}{"kept":2}' '[]{}' '[]' ''; do
    printf '%s\n' "$content" > "$settings"
    chmod 600 "$settings"
    run -1 zsh -f "$AGENT_ROOT/agent-tools/install.zsh" --yes
    [ "$(cat "$settings")" = "$content" ]
    [ ! -e "$HOME/.codex" ]
  done

  agent_payload PreToolUse Write one-call
  cat "$AGENT_PAYLOAD" "$AGENT_PAYLOAD" > "$TEST_TEMP_DIR/two-events.json"
  cat "$TEST_TEMP_DIR/two-events.json" > "$AGENT_PAYLOAD"
  run -2 agent_hook claude
  [ ! -s "$AGENT_RESPONSE" ]
}

@test "agent tools: concurrent configuration edits are preserved when a merge is refused" {
  mkdir -m 700 "$HOME/.codex"
  printf '{"original":true}\n' > "$HOME/.codex/hooks.json"
  chmod 600 "$HOME/.codex/hooks.json"
  agent_concurrent_jq
  run zsh -f "$AGENT_ROOT/agent-tools/install.zsh" --yes
  [ "$status" -eq 1 ]
  [ -f "$AGENT_CONCURRENT_MARKER" ]
  [[ "$output" == *"configuration changed during merge; preserved"* ]]
  run jq -e '.concurrent == true and (has("hooks") | not)' "$HOME/.codex/hooks.json"
  [ "$status" -eq 0 ]
  [ ! -e "$AGENT_ROOT/.claude/settings.local.json" ]
}

@test "agent tools: newly appeared configuration is preserved by no-clobber publication" {
  agent_concurrent_jq
  run zsh -f "$AGENT_ROOT/agent-tools/install.zsh" --yes
  [ "$status" -eq 1 ]
  [ -f "$AGENT_CONCURRENT_MARKER" ]
  run jq -e '.concurrent == true and (has("hooks") | not)' "$HOME/.codex/hooks.json"
  [ "$status" -eq 0 ]
  [ ! -e "$AGENT_ROOT/.claude/settings.local.json" ]
}

@test "agent tools: dispatcher leaves other repositories untouched" {
  jq -cn --arg cwd "$TEST_TEMP_DIR" \
    '{cwd:$cwd,hook_event_name:"PreToolUse",tool_name:"Write"}' > "$AGENT_PAYLOAD"
  run agent_hook
  [ "$status" -eq 0 ]
  [ "$(cat "$AGENT_RESPONSE")" = '{}' ]
  [ ! -s "$AGENT_DIAGNOSTIC" ]
  [ ! -e "$AGENT_ROOT/.tmp" ]
}

@test "agent tools: risky commands use each client's supported permission response" {
  jq -cn --arg cwd "$AGENT_ROOT" \
    '{cwd:$cwd,hook_event_name:"PreToolUse",tool_name:"Bash",tool_input:{command:"git push origin HEAD"}}' \
    > "$AGENT_PAYLOAD"
  run agent_hook codex
  [ "$status" -eq 0 ]
  run jq -e '.hookSpecificOutput | .hookEventName == "PreToolUse" and
    (has("permissionDecision") | not) and
    (.additionalContext | contains("explicit user request"))' "$AGENT_RESPONSE"
  [ "$status" -eq 0 ]
  run agent_hook claude
  [ "$status" -eq 0 ]
  run jq -e '.hookSpecificOutput | .permissionDecision == "ask" and
    (.permissionDecisionReason | contains("explicit user request"))' "$AGENT_RESPONSE"
  [ "$status" -eq 0 ]
  [ ! -s "$AGENT_CALLS" ]
}

@test "agent tools: pre and post events correlate changes without retaining tool identifiers" {
  agent_payload PreToolUse Write fixture-private-tool-identifier
  run agent_hook
  [ "$status" -eq 0 ]
  local snapshots=("$AGENT_ROOT/.tmp/agent-tools"/before-*)
  [ "${#snapshots[@]}" -eq 1 ]
  [ -f "${snapshots[0]}" ]
  [ "$(file_mode "${snapshots[0]}")" = 600 ]
  [[ "${snapshots[0]}" != *fixture-private-tool-identifier* ]]
  printf 'print -r -- changed\n' > "$AGENT_ROOT/example.zsh"
  agent_payload PostToolUse Write fixture-private-tool-identifier
  run agent_hook
  [ "$status" -eq 0 ]
  [ ! -e "${snapshots[0]}" ]
  [ -f "$AGENT_ROOT/.tmp/agent-tools/pending" ]
  [ "$(cat "$AGENT_RESPONSE")" = '{}' ]
  local state_file
  for state_file in "$AGENT_ROOT/.tmp/agent-tools"/*; do
    [ -f "$state_file" ] || continue
    [[ "$(cat "$state_file")" != *fixture-private-tool-identifier* ]]
  done
}

@test "agent tools: a full snapshot store never hides a change made by a shell command" {
  local state="$AGENT_ROOT/.tmp/agent-tools" evicted index
  for evicted in no yes; do
    rm -rf "$state"
    agent_payload PreToolUse Bash shell-call
    run -0 agent_hook claude
    touch -t 200101010101 "$state"/before-*
    for ((index = 0; index < 255; index++)); do
      printf 'outstanding\n' > "$state/before-$index"
    done
    chmod -- 600 "$state"/before-*
    if [[ "$evicted" == yes ]]; then
      # A newer call makes room by dropping the oldest comparison.
      agent_payload PreToolUse Bash newer-call
      run -0 agent_hook claude
    fi
    [ "$(find "$state" -name 'before-*' | wc -l)" -eq 256 ]

    printf 'print -r -- "changed %s"\n' "$evicted" > "$AGENT_ROOT/example.zsh"
    agent_payload PostToolUse Bash shell-call
    run -0 agent_hook claude
    agent_payload Stop Bash
    run -0 agent_hook claude
    run -0 jq -e '.decision == "block"' "$AGENT_RESPONSE"
  done
}

@test "agent tools: a finished shell call without a tool ID counts as a change" {
  agent_payload PreToolUse Bash
  run -0 agent_hook claude
  printf 'print -r -- changed\n' > "$AGENT_ROOT/example.zsh"
  agent_payload PostToolUse Bash
  run -0 agent_hook claude
  agent_payload Stop Bash
  run -0 agent_hook claude
  run -0 jq -e '.decision == "block"' "$AGENT_RESPONSE"
}

@test "agent tools: typed edits report syntax failures with clean JSON protocol output" {
  printf 'if then\n' > "$AGENT_ROOT/new file.zsh"
  agent_payload PostToolUse Write
  run agent_hook claude
  [ "$status" -eq 0 ]
  run jq -e '.hookSpecificOutput.hookEventName == "PostToolUse" and
    (.hookSpecificOutput.additionalContext | contains("focused checks failed"))' "$AGENT_RESPONSE"
  [ "$status" -eq 0 ]
  [[ "$(cat "$AGENT_DIAGNOSTIC")" == *"new file.zsh"* ]]
  [ ! -s "$AGENT_CALLS" ]
}

@test "agent tools: stop requests validation once and accepts current gate evidence" {
  agent_payload PostToolUse Write
  run agent_hook
  [ "$status" -eq 0 ]
  agent_payload Stop Write '' false
  run agent_hook
  [ "$status" -eq 0 ]
  run jq -e '.decision == "block" and (.reason | contains("just agent-check"))' "$AGENT_RESPONSE"
  [ "$status" -eq 0 ]
  agent_payload Stop Write '' true
  run agent_hook
  [ "$status" -eq 0 ]
  [ "$(cat "$AGENT_RESPONSE")" = '{}' ]
  run zsh -f "$AGENT_ROOT/agent-tools/check.zsh"
  [ "$status" -eq 0 ]
  [ "$(cat "$AGENT_CALLS")" = check ]
  agent_payload Stop Write '' false
  run agent_hook
  [ "$status" -eq 0 ]
  [ "$(cat "$AGENT_RESPONSE")" = '{}' ]
}

@test "agent tools: independent sessions cannot claim each other's edits or tool IDs" {
  local session
  for session in reader writer; do
    AGENT_SESSION="$session" agent_payload PreToolUse Write same-id
    run -0 agent_hook
  done
  local snapshots=("$AGENT_ROOT/.tmp/agent-tools"/before-*)
  [ "${#snapshots[@]}" -eq 2 ]
  printf 'print -r -- changed\n' > "$AGENT_ROOT/example.zsh"
  AGENT_SESSION=writer agent_payload PostToolUse Write same-id
  run -0 agent_hook
  AGENT_SESSION=reader agent_payload Stop
  run -0 agent_hook
  [ "$(cat "$AGENT_RESPONSE")" = '{}' ]
  AGENT_SESSION=writer agent_payload Stop
  run -0 agent_hook
  run -0 jq -e '.decision == "block"' "$AGENT_RESPONSE"
  local file
  for file in "$AGENT_ROOT/.tmp/agent-tools"/*; do
    [[ "${file##*/}" != *writer* && "${file##*/}" != *reader* ]]
    [[ "$(cat "$file")" != *writer* && "$(cat "$file")" != *reader* ]]
  done
}

@test "agent tools: a validation clears only pending work covered by a successful gate" {
  AGENT_SESSION=writer agent_payload PostToolUse Write
  run -0 agent_hook
  AGENT_SESSION=writer agent_payload Stop
  run -3 env AGENT_JUST_STATUS=3 zsh -f "$AGENT_ROOT/agent-tools/check.zsh"
  run -0 agent_hook
  run -0 jq -e '.decision == "block"' "$AGENT_RESPONSE"
  run -0 zsh -f "$AGENT_ROOT/agent-tools/check.zsh"
  printf 'print -r -- changed-elsewhere\n' > "$AGENT_ROOT/example.zsh"
  run -0 agent_hook
  [ "$(cat "$AGENT_RESPONSE")" = '{}' ]
}

@test "agent tools: a read-only inspection concurrent with an edit has no pending work" {
  AGENT_SESSION=reader agent_payload PreToolUse Read shared
  run -0 agent_hook
  printf 'print -r -- changed-elsewhere\n' > "$AGENT_ROOT/example.zsh"
  AGENT_SESSION=reader agent_payload PostToolUse Read shared
  run -0 agent_hook
  AGENT_SESSION=reader agent_payload Stop
  run -0 agent_hook
  [ "$(cat "$AGENT_RESPONSE")" = '{}' ]
}

@test "agent tools: a skill directory appearing during setup never gets a nested link" {
  local AGENT_REAL_LN
  AGENT_REAL_LN=$(command -v ln)
  export AGENT_REAL_LN
  printf '#!%s\n' "$BASH" > "$TEST_MOCK_BIN/ln"
  cat >> "$TEST_MOCK_BIN/ln" <<'SH'
if [[ "$1" == -s ]]; then
  mkdir -p "$HOME/.codex/skills/${3##*/}"
fi
exec "$AGENT_REAL_LN" "$@"
SH
  chmod -- 700 "$TEST_MOCK_BIN/ln"
  run -1 zsh -f "$AGENT_ROOT/agent-tools/install.zsh" --yes
  [ -d "$HOME/.codex/skills/zdx-bats-portability" ]
  [ ! -L "$HOME/.codex/skills/zdx-bats-portability/zdx-bats-portability" ]
  [ ! -e "$HOME/.codex/hooks.json" ]
}

@test "agent tools: registration refuses a directory created at the config path" {
  local AGENT_REAL_LN
  AGENT_REAL_LN=$(command -v ln)
  export AGENT_REAL_LN
  printf '#!%s\n' "$BASH" > "$TEST_MOCK_BIN/ln"
  cat >> "$TEST_MOCK_BIN/ln" <<'SH'
if [[ "$1" != -s ]]; then
  mkdir -p "$HOME/.codex/hooks.json"
fi
exec "$AGENT_REAL_LN" "$@"
SH
  chmod -- 700 "$TEST_MOCK_BIN/ln"
  run -1 zsh -f "$AGENT_ROOT/agent-tools/install.zsh" --yes
  [ -d "$HOME/.codex/hooks.json" ]
  [ -z "$(ls -A "$HOME/.codex/hooks.json")" ]
  [ ! -e "$AGENT_ROOT/.claude/settings.local.json" ]
}

@test "agent tools: registration never accepts extra arguments, including after help" {
  local flag
  for flag in --dry-run --yes -h --help; do
    run -2 zsh -f "$AGENT_ROOT/agent-tools/install.zsh" "$flag" extra
    [[ "$output" == *Usage:* ]]
  done
  [ ! -e "$HOME/.codex" ]
  [ ! -e "$AGENT_ROOT/.claude" ]
}
