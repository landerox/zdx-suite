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

@test "dev update interrupts: a stopped file inventory ends its command before any backend" {
  mkdir -p "$HOME/plain"
  export INTERRUPT_STATUS DEV_OPERATION DEV_STOPPED_PATTERN
  local route
  for INTERRUPT_STATUS in 130 143; do
    for route in 'dev-check-health *.py' 'dev-check-types *.py' 'dev-run-ruff *.py' \
      'dev-run-ruff-format *.py' 'dev-run-tflint *.tofu' 'dev-run-tflint *.tf' \
      'dev-run-markdownlint *.md' 'dev-run-shellcheck *.sh' 'dev-run-bandit *.py' \
      'dev-run-all-checks *.py' 'dev-run-all-checks *.tf' 'dev-run-all-checks *.sh' \
      'dev-run-all-checks *.md'; do
      DEV_OPERATION="${route%% *}" DEV_STOPPED_PATTERN="${route#* }"
      run run_zsh '
        cd "$DEV_PROJECT" || return 90
        # Health lists files only where no other Python marker exists.
        [[ "$DEV_OPERATION" != dev-check-health ]] || cd "$HOME/plain" || return 90
        _dev_project_has_files() {
          (( ${@[(Ie)$DEV_STOPPED_PATTERN]} )) && return "$INTERRUPT_STATUS"
          [[ "$DEV_STOPPED_PATTERN $1" == "*.tf *.tofu" || "$DEV_OPERATION" == *all-checks ]] \
            && return 1
          return 0
        }
        _dev_project_files() { reply=(); return "$INTERRUPT_STATUS"; }
        _dev_has_tests() { return 1; }
        _dev_python_tool_runner() { print -r -- runner >> "$HOME/executed"; return 98; }
        _dev_node_tool_runner() { print -r -- runner >> "$HOME/executed"; return 98; }
        _dev_require_command() { print -r -- runner >> "$HOME/executed"; return 98; }
        _dev_run_captured() { print -r -- gate >> "$HOME/executed"; return 98; }
        "$DEV_OPERATION"
      '
      assert_interrupted_project
      [[ "$output" != *"not applicable"* && "$output" != *"No applicable checks"* ]]
    done
  done
}

@test "dev update interrupts: an inventory stopped inside a gate leaves the later gates not run" {
  mkdir -p "$HOME/plain"
  : > "$HOME/plain/run.sh"
  : > "$HOME/plain/notes.md"
  printf '#!%s\nprintf "later gate\\n" >> "$HOME/executed"\n' "$BASH" > "$TEST_MOCK_BIN/markdownlint"
  chmod -- 755 "$TEST_MOCK_BIN/markdownlint"
  export INTERRUPT_STATUS
  for INTERRUPT_STATUS in 130 143; do
    run run_zsh '
      cd "$HOME/plain" || return 90
      functions[_dev_original_project_files]="${functions[_dev_project_files]}"
      _dev_project_files() {
        (( ! ${@[(Ie)*.sh]} )) || { reply=(); return "$INTERRUPT_STATUS"; }
        _dev_original_project_files "$@"
      }
      dev-run-all-checks
    '
    [ "$status" -eq "$INTERRUPT_STATUS" ]
    [ ! -e "$HOME/executed" ]
    [[ "$output" == *"[1/2] ShellCheck — interrupted"* ]]
    printf '%s\n' "$output" | grep -Eq '^  Markdownlint +– not run +checks interrupted$'
  done
}

@test "dev update interrupts: a stopped compatibility, lock or hook probe ends the health check without a report" {
  mkdir -p "$DEV_PROJECT/.venv/bin"
  cat > "$DEV_PROJECT/.venv/bin/python" <<'SH'
#!/usr/bin/env sh
case "$1 $2" in
  '-I -c') printf 'cpython|3.12.2\n' ;;
  '-I -')
    printf 'compatibility\n' >> "$HOME/probes"
    [ "$DEV_STOPPED_PROBE" != compatibility ] || exit "$INTERRUPT_STATUS"
    printf 'yes\n'
    ;;
  *) printf 'Python 3.12.2\n' ;;
