#!/usr/bin/env bats
# Quoted programs execute in Zsh; each BATS test owns its exported mock state.
# shellcheck disable=SC2016,SC2030,SC2031

setup() {
  load test_helper
  _zdx_test_dev_preview_private_python || return 1
  REAL_GIT=$(command -v git)
  export REAL_GIT
  export DEV_PROJECT="$HOME/project"
  export ACTIONS_LOG="$TEST_TEMP_DIR/actions.log"
  export ACTIONS_TAGS="$TEST_TEMP_DIR/tags"
  export ACTIONS_GH="$TEST_TEMP_DIR/gh"
  # gh and the validators are absent unless a test exposes its mock; the host
  # may have real ones.
  export HIDE_COMMANDS="gh actionlint zizmor"
  mkdir -p "$DEV_PROJECT/.github/workflows" "$ACTIONS_TAGS" "$ACTIONS_GH"
  : > "$ACTIONS_LOG"
  write_git_mock
  write_gh_mock
  write_tag_fixtures
}

teardown() {
  _zdx_test_dev_preview_diagnostic_dump
  cleanup_sandbox
}

# A 40-hex object ID made of digits, distinct per number.
sha() { printf '%040d' "$1"; }

write_git_mock() {
  cat > "$TEST_MOCK_BIN/git" <<'EOF'
#!/usr/bin/env bash
last=""
for arg in "$@"; do last="$arg"; done
case " $* " in
  *" ls-remote "*)
    printf 'ls-remote:%s\n' "$*" >> "$ACTIONS_LOG"
    printf 'env:%s:%s:%s\n' "${GIT_TERMINAL_PROMPT-unset}" \
      "${GIT_ASKPASS-unset}" "${GIT_HTTP_LOW_SPEED_LIMIT-unset}" \
      >> "$ACTIONS_LOG"
    name="${last#https://github.com/}"
    file="$ACTIONS_TAGS/${name//\//__}"
    if [[ -f "$file.partial-status" ]]; then
      cat "$file"
      exit "$(cat "$file.partial-status")"
    fi
    if [[ -f "$file.status" ]]; then
      echo "fatal: unable to access '$last': Could not resolve host: github.com" >&2
      exit "$(cat "$file.status")"
    fi
    [[ -f "$file" ]] || { echo "remote: Repository not found." >&2; exit 128; }
    cat "$file"
    listing_status=$?
    printf 'listing-status:%s\n' "$listing_status" >> "$ACTIONS_LOG"
    exit "$listing_status"
    ;;
esac
exec "$REAL_GIT" "$@"
EOF
  chmod +x "$TEST_MOCK_BIN/git"
}

