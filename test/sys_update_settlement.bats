#!/usr/bin/env bats
# Quoted programs are passed literally to the isolated Zsh process.
# BATS gives each test its own exported mock controls.
# shellcheck disable=SC2016,SC2030,SC2031

setup() {
  load test_helper

  export SETTLE_LOG="$HOME/settlement.log"
  export SETTLE_CONTEXT="$HOME/settlement-context.zsh"
  export SETTLE_OS=linux SETTLE_SNAPD=unavailable SETTLE_PRIVILEGE=sudo
  export SETTLE_PACKAGE_MANAGER=unavailable SETTLE_AUTH_STATUS=0
  : > "$SETTLE_LOG"

  # A fixed capability registry: no test observes the host.
  cat > "$SETTLE_CONTEXT" <<'ZSH'
builtin cd -q -- "$TEST_TEMP_DIR" || return 90
source "$ZSH_CUSTOM/functions/sys-menu.zsh" || return 98
_SYS_CAPABILITIES=(
  architecture x86_64
  environment native
  os "$SETTLE_OS"
  os_updates_backend unavailable
  package_manager "$SETTLE_PACKAGE_MANAGER"
  ports_backend unavailable
  privilege "$SETTLE_PRIVILEGE"
  process_backend procps
  service_manager unavailable
  snapd "$SETTLE_SNAPD"
  wsl_interop unavailable
)
_SYS_CAPABILITIES_READY=1
_sys_capabilities_refresh() { return 0; }
# Root does not own the sandbox mocks.
_sys_update_resolve_trusted_program() {
  [[ "$1" == (snap|zypper) ]] || return 97
  REPLY="$TEST_MOCK_BIN/$1"
}
ZSH
}

teardown() {
  cleanup_sandbox
}

# A sudo that holds no cached credential and whose only prompt ends with the
# status under test. Anything else is refused, so no privileged step can run.
write_authentication_sudo() {
  printf '#!%s\n' "$BASH" > "$TEST_MOCK_BIN/sudo"
  cat >> "$TEST_MOCK_BIN/sudo" <<'MOCK'
printf 'sudo %s\n' "$*" >> "$SETTLE_LOG"
case "$*" in
  '-n true') exit "${SETTLE_PROBE_STATUS:-1}" ;;
  '-v') exit "$SETTLE_AUTH_STATUS" ;;
  *) exit 98 ;;
esac
MOCK
  chmod -- 700 "$TEST_MOCK_BIN/sudo"
}

@test "sys update settlement: an interrupted sudo authentication keeps its status" {
  (( EUID != 0 )) || skip "sudo preauthentication is not used as root"
  write_authentication_sudo

  local interruption
  for interruption in 130 143; do
    export SETTLE_AUTH_STATUS="$interruption"
    : > "$SETTLE_LOG"
    run run_zsh '
      source "$SETTLE_CONTEXT" || return $?
      _sys_update_can_prompt() { return 0; }
      _sys_update_preauthenticate "Snap;update-snap" "uv;update-uv-system"
      local -i preauthentication_rc=$?
      print -r -- "authenticated:$REPLY"
      return $preauthentication_rc
    '

    [ "$status" -eq "$interruption" ]
    [[ "$output" == *"authenticated:0"* ]]
    [ "$(cat "$SETTLE_LOG")" = $'sudo -n true\nsudo -v' ]
  done
}

@test "sys update settlement: an interrupted credential probe never reaches the prompt" {
  (( EUID != 0 )) || skip "sudo preauthentication is not used as root"
  write_authentication_sudo

  local interruption
  for interruption in 130 143; do
    export SETTLE_PROBE_STATUS="$interruption"
    : > "$SETTLE_LOG"
    run run_zsh '
      source "$SETTLE_CONTEXT" || return $?
      _sys_update_can_prompt() { return 0; }
      _sys_update_preauthenticate "Snap;update-snap"
      local -i preauthentication_rc=$?
      print -r -- "authenticated:$REPLY"
      return $preauthentication_rc
    '

    [ "$status" -eq "$interruption" ]
    [[ "$output" == *"authenticated:0"* ]]
    [[ "$output" != *"sudo -v"* ]]
    [ "$(cat "$SETTLE_LOG")" = 'sudo -n true' ]
  done
}

@test "sys update settlement: a rejected sudo credential stays advisory" {
  (( EUID != 0 )) || skip "sudo preauthentication is not used as root"
  write_authentication_sudo
  export SETTLE_AUTH_STATUS=1

  run run_zsh '
    source "$SETTLE_CONTEXT" || return $?
    _sys_update_can_prompt() { return 0; }
    _sys_update_preauthenticate "Snap;update-snap"
    local -i preauthentication_rc=$?
    print -r -- "authenticated:$REPLY"
    return $preauthentication_rc
  '

  [ "$status" -eq 0 ]
  [[ "$output" == *"authenticated:0"* ]]
  [[ "$output" == *"sudo authentication failed; privileged steps will fail without reprompting."* ]]
  [ "$(cat "$SETTLE_LOG")" = $'sudo -n true\nsudo -v' ]
}

@test "sys update settlement: an interrupted authentication stops the aggregate before any step" {
  (( EUID != 0 )) || skip "sudo preauthentication is not used as root"
  write_authentication_sudo

  local interruption
  for interruption in 130 143; do
    export SETTLE_AUTH_STATUS="$interruption"
    : > "$SETTLE_LOG"
    run run_zsh '
      source "$SETTLE_CONTEXT" || return $?
      _sys_update_can_prompt() { return 0; }
      _sys_step_applies() {
        [[ "$1" == "update-snap" || "$1" == "update-uv-system" ]]
      }
      _sys_update_start_sudo_keepalive() {
        print -r -- "keepalive:start" >> "$SETTLE_LOG"
        return 1
      }
      update-snap() { print -r -- "step:update-snap" >> "$SETTLE_LOG"; }
      update-uv-system() {
        print -r -- "step:update-uv-system" >> "$SETTLE_LOG"
      }

      update-system --yes --safe-only
      local -i update_rc=$?
      print -r -- "lock:$_SYS_UPDATE_LOCK_HELD:${_SYS_UPDATE_LOCK_HELD_FD:-released}"
      return $update_rc
    '

    [ "$status" -eq "$interruption" ]
    [ "$(cat "$SETTLE_LOG")" = $'sudo -n true\nsudo -v' ]
    [[ "$output" == *"System update interrupted (status $interruption) during sudo authentication; no update step was started."* ]]
    [[ "$output" == *"lock:0:released"* ]]
    [[ "$output" != *"System update completed"* ]]
  done
}

@test "sys update settlement: a rejected credential still runs the authorized steps" {
  (( EUID != 0 )) || skip "sudo preauthentication is not used as root"
  write_authentication_sudo
  export SETTLE_AUTH_STATUS=1

  run run_zsh '
    source "$SETTLE_CONTEXT" || return $?
    _sys_update_can_prompt() { return 0; }
    _sys_step_applies() {
      [[ "$1" == "update-snap" || "$1" == "update-uv-system" ]]
    }
    update-snap() {
      print -r -- "step:update-snap" >> "$SETTLE_LOG"
      return 1
    }
    update-uv-system() {
      print -r -- "step:update-uv-system" >> "$SETTLE_LOG"
    }

    update-system --yes --safe-only
  '

  [ "$status" -eq 1 ]
  [ "$(cat "$SETTLE_LOG")" = \
    $'sudo -n true\nsudo -v\nstep:update-snap\nstep:update-uv-system' ]
  [[ "$output" == *"System update completed with partial failures"* ]]
}

# --- Homebrew and Snap results -------------------------------------------------

# A Homebrew whose upgrade changes the installed versions only when the test
# stages them. The plan review answers are fixed; every later call is logged.
write_stateful_brew() {
  mkdir -p "$HOME/homebrew"
  : > "$HOME/brew-outdated"
  : > "$HOME/brew-versions"
  printf '#!%s\n' "$BASH" > "$TEST_MOCK_BIN/brew"
  cat >> "$TEST_MOCK_BIN/brew" <<'MOCK'
case "$*" in
  --version) printf 'Homebrew 4.5.0\n'; exit 0 ;;
  --prefix) printf '%s/homebrew\n' "$HOME"; exit 0 ;;
  'autoremove --dry-run'|'cleanup --dry-run') exit 0 ;;
