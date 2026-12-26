#!/usr/bin/env bats
# shellcheck disable=SC2016
#
# Core execution services: option parsing in the picker capture and the
# confirmation prompt, the expected-key exception of the picker capture,
# replay of captured output, option state in pipeline capture, the timeout
# service for shell commands, bounded probes and their readers, the
# watchdog's escalation, and the fzf capability checks.

setup() {
  load test_helper
  load core_probe_test_helper
  make_core_probe_path
  export EXEC_REAL_SLEEP
  EXEC_REAL_SLEEP=$(command -v sleep)
  export EXEC_HELPERS="$TEST_TEMP_DIR/exec-helpers.zsh"
  cat > "$EXEC_HELPERS" <<'ZSH'
zmodload zsh/zselect || return 1

# Runs a command in the background and prints "rc=N", or "hung" once it has
# run for ten seconds, so that a call that never returns cannot hold a test.
_exec_bounded() {
  local -i pid=0 attempt=0 rc=0
  "$@" </dev/null >/dev/null 2>&1 &
  pid=$!
  while builtin kill -0 "$pid" 2>/dev/null && (( ++attempt <= 500 )); do
    zselect -t 2
  done
  if builtin kill -0 "$pid" 2>/dev/null; then
    builtin kill -KILL "$pid" 2>/dev/null
    wait "$pid" 2>/dev/null
    print -r -- hung
    return 0
  fi
  wait "$pid"
  rc=$?
  print -r -- "rc=$rc"
}

# Hides timeout and gtimeout from the service's backend check, as on a stock
# macOS host; every other command runs unchanged.
_exec_hide_timeout() {
  whence() {
    if [[ "$1" == -p && "${@[-1]}" == (timeout|gtimeout) ]]; then
      return 1
    fi
    builtin whence "$@"
  }
}

# Prints "stopped" once the process recorded in FILE is gone, polling for up
# to ten seconds, or else "survived" after stopping it.
_exec_process_fate() {
  local pid="" fate=stopped
  local -i attempt=0
  pid=$(<"$1") || return 91
  [[ "$pid" == <-> ]] || return 91
  while builtin kill -0 "$pid" 2>/dev/null && (( ++attempt <= 500 )); do
    zselect -t 2
  done
  if builtin kill -0 "$pid" 2>/dev/null; then
    builtin kill -KILL "$pid" 2>/dev/null
    fate=survived
  fi
  print -r -- "$fate"
}
ZSH
}

teardown() { cleanup_sandbox; }

# A recorder that stands in for GNU timeout: it logs each call and then runs
# the command it was given, so a test sees which commands reached it.
_exec_timeout_recorder() {
  export EXEC_TIMEOUT_CALLS="$TEST_TEMP_DIR/timeout-calls"
  : > "$EXEC_TIMEOUT_CALLS"
  cat > "$TEST_MOCK_BIN/timeout" <<'SH'
#!/usr/bin/env bash
{
  printf 'timeout'
  printf ' %q' "$@"
  printf '\n'
} >> "$EXEC_TIMEOUT_CALLS"
[[ "${1:-}" == -k && "${2:-}" == 2s && "${3:-}" == *s ]] || exit 98
shift 3
exec "$@"
SH
  chmod +x "$TEST_MOCK_BIN/timeout"
  # The executable that a same-named shell function must never yield to.
  cat > "$TEST_MOCK_BIN/_exec_shadowed" <<'SH'
#!/usr/bin/env bash
: > "$HOME/shadowed-executable-ran"
exit 99
SH
  chmod +x "$TEST_MOCK_BIN/_exec_shadowed"
}

# A probed tool that keeps its standard output open in a descendant which
# ignores TERM and outlives the tool by far. The tool records that PID first
# and then waits, so it ends only on a signal.
_exec_lingering_tool() {
  core_probe_program lingering-tool <<'MOCK'
exec 3>&-
( trap '' TERM; exec "$EXEC_REAL_SLEEP" 40 ) </dev/null &
printf '%s\n' "$!" > "$HOME/lingering.pid"
printf 'started\n'
wait
MOCK
}

# A command tree whose root exits on TERM while its child ignores TERM; the
# child closes every inherited stream, so it never holds a test pipe.
_exec_term_ignoring_child_tree() {
  export EXEC_TREE="$TEST_TEMP_DIR/term-ignoring-child.zsh"
  cat > "$EXEC_TREE" <<'ZSH'
emulate -R zsh
zsh -fc 'emulate -R zsh; trap "" TERM; exec sleep 60' </dev/null >/dev/null 2>&1 3>&- &
print -r -- $! > "$HOME/descendant.pid"
wait
ZSH
}

