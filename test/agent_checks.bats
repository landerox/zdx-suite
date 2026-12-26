#!/usr/bin/env bats
# shellcheck disable=SC2016
#
# Content-bound agent validation; every backend invocation stays in a sandbox.

setup() {
  load test_helper
  export AGENT_CHECKS="$TEST_SUITE_ROOT/agent-tools/hooks/checks.zsh"
  export AGENT_ROOT="$TEST_TEMP_DIR/repo"
  export AGENT_CALLS="$TEST_TEMP_DIR/agent-calls"
  mkdir -m 700 "$AGENT_ROOT"
  git -C "$AGENT_ROOT" init -q
  printf '.tmp/\n.claude/\n' > "$AGENT_ROOT/.gitignore"
  printf 'print -r -- ok\n' > "$AGENT_ROOT/tracked.zsh"
  git -C "$AGENT_ROOT" add -- .gitignore tracked.zsh
  : > "$AGENT_CALLS"
  cat > "$TEST_MOCK_BIN/just" <<SH
#!$BASH
printf '%s\\n' "\$*" >> "\$AGENT_CALLS"
if [[ "\${1:-}" == check && "\${AGENT_JUST_PENDING:-0}" == 1 ]]; then
  state="\$AGENT_ROOT/.tmp/agent-tools"
  printf 'new work\\n' > "\$state/replacement"
  chmod -- 600 "\$state/replacement"
  mv -f -- "\$state/replacement" "\$state/pending"
fi
if [[ "\${1:-}" == check && "\${AGENT_JUST_FIX:-0}" == 1 ]]; then
  printf '\\n# formatter changed this file\\n' >> "\$AGENT_ROOT/document.md"
fi
if [[ "\${1:-}" == check && -n "\${AGENT_JUST_SIGNAL:-}" ]]; then
  kill -s "\$AGENT_JUST_SIGNAL" "\$AGENT_GATE_PID"
  exit 130
fi
exit "\${AGENT_JUST_STATUS:-0}"
SH
  chmod +x "$TEST_MOCK_BIN/just"
}

teardown() {
  cleanup_sandbox
}

