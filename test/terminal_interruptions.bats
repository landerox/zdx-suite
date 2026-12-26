#!/usr/bin/env bats
# Ctrl-C pressed on a private terminal. A mocked status 130 cannot show what
# these tests cover: in an interactive Zsh the signal unwinds every function
# that does not catch it, and nothing after the running command is reached.
# BATS gives each test its own exported controls.
# shellcheck disable=SC2030,SC2031

setup() {
  load test_helper
  export INTERRUPT_STARTED="$TEST_TEMP_DIR/started"
  export INTERRUPT_CHILD="$TEST_TEMP_DIR/interrupt-child"
  cat >"$INTERRUPT_CHILD" <<'SH'
: >"$INTERRUPT_STARTED"
exec sleep 30
SH
  # The work a Ctrl-C lands on. Zsh reports each kind to its caller in a
  # different way, and a loop has no child that could return 130.
  cat >"$HOME/interrupt-work.zsh" <<'ZSH'
interrupt_work() {
  local captured=""
  case "$INTERRUPT_KIND" in
    child) "$INTERRUPT_SHELL" "$INTERRUPT_CHILD" ;;
    capture) captured=$("$INTERRUPT_SHELL" "$INTERRUPT_CHILD") ;;
    pipeline) "$INTERRUPT_SHELL" "$INTERRUPT_CHILD" | command cat ;;
    loop) : >"$INTERRUPT_STARTED"; while true; do captured=x; done ;;
    *) return 97 ;;
  esac
}
ZSH
  export INTERRUPT_SHELL="$BASH"
}

teardown() {
  cleanup_sandbox
}

# Types COMMAND in an interactive Zsh that sourced SETUP, presses Ctrl-C once
# INTERRUPT_STARTED exists and prints the terminal up to the next prompt, which
# ends in `prompt<STATUS>`. Fails when a prompt does not return in time.
press_interrupt() {
  _zdx_test_python - "$1" "$2" "$INTERRUPT_STARTED" <<'PY'
import os
import pty
import select
import shlex
import signal
import sys
import time

setup, command, started = sys.argv[1:]
child, terminal = pty.fork()
if child == 0:
    os.execvp('zsh', ['zsh', '-f', '-i', '+o', 'zle'])
shown = bytearray()
deadline = time.monotonic() + 40


def read_until(done):
    while not done():
        if time.monotonic() > deadline:
            raise SystemExit(f'no answer in time after: {shown.decode("utf-8", "replace")}')
        if select.select([terminal], [], [], 0.02)[0]:
            try:
                shown.extend(os.read(terminal, 65536))
            except OSError:
                raise SystemExit(f'the shell ended after: {shown.decode("utf-8", "replace")}')


def at_prompt():
    return b'prompt<' in shown


try:
    # Quotes split the marker so that its echo is not taken for a prompt.
    start = f"PS1= PS2=; unsetopt prompt_sp; source {shlex.quote(setup)} || exit; precmd() {{ print -r -- 'pro''mpt'\"<$?>\" }}\n"
    os.write(terminal, start.encode())
    read_until(at_prompt)
    shown.clear()
    os.write(terminal, command.encode() + b'\n')
    read_until(lambda: at_prompt() or os.path.exists(started))
    if not at_prompt():
        os.write(terminal, b'\x03')
    read_until(at_prompt)
finally:
    os.kill(child, signal.SIGKILL)
    os.waitpid(child, 0)
    os.close(terminal)
print(shown.decode('utf-8', 'replace').replace('\r', ''), end='')
PY
}

@test "terminal interruptions: each step runner catches Ctrl-C and its caller goes on" {
  cat >"$HOME/setup.zsh" <<'ZSH'
source "$HOME/interrupt-work.zsh"
case "$INTERRUPT_OWNER" in
  zdx) source "$TEST_SUITE_ROOT/functions.zsh" || return ;;
  sys) source "$TEST_SUITE_ROOT/functions/sys-common.zsh" || return ;;
  dev) source "$TEST_SUITE_ROOT/functions/dev-common.zsh" || return ;;
