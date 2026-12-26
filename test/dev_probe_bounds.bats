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
  grep -Fq -- '-o nofollow,cloexec' "$HOME/opens"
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

# A Python project whose interpreter, uv and git first try to read one line of
# standard input, and record what they got.
create_reading_probes() {
  mkdir -p "$DEV_PROJECT/.venv/bin"
  printf '[project]\nname = "demo"\n' > "$DEV_PROJECT/pyproject.toml"
  : > "$DEV_PROJECT/uv.lock"
  : > "$DEV_PROJECT/.pre-commit-config.yaml"
  : > "$HOME/installed-hook"
  cat > "$TEST_MOCK_BIN/uv" <<'SH'
#!/usr/bin/env sh
call="${0##*/} $1 ${2-}"
printf '%s\n' "$call" >> "$HOME/calls"
if IFS= read -r line; then printf '%s: %s\n' "$call" "$line" >> "$HOME/inputs"; fi
case "$call" in
  'python -I -c') printf 'cpython|3.12.2\n' ;;
  'python -I -') printf 'yes\n' ;;
  'git rev-parse '*) printf '%s\n' "$HOME/installed-hook" ;;
  'uv lock '*) ;;
  *) printf '%s 1.0\n' "${0##*/}" ;;
esac
SH
  cp "$TEST_MOCK_BIN/uv" "$TEST_MOCK_BIN/git"
  cp "$TEST_MOCK_BIN/uv" "$DEV_PROJECT/.venv/bin/python"
  chmod -- 755 "$TEST_MOCK_BIN/uv" "$TEST_MOCK_BIN/git" "$DEV_PROJECT/.venv/bin/python" "$HOME/installed-hook"
}

@test "dev probes: health and outdated checks leave the caller's input unread" {
  create_reading_probes
  printf 'first\nsecond\n' > "$HOME/input"
  export DEADLINE_BACKEND
  for DEADLINE_BACKEND in host watchdog; do
    rm -f "$HOME/inputs"
    run run_zsh '
      cd "$DEV_PROJECT" || return 90
      if [[ "$DEADLINE_BACKEND" == watchdog ]]; then
        _zdx_run_with_timeout() { _zdx_timeout_watchdog "$@"; }
      fi
      _dev_require_venv() { return 0; }
      _dev_python_toml_resolve() { REPLY="$PWD/.venv/bin/python"; }
      _dev_pyproject_requires_python() { print -r -- ">=3.11"; }
      _dev_pyproject_all_deps() { reply=(sample); }
      _dev_pypi_check_connectivity() { return 0; }
      exec < "$HOME/input"
      dev-check-health || return 91
      dev-check-outdated || return 92
      IFS= read -r remaining
      print -r -- "next=$remaining"
    '
    [ "$status" -eq 0 ]
    [[ "$output" == *"satisfies requires-python"* && "$output" == *"next=first"* ]]
    # The compatibility script is the only input that a probe receives.
    [ "$(cat "$HOME/inputs")" = 'python -I -: import os' ]
  done
}

@test "dev probes: the health check bounds its lock, compatibility and hook probes" {
  create_reading_probes
  export DEADLINE_STATUS
  # A backend that had to send KILL returns 137.
  for DEADLINE_STATUS in 124 137; do
  rm -f "$HOME/bounded" "$HOME/calls"
  run run_zsh '
    cd "$DEV_PROJECT" || return 90
    _dev_run_with_timeout() {
      case "${2:t} $3 ${4-}" in
        "python -I -"|"uv lock "*|"git rev-parse "*)
          print -r -- "${2:t}:$1" >> "$HOME/bounded"
          return "$DEADLINE_STATUS"
          ;;
      esac
      shift
      command "$@"
    }
    _dev_require_venv() { return 0; }
    _dev_python_toml_resolve() { REPLY="$PWD/.venv/bin/python"; }
    _dev_pyproject_requires_python() { print -r -- ">=3.11"; }
    _dev_pypi_check_connectivity() { return 0; }
    dev-check-health
  '
  [ "$status" -eq 1 ]
  [ "$(cat "$HOME/bounded")" = $'python:5\nuv:60\ngit:5' ]
  ! grep -Eq '^(python -I -|uv lock .*|git rev-parse .*)$' "$HOME/calls" || false
  [[ "$output" == *"Could not validate requires-python"* ]]
  [[ "$output" == *"uv did not finish within 60 seconds"* ]]
  [[ "$output" != *"uv.lock is current"* && "$output" != *"Run: uv lock"* ]]
  [[ "$output" == *"git did not finish within 5 seconds"* ]]
  [[ "$output" != *"hooks are not installed"* ]]
  done
}

