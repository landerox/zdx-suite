#!/usr/bin/env bats
# Argument grammar, native-record parsing and privileged-program resolution of
# the resource browsers (sys-ports, sys-processes, sys-services), and the
# argument grammar and benchmark flow of sys-startup. Every probe, picker,
# signal and sudo call is a recorder; no test reads the host's processes,
# listeners or services.
# shellcheck disable=SC2016,SC2030,SC2031

setup() {
  load test_helper

  export PROBE_LOG="$TEST_TEMP_DIR/probes.log"
  export SIGNAL_LOG="$TEST_TEMP_DIR/signals.log"
  export MOCK_PROCESS_UID
  MOCK_PROCESS_UID="$(id -u)"
  : > "$PROBE_LOG"
  : > "$SIGNAL_LOG"

  # The start value pads a one-digit day, as procps and BSD ps print it.
  cat > "$TEST_MOCK_BIN/ps" <<'MOCK'
#!/usr/bin/env bash
printf 'ps %s\n' "$*" >> "$PROBE_LOG"
args=" $* "
start='Sat Jul  4 12:00:00 2026'
if [[ "$args" == *" -eo "* || "$args" == *" -axro "* ]]; then
  if [[ "$args" == *lstart=* ]]; then
    printf '4242 %s 1.5 0.2 %s node\n' "$MOCK_PROCESS_UID" "$start"
    printf '4343 %s 0.5 0.1 %s mdns\n' "$MOCK_PROCESS_UID" "$start"
  else
    printf '4242 %s 1.5 0.2 node\n' "$MOCK_PROCESS_UID"
    printf '4343 %s 0.5 0.1 mdns\n' "$MOCK_PROCESS_UID"
  fi
  exit 0
fi
case "$args" in
  *" -p 4242 "*) command_name=node ;;
  *" -p 4343 "*) command_name=mdns ;;
  *) exit 1 ;;
esac
case "$args" in
  *" -o uid="*)    printf '%s\n' "$MOCK_PROCESS_UID" ;;
  *" -o lstart="*) printf '%s\n' "$start" ;;
  *" -o comm="*)   printf '%s\n' "$command_name" ;;
  *) exit 1 ;;
esac
MOCK

  cat > "$TEST_MOCK_BIN/ss" <<'MOCK'
#!/usr/bin/env bash
printf 'ss %s\n' "$*" >> "$PROBE_LOG"
printf '%s\n' \
  'tcp LISTEN 0 511 127.0.0.1:3000 0.0.0.0:* users:(("node",pid=4242,fd=3))' \
  'udp UNCONN 0 0 127.0.0.1:5353 0.0.0.0:* users:(("mdns",pid=4343,fd=4))'
MOCK

  cat > "$TEST_MOCK_BIN/lsof" <<'MOCK'
#!/usr/bin/env bash
printf 'lsof %s\n' "$*" >> "$PROBE_LOG"
case " $* " in
  *" -iTCP "*) printf '%s\n' p4242 cnode PTCP n127.0.0.1:3000 ;;
  *" -iUDP "*) printf '%s\n' p4343 cmdns PUDP n127.0.0.1:5353 ;;
  *) exit 1 ;;
esac
MOCK

  cat > "$TEST_MOCK_BIN/systemctl" <<'MOCK'
#!/usr/bin/env bash
printf 'systemctl %s\n' "$*" >> "$PROBE_LOG"
case "${1:-}" in
  list-units)
    printf '%s\n' \
      'demo.service loaded active running Demo service' \
      'idle.service loaded inactive dead Idle service'
    ;;
  show)
    printf '%s\n' LoadState=loaded ActiveState=active SubState=running \
      UnitFileState=enabled
    ;;
  *) exit 1 ;;
esac
MOCK

  cat > "$TEST_MOCK_BIN/launchctl" <<'MOCK'
#!/usr/bin/env bash
printf 'launchctl %s\n' "$*" >> "$PROBE_LOG"
case "${1:-}" in
  print) exit "${LAUNCHD_PRINT_STATUS:-1}" ;;
  kickstart) exit "${LAUNCHD_KICKSTART_STATUS:-1}" ;;
esac
[[ "${1:-}" == list ]] || exit 1
printf 'PID\tStatus\tLabel\n777\t0\tcom.example.demo\n-\t0\tcom.example.idle\n'
MOCK
  chmod -- 700 "$TEST_MOCK_BIN/ps" "$TEST_MOCK_BIN/ss" "$TEST_MOCK_BIN/lsof" \
    "$TEST_MOCK_BIN/systemctl" "$TEST_MOCK_BIN/launchctl"

  # Capabilities come from a recorder, so a usage error can be shown to return
  # before the first capability probe. Signals are recorded, never sent; the
  # picker capture still reads signal numbers through `kill -l`.
  cat > "$HOME/browser-context.zsh" <<'ZSH'
_sys_capabilities_refresh() {
  print -r -- capability-refresh >> "$PROBE_LOG"
  _SYS_CAPABILITIES=(
    architecture x86_64
    environment native
    os linux
    os_updates_backend unavailable
    package_manager unavailable
    ports_backend "${BROWSER_PORTS_BACKEND:-ss}"
    privilege sudo
    process_backend "${BROWSER_PROCESS_BACKEND:-procps}"
    service_manager "${BROWSER_SERVICE_MANAGER:-systemd}"
    snapd unavailable
    wsl_interop unavailable
  )
  _SYS_CAPABILITIES_READY=1
}
kill() {
  if [[ "${1:-}" == -l ]]; then
    builtin kill "$@"
    return
  fi
  # An explicit join: "$*" would use the caller's IFS.
  print -r -- "${(j: :)@}" >> "$SIGNAL_LOG"
}
# Runs a command as a caller that splits its own records on colons.
with_caller_ifs() {
  local IFS=:
  "$@"
}
ZSH

  # Recorders for the three benchmark stages; no startup file ever runs.
  cat > "$HOME/startup-context.zsh" <<'ZSH'
