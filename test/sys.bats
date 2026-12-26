#!/usr/bin/env bats
# shellcheck disable=SC2030,SC2031

setup() {
  load test_helper
}

teardown() {
  cleanup_sandbox
}

install_mutation_sentinels() {
  export SYS_MUTATION_LOG="$TEST_TEMP_DIR/sys-mutations"
  : > "$SYS_MUTATION_LOG"

  cat <<'EOF' > "$TEST_MOCK_BIN/kill"
#!/usr/bin/env bash
printf 'kill %s\n' "$*" >> "$SYS_MUTATION_LOG"
exit 97
EOF
  cat <<'EOF' > "$TEST_MOCK_BIN/systemctl"
#!/usr/bin/env bash
printf 'systemctl %s\n' "$*" >> "$SYS_MUTATION_LOG"
exit 97
EOF
  chmod +x "$TEST_MOCK_BIN/kill" "$TEST_MOCK_BIN/systemctl"
}

@test "sys: sys-menu.zsh and modules source cleanly" {
  run run_zsh "echo SOURCED"
  [ "$status" -eq 0 ]
  [[ "$output" == *"SOURCED"* ]]
}

@test "sys: Homebrew commands use the public analytics opt-out" {
  export BREW_ANALYTICS_LOG="$TEST_TEMP_DIR/brew-analytics"
  cat <<'EOF' > "$TEST_MOCK_BIN/brew"
#!/usr/bin/env bash
printf '%s:%s\n' \
  "${HOMEBREW_CURL_RETRIES:-unset}" \
  "${HOMEBREW_NO_ANALYTICS:-unset}" > "$BREW_ANALYTICS_LOG"
EOF
  chmod +x "$TEST_MOCK_BIN/brew"

  run run_zsh "_sys_brew list uv"

  [ "$status" -eq 0 ]
  [ "$(cat "$BREW_ANALYTICS_LOG")" = "0:1" ]
}

@test "sys: Homebrew commands omit Homebrew's environment hints" {
  export BREW_HINTS_LOG="$TEST_TEMP_DIR/brew-hints"
  cat <<'EOF' > "$TEST_MOCK_BIN/brew"
#!/usr/bin/env bash
printf '%s\n' "${HOMEBREW_NO_ENV_HINTS:-unset}" > "$BREW_HINTS_LOG"
EOF
  chmod +x "$TEST_MOCK_BIN/brew"
  export HOMEBREW_NO_ENV_HINTS=0

  run run_zsh "_sys_brew cleanup"

  [ "$status" -eq 0 ]
  [ "$(cat "$BREW_HINTS_LOG")" = "1" ]
}

@test "sys: no helper polls package locks or infers them from process names" {
  run run_zsh '
    (( ! ${+functions[_sys_package_lock_pause]} )) \
      && (( ! ${+functions[_sys_wait_for_package_manager]} )) \
      && (( ! ${+functions[_sys_package_manager_busy]} )) \
      && (( ! ${+functions[_sys_test_pkg_manager]} ))
  '

  [ "$status" -eq 0 ]
}

@test "sys: missing menu dependencies annotate only the affected entry" {
  run run_zsh '
    command() {
      if [[ "$1" == "-v" && "${2:-}" == "brew" ]]; then
        return 1
      fi
      builtin command "$@"
    }
    _sys_menu_entry "Update Homebrew Packages" "update-brew" \
      "Refresh formulae, upgrade installed packages, and clean old versions."
    _sys_menu_entry "Show System Info" "sys-info" \
      "Inspect OS, kernel, memory, tools, packages, and WSL state."
  '
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "  ○ Update Homebrew Packages (missing: brew)|update-brew|Refresh formulae, upgrade installed packages, and clean old versions." ]
  [ "${lines[1]}" = "  Show System Info|sys-info|Inspect OS, kernel, memory, tools, packages, and WSL state." ]
}

