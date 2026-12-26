#!/usr/bin/env bats
# shellcheck disable=SC2016
#
# Temporary roots reached through symbolic links. macOS exposes TMPDIR as
# /var/folders/... and /tmp through root-owned aliases of /private, so every
# check that compared the literal and canonical path refused it. These cases
# reproduce that layout on Linux with an alias owned by the test user, and a
# simulated root-owned alias, and prove every suite yields the canonical root.

setup() {
  load test_helper

  PLATFORM_PHYSICAL="$TEST_TEMP_DIR/physical"
  mkdir -m 700 "$PLATFORM_PHYSICAL" "$PLATFORM_PHYSICAL/tmp"
  ln -s "$PLATFORM_PHYSICAL" "$TEST_TEMP_DIR/alias"
  PLATFORM_CANONICAL=$(cd -P "$PLATFORM_PHYSICAL/tmp" && pwd -P)
  export PLATFORM_CANONICAL
  export PLATFORM_ALIAS_TMP="$TEST_TEMP_DIR/alias/tmp"
  export PLATFORM_PROBE="$TEST_TEMP_DIR/platform-probe.zsh"

  # Every suite-owned temporary-root check, one result line per suite.
  cat > "$PLATFORM_PROBE" <<'ZSH'
_platform_probe() {
  local label="$1"
  shift
  REPLY=""
  if "$@" >/dev/null 2>&1 && [[ -n "$REPLY" ]]; then
    print -r -- "$label=$REPLY"
  else
    print -r -- "$label=refused"
  fi
}

_platform_probe_all() {
  local REPLY=""
  local -a reply=()
  _platform_probe zdx-core _zdx_capture_parent_safe
  _platform_probe zdx-menu _zdx_temp_parent_safe "$TMPDIR"
  _platform_probe sys _sys_temp_parent_safe "$TMPDIR"
  _platform_probe dev _dev_temp_parent_safe "$TMPDIR"
  if [[ "${PLATFORM_PROBE_WRITES:-1}" == 1 ]]; then
    if _dev_update_workspace_create >/dev/null 2>&1; then
      print -r -- "dev-workspace=${reply[1]}"
      _dev_update_workspace_cleanup "${reply[@]}" >/dev/null 2>&1 \
        || print -r -- "dev-workspace-cleanup=failed"
    else
      print -r -- "dev-workspace=refused"
    fi
    if _dev_pypi_cache_init >/dev/null 2>&1; then
      print -r -- "dev-pypi=$_DEV_PYPI_CACHE_ROOT"
      _dev_pypi_cache_cleanup >/dev/null 2>&1 \
        || print -r -- "dev-pypi-cleanup=failed"
    else
      print -r -- "dev-pypi=refused"
    fi
  fi
}

# A zstat wrapper that reports one exact path as owned by another UID. The
# override replaces only that path's uid in the caller's array.
_platform_fake_owner() {
  typeset -g PLATFORM_FAKE_PATH="$1" PLATFORM_FAKE_UID="$2"
  zstat() {
    builtin zstat "$@" || return
    local array_name="" argument="" previous=""
    for argument in "$@"; do
      [[ "$previous" == -*H ]] && array_name="$argument"
      previous="$argument"
    done
    [[ -n "$array_name" && "${@[-1]}" == "$PLATFORM_FAKE_PATH" ]] || return 0
    local -A observed=("${(@kvP)array_name}")
    observed[uid]="$PLATFORM_FAKE_UID"
    set -A "$array_name" "${(@kv)observed}"
  }
}

# Model a filesystem namespace whose root owner is not uid 0. Keep each
# actual system-owned ancestor in that namespace, plus one sticky fixture.
_platform_fake_root_owner() {
  zmodload -F zsh/stat b:zstat || return 90
  local -A original_root=()
  builtin zstat -LH original_root -- / || return 91
  typeset -gi PLATFORM_REAL_ROOT_UID=${original_root[uid]}
  typeset -gi PLATFORM_FAKE_ROOT_UID=$(( EUID + 4242 ))
  (( PLATFORM_FAKE_ROOT_UID != PLATFORM_REAL_ROOT_UID )) \
    || (( ++PLATFORM_FAKE_ROOT_UID ))
  zstat() {
    builtin zstat "$@" || return
    local array_name="" argument="" previous=""
    for argument in "$@"; do
      [[ "$previous" == -*H ]] && array_name="$argument"
      previous="$argument"
    done
    [[ -n "$array_name" ]] || return 0
    local -A observed=("${(@kvP)array_name}")
    if (( observed[uid] == PLATFORM_REAL_ROOT_UID )) \
      || [[ "${@[-1]}" == "$PLATFORM_STICKY_ROOT" ]]; then
      observed[uid]=$PLATFORM_FAKE_ROOT_UID
      set -A "$array_name" "${(@kv)observed}"
    fi
  }
}
ZSH
}

