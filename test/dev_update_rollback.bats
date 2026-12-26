#!/usr/bin/env bats
# Publication, rollback, state, and report boundaries of the Developer update
# commands. Quoted programs run in the isolated Zsh; each test owns its mocks.
# shellcheck disable=SC2016,SC2030,SC2031

setup() {
  load test_helper
  export DEV_PROJECT="$HOME/project"
  export MOCK_UV_LOG="$HOME/uv.log"
  export REAL_MV REAL_CP REAL_CHMOD
  REAL_MV=$(command -v mv)
  REAL_CP=$(command -v cp)
  REAL_CHMOD=$(command -v chmod)
  mkdir -p "$DEV_PROJECT"
  : > "$MOCK_UV_LOG"
}

teardown() {
  cleanup_sandbox
}

# --- Fixtures ---------------------------------------------------------------

write_dependency_project() {
  cat > "$DEV_PROJECT/pyproject.toml" <<'EOF'
[project]
name = "demo"
dependencies = ["demo>=1.0.0"]
EOF
  chmod 640 "$DEV_PROJECT/pyproject.toml"
  cp "$DEV_PROJECT/pyproject.toml" "$HOME/original.pyproject"
}

# Logs every call; MOCK_LOCK_STATUS and MOCK_SYNC_STATUS select the statuses.
write_uv_mock() {
  cat > "$TEST_MOCK_BIN/uv" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$MOCK_UV_LOG"
case "${1:-}" in
  lock) exit "${MOCK_LOCK_STATUS:-0}" ;;
  sync) exit "${MOCK_SYNC_STATUS:-0}" ;;
esac
exit 0
EOF
  chmod +x "$TEST_MOCK_BIN/uv"
}

write_fixed_date_mock() {
  cat > "$TEST_MOCK_BIN/date" <<'EOF'
#!/usr/bin/env bash
case "${1:-}" in
  +%Y%m%d_%H%M%S) printf '%s\n' '20260725_120000' ;;
  *) printf '%s\n' '2026-07-25 12:00:00' ;;
esac
EOF
  chmod +x "$TEST_MOCK_BIN/date"
}

# Records the rename that publishes a staged file: only that rename moves a
# name with the same-directory staging suffix.
write_publication_marker_mv() {
  export PUBLISH_MARKER="$HOME/publication.marker"
  cat > "$TEST_MOCK_BIN/mv" <<'EOF'
#!/usr/bin/env bash
"$REAL_MV" "$@" || exit $?
for argument in "$@"; do
  case "$argument" in
    *.zdx-publish.*) : > "$PUBLISH_MARKER" ;;
  esac
done
exit 0
EOF
  "$REAL_CHMOD" +x "$TEST_MOCK_BIN/mv"
}

# A Zsh fragment: once TEST_LIVE_FILE has been published, reading it fails as
# an I/O error would, either once (VERIFY_FAILURE=once) or on every read.
published_read_failure() {
  cat <<'ZSH'
    functions[_test_file_fingerprint]="$functions[_dev_update_file_fingerprint]"
    _dev_update_file_fingerprint() {
      if [[ "$1" == "$TEST_LIVE_FILE" && -e "$PUBLISH_MARKER" \
        && ( "$VERIFY_FAILURE" == always || ! -e "$PUBLISH_MARKER.seen" ) ]]; then
        : > "$PUBLISH_MARKER.seen"
        REPLY=""
        return 1
      fi
      _test_file_fingerprint "$@"
    }
ZSH
}

# One workflow whose only action has a newer release in its major version.
write_actions_project() {
  export ACTIONS_TAGS="$HOME/tags"
  export REAL_GIT
  REAL_GIT=$(command -v git)
  mkdir -p "$DEV_PROJECT/.github/workflows" "$ACTIONS_TAGS"
  {
    printf '%040d\trefs/tags/1.2.0\n' 1200
    printf '%040d\trefs/tags/1.3.0\n' 1300
  } > "$ACTIONS_TAGS/owner2__tool"
  cat > "$TEST_MOCK_BIN/git" <<'EOF'
#!/usr/bin/env bash
last=""
for arg in "$@"; do last="$arg"; done
case " $* " in
  *" ls-remote "*)
    name="${last#https://github.com/}"
    cat "$ACTIONS_TAGS/${name//\//__}"
    exit $?
    ;;