write_gh_mock() {
  cat > "$TEST_MOCK_BIN/gh" <<'EOF'
#!/usr/bin/env bash
printf 'gh:%s\n' "$*" >> "$ACTIONS_LOG"
case "${1:-}" in
  auth) exit "${GH_AUTH_STATUS:-0}" ;;
  api)
    endpoint=""
    for arg in "$@"; do
      case "$arg" in repos/*) endpoint="$arg" ;; esac
    done
    file="$ACTIONS_GH/${endpoint//\//__}"
    if [[ ! -f "$file" ]]; then
      printf '{"message":"Not Found","status":"404"}'
      echo "gh: Not Found (HTTP 404)" >&2
      exit 1
    fi
    cat "$file"
    [[ ! -f "$file.stderr" ]] || cat "$file.stderr" >&2
    [[ ! -f "$file.status" ]] || exit "$(cat "$file.status")"
    exit 0
    ;;
esac
exit 97
EOF
  chmod +x "$TEST_MOCK_BIN/gh"
}

write_tag_fixtures() {
  # actions/checkout: lightweight and annotated tags, a moving major tag, a
  # newer major, a prerelease, and a non-version tag.
  {
    printf '%s\trefs/tags/v4.1.0\n' "$(sha 410)"
    printf '%s\trefs/tags/v4.2.2\n' "$(sha 422)"
    printf '%s\trefs/tags/v4.3.0\n' "$(sha 9430)"
    printf '%s\trefs/tags/v4.3.0^{}\n' "$(sha 430)"
    printf '%s\trefs/tags/v4\n' "$(sha 430)"
    printf '%s\trefs/tags/v5.0.0\n' "$(sha 500)"
    printf '%s\trefs/tags/v5.1.0-rc.1\n' "$(sha 510)"
    printf '%s\trefs/tags/latest\n' "$(sha 999)"
  } > "$ACTIONS_TAGS/actions__checkout"
  # owner2/tool publishes bare X.Y.Z tags.
  {
    printf '%s\trefs/tags/1.2.0\n' "$(sha 1200)"
    printf '%s\trefs/tags/1.2.1\n' "$(sha 1210)"
    printf '%s\trefs/tags/1.3.0\n' "$(sha 1300)"
  } > "$ACTIONS_TAGS/owner2__tool"
  {
    printf '%s\trefs/tags/v2.0.0\n' "$(sha 2000)"
    printf '%s\trefs/tags/v2.1.0\n' "$(sha 2100)"
  } > "$ACTIONS_TAGS/org__shared"
}

write_ci_workflow() {
  cat > "$DEV_PROJECT/.github/workflows/ci.yml" <<EOF
name: ci
on: push
jobs:
  build:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@$(sha 410) # v4.1.0
      - uses: owner2/tool@1.2.0
      - name: Local action
        uses: ./.github/actions/setup
      - uses: docker://alpine:3.20
      - run: |
          echo "uses: actions/checkout@v1"
          uses: actions/checkout@v4

          - uses: owner2/tool@1.2.1
  shared:
    uses: org/shared/.github/workflows/build.yml@main
EOF
}

# Epoch seconds <days> and a half days ago, for release-age fixtures. The
# product floors an age to whole days. The half day keeps that floor at <days>
# when the clock steps between this read and the product's (WSL2 steps it back
# about 2 s every 30 s) or a loaded run is slow, and it still tells flooring
# from rounding.
days_ago() { echo $(( $(date +%s) - $1 * 86400 - 43200 )); }

gh_release() {
  local owner_repo="$1" tag_name="$2" epoch="$3"
  printf '%s\n' "$epoch" \
    > "$ACTIONS_GH/repos__${owner_repo//\//__}__releases__tags__${tag_name}"
}

# Runs Zsh in the project with selected commands hidden from capability
# probes (HIDE_COMMANDS), so host tools never leak into a test.
run_actions() {
  local diagnostic
  diagnostic=$(_zdx_test_dev_preview_diagnostic_program)
  run run_zsh '
    cd "$DEV_PROJECT" || return 1
    '"$diagnostic"'
    functions[_dev_have_command_real]="${functions[_dev_have_command]}"
    _dev_have_command() {
      [[ " ${HIDE_COMMANDS:-} " == *" ${1:-} "* ]] && return 1
      _dev_have_command_real "$@"
    }
    '"$1"'
  '
}

ls_remote_count() {
  grep -c '^ls-remote:' "$ACTIONS_LOG" || true
}

# --- Grammar ----------------------------------------------------------------

@test "dev actions: help and invalid arguments never reach the network" {
  write_ci_workflow
  run_actions 'dev-update-actions --help'
  [ "$status" -eq 0 ]
  [[ "$output" == *"Usage: dev-update-actions [--dry-run] [-y|--yes] [--major] [-h|--help]"* ]]

  run_actions 'dev-menu dev-update-actions --bogus'
  [ "$status" -eq 2 ]
  [[ "$output" == *"Unknown option: --bogus"* ]]

  export DEV_ACTIONS_COOLDOWN_DAYS=91
  run_actions 'dev-update-actions --dry-run'
  [ "$status" -eq 1 ]
  [[ "$output" == *"DEV_ACTIONS_COOLDOWN_DAYS must be an integer from 0 through 90."* ]]

  export DEV_ACTIONS_COOLDOWN_DAYS=7d
  run_actions 'dev-update-actions --dry-run'
  [ "$status" -eq 1 ]

  [ ! -s "$ACTIONS_LOG" ]
}

@test "dev actions: a project without workflows is skipped without probes" {
  rm -rf "$DEV_PROJECT/.github"
  export HIDE_COMMANDS="git actionlint zizmor"
  run_actions 'dev-update-actions'
  [ "$status" -eq 0 ]
  [[ "$output" == *"No GitHub Actions workflows found"* ]]
  [ ! -s "$ACTIONS_LOG" ]
}

@test "dev actions: a symlinked workflow directory is refused" {
  rm -rf "$DEV_PROJECT/.github/workflows"
  mkdir -p "$TEST_TEMP_DIR/elsewhere"
  ln -s "$TEST_TEMP_DIR/elsewhere" "$DEV_PROJECT/.github/workflows"
  run_actions 'dev-update-actions --dry-run'
  [ "$status" -eq 1 ]
  [[ "$output" == *"Refusing a symlinked or non-directory .github/workflows"* ]]
  [ ! -s "$ACTIONS_LOG" ]
}

# --- Discovery and parsing ----------------------------------------------------

@test "dev actions: discovery covers odd workflow names and nested composite actions" {
  mkdir -p "$DEV_PROJECT/.github/actions/setup/inner"
  printf 'jobs:\n  a:\n    steps:\n      - uses: actions/checkout@v4\n' \
    > "$DEV_PROJECT/.github/workflows/Release Pipeline.yaml"
  printf 'jobs:\n  a:\n    steps:\n      - uses: owner2/tool@1.2.0\n' \
    > "$DEV_PROJECT/.github/workflows/.hidden.yml"
  printf 'runs:\n  using: composite\n  steps:\n    - uses: org/shared@v2.0.0\n' \
    > "$DEV_PROJECT/.github/actions/setup/inner/action.yaml"
  # Neither a non-workflow extension nor a symlinked workflow is read.
  printf 'jobs:\n  a:\n    steps:\n      - uses: never/read@v1\n' \
    > "$DEV_PROJECT/.github/workflows/notes.txt"
  printf 'jobs:\n  a:\n    steps:\n      - uses: never/linked@v1\n' \
    > "$TEST_TEMP_DIR/outside.yml"
  ln -s "$TEST_TEMP_DIR/outside.yml" "$DEV_PROJECT/.github/workflows/linked.yml"

  run_actions 'dev-update-actions --dry-run'
  [ "$status" -eq 0 ]
  [[ "$output" == *"Scanning 2 workflow files and 1 composite action"* ]]
  [[ "$output" == *"workflows/Release Pipeline.yaml"* ]]
  [[ "$output" == *"workflows/.hidden.yml"* ]]
  [[ "$output" == *"actions/setup/inner/action.yaml"* ]]
  [[ "$output" == *"Dry run: 3 action references planned; nothing was changed."* ]]
  if grep -q 'never/' "$ACTIONS_LOG"; then return 1; fi
}

@test "dev actions: the plan covers pinned, tag, branch, reusable, local, and Docker references" {
  write_ci_workflow
  run_actions 'dev-update-actions --dry-run'
  [ "$status" -eq 0 ]
  printf '%s\n' "$output" | grep -Eq \
    '^  1  actions/checkout +v4[.]1[.]0 +v4[.]3[.]0 +minor +workflows/ci[.]yml$'
  printf '%s\n' "$output" | grep -Eq \
    '^  2  owner2/tool +1[.]2[.]0 +1[.]3[.]0 +pin +workflows/ci[.]yml$'
  printf '%s\n' "$output" | grep -Eq \
    '^  3  org/shared/[.]github/workflows/build[.]yml +main +v2[.]1[.]0 +pin '
  printf '%s\n' "$output" | grep -Eq \
    '^  [.]/[.]github/actions/setup +- +⊘ skipped +local action'
  printf '%s\n' "$output" | grep -Eq \
    '^  docker://alpine:3[.]20 +- +⊘ skipped +Docker image'
  # Text inside a block scalar, even after a blank line, is not a reference.
  [[ "$output" == *"Dry run: 3 action references planned; nothing was changed."* ]]
  [[ "$output" != *"1.2.1"* ]]
  [[ "$output" == *"Release ages were not checked"* ]]
  [ "$(grep -c 'Release ages were not checked' <<<"$output")" -eq 1 ]
  [ "$(ls_remote_count)" -eq 3 ]
}

@test "dev actions: a reference shared by several files lists each file once" {
  printf 'jobs:\n  a:\n    steps:\n      - uses: actions/checkout@%s # v4.1.0\n' \
    "$(sha 410)" > "$DEV_PROJECT/.github/workflows/a.yml"
  printf 'jobs:\n  b:\n    steps:\n      - uses: actions/checkout@%s # v4.1.0\n      - uses: actions/checkout@%s # v4.1.0\n' \
    "$(sha 410)" "$(sha 410)" > "$DEV_PROJECT/.github/workflows/b.yml"
  run_actions 'dev-update-actions --dry-run'
  [ "$status" -eq 0 ]
  printf '%s\n' "$output" | grep -Eq \
    '^  1  actions/checkout +v4[.]1[.]0 +v4[.]3[.]0 +minor +workflows/a[.]yml, workflows/b[.]yml$'
  [[ "$output" != *"\$'"* ]]
  [[ "$output" == *"Dry run: 3 action references planned; nothing was changed."* ]]
}

@test "dev actions: the release with an annotated tag is pinned to its peeled commit" {
  write_ci_workflow
  run_actions '_dev_confirm() { return 0; }; dev-update-actions'
  [ "$status" -eq 0 ]
  grep -Fq "actions/checkout@$(sha 430) # v4.3.0" \
    "$DEV_PROJECT/.github/workflows/ci.yml"
  if grep -Fq "$(sha 9430)" "$DEV_PROJECT/.github/workflows/ci.yml"; then
    return 1
  fi
  grep -Fq "owner2/tool@$(sha 1300) # 1.3.0" \
    "$DEV_PROJECT/.github/workflows/ci.yml"
  grep -Fq "org/shared/.github/workflows/build.yml@$(sha 2100) # v2.1.0" \
    "$DEV_PROJECT/.github/workflows/ci.yml"
  grep -Fq 'uses: ./.github/actions/setup' "$DEV_PROJECT/.github/workflows/ci.yml"
  grep -Fq 'uses: docker://alpine:3.20' "$DEV_PROJECT/.github/workflows/ci.yml"
  grep -Fxq '          uses: actions/checkout@v4' \
    "$DEV_PROJECT/.github/workflows/ci.yml"
  grep -Fxq '          - uses: owner2/tool@1.2.1' \
    "$DEV_PROJECT/.github/workflows/ci.yml"
  [[ "$output" == *"GitHub Actions update completed: 3 action references updated."* ]]
}

@test "dev actions: a SHA without a comment is identified by its tag and the tag object also matches" {
  cat > "$DEV_PROJECT/.github/workflows/pins.yml" <<EOF
jobs:
  a:
    steps:
      - uses: actions/checkout@$(sha 422)
      - uses: actions/checkout@$(sha 9430) # v4.3.0
      - uses: actions/checkout@$(sha 777) # v4.2.2
      - uses: actions/checkout@$(sha 778)
      - uses: actions/checkout@abc1234
EOF
  run_actions 'dev-update-actions --dry-run'
  [ "$status" -eq 0 ]
  printf '%s\n' "$output" | grep -Eq \
    '^  1  actions/checkout +v4[.]2[.]2 +v4[.]3[.]0 +minor '
  [[ "$output" == *"pinned SHA does not match v4.2.2"* ]]
  [[ "$output" == *"pinned SHA matches no release tag and has no exact version comment"* ]]
  [[ "$output" == *"abbreviated commit SHA is not resolved"* ]]
  # The tag-object pin at v4.3.0 is already the newest allowed release.
  [[ "$output" == *"1 action reference already at the newest allowed release."* ]]
}

@test "dev actions: a quoted uses key is updated with its quotes preserved" {
  cat > "$DEV_PROJECT/.github/workflows/quoted.yml" <<'EOF'
jobs:
  a:
    steps:
      - "uses": actions/checkout@v4.1.0
      - name: Tool
        'uses' : "owner2/tool@1.2.0" # reviewed
  shared:
    "uses": org/shared/.github/workflows/build.yml@main
EOF
  cat > "$TEST_TEMP_DIR/expected.yml" <<EOF
jobs:
  a:
    steps:
      - "uses": actions/checkout@$(sha 430) # v4.3.0
      - name: Tool
        'uses' : "owner2/tool@$(sha 1300)" # 1.3.0 # reviewed
  shared:
    "uses": org/shared/.github/workflows/build.yml@$(sha 2100) # v2.1.0
EOF
  run_actions 'dev-update-actions --yes'
  [ "$status" -eq 0 ]
  cmp "$DEV_PROJECT/.github/workflows/quoted.yml" "$TEST_TEMP_DIR/expected.yml"
}

@test "dev actions: an uppercase SHA pin keeps its major and an abbreviated one is kept" {
  local lower upper
  lower=$(printf 'ab%.0s' {1..20})
  upper=$(printf 'AB%.0s' {1..20})
  printf '%s\trefs/tags/v4.0.0\n' "$lower" >> "$ACTIONS_TAGS/actions__checkout"
  cat > "$DEV_PROJECT/.github/workflows/case.yml" <<EOF
jobs:
  a:
    steps:
      - uses: actions/checkout@$upper # v4.0.0
      - uses: actions/checkout@$upper
      - uses: actions/checkout@$lower # v4.0.0
      - uses: actions/checkout@DEADBEEF
EOF
  run_actions 'dev-update-actions --yes'
  [ "$status" -eq 0 ]
  [ "$(grep -Fc "actions/checkout@$(sha 430) # v4.3.0" \
    "$DEV_PROJECT/.github/workflows/case.yml")" -eq 3 ]
  grep -Fxq '      - uses: actions/checkout@DEADBEEF' \
    "$DEV_PROJECT/.github/workflows/case.yml"
  [[ "$output" == *"abbreviated commit SHA is not resolved"* ]]
}

@test "dev actions: a short version comment is checked against the release its SHA identifies" {
  # The moving v4 tag has left v4.2.2, which is no reason to doubt the pin.
  cat > "$DEV_PROJECT/.github/workflows/pins.yml" <<EOF
jobs:
  a:
    steps:
      - uses: actions/checkout@$(sha 422) # v4
      - uses: actions/checkout@$(sha 422) # 4.2
      - uses: actions/checkout@$(sha 422) # v5
      - uses: actions/checkout@$(sha 422) # v4.1
      - uses: actions/checkout@$(sha 422) # v42
EOF
  cp "$DEV_PROJECT/.github/workflows/pins.yml" "$TEST_TEMP_DIR/pins.original"
  run_actions 'dev-update-actions --yes'
  [ "$status" -eq 0 ]
  grep -Fxq "      - uses: actions/checkout@$(sha 430) # v4.3.0" \
    "$DEV_PROJECT/.github/workflows/pins.yml"
  [ "$(grep -Fc "$(sha 430)" "$DEV_PROJECT/.github/workflows/pins.yml")" -eq 2 ]
  [ "$(tail -n 3 "$DEV_PROJECT/.github/workflows/pins.yml")" = \
    "$(tail -n 3 "$TEST_TEMP_DIR/pins.original")" ]
  local comment
  for comment in v5 v4.1 v42; do
    [[ "$output" == *"pinned SHA is v4.2.2, not $comment ("* ]]
  done
}

# --- Version selection -----------------------------------------------------

@test "dev actions: updates stay in the major version unless --major is given" {
  cat > "$DEV_PROJECT/.github/workflows/ci.yml" <<EOF
jobs:
  a:
    steps:
      - uses: actions/checkout@$(sha 422) # v4.2.2
EOF
  run_actions 'dev-update-actions --dry-run'
  [ "$status" -eq 0 ]
  printf '%s\n' "$output" | grep -Eq '^  1  actions/checkout +v4[.]2[.]2 +v4[.]3[.]0 +minor '
  [[ "$output" == *"v5.0.0 needs --major"* ]]

  run_actions 'dev-update-actions --dry-run --major'
  [ "$status" -eq 0 ]
  printf '%s\n' "$output" | grep -Eq '^  1  actions/checkout +v4[.]2[.]2 +v5[.]0[.]0 +major '
  # The prerelease above v5.0.0 is never selected.
  [[ "$output" != *"v5.1.0"* ]]
}

@test "dev actions: a patch release is a patch and nothing is ever downgraded" {
  {
    printf '%s\trefs/tags/v1.0.0\n' "$(sha 100)"
    printf '%s\trefs/tags/v1.0.1\n' "$(sha 101)"
    printf '%s\trefs/tags/v1.1.0-beta.1\n' "$(sha 111)"
  } > "$ACTIONS_TAGS/acme__patch"
  cat > "$DEV_PROJECT/.github/workflows/ci.yml" <<EOF
jobs:
  a:
    steps:
      - uses: acme/patch@$(sha 100) # v1.0.0
      - uses: actions/checkout@$(sha 500) # v5.0.0
      - uses: actions/checkout@v6
      - uses: actions/checkout@v4.3.0
      - uses: actions/checkout@v5.1.0-rc.1
EOF
  run_actions 'dev-update-actions --dry-run'
  [ "$status" -eq 0 ]
  printf '%s\n' "$output" | grep -Eq '^  1  acme/patch +v1[.]0[.]0 +v1[.]0[.]1 +patch '
  printf '%s\n' "$output" | grep -Eq '^  2  actions/checkout +v4[.]3[.]0 +v4[.]3[.]0 +pin '
  [[ "$output" == *"no stable release matches v6"* ]]
  printf '%s\n' "$output" | grep -Eq \
    '^  actions/checkout +v5[.]1[.]0-rc[.]1 +⊘ skipped +prerelease reference is kept '
  [[ "$output" != *"v1.1.0-beta.1"* ]]
  [[ "$output" == *"1 action reference already at the newest allowed release."* ]]
}

# --- Release-age cooldown ----------------------------------------------------

@test "dev actions: an authenticated gh holds back releases inside the cooldown" {
  cat > "$DEV_PROJECT/.github/workflows/ci.yml" <<EOF
jobs:
  a:
    steps:
      - uses: actions/checkout@$(sha 410) # v4.1.0
EOF
  export HIDE_COMMANDS="actionlint zizmor"
  gh_release actions/checkout v4.3.0 "$(days_ago 2)"
  # v4.2.2 has no release object; its tag commit date is used instead.
  printf '%s\n' "$(days_ago 40)" \
    > "$ACTIONS_GH/repos__actions__checkout__commits__$(sha 422)"
  run_actions 'dev-update-actions --dry-run'
  [ "$status" -eq 0 ]
  printf '%s\n' "$output" | grep -Eq '^  1  actions/checkout +v4[.]1[.]0 +v4[.]2[.]2 +minor '
  [[ "$output" == *"v4.3.0 is 2 days old; cooldown is 7 days"* ]]
  [[ "$output" != *"Release ages were not checked"* ]]
  grep -q '^gh:auth status --hostname github.com$' "$ACTIONS_LOG"
  grep -q '^gh:api --hostname github.com repos/actions/checkout/releases/tags/v4.3.0 ' "$ACTIONS_LOG"

  export DEV_ACTIONS_COOLDOWN_DAYS=1
  : > "$ACTIONS_LOG"
  run_actions 'dev-update-actions --dry-run'
  [ "$status" -eq 0 ]
  printf '%s\n' "$output" | grep -Eq '^  1  actions/checkout +v4[.]1[.]0 +v4[.]3[.]0 +minor '

  export DEV_ACTIONS_COOLDOWN_DAYS=0
  : > "$ACTIONS_LOG"
  run_actions 'dev-update-actions --dry-run'
  [ "$status" -eq 0 ]
  if grep -q '^gh:' "$ACTIONS_LOG"; then return 1; fi
}

@test "dev actions: without gh the cooldown is reported once and not applied" {
  cat > "$DEV_PROJECT/.github/workflows/ci.yml" <<EOF
jobs:
  a:
    steps:
      - uses: actions/checkout@$(sha 410) # v4.1.0
      - uses: owner2/tool@$(sha 1200) # 1.2.0
EOF
  export HIDE_COMMANDS="actionlint zizmor" GH_AUTH_STATUS=1
  run_actions 'dev-update-actions --dry-run'
  [ "$status" -eq 0 ]
  [ "$(grep -c 'Release ages were not checked' <<<"$output")" -eq 1 ]
  printf '%s\n' "$output" | grep -Eq '^  1  actions/checkout +v4[.]1[.]0 +v4[.]3[.]0 +minor '
  if grep -q '^gh:api' "$ACTIONS_LOG"; then return 1; fi

  export HIDE_COMMANDS="gh actionlint zizmor"
  : > "$ACTIONS_LOG"
  run_actions 'dev-update-actions --dry-run'
  [ "$status" -eq 0 ]
  [ "$(grep -c 'Release ages were not checked' <<<"$output")" -eq 1 ]
  if grep -q '^gh:' "$ACTIONS_LOG"; then return 1; fi
}

@test "dev actions: release ages come from the installed gh, not a same-named function" {
  cat > "$DEV_PROJECT/.github/workflows/ci.yml" <<EOF
jobs:
  a:
    steps:
      - uses: actions/checkout@$(sha 410) # v4.1.0
      - uses: owner2/tool@$(sha 1200) # 1.2.0
EOF
  export HIDE_COMMANDS="actionlint zizmor"
  gh_release actions/checkout v4.3.0 "$(days_ago 30)"
  # Without a release, the age of owner2/tool takes the second query.
  printf '%s\n' "$(days_ago 30)" \
    > "$ACTIONS_GH/repos__owner2__tool__commits__$(sha 1300)"
  run_actions '
    gh() { print -r -- "$*" >> "$HOME/function-calls"; }
    functions[bounded_run]="${functions[_dev_run_with_timeout]}"
    _dev_run_with_timeout() {
      print -r -- "$2 ${3-}" >> "$HOME/programs"
      bounded_run "$@"
    }
    dev-update-actions --dry-run
  '
  [ "$status" -eq 0 ]
  [[ "$output" == *"Dry run: 2 action references planned; nothing was changed."* ]]
  [ ! -e "$HOME/function-calls" ]
  [ "$(grep -c '^gh:auth ' "$ACTIONS_LOG")" -eq 1 ]
  [ "$(grep -c '^gh:api ' "$ACTIONS_LOG")" -eq 3 ]
  # A bare name here would let PATH choose again after the lookup.
  [ "$(grep -Fxc "$TEST_MOCK_BIN/gh auth" "$HOME/programs")" -eq 1 ]
  [ "$(grep -Fxc "$TEST_MOCK_BIN/gh api" "$HOME/programs")" -eq 3 ]
}

@test "dev actions: an unreadable release age fails that action closed" {
  cat > "$DEV_PROJECT/.github/workflows/ci.yml" <<EOF
jobs:
  a:
    steps:
      - uses: actions/checkout@$(sha 410) # v4.1.0
EOF
  export HIDE_COMMANDS="actionlint zizmor"
  local before
  before=$(sha256_file "$DEV_PROJECT/.github/workflows/ci.yml")
  run_actions 'dev-update-actions --yes'
  [ "$status" -eq 1 ]
  [[ "$output" == *"release age of v4.3.0 could not be checked"* ]]
  [[ "$output" == *"GitHub Actions update failed: 1 of 1 action reference failed."* ]]
  [ "$(sha256_file "$DEV_PROJECT/.github/workflows/ci.yml")" = "$before" ]
}

# --- Authorization and publication ------------------------------------------

@test "dev actions: a dry run changes nothing and creates no backup" {
  write_ci_workflow
  export HIDE_COMMANDS="gh actionlint zizmor"
  local before
  before=$(sha256_file "$DEV_PROJECT/.github/workflows/ci.yml")
  run_actions '_dev_confirm() { print -u2 -- CONFIRM_CALLED; return 0; }
    dev-update-actions --dry-run'
  [ "$status" -eq 0 ]
  [[ "$output" == *"Dry run: 3 action references planned; nothing was changed."* ]]
  [[ "$output" != *"CONFIRM_CALLED"* ]]
  [ "$(sha256_file "$DEV_PROJECT/.github/workflows/ci.yml")" = "$before" ]
  [ ! -e "$DEV_PROJECT/.dev-suite-backups" ]
  [ -z "$(find "$TMPDIR" -mindepth 1 -print -quit)" ]
}

@test "dev actions: a declined or unavailable confirmation changes nothing" {
  write_ci_workflow
  export HIDE_COMMANDS="gh actionlint zizmor"
  local before
  before=$(sha256_file "$DEV_PROJECT/.github/workflows/ci.yml")
  run_actions '_dev_confirm() { return 1; }; dev-update-actions'
  [ "$status" -eq 0 ]
  [[ "$output" == *"Cancelled: nothing was changed."* ]]
  [ "$(sha256_file "$DEV_PROJECT/.github/workflows/ci.yml")" = "$before" ]

  run_actions 'dev-update-actions'
  [ "$status" -eq 1 ]
  [[ "$output" == *"Non-interactive GitHub Actions updates require --yes."* ]]
  [ "$(sha256_file "$DEV_PROJECT/.github/workflows/ci.yml")" = "$before" ]
  [ ! -e "$DEV_PROJECT/.dev-suite-backups" ]
}

@test "dev actions: --yes backs up each changed file before atomic publication" {
  write_ci_workflow
  cp "$DEV_PROJECT/.github/workflows/ci.yml" "$TEST_TEMP_DIR/ci.original"
  chmod 640 "$DEV_PROJECT/.github/workflows/ci.yml"
  run_actions 'dev-update-actions --yes'
  [ "$status" -eq 0 ]
  [[ "$output" == *"workflows/ci.yml: 3 references updated"* ]]
  [ "$(file_mode "$DEV_PROJECT/.github/workflows/ci.yml")" = 640 ]
  local backup
  backup=$(find "$DEV_PROJECT/.dev-suite-backups" -type f \
    -name '.v2-%2Egithub%2Fworkflows%2Fci.yml.*.bak')
  [ -n "$backup" ]
  [ "$(file_mode "$backup")" = 600 ]
  cmp -s "$backup" "$TEST_TEMP_DIR/ci.original"
  [ "$(file_mode "$DEV_PROJECT/.dev-suite-backups")" = 700 ]
}

@test "dev actions: a caller with FORCE_FLOAT still sees how many references changed" {
  write_ci_workflow
  export HIDE_COMMANDS="gh actionlint zizmor"
  run_actions '
    setopt force_float
    dev-update-actions --yes || return 91
    [[ -o force_float ]]
  '
  [ "$status" -eq 0 ]
  [[ "$output" == *"workflows/ci.yml: 3 references updated"* ]]
}

@test "dev actions: formatting outside the reference and its comment is preserved byte for byte" {
  local -a workflow_header=(
    'on: push'
    'jobs:'
    '  check:'
    '    runs-on: ubuntu-latest'
    '    steps:'
  )
  {
    printf '%s\r\n' \
      "${workflow_header[@]}" \
      "      - uses:   'actions/checkout@$(sha 410)'   #   v4.1.0 (pinned by hand)"
    printf '      - uses: "owner2/tool@1.2.0"\t\r\n'
    printf '%s\r\n' \
      "      - uses: actions/checkout@$(sha 410) # keep: reviewed" \
      '      # uses: actions/checkout@v1 is only a comment' \
      '      - name: "Ünïcode ✓"' \
      '        run: echo ok'
    printf '      - uses: actions/checkout@v4'
  } > "$DEV_PROJECT/.github/workflows/crlf.yml"

  {
    printf '%s\r\n' \
      "${workflow_header[@]}" \
      "      - uses:   'actions/checkout@$(sha 430)'   #   v4.3.0 (pinned by hand)"
    printf '      - uses: "owner2/tool@%s"\t# 1.3.0\r\n' "$(sha 1300)"
    printf '%s\r\n' \
      "      - uses: actions/checkout@$(sha 430) # v4.3.0 # keep: reviewed" \
      '      # uses: actions/checkout@v1 is only a comment' \
      '      - name: "Ünïcode ✓"' \
      '        run: echo ok'
    printf '      - uses: actions/checkout@%s # v4.3.0' "$(sha 430)"
  } > "$TEST_TEMP_DIR/expected.yml"

  run_actions 'dev-update-actions --yes'
  [ "$status" -eq 0 ]
  cmp "$DEV_PROJECT/.github/workflows/crlf.yml" "$TEST_TEMP_DIR/expected.yml"
}

# --- Validation and rollback -------------------------------------------------

# A new-sha validator exits with <updated-status> for a file that holds the new
# SHA and with <original-status> otherwise.
# Usage: write_validator <tool> <always|new-sha> [updated-status original-status]
write_validator() {
  local tool_name="$1" behavior="$2" updated_status="${3:-1}" original_status="${4:-0}"
  cat > "$TEST_MOCK_BIN/$tool_name" <<EOF
#!/usr/bin/env bash
printf '$tool_name:%s\n' "\$*" >> "\$ACTIONS_LOG"
case "$behavior" in
  always) echo "finding: existing problem"; exit 13 ;;
  new-sha)
    for arg in "\$@"; do
      if [[ -f "\$arg" ]] && grep -q '$(sha 430)' "\$arg"; then
        echo "\$arg:7:9: input \"ref\" is not defined in the updated action"
        exit $updated_status
      fi
    done
    exit $original_status
    ;;
esac
exit 0
EOF
  chmod +x "$TEST_MOCK_BIN/$tool_name"
}

@test "dev actions: a validator that fails only after the update rolls every file back" {
  write_ci_workflow
  mkdir -p "$DEV_PROJECT/.github/actions/setup"
  printf 'runs:\n  using: composite\n  steps:\n    - uses: actions/checkout@v4.1.0\n' \
    > "$DEV_PROJECT/.github/actions/setup/action.yml"
  local ci_before action_before
  ci_before=$(sha256_file "$DEV_PROJECT/.github/workflows/ci.yml")
  action_before=$(sha256_file "$DEV_PROJECT/.github/actions/setup/action.yml")
  write_validator actionlint new-sha
  export HIDE_COMMANDS="gh zizmor"
  run_actions 'dev-update-actions --yes'
  [ "$status" -eq 1 ]
  [[ "$output" == *"is not defined in the updated action"* ]]
  [[ "$output" == *"actionlint failed on the updated files; restoring the originals."* ]]
  [[ "$output" == *"zizmor is not installed; its validation was skipped."* ]]
  [ "$(sha256_file "$DEV_PROJECT/.github/workflows/ci.yml")" = "$ci_before" ]
  [ "$(sha256_file "$DEV_PROJECT/.github/actions/setup/action.yml")" = "$action_before" ]
  # actionlint lints workflows only; composite action files are not passed.
  if grep '^actionlint:' "$ACTIONS_LOG" | grep -q 'action.yml'; then
    return 1
  fi
  grep -q '^actionlint:-no-color -- .github/workflows/ci.yml$' "$ACTIONS_LOG"
  [ -n "$(find "$DEV_PROJECT/.dev-suite-backups" -name '*.bak' -print -quit)" ]
}

@test "dev actions: findings that the original files already had keep the update" {
  write_ci_workflow
  write_validator zizmor always
  export HIDE_COMMANDS="gh actionlint"
  run_actions 'dev-update-actions --yes'
  [ "$status" -eq 1 ]
  [[ "$output" == *"zizmor reported findings that the original files already had; the update was kept."* ]]
  grep -Fq "actions/checkout@$(sha 430) # v4.3.0" \
    "$DEV_PROJECT/.github/workflows/ci.yml"
  grep -q '^zizmor:--offline -- .github/workflows/ci.yml$' "$ACTIONS_LOG"
}

@test "dev actions: validation runs the installed tools, not same-named functions" {
  write_ci_workflow
  write_validator actionlint new-sha 0
  write_validator zizmor new-sha 0
  export HIDE_COMMANDS="gh"
  run_actions '
    actionlint() { print -r -- "actionlint $*" >> "$HOME/function-calls"; }
    zizmor() { print -r -- "zizmor $*" >> "$HOME/function-calls"; }
    functions[bounded_run]="${functions[_dev_run_with_timeout]}"
    _dev_run_with_timeout() {
      print -r -- "$2" >> "$HOME/programs"
      bounded_run "$@"
    }
    dev-update-actions --yes
  '
  [ "$status" -eq 0 ]
  [ ! -e "$HOME/function-calls" ]
  local tool
  for tool in actionlint zizmor; do
    # One run on the original files and one on the updated files.
    [ "$(grep -c "^$tool:" "$ACTIONS_LOG")" -eq 2 ] || return 1
    # A bare name here would let PATH choose again after the lookup.
    [ "$(grep -Fxc "$TEST_MOCK_BIN/$tool" "$HOME/programs")" -eq 2 ] || return 1
  done
}

@test "dev actions: a function without its program is not an installed validator" {
  local tool
  for tool in actionlint zizmor; do
    [[ ! -x "/usr/bin/$tool" && ! -x "/bin/$tool" ]] || skip "a system $tool is on the base PATH"
  done
  write_ci_workflow
  export HIDE_COMMANDS="gh"
  run_actions '
    path=("$TEST_MOCK_BIN" "$PREVIEW_PYTHON_ENV/bin" /usr/bin /bin)
    actionlint() { print -r -- "actionlint $*" >> "$HOME/function-calls"; }
    zizmor() { print -r -- "zizmor $*" >> "$HOME/function-calls"; }
    dev-update-actions --yes
  '
  [ "$status" -eq 0 ]
  [[ "$output" == *"actionlint is not installed; its validation was skipped."* ]]
  [[ "$output" == *"zizmor is not installed; its validation was skipped."* ]]
  [[ "$output" != *"findings that the original files already had"* ]]
  [ ! -e "$HOME/function-calls" ]
}

@test "dev actions: a validator interrupted after publication restores the originals" {
  write_ci_workflow
  cp "$DEV_PROJECT/.github/workflows/ci.yml" "$TEST_TEMP_DIR/ci.original"
  export HIDE_COMMANDS="gh"
  write_validator zizmor new-sha 0
  # The result does not depend on whether the original files already failed.
  local original_status
  for original_status in 0 1; do
    write_validator actionlint new-sha 143 "$original_status"
    : > "$ACTIONS_LOG"
    run_actions 'dev-update-actions --yes'
    [ "$status" -eq 143 ]
    [[ "$output" == *"Interrupted during validation; restoring the originals."* ]]
    [[ "$output" != *"the update was kept"* ]]
    cmp "$DEV_PROJECT/.github/workflows/ci.yml" "$TEST_TEMP_DIR/ci.original"
    # Only the run on the original files, before the interruption.
    [ "$(grep -c '^zizmor:' "$ACTIONS_LOG")" -eq 1 ]
  done
}

@test "dev actions: a validator interrupted on the original files stops before any backup" {
  write_ci_workflow
  cp "$DEV_PROJECT/.github/workflows/ci.yml" "$TEST_TEMP_DIR/ci.original"
  export HIDE_COMMANDS="gh"
  write_validator actionlint new-sha 0 130
  write_validator zizmor new-sha 0
  run_actions 'dev-update-actions --yes'
  [ "$status" -eq 130 ]
  [[ "$output" == *"Interrupted during validation; no file was modified."* ]]
  if grep -q '^zizmor:' "$ACTIONS_LOG"; then return 1; fi

  write_validator actionlint new-sha
  write_validator zizmor new-sha 0 143
  run_actions 'dev-update-actions --yes'
  [ "$status" -eq 143 ]
  cmp "$DEV_PROJECT/.github/workflows/ci.yml" "$TEST_TEMP_DIR/ci.original"
  [ ! -e "$DEV_PROJECT/.dev-suite-backups" ]
}

@test "dev actions: a failed publication restores the files already published" {
  write_ci_workflow
  printf 'jobs:\n  a:\n    steps:\n      - uses: owner2/tool@1.2.0\n' \
    > "$DEV_PROJECT/.github/workflows/zz-second.yml"
  local ci_before second_before
  ci_before=$(sha256_file "$DEV_PROJECT/.github/workflows/ci.yml")
  second_before=$(sha256_file "$DEV_PROJECT/.github/workflows/zz-second.yml")
  run_actions '
    functions[_dev_update_publish_snapshot_real]="${functions[_dev_update_publish_snapshot]}"
    _dev_update_publish_snapshot() {
      [[ "$1" == */candidate.* && "$2" == */zz-second.yml ]] && return 1
      _dev_update_publish_snapshot_real "$@"
    }
    dev-update-actions --yes
  '
  [ "$status" -eq 1 ]
  [[ "$output" == *"workflows/ci.yml: 3 references updated"* ]]
  [[ "$output" == *"Could not publish .github/workflows/zz-second.yml atomically."* ]]
  [[ "$output" == *"Restored workflows/ci.yml."* ]]
  [ "$(sha256_file "$DEV_PROJECT/.github/workflows/ci.yml")" = "$ci_before" ]
  [ "$(sha256_file "$DEV_PROJECT/.github/workflows/zz-second.yml")" = "$second_before" ]
}