esac
printf 'brew %s\n' "$*" >> "$SETTLE_LOG"
case "$*" in
  update|autoremove|cleanup) exit 0 ;;
  'outdated --quiet')
    [[ "${SETTLE_OUTDATED_STATUS:-0}" == 0 ]] || exit "$SETTLE_OUTDATED_STATUS"
    cat "$HOME/brew-outdated"
    ;;
  'list --versions')
    if [[ -e "$HOME/brew-upgraded" ]]; then
      probe_status="${SETTLE_VERSIONS_AFTER_STATUS:-0}"
    else
      probe_status="${SETTLE_VERSIONS_BEFORE_STATUS:-0}"
    fi
    [[ "$probe_status" == 0 ]] || exit "$probe_status"
    cat "$HOME/brew-versions"
    ;;
  'upgrade --no-ask')
    : > "$HOME/brew-upgraded"
    if [[ -e "$HOME/brew-versions.next" ]]; then
      mv "$HOME/brew-versions.next" "$HOME/brew-versions" || exit 99
    fi
    ;;
  *) exit 98 ;;
esac
MOCK
  chmod -- 700 "$TEST_MOCK_BIN/brew"
}

# Runs update-brew as an aggregate step so the reported outcome is observable.
run_brew_step() {
  run_zsh '
    source "$SETTLE_CONTEXT" || return $?
    local -a reply=()
    _sys_step_exec update-brew --yes
    local -i step_rc=$?
    print -r -- "outcome:${reply[1]}|${reply[2]}"
    return $step_rc
  '
}

@test "sys update settlement: an interrupted Homebrew outdated probe stops before the upgrade" {
  write_stateful_brew

  local interruption
  for interruption in 130 143; do
    export SETTLE_OUTDATED_STATUS="$interruption"
    : > "$SETTLE_LOG"
    run run_zsh '
      source "$SETTLE_CONTEXT" || return $?
      update-brew --yes
    '

    [ "$status" -eq "$interruption" ]
    [ "$(cat "$SETTLE_LOG")" = $'brew update\nbrew outdated --quiet' ]
    [[ "$output" != *"Upgrading packages"* ]]
  done
}

@test "sys update settlement: a failed Homebrew outdated probe still upgrades without a change claim" {
  write_stateful_brew
  export SETTLE_OUTDATED_STATUS=1

  run run_brew_step

  [ "$status" -eq 0 ]
  [ "$(cat "$SETTLE_LOG")" = \
    $'brew update\nbrew outdated --quiet\nbrew upgrade --no-ask\nbrew autoremove\nbrew cleanup' ]
  [[ "$output" == *"outcome:done|upgrade, autoremove, and cleanup completed"* ]]
}

@test "sys update settlement: Homebrew claims no upgrade when no installed version changed" {
  write_stateful_brew
  printf '%s\n' fixture other > "$HOME/brew-outdated"
  printf '%s\n' 'fixture 1.0' 'other 2.0' 'stable 3.0' > "$HOME/brew-versions"

  run run_brew_step

  [ "$status" -eq 0 ]
  [ "$(cat "$SETTLE_LOG")" = \
    $'brew update\nbrew outdated --quiet\nbrew list --versions\nbrew upgrade --no-ask\nbrew list --versions\nbrew autoremove\nbrew cleanup' ]
  [[ "$output" == *"outcome:current|no installed version changed"* ]]
  [[ "$output" != *"upgraded"* ]]

  # Run directly, the same evidence produces the standalone message.
  rm -f "$HOME/brew-upgraded"
  run run_zsh '
    source "$SETTLE_CONTEXT" || return $?
    update-brew --yes
  '

  [ "$status" -eq 0 ]
  [[ "$output" == *"Homebrew upgrade completed; no installed version changed."* ]]
  [[ "$output" != *"upgraded"* ]]
}

@test "sys update settlement: Homebrew names only the packages that gained an installed version" {
  write_stateful_brew
  printf '%s\n' fixture example/tap/other pinned > "$HOME/brew-outdated"
  printf '%s\n' 'fixture 1.0' 'kept 6.0 6.1' 'other 2.0' 'pinned 4.0' \
    'stable 3.0' > "$HOME/brew-versions"
  # A new dependency is an installation. A package that only lost an old
  # version, or left the inventory, was cleaned up, not upgraded.
  printf '%s\n' 'fixture 1.1' 'kept 6.1' 'new-dependency 0.1' 'other 2.0 2.1' \
    'pinned 4.0' > "$HOME/brew-versions.next"

  run run_brew_step

  [ "$status" -eq 0 ]
  [[ "$output" == *"outcome:updated|2 packages upgraded (fixture, other)"* ]]
  [[ "$output" != *"pinned"* ]]
  [[ "$output" != *"kept"* ]]
  [[ "$output" != *"new-dependency"* ]]
  [[ "$output" != *"stable"* ]]
}

@test "sys update settlement: ambiguous Homebrew and Snap inventories give neutral results" {
  write_stateful_brew
  printf '%s\n' fixture > "$HOME/brew-outdated"
  printf '%s\n' 'fixture 1.0' 'fixture 2.0' > "$HOME/brew-versions"
  printf '%s\n' 'fixture 2.0' 'fixture 1.0' > "$HOME/brew-versions.next"
  run run_brew_step
  [ "$status" -eq 0 ]
  [[ "$output" == *"outcome:done|"* ]]

  write_stateful_snap
  printf '%s\n' 'Name Version Rev Tracking Publisher Notes' \
    'fixture 1.0 11 latest/stable fixture -' 'fixture 2.0 12 latest/stable fixture -' \
    > "$HOME/snap-revisions"
  printf '%s\n' 'Name Version Rev Tracking Publisher Notes' \
    'fixture 2.0 12 latest/stable fixture -' 'fixture 1.0 11 latest/stable fixture -' \
    > "$HOME/snap-revisions.next"
  run run_snap_step
  [ "$status" -eq 0 ]
  [[ "$output" == *"outcome:done|"* ]]
}

@test "sys update settlement: Homebrew reports a neutral result when versions were only removed" {
  write_stateful_brew
  printf '%s\n' fixture > "$HOME/brew-outdated"
  printf '%s\n' 'fixture 1.0' 'kept 6.0 6.1' > "$HOME/brew-versions"
  # Nothing gained a version, and the inventories are not equal either.
  printf '%s\n' 'fixture 1.0' 'kept 6.1' > "$HOME/brew-versions.next"

  run run_brew_step

  [ "$status" -eq 0 ]
  [[ "$output" == *"outcome:done|upgrade, autoremove, and cleanup completed"* ]]
  [[ "$output" != *"upgraded ("* ]]
  [[ "$output" != *"no installed version changed"* ]]
}

@test "sys update settlement: Homebrew reports a neutral result without version evidence" {
  write_stateful_brew
  printf '%s\n' fixture > "$HOME/brew-outdated"
  printf '%s\n' 'fixture 1.0' > "$HOME/brew-versions"

  # The inventory cannot be read at all.
  export SETTLE_VERSIONS_BEFORE_STATUS=1 SETTLE_VERSIONS_AFTER_STATUS=1
  run run_brew_step
  [ "$status" -eq 0 ]
  [[ "$output" == *"outcome:done|upgrade, autoremove, and cleanup completed"* ]]
  [[ "$output" != *"upgraded ("* ]]

  # The inventory is readable but does not cover an outdated package, so an
  # unchanged inventory proves nothing about it.
  export SETTLE_VERSIONS_BEFORE_STATUS=0 SETTLE_VERSIONS_AFTER_STATUS=0
  rm -f "$HOME/brew-upgraded"
  printf '%s\n' fixture uncovered-cask > "$HOME/brew-outdated"
  run run_brew_step
  [ "$status" -eq 0 ]
  [[ "$output" == *"outcome:done|upgrade, autoremove, and cleanup completed"* ]]
}

@test "sys update settlement: an interrupted Homebrew version check is never a result" {
  write_stateful_brew
  printf '%s\n' fixture > "$HOME/brew-outdated"
  printf '%s\n' 'fixture 1.0' > "$HOME/brew-versions"

  local interruption
  for interruption in 130 143; do
    export SETTLE_VERSIONS_BEFORE_STATUS="$interruption"
    export SETTLE_VERSIONS_AFTER_STATUS=0
    : > "$SETTLE_LOG"
    rm -f "$HOME/brew-upgraded"
    run run_brew_step
    [ "$status" -eq "$interruption" ]
    [ "$(cat "$SETTLE_LOG")" = \
      $'brew update\nbrew outdated --quiet\nbrew list --versions' ]

    export SETTLE_VERSIONS_BEFORE_STATUS=0
    export SETTLE_VERSIONS_AFTER_STATUS="$interruption"
    : > "$SETTLE_LOG"
    rm -f "$HOME/brew-upgraded"
    run run_brew_step
    [ "$status" -eq "$interruption" ]
    [ "$(cat "$SETTLE_LOG")" = \
      $'brew update\nbrew outdated --quiet\nbrew list --versions\nbrew upgrade --no-ask\nbrew list --versions' ]
    [[ "$output" != *"outcome:updated"* ]]
    [[ "$output" != *"outcome:current"* ]]
    [[ "$output" != *"outcome:done"* ]]
  done
}

