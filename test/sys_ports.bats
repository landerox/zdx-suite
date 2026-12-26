#!/usr/bin/env bats

setup() {
  load test_helper

  export MOCK_LSOF_EMPTY=0
  export MOCK_PS_PID_DEAD=0

  # Clear kill history
  export KILL_HISTORY_FILE="$TEST_TEMP_DIR/kill_history"
  : > "$KILL_HISTORY_FILE"

  # Create a machine-readable lsof mock compatible with the -F contract.
  cat <<'EOF' > "$TEST_MOCK_BIN/lsof"
#!/usr/bin/env bash
if [[ "$MOCK_LSOF_EMPTY" == "1" ]]; then
  exit 1
fi

case " $* " in
  *" -iTCP "*)
    printf '%s\n' \
      p12345 cnode PTCP n127.0.0.1:3000 \
      p12346 cpostgres PTCP n127.0.0.1:5432
    ;;
  *" -iUDP "*)
    printf '%s\n' p12347 cdnsmasq PUDP n127.0.0.1:53
    ;;
  *)
    exit 1
    ;;
esac
EOF
  chmod +x "$TEST_MOCK_BIN/lsof"

  # Create a stable process-fingerprint ps mock.
  cat <<'EOF' > "$TEST_MOCK_BIN/ps"
#!/usr/bin/env bash
pid=""
output_field=""
while (( $# )); do
  case "$1" in
    -p)
      pid="${2:-}"
      shift 2
      ;;
    -o)
      output_field="${2:-}"
      shift 2
      ;;
    *)
      shift
      ;;
  esac
done

if [[ -n "$pid" ]]; then
  if [[ -f "$HOME/dead_$pid" || "${MOCK_PS_PID_DEAD:-}" == "1" ]]; then
    exit 1
  fi

  case "$output_field" in
    uid=)    /usr/bin/id -u ;;
    lstart=) echo "Fri Jul 24 12:00:00 2026" ;;
    comm=)   echo "node" ;;
    *)       echo "  $pid" ;;
  esac
  exit 0
fi

# Fallback
if [[ -x /usr/bin/ps ]]; then
  exec /usr/bin/ps "$@"
elif [[ -x /bin/ps ]]; then
  exec /bin/ps "$@"
fi
exit 1
EOF
  chmod +x "$TEST_MOCK_BIN/ps"

  # Create mock kill in TEST_MOCK_BIN
  cat <<'EOF' > "$TEST_MOCK_BIN/kill"
#!/usr/bin/env bash
echo "$@" >> "$KILL_HISTORY_FILE"
has_sigkill=0
if [[ "$*" == *"-9"* ]]; then
  has_sigkill=1
fi
for arg in "$@"; do
  if [[ "$arg" =~ ^[0-9]+$ ]]; then
    if [[ "$has_sigkill" -eq 1 || -z "$MOCK_STUBBORN" ]]; then
      touch "$HOME/dead_$arg"
    fi
  fi
done
exit 0
EOF
  chmod +x "$TEST_MOCK_BIN/kill"
}

teardown() {
  cleanup_sandbox
}

# These regressions exercise the lsof -F contract. Linux now prefers ss when
# it exists, so pin lsof explicitly instead of inheriting the host's ss.
run_ports_zsh() {
  run_zsh "
    source \"\$ZSH_CUSTOM/functions/sys-menu.zsh\" || exit 98
    _sys_linux_ports_backend() { print -r -- lsof; }
    _sys_wsl_ports_backend() { print -r -- lsof; }
    $1
  "
}

@test "sys-ports: --help works" {
  run run_ports_zsh "sys-ports --help"
  [ "$status" -eq 0 ]
  [[ "$output" == *"sys-ports --list"* ]]
  [[ "$output" == *"sys-ports --kill"* ]]
}

