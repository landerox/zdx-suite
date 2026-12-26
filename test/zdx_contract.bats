#!/usr/bin/env bats
# shellcheck disable=SC2016

setup() {
  load test_helper
  load core_options_test_helper
}

teardown() {
  cleanup_sandbox
}

@test "zdx contract: launcher loader is standalone, idempotent, and evaluator-free" {
  local source_file
  for source_file in zdx-common.zsh zdx-menu.zsh; do
    run zsh -n "$TEST_SUITE_ROOT/functions/$source_file"
    [ "$status" -eq 0 ]
  done

  run grep -Eq \
    '(^|[[:space:]])eval([[:space:]]|$)|git-common[.]zsh' \
    "$TEST_SUITE_ROOT/functions/zdx-common.zsh" \
    "$TEST_SUITE_ROOT/functions/zdx-menu.zsh"
  [ "$status" -eq 1 ]

  run zsh -f -c '
    emulate -R zsh
    source "$1/functions/zdx-menu.zsh" || exit
    (( ${+functions[_zdx_interactive]} \
      && ${+functions[_zdx_dispatch_suite]} )) || exit 1
    first_definition="${functions[zdx]}"
    source "$1/functions/zdx-menu.zsh" || exit
    [[ -n "${_ZDX_MENU_SOURCED:-}" \
      && "${functions[zdx]}" == "$first_definition" ]]
  ' _ "$TEST_SUITE_ROOT"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "zdx contract: missing exact-root common fails without a loaded sentinel" {
  local broken_root="$TEST_TEMP_DIR/broken-functions"
  mkdir -p "$broken_root"
  cp "$TEST_SUITE_ROOT/functions/zdx-menu.zsh" \
    "$broken_root/zdx-menu.zsh"

  run zsh -f -c '
    emulate -R zsh
    source "$1/zdx-menu.zsh"
    loader_rc=$?
    (( loader_rc != 0 )) || exit 1
    [[ -z "${_ZDX_MENU_SOURCED:-}" ]]
  ' _ "$broken_root"

  [ "$status" -eq 0 ]
  [[ "$output" == *"failed to load zdx-common.zsh"* ]]
}

@test "zdx contract: a forged common sentinel cannot bypass loader checks" {
  run zsh -f -c '
    emulate -R zsh
    typeset -g _ZDX_COMMON_SOURCED=1
    source "$1/functions/zdx-menu.zsh"
    loader_rc=$?
    (( loader_rc != 0 )) || exit 1
    [[ -z "${_ZDX_MENU_SOURCED:-}" ]]
  ' _ "$TEST_SUITE_ROOT"

  [ "$status" -eq 0 ]
  [[ "$output" == *"zdx-common.zsh loaded incompletely"* ]]
}

@test "zdx contract: help uses stderr and invalid grammar returns status 2" {
  run zsh -f -c '
    emulate -R zsh
    source "$1/functions/zdx-menu.zsh" || exit
    zdx --help >"$2/help.stdout" 2>"$2/help.stderr" || exit
    [[ ! -s "$2/help.stdout" && -s "$2/help.stderr" ]] || exit 1

    zdx-menu --help >"$2/menu-help.stdout" 2>"$2/menu-help.stderr" || exit
    [[ ! -s "$2/menu-help.stdout" && -s "$2/menu-help.stderr" ]] || exit 1

    zdx --unknown >/dev/null 2>&1
    (( $? == 2 )) || exit 1
    zdx-menu unexpected >/dev/null 2>&1
    (( $? == 2 )) || exit 1
    zdx help extra >/dev/null 2>&1
    (( $? == 2 ))
  ' _ "$TEST_SUITE_ROOT" "$TEST_TEMP_DIR"
  [ "$status" -eq 0 ]
}

