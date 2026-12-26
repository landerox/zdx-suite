#!/usr/bin/env bats
# shellcheck disable=SC2016
#
# How the launcher reaches a shell: the Oh My Zsh wrapper and the completions
# it registers, the load sentinels of the launcher files, and the fixed help,
# version and diagnostic text that the launcher prints before a suite runs.

setup() {
  load test_helper

  # Zsh helpers for the wrapper cases. A case sources this file first.
  export LAUNCHER_FIXTURE="$TEST_TEMP_DIR/launcher-fixture.zsh"
  cat > "$LAUNCHER_FIXTURE" <<'ZSH'
# Records each binding the wrapper requests, as compdef does after compinit.
compdef() {
  print -r -- "$*" >> "$HOME/compdef.calls"
}

# stdout: the completion functions bound so far, in call order.
_launcher_registered() {
  local -a calls=() names=()
  [[ -s "$HOME/compdef.calls" ]] && calls=("${(@f)$(<"$HOME/compdef.calls")}")
  names=("${(@)calls%% *}")
  print -r -- "registered=${(j:,:)names}"
}

# stdout: the owned completion functions that this shell defines.
_launcher_defined() {
  local -a names=("${(@ok)functions[(I)_(dev|sys|zdx)-menu]}")
  print -r -- "defined=${(j:,:)names}"
}

# Makes zstat report one exact path as owned by another user. Only the uid
# of that path changes in the caller's array.
_launcher_fake_owner() {
  zmodload -F zsh/stat b:zstat || return 1
  typeset -g LAUNCHER_FAKE_PATH="$1"
  zstat() {
    builtin zstat "$@" || return
    local array_name="" argument="" previous=""
    for argument in "$@"; do
      [[ "$previous" == -*H ]] && array_name="$argument"
      previous="$argument"
    done
    [[ -n "$array_name" && "${@[-1]}" == "$LAUNCHER_FAKE_PATH" ]] || return 0
    local -A observed=("${(@kvP)array_name}")
    observed[uid]=$(( EUID + 4242 ))
    set -A "$array_name" "${(@kv)observed}"
  }
}
ZSH
}

teardown() {
  cleanup_sandbox
}

# A private copy of the wrapper and of the owned files it loads, with the
# modes of a reviewed checkout, so a case can damage it. User-local modules
# of the checkout are left out. Usage: _launcher_copy [NAME]
_launcher_copy() {
  LAUNCHER_COPY="$TEST_TEMP_DIR/launcher-copy${1:+-$1}"
  export LAUNCHER_COPY
  mkdir -p "$LAUNCHER_COPY/functions"
  cp "$TEST_SUITE_ROOT/zdx-suite.plugin.zsh" "$TEST_SUITE_ROOT/functions.zsh" \
    "$LAUNCHER_COPY/"
  cp -R "$TEST_SUITE_ROOT/completions" "$LAUNCHER_COPY/"
  local suite launcher_file
  for suite in dev sys; do
    cp "$TEST_SUITE_ROOT/functions/$suite-menu.zsh" \
      "$TEST_SUITE_ROOT/functions/$suite-common.zsh" "$LAUNCHER_COPY/functions/"
    cp -R "$TEST_SUITE_ROOT/functions/$suite" "$LAUNCHER_COPY/functions/"
  done
  for launcher_file in common menu version; do
    cp "$TEST_SUITE_ROOT/functions/zdx-$launcher_file.zsh" "$LAUNCHER_COPY/functions/"
  done
  chmod -- 755 "$LAUNCHER_COPY" "$LAUNCHER_COPY/completions"
  chmod -- 644 "$LAUNCHER_COPY/completions"/_*-menu
}

# Sources the wrapper of the damaged copy in a lazy shell that has compdef,
# and proves that the refusal is clean: status 1, no sentinel, no loader
# variable or helper left behind, and the public commands still registered.
# With an argument, zstat first reports that path as owned by another user.
# stdout: the wrapper's messages, the completions bound and defined before it
# stopped, and whether the completions directory entered fpath.
_launcher_refusal() {
  : > "$HOME/compdef.calls"
  LAUNCHER_FOREIGN_PATH="${1-}" env -u TEST_TEMP_DIR -u BATS_TEST_DIRNAME \
    ZDX_LAZY_LOAD=1 zsh -f -c '
    emulate -R zsh
    source "$LAUNCHER_FIXTURE" || exit 90
    if [[ -n "$LAUNCHER_FOREIGN_PATH" ]]; then
      _launcher_fake_owner "$LAUNCHER_FOREIGN_PATH" || exit 91
    fi
    source "$LAUNCHER_COPY/zdx-suite.plugin.zsh" \
      > "$HOME/wrapper.out" 2> "$HOME/wrapper.err"
    (( $? == 1 )) || exit 92
    [[ ! -s "$HOME/wrapper.out" && -z "${_ZDX_PLUGIN_SOURCED-}" ]] || exit 93
    (( ! ${+_zdx_plugin_dir} && ! ${+_zdx_plugin_source_rc} \
      && ! ${+_zdx_completion_dir} \
      && ! ${+functions[_zdx_register_completion_file]} )) || exit 94
    (( ${+functions[zdx]} && ${+functions[sys-menu]} )) || exit 95
    print -r -- "$(<"$HOME/wrapper.err")"
    _launcher_registered
    _launcher_defined
    if (( ${fpath[(Ie)$LAUNCHER_COPY/completions]} )); then
      print -r -- "fpath=listed"
    else
      print -r -- "fpath=absent"
    fi
  '
}