# A command tree whose root waits for a child; both end on TERM.
_exec_plain_tree() {
  export EXEC_TREE="$TEST_TEMP_DIR/plain-tree.zsh"
  cat > "$EXEC_TREE" <<'ZSH'
emulate -R zsh
sleep 60 </dev/null >/dev/null 2>&1 3>&- &
print -r -- $! > "$HOME/descendant.pid"
wait
ZSH
}

@test "execution services: a picker-capture option missing its value is refused instead of looping" {
  run run_zsh '
    source "$EXEC_HELPERS" || exit 90
    _exec_error() { :; }
    _exec_picker() { :; }
    _exec_root() { REPLY="$TMPDIR"; }
    local option=""
    for option in --tag --noun --error --picker --temp-root --max-bytes; do
      print -r -- "$option $(_exec_bounded _zdx_picker_capture --tag exec --noun Exec \
        --error _exec_error --picker _exec_picker --temp-root _exec_root "$option")"
    done
  '
  [ "$status" -eq 0 ]
  [ "$output" = $'--tag rc=2\n--noun rc=2\n--error rc=2\n--picker rc=2\n--temp-root rc=2\n--max-bytes rc=2' ]
}

@test "execution services: a confirmation option missing its value is refused instead of looping" {
  run run_zsh '
    source "$EXEC_HELPERS" || exit 90
    _exec_error() { :; }
    local option=""
    for option in --style --available --error --capture; do
      print -r -- "$option $(_exec_bounded _zdx_confirm_prompt --style line \
        --error _exec_error "$option")"
    done
  '
  [ "$status" -eq 0 ]
  [ "$output" = $'--style rc=3\n--available rc=3\n--error rc=3\n--capture rc=3' ]
}