esac
exec "$REAL_GIT" "$@"
EOF
  chmod +x "$TEST_MOCK_BIN/git"
  printf 'jobs:\n  a:\n    steps:\n      - uses: owner2/tool@1.2.0\n' \
    > "$DEV_PROJECT/.github/workflows/ci.yml"
}

# Runs a Zsh program in the project. PyPI answers 2.0.0 for every package, and
# gh and the workflow validators are hidden so host tools never take part.
run_update() {
  run_zsh '
    source "$ZSH_CUSTOM/functions/dev-menu.zsh"
    cd "$DEV_PROJECT"
    _dev_pypi_check_connectivity() { return 0; }
    _dev_pypi_prefetch() { return 0; }
    _dev_pypi_latest() { print -r -- "${MOCK_LATEST_VERSION:-2.0.0}"; }
    _dev_spinner_start() { return 0; }
    _dev_spinner_stop() { return 0; }
    functions[_test_have_command]="$functions[_dev_have_command]"
    _dev_have_command() {
      [[ " gh actionlint zizmor " == *" ${1:-} "* ]] && return 1
      _test_have_command "$@"
    }
    update_deps_with_outcome() {
      dev-update-deps "$@"
      local -i update_status=$?
      print -u2 -r -- "DEPS_OUTCOME:$_DEV_UPDATE_DEPS_OUTCOME"
      return $update_status
    }
  '"$1"
}

assert_original_pyproject() {
  cmp "$HOME/original.pyproject" "$DEV_PROJECT/pyproject.toml"
  [ "$(file_mode "$DEV_PROJECT/pyproject.toml")" = 640 ]
}

# The path of the private original that a refused rollback kept, read from
# its retention line in $output; empty when nothing was retained.
retained_original() {
  printf '%s\n' "$output" | sed -n 's/^.*Original snapshot retained: //p'
}

# --- Rollback against a concurrent editor ------------------------------------

@test "dev update rollback: control: a failed lock restores the unchanged published file" {
  write_dependency_project
  write_uv_mock
  export MOCK_LOCK_STATUS=42

  run run_update 'update_deps_with_outcome --yes'

  [ "$status" -eq 1 ]
  assert_original_pyproject
  [[ "$output" == *"restored from the exact invocation backup"* ]]
  [[ "$output" == *"DEPS_OUTCOME:restored"* ]]
  [[ "$output" != *"retained for manual recovery"* ]]
  [ "$(cat "$MOCK_UV_LOG")" = "lock --upgrade-package demo" ]
}

@test "dev update rollback: an editor save after the applied-file check is never overwritten" {
  write_dependency_project
  write_uv_mock
  export MOCK_LOCK_STATUS=42

  run run_update '
    functions[_test_restore_pyproject]="$functions[_dev_restore_pyproject]"
    _dev_restore_pyproject() {
      # The editor saves after the transaction verified the file it published
      # and before the restore helper inspects the destination.
      print -r -- "# saved by an editor" >> pyproject.toml || return 91
      _test_restore_pyproject "$@"
    }
    update_deps_with_outcome --yes
  '

  [ "$status" -eq 1 ]
  grep -Fxq '# saved by an editor' "$DEV_PROJECT/pyproject.toml"
  grep -Fq 'demo>=2.0.0' "$DEV_PROJECT/pyproject.toml"
  [[ "$output" == *"pyproject.toml changed after publication"* ]]
  [[ "$output" == *"rollback also failed"* ]]
  [[ "$output" == *"DEPS_OUTCOME:inconsistent"* ]]
  [[ "$output" != *"restored from the exact invocation backup"* ]]
  # The refused rollback leaves no staging file behind.
  [ -z "$(find "$DEV_PROJECT" -maxdepth 1 -name '.pyproject.toml.rollback.*' -print -quit)" ]
}

