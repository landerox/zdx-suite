#!/usr/bin/env bats

setup() {
  load test_helper

  export RESOURCE_LOG="$TEST_TEMP_DIR/resources.log"
  export FZF_LOG="$TEST_TEMP_DIR/fzf.log"
  export PS_START_COUNT_FILE="$TEST_TEMP_DIR/ps-start-count"
  export LSOF_COUNT_FILE="$TEST_TEMP_DIR/lsof-count"
  export SYSTEMCTL_COUNT_FILE="$TEST_TEMP_DIR/systemctl-count"
  export LAUNCHCTL_COUNT_FILE="$TEST_TEMP_DIR/launchctl-count"
  export SUDO_AUTH_MARKER="$TEST_TEMP_DIR/sudo-authenticated"
  export MOCK_PROCESS_UID
  MOCK_PROCESS_UID="$(id -u)"
  : > "$RESOURCE_LOG"
  : > "$FZF_LOG"

  cat <<'EOF' > "$TEST_MOCK_BIN/ps"
#!/usr/bin/env bash
set -u

args=" $* "
if [[ ( "$args" == *" -eo "* || "$args" == *" -axro "* ) && "$args" == *lstart=* ]]; then
  printf '4242 %s 1.5 0.2 Fri Jul 24 12:00:00 2026 node\n4343 %s 0.5 0.1 Fri Jul 24 12:00:00 2026 worker\n' "$MOCK_PROCESS_UID" "$MOCK_PROCESS_UID"
  exit 0
fi
if [[ "$args" == *" -eo "* ]]; then
  printf '%s\n' \
    "4242 ${MOCK_PROCESS_UID} 1.5 0.2 node" \
    "4343 ${MOCK_PROCESS_UID} 0.5 0.1 worker"
  exit 0
fi
if [[ "$args" == *" -axro "* ]]; then
  printf 'ps%s\n' "$args" >> "$RESOURCE_LOG"
  printf '%s\n' \
    "4242 ${MOCK_PROCESS_UID} 1.5 0.2 node" \
    "4343 ${MOCK_PROCESS_UID} 0.5 0.1 worker"
  exit 0
fi
if [[ "$args" != *" -p "* || "${MOCK_PROCESS_MISSING:-0}" == "1" ]]; then
  exit 1
fi

case "$args" in
  *" -o uid="*)
    printf '%s\n' "${MOCK_PROCESS_UID}"
    ;;
  *" -o comm="*)
    printf '%s\n' "${MOCK_PROCESS_COMMAND:-node}"
    ;;
  *" -o lstart="*)
    count=0
    [[ -f "$PS_START_COUNT_FILE" ]] && count=$(<"$PS_START_COUNT_FILE")
    count=$((count + 1))
    printf '%s\n' "$count" > "$PS_START_COUNT_FILE"
    if [[ "${MOCK_PS_CHANGE_AFTER_SUDO_AUTH:-0}" == "1" \
      && -e "$SUDO_AUTH_MARKER" ]]; then
      printf '%s\n' 'Fri Jul 24 12:00:01 2026'
    elif [[ "${MOCK_PS_CHANGE_AFTER_FINGERPRINT:-0}" == "1" \
      && "$count" -gt 2 ]]; then
      printf '%s\n' 'Fri Jul 24 12:00:01 2026'
    else
      printf '%s\n' 'Fri Jul 24 12:00:00 2026'
    fi
    ;;
  *)
    exit 1
    ;;
esac
EOF
  chmod +x "$TEST_MOCK_BIN/ps"

  cat <<'EOF' > "$TEST_MOCK_BIN/lsof"
#!/usr/bin/env bash
set -u

if [[ " $* " == *" -iUDP "* ]]; then
  exit 1
fi
if [[ " $* " != *" -iTCP "* ]]; then
  exit 1
fi

count=0
[[ -f "$LSOF_COUNT_FILE" ]] && count=$(<"$LSOF_COUNT_FILE")
count=$((count + 1))
printf '%s\n' "$count" > "$LSOF_COUNT_FILE"

pid=4242
if [[ "${MOCK_LSOF_CHANGE_AFTER_SCAN:-0}" == "1" && "$count" -gt 1 ]]; then
  pid=4343
fi
printf 'p%s\ncnode\nPTCP\nn127.0.0.1:3000\n' "$pid"
if [[ "${MOCK_LSOF_MULTIPLE:-0}" == "1" ]]; then
  printf 'p4343\ncworker\nPTCP\nn127.0.0.1:3000\n'
fi
EOF
  chmod +x "$TEST_MOCK_BIN/lsof"

  cat <<'EOF' > "$TEST_MOCK_BIN/ss"
#!/usr/bin/env bash
if [[ "${MOCK_SS_MULTIPLE:-0}" == "1" ]]; then
  printf '%s\n' \
    'tcp LISTEN 0 511 127.0.0.1:3000 0.0.0.0:* users:(("a",pid=111,fd=3),("b",pid=222,fd=4))'
  exit 0
fi
printf '%s\n' \
  'tcp LISTEN 0 511 127.0.0.1:3000 0.0.0.0:* users:(("node",pid=4242,fd=3))' \
  'udp UNCONN 0 0 127.0.0.1:5353 0.0.0.0:* users:(("mdns",pid=4343,fd=4))'
EOF
  chmod +x "$TEST_MOCK_BIN/ss"

  cat <<'EOF' > "$TEST_MOCK_BIN/systemctl"
#!/usr/bin/env bash
set -u