# Two workflow files whose second one receives STAGING_SIGNAL while it is staged,
# after the last check that the command itself makes. Renames onto a live
# workflow are listed in publications.
write_staging_signal_project() {
  write_ci_workflow
  printf 'jobs:\n  a:\n    steps:\n      - uses: owner2/tool@1.2.0\n' \
    > "$DEV_PROJECT/.github/workflows/zz-second.yml"
  cp "$DEV_PROJECT/.github/workflows/ci.yml" "$TEST_TEMP_DIR/ci.original"
  cp "$DEV_PROJECT/.github/workflows/zz-second.yml" "$TEST_TEMP_DIR/second.original"
  cat > "$TEST_MOCK_BIN/cp" <<'EOF'
#!/usr/bin/env sh
for last do :; done
case "$last" in
  */zz-second.yml.zdx-publish.*)
    if [ -n "${EDITED_WORKFLOW:-}" ]; then printf '# edited\n' >> "$EDITED_WORKFLOW"; fi
    kill -s "$STAGING_SIGNAL" "$ZDX_MAIN_PID"
    ;;
esac
exec /bin/cp "$@"
EOF
  cat > "$TEST_MOCK_BIN/mv" <<'EOF'
#!/usr/bin/env sh
for last do :; done
case "$last" in
  */.github/workflows/*.yml) printf '%s\n' "${last##*/}" >> "$HOME/publications" ;;