@test "dev update rollback: an editor save during the last staging step is never overwritten" {
  write_dependency_project
  write_uv_mock
  export MOCK_LOCK_STATUS=42
  # The rollback copy receives its mode as its last staging step, after the
  # checks that opened the restore; the editor saves at that moment.
  cat > "$TEST_MOCK_BIN/chmod" <<'EOF'
#!/usr/bin/env bash
last_argument=""
for argument in "$@"; do last_argument="$argument"; done
case "$last_argument" in
  */.pyproject.toml.rollback.*)
    printf '# saved by an editor\n' >> "$DEV_PROJECT/pyproject.toml"
    ;;
esac
exec "$REAL_CHMOD" "$@"
EOF
  "$REAL_CHMOD" +x "$TEST_MOCK_BIN/chmod"

  run run_update 'update_deps_with_outcome --yes'

  [ "$status" -eq 1 ]
  grep -Fxq '# saved by an editor' "$DEV_PROJECT/pyproject.toml"
  grep -Fq 'demo>=2.0.0' "$DEV_PROJECT/pyproject.toml"
  [[ "$output" == *"pyproject.toml changed after publication"* ]]
  [[ "$output" == *"rollback also failed"* ]]
  [[ "$output" == *"DEPS_OUTCOME:inconsistent"* ]]
  [ -z "$(find "$DEV_PROJECT" -maxdepth 1 -name '.pyproject.toml.rollback.*' -print -quit)" ]
}

# --- Rollback after a concurrent update pruned the backup --------------------

@test "dev update rollback: a backup pruned by a concurrent update still restores the original" {
  write_dependency_project
  write_uv_mock
  export MOCK_LOCK_STATUS=42

  run run_update '
    DEV_BACKUP_RETENTION=1
    functions[_test_run_captured]="$functions[_dev_run_captured]"
    _dev_run_captured() {
      if [[ "$1" == "uv lock"* ]]; then
        # A second update of this project takes its own backup while the first
        # one is locking; retention 1 prunes the first recovery copy.
        ( _dev_backup_pyproject ) 2>/dev/null || return 92
      fi
      _test_run_captured "$@"
    }
    update_deps_with_outcome --yes
  '

  [ "$status" -eq 1 ]
  assert_original_pyproject
  [[ "$output" == *"DEPS_OUTCOME:restored"* ]]
  [[ "$output" == *"private original"* ]]
  [[ "$output" != *"rollback also failed"* ]]
  [[ "$output" != *"restored from the exact invocation backup"* ]]
  # Only the concurrent update's copy of the published file remains.
  [ "$(find "$DEV_PROJECT/.dev-suite-backups" -type f -name '*.bak' \
    | wc -l)" -eq 1 ]
  grep -Fq 'demo>=2.0.0' \
    "$DEV_PROJECT"/.dev-suite-backups/.v2-pyproject.toml.*.bak
}

@test "dev update rollback: a refused rollback whose backup was pruned keeps the private original" {
  write_dependency_project
  write_uv_mock
  export MOCK_LOCK_STATUS=42

  run run_update '
    DEV_BACKUP_RETENTION=1
    functions[_test_run_captured]="$functions[_dev_run_captured]"
    _dev_run_captured() {
      if [[ "$1" == "uv lock"* ]]; then
        # While the lock runs, a concurrent update prunes the recovery copy
        # and an editor saves the published file.
        ( _dev_backup_pyproject ) 2>/dev/null || return 92
        print -r -- "# saved by an editor" >> pyproject.toml || return 93
      fi
      _test_run_captured "$@"
    }
    update_deps_with_outcome --yes
  '

  [ "$status" -eq 1 ]
  grep -Fxq '# saved by an editor' "$DEV_PROJECT/pyproject.toml"
  [[ "$output" == *"pyproject.toml changed after publication"* ]]
  [[ "$output" == *"rollback also failed"* ]]
  [[ "$output" == *"DEPS_OUTCOME:inconsistent"* ]]
  # The pruned backup is not offered; the private original is kept instead.
  [[ "$output" != *"Recovery backup: "* ]]
  local retained
  retained=$(retained_original)
  [ -n "$retained" ]
  cmp "$HOME/original.pyproject" "$retained"
  [[ "$output" == *"The private update workspace was retained for manual recovery: ${retained%/*}"* ]]
}