# A snapd whose refresh changes the active revisions only when the test stages
# them. Its privileged refresh runs directly: the registry grants direct root.
write_stateful_snap() {
  export SETTLE_SNAPD=available SETTLE_PRIVILEGE=direct
  printf '%s\n' \
    'Name Version Rev Tracking Publisher Notes' \
    'fixture 1.0 11 latest/stable fixture -' \
    'other 4.0 50 latest/stable fixture classic' \
    'other 3.0 49 latest/stable fixture classic,disabled' \
    > "$HOME/snap-revisions"
  printf '%s\n' \
    'Name Version Rev Size Publisher Notes' \
    'fixture 2.0 12 1MB fixture -' \
    'other 5.0 51 2MB fixture classic' \
    > "$HOME/snap-plan"
  printf '#!%s\n' "$BASH" > "$TEST_MOCK_BIN/snap"
  cat >> "$TEST_MOCK_BIN/snap" <<'MOCK'
printf 'snap %s\n' "$*" >> "$SETTLE_LOG"
case "$*" in
  'refresh --list')
    cat "$HOME/snap-plan"
    ;;
  'list --all')
    if [[ -e "$HOME/snap-refreshed" ]]; then
      probe_status="${SETTLE_REVISIONS_AFTER_STATUS:-0}"
    else
      probe_status="${SETTLE_REVISIONS_BEFORE_STATUS:-0}"
    fi
    [[ "$probe_status" == 0 ]] || exit "$probe_status"
    cat "$HOME/snap-revisions"
    ;;
  refresh)
    : > "$HOME/snap-refreshed"
    [[ "${SETTLE_REFRESH_STATUS:-0}" == 0 ]] || exit "$SETTLE_REFRESH_STATUS"
    if [[ -e "$HOME/snap-revisions.next" ]]; then
      mv "$HOME/snap-revisions.next" "$HOME/snap-revisions" || exit 99
    fi
    ;;
  *) exit 98 ;;
esac
MOCK
  chmod -- 700 "$TEST_MOCK_BIN/snap"
}

# Runs update-snap as an aggregate step so the reported outcome is observable.
run_snap_step() {
  run_zsh '
    source "$SETTLE_CONTEXT" || return $?
    local -a reply=()
    _sys_step_exec update-snap --yes
    local -i step_rc=$?
    print -r -- "outcome:${reply[1]}|${reply[2]}"
    return $step_rc
  '
}

@test "sys update settlement: an interrupted Snap refresh keeps its status" {
  write_stateful_snap

  local refresh_status
  for refresh_status in 130 143 1; do
    export SETTLE_REFRESH_STATUS="$refresh_status"
    : > "$SETTLE_LOG"
    rm -f "$HOME/snap-refreshed"
    run run_snap_step

    [ "$status" -eq "$refresh_status" ]
    [[ "$output" == *"Snap refresh failed."* ]]
    [[ "$output" != *"outcome:updated"* ]]
    [ "$(tail -n 1 "$SETTLE_LOG")" = 'snap refresh' ]
  done
}

@test "sys update settlement: Snap claims no refresh when no active revision changed" {
  write_stateful_snap

  run run_snap_step

  [ "$status" -eq 0 ]
  [ "$(cat "$SETTLE_LOG")" = \
    $'snap refresh --list\nsnap list --all\nsnap refresh\nsnap list --all' ]
  [[ "$output" == *"outcome:current|no active revision changed"* ]]
  [[ "$output" != *"refreshed"* ]]

  # Run directly, the same evidence produces the standalone message.
  rm -f "$HOME/snap-refreshed"
  run run_zsh '
    source "$SETTLE_CONTEXT" || return $?
    update-snap --yes
  '

  [ "$status" -eq 0 ]
  [[ "$output" == *"Snap refresh completed; no active revision changed."* ]]
  [[ "$output" != *"refreshed"* ]]
}

@test "sys update settlement: Snap names only the snaps whose active revision changed" {
  write_stateful_snap
  printf '%s\n' \
    'Name Version Rev Tracking Publisher Notes' \
    'fixture 1.0 11 latest/stable fixture disabled' \
    'fixture 2.0 12 latest/stable fixture -' \
    'other 4.0 50 latest/stable fixture classic' \
    'other 3.0 49 latest/stable fixture classic,disabled' \
    > "$HOME/snap-revisions.next"

  run run_snap_step

  [ "$status" -eq 0 ]
  [[ "$output" == *"outcome:updated|1 snap refreshed (fixture)"* ]]
  [[ "$output" != *"other)"* ]]
}

@test "sys update settlement: Snap refreshes parallel instances under their full name" {
  write_stateful_snap
  cat > "$HOME/snap-plan" <<'EOF'
Name Version Rev Size Publisher Notes
fixture_beta1 2.0 12 1MB fixture -
EOF
  printf '%s\n' \
    'Name Version Rev Tracking Publisher Notes' \
    'fixture 1.0 11 latest/stable fixture -' \
    'fixture_beta1 1.0 11 latest/beta fixture -' \
    > "$HOME/snap-revisions"
  sed 's/^fixture_beta1 1.0 11/fixture_beta1 2.0 12/' "$HOME/snap-revisions" \
    > "$HOME/snap-revisions.next"

  run run_snap_step

  [ "$status" -eq 0 ]
  [[ "$output" == *"outcome:updated|1 snap refreshed (fixture_beta1)"* ]]

  # A key is 1 to 10 lowercase letters or digits; anything else is no instance.
  local name
  for name in fixture_ fixture_Beta fixture_a_b fixture_12345678901; do
    printf 'Name Version Rev Size Publisher Notes\n%s 2.0 12 1MB fixture -\n' \
      "$name" > "$HOME/snap-plan"
    : > "$SETTLE_LOG"
    run run_snap_step
    [ "$status" -eq 1 ]
    [[ "$output" == *"Snap returned an incomplete refresh-plan row."* ]]
    [ "$(cat "$SETTLE_LOG")" = 'snap refresh --list' ]
  done
}

