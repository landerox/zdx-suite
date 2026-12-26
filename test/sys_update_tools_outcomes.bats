#!/usr/bin/env bats
# shellcheck disable=SC2016,SC2030,SC2031

setup() {
  load test_helper
  export TOOL_LOG="$TEST_TEMP_DIR/tool.log" TOOL_BREW_PREFIX="$TEST_TEMP_DIR/brew"
  : > "$TOOL_LOG"
  mkdir -m 700 "$TOOL_BREW_PREFIX"
  printf '%s\n' 'black 24.1.0' > "$HOME/pipx.before"
  printf '%s\n' 'black 24.2.0' > "$HOME/pipx.after"
  printf '%s\n' 'rustc 1.80.0' > "$HOME/rustc.before"
  printf '%s\n' 'rustc 1.81.0' > "$HOME/rustc.after"
  local tool
  for tool in rustup rustc pipx gcloud uv fnm brew; do
    printf '#!%s\n' "$BASH" > "$TEST_MOCK_BIN/$tool"
    cat >> "$TEST_MOCK_BIN/$tool" <<'MOCK'
set -u
name="${0##*/}"
# Homebrew owns none of the tools.
case "$name:$*" in
  'brew:--prefix') printf '%s\n' "$TOOL_BREW_PREFIX"; exit 0 ;;
  'brew:list --formula') exit 0 ;;
esac
stage=before
[[ ! -e "$HOME/updated" ]] || stage=after
if [[ -n "${CALLER_INPUT:-}" ]] && IFS= read -r line; then
  printf 'consumed %s\n' "$line" >> "$TOOL_LOG"
fi
printf '%s %s %s\n' "$name" "$*" "$stage" >> "$TOOL_LOG"
[[ "$name $* $stage" != "${INTERRUPT_AT:-}" ]] || exit "$INTERRUPT_STATUS"
case "$name:$*" in
  'rustc:--version'|'pipx:list --short') cat "$HOME/$name.$stage" ;;
  'gcloud:version') printf 'Google Cloud SDK 500.0.0\n' ;;
  'uv:--version') printf 'uv 0.8.0\n' ;;
  'fnm:current'|'nvm:current'|'nvm:version default'|'nvm:version lts/*') printf 'v22.1.0\n' ;;
  'fnm:use lts-latest'|'fnm:default lts-latest'|'nvm:use v22.1.0'|'nvm:alias default v22.1.0') ;;
  'rustup:update'|'pipx:upgrade-all'|'gcloud:components update --quiet'|'uv:self update'|\
  'fnm:install --lts'|'nvm:install --lts') : > "$HOME/updated" ;;
  *) exit 97 ;;
esac
MOCK
    chmod -- 700 "$TEST_MOCK_BIN/$tool"
  done
  # uv updates only the copy that its standalone installer recorded.
  mkdir -p "$HOME/.config/uv"
  printf '{"install_prefix":"%s"}\n' "$TEST_MOCK_BIN" > "$HOME/.config/uv/uv-receipt.json"
  # nvm is a shell function; run_tool_step defines it when NVM_DIR is set.
  cp "$TEST_MOCK_BIN/fnm" "$HOME/nvm"
}

teardown() {
  cleanup_sandbox
}

