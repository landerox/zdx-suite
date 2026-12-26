#!/usr/bin/env bats
# shellcheck disable=SC2016
#
# What the core trusts while it loads: compiled companions of the user files,
# release modules reached through links, load state under ALL_EXPORT, the
# state a failed lazy load leaves, and every hop of a trusted-directory link.

setup() {
  load test_helper
  TRUST_HOME="$TEST_TEMP_DIR/trust-home"
  mkdir -p "$TRUST_HOME/.config/zdx"
  chmod -- 755 "$TRUST_HOME" "$TRUST_HOME/.config" "$TRUST_HOME/.config/zdx"
  export TRUST_HOME
}

teardown() {
  cleanup_sandbox
}

# Starts ZDX with TRUST_HOME and prints the probe variable and whether the
# zdx router exists. The loader's messages are part of the output.
_core_trust_start() {
  HOME="$TRUST_HOME" zsh -f -c '
    emulate -R zsh
    source "$1/functions.zsh"
    print -r -- "probe=${ZDX_TRUST_PROBE:-unset}"
    (( ${+functions[zdx]} )) && print -r -- "router=loaded"
  ' _ "$TEST_SUITE_ROOT"
}

# Compiles TEXT as a file named NAME and leaves NAME.zwc in DIRECTORY. Zsh
# runs a compiled companion only when it was compiled from the same name.
# Usage: _core_compile TEXT NAME DIRECTORY
_core_compile() {
  local build
  build=$(mktemp -d "$TEST_TEMP_DIR/zwc-build.XXXXXX") || return 1
  mkdir -p "$3"
  printf '%s\n' "$1" > "$build/$2"
  (cd "$build" && zsh -f -c 'emulate -R zsh; zcompile -- "$1"' _ "$2") || return 1
  cp "$build/$2.zwc" "$3/$2.zwc"
}

# A zstat wrapper that reports the owner of each path named in CORE_FAKE_UIDS
# (path=uid entries separated by newlines). Other paths are unchanged.
_core_fake_owners='
  zmodload -F zsh/stat b:zstat || exit 80
  typeset -gA core_fake_uid=()
  local core_fake_entry=""
  for core_fake_entry in "${(@f)CORE_FAKE_UIDS}"; do
    [[ -n "$core_fake_entry" ]] || continue
    core_fake_uid[${core_fake_entry%=*}]="${core_fake_entry##*=}"
  done
  zstat() {
    builtin zstat "$@" || return
    local array_name="" argument="" previous=""
    for argument in "$@"; do
      [[ "$previous" == -*H ]] && array_name="$argument"
      previous="$argument"
    done
    [[ -n "$array_name" ]] && (( ${+core_fake_uid[${@[-1]}]} )) || return 0
    local -A observed=("${(@kvP)array_name}")
    observed[uid]="${core_fake_uid[${@[-1]}]}"
    set -A "$array_name" "${(@kv)observed}"
  }
'

# Prints NAME=accepted:REPLY or NAME=refused:REPLY for each resolver copy.
_core_resolve_all='
  local resolver=""
  for resolver in _zdx_resolve_trusted_dir _sys_resolve_trusted_dir \
    _dev_resolve_trusted_dir; do
    REPLY=stale
    if "$resolver" "$CORE_REQUESTED"; then
      print -r -- "$resolver=accepted:$REPLY"
    else
      print -r -- "$resolver=refused:$REPLY"
    fi
  done
'

# --- Compiled companions of user files ---------------------------------------

@test "core loading: an untrusted compiled companion of the configuration never runs" {
  use_test_accounts shared
  local config="$TRUST_HOME/.config/zdx/config.zsh"
  printf '%s\n' 'typeset -g ZDX_TRUST_PROBE=text' > "$config"
  chmod -- 600 "$config"
  touch -t 200001010000 "$config"
  _core_compile 'typeset -g ZDX_TRUST_PROBE=compiled' config.zsh "$TRUST_HOME/.config/zdx"
  chmod -- 664 "$config.zwc"

  run _core_trust_start
  [ "$status" -eq 0 ]
  [[ "$output" == *"zdx: refusing to load compiled user configuration $config.zwc"* ]]
  [[ "$output" == *"chmod -- go-w $config.zwc $TRUST_HOME/.config/zdx"* ]]
  [[ "$output" == *"probe=unset"* ]]
  [[ "$output" == *"router=loaded"* ]]

  # Zsh would ignore an older companion, but who can write it still decides.
  touch -t 199001010000 "$config.zwc"
  run _core_trust_start
  [ "$status" -eq 0 ]
  [[ "$output" == *"zdx: refusing to load compiled user configuration $config.zwc"* ]]
  [[ "$output" == *"probe=unset"* ]]
}

