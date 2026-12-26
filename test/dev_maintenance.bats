#!/usr/bin/env bats

setup() {
  load test_helper
  export DEV_PROJECT="$HOME/project"
  mkdir -p "$DEV_PROJECT"
}

teardown() {
  cleanup_sandbox
}

dev_scope_distinct_backup_stems() {
  export DEV_SCOPE_FIRST="$1" DEV_SCOPE_SECOND="$2"
  mkdir -p "$DEV_PROJECT/$(dirname "$1")" "$DEV_PROJECT/$(dirname "$2")"
  printf 'first original\n' > "$DEV_PROJECT/$1"
  printf 'second original\n' > "$DEV_PROJECT/$2"
  run run_zsh '
    cd "$DEV_PROJECT" || return 81
    DEV_BACKUP_RETENTION=1
    _dev_backup_project_file "$DEV_SCOPE_FIRST" || return 82
    first_backup="$_DEV_LAST_BACKUP_FILE"
    _dev_backup_project_file "$DEV_SCOPE_SECOND" || return 83
    [[ -f "$first_backup" ]] || return 84
    [[ "$first_backup" != "$_DEV_LAST_BACKUP_FILE" ]] || return 85
    [[ "$(<"$first_backup")" == "first original" ]] || return 86
    [[ "$(<"$_DEV_LAST_BACKUP_FILE")" == "second original" ]] || return 87
  '
  [ "$status" -eq 0 ]
}

@test "dev cleanup scope: slash and percent backup names have separate retention" {
  dev_scope_distinct_backup_stems a/b.yml a%b.yml
}

@test "dev cleanup scope: leading dot backup names have separate retention" {
  dev_scope_distinct_backup_stems .action.yml action.yml
}

@test "dev cleanup scope: hidden and ordinary workflow names have separate retention" {
  dev_scope_distinct_backup_stems .github/workflows/ci.yml github/workflows/ci.yml
}

dev_scope_legacy_backup() {
  export DEV_SCOPE_SOURCE="$1" DEV_SCOPE_LEGACY="$2"
  mkdir -p "$DEV_PROJECT/$(dirname "$1")" "$DEV_PROJECT/.dev-suite-backups"
  chmod -- 700 "$DEV_PROJECT/.dev-suite-backups"
  printf 'current source\n' > "$DEV_PROJECT/$1"
  printf 'legacy original of uncertain owner\n' \
    > "$DEV_PROJECT/.dev-suite-backups/$2.20260101_000000.bak"
  chmod -- 600 "$DEV_PROJECT/.dev-suite-backups/$2.20260101_000000.bak"
  run run_zsh '
    cd "$DEV_PROJECT" || return 81
    DEV_BACKUP_RETENTION=1
    _dev_backup_project_file "$DEV_SCOPE_SOURCE"
  '
  [ "$status" -eq 0 ]
  [ "$(cat "$DEV_PROJECT/.dev-suite-backups/$2.20260101_000000.bak")" = \
    'legacy original of uncertain owner' ]
}

@test "dev cleanup scope: new escaped paths cannot prune ambiguous legacy names" {
  dev_scope_legacy_backup foo/bar.yml foo%2Fbar.yml
}

@test "dev cleanup scope: pyproject publication keeps ambiguous legacy copies" {
  dev_scope_legacy_backup pyproject.toml pyproject.toml
}

# --- Cleanup planning and boundaries ----------------------------------------

@test "dev cleanup: --dry-run prints the plan and removes nothing" {
  mkdir -p "$DEV_PROJECT/pkg/__pycache__" "$DEV_PROJECT/.pytest_cache"
  : > "$DEV_PROJECT/pkg/__pycache__/module.pyc"
  : > "$DEV_PROJECT/pkg/stale.pyc"

  run run_zsh 'cd "$DEV_PROJECT" && dev-clean-py --dry-run'

  [ "$status" -eq 0 ]
  [[ "$output" == *"Removal plan"* ]]
  [[ "$output" == *"Dry run: 4 targets planned; nothing was removed."* ]]
  [ -d "$DEV_PROJECT/pkg/__pycache__" ]
  [ -d "$DEV_PROJECT/.pytest_cache" ]
  [ -f "$DEV_PROJECT/pkg/stale.pyc" ]
}

@test "dev cleanup: a declined confirmation removes nothing and returns zero" {
  mkdir -p "$DEV_PROJECT/pkg/__pycache__"

  run run_zsh '
    cd "$DEV_PROJECT"
    _dev_confirm() { return 1; }
    dev-clean-py
  '

  [ "$status" -eq 0 ]
  [[ "$output" == *"Cancelled"* ]]
  [ -d "$DEV_PROJECT/pkg/__pycache__" ]
}

@test "dev cleanup: --yes bypasses only the prompt and removes the plan" {
  mkdir -p "$DEV_PROJECT/pkg/__pycache__" "$DEV_PROJECT/.ruff_cache"
  : > "$DEV_PROJECT/pkg/stale.pyc"
  : > "$DEV_PROJECT/pkg/keep.py"

  run run_zsh 'cd "$DEV_PROJECT" && dev-clean-py --yes'

  [ "$status" -eq 0 ]
  [ ! -d "$DEV_PROJECT/pkg/__pycache__" ]
  [ ! -d "$DEV_PROJECT/.ruff_cache" ]
  [ ! -f "$DEV_PROJECT/pkg/stale.pyc" ]
  [ -f "$DEV_PROJECT/pkg/keep.py" ]
}

@test "dev cleanup: non-interactive invocation without --yes fails closed" {
  mkdir -p "$DEV_PROJECT/pkg/__pycache__"

  # run_zsh redirects stdin from /dev/null, so no terminal is attached.
  run run_zsh 'cd "$DEV_PROJECT" && dev-clean-py'

  [ "$status" -eq 1 ]
  [[ "$output" == *"Non-interactive cleanup requires --yes."* ]]
  [ -d "$DEV_PROJECT/pkg/__pycache__" ]
}

@test "dev cleanup: build and dist are removed only at the project root" {
  mkdir -p "$DEV_PROJECT/build" "$DEV_PROJECT/dist"
  mkdir -p "$DEV_PROJECT/vendor/thing/build"
  : > "$DEV_PROJECT/vendor/thing/build/keep.txt"

  run run_zsh 'cd "$DEV_PROJECT" && dev-clean-py --yes'

  [ "$status" -eq 0 ]
  [ ! -d "$DEV_PROJECT/build" ]
  [ ! -d "$DEV_PROJECT/dist" ]
  [ -f "$DEV_PROJECT/vendor/thing/build/keep.txt" ]
}