@test "sys-ports: --list emits canonical listening-port TSV" {
  run run_ports_zsh "sys-ports --list"
  [ "$status" -eq 0 ]
  [[ "$output" == *$'port\tudp\t53\t127.0.0.1\t12347\tdnsmasq'* ]]
  [[ "$output" == *$'port\ttcp\t3000\t127.0.0.1\t12345\tnode'* ]]
  [[ "$output" == *$'port\ttcp\t5432\t127.0.0.1\t12346\tpostgres'* ]]
  [[ "$output" != *"COMMAND"* ]]
}

@test "sys-ports: --list handles empty ports list gracefully" {
  export MOCK_LSOF_EMPTY=1
  run run_ports_zsh "sys-ports --list"
  [ "$status" -eq 0 ]
  [[ "$output" == *"No active listening ports were found."* ]]
}

@test "sys-ports: a failed listing is reported and never used as a listener inventory" {
  # lsof exits 1 without output when nothing matched; rows with that status
  # come from a listing that hit an error.
  cat > "$TEST_MOCK_BIN/lsof" <<'MOCK'
#!/usr/bin/env bash
case " $* " in
  *" -iTCP "*) printf '%s\n' p12345 cnode PTCP n127.0.0.1:3000 ;;
  *" -iUDP "*) printf '%s\n' p12347 cdnsmasq PUDP n127.0.0.1:53 ;;
esac
[[ " $* " != *" -i$MOCK_FAILED_LISTING "* ]]
MOCK
  cat > "$TEST_MOCK_BIN/ss" <<'MOCK'
#!/usr/bin/env bash
printf '%s\n' 'tcp LISTEN 0 511 127.0.0.1:3000 0.0.0.0:* users:(("node",pid=12345,fd=3))'
exit 1
MOCK
  chmod +x "$TEST_MOCK_BIN/ss"
  local failed backend message
  for failed in TCP UDP ss; do
    export MOCK_FAILED_LISTING="$failed"
    backend=""
    message="lsof failed while listing $failed sockets"
    if [[ "$failed" == ss ]]; then
      backend='_sys_ports_backend() { print -r -- ss; }; '
      message="ss failed while listing sockets"
    fi
    run run_ports_zsh "$backend"'sys-ports --list 2>"$HOME/list.stderr"'
    [ "$status" -eq 1 ]
    [ -z "$output" ]
    grep -Fq "$message" "$HOME/list.stderr"

    run run_ports_zsh "$backend"'sys-ports --kill-port 3000 --protocol tcp --yes'
    [ "$status" -eq 1 ]
    [ ! -s "$KILL_HISTORY_FILE" ]
  done
}

@test "sys-ports: a listing whose output stays open or exceeds its limit is a failure" {
  # The mock succeeds at once; its child keeps the inherited stdout open.
  cat > "$TEST_MOCK_BIN/lsof" <<'MOCK'
#!/usr/bin/env bash
case " $* " in
  *" -i$MOCK_HELD_LISTING "*)
    sleep 20 2>/dev/null 3>&- &
    printf '%s\n' "$!" > "$HOME/holder.pid"
    ;;
  *" -i$MOCK_LATE_LISTING "*)
    # Writes after the shell that runs this program has collected its status.
    {
      while kill -0 "$$" 2>/dev/null; do sleep 0.1; done
      sleep 0.2
      printf 'late\n'
    } 3>&- &
    ;;
esac
case " $* " in
  *" -iTCP "*) printf '%s\n' p12345 cnode PTCP n127.0.0.1:3000 ;;
  *" -iUDP "*) printf '%s\n' p12347 cdnsmasq PUDP n127.0.0.1:53 ;;
esac
case " $* " in
  *" -i$MOCK_LONG_LISTING "*) printf '%1100000s\n' "" ;;
