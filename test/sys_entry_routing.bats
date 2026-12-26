#!/usr/bin/env bats
# shellcheck disable=SC2016

setup() {
  load test_helper
}

teardown() {
  cleanup_sandbox
}

@test "sys entry: empty, colon and unknown routes never reach a timer, picker or probe" {
  run run_zsh '
    _timed() { print -r -- timer >>"$HOME/actions"; return 91; }
    _sys_interactive() { print -r -- picker >>"$HOME/actions"; return 92; }
    _sys_capabilities_refresh() { print -r -- probe >>"$HOME/actions"; return 93; }
    sys-made-up() { print -r -- override >>"$HOME/actions"; return 94; }
    local route word rc
    for route in sys-menu zdx; do
      for word in "" : sys:sys-info sys-made-up --made-up; do
        local -a entry=("$route")
        [[ "$route" == zdx ]] && entry+=(sys)
        for extra in 0 1; do
          local -a args=("$word")
          (( extra )) && args+=(--bogus)
          rc=0
          "${entry[@]}" "${args[@]}" >"$HOME/out" 2>"$HOME/err" || rc=$?
          (( rc == 2 )) || exit 81
          [[ ! -s "$HOME/out" && -s "$HOME/err" ]] || exit 82
        done
      done
    done
  '
  [ "$status" -eq 0 ]
  [ ! -e "$HOME/actions" ]
  [ ! -s "$MOCK_FZF_ARGS_FILE" ]
}

@test "sys entry: standalone command help is identical with and without the menu timer" {
  run run_zsh '
    _timed() { print -r -- "$1" >>"$HOME/timers"; return 90; }
    _sys_capabilities_refresh() { print -r -- probe >>"$HOME/probes"; return 91; }
    local name ignored flag
    path=()
    TMPDIR="$HOME/missing"
    while read -r name ignored; do
      [[ "$name" == \#* || -z "$name" ]] && continue
      for flag in -h --help; do
        "$name" "$flag" >"$HOME/direct.out" 2>"$HOME/direct.err" || exit 81
        sys-menu "$name" "$flag" >"$HOME/menu.out" 2>"$HOME/menu.err" || exit 82
        [[ ! -s "$HOME/direct.out" && ! -s "$HOME/menu.out" ]] || exit 83
        [[ -s "$HOME/direct.err" && "$(<"$HOME/direct.err")" == "$(<"$HOME/menu.err")" ]] || exit 84
      done
    done < "$ZSH_CUSTOM/test/fixtures/sys-public-commands.tsv"
  '
  [ "$status" -eq 0 ]
  [ ! -e "$HOME/timers" ]
  [ ! -e "$HOME/probes" ]
}

@test "sys entry: a real action that returns 2 keeps its canonical timed result" {
  run run_zsh '
    sys-info() { return 2; }
    sys-menu sys-info >"$HOME/out" 2>"$HOME/err"
  '
  [ "$status" -eq 2 ]
  [ ! -s "$HOME/out" ]
  grep -Eq 'sys:sys-info failed after .+ \(status 2\)' "$HOME/err"
}

@test "sys entry: overrides see and retain caller options through both menu routes" {
  export MOCK_FZF_MODE=match MOCK_FZF_MATCH='|sys-info|'
  run run_zsh '
    _sys_capabilities_refresh() { return 0; }
    _sys_menu_context() { print -r -- fixture; }
    _sys_menu_rows() { print -r -- "Inspect|sys-info|Description"; }
    sys-info() {
      [[ -o SH_WORD_SPLIT && -o KSH_ARRAYS ]] || return 81
      setopt NO_CLOBBER
      REPLY=override
      print -r -- "$#" >>"$HOME/overrides"
      return 17
    }
    : > "$HOME/overrides"
    local route rc
    for route in direct interactive; do
      setopt SH_WORD_SPLIT KSH_ARRAYS CLOBBER
      REPLY=caller
      rc=0
      case "$route" in
        direct) sys-menu sys-info "" "two words" ;;
        interactive) sys-menu ;;
      esac >"$HOME/out" 2>>"$HOME/err" || rc=$?
      (( rc == 17 )) || exit 82
      [[ -o NO_CLOBBER && -o SH_WORD_SPLIT && -o KSH_ARRAYS ]] || exit 83
      [[ "$REPLY" == override ]] || exit 84
    done
  '
  [ "$status" -eq 0 ]
  [ ! -s "$HOME/out" ]
  [ "$(cat "$HOME/overrides")" = $'2\n0' ]
  [ "$(grep -c 'sys:sys-info failed after' "$HOME/err")" -eq 2 ]
}