esac
exec /bin/mv "$@"
EOF
  chmod -- 755 "$TEST_MOCK_BIN/cp" "$TEST_MOCK_BIN/mv"
}

# Runs the update as a maintenance step and prints the result that it records.
run_signalled_step() {
  run_actions '
    export ZDX_MAIN_PID=$$
    _dev_step_exec dev-update-actions --yes
    local -i step_status=$?
    print -u2 -r -- "STEP:${reply[1]}:${reply[2]}"
    return $step_status
  '
}

@test "dev actions: a signal while a file is staged never publishes it and restores the others" {
  write_staging_signal_project
  export STAGING_SIGNAL
  local interruption
  for interruption in 'INT 130' 'TERM 143'; do
    STAGING_SIGNAL="${interruption% *}"
    : > "$HOME/publications"
    run_signalled_step
    [ "$status" -eq "${interruption#* }" ]
    # The first file is published and then restored; the second never moves.
    [ "$(cat "$HOME/publications")" = $'ci.yml\nci.yml' ]
    [[ "$output" == *"Restored workflows/ci.yml."* ]]
    [[ "$output" == *"STEP:interrupted:publication interrupted; files restored"* ]]
    [[ "$output" != *"Could not publish"* && "$output" != *"publication failed"* ]]
    cmp "$TEST_TEMP_DIR/ci.original" "$DEV_PROJECT/.github/workflows/ci.yml"
    cmp "$TEST_TEMP_DIR/second.original" "$DEV_PROJECT/.github/workflows/zz-second.yml"
  done
}

