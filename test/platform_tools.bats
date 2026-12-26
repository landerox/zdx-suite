#!/usr/bin/env bats
# shellcheck disable=SC2016
#
# External tools that differ between GNU/Linux and macOS: the core timeout
# service without GNU timeout, and BSD chmod argument parsing.

setup() {
  load test_helper
  load core_options_test_helper
  mkdir -m 700 "$TEST_TEMP_DIR/runtime"
  PLATFORM_TMP=$(cd -P "$TEST_TEMP_DIR/runtime" && pwd -P)
  export PLATFORM_TMP
  export PLATFORM_CALLS="$TEST_TEMP_DIR/timeout-calls"
  : > "$PLATFORM_CALLS"

  # Hides GNU timeout and Homebrew gtimeout, as on a stock macOS host.
  export PLATFORM_NO_TIMEOUT="$TEST_TEMP_DIR/no-timeout.zsh"
  cat > "$PLATFORM_NO_TIMEOUT" <<'ZSH'
whence() {
  if [[ "$1" == -p && "${@[-1]}" == (timeout|gtimeout) ]]; then
    return 1
  fi
  builtin whence "$@"
}
ZSH
}

teardown() {
  cleanup_sandbox
}

_platform_prepare_watchdog_clock() {
  _zdx_test_prepare_monotonic_clock || return $?
  export PLATFORM_WATCHDOG_CLOCK="$TEST_TEMP_DIR/watchdog-clock.zsh"
  cat > "$PLATFORM_WATCHDOG_CLOCK" <<'ZSH'
source "$TEST_MONOTONIC_CLOCK_FILE" || return $?

_platform_watchdog_check_duration() {
  emulate -L zsh
  local ended
  ended=$(_zdx_test_monotonic_ns) || return $?
  local -i elapsed=$(( ended - $1 ))
  if (( elapsed < 0 || elapsed >= $2 * 1000000000 )); then
    printf 'returned after %.9fs monotonic (rc=%s)\n' "$(( elapsed / 1000000000.0 ))" "$3"
    return 93
  fi
}
ZSH
}

_platform_timeout_recorder() {
  local name="$1"
  cat > "$TEST_MOCK_BIN/$name" <<SH
#!/usr/bin/env bash
printf '$name' >> "\$PLATFORM_CALLS"
printf ' %q' "\$@" >> "\$PLATFORM_CALLS"
printf '\n' >> "\$PLATFORM_CALLS"
[[ "\${1:-}" == -k && "\${2:-}" == 2s && "\${3:-}" == *s ]] || exit 98
shift 3
exec "\$@"
SH
  chmod +x "$TEST_MOCK_BIN/$name"
}

@test "platform tools: the timeout service validates arguments before running" {
  run run_zsh '
    export TMPDIR="$PLATFORM_TMP"
    local marker="$HOME/ran"
    _zdx_run_with_timeout x touch "$marker"; print -r -- "word=$?"
    _zdx_run_with_timeout 1234567 touch "$marker"; print -r -- "digits=$?"
    _zdx_run_with_timeout -1 touch "$marker"; print -r -- "negative=$?"
    _zdx_run_with_timeout 5; print -r -- "command=$?"
    _zdx_run_with_timeout; print -r -- "empty=$?"
    [[ ! -e "$marker" ]] && print -r -- "not-run"
  '

  [ "$status" -eq 0 ]
  [ "$output" = $'word=2\ndigits=2\nnegative=2\ncommand=2\nempty=2\nnot-run' ]
}

@test "platform tools: timeout is preferred, then gtimeout, with a KILL grace" {
  _platform_timeout_recorder timeout
  _platform_timeout_recorder gtimeout

  run run_zsh '
    _zdx_run_with_timeout 7 env printf "%s\n" first-ok || return 91
    whence() {
      if [[ "$1" == -p && "${@[-1]}" == timeout ]]; then
        return 1
      fi
      builtin whence "$@"
    }
    _zdx_run_with_timeout 9 env printf "%s\n" second-ok || return 92
    _zdx_run_with_timeout 0 printf "%s\n" unbounded-ok
  '

  [ "$status" -eq 0 ]
  [ "$output" = $'first-ok\nsecond-ok\nunbounded-ok' ]
  [ "$(cat "$PLATFORM_CALLS")" = \
    $'timeout -k 2s 7s env printf %s\\\\n first-ok\ngtimeout -k 2s 9s env printf %s\\\\n second-ok' ]
}

@test "platform tools: an alias named timeout does not hide gtimeout" {
  _platform_timeout_recorder gtimeout
  # Only gtimeout is installed; its recorder needs Bash.
  mkdir "$TEST_TEMP_DIR/bash-only"
  ln -s "$(command -v bash)" "$TEST_TEMP_DIR/bash-only/bash"

  run run_zsh '
    local real_printf="${commands[printf]}" prefix
    path=("$TEST_MOCK_BIN" "$TEST_TEMP_DIR/bash-only")
    alias timeout=gtimeout
    for prefix in zdx sys; do
      if [[ "$prefix" == sys ]]; then
        unfunction _zdx_run_with_timeout || exit 91
      fi
      "_${prefix}_run_with_timeout" 7 "$real_printf" "%s\n" "$prefix-ok" || exit 92
    done
  '

  [ "$status" -eq 0 ]
  [ "$output" = $'zdx-ok\nsys-ok' ]
  [ "$(grep -c '^gtimeout -k 2s 7s ' "$PLATFORM_CALLS")" -eq 2 ]
}

@test "platform tools: the Zsh watchdog bounds a command without timeout or gtimeout" {
  _platform_prepare_watchdog_clock
  run run_zsh '
    source "$PLATFORM_NO_TIMEOUT" || return 90
    export TMPDIR="$PLATFORM_TMP"
    source "$PLATFORM_WATCHDOG_CLOCK" || return $?
    local started
    started=$(_zdx_test_monotonic_ns) || return $?
    _zdx_run_with_timeout 1 sleep 20
    local -i timeout_rc=$?
    _platform_watchdog_check_duration "$started" 8 "$timeout_rc" || return $?
    _zdx_run_with_timeout 5 zsh -fc "emulate -R zsh; exit 7"
    print -r -- "bounded=$timeout_rc passthrough=$?"
  '

  [ "$status" -eq 0 ]
  [ "$output" = "bounded=124 passthrough=7" ]
  [ -z "$(ls -A "$PLATFORM_TMP")" ]
}

@test "platform tools: watchdog claims preserve statuses and caller FORCE_FLOAT" {
  run run_zsh '
    cd "$HOME" || exit 89
    source "$PLATFORM_NO_TIMEOUT" || exit 90
    source "$ZSH_CUSTOM/functions/sys-common.zsh" || exit 91
    export TMPDIR="$PLATFORM_TMP"
    # Exercise claim descriptors independently of zselect time formatting.
    zmodload() {
      [[ "$1" == zsh/zselect ]] && return 1
      builtin zmodload "$@"
    }
    _platform_float_command() {
      [[ -o force_float ]] || return 92
      print -r -- "$options[forcefloat]" > "$HOME/$prefix-$1-option"
      case "$1" in
        success) return 0 ;;
        status7) return 7 ;;
        timeout) command sleep 20 ;;
      esac
    }
    local prefix mode rc
    setopt force_float
    for prefix in zdx sys; do
      if [[ "$prefix" == sys ]]; then
        unfunction _zdx_run_with_timeout || exit 93
      fi
      for mode in success status7 timeout; do
        "_${prefix}_run_with_timeout" 1 _platform_float_command "$mode"
        rc=$?
        [[ -o force_float ]] || exit 94
        [[ "$(<"$HOME/$prefix-$mode-option")" == on ]] || exit 95
        print -r -- "$prefix:$mode=$rc"
      done
    done
    local -a markers=("$TMPDIR"/zdx-timeout.*(N))
    (( ${#markers} == 0 )) || exit 96
  '

  [ "$status" -eq 0 ]
  [ "$output" = $'zdx:success=0\nzdx:status7=7\nzdx:timeout=124\nsys:success=0\nsys:status7=7\nsys:timeout=124' ]
  [ -z "$(ls -A "$PLATFORM_TMP")" ]
}

@test "platform tools: timeout claims refuse links and replaced marker identities" {
  run run_zsh '
    zmodload -F zsh/stat b:zstat || exit 90
    local prefix kind marker victim identity rc
    local -A marker_state=()
    for prefix in zdx sys; do
      for kind in symlink hardlink replaced missing; do
        marker="$PLATFORM_TMP/$prefix-$kind-marker"
        victim="$PLATFORM_TMP/$prefix-$kind-victim"
        ( umask 077; print -r -- sentinel > "$victim" ) || exit 89
        ( umask 077; : > "$marker" ) || exit 91
        marker_state=()
        zstat -LH marker_state -- "$marker" || exit 92
        identity="${marker_state[device]}:${marker_state[inode]}:${marker_state[mode]}:${marker_state[uid]}:${marker_state[nlink]}"
        command mv -- "$marker" "$marker.original" || exit 93
        case "$kind" in
          symlink) command ln -s -- "$victim" "$marker" || exit 94 ;;
          hardlink) command ln -- "$victim" "$marker" || exit 95 ;;
          replaced) ( umask 077; print -r -- sentinel > "$marker" ) || exit 96 ;;
        esac
        "_${prefix}_timeout_claim" "$marker" caller "$identity"
        rc=$?
        print -r -- "$prefix:$kind=$rc"
        [[ "$(<"$victim")" == sentinel ]] || exit 97
        if [[ "$kind" == replaced ]]; then
          [[ "$(<"$marker")" == sentinel ]] || exit 98
        elif [[ "$kind" == missing ]]; then
          [[ ! -e "$marker" ]] || exit 99
        fi
      done
    done
  '

  [ "$status" -eq 0 ]
  [ "$output" = $'zdx:symlink=2\nzdx:hardlink=2\nzdx:replaced=2\nzdx:missing=2\nsys:symlink=2\nsys:hardlink=2\nsys:replaced=2\nsys:missing=2' ]
}

