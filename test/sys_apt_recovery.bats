#!/usr/bin/env bats
# shellcheck disable=SC2016,SC2030,SC2031

setup() {
  load test_helper
  export APT_RECOVERY_LOG="$TEST_TEMP_DIR/apt-recovery.log"
  export APT_SIMULATION_STATUS=0
  export APT_TRANSIENT_INDEX_ERROR=0
  export APT_DIRTY_STATE=0
  : > "$APT_RECOVERY_LOG"
  cat > "$TEST_MOCK_BIN/apt-recovery-env" <<'EOF'
#!/usr/bin/env bash
set -u
[[ "${1:-}" == -i ]] || exit 97
shift
while [[ "${1:-}" == *=* ]]; do shift; done
[[ "${1:-}" == apt-get ]] || exit 97
shift
if IFS= read -r unexpected_input; then exit 98; fi
if [[ " $* " == *" -s "* ]]; then
  printf 'simulate\n' >> "$APT_RECOVERY_LOG"
  if [[ "$APT_SIMULATION_STATUS" != 0 ]]; then
    printf 'E: The cached package lists could not be read.\n' >&2
    exit "$APT_SIMULATION_STATUS"
  fi
  printf 'Inst example [1.0] (1.1 stable [amd64])\n'
  exit 0
fi
case " $* " in
  *" update "*)
    printf 'update\n' >> "$APT_RECOVERY_LOG"
    [[ "${APT_INTERRUPT_PHASE:-}" != update ]] || exit "$APT_INTERRUPT_STATUS"
    if [[ -n "${APT_INDEX_FAILURE_FILE:-}" ]]; then
      cat "$APT_INDEX_FAILURE_FILE"
      exit 100
    fi
    if [[ "$APT_TRANSIENT_INDEX_ERROR" == 1 ]]; then
      printf 'W: Some index files failed to download. They have been ignored, or old ones used instead.\n' >&2
      [[ " $* " == *" --error-on=any "* ]] && exit 100
    fi
    ;;
  *" full-upgrade "*)
    printf 'full-upgrade\n' >> "$APT_RECOVERY_LOG"
    [[ "${APT_INTERRUPT_PHASE:-}" != full-upgrade ]] || exit "$APT_INTERRUPT_STATUS"
    [[ -z "${APT_UPGRADE_SUMMARY:-}" ]] || printf '%s\n' "$APT_UPGRADE_SUMMARY"
    ;;
  *" autoremove "*)
    printf 'autoremove\n' >> "$APT_RECOVERY_LOG"
    [[ "${APT_INTERRUPT_PHASE:-}" != autoremove ]] || exit "$APT_INTERRUPT_STATUS"
    [[ -z "${APT_AUTOREMOVE_SUMMARY:-}" ]] \
      || printf '%s\n' "$APT_AUTOREMOVE_SUMMARY"
    ;;
  *) exit 97 ;;
esac
exit 0
EOF
  chmod -- 700 "$TEST_MOCK_BIN/apt-recovery-env"
}

teardown() {
  cleanup_sandbox
}

run_apt_recovery_zsh() {
  run_zsh '
    source "$TEST_SUITE_ROOT/functions/sys-menu.zsh" || exit
    _SYS_PRIVILEGE_NONINTERACTIVE=1
    _sys_has_capability() { [[ "$1" == "package:apt" ]]; }
    _sys_update_resolve_trusted_program() {
      [[ "${APT_UNSAFE_ENV:-0}" == 0 && "$1" == env ]] || return 1
      REPLY="$TEST_MOCK_BIN/apt-recovery-env"
    }
    _sys_run_with_timeout() { shift; "$@"; }
    _sys_apt_plan_blocker() {
      REPLY="${APT_AUTOMATIC_FINGERPRINT:-}"
      return "${APT_INVALID_PLAN_STATUS:-0}"
    }
    _sys_apt_unattended_fingerprint_matches() {
      [[ -n "${APT_AUTOMATIC_FINGERPRINT:-}" && "$1" == "$APT_AUTOMATIC_FINGERPRINT" ]]
    }
    _sys_apt_request_automatic_yield() {
      print -r -- yield >> "$APT_RECOVERY_LOG"
      return "${APT_INTERRUPT_STATUS:-98}"
    }
    if [[ "${APT_INTERRUPT_PHASE:-}" == authenticate ]]; then
      _SYS_PRIVILEGE_NONINTERACTIVE=0
      _sys_update_preauthenticate() {
        print -r -- sudo >> "$APT_RECOVERY_LOG"
        return "$APT_INTERRUPT_STATUS"
      }
    fi
    _sys_resolve_privilege_prefix() { reply=(); }
    _sys_apt_dpkg_state_clean() {
      print -r -- "audit:${1:-before}" >> "$APT_RECOVERY_LOG"
      [[ "${APT_INTERRUPT_PHASE:-}" != "audit:${1:-before}" ]] || return "$APT_INTERRUPT_STATUS"
      if [[ "$APT_DIRTY_STATE" == 1 ]]; then
        _sys_error "dpkg has an unfinished transaction."
        return 1
      fi
    }
    _sys_apt_report_reboot_requirement() {
      print -r -- "reboot-report" >> "$APT_RECOVERY_LOG"
    }
    # Hermetic APT sources and keyrings: the host /etc/apt is never read.
    _sys_apt_key_layout() {
      reply=("$TEST_TEMP_DIR/apt/sources.list"
        "$TEST_TEMP_DIR/apt/sources.list.d" "$EUID" "$TEST_TEMP_DIR/apt/keyrings")
    }
    update-apt ${=APT_RECOVERY_OPTIONS:---yes}
  '
}