@test "dev update rollback: a refused rollback whose backup changed keeps the private original" {
  write_dependency_project
  write_uv_mock
  export MOCK_LOCK_STATUS=42

  run run_update '
    functions[_test_run_captured]="$functions[_dev_run_captured]"
    _dev_run_captured() {
      if [[ "$1" == "uv lock"* ]]; then
        # Another program rewrites the recovery copy while the lock runs.
        print -r -- "# rewritten" >> "$_DEV_LAST_BACKUP_FILE" || return 94
      fi
      _test_run_captured "$@"
    }
    update_deps_with_outcome --yes
  '

  [ "$status" -eq 1 ]
  grep -Fq 'demo>=2.0.0' "$DEV_PROJECT/pyproject.toml"
  [[ "$output" == *"backup changed after creation"* ]]
  [[ "$output" == *"rollback also failed"* ]]
  [[ "$output" == *"DEPS_OUTCOME:inconsistent"* ]]
  # The rewritten copy is no way back, so the exact original is kept.
  local retained
  retained=$(retained_original)
  [ -n "$retained" ]
  cmp "$HOME/original.pyproject" "$retained"
  [[ "$output" == *"The private update workspace was retained for manual recovery: ${retained%/*}"* ]]
}

# --- Publication that cannot be verified -------------------------------------

@test "dev update rollback: a replacement with identical bytes and mode never becomes the published identity" {
  write_dependency_project
  write_uv_mock
  write_publication_marker_mv
  export MOCK_LOCK_STATUS=42

  run run_update '
    functions[_test_file_fingerprint]="$functions[_dev_update_file_fingerprint]"
    _dev_update_file_fingerprint() {
      if [[ "$1" == "${PWD:A}/pyproject.toml" && -e "$PUBLISH_MARKER" \
        && ! -e "$PUBLISH_MARKER.seen" ]]; then
        "$REAL_CP" -p -- "$1" "$HOME/editor-save" || return 1
        "$REAL_MV" -f -- "$HOME/editor-save" "$1" || return 1
        : > "$PUBLISH_MARKER.seen"
      fi
      _test_file_fingerprint "$@"
    }
    update_deps_with_outcome --yes
  '

  [ "$status" -eq 1 ]
  [ -e "$PUBLISH_MARKER.seen" ]
  grep -Fq 'demo>=2.0.0' "$DEV_PROJECT/pyproject.toml"
  [ "$(file_mode "$DEV_PROJECT/pyproject.toml")" = 640 ]
  [ ! -s "$MOCK_UV_LOG" ]
  [[ "$output" == *"DEPS_OUTCOME:inconsistent"* ]]
  cmp "$HOME/original.pyproject" \
    "$DEV_PROJECT"/.dev-suite-backups/.v2-pyproject.toml.*.bak
}

@test "dev update rollback: a published plan whose verification read fails is rolled back" {
  write_dependency_project
  write_uv_mock
  write_publication_marker_mv
  export VERIFY_FAILURE=once

  run run_update "$(published_read_failure)"'
    typeset -g TEST_LIVE_FILE="${PWD:A}/pyproject.toml"
    update_deps_with_outcome --yes
  '

  [ "$status" -eq 1 ]
  [ -e "$PUBLISH_MARKER.seen" ]
  assert_original_pyproject
  [[ "$output" == *"DEPS_OUTCOME:restored"* ]]
  [[ "$output" != *"synchronized the environment"* ]]
  # Neither the lock nor the sync ran on the unverified file.
  [ ! -s "$MOCK_UV_LOG" ]
}

