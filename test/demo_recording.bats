#!/usr/bin/env bats
# shellcheck disable=SC2016

setup() {
  load test_helper
  export DEMO_CASE="$TEST_TEMP_DIR/demo-case"
  export DEMO_REPO="$DEMO_CASE/repo"
  export TMPDIR="$DEMO_CASE/runtime"
  mkdir -p "$DEMO_REPO/.demo" "$TMPDIR"
  chmod 700 "$DEMO_CASE" "$TMPDIR"
  cp "$TEST_SUITE_ROOT/functions.zsh" "$DEMO_REPO/"
  cp -R "$TEST_SUITE_ROOT/functions" "$DEMO_REPO/"
  cp "$TEST_SUITE_ROOT/.demo/record.zsh" \
    "$TEST_SUITE_ROOT/.demo/session.zsh" \
    "$TEST_SUITE_ROOT/.demo/demo.tape" \
    "$TEST_SUITE_ROOT/.demo/demo-health.tape" "$DEMO_REPO/.demo/"
  printf 'previous-gif\n' > "$DEMO_REPO/.demo/demo.gif"
  printf 'success\n' > "$DEMO_CASE/mode"

  local tool
  for tool in ttyd fzf demo-browser; do
    cat > "$TEST_MOCK_BIN/$tool" <<'MOCK'
#!/usr/bin/env bash
printf 'fixture tool 1.0.0\n'
MOCK
    chmod +x "$TEST_MOCK_BIN/$tool"
  done
  export ZDX_DEMO_BROWSER="$TEST_MOCK_BIN/demo-browser"

  cat > "$TEST_MOCK_BIN/ffprobe" <<'MOCK'
#!/usr/bin/env bash
case "${*: -1}" in
  *.gif) printf 'gif\n' ;;
  *) exit 92 ;;
