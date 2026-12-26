#!/usr/bin/env bats
# Telemetry reader grammar, menu routing, and clear-state integrity.
# shellcheck disable=SC2016

setup() {
  load test_helper
  export NO_COLOR=1
  export TELEMETRY_DIR="$HOME/.config/zdx"
  export TELEMETRY_LOG="$TELEMETRY_DIR/telemetry.json"
  export TELEMETRY_LOCK="$TELEMETRY_DIR/.telemetry.lock"
  mkdir -p "$TELEMETRY_DIR" || return 1
  # The state rule reads these modes, so no fixture depends on the umask.
  chmod -- 700 "$HOME" "$HOME/.config" "$TELEMETRY_DIR" || return 2
}

teardown() {
  cleanup_sandbox
}

# Only the System common services and the telemetry module, without the core.
run_standalone_zsh() {
  ZSH_CUSTOM="$TEST_SUITE_ROOT" zsh -f -c '
    emulate -R zsh
    builtin cd -- "$HOME" || exit 89
    builtin source "$TEST_SUITE_ROOT/functions/sys-common.zsh" || exit 90
    builtin source "$TEST_SUITE_ROOT/functions/sys/sys-capabilities.zsh" || exit 91
    builtin source "$TEST_SUITE_ROOT/functions/sys/sys-telemetry.zsh" || exit 92
    (( ! ${+functions[_zdx_telemetry_write]} )) || exit 93
  '"$1" < /dev/null
}

# run_loader LOADER COMMAND: the same command with or without the core.
run_loader() {
  case "$1" in
    core) run_zsh "$2" ;;
    standalone) run_standalone_zsh "$2" ;;
    *) return 98 ;;
  esac
}

telemetry_record() {
  printf '{"suite":"sys","command":"%s","duration_ms":1,"exit_code":0,"timestamp":"2026-07-11T12:00:00Z"}\n' "$1"
}

telemetry_fixture_log() {
  telemetry_record preserved > "$TELEMETRY_LOG" || return 1
  chmod -- 600 "$TELEMETRY_LOG" || return 2
  cp "$TELEMETRY_LOG" "$TEST_TEMP_DIR/log.before" || return 3
  file_identity "$TELEMETRY_LOG" > "$TEST_TEMP_DIR/log.identity" || return 4
}

telemetry_log_preserved() {
  [[ -f "$TELEMETRY_LOG" && ! -L "$TELEMETRY_LOG" ]] || return 1
  cmp "$TEST_TEMP_DIR/log.before" "$TELEMETRY_LOG" || return 2
  [[ "$(file_identity "$TELEMETRY_LOG")" == "$(cat "$TEST_TEMP_DIR/log.identity")" ]] || return 3
}

telemetry_no_stage() {
  [[ -z "$(find "$TELEMETRY_DIR" -name '.telemetry-clear.*' -print -quit)" ]]
}

# --- Reader grammar -----------------------------------------------------------