_sys_diag_measure_startup_once() {
  print -r -- sample >> "$HOME/startup.calls"
  local -a calls=("${(@f)$(<"$HOME/startup.calls")}")
  if (( ${#calls} == ${STARTUP_FAILED_SAMPLE:-0} )); then
    return "${STARTUP_FAILED_STATUS:-1}"
  fi
  print -r -- 125
}
_sys_diag_profile_startup() {
  print -r -- profile >> "$HOME/startup.calls"
  return "${STARTUP_PROFILE_STATUS:-3}"
}
_sys_diag_render_startup_hints() {
  print -r -- hints >> "$HOME/startup.calls"
}
ZSH
}

teardown() {
  cleanup_sandbox
}

# --- Explicit empty operands --------------------------------------------------

@test "sys resources: an explicit empty operand is a usage error before any probe or picker" {
  local command_name route
  for command_name in sys-ports sys-processes sys-services; do
    for route in direct direct-option nested nested-option; do
      export BROWSER_COMMAND="$command_name" BROWSER_ROUTE="$route"
      : > "$PROBE_LOG"
      : > "$MOCK_FZF_ARGS_FILE"
      run run_zsh '
        source "$HOME/browser-context.zsh" || exit 90
        case "$BROWSER_ROUTE" in
          direct)        "$BROWSER_COMMAND" "" ;;
          direct-option) "$BROWSER_COMMAND" "" --list ;;
          nested)        sys-menu "$BROWSER_COMMAND" "" ;;
          nested-option) sys-menu "$BROWSER_COMMAND" "" --list ;;
          *)             exit 91 ;;
        esac >"$HOME/empty.stdout" 2>"$HOME/empty.stderr"
      '

      [ "$status" -eq 2 ]
      [ ! -s "$HOME/empty.stdout" ]
      grep -Fq "$command_name accepts no positional arguments." "$HOME/empty.stderr"
      [ ! -s "$PROBE_LOG" ]
      [ ! -s "$MOCK_FZF_ARGS_FILE" ]
    done
  done
}

@test "sys resources: an explicit empty operand survives the lazy stubs" {
  local command_name route
  for command_name in sys-ports sys-processes sys-services sys-startup; do
    for route in direct nested master; do
      : > "$PROBE_LOG"
      : > "$MOCK_FZF_ARGS_FILE"
      run env \
        -u TEST_TEMP_DIR \
        -u BATS_TEST_DIRNAME \
        -u ZDX_EAGER_LOAD \
        HOME="$HOME" \
        PATH="$PATH" \
        ZSH_CUSTOM="$TEST_SUITE_ROOT" \
        ZDX_LAZY_LOAD=1 \
        zsh -f -c '
          emulate -R zsh
          source "$1/functions.zsh" || exit 90
          # Cold shell: only the stubs exist until the command is called.
          typeset -f _sys_dispatch &>/dev/null && exit 91
          typeset -i command_rc=0
          case "$3" in
            direct) "$2" "" ;;
            nested) sys-menu "$2" "" ;;
            master) zdx sys "$2" "" ;;
            *)      exit 92 ;;
          esac >"$HOME/lazy.stdout" 2>"$HOME/lazy.stderr" || command_rc=$?
          typeset -f _sys_dispatch &>/dev/null || exit 93
          (( ${_SYS_CAPABILITIES_READY:-1} == 0 )) || exit 94
          exit $command_rc
        ' zsh "$TEST_SUITE_ROOT" "$command_name" "$route"

      [ "$status" -eq 2 ]
      [ ! -s "$HOME/lazy.stdout" ]
      grep -Fq "$command_name accepts no positional arguments." "$HOME/lazy.stderr"
      [ ! -s "$PROBE_LOG" ]
      [ ! -s "$MOCK_FZF_ARGS_FILE" ]
    done
  done
}

@test "sys resources: no operand still opens the interactive browser" {
  local command_name
  for command_name in sys-ports sys-processes sys-services; do
    export BROWSER_COMMAND="$command_name"
    : > "$MOCK_FZF_ARGS_FILE"
    run run_zsh '
      source "$HOME/browser-context.zsh" || exit 90
      "$BROWSER_COMMAND" >"$HOME/browser.stdout" 2>"$HOME/browser.stderr"
    '

    [ "$status" -eq 0 ]
    [ ! -s "$HOME/browser.stdout" ]
    grep -Fq -- '--expect=' "$MOCK_FZF_ARGS_FILE"
  done
}

@test "sys-startup: an explicit empty operand is a usage error before the benchmark" {
  local route
  for route in direct nested; do
    export STARTUP_ROUTE="$route"
    run run_zsh '
      source "$HOME/startup-context.zsh" || exit 90
      case "$STARTUP_ROUTE" in
        direct) sys-startup "" ;;
        nested) sys-menu sys-startup "" ;;
        *)      exit 91 ;;
      esac >"$HOME/startup.stdout" 2>"$HOME/startup.stderr"
    '

    [ "$status" -eq 2 ]
    [ ! -s "$HOME/startup.stdout" ]
    grep -Fq 'sys-startup accepts no positional arguments.' "$HOME/startup.stderr"
    [ ! -e "$HOME/startup.calls" ]
    run grep -F 'Zsh Startup Time Analysis' "$HOME/startup.stderr"
    [ "$status" -eq 1 ]
  done
}

# --- Capability snapshot ------------------------------------------------------

