#!/usr/bin/env bats
# shellcheck disable=SC2016,SC2030,SC2031

setup() {
  load test_helper
  export TOOLCHAIN_LOG="$TEST_TEMP_DIR/toolchain.log"
  export TMPDIR="$TEST_TEMP_DIR/tmp"
  export TOOLCHAIN_BREW_PREFIX="$TEST_TEMP_DIR/brew"
  mkdir -m 700 "$TMPDIR"
  mkdir -m 700 "$TOOLCHAIN_BREW_PREFIX"
  : > "$TOOLCHAIN_LOG"
  cat > "$TEST_MOCK_BIN/brew" <<'EOF'
#!/usr/bin/env zsh
case "$*" in
  --prefix) print -r -- "$TOOLCHAIN_BREW_PREFIX" ;;
  'list --formula') ;;
  *) exit 1 ;;
esac
EOF
  chmod +x "$TEST_MOCK_BIN/brew"
}

teardown() {
  cleanup_sandbox
}

write_fnm() {
  cat > "$TEST_MOCK_BIN/fnm" <<'EOF'
#!/usr/bin/env zsh
print -r -- "fnm:$*" >> "$TOOLCHAIN_LOG"
case "$*" in
  'install --lts')
    : > "$HOME/node-installed"
    exit "${NODE_INSTALL_STATUS:-0}"
    ;;
  'use lts-latest') exit "${NODE_USE_STATUS:-0}" ;;
  'default lts-latest') exit "${NODE_DEFAULT_STATUS:-0}" ;;
  current)
    if [[ -n "${NODE_BEFORE_VERSION:-}" && ! -e "$HOME/node-installed" ]]; then
      print -r -- "$NODE_BEFORE_VERSION"
      exit 0
    fi
    print -r -- "${NODE_CURRENT_VERSION-v22.1.0}"
    exit "${NODE_CURRENT_STATUS:-0}"
    ;;
  *) exit 97 ;;
esac
EOF
  chmod +x "$TEST_MOCK_BIN/fnm"
}

run_nvm_update() {
  run_zsh '
    export NVM_DIR="$HOME/.nvm"
    mkdir -p "$NVM_DIR"
    command() {
      [[ "$1 $2" == "-v fnm" ]] && return 1
      builtin command "$@"
    }
    nvm() {
      print -r -- "nvm:$*" >> "$TOOLCHAIN_LOG"
      case "$*" in
        "install --lts")
          : > "$HOME/node-installed"
          return "${NODE_INSTALL_STATUS:-0}"
          ;;
        "version lts/*")
          print -r -- "${NODE_CURRENT_VERSION-v22.1.0}"
          return "${NODE_CURRENT_STATUS:-0}"
          ;;
        "alias default v22.1.0") return "${NODE_DEFAULT_STATUS:-0}" ;;
        "use v22.1.0") return "${NODE_USE_STATUS:-0}" ;;
        current)
          if [[ -n "${NODE_BEFORE_VERSION:-}" && ! -e "$HOME/node-installed" ]]; then
            print -r -- "$NODE_BEFORE_VERSION"
          else
            print -r -- "${NODE_ACTIVE_VERSION-v22.1.0}"
          fi
          ;;
        *) return 97 ;;
      esac
    }
    update-node
  '
}

# Creates an nvm runtime with npm, corepack, and the given global packages,
# each a plain name or @scope/name.
# Usage: make_nvm_runtime <version> [package...]
make_nvm_runtime() {
  local runtime="$HOME/.nvm/versions/node/$1" package
  shift
  mkdir -p "$runtime/lib/node_modules/npm" \
    "$runtime/lib/node_modules/corepack"
  for package in "$@"; do
    mkdir -p "$runtime/lib/node_modules/$package"
  done
}

