#!/usr/bin/env bats
# shellcheck disable=SC2016
#
# Git-owned System updaters (update-fzf, update-omz, update-zsh-plugins): the
# URL a pull really fetches from, the Git executable that reads and pulls, an
# interrupted pull, and a HOME reached through a system alias. Every
# repository is a real one below the sandbox and every remote that is fetched
# is a local file:// URL.

setup() {
  load test_helper
  # The host Git, resolved before a test places its own git on PATH.
  UPDATE_REAL_GIT=$(type -P git) || return 1
  export UPDATE_REAL_GIT
  export UPDATE_APPROVED="$TEST_TEMP_DIR/approved"
  export UPDATE_MIRROR="$TEST_TEMP_DIR/mirror"
  export UPDATE_GIT_LOG="$TEST_TEMP_DIR/git.calls"
  export ZSH="$HOME/.oh-my-zsh"
}

teardown() { cleanup_sandbox; }

update_git() {
  "$UPDATE_REAL_GIT" -c user.name='ZDX Test' \
    -c user.email='zdx-test@example.invalid' "$@"
}

# A repository with one commit.
update_git_upstream() {
  mkdir -p "$1"
  update_git -C "$1" init --quiet
  update_git -C "$1" commit --allow-empty --quiet -m 'test: initial history'
}

# The approved upstream, a mirror holding one commit that upstream never had,
# and a checkout of the approved file:// URL.
update_git_checkout() {
  local checkout="$1"
  if [[ ! -d "$UPDATE_APPROVED/.git" ]]; then
    update_git_upstream "$UPDATE_APPROVED"
    update_git clone --quiet "file://$UPDATE_APPROVED" "$UPDATE_MIRROR"
    update_git -C "$UPDATE_MIRROR" commit --allow-empty --quiet \
      -m 'test: mirror-only commit'
  fi
  mkdir -p "${checkout%/*}"
  update_git clone --quiet "file://$UPDATE_APPROVED" "$checkout"
  UPDATE_APPROVED_HEAD=$(update_git -C "$UPDATE_APPROVED" rev-parse HEAD)
  UPDATE_MIRROR_HEAD=$(update_git -C "$UPDATE_MIRROR" rev-parse HEAD)
}

# Git's user-level rewrite of the approved URL to the mirror.
update_git_rewrite_rule() {
  update_git config --global \
    "url.file://$UPDATE_MIRROR.insteadOf" "file://$UPDATE_APPROVED"
}

# An fzf executable inside a checkout, as the Git installation leaves it.
update_git_fzf_executable() {
  mkdir -p "$1/bin"
  printf '#!%s\nprintf "0.99.0 (fixture)\\n"\n' "$BASH" > "$1/bin/fzf"
  chmod -- 700 "$1/bin/fzf"
}

# A git that records its arguments in <log> and then runs the host Git.
update_git_recorder() {
  local target="$1" log="$2"
  mkdir -p "${target%/*}"
  printf '#!%s\nprintf "%%s\\n" "$*" >> "%s"\nexec "$UPDATE_REAL_GIT" "$@"\n' \
    "$BASH" "$log" > "$target"
  chmod -- 755 "$target"
}

# A git on PATH that runs the host Git, except for the pull of the repository
# named UPDATE_INTERRUPT_NAME, which ends with the status an interruption
# leaves. update_git_interrupt_at selects one call of another command instead.
# UPDATE_GIT_LOG records the repository of every pull, and UPDATE_GIT_CALLS
# every command after its repository. UPDATE_CALLER_INPUT makes each command
# read one line of its stdin.
update_git_interruptible() {
  export UPDATE_GIT_CALLS="$TEST_TEMP_DIR/git.commands"
  printf '#!%s\n' "$BASH" > "$TEST_MOCK_BIN/git"
  cat >> "$TEST_MOCK_BIN/git" <<'MOCK'
[[ "$1" == -C ]] || exit 97
[[ -z "${UPDATE_CALLER_INPUT:-}" ]] || IFS= read -r _
command="${2##*/} ${*:3}"
point="$UPDATE_INTERRUPT_NAME ${UPDATE_INTERRUPT_AT:-pull}"
printf '%s\n' "$command" >> "$UPDATE_GIT_CALLS"
[[ "$3" != pull ]] || printf '%s\n' "${2##*/}" >> "$UPDATE_GIT_LOG"
if [[ "$command" == "$point"* ]]; then
  number=$(grep -cF -- "$point" "$UPDATE_GIT_CALLS")
  [[ "$number" != "${UPDATE_INTERRUPT_CALL:-$number}" ]] || exit "$UPDATE_INTERRUPT_STATUS"
fi
exec "$UPDATE_REAL_GIT" "$@"
MOCK
  chmod -- 755 "$TEST_MOCK_BIN/git"
}