case "${1:-}" in
  list-units)
    printf '%s\n' \
      'demo.service loaded active running Demo service' \
      'idle.service loaded inactive dead Idle service'
    exit 0
    ;;
  show)
    count=0
    [[ -f "$SYSTEMCTL_COUNT_FILE" ]] && count=$(<"$SYSTEMCTL_COUNT_FILE")
    count=$((count + 1))
    printf '%s\n' "$count" > "$SYSTEMCTL_COUNT_FILE"
    active=active
    sub=running
    if [[ "${MOCK_SYSTEMD_CHANGE_AFTER_SUDO_AUTH:-0}" == "1" \
      && -e "$SUDO_AUTH_MARKER" ]]; then
      active=inactive
      sub=dead
    elif [[ "${MOCK_SYSTEMD_STATE_CHANGE:-0}" == "1" && "$count" -gt 1 ]]; then
      active=inactive
      sub=dead
    fi
    printf 'LoadState=loaded\nActiveState=%s\nSubState=%s\nUnitFileState=enabled\n' \
      "$active" "$sub"
    exit 0
    ;;
esac

printf 'systemctl %s\n' "$*" >> "$RESOURCE_LOG"
[[ "${MOCK_SYSTEMCTL_FAIL:-0}" != "1" ]]
EOF
  chmod +x "$TEST_MOCK_BIN/systemctl"

  cat <<'EOF' > "$TEST_MOCK_BIN/launchctl"
#!/usr/bin/env bash
set -u

if [[ "${1:-}" == "list" ]]; then
  count=0
  [[ -f "$LAUNCHCTL_COUNT_FILE" ]] && count=$(<"$LAUNCHCTL_COUNT_FILE")
  count=$((count + 1))
  printf '%s\n' "$count" > "$LAUNCHCTL_COUNT_FILE"
  pid=777
  if [[ "${MOCK_LAUNCHD_STATE_CHANGE:-0}" == "1" && "$count" -gt 1 ]]; then
    pid=778
  fi
  printf 'PID Status Label\n%s 0 com.example.demo\n' "$pid"
  exit 0
