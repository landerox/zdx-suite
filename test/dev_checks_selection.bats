#!/usr/bin/env bats
# Developer gate input selection: the TFLint configuration behind a plugin
# initialization decision, pytest configuration in pytest's own order,
# Terraform JSON inputs, and coverage reports after an interruption.
# Every backend is a recording mock inside the sandbox.
# shellcheck disable=SC2016

setup() {
  load test_helper
  export DEV_PROJECT="$HOME/project"
  mkdir -p "$DEV_PROJECT"
  export TMPDIR="$TEST_TEMP_DIR/tmp"
  mkdir -m 700 -p "$TMPDIR"
  export NO_COLOR=1
  unset TFLINT_ARGUMENTS COVERAGE_RUN_STATUS COVERAGE_REPORT_STATUS COVERAGE_HTML_STATUS
}

teardown() {
  cleanup_sandbox
}

# write_mock PATH: installs the Bash program on standard input as PATH.
write_mock() {
  { printf '#!%s\n' "$BASH" && cat; } > "$1" || return 1
  chmod -- 755 "$1"
}

# Records every TFLint call as one line of <argument> words.
write_tflint_mock() {
  export TFLINT_LOG="$TEST_TEMP_DIR/tflint.log"
  write_mock "$TEST_MOCK_BIN/tflint" <<'EOF'
{
  printf '<%s>' "$@"
  printf '\n'
} >> "$TFLINT_LOG"
exit 0
EOF
}

# A project environment whose interpreter accepts every isolation probe and
# records the pytest and coverage runs it is asked for.
write_project_python() {
  mkdir -p "$DEV_PROJECT/.venv/bin"
  export RUNNER_LOG="$TEST_TEMP_DIR/runner.log"
  write_mock "$DEV_PROJECT/.venv/bin/python" <<'EOF'
if [[ "${1:-}" == -I && "${2:-}" == -c ]]; then
  exit 0
fi
if [[ "${1:-}" == -I && "${2:-}" == -m && "${3:-}" == pytest ]]; then
  shift 3
  printf 'pytest %s\n' "$*" >> "$RUNNER_LOG"
  exit 0
fi
if [[ "${1:-}" == -I && "${2:-}" == -m && "${3:-}" == coverage ]]; then
  shift 3
  printf 'coverage %s\n' "$*" >> "$RUNNER_LOG"
  case "${1:-}" in
    run) exit "${COVERAGE_RUN_STATUS:-0}" ;;
    report) exit "${COVERAGE_REPORT_STATUS:-0}" ;;
    html)
      printf 'rewritten\n' > htmlcov/index.html
      exit "${COVERAGE_HTML_STATUS:-0}"
      ;;
  esac
fi
exit 97
EOF
}

# Runs `dev-run-tflint --init ARGUMENTS` with a recorded, declined prompt.
decline_tflint_init() {
  export TFLINT_ARGUMENTS="${1:-}"
  run run_zsh '
    cd "$DEV_PROJECT"
    _dev_confirm_ask() { print -u2 -r -- "PROMPT_REACHED"; return 1; }
    dev-run-tflint --init ${=TFLINT_ARGUMENTS}
  '
}

# --- TFLint plugin initialization -------------------------------------------

@test "dev checks: TFLint initialization receives the requested configuration" {
  : > "$DEV_PROJECT/main.tf"
  printf 'plugin "default" {\n  enabled = true\n}\n' > "$DEV_PROJECT/.tflint.hcl"
  printf 'plugin "custom" {\n  enabled = true\n}\n' > "$DEV_PROJECT/custom.hcl"
  write_tflint_mock

  run run_zsh '
    cd "$DEV_PROJECT"
    dev-run-tflint --init --yes --config custom.hcl > "$TEST_TEMP_DIR/stdout"
  '

  # Initialization receives the reviewed file by its absolute path; the lint
  # keeps the caller's own arguments. The review goes to stderr.
  [ "$status" -eq 0 ]
  [ ! -s "$TEST_TEMP_DIR/stdout" ]
  [[ "$output" == *"Configuration:"*"~/project/custom.hcl (--config)"* ]]
  [[ "$output" == *"Planned command: tflint --init --config ~/project/custom.hcl"* ]]
  printf '%s\n' "<--init><--config><$DEV_PROJECT/custom.hcl>" \
    '<--recursive><--config><custom.hcl>' > "$TEST_TEMP_DIR/tflint.expected"
  cmp "$TEST_TEMP_DIR/tflint.expected" "$TFLINT_LOG"

  # An absolute operand, here below a directory with a space, stays as given.
  mkdir "$DEV_PROJECT/shared rules"
  : > "$DEV_PROJECT/shared rules/custom.hcl"
  : > "$TFLINT_LOG"
  run run_zsh '
    cd "$DEV_PROJECT"
    dev-run-tflint --init --yes --config "$DEV_PROJECT/shared rules/custom.hcl"
  '

  [ "$status" -eq 0 ]
  printf '%s\n' "<--init><--config><$DEV_PROJECT/shared rules/custom.hcl>" \
    "<--recursive><--config><$DEV_PROJECT/shared rules/custom.hcl>" \
    > "$TEST_TEMP_DIR/tflint.expected"
  cmp "$TEST_TEMP_DIR/tflint.expected" "$TFLINT_LOG"
}