# update-node through a stateful nvm: the default before the update is
# NODE_PREVIOUS_DEFAULT, and the latest LTS installs as v22.1.0. An uninstall
# is never expected.
run_nvm_migration_update() {
  run_zsh '
    export NVM_DIR="$HOME/.nvm"
    mkdir -p "$NVM_DIR/versions/node"
    command() {
      [[ "$1 $2" == "-v fnm" ]] && return 1
      builtin command "$@"
    }
    nvm() {
      print -r -- "nvm:$*" >> "$TOOLCHAIN_LOG"
      local versions="$NVM_DIR/versions/node"
      case "$*" in
        "version default")
          [[ -n "${NODE_PREVIOUS_DEFAULT:-}" ]] || return 3
          print -r -- "$NODE_PREVIOUS_DEFAULT"
          ;;
        "install --lts")
          mkdir -p "$versions/v22.1.0/lib/node_modules/npm" \
            "$versions/v22.1.0/lib/node_modules/corepack"
          : > "$HOME/node-installed"
          ;;
        "version lts/*") print -r -- v22.1.0 ;;
        "alias default v22.1.0"|"use v22.1.0") ;;
        current)
          if [[ -e "$HOME/node-installed" ]]; then
            print -r -- v22.1.0
          else
            print -r -- "${NODE_PREVIOUS_DEFAULT:-none}"
          fi
          ;;
        "reinstall-packages "*)
          (( ${NODE_REINSTALL_STATUS:-0} == 0 )) \
            || return "$NODE_REINSTALL_STATUS"
          cp -R "$versions/$2/lib/node_modules/." \
            "$versions/v22.1.0/lib/node_modules/"
          ;;
        *) return 97 ;;
      esac
    }
    update-node
  '
}

write_brew_uv() {
  mkdir -p "$TOOLCHAIN_BREW_PREFIX/Cellar/uv/1.2.3/bin" \
    "$TOOLCHAIN_BREW_PREFIX/bin"
  cat > "$TOOLCHAIN_BREW_PREFIX/Cellar/uv/1.2.3/bin/uv" <<'EOF'
#!/usr/bin/env zsh
if [[ "$*" == --version ]]; then
  print -r -- 'uv 1.2.3'
  exit "${UV_VERSION_STATUS:-0}"
fi
print -r -- "unexpected-self-update:$*" >> "$TOOLCHAIN_LOG"
exit 97
EOF
  chmod +x "$TOOLCHAIN_BREW_PREFIX/Cellar/uv/1.2.3/bin/uv"
  ln -s "$TOOLCHAIN_BREW_PREFIX/Cellar/uv/1.2.3/bin/uv" \
    "$TOOLCHAIN_BREW_PREFIX/bin/uv"
  cat > "$TEST_MOCK_BIN/brew" <<'EOF'
#!/usr/bin/env zsh
case "$*" in
  --prefix) print -r -- "$TOOLCHAIN_BREW_PREFIX" ;;
  'upgrade --no-ask uv')
    if IFS= read -r unexpected_input; then
      print -r -- unexpected-stdin >> "$TOOLCHAIN_LOG"
      exit 98
    fi
    print -r -- "brew:$*|auto=${HOMEBREW_NO_AUTO_UPDATE:-}|analytics=${HOMEBREW_NO_ANALYTICS:-}|retries=${HOMEBREW_CURL_RETRIES:-}" >> "$TOOLCHAIN_LOG"
    if [[ -n "${UV_RELINK_TARGET:-}" ]]; then
      ln -sf "$UV_RELINK_TARGET" "$TOOLCHAIN_BREW_PREFIX/bin/uv"
    fi
    exit "${UV_BREW_STATUS:-0}"
    ;;
  *)
    print -r -- "unexpected-brew:$*" >> "$TOOLCHAIN_LOG"
    exit 97
    ;;
esac
EOF
  chmod +x "$TEST_MOCK_BIN/brew"
}

@test "sys toolchain: fnm use failure preserves installation and still sets the default" {
  write_fnm
  export NODE_USE_STATUS=42
  run run_zsh 'update-node'
  [ "$status" -eq 1 ]
  grep -qx 'fnm:default lts-latest' "$TOOLCHAIN_LOG"
  [[ "$output" == *"activation failed"* ]]
  [[ "$output" != *"installed and set as default"* ]]
}

@test "sys toolchain: fnm default failure still attempts activation" {
  write_fnm
  export NODE_DEFAULT_STATUS=42
  run run_zsh 'update-node'
  [ "$status" -eq 1 ]
  grep -qx 'fnm:use lts-latest' "$TOOLCHAIN_LOG"
  [[ "$output" == *"default selection failed"* ]]
  [[ "$output" != *"installed and set as default"* ]]
}