@test "dev update rollback: an unverifiable published plan is reported as inconsistent" {
  write_dependency_project
  write_uv_mock
  write_publication_marker_mv
  export VERIFY_FAILURE=always

  run run_update "$(published_read_failure)"'
    typeset -g TEST_LIVE_FILE="${PWD:A}/pyproject.toml"
    update_deps_with_outcome --yes
  '

  [ "$status" -eq 1 ]
  [ -e "$PUBLISH_MARKER.seen" ]
  # The staged plan is in place and nothing could prove a safe restore.
  grep -Fq 'demo>=2.0.0' "$DEV_PROJECT/pyproject.toml"
  [[ "$output" == *"rollback also failed"* ]]
  [[ "$output" == *"DEPS_OUTCOME:inconsistent"* ]]
  [ ! -s "$MOCK_UV_LOG" ]
  # The recovery copy of the original is named and survives for a manual
  # restore, so the private workspace is not kept.
  [[ "$output" == *"Recovery backup: "*".v2-pyproject.toml."* ]]
  [[ "$output" != *"retained for manual recovery"* ]]
  cmp "$HOME/original.pyproject" \
    "$DEV_PROJECT"/.dev-suite-backups/.v2-pyproject.toml.*.bak
}

@test "dev update rollback: a workflow published without verification is restored" {
  write_actions_project
  write_publication_marker_mv
  export VERIFY_FAILURE=once
  local workflow="$DEV_PROJECT/.github/workflows/ci.yml" before
  before=$(sha256_file "$workflow")

  run run_update "$(published_read_failure)"'
    typeset -g TEST_LIVE_FILE="${PWD:A}/.github/workflows/ci.yml"
    _dev_step_exec dev-update-actions --yes
    local -i update_status=$?
    print -u2 -r -- "STEP:${reply[1]}:${reply[2]}"
    return $update_status
  '

  [ "$status" -eq 1 ]
  [ -e "$PUBLISH_MARKER.seen" ]
  [ "$(sha256_file "$workflow")" = "$before" ]
  [[ "$output" == *"Restored workflows/ci.yml."* ]]
  [[ "$output" == *"STEP:failed:publication failed; files restored"* ]]
}

@test "dev update rollback: an unverifiable published workflow reports an incomplete rollback" {
  write_actions_project
  write_publication_marker_mv
  export VERIFY_FAILURE=always
  local workflow="$DEV_PROJECT/.github/workflows/ci.yml"

  run run_update "$(published_read_failure)"'
    typeset -g TEST_LIVE_FILE="${PWD:A}/.github/workflows/ci.yml"
    _dev_step_exec dev-update-actions --yes
    local -i update_status=$?
    print -u2 -r -- "STEP:${reply[1]}:${reply[2]}"
    return $update_status
  '

  [ "$status" -eq 1 ]
  [ -e "$PUBLISH_MARKER.seen" ]
  # The staged workflow is in place, so the result must not claim a restore.
  grep -Fq "owner2/tool@$(printf '%040d' 1300)" "$workflow"
  [[ "$output" == *"Could not restore .github/workflows/ci.yml."* ]]
  [[ "$output" == *"Recovery backup: "*".v2-%2Egithub%2Fworkflows%2Fci.yml."* ]]
  [[ "$output" == *"STEP:failed:publication failed; rollback incomplete"* ]]
  [[ "$output" != *"files restored"* ]]
}

# --- Interruption statuses of child tools ------------------------------------

@test "dev update rollback: dev-update-lock keeps the interruption status of its lock and sync" {
  write_dependency_project
  printf 'version = 1\n' > "$DEV_PROJECT/uv.lock"
  write_uv_mock

  export MOCK_LOCK_STATUS=130
  run run_update 'dev-update-lock'
  [ "$status" -eq 130 ]
  [ "$(cat "$MOCK_UV_LOG")" = "lock --upgrade" ]

  : > "$MOCK_UV_LOG"
  export MOCK_LOCK_STATUS=0 MOCK_SYNC_STATUS=143
  run run_update 'dev-update-lock'
  [ "$status" -eq 143 ]
  [ "$(cat "$MOCK_UV_LOG")" = $'lock --upgrade\nsync --all-groups' ]

  # An ordinary failure keeps its operational status.
  : > "$MOCK_UV_LOG"
  export MOCK_LOCK_STATUS=42 MOCK_SYNC_STATUS=0
  run run_update 'dev-update-lock'
  [ "$status" -eq 1 ]
  [[ "$output" == *"Lock failed."* ]]
  [ "$(cat "$MOCK_UV_LOG")" = "lock --upgrade" ]
}

