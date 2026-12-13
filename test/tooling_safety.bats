#!/usr/bin/env bats

# Exercise publication against a disposable checkout. The hooks below run at
# real filesystem boundaries, so an edit never depends on scheduling or sleep.
setup() {
  load test_helper
  export COPY="$TEST_TEMP_DIR/working copy"
  mkdir -p "$COPY/test" "$TEST_TEMP_DIR/tools"
  cp -R "$TEST_SUITE_ROOT"/{functions,functions.zsh,scripts,completions} "$COPY/"
  cp -R "$TEST_SUITE_ROOT/test/fixtures" "$TEST_SUITE_ROOT/test/dev_contract.bats" "$COPY/test/"
  export FIRST="completions/_dev-menu" SECOND="functions.zsh"
  export REAL_CHMOD REAL_MV
  REAL_CHMOD=$(command -v chmod)
  REAL_MV=$(command -v mv)
  export GENERATOR="$COPY/scripts/command-surface.zsh"
  cp -R "$COPY" "$TEST_TEMP_DIR/original"
}

teardown() {
  cleanup_sandbox
}

generate() {
  PATH="$TEST_TEMP_DIR/tools:$PATH" zsh -f "$GENERATOR" new \
    --after dev-run-tests --label "Run Probe Checks" --description "Run the probe checks." \
    dev dev-run-probe dev-checks.zsh read-only >"$HOME/out" 2>"$HOME/err"
}

intervene_during_staging() {
  {
    printf '#!%s\n' "$BASH"
    cat <<'SH'
set -eu
"$REAL_CHMOD" "$@"
[[ ! -e "$HOME/intervened" ]] || exit 0
touch "$HOME/intervened"
case "$ACTION" in
  append) printf '\n' >> "$COPY/$FIRST" ;;
  swap-stage)
    stage=${!#}
    "$REAL_MV" "$stage" "$HOME/staged"
    printf 'other file\n' > "$stage"
    printf '%s\n' "$stage" > "$HOME/replacement-path"
    ;;
  replace)
    cp -p "$COPY/$FIRST" "$HOME/replacement"
    "$REAL_MV" "$HOME/replacement" "$COPY/$FIRST"
    ;;
  compete)
    if zsh -f "$GENERATOR" new --label "Inspect Project" --description "Inspect the project." \
      dev dev-run-second dev-checks.zsh read-only >"$HOME/other-out" 2>"$HOME/other-err"; then
      exit 91
    fi
    ;;
esac
SH
  } > "$TEST_TEMP_DIR/tools/chmod"
  chmod -- 700 "$TEST_TEMP_DIR/tools/chmod"
}

@test "new-command: a trailing newline saved during staging is preserved before any publication" {
  export ACTION=append
  intervene_during_staging
  run generate
  [ "$status" -eq 1 ]
  [ -e "$HOME/intervened" ]
  grep -Fq "$FIRST changed" "$HOME/err"
  printf '\n' >> "$TEST_TEMP_DIR/original/$FIRST"
  diff -r "$TEST_TEMP_DIR/original" "$COPY"
}

@test "new-command: an identical replacement has a different identity and stops the plan" {
  local before
  before=$(file_identity "$COPY/$FIRST")
  export ACTION=replace
  intervene_during_staging
  run generate
  [ "$status" -eq 1 ]
  [ "$before" != "$(file_identity "$COPY/$FIRST")" ]
  grep -Fq "$FIRST changed" "$HOME/err"
  diff -r "$TEST_TEMP_DIR/original" "$COPY"
}

@test "new-command: a NUL in an input stops publication without truncating that file" {
  printf '\0extra\n' >> "$COPY/$SECOND"
  printf '\0extra\n' >> "$TEST_TEMP_DIR/original/$SECOND"
  run generate
  [ "$status" -eq 1 ]
  grep -Fq "cannot safely read $SECOND" "$HOME/err"
  diff -r "$TEST_TEMP_DIR/original" "$COPY"
}

@test "new-command: another generator cannot publish while a writer holds the checkout" {
  export ACTION=compete
  intervene_during_staging
  run generate
  [ "$status" -eq 0 ]
  grep -Fq 'another generator' "$HOME/other-err"
  grep -Fq 'dev-run-probe ' "$COPY/$SECOND"
  run grep -Fq 'dev-run-second ' "$COPY/$SECOND"
  [ "$status" -eq 1 ]
}