@test "dev probes: the health check runs the installed uv and git, not same-named functions" {
  create_reading_probes
  run run_zsh '
    cd "$DEV_PROJECT" || return 90
    uv() { print -r -- "uv $*" >> "$HOME/function-calls"; }
    git() { print -r -- "git $*" >> "$HOME/function-calls"; }
    functions[bounded_run]="${functions[_dev_run_with_timeout]}"
    _dev_run_with_timeout() {
      print -r -- "$2 ${3-} ${4-}" >> "$HOME/programs"
      bounded_run "$@"
    }
    _dev_require_venv() { return 0; }
    _dev_python_toml_resolve() { REPLY="$PWD/.venv/bin/python"; }
    _dev_pyproject_requires_python() { print -r -- ">=3.11"; }
    _dev_pypi_check_connectivity() { return 0; }
    dev-check-health
  '
  [ "$status" -eq 0 ]
  [ ! -e "$HOME/function-calls" ]
  local call
  for call in 'uv lock --check' 'git rev-parse --git-path' 'uv --version ' 'git --version '; do
    grep -Fxq -- "$call" "$HOME/calls" || return 1
    # A bare name here would let PATH choose again after the lookup.
    grep -Fxq -- "$TEST_MOCK_BIN/$call" "$HOME/programs" || return 1
  done
}