@test "platform tools: timeout claims keep their first valid token and reject malformed markers" {
  run run_zsh '
    zmodload -F zsh/stat b:zstat || exit 90
    local prefix marker identity first_rc second_rc bad_rc
    local -A marker_state=()
    for prefix in zdx sys; do
      marker="$PLATFORM_TMP/$prefix-claim"
      ( umask 077; : > "$marker" ) || exit 91
      marker_state=()
      zstat -LH marker_state -- "$marker" || exit 92
      identity="${marker_state[device]}:${marker_state[inode]}:${marker_state[mode]}:${marker_state[uid]}:${marker_state[nlink]}"
      "_${prefix}_timeout_claim" "$marker" caller "$identity"
      first_rc=$?
      "_${prefix}_timeout_claim" "$marker" watchdog "$identity"
      second_rc=$?
      print -r -- "$prefix:first=$first_rc second=$second_rc"
      print -r -- invalid > "$marker"
      "_${prefix}_timeout_claim" "$marker" caller "$identity"
      bad_rc=$?
      print -r -- "$prefix:malformed=$bad_rc"
    done
  '

  [ "$status" -eq 0 ]
  [ "$output" = $'zdx:first=0 second=1\nzdx:malformed=2\nsys:first=0 second=1\nsys:malformed=2' ]
}