@test "sys: _sys_duration_label uses the core format with a standalone fallback" {
  run run_zsh "
    _sys_duration_label 0.4; print -r -- \$REPLY
    _sys_duration_label 65; print -r -- \$REPLY
    _sys_duration_label 3605; print -r -- \$REPLY
    unfunction _zdx_format_duration
    _sys_duration_label 65.7; print -r -- \$REPLY
  "
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "0.4s" ]
  [ "${lines[1]}" = "1m 05s" ]
  [ "${lines[2]}" = "1h 00m" ]
  [ "${lines[3]}" = "65s" ]
}

@test "sys: _sys_repeat_char repeats character" {
  run run_zsh "
    echo \$(_sys_repeat_char '#' 5)
    echo \$(_sys_repeat_char '=' 0)
  "
  [ "$status" -eq 0 ]
  [[ "${lines[0]}" == "#####" ]]
  [[ "${lines[1]}" == "" ]]
}

@test "sys: _sys_run_with_timeout runs command" {
  run run_zsh "
    _sys_run_with_timeout 5 echo 'timeout-ok'
  "
  [ "$status" -eq 0 ]
  [[ "$output" == *"timeout-ok"* ]]
}

@test "sys: _sys_run_with_timeout supports BusyBox-style timeout" {
  export TIMEOUT_CALLS_FILE="$TEST_TEMP_DIR/timeout-calls"
  : > "$TIMEOUT_CALLS_FILE"

  cat <<'EOF' > "$TEST_MOCK_BIN/timeout"
#!/usr/bin/env bash
{
  printf 'timeout'
  printf ' %q' "$@"
  printf '\n'
} >> "$TIMEOUT_CALLS_FILE"

if [[ "${1:-}" == "--help" ]]; then
  sleep 30
  exit 99
fi

[[ "${1:-}" == "-k" && "${2:-}" == "2s" ]] || exit 98
shift 2
duration="${1:-}"
shift
[[ "$duration" == *s && "$#" -gt 0 ]] || exit 98
"$@"
EOF
  chmod +x "$TEST_MOCK_BIN/timeout"

  run run_zsh "
    : > \"\$TIMEOUT_CALLS_FILE\"
    _sys_run_with_timeout 7 env echo timeout-busybox-ok
  "

  [ "$status" -eq 0 ]
  [[ "$output" == *"timeout-busybox-ok"* ]]
  [ "$(sed -n '1p' "$TIMEOUT_CALLS_FILE")" = \
    "timeout -k 2s 7s env echo timeout-busybox-ok" ]
  [ "$(wc -l < "$TIMEOUT_CALLS_FILE")" -eq 1 ]
  if grep -q -- '--foreground' "$TIMEOUT_CALLS_FILE"; then
    return 1
  fi
}

@test "sys: _sys_run_bounded_probe enforces time and byte limits" {
  run run_zsh \
    "_sys_run_bounded_probe 2 16 printf '%s' 'bounded-output'"
  [ "$status" -eq 0 ]
  [ "$output" = "bounded-output" ]

  run run_zsh \
    "_sys_run_bounded_probe 2 8 printf '%s' 'output-is-too-large'"
  [ "$status" -eq 1 ]
  [ -z "$output" ]

  run run_zsh "_sys_run_bounded_probe 1 64 zsh -f -c 'emulate -R zsh; sleep 5; print late'"
  [ "$status" -eq 124 ]
  [ -z "$output" ]
}

@test "sys: a bounded probe returns at its deadline while a descendant holds its output" {
  _zdx_test_prepare_monotonic_clock
  # The tool succeeds at once; its child keeps the inherited stdout open.
  cat > "$TEST_MOCK_BIN/lingering-tool" <<'MOCK'
#!/usr/bin/env bash
sleep 40 2>/dev/null 3>&- &
printf '%s\n' "$!" > "$HOME/lingering.pid"
printf 'started\n'
MOCK
  chmod +x "$TEST_MOCK_BIN/lingering-tool"

  run run_zsh '
    source "$TEST_MONOTONIC_CLOCK_FILE" || exit 90
    local started="" ended="" out=""
    local -i rc=0
    started=$(_zdx_test_monotonic_ns) || exit 91
    out=$(_sys_run_bounded_probe 1 64 "$TEST_MOCK_BIN/lingering-tool" </dev/null) \
      || rc=$?
    ended=$(_zdx_test_monotonic_ns) || exit 92
    builtin kill -KILL "$(<"$HOME/lingering.pid")" 2>/dev/null
    print -r -- "rc=$rc out=$out returned-first=$(( ended - started < 20000000000 ))"
  '
  [ "$status" -eq 0 ]
  [ "$output" = "rc=124 out= returned-first=1" ]
}