@test "sys entry: the update aggregate runs overrides with the caller options and its cleanup with its own" {
  local mode
  for mode in preview run interrupted; do
    export RUN_MODE="$mode"
    run run_zsh '
      sys-menu --help >/dev/null 2>&1
      _sys_capabilities_refresh_for_command() { return 0; }
      _sys_update_lock_path() { REPLY="$HOME/update.lock"; }
      _sys_update_preauthenticate() { REPLY=0; }
      _sys_step_applies() { [[ "$1" == update-starship || "$1" == update-pipx ]]; }
      seen() {
        print -r -- "$* ${options[shwordsplit]}/${options[ksharrays]}/${options[nullglob]}" \
          >>"$HOME/$RUN_MODE"
      }
      functions[release_lock]="${functions[_sys_update_release_lock]}"
      _sys_update_release_lock() { seen cleanup; release_lock "$@"; }
      update-starship() { seen starship "$1"; setopt NULL_GLOB; }
      update-pipx() {
        seen pipx
        [[ "$RUN_MODE" != interrupted ]] || kill -INT $$
        return 17
      }
      # Unwinds as an interactive shell does after Ctrl-C.
      TRAPINT() { return $(( 128 + $1 )); }
      setopt SH_WORD_SPLIT KSH_ARRAYS
      disable -p "^"
      action=--yes
      [[ "$RUN_MODE" != preview ]] || action=--dry-run
      { update-system "$action" } always { seen "caller $(disable -p)"; }
    '
    printf '%s\n' "$output" >"$HOME/$mode.output"
    case "$mode" in
      preview) [ "$status" -eq 0 ] ;;
      run) [ "$status" -eq 1 ] ;;
      interrupted) [ "$status" -ne 0 ] ;;
    esac
  done
  [ "$(cat "$HOME/preview")" = $'starship --dry-run on/on/off\ncaller \'^\' on/on/off' ]
  [ "$(cat "$HOME/run")" = $'starship --yes on/on/off\npipx on/on/off\ncleanup off/off/off\ncaller \'^\' on/on/off' ]
  [ "$(cat "$HOME/interrupted")" = "$(cat "$HOME/run")" ]
  grep -q 'pipx.*failed.*status 17' "$HOME/run.output"
}

@test "sys entry: a caller's local named options does not reach the update aggregate" {
  run run_zsh '
    _sys_capabilities_refresh_for_command() { return 0; }
    _sys_update_lock_path() { REPLY="$HOME/update.lock"; }
    _sys_update_preauthenticate() { REPLY=0; }
    _sys_step_applies() { [[ "$1" == update-starship ]]; }
    update-starship() {
      [[ -o shwordsplit && -o ksharrays && ! -o nullglob ]] || return 91
      print -r -- "starship $1"
    }
    # Wrappers often collect their arguments under this name.
    collect() { local -a options=("$@"); update-system "${options[@]}"; }
    setopt SH_WORD_SPLIT KSH_ARRAYS
    local argument=""
    for argument in --help --dry-run --yes; do
      collect "$argument" 2> "$HOME/err" || { cat "$HOME/err"; exit 92; }
    done
  '
  [ "$status" -eq 0 ] || { printf '%s\n' "$output" >&2; false; }
  [ "$output" = $'starship --dry-run\nstarship --yes' ]
}