@test "dev update rollback: a dependency lock child that returns an interruption rolls back and keeps it" {
  write_dependency_project
  write_uv_mock
  export MOCK_LOCK_STATUS=130

  run run_update 'update_deps_with_outcome --yes'

  [ "$status" -eq 130 ]
  assert_original_pyproject
  [[ "$output" == *"Interrupted — attempting an exact pyproject.toml rollback."* ]]
  [[ "$output" == *"DEPS_OUTCOME:restored"* ]]
  [ "$(cat "$MOCK_UV_LOG")" = "lock --upgrade-package demo" ]
}

@test "dev update rollback: a dependency sync child that returns an interruption keeps it" {
  write_dependency_project
  write_uv_mock
  export MOCK_SYNC_STATUS=143

  run run_update 'update_deps_with_outcome --yes'

  [ "$status" -eq 143 ]
  grep -Fq 'demo>=2.0.0' "$DEV_PROJECT/pyproject.toml"
  [[ "$output" == *"Sync interrupted after "*"the environment may be partial"* ]]
  [[ "$output" != *"Sync failed"* ]]
  [[ "$output" == *"DEPS_OUTCOME:locked"* ]]
  [[ "$output" != *"synchronized the environment"* ]]
}

@test "dev update rollback: an interrupted lockfile refresh stops full maintenance" {
  write_dependency_project
  printf 'version = 1\n' > "$DEV_PROJECT/uv.lock"
  write_uv_mock
  export MOCK_LOCK_STATUS=130

  run run_update '
    _dev_delegate_sys() { print -u2 -r -- "STEP:toolchain"; }
    dev-update-deps() { print -u2 -r -- "STEP:deps"; }
    dev-update-precommit() { print -u2 -r -- "STEP:precommit"; }
    dev-update-terraform() { return 0; }
    dev-update-tflint() { return 0; }
    dev-clean-all() { print -u2 -r -- "STEP:clean"; }
    dev-update-all --yes
  '

  [ "$status" -eq 130 ]
  [[ "$output" == *"STEP:toolchain"* ]]
  [[ "$output" == *"STEP:deps"* ]]
  [[ "$output" != *"STEP:clean"* ]]
  [[ "$output" == *"Full maintenance was interrupted (status 130); later steps did not run."* ]]
  printf '%s\n' "$output" | grep -Eq '^  Project cleanup +– not run'
  [ "$(cat "$MOCK_UV_LOG")" = "lock --upgrade" ]
}

# --- Exact-destination state publication -------------------------------------

@test "dev update rollback: a directory at the intended backup name is a collision" {
  write_dependency_project
  write_fixed_date_mock
  local backup_dir="$DEV_PROJECT/.dev-suite-backups"
  local occupied="$backup_dir/.v2-pyproject.toml.20260725_120000.bak"
  mkdir -m 700 "$backup_dir"
  mkdir "$occupied"

  run run_update '
    _dev_backup_pyproject || return 91
    print -u2 -r -- "BACKUP:$_DEV_LAST_BACKUP_FILE"
  '

  [ "$status" -eq 0 ]
  local published="$backup_dir/.v2-pyproject.toml.20260725_120000.1.bak"
  [[ "$output" == *"BACKUP:$published"* ]]
  [ -f "$published" ]
  [ ! -L "$published" ]
  cmp "$HOME/original.pyproject" "$published"
  [ "$(file_mode "$published")" = 600 ]
  [ "$(file_links "$published")" = 1 ]
  # Nothing was linked into the directory that holds the name, and no
  # temporary is left beside it.
  [ -d "$occupied" ]
  [ -z "$(find "$occupied" -mindepth 1 -print -quit)" ]
  [ "$(find "$backup_dir" -mindepth 1 -maxdepth 1 ! -name .gitignore \
    | wc -l)" -eq 2 ]
}

