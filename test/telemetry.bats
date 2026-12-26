#!/usr/bin/env bats

setup() {
  TELEMETRY_TEST_PATH="$PATH"
  load test_helper
}

teardown() {
  export PATH="$TELEMETRY_TEST_PATH"
  hash -r
  cleanup_sandbox
}

@test "telemetry: does not log when disabled (default)" {
  run run_zsh "
    builtin cd -- \"\$HOME\" || exit 80
    # Run _timed which is defined in functions.zsh
    _timed 'sys:sys-info' echo 'Hello'

    # Check if telemetry.json was created
    [ ! -f \"\$HOME/.config/zdx/telemetry.json\" ]
  "
  [ "$status" -eq 0 ]
}

@test "telemetry: logs to telemetry.json when enabled" {
  run run_zsh "
    builtin cd -- \"\$HOME\" || exit 80
    export ZDX_TELEMETRY=1
    _timed 'sys:sys-info' true

    [ -f \"\$HOME/.config/zdx/telemetry.json\" ] || exit 31

    # Read the file and verify content
    content=\$(cat \"\$HOME/.config/zdx/telemetry.json\")
    [[ \"\$content\" == *'\"suite\": \"sys\"'* ]] || exit 32
    [[ \"\$content\" == *'\"command\": \"sys-info\"'* ]] || exit 33
    [[ \"\$content\" == *'\"exit_code\": 0'* ]] || exit 34
    [[ \"\$content\" == *'\"duration_ms\":'* ]] || exit 35
    [[ \"\$content\" == *'\"timestamp\":'* ]]
  "
  [ "$status" -eq 0 ]
}

@test "telemetry: infers ownership from registered commands without a suite prefix" {
  run run_zsh "
    builtin cd -- \"\$HOME\" || exit 80
    export ZDX_TELEMETRY=true
    _timed 'dev-run-tests' true

    content=\$(cat \"\$HOME/.config/zdx/telemetry.json\")
    [[ \"\$content\" == *'\"suite\": \"dev\"'* ]] || exit 36
    [[ \"\$content\" == *'\"command\": \"dev-run-tests\"'* ]]
  "
  [ "$status" -eq 0 ]
}

@test "telemetry: _timed reports failures without hiding status or telemetry" {
  run run_zsh '
    builtin cd -- "$HOME" || exit 80
    export NO_COLOR=1
    export ZDX_TELEMETRY=1

    _telemetry_timer_failure() { return 23; }

    _timed "sys:sys-info" true || return 90
    _timed "sys:sys-health" _telemetry_timer_failure
    local timer_rc=$?

    command grep -Fq "\"command\": \"sys-info\"" \
      "$HOME/.config/zdx/telemetry.json" || return 91
    command grep -Fq "\"exit_code\": 0" \
      "$HOME/.config/zdx/telemetry.json" || return 92
    command grep -Fq "\"command\": \"sys-health\"" \
      "$HOME/.config/zdx/telemetry.json" || return 93
    command grep -Fq "\"exit_code\": 23" \
      "$HOME/.config/zdx/telemetry.json" || return 94

    return $timer_rc
  '

  [ "$status" -eq 23 ]
  [[ "$output" == *"sys:sys-info completed in "*"s"* ]]
  [[ "$output" == *"sys:sys-health failed after "*"s (status 23)"* ]]
  [[ "$output" != *"sys:sys-health completed in"* ]]
}

@test "telemetry: _timed distinguishes an explicitly marked partial result" {
  run run_zsh '
    builtin cd -- "$HOME" || exit 80
    export NO_COLOR=1
    _telemetry_partial_result() {
      _zdx_timed_mark_partial || return 90
      return 1
    }

    _timed "sys:update-system" _telemetry_partial_result
  '

  [ "$status" -eq 1 ]
  [[ "$output" == \
    *"sys:update-system completed with partial failures in "*"s (status 1)"* ]]
  [[ "$output" != *"sys:update-system failed after"* ]]
}

@test "telemetry: sys-telemetry --help works" {
  run run_zsh "
    builtin cd -- \"\$HOME\" || exit 80
    sys-telemetry --help
  "
  [ "$status" -eq 0 ]
  [[ "$output" == *"Usage:"* ]]
  [[ "$output" == *"sys-telemetry"* ]]
}

@test "telemetry: sys-telemetry --dashboard warning when empty" {
  run run_zsh "
    builtin cd -- \"\$HOME\" || exit 80
    rm -f \"\$HOME/.config/zdx/telemetry.json\"
    sys-telemetry --dashboard
  "
  [ "$status" -eq 0 ]
  [[ "$output" == *"No telemetry data found"* ]]
}

@test "telemetry: sys-telemetry --dashboard displays stats" {
  run run_zsh "
    builtin cd -- \"\$HOME\" || exit 80
    export ZDX_TELEMETRY=1
    _timed 'sys:sys-info' true
    _timed 'dev:dev-run-tests' true
    _timed 'sys:sys-health' false

    sys-telemetry --dashboard
  "
  [ "$status" -eq 0 ]
  [[ "$output" == *"SUMMARY STATISTICS"* ]]
  [[ "$output" == *"Total Runs:"*3* ]]
  [[ "$output" == *"Successful:"*2* ]]
  [[ "$output" == *"Failed:"*1* ]]
  [[ "$output" == *"Suite Distribution"* ]]
  [[ "$output" == *"sys"* ]]
  [[ "$output" == *"dev"* ]]
  [[ "$output" == *"Recent Executions"* ]]
}

@test "telemetry: sys-telemetry --clear works" {
  run run_zsh "
    builtin cd -- \"\$HOME\" || exit 80
    export ZDX_TELEMETRY=1
    _timed 'sys:sys-info' true
    [ -s \"\$HOME/.config/zdx/telemetry.json\" ] || exit 52

    sys-telemetry --clear --yes
    [ ! -s \"\$HOME/.config/zdx/telemetry.json\" ]
  "
  [ "$status" -eq 0 ]
  [[ "$output" == *"Telemetry clear completed: 1 log cleared."* ]]
}

@test "telemetry: viewing, previewing and clearing the log add no record" {
  run run_zsh '
    builtin cd -- "$HOME" || exit 80
    export ZDX_TELEMETRY=1 ZDX_TELEMETRY_MAX_RECORDS=1
    _timed sys:sys-health true || exit 90
    local log="$HOME/.config/zdx/telemetry.json" option=""
    zmodload -F zsh/stat b:zstat
    local before="$(<"$log")" identity="$(zstat +inode "$log")"
    for option in --dashboard "--clear --dry-run"; do
      zdx sys sys-telemetry ${=option} > /dev/null 2>&1 || exit 91
      [[ "$(<"$log")" == "$before" && "$(zstat +inode "$log")" == "$identity" ]] \
        || exit 92
    done
    zdx sys sys-telemetry --clear --yes > /dev/null 2>&1 || exit 93
    [[ -e "$log" && ! -s "$log" ]] || exit 94
    _timed sys:sys-info true || exit 95
    [[ "$(<"$log")" == *"\"command\": \"sys-info\""* ]]
  '
  [ "$status" -eq 0 ]
}

@test "telemetry: unknown timer labels cannot enter the footer or persisted records" {
  run run_zsh '
    builtin cd -- "$HOME" || exit 80
    export NO_COLOR=1 ZDX_TELEMETRY=1
    _timed "dev:zdx-canary-secret-789" true
    _timed "sys:dev-run-tests" true
    _timed "zdx-canary-suite-789:sys-info" true
    command jq -r ".suite + \":\" + .command" "$HOME/.config/zdx/telemetry.json"
  '
  [ "$status" -eq 0 ]
  [[ "$output" != *zdx-canary-secret-789* ]]
  [[ "$output" != *zdx-canary-suite-789* ]]
  [[ "$output" != *'sys:dev-run-tests'* ]]
  [[ "$output" == *'dev:unknown completed in '* ]]
  [[ "$output" == *'sys:unknown completed in '* ]]
  [[ "$output" == *'unknown:unknown completed in '* ]]
  [ "${lines[${#lines[@]}-3]}" = dev:unknown ]
  [ "${lines[${#lines[@]}-2]}" = sys:unknown ]
  [ "${lines[${#lines[@]}-1]}" = unknown:unknown ]
}

@test "telemetry: direct logger calls use registered ownership and the launcher entrypoint" {
  run run_zsh '
    builtin cd -- "$HOME" || exit 80
    _log_telemetry "sys:dev-run-tests" 0.001 0 || exit 31
    _log_telemetry "update-system" 0.001 0 || exit 32
    _log_telemetry "zdx:zdx-menu" 0.001 0 || exit 33
    _log_telemetry "demo:demo-action" 0.001 0 || exit 34
    command jq -r ".suite + \":\" + .command" "$HOME/.config/zdx/telemetry.json"
  '
  [ "$status" -eq 0 ]
  [ "$output" = $'sys:unknown\nsys:update-system\nzdx:zdx-menu\nunknown:unknown' ]
}

@test "telemetry: a shadowed mktemp cannot intercept writer paths" {
  run run_zsh '
    builtin cd -- "$HOME" || exit 80
    export ZDX_TELEMETRY=1
    mktemp() {
      print -r -- intercepted > "$HOME/intercepted-mktemp"
      return 97
    }
    _timed "sys:sys-info" true || exit 31
    [[ ! -e "$HOME/intercepted-mktemp" ]] || exit 32
    command jq -e ".suite == \"sys\" and .command == \"sys-info\"" \
      "$HOME/.config/zdx/telemetry.json" >/dev/null
  '
  [ "$status" -eq 0 ]
  [ ! -e "$HOME/intercepted-mktemp" ]
}

@test "telemetry: FORCE_FLOAT does not affect persistence or callback options" {
  run run_zsh '
    builtin cd -- "$HOME" || exit 80
    export ZDX_TELEMETRY=1
    _log_telemetry "sys:sys-info" 0.001 0 || exit 31
    setopt force_float
    _telemetry_callback_options() {
      [[ -o force_float ]] || return 78
      typeset -g TELEMETRY_CALLBACK_OPTIONS=preserved
    }
    _timed "sys:sys-health" _telemetry_callback_options || exit 32
    [[ -o force_float && "$TELEMETRY_CALLBACK_OPTIONS" == preserved ]] || exit 33
    command jq -s -e "length == 2 and .[1].command == \"sys-health\"" \
      "$HOME/.config/zdx/telemetry.json" >/dev/null
  '
  [ "$status" -eq 0 ]
  [[ "$output" != *'invalid number of lines'* ]]
}

@test "telemetry: a retained lock produces one warning and keeps command statuses" {
  mkdir -p "$HOME/.config/zdx/.telemetry.lock"
  chmod -- 700 "$HOME/.config" "$HOME/.config/zdx" "$HOME/.config/zdx/.telemetry.lock"
  run run_zsh '
    builtin cd -- "$HOME" || exit 80
    export NO_COLOR=1 ZDX_TELEMETRY=1
    _telemetry_callback_failure() { return 23; }
    _timed "sys:sys-info" true 2> "$HOME/telemetry-ui"
    local first_rc=$?
    _timed "sys:sys-health" _telemetry_callback_failure 2>> "$HOME/telemetry-ui"
    local second_rc=$?
    [[ $first_rc == 0 && $second_rc == 23 ]] || exit 31
    [[ -d "$HOME/.config/zdx/.telemetry.lock" && ! -e "$HOME/.config/zdx/telemetry.json" ]] || exit 32
    command grep -c "Telemetry.*could not be written" "$HOME/telemetry-ui"
  '
  [ "$status" -eq 0 ]
  [ "$output" = 1 ]
  [ -d "$HOME/.config/zdx/.telemetry.lock" ]
  [ ! -e "$HOME/.config/zdx/telemetry.json" ]
}

@test "telemetry: a child of an ALL_EXPORT shell gives its own warning" {
  mkdir -p "$HOME/.config/zdx/.telemetry.lock"
  chmod -- 700 "$HOME/.config" "$HOME/.config/zdx" "$HOME/.config/zdx/.telemetry.lock"
  run run_zsh '
    builtin cd -- "$HOME" || exit 80
    setopt all_export
    ZDX_TELEMETRY=1
    _timed sys:sys-info true 2> "$HOME/parent.err"
    zsh -f -c "
      emulate -R zsh
      source \"\$TEST_SUITE_ROOT/functions.zsh\" || exit 90
      _timed sys:sys-info true
    " 2> "$HOME/child.err" || exit 91
    command grep -c "Telemetry could not be written" "$HOME/parent.err" "$HOME/child.err"
  '
  [ "$status" -eq 0 ]
  [ "$output" = "$HOME/parent.err:1
$HOME/child.err:1" ]
}

@test "telemetry: writable ancestors are refused without permission repair" {
  mkdir -p "$HOME/.config/zdx"
  chmod -- 777 "$HOME/.config"
  chmod -- 700 "$HOME/.config/zdx"
  run run_zsh '_log_telemetry "sys:sys-info" 0.001 0'
  [ "$status" -eq 1 ]
  [ "$(file_mode "$HOME/.config")" = 777 ]
  [ ! -e "$HOME/.config/zdx/telemetry.json" ]
  [ ! -e "$HOME/.config/zdx/.telemetry.lock" ]
}

@test "telemetry: a dangling destination link is refused without replacement" {
  mkdir -p "$HOME/.config/zdx"
  chmod -- 700 "$HOME/.config" "$HOME/.config/zdx"
  ln -s "$HOME/absent-target" "$HOME/.config/zdx/telemetry.json"
  run run_zsh '_log_telemetry "sys:sys-info" 0.001 0'
  [ "$status" -eq 1 ]
  [ -L "$HOME/.config/zdx/telemetry.json" ]
  [ ! -e "$HOME/absent-target" ]
  [ ! -e "$HOME/.config/zdx/.telemetry.lock" ]
}

@test "telemetry: a hard-linked destination is refused without rewriting either name" {
  mkdir -p "$HOME/.config/zdx"
  chmod -- 700 "$HOME/.config" "$HOME/.config/zdx"
  printf 'sentinel\n' > "$HOME/telemetry-victim"
  chmod -- 600 "$HOME/telemetry-victim"
  ln "$HOME/telemetry-victim" "$HOME/.config/zdx/telemetry.json"
  local before_id
  before_id=$(file_identity "$HOME/.config/zdx/telemetry.json")
  run run_zsh '_log_telemetry "sys:sys-info" 0.001 0'
  [ "$status" -eq 1 ]
  [ "$(cat "$HOME/telemetry-victim")" = sentinel ]
  [ "$(file_identity "$HOME/.config/zdx/telemetry.json")" = "$before_id" ]
  [ ! -e "$HOME/.config/zdx/.telemetry.lock" ]
}

@test "telemetry: a writable existing log is refused without changing its mode or data" {
  mkdir -p "$HOME/.config/zdx"
  chmod -- 700 "$HOME/.config" "$HOME/.config/zdx"
  printf 'sentinel\n' > "$HOME/.config/zdx/telemetry.json"
  chmod -- 666 "$HOME/.config/zdx/telemetry.json"
  run run_zsh '_log_telemetry "sys:sys-info" 0.001 0'
  [ "$status" -eq 1 ]
  [ "$(cat "$HOME/.config/zdx/telemetry.json")" = sentinel ]
  [ "$(file_mode "$HOME/.config/zdx/telemetry.json")" = 666 ]
  [ ! -e "$HOME/.config/zdx/.telemetry.lock" ]
}

@test "telemetry: writer calls place the chmod option terminator before every mode" {
  local chmod_bin
  chmod_bin=$(command -v chmod)
  export TELEMETRY_CHMOD_BIN="$chmod_bin"
  cat > "$TEST_MOCK_BIN/chmod" <<'MOCK'
#!/usr/bin/env bash
[[ "${1:-}" = -- ]] || { printf 'missing mode separator\n' >&2; exit 97; }
exec "$TELEMETRY_CHMOD_BIN" "$@"
MOCK
  chmod -- 755 "$TEST_MOCK_BIN/chmod"
  run run_zsh '_log_telemetry "sys:sys-info" 0.001 0'
  [ "$status" -eq 0 ]
  [ -f "$HOME/.config/zdx/telemetry.json" ]
  [ "$(file_mode "$HOME/.config/zdx/telemetry.json")" = 600 ]
}

@test "telemetry: the writer preserves caller regex result parameters" {
  run run_zsh '
    builtin cd -- "$HOME" || exit 80
    typeset MATCH=caller MBEGIN=7 MEND=12
    typeset -a match=(captured) mbegin=(2) mend=(8)
    _log_telemetry "sys:sys-info" 0.001 0 || exit 31
    [[ "$MATCH" == caller && "$MBEGIN" == 7 && "$MEND" == 12 ]] || exit 32
    [[ "${match[1]}" == captured && "${mbegin[1]}" == 2 && "${mend[1]}" == 8 ]]
  '
  [ "$status" -eq 0 ]
}

@test "telemetry: disabled recording still normalizes private timer labels" {
  run run_zsh '
    builtin cd -- "$HOME" || exit 80
    export NO_COLOR=1 ZDX_TELEMETRY=0
    _timed "dev:zdx-canary-disabled-789" true > "$HOME/timer.stdout" 2> "$HOME/timer.stderr"
    local timer_rc=$? ui="$(<"$HOME/timer.stderr")"
    [[ "$timer_rc" == 0 && ! -s "$HOME/timer.stdout" ]] || exit 31
    [[ "$ui" == *"dev:unknown completed in "* && "$ui" != *zdx-canary-disabled-789* ]] || exit 32
    [[ ! -e "$HOME/.config/zdx/telemetry.json" ]]
  '
  [ "$status" -eq 0 ]
}

@test "telemetry: failed writes can recover without repeating the shell warning" {
  mkdir -p "$HOME/.config/zdx/.telemetry.lock"
  chmod -- 700 "$HOME/.config" "$HOME/.config/zdx" "$HOME/.config/zdx/.telemetry.lock"
  run run_zsh '
    builtin cd -- "$HOME" || exit 80
    export NO_COLOR=1 ZDX_TELEMETRY=1
    _telemetry_retry_failure() { return 23; }
    _timed "sys:sys-info" true 2> "$HOME/telemetry-ui"
    local first_rc=$?
    command rmdir -- "$HOME/.config/zdx/.telemetry.lock" || exit 31
    _timed "sys:sys-health" true 2>> "$HOME/telemetry-ui"
    local second_rc=$?
    command mkdir "$HOME/.config/zdx/.telemetry.lock" || exit 32
    _timed "sys:sys-ports" _telemetry_retry_failure 2>> "$HOME/telemetry-ui"
    local third_rc=$?
    [[ "$first_rc" == 0 && "$second_rc" == 0 && "$third_rc" == 23 ]] || exit 33
    command jq -s -e "length == 1 and .[0].command == \"sys-health\"" \
      "$HOME/.config/zdx/telemetry.json" >/dev/null || exit 34
    command grep -c "Telemetry.*could not be written" "$HOME/telemetry-ui"
  '
  [ "$status" -eq 0 ]
  [ "$output" = 1 ]
  [ -d "$HOME/.config/zdx/.telemetry.lock" ]
}

@test "telemetry: persistence failure does not abort successful timing under ERR_EXIT" {
  mkdir -p "$HOME/.config/zdx/.telemetry.lock"
  chmod -- 700 "$HOME/.config" "$HOME/.config/zdx" "$HOME/.config/zdx/.telemetry.lock"
  run run_zsh '
    builtin cd -- "$HOME" || exit 80
    export NO_COLOR=1 ZDX_TELEMETRY=1
    setopt err_exit
    _telemetry_err_exit_callback() {
      [[ -o err_exit ]] || return 78
      print -r -- callback > "$HOME/callback.options"
    }
    # This invocation is deliberately outside if/&&/|| so ERR_EXIT is active.
    _timed "sys:sys-info" _telemetry_err_exit_callback > "$HOME/timer.stdout" 2> "$HOME/timer.stderr"
    print -r -- continued
    [[ -o err_exit && "$(<"$HOME/callback.options")" == callback && ! -s "$HOME/timer.stdout" ]]
  '
  [ "$status" -eq 0 ]
  [ "$output" = continued ]
  [ ! -e "$HOME/.config/zdx/telemetry.json" ]
}

@test "telemetry: unprefixed System commands use their registered owner" {
  run run_zsh '
    builtin cd -- "$HOME" || exit 80
    _log_telemetry "clean-system" 0.001 0 || exit 31
    command jq -r ".suite + \":\" + .command" "$HOME/.config/zdx/telemetry.json"
  '
  [ "$status" -eq 0 ]
  [ "$output" = sys:clean-system ]
}

@test "telemetry: callback results survive changed labels without leaking those labels" {
  run run_zsh '
    builtin cd -- "$HOME" || exit 80
    export NO_COLOR=1 ZDX_TELEMETRY=1
    _telemetry_callback_owned_state() {
      typeset -g REPLY=business-data
      label="dev:zdx-callback-secret-789"
      return 23
    }
    _timed "sys:sys-info" _telemetry_callback_owned_state \
      > "$HOME/timer.stdout" 2> "$HOME/timer.stderr"
    local timer_rc=$? callback_reply="$REPLY" ui="$(<"$HOME/timer.stderr")"
    local record="$(<"$HOME/.config/zdx/telemetry.json")"
    [[ "$timer_rc" == 23 && "$callback_reply" == business-data && ! -s "$HOME/timer.stdout" ]] || exit 31
    [[ "$ui" != *zdx-callback-secret-789* && "$record" != *zdx-callback-secret-789* ]] || exit 32
    [[ "$ui" == *"dev:unknown failed after "*"(status 23)"* ]] || exit 33
    command jq -e ".suite == \"dev\" and .command == \"unknown\" and .exit_code == 23" \
      "$HOME/.config/zdx/telemetry.json" >/dev/null
  '
  [ "$status" -eq 0 ]
}

@test "telemetry: a one-record limit retains only the newest complete record" {
  run run_zsh '
    builtin cd -- "$HOME" || exit 80
    ZDX_TELEMETRY_MAX_RECORDS=1
    _log_telemetry "sys:sys-info" 0.001 0 || exit 31
    _log_telemetry "sys:sys-health" 0.002 23 || exit 32
    command jq -s -e "length == 1 and .[0].command == \"sys-health\" and .[0].exit_code == 23" \
      "$HOME/.config/zdx/telemetry.json" >/dev/null
  '
  [ "$status" -eq 0 ]
  [ ! -e "$HOME/.config/zdx/.telemetry.lock" ]
}

# Interpose at the existing-log read, before publication revalidation. Every
# operation and pathname below belongs to this test's disposable HOME.
_telemetry_race_fixture() {
  case "$HOME" in "$TEST_TEMP_DIR"/*) ;; *) return 90 ;; esac
  TELEMETRY_RACE_LOG="$HOME/.config/zdx/telemetry.json"
  TELEMETRY_RACE_LOCK="$HOME/.config/zdx/.telemetry.lock"
  TELEMETRY_RACE_HOOK="$TEST_TEMP_DIR/read-hook.called"
  TELEMETRY_RACE_ERROR="$TEST_TEMP_DIR/mock.failed"
  TELEMETRY_RACE_STAGE="$TEST_TEMP_DIR/stage.path"
  TELEMETRY_RACE_STATUS="$TEST_TEMP_DIR/writer.status"
  TELEMETRY_RACE_LOCK_ID="$TEST_TEMP_DIR/replacement-lock.identity"
  TELEMETRY_RACE_VICTIM="$HOME/victim"
  TELEMETRY_RACE_REAL_TAIL=$(command -v tail)
  TELEMETRY_RACE_REAL_MKTEMP=$(command -v mktemp)
  TELEMETRY_RACE_REAL_MV=$(command -v mv)
  TELEMETRY_RACE_REAL_MKDIR=$(command -v mkdir)
  TELEMETRY_RACE_REAL_CHMOD=$(command -v chmod)
  TELEMETRY_RACE_REAL_LN=$(command -v ln)
  TELEMETRY_RACE_REAL_ZSH=$(command -v zsh)
  export TELEMETRY_RACE_LOG TELEMETRY_RACE_LOCK TELEMETRY_RACE_HOOK
  export TELEMETRY_RACE_ERROR TELEMETRY_RACE_STAGE TELEMETRY_RACE_STATUS
  export TELEMETRY_RACE_LOCK_ID TELEMETRY_RACE_VICTIM
  export TELEMETRY_RACE_REAL_TAIL TELEMETRY_RACE_REAL_MKTEMP
  export TELEMETRY_RACE_REAL_MV TELEMETRY_RACE_REAL_MKDIR
  export TELEMETRY_RACE_REAL_CHMOD TELEMETRY_RACE_REAL_LN TELEMETRY_RACE_REAL_ZSH
  mkdir -p "$HOME/.config/zdx"
  chmod -- 700 "$HOME/.config" "$HOME/.config/zdx"
  printf '%s\n' '{"suite":"sys","command":"sys-info","duration_ms":1,"exit_code":0,"timestamp":"2026-01-01T00:00:00Z"}' > "$TELEMETRY_RACE_LOG"
  printf '%s\n' '{"suite":"sys","command":"sys-health","duration_ms":777,"exit_code":0,"timestamp":"2026-01-02T00:00:00Z"}' > "$HOME/replacement.log"
  printf '%s\n' victim-sentinel > "$TELEMETRY_RACE_VICTIM"
  chmod -- 600 "$TELEMETRY_RACE_LOG" "$HOME/replacement.log" "$TELEMETRY_RACE_VICTIM"
  cat > "$TEST_MOCK_BIN/mktemp" <<'SH'
#!/usr/bin/env bash
stage=$("$TELEMETRY_RACE_REAL_MKTEMP" "$@") || exit "$?"
case "$stage" in
  "$HOME/.config/zdx/.telemetry."*) printf '%s\n' "$stage" > "$TELEMETRY_RACE_STAGE" ;;
esac
printf '%s\n' "$stage"
SH
  cat > "$TEST_MOCK_BIN/tail" <<'SH'
#!/usr/bin/env bash
fail_hook() {
  printf '%s\n' "$1" > "$TELEMETRY_RACE_ERROR"
  exit 96
}
# A real existing-log read is the observable synchronization point. Other
# calls are transparent, including the writer's subsequent retention reads.
if [[ "${!#}" != "$TELEMETRY_RACE_LOG" || -e "$TELEMETRY_RACE_HOOK" ]]; then
  exec "$TELEMETRY_RACE_REAL_TAIL" "$@"
fi
[[ -s "$TELEMETRY_RACE_STAGE" ]] || fail_hook missing-stage
stage=$(<"$TELEMETRY_RACE_STAGE")
[[ -f "$stage" && -d "$TELEMETRY_RACE_LOCK" ]] || fail_hook unowned-window
case "$TELEMETRY_RACE_MODE" in
  log)
    "$TELEMETRY_RACE_REAL_TAIL" "$@" || fail_hook real-tail
    "$TELEMETRY_RACE_REAL_MV" -- "$TELEMETRY_RACE_LOG" "$HOME/log.original" || fail_hook move-log
    "$TELEMETRY_RACE_REAL_MV" -- "$HOME/replacement.log" "$TELEMETRY_RACE_LOG" || fail_hook replace-log
    printf '%s\n' log > "$TELEMETRY_RACE_HOOK"
    exit 0
    ;;
  stage)
    "$TELEMETRY_RACE_REAL_MV" -- "$stage" "$stage.original" || fail_hook move-stage
    "$TELEMETRY_RACE_REAL_LN" -s -- "$TELEMETRY_RACE_VICTIM" "$stage" || fail_hook link-stage
    printf '%s\n' stage > "$TELEMETRY_RACE_HOOK"
    exit 77
    ;;
  lock)
    "$TELEMETRY_RACE_REAL_MV" -- "$TELEMETRY_RACE_LOCK" "$HOME/lock.original" || fail_hook move-lock
    "$TELEMETRY_RACE_REAL_MKDIR" -- "$TELEMETRY_RACE_LOCK" || fail_hook replace-lock
    "$TELEMETRY_RACE_REAL_CHMOD" -- 700 "$TELEMETRY_RACE_LOCK" || fail_hook mode-lock
    "$TELEMETRY_RACE_REAL_ZSH" -f -c '
      emulate -R zsh
      zmodload -F zsh/stat b:zstat || exit 90
      local -A observed=()
      zstat -LH observed -- "$1" || exit 91
      print -r -- "$observed[device]:$observed[inode]"
    ' _ "$TELEMETRY_RACE_LOCK" > "$TELEMETRY_RACE_LOCK_ID" || fail_hook stat-lock
    printf '%s\n' lock > "$TELEMETRY_RACE_HOOK"
    exit 77
    ;;
  *) fail_hook unknown-mode ;;
esac
SH
  chmod -- 755 "$TEST_MOCK_BIN/mktemp" "$TEST_MOCK_BIN/tail"
}

_telemetry_race_call() {
  run run_zsh '
    cd "$HOME" || exit 90
    _log_telemetry "sys:sys-info" 0.001 0 > "$HOME/writer.out" 2> "$HOME/writer.err"
    writer_rc=$?
    print -r -- "$writer_rc" > "$TELEMETRY_RACE_STATUS"
    [[ ! -s "$HOME/writer.out" ]] || exit 91
  '
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  [ -f "$TELEMETRY_RACE_HOOK" ]
  [ ! -e "$TELEMETRY_RACE_ERROR" ]
}

@test "telemetry race: an existing log replaced during its staged read is preserved" {
  _telemetry_race_fixture
  export TELEMETRY_RACE_MODE=log
  local replacement_hash
  replacement_hash=$(sha256_file "$HOME/replacement.log")
  _telemetry_race_call
  printf 'writer=%s replacement-preserved=%s\n' "$(cat "$TELEMETRY_RACE_STATUS")" \
    "$([ "$(sha256_file "$TELEMETRY_RACE_LOG")" = "$replacement_hash" ] && printf yes || printf no)"
  [ "$(cat "$TELEMETRY_RACE_STATUS")" -eq 1 ]
  [ "$(sha256_file "$TELEMETRY_RACE_LOG")" = "$replacement_hash" ]
  [ -f "$HOME/log.original" ]
  [ ! -e "$TELEMETRY_RACE_LOCK" ]
}

@test "telemetry race: failed staging cleanup preserves a replaced stage link and its victim" {
  _telemetry_race_fixture
  export TELEMETRY_RACE_MODE=stage
  local victim_hash original_hash stage
  victim_hash=$(sha256_file "$TELEMETRY_RACE_VICTIM")
  original_hash=$(sha256_file "$TELEMETRY_RACE_LOG")
  _telemetry_race_call
  stage=$(cat "$TELEMETRY_RACE_STAGE")
  printf 'writer=%s stage-link=%s victim-preserved=%s\n' "$(cat "$TELEMETRY_RACE_STATUS")" \
    "$([ -L "$stage" ] && printf present || printf missing)" \
    "$([ "$(sha256_file "$TELEMETRY_RACE_VICTIM")" = "$victim_hash" ] && printf yes || printf no)"
  [ "$(cat "$TELEMETRY_RACE_STATUS")" -eq 1 ]
  [ -L "$stage" ]
  [ "$(readlink "$stage")" = "$TELEMETRY_RACE_VICTIM" ]
  [ "$(sha256_file "$TELEMETRY_RACE_VICTIM")" = "$victim_hash" ]
  [ "$(sha256_file "$TELEMETRY_RACE_LOG")" = "$original_hash" ]
  [ ! -e "$TELEMETRY_RACE_LOCK" ]
}

@test "telemetry race: failure cleanup preserves an empty replacement of the acquired lock" {
  _telemetry_race_fixture
  export TELEMETRY_RACE_MODE=lock
  local original_hash
  original_hash=$(sha256_file "$TELEMETRY_RACE_LOG")
  _telemetry_race_call
  printf 'writer=%s replacement-lock=%s\n' "$(cat "$TELEMETRY_RACE_STATUS")" \
    "$([ -d "$TELEMETRY_RACE_LOCK" ] && printf present || printf missing)"
  [ "$(cat "$TELEMETRY_RACE_STATUS")" -eq 1 ]
  [ -d "$TELEMETRY_RACE_LOCK" ]
  [ "$(file_identity "$TELEMETRY_RACE_LOCK")" = "$(cat "$TELEMETRY_RACE_LOCK_ID")" ]
  [ -d "$HOME/lock.original" ]
  [ "$(sha256_file "$TELEMETRY_RACE_LOG")" = "$original_hash" ]
}

@test "telemetry: Developer passes host maintenance to the System timer without a second footer" {
  run run_zsh '
    builtin cd -- "$HOME" || exit 80
    export NO_COLOR=1 ZDX_TELEMETRY=1
    builtin source "$ZSH_CUSTOM/functions/dev-menu.zsh" || exit 81
    _toolchain_check() {
      _zdx_ui_heading "Toolchain"
      print -r -- "$#:$1:$2"
      return 143
    }
    sys-menu() {
      [[ "$1" == update-uv-system ]] || return 91
      shift
      _timed sys:update-uv-system _toolchain_check "$@"
    }
    _dev_delegate_sys update-uv-system "" "two words" > "$HOME/out" 2> "$HOME/err"
    (( $? == 143 )) || exit 82
    command jq -s -e "length == 1 and .[0].suite == \"sys\" and .[0].command == \"update-uv-system\" and .[0].exit_code == 143" \
      "$HOME/.config/zdx/telemetry.json" >/dev/null || exit 83
    # Standalone suites can route the same request without core services.
    unfunction _zdx_delegate
    sys-menu() { print -r -- "$#:$1:$2:$3"; return 42; }
    _dev_delegate_sys update-uv-system "" "two words"
    (( $? == 42 ))
  '
  [ "$status" -eq 0 ]
  [ "$output" = '3:update-uv-system::two words' ]
  [ "$(cat "$HOME/out")" = '2::two words' ]
  [ "$(cat "$HOME/err")" = '  ▸ Toolchain' ]
}

# These cases use registered labels and the real logger. Delegation
# creates neither synthetic telemetry nor a parent timer.
@test "telemetry: an untimed parent suppresses its delegated child footer only" {
  run run_zsh '
    builtin cd -- "$HOME" || exit 80
    export NO_COLOR=1 ZDX_TELEMETRY=1
    _delegate_timed_child() { _zdx_ui_heading Child; print -r -- child-data; }
    _zdx_delegate true > "$HOME/out" 2> "$HOME/err" || exit 84
    [[ ! -e "$HOME/.config/zdx/telemetry.json" && ! -s "$HOME/out" && ! -s "$HOME/err" ]] || exit 85
    _zdx_ui_heading Parent > "$HOME/out" 2> "$HOME/err" || exit 81
    _zdx_delegate _timed "sys:sys-info" _delegate_timed_child \
      >> "$HOME/out" 2>> "$HOME/err" || exit 82
    command jq -s -e "length == 1 and .[0].suite == \"sys\" and .[0].command == \"sys-info\" and .[0].exit_code == 0" \
      "$HOME/.config/zdx/telemetry.json" > /dev/null || exit 83
  '
  [ "$status" -eq 0 ]
  [ "$(cat "$HOME/out")" = child-data ]
  [ "$(cat "$HOME/err")" = $'\n════ Parent ════\n\n  ▸ Child' ]
}

@test "telemetry: a timed parent owns one footer and both real timer events" {
  run run_zsh '
    builtin cd -- "$HOME" || exit 80
    export NO_COLOR=1 ZDX_TELEMETRY=1
    _delegate_record_child() { _zdx_ui_heading Child; return 7; }
    _delegate_record_parent() { _zdx_delegate _timed "sys:sys-info" _delegate_record_child; }
    _timed "dev:dev-update-all" _delegate_record_parent > "$HOME/out" 2> "$HOME/err"
    [[ "$?" == 7 && ! -s "$HOME/out" ]] || exit 81
    command jq -s -e "length == 2 and .[0].suite == \"sys\" and .[0].command == \"sys-info\" and .[1].suite == \"dev\" and .[1].command == \"dev-update-all\" and all(.[]; .exit_code == 7)" \
      "$HOME/.config/zdx/telemetry.json" > /dev/null || exit 82
  '
  [ "$status" -eq 0 ]
  [ "$(sed -n '1p' "$HOME/err")" = "  ▸ Child" ]
  [[ "$(sed -n '2p' "$HOME/err")" == "  dev:dev-update-all failed after "*" (status 7)" ]]
  [ "$(wc -l < "$HOME/err")" -eq 2 ]
}

@test "telemetry: nested delegation keeps one actual child event and exact status" {
  run run_zsh '
    builtin cd -- "$HOME" || exit 80
    export NO_COLOR=1 ZDX_TELEMETRY=1
    _delegate_nested_leaf() { _zdx_ui_heading Leaf; return 143; }
    _zdx_delegate _zdx_delegate _timed "sys:sys-info" _delegate_nested_leaf \
      > "$HOME/out" 2> "$HOME/err"
    [[ "$?" == 143 && ! -s "$HOME/out" ]] || exit 81
    (( ! ${+_ZDX_DELEGATION_DEPTH} )) || exit 82
    command jq -s -e "length == 1 and .[0].suite == \"sys\" and .[0].command == \"sys-info\" and .[0].exit_code == 143" \
      "$HOME/.config/zdx/telemetry.json" > /dev/null || exit 83
  '
  [ "$status" -eq 0 ]
  [ "$(cat "$HOME/err")" = "    ▸ Leaf" ]
}

@test "telemetry: aggregate delegation preserves the actual result slot and child event" {
  run run_zsh '
    builtin cd -- "$HOME" || exit 80
    export NO_COLOR=1 ZDX_TELEMETRY=1
    _delegate_aggregate_leaf() {
      _zdx_ui_heading Hidden || return 81
      _zdx_step_report current "already current" || return 82
      return 0
    }
    _zdx_step_exec _zdx_delegate _zdx_delegate _timed "sys:sys-info" _delegate_aggregate_leaf \
      > "$HOME/out" 2> "$HOME/err" || exit 83
    [[ "${reply[1]}" == current && "${reply[2]}" == "already current" ]] || exit 84
    [[ ! -s "$HOME/out" && ! -s "$HOME/err" ]] || exit 85
    command jq -s -e "length == 1 and .[0].suite == \"sys\" and .[0].command == \"sys-info\" and .[0].exit_code == 0" \
      "$HOME/.config/zdx/telemetry.json" > /dev/null || exit 86
  '
  [ "$status" -eq 0 ]
}

@test "telemetry: verbosity does not reveal delegated footers or add events" {
  run run_zsh '
    builtin cd -- "$HOME" || exit 80
    export NO_COLOR=1 ZDX_TELEMETRY=1
    _delegate_verbose_leaf() { _zdx_ui_heading Child; }
    _zdx_delegate _timed "sys:sys-info" _delegate_verbose_leaf > "$HOME/out" 2> "$HOME/plain" || exit 81
    ZDX_VERBOSE=1 _zdx_delegate _timed "sys:sys-info" _delegate_verbose_leaf \
      >> "$HOME/out" 2> "$HOME/verbose" || exit 82
    [[ ! -s "$HOME/out" ]] || exit 83
    command jq -s -e "length == 2 and all(.[]; .suite == \"sys\" and .command == \"sys-info\" and .exit_code == 0)" \
      "$HOME/.config/zdx/telemetry.json" > /dev/null || exit 84
  '
  [ "$status" -eq 0 ]
  [ "$(cat "$HOME/plain")" = "  ▸ Child" ]
  cmp "$HOME/plain" "$HOME/verbose"
}

@test "telemetry: disabled recording stays disabled across delegated timers" {
  run run_zsh '
    builtin cd -- "$HOME" || exit 80
    export NO_COLOR=1
    unset ZDX_TELEMETRY
    _zdx_delegate _timed "sys:sys-info" true > "$HOME/out" 2> "$HOME/err" || exit 81
    [[ ! -e "$HOME/.config/zdx/telemetry.json" && ! -s "$HOME/out" && ! -s "$HOME/err" ]] || exit 82
    _timed "dev:dev-update-all" _zdx_delegate _timed "sys:sys-info" true \
      > "$HOME/out" 2> "$HOME/parent" || exit 83
    [[ ! -e "$HOME/.config/zdx/telemetry.json" && ! -s "$HOME/out" ]] || exit 84
  '
  [ "$status" -eq 0 ]
  [[ "$(cat "$HOME/parent")" == "  dev:dev-update-all completed in "* ]]
  [ "$(wc -l < "$HOME/parent")" -eq 1 ]
}

@test "telemetry: delegation preserves the innermost real timer partial marker" {
  run run_zsh '
    builtin cd -- "$HOME" || exit 80
    export NO_COLOR=1 ZDX_TELEMETRY=1
    _delegate_inner_partial() {
      (( _ZDX_TIMED_DEPTH == 2 && _ZDX_DELEGATION_DEPTH == 1 )) || return 81
      _zdx_timed_mark_partial || return 82
      return 7
    }
    _delegate_outer_unmarked() {
      _zdx_delegate _timed "sys:sys-health" _delegate_inner_partial
    }
    _timed "sys:update-system" _delegate_outer_unmarked > "$HOME/out" 2> "$HOME/err"
    [[ "$?" == 7 && ! -s "$HOME/out" ]] || exit 83
    command jq -s -e "length == 2 and .[0].suite == \"sys\" and .[0].command == \"sys-health\" and .[1].suite == \"sys\" and .[1].command == \"update-system\" and all(.[]; .exit_code == 7)" \
      "$HOME/.config/zdx/telemetry.json" > /dev/null || exit 84
  '
  [ "$status" -eq 0 ]
  [[ "$(cat "$HOME/err")" == "  sys:update-system failed after "*" (status 7)" ]]
  [ "$(wc -l < "$HOME/err")" -eq 1 ]
}

@test "telemetry: a Turkish locale records the command under its own name" {
  use_zsh_locale tr_TR
  run run_zsh "$TEST_ZSH_LOCALE
    builtin cd -- \"\$HOME\" || exit 80
    export ZDX_TELEMETRY=1
    _timed 'sys-info' true
    content=\$(cat \"\$HOME/.config/zdx/telemetry.json\")
    [[ \"\$content\" == *'\"suite\": \"sys\"'* \\
      && \"\$content\" == *'\"command\": \"sys-info\"'* ]] || {
      print -r -- \"\$content\"
      exit 81
    }
  "
  [ "$status" -eq 0 ] || { printf '%s\n' "$output" >&2; false; }
}