@test "dev checks: a caller with FORCE_FLOAT can still initialize TFLint" {
  : > "$DEV_PROJECT/main.tf"
  : > "$DEV_PROJECT/.tflint.hcl"
  write_tflint_mock

  run run_zsh '
    cd "$DEV_PROJECT" || return 91
    setopt force_float
    dev-run-tflint --init --yes || return 92
    [[ -o force_float ]]
  '

  [ "$status" -eq 0 ]
  [ "$(sed -n 1p "$TFLINT_LOG")" = "<--init><--config><$DEV_PROJECT/.tflint.hcl>" ]
}

@test "dev checks: TFLint initialization and the lint run the program found before the prompt" {
  : > "$DEV_PROJECT/main.tf"
  write_tflint_mock
  mkdir "$HOME/later-bin"
  write_mock "$HOME/later-bin/tflint" <<'EOF'
printf 'later %s\n' "$*" >> "$TFLINT_LOG"
EOF

  run run_zsh '
    cd "$DEV_PROJECT" || return 91
    tflint() { print -r -- "$*" >> "$HOME/function-calls"; }
    # Another tflint reaches PATH while the prompt waits for an answer.
    _dev_confirm_outcome() { path=("$HOME/later-bin" $path); REPLY=confirmed; }
    dev-run-tflint --init
  '

  [ "$status" -eq 0 ]
  [ ! -e "$HOME/function-calls" ]
  [ "$(cat "$TFLINT_LOG")" = $'<--init>\n<--recursive>' ]
}

@test "dev checks: TFLint initialization honors every spelling of the configuration option" {
  : > "$DEV_PROJECT/main.tf"
  : > "$DEV_PROJECT/first.hcl"
  : > "$DEV_PROJECT/custom.hcl"
  write_tflint_mock

  local spelling
  for spelling in '--config=custom.hcl' '-c custom.hcl' '-ccustom.hcl' \
    '-c=custom.hcl' '--config first.hcl --config custom.hcl' \
    '--format json -c custom.hcl'; do
    : > "$TFLINT_LOG"
    export TFLINT_ARGUMENTS="$spelling"
    run run_zsh '
      cd "$DEV_PROJECT"
      dev-run-tflint --init --yes ${=TFLINT_ARGUMENTS}
    '
    [ "$status" -eq 0 ]
    [ "$(sed -n 1p "$TFLINT_LOG")" = "<--init><--config><$DEV_PROJECT/custom.hcl>" ]
    [ "$(wc -l < "$TFLINT_LOG")" -eq 2 ]
  done
}

@test "dev checks: the requested TFLint configuration is parsed as TFLint parses it" {
  run run_zsh '
    local REPLY=seed
    _dev_tflint_requested_config --format json --recursive || exit 30
    [[ -z "$REPLY" ]] || exit 31
    _dev_tflint_requested_config --config "dir with space/ünï.hcl" || exit 32
    [[ "$REPLY" == "dir with space/ünï.hcl" ]] || exit 33
    _dev_tflint_requested_config --config=-leading.hcl || exit 34
    [[ "$REPLY" == -leading.hcl ]] || exit 35
    # An empty operand selects no file.
    _dev_tflint_requested_config -c first.hcl --config= || exit 36
    [[ -z "$REPLY" ]] || exit 37
    # The parser has no option terminator: -- is one more word.
    _dev_tflint_requested_config -- --config after.hcl || exit 38
    [[ "$REPLY" == after.hcl ]] || exit 39
    # A lone dash and a double dash are values, not options.
    _dev_tflint_requested_config --config - || exit 40
    [[ "$REPLY" == - ]] || exit 41
    _dev_tflint_requested_config -c -- || exit 42
    [[ "$REPLY" == -- ]] || exit 43
    # A following option is never taken as the value.
    _dev_tflint_requested_config --config
    (( $? == 2 )) || exit 44
    [[ "$REPLY" == --config ]] || exit 45
    _dev_tflint_requested_config --format json -c
    (( $? == 2 )) || exit 46
    [[ "$REPLY" == -c ]] || exit 47
    _dev_tflint_requested_config --config --recursive
    (( $? == 2 )) || exit 48
    _dev_tflint_requested_config -c -f json
    (( $? == 2 )) || exit 49
  '

  [ "$status" -eq 0 ]
}