@test "sys update settlement: Snap runs only the program that was reviewed" {
  write_stateful_snap
  export SETTLE_LATE_BIN="$TEST_TEMP_DIR/late-bin"
  mkdir -p "$SETTLE_LATE_BIN"

  # Another snap appears first in PATH while the user authorizes the refresh.
  run run_zsh '
    source "$SETTLE_CONTEXT" || return $?
    path=("$SETTLE_LATE_BIN" $path)
    snap() { print -r -- "function snap $*" >> "$SETTLE_LOG"; }
    _sys_privilege_authorize() {
      print -r -- "authorize $*" >> "$SETTLE_LOG"
      print -rl -- "#!/bin/sh" "echo \"late snap \$*\" >> \"\$SETTLE_LOG\"" \
        > "$SETTLE_LATE_BIN/snap"
      chmod -- 777 "$SETTLE_LATE_BIN/snap"
      rehash
      reply=()
    }
    update-snap --yes
  '

  [ "$status" -eq 0 ]
  [ "$(cat "$SETTLE_LOG")" = "snap refresh --list
authorize $TEST_MOCK_BIN/snap refresh
snap list --all
snap refresh
snap list --all" ]
  [[ "$output" == *"Privileged operation: $TEST_MOCK_BIN/snap refresh"* ]]
}

@test "sys update settlement: Snap reports a neutral result without revision evidence" {
  write_stateful_snap

  # The inventory cannot be read at all.
  export SETTLE_REVISIONS_BEFORE_STATUS=1 SETTLE_REVISIONS_AFTER_STATUS=1
  run run_snap_step
  [ "$status" -eq 0 ]
  [[ "$output" == *"outcome:done|refresh completed"* ]]
  [[ "$output" != *"refreshed"* ]]

  # The inventory is readable but holds no active revision of a pending snap,
  # so an unchanged inventory proves nothing about it.
  export SETTLE_REVISIONS_BEFORE_STATUS=0 SETTLE_REVISIONS_AFTER_STATUS=0
  rm -f "$HOME/snap-refreshed"
  printf '%s\n' \
    'Name Version Rev Tracking Publisher Notes' \
    'fixture 1.0 11 latest/stable fixture -' \
    'other 4.0 50 latest/stable fixture classic,disabled' \
    > "$HOME/snap-revisions"
  run run_snap_step
  [ "$status" -eq 0 ]
  [[ "$output" == *"outcome:done|refresh completed"* ]]

  # An unrecognized inventory is not evidence either.
  rm -f "$HOME/snap-refreshed"
  printf '%s\n' 'Nombre Version Rev Tracking Publisher Notes' \
    'fixture 1.0 11 latest/stable fixture -' > "$HOME/snap-revisions"
  run run_snap_step
  [ "$status" -eq 0 ]
  [[ "$output" == *"outcome:done|refresh completed"* ]]

  # Inventories that differ without a changed active revision are not equal
  # evidence: the refresh installed a snap.
  rm -f "$HOME/snap-refreshed"
  printf '%s\n' \
    'Name Version Rev Tracking Publisher Notes' \
    'fixture 1.0 11 latest/stable fixture -' \
    'other 4.0 50 latest/stable fixture classic' \
    > "$HOME/snap-revisions"
  printf '%s\n' \
    'Name Version Rev Tracking Publisher Notes' \
    'base 22 7 latest/stable fixture base' \
    'fixture 1.0 11 latest/stable fixture -' \
    'other 4.0 50 latest/stable fixture classic' \
    > "$HOME/snap-revisions.next"
  run run_snap_step
  [ "$status" -eq 0 ]
  [[ "$output" == *"outcome:done|refresh completed"* ]]
  [[ "$output" != *"no active revision changed"* ]]
}

@test "sys update settlement: an interrupted Snap revision check is never a result" {
  write_stateful_snap

  local interruption
  for interruption in 130 143; do
    export SETTLE_REVISIONS_BEFORE_STATUS="$interruption"
    export SETTLE_REVISIONS_AFTER_STATUS=0
    : > "$SETTLE_LOG"
    rm -f "$HOME/snap-refreshed"
    run run_snap_step
    [ "$status" -eq "$interruption" ]
    [ "$(cat "$SETTLE_LOG")" = $'snap refresh --list\nsnap list --all' ]

    export SETTLE_REVISIONS_BEFORE_STATUS=0
    export SETTLE_REVISIONS_AFTER_STATUS="$interruption"
    : > "$SETTLE_LOG"
    rm -f "$HOME/snap-refreshed"
    run run_snap_step
    [ "$status" -eq "$interruption" ]
    [ "$(cat "$SETTLE_LOG")" = \
      $'snap refresh --list\nsnap list --all\nsnap refresh\nsnap list --all' ]
    [[ "$output" != *"outcome:updated"* ]]
    [[ "$output" != *"outcome:current"* ]]
    [[ "$output" != *"outcome:done"* ]]
  done
}

# --- APT signing-key renewal ---------------------------------------------------
# APT, curl, gpg, sudo, and install are mocks. The APT layout lives in the
# sandbox, owned by the test user in place of root, with two known
# repositories that each have a dedicated keyring. APT_INTERRUPT names one
# renewal stage and repository, "<stage>:<github|hashicorp>", that ends with
# APT_INTERRUPT_STATUS.

prepare_apt_key_fixture() {
  skip_on_darwin "APT and its signing keyrings exist only on Debian-based Linux"

  export APT_ROOT="$TEST_TEMP_DIR/apt"
  export APT_LOG="$TEST_TEMP_DIR/apt.log"
  export APT_CURL_LOG="$TEST_TEMP_DIR/apt-curl.log"
  export APT_DOWNLOAD="$TEST_TEMP_DIR/download.key"
  export APT_FAILURE_FILE="$TEST_TEMP_DIR/apt-update.out"
  export APT_GITHUB_KEYRING="$APT_ROOT/keyrings/githubcli-archive-keyring.gpg"
  export APT_HASHICORP_KEYRING="$APT_ROOT/keyrings/hashicorp-archive-keyring.gpg"
  export APT_INTERRUPT="" APT_INTERRUPT_STATUS=130
  export APT_REPLACE_KEYRING="" APT_UPDATE_STATUS=100
  export MOCK_SUDO_ALLOW="apt-key-env,install"
  : > "$APT_LOG"
  : > "$APT_CURL_LOG"

  mkdir -p "$APT_ROOT/sources.list.d" "$APT_ROOT/keyrings"
  chmod -- 755 "$APT_ROOT" "$APT_ROOT/sources.list.d" "$APT_ROOT/keyrings"
  printf 'deb [signed-by=%s] https://cli.github.com/packages stable main\n' \
    "$APT_GITHUB_KEYRING" > "$APT_ROOT/sources.list.d/github-cli.list"
  printf 'deb [signed-by=%s] https://apt.releases.hashicorp.com stable main\n' \
    "$APT_HASHICORP_KEYRING" > "$APT_ROOT/sources.list.d/hashicorp.list"
  printf '%s\n' '-----BEGIN PGP PUBLIC KEY BLOCK-----' \
    'old-expired new-key' '-----END PGP PUBLIC KEY BLOCK-----' \
    > "$APT_DOWNLOAD"
  set_apt_keyrings old-expired
  cat > "$APT_FAILURE_FILE" <<'EOF'
Err:2 https://cli.github.com/packages stable InRelease
  The following signatures couldn't be verified because the public key is not available: NO_PUBKEY 5612B36462313325
Err:3 https://apt.releases.hashicorp.com stable InRelease
  The following signatures couldn't be verified because the public key is not available: NO_PUBKEY 5612B36462313325
Reading package lists... Done
W: GPG error: https://cli.github.com/packages stable InRelease: The following signatures couldn't be verified because the public key is not available: NO_PUBKEY 5612B36462313325
E: The repository 'https://cli.github.com/packages stable InRelease' is not signed.
W: GPG error: https://apt.releases.hashicorp.com stable InRelease: The following signatures couldn't be verified because the public key is not available: NO_PUBKEY 5612B36462313325
E: The repository 'https://apt.releases.hashicorp.com stable InRelease' is not signed.
EOF

  # Every mock shares one predicate for the stage under test.
  cat > "$TEST_TEMP_DIR/apt-interrupt.bash" <<'EOF'
apt_interrupted() {
  [[ -n "${APT_INTERRUPT:-}" && "${APT_INTERRUPT%%:*}" == "$1" \
    && "$2" == *"${APT_INTERRUPT#*:}"* ]]
}
EOF

  # The index refresh never verifies a repository here. An administrator may
  # replace the GitHub CLI keyring while it runs, once ZDX installed its key.
  printf '#!%s\n' "$BASH" > "$TEST_MOCK_BIN/apt-key-env"
  cat >> "$TEST_MOCK_BIN/apt-key-env" <<'EOF'
set -u
[[ "${1:-}" == -i ]] || exit 97
shift
while [[ "${1:-}" == *=* ]]; do shift; done
[[ "${1:-}" == apt-get ]] || exit 97
shift
if IFS= read -r unexpected_input; then exit 98; fi
if [[ " $* " == *" -s "* ]]; then
  printf 'simulate\n' >> "$APT_LOG"
  printf 'Inst example [1.0] (1.1 stable [amd64])\n'
  exit 0
fi
case " $* " in
  *" update --error-on=any "*)
    printf 'update\n' >> "$APT_LOG"
    if grep -q -- 'new-key' "$APT_GITHUB_KEYRING" 2>/dev/null; then
      case "${APT_REPLACE_KEYRING:-}" in
        new-file)
          printf 'administrator keyring\n' > "$APT_GITHUB_KEYRING.administrator" \
            && mv -f -- "$APT_GITHUB_KEYRING.administrator" "$APT_GITHUB_KEYRING" \
            || exit 99
          ;;
        in-place)
          printf 'administrator keyring\n' > "$APT_GITHUB_KEYRING" || exit 99
          ;;
        same-bytes)
          cp -- "$APT_GITHUB_KEYRING" "$APT_GITHUB_KEYRING.administrator" \
            && mv -f -- "$APT_GITHUB_KEYRING.administrator" "$APT_GITHUB_KEYRING" \
            || exit 99
          ;;
      esac
    fi
    cat "$APT_FAILURE_FILE"
    exit "$APT_UPDATE_STATUS"
    ;;
  *) exit 97 ;;
esac
EOF

  printf '#!%s\n' "$BASH" > "$TEST_MOCK_BIN/curl"
  cat >> "$TEST_MOCK_BIN/curl" <<'EOF'
source "$TEST_TEMP_DIR/apt-interrupt.bash" || exit 99
url="${*: -1}"
printf '%s\n' "$url" >> "$APT_CURL_LOG"
apt_interrupted download "$url" && exit "$APT_INTERRUPT_STATUS"
cat -- "$APT_DOWNLOAD"
EOF

  # gpg lists the keys that markers in a fixture file name and models
  # --dearmor. It reads only sandbox files and writes only the staged key.
  printf '#!%s\n' "$BASH" > "$TEST_MOCK_BIN/gpg"
  cat >> "$TEST_MOCK_BIN/gpg" <<'EOF'
set -u
source "$TEST_TEMP_DIR/apt-interrupt.bash" || exit 99
mode="" output=""
args=("$@")
for (( index = 0; index < ${#args[@]}; index++ )); do
  case "${args[index]}" in
    --show-keys) mode=show ;;
    --dearmor) mode=dearmor ;;
    --output) output="${args[index + 1]}" ;;
  esac