# The expected report of _launcher_refusal for an unsafe directory.
_launcher_directory_refused() {
  local reason="${1:-refusing an unsafe completions directory: $LAUNCHER_COPY/completions must be a directory of yours that no other user can write. To restrict the checkout: chmod -R -- go-w $LAUNCHER_COPY}"
  printf '%s\n%s\n%s\n%s' "zdx-suite.plugin.zsh: $reason" \
    'registered=' 'defined=' 'fpath=absent'
}

# The expected report of _launcher_refusal for an unsafe _sys-menu file: the
# first completion is bound and the wrapper stops at the refused one.
_launcher_file_refused() {
  printf '%s\n%s\n%s\n%s' 'zdx-suite.plugin.zsh: failed to register _sys-menu' \
    'registered=_dev-menu' 'defined=_dev-menu' 'fpath=listed'
}

# --- Help ---------------------------------------------------------------------

@test "launcher loading: help prints from a builtin without a temporary file or an external program" {
  run zsh -f -c '
    emulate -R zsh
    source "$1/functions/zdx-menu.zsh" || exit 90
    # No program can be started and no here-document file can be created.
    path=("$HOME/no-programs")
    TMPPREFIX="$HOME/no-such-directory/zsh"
    local entrypoint=""
    for entrypoint in zdx zdx-menu; do
      "$entrypoint" --help > "$HOME/$entrypoint.stdout" \
        2> "$HOME/$entrypoint.stderr" || exit 91
      [[ ! -s "$HOME/$entrypoint.stdout" ]] || exit 92
    done
  ' _ "$TEST_SUITE_ROOT"

  [ "$status" -eq 0 ]
  [ -z "$output" ]
  [ "$(head -n 1 "$HOME/zdx.stderr")" = 'Usage:' ]
  grep -Fxq '  zdx                      Open the interactive launcher' "$HOME/zdx.stderr"
  grep -Fxq '  zdx <suite> [args]       Run a suite directly' "$HOME/zdx.stderr"
  grep -Fxq '  dev                      Project checks, updates, and cleanup' "$HOME/zdx.stderr"
  grep -Fxq '  sys                      System diagnostics, updates, and cleanup' "$HOME/zdx.stderr"
  grep -Fxq '  -v, --version, version   Show the installed ZDX version' "$HOME/zdx.stderr"
  [ "$(wc -l < "$HOME/zdx.stderr")" -eq 11 ]
  [ "$(head -n 1 "$HOME/zdx-menu.stderr")" = 'Usage:' ]
  grep -Fxq '  zdx-menu                 Open the interactive launcher' "$HOME/zdx-menu.stderr"
  grep -Fxq 'Use `zdx <suite> [args]` for direct suite dispatch.' "$HOME/zdx-menu.stderr"
  [ "$(wc -l < "$HOME/zdx-menu.stderr")" -eq 7 ]
}

# --- Version ------------------------------------------------------------------

# Loads the copied launcher without the core and asks for its version.
# stdout: the status; the streams stay in the sandbox for the caller.
_launcher_version() {
  zsh -f -c '
    emulate -R zsh
    source "$LAUNCHER_COPY/functions/zdx-menu.zsh" || exit 90
    zdx --version > "$HOME/version.stdout" 2> "$HOME/version.stderr"
    print -r -- "status=$?"
  '
}

@test "launcher loading: version refuses a symbolic link in place of the release module" {
  _launcher_copy
  mkdir "$TEST_TEMP_DIR/outside"
  printf '%s\n' 'typeset -g _ZDX_RELEASE_VERSION="6.6.6"' \
    ': > "$HOME/outside-module-ran"' > "$TEST_TEMP_DIR/outside/zdx-version.zsh"
  rm -f -- "$LAUNCHER_COPY/functions/zdx-version.zsh"
  ln -s "$TEST_TEMP_DIR/outside/zdx-version.zsh" \
    "$LAUNCHER_COPY/functions/zdx-version.zsh"

  run _launcher_version

  [ "$status" -eq 0 ]
  [ "$output" = 'status=1' ]
  [ ! -s "$HOME/version.stdout" ]
  grep -Fq 'zdx-version.zsh' "$HOME/version.stderr"
  [ ! -e "$HOME/outside-module-ran" ]
}

@test "launcher loading: version fails without the release module instead of reporting an unknown version" {
  _launcher_copy
  rm -f -- "$LAUNCHER_COPY/functions/zdx-version.zsh"

  run _launcher_version

  [ "$status" -eq 0 ]
  [ "$output" = 'status=1' ]
  [ ! -s "$HOME/version.stdout" ]
  grep -Fq 'zdx-version.zsh' "$HOME/version.stderr"
}

@test "launcher loading: version reports a release module that fails or defines no release" {
  _launcher_copy
  local module
  for module in 'return 9' ': defines no release'; do
    printf '%s\n' "$module" > "$LAUNCHER_COPY/functions/zdx-version.zsh"

    run _launcher_version

    [ "$status" -eq 0 ]
    [ "$output" = 'status=1' ]
    [ ! -s "$HOME/version.stdout" ]
    grep -Fq 'zdx-version.zsh' "$HOME/version.stderr"
  done
}

@test "launcher loading: version keeps the status of an interrupted release module" {
  _launcher_copy
  local code
  for code in 130 143; do
    printf 'return %s\n' "$code" > "$LAUNCHER_COPY/functions/zdx-version.zsh"

    run _launcher_version

    [ "$status" -eq 0 ]
    [ "$output" = "status=$code" ]
    [ ! -s "$HOME/version.stdout" ]
  done
}