esac
SH
  cat > "$TEST_MOCK_BIN/uv" <<'SH'
#!/usr/bin/env sh
[ "$1" = lock ] || exit 0
printf 'lock\n' >> "$HOME/probes"
[ "$DEV_STOPPED_PROBE" != lock ] || exit "$INTERRUPT_STATUS"
SH
  cat > "$TEST_MOCK_BIN/git" <<'SH'
#!/usr/bin/env sh
[ "$1" = rev-parse ] || exit 0
printf 'hook\n' >> "$HOME/probes"
[ "$DEV_STOPPED_PROBE" != hook ] || exit "$INTERRUPT_STATUS"
printf '%s\n' "$HOME/installed-hook"
SH
  : > "$HOME/installed-hook"
  chmod -- 755 "$DEV_PROJECT/.venv/bin/python" "$TEST_MOCK_BIN/uv" "$TEST_MOCK_BIN/git" "$HOME/installed-hook"
  export INTERRUPT_STATUS DEV_STOPPED_PROBE
  local route
  for route in 0:none:compatibility,lock,hook,network \
    130:compatibility:compatibility 143:compatibility:compatibility \
    130:lock:compatibility,lock 143:lock:compatibility,lock \
    130:hook:compatibility,lock,hook 143:hook:compatibility,lock,hook; do
    INTERRUPT_STATUS="${route%%:*}" DEV_STOPPED_PROBE="${route#*:}"
    DEV_STOPPED_PROBE="${DEV_STOPPED_PROBE%%:*}"
    rm -f "$HOME/probes"
    rm -rf "$DEV_PROJECT/dev-suite-reports"
    run run_zsh '
      cd "$DEV_PROJECT" || return 90
      _dev_require_venv() { return 0; }
      _dev_python_toml_resolve() { REPLY="$PWD/.venv/bin/python"; }
      _dev_pyproject_requires_python() { print -r -- ">=3.11"; }
      _dev_pypi_check_connectivity() { print -r -- network >> "$HOME/probes"; }
      dev-check-health --report
    '
    [ "$status" -eq "$INTERRUPT_STATUS" ]
    [ "$(paste -s -d , - < "$HOME/probes")" = "${route##*:}" ]
    if [ "$DEV_STOPPED_PROBE" = none ]; then
      [[ "$output" == *"Project health: all checks passed."* ]]
      [ -d "$DEV_PROJECT/dev-suite-reports" ]
    else
      [ ! -e "$DEV_PROJECT/dev-suite-reports" ]
    fi
  done
}

@test "dev update interrupts: a signal after a report or backup is published leaves one name for it" {
  # rm receives the signal once, when it removes the private name.
  cat > "$TEST_MOCK_BIN/rm" <<'SH'
#!/usr/bin/env sh
case "$*" in
  *"$DEV_STOPPED_PATTERN"*)
    if [ ! -e "$HOME/stopped" ]; then
      : > "$HOME/stopped"
      exit "$INTERRUPT_STATUS"
    fi ;;
esac
exec "$REAL_RM" "$@"
SH
  chmod -- 755 "$TEST_MOCK_BIN/rm"
  export REAL_RM INTERRUPT_STATUS DEV_STOPPED_PATTERN=none
  REAL_RM=$(PATH=/usr/bin:/bin command -v rm)
  local artifact
  for INTERRUPT_STATUS in 130 143; do
    for artifact in report backup; do
      rm -rf "$HOME/stopped" "$DEV_PROJECT/dev-suite-reports" "$DEV_PROJECT/.dev-suite-backups"
      if [ "$artifact" = report ]; then
        DEV_STOPPED_PATTERN=dev-suite-reports/.report.
        run run_zsh '
          cd "$DEV_PROJECT" || return 90
          _dev_report_init "Fixture"
          _dev_report_save fixture.md
        '
      else
        DEV_STOPPED_PATTERN=.dev-suite-backups/..v2-pyproject.toml.
        run run_zsh 'cd "$DEV_PROJECT" && _dev_backup_project_file pyproject.toml'
      fi
      [ -e "$HOME/stopped" ]
      [ "$status" -eq "$INTERRUPT_STATUS" ]
      [[ "$output" != *"refusing automatic cleanup"* ]]
      find "$DEV_PROJECT" -type f ! -name .gitignore \
        \( -path '*/dev-suite-reports/*' -o -path '*/.dev-suite-backups/*' \) > "$HOME/published"
      [ "$(grep -c . "$HOME/published")" -eq 1 ]
      ! grep -Fq "$DEV_STOPPED_PATTERN" "$HOME/published" || false
    done
  done
  # The first attempt fails for another reason, and the signal stops the second.
  cat > "$TEST_MOCK_BIN/rm" <<'SH'
