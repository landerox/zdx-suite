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

@test "dev probes: a pin is read once with a byte bound and rejected if replaced after opening" {
  printf '# Managed by uv\r\n3.15\r\n' > "$DEV_PROJECT/.python-version"
  run run_zsh '
    cd "$DEV_PROJECT" || return 90
    sysopen() {
      print -r -- "$*" >> "$HOME/opens"
      builtin sysopen "$@"
    }
    sysread() {
      print -r -- "$*" >> "$HOME/reads"
      builtin sysread "$@" || return $?
      command mv .python-version previous || return 91
      print -r -- 3.14 > .python-version
    }
    _dev_read_python_pin
    print -r -- "rc=$? result=<$REPLY>"
  '
  [ "$status" -eq 0 ]
  [[ "$output" == *"rc=1 result=<>"* ]]
  [ "$(wc -l < "$HOME/opens")" -eq 1 ]
  [ "$(wc -l < "$HOME/reads")" -eq 1 ]
  grep -Fq 'nofollow,nonblock,cloexec' "$HOME/opens"
  grep -Fq -- '-s 257 ' "$HOME/reads"
  [ "$(cat "$DEV_PROJECT/.python-version")" = 3.14 ]
}

@test "dev probes: pins accept 256 bytes, reject a NUL, and never parse a growing file" {
  printf '#%249s\n3.15\n' '' > "$DEV_PROJECT/.python-version"
  [ "$(file_size "$DEV_PROJECT/.python-version")" -eq 256 ]
  run run_zsh 'cd "$DEV_PROJECT" && _dev_read_python_pin && print -r -- "$REPLY"'
  [ "$status" -eq 0 ]
  [ "$output" = 3.15 ]
  run run_zsh '
    cd "$DEV_PROJECT" || return 90
    sysread() {
      print -n -- " " >> .python-version
      builtin sysread "$@"
    }
    _dev_read_python_pin
  '
  [ "$status" -eq 1 ]
  [ "$(file_size "$DEV_PROJECT/.python-version")" -eq 257 ]
  run run_zsh 'cd "$DEV_PROJECT" && _dev_read_python_pin'
  [ "$status" -eq 1 ]
  [[ "$output" == *'larger than 256 bytes.'* ]]
  printf '3.15\0003.12\n' > "$DEV_PROJECT/.python-version"
  run run_zsh 'cd "$DEV_PROJECT" && _dev_read_python_pin'
  [ "$status" -eq 1 ]
}

@test "dev probes: skip a stalled python3 for another python3 before trying versioned names" {
  local dir="$HOME/later"
  mkdir -p "$dir"
  printf '#!%s\nexit 97\n' "$BASH" > "$TEST_MOCK_BIN/python3"
  printf '#!%s\nexit 0\n' "$BASH" > "$dir/python3"
  printf '#!%s\nexit 0\n' "$BASH" > "$TEST_MOCK_BIN/python3.15"
  chmod -- 755 "$TEST_MOCK_BIN/python3" "$dir/python3" "$TEST_MOCK_BIN/python3.15"
  run run_zsh '
    cd "$DEV_PROJECT" || return 90
    path=("$TEST_MOCK_BIN" "$HOME/later")
    _dev_run_with_timeout() {
      print -r -- "$*" >> "$HOME/probes"
      [[ "$1" == 5 && "$3" == -I && "$4" == -S && "$5" == -c && "$6" == "import tomllib" ]] || return 97
      [[ "$2" != "$TEST_MOCK_BIN/python3" ]] || return 124
      command "$2" "${@:3}"
    }
    _dev_python_toml_resolve || return 91
    print -r -- "$REPLY"
  '
  [ "$status" -eq 0 ]
  [ "$output" = "$dir/python3" ]
  [ "$(wc -l < "$HOME/probes")" -eq 2 ]
}

@test "dev probes: python3.15 precedes 3.14 and counts in the advisory menu without execution" {
  local name
  for name in python3.15 python3.14; do
    printf '#!%s\nprintf "executed\\n" >> "$HOME/executions"\nexit 0\n' "$BASH" > "$TEST_MOCK_BIN/$name"
    chmod -- 755 "$TEST_MOCK_BIN/$name"
  done
  run run_zsh '
    cd "$DEV_PROJECT" || return 90
    path=("$TEST_MOCK_BIN")
    _dev_run_with_timeout() { shift; command "$@"; }
    _dev_python_toml_resolve || return 91
    print -r -- "$REPLY"
  '
  [ "$status" -eq 0 ]
  [ "$output" = "$TEST_MOCK_BIN/python3.15" ]
  [ "$(cat "$HOME/executions")" = executed ]
  mv "$TEST_MOCK_BIN/python3.14" "$HOME/hidden"
  run run_zsh 'cd "$DEV_PROJECT" || return 90; path=("$TEST_MOCK_BIN"); _dev_menu_probe_python_toml'
  [ "$status" -eq 0 ]
  [ "$(cat "$HOME/executions")" = executed ]
}

