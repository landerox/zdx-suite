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

@test "dev junk: remove only OS metadata regular files, including literal unusual names" {
  local -a junk=(
    'invoice.pdf:Zone.Identifier' 'a b:Zone.Identifier' $'line\nbreak:Zone.Identifier'
    '-dash:Zone.Identifier' '[*]?:Zone.Identifier' '.DS_Store'
    'Thumbs.DB' 'EHThumbs.Db' 'ehTHUMBS_vista.DB' 'Desktop.INI'
  )
  # Keep case variants in a separate directory on case-insensitive volumes.
  mkdir -p "$DEV_PROJECT/sub/.DS_Store" "$DEV_PROJECT/kept" "$HOME/outside"
  local -a kept=(
    'Zone.Identifier' 'suffixZone.Identifier' 'kept/invoice.pdf:Zone.identifier'
    'kept/.ds_store' 'other.DS_Store' 'Thumbs.db.bak' 'desktop.ini.sample' 'notes'
  )
  local file
  for file in "${junk[@]}" "${kept[@]}"; do
    printf 'contents\n' > "$DEV_PROJECT/$file"
  done
  : > "$HOME/outside/desktop.ini"
  ln -s "$HOME/outside" "$DEV_PROJECT/linked"
  ln -s "$HOME/outside/desktop.ini" "$DEV_PROJECT/sub/Thumbs.db"
  mkfifo "$DEV_PROJECT/sub/desktop.ini"

  run run_zsh 'cd "$DEV_PROJECT" && dev-clean-junk -y > "$HOME/out"'
  [ "$status" -eq 0 ]
  [ ! -s "$HOME/out" ]
  [[ "$output" == *"Cleanup completed: 10 targets removed."* ]]
  for file in "${junk[@]}"; do
    [ ! -e "$DEV_PROJECT/$file" ]
  done
  for file in "${kept[@]}"; do
    [ -f "$DEV_PROJECT/$file" ]
  done
  [ -d "$DEV_PROJECT/sub/.DS_Store" ]
  [ -L "$DEV_PROJECT/sub/Thumbs.db" ]
  [ -p "$DEV_PROJECT/sub/desktop.ini" ]
  [ -f "$HOME/outside/desktop.ini" ]
}

