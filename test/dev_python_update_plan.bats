#!/usr/bin/env bats
# The plan that dev-update-python freezes before it asks: the release that
# pyvenv.cfg records, the two mandatory project files, and the argument
# grammar. The uv backend is a recorder; no interpreter or network is used.
# shellcheck disable=SC2016

setup() {
  load test_helper
  export DEV_PROJECT="$HOME/project"
  mkdir -p "$DEV_PROJECT"
  export UV_UPDATE_LOG="$TEST_TEMP_DIR/uv-update.log"
  : > "$UV_UPDATE_LOG"
}

teardown() {
  cleanup_sandbox
}

# A project whose environment metadata the test writes afterwards. The
# interpreter is a tripwire: the updater must select the runtime passively.
write_python_project() {
  cat > "$DEV_PROJECT/pyproject.toml" <<'EOF'
[project]
name = "demo"
version = "1.0.0"
requires-python = ">=3.11"
EOF
  printf 'version = 1\n' > "$DEV_PROJECT/uv.lock"

  mkdir -p "$DEV_PROJECT/.venv/bin"
  cat > "$DEV_PROJECT/.venv/bin/python" <<'EOF'
#!/usr/bin/env bash
printf 'unreviewed interpreter executed\n' > .venv/interpreter-invoked
exit 97
EOF
  chmod +x "$DEV_PROJECT/.venv/bin/python"
}

# The fields virtualenv's creator writes, in its order: version_info joins
# every component of sys.version_info and version joins the first three.
# Usage: write_virtualenv_metadata [version_info] [version]
write_virtualenv_metadata() {
  local version_info="${1:-3.14.9.final.0}" version="${2:-3.14.9}"
  cat > "$DEV_PROJECT/.venv/pyvenv.cfg" <<EOF
home = $TEST_TEMP_DIR/base/bin
implementation = CPython
python-version = ${version%.*}
version_info = $version_info
version = $version
executable = $TEST_TEMP_DIR/base/bin/python3.14
command = $TEST_TEMP_DIR/base/bin/python3 -m virtualenv $DEV_PROJECT/.venv
virtualenv = 21.14.13
include-system-site-packages = false
base-prefix = $TEST_TEMP_DIR/base
base-exec-prefix = $TEST_TEMP_DIR/base
base-executable = $TEST_TEMP_DIR/base/bin/python3.14
EOF
}

# Records every call and accepts only a runtime upgrade of one minor.
write_python_update_uv_mock() {
  cat > "$TEST_MOCK_BIN/uv" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$UV_UPDATE_LOG"
case "$*" in
  "python install --upgrade 3."[0-9]*)
    if [[ -n "${NEXT_PYTHON_RELEASE:-}" ]]; then
      printf 'implementation = CPython\nversion_info = %s\n' "$NEXT_PYTHON_RELEASE" > .venv/pyvenv.cfg || exit 98
    fi
    exit "${PYTHON_INSTALL_RC:-0}"
    ;;
  *) exit 99 ;;
esac
EOF
  chmod +x "$TEST_MOCK_BIN/uv"
}

@test "dev python update: an interrupted checksum never starts the runtime installer" {
  write_python_project
  write_virtualenv_metadata
  write_python_update_uv_mock
  export INTERRUPT_STATUS
  for INTERRUPT_STATUS in 130 143; do
    run run_zsh '
      cd "$DEV_PROJECT" || return 90
      _dev_run_with_timeout() {
        [[ "${2:t}" == cksum ]] || return 91
        return "$INTERRUPT_STATUS"
      }
      dev-update-python --yes
    '
    [ "$status" -eq "$INTERRUPT_STATUS" ]
    [ ! -s "$UV_UPDATE_LOG" ]
  done
}

@test "dev python update: the installed cksum fingerprints the project files, not a same-named function" {
  write_python_project
  write_virtualenv_metadata
  write_python_update_uv_mock
  export REAL_CKSUM
  REAL_CKSUM=$(command -v cksum)
  cat > "$TEST_MOCK_BIN/cksum" <<'EOF'
#!/usr/bin/env sh
printf 'called\n' >> "$HOME/cksum-calls"
exec "$REAL_CKSUM"
EOF
  chmod -- 755 "$TEST_MOCK_BIN/cksum"

  run run_zsh '
    cd "$DEV_PROJECT" || return 90
    cksum() { print -r -- called >> "$HOME/function-calls"; }
    functions[bounded_run]="${functions[_dev_run_with_timeout]}"
    _dev_run_with_timeout() {
      print -r -- "$2" >> "$HOME/programs"
      bounded_run "$@"
    }
    dev-update-python --dry-run
  '

  [ "$status" -eq 0 ]
  [ ! -e "$HOME/function-calls" ]
  # One call for pyproject.toml and one for uv.lock.
  [ "$(grep -c . "$HOME/cksum-calls")" -eq 2 ]
  # A bare name here would let PATH choose again after the lookup.
  [ "$(grep -Fxc "$TEST_MOCK_BIN/cksum" "$HOME/programs")" -eq 2 ]
}