# Usage: update_git_interrupt_at <status> <call number> <command prefix>
update_git_interrupt_at() {
  export UPDATE_INTERRUPT_STATUS="$1" UPDATE_INTERRUPT_CALL="$2"
  export UPDATE_INTERRUPT_AT="$3"
  : > "$UPDATE_GIT_CALLS"
  : > "$UPDATE_GIT_LOG"
}

# The run kept the interruption status and started no Git command after it.
assert_git_interruption() {
  [ "$status" -eq "$UPDATE_INTERRUPT_STATUS" ]
  [[ "$(tail -n 1 "$UPDATE_GIT_CALLS")" == \
    "$UPDATE_INTERRUPT_NAME $UPDATE_INTERRUPT_AT"* ]]
}

# The System suite's model of Apple's Command Line Tools placeholder: a git in
# the stub directory that records every start, and an xcode-select that names
# a developer directory only when MOCK_DEVELOPER_DIR does.
update_git_placeholder() {
  export CLT_DIR="$TEST_TEMP_DIR/clt"
  update_git_recorder "$CLT_DIR/git" "$UPDATE_GIT_LOG"
  printf '#!%s\n' "$BASH" > "$TEST_MOCK_BIN/xcode-select"
  cat >> "$TEST_MOCK_BIN/xcode-select" <<'MOCK'
[[ "$*" == -p ]] || exit 97
if [[ -n "${MOCK_DEVELOPER_DIR:-}" ]]; then
  printf '%s\n' "$MOCK_DEVELOPER_DIR"
  exit 0
fi
printf '%s\n' 'xcode-select: error: unable to get active developer directory' >&2
exit 2
MOCK
  # No package manager owns the fzf fixture.
  printf '#!%s\n[[ "$*" == "list --formula" ]] || exit 97\n' "$BASH" \
    > "$TEST_MOCK_BIN/brew"
  printf '#!%s\nexit 1\n' "$BASH" > "$TEST_MOCK_BIN/dpkg-query"
  chmod -- 755 "$TEST_MOCK_BIN/xcode-select" "$TEST_MOCK_BIN/brew" \
    "$TEST_MOCK_BIN/dpkg-query"
}

# Runs System code from the sandbox root. $2 is the modelled kernel.
run_update_zsh() {
  local os_backend="${2:-linux}"
  run_zsh '
    builtin cd -q -- "$TEST_TEMP_DIR" || return 95
    source "$ZSH_CUSTOM/functions/sys-menu.zsh" || return 98
    _SYS_CAPABILITIES=(os '"$os_backend"' environment native architecture x86_64 privilege direct)
    _SYS_CAPABILITIES_READY=1
    _sys_capabilities_refresh() { return 0; }
  '"$1"
}

# stdout: the value of one key-value line in $output.
plan_value() {
  local key="$1" line
  while IFS= read -r line; do
    [[ "$line" == "  $key:"* ]] || continue
    line="${line#"  $key:"}"
    printf '%s\n' "${line#"${line%%[![:space:]]*}"}"
    return 0
  done <<< "$output"
  return 1
}

# stdout: the table row of one repository in $output.
plan_row() {
  local name="$1" line
  while IFS= read -r line; do
    [[ "$line" == "  $name "* ]] || continue
    printf '%s\n' "$line"
    return 0
  done <<< "$output"
  return 1
}

# Zsh code that adds the rewrite rule when the revalidation numbered
# UPDATE_REWRITE_AT starts: 0 follows the authorization, 1 precedes the pull.
UPDATE_REWRITE_DURING_REVALIDATION='
  functions[_update_test_revalidate]="${functions[_sys_update_git_revalidate]}"
  typeset -gi _UPDATE_TEST_REVALIDATIONS=0
  _sys_update_git_revalidate() {
    if (( _UPDATE_TEST_REVALIDATIONS++ == UPDATE_REWRITE_AT )); then
      "$UPDATE_REAL_GIT" config --global \
        "url.file://$UPDATE_MIRROR.insteadOf" "file://$UPDATE_APPROVED" \
        || return 91
    fi
    _update_test_revalidate "$@"
  }
'