@test "sys telemetry integrity: reader skips records that are not one complete flat JSON object" {
  local malformed="$TEST_TEMP_DIR/malformed.jsonl" line
  # Every line holds the five documented members with valid values; only the
  # object grammar around them is broken.
  cat > "$malformed" <<'JSON'
{"suite":"sys" "command":"missing-comma","duration_ms":1,"exit_code":0,"timestamp":"2026-07-11T12:00:01Z"}
{"suite":"sys","command":"trailing-comma","duration_ms":1,"exit_code":0,"timestamp":"2026-07-11T12:00:02Z",}
{,"suite":"sys","command":"leading-comma","duration_ms":1,"exit_code":0,"timestamp":"2026-07-11T12:00:03Z"}
{"suite":"sys","command":"stray-text","duration_ms":1,"exit_code":0,stray "timestamp":"2026-07-11T12:00:04Z"}
{"suite":"sys","command":"member-without-colon","duration_ms":1,"exit_code":0,"timestamp":"2026-07-11T12:00:05Z","note" "x"}
{"suite":"sys","command":"bare-member-name","duration_ms":1,"exit_code":0,"timestamp":"2026-07-11T12:00:06Z",note:"x"}
{"suite":"sys","command":"bare-word-value","duration_ms":1,"exit_code":0,"timestamp":"2026-07-11T12:00:07Z","note":x}
{"suite":"sys","command":"single-quotes","duration_ms":1,"exit_code":0,"timestamp":"2026-07-11T12:00:08Z",'note':'x'}
{"suite":"sys","command":"open-string","duration_ms":1,"exit_code":0,"timestamp":"2026-07-11T12:00:09Z","note":"x}
{"suite":"sys","command":"invalid-escape","duration_ms":1,"exit_code":0,"timestamp":"2026-07-11T12:00:10Z","note":"\x"}
{"suite":"sys","command":"invalid-number","duration_ms":1,"exit_code":0,"timestamp":"2026-07-11T12:00:11Z","ratio":1.5.5}
{"suite":"sys","command":"upper-case-literal","duration_ms":1,"exit_code":0,"timestamp":"2026-07-11T12:00:12Z","flag":TRUE}
JSON
  # An independent parser agrees that none of these lines is JSON.
  while IFS= read -r line; do
    if printf '%s\n' "$line" | command jq -e . >/dev/null 2>&1; then
      printf 'fixture line is valid JSON: %s\n' "$line"
      return 1
    fi
  done < "$malformed"

  {
    printf '%s\n' '{"suite":"sys","command":"first","duration_ms":1,"exit_code":0,"timestamp":"2026-07-11T12:00:00Z"}'
    cat "$malformed"
    # Valid JSON, but a member holds a nested value: not a flat record.
    printf '%s\n' '{"suite":"sys","command":"nested-object","duration_ms":1,"exit_code":0,"timestamp":"2026-07-11T12:00:13Z","meta":{"a":1}}'
    printf '%s\n' '{"suite":"sys","command":"nested-array","duration_ms":1,"exit_code":0,"timestamp":"2026-07-11T12:00:13Z","tags":["a"]}'
    printf '%s\n' '{"suite": "sys", "command": "writer-format", "duration_ms": 12, "exit_code": 0, "timestamp": "2026-07-11T12:00:14Z"}'
    printf '%s\n' '{ "suite" : "sys" , "command" : "last" , "duration_ms" : 31536000000 , "exit_code" : 255 , "timestamp" : "2026-07-11T12:00:15Z" , "note" : "kept \"quoted\" {} é \\ text" , "{flag}" : true , "ratio" : -1.5e+3 , "none" : null }'
  } > "$TELEMETRY_LOG"
  chmod -- 600 "$TELEMETRY_LOG"
  cp "$TELEMETRY_LOG" "$TEST_TEMP_DIR/log.before"

  run run_standalone_zsh '
    _sys_telemetry_records "$HOME/.config/zdx/telemetry.json" \
      > "$HOME/records.stdout" 2> "$HOME/records.stderr"
  '

  [ "$status" -eq 0 ]
  [ ! -s "$HOME/records.stderr" ]
  printf '%s\t%s\t%s\t%s\t%s\n' \
    2026-07-11T12:00:00Z sys first 1 0 \
    2026-07-11T12:00:14Z sys writer-format 12 0 \
    2026-07-11T12:00:15Z sys last 31536000000 255 \
    > "$HOME/records.expected"
  cat "$HOME/records.stdout"
  cmp "$HOME/records.expected" "$HOME/records.stdout"
  cmp "$TEST_TEMP_DIR/log.before" "$TELEMETRY_LOG"
}

@test "sys telemetry integrity: dashboard does not count an object with a missing comma and needs no jq" {
  local missing_comma='{"suite":"sys" "command":"sys-info","duration_ms":1,"exit_code":0,"timestamp":"2026-07-11T12:00:00Z"}'
  cat > "$TEST_MOCK_BIN/jq" <<'MOCK'
#!/usr/bin/env bash
printf 'jq %s\n' "$*" >> "$TEST_TEMP_DIR/jq.called"
exit 97
MOCK
  chmod -- 755 "$TEST_MOCK_BIN/jq"

  printf '%s\n' "$missing_comma" > "$TELEMETRY_LOG"
  chmod -- 600 "$TELEMETRY_LOG"
  run run_zsh '
    sys-telemetry --dashboard > "$HOME/dashboard.stdout" 2> "$HOME/dashboard.stderr"
  '
  [ "$status" -eq 0 ]
  [ ! -s "$HOME/dashboard.stdout" ]
  cat "$HOME/dashboard.stderr"
  grep -Fq 'No valid telemetry records found.' "$HOME/dashboard.stderr"
  if grep -Fq 'Total Runs:' "$HOME/dashboard.stderr"; then return 1; fi

  {
    printf '%s\n' "$missing_comma"
    printf '%s\n' '{"suite": "dev", "command": "dev-run-tests", "duration_ms": 20, "exit_code": 3, "timestamp": "2026-07-11T12:00:01Z"}'
  } > "$TELEMETRY_LOG"
  run run_zsh '
    sys-telemetry --dashboard > "$HOME/dashboard.stdout" 2> "$HOME/dashboard.stderr"
  '
  [ "$status" -eq 0 ]
  [ ! -s "$HOME/dashboard.stdout" ]
  cat "$HOME/dashboard.stderr"
  grep -Eq 'Total Runs:[[:space:]]+1$' "$HOME/dashboard.stderr"
  grep -Eq 'Successful:[[:space:]]+0$' "$HOME/dashboard.stderr"
  grep -Eq 'Failed:[[:space:]]+1$' "$HOME/dashboard.stderr"
  [ ! -e "$TEST_TEMP_DIR/jq.called" ]
}

# --- Menu routing -------------------------------------------------------------

@test "sys telemetry integrity: an explicit empty operand is a usage error and opens no menu" {
  local loader
  for loader in core standalone; do
    : > "$MOCK_FZF_ARGS_FILE"
    run run_loader "$loader" '
      sys-telemetry "" > "$HOME/empty.stdout" 2> "$HOME/empty.stderr"
    '
    printf '%s: status=%s\n' "$loader" "$status"
    cat "$HOME/empty.stderr"
    [ "$status" -eq 2 ]
    [ ! -s "$HOME/empty.stdout" ]
    grep -Fxq '✘ sys-telemetry accepts no positional arguments.' "$HOME/empty.stderr"
    [ ! -s "$MOCK_FZF_ARGS_FILE" ]

    run run_loader "$loader" '
      sys-telemetry "" --dashboard > "$HOME/empty.stdout" 2> "$HOME/empty.stderr"
    '
    [ "$status" -eq 2 ]
    [ ! -s "$HOME/empty.stdout" ]
    [ ! -s "$MOCK_FZF_ARGS_FILE" ]
  done

  # Without operands the menu still opens; the mock picker cancels it.
  run run_zsh 'sys-telemetry > "$HOME/menu.stdout" 2> "$HOME/menu.stderr"'
  [ "$status" -eq 0 ]
  [ ! -s "$HOME/menu.stdout" ]
  [ -s "$MOCK_FZF_ARGS_FILE" ]
  grep -Fq -- '|--dashboard|' "$MOCK_FZF_INPUT_FILE"
}

@test "sys telemetry integrity: a failed or interrupted action keeps its status, also from the menu" {
  local action_status command
  telemetry_fixture_log
  export MOCK_FZF_MODE=match
  for action_status in 1 130 143; do
    export READER_STATUS="$action_status"
    for command in --dashboard --browse; do
      export MOCK_FZF_MATCH="|$command|"
      for TELEMETRY_COMMAND in "sys-telemetry $command" sys-telemetry; do
        export TELEMETRY_COMMAND
        run run_zsh '
          _sys_telemetry_records() { return "$READER_STATUS"; }
          ${=TELEMETRY_COMMAND} > "$HOME/menu.stdout"
        '
        [ "$status" -eq "$action_status" ]
        [ ! -s "$HOME/menu.stdout" ]
        [[ "$action_status" -ne 1 || "$output" == *"Unable to read the telemetry log."* ]]
      done
    done
  done

  export MOCK_FZF_MATCH='|--clear|'
  run run_zsh 'sys-telemetry'
  [ "$status" -eq 1 ]
  [[ "$output" == *"Non-interactive telemetry clearing requires --yes."* ]]
  telemetry_log_preserved
}

# --- Clear state --------------------------------------------------------------

telemetry_clear() {
  run run_loader "$1" '
    sys-telemetry --clear '"$2"' > "$HOME/clear.stdout" 2> "$HOME/clear.stderr"
  '
  printf '%s %s: status=%s\n' "$1" "$2" "$status"
  cat "$HOME/clear.stderr"
  [[ ! -s "$HOME/clear.stdout" ]] || return 1
}

# True when the output reports a replacement or a completed clear.
telemetry_clear_claimed() {
  grep -Fq -e 'telemetry.json cleared.' -e 'Telemetry clear completed' "$HOME/clear.stderr"
}

telemetry_clear_refused() {
  [[ "$status" -eq 1 ]] || return 1
  telemetry_log_preserved || return 2
  [[ ! -e "$TELEMETRY_LOCK" ]] || return 3
  telemetry_no_stage || return 4
  if telemetry_clear_claimed; then return 5; fi
}

@test "sys telemetry integrity: clear refuses a state directory that group or other users can write" {
  use_test_accounts shared
  local loader mode
  for loader in core standalone; do
    for mode in 770 707; do
      chmod -- 700 "$TELEMETRY_DIR"
      telemetry_fixture_log
      chmod -- "$mode" "$TELEMETRY_DIR"
      telemetry_clear "$loader" --yes
      telemetry_clear_refused
      [ "$(file_mode "$TELEMETRY_DIR")" = "$mode" ]
      grep -Fq 'that no other user can write' "$HOME/clear.stderr"
    done
  done

  # The core writer refuses the same state, so the two owners agree.
  chmod -- 770 "$TELEMETRY_DIR"
  run run_zsh '_log_telemetry "sys:sys-info" 0.001 0'
  [ "$status" -eq 1 ]
  telemetry_log_preserved
  [ ! -e "$TELEMETRY_LOCK" ]
}

@test "sys telemetry integrity: state directories that a private group can write are used" {
  local loader
  use_test_accounts private
  chmod -- 770 "$HOME" "$HOME/.config" "$TELEMETRY_DIR"
  for loader in core standalone; do
    telemetry_fixture_log
    telemetry_clear "$loader" --yes
    [ "$status" -eq 0 ]
    [ ! -s "$TELEMETRY_LOG" ]
    [ "$(file_mode "$TELEMETRY_DIR")" = 770 ]
  done
  run run_zsh '_log_telemetry "sys:sys-info" 0.001 0'
  [ "$status" -eq 0 ]
  [ "$(wc -l < "$TELEMETRY_LOG")" -eq 1 ]
  [ "$(file_mode "$HOME/.config")" = 770 ]
}

@test "sys telemetry integrity: clear and its dry run refuse a writable ancestor without repairing it" {
  use_test_accounts shared
  local loader arguments
  telemetry_fixture_log
  chmod -- 777 "$HOME/.config"
  for loader in core standalone; do
    for arguments in --dry-run --yes; do
      telemetry_clear "$loader" "$arguments"
      telemetry_clear_refused
      [ "$(file_mode "$HOME/.config")" = 777 ]
      if grep -Fq 'Telemetry Clear Plan' "$HOME/clear.stderr"; then return 1; fi
    done
  done

  chmod -- 700 "$HOME/.config"
  chmod -- 770 "$HOME"
  for loader in core standalone; do
    telemetry_clear "$loader" --yes
    telemetry_clear_refused
    [ "$(file_mode "$HOME")" = 770 ]
  done
}

@test "sys telemetry integrity: the standalone state rule agrees with the core writer's" {
  use_test_accounts shared
  mkdir -p "$HOME/objects/private" "$HOME/objects/shared" "$HOME/objects/open"
  chmod -- 700 "$HOME/objects" "$HOME/objects/private"
  chmod -- 755 "$HOME/objects/shared"
  chmod -- 775 "$HOME/objects/open"
  : > "$HOME/objects/stage"
  : > "$HOME/objects/readable"
  : > "$HOME/objects/linked"
  printf 'data\n' > "$HOME/objects/filled"
  chmod -- 600 "$HOME/objects/stage" "$HOME/objects/linked" "$HOME/objects/filled"
  chmod -- 640 "$HOME/objects/readable"
  ln "$HOME/objects/linked" "$HOME/objects/linked.second"
  ln -s "$HOME/objects/stage" "$HOME/objects/stage.link"
  ln -s "$HOME/objects/private" "$HOME/objects/private.link"
  mkdir -p "$HOME/linked-parent/zdx" "$HOME/open-parent/zdx"
  chmod -- 700 "$HOME/linked-parent" "$HOME/linked-parent/zdx" "$HOME/open-parent/zdx"
  chmod -- 757 "$HOME/open-parent"
  ln -s "$HOME/linked-parent" "$HOME/parent.link"
  ln -s "$HOME/linked-parent/zdx" "$HOME/open-parent/zdx.link"

  run_zsh '
    source "$ZSH_CUSTOM/functions/sys-common.zsh" || return 90
    source "$ZSH_CUSTOM/functions/sys/sys-telemetry.zsh" || return 91
    (( ${+functions[_zdx_telemetry_dir_safe]} && ${+functions[_zdx_telemetry_snapshot]} )) || return 92

    # Print the status and results of one helper call.
    _state_answer() {
      local REPLY="unset"
      local -a reply=(unset)
      "$@" 2>/dev/null
      print -r -- "$? ${REPLY} ${(j:,:)reply}"
    }
    # The same call with the core, then without it in a subshell.
    _state_row() {
      local expected="$1" label="$2" with_core="" without_core=""
      shift 2
      with_core=$(_state_answer "$@")
      without_core=$(
        unfunction _zdx_telemetry_dir_safe _zdx_telemetry_snapshot
        _state_answer "$@"
      )
      printf "%s\t%s\t%s\t%s\t%s\n" \
        "$label" "$expected" "${with_core%% *}" "$with_core" "$without_core"
    }

    _state_row 0 dir-private _sys_telemetry_state_dir "$HOME/.config/zdx"
    _state_row 0 dir-absent _sys_telemetry_state_dir "$HOME/.config/zdx/absent/child"
    _state_row 1 dir-home _sys_telemetry_state_dir "$HOME"
    _state_row 1 dir-outside _sys_telemetry_state_dir "${HOME:h}/outside"
    _state_row 1 dir-relative _sys_telemetry_state_dir ".config/zdx"
    _state_row 1 dir-dot-dot _sys_telemetry_state_dir "$HOME/.config/../.config/zdx"
    _state_row 1 dir-is-file _sys_telemetry_state_dir "$HOME/objects/stage"
    _state_row 1 dir-below-file _sys_telemetry_state_dir "$HOME/objects/stage/child"
    _state_row 1 dir-group-writable _sys_telemetry_state_dir "$HOME/objects/open"
    _state_row 1 dir-below-other-writable _sys_telemetry_state_dir "$HOME/open-parent/zdx"
    _state_row 1 dir-link _sys_telemetry_state_dir "$HOME/objects/private.link"
    _state_row 1 dir-below-link _sys_telemetry_state_dir "$HOME/parent.link/zdx"

    _state_row 0 directory-private _sys_telemetry_state_snapshot "$HOME/objects/private" directory
    _state_row 0 directory-shared _sys_telemetry_state_snapshot "$HOME/objects/shared" directory
    _state_row 1 directory-open _sys_telemetry_state_snapshot "$HOME/objects/open" directory
    _state_row 1 directory-link _sys_telemetry_state_snapshot "$HOME/objects/private.link" directory
    _state_row 1 directory-file _sys_telemetry_state_snapshot "$HOME/objects/stage" directory
    _state_row 1 directory-absent _sys_telemetry_state_snapshot "$HOME/objects/absent" directory
    _state_row 0 lock-private _sys_telemetry_state_snapshot "$HOME/objects/private" private-directory
    _state_row 1 lock-shared _sys_telemetry_state_snapshot "$HOME/objects/shared" private-directory
    _state_row 0 stage-empty _sys_telemetry_state_snapshot "$HOME/objects/stage" stage
    _state_row 0 stage-filled _sys_telemetry_state_snapshot "$HOME/objects/filled" stage
    _state_row 1 stage-readable _sys_telemetry_state_snapshot "$HOME/objects/readable" stage
    _state_row 1 stage-hard-linked _sys_telemetry_state_snapshot "$HOME/objects/linked" stage
    _state_row 1 stage-link _sys_telemetry_state_snapshot "$HOME/objects/stage.link" stage
    _state_row 1 stage-directory _sys_telemetry_state_snapshot "$HOME/objects/private" stage
    _state_row 0 file-private _sys_telemetry_state_snapshot "$HOME/objects/filled" file
    _state_row 1 file-readable _sys_telemetry_state_snapshot "$HOME/objects/readable" file
    _state_row 1 unknown-kind _sys_telemetry_state_snapshot "$HOME/objects/stage" other

    command chmod -- 770 "$HOME" || return 93
    _state_row 1 home-group-writable _sys_telemetry_state_dir "$HOME/.config/zdx"
    command chmod -- 700 "$HOME" || return 94
    command chmod -- 770 "${HOME:h}" || return 95
    _state_row 1 ancestor-group-writable _sys_telemetry_state_dir "$HOME/.config/zdx"
    command chmod -- 700 "${HOME:h}" || return 96
    _state_row 0 dir-private-again _sys_telemetry_state_dir "$HOME/.config/zdx"
  ' > "$TEST_TEMP_DIR/state.tsv" || {
    printf 'the state matrix stopped with status %s\n' "$?"
    return 1
  }
  cat "$TEST_TEMP_DIR/state.tsv"
  [ "$(wc -l < "$TEST_TEMP_DIR/state.tsv")" -eq 32 ]

  local label expected observed with_core without_core
  while IFS=$'\t' read -r label expected observed with_core without_core; do
    [[ "$observed" == "$expected" ]] || { printf 'unexpected status: %s\n' "$label"; return 1; }
    [[ "$with_core" == "$without_core" ]] || { printf 'the copies disagree: %s\n' "$label"; return 2; }
    [[ "$label" != dir-private || "$with_core" == "0 $TELEMETRY_DIR unset" ]] || return 3
  done < "$TEST_TEMP_DIR/state.tsv"
}

