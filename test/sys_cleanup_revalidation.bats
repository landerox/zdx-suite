#!/usr/bin/env bats
# shellcheck disable=SC2016,SC2030,SC2031
#
# clean-system revalidation between the confirmed plan and each removal: a
# release target resolved again before every removal, the completeness of the
# running-program listing, project pins of nvm runtimes, the identity of
# static cache directories, and the platform of the thumbnail cache.
# Every fixture lives below the sandbox HOME. Running executables come from a
# stub unless a test exercises the real collector, which then reads an lsof
# mock, so host processes and installations are never observed.

setup() {
  load test_helper
  export REVALIDATION_LOG="$TEST_TEMP_DIR/revalidation.log"
  export REVALIDATION_CONTEXT="$TEST_TEMP_DIR/revalidation-context.zsh"
  export SWITCH_CONTEXT="$TEST_TEMP_DIR/switch-context.zsh"
  export LSOF_COUNT_FILE="$TEST_TEMP_DIR/lsof-count"
  export CLEAN_RUNNING="" CLEAN_OS=linux CLEAN_ENVIRONMENT=native
  export CARGO_HOME="$HOME/.cargo" RUSTUP_HOME="$HOME/.rustup"
  : > "$REVALIDATION_LOG"

  # The System suite on a host without systemd or a package manager, whose
  # kernel is CLEAN_OS and environment CLEAN_ENVIRONMENT. Cleanup tools are
  # hidden unless named in CLEAN_SHOW_TOOLS. Running executables are the
  # colon-separated CLEAN_RUNNING paths, or with CLEAN_REAL_INVENTORY=1 the
  # real collector's answer on a host without /proc. The program starts in
  # the sandbox root, so a cleanup resolves the Git repository of its working
  # directory, never the checkout under test.
  cat > "$REVALIDATION_CONTEXT" <<'ZSH'
builtin cd -q -- "$TEST_TEMP_DIR" || return 95
source "$ZSH_CUSTOM/functions/sys-menu.zsh" || return 98
_SYS_CAPABILITIES=(
  architecture x86_64
  environment "${CLEAN_ENVIRONMENT:-native}"
  os "${CLEAN_OS:-linux}"
  os_updates_backend unavailable
  package_manager unavailable
  ports_backend unavailable
  privilege sudo
  process_backend procps
  service_manager unavailable
  snapd unavailable
  wsl_interop unavailable
)
_SYS_CAPABILITIES_READY=1
_sys_capabilities_refresh() { return 0; }
# The command builtin, except that command -v hides the cleanup tools that
# CLEAN_SHOW_TOOLS does not name. A wrapper of command calls it by name.
_revalidation_command() {
  if [[ "${1:-}" == -v ]]; then
    case ",${CLEAN_SHOW_TOOLS:-}," in
      *",${2:-},"*) ;;
      *)
        case "${2:-}" in
          apt-get|brew|npm|uv|pip|pip3|python3|cargo|rustup|go|snap|pre-commit|aws)
            return 1 ;;
        esac
        ;;
    esac
  fi
  builtin command "$@"
}
command() { _revalidation_command "$@"; }
sudo() {
  "$TEST_MOCK_BIN/sudo" "$@"
}
if [[ "${CLEAN_REAL_INVENTORY:-0}" == 1 ]]; then
  _sys_clean_proc_exe_available() { return 1; }
else
  _sys_clean_running_executables() {
    reply=(${(s.:.)CLEAN_RUNNING})
  }
fi
ZSH

  # Logs every removal below SWITCH_ROOT. The removal of SWITCH_FIRST also
  # points SWITCH_POINTER at SWITCH_TARGET, as an updater does when it
  # finishes while an older release is being removed. Every other call goes
  # to the suite context's _revalidation_command, which must exist.
  cat > "$SWITCH_CONTEXT" <<'ZSH'