@test "sys toolchain: fnm success requires a usable current version" {
  write_fnm
  export NODE_CURRENT_VERSION=system
  run run_zsh 'update-node'
  [ "$status" -eq 1 ]
  [[ "$output" == *"could not verify"* ]]

  export NODE_CURRENT_VERSION=v22.1.0 NODE_CURRENT_STATUS=42
  run run_zsh 'update-node'
  [ "$status" -eq 1 ]
  [[ "$output" != *"installed and set as default"* ]]
}

@test "sys toolchain: fnm reports completion after all phases succeed" {
  write_fnm
  run run_zsh '
    fnm() { print -r -- unexpected-fnm-function >> "$TOOLCHAIN_LOG"; return 97; }
    update-node
  '
  [ "$status" -eq 0 ]
  grep -qx 'fnm:install --lts' "$TOOLCHAIN_LOG"
  grep -qx 'fnm:use lts-latest' "$TOOLCHAIN_LOG"
  grep -qx 'fnm:default lts-latest' "$TOOLCHAIN_LOG"
  [[ "$(cat "$TOOLCHAIN_LOG")" != *unexpected-fnm-function* ]]
  [[ "$output" == \
    *"Node.js LTS (v22.1.0) is already installed and active as the default."* ]]

  rm -f "$HOME/node-installed"
  export NODE_BEFORE_VERSION=v20.11.0
  run run_zsh 'update-node'
  [ "$status" -eq 0 ]
  [[ "$output" == \
    *"Node.js LTS (v22.1.0) installed and set as default (was v20.11.0)."* ]]
}

@test "sys toolchain: nvm default failure does not discard successful activation" {
  export NODE_DEFAULT_STATUS=42
  run run_nvm_update
  [ "$status" -eq 1 ]
  grep -qx 'nvm:use v22.1.0' "$TOOLCHAIN_LOG"
  [[ "$output" == *"default selection failed"* ]]
  [[ "$output" != *"installed and set as default"* ]]
}

@test "sys toolchain: nvm activation failure remains visible" {
  export NODE_USE_STATUS=42
  run run_nvm_update
  [ "$status" -eq 1 ]
  grep -qx 'nvm:alias default v22.1.0' "$TOOLCHAIN_LOG"
  [[ "$output" == *"activation failed"* ]]
  [[ "$output" != *"installed and set as default"* ]]
}

@test "sys toolchain: nvm rejects an unavailable or failed LTS version probe" {
  export NODE_CURRENT_VERSION=N/A
  run run_nvm_update
  [ "$status" -eq 1 ]
  [ "$(grep -cE '^nvm:(alias|use)' "$TOOLCHAIN_LOG")" -eq 0 ]

  export NODE_CURRENT_VERSION=v22.1.0 NODE_CURRENT_STATUS=42
  run run_nvm_update
  [ "$status" -eq 1 ]
  [ "$(grep -cE '^nvm:(alias|use)' "$TOOLCHAIN_LOG")" -eq 0 ]
}

@test "sys toolchain: nvm verifies activation and reports successful completion" {
  run run_nvm_update
  [ "$status" -eq 0 ]
  [[ "$output" == \
    *"Node.js LTS (v22.1.0) is already installed and active as the default."* ]]
  # nvm's own alias and activation output stays captured on success.
  [[ "$output" == *'$ nvm use v22.1.0  (output shown on failure)'* ]]

  rm -f "$HOME/node-installed"
  export NODE_BEFORE_VERSION=v20.11.0
  run run_nvm_update
  [ "$status" -eq 0 ]
  [[ "$output" == \
    *"Node.js LTS (v22.1.0) installed and set as default (was v20.11.0)."* ]]

  export NODE_ACTIVE_VERSION=v20.0.0
  run run_nvm_update
  [ "$status" -eq 1 ]
  [[ "$output" == *"could not verify"* ]]
}

@test "sys toolchain: nvm carries global packages into a fresh default" {
  make_nvm_runtime v22.0.0 cli-tool @scope/agent
  export NODE_PREVIOUS_DEFAULT=v22.0.0

  run run_nvm_migration_update

  [ "$status" -eq 0 ]
  grep -qx 'nvm:reinstall-packages v22.0.0' "$TOOLCHAIN_LOG"
  [ "$(grep -c '^nvm:uninstall' "$TOOLCHAIN_LOG")" -eq 0 ]
  [ -d "$HOME/.nvm/versions/node/v22.1.0/lib/node_modules/@scope/agent" ]
  [ -d "$HOME/.nvm/versions/node/v22.1.0/lib/node_modules/cli-tool" ]
  [ -d "$HOME/.nvm/versions/node/v22.0.0" ]
  [[ "$output" == \
    *"Reinstalling 2 global packages from v22.0.0 into v22.1.0..."* ]]
  [[ "$output" == *"clean-system removes v22.0.0 once nothing needs it."* ]]
  [[ "$output" == \
    *"Node.js LTS (v22.1.0) installed and set as default (was v22.0.0)."* ]]
}