@test "new-command: cleanup leaves another writer's replacement of a stage untouched" {
  export ACTION=swap-stage
  intervene_during_staging
  run generate
  [ "$status" -eq 1 ]
  [ -e "$HOME/staged" ]
  local replacement
  replacement=$(cat "$HOME/replacement-path")
  [ "$(cat "$replacement")" = "other file" ]
  grep -Fq 'replaced staging path' "$HOME/err"
  mv "$replacement" "$HOME/other"
  diff -r "$TEST_TEMP_DIR/original" "$COPY"
}

@test "primitive sync: a linked target never redirects publication outside the checkout" {
  local shared="$COPY/functions/dev-common.zsh"
  mv "$shared" "$HOME/outside"
  perl -pi -e 's/^# >>> zdx-primitive picker-capture$/$&\n# drift/' "$HOME/outside"
  ln -s "$HOME/outside" "$shared"
  cp "$HOME/outside" "$HOME/expected"
  run zsh -f "$COPY/scripts/sync-primitives.zsh"
  [ "$status" -eq 1 ]
  [[ "$output" == *"functions/dev-common.zsh"* ]]
  [ -L "$shared" ]
  cmp "$HOME/expected" "$HOME/outside"
}

@test "primitive sync: a second hard link prevents replacement even when both names are regular" {
  local shared="$COPY/functions/dev-common.zsh"
  perl -pi -e 's/^# >>> zdx-primitive picker-capture$/$&\n# drift/' "$shared"
  cp "$shared" "$TEST_TEMP_DIR/original/functions/dev-common.zsh"
  ln "$shared" "$HOME/second-name"
  run zsh -f "$COPY/scripts/sync-primitives.zsh"
  [ "$status" -eq 1 ]
  [[ "$output" == *"functions/dev-common.zsh"* ]]
  [ "$shared" -ef "$HOME/second-name" ]
  diff -r "$TEST_TEMP_DIR/original" "$COPY"
}

intervene_during_publication() {
  {
    printf '#!%s\n' "$BASH"
    cat <<'SH'
set -eu
target=${!#}
if [[ "$target" == "$COPY/$SECOND" && "$ACTION" == fail ]]; then
  exit 73
fi
"$REAL_MV" "$@"
if [[ "$target" == "$COPY/$FIRST" && "$ACTION" == edit ]]; then
  printf '# editor save\n' >> "$COPY/$SECOND"
fi
SH
  } > "$TEST_TEMP_DIR/tools/mv"
  chmod -- 700 "$TEST_TEMP_DIR/tools/mv"
}

assert_first_published() {
  grep -Fq "published: $FIRST" "$HOME/err"
  [ "$(grep -c 'published:' "$HOME/err")" -eq 1 ]
  grep -Fq "$SECOND" "$HOME/err"
  grep -Fq 'dev-run-probe:' "$COPY/$FIRST"
  cp "$COPY/$FIRST" "$TEST_TEMP_DIR/original/$FIRST"
  diff -r "$TEST_TEMP_DIR/original" "$COPY"
}

@test "new-command: a save between replacements survives and only published paths are reported" {
  export ACTION=edit
  intervene_during_publication
  run generate
  [ "$status" -eq 1 ]
  grep -Fq "$SECOND changed" "$HOME/err"
  printf '# editor save\n' >> "$TEST_TEMP_DIR/original/$SECOND"
  assert_first_published
}

@test "new-command: a later rename failure identifies the exact applied prefix and cleans stages" {
  export ACTION=fail
  intervene_during_publication
  run generate
  [ "$status" -eq 1 ]
  assert_first_published
}

@test "new-command: preserve file modes and all trailing bytes outside the edited regions" {
  chmod -- 640 "$COPY/$FIRST"
  printf '\n\n' >> "$COPY/$FIRST"
  printf '\n\n' >> "$TEST_TEMP_DIR/original/$FIRST"
  run generate
  [ "$status" -eq 0 ]
  [ "$(file_mode "$COPY/$FIRST")" = 640 ]
  tail -n 3 "$COPY/$FIRST" > "$HOME/end"
  tail -n 3 "$TEST_TEMP_DIR/original/$FIRST" > "$HOME/expected"
  cmp "$HOME/expected" "$HOME/end"
}