teardown() {
  cleanup_sandbox
}

# Expected probe output: every label with the same value.
_platform_expect() {
  local value="$1"
  local label expected=""
  shift
  for label in "$@"; do
    expected+="$label=$value"$'\n'
  done
  printf '%s' "${expected%$'\n'}"
}

# stdout: uid:octal-mode of a path without following a final link.
_platform_owner_mode() {
  zsh -f -c '
    emulate -R zsh
    zmodload -F zsh/stat b:zstat || exit 1
    local -A state=()
    zstat -LH state -- "$1" 2>/dev/null || exit 1
    print -r -- "${state[uid]}:$(( [##8] state[mode] & 8#7777 ))"
  ' _ "$1"
}

# Succeeds when a directory has no entries.
_platform_empty_dir() {
  [ -z "$(ls -A "$1")" ]
}

_platform_labels=(zdx-core zdx-menu sys dev \
  dev-workspace dev-pypi)

@test "platform paths: every suite resolves a TMPDIR behind an owned alias" {
  run run_zsh '
    source "$PLATFORM_PROBE" || return 90
    export TMPDIR="$PLATFORM_ALIAS_TMP"
    _platform_probe_all
  '

  [ "$status" -eq 0 ]
  [ "$output" = "$(_platform_expect "$PLATFORM_CANONICAL" "${_platform_labels[@]}")" ]
  _platform_empty_dir "$PLATFORM_CANONICAL"
}

@test "platform paths: trailing slashes resolve like the macOS TMPDIR value" {
  run run_zsh '
    source "$PLATFORM_PROBE" || return 90
    export TMPDIR="$PLATFORM_ALIAS_TMP/"
    _platform_probe_all
  '

  [ "$status" -eq 0 ]
  [ "$output" = "$(_platform_expect "$PLATFORM_CANONICAL" "${_platform_labels[@]}")" ]
}

@test "platform paths: a simulated root-owned final alias such as macOS /tmp is accepted" {
  ln -s "$PLATFORM_PHYSICAL/tmp" "$TEST_TEMP_DIR/system-tmp"
  run run_zsh '
    source "$PLATFORM_PROBE" || return 90
    zmodload -F zsh/stat b:zstat || return 91
    local -A root_state=()
    builtin zstat -LH root_state -- / || return 92
    _platform_fake_owner "$TEST_TEMP_DIR/system-tmp" "${root_state[uid]}"
    export TMPDIR="$TEST_TEMP_DIR/system-tmp"
    _platform_probe_all
  '

  [ "$status" -eq 0 ]
  [ "$output" = "$(_platform_expect "$PLATFORM_CANONICAL" "${_platform_labels[@]}")" ]
}

@test "platform paths: a real root-owned system alias resolves without writes" {
  [[ -L /var/lock ]] || skip "/var/lock is not a symbolic link on this host"
  local system_target
  system_target=$(cd -P /var/lock 2>/dev/null && pwd -P) \
    || skip "/var/lock does not resolve to a directory"
  [[ "$(_platform_owner_mode /var/lock)" == 0:* \
    && "$(_platform_owner_mode "$system_target")" == 0:1777 ]] \
    || skip "/var/lock is not a root-owned alias of a sticky shared root"
  export PLATFORM_PROBE_WRITES=0

  run run_zsh '
    source "$PLATFORM_PROBE" || return 90
    export TMPDIR=/var/lock
    _platform_probe_all
  '

  [ "$status" -eq 0 ]
  [ "$output" = "$(_platform_expect "$system_target" \
    zdx-core zdx-menu sys dev)" ]
}