@test "sys: a bounded probe reports an interruption before an oversized output" {
  run run_zsh '
    local code="" out=""
    local -i rc
    for code in 130 143 3; do
      rc=0
      out=$(_sys_run_bounded_probe 5 8 zsh -fc \
        "emulate -R zsh; print -r -- output-is-too-large; exit $code" </dev/null) \
        || rc=$?
      print -r -- "${code}=${rc}:${out}"
    done
  '
  [ "$status" -eq 0 ]
  [ "$output" = $'130=130:\n143=143:\n3=1:' ]
}

@test "sys: a bounded probe can keep the output of a status that reports a result" {
  # shellcheck disable=SC2016  # Zsh expands this code, not Bash.
  run run_zsh '
    local code="" out=""
    local -i rc
    for code in 0 1 100 130 131 143; do
      rc=0
      out=$(_sys_run_bounded_probe --merge-stderr --any-status 5 64 zsh -fc \
        "emulate -R zsh; print -u2 -r -- listed; exit $code" </dev/null) || rc=$?
      print -r -- "${code}=${rc}:${out}"
    done
    # An oversized list must not read as the status that means no updates.
    rc=0
    out=$(_sys_run_bounded_probe --any-status 5 8 zsh -fc \
      "emulate -R zsh; print -r -- output-is-too-large; exit 1" </dev/null) || rc=$?
    print -r -- "large=${rc}:${out}"
  '
  [ "$status" -eq 0 ]
  [ "$output" = $'0=0:listed\n1=1:listed\n100=100:listed\n130=130:\n131=131:listed\n143=143:\nlarge=125:' ]
}

@test "sys: a bounded probe that could not run never reads as a result of its program" {
  run run_zsh '
    zmodload() { [[ "$*" != *zsh/datetime* ]] && builtin zmodload "$@"; }
    _sys_run_bounded_probe 5 64 print listed
    print -r -- "plain=$?"
    _sys_run_bounded_probe --any-status 5 64 print listed
    print -r -- "any-status=$?"
  '
  [ "$status" -eq 0 ]
  [ "$output" = $'plain=1\nany-status=125' ]

  # A builtin runs under the Zsh watchdog, which needs a marker file.
  printf '#!/bin/sh\nexit 1\n' > "$TEST_MOCK_BIN/mktemp"
  chmod -- 755 "$TEST_MOCK_BIN/mktemp"
  run run_zsh '
    local layer
    for layer in core standalone; do
      [[ "$layer" == core ]] || unfunction _zdx_run_with_timeout || return 90
      _sys_run_bounded_probe 5 64 print listed
      print -r -- "$layer plain=$?"
      _sys_run_bounded_probe --any-status 5 64 print listed
      print -r -- "$layer any-status=$?"
    done
  '
  [ "$status" -eq 0 ]
  [ "$output" = $'core plain=1\ncore any-status=125\nstandalone plain=1\nstandalone any-status=125' ]
}

@test "sys: a bounded probe passes stdin through and forwards its output byte for byte" {
  export PROBE_CAT
  PROBE_CAT=$(type -P cat)
  printf 'a\000b\n\n' > "$HOME/input"
  run run_zsh '
    _sys_run_bounded_probe 5 5 "$PROBE_CAT" < "$HOME/input" > "$HOME/output"
  '
  [ "$status" -eq 0 ]
  cmp "$HOME/input" "$HOME/output"
}