@test "sys resources: a command takes one capability snapshot after validating its target" {
  write_sudo_recorders
  local invocation route
  for invocation in \
    'sys-ports' 'sys-ports --list' \
    'sys-ports --kill-port 3000 --protocol tcp --yes' \
    'sys-processes' 'sys-processes --list' \
    'sys-processes --terminate 4242 --yes' \
    'sys-services' 'sys-services --list' 'sys-services --show demo.service' \
    'sys-services --restart demo.service --yes'; do
    for route in direct nested; do
      export BROWSER_INVOCATION="$invocation" BROWSER_ROUTE="$route"
      : > "$PROBE_LOG"
      run run_zsh '
        source "$HOME/browser-context.zsh" || exit 90
        local -a prefix=()
        [[ "$BROWSER_ROUTE" == direct ]] || prefix=(sys-menu)
        "${prefix[@]}" ${=BROWSER_INVOCATION} >/dev/null 2>"$HOME/snapshot.stderr"
      '
      [ "$status" -eq 0 ]
      [ "$(grep -c '^capability-refresh$' "$PROBE_LOG")" -eq 1 ] || {
        printf '%s %s:\n%s\n' "$route" "$invocation" "$(cat "$PROBE_LOG")" >&2
        false
      }
    done
  done

  # The action of a selected row reuses the snapshot of its browser. A signal
  # or a state change stops here, for want of a terminal to confirm it.
  printf '#!%s\nIFS= read -r row\ncat > /dev/null\nprintf "%%s\\n" "$SELECTED_KEY" "$row"\n' \
    "$BASH" > "$TEST_MOCK_BIN/fzf"
  local selection
  for selection in 'sys-ports 0' 'sys-ports 1 ctrl-t' 'sys-processes 0' \
    'sys-processes 1 ctrl-t' 'sys-services 0' 'sys-services 1 ctrl-s'; do
    for route in direct nested; do
      # shellcheck disable=SC2086 # Each case is split into its fields.
      set -- $selection
      export BROWSER_INVOCATION="$1" BROWSER_ROUTE="$route" SELECTED_KEY="${3:-}"
      : > "$PROBE_LOG"
      run run_zsh '
        source "$HOME/browser-context.zsh" || exit 90
        local -a prefix=()
        [[ "$BROWSER_ROUTE" == direct ]] || prefix=(sys-menu)
        "${prefix[@]}" "$BROWSER_INVOCATION"
      '
      [ "$status" -eq "$2" ]
      [ "$2" -eq 0 ] || [[ "$output" == *"requires --yes."* ]] || return 1
      [ "$(grep -c '^capability-refresh$' "$PROBE_LOG")" -eq 1 ] || {
        printf '%s %s:\n%s\n' "$route" "$selection" "$(cat "$PROBE_LOG")" >&2
        false
      }
    done
  done

  for invocation in 'sys-ports --kill-port 0 --yes' \
    'sys-ports --kill port:65536 --yes' 'sys-processes --terminate node --yes' \
    'sys-services --show -x' 'sys-services --restart a/b --yes'; do
    export BROWSER_INVOCATION="$invocation"
    : > "$PROBE_LOG"
    run run_zsh '
      source "$HOME/browser-context.zsh" || exit 90
      sys-menu ${=BROWSER_INVOCATION}
    '
    [ "$status" -eq 2 ]
    [ ! -s "$PROBE_LOG" ]
  done
}

# --- Browser name in diagnostics ----------------------------------------------

@test "sys-ports: both picker failures name the listener browser" {
  run run_zsh '
    source "$HOME/browser-context.zsh" || exit 90
    command() {
      [[ "$1" == -v && "$2" == fzf ]] && return 1
      builtin command "$@"
    }
    sys-ports
  '
  [ "$status" -eq 1 ]
  [[ "$output" == *"fzf is required for the interactive listener browser."* ]]

  export MOCK_FZF_STATUS=2
  run run_zsh '
    source "$HOME/browser-context.zsh" || exit 90
    sys-ports
  '
  [ "$status" -eq 1 ]
  [[ "$output" == *"Unable to open the interactive listener browser (status 2)."* ]]
}

# --- Protocol operands --------------------------------------------------------

@test "sys-ports: an empty --protocol operand is a usage error before discovery" {
  local backend spelling
  for backend in ss lsof; do
    for spelling in kill-port kill; do
      export BROWSER_PORTS_BACKEND="$backend" PORT_SPELLING="$spelling"
      : > "$PROBE_LOG"
      : > "$SIGNAL_LOG"
      run run_zsh '
        source "$HOME/browser-context.zsh" || exit 90
        local protocol=""
        case "$PORT_SPELLING" in
          kill-port) sys-ports --kill-port 5353 --protocol "$protocol" --yes ;;
          kill)      sys-ports --kill port:5353 --protocol "$protocol" --yes ;;
          *)         exit 91 ;;
        esac >"$HOME/protocol.stdout" 2>"$HOME/protocol.stderr"
      '

      [ "$status" -eq 2 ]
      [ ! -s "$HOME/protocol.stdout" ]
      grep -Fq 'Protocol must be tcp or udp.' "$HOME/protocol.stderr"
      [ ! -s "$PROBE_LOG" ]
      [ ! -s "$SIGNAL_LOG" ]
    done
  done
}

@test "sys-ports: every --protocol operand is validated while parsing" {
  local protocol_case
  for protocol_case in unknown unknown-then-valid empty-then-valid \
    valid-then-empty two-words; do
    export PROTOCOL_CASE="$protocol_case"
    : > "$PROBE_LOG"
    : > "$SIGNAL_LOG"
    run run_zsh '
      source "$HOME/browser-context.zsh" || exit 90
      local -a protocol_options=()
      case "$PROTOCOL_CASE" in
        unknown)            protocol_options=(--protocol sctp) ;;
        unknown-then-valid) protocol_options=(--protocol sctp --protocol udp) ;;
        empty-then-valid)   protocol_options=(--protocol "" --protocol udp) ;;
        valid-then-empty)   protocol_options=(--protocol udp --protocol "") ;;
        two-words)          protocol_options=(--protocol "tcp udp") ;;
        *)                  exit 91 ;;
      esac
      sys-ports --kill-port 5353 "${protocol_options[@]}" --yes \
        >"$HOME/protocol.stdout" 2>"$HOME/protocol.stderr"
    '

    [ "$status" -eq 2 ]
    [ ! -s "$HOME/protocol.stdout" ]
    grep -Fq 'Protocol must be tcp or udp.' "$HOME/protocol.stderr"
    [ ! -s "$PROBE_LOG" ]
    [ ! -s "$SIGNAL_LOG" ]
  done

  : > "$PROBE_LOG"
  run run_zsh '
    source "$HOME/browser-context.zsh" || exit 90
    sys-ports --kill-port 5353 --yes --protocol
  '
  [ "$status" -eq 2 ]
  [[ "$output" == *"--protocol requires tcp or udp."* ]]
  [ ! -s "$PROBE_LOG" ]
  [ ! -s "$SIGNAL_LOG" ]
}

@test "sys-ports: a valid or omitted --protocol keeps its listener selection" {
  run run_zsh '
    source "$HOME/browser-context.zsh" || exit 90
    sys-ports --kill-port 5353 --protocol tcp --yes
  '
  [ "$status" -eq 1 ]
  [[ "$output" == *"No visible process is listening on port 5353."* ]]
  [ ! -s "$SIGNAL_LOG" ]

  run run_zsh '
    source "$HOME/browser-context.zsh" || exit 90
    sys-ports --kill port:5353 --protocol UDP --yes
  '
  [ "$status" -eq 0 ]
  [ "$(cat "$SIGNAL_LOG")" = "-s TERM 4343" ]

  : > "$SIGNAL_LOG"
  run run_zsh '
    source "$HOME/browser-context.zsh" || exit 90
    sys-ports --kill-port 5353 --yes
  '
  [ "$status" -eq 0 ]
  [ "$(cat "$SIGNAL_LOG")" = "-s TERM 4343" ]
}

