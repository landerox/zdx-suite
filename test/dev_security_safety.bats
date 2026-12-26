#!/usr/bin/env bats

setup() {
  load test_helper
  export DEV_PROJECT="$HOME/project"
  mkdir -p "$DEV_PROJECT"

  export AUDIT_LOG="$TEST_TEMP_DIR/audit.log"
  export AUDIT_STDOUT="$TEST_TEMP_DIR/audit.stdout"
  export AUDIT_STDERR="$TEST_TEMP_DIR/audit.stderr"
  : > "$AUDIT_LOG"
}

teardown() {
  cleanup_sandbox
}

write_project_audit_backend() {
  mkdir -p "$DEV_PROJECT/.venv/bin"
  cat > "$DEV_PROJECT/.venv/bin/python" <<'EOF'
#!/usr/bin/env bash
set -u

if [[ "${1:-}" == "-I" && "${2:-}" == "-c" ]]; then
  printf 'probe:pip_audit\n' >> "$AUDIT_LOG"
  exit "${AUDIT_PROBE_STATUS:-0}"
fi

{
  printf 'run'
  printf ' <%s>' "$@"
  printf '\n'
} >> "$AUDIT_LOG"
printf 'audit-backend-report\n'
exit "${AUDIT_EXIT_STATUS:-0}"
EOF
  chmod +x "$DEV_PROJECT/.venv/bin/python"

  cat > "$TEST_MOCK_BIN/pip-audit" <<'EOF'
#!/usr/bin/env bash
printf 'global-pip-audit-must-not-run\n' >> "$AUDIT_LOG"
exit 97
EOF
  chmod +x "$TEST_MOCK_BIN/pip-audit"

  cat > "$TEST_MOCK_BIN/uv" <<'EOF'
#!/usr/bin/env bash
printf 'uv-audit-must-not-run\n' >> "$AUDIT_LOG"
exit 97
EOF
  chmod +x "$TEST_MOCK_BIN/uv"
}

# A second, equally usable environment at <directory>. Every invocation of
# its interpreter is recorded, so a test can prove that it never ran.
write_replacement_audit_environment() {
  local environment="$1"
  export AUDIT_REPLACEMENT_LOG="$TEST_TEMP_DIR/audit-replacement.log"
  : > "$AUDIT_REPLACEMENT_LOG"
  mkdir -p "$environment/bin"
  cat > "$environment/bin/python" <<'EOF'
#!/usr/bin/env bash
{
  printf 'replacement'
  printf ' <%s>' "$@"
  printf '\n'
} >> "$AUDIT_REPLACEMENT_LOG"
exit 0
EOF
  chmod +x "$environment/bin/python"
}

write_bandit_backend() {
  export BANDIT_LOG="$TEST_TEMP_DIR/bandit.log"
  export BANDIT_STDOUT="$TEST_TEMP_DIR/bandit.stdout"
  export BANDIT_STDERR="$TEST_TEMP_DIR/bandit.stderr"

  cat > "$TEST_MOCK_BIN/bandit" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$@" > "$BANDIT_LOG"
printf 'bandit-backend-report\n'
exit "${BANDIT_EXIT_STATUS:-0}"
EOF
  chmod +x "$TEST_MOCK_BIN/bandit"
}

@test "dev security: audit uses only the isolated project backend and keeps UI on stderr" {
  write_project_audit_backend

  run run_zsh '
    cd "$DEV_PROJECT"
    dev-run-audit >"$AUDIT_STDOUT" 2>"$AUDIT_STDERR"
  '

  [ "$status" -eq 0 ]
  [ "$(cat "$AUDIT_STDOUT")" = "audit-backend-report" ]
  grep -q "Running Dependency Security Audit" "$AUDIT_STDERR"
  grep -q "No known vulnerabilities found" "$AUDIT_STDERR"
  grep -q '^run <-I> <-m> <pip_audit>$' "$AUDIT_LOG"
  ! grep -q 'global-pip-audit-must-not-run' "$AUDIT_LOG" || false
  ! grep -q 'uv-audit-must-not-run' "$AUDIT_LOG" || false
}