#!/usr/bin/env sh
printf 'attempt\n' >> "$HOME/attempts"
[ "$(grep -c . "$HOME/attempts")" -eq 1 ] && exit 1
exit 143
SH
  run run_zsh '_dev_state_link_finish "$HOME/private-name"'
  [ "$status" -eq 143 ]
  # BATS runs rm once more after the sandbox is gone.
  "$REAL_RM" "$TEST_MOCK_BIN/rm"
  hash -r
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

@test "dev update interrupts: a stopped check workspace leaves later gates not run" {
  mkdir -p "$HOME/plain"
  : > "$HOME/plain/run.sh"
  : > "$HOME/plain/notes.md"
  printf '#!%s\nprintf "later gate\\n" >> "$HOME/executed"\n' "$BASH" \
    > "$TEST_MOCK_BIN/markdownlint"
  chmod -- 755 "$TEST_MOCK_BIN/markdownlint"
  mock_stoppable mktemp
  export STOPPED_CALL='mktemp -d */zdx-dev-update.*'
  run run_zsh '
    cd "$HOME/plain" || return 90
    interrupted=0
    dev-run-all-checks
    local -i command_rc=$?
    print -r -- "caller=$interrupted"
    return $command_rc
  '
  [ "$status" -eq 143 ]
  [ ! -e "$HOME/executed" ]
  [[ "$output" == *"[1/2] ShellCheck — interrupted"* ]]
  [[ "$output" == *caller=0* ]]
  printf '%s\n' "$output" | grep -Eq '^  Markdownlint +– not run +checks interrupted$'
}

@test "dev update interrupts: full maintenance keeps a stopped metadata read out of the caller's variables" {
  printf '#!/usr/bin/env sh\nexit 130\n' > "$TEST_MOCK_BIN/python3"
  chmod -- 755 "$TEST_MOCK_BIN/python3"
  export INTERRUPT_STATUS=130
  run run_zsh '
    cd "$DEV_PROJECT" || return 90
    interrupted=0
    _dev_delegate_sys() { print -r -- host >> "$HOME/executed"; return 98; }
    dev-update-all --yes
    local -i command_rc=$?
    print -r -- "caller=$interrupted"
    return $command_rc
  '
  assert_interrupted_project
  [[ "$output" == *caller=0* ]]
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

# curl answers every package with 2.0.0 and records each request.
mock_pypi_answers() {
  cat > "$TEST_MOCK_BIN/curl" <<'SH'
#!/usr/bin/env sh
printf '%s\n' "$*" >> "$HOME/queries"
while [ "$#" -gt 0 ]; do
  [ "$1" != -o ] || { printf '{"info":{"version":"2.0.0"}}' > "$2"; break; }
  shift
done
printf '200 0.001 1 127.0.0.1'
SH
  chmod -- 755 "$TEST_MOCK_BIN/curl"
}

@test "dev update interrupts: a stopped cache creation or publication queries nothing more" {
  printf '[project]\nname = "demo"\ndependencies = ["sample>=1.0.0", "pre-commit>=1.0.0"]\n' \
    > "$DEV_PROJECT/pyproject.toml"
  cp "$DEV_PROJECT/pyproject.toml" "$HOME/original"
  mock_stoppable mktemp chmod ln rm
  mock_pypi_answers
  export INTERRUPT_STATUS=143 STOPPED_CALL DEV_OPERATION
  local queried
  for STOPPED_CALL in 'mktemp -d */zdx-dev-pypi.*' 'chmod -- 700 */zdx-dev-pypi.*' \
    'ln -- */zdx-dev-pypi.*' 'rm -f -- */zdx-dev-pypi.*/.version.*'; do
    for DEV_OPERATION in dev-update-deps dev-update-precommit; do
      : > "$HOME/queries"
      run run_zsh '
        cd "$DEV_PROJECT" || return 90
        DEV_PYPI_JOBS=1 DEV_PYPI_RETRIES=0
        "$DEV_OPERATION" --yes
      '
      assert_interrupted_project
      queried=$(grep -c /pypi/ "$HOME/queries") || true
      case "$STOPPED_CALL" in
        ln*|rm*) [ "$queried" -eq 1 ] ;;
        *) [ "$queried" -eq 0 ] ;;
      esac
    done
  done
  # BATS runs rm once more after the sandbox is gone.
  rm "$TEST_MOCK_BIN/rm"
  hash -r
}