@test "sys APT recovery: interrupted direct authentication stops before preparing a transaction" {
  (( EUID != 0 )) || skip "direct root does not request sudo"
  export APT_INTERRUPT_PHASE=authenticate
  local interruption
  for interruption in 130 143; do
    export APT_INTERRUPT_STATUS="$interruption"
    : > "$APT_RECOVERY_LOG"
    run run_apt_recovery_zsh
    [ "$status" -eq "$interruption" ]
    [ "$(cat "$APT_RECOVERY_LOG")" = $'simulate\nsudo' ]
    [ ! -s "$MOCK_SUDO_LOG" ]
  done
}

@test "sys APT recovery: an interrupted cooperative stop prevents the native attempt" {
  export APT_AUTOMATIC_FINGERPRINT=$'unattended-upgrade\t4242\t0\t998877\tunattended-upgr\tapt-daily.service\t/usr/bin/unattended-upgrade'
  local interruption
  for interruption in 130 143; do
    export APT_INTERRUPT_STATUS="$interruption"
    : > "$APT_RECOVERY_LOG"
    run run_apt_recovery_zsh
    [ "$status" -eq "$interruption" ]
    [ "$(cat "$APT_RECOVERY_LOG")" = $'simulate\naudit:before\nyield' ]
    [[ "$output" != *"will still make its single native"* ]]
    [ ! -s "$MOCK_SUDO_LOG" ]
  done
}

@test "sys APT recovery: each phase preserves interruption and audits every started transaction" {
  local interruption phase expected
  for interruption in 130 143; do
    for phase in audit:before update full-upgrade autoremove audit:after; do
      export APT_INTERRUPT_PHASE="$phase" APT_INTERRUPT_STATUS="$interruption"
      : > "$APT_RECOVERY_LOG"
      run run_apt_recovery_zsh
      [ "$status" -eq "$interruption" ] || { printf '%s\n' "$phase: $output" >&2; false; }
      expected=$'simulate\naudit:before'
      if [[ "$phase" != audit:before ]]; then
        expected+=$'\nupdate'
        if [[ "$phase" != update ]]; then expected+=$'\nfull-upgrade'; fi
        if [[ "$phase" == autoremove || "$phase" == audit:after ]]; then expected+=$'\nautoremove'; fi
        expected+=$'\naudit:after'
        if [[ "$phase" != audit:after ]]; then expected+=$'\nreboot-report'; fi
        [[ "$output" == *"APT update interrupted (status $interruption)."* ]]
      fi
      [ "$(cat "$APT_RECOVERY_LOG")" = "$expected" ]
      [[ "$output" != *"APT index update failed"* ]]
      [[ "$output" != *"APT update plan completed"* ]]
      [ ! -s "$MOCK_SUDO_LOG" ]
    done
  done
}

@test "sys APT recovery: an advisory simulation failure still permits one authorized refresh" {
  export APT_SIMULATION_STATUS=100
  run run_apt_recovery_zsh

  [ "$status" -eq 0 ]
  [[ "$output" == *"advisory APT snapshot"* ]]
  [[ "$output" == *"APT update plan completed"* ]]
  [ "$(cat "$APT_RECOVERY_LOG")" = $'simulate\naudit:before\nupdate\nfull-upgrade\nautoremove\naudit:after\nreboot-report' ]
  [ ! -s "$MOCK_SUDO_LOG" ]
}

@test "sys APT recovery: a timed out preview can recover without retrying the preview" {
  export APT_SIMULATION_STATUS=124
  run run_apt_recovery_zsh

  [ "$status" -eq 0 ]
  [ "$(grep -c '^simulate$' "$APT_RECOVERY_LOG")" -eq 1 ]
  [ "$(grep -c '^update$' "$APT_RECOVERY_LOG")" -eq 1 ]
}