@test "dev python update: a caller with FORCE_FLOAT gets the same upgrade" {
  write_python_project
  write_virtualenv_metadata
  write_python_update_uv_mock
  printf '3.14\n' > "$DEV_PROJECT/.python-version"

  # The pin, the environment metadata and both project files are each read
  # through a descriptor, whose number must not turn into a float.
  run run_zsh '
    cd "$DEV_PROJECT" || return 90
    setopt force_float
    dev-update-python --yes || return 91
    [[ -o force_float ]]
  '

  [ "$status" -eq 0 ]
  [ "$(cat "$UV_UPDATE_LOG")" = "python install --upgrade 3.14" ]
  [ ! -e "$DEV_PROJECT/.venv/interpreter-invoked" ]
}

@test "dev python update: virtualenv metadata with both version fields plans the upgrade" {
  write_python_project
  write_virtualenv_metadata
  write_python_update_uv_mock

  run run_zsh '
    cd "$DEV_PROJECT"
    _dev_confirm_outcome() { print -u2 -r -- "UNEXPECTED_PROMPT"; REPLY=confirmed; }
    NO_COLOR=1 dev-update-python --dry-run
  '

  [ "$status" -eq 0 ]
  [[ "$output" != *"UNEXPECTED_PROMPT"* ]]
  [[ "$output" != *"conflicting Python versions"* ]]
  [[ "$output" == *"Current venv Python: Python 3.14.9"$'\n'* ]]
  [[ "$output" == *"Python minor selected for patch upgrade: 3.14"* ]]
  printf '%s\n' "$output" | grep -Eq \
    '^  1 +Upgrade the uv-managed runtime +uv python install --upgrade 3[.]14$'
  [[ "$output" == *"Dry run: 1 runtime upgrade planned; nothing was changed."* ]]
  [ ! -s "$UV_UPDATE_LOG" ]
  [ ! -e "$DEV_PROJECT/.venv/interpreter-invoked" ]
}

@test "dev python update: the runtime that virtualenv metadata records is upgraded once" {
  write_python_project
  write_virtualenv_metadata
  write_python_update_uv_mock

  run run_zsh 'cd "$DEV_PROJECT" && dev-update-python --yes'

  [ "$status" -eq 0 ]
  [ "$(cat "$UV_UPDATE_LOG")" = "python install --upgrade 3.14" ]
  [ ! -e "$DEV_PROJECT/.venv/interpreter-invoked" ]
}

@test "dev python update: a pre-release level is compared only where both fields record one" {
  write_python_project
  write_python_update_uv_mock
  local version_info version expected
  # virtualenv on a pre-release interpreter, then the two spellings of one
  # release candidate, then a final release beside its plain version.
  for version_info in 3.15.0.alpha.1 3.15.0.candidate.2 3.15.0.final.0; do
    case "$version_info" in
      *alpha*) version=3.15.0 expected=3.15.0a1 ;;
      *candidate*) version=3.15.0rc2 expected=3.15.0rc2 ;;
      *) version=3.15.0 expected=3.15.0 ;;
    esac
    write_virtualenv_metadata "$version_info" "$version"

    run run_zsh 'cd "$DEV_PROJECT" && NO_COLOR=1 dev-update-python --dry-run'

    [ "$status" -eq 0 ]
    [[ "$output" == *"Current venv Python: Python $expected"$'\n'* ]]
    [[ "$output" == *"Python minor selected for patch upgrade: 3.15"* ]]
  done
  [ ! -s "$UV_UPDATE_LOG" ]
}

