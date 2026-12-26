#!/usr/bin/env bats

setup() {
  load test_helper
  load core_options_test_helper
}

teardown() {
  cleanup_sandbox
}

@test "lazy_loading: stubs are registered instead of eagerly loading in standard shell" {
  run zsh -f -c '
    emulate -R zsh
    unset TEST_TEMP_DIR BATS_TEST_DIRNAME
    source "$TEST_SUITE_ROOT/functions.zsh" || exit 1
    [[ "$functions[sys-menu]" == *_zdx_lazy_dispatch* ]] || exit 2
    (( ! ${+functions[_sys_dispatch]} ))
  '
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "lazy_loading: invoking a menu stub loads and runs the real suite" {
  run zsh -f -c '
    emulate -R zsh
    unset TEST_TEMP_DIR BATS_TEST_DIRNAME
    source "$TEST_SUITE_ROOT/functions.zsh" || exit 1
    (( ! ${+functions[_sys_dispatch]} )) || exit 2
    sys-menu --help > "$HOME/stdout" || exit 3
    (( ${+functions[_sys_dispatch]} )) || exit 4
    [[ "$functions[sys-menu]" != *_zdx_lazy_dispatch* ]]
  '
  [ "$status" -eq 0 ]
  [ ! -s "$HOME/stdout" ]
  [[ "$output" == *"Usage: sys-menu"* ]]
}

@test "lazy_loading: every public command has a cold stub" {
  run zsh -f -c '
    emulate -R zsh
    unset TEST_TEMP_DIR BATS_TEST_DIRNAME
    source "$TEST_SUITE_ROOT/functions.zsh" || exit 1
    local fixture command_name rest suite
    local -i count=0
    for fixture in "$TEST_SUITE_ROOT"/test/fixtures/*-public-commands.tsv; do
      while read -r command_name rest; do
        [[ -z "$command_name" || "$command_name" == \#* ]] && continue
        [[ "${functions[$command_name]-}" == *_zdx_lazy_dispatch* ]] || {
          print -r -- "missing lazy stub: $command_name"
          exit 2
        }
        (( ++count ))
      done < "$fixture"
    done
    (( count == 51 )) || { print -r -- "expected 51 stubs, found $count"; exit 3; }
    for suite in dev sys; do
      (( ! ${+functions[_${suite}_dispatch]} )) || exit 4
    done
  '
  [ "$status" -eq 0 ]
}

@test "lazy_loading: a direct command stub loads its suite on first use" {
  run zsh -f -c '
    emulate -R zsh
    unset TEST_TEMP_DIR BATS_TEST_DIRNAME
    source "$TEST_SUITE_ROOT/functions.zsh" || exit 1
    local suite command_name
    for suite command_name in dev dev-run-all-checks sys update-system; do
      (( ! ${+functions[_${suite}_dispatch]} )) || exit 2
      "$command_name" --help >/dev/null 2>&1 || exit 3
      (( ${+functions[_${suite}_dispatch]} )) || exit 4
      [[ "${functions[$command_name]}" != *_zdx_lazy_dispatch* ]] || exit 5
    done
  '
  [ "$status" -eq 0 ]
}

@test "lazy_loading: ZDX_DIRECT_COMMANDS=0 registers only the entrypoints" {
  run zsh -f -c '
    emulate -R zsh
    unset TEST_TEMP_DIR BATS_TEST_DIRNAME
    export ZDX_DIRECT_COMMANDS=0
    source "$TEST_SUITE_ROOT/functions.zsh" || exit 1
    local name
    for name in dev-menu sys-menu zdx zdx-menu; do
      (( ${+functions[$name]} )) || exit 2
    done
    for name in sys-info update-system dev-run-tests dev-clean-all; do
      (( ! ${+functions[$name]} )) || exit 3
    done
    sys-menu --help >/dev/null 2>&1 || exit 4
    (( ${+functions[sys-info]} ))
  '
  [ "$status" -eq 0 ]
}

@test "lazy_loading: setting ZDX_EAGER_LOAD=1 bypasses lazy loading" {
  run zsh -f -c '
    emulate -R zsh
    unset TEST_TEMP_DIR BATS_TEST_DIRNAME
    export ZDX_EAGER_LOAD=1
    source "$TEST_SUITE_ROOT/functions.zsh" || exit 1
    (( ${+functions[_sys_dispatch]} && ${+functions[_dev_dispatch]} ))
  '
  [ "$status" -eq 0 ]
}

@test "lazy_loading: plugin wrapper preserves the caller's ZSH_CUSTOM" {
  local caller_custom="$HOME/caller's custom"
  mkdir -p "$caller_custom"
  run zsh -f -c '
    emulate -R zsh
    export ZSH_CUSTOM="$1" ZDX_EAGER_LOAD=1
    source "$TEST_SUITE_ROOT/zdx-suite.plugin.zsh" || exit 1
    [[ "$ZSH_CUSTOM" == "$1" ]]
  ' _ "$caller_custom"
  [ "$status" -eq 0 ]
}

@test "lazy_loading: plugin registers nested completions after compinit ordering" {
  local custom="$HOME/shell config"
  mkdir -p "$custom/plugins"
  ln -s "$TEST_SUITE_ROOT" "$custom/plugins/zdx-suite"
  unset FPATH
  run zsh -f -c '
    emulate -R zsh
    unset TEST_TEMP_DIR BATS_TEST_DIRNAME
    export ZSH_CUSTOM="$1" ZDOTDIR="$HOME" ZDX_LAZY_LOAD=1
    autoload -Uz compinit
    compinit -D -i || exit 1
    source "$ZSH_CUSTOM/plugins/zdx-suite/zdx-suite.plugin.zsh" || exit 2
    local suite command_name rest
    local -i count=0
    for command_name in zdx zdx-menu; do
      [[ "$_comps[$command_name]" == _zdx-menu ]] || exit 3
    done
    for suite in dev sys; do
      [[ "$_comps[$suite-menu]" == "_$suite-menu" ]] || exit 4
      while read -r command_name rest; do
        [[ -z "$command_name" || "$command_name" == \#* ]] && continue
        [[ "$_comps[$command_name]" == "_$suite-menu" ]] || {
          print -r -- "Missing completion binding for $command_name"
          exit 5
        }
        (( ++count ))
      done < "$TEST_SUITE_ROOT/test/fixtures/$suite-public-commands.tsv"
      (( ! ${+functions[_${suite}_dispatch]} )) || exit 6
    done
    (( count == 51 ))
  ' _ "$custom"
  [ "$status" -eq 0 ]
  [ ! -e "$HOME/.zcompdump" ]
}

@test "shell options: a core lazy stub keeps its literal identity under KSH_ARRAYS" {
  cat > "$HOME/program.zsh" <<'ZSH'
emulate -R zsh
setopt ksh_arrays
dev-menu --help > "$HOME/help.data" 2> "$HOME/help.ui"
local call_rc=$? kept="${options[ksharrays]}"
unsetopt ksh_arrays
[[ $call_rc == 0 && "$kept" == on ]] || exit 31
[[ ! -s "$HOME/help.data" ]] || exit 32
command grep -Fq "Usage:" "$HOME/help.ui"
ZSH
  run core_options_lazy_shell "$HOME/program.zsh"
  [ "$status" -eq 0 ]
}


@test "shell options: a late cat alias cannot replace lazy suite help" {
  cat > "$HOME/program.zsh" <<'ZSH'
emulate -R zsh
alias cat='print -r -- CORE_OPTIONS_ALIASED_CAT'
dev-menu --help > "$HOME/help.data" 2> "$HOME/help.ui" || exit 31
[[ ! -s "$HOME/help.data" ]] || exit 32
command grep -Fq "Usage:" "$HOME/help.ui" || exit 33
[[ "${aliases[cat]:-}" == 'print -r -- CORE_OPTIONS_ALIASED_CAT' ]]
ZSH
  run core_options_lazy_shell "$HOME/program.zsh"
  [ "$status" -eq 0 ]
  [[ "$output" != *CORE_OPTIONS_ALIASED_CAT* ]]
}


@test "shell options: a restored core lazy stub keeps its literal identity" {
  cat > "$HOME/program.zsh" <<'ZSH'
emulate -R zsh
command mkdir -p "$HOME/fake-modules"
_ZDX_FUNCTIONS_DIR="$HOME/fake-modules"
print -r -- 'return 23' > "$_ZDX_FUNCTIONS_DIR/zdx-menu.zsh"
zdx-menu >/dev/null 2>&1
[[ $? == 23 && ${+functions[zdx-menu]} == 1 ]] || exit 31
print -r -- 'zdx zdx-menu() { printf "<%s>\n" "$@"; }' > "$_ZDX_FUNCTIONS_DIR/zdx-menu.zsh"
setopt ksh_arrays
zdx-menu 'one two' --literal > "$HOME/retry.data"
local call_rc=$? kept="${options[ksharrays]}"
unsetopt ksh_arrays
[[ $call_rc == 0 && "$kept" == on ]] || exit 32
[[ "$(<"$HOME/retry.data")" == $'<one two>\n<--literal>' ]]
ZSH
  run core_options_lazy_shell "$HOME/program.zsh"
  [ "$status" -eq 0 ]
}


@test "shell options: the built-in source helper returns before an override runs" {
  cat > "$HOME/program.zsh" <<'ZSH'
emulate -R zsh
_ZDX_OVERRIDE_FUNCTIONS[dev-menu]='[[ -o sh_word_split ]] || return 78; setopt null_glob; printf "<%s>\n" "$@"'
unsetopt null_glob
setopt sh_word_split
dev-menu 'one two' --literal > "$HOME/override.data" || exit 31
[[ -o sh_word_split && -o null_glob ]] || exit 32
[[ "$(<"$HOME/override.data")" == $'<one two>\n<--literal>' ]]
ZSH
  run core_options_lazy_shell "$HOME/program.zsh"
  [ "$status" -eq 0 ]
}

# Copy only owned suite families and core entrypoints. User-local top-level
# modules are added explicitly by the cases that exercise their registration.
_loading_recovery_copy() {
  LOADING_COPY="$TEST_TEMP_DIR/loading-copy"
  export LOADING_COPY
  mkdir -p "$LOADING_COPY/functions"
  cp "$TEST_SUITE_ROOT/functions.zsh" "$LOADING_COPY/functions.zsh"
  local suite core_file
  for suite in dev sys; do
    cp "$TEST_SUITE_ROOT/functions/$suite-menu.zsh" \
      "$TEST_SUITE_ROOT/functions/$suite-common.zsh" "$LOADING_COPY/functions/"
    if [ -d "$TEST_SUITE_ROOT/functions/$suite" ]; then
      cp -R "$TEST_SUITE_ROOT/functions/$suite" "$LOADING_COPY/functions/"
    fi
  done
  for core_file in common menu version; do
    cp "$TEST_SUITE_ROOT/functions/zdx-$core_file.zsh" "$LOADING_COPY/functions/"
  done
}

@test "loading recovery: repaired partial eager load keeps already loaded commands on lazy retry" {
  _loading_recovery_copy
  cp "$LOADING_COPY/functions/sys-menu.zsh" "$TEST_TEMP_DIR/sys-menu.original"
  printf '%s\n' 'return 7' > "$LOADING_COPY/functions/sys-menu.zsh"
  export LOADING_FILE_ORIGINAL="$TEST_TEMP_DIR/sys-menu.original"
  run zsh -f -c '
    emulate -R zsh
    cd "$HOME" || exit 90
    unset TEST_TEMP_DIR BATS_TEST_DIRNAME
    ZDX_EAGER_LOAD=1
    source "$LOADING_COPY/functions.zsh" > "$HOME/first.out" 2> "$HOME/first.err"
    first_rc=$?
    [[ "$first_rc" == 7 && ! -n "${_ZDX_FUNCTIONS_SOURCED-}" ]] || exit 91
    dev-menu --help > /dev/null 2>&1 || exit 92
    local loaded_body="${functions[dev-menu]}"
    command cp -- "$LOADING_FILE_ORIGINAL" "$LOADING_COPY/functions/sys-menu.zsh" || exit 93
    unset ZDX_EAGER_LOAD
    ZDX_LAZY_LOAD=1
    source "$LOADING_COPY/functions.zsh" > "$HOME/retry.out" 2> "$HOME/retry.err"
    retry_rc=$?
    print -r -- "first=$first_rc retry=$retry_rc"
    [[ "$retry_rc" == 0 ]] || exit 94
    [[ "${functions[dev-menu]}" == "$loaded_body" ]] || exit 95
    dev-menu --help > /dev/null 2>&1 || exit 96
    sys-menu --help > /dev/null 2>&1 || exit 97
    print -r -- preserved
  '
  [ "$status" -eq 0 ]
  [ "$output" = $'first=7 retry=0\npreserved' ]
}

@test "loading recovery: an eager load without a suite's commands fails and can be retried" {
  _loading_recovery_copy
  # An empty file sources cleanly and defines nothing.
  : > "$LOADING_COPY/functions/sys-menu.zsh"
  run zsh -f -c '
    emulate -R zsh
    cd "$HOME" || exit 90
    ZDX_EAGER_LOAD=1
    source "$LOADING_COPY/functions.zsh"
    print -r -- "first=$? loaded=${_ZDX_FUNCTIONS_SOURCED-no}"
    command cp -- "$TEST_SUITE_ROOT/functions/sys-menu.zsh" "$LOADING_COPY/functions/" \
      || exit 91
    source "$LOADING_COPY/functions.zsh"
    print -r -- "retry=$? loaded=${_ZDX_FUNCTIONS_SOURCED-no}"
    sys-menu --help > /dev/null 2>&1
    print -r -- "help=$?"
  '
  [ "$status" -eq 0 ]
  [ "$output" = $'zdx: failed to load sys-menu.zsh\nfirst=1 loaded=no\nretry=0 loaded=1\nhelp=0' ]
}

@test "loading recovery: a suite that misses one command fails in both modes and loads once repaired" {
  _loading_recovery_copy
  local module=functions/sys/sys-diag.zsh
  perl -pi -e 's/^sys-info\(\)/sys-renamed()/' "$LOADING_COPY/$module"
  grep -q '^sys-renamed()' "$LOADING_COPY/$module"
  cp "$LOADING_COPY/$module" "$TEST_TEMP_DIR/incomplete.zsh"
  run zsh -f -c '
    emulate -R zsh
    ZDX_EAGER_LOAD=1
    source "$LOADING_COPY/functions.zsh"
    print -r -- "first=$? loaded=${_ZDX_FUNCTIONS_SOURCED-no}"
    command cp -- "$TEST_SUITE_ROOT/$1" "$LOADING_COPY/$1" || exit 91
    source "$LOADING_COPY/functions.zsh"
    print -r -- "retry=$? loaded=${_ZDX_FUNCTIONS_SOURCED-no}"
    sys-info --help > /dev/null 2>&1
    print -r -- "help=$?"
  ' _ "$module"
  [ "$status" -eq 0 ]
  [ "$output" = $'zdx: failed to load sys-menu.zsh\nfirst=1 loaded=no\nretry=0 loaded=1\nhelp=0' ]

  cp "$TEST_TEMP_DIR/incomplete.zsh" "$LOADING_COPY/$module"
  run env -u TEST_TEMP_DIR -u BATS_TEST_DIRNAME ZDX_LAZY_LOAD=1 zsh -f -c '
    emulate -R zsh
    source "$LOADING_COPY/functions.zsh" || exit 90
    sys-menu --help > /dev/null
    print -r -- "first=$? guards=${(j:,:)${(@k)parameters[(I)_SYS_*_SOURCED]}}"
    command cp -- "$TEST_SUITE_ROOT/$1" "$LOADING_COPY/$1" || exit 91
    sys-info --help > /dev/null 2>&1
    print -r -- "info=$?"
    sys-menu --help > /dev/null 2>&1
    print -r -- "menu=$?"
  ' _ "$module"
  [ "$status" -eq 0 ]
  [ "$output" = $'zdx: failed to load sys-menu from sys-menu.zsh\nfirst=1 guards=\ninfo=0\nmenu=0' ]
}

@test "loading recovery: a completed source is a silent no-op preserving real commands" {
  run zsh -f -c '
    emulate -R zsh
    cd "$HOME" || exit 90
    unset TEST_TEMP_DIR BATS_TEST_DIRNAME
    source "$1/functions.zsh" || exit 91
    dev-menu --help > /dev/null 2>&1 || exit 92
    local loaded_body="${functions[dev-menu]}"
    source "$1/functions.zsh" > "$HOME/repeat.out" 2> "$HOME/repeat.err" || exit 93
    [[ ! -s "$HOME/repeat.out" && ! -s "$HOME/repeat.err" ]] || exit 94
    [[ "${functions[dev-menu]}" == "$loaded_body" ]] || exit 95
    dev-menu --help > /dev/null 2>&1 || exit 96
  ' _ "$TEST_SUITE_ROOT"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "loading recovery: eager modes ignore unregistered top-level modules" {
  _loading_recovery_copy
  printf '%s\n' 'typeset -g ZDX_UNLISTED_SOURCE_RAN=1' \
    'zextra() { print -r -- unregistered; }' \
    > "$LOADING_COPY/functions/unregistered-extra.zsh"
  chmod -- 666 "$LOADING_COPY/functions/unregistered-extra.zsh"
  local mode
  for mode in lazy eager eager-compat; do
    run zsh -f -c '
      emulate -R zsh
      cd "$HOME" || exit 90
      unset TEST_TEMP_DIR BATS_TEST_DIRNAME ZDX_EAGER_LOAD ZDX_LAZY_LOAD
      case "$1" in
        eager) ZDX_EAGER_LOAD=1 ;;
        eager-compat) ZDX_LAZY_LOAD=0 ;;
      esac
      source "$LOADING_COPY/functions.zsh" || exit 91
      print -r -- "ran=${ZDX_UNLISTED_SOURCE_RAN-absent} function=${+functions[zextra]}"
    ' _ "$mode"
    [ "$status" -eq 0 ]
    [ "$output" = 'ran=absent function=0' ]
  done
}

@test "loading recovery: eager modes never execute symlinked built-in entrypoints" {
  _loading_recovery_copy
  printf '%s\n' 'typeset -g ZDX_LINKED_SOURCE_RAN=1' \
    'dev-menu() { print -r -- linked-body; }' > "$TEST_TEMP_DIR/linked-dev.zsh"
  mv "$LOADING_COPY/functions/dev-menu.zsh" "$TEST_TEMP_DIR/dev-menu.original"
  ln -s "$TEST_TEMP_DIR/linked-dev.zsh" "$LOADING_COPY/functions/dev-menu.zsh"
  local mode
  for mode in lazy eager eager-compat; do
    run zsh -f -c '
      emulate -R zsh
      cd "$HOME" || exit 90
      unset TEST_TEMP_DIR BATS_TEST_DIRNAME ZDX_EAGER_LOAD ZDX_LAZY_LOAD
      case "$1" in
        eager) ZDX_EAGER_LOAD=1 ;;
        eager-compat) ZDX_LAZY_LOAD=0 ;;
      esac
      source "$LOADING_COPY/functions.zsh" > "$HOME/source.out" 2> "$HOME/source.err"
      [[ ! -n "${ZDX_LINKED_SOURCE_RAN-}" ]] || exit 91
      [[ "${functions[dev-menu]-}" != *linked-body* ]] || exit 92
      print -r -- not-executed
    ' _ "$mode"
    [ "$status" -eq 0 ]
    [ "$output" = not-executed ]
  done
}

@test "loading recovery: eager loading sources a registered suite once despite its direct command rows" {
  _loading_recovery_copy
  cp "$LOADING_COPY/functions/dev-menu.zsh" "$TEST_TEMP_DIR/dev-menu.original"
  {
    printf '%s\n' 'typeset -gi ZDX_DEV_SOURCE_COUNT=$(( ${ZDX_DEV_SOURCE_COUNT:-0} + 1 ))'
    cat "$TEST_TEMP_DIR/dev-menu.original"
  } > "$LOADING_COPY/functions/dev-menu.zsh"
  run zsh -f -c '
    emulate -R zsh
    cd "$HOME" || exit 90
    unset TEST_TEMP_DIR BATS_TEST_DIRNAME
    ZDX_EAGER_LOAD=1
    source "$LOADING_COPY/functions.zsh" || exit 91
    dev-menu --help > /dev/null 2>&1 || exit 92
    dev-menu --help > /dev/null 2>&1 || exit 93
    print -r -- "sources=$ZDX_DEV_SOURCE_COUNT"
  '
  [ "$status" -eq 0 ]
  [ "$output" = sources=1 ]
}

@test "loading: a Turkish locale does not stop a suite from loading" {
  local locale_name
  locale_name=$(locale -a 2>/dev/null | grep -im1 '^tr_TR\.utf-\{0,1\}8$') || true
  if [ -z "$locale_name" ]; then
    # A private copy of the locale needs no change to the host.
    locale_name=tr_TR.UTF-8
    export LOCPATH="$TEST_TEMP_DIR/locale"
    mkdir "$LOCPATH"
    localedef --no-archive -i tr_TR -f UTF-8 "$LOCPATH/$locale_name" 2>/dev/null \
      || skip "needs the Turkish locale or its source files"
  fi
  run env -u TEST_TEMP_DIR -u BATS_TEST_DIRNAME LC_ALL="$locale_name" zsh -f -c '
    emulate -R zsh
    source "$TEST_SUITE_ROOT/functions.zsh" || exit 90
    local suite="" LC_ALL="$LC_ALL"
    for suite in sys dev; do
      zdx "$suite" --help > /dev/null 2>&1
      print -r -- "$suite=$?"
    done
    print -r -- "locale=${LC_ALL%%.*}"
  '
  [ "$status" -eq 0 ]
  [ "$output" = $'sys=0\ndev=0\nlocale=tr_TR' ]
}

@test "loading: a Turkish locale keeps direct commands and their completions" {
  use_zsh_locale tr_TR
  local custom="$HOME/shell config"
  mkdir -p "$custom/plugins"
  ln -s "$TEST_SUITE_ROOT" "$custom/plugins/zdx-suite"
  unset FPATH
  run zsh -f -c "$TEST_ZSH_LOCALE"'
    emulate -R zsh
    unset TEST_TEMP_DIR BATS_TEST_DIRNAME
    export ZSH_CUSTOM="$1" ZDOTDIR="$HOME" ZDX_LAZY_LOAD=1
    autoload -Uz compinit
    compinit -D -i || exit 1
    source "$ZSH_CUSTOM/plugins/zdx-suite/zdx-suite.plugin.zsh" || exit 2
    local name=""
    for name in sys-info dev-run-bandit update-pipx; do
      (( ${+functions[$name]} )) || { print -r -- "no stub for $name"; exit 3 }
    done
    [[ "$_comps[dev-update-actions]" == _dev-menu \
      && "$_comps[sys-info]" == _sys-menu ]] || exit 4
    sys-info --help > /dev/null 2>&1 || exit 5
  ' _ "$custom"
  [ "$status" -eq 0 ] || { printf '%s\n' "$output" >&2; false; }
}
