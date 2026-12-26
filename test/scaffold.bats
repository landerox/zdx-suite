#!/usr/bin/env bats

# The surface checker and command generator run against a private copy of the
# repository. Exercise the same entry points as just.

setup() {
  load test_helper
  SCAFFOLD_REPO="$TEST_TEMP_DIR/repo"
  mkdir -p "$SCAFFOLD_REPO/docs"
  cp -R "$TEST_SUITE_ROOT/functions" "$TEST_SUITE_ROOT/completions" \
    "$TEST_SUITE_ROOT/scripts" "$TEST_SUITE_ROOT/test" \
    "$TEST_SUITE_ROOT/functions.zsh" "$SCAFFOLD_REPO/"
  cp "$TEST_SUITE_ROOT"/docs/*.md "$SCAFFOLD_REPO/docs/"
  SURFACE_TOOL="$SCAFFOLD_REPO/scripts/command-surface.zsh"
  SURFACE_OUT="$TEST_TEMP_DIR/surface.out"
  SURFACE_ERR="$TEST_TEMP_DIR/surface.err"
  # run_zsh sources the runtime below TEST_SUITE_ROOT: point it at the copy.
  TEST_SUITE_ROOT="$SCAFFOLD_REPO"
}

teardown() {
  cleanup_sandbox
}

# Runs the tool from the copy with separate streams; SURFACE_STATUS keeps the
# status so a failing run does not stop the test.
surface() {
  SURFACE_STATUS=0
  zsh -f "$SURFACE_TOOL" "$@" >"$SURFACE_OUT" 2>"$SURFACE_ERR" \
    || SURFACE_STATUS=$?
}

snapshot_copy() {
  rm -rf "$TEST_TEMP_DIR/snapshot"
  cp -R "$SCAFFOLD_REPO" "$TEST_TEMP_DIR/snapshot"
}

assert_copy_unchanged() {
  diff -r "$TEST_TEMP_DIR/snapshot" "$SCAFFOLD_REPO"
}

@test "surfaces: suites with complete surfaces pass with a row per command" {
  surface check sys dev

  [ "$SURFACE_STATUS" -eq 0 ]
  head -n 1 "$SURFACE_OUT" | grep -Eq '^SUITE +COMMAND +FN +DISP +MENU +HELP +COMP +BIND +LAZY +DOC +GUIDE$'
  grep -Eq '^sys +sys-info +ok +ok +ok +ok +ok +ok +ok +ok +ok$' "$SURFACE_OUT"
  grep -Eq '^dev +dev-run-tests +ok +ok +ok +ok +ok +ok +ok +ok +ok$' "$SURFACE_OUT"
  grep -Eq '^SUITE +COMMANDS +ENTRY +BIND +LAZY +ROUTER +MASTER +ZDXCOMP +COUNT$' "$SURFACE_OUT"
  grep -Eq '^sys +[0-9]+ +ok +ok +ok +ok +ok +ok +ok$' "$SURFACE_OUT"
  grep -Fq ' 0 problems,' "$SURFACE_ERR"
}

@test "surfaces: a Turkish locale reads the same commands" {
  use_zsh_locale tr_TR
  SURFACE_STATUS=0
  zsh -f -c "$TEST_ZSH_LOCALE"'; exec zsh -f "$1" check sys dev' _ \
    "$SURFACE_TOOL" >"$SURFACE_OUT" 2>"$SURFACE_ERR" || SURFACE_STATUS=$?

  [ "$SURFACE_STATUS" -eq 0 ] || { cat "$SURFACE_ERR" >&2; false; }
  grep -Fq ' 0 problems,' "$SURFACE_ERR"
  grep -Eq '^sys +sys-info +ok +ok +ok +ok +ok +ok +ok +ok +ok$' "$SURFACE_OUT"
}

@test "surfaces: unknown suites and options are invalid arguments" {
  surface check nosuite
  [ "$SURFACE_STATUS" -eq 2 ]
  grep -Fq 'unknown suite "nosuite"' "$SURFACE_ERR"
  [ ! -s "$SURFACE_OUT" ]

  surface check --bogus
  [ "$SURFACE_STATUS" -eq 2 ]
}

@test "surfaces: an inherited sentinel cannot skip the checker in a new shell" {
  export _ZDX_SURFACE_SOURCED=1
  surface check nosuite
  [ "$SURFACE_STATUS" -eq 2 ]
  grep -Fq 'unknown suite "nosuite"' "$SURFACE_ERR"
}

@test "surfaces: an in-shell check keeps the caller's regular-expression variables" {
  export SURFACE_TOOL
  run -0 zsh -f -c '
    emulate -R zsh
    source "$SURFACE_TOOL" || exit 90
    [[ "keep-me" =~ "^(keep)-(me)$" ]] || exit 91
    before="$MATCH $MBEGIN $MEND $match[*] $mbegin[*] $mend[*]"
    _zdx_surface_main check sys > "$HOME/out" 2> "$HOME/err" || exit 92
    print -r -- "$before"
    print -r -- "$MATCH $MBEGIN $MEND $match[*] $mbegin[*] $mend[*]"
  '
  [ "${#lines[@]}" -eq 2 ]
  [ "${lines[0]}" = 'keep-me 1 7 keep me 1 6 4 7' ]
  [ "${lines[1]}" = "${lines[0]}" ]
}

@test "surfaces: both suites require all direct completion bindings and lazy stubs" {
  local suite
  for suite in sys dev; do
    perl -pi -e 's/^(#compdef \S+).*/$1/' "$SCAFFOLD_REPO/completions/_$suite-menu"
    SUITE=$suite perl -ni -e '
      my $menu = "$ENV{SUITE}-menu";
      print unless /^\s+(?!\Q$menu\E )[\w-]+ \Q$menu\E\.zsh$/;
    ' "$SCAFFOLD_REPO/functions.zsh"
    surface check "$suite"
    [ "$SURFACE_STATUS" -eq 1 ]
    grep -Eq "^$suite +[^ ]+ +ok +ok +ok +ok +ok +MISS +MISS " "$SURFACE_OUT"
    grep -Eq "^$suite +[0-9]+ +ok +ok +ok " "$SURFACE_OUT"
    grep -Fq 'not bound by the #compdef line' "$SURFACE_ERR"
    grep -Fq 'no lazy stub in _ZDX_LAZY_FILES' "$SURFACE_ERR"
  done
}