@test "sys: _sys_run_bounded_probe can merge stderr within the same bound" {
  run run_zsh '
    _sys_run_bounded_probe --merge-stderr 2 64 \
      zsh -fc "emulate -R zsh; print -r -- out; print -u2 -r -- err; exit 3"
    print -r -- "rc:$?"
  '
  [ "$status" -eq 0 ]
  [ "$output" = $'rc:3' ]

  run run_zsh '
    _sys_run_bounded_probe --merge-stderr 2 64 \
      zsh -fc "emulate -R zsh; print -r -- out; print -u2 -r -- err"
  '
  [ "$status" -eq 0 ]
  [ "$output" = $'out\nerr' ]

  run run_zsh '
    _sys_run_bounded_probe --merge-stderr 2 8 \
      zsh -fc "emulate -R zsh; print -u2 -r -- stderr-is-too-large"
  '
  [ "$status" -eq 1 ]
  [ -z "$output" ]
}

@test "sys: the tool resolver accepts only the usable active executable" {
  export DRIVE_ROOT="$TEST_TEMP_DIR/mnt"
  mkdir -p "$DRIVE_ROOT/c/Tools" "$TEST_TEMP_DIR/clt"
  printf '#!/usr/bin/env bash\nexit 0\n' > "$TEST_MOCK_BIN/zdx-usable"
  printf '#!/usr/bin/env bash\nexit 0\n' > "$TEST_MOCK_BIN/zdx-open"
  printf '#!/usr/bin/env bash\nexit 0\n' > "$DRIVE_ROOT/c/Tools/zdx-windows"
  printf '#!/usr/bin/env bash\nexit 97\n' > "$TEST_TEMP_DIR/clt/git"
  chmod 755 "$TEST_MOCK_BIN/zdx-usable" "$DRIVE_ROOT/c/Tools/zdx-windows" \
    "$TEST_TEMP_DIR/clt/git"
  chmod 777 "$TEST_MOCK_BIN/zdx-open"
  printf '#!/usr/bin/env bash\nexit 2\n' > "$TEST_MOCK_BIN/xcode-select"
  chmod +x "$TEST_MOCK_BIN/xcode-select"

  # shellcheck disable=SC2016  # Zsh expands this code, not Bash.
  run run_zsh '
    PATH="$TEST_TEMP_DIR/clt:$TEST_MOCK_BIN:$DRIVE_ROOT/c/Tools:/usr/bin:/bin"
    _sys_wsl_drive_root() { REPLY="$DRIVE_ROOT"; }
    _sys_macos_clt_stub_dir() { REPLY="$TEST_TEMP_DIR/clt"; }
    _SYS_CAPABILITIES=(os linux environment wsl)
    _SYS_CAPABILITIES_READY=1
    local tool
    for tool in zdx-usable zdx-missing zdx-open zdx-windows "../escape"; do
      _sys_tool_program "$tool"
      print -r -- "$tool:$?:${reply[1]:-}"
    done
    _SYS_CAPABILITIES=(os darwin environment native)
    _sys_tool_program git
    print -r -- "git:$?:${reply[1]:-}"
    _sys_tool_program zdx-windows
    print -r -- "darwin-drive:$?"
  '

  [ "$status" -eq 0 ]
  [ "$output" = $'zdx-usable:0:\nzdx-missing:1:\nzdx-open:3:world-writable executable\nzdx-windows:3:Windows executable\n../escape:2:\ngit:3:Command Line Tools placeholder\ndarwin-drive:0' ]
}