@test "dev cleanup: dbt output and notebook checkpoints are removed, other logs stay" {
  : > "$DEV_PROJECT/dbt_project.yml"
  mkdir -p "$DEV_PROJECT/target/compiled" "$DEV_PROJECT/dbt_packages/dbt_utils" \
    "$DEV_PROJECT/logs/archive" "$DEV_PROJECT/models/target" \
    "$DEV_PROJECT/notebooks/.ipynb_checkpoints" "$DEV_PROJECT/.hypothesis/examples"
  : > "$DEV_PROJECT/target/manifest.json"
  : > "$DEV_PROJECT/dbt_packages/dbt_utils/macro.sql"
  : > "$DEV_PROJECT/logs/dbt.log"
  : > "$DEV_PROJECT/logs/dbt.log.1"
  : > "$DEV_PROJECT/logs/airflow.log"
  : > "$DEV_PROJECT/logs/archive/dbt.log"
  : > "$DEV_PROJECT/models/target/keep.sql"
  : > "$DEV_PROJECT/notebooks/.ipynb_checkpoints/analysis-checkpoint.ipynb"
  : > "$DEV_PROJECT/.hypothesis/examples/keep"

  run run_zsh 'cd "$DEV_PROJECT" && dev-clean-py --dry-run'

  [ "$status" -eq 0 ]
  [[ "$output" == *"dbt build artifacts and logs: 4 targets"* ]]
  printf '%s\n' "$output" | grep -Eq '^  [0-9]+ +directory +~/project/notebooks/[.]ipynb_checkpoints$'
  printf '%s\n' "$output" | grep -Eq '^  [0-9]+ +file +~/project/logs/dbt[.]log[.]1$'
  [[ "$output" != *"airflow.log"* && "$output" != *"archive"* ]]
  [[ "$output" != *"models/target"* && "$output" != *".hypothesis"* ]]

  run run_zsh 'cd "$DEV_PROJECT" && dev-clean-py --yes'

  [ "$status" -eq 0 ]
  [ ! -e "$DEV_PROJECT/target" ]
  [ ! -e "$DEV_PROJECT/dbt_packages" ]
  [ ! -e "$DEV_PROJECT/logs/dbt.log" ]
  [ ! -e "$DEV_PROJECT/logs/dbt.log.1" ]
  [ ! -e "$DEV_PROJECT/notebooks/.ipynb_checkpoints" ]
  [ -f "$DEV_PROJECT/logs/airflow.log" ]
  [ -f "$DEV_PROJECT/logs/archive/dbt.log" ]
  [ -f "$DEV_PROJECT/models/target/keep.sql" ]
  [ -f "$DEV_PROJECT/.hypothesis/examples/keep" ]
  [ -f "$DEV_PROJECT/dbt_project.yml" ]
}

@test "dev cleanup: --keep-build keeps the dbt target and dev-clean-all plans dbt output" {
  : > "$DEV_PROJECT/dbt_project.yml"
  mkdir -p "$DEV_PROJECT/target" "$DEV_PROJECT/dbt_packages"
  : > "$DEV_PROJECT/target/manifest.json"

  run run_zsh 'cd "$DEV_PROJECT" && dev-clean-all --dry-run'

  [ "$status" -eq 0 ]
  [[ "$output" == *"dbt build artifacts and logs: 2 targets"* ]]
  printf '%s\n' "$output" | grep -Eq '^  [0-9]+ +directory +~/project/target$'
  printf '%s\n' "$output" | grep -Eq '^  [0-9]+ +directory +~/project/dbt_packages$'

  run run_zsh 'cd "$DEV_PROJECT" && dev-clean-py --keep-build --yes'

  [ "$status" -eq 0 ]
  [[ "$output" == *"Preserving root build/, dist/, and dbt target/ (--keep-build)."* ]]
  [ -f "$DEV_PROJECT/target/manifest.json" ]
  [ ! -e "$DEV_PROJECT/dbt_packages" ]

  run run_zsh 'cd "$DEV_PROJECT" && dev-clean-py --help'

  [ "$status" -eq 0 ]
  [[ "$output" == *"--keep-build Preserve root build/, dist/, and dbt target/."* ]]
}

@test "dev cleanup: --keep-build preserves the root build artifacts" {
  mkdir -p \
    "$DEV_PROJECT/build" \
    "$DEV_PROJECT/dist" \
    "$DEV_PROJECT/target" \
    "$DEV_PROJECT/pkg/__pycache__"

  run run_zsh 'cd "$DEV_PROJECT" && dev-clean-all --keep-build --yes'

  [ "$status" -eq 0 ]
  [ -d "$DEV_PROJECT/build" ]
  [ -d "$DEV_PROJECT/dist" ]
  [ -d "$DEV_PROJECT/target" ]
  [ ! -d "$DEV_PROJECT/pkg/__pycache__" ]
}

@test "dev cleanup: generated coverage and root Cargo artifacts are removed" {
  mkdir -p "$DEV_PROJECT/htmlcov" "$DEV_PROJECT/target"
  printf '%s\n' "coverage" > "$DEV_PROJECT/.coverage"
  printf '%s\n' "parallel coverage" > "$DEV_PROJECT/.coverage.worker"
  printf '%s\n' "report" > "$DEV_PROJECT/htmlcov/index.html"
  printf '%s\n' "binary" > "$DEV_PROJECT/target/debug-output"
  : > "$DEV_PROJECT/Cargo.toml"

  run run_zsh 'cd "$DEV_PROJECT" && dev-clean-all --yes'

  [ "$status" -eq 0 ]
  [ ! -f "$DEV_PROJECT/.coverage" ]
  [ ! -f "$DEV_PROJECT/.coverage.worker" ]
  [ ! -d "$DEV_PROJECT/htmlcov" ]
  [ ! -d "$DEV_PROJECT/target" ]
}

@test "dev cleanup: the .git directory is never traversed" {
  mkdir -p "$DEV_PROJECT/.git/objects/__pycache__"
  : > "$DEV_PROJECT/.git/stale.pyc"

  run run_zsh 'cd "$DEV_PROJECT" && dev-clean-all --yes'

  [ "$status" -eq 0 ]
  [ -d "$DEV_PROJECT/.git/objects/__pycache__" ]
  [ -f "$DEV_PROJECT/.git/stale.pyc" ]
}

@test "dev cleanup: filenames with spaces and newlines survive as data" {
  mkdir -p "$DEV_PROJECT/pkg"
  printf 'x' > "$DEV_PROJECT/pkg/a file.pyc"
  printf 'x' > "$DEV_PROJECT/pkg/keep me.py"

  run run_zsh 'cd "$DEV_PROJECT" && dev-clean-py --yes'

  [ "$status" -eq 0 ]
  [ ! -f "$DEV_PROJECT/pkg/a file.pyc" ]
  [ -f "$DEV_PROJECT/pkg/keep me.py" ]
}

@test "dev cleanup: the home directory is refused as a cleanup root" {
  run run_zsh 'cd "$HOME" && dev-clean-py --yes'

  [ "$status" -eq 1 ]
  [[ "$output" == *"home directory"* ]]
}