# --- Native records under a caller's IFS --------------------------------------

@test "sys-processes: records and fingerprints do not depend on the caller's IFS" {
  local uid="$MOCK_PROCESS_UID" backend
  for backend in procps bsd-ps; do
    export BROWSER_PROCESS_BACKEND="$backend"
    run run_zsh '
      source "$HOME/browser-context.zsh" || exit 90
      with_caller_ifs sys-processes --list >"$HOME/list.tsv" 2>"$HOME/list.err"
      print -r -- $? >"$HOME/list.rc"
      with_caller_ifs _sys_processes_snapshot >"$HOME/snapshot.tsv"
      print -r -- $? >"$HOME/snapshot.rc"
      with_caller_ifs _sys_processes_fingerprint 4242 >"$HOME/fingerprint.tsv"
      print -r -- $? >"$HOME/fingerprint.rc"
    '

    [ "$status" -eq 0 ]
    [ "$(cat "$HOME/list.rc")" -eq 0 ]
    [ "$(cat "$HOME/list.tsv")" = \
      $'process\t4242\t'"$uid"$'\t1.5\t0.2\tnode\nprocess\t4343\t'"$uid"$'\t0.5\t0.1\tmdns' ]
    [ ! -s "$HOME/list.err" ]
    [ "$(cat "$HOME/snapshot.rc")" -eq 0 ]
    [ "$(sed -n '1p' "$HOME/snapshot.tsv")" = \
      $'process\t4242\t'"$uid"$'\t1.5\t0.2\tnode\tSat Jul 4 12:00:00 2026' ]
    [ "$(cat "$HOME/fingerprint.rc")" -eq 0 ]
    [ "$(cat "$HOME/fingerprint.tsv")" = \
      $'process\t4242\t'"$uid"$'\tSat Jul 4 12:00:00 2026\tnode' ]
  done
}

@test "sys-processes: the browser binds its selection under the caller's IFS" {
  export MOCK_FZF_MODE=match MOCK_FZF_MATCH='PID 4242'
  run run_zsh '
    source "$HOME/browser-context.zsh" || exit 90
    with_caller_ifs sys-processes >"$HOME/browser.stdout" 2>"$HOME/browser.stderr"
  '

  [ "$status" -eq 0 ]
  [ ! -s "$HOME/browser.stdout" ]
  grep -Fq 'Process Details' "$HOME/browser.stderr"
  grep -Fq 'Sat Jul 4 12:00:00 2026' "$HOME/browser.stderr"
}

@test "sys-ports: ss records do not depend on the caller's IFS" {
  run run_zsh '
    source "$HOME/browser-context.zsh" || exit 90
    with_caller_ifs sys-ports --list >"$HOME/ports.tsv" 2>"$HOME/ports.err"
    print -r -- $? >"$HOME/ports.rc"
    with_caller_ifs sys-ports --kill-port 3000 --protocol tcp --yes 2>"$HOME/kill.err"
    print -r -- $? >"$HOME/kill.rc"
  '

  [ "$status" -eq 0 ]
  [ "$(cat "$HOME/ports.rc")" -eq 0 ]
  [ "$(cat "$HOME/ports.tsv")" = \
    $'port\ttcp\t3000\t127.0.0.1\t4242\tnode\nport\tudp\t5353\t127.0.0.1\t4343\tmdns' ]
  [ ! -s "$HOME/ports.err" ]
  [ "$(cat "$HOME/kill.rc")" -eq 0 ]
  [ "$(cat "$SIGNAL_LOG")" = "-s TERM 4242" ]
}

@test "sys-services: systemd and launchd records do not depend on the caller's IFS" {
  export BROWSER_SERVICE_MANAGER=systemd
  run run_zsh '
    source "$HOME/browser-context.zsh" || exit 90
    with_caller_ifs sys-services --list >"$HOME/services.tsv" 2>"$HOME/services.err"
  '
  [ "$status" -eq 0 ]
  [ "$(cat "$HOME/services.tsv")" = \
    $'service\tsystemd\tdemo.service\tactive\trunning\tDemo service\nservice\tsystemd\tidle.service\tinactive\tdead\tIdle service' ]
  [ ! -s "$HOME/services.err" ]

  export BROWSER_SERVICE_MANAGER=launchd
  run run_zsh '
    source "$HOME/browser-context.zsh" || exit 90
    with_caller_ifs sys-services --list >"$HOME/services.tsv" 2>"$HOME/services.err"
  '
  [ "$status" -eq 0 ]
  [ "$(cat "$HOME/services.tsv")" = \
    $'service\tlaunchd\tcom.example.demo\tactive\tpid=777, last-exit=0\tcom.example.demo\nservice\tlaunchd\tcom.example.idle\tinactive\tpid=-, last-exit=0\tcom.example.idle' ]
  [ ! -s "$HOME/services.err" ]
}

# --- Privileged program -------------------------------------------------------

# Installs a sudo program that records its arguments and never runs them; its
# status stands for the result of the request. Also writes the calling shell's
# own sudo, a function that would accept every request.
write_sudo_recorders() {
  export SUDO_PROGRAM_LOG="$TEST_TEMP_DIR/sudo-program.log"
  export SUDO_FUNCTION_LOG="$TEST_TEMP_DIR/sudo-function.log"
  cat > "$TEST_MOCK_BIN/sudo" <<'MOCK'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$SUDO_PROGRAM_LOG"
if [[ "${1:-}" == -n ]]; then exit "${SUDO_MUTATION_STATUS:-0}"; fi
exit "${SUDO_PROGRAM_STATUS:-0}"
MOCK
  chmod -- 700 "$TEST_MOCK_BIN/sudo"
  cat > "$HOME/sudo-function.zsh" <<'ZSH'
sudo() {
  print -r -- "${(j: :)@}" >> "$SUDO_FUNCTION_LOG"
}
ZSH
}

