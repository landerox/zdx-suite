#!/usr/bin/env bats
# Probe interruptions must stop a maintenance run before later backends start.
# shellcheck disable=SC2016,SC2030,SC2031

setup() {
  load test_helper
  export DEV_PROJECT="$HOME/project"
  mkdir -p "$DEV_PROJECT/.github/workflows"
  printf '[project]\nname = "demo"\ndependencies = ["sample>=1.0.0"]\n' > "$DEV_PROJECT/pyproject.toml"
  printf 'version = 1\n' > "$DEV_PROJECT/uv.lock"
  printf 'repos: []\n' > "$DEV_PROJECT/.pre-commit-config.yaml"
  cp "$DEV_PROJECT/pyproject.toml" "$HOME/original"
  local tool
  for tool in uv git; do
    cat > "$TEST_MOCK_BIN/$tool" <<'SH'
#!/usr/bin/env sh
printf '%s\n' "$0 $*" >> "$HOME/executed"
exit 98
SH
    chmod -- 755 "$TEST_MOCK_BIN/$tool"
  done
  cat > "$TEST_MOCK_BIN/curl" <<'SH'
#!/usr/bin/env sh
printf '%s\n' "$*" >> "$HOME/queries"
printf '200 0.001 1 127.0.0.1'
exit "${CURL_STATUS:-0}"
SH
  chmod -- 755 "$TEST_MOCK_BIN/curl"
}

teardown() {
  cleanup_sandbox
}

assert_interrupted_project() {
  [ "$status" -eq "$INTERRUPT_STATUS" ]
  [ ! -e "$HOME/executed" ]
  [ ! -d "$DEV_PROJECT/.dev-suite-backups" ]
  cmp "$HOME/original" "$DEV_PROJECT/pyproject.toml"
  [ "$(cat "$DEV_PROJECT/uv.lock")" = 'version = 1' ]
  [ "$(cat "$DEV_PROJECT/.pre-commit-config.yaml")" = 'repos: []' ]
}

@test "dev update interrupts: a stopped metadata probe cannot start a check backend or save a report" {
  printf 'pass\n' > "$DEV_PROJECT/test_demo.py"
  export INTERRUPT_STATUS DEV_OPERATION
  for INTERRUPT_STATUS in 130 143; do
    for DEV_OPERATION in dev-check-health dev-run-ruff dev-check-types dev-run-tests dev-run-coverage dev-run-all-checks; do
      run run_zsh '
        cd "$DEV_PROJECT" || return 90
        _dev_python_toml_resolve() { REPLY=""; return "$INTERRUPT_STATUS"; }
        _dev_report_save() { print -r -- report >> "$HOME/executed"; return 98; }
        _dev_exact_project_python_tool_runner() { print -r -- runner >> "$HOME/executed"; return 98; }
        if [[ "$DEV_OPERATION" == dev-check-health ]]; then
          dev-check-health --report
        else
          "$DEV_OPERATION"
        fi
      '
      assert_interrupted_project
      [ ! -e "$HOME/queries" ]
    done
  done
}

@test "dev update interrupts: a stopped PyPI health probe cannot save a partial report" {
  export INTERRUPT_STATUS
  for INTERRUPT_STATUS in 130 143; do
    export CURL_STATUS="$INTERRUPT_STATUS"
    run run_zsh '
      cd "$DEV_PROJECT" || return 90
      _dev_report_save() { print -r -- report > "$HOME/saved"; return 98; }
      dev-check-health --report
    '
    [ "$status" -eq "$INTERRUPT_STATUS" ]
    [ -s "$HOME/queries" ]
    [ ! -e "$HOME/saved" ]
    [[ "$output" != *"unreachable"* && "$output" != *"Project health:"* ]]
  done
}

@test "dev update interrupts: coverage never selects another backend after a stopped module probe" {
  export INTERRUPT_STATUS
  for INTERRUPT_STATUS in 130 143; do
    run run_zsh '
      cd "$DEV_PROJECT" || return 90
      _dev_require_venv() { return 0; }
      _dev_project_python_module_available() { return "$INTERRUPT_STATUS"; }
      _dev_exact_project_python_tool_runner() { print -r -- fallback >> "$HOME/executed"; return 98; }
      dev-run-coverage example.py
    '
    assert_interrupted_project
    [[ "$output" != *"No coverage backend"* ]]
  done
}