@test "execution services: a failed expected-key picker counts as no match only for a bare key line" {
  cat > "$TEST_TEMP_DIR/case.zsh" <<'ZSH'
command mkdir -m 700 "$HOME/picker-root" || exit 90
export TMPDIR="$HOME/picker-root"
_exec_error() { print -r -- "error: $1"; }
_exec_picker() { print -rn -- "$PICK_OUTPUT"; return 1; }
capture() {
  _zdx_picker_capture --tag exec --noun Exec --error _exec_error \
    --picker _exec_picker --temp-root _zdx_capture_parent_safe -- "$@" </dev/null
}
PICK_OUTPUT=$'  Run Task|task|Runs it.\n' capture --expect=ctrl-t,ctrl-k
print -r -- "row=$? [$REPLY]"
PICK_OUTPUT=$'\n' capture --expect=ctrl-t,ctrl-k
print -r -- "enter=$? [$REPLY]"
PICK_OUTPUT=$'ctrl-k\n' capture --expect=ctrl-t,ctrl-k
print -r -- "key=$? [$REPLY]"
PICK_OUTPUT=$'ctrl-x\n' capture --expect ctrl-x
print -r -- "separate-value=$? [$REPLY]"
PICK_OUTPUT=$'ctrl-y\n' capture --expect=ctrl-t,ctrl-k
print -r -- "other-key=$? [$REPLY]"
PICK_OUTPUT=$'ctrl-k\n\n' capture --expect=ctrl-t,ctrl-k
print -r -- "extra-line=$? [$REPLY]"
PICK_OUTPUT=ctrl-t capture --expect=ctrl-t,ctrl-k
print -r -- "unterminated=$? [$REPLY]"
PICK_OUTPUT=$'ctrl-t\n' capture --expect=ctrl-t,ctrl-k --expect=ctrl-x
print -r -- "overridden=$? [$REPLY]"
local -a leftovers=("$TMPDIR"/*(N))
print -r -- "leftovers=${#leftovers}"
ZSH
  run run_zsh 'source "$TEST_TEMP_DIR/case.zsh"'
  [ "$status" -eq 0 ]
  [ "$output" = "error: A failed Exec picker returned unexpected data.
row=125 []
enter=1 []
key=1 []
separate-value=1 []
error: A failed Exec picker returned unexpected data.
other-key=125 []
error: A failed Exec picker returned unexpected data.
extra-line=125 []
error: A failed Exec picker returned unexpected data.
unterminated=125 []
error: A failed Exec picker returned unexpected data.
overridden=125 []
leftovers=0" ]
}

@test "execution services: the write-limit status comes from the signal table even when kill is a function" {
  cat > "$TEST_TEMP_DIR/case.zsh" <<'ZSH'
command mkdir -m 700 "$HOME/picker-root" || exit 90
export TMPDIR="$HOME/picker-root"
_exec_error() { print -r -- "error: $1"; }
_exec_picker() {
  limit -s filesize unlimited 2>/dev/null || :
  repeat 64 print -rn -- "${(l:1024::x:)}"
}
# A user function that answers signal-name lookups with a wrong number.
kill() {
  if [[ "${1-}" == -l ]]; then
    print -r -- 0
    return 0
  fi
  builtin kill "$@"
}
_zdx_picker_capture --max-bytes 4096 --write-limit --tag exec --noun Exec \
  --error _exec_error --picker _exec_picker --temp-root _zdx_capture_parent_safe \
  -- </dev/null
print -r -- "status=$? [$REPLY]"
ZSH
  run run_zsh 'source "$TEST_TEMP_DIR/case.zsh"'
  [ "$status" -eq 0 ]
  [ "$output" = "error: The Exec picker output exceeded 4096 bytes.
status=$(( 128 + $(builtin kill -l XFSZ) )) []" ]
}

@test "execution services: replay never shows the partial first line of byte-truncated output" {
  mkdir -m 700 "$HOME/capture-tmp"
  cat > "$TEST_TEMP_DIR/case.zsh" <<'ZSH'
export TMPDIR="$HOME/capture-tmp"
# One sensitive line far longer than the byte bound: its retained suffix no
# longer shows the word that marks it.
_zdx_run_captured "long line" 4096 "" zsh -f -c '
  emulate -R zsh
  print -rn -- "token="
  repeat 10000 print -rn -- A
  print
  exit 3
'
print -r -- "long-line:$?"
# A long line cut by the bound, then two complete lines.
_zdx_run_captured "mixed" 4096 "" zsh -f -c '
  emulate -R zsh
  repeat 8 print -rn -- "${(l:1024::y:)}"
  print
  print -r -- tail-line-1
  print -r -- tail-line-2
  exit 5
'
print -r -- "mixed:$?"
ZSH
  run run_zsh 'source "$TEST_TEMP_DIR/case.zsh"'
  [ "$status" -eq 0 ]
  [[ "$output" == *"long-line:3"* ]]
  [[ "$output" == *"mixed:5"* ]]
  [[ "$output" != *AAAAAAAAAA* ]]
  [[ "$output" != *yyyyyyyyyy* ]]
  [[ "$output" == *"no complete output line (status 3; earlier output truncated)"* ]]
  [[ "$output" == *"output (status 5, last 2 lines; earlier output truncated):"* ]]
  [[ "$output" == *"│ tail-line-1"* ]]
  [[ "$output" == *"│ tail-line-2"* ]]
  [ -z "$(find "$HOME/capture-tmp" -mindepth 1 -print -quit)" ]
}

@test "execution services: a byte boundary on a newline preserves a complete first record" {
  run run_zsh '
    emit_window() {
      [[ "$1" == exact ]] || print -r -- removed
      # 4080 bytes plus a newline, then a 15-byte unterminated record.
      print -r -- "${(l:4080::w:)}"
      print -rn -- last-record-end
      return 7
    }
    local service="" mode="" rc=0
    for service in _zdx_run_captured _zdx_run_captured_here; do
      for mode in exact truncated; do
        "$service" boundary 4096 2 emit_window "$mode" \
          > "$HOME/$service-$mode.out" 2> "$HOME/$service-$mode.err"
        rc=$?
        (( rc == 7 )) || exit 31
      done
    done
  '
  [ "$status" -eq 0 ]
  local service mode report
  for service in _zdx_run_captured _zdx_run_captured_here; do
    for mode in exact truncated; do
      [ ! -s "$HOME/$service-$mode.out" ]
      report=$(< "$HOME/$service-$mode.err")
      [[ "$report" == *"│ wwwwwwwwww"* ]]
      [[ "$report" == *"│ last-record-end"* ]]
      [[ "$report" != *removed* ]]
      if [[ "$mode" == truncated ]]; then
        [[ "$report" == *"earlier output truncated"* ]]
      else
        [[ "$report" != *"earlier output truncated"* ]]
      fi
    done
  done
}

@test "execution services: a carriage return cannot hide a credential marker from replay" {
  run run_zsh '
    emit_sensitive_progress() {
      printf "token=\rhidden-progress-value\n"
      return 8
    }
    _zdx_run_captured progress 4096 1 emit_sensitive_progress \
      > "$HOME/out" 2> "$HOME/err"
  '
  [ "$status" -eq 8 ]
  [ ! -s "$HOME/out" ]
  grep -Fq '[redacted potentially sensitive output]' "$HOME/err"
  ! grep -Fq hidden-progress-value "$HOME/err" || false
}

@test "execution services: a late append cannot move the verified replay boundary" {
  run run_zsh '
    emit_changing_log() {
      print -r -- initial
      # A writer holding the log can append after replay has sampled its
      # size. Arrange that interleaving without a wall-clock race.
      zstat() {
        builtin zstat "$@" || return $?
        if [[ ! -e "$HOME/appended" ]]; then
          : > "$HOME/appended"
          print -r -- "token=${(l:8192::q:)}" >> "$_zdx_cap_log"
        fi
        return 0
      }
      return 9
    }
    _zdx_run_captured_here changing 4096 2 emit_changing_log \
      > "$HOME/out" 2> "$HOME/err"
  '
  [ "$status" -eq 9 ]
  [ -e "$HOME/appended" ]
  [ ! -s "$HOME/out" ]
  ! grep -Fq qqqqqqqqqq "$HOME/err" || false
  grep -Fq 'Captured output could not be verified' "$HOME/err"
  [ -z "$(ls -A "$TMPDIR")" ]
}

@test "execution services: in-shell replay reads back only the final byte window" {
  mkdir -m 700 "$HOME/capture-tmp"
  cat > "$TEST_TEMP_DIR/case.zsh" <<'ZSH'
export TMPDIR="$HOME/capture-tmp"
# Five MiB on one line: only its final 4096 bytes may be read back, and they
# are a fragment.
_zdx_run_captured_here "huge line" 4096 "" zsh -f -c '
  emulate -R zsh
  print -rn -- BEGIN
  repeat 5120 print -rn -- "${(l:1024::x:)}"
  print -r -- END
  exit 4
'
print -r -- "huge:$?"
_zdx_run_captured_here "small" 4096 "" zsh -f -c '
  emulate -R zsh
  print -r -- first-line
  print -r -- second-line
  exit 6
'
print -r -- "small:$?"
ZSH
  run run_zsh 'source "$TEST_TEMP_DIR/case.zsh"'
  [ "$status" -eq 0 ]
  [[ "$output" == *"huge:4"* ]]
  [[ "$output" == *"small:6"* ]]
  [[ "$output" != *BEGIN* ]]
  [[ "$output" != *xxxxxxxxxx* ]]
  [[ "$output" == *"no complete output line (status 4; earlier output truncated)"* ]]
  [[ "$output" == *"output (status 6, last 2 lines):"* ]]
  [[ "$output" == *"│ first-line"* ]]
  [[ "$output" == *"│ second-line"* ]]
  [ -z "$(find "$HOME/capture-tmp" -mindepth 1 -print -quit)" ]
}

@test "execution services: pipeline capture runs the command with the caller's pipefail" {
  mkdir -m 700 "$HOME/capture-tmp"
  run run_zsh '
    export TMPDIR="$HOME/capture-tmp"
    _exec_masked_failure() { false | true; }
    setopt pipe_fail
    _exec_masked_failure; print -r -- "direct:$?"
    _zdx_run_captured "masked failure" "" "" _exec_masked_failure
    print -r -- "captured:$?"
    [[ -o pipe_fail ]] && print -r -- caller-kept
    ZDX_VERBOSE=1 _zdx_run_captured "masked failure" "" "" _exec_masked_failure
    print -r -- "verbose:$?"
    unsetopt pipe_fail
    _zdx_run_captured "masked failure" "" "" _exec_masked_failure
    print -r -- "without:$?"
  '
  [ "$status" -eq 0 ]
  [[ "$output" == *"direct:1"* ]]
  [[ "$output" == *"captured:1"* ]]
  [[ "$output" == *"caller-kept"* ]]
  [[ "$output" == *"verbose:1"* ]]
  [[ "$output" == *"without:0"* ]]
  [ -z "$(find "$HOME/capture-tmp" -mindepth 1 -print -quit)" ]
}

@test "execution services: a shell function or builtin keeps its definition under a timeout backend" {
  _exec_timeout_recorder
  run run_zsh '
    _exec_shadowed() { print -r -- "function:$*"; return 7; }
    _exec_slow() { sleep 30 </dev/null >/dev/null 2>&1 3>&-; }
    _zdx_run_with_timeout 5 _exec_shadowed one two; print -r -- "function-rc=$?"
    _zdx_run_with_timeout 5 print -r -- builtin-ran; print -r -- "builtin-rc=$?"
    _zdx_run_with_timeout 5 env true; print -r -- "external-rc=$?"
    _zdx_run_with_timeout 1 _exec_slow; print -r -- "slow-rc=$?"
  '
  [ "$status" -eq 0 ]
  [ "$output" = $'function:one two\nfunction-rc=7\nbuiltin-ran\nbuiltin-rc=0\nexternal-rc=0\nslow-rc=124' ]
  [ "$(cat "$EXEC_TIMEOUT_CALLS")" = "timeout -k 2s 5s env true" ]
  [ ! -e "$HOME/shadowed-executable-ran" ]
  [ -z "$(ls -A "$TMPDIR")" ]
}

@test "execution services: the standalone System timeout keeps a shell function command" {
  _exec_timeout_recorder
  run zsh -f -c '
    emulate -R zsh
    source "$1/functions/sys-menu.zsh" || exit 90
    (( ! ${+functions[_zdx_run_with_timeout]} )) || exit 91
    _exec_shadowed() { print -r -- "function:$*"; return 7; }
    _exec_slow() { sleep 30 </dev/null >/dev/null 2>&1 3>&-; }
    _sys_run_with_timeout 5 _exec_shadowed one two; print -r -- "function-rc=$?"
    _sys_run_with_timeout 5 print -r -- builtin-ran; print -r -- "builtin-rc=$?"
    _sys_run_with_timeout 5 env true; print -r -- "external-rc=$?"
    _sys_run_with_timeout 1 _exec_slow; print -r -- "slow-rc=$?"
  ' _ "$TEST_SUITE_ROOT" </dev/null
  [ "$status" -eq 0 ]
  [ "$output" = $'function:one two\nfunction-rc=7\nbuiltin-ran\nbuiltin-rc=0\nexternal-rc=0\nslow-rc=124' ]
  [ "$(cat "$EXEC_TIMEOUT_CALLS")" = "timeout -k 2s 5s env true" ]
  [ ! -e "$HOME/shadowed-executable-ran" ]
  [ -z "$(ls -A "$TMPDIR")" ]
}

@test "execution services: a probe returns at its deadline while a descendant holds its output" {
  _zdx_test_prepare_monotonic_clock
  _exec_lingering_tool
  run run_zsh '
    source "$TEST_MONOTONIC_CLOCK_FILE" || exit 90
    local started="" ended="" out=""
    local -i rc=0
    started=$(_zdx_test_monotonic_ns) || exit 91
    out=$(_zdx_probe_tool 1 "$CORE_PROBE_BIN/lingering-tool") || rc=$?
    ended=$(_zdx_test_monotonic_ns) || exit 92
    builtin kill -KILL "$(<"$HOME/lingering.pid")" 2>/dev/null
    print -r -- "rc=$rc returned-before-descendant=$(( ended - started < 20000000000 ))"
  '
  [ "$status" -eq 0 ]
  [ "$output" = "rc=124 returned-before-descendant=1" ]
  [ -z "$(ls -A "$TMPDIR")" ]
}

@test "execution services: a probe through the watchdog returns at its deadline and stops a lingering descendant" {
  _zdx_test_prepare_monotonic_clock
  _exec_lingering_tool
  run run_core_probe_zsh '
    source "$EXEC_HELPERS" || exit 89
    source "$TEST_MONOTONIC_CLOCK_FILE" || exit 90
    local started="" ended="" out=""
    local -i rc=0
    started=$(_zdx_test_monotonic_ns) || exit 91
    out=$(_zdx_probe_tool 1 "$CORE_PROBE_BIN/lingering-tool") || rc=$?
    ended=$(_zdx_test_monotonic_ns) || exit 92
    print -r -- "rc=$rc returned-before-descendant=$(( ended - started < 20000000000 ))" \
      "descendant=$(_exec_process_fate "$HOME/lingering.pid")"
  '
  [ "$status" -eq 0 ]
  [ "$output" = "rc=124 returned-before-descendant=1 descendant=stopped" ]
  [ -z "$(ls -A "$TMPDIR")" ]
}

@test "execution services: probe output is forwarded byte for byte without a staging leftover" {
  export EXEC_PRINTF
  EXEC_PRINTF=$(type -P printf)
  run run_core_probe_zsh '
    _zdx_probe_tool 3 "$EXEC_PRINTF" "a\\000b\\n\\n" > "$HOME/probe.out"
    print -r -- "rc=$?"
    # $(<file) is read by Zsh itself; it drops only the trailing newlines.
    [[ "$(<"$HOME/probe.out")" == $'"'"'a\0b'"'"' ]] && print -r -- same-bytes
  '
  [ "$status" -eq 0 ]
  [ "$output" = $'rc=0\nsame-bytes' ]
  [ "$(file_size "$HOME/probe.out")" -eq 5 ]
  [ -z "$(ls -A "$TMPDIR")" ]
}

@test "execution services: probes refuse a response one byte past the limit without leaking a prefix" {
  core_probe_program emit-bytes <<'MOCK'
printf '%01048576d' 1
if [[ "$1" == overflow ]]; then printf x; fi
MOCK
  run run_core_probe_zsh '
    _zdx_probe_tool 5 "$CORE_PROBE_BIN/emit-bytes" exact \
      > "$HOME/exact.out" 2> "$HOME/exact.err" || exit 91
    _zdx_probe_tool 5 "$CORE_PROBE_BIN/emit-bytes" overflow \
      > "$HOME/overflow.out" 2> "$HOME/overflow.err"
  '
  [ "$status" -eq 125 ]
  [ "$(file_size "$HOME/exact.out")" -eq 1048576 ]
  [ ! -s "$HOME/exact.err" ]
  [ ! -s "$HOME/overflow.out" ]
  [ ! -s "$HOME/overflow.err" ]
  [ -z "$(ls -A "$TMPDIR")" ]
}

@test "execution services: a probe returns the status of a program that a signal key ended" {
  core_probe_program exit-with <<'MOCK'
exit "$1"
MOCK
  run run_core_probe_zsh '
    local code=""
    for code in 0 7 130 131 143; do
      _zdx_probe_tool 5 "$CORE_PROBE_BIN/exit-with" "$code"
      print -r -- "$code=$?"
    done
  '
  [ "$status" -eq 0 ]
  [ "$output" = $'0=0\n7=7\n130=130\n131=131\n143=143' ]
}

@test "execution services: a probe never runs a function named like its program" {
  run run_zsh '
    local true_path=""
    true_path=$(whence -p true) || exit 90
    functions[$true_path]="print -r -- shadow > \"\$HOME/shadow-ran\"; return 0"
    _zdx_probe_tool 3 "$true_path"
    print -r -- "rc=$?"
  '
  [ "$status" -eq 0 ]
  [ "$output" = "rc=125" ]
  [ ! -e "$HOME/shadow-ran" ]
}

@test "execution services: a fired watchdog still stops a descendant that ignores TERM after the command exits" {
  _exec_term_ignoring_child_tree
  run run_zsh '
    source "$EXEC_HELPERS" || exit 90
    _exec_hide_timeout
    _zdx_run_with_timeout 3 zsh -f "$EXEC_TREE"
    print -r -- "rc=$? descendant=$(_exec_process_fate "$HOME/descendant.pid")"
  '
  [ "$status" -eq 0 ]
  [ "$output" = "rc=124 descendant=stopped" ]
  [ -z "$(ls -A "$TMPDIR")" ]
}

@test "execution services: the watchdog finds descendants under the caller's IFS" {
  _exec_plain_tree
  run run_zsh '
    source "$EXEC_HELPERS" || exit 90
    _exec_hide_timeout
    () {
      local IFS=:
      _zdx_run_with_timeout 3 zsh -f "$EXEC_TREE"
      print -r -- "rc=$?"
    }
    print -r -- "descendant=$(_exec_process_fate "$HOME/descendant.pid")"
  '
  [ "$status" -eq 0 ]
  [ "$output" = $'rc=124\ndescendant=stopped' ]
  [ -z "$(ls -A "$TMPDIR")" ]
}

@test "execution services: a stalled fzf capability check is bounded, counts as unsupported and is not repeated" {
  _zdx_test_prepare_monotonic_clock
  export EXEC_FZF_PROBES="$TEST_TEMP_DIR/fzf-probes"
  cat > "$TEST_MOCK_BIN/fzf" <<'SH'
#!/usr/bin/env bash
exec 3>&-
for arg in "$@"; do
  if [[ "$arg" == --filter=probe ]]; then
    printf '%s\n' "$*" >> "$EXEC_FZF_PROBES"
    exec "$EXEC_REAL_SLEEP" 30
  fi
done
cat > /dev/null
exit 130
SH
  chmod +x "$TEST_MOCK_BIN/fzf"
  run run_zsh '
    source "$TEST_MONOTONIC_CLOCK_FILE" || exit 90
    # A shell function of the same name is never the probed program.
    fzf() { : > "$HOME/fzf-function-ran"; return 0; }
    export ZDX_FZF_START_ROW=auto ZDX_FZF_TEMPLATES=auto
    local -a rows=("── One ──|:|First." "  Run Task|task|Runs it.")
    local started="" checked="" ended="" REPLY=stale
    started=$(_zdx_test_monotonic_ns) || exit 91
    _zdx_fzf_start_row_option "${rows[@]}" && exit 31
    [[ -z "$REPLY" ]] || exit 32
    checked=$(_zdx_test_monotonic_ns) || exit 92
    _zdx_fzf_start_row_option "${rows[@]}" && exit 33
    _zdx_fzf_nth_template_option --with-nth=1 && exit 34
    [[ -z "$REPLY" ]] || exit 35
    _zdx_fzf_nth_template_option --with-nth=1 && exit 36
    ended=$(_zdx_test_monotonic_ns) || exit 93
    print -r -- "first-bounded=$(( checked - started < 15000000000 ))" \
      "all-bounded=$(( ended - started < 30000000000 ))"
  '
  [ "$status" -eq 0 ]
  [ "$output" = "first-bounded=1 all-bounded=1" ]
  [ ! -e "$HOME/fzf-function-ran" ]
  # One check per capability and executable, including the timed-out ones.
  [ "$(wc -l < "$EXEC_FZF_PROBES")" -eq 2 ]
  grep -Fq -- '--bind=load:pos(1),change:first --filter=probe' "$EXEC_FZF_PROBES"
  grep -Fq -- '--with-nth={1} --filter=probe' "$EXEC_FZF_PROBES"
}

@test "execution services: each fzf executable is checked once while PATH alternates between two" {
  mkdir "$HOME/second"
  cp "$TEST_MOCK_BIN/fzf" "$HOME/second/"
  export MOCK_FZF_MODE=response MOCK_FZF_RESPONSE=probe
  run run_zsh '
    export ZDX_FZF_TEMPLATES=auto ZDX_FZF_START_ROW=auto
    local original="$PATH" directory="" REPLY=""
    for directory in "$TEST_MOCK_BIN" "$HOME/second" "$TEST_MOCK_BIN" "$HOME/second"; do
      PATH="$directory:$original"
      _zdx_fzf_nth_template_option --with-nth=1 || exit 31
      _zdx_fzf_start_row_option "── One ──|:|First." "  Run Task|task|Runs it." || exit 32
    done
  '
  [ "$status" -eq 0 ]
  # Two capabilities for each of the two executables.
  [ "$(grep -c -- '--filter=probe' "$MOCK_FZF_ARGS_FILE")" -eq 4 ]
}

@test "execution services: the field-template answer survives write-limited pickers" {
  export EXEC_FZF_PROBES="$TEST_TEMP_DIR/fzf-probes"
  export EXEC_FZF_ARGS="$TEST_TEMP_DIR/fzf-args"
  cat > "$TEST_MOCK_BIN/fzf" <<'SH'
#!/usr/bin/env bash
for arg in "$@"; do
  if [[ "$arg" == --filter=probe ]]; then
    printf '%s\n' "$*" >> "$EXEC_FZF_PROBES"
    cat
    exit 0
  fi
done
printf '%s\n' "$@" >> "$EXEC_FZF_ARGS"
cat > /dev/null
exit 130
SH
  chmod +x "$TEST_MOCK_BIN/fzf"
  run run_zsh '
    source "$ZSH_CUSTOM/functions/dev-menu.zsh" || exit 90
    export ZDX_FZF_TEMPLATES=auto
    _dev_fzf_capture --prompt=one </dev/null; print -r -- "first=$?"
    _dev_fzf_capture --prompt=two </dev/null; print -r -- "second=$?"
  '
  [ "$status" -eq 0 ]
  [ "$output" = $'first=130\nsecond=130' ]
  [ "$(wc -l < "$EXEC_FZF_PROBES")" -eq 1 ]
  [ "$(grep -Fxc -- '--with-nth={1}' "$EXEC_FZF_ARGS")" -eq 2 ]
}

# --- Zsh without sysopen's nonblock option ------------------------------------

# Zsh before 5.9 rejects the option and leaves the file closed.
_exec_zsh_without_nonblock='
    ZSH_VERSION=5.8.1
    zmodload -F zsh/system b:sysopen || return 90
    sysopen() {
      if [[ "$*" == *nonblock* ]]; then
        print -u2 -r -- "sysopen: unsupported option: nonblock"
        return 1
      fi
      builtin sysopen "$@"
    }
    source "$ZSH_CUSTOM/functions.zsh" || return 91
    source "$ZSH_CUSTOM/functions/sys-common.zsh" || return 92
    source "$ZSH_CUSTOM/functions/dev-menu.zsh" || return 93
'

@test "core execution services: file reads and the watchdog work on a Zsh without nonblock" {
  mkdir -p "$HOME/project"
  printf '3.14\n' > "$HOME/project/.python-version"
  chmod -- 600 "$HOME/project/.python-version"
  # The run starts without the core, so this version is the first to load it.
  run zsh -f -c '
    emulate -R zsh
    ZSH_CUSTOM="$1"
    source "$EXEC_HELPERS" || exit 94
    '"$_exec_zsh_without_nonblock"'
    print -r -- "$_ZDX_OPEN_OPTIONS $_SYS_OPEN_OPTIONS $_DEV_OPEN_OPTIONS"
    cd "$HOME/project" || exit 95
    _dev_read_python_pin && print -r -- "pin=$REPLY"
    _dev_file_checksum "$HOME/project/.python-version" pin private
    print -r -- "checksum=$?"
    _exec_hide_timeout
    slow() { "$EXEC_REAL_SLEEP" 30; }
    _zdx_run_with_timeout 1 slow 2>/dev/null
    print -r -- "core watchdog=$?"
    unfunction _zdx_run_with_timeout
    _sys_run_with_timeout 1 slow 2>/dev/null
    print -r -- "system watchdog=$?"
  ' _ "$TEST_SUITE_ROOT"
  [ "$status" -eq 0 ]
  [ "$output" = "nofollow,cloexec nofollow,cloexec nofollow,cloexec"$'\n'"pin=3.14"$'\n'"checksum=0"$'\n'"core watchdog=124"$'\n'"system watchdog=124" ]
}

@test "core execution services: a FIFO never blocks a read on a Zsh without nonblock" {
  mkfifo "$HOME/pipe"
  run zsh -f -c '
    emulate -R zsh
    ZSH_CUSTOM="$1"
    source "$EXEC_HELPERS" || exit 94
    '"$_exec_zsh_without_nonblock"'
    zmodload -F zsh/stat b:zstat || exit 95
    print -r -- "tflint $(_exec_bounded _dev_tflint_config_snapshot "$HOME/pipe")"
    print -r -- "appledouble $(_exec_bounded _dev_clean_appledouble "$HOME/pipe")"
    print -r -- "pin $(_exec_bounded _dev_read_python_pin "$HOME/pipe")"
  ' _ "$TEST_SUITE_ROOT"
  [ "$status" -eq 0 ]
  [ "$output" = $'tflint rc=1\nappledouble rc=1\npin rc=1' ]
}

@test "core execution services: a FIFO in place of the captured log never blocks its replay" {
  run zsh -f -c '
    emulate -R zsh
    ZSH_CUSTOM="$1"
    source "$EXEC_HELPERS" || exit 94
    '"$_exec_zsh_without_nonblock"'
    replaced() {
      command mv -- "$_zdx_cap_log" "$_zdx_cap_log.old" && mkfifo "$_zdx_cap_log"
      return 7
    }
    print -r -- "replay $(_exec_bounded _zdx_run_captured_here demo 4096 5 replaced)"
  ' _ "$TEST_SUITE_ROOT"
  [ "$status" -eq 0 ]
  [ "$output" = "replay rc=7" ]
}

@test "core execution services: every picker capture reads its result without waiting on this Zsh" {
  run run_zsh '
    zmodload -F zsh/system b:sysopen || exit 90
    local expected=nofollow,cloexec copy=""
    [[ "$ZSH_VERSION" != (5.<9->*|<6->.*) ]] || expected+=",nonblock"
    sysopen() { print -r -- "$1 $3" >> "$HOME/$copy.opens"; builtin sysopen "$@"; }
    _exec_error() { print -ru2 -- "$*"; }
    _exec_picker() { print -r -- chosen; }
    _exec_root() { REPLY="$TMPDIR"; }
    for copy in _zdx_picker_capture _zdx_menu_picker_capture _sys_picker_capture _dev_picker_capture; do
      "$copy" --tag exec --noun Exec --error _exec_error --picker _exec_picker \
        --temp-root _exec_root -- || exit 91
      [[ "$REPLY" == chosen ]] || exit 92
      # The picker inherits the write end, which has to keep blocking mode.
      [[ "$(<"$HOME/$copy.opens")" == "-w nofollow,cloexec"$'"'"'\n'"'"'"-r $expected" ]] \
        || { print -r -- "$copy: $(<"$HOME/$copy.opens")"; exit 93; }
    done
  '
  [ "$status" -eq 0 ] || { printf '%s\n' "$output" >&2; false; }
}

@test "core execution services: only the version check names nonblock" {
  local source_file line
  cd "$TEST_SUITE_ROOT" || return 1
  while IFS=: read -r source_file line; do
    [[ "$line" == *'5.<9->*|<6->.*) ]] || '*'+=,nonblock' || "$line" == '#'* || "$line" == '  # '* ]] \
      || { printf 'literal option in %s: %s\n' "$source_file" "$line"; return 1; }
  done < <(grep -r nonblock functions.zsh functions scripts agent-tools zdx-suite.plugin.zsh)
}