esac
exit 0
MOCK
  local protocol
  for protocol in TCP UDP; do
    export MOCK_HELD_LISTING="$protocol" MOCK_LONG_LISTING="" MOCK_LATE_LISTING=""
    run run_ports_zsh '
      functions[_ports_read_bounded]="${functions[_sys_read_bounded]}"
      _sys_read_bounded() { _ports_read_bounded 1 "$2"; }
      local -i list_rc=0
      sys-ports --list 2>"$HOME/list.stderr" || list_rc=$?
      # The child still runs, so the command did not wait for it.
      builtin kill -KILL "$(<"$HOME/holder.pid")" || exit 31
      exit $list_rc
    '
    [ "$status" -eq 124 ]
    [ -z "$output" ]
    grep -Fq "lsof failed while listing $protocol sockets (status 124)." "$HOME/list.stderr"

    # Too long, or continued by the child after lsof itself has ended.
    export MOCK_HELD_LISTING="" MOCK_LONG_LISTING="$protocol"
    run run_ports_zsh 'sys-ports --list 2>"$HOME/list.stderr"'
    [ "$status" -eq 1 ]
    [ -z "$output" ]
    grep -Fq "lsof failed while listing $protocol sockets (status 1)." "$HOME/list.stderr"
    export MOCK_LONG_LISTING="" MOCK_LATE_LISTING="$protocol"
    run run_ports_zsh 'sys-ports --list 2>"$HOME/list.stderr"'
    [ "$status" -eq 1 ]
    [ -z "$output" ]
  done
}

@test "sys-ports: --kill with invalid target fails" {
  run run_ports_zsh "sys-ports --kill abc"
  [ "$status" -eq 2 ]
  [[ "$output" == *"use port:PORT"* ]]
}

@test "sys-ports: PID targets are rejected in favor of sys-processes" {
  run run_ports_zsh "sys-ports --kill pid:12345 --yes"
  [ "$status" -eq 2 ]
  [[ "$output" == *"Unsupported target 'pid:12345'"* ]]
  [[ "$output" == *"sys-processes --terminate"* ]]

  run run_ports_zsh "sys-ports --kill-pid 12345 --yes"
  [ "$status" -eq 2 ]
  [[ "$output" == *"Unknown option: --kill-pid"* ]]

  [ ! -s "$KILL_HISTORY_FILE" ]
}

@test "sys-ports: --kill-port with non-existent listener fails safely" {
  run run_ports_zsh "sys-ports --kill-port 9999 --yes"
  [ "$status" -eq 1 ]
  [[ "$output" == *"No visible process is listening on port 9999"* ]]
}

@test "sys-ports: --kill-port sends one SIGTERM with explicit consent" {
  run run_ports_zsh "sys-ports --kill-port 3000 --protocol tcp --yes"
  [ "$status" -eq 0 ]
  [[ "$output" == *"send SIGTERM to PID 12345"* ]]
  [[ "$output" == *"SIGTERM sent to PID 12345"* ]]

  kill_calls=$(cat "$KILL_HISTORY_FILE")
  [ "$kill_calls" = "-s TERM 12345" ]
}

@test "sys-ports: --kill-port --force sends SIGKILL without automatic escalation" {
  run run_ports_zsh "sys-ports --kill-port 3000 --protocol tcp --force --yes"
  [ "$status" -eq 0 ]
  [[ "$output" == *"send SIGKILL to PID 12345"* ]]
  [[ "$output" == *"SIGKILL sent to PID 12345"* ]]

  kill_calls=$(cat "$KILL_HISTORY_FILE")
  [ "$kill_calls" = "-s KILL 12345" ]
}

@test "sys-ports: a listing leaves the caller's input unread" {
  mv "$TEST_MOCK_BIN/lsof" "$TEST_MOCK_BIN/lsof-records"
  printf '#!%s\ncat > /dev/null\nexec "%s" "$@"\n' "$BASH" "$TEST_MOCK_BIN/lsof-records" \
    > "$TEST_MOCK_BIN/lsof"
  chmod -- 700 "$TEST_MOCK_BIN/lsof"
  run run_ports_zsh '
    print -r -- "next line" | {
      sys-ports --list > "$HOME/listing" || exit 90
      IFS= read -r remaining
      print -r -- "$remaining"
    }
  '
  [ "$status" -eq 0 ]
  [ "$output" = "next line" ]
  grep -q '^port' "$HOME/listing"
}
