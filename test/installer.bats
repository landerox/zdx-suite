#!/usr/bin/env bats
# shellcheck disable=SC2016

setup() {
  load test_helper
  INSTALLER_BASH=$(command -v bash)
  INSTALLER_ZSH=$(command -v zsh)
  INSTALLER_PYTHON=$(_zdx_test_python_path)
  INSTALLER_ENV=$(command -v env)

  INSTALLER_HOME="$HOME"
  INSTALLER_SOURCE="$TEST_TEMP_DIR/reviewed checkout"
  INSTALLER_SHELL_ROOT="$HOME/.oh-my-zsh"
  INSTALLER_CUSTOM="$INSTALLER_SHELL_ROOT/custom"
  INSTALLER_ZDOTDIR="$HOME"
  INSTALLER_PATH="$TEST_TEMP_DIR/installer-bin"
  INSTALLER_STDOUT="$TEST_TEMP_DIR/installer.stdout"
  INSTALLER_STDERR="$TEST_TEMP_DIR/installer.stderr"
  INSTALLER_CALLS="$TEST_TEMP_DIR/forbidden-calls"
  INSTALLER_SEND_ZSH=1
  INSTALLER_SEND_CUSTOM=1

  mkdir -p "$INSTALLER_SOURCE/scripts" "$INSTALLER_SOURCE/.config/zdx" \
    "$INSTALLER_SHELL_ROOT" "$INSTALLER_PATH"
  cp "$TEST_SUITE_ROOT/scripts/install.sh" \
    "$TEST_SUITE_ROOT/scripts/install.zsh" \
    "$TEST_SUITE_ROOT/scripts/install_fs.py" "$INSTALLER_SOURCE/scripts/"
  cp "$TEST_SUITE_ROOT/functions.zsh" \
    "$TEST_SUITE_ROOT/zdx-suite.plugin.zsh" "$INSTALLER_SOURCE/"
  cp -R "$TEST_SUITE_ROOT/functions" "$TEST_SUITE_ROOT/completions" "$INSTALLER_SOURCE/"
  cp "$TEST_SUITE_ROOT/.config/zdx/config.zsh.example" \
    "$INSTALLER_SOURCE/.config/zdx/"
  INSTALLER_SCRIPT="$INSTALLER_SOURCE/scripts/install.sh"
  printf '# Controlled Oh My Zsh entrypoint fixture.\n' \
    > "$INSTALLER_SHELL_ROOT/oh-my-zsh.sh"
  printf '# Preserve this exact file.\nplugins=(git)\n' > "$HOME/.zshrc"
  cp "$HOME/.zshrc" "$TEST_TEMP_DIR/zshrc.before"

  ln -s "$INSTALLER_ZSH" "$INSTALLER_PATH/zsh"
  ln -s "$INSTALLER_PYTHON" "$INSTALLER_PATH/python3"
  : > "$INSTALLER_CALLS"
  local forbidden_command
  for forbidden_command in git curl wget sudo apt apt-get dnf brew; do
    cat > "$INSTALLER_PATH/$forbidden_command" <<'SH'
#!/bin/sh
printf '%s\n' "$0 $*" >> "$ZDX_INSTALLER_FORBIDDEN_CALLS"
exit 97
SH
    chmod +x "$INSTALLER_PATH/$forbidden_command"
  done
}

teardown() {
  cleanup_sandbox
}

_installer_exec() {
  local -a launcher=("$INSTALLER_BASH")
  if [[ "$INSTALLER_BASH" == "$INSTALLER_ZSH" ]]; then
    launcher+=(-f)
  fi
  local -a installer_environment=(
    "HOME=$INSTALLER_HOME" "PATH=$INSTALLER_PATH" "LC_ALL=C" "TERM=dumb"
    "ZDOTDIR=$INSTALLER_ZDOTDIR"
    "CDPATH=${INSTALLER_CDPATH-}"
    "_ZDX_INSTALL_SOURCED=${INSTALLER_INHERITED_GUARD-}"
    "ZDX_INSTALLER_FORBIDDEN_CALLS=$INSTALLER_CALLS"
  )
  if [[ "$INSTALLER_SEND_ZSH" == 1 ]]; then
    installer_environment+=("ZSH=$INSTALLER_SHELL_ROOT")
  fi
  if [[ "$INSTALLER_SEND_CUSTOM" == 1 ]]; then
    installer_environment+=("ZSH_CUSTOM=$INSTALLER_CUSTOM")
  fi
  "$INSTALLER_ENV" -i "${installer_environment[@]}" \
    "${launcher[@]}" "$INSTALLER_SCRIPT" "$@" \
    </dev/null > "$INSTALLER_STDOUT" 2> "$INSTALLER_STDERR"
}

_installer_with_umask() (
  umask "$1"
  shift
  _installer_exec "$@"
)

_installer_no_publication() {
  [ ! -e "$INSTALLER_CUSTOM/plugins/zdx-suite" ]
  [ ! -L "$INSTALLER_CUSTOM/plugins/zdx-suite" ]
  [ ! -e "$INSTALLER_HOME/.config/zdx/config.zsh" ]
  [ ! -L "$INSTALLER_HOME/.config/zdx/config.zsh" ]
  [ ! -s "$INSTALLER_CALLS" ]
}

_installer_stderr_only() {
  [ ! -s "$INSTALLER_STDOUT" ]
  [ -s "$INSTALLER_STDERR" ]
  [ ! -s "$INSTALLER_CALLS" ]
}