@test "sys toolchain: a failed package migration keeps the update and names the fix" {
  make_nvm_runtime v22.0.0 cli-tool @scope/agent
  export NODE_PREVIOUS_DEFAULT=v22.0.0 NODE_REINSTALL_STATUS=42

  run run_nvm_migration_update

  [ "$status" -eq 0 ]
  # The listing order follows the locale's collation.
  [[ "$output" == *"Some global npm packages of v22.0.0 are missing from v22.1.0 ("*"@scope/agent"*")."* ]]
  [[ "$output" == *"Some global npm packages of v22.0.0 are missing from v22.1.0 ("*"cli-tool"*")."* ]]
  [[ "$output" == *"Finish it: nvm use v22.1.0 && nvm reinstall-packages v22.0.0"* ]]
  [[ "$output" == *"installed and set as default (was v22.0.0)."* ]]
  [ "$(grep -c '^nvm:uninstall' "$TOOLCHAIN_LOG")" -eq 0 ]
  [ -d "$HOME/.nvm/versions/node/v22.0.0/lib/node_modules/cli-tool" ]
}

@test "sys toolchain: nvm never reinstalls into a default with its own packages" {
  make_nvm_runtime v22.0.0 cli-tool
  make_nvm_runtime v22.1.0 other-tool
  export NODE_PREVIOUS_DEFAULT=v22.0.0

  run run_nvm_migration_update

  [ "$status" -eq 0 ]
  [ "$(grep -c '^nvm:reinstall-packages' "$TOOLCHAIN_LOG")" -eq 0 ]
  [ ! -e "$HOME/.nvm/versions/node/v22.1.0/lib/node_modules/cli-tool" ]
  [[ "$output" == *"v22.1.0 lacks global packages of v22.0.0 (cli-tool)."* ]]
  [[ "$output" == *"nvm use v22.1.0 && nvm reinstall-packages v22.0.0"* ]]
}

@test "sys toolchain: nvm carries packages from another release line" {
  make_nvm_runtime v20.5.0 cli-tool
  export NODE_PREVIOUS_DEFAULT=v20.5.0

  run run_nvm_migration_update

  [ "$status" -eq 0 ]
  grep -qx 'nvm:reinstall-packages v20.5.0' "$TOOLCHAIN_LOG"
  [ -d "$HOME/.nvm/versions/node/v22.1.0/lib/node_modules/cli-tool" ]
  # Another release line is never superseded, so no cleanup is suggested.
  [[ "$output" != *"clean-system removes"* ]]
}

@test "sys toolchain: an unchanged nvm default carries nothing over" {
  make_nvm_runtime v22.1.0 cli-tool
  export NODE_PREVIOUS_DEFAULT=v22.1.0

  run run_nvm_migration_update

  [ "$status" -eq 0 ]
  [ "$(grep -c '^nvm:reinstall-packages' "$TOOLCHAIN_LOG")" -eq 0 ]
  [[ "$output" == \
    *"Node.js LTS (v22.1.0) is already installed and active as the default."* ]]
  [[ "$output" != *"clean-system removes"* ]]
}

@test "sys toolchain: direct Homebrew uv update targets uv and stays aggregate-deduplicated" {
  write_brew_uv
  run run_zsh '
    PATH="$TOOLCHAIN_BREW_PREFIX/bin:$PATH"
    update-uv-system <<< unexpected-input || return $?
    ! _sys_step_applies update-uv-system
  '
  [ "$status" -eq 0 ]
  [ "$(cat "$TOOLCHAIN_LOG")" = \
    'brew:upgrade --no-ask uv|auto=1|analytics=1|retries=0' ]
  [[ "$output" == *"uv is already up to date (1.2.3)."* ]]
}