@test "dev update interrupts: a package whose answer cannot be cached is queried once" {
  mock_pypi_answers
  # Only the publication of a cache entry fails.
  cat > "$TEST_MOCK_BIN/ln" <<'SH'
#!/usr/bin/env sh
case "$*" in */zdx-dev-pypi.*) exit 1 ;; esac
exec /bin/ln "$@"
SH
  chmod -- 755 "$TEST_MOCK_BIN/ln"
  : > "$HOME/queries"
  run run_zsh '
    cd "$DEV_PROJECT" || return 90
    DEV_PYPI_JOBS=1 DEV_PYPI_RETRIES=0
    dev-update-deps --yes
  '
  [ "$status" -eq 1 ]
  [ "$(grep -c /pypi/ "$HOME/queries")" -eq 1 ]
  cmp "$HOME/original" "$DEV_PROJECT/pyproject.toml"
}

@test "dev update interrupts: a stopped dependency snapshot keeps its status and starts no later step" {
  export INTERRUPT_STATUS STOPPED_STEP REAL_PYTHON
  REAL_PYTHON=$(_zdx_test_python_path 11)
  cat > "$TEST_MOCK_BIN/python3" <<'SH'
#!/usr/bin/env sh
case "$STOPPED_STEP:$4" in
  fingerprint:*/pyproject.toml.original) exit "$INTERRUPT_STATUS" ;;
esac
exec "$REAL_PYTHON" "$@"
SH
  cat > "$TEST_MOCK_BIN/cp" <<'SH'
#!/usr/bin/env sh
for last do :; done
case "$STOPPED_STEP:$last" in
  copy:*/pyproject.toml.original) exit "$INTERRUPT_STATUS" ;;
esac
exec /bin/cp "$@"
SH
  chmod -- 755 "$TEST_MOCK_BIN/python3" "$TEST_MOCK_BIN/cp"
  for STOPPED_STEP in fingerprint copy; do
    for INTERRUPT_STATUS in 130 143; do
      run run_zsh '
        cd "$DEV_PROJECT" || return 90
        _dev_delegate_sys() { return 0; }
        dev-update-terraform() { return 0; }
        dev-update-tflint() { return 0; }
        dev-clean-all() { print -r -- cleanup >> "$HOME/executed"; }
        dev-update-all --yes
      '
      assert_interrupted_project
    done
  done
}

