#!/usr/bin/env bats
# shellcheck disable=SC2016
#
# A lazy stub loads its whole suite on the first call. These cases ask each
# shipped suite menu for its help from a cold shell whose options change how
# arrays and words behave, and require the caller's options to come back
# exactly as they were.

setup() {
  load test_helper
}

teardown() {
  cleanup_sandbox
}

@test "core options boundaries: cold suite help keeps KSH_ARRAYS and runs no suite action" {
  local suite
  for suite in sys dev; do
    run env -u TEST_TEMP_DIR -u BATS_TEST_DIRNAME ZDX_LAZY_LOAD=1 ZDX_EAGER_LOAD=0 \
      zsh -f -c '
        emulate -R zsh
        cd "$HOME" || exit 80
        source "$1/functions.zsh" || exit 81
        (( ! ${+functions[_${2}_dispatch]} )) || exit 82
        setopt ksh_arrays
        local before="$(setopt)"
        "${2}-menu" --help > "$HOME/${2}-help.stdout" 2> "$HOME/${2}-help.stderr" || exit 83
        [[ "$(setopt)" == "$before" && -o ksh_arrays ]] || exit 84
        (( ${+functions[_${2}_dispatch]} )) || exit 85
        [[ ! -s "$HOME/${2}-help.stdout" ]] || exit 86
        print -r -- "cold-help:${2}"
      ' _ "$TEST_SUITE_ROOT" "$suite"
    printf 'suite=%s status=%s\n' "$suite" "$status"
    [ "$status" -eq 0 ]
    [ "$output" = "cold-help:$suite" ]
    grep -Fq -- "$suite-menu" "$HOME/$suite-help.stderr"
    grep -Fq -- 'Usage:' "$HOME/$suite-help.stderr"
  done
  # Help opened no menu picker.
  [ ! -s "$MOCK_FZF_ARGS_FILE" ]
}

@test "core options boundaries: cold suite help keeps emulate sh options and runs no suite action" {
  local suite
  for suite in sys dev; do
    run env -u TEST_TEMP_DIR -u BATS_TEST_DIRNAME ZDX_LAZY_LOAD=1 ZDX_EAGER_LOAD=0 \
      zsh -f -c '
        emulate -R zsh
        cd "$HOME" || exit 80
        source "$1/functions.zsh" || exit 81
        (( ! ${+functions[_${2}_dispatch]} )) || exit 82
        emulate sh
        local before="$(setopt)"
        "${2}-menu" --help > "$HOME/${2}-help.stdout" 2> "$HOME/${2}-help.stderr" || exit 83
        [[ "$(setopt)" == "$before" ]] || exit 84
        (( ${+functions[_${2}_dispatch]} )) || exit 85
        [[ ! -s "$HOME/${2}-help.stdout" ]] || exit 86
        print -r -- "cold-help:${2}"
      ' _ "$TEST_SUITE_ROOT" "$suite"
    printf 'suite=%s status=%s\n' "$suite" "$status"
    [ "$status" -eq 0 ]
    [ "$output" = "cold-help:$suite" ]
    grep -Fq -- "$suite-menu" "$HOME/$suite-help.stderr"
    grep -Fq -- 'Usage:' "$HOME/$suite-help.stderr"
  done
  # Help opened no menu picker.
  [ ! -s "$MOCK_FZF_ARGS_FILE" ]
}