@test "launcher loading: version loads the release module of a checkout reached through a symbolic link" {
  _launcher_copy
  ln -s "$LAUNCHER_COPY" "$TEST_TEMP_DIR/plugin-link"
  local release=""
  release=$(sed -nE 's/^typeset -g _ZDX_RELEASE_VERSION="([^"]+)".*/\1/p' \
    "$LAUNCHER_COPY/functions/zdx-version.zsh")
  [ -n "$release" ]

  run zsh -f -c '
    emulate -R zsh
    source "$1/functions/zdx-menu.zsh" || exit 90
    zdx --version 2> "$HOME/version.stderr" || exit 91
    [[ ! -s "$HOME/version.stderr" ]] || exit 92
  ' _ "$TEST_TEMP_DIR/plugin-link"

  [ "$status" -eq 0 ]
  [ "$output" = "ZDX (Zsh Developer Experience) v$release" ]
}

# --- Load sentinels -----------------------------------------------------------

@test "launcher loading: no load sentinel is exported from an ALL_EXPORT shell" {
  local pair
  for pair in zdx-suite.plugin.zsh:_ZDX_PLUGIN_SOURCED \
    functions/zdx-menu.zsh:_ZDX_MENU_SOURCED \
    functions/zdx-common.zsh:_ZDX_COMMON_SOURCED; do
    run env -u TEST_TEMP_DIR -u BATS_TEST_DIRNAME ZDX_LAZY_LOAD=1 zsh -f -c '
      emulate -R zsh
      setopt all_export
      source "$1/$2" || exit 91
      unsetopt all_export
      [[ -n "${(P)3-}" ]] || exit 92
      print -r -- "$3=${parameters[$3]-}"
    ' _ "$TEST_SUITE_ROOT" "${pair%%:*}" "${pair##*:}"

    [ "$status" -eq 0 ]
    [ "$output" = "${pair##*:}=scalar" ]
  done
}

@test "launcher loading: the wrapper sourced inside a function leaves one global sentinel that is not exported" {
  run env -u TEST_TEMP_DIR -u BATS_TEST_DIRNAME ZDX_LAZY_LOAD=1 zsh -f -c '
    emulate -R zsh
    # Oh My Zsh sources each plugin from inside a function.
    _launcher_plugin_source() { source "$1/zdx-suite.plugin.zsh" }
    setopt all_export
    _launcher_plugin_source "$1" || exit 91
    unsetopt all_export
    (( ${+functions[zdx]} && ${+functions[sys-menu]} )) || exit 92
    print -r -- "sentinel=${parameters[_ZDX_PLUGIN_SOURCED]-absent}"
  ' _ "$TEST_SUITE_ROOT"

  [ "$status" -eq 0 ]
  [ "$output" = 'sentinel=scalar' ]
}

@test "launcher loading: an inherited wrapper sentinel does not stop a new shell from loading" {
  run env -u TEST_TEMP_DIR -u BATS_TEST_DIRNAME ZDX_LAZY_LOAD=1 \
    _ZDX_PLUGIN_SOURCED=1 _ZDX_MENU_SOURCED=1 _ZDX_COMMON_SOURCED=1 zsh -f -c '
    emulate -R zsh
    source "$LAUNCHER_FIXTURE" || exit 90
    source "$1/zdx-suite.plugin.zsh" || exit 91
    (( ${+functions[zdx]} && ${+functions[zdx-menu]} \
      && ${+functions[sys-menu]} && ${+functions[dev-menu]} )) || exit 92
    zdx --help > "$HOME/help.stdout" 2> "$HOME/help.stderr" || exit 93
    [[ ! -s "$HOME/help.stdout" && "$(<"$HOME/help.stderr")" == Usage:* ]] || exit 94
    (( ${+functions[_zdx_interactive]} && ${+functions[_zdx_dispatch_suite]} )) || exit 95
    # What this shell sets is its own: the next shell inherits no sentinel.
    local sentinel=""
    for sentinel in _ZDX_PLUGIN_SOURCED _ZDX_MENU_SOURCED _ZDX_COMMON_SOURCED; do
      [[ "${parameters[$sentinel]-}" == scalar ]] || exit 96
    done
    _launcher_registered
  ' _ "$TEST_SUITE_ROOT"

  [ "$status" -eq 0 ]
  [ "$output" = 'registered=_dev-menu,_sys-menu,_zdx-menu' ]
}

