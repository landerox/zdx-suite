#!/usr/bin/env bats
# shellcheck disable=SC2016
#
# Exercise the real Zsh watchdog when no external timeout is available.

setup() {
  load test_helper
  load core_probe_test_helper
  load core_probe_runtime_control_test_helper
  runtime_control_setup
}

teardown() { cleanup_sandbox; }

@test "core probe runtime controls: a timeout that exists only as a shell function is never run and the owned watchdog stops the slow tool" {
  runtime_control_slow_tool
  run "$RUNTIME_CONTROL_REAL_ZSH" -f -c '
    emulate -R zsh
    builtin source "$1/functions.zsh" || exit 90
    path=("$CORE_PROBE_BIN")
    rehash
    whence -p -- timeout >/dev/null 2>&1 && exit 31
    whence -p -- gtimeout >/dev/null 2>&1 && exit 32
    timeout() { print -r -- timeout >> "$HOME/runtime-backend-function-ran"; return 97; }
    gtimeout() { print -r -- gtimeout >> "$HOME/runtime-backend-function-ran"; return 97; }
    local original_watchdog="${functions[_zdx_timeout_watchdog]}"
    functions[_runtime_control_real_watchdog]="$original_watchdog"
    _zdx_timeout_watchdog() {
      printf "%s\0" "$@" >> "$HOME/runtime-watchdog.argv"
      _runtime_control_real_watchdog "$@"
    }
    functions[_runtime_control_real_service]="${functions[_zdx_run_with_timeout]}"
    _zdx_run_with_timeout() {
      print -r -- called >> "$HOME/runtime-generic-service-ran"
      _runtime_control_real_service "$@"
    }
    exec < "$HOME/runtime-control.stdin" || exit 33
    local -i probe_rc=0
    _zdx_probe_tool 5 "$CORE_PROBE_BIN/slow-tool" --version >"$HOME/runtime-probe.stdout" \
      2>"$HOME/runtime-probe.stderr" || probe_rc=$?
    (( probe_rc == 124 )) || exit 34
    [[ ! -s "$HOME/runtime-probe.stdout" && -s "$HOME/runtime-tool-started.json" \
      && ! -e "$HOME/runtime-backend-function-ran" && ! -e "$HOME/runtime-generic-service-ran" ]] || exit 35
    local unread=""
    IFS= read -r unread || exit 36
    [[ "$unread" == "Caller input remains unread by the bounded probe." \
      && "${functions[_runtime_control_real_watchdog]}" == "$original_watchdog" ]] || exit 37
    local raw="$(<"$HOME/runtime-watchdog.argv")" nul="${(#):-0}"
    [[ "$raw" == "5${nul}${CORE_PROBE_BIN}/slow-tool${nul}--version${nul}" ]] || exit 38
    # Observe beyond the eight-second deadline that this child recorded. No
    # stale-PID signal or broad cleanup substitutes for this observation.
    "$RUNTIME_CONTROL_REAL_PYTHON" -B -I "$HOME/observe-tool-window.py" \
      "$CORE_PROBE_BIN/slow-tool" || exit 39
    [[ ! -e "$HOME/runtime-tool-completed" ]] || exit 40
    print -r -- direct-watchdog-stopped-tool
  ' _ "$TEST_SUITE_ROOT" </dev/null
  [ "$status" -eq 0 ]
  [ "$output" = direct-watchdog-stopped-tool ]
}