@test "dev security: an interrupted prefix probe or audit does not diagnose vulnerabilities" {
  write_project_audit_backend
  local interruption
  for interruption in 130 143; do
    export AUDIT_PROBE_STATUS="$interruption"
    run run_zsh 'cd "$DEV_PROJECT" && dev-run-audit --fix --yes'
    [ "$status" -eq "$interruption" ]
    [[ "$output" != *"found vulnerabilities"* ]]
    ! grep -q '^run' "$AUDIT_LOG" || false

    export AUDIT_PROBE_STATUS=0 AUDIT_EXIT_STATUS="$interruption"
    run run_zsh 'cd "$DEV_PROJECT" && dev-run-audit'
    [ "$status" -eq "$interruption" ]
    [[ "$output" != *"found vulnerabilities"* && "$output" != *"attempt automatic remediation"* ]]
    grep -q '^run <-I> <-m> <pip_audit>$' "$AUDIT_LOG"
    : > "$AUDIT_LOG"
  done
}

@test "dev security: a run that failed is not reported as findings" {
  write_project_audit_backend
  write_bandit_backend
  : > "$DEV_PROJECT/app.py"

  # pip-audit returns 1 for findings and also when it cannot finish.
  export AUDIT_EXIT_STATUS=1 BANDIT_EXIT_STATUS=1
  run run_zsh 'cd "$DEV_PROJECT" && dev-run-audit'
  [ "$status" -eq 1 ]
  [[ "$output" == *"pip-audit found vulnerabilities or could not finish (exit status: 1)."* ]]
  [[ "$output" == *"If its report lists vulnerable packages, run 'dev-run-audit --fix'"* ]]
  run run_zsh 'cd "$DEV_PROJECT" && dev-run-bandit'
  [ "$status" -eq 1 ]
  [[ "$output" == *"Bandit found issues (exit status: 1)."* ]]

  export AUDIT_EXIT_STATUS=2 BANDIT_EXIT_STATUS=2
  run run_zsh 'cd "$DEV_PROJECT" && dev-run-audit'
  [ "$status" -eq 2 ]
  [[ "$output" == *"pip-audit failed (exit status: 2)."* ]]
  [[ "$output" != *"found vulnerabilities"* && "$output" != *"--fix"* ]]
  run run_zsh 'cd "$DEV_PROJECT" && dev-run-bandit'
  [ "$status" -eq 2 ]
  [[ "$output" == *"Bandit failed (exit status: 2)."* ]]
  [[ "$output" != *"found issues"* ]]
}

@test "dev security: declining audit remediation starts no mutating backend" {
  write_project_audit_backend

  run run_zsh '
    cd "$DEV_PROJECT"
    _dev_confirm() {
      print -u2 -r -- "DECLINED"
      return 1
    }
    dev-run-audit --fix
  '

  [ "$status" -eq 0 ]
  [[ "$output" == *"Cancelled. The project virtual environment was left unchanged."* ]]
  grep -q '^probe:pip_audit$' "$AUDIT_LOG"
  ! grep -q '^run' "$AUDIT_LOG" || false
}

@test "dev security: non-interactive audit remediation fails closed without --yes" {
  write_project_audit_backend

  run run_zsh 'cd "$DEV_PROJECT" && dev-run-audit --fix'

  [ "$status" -eq 1 ]
  [[ "$output" == *"Non-interactive audit remediation requires --yes."* ]]
  ! grep -q '^run' "$AUDIT_LOG" || false
}