done
file="${args[${#args[@]} - 1]}"
[[ -f "$file" && ! -L "$file" && "$file" == "$TEST_TEMP_DIR/"* ]] || exit 98
case "$mode" in
  show)
    if [[ "$file" == "$APT_ROOT/keyrings/"* ]]; then
      apt_interrupted inventory "${file##*/}" && exit "$APT_INTERRUPT_STATUS"
    else
      apt_interrupted list "${file##*/}" && exit "$APT_INTERRUPT_STATUS"
    fi
    content=$(cat -- "$file") || exit 2
    found=0
    if [[ "$content" == *old-expired* ]]; then
      printf '%s\n' \
        'pub:e:4096:1:23F3D4EA75716059:1662463626:1788612228::-:::sc::::::23::0:' \
        'fpr:::::::::2C6106201985B60E6C7AC87323F3D4EA75716059:'
      found=1
    fi
    if [[ "$content" == *old-valid* ]]; then
      printf '%s\n' \
        'pub:-:4096:1:23F3D4EA75716059:1662463626:::-:::scESC::::::23::0:' \
        'fpr:::::::::2C6106201985B60E6C7AC87323F3D4EA75716059:'
      found=1
    fi
    if [[ "$content" == *new-key* ]]; then
      printf '%s\n' \
        'pub:-:4096:1:5612B36462313325:1775559160:::-:::scESC::::::23::0:' \
        'fpr:::::::::7F38BBB59D064DBCB3D84D725612B36462313325:'
      found=1
    fi
    (( found )) || exit 2
    ;;
  dearmor)
    [[ "$output" == "$TMPDIR/zdx-sys-apt-key."* && ! -L "$output" ]] || exit 98
    apt_interrupted dearmor "${output##*/}" && exit "$APT_INTERRUPT_STATUS"
    { printf 'binary\n'; grep -v -- '-----' "$file"; } > "$output"
    ;;
  *) exit 97 ;;
esac
EOF

  # Copies only the exact announced install argv inside the sandbox layout.
  printf '#!%s\n' "$BASH" > "$TEST_MOCK_BIN/install"
  cat >> "$TEST_MOCK_BIN/install" <<'EOF'
set -u
source "$TEST_TEMP_DIR/apt-interrupt.bash" || exit 99
[[ $# == 8 && "$1" == -m && "$2" == 0644 && "$3" == -o && "$4" == 0 \
  && "$5" == -g && "$6" == 0 ]] || exit 98
source_file="$7" destination="$8"
[[ "$source_file" == "$TMPDIR/zdx-sys-apt-key."* && -f "$source_file" \
  && ! -L "$source_file" && "$destination" == "$APT_ROOT/keyrings/"* \
  && -f "$destination" && ! -L "$destination" ]] || exit 98
apt_interrupted install "${source_file##*/}" && exit "$APT_INTERRUPT_STATUS"
if [[ "${source_file##*/}" == previous ]]; then
  [[ "${APT_RESTORE_STATUS:-0}" == 0 ]] || exit "$APT_RESTORE_STATUS"
elif [[ -n "${APT_INSTALL_CONFLICT:-}" ]]; then
  printf 'administrator keyring\n' > "$destination" || exit 99
  exit "$APT_INSTALL_CONFLICT"
fi
# Like install(1), replace the destination with a new file.
command rm -f -- "$destination" || exit
command cp -- "$source_file" "$destination" || exit
command chmod -- 0644 "$destination"
EOF
  chmod -- 700 "$TEST_MOCK_BIN/apt-key-env" "$TEST_MOCK_BIN/curl" \
    "$TEST_MOCK_BIN/gpg" "$TEST_MOCK_BIN/install"
}

# Gives both keyrings one fixture marker: old-expired or old-valid.
set_apt_keyrings() {
  printf 'fixture %s\n' "$1" > "$APT_GITHUB_KEYRING"
  printf 'fixture %s\n' "$1" > "$APT_HASHICORP_KEYRING"
  chmod -- 644 "$APT_GITHUB_KEYRING" "$APT_HASHICORP_KEYRING"
}

# Runs update-apt against the sandbox layout. The optional argument is Zsh
# code that runs after the suite is loaded and before the command.
run_apt_update() {
  export APT_ZSH_PREAMBLE="${1-}"
  run_zsh '
    export TZ=UTC
    source "$ZSH_CUSTOM/functions/sys-menu.zsh" || exit 98
    _SYS_PRIVILEGE_NONINTERACTIVE=1
    _sys_has_capability() { [[ "$1" == "package:apt" ]]; }
    _sys_update_resolve_trusted_program() {
      case "$1" in
        env) REPLY="$TEST_MOCK_BIN/apt-key-env" ;;
        gpg|curl|install) REPLY="$TEST_MOCK_BIN/$1" ;;
        *) return 1 ;;
      esac
    }
    _sys_run_with_timeout() { shift; "$@"; }
    _sys_apt_plan_blocker() { REPLY=""; }
    # update-apt fixes PATH. Name the test executable at that boundary and
    # fail the test if a bare sudo call ever reaches the shadow function.
    _sys_resolve_privilege_prefix() { reply=("$TEST_MOCK_BIN/sudo" -n); }
    sudo() { return 96; }
    _sys_apt_dpkg_state_clean() { return 0; }
    _sys_apt_report_reboot_requirement() { REPLY=""; }
    _sys_apt_key_layout() {
      reply=("$APT_ROOT/sources.list" "$APT_ROOT/sources.list.d"
        "$EUID" "$APT_ROOT/keyrings")
    }
    eval "$APT_ZSH_PREAMBLE" || exit 97
    update-apt --yes
  '
}

# The privileged install calls recorded by the sudo mock.
apt_install_calls() {
  grep -F -- "$TEST_MOCK_BIN/install " "$MOCK_SUDO_LOG" || true
}

# The private key workspaces that outlived the run.
apt_key_workspaces() {
  local workspace
  for workspace in "$TMPDIR"/zdx-sys-apt-key.*; do
    [[ ! -e "$workspace" ]] || printf '%s\n' "$workspace"
  done
}

@test "sys update settlement: an interrupted key renewal stops the expired-keyring pass" {
  prepare_apt_key_fixture

  local stage interruption
  for stage in download dearmor list install; do
    for interruption in 130 143; do
      export APT_INTERRUPT="$stage:github" APT_INTERRUPT_STATUS="$interruption"
      : > "$APT_LOG"
      : > "$APT_CURL_LOG"
      : > "$MOCK_SUDO_LOG"
      run run_apt_update

      [ "$status" -eq "$interruption" ] || {
        printf 'stage %s status %s: %s\n' "$stage" "$status" "$output" >&2
        false
      }
      # The next repository is not renewed, and no index refresh starts.
      [ "$(cat "$APT_CURL_LOG")" = \
        'https://cli.github.com/packages/githubcli-archive-keyring.gpg' ]
      [ "$(cat "$APT_LOG")" = simulate ]
      [ "$(cat "$APT_GITHUB_KEYRING")" = 'fixture old-expired' ]
      [ "$(cat "$APT_HASHICORP_KEYRING")" = 'fixture old-expired' ]
      [ -z "$(apt_key_workspaces)" ]
    done
  done
}

@test "sys update settlement: an interrupted key renewal stops the reported-key pass" {
  prepare_apt_key_fixture
  set_apt_keyrings old-valid

  local interruption
  for interruption in 130 143; do
    export APT_INTERRUPT="download:github" APT_INTERRUPT_STATUS="$interruption"
    : > "$APT_LOG"
    : > "$APT_CURL_LOG"
    run run_apt_update

    [ "$status" -eq "$interruption" ]
    [ "$(cat "$APT_CURL_LOG")" = \
      'https://cli.github.com/packages/githubcli-archive-keyring.gpg' ]
    # The failed refresh is not retried after the interruption.
    [ "$(cat "$APT_LOG")" = $'simulate\nupdate' ]
    [ -z "$(apt_install_calls)" ]
    [ "$(cat "$APT_GITHUB_KEYRING")" = 'fixture old-valid' ]
    [ "$(cat "$APT_HASHICORP_KEYRING")" = 'fixture old-valid' ]
    [ -z "$(apt_key_workspaces)" ]
  done
}

@test "sys update settlement: an interruption rolls back the key an expired-keyring pass already installed" {
  prepare_apt_key_fixture
  export APT_INTERRUPT="download:hashicorp"

  run run_apt_update

  [ "$status" -eq 130 ]
  # GitHub CLI was renewed first; its key is settled without an index refresh.
  [ "$(cat "$APT_LOG")" = simulate ]
  [ "$(apt_install_calls | wc -l)" -eq 2 ]
  [[ "$(apt_install_calls | sed -n 2p)" == *"/1/previous $APT_GITHUB_KEYRING" ]]
  [ "$(cat "$APT_GITHUB_KEYRING")" = 'fixture old-expired' ]
  [ "$(cat "$APT_HASHICORP_KEYRING")" = 'fixture old-expired' ]
  [[ "$output" != *"Renewed the"* ]]
  [ -z "$(apt_key_workspaces)" ]
}