esac
MOCK
  chmod +x "$TEST_MOCK_BIN/ffprobe"

  # The recorder runs its tools with PATH=<runtime>/bin:/usr/bin:/bin, where
  # `env bash` is Bash 3.2 on macOS. Pin the Bash running the suite so these
  # mocks keep [[ -v ]] and errexit on their [[ ]] assertions.
  {
    printf '#!%s\nset -eu\n' "$BASH"
    printf 'fixture_dir=%q\n' "$DEMO_CASE"
    cat <<'MOCK'
[[ "$HOME" == "$ZDX_DEMO_ROOT/home" ]]
[[ "$ZDOTDIR" == "$ZDX_DEMO_ROOT/zdotdir" ]]
[[ "$TMPDIR" == "$ZDX_DEMO_ROOT/tmp" ]]
for name in DEMO_PRIVATE_TOKEN BASH_ENV ENV GIT_DIR; do
  [[ ! -v "$name" ]]
done
[[ -z "${FZF_DEFAULT_OPTS:-}${FZF_DEFAULT_OPTS_FILE:-}${FZF_DEFAULT_COMMAND:-}" ]]
no_stdin=false
no_overwrite=false
input=''
previous=''
for argument in "$@"; do
  [[ "$previous" != -i ]] || input="$argument"
  [[ "$argument" != -nostdin ]] || no_stdin=true
  [[ "$argument" != -n ]] || no_overwrite=true
  previous="$argument"
done
destination="${*: -1}"
[[ "$no_stdin" == true && "$no_overwrite" == true ]]
[[ "$input" == "$ZDX_DEMO_ROOT/"* && -f "$input" ]]
[[ "$destination" == "$ZDX_DEMO_ROOT/"*.gif ]]
[[ "$destination" != "$input" && ! -e "$destination" ]]
printf 'converter-environment-and-target:ok\n' > "$fixture_dir/converter.checks"
mode=$(cat "$fixture_dir/mode")
if [[ "$mode" == conversion-failure ]]; then
  printf 'partial conversion\n' > "$destination"
  exit 42
fi
printf 'GIF89a converted fixture output\n' > "$destination"
# A converted GIF of exactly 1 MiB is the largest one the recorder publishes.
last_byte=1048575
[[ "$mode" != oversized-gif ]] || last_byte=1048576
dd if=/dev/zero of="$destination" bs=1 count=1 seek="$last_byte" conv=notrunc 2>/dev/null
MOCK
  } > "$TEST_MOCK_BIN/ffmpeg"
  chmod +x "$TEST_MOCK_BIN/ffmpeg"

  {
    printf '#!%s\nset -eu\n' "$BASH"
    printf 'fixture_dir=%q\n' "$DEMO_CASE"
    cat <<'MOCK'
if [[ "${1:-}" == --version ]]; then
  printf 'vhs version v0.12.1\n'
  exit 0
fi
printf '%s\n' "$ZDX_DEMO_ROOT" > "$fixture_dir/root.path"
printf '%s\n' "${1:-}" > "$fixture_dir/tape.path"
printf '%s\n' "${ZDX_DEMO_SYSTEM_ACTION:-}" > "$fixture_dir/system.action"
mode=$(cat "$fixture_dir/mode")
if [[ "$mode" == concurrent ]]; then
  printf 'concurrent media\n' > "$ZDX_DEMO_SOURCE_ROOT/.demo/demo.gif"
fi
if [[ "$mode" == replacement ]]; then
  mv -- "$ZDX_DEMO_ROOT" "$fixture_dir/displaced-root"
  mkdir -m 700 -- "$ZDX_DEMO_ROOT"
  printf 'unrelated replacement\n' > "$ZDX_DEMO_ROOT/keep.txt"
  exit 41
fi
mkdir -p .demo
printf 'GIF89a fixture output\n' > .demo/demo.gif
if [[ "$mode" == failure ]]; then
  exit 41
fi
# A renderer that returns 0 without running the tour leaves no completion marker.
if [[ "$mode" == incomplete ]]; then
  exit 0
fi

# Check named values only: never record the inherited environment wholesale.
[[ "$HOME" == "$ZDX_DEMO_ROOT/home" ]]
[[ "$ZDOTDIR" == "$ZDX_DEMO_ROOT/zdotdir" ]]
[[ "$TMPDIR" == "$ZDX_DEMO_ROOT/tmp" ]]
for name in XDG_CONFIG_HOME XDG_DATA_HOME XDG_CACHE_HOME XDG_STATE_HOME XDG_RUNTIME_DIR; do
  [[ "${!name}" == "$ZDX_DEMO_ROOT/"* ]]
done
for name in DEMO_PRIVATE_TOKEN GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE \
  GIT_CONFIG_COUNT GIT_CONFIG_KEY_0 GIT_CONFIG_VALUE_0 GIT_CONFIG_PARAMETERS \
  GIT_CONFIG_GLOBAL BASH_ENV ENV UV_INDEX_URL UV_PROJECT_ENVIRONMENT \
  _ZDX_FUNCTIONS_SOURCED _ZDX_MENU_SOURCED _SYS_MENU_SOURCED _DEV_MENU_SOURCED \
  ZDX_EAGER_LOAD ZDX_FZF_THEME ZDX_FZF_PLAIN NO_COLOR; do
  [[ ! -v "$name" ]]
done
[[ -z "${FZF_DEFAULT_OPTS:-}${FZF_DEFAULT_OPTS_FILE:-}${FZF_DEFAULT_COMMAND:-}" ]]
[[ "$ZDX_TELEMETRY" == 0 && "$UV_NO_CONFIG" == 1 && "$UV_PYTHON_DOWNLOADS" == never ]]
# macOS keeps sysctl, softwareupdate, pkgutil and lsof in /usr/sbin.
[[ "$PATH" == "$ZDX_DEMO_ROOT/bin:/usr/bin:/bin:/usr/sbin:/sbin" ]]
printf 'renderer-environment:ok\n' > "$fixture_dir/renderer.checks"

# The session starts only for one of the two read-only System actions.
for refused in '' update-system 'sys-info --json'; do
  if ZDX_DEMO_SYSTEM_ACTION="$refused" zsh -fc \
    'emulate -R zsh; builtin source "$ZDX_DEMO_SOURCE_ROOT/.demo/session.zsh" && _zdx_demo_session' \
    > /dev/null 2>&1; then
    exit 90
  fi
done

# Exercise the real session initializer under the renderer's closed environment.
zsh -f > "$fixture_dir/session.stdout" 2> "$fixture_dir/session.stderr" <<'ZSH'
emulate -R zsh
builtin source "$ZDX_DEMO_SOURCE_ROOT/.demo/session.zsh" || exit
_zdx_demo_session || exit
# The tour allows one System action; the other read-only one stays denied.
allowed_sys="$ZDX_DEMO_SYSTEM_ACTION"
other_sys=sys-health
[[ "$allowed_sys" == sys-info ]] || other_sys=sys-info
[[ "$PWD" == "$ZDX_DEMO_ROOT/home/workspace/zdx-demo" ]] || exit 93
[[ "$HOME" == "$ZDX_DEMO_ROOT/home" ]] || exit 94
[[ "${_ZDX_FUNCTIONS_DIR:-}" == "$ZDX_DEMO_SOURCE_ROOT/functions" ]] || exit 95
for suite in zdx sys dev; do
  (( $+functions[${suite}-menu] )) || exit 96
done
# The recorder prepared a uv project with an offline lock and environment.
project="$ZDX_DEMO_ROOT/home/workspace/zdx-demo"
[[ -f "$project/pyproject.toml" && -f "$project/uv.lock" \
  && -x "$project/.venv/bin/python" ]] || exit 92

# Exercise the real routing and action guards with harmless recorders. Public
# backend recorders keep a missing guard from running a real host action.
(
  typeset -a routed=()
  sys-menu() { (( $# == 0 )) || return 91; routed+=(sys); }
  dev-menu() { (( $# == 0 )) || return 91; routed+=(dev); }
  for suite in sys dev; do
    _zdx_dispatch_suite "$suite" || exit
  done
  [[ "${(j:,:)routed}" == sys,dev ]] || exit 96

  real_root="$ZDX_DEMO_ROOT"
  command mkdir -- "$real_root/guard-check" || exit
  ZDX_DEMO_ROOT="$real_root/guard-check"
  for suite in zdx help unknown; do
    _zdx_dispatch_suite "$suite"
    (( $? == 99 )) || exit 97
  done
  _zdx_dispatch_suite sys unexpected
  (( $? == 99 )) || exit 97
  _zdx_dispatch_suite
  (( $? == 99 )) || exit 97
  [[ "${(j:,:)routed}" == sys,dev ]] || exit 96

  _demo_unexpected_backend() {
    print -r -- unexpected > "$real_root/guard-check/backend.called"
    return 98
  }
  update-system() { _demo_unexpected_backend; }
  clean-system() { _demo_unexpected_backend; }
  dev-update-deps() { _demo_unexpected_backend; }
  dev-clean-all() { _demo_unexpected_backend; }
  _sys_dispatch_prepare() { return 0; }
  _zdx_demo_sys_dispatch() { print -r -- "sys:$*" >> "$real_root/guard-check/allowed"; }
  _zdx_demo_dev_dispatch() { print -r -- "dev:$*" >> "$real_root/guard-check/allowed"; }
  for backend in update-system clean-system; do
    _sys_dispatch "$backend"
    (( $? == 99 )) || exit 97
  done
  for backend in dev-update-deps dev-clean-all; do
    _dev_dispatch "$backend"
    (( $? == 99 )) || exit 97
  done
  # Allowed actions still need the real root, no arguments, and the project.
  _sys_dispatch "$allowed_sys"
  (( $? == 99 )) || exit 97
  ZDX_DEMO_ROOT="$real_root"
  _sys_dispatch "$allowed_sys" --json
  (( $? == 99 )) || exit 97
  _sys_dispatch "$other_sys"
  (( $? == 99 )) || exit 97
  _dev_dispatch dev-check-health --report
  (( $? == 99 )) || exit 97
  _sys_dispatch "$allowed_sys" || exit 97
  _dev_dispatch dev-check-health || exit 97
  builtin cd -- "$ZDX_DEMO_ROOT/home" || exit
  _dev_dispatch dev-check-health
  (( $? == 99 )) || exit 97
  [[ ! -e "$real_root/guard-check/backend.called" ]] || exit 98
  [[ "$(<"$real_root/guard-check/allowed")" \
    == "sys:$allowed_sys"$'\n'"dev:dev-check-health" ]] || exit 97
  [[ "$(<"$real_root/guard-check/action.denied")" == denied ]] || exit 97
  [[ "$(<"$real_root/action.denied")" == denied ]] || exit 97
) || exit

# A cancelled picker returns zero without running a backend. A failed
# backend, duplicate action or wrong order must not count as a successful tour.
_zdx_demo_sys_dispatch() { return 0; }
_zdx_demo_dev_dispatch() { return 0; }
(
  _zdx_demo_check 0 && exit 97
  _zdx_demo_sys_dispatch() { return 7; }
  _sys_dispatch "$allowed_sys"
  (( $? == 7 )) || exit 97
  _zdx_demo_check 0 && exit 97
  _dev_dispatch dev-check-health || exit 97
  _zdx_demo_check 0 && exit 97
  (( _ZDX_DEMO_RETURNS == 0 )) || exit 97
) || exit
_zdx_demo_check 130
(( $? == 130 )) || exit 97
(( _ZDX_DEMO_RETURNS == 0 )) || exit 97
_sys_dispatch "$allowed_sys" || exit 97
_zdx_demo_check 0 || exit
_zdx_demo_check 0 && exit 97
command mv -- "$ZDX_DEMO_ROOT/action.denied" "$ZDX_DEMO_ROOT/denial.kept" || exit
_zdx_demo_finish && exit 97
_dev_dispatch dev-check-health || exit 97
_zdx_demo_check 0 || exit
command mv -- "$ZDX_DEMO_ROOT/denial.kept" "$ZDX_DEMO_ROOT/action.denied" || exit
_zdx_demo_finish && exit 97
[[ ! -e "$ZDX_DEMO_ROOT/session.complete" ]] || exit 97
command rm -f -- "$ZDX_DEMO_ROOT/action.denied" || exit
_zdx_demo_finish
ZSH
[[ "$(cat "$ZDX_DEMO_ROOT/session.complete")" == 0 ]]
MOCK
  } > "$TEST_MOCK_BIN/vhs"
  chmod +x "$TEST_MOCK_BIN/vhs"
}

teardown() { cleanup_sandbox; }

@test "demo recording: hostile startup and backend environment cannot enter the recorded session" {
  mkdir -p "$HOME/startup" "$HOME/.config/zdx" "$HOME/hostile-xdg"
  local startup_marker="$DEMO_CASE/startup-ran"
  printf 'printf "unexpected\\n" >> %q\n' "$startup_marker" > "$HOME/startup/.zshenv"
  cp "$HOME/startup/.zshenv" "$HOME/startup/.zshrc"
  cp "$HOME/startup/.zshenv" "$HOME/.config/zdx/config.zsh"
  cp "$HOME/startup/.zshenv" "$HOME/.config/zdx/overrides.zsh"
  export ZDOTDIR="$HOME/startup"
  export BASH_ENV="$HOME/startup/.zshenv" ENV="$HOME/startup/.zshenv"
  export XDG_CONFIG_HOME="$HOME/hostile-xdg" XDG_DATA_HOME="$HOME/hostile-xdg"
  export XDG_CACHE_HOME="$HOME/hostile-xdg" XDG_STATE_HOME="$HOME/hostile-xdg"
  export XDG_RUNTIME_DIR="$HOME/hostile-xdg"
  export GIT_DIR="$HOME/private.git" GIT_WORK_TREE="$HOME/private-worktree"
  export GIT_INDEX_FILE="$HOME/private-index" GIT_CONFIG_COUNT=1
  export GIT_CONFIG_KEY_0=core.hooksPath GIT_CONFIG_VALUE_0="$HOME/hooks"
  export GIT_CONFIG_PARAMETERS="'user.email=private@example.invalid'"
  export GIT_CONFIG_GLOBAL="$HOME/private-gitconfig"
  export UV_INDEX_URL='https://private.example.invalid/simple'
  export UV_PROJECT_ENVIRONMENT="$HOME/private-venv"
  export FZF_DEFAULT_OPTS='--header-lines=999 --read0'
  export FZF_DEFAULT_OPTS_FILE="$HOME/missing-fzf-options"
  export FZF_DEFAULT_COMMAND='false'
  export _ZDX_DEMO_RECORD_SOURCED=1 _ZDX_DEMO_SESSION_SOURCED=1
  export _ZDX_FUNCTIONS_SOURCED=1 _ZDX_MENU_SOURCED=1
  export _SYS_MENU_SOURCED=1 _DEV_MENU_SOURCED=1 ZDX_EAGER_LOAD=0
  export ZDX_FZF_THEME='fg:#ffffff,bg:#ffffff' ZDX_FZF_PLAIN=1 NO_COLOR=1
  export DEMO_PRIVATE_TOKEN='private-fixture-value'

  run zsh -f "$DEMO_REPO/.demo/record.zsh"

  [ "$status" -eq 0 ]
  [ -s "$DEMO_CASE/root.path" ]
  [ "$(cat "$DEMO_CASE/tape.path")" = "$DEMO_REPO/.demo/demo-health.tape" ]
  [ "$(cat "$DEMO_CASE/system.action")" = sys-health ]
  [ "$(cat "$DEMO_CASE/renderer.checks")" = 'renderer-environment:ok' ]
  [ "$(cat "$DEMO_CASE/converter.checks")" = 'converter-environment-and-target:ok' ]
  [ ! -e "$startup_marker" ]
  [ ! -e "$(cat "$DEMO_CASE/root.path")" ]
  [ ! -s "$MOCK_SUDO_LOG" ]
  [[ "$output" != *'private-fixture-value'* ]]
  [[ "$output" == *'demo: published .demo/demo.gif'* ]]
  [ "$(head -c 6 "$DEMO_REPO/.demo/demo.gif")" = GIF89a ]
  [ "$(file_size "$DEMO_REPO/.demo/demo.gif")" -eq 1048576 ]
  [ "$(file_mode "$DEMO_REPO/.demo/demo.gif")" = 644 ]
  [ -z "$(find "$DEMO_REPO/.demo" -name '.publish-*' -print -quit)" ]
}

@test "demo recording: a failed, incomplete or oversized recording preserves the previous GIF and cleans only the temporary workspace" {
  printf 'keep sibling\n' > "$TMPDIR/unrelated.txt"
  local failure_mode
  for failure_mode in failure incomplete conversion-failure oversized-gif; do
    printf '%s\n' "$failure_mode" > "$DEMO_CASE/mode"
    rm -f "$DEMO_CASE/root.path" "$DEMO_CASE/converter.checks"

    run zsh -f "$DEMO_REPO/.demo/record.zsh"

    [ "$status" -ne 0 ]
    [ -s "$DEMO_CASE/root.path" ]
    [ "$(cat "$DEMO_REPO/.demo/demo.gif")" = previous-gif ]
    [ "$(cat "$TMPDIR/unrelated.txt")" = 'keep sibling' ]
    [ ! -e "$(cat "$DEMO_CASE/root.path")" ]
    [ -z "$(find "$DEMO_REPO/.demo" -name '.publish-*' -print -quit)" ]
    [ ! -s "$MOCK_SUDO_LOG" ]
    case "$failure_mode" in
      failure) [ ! -e "$DEMO_CASE/converter.checks" ] ;;
      incomplete)
        [ ! -e "$DEMO_CASE/converter.checks" ]
        [[ "$output" == *'demo: the recorded menu sequence did not complete.'* ]]
        ;;
      conversion-failure)
        [ "$(cat "$DEMO_CASE/converter.checks")" = 'converter-environment-and-target:ok' ]
        [[ "$output" == *'demo: GIF conversion failed; previous media preserved.'* ]]
        ;;
      oversized-gif)
        [ "$(cat "$DEMO_CASE/converter.checks")" = 'converter-environment-and-target:ok' ]
        [[ "$output" == *'demo: gif is 1048577 bytes; expected 1..1048576 bytes.'* ]]
        ;;
    esac
  done
}

@test "demo recording: another writer's media survives rendering and conversion" {
  printf 'concurrent\n' > "$DEMO_CASE/mode"
  run zsh -f "$DEMO_REPO/.demo/record.zsh" health
  [ "$status" -ne 0 ]
  [ "$(cat "$DEMO_REPO/.demo/demo.gif")" = 'concurrent media' ]
  [[ "$output" == *'destination changed'* ]]
  [ -z "$(find "$DEMO_REPO/.demo" -name '.publish-*' -print -quit)" ]
}

@test "demo recording: a linked destination is refused instead of followed" {
  printf 'outside\n' > "$DEMO_CASE/outside.gif"
  rm -f "$DEMO_REPO/.demo/demo.gif"
  ln -s "$DEMO_CASE/outside.gif" "$DEMO_REPO/.demo/demo.gif"

  run zsh -f "$DEMO_REPO/.demo/record.zsh"

  [ "$status" -ne 0 ]
  [ -L "$DEMO_REPO/.demo/demo.gif" ]
  [ "$(cat "$DEMO_CASE/outside.gif")" = outside ]
  [ ! -e "$DEMO_CASE/root.path" ]
  [ -z "$(find "$DEMO_REPO/.demo" -name '.publish-*' -print -quit)" ]
}

@test "demo recording: a replaced temporary directory is retained instead of adopted for cleanup" {
  printf 'replacement\n' > "$DEMO_CASE/mode"

  run zsh -f "$DEMO_REPO/.demo/record.zsh"

  [ "$status" -ne 0 ]
  [ -s "$DEMO_CASE/root.path" ]
  [ "$(cat "$DEMO_REPO/.demo/demo.gif")" = previous-gif ]
  [ -d "$DEMO_CASE/displaced-root" ]
  [ "$(cat "$(cat "$DEMO_CASE/root.path")/keep.txt")" = 'unrelated replacement' ]
  [[ "$output" == *'demo: temporary directory identity changed; retained '* ]]
  [ ! -s "$MOCK_SUDO_LOG" ]
}

@test "demo recording: sourcing the recorder defines its helpers without recording" {
  run zsh -fc 'emulate -R zsh; source "$1" && (( ${+functions[_zdx_demo_record]} )) && print -r -- sourced' \
    zsh "$DEMO_REPO/.demo/record.zsh"

  [ "$status" -eq 0 ]
  [ "$output" = sourced ]
  [ ! -e "$DEMO_CASE/root.path" ]
  [ "$(cat "$DEMO_REPO/.demo/demo.gif")" = previous-gif ]
}

@test "demo recording: the explicit summary tour selects sys-info and publishes its first GIF" {
  rm -- "$DEMO_REPO/.demo/demo.gif"
  run zsh -f "$DEMO_REPO/.demo/record.zsh" summary

  [ "$status" -eq 0 ]
  [ "$(cat "$DEMO_CASE/tape.path")" = "$DEMO_REPO/.demo/demo.tape" ]
  [ "$(cat "$DEMO_CASE/system.action")" = sys-info ]
  [ ! -e "$(cat "$DEMO_CASE/root.path")" ]
  [[ "$output" == *'demo: published .demo/demo.gif'* ]]
  [ "$(head -c 6 "$DEMO_REPO/.demo/demo.gif")" = GIF89a ]
  [ "$(file_links "$DEMO_REPO/.demo/demo.gif")" -eq 1 ]
}

@test "demo recording: an unknown or empty tour or an extra argument is a usage error that records nothing" {
  local tour
  for tour in inventory ''; do
    run zsh -f "$DEMO_REPO/.demo/record.zsh" "$tour"

    [ "$status" -eq 2 ]
    [[ "$output" == *"demo: unknown tour: $tour (expected summary or health)"* ]]
    [ ! -e "$DEMO_CASE/root.path" ]
    [ "$(cat "$DEMO_REPO/.demo/demo.gif")" = previous-gif ]
  done

  run zsh -f "$DEMO_REPO/.demo/record.zsh" health extra

  [ "$status" -eq 2 ]
  [[ "$output" == *'Usage: zsh -f .demo/record.zsh [summary|health]'* ]]
  [ ! -e "$DEMO_CASE/root.path" ]
  [ "$(cat "$DEMO_REPO/.demo/demo.gif")" = previous-gif ]
}

@test "demo recording: each tape runs only the two read-only commands that its tour allows" {
  local demo="$TEST_SUITE_ROOT/.demo"
  local session="$demo/session.zsh" record="$demo/record.zsh"
  local tour tape command_name suite
  for tour in demo.tape:sys-info demo-health.tape:sys-health; do
    tape="$demo/${tour%%:*}"
    for suite in "sys:${tour#*:}" dev:dev-check-health; do
      command_name="${suite#*:}"
      suite="${suite%%:*}"
      grep -Fqx "Wait+Screen /Command: $command_name/" "$tape"
      [ "$(awk -F '\t' -v name="$command_name" '$1 == name { print $3 }' \
        "$TEST_SUITE_ROOT/test/fixtures/$suite-public-commands.tsv")" = read-only ]
    done
    [ "$(grep -c -F 'Wait+Screen /Command: ' "$tape")" -eq 4 ]
    # Readers who disable GIF autoplay should still see the launcher.
    [ "$(awk '/^Show$/ {print previous; exit} {previous=$0}' "$tape")" = 'Wait+Screen /Command: zdx dev/' ]
    grep -Fqx 'Wait+Screen /Command: zdx sys/' "$tape"
    grep -Fqx 'Wait+Screen /DEMO_SYS_RETURN:0/' "$tape"
    grep -Fqx 'Wait+Screen /DEMO_DEV_RETURN:0/' "$tape"
    grep -Fqx 'Wait+Screen /DEMO_COMPLETE/' "$tape"
    grep -Fqx 'Output .demo/demo.gif' "$tape"
  done

  # The tours differ in the System scene and nowhere else.
  run diff <(grep -v '^#' "$demo/demo.tape") <(grep -v '^#' "$demo/demo-health.tape")
  [ "$status" -eq 1 ]
  [ "$(printf '%s\n' "$output" | grep '^[<>]')" = '< Type "system info"
< Wait+Screen /Command: sys-info/
> Type "health"
> Wait+Screen /Command: sys-health/' ]

  # The session allows the tour's System action and the project health check.
  grep -Fqx '    sys-info|sys-health) ;;' "$session"
  grep -Fqx '    _zdx_demo_allowed "$_ZDX_DEMO_SYSTEM_ACTION" "$@" || return $?' "$session"
  grep -Fqx '    _zdx_demo_allowed dev-check-health "$@" || return $?' "$session"
  [ "$(grep -c -E '^ +_zdx_demo_allowed ' "$session")" -eq 2 ]
  grep -Fqx '    summary) tape=demo.tape system_action=sys-info ;;' "$record"
  grep -Fqx '    health)  tape=demo-health.tape system_action=sys-health ;;' "$record"
}