@test "sys entry: a linked module or compiled companion cannot leave the installation" {
  local copy="$TEST_TEMP_DIR/installation"
  mkdir -p "$copy"
  cp -R "$TEST_SUITE_ROOT/functions" "$copy/"
  local module="$copy/functions/sys/sys-capabilities.zsh"
  local original="$TEST_TEMP_DIR/original"
  mv "$module" "$original"
  printf '%s\n' 'print -r -- escaped >>"$HOME/escaped"' > "$TEST_TEMP_DIR/outside"
  ln -s "$TEST_TEMP_DIR/outside" "$module"
  local phase
  for phase in module compiled; do
    if [[ "$phase" == compiled ]]; then
      unlink "$module"
      cp "$original" "$module"
      ln -s "$TEST_TEMP_DIR/outside" "$module.zwc"
    fi
    run env COPY="$copy" zsh -f -c '
      emulate -R zsh
      builtin source "$COPY/functions/sys-menu.zsh" && exit 81
      [[ -z "${_SYS_MENU_SOURCED-}" ]] || exit 82
      (( ! ${+functions[_sys_menu_source_module]} )) || exit 83
    '
    [ "$status" -eq 0 ]
    [[ "$output" == *"failed to load sys-capabilities.zsh"* ]]
    [ ! -e "$HOME/escaped" ]
  done
}

@test "sys entry: imported load flags and ALLEXPORT never hide definitions in a new shell" {
  run env _SYS_MENU_SOURCED=1 _SYS_COMMON_SOURCED=1 _SYS_CAPABILITIES_SOURCED=1 \
    _SYS_DIAG_SOURCED=1 zsh -f -c '
      emulate -R zsh
      setopt ALLEXPORT
      builtin source "$TEST_SUITE_ROOT/functions/sys-menu.zsh" || exit 81
      builtin source "$TEST_SUITE_ROOT/functions/sys-menu.zsh" || exit 82
      typeset -f sys-menu _sys_dispatch _sys_capabilities_refresh sys-info >/dev/null || exit 83
      [[ -o ALLEXPORT ]] || exit 84
      command env | command grep -E "^_SYS_.*_SOURCED=" && exit 85
      exit 0
    '
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "sys entry: empty feature and adapter modules cannot publish a menu or mask an inherited guard" {
  local copy="$TEST_TEMP_DIR/installation" module guard file
  mkdir -p "$copy"
  cp -R "$TEST_SUITE_ROOT/functions" "$copy/"
  for module in sys-common.zsh sys/adapters/sys-wsl.zsh sys/sys-ports.zsh; do
    case "$module" in
      sys-common.zsh) guard=_SYS_COMMON_SOURCED ;;
      sys/adapters/sys-wsl.zsh) guard=_SYS_WSL_ADAPTER_SOURCED ;;
      sys/sys-ports.zsh) guard=_SYS_PORTS_SOURCED ;;
    esac
    file="$copy/functions/$module"
    mv -- "$file" "$file.saved"
    : > "$file"
    run env _SYS_MENU_SOURCED=1 "$guard=1" COPY="$copy" MODULE="$module" zsh -f -c '
      emulate -R zsh
      builtin source "$COPY/functions/sys-menu.zsh" && exit 81
      [[ -z "${_SYS_MENU_SOURCED-}" ]] || exit 82
      (( ! ${+functions[_sys_menu_source_module]} && ! ${+functions[sys-menu]} )) || exit 83
      command mv -- "$COPY/functions/$MODULE.saved" "$COPY/functions/$MODULE" || exit 84
      builtin source "$COPY/functions/sys-menu.zsh" || exit 85
      typeset -f sys-menu _sys_wsl_binfmt_dir _sys_dispatch sys-ports >/dev/null || exit 86
      [[ "$_SYS_MENU_SOURCED" == 1 && "${parameters[_SYS_MENU_SOURCED]}" != *export* ]]
    '
    [ "$status" -eq 0 ] || { printf '%s\n' "$module: $output" >&2; false; }
    [[ "$output" == *"failed to load ${module#sys/}"* ]]
  done
}