@test "dev actions: an interrupted run names a published file that it could not restore" {
  write_staging_signal_project
  export STAGING_SIGNAL=TERM
  # An edit made after the publication must survive the rollback.
  export EDITED_WORKFLOW="$DEV_PROJECT/.github/workflows/ci.yml"
  run_signalled_step
  [ "$status" -eq 143 ]
  [ "$(cat "$HOME/publications")" = ci.yml ]
  [[ "$output" == *"Could not restore .github/workflows/ci.yml."* ]]
  [[ "$output" == *"STEP:interrupted:publication interrupted; rollback incomplete"* ]]
  [[ "$output" != *"publication failed"* ]]
  grep -Fxq '# edited' "$EDITED_WORKFLOW"
  cmp "$TEST_TEMP_DIR/second.original" "$DEV_PROJECT/.github/workflows/zz-second.yml"
}

# --- Network failures and refused input ---------------------------------------

@test "dev actions: one failed tag query is reported without blocking the other actions" {
  write_ci_workflow
  printf '128\n' > "$ACTIONS_TAGS/owner2__tool.status"
  run_actions 'dev-update-actions --yes'
  [ "$status" -eq 1 ]
  [[ "$output" == *"Could not list the tags of owner2/tool (status 128)."* ]]
  [[ "$output" == *"Could not resolve host: github.com"* ]]
  [[ "$output" == *"tag query failed (status 128)"* ]]
  [[ "$output" == *"completed with partial failures: 1 of 5 action references failed."* ]]
  [[ "$output" == *"Retry after resolving the errors above: dev-menu dev-update-actions"* ]]
  grep -Fq "actions/checkout@$(sha 430) # v4.3.0" \
    "$DEV_PROJECT/.github/workflows/ci.yml"
  grep -Fq 'owner2/tool@1.2.0' "$DEV_PROJECT/.github/workflows/ci.yml"
}

@test "dev actions: a timed-out query stops later batches" {
  write_ci_workflow
  printf '124\n' > "$ACTIONS_TAGS/actions__checkout.status"
  run_actions '_DEV_ACTIONS_JOBS=1; dev-update-actions --dry-run'
  [ "$status" -eq 1 ]
  [ "$(ls_remote_count)" -eq 1 ]
  [[ "$output" == *"tag query timed out"* ]]
  [[ "$output" == *"not queried after a github.com timeout"* ]]
}

@test "dev actions: an interrupted tag query stops the update with its status" {
  write_ci_workflow
  cp "$DEV_PROJECT/.github/workflows/ci.yml" "$TEST_TEMP_DIR/ci.original"
  printf '143\n' > "$ACTIONS_TAGS/owner2__tool.status"
  run_actions '_DEV_ACTIONS_JOBS=1; dev-update-actions --yes'
  [ "$status" -eq 143 ]
  [[ "$output" == *"Interrupted while listing tags; no file was modified."* ]]
  [ "$(ls_remote_count)" -eq 2 ]
  cmp "$DEV_PROJECT/.github/workflows/ci.yml" "$TEST_TEMP_DIR/ci.original"

  # A deadline earlier in the same batch does not hide the interruption.
  printf '124\n' > "$ACTIONS_TAGS/actions__checkout.status"
  run_actions 'dev-update-actions --yes'
  [ "$status" -eq 143 ]
  cmp "$DEV_PROJECT/.github/workflows/ci.yml" "$TEST_TEMP_DIR/ci.original"
  [ ! -e "$DEV_PROJECT/.dev-suite-backups" ]
}

@test "dev actions: an interrupted gh query stops the update with its status" {
  write_network_action_workflow
  export HIDE_COMMANDS="actionlint zizmor"
  export GH_AUTH_STATUS=130
  run_actions 'dev-update-actions --yes'
  [ "$status" -eq 130 ]
  [[ "$output" == *"Interrupted while planning; no file was modified."* ]]
  [[ "$output" != *"Release ages were not checked"* ]]
  if grep -q '^gh:api' "$ACTIONS_LOG"; then return 1; fi

  export GH_AUTH_STATUS=0
  gh_release actions/checkout v4.3.0 "$(days_ago 30)"
  printf '143\n' > "$ACTIONS_GH/repos__actions__checkout__releases__tags__v4.3.0.status"
  run_actions 'dev-update-actions --yes'
  [ "$status" -eq 143 ]
  [ "$(grep -c '^gh:api ' "$ACTIONS_LOG")" -eq 1 ]

  # Without a release, the commit date is the query that can be interrupted.
  rm "$ACTIONS_GH/repos__actions__checkout__releases__tags__v4.3.0"
  printf '%s\n' "$(days_ago 30)" > "$ACTIONS_GH/repos__actions__checkout__commits__$(sha 430)"
  printf '130\n' > "$ACTIONS_GH/repos__actions__checkout__commits__$(sha 430).status"
  run_actions 'dev-update-actions --yes'
  [ "$status" -eq 130 ]
  cmp "$TEST_TEMP_DIR/network.original" "$DEV_PROJECT/.github/workflows/network.yml"
  [ ! -e "$DEV_PROJECT/.dev-suite-backups" ]
}

@test "dev actions: an interrupted interpreter stops the update with its status" {
  write_ci_workflow
  cp "$DEV_PROJECT/.github/workflows/ci.yml" "$TEST_TEMP_DIR/ci.original"
  cat > "$TEST_MOCK_BIN/python3" <<'EOF'
#!/usr/bin/env bash
if [[ -n "${STOP_AT:-}" ]]; then
  # shellcheck disable=SC2053 # STOP_AT is a pattern
  [[ " $* " != *$STOP_AT* ]] || exit 143
fi
exec "$REAL_PREVIEW_PYTHON" "$@"
EOF
  chmod +x "$TEST_MOCK_BIN/python3"
  # The scan, the live fingerprint, the rewrite, and the candidate fingerprint.
  for STOP_AT in ' - scan ' ' - /*/ci.yml ' ' - rewrite ' ' - /*/candidate.1 '; do
    export STOP_AT
    run_actions 'dev-update-actions --yes'
    [ "$status" -eq 143 ]
    cmp "$DEV_PROJECT/.github/workflows/ci.yml" "$TEST_TEMP_DIR/ci.original"
  done
  # The first fingerprint after authorization.
  unset STOP_AT
  run_actions '
    _dev_confirm() { export STOP_AT=" - /*/candidate.1 "; return 0; }
    dev-update-actions
  '
  [ "$status" -eq 143 ]
  [ ! -e "$DEV_PROJECT/.dev-suite-backups" ]
  # The shared snapshot, backup, and publication steps report it themselves.
  local step
  for step in copy_snapshot prepare_file_backup publish_snapshot; do
    run_actions "_dev_update_$step() { return 143; }; dev-update-actions --yes"
    [ "$status" -eq 143 ]
    cmp "$DEV_PROJECT/.github/workflows/ci.yml" "$TEST_TEMP_DIR/ci.original"
  done
}

@test "dev actions: tag queries use HTTPS only without credentials or prompts" {
  write_ci_workflow
  run_actions 'dev-update-actions --dry-run'
  [ "$status" -eq 0 ]
  grep -Fxq 'ls-remote:--no-pager -c credential.helper= -c core.askPass= -c http.extraHeader= -c protocol.allow=never -c protocol.https.allow=always ls-remote --tags -- https://github.com/actions/checkout' "$ACTIONS_LOG"
  [ "$(grep -c '^env:0::1$' "$ACTIONS_LOG")" -eq 3 ]
}

@test "dev actions: invalid owner, repository, path, or ref values are refused before any query" {
  cat > "$DEV_PROJECT/.github/workflows/bad.yml" <<'EOF'
jobs:
  a:
    steps:
      - uses: -evil/repo@v1
      - uses: owner/repo@v1;id
      - uses: owner/../repo@v1
      - uses: owner/repo@$(id)
      - uses: owner/repo
      - uses: owner/repo/../../x@v1
      - uses: owner/re po@v1
EOF
  run_actions 'dev-update-actions --yes'
  [ "$status" -eq 0 ]
  [ "$(ls_remote_count)" -eq 0 ]
  [ "$(grep -c 'invalid reference; not queried' <<<"$output")" -eq 7 ]
  [[ "$output" == *"No action reference needs an update."* ]]
  [ ! -e "$DEV_PROJECT/.dev-suite-backups" ]
}

@test "dev actions: an unusable last path segment is invalid and never blocks valid updates" {
  # "-" marks an empty field in the scanner records, so it cannot be a path.
  cat > "$DEV_PROJECT/.github/workflows/slash.yml" <<'EOF'
jobs:
  a:
    steps:
      - uses: actions/checkout/@v4.1.0
      - uses: actions/checkout/-@v4.1.0
      - uses: owner2/tool@1.2.0
EOF
  run_actions 'dev-update-actions --yes'
  [ "$status" -eq 0 ]
  [ "$(grep -c 'invalid reference; not queried' <<<"$output")" -eq 2 ]
  [ "$(ls_remote_count)" -eq 1 ]
  grep -Fxq '      - uses: actions/checkout/@v4.1.0' \
    "$DEV_PROJECT/.github/workflows/slash.yml"
  grep -Fxq '      - uses: actions/checkout/-@v4.1.0' \
    "$DEV_PROJECT/.github/workflows/slash.yml"
  grep -Fxq "      - uses: owner2/tool@$(sha 1300) # 1.3.0" \
    "$DEV_PROJECT/.github/workflows/slash.yml"
}

# --- Full maintenance --------------------------------------------------------

@test "dev actions: full maintenance lists the step as not applicable without workflows" {
  rm -rf "$DEV_PROJECT/.github"
  run_actions '
    _dev_delegate_sys() { return 0; }
    dev-update-actions() { print -r -- "UNEXPECTED_ACTIONS"; }
    dev-clean-all() { return 0; }
    dev-update-all --yes
  '
  [ "$status" -eq 0 ]
  [[ "$output" != *"UNEXPECTED_ACTIONS"* ]]
  printf '%s\n' "$output" | grep -Eq \
    '^  ⊘  GitHub Actions +not applicable [(]no [.]github/workflows[)]$'
  printf '%s\n' "$output" | grep -Eq \
    '^  GitHub Actions +⊘ skipped +no [.]github/workflows$'
}

@test "dev actions: full maintenance runs the step after the hooks with aggregate authorization" {
  write_ci_workflow
  printf '[project]\nname = "demo"\n' > "$DEV_PROJECT/pyproject.toml"
  : > "$DEV_PROJECT/.pre-commit-config.yaml"
  run_actions '
    _dev_pypi_check_connectivity() { return 0; }
    _dev_delegate_sys() { print -r -- "STEP:toolchain"; }
    dev-update-deps() { print -r -- "STEP:deps"; }
    dev-update-precommit() { print -r -- "STEP:precommit"; }
    dev-update-actions() {
      print -r -- "STEP:actions:$*"
      _dev_report_result updated "3 action references" "unused"
    }
    dev-update-terraform() { return 0; }
    dev-update-tflint() { return 0; }
    dev-clean-all() { print -r -- "STEP:clean"; }
    dev-update-all --yes
  '
  [ "$status" -eq 0 ]
  printf '%s\n' "$output" | grep -Eq \
    '^  [0-9]  GitHub Actions +Pin workflow actions to newer release SHAs in the current major[.]$'
  [[ "$output" == *"STEP:precommit"*"STEP:actions:--yes"*"STEP:clean"* ]]
  [[ "$output" == *"GitHub Actions — updated: 3 action references"* ]]
}

