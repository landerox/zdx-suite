#!/usr/bin/env bats

setup() {
  load test_helper

  export DEV_PROJECT="$HOME/project"
  export DEV_MOVED="$HOME/project-moved"
  export DEV_VICTIM="$HOME/victim"
  mkdir -p "$DEV_PROJECT" "$DEV_VICTIM"

  export REAL_RM REAL_MV REAL_LN
  REAL_RM=$(command -v rm)
  REAL_MV=$(command -v mv)
  REAL_LN=$(command -v ln)
}

teardown() {
  cleanup_sandbox
}

dev_scope_duckdb_cargo() {
  local evidence="$1"
  mkdir -p "$DEV_PROJECT/target/data"
  : > "$DEV_PROJECT/dbt_project.yml"
  : > "$DEV_PROJECT/$evidence"
  printf 'private database\n' > "$DEV_PROJECT/target/data/state.duckdb"
  run run_zsh 'cd "$DEV_PROJECT" && dev-clean-all --yes'
  [ "$status" -eq 0 ]
  [ "$(cat "$DEV_PROJECT/target/data/state.duckdb")" = 'private database' ]
  [[ "$output" != *'~/project/target'* ]]
}

@test "dev cleanup scope: Cargo manifest cannot override DuckDB protection" {
  dev_scope_duckdb_cargo Cargo.toml
}

@test "dev cleanup scope: Cargo cache tag cannot override DuckDB protection" {
  dev_scope_duckdb_cargo target/CACHEDIR.TAG
}

dev_scope_nested_checkout() {
  local nested_path="$1"
  mkdir -p "$DEV_PROJECT/$nested_path/.git"
  printf 'unpublished work\n' > "$DEV_PROJECT/$nested_path/keep.txt"
  run run_zsh 'cd "$DEV_PROJECT" && dev-clean-py --yes'
  [ "$status" -eq 0 ]
  [ "$(cat "$DEV_PROJECT/$nested_path/keep.txt")" = 'unpublished work' ]
  [[ "$output" == *'contains a nested repository'* ]]
}

@test "dev cleanup scope: build vendor checkout survives" { dev_scope_nested_checkout build/vendor/project; }
@test "dev cleanup scope: dist node_modules checkout survives" { dev_scope_nested_checkout dist/node_modules/project; }
@test "dev cleanup scope: build virtualenv checkout survives" { dev_scope_nested_checkout build/.venv/src/project; }
@test "dev cleanup scope: build site-packages checkout survives" { dev_scope_nested_checkout build/env/site-packages/project; }
@test "dev cleanup scope: dist tox checkout survives" { dev_scope_nested_checkout dist/.tox/py/project; }

@test "dev cleanup scope: directory removal checks beyond target discovery depth" {
  export DEV_CLEAN_DEPTH=1
  dev_scope_nested_checkout build/vendor/deep/project
}

dev_scope_bare_repository() {
  local relative_path="$1"
  mkdir -p "$DEV_PROJECT/$relative_path"
  git -C "$DEV_PROJECT/$relative_path" init --bare --quiet
  printf 'unpublished object\n' > "$DEV_PROJECT/$relative_path/objects/keep"
  run run_zsh 'cd "$DEV_PROJECT" && dev-clean-py --yes'
  [ "$status" -eq 0 ]
  [ "$(cat "$DEV_PROJECT/$relative_path/objects/keep")" = 'unpublished object' ]
}

@test "dev cleanup scope: a suffixed bare repository survives build removal" {
  dev_scope_bare_repository build/vendor/project.git
}

@test "dev cleanup scope: a bare repository without suffix survives dist removal" {
  dev_scope_bare_repository dist/vendor/project
}

@test "dev cleanup scope: an ancestor of HOME refuses discovery" {
  mkdir -p "$HOME/private/__pycache__"
  printf 'keep\n' > "$HOME/private/__pycache__/keep.pyc"
  run run_zsh 'cd "$TEST_TEMP_DIR" && dev-clean-py --dry-run'
  [ "$status" -eq 1 ]
  [[ "$output" != *'Removal plan'* ]]
  [ "$(cat "$HOME/private/__pycache__/keep.pyc")" = keep ]
}

