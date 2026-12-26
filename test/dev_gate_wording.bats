#!/usr/bin/env bats
# Developer argument grammar, standalone help, and matching gate inventories.
# shellcheck disable=SC2016

setup() {
  load test_helper
  export DEV_PROJECT="$HOME/project"
  mkdir -p "$DEV_PROJECT"
}

teardown() {
  cleanup_sandbox
}

@test "dev grammar: every public command prints identical self-contained usage for both help aliases" {
  run run_zsh '
    cd "$DEV_PROJECT" || return 90
    local cmd rest flag usage first_line
    local -i total=0
    path=()
    while read -r cmd rest; do
      [[ "$cmd" == dev-* ]] || continue
      total=$(( total + 1 ))
      for flag in -h --help; do
        "$cmd" "$flag" > "$HOME/out" 2> "$HOME/err" || return 91
        [[ ! -s "$HOME/out" ]] || return 92
        first_line=""
        IFS= read -r first_line < "$HOME/err" || return 93
        [[ "$first_line" == "Usage: $cmd "*"[-h|--help]" && "$first_line" != *"[options]"* ]] || {
          print -u2 -r -- "$cmd $flag produced $first_line"
          return 94
        }
        if [[ "$flag" == -h ]]; then
          usage=$(<"$HOME/err")
        else
          [[ "$usage" == "$(<"$HOME/err")" ]] || return 95
        fi
        [[ "$first_line" != *"--yes"* || "$first_line" == *"[-y|--yes]"* ]] || return 96
        [[ "$first_line" != *"--verbose"* || "$usage" == *"Stream tool output live and show additional detail for this run."* ]] || return 97
      done
    done < "$TEST_SUITE_ROOT/test/fixtures/dev-public-commands.tsv"
    (( total == 26 ))
  '
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "dev grammar: help in either position with any extra argument fails before all discovery" {
  run run_zsh '
    cd "$DEV_PROJECT" || return 90
    _dev_header() { print -r -- "$*" >> "$HOME/probed"; return 97; }
    _dev_require_command() { print -r -- "$*" >> "$HOME/probed"; return 97; }
    _dev_confirm_ask() { print -r -- "$*" >> "$HOME/probed"; return 97; }
    local cmd rest flag extra
    local -i rc=0 total=0
    local vector
    local -a args
    path=()
    while read -r cmd rest; do
      [[ "$cmd" == dev-* ]] || continue
      for flag in -h --help; do
        for extra in --unknown --dry-run "" "$flag"; do
          for vector in first last; do
            if [[ "$vector" == first ]]; then
              args=("$flag" "$extra")
            else
              args=("$extra" "$flag")
            fi
            rc=0
            "$cmd" "${args[@]}" > "$HOME/out" 2> "$HOME/err" || rc=$?
            if (( rc != 2 )) || [[ -s "$HOME/out" || "$(<"$HOME/err")" != *"$flag must be the only argument."* \
              || "$(<"$HOME/err")" == *"Usage:"* ]]; then
              print -u2 -r -- "$cmd ${(q)args} returned $rc with $(<"$HOME/err")"
              return 91
            fi
            total=$(( total + 1 ))
          done
        done
      done
    done < "$TEST_SUITE_ROOT/test/fixtures/dev-public-commands.tsv"
    (( total == 26 * 16 ))
  '
  [ "$status" -eq 0 ]
  [ ! -e "$HOME/probed" ]
}

@test "dev grammar: closed parsers distinguish operands from unknown options" {
  run run_zsh '
    cd "$DEV_PROJECT" || return 90
    local cmd rest arg expected
    local -i rc
    path=()
    while read -r cmd rest; do
      [[ "$cmd" == dev-* ]] || continue
      case "$cmd" in
        dev-run-hooks|dev-run-ruff|dev-run-ruff-format|dev-run-tests|dev-run-coverage|dev-run-tflint) continue ;;
      esac
      for arg in "" operand --bad; do
        case "$cmd" in
          dev-check-types|dev-run-shellcheck|dev-update-lock|dev-update-terraform|dev-update-tflint)
            expected="$cmd accepts no arguments." ;;
          *)
            expected="$cmd accepts no positional arguments."
            [[ "$arg" == --bad ]] && expected="Unknown option: --bad" ;;
        esac
        rc=0
        "$cmd" "$arg" > "$HOME/out" 2> "$HOME/err" || rc=$?
        if (( rc != 2 )) || [[ -s "$HOME/out" || "$(<"$HOME/err")" != *"$expected"* ]]; then
          print -u2 -r -- "$cmd ${(q)arg} returned $rc with $(<"$HOME/err")"
          return 91
        fi
      done
    done < "$TEST_SUITE_ROOT/test/fixtures/dev-public-commands.tsv"
  '
  [ "$status" -eq 0 ]
}