esac
aggregate() {
  emulate -L zsh
  local -a reply=()
  local -i rc=0 round=0
  while (( ++round <= 2 )); do
    (( round == 1 )) || { print -r -- "round $round"; continue; }
    "_${INTERRUPT_OWNER}_step_exec" interrupt_work || rc=$?
    print -r -- "caught $rc ${reply[1]}"
  done
  return $rc
}
ZSH
  for INTERRUPT_OWNER in zdx sys dev; do
    for INTERRUPT_KIND in child capture pipeline loop; do
      export INTERRUPT_OWNER INTERRUPT_KIND
      rm -f "$INTERRUPT_STARTED"
      run press_interrupt "$HOME/setup.zsh" aggregate
      [ "$status" -eq 0 ] || { printf '%s\n' "$output" >&2; false; }
      [[ "$output" == *$'caught 130 interrupted\nround 2\nprompt<130>' ]] || {
        printf '%s %s: %s\n' "$INTERRUPT_OWNER" "$INTERRUPT_KIND" "$output" >&2
        false
      }
    done
  done
}

@test "terminal interruptions: Ctrl-C in a system update step still reports the plan" {
  cat >"$HOME/setup.zsh" <<'ZSH'
source "$HOME/interrupt-work.zsh"
source "$TEST_SUITE_ROOT/zdx-suite.plugin.zsh" || return
source "$TEST_SUITE_ROOT/functions/sys-menu.zsh" || return
_sys_step_applies() { [[ "$1" == (update-uv-system|update-pipx|update-rust) ]] }
_sys_update_preauthenticate() { REPLY=0 }
update-uv-system() { emulate -L zsh; _sys_report_result done "uv is current" }
update-pipx() { emulate -L zsh; interrupt_work }
update-rust() { emulate -L zsh; print -u2 -r -- "rust ran" }
ZSH
  for INTERRUPT_KIND in child capture loop; do
    export INTERRUPT_KIND
    rm -f "$INTERRUPT_STARTED"
    run press_interrupt "$HOME/setup.zsh" 'update-system --yes'
    [ "$status" -eq 0 ] || { printf '%s\n' "$output" >&2; false; }
    [[ "$output" == *"System update interrupted (status 130): pipx"* ]] || {
      printf '%s: %s\n' "$INTERRUPT_KIND" "$output" >&2
      false
    }
    [[ "$output" == *"Update Summary"*"interrupted"*"not run"*"update interrupted"* ]]
    [[ "$output" == *"Stopped at 2 of 3 steps."* ]]
    [[ "$output" != *"rust ran"* ]]
    [[ "$output" == *'prompt<130>' ]]
  done
}

@test "terminal interruptions: Ctrl-C while a cleanup target is removed counts the removed ones" {
  mkdir -p "$HOME/project/one/__pycache__" "$HOME/project/two/__pycache__" \
    "$HOME/project/three/__pycache__"
  : >"$HOME/project/pyproject.toml"
  git -C "$HOME/project" init -q
  # The second removal waits, as a large tree or a slow disk would. Where
  # timeout is missing, ZDX also removes the marker file of each time limit.
  printf '#!%s\n' "$BASH" >"$TEST_MOCK_BIN/rm"
  cat >>"$TEST_MOCK_BIN/rm" <<'MOCK'
case "$*" in
  *__pycache__*) ;;
  *) exec /bin/rm "$@" ;;
esac
printf '%s\n' "$*" >>"$HOME/removals"
if [ "$(wc -l <"$HOME/removals")" -eq 2 ]; then
  : >"$INTERRUPT_STARTED"
  exec sleep 30
fi
exec /bin/rm "$@"
MOCK
  chmod -- 755 "$TEST_MOCK_BIN/rm"
  cat >"$HOME/setup.zsh" <<'ZSH'