@test "platform paths: a TMPDIR that is itself an owned link is refused" {
  ln -s "$PLATFORM_PHYSICAL/tmp" "$TEST_TEMP_DIR/tmp-link"
  run run_zsh '
    source "$PLATFORM_PROBE" || return 90
    export TMPDIR="$TEST_TEMP_DIR/tmp-link"
    _platform_probe_all
  '

  [ "$status" -eq 0 ]
  [ "$output" = "$(_platform_expect refused "${_platform_labels[@]}")" ]
  _platform_empty_dir "$PLATFORM_CANONICAL"
}

@test "platform paths: an owned alias inside a group-writable directory is refused" {
  use_test_accounts shared
  mkdir -m 770 "$TEST_TEMP_DIR/shared"
  ln -s "$PLATFORM_PHYSICAL" "$TEST_TEMP_DIR/shared/alias"
  run run_zsh '
    source "$PLATFORM_PROBE" || return 90
    export TMPDIR="$TEST_TEMP_DIR/shared/alias/tmp"
    _platform_probe_all
  '

  [ "$status" -eq 0 ]
  [ "$output" = "$(_platform_expect refused "${_platform_labels[@]}")" ]
}

# Exercise the real core capture and launcher picker after the parent checks,
# so acceptance cannot be hidden by a validator-only assertion.
_platform_core_ancestor_case() {
  local ancestor_mode="$1"
  mkdir -m 700 "$TEST_TEMP_DIR/shared" "$TEST_TEMP_DIR/shared/private"
  chmod -- "$ancestor_mode" "$TEST_TEMP_DIR/shared"
  export PLATFORM_UNSAFE_ROOT="$TEST_TEMP_DIR/shared/private"
  export MOCK_FZF_MODE=response MOCK_FZF_RESPONSE=picked
  run run_zsh '
    local validator=""
    local -i check_rc=0
    export TMPDIR="$PLATFORM_UNSAFE_ROOT"
    for validator in _zdx_capture_parent_safe _zdx_temp_parent_safe; do
      REPLY=stale
      check_rc=0
      if [[ "$validator" == _zdx_capture_parent_safe ]]; then
        "$validator" 2>/dev/null || check_rc=$?
      else
        "$validator" "$TMPDIR" 2>/dev/null || check_rc=$?
      fi
      print -r -- "$validator=$check_rc:$REPLY"
    done
    check_rc=0
    _zdx_run_captured "ancestor refusal" "" "" \
      touch "$HOME/capture-ran" 2>/dev/null || check_rc=$?
    print -r -- "capture=$check_rc"
    REPLY=stale
    check_rc=0
    _zdx_fzf_capture </dev/null 2>/dev/null || check_rc=$?
    print -r -- "picker=$check_rc:$REPLY"
  '

  [ "$status" -eq 0 ]
  [ "$output" = $'_zdx_capture_parent_safe=1:\n_zdx_temp_parent_safe=1:\ncapture=1\npicker=125:' ]
  [ ! -e "$HOME/capture-ran" ]
  _platform_empty_dir "$PLATFORM_UNSAFE_ROOT"
}

@test "platform paths: core and launcher refuse a group-writable canonical ancestor" {
  use_test_accounts shared
  _platform_core_ancestor_case 770
}

@test "platform paths: core and launcher refuse a non-sticky world-writable canonical ancestor" {
  _platform_core_ancestor_case 777
}

@test "platform paths: standalone launcher refuses writable canonical ancestors" {
  use_test_accounts shared
  local ancestor_mode
  mkdir -m 700 "$TEST_TEMP_DIR/shared" "$TEST_TEMP_DIR/shared/private"
  export PLATFORM_UNSAFE_ROOT="$TEST_TEMP_DIR/shared/private"
  for ancestor_mode in 770 777; do
    chmod -- "$ancestor_mode" "$TEST_TEMP_DIR/shared"
    run zsh -f -c '
      emulate -R zsh
      source "$1/functions/zdx-common.zsh" || exit 90
      REPLY=stale
      local -i check_rc=0
      _zdx_temp_parent_safe "$PLATFORM_UNSAFE_ROOT" 2>/dev/null || check_rc=$?
      print -r -- "launcher=$check_rc:$REPLY"
    ' _ "$TEST_SUITE_ROOT"

    [ "$status" -eq 0 ]
    [ "$output" = 'launcher=1:' ]
  done
  _platform_empty_dir "$PLATFORM_UNSAFE_ROOT"
}