@test "sys toolchain: Homebrew uv failure never falls through to self-update" {
  write_brew_uv
  export UV_BREW_STATUS=42
  run run_zsh 'PATH="$TOOLCHAIN_BREW_PREFIX/bin:$PATH"; update-uv-system'
  [ "$status" -eq 1 ]
  [[ "$(cat "$TOOLCHAIN_LOG")" != *unexpected* ]]
  [[ "$output" != *"uv updated"* ]]
}

@test "sys toolchain: Homebrew uv verification follows the replaced Cellar target" {
  write_brew_uv
  mkdir -p "$TOOLCHAIN_BREW_PREFIX/Cellar/uv/1.2.4/bin"
  export UV_RELINK_TARGET="$TOOLCHAIN_BREW_PREFIX/Cellar/uv/1.2.4/bin/uv"
  cat > "$UV_RELINK_TARGET" <<'EOF'
#!/usr/bin/env zsh
[[ "$*" == --version ]] || exit 97
print -r -- 'uv 1.2.4'
EOF
  chmod +x "$UV_RELINK_TARGET"
  run run_zsh 'PATH="$TOOLCHAIN_BREW_PREFIX/bin:$PATH"; update-uv-system'
  [ "$status" -eq 0 ]
  [[ "$output" == *"uv updated through Homebrew: 1.2.3 → 1.2.4."* ]]
}

# Records <directory> below <config home> as the standalone installation of uv.
# Usage: write_uv_receipt <directory> [config home]
write_uv_receipt() {
  local config="${2:-$HOME/.config}/uv"
  mkdir -p "$config"
  printf '{"binaries":["uv","uvx"],"install_layout":"flat","install_prefix":"%s","modify_path":true,"version":"1.2.3"}\n' \
    "$1" > "$config/uv-receipt.json"
}

write_standalone_uv() {
  cat > "$TEST_MOCK_BIN/uv" <<'EOF'
#!/usr/bin/env zsh
[[ "$*" != 'self update' ]] || print -r -- self-update >> "$TOOLCHAIN_LOG"
print -r -- 'uv 1.2.3'
EOF
  chmod +x "$TEST_MOCK_BIN/uv"
}

@test "sys toolchain: only the uv that its own installer recorded updates itself" {
  write_standalone_uv
  local program='
    local -i applies=0
    local -a reply=()
    _sys_step_applies update-uv-system || applies=$?
    _sys_step_exec update-uv-system || return $?
    print -r -- "applies:$applies outcome:${reply[1]}"
  '

  # A package manager leaves no receipt, and a standalone copy that was
  # removed leaves the receipt of another directory.
  local receipt
  for receipt in absent stale; do
    [ "$receipt" = absent ] || write_uv_receipt "$HOME/.local/bin"
    run run_zsh "$program"
    [ "$status" -eq 0 ]
    [[ "$output" == *"applies:1 outcome:skipped"* ]]
    [[ "$output" == *"Update it using the same method you originally used to install it."* ]]
    [ ! -s "$TOOLCHAIN_LOG" ]
  done

  # A brace in the directory name is not part of the receipt's structure.
  mkdir "$HOME/uv}tools"
  cp "$TEST_MOCK_BIN/uv" "$HOME/uv}tools/uv"
  write_uv_receipt "$HOME/uv}tools"
  # Neither is one in a string with an escaped quote.
  local text
  for text in '' '\"' '\"}{{'; do
    [ -z "$text" ] || printf '{"note":"%s",%s\n' "$text" \
      "$(sed 's/^{//' "$HOME/.config/uv/uv-receipt.json")" > "$HOME/receipt"
    [ -z "$text" ] || mv -f "$HOME/receipt" "$HOME/.config/uv/uv-receipt.json"
    run run_zsh 'path=("$HOME/uv}tools" $path); '"$program"
    [ "$status" -eq 0 ]
    [[ "$output" == *"applies:0 outcome:current"* ]] || { printf '%s: %s\n' "$text" "$output"; false; }
  done

  # uv looks below XDG_CONFIG_HOME first. An older layout records the parent
  # of the bin directory.
  export XDG_CONFIG_HOME="$HOME/xdg"
  for receipt in "$TEST_MOCK_BIN" "${TEST_MOCK_BIN%/*}"; do
    write_uv_receipt "$receipt" "$XDG_CONFIG_HOME"
    : > "$TOOLCHAIN_LOG"
    run run_zsh "$program"
    [ "$status" -eq 0 ]
    [[ "$output" == *"applies:0 outcome:current"* ]]
    [ "$(cat "$TOOLCHAIN_LOG")" = self-update ]
  done
}