@test "launcher loading: inherited launcher sentinels do not stop the standalone loader" {
  local inherited
  for inherited in _ZDX_MENU_SOURCED _ZDX_COMMON_SOURCED \
    '_ZDX_MENU_SOURCED _ZDX_COMMON_SOURCED'; do
    # shellcheck disable=SC2086 # one environment assignment per sentinel
    run env ${inherited// /=1 }=1 zsh -f -c '
      emulate -R zsh
      source "$1/functions/zdx-menu.zsh" > "$HOME/loader.out" 2> "$HOME/loader.err" \
        || exit 91
      [[ ! -s "$HOME/loader.out" && ! -s "$HOME/loader.err" ]] || exit 92
      (( ${+functions[zdx]} && ${+functions[zdx-menu]} \
        && ${+functions[_zdx_interactive]} \
        && ${+functions[_zdx_dispatch_suite]} )) || exit 93
      zdx --help 2> "$HOME/help.stderr" || exit 94
      [[ "$(<"$HOME/help.stderr")" == Usage:* ]] || exit 95
    ' _ "$TEST_SUITE_ROOT"

    [ "$status" -eq 0 ]
    [ -z "$output" ]
  done

  run env _ZDX_COMMON_SOURCED=1 zsh -f -c '
    emulate -R zsh
    source "$1/functions/zdx-common.zsh" || exit 91
    (( ${+functions[_zdx_interactive]} && ${+functions[_zdx_dispatch_suite]} \
      && ${+functions[_zdx_error]} )) || exit 92
  ' _ "$TEST_SUITE_ROOT"

  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "launcher loading: a shell started from an ALL_EXPORT session never reports a load without its commands" {
  cat > "$HOME/child.zsh" <<'ZSH'
emulate -R zsh
source "$1/zdx-suite.plugin.zsh" > "$HOME/child.out" 2> "$HOME/child.err"
local -i child_rc=$?
if (( child_rc == 0 )); then
  (( ${+functions[zdx]} && ${+functions[sys-menu]} )) || exit 31
  [[ -n "${_ZDX_PLUGIN_SOURCED-}" ]] || exit 32
else
  print -u2 -r -- "$(<"$HOME/child.err")"
  exit 33
fi
ZSH

  run env -u TEST_TEMP_DIR -u BATS_TEST_DIRNAME ZDX_LAZY_LOAD=1 zsh -f -c '
    emulate -R zsh
    setopt all_export
    source "$1/zdx-suite.plugin.zsh" || exit 91
    unsetopt all_export
    command zsh -f "$HOME/child.zsh" "$1"
  ' _ "$TEST_SUITE_ROOT"

  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "launcher loading: sourcing the wrapper again is silent and repeats no registration" {
  run env -u TEST_TEMP_DIR -u BATS_TEST_DIRNAME ZDX_LAZY_LOAD=1 zsh -f -c '
    emulate -R zsh
    source "$LAUNCHER_FIXTURE" || exit 90
    source "$1/zdx-suite.plugin.zsh" || exit 91
    _launcher_registered
    source "$1/zdx-suite.plugin.zsh" > "$HOME/again.out" 2> "$HOME/again.err" \
      || exit 92
    [[ ! -s "$HOME/again.out" && ! -s "$HOME/again.err" ]] || exit 93
    _launcher_registered
  ' _ "$TEST_SUITE_ROOT"

  [ "$status" -eq 0 ]
  [ "$output" = $'registered=_dev-menu,_sys-menu,_zdx-menu\nregistered=_dev-menu,_sys-menu,_zdx-menu' ]
}

# --- Loader dependencies ------------------------------------------------------

@test "launcher loading: neither a linked core nor its linked compiled companion is sourced" {
  _launcher_copy
  mv "$LAUNCHER_COPY/functions.zsh" "$HOME/original.zsh"
  printf '%s\n' 'print -r -- untrusted > "$HOME/loaded"' > "$HOME/functions.zsh"
  zsh -f -c 'emulate -R zsh; zcompile -- "$HOME/functions.zsh"'
  ln -s "$HOME/functions.zsh" "$LAUNCHER_COPY/functions.zsh"
  local target
  for target in functions.zsh functions.zsh.zwc; do
    if [[ "$target" == *.zwc ]]; then
      unlink "$LAUNCHER_COPY/functions.zsh"
      mv "$HOME/original.zsh" "$LAUNCHER_COPY/functions.zsh"
      touch -t 200001010000 "$LAUNCHER_COPY/functions.zsh"
      ln -s "$HOME/functions.zsh.zwc" "$LAUNCHER_COPY/functions.zsh.zwc"
    fi
    run -0 zsh -f -c '
      emulate -R zsh
      source "$LAUNCHER_COPY/zdx-suite.plugin.zsh" 2>"$HOME/error"
      (( $? == 1 && ! ${+_ZDX_PLUGIN_SOURCED} && ! ${+functions[zdx]} ))
    '
    [ ! -e "$HOME/loaded" ]
    grep -Fq 'failed to load functions.zsh' "$HOME/error"
  done
}

@test "launcher loading: repaired suites recover all commands after a late lazy failure" {
  _launcher_copy
  local module suite direct
  for suite in dev sys; do
    case "$suite" in
      dev) module="$LAUNCHER_COPY/functions/dev/dev-clean.zsh" ;;
      sys) module="$LAUNCHER_COPY/functions/sys/sys-ports.zsh" ;;
    esac
    cp "$module" "$HOME/healthy.zsh"
    for direct in 0 1; do
      printf '\nreturn 143\n' >> "$module"
      run -0 env -u TEST_TEMP_DIR -u BATS_TEST_DIRNAME -u ZDX_EAGER_LOAD \
        ZDX_LAZY_LOAD=1 ZDX_DIRECT_COMMANDS="$direct" zsh -f -c '
        emulate -R zsh
        source "$LAUNCHER_COPY/functions.zsh" || exit 80
        local suite="$1" menu="$1-menu" name file
        local -A stubs=()
        local -a guards=()
        for name file in "${(@kv)_ZDX_LAZY_FILES}"; do
          [[ "$file" == "$menu.zsh" ]] || continue
          stubs[$name]="${functions[$name]-}"
        done
        "$menu" --help 2> "$HOME/load.error"
        (( $? == 143 )) || exit 81
        for name in "${(@k)stubs}"; do
          [[ "${functions[$name]-}" == "${stubs[$name]}" ]] || exit 82
        done
        guards=("${(@k)parameters[(I)_${(U)suite}_*_SOURCED]}")
        (( ! ${#guards} )) || exit 83
        command cp "$HOME/healthy.zsh" "$2" || exit 84
        "$menu" --help 2> "$HOME/load.help" || {
          print -r -- "$menu retry status=$? direct=$ZDX_DIRECT_COMMANDS"
          command cat "$HOME/load.error" "$HOME/load.help"
          exit 85
        }
        [[ -s "$HOME/load.help" ]] || exit 86
        for name in "${(@k)stubs}"; do
          (( ${+functions[$name]} )) || exit 87
          [[ "${functions[$name]}" != *"_zdx_lazy_dispatch"* ]] || exit 88
        done
      ' _ "$suite" "$module"
      [ -z "$output" ]
    done
  done
}

@test "launcher loading: the wrapper fails when the core returns without its commands" {
  _launcher_copy
  printf '%s\n' ': a core that defines nothing' > "$LAUNCHER_COPY/functions.zsh"

  run env -u TEST_TEMP_DIR -u BATS_TEST_DIRNAME ZDX_LAZY_LOAD=1 zsh -f -c '
    emulate -R zsh
    source "$LAUNCHER_FIXTURE" || exit 90
    source "$LAUNCHER_COPY/zdx-suite.plugin.zsh" 2> "$HOME/wrapper.err"
    (( $? == 1 )) || exit 91
    [[ -z "${_ZDX_PLUGIN_SOURCED-}" && ! -e "$HOME/compdef.calls" ]] || exit 92
    (( ! ${+_zdx_plugin_dir} && ! ${+_zdx_plugin_source_rc} )) || exit 93
    print -r -- "$(<"$HOME/wrapper.err")"
  '

  [ "$status" -eq 0 ]
  [ "$output" = 'zdx-suite.plugin.zsh: functions.zsh loaded incompletely' ]
}

@test "launcher loading: the wrapper can be retried after its commands disappeared" {
  run env -u TEST_TEMP_DIR -u BATS_TEST_DIRNAME ZDX_LAZY_LOAD=1 zsh -f -c '
    emulate -R zsh
    source "$1/zdx-suite.plugin.zsh" || exit 90
    unfunction sys-menu
    source "$1/zdx-suite.plugin.zsh"
    print -r -- "first=$?"
    source "$1/zdx-suite.plugin.zsh"
    print -r -- "retry=$? command=${+functions[sys-menu]}"
  ' _ "$TEST_SUITE_ROOT"

  [ "$status" -eq 0 ]
  [ "$output" = $'zdx-suite.plugin.zsh: functions.zsh loaded incompletely\nfirst=1\nretry=0 command=1' ]
}

@test "launcher loading: the wrapper keeps the status of a failing core" {
  _launcher_copy
  printf '%s\n' 'return 7' > "$LAUNCHER_COPY/functions.zsh"

  run env -u TEST_TEMP_DIR -u BATS_TEST_DIRNAME ZDX_LAZY_LOAD=1 zsh -f -c '
    emulate -R zsh
    source "$LAUNCHER_FIXTURE" || exit 90
    source "$LAUNCHER_COPY/zdx-suite.plugin.zsh" 2> "$HOME/wrapper.err"
    (( $? == 7 )) || exit 91
    [[ -z "${_ZDX_PLUGIN_SOURCED-}" && ! -e "$HOME/compdef.calls" ]] || exit 92
    (( ! ${+_zdx_plugin_dir} && ! ${+_zdx_plugin_source_rc} )) || exit 93
    print -r -- "$(<"$HOME/wrapper.err")"
  '

  [ "$status" -eq 0 ]
  [ "$output" = 'zdx-suite.plugin.zsh: failed to load functions.zsh' ]
}

@test "launcher loading: a common file that defines no helper fails the loader without a sentinel" {
  _launcher_copy
  printf '%s\n' 'typeset -g _ZDX_COMMON_SOURCED=1' \
    > "$LAUNCHER_COPY/functions/zdx-common.zsh"

  run zsh -f -c '
    emulate -R zsh
    source "$LAUNCHER_COPY/functions/zdx-menu.zsh" 2> "$HOME/loader.err"
    (( $? == 1 )) || exit 91
    [[ -z "${_ZDX_MENU_SOURCED-}" ]] || exit 92
    (( ! ${+functions[zdx]} && ! ${+functions[zdx-menu]} \
      && ! ${+_zdx_menu_loader_dir} && ! ${+_zdx_menu_common_file} )) || exit 93
    print -r -- "$(<"$HOME/loader.err")"
  '

  [ "$status" -eq 0 ]
  [ "$output" = 'zdx-menu.zsh: zdx-common.zsh loaded incompletely' ]
}

@test "launcher loading: the loader refuses a symbolic link in place of its common file" {
  _launcher_copy
  mv "$LAUNCHER_COPY/functions/zdx-common.zsh" "$TEST_TEMP_DIR/zdx-common.real"
  ln -s "$TEST_TEMP_DIR/zdx-common.real" "$LAUNCHER_COPY/functions/zdx-common.zsh"

  run zsh -f -c '
    emulate -R zsh
    source "$LAUNCHER_COPY/functions/zdx-menu.zsh" 2> "$HOME/loader.err"
    (( $? == 1 )) || exit 91
    [[ -z "${_ZDX_MENU_SOURCED-}" && -z "${_ZDX_COMMON_SOURCED-}" ]] || exit 92
    (( ! ${+functions[zdx]} && ! ${+functions[_zdx_interactive]} \
      && ! ${+_zdx_menu_loader_dir} && ! ${+_zdx_menu_common_file} )) || exit 93
    print -r -- "$(<"$HOME/loader.err")"
  '

  [ "$status" -eq 0 ]
  [ "$output" = 'zdx-menu.zsh: failed to load zdx-common.zsh' ]
}

# --- Completion registration --------------------------------------------------

@test "launcher loading: a completion that is already loaded does not fail the wrapper" {
  run env -u TEST_TEMP_DIR -u BATS_TEST_DIRNAME ZDX_LAZY_LOAD=1 zsh -f -c '
    emulate -R zsh
    source "$LAUNCHER_FIXTURE" || exit 90
    fpath=("$1/completions" "${fpath[@]}")
    autoload -Uz _zdx-menu || exit 91
    autoload +X _zdx-menu || exit 92
    source "$1/zdx-suite.plugin.zsh" || exit 93
    [[ -n "${_ZDX_PLUGIN_SOURCED-}" ]] || exit 94
    _launcher_registered
    _launcher_defined
  ' _ "$TEST_SUITE_ROOT"

  [ "$status" -eq 0 ]
  [ "$output" = $'registered=_dev-menu,_sys-menu,_zdx-menu\ndefined=_dev-menu,_sys-menu,_zdx-menu' ]
}

@test "launcher loading: a failed completion registration can be retried in the same shell" {
  use_test_accounts shared
  _launcher_copy
  chmod -- 664 "$LAUNCHER_COPY/completions/_sys-menu"

  run env -u TEST_TEMP_DIR -u BATS_TEST_DIRNAME ZDX_LAZY_LOAD=1 zsh -f -c '
    emulate -R zsh
    source "$LAUNCHER_FIXTURE" || exit 90
    source "$LAUNCHER_COPY/zdx-suite.plugin.zsh" 2> "$HOME/first.err"
    (( $? == 1 )) || exit 91
    [[ "$(<"$HOME/first.err")" == "zdx-suite.plugin.zsh: failed to register _sys-menu" ]] \
      || exit 92
    [[ -z "${_ZDX_PLUGIN_SOURCED-}" ]] || exit 93
    _launcher_registered
    command chmod -- 644 "$LAUNCHER_COPY/completions/_sys-menu" || exit 94
    : > "$HOME/compdef.calls"
    source "$LAUNCHER_COPY/zdx-suite.plugin.zsh" || exit 95
    [[ -n "${_ZDX_PLUGIN_SOURCED-}" ]] || exit 96
    _launcher_registered
  '

  [ "$status" -eq 0 ]
  [ "$output" = $'registered=_dev-menu\nregistered=_dev-menu,_sys-menu,_zdx-menu' ]
}

@test "launcher loading: completions hold the text of the verified files, not an earlier fpath entry" {
  mkdir "$HOME/shadow"
  printf '%s\n' '#compdef zdx zdx-menu' 'print -r -- SHADOW_COMPLETION' \
    > "$HOME/shadow/_zdx-menu"

  run env -u TEST_TEMP_DIR -u BATS_TEST_DIRNAME ZDX_LAZY_LOAD=1 zsh -f -c '
    emulate -R zsh
    source "$LAUNCHER_FIXTURE" || exit 90
    # The owned directory is already listed, behind one that shadows a name.
    fpath=("$HOME/shadow" "$1/completions" "${fpath[@]}")
    source "$1/zdx-suite.plugin.zsh" || exit 91
    [[ "${functions[_zdx-menu]-}" != *SHADOW_COMPLETION* ]] || exit 92
    local name=""
    for name in _dev-menu _sys-menu _zdx-menu; do
      () {
        emulate -L zsh
        unsetopt aliases
        functions[_launcher_reference]="$(<"$1")"
      } "$1/completions/$name"
      [[ -n "${functions[$name]-}" \
        && "${functions[$name]}" == "${functions[_launcher_reference]-}" ]] || exit 93
    done
    _launcher_registered
  ' _ "$TEST_SUITE_ROOT"

  [ "$status" -eq 0 ]
  [ "$output" = 'registered=_dev-menu,_sys-menu,_zdx-menu' ]
}

@test "launcher loading: user aliases do not change a registered completion" {
  run env -u TEST_TEMP_DIR -u BATS_TEST_DIRNAME ZDX_LAZY_LOAD=1 zsh -f -c '
    emulate -R zsh
    source "$LAUNCHER_FIXTURE" || exit 90
    alias _describe="print -r -- ALIASED; _describe"
    source "$1/zdx-suite.plugin.zsh" || exit 91
    _launcher_registered
    for name in _dev-menu _sys-menu _zdx-menu; do
      [[ "${functions[$name]}" == *_describe* \
        && "${functions[$name]}" != *ALIASED* ]] || exit 92
    done
  ' _ "$TEST_SUITE_ROOT"

  [ "$status" -eq 0 ]
  [ "$output" = 'registered=_dev-menu,_sys-menu,_zdx-menu' ]
}

@test "launcher loading: a compiled companion cannot replace a verified completion" {
  mkdir "$HOME/shadow"
  printf '%s\n' '#compdef zdx zdx-menu' 'print -r -- SHADOW_COMPLETION' \
    > "$HOME/shadow/_zdx-menu"
  local companion
  for companion in per-file:completions/_zdx-menu.zwc digest:completions.zwc; do
    _launcher_copy "${companion%%:*}"
    : > "$HOME/compdef.calls"

    run env -u TEST_TEMP_DIR -u BATS_TEST_DIRNAME ZDX_LAZY_LOAD=1 zsh -f -c '
      emulate -R zsh
      source "$LAUNCHER_FIXTURE" || exit 90
      zcompile "$LAUNCHER_COPY/$1" "$HOME/shadow/_zdx-menu" || exit 91
      # Control: loading by name from this directory takes the companion.
      () {
        local -a fpath=("$LAUNCHER_COPY/completions")
        autoload -Uz _zdx-menu && autoload +X _zdx-menu
      } || exit 92
      [[ "${functions[_zdx-menu]-}" == *SHADOW_COMPLETION* ]] || exit 93
      unfunction _zdx-menu || exit 94
      source "$LAUNCHER_COPY/zdx-suite.plugin.zsh" || exit 95
      [[ "${functions[_zdx-menu]-}" != *SHADOW_COMPLETION* \
        && "${functions[_zdx-menu]-}" == *zdx_suites* ]] || exit 96
      _launcher_registered
    ' _ "${companion##*:}"

    [ "$status" -eq 0 ]
    [ "$output" = 'registered=_dev-menu,_sys-menu,_zdx-menu' ]
  done
}

# --- Completion refusals ------------------------------------------------------

@test "launcher loading: a symbolic link or a file in place of the completions directory is refused" {
  _launcher_copy link
  mv "$LAUNCHER_COPY/completions" "$LAUNCHER_COPY/completions-real"
  ln -s "$LAUNCHER_COPY/completions-real" "$LAUNCHER_COPY/completions"

  run _launcher_refusal

  [ "$status" -eq 0 ]
  [ "$output" = "$(_launcher_directory_refused)" ]

  _launcher_copy file
  mv "$LAUNCHER_COPY/completions" "$LAUNCHER_COPY/completions-real"
  printf '%s\n' '#compdef zdx' > "$LAUNCHER_COPY/completions"

  run _launcher_refusal

  [ "$status" -eq 0 ]
  [ "$output" = "$(_launcher_directory_refused)" ]
}

@test "launcher loading: a completions directory that group or others can write is refused" {
  use_test_accounts shared
  local mode
  for mode in 775 757; do
    _launcher_copy "$mode"
    chmod -- "$mode" "$LAUNCHER_COPY/completions"

    run _launcher_refusal

    [ "$status" -eq 0 ]
    [ "$output" = "$(_launcher_directory_refused)" ]
  done
}

@test "launcher loading: a checkout written under umask 002 loads unless its group has another member" {
  use_test_accounts private
  _launcher_copy
  chmod -R -- go=u-w,g+w "$LAUNCHER_COPY"
  [ "$(file_mode "$LAUNCHER_COPY/completions")" = 775 ]
  [ "$(file_mode "$LAUNCHER_COPY/completions/_sys-menu")" = 664 ]

  run env -u TEST_TEMP_DIR -u BATS_TEST_DIRNAME ZDX_LAZY_LOAD=1 zsh -f -c '
    emulate -R zsh
    source "$LAUNCHER_FIXTURE" || exit 90
    source "$LAUNCHER_COPY/zdx-suite.plugin.zsh" || exit 91
    _launcher_registered
  '
  [ "$status" -eq 0 ]
  [ "$output" = 'registered=_dev-menu,_sys-menu,_zdx-menu' ]

  use_test_accounts shared
  run _launcher_refusal
  [ "$status" -eq 0 ]
  [ "$output" = "$(_launcher_directory_refused)" ]
}

@test "launcher loading: a completions directory owned by another user is refused" {
  _launcher_copy

  run _launcher_refusal "$LAUNCHER_COPY/completions"

  [ "$status" -eq 0 ]
  [ "$output" = "$(_launcher_directory_refused)" ]
}

@test "launcher loading: a missing completions directory is reported and nothing is registered" {
  _launcher_copy
  mv "$LAUNCHER_COPY/completions" "$TEST_TEMP_DIR/completions-moved"

  run _launcher_refusal

  [ "$status" -eq 0 ]
  [ "$output" = "$(_launcher_directory_refused 'could not inspect the completions directory')" ]
}

@test "launcher loading: a completion file that is a symbolic link is refused" {
  _launcher_copy
  mv "$LAUNCHER_COPY/completions/_sys-menu" "$TEST_TEMP_DIR/_sys-menu.real"
  ln -s "$TEST_TEMP_DIR/_sys-menu.real" "$LAUNCHER_COPY/completions/_sys-menu"

  run _launcher_refusal

  [ "$status" -eq 0 ]
  [ "$output" = "$(_launcher_file_refused)" ]
}

@test "launcher loading: a completion file that group or others can write is refused" {
  use_test_accounts shared
  local mode
  for mode in 664 646; do
    _launcher_copy "$mode"
    chmod -- "$mode" "$LAUNCHER_COPY/completions/_sys-menu"

    run _launcher_refusal

    [ "$status" -eq 0 ]
    [ "$output" = "$(_launcher_file_refused)" ]
  done
}

@test "launcher loading: a completion file owned by another user is refused" {
  _launcher_copy

  run _launcher_refusal "$LAUNCHER_COPY/completions/_sys-menu"

  [ "$status" -eq 0 ]
  [ "$output" = "$(_launcher_file_refused)" ]
}

@test "launcher loading: a completion file with a second hard link, no content or more than 1 MiB is refused" {
  local kind
  for kind in hard-link empty oversized; do
    _launcher_copy "$kind"
    case "$kind" in
      hard-link)
        ln "$LAUNCHER_COPY/completions/_sys-menu" "$TEST_TEMP_DIR/_sys-menu.second"
        ;;
      empty)
        : > "$LAUNCHER_COPY/completions/_sys-menu"
        ;;
      oversized)
        make_sized_file "$LAUNCHER_COPY/completions/_sys-menu" 1048577
        ;;
    esac

    run _launcher_refusal

    [ "$status" -eq 0 ]
    [ "$output" = "$(_launcher_file_refused)" ]
  done
}

@test "launcher loading: a completion file without a valid compdef declaration is refused" {
  local declaration index=0
  for declaration in '# compdef sys-menu' '#compdef ' '#compdef Sys-Menu' \
    '#compdef sys-menu;date' '#compdef -p sys-*' $'#compdef sys-menu\tupdate-system'; do
    index=$((index + 1))
    _launcher_copy "declaration-$index"
    printf '%s\n%s\n' "$declaration" '_message none' \
      > "$LAUNCHER_COPY/completions/_sys-menu"

    run _launcher_refusal

    [ "$status" -eq 0 ]
    [ "$output" = "$(_launcher_file_refused)" ]
  done
}

# --- Launcher messages --------------------------------------------------------

@test "launcher loading: every private helper the launcher defines has a caller in the shipped runtime" {
  run zsh -f -c '
    emulate -R zsh
    source "$1/functions/zdx-menu.zsh" || exit 90
    print -r -l -- "${(@ok)functions[(I)_zdx_*]}"
  ' _ "$TEST_SUITE_ROOT"
  [ "$status" -eq 0 ]
  [ -n "$output" ]

  local -a runtime=("$TEST_SUITE_ROOT/functions.zsh"
    "$TEST_SUITE_ROOT/zdx-suite.plugin.zsh" "$TEST_SUITE_ROOT"/functions/*.zsh
    "$TEST_SUITE_ROOT"/functions/*/*.zsh "$TEST_SUITE_ROOT"/completions/_*
    "$TEST_SUITE_ROOT"/scripts/*)
  local name uses unused=""
  while IFS= read -r name; do
    # Every line that names the helper as a whole word, except its definition.
    uses=$(cat "${runtime[@]}" \
      | grep -Ev "^[[:space:]]*${name}\(\) \{" \
      | grep -Ec "(^|[^A-Za-z0-9_])${name}([^A-Za-z0-9_]|\$)") || true
    [ "$uses" -gt 0 ] || unused+=" $name"
  done <<< "$output"
  if [ -n "$unused" ]; then
    printf 'launcher helpers without a caller:%s\n' "$unused" >&2
    return 1
  fi
}

@test "launcher loading: launcher messages render as the suite messages do" {
  run zsh -f -c '
    emulate -R zsh
    source "$1/functions/zdx-menu.zsh" || exit 90
    source "$1/functions/sys-menu.zsh" || exit 91
    local kind="" text="literal %s text ${(#):-7}"
    for kind in error info; do
      "_zdx_$kind" "$text" > "$HOME/zdx.$kind.stdout" 2> "$HOME/zdx.$kind.plain" \
        || exit 92
      "_sys_$kind" "$text" 2> "$HOME/sys.$kind.plain" || exit 93
      [[ ! -s "$HOME/zdx.$kind.stdout" ]] || exit 94
      [[ "$(<"$HOME/zdx.$kind.plain")" == "$(<"$HOME/sys.$kind.plain")" ]] || exit 95
    done
    # With color, the glyph and the message share the suite color scope.
    _zdx_color_enabled() { return 0 }
    _sys_color_enabled() { return 0 }
    for kind in error info; do
      "_zdx_$kind" "$text" 2> "$HOME/zdx.$kind.color" || exit 96
      "_sys_$kind" "$text" 2> "$HOME/sys.$kind.color" || exit 97
      [[ "$(<"$HOME/zdx.$kind.color")" == "$(<"$HOME/sys.$kind.color")" ]] || exit 98
      [[ "$(<"$HOME/zdx.$kind.color")" == "${(#):-27}["*"m"*"${(#):-27}[0m" ]] || exit 99
    done
  ' _ "$TEST_SUITE_ROOT"

  [ "$status" -eq 0 ]
  [ -z "$output" ]
  [ "$(cat "$HOME/zdx.error.plain")" = '✘ literal %s text ^G' ]
  [ "$(cat "$HOME/zdx.info.plain")" = '➜ literal %s text ^G' ]
}

@test "launcher loading: without fzf the launcher names the requirement and the direct route" {
  local entrypoint
  for entrypoint in zdx zdx-menu; do
    run zsh -f -c '
      emulate -R zsh
      source "$1/functions/zdx-menu.zsh" || exit 90
      path=("$HOME/no-programs")
      "$2" > "$HOME/menu.stdout" 2> "$HOME/menu.stderr"
      print -r -- "status=$?"
      [[ ! -s "$HOME/menu.stdout" ]] || exit 91
    ' _ "$TEST_SUITE_ROOT" "$entrypoint"

    [ "$status" -eq 0 ]
    [ "$output" = 'status=1' ]
    [ "$(cat "$HOME/menu.stderr")" = "✘ fzf is required for the interactive launcher.
➜ Install fzf with your platform package manager, or run 'zdx <suite>' directly." ]
  done
}

@test "launcher loading: neither a Windows nor a world-writable fzf opens the launcher" {
  local entrypoint unusable
  mv "$TEST_MOCK_BIN/fzf" "$HOME/fzf"
  mkdir -p "$HOME/windows/app" "$HOME/windows/tools" "$HOME/opt"
  ln -s "$HOME/windows/app" "$HOME/opt/app"
  for unusable in windows dotted shared; do
    rm -f "$TEST_MOCK_BIN/fzf"
    if [[ "$unusable" == windows ]]; then
      cp "$HOME/fzf" "$TEST_MOCK_BIN/windows.EXE"
      ln -s windows.EXE "$TEST_MOCK_BIN/fzf"
    elif [[ "$unusable" == dotted ]]; then
      # opt/app/../tools reads as opt/tools, but the link leads elsewhere.
      cp "$HOME/fzf" "$HOME/windows/tools/fzf.exe"
      ln -s fzf.exe "$HOME/windows/tools/fzf"
    else
      # The link hides the mode of the program behind it.
      chmod -- 777 "$HOME/fzf"
      ln -s "$HOME/fzf" "$TEST_MOCK_BIN/fzf"
    fi
    # The launcher keeps the rule when it loads without the core.
    for entrypoint in functions.zsh functions/zdx-menu.zsh; do
      run zsh -f -c '
        emulate -R zsh
        [[ "$3" == shared ]] || { OSTYPE=linux-gnu; WSL_DISTRO_NAME=sandbox; }
        [[ "$3" != dotted ]] || path=("$HOME/opt/app/../tools" $path)
        source "$1/$2" || exit 90
        zdx > "$HOME/menu.stdout" 2> "$HOME/menu.stderr"
        print -r -- "status=$?"
      ' _ "$TEST_SUITE_ROOT" "$entrypoint" "$unusable"

      [ "$status" -eq 0 ]
      [ "$output" = 'status=1' ] || { printf '%s %s: %s\n' "$unusable" "$entrypoint" "$output" >&2; false; }
      [ ! -s "$HOME/menu.stdout" ]
      [ ! -s "$MOCK_FZF_ARGS_FILE" ]
      [[ "$(cat "$HOME/menu.stderr")" == *'fzf is required for the interactive launcher.'* ]]
    done
  done
}
