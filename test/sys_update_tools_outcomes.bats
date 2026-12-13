#!/usr/bin/env bats
# shellcheck disable=SC2016,SC2030,SC2031

setup() {
  load test_helper
  export TOOL_LOG="$TEST_TEMP_DIR/tool.log"
  : > "$TOOL_LOG"
  printf '%s\n' 'black 24.1.0' > "$HOME/pipx.before"
  printf '%s\n' 'black 24.2.0' > "$HOME/pipx.after"
  local tool
  for tool in rustup rustc pipx; do
    printf '#!%s\n' "$BASH" > "$TEST_MOCK_BIN/$tool"
    cat >> "$TEST_MOCK_BIN/$tool" <<'MOCK'
set -u
name="${0##*/}"
stage=before
[[ ! -e "$HOME/updated" ]] || stage=after
printf '%s %s %s\n' "$name" "$*" "$stage" >> "$TOOL_LOG"
case "$name:$*" in
  'rustc:--version'|'pipx:list --short')
    [[ "${INTERRUPT_AT:-}" != "$stage" ]] || exit "$INTERRUPT_STATUS"
    if [[ "$name" == pipx ]]; then
      cat "$HOME/pipx.$stage"
    elif [[ "$stage" == before ]]; then
      printf 'rustc 1.80.0\n'
    else
      printf 'rustc 1.81.0\n'
    fi
    ;;
  'rustup:update'|'pipx:upgrade-all') : > "$HOME/updated" ;;
  *) exit 97 ;;
esac
MOCK
    chmod -- 700 "$TEST_MOCK_BIN/$tool"
  done
}

teardown() {
  cleanup_sandbox
}

run_tool_step() {
  export TOOL_STEP="$1"
  run_zsh '
    _sys_capabilities_refresh() { return 0; }
    _sys_has_capability() { [[ "$1" == environment:wsl && -n "${WIN_TOOL:-}" ]]; }
    _sys_wsl_windows_program() { [[ "${1:t}" == "${WIN_TOOL:-}" ]]; }
    local -a reply=()
    _sys_step_exec "$TOOL_STEP"
    local -i result=$?
    print -r -- "outcome:${reply[1]}|${reply[2]}"
    return $result
  '
}

@test "sys tool outcomes: an absent AWS CLI has a missing marker and skips without an installer" {
  run run_zsh '
    path=()
    _sys_capabilities_refresh() { return 0; }
    _sys_has_capability() { return 1; }
    _sys_menu_entry "Update AWS CLI" update-awscli "AWS CLI"
    local -a reply=()
    _sys_step_exec update-awscli || exit 91
    print -r -- "outcome:${reply[1]}|${reply[2]}"
    update-awscli --dry-run >"$HOME/dry.out"
  '
  [ "$status" -eq 0 ]
  [[ "$output" == *"○ Update AWS CLI (missing: aws)|update-awscli|AWS CLI"* ]]
  [[ "$output" == *"outcome:skipped|not installed"* ]]
  [[ "$output" == *"AWS CLI not installed, skipping."* ]]
  [[ "$output" != *"bundle installation"* ]]
  [ ! -s "$HOME/dry.out" ]
  [ ! -s "$MOCK_SUDO_LOG" ]
}

@test "sys tool outcomes: WSL ignores a Windows rustc before and after updating native rustup" {
  export WIN_TOOL=rustc
  run run_tool_step update-rust
  [ "$status" -eq 0 ]
  [ "$(cat "$TOOL_LOG")" = "rustup update before" ]
  [[ "$output" == *"outcome:done|"* ]]
}

@test "sys tool outcomes: a world-writable rustc never supplies version evidence" {
  chmod -- 777 "$TEST_MOCK_BIN/rustc"
  run run_tool_step update-rust
  [ "$status" -eq 0 ]
  [ "$(cat "$TOOL_LOG")" = "rustup update before" ]
  [[ "$output" == *"outcome:done|"* ]]
}

@test "sys tool outcomes: interruptions stop a Rust or pipx observation in either phase" {
  local step interruption stage
  for step in update-rust update-pipx; do
    for interruption in 130 143; do
      for stage in before after; do
        export INTERRUPT_AT="$stage" INTERRUPT_STATUS="$interruption"
        rm -f -- "$HOME/updated"
        : > "$TOOL_LOG"
        run run_tool_step "$step"
        [ "$status" -eq "$interruption" ] || { printf '%s\n' "$step $stage: $output" >&2; false; }
        [[ "$output" == *"outcome:interrupted|"* ]]
        if [[ "$stage" == before ]]; then
          [ ! -e "$HOME/updated" ]
          [ "$(wc -l < "$TOOL_LOG")" -eq 1 ]
        else
          [ -e "$HOME/updated" ]
          [ "$(wc -l < "$TOOL_LOG")" -eq 3 ]
        fi
      done
    done
  done
}

@test "sys tool outcomes: pipx requires comparable unambiguous before and after inventories" {
  local inventory
  for inventory in 'ruff 1.0' 'bad record with spaces' $'black 24.1\nblack 24.2' ''; do
    printf '%s\n' "$inventory" > "$HOME/pipx.after"
    rm -f -- "$HOME/updated"
    run run_tool_step update-pipx
    [ "$status" -eq 0 ]
    [ -e "$HOME/updated" ]
    [[ "$output" == *"outcome:done|upgrade-all completed"* ]]
  done
}

@test "sys tool outcomes: the Rust and pipx headings match the menu actions" {
  run run_zsh 'update-rust && update-pipx'
  [ "$status" -eq 0 ]
  [[ "$output" == *"Updating Rust Toolchains"* ]]
  [[ "$output" == *"Updating pipx Packages"* ]]
}