@test "dev grammar: the coverage threshold accepts either spelling and validates bounds before discovery" {
  run run_zsh '
    cd "$DEV_PROJECT" || return 90
    _dev_has_tests() { print -r -- discovered >> "$HOME/discovery"; return 1; }
    dev-run-coverage --fail-under 0 || return 91
    dev-run-coverage --fail-under=100 || return 92
    local -i rc=0
    dev-run-coverage --fail-under || rc=$?
    (( rc == 2 )) || return 93
    rc=0
    dev-run-coverage --fail-under 101 || rc=$?
    (( rc == 2 )) || return 94
    rc=0
    dev-run-coverage --fail-under= || rc=$?
    (( rc == 2 )) || return 95
    dev-run-coverage --help
  '
  [ "$status" -eq 0 ]
  [ "$(wc -l < "$HOME/discovery")" -eq 2 ]
  [[ "$output" == *"--fail-under requires a value."* ]]
  [[ "$output" == *"--fail-under must be an integer from 0 through 100."* ]]
  [[ "$output" == *"--fail-under <0-100>"*"[pytest arguments...]"* ]]
}

@test "dev grammar: conflicting dependency filters name exactly the rejected pair" {
  run run_zsh 'dev-update-deps --minor-only --patch-only'
  [ "$status" -eq 2 ]
  [[ "$output" == *"--minor-only and --patch-only cannot be combined."* ]]
}

@test "dev grammar: verbose on dependency updates streams only the current invocation" {
  run run_zsh '
    cd "$DEV_PROJECT" || return 90
    ZDX_VERBOSE=0
    _dev_require_command() { print -r -- "observed=$ZDX_VERBOSE"; return 1; }
    dev-update-deps --verbose || :
    dev-update-deps || :
    print -r -- "after=$ZDX_VERBOSE"
  '
  [ "$status" -eq 0 ]
  [[ "$output" == *"observed=1"*"observed=0"*"after=0"* ]]
}

@test "dev markers: Terraform and OpenTofu JSON count at the root and the warning covers JSON alone" {
  : > "$DEV_PROJECT/input.tf.json"
  : > "$DEV_PROJECT/module.tofu.json"
  printf '#!/usr/bin/env sh\nexit 0\n' > "$TEST_MOCK_BIN/tflint"
  chmod -- 755 "$TEST_MOCK_BIN/tflint"
  run run_zsh '
    cd "$DEV_PROJECT" || return 90
    _dev_health_project_markers 0 || return 91
    dev-run-tflint
  '
  [ "$status" -eq 0 ]
  [[ "$output" == *"Terraform"*"1 file (*.tf.json)"* ]]
  [[ "$output" == *"OpenTofu"*"1 file (*.tofu.json)"* ]]
  [[ "$output" == *"OpenTofu .tofu and .tofu.json files are not linted."* ]]
  : > "$DEV_PROJECT/more.tf"
  : > "$DEV_PROJECT/more.tofu"
  run run_zsh 'cd "$DEV_PROJECT" && _dev_health_project_markers 0'
  [ "$status" -eq 0 ]
  [[ "$output" == *"Terraform"*"2 files (*.tf, *.tf.json)"* ]]
  [[ "$output" == *"OpenTofu"*"2 files (*.tofu, *.tofu.json)"* ]]
  local integer_output="$output"
  run run_zsh 'cd "$DEV_PROJECT" && setopt force_float && _dev_health_project_markers 0'
  [ "$status" -eq 0 ]
  [ "$output" = "$integer_output" ]
}