@test "sys update git: a fetch URL that differs from the origin is shown beside it" {
  update_git_checkout "$ZSH"

  run run_update_zsh 'update-omz --dry-run'
  [ "$status" -eq 0 ]
  [ "$(plan_value Origin)" = "file://$UPDATE_APPROVED" ]
  [[ "$output" != *"Fetch URL:"* ]]

  # A user-level rewrite of the origin.
  update_git_rewrite_rule
  run run_update_zsh 'update-omz --dry-run > "$HOME/plan.stdout"'
  [ "$status" -eq 0 ]
  [ "$(plan_value Origin)" = "file://$UPDATE_APPROVED" ]
  [ "$(plan_value 'Fetch URL')" = "file://$UPDATE_MIRROR" ]
  [ ! -s "$HOME/plan.stdout" ]

  # A user-level URL for the same remote precedes the repository's own.
  rm -f "$HOME/.gitconfig"
  update_git config --global remote.origin.url "file://$UPDATE_MIRROR"
  run run_update_zsh 'update-omz --dry-run'
  [ "$status" -eq 0 ]
  [ "$(plan_value Origin)" = "file://$UPDATE_APPROVED" ]
  [ "$(plan_value 'Fetch URL')" = "file://$UPDATE_MIRROR" ]
  [ "$(update_git -C "$ZSH" rev-parse HEAD)" = "$UPDATE_APPROVED_HEAD" ]
}

@test "sys update git: a rewritten fetch URL withholds its credentials" {
  update_git_upstream "$ZSH"
  update_git -C "$ZSH" remote add origin 'https://example.invalid/team/repo.git'
  update_git config --global \
    'url.https://mirror-user:FETCH_SECRET_CANARY@mirror.invalid/.insteadOf' \
    'https://example.invalid/'

  run run_update_zsh \
    'update-omz --dry-run > "$HOME/plan.stdout" 2> "$HOME/plan.stderr"'
  [ "$status" -eq 0 ]
  [ ! -s "$HOME/plan.stdout" ]
  run grep -F -- FETCH_SECRET_CANARY "$HOME/plan.stdout" "$HOME/plan.stderr"
  [ "$status" -eq 1 ]
  grep -Eq '^  Fetch URL: +https://\*\*\*@mirror\.invalid/team/repo\.git$' \
    "$HOME/plan.stderr"
}

@test "sys update git: the pull fetches from the URL that the plan displayed" {
  update_git_checkout "$ZSH"
  update_git_rewrite_rule

  run run_update_zsh 'update-omz --yes'
  [ "$status" -eq 0 ]
  # Git honours the user-level rewrite: the mirror-only commit arrived.
  [ "$(update_git -C "$ZSH" rev-parse HEAD)" = "$UPDATE_MIRROR_HEAD" ]
  [[ "$output" == *"Oh My Zsh updated: ${UPDATE_APPROVED_HEAD:0:7} → ${UPDATE_MIRROR_HEAD:0:7}"* ]]
  [ "$(plan_value Origin)" = "file://$UPDATE_APPROVED" ]
  [ "$(plan_value 'Fetch URL')" = "file://$UPDATE_MIRROR" ]
}

@test "sys update git: a fetch rewrite added after authorization stops the pull" {
  update_git_checkout "$ZSH"
  local revalidation
  for revalidation in 0 1; do
    rm -f "$HOME/.gitconfig"
    export UPDATE_REWRITE_AT="$revalidation"
    run run_update_zsh "$UPDATE_REWRITE_DURING_REVALIDATION"'update-omz --yes'
    [ "$status" -eq 1 ]
    [[ "$output" == *"Git checkout changed after authorization"* ]]
    [ "$(update_git -C "$ZSH" rev-parse HEAD)" = "$UPDATE_APPROVED_HEAD" ]
    # Nothing was fetched from the mirror.
    run update_git -C "$ZSH" cat-file -e "$UPDATE_MIRROR_HEAD^{commit}"
    [ "$status" -ne 0 ]
  done
}

@test "sys update git: a fetch rewrite that appears during the pull fails the update" {
  update_git_checkout "$ZSH"

  run run_update_zsh '
    _sys_update_git_logged() {
      "$UPDATE_REAL_GIT" config --global \
        "url.file://$UPDATE_MIRROR.insteadOf" "file://$UPDATE_APPROVED" \
        || return 91
      return 0
    }
    update-omz --yes
  '
  [ "$status" -eq 1 ]
  [[ "$output" == *"Git checkout identity or origin changed during update"* ]]
  [[ "$output" != *"already up to date"* ]]
}

@test "sys update git: the plugin plan marks only the repositories that Git rewrites" {
  export UPDATE_CUSTOM="$ZSH/custom"
  update_git_checkout "$UPDATE_CUSTOM/plugins/rewritten"
  update_git_upstream "$UPDATE_CUSTOM/plugins/plain"
  update_git -C "$UPDATE_CUSTOM/plugins/plain" remote add origin \
    'https://example.invalid/plain.git'
  update_git_rewrite_rule

  run run_update_zsh \
    'export ZSH_CUSTOM="$UPDATE_CUSTOM"; update-zsh-plugins --dry-run'
  [ "$status" -eq 0 ]
  [[ "$(plan_row rewritten)" == \
    *" file://$UPDATE_APPROVED (fetch URL: file://$UPDATE_MIRROR)" ]]
  [[ "$(plan_row plain)" == *" https://example.invalid/plain.git" ]]
}