@test "dev checks: Ruff takes option values and an empty terminator as no input" {
  : > "$DEV_PROJECT/stubs.pyi"
  write_mock "$TEST_MOCK_BIN/ruff" <<'EOF'
printf '%s\n' "$*" >> "$HOME/ruff.log"
EOF
  run run_zsh '
    cd "$DEV_PROJECT" || return 91
    dev-run-ruff --output-format concise || return 1
    dev-run-ruff --output-format=concise || return 1
    dev-run-ruff --select E,F --ignore E501 --extend-unfixable F401 -- || return 1
    dev-run-ruff-format --line-length 88 || return 1
    dev-run-ruff-format --line-length=88 || return 1
    [[ ! -e "$HOME/ruff.log" ]] || return 2
    dev-run-ruff --output-format concise stubs.pyi || return 1
    # A file name for standard input makes Ruff read it.
    dev-run-ruff --stdin-filename stubs.pyi </dev/null || return 1
    dev-run-ruff-format -- stubs.pyi
  '
  [ "$status" -eq 0 ]
  [ "$(cat "$HOME/ruff.log")" = 'check --no-fix --no-fix-only --no-cache --output-format concise stubs.pyi
check --no-fix --no-fix-only --no-cache --stdin-filename stubs.pyi
format -- stubs.pyi' ]
}

@test "dev checks: TFLint initialization rejects a configuration option without a file" {
  : > "$DEV_PROJECT/main.tf"
  write_tflint_mock

  run run_zsh 'cd "$DEV_PROJECT" && dev-run-tflint --init --yes --config'

  [ "$status" -eq 2 ]
  [[ "$output" == *"--config requires a value."* ]]
  [[ "$output" != *"Running TFLint"* ]]
  [ ! -e "$TFLINT_LOG" ]
}

@test "dev checks: TFLint initialization shows the configuration it reads before asking" {
  : > "$DEV_PROJECT/main.tf"
  write_tflint_mock

  decline_tflint_init
  [ "$status" -eq 0 ]
  [[ "$output" == *"Configuration:"*"none (TFLint built-in defaults)"*"Planned command: tflint --init"*"PROMPT_REACHED"*"Cancelled. No plugins were downloaded."* ]]
  [[ "$output" != *"tflint --init --config"* ]]

  # Each step adds a source that TFLint prefers to the previous one: the home
  # files, the project files, the variable and the option. The file shown is
  # the one initialization gets.
  : > "$HOME/.tflint.json"
  decline_tflint_init
  [ "$status" -eq 0 ]
  [[ "$output" == *"Configuration:"*"~/.tflint.json"*"Planned command: tflint --init --config ~/.tflint.json"*"PROMPT_REACHED"* ]]

  : > "$HOME/.tflint.hcl"
  decline_tflint_init
  [ "$status" -eq 0 ]
  [[ "$output" == *"Configuration:"*"~/.tflint.hcl"*"Planned command: tflint --init --config ~/.tflint.hcl"*"PROMPT_REACHED"* ]]

  : > "$DEV_PROJECT/.tflint.json"
  decline_tflint_init
  [ "$status" -eq 0 ]
  [[ "$output" == *"Configuration:"*"~/project/.tflint.json"*"Planned command: tflint --init --config ~/project/.tflint.json"*"PROMPT_REACHED"* ]]

  : > "$DEV_PROJECT/.tflint.hcl"
  decline_tflint_init
  [ "$status" -eq 0 ]
  [[ "$output" == *"Configuration:"*"~/project/.tflint.hcl"*"Planned command: tflint --init --config ~/project/.tflint.hcl"*"PROMPT_REACHED"* ]]

  : > "$DEV_PROJECT/shared.hcl"
  export TFLINT_CONFIG_FILE=shared.hcl
  decline_tflint_init
  [ "$status" -eq 0 ]
  [[ "$output" == *"Configuration:"*"~/project/shared.hcl (TFLINT_CONFIG_FILE)"*"Planned command: tflint --init --config ~/project/shared.hcl"*"PROMPT_REACHED"* ]]

  : > "$DEV_PROJECT/custom.hcl"
  decline_tflint_init '--config custom.hcl'
  [ "$status" -eq 0 ]
  [[ "$output" == *"Configuration:"*"~/project/custom.hcl (--config)"*"Planned command: tflint --init --config ~/project/custom.hcl"*"PROMPT_REACHED"* ]]

  # A declined prompt starts neither initialization nor the lint.
  [ ! -e "$TFLINT_LOG" ]
}

@test "dev checks: TFLint initialization receives the file that TFLint would find by itself" {
  : > "$DEV_PROJECT/main.tf"
  write_tflint_mock

  # Without any configuration both commands stay plain.
  run run_zsh 'cd "$DEV_PROJECT" && dev-run-tflint --init --yes'

  [ "$status" -eq 0 ]
  printf '%s\n' '<--init>' '<--recursive>' > "$TEST_TEMP_DIR/tflint.expected"
  cmp "$TEST_TEMP_DIR/tflint.expected" "$TFLINT_LOG"

  # A default file is named to initialization; the lint finds its own.
  printf 'plugin "default" {\n  enabled = true\n}\n' > "$DEV_PROJECT/.tflint.hcl"
  : > "$TFLINT_LOG"
  run run_zsh 'cd "$DEV_PROJECT" && dev-run-tflint --init --yes'

  [ "$status" -eq 0 ]
  printf '%s\n' "<--init><--config><$DEV_PROJECT/.tflint.hcl>" '<--recursive>' \
    > "$TEST_TEMP_DIR/tflint.expected"
  cmp "$TEST_TEMP_DIR/tflint.expected" "$TFLINT_LOG"

  # A shell variable that is not exported never reaches TFLint.
  : > "$TFLINT_LOG"
  run run_zsh '
    cd "$DEV_PROJECT"
    typeset TFLINT_CONFIG_FILE=missing.hcl
    dev-run-tflint --init --yes
  '

  [ "$status" -eq 0 ]
  [[ "$output" == *"Configuration:"*"~/project/.tflint.hcl"* ]]
  [[ "$output" != *"(TFLINT_CONFIG_FILE)"* ]]
  cmp "$TEST_TEMP_DIR/tflint.expected" "$TFLINT_LOG"

  # An exported one selects its file before the default.
  : > "$DEV_PROJECT/shared.hcl"
  : > "$TFLINT_LOG"
  export TFLINT_CONFIG_FILE=shared.hcl
  run run_zsh 'cd "$DEV_PROJECT" && dev-run-tflint --init --yes'

  [ "$status" -eq 0 ]
  printf '%s\n' "<--init><--config><$DEV_PROJECT/shared.hcl>" '<--recursive>' \
    > "$TEST_TEMP_DIR/tflint.expected"
  cmp "$TEST_TEMP_DIR/tflint.expected" "$TFLINT_LOG"
}

@test "dev checks: TFLint initialization refuses to guess the home configuration" {
  : > "$DEV_PROJECT/main.tf"
  write_tflint_mock

  # TFLint finds the home directory by other means when HOME is empty.
  run run_zsh '
    cd "$DEV_PROJECT"
    HOME=""
    dev-run-tflint --init --yes
  '

  [ "$status" -eq 1 ]
  [[ "$output" == *"HOME is not set; cannot resolve the TFLint configuration."* ]]
  [ ! -e "$TFLINT_LOG" ]

  # A project configuration is selected before the home directory matters.
  : > "$DEV_PROJECT/.tflint.hcl"
  run run_zsh '
    cd "$DEV_PROJECT"
    HOME=""
    dev-run-tflint --init --yes
  '

  [ "$status" -eq 0 ]
  [ "$(sed -n 1p "$TFLINT_LOG")" = "<--init><--config><$DEV_PROJECT/.tflint.hcl>" ]
}

@test "dev checks: TFLint initialization refuses a configuration edited during confirmation" {
  : > "$DEV_PROJECT/main.tf"
  printf 'plugin "reviewed" {\n  enabled = true\n}\n' > "$DEV_PROJECT/custom.hcl"
  write_tflint_mock

  run run_zsh '
    cd "$DEV_PROJECT"
    _dev_confirm_ask() {
      print -r -- "plugin \"unreviewed\" {}" >> custom.hcl
      return 0
    }
    dev-run-tflint --init --config custom.hcl
  '

  [ "$status" -eq 1 ]
  [[ "$output" == *"The TFLint configuration changed after authorization; no plugins were downloaded."* ]]
  [ ! -e "$TFLINT_LOG" ]

  # The same bytes under a new identity are a replaced file, not the reviewed one.
  printf 'plugin "reviewed" {\n  enabled = true\n}\n' > "$DEV_PROJECT/custom.hcl"
  run run_zsh '
    cd "$DEV_PROJECT"
    _dev_confirm_ask() {
      command cp -- custom.hcl replacement.hcl || return 3
      command mv -f -- replacement.hcl custom.hcl || return 3
      return 0
    }
    dev-run-tflint --init --config custom.hcl
  '

  [ "$status" -eq 1 ]
  [[ "$output" == *"The TFLint configuration changed after authorization"* ]]
  [ ! -e "$TFLINT_LOG" ]
}

@test "dev checks: TFLint initialization refuses a same-size edit of the same file" {
  : > "$DEV_PROJECT/main.tf"
  printf 'plugin "aaaa" {}\n' > "$DEV_PROJECT/.tflint.hcl"
  local identity_before
  identity_before=$(file_stat "$DEV_PROJECT/.tflint.hcl" device inode size)
  write_tflint_mock

  run run_zsh '
    cd "$DEV_PROJECT"
    _dev_confirm_ask() {
      # Overwrite in place: the inode and the size stay what they were.
      print -rn -- "plugin \"bbbb\" {}" 1<> .tflint.hcl || return 3
      return 0
    }
    dev-run-tflint --init
  '

  [ "$status" -eq 1 ]
  [[ "$output" == *"The TFLint configuration changed after authorization"* ]]
  [ "$(file_stat "$DEV_PROJECT/.tflint.hcl" device inode size)" = "$identity_before" ]
  grep -Fq 'plugin "bbbb" {}' "$DEV_PROJECT/.tflint.hcl"
  [ ! -e "$TFLINT_LOG" ]

  # File times count whole seconds, so an edit within the second of the
  # previous write leaves every identity field as it was; the bytes still
  # tell the two states apart. Retried when the clock ticks in between.
  run run_zsh '
    cd "$DEV_PROJECT"
    local REPLY="" before="" after=""
    local -i attempt=0
    for (( attempt = 1; attempt <= 20; attempt++ )); do
      print -rn -- "plugin \"aaaa\" {}" > .tflint.hcl || exit 30
      _dev_tflint_config_snapshot "$PWD/.tflint.hcl" || exit 31
      before="$REPLY"
      print -rn -- "plugin \"bbbb\" {}" 1<> .tflint.hcl || exit 32
      _dev_tflint_config_snapshot "$PWD/.tflint.hcl" || exit 33
      after="$REPLY"
      [[ "${before%%$'\''\n'\''*}" == "${after%%$'\''\n'\''*}" ]] && break
    done
    (( attempt <= 20 )) || exit 34
    [[ "$before" != "$after" ]] || exit 35
    [[ "${before#*$'\''\n'\''}" == "plugin \"aaaa\" {}" ]] || exit 36
    [[ "${after#*$'\''\n'\''}" == "plugin \"bbbb\" {}" ]] || exit 37
  '

  [ "$status" -eq 0 ]
}

@test "dev checks: TFLint initialization refuses a configuration that appears during confirmation" {
  : > "$DEV_PROJECT/main.tf"
  write_tflint_mock

  run run_zsh '
    cd "$DEV_PROJECT"
    _dev_confirm_ask() {
      print -r -- "plugin \"unreviewed\" {}" > .tflint.hcl
      return 0
    }
    dev-run-tflint --init
  '

  [ "$status" -eq 1 ]
  [[ "$output" == *"none (TFLint built-in defaults)"* ]]
  [[ "$output" == *"The TFLint configuration changed after authorization"* ]]
  [ ! -e "$TFLINT_LOG" ]
}

@test "dev checks: TFLint initialization follows a linked configuration and notices a new target" {
  : > "$DEV_PROJECT/main.tf"
  printf 'plugin "reviewed" {}\n' > "$HOME/shared.hcl"
  printf 'plugin "other" {}\n' > "$HOME/other.hcl"
  ln -s "$HOME/shared.hcl" "$DEV_PROJECT/.tflint.hcl"
  write_tflint_mock

  run run_zsh 'cd "$DEV_PROJECT" && dev-run-tflint --init --yes'
  [ "$status" -eq 0 ]
  [[ "$output" == *"Configuration:"*"~/project/.tflint.hcl"* ]]
  [ "$(sed -n 1p "$TFLINT_LOG")" = "<--init><--config><$DEV_PROJECT/.tflint.hcl>" ]

  rm -- "$TFLINT_LOG"
  run run_zsh '
    cd "$DEV_PROJECT"
    _dev_confirm_ask() {
      command ln -sfn -- "$HOME/other.hcl" .tflint.hcl || return 3
      return 0
    }
    dev-run-tflint --init
  '

  [ "$status" -eq 1 ]
  [[ "$output" == *"The TFLint configuration changed after authorization"* ]]
  [ ! -e "$TFLINT_LOG" ]

  # A link without a target is a default that does not exist, as for TFLint,
  # so the next file in its order is the one read.
  ln -sfn "$HOME/absent.hcl" "$DEV_PROJECT/.tflint.hcl"
  : > "$HOME/.tflint.hcl"
  decline_tflint_init
  [ "$status" -eq 0 ]
  [[ "$output" == *"Configuration:"*"~/.tflint.hcl"*"PROMPT_REACHED"* ]]
}

@test "dev checks: TFLint initialization stops before asking when its configuration cannot be read safely" {
  : > "$DEV_PROJECT/main.tf"
  mkdir "$DEV_PROJECT/directory.hcl"
  mkfifo "$DEV_PROJECT/fifo.hcl"
  make_sized_file "$DEV_PROJECT/large.hcl" 1048577
  make_sized_file "$DEV_PROJECT/limit.hcl" 1048576
  write_tflint_mock

  local unsafe
  for unsafe in missing.hcl directory.hcl fifo.hcl large.hcl; do
    export TFLINT_ARGUMENTS="--config $unsafe"
    run run_zsh '
      cd "$DEV_PROJECT"
      _dev_confirm_ask() { print -u2 -r -- "PROMPT_REACHED"; return 0; }
      dev-run-tflint --init ${=TFLINT_ARGUMENTS}
    '
    [ "$status" -eq 1 ]
    [[ "$output" == *"TFLint configuration must be a readable regular file of at most 1 MiB: $DEV_PROJECT/$unsafe"* ]]
    [[ "$output" != *"PROMPT_REACHED"* ]]
  done
  [ ! -e "$TFLINT_LOG" ]

  # The variable names a file as strictly as the option does.
  export TFLINT_CONFIG_FILE=missing.hcl
  run run_zsh 'cd "$DEV_PROJECT" && dev-run-tflint --init --yes'
  [ "$status" -eq 1 ]
  [[ "$output" == *"TFLint configuration must be a readable regular file of at most 1 MiB: $DEV_PROJECT/missing.hcl"* ]]
  [ ! -e "$TFLINT_LOG" ]
  unset TFLINT_CONFIG_FILE

  # The limit itself is accepted.
  run run_zsh 'cd "$DEV_PROJECT" && dev-run-tflint --init --yes --config limit.hcl'
  [ "$status" -eq 0 ]
  [ "$(sed -n 1p "$TFLINT_LOG")" = "<--init><--config><$DEV_PROJECT/limit.hcl>" ]
}

# --- Terraform JSON inputs --------------------------------------------------

@test "dev checks: a project with only Terraform JSON files is linted" {
  mkdir -p "$DEV_PROJECT/modules/network"
  printf '{}\n' > "$DEV_PROJECT/modules/network/main.tf.json"
  write_tflint_mock

  run run_zsh 'cd "$DEV_PROJECT" && dev-run-tflint'

  [ "$status" -eq 0 ]
  [[ "$output" != *"No Terraform files found"* ]]
  [[ "$output" == *"TFLint passed."* ]]
  [ "$(cat "$TFLINT_LOG")" = '<--recursive>' ]
}

@test "dev checks: the aggregate gate lints a project with only Terraform JSON files" {
  printf '{}\n' > "$DEV_PROJECT/main.tf.json"
  write_tflint_mock

  run run_zsh 'cd "$DEV_PROJECT" && dev-run-all-checks'

  [ "$status" -eq 0 ]
  [[ "$output" != *"No applicable checks for this project."* ]]
  [[ "$output" == *"TFLint"*"passed"* ]]
  [ "$(cat "$TFLINT_LOG")" = '<--recursive>' ]
}

# --- Pytest configuration ---------------------------------------------------

@test "dev checks: conventional test files do not bypass the root pytest configuration checks" {
  mkdir -p "$DEV_PROJECT/tests"
  : > "$DEV_PROJECT/tests/test_example.py"
  printf '[pytest]\n' > "$HOME/shared.ini"
  ln -s "$HOME/shared.ini" "$DEV_PROJECT/pytest.ini"
  write_project_python
  export GATE_LOG="$TEST_TEMP_DIR/gates.log"

  run run_zsh 'cd "$DEV_PROJECT" && _dev_has_tests'
  [ "$status" -eq 2 ]
  [[ "$output" == *"Pytest configuration is not a readable regular non-symlink file: pytest.ini"* ]]

  run run_zsh 'cd "$DEV_PROJECT" && dev-run-tests'
  [ "$status" -eq 1 ]
  [ ! -e "$RUNNER_LOG" ]

  run run_zsh 'cd "$DEV_PROJECT" && dev-run-coverage'
  [ "$status" -eq 1 ]
  [ ! -e "$RUNNER_LOG" ]

  run run_zsh '
    cd "$DEV_PROJECT"
    dev-run-ruff() { print -r -- ruff >> "$GATE_LOG"; }
    dev-run-bandit() { print -r -- bandit >> "$GATE_LOG"; }
    dev-run-audit() { print -r -- audit >> "$GATE_LOG"; }
    dev-run-tests() { print -r -- tests >> "$GATE_LOG"; }
    dev-run-all-checks
  '
  [ "$status" -eq 1 ]
  [ ! -e "$GATE_LOG" ]

  rm -- "$DEV_PROJECT/pytest.ini"
  make_sized_file "$DEV_PROJECT/pytest.ini" 2097153
  run run_zsh 'cd "$DEV_PROJECT" && _dev_has_tests'
  [ "$status" -eq 2 ]
  [[ "$output" == *"Refusing to parse pytest configuration larger than 2 MiB: pytest.ini"* ]]

  run run_zsh 'cd "$DEV_PROJECT" && dev-run-tests'
  [ "$status" -eq 1 ]
  [ ! -e "$RUNNER_LOG" ]

  # Explicit pytest operands keep bypassing this discovery.
  run run_zsh 'cd "$DEV_PROJECT" && dev-run-tests tests/test_example.py'
  [ "$status" -eq 0 ]
  grep -Fxq 'pytest tests/test_example.py' "$RUNNER_LOG"
}

@test "dev checks: pytest configuration is selected in pytest's own order" {
  # The file that holds the configuration hides every file after it.
  printf '[tool.pytest.ini_options]\naddopts = "-q"\n' \
    > "$DEV_PROJECT/pyproject.toml"
  printf 'not an ini file\n' > "$DEV_PROJECT/tox.ini"
  run run_zsh 'cd "$DEV_PROJECT" && _dev_has_tests'
  [ "$status" -eq 0 ]
  [[ "$output" != *"Could not parse"* ]]

  rm -- "$DEV_PROJECT/tox.ini"
  printf '[tool:pytest]\n' > "$HOME/shared.cfg"
  ln -s "$HOME/shared.cfg" "$DEV_PROJECT/setup.cfg"
  run run_zsh 'cd "$DEV_PROJECT" && _dev_has_tests'
  [ "$status" -eq 0 ]
  [[ "$output" != *"not a readable regular non-symlink file"* ]]

  # A file that pytest reads before the selected one must still be valid.
  rm -- "$DEV_PROJECT/setup.cfg"
  printf '[project\n' > "$DEV_PROJECT/pyproject.toml"
  printf '[pytest]\n' > "$DEV_PROJECT/tox.ini"
  run run_zsh 'cd "$DEV_PROJECT" && _dev_has_tests'
  [ "$status" -eq 2 ]
  [[ "$output" == *"Could not parse the project's pytest configuration."* ]]

  # A file without the configuration defers to the next one.
  printf '[project]\nname = "demo"\n' > "$DEV_PROJECT/pyproject.toml"
  run run_zsh 'cd "$DEV_PROJECT" && _dev_has_tests'
  [ "$status" -eq 0 ]

  # tox.ini is read before setup.cfg.
  printf '[tool:pytest\n' > "$DEV_PROJECT/setup.cfg"
  run run_zsh 'cd "$DEV_PROJECT" && _dev_has_tests'
  [ "$status" -eq 0 ]
  [[ "$output" != *"Could not parse"* ]]

  printf '[tox]\n' > "$DEV_PROJECT/tox.ini"
  printf '[tool:pytest]\n' > "$DEV_PROJECT/setup.cfg"
  run run_zsh 'cd "$DEV_PROJECT" && _dev_has_tests'
  [ "$status" -eq 0 ]

  # An unsafe file is refused only when nothing before it is selected.
  rm -- "$DEV_PROJECT/setup.cfg"
  ln -s "$HOME/shared.cfg" "$DEV_PROJECT/setup.cfg"
  run run_zsh 'cd "$DEV_PROJECT" && _dev_has_tests'
  [ "$status" -eq 2 ]
  [[ "$output" == *"Pytest configuration is not a readable regular non-symlink file: setup.cfg"* ]]

  # None of the remaining files holds the configuration.
  rm -- "$DEV_PROJECT/setup.cfg"
  run run_zsh '
    cd "$DEV_PROJECT"
    _dev_has_tests
    print -r -- "probe=$?"
  '
  [ "$status" -eq 0 ]
  [[ "$output" == *"probe=1"* ]]
}

@test "dev checks: pytest discovery without a metadata interpreter checks every shared file" {
  mkdir -p "$DEV_PROJECT/tests"
  printf '[project]\nname = "demo"\n' > "$DEV_PROJECT/pyproject.toml"

  # Nothing proves that tests exist, so the files must be inspected.
  run run_zsh '
    cd "$DEV_PROJECT"
    _dev_python_toml_resolve() { REPLY=""; return 1; }
    _dev_has_tests
  '
  [ "$status" -eq 2 ]
  [[ "$output" == *"Python 3.11+ is required to inspect pytest configuration."* ]]

  # Conventional names prove it, and every file pytest could select is safe.
  : > "$DEV_PROJECT/tests/test_example.py"
  run run_zsh '
    cd "$DEV_PROJECT"
    _dev_python_toml_resolve() { REPLY=""; return 1; }
    _dev_has_tests
  '
  [ "$status" -eq 0 ]
  [[ "$output" != *"Python 3.11+ is required"* ]]

  printf '[pytest]\n' > "$HOME/shared.ini"
  ln -s "$HOME/shared.ini" "$DEV_PROJECT/tox.ini"
  run run_zsh '
    cd "$DEV_PROJECT"
    _dev_python_toml_resolve() { REPLY=""; return 1; }
    _dev_has_tests
  '
  [ "$status" -eq 2 ]
  [[ "$output" == *"Pytest configuration is not a readable regular non-symlink file: tox.ini"* ]]

  # A dedicated file needs no interpreter and hides the shared ones.
  : > "$DEV_PROJECT/pytest.ini"
  run run_zsh '
    cd "$DEV_PROJECT"
    _dev_python_toml_resolve() { REPLY=""; return 1; }
    _dev_has_tests
  '
  [ "$status" -eq 0 ]
}

# --- Coverage reports -------------------------------------------------------

# A project that declares the standalone coverage backend, with a previous
# HTML report whose content an interrupted run must leave alone.
write_coverage_project() {
  mkdir -p "$DEV_PROJECT/tests" "$DEV_PROJECT/htmlcov"
  : > "$DEV_PROJECT/tests/test_example.py"
  printf 'previous report\n' > "$DEV_PROJECT/htmlcov/index.html"
  cat > "$DEV_PROJECT/pyproject.toml" <<'EOF'
[project]
name = "coverage-fixture"
version = "1.0.0"
dependencies = []

[dependency-groups]
dev = ["coverage>=7", "pytest>=8"]
EOF
  write_project_python
}

@test "dev checks: an interrupted coverage run starts no report" {
  write_coverage_project

  local interruption
  for interruption in 130 143; do
    rm -f -- "$RUNNER_LOG"
    export COVERAGE_RUN_STATUS="$interruption"
    run run_zsh 'cd "$DEV_PROJECT" && dev-run-coverage --html --fail-under=80'

    [ "$status" -eq "$interruption" ]
    [ "$(cat "$RUNNER_LOG")" = 'coverage run -m pytest' ]
    [ "$(cat "$DEV_PROJECT/htmlcov/index.html")" = 'previous report' ]
    [[ "$output" == *"Pytest was interrupted (exit status: $interruption); no coverage report was generated."* ]]
    [[ "$output" != *"HTML report: htmlcov/index.html"* ]]
    [[ "$output" != *"Tests failed"* ]]
  done
}

@test "dev checks: an interrupted coverage report keeps its status and starts no HTML report" {
  write_coverage_project

  # The tests failed first; the interruption is still the status returned.
  export COVERAGE_RUN_STATUS=1 COVERAGE_REPORT_STATUS=143
  run run_zsh 'cd "$DEV_PROJECT" && dev-run-coverage --html'

  [ "$status" -eq 143 ]
  printf '%s\n' 'coverage run -m pytest' 'coverage report -m' \
    > "$TEST_TEMP_DIR/runner.expected"
  cmp "$TEST_TEMP_DIR/runner.expected" "$RUNNER_LOG"
  [ "$(cat "$DEV_PROJECT/htmlcov/index.html")" = 'previous report' ]

  # The same holds for the last report.
  rm -f -- "$RUNNER_LOG"
  export COVERAGE_RUN_STATUS=1 COVERAGE_REPORT_STATUS=0 COVERAGE_HTML_STATUS=130
  run run_zsh 'cd "$DEV_PROJECT" && dev-run-coverage --html'

  [ "$status" -eq 130 ]
  printf '%s\n' 'coverage run -m pytest' 'coverage report -m' 'coverage html' \
    > "$TEST_TEMP_DIR/runner.expected"
  cmp "$TEST_TEMP_DIR/runner.expected" "$RUNNER_LOG"
  [[ "$output" != *"HTML report: htmlcov/index.html"* ]]
}

@test "dev checks: failing tests still get their coverage reports" {
  write_coverage_project

  export COVERAGE_RUN_STATUS=1
  run run_zsh 'cd "$DEV_PROJECT" && dev-run-coverage --html'

  [ "$status" -eq 1 ]
  printf '%s\n' 'coverage run -m pytest' 'coverage report -m' 'coverage html' \
    > "$TEST_TEMP_DIR/runner.expected"
  cmp "$TEST_TEMP_DIR/runner.expected" "$RUNNER_LOG"
  [ "$(cat "$DEV_PROJECT/htmlcov/index.html")" = 'rewritten' ]
  [[ "$output" == *"HTML report: htmlcov/index.html"* ]]
  [[ "$output" == *"Tests failed (exit status: 1)."* ]]
}

@test "dev checks: an explicit coverage threshold of zero reaches both backends" {
  write_coverage_project
  local threshold expected
  for threshold in '' '--fail-under=0' '--fail-under 00' '--fail-under=80'; do
    case "$threshold" in
      '') expected='' ;;
      *80) expected='fail-under=80' ;;
      *) expected='fail-under=0' ;;
    esac
    export COVERAGE_THRESHOLD="$threshold"

    rm -f -- "$RUNNER_LOG"
    run run_zsh 'cd "$DEV_PROJECT" && dev-run-coverage ${=COVERAGE_THRESHOLD}'
    [ "$status" -eq 0 ]
    [ "$(sed -n 2p "$RUNNER_LOG")" = "coverage report -m${expected:+ --$expected}" ]

    rm -f -- "$RUNNER_LOG"
    run run_zsh '
      cd "$DEV_PROJECT" || return 91
      _dev_pyproject_has_dep() { [[ "$1" == pytest-cov ]]; }
      dev-run-coverage ${=COVERAGE_THRESHOLD}
    '
    [ "$status" -eq 0 ]
    [ "$(cat "$RUNNER_LOG")" = "pytest --cov --cov-report=term-missing${expected:+ --cov-$expected}" ]
  done
}