@test "dev python update: version fields that record different releases are refused" {
  write_python_project
  write_python_update_uv_mock
  local pair
  for pair in \
    '3.14.9.final.0 3.14.8' \
    '3.14.9.final.0 3.13.9' \
    '3.14.9.final.0 4.14.9' \
    '3.15.0.alpha.1 3.15.0b1' \
    '3.15.0.candidate.1 3.15.0rc2' \
    '3.15.0.final.0 3.15.0rc1' \
    '3.15.0a1 3.15.0.final.0'; do
    write_virtualenv_metadata "${pair% *}" "${pair#* }"

    run run_zsh 'cd "$DEV_PROJECT" && dev-update-python --yes'

    [ "$status" -eq 1 ]
    [[ "$output" == *"Invalid or conflicting Python versions in pyvenv.cfg."* ]]
  done
  [ ! -s "$UV_UPDATE_LOG" ]
  [ ! -e "$DEV_PROJECT/.venv/interpreter-invoked" ]
}

@test "dev python update: metadata bytes that change under an unchanged release stop the upgrade" {
  write_python_project
  write_virtualenv_metadata
  write_python_update_uv_mock

  # The rewrite keeps the inode, the size, and both recorded releases. Whether
  # it also moves a timestamp of the identity depends on the clock, so the
  # identity is pinned to its first value: only the exact bytes read before
  # the prompt can then tell the two files apart.
  run run_zsh '
    cd "$DEV_PROJECT"
    functions[reviewed_python_config]="${functions[_dev_update_python_config]}"
    typeset -g reviewed_identity=""
    _dev_update_python_config() {
      reviewed_python_config "$@" || return $?
      [[ -n "$reviewed_identity" ]] || reviewed_identity="${reply[1]}"
      reply[1]="$reviewed_identity"
    }
    _dev_confirm_outcome() {
      local reviewed=""
      reviewed=$(<.venv/pyvenv.cfg) || return 1
      [[ "$reviewed" == *"virtualenv = 21.14.13"* ]] || return 1
      print -r -- "${reviewed/virtualenv = 21.14.13/virtualenv = 21.14.14}" \
        > .venv/pyvenv.cfg || return 1
      REPLY=confirmed
    }
    dev-update-python
  '

  [ "$status" -eq 1 ]
  [[ "$output" == *"changed after authorization"* ]]
  [ ! -s "$UV_UPDATE_LOG" ]
  grep -Fxq 'virtualenv = 21.14.14' "$DEV_PROJECT/.venv/pyvenv.cfg"
}

@test "dev python update: a mandatory project file removed before the plan is frozen stops the upgrade" {
  write_python_project
  printf 'version_info = 3.11.9\nimplementation = CPython\n' \
    > "$DEV_PROJECT/.venv/pyvenv.cfg"
  write_python_update_uv_mock
  export REMOVED_INPUT
  local mode
  for REMOVED_INPUT in uv.lock pyproject.toml; do
    for mode in --yes --dry-run; do
      write_python_project
      export UPDATE_MODE="$mode"

      # The file passes the existence check and is gone before its fingerprint.
      run run_zsh '
        cd "$DEV_PROJECT"
        functions[reviewed_require_file]="${functions[_dev_require_file]}"
        _dev_require_file() {
          reviewed_require_file "$@" || return $?
          [[ "$1" != "$REMOVED_INPUT" ]] || command rm -f -- "$REMOVED_INPUT"
        }
        dev-update-python "$UPDATE_MODE"
      '

      [ "$status" -eq 1 ]
      [[ "$output" == *"$REMOVED_INPUT"* ]]
      [[ "$output" != *"Dry run: 1 runtime upgrade planned; nothing was changed."* ]]
      [ ! -e "$DEV_PROJECT/$REMOVED_INPUT" ]
      [ ! -s "$UV_UPDATE_LOG" ]
    done
  done
}

@test "dev python update: help stands alone and the whole argument vector is validated" {
  write_python_project
  write_virtualenv_metadata
  write_python_update_uv_mock

  run run_zsh '
    cd "$DEV_PROJECT"
    _dev_header() { print -u2 -r -- "OPERATIONAL_PROBE"; return 98; }
    local -a vector=()
    local rc=0 line=""
    for line in "--help --unknown" "--unknown --help" "--help --dry-run" \
      "--dry-run --help" "-h --yes" "--help --help" "--dry-run operand"; do
      vector=(${=line})
      rc=0
      dev-update-python "${vector[@]}" > "$HOME/out" 2> "$HOME/err" || rc=$?
      (( rc == 2 )) || { print -u2 -r -- "status $rc for: $line"; return 91; }
      [[ ! -s "$HOME/out" ]] || return 92
      command grep -Eq "must be the only argument\.|dev-update-python accepts no positional arguments\." "$HOME/err" || return 93
      rc=0
      dev-menu dev-update-python "${vector[@]}" > "$HOME/out" 2> "$HOME/err" || rc=$?
      (( rc == 2 )) || { print -u2 -r -- "dispatched status $rc for: $line"; return 94; }
    done
    rc=0
    dev-update-python "" > "$HOME/out" 2> "$HOME/err" || rc=$?
    (( rc == 2 )) || return 95
    for line in --help -h; do
      dev-update-python "$line" > "$HOME/out" 2> "$HOME/err" || return 96
      [[ ! -s "$HOME/out" ]] || return 97
      command grep -Fq "Usage: dev-update-python [--dry-run] [-y|--yes] [-h|--help]" "$HOME/err" \
        || return 98
    done
    dev-update-python --help --unknown
  '

  [ "$status" -eq 2 ]
  [[ "$output" == *"--help must be the only argument."* ]]
  [[ "$output" != *"Usage:"* ]]
  [[ "$output" != *"OPERATIONAL_PROBE"* ]]
  [ ! -s "$UV_UPDATE_LOG" ]
}