@test "surfaces: both menu entrypoints require their own binding and lazy stub" {
  local suite
  for suite in sys dev; do
    perl -pi -e 's/^(#compdef) \S+ /$1 /' "$SCAFFOLD_REPO/completions/_$suite-menu"
    perl -ni -e "print unless /^ +$suite-menu /" "$SCAFFOLD_REPO/functions.zsh"
    surface check "$suite"
    [ "$SURFACE_STATUS" -eq 1 ]
    grep -Eq "^$suite +[0-9]+ +ok +MISS +MISS " "$SURFACE_OUT"
    grep -Fq "$suite-menu is not bound by the #compdef line" "$SURFACE_ERR"
    grep -Fq "$suite-menu has no lazy stub" "$SURFACE_ERR"
    grep -Fq ' 2 problems,' "$SURFACE_ERR"
  done
}

@test "surfaces: missing fixtures, missing headers and swapped headers fail closed" {
  local fixture="$SCAFFOLD_REPO/test/fixtures/dev-public-commands.tsv"
  mv "$fixture" "$TEST_TEMP_DIR/dev.tsv"
  surface check
  [ "$SURFACE_STATUS" -eq 1 ]
  grep -Fq "cannot read test/fixtures/dev-public-commands.tsv" "$SURFACE_ERR"
  tail -n +2 "$TEST_TEMP_DIR/dev.tsv" > "$fixture"
  surface check dev
  [ "$SURFACE_STATUS" -eq 1 ]
  grep -Fq 'fixture header' "$SURFACE_ERR"
  sed '1s/owner/current-capability/' "$TEST_TEMP_DIR/dev.tsv" > "$fixture"
  surface check dev
  [ "$SURFACE_STATUS" -eq 1 ]
  grep -Fq 'fixture header' "$SURFACE_ERR"
  snapshot_copy
  surface new --label "Inspect Project" --description "Show project details." \
    --capability example dev dev-run-probe dev-checks.zsh read-only
  [ "$SURFACE_STATUS" -eq 1 ]
  grep -Fq 'fixture header' "$SURFACE_ERR"
  assert_copy_unchanged
}

@test "new-command: missing direct registrations stop the generator before writing" {
  perl -pi -e 's/^(#compdef \S+).*/$1/' "$SCAFFOLD_REPO/completions/_dev-menu"
  snapshot_copy
  surface new --label "Inspect Project" --description "Show project details." \
    dev dev-run-probe dev-checks.zsh read-only
  [ "$SURFACE_STATUS" -eq 1 ]
  grep -Fq '#compdef' "$SURFACE_ERR"
  assert_copy_unchanged
}