@test "sys update settlement: an interruption rolls back the key a reported-key pass already installed" {
  prepare_apt_key_fixture
  set_apt_keyrings old-valid
  export APT_INTERRUPT="download:hashicorp"

  run run_apt_update

  [ "$status" -eq 130 ]
  [ "$(cat "$APT_LOG")" = $'simulate\nupdate' ]
  [ "$(apt_install_calls | wc -l)" -eq 2 ]
  [[ "$(apt_install_calls | sed -n 2p)" == *"/1/previous $APT_GITHUB_KEYRING" ]]
  [ "$(cat "$APT_GITHUB_KEYRING")" = 'fixture old-valid' ]
  [ "$(cat "$APT_HASHICORP_KEYRING")" = 'fixture old-valid' ]
  [[ "$output" != *"Renewed the"* ]]
  [ -z "$(apt_key_workspaces)" ]
}

@test "sys update settlement: an interrupted keyring inspection is not read as an unexpired key" {
  prepare_apt_key_fixture

  local interruption
  for interruption in 130 143; do
    export APT_INTERRUPT="inventory:github" APT_INTERRUPT_STATUS="$interruption"
    : > "$APT_LOG"
    : > "$APT_CURL_LOG"
    run run_apt_update

    [ "$status" -eq "$interruption" ]
    [ ! -s "$APT_CURL_LOG" ]
    [ -z "$(apt_install_calls)" ]
    run grep -Fx -- update "$APT_LOG"
    [ "$status" -eq 1 ]
    [ -z "$(apt_key_workspaces)" ]
  done
}

# One known repository whose expired key ZDX renews, and an index refresh that
# ends with a status after an administrator replaced the installed keyring.
# Usage: prepare_replaced_keyring_case <new-file|in-place|same-bytes|''>
prepare_replaced_keyring_case() {
  prepare_apt_key_fixture
  rm -- "$APT_ROOT/sources.list.d/hashicorp.list" "$APT_HASHICORP_KEYRING"
  cat > "$APT_FAILURE_FILE" <<'EOF'
Err:2 https://cli.github.com/packages stable InRelease
  The following signatures couldn't be verified because the public key is not available: NO_PUBKEY 5612B36462313325
W: GPG error: https://cli.github.com/packages stable InRelease: The following signatures couldn't be verified because the public key is not available: NO_PUBKEY 5612B36462313325
E: The repository 'https://cli.github.com/packages stable InRelease' is not signed.
EOF
  export APT_REPLACE_KEYRING="$1"
}

assert_replaced_keyring_preserved() {
  local expected_status="$1" workspace
  [ "$status" -eq "$expected_status" ] || {
    printf 'status %s: %s\n' "$status" "$output" >&2
    false
  }
  # Only ZDX's own installation ran: nothing was written over the keyring.
  [ "$(apt_install_calls | wc -l)" -eq 1 ]
  [ "$(cat "$APT_GITHUB_KEYRING")" = 'administrator keyring' ]
  workspace=$(apt_key_workspaces)
  [ -n "$workspace" ]
  [ "$(cat "$workspace/1/previous")" = 'fixture old-expired' ]
  [[ "$output" == *"The GitHub CLI keyring is no longer the file ZDX installed, so ZDX did not restore the previous keyring; its copy is kept at $workspace/1/previous."* ]]
  [[ "$output" == *"The private key workspace is kept for recovery: $workspace"* ]]
  [[ "$output" != *"the previous keyring was restored"* ]]
  [[ "$output" != *"Renewed the"* ]]
}

@test "sys update settlement: a keyring replaced after the renewal survives a failed refresh" {
  prepare_replaced_keyring_case new-file

  run run_apt_update

  assert_replaced_keyring_preserved 1
  [[ "$output" == *"ZDX could not renew it: APT still could not verify it with the key from its publisher, and its keyring changed after ZDX installed that key, so ZDX did not restore the previous keyring."* ]]
}

@test "sys update settlement: a keyring or consumer change during the download prevents installation" {
  prepare_replaced_keyring_case ''
  local change
  for change in contents identity mode consumer; do
    export APT_DOWNLOAD_CHANGE="$change"
    printf 'fixture old-expired\n' > "$APT_GITHUB_KEYRING"
    chmod -- 644 "$APT_GITHUB_KEYRING"
    : > "$APT_CURL_LOG"
    run run_apt_update '
      functions[_fixture_download]=$functions[_sys_apt_key_download]
      _sys_apt_key_download() {
        _fixture_download "$@" || return $?
        case "$APT_DOWNLOAD_CHANGE" in
          contents) print -r -- "administrator keyring" >| "$APT_GITHUB_KEYRING" ;;
          identity)
            command cp -p -- "$APT_GITHUB_KEYRING" "$APT_GITHUB_KEYRING.new" || return 98
            command mv -f -- "$APT_GITHUB_KEYRING.new" "$APT_GITHUB_KEYRING"
            ;;
          mode) command chmod -- 600 "$APT_GITHUB_KEYRING" ;;
          consumer)
            print -r -- "deb [signed-by=$APT_GITHUB_KEYRING] https://other.invalid stable main" \
              >| "$APT_ROOT/sources.list.d/other.list"
            ;;
        esac
      }
    '
    [ "$status" -eq 1 ]
    [ -s "$APT_CURL_LOG" ]
    [ -z "$(apt_install_calls)" ]
    [[ "$output" == *"the keyring or its repositories changed or could not be revalidated"* ]]
    [ -z "$(apt_key_workspaces)" ]
    if [[ "$change" == contents ]]; then
      [ "$(cat "$APT_GITHUB_KEYRING")" = "administrator keyring" ]
    fi
  done
}

@test "sys update settlement: an unsuccessful install never rolls back an unverified replacement" {
  prepare_replaced_keyring_case ''
  local failure workspace
  for failure in 1 130 143; do
    export APT_INSTALL_CONFLICT="$failure"
    : > "$MOCK_SUDO_LOG"
    printf 'fixture old-expired\n' > "$APT_GITHUB_KEYRING"
    run run_apt_update
    [ "$status" -eq "$failure" ]
    [ "$(apt_install_calls | wc -l)" -eq 1 ]
    [ "$(cat "$APT_GITHUB_KEYRING")" = "administrator keyring" ]
    workspace=$(apt_key_workspaces)
    [ -n "$workspace" ]
    [ "$(cat "$workspace/1/previous")" = "fixture old-expired" ]
    [[ "$output" == *"The previous keyring is kept at $workspace/1/previous."* ]]
    [[ "$output" != *"the previous keyring was restored"* ]]
    mv -- "$workspace" "$TEST_TEMP_DIR/preserved-install-$failure"
  done
}

@test "sys update settlement: a failed or interrupted restore keeps the backup and the failure status" {
  prepare_replaced_keyring_case ''
  local failure workspace
  for failure in 1 130 143; do
    export APT_RESTORE_STATUS="$failure"
    : > "$MOCK_SUDO_LOG"
    : > "$APT_LOG"
    printf 'fixture old-expired\n' > "$APT_GITHUB_KEYRING"
    run run_apt_update
    [ "$status" -eq "$failure" ]
    [ "$(apt_install_calls | wc -l)" -eq 2 ]
    [ "$(cat "$APT_LOG")" = $'simulate\nupdate' ]
    workspace=$(apt_key_workspaces)
    [ -n "$workspace" ]
    [ "$(cat "$workspace/1/previous")" = "fixture old-expired" ]
    [[ "$output" == *"Could not restore the previous GitHub CLI keyring"* ]]
    [[ "$output" != *"ZDX restored the previous keyring"* ]]
    [[ "$output" != *"the previous keyring was restored"* ]]
    mv -- "$workspace" "$TEST_TEMP_DIR/preserved-restore-$failure"
  done
}

@test "sys update settlement: a keyring rewritten in place after the renewal survives a failed refresh" {
  prepare_replaced_keyring_case in-place

  run run_apt_update

  assert_replaced_keyring_preserved 1
}

@test "sys update settlement: an identical copy that replaced the renewed keyring is not rolled back" {
  prepare_replaced_keyring_case same-bytes

  run run_apt_update

  # The bytes are the ones ZDX installed, but the file is not: identity and
  # digest are both required.
  [ "$status" -eq 1 ]
  [ "$(apt_install_calls | wc -l)" -eq 1 ]
  [ "$(cat "$APT_GITHUB_KEYRING")" = $'binary\nold-expired new-key' ]
  local workspace
  workspace=$(apt_key_workspaces)
  [ -n "$workspace" ]
  [ "$(cat "$workspace/1/previous")" = 'fixture old-expired' ]
  [[ "$output" == *"The GitHub CLI keyring is no longer the file ZDX installed, so ZDX did not restore the previous keyring; its copy is kept at $workspace/1/previous."* ]]
}