@test "sys toolchain: a uv receipt that cannot be read in full blocks the uv step" {
  write_standalone_uv
  export XDG_CONFIG_HOME="$HOME/xdg"
  local receipt="$XDG_CONFIG_HOME/uv/uv-receipt.json" complete state
  # uv reads only the first receipt it finds, so this one never decides.
  write_uv_receipt "$TEST_MOCK_BIN"
  write_uv_receipt "$TEST_MOCK_BIN" "$XDG_CONFIG_HOME"
  complete=$(cat "$receipt")
  for state in empty cut cut-after-object cut-with-brace cut-with-quote cut-in-string escaped \
    long directory unreadable unsearchable hidden; do
    case "$state" in
      empty) : > "$receipt" ;;
      cut) printf '%s\n' "${complete%,*}" > "$receipt" ;;
      cut-after-object) printf '%s\n' "${complete%\}},\"source\":{\"name\":\"uv\"}" > "$receipt" ;;
      cut-with-brace) printf '{"note":"}",%s\n' "${complete:1:${#complete}-2}" > "$receipt" ;;
      cut-with-quote) printf '{"note":"\\"",%s\n' "${complete:1:${#complete}-2}" > "$receipt" ;;
      cut-in-string) printf '%s,"note":"}\n' "${complete%\}}" > "$receipt" ;;
      escaped) write_uv_receipt "$TEST_MOCK_BIN\\u0000" "$XDG_CONFIG_HOME" ;;
      long) printf '{"padding":"%20000s",%s\n' '' "${complete#\{}" > "$receipt" ;;
      directory) rm -- "$receipt" && mkdir -- "$receipt" ;;
      unreadable)
        rmdir -- "$receipt"
        write_uv_receipt "$TEST_MOCK_BIN" "$XDG_CONFIG_HOME"
        # Root reads every file.
        [ "$(id -u)" -ne 0 ] || break
        chmod -- 000 "$receipt"
        ;;
      unsearchable) chmod -- 000 "${receipt%/*}" ;;
      hidden) chmod -- 000 "$XDG_CONFIG_HOME" ;;
    esac
    # The step stays in the plan, so that the other updates still run.
    run run_zsh '
      local -i applies=0 update_rc=0
      local -a reply=()
      _sys_step_applies update-uv-system || applies=$?
      _sys_step_exec update-uv-system || update_rc=$?
      print -r -- "applies:$applies update:$update_rc ${reply[1]-}"
    '
    chmod -- 700 "$XDG_CONFIG_HOME"
    chmod -- 700 "${receipt%/*}"
    [ "$status" -eq 0 ]
    [[ "$output" == *"applies:0 update:1 blocked"* ]] || { printf '%s: %s\n' "$state" "$output" >&2; false; }
    [[ "$output" == *"The uv installation receipt is unreadable or incomplete: $receipt"* ]]
    [ ! -s "$TOOLCHAIN_LOG" ]
  done
}

@test "sys toolchain: uv self-update requires a successful version probe" {
  cat > "$TEST_MOCK_BIN/uv" <<'EOF'
#!/usr/bin/env zsh
if [[ "$*" == 'self update' ]]; then
  print -r -- self-update >> "$TOOLCHAIN_LOG"
  exit 0
fi
print -r -- 'uv 1.2.3'
exit 42
EOF
  chmod +x "$TEST_MOCK_BIN/uv"
  write_uv_receipt "$TEST_MOCK_BIN"
  run run_zsh 'update-uv-system'
  [ "$status" -eq 1 ]
  [ "$(cat "$TOOLCHAIN_LOG")" = self-update ]
  [[ "$output" == *"could not verify its version"* ]]
  [[ "$output" != *"uv updated"* ]]
}

@test "sys toolchain: Homebrew uv success requires a working updated executable" {
  write_brew_uv
  export UV_VERSION_STATUS=42
  run run_zsh 'PATH="$TOOLCHAIN_BREW_PREFIX/bin:$PATH"; update-uv-system'
  [ "$status" -eq 1 ]
  [[ "$output" == *"could not verify"* ]]
  [[ "$output" != *"uv updated"* ]]
}