@test "surfaces: a removed or orphaned surface fails with a file hint" {
  # Replace one whole timed arm so the resulting dispatcher still parses.
  perl -0pi -e 's/^    dev-run-tests\)\n      _dev_timed .*\n      ;;$/    dev-run-orphan)\n      _dev_timed "dev:dev-run-orphan" dev-run-orphan "\$\@"\n      ;;/m or die "missing dev-run-tests arm"' \
    "$SCAFFOLD_REPO/functions/dev-common.zsh"
  zsh -fn "$SCAFFOLD_REPO/functions/dev-common.zsh"
  perl -ni -e "print unless /^\\s+'dev-run-bandit:/" \
    "$SCAFFOLD_REPO/completions/_dev-menu"

  surface check dev

  [ "$SURFACE_STATUS" -eq 1 ]
  grep -Eq '^dev +dev-run-tests +ok +MISS +ok' "$SURFACE_OUT"
  grep -Eq '^dev +dev-run-bandit +ok +ok +ok +ok +MISS' "$SURFACE_OUT"
  grep -Eq '^surfaces: dev/dev-run-tests: no dispatcher arm in _dev_dispatch \(functions/dev-common\.zsh:[0-9]+\)$' "$SURFACE_ERR"
  grep -Eq '^surfaces: dev/dev-run-bandit: no completion entry in subcmds \(completions/_dev-menu:[0-9]+\)$' "$SURFACE_ERR"
  grep -Eq '^surfaces: dev/dev-run-orphan: dispatcher arm without a fixture row \(functions/dev-common\.zsh:[0-9]+\)$' "$SURFACE_ERR"
  grep -Fq ' 3 problems,' "$SURFACE_ERR"
}

@test "surfaces: a commented-out menu record, help entry or launcher entry is missing" {
  local menu="$SCAFFOLD_REPO/functions/dev-menu.zsh"
  perl -0pi -e 's/^(  _dev_menu_entry \\\n)(.*"dev-run-ruff" \\\n)(.*\n)/#$1  # $2# $3/m or die "missing dev-run-ruff record"' \
    "$menu"
  perl -pi -e 's/^/  # / if /"  dev-run-tests, dev-run-coverage"/' "$menu"
  perl -pi -e 's/^/#/ if /entry\\tMaintain Project/' \
    "$SCAFFOLD_REPO/functions/zdx-common.zsh"
  zsh -fn "$menu"

  surface check dev

  [ "$SURFACE_STATUS" -eq 1 ]
  grep -Eq '^dev +dev-run-ruff +ok +ok +MISS +ok' "$SURFACE_OUT"
  grep -Eq '^dev +dev-run-tests +ok +ok +ok +MISS' "$SURFACE_OUT"
  grep -Eq '^dev +dev-run-coverage +ok +ok +ok +MISS' "$SURFACE_OUT"
  grep -Fq "no launcher entry routed to 'dev'" "$SURFACE_ERR"
  grep -Fq ' 4 problems,' "$SURFACE_ERR"
  # Every other hint still names the original line.
  grep -Fq "_dev_usage (functions/dev-menu.zsh:$(sed -n '/^_dev_usage() {/=' "$menu"))" "$SURFACE_ERR"
}

@test "new-command: a Developer dry run lists the planned command and leaves every file intact" {
  snapshot_copy
  surface new --dry-run --after dev-run-coverage \
    --label "Run Probe Checks" --description "Run the probe checks over the project." \
    dev dev-run-probe dev-checks.zsh read-only
  [ "$SURFACE_STATUS" -eq 0 ]
  grep -Fq 'dev-run-probe' "$SURFACE_OUT"
  assert_copy_unchanged
}