@test "dev cleanup scope: a repository appearing after confirmation is preserved" {
  mkdir -p "$DEV_PROJECT/build"
  printf 'build output\n' > "$DEV_PROJECT/build/generated"
  run run_zsh '
    cd "$DEV_PROJECT" || return 81
    _dev_confirm() {
      command mkdir -p "$DEV_PROJECT/build/vendor/new/.git" || return 82
      print -r -- "new work" > "$DEV_PROJECT/build/vendor/new/keep.txt" || return 83
      return 0
    }
    dev-clean-py
  '
  [ "$status" -eq 1 ]
  [ "$(cat "$DEV_PROJECT/build/vendor/new/keep.txt")" = 'new work' ]
  [ -f "$DEV_PROJECT/build/generated" ]
}

dev_scope_failed_protected_inventory() {
  export DEV_SCOPE_SCAN_MODE="$1"
  mkdir -p "$DEV_PROJECT/build/vendor/repo/.git"
  printf 'keep\n' > "$DEV_PROJECT/build/vendor/repo/keep.txt"
  run run_zsh '
    cd "$DEV_PROJECT" || return 81
    functions[_dev_scope_timeout_original]="${functions[_dev_run_with_timeout]}"
    _dev_run_with_timeout() {
      if [[ "$2" == /*/find \
        && ( "$3" == "$DEV_PROJECT/build" || "$3" == ./build ) ]]; then
        print -r -- "$DEV_SCOPE_SCAN_MODE" >> "$HOME/injected"
        case "$DEV_SCOPE_SCAN_MODE" in
          partial)
            print -rn -- "$DEV_PROJECT/build/vendor/repo/.git"
            return 0
            ;;
          failure)
            print -rn -- "$DEV_PROJECT/build/vendor/repo/.git"$'"'"'\0'"'"'
            return 1
            ;;
          timeout) return 124 ;;
          *) return 97 ;;
        esac
      fi
      _dev_scope_timeout_original "$@"
    }
    dev-clean-py --yes
  '
  [ "$status" -eq 0 ]
  # A complete scan would report the nested repository instead.
  [[ "$output" == *"could not be completely checked for protected data: build"* ]]
  grep -Fxq "$1" "$HOME/injected"
  [ "$(cat "$DEV_PROJECT/build/vendor/repo/keep.txt")" = keep ]
}

@test "dev cleanup scope: the protected inventory fixture is removed when complete" {
  mkdir -p "$DEV_PROJECT/build/vendor/repo"
  printf 'keep\n' > "$DEV_PROJECT/build/vendor/repo/keep.txt"
  run run_zsh 'cd "$DEV_PROJECT" && dev-clean-py --yes'
  [ "$status" -eq 0 ]
  [ ! -e "$DEV_PROJECT/build" ]
}

@test "dev cleanup scope: incomplete protected records cannot authorize removal" {
  dev_scope_failed_protected_inventory partial
}

@test "dev cleanup scope: failed protected discovery keeps its whole directory" {
  dev_scope_failed_protected_inventory failure
}

@test "dev cleanup scope: timed out protected discovery keeps its whole directory" {
  dev_scope_failed_protected_inventory timeout
}

@test "dev cleanup scope: the check before a removal runs the installed find, not a same-named function" {
  mkdir -p "$DEV_PROJECT/build"
  printf 'build output\n' > "$DEV_PROJECT/build/generated"
  export REAL_FIND
  REAL_FIND=$(command -v find)
  cat > "$TEST_MOCK_BIN/find" <<'EOF'
#!/usr/bin/env sh
printf '%s\n' "$1" >> "$HOME/find-roots"
exec "$REAL_FIND" "$@"
EOF
  chmod -- 755 "$TEST_MOCK_BIN/find"

  run run_zsh '
    cd "$DEV_PROJECT" || return 90
    find() { print -r -- called >> "$HOME/function-calls"; }
    functions[bounded_run]="${functions[_dev_run_with_timeout]}"
    _dev_run_with_timeout() {
      print -r -- "$2 ${3-}" >> "$HOME/programs"
      bounded_run "$@"
    }
    dev-clean-py --yes
  '

  [ "$status" -eq 0 ]
  [ ! -e "$DEV_PROJECT/build" ]
  [ ! -e "$HOME/function-calls" ]
  # The plan checks the absolute path, and the removal checks it again.
  local root
  for root in "$DEV_PROJECT/build" ./build; do
    grep -Fxq "$root" "$HOME/find-roots" || return 1
    # A bare name here would let PATH choose again after the lookup.
    grep -Fxq "$TEST_MOCK_BIN/find $root" "$HOME/programs" || return 1
  done
}

@test "dev cleanup scope: a protected marker limit keeps the whole directory" {
  mkdir -p "$DEV_PROJECT/build/vendor/one/.git" \
    "$DEV_PROJECT/build/vendor/two/.git" "$DEV_PROJECT/build/vendor/three/.git"
  printf 'keep\n' > "$DEV_PROJECT/build/vendor/one/keep.txt"
  run run_zsh 'cd "$DEV_PROJECT" || return 81; DEV_CLEAN_MAX_TARGETS=2; dev-clean-py --yes'
  [ "$status" -eq 0 ]
  [ "$(cat "$DEV_PROJECT/build/vendor/one/keep.txt")" = keep ]
}

@test "dev cleanup scope: DuckDB appearing after confirmation is preserved" {
  mkdir -p "$DEV_PROJECT/target"
  : > "$DEV_PROJECT/Cargo.toml"
  run run_zsh '
    cd "$DEV_PROJECT" || return 81
    _dev_confirm() {
      print -r -- "new database" > "$DEV_PROJECT/target/new.duckdb" || return 82
      return 0
    }
    dev-clean-all
  '
  [ "$status" -eq 1 ]
  [ "$(cat "$DEV_PROJECT/target/new.duckdb")" = 'new database' ]
}

@test "dev cleanup safety: a symlinked project root is refused" {
  local real_project="$HOME/real-project"
  local project_link="$HOME/project-link"
  mkdir -p "$real_project/pkg/__pycache__"
  printf '%s\n' "keep" > "$real_project/pkg/__pycache__/keep.pyc"
  ln -s "$real_project" "$project_link"
  export project_link

  run run_zsh 'cd "$project_link" && dev-clean-py --yes'

  [ "$status" -eq 1 ]
  [[ "$output" == *"symlinked cleanup root"* ]]
  [ -f "$real_project/pkg/__pycache__/keep.pyc" ]
}

@test "dev cleanup safety: a root swap during confirmation changes nothing" {
  mkdir -p \
    "$DEV_PROJECT/pkg/__pycache__" \
    "$DEV_VICTIM/pkg/__pycache__"
  printf '%s\n' "project" > "$DEV_PROJECT/pkg/__pycache__/target.pyc"
  printf '%s\n' "victim" > "$DEV_VICTIM/pkg/__pycache__/target.pyc"

  run run_zsh '
    cd "$DEV_PROJECT" || return 90
    _dev_confirm_outcome() {
      command mv "$DEV_PROJECT" "$DEV_MOVED" || return 91
      command ln -s "$DEV_VICTIM" "$DEV_PROJECT" || return 92
      REPLY=confirmed
    }
    dev-clean-py
  '

  [ "$status" -eq 1 ]
  [[ "$output" == *"root pathname"* ]]
  [ -L "$DEV_PROJECT" ]
  [ "$(cat "$DEV_MOVED/pkg/__pycache__/target.pyc")" = "project" ]
  [ "$(cat "$DEV_VICTIM/pkg/__pycache__/target.pyc")" = "victim" ]
}

@test "dev cleanup safety: every rm revalidates the frozen root" {
  printf '%s\n' "project-a" > "$DEV_PROJECT/one.pyc"
  printf '%s\n' "project-b" > "$DEV_PROJECT/two.pyc"
  printf '%s\n' "victim-a" > "$DEV_VICTIM/one.pyc"
  printf '%s\n' "victim-b" > "$DEV_VICTIM/two.pyc"

  export DEV_SWAP_MARKER="$HOME/root-swapped"
  cat > "$TEST_MOCK_BIN/rm" <<'EOF'
#!/usr/bin/env bash
set -u

"$REAL_RM" "$@" || exit $?
# The Zsh watchdog also removes a temporary marker during discovery.
# Swap the project only after the first planned file removal.
if [[ $# -eq 3 && "$1" == -f && "$2" == -- && ( "$3" == one.pyc || "$3" == two.pyc ) \
  && ! -e "$DEV_SWAP_MARKER" ]]; then
  : > "$DEV_SWAP_MARKER"
  "$REAL_MV" "$DEV_PROJECT" "$DEV_MOVED" || exit 91
  "$REAL_LN" -s "$DEV_VICTIM" "$DEV_PROJECT" || exit 92
fi
EOF
  chmod +x "$TEST_MOCK_BIN/rm"

  run run_zsh 'cd "$DEV_PROJECT" && dev-clean-py --yes'
  "$REAL_RM" -f -- "$TEST_MOCK_BIN/rm"

  [ "$status" -eq 1 ]
  [[ "$output" == *"root pathname"* ]]
  [[ "$output" == *"removal completed; root verification failed"* ]]
  [[ "$output" == *"1 target not run."* ]]
  [ -L "$DEV_PROJECT" ]
  [ "$(cat "$DEV_VICTIM/one.pyc")" = "victim-a" ]
  [ "$(cat "$DEV_VICTIM/two.pyc")" = "victim-b" ]
  [ "$(find "$DEV_MOVED" -maxdepth 1 -type f | wc -l)" -eq 1 ]
}

@test "dev cleanup safety: a replaced target is not the reviewed target" {
  printf '%s\n' "planned" > "$DEV_PROJECT/stale.pyc"

  run run_zsh '
    cd "$DEV_PROJECT" || return 90
    _dev_confirm_outcome() {
      command mv stale.pyc stale.pyc.planned || return 91
      print -r -- replacement > stale.pyc
      REPLY=confirmed
    }
    dev-clean-py
  '

  [ "$status" -eq 1 ]
  [[ "$output" == *"target changed after planning"* ]]
  [ "$(cat "$DEV_PROJECT/stale.pyc")" = "replacement" ]
  [ "$(cat "$DEV_PROJECT/stale.pyc.planned")" = "planned" ]
}

@test "dev cleanup safety: generated vendored and nested repositories are excluded" {
  mkdir -p \
    "$DEV_PROJECT/pkg/__pycache__" \
    "$DEV_PROJECT/.terraform" \
    "$DEV_PROJECT/.git/deep/__pycache__" \
    "$DEV_PROJECT/component/.git/deep/__pycache__" \
    "$DEV_PROJECT/.venv/lib/__pycache__" \
    "$DEV_PROJECT/node_modules/pkg/__pycache__" \
    "$DEV_PROJECT/src/vendor/lib/__pycache__" \
    "$DEV_PROJECT/src/vendored/lib/__pycache__" \
    "$DEV_PROJECT/nested/repo/.git" \
    "$DEV_PROJECT/nested/repo/pkg/__pycache__" \
    "$DEV_PROJECT/worktree/pkg/__pycache__" \
    "$DEV_PROJECT/archive.git/pkg/__pycache__"
  printf '%s\n' "gitdir: ../worktree-metadata" \
    > "$DEV_PROJECT/worktree/.git"
  printf '%s\n' "terraform {}" > "$DEV_PROJECT/main.tf"
  printf '%s\n' "remove" > "$DEV_PROJECT/pkg/__pycache__/remove.pyc"

  local preserved
  while IFS= read -r preserved; do
    printf '%s\n' "keep" > "$preserved"
  done <<EOF
$DEV_PROJECT/.git/deep/__pycache__/keep.pyc
$DEV_PROJECT/component/.git/deep/__pycache__/keep.pyc
$DEV_PROJECT/.venv/lib/__pycache__/keep.pyc
$DEV_PROJECT/node_modules/pkg/__pycache__/keep.pyc
$DEV_PROJECT/src/vendor/lib/__pycache__/keep.pyc
$DEV_PROJECT/src/vendored/lib/__pycache__/keep.pyc
$DEV_PROJECT/nested/repo/pkg/__pycache__/keep.pyc
$DEV_PROJECT/worktree/pkg/__pycache__/keep.pyc
$DEV_PROJECT/archive.git/pkg/__pycache__/keep.pyc
EOF
  mkdir -p "$DEV_PROJECT/src/vendored/.terraform"

  run run_zsh 'cd "$DEV_PROJECT" && dev-clean-all --yes'

  [ "$status" -eq 0 ]
  [ ! -e "$DEV_PROJECT/pkg/__pycache__" ]
  [ ! -e "$DEV_PROJECT/.terraform" ]
  [ -f "$DEV_PROJECT/.git/deep/__pycache__/keep.pyc" ]
  [ -f "$DEV_PROJECT/component/.git/deep/__pycache__/keep.pyc" ]
  [ -f "$DEV_PROJECT/.venv/lib/__pycache__/keep.pyc" ]
  [ -f "$DEV_PROJECT/node_modules/pkg/__pycache__/keep.pyc" ]
  [ -f "$DEV_PROJECT/src/vendor/lib/__pycache__/keep.pyc" ]
  [ -f "$DEV_PROJECT/src/vendored/lib/__pycache__/keep.pyc" ]
  [ -f "$DEV_PROJECT/nested/repo/pkg/__pycache__/keep.pyc" ]
  [ -f "$DEV_PROJECT/worktree/pkg/__pycache__/keep.pyc" ]
  [ -f "$DEV_PROJECT/archive.git/pkg/__pycache__/keep.pyc" ]
  [ -d "$DEV_PROJECT/src/vendored/.terraform" ]
}

@test "dev cleanup safety: a nested repository at the depth boundary is excluded" {
  mkdir -p "$DEV_PROJECT/__pycache__/.git"
  printf '%s\n' "keep" > "$DEV_PROJECT/__pycache__/KEEP"

  run run_zsh '
    cd "$DEV_PROJECT"
    export DEV_CLEAN_DEPTH=1
    dev-clean-py --dry-run
  '

  [ "$status" -eq 0 ]
  [[ "$output" == *"Nothing to clean"* ]]
  [[ "$output" != *"Removal plan"* ]]
  [ -f "$DEV_PROJECT/__pycache__/KEEP" ]
}

@test "dev cleanup safety: invalid discovery depths fail closed" {
  mkdir -p "$DEV_PROJECT/pkg/__pycache__"

  run run_zsh '
    cd "$DEV_PROJECT"
    export DEV_CLEAN_DEPTH="1+1"
    dev-clean-py --yes
  '

  [ "$status" -eq 1 ]
  [[ "$output" == *"DEV_CLEAN_DEPTH"* ]]
  [ -d "$DEV_PROJECT/pkg/__pycache__" ]
}

@test "dev cleanup safety: invalid target limits fail closed" {
  printf '%s\n' "keep" > "$DEV_PROJECT/stale.pyc"

  run run_zsh '
    cd "$DEV_PROJECT"
    export DEV_CLEAN_MAX_TARGETS="1+1"
    dev-clean-py --yes
  '

  [ "$status" -eq 1 ]
  [[ "$output" == *"DEV_CLEAN_MAX_TARGETS"* ]]
  [[ "$output" != *"Removal plan"* ]]
  [ -f "$DEV_PROJECT/stale.pyc" ]
}

@test "dev cleanup safety: discovery stops beyond the configured target limit" {
  printf '%s\n' "keep" > "$DEV_PROJECT/one.pyc"
  printf '%s\n' "keep" > "$DEV_PROJECT/two.pyc"
  printf '%s\n' "keep" > "$DEV_PROJECT/three.pyc"

  run run_zsh '
    cd "$DEV_PROJECT"
    export DEV_CLEAN_MAX_TARGETS=2
    dev-clean-py --yes
  '

  [ "$status" -eq 1 ]
  [[ "$output" == *"safe limit of 2 entries"* ]]
  [[ "$output" != *"Removal plan"* ]]
  [ -f "$DEV_PROJECT/one.pyc" ]
  [ -f "$DEV_PROJECT/two.pyc" ]
  [ -f "$DEV_PROJECT/three.pyc" ]
}

@test "dev cleanup safety: the unique combined plan is bounded before mutation" {
  printf '%s\n' "keep" > "$DEV_PROJECT/stale.pyc"
  printf '%s\n' "keep" > "$DEV_PROJECT/old.tfstate.backup"
  mkdir -p "$DEV_PROJECT/target"
  : > "$DEV_PROJECT/Cargo.toml"

  run run_zsh '
    cd "$DEV_PROJECT"
    export DEV_CLEAN_MAX_TARGETS=2
    dev-clean-all --yes
  '

  [ "$status" -eq 1 ]
  [[ "$output" == *"Combined cleanup plan exceeds"* ]]
  [[ "$output" != *"Removal plan"* ]]
  [ -f "$DEV_PROJECT/stale.pyc" ]
  [ -f "$DEV_PROJECT/old.tfstate.backup" ]
  [ -d "$DEV_PROJECT/target" ]
}

@test "dev cleanup safety: stale Terraform artifacts need no surviving tf file" {
  mkdir -p "$DEV_PROJECT/.terraform/providers"
  printf '%s\n' "stale" > "$DEV_PROJECT/old.tfstate.backup"

  run run_zsh 'cd "$DEV_PROJECT" && dev-clean-all --yes'

  [ "$status" -eq 0 ]
  [ ! -d "$DEV_PROJECT/.terraform" ]
  [ ! -f "$DEV_PROJECT/old.tfstate.backup" ]
}

@test "dev cleanup safety: an unreadable directory is skipped, not fatal" {
  [ "$(id -u)" -ne 0 ] || skip "root can read every directory"
  mkdir -p "$DEV_PROJECT/pgdata/base" "$DEV_PROJECT/pkg/__pycache__"
  printf '%s\n' remove > "$DEV_PROJECT/pkg/__pycache__/m.pyc"
  chmod 000 "$DEV_PROJECT/pgdata"

  run run_zsh 'cd "$DEV_PROJECT" && dev-clean-py --yes'
  chmod 700 "$DEV_PROJECT/pgdata"

  [ "$status" -eq 0 ]
  [[ "$output" == *"Skipping unreadable directory:"*"pgdata"* ]]
  [ ! -e "$DEV_PROJECT/pkg/__pycache__" ]
  [ -d "$DEV_PROJECT/pgdata/base" ]
}

@test "dev cleanup safety: installed-package trees in any virtualenv are never planned" {
  mkdir -p \
    "$DEV_PROJECT/venv/lib/python3.12/site-packages/legacy-1.0.egg-info" \
    "$DEV_PROJECT/.tox/py312/lib/python3.12/site-packages/other-2.0.egg-info" \
    "$DEV_PROJECT/.nox/tests/lib/python3.12/site-packages/third-3.0.egg-info" \
    "$DEV_PROJECT/src/project.egg-info"

  run run_zsh 'cd "$DEV_PROJECT" && dev-clean-py --dry-run'

  [ "$status" -eq 0 ]
  [[ "$output" == *"src/project.egg-info"* ]]
  [[ "$output" != *"site-packages"* ]]
  [[ "$output" != *".tox"* && "$output" != *".nox"* ]]
}

@test "dev cleanup safety: --keep-build keeps build outputs and their contents" {
  mkdir -p "$DEV_PROJECT/build/lib/pkg/__pycache__" "$DEV_PROJECT/dist" \
    "$DEV_PROJECT/pkg/__pycache__"
  : > "$DEV_PROJECT/dist/stale.pyc"
  : > "$DEV_PROJECT/Cargo.toml"
  mkdir -p "$DEV_PROJECT/target/debug"
  : > "$DEV_PROJECT/target/debug/x.pyc"

  run run_zsh 'cd "$DEV_PROJECT" && dev-clean-all --keep-build --dry-run'

  [ "$status" -eq 0 ]
  printf '%s\n' "$output" | grep -Eq '^  [0-9]+ +directory +~/project/pkg/__pycache__$'
  [[ "$output" != *"build/lib"* && "$output" != *"dist/stale.pyc"* ]]
  [[ "$output" != *"target/debug"* ]]
}

@test "dev cleanup safety: a planned directory containing a nested repository is skipped" {
  mkdir -p "$DEV_PROJECT/build/checkout" "$DEV_PROJECT/pkg/__pycache__"
  git -C "$DEV_PROJECT/build/checkout" init --quiet
  printf '%s\n' keep > "$DEV_PROJECT/build/checkout/work.txt"

  run run_zsh 'cd "$DEV_PROJECT" && dev-clean-py --yes'

  [ "$status" -eq 0 ]
  [[ "$output" == *"contains a nested repository: build"* ]]
  [ -f "$DEV_PROJECT/build/checkout/work.txt" ]
  [ ! -e "$DEV_PROJECT/pkg/__pycache__" ]
}

@test "dev cleanup safety: a root target/ is Cargo output only with Cargo evidence" {
  mkdir -p "$DEV_PROJECT/target/data"
  printf '%s\n' keep > "$DEV_PROJECT/target/data/important.csv"

  run run_zsh 'cd "$DEV_PROJECT" && dev-clean-all --dry-run'
  [ "$status" -eq 0 ]
  [[ "$output" != *"~/project/target"* ]]

  : > "$DEV_PROJECT/Cargo.toml"
  run run_zsh 'cd "$DEV_PROJECT" && dev-clean-all --dry-run'
  [ "$status" -eq 0 ]
  printf '%s\n' "$output" | grep -Eq '^  [0-9]+ +directory +~/project/target$'
}

@test "dev cleanup safety: dbt output is planned only beside a regular dbt_project.yml" {
  mkdir -p "$DEV_PROJECT/target/data" "$DEV_PROJECT/dbt_packages" "$DEV_PROJECT/logs"
  printf '%s\n' keep > "$DEV_PROJECT/target/data/important.csv"
  : > "$DEV_PROJECT/logs/dbt.log"

  run run_zsh 'cd "$DEV_PROJECT" && dev-clean-all --dry-run'
  [ "$status" -eq 0 ]
  [ "${#lines[@]}" -eq 1 ]
  [[ "$output" == *"Nothing to clean under ~/project."* ]]
  [[ "$output" != *"~/project/target"* && "$output" != *"dbt_packages"* ]]
  [[ "$output" != *"logs/dbt.log"* ]]

  # A symlinked project file does not prove dbt output either.
  : > "$HOME/elsewhere.yml"
  ln -s "$HOME/elsewhere.yml" "$DEV_PROJECT/dbt_project.yml"
  run run_zsh 'cd "$DEV_PROJECT" && dev-clean-py --yes'
  [ "$status" -eq 0 ]
  [ -f "$DEV_PROJECT/target/data/important.csv" ]
  [ -d "$DEV_PROJECT/dbt_packages" ]
  [ -f "$DEV_PROJECT/logs/dbt.log" ]
}

@test "dev cleanup safety: DuckDB databases and temporary files survive dbt cleanup" {
  : > "$DEV_PROJECT/dbt_project.yml"
  mkdir -p "$DEV_PROJECT/target/run" "$DEV_PROJECT/dbt_packages/pkg" \
    "$DEV_PROJECT/logs" "$DEV_PROJECT/.tmp" "$DEV_PROJECT/dbt_packages/pkg/dev.duckdb.tmp"
  printf 'db\n' > "$DEV_PROJECT/dev.duckdb"
  printf 'wal\n' > "$DEV_PROJECT/dev.duckdb.wal"
  printf 'db\n' > "$DEV_PROJECT/target/analytics.duckdb"
  : > "$DEV_PROJECT/target/run/model.sql"
  : > "$DEV_PROJECT/dbt_packages/pkg/dev.duckdb.tmp/duckdb_temp_storage-0.tmp"
  : > "$DEV_PROJECT/.tmp/duckdb_temp_block-1.block"
  : > "$DEV_PROJECT/logs/dbt.log"
  printf 'db\n' > "$DEV_PROJECT/logs/dbt.log.duckdb"

  run run_zsh 'cd "$DEV_PROJECT" && dev-clean-all --yes'

  [ "$status" -eq 0 ]
  [[ "$output" == *"Skipping a dbt directory that contains DuckDB data: target"* ]]
  [[ "$output" == *"Skipping a dbt directory that contains DuckDB data: dbt_packages"* ]]
  [ -f "$DEV_PROJECT/dev.duckdb" ]
  [ -f "$DEV_PROJECT/dev.duckdb.wal" ]
  [ -f "$DEV_PROJECT/target/analytics.duckdb" ]
  [ -f "$DEV_PROJECT/target/run/model.sql" ]
  [ -f "$DEV_PROJECT/dbt_packages/pkg/dev.duckdb.tmp/duckdb_temp_storage-0.tmp" ]
  [ -f "$DEV_PROJECT/.tmp/duckdb_temp_block-1.block" ]
  [ -f "$DEV_PROJECT/logs/dbt.log.duckdb" ]
  [ ! -e "$DEV_PROJECT/logs/dbt.log" ]
}

@test "dev cleanup safety: dbt package clones are removed but a logs repository is kept" {
  : > "$DEV_PROJECT/dbt_project.yml"
  mkdir -p "$DEV_PROJECT/dbt_packages/dbt_utils" "$DEV_PROJECT/logs"
  git -C "$DEV_PROJECT/dbt_packages/dbt_utils" init --quiet
  : > "$DEV_PROJECT/dbt_packages/dbt_utils/macro.sql"
  git -C "$DEV_PROJECT/logs" init --quiet
  printf '%s\n' keep > "$DEV_PROJECT/logs/dbt.log"

  run run_zsh 'cd "$DEV_PROJECT" && dev-clean-py --yes'

  [ "$status" -eq 0 ]
  [[ "$output" != *"contains a nested repository: dbt_packages"* ]]
  [ ! -e "$DEV_PROJECT/dbt_packages" ]
  [ -f "$DEV_PROJECT/logs/dbt.log" ]
}