@test "sys telemetry integrity: an authorized clear publishes one private empty log and releases the lock" {
  local loader
  chmod -- 755 "$HOME" "$HOME/.config" "$TELEMETRY_DIR"
  for loader in core standalone; do
    telemetry_fixture_log
    chmod -- 644 "$TELEMETRY_LOG"
    telemetry_clear "$loader" --yes
    [ "$status" -eq 0 ]
    [ -f "$TELEMETRY_LOG" ]
    [ ! -L "$TELEMETRY_LOG" ]
    [ ! -s "$TELEMETRY_LOG" ]
    [ "$(file_mode "$TELEMETRY_LOG")" = 600 ]
    [ "$(file_links "$TELEMETRY_LOG")" = 1 ]
    [ "$(file_identity "$TELEMETRY_LOG")" != "$(cat "$TEST_TEMP_DIR/log.identity")" ]
    [ "$(file_mode "$TELEMETRY_DIR")" = 755 ]
    [ ! -e "$TELEMETRY_LOCK" ]
    telemetry_no_stage
    grep -Fq '~/.config/zdx/telemetry.json cleared.' "$HOME/clear.stderr"
    grep -Fq 'Telemetry clear completed: 1 log cleared.' "$HOME/clear.stderr"
  done
}

@test "sys telemetry integrity: a clear that cannot release its lock reports the cleared log and fails" {
  local loader
  printf '#!%s\nexit 1\n' "$BASH" > "$TEST_MOCK_BIN/rmdir"
  chmod -- 755 "$TEST_MOCK_BIN/rmdir"
  for loader in core standalone; do
    rm -rf "$TELEMETRY_LOCK"
    telemetry_fixture_log
    telemetry_clear "$loader" --yes
    [ "$status" -eq 1 ]
    [ -f "$TELEMETRY_LOG" ]
    [ ! -s "$TELEMETRY_LOG" ]
    [ -d "$TELEMETRY_LOCK" ]
    telemetry_no_stage
    # The replacement happened, so its result line comes first; the lock
    # warning follows and no verdict claims a completed clear.
    printf '%s\n' \
      '✔ ~/.config/zdx/telemetry.json cleared.' \
      '⚠ The telemetry lock was left in place: ~/.config/zdx/.telemetry.lock' \
      > "$HOME/clear.expected"
    grep -E '^(✔|⚠) ' "$HOME/clear.stderr" | diff "$HOME/clear.expected" -
    if grep -Fq 'Telemetry clear completed' "$HOME/clear.stderr"; then return 1; fi
  done
}