source "$TEST_SUITE_ROOT/zdx-suite.plugin.zsh" || return
source "$TEST_SUITE_ROOT/functions/dev-menu.zsh" || return
builtin cd -q -- "$HOME/project"
ZSH
  run press_interrupt "$HOME/setup.zsh" 'dev-clean-py --yes'
  /bin/rm -f -- "$TEST_MOCK_BIN/rm"
  hash -r
  [ "$status" -eq 0 ] || { printf '%s\n' "$output" >&2; false; }
  [[ "$output" == *"Cleanup interrupted (status 130): 1 target removed."* ]] || {
    printf '%s\n' "$output" >&2
    false
  }
  [[ "$output" == *'prompt<130>' ]]
  [ "$(find "$HOME/project" -name __pycache__ | wc -l)" -eq 2 ]
}

@test "terminal interruptions: Ctrl-C in a dependency update keeps what its stage promises" {
  local project="$HOME/project" command stage message
  mkdir -p "$project"
  printf '#!%s\n' "$BASH" >"$TEST_MOCK_BIN/uv"
  cat >>"$TEST_MOCK_BIN/uv" <<'MOCK'
[ "${1:-}" = "$INTERRUPT_STAGE" ] || exit 0
exec "$BASH" "$INTERRUPT_CHILD"
MOCK
  chmod -- 755 "$TEST_MOCK_BIN/uv"
  cat >"$HOME/setup.zsh" <<'ZSH'
source "$TEST_SUITE_ROOT/zdx-suite.plugin.zsh" || return
source "$TEST_SUITE_ROOT/functions/dev-menu.zsh" || return
_dev_pypi_check_connectivity() { return 0 }
_dev_pypi_prefetch() { return 0 }
_dev_pypi_latest() { print -r -- 2.0.0 }
builtin cd -q -- "$HOME/project"
ZSH
  while IFS='|' read -r command stage message; do
    export INTERRUPT_STAGE="$stage"
    rm -f "$INTERRUPT_STARTED"
    printf '[project]\nname = "demo"\ndependencies = ["demo>=1.0.0"]\n' >"$project/pyproject.toml"
    run press_interrupt "$HOME/setup.zsh" "$command"
    [ "$status" -eq 0 ] || { printf '%s\n' "$output" >&2; false; }
    [[ "$output" == *"$message"*'prompt<130>' ]] || {
      printf '%s in %s: %s\n' "$command" "$stage" "$output" >&2
      false
    }
    # Only a finished lock keeps the published specifiers.
    if [[ "$command $stage" == "dev-update-deps --yes sync" ]]; then
      grep -Fq 'demo>=2.0.0' "$project/pyproject.toml"
    else
      grep -Fq 'demo>=1.0.0' "$project/pyproject.toml"
    fi
  done <<'CASES'
dev-update-deps --yes|lock|pyproject.toml was restored from the exact invocation backup.
dev-update-deps --yes|sync|Sync interrupted after the project and lockfile were updated
dev-update-lock|lock|Lock interrupted.
dev-update-lock|sync|Sync interrupted.
CASES
}