(( ${+functions[_revalidation_command]} )) || return 97
command() {
  if [[ "${1:-}" == rm && -n "${SWITCH_ROOT:-}" \
    && "${argv[-1]}" == "$SWITCH_ROOT"/* ]]; then
    print -r -- "rm ${argv[-1]}" >> "$REVALIDATION_LOG"
    builtin command rm "${@:2}" || return 86
    if [[ -n "${SWITCH_FIRST:-}" && "${argv[-1]}" == "$SWITCH_FIRST" ]]; then
      builtin command ln -sfn "$SWITCH_TARGET" "$SWITCH_POINTER" || return 86
    fi
    return 0
  fi
  _revalidation_command "$@"
}
ZSH
}

teardown() {
  cleanup_sandbox
}

# Runs a Zsh program after the suite context that setup wrote.
run_revalidation_zsh() {
  run_zsh "
    source \"\$REVALIDATION_CONTEXT\" || return \$?
    $1
  "
}

# Creates the Claude CLI layout: one file per version, oldest first, and the
# launcher link to the selected version.
# Usage: make_claude_store <selected> <version>...
make_claude_store() {
  local selected="$1" version
  local -i minute=10
  shift
  local store="$HOME/.local/share/claude/versions"
  mkdir -p "$store" "$HOME/.local/bin"
  for version in "$@"; do
    printf '%s\n' "$version" > "$store/$version"
    touch -t "2026101012$minute" "$store/$version"
    (( minute += 1 ))
  done
  ln -sfn "$store/$selected" "$HOME/.local/bin/claude"
}

# Creates one Codex package with release directories, oldest first, and its
# current link to the selected release.
# Usage: make_codex_package <package> <selected> <release>...
make_codex_package() {
  local package="$HOME/.codex/packages/$1" selected="$2" release
  local -i minute=10
  shift 2
  mkdir -p "$package/releases"
  for release in "$@"; do
    mkdir -p "$package/releases/$release/bin"
    printf '#!/bin/sh\n' > "$package/releases/$release/bin/codex"
    touch -t "2026101012$minute" "$package/releases/$release"
    (( minute += 1 ))
  done
  ln -sfn "$package/releases/$selected" "$package/current"
}

# Creates the Cursor Agent layout: one directory per version, oldest first,
# and the cursor-agent launcher link into the selected version.
# Usage: make_cursor_store <selected> <version>...
make_cursor_store() {
  local selected="$1" version
  local -i minute=10
  shift
  local store="$HOME/.local/share/cursor-agent/versions"
  mkdir -p "$store" "$HOME/.local/bin"
  for version in "$@"; do
    mkdir -p "$store/$version"
    printf '#!/bin/sh\n' > "$store/$version/cursor-agent"
    touch -t "2026101012$minute" "$store/$version"
    (( minute += 1 ))
  done
  ln -sfn "$store/$selected/cursor-agent" "$HOME/.local/bin/cursor-agent"
}

# Creates an nvm runtime with node, npm and corepack.
# Usage: make_nvm_runtime <version>
make_nvm_runtime() {
  local runtime="$HOME/.nvm/versions/node/$1"
  mkdir -p "$runtime/bin" "$runtime/lib/node_modules/npm" \
    "$runtime/lib/node_modules/corepack" "$HOME/.nvm/alias"
  printf '#!/bin/sh\n' > "$runtime/bin/node"
  chmod -- 755 "$runtime/bin/node"
}

# Creates an AWS CLI v2 bundled-installer layout with the given versions and
# links aws, as the installer's bin directory does, to the active one.
# Usage: make_awscli <active> <version>...
make_awscli() {
  local v2="$TEST_TEMP_DIR/aws-cli/v2" active="$1" version
  shift
  for version in "$@"; do
    mkdir -p "$v2/$version/dist" "$v2/$version/bin"
    printf '#!/bin/sh\n' > "$v2/$version/dist/aws"
    chmod 755 "$v2/$version/dist/aws"
    ln -sfn ../dist/aws "$v2/$version/bin/aws"
  done
  ln -sfn "$v2/$active" "$v2/current"
  ln -sfn "$v2/current/bin/aws" "$TEST_MOCK_BIN/aws"
}

# Installs an lsof that lists one program and exits 0, except from its
# LSOF_FAIL_FROM-th call on (the first by default), which exits LSOF_STATUS
# after the same listing or, with LSOF_REAL_TERM=1, ends by its own TERM.
make_lsof_mock() {
  cat > "$TEST_MOCK_BIN/lsof" <<'MOCK'
#!/usr/bin/env bash
count=0
[[ -f "$LSOF_COUNT_FILE" ]] && count=$(<"$LSOF_COUNT_FILE")
count=$(( count + 1 ))
printf '%s\n' "$count" > "$LSOF_COUNT_FILE"
if [[ "${LSOF_HELD:-0}" == 1 ]]; then
  # A child keeps the inherited stdout open after the listing.
  sleep 20 2>/dev/null 3>&- &
  printf '%s\n' "$!" > "$HOME/holder.pid"
fi
printf '%s\n' p4242 ftxt n/usr/bin/zsh
(( count >= ${LSOF_FAIL_FROM:-1} )) || exit 0
if [[ "${LSOF_REAL_TERM:-0}" == 1 ]]; then
  kill -s TERM "$$"
  exit 99
fi
exit "${LSOF_STATUS:-0}"
MOCK
  chmod -- 700 "$TEST_MOCK_BIN/lsof"
}

# Creates nvm with the default v20.12.0 and the older v20.11.1, and PIN_PROJECT,
# a checkout three levels below the default checkout root ~/workspaces that
# holds no pin file yet.
make_pin_fixture() {
  PIN_PROJECT="$HOME/workspaces/github/me/app"
  mkdir -p "$PIN_PROJECT"
  make_nvm_runtime v20.11.1
  make_nvm_runtime v20.12.0
  printf '%s\n' v20.12.0 > "$HOME/.nvm/alias/default"
}

# Requires that the plan keeps v20.11.1 because the pin file at <path>, given
# relative to HOME, could not be inspected.
# Usage: assert_uninspected_pin_keeps_runtime <path>
assert_uninspected_pin_keeps_runtime() {
  run run_revalidation_zsh 'ZDX_VERBOSE=1 _sys_clean_plan quick'
  [ "$status" -eq 0 ] || return 1
  [[ "$output" == *"Keeping v20.11.1: ~/$1 could not be inspected for a pin."* ]] \
    || return 1
  [[ "$output" != *"Node.js runtimes|"* ]] || return 1
}

# Creates the four static cache directories with one entry each, and cargo
# and rustup programs for CLEAN_SHOW_TOOLS=cargo,rustup.
make_static_fixture() {
  local tool
  mkdir -p "$HOME/.cache/thumbnails/normal" "$HOME/.cache/tmp" \
    "$CARGO_HOME/registry/cache" "$RUSTUP_HOME/downloads"
  printf 'old\n' > "$HOME/.cache/thumbnails/normal/old.png"
  printf 'old\n' > "$HOME/.cache/tmp/old"
  printf 'old\n' > "$CARGO_HOME/registry/cache/old.crate"
  printf 'old\n' > "$RUSTUP_HOME/downloads/old.partial"
  for tool in cargo rustup; do
    printf '#!/bin/sh\nexit 0\n' > "$TEST_MOCK_BIN/$tool"
    chmod -- 755 "$TEST_MOCK_BIN/$tool"
  done
}

# --- Release targets ---------------------------------------------------------

@test "sys cleanup revalidation: a Claude version selected during an earlier removal is kept" {
  make_claude_store 2.1.303 2.1.290 2.1.293 2.1.300 2.1.303
  local store="$HOME/.local/share/claude/versions"
  export SWITCH_ROOT="$store" SWITCH_FIRST="$store/2.1.290" \
    SWITCH_POINTER="$HOME/.local/bin/claude" SWITCH_TARGET="$store/2.1.293"

  run run_revalidation_zsh '
    source "$SWITCH_CONTEXT" || return 90
    clean-system --quick --yes
  '

  [ "$status" -eq 1 ]
  [ ! -e "$store/2.1.290" ]
  [ -f "$store/2.1.293" ]
  [ "$(cat "$REVALIDATION_LOG")" = "rm $store/2.1.290" ]
  [[ "$output" == *"2.1.293 is no longer superseded; it was kept."* ]]
  [[ "$output" == *"Some planned Claude CLI versions could not be removed."* ]]
}

@test "sys cleanup revalidation: a Codex release selected during an earlier removal is kept" {
  make_codex_package cli 0.50.0 0.47.0 0.48.0 0.49.0 0.50.0
  local root="$HOME/.codex/packages"
  export SWITCH_ROOT="$root" SWITCH_FIRST="$root/cli/releases/0.47.0" \
    SWITCH_POINTER="$root/cli/current" SWITCH_TARGET="$root/cli/releases/0.48.0"

  run run_revalidation_zsh '
    source "$SWITCH_CONTEXT" || return 90
    _sys_clean_step_codex_releases \
      "$SWITCH_ROOT|cli/releases/0.47.0 cli/releases/0.48.0"
  '

  [ "$status" -eq 1 ]
  [ ! -e "$root/cli/releases/0.47.0" ]
  [ -d "$root/cli/releases/0.48.0" ]
  [ "$(cat "$REVALIDATION_LOG")" = "rm $root/cli/releases/0.47.0" ]
  [[ "$output" == *"cli/releases/0.48.0 is no longer superseded; it was kept."* ]]
}

@test "sys cleanup revalidation: a Cursor Agent version selected during an earlier removal is kept" {
  make_cursor_store 1.0.3 1.0.0 1.0.1 1.0.2 1.0.3
  local store="$HOME/.local/share/cursor-agent/versions"
  export SWITCH_ROOT="$store" SWITCH_FIRST="$store/1.0.0" \
    SWITCH_POINTER="$HOME/.local/bin/cursor-agent" \
    SWITCH_TARGET="$store/1.0.1/cursor-agent"

  run run_revalidation_zsh '
    source "$SWITCH_CONTEXT" || return 90
    _sys_clean_step_cursor_versions "$SWITCH_ROOT|1.0.0 1.0.1"
  '

  [ "$status" -eq 1 ]
  [ ! -e "$store/1.0.0" ]
  [ -d "$store/1.0.1" ]
  [ "$(cat "$REVALIDATION_LOG")" = "rm $store/1.0.0" ]
  [[ "$output" == *"1.0.1 is no longer superseded; it was kept."* ]]
}

@test "sys cleanup revalidation: a version selected while running programs are listed is kept" {
  make_codex_package cli 0.50.0 0.47.0 0.48.0 0.49.0 0.50.0
  make_codex_package app 1.3.0 1.0.0 1.1.0 1.2.0 1.3.0
  make_claude_store 2.1.303 2.1.290 2.1.293 2.1.300 2.1.303
  make_nvm_runtime v22.0.0
  make_nvm_runtime v22.1.0
  printf '%s\n' v22.1.0 > "$HOME/.nvm/alias/default"
  local codex="$HOME/.codex/packages" claude="$HOME/.local/share/claude/versions"
  export SWITCH_ROOT="$HOME" SWITCH_FIRST=""

  run run_revalidation_zsh '
    source "$SWITCH_CONTEXT" || return 90
    # Each listing takes long enough for another program to select a version.
    _sys_clean_running_executables() {
      reply=()
      "$SELECT_DURING_LISTING"
    }
    select_codex() {
      builtin command ln -sfn "$HOME/.codex/packages/app/releases/1.0.0" \
        "$HOME/.codex/packages/app/current"
    }
    lock_claude() {
      builtin command mkdir -p -- "$HOME/.local/state/claude/locks" \
        && print -r -- "{\"pid\": $$}" \
          > "$HOME/.local/state/claude/locks/2.1.290.lock"
    }
    select_nvm() { print -r -- v22.0.0 > "$HOME/.nvm/alias/work" }
    local -a statuses=()
    SELECT_DURING_LISTING=select_codex
    _sys_clean_step_codex_releases \
      "$HOME/.codex/packages|app/releases/1.0.0 cli/releases/0.47.0"
    statuses+=($?)
    SELECT_DURING_LISTING=lock_claude
    _sys_clean_step_claude_versions "$HOME/.local/share/claude/versions|2.1.290"
    statuses+=($?)
    SELECT_DURING_LISTING=select_nvm
    _sys_clean_step_nvm_runtimes "$HOME/.nvm/versions/node|v22.0.0"
    statuses+=($?)
    print -r -- "statuses=$statuses"
  '

  [ "$status" -eq 0 ]
  [[ "$output" == *"statuses=1 1 1"* ]]
  [ -d "$codex/app/releases/1.0.0" ]
  [ -f "$claude/2.1.290" ]
  [ -d "$HOME/.nvm/versions/node/v22.0.0" ]
  # Only the release that nothing selected was removed.
  [ "$(cat "$REVALIDATION_LOG")" = "rm $codex/cli/releases/0.47.0" ]
  [[ "$output" == *"app/releases/1.0.0 is no longer superseded; it was kept."* ]]
  [[ "$output" == *"2.1.290 is no longer superseded; it was kept."* ]]
  [[ "$output" == *"Node.js v22.0.0 is no longer superseded; it was kept."* ]]
}

@test "sys cleanup revalidation: an AWS CLI version selected while running programs are listed is kept" {
  make_awscli 2.32.0 2.30.0 2.31.0 2.32.0
  export AWS_V2="$TEST_TEMP_DIR/aws-cli/v2" CLEAN_SHOW_TOOLS=aws

  run run_revalidation_zsh '
    _sys_clean_trusted_directory_chain() { return 0; }
    _sys_clean_running_executables() {
      reply=()
      builtin command ln -sfn "$AWS_V2/2.30.0" "$AWS_V2/current"
    }
    _sys_clean_step_awscli_bundles "$AWS_V2|2.30.0 2.31.0"
  '

  [ "$status" -eq 1 ]
  [ -d "$AWS_V2/2.30.0" ]
  [ -d "$AWS_V2/2.31.0" ]
  [[ "$output" == *"The AWS CLI selection changed during revalidation; no bundle was removed."* ]]
}

@test "sys cleanup revalidation: every release removal follows its own resolution of the target" {
  make_claude_store 2.1.303 2.1.290 2.1.293 2.1.300 2.1.303
  local store="$HOME/.local/share/claude/versions"
  export SWITCH_ROOT="$store" SWITCH_FIRST=""

  run run_revalidation_zsh '
    source "$SWITCH_CONTEXT" || return 90
    functions[_revalidation_release_targets]="${functions[_sys_clean_release_targets]}"
    _sys_clean_release_targets() {
      print -r -- resolve >> "$REVALIDATION_LOG"
      _revalidation_release_targets "$@"
    }
    _sys_clean_step_claude_versions "$SWITCH_ROOT|2.1.290 2.1.293"
  '

  [ "$status" -eq 0 ]
  [ ! -e "$store/2.1.290" ]
  [ ! -e "$store/2.1.293" ]
  [ -f "$store/2.1.300" ]
  [ "$(cat "$REVALIDATION_LOG")" = \
    $'resolve\n'"rm $store/2.1.290"$'\nresolve\n'"rm $store/2.1.293" ]
  [[ "$output" == *"Claude CLI versions: removed 2 superseded versions."* ]]
}

@test "sys cleanup revalidation: a release target that cannot be resolved again stops the step" {
  local outcome
  export SWITCH_ROOT="$HOME/releases" SWITCH_FIRST=""
  for outcome in 1 moved 130 143; do
    rm -rf "$HOME/releases"
    mkdir -p "$HOME/releases/2.0.0" "$HOME/releases/2.0.1" "$HOME/releases/2.0.2"
    : > "$REVALIDATION_LOG"
    export REVALIDATION_OUTCOME="$outcome"

    run run_revalidation_zsh '
      source "$SWITCH_CONTEXT" || return 90
      integer resolutions=0
      _sys_clean_release_targets() {
        REPLY="$HOME/releases"
        reply=("$HOME/releases/2.0.0" "$HOME/releases/2.0.1" "$HOME/releases/2.0.2")
        (( ++resolutions == 1 )) && return 0
        case "$REVALIDATION_OUTCOME" in
          moved) REPLY="$HOME/elsewhere" ;;
          *)
            reply=()
            return "$REVALIDATION_OUTCOME"
            ;;
        esac
      }
      _sys_clean_step_releases "Claude CLI versions" \
        "$HOME/releases|2.0.0 2.0.1 2.0.2"
    '

    case "$outcome" in
      1)
        [ "$status" -eq 1 ]
        [[ "$output" == *"The confirmed Claude CLI versions directory is no longer available."* ]]
        ;;
      moved)
        [ "$status" -eq 1 ]
        [[ "$output" == *"Claude CLI versions path changed after confirmation."* ]]
        ;;
      *)
        [ "$status" -eq "$outcome" ]
        [[ "$output" == *"Claude CLI versions revalidation interrupted (status $outcome)."* ]]
        ;;
    esac
    [ "$(cat "$REVALIDATION_LOG")" = "rm $HOME/releases/2.0.0" ]
    [ -d "$HOME/releases/2.0.1" ]
    [ -d "$HOME/releases/2.0.2" ]
    [[ "$output" == *"Removed before stopping:"*2.0.0* ]]
    [[ "$output" == *"Not run:"*"2.0.1, 2.0.2"* ]]
  done
}

@test "sys cleanup revalidation: a planned version hidden by a closed directory fails its step" {
  [ "$(id -u)" -ne 0 ] || skip "root reads every directory"
  make_codex_package cli 0.50.0 0.47.0 0.48.0 0.49.0 0.50.0
  make_nvm_runtime v22.0.0
  make_nvm_runtime v22.1.0
  printf '%s\n' v22.1.0 > "$HOME/.nvm/alias/default"
  local closed step
  for step in \
    "$HOME/.codex/packages/cli|_sys_clean_step_codex_releases|$HOME/.codex/packages|cli/releases/0.47.0" \
    "$HOME/.nvm|_sys_clean_step_nvm_runtimes|$HOME/.nvm/versions/node|v22.0.0"; do
    closed="${step%%|*}"
    export HIDDEN_STEP="${step#*|}"
    chmod -- 600 "$closed"
    run run_revalidation_zsh '"${HIDDEN_STEP%%|*}" "${HIDDEN_STEP#*|}"'
    chmod -- 700 "$closed"
    [ "$status" -eq 1 ]
    [[ "$output" != *"remain to remove"* ]]
  done
  [ -d "$HOME/.codex/packages/cli/releases/0.47.0" ]
  [ -d "$HOME/.nvm/versions/node/v22.0.0" ]

  # A version that is really gone is no failure.
  rm -r "$HOME/.nvm/versions/node/v22.0.0"
  run -0 run_revalidation_zsh '"${HIDDEN_STEP%%|*}" "${HIDDEN_STEP#*|}"'
  [[ "$output" == *"No planned Node.js runtimes remain to remove."* ]]
}

# --- Running-program listing -------------------------------------------------

@test "sys cleanup revalidation: an interrupted process listing is an interruption, not an answer" {
  make_lsof_mock
  export CLEAN_REAL_INVENTORY=1
  local interrupt
  for interrupt in 130 143; do
    export LSOF_STATUS="$interrupt"
    run run_revalidation_zsh '
      local -a reply=()
      local -i listing_rc=0
      _sys_clean_running_executables || listing_rc=$?
      print -r -- "status=$listing_rc programs=${#reply}"
    '
    [ "$status" -eq 0 ]
    [ "$output" = "status=$interrupt programs=0" ]
  done

  # A listing that its own TERM signal ends is reported the same way.
  export LSOF_STATUS=0 LSOF_REAL_TERM=1
  run run_revalidation_zsh '
    local -a reply=()
    local -i listing_rc=0
    _sys_clean_running_executables || listing_rc=$?
    print -r -- "status=$listing_rc programs=${#reply}"
  '
  [ "$status" -eq 0 ]
  [ "$output" = "status=143 programs=0" ]
}

@test "sys cleanup revalidation: a process listing that ends with an error is not complete" {
  make_lsof_mock
  export CLEAN_REAL_INVENTORY=1
  local failure
  for failure in 1 2 124 137; do
    export LSOF_STATUS="$failure"
    run run_revalidation_zsh '
      local -a reply=()
      local -i listing_rc=0
      _sys_clean_running_executables || listing_rc=$?
      print -r -- "status=$listing_rc"
    '
    [ "$status" -eq 0 ]
    [ "$output" = "status=1" ]
  done

  export LSOF_STATUS=0
  run run_revalidation_zsh '
    local -a reply=()
    _sys_clean_running_executables || return 12
    print -rl -- "${reply[@]}"
  '
  [ "$status" -eq 0 ]
  [ "$output" = /usr/bin/zsh ]

  export LSOF_HELD=1
  run run_revalidation_zsh '
    functions[_revalidation_read_bounded]="${functions[_sys_read_bounded]}"
    _sys_read_bounded() { _revalidation_read_bounded 1 "$2"; }
    local -a reply=()
    local -i listing_rc=0
    _sys_clean_running_executables || listing_rc=$?
    # The child still runs, so the listing did not wait for it.
    builtin kill -KILL "$(<"$HOME/holder.pid")" || exit 31
    print -r -- "status=$listing_rc programs=${#reply}"
  '
  [ "$status" -eq 0 ]
  [ "$output" = "status=1 programs=0" ]
}

@test "sys cleanup revalidation: an interrupted process listing stops release planning and the cleanup" {
  make_lsof_mock
  export CLEAN_REAL_INVENTORY=1 LSOF_STATUS=143
  make_claude_store 2.1.303 2.1.290 2.1.293 2.1.300 2.1.303
  mkdir -p "$HOME/.cache/tmp"
  printf 'kept\n' > "$HOME/.cache/tmp/kept"

  run run_revalidation_zsh '_sys_clean_plan quick'

  [ "$status" -eq 143 ]
  [[ "$output" != *"Claude CLI versions|"* ]]

  run run_revalidation_zsh 'clean-system --quick --yes'

  [ "$status" -eq 143 ]
  [ -f "$HOME/.local/share/claude/versions/2.1.290" ]
  [ -f "$HOME/.local/share/claude/versions/2.1.293" ]
  [ -f "$HOME/.cache/tmp/kept" ]
}

@test "sys cleanup revalidation: an interrupted process listing stops AWS CLI and nvm planning" {
  make_lsof_mock
  export CLEAN_REAL_INVENTORY=1 LSOF_STATUS=130 CLEAN_SHOW_TOOLS=aws
  make_awscli 2.32.0 2.30.0 2.31.0 2.32.0

  run run_revalidation_zsh '
    _sys_clean_trusted_directory_chain() { return 0; }
    _sys_clean_plan quick
  '

  [ "$status" -eq 130 ]
  [[ "$output" != *"AWS CLI bundles|"* ]]

  rm -rf "$TEST_TEMP_DIR/aws-cli" "$TEST_MOCK_BIN/aws"
  unset CLEAN_SHOW_TOOLS
  export LSOF_STATUS=143
  make_nvm_runtime v22.0.0
  make_nvm_runtime v22.1.0
  printf '%s\n' v22.1.0 > "$HOME/.nvm/alias/default"

  run run_revalidation_zsh '_sys_clean_plan quick'

  [ "$status" -eq 143 ]
  [[ "$output" != *"Node.js runtimes|"* ]]
}

@test "sys cleanup revalidation: an incomplete process listing keeps every superseded version" {
  make_lsof_mock
  export CLEAN_REAL_INVENTORY=1 LSOF_STATUS=1 CLEAN_SHOW_TOOLS=aws
  make_claude_store 2.1.303 2.1.290 2.1.293 2.1.300 2.1.303
  make_awscli 2.32.0 2.30.0 2.31.0 2.32.0
  make_nvm_runtime v22.0.0
  make_nvm_runtime v22.1.0
  printf '%s\n' v22.1.0 > "$HOME/.nvm/alias/default"

  run run_revalidation_zsh '
    _sys_clean_trusted_directory_chain() { return 0; }
    _sys_clean_plan quick
  '

  [ "$status" -eq 0 ]
  [[ "$output" != *"Claude CLI versions|"* ]]
  [[ "$output" != *"AWS CLI bundles|"* ]]
  [[ "$output" != *"Node.js runtimes|"* ]]
  [[ "$output" == *"Skipping ~/.local/share/claude/versions: running programs cannot be inspected on this host."* ]]
  [[ "$output" == *"Skipping AWS CLI bundles: running programs cannot be inspected on this host."* ]]
  [[ "$output" == *"Skipping Node.js runtimes: running programs cannot be inspected on this host."* ]]
}

@test "sys cleanup revalidation: a listing interrupted between removals stops the release step and the plan" {
  make_lsof_mock
  # The plan and the first removal each get a complete listing.
  export CLEAN_REAL_INVENTORY=1 LSOF_STATUS=143 LSOF_FAIL_FROM=3
  make_claude_store 2.1.303 2.1.290 2.1.293 2.1.300 2.1.303
  local store="$HOME/.local/share/claude/versions"
  mkdir -p "$HOME/.cache/tmp"
  printf 'kept\n' > "$HOME/.cache/tmp/kept"

  run run_revalidation_zsh 'clean-system --quick --yes'

  [ "$status" -eq 143 ]
  [ ! -e "$store/2.1.290" ]
  [ -f "$store/2.1.293" ]
  [ -f "$HOME/.cache/tmp/kept" ]
  [ "$(cat "$LSOF_COUNT_FILE")" -eq 3 ]
  [[ "$output" == *"Claude CLI versions revalidation interrupted (status 143)."* ]]
  [[ "$output" == *"Removed before stopping:"*2.1.290* ]]
  [[ "$output" == *"Not run:"*2.1.293* ]]
  [[ "$output" == *"System cleanup interrupted (status 143): Claude CLI versions"* ]]
}

@test "sys cleanup revalidation: an interrupted listing keeps every planned AWS CLI bundle" {
  make_lsof_mock
  export CLEAN_REAL_INVENTORY=1 CLEAN_SHOW_TOOLS=aws
  make_awscli 2.32.0 2.30.0 2.31.0 2.32.0
  export AWS_V2="$TEST_TEMP_DIR/aws-cli/v2"
  local interrupt
  for interrupt in 130 143; do
    export LSOF_STATUS="$interrupt"

    run run_revalidation_zsh '
      _sys_clean_trusted_directory_chain() { return 0; }
      _sys_clean_step_awscli_bundles "$AWS_V2|2.30.0 2.31.0"
    '

    [ "$status" -eq "$interrupt" ]
    [ -d "$AWS_V2/2.30.0" ]
    [ -d "$AWS_V2/2.31.0" ]
    [[ "$output" == *"AWS CLI bundle revalidation interrupted (status $interrupt); no bundle was removed."* ]]
  done
}

@test "sys cleanup revalidation: a listing that fails or is interrupted keeps every planned nvm runtime" {
  make_lsof_mock
  export CLEAN_REAL_INVENTORY=1
  make_nvm_runtime v22.0.0
  make_nvm_runtime v22.0.5
  make_nvm_runtime v22.1.0
  printf '%s\n' v22.1.0 > "$HOME/.nvm/alias/default"
  local root="$HOME/.nvm/versions/node" listing outcome
  # Each removal lists the programs before and after its other checks.
  for listing in 1 2; do
    for outcome in 1 130 143; do
      rm -f "$LSOF_COUNT_FILE"
      export LSOF_FAIL_FROM="$listing" LSOF_STATUS="$outcome"

      run run_revalidation_zsh '
        _sys_clean_step_nvm_runtimes "$HOME/.nvm/versions/node|v22.0.0 v22.0.5"
      '

      [ "$status" -eq "$outcome" ]
      [ "$(cat "$LSOF_COUNT_FILE")" -eq "$listing" ]
      [ -d "$root/v22.0.0" ]
      [ -d "$root/v22.0.5" ]
      if [ "$outcome" -eq 1 ]; then
        [[ "$output" == *"The confirmed nvm runtime protection could not be revalidated."* ]]
      else
        [[ "$output" == *"Node.js runtime revalidation interrupted (status $outcome)."* ]]
      fi
      [[ "$output" == *"Not run:"*"v22.0.0, v22.0.5"* ]]
    done
  done
}

@test "sys cleanup revalidation: an nvm runtime that starts to run while its pins are read is kept" {
  make_nvm_runtime v22.0.0
  make_nvm_runtime v22.0.5
  make_nvm_runtime v22.1.0
  printf '%s\n' v22.1.0 > "$HOME/.nvm/alias/default"
  local root="$HOME/.nvm/versions/node"
  export SWITCH_ROOT="$root" SWITCH_FIRST=""

  run run_revalidation_zsh '
    source "$SWITCH_CONTEXT" || return 90
    local -a started=()
    _sys_clean_running_executables() { reply=("${started[@]}"); }
    functions[_revalidation_pinned]="${functions[_sys_nvm_pinned_by_project]}"
    # Reading every project takes long enough for a program to start.
    _sys_nvm_pinned_by_project() {
      started=(/usr/bin/zsh "$SWITCH_ROOT/v22.0.0/bin/node")
      _revalidation_pinned "$@"
    }
    _sys_clean_step_nvm_runtimes "$SWITCH_ROOT|v22.0.0 v22.0.5"
  '

  [ "$status" -eq 1 ]
  [ -d "$root/v22.0.0" ]
  # Only the runtime that no program uses was removed.
  [ "$(cat "$REVALIDATION_LOG")" = "rm $root/v22.0.5" ]
  [[ "$output" == *"Node.js v22.0.0 is no longer superseded; it was kept."* ]]
  [[ "$output" == *"Removed: v22.0.5"* ]]
}

@test "sys cleanup revalidation: an nvm runtime that an alias selects during the last listing is kept" {
  make_nvm_runtime v22.0.0
  make_nvm_runtime v22.1.0
  local root="$HOME/.nvm/versions/node"
  export SWITCH_ROOT="$root" SWITCH_ALIAS SWITCH_LISTING
  for SWITCH_ALIAS in default lts/new; do
    for SWITCH_LISTING in 1 2; do
      rm -rf "$HOME/.nvm/alias/lts"
      mkdir -p "$HOME/.nvm/alias/lts"
      printf '%s\n' v22.1.0 > "$HOME/.nvm/alias/default"
      run run_revalidation_zsh '
        local -i listings=0
        _sys_clean_running_executables() {
          (( ++listings != SWITCH_LISTING )) \
            || print -r -- v22.0.0 > "$HOME/.nvm/alias/$SWITCH_ALIAS"
          reply=(/usr/bin/zsh)
        }
        _sys_clean_step_nvm_runtimes "$SWITCH_ROOT|v22.0.0"
      '
      [ "$status" -eq 1 ]
      [ -x "$root/v22.0.0/bin/node" ]
      [[ "$output" == *"Node.js v22.0.0 is no longer superseded; it was kept."* ]]
    done
  done
}

@test "sys cleanup revalidation: an nvm alias that hides or comes back during the last listing keeps its runtime" {
  make_nvm_runtime v22.0.0
  make_nvm_runtime v22.1.0
  local root="$HOME/.nvm/versions/node" change expected
  export SWITCH_ROOT="$root" SWITCH_CHANGE
  mkdir -p "$HOME/.nvm/alias/lts"
  while IFS='|' read -r change expected; do
    SWITCH_CHANGE="$change"
    # Root lists every directory.
    [[ "$change" != hides || "$(id -u)" -ne 0 ]] || continue
    printf '%s\n' v22.1.0 > "$HOME/.nvm/alias/default"
    run run_revalidation_zsh '
      local -i listings=0
      [[ "$SWITCH_CHANGE" != returns ]] \
        || print -r -- v22.0.0 > "$HOME/.nvm/alias/default"
      _sys_clean_running_executables() {
        (( ++listings ))
        case "$SWITCH_CHANGE:$listings" in
          hides:2)
            print -r -- v22.0.0 > "$HOME/.nvm/alias/lts/new"
            command chmod -- 311 "$HOME/.nvm/alias/lts"
            ;;
          returns:1) print -r -- v22.1.0 > "$HOME/.nvm/alias/default" ;;
          returns:2) print -r -- v22.0.0 > "$HOME/.nvm/alias/default" ;;
        esac
        reply=(/usr/bin/zsh)
      }
      _sys_clean_step_nvm_runtimes "$SWITCH_ROOT|v22.0.0"
    '
    chmod -- 755 "$HOME/.nvm/alias/lts"
    rm -f "$HOME/.nvm/alias/lts/new"
    [ "$status" -eq 1 ]
    [ -x "$root/v22.0.0/bin/node" ]
    [[ "$output" == *"$expected"* ]] || { printf '%s: %s\n' "$change" "$output"; false; }
  done <<'CASES'
hides|The confirmed nvm runtime protection could not be revalidated.
returns|Node.js v22.0.0 is no longer superseded; it was kept.
CASES
}

# --- Project pins of nvm runtimes --------------------------------------------

@test "sys cleanup revalidation: a package.json node entry that spans lines pins its runtime" {
  make_pin_fixture
  local root="$HOME/.nvm/versions/node" layout
  local -a layouts=(
    $'{\n  "engines": {\n    "node":\n      "20.11.1"\n  }\n}'
    $'{\n  "engines": {\n    "node"\n      : ">=20.11.1 <20.12.0"\n  }\n}'
    $'{\r\n  "engines": {\r\n    "node":\r\n      "20.11.1"\r\n  }\r\n}'
    $'{\n  "volta": {\n    "node":\n\n      "20.11.1",\n    "npm": "10.2.4"\n  }\n}'
    $'{\n  "devEngines": {\n    "runtime": {\n      "name": "node",\n      "version": "20.11.1"\n    }\n  }\n}'
    $'{\n  "devEngines": {\n    "runtime": {\n      "version": "20.11.1",\n      "name": "node"\n    }\n  }\n}'
  )
  for layout in "${layouts[@]}"; do
    printf '%s\n' "$layout" > "$PIN_PROJECT/package.json"

    run run_revalidation_zsh 'ZDX_VERBOSE=1 _sys_clean_plan quick'

    [ "$status" -eq 0 ]
    [[ "$output" == *"Keeping v20.11.1: pinned by ~/workspaces/github/me/app/package.json."* ]]
    [[ "$output" != *"Node.js runtimes|"* ]]
  done

  # Execution reads the same pin before it removes a planned runtime.
  printf '%s\n' "${layouts[0]}" > "$PIN_PROJECT/package.json"

  run run_revalidation_zsh '
    _sys_clean_step_nvm_runtimes "$HOME/.nvm/versions/node|v20.11.1"
  '

  [ "$status" -eq 1 ]
  [ -d "$root/v20.11.1" ]
  [[ "$output" == *"Node.js v20.11.1 is no longer superseded; it was kept."* ]]
}

@test "sys cleanup revalidation: a node entry that the default satisfies pins nothing" {
  make_pin_fixture
  local layout
  local -a layouts=(
    $'{\n  "engines": {\n    "node":\n      ">=20"\n  }\n}'
    $'{\n  "version": "20.11.1",\n  "jest": {\n    "testEnvironment": "node"\n  },\n  "dependencies": {\n    "left-pad": "20.11.1"\n  }\n}'
    $'{\n  "devDependencies": {\n    "@types/node": "20.11.1"\n  }\n}'
  )
  for layout in "${layouts[@]}"; do
    printf '%s\n' "$layout" > "$PIN_PROJECT/package.json"

    run run_revalidation_zsh '_sys_clean_plan quick'

    [ "$status" -eq 0 ]
    [ "$output" = "Node.js runtimes|$HOME/.nvm/versions/node|v20.11.1" ]
  done
}

@test "sys cleanup revalidation: a pin file that cannot be inspected keeps every older runtime" {
  make_pin_fixture
  local shown=workspaces/github/me/app/package.json

  # At the size bound.
  make_sized_file "$PIN_PROJECT/package.json" 1048576
  assert_uninspected_pin_keeps_runtime "$shown"

  # A link that leads to no file.
  rm "$PIN_PROJECT/package.json"
  ln -s "$PIN_PROJECT/absent.json" "$PIN_PROJECT/package.json"
  assert_uninspected_pin_keeps_runtime "$shown"

  # JSON may spell a letter of the key as an escape: here the "o" of "node".
  rm "$PIN_PROJECT/package.json"
  local backslash
  backslash=$(printf '\134')
  printf '%s\n' '{' \
    "  \"engines\": { \"n${backslash}u006Fde\": \"20.11.1\" }" '}' \
    > "$PIN_PROJECT/package.json"
  [[ "$(cat "$PIN_PROJECT/package.json")" != *'"node"'* ]]
  assert_uninspected_pin_keeps_runtime "$shown"

  # Or a digit or the dot of the version: here 20.11.1 again.
  printf '%s\n' '{' \
    "  \"engines\": { \"node\": \"${backslash}u0032${backslash}u0030.11.1\" }" '}' \
    > "$PIN_PROJECT/package.json"
  assert_uninspected_pin_keeps_runtime "$shown"
  printf '%s\n' '{' \
    "  \"engines\": { \"node\": \"20${backslash}u002E11${backslash}u002E1\" }" '}' \
    > "$PIN_PROJECT/package.json"
  assert_uninspected_pin_keeps_runtime "$shown"

  # Not text: the same entry in UTF-16.
  command perl -e 'print join("\0", split(//, $ARGV[0])), "\0"' \
    '{"engines":{"node":"20.11.1"}}' > "$PIN_PROJECT/package.json"
  assert_uninspected_pin_keeps_runtime "$shown"

  # An entry too long to scan.
  {
    printf '{\n  "keywords": ["node", "'
    command perl -e 'print "k" x 9000'
    printf '"]\n}\n'
  } > "$PIN_PROJECT/package.json"
  assert_uninspected_pin_keeps_runtime "$shown"

  # The other pin files follow the same rule.
  rm "$PIN_PROJECT/package.json"
  ln -s "$PIN_PROJECT/absent" "$PIN_PROJECT/.nvmrc"
  assert_uninspected_pin_keeps_runtime workspaces/github/me/app/.nvmrc

  # A pin that another project states is still the reported reason.
  mkdir -p "$HOME/workspaces/github/me/api"
  printf '%s\n' 20.11.1 > "$HOME/workspaces/github/me/api/.node-version"
  run run_revalidation_zsh 'ZDX_VERBOSE=1 _sys_clean_plan quick'
  [ "$status" -eq 0 ]
  [[ "$output" == *"Keeping v20.11.1: pinned by ~/workspaces/github/me/api/.node-version."* ]]
  [[ "$output" != *"Node.js runtimes|"* ]]
}

@test "sys cleanup revalidation: an unreadable pin file keeps every older runtime" {
  [ "$(id -u)" -ne 0 ] || skip "root reads every file"
  make_pin_fixture
  printf '%s\n' '{' '  "engines": { "node": "20.11.1" }' '}' \
    > "$PIN_PROJECT/package.json"
  chmod -- 000 "$PIN_PROJECT/package.json"

  assert_uninspected_pin_keeps_runtime workspaces/github/me/app/package.json

  run run_revalidation_zsh '
    _sys_clean_step_nvm_runtimes "$HOME/.nvm/versions/node|v20.11.1"
  '

  [ "$status" -eq 1 ]
  [ -d "$HOME/.nvm/versions/node/v20.11.1" ]
  [[ "$output" == *"Node.js v20.11.1 is no longer superseded; it was kept."* ]]
}

@test "sys cleanup revalidation: a repository whose name starts with a dot pins its runtime" {
  make_pin_fixture
  mkdir -p "$HOME/workspaces/github/me/.github"
  printf '%s\n' 20.11.1 > "$HOME/workspaces/github/me/.github/.nvmrc"

  run run_revalidation_zsh 'ZDX_VERBOSE=1 _sys_clean_plan quick'

  [ "$status" -eq 0 ]
  [[ "$output" == *"Keeping v20.11.1: pinned by ~/workspaces/github/me/.github/.nvmrc."* ]]
  [[ "$output" != *"Node.js runtimes|"* ]]
}

@test "sys cleanup revalidation: a project directory that cannot be inspected keeps every older runtime" {
  [ "$(id -u)" -ne 0 ] || skip "root reads every directory"
  make_pin_fixture
  printf '%s\n' 20.11.1 > "$PIN_PROJECT/.nvmrc"
  local directory result
  # Without search permission a checkout hides its pins, and without read
  # permission each directory above it hides its checkouts.
  local -a closed=(
    "600 workspaces/github/me/app"
    "300 workspaces/github/me"
    "300 workspaces/github"
    "300 workspaces"
  )
  for directory in "${closed[@]}"; do
    chmod -- "${directory%% *}" "$HOME/${directory#* }"
    result=0
    assert_uninspected_pin_keeps_runtime "${directory#* }" || result=$?
    chmod -- 755 "$HOME/${directory#* }"
    [ "$result" -eq 0 ]
  done

  # A checkout link that leads nowhere, as with an unmounted volume.
  rm "$PIN_PROJECT/.nvmrc"
  ln -s "$HOME/unmounted/api" "$HOME/workspaces/github/me/api"
  assert_uninspected_pin_keeps_runtime workspaces/github/me/api

  # A pin that another project states is still the reported reason.
  printf '%s\n' 20.11.1 > "$PIN_PROJECT/.nvmrc"
  run run_revalidation_zsh 'ZDX_VERBOSE=1 _sys_clean_plan quick'
  [ "$status" -eq 0 ]
  [[ "$output" == *"Keeping v20.11.1: pinned by ~/workspaces/github/me/app/.nvmrc."* ]]
}

@test "sys cleanup revalidation: a checkout root that cannot be reached keeps every older runtime" {
  [ "$(id -u)" -ne 0 ] || skip "root reads every directory"
  make_pin_fixture
  local shown result
  mkdir -p "$HOME/closed/area/projects/github/me/app"
  printf '%s\n' 20.11.1 > "$HOME/closed/area/projects/github/me/app/.nvmrc"
  ln -s "$HOME/closed/area/projects" "$HOME/linked"
  ln -s "$HOME/unmounted/projects" "$HOME/dangling"
  for shown in closed/area/projects linked dangling; do
    export WS_BASE_DIR="$HOME/$shown"
    chmod -- 600 "$HOME/closed"
    result=0
    assert_uninspected_pin_keeps_runtime "$shown" || result=$?
    run run_revalidation_zsh '
      _sys_clean_step_nvm_runtimes "$HOME/.nvm/versions/node|v20.11.1"
    '
    chmod -- 700 "$HOME/closed"
    [ "$result" -eq 0 ]
    [ "$status" -eq 1 ]
    [ -d "$HOME/.nvm/versions/node/v20.11.1" ]
  done

  # A root that is known not to be a directory pins nothing.
  : > "$HOME/file"
  for shown in "$HOME/closed/absent/projects" "$HOME/file" "$HOME/file/projects" \
    relative/projects; do
    export WS_BASE_DIR="$shown"
    run -0 run_revalidation_zsh '_sys_clean_plan quick'
    [ "$output" = "Node.js runtimes|$HOME/.nvm/versions/node|v20.11.1" ]
  done
}

@test "sys cleanup revalidation: a closed directory of another user holds no project" {
  [ "$(id -u)" -ne 0 ] || skip "root reads every directory"
  local closed
  for closed in /root /var/root ""; do
    [[ -d "$closed" && ! -O "$closed" && ! -r "$closed" ]] && break
  done
  [ -n "$closed" ] || skip "no closed directory of another user"
  make_pin_fixture
  ln -s "$closed" "$HOME/workspaces/lost+found"

  run run_revalidation_zsh '_sys_clean_plan quick'

  [ "$status" -eq 0 ]
  [ "$output" = "Node.js runtimes|$HOME/.nvm/versions/node|v20.11.1" ]
}

@test "sys cleanup revalidation: a linked pin file is read through its link" {
  make_pin_fixture
  mkdir -p "$HOME/workspaces/shared"
  printf '%s\n' '{' '  "engines": { "node": "20.11.1" }' '}' \
    > "$HOME/workspaces/shared/package.json"
  ln -s "$HOME/workspaces/shared/package.json" "$PIN_PROJECT/package.json"

  run run_revalidation_zsh 'ZDX_VERBOSE=1 _sys_clean_plan quick'

  [ "$status" -eq 0 ]
  [[ "$output" == *"Keeping v20.11.1: pinned by ~/workspaces/github/me/app/package.json."* ]]
  [[ "$output" != *"Node.js runtimes|"* ]]
}

# --- Static cache directories ------------------------------------------------

@test "sys cleanup revalidation: a static directory plan record carries the directory identity" {
  make_static_fixture
  export CLEAN_SHOW_TOOLS=cargo,rustup

  run run_revalidation_zsh '_sys_clean_plan deep'

  [ "$status" -eq 0 ]
  local record
  local -a expected=(
    "Cargo registry cache|$CARGO_HOME/registry/cache"
    "Thumbnail cache|$HOME/.cache/thumbnails"
    "Temporary files|$HOME/.cache/tmp"
    "Rust downloads|$RUSTUP_HOME/downloads"
  )
  for record in "${expected[@]}"; do
    [[ $'\n'"$output"$'\n' == \
      *$'\n'"$record|$(file_identity "${record#*|}")"$'\n'* ]]
  done
}

@test "sys cleanup revalidation: a static directory replaced after confirmation keeps its new content" {
  make_static_fixture

  run run_revalidation_zsh '
    functions[_revalidation_clean_run]="${functions[_sys_clean_run]}"
    _sys_clean_run() {
      # Another job rotates both caches after the plan was confirmed.
      local cache
      for cache in thumbnails tmp; do
        builtin command mv -- "$HOME/.cache/$cache" "$HOME/.cache/$cache.rotated" \
          && builtin command mkdir -- "$HOME/.cache/$cache" \
          && print -r -- fresh > "$HOME/.cache/$cache/fresh" || return 91
      done
      _revalidation_clean_run "$@"
    }
    clean-system --quick --yes
  '

  [ "$status" -eq 1 ]
  [ -f "$HOME/.cache/thumbnails/fresh" ]
  [ -f "$HOME/.cache/tmp/fresh" ]
  [ -f "$HOME/.cache/thumbnails.rotated/normal/old.png" ]
  [ -f "$HOME/.cache/tmp.rotated/old" ]
  [[ "$output" == *"The confirmed Thumbnail cache directory was replaced; nothing was removed."* ]]
  [[ "$output" == *"The confirmed Temporary files directory was replaced; nothing was removed."* ]]
}

@test "sys cleanup revalidation: replaced Cargo and rustup caches keep their new content" {
  make_static_fixture
  export CLEAN_SHOW_TOOLS=cargo,rustup

  run run_revalidation_zsh '
    local plan record cache
    local -A scopes=()
    local -i cargo_rc=0 rustup_rc=0
    plan=$(_sys_clean_plan deep) || return 91
    for record in "${(@f)plan}"; do
      scopes[${record%%|*}]="${record#*|}"
    done
    for cache in "$CARGO_HOME/registry/cache" "$RUSTUP_HOME/downloads"; do
      builtin command mv -- "$cache" "$cache.rotated" \
        && builtin command mkdir -- "$cache" \
        && print -r -- fresh > "$cache/fresh" || return 92
    done
    _sys_clean_step_cargo_cache "${scopes[Cargo registry cache]}" || cargo_rc=$?
    _sys_clean_step_rust_downloads "${scopes[Rust downloads]}" || rustup_rc=$?
    print -r -- "cargo=$cargo_rc rustup=$rustup_rc"
  '

  [ "$status" -eq 0 ]
  [[ "$output" == *"cargo=1 rustup=1"* ]]
  [ -f "$CARGO_HOME/registry/cache/fresh" ]
  [ -f "$RUSTUP_HOME/downloads/fresh" ]
  [[ "$output" == *"The confirmed Cargo registry cache directory was replaced; nothing was removed."* ]]
  [[ "$output" == *"The confirmed Rust downloads directory was replaced; nothing was removed."* ]]
}

@test "sys cleanup revalidation: a Cargo cache replaced while it is measured keeps its new content" {
  make_static_fixture
  export CLEAN_SHOW_TOOLS=cargo
  printf '#!%s\n' "$BASH" > "$TEST_MOCK_BIN/du"
  cat >> "$TEST_MOCK_BIN/du" <<'MOCK'
cache="${@: -1}"
mv -- "$cache" "$cache.rotated" && mkdir -- "$cache" \
  && printf 'fresh\n' > "$cache/fresh" || exit 91
printf '8.0K\t%s\n' "$cache"
MOCK
  chmod -- 700 "$TEST_MOCK_BIN/du"

  run run_revalidation_zsh 'clean-system --quick --yes'

  [ "$status" -eq 1 ]
  [ -f "$CARGO_HOME/registry/cache/fresh" ]
  [ -f "$CARGO_HOME/registry/cache.rotated/old.crate" ]
  [[ "$output" == *"The confirmed Cargo registry cache directory was replaced; nothing was removed."* ]]
}

@test "sys cleanup revalidation: a static step refuses a plan record without the directory identity" {
  make_static_fixture
  export CLEAN_SHOW_TOOLS=cargo,rustup

  run run_revalidation_zsh '
    local -i accepted=0
    _sys_clean_step_thumbnails "$HOME/.cache/thumbnails" && (( ++accepted ))
    _sys_clean_step_temp_files "$HOME/.cache/tmp" && (( ++accepted ))
    _sys_clean_step_cargo_cache "$CARGO_HOME/registry/cache" && (( ++accepted ))
    _sys_clean_step_rust_downloads "$RUSTUP_HOME/downloads" && (( ++accepted ))
    _sys_clean_step_temp_files "$HOME/.cache/tmp|somewhere" && (( ++accepted ))
    return $accepted
  '

  [ "$status" -eq 0 ]
  [ -f "$HOME/.cache/thumbnails/normal/old.png" ]
  [ -f "$HOME/.cache/tmp/old" ]
  [ -f "$CARGO_HOME/registry/cache/old.crate" ]
  [ -f "$RUSTUP_HOME/downloads/old.partial" ]
  [[ "$output" == *"Invalid Thumbnail cache plan record."* ]]
  [[ "$output" == *"Invalid Temporary files plan record."* ]]
  [[ "$output" == *"Invalid Cargo registry cache plan record."* ]]
  [[ "$output" == *"Invalid Rust downloads plan record."* ]]
}

@test "sys cleanup revalidation: unchanged static directories are still emptied" {
  make_static_fixture
  export CLEAN_SHOW_TOOLS=cargo,rustup
  mkdir -p "$HOME/.cache/tmp/.hidden"

  run run_revalidation_zsh 'clean-system --deep --yes'

  [ "$status" -eq 0 ]
  local cache
  for cache in "$HOME/.cache/thumbnails" "$HOME/.cache/tmp" \
    "$CARGO_HOME/registry/cache" "$RUSTUP_HOME/downloads"; do
    [ -d "$cache" ]
    [ -z "$(ls -A "$cache")" ]
  done
}

@test "sys cleanup revalidation: an empty static directory reports that nothing was cleaned" {
  make_static_fixture
  export CLEAN_SHOW_TOOLS=cargo,rustup
  rm -r "$HOME/.cache/thumbnails/normal" "$HOME/.cache/tmp/old" \
    "$CARGO_HOME/registry/cache/old.crate" "$RUSTUP_HOME/downloads/old.partial"

  run run_revalidation_zsh 'clean-system --deep --yes'

  [ "$status" -eq 0 ]
  local label
  for label in "Thumbnail cache" "Temporary files" "Cargo registry cache" \
    "Rust downloads"; do
    [[ "$output" == *"$label — current: nothing to clean"* ]]
  done

  # An empty directory that replaced the planned one is still a replacement.
  run run_revalidation_zsh '_sys_clean_step_temp_files "$HOME/.cache/tmp|1:1"'

  [ "$status" -eq 1 ]
  [[ "$output" == *"The confirmed Temporary files directory was replaced; nothing was removed."* ]]
}

@test "sys cleanup revalidation: a static directory that cannot be listed fails its step" {
  [ "$(id -u)" -ne 0 ] || skip "root reads every directory"
  make_static_fixture
  export CLEAN_SHOW_TOOLS=cargo,rustup
  local cache mode
  local -a caches=("$HOME/.cache/thumbnails" "$HOME/.cache/tmp"
    "$CARGO_HOME/registry/cache" "$RUSTUP_HOME/downloads")
  # Without read permission, without search permission.
  for mode in 300 600; do
    chmod -- "$mode" "${caches[@]}"
    run run_revalidation_zsh 'clean-system --deep --yes'
    chmod -- 700 "${caches[@]}"

    [ "$status" -eq 1 ]
    for cache in "Thumbnail cache" "Temporary files" "Cargo registry cache" \
      "Rust downloads"; do
      [[ "$output" == *"The confirmed $cache directory could not be read; nothing was removed."* ]]
    done
    for cache in "${caches[@]}"; do
      [ -n "$(ls -A "$cache")" ]
    done
  done
}

@test "sys cleanup revalidation: a static directory hidden or replaced by another object fails its step" {
  [ "$(id -u)" -ne 0 ] || skip "root reads every directory"
  make_static_fixture
  export CLEAN_SHOW_TOOLS=cargo,rustup
  local label

  # Each parent loses its search permission after the plan was confirmed.
  run run_revalidation_zsh '
    functions[_revalidation_clean_run]="${functions[_sys_clean_run]}"
    _sys_clean_run() {
      builtin command chmod -- 600 "$HOME/.cache" "$CARGO_HOME/registry" \
        "$RUSTUP_HOME" || return 91
      _revalidation_clean_run "$@"
    }
    clean-system --deep --yes
  '
  chmod -- 700 "$HOME/.cache" "$CARGO_HOME/registry" "$RUSTUP_HOME"

  [ "$status" -eq 1 ]
  for label in "Thumbnail cache" "Temporary files" "Cargo registry cache" \
    "Rust downloads"; do
    [[ "$output" == *"The confirmed $label directory could not be read; nothing was removed."* ]]
  done
  [[ "$output" != *"nothing to clean"* ]]
  [ -f "$HOME/.cache/thumbnails/normal/old.png" ]
  [ -f "$HOME/.cache/tmp/old" ]
  [ -f "$CARGO_HOME/registry/cache/old.crate" ]
  [ -f "$RUSTUP_HOME/downloads/old.partial" ]

  # A file or a link that leads nowhere is not an empty cache either.
  mv "$HOME/.cache/tmp" "$HOME/.cache/tmp.rotated"
  : > "$HOME/.cache/tmp"
  run run_revalidation_zsh '_sys_clean_step_temp_files "$HOME/.cache/tmp|1:1"'
  [ "$status" -eq 1 ]
  [ -f "$HOME/.cache/tmp" ]
  ln -sf "$HOME/absent" "$HOME/.cache/tmp"
  run run_revalidation_zsh '_sys_clean_step_temp_files "$HOME/.cache/tmp|1:1"'
  [ "$status" -eq 1 ]
  [ -L "$HOME/.cache/tmp" ]

  # A directory that is gone has nothing to clean.
  rm "$HOME/.cache/tmp"
  run -0 run_revalidation_zsh '
    local -a reply=()
    _sys_clean_static_target "Temporary files" "$HOME/.cache/tmp|1:1"
    (( $? == 3 ))
  '
}

@test "sys cleanup revalidation: the plan table shows a static directory without its identity" {
  mkdir -p "$HOME/.cache/tmp"
  printf 'old\n' > "$HOME/.cache/tmp/old"
  local identity
  identity=$(file_identity "$HOME/.cache/tmp")

  run run_revalidation_zsh 'clean-system --quick --dry-run'

  [ "$status" -eq 0 ]
  [[ "$output"$'\n' == *"Temporary files  ~/.cache/tmp"$'\n'* ]]
  [[ "$output" != *"$identity"* ]]
  [[ "$output" != *"superseded"* ]]
  [ -f "$HOME/.cache/tmp/old" ]
}

# --- Thumbnail cache platform ------------------------------------------------

@test "sys cleanup revalidation: the thumbnail cache is planned only on Linux" {
  mkdir -p "$HOME/.cache/thumbnails" "$HOME/.cache/tmp"
  printf 'kept\n' > "$HOME/.cache/thumbnails/kept.png"
  printf 'old\n' > "$HOME/.cache/tmp/old"
  local mode environment

  export CLEAN_OS=darwin
  for mode in quick deep; do
    run run_revalidation_zsh "_sys_clean_plan $mode"
    [ "$status" -eq 0 ]
    [[ "$output" != *"Thumbnail cache"* ]]
    [[ "$output" == *"Temporary files|$HOME/.cache/tmp"* ]]
  done

  run run_revalidation_zsh 'clean-system --quick --yes'

  [ "$status" -eq 0 ]
  [[ "$output" != *"Thumbnail cache"* ]]
  [ -f "$HOME/.cache/thumbnails/kept.png" ]
  [ ! -e "$HOME/.cache/tmp/old" ]

  export CLEAN_OS=linux
  for environment in native wsl; do
    export CLEAN_ENVIRONMENT="$environment"
    run run_revalidation_zsh '_sys_clean_plan quick'
    [ "$status" -eq 0 ]
    [[ "$output" == *"Thumbnail cache|$HOME/.cache/thumbnails"* ]]
  done
}