@test "dev update interrupts: a stopped metadata probe cannot start a lock, a network query or host maintenance" {
  export INTERRUPT_STATUS DEV_OPERATION
  for INTERRUPT_STATUS in 130 143; do
    for DEV_OPERATION in dev-update-lock dev-update-deps dev-update-precommit dev-update-actions dev-update-all; do
      run run_zsh '
        cd "$DEV_PROJECT" || return 90
        _dev_run_with_timeout() { return "$INTERRUPT_STATUS"; }
        _dev_delegate_sys() { print -r -- host >> "$HOME/executed"; return 98; }
        _dev_confirm_ask() { print -r -- prompt >> "$HOME/executed"; return 98; }
        if [[ "$DEV_OPERATION" == dev-update-lock ]]; then
          dev-update-lock
        else
          "$DEV_OPERATION" --yes
        fi
      '
      assert_interrupted_project
      [ ! -e "$HOME/queries" ]
      [[ "$output" != *"Python 3.11+ with tomllib is required"* ]]
    done
  done
}

@test "dev update interrupts: an interrupted PyPI probe cannot authorize work even after an HTTP 200" {
  export INTERRUPT_STATUS DEV_OPERATION
  for INTERRUPT_STATUS in 130 143; do
    export CURL_STATUS="$INTERRUPT_STATUS"
    for DEV_OPERATION in dev-update-all dev-update-deps dev-update-precommit; do
      run run_zsh '
        cd "$DEV_PROJECT" || return 90
        _dev_delegate_sys() { print -r -- host >> "$HOME/executed"; return 98; }
        _dev_update_workspace_create() { print -r -- workspace >> "$HOME/executed"; return 98; }
        "$DEV_OPERATION" --yes
      '
      assert_interrupted_project
      [ -s "$HOME/queries" ]
      [[ "$output" != *"unreachable"* ]]
    done
  done
}

@test "dev update interrupts: PyPI parses a successful curl with a private IFS but rejects failed HTTP 200 output" {
  run run_zsh '
    cd "$DEV_PROJECT" || return 90
    local IFS=:
    _dev_pypi_check_connectivity || return 91
    [[ "$IFS" == : ]] || return 92
    export CURL_STATUS=28
    _dev_pypi_check_connectivity
  '
  [ "$status" -eq 1 ]
  [ "$(wc -l < "$HOME/queries")" -eq 2 ]
}

@test "dev update interrupts: an interrupted response is never cached or retried" {
  export INTERRUPT_STATUS
  for INTERRUPT_STATUS in 130 143; do
    export CURL_STATUS="$INTERRUPT_STATUS"
    : > "$HOME/queries"
    run run_zsh '
      cd "$DEV_PROJECT" || return 90
      DEV_PYPI_RETRIES=1
      _dev_pypi_cache_init || return 91
      {
        _dev_pypi_latest sample > "$HOME/out"
      } always {
        _dev_pypi_cache_cleanup
      }
    '
    assert_interrupted_project
    [ "$(wc -l < "$HOME/queries")" -eq 1 ]
    [ ! -s "$HOME/out" ]
  done
}

@test "dev update interrupts: a stopped prefetch worker prevents any specifier planning" {
  export INTERRUPT_STATUS
  for INTERRUPT_STATUS in 130 143; do
    run run_zsh '
      cd "$DEV_PROJECT" || return 90
      DEV_PYPI_JOBS=1
      _dev_pypi_latest() { return "$INTERRUPT_STATUS"; }
      _dev_update_specifier() { print -r -- planned >> "$HOME/executed"; return 98; }
      dev-update-deps --yes
    '
    assert_interrupted_project
  done
}

@test "dev update interrupts: interrupted specifier queries stop dependency and hook workflows before approval" {
  export INTERRUPT_STATUS DEV_OPERATION
  for INTERRUPT_STATUS in 130 143; do
    for DEV_OPERATION in dev-update-deps dev-update-precommit; do
      run run_zsh '
        cd "$DEV_PROJECT" || return 90
        _dev_pypi_prefetch() { return 0; }
        _dev_pypi_latest() { return "$INTERRUPT_STATUS"; }
        _dev_update_specifier_plan() { print -r -- "eligible|sample|1.0.0|—|"; }
        _dev_confirm_ask() { print -r -- prompt >> "$HOME/executed"; return 98; }
        "$DEV_OPERATION"
      '
      assert_interrupted_project
    done
  done
}