@test "dev junk: read only the four AppleDouble magic bytes and keep other dot-underscore files silently" {
  printf '\000\005\026\007payload' > "$DEV_PROJECT/._valid"
  printf '\000\005\026\007' > "$DEV_PROJECT/._four"
  printf '\000\005\026' > "$DEV_PROJECT/._short"
  printf 'text\000\005\026\007' > "$DEV_PROJECT/._text"
  printf '\000\005\026\010' > "$DEV_PROJECT/._different"
  : > "$DEV_PROJECT/._empty"
  ln -s "._valid" "$DEV_PROJECT/._alias"
  run run_zsh '
    cd "$DEV_PROJECT" || return 91
    # A preceding mode check can leave a Zsh integer in base eight.
    sysopen() {
      (( 8#77 ))
      builtin sysopen "$@"
    }
    sysread() {
      if [[ "$*" == *"signature"* ]]; then
        print -r -- "$*" >> "$HOME/reads"
      fi
      builtin sysread "$@"
    }
    dev-clean-junk --yes > "$HOME/out"
  '
  [ "$status" -eq 0 ]
  [ ! -s "$HOME/out" ]
  [[ "$output" == *"Cleanup completed: 2 targets removed."* ]]
  [ "$(grep -c ' -s 4 ' "$HOME/reads")" -eq 8 ]
  [ ! -e "$DEV_PROJECT/._valid" ]
  [ ! -e "$DEV_PROJECT/._four" ]
  [ -L "$DEV_PROJECT/._alias" ]
  local file
  for file in ._short ._text ._different ._empty; do
    [ -f "$DEV_PROJECT/$file" ]
    [[ "$output" != *"$file"* ]]
  done
}

@test "dev junk: a caller with FORCE_FLOAT gets the same AppleDouble plan" {
  printf '\000\005\026\007payload' > "$DEV_PROJECT/._valid"
  run run_zsh '
    cd "$DEV_PROJECT" || return 91
    setopt force_float
    dev-clean-junk --yes || return 92
    [[ -o force_float ]]
  '
  [ "$status" -eq 0 ]
  [[ "$output" == *"Cleanup completed: 1 target removed."* ]]
  [ ! -e "$DEV_PROJECT/._valid" ]
}

@test "dev junk: unreadable AppleDouble candidates are kept without a diagnostic" {
  printf '\000\005\026\007' > "$DEV_PROJECT/._unreadable"
  chmod -- 000 "$DEV_PROJECT/._unreadable"
  run run_zsh '
    cd "$DEV_PROJECT" || return 91
    # Model EACCES on test runners that can read mode 000 files.
    if [[ -r ._unreadable ]]; then
      sysopen() {
        [[ "$*" == *"._unreadable"* ]] && return 1
        builtin sysopen "$@"
      }
    fi
    dev-clean-junk --yes > "$HOME/out"
  '
  [ "$status" -eq 0 ]
  [ ! -s "$HOME/out" ]
  [ -f "$DEV_PROJECT/._unreadable" ]
  [[ "$output" != *"._unreadable"* ]]
  [[ "$output" == *"Nothing to clean under ~/project."* ]]
}

@test "dev junk: inspect nested worktrees at any depth but never their Git or dependency trees" {
  export DEV_CLEAN_DEPTH=1
  local -a pruned=(.git mirror.git .venv node_modules vendor vendored site-packages dist-packages .tox .nox)
  local dir
  for dir in "${pruned[@]}"; do
    mkdir -p "$DEV_PROJECT/repo/$dir/sub"
    : > "$DEV_PROJECT/repo/$dir/sub/.DS_Store"
  done
  mkdir -p "$DEV_PROJECT/worktree/src/deep"
  printf 'gitdir: elsewhere\n' > "$DEV_PROJECT/worktree/.git"
  : > "$DEV_PROJECT/repo/Thumbs.db"
  : > "$DEV_PROJECT/worktree/src/deep/file:Zone.Identifier"
  : > "$DEV_PROJECT/worktree/src/deep/keep.pyc"
  run run_zsh 'cd "$DEV_PROJECT" && dev-clean-junk --yes > "$HOME/out"'
  [ "$status" -eq 0 ]
  [ ! -s "$HOME/out" ]
  [ ! -e "$DEV_PROJECT/repo/Thumbs.db" ]
  [ ! -e "$DEV_PROJECT/worktree/src/deep/file:Zone.Identifier" ]
  [ -f "$DEV_PROJECT/worktree/src/deep/keep.pyc" ]
  for dir in "${pruned[@]}"; do
    [ -f "$DEV_PROJECT/repo/$dir/sub/.DS_Store" ]
  done
}

@test "dev junk: a dedicated scan is independent of the artifact depth setting" {
  export DEV_CLEAN_DEPTH=invalid
  mkdir -p "$DEV_PROJECT/deep/tree"
  : > "$DEV_PROJECT/deep/tree/.DS_Store"
  run run_zsh 'cd "$DEV_PROJECT" && dev-clean-junk --dry-run > "$HOME/out"'
  [ "$status" -eq 0 ]
  [ ! -s "$HOME/out" ]
  [[ "$output" == *'~/project/deep/tree/.DS_Store'* ]]
}

@test "dev junk: state directories and DuckDB names survive even in a nested repository" {
  export DEV_BACKUP_DIR=backups DEV_REPORT_DIR=reports
  mkdir -p "$DEV_PROJECT/repo/.git" "$DEV_PROJECT/repo/state" "$DEV_PROJECT/reports"
  ln -s repo/state "$DEV_PROJECT/backups"
  : > "$DEV_PROJECT/repo/state/Thumbs.db"
  : > "$DEV_PROJECT/reports/desktop.ini"
  : > "$DEV_PROJECT/repo/database.duckdb:Zone.Identifier"
  : > "$DEV_PROJECT/repo/.DS_Store"
  run run_zsh 'cd "$DEV_PROJECT" && dev-clean-junk --yes > "$HOME/out"'
  [ "$status" -eq 0 ]
  [ ! -s "$HOME/out" ]
  [ -f "$DEV_PROJECT/repo/state/Thumbs.db" ]
  [ -f "$DEV_PROJECT/reports/desktop.ini" ]
  [ -f "$DEV_PROJECT/repo/database.duckdb:Zone.Identifier" ]
  [ ! -e "$DEV_PROJECT/repo/.DS_Store" ]
}

@test "dev junk: a dry run displays quoted targets without prompting or deleting" {
  : > "$DEV_PROJECT/space name:Zone.Identifier"
  : > "$DEV_PROJECT/Thumbs.db"
  run run_zsh '
    cd "$DEV_PROJECT" || return 91
    _dev_confirm() { print -u2 PROMPT; return 97; }
    dev-clean-junk --dry-run --yes > "$HOME/out"
  '
  [ "$status" -eq 0 ]
  [ ! -s "$HOME/out" ]
  [[ "$output" == *"~/'project/space name:Zone.Identifier'"* ]]
  [[ "$output" == *'~/project/Thumbs.db'* ]]
  [[ "$output" == *"Dry run: 2 targets planned; nothing was removed."* ]]
  [[ "$output" != *PROMPT* ]]
  [ -f "$DEV_PROJECT/space name:Zone.Identifier" ]
  [ -f "$DEV_PROJECT/Thumbs.db" ]
}

@test "dev junk: a decline, a missing terminal and a broken picker are distinct" {
  : > "$DEV_PROJECT/.DS_Store"
  run run_zsh '
    cd "$DEV_PROJECT" || return 91
    _dev_confirm_ask() { print -u2 -r -- "$1"; return 1; }
    dev-clean-junk > "$HOME/out"
  '
  [ "$status" -eq 0 ]
  [ ! -s "$HOME/out" ]
  [[ "$output" == *"Remove 1 target under ~/project?"* ]]
  [[ "$output" == *"Cancelled: nothing was removed."* ]]
  [ -f "$DEV_PROJECT/.DS_Store" ]

  run run_zsh 'cd "$DEV_PROJECT" && dev-clean-junk > "$HOME/out"'
  [ "$status" -eq 1 ]
  [ ! -s "$HOME/out" ]
  [[ "$output" == *"Non-interactive cleanup requires --yes."* ]]
  [ -f "$DEV_PROJECT/.DS_Store" ]

  run run_zsh '
    cd "$DEV_PROJECT" || return 91
    _dev_confirm_ask() { return 3; }
    dev-clean-junk > "$HOME/out"
  '
  [ "$status" -eq 3 ]
  [ ! -s "$HOME/out" ]
  [[ "$output" != *"Cancelled"* ]]
  [ -f "$DEV_PROJECT/.DS_Store" ]
}

@test "dev junk: validate every argument before discovery and expose only the cleanup flags" {
  local arg
  for arg in --keep-build --unknown operand ''; do
    export DEV_BAD_ARG="$arg"
    run run_zsh '
      cd "$DEV_PROJECT" || return 91
      _dev_clean_capture_root() { print -u2 DISCOVERY; return 97; }
      dev-clean-junk --yes "$DEV_BAD_ARG" > "$HOME/out"
    '
    [ "$status" -eq 2 ]
    [ ! -s "$HOME/out" ]
    [[ "$output" != *DISCOVERY* ]]
    if [[ "$arg" == -* ]]; then
      [[ "$output" == *"Unknown option: $arg"* ]]
    else
      [[ "$output" == *"dev-clean-junk accepts no positional arguments."* ]]
    fi
  done
  run run_zsh 'dev-clean-junk -h > "$HOME/out"'
  [ "$status" -eq 0 ]
  [ ! -s "$HOME/out" ]
  [[ "$output" == *"Usage: dev-clean-junk [--dry-run] [-y|--yes] [-h|--help]"* ]]
  [[ "$output" == *"AppleDouble"* ]]
  [[ "$output" != *"--keep-build"* ]]
  run run_zsh '
    _arguments() { print -rl -- "$@"; }
    words=(dev-clean-junk "")
    source "$ZSH_CUSTOM/completions/_dev-menu"
  '
  [ "$status" -eq 0 ]
  [[ "$output" == *"--dry-run["* && "$output" == *"--yes["* && "$output" == *"-y["* ]]
  [[ "$output" == *"--help["* && "$output" == *"-h["* && "$output" != *"--keep-build"* ]]
}

@test "dev junk: an empty plan has one line and no prompt" {
  run run_zsh '
    cd "$DEV_PROJECT" || return 91
    _dev_confirm() { print -u2 PROMPT; return 97; }
    dev-clean-junk > "$HOME/out"
  '
  [ "$status" -eq 0 ]
  [ ! -s "$HOME/out" ]
  [ "${#lines[@]}" -eq 1 ]
  [[ "$output" == *"Nothing to clean under ~/project."* ]]
}

@test "dev junk: stop above the target limit before confirmation or removal" {
  export DEV_CLEAN_MAX_TARGETS=1
  : > "$DEV_PROJECT/.DS_Store"
  : > "$DEV_PROJECT/desktop.ini"
  run run_zsh '
    cd "$DEV_PROJECT" || return 91
    _dev_confirm() { print -u2 PROMPT; return 97; }
    dev-clean-junk --yes > "$HOME/out"
  '
  [ "$status" -eq 1 ]
  [ ! -s "$HOME/out" ]
  [[ "$output" == *"exceeds the safe limit of 1"* ]]
  [[ "$output" != *"Removal plan"* && "$output" != *PROMPT* ]]
  [ -f "$DEV_PROJECT/.DS_Store" ]
  [ -f "$DEV_PROJECT/desktop.ini" ]
}

@test "dev junk: refuse a changed leaf, relocated parent and in-place AppleDouble edit after consent" {
  mkdir -p "$DEV_PROJECT/deep"
  : > "$DEV_PROJECT/.DS_Store"
  : > "$DEV_PROJECT/deep/Thumbs.db"
  printf '\000\005\026\007' > "$DEV_PROJECT/._valid"
  run run_zsh '
    cd "$DEV_PROJECT" || return 91
    _dev_confirm() {
      command mv .DS_Store original || return 92
      print -r -- edited > .DS_Store || return 93
      command mv deep "$HOME/moved" || return 94
      command ln -s "$HOME/moved" deep || return 95
      print -r -- edited > ._valid || return 96
    }
    dev-clean-junk > "$HOME/out"
  '
  [ "$status" -eq 1 ]
  [ ! -s "$HOME/out" ]
  [[ "$output" == *"parent directory changed after planning"* ]]
  [[ "$output" == *"AppleDouble signature changed or unreadable"* ]]
  [[ "$output" == *"Cleanup failed: 3 of 3 targets failed."* ]]
  [ -f "$HOME/moved/Thumbs.db" ]
  [ "$(cat "$DEV_PROJECT/.DS_Store")" = edited ]
  [ "$(cat "$DEV_PROJECT/._valid")" = edited ]
}

@test "dev junk: one combined cleanup plan counts directories once and keeps preserved build contents" {
  export DEV_CLEAN_MAX_TARGETS=2
  mkdir -p "$DEV_PROJECT/build/deep" "$DEV_PROJECT/nested/.git"
  : > "$DEV_PROJECT/build/deep/Thumbs.db"
  : > "$DEV_PROJECT/build/.DS_Store"
  : > "$DEV_PROJECT/nested/desktop.ini"
  : > "$DEV_PROJECT/nested/keep.pyc"
  run run_zsh 'cd "$DEV_PROJECT" && dev-clean-all --dry-run > "$HOME/out"'
  [ "$status" -eq 0 ]
  [ ! -s "$HOME/out" ]
  [[ "$output" == *"Dry run: 2 targets planned; nothing was removed."* ]]
  [[ "$output" == *'~/project/build'* && "$output" != *'~/project/build/'* ]]
  [[ "$output" == *'~/project/nested/desktop.ini'* ]]
  [[ "$output" != *"keep.pyc"* ]]
  run run_zsh 'cd "$DEV_PROJECT" && dev-clean-all --keep-build --yes > "$HOME/out"'
  [ "$status" -eq 0 ]
  [ ! -s "$HOME/out" ]
  [ ! -e "$DEV_PROJECT/nested/desktop.ini" ]
  [ -f "$DEV_PROJECT/nested/keep.pyc" ]
  [ -f "$DEV_PROJECT/build/deep/Thumbs.db" ]
  [ -f "$DEV_PROJECT/build/.DS_Store" ]
}

@test "dev junk: full maintenance previews the same cleanup and suggests a retry without authorization" {
  : > "$DEV_PROJECT/desktop.ini"
  run run_zsh 'cd "$DEV_PROJECT" && dev-update-all --dry-run > "$HOME/out"'
  [ "$status" -eq 0 ]
  [ ! -s "$HOME/out" ]
  [[ "$output" == *'~/project/desktop.ini'* && "$output" == *"Cleanup preview — planned: 1 target"* ]]
  [ -f "$DEV_PROJECT/desktop.ini" ]
  : > "$DEV_PROJECT/.DS_Store"
  export DEV_CLEAN_MAX_TARGETS=1
  run run_zsh '
    cd "$DEV_PROJECT" || return 91
    _dev_delegate_sys() { return 0; }
    _dev_have_command() {
      [[ "$1" != terraform && "$1" != tflint ]] && command -v "$1" >/dev/null
    }
    dev-update-all --yes > "$HOME/out"
  '
  [ "$status" -eq 1 ]
  [ ! -s "$HOME/out" ]
  [[ "$output" == *"dev-menu dev-clean-all"* && "$output" != *"dev-menu dev-clean-all --yes"* ]]
  [ -f "$DEV_PROJECT/.DS_Store" ]
  [ -f "$DEV_PROJECT/desktop.ini" ]
}

@test "dev junk: an interrupted find stops repository, artifact, dbt and junk discovery before removal" {
  export DEV_REAL_FIND
  DEV_REAL_FIND=$(command -v find)
  mkdir -p "$DEV_PROJECT/target"
  : > "$DEV_PROJECT/dbt_project.yml"
  : > "$DEV_PROJECT/old.pyc"
  : > "$DEV_PROJECT/desktop.ini"
  cat > "$TEST_MOCK_BIN/find" <<'FIND'
#!/usr/bin/env bash
case "$DEV_DISCOVERY:$*" in
  roots:*'.git -print0 -prune'*|artifacts:*'*.pyc'*|dbt:*'duckdb_temp*'*|junk:*':Zone.Identifier'*)
    printf '%s\0' "$DEV_PROJECT/desktop.ini"
    exit "$DEV_SIGNAL"
    ;;
esac
exec "$DEV_REAL_FIND" "$@"
FIND
  chmod -- 755 "$TEST_MOCK_BIN/find"
  local phase signal
  for phase in roots artifacts dbt junk; do
    for signal in 130 143; do
      export DEV_DISCOVERY="$phase" DEV_SIGNAL="$signal"
      run run_zsh '
        cd "$DEV_PROJECT" || return 91
        if [[ "$DEV_DISCOVERY" == junk ]]; then
          dev-clean-junk --yes > "$HOME/out"
        else
          dev-clean-py --yes > "$HOME/out"
        fi
      '
      [ "$status" -eq "$signal" ]
      [ ! -s "$HOME/out" ]
      [[ "$output" != *"discovery failed"* && "$output" != *"Unable to discover"* ]]
      [[ "$output" != *"Removal plan"* ]]
      [ -f "$DEV_PROJECT/old.pyc" ]
      [ -f "$DEV_PROJECT/desktop.ini" ]
      [ -d "$DEV_PROJECT/target" ]
    done
  done
}

@test "dev junk: a preserved build tree leaves a single-line empty combined plan" {
  mkdir -p "$DEV_PROJECT/build" "$DEV_PROJECT/target" "$DEV_PROJECT/dist"
  : > "$DEV_PROJECT/build/.DS_Store"
  : > "$DEV_PROJECT/target/desktop.ini"
  : > "$DEV_PROJECT/dist/Thumbs.db"
  run run_zsh '
    cd "$DEV_PROJECT" || return 91
    _dev_confirm() { print -u2 PROMPT; return 97; }
    dev-clean-all --keep-build > "$HOME/out"
  '
  [ "$status" -eq 0 ]
  [ ! -s "$HOME/out" ]
  [ "${#lines[@]}" -eq 1 ]
  [[ "$output" == *"Nothing to clean under ~/project."* ]]
  [ -f "$DEV_PROJECT/build/.DS_Store" ]
  [ -f "$DEV_PROJECT/target/desktop.ini" ]
  [ -f "$DEV_PROJECT/dist/Thumbs.db" ]
}

@test "dev junk: a file in the artifact plan is counted once in combined category summaries" {
  : > "$DEV_PROJECT/.coverage.example:Zone.Identifier"
  : > "$DEV_PROJECT/Thumbs.db"
  run run_zsh 'cd "$DEV_PROJECT" && dev-clean-all --dry-run > "$HOME/out"'
  [ "$status" -eq 0 ]
  [ ! -s "$HOME/out" ]
  [[ "$output" == *"OS junk files: 1 target"* ]]
  [[ "$output" == *"Dry run: 2 targets planned; nothing was removed."* ]]
  [ "$(printf '%s\n' "$output" | grep -Fc '.coverage.example:Zone.Identifier')" -eq 1 ]
}

@test "dev junk: refuse a malformed scan before any out-of-scope reads or partial cleanup" {
  : > "$DEV_PROJECT/.DS_Store"
  : > "$DEV_PROJECT/README.md"
  mkdir -p "$DEV_PROJECT/.git"
  : > "$DEV_PROJECT/.git/desktop.ini"
  printf '\000\005\026\007' > "$HOME/._outside"
  ln -s "$HOME" "$DEV_PROJECT/alias"
  local mode
  for mode in truncated outside alias unrelated pruned; do
    export DEV_BROKEN_SCAN="$mode"
    run run_zsh '
      cd "$DEV_PROJECT" || return 91
      _dev_find() {
        printf "%s\0" "$DEV_PROJECT/.DS_Store"
        case "$DEV_BROKEN_SCAN" in
          truncated) printf "%s" "$DEV_PROJECT/desktop.ini" ;;
          outside) printf "%s\0" "$HOME/._outside" ;;
          alias) printf "%s\0" "$DEV_PROJECT/alias/._outside" ;;
          unrelated) printf "%s\0" "$DEV_PROJECT/README.md" ;;
          pruned) printf "%s\0" "$DEV_PROJECT/.git/desktop.ini" ;;
        esac
      }
      _dev_clean_appledouble() { print -r -- "$1" >> "$HOME/reads"; return 0; }
      _dev_confirm() { print -u2 PROMPT; return 97; }
      dev-clean-junk --yes > "$HOME/out"
    '
    [ "$status" -eq 1 ]
    [ ! -s "$HOME/out" ]
    [ ! -e "$HOME/reads" ]
    [[ "$output" != *PROMPT* && "$output" != *"Removal plan"* ]]
    [ -f "$DEV_PROJECT/.DS_Store" ]
    [ -f "$DEV_PROJECT/README.md" ]
    [ -f "$DEV_PROJECT/.git/desktop.ini" ]
    [ -f "$HOME/._outside" ]
  done
}