@test "dev python update: missing implementation is distinct from a non-CPython environment" {
  write_python_project
  printf 'version = 3.15.1\n' > "$DEV_PROJECT/.venv/pyvenv.cfg"
  write_python_update_uv_mock
  run run_zsh 'cd "$DEV_PROJECT" && dev-update-python --yes'
  [ "$status" -eq 1 ]
  [[ "$output" == *".venv/pyvenv.cfg does not record the Python implementation."* ]]
  [[ "$output" == *"Use a uv or virtualenv environment that records implementation = CPython."* ]]
  [[ "$output" != *"require a CPython .venv"* ]]
  [ ! -s "$UV_UPDATE_LOG" ]
  [ ! -e "$DEV_PROJECT/.venv/interpreter-invoked" ]
}

@test "dev python update: the step records planned, current and changed project metadata without executing Python" {
  write_python_project
  write_virtualenv_metadata
  write_python_update_uv_mock
  run run_zsh '
    cd "$DEV_PROJECT" || return 90
    local -a reply
    _dev_step_exec dev-update-python --dry-run || return 91
    print -r -- "preview=$reply[1]:$reply[2]"
    _dev_step_exec dev-update-python --yes || return 92
    print -r -- "unchanged=$reply[1]:$reply[2]"
    export NEXT_PYTHON_RELEASE=3.14.10
    _dev_step_exec dev-update-python --yes || return 93
    print -r -- "changed=$reply[1]:$reply[2]"
  '
  [ "$status" -eq 0 ]
  [[ "$output" == *"preview=planned:uv python install --upgrade 3.14"* ]]
  [[ "$output" == *"unchanged=current:.venv reports Python 3.14.9"* ]]
  [[ "$output" == *"changed=updated:.venv reports Python 3.14.9 → Python 3.14.10"* ]]
  [ "$(wc -l < "$UV_UPDATE_LOG")" -eq 2 ]
  [ ! -e "$DEV_PROJECT/.venv/interpreter-invoked" ]
}

@test "dev python update: standalone change evidence is confined to the reviewed minor and environment" {
  write_python_project
  write_virtualenv_metadata
  write_python_update_uv_mock
  export NEXT_PYTHON_RELEASE=3.14.10
  run run_zsh 'cd "$DEV_PROJECT" && dev-update-python --yes > "$HOME/stdout"'
  [ "$status" -eq 0 ]
  [ ! -s "$HOME/stdout" ]
  [[ "$output" == *".venv reports Python 3.14.9 → Python 3.14.10."* ]]
  export NEXT_PYTHON_RELEASE=3.15.1
  run run_zsh 'cd "$DEV_PROJECT" && dev-update-python --yes'
  [ "$status" -eq 1 ]
  [[ "$output" == *"The project environment no longer reports the reviewed CPython minor."* ]]
  [[ "$output" != *"→ Python 3.15.1"* ]]
  [ ! -e "$DEV_PROJECT/.venv/interpreter-invoked" ]
}

@test "dev python update: an interrupted uv returns its status without a failed or completed verdict" {
  write_python_project
  write_virtualenv_metadata
  write_python_update_uv_mock
  export PYTHON_INSTALL_RC
  for PYTHON_INSTALL_RC in 130 143; do
    run run_zsh 'cd "$DEV_PROJECT" && dev-update-python --yes'
    [ "$status" -eq "$PYTHON_INSTALL_RC" ]
    [[ "$output" != *"installation failed"* ]]
    [[ "$output" == *"Python installation interrupted."* ]]
    [[ "$output" != *".venv reports"* ]]
  done
  [ ! -e "$DEV_PROJECT/.venv/interpreter-invoked" ]
}