@test "sys telemetry integrity: clear replaces only the telemetry name of a hard-linked log" {
  telemetry_fixture_log
  ln "$TELEMETRY_LOG" "$HOME/second-name"
  telemetry_clear core --yes
  [ "$status" -eq 0 ]
  [ ! -s "$TELEMETRY_LOG" ]
  [ "$(file_links "$TELEMETRY_LOG")" = 1 ]
  cmp "$TEST_TEMP_DIR/log.before" "$HOME/second-name"
  [ "$(file_identity "$HOME/second-name")" = "$(cat "$TEST_TEMP_DIR/log.identity")" ]
  [ ! -e "$TELEMETRY_LOCK" ]
}

@test "sys telemetry integrity: a held lock stops the clear and is not released by it" {
  local loader lock_identity
  telemetry_fixture_log
  mkdir "$TELEMETRY_LOCK"
  chmod -- 700 "$TELEMETRY_LOCK"
  lock_identity=$(file_identity "$TELEMETRY_LOCK")
  for loader in core standalone; do
    telemetry_clear "$loader" --yes
    [ "$status" -eq 1 ]
    telemetry_log_preserved
    telemetry_no_stage
    [ -d "$TELEMETRY_LOCK" ]
    [ "$(file_identity "$TELEMETRY_LOCK")" = "$lock_identity" ]
    grep -Fq 'Telemetry is busy; try again.' "$HOME/clear.stderr"
    if telemetry_clear_claimed; then return 1; fi
  done
}