@test "sys update settlement: a keyring replaced after the renewal survives an interrupted refresh" {
  prepare_replaced_keyring_case new-file

  local interruption
  for interruption in 130 143; do
    export APT_UPDATE_STATUS="$interruption"
    printf 'fixture old-expired\n' > "$APT_GITHUB_KEYRING"
    : > "$MOCK_SUDO_LOG"
    rm -rf -- "$TMPDIR"/zdx-sys-apt-key.*

    run run_apt_update

    assert_replaced_keyring_preserved "$interruption"
  done
}

@test "sys update settlement: an unchanged renewed keyring is still rolled back" {
  prepare_replaced_keyring_case ''

  local refresh_status expected_status
  for refresh_status in 100 130 143; do
    expected_status="$refresh_status"
    [[ "$refresh_status" != 100 ]] || expected_status=1
    export APT_UPDATE_STATUS="$refresh_status"
    : > "$MOCK_SUDO_LOG"
    run run_apt_update

    [ "$status" -eq "$expected_status" ]
    [ "$(apt_install_calls | wc -l)" -eq 2 ]
    [[ "$(apt_install_calls | sed -n 2p)" == *"/1/previous $APT_GITHUB_KEYRING" ]]
    [ "$(cat "$APT_GITHUB_KEYRING")" = 'fixture old-expired' ]
    [[ "$output" == *"APT still cannot verify GitHub CLI with the downloaded key; the previous keyring was restored."* ]]
    [ -z "$(apt_key_workspaces)" ]
  done
}

@test "sys update settlement: a renewal is refused before installation when the key cannot be checksummed" {
  prepare_replaced_keyring_case ''

  run run_apt_update '
    functions[_settlement_tool_program]=$functions[_sys_tool_program]
    _sys_tool_program() {
      [[ "$1" != sha256sum && "$1" != shasum ]] || return 1
      _settlement_tool_program "$@"
    }
  '

  [ "$status" -eq 1 ]
  [ -z "$(apt_install_calls)" ]
  [ "$(cat "$APT_GITHUB_KEYRING")" = 'fixture old-expired' ]
  [[ "$output" == *"The GitHub CLI key was not renewed: the checksum of the current keyring could not be computed."* ]]
  [ -z "$(apt_key_workspaces)" ]
}

