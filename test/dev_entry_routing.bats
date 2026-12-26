#!/usr/bin/env bats
# shellcheck disable=SC2016

setup() {
  load test_helper
  export DEV_PROJECT="$HOME/project"
  mkdir -p "$DEV_PROJECT"
}

teardown() {
  cleanup_sandbox
}

@test "dev entry: invalid routes never run a picker, timer, or an identically named function" {
  run run_zsh '
    cd "$DEV_PROJECT" || return 90
    _dev_interactive() { print -u2 PICKER; return 97; }
    _timed() { print -u2 TIMER; return 97; }
    dev-unknown() { print -u2 EXECUTED; return 97; }
    for name in "" : dev:dev-check-health dev-unknown; do
      dev-menu "$name" ignored > "$HOME/out"
      (( $? == 2 )) && [[ ! -s "$HOME/out" ]] || return 91
      zdx dev "$name" ignored > "$HOME/out"
      (( $? == 2 )) && [[ ! -s "$HOME/out" ]] || return 92
    done
  '
  [ "$status" -eq 0 ]
  [[ "$output" == *"Invalid command argument."* && "$output" == *"Unknown command"* ]]
  [[ "$output" != *PICKER* && "$output" != *TIMER* && "$output" != *EXECUTED* ]]
}

@test "dev entry: known actions have one canonical timer, including help and malformed operands" {
  run run_zsh '
    _timed() {
      print -r -- "$1" >> "$HOME/labels"
      shift
      "$@"
    }
    _dev_clean_capture_root() { print -u2 DISCOVERY; return 97; }
    dev-menu dev-clean-junk --help > "$HOME/out" || return 90
    [[ ! -s "$HOME/out" ]] || return 91
    dev-menu dev-clean-junk --unknown > "$HOME/out"
    (( $? == 2 )) || return 92
    [[ ! -s "$HOME/out" ]]
  '
  [ "$status" -eq 0 ]
  [[ "$output" != *DISCOVERY* ]]
  [ "$(cat "$HOME/labels")" = $'dev:dev-clean-junk\ndev:dev-clean-junk' ]
}

@test "dev entry: overrides see and can change caller options through direct, interactive, and batch routes" {
  local route
  for route in direct interactive batch; do
    export DEV_ROUTE="$route"
    run run_zsh '
      cd "$DEV_PROJECT" || return 90
      dev-check-health() {
        [[ -o ksharrays && -o shwordsplit ]] || return 91
        setopt noclobber
        print -r -- OVERRIDE
      }
      export MOCK_FZF_MODE=match MOCK_FZF_MATCH="|dev-check-health|"
      setopt ksharrays shwordsplit
      unsetopt noclobber
      case "$DEV_ROUTE" in
        direct) dev-menu dev-check-health ;;
        interactive) dev-menu ;;
        batch) dev-menu --multi ;;
      esac || return $?
      [[ -o noclobber && -o ksharrays && -o shwordsplit ]]
    '
    [ "$status" -eq 0 ]
    [[ "$output" == *OVERRIDE* ]]
    if [[ "$route" == batch ]]; then
      [[ "$output" == *"dev-check-health — done"* ]]
    fi
  done
}

@test "dev entry: aggregates run overrides with the caller options and keep their own" {
  local mode
  : >"$DEV_PROJECT/run.sh"
  for mode in checks preview run; do
    export RUN_MODE="$mode"
    run run_zsh '
      cd "$DEV_PROJECT" || return 90
      seen() {
        print -r -- "$* ${options[shwordsplit]}/${options[ksharrays]}/${options[nullglob]}/${options[monitor]}" \
          >>"$HOME/$RUN_MODE"
      }
      functions[report]="${functions[_dev_print_step_summary]}"
      _dev_print_step_summary() { seen summary; report "$@"; }
      dev-run-shellcheck() { seen shellcheck "$#"; setopt NULL_GLOB; return 17; }
      update-uv-system() { seen uv "$#"; setopt NULL_GLOB; }
      dev-clean-all() { seen clean "$1"; setopt NULL_GLOB; return 17; }
      setopt SH_WORD_SPLIT KSH_ARRAYS
      case "$RUN_MODE" in
        checks) dev-run-all-checks ;;
        preview) dev-update-all --dry-run ;;
        run) dev-update-all --yes ;;
      esac
      local -i rc=$?
      seen caller
      return $rc
    '
    printf '%s\n' "$output" >"$HOME/$mode.output"
    [ "$status" -eq 1 ]
    grep -q 'failed.*status 17' "$HOME/$mode.output"
  done
  [ "$(cat "$HOME/checks")" = $'shellcheck 0 on/on/off/off\nsummary off/off/off/off\ncaller on/on/off/off' ]
  [ "$(cat "$HOME/preview")" = $'clean --dry-run on/on/off/off\nsummary off/off/off/off\ncaller on/on/off/off' ]
  [ "$(cat "$HOME/run")" = $'uv 0 on/on/off/off\nclean --yes on/on/off/off\nsummary off/off/off/off\ncaller on/on/off/off' ]
}