@test "sys: a tool behind a PATH entry that leaves a link with .. is usable" {
  mkdir -p "$HOME/versions/current" "$HOME/versions/tools" "$HOME/opt"
  ln -s "$HOME/versions/current" "$HOME/opt/app"
  printf '#!/usr/bin/env bash\nexit 0\n' > "$HOME/versions/tools/zdx-dotted"
  chmod 755 "$HOME/versions/tools/zdx-dotted"

  # shellcheck disable=SC2016  # Zsh expands this code, not Bash.
  run run_zsh '
    # The text opt/app/../tools reads as opt/tools, which does not exist.
    path=("$HOME/opt/app/../tools" $path)
    _SYS_CAPABILITIES=(os linux environment native)
    _SYS_CAPABILITIES_READY=1
    local REPLY
    local -a reply
    _sys_tool_program zdx-dotted
    print -r -- "$?:${reply[1]:-}"
    # Later checks resolve links, so the path must keep its meaning for them.
    [[ "$REPLY" -ef "$HOME/versions/tools/zdx-dotted" ]] || return 91
    [[ "${REPLY:A}" -ef "$HOME/versions/tools/zdx-dotted" ]] || return 92
    _sys_update_program_state "$REPLY"
  '

  [ "$status" -eq 0 ]
  [ "$output" = "0:" ]
}

@test "sys: privilege resolver uses direct access or the sudo recorder" {
  export PRIVILEGE_APT_LOG="$TEST_TEMP_DIR/privilege-apt-calls"
  : > "$PRIVILEGE_APT_LOG"
  cat <<'EOF' > "$TEST_MOCK_BIN/apt-get"
#!/usr/bin/env bash
{
  printf 'apt-get'
  printf ' %q' "$@"
  printf '\n'
} >> "$PRIVILEGE_APT_LOG"
EOF
  chmod +x "$TEST_MOCK_BIN/apt-get"
  export MOCK_SUDO_ALLOW="__validate__,apt-get"

  run run_zsh "
    _SYS_CAPABILITIES=(
      package_manager apt
      privilege direct
    )
    _SYS_CAPABILITIES_READY=1
    _sys_capabilities_refresh() { return 0; }
    _sys_clean_step_apt_cache
  "

  [ "$status" -eq 0 ]
  [ "$(cat "$PRIVILEGE_APT_LOG")" = "apt-get clean" ]
  [ ! -s "$MOCK_SUDO_LOG" ]

  : > "$PRIVILEGE_APT_LOG"
  : > "$MOCK_SUDO_LOG"
  run run_zsh "
    _SYS_CAPABILITIES=(
      package_manager apt
      privilege sudo
    )
    _SYS_CAPABILITIES_READY=1
    _sys_capabilities_refresh() { return 0; }
    _sys_clean_step_apt_cache
  "

  [ "$status" -eq 0 ]
  [ "$(cat "$PRIVILEGE_APT_LOG")" = "apt-get clean" ]
  if (( EUID == 0 )); then
    [ ! -s "$MOCK_SUDO_LOG" ]
  else
    [ "$(cat "$MOCK_SUDO_LOG")" = $'sudo -v\nsudo -n apt-get clean' ]
  fi
}

@test "sys: _sys_confirm rejects piped confirmation without a terminal" {
  run run_zsh "echo 'y' | _sys_confirm 'Proceed'"
  [ "$status" -eq 2 ]
  [[ "$output" == *"Interactive confirmation requires a terminal"* ]]

  run run_zsh "echo 'n' | _sys_confirm 'Proceed'"
  [ "$status" -eq 2 ]

  run run_zsh "_sys_confirm 'Proceed'"
  [ "$status" -eq 2 ]
}

@test "sys: _sys_has_systemd returns correctly" {
  run run_zsh "_sys_has_systemd"
  [ "$status" -eq 0 ] || [ "$status" -eq 1 ]
}

@test "sys: _sys_snap_ready returns correctly" {
  run run_zsh "_sys_snap_ready"
  [ "$status" -eq 0 ] || [ "$status" -eq 1 ]
}