@test "dev probes: the health check reports a uv or git function without a program as missing" {
  create_reading_probes
  rm -- "$TEST_MOCK_BIN/uv" "$TEST_MOCK_BIN/git"
  # The host has Git, so PATH holds only what the other probes run.
  local tool
  mkdir "$HOME/tools"
  for tool in sh find mktemp sleep rm; do
    ln -s "$(command -v "$tool")" "$HOME/tools/$tool"
  done
  run run_zsh '
    cd "$DEV_PROJECT" || return 90
    path=("$HOME/tools")
    uv() { print -r -- "uv $*" >> "$HOME/function-calls"; }
    git() { print -r -- "git $*" >> "$HOME/function-calls"; }
    _dev_require_venv() { return 0; }
    _dev_python_toml_resolve() { REPLY="$PWD/.venv/bin/python"; }
    _dev_pyproject_requires_python() { print -r -- ">=3.11"; }
    _dev_pypi_check_connectivity() { return 0; }
    dev-check-health
  '
  [ "$status" -eq 1 ]
  [[ "$output" == *"uv is required to validate uv.lock."* ]]
  [[ "$output" == *"uv not found."* && "$output" == *"git not found."* ]]
  [[ "$output" != *"uv available"* && "$output" != *"git available"* ]]
  [ ! -e "$HOME/function-calls" ]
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

@test "dev probes: an interrupted Command Line Tools probe stops selection with that status" {
  [ -x /usr/bin/python3 ] || skip "needs a system python3 path as the stand-in for the shim"
  ln -s /usr/bin/python3 "$TEST_MOCK_BIN/python3"
  printf '#!%s\nexit "${XCODE_SELECT_STATUS:-130}"\n' "$BASH" > "$TEST_MOCK_BIN/xcode-select"
  printf '#!%s\nprintf "executed\\n" >> "$HOME/executions"\n' "$BASH" > "$TEST_MOCK_BIN/python3.15"
  chmod -- 755 "$TEST_MOCK_BIN/xcode-select" "$TEST_MOCK_BIN/python3.15"

  run run_zsh '
    cd "$DEV_PROJECT" || return 90
    OSTYPE=darwin23.0
    path=("$TEST_MOCK_BIN" /usr/bin /bin)
    export XCODE_SELECT_STATUS=130
    _dev_python_toml_resolve
    print -r -- "resolve=$? selected=<$REPLY>"
    export XCODE_SELECT_STATUS=143
    hash git=/usr/bin/git
    _dev_require_command git
    print -r -- "require=$?"
  '

  [[ "$output" == *"resolve=130 selected=<>"* ]]
  [[ "$output" == *"require=143"* ]]
  [[ "$output" != *"git not found"* ]]
  [ ! -e "$HOME/executions" ]
}

@test "dev probes: an interrupted preview digest stops selection with that status" {
  cat > "$TEST_MOCK_BIN/sha256sum" <<'EOF'
#!/bin/sh
if [ ! -e "$HOME/digests" ]; then echo stopped >> "$HOME/digests"; exit 143; fi
echo later >> "$HOME/digests"
printf '%064d  -\n' 0
EOF
  chmod -- 755 "$TEST_MOCK_BIN/sha256sum"

  run run_zsh '
    cd "$DEV_PROJECT" || return 90
    path=("$TEST_MOCK_BIN" /usr/bin /bin)
    typeset -i _DEV_PREVIEW_EXEC_TRUST=1
    typeset -A _DEV_PREVIEW_EXEC_IDENTITIES=()
    _dev_preview_exec_snapshot() { zmodload -F zsh/stat b:zstat; REPLY="$1"; }
    _dev_python_toml_resolve
    print -r -- "resolve=$? selected=<$REPLY>"
  '

  [[ "$output" == *"resolve=143 selected=<>"* ]]
  [ "$(cat "$HOME/digests")" = stopped ]
}

@test "dev probes: project runner qualification keeps interpreter output off stdout" {
  mkdir -p "$DEV_PROJECT/.venv/bin"
  cat > "$DEV_PROJECT/.venv/bin/python" <<'EOF'
#!/bin/sh
[ "$2" = -c ] || exit 0
echo "probe banner"
case "$3" in *submodule_search_locations*) [ -z "$MODULE_MISSING" ] || exit 1 ;; esac
EOF
  printf '#!%s\nexit 0\n' "$DEV_PROJECT/.venv/bin/python" > "$DEV_PROJECT/.venv/bin/ruff"
  chmod -- 755 "$DEV_PROJECT/.venv/bin/python" "$DEV_PROJECT/.venv/bin/ruff"

  run run_zsh '
    cd "$DEV_PROJECT" || return 90
    local -a reply=()
    {
      _dev_project_python_tool_runner pip-audit pip_audit || return 91
      _dev_exact_project_python_tool_runner ruff ruff "" declared || return 92
      _dev_project_python_module_available pip_audit || return 93
      export MODULE_MISSING=1
      _dev_exact_project_python_tool_runner ruff ruff "" declared || return 94
    } 2>/dev/null
  '

  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "dev probes: interrupted project discovery keeps its status" {
  : > "$DEV_PROJECT/app.sh"
  cat > "$TEST_MOCK_BIN/find" <<'EOF'
#!/usr/bin/env bash
case "$*" in
  *"-print0 -prune"*) [[ "${STOPPED_SCAN:-}" != markers ]] || exit 130 ;;
  *-quit*) [[ "${STOPPED_SCAN:-}" != probe ]] || exit 143 ;;
  *) [[ "${STOPPED_SCAN:-}" != inventory ]] || exit 143 ;;
esac
exec /usr/bin/find "$@"
EOF
  chmod -- 755 "$TEST_MOCK_BIN/find"

  run run_zsh '
    cd "$DEV_PROJECT" || return 90
    local -a reply=()
    export STOPPED_SCAN=markers
    _dev_project_has_files "*.sh"; print -r -- "probe_markers=$?"
    _dev_project_files 16 "*.sh"; print -r -- "inventory_markers=$?"
    export STOPPED_SCAN=probe
    _dev_project_has_files "*.sh"; print -r -- "probe=$?"
    export STOPPED_SCAN=inventory
    _dev_project_files 16 "*.sh"; print -r -- "inventory=$?"
  '

  [[ "$output" == *"probe_markers=130"* && "$output" == *"inventory_markers=130"* ]]
  [[ "$output" == *"probe=143"* && "$output" == *"inventory=143"* ]]
  [[ "$output" != *"Could not"* ]]
}