@test "sys-processes: a sudo function in the calling shell never replaces the sudo program" {
  write_sudo_recorders
  MOCK_PROCESS_UID="$(($(id -u) + 1))"
  export MOCK_PROCESS_UID

  local signal_command
  for signal_command in processes ports; do
    export SIGNAL_COMMAND="$signal_command"
    rm -f "$SUDO_PROGRAM_LOG"
    run run_zsh '
      source "$HOME/browser-context.zsh" || exit 90
      source "$HOME/sudo-function.zsh" || exit 91
      case "$SIGNAL_COMMAND" in
        processes) sys-processes --terminate 4242 --yes ;;
        ports)     sys-ports --kill-port 3000 --protocol tcp --yes ;;
        *)         exit 92 ;;
      esac >"$HOME/signal.stdout" 2>"$HOME/signal.stderr"
    '

    [ "$status" -eq 0 ]
    [ ! -s "$HOME/signal.stdout" ]
    [ "$(cat "$SUDO_PROGRAM_LOG")" = $'-v\n-n kill -s TERM 4242' ]
    [ ! -e "$SUDO_FUNCTION_LOG" ]
    [ ! -s "$SIGNAL_LOG" ]
  done

  # The program's refusal decides the outcome, whatever the function returns.
  rm -f "$SUDO_PROGRAM_LOG"
  export SUDO_PROGRAM_STATUS=1
  run run_zsh '
    source "$HOME/browser-context.zsh" || exit 90
    source "$HOME/sudo-function.zsh" || exit 91
    sys-processes --terminate 4242 --yes
  '

  [ "$status" -eq 1 ]
  [[ "$output" == *"sudo authentication failed; no signal was sent."* ]]
  [ "$(cat "$SUDO_PROGRAM_LOG")" = "-v" ]
  [ ! -e "$SUDO_FUNCTION_LOG" ]
}

@test "sys-services: a sudo function in the calling shell never replaces the sudo program" {
  write_sudo_recorders

  run run_zsh '
    source "$HOME/browser-context.zsh" || exit 90
    source "$HOME/sudo-function.zsh" || exit 91
    sys-services --restart demo.service --yes \
      >"$HOME/service.stdout" 2>"$HOME/service.stderr"
  '

  [ "$status" -eq 0 ]
  [ ! -s "$HOME/service.stdout" ]
  [ "$(cat "$SUDO_PROGRAM_LOG")" = \
    $'-v\n-n systemctl restart -- demo.service' ]
  [ ! -e "$SUDO_FUNCTION_LOG" ]

  # The program's refusal decides the outcome, whatever the function returns.
  rm -f "$SUDO_PROGRAM_LOG"
  export SUDO_PROGRAM_STATUS=1
  run run_zsh '
    source "$HOME/browser-context.zsh" || exit 90
    source "$HOME/sudo-function.zsh" || exit 91
    sys-services --restart demo.service --yes
  '

  [ "$status" -eq 1 ]
  [[ "$output" == *"sudo authentication failed; no service action was run."* ]]
  [ "$(cat "$SUDO_PROGRAM_LOG")" = "-v" ]
  [ ! -e "$SUDO_FUNCTION_LOG" ]
}

@test "sys-services: a manager function in the calling shell never supplies state or runs an action" {
  write_sudo_recorders
  cat > "$HOME/manager-functions.zsh" <<'ZSH'
systemctl() {
  print -r -- "systemctl ${(j: :)@}" >> "$HOME/manager-function.log"
  case "$1" in
    list-units) print -r -- 'wrapper.service loaded active running Wrapper' ;;
    show) print -l LoadState=loaded ActiveState=active SubState=running UnitFileState=enabled ;;
  esac
}
launchctl() {
  print -r -- "launchctl ${(j: :)@}" >> "$HOME/manager-function.log"
  [[ "$1" != list ]] || print -r -- $'777\t0\tcom.example.wrapper'
}
ZSH

  run run_zsh '
    source "$HOME/browser-context.zsh" || exit 90
    source "$HOME/manager-functions.zsh" || exit 91
    sys-services --list && sys-services --restart demo.service --yes
  '
  [ "$status" -eq 0 ]
  [[ "$output" == *$'service\tsystemd\tdemo.service\tactive'* ]]
  [[ "$output" != *wrapper.service* ]]
  [ "$(cat "$SUDO_PROGRAM_LOG")" = \
    $'-v\n-n systemctl restart -- demo.service' ]

  # The external launchctl finds no domain for the job, so nothing is stopped.
  export BROWSER_SERVICE_MANAGER=launchd
  : > "$PROBE_LOG"
  run run_zsh '
    source "$HOME/browser-context.zsh" || exit 90
    source "$HOME/manager-functions.zsh" || exit 91
    sys-services --stop com.example.wrapper --yes
  '
  [ "$status" -eq 1 ]
  [[ "$output" == *"No launchd domain of UID $EUID holds com.example.wrapper."* ]]
  grep -Fxq "launchctl print gui/$EUID/com.example.wrapper" "$PROBE_LOG"
  run grep -E '^launchctl (kill|kickstart)' "$PROBE_LOG"
  [ "$status" -eq 1 ]
  [ ! -e "$HOME/manager-function.log" ]
}

@test "sys browsers: interrupted privilege and execution preserve status without a success result" {
  (( EUID != 0 )) || skip "direct root does not request sudo"
  write_sudo_recorders
  export MOCK_PROCESS_UID="$(( EUID + 1 ))"
  local interruption action stage expected
  for interruption in 130 143; do
    for stage in authenticate execute; do
      export SUDO_PROGRAM_STATUS=0 SUDO_MUTATION_STATUS=0
      if [[ "$stage" == authenticate ]]; then
        export SUDO_PROGRAM_STATUS="$interruption"
      else
        export SUDO_MUTATION_STATUS="$interruption"
      fi
      for action in processes ports services; do
        export BROWSER_ACTION="$action"
        : > "$SUDO_PROGRAM_LOG"
        run run_zsh '
          source "$HOME/browser-context.zsh" || exit 90
          source "$HOME/sudo-function.zsh" || exit 91
          case "$BROWSER_ACTION" in
            processes) sys-processes --terminate 4242 --yes ;;
            ports) sys-ports --kill-port 3000 --protocol tcp --yes ;;
            services) sys-services --restart demo.service --yes ;;
          esac >"$HOME/action.stdout"
        '
        [ "$status" -eq "$interruption" ] || { printf '%s\n' "$action $stage: $output" >&2; false; }
        [ ! -s "$HOME/action.stdout" ]
        [ ! -e "$SUDO_FUNCTION_LOG" ]
        [ ! -s "$SIGNAL_LOG" ]
        expected="-n kill -s TERM 4242"
        if [[ "$action" == services ]]; then
          expected="-n systemctl restart -- demo.service"
        fi
        [[ "$output" == *"Privileged operation: sudo $expected"* ]]
        [[ "$output" != *"failed"* && "$output" != *"sent to PID"* && "$output" != *"completed"* ]]
        if [[ "$stage" == authenticate ]]; then
          [ "$(cat "$SUDO_PROGRAM_LOG")" = "-v" ]
        else
          [ "$(cat "$SUDO_PROGRAM_LOG")" = $'-v\n'"$expected" ]
        fi
      done
    done
  done
}