@test "sys: _sys_run_logged suppresses success output and surfaces bounded failures" {
  local capture_tmp="$HOME/run-logged-tmp"
  mkdir -p "$capture_tmp"

  run run_zsh "
    export TMPDIR='$capture_tmp'
    _sys_run_logged test_cmd zsh -f -c \
      'emulate -R zsh; echo success-out; echo success-err >&2'
  "
  [ "$status" -eq 0 ]
  [[ "$output" == *'$ test_cmd  (output shown on failure)'* ]]
  [[ "$output" != *"success-out"* ]]
  [[ "$output" != *"success-err"* ]]
  [ -z "$(find "$capture_tmp" -mindepth 1 -print -quit)" ]

  run run_zsh "
    export TMPDIR='$capture_tmp'
    _sys_run_logged test_cmd zsh -f -c \
      'emulate -R zsh; echo failure-out; echo some-error >&2; exit 5'
  "
  [ "$status" -eq 5 ]
  [[ "$output" == *"failure-out"* ]]
  [[ "$output" == *"some-error"* ]]
  [ -z "$(find "$capture_tmp" -mindepth 1 -print -quit)" ]

  run run_zsh "
    export TMPDIR='$capture_tmp'
    _sys_run_logged bounded zsh -f -c \
      'emulate -R zsh; for i in {1..100}; do printf \"bounded-%03d\\n\" \"\$i\"; done; exit 9'
  "
  [ "$status" -eq 9 ]
  [[ "$output" != *"bounded-001"* ]]
  [[ "$output" == *"bounded-021"* ]]
  [[ "$output" == *"bounded-100"* ]]
  [ -z "$(find "$capture_tmp" -mindepth 1 -print -quit)" ]
}

@test "sys: _sys_run_logged closes command stdin" {
  local capture_tmp="$HOME/run-logged-stdin-tmp"
  mkdir -p "$capture_tmp"

  run run_zsh "
    export TMPDIR='$capture_tmp'
    print -r -- 'must-not-reach-command' | _sys_run_logged stdin-check \
      zsh -f -c 'emulate -R zsh; if IFS= read -r input; then print -r -- \"unexpected:\$input\"; exit 97; fi'
  "

  [ "$status" -eq 0 ]
  [[ "$output" == *'$ stdin-check  (output shown on failure)'* ]]
  [[ "$output" != *"must-not-reach-command"* ]]
  [[ "$output" != *"unexpected:"* ]]
  [ -z "$(find "$capture_tmp" -mindepth 1 -print -quit)" ]
}

@test "sys: sys-menu direct argument execution works" {
  run run_zsh "
    # Run sys-menu with subcommand direct argument
    sys-menu sys-info
  "
  [ "$status" -eq 0 ]
  [[ "$output" == *"System Information"* ]]
}

@test "sys: bounded probes and timeout markers work with NO_CLOBBER" {
  local capture_tmp="$HOME/noclobber-tmp"
  mkdir -p "$capture_tmp"

  run run_zsh "
    export TMPDIR='$capture_tmp'
    setopt NO_CLOBBER
    local probe_output=''
    probe_output=\$(_sys_run_bounded_probe 3 64 printf probe-data) || exit 11
    [[ \"\$probe_output\" == probe-data ]] || exit 12
    timeout() { return 127; }
    gtimeout() { return 127; }
    path=(\${path:#*coreutils*})
    whence() {
      [[ \"\$1\" == -p && \"\${@[-1]}\" == (timeout|gtimeout) ]] && return 1
      builtin whence \"\$@\"
    }
    _sys_run_with_timeout 1 sleep 5
  "

  [ "$status" -eq 124 ]
  [[ "$output" != *"file exists"* ]]
  [ -z "$(find "$capture_tmp" -mindepth 1 -print -quit)" ]
}

@test "sys: _sys_run_logged keeps the caller umask for the wrapped command" {
  local capture_tmp="$HOME/run-logged-umask-tmp"
  mkdir -p "$capture_tmp"

  run run_zsh "
    export TMPDIR='$capture_tmp'
    umask 022
    _sys_run_logged umask-check zsh -f -c 'emulate -R zsh; umask >\"\$HOME/wrapped.umask\"; : >\"\$HOME/created\"' \
      || exit 1
    [[ \"\$(umask)\" == 022 ]]
  "

  [ "$status" -eq 0 ]
  [ "$(cat "$HOME/wrapped.umask")" = "022" ]
  [ "$(file_mode "$HOME/created")" = "644" ]
  [ -z "$(find "$capture_tmp" -mindepth 1 -print -quit)" ]
}