@test "core loading: a compiled companion of the overrides linked into a shared directory never runs" {
  local overrides="$TRUST_HOME/.config/zdx/overrides.zsh"
  printf '%s\n' 'typeset -g ZDX_TRUST_PROBE=text' > "$overrides"
  chmod -- 600 "$overrides"
  touch -t 200001010000 "$overrides"
  mkdir -m 777 "$TEST_TEMP_DIR/shared"
  chmod -- 777 "$TEST_TEMP_DIR/shared"
  _core_compile 'typeset -g ZDX_TRUST_PROBE=compiled' overrides.zsh "$TEST_TEMP_DIR/shared"
  ln -s "$TEST_TEMP_DIR/shared/overrides.zsh.zwc" "$overrides.zwc"

  run _core_trust_start
  [ "$status" -eq 0 ]
  [[ "$output" == *"zdx: refusing to load compiled user overrides $overrides.zwc"* ]]
  [[ "$output" == *"probe=unset"* ]]
  [[ "$output" == *"router=loaded"* ]]
}

@test "core loading: a trusted compiled companion runs like the file it was compiled from" {
  local config="$TRUST_HOME/.config/zdx/config.zsh"
  printf '%s\n' 'typeset -g ZDX_TRUST_PROBE=text' > "$config"
  chmod -- 600 "$config"
  touch -t 200001010000 "$config"
  _core_compile 'typeset -g ZDX_TRUST_PROBE=compiled' config.zsh "$TRUST_HOME/.config/zdx"

  run _core_trust_start
  [ "$status" -eq 0 ]
  [ "$output" = $'probe=compiled\nrouter=loaded' ]
}

# --- Release modules ---------------------------------------------------------

@test "core loading: modules behind a linked functions directory never run" {
  local copy="$TEST_TEMP_DIR/linked-copy" outside="$TEST_TEMP_DIR/outside-functions"
  local module mode
  mkdir -p "$copy" "$outside"
  cp "$TEST_SUITE_ROOT/functions.zsh" "$copy/"
  for module in zdx-version zdx-menu zdx-common dev-menu sys-menu; do
    printf '%s\n' "print -r -- $module >> \"\$HOME/outside-ran\"" \
      "${module}() { print -r -- outside-body; }" > "$outside/$module.zsh"
  done
  ln -s "$outside" "$copy/functions"

  run env -u TEST_TEMP_DIR -u BATS_TEST_DIRNAME ZDX_LAZY_LOAD=1 zsh -f -c '
    emulate -R zsh
    source "$1/functions.zsh" 2> "$HOME/lazy-source.err"
    print -r -- "source=$?"
    dev-menu --help 2> "$HOME/lazy-call.err"
    print -r -- "dev-menu=$?"
    print -r -- "$(<"$HOME/lazy-call.err")"
  ' _ "$copy"
  [ "$status" -eq 0 ]
  [ "$output" = $'source=0\ndev-menu=1\nzdx: failed to resolve lazy command dev-menu' ]
  [ ! -e "$HOME/outside-ran" ]

  run env -u TEST_TEMP_DIR -u BATS_TEST_DIRNAME ZDX_EAGER_LOAD=1 zsh -f -c '
    emulate -R zsh
    source "$1/functions.zsh" 2> "$HOME/eager-source.err"
    print -r -- "source=$? sentinel=${_ZDX_FUNCTIONS_SOURCED-absent}"
    print -r -- "$(<"$HOME/eager-source.err")"
  ' _ "$copy"
  [ "$status" -eq 0 ]
  [ "$output" = $'source=1 sentinel=absent\nzdx: failed to load dev-menu.zsh' ]
  [ ! -e "$HOME/outside-ran" ]
}