@test "sys update git: a plugin whose fetch URL changes after authorization is skipped" {
  export UPDATE_CUSTOM="$ZSH/custom" UPDATE_REWRITE_AT=0
  update_git_checkout "$UPDATE_CUSTOM/plugins/first"
  update_git_upstream "$TEST_TEMP_DIR/other"
  update_git clone --quiet "file://$TEST_TEMP_DIR/other" \
    "$UPDATE_CUSTOM/plugins/second"

  run run_update_zsh "$UPDATE_REWRITE_DURING_REVALIDATION"'
    export ZSH_CUSTOM="$UPDATE_CUSTOM"
    update-zsh-plugins --yes
  '
  [ "$status" -eq 1 ]
  [[ "$output" == *"first changed after authorization and was skipped."* ]]
  [[ "$output" == *"Zsh plugins and themes: 1 current · 1 failed."* ]]
  [ "$(update_git -C "$UPDATE_CUSTOM/plugins/first" rev-parse HEAD)" = \
    "$UPDATE_APPROVED_HEAD" ]
}

@test "sys update git: a plugin step without managed repositories is skipped" {
  export UPDATE_CUSTOM="$ZSH/custom"
  local collection
  for collection in absent empty; do
    [ "$collection" = absent ] || mkdir -p "$UPDATE_CUSTOM/plugins"
    run run_update_zsh '
      export ZSH_CUSTOM="$UPDATE_CUSTOM"
      local -a reply=()
      _sys_step_exec update-zsh-plugins || return
      print -r -- "outcome:${reply[1]}|${reply[2]}"
    '
    [ "$status" -eq 0 ]
    [[ "$output" == *"outcome:skipped|no Git-owned plugins or themes"* ]]
  done
}

@test "sys update git: the fzf plan shows a rewritten fetch URL" {
  update_git_checkout "$HOME/.fzf"
  update_git_fzf_executable "$HOME/.fzf"
  update_git_rewrite_rule

  run run_update_zsh '
    path=("$HOME/.fzf/bin" $path)
    update-fzf --dry-run
  '
  [ "$status" -eq 0 ]
  [ "$(plan_value Origin)" = "file://$UPDATE_APPROVED" ]
  [ "$(plan_value 'Fetch URL')" = "file://$UPDATE_MIRROR" ]
}

@test "sys update git: an interrupted Oh My Zsh pull keeps its interruption status" {
  update_git_checkout "$ZSH"
  update_git_interruptible
  export UPDATE_INTERRUPT_NAME=.oh-my-zsh
  local interruption
  for interruption in 130 143; do
    export UPDATE_INTERRUPT_STATUS="$interruption"
    : > "$UPDATE_GIT_LOG"
    run run_update_zsh 'update-omz --yes'
    [ "$status" -eq "$interruption" ]
    [ "$(cat "$UPDATE_GIT_LOG")" = .oh-my-zsh ]
    [[ "$output" != *"Oh My Zsh updated"* && "$output" != *"up to date"* ]]
  done
}

@test "sys update git: an interrupted plugin pull stops the remaining repositories" {
  export UPDATE_CUSTOM="$ZSH/custom" UPDATE_INTERRUPT_NAME=beta
  local upstream="$TEST_TEMP_DIR/upstream" name before after interruption
  update_git_upstream "$upstream"
  for name in alpha beta gamma; do
    update_git clone --quiet "file://$upstream" "$UPDATE_CUSTOM/plugins/$name"
  done
  before=$(update_git -C "$upstream" rev-parse HEAD)
  update_git -C "$upstream" commit --allow-empty --quiet -m 'test: upstream change'
  after=$(update_git -C "$upstream" rev-parse HEAD)
  update_git_interruptible

  for interruption in 130 143; do
    export UPDATE_INTERRUPT_STATUS="$interruption"
    : > "$UPDATE_GIT_LOG"
    run run_update_zsh \
      'export ZSH_CUSTOM="$UPDATE_CUSTOM"; update-zsh-plugins --yes'
    [ "$status" -eq "$interruption" ]
    # The repository after the interrupted one was never pulled.
    [ "$(cat "$UPDATE_GIT_LOG")" = $'alpha\nbeta' ]
    [[ "$output" == *"Repository update interrupted (status $interruption): beta"* ]]
    [ "$(plan_value 'Not run')" = gamma ]
    [[ "$output" != *"Zsh plugins and themes:"* ]]
    if [ "$interruption" -eq 130 ]; then
      # The first run fast-forwarded alpha before the interruption.
      [ "$(plan_value 'Updated before interruption')" = alpha ]
    else
      [[ "$output" != *"Updated before interruption:"* ]]
    fi
    [ "$(update_git -C "$UPDATE_CUSTOM/plugins/alpha" rev-parse HEAD)" = "$after" ]
    [ "$(update_git -C "$UPDATE_CUSTOM/plugins/gamma" rev-parse HEAD)" = "$before" ]
  done
}