@test "platform paths: core and launcher clear REPLY after refusing an unsafe temporary leaf" {
  use_test_accounts shared
  mkdir -m 770 "$TEST_TEMP_DIR/unsafe-leaf"
  export PLATFORM_UNSAFE_ROOT="$TEST_TEMP_DIR/unsafe-leaf"
  run run_zsh '
    export TMPDIR="$PLATFORM_UNSAFE_ROOT"
    local validator=""
    local -i check_rc=0
    for validator in _zdx_capture_parent_safe _zdx_temp_parent_safe; do
      REPLY=stale
      check_rc=0
      if [[ "$validator" == _zdx_capture_parent_safe ]]; then
        "$validator" 2>/dev/null || check_rc=$?
      else
        "$validator" "$TMPDIR" 2>/dev/null || check_rc=$?
      fi
      print -r -- "$validator=$check_rc:$REPLY"
    done
  '

  [ "$status" -eq 0 ]
  [ "$output" = $'_zdx_capture_parent_safe=1:\n_zdx_temp_parent_safe=1:' ]

  run zsh -f -c '
    emulate -R zsh
    source "$1/functions/zdx-common.zsh" || exit 90
    REPLY=stale
    local -i check_rc=0
    _zdx_temp_parent_safe "$PLATFORM_UNSAFE_ROOT" 2>/dev/null || check_rc=$?
    print -r -- "launcher=$check_rc:$REPLY"
  ' _ "$TEST_SUITE_ROOT"
  [ "$status" -eq 0 ]
  [ "$output" = 'launcher=1:' ]
}

@test "platform paths: core and launcher accept sticky roots owned by the filesystem root uid" {
  mkdir -m 1777 "$TEST_TEMP_DIR/sticky-root"
  export PLATFORM_STICKY_ROOT="$TEST_TEMP_DIR/sticky-root"
  run run_zsh '
    source "$PLATFORM_PROBE" || exit 90
    _platform_fake_root_owner || exit 91
    export TMPDIR="$PLATFORM_STICKY_ROOT"
    _platform_probe zdx-core _zdx_capture_parent_safe
    _platform_probe zdx-menu _zdx_temp_parent_safe "$TMPDIR"
  '

  [ "$status" -eq 0 ]
  [ "$output" = "$(_platform_expect "$PLATFORM_STICKY_ROOT" zdx-core zdx-menu)" ]

  run zsh -f -c '
    emulate -R zsh
    source "$1/functions/zdx-common.zsh" || exit 90
    source "$PLATFORM_PROBE" || exit 91
    _platform_fake_root_owner || exit 92
    _platform_probe zdx-menu _zdx_temp_parent_safe "$PLATFORM_STICKY_ROOT"
  ' _ "$TEST_SUITE_ROOT"
  [ "$status" -eq 0 ]
  [ "$output" = "zdx-menu=$PLATFORM_STICKY_ROOT" ]
}

@test "platform paths: standalone launcher ancestor policy matches the core" {
  run zsh -f -c '
    emulate -R zsh
    source "$1/functions/zdx-common.zsh" || exit 90
    print -r -- "${functions[_zdx_ancestors_trusted]-}"
  ' _ "$TEST_SUITE_ROOT"
  [ "$status" -eq 0 ]
  [ -n "$output" ]
  local standalone_fallback="$output"

  run run_zsh 'print -r -- "${functions[_zdx_ancestors_trusted]}"'
  [ "$status" -eq 0 ]
  [ "$output" = "$standalone_fallback" ]
}

@test "platform paths: a group-writable canonical root stays refused behind an alias" {
  use_test_accounts shared
  mkdir -m 770 "$PLATFORM_PHYSICAL/group-tmp"
  run run_zsh '
    source "$PLATFORM_PROBE" || return 90
    export TMPDIR="$TEST_TEMP_DIR/alias/group-tmp"
    _platform_probe_all
  '

  [ "$status" -eq 0 ]
  [ "$output" = "$(_platform_expect refused "${_platform_labels[@]}")" ]
  _platform_empty_dir "$PLATFORM_PHYSICAL/group-tmp"
}