@test "dev actions: full maintenance reports the real step result and previews it in a dry run" {
  write_ci_workflow
  run_actions '
    _dev_delegate_sys() { return 0; }
    dev-clean-all() { return 0; }
    dev-update-all --yes
  '
  [ "$status" -eq 0 ]
  [[ "$output" == *"GitHub Actions — updated: 3 action references (actions/checkout v4.1.0 → v4.3.0"* ]]
  printf '%s\n' "$output" | grep -Eq '^  GitHub Actions +✔ updated '
  grep -Fq "owner2/tool@$(sha 1300) # 1.3.0" \
    "$DEV_PROJECT/.github/workflows/ci.yml"

  write_ci_workflow
  run_actions '
    dev-update-deps() { print -r -- "UNEXPECTED_DEPS"; }
    dev-clean-all() { return 0; }
    dev-update-all --dry-run
  '
  [ "$status" -eq 0 ]
  [[ "$output" != *"UNEXPECTED_DEPS"* ]]
  [[ "$output" == *"GitHub Actions preview — planned: 3 action references"* ]]
  grep -Fq 'owner2/tool@1.2.0' "$DEV_PROJECT/.github/workflows/ci.yml"
}

# --- Public surface ----------------------------------------------------------

@test "dev actions: menu, dependencies, batch eligibility, and completion agree" {
  export HIDE_COMMANDS="git"
  run_actions '
    _dev_menu_rows | grep -F "|dev-update-actions|" || return 1
    _dev_menu_batch_rows | grep -F "dev-update-actions" && return 2
    _dev_command_batch_safe dev-update-actions && return 3
    _dev_cmd_deps dev-update-actions reply
    [[ "$REPLY" == git ]] || return 4
    return 0
  '
  [ "$status" -eq 0 ]
  [[ "$output" == *"○ Update GitHub Actions (missing: git)|dev-update-actions|"* ]]

  local completion="$TEST_SUITE_ROOT/completions/_dev-menu"
  run env COMPLETION="$completion" zsh -f -c '
    emulate -R zsh
    typeset -a words=(dev-update-actions)
    _arguments() { print -rl -- "$@"; }
    source "$COMPLETION"
  '
  [ "$status" -eq 0 ]
  [[ "$output" == *"--dry-run[Show the planned action updates without writing]"* ]]
  [[ "$output" == *"--major[Also allow newer major versions]"* ]]
  [[ "$output" == *"--yes[Confirm the action updates]"* ]]
  [[ "$output" == *"--help[Show command usage]"* ]]
}

# Malformed network replies must be exercised after the real tag query and
# before publication, with a known valid release retained as a control.
write_network_action_workflow() {
  cat > "$DEV_PROJECT/.github/workflows/network.yml" <<EOF2
jobs:
  fixture:
    steps:
      - uses: actions/checkout@$(sha 410) # v4.1.0
EOF2
  cp "$DEV_PROJECT/.github/workflows/network.yml" "$TEST_TEMP_DIR/network.original"
}

write_malformed_newer_tags() {
  printf '%s\trefs/tags/v4.99.0\n' 'gggggggggggggggggggggggggggggggggggggggg'
  printf '%039d\trefs/tags/v4.98.0\n' 1
  printf '%041d\trefs/tags/v4.97.0\n' 1
  printf '%s refs/tags/v4.96.0\n' "$(sha 4960)"
  printf '%s\trefs/tags/v4.95.0\r\n' "$(sha 4950)"
  printf '%s\trefs/tags/v4.94.0/../evil\n' "$(sha 4940)"
  printf '%s\trefs/tags/v4.93.0.lock\n' "$(sha 4930)"
  printf '%s\trefs/tags/v4.92.0$(touch injected)\n' "$(sha 4920)"
  printf '%s\trefs/tags/v４.91.0\n' "$(sha 4910)"
  printf 'not-a-listing-line\n'
}

@test "dev network actions: malformed tag records are ignored beside a valid newer release" {
  write_network_action_workflow
  {
    printf '%s\trefs/tags/v4.1.0\n' "$(sha 410)"
    printf '%s\trefs/tags/v4.2.0\n' "$(sha 420)"
    write_malformed_newer_tags
  } > "$ACTIONS_TAGS/actions__checkout"
  run_actions 'dev-update-actions --yes > "$HOME/network.stdout"'
  [ "$status" -eq 0 ]
  [ "$(ls_remote_count)" -eq 1 ]
  grep -Fq "actions/checkout@$(sha 420) # v4.2.0" \
    "$DEV_PROJECT/.github/workflows/network.yml"
  [ ! -e "$DEV_PROJECT/injected" ]
  [ ! -s "$HOME/network.stdout" ]
}

@test "dev network actions: malformed newer records alone never rewrite the current workflow" {
  write_network_action_workflow
  {
    printf '%s\trefs/tags/v4.1.0\n' "$(sha 410)"
    write_malformed_newer_tags
  } > "$ACTIONS_TAGS/actions__checkout"
  run_actions 'dev-update-actions --yes > "$HOME/network.stdout"'
  [ "$status" -eq 0 ]
  [ "$(ls_remote_count)" -eq 1 ]
  cmp "$TEST_TEMP_DIR/network.original" "$DEV_PROJECT/.github/workflows/network.yml"
  [ ! -e "$DEV_PROJECT/.dev-suite-backups" ]
  [ ! -e "$DEV_PROJECT/injected" ]
  [ ! -s "$HOME/network.stdout" ]
}

@test "dev network actions: an oversized listing fails even after emitting usable tags" {
  write_network_action_workflow
  {
    printf '%s\trefs/tags/v4.1.0\n' "$(sha 410)"
    printf '%s\trefs/tags/v4.3.0\n' "$(sha 430)"
  } > "$ACTIONS_TAGS/actions__checkout"
  make_sized_file "$ACTIONS_TAGS/actions__checkout" "$((16 * 1024 * 1024 + 1))"
  [ "$(file_size "$ACTIONS_TAGS/actions__checkout")" -gt "$((16 * 1024 * 1024))" ]
  run_actions 'dev-update-actions --yes > "$HOME/network.stdout"'
  [ "$status" -eq 1 ]
  [[ "$output" == *"tag query failed"* ]]
  [ "$(ls_remote_count)" -eq 1 ]
  grep -Eq '^listing-status:[1-9][0-9]*$' "$ACTIONS_LOG"
  cmp "$TEST_TEMP_DIR/network.original" "$DEV_PROJECT/.github/workflows/network.yml"
  [ ! -e "$DEV_PROJECT/.dev-suite-backups" ]
  [ ! -s "$HOME/network.stdout" ]
}

@test "dev network actions: failed partial tag queries cannot publish their valid prefix" {
  local query_status
  for query_status in 128 124; do
    write_network_action_workflow
    printf '%s\n' "$query_status" > "$ACTIONS_TAGS/actions__checkout.partial-status"
    : > "$ACTIONS_LOG"
    run_actions 'dev-update-actions --yes > "$HOME/network.stdout"'
    [ "$status" -eq 1 ]
    [ "$(ls_remote_count)" -eq 1 ]
    cmp "$TEST_TEMP_DIR/network.original" "$DEV_PROJECT/.github/workflows/network.yml"
    [ ! -e "$DEV_PROJECT/.dev-suite-backups" ]
    [ ! -s "$HOME/network.stdout" ]
  done
}

@test "dev network actions: non-integer release and commit dates fail the reference closed" {
  write_network_action_workflow
  export HIDE_COMMANDS="actionlint zizmor"
  local epoch
  for epoch in 'not-json' '{"message":"API rate limit exceeded"}' 'null' \
    '"1700000000"' '1700000000.0' '-1' '17000000000000' $'1700000000\r' \
    $'1700000000\nnot-a-date'; do
    printf '%s\n' "$epoch" > "$ACTIONS_GH/repos__actions__checkout__releases__tags__v4.3.0"
    printf '%s\n' "$(days_ago 30)" > "$ACTIONS_GH/repos__actions__checkout__commits__$(sha 430)"
    : > "$ACTIONS_LOG"
    run_actions '_dev_actions_release_epoch actions checkout v4.3.0 0000000000000000000000000000000000000430 "$HOME/release.err"'
    [ "$status" -eq 1 ]
    [ -z "$output" ]
    [ "$(grep -c '^gh:api ' "$ACTIONS_LOG")" -eq 1 ]

    rm "$ACTIONS_GH/repos__actions__checkout__releases__tags__v4.3.0"
    printf '%s\n' "$epoch" > "$ACTIONS_GH/repos__actions__checkout__commits__$(sha 430)"
    : > "$ACTIONS_LOG"
    run_actions 'dev-update-actions --yes > "$HOME/network.stdout"'
    [ "$status" -eq 1 ]
    [[ "$output" == *"release age of v4.3.0 could not be checked"* ]]
    [ "$(grep -c '^gh:api ' "$ACTIONS_LOG")" -eq 2 ]
    cmp "$TEST_TEMP_DIR/network.original" "$DEV_PROJECT/.github/workflows/network.yml"
    [ ! -e "$DEV_PROJECT/.dev-suite-backups" ]
    [ ! -s "$HOME/network.stdout" ]
  done
}

@test "dev network actions: failed API calls cannot publish an otherwise integer date" {
  write_network_action_workflow
  export HIDE_COMMANDS="actionlint zizmor"
  gh_release actions/checkout v4.3.0 "$(days_ago 30)"
  printf '%s\n' "$(days_ago 30)" > "$ACTIONS_GH/repos__actions__checkout__commits__$(sha 430)"
  printf '1\n' > "$ACTIONS_GH/repos__actions__checkout__releases__tags__v4.3.0.status"
  printf '1\n' > "$ACTIONS_GH/repos__actions__checkout__commits__$(sha 430).status"
  # The release call fails first, and then, without a release, the commit call.
  local -i calls
  for calls in 1 2; do
    : > "$ACTIONS_LOG"
    run_actions 'dev-update-actions --yes > "$HOME/network.stdout"'
    [ "$status" -eq 1 ]
    [[ "$output" == *"release age of v4.3.0 could not be checked"* ]]
    [ "$(grep -c '^gh:api ' "$ACTIONS_LOG")" -eq "$calls" ]
    cmp "$TEST_TEMP_DIR/network.original" "$DEV_PROJECT/.github/workflows/network.yml"
    [ ! -e "$DEV_PROJECT/.dev-suite-backups" ]
    [ ! -s "$HOME/network.stdout" ]
    rm -f "$ACTIONS_GH/repos__actions__checkout__releases__tags__v4.3.0"
  done
}