@test "sys update git: an interrupted read ends the Oh My Zsh update with its status" {
  update_git_checkout "$ZSH"
  update_git_interruptible
  export UPDATE_INTERRUPT_NAME=.oh-my-zsh
  # The pulls started by then, the call number and the read: those of one
  # identity, the checks after the authorization, before the pull and after it,
  # and the commit count.
  local -a points=(
    '0 1 rev-parse --show-toplevel' '0 1 config --local'
    '0 1 remote get-url' '0 1 rev-parse --verify'
    '0 2 rev-parse --show-toplevel' '0 3 rev-parse --show-toplevel'
    '1 4 rev-parse --show-toplevel' '1 1 rev-list --count'
  )
  local point pulls call command interruption
  for point in "${points[@]}"; do
    read -r pulls call command <<< "$point"
    for interruption in 130 143; do
      update_git -C "$UPDATE_APPROVED" commit --allow-empty --quiet \
        -m 'test: upstream change'
      update_git_interrupt_at "$interruption" "$call" "$command"
      run run_update_zsh 'update-omz --yes'
      assert_git_interruption
      [ "$(wc -l < "$UPDATE_GIT_LOG")" -eq "$pulls" ]
      [[ "$output" != *"Refusing an unsafe"* && "$output" != *"Oh My Zsh updated"* ]]
    done
  done
}

@test "sys update git: an interrupted plugin read leaves the remaining repositories alone" {
  export UPDATE_CUSTOM="$ZSH/custom" UPDATE_INTERRUPT_NAME=beta
  local upstream="$TEST_TEMP_DIR/upstream" name
  update_git_upstream "$upstream"
  for name in alpha beta gamma; do
    update_git clone --quiet "file://$upstream" "$UPDATE_CUSTOM/plugins/$name"
  done
  update_git_interruptible
  # The pulls started by then, the call number and the read: the inspection,
  # the checks after the authorization, before the pull and after it, and the
  # commit count.
  local -a points=(
    '0 1 rev-parse --show-toplevel' '0 2 rev-parse --show-toplevel'
    '1 3 rev-parse --show-toplevel' '2 4 rev-parse --show-toplevel'
    '2 1 rev-list --count'
  )
  local point pulls call command interruption
  for point in "${points[@]}"; do
    read -r pulls call command <<< "$point"
    for interruption in 130 143; do
      update_git -C "$upstream" commit --allow-empty --quiet \
        -m 'test: upstream change'
      update_git_interrupt_at "$interruption" "$call" "$command"
      run run_update_zsh \
        'export ZSH_CUSTOM="$UPDATE_CUSTOM"; update-zsh-plugins --yes'
      assert_git_interruption
      [ "$(wc -l < "$UPDATE_GIT_LOG")" -eq "$pulls" ]
      [[ "$output" != *"Excluded unsafe"* && "$output" != *"was skipped"* ]]
      [[ "$output" != *"Zsh plugins and themes:"* ]]
      if [ "$pulls" -gt 0 ]; then
        [[ "$output" == *"Repository update interrupted (status $interruption): beta"* ]]
        [ "$(plan_value 'Updated before interruption')" = alpha ]
        [ "$(plan_value 'Not run')" = gamma ]
      fi
    done
  done
}