# Usage: run_tool_step STEP [zsh-preamble]
run_tool_step() {
  export TOOL_STEP="$1"
  run_zsh "${2-}"'
    _sys_capabilities_refresh() { return 0; }
    _sys_has_capability() { [[ "$1" == environment:wsl && -n "${WIN_TOOL:-}" ]]; }
    _sys_wsl_windows_program() { [[ "${1:t}" == "${WIN_TOOL:-}" ]]; }
    if [[ -n "${NVM_DIR:-}" ]]; then
      nvm() { "$HOME/nvm" "$@"; }
      command() {
        [[ "$1 $2" != "-v fnm" ]] || return 1
        builtin command "$@"
      }
    fi
    local caller_line=""
    local -a reply=()
    {
      _sys_step_exec "$TOOL_STEP"
      local -i result=$?
      IFS= read -r caller_line
    } <<< "${CALLER_INPUT:-}"
    print -r -- "outcome:${reply[1]}|${reply[2]}"
    print -r -- "caller:$caller_line"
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

@test "sys tool outcomes: an interrupted observation ends a tool step in either phase" {
  local -a reads=(
    'update-rust|rustc --version before' 'update-rust|rustc --version after'
    'update-pipx|pipx list --short before' 'update-pipx|pipx list --short after'
    'update-gcloud|gcloud version before' 'update-gcloud|gcloud version after'
    'update-uv-system|uv --version before' 'update-uv-system|uv --version after'
    'update-node|fnm current before' 'update-node|fnm current after'
    'update-node|nvm current before' 'update-node|nvm version default before'
    'update-node|nvm version lts/* after' 'update-node|nvm current after'
  )
  local read_call interruption
  for read_call in "${reads[@]}"; do
    unset NVM_DIR
    [[ "$read_call" != *'|nvm '* ]] || export NVM_DIR="$HOME/.nvm"
    [[ -z "${NVM_DIR:-}" ]] || mkdir -p "$NVM_DIR"
    export INTERRUPT_AT="${read_call#*|}"
    for interruption in 130 143; do
      export INTERRUPT_STATUS="$interruption"
      rm -f -- "$HOME/updated"
      : > "$TOOL_LOG"
      run run_tool_step "${read_call%%|*}"
      [ "$status" -eq "$interruption" ] || { printf '%s\n' "$read_call: $output" >&2; false; }
      [[ "$output" == *"outcome:interrupted|"* ]]
      # The interrupted read is the last command that ran.
      [ "$(tail -n 1 "$TOOL_LOG")" = "$INTERRUPT_AT" ]
      if [[ "$INTERRUPT_AT" == *' before' ]]; then
        [ ! -e "$HOME/updated" ]
      else
        [ -e "$HOME/updated" ]
      fi
    done
  done
}

@test "sys tool outcomes: no tool step takes the input of its caller" {
  export CALLER_INPUT="the next answer"
  local step
  for step in update-rust update-pipx update-gcloud update-uv-system update-node nvm; do
    if [[ "$step" == nvm ]]; then
      step=update-node
      export NVM_DIR="$HOME/.nvm"
      mkdir -p "$NVM_DIR"
    fi
    rm -f -- "$HOME/updated"
    run run_tool_step "$step"
    [ "$status" -eq 0 ] || { printf '%s\n' "$step: $output" >&2; false; }
    [ -e "$HOME/updated" ]
    [[ "$output" == *"caller:the next answer"* ]] || { cat "$TOOL_LOG" >&2; false; }
  done
  ! grep -q '^consumed ' "$TOOL_LOG" || false
}

@test "sys tool outcomes: a rebuilt pre-release Rust toolchain is an update" {
  printf '%s\n' 'rustc 1.85.0-nightly (9fc6b4312 2024-12-30)' > "$HOME/rustc.before"
  printf '%s\n' 'rustc 1.85.0-nightly (4d669fb34 2025-01-01)' > "$HOME/rustc.after"
  run run_tool_step update-rust
  [ "$status" -eq 0 ]
  [[ "$output" == *"outcome:updated|1.85.0-nightly (9fc6b4312 2024-12-30) → 1.85.0-nightly (4d669fb34 2025-01-01)"* ]]

  rm -f -- "$HOME/updated"
  cp "$HOME/rustc.before" "$HOME/rustc.after"
  run run_tool_step update-rust
  [ "$status" -eq 0 ]
  [[ "$output" == *"outcome:current|1.85.0-nightly (9fc6b4312 2024-12-30)"* ]]

  # A stable release is identified by its number alone.
  rm -f -- "$HOME/updated"
  printf '%s\n' 'rustc 1.80.0 (051478957 2024-07-21)' > "$HOME/rustc.before"
  printf '%s\n' 'rustc 1.81.0 (eeb90cda1 2024-09-04)' > "$HOME/rustc.after"
  run run_tool_step update-rust
  [ "$status" -eq 0 ]
  [[ "$output" == *"outcome:updated|1.80.0 → 1.81.0"* ]]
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

@test "sys tool outcomes: a Turkish locale compares pipx inventories and keeps versions" {
  use_zsh_locale tr_TR
  printf '%s\n' 'pip-tools 7.4.0' > "$HOME/pipx.before"
  printf '%s\n' 'pip-tools 7.4.1' > "$HOME/pipx.after"
  printf '#!%s\nprintf "tool 1.2.0-nightly\\n"\n' "$BASH" \
    > "$TEST_MOCK_BIN/nightly-tool"
  chmod -- 700 "$TEST_MOCK_BIN/nightly-tool"

  run run_tool_step update-pipx "$TEST_ZSH_LOCALE"
  [ "$status" -eq 0 ]
  [[ "$output" == *"outcome:updated|1 of 1 application upgraded (pip-tools)"* ]]

  run run_zsh "$TEST_ZSH_LOCALE"'
    source "$ZSH_CUSTOM/functions/sys-menu.zsh" || exit 90
    _sys_update_probe_version 3 nightly-tool || exit 91
    print -r -- "$REPLY"
  '
  [ "$status" -eq 0 ]
  [ "$output" = 1.2.0-nightly ]
}