@test "dev cleanup: the filesystem root is refused" {
  run run_zsh 'cd / && dev-clean-terraform --yes'

  [ "$status" -eq 1 ]
  [[ "$output" == *"filesystem root"* ]]
}

@test "dev cleanup: the combined plan removes OS junk and keeps Terraform lock metadata" {
  : > "$DEV_PROJECT/.DS_Store"
  : > "$DEV_PROJECT/notes.txt:Zone.Identifier"
  : > "$DEV_PROJECT/Thumbs.db"
  : > "$DEV_PROJECT/main.tf"
  : > "$DEV_PROJECT/.terraform.lock.hcl"
  : > "$DEV_PROJECT/plan.tfplan"
  mkdir -p "$DEV_PROJECT/.terraform/providers"

  run run_zsh 'cd "$DEV_PROJECT" && dev-clean-all --yes'

  [ "$status" -eq 0 ]
  [ ! -e "$DEV_PROJECT/.DS_Store" ]
  [ ! -e "$DEV_PROJECT/notes.txt:Zone.Identifier" ]
  [ ! -e "$DEV_PROJECT/Thumbs.db" ]
  [ ! -f "$DEV_PROJECT/plan.tfplan" ]
  [ ! -d "$DEV_PROJECT/.terraform" ]
  [ -f "$DEV_PROJECT/.terraform.lock.hcl" ]
  [ -f "$DEV_PROJECT/main.tf" ]
}

@test "dev cleanup: nothing to clean reports success without a prompt" {
  run run_zsh '
    cd "$DEV_PROJECT"
    _dev_confirm() { print -u2 -r -- "PROMPTED"; return 0; }
    dev-clean-py
  '

  [ "$status" -eq 0 ]
  [[ "$output" == *"Nothing to clean"* ]]
  [[ "$output" != *"PROMPTED"* ]]
}

@test "dev cleanup: a partial failure is reported with non-zero status" {
  mkdir -p "$DEV_PROJECT/pkg/__pycache__" "$DEV_PROJECT/.ruff_cache"
  # A read-only parent makes the nested target genuinely unremovable. Mocking
  # `rm` would prove nothing: the suite calls `command rm` on purpose.
  chmod 500 "$DEV_PROJECT/pkg"

  run run_zsh 'cd "$DEV_PROJECT" && dev-clean-py --yes'

  chmod 700 "$DEV_PROJECT/pkg"

  [ "$status" -eq 1 ]
  [[ "$output" == *"Could not remove directory"* ]]
  [[ "$output" == *"failed"* ]]
  # The reachable target was still removed, and the failure was not silent.
  [ ! -d "$DEV_PROJECT/.ruff_cache" ]
}

@test "dev cleanup: dev-clean-terraform rejects --keep-build" {
  run run_zsh 'cd "$DEV_PROJECT" && dev-clean-terraform --keep-build'
  [ "$status" -eq 2 ]
  [[ "$output" == *"Unknown option"* ]]
}

@test "dev cleanup: dev-update-all fails closed without --yes when non-interactive" {
  run run_zsh 'cd "$DEV_PROJECT" && dev-update-all'

  [ "$status" -eq 1 ]
  [[ "$output" == *"--yes"* ]]
}

# --- Remote code policy -----------------------------------------------------