@test "sys APT recovery: an unsuccessful dry run never starts a refresh" {
  export APT_SIMULATION_STATUS=100
  export APT_RECOVERY_OPTIONS="--dry-run --yes"
  run run_apt_recovery_zsh

  [ "$status" -eq 1 ]
  [[ "$output" != *"Dry run complete"* ]]
  [ "$(cat "$APT_RECOVERY_LOG")" = "simulate" ]
}

@test "sys APT recovery: transient index errors cannot produce a successful upgrade" {
  export APT_TRANSIENT_INDEX_ERROR=1
  run run_apt_recovery_zsh

  [ "$status" -eq 1 ]
  [[ "$output" == *"APT index update failed"* ]]
  [[ "$output" != *"APT update plan completed"* ]]
  [ "$(cat "$APT_RECOVERY_LOG")" = $'simulate\naudit:before\nupdate\naudit:after\nreboot-report' ]
}

@test "sys APT recovery: recovering a preview still requires explicit authorization" {
  export APT_SIMULATION_STATUS=100
  export APT_RECOVERY_OPTIONS="--verbose"
  run run_apt_recovery_zsh

  [ "$status" -eq 1 ]
  [[ "$output" == *"Non-interactive APT updates require --yes"* ]]
  [ "$(cat "$APT_RECOVERY_LOG")" = "simulate" ]
}

@test "sys APT recovery: invalid configuration and dirty dpkg still prevent mutation" {
  export APT_SIMULATION_STATUS=100
  export APT_INVALID_PLAN_STATUS=2
  run run_apt_recovery_zsh
  [ "$status" -eq 2 ]
  [ "$(cat "$APT_RECOVERY_LOG")" = "simulate" ]

  export APT_INVALID_PLAN_STATUS=0
  export APT_DIRTY_STATE=1
  : > "$APT_RECOVERY_LOG"
  run run_apt_recovery_zsh
  [ "$status" -eq 1 ]
  [[ "$output" == *"dpkg has an unfinished transaction"* ]]
  [ "$(cat "$APT_RECOVERY_LOG")" = $'simulate\naudit:before' ]
}

@test "sys APT recovery: an untrusted runner cannot enter the advisory fallback" {
  export APT_UNSAFE_ENV=1
  run run_apt_recovery_zsh

  [ "$status" -eq 1 ]
  [[ "$output" == *"trusted root-owned env program"* ]]
  [ ! -s "$APT_RECOVERY_LOG" ]
}

@test "sys APT recovery: a failed index refresh names each repository problem" {
  export APT_INDEX_FAILURE_FILE="$TEST_TEMP_DIR/apt-update.out"
  cat > "$APT_INDEX_FAILURE_FILE" <<'EOF'
Hit:1 http://archive.ubuntu.com/ubuntu noble InRelease
Get:2 https://cli.github.com/packages stable InRelease [3917 B]
Err:2 https://cli.github.com/packages stable InRelease
  The following signatures couldn't be verified because the public key is not available: NO_PUBKEY 5612B36462313325
Err:6 https://user:secret@private.example/apt focal InRelease
  Could not resolve 'private.example'
Reading package lists... Done
W: An error occurred during the signature verification. The repository is not updated and the previous index files will be used. GPG error: https://cli.github.com/packages stable InRelease: The following signatures couldn't be verified because the public key is not available: NO_PUBKEY 5612B36462313325
E: Failed to fetch https://cli.github.com/packages/dists/stable/InRelease  The following signatures couldn't be verified because the public key is not available: NO_PUBKEY 5612B36462313325
E: Some index files failed to download. They have been ignored, or old ones used instead.
EOF
  run run_apt_recovery_zsh

  [ "$status" -eq 1 ]
  # APT's own output stays visible; the diagnosis reads a bounded copy.
  [[ "$output" == *"Hit:1 http://archive.ubuntu.com/ubuntu noble InRelease"* ]]
  [[ "$output" == *"APT index update failed."* ]]
  [[ "$output" == *"2 repositories could not be refreshed:"* ]]
  [[ "$output" == *"  https://cli.github.com/packages stable"*"signing key not installed (NO_PUBKEY 5612B36462313325)"* ]]
  # A displayed source never carries URI credentials.
  [[ "$output" == *"  https://private.example/apt focal"*"host lookup failed"* ]]
  [[ "$output" == *"Install the publisher's current key from its official instructions"* ]]
  [[ "$output" == *"No package was upgraded; 1 candidate remains pending."* ]]
  [[ "$output" == *"After fixing the cause, run: sys-menu update-apt"* ]]
  [ "$(cat "$APT_RECOVERY_LOG")" = $'simulate\naudit:before\nupdate\naudit:after\nreboot-report' ]
}