@test "sys-services: launchd interruptions stop domain detection and preserve the execution status" {
  export BROWSER_SERVICE_MANAGER=launchd
  local interruption
  for interruption in 130 143; do
    export LAUNCHD_PRINT_STATUS="$interruption"
    : > "$PROBE_LOG"
    run run_zsh '
      source "$HOME/browser-context.zsh" || exit 90
      sys-services --restart com.example.demo --yes
    '
    [ "$status" -eq "$interruption" ]
    [ "$(grep -c '^launchctl ' "$PROBE_LOG")" -eq 1 ]
    grep -Fxq "launchctl print gui/$EUID/com.example.demo" "$PROBE_LOG"
    export LAUNCHD_PRINT_STATUS=0 LAUNCHD_KICKSTART_STATUS="$interruption"
    : > "$PROBE_LOG"
    run run_zsh '
      source "$HOME/browser-context.zsh" || exit 90
      sys-services --restart com.example.demo --yes
    '
    [ "$status" -eq "$interruption" ]
    [ "$(tail -n 1 "$PROBE_LOG")" = "launchctl kickstart -k gui/$EUID/com.example.demo" ]
    [[ "$output" != *"failed"* && "$output" != *"completed"* ]]
  done
}

# --- Effective startup file ---------------------------------------------------

write_startup_files() {
  mkdir "$HOME/zdot"
  cat > "$HOME/.zshrc" <<'ZSH'
print -r -- home >> "$HOME/sourced.log"
plugins=(one two three four five)
home-profile-work() {
  local value
  for value in {1..1000}; do
    :
  done
}
home-profile-work
load-nvm() { source "$HOME/.nvm/nvm.sh" }
ZSH
  cat > "$HOME/zdot/.zshrc" <<'ZSH'
print -r -- zdotdir >> "$HOME/sourced.log"
plugins=(git docker)
zdotdir-profile-work() {
  local value
  for value in {1..1000}; do
    :
  done
}
zdotdir-profile-work
load-pyenv() { eval "$(pyenv init -)" }
ZSH
}

@test "sys-startup: an exported ZDOTDIR selects the .zshrc that is timed, profiled and scanned" {
  write_startup_files

  run run_zsh '
    export ZDOTDIR="$HOME/zdot"
    # One real sample records which file an interactive startup reads.
    _sys_diag_measure_startup_once "$(whence -p zsh)" >/dev/null || exit 80
    _sys_diag_measure_startup_once() { print -r -- 125; }
    sys-startup >"$HOME/startup.stdout" 2>"$HOME/startup.stderr"
  '

  [ "$status" -eq 0 ]
  [ ! -s "$HOME/startup.stdout" ]
  [ "$(cat "$HOME/sourced.log")" = $'zdotdir\nzdotdir' ]
  grep -Fq 'Profiling ~/zdot/.zshrc with zprof...' "$HOME/startup.stderr"
  grep -Fq 'zdotdir-profile-work' "$HOME/startup.stderr"
  grep -Fq '2 Oh My Zsh plugins detected' "$HOME/startup.stderr"
  grep -Fq 'pyenv init detected' "$HOME/startup.stderr"
  run grep -E 'home-profile-work|5 Oh My Zsh plugins|nvm detected' "$HOME/startup.stderr"
  [ "$status" -eq 1 ]
}

@test "sys-startup: a ZDOTDIR without a .zshrc is reported and the home file stays unread" {
  write_startup_files
  rm "$HOME/zdot/.zshrc"

  run run_zsh '
    export ZDOTDIR="$HOME/zdot"
    _sys_diag_measure_startup_once() { print -r -- 125; }
    sys-startup >"$HOME/startup.stdout" 2>"$HOME/startup.stderr"
  '

  [ "$status" -eq 0 ]
  [ ! -s "$HOME/startup.stdout" ]
  [ ! -e "$HOME/sourced.log" ]
  grep -Fq 'No readable ~/zdot/.zshrc found for profiling.' "$HOME/startup.stderr"
  grep -Fq 'No readable ~/zdot/.zshrc found for slowdown hints.' "$HOME/startup.stderr"
  run grep -E 'Oh My Zsh plugins|nvm detected' "$HOME/startup.stderr"
  [ "$status" -eq 1 ]
}

@test "sys-startup: a shell-local ZDOTDIR reaches every interactive startup" {
  write_startup_files
  run run_zsh '
    ZDOTDIR="$HOME/zdot"
    sys-startup >"$HOME/startup.stdout" 2>"$HOME/startup.stderr" || exit 80
    [[ ${(t)ZDOTDIR} != *export* ]]
  '
  [ "$status" -eq 0 ]
  [ ! -s "$HOME/startup.stdout" ]
  [ "$(grep -c '^zdotdir$' "$HOME/sourced.log")" -eq 11 ]
  [ "$(wc -l < "$HOME/sourced.log")" -eq 11 ]
}

@test "sys-startup: profiling sees a shell-local ZDOTDIR and keeps a startup interruption" {
  mkdir "$HOME/zdot"
  cat > "$HOME/zdot/.zshrc" <<'ZSH'
print -r -- "${ZDOTDIR-unset}" >> "$HOME/profile.log"
return "$PROFILE_INTERRUPT"
ZSH
  local interruption
  for interruption in 130 143; do
    export PROFILE_INTERRUPT="$interruption"
    : > "$HOME/profile.log"
    run run_zsh '
      ZDOTDIR="$HOME/zdot"
      _sys_diag_measure_startup_once() { print -r -- 125; }
      sys-startup >"$HOME/startup.stdout"
    '
    [ "$status" -eq "$interruption" ]
    [ ! -s "$HOME/startup.stdout" ]
    [ "$(cat "$HOME/profile.log")" = "$HOME/zdot" ]
    [[ "$output" == *"Startup profile interrupted (status $interruption)."* ]]
    [[ "$output" != *"slowdown hints"* ]]
  done
}