@test "core loading: a release module whose compiled companion leaves the checkout never runs" {
  local copy="$TEST_TEMP_DIR/companion-copy"
  mkdir -p "$copy/functions"
  cp "$TEST_SUITE_ROOT/functions.zsh" "$copy/"
  printf '%s\n' 'zdx zdx-menu() { print -r -- inside-body; }' > "$copy/functions/zdx-menu.zsh"
  touch -t 200001010000 "$copy/functions/zdx-menu.zsh"
  _core_compile "$(printf '%s\n' 'print -r -- ran >> "$HOME/outside-ran"' \
    'zdx zdx-menu() { print -r -- outside-body; }')" zdx-menu.zsh "$TEST_TEMP_DIR/outside"
  ln -s "$TEST_TEMP_DIR/outside/zdx-menu.zsh.zwc" "$copy/functions/zdx-menu.zsh.zwc"

  run env -u TEST_TEMP_DIR -u BATS_TEST_DIRNAME ZDX_LAZY_LOAD=1 zsh -f -c '
    emulate -R zsh
    source "$1/functions.zsh" || exit 90
    zdx 2> "$HOME/call.err"
    print -r -- "zdx=$?"
    print -r -- "$(<"$HOME/call.err")"
  ' _ "$copy"
  [ "$status" -eq 0 ]
  [ "$output" = $'zdx=1\nzdx: failed to resolve lazy command zdx' ]
  [ ! -e "$HOME/outside-ran" ]

  # A compiled companion that is a regular file of the checkout still loads.
  rm -f -- "$copy/functions/zdx-menu.zsh.zwc"
  _core_compile 'zdx zdx-menu() { print -r -- compiled-inside-body; }' zdx-menu.zsh \
    "$copy/functions"
  run env -u TEST_TEMP_DIR -u BATS_TEST_DIRNAME ZDX_LAZY_LOAD=1 zsh -f -c '
    emulate -R zsh
    source "$1/functions.zsh" || exit 90
    zdx
  ' _ "$copy"
  [ "$status" -eq 0 ]
  [ "$output" = compiled-inside-body ]
}

# --- Load state under ALL_EXPORT ---------------------------------------------

@test "core loading: an ALL_EXPORT shell exports no core global to its children" {
  local mode
  for mode in lazy eager function; do
    run env -u TEST_TEMP_DIR -u BATS_TEST_DIRNAME zsh -f -c '
      emulate -R zsh
      if [[ "$2" == eager ]]; then ZDX_EAGER_LOAD=1; else ZDX_LAZY_LOAD=1; fi
      # Oh My Zsh sources each plugin from inside a function.
      _core_source_in_function() { source "$1/functions.zsh" }
      local -a env_before=("${(@f)$(command env | command cut -d= -f1)}")
      setopt all_export
      if [[ "$2" == function ]]; then
        _core_source_in_function "$1" || exit 91
      else
        source "$1/functions.zsh" || exit 91
      fi
      unsetopt all_export
      local -a env_after=("${(@f)$(command env | command cut -d= -f1)}")
      local -a env_added=("${(@)env_after:|env_before}")
      print -r -- "added=${(j:,:)env_added}"
      local name=""
      for name in _ZDX_FUNCTIONS_SOURCED _ZDX_FUNCTIONS_DIR _ZDX_LAZY_FILES \
        _ZDX_OVERRIDE_FUNCTIONS _zdx_overrides_before; do
        [[ "${parameters[$name]-}" != *export* ]] \
          || print -r -- "exported=$name ${parameters[$name]}"
      done
      print -r -- "sentinel=${parameters[_ZDX_FUNCTIONS_SOURCED]-absent}"
      command zsh -f -c "
        emulate -R zsh
        source \"\$1/functions.zsh\" || exit 92
        (( \${+functions[zdx]} && \${+functions[sys-menu]} )) || exit 93
      " _ "$1" || print -r -- "child=$?"
    ' _ "$TEST_SUITE_ROOT" "$mode"
    [ "$status" -eq 0 ]
    [ "$output" = $'added=\nsentinel=scalar' ]
  done
}