@test "dev update interrupts: a signal during the dependency backup publishes nothing" {
  cat > "$TEST_MOCK_BIN/cp" <<'SH'
#!/usr/bin/env sh
# The invocation backup is the one plain copy of the live manifest.
if [ "$1" = -- ] && [ "$2" = "$DEV_PROJECT/pyproject.toml" ]; then
  kill -TERM "$ZDX_MAIN_PID"
fi
exec /bin/cp "$@"
SH
  cat > "$TEST_MOCK_BIN/mv" <<'SH'
#!/usr/bin/env sh
for last do :; done
[ "$last" = "$DEV_PROJECT/pyproject.toml" ] && printf 'published\n' >> "$HOME/publications"
exec /bin/mv "$@"
SH
  chmod -- 755 "$TEST_MOCK_BIN/cp" "$TEST_MOCK_BIN/mv"
  run run_zsh '
    cd "$DEV_PROJECT" || return 90
    export ZDX_MAIN_PID=$$
    _dev_pypi_prefetch() { return 0; }
    _dev_pypi_latest() { print -r -- 2.0.0; }
    dev-update-deps --yes
  '
  [ "$status" -eq 143 ]
  [[ "$output" == *"Backup saved"* ]]
  [ ! -e "$HOME/publications" ]
  [ ! -e "$HOME/executed" ]
  cmp "$HOME/original" "$DEV_PROJECT/pyproject.toml"
}