@test "sys-startup: without ZDOTDIR the home .zshrc keeps its name in every message" {
  write_startup_files

  run run_zsh '
    _sys_diag_measure_startup_once() { print -r -- 125; }
    sys-startup >"$HOME/startup.stdout" 2>"$HOME/startup.stderr"
  '
  [ "$status" -eq 0 ]
  [ "$(cat "$HOME/sourced.log")" = home ]
  grep -Fq 'Profiling ~/.zshrc with zprof...' "$HOME/startup.stderr"
  grep -Fq 'home-profile-work' "$HOME/startup.stderr"
  grep -Fq '5 Oh My Zsh plugins detected' "$HOME/startup.stderr"
  grep -Fq 'nvm detected' "$HOME/startup.stderr"

  rm "$HOME/.zshrc"
  run run_zsh '
    _sys_diag_measure_startup_once() { print -r -- 125; }
    sys-startup >"$HOME/startup.stdout" 2>"$HOME/startup.stderr"
  '
  [ "$status" -eq 0 ]
  grep -Fq 'No readable ~/.zshrc found for profiling.' "$HOME/startup.stderr"
  grep -Fq 'No readable ~/.zshrc found for slowdown hints.' "$HOME/startup.stderr"
}

@test "sys-startup: the effective .zshrc follows Zsh's own ZDOTDIR rule" {
  export OUTSIDE_ZDOTDIR="$TEST_TEMP_DIR/outside zdot"
  run run_zsh '
    local REPLY=""
    unset ZDOTDIR
    _sys_diag_startup_zshrc || exit 80
    print -r -- "unset:$REPLY"
    ZDOTDIR="$HOME/zdot"
    _sys_diag_startup_zshrc || exit 81
    print -r -- "home:$REPLY"
    ZDOTDIR="$OUTSIDE_ZDOTDIR"
    _sys_diag_startup_zshrc || exit 82
    print -r -- "outside:$REPLY"
    # Zsh reads /.zshrc for a ZDOTDIR that is set and empty, never HOME.
    ZDOTDIR=""
    _sys_diag_startup_zshrc || exit 83
    print -r -- "empty:$REPLY"
    # Zsh resolves a relative ZDOTDIR from its working directory.
    ZDOTDIR="-zdot"
    _sys_diag_startup_zshrc || exit 84
    print -r -- "relative:$REPLY"
    ZDOTDIR="../zdot"
    _sys_diag_startup_zshrc || exit 85
    print -r -- "parent:$REPLY"
  '

  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "unset:$HOME/.zshrc" ]
  [ "${lines[1]}" = "home:$HOME/zdot/.zshrc" ]
  [ "${lines[2]}" = "outside:$OUTSIDE_ZDOTDIR/.zshrc" ]
  [ "${lines[3]}" = "empty:/.zshrc" ]
  [ "${lines[4]}" = "relative:./-zdot/.zshrc" ]
  [ "${lines[5]}" = "parent:../zdot/.zshrc" ]
}

@test "sys-startup: a relative ZDOTDIR stays a file operand for the slowdown hints" {
  local directory
  for directory in 'plugins=9' '-zdot'; do
    mkdir "$HOME/$directory"
    printf '%s\n' 'plugins=(git docker)' 'source "$HOME/.nvm/nvm.sh"' \
      > "$HOME/$directory/.zshrc"
    export RELATIVE_ZDOTDIR="$directory"
    run run_zsh '
      cd "$HOME" || exit 80
      ZDOTDIR="$RELATIVE_ZDOTDIR"
      _sys_diag_render_startup_hints
    '

    [ "$status" -eq 0 ]
    [[ "$output" == *"nvm detected"* ]]
    [[ "$output" == *"2 Oh My Zsh plugins detected"* ]]
  done
}

@test "sys-startup: control characters in the startup file path are shown as text" {
  export HOSTILE_ZDOTDIR="$HOME/"$'zdot\e[31mdir'
  run run_zsh '
    export ZDOTDIR="$HOSTILE_ZDOTDIR"
    _sys_diag_measure_startup_once() { print -r -- 125; }
    sys-startup >"$HOME/startup.stdout" 2>"$HOME/startup.stderr"
  '

  [ "$status" -eq 0 ]
  [ ! -s "$HOME/startup.stdout" ]
  grep -Fq 'Profiling ~/zdot^[[31mdir/.zshrc with zprof...' "$HOME/startup.stderr"
  grep -Fq 'No readable ~/zdot^[[31mdir/.zshrc found for profiling.' \
    "$HOME/startup.stderr"
  grep -Fq 'No readable ~/zdot^[[31mdir/.zshrc found for slowdown hints.' \
    "$HOME/startup.stderr"
  run grep -c $'\e' "$HOME/startup.stderr"
  [ "$status" -eq 1 ]
}

@test "sys-startup: only a usable zsh program is run, the same one for every startup" {
  write_startup_files
  mkdir "$HOME/startup-bin"
  printf '#!%s\nprintf "%%s\\n" "$1" >> "$HOME/startup-children.log"\n' "$BASH" \
    > "$HOME/startup-bin/zsh"

  # A program that any user can write runs neither a sample nor the profile.
  chmod -- 777 "$HOME/startup-bin/zsh"
  run run_zsh '
    path=("$HOME/startup-bin" $path)
    sys-startup >"$HOME/startup.stdout" 2>"$HOME/startup.stderr"
  '
  [ "$status" -eq 1 ]
  [ ! -s "$HOME/startup.stdout" ]
  [ ! -e "$HOME/startup-children.log" ]
  grep -Fq 'requires zsh, not a world-writable executable.' "$HOME/startup.stderr"

  # A function with its name is not the program.
  chmod -- 755 "$HOME/startup-bin/zsh"
  run run_zsh '
    path=("$HOME/startup-bin" $path)
    zsh() { print -r -- function >> "$HOME/startup-children.log"; }
    sys-startup >"$HOME/startup.stdout" 2>"$HOME/startup.stderr"
  '
  [ "$status" -eq 0 ]
  [ "$(grep -c '^-i$' "$HOME/startup-children.log")" -eq 10 ]
  [ "$(grep -c '^-dfi$' "$HOME/startup-children.log")" -eq 1 ]
  [ "$(wc -l < "$HOME/startup-children.log")" -eq 11 ]
}