@test "platform tools: a replaced watchdog marker cannot overwrite or remove another file" {
  run run_zsh '
    source "$PLATFORM_NO_TIMEOUT" || exit 90
    export TMPDIR="$PLATFORM_TMP"
    local prefix marker victim rc
    for prefix in zdx sys; do
      victim="$HOME/$prefix-victim"
      print -r -- sentinel > "$victim"
      export PLATFORM_MARKER_VICTIM="$victim"
      export PLATFORM_MARKER_REPLACEMENT="$HOME/$prefix-replacement"
      if [[ "$prefix" == sys ]]; then
        unfunction _zdx_run_with_timeout || exit 99
      fi
      "_${prefix}_run_with_timeout" 1 zsh -f -c '\''
        emulate -R zsh
        zmodload zsh/zselect || exit 91
        local -a markers=("$TMPDIR"/zdx-timeout.*(N))
        (( ${#markers} == 1 )) || exit 92
        command mv -- "$markers[1]" "$markers[1].original" || exit 93
        command ln -s -- "$PLATFORM_MARKER_VICTIM" "$markers[1]" || exit 94
        print -r -- "$markers[1]" > "$PLATFORM_MARKER_REPLACEMENT"
        zselect -t 200
        exit 0
      '\''
      rc=$?
      marker=$(<"$PLATFORM_MARKER_REPLACEMENT") || exit 95
      print -r -- "${prefix}:rc=$rc"
      [[ "$(<"$victim")" == sentinel ]] || exit 96
      [[ -L "$marker" ]] || exit 97
      command rm -f -- "$marker" "$marker.original" || exit 98
    done
  '

  [ "$status" -eq 0 ]
  [ "$output" = $'zdx:rc=124\nsys:rc=124' ]
}

@test "platform tools: an unwritable marker keeps the deadline and the status of a finished command" {
  _platform_prepare_watchdog_clock
  run run_zsh '
    source "$PLATFORM_NO_TIMEOUT" || exit 90
    source "$PLATFORM_WATCHDOG_CLOCK" || exit 91
    export TMPDIR="$PLATFORM_TMP"
    # A full disk still creates the empty marker but refuses its first byte.
    syswrite() { return 2; }
    local prefix started
    local -i rc
    for prefix in zdx sys; do
      if [[ "$prefix" == sys ]]; then
        unfunction _zdx_run_with_timeout || exit 92
      fi
      "_${prefix}_run_with_timeout" 5 zsh -fc "emulate -R zsh; exit 7"
      rc=$?
      print -r -- "${prefix}:finished=$rc"
      started=$(_zdx_test_monotonic_ns) || exit 93
      "_${prefix}_run_with_timeout" 1 sleep 20
      rc=$?
      _platform_watchdog_check_duration "$started" 8 "$rc" || exit $?
      print -r -- "${prefix}:expired=$rc"
      # The watchdog inherits the TERM function of the caller.
      ( TRAPTERM() { return 0; }; "_${prefix}_run_with_timeout" 5 zsh -fc "emulate -R zsh; exit 7" )
      print -r -- "${prefix}:own-trap=$?"
    done
  '

  [ "$status" -eq 0 ]
  [ "$output" = $'zdx:finished=7\nzdx:expired=124\nzdx:own-trap=7\nsys:finished=7\nsys:expired=124\nsys:own-trap=7' ]
  [ -z "$(ls -A "$PLATFORM_TMP")" ]
}

@test "platform tools: a marker that recovers after the deadline cannot excuse an expired command" {
  run run_zsh '
    source "$PLATFORM_NO_TIMEOUT" || exit 90
    export TMPDIR="$PLATFORM_TMP"
    # Only the watchdog finds the disk full. The caller writes its token once
    # the stopped command is gone.
    syswrite() {
      [[ "$token" != watchdog ]] || return 2
      builtin syswrite "$@"
    }
    stopped_cleanly() { trap "exit 0" TERM; command sleep 20 & wait; return 7; }
    local prefix
    for prefix in zdx sys; do
      if [[ "$prefix" == sys ]]; then
        unfunction _zdx_run_with_timeout || exit 91
      fi
      "_${prefix}_run_with_timeout" 1 stopped_cleanly
      print -r -- "${prefix}:expired=$?"
    done
  '

  [ "$status" -eq 0 ]
  [ "$output" = $'zdx:expired=124\nsys:expired=124' ]
  [ -z "$(ls -A "$PLATFORM_TMP")" ]
}

@test "platform tools: the watchdog returns the command's status to an ERR_EXIT caller and leaves no marker" {
  run run_zsh '
    source "$PLATFORM_NO_TIMEOUT" || exit 90
    export TMPDIR="$PLATFORM_TMP"
    local prefix
    for prefix in zdx sys; do
      if [[ "$prefix" == sys ]]; then
        unfunction _zdx_run_with_timeout || exit 91
      fi
      (
        setopt err_exit
        "_${prefix}_run_with_timeout" 5 true
        print -r -- "${prefix}:survived"
        "_${prefix}_run_with_timeout" 5 zsh -fc "emulate -R zsh; exit 7"
        print -r -- "${prefix}:unreachable"
      )
      print -r -- "${prefix}:status=$?"
    done
  '

  [ "$status" -eq 0 ]
  [ "$output" = $'zdx:survived\nzdx:status=7\nsys:survived\nsys:status=7' ]
  [ -z "$(ls -A "$PLATFORM_TMP")" ]
}

@test "platform tools: timeout claims close descriptors on success and refused opens" {
  run run_zsh '
    zmodload -F zsh/stat b:zstat || exit 90
    zmodload -F zsh/system b:sysopen b:sysread || exit 91
    local prefix marker victim identity held_fd held_byte
    local -i attempt rc
    local -A marker_state=()
    for prefix in zdx sys; do
      (
        limit descriptors 48 || exit 92
        marker="$PLATFORM_TMP/$prefix-fd-marker"
        victim="$PLATFORM_TMP/$prefix-fd-victim"
        ( umask 077; print -r -- X > "$victim" ) || exit 93
        sysopen -r -o nofollow,cloexec -u held_fd -- "$victim" || exit 94
        for attempt in {1..40}; do
          ( umask 077; : > "$marker" ) || exit 95
          marker_state=()
          zstat -LH marker_state -- "$marker" || exit 96
          identity="${marker_state[device]}:${marker_state[inode]}:${marker_state[mode]}:${marker_state[uid]}:${marker_state[nlink]}"
          "_${prefix}_timeout_claim" "$marker" caller "$identity" || exit 97
          "_${prefix}_timeout_claim" "$marker" watchdog "$identity"
          rc=$?
          (( rc == 1 )) || exit 98
          print -r -- invalid > "$marker"
          "_${prefix}_timeout_claim" "$marker" caller "$identity"
          rc=$?
          (( rc == 2 )) || exit 99
          command rm -f -- "$marker" || exit 100
          ( umask 077; : > "$marker" ) || exit 101
          marker_state=()
          zstat -LH marker_state -- "$marker" || exit 102
          identity="${marker_state[device]}:${marker_state[inode]}:${marker_state[mode]}:${marker_state[uid]}:${marker_state[nlink]}"
          # Replace the pathname after the write FD opens. The read open
          # must refuse the new link and the already-open FD must close.
          sysopen() {
            builtin sysopen "$@" || return $?
            if [[ "$1" == -w ]]; then
              command mv -- "${argv[-1]}" "${argv[-1]}.original" || return 103
              command ln -s -- "$victim" "${argv[-1]}" || return 104
            fi
          }
          "_${prefix}_timeout_claim" "$marker" caller "$identity"
          rc=$?
          unfunction sysopen || exit 105
          (( rc == 2 )) || exit 106
          command rm -f -- "$marker" "$marker.original" || exit 107
        done
        sysread -i "$(( held_fd ))" -s 1 held_byte || exit 108
        [[ "$held_byte" == X ]] || exit 109
        exec {held_fd}<&-
        [[ "$(<"$victim")" == X ]] || exit 110
        print -r -- "${prefix}:descriptors=closed"
      ) || exit $?
    done
  '

  [ "$status" -eq 0 ]
  [ "$output" = $'zdx:descriptors=closed\nsys:descriptors=closed' ]
}

@test "platform tools: unusable markers preserve command interruption statuses" {
  run run_zsh '
    source "$PLATFORM_NO_TIMEOUT" || exit 90
    export TMPDIR="$PLATFORM_TMP"
    local prefix code marker rc
    for prefix in zdx sys; do
      if [[ "$prefix" == sys ]]; then
        unfunction _zdx_run_with_timeout || exit 91
      fi
      for code in 130 143; do
        export PLATFORM_TAMPER_EXIT="$code"
        export PLATFORM_MARKER_VICTIM="$HOME/$prefix-$code-victim"
        export PLATFORM_MARKER_REPLACEMENT="$HOME/$prefix-$code-replacement"
        print -r -- sentinel > "$PLATFORM_MARKER_VICTIM"
        "_${prefix}_run_with_timeout" 5 zsh -f -c '\''
          emulate -R zsh
          local -a markers=("$TMPDIR"/zdx-timeout.*(N))
          (( ${#markers} == 1 )) || exit 92
          command mv -- "$markers[1]" "$markers[1].original" || exit 93
          command ln -s -- "$PLATFORM_MARKER_VICTIM" "$markers[1]" || exit 94
          print -r -- "$markers[1]" > "$PLATFORM_MARKER_REPLACEMENT"
          exit "$PLATFORM_TAMPER_EXIT"
        '\''
        rc=$?
        marker=$(<"$PLATFORM_MARKER_REPLACEMENT") || exit 95
        [[ "$(<"$PLATFORM_MARKER_VICTIM")" == sentinel ]] || exit 96
        [[ -L "$marker" ]] || exit 97
        command rm -f -- "$marker" "$marker.original" || exit 98
        print -r -- "${prefix}:$code=$rc"
      done
    done
  '

  [ "$status" -eq 0 ]
  [ "$output" = $'zdx:130=130\nzdx:143=143\nsys:130=130\nsys:143=143' ]
}

@test "platform tools: missing secure claim capabilities refuse the command before launch" {
  run run_zsh '
    source "$PLATFORM_NO_TIMEOUT" || exit 90
    export TMPDIR="$PLATFORM_TMP"
    zmodload() {
      if [[ "$*" == *zsh/system* && "$*" == *b:sysopen* ]]; then
        return 1
      fi
      builtin zmodload "$@"
    }
    local prefix rc ran
    for prefix in zdx sys; do
      if [[ "$prefix" == sys ]]; then
        unfunction _zdx_run_with_timeout || exit 91
      fi
      "_${prefix}_run_with_timeout" 5 touch "$HOME/$prefix-ran"
      rc=$?
      ran=no
      [[ -e "$HOME/$prefix-ran" ]] && ran=yes
      print -r -- "${prefix}:rc=$rc ran=$ran"
    done
    local -a markers=("$TMPDIR"/zdx-timeout.*(N))
    (( ${#markers} == 0 )) || exit 92
  '

  [ "$status" -eq 0 ]
  [ "$output" = $'zdx:rc=1 ran=no\nsys:rc=1 ran=no' ]
}

@test "platform tools: escalation includes a reparented descendant only with matching group and start" {
  run run_zsh '
    # Synthetic listings only. No signal is ever sent to these numbers.
    local -A _zdx_timeout_descendants=() _sys_timeout_descendants=()
    local -a reply=()
    local prefix="" stop_requested=0 IFS=:
    _zdx_timeout_ps_listing() {
      if (( ! stop_requested )); then
        REPLY=" 100 2  42 Fri Dec 11 12:00:00 2026
 101 100 42 Fri Dec 11 12:00:01 2026
 102 100 42 Fri Dec 11 12:00:02 2026
 103 101 42 Fri Dec 11 12:00:03 2026"
      else
        # The root and one child PID have been reused. One child changed
        # process groups. Only 103 still belongs to the original tree.
        REPLY=" 100 2  42 Fri Dec 11 12:01:00 2026
 101 1  42 Fri Dec 11 12:01:01 2026
 102 1  43 Fri Dec 11 12:00:02 2026
 103 1  42 Fri Dec 11 12:00:03 2026
 104 100 42 Fri Dec 11 12:01:04 2026"
      fi
    }
    _sys_timeout_ps_listing() { _zdx_timeout_ps_listing; }
    for prefix in zdx sys; do
      stop_requested=0
      "_${prefix}_timeout_tree_pids" 100 TERM || exit 91
      reply=("${(@o)reply}")
      [[ "${(j:,:)reply}" == 100,101,102,103 ]] || exit 92
      stop_requested=1
      "_${prefix}_timeout_tree_pids" 100 KILL || exit 93
      [[ "${(j:,:)reply}" == 103 ]] || exit 94
    done
  '
  [ "$status" -eq 0 ]
}

@test "platform tools: the watchdog stops descendants and keeps its marker private" {
  mkdir -m 700 "$TEST_TEMP_DIR/physical"
  ln -s "$TEST_TEMP_DIR/physical" "$TEST_TEMP_DIR/alias"
  mkdir -m 700 "$TEST_TEMP_DIR/physical/tmp"
  export PLATFORM_CANONICAL
  PLATFORM_CANONICAL=$(cd -P "$TEST_TEMP_DIR/physical/tmp" && pwd -P)

  # The command records its descendant first, so a loaded host has the whole
  # bound to start it, and the descendant outlives the bound and the wait
  # below. Its streams never hold the BATS pipes open.
  run run_zsh '
    source "$PLATFORM_NO_TIMEOUT" || return 90
    zmodload zsh/zselect || return 93
    export TMPDIR="$TEST_TEMP_DIR/alias/tmp"
    _zdx_run_with_timeout 3 zsh -fc "
      emulate -R zsh
      sleep 60 </dev/null >/dev/null 2>&1 3>&- &
      print -r -- \$! > \"\$HOME/descendant.pid\"
      markers=(\"\$PLATFORM_CANONICAL\"/zdx-timeout.*(N))
      print -r -- \${#markers} > \"\$HOME/markers\"
      wait
    "
    local -i timeout_rc=$?
    local descendant_pid=""
    descendant_pid=$(<"$HOME/descendant.pid") || return 91
    [[ "$descendant_pid" == <-> ]] || return 91
    # A signaled process dies and is reaped asynchronously: wait up to 10 s.
    local -i attempt=0
    while builtin kill -0 "$descendant_pid" 2>/dev/null \
      && (( ++attempt <= 500 )); do
      zselect -t 2
    done
    if builtin kill -0 "$descendant_pid" 2>/dev/null; then
      builtin kill -KILL "$descendant_pid" 2>/dev/null
      print -r -- "descendant still ran 10 s after the timeout (rc=$timeout_rc)"
      return 92
    fi
    print -r -- "rc=$timeout_rc markers=$(<"$HOME/markers")"
  '

  [ "$status" -eq 0 ]
  [ "$output" = "rc=124 markers=1" ]
  [ -z "$(ls -A "$PLATFORM_CANONICAL")" ]
}

@test "platform tools: the watchdog refuses an unsafe TMPDIR without running the command" {
  mkdir -m 777 "$TEST_TEMP_DIR/shared"
  chmod 777 "$TEST_TEMP_DIR/shared"

  run run_zsh '
    source "$PLATFORM_NO_TIMEOUT" || return 90
    export TMPDIR="$TEST_TEMP_DIR/shared"
    _zdx_run_with_timeout 5 touch "$HOME/ran"
    print -r -- "rc=$?"
    [[ ! -e "$HOME/ran" ]] && print -r -- "not-run"
  '

  [ "$status" -eq 0 ]
  [[ "$output" == *"TMPDIR must be an owner-private or root-owned sticky directory"* ]]
  [[ "$output" == *$'rc=1\nnot-run' ]]
  [ -z "$(ls -A "$TEST_TEMP_DIR/shared")" ]
}

@test "platform tools: the standalone System watchdog refuses an unsafe TMPDIR without running the command" {
  mkdir -m 777 "$TEST_TEMP_DIR/shared"
  chmod 777 "$TEST_TEMP_DIR/shared"

  run zsh -f -c '
    emulate -R zsh
    source "$1/functions/sys-menu.zsh" || exit 90
    (( ! ${+functions[_zdx_run_with_timeout]} )) || exit 91
    source "$2" || exit 92
    export TMPDIR="$3"
    _sys_run_with_timeout 5 touch "$HOME/ran"
    print -r -- "rc=$?"
    [[ ! -e "$HOME/ran" ]] && print -r -- "not-run"
  ' _ "$TEST_SUITE_ROOT" "$PLATFORM_NO_TIMEOUT" "$TEST_TEMP_DIR/shared"

  [ "$status" -eq 0 ]
  [[ "$output" == *"TMPDIR must be an owner-private or root-owned sticky directory"* ]]
  [[ "$output" == *$'rc=1\nnot-run' ]]
  [ -z "$(ls -A "$TEST_TEMP_DIR/shared")" ]
}

@test "platform tools: System delegates to the core and keeps its standalone fallback" {
  run run_zsh '
    _zdx_run_with_timeout() {
      print -r -- "core:$*"
      return 42
    }
    _sys_run_with_timeout 3 printf ok
  '
  [ "$status" -eq 42 ]
  [ "$output" = "core:3 printf ok" ]

  run zsh -f -c '
    emulate -R zsh
    source "$1/functions/sys-menu.zsh" || exit 90
    (( ! ${+functions[_zdx_run_with_timeout]} )) || exit 91
    source "$2" || exit 92
    export TMPDIR="$3"
    _sys_run_with_timeout 1 sleep 20
    print -r -- "standalone=$?"
  ' _ "$TEST_SUITE_ROOT" "$PLATFORM_NO_TIMEOUT" "$PLATFORM_TMP"
  [ "$status" -eq 0 ]
  [ "$output" = "standalone=124" ]
}

# Writes the helpers of the signal-pass tests. $PLATFORM_PASS_HELPERS defines
# _platform_preempted_pass, which stands in for a watchdog's tree signal: each
# PID gets its own kill, the root first, with a pause before each of the
# others ($PLATFORM_PASS_PAUSE centiseconds, 50 by default), and $HOME/passes
# records the pass. That models a watchdog preempted
# between its kill(2) calls, which under CPU load left a descendant running in
# 40 to 46 percent of timed-out runs: the command exits on its signal, and the
# caller stops the watchdog before the rest of the tree has it.
# Each tree records its descendant first, so a loaded host has the whole bound
# to start it; the descendant outlives the bound and the poll, and its streams
# never hold the BATS pipes open. In $PLATFORM_TERM_IGNORING_TREE the command
# and its descendant both ignore TERM, so only the KILL pass ends them. In
# $PLATFORM_THREE_LEVEL_TREE the command waits for a child that records the
# TERM it gets, and the child waits for a grandchild and then stays; each
# ends on its own only after 12 s.
_platform_pass_helpers() {
  export PLATFORM_PASS_HELPERS="$TEST_TEMP_DIR/pass-helpers.zsh"
  export PLATFORM_TREE="$TEST_TEMP_DIR/tree.zsh"
  export PLATFORM_TERM_IGNORING_TREE="$TEST_TEMP_DIR/term-ignoring-tree.zsh"
  export PLATFORM_THREE_LEVEL_TREE="$TEST_TEMP_DIR/three-level-tree.zsh"
  export PLATFORM_TRAPPING_CHILD="$TEST_TEMP_DIR/trapping-child.zsh"
  cat > "$PLATFORM_TREE" <<'ZSH'
emulate -R zsh
sleep 60 </dev/null >/dev/null 2>&1 3>&- &
print -r -- $! > "$HOME/descendant.pid"
wait
ZSH
  cat > "$PLATFORM_TERM_IGNORING_TREE" <<'ZSH'
emulate -R zsh
trap '' TERM
zsh -fc 'emulate -R zsh; trap "" TERM; exec sleep 60' </dev/null >/dev/null 2>&1 3>&- &
print -r -- $! > "$HOME/descendant.pid"
wait
ZSH
  cat > "$PLATFORM_THREE_LEVEL_TREE" <<'ZSH'
emulate -R zsh
zsh -f "$PLATFORM_TRAPPING_CHILD" </dev/null >/dev/null 2>&1 3>&- &
wait
ZSH
  cat > "$PLATFORM_TRAPPING_CHILD" <<'ZSH'
emulate -R zsh
trap 'print -r -- TERM >| "$HOME/child.signal"; exit 143' TERM
print -r -- $$ > "$HOME/child.pid"
sleep 12 </dev/null >/dev/null 2>&1 3>&- &
print -r -- $! > "$HOME/grandchild.pid"
wait
# Stay for the TERM even when the grandchild got its own first.
zmodload zsh/zselect && zselect -t 1200
ZSH
  cat > "$PLATFORM_PASS_HELPERS" <<'ZSH'
# Usage: _platform_preempted_pass <tree-pids-function> <root-pid> <signal>
_platform_preempted_pass() {
  local tree_pids="$1" root_pid="${2-}" signal_name="${3-}" pid=""
  local -a reply=()
  print -r -- "$signal_name" >> "$HOME/passes"
  "$tree_pids" "$root_pid" || reply=("$root_pid")
  builtin kill "-$signal_name" "$root_pid" 2>/dev/null
  # Every word is split: this stand-in pins the pass order, and the
  # multi-process test covers the snapshot itself.
  for pid in ${=reply}; do
    [[ "$pid" == "$root_pid" ]] && continue
    zselect -t "${PLATFORM_PASS_PAUSE:-50}" 2>/dev/null
    builtin kill "-$signal_name" "$pid" 2>/dev/null
  done
  return 0
}

# Prints the bounded call's status, the fate of the descendant that the tree
# recorded, and the passes the watchdog began. A signaled process exits and is
# reaped asynchronously, so its exit is polled for up to 10 s; a survivor is
# killed and reported.
_platform_tree_outcome() {
  local -i timeout_rc="$1" attempt=0
  local descendant_pid="" fate="stopped" passes=""
  descendant_pid=$(<"$HOME/descendant.pid") || return 91
  [[ "$descendant_pid" == <-> ]] || return 91
  while builtin kill -0 "$descendant_pid" 2>/dev/null \
    && (( ++attempt <= 500 )); do
    zselect -t 2
  done
  if builtin kill -0 "$descendant_pid" 2>/dev/null; then
    builtin kill -KILL "$descendant_pid" 2>/dev/null
    fate="survived"
  fi
  [[ -f "$HOME/passes" ]] && passes=$(<"$HOME/passes")
  print -r -- "rc=$timeout_rc descendant=$fate passes=${passes//$'\n'/ }"
  [[ "$fate" == stopped ]] || return 92
}

# A DEBUG trap body for the claim-race tests, which bound the tree at 8 s.
# Right before the caller first waits for the command, it starts a sender
# that sends USR1 to the caller one second later, so that a slow start cannot
# deliver the signal before the wait begins; the caller traps USR1. Right
# before the caller KILLs the watchdog, that is, right after it decided the
# deadline had not passed, it stalls the caller past the deadline: until the
# watchdog has tried its claim, which adds its token to the marker, and half
# a second more, in which a watchdog that ignored the claim would begin its
# pass. It then records in $HOME/watchdog.state whether the watchdog is still
# there to receive that KILL. Each step is logged with its time in
# $HOME/claim.trace for the failure report. Usage:
#   trap ":" USR1
#   trap _platform_stall_before_watchdog_kill DEBUG
_platform_stall_before_watchdog_kill() {
  local -i last_status=$? attempt=0
  local -a tokens=()
  if [[ "$ZSH_DEBUG_CMD" == 'wait "$command_pid"'* \
    && ! -e "$HOME/caller.signaled" ]]; then
    : >| "$HOME/caller.signaled"
    print -r -- "wait-start $EPOCHREALTIME" >> "$HOME/claim.trace"
    # The sender is a grandchild of the caller. A child exits right after its
    # USR1, so its SIGCHLD can reach the caller together with the signal, and
    # where SIGCHLD has the lower signal number, as on macOS, Zsh's wait then
    # sees SIGCHLD last and keeps waiting. A grandchild's exit never signals
    # the caller.
    (
      (
        zselect -t 100
        print -r -- "usr1-sent $EPOCHREALTIME" >> "$HOME/claim.trace"
        builtin kill -USR1 $$
      ) </dev/null >/dev/null 2>&1 3>&- &
    ) </dev/null >/dev/null 2>&1 3>&-
    return 0
  fi
  # Zsh shows an assignment with a trailing space.
  if [[ "$ZSH_DEBUG_CMD" == 'command_rc=$?'* ]]; then
    tokens=("${(@f)$(<"$timeout_marker")}")
    print -r -- "wait-end status=$last_status marker=${(j:,:)tokens}" \
      "$EPOCHREALTIME" >> "$HOME/claim.trace"
    return 0
  fi
  [[ "$ZSH_DEBUG_CMD" == 'builtin kill -KILL "$watchdog_pid"'* ]] || return 0
  while (( ++attempt <= 1500 )); do
    tokens=("${(@f)$(<"$timeout_marker")}")
    (( ${#tokens} >= 2 )) && break
    zselect -t 2 2>/dev/null
  done
  zselect -t 50 2>/dev/null
  print -r -- "stall-end marker=${(j:,:)tokens} $EPOCHREALTIME" \
    >> "$HOME/claim.trace"
  if builtin kill -0 "$watchdog_pid" 2>/dev/null; then
    print -r -- alive >| "$HOME/watchdog.state"
  else
    print -r -- gone >| "$HOME/watchdog.state"
  fi
  return 0
}

# Prints the watchdog's state at the caller's KILL, then the tree outcome,
# and the timed trace whenever the watchdog was not there or the caller's
# wait did not end on USR1. Usage: _platform_claim_outcome <timeout-rc>
_platform_claim_outcome() {
  local -i timeout_rc="$1" outcome_rc=0
  local state=""
  [[ -f "$HOME/watchdog.state" ]] && state=$(<"$HOME/watchdog.state")
  print -r -n -- "watchdog=$state "
  _platform_tree_outcome $timeout_rc || outcome_rc=$?
  if [[ "$state" != alive ]] \
    || (( timeout_rc != 128 + ${signals[(i)USR1]} - 1 )); then
    [[ -f "$HOME/claim.trace" ]] \
      && print -r -- "trace: ${(j:; :)${(@f)$(<"$HOME/claim.trace")}}"
  fi
  return $outcome_rc
}

zmodload zsh/zselect
zmodload zsh/datetime
ZSH
}

# The watchdog stops after the TERM pass that ended the command: no KILL pass.
@test "platform tools: a command that exits on TERM cannot cut the watchdog's pass short" {
  _platform_pass_helpers

  run run_zsh '
    source "$PLATFORM_NO_TIMEOUT" || return 90
    source "$PLATFORM_PASS_HELPERS" || return 90
    export TMPDIR="$PLATFORM_TMP"
    _zdx_timeout_signal_tree() {
      _platform_preempted_pass _zdx_timeout_tree_pids "$@"
    }
    _zdx_run_with_timeout 3 zsh -f "$PLATFORM_TREE"
    _platform_tree_outcome $?
  '

  [ "$status" -eq 0 ]
  [ "$output" = "rc=124 descendant=stopped passes=TERM" ]
  [ -z "$(ls -A "$PLATFORM_TMP")" ]
}

@test "platform tools: a command that exits on KILL cannot cut the watchdog's escalation short" {
  _platform_pass_helpers

  run run_zsh '
    source "$PLATFORM_NO_TIMEOUT" || return 90
    source "$PLATFORM_PASS_HELPERS" || return 90
    export TMPDIR="$PLATFORM_TMP"
    _zdx_timeout_signal_tree() {
      _platform_preempted_pass _zdx_timeout_tree_pids "$@"
    }
    _zdx_run_with_timeout 3 zsh -f "$PLATFORM_TERM_IGNORING_TREE"
    _platform_tree_outcome $?
  '

  [ "$status" -eq 0 ]
  [ "$output" = "rc=124 descendant=stopped passes=TERM KILL" ]
  [ -z "$(ls -A "$PLATFORM_TMP")" ]
}

@test "platform tools: a command that exits on TERM cannot cut the standalone System pass short" {
  _platform_pass_helpers

  run zsh -f -c '
    emulate -R zsh
    source "$1/functions/sys-menu.zsh" || exit 90
    (( ! ${+functions[_zdx_run_with_timeout]} )) || exit 91
    source "$2" || exit 92
    source "$3" || exit 92
    export TMPDIR="$4"
    _sys_timeout_signal_tree() {
      _platform_preempted_pass _sys_timeout_tree_pids "$@"
    }
    _sys_run_with_timeout 3 zsh -f "$PLATFORM_TREE"
    _platform_tree_outcome $?
  ' _ "$TEST_SUITE_ROOT" "$PLATFORM_NO_TIMEOUT" "$PLATFORM_PASS_HELPERS" \
    "$PLATFORM_TMP"

  [ "$status" -eq 0 ]
  [ "$output" = "rc=124 descendant=stopped passes=TERM" ]
  [ -z "$(ls -A "$PLATFORM_TMP")" ]
}

@test "platform tools: a command that exits on KILL cannot cut the standalone System escalation short" {
  _platform_pass_helpers

  run zsh -f -c '
    emulate -R zsh
    source "$1/functions/sys-menu.zsh" || exit 90
    (( ! ${+functions[_zdx_run_with_timeout]} )) || exit 91
    source "$2" || exit 92
    source "$3" || exit 92
    export TMPDIR="$4"
    _sys_timeout_signal_tree() {
      _platform_preempted_pass _sys_timeout_tree_pids "$@"
    }
    _sys_run_with_timeout 3 zsh -f "$PLATFORM_TERM_IGNORING_TREE"
    _platform_tree_outcome $?
  ' _ "$TEST_SUITE_ROOT" "$PLATFORM_NO_TIMEOUT" "$PLATFORM_PASS_HELPERS" \
    "$PLATFORM_TMP"

  [ "$status" -eq 0 ]
  [ "$output" = "rc=124 descendant=stopped passes=TERM KILL" ]
  [ -z "$(ls -A "$PLATFORM_TMP")" ]
}

# The real snapshot: a pass that named the tree as one word signaled nothing,
# so the call returned only when the whole tree ended on its own.
@test "platform tools: the standalone System watchdog signals every process of a tree" {
  _platform_prepare_watchdog_clock
  _platform_pass_helpers

  run zsh -f -c '
    emulate -R zsh
    source "$1/functions/sys-menu.zsh" || exit 90
    (( ! ${+functions[_zdx_run_with_timeout]} )) || exit 91
    source "$2" || exit 92
    source "$3" || exit 92
    zmodload zsh/datetime || exit 92
    export TMPDIR="$4"
    source "$PLATFORM_WATCHDOG_CLOCK" || exit $?
    local started
    started=$(_zdx_test_monotonic_ns) || exit $?
    _sys_run_with_timeout 3 zsh -f "$PLATFORM_THREE_LEVEL_TREE"
    local -i timeout_rc=$?
    _platform_watchdog_check_duration "$started" 8 "$timeout_rc" || exit $?
    local -i attempt=0
    while [[ ! -s "$HOME/child.signal" ]] && (( ++attempt <= 500 )); do
      zselect -t 2
    done
    if [[ ! -s "$HOME/child.signal" ]]; then
      builtin kill -KILL "$(<"$HOME/child.pid")" 2>/dev/null
      print -r -- "child got no TERM"
      exit 94
    fi
    local grandchild_pid=""
    grandchild_pid=$(<"$HOME/grandchild.pid") || exit 95
    [[ "$grandchild_pid" == <-> ]] || exit 95
    attempt=0
    while builtin kill -0 "$grandchild_pid" 2>/dev/null \
      && (( ++attempt <= 200 )); do
      zselect -t 2
    done
    if builtin kill -0 "$grandchild_pid" 2>/dev/null; then
      builtin kill -KILL "$grandchild_pid" 2>/dev/null
      print -r -- "grandchild got no TERM"
      exit 96
    fi
    print -r -- "rc=$timeout_rc child=$(<"$HOME/child.signal") grandchild=stopped"
  ' _ "$TEST_SUITE_ROOT" "$PLATFORM_NO_TIMEOUT" "$PLATFORM_PASS_HELPERS" \
    "$PLATFORM_TMP"

  [ "$status" -eq 0 ]
  [ "$output" = "rc=124 child=TERM grandchild=stopped" ]
  [ -z "$(ls -A "$PLATFORM_TMP")" ]
}

# A trapped signal ends the caller's wait while the command still runs, one
# second after the wait begins and seven seconds before the deadline, however
# slowly the bounded call starts. The caller then stalls right before it KILLs
# the watchdog until the watchdog has passed its deadline and tried its claim,
# when a watchdog that ignored the claim would start a slow pass. The caller
# must not cut that pass: the watchdog stands down, the caller signals the
# tree itself, and the watchdog is still there for the caller's KILL, so that
# no released PID is ever signaled.
@test "platform tools: a caller stopped before the deadline cannot cut the watchdog's late pass" {
  _platform_pass_helpers

  run run_zsh '
    source "$PLATFORM_NO_TIMEOUT" || return 90
    source "$PLATFORM_PASS_HELPERS" || return 90
    export TMPDIR="$PLATFORM_TMP"
    _zdx_timeout_signal_tree() {
      _platform_preempted_pass _zdx_timeout_tree_pids "$@"
    }
    PLATFORM_PASS_PAUSE=300
    trap ":" USR1
    trap _platform_stall_before_watchdog_kill DEBUG
    _zdx_run_with_timeout 8 zsh -f "$PLATFORM_TREE"
    local -i timeout_rc=$?
    trap - DEBUG
    _platform_claim_outcome $timeout_rc
  '

  [ "$status" -eq 0 ]
  [ "$output" = "watchdog=alive rc=$(( 128 + $(kill -l USR1) )) descendant=stopped passes=TERM" ]
  [ -z "$(ls -A "$PLATFORM_TMP")" ]
}

@test "platform tools: a caller stopped before the deadline cannot cut the standalone System late pass" {
  _platform_pass_helpers

  run zsh -f -c '
    emulate -R zsh
    source "$1/functions/sys-menu.zsh" || exit 90
    (( ! ${+functions[_zdx_run_with_timeout]} )) || exit 91
    source "$2" || exit 92
    source "$3" || exit 92
    export TMPDIR="$4"
    _sys_timeout_signal_tree() {
      _platform_preempted_pass _sys_timeout_tree_pids "$@"
    }
    PLATFORM_PASS_PAUSE=300
    trap ":" USR1
    trap _platform_stall_before_watchdog_kill DEBUG
    _sys_run_with_timeout 8 zsh -f "$PLATFORM_TREE"
    local -i timeout_rc=$?
    trap - DEBUG
    _platform_claim_outcome $timeout_rc
  ' _ "$TEST_SUITE_ROOT" "$PLATFORM_NO_TIMEOUT" "$PLATFORM_PASS_HELPERS" \
    "$PLATFORM_TMP"

  [ "$status" -eq 0 ]
  [ "$output" = "watchdog=alive rc=$(( 128 + $(kill -l USR1) )) descendant=stopped passes=TERM" ]
  [ -z "$(ls -A "$PLATFORM_TMP")" ]
}

# A ps that stalls for 20 s and records its PID. It closes descriptor 3 so
# that it cannot hold the BATS pipes open, and it execs sleep so that the
# recorded PID is the stalled process.
_platform_stalled_ps() {
  cat > "$TEST_MOCK_BIN/ps" <<'SH'
#!/bin/sh
exec 3>&- </dev/null
echo $$ > "$HOME/ps.pid"
exec sleep 20
SH
  chmod +x "$TEST_MOCK_BIN/ps"
}

# A stalled ps that also sends TERM to its parent, the watchdog, every 0.3 s
# for 8 s while that parent lives, then stalls like the other one.
_platform_storming_ps() {
  cat > "$TEST_MOCK_BIN/ps" <<'SH'
#!/bin/sh
exec 3>&- </dev/null
echo $$ > "$HOME/ps.pid"
parent=$PPID
i=0
while [ "$i" -lt 27 ] && kill -0 "$parent" 2>/dev/null; do
  kill -TERM "$parent" 2>/dev/null
  sleep 0.3
  i=$((i + 1))
done
exec sleep 20
SH
  chmod +x "$TEST_MOCK_BIN/ps"
}

# A ps that sends one TERM to its parent, the watchdog, as a stop request
# arriving mid-listing, then lists the real processes one second later.
_platform_slow_ps() {
  cat > "$TEST_MOCK_BIN/ps" <<'SH'
#!/bin/sh
exec 3>&- </dev/null
kill -TERM "$PPID" 2>/dev/null
sleep 1
for real_ps in /bin/ps /usr/bin/ps; do
  [ -x "$real_ps" ] && exec "$real_ps" "$@"
done
exit 1
SH
  chmod +x "$TEST_MOCK_BIN/ps"
}

# Hides timeout and gtimeout once, then removes itself, so that the watchdog
# runs `command ps` as a real shell would, with ps as its direct child.
_platform_one_shot_no_timeout() {
  export PLATFORM_ONE_SHOT_NO_TIMEOUT="$TEST_TEMP_DIR/one-shot-no-timeout.zsh"
  cat > "$PLATFORM_ONE_SHOT_NO_TIMEOUT" <<'ZSH'
whence() {
  if [[ "$1" == -p && "${@[-1]}" == (timeout|gtimeout) ]]; then
    [[ "${@[-1]}" == gtimeout ]] && unfunction whence
    return 1
  fi
  builtin whence "$@"
}
ZSH
}

# Exports PLATFORM_PS_FATE, a Zsh snippet that prints whether the recorded ps
# still runs a second after the call, then stops it. The watchdog must abandon
# a stalled listing without signaling a PID it no longer owns; a signaled ps
# is reaped well within that second.
_platform_ps_fate() {
  export PLATFORM_PS_FATE
  PLATFORM_PS_FATE=$(cat <<'ZSH'
local ps_pid="" ps_fate="gone"
zmodload zsh/zselect && zselect -t 100
ps_pid=$(<"$HOME/ps.pid") 2>/dev/null
if [[ "$ps_pid" == <-> ]] && builtin kill -0 "$ps_pid" 2>/dev/null; then
  ps_fate="alive"
  builtin kill -KILL "$ps_pid" 2>/dev/null
fi
print -r -- "rc=$timeout_rc ps=$ps_fate"
ZSH
  )
}

# The watchdog fires and its process listing stalls; the command then ends on
# its own. The caller waits for the watchdog's pass, which must give up on
# the listing within a small fixed bound instead of holding the caller.
@test "platform tools: a stalled process listing cannot hold the caller of a fired watchdog" {
  _platform_prepare_watchdog_clock
  _platform_stalled_ps
  _platform_ps_fate

  _platform_one_shot_no_timeout

  run run_zsh '
    source "$PLATFORM_ONE_SHOT_NO_TIMEOUT" || return 90
    export TMPDIR="$PLATFORM_TMP"
    source "$PLATFORM_WATCHDOG_CLOCK" || return $?
    local started
    started=$(_zdx_test_monotonic_ns) || return $?
    _zdx_run_with_timeout 1 zsh -fc "emulate -R zsh; sleep 2"
    local -i timeout_rc=$?
    _platform_watchdog_check_duration "$started" 8 "$timeout_rc" || return $?
    eval "$PLATFORM_PS_FATE"
  '

  [ "$status" -eq 0 ]
  [ "$output" = "rc=124 ps=alive" ]
  [ -z "$(ls -A "$PLATFORM_TMP")" ]
}

@test "platform tools: a stalled process listing cannot hold the caller of the standalone System watchdog" {
  _platform_prepare_watchdog_clock
  _platform_stalled_ps
  _platform_ps_fate

  _platform_one_shot_no_timeout

  run zsh -f -c '
    emulate -R zsh
    source "$1/functions/sys-menu.zsh" || exit 90
    (( ! ${+functions[_zdx_run_with_timeout]} )) || exit 91
    source "$2" || exit 92
    zmodload zsh/datetime || exit 92
    export TMPDIR="$3"
    source "$PLATFORM_WATCHDOG_CLOCK" || exit $?
    local started
    started=$(_zdx_test_monotonic_ns) || exit $?
    _sys_run_with_timeout 1 zsh -fc "emulate -R zsh; sleep 2"
    local -i timeout_rc=$?
    _platform_watchdog_check_duration "$started" 8 "$timeout_rc" || exit $?
    eval "$PLATFORM_PS_FATE"
  ' _ "$TEST_SUITE_ROOT" "$PLATFORM_ONE_SHOT_NO_TIMEOUT" "$PLATFORM_TMP"

  [ "$status" -eq 0 ]
  [ "$output" = "rc=124 ps=alive" ]
  [ -z "$(ls -A "$PLATFORM_TMP")" ]
}

# A TRAPTERM function survives into Zsh subshells. A watchdog that inherited
# one ignored the caller's stop request, kept its caller until the deadline
# and then signaled the finished command's PID.
@test "platform tools: a caller's TRAPTERM cannot hold the watchdog past a finished command" {
  _platform_prepare_watchdog_clock
  run run_zsh '
    source "$PLATFORM_NO_TIMEOUT" || return 90
    export TMPDIR="$PLATFORM_TMP"
    TRAPTERM() { return 0; }
    source "$PLATFORM_WATCHDOG_CLOCK" || return $?
    local started
    started=$(_zdx_test_monotonic_ns) || return $?
    _zdx_run_with_timeout 6 zsh -fc "emulate -R zsh; exit 7"
    local -i command_rc=$?
    _platform_watchdog_check_duration "$started" 3 "$command_rc" || return $?
    print -r -- "rc=$command_rc"
  '

  [ "$status" -eq 0 ]
  [ "$output" = "rc=7" ]
  [ -z "$(ls -A "$PLATFORM_TMP")" ]
}

# The stalled listing receives a TERM every 0.3 s for 8 s, as the held pass
# of a fired watchdog would from repeated stop requests. Each signal must not
# restart the listing's wait: its two-second bound is absolute.
@test "platform tools: repeated stop requests cannot stretch the watchdog's process listing" {
  _platform_prepare_watchdog_clock
  _platform_storming_ps
  _platform_ps_fate

  _platform_one_shot_no_timeout

  run run_zsh '
    source "$PLATFORM_ONE_SHOT_NO_TIMEOUT" || return 90
    export TMPDIR="$PLATFORM_TMP"
    source "$PLATFORM_WATCHDOG_CLOCK" || return $?
    local started
    started=$(_zdx_test_monotonic_ns) || return $?
    _zdx_run_with_timeout 1 zsh -fc "emulate -R zsh; sleep 2"
    local -i timeout_rc=$?
    _platform_watchdog_check_duration "$started" 7 "$timeout_rc" || return $?
    eval "$PLATFORM_PS_FATE"
  '

  [ "$status" -eq 0 ]
  [ "$output" = "rc=124 ps=alive" ]
  [ -z "$(ls -A "$PLATFORM_TMP")" ]
}

@test "platform tools: repeated stop requests cannot stretch the standalone System listing" {
  _platform_prepare_watchdog_clock
  _platform_storming_ps
  _platform_ps_fate

  _platform_one_shot_no_timeout

  run zsh -f -c '
    emulate -R zsh
    source "$1/functions/sys-menu.zsh" || exit 90
    (( ! ${+functions[_zdx_run_with_timeout]} )) || exit 91
    source "$2" || exit 92
    zmodload zsh/datetime || exit 92
    export TMPDIR="$3"
    source "$PLATFORM_WATCHDOG_CLOCK" || exit $?
    local started
    started=$(_zdx_test_monotonic_ns) || exit $?
    _sys_run_with_timeout 1 zsh -fc "emulate -R zsh; sleep 2"
    local -i timeout_rc=$?
    _platform_watchdog_check_duration "$started" 7 "$timeout_rc" || exit $?
    eval "$PLATFORM_PS_FATE"
  ' _ "$TEST_SUITE_ROOT" "$PLATFORM_ONE_SHOT_NO_TIMEOUT" "$PLATFORM_TMP"

  [ "$status" -eq 0 ]
  [ "$output" = "rc=124 ps=alive" ]
  [ -z "$(ls -A "$PLATFORM_TMP")" ]
}

# A stop request that reaches the watchdog while its listing is still being
# written must not cut the listing short: the pass waits for the complete
# listing, within its bound, and signals the whole tree.
@test "platform tools: a stop request during the listing cannot cut the watchdog's pass short" {
  _platform_pass_helpers
  _platform_slow_ps
  _platform_one_shot_no_timeout

  run run_zsh '
    source "$PLATFORM_ONE_SHOT_NO_TIMEOUT" || return 90
    source "$PLATFORM_PASS_HELPERS" || return 90
    export TMPDIR="$PLATFORM_TMP"
    _zdx_run_with_timeout 3 zsh -f "$PLATFORM_TREE"
    _platform_tree_outcome $?
  '

  [ "$status" -eq 0 ]
  [ "$output" = "rc=124 descendant=stopped passes=" ]
  [ -z "$(ls -A "$PLATFORM_TMP")" ]
}

@test "platform tools: a stop request during the listing cannot cut the standalone System pass short" {
  _platform_pass_helpers
  _platform_slow_ps
  _platform_one_shot_no_timeout

  run zsh -f -c '
    emulate -R zsh
    source "$1/functions/sys-menu.zsh" || exit 90
    (( ! ${+functions[_zdx_run_with_timeout]} )) || exit 91
    source "$2" || exit 92
    source "$3" || exit 92
    export TMPDIR="$4"
    _sys_run_with_timeout 3 zsh -f "$PLATFORM_TREE"
    _platform_tree_outcome $?
  ' _ "$TEST_SUITE_ROOT" "$PLATFORM_ONE_SHOT_NO_TIMEOUT" "$PLATFORM_PASS_HELPERS" \
    "$PLATFORM_TMP"

  [ "$status" -eq 0 ]
  [ "$output" = "rc=124 descendant=stopped passes=" ]
  [ -z "$(ls -A "$PLATFORM_TMP")" ]
}

# The caller dies while the watchdog's first command is stalled, so the
# watchdog starts out orphaned. It must still fire, signal the command's tree,
# and exit within 20 s, instead of waiting forever on whatever process adopted
# it.
_platform_orphaned_watchdog_program() {
  export PLATFORM_ORPHAN_PROGRAM
  PLATFORM_ORPHAN_PROGRAM=$(cat <<'ZSH'
zmodload zsh/system zsh/zselect || exit 93
(
  # A resident DEBUG trap would slow every later command of the watchdog,
  # so it removes itself once it has stalled the watchdog.
  TRAPDEBUG() {
    [[ "$ZSH_DEBUG_CMD" == "local -i in_pass=0 stop_requested=0"* ]] || return 0
    unfunction TRAPDEBUG
    print -r -- "${sysparams[pid]}" >| "$HOME/watchdog.pid"
    zselect -t 100 2>/dev/null
    return 0
  }
  print -r -- "${sysparams[pid]}" >| "$HOME/caller.pid"
  "$PLATFORM_BOUNDED" 2 zsh -fc "emulate -R zsh; sleep 30 </dev/null >/dev/null 2>&1 3>&- & wait"
) </dev/null >/dev/null 2>&1 3>&- &
local -i attempt=0
while [[ ! -s "$HOME/watchdog.pid" ]] && (( ++attempt <= 500 )); do zselect -t 2; done
builtin kill -KILL "$(<"$HOME/caller.pid")" 2>/dev/null || exit 94
local watchdog_pid=""
watchdog_pid=$(<"$HOME/watchdog.pid") || exit 95
[[ "$watchdog_pid" == <-> ]] || exit 95
attempt=0
while builtin kill -0 "$watchdog_pid" 2>/dev/null && (( ++attempt <= 1000 )); do
  zselect -t 2
done
if builtin kill -0 "$watchdog_pid" 2>/dev/null; then
  builtin kill -KILL "$watchdog_pid" 2>/dev/null
  print -r -- "watchdog still waits 20 s after its caller died"
  exit 92
fi
print -r -- "watchdog=gone"
ZSH
  )
}

@test "platform tools: a watchdog whose caller died first does not wait forever" {
  _platform_orphaned_watchdog_program

  run run_zsh '
    source "$PLATFORM_NO_TIMEOUT" || return 90
    export TMPDIR="$PLATFORM_TMP"
    PLATFORM_BOUNDED=_zdx_run_with_timeout
    eval "$PLATFORM_ORPHAN_PROGRAM"
  '

  [ "$status" -eq 0 ]
  [ "$output" = "watchdog=gone" ]
}

@test "platform tools: a standalone System watchdog whose caller died first does not wait forever" {
  _platform_orphaned_watchdog_program

  run zsh -f -c '
    emulate -R zsh
    source "$1/functions/sys-menu.zsh" || exit 90
    (( ! ${+functions[_zdx_run_with_timeout]} )) || exit 91
    source "$2" || exit 92
    export TMPDIR="$3"
    PLATFORM_BOUNDED=_sys_run_with_timeout
    eval "$PLATFORM_ORPHAN_PROGRAM"
  ' _ "$TEST_SUITE_ROOT" "$PLATFORM_NO_TIMEOUT" "$PLATFORM_TMP"

  [ "$status" -eq 0 ]
  [ "$output" = "watchdog=gone" ]
}

# A fired watchdog replaces the caller's TRAPTERM before its pass, so the
# caller's stop takes effect once the pass ends: no grace and no KILL pass.
@test "platform tools: a caller's TRAPTERM cannot hold a fired watchdog either" {
  _platform_prepare_watchdog_clock
  _platform_pass_helpers

  run run_zsh '
    source "$PLATFORM_NO_TIMEOUT" || return 90
    source "$PLATFORM_PASS_HELPERS" || return 90
    export TMPDIR="$PLATFORM_TMP"
    _zdx_timeout_signal_tree() {
      _platform_preempted_pass _zdx_timeout_tree_pids "$@"
    }
    PLATFORM_PASS_PAUSE=10
    TRAPTERM() { return 0; }
    source "$PLATFORM_WATCHDOG_CLOCK" || return $?
    local started
    started=$(_zdx_test_monotonic_ns) || return $?
    _zdx_run_with_timeout 3 zsh -f "$PLATFORM_TREE"
    local -i timeout_rc=$?
    _platform_watchdog_check_duration "$started" 8 "$timeout_rc" || return $?
    _platform_tree_outcome $timeout_rc
  '

  [ "$status" -eq 0 ]
  [ "$output" = "rc=124 descendant=stopped passes=TERM" ]
  [ -z "$(ls -A "$PLATFORM_TMP")" ]
}

@test "platform tools: a caller's TRAPTERM cannot hold a fired standalone System watchdog" {
  _platform_prepare_watchdog_clock
  _platform_pass_helpers

  run zsh -f -c '
    emulate -R zsh
    source "$1/functions/sys-menu.zsh" || exit 90
    (( ! ${+functions[_zdx_run_with_timeout]} )) || exit 91
    source "$2" || exit 92
    source "$3" || exit 92
    zmodload zsh/datetime || exit 92
    export TMPDIR="$4"
    _sys_timeout_signal_tree() {
      _platform_preempted_pass _sys_timeout_tree_pids "$@"
    }
    PLATFORM_PASS_PAUSE=10
    TRAPTERM() { return 0; }
    source "$PLATFORM_WATCHDOG_CLOCK" || exit $?
    local started
    started=$(_zdx_test_monotonic_ns) || exit $?
    _sys_run_with_timeout 3 zsh -f "$PLATFORM_TREE"
    local -i timeout_rc=$?
    _platform_watchdog_check_duration "$started" 8 "$timeout_rc" || exit $?
    _platform_tree_outcome $timeout_rc
  ' _ "$TEST_SUITE_ROOT" "$PLATFORM_NO_TIMEOUT" "$PLATFORM_PASS_HELPERS" \
    "$PLATFORM_TMP"

  [ "$status" -eq 0 ]
  [ "$output" = "rc=124 descendant=stopped passes=TERM" ]
  [ -z "$(ls -A "$PLATFORM_TMP")" ]
}

@test "platform tools: a caller's TRAPTERM cannot hold the standalone System watchdog" {
  _platform_prepare_watchdog_clock
  run zsh -f -c '
    emulate -R zsh
    source "$1/functions/sys-menu.zsh" || exit 90
    (( ! ${+functions[_zdx_run_with_timeout]} )) || exit 91
    source "$2" || exit 92
    zmodload zsh/datetime || exit 92
    export TMPDIR="$3"
    TRAPTERM() { return 0; }
    source "$PLATFORM_WATCHDOG_CLOCK" || exit $?
    local started
    started=$(_zdx_test_monotonic_ns) || exit $?
    _sys_run_with_timeout 6 zsh -fc "emulate -R zsh; exit 7"
    local -i command_rc=$?
    _platform_watchdog_check_duration "$started" 3 "$command_rc" || exit $?
    print -r -- "rc=$command_rc"
  ' _ "$TEST_SUITE_ROOT" "$PLATFORM_NO_TIMEOUT" "$PLATFORM_TMP"

  [ "$status" -eq 0 ]
  [ "$output" = "rc=7" ]
  [ -z "$(ls -A "$PLATFORM_TMP")" ]
}

# BSD chmod parses options with getopt(3), which stops at the first operand:
# in `chmod 700 -- path` the `--` becomes a file operand and chmod exits 1.
# This shim reproduces that on Linux so the argument order cannot regress.
_platform_bsd_chmod() {
  local real_chmod
  real_chmod=$(command -v chmod)
  mkdir -p "$TEST_TEMP_DIR/bsd-bin"
  cat > "$TEST_TEMP_DIR/bsd-bin/chmod" <<SH
#!/usr/bin/env bash
operand_seen=0
for argument in "\$@"; do
  if (( operand_seen )) && [[ "\$argument" == -- ]]; then
    printf 'chmod: --: No such file or directory\n' >&2
    exit 1
  fi
  case "\$argument" in
    --) break ;;
    -*) ;;
    *) operand_seen=1 ;;
  esac
done
exec '$real_chmod' "\$@"
SH
  chmod +x "$TEST_TEMP_DIR/bsd-bin/chmod"
  export PATH="$TEST_TEMP_DIR/bsd-bin:$PATH"
}

@test "platform tools: private modes are applied with BSD chmod argument parsing" {
  _platform_bsd_chmod
  export MOCK_FZF_MODE=response
  export MOCK_FZF_RESPONSE=picked

  run run_zsh '
    export TMPDIR="$PLATFORM_TMP"
    local probe="$HOME/order-probe"
    command mkdir -p "$probe" || return 90
    command chmod 700 -- "$probe" 2>/dev/null && return 91
    command chmod -- 700 "$probe" || return 92

    local capture="" REPLY=""
    for capture in _sys_fzf_capture _dev_fzf_capture; do
      REPLY=""
      "$capture" </dev/null >/dev/null || return 95
      [[ "$REPLY" == picked ]] || return 96
    done

    local -a reply=()
    _dev_update_workspace_create || return 97
    _dev_update_workspace_cleanup "${reply[@]}" || return 98
    print -r -- "private modes applied"
  '

  [ "$status" -eq 0 ]
  [ "$output" = "private modes applied" ]
  [ -z "$(ls -A "$PLATFORM_TMP")" ]
}

@test "platform tools: product code never places the option terminator after a mode" {
  run grep -rnE \
    'chmod[[:space:]]+[^-[:space:]][^[:space:]]*[[:space:]]+--([[:space:]]|$)' \
    "$TEST_SUITE_ROOT/functions" "$TEST_SUITE_ROOT/functions.zsh" \
    "$TEST_SUITE_ROOT/completions" "$TEST_SUITE_ROOT/scripts"
  [ "$status" -eq 1 ]
  [ -z "$output" ]
}

@test "platform tools: product code loads only zstat from zsh/stat" {
  # A full zsh/stat load adds a stat builtin that shadows the external stat
  # command in the user's interactive shell for the rest of the session.
  local offenders=""
  offenders=$(grep -rnIE 'zmodload[^#]*zsh/stat' \
    "$TEST_SUITE_ROOT/functions" "$TEST_SUITE_ROOT/functions.zsh" \
    "$TEST_SUITE_ROOT/completions" "$TEST_SUITE_ROOT/scripts" | grep -v -- '-F zsh/stat b:zstat' || true)
  [ -z "$offenders" ]
}

@test "platform tools: suite helpers keep the external stat command" {
  run run_zsh '
    local suite=""
    for suite in dev sys; do
      source "$ZSH_CUSTOM/functions/$suite-menu.zsh" || exit 1
    done
    # Each helper loads zstat; their verdicts do not matter here.
    _zdx_resolve_trusted_dir "$TMPDIR" >/dev/null 2>&1
    _dev_temp_parent_safe >/dev/null 2>&1
    _sys_temp_parent_safe >/dev/null 2>&1
    (( ${+builtins[zstat]} )) || exit 4
    (( ! ${+builtins[stat]} )) || exit 5
    print -r -- "$(whence -w stat)"
  '
  [ "$status" -eq 0 ]
  [[ "$output" != *": builtin"* ]]
}

@test "platform tools: the plugin entrypoint keeps the external stat command" {
  run zsh -fc '
    emulate -R zsh
    source "$1/zdx-suite.plugin.zsh" >/dev/null 2>&1 || exit 3
    (( ${+builtins[zstat]} )) || exit 4
    (( ! ${+builtins[stat]} )) || exit 5
    print -r -- "$(whence -w stat)"
  ' zsh "$TEST_SUITE_ROOT"
  [ "$status" -eq 0 ]
  [[ "$output" != *": builtin"* ]]
}

@test "platform tools: a zero timeout keeps callback changes in the current shell" {
  run run_zsh '
    builtin cd -- "$HOME" || exit 80
    setopt sh_word_split
    _core_options_callback() {
      [[ -o sh_word_split ]] || return 78
      setopt null_glob
      typeset -g CORE_OPTIONS_CALLBACK_EFFECT=visible
      return 23
    }
    _zdx_run_with_timeout 0 _core_options_callback
    local call_rc=$?
    [[ $call_rc == 23 && -o sh_word_split && -o null_glob && "$CORE_OPTIONS_CALLBACK_EFFECT" == visible ]]
  '
  [ "$status" -eq 0 ]
}


@test "platform tools: watchdog callbacks inherit options in a child shell" {
  run run_zsh '
    builtin cd -- "$HOME" || exit 80
    whence() {
      if [[ "$1" == -p && "${@[-1]}" == (timeout|gtimeout) ]]; then
        return 1
      fi
      builtin whence "$@"
    }
    setopt sh_word_split
    typeset -g CORE_OPTIONS_CALLBACK_EFFECT=parent
    _core_options_callback() {
      [[ -o sh_word_split ]] || return 78
      typeset -g CORE_OPTIONS_CALLBACK_EFFECT=child
      print -r -- inherited > "$HOME/callback.options"
      return 23
    }
    _zdx_run_with_timeout 3 _core_options_callback
    local call_rc=$?
    [[ $call_rc == 23 && -o sh_word_split && "$CORE_OPTIONS_CALLBACK_EFFECT" == parent ]] || exit 31
    [[ "$(<"$HOME/callback.options")" == inherited ]]
  '
  [ "$status" -eq 0 ]
}

@test "platform tools: a zero timeout preserves all six callback regex parameters" {
  run run_zsh '
    builtin cd -- "$HOME" || exit 80
    _options_callback() {
      [[ foobarbaz =~ "(bar)" ]] || return 78
      return 7
    }
    _zdx_run_with_timeout 0 _options_callback
    local callback_rc=$?
    [[ "$callback_rc" == 7 && "$MATCH" == bar && "$MBEGIN" == 4 && "$MEND" == 6 ]] || exit 31
    [[ "${match[1]}" == bar && "${mbegin[1]}" == 4 && "${mend[1]}" == 6 ]]
  '
  [ "$status" -eq 0 ]
}

@test "platform tools: core zselect deadlines preserve callback statuses with FORCE_FLOAT" {
  run zsh -f -c '
    emulate -R zsh
    builtin cd -- "$HOME" || exit 80
    if [[ "$2" == zdx ]]; then
      source "$1/functions.zsh" || exit 90
    else
      source "$1/functions/sys-common.zsh" || exit 90
      (( ! ${+functions[_zdx_run_with_timeout]} )) || exit 91
    fi
    zmodload zsh/zselect || exit 77
    source "$PLATFORM_NO_TIMEOUT" || exit 92
    export TMPDIR="$PLATFORM_TMP"
    setopt force_float
    _options_callback() {
      [[ -o force_float ]] || return 78
      print -r -- inherited > "$HOME/callback.options"
      command sleep "$1"
      print -r -- complete > "$HOME/callback.complete"
      return "$2"
    }
    local callback_rc=0
    "_${2}_run_with_timeout" 1 _options_callback 0.2 0 || callback_rc=$?
    [[ "$callback_rc" == 0 && -o force_float ]] || exit 31
    [[ "$(<"$HOME/callback.options")" == inherited ]] || exit 32
    callback_rc=0
    "_${2}_run_with_timeout" 1 _options_callback 0.2 7 || callback_rc=$?
    [[ "$callback_rc" == 7 && -o force_float ]] || exit 33
    command rm -- "$HOME/callback.complete" || exit 34
    callback_rc=0
    "_${2}_run_with_timeout" 1 _options_callback 3 0 || callback_rc=$?
    [[ "$callback_rc" == 124 && -o force_float && ! -e "$HOME/callback.complete" ]] || exit 35
    local -a markers=("$PLATFORM_TMP"/*(DN))
    (( ${#markers} == 0 ))
  ' _ "$TEST_SUITE_ROOT" zdx
  [ "$status" -ne 77 ] || skip "zsh/zselect is unavailable"
  [ "$status" -eq 0 ]
}

@test "platform tools: standalone System zselect deadlines preserve callback statuses with FORCE_FLOAT" {
  run zsh -f -c '
    emulate -R zsh
    builtin cd -- "$HOME" || exit 80
    if [[ "$2" == zdx ]]; then
      source "$1/functions.zsh" || exit 90
    else
      source "$1/functions/sys-common.zsh" || exit 90
      (( ! ${+functions[_zdx_run_with_timeout]} )) || exit 91
    fi
    zmodload zsh/zselect || exit 77
    source "$PLATFORM_NO_TIMEOUT" || exit 92
    export TMPDIR="$PLATFORM_TMP"
    setopt force_float
    _options_callback() {
      [[ -o force_float ]] || return 78
      print -r -- inherited > "$HOME/callback.options"
      command sleep "$1"
      print -r -- complete > "$HOME/callback.complete"
      return "$2"
    }
    local callback_rc=0
    "_${2}_run_with_timeout" 1 _options_callback 0.2 0 || callback_rc=$?
    [[ "$callback_rc" == 0 && -o force_float ]] || exit 31
    [[ "$(<"$HOME/callback.options")" == inherited ]] || exit 32
    callback_rc=0
    "_${2}_run_with_timeout" 1 _options_callback 0.2 7 || callback_rc=$?
    [[ "$callback_rc" == 7 && -o force_float ]] || exit 33
    command rm -- "$HOME/callback.complete" || exit 34
    callback_rc=0
    "_${2}_run_with_timeout" 1 _options_callback 3 0 || callback_rc=$?
    [[ "$callback_rc" == 124 && -o force_float && ! -e "$HOME/callback.complete" ]] || exit 35
    local -a markers=("$PLATFORM_TMP"/*(DN))
    (( ${#markers} == 0 ))
  ' _ "$TEST_SUITE_ROOT" sys
  [ "$status" -ne 77 ] || skip "zsh/zselect is unavailable"
  [ "$status" -eq 0 ]
}