@test "new-command: Developer extends its help, menu and timed dispatcher" {
  local module="$SCAFFOLD_REPO/functions/dev/dev-checks.zsh"
  perl -pi -e 's/^(typeset -g \+x _DEV_CHECKS_SOURCED)=1$/$1/' "$module"
  surface new --after dev-run-coverage \
    --label "Run Probe Checks" --description "Run the probe checks over the project." \
    dev dev-run-probe dev-checks.zsh read-only

  [ "$SURFACE_STATUS" -eq 0 ]
  [ "$(tail -n 2 "$module")" \
    = $'typeset -g _DEV_CHECKS_SOURCED=1\ntypeset -g +x _DEV_CHECKS_SOURCED' ]
  grep -Fxq '  print -u2 -r -- "  dev-run-tests, dev-run-coverage, dev-run-probe"' \
    "$SCAFFOLD_REPO/functions/dev-menu.zsh"
  run run_zsh '
    _dev_timed() { print -rl -- "$@"; return 37; }
    dev-menu dev-run-probe "one argument" "" "--flag"
  '
  [ "$status" -eq 37 ]
  [ "$output" = $'dev:dev-run-probe\ndev-run-probe\none argument\n\n--flag' ]
  grep -B1 -Fx '    "Run Probe Checks" "dev-run-probe" \' \
    "$SCAFFOLD_REPO/functions/dev-menu.zsh" | grep -Fxq '  _dev_menu_entry \'
  # The sorted Developer fixture stays sorted.
  run -0 awk -F '\t' '!/^#/ && NF { print $1 }' \
    "$SCAFFOLD_REPO/test/fixtures/dev-public-commands.tsv"
  [ "$output" = "$(printf '%s\n' "${lines[@]}" | LC_ALL=C sort)" ]
  [[ "$output" == *"dev-run-probe"* ]]

  surface check dev
  [ "$SURFACE_STATUS" -eq 1 ]
  grep -Eq '^dev +dev-run-probe +ok +ok +ok +ok +ok +ok +ok +MISS +warn$' "$SURFACE_OUT"
  grep -Fq ' 2 problems,' "$SURFACE_ERR"
  grep -Fq 'warning: dev/dev-run-probe: not mentioned in docs/user-guide.md' "$SURFACE_ERR"
}

@test "new-command: System scaffolds the documented example with a timed route" {
  local module="$SCAFFOLD_REPO/functions/sys/sys-diag.zsh"
  # A module can repeat the value when it clears the export attribute.
  perl -pi -e 's/^typeset -g \+x _SYS_DIAG_SOURCED$/$&=1/' "$module"
  surface new sys sys-example sys-diag.zsh read-only \
    --capability host-diagnostics --label "Show Example Details" \
    --description "Inspect one example host fact."
  [ "$SURFACE_STATUS" -eq 0 ]
  [ "$(tail -n 2 "$module")" \
    = $'typeset -g _SYS_DIAG_SOURCED=1\ntypeset -g +x _SYS_DIAG_SOURCED=1' ]
  grep -Fxq $'sys-example\tsys-diag.zsh\tread-only\thost-diagnostics' \
    "$SCAFFOLD_REPO/test/fixtures/sys-public-commands.tsv"
  run run_zsh '
    _sys_timed() { print -r -- "$1" >>"$HOME/labels"; shift; "$@"; }
    sys-menu sys-example --help >"$HOME/out" 2>"$HOME/err"
  '
  [ "$status" -eq 0 ]
  [ "$(cat "$HOME/labels")" = "sys:sys-example" ]
  [ ! -s "$HOME/out" ]
  grep -Fq 'Usage: sys-example [-h|--help]' "$HOME/err"
  run run_zsh 'sys-menu sys-example --help extra'
  [ "$status" -eq 2 ]
  run run_zsh 'sys-example'
  [ "$status" -eq 1 ]
  [[ "$output" == *"sys-example is not implemented yet"* ]]
  surface check sys
  [ "$SURFACE_STATUS" -eq 1 ]
  grep -Eq '^sys +sys-example +ok +ok +ok +ok +ok +ok +ok +MISS +warn$' "$SURFACE_OUT"
  grep -Fq ' 2 problems,' "$SURFACE_ERR"
}

@test "new-command: the export reset must match the preceding module sentinel" {
  local module="$SCAFFOLD_REPO/functions/dev/dev-checks.zsh" ending
  perl -ni -e 'print unless /^typeset -g (\+x )?_DEV_CHECKS_SOURCED(=1)?$/' \
    "$module"
  cp "$module" "$TEST_TEMP_DIR/body"
  for ending in \
    'typeset -g +x _DEV_CHECKS_SOURCED=1' \
    $'typeset -g _DEV_CHECKS_SOURCED=1\ntypeset -g +x _DEV_CLEAN_SOURCED' \
    $'typeset -g _DEV_CHECKS_SOURCED=1\ntypeset -g +x _DEV_CLEAN_SOURCED=1' \
    $'typeset -g _DEV_CHECKS_SOURCED=1\ntypeset -g +x _DEV_CHECKS_SOURCED=0'; do
    cp "$TEST_TEMP_DIR/body" "$module"
    printf '%s\n' "$ending" >> "$module"
    snapshot_copy
    surface new dev dev-run-probe dev-checks.zsh read-only \
      --label "Run Probe Checks" --description "Run the probe checks."
    [ "$SURFACE_STATUS" -eq 1 ]
    grep -Fq 'sentinel' "$SURFACE_ERR"
    assert_copy_unchanged
  done
}