@test "dev update interrupts: a signal during prefetch stops the transfer before returning" {
  cat > "$TEST_MOCK_BIN/curl" <<'SH'
#!/usr/bin/env sh
case "$*" in
  */pypi/*)
    printf '%s\n' "$$" > "$HOME/transfer.pid"
    kill -TERM "$ZDX_MAIN_PID"
    exec sleep 3 >/dev/null 2>&1
    ;;
esac
printf '200 0.001 1 127.0.0.1'
SH
  export INTERRUPT_STATUS=143
  # Liveness is checked before the shell exits, which would signal its jobs.
  run run_zsh '
    cd "$DEV_PROJECT" || return 90
    export ZDX_MAIN_PID=$$
    DEV_PYPI_JOBS=1
    dev-update-deps --yes
    integer command_status=$?
    builtin kill -0 "$(<"$HOME/transfer.pid")" 2>/dev/null \
      && print -r -- "transfer still running"
    return $command_status
  '
  assert_interrupted_project
  [ -s "$HOME/transfer.pid" ]
  [[ "$output" != *"transfer still running"* ]]
}

# Each listed program runs normally unless its command line matches
# STOPPED_CALL, which then exits as a TERM-stopped child does.
mock_stoppable() {
  local tool real
  for tool in "$@"; do
    real=$(PATH=/usr/bin:/bin command -v "$tool")
    printf '#!/usr/bin/env bash\n[[ "%s $*" != ${STOPPED_CALL:-none} ]] || exit 143\nexec %q "$@"\n' \
      "$tool" "$real" > "$TEST_MOCK_BIN/$tool"
    chmod +x "$TEST_MOCK_BIN/$tool"
  done
}

@test "dev update interrupts: publication keeps the status of a stopped step and publishes nothing" {
  mock_stoppable mktemp cp cat mv
  mkdir -m 700 "$HOME/private"
  printf 'planned\n' > "$HOME/private/plan"

  run run_zsh '
    cd "$DEV_PROJECT" || return 90
    _dev_update_file_fingerprint "$PWD/pyproject.toml" || return 91
    local target_print="$REPLY"
    _dev_update_file_fingerprint "$HOME/private/plan" || return 92
    local source_print="$REPLY"
    local -i interrupted=0 calls=0 stopped_check=0
    functions[_dev_real_fingerprint]="${functions[_dev_update_file_fingerprint]}"
    _dev_update_file_fingerprint() {
      (( ++calls == stopped_check )) && return 143
      _dev_real_fingerprint "$@"
    }
    publish() {
      calls=0 interrupted=0
      _dev_update_publish_snapshot "$HOME/private/plan" "$PWD/pyproject.toml" \
        "$target_print" "$source_print"
      print -r -- "$1=$?"
    }
    for stopped_check in 1 2 3 4 5; do publish "check$stopped_check"; done
    stopped_check=0
    export STOPPED_CALL="mktemp *zdx-publish*"
    publish temporary
    STOPPED_CALL="cp -p *"
    publish metadata
    STOPPED_CALL="cat *"
    publish contents
    STOPPED_CALL="mv -f *"
    publish rename
    STOPPED_CALL=none
    calls=0 interrupted=130
    _dev_update_publish_snapshot "$HOME/private/plan" "$PWD/pyproject.toml" \
      "$target_print" "$source_print" target forward
    print -r -- "forward=$?"
    local -a leftovers=(pyproject.toml.zdx-publish.*(N))
    print -r -- "leftovers=${#leftovers}"
  '

  [ "$status" -eq 0 ]
  local step
  for step in check1 check2 check3 check4 check5 temporary metadata contents rename; do
    [[ "$output" == *"$step=143"* ]]
  done
  [[ "$output" == *"forward=130"* ]]
  [[ "$output" == *"leftovers=0"* ]]
  cmp "$HOME/original" "$DEV_PROJECT/pyproject.toml"
}

@test "dev update interrupts: workspace and backup steps keep the status of a stopped program" {
  mock_stoppable mkdir chmod date mktemp cp cmp ln

  run run_zsh '
    cd "$DEV_PROJECT" || return 90
    local -i interrupted=0
    export STOPPED_CALL="mktemp -d *zdx-dev-update*"
    _dev_update_workspace_create
    print -r -- "workspace=$?/$interrupted"
    STOPPED_CALL="chmod -- 700 *zdx-dev-update*" interrupted=0
    _dev_update_workspace_create
    print -r -- "private-workspace=$?/$interrupted"
    STOPPED_CALL=none
    _dev_update_file_fingerprint "$PWD/pyproject.toml" || return 91
    local original="$REPLY" name call
    for name call in \
      directory "mkdir *dev-suite-backups" \
      private-directory "chmod -- 700 *dev-suite-backups" \
      timestamp "date +*" \
      temporary "mktemp *dev-suite-backups/*" \
      private-copy "chmod -- 600 *dev-suite-backups/*" \
      copy "cp -- *" \
      compare "cmp *" \
      publication "ln -- *"; do
      command rm -rf -- .dev-suite-backups
      STOPPED_CALL="$call" interrupted=0
      _dev_update_prepare_pyproject_backup "$original"
      print -r -- "$name=$?/$interrupted"
    done
    STOPPED_CALL=none interrupted=0
    functions[_dev_real_fingerprint]="${functions[_dev_update_file_fingerprint]}"
    _dev_update_file_fingerprint() {
      [[ "$1" == */.dev-suite-backups/* ]] && return 143
      _dev_real_fingerprint "$@"
    }
    _dev_update_prepare_pyproject_backup "$original"
    print -r -- "verification=$?/$interrupted"
  '

  [ "$status" -eq 0 ]
  local step
  for step in workspace private-workspace directory private-directory timestamp \
    temporary private-copy copy compare publication verification; do
    [[ "$output" == *$'\n'"$step=143/143"* || "$output" == "$step=143/143"* ]]
  done
}

@test "dev update interrupts: a stopped report publication is not retried under another name" {
  mock_stoppable ln

  run run_zsh '
    cd "$DEV_PROJECT" || return 90
    _DEV_REPORT_ACTIVE=1 _DEV_REPORT_LINES=("line")
    export STOPPED_CALL="ln -- *.report.*"
    _dev_report_save report.md
  '

  [ "$status" -eq 143 ]
  [[ "$output" != *"unique report filename"* ]]
}

@test "dev update interrupts: report commands keep the status of a stopped report" {
  mock_stoppable ln date mktemp chmod
  printf '[project]\nname = "demo"\n' > "$DEV_PROJECT/pyproject.toml"

  local route
  for route in 'dev-check-health:ln -- *.report.*' \
    'dev-check-outdated:ln -- *.report.*' 'dev-check-outdated:date +*' \
    'dev-check-outdated:mktemp *.report.*' 'dev-check-outdated:chmod -- 600 *.report.*'; do
    export GATE="${route%%:*}" STOPPED="${route#*:}"
    run run_zsh '
      cd "$DEV_PROJECT" || return 90
      _dev_require_venv() { return 0; }
      _dev_pypi_check_connectivity() { return 0; }
      export STOPPED_CALL="$STOPPED"
      $GATE --report
    '
    [ "$status" -eq 143 ] || { printf '%s\n' "$route" "$output"; false; }
  done
}