@test "dev security: authorized audit remediation forwards --fix and restores confirmation state" {
  write_project_audit_backend

  run run_zsh '
    cd "$DEV_PROJECT"
    dev-run-audit --yes --fix || return 1
    (( _DEV_AUTO_YES == 0 ))
  '

  [ "$status" -eq 0 ]
  grep -q '^run <-I> <-m> <pip_audit> <--fix>$' "$AUDIT_LOG"
  # Status 0 can also mean that pip-audit fixed everything it found.
  [[ "$output" == *"No known vulnerabilities remain."* ]]
}

@test "dev security: --yes without --fix is invalid and performs no probe" {
  write_project_audit_backend

  run run_zsh 'cd "$DEV_PROJECT" && dev-run-audit --yes'

  [ "$status" -eq 2 ]
  [[ "$output" == *"--yes is valid only together with --fix"* ]]
  [ ! -s "$AUDIT_LOG" ]
}

@test "dev security: audit remediation refuses a virtual environment recreated during confirmation" {
  write_project_audit_backend
  write_replacement_audit_environment "$DEV_PROJECT/recreated"

  run run_zsh '
    cd "$DEV_PROJECT"
    _dev_confirm() {
      command mv -- .venv reviewed-venv || return 2
      command mv -- recreated .venv || return 2
      return 0
    }
    dev-run-audit --fix
  '

  [ "$status" -eq 1 ]
  [[ "$output" == *"changed after authorization"* ]]
  ! grep -q '^run' "$AUDIT_LOG" || false
  # The replacement is refused by its identity, before anything in it runs.
  [ ! -s "$AUDIT_REPLACEMENT_LOG" ]
}

@test "dev security: audit remediation refuses a virtual environment swapped for a link" {
  write_project_audit_backend
  write_replacement_audit_environment "$HOME/other-environment"

  run run_zsh '
    cd "$DEV_PROJECT"
    _dev_confirm() {
      command mv -- .venv reviewed-venv || return 2
      command ln -s -- "$HOME/other-environment" .venv || return 2
      return 0
    }
    dev-run-audit --fix
  '

  [ "$status" -eq 1 ]
  [[ "$output" == *"changed after authorization"* ]]
  ! grep -q '^run' "$AUDIT_LOG" || false
  [ ! -s "$AUDIT_REPLACEMENT_LOG" ]
}

@test "dev security: audit remediation refuses a project interpreter replaced during confirmation" {
  write_project_audit_backend
  write_replacement_audit_environment "$DEV_PROJECT/staged"

  run run_zsh '
    cd "$DEV_PROJECT"
    _dev_confirm() {
      command mv -- staged/bin/python .venv/bin/python || return 2
      return 0
    }
    dev-run-audit --fix
  '

  [ "$status" -eq 1 ]
  [[ "$output" == *"changed after authorization"* ]]
  ! grep -q '^run' "$AUDIT_LOG" || false
  [ ! -s "$AUDIT_REPLACEMENT_LOG" ]
}

@test "dev security: audit remediation refuses a project directory replaced during confirmation" {
  write_project_audit_backend
  write_replacement_audit_environment "$HOME/other-project/.venv"

  run run_zsh '
    cd "$DEV_PROJECT"
    _dev_confirm() {
      command mv -- "$DEV_PROJECT" "$HOME/reviewed-project" || return 2
      command mv -- "$HOME/other-project" "$DEV_PROJECT" || return 2
      return 0
    }
    dev-run-audit --fix
  '

  [ "$status" -eq 1 ]
  [[ "$output" == *"changed after authorization"* ]]
  ! grep -q '^run' "$AUDIT_LOG" || false
  [ ! -s "$AUDIT_REPLACEMENT_LOG" ]
}

@test "dev security: audit remediation runs once, right after the environment qualifies again" {
  write_project_audit_backend

  run run_zsh '
    cd "$DEV_PROJECT"
    _dev_confirm() {
      print -r -- "confirmed" >> "$AUDIT_LOG"
      return 0
    }
    dev-run-audit --fix
  '

  [ "$status" -eq 0 ]
  [ "$(grep -c '^run' "$AUDIT_LOG")" -eq 1 ]
  [ "$(tail -n 1 "$AUDIT_LOG")" = 'run <-I> <-m> <pip_audit> <--fix>' ]
  # The environment is proven again between the answer and the remediation.
  [ "$(sed -n '/^confirmed$/,$p' "$AUDIT_LOG" | grep -c '^probe:pip_audit$')" -ge 1 ]
}