@test "sys telemetry integrity: a log below a directory that cannot be searched is not reported empty" {
  [ "$(id -u)" -ne 0 ] || skip "root searches every directory"
  local loader closed arguments
  telemetry_fixture_log
  for loader in core standalone; do
    for closed in "$HOME/.config" "$TELEMETRY_DIR"; do
      for arguments in "--clear --yes" "--clear --dry-run" --dashboard; do
        chmod -- 600 "$closed"
        run run_loader "$loader" "sys-telemetry $arguments"
        chmod -- 700 "$closed"
        printf '%s %s %s: %s\n' "$loader" "${closed##*/}" "$arguments" "$status"
        [ "$status" -eq 1 ]
        [[ "$output" == *"elemetry log"* ]] || return 1
        [[ "$output" != *"already empty"* ]] || return 2
        [[ "$output" != *"No telemetry data"* ]] || return 3
      done
    done
  done
  telemetry_log_preserved

  # Without a log, or without its directory, there is nothing to clear.
  rm "$TELEMETRY_LOG"
  telemetry_clear core --yes
  [ "$status" -eq 0 ]
  rmdir "$TELEMETRY_DIR"
  telemetry_clear standalone --yes
  [ "$status" -eq 0 ]
  grep -Fq 'Telemetry log is already empty.' "$HOME/clear.stderr"
}

