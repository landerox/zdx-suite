#!/usr/bin/env bats
# shellcheck disable=SC2016
#
# The Command Line Tools classifier and the secondary xcode-select check it
# runs before a candidate under /usr/bin may be used. Every case loads the
# core first and then narrows PATH to private mocks, so the check goes through
# the Zsh watchdog and no host tool can answer it.

setup() {
  load test_helper
  load core_probe_test_helper
  load core_secondary_probe_test_helper
  secondary_probe_setup
}

teardown() {
  cleanup_sandbox
}

@test "core secondary probes: CLT classification resolves and bounds external xcode-select" {
  secondary_probe_xcode_select
  run run_core_probe_zsh '
    source "$HOME/secondary-trace.zsh" || exit 31
    OSTYPE=darwin23
    xcode-select() { print -r -- shadow > "$HOME/xcode-function-ran"; return 97; }
    local -i rc=0
    exec < "$HOME/secondary-probe.stdin" || exit 30
    _zdx_probe_clt_placeholder git /usr/bin/git || rc=$?
    (( rc == 1 )) || exit 32
    [[ ! -e "$HOME/xcode-function-ran" ]] || exit 33
    [[ "$(<"$SECONDARY_PROBE_TRACE")" == *$'\''\t'\''"$CORE_PROBE_BIN/xcode-select"* ]] || exit 34
    local unread=""
    IFS= read -r unread || exit 80
    [[ "$unread" == "$SECONDARY_PROBE_STDIN_CANARY" ]] || exit 81
    print -r -- external-clt-check
  '
  [ "$status" -eq 0 ]
  [ "$output" = external-clt-check ]
  [ -s "$HOME/xcode-select.argv" ]
}

@test "core secondary probes: a failed CLT check never reports the Apple placeholder usable" {
  secondary_probe_xcode_select
  export SECONDARY_PROBE_XCODE_RC=19
  run run_core_probe_zsh '
    OSTYPE=darwin23
    local -i rc=0
    exec < "$HOME/secondary-probe.stdin" || exit 30
    _zdx_probe_clt_placeholder git /usr/bin/git >"$HOME/clt.stdout" 2>"$HOME/clt.stderr" || rc=$?
    (( rc == 0 )) || exit 31
    [[ ! -s "$HOME/clt.stdout" ]] || exit 32
    local unread=""
    IFS= read -r unread || exit 80
    [[ "$unread" == "$SECONDARY_PROBE_STDIN_CANARY" ]] || exit 81
    print -r -- refused-placeholder
  '
  [ "$status" -eq 0 ]
  [ "$output" = refused-placeholder ]
}

@test "core secondary probes: a hung CLT check cannot run to completion before classifying the placeholder" {
  secondary_probe_xcode_select
  export SECONDARY_PROBE_XCODE_SLEEP=8
  run run_core_probe_zsh '
    OSTYPE=darwin23
    local -i rc=0
    exec < "$HOME/secondary-probe.stdin" || exit 30
    _zdx_probe_clt_placeholder git /usr/bin/git >"$HOME/clt.stdout" 2>"$HOME/clt.stderr" || rc=$?
    # The classifier passes the timeout on to its caller; only an explicit
    # cleared status (1) may authorize the candidate.
    (( rc == 124 )) || exit 31
    [[ ! -s "$HOME/clt.stdout" && ! -e "$HOME/xcode-select-completed" ]] || exit 32
    local unread=""
    IFS= read -r unread || exit 80
    [[ "$unread" == "$SECONDARY_PROBE_STDIN_CANARY" ]] || exit 81
    print -r -- bounded
  '
  [ "$status" -eq 0 ]
  [ "$output" = bounded ]
  [ ! -e "$HOME/xcode-select-completed" ]
}