@test "platform paths: a temporary root, its ancestor and an alias directory of a private group are accepted" {
  use_test_accounts private
  mkdir -p "$TEST_TEMP_DIR/group/root/tmp" "$TEST_TEMP_DIR/links"
  chmod -- 770 "$TEST_TEMP_DIR/group" "$TEST_TEMP_DIR/group/root" \
    "$TEST_TEMP_DIR/group/root/tmp" "$TEST_TEMP_DIR/links"
  ln -s "$TEST_TEMP_DIR/group/root" "$TEST_TEMP_DIR/links/alias"
  local canonical
  canonical=$(cd -P "$TEST_TEMP_DIR/group/root/tmp" && pwd -P)
  run run_zsh '
    source "$PLATFORM_PROBE" || return 90
    export TMPDIR="$TEST_TEMP_DIR/links/alias/tmp"
    _platform_probe_all
  '
  [ "$status" -eq 0 ]
  [ "$output" = "$(_platform_expect "$canonical" "${_platform_labels[@]}")" ]

  run zsh -f -c '
    emulate -R zsh
    source "$1/functions/zdx-common.zsh" || exit 90
    _zdx_temp_parent_safe "$2" && print -r -- "$REPLY"
  ' _ "$TEST_SUITE_ROOT" "$TEST_TEMP_DIR/links/alias/tmp"
  [ "$status" -eq 0 ]
  [ "$output" = "$canonical" ]
}

@test "platform paths: a foreign-owned canonical root stays refused behind an alias" {
  mkdir -m 700 "$PLATFORM_PHYSICAL/foreign-tmp"
  local foreign_canonical
  foreign_canonical=$(cd -P "$PLATFORM_PHYSICAL/foreign-tmp" && pwd -P)
  export PLATFORM_FOREIGN_CANONICAL="$foreign_canonical"
  run run_zsh '
    source "$PLATFORM_PROBE" || return 90
    zmodload -F zsh/stat b:zstat || return 91
    _platform_fake_owner "$PLATFORM_FOREIGN_CANONICAL" "$(( EUID + 4242 ))"
    export TMPDIR="$TEST_TEMP_DIR/alias/foreign-tmp"
    _platform_probe_all
  '

  [ "$status" -eq 0 ]
  [ "$output" = "$(_platform_expect refused "${_platform_labels[@]}")" ]
  _platform_empty_dir "$foreign_canonical"
}

@test "platform paths: a non-normalized TMPDIR is refused before resolution" {
  run run_zsh '
    source "$PLATFORM_PROBE" || return 90
    export TMPDIR="$TEST_TEMP_DIR/alias/../physical/tmp"
    _platform_probe_all
  '

  [ "$status" -eq 0 ]
  [ "$output" = "$(_platform_expect refused "${_platform_labels[@]}")" ]
}

@test "platform paths: real pickers and staging work below an aliased TMPDIR" {
  export MOCK_FZF_MODE=response
  export MOCK_FZF_RESPONSE=picked
  run run_zsh '
    export TMPDIR="$PLATFORM_ALIAS_TMP"
    local capture="" REPLY=""
    local -i capture_rc=0
    for capture in _zdx_fzf_capture \
      _sys_fzf_capture _dev_fzf_capture; do
      REPLY=""
      capture_rc=0
      "$capture" </dev/null >/dev/null 2>&1 || capture_rc=$?
      print -r -- "$capture=$capture_rc:$REPLY"
    done
    _zdx_run_captured "platform check" "" "" true 2>/dev/null
    print -r -- "zdx-run-captured=$?"
  '

  [ "$status" -eq 0 ]
  local expected
  expected=$(printf '%s=0:picked\n' _zdx_fzf_capture \
    _sys_fzf_capture \
    _dev_fzf_capture)
  expected+=$'\n'"zdx-run-captured=0"
  [ "$output" = "$expected" ]
  _platform_empty_dir "$PLATFORM_CANONICAL"
}