# Interpose where the clearer sets the stage mode: the stage and the lock both
# exist, and publication has not been revalidated yet. Every operation and
# pathname below belongs to this test's disposable HOME.
telemetry_clear_race_fixture() {
  case "$HOME" in "$TEST_TEMP_DIR"/*) ;; *) return 90 ;; esac
  export CLEAR_RACE_MODE="$1"
  export CLEAR_RACE_HOOK="$TEST_TEMP_DIR/race-hook.called"
  export CLEAR_RACE_ERROR="$TEST_TEMP_DIR/race-mock.failed"
  export CLEAR_RACE_STAGE="$TEST_TEMP_DIR/race-stage.path"
  export CLEAR_RACE_LOCK_ID="$TEST_TEMP_DIR/race-replacement-lock.identity"
  export CLEAR_RACE_VICTIM="$HOME/victim"
  CLEAR_RACE_REAL_CHMOD=$(command -v chmod)
  CLEAR_RACE_REAL_MV=$(command -v mv)
  CLEAR_RACE_REAL_LN=$(command -v ln)
  CLEAR_RACE_REAL_MKDIR=$(command -v mkdir)
  CLEAR_RACE_REAL_ZSH=$(command -v zsh)
  export CLEAR_RACE_REAL_CHMOD CLEAR_RACE_REAL_MV CLEAR_RACE_REAL_LN
  export CLEAR_RACE_REAL_MKDIR CLEAR_RACE_REAL_ZSH
  telemetry_fixture_log || return 91
  printf '%s\n' victim-sentinel > "$CLEAR_RACE_VICTIM"
  chmod -- 600 "$CLEAR_RACE_VICTIM"
  cat > "$TEST_MOCK_BIN/chmod" <<'SH'
#!/usr/bin/env bash
fail_hook() {
  printf '%s\n' "$1" > "$CLEAR_RACE_ERROR"
  exit 96
}
# Only the clearer's first stage-mode call is the synchronization point.
target="${!#}"
case "$target" in
  "$TELEMETRY_DIR/.telemetry-clear."*) ;;
  *) exec "$CLEAR_RACE_REAL_CHMOD" "$@" ;;
esac
[[ ! -e "$CLEAR_RACE_HOOK" ]] || exec "$CLEAR_RACE_REAL_CHMOD" "$@"
[[ -f "$target" && ! -L "$target" && -d "$TELEMETRY_LOCK" ]] || fail_hook unowned-window
"$CLEAR_RACE_REAL_CHMOD" "$@" || fail_hook real-chmod
printf '%s\n' "$target" > "$CLEAR_RACE_STAGE"
case "$CLEAR_RACE_MODE" in
  write)
    printf '%s\n' unexpected >> "$target" || fail_hook write-stage
    ;;
  stage)
    "$CLEAR_RACE_REAL_MV" -- "$target" "$target.original" || fail_hook move-stage
    "$CLEAR_RACE_REAL_LN" -s -- "$CLEAR_RACE_VICTIM" "$target" || fail_hook link-stage
    ;;
  lock)
    "$CLEAR_RACE_REAL_MV" -- "$TELEMETRY_LOCK" "$HOME/lock.original" || fail_hook move-lock
    "$CLEAR_RACE_REAL_MKDIR" -- "$TELEMETRY_LOCK" || fail_hook replace-lock
    "$CLEAR_RACE_REAL_CHMOD" -- 700 "$TELEMETRY_LOCK" || fail_hook mode-lock
    "$CLEAR_RACE_REAL_ZSH" -f -c '
      emulate -R zsh
      zmodload -F zsh/stat b:zstat || exit 90
      local -A observed=()
      zstat -LH observed -- "$1" || exit 91
      print -r -- "$observed[device]:$observed[inode]"
    ' _ "$TELEMETRY_LOCK" > "$CLEAR_RACE_LOCK_ID" || fail_hook stat-lock
    ;;
  directory)
    # Only the directory is new: the log, the lock and the stage move into it.
    "$CLEAR_RACE_REAL_MV" -- "$TELEMETRY_DIR" "$HOME/directory.original" || fail_hook move-directory
    "$CLEAR_RACE_REAL_MKDIR" -- "$TELEMETRY_DIR" || fail_hook replace-directory
    "$CLEAR_RACE_REAL_CHMOD" -- 700 "$TELEMETRY_DIR" || fail_hook mode-directory
    for name in telemetry.json .telemetry.lock "${target##*/}"; do
      "$CLEAR_RACE_REAL_MV" -- "$HOME/directory.original/$name" "$TELEMETRY_DIR/$name" \
        || fail_hook move-state
    done
    ;;
  writer)
    "$CLEAR_RACE_REAL_ZSH" -f -c '
      emulate -R zsh
      builtin source "$TEST_SUITE_ROOT/functions.zsh" || exit 90
      _log_telemetry "sys:sys-info" 0.001 0
    ' < /dev/null > /dev/null 2>&1
    [[ $? -eq 1 ]] || fail_hook writer-status
    ;;
  *) fail_hook unknown-mode ;;