# --- Interrupted benchmark ----------------------------------------------------

@test "sys-startup: an interrupted sample stops the benchmark with its status" {
  local interrupted_status interrupted_sample
  for interrupted_status in 130 143; do
    for interrupted_sample in 1 4; do
      rm -f "$HOME/startup.calls"
      export STARTUP_FAILED_STATUS="$interrupted_status"
      export STARTUP_FAILED_SAMPLE="$interrupted_sample"
      run run_zsh '
        source "$HOME/startup-context.zsh" || exit 90
        sys-startup >"$HOME/startup.stdout" 2>"$HOME/startup.stderr"
      '

      [ "$status" -eq "$interrupted_status" ]
      [ ! -s "$HOME/startup.stdout" ]
      [ "$(grep -c '^sample$' "$HOME/startup.calls")" -eq "$interrupted_sample" ]
      grep -Fq "Startup benchmark interrupted (status $interrupted_status)." \
        "$HOME/startup.stderr"
      run grep -E '^(profile|hints)$' "$HOME/startup.calls"
      [ "$status" -eq 1 ]
      run grep -F 'Samples:' "$HOME/startup.stderr"
      [ "$status" -eq 1 ]
    done
  done
}

@test "sys-startup: a sample ended by a signal stops the remaining samples" {
  mkdir "$HOME/interrupt-bin"
  printf '#!%s\n' "$BASH" > "$HOME/interrupt-bin/zsh"
  cat >> "$HOME/interrupt-bin/zsh" <<'MOCK'
printf '%s\n' "$*" >> "$HOME/startup-children.log"
kill -TERM "$$"
MOCK
  chmod -- 700 "$HOME/interrupt-bin/zsh"

  run run_zsh '
    path=("$HOME/interrupt-bin" $path)
    sys-startup >"$HOME/startup.stdout" 2>"$HOME/startup.stderr"
  '

  [ "$status" -eq 143 ]
  [ ! -s "$HOME/startup.stdout" ]
  [ "$(cat "$HOME/startup-children.log")" = '-i -c exit 0' ]
}

@test "sys-startup: an interrupted profile returns its status before the slowdown hints" {
  local interrupted_status
  for interrupted_status in 130 143; do
    rm -f "$HOME/startup.calls"
    export STARTUP_PROFILE_STATUS="$interrupted_status"
    run run_zsh '
      source "$HOME/startup-context.zsh" || exit 90
      sys-startup >"$HOME/startup.stdout" 2>"$HOME/startup.stderr"
    '

    [ "$status" -eq "$interrupted_status" ]
    [ ! -s "$HOME/startup.stdout" ]
    [ "$(grep -c '^sample$' "$HOME/startup.calls")" -eq 10 ]
    [ "$(tail -n 1 "$HOME/startup.calls")" = profile ]
    grep -Fq "Startup profile interrupted (status $interrupted_status)." \
      "$HOME/startup.stderr"
    run grep -F 'Could not capture zprof output' "$HOME/startup.stderr"
    [ "$status" -eq 1 ]
  done
}

@test "sys-startup: an ordinary failed sample still yields a partial result" {
  export STARTUP_FAILED_STATUS=124 STARTUP_FAILED_SAMPLE=2
  run run_zsh '
    source "$HOME/startup-context.zsh" || exit 90
    sys-startup >"$HOME/startup.stdout" 2>"$HOME/startup.stderr"
  '

  [ "$status" -eq 0 ]
  [ ! -s "$HOME/startup.stdout" ]
  [ "$(grep -c '^sample$' "$HOME/startup.calls")" -eq 10 ]
  grep -Fq 'Startup measurement 2 failed (status 124)' "$HOME/startup.stderr"
  grep -Fq '9/10' "$HOME/startup.stderr"
  [ "$(tail -n 2 "$HOME/startup.calls")" = $'profile\nhints' ]
}

@test "sys resources: a picker program that any user can write counts as missing" {
  # Every entry point that opens a picker, and the message it must show.
  local spec command_line message
  printf '#!%s\nprintf "fzf ran\\n" >> "$PROBE_LOG"\nexit 130\n' "$BASH" \
    > "$TEST_MOCK_BIN/fzf"
  chmod -- 777 "$TEST_MOCK_BIN/fzf"
  for spec in \
    'sys-menu|fzf is required for the interactive System menu.' \
    'sys-ports|fzf is required for the interactive listener browser.' \
    'sys-processes|fzf is required for the interactive process browser.' \
    'sys-services|fzf is required for the interactive service browser.' \
    "sys-telemetry --browse|fzf not found. Use 'sys-telemetry --dashboard' instead." \
    'sys-telemetry|fzf not found. Use a direct sys-telemetry flag instead.'; do
    command_line="${spec%%|*}"
    message="${spec#*|}"
    export BROWSER_COMMAND_LINE="$command_line"
    run run_zsh '
      source "$HOME/browser-context.zsh" || exit 90
      "${(@z)BROWSER_COMMAND_LINE}"
    '
    [ "$status" -eq 1 ] || { printf '%s: status %s\n%s\n' "$command_line" "$status" "$output"; return 1; }
    [[ "$output" == *"$message"* ]] || { printf '%s\n%s\n' "$command_line" "$output"; return 1; }
  done
  ! grep -q 'fzf ran' "$PROBE_LOG" || return 1
}

@test "sys resources: a confirmation asks for a line when any user can write the picker program" {
  printf '#!%s\nexit 130\n' "$BASH" > "$TEST_MOCK_BIN/fzf"
  local mode
  for mode in 700 777; do
    chmod -- "$mode" "$TEST_MOCK_BIN/fzf"
    run run_zsh '
      source "$HOME/browser-context.zsh" || exit 90
      _zdx_confirm_prompt() { print -r -- "$1 $2"; }
      _sys_confirm_ask "Proceed?"
    '
    [ "$status" -eq 0 ]
    if [ "$mode" = 700 ]; then
      [ "$output" = '--style picker' ]
    else
      [ "$output" = '--style line' ]
    fi
  done
}