@test "dev probes: ordinary uv discovery has a deadline and discards output from a timeout" {
  printf '#!%s\nprintf "%%s\\n" "$HOME/forbidden"\n' "$BASH" > "$TEST_MOCK_BIN/uv"
  printf '#!%s\n: > "$HOME/executed"\n' "$BASH" > "$HOME/forbidden"
  chmod -- 755 "$TEST_MOCK_BIN/uv" "$HOME/forbidden"
  run run_zsh '
    cd "$DEV_PROJECT" || return 90
    path=("$TEST_MOCK_BIN")
    _dev_run_with_timeout() {
      print -r -- "$*" >> "$HOME/probes"
      print -r -- "$HOME/forbidden"
      return 124
    }
    _dev_python_toml_resolve
  '
  [ "$status" -eq 1 ]
  [ ! -e "$HOME/executed" ]
  [ "$(cat "$HOME/probes")" = "5 $TEST_MOCK_BIN/uv python find --system --no-project >=3.11" ]
}

@test "dev probes: a symlink to the Apple placeholder is refused by identity before any interpreter launch" {
  [ -x /usr/bin/python3 ] || skip "needs a system python3 path as the stand-in for the shim"
  ln -s /usr/bin/python3 "$TEST_MOCK_BIN/python3"
  ln -s /usr/bin/python3 "$TEST_MOCK_BIN/python3.15"
  printf '#!%s\nexit 1\n' "$BASH" > "$TEST_MOCK_BIN/xcode-select"
  chmod -- 755 "$TEST_MOCK_BIN/xcode-select"
  run run_zsh '
    cd "$DEV_PROJECT" || return 90
    OSTYPE=darwin23.0
    path=("$TEST_MOCK_BIN")
    _dev_run_with_timeout() {
      [[ "${2:t}" == xcode-select ]] && return 1
      print -r -- "$*" >> "$HOME/launches"
      return 97
    }
    _dev_have_command python3 && return 91
    _dev_menu_probe_python_toml && return 92
    _dev_python_toml_resolve
  '
  [ "$status" -eq 1 ]
  [ ! -e "$HOME/launches" ]
}

@test "dev probes: state aliases are pruned by their resolved spelling without making them writable" {
  export DEV_BACKUP_DIR=backup-alias DEV_REPORT_DIR=report-alias
  mkdir -p "$DEV_PROJECT/state[1]" "$DEV_PROJECT/state2"
  ln -s 'state[1]' "$DEV_PROJECT/backup-alias"
  ln -s state2 "$DEV_PROJECT/report-alias"
  : > "$DEV_PROJECT/state[1]/recovery.md"
  : > "$DEV_PROJECT/state2/summary.md"
  run run_zsh '
    cd "$DEV_PROJECT" || return 90
    _dev_project_has_files "*.md"
    (( $? == 1 )) || return 91
    _dev_project_files 10 "*.md" || return 92
    (( ${#reply[@]} == 0 )) || return 93
    _dev_state_resolve "$DEV_REPORT_DIR" report >/dev/null
  '
  [ "$status" -eq 1 ]
  [[ "$output" == *"Refusing to use a symlinked report directory"* ]]
  [ ! -e "$DEV_PROJECT/state2/.gitignore" ]
  [ ! -e "$DEV_PROJECT/state[1]/.gitignore" ]
}

@test "dev probes: spinner frames are complete and respect the core or standalone locale" {
  cat > "$TEST_MOCK_BIN/sleep" <<'SH'
#!/usr/bin/env sh
printf '%s\n' "$1" >> "$HOME/ticks"
[ "$(wc -l < "$HOME/ticks")" -lt 4 ]
SH
  chmod -- 755 "$TEST_MOCK_BIN/sleep"
  run run_zsh '
    LC_ALL=C
    _dev_color_enabled() { return 0; }
    (( ! ${+functions[_zdx_unicode_enabled]} )) || unfunction _zdx_unicode_enabled
    _dev_spinner_start Loading 2> "$HOME/plain"
    wait "$_DEV_SPINNER_PID" || return 90
    : > "$HOME/ticks"
    _zdx_unicode_enabled() { return 0; }
    _dev_spinner_start Loading 2> "$HOME/unicode"
    wait "$_DEV_SPINNER_PID" || return 91
    _DEV_SPINNER_PID=""
    _zdx_unicode_enabled() { return 1; }
    _dev_spinner_unicode && return 92
    unfunction _zdx_unicode_enabled
    LC_ALL="" LC_CTYPE="" LANG="en_US.UTF-8"
    _dev_spinner_unicode
  '
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  local frame
  for frame in '|' / - '\'; do
    grep -Fq -- "  $frame Loading..." "$HOME/plain"
  done
  for frame in ⠋ ⠙ ⠹ ⠸; do
    grep -Fq -- "  $frame Loading..." "$HOME/unicode"
  done
}