_installer_interactive_exec() {
  "$INSTALLER_PYTHON" -I - "$INSTALLER_BASH" "$INSTALLER_SCRIPT" \
    "$INSTALLER_HOME" "$INSTALLER_PATH" "$INSTALLER_SHELL_ROOT" \
    "$INSTALLER_CUSTOM" "$INSTALLER_ZDOTDIR" "$INSTALLER_CALLS" \
    "$TEST_TEMP_DIR/installer.pty" "$1" <<'PY'
import errno
import os
import pathlib
import pty
import select
import signal
import sys
import time

shell, script, home, search_path, framework, custom, dotdir, calls, log, action = sys.argv[1:]
environment = {
    'HOME': home, 'PATH': search_path, 'ZSH': framework, 'ZSH_CUSTOM': custom,
    'ZDOTDIR': dotdir, 'LC_ALL': 'C', 'TERM': 'dumb',
    'ZDX_INSTALLER_FORBIDDEN_CALLS': calls,
}
child, terminal = pty.fork()
if child == 0:
    os.execve(shell, [shell, script], environment)
captured = bytearray()
answered = False
wait_status = None
deadline = time.monotonic() + 10
try:
    while time.monotonic() < deadline:
        if select.select([terminal], [], [], 0.05)[0]:
            try:
                chunk = os.read(terminal, 65536)
            except OSError as error:
                if error.errno != errno.EIO:
                    raise
                chunk = b''
            captured.extend(chunk)
        if action in ('probe-int', 'probe-term') and not answered:
            if (pathlib.Path(home) / 'probe.pid').is_file():
                os.kill(child, signal.SIGINT if action == 'probe-int' else signal.SIGTERM)
                answered = True
        if b'[y/N]' in captured and not answered:
            if action == 'config-race':
                config_directory = pathlib.Path(home) / '.config/zdx'
                config_directory.mkdir(mode=0o700, parents=True)
                config_file = config_directory / 'config.zsh'
                descriptor = os.open(config_file, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
                with os.fdopen(descriptor, 'w') as stream:
                    stream.write('# Published independently during confirmation.\n')
            elif action == 'module-race':
                module = pathlib.Path(script).parents[1] / 'functions/dev/dev-state.zsh'
                with module.open('a') as stream:
                    stream.write('# Change after preview.\n')
            elif action == 'compiled-race':
                companion = pathlib.Path(script).parents[1] / 'functions/sys-menu.zsh.zwc'
                companion.write_bytes(b'new compiled file')
            os.write(terminal, b'n' if action == 'decline' else b'y')
            answered = True
        finished, observed = os.waitpid(child, os.WNOHANG)
        if finished:
            wait_status = observed
            break
    if wait_status is None:
        os.killpg(child, signal.SIGKILL)
        _, wait_status = os.waitpid(child, 0)
        raise RuntimeError('installer confirmation exceeded the bounded PTY deadline')
finally:
    os.close(terminal)
    pathlib.Path(log).write_bytes(captured)
if not answered:
    raise RuntimeError('installer never displayed its confirmation prompt')
if os.WIFSIGNALED(wait_status):
    sys.exit(128 + os.WTERMSIG(wait_status))
sys.exit(os.WEXITSTATUS(wait_status))
PY
}

@test "installer: direct Zsh help needs no Python and writes UI only to stderr" {
  rm "$INSTALLER_PATH/zsh" "$INSTALLER_PATH/python3"
  INSTALLER_BASH="$INSTALLER_ZSH"
  INSTALLER_SCRIPT="$INSTALLER_SOURCE/scripts/install.zsh"
  run _installer_exec --help
  [ "$status" -eq 0 ]
  _installer_stderr_only
  _installer_no_publication
  grep -Fq -- '--dry-run' "$INSTALLER_STDERR"
  grep -Fq -- '--yes' "$INSTALLER_STDERR"
}

@test "installer: Bash help needs neither Zsh nor Python and does not write files" {
  rm "$INSTALLER_PATH/zsh" "$INSTALLER_PATH/python3"
  run _installer_exec --help
  [ "$status" -eq 0 ]
  _installer_stderr_only
  _installer_no_publication
}

@test "installer: invalid grammar returns 2 before dependency probes or writes" {
  rm "$INSTALLER_PATH/zsh" "$INSTALLER_PATH/python3"
  local invalid_argument
  for invalid_argument in --unknown update -- ''; do
    run _installer_exec "$invalid_argument"
    [ "$status" -eq 2 ]
    _installer_stderr_only
    _installer_no_publication
  done
  run _installer_exec --help --yes
  [ "$status" -eq 2 ]
  run _installer_exec --dry-run --unexpected
  [ "$status" -eq 2 ]
  _installer_no_publication
}

@test "installer: missing Zsh fails before any publication" {
  rm "$INSTALLER_PATH/zsh"
  run _installer_exec --yes
  [ "$status" -eq 1 ]
  _installer_stderr_only
  _installer_no_publication
}

@test "installer: missing Python fails before dry-run or installation writes" {
  rm "$INSTALLER_PATH/python3"
  run _installer_exec --dry-run
  [ "$status" -eq 1 ]
  _installer_no_publication
  run _installer_exec --yes
  [ "$status" -eq 1 ]
  _installer_stderr_only
  _installer_no_publication
}

@test "installer: a python3 that does not run is diagnosed before planning" {
  rm "$INSTALLER_PATH/python3"
  cat > "$INSTALLER_PATH/python3" <<'SH'
#!/bin/sh
printf '%s\n' 'xcrun: error: invalid active developer path (/Library/Developer/CommandLineTools)' >&2
exit 1
SH
  chmod +x "$INSTALLER_PATH/python3"
  run _installer_exec --dry-run
  [ "$status" -eq 1 ]
  _installer_stderr_only
  _installer_no_publication
  grep -Fq 'did not run as Python 3 (status 1)' "$INSTALLER_STDERR"
  run grep -Fq 'validated local integration plan' "$INSTALLER_STDERR"
  [ "$status" -eq 1 ]
}

@test "installer: a Python older than 3.8 is refused before planning" {
  rm "$INSTALLER_PATH/python3"
  cat > "$INSTALLER_PATH/python3" <<'SH'
#!/bin/sh
if [ "$1" = -I ] && [ "$2" = -S ] && [ "$3" = -B ] && [ "$4" = -c ]; then
  printf '3.7\n'
  exit 0
fi
printf 'unexpected helper invocation\n' >&2
exit 99
SH
  chmod +x "$INSTALLER_PATH/python3"
  run _installer_exec --yes
  [ "$status" -eq 1 ]
  _installer_stderr_only
  _installer_no_publication
  grep -Fq 'Python 3.8 or newer is required' "$INSTALLER_STDERR"
  grep -Fq 'reports Python 3.7' "$INSTALLER_STDERR"
  run grep -Fq 'unexpected helper invocation' "$INSTALLER_STDERR"
  [ "$status" -eq 1 ]
}

@test "installer: the first working Python on PATH is used for planning and publication" {
  local old="$TEST_TEMP_DIR/old" broken="$TEST_TEMP_DIR/broken" last="$TEST_TEMP_DIR/last"
  mkdir "$old" "$broken" "$last"
  printf '#!/bin/sh\nprintf "3.7\\n"\n' > "$old/python3"
  printf '#!/bin/sh\nexit 42\n' > "$broken/python3"
  printf '#!/bin/sh\necho unexpected >> "$ZDX_INSTALLER_FORBIDDEN_CALLS"\n' > "$last/python3"
  chmod -- 700 "$old/python3" "$broken/python3" "$last/python3"
  INSTALLER_PATH="$old:$broken:$INSTALLER_PATH:$last"
  run _installer_exec --yes
  [ "$status" -eq 0 ]
  [ -L "$INSTALLER_CUSTOM/plugins/zdx-suite" ]
  [ -f "$HOME/.config/zdx/config.zsh" ]
  _installer_stderr_only
}

@test "installer: a Python probe interruption never falls through to a second candidate" {
  local first="$TEST_TEMP_DIR/first" code
  mkdir "$first"
  INSTALLER_PATH="$first:$INSTALLER_PATH"
  for code in 130 143; do
    printf '#!/bin/sh\nexit %s\n' "$code" > "$first/python3"
    chmod -- 700 "$first/python3"
    run _installer_exec --yes
    [ "$status" -eq "$code" ]
    _installer_no_publication
  done
}

@test "installer: interrupting a running version probe stops and reaps the child" {
  rm "$INSTALLER_PATH/python3"
  cat > "$INSTALLER_PATH/python3" <<'SH'
#!/bin/sh
printf '%s\n' "$$" > "$HOME/probe.pid"
exec /bin/sleep 8
SH
  chmod -- 700 "$INSTALLER_PATH/python3"
  local action
  for action in probe-int probe-term; do
    run _installer_interactive_exec "$action"
    if [[ "$action" == probe-int ]]; then
      [ "$status" -eq 130 ]
    else
      [ "$status" -eq 143 ]
    fi
    [ -s "$HOME/probe.pid" ]
    run kill -0 "$(cat "$HOME/probe.pid")"
    [ "$status" -ne 0 ]
    rm "$HOME/probe.pid"
    _installer_no_publication
  done
}

@test "installer: on WSL a Python link to a Windows executable is skipped without a probe" {
  local first="$TEST_TEMP_DIR/first"
  mkdir "$first"
  printf '#!/bin/sh\necho unexpected >> "$ZDX_INSTALLER_FORBIDDEN_CALLS"\n' > "$first/windows.EXE"
  chmod -- 700 "$first/windows.EXE"
  ln -s windows.EXE "$first/python3"
  run "$INSTALLER_ENV" -i "HOME=$HOME" "PATH=$first:$INSTALLER_PATH" WSL_DISTRO_NAME=sandbox \
    "ZDX_INSTALLER_FORBIDDEN_CALLS=$INSTALLER_CALLS" "$INSTALLER_ZSH" -f -c '
      emulate -R zsh
      OSTYPE=linux-gnu
      source "$1" || exit 91
      _zdx_install_main --dry-run
    ' _ "$INSTALLER_SOURCE/scripts/install.zsh"
  [ "$status" -eq 0 ]
  [[ "$output" == *'validated local integration plan'* ]]
  _installer_no_publication
}

@test "installer: version probes have a deadline even if the child closes stdout" {
  rm "$INSTALLER_PATH/python3"
  cat > "$INSTALLER_PATH/python3" <<'SH'
#!/bin/sh
printf '%s\n' "$$" > "$HOME/probe.pid"
exec 1>&-
exec /bin/sleep 8
SH
  chmod -- 700 "$INSTALLER_PATH/python3"
  run _installer_exec --dry-run
  [ "$status" -eq 1 ]
  grep -Fq 'status 124' "$INSTALLER_STDERR"
  [ -s "$HOME/probe.pid" ]
  run kill -0 "$(cat "$HOME/probe.pid")"
  [ "$status" -ne 0 ]
  _installer_stderr_only
  _installer_no_publication
}

@test "installer: oversized probe output is refused before planning" {
  rm "$INSTALLER_PATH/python3"
  cat > "$INSTALLER_PATH/python3" <<'SH'
#!/bin/sh
printf '3.11\n'
printf '%05000d' 0 | /usr/bin/tr 0 '\n'
SH
  chmod -- 700 "$INSTALLER_PATH/python3"
  run _installer_exec --dry-run
  [ "$status" -eq 1 ]
  grep -Fq 'did not run as Python 3' "$INSTALLER_STDERR"
  _installer_stderr_only
  _installer_no_publication
}

@test "installer: macOS recognizes a linked Python placeholder and propagates CLT probe signals" {
  ln -s /usr/bin/python3 "$INSTALLER_PATH/linked-python"
  local code
  for code in 1 130 143; do
    printf '#!/bin/sh\nexit %s\n' "$code" > "$INSTALLER_PATH/xcode-select"
    chmod -- 700 "$INSTALLER_PATH/xcode-select"
    run "$INSTALLER_ZSH" -f -c '
      emulate -R zsh
      source "$1" || exit 90
      PATH="$2"
      OSTYPE=darwin23.0
      _zdx_install_python_placeholder "$2/linked-python"
    ' _ "$INSTALLER_SOURCE/scripts/install.zsh" "$INSTALLER_PATH"
    if [[ "$code" == 1 ]]; then
      [ "$status" -eq 0 ]
    else
      [ "$status" -eq "$code" ]
    fi
  done
}

@test "installer: macOS bounds xcode-select without running the placeholder" {
  printf '#!/bin/sh\nexec /bin/sleep 8\n' > "$INSTALLER_PATH/xcode-select"
  chmod -- 700 "$INSTALLER_PATH/xcode-select"
  run "$INSTALLER_ZSH" -f -c '
    emulate -R zsh
    source "$1" || exit 90
    PATH="$2"
    OSTYPE=darwin23.0
    _zdx_install_python_placeholder /usr/bin/python3
  ' _ "$INSTALLER_SOURCE/scripts/install.zsh" "$INSTALLER_PATH"
  [ "$status" -eq 124 ]
  _installer_no_publication
}

@test "installer: the macOS python3 placeholder is reported without running it" {
  local mock_bin="$TEST_TEMP_DIR/xcode-bin"
  mkdir -p "$mock_bin" "$TEST_TEMP_DIR/CommandLineTools"
  printf '#!/bin/sh\nexit 2\n' > "$mock_bin/xcode-select"
  chmod +x "$mock_bin/xcode-select"
  run "$INSTALLER_ZSH" -f -c '
    emulate -R zsh
    source "$1" || exit 90
    PATH="$2:$PATH"
    OSTYPE=darwin23.0
    _zdx_install_python_placeholder /usr/bin/python3 && print -r -- placeholder
    _zdx_install_python_placeholder /opt/homebrew/bin/python3 \
      || print -r -- homebrew-real
    _zdx_install_python_ready /usr/bin/python3
    print -r -- "ready=$?"
    OSTYPE=linux-gnu
    _zdx_install_python_placeholder /usr/bin/python3 || print -r -- linux-real
  ' _ "$TEST_SUITE_ROOT/scripts/install.zsh" "$mock_bin"
  [ "$status" -eq 0 ]
  [[ "$output" == *$'placeholder\nhomebrew-real\n'* ]]
  [[ "$output" == *"is the Apple Command Line Tools placeholder, not Python."* ]]
  [[ "$output" == *"xcode-select --install"* ]]
  [[ "$output" == *$'ready=1\nlinux-real' ]]

  printf '#!/bin/sh\nprintf "%%s\\n" "%s"\n' "$TEST_TEMP_DIR/CommandLineTools" \
    > "$mock_bin/xcode-select"
  run "$INSTALLER_ZSH" -f -c '
    emulate -R zsh
    source "$1" || exit 90
    PATH="$2:$PATH"
    OSTYPE=darwin23.0
    _zdx_install_python_placeholder /usr/bin/python3 || print -r -- tools-installed
  ' _ "$TEST_SUITE_ROOT/scripts/install.zsh" "$mock_bin"
  [ "$status" -eq 0 ]
  [ "$output" = tools-installed ]
}

@test "installer: redirected input requires explicit yes before creating parents" {
  run _installer_exec
  [ "$status" -eq 1 ]
  _installer_stderr_only
  _installer_no_publication
  [ ! -e "$INSTALLER_CUSTOM" ]
  [ ! -e "$HOME/.config" ]
  cmp "$HOME/.zshrc" "$TEST_TEMP_DIR/zshrc.before"
}

@test "installer: dry-run describes the local plan without creating parents" {
  run _installer_exec --dry-run
  [ "$status" -eq 0 ]
  _installer_stderr_only
  _installer_no_publication
  [ ! -e "$INSTALLER_CUSTOM" ]
  [ ! -e "$HOME/.config" ]
  cmp "$HOME/.zshrc" "$TEST_TEMP_DIR/zshrc.before"
  grep -Fq "$INSTALLER_SOURCE" "$INSTALLER_STDERR"
}

@test "installer: exported CDPATH cannot redirect a relative launcher or pollute its output" {
  cd "$INSTALLER_SOURCE" || return 1
  INSTALLER_SCRIPT=scripts/install.sh
  INSTALLER_CDPATH="$INSTALLER_SOURCE"
  run _installer_exec --dry-run
  [ "$status" -eq 0 ]
  grep -Fq "Checkout: $INSTALLER_SOURCE" "$INSTALLER_STDERR"
  _installer_stderr_only
  _installer_no_publication
}

@test "installer: an inherited source guard cannot make an incomplete checkout report success" {
  INSTALLER_INHERITED_GUARD=1
  rm "$INSTALLER_SOURCE/functions/dev-menu.zsh"
  run _installer_exec --yes
  [ "$status" -eq 1 ]
  grep -Fq 'functions/dev-menu.zsh' "$INSTALLER_STDERR"
  _installer_stderr_only
  _installer_no_publication
}

@test "installer: edits and new compiled modules during confirmation invalidate the preview" {
  local change
  for change in module-race compiled-race; do
    run _installer_interactive_exec "$change"
    [ "$status" -eq 1 ]
    grep -Fq 'review a new --dry-run' "$TEST_TEMP_DIR/installer.pty"
    _installer_no_publication
  done
}

@test "installer: declining a real terminal confirmation succeeds without writes" {
  run _installer_interactive_exec decline
  [ "$status" -eq 0 ]
  _installer_no_publication
  [ ! -e "$INSTALLER_CUSTOM" ]
  [ ! -e "$HOME/.config" ]
  cmp "$HOME/.zshrc" "$TEST_TEMP_DIR/zshrc.before"
}

@test "installer: config published during confirmation is never overwritten" {
  run _installer_interactive_exec config-race
  [ "$status" -eq 1 ]
  [ "$(cat "$HOME/.config/zdx/config.zsh")" = '# Published independently during confirmation.' ]
  [ ! -e "$INSTALLER_CUSTOM/plugins/zdx-suite" ]
  [ ! -L "$INSTALLER_CUSTOM/plugins/zdx-suite" ]
  [ ! -s "$INSTALLER_CALLS" ]
}

@test "installer: local installation needs no Git and preserves shell startup bytes" {
  run _installer_exec --yes
  [ "$status" -eq 0 ]
  _installer_stderr_only
  [ -L "$INSTALLER_CUSTOM/plugins/zdx-suite" ]
  [ "$(readlink "$INSTALLER_CUSTOM/plugins/zdx-suite")" = "$INSTALLER_SOURCE" ]
  cmp "$INSTALLER_SOURCE/.config/zdx/config.zsh.example" \
    "$HOME/.config/zdx/config.zsh"
  cmp "$HOME/.zshrc" "$TEST_TEMP_DIR/zshrc.before"
  run "$INSTALLER_PYTHON" -I - "$HOME/.config/zdx" <<'PY'
import pathlib
import stat
import sys

directory = pathlib.Path(sys.argv[1])
assert stat.S_IMODE(directory.stat().st_mode) == 0o700
assert stat.S_IMODE((directory / 'config.zsh').stat().st_mode) == 0o600
PY
  [ "$status" -eq 0 ]
}

@test "installer: the published plugin loads both suites and binds all three completions" {
  run _installer_exec --yes
  [ "$status" -eq 0 ]
  run "$INSTALLER_ENV" -i "HOME=$HOME" "PATH=$INSTALLER_PATH" ZDX_EAGER_LOAD=1 \
    "ZDX_INSTALLER_FORBIDDEN_CALLS=$INSTALLER_CALLS" "$INSTALLER_ZSH" -f -c '
      emulate -R zsh
      local -a registered=()
      compdef() { registered+=("$1"); }
      builtin source "$1" || exit 91
      [[ "${(j: :)registered}" == "_dev-menu _sys-menu _zdx-menu" ]] || exit 92
      zdx --help || exit 93
      zdx dev --help || exit 94
      zdx sys --help
    ' _ "$INSTALLER_CUSTOM/plugins/zdx-suite/zdx-suite.plugin.zsh"
  [ "$status" -eq 0 ]
  [[ "$output" == *dev-menu* ]]
  [[ "$output" == *sys-menu* ]]
  [ ! -s "$INSTALLER_CALLS" ]
}

@test "installer: permissive and restrictive caller umasks still create usable private files" {
  local caller_mask
  for caller_mask in 000 0777; do
    INSTALLER_HOME="$HOME/umask-$caller_mask"
    INSTALLER_CUSTOM="$INSTALLER_HOME/custom"
    mkdir -m 700 "$INSTALLER_HOME"
    run _installer_with_umask "$caller_mask" --yes
    [ "$status" -eq 0 ]
    _installer_stderr_only
    run "$INSTALLER_PYTHON" -I - "$INSTALLER_HOME" <<'PY'
import pathlib
import stat
import sys

home = pathlib.Path(sys.argv[1])
for relative in ('.config', '.config/zdx', 'custom', 'custom/plugins'):
    assert stat.S_IMODE((home / relative).stat().st_mode) == 0o700
config = home / '.config/zdx/config.zsh'
assert stat.S_IMODE(config.stat().st_mode) == 0o600
assert config.read_bytes()
assert (home / 'custom/plugins/zdx-suite').is_symlink()
PY
    [ "$status" -eq 0 ]
  done
}

@test "installer: a second installation preserves the existing link and private config" {
  run _installer_exec --yes
  [ "$status" -eq 0 ]
  printf '# Keep user configuration.\n' > "$HOME/.config/zdx/config.zsh"
  local before
  before=$("$INSTALLER_PYTHON" -I -c \
    'import os,sys; print(os.lstat(sys.argv[1]).st_ino, os.stat(sys.argv[2]).st_ino)' \
    "$INSTALLER_CUSTOM/plugins/zdx-suite" "$HOME/.config/zdx/config.zsh")
  run _installer_exec --yes
  [ "$status" -eq 0 ]
  [ "$(cat "$HOME/.config/zdx/config.zsh")" = '# Keep user configuration.' ]
  [ "$("$INSTALLER_PYTHON" -I -c \
    'import os,sys; print(os.lstat(sys.argv[1]).st_ino, os.stat(sys.argv[2]).st_ino)' \
    "$INSTALLER_CUSTOM/plugins/zdx-suite" "$HOME/.config/zdx/config.zsh")" = "$before" ]
  _installer_stderr_only
}

@test "installer: running from the installed checkout never replaces or deletes itself" {
  mkdir -p "$INSTALLER_CUSTOM/plugins"
  mv "$INSTALLER_SOURCE" "$INSTALLER_CUSTOM/plugins/zdx-suite"
  INSTALLER_SOURCE="$INSTALLER_CUSTOM/plugins/zdx-suite"
  INSTALLER_SCRIPT="$INSTALLER_SOURCE/scripts/install.sh"
  run _installer_exec --yes
  [ "$status" -eq 0 ]
  [ -d "$INSTALLER_SOURCE" ]
  [ ! -L "$INSTALLER_SOURCE" ]
  cmp "$TEST_SUITE_ROOT/scripts/install.zsh" "$INSTALLER_SOURCE/scripts/install.zsh"
  cmp "$TEST_SUITE_ROOT/functions.zsh" "$INSTALLER_SOURCE/functions.zsh"
  [ -f "$HOME/.config/zdx/config.zsh" ]
  _installer_stderr_only
}

@test "installer: an existing plugin directory is preserved and blocks config creation" {
  mkdir -p "$INSTALLER_CUSTOM/plugins/zdx-suite"
  printf 'valuable content\n' > "$INSTALLER_CUSTOM/plugins/zdx-suite/keep"
  run _installer_exec --yes
  [ "$status" -eq 1 ]
  [ "$(cat "$INSTALLER_CUSTOM/plugins/zdx-suite/keep")" = 'valuable content' ]
  [ ! -L "$INSTALLER_CUSTOM/plugins/zdx-suite" ]
  [ ! -e "$HOME/.config" ]
  _installer_stderr_only
}

@test "installer: an existing plugin file is never removed" {
  mkdir -p "$INSTALLER_CUSTOM/plugins"
  printf 'valuable file\n' > "$INSTALLER_CUSTOM/plugins/zdx-suite"
  run _installer_exec --yes
  [ "$status" -eq 1 ]
  [ "$(cat "$INSTALLER_CUSTOM/plugins/zdx-suite")" = 'valuable file' ]
  [ ! -e "$HOME/.config" ]
  _installer_stderr_only
}

@test "installer: a foreign plugin symlink is preserved with its destination" {
  mkdir -p "$INSTALLER_CUSTOM/plugins" "$TEST_TEMP_DIR/other-checkout"
  printf 'valuable content\n' > "$TEST_TEMP_DIR/other-checkout/keep"
  ln -s "$TEST_TEMP_DIR/other-checkout" "$INSTALLER_CUSTOM/plugins/zdx-suite"
  run _installer_exec --yes
  [ "$status" -eq 1 ]
  [ "$(readlink "$INSTALLER_CUSTOM/plugins/zdx-suite")" = "$TEST_TEMP_DIR/other-checkout" ]
  [ "$(cat "$TEST_TEMP_DIR/other-checkout/keep")" = 'valuable content' ]
  [ ! -e "$HOME/.config" ]
  _installer_stderr_only
}

@test "installer: a dangling plugin symlink is preserved" {
  mkdir -p "$INSTALLER_CUSTOM/plugins"
  ln -s "$TEST_TEMP_DIR/absent-checkout" "$INSTALLER_CUSTOM/plugins/zdx-suite"
  run _installer_exec --yes
  [ "$status" -eq 1 ]
  [ "$(readlink "$INSTALLER_CUSTOM/plugins/zdx-suite")" = "$TEST_TEMP_DIR/absent-checkout" ]
  [ ! -e "$HOME/.config" ]
  _installer_stderr_only
}

@test "installer: a plugin link through a regular file cannot stand in for the checkout" {
  local target="$INSTALLER_CUSTOM/plugins/zdx-suite"
  mkdir -p "$INSTALLER_CUSTOM/plugins"
  ln -s "$INSTALLER_SOURCE/functions.zsh/.." "$target"
  run _installer_exec --yes
  [ "$status" -eq 1 ]
  [ "$(readlink "$target")" = "$INSTALLER_SOURCE/functions.zsh/.." ]
  [ ! -e "$HOME/.config" ]
  _installer_stderr_only
}

@test "installer: an owned relative link that reaches the checkout is preserved" {
  local target="$INSTALLER_CUSTOM/plugins/zdx-suite"
  mkdir -p "$INSTALLER_CUSTOM/plugins"
  ln -s "../../../../reviewed checkout" "$target"
  [ "$target" -ef "$INSTALLER_SOURCE" ]
  run _installer_exec --yes
  [ "$status" -eq 0 ]
  [ "$(readlink "$target")" = "../../../../reviewed checkout" ]
  _installer_stderr_only
}

@test "installer: creation checks the nearest existing plugin and config parents during preview" {
  [[ "$EUID" != 0 ]] || skip "Root bypasses discretionary access checks"
  local parent
  for parent in "$INSTALLER_CUSTOM" "$INSTALLER_CUSTOM/plugins" "$HOME/.config" "$HOME/.config/zdx"; do
    mkdir -p "$parent"
    chmod -- 500 "$parent"
    run _installer_exec --dry-run
    [ "$status" -eq 1 ]
    grep -Fq "$parent" "$INSTALLER_STDERR"
    run _installer_exec --yes
    [ "$status" -eq 1 ]
    _installer_no_publication
    chmod -- 700 "$parent"
  done
}

@test "installer: a preview accepts exactly the parents that publication can use" {
  [[ "$EUID" != 0 ]] || skip "Root bypasses discretionary access checks"
  # Creating a name needs write and search access, not permission to list.
  mkdir -p "$INSTALLER_CUSTOM/plugins"
  chmod -- 300 "$INSTALLER_CUSTOM/plugins"
  chmod -- 711 "$INSTALLER_CUSTOM"
  run _installer_exec --dry-run
  local preview_status="$status"
  run _installer_exec --yes
  chmod -- 700 "$INSTALLER_CUSTOM/plugins" "$INSTALLER_CUSTOM"
  [ "$status" -eq "$preview_status" ]
  if [[ "$OSTYPE" == linux* ]]; then
    [ "$status" -eq 0 ]
    [ -L "$INSTALLER_CUSTOM/plugins/zdx-suite" ]
  else
    [ "$status" -eq 1 ]
    grep -Fq 'publication needs read and search access' "$INSTALLER_STDERR"
    _installer_no_publication
  fi
}

@test "installer: without search-only descriptors a preview refuses a directory it cannot read" {
  [[ "$EUID" != 0 ]] || skip "Root bypasses discretionary access checks"
  # macOS has no O_PATH, so publication opens every directory for reading.
  perl -pi -e 's/^_SEARCH_ONLY = .*/_SEARCH_ONLY = 0/' "$INSTALLER_SOURCE/scripts/install_fs.py"
  local search_only
  mkdir -p "$INSTALLER_CUSTOM/plugins" "$HOME/.config/zdx"
  for search_only in "$INSTALLER_CUSTOM" "$HOME/.config"; do
    chmod -- 100 "$search_only"
    run _installer_exec --dry-run
    [ "$status" -eq 1 ]
    grep -Fq "publication needs read and search access to: $search_only" "$INSTALLER_STDERR"
    run _installer_exec --yes
    chmod -- 700 "$search_only"
    [ "$status" -eq 1 ]
    _installer_no_publication
  done
  run _installer_exec --yes
  [ "$status" -eq 0 ]
}

@test "installer: unchanged publication parents do not need write access" {
  run _installer_exec --yes
  [ "$status" -eq 0 ]
  chmod -- 500 "$INSTALLER_CUSTOM/plugins" "$HOME/.config/zdx"
  run _installer_exec --yes
  [ "$status" -eq 0 ]
  grep -Fq 'Plugin: preserve' "$INSTALLER_STDERR"
  grep -Fq 'Config: preserve' "$INSTALLER_STDERR"
}

@test "installer: custom plugin directories cannot occupy config or compiled module names" {
  local reserved
  for reserved in "$HOME/.config/zdx/config.zsh" "$HOME/.config/zdx/config.zsh.zwc" \
      "$INSTALLER_SOURCE/functions/sys-menu.zsh.zwc"; do
    INSTALLER_CUSTOM="$reserved/nested"
    run _installer_exec --dry-run
    [ "$status" -eq 1 ]
    grep -Fq "$reserved" "$INSTALLER_STDERR"
    run _installer_exec --yes
    [ "$status" -eq 1 ]
    [ ! -e "$reserved" ]
    [ ! -e "$HOME/.config" ]
    _installer_no_publication
  done
}

@test "installer: custom plugin directories cannot occupy a file that the user creates later" {
  # This profile directory has no startup file yet.
  INSTALLER_ZDOTDIR="$HOME/profile"
  mkdir "$INSTALLER_ZDOTDIR"
  local reserved option
  for reserved in "$HOME/.config/zdx/overrides.zsh" "$HOME/.config/zdx/overrides.zsh.zwc" \
      "$INSTALLER_ZDOTDIR/.zshrc"; do
    INSTALLER_CUSTOM="$reserved"
    for option in --dry-run --yes; do
      run _installer_exec "$option"
      [ "$status" -eq 1 ]
      grep -Fq "would replace a file path: $reserved" "$INSTALLER_STDERR"
      [ ! -e "$reserved" ]
    done
  done
}

@test "installer: a config other users can modify fails before publishing a plugin link" {
  mkdir -p "$HOME/.config/zdx"
  printf '# Preserve permissions and contents.\n' > "$HOME/.config/zdx/config.zsh"
  chmod 602 "$HOME/.config/zdx/config.zsh"
  run _installer_exec --yes
  [ "$status" -eq 1 ]
  [ ! -e "$INSTALLER_CUSTOM" ]
  grep -Fq "other users can modify $HOME/.config/zdx/config.zsh; restrict it with: chmod -- 600 $HOME/.config/zdx/config.zsh" \
    "$INSTALLER_STDERR"
  [ "$(cat "$HOME/.config/zdx/config.zsh")" = '# Preserve permissions and contents.' ]
  run "$INSTALLER_PYTHON" -I -c \
    'import os,stat,sys; assert stat.S_IMODE(os.stat(sys.argv[1]).st_mode) == 0o602' \
    "$HOME/.config/zdx/config.zsh"
  [ "$status" -eq 0 ]
}

@test "installer: a config other users can read is preserved with a chmod hint" {
  mkdir -p "$HOME/.config/zdx"
  printf '# Readable by others.\n' > "$HOME/.config/zdx/config.zsh"
  chmod 644 "$HOME/.config/zdx/config.zsh"
  run _installer_exec --yes
  [ "$status" -eq 0 ]
  [ -L "$INSTALLER_CUSTOM/plugins/zdx-suite" ]
  grep -Fq "Warning: other users can read $HOME/.config/zdx/config.zsh; restrict it with: chmod -- 600 $HOME/.config/zdx/config.zsh" \
    "$INSTALLER_STDERR"
  [ "$(cat "$HOME/.config/zdx/config.zsh")" = '# Readable by others.' ]
  run "$INSTALLER_PYTHON" -I -c \
    'import os,stat,sys; assert stat.S_IMODE(os.stat(sys.argv[1]).st_mode) == 0o644' \
    "$HOME/.config/zdx/config.zsh"
  [ "$status" -eq 0 ]
}

@test "installer: existing read-only private config and safe directory modes are preserved" {
  mkdir -p "$HOME/.config/zdx"
  chmod 755 "$HOME/.config/zdx"
  printf '# User-owned private config.\n' > "$HOME/.config/zdx/config.zsh"
  chmod 400 "$HOME/.config/zdx/config.zsh"
  run _installer_exec --yes
  [ "$status" -eq 0 ]
  [ "$(cat "$HOME/.config/zdx/config.zsh")" = '# User-owned private config.' ]
  run "$INSTALLER_PYTHON" -I - "$HOME/.config/zdx" <<'PY'
import os
import stat
import sys

assert stat.S_IMODE(os.stat(sys.argv[1]).st_mode) == 0o755
assert stat.S_IMODE(os.stat(sys.argv[1] + '/config.zsh').st_mode) == 0o400
PY
  [ "$status" -eq 0 ]
}

@test "installer: config symlinks are refused without touching their destination" {
  mkdir -p "$HOME/.config/zdx"
  printf '# Victim remains intact.\n' > "$TEST_TEMP_DIR/victim"
  chmod 600 "$TEST_TEMP_DIR/victim"
  ln -s "$TEST_TEMP_DIR/victim" "$HOME/.config/zdx/config.zsh"
  run _installer_exec --yes
  [ "$status" -eq 1 ]
  [ ! -e "$INSTALLER_CUSTOM" ]
  [ -L "$HOME/.config/zdx/config.zsh" ]
  [ "$(cat "$TEST_TEMP_DIR/victim")" = '# Victim remains intact.' ]
  _installer_stderr_only
}

@test "installer: dangling config symlinks are refused without creating their destination" {
  mkdir -p "$HOME/.config/zdx"
  ln -s "$TEST_TEMP_DIR/absent-config" "$HOME/.config/zdx/config.zsh"
  run _installer_exec --yes
  [ "$status" -eq 1 ]
  [ ! -e "$INSTALLER_CUSTOM" ]
  [ ! -e "$TEST_TEMP_DIR/absent-config" ]
  [ -L "$HOME/.config/zdx/config.zsh" ]
  _installer_stderr_only
}

@test "installer: hardlinked config files are refused without chmod or replacement" {
  mkdir -p "$HOME/.config/zdx"
  printf '# Shared inode remains intact.\n' > "$TEST_TEMP_DIR/victim"
  chmod 600 "$TEST_TEMP_DIR/victim"
  ln "$TEST_TEMP_DIR/victim" "$HOME/.config/zdx/config.zsh"
  run _installer_exec --yes
  [ "$status" -eq 1 ]
  [ ! -e "$INSTALLER_CUSTOM" ]
  [ "$(cat "$TEST_TEMP_DIR/victim")" = '# Shared inode remains intact.' ]
  [ "$TEST_TEMP_DIR/victim" -ef "$HOME/.config/zdx/config.zsh" ]
  _installer_stderr_only
}

@test "installer: special config files are rejected without opening a FIFO" {
  mkdir -p "$HOME/.config/zdx"
  mkfifo "$HOME/.config/zdx/config.zsh"
  run _installer_exec --yes
  [ "$status" -eq 1 ]
  [ ! -e "$INSTALLER_CUSTOM" ]
  [ -p "$HOME/.config/zdx/config.zsh" ]
  _installer_stderr_only
}

@test "installer: config-directory symlinks cannot redirect or chmod writes" {
  mkdir -p "$HOME/.config" "$TEST_TEMP_DIR/victim-directory"
  chmod 755 "$TEST_TEMP_DIR/victim-directory"
  ln -s "$TEST_TEMP_DIR/victim-directory" "$HOME/.config/zdx"
  run _installer_exec --yes
  [ "$status" -eq 1 ]
  [ ! -e "$INSTALLER_CUSTOM" ]
  [ ! -e "$TEST_TEMP_DIR/victim-directory/config.zsh" ]
  run "$INSTALLER_PYTHON" -I -c \
    'import os,stat,sys; assert stat.S_IMODE(os.stat(sys.argv[1]).st_mode) == 0o755' \
    "$TEST_TEMP_DIR/victim-directory"
  [ "$status" -eq 0 ]
}

@test "installer: unsafe writable parents fail before any publication" {
  mkdir -p "$HOME/.config"
  chmod 777 "$HOME/.config"
  run _installer_exec --yes
  [ "$status" -eq 1 ]
  [ ! -e "$INSTALLER_CUSTOM" ]
  _installer_no_publication
  _installer_stderr_only
}

@test "installer: plugin-parent symlinks are rejected without writing through them" {
  mkdir -p "$INSTALLER_CUSTOM" "$TEST_TEMP_DIR/victim-plugins"
  ln -s "$TEST_TEMP_DIR/victim-plugins" "$INSTALLER_CUSTOM/plugins"
  run _installer_exec --yes
  [ "$status" -eq 1 ]
  [ ! -e "$TEST_TEMP_DIR/victim-plugins/zdx-suite" ]
  [ ! -e "$HOME/.config" ]
  _installer_stderr_only
}

@test "installer: custom Oh My Zsh and plugin paths outside HOME work with spaces" {
  INSTALLER_SHELL_ROOT="$TEST_TEMP_DIR/custom framework"
  INSTALLER_CUSTOM="$TEST_TEMP_DIR/external custom/plugins root"
  mkdir -p "$INSTALLER_SHELL_ROOT"
  printf '# Controlled framework.\n' > "$INSTALLER_SHELL_ROOT/oh-my-zsh.sh"
  run _installer_exec --yes
  [ "$status" -eq 0 ]
  [ "$(readlink "$INSTALLER_CUSTOM/plugins/zdx-suite")" = "$INSTALLER_SOURCE" ]
  [ -f "$HOME/.config/zdx/config.zsh" ]
  _installer_stderr_only
}

@test "installer: Oh My Zsh outside HOME may be reached through a trusted alias" {
  local physical="$TEST_TEMP_DIR/framework-physical"
  mkdir -m 700 "$physical"
  mkdir "$physical/omz"
  printf '# Controlled framework.\n' > "$physical/omz/oh-my-zsh.sh"
  ln -s "$physical" "$TEST_TEMP_DIR/framework-alias"
  physical=$(cd -P "$physical" && pwd -P)
  INSTALLER_SHELL_ROOT="$TEST_TEMP_DIR/framework-alias/omz"
  INSTALLER_CUSTOM="$INSTALLER_SHELL_ROOT/custom"
  INSTALLER_SEND_CUSTOM=0
  run _installer_exec --yes
  [ "$status" -eq 0 ]
  _installer_stderr_only
  [ -L "$physical/omz/custom/plugins/zdx-suite" ]
  [ "$(readlink "$physical/omz/custom/plugins/zdx-suite")" = "$TEST_TEMP_DIR/reviewed checkout" ]
  grep -Fq "create link $physical/omz/custom/plugins/zdx-suite" "$INSTALLER_STDERR"
  [ -f "$HOME/.config/zdx/config.zsh" ]
}

@test "installer: nested alias targets cannot hide a second link in a writable directory" {
  mkdir "$TEST_TEMP_DIR/shared" "$TEST_TEMP_DIR/physical"
  ln -s ../physical "$TEST_TEMP_DIR/shared/second"
  ln -s shared/second "$TEST_TEMP_DIR/first"
  chmod -- 777 "$TEST_TEMP_DIR/shared"
  INSTALLER_CUSTOM="$TEST_TEMP_DIR/first/custom"
  run _installer_exec --yes
  [ "$status" -eq 1 ]
  [ ! -e "$TEST_TEMP_DIR/physical/custom" ]
  _installer_no_publication
  chmod -- 700 "$TEST_TEMP_DIR/shared"
  run _installer_exec --yes
  [ "$status" -eq 0 ]
  [ -L "$TEST_TEMP_DIR/physical/custom/plugins/zdx-suite" ]
  _installer_stderr_only
}

@test "installer: an alias loop is bounded and cannot become a missing directory" {
  ln -s second "$TEST_TEMP_DIR/first"
  ln -s first "$TEST_TEMP_DIR/second"
  INSTALLER_CUSTOM="$TEST_TEMP_DIR/first/custom"
  run _installer_exec --dry-run
  [ "$status" -eq 1 ]
  grep -Fq 'too many symbolic links' "$INSTALLER_STDERR"
  _installer_no_publication
}

@test "installer: dot-dot in a custom location cannot redirect installation across an alias" {
  mkdir -p "$TEST_TEMP_DIR/real/sibling"
  ln -s real/sibling "$TEST_TEMP_DIR/alias"
  INSTALLER_CUSTOM="$TEST_TEMP_DIR/alias/../custom"
  run _installer_exec --yes
  [ "$status" -eq 1 ]
  [ ! -e "$TEST_TEMP_DIR/custom" ]
  [ ! -e "$TEST_TEMP_DIR/real/custom" ]
  _installer_no_publication
}

@test "installer: links outside HOME other than trusted aliases are refused" {
  local physical="$TEST_TEMP_DIR/framework-physical"
  mkdir -m 700 "$physical"
  mkdir "$physical/omz"
  printf '# Controlled framework.\n' > "$physical/omz/oh-my-zsh.sh"
  ln -s "$physical/omz" "$TEST_TEMP_DIR/omz-link"
  INSTALLER_SHELL_ROOT="$TEST_TEMP_DIR/omz-link"
  INSTALLER_CUSTOM="$physical/omz/custom"
  run _installer_exec --yes
  [ "$status" -eq 1 ]
  _installer_stderr_only
  _installer_no_publication
  grep -Fq "untrusted symbolic link in installation path: $TEST_TEMP_DIR/omz-link" \
    "$INSTALLER_STDERR"

  mkdir -m 777 "$TEST_TEMP_DIR/shared"
  chmod 777 "$TEST_TEMP_DIR/shared"
  ln -s "$physical" "$TEST_TEMP_DIR/shared/alias"
  INSTALLER_SHELL_ROOT="$TEST_TEMP_DIR/shared/alias/omz"
  run _installer_exec --yes
  [ "$status" -eq 1 ]
  _installer_stderr_only
  _installer_no_publication
  grep -Fq "untrusted symbolic link in installation path: $TEST_TEMP_DIR/shared/alias" \
    "$INSTALLER_STDERR"
  [ ! -e "$physical/omz/custom" ]
}

@test "installer: a root-owned system alias outside HOME resolves without writes" {
  "$INSTALLER_PYTHON" -I -c \
    'import os,sys; sys.exit(0 if os.path.islink("/var/lock") and os.lstat("/var/lock").st_uid == 0 else 1)' \
    || skip "/var/lock is not a root-owned alias on this host"
  # -B keeps the import from writing a bytecode cache into the checkout.
  run "$INSTALLER_PYTHON" -I -B - "$TEST_SUITE_ROOT/scripts/install_fs.py" <<'PY'
import importlib.util
import os
import sys

spec = importlib.util.spec_from_file_location('isolated_installer', sys.argv[1])
module = importlib.util.module_from_spec(spec)
spec.loader.exec_module(module)
probe = '/var/lock/zdx-installer-absent/custom'
resolved = module._zdx_install_resolve_aliases(probe)
assert resolved == os.path.realpath(probe), resolved
assert not resolved.startswith('/var/lock/'), resolved
assert not os.path.lexists(probe)
PY
  [ "$status" -eq 0 ]
}

@test "installer: default framework and custom paths resolve from HOME" {
  INSTALLER_SEND_ZSH=0
  INSTALLER_SEND_CUSTOM=0
  run _installer_exec --yes
  [ "$status" -eq 0 ]
  [ -L "$HOME/.oh-my-zsh/custom/plugins/zdx-suite" ]
  _installer_stderr_only
}

@test "installer: custom ZSH determines the default custom directory" {
  INSTALLER_SHELL_ROOT="$TEST_TEMP_DIR/alternative framework"
  INSTALLER_CUSTOM="$INSTALLER_SHELL_ROOT/custom"
  INSTALLER_SEND_CUSTOM=0
  mkdir -p "$INSTALLER_SHELL_ROOT"
  printf '# Controlled framework.\n' > "$INSTALLER_SHELL_ROOT/oh-my-zsh.sh"
  run _installer_exec --yes
  [ "$status" -eq 0 ]
  [ -L "$INSTALLER_CUSTOM/plugins/zdx-suite" ]
  [ ! -e "$HOME/.oh-my-zsh/custom" ]
  _installer_stderr_only
}

@test "installer: ZDOTDIR receives manual startup instructions but no file edits" {
  INSTALLER_ZDOTDIR="$TEST_TEMP_DIR/shell startup"
  mkdir "$INSTALLER_ZDOTDIR"
  printf '# Do not parse or rewrite me.\nplugins=(git)\n' > "$INSTALLER_ZDOTDIR/.zshrc"
  cp "$INSTALLER_ZDOTDIR/.zshrc" "$TEST_TEMP_DIR/zdotdir.before"
  run _installer_exec --yes
  [ "$status" -eq 0 ]
  local quoted_profile
  quoted_profile=$("$INSTALLER_ZSH" -f -c 'emulate -R zsh; print -r -- "${(q)1}/.zshrc"' _ "$INSTALLER_ZDOTDIR")
  grep -Fq "$quoted_profile" "$INSTALLER_STDERR"
  cmp "$INSTALLER_ZDOTDIR/.zshrc" "$TEST_TEMP_DIR/zdotdir.before"
  cmp "$HOME/.zshrc" "$TEST_TEMP_DIR/zshrc.before"
  _installer_stderr_only
}

@test "installer: explicitly empty ZDOTDIR names the root startup file in manual instructions" {
  INSTALLER_ZDOTDIR=''
  run _installer_exec --yes
  [ "$status" -eq 0 ]
  grep -Fq 'Activation: edit /.zshrc ' "$INSTALLER_STDERR"
  cmp "$HOME/.zshrc" "$TEST_TEMP_DIR/zshrc.before"
  _installer_stderr_only
}

@test "installer: absent shell startup files are not created" {
  rm "$HOME/.zshrc"
  run _installer_exec --yes
  [ "$status" -eq 0 ]
  [ ! -e "$HOME/.zshrc" ]
  _installer_stderr_only
}

@test "installer: shell-startup symlinks and their contents are never edited" {
  mv "$HOME/.zshrc" "$TEST_TEMP_DIR/startup-victim"
  ln -s "$TEST_TEMP_DIR/startup-victim" "$HOME/.zshrc"
  run _installer_exec --yes
  [ "$status" -eq 0 ]
  [ -L "$HOME/.zshrc" ]
  cmp "$TEST_TEMP_DIR/startup-victim" "$TEST_TEMP_DIR/zshrc.before"
  _installer_stderr_only
}

@test "installer: an explicit HOME alias resolves to the same private installation" {
  ln -s "$HOME" "$TEST_TEMP_DIR/home-alias"
  INSTALLER_HOME="$TEST_TEMP_DIR/home-alias"
  run _installer_exec --yes
  [ "$status" -eq 0 ]
  [ -L "$INSTALLER_CUSTOM/plugins/zdx-suite" ]
  [ -f "$HOME/.config/zdx/config.zsh" ]
  _installer_stderr_only
}

@test "installer: relative custom paths are rejected before any publication" {
  INSTALLER_CUSTOM='relative-custom'
  run _installer_exec --yes
  [ "$status" -eq 1 ]
  [ ! -e "$HOME/.config" ]
  _installer_stderr_only
}

@test "installer: missing Oh My Zsh entrypoint fails before writes" {
  rm "$INSTALLER_SHELL_ROOT/oh-my-zsh.sh"
  run _installer_exec --yes
  [ "$status" -eq 1 ]
  _installer_no_publication
  [ ! -e "$INSTALLER_CUSTOM" ]
  [ ! -e "$HOME/.config" ]
  _installer_stderr_only
}

@test "installer: missing local checkout files never fall back to downloading" {
  rm "$INSTALLER_SOURCE/functions.zsh"
  run _installer_exec --yes
  [ "$status" -eq 1 ]
  _installer_no_publication
  _installer_stderr_only
}

@test "installer: the reviewed files include every released module, adapter and completion" {
  local plan="$TEST_TEMP_DIR/plan"
  "$INSTALLER_PYTHON" -I -S "$INSTALLER_SOURCE/scripts/install_fs.py" plan \
    "$INSTALLER_SOURCE" "$HOME" "$INSTALLER_SHELL_ROOT" "$INSTALLER_CUSTOM" "$HOME" \
    > "$plan" 2> "$INSTALLER_STDERR"
  run "$INSTALLER_PYTHON" -I -S - "$plan" "$INSTALLER_SOURCE" <<'PY'
import json
import pathlib
import sys

plan = json.loads(pathlib.Path(sys.argv[1]).read_text())
root = pathlib.Path(sys.argv[2])
required = set((root / 'functions').glob('*-*.zsh'))
for suite in ('sys', 'dev'):
    required.update((root / 'functions' / suite).rglob('*.zsh'))
required.update((root / 'completions').glob('_*-menu'))
missing = sorted(str(path) for path in required if str(path) not in plan['hashes'])
assert not missing, missing
PY
  [ "$status" -eq 0 ]
  _installer_no_publication
}

@test "installer: incomplete checkouts and malformed completion declarations fail planning" {
  local item
  for item in functions functions/dev/dev-clean.zsh functions/sys/adapters/sys-wsl.zsh \
      functions/zdx-version.zsh completions completions/_dev-menu; do
    mv "$INSTALLER_SOURCE/$item" "$TEST_TEMP_DIR/removed"
    run _installer_exec --dry-run
    [ "$status" -eq 1 ]
    grep -Fq "$item" "$INSTALLER_STDERR"
    mv "$TEST_TEMP_DIR/removed" "$INSTALLER_SOURCE/$item"
  done
  printf '#compdef invalid:command\n' > "$INSTALLER_SOURCE/completions/_sys-menu"
  run _installer_exec --yes
  [ "$status" -eq 1 ]
  _installer_no_publication
}

@test "installer: unsafe runtime files and compiled companions fail before publication" {
  local item
  for item in functions/sys/sys-ports.zsh completions/_zdx-menu functions.zsh.zwc \
      zdx-suite.plugin.zsh.zwc functions/dev/dev-clean.zsh.zwc; do
    if [[ "$item" == *.zwc ]]; then
      printf 'unsafe compiled file\n' > "$INSTALLER_SOURCE/$item"
    fi
    chmod -- 666 "$INSTALLER_SOURCE/$item"
    run _installer_exec --dry-run
    [ "$status" -eq 1 ]
    grep -Fq "$item" "$INSTALLER_STDERR"
    chmod -- 600 "$INSTALLER_SOURCE/$item"
  done
  mkdir -p "$HOME/.config/zdx"
  ln -s "$TEST_TEMP_DIR/absent" "$HOME/.config/zdx/config.zsh.zwc"
  run _installer_exec --yes
  [ "$status" -eq 1 ]
  _installer_no_publication
}

@test "installer: an empty or truncated filesystem helper never reports success" {
  local helper="$INSTALLER_SOURCE/scripts/install_fs.py" option content
  for content in '' '"""Truncated before its entry point."""'; do
    printf '%s' "$content" > "$helper"
    for option in --dry-run --yes; do
      run _installer_exec "$option"
      [ "$status" -eq 1 ]
      grep -Fq 'scripts/install_fs.py returned no plan' "$INSTALLER_STDERR"
      _installer_no_publication
    done
  done
}

@test "installer: a compiled config requires its source and both files must be safe" {
  local config="$HOME/.config/zdx/config.zsh"
  mkdir -p "$HOME/.config/zdx"
  printf 'compiled\n' > "$config.zwc"
  run _installer_exec --yes
  [ "$status" -eq 1 ]
  grep -Fq 'compiled configuration without its source' "$INSTALLER_STDERR"
  _installer_no_publication
  printf '# trusted config\n' > "$config"
  chmod -- 600 "$config" "$config.zwc"
  run _installer_exec --dry-run
  [ "$status" -eq 0 ]
  chmod -- 602 "$config.zwc"
  run _installer_exec --yes
  [ "$status" -eq 1 ]
  grep -Fq "$config.zwc" "$INSTALLER_STDERR"
  [ ! -e "$INSTALLER_CUSTOM" ]
}

@test "installer: oversized runtime inputs are refused before a plugin or config is created" {
  make_sized_file "$INSTALLER_SOURCE/functions/sys-common.zsh.zwc" 1048577
  run _installer_exec --yes
  [ "$status" -eq 1 ]
  grep -Fq 'exceeds 1 MiB' "$INSTALLER_STDERR"
  _installer_no_publication
}

@test "installer: a copied launcher cannot clone an unreviewed checkout" {
  cp "$INSTALLER_SCRIPT" "$TEST_TEMP_DIR/install.sh"
  INSTALLER_SCRIPT="$TEST_TEMP_DIR/install.sh"
  run _installer_exec --yes
  [ "$status" -eq 1 ]
  _installer_no_publication
  _installer_stderr_only
}

@test "installer: writable checkout files are rejected before publication" {
  chmod 666 "$INSTALLER_SOURCE/.config/zdx/config.zsh.example"
  run _installer_exec --yes
  [ "$status" -eq 1 ]
  _installer_no_publication
  _installer_stderr_only
}

@test "installer: a checkout and configuration written under umask 002 install only with a private group" {
  local config="$HOME/.config/zdx/config.zsh"
  use_test_accounts private
  cp "$TEST_SUITE_ROOT/scripts/install_fs.py" "$INSTALLER_SOURCE/scripts/"
  mkdir -p "$HOME/.config/zdx"
  printf '# Written by hand.\n' > "$config"
  chmod -R -- g+w "$INSTALLER_SOURCE" "$INSTALLER_SHELL_ROOT" "$HOME/.config"
  chmod -- 660 "$config"
  [ "$(file_mode "$INSTALLER_SOURCE")" = 775 ]

  use_test_accounts shared
  run _installer_exec --yes
  [ "$status" -eq 1 ]
  grep -Fq "other users can write in the checkout; restrict it with: chmod -R -- go-w '$INSTALLER_SOURCE'" "$INSTALLER_STDERR"
  [ ! -e "$INSTALLER_CUSTOM" ]
  chmod -R -- go-w "$INSTALLER_SOURCE"
  run _installer_exec --yes
  [ "$status" -eq 1 ]
  grep -Fq "other users can write in $INSTALLER_SHELL_ROOT; restrict it with: chmod -- go-w $INSTALLER_SHELL_ROOT" "$INSTALLER_STDERR"
  [ ! -e "$INSTALLER_CUSTOM" ]

  use_test_accounts private
  chmod -R -- g+w "$INSTALLER_SOURCE"
  run _installer_exec --yes
  [ "$status" -eq 0 ]
  [ "$(readlink "$INSTALLER_CUSTOM/plugins/zdx-suite")" = "$INSTALLER_SOURCE" ]
  [ "$(cat "$config")" = '# Written by hand.' ]
  [ "$(file_mode "$config")" = 660 ]
}

@test "installer: only a configuration that another account can read gets a warning" {
  local config="$HOME/.config/zdx/config.zsh" accounts mode warned
  use_test_accounts private
  cp "$TEST_SUITE_ROOT/scripts/install_fs.py" "$INSTALLER_SOURCE/scripts/"
  mkdir -p "$HOME/.config/zdx"
  printf '# Written by hand.\n' > "$config"
  while read -r accounts mode warned; do
    use_test_accounts "$accounts"
    chmod -- "$mode" "$config"
    run _installer_exec --dry-run
    [ "$status" -eq 0 ]
    run grep -Fc 'Warning: other users can read' "$INSTALLER_STDERR"
    [ "$output" = "$warned" ] || { printf '%s %s: %s\n' "$accounts" "$mode" "$output" >&2; false; }
  done <<'CASES'
private 660 0
private 640 0
private 644 1
shared 600 0
shared 640 1
CASES
}

@test "installer: symlinked checkout files are rejected before publication" {
  mv "$INSTALLER_SOURCE/.config/zdx/config.zsh.example" "$TEST_TEMP_DIR/template"
  ln -s "$TEST_TEMP_DIR/template" "$INSTALLER_SOURCE/.config/zdx/config.zsh.example"
  run _installer_exec --yes
  [ "$status" -eq 1 ]
  _installer_no_publication
  _installer_stderr_only
}

@test "installer: hardlinked checkout files are rejected before publication" {
  ln "$INSTALLER_SOURCE/.config/zdx/config.zsh.example" "$TEST_TEMP_DIR/shared-template"
  run _installer_exec --yes
  [ "$status" -eq 1 ]
  _installer_no_publication
  _installer_stderr_only
}

@test "installer: a symlinked launcher is rejected before publication" {
  ln -s "$INSTALLER_SCRIPT" "$TEST_TEMP_DIR/launcher-link"
  INSTALLER_SCRIPT="$TEST_TEMP_DIR/launcher-link"
  run _installer_exec --yes
  [ "$status" -eq 1 ]
  _installer_no_publication
  _installer_stderr_only
}

@test "installer: bash command strings and stdin execution cannot install" {
  local installer_contents
  installer_contents=$(cat "$INSTALLER_SCRIPT")
  run "$INSTALLER_ENV" -i "HOME=$HOME" "PATH=$INSTALLER_PATH" \
    "ZDX_INSTALLER_FORBIDDEN_CALLS=$INSTALLER_CALLS" \
    "$INSTALLER_BASH" -c "$installer_contents" -- --yes
  [ "$status" -eq 1 ]
  _installer_no_publication
  run "$INSTALLER_ENV" -i "HOME=$HOME" "PATH=$INSTALLER_PATH" \
    "ZDX_INSTALLER_FORBIDDEN_CALLS=$INSTALLER_CALLS" \
    "$INSTALLER_BASH" -s -- --yes < "$INSTALLER_SCRIPT"
  [ "$status" -eq 1 ]
  _installer_no_publication
}

@test "installer: the Zsh installer read from standard input cannot install" {
  # From this directory the shell name would resolve to the real checkout.
  cd "$INSTALLER_SOURCE/scripts"
  run "$INSTALLER_ENV" -i "HOME=$HOME" "PATH=$INSTALLER_PATH" \
    "ZSH=$INSTALLER_SHELL_ROOT" "ZDX_INSTALLER_FORBIDDEN_CALLS=$INSTALLER_CALLS" \
    "$INSTALLER_ZSH" -fs -- --yes < install.zsh
  [ "$status" -eq 1 ]
  [ "$output" = 'installer: run the local scripts/install.zsh file; do not pipe it.' ]
  _installer_no_publication
  run "$INSTALLER_ENV" -i "HOME=$HOME" "PATH=$INSTALLER_PATH" \
    "ZSH=$INSTALLER_SHELL_ROOT" "$INSTALLER_ZSH" -f install.zsh --dry-run
  [ "$status" -eq 0 ]
}

@test "installer: sourcing the Bash launcher does not exit or alter shell options" {
  run "$INSTALLER_ENV" -i "HOME=$HOME" "PATH=$INSTALLER_PATH" \
    "$INSTALLER_BASH" -c '
      before=$-
      source "$1" --yes >/dev/null 2>&1
      source_rc=$?
      [[ "$source_rc" == 1 && "$-" == "$before" ]] || exit 9
      printf "caller survived\n"
    ' _ "$INSTALLER_SCRIPT"
  [ "$status" -eq 0 ]
  [ "$output" = 'caller survived' ]
  _installer_no_publication
}

@test "installer: sourcing the Zsh implementation is passive and preserves caller options" {
  run "$INSTALLER_ENV" -i "HOME=$HOME" "PATH=$INSTALLER_PATH" \
    "$INSTALLER_ZSH" -f -c '
      emulate -R zsh
      before=$-
      source "$1" --yes || exit
      [[ "$-" == "$before" ]] || exit 9
      print -r -- "caller survived"
    ' _ "$INSTALLER_SOURCE/scripts/install.zsh"
  [ "$status" -eq 0 ]
  [ "$output" = 'caller survived' ]
  _installer_no_publication
}

# Inject faults only at native filesystem calls. The transaction still operates
# on real disposable files, and production code has no test-only bypass hooks.
_installer_transaction_fault() {
  "$INSTALLER_PYTHON" -I - "$INSTALLER_SOURCE/scripts/install_fs.py" \
    "$INSTALLER_SOURCE" "$INSTALLER_HOME" "$INSTALLER_SHELL_ROOT" \
    "$INSTALLER_CUSTOM" "$INSTALLER_ZDOTDIR" "$1" <<'PY'
import importlib.util
import io
import json
import os
import pathlib
import signal
import sys

helper, source, home, framework, custom, profile, action = sys.argv[1:]
spec = importlib.util.spec_from_file_location('isolated_installer', helper)
module = importlib.util.module_from_spec(spec)
spec.loader.exec_module(module)
inputs = [source, home, framework, custom, profile]
config_directory = pathlib.Path(home) / '.config/zdx'
config = config_directory / 'config.zsh'
target = pathlib.Path(custom) / 'plugins/zdx-suite'
original_fsync = os.fsync
original_symlink = os.symlink
original_lstat = os.lstat
original_link = os.link

def apply():
    plan = module._zdx_install_plan(inputs)
    sys.argv = [helper, 'apply']
    sys.stdin = io.StringIO(json.dumps(plan))
    return module._zdx_install_main()

def independent_config():
    descriptor = os.open(config, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
    with os.fdopen(descriptor, 'w') as stream:
        stream.write('# Independently published config.\n')

def change_module():
    with (pathlib.Path(source) / 'functions/sys/sys-diag.zsh').open('a') as stream:
        stream.write('# Changed during publication.\n')

try:
    if action in ('root-completions', 'foreign-hop'):
        if action == 'root-completions':
            changed_path = os.path.join(source, 'completions')
            owner = 0
        else:
            directory = pathlib.Path(home).parent
            changed_path = str(directory / 'second')
            os.symlink('second', directory / 'first')
            os.symlink(framework, changed_path)
            inputs[3] = str(directory / 'first/custom')
            owner = os.getuid() + 1
        def changed_owner(path, *args, **kwargs):
            info = original_lstat(path, *args, **kwargs)
            if str(path) == changed_path:
                fields = list(info)
                fields[4] = owner
                return os.stat_result(fields)
            return info
        os.lstat = changed_owner
        try:
            module._zdx_install_plan(inputs)
        except module.InstallError as error:
            assert changed_path in str(error), error
        else:
            raise AssertionError('untrusted owner passed planning')
    elif action == 'signals':
        for signum, expected_status in ((signal.SIGINT, 130), (signal.SIGTERM, 143)):
            def interrupt_after_flush(descriptor):
                original_fsync(descriptor)
                os.kill(os.getpid(), signum)
            os.fsync = interrupt_after_flush
            assert apply() == expected_status
            assert not config.exists() and not target.is_symlink()
            assert not list(config_directory.glob('.zdx-install-*'))
    elif action == 'staging-replacement':
        def replace_then_interrupt(descriptor):
            original_fsync(descriptor)
            staging, = config_directory.glob('.zdx-install-*')
            staging.unlink()
            staging.write_text('independent staging replacement\n')
            os.kill(os.getpid(), signal.SIGTERM)
        os.fsync = replace_then_interrupt
        assert apply() == 143
        staging, = config_directory.glob('.zdx-install-*')
        assert staging.read_text() == 'independent staging replacement\n'
        assert not config.exists() and not target.is_symlink()
    elif action == 'config-collision':
        def publish_before_link(descriptor):
            original_fsync(descriptor)
            independent_config()
        os.fsync = publish_before_link
        assert apply() == 1
        assert config.read_text() == '# Independently published config.\n'
        assert not target.is_symlink()
        assert not list(config_directory.glob('.zdx-install-*'))
    elif action in ('stage-module', 'stage-parent'):
        moved = target.parent.with_name('moved')
        def change_during_fsync(descriptor):
            original_fsync(descriptor)
            if action == 'stage-module':
                change_module()
            else:
                target.parent.rename(moved)
                target.parent.mkdir(mode=0o700)
        os.fsync = change_during_fsync
        assert apply() == 1
        assert not config.exists() and not target.is_symlink()
        assert not (moved / target.name).is_symlink()
        assert not list(config_directory.glob('.zdx-install-*'))
    elif action == 'after-config':
        def change_after_link(*args, **kwargs):
            original_link(*args, **kwargs)
            change_module()
        os.link = change_after_link
        assert apply() == 1
        assert config.is_file() and config.stat().st_nlink == 1
        assert not target.is_symlink()
        assert not list(config_directory.glob('.zdx-install-*'))
    elif action == 'partial-retry':
        def reject_plugin_link(*arguments, **keywords):
            raise OSError('injected plugin publication failure')
        os.symlink = reject_plugin_link
        assert apply() == 1
        assert config.is_file() and not target.is_symlink()
        assert not list(config_directory.glob('.zdx-install-*'))
        published_inode = config.stat().st_ino
        published_bytes = config.read_bytes()
        os.symlink = original_symlink
        assert apply() == 0
        assert target.is_symlink() and os.readlink(target) == source
        assert config.stat().st_ino == published_inode
        assert config.read_bytes() == published_bytes
        assert config.stat().st_nlink == 1
    else:
        raise AssertionError('unknown controlled filesystem fault')
finally:
    os.fsync = original_fsync
    os.symlink = original_symlink
    os.lstat = original_lstat
    os.link = original_link
PY
}

@test "installer: ownership checks include the completion directory and every alias hop" {
  run _installer_transaction_fault foreign-hop
  [ "$status" -eq 0 ]
  if [[ "$EUID" != 0 ]]; then
    run _installer_transaction_fault root-completions
    [ "$status" -eq 0 ]
  fi
  _installer_no_publication
}

@test "installer: INT and TERM clean owned staging and preserve interruption statuses" {
  run _installer_transaction_fault signals
  [ "$status" -eq 0 ]
  [[ "$output" == *'interrupted'* ]]
  [ ! -s "$INSTALLER_CALLS" ]
}

@test "installer: interruption cleanup retains a replaced staging object" {
  run _installer_transaction_fault staging-replacement
  [ "$status" -eq 0 ]
  [[ "$output" == *'staging identity changed'* ]]
  [ ! -s "$INSTALLER_CALLS" ]
}

@test "installer: atomic config publication does not overwrite a concurrent file" {
  run _installer_transaction_fault config-collision
  [ "$status" -eq 0 ]
  [ ! -s "$INSTALLER_CALLS" ]
}

@test "installer: a changed module or moved parent during staging stops both publications" {
  local action
  for action in stage-module stage-parent; do
    run _installer_transaction_fault "$action"
    [ "$status" -eq 0 ]
    _installer_no_publication
  done
}

@test "installer: a change after config publication stops the plugin link and reports the config" {
  run _installer_transaction_fault after-config
  [ "$status" -eq 0 ]
  [[ "$output" == *"$HOME/.config/zdx/config.zsh"* ]]
  [ ! -s "$INSTALLER_CALLS" ]
}

@test "installer: retry preserves a published config after plugin publication fails" {
  run _installer_transaction_fault partial-retry
  [ "$status" -eq 0 ]
  [[ "$output" == *'failed after creating'* ]]
  [ ! -s "$INSTALLER_CALLS" ]
}