@test "dev update rollback: a directory at the intended report name is a collision" {
  write_dependency_project
  write_fixed_date_mock
  local report_dir="$DEV_PROJECT/dev-suite-reports"
  local occupied="$report_dir/20260725_120000_health.md"
  mkdir -m 700 "$report_dir"
  mkdir "$occupied"

  run run_update '
    _dev_report_init "Health"
    _dev_report_line "body line"
    _dev_report_save health.md
  '

  [ "$status" -eq 0 ]
  local published="$report_dir/20260725_120000.1_health.md"
  [[ "$output" == *"Report saved: $published"* ]]
  [ -f "$published" ]
  [ ! -L "$published" ]
  grep -Fxq 'body line' "$published"
  [ "$(file_mode "$published")" = 600 ]
  [ "$(file_links "$published")" = 1 ]
  [ -d "$occupied" ]
  [ -z "$(find "$occupied" -mindepth 1 -print -quit)" ]
  [ "$(find "$report_dir" -mindepth 1 -maxdepth 1 ! -name .gitignore \
    | wc -l)" -eq 2 ]
}

# --- Bounded, non-blocking project reads -------------------------------------

@test "dev update rollback: an oversized pyproject.toml is refused before any snapshot" {
  write_uv_mock
  make_sized_file "$DEV_PROJECT/pyproject.toml" 2097153
  export COPY_LOG="$HOME/copy.log"
  : > "$COPY_LOG"
  cat > "$TEST_MOCK_BIN/cp" <<'EOF'
#!/usr/bin/env bash
printf 'cp:%s\n' "$*" >> "$COPY_LOG"
exec "$REAL_CP" "$@"
EOF
  chmod +x "$TEST_MOCK_BIN/cp"

  run run_update 'dev-update-deps --dry-run'

  [ "$status" -eq 1 ]
  [[ "$output" == *"Refusing to parse a pyproject.toml larger than 2 MiB."* ]]
  # The limit applies to the first read: no private snapshot was copied.
  [ ! -s "$COPY_LOG" ]
  [ ! -s "$MOCK_UV_LOG" ]
}

@test "dev update rollback: a bounded fingerprint stops at its limit" {
  make_sized_file "$HOME/at-limit" 4096
  make_sized_file "$HOME/above-limit" 4097

  run run_update '
    _dev_update_file_fingerprint "$HOME/at-limit" || return 91
    local unbounded="$REPLY"
    _dev_update_file_fingerprint "$HOME/at-limit" 4096 || return 92
    [[ -n "$REPLY" && "$REPLY" == "$unbounded" ]] || return 93

    _dev_update_file_fingerprint "$HOME/above-limit" 4096
    local -i bounded_status=$?
    (( bounded_status == 4 )) || return 94
    [[ -z "$REPLY" ]] || return 95
    _dev_update_file_fingerprint "$HOME/above-limit" || return 96
    [[ -n "$REPLY" ]]
  '

  [ "$status" -eq 0 ]
}

@test "dev update rollback: a fingerprint never blocks on a FIFO" {
  mkfifo "$HOME/pipe"

  run run_update '
    local done_marker="$HOME/fingerprint.done"
    {
      _dev_update_file_fingerprint "$HOME/pipe"
      print -r -- "status=$?" > "$done_marker"
    } &
    local -i reader_pid=$! waited=0 release_fd=-1
    while [[ ! -s "$done_marker" ]] && (( waited < 100 )); do
      command sleep 0.1
      (( ++waited ))
    done
    if [[ ! -s "$done_marker" ]]; then
      # Attach a writer so the blocked open returns and the reader can exit.
      exec {release_fd}<>"$HOME/pipe"
      wait $reader_pid
      exec {release_fd}>&-
      print -u2 -r -- "FINGERPRINT_BLOCKED"
      return 97
    fi
    wait $reader_pid
    [[ "$(<"$done_marker")" == "status=1" ]]
  '

  [[ "$output" != *"FINGERPRINT_BLOCKED"* ]]
  [ "$status" -eq 0 ]
}