@test "sys APT recovery: transaction counts decide updated or current" {
  export APT_UPGRADE_SUMMARY='3 upgraded, 1 newly installed, 0 to remove and 2 not upgraded.'
  export APT_AUTOREMOVE_SUMMARY='0 upgraded, 0 newly installed, 2 to remove and 0 not upgraded.'
  run run_apt_recovery_zsh
  [ "$status" -eq 0 ]
  [[ "$output" == \
    *"APT update plan completed: 3 upgraded, 1 newly installed, 2 removed, 2 held back."* ]]

  export APT_UPGRADE_SUMMARY='0 upgraded, 0 newly installed, 0 to remove and 0 not upgraded.'
  export APT_AUTOREMOVE_SUMMARY="$APT_UPGRADE_SUMMARY"
  run run_apt_recovery_zsh
  [ "$status" -eq 0 ]
  [[ "$output" == *"APT update plan completed; no package changes were needed."* ]]
}

@test "sys APT recovery: any changed package in either summary is an update" {
  local none='0 upgraded, 0 newly installed, 0 to remove and 0 not upgraded.'
  # upgrade summary | autoremove summary | outcome and detail
  local rows=(
    "$none|$none|current:no package changes"
    "0 upgraded, 0 newly installed, 2 reinstalled, 0 to remove and 0 not upgraded.|$none|updated:0 upgraded, 0 newly installed, 2 reinstalled, 0 removed"
    "0 upgraded, 0 newly installed, 3 downgraded, 0 to remove and 0 not upgraded.|$none|updated:0 upgraded, 0 newly installed, 3 downgraded, 0 removed"
    "$none|0 upgraded, 1 newly installed, 0 to remove and 0 not upgraded.|updated:0 upgraded, 1 newly installed, 0 removed"
    "${none/0 not/4 not}|${none/0 not/4 not}|current:no package changes, 4 held back"
    "0 upgraded, 0 newly installed, 5 unknown, 0 to remove and 0 not upgraded.|$none|done:transaction completed"
  )
  local row upgrade autoremove expected
  for row in "${rows[@]}"; do
    IFS='|' read -r upgrade autoremove expected <<< "$row"
    export APT_UPGRADE_SUMMARY="$upgrade" APT_AUTOREMOVE_SUMMARY="$autoremove"
    run run_zsh '
      _sys_apt_transaction_outcome "$APT_UPGRADE_SUMMARY" "$APT_AUTOREMOVE_SUMMARY" ""
      print -r -- "${reply[1]}:${reply[2]}"
      # An option that turns integers into fractions does not reach the counts.
      setopt FORCE_FLOAT
      _sys_apt_transaction_outcome "$APT_UPGRADE_SUMMARY" "$APT_AUTOREMOVE_SUMMARY" ""
      print -r -- "${reply[1]}:${reply[2]}"
    '
    [ "$status" -eq 0 ]
    [ "$output" = "$expected"$'\n'"$expected" ] || { printf '%s\n' "$row" "$output" >&2; false; }
  done
}

@test "sys APT recovery: a summary that leaves the retained output still counts" {
  local removals
  printf -v removals 'Removing linux-modules-extra-6.8.0-%04d-generic (6.8.0-1) ...\n' {1..1200}
  (( ${#removals} > 65536 ))
  export APT_UPGRADE_SUMMARY='0 upgraded, 0 newly installed, 0 to remove and 0 not upgraded.'
  export APT_AUTOREMOVE_SUMMARY="0 upgraded, 0 newly installed, 1200 to remove and 0 not upgraded.
$removals"
  run run_apt_recovery_zsh
  [ "$status" -eq 0 ]
  [[ "$output" == *"APT update plan completed: 0 upgraded, 0 newly installed, 1200 removed."* ]]

  export APT_AUTOREMOVE_SUMMARY="$APT_UPGRADE_SUMMARY"
  export APT_UPGRADE_SUMMARY="0 upgraded, 0 newly installed, 2 reinstalled, 1200 downgraded, 0 to remove and 0 not upgraded.
$removals"
  run run_apt_recovery_zsh
  [ "$status" -eq 0 ]
  [[ "$output" == *"APT update plan completed: 0 upgraded, 0 newly installed, 2 reinstalled, 1200 downgraded, 0 removed."* ]]
}

@test "sys APT recovery: a missing autoremove summary is not evidence of no changes" {
  export APT_UPGRADE_SUMMARY='0 upgraded, 0 newly installed, 0 to remove and 0 not upgraded.'
  run run_apt_recovery_zsh
  [ "$status" -eq 0 ]
  [[ "$output" == *"APT update plan completed."* ]]
  [[ "$output" != *"no package changes were needed"* ]]
}
