#!/usr/bin/env bats
# shellcheck disable=SC2016

setup() {
  load test_helper
  mkdir -m 700 "$HOME/shared" "$HOME/shared/private"
  export SYS_TEST_TEMP="$HOME/shared/private"
  export SYS_REAL_MKTEMP
  SYS_REAL_MKTEMP=$(command -v mktemp)
  cat > "$TEST_MOCK_BIN/mktemp" <<'MOCK'
#!/usr/bin/env bash
printf '%s\n' "$@" >> "$HOME/temp-allocation.calls"
exec "$SYS_REAL_MKTEMP" "$@"
MOCK
  chmod -- 700 "$TEST_MOCK_BIN/mktemp"
  cat > "$TEST_MOCK_BIN/sys-probe" <<'MOCK'
#!/usr/bin/env bash
printf 'called\n' >> "$HOME/probe.calls"
printf 'probe-data\n'
MOCK
  chmod -- 700 "$TEST_MOCK_BIN/sys-probe"
  # A stock Mac has no timeout command, and the watchdog that replaces it needs
  # a private file. Its own test below hides this one.
  cat > "$TEST_MOCK_BIN/timeout" <<'MOCK'
#!/usr/bin/env bash
[[ "$1 $2 $3" == '-k 2s '*s ]] || exit 98
shift 3
exec "$@"
MOCK
  chmod -- 700 "$TEST_MOCK_BIN/timeout"
}

teardown() { cleanup_sandbox; }

# Files are refused below an unsafe root. A bounded probe under an external
# timeout keeps its output in memory, so it still works there and allocates
# nothing.
sys_refuse_temp() {
  run run_zsh '
    export TMPDIR="$SYS_TEST_TEMP"
    local validation_rc=0 staging_rc=0
    _sys_temp_parent_safe "$TMPDIR" || validation_rc=$?
    _sys_apt_key_session_open || staging_rc=$?
    print -r -- "$validation_rc,$staging_rc"
    _sys_run_bounded_probe 5 1024 "$TEST_MOCK_BIN/sys-probe" </dev/null
  '
  [ "$status" -eq 0 ]
  [ "$output" = $'1,1\nprobe-data' ]
  [ ! -e "$HOME/temp-allocation.calls" ]
}

@test "sys temporary safety: refuse APT staging under an unsafe leaf" {
  chmod -- 777 "$SYS_TEST_TEMP"
  sys_refuse_temp
}

@test "sys temporary safety: refuse APT staging below a group-writable ancestor" {
  use_test_accounts shared
  chmod -- 770 "$HOME/shared"
  sys_refuse_temp
}

@test "sys temporary safety: refuse APT staging below a non-sticky writable ancestor" {
  chmod -- 777 "$HOME/shared"
  sys_refuse_temp
}

@test "sys temporary safety: a standalone probe under an external timeout needs no temporary root" {
  chmod -- 777 "$SYS_TEST_TEMP"
  run zsh -f -c '
    emulate -R zsh
    source "$1/functions/sys-common.zsh" || exit 90
    export TMPDIR="$SYS_TEST_TEMP"
    _sys_run_bounded_probe 5 1024 "$TEST_MOCK_BIN/sys-probe" </dev/null
  ' _ "$TEST_SUITE_ROOT"
  [ "$status" -eq 0 ]
  [ "$output" = probe-data ]
  [ ! -e "$HOME/temp-allocation.calls" ]
}

@test "sys temporary safety: standalone watchdog refuses writable ancestors" {
  use_test_accounts shared
  chmod -- 770 "$HOME/shared"
  run zsh -f -c '
    emulate -R zsh
    source "$1/functions/sys-common.zsh" || exit 90
    # Select the native watchdog without changing the real host PATH.
    whence() {
      if [[ "$1" == -p && "${@[-1]}" == (timeout|gtimeout) ]]; then return 1; fi
      builtin whence "$@"
    }
    export TMPDIR="$SYS_TEST_TEMP"
    _sys_run_with_timeout 5 "$TEST_MOCK_BIN/sys-probe"
  ' _ "$TEST_SUITE_ROOT"
  [ "$status" -eq 1 ]
  [ ! -e "$HOME/temp-allocation.calls" ]
  [ ! -e "$HOME/probe.calls" ]
}