@test "dev remote: uv update never pipes an installer to a shell" {
  local -a sources=(
    "$TEST_SUITE_ROOT"/functions/dev-*.zsh
    "$TEST_SUITE_ROOT"/functions/dev/*.zsh
  )
  [ "${#sources[@]}" -ge 14 ]

  # A non-final `! cmd` never fails a BATS test, so assert each status.
  run grep -lE 'curl[^|]*\|[[:space:]]*(sh|bash|zsh)' "${sources[@]}"
  [ "$status" -eq 1 ]
  run grep -lE 'astral\.sh/uv/install\.sh' "${sources[@]}"
  [ "$status" -eq 1 ]
}

@test "dev remote: unavailable sys owner never falls back to a uv installer" {
  export UV_FALLBACK_LOG="$TEST_TEMP_DIR/uv-fallback.log"
  cat > "$TEST_MOCK_BIN/uv" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$UV_FALLBACK_LOG"
exit 97
EOF
  chmod +x "$TEST_MOCK_BIN/uv"

  run run_zsh '
    cd "$DEV_PROJECT"
    unfunction sys-menu
    dev-update-terraform() { return 0; }
    dev-update-tflint() { return 0; }
    dev-clean-all() { return 0; }
    dev-update-all --yes
  '

  [ "$status" -eq 1 ]
  [[ "$output" == *"sys-menu is unavailable"* ]]
  [[ "$output" == *"Host toolchain — failed"* ]]
  [[ "$output" == *"sys-menu update-uv-system"* ]]
  [ ! -e "$UV_FALLBACK_LOG" ]
}

@test "dev remote: tflint update refuses the upstream shell installer" {
  cat > "$TEST_MOCK_BIN/tflint" <<'EOF'
#!/usr/bin/env bash
echo "TFLint version 0.50.0"
exit 0
EOF
  chmod +x "$TEST_MOCK_BIN/tflint"

  run run_zsh '
    cd "$DEV_PROJECT"
    command() {
      if [[ "$1" == "-v" && "$2" == "brew" ]]; then
        return 1
      fi
      builtin command "$@"
    }
    dev-update-tflint
  '

  [ "$status" -eq 1 ]
  [[ "$output" == *"Refusing to pipe an unverified remote installer"* ]]
  [[ "$output" == *"terraform-linters/tflint/releases"* ]]
}

@test "dev remote: ephemeral runners are refused unless explicitly enabled" {
  : > "$DEV_PROJECT/module.py"

  run run_zsh '
    cd "$DEV_PROJECT"
    command() {
      if [[ "$1" == "-v" && "$2" == "ruff" ]]; then
        return 1
      fi
      builtin command "$@"
    }
    dev-run-ruff
  '

  [ "$status" -eq 1 ]
  [[ "$output" == *"ephemeral execution is disabled"* ]]
  [[ "$output" == *"DEV_ALLOW_EPHEMERAL=1"* ]]
}

@test "dev remote: DEV_ALLOW_EPHEMERAL=1 permits uvx with a warning" {
  : > "$DEV_PROJECT/module.py"

  cat > "$TEST_MOCK_BIN/uv" <<'EOF'
#!/usr/bin/env bash
exit 0
EOF
  chmod +x "$TEST_MOCK_BIN/uv"
  cat > "$TEST_MOCK_BIN/uvx" <<'EOF'
#!/usr/bin/env bash
echo "uvx invoked: $*"
exit 0
EOF
  chmod +x "$TEST_MOCK_BIN/uvx"

  run run_zsh '
    cd "$DEV_PROJECT"
    export DEV_ALLOW_EPHEMERAL=1
    command() {
      if [[ "$1" == "-v" && "$2" == "ruff" ]]; then
        return 1
      fi
      builtin command "$@"
    }
    dev-run-ruff
  '

  [ "$status" -eq 0 ]
  [[ "$output" == *"downloads remote code"* ]]
  [[ "$output" == *"uvx invoked: ruff check --no-fix --no-fix-only --no-cache"* ]]
  [[ "$output" != *"--no-cache ."* ]]
}

@test "dev remote: a node tool in node_modules is used without npx" {
  : > "$DEV_PROJECT/README.md"
  mkdir -p "$DEV_PROJECT/node_modules/.bin"
  cat > "$DEV_PROJECT/node_modules/.bin/markdownlint" <<'EOF'
#!/usr/bin/env bash
echo "local markdownlint: $*"
exit 0
EOF
  chmod +x "$DEV_PROJECT/node_modules/.bin/markdownlint"

  cat > "$TEST_MOCK_BIN/npx" <<'EOF'
#!/usr/bin/env bash
echo "NPX SHOULD NOT RUN" >&2
exit 97
EOF
  chmod +x "$TEST_MOCK_BIN/npx"

  run run_zsh '
    cd "$DEV_PROJECT"
    export DEV_ALLOW_EPHEMERAL=1
    dev-run-markdownlint
  '

  [ "$status" -eq 0 ]
  [[ "$output" == *"local markdownlint"* ]]
  [[ "$output" != *"NPX SHOULD NOT RUN"* ]]
}

@test "dev remote: markdownlint does not rewrite files without --fix" {
  : > "$DEV_PROJECT/README.md"
  mkdir -p "$DEV_PROJECT/node_modules/.bin"
  cat > "$DEV_PROJECT/node_modules/.bin/markdownlint" <<'EOF'
#!/usr/bin/env bash
echo "markdownlint args: $*"
exit 0
EOF
  chmod +x "$DEV_PROJECT/node_modules/.bin/markdownlint"

  run run_zsh 'cd "$DEV_PROJECT" && dev-run-markdownlint'
  [ "$status" -eq 0 ]
  [[ "$output" != *"--fix"* ]]

  run run_zsh 'cd "$DEV_PROJECT" && dev-run-markdownlint --fix'
  [ "$status" -eq 0 ]
  [[ "$output" == *"--fix"* ]]
  [[ "$output" == *"rewrites Markdown files in place"* ]]
}

@test "dev remote: markdownlint uses the centralized project config" {
  : > "$DEV_PROJECT/README.md"
  mkdir -p "$DEV_PROJECT/.config" "$DEV_PROJECT/node_modules/.bin"
  : > "$DEV_PROJECT/.config/markdownlint.yaml"
  cat > "$DEV_PROJECT/node_modules/.bin/markdownlint" <<'EOF'
#!/usr/bin/env bash
echo "markdownlint args: $*"
exit 0
EOF
  chmod +x "$DEV_PROJECT/node_modules/.bin/markdownlint"

  run run_zsh 'cd "$DEV_PROJECT" && dev-run-markdownlint'

  [ "$status" -eq 0 ]
  [[ "$output" == \
    *"markdownlint args: --config .config/markdownlint.yaml ./README.md"* ]]
}

# --- Persisted state --------------------------------------------------------

@test "dev state: pyproject backups are owner-only and pruned to the retention" {
  printf '[project]\nname = "demo"\n' > "$DEV_PROJECT/pyproject.toml"

  run run_zsh '
    cd "$DEV_PROJECT"
    export DEV_BACKUP_RETENTION=2
    local index
    for index in 1 2 3 4; do
      # date resolution is one second, so stamp names deterministically.
      _dev_backup_pyproject >/dev/null 2>&1
      command mv "$DEV_BACKUP_DIR"/.v2-pyproject.toml.*.bak \
        "$DEV_BACKUP_DIR/.v2-pyproject.toml.2026010${index}_000000.bak" 2>/dev/null
    done
    _dev_backup_pyproject
    [[ -f "$_DEV_LAST_BACKUP_FILE" ]]
  '

  [ "$status" -eq 0 ]

  local backup_dir="$DEV_PROJECT/.dev-suite-backups"
  [ -d "$backup_dir" ]
  [ "$(file_mode "$backup_dir")" = "700" ]

  local count
  count=$(find "$backup_dir" -name '.v2-pyproject.toml.*.bak' | wc -l)
  [ "$count" -eq 2 ]

  local backup_file
  backup_file=$(find "$backup_dir" -name '.v2-pyproject.toml.*.bak' | head -1)
  [ "$(file_mode "$backup_file")" = "600" ]
}

@test "dev state: world-readable versioned backups are pruned without failing the update" {
  printf '[project]\nname = "demo"\n' > "$DEV_PROJECT/pyproject.toml"
  local backup_dir="$DEV_PROJECT/.dev-suite-backups"
  mkdir -m 700 -p "$backup_dir"
  local index
  for index in 1 2 3; do
    printf 'versioned %s\n' "$index" \
      > "$backup_dir/.v2-pyproject.toml.2026010${index}_000000.bak"
    chmod 644 "$backup_dir/.v2-pyproject.toml.2026010${index}_000000.bak"
  done

  run run_zsh '
    cd "$DEV_PROJECT"
    export DEV_BACKUP_RETENTION=2
    _dev_backup_pyproject
    local -i backup_status=$?
    print -u2 -r -- "LAST_BACKUP:${_DEV_LAST_BACKUP_FILE:t}"
    return $backup_status
  '

  [ "$status" -eq 0 ]
  [[ "$output" == *"Backup saved:"* ]]
  [[ "$output" == *"LAST_BACKUP:.v2-pyproject.toml."* ]]
  [[ "$output" != *"Left an unverified stale backup"* ]]
  [ ! -e "$backup_dir/.v2-pyproject.toml.20260101_000000.bak" ]
  [ ! -e "$backup_dir/.v2-pyproject.toml.20260102_000000.bak" ]
  [ -f "$backup_dir/.v2-pyproject.toml.20260103_000000.bak" ]
  [ "$(find "$backup_dir" -name '.v2-pyproject.toml.*.bak' | wc -l)" -eq 2 ]
}

@test "dev state: an unprunable stale backup is retained without failing the update" {
  printf '[project]\nname = "demo"\n' > "$DEV_PROJECT/pyproject.toml"
  local backup_dir="$DEV_PROJECT/.dev-suite-backups"
  mkdir -m 700 -p "$backup_dir"
  printf 'linked\n' > "$backup_dir/.v2-pyproject.toml.20260101_000000.bak"
  chmod 600 "$backup_dir/.v2-pyproject.toml.20260101_000000.bak"
  ln "$backup_dir/.v2-pyproject.toml.20260101_000000.bak" "$DEV_PROJECT/second-name"
  printf 'newer\n' > "$backup_dir/.v2-pyproject.toml.20260102_000000.bak"
  chmod 600 "$backup_dir/.v2-pyproject.toml.20260102_000000.bak"

  run run_zsh '
    cd "$DEV_PROJECT"
    export DEV_BACKUP_RETENTION=1
    _dev_backup_pyproject
    local -i backup_status=$?
    [[ -f "$_DEV_LAST_BACKUP_FILE" ]] || return 1
    return $backup_status
  '

  [ "$status" -eq 0 ]
  [[ "$output" == *"Backup saved:"* ]]
  [[ "$output" == *"Left an unverified stale backup in place:"* ]]
  [[ "$output" == *"Review 1 retained backup manually under:"* ]]
  [ -f "$backup_dir/.v2-pyproject.toml.20260101_000000.bak" ]
  [ "$(cat "$DEV_PROJECT/second-name")" = "linked" ]
  [ ! -e "$backup_dir/.v2-pyproject.toml.20260102_000000.bak" ]
}

write_probe_curl_mock() {
  cat > "$TEST_MOCK_BIN/curl" <<'EOF'
#!/usr/bin/env bash
# Emulates the PyPI probe: honors -w for the write-out and exits with the
# configured curl status. CURL_MOCK_WRITE mimics the probe write-out:
# "%{http_code} %{time_connect} %{num_connects} %{remote_ip}".
write_format=""
while (( $# > 0 )); do
  case "$1" in
    -w) write_format="$2"; shift 2 ;;
    *) shift ;;
  esac
done
[[ -n "$write_format" ]] && printf '%s' "${CURL_MOCK_WRITE:-000 0.000 0 }"
exit "${CURL_MOCK_STATUS:-28}"
EOF
  chmod +x "$TEST_MOCK_BIN/curl"
}

@test "dev PyPI: a stalled TLS exchange is diagnosed with the WSL2 MTU hint" {
  write_probe_curl_mock

  run run_zsh '
    export CURL_MOCK_STATUS=28 CURL_MOCK_WRITE="000 0.000 1 151.101.0.223"
    OSTYPE=linux-gnu
    _dev_host_wsl_version() { REPLY=wsl2; return 0; }
    _dev_pypi_check_connectivity
  '

  [ "$status" -eq 1 ]
  [[ "$output" == *"Cannot reach PyPI (HTTP 000)"* ]]
  [[ "$output" == *"accepted the TCP connection"* ]]
  [[ "$output" == *"smaller MTU"* ]]
  [[ "$output" == *"sudo ip link set dev eth0 mtu 1392"* ]]

  run run_zsh '
    export CURL_MOCK_STATUS=28 CURL_MOCK_WRITE="000 0.000 1 151.101.0.223"
    OSTYPE=linux-gnu
    _dev_host_wsl_version() { REPLY=""; return 1; }
    _dev_pypi_check_connectivity
  '

  [ "$status" -eq 1 ]
  [[ "$output" == *"accepted the TCP connection"* ]]
  [[ "$output" == *"ping -c1 -M do -s 1364 pypi.org"* ]]
  [[ "$output" != *"eth0"* ]]
}

@test "dev PyPI: probe failures before TCP connect name the layer that failed" {
  write_probe_curl_mock

  run run_zsh '
    export CURL_MOCK_STATUS=28 CURL_MOCK_WRITE="000 0.000 0 "
    _dev_pypi_check_connectivity
  '

  [ "$status" -eq 1 ]
  [[ "$output" == *"timed out before TCP connected"* ]]
  [[ "$output" != *"accepted the TCP connection"* ]]

  run run_zsh '
    export CURL_MOCK_STATUS=6 CURL_MOCK_WRITE="000 0.000 0 "
    _dev_pypi_check_connectivity
  '

  [ "$status" -eq 1 ]
  [[ "$output" == *"DNS could not resolve pypi.org"* ]]

  run run_zsh '
    export CURL_MOCK_STATUS=0 CURL_MOCK_WRITE="403 0.101 1 151.101.0.223"
    _dev_pypi_check_connectivity
  '

  [ "$status" -eq 1 ]
  [[ "$output" == *"Cannot reach PyPI (HTTP 403)"* ]]
  [[ "$output" == *"PyPI answered HTTP 403 instead of 200"* ]]

  run run_zsh '
    export CURL_MOCK_STATUS=0 CURL_MOCK_WRITE="200 0.101 1 151.101.0.223"
    _dev_pypi_check_connectivity
  '

  [ "$status" -eq 0 ]
  [[ "$output" != *"Cannot reach PyPI"* ]]
}

@test "dev state: a traversal override is refused" {
  run run_zsh '
    cd "$DEV_PROJECT"
    export DEV_BACKUP_DIR="../../escape"
    printf "[project]\n" > pyproject.toml
    _dev_backup_pyproject
  '

  [ "$status" -eq 1 ]
  [[ "$output" == *".."* ]]
  [ ! -d "$HOME/../escape" ]
}

@test "dev state: a state directory outside the project and home is refused" {
  # A real directory outside HOME and the project: on macOS /tmp is a symlink
  # and would be refused for that reason before the location check.
  mkdir -p "$TEST_TEMP_DIR/outside"
  run run_zsh '
    cd "$DEV_PROJECT"
    export DEV_REPORT_DIR="$TEST_TEMP_DIR/outside/zdx-dev-should-not-exist"
    _dev_report_dir_path
  '

  [ "$status" -eq 1 ]
  [[ "$output" == *"inside the project or your home"* ]]
  [ ! -d "$TEST_TEMP_DIR/outside/zdx-dev-should-not-exist" ]
}

@test "dev state: a symlinked state directory is refused" {
  mkdir -p "$HOME/elsewhere"
  ln -s "$HOME/elsewhere" "$DEV_PROJECT/.dev-suite-backups"
  printf '[project]\n' > "$DEV_PROJECT/pyproject.toml"

  run run_zsh 'cd "$DEV_PROJECT" && _dev_backup_pyproject'

  [ "$status" -eq 1 ]
  [[ "$output" == *"symlinked"* ]]
  [ -z "$(ls -A "$HOME/elsewhere")" ]
}

@test "dev state: an override with a control character is refused before any change" {
  printf '[project]\n' > "$DEV_PROJECT/pyproject.toml"
  mkdir -p "$DEV_PROJECT/build"
  chmod -- 755 "$DEV_PROJECT" "$DEV_PROJECT/build"

  # Command substitution drops a trailing newline, so each of these would
  # otherwise name the project root or an unrelated directory.
  export STATE_VALUE
  for STATE_VALUE in $'.\n' $'\n' $'build\n'; do
    run run_zsh '
      cd "$DEV_PROJECT" || return 90
      DEV_BACKUP_DIR="$STATE_VALUE" DEV_REPORT_DIR="$STATE_VALUE"
      integer backup_status=0 report_status=0
      _dev_backup_pyproject || backup_status=$?
      _dev_report_dir_path || report_status=$?
      print -r -- "statuses=$backup_status/$report_status"
    '
    [[ "$output" == *"statuses=1/1"* ]]
    [[ "$output" == *"control character"* ]]
    [ "$(file_mode "$DEV_PROJECT")" = 755 ]
    [ "$(file_mode "$DEV_PROJECT/build")" = 755 ]
    [ "$(ls -A "$DEV_PROJECT")" = 'build
pyproject.toml' ]
    [ -z "$(ls -A "$DEV_PROJECT/build")" ]
  done
}

@test "dev state: readers require exact mode 700 and writers repair owned state" {
  mkdir -p "$DEV_PROJECT/.dev-suite-backups"
  chmod 1500 "$DEV_PROJECT/.dev-suite-backups"

  run run_zsh '
    cd "$DEV_PROJECT"
    _dev_state_existing "$DEV_BACKUP_DIR" backup
  '

  [ "$status" -eq 1 ]
  [[ "$output" == *"must be private (mode 700)"* ]]
  [ "$(file_mode "$DEV_PROJECT/.dev-suite-backups")" = "1500" ]

  run run_zsh '
    cd "$DEV_PROJECT"
    _dev_backup_dir_path >/dev/null
  '

  [ "$status" -eq 0 ]
  [ "$(file_mode "$DEV_PROJECT/.dev-suite-backups")" = "700" ]
}

@test "dev state: backups and reports leave git status clean" {
  git init -q "$DEV_PROJECT"
  git -C "$DEV_PROJECT" config user.name "ZDX Test"
  git -C "$DEV_PROJECT" config user.email "zdx@example.invalid"
  printf '[project]\nname = "demo"\n' > "$DEV_PROJECT/pyproject.toml"
  git -C "$DEV_PROJECT" add pyproject.toml
  git -C "$DEV_PROJECT" commit -qm "initial"
  # A backup directory left by an earlier release, before the ignore file.
  mkdir -m 700 "$DEV_PROJECT/.dev-suite-backups"
  printf 'legacy\n' > "$DEV_PROJECT/.dev-suite-backups/pyproject.toml.20260101_000000.bak"
  chmod 600 "$DEV_PROJECT/.dev-suite-backups/pyproject.toml.20260101_000000.bak"
  [ -n "$(git -C "$DEV_PROJECT" status --porcelain)" ]

  run run_zsh '
    cd "$DEV_PROJECT"
    _dev_backup_pyproject || return 1
    _dev_report_init "Demo Report"
    _dev_report_status ok "everything fine"
    _dev_report_save "demo.md"
  '

  [ "$status" -eq 0 ]
  [[ "$output" != *"Could not write a .gitignore"* ]]
  [ -z "$(git -C "$DEV_PROJECT" status --porcelain --untracked-files=all)" ]
  [ -n "$(find "$DEV_PROJECT/dev-suite-reports" -name '*_demo.md' -print -quit)" ]
  local ignore_file
  for ignore_file in "$DEV_PROJECT/.dev-suite-backups/.gitignore" \
    "$DEV_PROJECT/dev-suite-reports/.gitignore"; do
    [ -f "$ignore_file" ]
    [ "$(file_mode "$ignore_file")" = "600" ]
    [ "$(cat "$ignore_file")" = "*" ]
  done
  # Pruning matches only the timestamped copies, never the ignore file.
  [ -f "$DEV_PROJECT/.dev-suite-backups/pyproject.toml.20260101_000000.bak" ]
}

@test "dev state: a health --report leaves git status clean" {
  git init -q "$DEV_PROJECT"
  printf 'notes\n' > "$DEV_PROJECT/README.txt"
  git -C "$DEV_PROJECT" add README.txt
  git -C "$DEV_PROJECT" -c user.name="ZDX Test" \
    -c user.email="zdx@example.invalid" commit -qm "initial"

  run run_zsh 'cd "$DEV_PROJECT" && dev-check-health --report'

  [ "$status" -eq 0 ]
  [ -n "$(find "$DEV_PROJECT/dev-suite-reports" -name '*_health.md' -print -quit)" ]
  [ -z "$(git -C "$DEV_PROJECT" status --porcelain --untracked-files=all)" ]
}

@test "dev state: a pre-existing custom directory and an existing ignore file are untouched" {
  mkdir -p "$DEV_PROJECT/docs/reports" "$DEV_PROJECT/.dev-suite-backups"
  chmod 700 "$DEV_PROJECT/docs/reports" "$DEV_PROJECT/.dev-suite-backups"
  printf '!keep.bak\n' > "$DEV_PROJECT/.dev-suite-backups/.gitignore"
  chmod 644 "$DEV_PROJECT/.dev-suite-backups/.gitignore"
  printf '[project]\nname = "demo"\n' > "$DEV_PROJECT/pyproject.toml"

  run run_zsh '
    cd "$DEV_PROJECT"
    DEV_REPORT_DIR=docs/reports
    _dev_report_init "Versioned"
    _dev_report_save "versioned.md" || return 1
    # A custom directory that this call creates is a new state directory.
    DEV_REPORT_DIR=state/reports
    _dev_report_init "Created"
    _dev_report_save "created.md" || return 1
    _dev_backup_pyproject
  '

  [ "$status" -eq 0 ]
  [ -n "$(find "$DEV_PROJECT/docs/reports" -name '*_versioned.md' -print -quit)" ]
  [ ! -e "$DEV_PROJECT/docs/reports/.gitignore" ]
  [ "$(cat "$DEV_PROJECT/state/reports/.gitignore")" = "*" ]
  [ "$(file_mode "$DEV_PROJECT/state/reports/.gitignore")" = "600" ]
  [ "$(cat "$DEV_PROJECT/.dev-suite-backups/.gitignore")" = "!keep.bak" ]
  [ "$(file_mode "$DEV_PROJECT/.dev-suite-backups/.gitignore")" = "644" ]
}

@test "dev state: an ignore file that cannot be written warns and the backup continues" {
  printf '[project]\nname = "demo"\n' > "$DEV_PROJECT/pyproject.toml"

  run run_zsh '
    cd "$DEV_PROJECT"
    _dev_state_write_gitignore() { return 1; }
    _dev_backup_pyproject
  '

  [ "$status" -eq 0 ]
  [[ "$output" == *"Could not write a .gitignore into the backup directory"* ]]
  [[ "$output" == *"Backup saved:"* ]]
  [ ! -e "$DEV_PROJECT/.dev-suite-backups/.gitignore" ]
  [ -n "$(find "$DEV_PROJECT/.dev-suite-backups" -name '.v2-pyproject.toml.*.bak' -print -quit)" ]
}

@test "dev state: reports render without echo -e and stay owner-only" {
  # Code lines only: the module's header comment records why echo -e left.
  ! grep -Eq '^[^#]*echo -e' "$TEST_SUITE_ROOT/functions/dev/dev-report.zsh" || false

  run run_zsh '
    cd "$DEV_PROJECT"
    _dev_report_init "Demo Report"
    _dev_report_section "Findings"
    _dev_report_status ok "everything fine"
    _dev_report_save "demo.md"
  '

  [ "$status" -eq 0 ]

  local report_file
  report_file=$(find "$DEV_PROJECT/dev-suite-reports" -name '*_demo.md' | head -1)
  [ -n "$report_file" ]
  [ "$(file_mode "$report_file")" = "600" ]
  grep -q '^# Demo Report$' "$report_file"
  grep -q '^- OK — everything fine$' "$report_file"
  ! grep -q '\\n' "$report_file" || false
}

# --- PyPI helpers -----------------------------------------------------------

@test "dev pypi: PEP 503 normalization collapses separators" {
  run run_zsh '
    _dev_normalize_pkg_name "pip_audit"
    _dev_normalize_pkg_name "Zope.Interface"
    _dev_normalize_pkg_name "ruamel--yaml__clib"
  '

  [ "$status" -eq 0 ]
  [[ "$output" == *"pip-audit"* ]]
  [[ "$output" == *"zope-interface"* ]]
  [[ "$output" == *"ruamel-yaml-clib"* ]]
}

@test "dev pypi: the cache directory is removed on every exit path" {
  mkdir -p "$HOME/private-tmp"
  chmod 700 "$HOME/private-tmp"

  run run_zsh '
    TMPDIR="$HOME/private-tmp"
    _dev_pypi_cache_init || return 1
    local cache_dir="$_DEV_PYPI_CACHE_DIR"
    [[ -d "$cache_dir" ]] || return 1
    _dev_pypi_cache_cleanup
    [[ ! -d "$cache_dir" ]] || return 1
    [[ -z "$_DEV_PYPI_CACHE_DIR" ]] || return 1
    print -r -- OK
  '

  [ "$status" -eq 0 ]
  [[ "$output" == *"OK"* ]]
}

@test "dev pypi: a specifier bump rewrites only the matched line" {
  cat > "$DEV_PROJECT/pyproject.toml" <<'EOF'
[project]
name = "demo"
dependencies = [
  "requests>=2.31.0",
  "urllib3>=1.26.0,<2.0.0",
  "pinned==1.0.0",
]
EOF

  run run_zsh '
    cd "$DEV_PROJECT"
    _dev_pypi_latest() {
      case "$1" in
        requests) print -r -- "2.32.3" ;;
        *) return 1 ;;
      esac
    }

    _dev_update_specifier requests 0 all
    print -r -- "result:$_DEV_UPDATE_RESULT"
    _dev_update_specifier urllib3 0 all
    print -r -- "compound:$_DEV_UPDATE_RESULT"
  '

  [ "$status" -eq 0 ]
  [[ "$output" == *"result:updated|requests|2.31.0|2.32.3|"* ]]
  [[ "$output" == *"compound:skipped|urllib3"* ]]
  [[ "$output" == *"user-pinned"* ]]

  grep -q 'requests>=2.32.3' "$DEV_PROJECT/pyproject.toml"
  grep -q 'urllib3>=1.26.0,<2.0.0' "$DEV_PROJECT/pyproject.toml"
  grep -q 'pinned==1.0.0' "$DEV_PROJECT/pyproject.toml"
}

@test "dev pypi: a dry-run specifier bump leaves the file untouched" {
  cat > "$DEV_PROJECT/pyproject.toml" <<'EOF'
[project]
dependencies = ["requests>=2.31.0"]
EOF
  local before
  before=$(cat "$DEV_PROJECT/pyproject.toml")

  run run_zsh '
    cd "$DEV_PROJECT"
    _dev_pypi_latest() { print -r -- "2.32.3"; }
    _dev_update_specifier requests 1 all
    print -r -- "result:$_DEV_UPDATE_RESULT"
  '

  [ "$status" -eq 0 ]
  [[ "$output" == *"result:updated|requests|2.31.0|2.32.3|"* ]]
  [ "$(cat "$DEV_PROJECT/pyproject.toml")" = "$before" ]
}

@test "dev pypi: version tokens are treated as data, not a regular expression" {
  cat > "$DEV_PROJECT/pyproject.toml" <<'EOF'
[project]
dependencies = ["demo>=1.0.0+local.1"]
EOF

  run run_zsh '
    cd "$DEV_PROJECT"
    _dev_pypi_latest() { print -r -- "2.0.0"; }
    _dev_update_specifier demo 0 all
  '

  [ "$status" -eq 0 ]
  grep -q 'demo>=2.0.0' "$DEV_PROJECT/pyproject.toml"
}

# --- Aggregate checks -------------------------------------------------------

@test "dev checks: run-all-checks leaves no helper function in the shell" {
  run run_zsh '
    cd "$DEV_PROJECT"
    dev-run-all-checks >/dev/null 2>&1
    typeset -f _run_check &>/dev/null && return 1
    (( ${#_DEV_CHECK_RESULTS[@]} == 0 )) || return 1
    print -r -- OK
  '

  [ "$status" -eq 0 ]
  [[ "$output" == *"OK"* ]]
}

@test "dev checks: run-all-checks reports a failing gate with non-zero status" {
  : > "$DEV_PROJECT/module.py"

  run run_zsh '
    cd "$DEV_PROJECT"
    dev-run-ruff() { return 1; }
    dev-run-bandit() { return 0; }
    dev-run-audit() { return 0; }
    dev-run-markdownlint() { return 0; }
    dev-run-all-checks
  '

  [ "$status" -eq 1 ]
  [[ "$output" == *"Ruff (lint)"* ]]
  [[ "$output" == *"failed"* ]]
}

@test "dev checks: run-all-checks executes pytest when project tests exist" {
  mkdir -p "$DEV_PROJECT/.venv"
  : > "$DEV_PROJECT/test_module.py"

  run run_zsh '
    cd "$DEV_PROJECT"
    dev-run-ruff() { return 0; }
    dev-run-audit() { return 0; }
    dev-run-bandit() { return 0; }
    dev-run-tests() {
      print -r -- called > "$HOME/pytest-called"
      return 0
    }
    dev-run-all-checks
  '

  [ "$status" -eq 0 ]
  [ -f "$HOME/pytest-called" ]
  [[ "$output" == *"Tests (pytest)"* ]]
  [[ "$output" == *"passed"* ]]
}

@test "dev checks: a pytest failure fails the aggregate summary" {
  mkdir -p "$DEV_PROJECT/.venv"
  : > "$DEV_PROJECT/test_module.py"

  run run_zsh '
    cd "$DEV_PROJECT"
    dev-run-ruff() { return 0; }
    dev-run-audit() { return 0; }
    dev-run-bandit() { return 0; }
    dev-run-tests() { return 7; }
    dev-run-all-checks
  '

  [ "$status" -eq 1 ]
  [[ "$output" == *"Tests (pytest)"* ]]
  [[ "$output" == *"failed"* ]]
}

@test "dev checks: run-all-checks skips pytest when no tests exist" {
  : > "$DEV_PROJECT/module.py"

  run run_zsh '
    cd "$DEV_PROJECT"
    dev-run-ruff() { return 0; }
    dev-run-bandit() { return 0; }
    dev-run-tests() {
      print -r -- called > "$HOME/pytest-called"
      return 99
    }
    dev-run-all-checks
  '

  [ "$status" -eq 0 ]
  [ ! -e "$HOME/pytest-called" ]
  [[ "$output" != *"Tests (pytest)"* ]]
}

@test "dev checks: configured gates fail visibly when their backends are missing" {
  : > "$DEV_PROJECT/.pre-commit-config.yaml"
  : > "$DEV_PROJECT/main.tf"

  run run_zsh '
    cd "$DEV_PROJECT"
    command() {
      if [[ "$1" == "-v" && "$2" == (uv|tflint) ]]; then
        return 1
      fi
      builtin command "$@"
    }
    dev-run-all-checks
  '

  [ "$status" -eq 1 ]
  [[ "$output" == *"Pre-commit hooks"* ]]
  [[ "$output" == *"TFLint"* ]]
  [[ "$output" == *"2 of 2 checks failed."* ]]
}

@test "dev checks: Node and Cargo manifests add no JavaScript or Rust gates" {
  : > "$DEV_PROJECT/package.json"
  : > "$DEV_PROJECT/Cargo.toml"

  run run_zsh 'cd "$DEV_PROJECT" && dev-run-all-checks'

  [ "$status" -eq 0 ]
  [[ "$output" == *"No applicable checks for this project."* ]]
  [[ "$output" != *"ESLint"* ]]
  [[ "$output" != *"Prettier"* ]]
  [[ "$output" != *"Clippy"* ]]
}

@test "dev checks: shellcheck counts exactly the files it analyzes" {
  mkdir -p "$DEV_PROJECT/scripts" "$DEV_PROJECT/node_modules"
  : > "$DEV_PROJECT/scripts/one.sh"
  : > "$DEV_PROJECT/scripts/two.bash"
  printf 'print -r -- ok\n' > "$DEV_PROJECT/scripts/three.zsh"
  : > "$DEV_PROJECT/node_modules/excluded.sh"

  cat > "$TEST_MOCK_BIN/shellcheck" <<'EOF'
#!/usr/bin/env bash
count=0
for arg in "$@"; do
  [[ "$arg" == "--" ]] && continue
  count=$((count + 1))
done
echo "shellcheck received $count file(s)"
exit 0
EOF
  chmod +x "$TEST_MOCK_BIN/shellcheck"

  run run_zsh 'cd "$DEV_PROJECT" && dev-run-shellcheck'

  [ "$status" -eq 0 ]
  [[ "$output" == *"Analyzing 2 shell files"* ]]
  [[ "$output" == *"shellcheck received 2 file(s)"* ]]
  [[ "$output" == *"Parsing 1 Zsh file"* ]]
}

@test "dev checks: a Zsh parse failure fails the shell gate" {
  : > "$DEV_PROJECT/ok.sh"
  printf 'if true; then\n' > "$DEV_PROJECT/broken.zsh"

  cat > "$TEST_MOCK_BIN/shellcheck" <<'EOF'
#!/usr/bin/env bash
exit 0
EOF
  chmod +x "$TEST_MOCK_BIN/shellcheck"

  run run_zsh 'cd "$DEV_PROJECT" && dev-run-shellcheck'

  [ "$status" -eq 1 ]
  [[ "$output" == *"parse check reported issues"* ]]
}

@test "dev checks: health check returns non-zero when issues are found" {
  run run_zsh '
    cd "$DEV_PROJECT"
    : > example.py
    _dev_pypi_check_connectivity() { return 0; }
    dev-check-health
  '

  [ "$status" -eq 1 ]
  [[ "$output" == *"pyproject.toml not found"* ]]
  [[ "$output" == *"Project health: "*" found — review the output above."* ]]
  [[ "$output" != *"issue(s)"* ]]
}

@test "dev checks: health check has no dead dependency-graph probe" {
  ! grep -q 'circular' "$TEST_SUITE_ROOT/functions/dev/dev-checks.zsh" || false
  ! grep -q 'main_deps' "$TEST_SUITE_ROOT/functions/dev/dev-checks.zsh" || false
}

@test "dev remote: a quality gate runs the installed program, not a same-named function" {
  : > "$DEV_PROJECT/README.md"
  printf 'pass\n' > "$DEV_PROJECT/app.py"
  printf 'true\n' > "$DEV_PROJECT/app.sh"
  local tool
  for tool in markdownlint bandit shellcheck; do
    printf '#!/usr/bin/env bash\necho "installed %s"\n' "$tool" > "$TEST_MOCK_BIN/$tool"
    chmod +x "$TEST_MOCK_BIN/$tool"
  done

  run run_zsh '
    cd "$DEV_PROJECT"
    markdownlint() { print -r -- "function markdownlint"; }
    bandit() { print -r -- "function bandit"; }
    shellcheck() { print -r -- "function shellcheck"; }
    dev-run-markdownlint
    dev-run-bandit
    command() { print -r -- "$1" >> "$HOME/programs"; builtin command "$@"; }
    dev-run-shellcheck
  '

  [[ "$output" == *"installed markdownlint"* && "$output" == *"installed bandit"* ]]
  [[ "$output" == *"installed shellcheck"* ]]
  [[ "$output" != *"function "* ]]
  # A bare name here would let PATH choose again after the lookup.
  grep -Fxq "$TEST_MOCK_BIN/shellcheck" "$HOME/programs"
}

@test "dev remote: the shell and Terraform gates refuse a function without its program" {
  printf 'true\n' > "$DEV_PROJECT/app.sh"
  : > "$DEV_PROJECT/main.tf"
  # The host may have both tools, so PATH holds only what discovery runs.
  local tool
  mkdir "$HOME/tools"
  for tool in find mktemp sleep rm; do
    ln -s "$(command -v "$tool")" "$HOME/tools/$tool"
  done

  run run_zsh '
    cd "$DEV_PROJECT" || return 90
    path=("$HOME/tools")
    shellcheck() { print -r -- "function shellcheck"; }
    tflint() { print -r -- "function tflint"; }
    dev-run-shellcheck
    print -r -- "shellcheck=$?"
    dev-run-tflint
    print -r -- "tflint=$?"
  '

  [ "$status" -eq 0 ]
  [[ "$output" == *"shellcheck is not installed as a program."*"shellcheck=1"* ]]
  [[ "$output" == *"tflint is not installed as a program."*"tflint=1"* ]]
  [[ "$output" != *"function "* && "$output" != *"reported issues"* ]]
}