@test "terminal interruptions: Ctrl-C while a report or backup is published leaves one name for it" {
  local project="$HOME/project" command directory tool
  mkdir -p "$project"
  cat >"$HOME/setup.zsh" <<'ZSH'
source "$TEST_SUITE_ROOT/zdx-suite.plugin.zsh" || return
source "$TEST_SUITE_ROOT/functions/dev-menu.zsh" || return
_dev_pypi_check_connectivity() { return 0 }
_dev_pypi_prefetch() { return 0 }
_dev_pypi_latest() { print -r -- 2.0.0 }
builtin cd -q -- "$HOME/project"
ZSH
  while IFS='|' read -r command directory; do
    for tool in ln rm; do
      printf '[project]\nname = "demo"\ndependencies = ["demo>=1.0.0"]\n' >"$project/pyproject.toml"
      /bin/rm -rf "$INTERRUPT_STARTED" "${project:?}/$directory"
      # The signal lands after ln made the link, or before rm removes the first name.
      printf '#!%s\ntool=%s directory=%s\n' "$BASH" "$tool" "$directory" >"$TEST_MOCK_BIN/$tool"
      cat >>"$TEST_MOCK_BIN/$tool" <<'MOCK'
if [[ "$*" == *"/$directory/."* && ! -e "$INTERRUPT_STARTED" ]]; then
  [ "$tool" = rm ] || /bin/ln "$@"
  exec "$BASH" "$INTERRUPT_CHILD"
fi
exec "/bin/$tool" "$@"
MOCK
      chmod -- 755 "$TEST_MOCK_BIN/$tool"
      run press_interrupt "$HOME/setup.zsh" "$command"
      /bin/rm -f -- "$TEST_MOCK_BIN/$tool"
      hash -r
      [ "$status" -eq 0 ] || { printf '%s\n' "$output" >&2; false; }
      [[ -e "$INTERRUPT_STARTED" && "$output" == *'prompt<130>' ]] || {
        printf '%s in %s: %s\n' "$command" "$tool" "$output" >&2
        false
      }
      find "$project/$directory" -type f ! -name .gitignore >"$HOME/published"
      # The name that stays is the public one.
      [ "$(grep -c . "$HOME/published")" -eq 1 ] || { cat "$HOME/published" >&2; false; }
      grep -Eq '(_health\.md|\.bak)$' "$HOME/published"
      grep -Fq 'demo>=1.0.0' "$project/pyproject.toml"
    done
  done <<'CASES'
dev-check-health --report|dev-suite-reports
dev-update-deps --yes|.dev-suite-backups
CASES
}

@test "terminal interruptions: Ctrl-C in an APT phase waits for APT and audits the package state" {
  # APT handles the signal itself and can leave with a status of its own.
  printf '#!%s\n' "$BASH" >"$TEST_MOCK_BIN/apt-env"
  cat >>"$TEST_MOCK_BIN/apt-env" <<'MOCK'
case " $* " in
  *' -s '*) printf 'Inst demo [1.0] (1.1 stable)\n'; exit 0 ;;
  *" $INTERRUPT_PHASE "*) ;;
  *) exit 0 ;;
esac
trap 'printf "apt:stopped\n" >>"$HOME/apt.calls"; exit 100' INT
: >"$INTERRUPT_STARTED"
for ((i = 0; i < 1500; i++)); do sleep 0.02; done
MOCK
  chmod -- 700 "$TEST_MOCK_BIN/apt-env"
  cat >"$HOME/setup.zsh" <<'ZSH'
source "$TEST_SUITE_ROOT/zdx-suite.plugin.zsh" || return
source "$TEST_SUITE_ROOT/functions/sys-menu.zsh" || return
_SYS_PRIVILEGE_NONINTERACTIVE=1
_sys_capabilities_refresh() { return 0 }
_sys_has_capability() { [[ "$1" == package:apt ]] }
_sys_resolve_privilege_prefix() { reply=() }
_sys_update_resolve_trusted_program() { REPLY="$TEST_MOCK_BIN/apt-env" }
_sys_apt_key_plan() { REPLY=0 }
_sys_apt_plan_blocker() { REPLY="" }
_sys_apt_prepare_transaction() { return 0 }
_sys_apt_key_renewal_enabled() { return 1 }
_sys_apt_dpkg_state_clean() { print -r -- "audit:${1:-before}" >>"$HOME/apt.calls" }
_sys_apt_report_reboot_requirement() { REPLY="" }
ZSH
  for INTERRUPT_PHASE in update full-upgrade autoremove; do
    export INTERRUPT_PHASE
    rm -f "$INTERRUPT_STARTED" "$HOME/apt.calls"
    run press_interrupt "$HOME/setup.zsh" 'update-apt --yes'
    [ "$status" -eq 0 ] || { printf '%s\n' "$output" >&2; false; }
    [[ "$output" == *"APT update interrupted (status 130)."*'prompt<130>' ]] || {
      printf '%s: %s\n' "$INTERRUPT_PHASE" "$output" >&2
      false
    }
    [ "$(cat "$HOME/apt.calls")" = $'apt:stopped\naudit:after' ]
  done
}