@test "dev network actions: only a missing release falls back to the commit date" {
  write_network_action_workflow
  export HIDE_COMMANDS="actionlint zizmor"
  local release="$ACTIONS_GH/repos__actions__checkout__releases__tags__v4.3.0"
  printf '%s\n' "$(days_ago 30)" > "$ACTIONS_GH/repos__actions__checkout__commits__$(sha 430)"
  printf '{"message":"no release date"}\n' > "$release"

  # Malformed data, a deadline, a server error, and a network error.
  local answer
  for answer in '0|' '124|' '1|gh: HTTP 502' '1|error connecting to api.github.com'; do
    printf '%s\n' "${answer%%|*}" > "$release.status"
    printf '%s\n' "${answer#*|}" > "$release.stderr"
    : > "$ACTIONS_LOG"
    run_actions 'dev-update-actions --yes > "$HOME/network.stdout"'
    [ "$status" -eq 1 ]
    [[ "$output" == *"release age of v4.3.0 could not be checked"* ]]
    [ "$(grep -c '^gh:api ' "$ACTIONS_LOG")" -eq 1 ]
    cmp "$TEST_TEMP_DIR/network.original" "$DEV_PROJECT/.github/workflows/network.yml"
  done

  # gh reports a 404 with or without a message and may add a scope hint.
  printf '1\n' > "$release.status"
  for answer in 'gh: HTTP 404' \
    $'gh: Not Found (HTTP 404)\ngh: This API operation needs the "repo" scope.'; do
    cp "$TEST_TEMP_DIR/network.original" "$DEV_PROJECT/.github/workflows/network.yml"
    printf '%s\n' "$answer" > "$release.stderr"
    : > "$ACTIONS_LOG"
    run_actions 'dev-update-actions --yes > "$HOME/network.stdout"'
    [ "$status" -eq 0 ]
    [ "$(grep -c '^gh:api ' "$ACTIONS_LOG")" -eq 2 ]
    grep -Fq "actions/checkout@$(sha 430) # v4.3.0" \
      "$DEV_PROJECT/.github/workflows/network.yml"
    [ ! -s "$HOME/network.stdout" ]
  done
}

@test "dev actions: block anchors preserve genuine job step and composite references" {
  export DEV_ACTIONS_COOLDOWN_DAYS=0 DEV_ACTIONS_TIMEOUT=3
  export ANCHOR_CONTEXT="$TEST_TEMP_DIR/anchor-context" ANCHOR_BASH="$BASH"
  export ANCHOR_GIT_LEAF="$TEST_TEMP_DIR/anchor-git-fixture"
  mkdir -m 700 "$ANCHOR_CONTEXT" || return 1
  mkdir -p "$DEV_PROJECT/.github/actions/setup" || return 1
  mv "$TEST_MOCK_BIN/git" "$ANCHOR_GIT_LEAF" || return 1
  {
    printf '#!%s\n' "$BASH"
    cat <<'BASH'
[[ $# == 15 && "$1" == --no-pager && "$2" == -c \
  && "$3" == credential.helper= && "$4" == -c && "$5" == core.askPass= \
  && "$6" == -c && "$7" == http.extraHeader= && "$8" == -c \
  && "$9" == protocol.allow=never && "${10}" == -c \
  && "${11}" == protocol.https.allow=always && "${12}" == ls-remote \
  && "${13}" == --tags && "${14}" == -- ]] || exit 97
case "${15}" in
  https://github.com/actions/checkout) key=checkout ;;
  https://github.com/owner2/tool) key=tool ;;
  https://github.com/org/shared) key=shared ;;
  *) exit 97 ;;
esac
dir="$ANCHOR_CONTEXT/$key"
mkdir -m 700 "$dir" || exit 98
printf '%s\0' "$0" "$@" > "$dir/argv.nul" || exit 98
printf '%s\0' "$ANCHOR_BASH" "$ANCHOR_GIT_LEAF" "$@" > "$dir/child.argv.nul" || exit 98
input=""
if IFS= read -r -n 1 input || [[ -n "$input" ]]; then exit 97; fi
printf 'EOF\n' > "$dir/stdin" || exit 98
"$ANCHOR_BASH" "$ANCHOR_GIT_LEAF" "$@" > "$dir/stdout" 2> "$dir/stderr"
observed=$?
printf '%s\n' "$observed" > "$dir/producer.status" || exit 98
cat "$dir/stdout" || exit 98
cat "$dir/stderr" >&2 || exit 98
exit "$observed"
BASH
  } > "$TEST_MOCK_BIN/git" || return 1
  chmod -- 700 "$TEST_MOCK_BIN/git" || return 1

  cat > "$DEV_PROJECT/.github/workflows/anchored.yml" <<EOF
name: anchored workflow
on: push
jobs: &workflow_jobs
  shared: &reusable_job
    uses: org/shared/.github/workflows/build.yml@main
  build: &build_job
    runs-on: ubuntu-latest
    steps: &shared_steps
      - uses: 'actions/checkout@$(sha 410)' # v4.1.0 (anchor)
EOF
  cat > "$DEV_PROJECT/.github/actions/setup/action.yml" <<'YAML'
name: anchored composite
description: finite anchored container fixture
runs: &action_runs
  using: composite
  steps: &composite_steps
    - uses: "owner2/tool@1.2.0" # 1.2.0
YAML
  cat > "$ANCHOR_CONTEXT/workflow.expected" <<EOF
name: anchored workflow
on: push
jobs: &workflow_jobs
  shared: &reusable_job
    uses: org/shared/.github/workflows/build.yml@$(sha 2100) # v2.1.0
  build: &build_job
    runs-on: ubuntu-latest
    steps: &shared_steps
      - uses: 'actions/checkout@$(sha 430)' # v4.3.0 (anchor)
EOF
  cat > "$ANCHOR_CONTEXT/composite.expected" <<EOF
name: anchored composite
description: finite anchored container fixture
runs: &action_runs
  using: composite
  steps: &composite_steps
    - uses: "owner2/tool@$(sha 1300)" # 1.3.0
EOF
  run_actions '
    _anchor_public_capture() {
      dev-update-actions --yes > "$ANCHOR_CONTEXT/primary.stdout" 2> "$ANCHOR_CONTEXT/primary.stderr"
      local -i observed=$?
      print -r -- "$observed" > "$ANCHOR_CONTEXT/primary.status" || return 98
      return 0
    }
    _anchor_public_capture > "$ANCHOR_CONTEXT/wrapper.stdout" 2> "$ANCHOR_CONTEXT/wrapper.stderr"
    local -i observed=$?
    print -r -- "$observed" > "$ANCHOR_CONTEXT/wrapper.status" || return 98
    return $observed
  '
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  printf '0\n' > "$ANCHOR_CONTEXT/status.expected"
  printf 'EOF\n' > "$ANCHOR_CONTEXT/stdin.expected"
  cmp "$ANCHOR_CONTEXT/status.expected" "$ANCHOR_CONTEXT/primary.status"
  cmp "$ANCHOR_CONTEXT/status.expected" "$ANCHOR_CONTEXT/wrapper.status"
  [[ -f "$ANCHOR_CONTEXT/primary.stdout" && ! -L "$ANCHOR_CONTEXT/primary.stdout" \
    && ! -s "$ANCHOR_CONTEXT/primary.stdout" ]]
  [[ -f "$ANCHOR_CONTEXT/primary.stderr" && ! -L "$ANCHOR_CONTEXT/primary.stderr" \
    && -s "$ANCHOR_CONTEXT/primary.stderr" ]]
  [[ -f "$ANCHOR_CONTEXT/wrapper.stdout" && ! -s "$ANCHOR_CONTEXT/wrapper.stdout" \
    && -f "$ANCHOR_CONTEXT/wrapper.stderr" && ! -s "$ANCHOR_CONTEXT/wrapper.stderr" ]]
  cmp "$ANCHOR_CONTEXT/workflow.expected" "$DEV_PROJECT/.github/workflows/anchored.yml"
  cmp "$ANCHOR_CONTEXT/composite.expected" "$DEV_PROJECT/.github/actions/setup/action.yml"
  awk '$1 ~ /^[0-9]+$/ {
    if (NF != 6) exit 97
    print $1 "\t" $2 "\t" $3 "\t" $4 "\t" $5 "\t" $6
    rows++
  } END { if (rows != 3) exit 98 }' "$ANCHOR_CONTEXT/primary.stderr" \
    > "$ANCHOR_CONTEXT/plan.actual" || return 1
  printf '%s\n' \
    $'1\torg/shared/.github/workflows/build.yml\tmain\tv2.1.0\tpin\tworkflows/anchored.yml' \
    $'2\tactions/checkout\tv4.1.0\tv4.3.0\tminor\tworkflows/anchored.yml' \
    $'3\towner2/tool\t1.2.0\t1.3.0\tpin\tactions/setup/action.yml' \
    > "$ANCHOR_CONTEXT/plan.expected"
  cmp "$ANCHOR_CONTEXT/plan.expected" "$ANCHOR_CONTEXT/plan.actual"
  grep -Fq 'GitHub Actions update completed: 3 action references updated.' \
    "$ANCHOR_CONTEXT/primary.stderr"
  local key repository tags_file
  for key in checkout tool shared; do
    case "$key" in
      checkout) repository=actions/checkout; tags_file=actions__checkout ;;
      tool) repository=owner2/tool; tags_file=owner2__tool ;;
      shared) repository=org/shared; tags_file=org__shared ;;
    esac
    printf '%s\0' "$TEST_MOCK_BIN/git" --no-pager \
      -c credential.helper= -c core.askPass= -c http.extraHeader= \
      -c protocol.allow=never -c protocol.https.allow=always \
      ls-remote --tags -- "https://github.com/$repository" \
      > "$ANCHOR_CONTEXT/$key/argv.expected"
    printf '%s\0' "$ANCHOR_BASH" "$ANCHOR_GIT_LEAF" --no-pager \
      -c credential.helper= -c core.askPass= -c http.extraHeader= \
      -c protocol.allow=never -c protocol.https.allow=always \
      ls-remote --tags -- "https://github.com/$repository" \
      > "$ANCHOR_CONTEXT/$key/child.argv.expected"
    cmp "$ANCHOR_CONTEXT/$key/argv.expected" "$ANCHOR_CONTEXT/$key/argv.nul"
    cmp "$ANCHOR_CONTEXT/$key/child.argv.expected" "$ANCHOR_CONTEXT/$key/child.argv.nul"
    cmp "$ANCHOR_CONTEXT/status.expected" "$ANCHOR_CONTEXT/$key/producer.status"
    cmp "$ANCHOR_CONTEXT/stdin.expected" "$ANCHOR_CONTEXT/$key/stdin"
    cmp "$ACTIONS_TAGS/$tags_file" "$ANCHOR_CONTEXT/$key/stdout"
    [[ -f "$ANCHOR_CONTEXT/$key/stderr" && ! -L "$ANCHOR_CONTEXT/$key/stderr" \
      && ! -s "$ANCHOR_CONTEXT/$key/stderr" ]]
  done
}