@test "platform paths: the resolver takes another letter case only for the same directory" {
  mkdir -m 700 "$TEST_TEMP_DIR/Case" "$TEST_TEMP_DIR/other"
  [[ ! -e "$TEST_TEMP_DIR/case" ]] \
    || skip "this volume ignores letter case; the next test covers it"
  mkdir -m 700 "$TEST_TEMP_DIR/OTHER"
  ln -s Case "$TEST_TEMP_DIR/CASE"
  ln -s Case "$TEST_TEMP_DIR/alias"
  # A volume that ignores letter case, such as APFS, answers :A with its own
  # spelling. A case-sensitive volume never does, so substitute that answer.
  run run_zsh '
    local STORED_SPELLING="" REPLY="" root="${TEST_TEMP_DIR:A}"
    functions[_zdx_resolve_trusted_dir]="${functions[_zdx_resolve_trusted_dir]//\$\{requested:A\}/\$STORED_SPELLING}"
    try() {
      STORED_SPELLING="$root/$2"
      _zdx_resolve_trusted_dir "$root/$1"
      print -r -- "$1 as $2: $? ${${REPLY:t}:-refused}"
    }
    try Case CASE
    try Case alias
    try other OTHER
  '
  [ "$status" -eq 0 ]
  [ "$output" = "Case as CASE: 0 CASE
Case as alias: 1 refused
other as OTHER: 1 refused" ]
}

@test "platform paths: the resolver accepts a letter-case variant on a volume that ignores case" {
  mkdir -m 700 "$TEST_TEMP_DIR/Case"
  [[ -d "$TEST_TEMP_DIR/case" ]] || skip "needs a volume that ignores letter case"
  run run_zsh '
    local REPLY=""
    _zdx_resolve_trusted_dir "${TEST_TEMP_DIR:A}/case" || return 90
    [[ "$REPLY" -ef "${TEST_TEMP_DIR:A}/Case" ]]
  '
  [ "$status" -eq 0 ]
}

@test "platform paths: every private resolver copy matches the core rule" {
  run zsh -f -c '
    emulate -R zsh
    source "$1/functions/zdx-common.zsh" || exit 90
    print -r -- "${functions[_zdx_resolve_trusted_dir]}"
  ' _ "$TEST_SUITE_ROOT"
  [ "$status" -eq 0 ]
  [ -n "$output" ]
  local standalone_fallback="$output"

  run run_zsh '
    local core="${functions[_zdx_resolve_trusted_dir]}" name=""
    [[ -n "$core" ]] || return 90
    for name in _sys_resolve_trusted_dir _dev_resolve_trusted_dir; do
      # Each copy calls the write-access rule of its own suite.
      [[ "${functions[$name]//_${${name#_}%%_*}_/_zdx_}" == "$core" ]] || print -r -- "drift: $name"
    done
    print -r -- "$core"
  '
  [ "$status" -eq 0 ]
  [[ "$output" != *"drift:"* ]]
  [ "$output" = "$standalone_fallback" ]
}

@test "platform paths: the Developer picker root refuses writable canonical ancestors" {
  use_test_accounts shared
  local ancestor_mode
  mkdir -m 700 "$TEST_TEMP_DIR/shared" "$TEST_TEMP_DIR/shared/private"
  export PLATFORM_UNSAFE_ROOT="$TEST_TEMP_DIR/shared/private"
  export MOCK_FZF_MODE=response MOCK_FZF_RESPONSE=picked
  for ancestor_mode in 770 777; do
    chmod -- "$ancestor_mode" "$TEST_TEMP_DIR/shared"
    run run_zsh '
      export TMPDIR="$PLATFORM_UNSAFE_ROOT"
      REPLY=stale
      local -i check_rc=0
      _dev_temp_parent_safe "$TMPDIR" 2>/dev/null || check_rc=$?
      print -r -- "validator=$check_rc:$REPLY"
      REPLY=stale
      check_rc=0
      _dev_fzf_capture </dev/null 2>/dev/null || check_rc=$?
      print -r -- "picker=$check_rc:$REPLY"
    '

    [ "$status" -eq 0 ]
    [ "$output" = $'validator=1:\npicker=125:' ]
  done
  _platform_empty_dir "$PLATFORM_UNSAFE_ROOT"
}
