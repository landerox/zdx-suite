#!/usr/bin/env bats
# Developer behavior on macOS and WSL hosts, selected through mocks and
# fixtures rather than the runner: the metadata interpreter, Windows launchers
# on the WSL PATH, DrvFs modes, Command Line Tools placeholders, Homebrew
# prefixes, network probe advice, hard-link publication, and menu marks.
# Quoted programs execute in Zsh; each BATS test owns its exported mock state.
# shellcheck disable=SC2016,SC2030,SC2031

setup() {
  load test_helper
  export DEV_PROJECT="$HOME/project"
  mkdir -p "$DEV_PROJECT"
}

teardown() {
  cleanup_sandbox
}

# Only the mock directory supplies candidate interpreters. Preserve the real
# PATH for timeout, the wrapper scripts and all other project observations.
run_platform_zsh() {
  run_zsh '
    functions[_platform_candidates]="$functions[_dev_python_path_candidates]"
    _dev_python_path_candidates() {
      _platform_candidates "$@"
      reply=("${(@M)reply:#"$TEST_MOCK_BIN"/*}")
    }
  '"$1"
}

# Sets REAL_PYTHON to a host interpreter with the standard tomllib. Fixtures
# wrap it; the product reaches it only through those wrappers. The
# interpreter's own sys.executable is used because a version-manager shim,
# such as pyenv's, can stop working once a fixture shadows python3 on PATH.
find_real_python() {
  local candidate resolved executable
  for candidate in python3 python3.15 python3.14 python3.13 python3.12 python3.11; do
    resolved=$(command -v "$candidate" 2>/dev/null) || continue
    executable=$("$resolved" -I -S -c \
      'import sys, tomllib; print(sys.executable)' 2>/dev/null) || continue
    [[ "$executable" == /* && -x "$executable" ]] || continue
    export REAL_PYTHON="$executable"
    return 0
  done
  return 1
}

# A python3 like the 3.9 of Apple's Command Line Tools: it runs, but it has
# no tomllib. Each invocation is logged as `probe` or `other`.
write_old_python3() {
  export OLD_PYTHON_LOG="$TEST_TEMP_DIR/old-python3.log"
  cat > "$TEST_MOCK_BIN/python3" <<'EOF'
#!/usr/bin/env bash
if [[ "$*" == "-I -S -c import tomllib" ]]; then
  printf 'probe\n' >> "$OLD_PYTHON_LOG"
  printf "ModuleNotFoundError: No module named 'tomllib'\n" >&2
  exit 1
fi
printf 'other\n' >> "$OLD_PYTHON_LOG"
[[ "$*" == "--version" ]] && { printf 'Python 3.9.6\n'; exit 0; }
exit 1
EOF
  chmod +x "$TEST_MOCK_BIN/python3"
}

# A working interpreter under <name> that logs `probe` for the tomllib probe
# and its first two arguments for every other invocation.
# Usage: write_python_wrapper <name> <log>
write_python_wrapper() {
  local name="$1" log="$2"
  cat > "$TEST_MOCK_BIN/$name" <<EOF
#!/usr/bin/env bash
if [[ "\$*" == "-I -S -c import tomllib" ]]; then
  printf 'probe\n' >> "$log"
else
  printf '%s %s\n' "\${1:-}" "\${2:-}" >> "$log"
fi
exec "$REAL_PYTHON" "\$@"
EOF
  chmod +x "$TEST_MOCK_BIN/$name"
}

# Present but unusable commands, so host interpreters cannot answer for them.
write_unusable_commands() {
  local name
  for name in "$@"; do
    printf '#!/usr/bin/env bash\nexit 1\n' > "$TEST_MOCK_BIN/$name"
    chmod +x "$TEST_MOCK_BIN/$name"
  done
}

write_demo_pyproject() {
  cat > "$DEV_PROJECT/pyproject.toml" <<'EOF'
[project]
name = "demo"
version = "1.0.0"
requires-python = ">=3.11"
dependencies = ["requests>=2"]

[tool.pytest.ini_options]
addopts = "-q"
EOF
}

write_failing_xcode_select() {
  cat > "$TEST_MOCK_BIN/xcode-select" <<'EOF'
#!/usr/bin/env bash
printf 'xcode-select: error: unable to get active developer directory\n' >&2
exit 2
EOF
  chmod +x "$TEST_MOCK_BIN/xcode-select"
}

write_probe_curl_mock() {
  cat > "$TEST_MOCK_BIN/curl" <<'EOF'
#!/usr/bin/env bash
# Honors -w with CURL_MOCK_WRITE and exits with CURL_MOCK_STATUS.
write_format=""
while (( $# > 0 )); do
  case "$1" in
    -w) write_format="$2"; shift 2 ;;
    *) shift ;;
  esac
done
[[ -n "$write_format" ]] && printf '%s' "${CURL_MOCK_WRITE:-000 0.000 0 }"
exit "${CURL_MOCK_STATUS:-28}"
EOF
  chmod +x "$TEST_MOCK_BIN/curl"
}

# --- Metadata interpreter ---------------------------------------------------

@test "dev platform: metadata readers pass over an old python3 to python3.12" {
  find_real_python || skip "these fixtures need a Python 3.11+ interpreter"
  write_demo_pyproject
  write_old_python3
  write_unusable_commands python3.15 python3.14 python3.13
  export GOOD_PYTHON_LOG="$TEST_TEMP_DIR/python3.12.log"
  write_python_wrapper python3.12 "$GOOD_PYTHON_LOG"
  export UV_LOG="$TEST_TEMP_DIR/uv.log"
  cat > "$TEST_MOCK_BIN/uv" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$UV_LOG"
exit 97
EOF
  chmod +x "$TEST_MOCK_BIN/uv"

  run run_platform_zsh '
    cd "$DEV_PROJECT"
    local _DEV_RUN_PYTHON=""
    _dev_python_toml_resolve || return 1
    print -r -- "resolved=$REPLY"
    _dev_pyproject_main_deps
  '

  [ "$status" -eq 0 ]
  [[ "$output" == *"resolved=$TEST_MOCK_BIN/python3.12"* ]]
  printf '%s\n' "$output" | grep -Fxq 'requests'
  # python3 was probed once and never used to parse.
  [ "$(cat "$OLD_PYTHON_LOG")" = "probe" ]
  [ "$(grep -c '^-I -S$' "$GOOD_PYTHON_LOG")" -eq 1 ]
  [ ! -e "$UV_LOG" ]
}

@test "dev platform: a uv-managed Python 3.11+ answers when PATH has none" {
  find_real_python || skip "these fixtures need a Python 3.11+ interpreter"
  write_demo_pyproject
  write_old_python3
  write_unusable_commands python3.15 python3.14 python3.13 python3.12 python3.11
  export UV_LOG="$TEST_TEMP_DIR/uv.log"
  cat > "$TEST_MOCK_BIN/uv" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$UV_LOG"
if [[ "$*" == "python find --system --no-project >=3.11" ]]; then
  printf '%s\n' "$REAL_PYTHON"
  exit 0
fi
exit 97
EOF
  chmod +x "$TEST_MOCK_BIN/uv"

  run run_platform_zsh '
    cd "$DEV_PROJECT"
    local _DEV_RUN_PYTHON=""
    _dev_python_toml_resolve || return 1
    print -r -- "resolved=$REPLY"
    _dev_pyproject_has_dep requests
  '

  [ "$status" -eq 0 ]
  [[ "$output" == *"resolved=$REAL_PYTHON"* ]]
  # --system keeps uv from answering with an unvalidated virtual environment.
  [ "$(cat "$UV_LOG")" = "python find --system --no-project >=3.11" ]
}

@test "dev platform: the validated project .venv interpreter is the last candidate" {
  find_real_python || skip "these fixtures need a Python 3.11+ interpreter"
  write_demo_pyproject
  write_old_python3
  write_unusable_commands python3.15 python3.14 python3.13 python3.12 python3.11 uv
  "$REAL_PYTHON" -m venv --without-pip "$DEV_PROJECT/.venv" \
    || skip "the venv module is unavailable for $REAL_PYTHON"

  run run_platform_zsh '
    cd "$DEV_PROJECT"
    _dev_python_toml_resolve || return 1
    print -r -- "resolved=$REPLY"
    _dev_pyproject_has_dep requests
  '

  [ "$status" -eq 0 ]
  [[ "$output" == *"resolved=$DEV_PROJECT/.venv/bin/python"* ]]

  # Without that environment no candidate qualifies, and no parser runs.
  rm -r "$DEV_PROJECT/.venv"
  : > "$OLD_PYTHON_LOG"
  run run_platform_zsh '
    cd "$DEV_PROJECT"
    _dev_pyproject_has_dep requests
  '

  [ "$status" -eq 2 ]
  [[ "$output" == *"Python 3.11+ with tomllib is required to parse pyproject.toml."* ]]
  [[ "$output" != *"uv python pin"* ]]
  [ "$(cat "$OLD_PYTHON_LOG")" = "probe" ]
}

@test "dev platform: one command run resolves the interpreter once" {
  find_real_python || skip "these fixtures need a Python 3.11+ interpreter"
  write_demo_pyproject
  : > "$DEV_PROJECT/module.py"
  write_old_python3
  write_unusable_commands python3.15 python3.14 python3.13
  export GOOD_PYTHON_LOG="$TEST_TEMP_DIR/python3.12.log"
  write_python_wrapper python3.12 "$GOOD_PYTHON_LOG"

  run run_platform_zsh '
    cd "$DEV_PROJECT"
    command() {
      case "${1:-}:${2:-}" in
        -v:ty|-v:pyright) return 1 ;;
      esac
      builtin command "$@"
    }
    dev-menu dev-check-types
  '

  [ "$status" -eq 1 ]
  [[ "$output" == *"No type checker found."* ]]
  # One probe per candidate, then two parses with the remembered interpreter.
  [ "$(cat "$OLD_PYTHON_LOG")" = "probe" ]
  [ "$(grep -c '^probe$' "$GOOD_PYTHON_LOG")" -eq 1 ]
  [ "$(grep -c '^-I -S$' "$GOOD_PYTHON_LOG")" -eq 2 ]

  # Outside a command run each use resolves again, so PATH changes are seen.
  : > "$OLD_PYTHON_LOG"
  run run_platform_zsh '
    cd "$DEV_PROJECT"
    _dev_require_python_toml && _dev_require_python_toml
  '

  [ "$status" -eq 0 ]
  [ "$(grep -c '^probe$' "$OLD_PYTHON_LOG")" -eq 2 ]
}

@test "dev platform: every metadata reader runs isolated without site" {
  find_real_python || skip "these fixtures need a Python 3.11+ interpreter"
  write_demo_pyproject
  cat > "$DEV_PROJECT/uv.lock" <<'EOF'
version = 1

[[package]]
name = "requests"
version = "2.32.3"
EOF
  write_old_python3
  write_unusable_commands python3.15 python3.14 python3.13
  export GOOD_PYTHON_LOG="$TEST_TEMP_DIR/python3.12.log"
  write_python_wrapper python3.12 "$GOOD_PYTHON_LOG"

  run run_platform_zsh '
    cd "$DEV_PROJECT"
    local _DEV_RUN_PYTHON=""
    _dev_pyproject_has_dep requests || return 1
    [[ "$(_dev_pyproject_requires_python)" == ">=3.11" ]] || return 2
    [[ "$(_dev_update_lock_versions uv.lock)" == "requests"$'\''\t'\''"2.32.3" ]] \
      || return 3
    _dev_has_pytest_config || return 4
    _dev_update_file_fingerprint "$PWD/pyproject.toml" || return 5
  '

  [ "$status" -eq 0 ]
  [ "$(grep -c '^probe$' "$GOOD_PYTHON_LOG")" -eq 1 ]
  [ "$(grep -c '^-I -S$' "$GOOD_PYTHON_LOG")" -eq 5 ]
  ! grep -Evx 'probe|-I -S' "$GOOD_PYTHON_LOG" || false
}

@test "dev platform: python3 is no hard dependency when python3.12 qualifies" {
  find_real_python || skip "these fixtures need a Python 3.11+ interpreter"
  write_demo_pyproject
  write_unusable_commands python3.15 python3.14 python3.13
  export GOOD_PYTHON_LOG="$TEST_TEMP_DIR/python3.12.log"
  write_python_wrapper python3.12 "$GOOD_PYTHON_LOG"
  printf '#!/usr/bin/env bash\nexit 0\n' > "$TEST_MOCK_BIN/uv"
  printf '#!/usr/bin/env bash\nexit 0\n' > "$TEST_MOCK_BIN/curl"
  chmod +x "$TEST_MOCK_BIN/uv" "$TEST_MOCK_BIN/curl"

  run run_platform_zsh '
    cd "$DEV_PROJECT"
    command() {
      if [[ "${1:-}" == "-v" && "${2:-}" == "python3" ]]; then
        return 1
      fi
      builtin command "$@"
    }
    _dev_verify_deps dev-update-deps || return 1
    _dev_verify_deps dev-check-outdated || return 2
    _dev_require_python_toml || return 3
    print -r -- "resolved=$REPLY"
    local REPLY
    _dev_menu_missing_requirements dev-update-deps reply || return 4
    print -r -- "missing=<$REPLY>"
  '

  [ "$status" -eq 0 ]
  [[ "$output" == *"resolved=$TEST_MOCK_BIN/python3.12"* ]]
  [[ "$output" == *"missing=<>"* ]]
  [[ "$output" != *"Missing required dependency"* ]]
}

@test "dev platform: a missing Python 3.11+ names this platform's installers" {
  printf 'ID=ubuntu\nID_LIKE=debian\n' > "$TEST_TEMP_DIR/os-ubuntu"
  printf 'ID=linuxmint\nID_LIKE="ubuntu debian"\n' > "$TEST_TEMP_DIR/os-mint"
  printf 'ID=fedora\n' > "$TEST_TEMP_DIR/os-fedora"

  run run_zsh 'OSTYPE=darwin23.0; _dev_python_install_hint'
  [ "$status" -eq 0 ]
  [[ "$output" == *"python3 or python3.11 through python3.15 on PATH, or a uv-managed Python"* ]]
  [[ "$output" == *"brew install python@3.15"* ]]
  [[ "$output" == *"uv python install 3.15"* ]]
  [[ "$output" != *"deadsnakes"* ]]
  [[ "$output" != *"uv python pin"* ]]

  local release
  for release in ubuntu mint; do
    run run_zsh "OSTYPE=linux-gnu; _dev_python_install_hint '$TEST_TEMP_DIR/os-$release'"
    [ "$status" -eq 0 ]
    [[ "$output" == *"uv python install 3.15"* ]]
    [[ "$output" == *"ppa:deadsnakes/ppa"* ]]
    [[ "$output" == *"sudo apt install python3.15"* ]]
    [[ "$output" != *"brew install"* ]]
  done

  run run_zsh "OSTYPE=linux-gnu; _dev_python_install_hint '$TEST_TEMP_DIR/os-fedora'"
  [ "$status" -eq 0 ]
  [[ "$output" == *"uv python install 3.15"* ]]
  [[ "$output" == *"distribution's Python 3.11+ package"* ]]
  [[ "$output" != *"deadsnakes"* ]]
}

# --- Python pins ------------------------------------------------------------

@test "dev platform: a commented CRLF Python pin selects its minor" {
  cat > "$DEV_PROJECT/pyproject.toml" <<'EOF'
[project]
name = "demo"
version = "1.0.0"
requires-python = ">=3.11"
EOF
  printf 'version = 1\n' > "$DEV_PROJECT/uv.lock"
  mkdir -p "$DEV_PROJECT/.venv/bin"
  cat > "$DEV_PROJECT/.venv/bin/python" <<'EOF'
#!/usr/bin/env bash
if [[ "${1:-}" == "-I" ]]; then
  printf 'CPython\n'
  exit 0
fi
printf 'Python 3.11.9\n'
EOF
  chmod +x "$DEV_PROJECT/.venv/bin/python"
  printf '#!/usr/bin/env bash\nprintf "uv request=%%s\\n" "$*" >&2\n' \
    > "$TEST_MOCK_BIN/uv"
  chmod +x "$TEST_MOCK_BIN/uv"
  # As `uv python pin` writes it, saved with Windows line endings.
  printf 'version_info = 3.11.9\nimplementation = CPython\n' > "$DEV_PROJECT/.venv/pyvenv.cfg"
  printf '# Managed by uv\r\n3.11\r\n' > "$DEV_PROJECT/.python-version"

  run run_zsh '
    cd "$DEV_PROJECT"
    _dev_read_python_pin || return 1
    print -r -- "pin=<$REPLY>"
    dev-update-python --yes
  '

  [ "$status" -eq 0 ]
  [[ "$output" == *"pin=<3.11>"* ]]
  [[ "$output" == *"Python minor selected for patch upgrade: 3.11"* ]]
  [[ "$output" == *"uv request=python install --upgrade 3.11"* ]]

  # Comment lines never count as a request; two requests stay ambiguous.
  printf '# Managed by uv\r\n3.11\r\n3.12\r\n' > "$DEV_PROJECT/.python-version"
  run run_zsh '
    cd "$DEV_PROJECT"
    dev-update-python --yes
  '

  [ "$status" -eq 1 ]
  [[ "$output" == *".python-version must contain exactly one Python request."* ]]
  [[ "$output" == *"Review the project Python pin"* ]]
  [[ "$output" != *"uv request"* ]]
  [[ "$output" != *"delegated="* ]]
}

# --- Host detection ---------------------------------------------------------

@test "dev platform: WSL1 and WSL2 are told apart from the kernel release" {
  mkdir -p "$TEST_TEMP_DIR/proc/sys/kernel" "$TEST_TEMP_DIR/proc/sys/fs/binfmt_misc"

  run run_zsh '
    unset WSL_DISTRO_NAME WSL_INTEROP
    OSTYPE=linux-gnu
    local proc="$TEST_TEMP_DIR/proc"
    check() {
      print -r -- "$2" > "$proc/sys/kernel/osrelease"
      local REPLY=""
      _dev_host_wsl_version "$proc"
      print -r -- "$1:$?:$REPLY"
    }
    check wsl1 4.4.0-19041-Microsoft
    check wsl2 5.15.153.1-microsoft-standard-WSL2
    check linux 6.8.0-45-generic
    : > "$proc/sys/fs/binfmt_misc/WSLInterop"
    check custom-kernel 6.6.36-custom
    OSTYPE=darwin23.0
    check darwin 5.15.153.1-microsoft-standard-WSL2
  '

  [ "$status" -eq 0 ]
  printf '%s\n' "$output" | grep -Fxq 'wsl1:0:wsl1'
  printf '%s\n' "$output" | grep -Fxq 'wsl2:0:wsl2'
  printf '%s\n' "$output" | grep -Fxq 'linux:1:'
  printf '%s\n' "$output" | grep -Fxq 'custom-kernel:0:wsl2'
  printf '%s\n' "$output" | grep -Fxq 'darwin:1:'
}

# --- Windows launchers and DrvFs on WSL ---------------------------------------

@test "dev platform: Windows launchers on the WSL PATH count as missing tools" {
  : > "$DEV_PROJECT/README.md"

  # A sandbox directory stands in for the Windows drive, so nothing is created
  # under a real /mnt.
  export WINDOWS_BIN="$TEST_TEMP_DIR/windows/Program Files"
  mkdir -p "$WINDOWS_BIN"
  local tool
  for tool in markdownlint npx; do
    printf '#!/usr/bin/env bash\nexit 97\n' > "$WINDOWS_BIN/$tool"
    chmod +x "$WINDOWS_BIN/$tool"
  done
  run run_zsh '
    cd "$DEV_PROJECT"
    OSTYPE=linux-gnu
    DEV_ALLOW_EPHEMERAL=1
    _dev_host_wsl_version() { REPLY=wsl2; return 0; }
    _dev_path_on_windows_drive() { [[ "$1" == "$WINDOWS_BIN"/* ]]; }
    path=("$WINDOWS_BIN" $path)

    _dev_have_command markdownlint && return 11
    _dev_have_command npx && return 12
    _dev_node_tool_available markdownlint && return 13
    _dev_menu_entry "Lint Markdown" dev-run-markdownlint "Check Markdown style."
    _dev_require_command markdownlint
    print -r -- "require_status=$?"
    dev-run-markdownlint
    print -r -- "run_status=$?"
  '

  [ "$status" -eq 0 ]
  [[ "$output" == *"  ○ Lint Markdown (missing: markdownlint)|dev-run-markdownlint|Check Markdown style."* ]]
  [[ "$output" == *"require_status=1"* ]]
  [[ "$output" == *"markdownlint on PATH is a Windows program: $WINDOWS_BIN/markdownlint"* ]]
  [[ "$output" == *"Install a Linux markdownlint inside WSL."* ]]
  [[ "$output" == *"run_status=1"* ]]

  # A Linux build inside WSL is a tool, and native Linux keeps every path.
  printf '#!/usr/bin/env bash\nexit 0\n' > "$TEST_MOCK_BIN/markdownlint"
  chmod +x "$TEST_MOCK_BIN/markdownlint"
  run run_zsh '
    OSTYPE=linux-gnu
    _dev_host_wsl_version() { REPLY=wsl2; return 0; }
    _dev_have_command markdownlint || return 1
    _dev_host_wsl_version() { REPLY=""; return 1; }
    _dev_path_on_windows_drive() { [[ "$1" == "$WINDOWS_BIN"/* ]]; }
    path=("$WINDOWS_BIN" $path)
    _dev_have_command npx
  '
  [ "$status" -eq 0 ]
}

@test "dev platform: WSL rejects a Windows program on any drive letter and by .exe name" {
  mkdir -p "$TEST_TEMP_DIR/win" "$TEST_TEMP_DIR/links"
  printf '#!/usr/bin/env bash\nexit 0\n' > "$TEST_TEMP_DIR/win/tool"
  cp "$TEST_TEMP_DIR/win/tool" "$TEST_TEMP_DIR/win/az.EXE"
  chmod +x "$TEST_TEMP_DIR/win/tool" "$TEST_TEMP_DIR/win/az.EXE"
  # A link whose own name ends in .exe, and one that leads to such a file.
  ln -s "$TEST_TEMP_DIR/win/tool" "$TEST_TEMP_DIR/links/docker.exe"
  ln -s "$TEST_TEMP_DIR/win/az.EXE" "$TEST_TEMP_DIR/links/az"
  # opt/app/../links reads as opt/links, but the link leads elsewhere.
  mkdir -p "$TEST_TEMP_DIR/app" "$TEST_TEMP_DIR/opt"
  ln -s "$TEST_TEMP_DIR/app" "$TEST_TEMP_DIR/opt/app"
  ln -s "$TEST_TEMP_DIR/win/az.EXE" "$TEST_TEMP_DIR/links/bq"
  run run_zsh '
    OSTYPE=linux-gnu
    _dev_host_wsl_version() { REPLY=wsl2; return 0; }
    local REPLY candidate
    for candidate in /mnt/C/Tools/gcloud /mnt/D/nodejs/npx \
      "$TEST_TEMP_DIR/links/docker.exe" "$TEST_TEMP_DIR/links/az" \
      "$TEST_TEMP_DIR/opt/app/../links/bq"; do
      _dev_command_unusable gcloud "$candidate"
      print -r -- "${candidate:t} $? $REPLY"
    done
    _dev_command_unusable gcloud "$TEST_TEMP_DIR/win/tool"
    print -r -- "native $?"
  '
  [ "$status" -eq 0 ]
  [ "$output" = "gcloud 0 windows
npx 0 windows
docker.exe 0 windows
az 0 windows
bq 0 windows
native 1" ]
}

@test "dev platform: a program installed or moved after Zsh listed its commands is found" {
  printf '#!/usr/bin/env bash\nexit 0\n' > "$HOME/later"
  chmod -- 755 "$HOME/later"
  run run_zsh '
    [[ -z "${commands[late-tool]-}" ]] || return 90
    command cp "$HOME/later" "$TEST_MOCK_BIN/late-tool" || return 91
    [[ -z "${commands[late-tool]-}" ]] || return 92
    local REPLY=kept
    _dev_have_command late-tool || return 93
    [[ "$REPLY" == kept ]] || return 94
    _dev_require_command late-tool || return 95
    _dev_external_command late-tool || return 96
    print -r -- "$REPLY"

    # The table can still name the place that a program left.
    command cp "$HOME/later" "$TEST_MOCK_BIN/fzf" || return 97
    hash fzf="$HOME/removed/fzf"
    _dev_have_command fzf || return 98
    path=("$HOME")
    hash fzf="$HOME/removed/fzf"
    _dev_have_command fzf && return 99
    fzf() { return 0; }
    _dev_have_command fzf
  '
  [ "$status" -eq 0 ]
  [ "$output" = "$TEST_MOCK_BIN/late-tool" ]
}

@test "dev platform: a directory named like a tool does not hide the program after it on PATH" {
  mkdir -p "$HOME/tools/ruff" "$HOME/later"
  printf '#!/usr/bin/env bash\nprintf "program %%s\\n" "$*"\n' > "$HOME/later/ruff"
  chmod -- 755 "$HOME/later/ruff"
  run run_zsh '
    path=("$HOME/tools" "$HOME/later" $path)
    # The table of commands names the directory, which is executable too.
    [[ "${commands[ruff]}" == "$HOME/tools/ruff" ]] || return 90
    _dev_external_command ruff || return 91
    print -r -- "$REPLY"
    _dev_run_with_timeout 5 ruff --version || return 92
    path=("$HOME/tools")
    _dev_have_command ruff
  '
  [ "$status" -eq 1 ]
  [ "$output" = "$HOME/later/ruff
program --version" ]
}

@test "dev platform: a tool below a relative PATH entry runs, and is the program that ZDX checks" {
  mkdir -p "$DEV_PROJECT/node_modules/tools" "$DEV_PROJECT/bin" "$HOME/later"
  printf '#!/usr/bin/env bash\nprintf "project %%s\\n" "$*"\n' \
    > "$DEV_PROJECT/node_modules/tools/ruff"
  printf '#!/usr/bin/env bash\nexit 97\n' > "$HOME/later/ruff"
  printf '#!/usr/bin/env bash\nexit 130\n' > "$DEV_PROJECT/bin/fzf"
  printf 'x = 1\n' > "$DEV_PROJECT/example.py"
  chmod -- 755 "$DEV_PROJECT/node_modules/tools/ruff" "$HOME/later/ruff"
  run run_zsh '
    cd "$DEV_PROJECT" || return 90
    # Zsh leaves a relative entry out of its commands table, so the table names
    # the later program although PATH selects the first one.
    path=(./node_modules/tools "$HOME/later" $path)
    [[ "${commands[ruff]}" == "$HOME/later/ruff" ]] || return 91
    _dev_external_command ruff || return 92
    print -r -- "${REPLY#$PWD/}"
    dev-run-ruff example.py 2>&1
    _dev_run_with_timeout 5 ruff --version

    path=(bin $path)
    local mode=""
    for mode in 755 777; do
      chmod -- "$mode" bin/fzf || return 93
      dev-menu > "$HOME/menu.out" 2>&1
      print -r -- "$mode menu=$?"
      command grep -F "Any user can write" "$HOME/menu.out"
    done
    true
  '
  [ "$status" -eq 0 ]
  local -a expected=(
    'node_modules/tools/ruff'
    'project check --no-fix --no-fix-only --no-cache example.py'
    'project --version'
    '755 menu=0'
    '777 menu=1'
  )
  local line
  for line in "${expected[@]}"; do
    printf '%s\n' "$output" | grep -Fxq -- "$line" || { echo "missing: $line"; return 1; }
  done
  [[ "$output" == *"Any user can write "*"/project/bin/fzf, so ZDX does not run it."* ]]
}

@test "dev platform: tool ownership follows a PATH entry that leaves a link with .." {
  mkdir -p "$TEST_TEMP_DIR/tfenv/current" "$TEST_TEMP_DIR/tfenv/bin" "$TEST_TEMP_DIR/opt"
  ln -s "$TEST_TEMP_DIR/tfenv/current" "$TEST_TEMP_DIR/opt/tfenv"
  local tool
  for tool in tfenv terraform tflint; do
    printf '#!/usr/bin/env bash\nexit 0\n' > "$TEST_TEMP_DIR/tfenv/bin/$tool"
    chmod -- 755 "$TEST_TEMP_DIR/tfenv/bin/$tool"
  done
  mkdir -p "$TEST_TEMP_DIR/later"
  printf '#!/usr/bin/env bash\nexit 97\n' > "$TEST_TEMP_DIR/later/terraform"
  chmod -- 755 "$TEST_TEMP_DIR/later/terraform"
  run run_zsh '
    local -a host_path=($path)
    # The text opt/tfenv/../bin reads as opt/bin, which does not exist.
    path=("$TEST_TEMP_DIR/opt/tfenv/../bin")
    _dev_detect_terraform_manager || return 91
    [[ "$(_dev_tflint_resolved_path)" -ef "$TEST_TEMP_DIR/tfenv/bin/tflint" ]] || return 92

    # A relative entry names the same programs.
    builtin cd -q -- "$TEST_TEMP_DIR/tfenv" || return 95
    path=(./bin)
    [[ "$(_dev_detect_terraform_manager)" == tfenv ]] || return 96
    [[ "$(_dev_tflint_resolved_path)" -ef "$TEST_TEMP_DIR/tfenv/bin/tflint" ]] || return 97

    # Zsh leaves that entry out of its table of commands. Filling the table
    # would make a later terraform the one that this shell runs.
    setopt NO_HASH_CMDS
    path=("$TEST_TEMP_DIR/opt/tfenv/../bin" "$TEST_TEMP_DIR/later" $host_path)
    [[ "$(_dev_detect_terraform_manager)" == tfenv ]] || return 93
    terraform || return 94
  '
  [ "$status" -eq 0 ]
  [ "$output" = tfenv ]
}

@test "dev platform: DrvFs mode refusals on WSL explain the supported remedies" {
  run run_zsh '
    OSTYPE=linux-gnu
    _dev_host_wsl_version() { REPLY=wsl2; return 0; }
    for candidate in /mnt/c/Users/demo/project /mnt/d /mnt/cdrom/x \
      /mnt/wsl/shared "$HOME/mnt/c/project"; do
      _dev_path_on_windows_drive "$candidate"
      print -r -- "$candidate:$?"
    done
  '
  [ "$status" -eq 0 ]
  printf '%s\n' "$output" | grep -Fxq '/mnt/c/Users/demo/project:0'
  printf '%s\n' "$output" | grep -Fxq '/mnt/d:0'
  printf '%s\n' "$output" | grep -Fxq '/mnt/cdrom/x:1'
  printf '%s\n' "$output" | grep -Fxq '/mnt/wsl/shared:1'
  printf '%s\n' "$output" | grep -Fxq "$HOME/mnt/c/project:1"

  printf '[project]\nname = "demo"\n' > "$DEV_PROJECT/pyproject.toml"
  mkdir -m 777 "$DEV_PROJECT/.dev-suite-backups"

  # DrvFs without metadata accepts chmod but keeps every mode at 777; the
  # project stands in for one below /mnt/c.
  run run_zsh '
    cd "$DEV_PROJECT"
    OSTYPE=linux-gnu
    _dev_host_wsl_version() { REPLY=wsl2; return 0; }
    _dev_path_on_windows_drive() { return 0; }
    command() {
      [[ "${1:-}" == chmod ]] && return 0
      builtin command "$@"
    }
    _dev_backup_pyproject
  '

  [ "$status" -eq 1 ]
  [[ "$output" == *"The backup directory must be private (mode 700)"* ]]
  [[ "$output" == *"Windows drive (DrvFs), which reports every file as mode 777"* ]]
  [[ "$output" == *"Linux home (~)"* ]]
  [[ "$output" == *'options = "metadata,umask=22,fmask=11"'* ]]
  [[ "$output" == *"wsl.exe --shutdown"* ]]
  [ -z "$(find "$DEV_PROJECT/.dev-suite-backups" -mindepth 1 -print -quit)" ]

  # The same refusal on native Linux names no WSL remedy.
  run run_zsh '
    cd "$DEV_PROJECT"
    OSTYPE=linux-gnu
    _dev_host_wsl_version() { REPLY=""; return 1; }
    _dev_path_on_windows_drive() { return 0; }
    command() {
      [[ "${1:-}" == chmod ]] && return 0
      builtin command "$@"
    }
    _dev_backup_pyproject
  '

  [ "$status" -eq 1 ]
  [[ "$output" == *"must be private (mode 700)"* ]]
  [[ "$output" != *"DrvFs"* ]]

  # A world-writable project directory refuses rollback with the same remedy.
  chmod -- 777 "$DEV_PROJECT"
  run run_zsh '
    cd "$DEV_PROJECT"
    OSTYPE=linux-gnu
    _dev_host_wsl_version() { REPLY=wsl2; return 0; }
    _dev_path_on_windows_drive() { return 0; }
    _dev_write_directory_identity "$PWD" "project directory"
  '
  chmod -- 755 "$DEV_PROJECT"

  [ "$status" -eq 1 ]
  [[ "$output" == *"Refusing a project directory that other users can write: $DEV_PROJECT."*"chmod -- go-w $DEV_PROJECT"* ]]
  [[ "$output" == *"Windows drive (DrvFs)"* ]]
}

# --- Group write access -------------------------------------------------------

@test "dev platform: a project and an environment written under umask 002 are used when the group is private" {
  printf 'version = 3.12.1\n' > "$DEV_PROJECT/pyvenv.cfg"
  printf '#!/bin/sh\nexit 0\n' > "$DEV_PROJECT/runner"
  local accounts expected probe='
    cd "$DEV_PROJECT" || return 90
    _dev_write_directory_identity "$PWD" "project directory" >/dev/null 2>&1
    print -rn -- "publish=$? "
    _dev_preview_exec_snapshot "$PWD/runner"
    print -rn -- "runner=$? "
    TMPDIR="$PWD"
    _dev_temp_root_identity "$TMPDIR" >/dev/null 2>&1
    print -r -- "workspace=$?"
  '
  # Control: nothing is group-writable. A host that already rejects this tree,
  # for example because another user owns an ancestor, cannot judge the groups.
  chmod -- 755 "$DEV_PROJECT" "$DEV_PROJECT/runner"
  use_test_accounts private
  run run_zsh "$probe"
  [ "$status" -eq 0 ]
  [ "$output" = 'publish=0 runner=0 workspace=0' ] \
    || skip "this host rejects an owner-writable tree here: $output"

  chmod -- 775 "$DEV_PROJECT" "$DEV_PROJECT/runner"
  for accounts in private shared; do
    use_test_accounts "$accounts"
    run run_zsh "$probe"
    [ "$status" -eq 0 ]
    expected='publish=0 runner=0 workspace=0'
    [[ "$accounts" == private ]] || expected='publish=1 runner=1 workspace=1'
    [ "$output" = "$expected" ]
  done
}

# --- macOS ------------------------------------------------------------------

@test "dev platform: macOS Command Line Tools placeholders are never run" {
  printf '[project]\nname = "demo"\n' > "$DEV_PROJECT/pyproject.toml"
  write_failing_xcode_select
  export PLACEHOLDER_RUN_LOG="$TEST_TEMP_DIR/placeholder-runs.log"

  run run_platform_zsh '
    cd "$DEV_PROJECT"
    OSTYPE=darwin23.0
    hash python3=/usr/bin/python3 git=/usr/bin/git
    command() {
      case "${1:-}:${2:-}" in
        -v:python3.1[1-5]|-v:uv) return 1 ;;
      esac
      case "${1:-}" in
        git|python3|/usr/bin/git|/usr/bin/python3)
          print -r -- "$*" >> "$PLACEHOLDER_RUN_LOG"
          ;;
      esac
      builtin command "$@"
    }
    _dev_have_command python3 && return 11
    _dev_have_command git && return 12
    _dev_python_toml_resolve && return 13
    _dev_require_command git
    print -r -- "git_status=$?"
    _dev_require_python_toml
    print -r -- "python_status=$?"
  '

  [ "$status" -eq 0 ]
  [[ "$output" == *"git_status=1"* ]]
  [[ "$output" == *"/usr/bin/git is the Apple Command Line Tools placeholder"* ]]
  [[ "$output" == *"xcode-select --install"* ]]
  [[ "$output" == *"python_status=1"* ]]
  [[ "$output" == *"brew install python@3.15"* ]]
  [ ! -e "$PLACEHOLDER_RUN_LOG" ]

  # uv would query the placeholder python3 too, so it may answer only with
  # its own installations.
  export UV_LOG="$TEST_TEMP_DIR/uv.log"
  cat > "$TEST_MOCK_BIN/uv" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$UV_LOG"
exit 2
EOF
  chmod +x "$TEST_MOCK_BIN/uv"
  run run_platform_zsh '
    cd "$DEV_PROJECT"
    OSTYPE=darwin23.0
    hash python3=/usr/bin/python3
    command() {
      case "${1:-}:${2:-}" in
        -v:python3.1[1-5]) return 1 ;;
      esac
      builtin command "$@"
    }
    _dev_python_toml_resolve
  '
  [ "$status" -eq 1 ]
  [ "$(cat "$UV_LOG")" = \
    "python find --system --no-project --python-preference only-managed >=3.11" ]
  rm "$TEST_MOCK_BIN/uv"

  # Health reports both gaps once, still without running a placeholder.
  run run_platform_zsh '
    cd "$DEV_PROJECT"
    OSTYPE=darwin23.0
    hash python3=/usr/bin/python3 git=/usr/bin/git
    command() {
      case "${1:-}:${2:-}" in
        -v:python3.1[1-5]|-v:uv) return 1 ;;
      esac
      case "${1:-}" in
        git|python3|/usr/bin/git|/usr/bin/python3)
          print -r -- "$*" >> "$PLACEHOLDER_RUN_LOG"
          ;;
      esac
      builtin command "$@"
    }
    _dev_pypi_check_connectivity() { return 0; }
    dev-check-health
  '

  [ "$status" -eq 1 ]
  [[ "$output" == *"pyproject.toml found but not parsed"* ]]
  [[ "$output" == *"git not found."* ]]
  [[ "$output" == *"Python 3.11+ with tomllib was not found for project metadata."* ]]
  [[ "$output" != *"could not be parsed safely"* ]]
  [ ! -e "$PLACEHOLDER_RUN_LOG" ]

  # Once xcode-select reports the tools, /usr/bin/git is the real Git.
  cat > "$TEST_MOCK_BIN/xcode-select" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$TEST_TEMP_DIR"
EOF
  run run_platform_zsh '
    OSTYPE=darwin23.0
    hash git=/usr/bin/git
    _dev_have_command git
  '
  [ "$status" -eq 0 ]
}

@test "dev platform: probe advice uses each platform's tools" {
  write_probe_curl_mock

  # BSD ping sets Don't Fragment with -D, and macOS keeps DNS in scutil.
  run run_zsh '
    export CURL_MOCK_STATUS=28 CURL_MOCK_WRITE="000 0.000 1 151.101.0.223"
    OSTYPE=darwin23.0
    _dev_pypi_check_connectivity
  '
  [ "$status" -eq 1 ]
  [[ "$output" == *"smaller MTU"* ]]
  [[ "$output" == *"ping -D -s 1364 -c1 pypi.org"* ]]
  [[ "$output" != *"-M do"* ]]
  [[ "$output" != *"eth0"* ]]

  run run_zsh '
    export CURL_MOCK_STATUS=6 CURL_MOCK_WRITE="000 0.000 0 "
    OSTYPE=darwin23.0
    _dev_pypi_check_connectivity
  '
  [ "$status" -eq 1 ]
  [[ "$output" == *"scutil --dns"* ]]
  [[ "$output" != *"resolv.conf"* ]]

  run run_zsh '
    export CURL_MOCK_STATUS=6 CURL_MOCK_WRITE="000 0.000 0 "
    OSTYPE=linux-gnu
    _dev_pypi_check_connectivity
  '
  [ "$status" -eq 1 ]
  [[ "$output" == *"/etc/resolv.conf"* ]]
  [[ "$output" != *"scutil"* ]]

  # WSL1 shares the Windows network stack: the eth0 remedy is WSL2-only.
  run run_zsh '
    export CURL_MOCK_STATUS=28 CURL_MOCK_WRITE="000 0.000 1 151.101.0.223"
    OSTYPE=linux-gnu
    _dev_host_wsl_version() { REPLY=wsl1; return 0; }
    _dev_pypi_check_connectivity
  '
  [ "$status" -eq 1 ]
  [[ "$output" == *"WSL1 shares the Windows network stack"* ]]
  [[ "$output" != *"eth0"* ]]
  [[ "$output" != *"WSL2"* ]]
}

@test "dev platform: Homebrew ownership follows the prefix that owns the binary" {
  export PATH_BREW_PREFIX="$TEST_TEMP_DIR/opt/homebrew"
  export OTHER_BREW_PREFIX="$TEST_TEMP_DIR/usr/local"
  export OTHER_BREW_LOG="$TEST_TEMP_DIR/other-brew.log"
  mkdir -p "$PATH_BREW_PREFIX/bin" "$OTHER_BREW_PREFIX/bin"

  # The brew on PATH reports its own prefix; the second installation's brew
  # must never run.
  cat > "$TEST_MOCK_BIN/brew" <<'EOF'
#!/usr/bin/env bash
if [[ "${1:-}" == "--prefix" ]]; then
  printf '%s\n' "$PATH_BREW_PREFIX"
  exit 0
fi
exit 97
EOF
  cat > "$OTHER_BREW_PREFIX/bin/brew" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$OTHER_BREW_LOG"
exit 97
EOF
  chmod +x "$TEST_MOCK_BIN/brew" "$OTHER_BREW_PREFIX/bin/brew"

  local tool version
  for tool in terraform tflint; do
    version=1.9.0
    [[ "$tool" == tflint ]] && version=0.61.0
    mkdir -p "$OTHER_BREW_PREFIX/Cellar/$tool/$version/bin"
    printf '#!/usr/bin/env bash\nexit 0\n' \
      > "$OTHER_BREW_PREFIX/Cellar/$tool/$version/bin/$tool"
    chmod +x "$OTHER_BREW_PREFIX/Cellar/$tool/$version/bin/$tool"
    ln -s "$OTHER_BREW_PREFIX/Cellar/$tool/$version/bin/$tool" \
      "$TEST_MOCK_BIN/$tool"
  done

  run run_zsh 'dev-update-terraform'
  [ "$status" -eq 0 ]
  [[ "$output" == *"Managed by the Homebrew at $OTHER_BREW_PREFIX, not the brew on PATH."* ]]
  [[ "$output" == *"$OTHER_BREW_PREFIX/bin/brew upgrade terraform"* ]]
  [[ "$output" != *"sys-menu update-brew"* ]]

  run run_zsh 'dev-update-tflint'
  [ "$status" -eq 0 ]
  [[ "$output" == *"$OTHER_BREW_PREFIX/bin/brew upgrade tflint"* ]]
  [ ! -e "$OTHER_BREW_LOG" ]

  # A keg outside any Homebrew installation proves no owner.
  rm "$OTHER_BREW_PREFIX/bin/brew"
  run run_zsh 'dev-update-tflint'
  [ "$status" -eq 1 ]
  [[ "$output" == *"could not prove that the active TFLint binary"* ]]
  [[ "$output" != *"Managed by"* ]]
}

# --- Publication ------------------------------------------------------------

@test "dev platform: a filesystem without hard links stops publication at once" {
  printf '[project]\nname = "demo"\n' > "$DEV_PROJECT/pyproject.toml"
  export LN_LOG="$TEST_TEMP_DIR/ln.log"

  run run_zsh '
    cd "$DEV_PROJECT"
    command() {
      if [[ "${1:-}" == ln ]]; then
        print -r -- "$*" >> "$LN_LOG"
        print -u2 -r -- "ln: failed to create hard link: Operation not permitted"
        return 1
      fi
      builtin command "$@"
    }
    _dev_backup_pyproject
    print -r -- "backup_status=$?"
    _dev_report_init "Health"
    _dev_report_save health.md
    print -r -- "report_status=$?"
  '

  [ "$status" -eq 0 ]
  [[ "$output" == *"backup_status=1"* ]]
  [[ "$output" == *"report_status=1"* ]]
  [[ "$output" == *"Could not publish the backup: its filesystem refused the hard link"* ]]
  [[ "$output" == *"Set DEV_BACKUP_DIR to a directory"* ]]
  [[ "$output" == *"Set DEV_REPORT_DIR to a directory"* ]]
  [[ "$output" != *"unique backup filename"* ]]
  [[ "$output" != *"unique report filename"* ]]
  # One attempt each, and the private temporaries are gone.
  [ "$(grep -c '' "$LN_LOG")" -eq 2 ]
  [ -z "$(find "$DEV_PROJECT/.dev-suite-backups" "$DEV_PROJECT/dev-suite-reports" \
    -mindepth 1 ! -name .gitignore -print -quit)" ]
}

# --- Menu marks -------------------------------------------------------------

@test "dev platform: Darwin and WSL menu marks appear only where a command cannot run" {
  printf '[project]\nname = "demo"\n' > "$DEV_PROJECT/pyproject.toml"
  printf '#!/usr/bin/env bash\nexit 0\n' > "$TEST_MOCK_BIN/curl"
  chmod +x "$TEST_MOCK_BIN/curl"
  write_failing_xcode_select
  export PYTHON_RUN_LOG="$TEST_TEMP_DIR/python-runs.log"

  # A Mac without the tools: python3 and git are placeholders and no other
  # candidate exists, so only the metadata commands are marked for Python.
  run run_platform_zsh '
    cd "$DEV_PROJECT"
    OSTYPE=darwin23.0
    hash python3=/usr/bin/python3 git=/usr/bin/git
    command() {
      case "${1:-}:${2:-}" in
        -v:python3.1[1-5]|-v:uv|-v:uvx) return 1 ;;
      esac
      [[ "${1:-}" == (python3*|/usr/bin/python3) ]] \
        && print -r -- "$*" >> "$PYTHON_RUN_LOG"
      builtin command "$@"
    }
    _dev_menu_rows
  '

  [ "$status" -eq 0 ]
  printf '%s\n' "$output" | grep -Fq \
    '  ○ Update Project Dependencies (missing: uv, Python 3.11+)|dev-update-deps|'
  printf '%s\n' "$output" | grep -Fq \
    '  ○ Update Pre-commit Hooks (missing: uv, Python 3.11+)|dev-update-precommit|'
  printf '%s\n' "$output" | grep -Fq \
    '  ○ List Outdated Dependencies (missing: uv, Python 3.11+)|dev-check-outdated|'
  printf '%s\n' "$output" | grep -Fq \
    '  ○ Update GitHub Actions (missing: git, Python 3.11+)|dev-update-actions|'
  [ "$(printf '%s\n' "$output" | grep -c 'Python 3.11+')" -eq 4 ]
  printf '%s\n' "$output" | grep -Fq '  Inspect Python Project Health|dev-check-health|'
  [ ! -e "$PYTHON_RUN_LOG" ]

  # A Homebrew python3.12 is a candidate: the Python mark disappears.
  printf '#!/usr/bin/env bash\nexit 0\n' > "$TEST_MOCK_BIN/python3.12"
  chmod +x "$TEST_MOCK_BIN/python3.12"
  run run_platform_zsh '
    cd "$DEV_PROJECT"
    OSTYPE=darwin23.0
    hash python3=/usr/bin/python3
    command() {
      case "${1:-}:${2:-}" in
        -v:python3.1[1345]|-v:uv|-v:uvx) return 1 ;;
      esac
      builtin command "$@"
    }
    _dev_menu_rows
  '

  [ "$status" -eq 0 ]
  printf '%s\n' "$output" | grep -Fq \
    '  ○ Update Project Dependencies (missing: uv)|dev-update-deps|'
  [[ "$output" != *"Python 3.11+"* ]]

  # On WSL a Windows-only markdownlint marks its row; a Linux build does not.
  : > "$DEV_PROJECT/README.md"
  mkdir "$HOME/windows"
  printf '#!/usr/bin/env bash\nexit 97\n' > "$HOME/windows/markdownlint"
  chmod +x "$HOME/windows/markdownlint"
  run run_platform_zsh '
    cd "$DEV_PROJECT"
    OSTYPE=linux-gnu
    DEV_ALLOW_EPHEMERAL=0
    _dev_host_wsl_version() { REPLY=wsl2; return 0; }
    _dev_path_on_windows_drive() { [[ "$1" == "$HOME/windows/"* ]]; }
    path=("$HOME/windows" $path)
    _dev_menu_rows
  '

  [ "$status" -eq 0 ]
  printf '%s\n' "$output" | grep -Fq \
    '  ○ Lint Markdown (missing: markdownlint)|dev-run-markdownlint|'
  ! printf '%s\n' "$output" | grep -Fq 'Python 3.11+' || false

  printf '#!/usr/bin/env bash\nexit 0\n' > "$TEST_MOCK_BIN/markdownlint"
  chmod +x "$TEST_MOCK_BIN/markdownlint"
  run run_platform_zsh '
    cd "$DEV_PROJECT"
    OSTYPE=linux-gnu
    _dev_host_wsl_version() { REPLY=wsl2; return 0; }
    _dev_menu_rows
  '

  [ "$status" -eq 0 ]
  printf '%s\n' "$output" | grep -Fq '  Lint Markdown|dev-run-markdownlint|'
}

@test "dev platform: a Windows launcher in node_modules is skipped on WSL" {
  : > "$DEV_PROJECT/README.md"
  mkdir -p "$DEV_PROJECT/node_modules/.bin"
  printf '#!/usr/bin/env bash\necho "Windows launcher ran"\n' \
    > "$DEV_PROJECT/node_modules/launcher.exe"
  chmod +x "$DEV_PROJECT/node_modules/launcher.exe"
  ln -s ../launcher.exe "$DEV_PROJECT/node_modules/.bin/markdownlint"
  printf '#!/usr/bin/env bash\necho "Linux markdownlint ran"\n' \
    > "$TEST_MOCK_BIN/markdownlint"
  chmod +x "$TEST_MOCK_BIN/markdownlint"

  run run_zsh '
    cd "$DEV_PROJECT"
    OSTYPE=linux-gnu
    _dev_host_wsl_version() { REPLY=wsl2; return 0; }
    dev-run-markdownlint
  '

  [ "$status" -eq 0 ]
  [[ "$output" == *"Linux markdownlint ran"* ]]
  [[ "$output" != *"Windows launcher ran"* ]]
  [[ "$output" == *"node_modules/.bin/markdownlint is a Windows program"* ]]

  # The menu mark agrees with the runner. Only the mock directory supplies
  # programs here, so a host markdownlint cannot answer for the launcher.
  local probe='
    cd "$DEV_PROJECT"
    OSTYPE=linux-gnu
    DEV_ALLOW_EPHEMERAL=0
    _dev_host_wsl_version() { REPLY=wsl2; return 0; }
    path=("$TEST_MOCK_BIN")
    _dev_node_tool_available markdownlint
  '
  run run_zsh "$probe"
  [ "$status" -eq 0 ]
  rm "$TEST_MOCK_BIN/markdownlint"
  run run_zsh "$probe"
  [ "$status" -eq 1 ]
}

@test "dev platform: a Windows launcher in the project environment is skipped on WSL" {
  mkdir -p "$DEV_PROJECT/.venv/bin"
  printf '%s\n' '[project]' 'dependencies = ["ruff>=1.0"]' \
    > "$DEV_PROJECT/pyproject.toml"
  : > "$DEV_PROJECT/stubs.pyi"
  # An interpreter that passes the environment check, lacks the ruff module
  # and verifies the shebang of the fallback executable with the host Python.
  {
    printf '#!%s\n' "$BASH"
    cat <<'PYTHON'
case "$1" in
  *.exe) printf 'ran\n' >> "$HOME/windows-runs"; exit 0 ;;
esac
case "$3" in
  *submodule_search_locations*) exit 1 ;;
  *header.startswith*) exec "$HOST_PYTHON" -I -S "${@:2}" ;;
esac
PYTHON
  } > "$DEV_PROJECT/.venv/bin/python"
  printf '#!%s\n' "$DEV_PROJECT/.venv/bin/python" \
    > "$DEV_PROJECT/.venv/bin/runner.exe"
  chmod -- 755 "$DEV_PROJECT/.venv/bin/python" "$DEV_PROJECT/.venv/bin/runner.exe"
  ln -s runner.exe "$DEV_PROJECT/.venv/bin/ruff"
  HOST_PYTHON=$(_zdx_test_python_path)
  export HOST_PYTHON

  run run_zsh '
    cd "$DEV_PROJECT" || return 91
    OSTYPE=linux-gnu
    _dev_host_wsl_version() { REPLY=wsl2; return 0; }
    _dev_menu_probe_project_executable ruff && print -r -- menu-offers-it
    dev-run-ruff stubs.pyi
  '
  [ "$status" -ne 0 ]
  [ ! -e "$HOME/windows-runs" ]
  [[ "$output" == *".venv/bin/ruff is a Windows program"* ]]
  [[ "$output" != *"Using the exact project executable"* ]]
  [[ "$output" != *menu-offers-it* ]]

  # The same environment off WSL keeps the executable.
  run run_zsh '
    cd "$DEV_PROJECT" || return 91
    OSTYPE=linux-gnu
    _dev_host_wsl_version() { return 1; }
    _dev_menu_probe_project_executable ruff || return 92
    dev-run-ruff stubs.pyi || return 1
  '
  # A sandbox path with a space does not fit a shebang, so this control checks
  # which program was selected and not its result.
  [ "$status" -ne 92 ]
  [[ "$output" == *"Using the exact project executable: .venv/bin/ruff"* ]]
}

@test "dev platform: the placeholder hint keeps the first reason without a second query" {
  # The first query reports no developer directory; a later one would be
  # interrupted.
  cat > "$TEST_MOCK_BIN/xcode-select" <<'EOF'
#!/usr/bin/env bash
printf 'query\n' >> "$HOME/queries"
[[ $(wc -l < "$HOME/queries") -eq 1 ]] || exit 143
exit 1
EOF
  chmod +x "$TEST_MOCK_BIN/xcode-select"

  run run_zsh '
    cd "$DEV_PROJECT"
    OSTYPE=darwin23.0
    hash git=/usr/bin/git
    _dev_require_command git
  '

  [ "$status" -eq 1 ]
  [[ "$output" == *"xcode-select --install"* ]]
  [ "$(wc -l < "$HOME/queries" | tr -d ' ')" -eq 1 ]
}