@test "dev security: audit remediation refuses an environment that stopped qualifying during confirmation" {
  write_project_audit_backend
  export AUDIT_UNQUALIFIED="$TEST_TEMP_DIR/audit-unqualified"
  # The same interpreter file answers its probes differently once the marker
  # exists, as an environment does after its packages are removed.
  cat > "$DEV_PROJECT/.venv/bin/python" <<'EOF'
#!/usr/bin/env bash
if [[ "${1:-}" == "-I" && "${2:-}" == "-c" ]]; then
  printf 'probe:pip_audit\n' >> "$AUDIT_LOG"
  [[ ! -e "$AUDIT_UNQUALIFIED" ]] || exit 1
  exit 0
fi
printf 'run <%s>\n' "$*" >> "$AUDIT_LOG"
EOF
  chmod +x "$DEV_PROJECT/.venv/bin/python"

  run run_zsh '
    cd "$DEV_PROJECT"
    _dev_confirm() {
      : > "$AUDIT_UNQUALIFIED" || return 2
      return 0
    }
    dev-run-audit --fix
  '

  [ "$status" -eq 1 ]
  [[ "$output" == *"changed after authorization"* ]]
  ! grep -q '^run' "$AUDIT_LOG" || false
}

@test "dev security: Bandit scans only bounded project files with exact arguments" {
  write_bandit_backend
  mkdir -p \
    "$DEV_PROJECT/src" \
    "$DEV_PROJECT/.venv" \
    "$DEV_PROJECT/.git" \
    "$DEV_PROJECT/node_modules" \
    "$DEV_PROJECT/vendor" \
    "$DEV_PROJECT/vendored" \
    "$DEV_PROJECT/build" \
    "$DEV_PROJECT/dist" \
    "$DEV_PROJECT/third-party/.git"

  : > "$DEV_PROJECT/src/app.py"
  : > "$DEV_PROJECT/src/name with space.py"
  : > "$DEV_PROJECT/.venv/excluded.py"
  : > "$DEV_PROJECT/.git/excluded.py"
  : > "$DEV_PROJECT/node_modules/excluded.py"
  : > "$DEV_PROJECT/vendor/excluded.py"
  : > "$DEV_PROJECT/vendored/excluded.py"
  : > "$DEV_PROJECT/build/excluded.py"
  : > "$DEV_PROJECT/dist/excluded.py"
  : > "$DEV_PROJECT/third-party/excluded.py"

  run run_zsh '
    cd "$DEV_PROJECT"
    DEV_SCAN_DEPTH=4
    dev-run-bandit --high-only >"$BANDIT_STDOUT" 2>"$BANDIT_STDERR"
  '

  [ "$status" -eq 0 ]
  [ "$(cat "$BANDIT_STDOUT")" = "bandit-backend-report" ]
  grep -q "Scanning 2 Python files" "$BANDIT_STDERR"
  grep -Fxq -- '-lll' "$BANDIT_LOG"
  grep -Fxq -- '-iii' "$BANDIT_LOG"
  grep -Fxq -- '--format' "$BANDIT_LOG"
  grep -Fxq -- 'txt' "$BANDIT_LOG"
  grep -Fxq -- '--' "$BANDIT_LOG"
  grep -Fxq -- './src/app.py' "$BANDIT_LOG"
  grep -Fxq -- './src/name with space.py' "$BANDIT_LOG"
  ! grep -q 'excluded.py' "$BANDIT_LOG" || false
}