@test "core loading: an inherited load sentinel does not stop a new shell from loading" {
  run env -u TEST_TEMP_DIR -u BATS_TEST_DIRNAME ZDX_LAZY_LOAD=1 \
    _ZDX_FUNCTIONS_SOURCED=1 zsh -f -c '
    emulate -R zsh
    source "$1/functions.zsh" > "$HOME/load.out" 2> "$HOME/load.err" || exit 91
    [[ ! -s "$HOME/load.out" && ! -s "$HOME/load.err" ]] || exit 92
    (( ${+functions[zdx]} && ${+functions[sys-menu]} && ${+functions[dev-menu]} )) \
      || exit 93
    print -r -- "sentinel=${parameters[_ZDX_FUNCTIONS_SOURCED]-absent}"
    command env | command grep -c "^_ZDX_FUNCTIONS_SOURCED=" || :
    # Sourcing again in this shell is still a silent no-op.
    local body="${functions[sys-menu]}"
    source "$1/functions.zsh" > "$HOME/again.out" 2> "$HOME/again.err" || exit 94
    [[ ! -s "$HOME/again.out" && ! -s "$HOME/again.err" \
      && "${functions[sys-menu]}" == "$body" ]] || exit 95
  ' _ "$TEST_SUITE_ROOT"
  [ "$status" -eq 0 ]
  [ "$output" = $'sentinel=scalar\n0' ]
}

# --- Failed lazy loads -------------------------------------------------------

@test "core loading: a failed lazy load restores every public command and load guard of its module" {
  run env -u TEST_TEMP_DIR -u BATS_TEST_DIRNAME ZDX_LAZY_LOAD=1 zsh -f -c '
    emulate -R zsh
    source "$1/functions.zsh" || exit 90
    command mkdir -p "$HOME/fake-modules" || exit 91
    _ZDX_FUNCTIONS_DIR="$HOME/fake-modules"
    local stub_zdx="${functions[zdx]}" stub_menu="${functions[zdx-menu]}"
    print -rl -- "zdx() { print -r -- partial-zdx; }" \
      "typeset -g _ZDX_MENU_SOURCED=1" "return 9" \
      > "$_ZDX_FUNCTIONS_DIR/zdx-menu.zsh"
    zdx-menu 2> "$HOME/first.err"
    print -r -- "menu=$?"
    [[ "${functions[zdx]}" == "$stub_zdx" && "${functions[zdx-menu]}" == "$stub_menu" ]] \
      && print -r -- "stubs=restored"
    print -r -- "guard=${_ZDX_MENU_SOURCED-absent}"
    zdx 2> "$HOME/second.err"
    print -r -- "zdx=$?"
    # Once repaired, the module loads again instead of meeting its own guard.
    print -rl -- "zdx() { print -r -- repaired-zdx; }" "zdx-menu() { :; }" \
      "typeset -g _ZDX_MENU_SOURCED=1" > "$_ZDX_FUNCTIONS_DIR/zdx-menu.zsh"
    zdx
  ' _ "$TEST_SUITE_ROOT"
  [ "$status" -eq 0 ]
  [ "$output" = $'menu=9\nstubs=restored\nguard=absent\nzdx=9\nrepaired-zdx' ]
}

@test "core loading: a failed lazy load keeps user overrides in force" {
  printf '%s\n' 'zdx() { print -r -- override-zdx; }' \
    > "$TRUST_HOME/.config/zdx/overrides.zsh"
  chmod -- 600 "$TRUST_HOME/.config/zdx/overrides.zsh"
  run env -u TEST_TEMP_DIR -u BATS_TEST_DIRNAME HOME="$TRUST_HOME" ZDX_LAZY_LOAD=1 zsh -f -c '
    emulate -R zsh
    source "$1/functions.zsh" || exit 90
    command mkdir -p "$HOME/fake-modules" || exit 91
    _ZDX_FUNCTIONS_DIR="$HOME/fake-modules"
    print -rl -- "zdx() { print -r -- partial-zdx; }" "return 9" \
      > "$_ZDX_FUNCTIONS_DIR/zdx-menu.zsh"
    zdx-menu 2> /dev/null
    print -r -- "menu=$?"
    zdx
  ' _ "$TEST_SUITE_ROOT"
  [ "$status" -eq 0 ]
  [ "$output" = $'menu=9\noverride-zdx' ]
}

# --- Trusted-directory link chains -------------------------------------------