@test "sys temporary safety: update steps name an unsafe root before any observation" {
  chmod -- 777 "$SYS_TEST_TEMP"
  local tool step
  # Every step finds its tool or checkout, and none of the tools may start.
  for tool in aws starship gcloud uv fnm rustup pipx fzf git brew; do
    cp "$TEST_MOCK_BIN/sys-probe" "$TEST_MOCK_BIN/$tool"
  done
  mkdir -p "$HOME/.oh-my-zsh/.git" "$HOME/.oh-my-zsh/custom/plugins/sample/.git"
  for step in update-awscli update-starship update-gcloud update-uv-system \
    update-node nvm update-rust update-pipx update-fzf update-omz \
    update-zsh-plugins; do
    if [[ "$step" == nvm ]]; then
      step=update-node
      rm -- "$TEST_MOCK_BIN/fnm"
      mkdir "$HOME/.nvm"
    fi
    export SYS_TEST_STEP="$step"
    run run_zsh '
      _sys_capabilities_refresh() { return 0; }
      _sys_has_capability() { return 1; }
      nvm() { "$TEST_MOCK_BIN/sys-probe" "$@"; }
      export ZSH="$HOME/.oh-my-zsh" ZSH_CUSTOM="$HOME/.oh-my-zsh/custom"
      export TMPDIR="$SYS_TEST_TEMP"
      path=("$TEST_MOCK_BIN")
      local -a reply=()
      _sys_step_exec "$SYS_TEST_STEP"
      local -i result=$?
      print -r -- "outcome:${reply[1]}|${reply[2]}"
      return $result
    '
    [ "$status" -eq 1 ]
    [[ "$output" == *"TMPDIR must be an owner-private or root-owned sticky directory"* ]]
    [[ "$output" == *"outcome:blocked|unsafe temporary directory"* ]]
    [ ! -e "$HOME/probe.calls" ]
  done

  # An absent tool is still skipped.
  rm -- "$TEST_MOCK_BIN/uv"
  run run_zsh '
    path=("$TEST_MOCK_BIN")
    TMPDIR="$SYS_TEST_TEMP" update-uv-system
  '
  [ "$status" -eq 0 ]
  [[ "$output" == *"uv not installed, skipping."* ]]
}

@test "sys temporary safety: the aggregate never plans updates below an unsafe root" {
  chmod -- 777 "$SYS_TEST_TEMP"
  # Host detection would find no platform here, and leave its updates out.
  run run_zsh '
    _sys_step_applies() { print -r -- "$1" >> "$HOME/planned"; return 1; }
    TMPDIR="$SYS_TEST_TEMP" update-system --yes
  '
  [ "$status" -eq 1 ]
  [[ "$output" == *"TMPDIR must be an owner-private or root-owned sticky directory"* ]]
  [ ! -e "$HOME/planned" ]
}

@test "sys temporary safety: trusted aliases resolve to the physical staging root" {
  ln -s "$HOME/shared" "$HOME/alias"
  run run_zsh '
    export TMPDIR="$HOME/alias/private"
    _sys_temp_parent_safe "$TMPDIR" || exit 90
    [[ "$REPLY" == "$SYS_TEST_TEMP" ]] || exit 91
    _sys_apt_key_session_open || exit 92
    local session="$REPLY"
    [[ "${session:h}" == "$SYS_TEST_TEMP" ]] || exit 93
    _sys_apt_key_session_close "$session" "${reply[1]}" || exit 94
    [[ -z "$(command ls -A "$SYS_TEST_TEMP")" ]] || exit 95
  '
  [ "$status" -eq 0 ]
  [ -s "$HOME/temp-allocation.calls" ]
  run grep -F "$HOME/alias" "$HOME/temp-allocation.calls"
  [ "$status" -eq 1 ]
}

@test "sys temporary safety: key workspace cleanup refuses a replacement at the same path" {
  run run_zsh '
    export TMPDIR="$SYS_TEST_TEMP"
    local -a reply=()
    _sys_apt_key_session_open || exit 90
    local session="$REPLY" identity="${reply[1]}"
    command mv -- "$session" "$session.original" || exit 91
    command mkdir -m 700 -- "$session" || exit 92
    print -r -- retained > "$session/foreign" || exit 93
    _sys_apt_key_session_close "$session" "$identity" && exit 94
    [[ "$(<"$session/foreign")" == retained ]]
  '
  [ "$status" -eq 0 ]
}