esac
printf '%s\n' "$CLEAR_RACE_MODE" > "$CLEAR_RACE_HOOK"
exit 0
SH
  "$CLEAR_RACE_REAL_CHMOD" -- 755 "$TEST_MOCK_BIN/chmod"
}

telemetry_clear_race_stage() {
  local stage="" victim_hash=""
  telemetry_clear_race_fixture stage || return 1
  victim_hash=$(sha256_file "$CLEAR_RACE_VICTIM")
  telemetry_clear "$1" --yes || return 2
  [[ -f "$CLEAR_RACE_HOOK" && ! -e "$CLEAR_RACE_ERROR" ]] || return 3
  stage=$(cat "$CLEAR_RACE_STAGE")
  printf 'stage-link=%s log-is-link=%s\n' \
    "$([[ -L "$stage" ]] && printf present || printf missing)" \
    "$([[ -L "$TELEMETRY_LOG" ]] && printf yes || printf no)"
  [[ "$status" -eq 1 ]] || return 4
  # The swapped name is neither published nor removed, and its target is intact.
  telemetry_log_preserved || return 5
  [[ -L "$stage" && "$(readlink "$stage")" == "$CLEAR_RACE_VICTIM" ]] || return 6
  [[ "$(sha256_file "$CLEAR_RACE_VICTIM")" == "$victim_hash" ]] || return 7
  [[ -f "$stage.original" ]] || return 8
  [[ ! -e "$TELEMETRY_LOCK" ]] || return 9
  grep -Fq 'the log was not cleared' "$HOME/clear.stderr" || return 10
  if telemetry_clear_claimed; then return 11; fi
}