@test "sys update git: a Command Line Tools placeholder Git is never started" {
  export UPDATE_CUSTOM="$ZSH/custom"
  update_git_checkout "$ZSH"
  update_git clone --quiet "file://$UPDATE_APPROVED" "$UPDATE_CUSTOM/plugins/sample"
  update_git clone --quiet "file://$UPDATE_APPROVED" "$HOME/.fzf"
  update_git_fzf_executable "$HOME/.fzf"
  update_git_placeholder
  local darwin_setup='
    export ZSH_CUSTOM="$UPDATE_CUSTOM"
    _sys_macos_clt_stub_dir() { REPLY="$CLT_DIR"; }
    PATH="$HOME/.fzf/bin:$CLT_DIR:$TEST_MOCK_BIN:/usr/bin:/bin"
  '

  local step
  for step in 'update-omz --dry-run' 'update-omz --yes' \
    'update-zsh-plugins --dry-run' 'update-zsh-plugins --yes' \
    'update-fzf --dry-run' 'update-fzf --yes'; do
    run run_update_zsh "$darwin_setup$step" darwin
    [ ! -e "$UPDATE_GIT_LOG" ]
    [ "$status" -eq 0 ]
    [[ "$output" == *"Git resolves to a Command Line Tools placeholder ($CLT_DIR/git); skipping."* ]]
  done

  # The aggregate omits the steps instead of planning a skip.
  run run_update_zsh "$darwin_setup"'
    local step
    for step in update-omz update-zsh-plugins update-fzf; do
      _sys_step_applies "$step" && print -r -- "$step applies"
    done
    return 0
  ' darwin
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  [ ! -e "$UPDATE_GIT_LOG" ]

  # With the developer tools installed, the same path is a usable Git.
  export MOCK_DEVELOPER_DIR="$TEST_TEMP_DIR"
  run run_update_zsh "$darwin_setup"'
    _sys_step_applies update-omz || return 90
    update-omz --dry-run
  ' darwin
  [ "$status" -eq 0 ]
  [ "$(plan_value Origin)" = "file://$UPDATE_APPROVED" ]
  [ -s "$UPDATE_GIT_LOG" ]
}

@test "sys update git: reads and the pull run the Git executable that the step resolved" {
  update_git_checkout "$ZSH"
  export UPDATE_LATE_DIR="$TEST_TEMP_DIR/late"
  export UPDATE_LATE_LOG="$TEST_TEMP_DIR/late-git.calls"
  update_git_recorder "$TEST_MOCK_BIN/git" "$UPDATE_GIT_LOG"
  update_git_recorder "$UPDATE_LATE_DIR/git" "$UPDATE_LATE_LOG"

  # Another git comes first on PATH once the plan is authorized.
  run run_update_zsh '
    functions[_update_test_revalidate]="${functions[_sys_update_git_revalidate]}"
    _sys_update_git_revalidate() {
      path=("$UPDATE_LATE_DIR" $path)
      _update_test_revalidate "$@"
    }
    update-omz --yes
  '
  [ "$status" -eq 0 ]
  [ ! -e "$UPDATE_LATE_LOG" ]
  grep -Fxq -- "-C $ZSH pull --ff-only origin" "$UPDATE_GIT_LOG"
  [[ "$output" == *"Oh My Zsh is already up to date"* ]]
}

@test "sys update git: a world-writable Git executable blocks the Git-owned step" {
  update_git_checkout "$ZSH"
  update_git_recorder "$TEST_MOCK_BIN/git" "$UPDATE_GIT_LOG"
  chmod -- 777 "$TEST_MOCK_BIN/git"

  run run_update_zsh '
    _sys_step_applies update-omz || return 90
    update-omz --dry-run
  '
  [ ! -e "$UPDATE_GIT_LOG" ]
  [ "$status" -eq 1 ]
  [[ "$output" == *"Refusing the world-writable Git executable: $TEST_MOCK_BIN/git"* ]]
}

@test "sys update git: a missing Git skips the Git-owned step" {
  update_git_checkout "$ZSH"

  run run_update_zsh '
    path=("$TEST_MOCK_BIN")
    _sys_step_applies update-omz && return 90
    update-omz --dry-run
  '
  [ "$status" -eq 0 ]
  [[ "$output" == *"Git not installed, skipping."* ]]
  [[ "$output" != *"Refusing an unsafe Oh My Zsh checkout"* ]]
}

# A HOME reached through an alias of its physical parent, as /home is on
# Fedora Atomic (/home -> var/home) and root's /var/root is on macOS. The
# alias is a link that the test user owns; UPDATE_ALIASED_HOME_SETUP installs
# a zstat wrapper that reports it as owned by the owner of /, like a system
# alias.
update_git_aliased_home() {
  export UPDATE_PHYSICAL_HOME="$TEST_TEMP_DIR/physical/user"
  export UPDATE_ALIAS="$TEST_TEMP_DIR/alias"
  export UPDATE_ALIAS_HOME="$UPDATE_ALIAS/user"
  mkdir -p "$UPDATE_PHYSICAL_HOME"
  ln -s "$TEST_TEMP_DIR/physical" "$UPDATE_ALIAS"
}

UPDATE_ALIASED_HOME_SETUP='
  export HOME="$UPDATE_ALIAS_HOME" ZSH="$UPDATE_ALIAS_HOME/.oh-my-zsh"
  zmodload -F zsh/stat b:zstat || return 91
  local -A update_root_state=()
  builtin zstat -LH update_root_state -- / || return 92
  typeset -g UPDATE_ALIAS_UID="${update_root_state[uid]}"
  zstat() {
    builtin zstat "$@" || return
    local array_name="" argument="" previous=""
    for argument in "$@"; do
      [[ "$previous" == -*H ]] && array_name="$argument"
      previous="$argument"
    done
    [[ -n "$array_name" && "${@[-1]}" == "$UPDATE_ALIAS" ]] || return 0
    local -A observed=("${(@kvP)array_name}")
    observed[uid]="$UPDATE_ALIAS_UID"
    set -A "$array_name" "${(@kv)observed}"
  }