fi
if [[ "${1:-}" == "print" ]]; then
  [[ "${2:-}" == "${MOCK_LAUNCHD_DOMAIN:-gui}"/* ]]
  exit $?
fi

printf 'launchctl %s\n' "$*" >> "$RESOURCE_LOG"
[[ "${MOCK_LAUNCHCTL_FAIL:-0}" != "1" ]]
EOF
  chmod +x "$TEST_MOCK_BIN/launchctl"

cat <<'EOF' > "$TEST_MOCK_BIN/sudo"
#!/usr/bin/env bash
printf 'sudo %s\n' "$*" >> "$RESOURCE_LOG"
[[ "${MOCK_SUDO_FAIL:-0}" != "1" ]] || exit 1
case "$*" in
  -v)
    (( $# == 1 )) || exit 98
    : > "$SUDO_AUTH_MARKER"
    ;;
  '-n kill -s TERM 4242'|'-n kill -s KILL 4242'|\
  '-n systemctl start -- demo.service'|'-n systemctl stop -- demo.service'|\
  '-n systemctl restart -- demo.service'|'-n systemctl disable -- demo.service') ;;
  *) exit 98 ;;
esac
# Deliberately record only; never execute a real signal or service operation.
exit 0
EOF
  chmod +x "$TEST_MOCK_BIN/sudo"

  cat <<'EOF' > "$TEST_MOCK_BIN/fzf"
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$FZF_LOG"
input=$(cat)
if [[ "${MOCK_FZF_CANCEL:-0}" == "1" ]]; then
  exit 130
fi
selected=$(printf '%s\n' "$input" | head -n 1)
printf '%s\n' "${MOCK_FZF_KEY:-}"
printf '%s\n' "$selected"
EOF
  chmod +x "$TEST_MOCK_BIN/fzf"
}

teardown() {
  cleanup_sandbox
}

run_resources_zsh() {
  local command_text="$1"
  local ports_backend="${2:-lsof}"
  local service_backend="${3:-systemd}"
  local process_backend="${4:-procps}"
  local privilege_backend="${5:-sudo}"

  run_zsh "
    _SYS_CAPABILITIES=(
      architecture x86_64
      environment native
      os linux
      package_manager unavailable
      ports_backend '$ports_backend'
      privilege '$privilege_backend'
      process_backend '$process_backend'
      service_manager '$service_backend'
      snapd unavailable
      wsl_interop unavailable
    )
    _SYS_CAPABILITIES_READY=1
    _sys_capabilities_refresh() { return 0; }
    kill() {
      print -r -- \"\$*\" >> \"\$RESOURCE_LOG\"
      return \${MOCK_KILL_FAIL:-0}
    }
    $command_text
  "
}

@test "sys resources: help is stderr-only and unknown options return 2" {
  local command_name
  for command_name in sys-ports sys-processes sys-services; do
    run run_resources_zsh \
      "$command_name --help >'$TEST_TEMP_DIR/stdout' 2>'$TEST_TEMP_DIR/stderr'"
    [ "$status" -eq 0 ]
    [ ! -s "$TEST_TEMP_DIR/stdout" ]
    grep -q 'Usage:' "$TEST_TEMP_DIR/stderr"

    run run_resources_zsh "$command_name --unknown"
    [ "$status" -eq 2 ]
  done

  run run_resources_zsh "sys-processes --help"
  [ "$status" -eq 0 ]
  [[ "$output" == *"--terminate <PID>"* ]]
  [[ "$output" != *"--kill"* ]]

  run run_resources_zsh "sys-processes --kill 4242 --yes"
  [ "$status" -eq 2 ]
  [[ "$output" == *"Unknown option: --kill"* ]]
  [ ! -s "$RESOURCE_LOG" ]
}

@test "sys resources: missing mutation arguments return 2" {
  run run_resources_zsh "sys-processes --terminate"
  [ "$status" -eq 2 ]

  run run_resources_zsh "sys-ports --kill-port"
  [ "$status" -eq 2 ]

  run run_resources_zsh "sys-services --restart"
  [ "$status" -eq 2 ]
}

@test "sys resources: stale capability entries repeat dependency checks" {
  run run_resources_zsh \
    "command() {
       [[ \"\$1\" == -v && \"\$2\" == ps ]] && return 1
       builtin command \"\$@\"
     }
     sys-processes --list"
  [ "$status" -eq 1 ]
  [[ "$output" == *"requires ps"* ]]

  run run_resources_zsh \
    "command() {
       [[ \"\$1\" == -v && \"\$2\" == lsof ]] && return 1
       builtin command \"\$@\"
     }
     sys-ports --list"
  [ "$status" -eq 1 ]
  [[ "$output" == *"requires lsof"* ]]

  run run_resources_zsh \
    "command() {
       [[ \"\$1\" == -v && \"\$2\" == systemctl ]] && return 1
       builtin command \"\$@\"
     }
     sys-services --list"
  [ "$status" -eq 1 ]
  [[ "$output" == *"requires systemctl"* ]]
}

@test "sys-processes: procps list emits only validated TSV" {
  run run_resources_zsh \
    "sys-processes --list >'$TEST_TEMP_DIR/stdout' 2>'$TEST_TEMP_DIR/stderr'"
  [ "$status" -eq 0 ]
  [ ! -s "$TEST_TEMP_DIR/stderr" ]
  [ "$(sed -n '1p' "$TEST_TEMP_DIR/stdout")" = \
    $'process\t4242\t'"$MOCK_PROCESS_UID"$'\t1.5\t0.2\tnode' ]
  [ "$(awk -F '\t' 'NF != 6 { print }' "$TEST_TEMP_DIR/stdout")" = "" ]
}

@test "sys-processes: bsd-ps list uses the portable backend sorted by CPU" {
  run run_resources_zsh "sys-processes --list" lsof systemd bsd-ps
  [ "$status" -eq 0 ]
  [[ "$output" == *$'process\t4343\t'"$MOCK_PROCESS_UID"$'\t0.5\t0.1\tworker'* ]]
  [ "$(cat "$RESOURCE_LOG")" = \
    "ps -ww -axro pid=,uid=,%cpu=,%mem=,comm= " ]
}

@test "sys-processes: protected PIDs never reach kill" {
  run run_resources_zsh "sys-processes --terminate 1 --yes"
  [ "$status" -eq 1 ]
  [ ! -s "$RESOURCE_LOG" ]
  [[ "$output" == *"protected PID 1"* ]]
}

@test "sys resources: oversized numeric targets cannot wrap" {
  run run_resources_zsh \
    "sys-processes --terminate 18446744073709551617 --yes"
  [ "$status" -eq 2 ]
  [ ! -s "$RESOURCE_LOG" ]

  run run_resources_zsh \
    "sys-ports --kill-port 18446744073709551617 --yes"
  [ "$status" -eq 2 ]
  [ ! -s "$RESOURCE_LOG" ]
}

@test "sys-processes: non-interactive mutation fails closed without --yes" {
  run run_resources_zsh "sys-processes --terminate 4242"
  [ "$status" -eq 1 ]
  [ ! -s "$RESOURCE_LOG" ]
  [[ "$output" == *"requires --yes"* ]]
}

@test "sys-processes: TERM is default and KILL requires --force" {
  run run_resources_zsh "sys-processes --terminate 4242 --yes"
  [ "$status" -eq 0 ] || {
    printf 'status=%s output=%s\n' "$status" "$output"
    false
  }
  [ "$(cat "$RESOURCE_LOG")" = "-s TERM 4242" ]

  : > "$RESOURCE_LOG"
  : > "$PS_START_COUNT_FILE"
  run run_resources_zsh "sys-processes --terminate 4242 --force --yes"
  [ "$status" -eq 0 ]
  [ "$(cat "$RESOURCE_LOG")" = "-s KILL 4242" ]
}

@test "sys-processes: fingerprint change aborts before signaling" {
  export MOCK_PS_CHANGE_AFTER_FINGERPRINT=1
  run run_resources_zsh "sys-processes --terminate 4242 --yes"
  [ "$status" -eq 1 ]
  [ ! -s "$RESOURCE_LOG" ]
  [[ "$output" == *"identity changed"* ]]
}

@test "sys-processes: signal failure is reported and returned" {
  export MOCK_KILL_FAIL=1
  run run_resources_zsh "sys-processes --terminate 4242 --yes"
  [ "$status" -eq 1 ]
  [[ "$output" == *"Failed to send SIGTERM"* ]]
}

@test "sys-processes: a foreign UID is revalidated before minimal sudo" {
  MOCK_PROCESS_UID="$(($(id -u) + 1))"
  export MOCK_PROCESS_UID
  run run_resources_zsh "sys-processes --terminate 4242 --yes"
  [ "$status" -eq 0 ]
  [ "$(cat "$RESOURCE_LOG")" = \
    $'sudo -v\nsudo -n kill -s TERM 4242' ]
}

@test "sys-processes: identity change during sudo authentication aborts" {
  MOCK_PROCESS_UID="$(($(id -u) + 1))"
  export MOCK_PROCESS_UID
  export MOCK_PS_CHANGE_AFTER_SUDO_AUTH=1

  run run_resources_zsh "sys-processes --terminate 4242 --yes"

  [ "$status" -eq 1 ]
  [ "$(cat "$RESOURCE_LOG")" = "sudo -v" ]
  [[ "$output" == *"identity changed during authentication"* ]]
}

@test "sys-ports: lsof and ss collectors emit the same typed schema" {
  run run_resources_zsh "sys-ports --list" lsof
  [ "$status" -eq 0 ]
  [[ "$output" == *$'port\ttcp\t3000\t127.0.0.1\t4242\tnode'* ]]

  run run_resources_zsh "sys-ports --list" ss
  [ "$status" -eq 0 ]
  [[ "$output" == *$'port\ttcp\t3000\t127.0.0.1\t4242\tnode'* ]]
  [[ "$output" == *$'port\tudp\t5353\t127.0.0.1\t4343\tmdns'* ]]
}

@test "sys-ports: an lsof listing of 1 MiB is read in full and without delay" {
  # Records of 38 bytes; a longer last command name completes the size.
  LC_ALL=C awk 'BEGIN {
    size = 1048576; record = 38; count = int(size / record)
    for (i = 1; i <= count; i++) {
      name = "node"
      if (i == count) for (j = size - count * record; j > 0; j--) name = name "x"
      printf "p%05d\nc%s\nf3\nPTCP\nn127.0.0.1:%05d\n", 10000 + i, name, 10000 + i
    }
  }' > "$HOME/listing"
  [ "$(file_size "$HOME/listing")" -eq 1048576 ]
  cat > "$TEST_MOCK_BIN/lsof" <<'EOF'
#!/usr/bin/env bash
[[ " $* " == *" -iTCP "* ]] || exit 1
exec cat "$HOME/listing"
EOF
  run run_resources_zsh '
    local -F started=$SECONDS
    _sys_ports_lsof_output > "$HOME/records" || return 91
    (( SECONDS - started < 30 )) || return 92
    # An empty line separates the TCP records from the empty UDP listing.
    print -r -- "$(<"$HOME/records")" > "$HOME/read"
  ' lsof
  [ "$status" -eq 0 ]
  cmp "$HOME/listing" "$HOME/read"

  printf 'x' >> "$HOME/listing"
  run run_resources_zsh '_sys_ports_lsof_output > "$HOME/records"' lsof
  [ "$status" -eq 1 ]
  [[ "$output" == *"lsof failed while listing TCP sockets"* ]]
  [ ! -s "$HOME/records" ]
}

@test "sys-ports: a bare numeric kill target is rejected without a port prefix" {
  run run_resources_zsh "sys-ports --kill 3000 --yes"
  [ "$status" -eq 2 ]
  [ ! -s "$RESOURCE_LOG" ]
  [[ "$output" == *"Unsupported target '3000'; use port:PORT."* ]]
}

@test "sys-ports: an exact port resolves and revalidates one PID" {
  run run_resources_zsh "sys-ports --kill-port 3000 --protocol tcp --yes"
  [ "$status" -eq 0 ]
  [ "$(cat "$RESOURCE_LOG")" = "-s TERM 4242" ]
}

@test "sys-ports: non-interactive listener mutation requires --yes" {
  run run_resources_zsh "sys-ports --kill-port 3000"
  [ "$status" -eq 1 ]
  [ ! -s "$RESOURCE_LOG" ]
  [[ "$output" == *"requires --yes"* ]]
}

@test "sys-ports: multiple PIDs on one port fail closed" {
  export MOCK_LSOF_MULTIPLE=1
  run run_resources_zsh "sys-ports --kill-port 3000 --yes"
  [ "$status" -eq 1 ]
  [ ! -s "$RESOURCE_LOG" ]
  [[ "$output" == *"multiple PIDs"* ]]
}

@test "sys-ports: ss multi-owner rows emit each PID and fail closed" {
  export MOCK_SS_MULTIPLE=1

  run run_resources_zsh "_sys_ports_ss_records" ss

  [ "$status" -eq 0 ]
  [ "${#lines[@]}" -eq 2 ]
  [ "${lines[0]}" = $'port\ttcp\t3000\t127.0.0.1\t111\ta' ]
  [ "${lines[1]}" = $'port\ttcp\t3000\t127.0.0.1\t222\tb' ]

  run run_resources_zsh \
    "sys-ports --kill-port 3000 --protocol tcp --yes" ss

  [ "$status" -eq 1 ]
  [ ! -s "$RESOURCE_LOG" ]
  [[ "$output" == *"multiple PIDs"* ]]
}

@test "sys-ports: changed port ownership aborts before signaling" {
  export MOCK_LSOF_CHANGE_AFTER_SCAN=1
  run run_resources_zsh "sys-ports --kill-port 3000 --yes"
  [ "$status" -eq 1 ]
  [ ! -s "$RESOURCE_LOG" ]
  [[ "$output" == *"listener changed"* ]]
}

@test "sys-services: systemd and launchd lists emit typed TSV" {
  run run_resources_zsh "sys-services --list" lsof systemd
  [ "$status" -eq 0 ]
  [[ "$output" == *$'service\tsystemd\tdemo.service\tactive\trunning\tDemo service'* ]]

  run run_resources_zsh "sys-services --list" lsof launchd
  [ "$status" -eq 0 ]
  [[ "$output" == *$'service\tlaunchd\tcom.example.demo\tactive\tpid=777, last-exit=0'* ]]
}

@test "sys-services: non-interactive mutation fails closed without --yes" {
  run run_resources_zsh "sys-services --restart demo.service"
  [ "$status" -eq 1 ]
  [ ! -s "$RESOURCE_LOG" ]
  [[ "$output" == *"requires --yes"* ]]
}

@test "sys-services: systemd revalidates state and checks sudo status" {
  run run_resources_zsh "sys-services --restart demo.service --yes"
  [ "$status" -eq 0 ]
  [ "$(cat "$RESOURCE_LOG")" = \
    $'sudo -v\nsudo -n systemctl restart -- demo.service' ]

  : > "$RESOURCE_LOG"
  : > "$SYSTEMCTL_COUNT_FILE"
  export MOCK_SUDO_FAIL=1
  run run_resources_zsh "sys-services --restart demo.service --yes"
  [ "$status" -eq 1 ]
  [[ "$output" == *"failed"* ]]
}

@test "sys-services: state change during sudo authentication aborts" {
  export MOCK_SYSTEMD_CHANGE_AFTER_SUDO_AUTH=1

  run run_resources_zsh "sys-services --restart demo.service --yes"

  [ "$status" -eq 1 ]
  [ "$(cat "$RESOURCE_LOG")" = "sudo -v" ]
  [[ "$output" == *"state changed during authentication"* ]]
}

@test "sys-services: changed systemd state aborts before sudo" {
  export MOCK_SYSTEMD_STATE_CHANGE=1
  run run_resources_zsh "sys-services --stop demo.service --yes"
  [ "$status" -eq 1 ]
  [ ! -s "$RESOURCE_LOG" ]
  [[ "$output" == *"state changed"* ]]
}

@test "sys-services: launchd actions target the current GUI domain" {
  run run_resources_zsh \
    "sys-services --restart com.example.demo --yes" lsof launchd
  [ "$status" -eq 0 ]
  [ "$(cat "$RESOURCE_LOG")" = \
    "launchctl kickstart -k gui/$(id -u)/com.example.demo" ]
}

@test "sys-services: launchd stop signals the job and keeps it loaded" {
  run run_resources_zsh \
    "sys-services --stop com.example.demo --yes" lsof launchd
  [ "$status" -eq 0 ]
  [ "$(cat "$RESOURCE_LOG")" = \
    "launchctl kill SIGTERM gui/$(id -u)/com.example.demo" ]
  [[ "$(cat "$RESOURCE_LOG")" != *bootout* ]]

  # A job outside the login session is addressed in the user domain.
  : > "$RESOURCE_LOG"
  : > "$LAUNCHCTL_COUNT_FILE"
  export MOCK_LAUNCHD_DOMAIN=user
  run run_resources_zsh \
    "sys-services --start com.example.demo --yes" lsof launchd
  [ "$status" -eq 0 ]
  [ "$(cat "$RESOURCE_LOG")" = \
    "launchctl kickstart user/$(id -u)/com.example.demo" ]
}

@test "sys-services: launchd revalidation and command failures are visible" {
  export MOCK_LAUNCHD_STATE_CHANGE=1
  run run_resources_zsh \
    "sys-services --stop com.example.demo --yes" lsof launchd
  [ "$status" -eq 1 ]
  [ ! -s "$RESOURCE_LOG" ]
  [[ "$output" == *"state changed"* ]]

  unset MOCK_LAUNCHD_STATE_CHANGE
  : > "$LAUNCHCTL_COUNT_FILE"
  export MOCK_LAUNCHCTL_FAIL=1
  run run_resources_zsh \
    "sys-services --stop com.example.demo --yes" lsof launchd
  [ "$status" -eq 1 ]
  [[ "$output" == *"launchctl stop failed"* ]]
}

@test "sys resources: interactive fzf is read-only and legends match bindings" {
  export MOCK_FZF_CANCEL=1
  local command_name
  for command_name in sys-ports sys-processes sys-services; do
    : > "$FZF_LOG"
    run run_resources_zsh \
      "$command_name >'$TEST_TEMP_DIR/stdout' 2>'$TEST_TEMP_DIR/stderr'"
    [ "$status" -eq 0 ]
    [ ! -s "$TEST_TEMP_DIR/stdout" ]
    ! grep -Eq -- '--bind|execute\\(' "$FZF_LOG" || false
    grep -q -- '--expect=' "$FZF_LOG"
    grep -q -- 'Esc cancel' "$FZF_LOG"
  done
}

@test "sys-ports: a second owner appearing after confirmation fails closed" {
  cat <<'MOCK' > "$TEST_MOCK_BIN/lsof"
#!/usr/bin/env bash
set -u
[[ " $* " == *" -iTCP "* ]] || exit 1
count=0
[[ -f "$LSOF_COUNT_FILE" ]] && count=$(<"$LSOF_COUNT_FILE")
count=$((count + 1))
printf '%s\n' "$count" > "$LSOF_COUNT_FILE"
printf 'p4242\ncnode\nPTCP\nn127.0.0.1:3000\n'
(( count > 1 )) && printf 'p4343\ncworker\nPTCP\nn[::1]:3000\n'
exit 0
MOCK
  chmod +x "$TEST_MOCK_BIN/lsof"

  run run_resources_zsh "sys-ports --kill-port 3000 --protocol tcp --yes"

  [ "$status" -eq 1 ]
  [ ! -s "$RESOURCE_LOG" ]
  [[ "$output" == *"multiple PIDs"* ]]
  [[ "$output" == *"no signal was sent"* ]]
}

@test "sys-ports: a hidden ss owner appearing after confirmation fails closed" {
  cat <<'MOCK' > "$TEST_MOCK_BIN/ss"
#!/usr/bin/env bash
count=0
[[ -f "$LSOF_COUNT_FILE" ]] && count=$(<"$LSOF_COUNT_FILE")
count=$((count + 1))
printf '%s\n' "$count" > "$LSOF_COUNT_FILE"
printf '%s\n' \
  'tcp LISTEN 0 511 127.0.0.1:3000 0.0.0.0:* users:(("node",pid=4242,fd=3))'
(( count > 1 )) && printf '%s\n' 'tcp LISTEN 0 511 [::]:3000 [::]:*'
exit 0
MOCK
  chmod +x "$TEST_MOCK_BIN/ss"

  run run_resources_zsh \
    "sys-ports --kill-port 3000 --protocol tcp --yes" ss

  [ "$status" -eq 1 ]
  [ ! -s "$RESOURCE_LOG" ]
  [[ "$output" == *"PID is not visible"* ]]
}

@test "sys-ports: no signal follows an inventory with another owner or a moved listener" {
  cat <<'MOCK' > "$TEST_MOCK_BIN/ss"
#!/usr/bin/env bash
count=0
[[ -f "$LSOF_COUNT_FILE" ]] && count=$(<"$LSOF_COUNT_FILE")
count=$((count + 1))
printf '%s\n' "$count" > "$LSOF_COUNT_FILE"
address=127.0.0.1 change=""
(( count < MOCK_CHANGE_SCAN )) || change="$MOCK_CHANGE"
[[ "$change" != moved ]] || address=192.0.2.10
printf 'tcp LISTEN 0 511 %s:3000 0.0.0.0:* users:(("node",pid=4242,fd=3))\n' \
  "$address"
case "$change" in
  visible) printf '%s\n' 'tcp LISTEN 0 511 [::1]:3000 [::]:* users:(("other",pid=4343,fd=4))' ;;
  hidden) printf '%s\n' 'tcp LISTEN 0 511 [::1]:3000 [::]:*' ;;
esac
MOCK
  chmod +x "$TEST_MOCK_BIN/ss"

  # Each change appears at every scan in turn, so the case holds for the last
  # scan however many the command makes. Discovery is only the first one.
  local change scan
  for change in visible hidden moved; do
    for scan in 2 3 4 5; do
      export MOCK_CHANGE="$change" MOCK_CHANGE_SCAN="$scan"
      : > "$RESOURCE_LOG"
      rm -f "$LSOF_COUNT_FILE"
      run run_resources_zsh \
        "sys-ports --kill-port 3000 --protocol tcp --yes" ss
      if (( $(cat "$LSOF_COUNT_FILE") < scan )); then
        [ "$scan" -gt 2 ]
        continue
      fi
      [ "$status" -eq 1 ]
      [ ! -s "$RESOURCE_LOG" ]
      [[ "$output" == *"no signal was sent"* ]]
    done
  done
}

@test "sys-services: help states the identifier that each backend expects" {
  run run_resources_zsh 'sys-services --show demo'
  [ "$status" -eq 2 ]
  [[ "$output" == *"Invalid systemd service identifier: demo"* ]]
  run run_resources_zsh 'sys-services --help'
  [ "$status" -eq 0 ]
  [[ "$output" == *"<SERVICE> is the exact ID from --list"*".service"*"launchd label"* ]]
}

@test "sys-services: systemd identifiers accept systemd escape sequences" {
  run run_resources_zsh '
    _sys_services_validate_id systemd \
      "systemd-fsck@dev-disk-by\\x2duuid-1234.service" || exit 11
    _sys_services_validate_id systemd "getty@tty1.service" || exit 12
    local rejected=""
    for rejected in "bad id.service" "-x.service" "a/b.service" \
      "evil;rm.service" "demo.socket"; do
      _sys_services_validate_id systemd "$rejected" && exit 13
    done
    exit 0
  '
  [ "$status" -eq 0 ]
}

@test "sys resources: Linux prefers ss so hidden port owners stay visible" {
  run run_zsh '_sys_linux_ports_backend'
  [ "$status" -eq 0 ]
  [ "$output" = "ss" ]

  # Neither a refused executable nor a shell function counts as ss.
  chmod -- 777 "$TEST_MOCK_BIN/ss"
  run run_zsh '_sys_linux_ports_backend'
  [ "$status" -eq 0 ]
  [ "$output" = "lsof" ]

  rm "$TEST_MOCK_BIN/ss"
  run run_zsh '
    ss() { :; }
    PATH="$TEST_MOCK_BIN"
    _sys_linux_ports_backend
  '
  [ "$status" -eq 0 ]
  [ "$output" = "lsof" ]
}

@test "sys resources: a refused backend executable is named and never supplies records" {
  local case_fields command_name tool ports_backend service_backend
  for case_fields in 'sys-ports ss ss systemd' 'sys-ports lsof lsof systemd' \
    'sys-processes ps ss systemd' 'sys-services systemctl ss systemd' \
    'sys-services launchctl ss launchd'; do
    read -r command_name tool ports_backend service_backend <<< "$case_fields"
    chmod -- 777 "$TEST_MOCK_BIN/$tool"
    run run_resources_zsh \
      "$command_name --list 2>'$TEST_TEMP_DIR/refused.stderr'" \
      "$ports_backend" "$service_backend"
    [ "$status" -eq 1 ]
    [ -z "$output" ]
    grep -Fq "requires $tool, not a world-writable executable." \
      "$TEST_TEMP_DIR/refused.stderr"
  done
}

# One native ps batch binds the private browser record's start value. All PIDs
# are synthetic and every signal remains intercepted by run_resources_zsh.
write_selected_process_ps() {
  export PICKER_MARKER="$TEST_TEMP_DIR/picked" PROCESS_BATCH_LOG="$TEST_TEMP_DIR/process-batch.log"
  : > "$PROCESS_BATCH_LOG"
  cat > "$TEST_MOCK_BIN/ps" <<'MOCK'
#!/usr/bin/env bash
args=" $* "
if [[ "$args" == *' -eo '* || "$args" == *' -axro '* ]]; then
  printf 'batch\n' >> "$PROCESS_BATCH_LOG"
  if [[ "$args" == *lstart=* ]]; then
    printf '4242 %s 1.5 0.2 Fri Jul 24 12:00:00 2026 node\n' "$MOCK_PROCESS_UID"
  else
    printf '4242 %s 1.5 0.2 node\n' "$MOCK_PROCESS_UID"
  fi
  exit 0
fi
[[ "$args" == *' -p 4242 '* ]] || exit 97
phase=before
[[ ! -e "$PICKER_MARKER" ]] || phase=after
printf 'fingerprint:%s\n' "$phase" >> "$PROCESS_BATCH_LOG"
case "$args" in
  *' -o uid='*)
    value="$MOCK_PROCESS_UID"
    [[ "$phase:${MOCK_PICK_REPLACE:-}" != after:uid ]] || value=$((value + 1))
    printf '%s\n' "$value" ;;
  *' -o comm='*)
    value=node
    [[ "$phase:${MOCK_PICK_REPLACE:-}" != after:command ]] || value=other
    printf '%s\n' "$value" ;;
  *' -o lstart='*)
    value='Fri Jul 24 12:00:00 2026'
    [[ "$phase:${MOCK_PICK_REPLACE:-}" != after:start ]] || value='Fri Jul 24 12:00:01 2026'
    printf '%s\n' "$value" ;;
  *) exit 97 ;;
esac
MOCK
  chmod -- 700 "$TEST_MOCK_BIN/ps"
}

# A ps that cuts each line at the output width unless -ww is given, as procps
# does with COLUMNS set and BSD ps does at the terminal width or at 79 columns.
write_width_limited_ps() {
  cat > "$TEST_MOCK_BIN/ps" <<'MOCK'
#!/usr/bin/env bash
args=" $* "
width=${COLUMNS:-${MOCK_PS_WIDTH:-0}}
[[ "$args" != *ww* ]] || width=0
emit() {
  if (( width > 0 )); then
    printf '%s\n' "${1:0:width}"
  else
    printf '%s\n' "$1"
  fi
}
case "$args" in
  *lstart=*comm=*)
    emit "4242 $MOCK_PROCESS_UID 1.5 0.2 Fri Jul 24 12:00:00 2026 $WIDE_COMMAND" ;;
  *' -eo '*|*' -axro '*) emit "4242 $MOCK_PROCESS_UID 1.5 0.2 $WIDE_COMMAND" ;;
  *' -o uid='*) emit "$MOCK_PROCESS_UID" ;;
  *' -o lstart='*) emit 'Fri Jul 24 12:00:00 2026' ;;
  *' -o comm='*) emit "$WIDE_COMMAND" ;;
  *) exit 97 ;;
esac
MOCK
  chmod -- 700 "$TEST_MOCK_BIN/ps"
  export WIDE_COMMAND='/Applications/Visual Studio Code.app/Contents/Frameworks/Code Helper (Plugin).app/Contents/MacOS/Code Helper (Plugin)'
}

@test "sys-processes: the list keeps a command name wider than the output" {
  write_width_limited_ps
  run run_resources_zsh "export COLUMNS=60; sys-processes --list"
  [ "$status" -eq 0 ]
  [[ "$output" == *$'\t'"$WIDE_COMMAND"* ]]

  export MOCK_PS_WIDTH=79
  run run_resources_zsh "sys-processes --list" lsof systemd bsd-ps
  [ "$status" -eq 0 ]
  [[ "$output" == *$'\t'"$WIDE_COMMAND"* ]]
}

@test "sys-processes: the browser accepts a command wider than 79 columns" {
  write_width_limited_ps
  export MOCK_PS_WIDTH=79
  run run_resources_zsh '
    _sys_fzf_capture() {
      local selected=""
      IFS= read -r selected || return 90
      REPLY=$'"'"'ctrl-t\n'"'"'"$selected"
    }
    sys-processes
  ' lsof systemd bsd-ps
  # Without a terminal the signal stops at the confirmation requirement, which
  # comes after the selected row matched the live process.
  [ "$status" -eq 1 ]
  [[ "$output" != *"selected process changed"* ]]
  [[ "$output" == *"requires --yes"* ]]
  [ ! -s "$RESOURCE_LOG" ]
}

@test "sys privilege transactions: browser identity changes fail before confirmation" {
  write_selected_process_ps
  local replacement
  for replacement in command uid start; do
    export MOCK_PICK_REPLACE="$replacement"
    rm -f "$PICKER_MARKER"
    : > "$RESOURCE_LOG"
    : > "$PROCESS_BATCH_LOG"
    run run_resources_zsh '
      _sys_fzf_capture() {
        local selected=""
        IFS= read -r selected || return 90
        : > "$PICKER_MARKER"
        REPLY=$'"'"'ctrl-t\n'"'"'"$selected"
      }
      _sys_confirm() { print unexpected >> "$RESOURCE_LOG"; return 0; }
      sys-processes
    '
    [ "$status" -eq 1 ]
    [[ "$output" == *"selected process changed"* ]]
    [ ! -s "$RESOURCE_LOG" ]
    [ "$(grep -c '^batch$' "$PROCESS_BATCH_LOG")" -eq 1 ]
    run grep -F 'fingerprint:before' "$PROCESS_BATCH_LOG"
    [ "$status" -eq 1 ]
  done
}

@test "sys-processes: details describe the selected process, never a later occupant of its PID" {
  write_selected_process_ps
  export MOCK_PICK_REPLACE=command
  run run_resources_zsh '
    functions[_test_matches]="${functions[_sys_processes_fingerprint_matches]}"
    _sys_processes_fingerprint_matches() {
      _test_matches "$@" || return $?
      : > "$PICKER_MARKER"
    }
    sys-processes
  '
  [ "$status" -eq 0 ]
  [ -e "$PICKER_MARKER" ]
  [[ "$output" == *"PID:"*4242*"Started:"*"12:00:00 2026"*"Command:"*node* ]]
  [[ "$output" != *other* ]]
}

@test "sys privilege transactions: a frozen process record cannot be replaced by a fresh occupant" {
  write_selected_process_ps
  export MOCK_PICK_REPLACE=start
  : > "$PICKER_MARKER"
  run run_resources_zsh '
    local selected=$'"'"'process\t4242\t'"'"'"$MOCK_PROCESS_UID"$'"'"'\tFri Jul 24 12:00:00 2026\tnode'"'"'
    _sys_processes_terminate 4242 0 1 "$selected"
  '
  [ "$status" -eq 1 ]
  [[ "$output" == *"selected process changed"* ]]
  [ ! -s "$RESOURCE_LOG" ]
}

@test "sys privilege transactions: an unchanged frozen process remains signalable" {
  write_selected_process_ps
  run run_resources_zsh '
    local selected=$'"'"'process\t4242\t'"'"'"$MOCK_PROCESS_UID"$'"'"'\tFri Jul 24 12:00:00 2026\tnode'"'"'
    _sys_processes_terminate 4242 0 1 "$selected"
  '
  [ "$status" -eq 0 ]
  [ "$(cat "$RESOURCE_LOG")" = '-s TERM 4242' ]
}

@test "sys privilege transactions: listener closure after sudo authentication prevents signaling" {
  export MOCK_PROCESS_UID="$(( $(id -u) + 1 ))"
  cat > "$TEST_MOCK_BIN/lsof" <<'MOCK'
#!/usr/bin/env bash
[[ "$*" == *-iTCP* && ! -e "$SUDO_AUTH_MARKER" ]] || exit 1
printf 'p4242\ncnode\nPTCP\nn127.0.0.1:3000\n'
MOCK
  chmod -- 700 "$TEST_MOCK_BIN/lsof"
  run run_resources_zsh 'sys-ports --kill-port 3000 --yes'
  [ "$status" -eq 1 ]
  [ "$(cat "$RESOURCE_LOG")" = 'sudo -v' ]
  [[ "$output" == *"listener"*"no signal was sent"* || "$output" == *"one visible owner"* ]]
}

@test "sys privilege transactions: a second socket owner appearing during authentication prevents signaling" {
  export MOCK_PROCESS_UID="$(( $(id -u) + 1 ))"
  cat > "$TEST_MOCK_BIN/lsof" <<'MOCK'
#!/usr/bin/env bash
[[ "$*" == *-iTCP* ]] || exit 1
printf 'p4242\ncnode\nPTCP\nn127.0.0.1:3000\n'
[[ ! -e "$SUDO_AUTH_MARKER" ]] || printf 'p4343\ncworker\nPTCP\nn127.0.0.1:3000\n'
exit 0
MOCK
  chmod -- 700 "$TEST_MOCK_BIN/lsof"
  run run_resources_zsh 'sys-ports --kill-port 3000 --yes'
  [ "$status" -eq 1 ]
  [ "$(cat "$RESOURCE_LOG")" = 'sudo -v' ]
}

@test "sys privilege transactions: an interactive listener keeps unique ownership across authentication" {
  export MOCK_PROCESS_UID="$(( $(id -u) + 1 ))"
  cat > "$TEST_MOCK_BIN/lsof" <<'MOCK'
#!/usr/bin/env bash
[[ "$*" == *-iTCP* ]] || exit 1
printf 'p4242\ncnode\nPTCP\nn127.0.0.1:3000\n'
[[ ! -e "$SUDO_AUTH_MARKER" ]] || printf 'p4343\ncworker\nPTCP\nn127.0.0.1:3000\n'
exit 0
MOCK
  chmod -- 700 "$TEST_MOCK_BIN/lsof"
  run run_resources_zsh '
    _sys_ports_terminate_record $'"'"'port\ttcp\t3000\t127.0.0.1\t4242\tnode'"'"' 0 1
  '
  [ "$status" -eq 1 ]
  [ "$(cat "$RESOURCE_LOG")" = 'sudo -v' ]
}

@test "sys privilege transactions: an unchanged foreign listener remains signalable after authentication" {
  export MOCK_PROCESS_UID="$(( $(id -u) + 1 ))"
  run run_resources_zsh 'sys-ports --kill-port 3000 --yes'
  [ "$status" -eq 0 ]
  [ "$(cat "$RESOURCE_LOG")" = $'sudo -v\nsudo -n kill -s TERM 4242' ]
}

@test "sys privilege transactions: identity changed during the post-authentication socket probe is never signaled" {
  write_selected_process_ps
  export MOCK_PROCESS_UID="$(( $(id -u) + 1 ))" MOCK_PICK_REPLACE=start
  cat > "$TEST_MOCK_BIN/lsof" <<'MOCK'
#!/usr/bin/env bash
[[ "$*" == *-iTCP* ]] || exit 1
[[ ! -e "$SUDO_AUTH_MARKER" ]] || : > "$PICKER_MARKER"
printf 'p4242\ncnode\nPTCP\nn127.0.0.1:3000\n'
MOCK
  chmod -- 700 "$TEST_MOCK_BIN/lsof"
  run run_resources_zsh 'sys-ports --kill-port 3000 --yes'
  [ "$status" -eq 1 ]
  [ -e "$PICKER_MARKER" ]
  [ "$(cat "$RESOURCE_LOG")" = 'sudo -v' ]
  [[ "$output" == *"identity changed"*"no signal was sent"* ]]
}

@test "sys-services: a Turkish locale accepts unit names spelled with i or I" {
  use_zsh_locale tr_TR
  run run_resources_zsh "$TEST_ZSH_LOCALE"'
    _sys_services_validate_id systemd systemd-timesyncd.service || exit 11
    _sys_services_validate_id systemd Important.service || exit 12
    _sys_services_validate_id launchd com.apple.Finder || exit 13
    sys-services --disable demo.service --yes || exit 14
  '
  [ "$status" -eq 0 ] || { printf '%s\n' "$output" >&2; false; }
  [[ "$output" == *"DISABLE completed for demo.service."* ]]
}

@test "sys-services: identifiers stay ASCII where ranges follow collation" {
  use_zsh_locale en_US
  export UMLAUT=$'\xc3\xa4'
  run run_resources_zsh "$TEST_ZSH_LOCALE"'
    _sys_services_validate_id systemd "x$UMLAUT.service" && exit 11
    _sys_services_validate_id launchd "x$UMLAUT" && exit 12
    exit 0
  '
  [ "$status" -eq 0 ]
}