@test "dev actions: unsupported mapping values keep nested uses as data" {
  export DEV_ACTIONS_COOLDOWN_DAYS=0 DEV_ACTIONS_TIMEOUT=3
  export OPAQUE_CONTEXT="$TEST_TEMP_DIR/opaque-context" OPAQUE_BASH="$BASH"
  export OPAQUE_GIT_LEAF="$TEST_TEMP_DIR/opaque-git-fixture"
  mkdir -m 700 "$OPAQUE_CONTEXT" || return 1
  mv "$TEST_MOCK_BIN/git" "$OPAQUE_GIT_LEAF" || return 1
  {
    printf '#!%s\n' "$BASH"
    cat <<'BASH'
[[ $# == 15 && "$1" == --no-pager && "$2" == -c \
  && "$3" == credential.helper= && "$4" == -c && "$5" == core.askPass= \
  && "$6" == -c && "$7" == http.extraHeader= && "$8" == -c \
  && "$9" == protocol.allow=never && "${10}" == -c \
  && "${11}" == protocol.https.allow=always && "${12}" == ls-remote \
  && "${13}" == --tags && "${14}" == -- ]] || exit 97
case "${15}" in
  https://github.com/actions/checkout) key=checkout ;;
  https://github.com/owner2/tool) key=tool ;;
  *) exit 97 ;;
esac
dir="$OPAQUE_CONTEXT/$key"
mkdir -m 700 "$dir" || exit 98
printf '%s\0' "$0" "$@" > "$dir/argv.nul" || exit 98
printf '%s\0' "$OPAQUE_BASH" "$OPAQUE_GIT_LEAF" "$@" > "$dir/child.argv.nul" || exit 98
input=""
if IFS= read -r -n 1 input || [[ -n "$input" ]]; then exit 97; fi
printf 'EOF\n' > "$dir/stdin" || exit 98
"$OPAQUE_BASH" "$OPAQUE_GIT_LEAF" "$@" > "$dir/stdout" 2> "$dir/stderr"
observed=$?
printf '%s\n' "$observed" > "$dir/producer.status" || exit 98
cat "$dir/stdout" || exit 98
cat "$dir/stderr" >&2 || exit 98
exit "$observed"
BASH
  } > "$TEST_MOCK_BIN/git" || return 1
  chmod -- 700 "$TEST_MOCK_BIN/git" || return 1

  cat > "$DEV_PROJECT/.github/workflows/opaque.yml" <<EOF
name: opaque mapping data
on: push
jobs:
  build:
    runs-on: ubuntu-latest
    steps:
      - &script | # payload: literal text
        uses: owner2/tool@1.2.0
      - name: Genuine step after nested input data
        with: !!map
          uses: owner2/tool@1.2.0
        env: !!map
          uses: owner2/tool@1.2.0
        uses: 'actions/checkout@$(sha 410)' # v4.1.0
      - name: Literal script
        run: |
          uses: owner2/tool@1.2.0
EOF
  cat > "$OPAQUE_CONTEXT/workflow.expected" <<EOF
name: opaque mapping data
on: push
jobs:
  build:
    runs-on: ubuntu-latest
    steps:
      - &script | # payload: literal text
        uses: owner2/tool@1.2.0
      - name: Genuine step after nested input data
        with: !!map
          uses: owner2/tool@1.2.0
        env: !!map
          uses: owner2/tool@1.2.0
        uses: 'actions/checkout@$(sha 430)' # v4.3.0
      - name: Literal script
        run: |
          uses: owner2/tool@1.2.0
EOF
  run_actions '
    _opaque_public_capture() {
      dev-update-actions --yes > "$OPAQUE_CONTEXT/primary.stdout" 2> "$OPAQUE_CONTEXT/primary.stderr"
      local -i observed=$?
      print -r -- "$observed" > "$OPAQUE_CONTEXT/primary.status" || return 98
      return 0
    }
    _opaque_public_capture > "$OPAQUE_CONTEXT/wrapper.stdout" 2> "$OPAQUE_CONTEXT/wrapper.stderr"
    local -i observed=$?
    print -r -- "$observed" > "$OPAQUE_CONTEXT/wrapper.status" || return 98
    return $observed
  '
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  printf '0\n' > "$OPAQUE_CONTEXT/status.expected"
  printf 'EOF\n' > "$OPAQUE_CONTEXT/stdin.expected"
  cmp "$OPAQUE_CONTEXT/status.expected" "$OPAQUE_CONTEXT/primary.status"
  cmp "$OPAQUE_CONTEXT/status.expected" "$OPAQUE_CONTEXT/wrapper.status"
  [[ -f "$OPAQUE_CONTEXT/primary.stdout" && ! -L "$OPAQUE_CONTEXT/primary.stdout" \
    && ! -s "$OPAQUE_CONTEXT/primary.stdout" ]]
  [[ -f "$OPAQUE_CONTEXT/primary.stderr" && ! -L "$OPAQUE_CONTEXT/primary.stderr" \
    && -s "$OPAQUE_CONTEXT/primary.stderr" ]]
  [[ -f "$OPAQUE_CONTEXT/wrapper.stdout" && ! -s "$OPAQUE_CONTEXT/wrapper.stdout" \
    && -f "$OPAQUE_CONTEXT/wrapper.stderr" && ! -s "$OPAQUE_CONTEXT/wrapper.stderr" ]]
  cmp "$OPAQUE_CONTEXT/workflow.expected" "$DEV_PROJECT/.github/workflows/opaque.yml"
  awk '$1 ~ /^[0-9]+$/ {
    if (NF != 6) exit 97
    print $1 "\t" $2 "\t" $3 "\t" $4 "\t" $5 "\t" $6
    rows++
  } END { if (rows != 1) exit 98 }' "$OPAQUE_CONTEXT/primary.stderr" \
    > "$OPAQUE_CONTEXT/plan.actual" || return 1
  printf '%s\n' $'1\tactions/checkout\tv4.1.0\tv4.3.0\tminor\tworkflows/opaque.yml' \
    > "$OPAQUE_CONTEXT/plan.expected"
  cmp "$OPAQUE_CONTEXT/plan.expected" "$OPAQUE_CONTEXT/plan.actual"
  grep -Fq 'GitHub Actions update completed: 1 action reference updated.' \
    "$OPAQUE_CONTEXT/primary.stderr"
  [[ ! -e "$OPAQUE_CONTEXT/tool" && ! -L "$OPAQUE_CONTEXT/tool" ]]
  printf '%s\0' "$TEST_MOCK_BIN/git" --no-pager \
    -c credential.helper= -c core.askPass= -c http.extraHeader= \
    -c protocol.allow=never -c protocol.https.allow=always \
    ls-remote --tags -- https://github.com/actions/checkout \
    > "$OPAQUE_CONTEXT/checkout/argv.expected"
  printf '%s\0' "$OPAQUE_BASH" "$OPAQUE_GIT_LEAF" --no-pager \
    -c credential.helper= -c core.askPass= -c http.extraHeader= \
    -c protocol.allow=never -c protocol.https.allow=always \
    ls-remote --tags -- https://github.com/actions/checkout \
    > "$OPAQUE_CONTEXT/checkout/child.argv.expected"
  cmp "$OPAQUE_CONTEXT/checkout/argv.expected" "$OPAQUE_CONTEXT/checkout/argv.nul"
  cmp "$OPAQUE_CONTEXT/checkout/child.argv.expected" "$OPAQUE_CONTEXT/checkout/child.argv.nul"
  cmp "$OPAQUE_CONTEXT/status.expected" "$OPAQUE_CONTEXT/checkout/producer.status"
  cmp "$OPAQUE_CONTEXT/stdin.expected" "$OPAQUE_CONTEXT/checkout/stdin"
  cmp "$ACTIONS_TAGS/actions__checkout" "$OPAQUE_CONTEXT/checkout/stdout"
  [[ -f "$OPAQUE_CONTEXT/checkout/stderr" && ! -L "$OPAQUE_CONTEXT/checkout/stderr" \
    && ! -s "$OPAQUE_CONTEXT/checkout/stderr" ]]
}

@test "dev actions: a Turkish locale plans references to owners spelled with i or I" {
  use_zsh_locale tr_TR
  write_ci_workflow
  printf '%s\trefs/tags/v1.0.0\n%s\trefs/tags/v1.1.0\n' "$(sha 100)" \
    "$(sha 110)" > "$ACTIONS_TAGS/IBM__tool"
  cat > "$DEV_PROJECT/.github/workflows/ibm.yml" <<EOF
jobs:
  a:
    steps:
      - uses: IBM/tool@v1.0.0
      - uses: ibm/tool@v1.0.0
EOF
  run_actions "$TEST_ZSH_LOCALE"'
    dev-update-actions --dry-run'
  [ "$status" -eq 0 ] || { printf '%s\n' "$output" >&2; false; }
  printf '%s\n' "$output" | grep -Eq 'actions/checkout +v4[.]1[.]0 +v4[.]3[.]0 '
  printf '%s\n' "$output" | grep -Eq 'IBM/tool +v1[.]0[.]0 +v1[.]1[.]0 '
  [[ "$output" != *"invalid"* ]]
  # One repository, however its owner is spelled.
  [ "$(grep -ic '^ls-remote:.*github.com/ibm/tool' "$ACTIONS_LOG")" -eq 1 ]
}

@test "dev actions: a Latin-1 locale scans a workflow with characters it cannot encode" {
  use_zsh_locale en_US ISO-8859-1
  mkdir -p "$TEST_TEMP_DIR/flows"
  printf 'jobs:\n  a:\n    steps:\n      - uses: actions/checkout@v4 \xe2\x80\x94 pinned\n' \
    > "$TEST_TEMP_DIR/flows/ci.yml"
  run run_zsh "$TEST_ZSH_LOCALE"'
    source "$ZSH_CUSTOM/functions/dev-menu.zsh"
    _dev_actions_python scan "$TEST_TEMP_DIR/flows/ci.yml"
  '
  [ "$status" -eq 0 ] || { printf '%s\n' "$output" >&2; false; }
  [[ "$output" == *$'\tinvalid\t'* ]]
}

@test "dev actions: references stay ASCII where ranges follow collation" {
  use_zsh_locale en_US
  export UMLAUT=$'\xc3\xa4' WIDE_A=$'\xef\xbd\x81'
  run run_zsh "$TEST_ZSH_LOCALE"'
    source "$ZSH_CUSTOM/functions/dev-menu.zsh" || exit 90
    _dev_actions_valid_sha "${WIDE_A}000000000000000000000000000000000000000" \
      && print -r -- "sha accepted"
    _dev_actions_valid_ref "v1.0.0-$UMLAUT" && print -r -- "ref accepted"
    _dev_actions_valid_path "sub/$UMLAUT" && print -r -- "path accepted"
    _dev_actions_valid_repository "own$UMLAUT" repo \
      && print -r -- "owner accepted"
    _dev_actions_valid_repository actions checkout \
      || print -r -- "plain repository rejected"
    return 0
  '
  [ "$status" -eq 0 ]
  [ -z "$output" ] || { printf '%s\n' "$output" >&2; false; }
}