telemetry_clear_race_lock() {
  telemetry_clear_race_fixture lock || return 1
  telemetry_clear "$1" --yes || return 2
  [[ -f "$CLEAR_RACE_HOOK" && ! -e "$CLEAR_RACE_ERROR" ]] || return 3
  printf 'replacement-lock=%s\n' \
    "$([[ -d "$TELEMETRY_LOCK" ]] && printf present || printf missing)"
  [[ "$status" -eq 1 ]] || return 4
  # A lock that is no longer the acquired one is not trusted or removed.
  telemetry_log_preserved || return 5
  [[ -d "$TELEMETRY_LOCK" && -d "$HOME/lock.original" ]] || return 6
  [[ "$(file_identity "$TELEMETRY_LOCK")" == "$(cat "$CLEAR_RACE_LOCK_ID")" ]] || return 7
  telemetry_no_stage || return 8
  grep -Fq 'the log was not cleared' "$HOME/clear.stderr" || return 9
  grep -Fq 'telemetry lock was left in place' "$HOME/clear.stderr" || return 10
  if telemetry_clear_claimed; then return 11; fi
}

@test "sys telemetry integrity race: a stage replaced by a link is not published or removed" {
  telemetry_clear_race_stage core
}

@test "sys telemetry integrity race: a replaced stage is refused without the core" {
  telemetry_clear_race_stage standalone
}

@test "sys telemetry integrity race: a stage written in place cannot replace the log" {
  telemetry_clear_race_fixture write
  local loader
  for loader in core standalone; do
    rm -f "$CLEAR_RACE_HOOK"
    telemetry_clear "$loader" --yes
    [[ -f "$CLEAR_RACE_HOOK" && ! -e "$CLEAR_RACE_ERROR" ]]
    telemetry_clear_refused
    grep -Fq 'the log was not cleared' "$HOME/clear.stderr"
  done
}

@test "sys telemetry integrity race: a write during publication prevents a cleared verdict" {
  local loader
  CLEAR_REAL_MV=$(command -v mv)
  export CLEAR_REAL_MV
  cat > "$TEST_MOCK_BIN/mv" <<'SH'
#!/usr/bin/env bash
"$CLEAR_REAL_MV" "$@" || exit $?
[[ "${!#}" == "$TELEMETRY_LOG" ]] || exit 0
printf '%s\n' concurrent >> "$TELEMETRY_LOG"
SH
  chmod -- 755 "$TEST_MOCK_BIN/mv"
  for loader in core standalone; do
    telemetry_fixture_log
    telemetry_clear "$loader" --yes
    [ "$status" -eq 1 ]
    [ "$(cat "$TELEMETRY_LOG")" = concurrent ]
    [ ! -e "$TELEMETRY_LOCK" ]
    telemetry_no_stage
    grep -Fq 'could not be verified' "$HOME/clear.stderr"
    if telemetry_clear_claimed; then return 1; fi
  done
}

@test "sys telemetry integrity race: a replaced lock stops publication and is preserved" {
  telemetry_clear_race_lock core
}

@test "sys telemetry integrity race: a replaced lock is preserved without the core" {
  telemetry_clear_race_lock standalone
}

@test "sys telemetry integrity race: a replaced state directory stops publication and is preserved" {
  local loader
  telemetry_clear_race_fixture directory
  for loader in core standalone; do
    rm -rf "$CLEAR_RACE_HOOK" "$HOME/directory.original" "$TELEMETRY_LOCK"
    telemetry_clear "$loader" --yes
    [ -f "$CLEAR_RACE_HOOK" ]
    [ ! -e "$CLEAR_RACE_ERROR" ]
    [ "$status" -eq 1 ]
    telemetry_log_preserved
    [ -d "$TELEMETRY_LOCK" ]
    [ -f "$(cat "$CLEAR_RACE_STAGE")" ]
    grep -Fq 'the log was not cleared' "$HOME/clear.stderr"
    grep -Fq 'telemetry lock was left in place' "$HOME/clear.stderr"
    if telemetry_clear_claimed; then return 1; fi
  done
}

@test "sys telemetry integrity race: a writer that finds the lock held does not disturb the clear" {
  local loader
  use_test_accounts private
  telemetry_clear_race_fixture writer
  for loader in core standalone; do
    rm -f "$CLEAR_RACE_HOOK"
    telemetry_fixture_log
    chmod -- 770 "$TELEMETRY_DIR"
    telemetry_clear "$loader" --yes
    [ -f "$CLEAR_RACE_HOOK" ]
    [ ! -e "$CLEAR_RACE_ERROR" ]
    # The writer makes the directory private before it asks for the lock.
    [ "$(file_mode "$TELEMETRY_DIR")" = 700 ]
    [ "$status" -eq 0 ]
    [ ! -s "$TELEMETRY_LOG" ]
    [ ! -e "$TELEMETRY_LOCK" ]
    telemetry_no_stage
  done
  run run_zsh '_log_telemetry "sys:sys-info" 0.001 0'
  [ "$status" -eq 0 ]
  [ "$(wc -l < "$TELEMETRY_LOG")" -eq 1 ]
}