@test "core loading: every resolver refuses a second link hop that another user owns" {
  mkdir -m 700 "$TEST_TEMP_DIR/physical" "$TEST_TEMP_DIR/physical/tmp"
  ln -s "$TEST_TEMP_DIR/physical" "$TEST_TEMP_DIR/foreign-hop"
  ln -s "$TEST_TEMP_DIR/foreign-hop" "$TEST_TEMP_DIR/owned-alias"
  export CORE_REQUESTED="$TEST_TEMP_DIR/owned-alias/tmp"
  export CORE_FAKE_UIDS="$TEST_TEMP_DIR/foreign-hop=$(( $(id -u) + 4242 ))"
  run run_zsh "$_core_fake_owners $_core_resolve_all"
  [ "$status" -eq 0 ]
  [ "$output" = $'_zdx_resolve_trusted_dir=refused:\n_sys_resolve_trusted_dir=refused:\n_dev_resolve_trusted_dir=refused:' ]

  # A root-owned alias whose target is an owned link: that link is the final
  # directory, which an owned link may never be.
  ln -s "$TEST_TEMP_DIR/physical/tmp" "$TEST_TEMP_DIR/owned-final"
  ln -s "$TEST_TEMP_DIR/owned-final" "$TEST_TEMP_DIR/system-alias"
  export CORE_REQUESTED="$TEST_TEMP_DIR/system-alias"
  export CORE_FAKE_UIDS="$TEST_TEMP_DIR/system-alias=$(file_owner_uid /)"
  run run_zsh "$_core_fake_owners $_core_resolve_all"
  [ "$status" -eq 0 ]
  [ "$output" = $'_zdx_resolve_trusted_dir=refused:\n_sys_resolve_trusted_dir=refused:\n_dev_resolve_trusted_dir=refused:' ]
}

@test "core loading: chains of owned and system links resolve to the canonical directory" {
  mkdir -m 700 "$TEST_TEMP_DIR/physical" "$TEST_TEMP_DIR/physical/tmp" \
    "$TEST_TEMP_DIR/dots"
  ln -s "$TEST_TEMP_DIR/physical" "$TEST_TEMP_DIR/hop-two"
  ln -s "$TEST_TEMP_DIR/hop-two" "$TEST_TEMP_DIR/hop-one"
  ln -s ../hop-one/../physical "$TEST_TEMP_DIR/dots/relative"
  ln -s physical/tmp/ "$TEST_TEMP_DIR/system-alias"
  local expected="$TEST_TEMP_DIR/physical/tmp" requested
  export CORE_FAKE_UIDS="$TEST_TEMP_DIR/system-alias=$(file_owner_uid /)"
  for requested in "$TEST_TEMP_DIR/hop-one/tmp" "$TEST_TEMP_DIR/dots/relative/tmp/" \
    "$TEST_TEMP_DIR/system-alias"; do
    export CORE_REQUESTED="$requested"
    run run_zsh "$_core_fake_owners $_core_resolve_all"
    [ "$status" -eq 0 ]
    [ "$output" = "_zdx_resolve_trusted_dir=accepted:$expected"$'\n'"_sys_resolve_trusted_dir=accepted:$expected"$'\n'"_dev_resolve_trusted_dir=accepted:$expected" ]
  done
}

@test "core loading: a link loop is refused within the link limit" {
  ln -s "$TEST_TEMP_DIR/loop-b" "$TEST_TEMP_DIR/loop-a"
  ln -s "$TEST_TEMP_DIR/loop-a" "$TEST_TEMP_DIR/loop-b"
  export CORE_REQUESTED="$TEST_TEMP_DIR/loop-a/tmp" CORE_FAKE_UIDS=""
  run run_zsh "$_core_fake_owners $_core_resolve_all"
  [ "$status" -eq 0 ]
  [ "$output" = $'_zdx_resolve_trusted_dir=refused:\n_sys_resolve_trusted_dir=refused:\n_dev_resolve_trusted_dir=refused:' ]
}

# --- Definitions without a reader --------------------------------------------

@test "core loading: the core defines no private helper or state without a runtime reader" {
  run run_zsh '
    local name=""
    for name in _zdx_core_fzf _zdx_spinner; do
      (( ! ${+functions[$name]} )) || print -r -- "defined=$name"
    done
    (( ! ${+_ZDX_REFUSED_USER_FILES} )) || print -r -- "defined=_ZDX_REFUSED_USER_FILES"
    print -r -- checked
  '
  [ "$status" -eq 0 ]
  [ "$output" = checked ]
}