@test "sys update settlement: a pending key without a recorded installation is never rolled back" {
  prepare_apt_key_fixture
  export APT_RECORDED_BACKUP="$TMPDIR/zdx-sys-apt-key.record/previous"
  mkdir -p "${APT_RECORDED_BACKUP%/*}"
  printf 'fixture old-expired\n' > "$APT_RECORDED_BACKUP"
  printf 'administrator keyring\n' > "$APT_GITHUB_KEYRING"

  run run_zsh '
    source "$ZSH_CUSTOM/functions/sys-menu.zsh" || exit 98
    # Name the test executable and fail the test if a bare sudo call ever
    # reaches the shadow function.
    sudo() { return 96; }
    local -a privilege_prefix=("$TEST_MOCK_BIN/sudo" -n) apt_key_renewed=()
    local -A apt_key_context=(install "$TEST_MOCK_BIN/install") apt_key_outcomes=()
    local tab=$'"'"'\t'"'"'
    local -a apt_key_pending=(
      "GitHub CLI${tab}$APT_GITHUB_KEYRING${tab}$APT_RECORDED_BACKUP${tab}0644${tab}7F38BBB59D064DBCB3D84D725612B36462313325${tab}https://cli.github.com/packages stable"
    )
    _sys_apt_key_settle 130 ""
    (( ${#apt_key_pending} == 0 )) || return 91
    [[ "${apt_key_context[keep]-}" == 1 ]] || return 92
  '

  [ "$status" -eq 0 ] || { printf '%s\n' "$output" >&2; false; }
  [ -z "$(apt_install_calls)" ]
  [ "$(cat "$APT_GITHUB_KEYRING")" = 'administrator keyring' ]
  [ "$(cat "$APT_RECORDED_BACKUP")" = 'fixture old-expired' ]
  [[ "$output" == *"ZDX could not confirm that the GitHub CLI keyring is still the file it installed, so it did not restore the previous keyring; its copy is kept at $APT_RECORDED_BACKUP."* ]]
}

@test "sys update settlement: a renewed keyring that cannot be read again is not rolled back" {
  prepare_replaced_keyring_case ''

  # The digest tool answers for the staged key and is gone at rollback time.
  run run_apt_update '
    functions[_settlement_tool_program]=$functions[_sys_tool_program]
    _sys_tool_program() {
      if [[ "$1" == sha256sum || "$1" == shasum ]]; then
        [[ "$(<"$APT_LOG")" != *update* ]] || return 1
      fi
      _settlement_tool_program "$@"
    }
  '

  [ "$status" -eq 1 ] || { printf '%s\n' "$output" >&2; false; }
  [ "$(apt_install_calls | wc -l)" -eq 1 ]
  [ "$(cat "$APT_GITHUB_KEYRING")" = $'binary\nold-expired new-key' ]
  local workspace
  workspace=$(apt_key_workspaces)
  [ -n "$workspace" ]
  [ "$(cat "$workspace/1/previous")" = 'fixture old-expired' ]
  [[ "$output" == *"ZDX could not confirm that the GitHub CLI keyring is still the file it installed, so it did not restore the previous keyring; its copy is kept at $workspace/1/previous."* ]]
  [[ "$output" == *"ZDX could not renew it: APT still could not verify it with the key from its publisher, and ZDX could not confirm that its keyring is still the file it installed, so ZDX did not restore the previous keyring."* ]]
  [[ "$output" == *"The private key workspace is kept for recovery: $workspace"* ]]
  [[ "$output" != *"the previous keyring was restored"* ]]
}

# --- Aggregate lock path ---------------------------------------------------------
# A HOME reached through a symbolic link, as macOS does with /var and immutable
# Linux distributions do with /home. The alias is owned by the test user, and a
# zstat wrapper reports one exact path as owned by another UID.

prepare_aliased_home() {
  export LOCK_PHYSICAL="$TEST_TEMP_DIR/physical"
  mkdir -m 755 "$LOCK_PHYSICAL"
  mkdir -m 700 "$LOCK_PHYSICAL/home"
  ln -s "$LOCK_PHYSICAL" "$TEST_TEMP_DIR/alias"
  LOCK_CANONICAL_HOME=$(cd -P "$LOCK_PHYSICAL/home" && pwd -P)
  export LOCK_CANONICAL_HOME
  export LOCK_ALIAS="$TEST_TEMP_DIR/alias"
  export LOCK_PROBE="$TEST_TEMP_DIR/lock-probe.zsh"
  cat > "$LOCK_PROBE" <<'ZSH'
source "$SETTLE_CONTEXT" || return $?
zmodload -F zsh/stat b:zstat || return 91

# Reports <path> as owned by the filesystem root, or with "foreign" by a UID
# that is neither the filesystem root nor the current user.
_lock_fake_owner() {
  local -A root_state=()
  builtin zstat -LH root_state -- / || return 92
  typeset -g LOCK_FAKE_PATH="$1"
  typeset -gi LOCK_FAKE_UID=${root_state[uid]}
  if [[ "${2-}" == foreign ]]; then
    LOCK_FAKE_UID=$(( EUID + 4242 ))
    (( LOCK_FAKE_UID != root_state[uid] )) || (( ++LOCK_FAKE_UID ))
  fi
  zstat() {
    builtin zstat "$@" || return
    local array_name="" argument="" previous=""
    for argument in "$@"; do
      [[ "$previous" == -*H ]] && array_name="$argument"
      previous="$argument"
    done
    [[ -n "$array_name" && "${@[-1]}" == "$LOCK_FAKE_PATH" ]] || return 0
    local -A observed=("${(@kvP)array_name}")
    observed[uid]=$LOCK_FAKE_UID
    set -A "$array_name" "${(@kv)observed}"
  }
}

# Prints "<label>=<lock path>" for a HOME, or "<label>=refused".
_lock_probe() {
  local label="$1"
  HOME="$2"
  REPLY=""
  if _sys_update_lock_path 2>/dev/null && [[ -n "$REPLY" ]]; then
    print -r -- "$label=$REPLY"
  else
    print -r -- "$label=refused"
  fi
}
ZSH
}

@test "sys update settlement: the aggregate lock resolves a HOME behind a root-owned system alias" {
  prepare_aliased_home

  run run_zsh '
    source "$LOCK_PROBE" || return $?
    _lock_fake_owner "$LOCK_ALIAS" || return $?
    HOME="$LOCK_ALIAS/home"
    _sys_update_lock_path || return $?
    local lock_path="$REPLY"
    print -r -- "path:$lock_path"
    _sys_update_acquire_lock "$lock_path" || return $?
    local lock_fd="$REPLY"
    print -r -- "held:$_SYS_UPDATE_LOCK_HELD"
    _sys_update_release_lock "$lock_fd" || return $?
    print -r -- "released:$_SYS_UPDATE_LOCK_HELD"
  '

  [ "$status" -eq 0 ] || { printf '%s\n' "$output" >&2; false; }
  [ "$output" = "path:$LOCK_CANONICAL_HOME/.zdx-update-system.lock"$'\nheld:1\nreleased:0' ]
  [ -f "$LOCK_CANONICAL_HOME/.zdx-update-system.lock" ]
  [ "$(file_mode "$LOCK_CANONICAL_HOME/.zdx-update-system.lock")" = 600 ]
}

@test "sys update settlement: the aggregate plan runs with a HOME behind a root-owned system alias" {
  prepare_aliased_home

  run run_zsh '
    source "$LOCK_PROBE" || return $?
    _lock_fake_owner "$LOCK_ALIAS" || return $?
    _sys_step_applies() { [[ "$1" == "update-uv-system" ]]; }
    update-uv-system() { print -r -- "step:update-uv-system" >> "$SETTLE_LOG"; }
    HOME="$LOCK_ALIAS/home"

    update-system --yes --safe-only
  '

  [ "$status" -eq 0 ] || { printf '%s\n' "$output" >&2; false; }
  [ "$(cat "$SETTLE_LOG")" = 'step:update-uv-system' ]
  [[ "$output" != *"No owner-controlled directory is available"* ]]
  [ -f "$LOCK_CANONICAL_HOME/.zdx-update-system.lock" ]
}

@test "sys update settlement: the aggregate lock accepts every alias the trusted resolver accepts and no other" {
  (( EUID != 0 )) || skip "root owns every alias it creates"
  prepare_aliased_home
  # A HOME that is itself a link owned by the user.
  ln -s "$LOCK_PHYSICAL/home" "$TEST_TEMP_DIR/home-link"
  # An owned alias inside a directory that another user can write.
  use_test_accounts shared
  mkdir -m 770 "$TEST_TEMP_DIR/shared"
  ln -s "$LOCK_PHYSICAL" "$TEST_TEMP_DIR/shared/alias"
  # A canonical HOME that another user can write.
  mkdir -m 770 "$LOCK_PHYSICAL/open-home"

  run run_zsh '
    source "$LOCK_PROBE" || return $?
    _lock_probe canonical "$LOCK_CANONICAL_HOME"
    _lock_probe owned-alias "$LOCK_ALIAS/home"
    _lock_probe trailing-slash "$LOCK_ALIAS/home/"
    _lock_probe owned-final-link "$TEST_TEMP_DIR/home-link"
    _lock_probe shared-alias "$TEST_TEMP_DIR/shared/alias/home"
    _lock_probe open-home "$LOCK_ALIAS/open-home"
    _lock_probe missing-home "$LOCK_ALIAS/absent"
    _lock_fake_owner "$LOCK_ALIAS" foreign || return $?
    _lock_probe foreign-alias "$LOCK_ALIAS/home"
    _lock_fake_owner "$TEST_TEMP_DIR/home-link" || return $?
    _lock_probe system-final-link "$TEST_TEMP_DIR/home-link"
  '

  [ "$status" -eq 0 ] || { printf '%s\n' "$output" >&2; false; }
  local lock="$LOCK_CANONICAL_HOME/.zdx-update-system.lock"
  [ "$output" = "canonical=$lock
owned-alias=$lock
trailing-slash=$lock
owned-final-link=refused
shared-alias=refused
open-home=refused
missing-home=refused
foreign-alias=refused
system-final-link=$lock" ]
}

# --- Native package backends ---------------------------------------------------
# The registry grants direct root, so no sudo is involved. The backend answers
# its plan query with one pending package and accepts only its exact update
# argv; every call is logged.

write_native_backend() {
  printf '#!%s\n' "$BASH" > "$TEST_MOCK_BIN/$1"
  cat >> "$TEST_MOCK_BIN/$1" <<'MOCK'
call="${0##*/} $*"
printf '%s\n' "$call" >> "$SETTLE_LOG"
case "$call" in
  'dnf --setopt=exit_on_lock=True --setopt=retries=1 -q check-update')
    printf '%s\n' 'zdx-example.x86_64 1.1 updates'
    exit 100
    ;;
  'zypper --non-interactive list-updates')
    printf '%s\n' 'v | updates | zdx-example | 1.0 | 1.1 | x86_64'
    exit 100
    ;;
  'dnf --setopt=exit_on_lock=True --setopt=retries=1 -y upgrade --refresh' \
    | 'zypper --non-interactive refresh' \
    | 'zypper --non-interactive update -y')
    exit 0
    ;;
esac
exit 98
MOCK
  chmod -- 700 "$TEST_MOCK_BIN/$1"
}

@test "sys update settlement: a DNF4 update warns that download retries cannot be zero" {
  export SETTLE_PACKAGE_MANAGER=dnf SETTLE_PRIVILEGE=direct
  write_native_backend dnf

  # stdout is discarded: the warning must reach stderr.
  run run_zsh '
    source "$SETTLE_CONTEXT" || return $?
    _sys_step_applies() { [[ "$1" == "_sys_update_platform_packages" ]]; }
    _sys_dnf_resolve_trusted_program() {
      [[ "$1" == dnf ]] || return 97
      REPLY="$TEST_MOCK_BIN/dnf"
    }
    _sys_dnf_major_version() {
      [[ "$1" == "$TEST_MOCK_BIN/dnf" ]] || return 97
      REPLY=4
    }
    update-system --yes 2>&1 >/dev/null
  '

  [ "$status" -eq 0 ] || { printf '%s\n' "$output" >&2; false; }
  [[ "$output" == *"DNF4 cannot represent zero download retries; retries=1 is its minimum finite policy."* ]]
  [ "$(cat "$SETTLE_LOG")" = $'dnf --setopt=exit_on_lock=True --setopt=retries=1 -q check-update\ndnf --setopt=exit_on_lock=True --setopt=retries=1 -y upgrade --refresh' ]
}

@test "sys update settlement: a Zypper update warns that its media-error retries cannot be disabled" {
  export SETTLE_PACKAGE_MANAGER=zypper SETTLE_PRIVILEGE=direct
  write_native_backend zypper

  # stdout is discarded: the warning must reach stderr.
  run run_zsh '
    source "$SETTLE_CONTEXT" || return $?
    _sys_step_applies() { [[ "$1" == "_sys_update_platform_packages" ]]; }
    update-system --yes 2>&1 >/dev/null
  '

  [ "$status" -eq 0 ] || { printf '%s\n' "$output" >&2; false; }
  [[ "$output" == *"Zypper has no supported zero-retry override for its internal soft media-error policy."* ]]
  [ "$(cat "$SETTLE_LOG")" = $'zypper --non-interactive list-updates\nzypper --non-interactive refresh\nzypper --non-interactive update -y' ]
}

# --- Command help ----------------------------------------------------------------

@test "sys update settlement: the update-system help describes --verbose for the whole run" {
  run run_zsh '
    source "$SETTLE_CONTEXT" || return $?
    update-system --help 2>&1 >/dev/null
  '

  [ "$status" -eq 0 ]
  # The description may wrap, so whitespace runs are compared as one space.
  local flattened
  flattened=$(printf '%s\n' "$output" | tr -s '[:space:]' ' ')
  [[ "$flattened" == *"-v, --verbose Stream tool output live and show additional detail for this run."* ]]
  [[ "$output" != *"APT invocations"* ]]
}

@test "sys update settlement: a Turkish locale names upgraded packages spelled with i" {
  use_zsh_locale tr_TR
  write_stateful_brew
  printf '%s\n' sqlite > "$HOME/brew-outdated"
  printf '%s\n' 'sqlite 3.45.0' > "$HOME/brew-versions"
  printf '%s\n' 'sqlite 3.45.1' > "$HOME/brew-versions.next"

  run run_zsh "$TEST_ZSH_LOCALE"'
    source "$SETTLE_CONTEXT" || return $?
    local -a reply=()
    _sys_step_exec update-brew --yes
    print -r -- "outcome:${reply[1]}|${reply[2]}"
  '
  [ "$status" -eq 0 ]
  [[ "$output" == *"outcome:updated|1 package upgraded (sqlite)"* ]]
}