'

@test "sys update git: a HOME behind a root-owned system alias is a valid trust root" {
  update_git_aliased_home
  update_git_checkout "$UPDATE_PHYSICAL_HOME/.oh-my-zsh"

  run run_update_zsh "$UPDATE_ALIASED_HOME_SETUP"'update-omz --yes'
  [ "$status" -eq 0 ]
  [[ "$output" == *"Oh My Zsh is already up to date"* ]]
  [[ "$output" != *"not an owned, symlink-free child of HOME"* ]]
}

# A Git-owned fzf below <home> at release 0.99.0, the matching release archive
# with its checksum file, and a curl that serves only those two assets.
update_git_fzf_release() {
  local home="$1"
  export UPDATE_FZF_RELEASE="$TEST_TEMP_DIR/release"
  mkdir -p "$home/.fzf/bin" "$home/.fzf/shell" "$UPDATE_FZF_RELEASE/payload"
  printf '#!/usr/bin/env bash\nversion=0.99.0\n' > "$home/.fzf/install"
  printf '#!%s\nprintf "0.98.0 (existing)\\n"\n' "$BASH" > "$home/.fzf/bin/fzf"
  printf '# completion fixture\n' > "$home/.fzf/shell/completion.zsh"
  printf '# key bindings fixture\n' > "$home/.fzf/shell/key-bindings.zsh"
  printf '#!%s\n[[ "$*" == --version ]] || exit 94\n%s\nprintf "0.99.0 (verified)\\n"\n' \
    "$BASH" '[[ -z "${UPDATE_CALLER_INPUT:-}" ]] || IFS= read -r _' \
    > "$UPDATE_FZF_RELEASE/payload/fzf"
  chmod -- 755 "$home/.fzf/install" "$home/.fzf/bin/fzf" \
    "$UPDATE_FZF_RELEASE/payload/fzf"
  update_git -C "$home/.fzf" init --quiet
  update_git -C "$home/.fzf" add install shell
  update_git -C "$home/.fzf" commit --quiet -m 'test: fzf release metadata'
  update_git -C "$home/.fzf" remote add origin https://github.com/junegunn/fzf.git
  tar -czf "$UPDATE_FZF_RELEASE/archive.tar.gz" -C "$UPDATE_FZF_RELEASE/payload" fzf
  printf '%s  fzf-0.99.0-linux_amd64.tar.gz\n' \
    "$(sha256_file "$UPDATE_FZF_RELEASE/archive.tar.gz")" \
    > "$UPDATE_FZF_RELEASE/checksums"
  printf '#!%s\n' "$BASH" > "$TEST_MOCK_BIN/curl"
  cat >> "$TEST_MOCK_BIN/curl" <<'MOCK'
case "${!#}" in
  https://github.com/junegunn/fzf/releases/download/v0.99.0/fzf_0.99.0_checksums.txt)
    cat "$UPDATE_FZF_RELEASE/checksums" ;;
  https://github.com/junegunn/fzf/releases/download/v0.99.0/fzf-0.99.0-linux_amd64.tar.gz)
    cat "$UPDATE_FZF_RELEASE/archive.tar.gz" ;;
  *) exit 97 ;;
esac
printf 'ZDX-FZF-STATUS:200\nZDX-FZF-LOCATION:\n' >&2
MOCK
  chmod -- 755 "$TEST_MOCK_BIN/curl"
}

@test "sys update git: fzf publishes its release below a HOME behind a system alias" {
  update_git_aliased_home
  update_git_fzf_release "$UPDATE_PHYSICAL_HOME"

  # The checkout already holds the release metadata: no pull is needed.
  run run_update_zsh "$UPDATE_ALIASED_HOME_SETUP"'
    path=("$HOME/.fzf/bin" $path)
    _sys_update_git_logged() { return 0; }
    update-fzf --yes
  '
  [ "$status" -eq 0 ]
  [[ "$output" == *"Installed verified fzf 0.99.0"* ]]
  grep -q 'key-bindings.zsh' "$UPDATE_PHYSICAL_HOME/.fzf.zsh"
  run "$UPDATE_PHYSICAL_HOME/.fzf/bin/fzf" --version
  [ "$status" -eq 0 ]
  [ "$output" = '0.99.0 (verified)' ]
}