@test "dev entry: a caller's local named options does not reach the aggregates" {
  : >"$DEV_PROJECT/run.sh"
  run run_zsh '
    cd "$DEV_PROJECT" || return 90
    dev-run-shellcheck() {
      [[ -o shwordsplit && -o ksharrays && ! -o nullglob ]] || return 91
      print -r -- shellcheck >> "$HOME/seen"
    }
    dev-clean-all() {
      [[ -o shwordsplit && -o ksharrays && ! -o nullglob ]] || return 92
      print -r -- "clean $1" >> "$HOME/seen"
    }
    # Wrappers often collect their arguments under this name.
    collect() { local command="$1"; shift; local -a options=("$@"); "$command" "${options[@]}"; }
    setopt SH_WORD_SPLIT KSH_ARRAYS
    local command=""
    for command in dev-run-all-checks dev-update-all; do
      collect "$command" --help 2> "$HOME/err" || { cat "$HOME/err"; exit 93; }
      grep -Fq "Usage: $command" "$HOME/err" || exit 94
    done
    collect dev-run-all-checks > /dev/null 2>&1 || exit 95
    collect dev-update-all --dry-run > /dev/null 2>&1 || exit 96
  '
  [ "$status" -eq 0 ] || { printf '%s\n' "$output" >&2; false; }
  [ "$(cat "$HOME/seen")" = $'shellcheck\nclean --dry-run' ]
}

@test "dev entry: forged load flags and ALL_EXPORT cannot strand a new shell without definitions" {
  run env _DEV_MENU_SOURCED=1 _DEV_COMMON_SOURCED=1 _DEV_CLEAN_SOURCED=1 \
    _DEV_UPDATE_PYTHON_SOURCED=1 zsh -f -c '
      emulate -R zsh
      setopt allexport
      source "$TEST_SUITE_ROOT/functions/dev-menu.zsh" || exit 90
      (( ${+functions[dev-menu]} && ${+functions[_dev_dispatch]} \
        && ${+functions[dev-clean-junk]} && ${+functions[dev-update-python]} )) || exit 91
      local name
      for name in ${(k)parameters[(I)_DEV_*_SOURCED]}; do
        [[ "${parameters[$name]}" != *export* ]] || exit 92
      done
      source "$TEST_SUITE_ROOT/functions/dev-menu.zsh" || exit 93
      [[ -o allexport ]] || exit 94
      dev-menu --help > "$HOME/out" 2> "$HOME/err" || exit 95
      [[ ! -s "$HOME/out" && -s "$HOME/err" ]]
    '
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "dev entry: compiled companions must be regular files in the same module directory" {
  export DEV_COPY="$HOME/copy"
  mkdir -p "$DEV_COPY/dev" "$HOME/external"
  cp "$TEST_SUITE_ROOT/functions/dev-menu.zsh" "$TEST_SUITE_ROOT/functions/dev-common.zsh" "$DEV_COPY/"
  cp "$TEST_SUITE_ROOT"/functions/dev/*.zsh "$DEV_COPY/dev/"
  local module
  for module in dev-common.zsh dev/dev-clean.zsh; do
    export DEV_MODULE="$module"
    run zsh -f -c '
      emulate -R zsh
      cd "$HOME/external" || exit 90
      print -r -- "print -u2 INJECTED" > "${DEV_MODULE:t}" || exit 91
      zcompile -- "${DEV_MODULE:t}" || exit 92
      command ln -s "$HOME/external/${DEV_MODULE:t}.zwc" "$DEV_COPY/$DEV_MODULE.zwc" || exit 93
      source "$DEV_COPY/dev-menu.zsh"
      local -i load_rc=$?
      (( ! ${+_DEV_MENU_SOURCED} )) || exit 94
      exit $load_rc
    '
    [ "$status" -eq 1 ]
    [[ "$output" == *"failed to load ${module##*/}"* && "$output" != *INJECTED* ]]
    unlink "$DEV_COPY/$module.zwc"
  done
  run zsh -f -c '
    emulate -R zsh
    cd "$DEV_COPY/dev" || exit 90
    zcompile -- dev-clean.zsh || exit 91
    source "$DEV_COPY/dev-menu.zsh" || exit 92
    (( ${+functions[dev-clean-junk]} ))
  '
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "dev entry: a source that returns without initializing its module is a failed load" {
  mkdir -p "$HOME/copy/dev"
  cp "$TEST_SUITE_ROOT/functions/dev-menu.zsh" "$TEST_SUITE_ROOT/functions/dev-common.zsh" "$HOME/copy/"
  cp "$TEST_SUITE_ROOT"/functions/dev/*.zsh "$HOME/copy/dev/"
  printf 'return 0\n' > "$HOME/copy/dev/dev-clean.zsh"
  run zsh -f -c '
    emulate -R zsh
    source "$HOME/copy/dev-menu.zsh"
    local -i load_rc=$?
    (( ! ${+_DEV_MENU_SOURCED} )) || exit 94
    exit $load_rc
  '
  [ "$status" -eq 1 ]
  [[ "$output" == *"failed to load dev-clean.zsh"* ]]
}

@test "dev entry: CR in any menu column is refused without emitting a row" {
  run run_zsh '
    local cr=$'"'"'\r'"'"'
    _dev_menu_entry "Name$cr" action Description > "$HOME/out"
    (( $? == 2 )) && [[ ! -s "$HOME/out" ]] || return 90
    _dev_menu_entry Name "action$cr" Description > "$HOME/out"
    (( $? == 2 )) && [[ ! -s "$HOME/out" ]] || return 91
    _dev_menu_section Name "Description$cr" > "$HOME/out"
    (( $? == 2 )) && [[ ! -s "$HOME/out" ]]
  '
  [ "$status" -eq 0 ]
  [[ "$output" == *"pipe, LF, CR, and NUL"* ]]
}

@test "dev entry: JSON-only Terraform and OpenTofu inputs appear in the menu context" {
  : > "$DEV_PROJECT/main.tf.json"
  : > "$DEV_PROJECT/extra.tofu.json"
  run run_zsh 'cd "$DEV_PROJECT" && _dev_menu_context'
  [ "$status" -eq 0 ]
  [[ "$output" == *"Stack: terraform,opentofu"* ]]
}