@test "agent checks: sourcing is silent and leaves no state" {
  run zsh -f -c '
    emulate -R zsh
    source "$AGENT_CHECKS" || exit 1
    source "$AGENT_CHECKS" || exit 1
    [[ ! -e "$AGENT_ROOT/.tmp" ]]
  '
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "agent checks: the trusted-directory resolver equals the core primitive" {
  run zsh -f -c '
    emulate -R zsh
    source "$TEST_SUITE_ROOT/functions.zsh" || exit 1
    source "$AGENT_CHECKS" || exit 1
    [[ "${functions[_zdx_agent_resolve_trusted_dir]//_zdx_agent_/_zdx_}" == "${functions[_zdx_resolve_trusted_dir]}" ]]
  '
  [ "$status" -eq 0 ]
}

@test "agent checks: fingerprint includes new content, executable mode, deletion and local config" {
  run zsh -f -c '
    emulate -R zsh
    source "$AGENT_CHECKS" || exit 1
    _zdx_agent_fingerprint "$AGENT_ROOT" || exit 1
    before="$REPLY"
    print -r -- alpha > "$AGENT_ROOT/new file.zsh"
    _zdx_agent_fingerprint "$AGENT_ROOT" || exit 1
    [[ "$before" != "$REPLY" ]] || exit 1
    before="$REPLY"
    print -r -- bravo > "$AGENT_ROOT/new file.zsh"
    _zdx_agent_fingerprint "$AGENT_ROOT" || exit 1
    [[ "$before" != "$REPLY" ]] || exit 1
    before="$REPLY"
    command chmod -- 700 "$AGENT_ROOT/new file.zsh"
    _zdx_agent_fingerprint "$AGENT_ROOT" || exit 1
    [[ "$before" != "$REPLY" ]] || exit 1
    before="$REPLY"
    command rm -- "$AGENT_ROOT/tracked.zsh"
    _zdx_agent_fingerprint "$AGENT_ROOT" || exit 1
    [[ "$before" != "$REPLY" ]] || exit 1
    before="$REPLY"
    command mkdir -- "$AGENT_ROOT/.claude"
    print -r -- "{}" > "$AGENT_ROOT/.claude/settings.local.json"
    _zdx_agent_fingerprint "$AGENT_ROOT" || exit 1
    [[ "$before" != "$REPLY" ]]
  '
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "agent checks: ignored evidence does not invalidate a fingerprint" {
  run zsh -f -c '
    emulate -R zsh
    source "$AGENT_CHECKS" || exit 1
    _zdx_agent_fingerprint "$AGENT_ROOT" || exit 1
    before="$REPLY"
    command mkdir -m 700 -- "$AGENT_ROOT/.tmp"
    print -r -- arbitrary > "$AGENT_ROOT/.tmp/evidence"
    _zdx_agent_fingerprint "$AGENT_ROOT" || exit 1
    [[ "$before" == "$REPLY" ]]
  '
  [ "$status" -eq 0 ]
}

@test "agent checks: inherited Git overrides and traces cannot redirect inspection" {
  mkdir "$TEST_TEMP_DIR/other-repo"
  git -C "$TEST_TEMP_DIR/other-repo" init -q
  export AGENT_OTHER_GIT="$TEST_TEMP_DIR/other-repo/.git"
  export AGENT_TRACE="$TEST_TEMP_DIR/git-trace"
  run zsh -f -c '
    emulate -R zsh
    source "$AGENT_CHECKS" || exit 1
    _zdx_agent_fingerprint "$AGENT_ROOT" || exit 1
    before="$REPLY"
    export GIT_DIR="$AGENT_OTHER_GIT" GIT_WORK_TREE="${AGENT_OTHER_GIT:h}"
    export GIT_CONFIG_GLOBAL="$AGENT_ROOT/unreadable-config" GIT_TRACE="$AGENT_TRACE"
    _zdx_agent_fingerprint "$AGENT_ROOT" || exit 1
    [[ "$before" == "$REPLY" && ! -e "$AGENT_TRACE" ]] || exit 1
    print -r -- "# an actual change" >> "$AGENT_ROOT/tracked.zsh"
    _zdx_agent_fingerprint "$AGENT_ROOT" || exit 1
    [[ "$before" != "$REPLY" && ! -e "$AGENT_TRACE" ]]
  '
  [ "$status" -eq 0 ]
}

@test "agent checks: fingerprint reads link targets without following them" {
  ln -s /absent/alpha "$AGENT_ROOT/link"
  run zsh -f -c '
    emulate -R zsh
    source "$AGENT_CHECKS" || exit 1
    _zdx_agent_fingerprint "$AGENT_ROOT" || exit 1
    before="$REPLY"
    command rm -- "$AGENT_ROOT/link"
    command ln -s /absent/bravo "$AGENT_ROOT/link"
    _zdx_agent_fingerprint "$AGENT_ROOT" || exit 1
    [[ "$before" != "$REPLY" ]]
  '
  [ "$status" -eq 0 ]
}

@test "agent checks: fingerprint refuses linked ancestors and special files" {
  mkdir "$AGENT_ROOT/directory" "$TEST_TEMP_DIR/outside"
  printf 'print -r -- original\n' > "$AGENT_ROOT/directory/item.zsh"
  git -C "$AGENT_ROOT" add -- directory/item.zsh
  mv "$AGENT_ROOT/directory" "$TEST_TEMP_DIR/original-directory"
  ln -s "$TEST_TEMP_DIR/outside" "$AGENT_ROOT/directory"
  run zsh -f -c '
    emulate -R zsh
    source "$AGENT_CHECKS" || exit 1
    _zdx_agent_fingerprint "$AGENT_ROOT"
  '
  [ "$status" -eq 1 ]
  rm "$AGENT_ROOT/directory"
  mv "$TEST_TEMP_DIR/original-directory" "$AGENT_ROOT/directory"
  rm "$AGENT_ROOT/tracked.zsh"
  mkfifo "$AGENT_ROOT/tracked.zsh"
  run zsh -f -c '
    emulate -R zsh
    source "$AGENT_CHECKS" || exit 1
    _zdx_agent_fingerprint "$AGENT_ROOT"
  '
  [ "$status" -eq 1 ]
}

@test "agent checks: state refuses symlinks without touching their destination" {
  mkdir "$TEST_TEMP_DIR/outside"
  ln -s "$TEST_TEMP_DIR/outside" "$AGENT_ROOT/.tmp"
  run zsh -f -c '
    emulate -R zsh
    source "$AGENT_CHECKS" || exit 1
    _zdx_agent_state_dir "$AGENT_ROOT"
  '
  [ "$status" -eq 1 ]
  [ ! -e "$TEST_TEMP_DIR/outside/agent-tools" ]
}

@test "agent checks: private state rejects shared modes and creates owner-only evidence" {
  run zsh -f -c '
    emulate -R zsh
    source "$AGENT_CHECKS" || exit 1
    _zdx_agent_gate "$AGENT_ROOT" || exit 1
    _zdx_agent_gate_current "$AGENT_ROOT" || exit 1
  '
  [ "$status" -eq 0 ]
  [ "$(file_mode "$AGENT_ROOT/.tmp/agent-tools")" = 700 ]
  [ "$(file_mode "$AGENT_ROOT/.tmp/agent-tools/gate.json")" = 600 ]
  chmod 755 "$AGENT_ROOT/.tmp/agent-tools"
  run zsh -f -c '
    emulate -R zsh
    source "$AGENT_CHECKS" || exit 1
    _zdx_agent_gate_current "$AGENT_ROOT"
  '
  [ "$status" -eq 1 ]
}

@test "agent checks: a checkout that its group can write keeps evidence only when the group is private" {
  chmod 775 "$AGENT_ROOT"
  use_test_accounts private
  export AGENT_CHECKS="$TEST_SUITE_ROOT/agent-tools/hooks/checks.zsh"
  run -0 zsh -f -c '
    emulate -R zsh
    source "$AGENT_CHECKS" || exit 1
    _zdx_agent_gate "$AGENT_ROOT" && _zdx_agent_gate_current "$AGENT_ROOT"
  '
  use_test_accounts shared
  run -1 zsh -f -c '
    emulate -R zsh
    source "$AGENT_CHECKS" || exit 1
    _zdx_agent_gate_current "$AGENT_ROOT"
  '
}

@test "agent checks: quick validation catches new syntax errors without running the full gate" {
  printf 'if then\n' > "$AGENT_ROOT/new file.zsh"
  run zsh -f -c '
    emulate -R zsh
    source "$AGENT_CHECKS" || exit 1
    _zdx_agent_quick_check "$AGENT_ROOT"
  '
  [ "$status" -eq 1 ]
  [[ "$output" == *"new file.zsh"* ]]
  [ ! -s "$AGENT_CALLS" ]
}

@test "agent checks: quick validation selects primitive and owning-suite checks" {
  mkdir -p "$AGENT_ROOT/functions" "$AGENT_ROOT/completions"
  printf '# valid\n' > "$AGENT_ROOT/functions/sys-common.zsh"
  printf '#compdef sys-menu\n' > "$AGENT_ROOT/completions/_sys-menu"
  run zsh -f -c '
    emulate -R zsh
    source "$AGENT_CHECKS" || exit 1
    _zdx_agent_quick_check "$AGENT_ROOT"
  '
  [ "$status" -eq 0 ]
  [ "$(cat "$AGENT_CALLS")" = $'primitives-check\nsurfaces sys' ]
}

@test "agent checks: a generated block in the hook checks selects the primitive check" {
  local generated
  # Every file that receives a generated block, as the sync script lists them.
  while IFS= read -r generated; do
    git -C "$AGENT_ROOT" clean -fdxq
    git -C "$AGENT_ROOT" checkout -q -- .
    : > "$AGENT_CALLS"
    mkdir -p "$AGENT_ROOT/${generated%/*}"
    printf '# changed\n' >> "$AGENT_ROOT/$generated"
    run zsh -f -c '
      emulate -R zsh
      source "$AGENT_CHECKS" || exit 1
      _zdx_agent_quick_check "$AGENT_ROOT"
    '
    [ "$status" -eq 0 ]
    grep -Fxq primitives-check "$AGENT_CALLS" || { printf '%s\n' "$generated" >&2; false; }
  done < <(sed -n '/^typeset -A primitive_targets=(/,/^)/p' "$TEST_SUITE_ROOT/scripts/sync-primitives.zsh" \
    | grep -Eo '[a-z./-]+[.]zsh:' | tr -d : | sort -u)
  [[ "$generated" == '' ]]
}

@test "agent checks: later edits invalidate successful gate evidence" {
  run zsh -f -c '
    emulate -R zsh
    source "$AGENT_CHECKS" || exit 1
    _zdx_agent_gate "$AGENT_ROOT" || exit 1
    _zdx_agent_gate_current "$AGENT_ROOT" || exit 1
    print -r -- "# changed after validation" >> "$AGENT_ROOT/tracked.zsh"
    _zdx_agent_gate_current "$AGENT_ROOT"
  '
  [ "$status" -eq 1 ]
  [ "$(cat "$AGENT_CALLS")" = check ]
  [ ! -e "$AGENT_ROOT/.tmp/agent-tools/gate.lock" ]
}

@test "agent checks: a failing gate replaces prior success and preserves backend status" {
  run zsh -f -c '
    emulate -R zsh
    source "$AGENT_CHECKS" || exit 1
    _zdx_agent_gate "$AGENT_ROOT" || exit 1
    export AGENT_JUST_STATUS=7
    _zdx_agent_gate "$AGENT_ROOT"
    [[ $? == 7 ]] || exit 1
    _zdx_agent_gate_current "$AGENT_ROOT"
  '
  [ "$status" -eq 1 ]
  run jq -e '.exit_status == 7' "$AGENT_ROOT/.tmp/agent-tools/gate.json"
  [ "$status" -eq 0 ]
  [ ! -e "$AGENT_ROOT/.tmp/agent-tools/gate.lock" ]
}

@test "agent checks: formatter changes require a second unchanged successful gate" {
  export AGENT_JUST_FIX=1
  run zsh -f -c '
    emulate -R zsh
    source "$AGENT_CHECKS" || exit 1
    _zdx_agent_gate "$AGENT_ROOT"
  '
  [ "$status" -eq 1 ]
  [[ "$output" == *"files changed during just check"* ]]
  unset AGENT_JUST_FIX
  run zsh -f -c '
    emulate -R zsh
    source "$AGENT_CHECKS" || exit 1
    _zdx_agent_gate_current "$AGENT_ROOT" && exit 99
    _zdx_agent_gate "$AGENT_ROOT" || exit 1
    _zdx_agent_gate_current "$AGENT_ROOT"
  '
  [ "$status" -eq 0 ]
}

@test "agent checks: linked or hardlinked evidence is refused" {
  run zsh -f -c '
    emulate -R zsh
    source "$AGENT_CHECKS" || exit 1
    _zdx_agent_gate "$AGENT_ROOT"
  '
  [ "$status" -eq 0 ]
  mv "$AGENT_ROOT/.tmp/agent-tools/gate.json" "$TEST_TEMP_DIR/elsewhere.json"
  ln -s "$TEST_TEMP_DIR/elsewhere.json" "$AGENT_ROOT/.tmp/agent-tools/gate.json"
  run zsh -f -c '
    emulate -R zsh
    source "$AGENT_CHECKS" || exit 1
    _zdx_agent_gate_current "$AGENT_ROOT"
  '
  [ "$status" -eq 1 ]
  rm "$AGENT_ROOT/.tmp/agent-tools/gate.json"
  ln "$TEST_TEMP_DIR/elsewhere.json" "$AGENT_ROOT/.tmp/agent-tools/gate.json"
  run zsh -f -c '
    emulate -R zsh
    source "$AGENT_CHECKS" || exit 1
    _zdx_agent_gate_current "$AGENT_ROOT"
  '
  [ "$status" -eq 1 ]
}

@test "agent checks: a concurrent gate neither runs a backend nor validates old evidence" {
  mkdir -p "$AGENT_ROOT/.tmp/agent-tools/gate.lock"
  chmod 700 "$AGENT_ROOT/.tmp/agent-tools"
  run zsh -f -c '
    emulate -R zsh
    source "$AGENT_CHECKS" || exit 1
    _zdx_agent_gate "$AGENT_ROOT"
  '
  [ "$status" -eq 1 ]
  [[ "$output" == *"another quality gate is running"* ]]
  [ ! -s "$AGENT_CALLS" ]
}

@test "agent checks: cooperative INT and TERM clean the lock and preserve interrupted status" {
  local signal_name expected_status
  for signal_name in INT TERM; do
    expected_status=130
    [[ "$signal_name" == INT ]] || expected_status=143
    export AGENT_TEST_SIGNAL="$signal_name"
    run zsh -f -c '
      emulate -R zsh
      source "$AGENT_CHECKS" || exit 1
      _zdx_agent_gate "$AGENT_ROOT" || exit 1
      export AGENT_JUST_SIGNAL="$AGENT_TEST_SIGNAL" AGENT_GATE_PID=$$
      _zdx_agent_gate "$AGENT_ROOT"
      result=$?
      [[ ! -e "$AGENT_ROOT/.tmp/agent-tools/gate.lock" ]] || exit 99
      _zdx_agent_gate_current "$AGENT_ROOT" && exit 98
      exit "$result"
    '
    [ "$status" -eq "$expected_status" ]
    [ ! -e "$AGENT_ROOT/.tmp/agent-tools/gate.lock" ]
    run jq -e '.exit_status != 0' "$AGENT_ROOT/.tmp/agent-tools/gate.json"
    [ "$status" -eq 0 ]
  done
}

@test "agent checks: a marker replaced during validation survives the successful gate" {
  run -0 zsh -f -c '
    emulate -R zsh
    source "$AGENT_CHECKS" || exit 1
    _zdx_agent_state_dir "$AGENT_ROOT" || exit 1
    marker=$REPLY/pending
    print -r -- old > "$marker"
    chmod -- 600 "$marker" || exit 1
    export AGENT_JUST_PENDING=1
    _zdx_agent_gate "$AGENT_ROOT" || exit 1
    [[ $(<"$marker") == "new work" ]] || exit 1
    _zdx_agent_gate_current "$AGENT_ROOT"
  '
}

@test "agent checks: batched hashes preserve filenames and content beyond a batch" {
  local index
  for ((index=0; index < 260; ++index)); do
    printf 'same content\n' > "$AGENT_ROOT/$index a"
  done
  export ODD_FILE="$AGENT_ROOT/zz"$'\n--help'
  printf 'value\n' > "$ODD_FILE"
  run -0 zsh -f -c '
    emulate -R zsh
    source "$AGENT_CHECKS" || exit 1
    _zdx_agent_fingerprint "$AGENT_ROOT" || exit 1
    first=$REPLY
    print -r -- other > "$ODD_FILE"
    _zdx_agent_fingerprint "$AGENT_ROOT" || exit 1
    [[ $REPLY != $first ]] || exit 1
    second=$REPLY
    print -r -- another > "$AGENT_ROOT/200 a"
    _zdx_agent_fingerprint "$AGENT_ROOT" || exit 1
    [[ $REPLY != $second ]] || exit 1
    print -r -- "same content" > "$AGENT_ROOT/200 a"
    print -r -- value > "$ODD_FILE"
    _zdx_agent_fingerprint "$AGENT_ROOT" || exit 1
    [[ $REPLY == $first ]]
  '
}