@test "sys entry: an incomplete module must publish its exact unexported load guard" {
  local copy="$TEST_TEMP_DIR/installation" marker
  mkdir -p "$copy"
  cp -R "$TEST_SUITE_ROOT/functions" "$copy/"
  for marker in ':' 'typeset -g _SYS_PORTS_SOURCED=yes' 'typeset -gx _SYS_PORTS_SOURCED=1'; do
    printf '%s\n' "$marker" > "$copy/functions/sys/sys-ports.zsh"
    run env COPY="$copy" zsh -f -c '
      emulate -R zsh
      builtin source "$COPY/functions/sys-menu.zsh" && exit 81
      [[ -z "${_SYS_MENU_SOURCED-}" ]] || exit 82
      (( ! ${+functions[_sys_menu_source_module]} && ! ${+functions[sys-menu]} ))
    '
    [ "$status" -eq 0 ]
    [[ "$output" == *"failed to load sys-ports.zsh"* ]]
  done
}

@test "sys entry: imported mutable values cannot set the suite's read-only constants" {
  run env _SYS_MAX_INTEGER=1 _SYS_JSON_DEFS=foreign _SYS_WSL_CONFIG_MAX_BYTES=2 \
    _SYS_DIAG_MAX_KIB_FOR_BYTES=3 _SYS_DIAG_PROBE_MAX_BYTES=4 \
    _SYS_WSL_CONF_SETTINGS=foreign _SYS_WSL_WSLCONFIG_SETTINGS=foreign zsh -f -c '
      emulate -R zsh
      setopt ALLEXPORT
      builtin source "$TEST_SUITE_ROOT/functions/sys-menu.zsh" || exit 81
      [[ "$_SYS_MAX_INTEGER" == 9223372036854775807 && "$_SYS_JSON_DEFS" == "def str:"* ]] || exit 82
      [[ "$_SYS_WSL_CONFIG_MAX_BYTES" == 65536 && "$_SYS_DIAG_MAX_KIB_FOR_BYTES" == 9007199254740991 ]] || exit 83
      [[ "$_SYS_DIAG_PROBE_MAX_BYTES" == 1048576 ]] || exit 84
      [[ "${_SYS_WSL_CONF_SETTINGS[1]}" == "automount|enabled|bool|true" ]] || exit 85
      [[ "${_SYS_WSL_WSLCONFIG_SETTINGS[1]}" == "wsl2|memory|text|" ]] || exit 86
      local name
      for name in _SYS_MAX_INTEGER _SYS_JSON_DEFS _SYS_WSL_CONFIG_MAX_BYTES \
          _SYS_DIAG_MAX_KIB_FOR_BYTES _SYS_DIAG_PROBE_MAX_BYTES; do
        [[ "${parameters[$name]}" == scalar-readonly ]] || exit 87
      done
      for name in _SYS_WSL_CONF_SETTINGS _SYS_WSL_WSLCONFIG_SETTINGS; do
        [[ "${parameters[$name]}" == array-readonly ]] || exit 88
      done
    '
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "sys entry: conflicting immutable values refuse loading before publishing the menu" {
  local collision
  for collision in scalar array; do
    run env COLLISION="$collision" zsh -f -c '
      emulate -R zsh
      case "$COLLISION" in
        scalar) typeset -gr _SYS_MAX_INTEGER=1 ;;
        array) typeset -gra _SYS_WSL_CONF_SETTINGS=(foreign) ;;
      esac
      builtin source "$TEST_SUITE_ROOT/functions/sys-menu.zsh" && exit 81
      [[ -z "${_SYS_MENU_SOURCED-}" ]] || exit 82
      (( ! ${+functions[sys-menu]} ))
    '
    [ "$status" -eq 0 ]
    [[ "$output" == *"sys-menu.zsh: failed to load"* ]]
    [[ "$output" != *"read-only variable"* ]]
  done
}
