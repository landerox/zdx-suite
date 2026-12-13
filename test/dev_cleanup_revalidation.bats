#!/usr/bin/env bats
# Cleanup revalidation: the directories between the frozen root and a target,
# the suite's own state directories, protected file names, and interrupted
# removals.

setup() {
  load test_helper

  export DEV_PROJECT="$HOME/project"
  export DEV_OUTSIDE="$HOME/outside"
  mkdir -p "$DEV_PROJECT" "$DEV_OUTSIDE"

  export REAL_RM
  REAL_RM=$(command -v rm)
}

teardown() {
  # A test that shadows rm removes its recorder before the sandbox cleanup.
  if [[ -e "$TEST_MOCK_BIN/rm" || -L "$TEST_MOCK_BIN/rm" ]]; then
    "$REAL_RM" -f -- "$TEST_MOCK_BIN/rm"
  fi
  hash -r
  cleanup_sandbox
}

# Shadows rm with a recorder. A relative operand is a cleanup removal: the
# call numbered $1 ends with $2, an exit status or a signal name, and removes
# nothing; every other call runs the real rm. An absolute operand, such as a
# private temporary of the suite, is passed through unrecorded.
dev_revalidation_interrupting_rm() {
  export DEV_RM_LOG="$HOME/rm-calls"
  export DEV_RM_INTERRUPT_CALL="$1" DEV_RM_INTERRUPT_WITH="$2"
  : > "$DEV_RM_LOG"
  {
    printf '#!%s\n' "$BASH"
    cat <<'SH'
set -u
operand="${!#}"
[[ "$operand" != /* ]] || exec "$REAL_RM" "$@"
printf '%s\n' "$*" >> "$DEV_RM_LOG" || exit 96
calls=$(wc -l < "$DEV_RM_LOG") || exit 96
if [[ "$calls" -eq "$DEV_RM_INTERRUPT_CALL" ]]; then
  [[ "$DEV_RM_INTERRUPT_WITH" =~ ^[0-9]+$ ]] && exit "$DEV_RM_INTERRUPT_WITH"
  kill -s "$DEV_RM_INTERRUPT_WITH" "$$"
  exit 96
fi
exec "$REAL_RM" "$@"
SH
  } > "$TEST_MOCK_BIN/rm"
  chmod -- 700 "$TEST_MOCK_BIN/rm"
}

# --- Directories between the frozen root and a target -------------------------

@test "dev cleanup revalidation: a parent moved out and symlinked during confirmation refuses the removal" {
  mkdir -p "$DEV_PROJECT/src/pkg/__pycache__"
  printf 'cache\n' > "$DEV_PROJECT/src/pkg/__pycache__/module.pyc"
  printf 'stale\n' > "$DEV_PROJECT/src/pkg/stale.pyo"

  run run_zsh '
    cd "$DEV_PROJECT" || return 90
    _dev_confirm_outcome() {
      command mv "$DEV_PROJECT/src" "$DEV_OUTSIDE/src" || return 91
      command ln -s "$DEV_OUTSIDE/src" "$DEV_PROJECT/src" || return 92
      REPLY=confirmed
    }
    dev-clean-py
  '

  [ "$(cat "$DEV_OUTSIDE/src/pkg/__pycache__/module.pyc")" = cache ]
  [ "$(cat "$DEV_OUTSIDE/src/pkg/stale.pyo")" = stale ]
  [ "$status" -eq 1 ]
  [ -L "$DEV_PROJECT/src" ]
  [[ "$output" == *"parent directory changed after planning"* ]]
  [[ "$output" == *"Cleanup failed: 3 of 3 targets failed."* ]]
}

@test "dev cleanup revalidation: a parent replaced by another directory during confirmation refuses the removal" {
  mkdir -p "$DEV_PROJECT/src/__pycache__"
  printf 'cache\n' > "$DEV_PROJECT/src/__pycache__/module.pyc"

  run run_zsh '
    cd "$DEV_PROJECT" || return 90
    _dev_confirm_outcome() {
      command mv src src.reviewed || return 91
      command mkdir src || return 92
      command mv src.reviewed/__pycache__ src/__pycache__ || return 93
      REPLY=confirmed
    }
    dev-clean-py
  '

  [ "$(cat "$DEV_PROJECT/src/__pycache__/module.pyc")" = cache ]
  [ "$status" -eq 1 ]
  [[ "$output" == *"parent directory changed after planning"* ]]
  [[ "$output" == *"Cleanup failed: 2 of 2 targets failed."* ]]
}

@test "dev cleanup revalidation: the plan builder refuses a target below a symlinked directory" {
  mkdir -p "$DEV_OUTSIDE/pkg/__pycache__"
  ln -s "$DEV_OUTSIDE/pkg" "$DEV_PROJECT/pkg"

  run run_zsh '
    cd "$DEV_PROJECT" || return 90
    cleanup_plan_probe() {
      local -a reply=()
      local root="${PWD:A}"
      local -i plan_status=0
      _dev_clean_build_plan "$root" "$root/pkg/__pycache__" || plan_status=$?
      print -r -- "plan-status=$plan_status records=${#reply[@]}"
    }
    cleanup_plan_probe
  '

  [ "$status" -eq 0 ]
  [[ "$output" == *"plan-status=1 records=0"* ]]
  [[ "$output" == *"below a symlinked or replaced directory"* ]]
  [ -d "$DEV_OUTSIDE/pkg/__pycache__" ]
}

@test "dev cleanup revalidation: unchanged nested targets are still removed" {
  mkdir -p "$DEV_PROJECT/src/pkg/deep/__pycache__" "$DEV_PROJECT/src/pkg/keep"
  printf 'cache\n' > "$DEV_PROJECT/src/pkg/deep/__pycache__/module.pyc"
  printf 'stale\n' > "$DEV_PROJECT/src/pkg/deep/stale.pyo"
  printf 'source\n' > "$DEV_PROJECT/src/pkg/keep/module.py"

  run run_zsh 'cd "$DEV_PROJECT" && dev-clean-py --yes'

  [ "$status" -eq 0 ]
  [ ! -e "$DEV_PROJECT/src/pkg/deep/__pycache__" ]
  [ ! -e "$DEV_PROJECT/src/pkg/deep/stale.pyo" ]
  [ "$(cat "$DEV_PROJECT/src/pkg/keep/module.py")" = source ]
  [[ "$output" == *"Cleanup completed: 2 targets removed."* ]]
}

# --- The suite's own state directories ----------------------------------------

@test "dev cleanup revalidation: a recovery copy below build survives the following cleanup" {
  export DEV_BACKUP_DIR=build/recovery
  printf '[project]\nname = "demo"\n' > "$DEV_PROJECT/pyproject.toml"
  mkdir -p "$DEV_PROJECT/build/lib" "$DEV_PROJECT/pkg/__pycache__"
  printf 'built\n' > "$DEV_PROJECT/build/lib/module.py"

  run run_zsh '
    cd "$DEV_PROJECT" || return 90
    _dev_backup_project_file pyproject.toml || return 91
    print -r -- "$_DEV_LAST_BACKUP_FILE" > "$HOME/backup-path" || return 92
    dev-clean-py --yes
  '

  local backup_file
  backup_file=$(cat "$HOME/backup-path")
  [[ "$backup_file" == "$DEV_PROJECT/build/recovery/"* ]]
  [ -f "$backup_file" ]
  [ "$status" -eq 0 ]
  [ "$(cat "$DEV_PROJECT/build/lib/module.py")" = built ]
  [ ! -e "$DEV_PROJECT/pkg/__pycache__" ]
  [[ "$output" == *"Skipping a target that contains the backup directory (DEV_BACKUP_DIR): build"* ]]
  [[ "$output" != *"~/project/build"* ]]
}

@test "dev cleanup revalidation: a state directory named like a cache is never planned" {
  export DEV_BACKUP_DIR=__pycache__
  printf '[project]\nname = "demo"\n' > "$DEV_PROJECT/pyproject.toml"

  run run_zsh '
    cd "$DEV_PROJECT" || return 90
    _dev_backup_project_file pyproject.toml || return 91
    print -r -- "$_DEV_LAST_BACKUP_FILE" > "$HOME/backup-path" || return 92
    print -r -- stale > __pycache__/stale.pyc || return 93
    command mkdir -p __pycache__/.pytest_cache || return 94
    dev-clean-py --dry-run
  '

  [ "$status" -eq 0 ]
  [[ "$output" != *"Removal plan"* ]]
  [[ "$output" == *"Nothing to clean"* ]]
  [[ "$output" == *"Skipping a target that is the backup directory (DEV_BACKUP_DIR): __pycache__"* ]]
  [[ "$output" == *"Skipping a target that is inside the backup directory (DEV_BACKUP_DIR): __pycache__/stale.pyc"* ]]

  run run_zsh 'cd "$DEV_PROJECT" && dev-clean-py --yes'

  [ "$status" -eq 0 ]
  [ -f "$(cat "$HOME/backup-path")" ]
  [ "$(cat "$DEV_PROJECT/__pycache__/stale.pyc")" = stale ]
  [ -d "$DEV_PROJECT/__pycache__/.pytest_cache" ]
}

@test "dev cleanup revalidation: reports below dist and report directory contents are kept" {
  export DEV_REPORT_DIR=dist/reports
  mkdir -p "$DEV_PROJECT/dist/reports/__pycache__" "$DEV_PROJECT/dist/wheels" \
    "$DEV_PROJECT/pkg/__pycache__"
  printf '# report\n' > "$DEV_PROJECT/dist/reports/health.md"
  printf 'stale\n' > "$DEV_PROJECT/dist/reports/stale.pyc"

  run run_zsh 'cd "$DEV_PROJECT" && dev-clean-all --yes'

  [ "$status" -eq 0 ]
  [ "$(cat "$DEV_PROJECT/dist/reports/health.md")" = '# report' ]
  [ "$(cat "$DEV_PROJECT/dist/reports/stale.pyc")" = stale ]
  [ -d "$DEV_PROJECT/dist/reports/__pycache__" ]
  [ -d "$DEV_PROJECT/dist/wheels" ]
  [ ! -e "$DEV_PROJECT/pkg/__pycache__" ]
  [[ "$output" == *"Skipping a target that contains the report directory (DEV_REPORT_DIR): dist"* ]]
  [[ "$output" == *"Skipping a target that is inside the report directory (DEV_REPORT_DIR): dist/reports/__pycache__"* ]]
}

@test "dev cleanup revalidation: a state directory reached through a symlinked spelling is still protected" {
  export DEV_BACKUP_DIR=recovery/copies
  mkdir -p "$DEV_PROJECT/build/copies" "$DEV_PROJECT/pkg/__pycache__"
  ln -s build "$DEV_PROJECT/recovery"
  printf 'backup\n' > "$DEV_PROJECT/build/copies/pyproject.bak"

  run run_zsh 'cd "$DEV_PROJECT" && dev-clean-py --yes'

  [ "$(cat "$DEV_PROJECT/build/copies/pyproject.bak")" = backup ]
  [ "$status" -eq 0 ]
  [ ! -e "$DEV_PROJECT/pkg/__pycache__" ]
  [[ "$output" == *"Skipping a target that contains the backup directory (DEV_BACKUP_DIR): build"* ]]
}

@test "dev cleanup revalidation: an unreadable state directory is protected without stopping the cleanup" {
  [ "$(id -u)" -ne 0 ] || skip "root can read every directory"
  export DEV_BACKUP_DIR=recovery/copies
  mkdir -p "$DEV_PROJECT/build/copies" "$DEV_PROJECT/pkg/__pycache__"
  ln -s build "$DEV_PROJECT/recovery"
  printf 'backup\n' > "$DEV_PROJECT/build/copies/pyproject.bak"
  chmod -- 000 "$DEV_PROJECT/build/copies"

  run run_zsh 'cd "$DEV_PROJECT" && dev-clean-py --yes'
  chmod -- 700 "$DEV_PROJECT/build/copies"

  [ "$(cat "$DEV_PROJECT/build/copies/pyproject.bak")" = backup ]
  [ "$status" -eq 0 ]
  [ ! -e "$DEV_PROJECT/pkg/__pycache__" ]
  [[ "$output" == *"Skipping a target that contains the backup directory (DEV_BACKUP_DIR): build"* ]]
  [[ "$output" != *"Unable to inspect the Developer state directories"* ]]
}

@test "dev cleanup revalidation: state guards cover only directories below the cleanup root" {
  mkdir -p "$DEV_PROJECT/-state dir/reports" "$DEV_OUTSIDE/backups"

  run run_zsh '
    cd "$DEV_PROJECT" || return 90
    guard_probe() {
      local -a reply=()
      local root="${PWD:A}" kind subject value
      _dev_clean_state_guards "$root" || return 91
      print -r -- "$1: $(( ${#reply[@]} / 3 )) records, remainder $(( ${#reply[@]} % 3 ))"
      for kind subject value in "${reply[@]}"; do
        if [[ "$kind" == path ]]; then
          print -r -- "$1: path of the $subject: ${value#"$root"/}"
        else
          print -r -- "$1: $kind of the $subject"
        fi
      done
    }
    DEV_BACKUP_DIR="$DEV_OUTSIDE/backups" DEV_REPORT_DIR="-state dir/reports"
    guard_probe below || return 92
    DEV_BACKUP_DIR="" DEV_REPORT_DIR="."
    guard_probe root || return 93
    DEV_BACKUP_DIR=".." DEV_REPORT_DIR="missing/reports/"
    guard_probe absent
  '

  [ "$status" -eq 0 ]
  [[ "$output" == *"below: 3 records, remainder 0"* ]]
  [[ "$output" == *"below: path of the report directory (DEV_REPORT_DIR): -state dir/reports"* ]]
  [[ "$output" == *"below: directory of the report directory (DEV_REPORT_DIR)"* ]]
  [[ "$output" == *"below: parent of the report directory (DEV_REPORT_DIR)"* ]]
  [[ "$output" != *"backup directory"* ]]
  [[ "$output" == *"root: 0 records, remainder 0"* ]]
  [[ "$output" == *"absent: 1 records, remainder 0"* ]]
  [[ "$output" == *"absent: path of the report directory (DEV_REPORT_DIR): missing/reports"* ]]
}

@test "dev cleanup revalidation: a state directory spelled in another letter case is still protected" {
  mkdir -p "$DEV_PROJECT/build/recovery"
  [[ -d "$DEV_PROJECT/BUILD/recovery" ]] \
    || skip "needs a case-insensitive filesystem"
  export DEV_BACKUP_DIR=BUILD/recovery
  printf 'backup\n' > "$DEV_PROJECT/build/recovery/pyproject.bak"

  run run_zsh 'cd "$DEV_PROJECT" && dev-clean-py --yes'

  [ "$(cat "$DEV_PROJECT/build/recovery/pyproject.bak")" = backup ]
  [ "$status" -eq 0 ]
  [[ "$output" == *"Skipping a target that contains the backup directory (DEV_BACKUP_DIR): build"* ]]
}

@test "dev cleanup revalidation: a state directory moved into a planned target during confirmation blocks its removal" {
  export DEV_BACKUP_DIR=recovery
  mkdir -p "$DEV_PROJECT/recovery" "$DEV_PROJECT/build/lib"
  printf 'backup\n' > "$DEV_PROJECT/recovery/pyproject.bak"

  run run_zsh '
    cd "$DEV_PROJECT" || return 90
    _dev_confirm_outcome() {
      command mv recovery build/recovery || return 91
      command ln -s build/recovery recovery || return 92
      REPLY=confirmed
    }
    dev-clean-py
  '

  [ "$(cat "$DEV_PROJECT/build/recovery/pyproject.bak")" = backup ]
  [ "$status" -eq 1 ]
  [ -d "$DEV_PROJECT/build/lib" ]
  printf '%s\n' "$output" | grep -Eq \
    '^  1 +✘ blocked +~/project/build +contains the backup directory \(DEV_BACKUP_DIR\)$'
}

@test "dev cleanup revalidation: a frozen target that contains a state directory is refused before removal" {
  export DEV_BACKUP_DIR=build/recovery
  mkdir -p "$DEV_PROJECT/build/recovery"
  printf 'backup\n' > "$DEV_PROJECT/build/recovery/pyproject.bak"

  run run_zsh '
    cd "$DEV_PROJECT" || return 90
    cleanup_apply_probe() {
      local -a reply=() root_record=() target_record=()
      _dev_clean_capture_root || return 91
      root_record=("${reply[@]}")
      _dev_clean_lstat build || return 92
      target_record=(build "${reply[@]}")
      _dev_clean_apply "${root_record[@]}" "${target_record[@]}"
    }
    cleanup_apply_probe
  '

  [ "$(cat "$DEV_PROJECT/build/recovery/pyproject.bak")" = backup ]
  [ "$status" -eq 1 ]
  printf '%s\n' "$output" | grep -Eq \
    '^  1 +✘ blocked +~/project/build +contains the backup directory \(DEV_BACKUP_DIR\)$'
  [[ "$output" == *"Cleanup failed: 1 of 1 target failed."* ]]
}

# --- Protected file names -----------------------------------------------------

@test "dev cleanup revalidation: a DuckDB file matching the coverage pattern is kept" {
  printf 'database\n' > "$DEV_PROJECT/.coverage.analytics.duckdb"
  printf 'wal\n' > "$DEV_PROJECT/.coverage.analytics.duckdb.wal"
  printf 'coverage\n' > "$DEV_PROJECT/.coverage"
  printf 'parallel\n' > "$DEV_PROJECT/.coverage.worker"

  run run_zsh 'cd "$DEV_PROJECT" && dev-clean-py --yes'

  [ "$(cat "$DEV_PROJECT/.coverage.analytics.duckdb")" = database ]
  [ "$(cat "$DEV_PROJECT/.coverage.analytics.duckdb.wal")" = wal ]
  [ "$status" -eq 0 ]
  [ ! -e "$DEV_PROJECT/.coverage" ]
  [ ! -e "$DEV_PROJECT/.coverage.worker" ]
  [[ "$output" == *"Skipping a target that is DuckDB data: .coverage.analytics.duckdb"* ]]
  [[ "$output" == *"Cleanup completed: 2 targets removed."* ]]
}

@test "dev cleanup revalidation: no file pattern plans a DuckDB name" {
  mkdir -p "$DEV_PROJECT/pkg" "$DEV_PROJECT/infra"
  : > "$DEV_PROJECT/pkg/model.duckdb.pyc"
  : > "$DEV_PROJECT/pkg/duckdb_temp_block.pyo"
  : > "$DEV_PROJECT/infra/state.duckdb.tfstate.backup"
  : > "$DEV_PROJECT/infra/crash.duckdb.log"
  : > "$DEV_PROJECT/infra/reviewed.tfplan"

  run run_zsh 'cd "$DEV_PROJECT" && dev-clean-all --dry-run'

  [ "$status" -eq 0 ]
  [[ "$output" == *"Dry run: 1 target planned; nothing was removed."* ]]
  printf '%s\n' "$output" | grep -Eq '^  1 +file +~/project/infra/reviewed[.]tfplan$'
  [[ "$output" != *"~/project/pkg/"* ]]
  [[ "$output" != *"~/project/infra/state"* ]]
  [[ "$output" != *"~/project/infra/crash"* ]]
}

@test "dev cleanup revalidation: the protected-name rule covers file targets and fails closed on malformed guards" {
  run run_zsh '
    cd "$DEV_PROJECT" || return 90
    name_probe() {
      local REPLY="" object_type="$1" name verdict
      shift
      for name in "$@"; do
        verdict=removable
        _dev_clean_protected_reason "${PWD:A}" "$name" "$object_type" \
          && verdict="$REPLY"
        print -r -- "$object_type ${(q+)name}: $verdict"
      done
    }
    name_probe file .coverage.analytics.duckdb pkg/dev.duckdb.wal \
      "tmp dir/duckdb_temp_storage-0.tmp" pkg/-model.duckdb.pyc \
      .coverage.worker pkg/duckdb.pyc
    name_probe directory build.duckdb.egg-info
    malformed_probe() {
      local REPLY=""
      _dev_clean_protected_reason "${PWD:A}" pkg/__pycache__ directory path one \
        || return 91
      print -r -- "malformed: $REPLY"
    }
    malformed_probe
  '

  [ "$status" -eq 0 ]
  [[ "$output" == *"file .coverage.analytics.duckdb: is DuckDB data"* ]]
  [[ "$output" == *"file pkg/dev.duckdb.wal: is DuckDB data"* ]]
  [[ "$output" == *"file 'tmp dir/duckdb_temp_storage-0.tmp': is DuckDB data"* ]]
  [[ "$output" == *"file pkg/-model.duckdb.pyc: is DuckDB data"* ]]
  [[ "$output" == *"file .coverage.worker: removable"* ]]
  [[ "$output" == *"file pkg/duckdb.pyc: removable"* ]]
  [[ "$output" == *"directory build.duckdb.egg-info: removable"* ]]
  [[ "$output" == *"malformed: could not be completely checked for protected data"* ]]
}

@test "dev cleanup revalidation: a frozen DuckDB file is refused before removal" {
  printf 'database\n' > "$DEV_PROJECT/.coverage.analytics.duckdb"

  run run_zsh '
    cd "$DEV_PROJECT" || return 90
    cleanup_apply_probe() {
      local -a reply=() root_record=() target_record=()
      _dev_clean_capture_root || return 91
      root_record=("${reply[@]}")
      _dev_clean_lstat .coverage.analytics.duckdb || return 92
      target_record=(.coverage.analytics.duckdb "${reply[@]}")
      _dev_clean_apply "${root_record[@]}" "${target_record[@]}"
    }
    cleanup_apply_probe
  '

  [ "$(cat "$DEV_PROJECT/.coverage.analytics.duckdb")" = database ]
  [ "$status" -eq 1 ]
  printf '%s\n' "$output" | grep -Eq \
    '^  1 +✘ blocked +~/project/[.]coverage[.]analytics[.]duckdb +is DuckDB data$'
}

# --- Interrupted removals -----------------------------------------------------

@test "dev cleanup revalidation: an interrupted directory removal stops the cleanup and keeps its status" {
  mkdir -p "$DEV_PROJECT/__pycache__"
  printf 'stale\n' > "$DEV_PROJECT/stale.pyo"
  dev_revalidation_interrupting_rm 1 143

  run run_zsh 'cd "$DEV_PROJECT" && dev-clean-py --yes'
  "$REAL_RM" -f -- "$TEST_MOCK_BIN/rm"

  [ "$(cat "$DEV_RM_LOG")" = '-rf -- __pycache__' ]
  [ -d "$DEV_PROJECT/__pycache__" ]
  [ "$(cat "$DEV_PROJECT/stale.pyo")" = stale ]
  [ "$status" -eq 143 ]
  printf '%s\n' "$output" | grep -Eq \
    '^  1 +✘ interrupted +~/project/__pycache__ +status 143$'
  printf '%s\n' "$output" | grep -Eq \
    '^  2 +– not run +~/project/stale[.]pyo +cleanup stopped before this target$'
  [[ "$output" == *"1 target not run."* ]]
  [[ "$output" == *"Cleanup interrupted (status 143): 0 targets removed."* ]]
}

@test "dev cleanup revalidation: an interrupted file removal reports the later targets as not run" {
  printf 'one\n' > "$DEV_PROJECT/one.pyc"
  printf 'two\n' > "$DEV_PROJECT/two.pyc"
  printf 'three\n' > "$DEV_PROJECT/three.pyc"
  dev_revalidation_interrupting_rm 2 130

  run run_zsh 'cd "$DEV_PROJECT" && dev-clean-py --yes'
  "$REAL_RM" -f -- "$TEST_MOCK_BIN/rm"

  [ "$(wc -l < "$DEV_RM_LOG")" -eq 2 ]
  [ "$(find "$DEV_PROJECT" -maxdepth 1 -type f -name '*.pyc' | wc -l)" -eq 2 ]
  [ "$status" -eq 130 ]
  printf '%s\n' "$output" | grep -Eq \
    '^  1 +✔ done +~/project/[a-z]+[.]pyc +removed$'
  printf '%s\n' "$output" | grep -Eq \
    '^  2 +✘ interrupted +~/project/[a-z]+[.]pyc +status 130$'
  printf '%s\n' "$output" | grep -Eq \
    '^  3 +– not run +~/project/[a-z]+[.]pyc +cleanup stopped before this target$'
  [[ "$output" == *"Cleanup interrupted (status 130): 1 target removed."* ]]
}

@test "dev cleanup revalidation: an rm ended by SIGTERM is an interruption, not a failed target" {
  printf 'one\n' > "$DEV_PROJECT/one.pyc"
  printf 'two\n' > "$DEV_PROJECT/two.pyc"
  dev_revalidation_interrupting_rm 1 TERM

  run run_zsh 'cd "$DEV_PROJECT" && dev-clean-py --yes'
  "$REAL_RM" -f -- "$TEST_MOCK_BIN/rm"

  [ "$(wc -l < "$DEV_RM_LOG")" -eq 1 ]
  [ "$(cat "$DEV_PROJECT/one.pyc")" = one ]
  [ "$(cat "$DEV_PROJECT/two.pyc")" = two ]
  [ "$status" -eq 143 ]
  [[ "$output" != *"Could not remove file"* ]]
  [[ "$output" == *"Cleanup interrupted (status 143): 0 targets removed."* ]]
}

@test "dev cleanup revalidation: an ordinary removal failure still continues with the next target" {
  printf 'one\n' > "$DEV_PROJECT/one.pyc"
  printf 'two\n' > "$DEV_PROJECT/two.pyc"
  dev_revalidation_interrupting_rm 1 1

  run run_zsh 'cd "$DEV_PROJECT" && dev-clean-py --yes'
  "$REAL_RM" -f -- "$TEST_MOCK_BIN/rm"

  [ "$(wc -l < "$DEV_RM_LOG")" -eq 2 ]
  [ "$(find "$DEV_PROJECT" -maxdepth 1 -type f -name '*.pyc' | wc -l)" -eq 1 ]
  [ "$status" -eq 1 ]
  [[ "$output" == *"Could not remove file"* ]]
  [[ "$output" == *"Cleanup completed with partial failures: 1 of 2 targets failed."* ]]
}