@test "dev security: Bandit refuses an oversized file inventory before execution" {
  write_bandit_backend
  mkdir -p "$DEV_PROJECT/src"

  local index=1
  while (( index <= 513 )); do
    : > "$DEV_PROJECT/src/file-${index}.py"
    index=$((index + 1))
  done

  run run_zsh 'cd "$DEV_PROJECT" && dev-run-bandit'

  [ "$status" -eq 1 ]
  [[ "$output" == *"safe limit of 512 entries"* ]]
  [ ! -e "$BANDIT_LOG" ]
}

@test "dev security: Bandit batches the bounded inventory" {
  mkdir -p "$DEV_PROJECT/src"
  local index=1
  while (( index <= 65 )); do
    : > "$DEV_PROJECT/src/file-${index}.py"
    index=$((index + 1))
  done
  export BANDIT_BATCH_LOG="$TEST_TEMP_DIR/bandit-batches.log"
  : > "$BANDIT_BATCH_LOG"

  cat > "$TEST_MOCK_BIN/bandit" <<'EOF'
#!/usr/bin/env bash
printf 'call\n' >> "$BANDIT_BATCH_LOG"
EOF
  chmod +x "$TEST_MOCK_BIN/bandit"

  run run_zsh 'cd "$DEV_PROJECT" && dev-run-bandit'

  [ "$status" -eq 0 ]
  [ "$(grep -c '^call$' "$BANDIT_BATCH_LOG")" -eq 2 ]
}

@test "dev security: Bandit propagates discovery failures before execution" {
  write_bandit_backend

  cat > "$TEST_MOCK_BIN/find" <<'EOF'
#!/usr/bin/env bash
exit 73
EOF
  chmod +x "$TEST_MOCK_BIN/find"

  run run_zsh 'cd "$DEV_PROJECT" && dev-run-bandit'

  [ "$status" -eq 1 ]
  [[ "$output" == *"Could not discover nested repository boundaries"* ]]
  [ ! -e "$BANDIT_LOG" ]
}

@test "dev security: Bandit rejects unknown arguments before discovery" {
  write_bandit_backend

  cat > "$TEST_MOCK_BIN/find" <<'EOF'
#!/usr/bin/env bash
printf 'find-must-not-run\n' >&2
exit 97
EOF
  chmod +x "$TEST_MOCK_BIN/find"

  run run_zsh 'cd "$DEV_PROJECT" && dev-run-bandit --recursive'

  [ "$status" -eq 2 ]
  [[ "$output" == *"Unknown option: --recursive"* ]]
  [[ "$output" != *"find-must-not-run"* ]]
  [ ! -e "$BANDIT_LOG" ]
}

@test "dev security: Bandit inventories an ordinary src layout at the default depth" {
  write_bandit_backend
  mkdir -p "$DEV_PROJECT/src/mypkg/api/v1" \
    "$DEV_PROJECT/venv/lib/python3.12/site-packages/dep" \
    "$DEV_PROJECT/.tox/py312/lib"
  : > "$DEV_PROJECT/src/mypkg/__init__.py"
  : > "$DEV_PROJECT/src/mypkg/api/views.py"
  : > "$DEV_PROJECT/src/mypkg/api/v1/deep.py"
  : > "$DEV_PROJECT/venv/lib/python3.12/site-packages/dep/excluded.py"
  : > "$DEV_PROJECT/.tox/py312/lib/excluded.py"

  run run_zsh '
    cd "$DEV_PROJECT"
    [[ "$DEV_SCAN_DEPTH" == 3 ]] || exit 91
    dev-run-bandit >"$BANDIT_STDOUT" 2>"$BANDIT_STDERR"
  '

  [ "$status" -eq 0 ]
  grep -q "Scanning 3 Python files" "$BANDIT_STDERR"
  grep -Fxq -- './src/mypkg/api/views.py' "$BANDIT_LOG"
  grep -Fxq -- './src/mypkg/api/v1/deep.py' "$BANDIT_LOG"
  ! grep -q 'excluded.py' "$BANDIT_LOG" || false
}