@test "zdx contract: release version agrees across metadata CLI lock and changelog" {
  local project_version=""
  local commitizen_version=""
  local locked_version=""
  local changelog_version=""

  project_version=$(awk -F '"' '
    /^version = "/ { print $2; exit }
  ' "$TEST_SUITE_ROOT/pyproject.toml")
  commitizen_version=$(awk -F '"' '
    /^\[tool[.]commitizen\]$/ { in_commitizen=1; next }
    in_commitizen && /^version = "/ { print $2; exit }
  ' "$TEST_SUITE_ROOT/pyproject.toml")
  locked_version=$(awk -F '"' '
    /^name = "zdx-suite"$/ { in_zdx=1; next }
    in_zdx && /^version = "/ { print $2; exit }
  ' "$TEST_SUITE_ROOT/uv.lock")
  changelog_version=$(awk '
    /^## \[[0-9]+[.][0-9]+[.][0-9]+\]/ {
      version=$2
      gsub(/^\[|\]$/, "", version)
      print version
      exit
    }
  ' "$TEST_SUITE_ROOT/CHANGELOG.md")

  [ -n "$project_version" ]
  [ "$commitizen_version" = "$project_version" ]
  [ "$locked_version" = "$project_version" ]
  [ "$changelog_version" = "$project_version" ]
  grep -Fqx \
    "[$project_version]: https://github.com/landerox/zdx-suite/releases/tag/$project_version" \
    "$TEST_SUITE_ROOT/CHANGELOG.md"

  # The documents that name the current release name this one.
  local document named
  for document in AGENTS.md README.md docs/README.md docs/installation.md docs/suites.md; do
    named=$(grep -Eo '(ZDX |Version \*\*|the signed |verify-tag |refs/tags/)[0-9]+[.][0-9]+[.][0-9]+' \
      "$TEST_SUITE_ROOT/$document" | sed 's/.*[^0-9.]//' | sort -u)
    [ "$named" = "$project_version" ] \
      || { printf '%s names %s\n' "$document" "$named"; false; }
  done

  run zsh -f -c '
    emulate -R zsh
    source "$1/functions/zdx-menu.zsh" || exit
    zdx --version
  ' _ "$TEST_SUITE_ROOT"
  [ "$status" -eq 0 ]
  [ "$output" = "ZDX (Zsh Developer Experience) v$project_version" ]
}

@test "zdx contract: release checksum remains portable after asset download" {
  local workflow="$TEST_SUITE_ROOT/.github/workflows/release.yml"

  grep -Fq 'archive_name="zdx-${version}.tar.gz"' "$workflow"
  grep -Fq 'archive="dist/${archive_name}"' "$workflow"
  grep -Fq 'cd dist' "$workflow"
  grep -Fq \
    'sha256sum "${archive_name}" > "${archive_name}.sha256"' \
    "$workflow"
  grep -Fq \
    'sha256sum --check "${archive_name}.sha256"' \
    "$workflow"
  run grep -Fq \
    'sha256sum "${archive}" > "${archive}.sha256"' \
    "$workflow"
  [ "$status" -eq 1 ]
}

@test "zdx contract: local push and CI share the full quality gate" {
  local justfile="$TEST_SUITE_ROOT/Justfile"
  local pre_commit="$TEST_SUITE_ROOT/.pre-commit-config.yaml"
  local workflow="$TEST_SUITE_ROOT/.github/workflows/lint.yml"

  grep -Fqx 'check: lock-check lint primitives-check pre-commit-run audit test' "$justfile"
  grep -Fqx '    uv lock --check' "$justfile"
  grep -Fqx \
    '    uv run --locked pre-commit run --files "${files[@]}"' "$justfile"
  grep -Fq \
    'uv export --locked --quiet --format requirements-txt' "$justfile"
  grep -Fq \
    'uv run --locked pip-audit --disable-pip --requirement' "$justfile"
  grep -Fqx '    typeset -a bats_options=(--print-output-on-failure)' "$justfile"
  grep -Fqx '    (( $# > 0 )) || set -- test/' "$justfile"
  grep -Fqx '    "${session_runner[@]}" bats "${bats_options[@]}" "$@" </dev/null &' "$justfile"
  grep -Fqx \
    'default_install_hook_types: [pre-commit, commit-msg, pre-push]' \
    "$pre_commit"
  grep -Fqx 'minimum_pre_commit_version: "4.7.0"' "$pre_commit"
  grep -Fqx 'default_stages: [pre-commit]' "$pre_commit"
  awk '
    function verify() {
      if (hook_id == "") return
      if (hook_id == "conventional-pre-commit") {
        if (hook_stage != "commit-msg") invalid=1
      } else if (hook_id == "repository-quality-gates") {
        if (hook_stage != "pre-push") invalid=1
      } else if (hook_alias ~ /-(tree|history)$/) {
        if (hook_stage != "manual") invalid=1
        manual_count++
      } else if (hook_stage != "pre-commit") {
        invalid=1
      }
    }
    /^      - id: / {
      verify()
      hook_id=$3
      hook_alias=""
      hook_stage=""
      hook_count++
      next
    }
    /^        alias: / {
      hook_alias=$2
    }
    /^        stages: \[[a-z-]+\]$/ {
      hook_stage=$2
      gsub(/^\[|\]$/, "", hook_stage)
    }
    END {
      verify()
      exit invalid || hook_count != 24 || manual_count != 3
    }
  ' "$pre_commit"
  grep -Fq 'entry: just check' "$pre_commit"
  grep -Fq 'stages: [pre-push]' "$pre_commit"
  grep -Fq 'run: uv sync --locked' "$workflow"
  # The commit hooks for secrets, size and conflict markers see only the
  # staged change, so CI runs their manual variants over committed content.
  grep -Fq 'run: uv run --locked pre-commit run --hook-stage manual --all-files' "$workflow"
  grep -Fq 'run: just check' "$workflow"
  # GNU parallel lets the CI gate run the suite with `bats --jobs`.
  grep -Fq 'sudo apt-get install -y bats fzf just parallel zsh' "$workflow"
}

@test "zdx contract: file hooks receive tracked and new paths literally, including leading dashes" {
  local project="$TEST_TEMP_DIR/hooks"
  mkdir -p "$project/.github/workflows"
  cp "$TEST_SUITE_ROOT/Justfile" "$project/"
  git -C "$project" init -q
  printf '%s\n' 'local-only/' > "$project/.gitignore"
  mkdir "$project/local-only"
  touch "$project/owned.zsh" "$project/deleted.zsh" "$project/local-only/secret"
  git -C "$project" add -- owned.zsh deleted.zsh
  rm "$project/deleted.zsh"
  touch "$project/.github/workflows/new file.yml" "$project/--help" "$project/"$'two\nlines'
  export ZDX_TEST_HOOK_CALL="$TEST_TEMP_DIR/argv"
  printf '#!%s\n' "$BASH" > "$TEST_MOCK_BIN/uv"
  cat >> "$TEST_MOCK_BIN/uv" <<'MOCK'
printf '%s\0' "$@" > "$ZDX_TEST_HOOK_CALL"
exit 47
MOCK
  chmod -- 700 "$TEST_MOCK_BIN/uv"
  run just --justfile "$project/Justfile" pre-commit-run
  [ "$status" -eq 47 ]
  local arg
  local -a args=()
  while IFS= read -r -d '' arg; do args+=("$arg"); done < "$ZDX_TEST_HOOK_CALL"
  [ "${args[*]:0:5}" = 'run --locked pre-commit run --files' ]
  [ "${#args[@]}" -eq 11 ]
  local expected found
  for expected in 'owned.zsh' '.github/workflows/new file.yml' '--help' $'two\nlines' 'Justfile' '.gitignore'; do
    found=0
    for arg in "${args[@]:5}"; do
      if [[ "$arg" == "./$expected" ]]; then found=1; fi
    done
    [ "$found" -eq 1 ]
  done
}

@test "zdx contract: the optional formatter handles only present Bash sources in the working tree" {
  local project="$TEST_TEMP_DIR/format" recipe flag
  local helper=$'test/two\nlines.bash'
  mkdir -p "$project/scripts" "$project/test"
  cp "$TEST_SUITE_ROOT/Justfile" "$project/"
  git -C "$project" init -q
  printf '%s\n' 'test/local.bash' > "$project/.gitignore"
  touch "$project/scripts/install.sh" "$project/functions.zsh" "$project/test/deleted.bash"
  git -C "$project" add -- scripts/install.sh functions.zsh test/deleted.bash
  rm "$project/test/deleted.bash"
  touch "$project/$helper" "$project/test/local.bash" "$project/test/menu.bats"
  ln -s ../functions.zsh "$project/test/link.bash"
  export ZDX_TEST_FORMATTER_ARGS="$TEST_TEMP_DIR/format-args"
  printf '#!%s\n' "$BASH" > "$TEST_MOCK_BIN/shfmt"
  cat >> "$TEST_MOCK_BIN/shfmt" <<'MOCK'
printf '%s\0' "$@" > "$ZDX_TEST_FORMATTER_ARGS"
exit 42
MOCK
  chmod -- 700 "$TEST_MOCK_BIN/shfmt"
  for recipe in fmt-check fmt; do
    flag=-d
    if [ "$recipe" = fmt ]; then flag=-w; fi
    run just --justfile "$project/Justfile" "$recipe"
    [ "$status" -eq 42 ]
    local arg
    local -a args=()
    while IFS= read -r -d '' arg; do args+=("$arg"); done < "$ZDX_TEST_FORMATTER_ARGS"
    [ "${args[*]:0:7}" = "-ln=bash -i 2 -ci -bn $flag --" ]
    [ "${#args[@]}" -eq 9 ]
    if [ "${args[7]}" = "./$helper" ]; then
      [ "${args[8]}" = './scripts/install.sh' ]
    else
      [ "${args[7]}" = './scripts/install.sh' ]
      [ "${args[8]}" = "./$helper" ]
    fi
  done
}

@test "zdx contract: just test runs BATS in parallel only with GNU parallel" {
  local project="$TEST_TEMP_DIR/just-test"
  local tools="$TEST_TEMP_DIR/just-test-tools"
  local with_gnu="$TEST_TEMP_DIR/just-test-gnu"
  local with_other="$TEST_TEMP_DIR/just-test-other"
  local just_bin="" tool=""
  just_bin=$(command -v just)
  mkdir -p "$project/test" "$tools" "$with_gnu" "$with_other"
  cp "$TEST_SUITE_ROOT/Justfile" "$project/"
  # Keep session tools off PATH to cover the announced fallback too. The
  # real GNU parallel stays off PATH so every case controls its discovery.
  for tool in zsh getconf; do
    ln -s "$(command -v "$tool")" "$tools/$tool"
  done
  printf '#!/bin/sh\nprintf "[%%s]" "$@"\nprintf "\\n"\nexit "${MOCK_BATS_STATUS:-0}"\n' > "$tools/bats"
  printf '#!/bin/sh\nprintf "GNU parallel 20231122\\n"\n' > "$with_gnu/parallel"
  printf '#!/bin/sh\nprintf "usage: parallel [OPTIONS] command -- arguments\\n" >&2\nexit 1\n' \
    > "$with_other/parallel"
  chmod +x "$tools/bats" "$with_gnu/parallel" "$with_other/parallel"

  run env PATH="$with_gnu:$tools" BATS_JOBS=3 \
    "$just_bin" --justfile "$project/Justfile" --working-directory "$project" test
  [ "$status" -eq 0 ]
  [[ "$output" == *"Neither setsid nor Perl is installed; BATS keeps the controlling terminal and parallel jobs may stop."* ]]
  [ "${lines[${#lines[@]}-1]}" = "[--print-output-on-failure][--jobs][3][test/]" ]

  run env PATH="$with_gnu:$tools" BATS_JOBS=1 \
    "$just_bin" --justfile "$project/Justfile" --working-directory "$project" \
    test test/a.bats 'test/b c.bats'
  [ "$status" -eq 0 ]
  [ "${lines[${#lines[@]}-1]}" = "[--print-output-on-failure][test/a.bats][test/b c.bats]" ]

  run env PATH="$with_other:$tools" BATS_JOBS=4 \
    "$just_bin" --justfile "$project/Justfile" --working-directory "$project" test
  [ "$status" -eq 0 ]
  [[ "$output" == *"GNU parallel is not installed; running the BATS suite serially."* ]]
  [ "${lines[${#lines[@]}-1]}" = "[--print-output-on-failure][test/]" ]

  run env PATH="$with_gnu:$tools" BATS_JOBS=two \
    "$just_bin" --justfile "$project/Justfile" --working-directory "$project" test
  [ "$status" -eq 2 ]
  [[ "$output" == *"BATS_JOBS must be a positive integer, not 'two'."* ]]
  [[ "$output" != *"[--print-output-on-failure]"* ]]

  run env PATH="$tools" BATS_JOBS=1 MOCK_BATS_STATUS=23 \
    "$just_bin" --justfile "$project/Justfile" --working-directory "$project" test
  [ "$status" -eq 23 ]
  [[ "$output" == *"[--print-output-on-failure][test/]"* ]]
}

@test "zdx contract: the local gate rejects a stale lock without rewriting it" {
  local stale_project="$TEST_TEMP_DIR/stale-lock-project"
  mkdir -p "$stale_project"
  cp "$TEST_SUITE_ROOT/Justfile" \
    "$TEST_SUITE_ROOT/README.md" \
    "$TEST_SUITE_ROOT/pyproject.toml" \
    "$TEST_SUITE_ROOT/uv.lock" \
    "$stale_project/"
  # Change only the first matching line, the project version, to one that no
  # release uses, so the copied lock is stale whatever the current version is.
  perl -0pi -e 's/^version = "[^"]*"/version = "999.0.0"/m' \
    "$stale_project/pyproject.toml"
  grep -qx 'version = "999.0.0"' "$stale_project/pyproject.toml"

  local lock_before=""
  lock_before=$(sha256_file "$stale_project/uv.lock")

  run bash -c 'cd "$1" && just lock-check' _ "$stale_project"

  [ "$status" -ne 0 ]
  [ "$(sha256_file "$stale_project/uv.lock")" = "$lock_before" ]
  [[ "$output" == *"lock"* || "$output" == *"Lock"* ]]
}

@test "zdx contract: the centralized user-config template remains installable" {
  local template_path="$TEST_SUITE_ROOT/.config/zdx/config.zsh.example"
  local installer_home="$TEST_TEMP_DIR/installer home"
  local custom_root="$installer_home/.oh-my-zsh/custom"

  [ -f "$template_path" ]
  [ ! -e "$TEST_SUITE_ROOT/config.zsh.example" ]
  run zsh -fn -- "$template_path"
  [ "$status" -eq 0 ]
  grep -Fxq '# DEV_ALLOW_EPHEMERAL=0' "$template_path"
  grep -Fxq '# SYS_APT_AUTOMATIC_TAKEOVER=1' "$template_path"
  # Every setting the template documents is one the product reads.
  local setting="" settings=""
  settings=$(sed -nE 's/^# ([A-Z][A-Z0-9_]*)=.*/\1/p' "$template_path" | LC_ALL=C sort -u)
  [ -n "$settings" ]
  while IFS= read -r setting; do
    grep -rqE "(^|[^A-Za-z0-9_])${setting}([^A-Za-z0-9_]|\$)" \
      "$TEST_SUITE_ROOT/functions.zsh" "$TEST_SUITE_ROOT/functions" || {
      printf 'the template documents %s, which no product file reads\n' "$setting" >&2
      return 1
    }
  done <<< "$settings"
  grep -Fq \
    '.config/zdx/config.zsh.example' \
    "$TEST_SUITE_ROOT/README.md"

  mkdir -p "$custom_root/plugins"
  printf '# Controlled Oh My Zsh entrypoint fixture.\n' \
    > "$installer_home/.oh-my-zsh/oh-my-zsh.sh"
  local -a install_env=(
    "HOME=$installer_home" "ZDOTDIR=$installer_home"
    "ZSH=$installer_home/.oh-my-zsh" "ZSH_CUSTOM=$custom_root"
  )
  local plugin="$custom_root/plugins/zdx-suite"
  local settings="$installer_home/.config/zdx/config.zsh"
  printf '# Keep the user profile unchanged.\n' > "$installer_home/.zshrc"
  cp "$installer_home/.zshrc" "$TEST_TEMP_DIR/profile.before"

  run env "${install_env[@]}" zsh -f "$TEST_SUITE_ROOT/scripts/install.zsh" --dry-run
  [ "$status" -eq 0 ]
  [ ! -L "$plugin" ]
  [ ! -e "$plugin" ]
  [ ! -e "$installer_home/.config" ]

  run env "${install_env[@]}" bash "$TEST_SUITE_ROOT/scripts/install.sh" --yes
  [ "$status" -eq 0 ]
  [ -L "$plugin" ]
  [[ "$plugin" -ef "$TEST_SUITE_ROOT" ]]
  cmp "$template_path" "$settings"
  [ "$(file_mode "${settings%/*}")" = 700 ]
  [ "$(file_mode "$settings")" = 600 ]

  local initial_link initial_settings
  initial_link=$(file_identity "$plugin")
  initial_settings=$(file_identity "$settings")
  run env "${install_env[@]}" zsh -f "$TEST_SUITE_ROOT/scripts/install.zsh" --yes
  [ "$status" -eq 0 ]
  [ "$(file_identity "$plugin")" = "$initial_link" ]
  [ "$(file_identity "$settings")" = "$initial_settings" ]
  cmp "$TEST_TEMP_DIR/profile.before" "$installer_home/.zshrc"

  # Exercise the installed link with real completions and lazy dispatch.
  unset FPATH
  run env "${install_env[@]}" zsh -f -c '
    emulate -R zsh
    unset TEST_TEMP_DIR BATS_TEST_DIRNAME
    autoload -Uz compinit
    compinit -D -i || exit 1
    source "$ZSH_CUSTOM/plugins/zdx-suite/zdx-suite.plugin.zsh" || exit 2
    [[ "$_comps[dev-clean-junk]" == _dev-menu ]] || exit 3
    [[ "$_comps[sys-info]" == _sys-menu ]] || exit 4
    [[ "$_comps[zdx]" == _zdx-menu ]] || exit 5
    zdx dev dev-clean-junk --help > "$HOME/help.data" || exit 6
    [[ ! -s "$HOME/help.data" ]] || exit 7
    (( ${+functions[_dev_dispatch]} && ! ${+functions[_sys_dispatch]} ))
  '
  [ "$status" -eq 0 ]
  [[ "$output" == *"Usage: dev-clean-junk"* ]]
}

@test "zdx contract: eager and lazy shells expose only the three menus and reject unregistered routes" {
  local mode
  for mode in 0 1; do
    run zsh -f -c '
      emulate -R zsh
      unset TEST_TEMP_DIR BATS_TEST_DIRNAME
      export ZDX_EAGER_LOAD="$2"
      source "$1/functions.zsh" || exit 1
      menus=(${(ok)functions[(I)*-menu]})
      [[ "${(j: :)menus}" == "dev-menu sys-menu zdx-menu" ]] || exit 1
      marker="$3"
      arbitrary-menu() { print -r -- invoked > "$marker"; }
      for route in vpn git arbitrary; do
        zdx "$route" >/dev/null 2>&1
        [[ $? == 2 ]] || exit 1
      done
      for suite in dev sys; do
        zdx "$suite" --help >/dev/null 2>&1 || exit 1
      done
    ' _ "$TEST_SUITE_ROOT" "$mode" "$TEST_TEMP_DIR/unregistered-invoked"
    [ "$status" -eq 0 ]
    [ ! -e "$TEST_TEMP_DIR/unregistered-invoked" ]
  done
}

@test "zdx contract: built-in dispatch forwards shell-bearing arguments literally" {
  run zsh -f -c '
    emulate -R zsh
    source "$1/functions/zdx-menu.zsh" || exit
    sys-menu() {
      printf "count=%d\n" "$#"
      local argument=""
      for argument in "$@"; do
        printf "<%s>\n" "$argument"
      done
    }
    zdx sys "$(printf "%s" "\$(touch $2/evaluated)")" \
      "semi; touch $2/separated" "two words"
  ' _ "$TEST_SUITE_ROOT" "$TEST_TEMP_DIR"

  [ "$status" -eq 0 ]
  [[ "$output" == *"count=3"* ]]
  [[ "$output" == *'<$(touch '*"/evaluated)>"* ]]
  [[ "$output" == *"<semi; touch "*"separated>"* ]]
  [[ "$output" == *"<two words>"* ]]
  [ ! -e "$TEST_TEMP_DIR/evaluated" ]
  [ ! -e "$TEST_TEMP_DIR/separated" ]
}

@test "zdx contract: forged menu selection is outside the exact snapshot" {
  run zsh -f -c '
    emulate -R zsh
    export PATH="$2:$PATH"
    source "$1/functions/zdx-menu.zsh" || exit
    _zdx_fzf_capture() {
      REPLY="Injected|sys|not from the model"
      return 0
    }
    sys-menu() {
      print -r -- "UNEXPECTED_DISPATCH"
    }
    zdx-menu
  ' _ "$TEST_SUITE_ROOT" "$TEST_MOCK_BIN"

  [ "$status" -eq 1 ]
  [[ "$output" == *"not in the ZDX menu snapshot"* ]]
  [[ "$output" != *"UNEXPECTED_DISPATCH"* ]]
}

@test "zdx contract: exact menu row reaches the fixed built-in dispatcher" {
  run zsh -f -c '
    emulate -R zsh
    export PATH="$2:$PATH"
    source "$1/functions/zdx-menu.zsh" || exit
    _zdx_fzf_capture() {
      local menu_input=""
      menu_input=$(<&0)
      local menu_row=""
      for menu_row in "${(@f)menu_input}"; do
        if [[ "$menu_row" == *"|sys|"* ]]; then
          REPLY="$menu_row"
          return 0
        fi
      done
      return 1
    }
    sys-menu() {
      print -r -- "fixed-git-route"
    }
    zdx-menu
  ' _ "$TEST_SUITE_ROOT" "$TEST_MOCK_BIN"

  [ "$status" -eq 0 ]
  [[ "$output" == *"fixed-git-route"* ]]
}

@test "zdx contract: cancellation succeeds and private capture is removed" {
  export MOCK_FZF_MODE="cancel"
  export MOCK_FZF_STATUS="130"

  run zsh -f -c '
    emulate -R zsh
    export HOME="$2"
    export PATH="$3:$PATH"
    export TMPDIR="$HOME/tmp"
    mkdir -p "$TMPDIR"
    source "$1/functions/zdx-menu.zsh" || exit
    _zdx_fzf() {
      command cat >/dev/null
      local -a captures=("$TMPDIR"/zdx-zdx-fzf.*(N/))
      (( ${#captures} == 1 )) || return 91
      print -r -- "$captures[1]" > "$HOME/capture-created"
      return 130
    }
    zdx-menu || exit
    [[ -s "$HOME/capture-created" ]] || exit 92
    local -a leftovers=("$TMPDIR"/zdx-zdx-fzf.*(N))
    (( ${#leftovers[@]} == 0 ))
  ' _ "$TEST_SUITE_ROOT" "$HOME" "$TEST_MOCK_BIN"

  [ "$status" -eq 0 ]
}

@test "zdx contract: NO_COLOR and dumb-terminal diagnostics contain no ANSI" {
  run zsh -f -c '
    emulate -R zsh
    export NO_COLOR=1
    source "$1/functions/zdx-menu.zsh" || exit
    _zdx_error "unsafe %s text"
  ' _ "$TEST_SUITE_ROOT"

  [ "$status" -eq 0 ]
  [[ "$output" == *"✘ unsafe %s text"* ]]
  [[ "$output" != *$'\033'* ]]

  run zsh -f -c '
    emulate -R zsh
    unset NO_COLOR
    export TERM=dumb
    source "$1/functions/zdx-menu.zsh" || exit
    _zdx_error "plain dumb terminal"
  ' _ "$TEST_SUITE_ROOT"

  [ "$status" -eq 0 ]
  [[ "$output" == *"✘ plain dumb terminal"* ]]
  [[ "$output" != *$'\033'* ]]
  grep -Fq \
    '"${TERM:-}" != "dumb"' \
    "$TEST_SUITE_ROOT/functions/zdx-common.zsh"
}

@test "zdx contract: row helpers reject delimiter and newline injection" {
  run zsh -f -c '
    emulate -R zsh
    source "$1/functions/zdx-menu.zsh" || exit
    _zdx_menu_entry "Unsafe|Label" git "description" >/dev/null 2>&1
    (( $? == 2 )) || exit 1
    _zdx_menu_section "Unsafe"$'\''\n'\''"Title" "description" \
      >/dev/null 2>&1
    (( $? == 2 ))
  ' _ "$TEST_SUITE_ROOT"

  [ "$status" -eq 0 ]
}

@test "core match state: launcher-entry preserves seeded caller state" {
  run core_options_regex_probe 'launcher-entry' seeded
  [ "$status" -eq 0 ]
}

@test "core match state: launcher-entry preserves unset caller state" {
  run core_options_regex_probe 'launcher-entry' unset
  [ "$status" -eq 0 ]
}

@test "core match state: release-checkout preserves seeded caller state" {
  run core_options_regex_probe 'release-checkout' seeded
  [ "$status" -eq 0 ]
}

@test "core match state: release-checkout preserves unset caller state" {
  run core_options_regex_probe 'release-checkout' unset
  [ "$status" -eq 0 ]
}

# Record accidental execution at the parser boundary without opening a picker,
# probing the host, or persisting telemetry. Product code still parses the call.
_routing_grammar_fixture() {
  ROUTING_GUARDS="$TEST_TEMP_DIR/routing-guards.zsh"
  export ROUTING_GUARDS
  cat > "$ROUTING_GUARDS" <<'ZSH'
_zdx_interactive() {
  print -r -- picker >> "$HOME/routing.events"
  return "${ROUTING_PICKER_RC:-0}"
}
_timed() {
  print -r -- timer >> "$HOME/routing.events"
  return 97
}
_log_telemetry() {
  print -r -- telemetry >> "$HOME/routing.events"
  return 97
}
_zdx_release_checkout() {
  print -r -- version >> "$HOME/routing.events"
  return 97
}
ZSH
}

_routing_grammar_rejected() {
  _routing_grammar_fixture
  run zsh -f -c '
    emulate -R zsh
    cd "$HOME" || exit 90
    source "$1/functions.zsh" || exit 91
    source "$ROUTING_GUARDS" || exit 92
    ZDX_TELEMETRY=1
    shift
    "$@" > "$HOME/call.out" 2> "$HOME/call.err"
    route_rc=$?
    print -r -- "status=$route_rc stderr=$([[ -s "$HOME/call.err" ]] && print present || print absent)"
    [[ "$route_rc" == 2 && ! -s "$HOME/call.out" && -s "$HOME/call.err" ]] || exit 93
    [[ ! -s "$HOME/routing.events" ]] || exit 94
    [[ ! -e "$HOME/.config/zdx/telemetry.json" ]] || exit 95
  ' _ "$TEST_SUITE_ROOT" "$@"
  [ "$status" -eq 0 ]
  [ "$output" = 'status=2 stderr=present' ]
}

@test "routing grammar: zdx rejects a sole explicit empty argument without execution" {
  _routing_grammar_rejected zdx ""
}

@test "routing grammar: zdx rejects an empty first argument before trailing arguments" {
  _routing_grammar_rejected zdx "" --help ignored
}

@test "routing grammar: zdx-menu rejects a sole explicit empty argument without a picker" {
  _routing_grammar_rejected zdx-menu ""
}

@test "routing grammar: zdx-menu rejects an empty first argument before trailing arguments" {
  _routing_grammar_rejected zdx-menu "" --help ignored
}

@test "routing grammar: the launcher rejects the section sentinel as a direct route" {
  _routing_grammar_rejected zdx :
}

@test "routing grammar: the launcher rejects the section sentinel with trailing arguments" {
  _routing_grammar_rejected zdx : --help ignored
}

@test "routing grammar: plausible unknown and colon-containing routes fail before execution" {
  local entrypoint token
  for entrypoint in zdx zdx-menu; do
    for token in unregistered-route-123 sys:sys-info :unknown; do
      _routing_grammar_rejected "$entrypoint" "$token" extra
    done
  done
}

@test "routing grammar: wrapper help and option arity errors fail before execution" {
  local entrypoint help_token
  for entrypoint in zdx zdx-menu; do
    _routing_grammar_rejected "$entrypoint" --unknown
    for help_token in -h --help; do
      _routing_grammar_rejected "$entrypoint" "$help_token" extra
    done
  done
  _routing_grammar_rejected zdx help extra
  _routing_grammar_rejected zdx --version extra
  _routing_grammar_rejected zdx -v extra
  _routing_grammar_rejected zdx version extra
  # zdx-menu deliberately has only -h and --help, unlike zdx.
  _routing_grammar_rejected zdx-menu help
}

@test "routing grammar: recognized help spellings are quiet data and perform no execution" {
  _routing_grammar_fixture
  local entrypoint help_token
  for entrypoint in zdx zdx-menu; do
    for help_token in -h --help help; do
      [ "$entrypoint" != zdx-menu ] || [ "$help_token" != help ] || continue
      run zsh -f -c '
        emulate -R zsh
        cd "$HOME" || exit 90
        source "$1/functions.zsh" || exit 91
        source "$ROUTING_GUARDS" || exit 92
        ZDX_TELEMETRY=1
        "$2" "$3" > "$HOME/help.out" 2> "$HOME/help.err"
        help_rc=$?
        [[ "$help_rc" == 0 && ! -s "$HOME/help.out" && -s "$HOME/help.err" ]] || exit 93
        [[ "$(<"$HOME/help.err")" == *Usage:* ]] || exit 94
        [[ ! -s "$HOME/routing.events" && ! -e "$HOME/.config/zdx/telemetry.json" ]] || exit 95
      ' _ "$TEST_SUITE_ROOT" "$entrypoint" "$help_token"
      [ "$status" -eq 0 ]
      [ -z "$output" ]
    done
  done
}

@test "routing grammar: no-argument launcher calls retain interactive dispatch and its status" {
  _routing_grammar_fixture
  run zsh -f -c '
    emulate -R zsh
    cd "$HOME" || exit 90
    source "$1/functions.zsh" || exit 91
    source "$ROUTING_GUARDS" || exit 92
    local entrypoint picker_rc route_rc
    for picker_rc in 0 17; do
      ROUTING_PICKER_RC="$picker_rc"
      for entrypoint in zdx zdx-menu; do
        "$entrypoint" > "$HOME/call.out" 2> "$HOME/call.err"
        route_rc=$?
        [[ "$route_rc" == "$picker_rc" ]] || exit 93
        [[ ! -s "$HOME/call.out" && ! -s "$HOME/call.err" ]] || exit 94
      done
    done
    [[ "$(<"$HOME/routing.events")" == $'\''picker\npicker\npicker\npicker'\'' ]] || exit 95
    [[ ! -e "$HOME/.config/zdx/telemetry.json" ]] || exit 96
  ' _ "$TEST_SUITE_ROOT"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "routing grammar: canonical launcher routes preserve literal empty colon and shell-bearing operands" {
  _routing_grammar_fixture
  run zsh -f -c '
    emulate -R zsh
    cd "$HOME" || exit 90
    source "$1/functions.zsh" || exit 91
    source "$ROUTING_GUARDS" || exit 92
    _zdx_route_test_arguments() {
      print -r -- "owner=$1"
      shift
      print -r -- "count=$#"
      printf "<%s>\n" "$@"
      return 7
    }
    sys-menu() { _zdx_route_test_arguments sys "$@"; }
    dev-menu() { _zdx_route_test_arguments dev "$@"; }
    local owner route_rc
    for owner in sys dev; do
      zdx "$owner" "" : "two words" "\$(touch $HOME/evaluated)" > "$HOME/call.out" 2> "$HOME/call.err"
      route_rc=$?
      [[ "$route_rc" == 7 && ! -s "$HOME/call.err" ]] || exit 93
      print -r -- "$(<"$HOME/call.out")"
    done
    [[ ! -e "$HOME/evaluated" && ! -s "$HOME/routing.events" ]] || exit 94
    [[ ! -e "$HOME/.config/zdx/telemetry.json" ]] || exit 95
  ' _ "$TEST_SUITE_ROOT"
  [ "$status" -eq 0 ]
  local owner
  for owner in sys dev; do
    [[ "$output" == *"owner=$owner"$'\ncount=4\n<>\n<:>\n<two words>\n<$(touch '"$HOME/evaluated)>"* ]]
  done
  [ ! -e "$HOME/evaluated" ]
}