@test "sys update git: an interrupted read never leads to an fzf installation" {
  update_git_fzf_release "$HOME"
  update_git_interruptible
  export UPDATE_INTERRUPT_NAME=.fzf
  local interruption call
  for interruption in 130 143; do
    # The aggregate learns of the interruption while it freezes its plan.
    update_git_interrupt_at "$interruption" 1 'rev-parse --show-toplevel'
    run run_update_zsh '
      path=("$HOME/.fzf/bin" $path)
      _sys_step_applies update-fzf
    '
    assert_git_interruption

    # Discovery, the plan, the checks after the authorization, before the pull
    # and after it, and the one before the publication.
    for call in 1 2 3 4 5 6; do
      update_git_interrupt_at "$interruption" "$call" 'rev-parse --show-toplevel'
      # The checkout already holds the release metadata: no pull is needed.
      run run_update_zsh '
        path=("$HOME/.fzf/bin" $path)
        _sys_update_git_logged() { print -r -- pull >> "$UPDATE_GIT_LOG"; }
        update-fzf --yes
      '
      assert_git_interruption
      [ "$(wc -l < "$UPDATE_GIT_LOG")" -eq "$((call > 4))" ]
      [[ "$output" != *"unsafe Git-owned fzf checkout"* ]]
      [ ! -e "$HOME/.fzf.zsh" ]
      run "$HOME/.fzf/bin/fzf" --version
      [ "$output" = '0.98.0 (existing)' ]
    done
  done
}

@test "sys update git: no Git-owned step takes the input of its caller" {
  export UPDATE_CALLER_INPUT="the next answer" UPDATE_CUSTOM="$ZSH/custom"
  export UPDATE_INTERRUPT_NAME=none UPDATE_STEP
  update_git_checkout "$ZSH"
  update_git_checkout "$UPDATE_CUSTOM/plugins/alpha"
  update_git_fzf_release "$HOME"
  update_git_interruptible
  for UPDATE_STEP in update-omz update-zsh-plugins update-fzf; do
    run run_update_zsh '
      export ZSH_CUSTOM="$UPDATE_CUSTOM"
      path=("$HOME/.fzf/bin" $path)
      if [[ "$UPDATE_STEP" == update-fzf ]]; then
        # The checkout already holds the release metadata: no pull is needed.
        _sys_update_git_logged() { return 0; }
      fi
      local caller_line=""
      {
        "$UPDATE_STEP" --yes || return $?
        IFS= read -r caller_line
      } <<< "$UPDATE_CALLER_INPUT"
      print -r -- "caller:$caller_line"
    '
    [ "$status" -eq 0 ]
    [[ "$output" == *"caller:the next answer"* ]] || { printf '%s\n' "$UPDATE_STEP: $output" >&2; false; }
  done
}

@test "sys update git: links below an aliased HOME and replaceable aliases stay refused" {
  update_git_aliased_home
  update_git_checkout "$UPDATE_PHYSICAL_HOME/real/.oh-my-zsh"
  ln -s "$UPDATE_PHYSICAL_HOME/real" "$UPDATE_PHYSICAL_HOME/linked"

  # A symbolic link below the canonical HOME is never followed.
  run run_update_zsh "$UPDATE_ALIASED_HOME_SETUP"'
    ZSH="$HOME/linked/.oh-my-zsh"
    update-omz --dry-run
  '
  [ "$status" -eq 1 ]
  [[ "$output" == *"not an owned, symlink-free child of HOME"* ]]

  # An alias inside a directory that another user can write is not a system
  # alias.
  use_test_accounts shared
  mkdir -m 770 "$TEST_TEMP_DIR/shared"
  ln -s "$TEST_TEMP_DIR/physical" "$TEST_TEMP_DIR/shared/alias"
  export UPDATE_SHARED_HOME="$TEST_TEMP_DIR/shared/alias/user"
  run run_update_zsh '
    export HOME="$UPDATE_SHARED_HOME" ZSH="$UPDATE_SHARED_HOME/real/.oh-my-zsh"
    update-omz --dry-run
  '
  [ "$status" -eq 1 ]
  [[ "$output" == *"not an owned, symlink-free child of HOME"* ]]
}

@test "sys update git: a Turkish locale recognizes an uppercase SSH scheme" {
  use_zsh_locale tr_TR
  run run_zsh "$TEST_ZSH_LOCALE"'
    source "$ZSH_CUSTOM/functions/sys-menu.zsh" || exit 90
    _sys_update_git_origin_display "GIT+SSH://alice%20x@example.invalid/r.git"
    _sys_update_git_origin_display "SSH+GIT://canary@example.invalid/r.git"
  '
  [ "$status" -eq 0 ]
  [ "$output" = $'[origin withheld: ambiguous SSH authority]\nSSH+GIT://***@example.invalid/r.git' ]
}