# --- Results that match their evidence ---------------------------------------

@test "dev update rollback: a lock refresh without version evidence makes no update claim" {
  write_dependency_project
  # The lockfile cannot be parsed, so no locked version can be compared.
  printf 'this is not a lockfile = = =\n' > "$DEV_PROJECT/uv.lock"
  write_uv_mock

  run run_update '
    _dev_step_exec dev-update-lock
    local -i update_status=$?
    print -u2 -r -- "STEP:${reply[1]}:${reply[2]}"
    return $update_status
  '
  [ "$status" -eq 0 ]
  [[ "$output" == *"STEP:done:locked versions not compared"* ]]

  run run_update 'dev-update-lock'
  [ "$status" -eq 0 ]
  [[ "$output" == *"the locked versions could not be compared"* ]]
  [[ "$output" != *"uv.lock updated"* ]]
  [[ "$output" != *"already current"* ]]
}

@test "dev update rollback: a dry run does not call filtered specifiers current" {
  write_dependency_project
  write_uv_mock
  export MOCK_LATEST_VERSION=1.1.0

  run run_update 'dev-update-deps --dry-run --major-only'

  [ "$status" -eq 0 ]
  [[ "$output" == *"minor bump (filtered by --major-only)"* ]]
  [[ "$output" == *"No eligible dependency specifier needs updating: 0 packages current, 1 package skipped."* ]]
  [[ "$output" != *"already at their latest versions"* ]]
  assert_original_pyproject
}

@test "dev update rollback: a dry run does not call unqueried specifiers current" {
  write_dependency_project
  write_uv_mock

  run run_update '
    _dev_pypi_latest() { return 1; }
    dev-update-deps --dry-run
  '

  [ "$status" -eq 1 ]
  [[ "$output" == *"1 package could not be queried from PyPI."* ]]
  [[ "$output" != *"already at their latest versions"* ]]
  [[ "$output" != *"No eligible dependency specifier"* ]]
  assert_original_pyproject

  # Inside an aggregate step the failure is the recorded result.
  run run_update '
    _dev_pypi_latest() { return 1; }
    _dev_step_exec dev-update-deps --dry-run
    local -i update_status=$?
    print -u2 -r -- "STEP:${reply[1]}:${reply[2]}"
    return $update_status
  '

  [ "$status" -eq 1 ]
  [[ "$output" == *"STEP:failed:1 package could not be queried"* ]]
}

@test "dev update rollback: control: a dry run with every specifier compared reports current" {
  write_dependency_project
  write_uv_mock
  export MOCK_LATEST_VERSION=1.0.0

  run run_update 'dev-update-deps --dry-run'

  [ "$status" -eq 0 ]
  [[ "$output" == *"All specifiers are already at their latest versions."* ]]
  assert_original_pyproject
}

# --- Caller state ------------------------------------------------------------

@test "dev update rollback: saving a report keeps the caller's regex match state" {
  write_dependency_project

  run run_update '
    [[ "seed-123" =~ "seed-([0-9]+)" ]] || return 90
    local saved_match="$MATCH" saved_group="${match[1]}"
    local -i saved_begin=$MBEGIN saved_end=$MEND

    _dev_report_init "Health"
    _dev_report_save health.md || return 91
    [[ "$MATCH" == "$saved_match" && "${match[1]}" == "$saved_group" ]] \
      || return 92
    (( MBEGIN == saved_begin && MEND == saved_end )) || return 93

    # A refused filename returns before publication and keeps the state too.
    _dev_report_init "Health"
    _dev_report_save "not a report name"
    (( $? == 1 )) || return 94
    [[ "$MATCH" == "$saved_match" && "${match[1]}" == "$saved_group" ]] \
      || return 95
    (( MBEGIN == saved_begin && MEND == saved_end ))
  '

  [ "$status" -eq 0 ]
  [[ "$output" == *"Report saved: "* ]]
  [[ "$output" == *"Invalid report filename: not a report name"* ]]
}
